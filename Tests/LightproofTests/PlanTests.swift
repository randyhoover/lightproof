// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

@testable import LightproofCore
@testable import lightproof

@Suite struct LayoutTests {
    private let date = CaptureDate(exif: "2024:05:06 07:08:09")!

    @Test func fillsInTheDefault() throws {
        let layout = try Layout(event: "Beach {year}")
        #expect(layout.folders(for: date) == ["2024", "2024-05-06_Beach {year}"])
    }

    @Test func canBeConfigured() throws {
        let layout = try Layout(template: "Photos/{year}-{month}/{day}")
        #expect(layout.folders(for: date) == ["Photos", "2024-05", "06"])
    }

    @Test(arguments: [
        "", " ", ".", "..", "../x", "a/b", "/tmp", ".hidden", "a:b", "a\nb", "a\u{0}b",
        String(repeating: "x", count: 250),
    ])
    func refusesAnUnsafeEvent(event: String) {
        #expect(throws: LayoutError.self) { try Layout(event: event) }
    }

    @Test(arguments: [
        "", "/{year}", "{year}/", "{year}//{day}", "..", "{year}/../..", ".x", "{camera}", "{year",
        "a:b",
    ])
    func refusesAnUnsafeTemplate(template: String) {
        #expect(throws: LayoutError.self) { try Layout(template: template) }
    }

    @Test func needsAnEventOnlyWhenTheTemplateDoes() {
        #expect(throws: LayoutError.self) { try Layout() }
        #expect(throws: LayoutError.self) { try Layout(template: "{year}", event: "x") }
    }
}

@Suite struct PlannerTests {
    private let card: Source
    private let library: Source

    init() throws {
        card = try Source()
        library = try Source()
    }

    /// Plans the card as if ExifTool had dated every file.
    private func plan(dated: Bool = true) throws -> ImportPlan {
        var (files, skipped) = try Scan.walk(card.path)
        if dated {
            for index in files.indices {
                files[index].captureDate = CaptureDate(exif: "2024:05:06 07:08:09")
            }
        }
        let scan = Scan(groups: Scan.group(files), skipped: skipped)
        return Planner(destination: library.path, layout: try Layout(event: "Test")).plan(scan)
    }

    private let day = "2024/2024-05-06_Test/"

    private func targets(_ plan: ImportPlan) -> [String] {
        library.relative(plan.copies.map(\.destination)).map { String($0.dropFirst(day.count)) }
    }

    private func add(_ source: Source, _ name: String, _ text: String) throws {
        try source.add(name, Data(text.utf8))
    }

    @Test func plansWithoutWriting() throws {
        try add(card, "IMG_1.CR3", "raw")
        try add(card, "IMG_1.xmp", "xmp")
        let before = try (card.snapshot(), library.snapshot())

        let plan = try plan()

        #expect(targets(plan) == ["IMG_1.CR3", "IMG_1.xmp"])
        #expect(library.relative(plan.newFolders) == ["2024", "2024/2024-05-06_Test"])
        #expect(try (card.snapshot(), library.snapshot()) == before)
    }

    @Test func leavesOutWhatHasNoDate() throws {
        try add(card, "IMG_1.jpg", "a")
        let plan = try plan(dated: false)
        #expect(plan.copies.isEmpty && plan.newFolders.isEmpty)
        #expect(plan.leftOut.map(\.reason) == [.noDate])
    }

    @Test func skipsIdenticalFiles() throws {
        try add(card, "IMG_1.jpg", "same")
        try add(library, day + "IMG_1.jpg", "same")
        let plan = try plan()
        #expect(plan.copies.isEmpty)
        #expect(library.relative(plan.duplicates.map(\.existing)) == [day + "IMG_1.jpg"])
    }

    @Test func numbersTheWholeGroupWhenOneNameIsTaken() throws {
        try add(card, "IMG_1.CR3", "new raw")
        try add(card, "IMG_1.CR3.xmp", "new xmp")
        try add(card, "IMG_1.jpg", "new jpg")
        try add(library, day + "img_1.JPG", "other")
        try add(library, day + "IMG_1-1.xmp", "another")

        let plan = try plan()

        #expect(targets(plan) == ["IMG_1-2.CR3", "IMG_1-2.jpg", "IMG_1-2.CR3.xmp"])
        #expect(plan.copies.map(\.isRenamed) == [true, true, true])
    }

    @Test func doesNotBorrowAnotherPicturesSidecar() throws {
        try add(card, "IMG_1.jpg", "new")
        try add(library, day + "IMG_1.xmp", "belongs to another picture")
        #expect(targets(try plan()) == ["IMG_1-1.jpg"])
    }

    @Test func addsASidecarNextToItsIdenticalPicture() throws {
        try add(card, "IMG_1.CR3", "raw")
        try add(card, "IMG_1.xmp", "xmp")
        try add(library, day + "IMG_1.CR3", "raw")
        #expect(targets(try plan()) == ["IMG_1.xmp"])
    }

    @Test func separatesFilesThatShareANameOnTheCard() throws {
        try add(card, "a/IMG_1.jpg", "first")
        try add(card, "b/img_1.jpg", "second")
        try add(card, "c/IMG_1.jpg", "first")

        let plan = try plan()

        #expect(targets(plan) == ["IMG_1.jpg", "img_1-1.jpg"])
        #expect(card.relative(plan.duplicates.map(\.source)) == ["c/IMG_1.jpg"])
    }

    @Test func doesNotFollowASymlinkInTheDestination() throws {
        let outside = try Source()
        try add(card, "IMG_1.jpg", "a")
        try library.link("2024", to: outside.path)
        let plan = try plan()
        #expect(plan.copies.isEmpty)
        #expect(plan.leftOut.map(\.reason) == [.blocked(path: library.path + "/2024")])
    }

    @Test func treatsASymlinkWithTheSameNameAsDifferent() throws {
        try add(card, "IMG_1.jpg", "a")
        try library.add(day + "other", Data())
        try library.link(day + "IMG_1.jpg", to: card.path + "/IMG_1.jpg")
        #expect(targets(try plan()) == ["IMG_1-1.jpg"])
    }

    @Test func refusesADestinationInsideTheSource() throws {
        try card.add("out/x", Data())
        for destination in [card.path, card.path + "/out"] {
            #expect(throws: PlanError.self) {
                try ImportPlan.check(source: card.path, destination: destination)
            }
        }
        #expect(throws: PlanError.self) {
            try ImportPlan.check(source: card.path, destination: library.path + "/none")
        }
        try ImportPlan.check(source: card.path, destination: library.path)
    }
}

@Suite struct ReportTests {
    @Test func escapesWhatCouldDisturbTheTerminal() {
        #expect(Report.quoted("a\n\u{1B}\u{202E}\"b") == #""a\u{a}\u{1b}\u{202e}\"b""#)
    }

    @Test func parsesPlan() {
        #expect(
            Command(arguments: ["plan", "a", "--event", "x", "b"])
                == .plan(.init(source: "a", destination: "b", event: "x")))
        #expect(
            Command(arguments: ["plan", "--use-create-date", "a", "b"])
                == .plan(.init(source: "a", destination: "b", date: .created)))
        #expect(
            Command(arguments: ["apply", "a", "b", "--move-sources"])
                == .apply(.init(source: "a", destination: "b", moveSources: true)))
        #expect(Command(arguments: ["plan", "a", "b", "--yes"]) == .unknown("--yes"))
    }

    @Test(arguments: [["plan"], ["plan", "a"], ["plan", "a", "b", "--event"], ["plan", "a", ""]])
    func refusesAnIncompletePlan(arguments: [String]) {
        guard case .misused = Command(arguments: arguments) else {
            Issue.record("accepted \(arguments)")
            return
        }
    }
}
