// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation

public enum LogError: Error, Equatable, CustomStringConvertible {
    case unusable(path: String)
    case busy(run: String)
    case noSuchRun(String)
    case damaged(path: String)

    public var description: String {
        switch self {
        case .unusable(let path):
            "The log at \(path.debugDescription) cannot be written or read. Nothing was changed."
        case .busy(let run): "The run \(run.debugDescription) is still in use."
        case .noSuchRun(let run): "There is no log of a run \(run.debugDescription)."
        case .damaged(let path):
            "The log at \(path.debugDescription) is damaged. Nothing was changed."
        }
    }
}

/// One line of a run's log. A step is logged before it is taken, and again once it has worked or
/// failed, so that after a crash the log and the disk together tell what happened.
enum LogEntry: Codable, Equatable {
    case started(at: Double, source: String, destination: String, sourceReview: String?)
    case creatingFolder(path: String)
    case copying(source: String, temporary: String, destination: String)
    /// The temporary copy matches, and is about to be given its name.
    case verified(temporary: String, checksum: String)
    /// The roll sheet was written into the temporary file, which now has this checksum.
    case tagged(temporary: String, checksum: String)
    case creatingSidecar(temporary: String, destination: String)
    case copied(temporary: String)
    case notCopied(temporary: String)
    case movingSource(from: String, to: String, checksum: String)
    case movedSource(from: String)
    case notMovedSource(from: String)
    /// An unverified copy is about to be moved into a review folder.
    case settingAside(from: String, to: String)

    // Undo
    case removing(path: String)
    case removed(path: String, to: String)
    case returning(from: String, to: String)
    case returned(original: String)
}

/// Where the logs are kept: on this Mac, readable only by the user. They hold file paths.
public struct LogStore: Sendable {
    private static let fileExtension = "jsonl"

    public let folder: String

    public init(folder: String) {
        self.folder = folder
    }

    public static var standard: LogStore {
        LogStore(folder: NSHomeDirectory() + "/Library/Application Support/Lightproof/Logs")
    }

    private func path(of run: String) -> String {
        "\(folder)/\(run).\(Self.fileExtension)"
    }

    /// Starts the log of a new run. A number is added to the name if it is taken.
    func create(run: String) throws(LogError) -> RunLog {
        try? FileManager.default.createDirectory(
            atPath: folder, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        var status = stat()
        guard lstat(folder, &status) == 0, status.st_mode & S_IFMT == S_IFDIR,
            status.st_uid == getuid()
        else { throw .unusable(path: folder) }

        for number in 1..<1000 {
            let name = number == 1 ? run : "\(run)-\(number)"
            let descriptor = Darwin.open(
                path(of: name), O_WRONLY | O_APPEND | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
            if descriptor >= 0 {
                let log = RunLog(run: name, descriptor: descriptor)
                guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw .busy(run: name) }
                FileOperations.flush(folder: folder)
                return log
            }
            if errno != EEXIST { break }
        }
        throw .unusable(path: path(of: run))
    }

    /// Opens an earlier run's log, to read it and add to it. Nobody else can until it is closed.
    func open(run: String) throws(LogError) -> (RunLog, [LogEntry]) {
        guard !run.isEmpty, !run.hasPrefix("."), !run.contains("/") else { throw .noSuchRun(run) }
        let path = path(of: run)
        let descriptor = Darwin.open(path, O_RDWR | O_APPEND | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            throw errno == ENOENT ? .noSuchRun(run) : .unusable(path: path)
        }
        let log = RunLog(run: run, descriptor: descriptor)
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw .busy(run: run) }

        guard let data = log.contents() else { throw .unusable(path: path) }
        // A crash can leave half a line. It is skipped, and must not swallow the next entry.
        log.endsMidLine = data.last.map { $0 != UInt8(ascii: "\n") } ?? false
        let decoder = JSONDecoder()
        let entries = data.split(separator: UInt8(ascii: "\n")).compactMap {
            try? decoder.decode(LogEntry.self, from: $0)
        }
        return (log, entries)
    }

    /// Every run with a log, newest first.
    func runs() throws(LogError) -> [String] {
        var status = stat()
        if lstat(folder, &status) != 0 && errno == ENOENT { return [] }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else {
            throw .unusable(path: folder)
        }
        // Names start with the date and time.
        return names.filter { ($0 as NSString).pathExtension == Self.fileExtension }
            .map { ($0 as NSString).deletingPathExtension }
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
    }
}

/// An open log. Entries are only ever added.
final class RunLog {
    let run: String
    private let descriptor: Int32
    fileprivate var endsMidLine = false

    fileprivate init(run: String, descriptor: Int32) {
        self.run = run
        self.descriptor = descriptor
    }

    deinit { close(descriptor) }

    /// Adds an entry and asks the drive to store it. False if it may not have been stored.
    func add(_ entry: LogEntry) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var data = try? encoder.encode(entry) else { return false }
        data.append(UInt8(ascii: "\n"))
        if endsMidLine { data.insert(UInt8(ascii: "\n"), at: data.startIndex) }
        // If this fails, part of it may have been written.
        endsMidLine = true
        guard write(data) else { return false }
        endsMidLine = false
        return FileOperations.flush(descriptor)
    }

    private func write(_ data: Data) -> Bool {
        data.withUnsafeBytes { buffer in
            var done = 0
            while done < buffer.count {
                let wrote = Darwin.write(
                    descriptor, buffer.baseAddress! + done, buffer.count - done)
                if wrote < 0 && errno != EINTR { return false }
                done += max(wrote, 0)
            }
            return true
        }
    }

    fileprivate func contents() -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
            if count == 0 { return data }
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            data.append(contentsOf: buffer[..<count])
        }
    }
}
