import Foundation

/// The Apps module: one list of installed apps, which can be uninstalled or checked for updates,
/// by hand or on a schedule.
final class AppsController {
    let list: InstalledAppList
    let uninstaller: AppUninstaller
    let updates: AppUpdateChecker
    let scheduler: AppUpdateScheduler

    init(list: InstalledAppList, uninstaller: AppUninstaller, updates: AppUpdateChecker, scheduler: AppUpdateScheduler) {
        self.list = list
        self.uninstaller = uninstaller
        self.updates = updates
        self.scheduler = scheduler
    }

    convenience init(defaults: UserDefaults = .standard, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let list = InstalledAppList(folders: AppUninstall.appFolders(home: home))
        let updates = AppUpdateChecker(list: list)
        let scheduler = AppUpdateScheduler(defaults: defaults) {
            // Listed again, as the app may have been running for weeks since the list was made.
            await list.load(refresh: true)
            // A check the Apps page started earlier may have listed the apps before that: it's
            // waited for, then a new one runs.
            if updates.isChecking { await updates.check() }
            await updates.check()
            return AppUpdateScheduler.result(of: updates)
        }
        self.init(list: list, uninstaller: AppUninstaller(list: list, home: home), updates: updates, scheduler: scheduler)
    }
}
