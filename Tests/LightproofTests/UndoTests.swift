// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation
import Testing

@testable import LightproofCore

@Suite struct UndoTests {
    private let home: Source
    private let library: Source
    private let logFolder: Source
    private let card: String
    private let logs: LogStore

    init() throws {
        home = try Source()
        library = try Source()
        logFolder = try Source()
        card = home.path + "/card"
        logs = LogStore(folder: logFolder.path + "/Logs")
        try home.add("card/IMG_1.CR3", Data("raw".utf8))
        try home.add("card/sub/IMG_2.jpg", Data("jpeg".utf8))
    }

    private let day = "2024/2024-05-06_Test/"
    private let originals = ["card/IMG_1.CR3", "card/sub/IMG_2.jpg"]
    private let copies = ["2024/2024-05-06_Test/IMG_1.CR3", "2024/2024-05-06_Test/IMG_2.jpg"]

    private func plan(move: Bool = false) throws -> ImportPlan {
        var (files, skipped) = try Scan.walk(card)
        for index in files.indices {
            files[index].captureDate = CaptureDate(exif: "2024:05:06 07:08:09")
        }
        return ImportPlan.make(
            scan: Scan(groups: Scan.group(files), skipped: skipped), source: card,
            destination: library.path, layout: try Layout(event: "Test"), moveSources: move)
    }

    @discardableResult
    private func apply(move: Bool = false) throws -> ApplyResult {
        try plan(move: move).apply(logs: logs)
    }

    private func undoPlan() throws -> UndoPlan {
        try #require(try UndoPlan.make(logs: logs))
    }

    @discardableResult
    private func undo(_ plan: UndoPlan) throws -> UndoResult {
        try plan.apply(to: .reviewFolder, logs: logs)
    }

    private func text(_ path: String) -> String? {
        FileManager.default.contents(atPath: path).map { String(decoding: $0, as: UTF8.self) }
    }

    private func files(in root: String) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: root).sorted().filter { name in
            var status = stat()
            return lstat(root + "/" + name, &status) == 0 && status.st_mode & S_IFMT == S_IFREG
        }
    }

    /// What is in the destination outside the review folder.
    private func imported() throws -> [String] {
        try files(in: library.path).filter { !$0.hasPrefix(Review.folderName) }
    }

    private func logPath(_ run: String) -> String { "\(logs.folder)/\(run).jsonl" }

    private func logLines(_ run: String) throws -> [String] {
        try #require(text(logPath(run))).split(separator: "\n").map(String.init)
    }

    /// Cuts the log off before the first line that holds `marker`, as a crash would.
    private func crash(_ run: String, before marker: String, torn: String = "") throws {
        let lines = try logLines(run)
        let end = try #require(lines.firstIndex { $0.contains(marker) })
        let kept = lines[..<end].map { $0 + "\n" }.joined() + torn
        try Data(kept.utf8).write(to: URL(filePath: logPath(run)))
    }

    @Test func logsEveryStepBeforeItsOutcome() throws {
        let run = try apply(move: true).run
        let lines = try logLines(run)
        let kinds = lines.map { String($0.dropFirst(2).prefix { $0 != "\"" }) }
        #expect(kinds.first == "started")
        #expect(kinds.filter { $0 == "copying" }.count == 2)
        #expect(kinds.filter { $0 == "verified" }.count == 2)
        #expect(kinds.filter { $0 == "movingSource" }.count == 2)
        for (intent, outcome) in [("copying", "copied"), ("movingSource", "movedSource")] {
            #expect(kinds.firstIndex(of: intent)! < kinds.firstIndex(of: outcome)!)
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: logPath(run))
        #expect(attributes[.posixPermissions] as? Int == 0o600)
    }

    @Test func doesNothingWithoutALog() throws {
        let blocked = LogStore(folder: card + "/IMG_1.CR3")
        #expect(throws: LogError.self) { try plan(move: true).apply(logs: blocked) }
        #expect(try files(in: library.path).isEmpty)
        #expect(try files(in: home.path) == originals)
    }

    @Test func setsCopiesAsideAndReturnsMovedSources() throws {
        try apply(move: true)
        let plan = try undoPlan()
        #expect(plan.returns.count == 2 && plan.removals.count == 2 && plan.kept.isEmpty)
        #expect(plan.removals.allSatisfy { !$0.isOnlyCopy })

        #expect(try undo(plan).isComplete)

        #expect(try files(in: home.path) == originals)
        #expect(text(card + "/sub/IMG_2.jpg") == "jpeg")
        #expect(try imported().isEmpty)
        #expect(try files(in: library.path).count == 2)
        #expect(try UndoPlan.make(logs: logs) == nil)
    }

    @Test func planningChangesNothing() throws {
        try apply(move: true)
        let before = try (home.snapshot(), library.snapshot())
        _ = try undoPlan()
        #expect(try home.snapshot() == before.0)
        #expect(try library.snapshot() == before.1)
    }

    @Test func leavesChangedFilesWhereTheyAre() throws {
        try apply()
        try Data("edited".utf8).write(to: URL(filePath: library.path + "/" + copies[0]))

        let plan = try undoPlan()
        #expect(plan.kept == [.init(path: library.path + "/" + copies[0], reason: .changed)])
        try undo(plan)

        #expect(try imported() == [copies[0]])
        #expect(text(library.path + "/" + copies[0]) == "edited")
    }

    @Test func leavesAFileThatChangesAfterThePreview() throws {
        try apply()
        let plan = try undoPlan()
        try Data("edited".utf8).write(to: URL(filePath: library.path + "/" + copies[0]))

        let result = try undo(plan)

        #expect(!result.isComplete)
        #expect(try imported() == [copies[0]])
    }

    @Test func leavesASourceWhoseOldPlaceIsTaken() throws {
        try apply(move: true)
        try home.add("card/IMG_1.CR3", Data("new".utf8))

        let plan = try undoPlan()
        #expect(plan.kept.map(\.reason) == [.oldPlaceTaken])
        try undo(plan)

        #expect(text(card + "/IMG_1.CR3") == "new")
        #expect(plan.kept.allSatisfy { text($0.path) == "raw" })
    }

    @Test func neverOverwritesAnOldPlaceTakenAfterThePreview() throws {
        try apply(move: true)
        let plan = try undoPlan()
        try home.add("card/IMG_1.CR3", Data("new".utf8))

        let result = try undo(plan)

        #expect(!result.isComplete)
        #expect(text(card + "/IMG_1.CR3") == "new")
    }

    @Test func warnsWhenACopyIsTheOnlyOneLeft() throws {
        try apply()
        try FileManager.default.removeItem(atPath: card + "/IMG_1.CR3")
        let plan = try undoPlan()
        #expect(plan.removals.map(\.isOnlyCopy) == [true, false])
    }

    @Test func usesTheTrashWhenChosen() throws {
        try apply()
        let trash = try Source()
        var trashed: [String] = []
        let result = try undoPlan().apply(
            to: .trash, logs: logs, shouldStop: { false }, onEvent: { _ in }
        ) { path in
            let to = trash.path + "/" + (path as NSString).lastPathComponent
            try FileManager.default.moveItem(atPath: path, toPath: to)
            trashed.append(to)
            return to
        }
        #expect(result.isComplete && trashed.count == 2)
        #expect(try files(in: library.path).isEmpty)
    }

    @Test func undoesOnlyWhatARunThatCrashedMidCopyDid() throws {
        let run = try apply().run
        // As if it stopped after the first copy was named but before that was logged.
        try crash(run, before: "\"copied\"", torn: "{\"copi")
        try FileManager.default.removeItem(atPath: library.path + "/" + copies[1])

        let plan = try undoPlan()
        #expect(plan.removals.map(\.path) == [library.path + "/" + copies[0]])
        try undo(plan)

        #expect(try imported().isEmpty)
        // The torn line did not swallow the entries added after it.
        #expect(try UndoPlan.make(logs: logs) == nil)
    }

    @Test func setsAsideAnUnfinishedCopyAfterACrash() throws {
        let run = try apply().run
        try crash(run, before: "\"verified\"")
        let line = try #require(try logLines(run).last)
        let entry = try JSONDecoder().decode(LogEntry.self, from: Data(line.utf8))
        guard case .copying(_, let temporary, _) = entry else {
            Issue.record("not a copy")
            return
        }
        try Data("ha".utf8).write(to: URL(filePath: temporary))

        let plan = try undoPlan()
        #expect(plan.removals.map(\.path) == [temporary])
        #expect(plan.removals.map(\.isPartial) == [true])
        try undo(plan)

        #expect(text(temporary) == nil)
        // The finished file was not logged as verified, so it is not claimed.
        #expect(text(library.path + "/" + copies[0]) == "raw")
    }

    @Test func setsAsideTheEmptyFileThatReservedAName() throws {
        let run = try apply().run
        // As if it stopped between reserving the name and renaming onto it, as on exFAT.
        try crash(run, before: "\"copied\"")
        let line = try #require(try logLines(run).first { $0.hasPrefix("{\"copying\"") })
        let entry = try JSONDecoder().decode(LogEntry.self, from: Data(line.utf8))
        guard case .copying(_, let temporary, let destination) = entry else {
            Issue.record("not a copy")
            return
        }
        try FileManager.default.moveItem(atPath: destination, toPath: temporary)
        try Data().write(to: URL(filePath: destination))
        // The second copy was never started.
        try FileManager.default.removeItem(atPath: library.path + "/" + copies[1])
        let before = try #require(text(logPath(run)))

        let plan = try undoPlan()
        #expect(plan.removals.prefix(2).map(\.path) == [destination, temporary])
        #expect(text(logPath(run)) == before)
        #expect(try undo(plan).isComplete)

        #expect(try imported().isEmpty)
    }

    @Test func returnsASourceMovedJustBeforeACrash() throws {
        let run = try apply(move: true).run
        try crash(run, before: "\"movedSource\"")

        try undo(try undoPlan())

        #expect(try files(in: home.path).contains("card/IMG_1.CR3"))
    }

    @Test func leavesAFileThatTookACopysName() throws {
        try library.add(copies[0] + ".other", Data())
        let plan = try plan()
        try library.add(copies[0], Data("raw".utf8))  // identical, but not from this run
        _ = try plan.apply(logs: logs)

        try undo(try undoPlan())

        #expect(text(library.path + "/" + copies[0]) == "raw")
    }

    @Test func undoesTheLatestRunFirst() throws {
        let first = try apply().run
        try home.add("card/IMG_3.jpg", Data("third".utf8))
        let second = try apply().run
        #expect(first != second)

        let plan = try undoPlan()
        #expect(plan.run == second && plan.removals.count == 1)
        try undo(plan)
        #expect(try undoPlan().run == first)
    }

    @Test(arguments: ["missing", "../escape", ".hidden", ""])
    func rejectsARunThatIsNotThere(run: String) throws {
        #expect(throws: LogError.noSuchRun(run)) { try UndoPlan.make(run: run, logs: logs) }
    }

    @Test func refusesALogThatPointsOutsideTheRun() throws {
        let run = try apply().run
        let inside = "\"destination\":\"\(library.path)/2024"
        let log = try #require(text(logPath(run)))
            .replacingOccurrences(of: inside, with: "\"destination\":\"\(card)")
        try Data(log.utf8).write(to: URL(filePath: logPath(run)))
        #expect(throws: LogError.self) { try UndoPlan.make(logs: logs) }
    }
}
