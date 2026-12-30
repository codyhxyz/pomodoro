import Foundation

/// UserDefaults keys shared by AppKit code and SwiftUI `@AppStorage`.
enum PrefKey {
    static let currentTask = "currentTask"
    static let focusMinutes = "focusMinutes"
    static let breakMinutes = "breakMinutes"
    static let idleReminderEnabled = "idleReminderEnabled"
    static let idleReminderMinutes = "idleReminderMinutes"
    static let calendarSyncEnabled = "calendarSyncEnabled"
    static let calendarID = "calendarSyncCalendarID"
    static let hasCompletedSetup = "hasCompletedSetup"
    static let obsExportEnabled = "obsExportEnabled"
    static let obsFolderBookmark = "obsFolderBookmark"
}

enum Prefs {
    static let defaults = UserDefaults.standard

    static var focusMinutes: Int { positive(PrefKey.focusMinutes, fallback: 25) }
    static var breakMinutes: Int { positive(PrefKey.breakMinutes, fallback: 5) }
    static var idleReminderMinutes: Int { positive(PrefKey.idleReminderMinutes, fallback: 5) }

    /// On unless it has been turned off in Settings.
    static var idleReminderEnabled: Bool { defaults.object(forKey: PrefKey.idleReminderEnabled) as? Bool ?? true }

    /// How long a written reason keeps the idle reminder away: a full focus, and never less than skipping would.
    static var quietMinutes: Int { max(focusMinutes, idleReminderMinutes) }

    static func set(_ value: Int, for key: String) {
        defaults.set(max(1, value), forKey: key)
    }

    private static func positive(_ key: String, fallback: Int) -> Int {
        let saved = defaults.integer(forKey: key)
        return saved > 0 ? saved : fallback
    }
}

extension String {
    /// The text on one line, without stray or repeated whitespace.
    var collapsed: String { split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
