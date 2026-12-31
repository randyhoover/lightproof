// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation
import Testing

@testable import LightproofCore
@testable import lightproof

private let json = """
    {"camera_make": "Nikon", "camera_model": "F3", "lens": "50mm f/1.4",
     "stock": "Portra 400", "iso": 400, "shoot_date": "2024-05-06"}
    """

private func parse(_ text: String) throws -> RollSheet {
    try RollSheet.parse(json: Data(text.utf8))
}

private func parse(csv: String) throws -> RollSheet {
    try RollSheet.parse(csv: Data(csv.utf8))
}

@Suite struct RollSheetTests {
    @Test func readsJSONAndCSVAlike() throws {
        let csv =
            "\u{FEFF}shoot_date,iso,stock,lens,camera_model,camera_make,lab,\r\n"
            + "2024-05-06,400,Portra 400,50mm f/1.4,F3,Nikon,,\r\n\r\n"
        #expect(try parse(csv: csv) == parse(json))
        #expect(try parse(json).camera == "Nikon F3")
    }

    @Test func readsQuotedValues() throws {
        let roll = try parse(
            csv: "camera_model,stock,iso,shoot_date,lab\nF3,HP5,400,2024-05-06,\"A, \"\"B\"\"\"")
        #expect(roll.lab == #"A, "B""#)
    }

    @Test(arguments: [
        ("\"iso\": 400", "\"iso\": \"400\""), ("\"iso\": 400", "\"iso\": true"),
        ("\"iso\": 400", "\"iso\": 400.5"), ("\"iso\": 400", "\"iso\": 0"),
        ("\"iso\": 400,", ""), ("2024-05-06", "2023-02-29"), ("2024-05-06", "06/05/2024"),
        ("Portra 400", ".."), ("Portra 400", "a/b"), ("Portra 400", " "), ("F3", "a:b"),
        ("Nikon", "a\\nb"), ("\"lens\"", "\"lense\""), ("F3", String(repeating: "x", count: 121)),
    ])
    func refusesABadValue(old: String, new: String) {
        #expect(throws: RollSheetError.self) {
            try parse(json.replacingOccurrences(of: old, with: new))
        }
    }

    @Test(arguments: [
        "", "camera_model,stock,iso,shoot_date",
        "camera_model,stock,iso,shoot_date\nF3,HP5,400,2024-05-06\nF3,HP5,400,2024-05-06",
        "camera_model,stock,iso,shoot_date\nF3,HP5,400",
        "camera_model,stock,iso,iso\nF3,HP5,400,400",
        "camera_model,stock,iso,shoot_date\nF3,\"HP5,400,2024-05-06",
        "camera_model,stock,iso,shoot_date\nF3,\"HP\"5,400,2024-05-06",
    ])
    func refusesBadCSV(text: String) {
        #expect(throws: RollSheetError.self) { try parse(csv: text) }
    }

    @Test func readsOnlyAPlainJSONOrCSVFile() throws {
        let folder = try Source()
        try folder.add("roll.json", Data(json.utf8))
        try folder.add("roll.txt", Data(json.utf8))
        try folder.add("big.csv", Data(repeating: 0x41, count: 70_000))
        #expect(mkfifo(folder.path + "/pipe.json", 0o600) == 0)

        #expect(try RollSheet.read(folder.path + "/roll.json").iso == 400)
        for name in ["roll.txt", "big.csv", "pipe.json", "none.json"] {
            #expect(throws: RollSheetError.self) { try RollSheet.read(folder.path + "/" + name) }
        }
    }

    @Test func fillsInTheFilmLayout() throws {
        let roll = try parse(json.replacingOccurrences(of: "Portra 400", with: "{camera}"))
        let layout = try Layout(template: Layout.defaultFilmTemplate, roll: roll)
        #expect(
            layout.folders(for: roll.shootDate)
                == ["Film", "2024", "2024-05-06_{camera}_Nikon F3"])
        #expect(throws: LayoutError.self) { try Layout(template: "{stock}") }
    }

    @Test func plansAndPreviewsARoll() throws {
        let scans = try Source()
        let library = try Source()
        for name in ["10.jpg", "2.jpg", "2.xmp", "notes.xmp"] {
            try scans.add(name, Data(name.utf8))
        }
        let roll = try parse(json)
        let (files, skipped) = try Scan.walk(scans.path)
        let plan = ImportPlan.make(
            scan: Scan(groups: Scan.group(files), skipped: skipped), source: scans.path,
            destination: library.path,
            layout: try Layout(template: Layout.defaultFilmTemplate, roll: roll),
            moveSources: false, roll: roll)

        // No scan has a date of its own: the sheet's is used, and names are kept.
        let times = Dictionary(
            uniqueKeysWithValues: plan.copies.map {
                (($0.destination as NSString).lastPathComponent, $0.taken?.second)
            })
        #expect(times == ["2.jpg": 0, "10.jpg": 1, "2.xmp": nil, "notes.xmp": nil])
        #expect(plan.leftOut.isEmpty)

        let preview = Report.lines(plan).joined(separator: "\n")
        #expect(preview.contains("Film/2024/2024-05-06_Portra 400_Nikon F3/10.jpg\""))
        #expect(preview.contains("[taken 2024-05-06 12:00:01]"))
        #expect(preview.contains("roll    lens: \"50mm f/1.4\""))
        #expect(preview.contains("Metadata is not written yet"))
    }

    @Test func parsesTheRollOption() {
        #expect(
            Command(arguments: ["plan", "a", "b", "--roll", "r.csv"])
                == .plan(.init(source: "a", destination: "b", roll: "r.csv")))
        guard
            case .misused = Command(
                arguments: ["plan", "a", "b", "--roll", "r.csv", "--use-create-date"])
        else {
            Issue.record("accepted both dates")
            return
        }
    }
}
