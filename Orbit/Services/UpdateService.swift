import AppKit
import Combine
import CryptoKit
import Foundation
import Security

nonisolated struct OrbitRelease: Equatable, Sendable {
    let version: String
    let pageURL: URL
    /// Where to download from, in order of preference.
    let downloadURLs: [URL]
    let sha256: String

    private struct Response: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
            let digest: String?
        }
        let tag_name: String
        let html_url: URL
        let assets: [Asset]
    }

    /// Reads GitHub's "latest release" response, which never includes drafts or prereleases.
    init(gitHubResponse data: Data) throws {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard let asset = response.assets.first(where: { $0.name == "Orbit.dmg" }),
              asset.browser_download_url.scheme == "https",
              let digest = asset.digest, digest.hasPrefix("sha256:") else { throw UpdateError.invalidRelease }
        version = response.tag_name.hasPrefix("v") ? String(response.tag_name.dropFirst()) : response.tag_name
        pageURL = response.html_url
        let original = URL(string: "https://github.com/yuzeguitarist/Orbit/releases/download")!
            .appending(components: response.tag_name, "Orbit.dmg")
        downloadURLs = asset.browser_download_url == original ? [original] : [asset.browser_download_url, original]
        sha256 = String(digest.dropFirst("sha256:".count)).lowercased()
    }

    func isNewer(than current: String) -> Bool {
        Self.isVersion(version, newerThan: current)
    }

    static func isVersion(_ version: String, newerThan current: String) -> Bool {
        guard let new = numbers(version), let old = numbers(current) else { return false }
        return old.lexicographicallyPrecedes(new)
    }

    /// 1.8 and 1.8.0 are the same version.
    static func isVersion(_ version: String, sameAs other: String) -> Bool {
        guard let numbers = numbers(version) else { return false }
        return numbers == self.numbers(other)
    }

    /// Trailing zeros are dropped, so a shorter list always sorts before its extension.
    private static func numbers(_ text: String) -> [Int]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.contains(nil) else { return nil }
        return Array(parts.compactMap { $0 }.reversed().drop { $0 == 0 }.reversed())
    }
}

nonisolated enum UpdateError: LocalizedError {
    case invalidRelease
    case damagedDownload
    case untrustedApp
    case wrongVersion
    case unsupportedSystem
    case notReplaceable

    var errorDescription: String? {
        switch self {
        case .invalidRelease, .damagedDownload: NSLocalizedString("update.error.download", comment: "")
        case .untrustedApp: NSLocalizedString("update.error.untrusted", comment: "")
        case .wrongVersion: NSLocalizedString("update.error.version", comment: "")
        case .unsupportedSystem: NSLocalizedString("update.error.system", comment: "")
        case .notReplaceable: NSLocalizedString("update.error.location", comment: "")
        }
    }
}

/// Finds new versions published on GitHub Releases and, when asked, replaces the running app with one signed by the same developer.
final class UpdateService: ObservableObject {
    static let shared = UpdateService()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(OrbitRelease)
        case installing(OrbitRelease)
        /// The new version is in place, but it could not be opened from here.
        case installed
        case failed(String, release: OrbitRelease?)

        /// The newer version this state is about, including one whose installation failed.
        var release: OrbitRelease? {
            switch self {
            case .available(let release), .installing(let release), .failed(_, let release?): release
            default: nil
            }
        }
    }

    @Published private(set) var state: State = .idle

    let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    private static let checkInterval: TimeInterval = 24 * 60 * 60
    /// Two routes to the proxy in workers/update-proxy, which repeats GitHub's answer where GitHub is slow or blocked.
    /// The second one uses Cloudflare addresses that are fast from mainland China.
    private static let proxies = [
        URL(string: "https://orbit-update-proxy.deckclip.app/latest")!,
        URL(string: "https://orbit-update-proxy-cn.deckclip.app/latest")!,
    ]
    private static let gitHub = URL(string: "https://api.github.com/repos/yuzeguitarist/Orbit/releases/latest")!
    private let session: URLSession
    private var timer: Timer?
    private var lastCheck = OrbitConfig.defaults.double(forKey: OrbitConfig.DefaultsKey.lastUpdateCheck)

    init(session: URLSession = URLSession(configuration: .ephemeral)) {
        self.session = session
    }

    static var checksAutomatically: Bool {
        OrbitConfig.defaults.object(forKey: OrbitConfig.DefaultsKey.checksForUpdates) as? Bool ?? true
    }

    /// The release that can be installed now.
    var availableRelease: OrbitRelease? {
        if case .installing = state { return nil }
        return state.release
    }

    var isCheckDue: Bool {
        let elapsed = Date().timeIntervalSince1970 - lastCheck
        // A clock set back must not postpone checks indefinitely.
        return elapsed < 0 || elapsed >= Self.checkInterval
    }

    func startAutomaticChecks() {
        guard timer == nil else { return }
        // Orbit can stay open for weeks. An hourly look at the clock also covers time spent asleep.
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { _ in
            MainActor.assumeIsolated { UpdateService.shared.checkIfDue() }
        }
        timer.tolerance = 10 * 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        checkIfDue()
    }

    private func checkIfDue() {
        guard Self.checksAutomatically, isCheckDue else { return }
        Task { await check(isAutomatic: true) }
    }

    func check(isAutomatic: Bool = false) async {
        switch state {
        case .checking, .installing, .installed: return
        default: break
        }
        let previous = state
        state = .checking
        do {
            let release = try await latestRelease()
            let isNewer = release.isNewer(than: currentVersion)
            lastCheck = Date().timeIntervalSince1970
            // The found release lives only in memory, so the next launch has to look it up again.
            OrbitConfig.defaults.set(isNewer ? 0 : lastCheck, forKey: OrbitConfig.DefaultsKey.lastUpdateCheck)
            state = isNewer ? .available(release) : .upToDate
        } catch {
            // Being offline is not worth reporting unless the user asked, and it does not take back an update already found.
            state = isAutomatic || previous.release != nil ? previous : .failed(error.localizedDescription, release: nil)
        }
    }

    /// Asks both proxies at once. The first usable answer also decides which route the download takes.
    private func latestRelease() async throws -> OrbitRelease {
        let session = session
        let fastest = await withTaskGroup(of: OrbitRelease?.self) { group -> OrbitRelease? in
            for proxy in Self.proxies {
                group.addTask { try? await Self.release(from: proxy, session: session) }
            }
            for await release in group {
                guard let release else { continue }
                group.cancelAll()
                return release
            }
            return nil
        }
        if let fastest { return fastest }
        return try await Self.release(from: Self.gitHub, session: session)
    }

    private nonisolated static func release(from feed: URL, session: URLSession) async throws -> OrbitRelease {
        var request = URLRequest(url: feed, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try OrbitRelease(gitHubResponse: data)
    }

    func install() async {
        guard let release = availableRelease else { return }
        state = .installing(release)
        let app = Bundle.main.bundleURL
        do {
            try await UpdateInstaller.install(release, over: app, currentVersion: currentVersion, session: session)
        } catch {
            state = .failed(error.localizedDescription, release: release)
            return
        }
        do {
            try UpdateInstaller.relaunch(app)
            NSApp.terminate(nil)
        } catch {
            state = .installed
        }
    }
}

nonisolated enum UpdateInstaller {
    /// The Developer ID that signs every official disk image and build.
    static let developerRequirement = """
    anchor apple generic and certificate leaf[subject.OU] = "9A3Z3BZGG8" \
    and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists
    """
    static let appRequirement = "identifier \"com.yuzeguitar.Orbit\" and " + developerRequirement

    @concurrent
    static func install(_ release: OrbitRelease, over app: URL, currentVersion: String, session: URLSession) async throws {
        let files = FileManager.default
        // A translocated or read-only copy cannot be replaced.
        guard !app.path.contains("/AppTranslocation/"), files.isWritableFile(atPath: app.path),
              files.isWritableFile(atPath: app.deletingLastPathComponent().path) else { throw UpdateError.notReplaceable }

        // Staging on the app's own volume lets the final replacement be a rename.
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: staging) }
        let image = staging.appending(path: "Orbit.dmg")
        try await download(release, to: image, session: session)
        // Mounting hands the file to the system, so only the developer's own images get that far.
        guard isSigned(image, satisfying: developerRequirement) else { throw UpdateError.untrustedApp }

        let mount = staging.appending(path: "mount", directoryHint: .isDirectory)
        try run("/usr/bin/hdiutil", ["attach", image.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path])
        let staged = staging.appending(path: "Orbit.app", directoryHint: .isDirectory)
        let copy = Result { try files.copyItem(at: mount.appending(path: "Orbit.app"), to: staged) }
        try run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
        try copy.get()

        try verify(staged, version: release.version, isNewerThan: currentVersion)
        _ = try files.replaceItemAt(app, withItemAt: staged)
    }

    private static func download(_ release: OrbitRelease, to image: URL, session: URLSession) async throws {
        var failure: any Error = UpdateError.damagedDownload
        for url in release.downloadURLs {
            do {
                let (file, response) = try await session.download(from: url)
                defer { try? FileManager.default.removeItem(at: file) }
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      try sha256(of: file) == release.sha256 else { throw UpdateError.damagedDownload }
                try FileManager.default.moveItem(at: file, to: image)
                return
            } catch {
                failure = error
            }
        }
        throw failure
    }

    /// Checks the staged copy itself, so nothing can be swapped in between this check and the replacement.
    static func verify(_ app: URL, version: String, isNewerThan currentVersion: String) throws {
        guard isSigned(app, satisfying: appRequirement) else { throw UpdateError.untrustedApp }
        // An older signed build would bring back bugs that have been fixed since,
        // and one that does not match its release would be offered again after every update.
        guard let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")),
              let actual = info["CFBundleShortVersionString"] as? String,
              OrbitRelease.isVersion(actual, sameAs: version),
              OrbitRelease.isVersion(actual, newerThan: currentVersion) else { throw UpdateError.wrongVersion }
        // An app that needs a newer macOS would replace this one and then refuse to open.
        let system = ProcessInfo.processInfo.operatingSystemVersion
        if let minimum = info["LSMinimumSystemVersion"] as? String,
           OrbitRelease.isVersion(minimum, newerThan: "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)") {
            throw UpdateError.unsupportedSystem
        }
    }

    private static func isSigned(_ file: URL, satisfying text: String) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    /// The helper outlives Orbit and opens the new version once this process has exited.
    static func relaunch(_ app: URL) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; /usr/bin/open \"$2\"",
                             "orbit-relaunch", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try process.run()
    }

    private static func sha256(of file: URL) throws -> String {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.damagedDownload }
    }
}
