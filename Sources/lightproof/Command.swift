// SPDX-License-Identifier: GPL-3.0-or-later

import LightproofCore

/// What the command line asked for.
enum Command: Equatable {
    case help
    case version
    case unknown(String)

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
        default:
            self = .unknown(first)
        }
    }

    static let helpText = """
        Sort photos, tag film scans and organize Lightroom Classic.

        Usage: lightproof [option]

        Options:
          -h, --help    Show this help.
          --version     Show the version.

        No photo commands are available yet.
        """
}
