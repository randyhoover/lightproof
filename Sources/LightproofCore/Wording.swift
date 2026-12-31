// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin

/// How names and reasons are put into words, the same in the command line tool and the app.
public enum Wording {
    /// Names come from memory cards, so characters that could disturb a terminal or reorder what
    /// is on screen are spelled out.
    public static func visible(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator:
                result += "\\u{\(String(scalar.value, radix: 16))}"
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// In quotes, with nothing inside that could be read as the closing one.
    public static func quoted(_ text: String) -> String {
        var escaped = ""
        for scalar in text.unicodeScalars {
            if scalar == "\"" || scalar == "\\" { escaped += "\\" }
            escaped.unicodeScalars.append(scalar)
        }
        return "\"" + visible(escaped) + "\""
    }
}

extension ImportPlan.LeftOut.Reason: CustomStringConvertible {
    public var description: String {
        switch self {
        case .noDate: "no capture date"
        case .unreadable: "it cannot be read"
        case .nameTooLong: "its name would be too long"
        case .noFreeName: "no free name was found"
        case .blocked(let path): "\(Wording.quoted(path)) is not a folder that can be used"
        }
    }
}

extension SkippedItem.Reason: CustomStringConvertible {
    public var description: String {
        switch self {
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

extension ApplyEvent.Problem: CustomStringConvertible {
    public var description: String {
        switch self {
        case .nameTaken: "something with this name appeared, and was left as it is"
        case .sourceChanged: "the source changed after the preview"
        case .verificationFailed: "the copy does not match the source"
        case .noLongerIdentical: "it is no longer identical to the file that was to stand for it"
        case .interrupted: "interrupted"
        case .notLogged: "the log could not be written"
        case .metadata(let message): "metadata was not written: \(Wording.quoted(message))"
        case .system(let code): String(cString: strerror(code))
        }
    }
}

extension UndoEvent.Problem: CustomStringConvertible {
    public var description: String {
        switch self {
        case .changed: "it changed after the preview"
        case .notLogged: "the log could not be written"
        case .system(let code): String(cString: strerror(code))
        case .trash(let message): "it could not be put in the Trash: \(Wording.quoted(message))"
        }
    }
}

extension UndoPlan.Kept.Reason: CustomStringConvertible {
    public var description: String {
        switch self {
        case .changed: "changed since the run"
        case .missing: "not there any more"
        case .oldPlaceTaken: "something else is in its old place"
        }
    }
}

extension ApplyResult {
    /// What a run of `plan` did, in a sentence or two.
    public func summary(of plan: ImportPlan) -> String {
        var copied = 0
        var moved = 0
        var failed = 0
        var tagged = 0
        for event in events {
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
        if isStopped { summary += " Stopped before the end." }
        if moved > 0 {
            summary += " \(moved) of \(plan.moves.count) sources moved."
        } else if !plan.moves.isEmpty {
            summary += " No sources were moved."
        }
        return summary
    }
}

extension UndoResult {
    public func summary(of plan: UndoPlan) -> String {
        var returned = 0
        var removed = 0
        var failed = 0
        for event in events {
            switch event {
            case .returned: returned += 1
            case .removed: removed += 1
            case .failed: failed += 1
            }
        }
        var summary =
            "\(returned) of \(plan.returns.count) sources returned, "
            + "\(removed) of \(plan.removals.count) files removed, \(failed) failed."
        if isStopped { summary += " Stopped before the end." }
        return summary
    }
}
