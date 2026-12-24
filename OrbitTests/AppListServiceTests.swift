import AppKit
import Testing
@testable import Orbit

// 每次构造都代表一个独立的运行实例，绝不按测试 PID 查找系统进程。
final class TestApplication: NSRunningApplication, @unchecked Sendable {
    private let appID: String
    private let displayName: String
    private let url: URL?
    var pid: pid_t
    private let exited: Bool
    private let acceptsTermination: Bool
    private let acceptsActivation: Bool
    private(set) var terminationRequests = 0
    private(set) var activationRequests = 0

    init(id: String, name: String, bundleURL: URL?, pid: pid_t, exited: Bool = false, acceptsTermination: Bool = false,
         acceptsActivation: Bool = false) {
        appID = id
        displayName = name
        url = bundleURL
        self.pid = pid
        self.exited = exited
        self.acceptsTermination = acceptsTermination
        self.acceptsActivation = acceptsActivation
        super.init()
    }

    override var bundleIdentifier: String? { appID }
    override var localizedName: String? { displayName }
    override var bundleURL: URL? { url }
    override var processIdentifier: pid_t { pid }
    override var isTerminated: Bool { exited }
    override var activationPolicy: NSApplication.ActivationPolicy { .regular }
    override func isEqual(_ object: Any?) -> Bool { self === (object as? TestApplication) }
    override var hash: Int { ObjectIdentifier(self).hashValue }
    override func activate(options: NSApplication.ActivationOptions) -> Bool {
        activationRequests += 1
        return acceptsActivation
    }
    override func activate(from application: NSRunningApplication, options: NSApplication.ActivationOptions) -> Bool {
        activationRequests += 1
        return acceptsActivation
    }
    override func terminate() -> Bool {
        terminationRequests += 1
        return acceptsTermination
    }

    override func forceTerminate() -> Bool {
        Issue.record("A normal quit must never be escalated to a force quit")
        return false
    }
}

extension AppInfo {
    init(id: String, name: String, bundleURL: URL?, processIdentifier: pid_t) {
        self.init(TestApplication(id: id, name: name, bundleURL: bundleURL, pid: processIdentifier))
    }
}

@MainActor
struct AppListServiceTests {
    private func candidate(_ id: String, _ pid: pid_t, policy: NSApplication.ActivationPolicy = .regular) -> AppListCandidate {
        AppListCandidate(
            app: AppInfo(id: id, name: id, bundleURL: nil, processIdentifier: pid),
            activationPolicy: policy
        )
    }

    private func filtered(
        _ candidates: [AppListCandidate],
        excluding currentPID: pid_t? = nil,
        excluded: Set<String> = [],
        pinned: Set<String> = [],
        windows: Set<pid_t>? = nil,
        history: AppUsageHistory = AppUsageHistory(),
        predicted: [String: Double] = [:]
    ) -> [AppInfo] {
        AppListPolicy.apps(
            from: candidates,
            excludingProcessIdentifier: currentPID,
            ownAppID: "orbit",
            ownProcessIdentifier: 999,
            excludedAppIDs: excluded,
            pinnedAppIDs: pinned,
            windowProcessIdentifiers: windows,
            history: history,
            predictionScores: predicted
        )
    }

    @Test func cardLettersMatchKeyboardNavigationAcrossScripts() {
        let cases: [(String, Character?)] = [("  Éditeur ", "E"), ("腾讯视频", "T"), ("123 Browser", "B"), ("123", nil)]
        for (name, expected) in cases {
            let app = AppInfo(id: "fixture", name: name, bundleURL: nil, processIdentifier: 1)
            #expect(app.firstLetter == expected)
        }
    }

    @Test func recentAppsAlternateWithoutPredictionChangingTheTarget() {
        let candidates = [candidate("old", 1), candidate("A", 2), candidate("B", 3)]
        var history = AppUsageHistory()
        for candidate in candidates { history.recordActivation(candidate.app) }
        #expect(filtered(candidates, excluding: 3, history: history, predicted: ["old": 100]).first?.id == "A")

        history.recordActivation(candidates[1].app)
        #expect(filtered(candidates, excluding: 2, history: history).first?.id == "B")
        history.recordActivation(candidates[2].app)
        #expect(filtered(candidates, excluding: 3, history: history).first?.id == "A")
    }

    @Test func predictionLearnsOnlyTheRequestedInstanceWhenItActuallyGainsFocus() {
        var history = AppUsageHistory()
        let target = candidate("editor", 19).app
        let other = candidate("editor", 19).app
        history.pendingJump = ("mail", target)
        let unrelated = history.recordActivation(other)
        let late = history.recordActivation(target)
        #expect(unrelated == nil)
        #expect(late == nil)
        history.pendingJump = ("mail", target)
        let confirmed = history.recordActivation(target)
        let duplicate = history.recordActivation(target)
        #expect(confirmed == "mail")
        #expect(duplicate == nil)
    }

    @Test func repeatedActivationDoesNotDuplicateAppsAndUnknownAppsStayStable() {
        let apps = [candidate("unknown1", 1), candidate("A", 2), candidate("unknown2", 3), candidate("B", 4)]
        var history = AppUsageHistory()
        history.recordActivation(apps[3].app)
        history.recordActivation(apps[1].app)
        history.recordActivation(apps[3].app)
        #expect(history.recentApps.map(\.id) == ["B", "A"])
        #expect(filtered(apps, history: history).map(\.id) == ["B", "A", "unknown1", "unknown2"])
    }

    @Test func closedAppsArePrunedAndRelaunchDoesNotInheritAnOldInstancesRank() {
        let first = candidate("editor", 10)
        let oldInstance = candidate("editor", 20)
        let replacement = candidate("editor", 20)
        var history = AppUsageHistory()
        history.recordActivation(first.app)
        history.recordActivation(oldInstance.app)
        history.retainRunningApps([first.app, replacement.app])
        #expect(history.recentApps == [first.app])
        #expect(filtered([replacement, first], history: history).map(\.processIdentifier) == [10, 20])
        history.recordActivation(replacement.app)
        #expect(history.recentApps == [replacement.app, first.app])
    }

    @Test func activationTracksDistinctInstancesAndPredictionsOnlyRankUnknownApps() {
        let apps = [candidate("editor", 1), candidate("browser", 2), candidate("editor", 3),
                    candidate("mail", 4), candidate("editor", 5)]
        var history = AppUsageHistory()
        history.recordActivation(apps[1].app)
        history.recordActivation(apps[2].app)
        #expect(apps[0].app != apps[2].app)
        let order = filtered(apps, history: history, predicted: ["mail": 2, "editor": 1, "obsolete": 3])
        #expect(order.map(\.processIdentifier) == [3, 2, 4, 1, 5])
        #expect(filtered(apps, excluding: 3, history: history).first?.processIdentifier == 2)
        #expect(filtered(apps, excluded: ["editor"]).map(\.processIdentifier) == [2, 4])
    }

    @Test func presentationSnapshotDoesNotMoveAfterAnotherActivation() {
        let apps = [candidate("B", 1), candidate("A", 2)]
        var history = AppUsageHistory()
        history.recordActivation(apps[1].app)
        let snapshot = filtered(apps, history: history)
        history.recordActivation(apps[0].app)
        #expect(snapshot.map(\.id) == ["A", "B"])
        #expect(filtered(apps, history: history).map(\.id) == ["B", "A"])
    }

    @Test func exitedAppCannotBeReopenedOrTerminatedFromTheSnapshot() {
        let url = URL(fileURLWithPath: "/nonexistent/OrbitTests.app", isDirectory: true)
        let exited = TestApplication(id: "closed", name: "Closed", bundleURL: url, pid: .max, exited: true)
        let app = AppInfo(exited)
        #expect(!app.activate())
        #expect(!app.terminate())
        #expect(exited.activationRequests == 0)
        #expect(exited.terminationRequests == 0)
    }

    @Test func anAppWithoutWindowsIsReopenedFromAnApplicationBundleOnly() throws {
        let folder = URL.temporaryDirectory.appending(path: "OrbitTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        func bundle(_ path: String) throws -> URL {
            let url = folder.appending(path: path, directoryHint: .isDirectory)
            let contents = url.appending(path: "Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundlePackageType": "APPL"], format: .xml, options: 0)
                .write(to: contents.appending(path: "Info.plist"))
            return url
        }
        let reopen = AppInfo.reopen
        defer { AppInfo.reopen = reopen }
        var reopened: [URL] = []
        AppInfo.reopen = { reopened.append($0) }

        let app = try bundle("Editor.app")
        // Activation succeeds, so only the missing window can cause the reopen request.
        let running = TestApplication(id: "orbit.tests.editor", name: "Editor", bundleURL: app, pid: .max, acceptsActivation: true)
        #expect(AppInfo(running).activate())
        #expect(running.activationRequests == 1)
        #expect(reopened == [app])

        // Steam runs from Steam.AppBundle/Steam. Opening that would show a folder in Finder.
        let steam = TestApplication(id: "orbit.tests.steam", name: "Steam", bundleURL: try bundle("Steam.AppBundle/Steam"), pid: .max)
        #expect(!AppInfo(steam).activate())
        #expect(steam.activationRequests == 1)
        #expect(reopened == [app])
    }

    @Test func instanceWithChangedPIDCannotReceiveSnapshotActions() {
        let running = TestApplication(id: "editor", name: "Editor", bundleURL: nil, pid: .max, acceptsTermination: true)
        let card = AppInfo(running)
        #expect(card.matches(running))
        running.pid -= 1
        #expect(!card.matches(running))
        #expect(!card.activate())
        #expect(!card.terminate())
        #expect(running.activationRequests == 0)
        #expect(running.terminationRequests == 0)
    }

    @Test(arguments: [true, false])
    func quitOnlyRequestsNormalTerminationOfTheSelectedInstance(accepted: Bool) {
        let first = TestApplication(id: "editor", name: "Editor", bundleURL: nil, pid: .max - 1)
        let selected = TestApplication(id: "editor", name: "Editor", bundleURL: nil, pid: .max, acceptsTermination: accepted)
        let cards = [AppInfo(first), AppInfo(selected)]
        #expect(cards[1].terminate() == accepted)
        #expect(first.terminationRequests == 0)
        #expect(selected.terminationRequests == 1)
    }

    @Test func aPinCannotAdmitAnInvalidPIDOrProhibitedProcess() {
        let apps = [candidate("gone", -1), candidate("missing", 0), candidate("daemon", 4, policy: .prohibited)]
        #expect(filtered(apps, pinned: ["gone", "missing", "daemon"]).isEmpty)
    }

    @Test func selfCurrentAndExcludedAppsCannotBeForcedBackByPinning() {
        let apps = [candidate("orbit", 10), candidate("renamedOrbit", 999), candidate("current", 20), candidate("excluded", 30), candidate("keep", 40)]
        let pinned: Set<String> = ["orbit", "renamedOrbit", "current", "excluded", "keep"]
        #expect(filtered(apps, excluding: 20, excluded: ["excluded"], pinned: pinned, windows: []).map(\.id) == ["keep"])
    }

    @Test func explicitPinOverridesWindowAndRegularAppFiltersWithoutAddingStoppedApps() {
        let apps = [candidate("visible", 1), candidate("noWindow", 2), candidate("accessory", 3, policy: .accessory), candidate("daemon", 4, policy: .accessory)]
        #expect(filtered(apps, windows: [1]).map(\.id) == ["visible"])
        #expect(filtered(apps, pinned: ["noWindow", "accessory", "stopped"], windows: [1]).map(\.id) == ["visible", "noWindow", "accessory"])
    }

    @Test func pinningKeepsMostRecentAppFirstAndFiltersCompose() {
        let apps = [candidate("pinned", 1), candidate("recent", 2), candidate("excluded", 3), candidate("current", 4)]
        var history = AppUsageHistory()
        history.recordActivation(apps[0].app)
        history.recordActivation(apps[1].app)
        history.recordActivation(apps[3].app)
        let result = filtered(apps, excluding: 4, excluded: ["excluded"], pinned: ["pinned"], windows: [2, 3, 4], history: history)
        #expect(result.map(\.id) == ["recent", "pinned"])
    }

    @Test func disabledWindowFilterRetainsNormalAppsWithoutWindows() {
        let apps = [candidate("window", 1), candidate("noWindow", 2), candidate("accessory", 3, policy: .accessory)]
        #expect(filtered(apps).map(\.id) == ["window", "noWindow"])
    }

    @Test func aStalePinAppearsInsideTheVisibleRingWithoutReplacingTheMostRecentTarget() {
        let apps = (0 ..< 17).reversed().map { candidate("app\($0)", pid_t($0 + 1)) }
        var history = AppUsageHistory()
        for candidate in apps { history.recordActivation(candidate.app) }
        let result = filtered(apps, pinned: ["app16"], history: history)
        #expect(result.first?.id == "app0")
        #expect(result.prefix(12).map(\.id) == (0 ..< 11).map { "app\($0)" } + ["app16"])
        #expect(result.dropFirst(12).map(\.id) == (11 ..< 16).map { "app\($0)" })
        #expect(result.count == apps.count)
    }

    @Test func morePinsThanSlotsUseTheirRecentOrderAndDoNotDuplicateEntries() {
        let apps = (0 ..< 17).reversed().map { candidate("app\($0)", pid_t($0 + 1)) }
        var history = AppUsageHistory()
        for candidate in apps { history.recordActivation(candidate.app) }
        let result = filtered(apps, pinned: Set((1 ..< 17).map { "app\($0)" }), history: history)
        #expect(result.prefix(12).map(\.id) == (0 ..< 12).map { "app\($0)" })
        #expect(Set(result.map(\.id)).count == apps.count)
        #expect(result.count == apps.count)
    }

    @Test func preferencesPersistInTheirOwnDefaultsDomain() throws {
        let suite = "OrbitTests.AppListPreferences.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppListPreferences(defaults: defaults)
        #expect(preferences.excludedAppIDs.isEmpty)
        #expect(preferences.pinnedAppIDs.isEmpty)
        #expect(!preferences.onlyAppsWithWindows)
        preferences.excludedAppIDs = ["hidden", "finder"]
        preferences.pinnedAppIDs = ["pinned"]
        preferences.onlyAppsWithWindows = true

        let reloaded = AppListPreferences(defaults: try #require(UserDefaults(suiteName: suite)))
        #expect(reloaded.excludedAppIDs == ["hidden", "finder"])
        #expect(reloaded.pinnedAppIDs == ["pinned"])
        #expect(reloaded.onlyAppsWithWindows)
        reloaded.excludedAppIDs = []
        reloaded.onlyAppsWithWindows = false
        #expect(preferences.excludedAppIDs.isEmpty)
        #expect(!preferences.onlyAppsWithWindows)
    }

    private func window(_ pid: Int, layer: Int = 0, bounds: CGRect = CGRect(x: 0, y: 0, width: 800, height: 600),
                        onScreen: Bool = false, alpha: Double = 1) -> [String: Any] {
        [
            kCGWindowOwnerPID as String: pid,
            kCGWindowLayer as String: layer,
            kCGWindowBounds as String: bounds.dictionaryRepresentation,
            kCGWindowAlpha as String: alpha,
            kCGWindowIsOnscreen as String: onScreen
        ]
    }

    @Test func menuBarStripsDoNotCountAsOpenWindows() {
        // macOS keeps one for every app on each display, also at layer 0. The sizes are from a notched and a plain display.
        let strips = [CGRect(x: 0, y: 0, width: 1512, height: 33), CGRect(x: 1512, y: 0, width: 1920, height: 30)]
            .map { window(1, bounds: $0, onScreen: true) }
        #expect(WindowVisibilityChecker.windowOwnerProcessIdentifiers(in: strips).isEmpty)
        #expect(!WindowVisibilityChecker.hasVisibleWindow(1, in: strips))
        let smallWindow = [window(1, bounds: CGRect(x: 40, y: 40, width: 300, height: 40), onScreen: true)]
        #expect(WindowVisibilityChecker.windowOwnerProcessIdentifiers(in: smallWindow) == [1])
        #expect(WindowVisibilityChecker.hasVisibleWindow(1, in: smallWindow))
    }

    @Test func onlyWindowsTheUserCanSeeCountAsVisible() {
        let windows = [window(1), window(2), window(2, onScreen: true), window(3, layer: 8, onScreen: true),
                       window(4, onScreen: true, alpha: 0)]
        #expect((1...5).filter { WindowVisibilityChecker.hasVisibleWindow(pid_t($0), in: windows) } == [2])
    }

    @Test func windowFilterIncludesOffscreenWindowsButRejectsOverlaysAndEmptyBounds() {
        let windows = [window(1, alpha: 0), window(1), window(2, layer: 8), window(3, bounds: .zero),
                       window(-1), window(0), window(Int.max), [kCGWindowOwnerPID as String: 4]]
        #expect(WindowVisibilityChecker.windowOwnerProcessIdentifiers(in: windows) == [1])
    }
}
