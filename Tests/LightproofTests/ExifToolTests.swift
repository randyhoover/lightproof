// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import LightproofCore

/// A temporary folder, removed afterwards.
private final class Folder {
    let url: URL
    var path: String { url.path(percentEncoded: false) }

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "lightproof-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        try setMode(0o755)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func setMode(_ mode: Int, of name: String = "") throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: mode], ofItemAtPath: path + name)
    }

    /// Makes a stand-in ExifTool that only reports `version`.
    @discardableResult
    func addExifTool(version: String) throws -> String {
        try FileManager.default.createDirectory(
            at: url.appending(path: "lib"), withIntermediateDirectories: false)
        try setMode(0o755, of: "lib")
        try Data().write(to: url.appending(path: "lib/Module.pm"))
        try setMode(0o644, of: "lib/Module.pm")
        // Only answers if config files are turned off first.
        let perl = "die unless $ARGV[0] eq '-config' && $ARGV[1] eq ''; print \"\(version)\\n\";\n"
        try Data(perl.utf8).write(to: url.appending(path: "exiftool"))
        try setMode(0o755, of: "exiftool")
        return path + "exiftool"
    }
}

/// Tests may own their own files; the app only trusts root.
private let testOwners: Set<uid_t> = [0, getuid()]

private func locateInstalled(_ path: String, owners: Set<uid_t> = testOwners) throws -> ExifTool {
    try ExifTool.locate(bundled: nil, installed: path, owners: owners)
}

@Suite struct ExifToolLocationTests {
    @Test func reportsMissing() throws {
        let folder = try Folder()
        #expect(throws: ExifToolError.notFound) {
            try locateInstalled(folder.path + "exiftool")
        }
    }

    @Test func acceptsATrustedCopy() throws {
        let folder = try Folder()
        let tool = try locateInstalled(folder.addExifTool(version: "13.50"))
        #expect(tool.version == "13.50")
    }

    @Test(arguments: ["13.49", "12.99", "9.99"])
    func refusesOldVersions(version: String) throws {
        let folder = try Folder()
        let script = try folder.addExifTool(version: version)
        #expect(throws: ExifToolError.tooOld(version: version)) { try locateInstalled(script) }
    }

    @Test(arguments: ["", "13", "13.5", "13.50 beta"])
    func refusesUnreadableVersions(version: String) throws {
        let folder = try Folder()
        let script = try folder.addExifTool(version: version)
        #expect(throws: ExifToolError.unknownVersion) { try locateInstalled(script) }
    }

    @Test(arguments: ["", "exiftool", "lib", "lib/Module.pm"], [0o020, 0o002])
    func refusesWritableByOthers(name: String, bit: Int) throws {
        let folder = try Folder()
        let script = try folder.addExifTool(version: "13.50")
        try folder.setMode(0o755 | bit, of: name)
        #expect { try locateInstalled(script) } throws: { isUntrusted($0) }
    }

    @Test func refusesAnotherOwner() throws {
        let folder = try Folder()
        let script = try folder.addExifTool(version: "13.50")
        #expect { try locateInstalled(script, owners: [0]) } throws: { isUntrusted($0) }
    }

    @Test func refusesAWritingACL() throws {
        let folder = try Folder()
        let script = try folder.addExifTool(version: "13.50")
        let chmod = try Subprocess.run("/bin/chmod", arguments: ["+a", "everyone allow write", script])
        try #require(chmod.status == 0)
        #expect { try locateInstalled(script) } throws: { isUntrusted($0) }
    }

    @Test func followsASymlinkToItsTarget() throws {
        let target = try Folder()
        let link = try Folder()
        let script = try target.addExifTool(version: "13.50")
        try FileManager.default.createSymbolicLink(
            atPath: link.path + "exiftool", withDestinationPath: script)
        let tool = try locateInstalled(link.path + "exiftool")
        #expect(tool.path.hasSuffix(target.url.lastPathComponent + "/exiftool"))

        try target.setMode(0o777)
        #expect { try locateInstalled(link.path + "exiftool") } throws: { isUntrusted($0) }
    }

    @Test func prefersTheBundledCopy() throws {
        let bundled = try Folder()
        let installed = try Folder()
        let tool = try ExifTool.locate(
            bundled: bundled.addExifTool(version: "13.60"),
            installed: installed.addExifTool(version: "13.50"),
            owners: testOwners)
        #expect(tool.version == "13.60")
    }

    @Test func findsTheBundledCopyOnlyInsideAnApp() {
        #expect(
            ExifTool.bundledPath(
                forExecutable: URL(filePath: "/x/Lightproof.app/Contents/Helpers/lightproof"))
                == "/x/Lightproof.app/Contents/Resources/ExifTool/exiftool")
        #expect(ExifTool.bundledPath(forExecutable: URL(filePath: "/x/bin/lightproof")) == nil)
    }

    private func isUntrusted(_ error: any Error) -> Bool {
        if case ExifToolError.untrusted = error { true } else { false }
    }
}

/// A real ExifTool: the one CI downloads, or the installed one.
private let realScript =
    ProcessInfo.processInfo.environment["LIGHTPROOF_TEST_EXIFTOOL"] ?? ExifTool.installedPath
private let hasRealScript = FileManager.default.fileExists(atPath: realScript)
private let onCI = ProcessInfo.processInfo.environment["CI"] != nil

@Suite struct ExifToolRunTests {
    @Test(.enabled(if: onCI)) func ciHasExifTool() {
        #expect(hasRealScript)
    }

    @Test(
        .enabled(if: hasRealScript),
        arguments: [
            "-ver.jpg", "-Artist=intruder.jpg", "new\nline.jpg", "two\n-Artist=intruder\n.jpg",
            "-@", " lead and trail ", "pipe.jpg|", "$(touch x);`x`.jpg", "Jos\u{00E9}.jpg",
        ])
    func hostileNamesStayFileNames(name: String) throws {
        let folder = try Folder()
        let file = URL(filePath: name, relativeTo: folder.url)
        try writeJPEG(to: file)

        let tool = try realExifTool()
        let written = try tool.run(
            options: ["-overwrite_original", "-Artist=Jos\u{00E9}\n-Copyright=x"], files: [file])
        #expect(written.status == 0)

        let read = try tool.run(options: ["-j", "-Artist", "-Copyright"], files: [file])
        let tags = try #require(
            JSONSerialization.jsonObject(with: read.standardOutput) as? [[String: String]])
        #expect(tags.count == 1)
        // Compare bytes: Swift treats composed and decomposed text as equal.
        #expect(tags[0]["Artist"].map { Array($0.utf8) } == Array("Jos\u{00E9}\n-Copyright=x".utf8))
        #expect(tags[0]["Copyright"] == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
    }

    @Test(.enabled(if: hasRealScript)) func refusesNonFileAndNulArguments() throws {
        let tool = try realExifTool()
        #expect(throws: ExifToolError.invalidArgument) {
            try tool.run(options: [], files: [URL(string: "https://example.com/a.jpg")!])
        }
        #expect(throws: ExifToolError.invalidArgument) {
            try tool.run(options: ["-Artist=a\0b"], files: [])
        }
    }

    private func realExifTool() throws -> ExifTool {
        try ExifTool.locate(bundled: realScript, installed: "", owners: [])
    }

    /// A made-up one-pixel picture.
    private func writeJPEG(to url: URL) throws {
        let context = try #require(
            CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let data = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        try (data as Data).write(to: url)
    }
}

@Suite struct SubprocessTests {
    @Test func drainsBothPipesAndGivesNoEnvironment() throws {
        let output = try Subprocess.run(
            "/usr/bin/perl",
            arguments: ["-e", "print STDERR 'e' x 200000; print 'o' x 200000; exit(%ENV ? 1 : 3)"])
        #expect(output.standardOutput.count == 200_000)
        #expect(output.standardError.count == 200_000)
        #expect(output.status == 3)
    }
}
