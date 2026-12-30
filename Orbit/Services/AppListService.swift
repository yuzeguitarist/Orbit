//
//  AppListService.swift
//  Orbit
//
//  Created by Yuze Pan on 1/7/26.
//

import AppKit
import Foundation

struct AppUsageHistory {
    private nonisolated struct OrderKey {
        let index: Int
        let sequence: Int
        let score: Double
    }

    private(set) var recentApps: [AppInfo] = []
    private var activationOrder: [AppInfo: Int] = [:]
    private var nextSequence = 0

    var pendingJump: (from: String, to: AppInfo)?

    @discardableResult
    mutating func recordActivation(_ app: AppInfo) -> String? {
        let origin = pendingJump?.to == app ? pendingJump?.from : nil
        pendingJump = nil
        nextSequence += 1
        if activationOrder.updateValue(nextSequence, forKey: app) != nil {
            if recentApps.first != app {
                if let existingIndex = recentApps.firstIndex(of: app) {
                    recentApps.remove(at: existingIndex)
                }
                recentApps.insert(app, at: 0)
            }
        } else {
            recentApps.insert(app, at: 0)
        }
        return origin
    }

    mutating func retainRunningApps(_ apps: Set<AppInfo>) {
        guard !recentApps.isEmpty else { return }
        var writeIndex = 0
        for readIndex in recentApps.indices {
            let app = recentApps[readIndex]
            if apps.contains(app) {
                if writeIndex != readIndex {
                    recentApps[writeIndex] = app
                }
                writeIndex += 1
            } else {
                activationOrder.removeValue(forKey: app)
            }
        }
        if writeIndex < recentApps.count {
            recentApps.removeLast(recentApps.count - writeIndex)
        }
    }

    private nonisolated static func sortKeys(_ keys: inout [OrderKey]) {
        // A stable sort retains workspace order for equal scores, including unseen apps.
        keys.sort { lhs, rhs in
            if lhs.sequence != rhs.sequence { return lhs.sequence > rhs.sequence }
            return lhs.score > rhs.score
        }
    }

    func orderedApps(_ apps: [AppInfo], predictionScores: [String: Double]) -> [AppInfo] {
        guard apps.count > 1, !activationOrder.isEmpty || !predictionScores.isEmpty else {
            return apps
        }
        let hasRecent = !activationOrder.isEmpty
        let hasPredictions = !predictionScores.isEmpty
        var keys: [OrderKey] = []
        keys.reserveCapacity(apps.count)
        for index in apps.indices {
            let app = apps[index]
            let sequence = hasRecent ? (activationOrder[app] ?? 0) : 0
            let score = (sequence == 0 && hasPredictions) ? predictionScores[app.id, default: 0] : 0
            keys.append(OrderKey(index: index, sequence: sequence, score: score))
        }
        Self.sortKeys(&keys)
        var result: [AppInfo] = []
        result.reserveCapacity(apps.count)
        for key in keys {
            result.append(apps[key.index])
        }
        return result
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
        let hasExcluded = !excludedAppIDs.isEmpty
        let hasPinned = !pinnedAppIDs.isEmpty
        var filtered: [AppInfo] = []
        filtered.reserveCapacity(candidates.count)
        for candidate in candidates {
            let app = candidate.app
            guard app.processIdentifier > 0, app.processIdentifier != ownProcessIdentifier,
                  app.id != ownAppID,
                  app.processIdentifier != excludingProcessIdentifier,
                  !(hasExcluded && excludedAppIDs.contains(app.id)) else { continue }
            let isPinned = hasPinned && pinnedAppIDs.contains(app.id)
            guard candidate.activationPolicy == .regular
                || (isPinned && candidate.activationPolicy == .accessory) else { continue }
            if let windowProcessIdentifiers, !isPinned,
               !windowProcessIdentifiers.contains(app.processIdentifier) {
                continue
            }
            filtered.append(app)
        }
        let ordered = history.orderedApps(filtered, predictionScores: predictionScores)
        let limit = OrbitConfig.maxVisibleCards
        guard ordered.count > limit, hasPinned else { return ordered }

        // 保留最近应用作为快捷切换目标，固定项占用其余可见位置。
        let maxPinnedSlots = limit - 1
        var pinnedInTail = 0
        var needsPromotion = false
        for index in 1..<ordered.count {
            if pinnedAppIDs.contains(ordered[index].id) {
                if index >= limit { needsPromotion = true }
                pinnedInTail += 1
                if pinnedInTail == maxPinnedSlots { break }
            }
        }
        guard needsPromotion else { return ordered }

        var pinnedBudget = pinnedInTail
        var nonPinnedBudget = maxPinnedSlots - pinnedInTail
        var visible: [AppInfo] = []
        visible.reserveCapacity(ordered.count)
        var remaining: [AppInfo] = []
        remaining.reserveCapacity(ordered.count - limit)
        visible.append(ordered[0])
        for index in 1..<ordered.count {
            let app = ordered[index]
            if pinnedAppIDs.contains(app.id) {
                if pinnedBudget > 0 {
                    pinnedBudget -= 1
                    visible.append(app)
                } else {
                    remaining.append(app)
                }
            } else if nonPinnedBudget > 0 {
                nonPinnedBudget -= 1
                visible.append(app)
            } else {
                remaining.append(app)
            }
        }
        visible.append(contentsOf: remaining)
        return visible
    }
}

/// 获取和管理正在运行的应用列表
final class AppListService {
    static let shared = AppListService()
    private static let ownProcessIdentifier = ProcessInfo.processInfo.processIdentifier
    private static let ownBundleIdentifier = Bundle.main.bundleIdentifier
    private static let preparedIconDimension = min(max(CardSize.extraLarge.iconSize * 2, 96), 128)
    private static let preparedIconSize = NSSize(width: preparedIconDimension, height: preparedIconDimension)
    private static let rgbColorSpace = CGColorSpaceCreateDeviceRGB()

    private struct CachedAppInfo {
        let application: NSRunningApplication
        let pid: pid_t
        let localizedName: String?
        let bundleIdentifier: String?
        let bundleURL: URL?
        let info: AppInfo
    }

    private let iconCache = NSCache<NSString, NSImage>()
    private let fallbackIcon = NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
    private var usageHistory = AppUsageHistory()
    private var appInfoCache: [ObjectIdentifier: CachedAppInfo] = [:]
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

    private func cachedAppInfo(for app: NSRunningApplication) -> AppInfo {
        let key = ObjectIdentifier(app)
        let pid = app.processIdentifier
        let localizedName = app.localizedName
        let bundleIdentifier = app.bundleIdentifier
        let bundleURL = app.bundleURL
        if let entry = appInfoCache[key],
           entry.application === app,
           entry.pid == pid,
           entry.localizedName == localizedName,
           entry.bundleIdentifier == bundleIdentifier,
           entry.bundleURL == bundleURL {
            return entry.info
        }
        let info = AppInfo(app)
        appInfoCache[key] = CachedAppInfo(
            application: app,
            pid: pid,
            localizedName: localizedName,
            bundleIdentifier: bundleIdentifier,
            bundleURL: bundleURL,
            info: info
        )
        return info
    }

    private func recordActivation(of app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard pid > 0, !app.isTerminated,
              pid != Self.ownProcessIdentifier,
              app.bundleIdentifier != Self.ownBundleIdentifier else {
            usageHistory.pendingJump = nil
            return
        }
        let info = cachedAppInfo(for: app)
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
        let activePid: pid_t?
        let activeApp: NSRunningApplication?
        if let excludingProcessIdentifier {
            activePid = excludingProcessIdentifier
            activeApp = runningApps.first { $0.processIdentifier == excludingProcessIdentifier }
        } else {
            let frontmost = workspace.frontmostApplication
            activeApp = frontmost
            activePid = frontmost?.processIdentifier
        }
        if let activeApp {
            recordActivation(of: activeApp)
        }
        let pinned = OrbitConfig.pinnedAppIDs
        let hasPinned = !pinned.isEmpty
        var candidates: [AppListCandidate] = []
        candidates.reserveCapacity(runningApps.count)
        var runningSet = Set<AppInfo>(minimumCapacity: runningApps.count)
        var liveCache: [ObjectIdentifier: CachedAppInfo] = Dictionary(minimumCapacity: runningApps.count)
        for app in runningApps {
            let policy = app.activationPolicy
            guard !app.isTerminated,
                  policy == .regular || (policy == .accessory && hasPinned && pinned.contains(Self.appIdentifier(for: app)))
            else { continue }
            let info = cachedAppInfo(for: app)
            let key = ObjectIdentifier(app)
            if let entry = appInfoCache[key] {
                liveCache[key] = entry
            }
            candidates.append(AppListCandidate(app: info, activationPolicy: policy))
            runningSet.insert(info)
        }
        appInfoCache = liveCache
        usageHistory.retainRunningApps(runningSet)
        return AppListPolicy.apps(
            from: candidates,
            excludingProcessIdentifier: activePid,
            ownAppID: Self.ownBundleIdentifier,
            ownProcessIdentifier: Self.ownProcessIdentifier,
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
        resizedImage(image, to: Self.preparedIconSize)
    }

    private func resizedImage(_ image: NSImage, to size: NSSize) -> NSImage {
        guard size.width > 0, size.height > 0 else { return image }
        guard image.size.width > size.width || image.size.height > size.height else {
            return image
        }

        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let pixelWidth = max(Int((size.width * scale).rounded(.up)), 1)
        let pixelHeight = max(Int((size.height * scale).rounded(.up)), 1)
        var proposedRect = NSRect(origin: .zero, size: size)
        guard let sourceCG = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            let empty = NSImage(size: size)
            empty.isTemplate = image.isTemplate
            return empty
        }
        if sourceCG.width <= pixelWidth && sourceCG.height <= pixelHeight {
            let prepared = NSImage(cgImage: sourceCG, size: size)
            prepared.isTemplate = image.isTemplate
            return prepared
        }
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: Self.rgbColorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return image
        }
        context.interpolationQuality = .high
        context.draw(sourceCG, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        guard let scaledCG = context.makeImage() else {
            return image
        }
        let prepared = NSImage(cgImage: scaledCG, size: size)
        prepared.isTemplate = image.isTemplate
        return prepared
    }

    private func cacheCost(for image: NSImage) -> Int {
        let width = max(Int(image.size.width.rounded(.up)), 1)
        let height = max(Int(image.size.height.rounded(.up)), 1)
        return width * height * 4
    }
}
