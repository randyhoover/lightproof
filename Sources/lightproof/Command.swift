// SPDX-License-Identifier: GPL-3.0-or-later

import LightproofCore

/// What the command line asked for.
enum Command: Equatable {
    case help
    case version
    case plan(
        source: String, destination: String, layout: String, event: String?, date: DateTag)
    case unknown(String)
    case misused(String)

    /// Parses the arguments that follow the program name.
    init(arguments: [String]) {
        guard let first = arguments.first else {
            self = .help
            return
        }
        switch first {
        case "-h", "--help", "help":
            self = arguments.count == 1 ? .help : .unknown(arguments[1])
        case "--version":
            self = arguments.count == 1 ? .version : .unknown(arguments[1])
        case "plan":
            self = .parsePlan(Array(arguments.dropFirst()))
        default:
            self = .unknown(first)
        }
    }

    private static func parsePlan(_ arguments: [String]) -> Command {
        var folders: [String] = []
        var options: [String: String] = [:]
        var date = DateTag.original
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            if argument == "--event" || argument == "--layout" {
                guard options[argument] == nil, let value = rest.popFirst() else {
                    return .misused("\(argument) needs one value")
                }
                options[argument] = value
            } else if argument == "--use-create-date" {
                date = .created
            } else if argument.hasPrefix("-") {
                return .unknown(argument)
            } else {
                folders.append(argument)
            }
        }
        guard folders.count == 2, !folders.contains("") else {
            return .misused("plan needs a source folder and a destination folder")
        }
        return .plan(
            source: folders[0], destination: folders[1],
            layout: options["--layout"] ?? Layout.defaultTemplate, event: options["--event"],
            date: date)
    }

    static let helpText = """
        Sort photos, tag film scans and organize Lightroom Classic.

        Usage: lightproof plan <source> <destination> [--event <name>] [--layout <template>]
                        [--use-create-date]
               lightproof [option]

        Commands:
          plan          Show what an import would do. Nothing is written.

        Options:
          --event <name>        Event name for the folder layout.
          --layout <template>   Folders below the destination. Default: \(Layout.defaultTemplate)
                                Also: {month}, {day}.
          --use-create-date     File by CreateDate, not DateTimeOriginal. For film scans.
          -h, --help            Show this help.
          --version             Show the version.
        """
}
