// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Reads capture date and camera through ExifTool.
enum Metadata {
    /// Keeps the argument list well under the system's limit.
    private static let batch = 200

    /// Only reading options. `-G0` keeps EXIF, XMP and ExifTool's own errors apart.
    private static let options = [
        "-j", "-G0",
        "-EXIF:Make", "-XMP:Make",
        "-EXIF:Model", "-XMP:Model",
        "-ExifTool:Error", "-File:MIMEType",
    ]

    static func read(
        into files: inout [ScannedFile], date: DateTag, using tool: ExifTool
    ) throws(ExifToolError) {
        let dateOptions = ["-EXIF:\(date.rawValue)", "-XMP:\(date.rawValue)"]
        for start in stride(from: 0, to: files.count, by: batch) {
            let range = start..<min(start + batch, files.count)
            let output = try tool.run(
                options: options + dateOptions, files: files[range].map { URL(filePath: $0.path) })

            // ExifTool exits with an error if any one file fails, so go by what it returned.
            let json = try? JSONSerialization.jsonObject(with: output.standardOutput)
            var found: [[UInt8]: [String: Any]] = [:]
            for tags in json as? [[String: Any]] ?? [] {
                if let path = tags["SourceFile"] as? String { found[Array(path.utf8)] = tags }
            }

            for index in range {
                let path = URL(filePath: files[index].path).path(percentEncoded: false)
                guard let tags = found[Array(path.utf8)], tags["ExifTool:Error"] == nil,
                    files[index].kind == .sidecar || isPicture(tags)
                else {
                    files[index].isUnreadable = true
                    continue
                }
                files[index].captureDate = value(date.rawValue, in: tags)
                    .flatMap(CaptureDate.init(exif:))
                files[index].camera = camera(
                    make: value("Make", in: tags), model: value("Model", in: tags))
            }
        }
    }

    /// ExifTool goes by content, and reads a damaged picture as some other kind of file.
    private static func isPicture(_ tags: [String: Any]) -> Bool {
        (tags["File:MIMEType"] as? String)?.hasPrefix("image/") == true
    }

    /// The EXIF value, or else the XMP one, without control characters.
    private static func value(_ name: String, in tags: [String: Any]) -> String? {
        for group in ["EXIF", "XMP"] {
            // ExifTool writes values that look like numbers as JSON numbers.
            guard let value = tags["\(group):\(name)"] else { continue }
            var text = String.UnicodeScalarView()
            text += "\(value)".unicodeScalars.filter { $0.properties.generalCategory != .control }
            let trimmed = String(text).trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    /// The model, with the maker in front unless the model already names it.
    static func camera(make: String?, model: String?) -> String? {
        guard let model else { return make }
        guard let brand = make?.split(separator: " ").first,
            !model.lowercased().hasPrefix(brand.lowercased())
        else { return model }
        return "\(make!) \(model)"
    }
}
