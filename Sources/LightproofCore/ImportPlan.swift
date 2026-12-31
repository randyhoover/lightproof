// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Darwin
import Foundation

public enum PlanError: Error, Equatable, CustomStringConvertible {
    case badDestination(path: String)
    case destinationInSource(path: String)
    case tooManyFrames(count: Int)

    public var description: String {
        switch self {
        case .badDestination(let path):
            "\(path.debugDescription) is not an existing folder. Symlinks are not followed."
        case .destinationInSource(let path):
            "\(path.debugDescription) is inside the source folder, which must stay as it is."
        case .tooManyFrames(let count):
            "The source has \(count) pictures, far more than one roll of film."
        }
    }
}

/// What an import would do. Making a plan only reads.
public struct ImportPlan: Equatable, Sendable {
    public struct Copy: Equatable, Sendable {
        public let source: String
        public let destination: String
        /// True if a number was added because the name was taken.
        public let isRenamed: Bool
        /// True if ExifTool could not read the source, which may then be damaged.
        public let isUnreadable: Bool
        /// Set if the roll sheet is written into the copy: the date and time that keeps its frame
        /// in order.
        public let taken: CaptureDate?
    }

    /// A new XMP sidecar, which carries a roll sheet for a RAW file.
    public struct Sidecar: Equatable, Sendable {
        /// The source of the picture it is for.
        public let picture: String
        public let destination: String
        public let taken: CaptureDate
    }

    /// A file that need not be copied, because an identical one is or will be at `existing`.
    public struct Duplicate: Equatable, Sendable {
        public let source: String
        public let existing: String
    }

    /// A file to set aside in a review folder.
    public struct Move: Equatable, Sendable {
        public let source: String
        public let destination: String
    }

    public struct LeftOut: Equatable, Sendable {
        public enum Reason: Equatable, Sendable {
            case noDate, unreadable, nameTooLong, noFreeName
            /// Something that is not a plain folder is where a folder is needed.
            case blocked(path: String)
        }

        public let source: String
        public let reason: Reason
    }

    public internal(set) var newFolders: [String] = []
    public internal(set) var copies: [Copy] = []
    public internal(set) var sidecars: [Sidecar] = []
    public internal(set) var duplicates: [Duplicate] = []
    public internal(set) var leftOut: [LeftOut] = []
    /// Sources to move once everything else has worked. Empty unless asked for.
    public internal(set) var moves: [Move] = []
    /// Unverified copies left by an interrupted run, to set aside.
    public internal(set) var partials: [Move] = []
    /// What the scan did not look at.
    public let skipped: [SkippedItem]

    /// The scanned folder and the folder imported into.
    public internal(set) var source = ""
    public let destination: String
    /// Set for a film import.
    public internal(set) var roll: RollSheet?
    /// Writes the metadata. Needed for a film import.
    var tool: ExifTool?
    /// Every source file as it was when the plan was made.
    var sources: [String: FileStamp] = [:]
    /// The existing folder that the sources' review folder is made in.
    var sourceReviewAnchor: String?
    /// Names the review folders of this run.
    var run = Review.runName()

    /// Scans `source` and plans its import into `destination`. Both are absolute paths.
    public static func make(
        source: String, destination: String, layout: Layout, date: DateTag = .original,
        moveSources: Bool = false, roll: RollSheet? = nil, using tool: ExifTool
    ) throws -> ImportPlan {
        let destination = trimmed(destination)
        // Before the scan, which can take a while.
        try check(source: trimmed(source), destination: destination)
        let scan = try Scan.folder(URL(filePath: source), using: tool, date: date)
        let frames = scan.groups.count { $0.hasPicture }
        if roll != nil && frames > Planner.mostFrames {
            throw PlanError.tooManyFrames(count: frames)
        }
        return make(
            scan: scan, source: trimmed(URL(filePath: source).path(percentEncoded: false)),
            destination: destination, layout: layout, moveSources: moveSources, roll: roll,
            tool: tool)
    }

    /// `source` must be spelled as it is at the start of the scanned paths.
    static func make(
        scan: Scan, source: String, destination: String, layout: Layout, moveSources: Bool,
        roll: RollSheet? = nil, tool: ExifTool? = nil
    ) -> ImportPlan {
        var plan = Planner(destination: destination, layout: layout, roll: roll).plan(scan)
        plan.source = source
        plan.tool = tool
        for file in scan.groups.flatMap(\.files) { plan.sources[file.path] = file.stamp }

        if moveSources, let review = Review.forSources(of: source, run: plan.run) {
            plan.sourceReviewAnchor = review.anchor
            let imported = plan.copies.map(\.source) + plan.duplicates.map(\.source)
            plan.moves = imported.map { path in
                let below = path.utf8.dropFirst(source.utf8.count)
                let relative = String(decoding: below, as: UTF8.self)
                return Move(source: path, destination: review.folder + relative)
            }
        }
        return plan
    }

    /// Where an unverified copy inside the destination is set aside.
    func reviewPath(forPartial path: String) -> String {
        Review.path(for: path, in: destination, run: run)
    }

    /// The destination must be a real folder, and not the source or anything inside it.
    static func check(source: String, destination: String) throws(PlanError) {
        var status = stat()
        guard destination.hasPrefix("/"), lstat(destination, &status) == 0,
            status.st_mode & S_IFMT == S_IFDIR, let real = realpath(destination, nil)
        else { throw .badDestination(path: destination) }
        defer { free(real) }

        var sourceStatus = stat()
        // The scan reports a source that is missing.
        guard lstat(source, &sourceStatus) == 0 else { return }

        // Compared by identity, since one folder can be spelled in several ways.
        var folder = String(cString: real)
        while true {
            if stat(folder, &status) == 0, status.st_dev == sourceStatus.st_dev,
                status.st_ino == sourceStatus.st_ino
            {
                throw .destinationInSource(path: destination)
            }
            if folder == "/" { return }
            folder = (folder as NSString).deletingLastPathComponent
        }
    }

    /// Without trailing slashes, which would make the system follow a symlink.
    private static func trimmed(_ path: String) -> String {
        var path = path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }
}

/// Chooses a folder and a free name for every group.
struct Planner {
    /// How many numbers to try before giving up on a name.
    private static let attempts = 1000

    let destination: String
    let layout: Layout
    let roll: RollSheet?

    /// Frames are one second apart from noon, and must stay on the shoot date.
    static let mostFrames = 12 * 60 * 60

    /// Something in a destination folder, there now or planned.
    private struct Entry {
        /// Where its contents can be read now.
        let contents: String
        /// Where it will be.
        let path: String
    }

    /// A destination folder's entries by folded name, and the base names in use.
    private struct Folder {
        var entries: [String: Entry] = [:]
        var stems: Set<String> = []
        /// Unverified copies left there by an interrupted run.
        var partials: [String] = []

        mutating func add(_ name: String, _ entry: Entry) {
            entries[fold(name)] = entry
            stems.insert(fold(stem(of: name)))
        }
    }

    private var folders: [String: Folder] = [:]
    private var checksums: [String: SHA256.Digest?] = [:]

    init(destination: String, layout: Layout, roll: RollSheet? = nil) {
        self.destination = destination
        self.layout = layout
        self.roll = roll
    }

    func plan(_ scan: Scan) -> ImportPlan {
        var planner = self
        var plan = ImportPlan(skipped: scan.skipped, destination: destination)
        plan.roll = roll
        let times = frameTimes(scan.groups)
        for (index, group) in scan.groups.enumerated() {
            planner.add(group, taken: times[index], to: &plan)
        }
        return plan
    }

    /// Times for the frames of a roll, by group. Names are compared as Finder does, so that
    /// `2.jpg` comes before `10.jpg`. A frame that is left out still keeps its place.
    private func frameTimes(_ groups: [FileGroup]) -> [Int: CaptureDate] {
        guard let roll else { return [:] }
        let frames = groups.indices.filter { groups[$0].hasPicture }.sorted {
            let (first, second) = (groups[$0].files[0].path, groups[$1].files[0].path)
            return first.compare(second, options: [.caseInsensitive, .numeric]) == .orderedAscending
        }
        return Dictionary(
            uniqueKeysWithValues: frames.enumerated().map {
                ($1, roll.shootDate.adding(seconds: $0))
            })
    }

    private mutating func add(
        _ group: FileGroup, taken: CaptureDate?, to plan: inout ImportPlan
    ) {
        func leaveOut(_ reason: ImportPlan.LeftOut.Reason) {
            plan.leftOut += group.files.map { .init(source: $0.path, reason: reason) }
        }

        // A roll sheet dates the whole roll. The dates in scans say when they were scanned.
        guard let date = roll?.shootDate ?? group.captureDate else { return leaveOut(.noDate) }

        // Each folder below the destination must be a plain folder or not there yet.
        var path = destination
        var missing: [String] = []
        for name in layout.folders(for: date) {
            path += (path == "/" ? "" : "/") + name
            var status = stat()
            if lstat(path, &status) == 0 {
                guard status.st_mode & S_IFMT == S_IFDIR else {
                    return leaveOut(.blocked(path: path))
                }
            } else if errno == ENOENT {
                missing.append(path)
            } else {
                return leaveOut(.blocked(path: path))
            }
        }

        let key = fold(path)
        guard var folder = folders[key] ?? contents(of: path, isMissing: !missing.isEmpty) else {
            return leaveOut(.blocked(path: path))
        }

        // Listed the first time the folder is planned into.
        if folders[key] == nil {
            folders[key] = folder
            plan.partials += folder.partials.map {
                .init(source: $0, destination: plan.reviewPath(forPartial: $0))
            }
        }

        // The whole group gets the same number, so that it stays together.
        let names = group.files.map { ($0.path as NSString).lastPathComponent }
        let base =
            names.map { ($0 as NSString).deletingPathExtension }
            .min { $0.count < $1.count } ?? ""

        search: for number in 0..<Self.attempts {
            var next = folder
            var copies: [ImportPlan.Copy] = []
            var duplicates: [ImportPlan.Duplicate] = []
            var sidecars: [ImportPlan.Sidecar] = []
            // Proprietary RAW is never rewritten. A DNG is not proprietary.
            let raw = group.files.first { needsSidecar($0.path) }
            let suffix = number == 0 ? "" : "-\(number)"

            for (file, name) in zip(group.files, names) {
                let newName = base + suffix + String(name.dropFirst(base.count))
                guard newName.utf8.count <= Layout.longestName else {
                    return leaveOut(.nameTooLong)
                }
                if let entry = next.entries[fold(newName)] {
                    guard let checksum = checksum(of: file.path) else {
                        return leaveOut(.unreadable)
                    }
                    guard checksum == self.checksum(of: entry.contents) else { continue search }
                    duplicates.append(.init(source: file.path, existing: entry.path))
                } else {
                    let target = path + "/" + newName
                    next.add(newName, Entry(contents: file.path, path: target))
                    copies.append(
                        .init(
                            source: file.path, destination: target, isRenamed: number > 0,
                            isUnreadable: file.isUnreadable,
                            taken: writes(file, inGroupWithRaw: raw != nil) ? taken : nil))
                }
            }

            // Lightroom reads `IMG.xmp`. One already in the destination is left as it is.
            let sidecar = base + suffix + ".xmp"
            if let raw, let taken, next.entries[fold(sidecar)] == nil {
                let target = path + "/" + sidecar
                next.add(sidecar, Entry(contents: raw.path, path: target))
                sidecars.append(.init(picture: raw.path, destination: target, taken: taken))
            }

            // Without an identical file, a base name in use belongs to some other picture, whose
            // sidecar would be taken for this one's, or the other way round.
            if duplicates.isEmpty && folder.stems.contains(fold(base + suffix)) { continue }

            folder = next
            folders[key] = folder
            if !copies.isEmpty || !sidecars.isEmpty {
                plan.newFolders += missing.filter { !plan.newFolders.contains($0) }
            }
            plan.copies += copies
            plan.duplicates += duplicates
            plan.sidecars += sidecars
            return
        }
        leaveOut(.noFreeName)
    }

    private func needsSidecar(_ path: String) -> Bool {
        let type = (path as NSString).pathExtension.lowercased()
        return ScannedFile.Kind(fileExtension: type) == .raw && type != "dng"
    }

    /// Whether the roll sheet goes into the copy of this file.
    private func writes(_ file: ScannedFile, inGroupWithRaw: Bool) -> Bool {
        if file.kind == .sidecar { return inGroupWithRaw }
        // Writing into a damaged picture would fail. It is copied as it is.
        return !needsSidecar(file.path) && !file.isUnreadable
    }

    /// What is in a destination folder now. Nil if it cannot be listed.
    private func contents(of path: String, isMissing: Bool) -> Folder? {
        var folder = Folder()
        if isMissing { return folder }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else {
            return nil
        }
        for name in names.sorted() {
            if name.hasPrefix(Review.partialPrefix) {
                folder.partials.append(path + "/" + name)
            } else {
                folder.add(name, Entry(contents: path + "/" + name, path: path + "/" + name))
            }
        }
        return folder
    }

    private mutating func checksum(of path: String) -> SHA256.Digest? {
        if let known = checksums[path] { return known }
        let checksum = Checksum.sha256(of: path)
        checksums[path] = checksum
        return checksum
    }
}

/// macOS volumes usually ignore case in names, so names that differ only by case collide.
private func fold(_ name: String) -> String {
    name.lowercased()
}

/// The base name that ties a file to its sidecar: `IMG.CR3.xmp` and `IMG.CR3` are both `IMG`.
private func stem(of name: String) -> String {
    var stem = (name as NSString).deletingPathExtension
    if ScannedFile.Kind(fileExtension: (name as NSString).pathExtension) == .sidecar,
        let inner = ScannedFile.Kind(fileExtension: (stem as NSString).pathExtension),
        inner != .sidecar
    {
        stem = (stem as NSString).deletingPathExtension
    }
    return stem
}
