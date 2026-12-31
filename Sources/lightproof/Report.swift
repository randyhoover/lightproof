// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import LightproofCore

/// A plan as text, one line for every action.
enum Report {
    static func lines(_ plan: ImportPlan) -> [String] {
        var lines = plan.newFolders.map { "create  \(quoted($0))" }
        lines += plan.copies.map { copy in
            var line = "copy    \(quoted(copy.source)) -> \(quoted(copy.destination))"
            if copy.isRenamed { line += "  [numbered: name taken]" }
            if copy.isUnreadable { line += "  [warning: ExifTool could not read it]" }
            return line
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

    static func line(_ event: ApplyEvent) -> String {
        switch event {
        case .createdFolder(let path): "created \(quoted(path))"
        case .copied(let source, let destination, _):
            "copied  \(quoted(source)) -> \(quoted(destination))  [verified]"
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
        for event in result.events {
            switch event {
            case .copied: copied += 1
            case .movedSource: moved += 1
            case .failed: failed += 1
            default: break
            }
        }
        var summary = "\(copied) of \(plan.copies.count) copied and verified, \(failed) failed."
        if result.isStopped { summary += " Stopped before the end." }
        if moved > 0 {
            summary += " \(moved) of \(plan.moves.count) sources moved."
        } else if !plan.moves.isEmpty {
            summary += " No sources were moved."
        }
        return summary
    }

    private static func reason(_ problem: ApplyEvent.Problem) -> String {
        switch problem {
        case .nameTaken: "something with this name appeared, and was left as it is"
        case .sourceChanged: "the source changed after the preview"
        case .verificationFailed: "the copy does not match the source"
        case .noLongerIdentical: "it is no longer identical to the file that was to stand for it"
        case .interrupted: "interrupted"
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
