// SPDX-License-Identifier: GPL-3.0-or-later

import LightproofCore

/// Lists for the window: what a plan would do, or what a run did.
struct Listing: Equatable, Sendable {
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

    /// A row before it is made safe to show. A warning is always our own words.
    fileprivate typealias Line = (text: String, detail: String?, warning: String?)

    let summary: String
    /// Only those with something in them.
    let sections: [Section]

    private init(summary: String, _ sections: [Section]) {
        self.summary = summary
        self.sections = sections.filter { !$0.rows.isEmpty }
    }

    private static func section<Item>(
        _ title: String, _ items: [Item], _ row: (Item) -> Line
    ) -> Section {
        let rows = items.enumerated().map { index, item in
            let (text, detail, warning) = row(item)
            return Row(
                id: index, text: Wording.visible(text),
                detail: detail.map(Wording.visible), warning: warning.map(Wording.visible))
        }
        return Section(title: title, rows: rows)
    }

    private static func sections(_ lists: [(title: String, lines: [Line])]) -> [Section] {
        lists.map { list in section(list.title, list.lines) { $0 } }
    }

    /// Every action of an import, and everything that is left alone.
    init(_ plan: ImportPlan) {
        let summary =
            "\(plan.copies.count) to copy, \(plan.duplicates.count) identical, "
            + "\(plan.leftOut.count) left out, \(plan.skipped.count) skipped. "
            + "Nothing was written."
        let copies = Self.section("Files to copy", plan.copies) { copy -> Line in
            var warnings: [String] = []
            if copy.isRenamed { warnings.append("Numbered, because the name is taken") }
            if copy.isUnreadable { warnings.append("ExifTool could not read it") }
            return (
                copy.source, "to " + copy.destination,
                warnings.isEmpty ? nil : warnings.joined(separator: ". "))
        }
        self.init(
            summary: summary,
            [
                Self.section("Left out", plan.leftOut) { ($0.source, nil, "\($0.reason)") },
                Self.section("Folders to create", plan.newFolders) { ($0, nil, nil) },
                copies,
                Self.section("Sidecars to create", plan.sidecars) { ($0.destination, nil, nil) },
                Self.section("Identical, not copied", plan.duplicates) {
                    ($0.source, "same as " + $0.existing, nil)
                },
                Self.section("Left by an earlier run, to set aside", plan.partials) {
                    ($0.source, "to " + $0.destination, nil)
                },
                Self.section("Sources to move after verification", plan.moves) {
                    ($0.source, "to " + $0.destination, nil)
                },
                Self.section("Skipped", plan.skipped) { ($0.path, "\($0.reason)", nil) },
            ])
    }

    /// What undoing a run would do.
    init(_ plan: UndoPlan, target: UndoTarget) {
        let summary =
            "Run \(plan.run), from \(plan.source) to \(plan.destination). "
            + "\(plan.returns.count) sources to return, \(plan.removals.count) files to remove, "
            + "\(plan.kept.count) left as they are. Folders stay. Nothing was changed."
        let removals = target == .trash ? "Files to put in the Trash" : "Files to set aside"
        let removed = Self.section(removals, plan.removals) { removal -> Line in
            var warnings: [String] = []
            if removal.isPartial { warnings.append("Not verified") }
            if removal.isOnlyCopy {
                warnings.append("Its source is gone or changed. This may be the only copy")
            }
            return (
                removal.path, target == .trash ? nil : "to " + removal.reviewPath,
                warnings.isEmpty ? nil : warnings.joined(separator: ". "))
        }
        self.init(
            summary: Wording.visible(summary),
            [
                Self.section("Left as they are", plan.kept) { ($0.path, nil, "\($0.reason)") },
                Self.section("Sources to return", plan.returns) { ($0.from, "to " + $0.to, nil) },
                removed,
            ])
    }

    /// What an import did.
    init(_ result: ApplyResult, of plan: ImportPlan) {
        var failed: [Line] = []
        var folders: [Line] = []
        var copied: [Line] = []
        var tagged: [Line] = []
        var confirmed: [Line] = []
        var moved: [Line] = []
        var setAside: [Line] = []
        for event in result.events {
            switch event {
            case .createdFolder(let path): folders.append((path, nil, nil))
            case .copied(let source, let destination, _):
                copied.append((source, "to " + destination, nil))
            case .wroteMetadata(let path, _): tagged.append((path, nil, nil))
            case .confirmed(let source, let existing):
                confirmed.append((source, "same as " + existing, nil))
            case .movedSource(let from, let to): moved.append((from, "to " + to, nil))
            case .movedPartial(let from, let to):
                setAside.append((from, "to " + to, "Not verified"))
            case .failed(let path, let problem): failed.append((path, nil, "\(problem)"))
            }
        }
        self.init(
            summary: result.summary(of: plan),
            Self.sections([
                ("Failed", failed), ("Copied and verified", copied),
                ("Metadata written", tagged), ("Identical, confirmed", confirmed),
                ("Sources moved", moved), ("Set aside", setAside), ("Folders created", folders),
            ]))
    }

    /// What an undo did.
    init(_ result: UndoResult, of plan: UndoPlan) {
        var failed: [Line] = []
        var returned: [Line] = []
        var removed: [Line] = []
        for event in result.events {
            switch event {
            case .returned(let from, let to): returned.append((from, "to " + to, nil))
            case .removed(let path, let to): removed.append((path, "now at " + to, nil))
            case .failed(let path, let problem): failed.append((path, nil, "\(problem)"))
            }
        }
        self.init(
            summary: result.summary(of: plan),
            Self.sections([
                ("Failed", failed), ("Sources returned", returned), ("Files removed", removed),
            ]))
    }
}
