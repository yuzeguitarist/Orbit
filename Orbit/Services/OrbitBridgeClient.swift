//
//  OrbitBridgeClient.swift
//  Orbit
//
//  HTTP bridge client for Deck
//

import Darwin
import Foundation
import os.lock

nonisolated enum OrbitBridgeError: LocalizedError, Equatable {
    case unavailable
    case unauthorized
    case incompatibleVersion
    case actionFailed
    case unconfirmedCopy
    case invalidResponse
    case httpError(Int)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return NSLocalizedString("clipboard.deck.unavailable", comment: "")
        case .unauthorized:
            return NSLocalizedString("clipboard.deck.authorization", comment: "")
        case .incompatibleVersion:
            return NSLocalizedString("clipboard.deck.incompatibleVersion", comment: "")
        case .actionFailed:
            return NSLocalizedString("clipboard.deck.actionFailed", comment: "")
        case .unconfirmedCopy:
            return NSLocalizedString("clipboard.deck.unconfirmedCopy", comment: "")
        case .invalidResponse:
            return NSLocalizedString("clipboard.deck.invalidResponse", comment: "")
        case .httpError(let code):
            return "HTTP \(code) – \(HTTPURLResponse.localizedString(forStatusCode: code))"
        }
    }
}

nonisolated final class OrbitBridgeClient: Sendable {
    static let shared: OrbitBridgeClient = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        // Reads may need to wait for the user to authenticate in Deck.
        config.timeoutIntervalForResource = 30
        let token = URL.applicationSupportDirectory
            .appending(path: "Deck/orbit_bridge_token")
        return OrbitBridgeClient(session: URLSession(configuration: config), tokenFileURL: token)
    }()

    private static let noRedirect = NoRedirect()
    private static let baseComponents = URLComponents(string: "http://127.0.0.1:53129")!
    private static let healthURL = URL(string: "http://127.0.0.1:53129/orbit/health")!
    private static let copyURL = URL(string: "http://127.0.0.1:53129/orbit/copy")!
    private static let deleteURL = URL(string: "http://127.0.0.1:53129/orbit/delete")!
    private static let whitespaceAndNewlines = CharacterSet.whitespacesAndNewlines

    private struct TokenCache: Sendable {
        var dev: dev_t = 0
        var ino: ino_t = 0
        var size: off_t = 0
        var mtimeSec: Int = 0
        var mtimeNsec: Int = 0
        var ctimeSec: Int = 0
        var ctimeNsec: Int = 0
        var valid = false
        var token: String?

        func matches(_ st: stat) -> Bool {
            valid && dev == st.st_dev && ino == st.st_ino && size == st.st_size
                && mtimeSec == st.st_mtimespec.tv_sec && mtimeNsec == st.st_mtimespec.tv_nsec
                && ctimeSec == st.st_ctimespec.tv_sec && ctimeNsec == st.st_ctimespec.tv_nsec
        }
    }

    private struct CopyBody: Encodable {
        let uniqueId: String
    }

    private struct DeleteBody: Encodable {
        let uniqueIds: [String]
    }

    private let session: URLSession
    private let tokenFileURL: URL
    private let tokenCache = OSAllocatedUnfairLock(initialState: TokenCache())

    init(session: URLSession, tokenFileURL: URL) {
        self.session = session
        self.tokenFileURL = tokenFileURL
    }

    private func loadToken() -> String? {
        var st = stat()
        let statOK = tokenFileURL.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return stat(path, &st) == 0
        }
        guard statOK else {
            tokenCache.withLock { $0.valid = false; $0.token = nil }
            return nil
        }

        let statSnapshot = st
        if let cached = tokenCache.withLock({ cache -> String?? in
            cache.matches(statSnapshot) ? .some(cache.token) : nil
        }) {
            return cached
        }

        let fd = tokenFileURL.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            return open(path, O_RDONLY)
        }
        guard fd >= 0 else {
            tokenCache.withLock { $0.valid = false; $0.token = nil }
            return nil
        }
        defer { close(fd) }

        var fdStat = stat()
        guard fstat(fd, &fdStat) == 0 else {
            tokenCache.withLock { $0.valid = false; $0.token = nil }
            return nil
        }

        let fdSnapshot = fdStat
        let byteCount = Int(fdSnapshot.st_size)
        guard byteCount >= 0 else {
            tokenCache.withLock { $0.valid = false; $0.token = nil }
            return nil
        }
        var bytes = [UInt8](repeating: 0, count: byteCount)
        var totalRead = 0
        while totalRead < byteCount {
            let n = bytes.withUnsafeMutableBytes { buf in
                read(fd, buf.baseAddress!.advanced(by: totalRead), byteCount - totalRead)
            }
            if n > 0 {
                totalRead += n
            } else if n == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                tokenCache.withLock { $0.valid = false; $0.token = nil }
                return nil
            }
        }
        let token: String?
        if let contents = String(bytes: bytes.prefix(totalRead), encoding: .utf8) {
            let trimmed = contents.trimmingCharacters(in: Self.whitespaceAndNewlines)
            token = trimmed.isEmpty ? nil : trimmed
        } else {
            token = nil
        }

        if totalRead == byteCount {
            tokenCache.withLock { cache in
                cache.dev = fdSnapshot.st_dev
                cache.ino = fdSnapshot.st_ino
                cache.size = fdSnapshot.st_size
                cache.mtimeSec = fdSnapshot.st_mtimespec.tv_sec
                cache.mtimeNsec = fdSnapshot.st_mtimespec.tv_nsec
                cache.ctimeSec = fdSnapshot.st_ctimespec.tv_sec
                cache.ctimeNsec = fdSnapshot.st_ctimespec.tv_nsec
                cache.valid = true
                cache.token = token
            }
        } else {
            tokenCache.withLock { $0.valid = false; $0.token = nil }
        }
        return token
    }

    @concurrent
    func health() async throws -> String {
        let data = try await request(url: Self.healthURL, requiresBridgeVersion: false)
        guard data.elementsEqual("ok".utf8) else { throw OrbitBridgeError.invalidResponse }
        return "ok"
    }

    @concurrent
    func fetchRecentItems(limit: Int) async throws -> [OrbitClipboardSummary] {
        guard let url = URL(string: "http://127.0.0.1:53129/orbit/recent?limit=\(limit)") else {
            throw OrbitBridgeError.invalidResponse
        }
        let data: Data
        do {
            data = try await request(url: url, requiresBridgeVersion: true)
        } catch OrbitBridgeError.unavailable {
            // Deck opens its listener only after detecting Orbit. Allow that startup once.
            try await Task.sleep(for: .milliseconds(200))
            data = try await request(url: url, requiresBridgeVersion: true)
        }
        let items = try decode([OrbitClipboardSummary].self, from: data)
        guard items.count <= limit else { throw OrbitBridgeError.invalidResponse }
        var seen = Set<String>(minimumCapacity: items.count)
        for item in items {
            guard seen.insert(item.uniqueId).inserted,
                  item.uniqueId.unicodeScalars.contains(where: { !Self.whitespaceAndNewlines.contains($0) }) else {
                throw OrbitBridgeError.invalidResponse
            }
        }
        return items
    }

    @concurrent
    func fetchItemPayload(_ uniqueId: String) async throws -> OrbitClipboardPayload {
        var components = Self.baseComponents
        components.path = "/orbit/item"
        components.queryItems = [URLQueryItem(name: "uniqueId", value: uniqueId)]
        guard let url = components.url else { throw OrbitBridgeError.invalidResponse }
        let data = try await request(url: url, requiresBridgeVersion: false)
        let payload = try decode(OrbitClipboardPayload.self, from: data)
        guard payload.uniqueId == uniqueId else { throw OrbitBridgeError.invalidResponse }
        return payload
    }

    @concurrent
    func deleteItems(_ uniqueIds: [String]) async throws {
        let body = try JSONEncoder().encode(DeleteBody(uniqueIds: uniqueIds))
        _ = try await mutate(url: Self.deleteURL, body: body)
    }

    @concurrent
    func copyItem(_ uniqueId: String) async throws -> Int {
        let body = try JSONEncoder().encode(CopyBody(uniqueId: uniqueId))
        let reply = try await mutate(url: Self.copyURL, body: body)
        // Only Deck knows the revision it wrote before the HTTP response was delivered.
        guard let changeCount = reply.changeCount else { throw OrbitBridgeError.unconfirmedCopy }
        guard changeCount >= 0 else { throw OrbitBridgeError.invalidResponse }
        return changeCount
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        guard let value = try? JSONDecoder().decode(type, from: data) else {
            throw OrbitBridgeError.invalidResponse
        }
        return value
    }

    private struct MutationReply: Decodable {
        let success: Bool
        let changeCount: Int?
    }

    private func mutate(url: URL, body: Data) async throws -> MutationReply {
        let data = try await request(url: url, requiresBridgeVersion: false, body: body)
        let reply = try decode(MutationReply.self, from: data)
        guard reply.success else { throw OrbitBridgeError.actionFailed }
        return reply
    }

    private func request(url: URL, requiresBridgeVersion: Bool, body: Data? = nil) async throws -> Data {
        try Task.checkCancellation()
        guard let token = loadToken() else { throw OrbitBridgeError.unavailable }

        var request = URLRequest(url: url)
        request.setValue(token, forHTTPHeaderField: "X-Orbit-Token")
        if let body {
            // Deck permits writes only for 1.5 s. A timeout must not replay a copy or delete.
            request.timeoutInterval = 2
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: Self.noRedirect)
        } catch URLError.cannotConnectToHost {
            throw OrbitBridgeError.unavailable
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw OrbitBridgeError.invalidResponse }
        switch http.statusCode {
        case 200:
            // Older Deck builds can change the clipboard before Orbit can reject the copy receipt.
            if requiresBridgeVersion, http.value(forHTTPHeaderField: "Orbit-Bridge-Version") != "2" {
                throw OrbitBridgeError.incompatibleVersion
            }
            return data
        case 401, 403: throw OrbitBridgeError.unauthorized
        case 400, 500: throw OrbitBridgeError.actionFailed
        default: throw OrbitBridgeError.httpError(http.statusCode)
        }
    }

    // The local bridge has no redirects. Do not send its token to another endpoint.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}
