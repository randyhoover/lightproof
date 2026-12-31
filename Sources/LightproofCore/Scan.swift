// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation

/// A photo or sidecar found in the source folder.
public struct ScannedFile: Equatable, Sendable {
    public enum Kind: Int, Sendable {
        // In the order a group's date and camera are taken from.
        case raw, image, sidecar

        init?(fileExtension: String) {
            switch fileExtension.lowercased() {
            case "3fr", "arw", "cr2", "cr3", "dng", "erf", "fff", "iiq", "nef", "nrw", "orf",
                "pef", "raf", "rw2", "rwl", "sr2", "srw", "x3f":
                self = .raw
            case "heic", "heif", "jpeg", "jpg", "tif", "tiff": self = .image
            case "xmp": self = .sidecar
            default: return nil
            }
        }
    }

    public let path: String
    public let kind: Kind
    /// How the file was on disk when it was listed.
    var stamp: FileStamp?
    /// Nil if the file has no usable date. It is never taken from the file system.
    public internal(set) var captureDate: CaptureDate?
    public internal(set) var camera: String?
    /// True if ExifTool could not read the file, which may then be damaged.
    public internal(set) var isUnreadable = false
}

/// What tells whether a file has been replaced or rewritten.
struct FileStamp: Equatable, Sendable {
    let device: Int32
    let inode: UInt64
    let size: Int64
    let seconds: Int
    let nanoseconds: Int

    init(_ status: stat) {
        device = status.st_dev
        inode = status.st_ino
        size = status.st_size
        seconds = status.st_mtimespec.tv_sec
        nanoseconds = status.st_mtimespec.tv_nsec
    }

    var modified: timespec { timespec(tv_sec: seconds, tv_nsec: nanoseconds) }
}

/// Files that belong together: the same folder and base name.
public struct FileGroup: Equatable, Sendable {
    /// RAW files first, then other pictures, then sidecars.
    public let files: [ScannedFile]

    public var captureDate: CaptureDate? { files.lazy.compactMap(\.captureDate).first }
    public var camera: String? { files.lazy.compactMap(\.camera).first }
    /// False for a sidecar on its own.
    var hasPicture: Bool { files.contains { $0.kind != .sidecar } }
}

/// Something in the source folder that the scan left out.
public struct SkippedItem: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        case symlink, hidden, unsupported, notAFile, unreadable, badName
        /// Files set aside by an earlier run.
        case review
    }

    public let path: String
    public let reason: Reason
}

public enum ScanError: Error, Equatable, CustomStringConvertible {
    case notAFolder(path: String)

    public var description: String {
        switch self {
        case .notAFolder(let path):
            "\(path.debugDescription) is not a folder that can be read. Symlinks are not followed."
        }
    }
}

/// Which metadata date to take as the capture date.
public enum DateTag: String, Sendable {
    case original = "DateTimeOriginal"
    /// For film scans. When the file was made, which for a scan is when it was scanned.
    case created = "CreateDate"
}

/// What is in a source folder. Scanning only reads.
public struct Scan: Equatable, Sendable {
    public let groups: [FileGroup]
    public let skipped: [SkippedItem]

    public var groupsWithoutDate: [FileGroup] { groups.filter { $0.captureDate == nil } }

    public static func folder(
        _ folder: URL, using tool: ExifTool, date: DateTag = .original
    ) throws -> Scan {
        var (files, skipped) = try walk(folder.path(percentEncoded: false))
        try Metadata.read(into: &files, date: date, using: tool)
        return Scan(groups: group(files), skipped: skipped)
    }

    /// Lists the files below `root` without following symlinks.
    static func walk(_ root: String) throws(ScanError) -> ([ScannedFile], [SkippedItem]) {
        // A trailing slash would make the system follow a symlink.
        var root = root
        while root.count > 1 && root.hasSuffix("/") { root.removeLast() }
        guard root.hasPrefix("/"), let top = names(in: root) else {
            throw .notAFolder(path: root)
        }

        var files: [ScannedFile] = []
        var skipped: [SkippedItem] = []
        var pending = [(root, top)]
        while let (folder, names) = pending.popLast() {
            for name in names {
                let shown = String(decoding: name, as: UTF8.self)
                let path = folder == "/" ? "/" + shown : folder + "/" + shown
                func skip(_ reason: SkippedItem.Reason) {
                    skipped.append(SkippedItem(path: path, reason: reason))
                }

                // A name that is not UTF-8 cannot be passed on unchanged.
                guard String(validating: name, as: UTF8.self) != nil else {
                    skip(.badName)
                    continue
                }
                var status = stat()
                guard lstat(path, &status) == 0 else {
                    skip(.unreadable)
                    continue
                }
                let type = status.st_mode & S_IFMT
                if type == S_IFLNK {
                    skip(.symlink)
                } else if shown.hasPrefix(".") {
                    skip(.hidden)
                } else if type == S_IFDIR && shown.lowercased() == Review.folderName.lowercased() {
                    skip(.review)
                } else if type == S_IFDIR {
                    if let inside = self.names(in: path) {
                        pending.append((path, inside))
                    } else {
                        skip(.unreadable)
                    }
                } else if type != S_IFREG {
                    skip(.notAFile)
                } else if let kind = ScannedFile.Kind(
                    fileExtension: (shown as NSString).pathExtension)
                {
                    files.append(ScannedFile(path: path, kind: kind, stamp: FileStamp(status)))
                } else {
                    skip(.unsupported)
                }
            }
        }
        return (files, skipped.sorted { $0.path < $1.path })
    }

    /// The names in a folder, as the bytes on disk. Nil if it cannot be read or is a symlink.
    private static func names(in folder: String) -> [[UInt8]]? {
        let descriptor = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard descriptor >= 0 else { return nil }
        guard let stream = fdopendir(descriptor) else {
            close(descriptor)
            return nil
        }
        defer { closedir(stream) }

        var names: [[UInt8]] = []
        while true {
            errno = 0
            guard let entry = readdir(stream) else { return errno == 0 ? names : nil }
            let name = withUnsafeBytes(of: entry.pointee.d_name) {
                Array($0.prefix(Int(entry.pointee.d_namlen)))
            }
            if name != Array(".".utf8) && name != Array("..".utf8) { names.append(name) }
        }
    }

    /// Groups by folder and base name, ignoring case. `IMG.CR3.xmp` belongs with `IMG.CR3`.
    static func group(_ files: [ScannedFile]) -> [FileGroup] {
        let pictures = Set(files.filter { $0.kind != .sidecar }.map { $0.path.lowercased() })
        let groups = Dictionary(grouping: files) { file in
            var base = (file.path as NSString).deletingPathExtension.lowercased()
            if file.kind == .sidecar && pictures.contains(base) {
                base = (base as NSString).deletingPathExtension
            }
            return base
        }
        return groups.sorted { $0.key < $1.key }.map { _, files in
            FileGroup(
                files: files.sorted { ($0.kind.rawValue, $0.path) < ($1.kind.rawValue, $1.path) })
        }
    }
}
