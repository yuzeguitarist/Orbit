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
    nonisolated let id: String
    nonisolated let name: String
    nonisolated let firstLetter: Character?
    nonisolated let bundleURL: URL?
    nonisolated let processIdentifier: pid_t

    // 规则使用应用 ID；操作必须绑定到展示时的实例，避免 PID 被复用。
    nonisolated private let application: NSRunningApplication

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

    // `firstLetter(of:)` is a pure, locale-independent function of a name string.
    // Non-ASCII names invoke ICU transliteration; NSCache avoids repeating it across snapshots.
    private nonisolated final class LetterBox: NSObject {
        let letter: Character?
        init(_ letter: Character?) { self.letter = letter }
    }
    private nonisolated(unsafe) static let transliteratedLetterCache = NSCache<NSString, LetterBox>()

    /// 展示快照和键盘导航共用同一次转写。
    private nonisolated static func firstLetter(of name: String) -> Character? {
        // ASCII bytes are fixed points of Latin transliteration and diacritic stripping:
        // ASCII letters stay identical and ASCII non-letters never produce letters.
        var contiguous = name
        contiguous.makeContiguousUTF8()
        let utf8 = contiguous.utf8
        let scan: Int? = utf8.withContiguousStorageIfAvailable { buf in
            var i = 0
            let count = buf.count
            while i < count {
                let byte = buf[i]
                if byte < 0x80 {
                    if byte >= 0x41 && byte <= 0x5A {
                        return -Int(byte)
                    }
                    if byte >= 0x61 && byte <= 0x7A {
                        return -Int(byte &- 32)
                    }
                    i &+= 1
                } else {
                    return i
                }
            }
            return nil
        } ?? nil

        guard let result = scan else { return nil }
        if result < 0 {
            return Character(UnicodeScalar(UInt8(-result)))
        }
        let nonAsciiIndex = utf8.index(utf8.startIndex, offsetBy: result)
        let tail = String(contiguous[nonAsciiIndex...])
        let cacheKey = tail as NSString
        if let cached = transliteratedLetterCache.object(forKey: cacheKey) {
            return cached.letter
        }
        let letter = transliteratedFirstLetter(of: tail)
        transliteratedLetterCache.setObject(LetterBox(letter), forKey: cacheKey)
        return letter
    }

    private nonisolated static func transliteratedFirstLetter(of text: String) -> Character? {
        let trimmedName = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }
        let mutable = NSMutableString(string: trimmedName)
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let stripped = mutable as String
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
        let isInView = WindowVisibilityChecker.hasVisibleWindow(processIdentifier) ?? true
        if application.isHidden { application.unhide() }
        let activated: Bool
        if NSApp?.isActive == true {
            NSApp.yieldActivation(to: application)
            activated = application.activate(from: .current, options: [.activateAllWindows])
        } else {
            activated = application.activate(options: [.activateAllWindows])
        }
        guard !isInView || !activated, let url = applicationURL else { return activated }
        Self.reopen(url)
        return true
    }

    private var applicationURL: URL? {
        // Steam 等应用运行在没有 .app 扩展名的包里，直接打开只会在访达中显示文件夹。
        let installed = application.bundleIdentifier.flatMap(NSWorkspace.shared.urlForApplication(withBundleIdentifier:))
        guard let url = [bundleURL, installed].compactMap(\.self).first(where: Self.isApplication),
              // 这个包还有其他实例在运行时，请求可能送到另一个实例。
              !NSWorkspace.shared.runningApplications.contains(where: { $0 != application && [bundleURL, url].contains($0.bundleURL) })
        else { return nil }
        return url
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

    func open(_ files: [URL]) -> Bool {
        guard isCurrentInstance, let applicationURL else { return false }
        Self.openFiles(files, applicationURL)
        return true
    }

    /// 由测试替换，避免真的打开文件。
    static var openFiles: ([URL], URL) -> Void = { files, application in
        NSWorkspace.shared.open(files, withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration())
    }

    /// 仅请求正常退出，让应用保留保存文稿和取消退出的机会。
    @discardableResult
    func terminate() -> Bool {
        isCurrentInstance && application.terminate()
    }

    nonisolated static func == (lhs: AppInfo, rhs: AppInfo) -> Bool {
        lhs.application == rhs.application && lhs.processIdentifier == rhs.processIdentifier
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(application)
        hasher.combine(processIdentifier)
    }
}
