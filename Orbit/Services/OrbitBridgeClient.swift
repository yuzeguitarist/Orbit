//
//  OrbitBridgeClient.swift
//  Orbit
//
//  HTTP bridge client for Deck
//

import Foundation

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

    private let session: URLSession
    private let tokenFileURL: URL

    init(session: URLSession, tokenFileURL: URL) {
        self.session = session
        self.tokenFileURL = tokenFileURL
    }

    private func loadToken() -> String? {
        guard let contents = try? String(contentsOf: tokenFileURL, encoding: .utf8) else { return nil }
        let token = contents.trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }

    @concurrent
    func health() async throws -> String {
        let data = try await request("/orbit/health")
        guard data == Data("ok".utf8) else { throw OrbitBridgeError.invalidResponse }
        return "ok"
    }

    @concurrent
    func fetchRecentItems(limit: Int) async throws -> [OrbitClipboardSummary] {
        let limitQuery = URLQueryItem(name: "limit", value: String(limit))
        let data: Data
        do {
            data = try await request("/orbit/recent", query: limitQuery)
        } catch OrbitBridgeError.unavailable {
            // Deck opens its listener only after detecting Orbit. Allow that startup once.
            try await Task.sleep(for: .milliseconds(200))
            data = try await request("/orbit/recent", query: limitQuery)
        }
        let items = try decode([OrbitClipboardSummary].self, from: data)
        guard items.count <= limit, Set(items.map(\.uniqueId)).count == items.count,
              items.allSatisfy({ !$0.uniqueId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        else { throw OrbitBridgeError.invalidResponse }
        return items
    }

    @concurrent
    func fetchItemPayload(_ uniqueId: String) async throws -> OrbitClipboardPayload {
        let query = URLQueryItem(name: "uniqueId", value: uniqueId)
        let data = try await request("/orbit/item", query: query)
        let payload = try decode(OrbitClipboardPayload.self, from: data)
        guard payload.uniqueId == uniqueId else { throw OrbitBridgeError.invalidResponse }
        return payload
    }

    @concurrent
    func deleteItems(_ uniqueIds: [String]) async throws {
        let body = try JSONEncoder().encode(["uniqueIds": uniqueIds])
        _ = try await mutate("/orbit/delete", body: body)
    }

    @concurrent
    func copyItem(_ uniqueId: String) async throws -> Int {
        let body = try JSONEncoder().encode(["uniqueId": uniqueId])
        let reply = try await mutate("/orbit/copy", body: body)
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

    private func mutate(_ path: String, body: Data) async throws -> MutationReply {
        let data = try await request(path, body: body)
        let reply = try decode(MutationReply.self, from: data)
        guard reply.success else { throw OrbitBridgeError.actionFailed }
        return reply
    }

    private func request(_ path: String, query: URLQueryItem? = nil, body: Data? = nil) async throws -> Data {
        try Task.checkCancellation()
        guard let token = loadToken() else { throw OrbitBridgeError.unavailable }
        var components = URLComponents(string: "http://127.0.0.1:53129")!
        components.path = path
        components.queryItems = query.map { [$0] }
        guard let url = components.url else { throw OrbitBridgeError.invalidResponse }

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
            (data, response) = try await session.data(for: request, delegate: NoRedirect())
        } catch URLError.cannotConnectToHost {
            throw OrbitBridgeError.unavailable
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw OrbitBridgeError.invalidResponse }
        switch http.statusCode {
        case 200:
            // Older Deck builds can change the clipboard before Orbit can reject the copy receipt.
            if path == "/orbit/recent", http.value(forHTTPHeaderField: "Orbit-Bridge-Version") != "2" {
                throw OrbitBridgeError.incompatibleVersion
            }
            return data
        case 401, 403: throw OrbitBridgeError.unauthorized
        case 400, 500: throw OrbitBridgeError.actionFailed
        default: throw OrbitBridgeError.httpError(http.statusCode)
        }
    }

    // The local bridge has no redirects. Do not send its token to another endpoint.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}
