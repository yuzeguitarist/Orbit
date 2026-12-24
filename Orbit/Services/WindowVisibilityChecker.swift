//
//  WindowVisibilityChecker.swift
//  Orbit
//
//  Created by Yuze Pan on 1/7/26.
//

import CoreGraphics

enum WindowVisibilityChecker {
    /// 包括其他空间、隐藏和最小化的窗口；不读取窗口标题或内容。
    static func windowOwnerProcessIdentifiers() -> Set<pid_t>? {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionAll, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return nil }
        return windowOwnerProcessIdentifiers(in: infoList)
    }

    /// 应用是否有窗口就在眼前。最小化、隐藏和位于其他桌面的窗口都不算。
    static func hasVisibleWindow(_ processIdentifier: pid_t) -> Bool? {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return nil }
        return hasVisibleWindow(processIdentifier, in: infoList)
    }

    static func hasVisibleWindow(_ processIdentifier: pid_t, in infoList: [[String: Any]]) -> Bool {
        infoList.contains {
            $0[kCGWindowOwnerPID as String] as? Int == Int(processIdentifier) && isApplicationWindow($0)
                && $0[kCGWindowIsOnscreen as String] as? Bool == true
                // 完全透明的窗口用户看不见。
                && $0[kCGWindowAlpha as String] as? Double ?? 1 > 0
        }
    }

    static func windowOwnerProcessIdentifiers(in infoList: [[String: Any]]) -> Set<pid_t> {
        Set(infoList.compactMap { info in
            guard let owner = info[kCGWindowOwnerPID as String] as? Int,
                  let pid = pid_t(exactly: owner), pid > 0,
                  isApplicationWindow(info) else { return nil }
            return pid
        })
    }

    private static func isApplicationWindow(_ info: [String: Any]) -> Bool {
        guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
              let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
              let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { return false }
        // 较新的系统会为每个应用保留横贯屏幕、与菜单栏等高的窗口，层级同样是 0。没有打开窗口的应用也有。
        let isMenuBarStrip = bounds.height < 50 && bounds.width >= 800
        return bounds.width > 1 && bounds.height > 1 && !isMenuBarStrip
    }
}
