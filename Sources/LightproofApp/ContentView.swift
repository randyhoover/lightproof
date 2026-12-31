// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import LightproofCore
import SwiftUI

struct ContentView: View {
    @Bindable var model: PreviewModel

    var body: some View {
        VStack(spacing: 0) {
            Form {
                FolderRow(title: "Source", folder: $model.source)
                FolderRow(title: "Destination", folder: $model.destination)
                TextField("Event name", text: $model.event)
                    .onSubmit(preview)
                HStack {
                    Spacer()
                    Button("Preview", action: preview)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.canPreview)
                }
            }
            .padding()

            Divider()

            result.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 640, minHeight: 480)
    }

    @ViewBuilder private var result: some View {
        switch model.state {
        case .empty:
            ContentUnavailableView(
                "No preview", systemImage: "photo.on.rectangle",
                description: Text(
                    "Choose both folders and name the event. A preview writes nothing."))
        case .working:
            ProgressView("Reading the source…")
        case .failed(let message):
            ContentUnavailableView(
                "No preview", systemImage: "exclamationmark.triangle",
                description: Text(verbatim: message))
        case .ready(let preview):
            PreviewList(preview: preview)
        }
    }

    private func preview() {
        Task { await model.preview() }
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

private struct PreviewList: View {
    let preview: Preview

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(preview.summary)
                .font(.headline)
                .padding()
            List {
                ForEach(preview.sections) { section in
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
