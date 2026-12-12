//
//  OrbitApp.swift
//  Orbit
//
//  Created by Yuze Pan on 1/7/26.
//

import AppKit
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
        updateStatusItemVisibility()
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: OrbitConfig.defaults, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateStatusItemVisibility() }
        }

        if let button = statusItem?.button {
            let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
                let center = NSPoint(x: rect.midX, y: rect.midY)
                NSColor.black.setStroke()
                for (start, end) in [(55, 125), (140, 400)] {
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter: center, radius: 6, startAngle: CGFloat(start), endAngle: CGFloat(end))
                    arc.lineWidth = 4
                    arc.stroke()
                }
                return true
            }
            image.isTemplate = true
            image.accessibilityDescription = "Orbit"
            button.image = image
            button.action = #selector(showMenu)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    private func updateStatusItemVisibility() {
        let visible = !OrbitConfig.defaults.bool(forKey: OrbitConfig.DefaultsKey.hideMenuBarIcon)
        if statusItem?.isVisible != visible { statusItem?.isVisible = visible }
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
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 700),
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
        NSApp.activate()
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
    @ObservedObject private var hotKeyService = HotKeyService.shared
    @AppStorage(OrbitConfig.DefaultsKey.hideMenuBarIcon, store: OrbitConfig.defaults) private var hideMenuBarIcon = false
    @AppStorage(OrbitConfig.DefaultsKey.hoverFeedback, store: OrbitConfig.defaults) private var hoverFeedback = false
    @State private var launchAtLoginEnabled = false
    @State private var isLaunchAtLoginSupported = LaunchAtLoginManager.isSupported

    var body: some View {
        let hasPermission = hotKeyService.hasPermission
        Form {
            Section {
                HStack {
                    Image(systemName: hasPermission ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundColor(hasPermission ? .green : .orange)
                    Text(hasPermission ? "settings.permission.granted" : "settings.permission.required")
                    Spacer()
                    if !hasPermission {
                        Button("settings.permission.authorize") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }

            Section("settings.section.trigger") {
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
                    Text("settings.trigger.double_tap_hint")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Text("settings.trigger.shift_toggle_hint")
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack {
                    Text("settings.trigger.threshold")
                    Slider(value: $longPressThreshold, in: 100 ... 300, step: 10)
                    Text(String(
                        format: NSLocalizedString("settings.long_press_value", comment: ""),
                        Int(longPressThreshold)
                    ))
                        .frame(width: 55)
                        .monospacedDigit()
                }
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

                if OrbitConfig.isLiquidGlassAvailable {
                    Toggle("settings.clipboard_liquid_glass", isOn: $clipboardRingUsesLiquidGlass)
                        .disabled(cardMaterial != .liquidGlass)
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

                Toggle("settings.hover_feedback", isOn: $hoverFeedback)
                    .accessibilityIdentifier("settings.hover_feedback")
                Toggle("settings.hide_menu_icon", isOn: $hideMenuBarIcon)
                    .accessibilityIdentifier("settings.hide_menu_icon")
                if hideMenuBarIcon {
                    Text("settings.hide_menu_icon_hint")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Text("settings.ring_animation_speed")
                    Slider(value: $ringAnimationSpeed, in: 0.5 ... 2.0, step: 0.1)
                    Text(String(
                        format: NSLocalizedString("settings.ring_animation_speed_value", comment: ""),
                        ringAnimationSpeed
                    ))
                        .frame(width: 50)
                        .monospacedDigit()
                }
                .onChange(of: ringAnimationSpeed) { _, newValue in
                    OrbitConfig.ringAnimationSpeed = newValue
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
            }

            Section("settings.section.usage") {
                Text(usageLine1)
                Text("settings.usage.line2")
                Text("settings.usage.line3")
                if customShortcut?.modifiers.isEmpty == true {
                    Text("settings.usage.function")
                } else {
                    Text("settings.usage.line4")
                }
                Text("settings.usage.clipboard")
                Text("settings.usage.cancel")
            }
            .foregroundColor(.secondary)
            .font(.callout)
        }
        .formStyle(.grouped)
        .frame(width: 470, height: 690)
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
