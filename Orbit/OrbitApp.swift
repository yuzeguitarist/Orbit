//
//  OrbitApp.swift
//  Orbit
//
//  Created by Yuze Pan on 1/7/26.
//

import AppKit
import Combine
import SwiftUI

@main
struct OrbitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    // Debug toggle for Welcome View
    static let debugShowWelcome = false
    
    var body: some Scene {
        Settings {
            SettingsView()
        }
    }
}

/// 应用代理 - 菜单栏应用
class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var updateObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil,
           ProcessInfo.processInfo.environment["ORBIT_UI_TEST_DEFAULTS_SUITE"] == nil {
            return
        }
        #endif

        AppListService.shared.startTracking()

        // 安装窗口通知后再启动监听，确保首次快捷键也能显示圆环。
        setupOrbitObserver()

        #if DEBUG
        if ProcessInfo.processInfo.environment["ORBIT_UI_TEST_DEFAULTS_SUITE"] != nil {
            if ProcessInfo.processInfo.environment["ORBIT_UI_TEST_ENABLE_GLOBAL_HOTKEYS"] == "1" {
                HotKeyService.shared.startListening()
            }
            SettingsWindowController.shared.show()
            return
        }
        #endif

        setupStatusItem()
        HotKeyService.shared.startListening(promptForPermission: true)
        // A menu bar app has no other place to say that an update is waiting.
        updateObserver = UpdateService.shared.$state
            .filter { $0 != .checking }
            .map { $0.release != nil }
            .removeDuplicates()
            .sink { [weak self] in self?.statusItem?.button?.image = Self.statusImage(showsUpdate: $0) }
        UpdateService.shared.startAutomaticChecks()

        // Check for Welcome View
        // Use a short delay to ensure app is fully ready
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if OrbitApp.debugShowWelcome || !UserDefaults.standard.bool(forKey: "hasSeenWelcome") {
                WelcomeWindowController.shared.show()
                UserDefaults.standard.set(true, forKey: "hasSeenWelcome")
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotKeyService.shared.stopListening()
        ClipboardShareService.shared.finishActiveShare()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.show()
        return false
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // AppKit may restore a hidden item from a previous launch.
        statusItem?.isVisible = true

        if let button = statusItem?.button {
            button.image = Self.statusImage(showsUpdate: false)
            button.action = #selector(showMenu)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    private static let normalStatusImage = makeStatusImage(showsUpdate: false)
    private static let updateStatusImage = makeStatusImage(showsUpdate: true)

    private static func statusImage(showsUpdate: Bool) -> NSImage {
        showsUpdate ? updateStatusImage : normalStatusImage
    }

    private static func makeStatusImage(showsUpdate: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            NSColor.black.setStroke()
            for (start, end) in [(55, 125), (140, 400)] {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: center, radius: 6, startAngle: CGFloat(start), endAngle: CGFloat(end))
                arc.lineWidth = 4
                arc.stroke()
            }
            if showsUpdate {
                let dot = NSRect(x: rect.maxX - 5.5, y: rect.maxY - 5.5, width: 5.5, height: 5.5)
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: dot.insetBy(dx: -1.25, dy: -1.25)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSColor.black.setFill()
                NSBezierPath(ovalIn: dot).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Orbit"
        return image
    }

    @objc private func showMenu() {
        let menu = NSMenu()

        // 权限状态
        HotKeyService.shared.startListening()
        let hasPermission = HotKeyService.shared.hasPermission
        let statusTitle = hasPermission
            ? NSLocalizedString("menu.permission.enabled", comment: "")
            : NSLocalizedString("menu.permission.required", comment: "")
        let permissionItem = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        permissionItem.isEnabled = false
        menu.addItem(permissionItem)

        menu.addItem(NSMenuItem.separator())

        // 使用说明
        let helpTitle = OrbitConfig.triggerHelpText(
            longPressKey: "menu.help.trigger",
            shortcutKey: "menu.help.trigger.custom",
            disabledKey: "menu.help.trigger.disabled"
        )
        let helpItem = NSMenuItem(title: helpTitle, action: nil, keyEquivalent: "")
        helpItem.isEnabled = false
        menu.addItem(helpItem)

        menu.addItem(NSMenuItem.separator())

        if !hasPermission {
            menu.addItem(NSMenuItem(
                title: NSLocalizedString("menu.accessibility.authorize", comment: ""),
                action: #selector(openAccessibility),
                keyEquivalent: ""
            ))
        }

        menu.addItem(NSMenuItem(
            title: NSLocalizedString("menu.settings", comment: ""),
            action: #selector(openSettings),
            keyEquivalent: ","
        ))
        let release = UpdateService.shared.availableRelease
        menu.addItem(NSMenuItem(
            title: release.map { String(format: NSLocalizedString("menu.update.install", comment: ""), $0.version) }
                ?? NSLocalizedString("menu.update.check", comment: ""),
            action: release == nil ? #selector(checkForUpdates) : #selector(installUpdate),
            keyEquivalent: ""
        ))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(
            title: NSLocalizedString("menu.quit", comment: ""),
            action: #selector(quitApp),
            keyEquivalent: "q"
        ))

        self.statusItem?.menu = menu
        self.statusItem?.button?.performClick(nil)
        self.statusItem?.menu = nil
    }

    @objc private func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSettings() {
        SettingsWindowController.shared.show()
    }

    @objc private func checkForUpdates() {
        SettingsWindowController.shared.show()
        Task { await UpdateService.shared.check() }
    }

    @objc private func installUpdate() {
        // Settings shows the progress, and what to do if it fails.
        SettingsWindowController.shared.show()
        Task { await UpdateService.shared.install() }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func setupOrbitObserver() {
        NotificationCenter.default.addObserver(
            forName: NSNotification.Name("OrbitShouldShow"),
            object: nil,
            queue: .main
        ) { notification in
            if let shouldShow = notification.userInfo?["show"] as? Bool {
                if shouldShow {
                    let location = notification.userInfo?["location"] as? CGPoint ?? NSEvent.mouseLocation
                    let trigger = notification.userInfo?["trigger"] as? String
                    MainActor.assumeIsolated {
                        OrbitWindowController.shared.show(at: location, trigger: trigger)
                    }
                } else {
                    let shouldActivate = notification.userInfo?["activate"] as? Bool ?? false
                    MainActor.assumeIsolated {
                        if shouldActivate {
                            OrbitWindowController.shared.confirm(.release)
                        } else {
                            OrbitWindowController.shared.dismissImmediately()
                        }
                    }
                }
            }
        }
    }
}

/// 设置窗口控制器
final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private init() {
        let settingsView = SettingsView()
        let hostingView = NSHostingView(rootView: settingsView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 720),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.title = NSLocalizedString("settings.title", comment: "")
        window.isReleasedWhenClosed = false
        window.contentView = hostingView
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// 设置视图
struct SettingsView: View {
    @State private var longPressThreshold: Double = OrbitConfig.longPressThreshold
    @State private var triggerModifier: TriggerModifier = OrbitConfig.triggerModifier
    @State private var modifierTriggerMode: ModifierTriggerMode = OrbitConfig.modifierTriggerMode
    @State private var customShortcut: TriggerShortcut? = OrbitConfig.customShortcut
    @State private var isCmdTabShortcutEnabled: Bool = OrbitConfig.isCmdTabShortcutEnabled
    @State private var cardSize: CardSize = OrbitConfig.cardSize
    @State private var cardMaterial: OrbitConfig.CardMaterial = OrbitConfig.cardMaterial
    @State private var lockRingToScreenCenter: Bool = OrbitConfig.lockRingToScreenCenter
    @State private var lockRingItemsUpright: Bool = OrbitConfig.lockRingItemsUpright
    @State private var clipboardRingUsesLiquidGlass: Bool = OrbitConfig.clipboardRingUsesLiquidGlass
    @State private var ringAnimationSpeed: Double = OrbitConfig.ringAnimationSpeed
    @AppStorage(OrbitConfig.DefaultsKey.checksForUpdates, store: OrbitConfig.defaults) private var checksForUpdates = true
    @AppStorage(OrbitConfig.DefaultsKey.hoverFeedback, store: OrbitConfig.defaults) private var hoverFeedback = true
    @State private var launchAtLoginEnabled = false
    @State private var isLaunchAtLoginSupported = LaunchAtLoginManager.isSupported

    var body: some View {
        Form {
            SettingsStatusSection()

            Section {
                Picker("settings.trigger.modifier", selection: $triggerModifier) {
                    ForEach(TriggerModifier.allCases) { modifier in
                        Text(modifier.localizedName).tag(modifier)
                    }
                }
                .accessibilityIdentifier("settings.trigger.modifier")
                Picker("settings.trigger.mode", selection: $modifierTriggerMode) {
                    ForEach(ModifierTriggerMode.allCases) { mode in
                        Text(mode.localizedName).tag(mode)
                    }
                }
                .disabled(triggerModifier == .disabled)
                .accessibilityIdentifier("settings.trigger.mode")
                .onChange(of: modifierTriggerMode) { _, newValue in
                    OrbitConfig.modifierTriggerMode = newValue
                }
                if modifierTriggerMode == .doubleTapAndHold {
                    SettingsHint("settings.trigger.double_tap_hint")
                }

                SettingsSlider(
                    title: "settings.trigger.threshold", value: $longPressThreshold, range: 100 ... 300, step: 10,
                    valueText: String(format: NSLocalizedString("settings.long_press_value", comment: ""), Int(longPressThreshold))
                )
                .disabled(triggerModifier == .disabled)
                .opacity(triggerModifier == .disabled ? 0.5 : 1)
                .onChange(of: longPressThreshold) { _, newValue in
                    OrbitConfig.longPressThreshold = newValue
                }
                .onChange(of: triggerModifier) { _, newValue in
                    OrbitConfig.triggerModifier = newValue
                }

                Toggle(isOn: $isCmdTabShortcutEnabled) {
                    HStack {
                        Text("settings.trigger.cmdtab")
                        Spacer()
                        Text(OrbitConfig.cmdTabShortcut.displayString)
                            .font(.system(.body, design: .monospaced))
                            .foregroundColor(isCmdTabShortcutEnabled ? .primary : .secondary)
                    }
                }
                .onChange(of: isCmdTabShortcutEnabled) { _, newValue in
                    OrbitConfig.isCmdTabShortcutEnabled = newValue
                }

                ShortcutRecorderView(shortcut: $customShortcut)
                    .onChange(of: customShortcut) { _, newValue in
                        OrbitConfig.customShortcut = newValue
                    }
            } header: {
                Text("settings.section.trigger")
            } footer: {
                SettingsHint("settings.trigger.shift_toggle_hint")
            }

            AppListSettingsView()

            Section("settings.section.appearance") {
                Picker("settings.card_size", selection: $cardSize) {
                    ForEach(CardSize.allCases, id: \.self) { size in
                        Text(size.localizedName).tag(size)
                    }
                }
                .onChange(of: cardSize) { _, newValue in
                    OrbitConfig.cardSize = newValue
                }

                Picker("settings.card_material", selection: $cardMaterial) {
                    ForEach(OrbitConfig.availableCardMaterials) { material in
                        Text(material.localizedName).tag(material)
                    }
                }
                .onChange(of: cardMaterial) { _, newValue in
                    OrbitConfig.cardMaterial = newValue
                }

                if cardMaterial == .liquidGlass {
                    Toggle("settings.clipboard_liquid_glass", isOn: $clipboardRingUsesLiquidGlass)
                        .onChange(of: clipboardRingUsesLiquidGlass) { _, newValue in
                            OrbitConfig.clipboardRingUsesLiquidGlass = newValue
                        }
                }

                Toggle("settings.ring_centered", isOn: $lockRingToScreenCenter)
                    .onChange(of: lockRingToScreenCenter) { _, newValue in
                        OrbitConfig.lockRingToScreenCenter = newValue
                    }

                Toggle("settings.ring_icons_upright", isOn: $lockRingItemsUpright)
                    .onChange(of: lockRingItemsUpright) { _, newValue in
                        OrbitConfig.lockRingItemsUpright = newValue
                    }

                SettingsSlider(
                    title: "settings.ring_animation_speed", value: $ringAnimationSpeed, range: 0.5 ... 2.0, step: 0.1,
                    valueText: String(format: NSLocalizedString("settings.ring_animation_speed_value", comment: ""), ringAnimationSpeed)
                )
                .onChange(of: ringAnimationSpeed) { _, newValue in
                    OrbitConfig.ringAnimationSpeed = newValue
                }

                VStack(alignment: .leading, spacing: 2) {
                    Toggle("settings.hover_feedback", isOn: $hoverFeedback)
                        .accessibilityIdentifier("settings.hover_feedback")
                    SettingsHint("settings.hover_feedback_hint")
                }
            }

            Section("settings.section.launch") {
                if isLaunchAtLoginSupported {
                    Toggle("settings.launch_at_login", isOn: Binding(
                        get: { launchAtLoginEnabled },
                        set: { newValue in
                            do {
                                try LaunchAtLoginManager.setEnabled(newValue)
                                launchAtLoginEnabled = newValue
                            } catch {
                                launchAtLoginEnabled = LaunchAtLoginManager.refreshStatus()
                            }
                        }
                    ))
                    .disabled(OrbitConfig.defaults !== UserDefaults.standard)
                } else {
                    Text("settings.launch_at_login.unsupported")
                        .foregroundColor(.secondary)
                }
                Toggle("settings.update.automatic", isOn: $checksForUpdates)
                    .accessibilityIdentifier("settings.update.automatic")
            }

            Section("settings.section.usage") {
                VStack(alignment: .leading, spacing: 9) {
                    Label(usageLine1, systemImage: "command")
                    Label("settings.usage.line2", systemImage: "arrow.left.arrow.right")
                    Label("settings.usage.scroll", systemImage: "computermouse")
                    Label("settings.usage.line3", systemImage: "keyboard")
                    if customShortcut?.modifiers.isEmpty == true {
                        Label("settings.usage.function", systemImage: "fn")
                    } else {
                        Label("settings.usage.line4", systemImage: "hand.raised")
                    }
                    Label("settings.usage.clipboard", systemImage: "doc.on.clipboard")
                    Label("settings.usage.cancel", systemImage: "escape")
                }
                .labelStyle(SettingsGuideLabelStyle())
                .padding(.vertical, 4)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 720)
        .onAppear {
            longPressThreshold = OrbitConfig.longPressThreshold
            triggerModifier = OrbitConfig.triggerModifier
            modifierTriggerMode = OrbitConfig.modifierTriggerMode
            customShortcut = OrbitConfig.customShortcut
            cardSize = OrbitConfig.cardSize
            cardMaterial = OrbitConfig.cardMaterial
            lockRingToScreenCenter = OrbitConfig.lockRingToScreenCenter
            lockRingItemsUpright = OrbitConfig.lockRingItemsUpright
            clipboardRingUsesLiquidGlass = OrbitConfig.clipboardRingUsesLiquidGlass
            ringAnimationSpeed = OrbitConfig.ringAnimationSpeed
            isCmdTabShortcutEnabled = OrbitConfig.isCmdTabShortcutEnabled
            isLaunchAtLoginSupported = LaunchAtLoginManager.isSupported
            if isLaunchAtLoginSupported {
                launchAtLoginEnabled = LaunchAtLoginManager.refreshStatus()
            }
        }
    }

    private var usageLine1: String {
        OrbitConfig.triggerHelpText(
            longPressKey: "settings.usage.line1",
            shortcutKey: "settings.usage.line1.custom",
            disabledKey: "settings.usage.line1.disabled"
        )
    }
}

struct SettingsHint: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Every slider starts and ends at the same place, whatever its title and value say.
private struct SettingsSlider: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let valueText: String

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Slider(value: $value, in: range, step: step) { Text(title) }
                    .labelsHidden()
                    .frame(width: 150)
                Text(valueText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 60, alignment: .trailing)
            }
        }
    }
}

private struct SettingsGuideLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            configuration.icon
                .foregroundStyle(.secondary)
                .frame(width: 20)
            configuration.title
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}
