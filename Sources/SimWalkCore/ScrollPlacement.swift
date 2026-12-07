//
// Copyright © Agulhas Labs
//

import Foundation

/// A `scrollTo` with a `position` bringing its element to the top of the scroll container it sits in, once the search and the bar clearance have landed it (SimWalk#270).
///
/// **The target** is the element's top edge ``margin`` points below the top of the visible part of its container: the container's frame clipped to the screen, less any bar in front of its top (a navigation bar the list scrolls under, wherever below the container's own top it starts). **A move** is one slow drag along the container's middle, `slop` points longer than the distance the content must travel (a drag moves nothing until it has travelled that far, as for ``ScrollClearance``), clamped to the visible height less a margin at each end so it begins and ends inside the container and on no bar: a bar in front of its bottom (a tab bar or toolbar the list runs under) is left out of the visible part too, since a drag pressed on a tab bar switches tabs (SimWalk#305). The runner takes at most ``maxDrags`` of them and stops early when a drag moved the element by less than ``leastMovement`` (the end of the list), and this decides nothing about that; it holds the geometry only, so a test replays it without a device.
public struct ScrollPlacement {
    /// How far below the top of the visible container the element's top edge is put, in points.
    public static let margin = 16.0
    /// How near the target the element's top edge may be and the step be done, in points.
    public static let tolerance = 8.0
    /// The most drags one step takes.
    public static let maxDrags = 4
    /// The least a drag must move the element for the list to be taken as having more to give, in points.
    public static let leastMovement = 1.0
    /// How far a drag travels before the content follows it, in points (the figure ``ScrollClearance`` measured).
    public static let slop = 62.0 // The first drag's; ``Loop`` adapts it.
    /// The least room between the bars in which a placement drag is made, in points: with less, ``next(element:container:bars:screen:slop:)`` ends (SimWalk#305).
    public static let minimumRoom = 40.0
    /// The shortest drag made, in points: just above UIKit's touch slop, below which a press-and-move is delivered as a tap rather than a scroll, so a correction that small is taken as placed rather than made (SimWalk#305).
    public static let leastDrag = 12.0

    /// The y at which the element's top edge should rest: ``margin`` below the top of the visible part of `container`, under any of `bars` that cover that top.
    public static func targetY(container: AXNode.Frame, bars: [Bar], screen: AXNode.Frame) -> Double {
        visibleTop(container: container, bars: bars, screen: screen) + margin
    }

    /// The next drag, or `.done`, given the element's `frame` now.
    ///
    /// `bars` are every bar in the tree, each marked in front or not as ``ScrollClearance`` asks: a navigation bar overlapping the container covers its top, and a tab bar or toolbar whichever edge of the container's visible part its middle is nearer to (a tab bar sits at the top on iPadOS 18+), and the drag starts and ends between them, in front or not. Where the room between them is under ``minimumRoom`` there is no drag to make, and this ends rather than press without moving, which is a tap on whatever is there (SimWalk#305).
    public static func next(element: AXNode.Frame, container: AXNode.Frame, bars: [Bar], screen: AXNode.Frame, slop: Double = slop) -> Move {
        let target = targetY(container: container, bars: bars, screen: screen)
        let top = visibleTop(container: container, bars: bars, screen: screen, inFrontOnly: false)
        let bottom = visibleBottom(container: container, bars: bars, screen: screen)
        let distance = element.minY - target
        guard abs(distance) > tolerance else {
            return .done
        }
        // The range a drag may start and end inside, so it begins on neither a bar nor the container's edge.
        let low = top + margin
        let high = bottom - margin
        guard high - low >= minimumRoom else {
            return .ended
        }
        // A drag under the least one would be read as a tap, and a floor on it would overshoot the correction: the element is as placed as a drag can make it.
        let wanted = abs(distance) + slop
        guard wanted >= leastDrag else {
            return .done
        }
        let drag = min(wanted, high - low)
        let direction = distance > 0 ? -1.0 : 1.0
        let middle = (low + high) / 2
        let x = max(container.minX, screen.minX) + (min(container.maxX, screen.maxX) - max(container.minX, screen.minX)) / 2
        return .drag(x: x, fromY: middle - direction * drag / 2, toY: middle + direction * drag / 2)
    }

    /// The frame of the nearest scroll container above `element` in `tree`, or `nil` where the element sits in none.
    ///
    /// The element is found in the tree by its type, label, identifier and a frame steady with `element.frame` (the live read, which a scroll has moved since the snapshot); the deepest such match is taken.
    public static func containerFrame(of element: AXNode, in tree: AXNode) -> AXNode.Frame? {
        var best: [AXNode]?
        func visit(_ node: AXNode, path: [AXNode]) {
            if node.type == element.type, node.label == element.label, node.identifier == element.identifier, node.frame.isSteady(with: element.frame) {
                best = path
            }
            for child in node.children {
                visit(child, path: path + [node])
            }
        }
        visit(tree, path: [])
        return best?.last { ScrollSearch.scrollContainerTypes.contains($0.type) }?.frame
    }

    /// The bars in `tree` (a tab bar, toolbar or navigation bar shorter than half the screen), which the runner asks whether each is in front before handing them to ``next(element:container:bars:screen:slop:)`` as ``Bar``s.
    public static func bars(in tree: AXNode) -> [AXNode] {
        let screen = tree.screenBounds
        return tree.flattened.filter { RouteTarget.isBar($0, on: screen) }
    }

    /// The top of the visible part of `container`: its top clipped to the screen, or the lowest bottom of a bar covering its top that overlaps it.
    ///
    /// One below the status bar does so over a list that runs to the top of the screen (SimWalk#305). Only bars in front count unless `inFrontOnly` is false, as the drag's range wants.
    private static func visibleTop(container: AXNode.Frame, bars: [Bar], screen: AXNode.Frame, inFrontOnly: Bool = true) -> Double {
        let visible = max(container.minY, screen.minY)
        let covering = bars.filter { $0.coversTop(of: container, screen: screen) && (!inFrontOnly || $0.isInFront) && $0.frame.maxY > visible && $0.frame.minY < min(container.maxY, screen.maxY) }
        return max(visible, covering.map(\.frame.maxY).max() ?? visible)
    }

    /// The bottom of the visible part of `container`: its bottom clipped to the screen, or the highest top of a bar covering its bottom that overlaps it, in front or not (only the drag asks).
    ///
    /// One does so over a list that runs under it (SimWalk#305).
    private static func visibleBottom(container: AXNode.Frame, bars: [Bar], screen: AXNode.Frame) -> Double {
        let visible = min(container.maxY, screen.maxY)
        let covering = bars.filter { !$0.coversTop(of: container, screen: screen) && $0.frame.minY < visible && $0.frame.maxY > max(container.minY, screen.minY) }
        return min(visible, covering.map(\.frame.minY).min() ?? visible)
    }
}

public extension ScrollPlacement {
    /// A bar over the container: where it sits, whether it is a navigation bar, and whether it is drawn in front.
    ///
    /// The edge it covers is ``coversTop(of:screen:)``: a `NavigationBar` always covers the container's top, so a medium sheet's navigation bar, which sits in the lower half of the screen, still covers the top of its list; a `TabBar` or `Toolbar` covers the edge its middle is nearer to, since a tab bar sits at the top of an iPad's list on iPadOS 18+ (SimWalk#305). `isInFront` decides only whether the bar covers the element, and so where the target is; the drag keeps off every bar, in front or not, since narrowing its range is always safe and a floating tab bar drawn as pills may read not-hittable (SimWalk#119).
    struct Bar: Equatable, Sendable {
        public var frame: AXNode.Frame
        public var isNavigationBar: Bool
        public var isInFront: Bool

        public init(frame: AXNode.Frame, type: String, isInFront: Bool = true) {
            self.frame = frame
            isNavigationBar = type == "NavigationBar"
            self.isInFront = isInFront
        }

        public init(_ node: AXNode, isInFront: Bool = true) {
            self.init(frame: node.frame, type: node.type, isInFront: isInFront)
        }

        /// Whether the bar covers the top of `container`'s visible part (clipped to `screen`) rather than its bottom (SimWalk#305).
        public func coversTop(of container: AXNode.Frame, screen: AXNode.Frame) -> Bool {
            guard !isNavigationBar else {
                return true
            }
            let top = max(container.minY, screen.minY)
            let bottom = min(container.maxY, screen.maxY)
            return (frame.minY + frame.maxY) / 2 < (top + bottom) / 2
        }
    }

    /// The loop a step runs, as a pure state machine, with the slop it has learned (SimWalk#270 review).
    ///
    /// The slop differs by device and list (62 pt was measured once), and a fixed one overshoots each correction by the difference, alternating sides and leaving the element under a bar. So the loop carries it: a drag that carried the element across the target measured it, as the drag's distance less how far the element moved (floored at 0), and that is the next drag's slop. A drag that moved the element by less than ``ScrollPlacement/leastMovement`` while it was not yet within tolerance doubles the slop once (the drag may have fallen short of it, as ``ScrollClearance`` doubles a drag that moved nothing); a second such drag is the end of the list. At most ``ScrollPlacement/maxDrags`` drags are made.
    struct Loop: Sendable {
        /// The slop the next drag adds to the distance, in points.
        public private(set) var slop: Double
        /// The drags made so far.
        public private(set) var drags = 0
        private var lastTop: Double?
        private var lastDistance = 0.0
        private var lastOffset = 0.0
        private var doubled = false

        public init(slop: Double = ScrollPlacement.slop) {
            self.slop = slop
        }

        /// The next move given the element's `frame` now, or `.ended` where the drags are spent or the list will not move.
        public mutating func next(element: AXNode.Frame, container: AXNode.Frame, bars: [Bar], screen: AXNode.Frame) -> Move {
            let offset = element.minY - ScrollPlacement.targetY(container: container, bars: bars, screen: screen)
            if abs(offset) <= ScrollPlacement.tolerance {
                return .done
            }
            if let lastTop {
                let moved = abs(element.minY - lastTop)
                if moved < ScrollPlacement.leastMovement {
                    guard !doubled else {
                        return .ended
                    }
                    doubled = true
                    slop *= 2
                } else if offset * lastOffset < 0 {
                    slop = max(0, lastDistance - moved)
                }
            }
            guard drags < ScrollPlacement.maxDrags else {
                return .ended
            }
            let move = ScrollPlacement.next(element: element, container: container, bars: bars, screen: screen, slop: slop)
            guard case let .drag(_, fromY, toY) = move else {
                return move
            }
            drags += 1
            lastTop = element.minY
            lastOffset = offset
            lastDistance = abs(toY - fromY)
            return move
        }
    }

    /// The next move for placing an element at the top.
    enum Move: Equatable, Sendable {
        /// The element's top edge is within ``tolerance`` of the target.
        case done
        /// Press at `fromY` and drag to `toY`, at screen `x`; `toY` above `fromY` moves the content up.
        case drag(x: Double, fromY: Double, toY: Double)
        /// The drags are spent, or the list will not move.
        ///
        /// ``Loop`` returns it where one drag moved nothing after the slop was doubled, and ``next(element:container:bars:screen:slop:)`` where the bars leave under ``minimumRoom`` of room to drag in (SimWalk#305).
        case ended
    }
}
