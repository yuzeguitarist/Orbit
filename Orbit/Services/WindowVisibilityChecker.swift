//
//  WindowVisibilityChecker.swift
//  Orbit
//
//  Created by Yuze Pan on 1/7/26.
//

import CoreGraphics
import Foundation

nonisolated enum WindowVisibilityChecker {
    private static let ownerPIDKey = kCGWindowOwnerPID as String
    private static let layerKey = kCGWindowLayer as String
    private static let boundsKey = kCGWindowBounds as String
    private static let isOnscreenKey = kCGWindowIsOnscreen as String
    private static let alphaKey = kCGWindowAlpha as String

    /// 包括其他空间、隐藏和最小化的窗口；不读取窗口标题或内容。
    static func windowOwnerProcessIdentifiers() -> Set<pid_t>? {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionAll, .excludeDesktopElements],
            kCGNullWindowID
        ) else { return nil }
        let count = CFArrayGetCount(infoList)
        var pids = Set<pid_t>()
        for index in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(infoList, index) else { continue }
            let obj = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
            guard CFGetTypeID(obj) == CFDictionaryGetTypeID() else { continue }
            let info = Unmanaged<CFDictionary>.fromOpaque(raw).takeUnretainedValue()
            guard let owner = cfInt(info, key: kCGWindowOwnerPID),
                  let pid = pid_t(exactly: owner), pid > 0,
                  !pids.contains(pid),
                  isApplicationWindow(info) else { continue }
            pids.insert(pid)
        }
        return pids
    }

    /// 应用是否有窗口就在眼前。最小化、隐藏和位于其他桌面的窗口都不算。
    static func hasVisibleWindow(_ processIdentifier: pid_t) -> Bool? {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) else { return nil }
        let targetPID = Int(processIdentifier)
        let count = CFArrayGetCount(infoList)
        for index in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(infoList, index) else { continue }
            let obj = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
            guard CFGetTypeID(obj) == CFDictionaryGetTypeID() else { continue }
            let info = Unmanaged<CFDictionary>.fromOpaque(raw).takeUnretainedValue()
            guard cfInt(info, key: kCGWindowOwnerPID) == targetPID,
                  cfIsOnscreen(info),
                  // 完全透明的窗口用户看不见。
                  (cfDouble(info, key: kCGWindowAlpha) ?? 1) > 0,
                  isApplicationWindow(info) else { continue }
            return true
        }
        return false
    }

    static func hasVisibleWindow(_ processIdentifier: pid_t, in infoList: [[String: Any]]) -> Bool {
        let targetPID = Int(processIdentifier)
        for info in infoList {
            guard info[ownerPIDKey] as? Int == targetPID,
                  info[isOnscreenKey] as? Bool == true,
                  // 完全透明的窗口用户看不见。
                  (info[alphaKey] as? Double ?? 1) > 0,
                  isApplicationWindow(info) else { continue }
            return true
        }
        return false
    }

    static func windowOwnerProcessIdentifiers(in infoList: [[String: Any]]) -> Set<pid_t> {
        var pids = Set<pid_t>()
        for info in infoList {
            guard let owner = info[ownerPIDKey] as? Int,
                  let pid = pid_t(exactly: owner), pid > 0,
                  !pids.contains(pid),
                  isApplicationWindow(info) else { continue }
            pids.insert(pid)
        }
        return pids
    }

    private static func isApplicationWindow(_ info: CFDictionary) -> Bool {
        guard cfInt(info, key: kCGWindowLayer) == 0,
              let rawBounds = CFDictionaryGetValue(info, Unmanaged.passUnretained(kCGWindowBounds).toOpaque()) else {
            return false
        }
        let boundsObj = Unmanaged<CFTypeRef>.fromOpaque(rawBounds).takeUnretainedValue()
        guard CFGetTypeID(boundsObj) == CFDictionaryGetTypeID() else { return false }
        var bounds = CGRect.zero
        let boundsDict = Unmanaged<CFDictionary>.fromOpaque(rawBounds).takeUnretainedValue()
        guard CGRectMakeWithDictionaryRepresentation(boundsDict, &bounds) else {
            return false
        }
        return isApplicationBounds(bounds)
    }

    private static func isApplicationWindow(_ info: [String: Any]) -> Bool {
        guard let layer = info[layerKey] as? Int, layer == 0,
              let rawBounds = info[boundsKey],
              let boundsDict = rawBounds as? NSDictionary else { return false }
        var bounds = CGRect.zero
        guard CGRectMakeWithDictionaryRepresentation(boundsDict as CFDictionary, &bounds) else { return false }
        return isApplicationBounds(bounds)
    }

    private static func isApplicationBounds(_ bounds: CGRect) -> Bool {
        // 较新的系统会为每个应用保留横贯屏幕、与菜单栏等高的窗口，层级同样是 0。没有打开窗口的应用也有。
        let isMenuBarStrip = bounds.height < 50 && bounds.width >= 800
        return bounds.width > 1 && bounds.height > 1 && !isMenuBarStrip
    }

    private static func cfInt(_ dict: CFDictionary, key: CFString) -> Int? {
        guard let raw = CFDictionaryGetValue(dict, Unmanaged.passUnretained(key).toOpaque()) else { return nil }
        let obj = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
        guard CFGetTypeID(obj) == CFNumberGetTypeID() else { return nil }
        let number = Unmanaged<CFNumber>.fromOpaque(raw).takeUnretainedValue()
        if CFNumberIsFloatType(number) {
            var doubleValue: Double = 0
            return CFNumberGetValue(number, .float64Type, &doubleValue) ? Int(exactly: doubleValue) : nil
        }
        var value: Int64 = 0
        guard CFNumberGetValue(number, .sInt64Type, &value) else { return nil }
        return Int(exactly: value)
    }

    private static func cfDouble(_ dict: CFDictionary, key: CFString) -> Double? {
        guard let raw = CFDictionaryGetValue(dict, Unmanaged.passUnretained(key).toOpaque()) else { return nil }
        let obj = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
        guard CFGetTypeID(obj) == CFNumberGetTypeID() else { return nil }
        var value: Double = 0
        let number = Unmanaged<CFNumber>.fromOpaque(raw).takeUnretainedValue()
        return CFNumberGetValue(number, .float64Type, &value) ? value : nil
    }

    private static func cfIsOnscreen(_ dict: CFDictionary) -> Bool {
        guard let raw = CFDictionaryGetValue(dict, Unmanaged.passUnretained(kCGWindowIsOnscreen).toOpaque()) else {
            return false
        }
        let obj = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
        if CFGetTypeID(obj) == CFBooleanGetTypeID() {
            return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(raw).takeUnretainedValue())
        }
        return (obj as? Bool) == true
    }
}
