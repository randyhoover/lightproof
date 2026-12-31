// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation

/// What undoing one run would do. Making it only reads.
public struct UndoPlan: Equatable, Sendable {
    /// A moved source goes back to its old place.
    public struct Return: Equatable, Sendable {
        public let from: String
        public let to: String
        let checksum: String
    }

    /// A file the run created is taken out of the destination.
    public struct Removal: Equatable, Sendable {
        public let path: String
        /// Where it goes if the review folder is chosen.
        public let reviewPath: String
        /// Nil for an unverified copy, which was never a finished file.
        let checksum: String?
        /// True if the file it was copied from is not there any more.
        public let isOnlyCopy: Bool

        public var isPartial: Bool { checksum == nil }
    }

    /// Something that is left where it is.
    public struct Kept: Equatable, Sendable {
        public enum Reason: Equatable, Sendable {
            case changed, missing, oldPlaceTaken
        }

        public let path: String
        public let reason: Reason
    }

    public internal(set) var run = ""
    public internal(set) var source = ""
    public internal(set) var destination = ""
    public internal(set) var returns: [Return] = []
    public internal(set) var removals: [Removal] = []
    public internal(set) var kept: [Kept] = []
    var sourceReview: String?

    public var hasWork: Bool { !returns.isEmpty || !removals.isEmpty }

    /// Plans the undo of `run`, or of the latest run that has something left to undo. Nil if no
    /// run has.
    public static func make(run: String? = nil, logs: LogStore) throws -> UndoPlan? {
        if let run { return try plan(run: run, logs: logs) }
        for run in try logs.runs() {
            let plan = try plan(run: run, logs: logs)
            if plan.hasWork { return plan }
        }
        return nil
    }

    private static func plan(run: String, logs: LogStore) throws(LogError) -> UndoPlan {
        let (_, entries) = try logs.open(run: run)
        let damaged = LogError.damaged(path: "\(logs.folder)/\(run).jsonl")
        guard case .started(_, let source, let destination, let sourceReview) = entries.first
        else {
            // A run that stopped while writing its first line did nothing.
            if entries.isEmpty { return UndoPlan(run: run) }
            throw damaged
        }
        var plan = UndoPlan(
            run: run, source: source, destination: destination, sourceReview: sourceReview)
        let history = History(entries)

        // Only what is inside the run's own folders is ever touched.
        for move in history.moves {
            guard isInside(move.from, source), let sourceReview, isInside(move.to, sourceReview)
            else { throw damaged }
        }
        for copy in history.copies {
            guard isInside(copy.destination, destination), isInside(copy.temporary, destination)
            else { throw damaged }
        }

        for move in history.moves where !move.failed && !history.returned.contains(move.from) {
            plan.consider(move)
        }
        for copy in history.copies {
            plan.consider(copy, moves: history.moves, removed: history.removed)
        }
        return plan
    }

    private mutating func consider(_ move: History.Move) {
        if exists(move.to) {
            guard matches(move.to, move.checksum) else {
                // Without the second entry, what is there may never have been moved by this run.
                if move.completed || !exists(move.from) {
                    kept.append(.init(path: move.to, reason: .changed))
                }
                return
            }
            if exists(move.from) {
                kept.append(.init(path: move.to, reason: .oldPlaceTaken))
            } else {
                returns.append(.init(from: move.to, to: move.from, checksum: move.checksum))
            }
        } else if move.completed || !exists(move.from) {
            kept.append(.init(path: move.to, reason: .missing))
        }
    }

    private mutating func consider(
        _ copy: History.Copy, moves: [History.Move], removed: Set<String>
    ) {
        func remove(_ path: String, checksum: String?, isOnlyCopy: Bool = false) {
            removals.append(
                .init(
                    path: path, reviewPath: Review.path(for: path, in: destination, run: run),
                    checksum: checksum, isOnlyCopy: isOnlyCopy))
        }

        // Still under its temporary name, so it never got the final one.
        if exists(copy.temporary) && !removed.contains(copy.temporary) {
            // The empty file that reserves the name on exFAT and FAT. It goes first, while the
            // temporary file still shows what it is.
            if copy.current != nil && !copy.failed && !removed.contains(copy.destination)
                && isEmptyFile(copy.destination)
            {
                remove(copy.destination, checksum: nil)
            }
            remove(copy.temporary, checksum: nil)
            return
        }
        // A temporary file that was set aside or removed never became the copy.
        guard let checksum = copy.current, !copy.failed, !removed.contains(copy.temporary),
            !removed.contains(copy.destination)
        else { return }

        guard exists(copy.destination) else {
            kept.append(.init(path: copy.destination, reason: .missing))
            return
        }
        guard matches(copy.destination, checksum) else {
            kept.append(.init(path: copy.destination, reason: .changed))
            return
        }
        // A new sidecar was not copied from anything.
        guard let source = copy.source, let original = copy.checksum else {
            return remove(copy.destination, checksum: checksum)
        }
        let moved = moves.first { $0.from == source }
        let hasSource =
            matches(source, original) || (moved.map { matches($0.to, original) } ?? false)
        remove(copy.destination, checksum: checksum, isOnlyCopy: !hasSource)
    }
}

/// What a log says was done, and already undone.
private struct History {
    struct Copy {
        /// Nil for a new sidecar.
        let source: String?
        let temporary: String
        let destination: String
        /// What the source and the copy shared.
        var checksum: String?
        /// Set once metadata has been written into the copy.
        var tagged: String?
        var failed = false

        var current: String? { tagged ?? checksum }
    }

    struct Move {
        let from: String
        let to: String
        let checksum: String
        var completed = false
        var failed = false
    }

    var copies: [Copy] = []
    var moves: [Move] = []
    var removed: Set<String> = []
    var returned: Set<String> = []

    init(_ entries: [LogEntry]) {
        var copyIndex: [String: Int] = [:]
        var moveIndex: [String: Int] = [:]
        for entry in entries {
            switch entry {
            case .copying(let source, let temporary, let destination):
                copyIndex[temporary] = copies.count
                copies.append(
                    Copy(source: source, temporary: temporary, destination: destination))
            case .verified(let temporary, let checksum):
                if let index = copyIndex[temporary] { copies[index].checksum = checksum }
            case .tagged(let temporary, let checksum):
                if let index = copyIndex[temporary] { copies[index].tagged = checksum }
            case .creatingSidecar(let temporary, let destination):
                copyIndex[temporary] = copies.count
                copies.append(Copy(source: nil, temporary: temporary, destination: destination))
            case .notCopied(let temporary):
                if let index = copyIndex[temporary] { copies[index].failed = true }
            case .movingSource(let from, let to, let checksum):
                moveIndex[from] = moves.count
                moves.append(Move(from: from, to: to, checksum: checksum))
            case .movedSource(let from):
                if let index = moveIndex[from] { moves[index].completed = true }
            case .notMovedSource(let from):
                if let index = moveIndex[from] { moves[index].failed = true }
            case .removed(let path, _):
                removed.insert(path)
            case .returned(let original):
                returned.insert(original)
            case .started, .creatingFolder, .copied, .settingAside, .removing, .returning:
                break
            }
        }
    }
}

/// Something that happened while a run was undone.
public enum UndoEvent: Equatable, Sendable {
    public enum Problem: Equatable, Sendable {
        /// It changed after the preview. It was left as it is.
        case changed
        case notLogged
        case system(code: Int32)
        case trash(message: String)
    }

    case returned(from: String, to: String)
    /// A file was moved to the review folder or the Trash, where it is now at `to`.
    case removed(path: String, to: String)
    case failed(path: String, problem: Problem)
}

public struct UndoResult: Equatable, Sendable {
    public internal(set) var events: [UndoEvent] = []
    /// True if it ended early, leaving part of the plan undone.
    public internal(set) var isStopped = false

    public var isComplete: Bool {
        !isStopped
            && !events.contains {
                if case .failed = $0 { true } else { false }
            }
    }
}

/// Where undo puts the files a run created.
public enum UndoTarget: Sendable {
    case reviewFolder
    case trash
}

/// Moves a file to the Trash and returns where it is then.
typealias Trasher = (String) throws -> String

extension UndoPlan {
    /// Does what the plan says, checking each file again just before it is touched.
    public func apply(
        to target: UndoTarget, logs: LogStore, shouldStop: () -> Bool = { false },
        onEvent: (UndoEvent) -> Void = { _ in }
    ) throws -> UndoResult {
        try apply(to: target, logs: logs, shouldStop: shouldStop, onEvent: onEvent) { path in
            var result: NSURL?
            try FileManager.default.trashItem(at: URL(filePath: path), resultingItemURL: &result)
            return result?.path ?? ""
        }
    }

    func apply(
        to target: UndoTarget, logs: LogStore, shouldStop: () -> Bool,
        onEvent: (UndoEvent) -> Void, trash: Trasher
    ) throws -> UndoResult {
        let (log, _) = try logs.open(run: run)
        var result = UndoResult()

        func record(_ event: UndoEvent) {
            result.events.append(event)
            onEvent(event)
        }
        func fail(_ path: String, _ problem: UndoEvent.Problem) {
            record(.failed(path: path, problem: problem))
            if problem == .notLogged { result.isStopped = true }
        }
        func isStopping() -> Bool {
            if !result.isStopped && shouldStop() { result.isStopped = true }
            return result.isStopped
        }

        // Sources first, so that they are home before their copies leave.
        for item in returns where !isStopping() {
            // Missing folders are made again below the source, but never the source itself.
            let folder = (item.to as NSString).deletingLastPathComponent
            guard matches(item.from, item.checksum) else {
                fail(item.from, .changed)
                continue
            }
            if let code = FileOperations.makeFolders(folder, below: source, created: { _ in }) {
                fail(item.to, .system(code: code))
                continue
            }
            guard log.add(.returning(from: item.from, to: item.to)) else {
                fail(item.from, .notLogged)
                continue
            }
            if let code = FileOperations.rename(item.from, to: item.to) {
                fail(item.to, .system(code: code))
                continue
            }
            FileOperations.flush(folder: folder)
            record(.returned(from: item.from, to: item.to))
            if !log.add(.returned(original: item.to)) { fail(item.to, .notLogged) }
        }

        for item in removals where !isStopping() {
            let unchanged = item.checksum.map { matches(item.path, $0) } ?? exists(item.path)
            // Every folder on the way must still be a plain folder.
            let folder = (item.path as NSString).deletingLastPathComponent
            guard unchanged,
                FileOperations.makeFolders(folder, below: destination, created: { _ in }) == nil
            else {
                fail(item.path, .changed)
                continue
            }

            var moved = item.reviewPath
            if target == .reviewFolder {
                let review = (moved as NSString).deletingLastPathComponent
                if let code = FileOperations.makeFolders(
                    review, below: destination, created: { _ in })
                {
                    fail(item.path, .system(code: code))
                    continue
                }
            }
            guard log.add(.removing(path: item.path)) else {
                fail(item.path, .notLogged)
                continue
            }
            switch target {
            case .reviewFolder:
                if let code = FileOperations.rename(item.path, to: moved) {
                    fail(item.path, .system(code: code))
                    continue
                }
            case .trash:
                do {
                    moved = try trash(item.path)
                } catch {
                    fail(item.path, .trash(message: error.localizedDescription))
                    continue
                }
            }
            FileOperations.flush(folder: folder)
            record(.removed(path: item.path, to: moved))
            if !log.add(.removed(path: item.path, to: moved)) { fail(item.path, .notLogged) }
        }
        return result
    }
}

private func isInside(_ path: String, _ folder: String) -> Bool {
    path.hasPrefix(folder == "/" ? folder : folder + "/")
        && !path.split(separator: "/").contains("..")
}

private func exists(_ path: String) -> Bool {
    var status = stat()
    return lstat(path, &status) == 0
}

private func isEmptyFile(_ path: String) -> Bool {
    var status = stat()
    return lstat(path, &status) == 0 && status.st_mode & S_IFMT == S_IFREG && status.st_size == 0
}

private func matches(_ path: String, _ checksum: String) -> Bool {
    Checksum.sha256(of: path).map(Checksum.hex) == checksum
}
