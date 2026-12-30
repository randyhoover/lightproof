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
        case .unknown(let argument):
            // debugDescription escapes control characters before they reach the terminal.
            let message = "lightproof: unknown argument \(argument.debugDescription)\n"
                + "Run 'lightproof --help' for usage.\n"
            FileHandle.standardError.write(Data(message.utf8))
            exit(EX_USAGE)
        }
    }
}
