// SPDX-License-Identifier: GPL-3.0-or-later

import LightproofCore
import SwiftUI

struct AboutView: View {
    static let windowID = "about"

    /// Required by NOTICE.md, word for word.
    static let attribution =
        "Based on Lightproof by Randy Hoover (https://github.com/randyhoover/lightproof)"

    var body: some View {
        VStack(spacing: 12) {
            Text("Lightproof").font(.title)
            Text("Version \(Lightproof.version)")
            // Text and not a link: the app does not open anything on the network.
            Text(verbatim: Self.attribution)
            Text("Copyright © 2026 Randy Hoover")
            Text(
                """
                Free software under the GNU General Public License, version 3 or later, with an \
                additional attribution term. You may share and change it under those terms. It \
                comes with no warranty. The license is inside the app, in Contents/Resources.
                """
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .padding(24)
        .frame(width: 380)
    }
}
