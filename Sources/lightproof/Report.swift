// SPDX-License-Identifier: GPL-3.0-or-later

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
        lines += plan.duplicates.map {
            "same    \(quoted($0.source)) is identical to \(quoted($0.existing)), not copied"
        }
        lines += plan.leftOut.map { "leave   \(quoted($0.source)): \(reason($0.reason))" }
        lines += plan.skipped.map { "skip    \(quoted($0.path)): \(reason($0.reason))" }
        lines.append(
            "\(plan.copies.count) to copy, \(plan.duplicates.count) identical, "
                + "\(plan.leftOut.count) left out, \(plan.skipped.count) skipped. "
                + "Nothing was written.")
        return lines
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
        }
    }
}
