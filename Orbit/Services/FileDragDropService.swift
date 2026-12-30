//
//  FileDragDropService.swift
//  Orbit
//
//  Created by Claude on 1/8/26.
//

import AppKit
import Darwin
import Foundation

/// 文件拖放处理服务
/// 提供 AirDrop 分享和废纸篓移动功能
@MainActor
final class FileDragDropService {
    static let shared = FileDragDropService()

    private init() {}

    // MARK: - AirDrop

    /// 拖放结果表示分享能否发起，收件人仍由用户在系统面板中选择。
    func shareViaAirDrop(urls: [URL]) -> Bool {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: urls) else { return false }
        DispatchQueue.main.async { service.perform(withItems: urls) }
        return true
    }

    // MARK: - Trash

    func moveToTrash(urls: [URL]) -> Bool {
        guard !urls.isEmpty, urls.allSatisfy({ isValidFile($0) }) else { return false }
        var allMoved = true
        for url in urls {
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            } catch {
                allMoved = false
                NSLog("Orbit: failed to move a dropped item to Trash (error %ld)", (error as NSError).code)
            }
        }
        return allMoved
    }

    /// 使用 NSWorkspace 移动文件到废纸篓（备选方案）
    /// - Parameters:
    ///   - urls: 要移动的文件 URLs
    ///   - completion: 完成回调
    func moveToTrashViaWorkspace(urls: [URL], completion: @escaping @MainActor @Sendable (Bool, Error?) -> Void) {
        guard !urls.isEmpty else {
            completion(true, nil)
            return
        }

        NSWorkspace.shared.recycle(urls) { trashedURLs, error in
            if let error = error {
                print("FileDragDropService: Workspace recycle failed: \(error)")
                Task { @MainActor in
                    completion(false, error)
                }
            } else {
                print("FileDragDropService: Recycled \(trashedURLs.count) file(s) via Workspace")
                Task { @MainActor in
                    completion(true, nil)
                }
            }
        }
    }

    // MARK: - Helpers

    /// 从 NSDraggingInfo 中提取文件 URLs
    /// - Parameter info: 拖拽信息
    /// - Returns: 文件 URL 数组，如果没有文件则返回 nil
    func extractFileURLs(from info: NSDraggingInfo) -> [URL]? {
        let pasteboard = info.draggingPasteboard

        // 尝试读取文件 URLs
        guard let items = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] else {
            return nil
        }

        // 过滤掉非文件 URL
        let fileURLs = items.filter { $0.isFileURL }
        return fileURLs.isEmpty ? nil : fileURLs
    }

    /// 检查 URL 是否是有效的文件
    /// - Parameter url: 要检查的 URL
    /// - Returns: 是否是有效文件
    func isValidFile(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }

        // Trash the directory entry itself, including a dangling symbolic link.
        var status = stat()
        return url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return lstat(path, &status) == 0
        }
    }
}
