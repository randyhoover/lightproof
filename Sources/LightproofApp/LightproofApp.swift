// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

@main
struct LightproofApp: App {
    @State private var model = PreviewModel()

    var body: some Scene {
        Window("Lightproof", id: "main") {
            ContentView(model: model)
        }
        .commands { AboutCommand() }

        Window("About Lightproof", id: AboutView.windowID) {
            AboutView()
        }
        .windowResizability(.contentSize)
        .commandsRemoved()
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
