import Foundation
import SQLite3

/// Finds out whether installed apps have newer versions, from the App Store, the update feeds
/// Sparkle apps name in their Info.plist, the update services Chrome and VS Code use, or Homebrew's
/// casks. It only reads: nothing is downloaded or installed.
nonisolated enum AppUpdates {
    /// Where a version came from, and how the app is updated from there. A new source is one more
    /// value here; the page offering updates only follows `update`.
    struct Source: Hashable, Sendable {
        /// Where the version came from; each source's is its own.
        let name: String
        let update: Update
        /// Whether the version comes from where the app itself updates from, rather than an estimate.
        let isExact: Bool

        init(name: String, update: Update, isExact: Bool = true) {
            self.name = name
            self.update = update
            self.isExact = isExact
        }

        enum Update: Hashable, Sendable {
            /// Opens a page, such as the app's in the App Store, named by where it opens.
            case page(URL, in: String)
            /// Opens the app, which updates itself; `then` says how, when there's a way to say.
            case app(then: String?)
            /// Copies a command to run in Terminal.
            case command(String)

            /// How to update, for the app called `name`.
            func help(for name: String) -> String {
                switch self {
                case .page(_, let place): "Open \(name) in \(place)"
                case .app(let then?): "Open \(name), then \(then)"
                case .app(nil): "Open \(name) to update it"
                case .command(let command): "Copy \(command)"
                }
            }
        }

        static func appStore(page: URL) -> Source { Source(name: "App Store", update: .page(page, in: "the App Store")) }
        /// A Sparkle appcast, which the app itself installs from.
        static let feed = Source(name: "Update feed", update: .app(then: checkForUpdates))
        /// Google's update service, or one built like it as Brave's is, which apps such as Chrome
        /// install from themselves.
        static let googleUpdate = Source(name: "Google’s update service", update: .app(then: "its About window to update"))
        /// The update service VS Code and apps built from it name in their product.json.
        static let vsCodeUpdate = Source(name: "VS Code’s update service", update: .app(then: checkForUpdates))
        /// The list of releases IDEs built on IntelliJ, such as Android Studio, check.
        static let intelliJUpdate = Source(name: "IntelliJ’s list of releases", update: .app(then: checkForUpdates))
        /// The update service an Electron app's own updater asks, such as Claude's.
        static let squirrelFeed = Source(name: "Squirrel update service", update: .app(then: checkForUpdates))
        /// A cask Homebrew installed, which `brew upgrade` updates.
        static func homebrew(cask: String) -> Source {
            Source(name: "Homebrew", update: .command("brew upgrade --cask \(cask)"))
        }
        /// Homebrew's public list of casks, for an app it didn't install: matched by the app's name,
        /// and the cask's version can be ahead of or behind what the app offers itself.
        static func homebrewCatalog(cask: String) -> Source {
            Source(name: "Homebrew’s list, as \(cask)", update: .app(then: nil), isExact: false)
        }

        private static let checkForUpdates = "use its Check for Updates"
    }

    struct Found: Hashable, Sendable {
        let source: Source
        /// The newest version, as the source shows it.
        let latest: String
        /// The app's version when it was checked.
        let installed: String?
    }

    enum Status: Hashable, Sendable {
        case available(Found)
        case upToDate(Found)
        /// Why it couldn't be told.
        case unknown(String)
    }

    static let noSource = "No update feed to check"

    typealias Fetch = @Sendable (URLRequest) async throws -> Data

    /// What's needed from an app's Info.plist, read when checking, as the app may have updated
    /// itself since it was listed.
    struct AppInfo: Sendable {
        /// What people see, compared with the App Store's and Homebrew's versions.
        let shortVersion: String?
        /// The build, which is what Sparkle feeds compare.
        let build: String?
        let feed: URL?
        let googleUpdate: GoogleUpdate?
        let vsCodeUpdate: VSCodeUpdate?
        let intelliJUpdate: IntelliJUpdate?
        /// The update service the app asks, for an app that doesn't name it in its bundle.
        let squirrelFeed: URL?
        /// The App Store release installed, which an update the App Store lists may already be.
        let storeVersionID: Int64?

        init(
            shortVersion: String?, build: String?, feed: URL?, googleUpdate: GoogleUpdate? = nil,
            vsCodeUpdate: VSCodeUpdate? = nil, intelliJUpdate: IntelliJUpdate? = nil, squirrelFeed: URL? = nil,
            storeVersionID: Int64? = nil
        ) {
            self.shortVersion = shortVersion
            self.build = build
            self.feed = feed
            self.googleUpdate = googleUpdate
            self.vsCodeUpdate = vsCodeUpdate
            self.intelliJUpdate = intelliJUpdate
            self.squirrelFeed = squirrelFeed
            self.storeVersionID = storeVersionID
        }

        init(_ app: URL) {
            let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
            shortVersion = info?["CFBundleShortVersionString"] as? String
            build = info?["CFBundleVersion"] as? String
            feed = (info?["SUFeedURL"] as? String).flatMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) }
                .flatMap { ["https", "http"].contains($0.scheme?.lowercased()) ? $0 : nil }
            googleUpdate = (info?["KSProductID"] as? String).flatMap { product in
                (info?["KSUpdateURL"] as? String).flatMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) }
                    .flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil }
                    .map { server in
                        let stored = GoogleUpdate.stored(product: product)
                        return GoogleUpdate(
                            product: product, server: server, channel: stored.channel ?? info?["KSChannelID"] as? String,
                            cohort: stored.cohort, brand: stored.brand)
                    }
            }
            vsCodeUpdate = VSCodeUpdate(product: app.appending(path: "Contents/Resources/app/product.json"))
            intelliJUpdate = IntelliJUpdate(productInfo: app.appending(path: "Contents/Resources/product-info.json"))
            if let id = info?["CFBundleIdentifier"] as? String, let version = info?["CFBundleShortVersionString"] as? String {
                squirrelFeed = squirrelFeedURL(bundleID: id, version: version)
            } else {
                squirrelFeed = nil
            }
            let item = MDItemCreateWithURL(nil, app as CFURL)
            let versionID = item.flatMap { MDItemCopyAttribute($0, "kMDItemAppStoreInstallerVersionID" as CFString) }
            storeVersionID = (versionID as? String).flatMap { Int64($0) } ?? (versionID as? NSNumber)?.int64Value
        }
    }

    /// An update the App Store has found for one of its apps.
    struct StoreUpdate: Equatable, Sendable {
        let version: String?
        let page: URL?
        /// The release it installs.
        var versionID: Int64?
    }

    /// Looked up once for all apps: the App Store's updates and versions, and Homebrew's casks.
    struct Catalog: Sendable {
        /// The App Store's own list of updates, by bundle ID lowercased; nil when it couldn't be read.
        var storeUpdates: [String: StoreUpdate]?
        /// The App Store hasn't checked for updates lately, as when signed out, so its list being
        /// empty says nothing.
        var storeListIsStale = false
        /// The App Store's public listings. Its own list can lag a day or more behind them, so an
        /// update listed here that it hasn't found yet is still one. Waited for only by its apps.
        var appStore: @Sendable () async -> StoreListings = { .init() }
        /// This Mac's macOS version, which a listing's release may need a newer one than.
        var system = AppUpdates.currentSystem
        /// Whether this Mac has Apple silicon, which a listing's release may need.
        var isAppleSilicon = AppUpdates.currentIsAppleSilicon
        /// Casks by the app bundle name they install, such as "Firefox.app", lowercased. Asked
        /// for only when an app has no feed to answer, as listing them can take a while.
        var casks: @Sendable () async -> [String: Cask] = { [:] }
        /// Homebrew's public list of casks, keyed the same way, for apps Homebrew didn't install.
        /// Asked for only when nothing else answers, as it's a large download.
        var caskCatalog: @Sendable () async -> [String: Cask] = { [:] }
    }

    /// An app's public listing in the App Store.
    struct StoreListing: Equatable, Sendable {
        let version: String
        let page: URL
        /// Whether the listing is a Mac app's own. A listing shared with iPhone and iPad gives
        /// their version and the macOS they need, which the Mac's release needn't share.
        var isMacOnly = true
        var minimumSystem: String?
    }

    /// The listings a lookup found, by bundle ID lowercased.
    struct StoreListings: Sendable {
        var found: [String: StoreListing] = [:]
        /// Apps the lookup couldn't be asked about, so whether they're listed isn't known.
        var unreached: Set<String> = []
    }

    /// The Mac's release of an app the App Store lists: its version, the oldest macOS it runs on,
    /// when that's said, and whether it needs Apple silicon.
    struct MacRelease: Equatable, Sendable {
        let version: String
        let minimumSystem: String?
        var needsAppleSilicon = false
    }

    static var currentSystem: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// Whether this Mac has Apple silicon, asked of the hardware so an app run under Rosetta
    /// gets the same answer.
    static var currentIsAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    /// A Homebrew cask: its version now, and the one Homebrew installed, written the same way.
    struct Cask: Equatable, Sendable {
        let token: String
        let version: String
        var installed: String?
    }

    // MARK: Checking

    /// Asks one of the app's own update services: nil when the app doesn't name it.
    typealias Service = @Sendable (AppInfo, Fetch) async -> Status?

    /// The app's own update services, asked in order until one answers. One that can't is passed
    /// over, and why is what's said when Homebrew doesn't know the app either. A new service is
    /// one more entry here.
    static let services: [Service] = [
        { info, fetch in
            guard let feed = info.feed else { return nil }
            return await feedStatus(feed, build: info.build, installed: info.shortVersion, fetch: fetch)
        },
        { info, fetch in
            guard let google = info.googleUpdate else { return nil }
            return await googleUpdateStatus(google, installed: info.shortVersion, fetch: fetch)
        },
        { info, fetch in
            guard let vsCode = info.vsCodeUpdate else { return nil }
            return await vsCodeUpdateStatus(vsCode, installed: info.shortVersion, fetch: fetch)
        },
        { info, fetch in
            guard let ide = info.intelliJUpdate else { return nil }
            return await intelliJUpdateStatus(ide, installed: info.shortVersion, fetch: fetch)
        },
        { info, fetch in
            guard let feed = info.squirrelFeed else { return nil }
            return await squirrelFeedStatus(feed, installed: info.shortVersion, fetch: fetch)
        },
    ]

    /// The App Store for its apps, then the app's own update services, then Homebrew.
    static func status(of app: InstalledApp, info: AppInfo, catalog: Catalog, fetch: Fetch) async -> Status {
        if app.isAppStore {
            let id = app.bundleID.lowercased()
            // An update the App Store itself has found, which can keep the version and change
            // only the build. One that's installed, or older than the one that is, isn't one;
            // the App Store's release IDs only grow.
            if let update = catalog.storeUpdates?[id], !isInstalled(update.versionID, installed: info.storeVersionID) {
                return .available(
                    Found(
                        source: .appStore(page: update.page ?? storeUpdatesPage), latest: update.version ?? "",
                        installed: info.shortVersion))
            }
            // The App Store finds updates only when it checks, about daily, and can miss one
            // for days, even checking after it's out: the Mac's release on its page says what
            // it will find. The lookup's answer, which can be hours old and name a release this
            // Mac isn't offered, does only without the App Store's list to go by. With a list
            // that's current, a release is gone by only when it's known to run on this Mac, and
            // an app without a version to compare is as the list says.
            let listChecked = catalog.storeUpdates != nil && !catalog.storeListIsStale
            let listings = await catalog.appStore()
            let listing = listings.found[id]
            if let listing, info.shortVersion != nil || !listChecked,
                let release = await macRelease(of: listing, pageOnly: catalog.storeUpdates != nil, fetch: fetch)
            {
                if let unmet = unmet(release, system: catalog.system, appleSilicon: catalog.isAppleSilicon) {
                    if !listChecked { return .unknown(unmet) }
                } else if release.minimumSystem != nil || !listChecked {
                    return compare(release.version, with: info.shortVersion, source: .appStore(page: listing.page))
                }
            }
            if catalog.storeListIsStale { return .unknown(storeNotChecking) }
            guard catalog.storeUpdates != nil else {
                if listing != nil { return .unknown("Couldn't read its Mac release in the App Store") }
                return .unknown(listings.unreached.contains(id) ? "Couldn't reach the App Store" : "Not found in the App Store")
            }
            let installed = info.shortVersion
            return .upToDate(Found(source: .appStore(page: storeUpdatesPage), latest: installed ?? "", installed: installed))
        }
        var problem: String?
        for service in services {
            guard let status = await service(info, fetch) else { continue }
            guard case .unknown(let why) = status else { return status }
            problem = why
        }
        let bundleName = app.url.lastPathComponent.lowercased()
        if let cask = await catalog.casks()[bundleName] {
            // Homebrew's own record of what it installed is written like the cask's version, so
            // it's compared first; the app's version only counts once the app has moved on, as
            // one that updates itself does.
            if let installed = cask.installed, compareVersions(cask.version, installed, ignoringTrailingZeros: true) != .orderedDescending {
                let found = Found(source: .homebrew(cask: cask.token), latest: cask.version, installed: info.shortVersion)
                return .upToDate(found)
            }
            return compare(cask.version, with: info.shortVersion, source: .homebrew(cask: cask.token))
        }
        // Only for apps with no source of their own: when theirs fails, that's what's said.
        if problem == nil, let cask = await catalog.caskCatalog()[bundleName] {
            return compare(cask.version, with: info.shortVersion, source: .homebrewCatalog(cask: cask.token))
        }
        return .unknown(problem ?? noSource)
    }

    /// Compares versions people see, where 3.2.0 is the same as 3.2.
    private static func compare(_ latest: String, with installed: String?, source: Source) -> Status {
        let found = Found(source: source, latest: latest, installed: installed)
        guard let installed else { return .unknown("No version in the app") }
        return compareVersions(latest, installed, ignoringTrailingZeros: true) == .orderedDescending
            ? .available(found) : .upToDate(found)
    }

    // MARK: App Store

    static let storeUpdatesPage = URL(string: "macappstore://showUpdatesPage")!

    /// Whether the App Store release is the installed one or older.
    private static func isInstalled(_ release: Int64?, installed: Int64?) -> Bool {
        guard let release, let installed else { return false }
        return release <= installed
    }

    /// Where the App Store keeps the updates it has found, as it shows them in Updates.
    static func storeDatabase(home: URL) -> URL {
        home.appending(path: "Library/Caches/com.apple.appstoreagent/storeSystem.db")
    }

    /// The updates the App Store found at its last check and hasn't installed; nil when its list
    /// can't be read, such as when the App Store keeps it elsewhere. Older App Stores list them in
    /// app_updates; newer ones leave that empty and list them in mapi_app_update, which also keeps
    /// the ones installed, with the date they were.
    static func storeUpdates(database: URL) -> [String: StoreUpdate]? {
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        guard FileManager.default.fileExists(atPath: database.path),
            sqlite3_open_v2(database.path, &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK
        else { return nil }
        sqlite3_busy_timeout(connection, 2000)
        let queries = [
            ("app_updates", "SELECT bundle_id, store_software_version_id, store_item_data FROM app_updates"),
            ("mapi_app_update", "SELECT bundle_id, store_software_version_id, metadata FROM mapi_app_update WHERE install_date IS NULL"),
        ]
        var updates: [String: StoreUpdate] = [:]
        var read = false
        for (table, query) in queries {
            // A table that isn't there is skipped, but one that can't be read, as while the App
            // Store is writing it, leaves the list unknown rather than missing its updates.
            guard let exists = hasTable(connection, table) else { return nil }
            guard exists else { continue }
            guard let found = storeUpdates(connection, query) else { return nil }
            read = true
            // A row left behind in app_updates can be older than mapi_app_update's, which newer
            // App Stores keep current and which wins a tie.
            updates.merge(found) { old, new in (new.versionID ?? 0) >= (old.versionID ?? 0) ? new : old }
        }
        return read ? updates : nil
    }

    /// Whether the database has the table, named in the code; nil when that can't be read.
    private static func hasTable(_ connection: OpaquePointer?, _ name: String) -> Bool? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let query = "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = '\(name)'"
        guard sqlite3_prepare_v2(connection, query, -1, &statement, nil) == SQLITE_OK else { return nil }
        switch sqlite3_step(statement) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: return nil
        }
    }

    /// The updates in rows of bundle ID, release and the App Store's record; nil when the query fails.
    private static func storeUpdates(_ connection: OpaquePointer?, _ query: String) -> [String: StoreUpdate]? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(connection, query, -1, &statement, nil) == SQLITE_OK else { return nil }
        var updates: [String: StoreUpdate] = [:]
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { return nil }
            guard let id = sqlite3_column_text(statement, 0).map({ String(cString: $0) }) else { continue }
            let versionID = sqlite3_column_type(statement, 1) == SQLITE_NULL ? nil : sqlite3_column_int64(statement, 1)
            let length = Int(sqlite3_column_bytes(statement, 2))
            let data = sqlite3_column_blob(statement, 2).map { Data(bytes: $0, count: length) }
            var update = data.map(parseStoreUpdate) ?? StoreUpdate(version: nil, page: nil)
            update.versionID = versionID
            updates[id.lowercased()] = update
        }
        return updates
    }

    /// The new version and the app's page from the App Store's record of an update, wherever in
    /// it they are, as the record's layout isn't documented.
    static func parseStoreUpdate(_ data: Data) -> StoreUpdate {
        let json = try? JSONSerialization.jsonObject(with: data)
        let attributes = (json as? [String: Any])?["attributes"] as? [String: Any]
        // The Mac's release, never another platform's the record also holds, as only Mac apps
        // are listed.
        let platforms = first(in: json) { key, value in key == "platformAttributes" ? value as? [String: Any] : nil }
        let version =
            first(in: platforms?["osx"]) { key, value in key == "versionDisplay" ? value as? String : nil }
            ?? first(in: json, skipping: "platformAttributes") { key, value in key == "versionDisplay" ? value as? String : nil }
        // The app's own page, not its developer's, which the record can also link.
        let page =
            (attributes?["url"] as? String).flatMap(URL.init(string:))
            ?? first(in: json) { _, value in
                (value as? String).flatMap { $0.hasPrefix("https://apps.apple.com/") && $0.contains("/app/") ? URL(string: $0) : nil }
            }
        return StoreUpdate(version: version, page: page)
    }

    /// The first value `match` picks, searching depth first and leaving out what's under the
    /// `skipping` key.
    private static func first<T>(in json: Any?, skipping: String? = nil, _ match: (String, Any) -> T?) -> T? {
        if let object = json as? [String: Any] {
            for key in object.keys.sorted() where key != skipping {
                if let found = match(key, object[key]!) ?? first(in: object[key], skipping: skipping, match) { return found }
            }
        } else if let array = json as? [Any] {
            for element in array {
                if let found = first(in: element, skipping: skipping, match) { return found }
            }
        }
        return nil
    }

    static let storeNotChecking = "The App Store hasn't checked lately. Open it to check."

    /// When the App Store last checked for updates; nil when it never has or it can't be read.
    static func storeLastCheck() -> Date? {
        CFPreferencesCopyAppValue("LastUpdatesCheck" as CFString, "com.apple.appstored" as CFString) as? Date
    }

    /// Whether the App Store checked recently enough for its list to be current. It checks about
    /// daily while signed in.
    static func isRecent(_ check: Date?, now: Date = .now) -> Bool {
        guard let check else { return false }
        return now.timeIntervalSince(check) < 7 * 24 * 60 * 60
    }

    /// The App Store's versions of these apps, asked 50 at a time, all at once, from the store of
    /// the Mac's region.
    static func appStoreVersions(
        _ bundleIDs: [String], region: String = Locale.current.region?.identifier ?? "US", fetch: @escaping Fetch
    ) async -> StoreListings {
        let batches = stride(from: 0, to: bundleIDs.count, by: 50).map { Array(bundleIDs[$0..<min($0 + 50, bundleIDs.count)]) }
        return await withTaskGroup(of: ([String], [String: StoreListing]?).self) { group in
            for batch in batches {
                group.addTask {
                    var components = URLComponents(string: "https://itunes.apple.com/lookup")!
                    components.queryItems = [
                        .init(name: "bundleId", value: batch.joined(separator: ",")),
                        .init(name: "entity", value: "macSoftware"),
                        .init(name: "country", value: region.lowercased()),
                    ]
                    guard let url = components.url, let data = try? await fetch(URLRequest(url: url)) else { return (batch, nil) }
                    return (batch, parseAppStore(data))
                }
            }
            var listings = StoreListings()
            for await (batch, found) in group {
                guard let found else {
                    listings.unreached.formUnion(batch.map { $0.lowercased() })
                    continue
                }
                listings.found.merge(found, uniquingKeysWith: preferred)
            }
            return listings
        }
    }

    /// Of two listings for one app, a Mac app's own, which gives the Mac's release.
    private static func preferred(_ first: StoreListing, _ second: StoreListing) -> StoreListing {
        first.isMacOnly || !second.isMacOnly ? first : second
    }

    /// Listings by bundle ID, lowercased, from a lookup's JSON.
    static func parseAppStore(_ data: Data) -> [String: StoreListing] {
        struct Response: Decodable {
            struct Result: Decodable {
                let bundleId: String?
                let version: String?
                let trackViewUrl: URL?
                let kind: String?
                let minimumOsVersion: String?
            }
            let results: [Result]
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return [:] }
        var found: [String: StoreListing] = [:]
        for result in response.results {
            guard let id = result.bundleId, let version = result.version, let page = result.trackViewUrl else { continue }
            let listing = StoreListing(
                version: version, page: page, isMacOnly: result.kind.map { $0 == "mac-software" } ?? true,
                minimumSystem: result.minimumOsVersion)
            let key = id.lowercased()
            found[key] = found[key].map { preferred($0, listing) } ?? listing
        }
        return found
    }

    /// The Mac's release in a listing. It's read from the listing's page, which is kept a quarter
    /// of an hour at most, where the lookup's answer can be hours old. Without the page, a Mac
    /// app's own listing does, unless `pageOnly`; one shared with iPhone and iPad gives theirs,
    /// so for that it's nil.
    static func macRelease(of listing: StoreListing, pageOnly: Bool = false, fetch: Fetch) async -> MacRelease? {
        let lookup = listing.isMacOnly ? MacRelease(version: listing.version, minimumSystem: listing.minimumSystem) : nil
        if let data = try? await fetch(URLRequest(url: macPage(of: listing.page))), let read = parseMacPage(data) {
            return MacRelease(
                version: read.version, minimumSystem: read.minimumSystem ?? lookup?.minimumSystem,
                needsAppleSilicon: read.needsAppleSilicon)
        }
        return pageOnly ? nil : lookup
    }

    /// Why a release doesn't run on a Mac with macOS `system`; nil when it does, as far as it says.
    static func unmet(_ release: MacRelease, system: String, appleSilicon: Bool) -> String? {
        if let minimum = release.minimumSystem, compareVersions(system, minimum, ignoringTrailingZeros: true) == .orderedAscending {
            return "Its latest release needs macOS \(minimum)"
        }
        return release.needsAppleSilicon && !appleSilicon ? "Its latest release needs a Mac with Apple silicon" : nil
    }

    /// The listing's page as it shows the Mac's release.
    static func macPage(of page: URL) -> URL {
        var components = URLComponents(url: page, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "platform", value: "mac")]
        return components?.url ?? page
    }

    /// The Mac's release from its page in the App Store: the version under What's New, and what
    /// it says the Mac needs. The page isn't made to be read like this, so anything not where
    /// it's looked for makes it nil, and the App Store's own list is gone by instead.
    static func parseMacPage(_ data: Data) -> MacRelease? {
        guard let html = String(data: data, encoding: .utf8),
            let server = script("serialized-server-data", in: html),
            let json = try? JSONSerialization.jsonObject(with: Data(server.utf8))
        else { return nil }
        // The app's own shelves, the ones with What's New.
        let shelves: [String: Any]? = first(in: json) { key, value in
            guard key == "shelfMapping", let shelves = value as? [String: Any], shelves["mostRecentVersion"] != nil else { return nil }
            return shelves
        }
        let items = (shelves?["mostRecentVersion"] as? [String: Any])?["items"] as? [[String: Any]]
        guard let subtitle = items?.lazy.compactMap({ $0["primarySubtitle"] as? String }).first,
            let version = version(in: subtitle)
        else { return nil }
        // Under Compatibility, a line per device, the Mac's in bold: "**Mac**\nRequires macOS 26.4
        // or later and a Mac with Apple M1 chip or later.", in the region's words. The macOS is
        // also in the page's summary for search engines.
        let mac: String? = first(in: shelves?["information"]) { key, value in
            guard key == "rawText", let text = value as? String, text.hasPrefix("**Mac**") else { return nil }
            return text
        }
        let summary = script("software-application", in: html)
            .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            .flatMap { $0["operatingSystem"] as? String }
        let system = [mac, summary].lazy.compactMap { $0.flatMap(minimumSystem(in:)) }.first
        let appleSilicon = mac?.contains(/Apple\s*M[0-9]/) ?? false
        return MacRelease(version: version, minimumSystem: system, needsAppleSilicon: appleSilicon)
    }

    /// The macOS in "Requires macOS 14.0 or later", which can be named, as in "macOS Sonoma 14.0",
    /// or be an older one's "OS X 10.13".
    private static func minimumSystem(in text: String) -> String? {
        text.firstMatch(of: /(?:macOS|OS\s*X)[^0-9]{0,20}?([0-9]+(?:\.[0-9]+)*)/).map { String($0.output.1) }
    }

    /// The version in "Version 3.0.7", in the region's own words, which can put it either side of
    /// the word; the release's date is in another field. A dotted number is the version, and a
    /// lone one only when there's nothing else.
    private static func version(in subtitle: String) -> String? {
        let numbers = subtitle.matches(of: /[0-9]+(?:\.[0-9]+)*/).map { String($0.output) }
        return numbers.first { $0.contains(".") } ?? (numbers.count == 1 ? numbers[0] : nil)
    }

    /// What's in the page's script with this ID, quoted or not.
    private static func script(_ id: String, in html: String) -> String? {
        var rest = html[...]
        while let open = rest.range(of: "<script") {
            guard let close = rest[open.upperBound...].firstIndex(of: ">"),
                let end = rest.range(of: "</script>", range: rest.index(after: close)..<rest.endIndex)
            else { return nil }
            let tag = rest[open.upperBound..<close]
            if tag.firstMatch(of: /\sid=["']?([^"'\s>]+)/).map({ String($0.output.1) }) == id {
                return String(rest[rest.index(after: close)..<end.lowerBound])
            }
            rest = rest[end.upperBound...]
        }
        return nil
    }

    // MARK: Google Update

    /// What an app that Google's updater keeps current names in its Info.plist.
    struct GoogleUpdate: Equatable, Sendable {
        /// Its app ID with the service, such as com.google.Chrome.
        let product: String
        let server: URL
        /// Its channel and build, such as "universal" or "beta-arm64", which picks the releases offered.
        let channel: String?
        /// The rollout group the service put the app's own updater in. Without it the service picks
        /// one at random on every ask, so a release rolling out could be offered here and not to the app.
        var cohort: String?
        var brand: String?

        /// Where Google's updater keeps what it knows about each app, for the user and for the Mac.
        static let updaterPrefs = [
            FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Google/GoogleUpdater/prefs.json"),
            URL(filePath: "/Library/Application Support/Google/GoogleUpdater/prefs.json"),
        ]

        /// What Google's updater keeps for the app, from the first prefs that list it: its channel,
        /// which wins over the bundle's as the updater may have moved it, cohort and brand.
        static func stored(product: String, prefs: [URL] = updaterPrefs) -> (channel: String?, cohort: String?, brand: String?) {
            for url in prefs {
                guard let data = try? Data(contentsOf: url),
                    let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    let apps = (json["updateclientdata"] as? [String: Any])?["apps"] as? [String: Any],
                    let app = apps[product.lowercased()] as? [String: Any]
                else { continue }
                return (app["ap"] as? String, app["cohort"] as? String, app["bc"] as? String)
            }
            return (nil, nil, nil)
        }
    }

    /// Asks Google's update service, as its updater does, whether there's a release newer than the
    /// one installed. The answer follows the service's staged rollouts, so it's what the app itself
    /// would be offered now.
    static func googleUpdateStatus(_ google: GoogleUpdate, installed: String?, fetch: Fetch) async -> Status {
        guard let installed else { return .unknown("No version in the app") }
        guard let data = try? await fetch(googleUpdateRequest(google, version: installed)),
            let latest = parseGoogleUpdate(data, installed: installed)
        else { return .unknown("Couldn't read its update service") }
        return compare(latest, with: installed, source: .googleUpdate)
    }

    static func googleUpdateRequest(
        _ google: GoogleUpdate, version: String,
        system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> URLRequest {
        #if arch(arm64)
            let arch = "arm64"
        #else
            let arch = "x64"
        #endif
        var app: [String: Any] = ["appid": google.product, "version": version, "updatecheck": [String: Any]()]
        app["ap"] = google.channel
        app["cohort"] = google.cohort
        app["brand"] = google.brand
        let body: [String: Any] = [
            "request": [
                "protocol": "3.1",
                // Without the formats it can install, the service offers nothing.
                "acceptformat": "crx3,download,puff,run",
                "arch": arch,
                "os": [
                    "platform": "Mac OS X", "arch": arch,
                    "version": "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
                ],
                "app": [app],
            ]
        ]
        // Chrome names the service's root and Brave its JSON address.
        let server = google.server.lastPathComponent == "json" ? google.server : google.server.appending(path: "json")
        var request = URLRequest(url: server)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// The newest version: the one offered, or the installed one when there's no update; nil when
    /// the answer can't be read.
    static func parseGoogleUpdate(_ data: Data, installed: String) -> String? {
        // The JSON follows a line guarding against it being run as a script.
        var body = data
        if body.starts(with: Data(")]}'".utf8)) { body = body.drop { $0 != UInt8(ascii: "\n") } }
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
            let app = ((json["response"] as? [String: Any])?["app"] as? [[String: Any]])?.first,
            let check = app["updatecheck"] as? [String: Any]
        else { return nil }
        switch check["status"] as? String {
        case "noupdate": return installed
        case "ok": return (check["manifest"] as? [String: Any])?["version"] as? String
        default: return nil
        }
    }

    // MARK: VS Code

    /// What VS Code, and apps built from it, name in their product.json to update from.
    struct VSCodeUpdate: Equatable, Sendable {
        let server: URL
        /// Its channel, such as "stable" or "insider".
        let quality: String
        /// The build installed, which the service compares.
        let commit: String
    }

    /// Asks the service, as VS Code does, for a release newer than the build installed.
    static func vsCodeUpdateStatus(_ vsCode: VSCodeUpdate, installed: String?, fetch: Fetch) async -> Status {
        await jsonServiceStatus(vsCodeUpdateURL(vsCode), installed: installed, source: .vsCodeUpdate, fetch: fetch) {
            parseVSCodeUpdate($0, installed: $1)
        }
    }

    /// Asks an update service that answers 204, with nothing, when there's no update, and otherwise
    /// with JSON `parse` reads the newest version from.
    private static func jsonServiceStatus(
        _ url: URL, installed: String?, source: Source, fetch: Fetch, parse: (Data, String) -> String?
    ) async -> Status {
        guard let installed else { return .unknown("No version in the app") }
        let data: Data?
        do {
            data = try await fetch(URLRequest(url: url))
        } catch URLError.zeroByteResource {
            data = Data()
        } catch {
            data = nil
        }
        guard let data, let latest = parse(data, installed) else { return .unknown("Couldn't read its update service") }
        return compare(latest, with: installed, source: source)
    }

    static func vsCodeUpdateURL(_ vsCode: VSCodeUpdate) -> URL {
        #if arch(arm64)
            let platform = "darwin-arm64"
        #else
            let platform = "darwin"
        #endif
        return vsCode.server.appending(path: "api/update/\(platform)/\(vsCode.quality)/\(vsCode.commit)")
    }

    /// The newest version: the one offered, or the installed one when the service answers with
    /// nothing, as it does when there's no update; nil when the answer can't be read.
    static func parseVSCodeUpdate(_ data: Data, installed: String) -> String? {
        if data.isEmpty { return installed }
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (json?["productVersion"] ?? json?["name"]) as? String
    }

    // MARK: IntelliJ

    /// What an IDE built on IntelliJ names in its product-info.json. Its version people see, such
    /// as Android Studio's 2026.2, is too coarse to compare, so its build is what's compared, as
    /// the IDE itself does.
    struct IntelliJUpdate: Equatable, Sendable {
        /// The list of releases, which the IDE names only inside its code, so it's picked by vendor.
        let list: URL
        /// Its product code, such as AI for Android Studio or IU for IntelliJ IDEA.
        let product: String
        let build: String

        static let lists = [
            "Google": URL(string: "https://dl.google.com/android/studio/patches/updates.xml")!,
            "JetBrains": URL(string: "https://www.jetbrains.com/updates/updates.xml")!,
        ]
    }

    /// A channel in an IntelliJ update list, such as release or eap, and its builds.
    struct IntelliJChannel: Equatable, Sendable {
        let status: String
        var builds: [IntelliJBuild]
    }

    /// A release in an IntelliJ update list.
    struct IntelliJBuild: Equatable, Sendable {
        /// Its build, without the product code some lists put first.
        let build: String
        /// Its version as people see it, such as "2026.2.2 Patch 1".
        let version: String
    }

    /// IntelliJ's channels, least to most stable. An IDE on one is offered builds from it and from
    /// every channel more stable than it, as the IDE itself does.
    static let intelliJChannels = ["eap", "milestone", "beta", "release"]

    /// Asks the IDE's list of releases for a build newer than the one installed, on the channel the
    /// installed build came from and the more stable ones; nil when the list doesn't have the IDE,
    /// so Homebrew's list can still be asked.
    static func intelliJUpdateStatus(_ ide: IntelliJUpdate, installed: String?, fetch: Fetch) async -> Status? {
        guard let data = try? await fetch(URLRequest(url: ide.list)) else { return .unknown("Couldn't read its update service") }
        let products = parseIntelliJUpdates(data)
        guard !products.isEmpty else { return .unknown("Couldn't read its update service") }
        guard let channels = products[ide.product.uppercased()] else { return nil }
        func rank(_ channel: IntelliJChannel) -> Int? { intelliJChannels.firstIndex(of: channel.status) }
        let release = intelliJChannels.count - 1
        let listed = channels.compactMap { channel in
            channel.builds.first { isBuild(ide.build, listedAs: $0.build) }.map { (channel, $0) }
        }
        // A build listed in several channels is taken as the most stable one's. One no longer
        // listed is a preview when it's newer than every release, and a release otherwise.
        let own: Int
        if let most = listed.compactMap({ rank($0.0) }).max() {
            own = most
        } else {
            let newestRelease = channels.filter { rank($0) == release }.flatMap(\.builds).map(\.build)
                .max { compareVersions($0, $1) == .orderedAscending }
            own = newestRelease.map { compareVersions(ide.build, $0) == .orderedDescending } == true ? 0 : release
        }
        let current = listed.first?.1.version ?? installed ?? ide.build
        let newest = channels.filter { rank($0).map { $0 >= own } ?? false }
            .flatMap(\.builds)
            .max { compareVersions($0.build, $1.build) == .orderedAscending }
        guard let newest, compareVersions(newest.build, ide.build) == .orderedDescending else {
            return .upToDate(Found(source: .intelliJUpdate, latest: current, installed: current))
        }
        return .available(Found(source: .intelliJUpdate, latest: newest.version, installed: current))
    }

    /// A build without the product code some lists and IDEs put first, such as the AI in AI-262.10968.63.
    static func intelliJBuild(_ number: String) -> String {
        guard let dash = number.firstIndex(of: "-"), !number[..<dash].isEmpty, number[..<dash].allSatisfy(\.isLetter)
        else { return number }
        return String(number[number.index(after: dash)...])
    }

    /// Whether an installed build is a listed one, which some lists give without its last part,
    /// such as 231.9423 for 231.9423.10.
    static func isBuild(_ installed: String, listedAs listed: String) -> Bool {
        installed == listed || installed.hasPrefix(listed + ".")
    }

    /// Each product's channels, by each of its codes uppercased; nothing when the list can't be read.
    static func parseIntelliJUpdates(_ data: Data) -> [String: [IntelliJChannel]] {
        let parser = XMLParser(data: data)
        let reader = IntelliJReader()
        parser.delegate = reader
        guard parser.parse() else { return [:] }
        var found: [String: [IntelliJChannel]] = [:]
        for product in reader.products {
            for code in product.codes { found[code.uppercased(), default: []] += product.channels }
        }
        return found
    }

    private final class IntelliJReader: NSObject, XMLParserDelegate {
        struct Product {
            var codes: [String] = []
            var channels: [IntelliJChannel] = []
        }

        var products: [Product] = []
        private var path: [String] = []
        private var text = ""

        func parser(
            _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String] = [:]
        ) {
            let parent = path.last
            path.append(name)
            text = ""
            switch (parent, name) {
            case ("products", "product"):
                products.append(Product())
            case ("product", "channel"):
                guard !products.isEmpty else { return }
                products[products.count - 1].channels.append(IntelliJChannel(status: attributes["status"]?.lowercased() ?? "", builds: []))
            case ("channel", "build"):
                guard let number = attributes["fullNumber"] ?? attributes["number"], let version = attributes["version"],
                    let product = products.indices.last, let channel = products[product].channels.indices.last
                else { return }
                // The version after its code name, as in "Rabbit 2 | 2026.2.2".
                let build = intelliJBuild(number)
                let shown = version.split(separator: "|").last?.trimmingCharacters(in: .whitespaces) ?? version
                products[product].channels[channel].builds.append(IntelliJBuild(build: build, version: shown))
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            path.removeLast()
            if name == "code", path.last == "product", !products.isEmpty {
                let code = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !code.isEmpty { products[products.count - 1].codes.append(code) }
            }
        }
    }

    // MARK: Squirrel

    /// Apps whose updater asks a Squirrel service the bundle doesn't name, by bundle ID lowercased,
    /// with the address it asks: {version} and {os} are filled in. A new one is one more line.
    static let squirrelFeeds = [
        // Its stable channel answers alike for every device, so the app's own ID isn't sent.
        "com.anthropic.claudefordesktop":
            "https://api.anthropic.com/api/desktop/darwin/universal/squirrel/update?device_id=0&version={version}&os_version={os}"
    ]

    static func squirrelFeedURL(
        bundleID: String, version: String, system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> URL? {
        guard let template = squirrelFeeds[bundleID.lowercased()],
            let version = version.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: ".-")))
        else { return nil }
        let os = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        return URL(string: template.replacing("{version}", with: version).replacing("{os}", with: os))
    }

    /// Asks the service, as the app's updater does, for its current release.
    static func squirrelFeedStatus(_ feed: URL, installed: String?, fetch: Fetch) async -> Status {
        await jsonServiceStatus(feed, installed: installed, source: .squirrelFeed, fetch: fetch) {
            parseSquirrelFeed($0, installed: $1)
        }
    }

    /// The newest version from a Squirrel service: the current release when it answers with its
    /// list, or the update offered, whose name can lead with the app's ("Claude 5.12000.0"); the
    /// installed version when it answers with nothing; nil when the answer can't be read.
    static func parseSquirrelFeed(_ data: Data, installed: String) -> String? {
        if data.isEmpty { return installed }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let current = json["currentRelease"] as? String ?? json["version"] as? String { return current }
        return (json["name"] as? String)?.split(separator: " ").last.map(String.init)
    }

    // MARK: Homebrew

    static let caskCatalogURL = URL(string: "https://formulae.brew.sh/api/cask.json")!

    /// Homebrew's public list of casks; nothing when it can't be read.
    static func caskCatalog(fetch: Fetch) async -> [String: Cask] {
        guard let data = try? await fetch(URLRequest(url: caskCatalogURL)) else { return [:] }
        return parseCasks(data, skippingDisabled: true)
    }

    /// Where Homebrew puts `brew` on Apple silicon and Intel Macs.
    static func findBrew() -> String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The installed casks, as Homebrew last downloaded their list; nothing when brew isn't there
    /// or fails.
    static func installedCasks(brew: String) async -> [String: Cask] {
        var environment = ProcessInfo.processInfo.environment
        environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        guard
            let output = try? await Command.run(
                brew, ["info", "--cask", "--installed", "--json=v2"], environment: environment, timeout: .seconds(60)),
            output.status == 0
        else { return [:] }
        return parseCasks(Data(output.stdout.utf8))
    }

    /// Casks by the apps they install, from `brew info --json=v2` or Homebrew's public list. A
    /// cask's version can carry a build after a comma, which is left off; "latest" casks have no
    /// version to compare, and disabled ones in the public list are no longer kept current. When several casks install
    /// the same app, the main one wins (see isMain).
    static func parseCasks(_ data: Data, skippingDisabled: Bool = false) -> [String: Cask] {
        let json = try? JSONSerialization.jsonObject(with: data)
        guard let casks = (json as? [String: Any])?["casks"] as? [[String: Any]] ?? json as? [[String: Any]] else { return [:] }
        var found: [String: Cask] = [:]
        for cask in casks where !(skippingDisabled && cask["disabled"] as? Bool == true) {
            guard let token = cask["token"] as? String, let full = cask["version"] as? String, full != "latest",
                let version = full.split(separator: ",").first.map(String.init)
            else { continue }
            let installed = (cask["installed"] as? String)?.split(separator: ",").first.map(String.init)
            for artifact in cask["artifacts"] as? [[String: Any]] ?? [] {
                // ["Foo.app"], or ["Foo.app", {"target": "Bar.app"}] when it's installed renamed.
                guard let app = artifact["app"] as? [Any], let source = app.first as? String else { continue }
                let target = app.dropFirst().compactMap { ($0 as? [String: Any])?["target"] as? String }.first ?? source
                let name = (target as NSString).lastPathComponent.lowercased()
                if let other = found[name], isMain(other.token, over: token) { continue }
                found[name] = Cask(token: token, version: version, installed: installed)
            }
        }
        return found
    }

    /// Whether one cask of an app is its main one over another: not a variant such as ghostty@tip,
    /// then the shorter token, as zoom is over zoom-for-it-admins.
    private static func isMain(_ token: String, over other: String) -> Bool {
        (token.contains("@") ? 1 : 0, token.count, token) < (other.contains("@") ? 1 : 0, other.count, other)
    }

    // MARK: Sparkle feeds

    /// Reads the app's appcast and compares its newest build with the one installed.
    static func feedStatus(_ feed: URL, build: String?, installed: String?, fetch: Fetch) async -> Status {
        guard let data = try? await fetch(URLRequest(url: feed)) else { return .unknown("Couldn't read its update feed") }
        guard let newest = newestItem(inAppcast: data) else { return .unknown("Its update feed lists no versions") }
        guard let build else { return .unknown("No version in the app") }
        let found = Found(source: .feed, latest: newest.shortVersion ?? newest.version, installed: installed)
        return compareVersions(newest.version, build) == .orderedDescending ? .available(found) : .upToDate(found)
    }

    struct AppcastItem: Equatable {
        let version: String
        let shortVersion: String?
    }

    /// The newest release in a Sparkle appcast that this Mac can run: items for other systems, in
    /// beta channels or needing a newer macOS are skipped.
    static func newestItem(
        inAppcast data: Data, system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> AppcastItem? {
        let parser = XMLParser(data: data)
        let reader = AppcastReader()
        parser.delegate = reader
        parser.shouldProcessNamespaces = false
        guard parser.parse() else { return nil }
        let running = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        return reader.items
            .filter { item in
                item.channel == nil && (item.os == nil || item.os == "macos")
                    && item.minimumSystem.map { compareVersions($0, running) != .orderedDescending } ?? true
            }
            .compactMap { item in item.version.map { AppcastItem(version: $0, shortVersion: item.shortVersion) } }
            .max { compareVersions($0.version, $1.version) == .orderedAscending }
    }

    /// Reads each `<item>`'s version from its own elements or its main enclosure, leaving out the
    /// enclosures of delta updates.
    private final class AppcastReader: NSObject, XMLParserDelegate {
        struct Item {
            var version: String?
            var shortVersion: String?
            var minimumSystem: String?
            var channel: String?
            var os: String?
        }

        var items: [Item] = []
        private var item: Item?
        private var path: [String] = []
        private var text = ""

        func parser(
            _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String] = [:]
        ) {
            path.append(name)
            text = ""
            if name == "item" {
                item = Item()
            } else if name == "enclosure", path.dropLast().last == "item", var current = item {
                current.version = current.version ?? attributes["sparkle:version"]
                current.shortVersion = current.shortVersion ?? attributes["sparkle:shortVersionString"]
                current.os = attributes["sparkle:os"]?.lowercased()
                item = current
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            defer { path.removeLast() }
            if name == "item" {
                if let item { items.append(item) }
                item = nil
                return
            }
            // Only the item's own elements, not ones inside its deltas.
            guard item != nil, path.dropLast().last == "item" else { return }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            switch name {
            case "sparkle:version": item?.version = value
            case "sparkle:shortVersionString": item?.shortVersion = value
            case "sparkle:minimumSystemVersion": item?.minimumSystem = value
            case "sparkle:channel": item?.channel = value
            default: break
            }
        }
    }

    // MARK: Versions

    /// Compares versions as Sparkle does: numbers by value, letters as text, a number above
    /// letters, so 1.10 > 1.9 and 1.0 > 1.0b2, and a longer version above a shorter one unless
    /// what follows is letters, so 1.0.1 > 1.0 > 1.0rc.
    /// `ignoringTrailingZeros` makes 3.2.0 equal 3.2, as for versions people see; builds keep them.
    static func compareVersions(_ a: String, _ b: String, ignoringTrailingZeros: Bool = false) -> ComparisonResult {
        var left = parts(a)
        var right = parts(b)
        if ignoringTrailingZeros {
            while left.last == .number("0") { left.removeLast() }
            while right.last == .number("0") { right.removeLast() }
        }
        for (x, y) in zip(left, right) {
            switch (x, y) {
            // Digits without leading zeros: the longer is larger, so any length compares.
            case (.number(let x), .number(let y)) where x != y:
                return (x.count, x) < (y.count, y) ? .orderedAscending : .orderedDescending
            case (.text(let x), .text(let y)) where x != y: return x < y ? .orderedAscending : .orderedDescending
            case (.number, .text): return .orderedDescending
            case (.text, .number): return .orderedAscending
            default: continue
            }
        }
        guard left.count != right.count else { return .orderedSame }
        let longerIsLeft = left.count > right.count
        let next = longerIsLeft ? left[right.count] : right[left.count]
        let longerIsNewer: Bool
        if case .number = next { longerIsNewer = true } else { longerIsNewer = false }
        return longerIsLeft == longerIsNewer ? .orderedDescending : .orderedAscending
    }

    private enum Part: Equatable {
        case number(String)
        case text(String)
    }

    /// Runs of digits and of letters; anything else separates them.
    private static func parts(_ version: String) -> [Part] {
        var parts: [Part] = []
        var current = ""
        func flush() {
            guard !current.isEmpty else { return }
            if current.first?.isNumber == true {
                let digits = current.drop { $0 == "0" }
                parts.append(.number(digits.isEmpty ? "0" : String(digits)))
            } else {
                parts.append(.text(current.lowercased()))
            }
            current = ""
        }
        for character in version {
            if character.isNumber, character.isASCII {
                if let last = current.last, !last.isNumber { flush() }
                current.append(character)
            } else if character.isLetter {
                if let last = current.last, last.isNumber { flush() }
                current.append(character)
            } else {
                flush()
            }
        }
        flush()
        return parts
    }
}

nonisolated extension AppUpdates.IntelliJUpdate {
    /// Read from an IDE's product-info.json; nil when its vendor's list of releases isn't known.
    init?(productInfo: URL) {
        guard let data = try? Data(contentsOf: productInfo),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let list = (json["productVendor"] as? String).flatMap({ Self.lists[$0] }),
            let product = json["productCode"] as? String, !product.isEmpty,
            let build = json["buildNumber"] as? String, !build.isEmpty
        else { return nil }
        self.init(list: list, product: product, build: AppUpdates.intelliJBuild(build))
    }
}

nonisolated extension AppUpdates.VSCodeUpdate {
    /// Read from an app's product.json; nil when it doesn't name an https update service.
    init?(product: URL) {
        guard let data = try? Data(contentsOf: product),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let server = (json["updateUrl"] as? String).flatMap(URL.init(string:)), server.scheme?.lowercased() == "https",
            let quality = json["quality"] as? String, let commit = json["commit"] as? String
        else { return nil }
        self.init(server: server, quality: quality, commit: commit)
    }
}
