// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation

/// Runs a program directly, never through a shell.
///
/// Foundation's `Process` is not used because it decomposes Unicode in arguments, which would change
/// file names and tag values.
enum Subprocess {
    struct Output: Sendable {
        /// The exit status, or 128 plus the signal number.
        let status: Int32
        let standardOutput: Data
        let standardError: Data
    }

    /// Runs `executable` with an empty environment and no input.
    static func run(_ executable: String, arguments: [String]) throws(ExifToolError) -> Output {
        // A NUL byte would silently cut an argument short.
        guard !arguments.contains(where: { $0.utf8.contains(0) }) else { throw .invalidArgument }

        var out: [Int32] = [-1, -1]
        var err: [Int32] = [-1, -1]
        defer { for descriptor in out + err where descriptor >= 0 { close(descriptor) } }
        guard pipe(&out) == 0, pipe(&err) == 0 else { throw .failedToStart(code: errno) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, out[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, err[1], STDERR_FILENO)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // The child inherits no other open files.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        defer { for pointer in argv { free(pointer) } }
        let environment: [UnsafeMutablePointer<CChar>?] = [nil]

        var child = pid_t()
        let result = posix_spawn(&child, executable, &actions, &attributes, argv, environment)
        guard result == 0 else { throw .failedToStart(code: result) }

        // Close our copies of the write ends, so reading ends when the child exits.
        close(out[1])
        close(err[1])
        out[1] = -1
        err[1] = -1

        let data = drain([out[0], err[0]])

        var status: Int32 = 0
        while waitpid(child, &status, 0) == -1 {
            guard errno == EINTR else { throw .failedToStart(code: errno) }
        }
        let signal = status & 0x7f
        return Output(
            status: signal == 0 ? (status >> 8) & 0xff : 128 + signal,
            standardOutput: data[0],
            standardError: data[1])
    }

    /// Reads all descriptors together, so a full pipe cannot stall the child.
    private static func drain(_ descriptors: [Int32]) -> [Data] {
        var data = descriptors.map { _ in Data() }
        var polled = descriptors.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
        var buffer = [UInt8](repeating: 0, count: 65536)
        var open = polled.count

        while open > 0 {
            if poll(&polled, nfds_t(polled.count), -1) < 0 {
                if errno == EINTR { continue }
                break
            }
            for index in polled.indices where polled[index].revents != 0 {
                let count = read(polled[index].fd, &buffer, buffer.count)
                if count > 0 {
                    data[index].append(contentsOf: buffer[0..<count])
                } else if count == 0 || errno != EINTR {
                    polled[index].fd = -1  // poll ignores negative descriptors
                    open -= 1
                }
            }
        }
        return data
    }
}
