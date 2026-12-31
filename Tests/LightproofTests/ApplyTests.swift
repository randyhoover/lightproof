// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation
import Testing

@testable import LightproofCore

@Suite struct ApplyTests {
    /// Holds the card, so that the review folder beside it is removed too.
    private let home: Source
    private let library: Source
    private let card: String
    private let logFolder: Source
    private let logs: LogStore

    init() throws {
        home = try Source()
        library = try Source()
        card = home.path + "/card"
        logFolder = try Source()
        logs = LogStore(folder: logFolder.path)
        try add("IMG_1.CR3", "raw")
        try add("IMG_2.jpg", "jpeg")
    }

    private let day = "2024/2024-05-06_Test/"

    private func add(_ name: String, _ text: String) throws {
        try home.add("card/" + name, Data(text.utf8))
    }

    /// Plans the card as if ExifTool had dated every file.
    private func plan(move: Bool = false) throws -> ImportPlan {
        var (files, skipped) = try Scan.walk(card)
        for index in files.indices {
            files[index].captureDate = CaptureDate(exif: "2024:05:06 07:08:09")
        }
        return ImportPlan.make(
            scan: Scan(groups: Scan.group(files), skipped: skipped), source: card,
            destination: library.path, layout: try Layout(event: "Test"), moveSources: move)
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

    private func problems(_ result: ApplyResult) -> [ApplyEvent.Problem] {
        result.events.compactMap {
            if case .failed(_, let problem) = $0 { problem } else { nil }
        }
    }

    /// The first copy being written, if there is one.
    private func partial() -> String? {
        let folder = library.path + "/" + day
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.first { $0.hasPrefix(Review.partialPrefix) }.map { folder + $0 }
    }

    @Test func copiesAndVerifiesWithoutTouchingSources() throws {
        let plan = try plan()
        let before = try home.snapshot()

        let result = try plan.apply(logs: logs)

        #expect(result.isComplete)
        #expect(try files(in: library.path) == [day + "IMG_1.CR3", day + "IMG_2.jpg"])
        #expect(text(library.path + "/" + day + "IMG_1.CR3") == "raw")
        #expect(try home.snapshot() == before)
        let checksums = result.events.compactMap {
            if case .copied(_, _, let checksum) = $0 { checksum } else { nil }
        }
        #expect(checksums.count == 2 && checksums.allSatisfy { $0.count == 64 })
    }

    @Test func keepsTheModificationDate() throws {
        _ = try plan().apply(logs: logs)
        func date(_ path: String) throws -> Date? {
            try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
        }
        let original = try #require(try date(card + "/IMG_2.jpg"))
        let copy = try #require(try date(library.path + "/" + day + "IMG_2.jpg"))
        #expect(abs(original.timeIntervalSince(copy)) < 0.001)
    }

    @Test(arguments: ["IMG_3.jpg", "IMG_2.jpg"])
    func stopsBeforeWritingIfSourcesChanged(name: String) throws {
        let plan = try plan()
        try add(name, "something else")
        #expect(throws: ApplyError.self) { try plan.apply(logs: logs) }
        #expect(try files(in: library.path).isEmpty)
    }

    @Test func neverOverwritesAFileThatAppearedAfterThePreview() throws {
        let plan = try plan(move: true)
        try library.add(day + "IMG_1.CR3", Data("theirs".utf8))

        let result = try plan.apply(logs: logs)

        #expect(problems(result) == [.nameTaken])
        #expect(text(library.path + "/" + day + "IMG_1.CR3") == "theirs")
        #expect(text(library.path + "/" + day + "IMG_2.jpg") == "jpeg")
        #expect(try files(in: home.path) == ["card/IMG_1.CR3", "card/IMG_2.jpg"])
    }

    @Test func neverOverwritesAFileThatAppearsWhileCopying() throws {
        let target = library.path + "/" + day + "IMG_1.CR3"
        let result = try plan().apply(logs: logs, shouldStop: {
            if partial() != nil && text(target) == nil {
                FileManager.default.createFile(atPath: target, contents: Data("theirs".utf8))
            }
            return false
        })

        #expect(problems(result) == [.nameTaken])
        #expect(text(target) == "theirs")
        #expect(partial() == nil)
    }

    @Test func setsAsideACopyThatDoesNotVerify() throws {
        var spoiled = false
        var calls = 0
        let result = try plan(move: true).apply(logs: logs, shouldStop: {
            guard !spoiled, let path = partial() else { return false }
            calls += 1
            // The second question while copying comes after the bytes were written.
            if calls == 2, let file = FileHandle(forWritingAtPath: path) {
                try? file.seek(toOffset: 0)
                try? file.write(contentsOf: Data("X".utf8))
                try? file.close()
                spoiled = true
            }
            return false
        })

        #expect(problems(result) == [.verificationFailed])
        #expect(text(library.path + "/" + day + "IMG_1.CR3") == nil)
        let left = try files(in: library.path)
        #expect(left.filter { $0.hasPrefix("Lightproof Review/") }.count == 1)
        #expect(try files(in: home.path) == ["card/IMG_1.CR3", "card/IMG_2.jpg"])
    }

    @Test func interruptionLeavesSourcesAloneAndSetsTheCopyAside() throws {
        let result = try plan(move: true).apply(logs: logs, shouldStop: { partial() != nil })

        #expect(result.isStopped && !result.isComplete)
        #expect(problems(result) == [.interrupted])
        #expect(partial() == nil)
        let left = try files(in: library.path)
        #expect(left.count == 1 && left[0].hasPrefix("Lightproof Review/"))
        #expect(try files(in: home.path) == ["card/IMG_1.CR3", "card/IMG_2.jpg"])
    }

    @Test func setsAsideWhatAnEarlierRunLeft() throws {
        let name = day + Review.partialPrefix + "old"
        try library.add(name, Data("half".utf8))

        let plan = try plan()
        #expect(library.relative(plan.partials.map(\.source)) == [name])
        #expect(text(library.path + "/" + name) == "half")
        _ = try plan.apply(logs: logs)

        #expect(text(library.path + "/" + name) == nil)
        #expect(plan.partials.map { text($0.destination) } == ["half"])
    }

    @Test func movesSourcesOnlyWhenAsked() throws {
        try add("sub/IMG_3.jpg", "jpeg")  // identical to IMG_2, so not copied
        #expect(try plan().moves.isEmpty)
        let plan = try plan(move: true)

        let result = try plan.apply(logs: logs)

        #expect(result.isComplete)
        let left = try files(in: home.path)
        #expect(left.count == 3)
        #expect(left.allSatisfy { $0.hasPrefix("Lightproof Review/") })
        #expect(left.contains { $0.hasSuffix("/card/sub/IMG_3.jpg") })
    }

    @Test func movesNothingIfADuplicateChanged() throws {
        try library.add(day + "IMG_2.jpg", Data("jpeg".utf8))
        let plan = try plan(move: true)
        try Data("edit".utf8).write(to: URL(filePath: library.path + "/" + day + "IMG_2.jpg"))

        let result = try plan.apply(logs: logs)

        #expect(problems(result) == [.noLongerIdentical])
        #expect(try files(in: home.path) == ["card/IMG_1.CR3", "card/IMG_2.jpg"])
    }

    @Test func doesNotScanItsReviewFolder() throws {
        try add("Lightproof Review/run/IMG_9.jpg", "old")
        let (files, skipped) = try Scan.walk(card)
        #expect(files.count == 2)
        #expect(skipped.map(\.reason) == [.review])
    }

    @Test(arguments: [false, true])
    func renameNeverReplaces(reserving: Bool) throws {
        let rename = reserving ? FileOperations.renameByReserving : FileOperations.rename
        try add("a", "a")
        try add("b", "b")
        #expect(rename(card + "/a", card + "/b") == EEXIST)
        #expect(text(card + "/a") == "a" && text(card + "/b") == "b")
        #expect(rename(card + "/a", card + "/c") == nil)
        #expect(text(card + "/c") == "a" && text(card + "/a") == nil)
    }
}
