// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin

/// The few ways Lightproof changes a disk. None of them overwrites.
enum FileOperations {
    /// Renames a file, unless something already has the new name. Returns the error number.
    static func rename(_ from: String, to: String) -> Int32? {
        if renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 { return nil }
        let code = errno
        // exFAT and FAT, common on cards and external drives, cannot do this in one step.
        return code == ENOTSUP ? renameByReserving(from, to: to) : code
    }

    /// Takes the name with an empty file, which fails if it is in use, then renames onto that.
    static func renameByReserving(_ from: String, to: String) -> Int32? {
        let descriptor = open(to, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
        guard descriptor >= 0 else { return errno }
        close(descriptor)

        var status = stat()
        guard lstat(to, &status) == 0, status.st_mode & S_IFMT == S_IFREG, status.st_size == 0
        else { return EEXIST }
        if Darwin.rename(from, to) == 0 { return nil }
        let code = errno
        unlink(to)  // The empty file made above.
        return code
    }

    /// Creates the folders between `root` and `path`. Each must end up a plain folder, not a
    /// symlink. Returns the error number.
    static func makeFolders(
        _ path: String, below root: String, created: (String) -> Void
    ) -> Int32? {
        let prefix = root == "/" ? root : root + "/"
        var current = root
        var status = stat()
        guard lstat(current, &status) == 0 else { return errno }
        guard status.st_mode & S_IFMT == S_IFDIR else { return ENOTDIR }
        guard path != root else { return nil }
        guard path.hasPrefix(prefix) else { return EINVAL }

        for name in path.dropFirst(prefix.count).split(separator: "/") {
            current += (current == "/" ? "" : "/") + name
            if mkdir(current, 0o755) == 0 {
                created(current)
            } else if errno != EEXIST {
                return errno
            } else if lstat(current, &status) != 0 || status.st_mode & S_IFMT != S_IFDIR {
                return ENOTDIR
            }
        }
        return nil
    }

    /// Asks the drive to store what was written, as far as it can.
    static func flush(_ descriptor: Int32) -> Bool {
        fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0
    }

    static func flush(folder: String) {
        let descriptor = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard descriptor >= 0 else { return }
        _ = flush(descriptor)
        close(descriptor)
    }
}
