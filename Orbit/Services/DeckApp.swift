import AppKit

/// The companion app that owns the clipboard history shown in the clipboard ring.
enum DeckApp {
    static let bundleIdentifier = "com.yuzeguitar.Deck"
    static let website = URL(string: "https://deckclip.app")!

    enum Status {
        case notInstalled
        case notRunning
        case running
    }

    /// The first version that speaks bridge protocol 2, which the clipboard ring requires.
    static let minimumVersion = "1.4.8"

    static var runningVersion: String? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first?.bundleURL
            .flatMap(Bundle.init(url:))?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    static func isOutdated(version: String?) -> Bool {
        version.map { OrbitRelease.isVersion(minimumVersion, newerThan: $0) } ?? false
    }

    static var installedURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    static var status: Status {
        if !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty { return .running }
        return installedURL == nil ? .notInstalled : .notRunning
    }

    /// Opening in the background keeps the clipboard ring focused while Deck starts.
    static func open(inBackground: Bool) {
        guard let installedURL else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = !inBackground
        NSWorkspace.shared.openApplication(at: installedURL, configuration: configuration)
    }
}

/// What the user can do when the clipboard history could not be loaded.
enum DeckRecovery: Equatable {
    case getDeck
    case openDeck
    case updateDeck
    case retry

    init(error: Error, status: DeckApp.Status) {
        switch (error as? OrbitBridgeError, status) {
        case (.unavailable, .notInstalled): self = .getDeck
        case (.unavailable, .notRunning): self = .openDeck
        case (.incompatibleVersion, _): self = .updateDeck
        default: self = .retry
        }
    }

    /// A missing or stopped Deck needs a clearer explanation than a refused connection.
    var message: String? {
        switch self {
        case .getDeck: NSLocalizedString("clipboard.deck.notInstalled", comment: "")
        case .openDeck: NSLocalizedString("clipboard.deck.notRunning", comment: "")
        case .updateDeck, .retry: nil
        }
    }

    var actionTitle: String {
        switch self {
        case .getDeck: NSLocalizedString("deck.action.get", comment: "")
        case .openDeck: NSLocalizedString("deck.action.open", comment: "")
        case .updateDeck: NSLocalizedString("deck.action.update", comment: "")
        case .retry: NSLocalizedString("deck.action.retry", comment: "")
        }
    }
}
