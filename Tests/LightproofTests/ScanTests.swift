// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import LightproofCore

/// A temporary source folder holding made-up files, removed afterwards.
final class Source {
    let url: URL
    let path: String

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "lightproof-scan-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        path = String(url.path(percentEncoded: false).dropLast())
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func add(_ name: String, _ data: Data = Data()) throws {
        let file = url.appending(path: name)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    func link(_ name: String, to target: String) throws {
        try FileManager.default.createSymbolicLink(
            atPath: path + "/" + name, withDestinationPath: target)
    }

    /// Paths relative to the folder.
    func relative(_ paths: [String]) -> [String] {
        paths.map { String($0.dropFirst(path.count + 1)) }
    }

    /// Everything that a write would change.
    func snapshot() throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: path).sorted().map { name in
            let item = path + "/" + name
            let attributes = try FileManager.default.attributesOfItem(atPath: item)
            let contents = FileManager.default.contents(atPath: item)?.base64EncodedString()
            return "\(name) \(attributes[.modificationDate]!) \(attributes[.posixPermissions]!) "
                + (contents ?? "")
        }
    }
}

/// A made-up one-pixel picture.
func picture(_ type: String) throws -> Data {
    let context = try #require(
        CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let data = NSMutableData()
    let destination = try #require(
        CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
}

@Suite struct ScanWalkTests {
    private func groups(_ source: Source) throws -> [[String]] {
        Scan.group(try Scan.walk(source.path).0).map { source.relative($0.files.map(\.path)) }
    }

    @Test func groupsByFolderAndBaseName() throws {
        let source = try Source()
        for name in [
            "a/IMG_1.CR3", "a/img_1.jpg", "a/IMG_1.xmp", "a/IMG_2.NEF", "a/IMG_2.NEF.xmp",
            "b/IMG_1.jpg",
        ] {
            try source.add(name)
        }
        #expect(
            try groups(source) == [
                ["a/IMG_1.CR3", "a/img_1.jpg", "a/IMG_1.xmp"],
                ["a/IMG_2.NEF", "a/IMG_2.NEF.xmp"],
                ["b/IMG_1.jpg"],
            ])
    }

    @Test func doesNotFollowSymlinks() throws {
        let outside = try Source()
        try outside.add("secret.jpg")
        let source = try Source()
        try source.link("folder", to: outside.path)
        try source.link("file.jpg", to: outside.path + "/secret.jpg")

        let (files, skipped) = try Scan.walk(source.path)
        #expect(files.isEmpty)
        #expect(source.relative(skipped.map(\.path)) == ["file.jpg", "folder"])
        #expect(skipped.allSatisfy { $0.reason == .symlink })
    }

    @Test(arguments: ["", "/", "//"])
    func refusesASymlinkAsSource(suffix: String) throws {
        let target = try Source()
        let source = try Source()
        try source.link("card", to: target.path)
        #expect(throws: ScanError.self) { try Scan.walk(source.path + "/card" + suffix) }
    }

    @Test func refusesAFileAndAMissingFolder() throws {
        let source = try Source()
        try source.add("a.jpg")
        #expect(throws: ScanError.self) { try Scan.walk(source.path + "/a.jpg") }
        #expect(throws: ScanError.self) { try Scan.walk(source.path + "/none") }
    }

    @Test func reportsWhatItLeavesOut() throws {
        let source = try Source()
        try source.add("clip.mov")
        try source.add("._IMG_1.jpg")
        try source.add(".Trashes/IMG_9.jpg")
        try source.add("locked/IMG_2.jpg")
        try #require(mkfifo(source.path + "/pipe.jpg", 0o600) == 0)
        try #require(chmod(source.path + "/locked", 0) == 0)
        defer { chmod(source.path + "/locked", 0o755) }

        let (files, skipped) = try Scan.walk(source.path)
        #expect(files.isEmpty)
        #expect(
            source.relative(skipped.map(\.path))
                == [".Trashes", "._IMG_1.jpg", "clip.mov", "locked", "pipe.jpg"])
        #expect(skipped.map(\.reason) == [.hidden, .hidden, .unsupported, .unreadable, .notAFile])
    }
}

@Suite struct CaptureDateTests {
    @Test(arguments: ["2024:02:29 23:59:59", "2024:02:29 23:59:59.12+05:30"])
    func reads(text: String) throws {
        let date = try #require(CaptureDate(exif: text))
        let parts: [Int] = [date.year, date.month, date.day, date.hour]
        #expect(parts == [2024, 2, 29, 23] as [Int])
    }

    @Test(arguments: [
        "", "0000:00:00 00:00:00", "    :  :     :  :  ", "2025:02:29 10:00:00",
        "2025:13:01 10:00:00", "2025:01:01", "2025:01:01 24:00:00", "2025-01-01 10:00:00",
    ])
    func rejects(text: String) {
        #expect(CaptureDate(exif: text) == nil)
    }

    @Test func namesTheCameraOnce() {
        #expect(Metadata.camera(make: "Canon", model: "Canon EOS R5") == "Canon EOS R5")
        #expect(Metadata.camera(make: "NIKON CORPORATION", model: "NIKON Z 6") == "NIKON Z 6")
        #expect(Metadata.camera(make: "FUJIFILM", model: "X-T5") == "FUJIFILM X-T5")
        #expect(Metadata.camera(make: nil, model: nil) == nil)
    }
}

/// A real ExifTool: the one CI downloads, or the installed one.
let script =
    ProcessInfo.processInfo.environment["LIGHTPROOF_TEST_EXIFTOOL"] ?? ExifTool.installedPath

@Suite(.enabled(if: FileManager.default.fileExists(atPath: script)))
struct ScanMetadataTests {
    private let tool: ExifTool

    init() throws {
        tool = try ExifTool.locate(bundled: script, installed: "", owners: [])
    }

    private func tag(_ source: Source, _ name: String, _ tags: [String]) throws {
        let output = try tool.run(
            options: ["-overwrite_original"] + tags, files: [URL(filePath: source.path + "/" + name)])
        try #require(output.status == 0)
    }

    @Test func readsDateAndCameraWithoutWriting() throws {
        let source = try Source()
        // ExifTool goes by content, so a made-up TIFF stands in for a RAW file.
        try source.add("IMG_1.dng", picture("public.tiff"))
        try source.add("Jos\u{00E9}\n-x.jpg", picture("public.jpeg"))
        try tag(
            source, "IMG_1.dng",
            ["-EXIF:DateTimeOriginal=2024:05:06 07:08:09", "-Make=Acme", "-Model=One"])
        try tag(source, "Jos\u{00E9}\n-x.jpg", ["-EXIF:DateTimeOriginal=2023:01:02 03:04:05"])
        let before = try source.snapshot()

        let scan = try Scan.folder(source.url, using: tool)

        #expect(scan.groups.map(\.captureDate?.year) == [2024, 2023])
        #expect(scan.groups.map(\.camera) == ["Acme One", nil])
        #expect(scan.groups.flatMap(\.files).allSatisfy { !$0.isUnreadable })
        #expect(try source.snapshot() == before)
    }

    @Test func reportsMissingDatesInsteadOfGuessing() throws {
        let source = try Source()
        try source.add("none.jpg", picture("public.jpeg"))
        try source.add("scanned.jpg", picture("public.jpeg"))
        try tag(source, "scanned.jpg", ["-EXIF:CreateDate=2024:05:06 07:08:09"])
        try source.add("damaged.jpg", Data("not a picture".utf8))

        let scan = try Scan.folder(source.url, using: tool)

        #expect(scan.groupsWithoutDate.count == 3)
        #expect(
            scan.groups.flatMap(\.files).filter(\.isUnreadable).map(\.path)
                == [source.path + "/damaged.jpg"])
    }

    @Test func readsTheCreateDateOnlyWhenAsked() throws {
        let source = try Source()
        try source.add("both.jpg", picture("public.jpeg"))
        try source.add("original.jpg", picture("public.jpeg"))
        try tag(
            source, "both.jpg",
            ["-EXIF:DateTimeOriginal=2001:01:01 10:00:00", "-EXIF:CreateDate=2024:05:06 07:08:09"])
        try tag(source, "original.jpg", ["-EXIF:DateTimeOriginal=2001:01:01 10:00:00"])

        let usual = try Scan.folder(source.url, using: tool)
        let created = try Scan.folder(source.url, using: tool, date: .created)

        #expect(usual.groups.map(\.captureDate?.year) == [2001, 2001])
        #expect(created.groups.map(\.captureDate?.year) == [2024, nil])
    }

    @Test func usesTheSidecarOnlyWhenThePictureHasNoDate() throws {
        let source = try Source()
        let sidecar = { (date: String) in
            Data(
                """
                <x:xmpmeta xmlns:x="adobe:ns:meta/">
                <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
                <rdf:Description xmlns:exif="http://ns.adobe.com/exif/1.0/"
                  exif:DateTimeOriginal="\(date)"/>
                </rdf:RDF></x:xmpmeta>
                """.utf8)
        }
        try source.add("a.jpg", picture("public.jpeg"))
        try source.add("a.xmp", sidecar("2021-01-01T10:00:00"))
        try source.add("b.jpg", picture("public.jpeg"))
        try source.add("b.xmp", sidecar("2021-01-01T10:00:00"))
        try tag(source, "b.jpg", ["-EXIF:DateTimeOriginal=2022:01:01 10:00:00"])

        let scan = try Scan.folder(source.url, using: tool)

        #expect(scan.groups.map(\.captureDate?.year) == [2021, 2022])
    }
}
