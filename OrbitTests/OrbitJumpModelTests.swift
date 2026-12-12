import Foundation
import Testing
@testable import Orbit

struct OrbitJumpModelTests {
    private static let referenceTime: TimeInterval = 1_800_000_000
    private static let secondsPerWeek: TimeInterval = 604_800

    private struct Observation {
        let count: Int
        let weeksOld: Int

        // Express weekly halves exactly in sixteenths for the generated ages.
        var sixteenths: Int { count << (4 - max(weeksOld, 0)) }
    }

    @MainActor private func orderedIDs(_ model: OrbitJumpModel, context: String, candidates: [String]) async -> [String] {
        let scores = await model.predictionScores(contextAppId: context)
        let apps = candidates.enumerated().map {
            AppInfo(id: $0.element, name: $0.element, bundleURL: nil, processIdentifier: Int32($0.offset + 1))
        }
        return AppUsageHistory().orderedApps(apps, predictionScores: scores).map(\.id)
    }

    @Test func prefetchOnlyRanksRecordedTransitionsForThisContext() async throws {
        let model = OrbitJumpModel(storageURL: nil, now: { Self.referenceTime })
        await model.recordTransition(from: "work", to: "mail")
        await model.recordTransition(from: "work", to: "browser")
        await model.recordTransition(from: "work", to: "mail")
        await model.recordTransition(from: "home", to: "editor")
        await model.recordTransition(from: "work", to: "work")
        #expect(await model.predictionScores(contextAppId: "work") == ["mail": 2, "browser": 1])
        #expect(await model.predictionScores(contextAppId: "home") == ["editor": 1])
        #expect(await model.predictionScores(contextAppId: "new").isEmpty)
    }

    @Test @MainActor func equalPrefetchedScoresKeepWorkspaceOrder() async {
        let model = OrbitJumpModel(storageURL: nil, now: { Self.referenceTime })
        await model.recordTransition(from: "work", to: "mail")
        await model.recordTransition(from: "work", to: "browser")
        let order = await orderedIDs(model, context: "work", candidates: ["mail", "other", "browser"])
        #expect(order == ["mail", "browser", "other"])
    }

    @Test func savedTransitionsRetainTheirWeightsAfterRestart() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OrbitJumpModelTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.json")
        let model = OrbitJumpModel(storageURL: url, now: { Self.referenceTime })
        for target in ["mail", "browser", "mail"] {
            await model.recordTransition(from: "work", to: target)
        }

        let deadline = ContinuousClock.now + .seconds(5)
        while !FileManager.default.fileExists(atPath: url.path) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(FileManager.default.fileExists(atPath: url.path))
        let reopened = OrbitJumpModel(storageURL: url, now: { Self.referenceTime + Self.secondsPerWeek })
        #expect(await reopened.predictionScores(contextAppId: "work") == ["mail": 1, "browser": 0.5])
    }

    @Test func rankingMatchesExactHalfLifeReference() async throws {
        let observations = [-1, 0, 1, 2, 4].flatMap { age in
            [0, 1, 2, 4].map { Observation(count: $0, weeksOld: age) }
        }
        var histories: [String: [String: Observation]] = [:]
        for (leftIndex, left) in observations.enumerated() {
            for (rightIndex, right) in observations.enumerated() {
                histories["\(leftIndex)-\(rightIndex)"] = ["editor": left, "browser": right]
            }
        }

        let candidateLists = [
            [],
            ["unseen-a", "unseen-b"],
            ["editor", "browser"],
            ["browser", "editor"],
            ["unseen-a", "editor", "browser", "editor", "unseen-b"],
            ["browser", "unseen-b", "browser", "editor", "unseen-a"],
        ]
        try await withModel(data: fixtureData(histories)) { model in
            for context in histories.keys.sorted() {
                let history = try #require(histories[context])
                for candidates in candidateLists {
                    // Visit exact score buckets from high to low, retaining input order within a bucket.
                    let byWeight = Dictionary(grouping: candidates) { history[$0]?.sixteenths ?? 0 }
                    let expected = (0...64).reversed().flatMap { byWeight[$0] ?? [] }
                    let actual = await orderedIDs(model, context: context, candidates: candidates)
                    #expect(actual == expected, "Context \(context), candidates \(candidates)")
                }
            }
        }
    }

    @Test func rankingPreservesMultiplicityTiesAndContextIsolation() async throws {
        let histories = [
            "work": ["mail": Observation(count: 1, weeksOld: 0), "editor": Observation(count: 2, weeksOld: 1)],
            "home": ["browser": Observation(count: 4, weeksOld: 0)],
        ]
        let ids = ["mail", "editor", "browser", "unseen"]
        try await withModel(data: fixtureData(histories)) { model in
            for first in ids {
                for second in ids {
                    for third in ids {
                        let candidates = [first, second, third]
                        let ranked = await orderedIDs(model, context: "work", candidates: candidates)
                        let known: Set = ["mail", "editor"]
                        let traced = candidates.filter { known.contains($0) }
                        let untraced = candidates.filter { !known.contains($0) }

                        #expect(ranked.sorted() == candidates.sorted())
                        #expect(Array(ranked.prefix(traced.count)) == traced)
                        #expect(Array(ranked.dropFirst(traced.count)) == untraced)

                        let home = await orderedIDs(model, context: "home", candidates: candidates)
                        #expect(home == candidates.filter { $0 == "browser" } + candidates.filter { $0 != "browser" })

                        let unrecorded = await orderedIDs(model, context: "unrecorded", candidates: candidates)
                        #expect(unrecorded == candidates)
                    }
                }
            }
        }
    }

    @Test func invalidHistoryPreservesCandidateOrder() async throws {
        try await withModel(data: Data(#"{"version":1,"transitions":null}"#.utf8)) { model in
            let candidates = ["editor", "browser", "editor"]
            let ranked = await orderedIDs(model, context: "work", candidates: candidates)
            #expect(ranked == candidates)
        }
    }

    private func fixtureData(_ histories: [String: [String: Observation]]) throws -> Data {
        let transitions = histories.mapValues { history in
            history.mapValues { observation in
                [
                    "count": Double(observation.count),
                    "lastUpdated": Self.referenceTime - Double(observation.weeksOld) * Self.secondsPerWeek,
                ]
            }
        }
        return try JSONSerialization.data(withJSONObject: ["version": 1, "transitions": transitions])
    }

    private func withModel(data: Data, check: (OrbitJumpModel) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OrbitJumpModelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storageURL = directory.appendingPathComponent("history.json")
        try data.write(to: storageURL)
        try await check(OrbitJumpModel(storageURL: storageURL, now: { Self.referenceTime }))
    }
}
