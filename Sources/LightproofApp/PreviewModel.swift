// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import LightproofCore
import Observation

/// The choices for an import, and the preview of what it would do.
@MainActor @Observable
final class PreviewModel {
    enum State: Equatable {
        case empty, working
        case ready(Preview)
        case failed(String)
    }

    typealias MakePlan =
        @Sendable (_ source: String, _ destination: String, _ layout: Layout) throws -> ImportPlan

    // A preview belongs to the choices it was made from, so any change discards it.
    var source: URL? { didSet { discard() } }
    var destination: URL? { didSet { discard() } }
    var event = "" { didSet { if event != oldValue { discard() } } }
    private(set) var state = State.empty

    private let makePlan: MakePlan
    /// Counts the changes, to tell whether a finished preview is still wanted.
    private var generation = 0

    init(makePlan: @escaping MakePlan = PreviewModel.withExifTool) {
        self.makePlan = makePlan
    }

    var canPreview: Bool {
        source != nil && destination != nil && !trimmedEvent.isEmpty && state != .working
    }

    /// A space typed by accident would otherwise end up in the folder name.
    private var trimmedEvent: String {
        event.trimmingCharacters(in: .whitespaces)
    }

    func preview() async {
        guard canPreview, let source, let destination else { return }
        discard()
        state = .working
        let wanted = generation
        let (makePlan, event) = (makePlan, trimmedEvent)
        let from = source.path(percentEncoded: false)
        let to = destination.path(percentEncoded: false)

        // Reading a whole card takes a while, so not on the main thread.
        let result = await Task.detached { () -> State in
            do {
                let plan = try makePlan(from, to, Layout(event: event))
                return .ready(Preview(plan))
            } catch {
                return .failed(Wording.visible("\(error)"))
            }
        }.value

        if generation == wanted { state = result }
    }

    private func discard() {
        generation += 1
        state = .empty
    }

    /// Planning only reads.
    private static let withExifTool: MakePlan = { source, destination, layout in
        try ImportPlan.make(
            source: source, destination: destination, layout: layout, using: ExifTool.locate())
    }
}
