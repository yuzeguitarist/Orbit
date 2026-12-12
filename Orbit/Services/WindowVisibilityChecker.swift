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
        return bounds.width > 1 && bounds.height > 1
    }
}
