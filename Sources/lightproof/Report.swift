// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import LightproofCore

/// A plan as text, one line for every action.
enum Report {
    static func lines(_ plan: ImportPlan) -> [String] {
        var lines = plan.roll.map(Report.lines) ?? []
        lines += plan.newFolders.map { "create  \(quoted($0))" }
        lines += plan.copies.map { copy in
            var line = "copy    \(quoted(copy.source)) -> \(quoted(copy.destination))"
            if let taken = copy.taken { line += "  [taken \(time(taken))]" }
            if copy.isRenamed { line += "  [numbered: name taken]" }
            if copy.isUnreadable { line += "  [warning: ExifTool could not read it]" }
            return line
        }
        lines += plan.sidecars.map {
            "sidecar \(quoted($0.destination))  [new, taken \(time($0.taken))]"
        }
        lines += plan.partials.map {
            "partial \(quoted($0.source)) -> \(quoted($0.destination))  [left by an earlier run]"
        }
        lines += plan.duplicates.map {
            "same    \(quoted($0.source)) is identical to \(quoted($0.existing)), not copied"
        }
        lines += plan.moves.map {
            "move    \(quoted($0.source)) -> \(quoted($0.destination))  [after verification]"
        }
        lines += plan.leftOut.map { "leave   \(quoted($0.source)): \(reason($0.reason))" }
        lines += plan.skipped.map { "skip    \(quoted($0.path)): \(reason($0.reason))" }
        lines.append(
            "\(plan.copies.count) to copy, \(plan.duplicates.count) identical, "
                + "\(plan.leftOut.count) left out, \(plan.skipped.count) skipped. "
                + "Nothing was written.")
        return lines
    }

    /// What a roll sheet says about every frame.
    private static func lines(_ roll: RollSheet) -> [String] {
        let values: [(String, String?)] = [
            ("camera make", roll.cameraMake), ("camera model", roll.cameraModel),
            ("lens", roll.lens), ("stock", roll.stock), ("ISO", String(roll.iso)),
            ("lab", roll.lab),
        ]
        return values.compactMap { name, value in value.map { "roll    \(name): \(quoted($0))" } }
            + [
                "note    Written to copies only, with keywords for stock and lab. A caption is "
                    + "added where there is none."
            ]
    }

    private static func time(_ date: CaptureDate) -> String {
        String(
            format: "%04d-%02d-%02d %02d:%02d:%02d", date.year, date.month, date.day, date.hour,
            date.minute, date.second)
    }

    static func line(_ event: ApplyEvent) -> String {
        switch event {
        case .createdFolder(let path): "created \(quoted(path))"
        case .copied(let source, let destination, _):
            "copied  \(quoted(source)) -> \(quoted(destination))  [verified]"
        case .wroteMetadata(let path, _): "tagged  \(quoted(path))"
        case .confirmed(let source, let existing):
            "same    \(quoted(source)) is identical to \(quoted(existing))"
        case .movedSource(let from, let to): "moved   \(quoted(from)) -> \(quoted(to))"
        case .movedPartial(let from, let to):
            "partial \(quoted(from)) -> \(quoted(to))  [not verified]"
        case .failed(let path, let problem): "FAILED  \(quoted(path)): \(reason(problem))"
        }
    }

    static func summary(_ result: ApplyResult, of plan: ImportPlan) -> String {
        var copied = 0
        var moved = 0
        var failed = 0
        var tagged = 0
        for event in result.events {
            switch event {
            case .wroteMetadata: tagged += 1
            case .copied: copied += 1
            case .movedSource: moved += 1
            case .failed: failed += 1
            default: break
            }
        }
        var summary = "\(copied) of \(plan.copies.count) copied and verified, \(failed) failed."
        if tagged > 0 { summary += " Metadata written to \(tagged) files." }
        if result.isStopped { summary += " Stopped before the end." }
        if moved > 0 {
            summary += " \(moved) of \(plan.moves.count) sources moved."
        } else if !plan.moves.isEmpty {
            summary += " No sources were moved."
        }
        return summary
    }

    static func lines(_ plan: UndoPlan, target: UndoTarget) -> [String] {
        var lines = [
            "Run \(quoted(plan.run)): \(quoted(plan.source)) -> \(quoted(plan.destination))"
        ]
        lines += plan.returns.map { "return  \(quoted($0.from)) -> \(quoted($0.to))" }
        lines += plan.removals.map { removal in
            var line =
                switch target {
                case .reviewFolder:
                    "remove  \(quoted(removal.path)) -> \(quoted(removal.reviewPath))"
                case .trash: "trash   \(quoted(removal.path))"
                }
            if removal.isPartial { line += "  [not verified]" }
            if removal.isOnlyCopy { line += "  [warning: its source is gone or changed]" }
            return line
        }
        lines += plan.kept.map { "keep    \(quoted($0.path)): \(reason($0.reason))" }
        lines.append(
            "\(plan.returns.count) sources to return, \(plan.removals.count) files to remove, "
                + "\(plan.kept.count) left as they are. Folders stay. Nothing was changed.")
        return lines
    }

    static func line(_ event: UndoEvent) -> String {
        switch event {
        case .returned(let from, let to): "returned \(quoted(from)) -> \(quoted(to))"
        case .removed(let path, let to): "removed  \(quoted(path)) -> \(quoted(to))"
        case .failed(let path, let problem): "FAILED   \(quoted(path)): \(reason(problem))"
        }
    }

    static func summary(_ result: UndoResult, of plan: UndoPlan) -> String {
        var returned = 0
        var removed = 0
        var failed = 0
        for event in result.events {
            switch event {
            case .returned: returned += 1
            case .removed: removed += 1
            case .failed: failed += 1
            }
        }
        var summary =
            "\(returned) of \(plan.returns.count) sources returned, "
            + "\(removed) of \(plan.removals.count) files removed, \(failed) failed."
        if result.isStopped { summary += " Stopped before the end." }
        return summary
    }

    private static func reason(_ reason: UndoPlan.Kept.Reason) -> String {
        switch reason {
        case .changed: "changed since the run"
        case .missing: "not there any more"
        case .oldPlaceTaken: "something else is in its old place"
        }
    }

    private static func reason(_ problem: UndoEvent.Problem) -> String {
        switch problem {
        case .changed: "it changed after the preview"
        case .notLogged: "the log could not be written"
        case .system(let code): String(cString: strerror(code))
        case .trash(let message): "it could not be put in the Trash: \(quoted(message))"
        }
    }

    private static func reason(_ problem: ApplyEvent.Problem) -> String {
        switch problem {
        case .nameTaken: "something with this name appeared, and was left as it is"
        case .sourceChanged: "the source changed after the preview"
        case .verificationFailed: "the copy does not match the source"
        case .noLongerIdentical: "it is no longer identical to the file that was to stand for it"
        case .interrupted: "interrupted"
        case .notLogged: "the log could not be written"
        case .metadata(let message): "metadata was not written: \(quoted(message))"
        case .system(let code): String(cString: strerror(code))
        }
    }

    /// Names come from memory cards, so anything that could disturb the terminal is escaped.
    static func quoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator:
                result += "\\u{\(String(scalar.value, radix: 16))}"
            default:
                if scalar == "\"" || scalar == "\\" { result += "\\" }
                result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }

    private static func reason(_ reason: ImportPlan.LeftOut.Reason) -> String {
        switch reason {
        case .noDate: "no capture date"
        case .unreadable: "it cannot be read"
        case .nameTooLong: "its name would be too long"
        case .noFreeName: "no free name was found"
        case .blocked(let path): "\(quoted(path)) is not a folder that can be used"
        }
    }

    private static func reason(_ reason: SkippedItem.Reason) -> String {
        switch reason {
        case .symlink: "symlink"
        case .hidden: "hidden"
        case .unsupported: "not a photo or sidecar"
        case .notAFile: "not a regular file"
        case .unreadable: "it cannot be read"
        case .badName: "its name is not valid UTF-8"
        case .review: "files set aside by Lightproof"
        }
    }
}
