//
//  OrbitTests.swift
//  OrbitTests
//
//  Created by Yuze Pan on 1/7/26.
//

import Testing
import CoreGraphics
import Foundation
@testable import Orbit

struct OrbitTests {
    @Test @MainActor func shippedTranslationsIncludeTheRingAndBridgeMessages() throws {
        let bundle = Bundle(for: AppDelegate.self)
        func strings(_ language: String) throws -> [String: String] {
            let folder = try #require(bundle.resourceURL?.appending(path: "\(language).lproj"))
            let data = try Data(contentsOf: folder.appending(path: "Localizable.strings"))
            let values = try PropertyListSerialization.propertyList(from: data, format: nil)
            return try #require(values as? [String: String])
        }

        let english = try strings("en")
        for key in ["ring.drop_quit", "ring.drop_delete", "ring.drop_trash", "clipboard.deck.incompatibleVersion",
                    "clipboard.deck.unconfirmedCopy", "clipboard.deck.changed", "settings.trigger.shift_toggle_hint"] {
            #expect(english[key] != nil)
        }
        for language in ["da", "de", "eo", "fr", "ja", "ko", "nb", "ru", "zh-Hans", "zh-Hant"] {
            let localized = try strings(language)
            #expect(Set(localized.keys) == Set(english.keys), "Language \(language)")
            for (key, value) in localized {
                #expect(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(language) \(key)")
                if let original = english[key], original.contains("%") {
                    let format = /%[.0-9]*[a-zA-Z@]/
                    #expect(value.matches(of: format).map(\.output) == original.matches(of: format).map(\.output),
                            "\(language) \(key)")
                }
            }
        }
    }

    @Test @MainActor func rankedApplicationsKeepEveryProcessForADuplicateBundleIdentifier() {
        let ordered = AppUsageHistory().orderedApps(appsWithDuplicateBundleIdentifier, predictionScores: ["browser": 2, "editor": 1])
        let model = OrbitViewModel(apps: ordered)

        #expect(model.apps.map(\.processIdentifier) == [201, 101, 102])
    }

    @Test @MainActor func latePredictionKeepsTheSelectedProcess() {
        let history = AppUsageHistory()
        let candidates = appsWithDuplicateBundleIdentifier
        let model = OrbitViewModel(apps: history.orderedApps(candidates, predictionScores: [:]))
        model.selectByIndex(0)

        let nextPresentation = history.orderedApps(candidates, predictionScores: ["browser": 2, "editor": 1])

        #expect(nextPresentation.first?.processIdentifier == 201)
        #expect(model.apps.map(\.processIdentifier) == [101, 201, 102])
        #expect(model.selectedApp?.processIdentifier == 101)
    }

    @Test @MainActor func cardDragStateRenderingEquivalenceOnlyCoalescesSubpixelDrag() async throws {
        let current = CardDragState.dragging(offset: CGSize(width: 10, height: 20))

        #expect(current.isEquivalentForRendering(to: .dragging(offset: CGSize(width: 10.25, height: 20.25))))
        #expect(!current.isEquivalentForRendering(to: .dragging(offset: CGSize(width: 11, height: 20))))
        #expect(!current.isEquivalentForRendering(to: .nearVortex(offset: CGSize(width: 10.25, height: 20.25))))
        #expect(!CardDragState.releasedInVortex(offset: .zero).isEquivalentForRendering(to: .releasedInVortex(offset: CGSize(width: 0.25, height: 0.25))))
    }

    @Test @MainActor func arcLayoutPrecomputedValuesMatchExistingGeometryFormula() async throws {
        let layout = ArcLayout(index: 2, totalCount: 9, selectedIndex: 1, animationProgress: 1)
        let expectedOrbitAngle = 52.0 // 9 cards use 26 degrees per step.

        #expect(abs(layout.orbitAngle - expectedOrbitAngle) < 0.0001)
        #expect(abs(layout.cardRotation - (-expectedOrbitAngle * 0.04)) < 0.0001)
        #expect(layout.zIndex == 7)
    }

    @MainActor private var appsWithDuplicateBundleIdentifier: [AppInfo] {
        [
            AppInfo(id: "editor", name: "Editor", bundleURL: nil, processIdentifier: 101),
            AppInfo(id: "browser", name: "Browser", bundleURL: nil, processIdentifier: 201),
            AppInfo(id: "editor", name: "Editor", bundleURL: nil, processIdentifier: 102),
        ]
    }

}
