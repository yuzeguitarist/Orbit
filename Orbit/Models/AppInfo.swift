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

    /// 激活请求是异步的，不能用当前桌面的窗口列表判断是否需要重新打开应用。
    func activate() -> Bool {
        guard isCurrentInstance else { return false }
        if application.isHidden { application.unhide() }
        if NSApp?.isActive == true {
            NSApp.yieldActivation(to: application)
            return application.activate(from: .current, options: [.activateAllWindows])
        }
        return application.activate(options: [.activateAllWindows])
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
