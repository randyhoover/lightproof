// SPDX-License-Identifier: GPL-3.0-or-later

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
