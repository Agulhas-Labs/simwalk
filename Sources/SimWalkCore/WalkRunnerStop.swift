//
// Copyright © Agulhas Labs
//

import Foundation

/// A walk's runner exited without writing a manifest and without a failure of its own to report (SimWalk#305): where it stopped, and what a rerun needs to cover the rest.
///
/// The manifest claims a finished walk, so none is written for the screens captured before the stop; the refusal says which they were instead.
public struct WalkRunnerStop: Error, Equatable, CustomStringConvertible {
    /// The bundle the runner left without a manifest.
    public let bundlePath: String
    /// The screen the runner was on when it stopped.
    public let screen: String
    /// The route step it was taking, when the progress file knew it.
    public let step: Step?
    /// Whether the route was done and the runner was capturing the screen's states.
    public let isCapturing: Bool
    /// Whether every screen had finished, so the runner stopped finishing the bundle after the last one.
    public let isFinishingBundle: Bool
    /// The executed screens whose captures are on disk, in walkbook order.
    public let captured: [String]
    /// The executed screens not captured, in walkbook order: ``screen`` too, unless the walk had finished every screen.
    public let remaining: [String]

    /// How many captured screens the sentence names before it counts the rest.
    private static let namedLimit = 5

    /// The stop read off what the walk already knows, or `nil` when the progress file names no screen of `executed` — the caller keeps the plain missing-manifest refusal then.
    ///
    /// `executed` is the screens the runner was given, in order. A screen counts as captured only when every state it walked has its accessibility tree on disk — the artefact `WalkRunner` files after the screenshot — so an unreachable screen (which files only its `unreached` directory) and a state whose writing stopped part-way are left to the rerun. The progress file counts finished screens but does not say which, so the bundle is the record of that. The screen the runner stopped on is never counted unless every screen had finished: its directory may be half-written.
    public init?(bundleURL: URL, progress: WalkProgress?, executed: [Walkbook.Screen], fileManager: FileManager = .default) {
        let ids = executed.map(\.id)
        guard let current = progress?.currentStep, let screen = current.screen, ids.contains(screen) else { return nil }
        bundlePath = bundleURL.path
        self.screen = screen
        if let number = current.routeStep, let count = current.routeSteps, let action = current.routeAction {
            step = Step(number: number, count: count, action: action)
        } else {
            step = nil
        }
        isCapturing = current.capturing == true
        let finished = progress?.matches.map { $0.passed + $0.failed >= executed.count } ?? false
        isFinishingBundle = finished
        let captured = executed.filter { candidate in
            (finished || candidate.id != screen) && !candidate.states.isEmpty && candidate.states.allSatisfy { state in
                fileManager.fileExists(atPath: CaptureBundleLayout.url(forRelativePath: CaptureBundleLayout.axTreePath(screenID: candidate.id, stateSlug: state.slug), in: bundleURL).path)
            }
        }.map(\.id)
        self.captured = captured
        remaining = ids.filter { !captured.contains($0) }
    }

    public var description: String {
        let place = if isFinishingBundle {
            "after the last screen, while finishing the bundle,"
        } else if isCapturing {
            "while capturing screen '\(screen)',"
        } else {
            "during screen '\(screen)'" + (step.map { ", step \($0.number) of \($0.count) (\($0.action))," } ?? ",")
        }
        let text = "the runner exited \(place) with no failure recorded, so the capture bundle at \(bundlePath) has no manifest."
        guard !captured.isEmpty else {
            return text + " No screen was captured before it."
        }
        guard !remaining.isEmpty else {
            return text + " Every screen was captured; only the manifest is missing."
        }
        let named = captured.prefix(Self.namedLimit).joined(separator: ", ") + (captured.count > Self.namedLimit ? ", …" : "")
        // A screen id may hold a comma, which `--screens a,b` would split; the repeated option takes each whole.
        let rerun = remaining.contains { $0.contains(",") }
            ? remaining.map { "--screens \(Self.shellWord($0))" }.joined(separator: " ")
            : "--screens \(remaining.map(Self.shellWord).joined(separator: ","))"
        return text + " \(captured.count) \(captured.count == 1 ? "screen was" : "screens were") captured before it (\(named)): walk the rest with \(rerun)"
    }

    /// `id` as one shell word: bare when it holds only `[A-Za-z0-9._,-]`, else single-quoted, so the rerun line pastes (SimWalk#305).
    private static func shellWord(_ id: String) -> String {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._,-")
        if !id.isEmpty, id.unicodeScalars.allSatisfy(safe.contains) {
            return id
        }
        return "'" + id.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

public extension WalkRunnerStop {
    /// A route step the runner was taking: 1-based `number` of `count`, in its progress-safe form.
    struct Step: Equatable, Sendable {
        public let number: Int
        public let count: Int
        public let action: String
    }
}

extension WalkRunnerStop: UsageFailureClassifiable {
    /// The runner, not the caller's argument.
    public var usageFailureKind: UsageFailureKind {
        .runnerFailed
    }
}
