// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import LightproofApp
@testable import LightproofCore

@Suite @MainActor struct AppTests {
    private let card: Source
    private let library: Source
    private let home: Source
    private let logs: LogStore

    init() throws {
        home = try Source()
        card = try Source()
        library = try Source()
        logs = LogStore(folder: home.path + "/Logs")
    }

    /// Plans as if ExifTool had dated every file.
    private let dated: ImportModel.MakePlan = { source, destination, layout, moveSources in
        var (files, skipped) = try Scan.walk(source)
        for index in files.indices {
            files[index].captureDate = CaptureDate(exif: "2024:05:06 07:08:09")
        }
        let scan = Scan(groups: Scan.group(files), skipped: skipped)
        return ImportPlan.make(
            scan: scan, source: source, destination: destination, layout: layout,
            moveSources: moveSources)
    }

    private func model() -> ImportModel {
        let model = ImportModel(makePlan: dated, logs: logs)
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
        let layout = try Layout(event: "Test")
        let plan = try dated(card.path, library.path, layout, false)

        let row = try #require(Listing(plan).sections.last?.rows.first)

        #expect(row.text.hasSuffix(#"a\u{202e}gpj.jpg"#))
    }

    @Test func showsTheAttributionFromTheNotice() throws {
        let notice = URL(filePath: #filePath)
            .appending(path: "../../../NOTICE.md").standardizedFileURL
        let text = try String(contentsOf: notice, encoding: .utf8)
        #expect(text.contains("\n> \(AboutView.attribution)\n"))
    }

    private func listing(_ state: ImportModel.State) throws -> Listing {
        switch state {
        case .ready(let listing), .undoReady(let listing), .finished(let listing): listing
        default: try #require(nil as Listing?, "no listing: \(state)")
        }
    }

    private func imported() throws -> [String] {
        try contents(of: library).filter { $0.hasSuffix(".jpg") }
    }

    @Test func appliesOnlyWhatWasPreviewed() async throws {
        try card.add("a.jpg", Data("a".utf8))
        let model = model()

        #expect(!model.canApply)
        await model.apply()
        #expect(model.state == .empty)

        await model.preview()
        #expect(model.canApply)
        model.event = "Other"

        #expect(!model.canApply)
        await model.apply()
        #expect(try contents(of: library) == [])
    }

    @Test func appliesOnceAndSaysWhatItDid() async throws {
        try card.add("a.jpg", Data("a".utf8))
        let model = model()
        await model.preview()

        await model.apply()

        let done = try listing(model.state)
        #expect(done.summary == "1 of 1 copied and verified, 0 failed.")
        #expect(done.sections.map(\.title) == ["Copied and verified", "Folders created"])
        #expect(try imported() == ["2024/2024-05-06_Test/a.jpg"])
        #expect(!model.canApply)
    }

    @Test func listsEachFileThatFailed() async throws {
        try card.add("a.jpg", Data("a".utf8))
        try card.add("b.jpg", Data("b".utf8))
        let model = model()
        await model.preview()
        // Takes a name after the preview.
        try library.add("2024/2024-05-06_Test/a.jpg", Data("other".utf8))

        await model.apply()

        let failed = try #require(
            try listing(model.state).sections.first { $0.title == "Failed" })
        #expect(failed.rows.count == 1)
        #expect(failed.rows[0].text.hasSuffix("/a.jpg"))
        #expect(
            failed.rows[0].warning == "something with this name appeared, and was left as it is")
    }

    @Test func refusesASourceThatChangedAfterThePreview() async throws {
        try card.add("a.jpg", Data("a".utf8))
        let model = model()
        await model.preview()
        try card.add("b.jpg", Data("b".utf8))

        await model.apply()

        guard case .failed = model.state else {
            Issue.record("not refused: \(model.state)")
            return
        }
        #expect(try contents(of: library) == [])
    }

    @Test func movesSourcesOnlyWhenAskedAndUndoBringsThemBack() async throws {
        try home.add("card/a.jpg", Data("a".utf8))
        let model = model()
        model.source = URL(filePath: home.path + "/card", directoryHint: .notDirectory)
        model.moveSources = true
        await model.preview()
        await model.apply()
        #expect(!FileManager.default.fileExists(atPath: home.path + "/card/a.jpg"))

        await model.previewUndo()
        #expect(model.canUndo)
        // The preview alone changes nothing.
        #expect(try imported() == ["2024/2024-05-06_Test/a.jpg"])
        await model.undo()

        #expect(FileManager.default.fileExists(atPath: home.path + "/card/a.jpg"))
        #expect(
            try listing(model.state).summary
                == "1 of 1 sources returned, 1 of 1 files removed, 0 failed.")
        let left = try imported()
        #expect(left.count == 1 && left[0].hasPrefix("Lightproof Review/"))
    }

    @Test func undoesALaterSessionsRun() async throws {
        try card.add("a.jpg", Data("a".utf8))
        let first = model()
        await first.preview()
        await first.apply()

        let second = ImportModel(makePlan: dated, logs: logs)
        await second.previewUndo()

        #expect(second.canUndo)
    }

    @Test func showsWhereUndoWouldPutFiles() async throws {
        try card.add("a.jpg", Data("a".utf8))
        let model = model()
        await model.preview()
        await model.apply()
        await model.previewUndo()
        #expect(model.undoTarget == .reviewFolder)
        #expect(try listing(model.state).sections.map(\.title) == ["Files to set aside"])

        model.undoTarget = .trash

        #expect(try listing(model.state).sections.map(\.title) == ["Files to put in the Trash"])
        model.cancelUndo()
        #expect(model.state == .empty)
        #expect(!model.canUndo)
    }

    @Test func saysWhenThereIsNothingToUndo() async {
        let model = model()

        await model.previewUndo()

        #expect(model.state == .failed("There is nothing to undo."))
    }
}
