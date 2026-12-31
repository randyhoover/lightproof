// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Darwin
import Foundation

/// Why a plan was not started. Nothing has been written.
public enum ApplyError: Error, Equatable, CustomStringConvertible {
    case sourcesChanged(paths: [String])
    case noExifTool

    public var description: String {
        switch self {
        case .noExifTool: "ExifTool is needed to write metadata. Nothing was written."
        case .sourcesChanged(let paths):
            "The source changed after the preview (\(paths.count) files, such as "
                + "\((paths.first ?? "").debugDescription)). Nothing was written; preview again."
        }
    }
}

/// One thing that happened while a plan was applied.
public enum ApplyEvent: Equatable, Sendable {
    public enum Problem: Equatable, Sendable {
        /// Something took the name after the preview. It was left as it is.
        case nameTaken
        case sourceChanged
        case verificationFailed
        case noLongerIdentical
        case interrupted
        /// The step could not be logged, so it was not taken.
        case notLogged
        case metadata(message: String)
        case system(code: Int32)
    }

    case createdFolder(path: String)
    /// `checksum` is the SHA-256 that the source and the copy share, in hex.
    case copied(source: String, destination: String, checksum: String)
    /// The roll sheet was written into a new copy or sidecar, which now has this checksum.
    case wroteMetadata(path: String, checksum: String)
    /// A file that was not copied was checked to be identical to `existing`.
    case confirmed(source: String, existing: String)
    case movedSource(from: String, to: String)
    /// An unverified copy was set aside.
    case movedPartial(from: String, to: String)
    case failed(path: String, problem: Problem)
}

public struct ApplyResult: Equatable, Sendable {
    /// The name of the run's log, to undo it by.
    public internal(set) var run = ""
    public internal(set) var events: [ApplyEvent] = []
    /// True if the run ended early, leaving part of the plan undone.
    public internal(set) var isStopped = false

    public var isComplete: Bool {
        !isStopped
            && !events.contains {
                if case .failed = $0 { true } else { false }
            }
    }
}

extension ImportPlan {
    /// True if applying would change or check anything.
    public var hasWork: Bool {
        !copies.isEmpty || !sidecars.isEmpty || !partials.isEmpty || !moves.isEmpty
    }

    private var writesMetadata: Bool { !sidecars.isEmpty || copies.contains { $0.taken != nil } }

    /// Does what the plan says and nothing else. Sources are moved only if everything before that
    /// worked. Every step is logged first; without a log nothing is done.
    ///
    /// `shouldStop` is asked between steps and while copying. `onEvent` hears of each change.
    public func apply(
        logs: LogStore, shouldStop: () -> Bool = { false },
        onEvent: (ApplyEvent) -> Void = { _ in }
    ) throws -> ApplyResult {
        try Self.check(source: source, destination: destination)
        try checkSources()
        if writesMetadata && (roll == nil || tool == nil) { throw ApplyError.noExifTool }

        let log = try logs.create(run: run)
        let started = LogEntry.started(
            at: Date().timeIntervalSince1970, source: source, destination: destination,
            sourceReview: moves.isEmpty ? nil : sourceReviewAnchor)
        guard log.add(started) else { throw LogError.unusable(path: logs.folder) }

        return withoutActuallyEscaping(shouldStop) { shouldStop in
            withoutActuallyEscaping(onEvent) { onEvent in
                var run = Run(plan: self, log: log, shouldStop: shouldStop, onEvent: onEvent)
                run.result.run = log.run
                run.perform()
                return run.result
            }
        }
    }

    /// Stops the run if any file was added, removed or rewritten since the preview.
    private func checkSources() throws {
        let (files, _) = try Scan.walk(source)
        let now = Dictionary(files.map { ($0.path, $0.stamp) }, uniquingKeysWith: { a, _ in a })
        let changed = Set(now.keys).union(sources.keys).filter { now[$0] != sources[$0] }
        if !changed.isEmpty { throw ApplyError.sourcesChanged(paths: changed.sorted()) }
    }
}

private struct Run {
    let plan: ImportPlan
    let log: RunLog
    let shouldStop: () -> Bool
    let onEvent: (ApplyEvent) -> Void
    var result = ApplyResult()
    /// The checksum of each source that was copied or confirmed.
    private var checksums: [String: String] = [:]
    /// The source checksum behind each copy this run made, which metadata may since have changed.
    private var originals: [String: String] = [:]

    init(
        plan: ImportPlan, log: RunLog, shouldStop: @escaping () -> Bool,
        onEvent: @escaping (ApplyEvent) -> Void
    ) {
        self.plan = plan
        self.log = log
        self.shouldStop = shouldStop
        self.onEvent = onEvent
    }

    mutating func perform() {
        for partial in plan.partials where !isStopping() {
            setAside(partial.source, at: partial.destination)
        }
        for copy in plan.copies where !isStopping() {
            self.copy(copy)
        }
        for duplicate in plan.duplicates where !isStopping() {
            confirm(duplicate)
        }
        for sidecar in plan.sidecars where !isStopping() {
            create(sidecar)
        }
        // A source leaves its place only when the whole run has worked.
        for move in plan.moves where !isStopping() && result.isComplete {
            moveSource(move)
        }
    }

    private mutating func isStopping() -> Bool {
        if !result.isStopped && shouldStop() { result.isStopped = true }
        return result.isStopped
    }

    private mutating func record(_ event: ApplyEvent) {
        result.events.append(event)
        onEvent(event)
    }

    private mutating func fail(_ path: String, _ problem: ApplyEvent.Problem) {
        record(.failed(path: path, problem: problem))
        // Going on would not help after these.
        switch problem {
        case .sourceChanged, .interrupted, .notLogged, .system(ENOSPC), .system(EDQUOT):
            result.isStopped = true
        default: break
        }
    }

    /// Logs a step. If that fails the run stops.
    private mutating func note(_ entry: LogEntry, for path: String) -> Bool {
        if log.add(entry) { return true }
        fail(path, .notLogged)
        return false
    }

    private mutating func makeFolders(_ path: String, below root: String) -> Bool {
        var status = stat()
        if lstat(path, &status) != 0 {
            guard note(.creatingFolder(path: path), for: path) else { return false }
        }
        var created: [String] = []
        let code = FileOperations.makeFolders(path, below: root) { created.append($0) }
        for folder in created { record(.createdFolder(path: folder)) }
        if let code { fail(path, .system(code: code)) }
        return code == nil
    }

    /// Copies to a temporary name, verifies, and only then gives the copy its name.
    private mutating func copy(_ copy: ImportPlan.Copy) {
        guard let folder = prepare(copy.destination) else { return }
        let temporary = temporaryName(for: copy.destination, in: folder)
        let entry = LogEntry.copying(
            source: copy.source, temporary: temporary, destination: copy.destination)
        guard note(entry, for: copy.destination) else { return }
        let descriptor = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
        guard descriptor >= 0 else { return fail(copy.destination, .system(code: errno)) }

        let written = write(copy.source, into: descriptor)
        close(descriptor)

        var problem: ApplyEvent.Problem
        switch written {
        case .failure(let failure):
            problem = failure.problem
        case .success(let checksum):
            let hex = Checksum.hex(checksum)
            if Checksum.sha256(of: temporary) != checksum {
                problem = .verificationFailed
            } else if !log.add(.verified(temporary: temporary, checksum: hex)) {
                problem = .notLogged
            } else {
                var tagged: String?
                var writing: ApplyEvent.Problem?
                if let taken = copy.taken {
                    let isSidecar = copy.destination.lowercased().hasSuffix(".xmp")
                    (tagged, writing) = tag(temporary) { metadata throws(FilmMetadata.Failure) in
                        try metadata.write(into: temporary, taken: taken, isSidecar: isSidecar)
                    }
                }
                if let writing {
                    problem = writing
                } else if let code = FileOperations.rename(temporary, to: copy.destination) {
                    problem = code == EEXIST ? .nameTaken : .system(code: code)
                } else {
                    FileOperations.flush(folder: folder)
                    checksums[copy.source] = hex
                    originals[copy.destination] = hex
                    record(
                        .copied(source: copy.source, destination: copy.destination, checksum: hex))
                    if let tagged {
                        record(.wroteMetadata(path: copy.destination, checksum: tagged))
                    }
                    _ = note(.copied(temporary: temporary), for: copy.destination)
                    return
                }
            }
        }
        abandon(
            temporary, problem: problem,
            at: problem == .sourceChanged ? copy.source : copy.destination)
    }

    /// Makes a sidecar for a picture that was copied or confirmed.
    private mutating func create(_ sidecar: ImportPlan.Sidecar) {
        guard checksums[sidecar.picture] != nil, let folder = prepare(sidecar.destination)
        else { return }
        let temporary = temporaryName(for: sidecar.destination, in: folder)
        let entry = LogEntry.creatingSidecar(
            temporary: temporary, destination: sidecar.destination)
        guard note(entry, for: sidecar.destination) else { return }

        var (checksum, problem) = tag(temporary) { metadata throws(FilmMetadata.Failure) in
            try metadata.createSidecar(at: temporary, taken: sidecar.taken)
        }
        if problem == nil, let code = FileOperations.rename(temporary, to: sidecar.destination) {
            problem = code == EEXIST ? .nameTaken : .system(code: code)
        }
        if let problem { return abandon(temporary, problem: problem, at: sidecar.destination) }
        FileOperations.flush(folder: folder)
        if let checksum {
            record(.wroteMetadata(path: sidecar.destination, checksum: checksum))
        }
        _ = note(.copied(temporary: temporary), for: sidecar.destination)
    }

    /// Makes the folder for a new file and checks that its name is free.
    private mutating func prepare(_ destination: String) -> String? {
        let folder = (destination as NSString).deletingLastPathComponent
        guard makeFolders(folder, below: plan.destination) else { return nil }
        var status = stat()
        guard lstat(destination, &status) != 0 else {
            fail(destination, .nameTaken)
            return nil
        }
        return folder
    }

    /// With the same extension, which tells ExifTool what kind of file it is.
    private func temporaryName(for destination: String, in folder: String) -> String {
        let type = (destination as NSString).pathExtension
        return folder + "/" + Review.partialPrefix + UUID().uuidString + "." + type
    }

    /// Writes metadata into a temporary file and logs its checksum, before it gets its name.
    private func tag(
        _ temporary: String, write: (FilmMetadata) throws(FilmMetadata.Failure) -> Void
    ) -> (String?, ApplyEvent.Problem?) {
        guard let roll = plan.roll, let tool = plan.tool else {
            return (nil, .metadata(message: "ExifTool is not available"))
        }
        do {
            try write(FilmMetadata(roll: roll, tool: tool))
        } catch {
            return (nil, .metadata(message: error.message))
        }
        guard let checksum = Checksum.sha256(of: temporary).map(Checksum.hex) else {
            return (nil, .verificationFailed)
        }
        guard log.add(.tagged(temporary: temporary, checksum: checksum)) else {
            return (nil, .notLogged)
        }
        return (checksum, nil)
    }

    /// Gives up on a temporary file, and sets aside what there is of it.
    private mutating func abandon(
        _ temporary: String, problem: ApplyEvent.Problem, at path: String
    ) {
        // Before anything else, so that undo does not take what has this name for the copy.
        if !log.add(.notCopied(temporary: temporary)) { result.isStopped = true }
        fail(path, problem)
        var status = stat()
        if lstat(temporary, &status) == 0 {
            setAside(temporary, at: plan.reviewPath(forPartial: temporary))
        }
    }

    private struct Failure: Error {
        let problem: ApplyEvent.Problem
    }

    /// Streams a source into an open file and returns the SHA-256 of what was read.
    private func write(_ source: String, into output: Int32) -> Result<SHA256.Digest, Failure> {
        func failure(_ problem: ApplyEvent.Problem) -> Result<SHA256.Digest, Failure> {
            .failure(Failure(problem: problem))
        }

        let input = open(source, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard input >= 0 else { return failure(.system(code: errno)) }
        defer { close(input) }
        var status = stat()
        guard fstat(input, &status) == 0, FileStamp(status) == plan.sources[source] else {
            return failure(.sourceChanged)
        }
        // So that verifying reads from the drive, not from memory.
        _ = fcntl(output, F_NOCACHE, 1)

        var hash = SHA256()
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            if shouldStop() { return failure(.interrupted) }
            let count = buffer.withUnsafeMutableBytes { read(input, $0.baseAddress, $0.count) }
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                return failure(.system(code: errno))
            }
            var done = 0
            while done < count {
                let wrote = buffer.withUnsafeBytes {
                    Darwin.write(output, $0.baseAddress! + done, count - done)
                }
                if wrote < 0 && errno != EINTR { return failure(.system(code: errno)) }
                done += max(wrote, 0)
            }
            buffer.withUnsafeBytes { hash.update(bufferPointer: .init(rebasing: $0[..<count])) }
        }

        guard fstat(input, &status) == 0, FileStamp(status) == plan.sources[source],
            let original = plan.sources[source]
        else { return failure(.sourceChanged) }
        // The copy keeps the date the file was last changed.
        var times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), original.modified]
        _ = futimens(output, &times)
        guard FileOperations.flush(output) else { return failure(.system(code: errno)) }
        return .success(hash.finalize())
    }

    private mutating func confirm(_ duplicate: ImportPlan.Duplicate) {
        guard let checksum = Checksum.sha256(of: duplicate.source),
            Checksum.hex(checksum)
                == (originals[duplicate.existing]
                    ?? Checksum.sha256(of: duplicate.existing).map(Checksum.hex))
        else { return fail(duplicate.source, .noLongerIdentical) }
        checksums[duplicate.source] = Checksum.hex(checksum)
        record(.confirmed(source: duplicate.source, existing: duplicate.existing))
    }

    private mutating func moveSource(_ move: ImportPlan.Move) {
        var status = stat()
        guard lstat(move.source, &status) == 0, FileStamp(status) == plan.sources[move.source]
        else { return fail(move.source, .sourceChanged) }
        guard let checksum = checksums[move.source], let anchor = plan.sourceReviewAnchor,
            makeFolders((move.destination as NSString).deletingLastPathComponent, below: anchor)
        else { return }
        let entry = LogEntry.movingSource(
            from: move.source, to: move.destination, checksum: checksum)
        guard note(entry, for: move.source) else { return }
        if let code = FileOperations.rename(move.source, to: move.destination) {
            _ = note(.notMovedSource(from: move.source), for: move.source)
            return fail(move.source, code == EEXIST ? .nameTaken : .system(code: code))
        }
        record(.movedSource(from: move.source, to: move.destination))
        _ = note(.movedSource(from: move.source), for: move.source)
    }

    /// Moves an unverified copy into the review folder. If that fails it stays, and is reported.
    private mutating func setAside(_ path: String, at destination: String) {
        let folder = (destination as NSString).deletingLastPathComponent
        guard makeFolders(folder, below: plan.destination),
            note(.settingAside(from: path, to: destination), for: path)
        else { return }
        if let code = FileOperations.rename(path, to: destination) {
            return fail(path, .system(code: code))
        }
        record(.movedPartial(from: path, to: destination))
    }
}
