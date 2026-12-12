//
//  ClipboardShareService.swift
//  Orbit
//
//  Created by Yuze Pan on 1/12/26.
//

import AppKit
import Foundation

final class ClipboardShareService: NSObject, NSSharingServiceDelegate {
    static let shared = ClipboardShareService()

    private let temporaryDirectory: URL
    private var temporaryShareURL: URL?
    private var activeService: NSSharingService?

    init(temporaryDirectory: URL = .temporaryDirectory) {
        self.temporaryDirectory = temporaryDirectory
        super.init()
    }

    func share(
        payload: OrbitClipboardPayload,
        using service: NSSharingService? = NSSharingService(named: .sendViaAirDrop),
        completion: @escaping (Bool) -> Void
    ) {
        guard activeService == nil, let service else {
            completion(false)
            return
        }

        // Reserve the share before scheduling presentation on the next main queue turn.
        activeService = service
        let items = shareItems(from: payload)
        guard !items.isEmpty, service.canPerform(withItems: items) else {
            finishActiveShare()
            completion(false)
            return
        }

        DispatchQueue.main.async {
            guard self.activeService === service else {
                completion(false)
                return
            }
            service.delegate = self
            service.perform(withItems: items)
            completion(true)
        }
    }

    private func shareItems(from payload: OrbitClipboardPayload) -> [Any] {
        switch payload.itemType {
        case .text, .richText, .color:
            if let text = payload.text, !text.isEmpty {
                if let url = makeTemporaryTextFile(text: text, baseName: "Orbit-Clipboard", fileExtension: "txt") {
                    return [url]
                }
            }
            return []

        case .code:
            if let text = payload.text, !text.isEmpty {
                let fileExtension = codeFileExtension(pasteboardType: payload.pasteboardType, text: text)
                if let url = makeTemporaryTextFile(text: text, baseName: "Orbit-Code", fileExtension: fileExtension) {
                    return [url]
                }
            }
            return []

        case .url:
            guard let urlString = payload.urlString, !urlString.isEmpty else { return [] }
            if let url = URL(string: urlString) {
                return [url]
            }
            return [urlString]

        case .file:
            guard let filePaths = payload.filePaths else { return [] }
            return filePaths
                .map { URL(fileURLWithPath: $0) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }

        case .image:
            if let filePaths = payload.filePaths, !filePaths.isEmpty {
                return filePaths
                    .map { URL(fileURLWithPath: $0) }
                    .filter { FileManager.default.fileExists(atPath: $0.path) }
            }
            if let data = payload.imageData, let image = NSImage(data: data) {
                return [image]
            }
            return []
        }
    }

    private func codeFileExtension(pasteboardType: String, text: String) -> String {
        let type = pasteboardType.lowercased()
        if type.contains("swift") { return "swift" }
        if type.contains("python") { return "py" }
        if type.contains("plist") { return "plist" }
        if type.contains("shell") || type.contains("bash") || type.contains("zsh") { return "sh" }

        let normalizedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let shebang = normalizedText.components(separatedBy: .newlines).first?.lowercased(),
           shebang.hasPrefix("#!")
        {
            if shebang.contains("python") { return "py" }
            if shebang.contains("bash") || shebang.contains("zsh") || shebang.contains("sh") { return "sh" }
        }

        let lowercaseText = normalizedText.lowercased()
        if lowercaseText.hasPrefix("<?xml"), lowercaseText.contains("<plist") { return "plist" }
        if lowercaseText.contains("import swiftui") || lowercaseText.contains("import appkit") || lowercaseText.contains("import foundation") {
            return "swift"
        }

        return "code"
    }

    private func makeTemporaryTextFile(text: String, baseName: String, fileExtension: String) -> URL? {
        let filename = "\(baseName)-\(UUID().uuidString).\(fileExtension)"
        let url = temporaryDirectory.appendingPathComponent(filename)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            temporaryShareURL = url
            return url
        } catch {
            print("ClipboardShareService: Failed to write temp file: \(error)")
            return nil
        }
    }

    func finishActiveShare() {
        activeService?.delegate = nil
        if let url = temporaryShareURL {
            try? FileManager.default.removeItem(at: url)
            temporaryShareURL = nil
        }
        activeService = nil
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        if activeService === sharingService { finishActiveShare() }
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        if activeService === sharingService { finishActiveShare() }
    }
}
