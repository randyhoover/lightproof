// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

@main
struct LightproofApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Lightproof", id: "main") {
            ContentView(model: delegate.model)
        }
        .commands {
            AboutCommand()
            ImportCommands(model: delegate.model)
        }

        Window("About Lightproof", id: AboutView.windowID) {
            AboutView()
        }
        .windowResizability(.contentSize)
        .commandsRemoved()
    }
}

/// Ends a run tidily before the app quits.
@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = ImportModel()

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.isRunning else { return .terminateNow }
        model.stop { sender.terminate(nil) }
        return .terminateCancel
    }

    /// Closing the window by mistake must not end a run.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !model.isRunning
    }
}

/// Replaces the standard About item with one that opens our window.
private struct AboutCommand: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Lightproof") { openWindow(id: AboutView.windowID) }
        }
    }
}

/// Every action from the menu bar, so that all of them can be reached from the keyboard.
private struct ImportCommands: Commands {
    let model: ImportModel

    var body: some Commands {
        CommandMenu("Import") {
            Button("Preview") { Task { await model.preview() } }
                .keyboardShortcut("r")
                .disabled(!model.canPreview)
            Button("Apply") { Task { await model.apply() } }
                .keyboardShortcut(.return)
                .disabled(!model.canApply)
            Button("Stop") { model.stop() }
                .keyboardShortcut(".")
                .disabled(!model.isRunning)
            Divider()
            Button("Undo Last Run…") { Task { await model.previewUndo() } }
                .keyboardShortcut("z", modifiers: [.command, .option])
                .disabled(!model.canPreviewUndo)
            Button("Undo This Run") { Task { await model.undo() } }
                .disabled(!model.canUndo)
        }
    }
}
