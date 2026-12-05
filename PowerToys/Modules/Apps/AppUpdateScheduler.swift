import AppKit
import Foundation
import Observation
import UserNotifications

/// Posts the notification a scheduled check sends.
protocol UpdateNotifying: AnyObject {
    /// Asks once; after that, macOS answers with the choice made.
    func requestAccess() async -> Bool
    func isAllowed() async -> Bool
    func post(_ notice: AppUpdateSchedule.Notice)
}

/// Checks the installed apps for updates on the schedule chosen, while the Apps module is on, and
/// sends a notification when it finds one it hasn't told of before. A check missed while the Mac
/// slept or the app wasn't running runs soon after it wakes or opens.
@Observable
final class AppUpdateScheduler {
    var schedule: AppUpdateSchedule {
        didSet {
            guard schedule != oldValue else { return }
            save()
            // A time that has already passed today counts from now, so changing the schedule
            // doesn't check at once.
            since = now()
            retries = 0
            arm()
            if oldValue.frequency == .never, schedule.frequency != .never {
                Task { await askForNotifications() }
            }
        }
    }

    /// Whether macOS lets the app show notifications; nil until asked.
    private(set) var notificationsAllowed: Bool?
    private(set) var isStarted = false
    /// When the check being waited for will run: later than `nextCheck` when it was missed, or
    /// tried again after reaching nothing.
    private(set) var plannedCheck: Date?

    /// When the schedule last ran a check, or was changed.
    private var since: Date {
        didSet { defaults.set(since, forKey: Self.sinceKey) }
    }
    /// Each app's version a notification has named, by bundle ID.
    @ObservationIgnored private var announced: [String: String] {
        didSet { defaults.set(announced, forKey: Self.announcedKey) }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let check: () async -> AppUpdateSchedule.CheckResult
    @ObservationIgnored private let notifier: any UpdateNotifying
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var isChecking = false
    /// Set when the module is turned off during a check, whose findings then go unsaid.
    @ObservationIgnored private var discardsCheck = false
    /// Checks in a row that were offline.
    @ObservationIgnored private var retries = 0
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    static let frequencyKey = "apps.updateSchedule.frequency"
    static let weekdayKey = "apps.updateSchedule.weekday"
    static let minuteOfDayKey = "apps.updateSchedule.minuteOfDay"
    static let sinceKey = "apps.updateSchedule.since"
    static let announcedKey = "apps.updateSchedule.announced"
    /// After waking or opening, a check waits this long for the network to come back.
    static let settleDelay: TimeInterval = 60
    /// A check that was offline is tried again this much later, this many
    /// times, before it counts as done.
    static let retryDelay: TimeInterval = 15 * 60
    static let maxRetries = 4

    init(
        defaults: UserDefaults = .standard,
        check: @escaping () async -> AppUpdateSchedule.CheckResult,
        notifier: any UpdateNotifying = AppUpdateNotifications.shared,
        now: @escaping () -> Date = { .now },
        calendar: Calendar = .autoupdatingCurrent
    ) {
        self.defaults = defaults
        self.check = check
        self.notifier = notifier
        self.now = now
        self.calendar = calendar
        var schedule = AppUpdateSchedule()
        if let stored = defaults.string(forKey: Self.frequencyKey).flatMap(AppUpdateSchedule.Frequency.init(rawValue:)) {
            schedule.frequency = stored
        }
        if let weekday = defaults.object(forKey: Self.weekdayKey) as? Int, (1...7).contains(weekday) {
            schedule.weekday = weekday
        }
        if let minutes = defaults.object(forKey: Self.minuteOfDayKey) as? Int, (0..<24 * 60).contains(minutes) {
            schedule.hour = minutes / 60
            schedule.minute = minutes % 60
        }
        self.schedule = schedule
        // Never later than now, as after the clock was set back, or no check would come round
        // until the clock caught up.
        since = min(defaults.object(forKey: Self.sinceKey) as? Date ?? now(), now())
        announced = defaults.dictionary(forKey: Self.announcedKey) as? [String: String] ?? [:]
    }

    /// The next scheduled check, if there is one.
    var nextCheck: Date? {
        schedule.nextCheck(after: since, calendar: calendar)
    }

    /// Starts waiting for the next check, run soon after if one was missed.
    func start() {
        guard !isStarted else { return }
        isStarted = true
        discardsCheck = false
        // Asked again in case access was reset since the schedule was chosen; once decided,
        // macOS answers without asking.
        if schedule.frequency != .never { Task { await askForNotifications() } }
        let workspace = NSWorkspace.shared.notificationCenter
        let wake = workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.arm(settling: true) }
        }
        observers.append((workspace, wake))
        // The wait is measured in time passing, so a new clock time or zone means working it out again.
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            let token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.clockChanged() }
            }
            observers.append((NotificationCenter.default, token))
        }
        arm(settling: true)
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        discardsCheck = isChecking
        retries = 0
        waiting?.cancel()
        waiting = nil
        plannedCheck = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
    }

    /// Checks, and sends a notification for anything new, if a check is due; then waits for the next.
    func runIfDue() async {
        guard !isChecking else { return }
        guard schedule.isDue(since: since, now: now(), calendar: calendar) else { return arm() }
        isChecking = true
        let started = now()
        let result = await check()
        isChecking = false
        if discardsCheck {
            discardsCheck = false
            return
        }
        // Offline, as when the network isn't back after waking: still due, tried again soon.
        if result.wasOffline, retries < Self.maxRetries {
            retries += 1
            return arm(retrying: true)
        }
        retries = 0
        // Changing the schedule meanwhile counts from then.
        since = max(since, started)
        let (notice, announced) = AppUpdateSchedule.announce(result, announced: announced)
        self.announced = announced
        if let notice { notifier.post(notice) }
        arm()
    }

    /// Works the wait out again for the new time, bringing the last check back to now if the
    /// clock was set back past it.
    func clockChanged() {
        if since > now() { since = now() }
        arm()
    }

    func refreshNotificationAccess() async {
        notificationsAllowed = await notifier.isAllowed()
    }

    private func askForNotifications() async {
        notificationsAllowed = await notifier.requestAccess()
    }

    /// Waits for the next check: a second after it's due, never before, or, `settling` after
    /// waking or opening, long enough for the network to come back, or, `retrying`, until it's
    /// time to try again.
    private func arm(settling: Bool = false, retrying: Bool = false) {
        waiting?.cancel()
        waiting = nil
        plannedCheck = nil
        guard isStarted, let next = nextCheck else { return }
        var start = next
        if settling { start = max(start, now().addingTimeInterval(Self.settleDelay)) }
        if retrying { start = max(start, now().addingTimeInterval(Self.retryDelay)) }
        plannedCheck = start
        let delay = max(0, start.timeIntervalSince(now())) + 1
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(1), clock: .continuous)
            guard !Task.isCancelled, let self else { return }
            waiting = nil
            await runIfDue()
        }
    }

    private func save() {
        defaults.set(schedule.frequency.rawValue, forKey: Self.frequencyKey)
        defaults.set(schedule.weekday, forKey: Self.weekdayKey)
        defaults.set(schedule.hour * 60 + schedule.minute, forKey: Self.minuteOfDayKey)
    }
}

extension AppUpdateScheduler {
    /// What a check by `checker` found, for the schedule.
    static func result(of checker: AppUpdateChecker) -> AppUpdateSchedule.CheckResult {
        var result = result(apps: checker.list.apps, statuses: checker.statuses)
        result.installed = Set(checker.list.apps.map(\.bundleID))
        result.wasOffline = checker.wasOffline
        return result
    }

    /// One update an app, by bundle ID: copies of an app in two folders are named once, with the
    /// newest version either is offered.
    nonisolated static func result(apps: [InstalledApp], statuses: [String: AppUpdates.Status]) -> AppUpdateSchedule.CheckResult {
        var result = AppUpdateSchedule.CheckResult(available: [], checked: [])
        for app in apps {
            switch statuses[app.id] {
            case .available(let found):
                result.checked.insert(app.bundleID)
                let update = AppUpdateSchedule.Update(bundleID: app.bundleID, name: app.name, version: found.latest)
                if let index = result.available.firstIndex(where: { $0.bundleID == app.bundleID }) {
                    if AppUpdates.compareVersions(found.latest, result.available[index].version) == .orderedDescending {
                        result.available[index] = update
                    }
                } else {
                    result.available.append(update)
                }
            case .upToDate:
                result.checked.insert(app.bundleID)
            default:
                break
            }
        }
        return result
    }
}

/// macOS's notifications, for app updates. A click on one opens the Apps page.
final class AppUpdateNotifications: NSObject, UpdateNotifying, UNUserNotificationCenterDelegate {
    static let shared = AppUpdateNotifications()
    /// One at a time: a newer notification replaces the one before.
    nonisolated static let identifier = "app-updates"

    /// Where the app's notifications are turned on or off.
    static var settingsURL: URL {
        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")")!
    }

    /// The app sets itself as the delegate at launch; the tests' empty app never launches it.
    private var center: UNUserNotificationCenter { .current() }

    /// Set at launch, before a click on a notification that launched the app comes in.
    func install() {
        center.delegate = self
    }

    func requestAccess() async -> Bool {
        do {
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            NSLog("Notification access request failed: \(error)")
            return false
        }
    }

    func isAllowed() async -> Bool {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: true
        default: false
        }
    }

    func post(_ notice: AppUpdateSchedule.Notice) {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.sound = .default
        center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: nil)) { error in
            if let error { NSLog("Couldn't post the app updates notification: \(error)") }
        }
    }

    /// Shown even while the app is in front.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let opensApps =
            response.notification.request.identifier == Self.identifier
            && response.actionIdentifier == UNNotificationDefaultActionIdentifier
        completionHandler()
        guard opensApps else { return }
        Task { @MainActor in MainWindow.show(.module(.apps), open: MainWindow.open) }
    }
}
