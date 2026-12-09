import CoreGraphics
import Darwin
import Testing
@testable import Orbit

@MainActor
struct ArcLayoutTests {
    // The spacing changes after six and eight visible cards.
    private let spacingByCount: [Double] = [30, 30, 30, 30, 30, 30, 28, 28, 26, 26, 26, 26]
    private let positionTolerance: CGFloat = 0.000_001
    private let angleTolerance = 0.000_001

    @Test func positionsMatchAffineRotation() {
        #expect(spacingByCount.count == OrbitConfig.maxVisibleCards)
        let center = CGPoint(x: -37.25, y: 120.5)
        let baseRadius = OrbitConfig.cardSize.orbitRadius
        let progressValues = [0.0, 0.125, 0.5, 0.875, 1.0, 1.125]

        for (offset, spacing) in spacingByCount.enumerated() {
            let count = offset + 1
            let sweep = Double(offset) * spacing
            let expectedRadius = baseRadius * CGFloat(max(1, sweep / 270))

            for index in 0..<count {
                for progress in progressValues {
                    let layout = ArcLayout(index: index, totalCount: count, selectedIndex: -1, animationProgress: progress)
                    let angle = Double(index) * spacing * progress
                    let expectedPosition = CGPoint(x: 0, y: -expectedRadius)
                        .applying(CGAffineTransform(rotationAngle: CGFloat(angle * .pi / 180)))
                        .applying(CGAffineTransform(translationX: center.x, y: center.y))

                    let position = layout.cardPosition(relativeTo: center)
                    #expect(abs(position.x - expectedPosition.x) < positionTolerance, "count \(count), card \(index), progress \(progress)")
                    #expect(abs(position.y - expectedPosition.y) < positionTolerance, "count \(count), card \(index), progress \(progress)")
                    #expect(abs(layout.orbitAngle - angle) < angleTolerance)
                    #expect(abs(layout.orbitAngle + layout.cardRotation - angle * 0.96) < angleTolerance)
                    #expect(layout.zIndex == Double(count - index))
                }
            }
        }
    }

    @Test func positionsPreserveRadiusUnderTranslationAndSelection() {
        let center = CGPoint(x: 71.5, y: -39.25)

        for count in 1...spacingByCount.count {
            for index in 0..<count {
                for progress in [0.0, 0.5, 1.0, 1.125] {
                    let layout = ArcLayout(index: index, totalCount: count, selectedIndex: -1, animationProgress: progress)
                    let selected = ArcLayout(index: index, totalCount: count, selectedIndex: index, animationProgress: progress)
                    let originPosition = layout.cardPosition(relativeTo: .zero)
                    let position = layout.cardPosition(relativeTo: center)
                    let distanceFromCenter = CGFloat(hypot(Double(originPosition.x), Double(originPosition.y)))

                    #expect(abs(distanceFromCenter - layout.radius) < positionTolerance)
                    #expect(abs(position.x - center.x - originPosition.x) < positionTolerance)
                    #expect(abs(position.y - center.y - originPosition.y) < positionTolerance)
                    #expect(selected.cardPosition(relativeTo: center) == position)
                    #expect(selected.cardRotation == layout.cardRotation)
                    #expect(selected.zIndex > Double(count))
                }
            }
        }
    }

    @Test func windowKeepsItsMarginWhenRingExpands() {
        let cardSize = OrbitConfig.cardSize
        let emptyWindowSize = ArcLayout.windowSize(forAppCount: 0)
        #expect(abs(emptyWindowSize - 2 * (cardSize.orbitRadius + cardSize.cardHeight) - 50) < positionTolerance)

        for count in 1...spacingByCount.count {
            let layout = ArcLayout(index: count - 1, totalCount: count, selectedIndex: -1, animationProgress: 1)
            let windowSize = ArcLayout.windowSize(forAppCount: count)
            #expect(abs(windowSize - emptyWindowSize - 2 * (layout.radius - cardSize.orbitRadius)) < positionTolerance)
        }

        // Eleven cards span 260 degrees. Twelve cross the 270-degree expansion boundary.
        #expect(ArcLayout.windowSize(forAppCount: 11) == emptyWindowSize)
        #expect(ArcLayout.windowSize(forAppCount: 12) > emptyWindowSize)
    }
}
