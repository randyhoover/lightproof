// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public enum LayoutError: Error, Equatable, CustomStringConvertible {
    case badTemplate(reason: String)
    case badEvent(reason: String)

    public var description: String {
        switch self {
        case .badTemplate(let reason): "The folder layout is not valid: \(reason)."
        case .badEvent(let reason): "The event name is not valid: \(reason)."
        }
    }
}

/// The folders to file pictures into, below the destination.
///
/// A template is folder names separated by `/`, with `{year}`, `{month}`, `{day}`, `{date}` and
/// `{event}` filled in. Neither it nor the event name can lead outside the destination.
public struct Layout: Equatable, Sendable {
    public static let defaultTemplate = "{year}/{date}_{event}"

    /// The longest file or folder name macOS accepts, in bytes.
    static let longestName = 255

    private let components: [String]
    private let event: String

    public init(template: String = defaultTemplate, event: String? = nil) throws(LayoutError) {
        components = template.split(separator: "/", omittingEmptySubsequences: false).map(
            String.init)

        for component in components {
            let literal = component.replacing(/\{(year|month|day|date|event)\}/, with: "")
            if component.isEmpty {
                throw .badTemplate(reason: "it has an empty folder name")
            }
            if component.hasPrefix(".") {
                throw .badTemplate(reason: "a folder name starts with a dot")
            }
            if literal.contains("{") || literal.contains("}") {
                throw .badTemplate(reason: "it has an unknown placeholder")
            }
            if let reason = Self.forbidden(in: literal) {
                throw .badTemplate(reason: reason)
            }
        }

        let usesEvent = components.contains { $0.contains("{event}") }
        if let event {
            if !usesEvent { throw .badEvent(reason: "the folder layout has no {event}") }
            if event.trimmingCharacters(in: .whitespaces).isEmpty {
                throw .badEvent(reason: "it is empty")
            }
            if event.hasPrefix(".") { throw .badEvent(reason: "it starts with a dot") }
            if event.contains("/") { throw .badEvent(reason: "it contains a slash") }
            if let reason = Self.forbidden(in: event) { throw .badEvent(reason: reason) }
        } else if usesEvent {
            throw .badEvent(reason: "the folder layout needs one")
        }
        self.event = event ?? ""

        // Every date fills in to the same length.
        if let date = CaptureDate(exif: "2000:01:01 00:00:00"),
            folders(for: date).contains(where: { $0.utf8.count > Self.longestName })
        {
            throw .badTemplate(reason: "a folder name would be too long")
        }
    }

    /// The folder names for a picture taken on `date`, outermost first.
    func folders(for date: CaptureDate) -> [String] {
        let year = String(format: "%04d", date.year)
        let month = String(format: "%02d", date.month)
        let day = String(format: "%02d", date.day)
        return components.map {
            // The event goes last, so braces in it are left as they are.
            $0.replacing("{year}", with: year)
                .replacing("{month}", with: month)
                .replacing("{day}", with: day)
                .replacing("{date}", with: "\(year)-\(month)-\(day)")
                .replacing("{event}", with: event)
        }
    }

    private static func forbidden(in text: String) -> String? {
        // Finder shows a colon as a slash.
        if text.contains(":") { return "it contains a colon" }
        if text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            return "it contains a control character"
        }
        return nil
    }
}
