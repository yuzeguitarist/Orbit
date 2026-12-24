//
//  AppInfo.swift
//  Orbit
//
//  Created by Yuze Pan on 1/7/26.
//

import AppKit
import Foundation

/// 表示一个正在运行的应用程序信息
struct AppInfo: Hashable {
    let id: String
    let name: String
    let firstLetter: Character?
    let bundleURL: URL?
    let processIdentifier: pid_t

    // 规则使用应用 ID；操作必须绑定到展示时的实例，避免 PID 被复用。
    private let application: NSRunningApplication

    init(_ application: NSRunningApplication) {
        self.application = application
        id = AppListService.appIdentifier(for: application)
        name = application.localizedName ?? "Unknown"
        firstLetter = Self.firstLetter(of: name)
        bundleURL = application.bundleURL
        processIdentifier = application.processIdentifier
    }

    var icon: NSImage {
        AppListService.shared.icon(for: application, appID: id, bundleURL: bundleURL)
    }

    /// 展示快照和键盘导航共用同一次转写。
    private static func firstLetter(of name: String) -> Character? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }

        let latinized = trimmedName.applyingTransform(.toLatin, reverse: false) ?? trimmedName
        let stripped = latinized.applyingTransform(.stripDiacritics, reverse: false) ?? latinized
        guard let firstLetter = stripped.unicodeScalars.first(where: CharacterSet.letters.contains) else { return nil }
        return String(firstLetter).uppercased().first
    }

    private var isCurrentInstance: Bool {
        processIdentifier > 0 && !application.isTerminated
            && application.processIdentifier == processIdentifier
            && application.activationPolicy != .prohibited
    }

    func matches(_ runningApplication: NSRunningApplication?) -> Bool {
        isCurrentInstance && application == runningApplication
    }

    /// 激活只会更换前台应用。没有窗口、窗口已最小化或位于其他桌面时，画面可能毫无变化，
    /// 需要再像点击 Dock 图标那样请求应用把窗口带到眼前。
    func activate() -> Bool {
        guard isCurrentInstance else { return false }
        // 激活是异步的，窗口状态必须在请求之前读取。
        let needsReopen = needsReopen
        if application.isHidden { application.unhide() }
        let activated: Bool
        if NSApp?.isActive == true {
            NSApp.yieldActivation(to: application)
            activated = application.activate(from: .current, options: [.activateAllWindows])
        } else {
            activated = application.activate(options: [.activateAllWindows])
        }
        guard needsReopen || !activated, let url = reopenURL else { return activated }
        Self.reopen(url)
        return true
    }

    private var needsReopen: Bool {
        guard let windows = WindowVisibilityChecker.windowState(of: processIdentifier) else { return false }
        // 隐藏的应用取消隐藏后，原有窗口会自行显示。
        return application.isHidden ? !windows.exists : !windows.isOnScreen
    }

    private var reopenURL: URL? {
        // 同一个包运行多个实例时，系统可能打开另一个实例。
        guard let bundleURL,
              NSWorkspace.shared.runningApplications.filter({ $0.bundleURL == bundleURL }).count <= 1 else { return nil }
        // Steam 等应用运行在没有 .app 扩展名的包里，直接打开只会在访达中显示文件夹。
        let installed = application.bundleIdentifier.flatMap(NSWorkspace.shared.urlForApplication(withBundleIdentifier:))
        return [bundleURL, installed].compactMap(\.self).first(where: Self.isApplication)
    }

    private static func isApplication(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isApplicationKey]))?.isApplication == true
    }

    /// 由测试替换，避免真的打开应用。
    static var reopen: (URL) -> Void = { url in
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    /// 仅请求正常退出，让应用保留保存文稿和取消退出的机会。
    @discardableResult
    func terminate() -> Bool {
        isCurrentInstance && application.terminate()
    }

    static func == (lhs: AppInfo, rhs: AppInfo) -> Bool {
        lhs.application == rhs.application && lhs.processIdentifier == rhs.processIdentifier
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(application)
        hasher.combine(processIdentifier)
    }
}
