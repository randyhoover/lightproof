// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import LightproofApp
@testable import LightproofCore

@Suite @MainActor struct AppTests {
    private let card: Source
    private let library: Source

    init() throws {
        card = try Source()
        library = try Source()
    }

    /// Plans as if ExifTool had dated every file.
    private let dated: PreviewModel.MakePlan = { source, destination, layout in
        var (files, skipped) = try Scan.walk(source)
        for index in files.indices {
            files[index].captureDate = CaptureDate(exif: "2024:05:06 07:08:09")
        }
        let scan = Scan(groups: Scan.group(files), skipped: skipped)
        return Planner(destination: destination, layout: layout).plan(scan)
    }

    private func model() -> PreviewModel {
        let model = PreviewModel(makePlan: dated)
        model.source = URL(filePath: card.path, directoryHint: .notDirectory)
        model.destination = URL(filePath: library.path, directoryHint: .notDirectory)
        model.event = "Test"
        return model
    }

    private func contents(of folder: Source) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted()
    }

    @Test func previewsEveryActionAndWritesNothing() async throws {
        try card.add("a.jpg", Data("a".utf8))
        try card.add("notes.txt", Data("n".utf8))
        let model = model()

        await model.preview()

        guard case .ready(let preview) = model.state else {
            Issue.record("no preview: \(model.state)")
            return
        }
        #expect(
            preview.sections.map(\.title) == ["Folders to create", "Files to copy", "Skipped"])
        #expect(preview.summary.hasSuffix("Nothing was written."))
        #expect(try contents(of: card) == ["a.jpg", "notes.txt"])
        #expect(try contents(of: library) == [])
    }

    @Test func discardsThePreviewWhenAChoiceChanges() async throws {
        try card.add("a.jpg", Data("a".utf8))
        let model = model()
        await model.preview()

        model.event = "Other"

        #expect(model.state == .empty)
    }

    @Test func needsBothFoldersAndAnEvent() {
        let model = model()
        #expect(model.canPreview)
        model.event = ""
        #expect(!model.canPreview)
        model.event = "Test"
        model.destination = nil
        #expect(!model.canPreview)
    }

    @Test func trimsSpacesAroundTheEventName() async throws {
        try card.add("a.jpg", Data("a".utf8))
        let model = model()
        model.event = "  Beach day "

        await model.preview()

        guard case .ready(let preview) = model.state else {
            Issue.record("no preview: \(model.state)")
            return
        }
        let folders = preview.sections.first { $0.title == "Folders to create" }
        #expect(folders?.rows.last?.text.hasSuffix("/2024-05-06_Beach day") == true)
    }

    @Test func needsMoreThanSpacesForAnEvent() {
        let model = model()
        model.event = "   "
        #expect(!model.canPreview)
    }

    @Test func saysWhyThereIsNoPreview() async {
        let model = model()
        model.event = "../x"

        await model.preview()

        #expect(model.state == .failed("\(LayoutError.badEvent(reason: "it starts with a dot"))"))
    }

    @Test func spellsOutCharactersThatCouldDisguiseAName() throws {
        try card.add("a\u{202E}gpj.jpg", Data("a".utf8))
        let plan = try dated(card.path, library.path, Layout(event: "Test"))

        let row = try #require(Preview(plan).sections.last?.rows.first)

        #expect(row.text.hasSuffix(#"a\u{202e}gpj.jpg"#))
    }

    @Test func showsTheAttributionFromTheNotice() throws {
        let notice = URL(filePath: #filePath)
            .appending(path: "../../../NOTICE.md").standardizedFileURL
        let text = try String(contentsOf: notice, encoding: .utf8)
        #expect(text.contains("\n> \(AboutView.attribution)\n"))
    }
}
