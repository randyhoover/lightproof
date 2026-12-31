// SPDX-License-Identifier: GPL-3.0-or-later

/// When a picture was taken, on the camera's clock. There is no time zone, so the day never shifts.
public struct CaptureDate: Equatable, Sendable {
    public let year, month, day: Int
    public private(set) var hour, minute, second: Int

    /// Reads ExifTool's `YYYY:MM:DD HH:MM:SS`, ignoring any fraction or time zone after it.
    /// Returns nil for anything else, including the zeros or blanks of an unset camera clock.
    init?(exif text: String) {
        let pattern =
            /([0-9]{4}):([0-9]{2}):([0-9]{2}) ([0-9]{2}):([0-9]{2}):([0-9]{2})(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})?/
        guard let match = text.wholeMatch(of: pattern),
            let year = Int(match.1), let month = Int(match.2), let day = Int(match.3),
            let hour = Int(match.4), let minute = Int(match.5), let second = Int(match.6),
            year > 0, (1...12).contains(month), hour < 24, minute < 60, second < 60
        else { return nil }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1...days[month - 1]).contains(day) else { return nil }
        (self.year, self.month, self.day) = (year, month, day)
        (self.hour, self.minute, self.second) = (hour, minute, second)
    }

    /// Later on the same day. The caller keeps the result before midnight.
    func adding(seconds: Int) -> CaptureDate {
        var later = self
        let total = hour * 3600 + minute * 60 + second + seconds
        (later.hour, later.minute, later.second) = (total / 3600, total / 60 % 60, total % 60)
        return later
    }
}
