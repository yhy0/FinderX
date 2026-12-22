import Foundation

/// Centralized, cached display formatters to avoid repeated allocations on UI hot paths
/// and keep byte/date/number formatting consistent across all views.
@MainActor
enum DisplayFormatters {
    static let fileByteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    static let decimalNumberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()

    static let shortRelativeDateFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    static let shortDateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    private static let dateTimeSecondsFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private static let dateTimeMinutesFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    private static let monthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd"
        return f
    }()

    private static let hourMinuteFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    static func fileSize(_ bytes: Int64) -> String {
        fileByteFormatter.string(fromByteCount: bytes)
    }

    static func decimal(_ value: Int) -> String {
        decimalNumberFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func shortRelative(_ date: Date, relativeTo reference: Date = Date()) -> String {
        shortRelativeDateFormatter.localizedString(for: date, relativeTo: reference)
    }

    static func dateTimeSeconds(_ date: Date) -> String {
        dateTimeSecondsFormatter.string(from: date)
    }

    static func dateTimeMinutes(_ date: Date) -> String {
        dateTimeMinutesFormatter.string(from: date)
    }

    static func monthDay(_ date: Date) -> String {
        monthDayFormatter.string(from: date)
    }

    static func hourMinute(_ date: Date) -> String {
        hourMinuteFormatter.string(from: date)
    }

    static func shortDateTime(_ date: Date) -> String {
        shortDateTimeFormatter.string(from: date)
    }
}
