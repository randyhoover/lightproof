// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation

/// Where files are set aside instead of being deleted.
enum Review {
    static let folderName = "Lightproof Review"
    /// Copies have this name until they are verified.
    static let partialPrefix = ".lightproof-partial-"

    /// A folder name for one run, from the local time.
    static func runName(at date: Date = Date()) -> String {
        var time = time_t(date.timeIntervalSince1970)
        var parts = tm()
        localtime_r(&time, &parts)
        return String(
            format: "%04d-%02d-%02d_%02d-%02d-%02d", parts.tm_year + 1900, parts.tm_mon + 1,
            parts.tm_mday, parts.tm_hour, parts.tm_min, parts.tm_sec)
    }

    /// Where a file inside the destination is set aside, keeping its place below it.
    static func path(for path: String, in destination: String, run: String) -> String {
        let root = destination == "/" ? "" : destination
        var relative = String(decoding: path.utf8.dropFirst(root.utf8.count), as: UTF8.self)
        // Without the leading dot, so that it can be seen.
        relative = relative.replacingOccurrences(
            of: "/" + partialPrefix, with: "/" + partialPrefix.dropFirst())
        return "\(root)/\(folderName)/\(run)\(relative)"
    }

    /// The folder that sources are moved into, and the existing folder it is made in. It is beside
    /// the source folder, or inside it if that is the top of a drive.
    static func forSources(of source: String, run: String) -> (anchor: String, folder: String)? {
        guard let resolved = realpath(source, nil) else { return nil }
        defer { free(resolved) }
        let real = String(cString: resolved)
        let parent = (real as NSString).deletingLastPathComponent

        var status = stat()
        var parentStatus = stat()
        guard lstat(real, &status) == 0, lstat(parent, &parentStatus) == 0 else { return nil }
        if parent != real && parentStatus.st_dev == status.st_dev {
            let name = (real as NSString).lastPathComponent
            return (parent, "\(parent == "/" ? "" : parent)/\(folderName)/\(run)/\(name)")
        }
        return (real, "\(real == "/" ? "" : real)/\(folderName)/\(run)")
    }
}
