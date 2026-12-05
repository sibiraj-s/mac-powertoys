import Foundation

/// When to check for app updates on their own: never, every day, or once a week, at a time of day.
nonisolated struct AppUpdateSchedule: Hashable, Sendable {
    enum Frequency: String, CaseIterable, Identifiable, Sendable {
        case never, daily, weekly

        var id: Self { self }

        var title: String {
            switch self {
            case .never: "Never"
            case .daily: "Daily"
            case .weekly: "Weekly"
            }
        }
    }

    var frequency = Frequency.never
    /// The day of a weekly check, counted as Calendar does: 1 is Sunday.
    var weekday = 2
    var hour = 9
    var minute = 0

    /// The first time to check after `date`, if any. A time a clock change skips, as when
    /// daylight saving starts, moves to the next one there is.
    func nextCheck(after date: Date, calendar: Calendar = .current) -> Date? {
        var components = DateComponents(hour: hour, minute: minute, second: 0)
        switch frequency {
        case .never: return nil
        case .daily: break
        case .weekly: components.weekday = weekday
        }
        return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime)
    }

    /// Whether a check has come round since `since`: on time, or missed while the Mac slept or
    /// the app wasn't running. However many were missed, they make one check.
    func isDue(since: Date, now: Date, calendar: Calendar = .current) -> Bool {
        nextCheck(after: since, calendar: calendar).map { $0 <= now } ?? false
    }
}

extension AppUpdateSchedule {
    /// A newer version of an app, as a notification names it.
    struct Update: Hashable, Sendable {
        let bundleID: String
        let name: String
        let version: String
    }

    /// What a check found: the updates, and every app whose status it could tell, with or
    /// without one. An app it couldn't tell, as when it was offline, is in neither.
    struct CheckResult: Hashable, Sendable {
        var available: [Update]
        var checked: Set<String>
        /// Every installed app, when known: anything else is forgotten.
        var installed: Set<String>?
        /// Every download failed, so the check found out nothing and is tried again.
        var wasOffline = false
    }

    struct Notice: Hashable, Sendable {
        let title: String
        let body: String
    }

    /// The notification for a check, and the versions announced so far, by bundle ID. Only a
    /// version not announced before brings a notification, which then lists every update, so a
    /// skipped update isn't brought up again each day. An app found up to date or uninstalled is
    /// forgotten, and one that couldn't be checked is remembered as it was.
    static func announce(_ result: CheckResult, announced: [String: String]) -> (notice: Notice?, announced: [String: String]) {
        var remembered = announced
        if let installed = result.installed { remembered = remembered.filter { installed.contains($0.key) } }
        for id in result.checked { remembered[id] = nil }
        var isNew = false
        for update in result.available {
            if announced[update.bundleID] != update.version { isNew = true }
            remembered[update.bundleID] = update.version
        }
        return (isNew ? notice(for: result.available) : nil, remembered)
    }

    /// "Update available for Xcode" with its version, or how many there are with the first names.
    static func notice(for updates: [Update]) -> Notice? {
        guard let first = updates.first else { return nil }
        if updates.count == 1 {
            let body = first.version.isEmpty ? "A newer version is available." : "Version \(first.version) is available."
            return Notice(title: "Update available for \(first.name)", body: body)
        }
        let named = 3
        let names = updates.prefix(updates.count > named ? named : updates.count).map(\.name)
        let list =
            updates.count > named
            ? names.joined(separator: ", ") + " and \(updates.count - named) more"
            : names.dropLast().joined(separator: ", ") + " and " + names.last!
        return Notice(title: "\(updates.count) app updates available", body: list)
    }
}
