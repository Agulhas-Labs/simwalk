//
// Copyright © Agulhas Labs
//

import Foundation

/// Why a capture state given on its own was refused: every problem found in it, then the shape a state takes.
public struct CaptureStateRefusal: Error, Equatable {
    public var problems: [String]

    public init(problems: [String]) {
        self.problems = problems
    }

    /// The key problems a decode collected, then the value it stopped at, if it did.
    init(found: [WalkbookProblem], stoppedBy: String? = nil) {
        self.init(problems: found.map(Self.clause) + [stoppedBy].compactMap(\.self))
    }

    /// The one sentence a refusal carries, its shape built from the list the decoder reads by.
    public var reason: String {
        let optional = Walkbook.CaptureState.keys.filter { $0 != "theme" }.joined(separator: ", ")
        return "\(problems.joined(separator: "; ")). A state takes theme (required: \"light\" or \"dark\") and, optionally, \(optional)"
    }

    /// One key problem in a single clause, since a walkbook's own wording holds a `;` that would read as a second problem in this list.
    private static func clause(_ problem: WalkbookProblem) -> String {
        func place(_ path: String) -> String {
            path.isEmpty ? "" : " at \(path)"
        }
        return switch problem {
        case let .unknownKey(path, key, suggestion):
            "unknown key '\(key)'\(place(path))" + (suggestion.map { " (did you mean '\($0)'?)" } ?? "")
        case let .missingKey(path, key):
            "missing key '\(key)'\(place(path))"
        default:
            problem.description
        }
    }
}
