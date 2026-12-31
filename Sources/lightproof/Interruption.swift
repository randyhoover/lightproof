// SPDX-License-Identifier: GPL-3.0-or-later

import Dispatch
import Foundation
import os

/// Turns Ctrl-C and the like into a request to stop, so that a run can end tidily.
final class Interruption: Sendable {
    private let requested = OSAllocatedUnfairLock(initialState: false)
    private let sources: [any DispatchSourceSignal]

    init() {
        // Output piped to a program that quits must not end the run halfway.
        signal(SIGPIPE, SIG_IGN)
        let requested = requested
        sources = [SIGINT, SIGTERM, SIGHUP].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { requested.withLock { $0 = true } }
            source.resume()
            return source
        }
    }

    var isRequested: Bool { requested.withLock { $0 } }
}
