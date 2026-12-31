// SPDX-License-Identifier: GPL-3.0-or-later

import LightproofCore

/// A plan as the lists the window shows: every action, and everything that is left alone.
struct Preview: Equatable, Sendable {
    struct Row: Equatable, Sendable, Identifiable {
        let id: Int
        let text: String
        var detail: String?
        var warning: String?
    }

    struct Section: Equatable, Sendable, Identifiable {
        let title: String
        let rows: [Row]
        var id: String { title }
    }

    let summary: String
    /// Only those with something in them.
    let sections: [Section]

    init(_ plan: ImportPlan) {
        func section<Item>(
            _ title: String, _ items: [Item],
            _ row: (Item) -> (text: String, detail: String?, warning: String?)
        ) -> Section {
            let rows = items.enumerated().map { index, item in
                let (text, detail, warning) = row(item)
                return Row(
                    id: index, text: Wording.visible(text),
                    detail: detail.map(Wording.visible), warning: warning)
            }
            return Section(title: title, rows: rows)
        }

        sections = [
            section("Left out", plan.leftOut) { ($0.source, nil, "\($0.reason)") },
            section("Folders to create", plan.newFolders) { ($0, nil, nil) },
            section("Files to copy", plan.copies) { copy in
                var warnings: [String] = []
                if copy.isRenamed { warnings.append("Numbered, because the name is taken") }
                if copy.isUnreadable { warnings.append("ExifTool could not read it") }
                return (
                    copy.source, "to " + copy.destination,
                    warnings.isEmpty ? nil : warnings.joined(separator: ". "))
            },
            section("Sidecars to create", plan.sidecars) { ($0.destination, nil, nil) },
            section("Identical, not copied", plan.duplicates) {
                ($0.source, "same as " + $0.existing, nil)
            },
            section("Left by an earlier run, to set aside", plan.partials) {
                ($0.source, "to " + $0.destination, nil)
            },
            section("Sources to move after verification", plan.moves) {
                ($0.source, "to " + $0.destination, nil)
            },
            section("Skipped", plan.skipped) { ($0.path, "\($0.reason)", nil) },
        ].filter { !$0.rows.isEmpty }

        summary =
            "\(plan.copies.count) to copy, \(plan.duplicates.count) identical, "
            + "\(plan.leftOut.count) left out, \(plan.skipped.count) skipped. "
            + "Nothing was written."
    }
}
