import Foundation
import Testing

@testable import PowerToys

struct AppUpdateScheduleTests {
    private static func calendar(_ zone: String = "UTC") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private let calendar = Self.calendar()

    /// 2026-12-07 is a Monday.
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12, in calendar: Calendar? = nil) -> Date {
        (calendar ?? self.calendar).date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func schedule(_ frequency: AppUpdateSchedule.Frequency, weekday: Int = 2, hour: Int = 9, minute: Int = 0)
        -> AppUpdateSchedule
    {
        AppUpdateSchedule(frequency: frequency, weekday: weekday, hour: hour, minute: minute)
    }

    // MARK: When

    @Test func aDailyCheckIsTheNextTimeOfDay() {
        let daily = schedule(.daily, hour: 9, minute: 30)
        #expect(daily.nextCheck(after: date(7, 8), calendar: calendar) == date(7, 9, 30))
        // Strictly after: a check that just ran waits for tomorrow.
        #expect(daily.nextCheck(after: date(7, 9, 30), calendar: calendar) == date(8, 9, 30))
        #expect(daily.nextCheck(after: date(7, 22), calendar: calendar) == date(8, 9, 30))
    }

    @Test func aWeeklyCheckIsTheNextOfItsDay() {
        // Friday at 18:00.
        let weekly = schedule(.weekly, weekday: 6, hour: 18)
        #expect(weekly.nextCheck(after: date(7, 9), calendar: calendar) == date(11, 18))
        #expect(weekly.nextCheck(after: date(11, 18), calendar: calendar) == date(18, 18))
        #expect(weekly.nextCheck(after: date(12, 9), calendar: calendar) == date(18, 18))
    }

    @Test func neverChecksNeverComesRound() {
        let never = schedule(.never)
        #expect(never.nextCheck(after: date(7, 8), calendar: calendar) == nil)
        #expect(!never.isDue(since: date(1, 0), now: date(31, 0), calendar: calendar))
    }

    @Test func aCheckIsDueOnceItsTimeHasPassed() {
        let daily = schedule(.daily)
        #expect(!daily.isDue(since: date(6, 10), now: date(7, 8, 59), calendar: calendar))
        #expect(daily.isDue(since: date(6, 10), now: date(7, 9), calendar: calendar))
        // Missed while asleep for days: still one check.
        #expect(daily.isDue(since: date(1, 10), now: date(7, 8), calendar: calendar))
        // Already run today.
        #expect(!daily.isDue(since: date(7, 9, 1), now: date(7, 23), calendar: calendar))
    }

    @Test func aTimeSkippedByDaylightSavingMovesToTheNextThereIs() throws {
        let newYork = Self.calendar("America/New_York")
        // Clocks go from 2:00 to 3:00 on 8 March 2026, so 2:30 doesn't happen that day.
        let next = try #require(
            schedule(.daily, hour: 2, minute: 30).nextCheck(after: date(8, 0, month: 3, in: newYork), calendar: newYork))
        #expect(newYork.isDate(next, inSameDayAs: date(8, 12, month: 3, in: newYork)))
        #expect(newYork.component(.hour, from: next) == 3)
    }

    // MARK: What to say

    private func update(_ name: String, _ version: String = "2.0") -> AppUpdateSchedule.Update {
        .init(bundleID: "com.example.\(name)", name: name, version: version)
    }

    @Test func aNoticeNamesOneAppAndItsVersion() {
        #expect(
            AppUpdateSchedule.notice(for: [update("Xcode", "26.2")])
                == .init(title: "Update available for Xcode", body: "Version 26.2 is available."))
        #expect(AppUpdateSchedule.notice(for: [update("Xcode", "")])?.body == "A newer version is available.")
        #expect(AppUpdateSchedule.notice(for: []) == nil)
    }

    @Test func aNoticeCountsSeveralAndNamesTheFirstFew() {
        #expect(
            AppUpdateSchedule.notice(for: [update("A"), update("B")])
                == .init(title: "2 app updates available", body: "A and B"))
        #expect(AppUpdateSchedule.notice(for: [update("A"), update("B"), update("C")])?.body == "A, B and C")
        #expect(
            AppUpdateSchedule.notice(for: ["A", "B", "C", "D", "E"].map { update($0) })
                == .init(title: "5 app updates available", body: "A, B, C and 2 more"))
    }

    @Test func onlyAVersionNotAnnouncedBeforeBringsANotice() {
        let first = AppUpdateSchedule.announce(
            .init(available: [update("A", "2"), update("B", "5")], checked: ["com.example.A", "com.example.B"]), announced: [:])
        #expect(first.notice?.title == "2 app updates available")
        #expect(first.announced == ["com.example.A": "2", "com.example.B": "5"])

        // The same updates the next day: nothing to say.
        let again = AppUpdateSchedule.announce(
            .init(available: [update("A", "2"), update("B", "5")], checked: ["com.example.A", "com.example.B"]),
            announced: first.announced)
        #expect(again.notice == nil)

        // A newer version of one: the notice lists both.
        let newer = AppUpdateSchedule.announce(
            .init(available: [update("A", "3"), update("B", "5")], checked: ["com.example.A", "com.example.B"]),
            announced: again.announced)
        #expect(newer.notice?.body == "A and B")
        #expect(newer.announced == ["com.example.A": "3", "com.example.B": "5"])
    }

    @Test func anUninstalledAppIsForgotten() {
        let announced = ["com.example.A": "2", "com.example.B": "5"]
        let result = AppUpdateSchedule.announce(
            .init(available: [], checked: [], installed: ["com.example.B"]), announced: announced)
        #expect(result.announced == ["com.example.B": "5"])

        // Reinstalled with the same update waiting: told again.
        let back = AppUpdateSchedule.announce(
            .init(available: [update("A", "2")], checked: ["com.example.A"], installed: ["com.example.A", "com.example.B"]),
            announced: result.announced)
        #expect(back.notice != nil)
    }

    @Test func anUpdatedAppIsForgottenAndOneNotCheckedIsRemembered() {
        let announced = ["com.example.A": "2", "com.example.B": "5"]
        // A was updated; B couldn't be checked, as when offline.
        let result = AppUpdateSchedule.announce(.init(available: [], checked: ["com.example.A"]), announced: announced)
        #expect(result.notice == nil)
        #expect(result.announced == ["com.example.B": "5"])

        // B found again once back online: already told.
        let back = AppUpdateSchedule.announce(
            .init(available: [update("B", "5")], checked: ["com.example.B"]), announced: result.announced)
        #expect(back.notice == nil)
    }
}

// MARK: - Scheduler

private final class FakeNotifier: UpdateNotifying {
    var allowed = true
    private(set) var requests = 0
    private(set) var posted: [AppUpdateSchedule.Notice] = []

    func requestAccess() async -> Bool {
        requests += 1
        return allowed
    }

    func isAllowed() async -> Bool { allowed }

    func post(_ notice: AppUpdateSchedule.Notice) {
        posted.append(notice)
    }
}

@MainActor
struct AppUpdateSchedulerTests {
    private let store = TestDefaults()
    private let notifier = FakeNotifier()
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// A scheduler on a clock the test moves, counting its checks.
    private func scheduler(
        clock: Clock, checks: Counter, found: [AppUpdateSchedule.Update] = []
    ) -> AppUpdateScheduler {
        AppUpdateScheduler(
            defaults: store.defaults,
            check: {
                checks.count += 1
                return .init(available: found, checked: Set(found.map(\.bundleID)))
            },
            notifier: notifier, now: { clock.now }, calendar: calendar)
    }

    final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    final class Counter {
        var count = 0
    }

    @Test func nothingIsScheduledUntilChosen() async {
        let clock = Clock(date(7, 8))
        let checks = Counter()
        let scheduler = scheduler(clock: clock, checks: checks)
        #expect(scheduler.schedule.frequency == .never)
        #expect(scheduler.nextCheck == nil)
        clock.now = date(20, 8)
        await scheduler.runIfDue()
        #expect(checks.count == 0)
    }

    @Test func checksWhenDueAndTellsOfNewUpdatesOnce() async {
        let clock = Clock(date(7, 8))
        let checks = Counter()
        let scheduler = scheduler(
            clock: clock, checks: checks, found: [.init(bundleID: "com.example.A", name: "A", version: "2")])
        scheduler.schedule.frequency = .daily
        #expect(scheduler.nextCheck == date(7, 9))

        // Not yet.
        clock.now = date(7, 8, 59)
        await scheduler.runIfDue()
        #expect(checks.count == 0)

        clock.now = date(7, 9, 0)
        await scheduler.runIfDue()
        #expect(checks.count == 1)
        #expect(notifier.posted == [.init(title: "Update available for A", body: "Version 2 is available.")])
        #expect(scheduler.nextCheck == date(8, 9))

        // Ran already today.
        clock.now = date(7, 18)
        await scheduler.runIfDue()
        #expect(checks.count == 1)

        // The next day the same update is found, and not told of again.
        clock.now = date(8, 9, 5)
        await scheduler.runIfDue()
        #expect(checks.count == 2)
        #expect(notifier.posted.count == 1)
    }

    @Test func changingTheScheduleDoesNotCheckAtOnce() async {
        let clock = Clock(date(7, 12))
        let checks = Counter()
        let scheduler = scheduler(clock: clock, checks: checks)
        // 9:00 has passed today: the first check is tomorrow's.
        scheduler.schedule.frequency = .daily
        await scheduler.runIfDue()
        #expect(checks.count == 0)
        #expect(scheduler.nextCheck == date(8, 9))
    }

    @Test func turningItOnAsksToSendNotifications() async throws {
        let clock = Clock(date(7, 12))
        notifier.allowed = false
        let scheduler = scheduler(clock: clock, checks: Counter())
        scheduler.schedule.frequency = .weekly
        // Asked on a task of its own.
        for _ in 0..<100 where scheduler.notificationsAllowed == nil { await Task.yield() }
        #expect(notifier.requests == 1)
        #expect(scheduler.notificationsAllowed == false)

        // Only when it's turned on.
        scheduler.schedule.hour = 18
        for _ in 0..<10 { await Task.yield() }
        #expect(notifier.requests == 1)
    }

    @Test func theScheduleAndWhatWasToldAreKept() async {
        let clock = Clock(date(7, 8))
        let found = [AppUpdateSchedule.Update(bundleID: "com.example.A", name: "A", version: "2")]
        let first = scheduler(clock: clock, checks: Counter(), found: found)
        first.schedule = .init(frequency: .weekly, weekday: 6, hour: 18, minute: 45)
        clock.now = date(11, 18, 45)
        await first.runIfDue()
        #expect(notifier.posted.count == 1)

        // Relaunched: same schedule, counted from the last check, and A isn't told of again.
        let relaunched = scheduler(clock: clock, checks: Counter(), found: found)
        #expect(relaunched.schedule == .init(frequency: .weekly, weekday: 6, hour: 18, minute: 45))
        #expect(relaunched.nextCheck == date(18, 18, 45))
        clock.now = date(18, 19)
        await relaunched.runIfDue()
        #expect(notifier.posted.count == 1)
    }

    @Test func aCheckMissedWhileTheAppWasClosedRunsOnTheNextLaunch() async {
        let clock = Clock(date(7, 8))
        let checks = Counter()
        scheduler(clock: clock, checks: checks).schedule.frequency = .daily

        clock.now = date(10, 7)
        let relaunched = scheduler(clock: clock, checks: checks)
        await relaunched.runIfDue()
        #expect(checks.count == 1)
    }

    @Test func anOfflineCheckStaysDueAFewTimes() async {
        let clock = Clock(date(7, 8))
        let checks = Counter()
        let offline = AppUpdateScheduler(
            defaults: store.defaults,
            check: {
                checks.count += 1
                return .init(available: [], checked: [], wasOffline: true)
            },
            notifier: notifier, now: { clock.now }, calendar: calendar)
        offline.schedule.frequency = .daily
        clock.now = date(7, 9, 1)
        for _ in 0...AppUpdateScheduler.maxRetries { await offline.runIfDue() }
        #expect(checks.count == AppUpdateScheduler.maxRetries + 1)
        // Then it counts as done, rather than trying all day.
        await offline.runIfDue()
        #expect(checks.count == AppUpdateScheduler.maxRetries + 1)
        #expect(offline.nextCheck == date(8, 9))
    }

    @Test func aCheckThatCouldTellNothingButWasOnlineIsDone() async {
        let clock = Clock(date(7, 8))
        let checks = Counter()
        // No app has a feed or listing: nothing to tell, and nothing to try again.
        let scheduler = scheduler(clock: clock, checks: checks)
        scheduler.schedule.frequency = .daily
        clock.now = date(7, 9, 1)
        await scheduler.runIfDue()
        await scheduler.runIfDue()
        #expect(checks.count == 1)
        #expect(scheduler.nextCheck == date(8, 9))
    }

    @Test func settingTheClockBackDoesNotStopTheSchedule() async {
        // A check ran while the clock was months ahead.
        let clock = Clock(date(7, 8))
        let checks = Counter()
        let ahead = scheduler(clock: clock, checks: checks)
        ahead.schedule.frequency = .daily
        let future = calendar.date(byAdding: .month, value: 6, to: date(7, 9, 1))!
        clock.now = future
        await ahead.runIfDue()
        #expect(checks.count == 1)

        // Set right while running.
        clock.now = date(7, 10)
        ahead.clockChanged()
        #expect(ahead.nextCheck == date(8, 9))

        // And at the next launch, from what was saved while ahead.
        clock.now = future
        ahead.schedule.hour = 10
        clock.now = date(7, 8)
        #expect(scheduler(clock: clock, checks: checks).nextCheck == date(7, 10))
    }

    @Test func turningTheModuleOffDuringACheckSaysNothing() async {
        let clock = Clock(date(7, 8))
        let gate = Gate()
        let scheduler = AppUpdateScheduler(
            defaults: store.defaults,
            check: {
                await gate.wait()
                return .init(available: [.init(bundleID: "com.example.A", name: "A", version: "2")], checked: ["com.example.A"])
            },
            notifier: notifier, now: { clock.now }, calendar: calendar)
        scheduler.schedule.frequency = .daily
        scheduler.start()
        clock.now = date(7, 9, 1)
        let running = Task { await scheduler.runIfDue() }
        for _ in 0..<10 { await Task.yield() }
        scheduler.stop()
        gate.open()
        await running.value
        #expect(notifier.posted.isEmpty)
    }

    @Test func copiesOfAnAppInTwoFoldersAreNamedOnceWithTheNewestVersion() {
        func app(_ folder: String) -> InstalledApp {
            InstalledApp(
                url: URL(filePath: "\(folder)/Xcode.app"), bundleID: "com.apple.dt.Xcode", name: "Xcode", version: "26.0",
                isAppStore: false)
        }
        func found(_ latest: String) -> AppUpdates.Status {
            .available(.init(source: .init(name: "Feed", update: .app(then: nil)), latest: latest, installed: "26.0"))
        }
        let system = app("/Applications")
        let user = app("/Users/me/Applications")
        let result = AppUpdateScheduler.result(
            apps: [system, user], statuses: [system.id: found("26.1"), user.id: found("26.2")])
        #expect(result.available == [.init(bundleID: "com.apple.dt.Xcode", name: "Xcode", version: "26.2")])
        #expect(result.checked == ["com.apple.dt.Xcode"])
    }

    @Test func theAppsModuleSwitchStartsAndStopsTheSchedule() {
        let state = AppState.testing(defaults: store.defaults, hotKeys: FakeHotKeys(), system: FakeSystemSettings())
        #expect(state.isEnabled(.apps))
        #expect(state.apps.scheduler.isStarted)
        state.setEnabled(.apps, false)
        #expect(!state.apps.scheduler.isStarted)
        state.setEnabled(.apps, true)
        #expect(state.apps.scheduler.isStarted)
        state.setEnabled(.apps, false)
    }
}
