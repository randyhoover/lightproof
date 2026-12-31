// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import LightproofCore

@main
struct Main {
    static func main() {
        switch Command(arguments: Array(CommandLine.arguments.dropFirst())) {
        case .help:
            print(Command.helpText)
        case .version:
            print(Lightproof.version)
        case .plan(let source, let destination, let template, let event, let date):
            do {
                let layout = try Layout(template: template, event: event)
                let plan = try ImportPlan.make(
                    source: absolute(source), destination: absolute(destination), layout: layout,
                    date: date, using: ExifTool.locate())
                for line in Report.lines(plan) { print(line) }
            } catch {
                fail("\(error)", status: EXIT_FAILURE)
            }
        case .unknown(let argument):
            // debugDescription escapes control characters before they reach the terminal.
            usageError("unknown argument \(argument.debugDescription)")
        case .misused(let reason):
            usageError(reason)
        }
    }

    private static func absolute(_ path: String) -> String {
        path.hasPrefix("/") ? path : FileManager.default.currentDirectoryPath + "/" + path
    }

    private static func usageError(_ message: String) -> Never {
        fail("\(message)\nRun 'lightproof --help' for usage.", status: EX_USAGE)
    }

    private static func fail(_ message: String, status: Int32) -> Never {
        FileHandle.standardError.write(Data("lightproof: \(message)\n".utf8))
        exit(status)
    }
}
