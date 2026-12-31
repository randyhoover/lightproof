// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import LightproofCore

private let realScript =
    ProcessInfo.processInfo.environment["LIGHTPROOF_TEST_EXIFTOOL"] ?? ExifTool.installedPath

@Suite(.enabled(if: FileManager.default.fileExists(atPath: realScript)))
struct FilmMetadataTests {
    private let scans: Source
    private let library: Source
    private let logFolder: Source
    private let logs: LogStore
    private let tool: ExifTool

    init() throws {
        scans = try Source()
        library = try Source()
        logFolder = try Source()
        logs = LogStore(folder: logFolder.path)
        tool = try ExifTool.locate(bundled: realScript, installed: "", owners: [])
    }

    private let day = "Film/2024/2024-05-06_Portra 400_Nikon F3/"

    /// A made-up one-pixel picture.
    private func addPicture(_ name: String, type: String = "public.jpeg") throws {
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
        try scans.add(name, data as Data)
    }

    private func plan(lab: String = "Example Lab", move: Bool = false) throws -> ImportPlan {
        let roll = try RollSheet.parse(
            json: JSONSerialization.data(withJSONObject: [
                "camera_model": "F3", "camera_make": "Nikon", "lens": "50mm f/1.4",
                "stock": "Portra 400", "iso": 400, "lab": lab, "shoot_date": "2024-05-06",
            ]))
        let (files, skipped) = try Scan.walk(scans.path)
        return ImportPlan.make(
            scan: Scan(groups: Scan.group(files), skipped: skipped), source: scans.path,
            destination: library.path,
            layout: try Layout(template: Layout.defaultFilmTemplate, roll: roll),
            moveSources: move, roll: roll, tool: tool)
    }

    private func tags(_ name: String) throws -> [String: Any] {
        let output = try tool.run(
            options: ["-j", "-G1"], files: [URL(filePath: library.path + "/" + day + name)])
        let json = try JSONSerialization.jsonObject(with: output.standardOutput)
        return try #require((json as? [[String: Any]])?.first)
    }

    private func files() throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: library.path).sorted().filter {
            var isFolder: ObjCBool = false
            _ = FileManager.default.fileExists(
                atPath: library.path + "/" + $0, isDirectory: &isFolder)
            return !isFolder.boolValue
        }
    }

    @Test(arguments: [("jpg", "public.jpeg"), ("tif", "public.tiff")])
    func writesIntoCopiesOnlyAndKeepsFrameOrder(type: String, format: String) throws {
        try addPicture("2.\(type)", type: format)
        try addPicture("10.\(type)", type: format)
        let before = try scans.snapshot()

        let result = try plan().apply(logs: logs)

        #expect(result.isComplete)
        #expect(try scans.snapshot() == before)
        #expect(try files() == [day + "10.\(type)", day + "2.\(type)"])
        let first = try tags("2.\(type)")
        #expect(first["IFD0:Model"] as? String == "F3")
        #expect(first["IFD0:Make"] as? String == "Nikon")
        #expect(first["ExifIFD:LensModel"] as? String == "50mm f/1.4")
        #expect(first["ExifIFD:ISO"] as? Int == 400)
        #expect(first["ExifIFD:DateTimeOriginal"] as? String == "2024:05:06 12:00:00")
        #expect(
            first["XMP-dc:Subject"] as? [String] == ["Film: Portra 400", "Lab: Example Lab"])
        #expect(
            first["XMP-dc:Description"] as? String
                == "Film: Portra 400 (ISO 400). Lab: Example Lab.")
        #expect(
            try tags("10.\(type)")["ExifIFD:DateTimeOriginal"] as? String == "2024:05:06 12:00:01")
    }

    @Test func keepsACaptionAndTreatsValuesAsText() throws {
        try addPicture("1.jpg")
        _ = try tool.run(
            options: ["-overwrite_original", "-XMP-dc:Description=Mine"],
            files: [URL(filePath: scans.path + "/1.jpg")])

        #expect(try plan(lab: "</etc/hosts").apply(logs: logs).isComplete)

        let found = try tags("1.jpg")
        #expect(found["XMP-dc:Description"] as? String == "Mine")
        #expect((found["XMP-dc:Subject"] as? [String])?.contains("Lab: </etc/hosts") == true)
    }

    @Test(arguments: [false, true])
    func leavesRawAloneAndUsesASidecar(hasSidecar: Bool) throws {
        try scans.add("1.CR3", Data("raw".utf8))
        if hasSidecar {
            _ = try tool.run(
                options: ["-XMP-dc:Creator=Me", "-o", scans.path + "/1.xmp"], files: [])
        }
        let before = try scans.snapshot()

        let result = try plan().apply(logs: logs)

        #expect(result.isComplete)
        #expect(try scans.snapshot() == before)
        #expect(try files() == [day + "1.CR3", day + "1.xmp"])
        #expect(
            FileManager.default.contents(atPath: library.path + "/" + day + "1.CR3")
                == Data("raw".utf8))
        let found = try tags("1.xmp")
        #expect(found["XMP-tiff:Model"] as? String == "F3")
        #expect(found["XMP-exif:DateTimeOriginal"] as? String == "2024:05:06 12:00:00")
        #expect((found["XMP-dc:Creator"] as? String == "Me") == hasSidecar)
    }

    @Test(arguments: [false, true])
    func undoRemovesTaggedCopiesAndSidecars(move: Bool) throws {
        try addPicture("1.jpg")
        try scans.add("2.CR3", Data("raw".utf8))
        _ = try plan(move: move).apply(logs: logs)

        let undo = try #require(try UndoPlan.make(logs: logs))
        #expect(undo.kept.isEmpty)
        #expect(undo.removals.count == 3)
        #expect(undo.removals.allSatisfy { !$0.isOnlyCopy })
        #expect(try undo.apply(to: .reviewFolder, logs: logs).isComplete)
        #expect(try files().allSatisfy { $0.hasPrefix(Review.folderName) })
    }

    @Test func setsAsideACopyThatCannotBeTagged() throws {
        try scans.add("1.jpg", Data("not a picture".utf8))

        let result = try plan(move: true).apply(logs: logs)

        #expect(!result.isComplete)
        #expect(!result.events.contains { if case .movedSource = $0 { true } else { false } })
        #expect(try files().allSatisfy { $0.hasPrefix(Review.folderName) })
        #expect(try files().count == 1)
    }

    @Test func confirmsAnIdenticalScanAgainstATaggedCopy() throws {
        try addPicture("a/1.jpg")
        try addPicture("b/1.jpg")

        let plan = try plan(move: true)
        #expect(plan.duplicates.count == 1)
        #expect(try plan.apply(logs: logs).isComplete)
    }
}
