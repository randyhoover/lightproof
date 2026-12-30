// SPDX-License-Identifier: GPL-3.0-or-later

import LightproofCore
import Testing

@testable import lightproof

@Suite struct CommandTests {
    @Test(arguments: [[], ["-h"], ["--help"], ["help"]])
    func showsHelp(arguments: [String]) {
        #expect(Command(arguments: arguments) == .help)
    }

    @Test func showsVersion() {
        #expect(Command(arguments: ["--version"]) == .version)
    }

    @Test func rejectsUnknownArgument() {
        #expect(Command(arguments: ["import"]) == .unknown("import"))
    }

    @Test(arguments: ["--help", "--version"])
    func rejectsExtraArgument(option: String) {
        #expect(Command(arguments: [option, "extra"]) == .unknown("extra"))
    }

    @Test func versionIsSet() {
        #expect(!Lightproof.version.isEmpty)
    }
}
