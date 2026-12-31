// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import LightproofCore
import SwiftUI

struct ContentView: View {
    @Bindable var model: ImportModel

    var body: some View {
        VStack(spacing: 0) {
            Form {
                FolderRow(title: "Source", folder: $model.source)
                FolderRow(title: "Destination", folder: $model.destination)
                TextField("Event name", text: $model.event)
                    .onSubmit { Task { await model.preview() } }
                Toggle("Move sources to a review folder after verifying", isOn: $model.moveSources)
                HStack {
                    Button("Undo Last Run…") { Task { await model.previewUndo() } }
                        .disabled(!model.canPreviewUndo)
                    Spacer()
                    Button("Preview") { Task { await model.preview() } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.canPreview)
                    Button("Apply") { Task { await model.apply() } }
                        .disabled(!model.canApply)
                }
            }
            .padding()
            // The choices cannot change under a run.
            .disabled(model.isRunning)

            Divider()

            result.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 640, minHeight: 480)
        .onChange(of: model.state) { _, state in announce(state) }
    }

    @ViewBuilder private var result: some View {
        switch model.state {
        case .empty:
            ContentUnavailableView(
                "No preview", systemImage: "photo.on.rectangle",
                description: Text(
                    "Choose both folders and name the event. A preview writes nothing."))
        case .reading:
            ProgressView("Reading…")
        case .failed(let message):
            ContentUnavailableView(
                "Nothing to show", systemImage: "exclamationmark.triangle",
                description: Text(verbatim: message))
        case .ready(let listing), .finished(let listing):
            ListingView(listing: listing)
        case .undoReady(let listing):
            VStack(spacing: 0) {
                undoChoices
                ListingView(listing: listing)
            }
        case .running(let progress):
            ProgressPane(progress: progress, stop: model.stop)
        }
    }

    private var undoChoices: some View {
        HStack {
            Picker("Put removed files in", selection: $model.undoTarget) {
                Text("Review folder").tag(UndoTarget.reviewFolder)
                Text("Trash").tag(UndoTarget.trash)
            }
            .pickerStyle(.radioGroup)
            .horizontalRadioGroupLayout()
            Spacer()
            Button("Cancel", role: .cancel) { model.cancelUndo() }
                .keyboardShortcut(.cancelAction)
            Button("Undo This Run") { Task { await model.undo() } }
                .disabled(!model.canUndo)
        }
        .padding([.horizontal, .top])
    }

    /// Says what appeared, for those who do not see it appear.
    private func announce(_ state: ImportModel.State) {
        let message: String? =
            switch state {
            case .ready(let listing), .undoReady(let listing), .finished(let listing):
                listing.summary
            case .failed(let message): message
            case .empty, .reading, .running: nil
            }
        if let message { AccessibilityNotification.Announcement(message).post() }
    }
}

private struct FolderRow: View {
    let title: String
    @Binding var folder: URL?

    var body: some View {
        LabeledContent(title) {
            HStack {
                Text(verbatim: path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(folder == nil ? .secondary : .primary)
                    .help(Text(verbatim: path))
                Spacer()
                Button("Choose…", action: choose)
                    .accessibilityLabel("Choose \(title.lowercased()) folder")
            }
        }
    }

    private var path: String {
        folder.map { Wording.visible($0.path(percentEncoded: false)) } ?? "None chosen"
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.title = "Choose \(title.lowercased()) folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        // Nothing is written during a preview, not even a new folder.
        panel.canCreateDirectories = false
        if panel.runModal() == .OK { folder = panel.url }
    }
}

private struct ProgressPane: View {
    let progress: ImportModel.Progress
    let stop: () -> Void

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))) {
                    Text(progress.isStopping ? "Stopping…" : progress.title)
                } currentValueLabel: {
                    Text("\(progress.done) of \(progress.total)")
                }
                Button("Stop", action: stop)
                    .disabled(progress.isStopping)
            }
            .padding()
            List {
                if !progress.failures.isEmpty {
                    Section("Failed (\(progress.failures.count))") {
                        ForEach(Array(progress.failures.enumerated()), id: \.offset) { _, text in
                            Text(verbatim: text).textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }
}

private struct ListingView: View {
    let listing: Listing

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(listing.summary)
                .font(.headline)
                .textSelection(.enabled)
                .padding()
            List {
                ForEach(listing.sections) { section in
                    Section("\(section.title) (\(section.rows.count))") {
                        ForEach(section.rows) { row in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: row.text)
                                if let detail = row.detail {
                                    Text(verbatim: detail).foregroundStyle(.secondary)
                                }
                                if let warning = row.warning {
                                    Label {
                                        Text(verbatim: warning)
                                    } icon: {
                                        Image(systemName: "exclamationmark.triangle")
                                            .accessibilityLabel("Warning")
                                    }
                                }
                            }
                            .textSelection(.enabled)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }
}
