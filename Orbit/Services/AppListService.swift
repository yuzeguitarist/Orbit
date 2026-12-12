//
//  AppListService.swift
//  Orbit
//
//  Created by Yuze Pan on 1/7/26.
//

import AppKit
import Foundation

struct AppUsageHistory {
    private(set) var recentApps: [AppInfo] = []

    var pendingJump: (from: String, to: AppInfo)?

    @discardableResult
    mutating func recordActivation(_ app: AppInfo) -> String? {
        let origin = pendingJump?.to == app ? pendingJump?.from : nil
        pendingJump = nil
        recentApps.removeAll { $0 == app }
        recentApps.insert(app, at: 0)
        return origin
    }

    mutating func retainRunningApps(_ apps: Set<AppInfo>) {
        recentApps.removeAll { !apps.contains($0) }
    }

    func orderedApps(_ apps: [AppInfo], predictionScores: [String: Double]) -> [AppInfo] {
        let recent = Dictionary(uniqueKeysWithValues: recentApps.enumerated().map { ($0.element, $0.offset) })
        // A stable sort retains workspace order for equal scores, including unseen apps.
        return apps.sorted { lhs, rhs in
            let left = recent[lhs] ?? Int.max
            let right = recent[rhs] ?? Int.max
            if left != right { return left < right }
            return predictionScores[lhs.id, default: 0] > predictionScores[rhs.id, default: 0]
        }
    }
}

struct AppListCandidate {
    let app: AppInfo
    let activationPolicy: NSApplication.ActivationPolicy
}

enum AppListPolicy {
    static func apps(
        from candidates: [AppListCandidate],
        excludingProcessIdentifier: pid_t?,
        ownAppID: String?,
        ownProcessIdentifier: pid_t,
        excludedAppIDs: Set<String>,
        pinnedAppIDs: Set<String>,
        windowProcessIdentifiers: Set<pid_t>?,
        history: AppUsageHistory,
        predictionScores: [String: Double] = [:]
    ) -> [AppInfo] {
        let filtered = candidates.compactMap { candidate -> AppInfo? in
            let app = candidate.app
            guard app.processIdentifier > 0, app.processIdentifier != ownProcessIdentifier,
                  app.id != ownAppID,
                  app.processIdentifier != excludingProcessIdentifier,
                  !excludedAppIDs.contains(app.id) else { return nil }
            let isPinned = pinnedAppIDs.contains(app.id)
            guard candidate.activationPolicy == .regular
                || (isPinned && candidate.activationPolicy == .accessory) else { return nil }
            if let windowProcessIdentifiers, !isPinned,
               !windowProcessIdentifiers.contains(app.processIdentifier) {
                return nil
            }
            return app
        }
        let ordered = history.orderedApps(filtered, predictionScores: predictionScores)
        let limit = OrbitConfig.maxVisibleCards
        guard ordered.count > limit, !pinnedAppIDs.isEmpty else { return ordered }

        // 保留最近应用作为快捷切换目标，固定项占用其余可见位置。
        var admittedIndices: Set<Int> = [0]
        for index in ordered.indices.dropFirst() where admittedIndices.count < limit {
            if pinnedAppIDs.contains(ordered[index].id) {
                admittedIndices.insert(index)
            }
        }
        for index in ordered.indices where admittedIndices.count < limit {
            admittedIndices.insert(index)
        }
        let visible = ordered.enumerated().filter { admittedIndices.contains($0.offset) }.map(\.element)
        let remaining = ordered.enumerated().filter { !admittedIndices.contains($0.offset) }.map(\.element)
        return visible + remaining
    }
}

/// 获取和管理正在运行的应用列表
final class AppListService {
    static let shared = AppListService()
    private let iconCache = NSCache<NSString, NSImage>()
    private let fallbackIcon = NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
    private var usageHistory = AppUsageHistory()
    private var activationObserver: Any?
    private var predictionContext: String?
    private var predictionScores: [String: Double] = [:]
    private var predictionTask: Task<Void, Never>?

    private init() {
        iconCache.countLimit = 64
        iconCache.totalCostLimit = 24 * 1024 * 1024
    }

    static func appIdentifier(for app: NSRunningApplication) -> String {
        app.bundleIdentifier ?? app.bundleURL?.path ?? String(app.processIdentifier)
    }

    /// 从启动时开始观察，确保第一次呼出前的应用切换也被记录。
    func startTracking() {
        guard activationObserver == nil else { return }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                self?.recordActivation(of: app)
            }
        }
        // Prepare the first page after launch. A new snapshot is still taken on every invocation.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for app in self.getRunningApps().prefix(OrbitConfig.maxVisibleCards) { _ = app.icon }
        }
    }

    func activate(_ target: AppInfo, from context: String?) -> Bool {
        usageHistory.pendingJump = context.map { ($0, target) }
        guard target.activate() else {
            usageHistory.pendingJump = nil
            return false
        }
        return true
    }

    private func recordActivation(of app: NSRunningApplication) {
        guard app.processIdentifier > 0, !app.isTerminated,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else {
            usageHistory.pendingJump = nil
            return
        }
        let info = AppInfo(app)
        // An accepted activation request does not guarantee a focus change.
        if let origin = usageHistory.recordActivation(info) {
            Task { await OrbitJumpModel.shared.recordTransition(from: origin, to: info.id) }
        }

        // 在应用切换时预取；展示圆环只读取已有结果，迟到的预测不能移动卡片。
        let context = info.id
        guard predictionContext != context else { return }
        predictionContext = context
        predictionScores = [:]
        predictionTask?.cancel()
        predictionTask = Task { [weak self] in
            let scores = await OrbitJumpModel.shared.predictionScores(contextAppId: context)
            guard !Task.isCancelled else { return }
            self?.predictionScores = scores
        }
    }

    /// 获取当前正在运行的普通应用列表
    /// - Parameter excludingProcessIdentifier: 需要排除的进程 ID（如当前前台应用）
    func getRunningApps(excludingProcessIdentifier: pid_t? = nil) -> [AppInfo] {
        let workspace = NSWorkspace.shared
        let runningApps = workspace.runningApplications
        let activePid = excludingProcessIdentifier ?? workspace.frontmostApplication?.processIdentifier
        let activeApp = runningApps.first { $0.processIdentifier == activePid }
        if let activeApp {
            recordActivation(of: activeApp)
        }
        let pinned = OrbitConfig.pinnedAppIDs
        let candidates = runningApps.compactMap { app -> AppListCandidate? in
            let policy = app.activationPolicy
            guard !app.isTerminated,
                  policy == .regular || (policy == .accessory && !pinned.isEmpty && pinned.contains(Self.appIdentifier(for: app)))
            else { return nil }
            return AppListCandidate(app: AppInfo(app), activationPolicy: policy)
        }
        usageHistory.retainRunningApps(Set(candidates.map(\.app)))
        return AppListPolicy.apps(
            from: candidates,
            excludingProcessIdentifier: activePid,
            ownAppID: Bundle.main.bundleIdentifier,
            ownProcessIdentifier: ProcessInfo.processInfo.processIdentifier,
            excludedAppIDs: OrbitConfig.excludedAppIDs,
            pinnedAppIDs: pinned,
            windowProcessIdentifiers: OrbitConfig.onlyAppsWithWindows ? WindowVisibilityChecker.windowOwnerProcessIdentifiers() : nil,
            history: usageHistory,
            predictionScores: activeApp.map(Self.appIdentifier) == predictionContext ? predictionScores : [:]
        )
    }

    func icon(for application: NSRunningApplication, appID: String, bundleURL: URL?) -> NSImage {
        let cacheKey = (bundleURL?.path ?? appID) as NSString
        if let cached = iconCache.object(forKey: cacheKey) {
            return cached
        }

        let preparedImage = autoreleasepool { () -> NSImage in
            let sourceIcon = application.icon
                ?? bundleURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
                ?? fallbackIcon
            return makePreparedIcon(from: sourceIcon)
        }
        iconCache.setObject(preparedImage, forKey: cacheKey, cost: cacheCost(for: preparedImage))
        return preparedImage
    }

    private func makePreparedIcon(from image: NSImage) -> NSImage {
        let targetDimension = min(max(CardSize.extraLarge.iconSize * 2, 96), 128)
        let targetSize = NSSize(width: targetDimension, height: targetDimension)
        return resizedImage(image, to: targetSize)
    }

    private func resizedImage(_ image: NSImage, to size: NSSize) -> NSImage {
        guard size.width > 0, size.height > 0 else { return image }
        guard image.size.width > size.width || image.size.height > size.height else {
            return image
        }

        let resized = NSImage(size: size)
        resized.lockFocus()
        defer { resized.unlockFocus() }

        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(
            in: NSRect(origin: .zero, size: size),
            from: NSRect(origin: .zero, size: image.size),
            operation: .copy,
            fraction: 1
        )
        resized.isTemplate = image.isTemplate
        return resized
    }

    private func cacheCost(for image: NSImage) -> Int {
        let width = max(Int(image.size.width.rounded(.up)), 1)
        let height = max(Int(image.size.height.rounded(.up)), 1)
        return width * height * 4
    }
}
