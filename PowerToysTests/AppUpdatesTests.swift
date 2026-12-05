import Foundation
import SQLite3
import Testing

@testable import PowerToys

struct AppUpdatesTests {
    private func app(_ name: String, id: String, appStore: Bool = false) -> InstalledApp {
        InstalledApp(
            url: URL(filePath: "/Applications/\(name).app"), bundleID: id, name: name, version: "1.0", isAppStore: appStore)
    }

    private let feedURL = URL(string: "https://example.com/appcast.xml")!

    private func appcast(_ items: String) -> Data {
        Data(
            """
            <?xml version="1.0"?>
            <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0"><channel>
            \(items)
            </channel></rss>
            """.utf8)
    }

    // MARK: Versions

    @Test(arguments: [
        ("1.10", "1.9", ComparisonResult.orderedDescending),
        ("1.0", "1.0", .orderedSame),
        ("1.0.1", "1.0", .orderedDescending),
        ("1.0", "1.0b2", .orderedDescending),
        ("1.0b3", "1.0b2", .orderedDescending),
        ("1.0rc1", "1.0", .orderedAscending),
        ("2026.10.4", "2026.9.30", .orderedDescending),
        ("183", "182", .orderedDescending),
        ("v2.0", "V2.0", .orderedSame),
        // Longer than Int holds.
        ("202410151230451234568", "202410151230451234567", .orderedDescending),
        ("202410151230451234567", "1500", .orderedDescending),
        ("1.05", "1.5", .orderedSame),
    ])
    func comparesVersionsLikeSparkle(a: String, b: String, expected: ComparisonResult) {
        #expect(AppUpdates.compareVersions(a, b) == expected)
    }

    @Test func versionsPeopleSeeIgnoreTrailingZeros() {
        #expect(AppUpdates.compareVersions("3.2.0", "3.2", ignoringTrailingZeros: true) == .orderedSame)
        #expect(AppUpdates.compareVersions("3.2.0.1", "3.2", ignoringTrailingZeros: true) == .orderedDescending)
        #expect(AppUpdates.compareVersions("3.2.0", "3.2") == .orderedDescending)
    }

    @Test func theAppStoreCountsAsCheckingForAWeek() {
        let now = Date.now
        #expect(AppUpdates.isRecent(now.addingTimeInterval(-24 * 60 * 60), now: now))
        #expect(!AppUpdates.isRecent(now.addingTimeInterval(-8 * 24 * 60 * 60), now: now))
        #expect(!AppUpdates.isRecent(nil, now: now))
    }

    // MARK: Appcasts

    @Test func picksTheNewestReleaseThisMacCanRun() throws {
        let data = appcast(
            """
            <item><sparkle:version>180</sparkle:version><sparkle:shortVersionString>1.5.0</sparkle:shortVersionString>
              <enclosure url="https://x/a.dmg"/></item>
            <item><sparkle:version>183</sparkle:version><sparkle:shortVersionString>1.5.1</sparkle:shortVersionString>
              <sparkle:deltas><enclosure url="https://x/d" sparkle:version="999" sparkle:deltaFrom="180"/></sparkle:deltas>
              <enclosure url="https://x/b.dmg"/></item>
            <item><sparkle:version>190</sparkle:version><sparkle:channel>beta</sparkle:channel></item>
            <item><sparkle:version>191</sparkle:version><sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion></item>
            <item><enclosure url="https://x/w.exe" sparkle:version="200" sparkle:os="windows"/></item>
            """)
        let newest = try #require(
            AppUpdates.newestItem(inAppcast: data, system: OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)))
        #expect(newest == .init(version: "183", shortVersion: "1.5.1"))
    }

    @Test func readsVersionsFromOlderEnclosureAttributes() {
        let data = appcast(
            """
            <item><enclosure url="https://x/a.zip" sparkle:version="42" sparkle:shortVersionString="4.2"/></item>
            """)
        #expect(AppUpdates.newestItem(inAppcast: data) == .init(version: "42", shortVersion: "4.2"))
    }

    @Test func emptyOrBrokenFeedsHaveNoRelease() {
        #expect(AppUpdates.newestItem(inAppcast: appcast("")) == nil)
        #expect(AppUpdates.newestItem(inAppcast: Data("not xml".utf8)) == nil)
    }

    // MARK: App Store and Homebrew

    @Test func parsesAppStoreLookups() throws {
        let data = Data(
            """
            {"resultCount": 2, "results": [
              {"bundleId": "net.shinyfrog.bear", "version": "3.0.4", "trackViewUrl": "https://apps.apple.com/app/id1",
               "kind": "mac-software", "minimumOsVersion": "12.4"},
              {"bundleId": "net.whatsapp.WhatsApp", "version": "26.47.74", "trackViewUrl": "https://apps.apple.com/app/id2",
               "kind": "software", "minimumOsVersion": "15.5"},
              {"bundleId": "com.example.Plain", "version": "1.0", "trackViewUrl": "https://apps.apple.com/app/id3"},
              {"bundleId": "com.example.NoVersion"},
              {"bundleId": "net.shinyfrog.bear", "version": "4.0", "trackViewUrl": "https://apps.apple.com/app/id4", "kind": "software"}
            ]}
            """.utf8)
        let found = AppUpdates.parseAppStore(data)
        #expect(found.count == 3)
        #expect(
            found["net.shinyfrog.bear"]
                == .init(version: "3.0.4", page: URL(string: "https://apps.apple.com/app/id1")!, isMacOnly: true, minimumSystem: "12.4"))
        // One shared with iPhone and iPad gives their version and the macOS they need.
        #expect(found["net.whatsapp.whatsapp"]?.isMacOnly == false)
        // One that doesn't say what it's for is a Mac app's, as the lookup asks for those.
        #expect(found["com.example.plain"]?.isMacOnly == true)
        // A Mac app's own listing wins over one shared with iPhone and iPad, whichever comes first.
        #expect(found["net.shinyfrog.bear"]?.version == "3.0.4")
    }

    @Test func asksTheAppStoreFiftyAppsAtATime() async {
        let asked = AskedURLs()
        _ = await AppUpdates.appStoreVersions((0..<120).map { "com.example.\($0)" }, region: "IN") { request in
            await asked.add(request.url!)
            return Data(#"{"results": []}"#.utf8)
        }
        let urls = await asked.urls
        #expect(urls.count == 3)
        #expect(urls.allSatisfy { $0.query?.contains("country=in") == true })
    }

    @Test func remembersAppsTheAppStoreLookupCouldntBeAskedAbout() async {
        let ids = (0..<60).map { "com.example.App\($0)" }
        let listings = await AppUpdates.appStoreVersions(ids, region: "US") { request in
            guard request.url!.query!.contains("App0,") else { throw URLError(.notConnectedToInternet) }
            return Data(
                #"{"results": [{"bundleId": "com.example.App1", "version": "2.0", "trackViewUrl": "https://apps.apple.com/app/id1"}]}"#.utf8
            )
        }
        #expect(listings.found.keys.sorted() == ["com.example.app1"])
        #expect(listings.unreached == Set((50..<60).map { "com.example.app\($0)" }))
    }

    @Test func parsesCasksByTheAppsTheyInstall() {
        let data = Data(
            """
            {"casks": [
              {"token": "firefox", "version": "133.0", "installed": "132.0", "artifacts": [{"app": ["Firefox.app"]}]},
              {"token": "renamed", "version": "2.1,345", "artifacts": [{"app": ["Old.app", {"target": "New.app"}]}]},
              {"token": "nightly", "version": "latest", "artifacts": [{"app": ["Nightly.app"]}]},
              {"token": "cli", "version": "1.0", "artifacts": [{"binary": ["tool"]}]}
            ]}
            """.utf8)
        let casks = AppUpdates.parseCasks(data)
        #expect(casks.count == 2)
        #expect(casks["firefox.app"] == .init(token: "firefox", version: "133.0", installed: "132.0"))
        #expect(casks["new.app"]?.token == "renamed")
        #expect(casks["new.app"]?.version == "2.1")
    }

    @Test func parsesHomebrewsPublicListPreferringTheMainCask() {
        let data = Data(
            """
            [
              {"token": "ghostty@tip", "version": "18758,7117", "artifacts": [{"app": ["Ghostty.app"]}]},
              {"token": "ghostty", "version": "1.4.0", "artifacts": [{"app": ["Ghostty.app"]}]},
              {"token": "thunderbird", "version": "159.0", "artifacts": [{"app": ["Thunderbird.app"]}]},
              {"token": "thunderbird@esr", "version": "153.6.0esr", "artifacts": [{"app": ["Thunderbird.app"]}]},
              {"token": "zoom-for-it-admins", "version": "6.3.0", "artifacts": [{"app": ["zoom.us.app"]}]},
              {"token": "zoom", "version": "6.2.11", "artifacts": [{"app": ["zoom.us.app"]}]},
              {"token": "gone", "version": "1.0", "disabled": true, "artifacts": [{"app": ["Gone.app"]}]}
            ]
            """.utf8)
        let casks = AppUpdates.parseCasks(data, skippingDisabled: true)
        #expect(casks["ghostty.app"] == .init(token: "ghostty", version: "1.4.0"))
        #expect(casks["thunderbird.app"] == .init(token: "thunderbird", version: "159.0"))
        #expect(casks["zoom.us.app"]?.token == "zoom")
        #expect(casks["gone.app"] == nil)
        // A disabled cask Homebrew installed is still what Homebrew has.
        #expect(AppUpdates.parseCasks(data)["gone.app"]?.token == "gone")
    }

    // MARK: Status

    @Test func appStoreAppsAreComparedWithTheStore() async {
        let page = URL(string: "https://apps.apple.com/app/id1")!
        var catalog = AppUpdates.Catalog()
        catalog.appStore = { .init(found: ["com.example.bear": .init(version: "3.0.4", page: page)], unreached: ["com.example.away"]) }
        let bear = app("Bear", id: "com.example.Bear", appStore: true)
        let status = await AppUpdates.status(
            of: bear, info: .init(shortVersion: "3.0.3", build: "1", feed: nil), catalog: catalog, fetch: { _ in Data() })
        #expect(status == .available(.init(source: .appStore(page: page), latest: "3.0.4", installed: "3.0.3")))
        let missing = await AppUpdates.status(
            of: app("Gone", id: "com.example.Gone", appStore: true), info: .init(shortVersion: "1", build: "1", feed: nil),
            catalog: catalog, fetch: { _ in Data() })
        #expect(missing == .unknown("Not found in the App Store"))
        // Not known to be missing when the lookup couldn't be asked.
        let away = await AppUpdates.status(
            of: app("Away", id: "com.example.Away", appStore: true), info: .init(shortVersion: "1", build: "1", feed: nil),
            catalog: catalog, fetch: { _ in Data() })
        #expect(away == .unknown("Couldn't reach the App Store"))
    }

    @Test func readsTheAppStoresOwnUpdates() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "AppUpdatesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = root.appending(path: "storeSystem.db")
        #expect(AppUpdates.storeUpdates(database: database) == nil)

        var connection: OpaquePointer?
        #expect(sqlite3_open(database.path, &connection) == SQLITE_OK)
        defer { sqlite3_close(connection) }
        let item =
            #"{"attributes": {"url": "https://apps.apple.com/app/id1", "platformAttributes": {"osx": {"latestVersionInfo": {"versionDisplay": "2026.10.5"}}}}}"#
        let sql = """
            CREATE TABLE app_updates (pid INTEGER PRIMARY KEY, bundle_id TEXT, store_software_version_id INTEGER, store_item_data JSON);
            INSERT INTO app_updates (bundle_id, store_software_version_id, store_item_data)
              VALUES ('com.bitwarden.desktop', 894156683, '\(item)');
            INSERT INTO app_updates (bundle_id, store_software_version_id, store_item_data) VALUES ('net.whatsapp.WhatsApp', NULL, NULL);
            """
        #expect(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK)

        let updates = try #require(AppUpdates.storeUpdates(database: database))
        #expect(
            updates["com.bitwarden.desktop"]
                == .init(version: "2026.10.5", page: URL(string: "https://apps.apple.com/app/id1"), versionID: 894_156_683))
        #expect(updates["net.whatsapp.whatsapp"] == .init(version: nil, page: nil))
    }

    @Test func readsTheNewerAppStoresPendingUpdatesButNotInstalledOnes() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "AppUpdatesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = root.appending(path: "storeSystem.db")

        var connection: OpaquePointer?
        #expect(sqlite3_open(database.path, &connection) == SQLITE_OK)
        defer { sqlite3_close(connection) }
        let keynote =
            #"{"attributes": {"url": "https://apps.apple.com/app/id361285480", "platformAttributes": {"osx": {"latestVersionInfo": {"versionDisplay": "16.0"}}}}}"#
        let slack = #"{"attributes": {"platformAttributes": {"osx": {"latestVersionInfo": {"versionDisplay": "4.53.287"}}}}}"#
        let sql = """
            CREATE TABLE mapi_app_update (pid INTEGER PRIMARY KEY, bundle_id TEXT NOT NULL, install_date DATETIME, metadata BLOB, store_software_version_id INTEGER);
            INSERT INTO mapi_app_update (bundle_id, install_date, metadata, store_software_version_id)
              VALUES ('com.apple.Keynote', NULL, '\(keynote)', 892234522);
            INSERT INTO mapi_app_update (bundle_id, install_date, metadata, store_software_version_id)
              VALUES ('com.tinyspeck.slackmacgap', 816407357.65, '\(slack)', 894923142);
            """
        #expect(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK)

        // There's no app_updates table, and the installed Slack isn't an update.
        let updates = try #require(AppUpdates.storeUpdates(database: database))
        #expect(
            updates
                == [
                    "com.apple.keynote": .init(
                        version: "16.0", page: URL(string: "https://apps.apple.com/app/id361285480"), versionID: 892_234_522)
                ]
        )
    }

    @Test func storeUpdatesTakeTheMacsVersion() {
        let data = Data(
            #"{"attributes": {"platformAttributes": {"ios": {"latestVersionInfo": {"versionDisplay": "16.1"}}, "osx": {"latestVersionInfo": {"versionDisplay": "16.0"}}}}}"#
                .utf8)
        #expect(AppUpdates.parseStoreUpdate(data).version == "16.0")
        let flat = Data(#"{"versionDisplay": "2.0"}"#.utf8)
        #expect(AppUpdates.parseStoreUpdate(flat).version == "2.0")
        let macHasNone = Data(
            #"{"attributes": {"platformAttributes": {"ios": {"latestVersionInfo": {"versionDisplay": "16.1"}}, "osx": {"latestVersionInfo": {}}}}}"#
                .utf8)
        #expect(AppUpdates.parseStoreUpdate(macHasNone).version == nil)
        let iOSOnly = Data(#"{"attributes": {"platformAttributes": {"ios": {"latestVersionInfo": {"versionDisplay": "3.1"}}}}}"#.utf8)
        #expect(AppUpdates.parseStoreUpdate(iOSOnly).version == nil)
        let wrapped = Data(
            #"{"data": [{"attributes": {"platformAttributes": {"ios": {"latestVersionInfo": {"versionDisplay": "16.1"}}, "osx": {"latestVersionInfo": {"versionDisplay": "16.0"}}}}}]}"#
                .utf8)
        #expect(AppUpdates.parseStoreUpdate(wrapped).version == "16.0")
    }

    @Test func theAppStoresTablesTakeTheNewerReleaseAndFailTogether() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "AppUpdatesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = root.appending(path: "storeSystem.db")

        var connection: OpaquePointer?
        #expect(sqlite3_open(database.path, &connection) == SQLITE_OK)
        defer { sqlite3_close(connection) }
        let sql = """
            CREATE TABLE app_updates (pid INTEGER PRIMARY KEY, bundle_id TEXT, store_software_version_id INTEGER, store_item_data JSON);
            CREATE TABLE mapi_app_update (pid INTEGER PRIMARY KEY, bundle_id TEXT NOT NULL, install_date DATETIME, metadata BLOB, store_software_version_id INTEGER);
            INSERT INTO app_updates (bundle_id, store_software_version_id, store_item_data)
              VALUES ('com.example.Old', 890, NULL), ('com.example.Kept', 900, NULL), ('com.example.Tie', NULL, '{"versionDisplay": "1"}');
            INSERT INTO mapi_app_update (bundle_id, store_software_version_id, metadata)
              VALUES ('com.example.Old', 894, NULL), ('com.example.Kept', 800, NULL), ('com.example.Tie', NULL, '{"versionDisplay": "2"}');
            """
        #expect(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK)
        let updates = try #require(AppUpdates.storeUpdates(database: database))
        #expect(updates["com.example.old"]?.versionID == 894)
        #expect(updates["com.example.kept"]?.versionID == 900)
        #expect(updates["com.example.tie"]?.version == "2")

        // A table that's there but can't be read leaves the whole list unknown.
        let broken = "DROP TABLE mapi_app_update; CREATE TABLE mapi_app_update (pid INTEGER PRIMARY KEY, bundle_id TEXT);"
        #expect(sqlite3_exec(connection, broken, nil, nil, nil) == SQLITE_OK)
        #expect(AppUpdates.storeUpdates(database: database) == nil)
    }

    @Test func theAppStoresOwnListDecidesOverItsListing() async {
        let page = URL(string: "https://apps.apple.com/app/id1")!
        var catalog = AppUpdates.Catalog()
        catalog.storeUpdates = [
            "com.bitwarden.desktop": .init(version: "2026.10.4", page: page, versionID: 2),
            "net.whatsapp.whatsapp": .init(version: "26.1", page: page, versionID: 7),
            "com.tinyspeck.slackmacgap": .init(version: "4.52", page: page, versionID: 5),
        ]
        // The listing says newer, but it can be hours old, and the App Store doesn't offer it.
        catalog.appStore = { .init(found: ["com.apple.keynote": .init(version: "15.4.2", page: page)]) }
        func status(_ id: String, _ info: AppUpdates.AppInfo) async -> AppUpdates.Status {
            await AppUpdates.status(of: app(id, id: id, appStore: true), info: info, catalog: catalog, fetch: { _ in Data() })
        }
        // A new build with the same version is still an update.
        let bitwarden = await status("com.bitwarden.desktop", .init(shortVersion: "2026.10.4", build: "1", feed: nil, storeVersionID: 1))
        #expect(bitwarden == .available(.init(source: .appStore(page: page), latest: "2026.10.4", installed: "2026.10.4")))
        // Listed, but that release is what's installed.
        let whatsapp = await status("net.whatsapp.WhatsApp", .init(shortVersion: "26.1", build: "1", feed: nil, storeVersionID: 7))
        #expect(isUpToDate(whatsapp))
        // Listed, but older than the release installed since.
        let slack = await status("com.tinyspeck.slackmacgap", .init(shortVersion: "4.53", build: "1", feed: nil, storeVersionID: 6))
        #expect(isUpToDate(slack))
        let keynote = await status("com.apple.Keynote", .init(shortVersion: "15.4", build: "1", feed: nil))
        #expect(isUpToDate(keynote))

        // Without a recent App Store check, as when signed out, an empty list says nothing, and
        // nor does the lookup while there's a list.
        catalog.storeUpdates = [:]
        catalog.storeListIsStale = true
        #expect(
            await status("com.apple.Keynote", .init(shortVersion: "15.4", build: "1", feed: nil)) == .unknown(AppUpdates.storeNotChecking))
        // Without a list at all, the lookup does.
        catalog.storeUpdates = nil
        catalog.storeListIsStale = false
        #expect(
            await status("com.apple.Keynote", .init(shortVersion: "15.4", build: "1", feed: nil))
                == .available(.init(source: .appStore(page: page), latest: "15.4.2", installed: "15.4")))
    }

    @Test func saysWhyAnAppStoreAppsReleaseIsntKnown() async {
        let page = URL(string: "https://apps.apple.com/app/id1")!
        var catalog = AppUpdates.Catalog()
        catalog.system = "14.6"
        catalog.appStore = {
            .init(found: [
                "com.example.shared": .init(version: "2.0", page: page, isMacOnly: false),
                "com.example.new": .init(version: "2.0", page: page, minimumSystem: "15.0"),
            ])
        }
        let info = AppUpdates.AppInfo(shortVersion: "1.0", build: "1", feed: nil)
        func status(_ id: String) async -> AppUpdates.Status {
            await AppUpdates.status(of: app(id, id: id, appStore: true), info: info, catalog: catalog) { _ in Data() }
        }
        // Without the App Store's own list to go by.
        #expect(await status("com.example.shared") == .unknown("Couldn't read its Mac release in the App Store"))
        #expect(await status("com.example.new") == .unknown("Its latest release needs macOS 15.0"))
        #expect(await status("com.example.gone") == .unknown("Not found in the App Store"))
        // With it, what it offers this Mac is what there is.
        catalog.storeUpdates = [:]
        #expect(isUpToDate(await status("com.example.new")))
    }

    /// A Mac app's page in the App Store, as it's laid out, with `mac` its line under Compatibility.
    private func macPage(version: String, label: String? = nil, system: String = "macOS 12.1 or later", mac: String? = nil) -> Data {
        let label = label ?? "Version \(version)"
        let lines = [#"**iPhone**\nRequires iOS 15.5 or later."#] + (mac.map { [#"**Mac**\n"# + $0] } ?? [])
        let compatibility = lines.map { #"{"linkableText": {"styledText": {"rawText": "\#($0)"}}}"# }.joined(separator: ", ")
        return Data(
            """
            <html><div data-testid="serialized-server-data"></div>\
            <script type="application/json" id="serialized-server-data">\
            {"data": [{"a": {"shelfMapping": {"related": {"items": []}}},\
            "data": {"aside": {"mostRecentVersion": {"items": [{"primarySubtitle": "Version 99.0"}]}},\
            "shelfMapping": {"mostRecentVersion": {"items": [\
            {"primarySubtitle": "\(label)", "secondarySubtitle": "Fri Dec 04 2026 00:14:39 GMT+0000"}]},\
            "information": {"items": [{"$kind": "Annotation", "title": "Compatibility", "items": [\(compatibility)]}]}}}}]}\
            </script><script id=software-application type="application/ld+json">\
            {"@type": "SoftwareApplication", "operatingSystem": "\(system)"}</script></html>
            """.utf8)
    }

    @Test func readsTheMacsReleaseFromItsPage() {
        #expect(AppUpdates.parseMacPage(macPage(version: "26.47.73")) == .init(version: "26.47.73", minimumSystem: "12.1"))
        // In the region's own words.
        #expect(
            AppUpdates.parseMacPage(macPage(version: "3.0.7", label: "バージョン3.0.7", system: "macOS 12.4 以降"))
                == .init(version: "3.0.7", minimumSystem: "12.4"))
        #expect(AppUpdates.parseMacPage(macPage(version: "", label: "3.0.7-es verzió"))?.version == "3.0.7")
        #expect(AppUpdates.parseMacPage(macPage(version: "", label: "Version 3.0.7 (1284)"))?.version == "3.0.7")
        #expect(AppUpdates.parseMacPage(macPage(version: "", label: "Version 12"))?.version == "12")
        // Only digits a version is written in, and only one number that could be it.
        #expect(AppUpdates.parseMacPage(macPage(version: "٢٦٫٤٧")) == nil)
        #expect(AppUpdates.parseMacPage(macPage(version: "", label: "Build 12 of 40")) == nil)
        #expect(AppUpdates.parseMacPage(macPage(version: "26.47.73", system: "Mac")) == .init(version: "26.47.73", minimumSystem: nil))
        // Named, or as older ones were called.
        #expect(AppUpdates.parseMacPage(macPage(version: "1.0", system: "macOS Sonoma 14.0 or later"))?.minimumSystem == "14.0")
        #expect(AppUpdates.parseMacPage(macPage(version: "1.0", system: "OS X 10.13 or later"))?.minimumSystem == "10.13")
        // The Mac's line under Compatibility, which says when it needs Apple silicon.
        let silicon = [
            "Requires macOS\u{a0}26.4 or later and a Mac with Apple\u{a0}M1\u{a0}chip or later.",
            "macOS\u{a0}26.4以降とApple\u{a0}M1以降のチップを搭載したMacが必要です。",
            "Erfordert macOS\u{a0}26.4 (oder neuer) und einen Mac mit Apple M1-Chip (oder neuer).",
        ]
        for line in silicon {
            #expect(
                AppUpdates.parseMacPage(macPage(version: "2.3", system: "Mac", mac: line))
                    == .init(version: "2.3", minimumSystem: "26.4", needsAppleSilicon: true))
        }
        #expect(
            AppUpdates.parseMacPage(macPage(version: "2.3", mac: "Requires macOS 12.1 or later."))
                == .init(version: "2.3", minimumSystem: "12.1", needsAppleSilicon: false))
        #expect(AppUpdates.parseMacPage(Data("<html>Not found</html>".utf8)) == nil)
        #expect(AppUpdates.parseMacPage(Data()) == nil)
        let page = URL(string: "https://apps.apple.com/in/app/whatsapp-messenger/id310633997?uo=4")!
        #expect(AppUpdates.macPage(of: page).absoluteString == "https://apps.apple.com/in/app/whatsapp-messenger/id310633997?platform=mac")
    }

    @Test func theMacsReleaseIsReadFromItsPageBeforeTheLookup() async {
        let page = URL(string: "https://apps.apple.com/app/id1")!
        let asked = AskedURLs()
        // A shared listing gives the iPhone's version; the Mac's page gives the Mac's.
        let shared = AppUpdates.StoreListing(version: "26.47.74", page: page, isMacOnly: false, minimumSystem: "15.5")
        let page26 = macPage(version: "26.47.73")
        let found = await AppUpdates.macRelease(of: shared) { request in
            await asked.add(request.url!)
            return page26
        }
        #expect(found == .init(version: "26.47.73", minimumSystem: "12.1"))
        #expect(await asked.urls.map(\.query) == ["platform=mac"])
        // Without the page, a shared listing says nothing, and a Mac app's own does, unless only
        // the page will do.
        let failing: AppUpdates.Fetch = { _ in throw URLError(.badServerResponse) }
        #expect(await AppUpdates.macRelease(of: shared, fetch: failing) == nil)
        let mac = AppUpdates.StoreListing(version: "3.0.7", page: page, minimumSystem: "12.4")
        #expect(await AppUpdates.macRelease(of: mac, fetch: failing) == .init(version: "3.0.7", minimumSystem: "12.4"))
        #expect(await AppUpdates.macRelease(of: mac, pageOnly: true, fetch: failing) == nil)
        // A page that doesn't say which macOS it needs goes by a Mac app's own listing.
        let unsaid = macPage(version: "3.0.8", system: "Mac")
        #expect(await AppUpdates.macRelease(of: mac) { _ in unsaid } == .init(version: "3.0.8", minimumSystem: "12.4"))
        // A release that needs a newer macOS, or Apple silicon, isn't one this Mac gets.
        func unmet(_ release: AppUpdates.MacRelease, _ system: String, appleSilicon: Bool = true) -> String? {
            AppUpdates.unmet(release, system: system, appleSilicon: appleSilicon)
        }
        #expect(unmet(.init(version: "3.0.7", minimumSystem: "12.4"), "27.2") == nil)
        #expect(unmet(.init(version: "3.0.7", minimumSystem: "12.4"), "12.4.0") == nil)
        #expect(unmet(.init(version: "3.0.7", minimumSystem: "12.4"), "12.3") == "Its latest release needs macOS 12.4")
        #expect(unmet(.init(version: "3.0.7", minimumSystem: nil), "11.0") == nil)
        let m1 = AppUpdates.MacRelease(version: "2.3", minimumSystem: "15.5", needsAppleSilicon: true)
        #expect(unmet(m1, "15.5") == nil)
        #expect(unmet(m1, "15.5", appleSilicon: false) == "Its latest release needs a Mac with Apple silicon")
    }

    @Test func aCurrentAppStoreListDecidesWhatThePageCantSay() async {
        let page = URL(string: "https://apps.apple.com/app/id1")!
        var catalog = AppUpdates.Catalog()
        catalog.system = "15.5"
        catalog.isAppleSilicon = false
        catalog.storeUpdates = [:]
        catalog.appStore = {
            .init(found: [
                "com.example.game": .init(version: "2.0", page: page),
                "com.example.shared": .init(version: "9.0", page: page, isMacOnly: false),
            ])
        }
        let info = AppUpdates.AppInfo(shortVersion: "1.0", build: "1", feed: nil)
        func status(_ id: String, info: AppUpdates.AppInfo = info, _ page: Data) async -> AppUpdates.Status {
            await AppUpdates.status(of: app(id, id: id, appStore: true), info: info, catalog: catalog) { _ in page }
        }
        // A release for Apple silicon isn't one an Intel Mac gets.
        let m1 = macPage(version: "2.0", mac: "Requires macOS 15.0 or later and a Mac with Apple M1 chip or later.")
        #expect(isUpToDate(await status("com.example.game", m1)))
        catalog.isAppleSilicon = true
        #expect(await status("com.example.game", m1) == .available(.init(source: .appStore(page: page), latest: "2.0", installed: "1.0")))
        // Nor is one whose page doesn't say what it needs, for an app shared with iPhone and iPad.
        #expect(isUpToDate(await status("com.example.shared", macPage(version: "2.0", system: "Mac"))))
        // An app without a version is as the list says.
        let unversioned = AppUpdates.AppInfo(shortVersion: nil, build: "1", feed: nil)
        #expect(isUpToDate(await status("com.example.game", info: unversioned, m1)))
        // Without the list, the page is all there is to go by.
        catalog.storeUpdates = nil
        catalog.isAppleSilicon = false
        #expect(await status("com.example.game", m1) == .unknown("Its latest release needs a Mac with Apple silicon"))
    }

    @Test func anUpdateTheAppStoreHasntFoundYetIsStillOne() async {
        let page = URL(string: "https://apps.apple.com/app/id310633997")!
        var catalog = AppUpdates.Catalog()
        catalog.system = "27.2"
        // The App Store last checked before this release, so its list doesn't have it.
        catalog.storeUpdates = [:]
        catalog.appStore = {
            .init(found: ["net.whatsapp.whatsapp": .init(version: "26.47.74", page: page, isMacOnly: false, minimumSystem: "15.5")])
        }
        let whatsapp = app("WhatsApp", id: "net.whatsapp.WhatsApp", appStore: true)
        let info = AppUpdates.AppInfo(shortVersion: "26.46.10", build: "1", feed: nil)
        let page26 = macPage(version: "26.47.73")
        let status = await AppUpdates.status(of: whatsapp, info: info, catalog: catalog) { _ in page26 }
        #expect(status == .available(.init(source: .appStore(page: page), latest: "26.47.73", installed: "26.46.10")))
        // Even while the App Store isn't checking.
        catalog.storeListIsStale = true
        let stale = await AppUpdates.status(of: whatsapp, info: info, catalog: catalog) { _ in page26 }
        #expect(stale == status)
        // Up to date once that release is installed, though the iPhone's is newer.
        let current = AppUpdates.AppInfo(shortVersion: "26.47.73", build: "1", feed: nil)
        #expect(isUpToDate(await AppUpdates.status(of: whatsapp, info: current, catalog: catalog) { _ in page26 }))
    }

    private func isUpToDate(_ status: AppUpdates.Status) -> Bool {
        if case .upToDate = status { true } else { false }
    }

    @Test func feedsCompareBuildsAndShowShortVersions() async {
        let data = appcast(
            "<item><sparkle:version>183</sparkle:version><sparkle:shortVersionString>1.5.1</sparkle:shortVersionString></item>")
        let iina = app("IINA", id: "com.colliderli.iina")
        let behind = await AppUpdates.status(
            of: iina, info: .init(shortVersion: "1.5.0", build: "180", feed: feedURL), catalog: .init(), fetch: { _ in data })
        #expect(behind == .available(.init(source: .feed, latest: "1.5.1", installed: "1.5.0")))
        let current = await AppUpdates.status(
            of: iina, info: .init(shortVersion: "1.5.1", build: "183", feed: feedURL), catalog: .init(), fetch: { _ in data })
        #expect(current == .upToDate(.init(source: .feed, latest: "1.5.1", installed: "1.5.1")))
    }

    @Test func aFeedThatFailsFallsBackToHomebrew() async {
        var catalog = AppUpdates.Catalog()
        catalog.casks = { ["firefox.app": .init(token: "firefox", version: "133.0")] }
        let firefox = app("Firefox", id: "org.mozilla.firefox")
        let status = await AppUpdates.status(
            of: firefox, info: .init(shortVersion: "132.0", build: "1", feed: feedURL), catalog: catalog,
            fetch: { _ in throw URLError(.notConnectedToInternet) })
        #expect(status == .available(.init(source: .homebrew(cask: "firefox"), latest: "133.0", installed: "132.0")))
        let other = await AppUpdates.status(
            of: app("Other", id: "com.example.Other"), info: .init(shortVersion: "1", build: "1", feed: feedURL),
            catalog: catalog, fetch: { _ in throw URLError(.notConnectedToInternet) })
        #expect(other == .unknown("Couldn't read its update feed"))
        let none = await AppUpdates.status(
            of: app("Other", id: "com.example.Other"), info: .init(shortVersion: "1", build: "1", feed: nil),
            catalog: catalog, fetch: { _ in Data() })
        #expect(none == .unknown(AppUpdates.noSource))
    }

    // MARK: Google Update

    private let chrome = AppUpdates.GoogleUpdate(
        product: "com.google.Chrome", server: URL(string: "https://tools.google.com/service/update2")!, channel: "universal")

    private func googleAnswer(_ check: String) -> Data {
        Data(
            """
            )]}'
            {"response":{"protocol":"3.1","app":[{"appid":"com.google.Chrome","status":"ok","updatecheck":\(check)}]}}
            """.utf8)
    }

    @Test func parsesGoogleUpdateAnswers() {
        func parse(_ data: Data) -> String? { AppUpdates.parseGoogleUpdate(data, installed: "157") }
        #expect(parse(googleAnswer(#"{"status":"ok","manifest":{"version":"158.0.1.2"}}"#)) == "158.0.1.2")
        #expect(parse(googleAnswer(#"{"status":"noupdate"}"#)) == "157")
        #expect(parse(googleAnswer(#"{"status":"error-unknownApplication"}"#)) == nil)
        #expect(parse(Data("<html>".utf8)) == nil)
    }

    @Test func readsGoogleUpdateKeysFromInfoPlist() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "AppUpdatesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func info(_ plist: [String: String]) throws -> AppUpdates.AppInfo {
            let app = root.appending(path: "\(UUID().uuidString).app")
            let contents = app.appending(path: "Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try (plist as NSDictionary).write(to: contents.appending(path: "Info.plist"))
            return AppUpdates.AppInfo(app)
        }
        let chrome = try info([
            "KSProductID": "com.google.Chrome", "KSUpdateURL": " https://tools.google.com/service/update2 ", "KSChannelID": "universal",
        ])
        // The channel and cohort can come from this Mac's own updater, so only the rest is compared.
        #expect(chrome.googleUpdate?.product == self.chrome.product)
        #expect(chrome.googleUpdate?.server == self.chrome.server)
        let noChannel = try info(["KSProductID": "com.brave.Browser", "KSUpdateURL": "https://updates.bravesoftware.com/json"])
        #expect(noChannel.googleUpdate?.channel == nil)
        #expect(try info(["KSProductID": "com.example", "KSUpdateURL": "http://example.com/update2"]).googleUpdate == nil)
        #expect(try info(["KSProductID": "com.example"]).googleUpdate == nil)
        #expect(try info(["KSUpdateURL": "https://example.com/update2"]).googleUpdate == nil)
    }

    @Test func asksGoogleUpdateForTheInstalledVersionOnItsChannel() throws {
        let request = AppUpdates.googleUpdateRequest(
            chrome, version: "157.0.8103.39", system: .init(majorVersion: 27, minorVersion: 2, patchVersion: 0))
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://tools.google.com/service/update2/json")
        let body = try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        let inner = try #require(body["request"] as? [String: Any])
        #expect(inner["acceptformat"] as? String != nil)
        let app = try #require((inner["app"] as? [[String: Any]])?.first)
        #expect(app["appid"] as? String == "com.google.Chrome")
        #expect(app["version"] as? String == "157.0.8103.39")
        #expect(app["ap"] as? String == "universal")
        #expect(app["cohort"] == nil)
        var grouped = chrome
        grouped.cohort = "1:1y5/23r:"
        grouped.brand = "GGRO"
        let groupedApp = try #require(
            ((try JSONSerialization.jsonObject(with: AppUpdates.googleUpdateRequest(grouped, version: "1").httpBody!) as? [String: Any])?[
                "request"] as? [String: Any])?["app"] as? [[String: Any]])
        #expect(groupedApp.first?["cohort"] as? String == "1:1y5/23r:")
        #expect(groupedApp.first?["brand"] as? String == "GGRO")
        let brave = AppUpdates.GoogleUpdate(
            product: "com.brave.Browser", server: URL(string: "https://updates.bravesoftware.com/prod/service/update2/json")!,
            channel: nil)
        let braveRequest = AppUpdates.googleUpdateRequest(brave, version: "1")
        #expect(braveRequest.url?.absoluteString == "https://updates.bravesoftware.com/prod/service/update2/json")
    }

    @Test func readsTheCohortGooglesUpdaterKeeps() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AppUpdatesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let prefs = folder.appending(path: "prefs.json")
        try Data(#"{"updateclientdata": {"apps": {"com.google.chrome": {"ap": "beta-arm64", "cohort": "1:1y5/23r:", "bc": "GGRO"}}}}"#.utf8)
            .write(to: prefs)
        let missing = folder.appending(path: "none.json")
        let stored = AppUpdates.GoogleUpdate.stored(product: "com.google.Chrome", prefs: [missing, prefs])
        #expect(stored.cohort == "1:1y5/23r:")
        #expect(stored.brand == "GGRO")
        #expect(stored.channel == "beta-arm64")
        #expect(AppUpdates.GoogleUpdate.stored(product: "com.brave.Browser", prefs: [prefs]).cohort == nil)
    }

    @Test func googleUpdateAppsAreCheckedWithTheService() async {
        let info = AppUpdates.AppInfo(shortVersion: "157.0.8103.39", build: "8103.39", feed: nil, googleUpdate: chrome)
        let browser = app("Google Chrome", id: "com.google.Chrome")
        let offered = googleAnswer(#"{"status":"ok","manifest":{"version":"157.0.8103.51"}}"#)
        let behind = await AppUpdates.status(of: browser, info: info, catalog: .init(), fetch: { _ in offered })
        #expect(behind == .available(.init(source: .googleUpdate, latest: "157.0.8103.51", installed: "157.0.8103.39")))
        let none = googleAnswer(#"{"status":"noupdate"}"#)
        let current = await AppUpdates.status(of: browser, info: info, catalog: .init(), fetch: { _ in none })
        #expect(current == .upToDate(.init(source: .googleUpdate, latest: "157.0.8103.39", installed: "157.0.8103.39")))
        // Unreachable, it falls back to Homebrew like a feed does.
        var catalog = AppUpdates.Catalog()
        catalog.casks = { ["google chrome.app": .init(token: "google-chrome", version: "158.0")] }
        let offline = await AppUpdates.status(
            of: browser, info: info, catalog: catalog, fetch: { _ in throw URLError(.notConnectedToInternet) })
        #expect(offline == .available(.init(source: .homebrew(cask: "google-chrome"), latest: "158.0", installed: "157.0.8103.39")))
        // A feed that fails still leaves the service to ask.
        let both = AppUpdates.AppInfo(shortVersion: "157.0.8103.39", build: "1", feed: feedURL, googleUpdate: chrome)
        let fallback = await AppUpdates.status(of: browser, info: both, catalog: .init()) { request in
            guard request.httpMethod == "POST" else { throw URLError(.badServerResponse) }
            return offered
        }
        #expect(fallback == .available(.init(source: .googleUpdate, latest: "157.0.8103.51", installed: "157.0.8103.39")))
    }

    // MARK: VS Code

    private let vsCode = AppUpdates.VSCodeUpdate(
        server: URL(string: "https://update.code.visualstudio.com")!, quality: "stable", commit: "c4453f8")

    @Test func readsVSCodesProductJSON() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "AppUpdatesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func update(_ product: [String: String]) throws -> AppUpdates.VSCodeUpdate? {
            let app = root.appending(path: "\(UUID().uuidString).app")
            let resources = app.appending(path: "Contents/Resources/app")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: product).write(to: resources.appending(path: "product.json"))
            return AppUpdates.AppInfo(app).vsCodeUpdate
        }
        #expect(try update(["updateUrl": "https://update.code.visualstudio.com", "quality": "stable", "commit": "c4453f8"]) == vsCode)
        #expect(try update(["updateUrl": "http://example.com", "quality": "stable", "commit": "1"]) == nil)
        #expect(try update(["quality": "stable", "commit": "1"]) == nil)
        #expect(AppUpdates.AppInfo(root.appending(path: "None.app")).vsCodeUpdate == nil)
    }

    @Test func vsCodeIsCheckedWithItsService() async {
        let url = AppUpdates.vsCodeUpdateURL(vsCode).absoluteString
        #expect(url.hasPrefix("https://update.code.visualstudio.com/api/update/darwin"))
        #expect(url.hasSuffix("/stable/c4453f8"))
        let info = AppUpdates.AppInfo(shortVersion: "1.145.2", build: "1.145.2", feed: nil, vsCodeUpdate: vsCode)
        let code = app("Visual Studio Code", id: "com.microsoft.VSCode")
        let offered = Data(#"{"name":"1.146.0","productVersion":"1.146.0","version":"abc"}"#.utf8)
        let behind = await AppUpdates.status(of: code, info: info, catalog: .init(), fetch: { _ in offered })
        #expect(behind == .available(.init(source: .vsCodeUpdate, latest: "1.146.0", installed: "1.145.2")))
        // The service answers 204, with nothing, when there's no update.
        let current = await AppUpdates.status(
            of: code, info: info, catalog: .init(), fetch: { _ in throw URLError(.zeroByteResource) })
        #expect(current == .upToDate(.init(source: .vsCodeUpdate, latest: "1.145.2", installed: "1.145.2")))
        let broken = await AppUpdates.status(of: code, info: info, catalog: .init(), fetch: { _ in Data("<html>".utf8) })
        #expect(broken == .unknown("Couldn't read its update service"))
    }

    // MARK: Sources

    @Test func eachSourceSaysHowToUpdate() {
        let page = URL(string: "https://apps.apple.com/app/id1")!
        #expect(AppUpdates.Source.appStore(page: page).update == .page(page, in: "the App Store"))
        #expect(AppUpdates.Source.appStore(page: page).update.help(for: "Notes") == "Open Notes in the App Store")
        #expect(AppUpdates.Source.feed.update.help(for: "Rectangle") == "Open Rectangle, then use its Check for Updates")
        #expect(AppUpdates.Source.googleUpdate.update.help(for: "Chrome") == "Open Chrome, then its About window to update")
        #expect(AppUpdates.Source.homebrew(cask: "firefox").update == .command("brew upgrade --cask firefox"))
        #expect(AppUpdates.Source.homebrew(cask: "firefox").update.help(for: "Firefox") == "Copy brew upgrade --cask firefox")
        #expect(AppUpdates.Source.homebrewCatalog(cask: "zed").update.help(for: "Zed") == "Open Zed to update it")
    }

    // MARK: IntelliJ

    private let studio = AppUpdates.IntelliJUpdate(
        list: AppUpdates.IntelliJUpdate.lists["Google"]!, product: "AI", build: "262.10968.63.2622.16730706")

    private let studioList = Data(
        """
        <?xml version='1.0' encoding='ASCII'?>
        <products>
          <product name="Android Studio">
            <code>AI</code>
            <channel id="AI-1-release" status="release">
              <build number="AI-262.10968.63.2622.16840690" version="Rabbit 2 | 2026.2.2 Patch 1">
                <message><![CDATA[<html><code>not a product</code></html>]]></message>
              </build>
              <build number="AI-262.10968.63.2622.16730706" version="Rabbit 2 | 2026.2.2"/>
            </channel>
            <channel id="AI-1-beta" status="beta">
              <build number="AI-262.10968.63.2623.16898116" version="Rabbit 3 | 2026.2.3 RC 1"/>
            </channel>
            <channel id="AI-1-eap" status="eap">
              <build number="AI-263.7307.200.2631.16910149" version="Stingray 1 | 2026.3.1 Canary 1"/>
              <build number="AI-262.10968.63.2623.16840739" version="Rabbit 3 | 2026.2.3 Canary 3"/>
            </channel>
          </product>
          <product name="IntelliJ IDEA">
            <code>IU</code>
            <code>IC</code>
            <channel id="IU-RELEASE" status="release">
              <build number="231.9423" fullNumber="231.9423.10" version="2023.1.5"/>
            </channel>
          </product>
        </products>
        """.utf8)

    @Test func readsIntelliJsProductInfo() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "AppUpdatesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func update(_ info: [String: String]) throws -> AppUpdates.IntelliJUpdate? {
            let app = root.appending(path: "\(UUID().uuidString).app")
            let resources = app.appending(path: "Contents/Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: info).write(to: resources.appending(path: "product-info.json"))
            return AppUpdates.AppInfo(app).intelliJUpdate
        }
        #expect(
            try update(["productVendor": "Google", "productCode": "AI", "buildNumber": "262.10968.63.2622.16730706"]) == studio)
        let idea = try update(["productVendor": "JetBrains", "productCode": "IU", "buildNumber": "231.9423.10"])
        #expect(idea?.list == AppUpdates.IntelliJUpdate.lists["JetBrains"])
        let prefixed = try update(["productVendor": "Google", "productCode": "AI", "buildNumber": "AI-262.10968.63.2622.16730706"])
        #expect(prefixed == studio)
        #expect(try update(["productVendor": "Someone", "productCode": "XX", "buildNumber": "1.2"]) == nil)
        #expect(try update(["productVendor": "Google", "productCode": "AI"]) == nil)
    }

    @Test func parsesIntelliJUpdateLists() {
        let products = AppUpdates.parseIntelliJUpdates(studioList)
        #expect(Set(products.keys) == ["AI", "IU", "IC"])
        #expect(products["AI"]?.map(\.status) == ["release", "beta", "eap"])
        #expect(
            products["AI"]?.first?.builds.first
                == AppUpdates.IntelliJBuild(build: "262.10968.63.2622.16840690", version: "2026.2.2 Patch 1"))
        // The full build when the list has it.
        #expect(products["IC"]?.first?.builds == [AppUpdates.IntelliJBuild(build: "231.9423.10", version: "2023.1.5")])
        #expect(AppUpdates.parseIntelliJUpdates(Data("<html>".utf8)).isEmpty)
    }

    /// Android Studio's version, 2026.2, is behind Homebrew's 2026.2.2.9 even when it's current.
    @Test func intelliJIDEsCompareBuildsOnTheirChannel() async {
        let android = app("Android Studio", id: "com.google.android.studio")
        func status(_ build: String) async -> AppUpdates.Status {
            let ide = AppUpdates.IntelliJUpdate(list: studio.list, product: "AI", build: build)
            let info = AppUpdates.AppInfo(shortVersion: "2026.2", build: "AI-\(build)", feed: nil, intelliJUpdate: ide)
            let catalog = AppUpdates.Catalog(caskCatalog: {
                ["android studio.app": .init(token: "android-studio", version: "2026.2.2.9")]
            })
            return await AppUpdates.status(of: android, info: info, catalog: catalog, fetch: { [studioList] _ in studioList })
        }
        #expect(
            await status("262.10968.63.2622.16730706")
                == .available(.init(source: .intelliJUpdate, latest: "2026.2.2 Patch 1", installed: "2026.2.2")))
        // Stable doesn't see the beta or preview builds.
        #expect(
            await status("262.10968.63.2622.16840690")
                == .upToDate(.init(source: .intelliJUpdate, latest: "2026.2.2 Patch 1", installed: "2026.2.2 Patch 1")))
        // A preview build sees newer previews, and a build not in the list falls back to the app's version.
        #expect(
            await status("262.10968.63.2623.16840739")
                == .available(.init(source: .intelliJUpdate, latest: "2026.3.1 Canary 1", installed: "2026.2.3 Canary 3")))
        #expect(
            await status("263.7307.200.2631.16952554")
                == .upToDate(.init(source: .intelliJUpdate, latest: "2026.2", installed: "2026.2")))
        // A preview sees betas too, as more stable channels are offered to less stable ones.
        let noNewerCanary = Data(
            String(decoding: studioList, as: UTF8.self).replacing(
                #"<build number="AI-263.7307.200.2631.16910149" version="Stingray 1 | 2026.3.1 Canary 1"/>"#, with: ""
            ).utf8)
        let canary = AppUpdates.IntelliJUpdate(list: studio.list, product: "AI", build: "262.10968.63.2623.16840739")
        #expect(
            await AppUpdates.intelliJUpdateStatus(canary, installed: "2026.2", fetch: { _ in noNewerCanary })
                == .available(.init(source: .intelliJUpdate, latest: "2026.2.3 RC 1", installed: "2026.2.3 Canary 3")))
        // A product the list doesn't have is left to Homebrew's list.
        let unlisted = AppUpdates.IntelliJUpdate(list: studio.list, product: "XX", build: "1.2")
        let unlistedInfo = AppUpdates.AppInfo(shortVersion: "2026.1", build: "XX-1.2", feed: nil, intelliJUpdate: unlisted)
        let estimate = await AppUpdates.status(
            of: app("Other IDE", id: "com.example.ide"), info: unlistedInfo,
            catalog: .init(caskCatalog: { ["other ide.app": .init(token: "other-ide", version: "2026.2")] }),
            fetch: { [studioList] _ in studioList })
        #expect(estimate == .available(.init(source: .homebrewCatalog(cask: "other-ide"), latest: "2026.2", installed: "2026.1")))
        // A preview no longer listed, being newer than every release, still sees newer previews.
        let dropped = AppUpdates.IntelliJUpdate(list: studio.list, product: "AI", build: "262.10968.63.2623.16000000")
        let list = studioList
        #expect(
            await AppUpdates.intelliJUpdateStatus(dropped, installed: "2026.2", fetch: { _ in list })
                == .available(.init(source: .intelliJUpdate, latest: "2026.3.1 Canary 1", installed: "2026.2")))
        let ide = AppUpdates.IntelliJUpdate(list: studio.list, product: "AI", build: "1")
        let info = AppUpdates.AppInfo(shortVersion: "2026.2", build: "AI-1", feed: nil, intelliJUpdate: ide)
        let broken = await AppUpdates.status(of: android, info: info, catalog: .init(), fetch: { _ in Data("<html>".utf8) })
        #expect(broken == .unknown("Couldn't read its update service"))
    }

    @Test func matchesBuildsHoweverTheyreWritten() async {
        #expect(AppUpdates.intelliJBuild("AI-262.10968.63") == "262.10968.63")
        #expect(AppUpdates.intelliJBuild("262.10968.63") == "262.10968.63")
        #expect(AppUpdates.intelliJBuild("-1.2") == "-1.2")
        #expect(AppUpdates.isBuild("231.9423.10", listedAs: "231.9423"))
        #expect(!AppUpdates.isBuild("231.94230", listedAs: "231.9423"))
        // Listed without its last part, the installed build still finds its version and channel.
        let list = Data(
            """
            <products><product name="IntelliJ IDEA"><code>IU</code>
              <channel status="release"><build number="231.9423" version="2023.1.5"/></channel>
              <channel status="eap"><build number="232.1" version="2023.2 EAP"/></channel>
            </product></products>
            """.utf8)
        let idea = AppUpdates.IntelliJUpdate(list: studio.list, product: "IU", build: "231.9423.10")
        #expect(
            await AppUpdates.intelliJUpdateStatus(idea, installed: "2023.1", fetch: { _ in list })
                == .upToDate(.init(source: .intelliJUpdate, latest: "2023.1.5", installed: "2023.1.5")))
    }

    // MARK: Squirrel

    @Test func readsBothKindsOfSquirrelAnswer() {
        #expect(AppUpdates.parseSquirrelFeed(Data(#"{"currentRelease":"5.11492.5","releases":[]}"#.utf8), installed: "1") == "5.11492.5")
        #expect(AppUpdates.parseSquirrelFeed(Data(#"{"url":"https://x","name":"Claude 5.12000.0"}"#.utf8), installed: "1") == "5.12000.0")
        #expect(AppUpdates.parseSquirrelFeed(Data(), installed: "1") == "1")
        #expect(AppUpdates.parseSquirrelFeed(Data("<html>".utf8), installed: "1") == nil)
    }

    @Test func knownAppsAskTheirSquirrelService() throws {
        let url = try #require(
            AppUpdates.squirrelFeedURL(
                bundleID: "com.anthropic.ClaudeForDesktop", version: "5.11492.5",
                system: .init(majorVersion: 27, minorVersion: 2, patchVersion: 0)))
        #expect(
            url.absoluteString
                == "https://api.anthropic.com/api/desktop/darwin/universal/squirrel/update?device_id=0&version=5.11492.5&os_version=27.2.0")
        #expect(AppUpdates.squirrelFeedURL(bundleID: "com.example.Other", version: "1") == nil)
        let root = FileManager.default.temporaryDirectory.appending(path: "AppUpdatesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let contents = root.appending(path: "Claude.app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try (["CFBundleIdentifier": "com.anthropic.claudefordesktop", "CFBundleShortVersionString": "5.11492.5"] as NSDictionary)
            .write(to: contents.appending(path: "Info.plist"))
        #expect(AppUpdates.AppInfo(root.appending(path: "Claude.app")).squirrelFeed?.query?.contains("version=5.11492.5") == true)
    }

    /// Homebrew's list can be ahead of what Claude's own service offers.
    @Test func squirrelAppsAreCheckedWithTheirService() async {
        let feed = URL(string: "https://example.com/update?version=5.11492.5")!
        let claude = app("Claude", id: "com.anthropic.claudefordesktop")
        let info = AppUpdates.AppInfo(shortVersion: "5.11492.5", build: "5.11492.5", feed: nil, squirrelFeed: feed)
        let catalog = AppUpdates.Catalog(caskCatalog: { ["claude.app": .init(token: "claude", version: "6.6395.0")] })
        func status(_ answer: String) async -> AppUpdates.Status {
            await AppUpdates.status(of: claude, info: info, catalog: catalog, fetch: { _ in Data(answer.utf8) })
        }
        #expect(
            await status(#"{"currentRelease":"5.11492.5","releases":[]}"#)
                == .upToDate(.init(source: .squirrelFeed, latest: "5.11492.5", installed: "5.11492.5")))
        #expect(
            await status(#"{"currentRelease":"5.11500.0","releases":[]}"#)
                == .available(.init(source: .squirrelFeed, latest: "5.11500.0", installed: "5.11492.5")))
        let nothing = await AppUpdates.status(
            of: claude, info: info, catalog: catalog, fetch: { _ in throw URLError(.zeroByteResource) })
        #expect(nothing == .upToDate(.init(source: .squirrelFeed, latest: "5.11492.5", installed: "5.11492.5")))
        // A broken answer is said, not covered by Homebrew's estimate.
        #expect(await status("<html>") == .unknown("Couldn't read its update service"))
    }

    // MARK: Homebrew

    @Test func homebrewsPublicListIsAnEstimateUsedLast() async {
        var catalog = AppUpdates.Catalog()
        catalog.caskCatalog = { ["rancher desktop.app": .init(token: "rancher", version: "1.25.0")] }
        let rancher = app("Rancher Desktop", id: "io.rancherdesktop.app")
        let info = AppUpdates.AppInfo(shortVersion: "1.24.0", build: "1", feed: nil)
        let estimate = await AppUpdates.status(of: rancher, info: info, catalog: catalog, fetch: { _ in Data() })
        #expect(estimate == .available(.init(source: .homebrewCatalog(cask: "rancher"), latest: "1.25.0", installed: "1.24.0")))
        #expect(!AppUpdates.Source.homebrewCatalog(cask: "rancher").isExact)
        #expect(AppUpdates.Source.homebrew(cask: "rancher").isExact)
        // What Homebrew installed decides first.
        catalog.casks = { ["rancher desktop.app": .init(token: "rancher", version: "1.24.0", installed: "1.24.0")] }
        let installed = await AppUpdates.status(of: rancher, info: info, catalog: catalog, fetch: { _ in Data() })
        #expect(installed == .upToDate(.init(source: .homebrew(cask: "rancher"), latest: "1.24.0", installed: "1.24.0")))
        // As does the app's own updater.
        catalog.casks = { [:] }
        let vsInfo = AppUpdates.AppInfo(shortVersion: "1.24.0", build: "1", feed: nil, vsCodeUpdate: vsCode)
        let own = await AppUpdates.status(of: rancher, info: vsInfo, catalog: catalog, fetch: { _ in Data() })
        #expect(own == .upToDate(.init(source: .vsCodeUpdate, latest: "1.24.0", installed: "1.24.0")))
        // When the app's own source fails, that's said, not replaced by the list's version.
        let failed = await AppUpdates.status(
            of: rancher, info: vsInfo, catalog: catalog, fetch: { _ in throw URLError(.notConnectedToInternet) })
        #expect(failed == .unknown("Couldn't read its update service"))
    }

    @Test func homebrewVersionsIgnoreTrailingZerosAndBackFeedsWithoutBuilds() async {
        var catalog = AppUpdates.Catalog()
        catalog.casks = { ["foo.app": .init(token: "foo", version: "3.2.0")] }
        let foo = app("Foo", id: "com.example.Foo")
        let same = await AppUpdates.status(
            of: foo, info: .init(shortVersion: "3.2", build: "1", feed: nil), catalog: catalog, fetch: { _ in Data() })
        #expect(same == .upToDate(.init(source: .homebrew(cask: "foo"), latest: "3.2.0", installed: "3.2")))
        // The feed is read but the app has no build to compare, so Homebrew decides.
        let data = appcast("<item><sparkle:version>9</sparkle:version></item>")
        let noBuild = await AppUpdates.status(
            of: foo, info: .init(shortVersion: "3.1", build: nil, feed: feedURL), catalog: catalog, fetch: { _ in data })
        #expect(noBuild == .available(.init(source: .homebrew(cask: "foo"), latest: "3.2.0", installed: "3.1")))
    }

    @Test func homebrewsOwnRecordDecidesWhenItsCurrent() async {
        var catalog = AppUpdates.Catalog()
        // The cask writes versions unlike the app, so only Homebrew's record can tell it's current.
        catalog.casks = { ["foo.app": .init(token: "foo", version: "1.2.3-456", installed: "1.2.3-456")] }
        let foo = app("Foo", id: "com.example.Foo")
        let current = await AppUpdates.status(
            of: foo, info: .init(shortVersion: "1.2.3", build: "1", feed: nil), catalog: catalog, fetch: { _ in Data() })
        #expect(current == .upToDate(.init(source: .homebrew(cask: "foo"), latest: "1.2.3-456", installed: "1.2.3")))
        catalog.casks = { ["foo.app": .init(token: "foo", version: "1.3", installed: "1.2")] }
        let behind = await AppUpdates.status(
            of: foo, info: .init(shortVersion: "1.2", build: "1", feed: nil), catalog: catalog, fetch: { _ in Data() })
        #expect(behind == .available(.init(source: .homebrew(cask: "foo"), latest: "1.3", installed: "1.2")))
    }

    @Test func storeUpdatesLinkTheAppsPageNotItsDevelopers() {
        let data = Data(
            #"{"attributes": {"artistUrl": "https://apps.apple.com/us/developer/x/id9", "url": "https://apps.apple.com/us/app/x/id1"}}"#
                .utf8)
        #expect(AppUpdates.parseStoreUpdate(data).page == URL(string: "https://apps.apple.com/us/app/x/id1"))
        let nested = Data(
            #"{"a": {"artistViewUrl": "https://apps.apple.com/us/developer/x/id9", "z": "https://apps.apple.com/us/app/x/id1"}}"#.utf8)
        #expect(AppUpdates.parseStoreUpdate(nested).page == URL(string: "https://apps.apple.com/us/app/x/id1"))
    }

    @MainActor
    @Test func listingLeavesOutAppsUninstalledMeanwhileAndRefreshesAfterALoad() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "AppUpdatesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["Foo", "Bar"] {
            let contents = root.appending(path: "\(name).app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try (["CFBundleIdentifier": "com.example.\(name)"] as NSDictionary).write(to: contents.appending(path: "Info.plist"))
        }
        let list = InstalledAppList(folders: [root], readsDetails: false)
        let first = Task { await list.load() }
        // Asked to refresh while the first listing runs, and Bar goes meanwhile.
        try FileManager.default.removeItem(at: root.appending(path: "Bar.app"))
        await list.load(refresh: true)
        await first.value
        #expect(list.apps.map(\.name) == ["Foo"])
    }

    @MainActor
    @Test func aCheckFinishesWhenItsCallerIsCancelledAndKeepsOldResultsMeanwhile() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "AppUpdatesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let contents = root.appending(path: "Feedy.app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try (["CFBundleIdentifier": "com.example.Feedy"] as NSDictionary).write(to: contents.appending(path: "Info.plist"))
        let feed = feedURL
        let data = appcast("<item><sparkle:version>2</sparkle:version></item>")
        let list = InstalledAppList(folders: [root], readsDetails: false)
        let checker = AppUpdateChecker(
            list: list,
            fetch: { _ in
                // A cancelled fetch fails, as URLSession's does.
                try await Task.sleep(for: .milliseconds(50))
                return data
            },
            findBrew: { nil }, readInfo: { _ in .init(shortVersion: "1", build: "1", feed: feed) },
            readStoreUpdates: { [:] }, readStoreLastCheck: { .now })

        // Asked before the list has loaded: the check waits for it rather than checking nothing.
        let first = Task { await checker.check() }
        first.cancel()
        await checker.check()
        #expect(checker.available.map(\.name) == ["Feedy"])

        // A second check keeps the first's results until its own come in.
        let second = Task { await checker.check() }
        await Task.yield()
        #expect(checker.isChecking)
        #expect(checker.available.map(\.name) == ["Feedy"])
        await second.value
        #expect(checker.available.map(\.name) == ["Feedy"])
    }

    @Test func aCheckWhoseDownloadsAllFailWasOffline() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "AppUpdatesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let contents = root.appending(path: "Feedy.app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try (["CFBundleIdentifier": "com.example.Feedy"] as NSDictionary).write(to: contents.appending(path: "Info.plist"))
        let feed = feedURL
        let data = appcast("<item><sparkle:version>2</sparkle:version></item>")
        func checker(online: Bool) -> AppUpdateChecker {
            AppUpdateChecker(
                list: InstalledAppList(folders: [root], readsDetails: false),
                fetch: { _ in
                    guard online else { throw URLError(.notConnectedToInternet) }
                    return data
                },
                findBrew: { nil }, readInfo: { _ in .init(shortVersion: "1", build: "1", feed: feed) },
                readStoreUpdates: { [:] }, readStoreLastCheck: { .now })
        }
        let offline = checker(online: false)
        await offline.check()
        #expect(offline.wasOffline)
        #expect(AppUpdateScheduler.result(of: offline).wasOffline)

        let online = checker(online: true)
        await online.check()
        #expect(!online.wasOffline)
        #expect(AppUpdateScheduler.result(of: online).available.map(\.name) == ["Feedy"])
    }

    @MainActor
    @Test func checkerFindsEachAppsStatus() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "AppUpdatesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for (name, id) in [("Feedy", "com.example.Feedy"), ("Plain", "com.example.Plain")] {
            let contents = root.appending(path: "\(name).app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try (["CFBundleIdentifier": id] as NSDictionary).write(to: contents.appending(path: "Info.plist"))
        }
        let feed = feedURL
        let data = appcast("<item><sparkle:version>2</sparkle:version></item>")
        let checker = AppUpdateChecker(
            list: InstalledAppList(folders: [root], readsDetails: false), fetch: { _ in data }, findBrew: { nil },
            readInfo: { url in
                .init(shortVersion: "1", build: "1", feed: url.lastPathComponent == "Feedy.app" ? feed : nil)
            },
            readStoreUpdates: { [:] }, readStoreLastCheck: { .now })
        await checker.check()
        #expect(checker.available.map(\.name) == ["Feedy"])
        let feedy = try #require(checker.available.first)
        #expect(checker.update(for: feedy) == .init(source: .feed, latest: "2", installed: "1"))
        let plain = try #require(checker.list.apps.first { $0.name == "Plain" })
        #expect(checker.update(for: plain) == nil)
        #expect(checker.statuses[plain.id] == .unknown(AppUpdates.noSource))
        #expect(checker.checkedAt != nil)
    }

    @MainActor
    @Test func downloadsAreSharedOnlyWhenTheyCanBe() async throws {
        let asked = AskedURLs()
        let failing = URL(string: "https://example.com/flaky")!
        let failedOnce = AskedURLs()
        let downloads = UpdateDownloads { request in
            await asked.add(request.url!)
            if request.url == failing, await failedOnce.urls.isEmpty {
                await failedOnce.add(failing)
                throw URLError(.timedOut)
            }
            return Data()
        }
        let url = URL(string: "https://example.com/list.xml")!
        _ = try await downloads.data(URLRequest(url: url))
        _ = try await downloads.data(URLRequest(url: url))
        #expect(await asked.urls.filter { $0 == url }.count == 1)
        // Requests with a body or headers are each sent.
        var post = URLRequest(url: url)
        post.httpMethod = "POST"
        post.httpBody = Data("{}".utf8)
        _ = try await downloads.data(post)
        var headed = URLRequest(url: url)
        headed.setValue("application/json", forHTTPHeaderField: "Accept")
        _ = try await downloads.data(headed)
        #expect(await asked.urls.filter { $0 == url }.count == 3)
        // A failed download is tried again.
        await #expect(throws: URLError.self) { try await downloads.data(URLRequest(url: failing)) }
        _ = try await downloads.data(URLRequest(url: failing))
        #expect(await asked.urls.filter { $0 == failing }.count == 2)
    }

    @Test func homebrewsPublicListIsDownloadedOnceAndOnlyWhenNeeded() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "AppUpdatesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["One", "Two", "Three"] {
            let contents = root.appending(path: "\(name).app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try (["CFBundleIdentifier": "com.example.\(name)"] as NSDictionary).write(to: contents.appending(path: "Info.plist"))
        }
        let list = Data(#"[{"token": "one", "version": "2", "artifacts": [{"app": ["One.app"]}]}]"#.utf8)
        let feed = feedURL
        let appcast = appcast("<item><sparkle:version>1</sparkle:version></item>")
        func checker(feeds: Bool, asked: AskedURLs) -> AppUpdateChecker {
            AppUpdateChecker(
                list: InstalledAppList(folders: [root], readsDetails: false),
                fetch: { request in
                    await asked.add(request.url!)
                    return request.url == AppUpdates.caskCatalogURL ? list : appcast
                },
                findBrew: { nil }, readInfo: { _ in .init(shortVersion: "1", build: "1", feed: feeds ? feed : nil) },
                readStoreUpdates: { [:] }, readStoreLastCheck: { .now })
        }
        let asked = AskedURLs()
        let estimating = checker(feeds: false, asked: asked)
        await estimating.check()
        #expect(await asked.urls.filter { $0 == AppUpdates.caskCatalogURL }.count == 1)
        #expect(estimating.available.map(\.name) == ["One"])
        let answered = AskedURLs()
        await checker(feeds: true, asked: answered).check()
        #expect(await answered.urls.contains(AppUpdates.caskCatalogURL) == false)
        // The three apps share one feed, downloaded once.
        #expect(await answered.urls.filter { $0 == feed }.count == 1)
    }
}

private actor AskedURLs {
    var urls: [URL] = []
    func add(_ url: URL) { urls.append(url) }
}
