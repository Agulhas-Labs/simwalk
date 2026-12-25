//
// Copyright © Agulhas Labs
//

import Foundation

/// A ``BundleDiff`` as text: the two builds and what a flag can mean, the tallies, then one line per flag under the state it is on.
///
/// **A flag the reference also has is counted, not listed**, unless asked for: it is no difference between the two bundles, and there can be many more of them than of the flags that are.
///
/// **Compact enough for a screen's budget of about fifty lines.** A state with no flag is not listed — the tally counts it — and a screen whose every state is clean is named once, on one line, so the reader can see it was compared. What is unpaired or not compared is always listed: an omission would read as "no difference".
public struct BundleDiffRendering {
    /// The diff as lines of text.
    ///
    /// With `crops`, each flag's crop carries the bare name of the file it was written to, and the header names the directory once. With `listingInherited`, the flags the reference also has are listed with the rest.
    public static func lines(of diff: BundleDiff, crops: BundleDiffCrops? = nil, listingInherited: Bool = false) -> [String] {
        header(diff, crops: crops) + diff.screens.flatMap { screenLines($0, crops: crops, listingInherited: listingInherited) } + inheritedLines(diff, listingInherited: listingInherited) + cleanLine(diff)
    }

    /// Whether an answer lists `flag`, and so writes its crops.
    static func lists(_ flag: FormFlag, listingInherited: Bool) -> Bool {
        listingInherited || !flag.isInherited
    }

    /// The diff as one block of text.
    public static func render(_ diff: BundleDiff) -> String {
        lines(of: diff).joined(separator: "\n")
    }

    /// The two builds and what is known of them, the tallies, and the screens on one side only.
    static func header(_ diff: BundleDiff, crops: BundleDiffCrops? = nil) -> [String] {
        identityLines(diff) + cropsLines(crops) + ["\(count(diff.flagCount, "flag")) · \(comparedTally(diff))" + inheritedClause(diff)] + unpairedLines(diff)
    }

    /// The two builds, and whether the build and the walkbook are the same: facts only, since what a flag is evidence of is the reader's to judge.
    static func identityLines(_ diff: BundleDiff) -> [String] {
        [
            "bundle diff: run \(diff.run.walkName) build \(AppBuildIdentity.printed(diff.run.appBuildHash)) against reference \(diff.reference.walkName) build \(AppBuildIdentity.printed(diff.reference.appBuildHash))",
            factsLine(diff),
        ]
    }

    /// Whether the two bundles are of the same build and the same walkbook.
    static func factsLine(_ diff: BundleDiff) -> String {
        let unread = [diff.reference, diff.run].contains { $0.appBuildHash == AppBuildIdentity.unreadOnDevice }
        let installed = [diff.reference, diff.run].contains { $0.appBuildProvenance == .installed }
        let same = installed ? "same (installed, not read back)" : "same"
        let build = unread ? "unread" : diff.reference.isSameBuild(as: diff.run) ? same : "different"
        let walkbook = diff.reference.walkbookHash == diff.run.walkbookHash ? "same" : "changed \(ShortHash.of(diff.reference.walkbookHash)) → \(ShortHash.of(diff.run.walkbookHash))"
        return "build \(build) · walkbook \(walkbook)"
    }

    /// The directory the crops went into, said once so the flag lines can name files bare; nothing when no crops were asked for.
    static func cropsLines(_ crops: BundleDiffCrops?) -> [String] {
        guard let crops, !crops.directory.isEmpty else { return [] }
        return ["crops in \(crops.directory)"]
    }

    /// The screens and states that were compared.
    static func comparedTally(_ diff: BundleDiff) -> String {
        let compared = diff.screens.filter(\.isCompared)
        let states = compared.reduce(0) { $0 + $1.states.filter(\.isCompared).count }
        return "\(count(compared.count, "screen")) compared, \(count(states, "state"))"
    }

    /// The flags both bundles carry, said apart from the differences: `, 2 flags also in the reference (not counted)`, or nothing when there are none.
    static func inheritedClause(_ diff: BundleDiff) -> String {
        diff.inheritedFlagCount > 0 ? ", \(count(diff.inheritedFlagCount, "flag")) also in the reference (not counted)" : ""
    }

    /// What was left out: one line naming every state whose flags are all also in the reference and which has nothing else printed, then how to list what was not; nothing when every flag is listed.
    static func inheritedLines(_ diff: BundleDiff, listingInherited: Bool) -> [String] {
        let states = diff.screens.filter(\.isCompared).flatMap { screen in
            screen.states.filter(\.isCompared).map { (path: "\(screen.id)/\($0.slug)", flags: $0.flags, hasMore: hasMoreToPrint(screen, slug: $0.slug)) }
        }
        let isOmitted = { (flag: FormFlag) in !lists(flag, listingInherited: listingInherited) }
        guard states.contains(where: { $0.flags.contains(where: isOmitted) }) else { return [] }
        let whole = states.filter { !$0.hasMore && !$0.flags.isEmpty && $0.flags.allSatisfy(isOmitted) }.map { "\($0.path) (\($0.flags.count))" }
        let line = whole.isEmpty ? [] : ["only flags also in the reference: \(whole.joined(separator: ", "))"]
        return line + ["flags also in the reference are not listed; --all lists them"]
    }

    /// Whether the state has lines besides its form flags: a shift or Apple audit flag, or a note that one of the two was not compared.
    ///
    /// Such a state has more than inherited flags, so its count of them gets a line of its own instead of a place on the shared one.
    static func hasMoreToPrint(_ screen: ScreenDiff, slug: String) -> Bool {
        let slugs = (screen.shiftFlags ?? []).map(\.slug) + (screen.shiftNotes ?? []).map(\.slug) + (screen.appleFlags ?? []).map(\.slug) + (screen.appleNotes ?? []).map(\.slug)
        return slugs.contains(slug)
    }

    /// The screens on one side only, a line per side.
    static func unpairedLines(_ diff: BundleDiff) -> [String] {
        [BundleDiff.Side.reference, .run].compactMap { side in
            let ids = diff.unpairedScreens.filter { $0.side == side }.map(\.id)
            return ids.isEmpty ? nil : "\(side.rawValue) only: \(ids.joined(separator: ", "))"
        }
    }

    /// One screen's lines: why it was not compared, the states on one side only, and each flagged or unreadable state with its flags.
    static func screenLines(_ screen: ScreenDiff, crops: BundleDiffCrops? = nil, listingInherited: Bool = false) -> [String] {
        guard screen.isCompared else {
            let reference = CaptureBundleSummary.outcomeWords(screen.referenceOutcome)
            let run = CaptureBundleSummary.outcomeWords(screen.runOutcome)
            return ["\(screen.id): not compared — reference \(reference), run \(run)"]
        }
        let unpaired = screen.unpairedStates.map { "\(screen.id)/\($0.slug): \($0.side.rawValue) only — \($0.screenshotPath)" }
        return unpaired + stateLines(of: screen, crops: crops, listingInherited: listingInherited) + shiftLines(of: screen) + appleLines(of: screen)
    }

    /// One line per layout shift on one side only, then a note for each state whose shifts could not be compared; a shift flag has no crop, so `bundle screen --match` is how to find its element.
    static func shiftLines(of screen: ScreenDiff) -> [String] {
        let flags = (screen.shiftFlags ?? []).map { flag in
            "  shift only in \(flag.side.rawValue) \(screen.id)/\(flag.slug): \(elementText(flag.shift.element)) moved \(moveText(flag.shift)) pt — cause: \(causeText(flag.shift.cause))"
        }
        let notes = (screen.shiftNotes ?? []).map { "  \(screen.id)/\($0.slug): motion not compared: no shift record on \($0.missingSide.rawValue)" }
        return flags + notes
    }

    /// One line per Apple audit issue the run has and the reference lacks, then a note for each state whose audits could not be compared; no crop, since the record's frame is read after the audit and need not match the screenshot.
    static func appleLines(of screen: ScreenDiff) -> [String] {
        let flags = (screen.appleFlags ?? []).map { flag in
            "  apple  \(flag.rule)  \(screen.id)/\(flag.slug): \(appleElementText(flag)) — \(flag.compactDescription), not in reference"
        }
        let notes = appleNoteGroups(of: screen).map { "  \(screen.id)/\($0.slug): apple audit not compared: \($0.reason)" }
        return flags + notes
    }

    /// The state's notes as one line each: the reason when one side could not be read, or both sides' when each could not.
    static func appleNoteGroups(of screen: ScreenDiff) -> [(slug: String, reason: String)] {
        let notes = screen.appleNotes ?? []
        return notes.map(\.slug).reduce(into: [String]()) {
            if !$0.contains($1) {
                $0.append($1)
            }
        }.map { slug in
            let own = notes.filter { $0.slug == slug }
            guard own.count > 1, let first = own.first, own.allSatisfy({ $0.reason == first.reason }) else {
                return (slug, own.map(appleReasonText).joined(separator: "; "))
            }
            let both = switch first.reason {
            case .notAudited: "neither side has an audit record"
            case .failed: "both sides' audits failed"
            case .unreadable: "both sides' audit records could not be read"
            }
            return (slug, both)
        }
    }

    /// The one line for a pair of bundles of which only one was audited at all, in place of a note for every state; `nil` when both were or neither was.
    static func appleBundleLine(_ diff: BundleDiff) -> [String] {
        diff.appleNotAudited.map { ["apple audit: not compared — the \($0.rawValue) was not audited"] } ?? []
    }

    /// `StaticText 'General'`; for an issue with no element, the wording ``AppleElementCase/absentText(unreadable:elementsRead:)`` gives.
    static func appleElementText(_ flag: ScreenDiff.AppleFlag) -> String {
        switch (flag.elementType, flag.name) {
        case let (type?, name?): "\(type) '\(name)'"
        case let (type?, nil): type
        default: AppleElementCase.absentText(unreadable: flag.elementUnreadable, elementsRead: flag.elementsRead == true)
        }
    }

    static func appleReasonText(_ note: ScreenDiff.AppleNote) -> String {
        let side = "the \(note.side.rawValue)"
        return switch note.reason {
        case .notAudited: "\(side) has no audit record"
        case .failed: "\(side)'s audit failed"
        case .unreadable: "\(side)'s audit record could not be read"
        }
    }

    /// `Button 'Row 2'`: the type and the name a reader would look it up by; `Cell in 'Groceries'` for an anonymous element, which has only the name of what holds it.
    static func elementText(_ element: CaptureManifest.Motion.Element) -> String {
        if let name = element.label ?? element.identifier {
            return "\(element.type) '\(name)'"
        }
        return element.within.map { "\(element.type) in '\($0)'" } ?? element.type
    }

    /// `0,+72`: how far the box's origin moved, signed.
    static func moveText(_ shift: CaptureManifest.Motion.Shift) -> String {
        func signed(_ value: Double) -> String {
            let rounded = Int(value.rounded())
            return rounded > 0 ? "+\(rounded)" : "\(rounded)"
        }
        return "\(signed(shift.after.x - shift.before.x)),\(signed(shift.after.y - shift.before.y))"
    }

    static func causeText(_ cause: CaptureManifest.Motion.Cause?) -> String {
        cause.map { "\($0.change.rawValue) \(elementText($0.element))" } ?? "no cause named"
    }

    private static func stateLines(of screen: ScreenDiff, crops: BundleDiffCrops?, listingInherited: Bool) -> [String] {
        screen.states.flatMap { state -> [String] in
            let path = "\(screen.id)/\(state.slug)"
            for (side, segmentation) in [(BundleDiff.Side.reference, state.reference), (.run, state.run)] {
                if let reason = segmentation.unreadable {
                    return ["\(path): not compared — the \(side.rawValue)'s tree could not be read: \(reason)"]
                }
            }
            // Numbered before filtering: a flag's crops are keyed by its position among all the state's flags.
            let listed = state.flags.enumerated().filter { lists($0.element, listingInherited: listingInherited) }
            let screenshot = state.run.screenshotPath
            guard !listed.isEmpty else {
                guard !state.flags.isEmpty, hasMoreToPrint(screen, slug: state.slug) else { return [] }
                return ["\(path): \(count(state.flags.count, "flag")) also in reference · \(screenshot)"]
            }
            let omitted = state.flags.count - listed.count
            let also = omitted > 0 ? ", \(omitted) also in reference" : ""
            return ["\(path): \(count(listed.count, "flag"))\(also) · \(screenshot)"] + listed.map { index, flag in
                "  " + flagLine(flag, screenshot: screenshot) { crop, side in crops?.outcomes[BundleDiffCrops.Key(screen: screen.id, state: state.slug, flag: index + 1, crop: crop, side: side)] }
            }
        }
    }

    /// The screens compared with every state clean, named once.
    static func cleanLine(_ diff: BundleDiff) -> [String] {
        let clean = diff.screens.filter { screen in
            screen.isCompared && screen.unpairedStates.isEmpty && (screen.shiftFlags ?? []).isEmpty && (screen.shiftNotes ?? []).isEmpty && (screen.appleFlags ?? []).isEmpty && (screen.appleNotes ?? []).isEmpty && screen.states.allSatisfy { $0.isCompared && $0.flags.isEmpty }
        }
        return clean.isEmpty ? [] : ["no form difference: \(clean.map(\.id).joined(separator: ", "))"]
    }

    /// One flag: the rule, the section, what differs, and its crops — each crop's screenshot path left out where it is `screenshot`, which the state's line has already said.
    ///
    /// `outcome` says what became of each crop (by its 1-based position in the flag, and its side) when crops were written: the file's bare name, or why there is none.
    static func flagLine(_ flag: FormFlag, screenshot: String, outcome: (_ crop: Int, _ side: BundleDiff.Side) -> BundleDiffCrops.Outcome? = { _, _ in nil }) -> String {
        let finding = switch flag.finding {
        case let .onlyIn(side):
            "\(side.rawValue) only"
        case let .onlyInList(side):
            "\(side.rawValue) only · list — may be data-driven"
        case let .moved(referencePosition, runPosition, shared):
            "\(referencePosition) → \(runPosition) of \(shared) shared"
        case let .box(changes):
            changes.map { "\(measureName($0.measure)) \(points($0.reference)) → \(points($0.run))" }.joined(separator: ", ")
        case let .rowTemplate(side, template, row):
            "\(side.rawValue) only: \(row.joined(separator: " | ")) (\(template.map(\.rawValue).joined(separator: ", ")))"
        case let .overlappingRuns(first, second, alsoInReference):
            "\"\(first)\" over \"\(second)\"" + alsoTag(alsoInReference)
        case let .overlappingSections(other, alsoInReference):
            "over \(other)" + alsoTag(alsoInReference)
        case let .degenerateChart(axis, plot, alsoInReference):
            "axis \(axis.joined(separator: " … ")) under a \(points(plot)) pt plot" + alsoTag(alsoInReference)
        }
        let crops = flag.crops.enumerated().map { index, crop in
            let path = crop.screenshotPath == screenshot ? "" : " " + crop.screenshotPath
            return "\(sideTag(crop.side))\(path) \(rectText(crop))\(cropText(outcome(index + 1, crop.side)))"
        }
        return "\(flag.rule)  \(flag.key)  \(finding) · \(crops.joined(separator: " · "))"
    }

    /// Where a crop went, or why it did not: nothing for a crop whose absence `rectText` already states.
    static func cropText(_ outcome: BundleDiffCrops.Outcome?) -> String {
        switch outcome {
        case let .written(path): " → \(URL(fileURLWithPath: path).lastPathComponent)"
        case let .failed(reason): " (crop not written: \(reason))"
        case .notInScreenshot, nil: ""
        }
    }

    /// What a flag raised on the run side adds when the reference has the same finding.
    static func alsoTag(_ alsoInReference: Bool) -> String {
        alsoInReference ? ", also in reference" : ""
    }

    static func sideTag(_ side: BundleDiff.Side) -> String {
        switch side {
        case .reference: "ref"
        case .run: "run"
        }
    }

    /// A crop's rect as `x,y w×h` in points, with how much of the section it shows when not all of it.
    static func rectText(_ crop: SectionCrop) -> String {
        let rect = "@\(points(crop.rect.x)),\(points(crop.rect.y)) \(points(crop.rect.width))×\(points(crop.rect.height))"
        return switch crop.visibility {
        case .whole: rect
        case .clipped: rect + " clipped"
        case .notInScreenshot: rect + " not in screenshot"
        }
    }

    static func measureName(_ measure: FormFlag.BoxMeasure) -> String {
        switch measure {
        case .leadingEdge: "leading edge"
        case .top: "top"
        case .gapAbove: "gap above"
        case .width: "width"
        case .height: "height"
        }
    }

    /// A length in whole points: the tolerance is several points, so a fraction adds digits and no information.
    static func points(_ value: Double) -> String {
        String(Int(value.rounded()))
    }

    static func count(_ value: Int, _ noun: String) -> String {
        "\(value) \(noun)\(value == 1 ? "" : "s")"
    }
}
