// SPDX-License-Identifier: GPL-3.0-or-later

import LightproofCore

/// What the command line asked for.
enum Command: Equatable {
    struct Request: Equatable {
        var source: String
        var destination: String
        /// Nil for the default, which depends on whether there is a roll sheet.
        var layout: String?
        var event: String?
        var date = DateTag.original
        var moveSources = false
        var roll: String?
    }

    case help
    case version
    case plan(Request)
    /// Preview, ask, then do it.
    case apply(Request)
    /// Preview the undo of a run, ask, then do it. Without a name, the latest run.
    case undo(run: String?, toTrash: Bool)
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
        case "plan", "apply":
            self = .parseImport(first, Array(arguments.dropFirst()))
        case "undo":
            self = .parseUndo(Array(arguments.dropFirst()))
        default:
            self = .unknown(first)
        }
    }

    private static func parseUndo(_ arguments: [String]) -> Command {
        var run: String?
        var toTrash = false
        for argument in arguments {
            if argument == "--trash" {
                toTrash = true
            } else if argument.hasPrefix("-") {
                return .unknown(argument)
            } else if run != nil || argument.isEmpty {
                return .misused("undo takes at most one run")
            } else {
                run = argument
            }
        }
        return .undo(run: run, toTrash: toTrash)
    }

    private static func parseImport(_ name: String, _ arguments: [String]) -> Command {
        var folders: [String] = []
        var options: [String: String] = [:]
        var date = DateTag.original
        var moveSources = false
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            if argument == "--event" || argument == "--layout" || argument == "--roll" {
                guard options[argument] == nil, let value = rest.popFirst() else {
                    return .misused("\(argument) needs one value")
                }
                options[argument] = value
            } else if argument == "--use-create-date" {
                date = .created
            } else if argument == "--move-sources" {
                moveSources = true
            } else if argument.hasPrefix("-") {
                return .unknown(argument)
            } else {
                folders.append(argument)
            }
        }
        guard folders.count == 2, !folders.contains("") else {
            return .misused("\(name) needs a source folder and a destination folder")
        }
        if options["--roll"] != nil && date == .created {
            return .misused("--use-create-date has no effect with --roll, which gives the date")
        }
        let request = Request(
            source: folders[0], destination: folders[1],
            layout: options["--layout"], event: options["--event"],
            date: date, moveSources: moveSources, roll: options["--roll"])
        return name == "apply" ? .apply(request) : .plan(request)
    }

    static let helpText = """
        Sort photos, tag film scans and organize Lightroom Classic.

        Usage: lightproof plan <source> <destination> [options]
               lightproof apply <source> <destination> [options]
               lightproof undo [<run>] [--trash]
               lightproof [option]

        Commands:
          plan          Show what an import would do. Nothing is written.
          apply         Show the plan, ask, then copy and verify.
          undo          Show what undoing a run would do, ask, then do it. Without <run>,
                        the latest run that has something to undo.

        Options:
          --event <name>        Event name for the folder layout.
          --roll <file>         Film scans of one roll, described in a .json or .csv file.
          --layout <template>   Folders below the destination. Default: \(Layout.defaultTemplate)
                                Also: {month}, {day}. With --roll, {stock} and {camera},
                                and the default is \(Layout.defaultFilmTemplate)
          --use-create-date     File by CreateDate, not DateTimeOriginal. For film scans.
          --move-sources        After every copy is verified, move the sources into a
                                "Lightproof Review" folder on the same drive.
          --trash               With undo: put created files in the Trash, not in a
                                "Lightproof Review" folder.
          -h, --help            Show this help.
          --version             Show the version.
        """
}
