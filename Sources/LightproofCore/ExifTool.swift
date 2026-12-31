// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Why ExifTool could not be used.
public enum ExifToolError: Error, Equatable, CustomStringConvertible {
    case notFound
    case untrusted(path: String, reason: String)
    case tooOld(version: String)
    case unknownVersion
    case invalidArgument
    case failedToStart(code: Int32)

    public var description: String {
        switch self {
        case .notFound:
            "ExifTool was not found. Install it from https://exiftool.org."
        case .untrusted(let path, let reason):
            // debugDescription escapes control characters before they reach the terminal.
            "ExifTool was refused: \(path.debugDescription) is not safe because \(reason)."
        case .tooOld(let version):
            "ExifTool \(version) is too old. Version \(ExifTool.minimumVersion) or later is required."
        case .unknownVersion:
            "ExifTool did not report a version."
        case .invalidArgument:
            "An ExifTool argument or file name is not valid."
        case .failedToStart(let code):
            "ExifTool could not be run (error \(code))."
        }
    }
}

/// An ExifTool that has passed the checks for where it is and how old it is.
public struct ExifTool: Equatable, Sendable {
    /// Older versions are affected by CVE-2026-3102.
    public static let minimumVersion = "13.50"

    /// Where the official installer puts ExifTool.
    static let installedPath = "/usr/local/bin/exiftool"

    /// The system Perl. The script's `#!/usr/bin/env perl` line would search `PATH` instead.
    private static let perl = "/usr/bin/perl"

    public let path: String
    public let version: String

    /// Finds the copy bundled with Lightproof, then the officially installed one. Never `PATH`.
    public static func locate() throws(ExifToolError) -> ExifTool {
        try locate(
            bundled: Bundle.main.executableURL.flatMap(bundledPath(forExecutable:)),
            installed: installedPath,
            owners: [0])
    }

    /// The bundled copy is covered by the app's code signature. The installed one is not, so it
    /// must be writable by nobody but `owners`.
    static func locate(
        bundled: String?, installed: String, owners: Set<uid_t>
    ) throws(ExifToolError) -> ExifTool {
        if let bundled, FileManager.default.fileExists(atPath: bundled) {
            return try ExifTool(checkingVersionAt: bundled)
        }

        var status = stat()
        guard lstat(installed, &status) == 0 else { throw .notFound }
        let trust = TrustedPath(owners: owners)
        let script = try trust.resolve(installed)
        // Perl loads ExifTool's modules from here, so they matter as much as the script.
        try trust.checkTree((script as NSString).deletingLastPathComponent + "/lib")
        return try ExifTool(checkingVersionAt: script)
    }

    /// Where the bundled copy sits if `executable` is inside an app, following symlinks to it.
    static func bundledPath(forExecutable executable: URL) -> String? {
        var url = executable.resolvingSymlinksInPath()
        while url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
            if url.pathExtension == "app" {
                return url.appending(path: "Contents/Resources/ExifTool/exiftool")
                    .path(percentEncoded: false)
            }
        }
        return nil
    }

    private init(checkingVersionAt path: String) throws(ExifToolError) {
        let output = try Self.run(script: path, arguments: ["-ver"])
        let text = String(decoding: output.standardOutput, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard output.status == 0, text.wholeMatch(of: /[0-9]{1,4}\.[0-9]{2}/) != nil else {
            throw .unknownVersion
        }
        guard text.compare(Self.minimumVersion, options: .numeric) != .orderedAscending else {
            throw .tooOld(version: text)
        }
        self.path = path
        self.version = text
    }

    /// Runs ExifTool on `files`.
    ///
    /// Files are passed as absolute paths, so a name can never be read as an option. `options` must
    /// come from Lightproof; put any user text after the `=` of a `-Tag=value` option.
    func run(options: [String], files: [URL]) throws(ExifToolError) -> Subprocess.Output {
        var paths: [String] = []
        for file in files {
            let path = file.absoluteURL.path(percentEncoded: false)
            guard file.isFileURL, path.hasPrefix("/") else { throw .invalidArgument }
            paths.append(path)
        }
        return try Self.run(script: self.path, arguments: options + paths)
    }

    private static func run(
        script: String, arguments: [String]
    ) throws(ExifToolError) -> Subprocess.Output {
        // An empty -config, which must come first, stops ExifTool from running a config file.
        try Subprocess.run(perl, arguments: [script, "-config", ""] + arguments)
    }
}
