//
//  WindowVisibilityChecker.swift
//  Orbit
//
//  Created by Yuze Pan on 1/7/26.
//

import CoreGraphics
import Foundation

enum WindowVisibilityChecker {
    /// 包括其他空间、隐藏和最小化的窗口；不读取窗口标题或内容。
    static func windowOwnerProcessIdentifiers() -> Set<pid_t>? {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionAll, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [NSDictionary] else { return nil }
        return windowOwnerProcessIdentifiers(in: infoList)
    }

    static func windowOwnerProcessIdentifiers(in infoList: [NSDictionary]) -> Set<pid_t> {
        var owners = Set<pid_t>()
        owners.reserveCapacity(infoList.count)
        for info in infoList {
            guard let owner = info[kCGWindowOwnerPID as String] as? Int,
                  let pid = pid_t(exactly: owner), pid > 0,
                  isApplicationWindow(info) else { continue }
            owners.insert(pid)
        }
        return owners
    }

    private static func isApplicationWindow(_ info: NSDictionary) -> Bool {
        guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
              let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
              boundsDict["X"] as? CGFloat != nil,
              boundsDict["Y"] as? CGFloat != nil,
              let width = boundsDict["Width"] as? CGFloat,
              let height = boundsDict["Height"] as? CGFloat else { return false }
        return width > 1 && height > 1
    }
}
