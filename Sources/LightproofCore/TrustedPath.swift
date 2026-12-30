// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation

/// Checks that nobody but the trusted owners can change what a path leads to.
///
/// Every directory and symlink on the way is checked, not only the file: whoever can write to a
/// parent directory can replace what is inside it.
struct TrustedPath {
    /// Accounts allowed to own anything on the path. Only root outside of tests.
    let owners: Set<uid_t>

    /// Returns the path with all symlinks resolved.
    func resolve(_ path: String) throws(ExifToolError) -> String {
        var pending = path.split(separator: "/").map(String.init)
        var resolved: [String] = []
        var links = 0
        try check("/", status: status(of: "/"))

        while !pending.isEmpty {
            let name = pending.removeFirst()
            if name == "." { continue }
            if name == ".." {
                _ = resolved.popLast()
                continue
            }
            let next = "/" + (resolved + [name]).joined(separator: "/")
            let status = try status(of: next)
            try check(next, status: status)

            if status.st_mode & S_IFMT == S_IFLNK {
                links += 1
                guard links <= 32,
                    let target = try? FileManager.default.destinationOfSymbolicLink(atPath: next)
                else { throw .untrusted(path: next, reason: "its symlink cannot be followed") }
                if target.hasPrefix("/") { resolved = [] }
                pending = target.split(separator: "/").map(String.init) + pending
            } else {
                resolved.append(name)
            }
        }
        return "/" + resolved.joined(separator: "/")
    }

    /// Checks a directory and everything below it.
    func checkTree(_ path: String) throws(ExifToolError) {
        var pending = [path]
        var seen: Set<String> = []
        while let next = pending.popLast() {
            let real = try resolve(next)
            guard seen.insert(real).inserted else { continue }
            guard try status(of: real).st_mode & S_IFMT == S_IFDIR else { continue }
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: real) else {
                throw .untrusted(path: real, reason: "it cannot be read")
            }
            pending += names.map { real + "/" + $0 }
        }
    }

    private func status(of path: String) throws(ExifToolError) -> stat {
        var result = stat()
        guard lstat(path, &result) == 0 else {
            throw .untrusted(path: path, reason: "it is missing or cannot be read")
        }
        return result
    }

    private func check(_ path: String, status: stat) throws(ExifToolError) {
        guard owners.contains(status.st_uid) else {
            throw .untrusted(path: path, reason: "it is not owned by root")
        }
        // A symlink's own permissions are ignored by macOS.
        if status.st_mode & S_IFMT == S_IFLNK { return }
        guard status.st_mode & (S_IWGRP | S_IWOTH) == 0 else {
            throw .untrusted(path: path, reason: "its group or other users can write to it")
        }
        guard !aclAllowsWriting(path) else {
            throw .untrusted(path: path, reason: "its access control list allows changes")
        }
    }

    /// True if any ACL entry grants a way to change the item, or if the ACL cannot be read.
    private func aclAllowsWriting(_ path: String) -> Bool {
        guard let acl = acl_get_link_np(path, ACL_TYPE_EXTENDED) else {
            return errno != ENOENT && errno != ENOTSUP
        }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }

        let writing = [
            ACL_WRITE_DATA, ACL_APPEND_DATA, ACL_DELETE, ACL_DELETE_CHILD, ACL_WRITE_ATTRIBUTES,
            ACL_WRITE_EXTATTRIBUTES, ACL_WRITE_SECURITY, ACL_CHANGE_OWNER,
        ]
        var entry: acl_entry_t?
        var id = ACL_FIRST_ENTRY.rawValue
        while acl_get_entry(acl, id, &entry) == 0 {
            id = ACL_NEXT_ENTRY.rawValue
            var tag = ACL_UNDEFINED_TAG
            var permissions: acl_permset_t?
            guard acl_get_tag_type(entry, &tag) == 0,
                acl_get_permset(entry, &permissions) == 0
            else { return true }
            if tag == ACL_EXTENDED_ALLOW,
                writing.contains(where: { acl_get_perm_np(permissions, $0) != 0 })
            {
                return true
            }
        }
        return false
    }
}
