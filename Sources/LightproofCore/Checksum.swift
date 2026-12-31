// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Darwin

enum Checksum {
    static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// The SHA-256 of a regular file. Nil if it cannot be read or is a symlink.
    static func sha256(of path: String) -> SHA256.Digest? {
        // Non-blocking, so that a pipe cannot make this wait.
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        // Read from the drive where possible, so that verifying a copy means something.
        _ = fcntl(descriptor, F_NOCACHE, 1)
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG else {
            return nil
        }

        var hash = SHA256()
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
            if count == 0 { return hash.finalize() }
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            buffer.withUnsafeBytes { hash.update(bufferPointer: .init(rebasing: $0[..<count])) }
        }
    }
}
