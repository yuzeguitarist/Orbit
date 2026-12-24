import SwiftUI

/// What Orbit depends on, at a glance: its permission, the Deck connection and its own version.
struct SettingsStatusSection: View {
    @ObservedObject private var hotKeyService = HotKeyService.shared
    @ObservedObject private var updates = UpdateService.shared

    var body: some View {
        Section {
            permissionRow
            DeckConnectionRow()
            updateRow
        }
    }

    private var permissionRow: some View {
        let hasPermission = hotKeyService.hasPermission
        return SettingsStatusRow(
            symbol: hasPermission ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
            color: hasPermission ? .green : .orange,
            text: NSLocalizedString(hasPermission ? "settings.permission.granted" : "settings.permission.required", comment: "")
        ) {
            if !hasPermission {
                Button("settings.permission.authorize") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var updateRow: some View {
        let check = Button("update.check") { Task { await updates.check() } }
            .accessibilityIdentifier("settings.update.check")
        switch updates.state {
        case .idle:
            SettingsStatusRow(symbol: "arrow.triangle.2.circlepath", color: .secondary, text: "Orbit \(updates.currentVersion)") { check }
        case .checking:
            SettingsStatusRow(symbol: nil, text: NSLocalizedString("update.checking", comment: "")) {}
        case .upToDate:
            SettingsStatusRow(symbol: "checkmark.circle.fill", color: .green,
                              text: format("update.up_to_date", updates.currentVersion)) { check }
        case .available(let release):
            SettingsStatusRow(symbol: "arrow.down.circle.fill", color: .accentColor,
                              text: format("update.available", release.version)) {
                Button("update.install") { Task { await updates.install() } }
                    .buttonStyle(.borderedProminent)
            }
        case .installing(let release):
            SettingsStatusRow(symbol: nil, text: format("update.installing", release.version)) {}
        case .installed:
            SettingsStatusRow(symbol: "checkmark.circle.fill", color: .green,
                              text: NSLocalizedString("update.installed", comment: "")) {
                Button("menu.quit") { NSApp.terminate(nil) }
            }
        case .failed(let message, let release):
            SettingsStatusRow(symbol: "exclamationmark.triangle.fill", color: .orange, text: message) {
                if let release {
                    Button("update.page") { NSWorkspace.shared.open(release.pageURL) }
                    Button("deck.action.retry") { Task { await updates.install() } }
                } else {
                    check
                }
            }
        }
    }

    private func format(_ key: String, _ version: String) -> String {
        String(format: NSLocalizedString(key, comment: ""), version)
    }
}

private struct SettingsStatusRow<Action: View>: View {
    /// A spinner takes the symbol's place while there is no result yet.
    let symbol: String?
    var color: Color = .secondary
    let text: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let symbol {
                    Image(systemName: symbol).foregroundStyle(color)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 18)
            Text(text)
            Spacer()
            action
        }
    }
}

private struct DeckConnectionRow: View {
    private enum Connection: Equatable {
        case checking
        case connected
        case interrupted(String, DeckRecovery)
    }

    @State private var connection = Connection.checking
    @State private var refresh: Task<Void, Never>?

    var body: some View {
        Group {
            switch connection {
            case .checking:
                SettingsStatusRow(symbol: nil, text: NSLocalizedString("clipboard.deck.connecting", comment: "")) {}
            case .connected:
                SettingsStatusRow(symbol: "checkmark.circle.fill", color: .green,
                                  text: NSLocalizedString("settings.deck.connected", comment: "")) {}
            case .interrupted(let message, let recovery):
                // Deck is optional, so its absence is not a warning.
                SettingsStatusRow(symbol: isOptional(recovery) ? "circle.dotted" : "exclamationmark.triangle.fill",
                                  color: isOptional(recovery) ? .secondary : .orange, text: message) {
                    Button(recovery.actionTitle) { recover(recovery) }
                }
            }
        }
        .onAppear { check() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in check() }
        .onDisappear { refresh?.cancel() }
    }

    private func isOptional(_ recovery: DeckRecovery) -> Bool {
        recovery == .getDeck || recovery == .openDeck
    }

    private func recover(_ recovery: DeckRecovery) {
        switch recovery {
        case .getDeck:
            NSWorkspace.shared.open(DeckApp.website)
        case .openDeck, .updateDeck:
            // Updating happens in Deck itself.
            DeckApp.open(inBackground: recovery == .openDeck)
            connection = .checking
            check(launchTimeout: .seconds(12))
        case .retry:
            connection = .checking
            check()
        }
    }

    private func check(launchTimeout: Duration = .zero) {
        refresh?.cancel()
        let deadline = ContinuousClock.now + launchTimeout
        refresh = Task {
            while !Task.isCancelled {
                do {
                    // The request carries Deck's token. Without Deck, any process could be listening on its port.
                    guard DeckApp.status == .running else { throw OrbitBridgeError.unavailable }
                    _ = try await OrbitBridgeClient.shared.health()
                    guard !Task.isCancelled else { return }
                    // The health reply has no protocol version, and asking for clipboard items could prompt for a password.
                    connection = DeckApp.isOutdated(version: DeckApp.runningVersion)
                        ? .interrupted(OrbitBridgeError.incompatibleVersion.localizedDescription, .updateDeck)
                        : .connected
                    return
                } catch where ContinuousClock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(250))
                } catch {
                    guard !Task.isCancelled else { return }
                    let recovery = DeckRecovery(error: error, status: DeckApp.status)
                    connection = .interrupted(recovery.message ?? error.localizedDescription, recovery)
                    return
                }
            }
        }
    }
}
