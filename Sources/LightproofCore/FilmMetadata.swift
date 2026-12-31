// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Writes what a roll sheet says into one new file, which must be Lightproof's own temporary file.
struct FilmMetadata {
    struct Failure: Error {
        let message: String
    }

    let roll: RollSheet
    let tool: ExifTool

    /// Rewrites a verified, not yet named, copy of a picture or sidecar.
    func write(into path: String, taken: CaptureDate, isSidecar: Bool) throws(Failure) {
        let caption = try hasCaption(path) ? nil : self.caption
        // -P keeps the modification date. ExifTool replaces only the file it is given.
        try run(
            ["-P", "-overwrite_original"] + tags(taken, isSidecar: isSidecar, caption: caption),
            files: [URL(filePath: path)])
        try check(path, taken: taken, isSidecar: isSidecar)
    }

    /// Makes a sidecar where there is nothing yet. ExifTool refuses a name that is taken.
    func createSidecar(at path: String, taken: CaptureDate) throws(Failure) {
        try run(tags(taken, isSidecar: true, caption: caption) + ["-o", path], files: [])
        try check(path, taken: taken, isSidecar: true)
    }

    private var caption: String {
        var text = "Film: \(roll.stock) (ISO \(roll.iso))."
        if let lab = roll.lab { text += " Lab: \(lab)." }
        return text
    }

    private func tags(_ taken: CaptureDate, isSidecar: Bool, caption: String?) -> [String] {
        let date = Self.exif(taken)
        // An empty value removes the tag: the scanner's maker does not belong to this camera.
        let make = roll.cameraMake ?? ""
        var tags = [
            "-XMP-tiff:Make=\(make)", "-XMP-tiff:Model=\(roll.cameraModel)",
            "-XMP-exif:ISO=\(roll.iso)", "-XMP-exif:DateTimeOriginal=\(date)",
            "-XMP-photoshop:DateCreated=\(date)",
        ]
        if let lens = roll.lens {
            tags += ["-XMP-exifEX:LensModel=\(lens)", "-XMP-aux:Lens=\(lens)"]
        }
        if !isSidecar {
            tags += [
                "-EXIF:Make=\(make)", "-EXIF:Model=\(roll.cameraModel)", "-EXIF:ISO=\(roll.iso)",
                "-EXIF:DateTimeOriginal=\(date)",
                // These belonged to the time that is being replaced.
                "-EXIF:OffsetTimeOriginal=", "-EXIF:SubSecTimeOriginal=",
            ]
            if let lens = roll.lens { tags.append("-EXIF:LensModel=\(lens)") }
        }
        for keyword in ["Film: \(roll.stock)"] + (roll.lab.map { ["Lab: \($0)"] } ?? []) {
            // Removed and added, so that it is there once, beside the others.
            tags += ["-XMP-dc:Subject-=\(keyword)", "-XMP-dc:Subject+=\(keyword)"]
        }
        if let caption { tags.append("-XMP-dc:Description=\(caption)") }
        return tags
    }

    private func hasCaption(_ path: String) throws(Failure) -> Bool {
        let found = try read(
            ["-XMP-dc:Description", "-EXIF:ImageDescription", "-IPTC:Caption-Abstract"], of: path)
        return found.contains { key, value in
            key != "SourceFile" && !"\(value)".trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// ExifTool can succeed and still leave a tag out, so look.
    private func check(_ path: String, taken: CaptureDate, isSidecar: Bool) throws(Failure) {
        let group = isSidecar ? "XMP" : "EXIF"
        let found = try read(["-\(group):DateTimeOriginal", "-\(group):ISO"], of: path)
        guard found["\(group):DateTimeOriginal"] as? String == Self.exif(taken),
            (found["\(group):ISO"] as? NSNumber)?.intValue == roll.iso
        else { throw Failure(message: "the metadata did not read back as written") }
    }

    private func read(_ tags: [String], of path: String) throws(Failure) -> [String: Any] {
        let output = try run(["-j", "-G0"] + tags, files: [URL(filePath: path)])
        let json = try? JSONSerialization.jsonObject(with: output.standardOutput)
        guard let found = (json as? [[String: Any]])?.first else {
            throw Failure(message: "ExifTool gave no answer")
        }
        return found
    }

    @discardableResult
    private func run(_ options: [String], files: [URL]) throws(Failure) -> Subprocess.Output {
        let output: Subprocess.Output
        do {
            output = try tool.run(options: options, files: files)
        } catch {
            throw Failure(message: error.description)
        }
        guard output.status == 0 else {
            let message = String(decoding: output.standardError, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure(message: message.isEmpty ? "ExifTool failed" : message)
        }
        return output
    }

    private static func exif(_ date: CaptureDate) -> String {
        String(
            format: "%04d:%02d:%02d %02d:%02d:%02d", date.year, date.month, date.day, date.hour,
            date.minute, date.second)
    }
}
