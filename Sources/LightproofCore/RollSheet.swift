// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation

public enum RollSheetError: Error, Equatable, CustomStringConvertible {
    case unreadable(path: String)
    case unknownFormat(path: String)
    case invalid(reason: String)

    public var description: String {
        switch self {
        case .unreadable(let path):
            "The roll sheet \(path.debugDescription) is not a file that can be read."
        case .unknownFormat(let path):
            "The roll sheet \(path.debugDescription) must end in .json or .csv."
        case .invalid(let reason): "The roll sheet is not valid: \(reason)."
        }
    }
}

/// What is known about one roll of film. It comes from a JSON or CSV file that the user wrote.
public struct RollSheet: Equatable, Sendable {
    public let cameraMake: String?
    public let cameraModel: String
    public let lens: String?
    public let stock: String
    public let iso: Int
    public let lab: String?
    /// Noon on the shoot date. Frames are stepped on from it, one second each.
    public let shootDate: CaptureDate

    /// The model, with the maker in front unless the model already names it.
    public var camera: String {
        Metadata.camera(make: cameraMake, model: cameraModel) ?? cameraModel
    }

    private static let keys = [
        "camera_make", "camera_model", "lens", "stock", "iso", "lab", "shoot_date",
    ]
    /// The longest a text value may be, in bytes.
    private static let longestValue = 120
    /// Far more than a roll sheet needs.
    private static let largestFile = 64 * 1024

    public static func read(_ path: String) throws(RollSheetError) -> RollSheet {
        let format = (path as NSString).pathExtension.lowercased()
        guard format == "json" || format == "csv" else { throw .unknownFormat(path: path) }

        // Not blocking, so that a pipe is refused instead of waited for.
        let descriptor = open(path, O_RDONLY | O_NONBLOCK)
        guard descriptor >= 0 else { throw .unreadable(path: path) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
            let data = try? file.read(upToCount: largestFile + 1)
        else { throw .unreadable(path: path) }
        guard data.count <= largestFile else { throw .invalid(reason: "the file is too large") }

        return try format == "json" ? parse(json: data) : parse(csv: data)
    }

    static func parse(json data: Data) throws(RollSheetError) -> RollSheet {
        /// A string or a whole number, so that `true` or `400.5` is refused.
        enum Value: Decodable {
            case text(String)
            case number(Int)

            init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let number = try? container.decode(Int.self) {
                    self = .number(number)
                } else {
                    self = .text(try container.decode(String.self))
                }
            }
        }

        guard let values = try? JSONDecoder().decode([String: Value].self, from: data) else {
            throw .invalid(reason: "it is not a JSON object of text values and a whole number ISO")
        }
        var fields: [String: String] = [:]
        for (key, value) in values {
            switch value {
            case .text(let text) where key != "iso": fields[key] = text
            case .number(let number) where key == "iso": fields[key] = String(number)
            default:
                throw .invalid(reason: "\(key.debugDescription) has the wrong type of value")
            }
        }
        return try RollSheet(fields: fields)
    }

    /// One header row naming the columns, and one row for the roll.
    static func parse(csv data: Data) throws(RollSheetError) -> RollSheet {
        guard var text = String(data: data, encoding: .utf8) else {
            throw .invalid(reason: "it is not UTF-8 text")
        }
        if text.hasPrefix("\u{FEFF}") { text.unicodeScalars.removeFirst() }

        let rows = try rows(csv: text).filter { row in row.contains { !$0.isEmpty } }
        guard rows.count == 2 else {
            throw .invalid(reason: "it needs one header row and one row for one roll")
        }
        let (header, values) = (rows[0], rows[1])
        guard header.count == values.count else {
            throw .invalid(reason: "the two rows do not have the same number of columns")
        }

        var fields: [String: String] = [:]
        for (name, value) in zip(header, values) {
            let key = name.trimmingCharacters(in: .whitespaces)
            // Spreadsheets can add empty columns.
            if key.isEmpty && value.isEmpty { continue }
            guard fields.updateValue(value, forKey: key) == nil else {
                throw .invalid(reason: "the column \(key.debugDescription) is there twice")
            }
        }
        return try RollSheet(fields: fields)
    }

    private static func rows(csv text: String) throws(RollSheetError) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = String.UnicodeScalarView()
        var isQuoted = false
        var wasQuoted = false
        var rest = Substring(text).unicodeScalars[...]

        func endField() {
            row.append(String(field))
            field = .init()
            wasQuoted = false
        }
        while let scalar = rest.popFirst() {
            if isQuoted {
                if scalar != "\"" {
                    field.append(scalar)
                } else if rest.first == "\"" {
                    field.append(rest.removeFirst())
                } else {
                    isQuoted = false
                }
            } else if scalar == "," {
                endField()
            } else if scalar == "\n" || scalar == "\r" {
                if scalar == "\r" && rest.first == "\n" { rest.removeFirst() }
                endField()
                rows.append(row)
                row = []
            } else if wasQuoted || (scalar == "\"" && !field.isEmpty) {
                throw .invalid(reason: "a quotation mark is out of place")
            } else if scalar == "\"" {
                isQuoted = true
                wasQuoted = true
            } else {
                field.append(scalar)
            }
        }
        if isQuoted { throw .invalid(reason: "a quotation mark is not closed") }
        endField()
        rows.append(row)
        return rows
    }

    private init(fields: [String: String]) throws(RollSheetError) {
        if let unknown = fields.keys.sorted().first(where: { !Self.keys.contains($0) }) {
            throw .invalid(reason: "\(unknown.debugDescription) is not a known field")
        }

        func optional(_ key: String) throws(RollSheetError) -> String? {
            guard let text = fields[key]?.trimmingCharacters(in: .whitespaces), !text.isEmpty
            else { return nil }
            if text.utf8.count > Self.longestValue { throw .invalid(reason: "\(key) is too long") }
            if text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
                throw .invalid(reason: "\(key) contains a control character")
            }
            return text
        }
        func required(_ key: String) throws(RollSheetError) -> String {
            guard let text = try optional(key) else { throw .invalid(reason: "\(key) is missing") }
            return text
        }
        /// These can become part of a folder name.
        func checkName(_ text: String, _ key: String) throws(RollSheetError) {
            if text.hasPrefix(".") { throw .invalid(reason: "\(key) starts with a dot") }
            if text.contains("/") || text.contains(":") {
                throw .invalid(reason: "\(key) contains a slash or a colon")
            }
        }

        cameraMake = try optional("camera_make")
        cameraModel = try required("camera_model")
        lens = try optional("lens")
        stock = try required("stock")
        lab = try optional("lab")
        if let cameraMake { try checkName(cameraMake, "camera_make") }
        try checkName(cameraModel, "camera_model")
        try checkName(stock, "stock")

        guard let iso = Int(try required("iso")), (1...1_000_000).contains(iso) else {
            throw .invalid(reason: "iso must be a whole number from 1 to 1000000")
        }
        self.iso = iso

        let day = try required("shoot_date")
        guard let match = day.wholeMatch(of: /([0-9]{4})-([0-9]{2})-([0-9]{2})/),
            let date = CaptureDate(exif: "\(match.1):\(match.2):\(match.3) 12:00:00")
        else { throw .invalid(reason: "shoot_date must be a real date written as YYYY-MM-DD") }
        shootDate = date
    }
}
