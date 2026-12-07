//
// Copyright © Agulhas Labs
//

import Foundation
import SimWalkCore
import Testing

/// `ScrollPlacement`: bringing a `scrollTo`'s element to the top of its container (SimWalk#270).
struct ScrollPlacementTests {
    private static let screen = AXNode.Frame(x: 0, y: 0, width: 400, height: 900)
    private static let container = AXNode.Frame(x: 0, y: 100, width: 400, height: 700)
    private static let navigationBar = ScrollPlacement.Bar(frame: AXNode.Frame(x: 0, y: 50, width: 400, height: 100), type: "NavigationBar")

    private static func element(y: Double) -> AXNode.Frame {
        AXNode.Frame(x: 20, y: y, width: 360, height: 40)
    }

    /// The design's case: an element at 700 in a container 100 to 800 under a bar ending at 150 has its top put at 166, a move of 534 pt up.
    @Test
    func anElementBelowTheTargetIsDraggedUpByTheDistance() {
        let move = ScrollPlacement.next(element: Self.element(y: 700), container: Self.container, bars: [Self.navigationBar], screen: Self.screen, slop: 0)

        #expect(ScrollPlacement.targetY(container: Self.container, bars: [Self.navigationBar], screen: Self.screen) == 166)
        guard case let .drag(x, fromY, toY) = move else {
            Issue.record("expected a drag, got \(move)")
            return
        }

        #expect(x == 200)
        #expect(fromY - toY == 534)
        #expect((166 ... 784).contains(fromY) && (166 ... 784).contains(toY))
    }

    /// A drag moves nothing until it has travelled the slop, so the drag is that much longer.
    @Test
    func theDragIsLongerByTheSlop() {
        let move = ScrollPlacement.next(element: Self.element(y: 700), container: Self.container, bars: [Self.navigationBar], screen: Self.screen)

        guard case let .drag(_, fromY, toY) = move else {
            Issue.record("expected a drag, got \(move)")
            return
        }

        #expect(fromY - toY == 534 + ScrollPlacement.slop)
    }

    /// A drag longer than the visible height less a margin at each end is clamped to 800 - 150 - 32 = 618.
    @Test
    func aLongDistanceIsClampedToTheVisibleHeight() {
        let move = ScrollPlacement.next(element: Self.element(y: 5000), container: Self.container, bars: [Self.navigationBar], screen: Self.screen)

        guard case let .drag(_, fromY, toY) = move else {
            Issue.record("expected a drag, got \(move)")
            return
        }

        #expect(fromY - toY == 618)
        #expect(fromY == 784 && toY == 166)
    }

    /// An element above the target is dragged down.
    @Test
    func anElementAboveTheTargetIsDraggedDown() {
        let move = ScrollPlacement.next(element: Self.element(y: 120), container: Self.container, bars: [Self.navigationBar], screen: Self.screen, slop: 0)

        guard case let .drag(_, fromY, toY) = move else {
            Issue.record("expected a drag, got \(move)")
            return
        }

        #expect(toY - fromY == 46)
    }

    /// Within 8 pt of the target the step is done, either side of it.
    @Test(arguments: [166.0, 158, 174, 170])
    func anElementWithinEightPointsIsDone(_ y: Double) {
        #expect(ScrollPlacement.next(element: Self.element(y: y), container: Self.container, bars: [Self.navigationBar], screen: Self.screen) == .done)
    }

    /// With no bar the target is 16 below the container's own top, and a container that starts above the screen is clipped to it.
    @Test
    func theTargetIsBelowTheClippedContainerTop() {
        let tall = AXNode.Frame(x: 0, y: -300, width: 400, height: 1200)

        #expect(ScrollPlacement.targetY(container: Self.container, bars: [], screen: Self.screen) == 116)
        #expect(ScrollPlacement.targetY(container: tall, bars: [], screen: Self.screen) == 16)
    }

    /// A bar in the lower half of the screen covers no top.
    @Test
    func aBarInTheLowerHalfDoesNotMoveTheTarget() {
        let tabBar = ScrollPlacement.Bar(frame: AXNode.Frame(x: 0, y: 780, width: 400, height: 100), type: "TabBar")

        #expect(ScrollPlacement.targetY(container: Self.container, bars: [tabBar], screen: Self.screen) == 116)
    }

    /// A SwiftUI list on a pushed screen runs the full height of an iPhone 18 Pro screen, under a navigation bar below the status bar and a tab bar (SimWalk#305): its drags start and end between the two bars, never on the tab bar, where a press-and-drag switched tabs and lost the element.
    @Test(arguments: [760.0, 300, 5000])
    func aDragOverAListUnderBothBarsStaysBetweenThem(_ y: Double) {
        let screen = AXNode.Frame(x: 0, y: 0, width: 402, height: 874)
        let navigationBar = ScrollPlacement.Bar(frame: AXNode.Frame(x: 0, y: 62, width: 402, height: 54), type: "NavigationBar")
        let tabBar = ScrollPlacement.Bar(frame: AXNode.Frame(x: 0, y: 791, width: 402, height: 83), type: "TabBar")
        let move = ScrollPlacement.next(element: Self.element(y: y), container: screen, bars: [navigationBar, tabBar], screen: screen)

        guard case let .drag(_, fromY, toY) = move else {
            Issue.record("expected a drag, got \(move)")
            return
        }
        let between = (navigationBar.frame.maxY + ScrollPlacement.margin) ... (tabBar.frame.y - ScrollPlacement.margin)

        #expect(between.contains(fromY) && between.contains(toY))
    }

    /// A navigation bar that starts below the top of the list it covers (under the status bar) still covers its top: the target is 16 below the bar (SimWalk#305).
    @Test
    func aNavigationBarBelowTheContainerTopCoversIt() {
        let screen = AXNode.Frame(x: 0, y: 0, width: 402, height: 874)
        let navigationBar = ScrollPlacement.Bar(frame: AXNode.Frame(x: 0, y: 62, width: 402, height: 54), type: "NavigationBar")

        #expect(ScrollPlacement.targetY(container: screen, bars: [navigationBar], screen: screen) == 132)
    }

    /// A medium sheet's list runs under the sheet's own navigation bar, which sits in the lower half of the screen (y 437-493 of 874).
    ///
    /// The bar's type, not its place, makes it cover the list's top, so the drag has room below it and is a real one (SimWalk#305).
    @Test
    func aNavigationBarInTheLowerHalfCoversTheTopOfASheetsList() {
        let screen = AXNode.Frame(x: 0, y: 0, width: 402, height: 874)
        let sheet = AXNode.Frame(x: 0, y: 437, width: 402, height: 437)
        let navigationBar = ScrollPlacement.Bar(frame: AXNode.Frame(x: 0, y: 437, width: 402, height: 56), type: "NavigationBar")
        let move = ScrollPlacement.next(element: Self.element(y: 800), container: sheet, bars: [navigationBar], screen: screen)

        #expect(ScrollPlacement.targetY(container: sheet, bars: [navigationBar], screen: screen) == 493 + ScrollPlacement.margin)
        guard case let .drag(_, fromY, toY) = move else {
            Issue.record("expected a drag, got \(move)")
            return
        }

        #expect(abs(fromY - toY) >= ScrollPlacement.minimumRoom)
        #expect(min(fromY, toY) >= 493 + ScrollPlacement.margin)
    }

    /// A tab bar covers the bottom wherever it sits, so a drag over a short container partly under it keeps off it, and with no room left to drag in the placement ends instead of pressing without moving (SimWalk#305).
    @Test
    func aContainerWithNoRoomBetweenTheBarsEndsInsteadOfPressingInPlace() {
        let screen = AXNode.Frame(x: 0, y: 0, width: 402, height: 874)
        let container = AXNode.Frame(x: 0, y: 740, width: 402, height: 134)
        let tabBar = ScrollPlacement.Bar(frame: AXNode.Frame(x: 0, y: 791, width: 402, height: 83), type: "TabBar")
        var loop = ScrollPlacement.Loop()

        #expect(ScrollPlacement.next(element: Self.element(y: 840), container: container, bars: [tabBar], screen: screen) == .ended)
        #expect(loop.next(element: Self.element(y: 840), container: container, bars: [tabBar], screen: screen) == .ended)
    }

    /// On iPadOS 18+ the tab bar sits at the top (y 24-74) over a list that starts at 0: it covers the top, the target is below it and the drag is a real one (SimWalk#305).
    private static func expectBarAtTopCoversTop(type: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let screen = AXNode.Frame(x: 0, y: 0, width: 1024, height: 1366)
        let bar = ScrollPlacement.Bar(frame: AXNode.Frame(x: 0, y: 24, width: 1024, height: 50), type: type)
        let move = ScrollPlacement.next(element: element(y: 900), container: screen, bars: [bar], screen: screen)

        #expect(ScrollPlacement.targetY(container: screen, bars: [bar], screen: screen) == 74 + ScrollPlacement.margin, sourceLocation: sourceLocation)
        #expect(move != .ended, sourceLocation: sourceLocation)
        guard case let .drag(_, fromY, toY) = move else {
            Issue.record("expected a drag, got \(move)", sourceLocation: sourceLocation)
            return
        }

        #expect(min(fromY, toY) >= 74 + ScrollPlacement.margin, sourceLocation: sourceLocation)
        #expect(abs(fromY - toY) >= ScrollPlacement.leastDrag, sourceLocation: sourceLocation)
    }

    @Test
    func aTabBarAtTheTopOfAFullHeightListCoversItsTop() {
        Self.expectBarAtTopCoversTop(type: "TabBar")
    }

    @Test
    func aToolbarAtTheTopOfAFullHeightListCoversItsTop() {
        Self.expectBarAtTopCoversTop(type: "Toolbar")
    }

    /// A correction under the least drag is not made at a 40 pt floor, which overshot to the other side and oscillated (SimWalk#305).
    @Test
    func aSmallCorrectionDoesNotOvershoot() {
        let target = ScrollPlacement.targetY(container: Self.container, bars: [Self.navigationBar], screen: Self.screen)
        let move = ScrollPlacement.next(element: Self.element(y: target + 12), container: Self.container, bars: [Self.navigationBar], screen: Self.screen, slop: 0)

        if case let .drag(_, fromY, toY) = move {
            #expect(abs(fromY - toY) == 12)
        } else {
            #expect(move == .done)
        }
        // A true slop of 0 and an offset of 20: the loop lands without a sign flip.
        var loop = ScrollPlacement.Loop(slop: 0)
        var top = target + 20
        var offsets: [Double] = []
        for _ in 0 ..< 3 {
            offsets.append(top - target)
            guard case let .drag(_, fromY, toY) = loop.next(element: Self.element(y: top), container: Self.container, bars: [Self.navigationBar], screen: Self.screen) else { break }
            top += toY < fromY ? -abs(toY - fromY) : abs(toY - fromY)
        }

        #expect(offsets.allSatisfy { $0 >= 0 })
        #expect(abs(top - target) <= ScrollPlacement.tolerance)
    }

    /// A bar that reads not in front still keeps the drag off it, while it moves no target (SimWalk#305, #119).
    @Test
    func aBarNotInFrontStillNarrowsTheDragButNotTheTarget() {
        let screen = AXNode.Frame(x: 0, y: 0, width: 402, height: 874)
        let tabBar = ScrollPlacement.Bar(frame: AXNode.Frame(x: 0, y: 791, width: 402, height: 83), type: "TabBar", isInFront: false)
        let navigationBar = ScrollPlacement.Bar(frame: AXNode.Frame(x: 0, y: 62, width: 402, height: 54), type: "NavigationBar", isInFront: false)
        let move = ScrollPlacement.next(element: Self.element(y: 5000), container: screen, bars: [navigationBar, tabBar], screen: screen)

        #expect(ScrollPlacement.targetY(container: screen, bars: [navigationBar, tabBar], screen: screen) == 16)
        guard case let .drag(_, fromY, toY) = move else {
            Issue.record("expected a drag, got \(move)")
            return
        }

        #expect(fromY == tabBar.frame.y - ScrollPlacement.margin && toY == navigationBar.frame.maxY + ScrollPlacement.margin)
    }

    /// Over a sweep of containers, bars and element frames, a drag is never shorter than the least drag, and never starts or ends on a bar (SimWalk#305).
    @Test
    func noDragIsShorterThanTheLeastDragOrStartsOnABar() {
        let screen = AXNode.Frame(x: 0, y: 0, width: 402, height: 874)
        var drags = 0
        for containerTop in stride(from: 0.0, through: 700, by: 50) {
            for containerHeight in stride(from: 60.0, through: 874, by: 74) {
                for barHeight in stride(from: 40.0, through: 200, by: 40) {
                    for barY in stride(from: 0.0, through: 800, by: 100) {
                        for type in ["NavigationBar", "TabBar", "Toolbar"] {
                            for elementY in [-200.0, 100, 500, 900, 5000] {
                                let container = AXNode.Frame(x: 0, y: containerTop, width: 402, height: containerHeight)
                                let bar = ScrollPlacement.Bar(frame: AXNode.Frame(x: 0, y: barY, width: 402, height: barHeight), type: type, isInFront: barY.truncatingRemainder(dividingBy: 200) == 0)
                                let move = ScrollPlacement.next(element: Self.element(y: elementY), container: container, bars: [bar], screen: screen)
                                guard case let .drag(_, fromY, toY) = move else { continue }
                                drags += 1

                                #expect(abs(toY - fromY) >= ScrollPlacement.leastDrag)
                                for y in [fromY, toY] {
                                    #expect(!(bar.frame.y ... bar.frame.maxY).contains(y) || bar.frame.maxY <= container.y || bar.frame.y >= container.maxY)
                                }
                            }
                        }
                    }
                }
            }
        }

        #expect(drags > 0)
    }

    /// The container is the nearest scroll-type ancestor of the element, found by the element's live frame.
    @Test
    func theContainerIsTheNearestScrollAncestor() {
        let inner = AXNode(type: "ScrollView", frame: Self.container, children: [
            AXNode(type: "Other", frame: Self.container, children: [AXNode(type: "StaticText", frame: Self.element(y: 700), label: "Heading")]),
        ])
        let outer = AXNode(type: "ScrollView", frame: Self.screen, children: [inner])
        let tree = AXNode(type: "Application", frame: Self.screen, children: [outer])
        let found = AXNode(type: "StaticText", frame: Self.element(y: 701), label: "Heading")

        #expect(ScrollPlacement.containerFrame(of: found, in: tree) == Self.container)
        #expect(ScrollPlacement.containerFrame(of: AXNode(type: "StaticText", frame: Self.element(y: 700), label: "Other"), in: tree) == nil)
    }

    /// Replays `Loop` on a device whose drags move nothing until `trueSlop` has been travelled, returning the element's top at the end and the drags made.
    private static func replay(trueSlop: Double, from start: Double) -> (top: Double, drags: Int) {
        var loop = ScrollPlacement.Loop()
        var top = start
        while case let .drag(_, fromY, toY) = loop.next(element: element(y: top), container: container, bars: [navigationBar], screen: screen) {
            let travelled = abs(toY - fromY)
            let moved = max(0, travelled - trueSlop)
            top += toY < fromY ? -moved : moved
        }
        return (top, loop.drags)
    }

    /// A device whose slop is 30 pt, not the 62 measured once: the first drag overshoots, the loop learns the slop from it, and the correction lands within tolerance.
    @Test
    func aSlopOfThirtyConvergesWithinFourDrags() {
        let result = Self.replay(trueSlop: 30, from: 700)

        #expect(abs(result.top - 166) <= ScrollPlacement.tolerance)
        #expect(result.drags <= 4)
    }

    /// A device whose slop is 100 pt: the second drag moves nothing, the slop doubles once, and the loop then converges.
    @Test
    func aSlopOfOneHundredConvergesWithinFourDrags() {
        let result = Self.replay(trueSlop: 100, from: 700)

        #expect(abs(result.top - 166) <= ScrollPlacement.tolerance)
        #expect(result.drags <= 4)
    }

    /// A list that will not move ends after the doubled try: two drags, the second at twice the slop.
    @Test
    func aListThatWillNotMoveEndsAfterTheDoubledTry() {
        var loop = ScrollPlacement.Loop()
        var drags: [Double] = []
        while case let .drag(_, fromY, toY) = loop.next(element: Self.element(y: 700), container: Self.container, bars: [Self.navigationBar], screen: Self.screen) {
            drags.append(abs(toY - fromY))
        }

        #expect(drags == [596, 618])
        #expect(loop.slop == ScrollPlacement.slop * 2)
    }
}
