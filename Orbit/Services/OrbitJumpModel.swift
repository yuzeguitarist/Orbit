//
//  OrbitJumpModel.swift
//  Orbit
//
//  Created by Codex on 2025/02/10.
//

import Foundation

actor OrbitJumpModel {
    static let shared = OrbitJumpModel(storageURL: makeStorageURL())

    private struct TransitionStats: Codable {
        var count: Double
        var lastUpdated: TimeInterval
    }

    private struct PersistedState: Codable {
        var version: Int
        var transitions: [String: [String: TransitionStats]]
    }

    private let maxStorageBytes = 20 * 1024 * 1024
    private let countHalfLife: TimeInterval = 7 * 24 * 60 * 60
    private let saveDebounce: TimeInterval = 1.0
    private let storageURL: URL?
    private let now: @Sendable () -> TimeInterval

    private var transitions: [String: [String: TransitionStats]] = [:]
    private var isLoaded = false
    private var saveTask: Task<Void, Never>?

    init(storageURL: URL?, now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }) {
        self.storageURL = storageURL
        self.now = now
    }

    func recordTransition(from: String, to: String) async {
        guard from != to else { return }
        await loadIfNeeded()

        let now = self.now()
        Self.record(in: &transitions[from, default: [:]], to: to, now: now, halfLife: countHalfLife)

        if storageURL != nil { scheduleSave() }
    }

    private static func record(
        in toMap: inout [String: TransitionStats],
        to: String,
        now: TimeInterval,
        halfLife: TimeInterval
    ) {
        if let existing = toMap[to] {
            let decayedCount = decayed(existing, now: now, halfLife: halfLife)
            toMap[to] = TransitionStats(count: decayedCount + 1, lastUpdated: now)
        } else {
            toMap[to] = TransitionStats(count: 1, lastUpdated: now)
        }
    }

    func predictionScores(contextAppId: String) async -> [String: Double] {
        await loadIfNeeded()
        guard let targetMap = transitions[contextAppId] else { return [:] }
        let now = self.now()
        let halfLife = countHalfLife
        return targetMap.mapValues { Self.decayed($0, now: now, halfLife: halfLife) }
    }

    private func loadIfNeeded() async {
        guard !isLoaded, let storageURL else { return }
        isLoaded = true

        do {
            let data = try Data(contentsOf: storageURL)
            let state = try JSONDecoder().decode(PersistedState.self, from: data)
            transitions = state.transitions
            if data.count > maxStorageBytes {
                _ = pruneToFit(currentEncodedData: nil)
                scheduleSave()
            }
        } catch {
            transitions = [:]
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .seconds(self.saveDebounce))
            } catch {
                return
            }
            await self.saveNow()
        }
    }

    private func saveNow() async {
        guard let storageURL else { return }
        let encoder = JSONEncoder()
        let state = PersistedState(version: 1, transitions: transitions)
        guard var data = try? encoder.encode(state) else { return }

        if data.count > maxStorageBytes {
            if let prunedData = pruneToFit(currentEncodedData: data, encoder: encoder) {
                data = prunedData
            } else {
                let prunedState = PersistedState(version: 1, transitions: transitions)
                guard let prunedData = try? encoder.encode(prunedState) else { return }
                data = prunedData
            }
        }

        do {
            let directory = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: storageURL, options: [.atomic])
        } catch {
            return
        }
    }

    private func pruneToFit(currentEncodedData: Data?, encoder: JSONEncoder = JSONEncoder()) -> Data? {
        let initialData: Data
        if let currentEncodedData {
            initialData = currentEncodedData
        } else {
            let state = PersistedState(version: 1, transitions: transitions)
            guard let encoded = try? encoder.encode(state) else { return nil }
            initialData = encoded
        }
        guard initialData.count > maxStorageBytes else { return initialData }

        var totalEdges = 0
        for (_, map) in transitions { totalEdges += map.count }
        guard totalEdges > 0 else { return initialData }

        var edges: [(from: String, to: String, lastUpdated: TimeInterval)] = []
        edges.reserveCapacity(totalEdges)
        for (from, map) in transitions {
            for (to, stats) in map {
                edges.append((from, to, stats.lastUpdated))
            }
        }
        edges.sort { $0.lastUpdated < $1.lastUpdated }

        var cursor = 0
        var latestData = initialData
        var attempts = 0
        while attempts < 6 {
            let remaining = edges.count - cursor
            guard remaining > 0 else { break }
            let removeCount = max(Int(Double(remaining) * 0.1), 50)
            let actualCount = min(removeCount, remaining)
            guard actualCount > 0 else { break }

            let end = cursor + actualCount
            for index in cursor..<end {
                let edge = edges[index]
                transitions[edge.from]?[edge.to] = nil
                if transitions[edge.from]?.isEmpty == true {
                    transitions[edge.from] = nil
                }
            }
            cursor = end
            attempts += 1

            let state = PersistedState(version: 1, transitions: transitions)
            guard let data = try? encoder.encode(state) else { return nil }
            latestData = data
            if data.count <= maxStorageBytes {
                return data
            }
        }
        return latestData
    }

    private static func decayed(_ stats: TransitionStats, now: TimeInterval, halfLife: TimeInterval) -> Double {
        let elapsed = max(0, now - stats.lastUpdated)
        if elapsed == 0 {
            return stats.count
        }
        let decayFactor = pow(0.5, elapsed / halfLife)
        return stats.count * decayFactor
    }

    private static func makeStorageURL() -> URL? {
        #if DEBUG
        if ProcessInfo.processInfo.environment["ORBIT_UI_TEST_DEFAULTS_SUITE"] != nil {
            return nil
        }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("Orbit", isDirectory: true)
            .appendingPathComponent("orbit_jump_model.json")
    }
}
