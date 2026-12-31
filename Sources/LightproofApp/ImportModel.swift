// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import LightproofCore
import Observation
import os

/// The choices for an import, and the preview, run and undo that follow from them.
@MainActor @Observable
final class ImportModel {
    /// How far a run has come.
    struct Progress: Equatable, Sendable {
        let title: String
        var done = 0
        let total: Int
        /// Files that failed so far, with why.
        var failures: [String] = []
        var isStopping = false
    }

    enum State: Equatable {
        case empty
        case reading
        case ready(Listing)
        case undoReady(Listing)
        case running(Progress)
        case finished(Listing)
        case failed(String)
    }

    typealias MakePlan =
        @Sendable (_ source: String, _ destination: String, _ layout: Layout, _ moveSources: Bool)
        throws -> ImportPlan

    // A preview belongs to the choices it was made from, so any change discards it.
    var source: URL? { didSet { discard() } }
    var destination: URL? { didSet { discard() } }
    var event = "" { didSet { if event != oldValue { discard() } } }
    var moveSources = false { didSet { if moveSources != oldValue { discard() } } }
    /// Where undo puts the files a run created.
    var undoTarget = UndoTarget.reviewFolder {
        didSet {
            if case .undoReady = state, let undoPlan {
                state = .undoReady(Listing(undoPlan, target: undoTarget))
            }
        }
    }
    private(set) var state = State.empty

    private let makePlan: MakePlan
    private let logs: LogStore
    /// The plans behind what is shown, and so the only ones that can be carried out.
    private var plan: ImportPlan?
    private var undoPlan: UndoPlan?
    /// Counts the changes, to tell whether a finished preview is still wanted.
    private var generation = 0
    private let stopRequested = OSAllocatedUnfairLock(initialState: false)
    private var whenIdle: (() -> Void)?

    init(makePlan: @escaping MakePlan = ImportModel.withExifTool, logs: LogStore = .standard) {
        self.makePlan = makePlan
        self.logs = logs
    }

    /// True while files are being changed.
    var isRunning: Bool {
        if case .running = state { true } else { false }
    }

    private var isBusy: Bool { isRunning || state == .reading }

    var canPreview: Bool {
        source != nil && destination != nil && !trimmedEvent.isEmpty && !isBusy
    }

    var canApply: Bool {
        if case .ready = state { plan?.hasWork == true } else { false }
    }

    var canUndo: Bool {
        if case .undoReady = state { undoPlan?.hasWork == true } else { false }
    }

    var canPreviewUndo: Bool { !isBusy }

    /// A space typed by accident would otherwise end up in the folder name.
    private var trimmedEvent: String {
        event.trimmingCharacters(in: .whitespaces)
    }

    func preview() async {
        guard canPreview, let source, let destination else { return }
        let (makePlan, event, moveSources) = (makePlan, trimmedEvent, moveSources)
        let from = source.path(percentEncoded: false)
        let to = destination.path(percentEncoded: false)

        await read {
            let plan = try makePlan(from, to, Layout(event: event), moveSources)
            return (plan, Listing(plan))
        } show: { plan, listing in
            self.plan = plan
            self.state = .ready(listing)
        }
    }

    /// Looks up the latest run that can be undone, and shows what undoing it would do.
    func previewUndo() async {
        guard canPreviewUndo else { return }
        let logs = logs
        await read {
            try UndoPlan.make(logs: logs)
        } show: { plan in
            guard let plan else {
                self.state = .failed("There is nothing to undo.")
                return
            }
            self.undoPlan = plan
            self.state = .undoReady(Listing(plan, target: self.undoTarget))
        }
    }

    /// Carries out the previewed import.
    func apply() async {
        guard canApply, let plan else { return }
        let logs = logs
        // Each of these ends in one event, so they measure how far the run is.
        let total =
            plan.copies.count + plan.sidecars.count + plan.duplicates.count + plan.partials.count
            + plan.moves.count
        let sidecars = Set(plan.sidecars.map(\.destination))
        let partials = Set(plan.partials.map(\.source))

        await perform(Progress(title: "Copying and verifying", total: total)) { stop, report in
            let result = try plan.apply(logs: logs, shouldStop: stop, onEvent: report)
            return Listing(result, of: plan)
        } track: { (event: ApplyEvent, progress) in
            switch event {
            case .copied, .confirmed, .movedSource: progress.done += 1
            case .wroteMetadata(let path, _):
                if sidecars.contains(path) { progress.done += 1 }
            case .movedPartial(let from, _):
                if partials.contains(from) { progress.done += 1 }
            case .failed(let path, let problem):
                progress.done += 1
                progress.failures.append(Wording.visible("\(path): \(problem)"))
            case .createdFolder: break
            }
        }
    }

    /// Carries out the previewed undo.
    func undo() async {
        guard canUndo, let undoPlan else { return }
        let (logs, target) = (logs, undoTarget)
        let total = undoPlan.returns.count + undoPlan.removals.count

        await perform(Progress(title: "Undoing", total: total)) { stop, report in
            let result = try undoPlan.apply(
                to: target, logs: logs, shouldStop: stop, onEvent: report)
            return Listing(result, of: undoPlan)
        } track: { (event: UndoEvent, progress) in
            progress.done += 1
            if case .failed(let path, let problem) = event {
                progress.failures.append(Wording.visible("\(path): \(problem)"))
            }
        }
    }

    /// Asks a run to end after the step it is on. An unfinished copy is set aside.
    func stop() {
        guard case .running(var progress) = state else { return }
        stopRequested.withLock { $0 = true }
        progress.isStopping = true
        state = .running(progress)
    }

    /// Stops a run and calls `action` once it has ended.
    func stop(then action: @escaping () -> Void) {
        whenIdle = action
        stop()
    }

    func cancelUndo() {
        if case .undoReady = state { discard() }
    }

    private func discard() {
        // A run is not to be lost sight of.
        guard !isRunning else { return }
        generation += 1
        plan = nil
        undoPlan = nil
        state = .empty
    }

    /// Does work that only reads, and drops the outcome if a choice changed meanwhile. Reading a
    /// whole card takes a while, so not on the main thread.
    private func read<Value: Sendable>(
        _ work: @escaping @Sendable () throws -> Value, show: (Value) -> Void
    ) async {
        discard()
        state = .reading
        let wanted = generation
        let result = await Task.detached { Result { try work() } }.value

        guard generation == wanted else { return }
        switch result {
        case .success(let value): show(value)
        case .failure(let error): state = .failed(Wording.visible("\(error)"))
        }
    }

    /// Runs work that changes files, showing each event it reports as it goes.
    private func perform<Event: Sendable>(
        _ start: Progress,
        _ work:
            @escaping @Sendable (_ stop: () -> Bool, _ report: (Event) -> Void) throws -> Listing,
        track: (Event, inout Progress) -> Void
    ) async {
        // A plan is carried out once.
        discard()
        state = .running(start)
        stopRequested.withLock { $0 = false }
        // Keeps the Mac awake, and stops it ending the app without asking.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiated, reason: "Changing photo files")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        let (events, continuation) = AsyncStream.makeStream(of: Event.self)
        let stopRequested = stopRequested
        let task = Task.detached {
            defer { continuation.finish() }
            return try work({ stopRequested.withLock { $0 } }, { continuation.yield($0) })
        }
        for await event in events {
            guard case .running(var progress) = state else { continue }
            track(event, &progress)
            progress.done = min(progress.done, progress.total)
            state = .running(progress)
        }

        switch await task.result {
        case .success(let listing): state = .finished(listing)
        case .failure(let error): state = .failed(Wording.visible("\(error)"))
        }
        whenIdle?()
        whenIdle = nil
    }

    /// Planning only reads.
    private static let withExifTool: MakePlan = { source, destination, layout, moveSources in
        try ImportPlan.make(
            source: source, destination: destination, layout: layout, moveSources: moveSources,
            using: ExifTool.locate())
    }
}
