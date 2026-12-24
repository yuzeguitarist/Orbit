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

    @Test func shiftedContentIsCentredOnTheUncoveredPartOfTheCard() {
        let half = OrbitConfig.cardSize.halfWidthAtCenter
        for (offset, step) in spacingByCount.enumerated() {
            let count = offset + 1
            for index in 0..<count {
                let layout = ArcLayout(index: index, totalCount: count, selectedIndex: -1, animationProgress: 1)
                guard index > 0 else {
                    #expect(layout.contentShift == 0)
                    continue
                }
                let previousEdge = half - 2 * layout.radius * CGFloat(sin(step / 2 * .pi / 180))
                let expected = previousEdge > -half ? (previousEdge + half) / 2 : 0
                #expect(abs(layout.contentShift - expected) < positionTolerance)
                // The selected card lies on top, so nothing covers it.
                #expect(ArcLayout(index: index, totalCount: count, selectedIndex: index, animationProgress: 1).contentShift == 0)
            }
        }
    }

    @Test func contentMakesRoomForTheSelectedNeighbour() {
        let half = OrbitConfig.cardSize.halfWidthAtCenter
        let enlarged = half * OrbitConfig.selectedCardScale
        let count = 9
        func shift(_ index: Int, selected: Int) -> CGFloat {
            ArcLayout(index: index, totalCount: count, selectedIndex: selected, animationProgress: 1).contentShift
        }
        let radius = ArcLayout(index: 0, totalCount: count, selectedIndex: -1, animationProgress: 1).radius
        let spacing = 2 * radius * CGFloat(sin(spacingByCount[count - 1] / 2 * .pi / 180))
        for selected in 0..<count {
            #expect(shift(selected, selected: selected) == 0)
            if selected > 0 {
                // Covered on the right by the selected card, and on the left by its own predecessor.
                let left = selected == 1 ? -half : half - spacing
                #expect(abs(shift(selected - 1, selected: selected) - (left + spacing - enlarged) / 2) < positionTolerance)
                #expect(shift(selected - 1, selected: selected) < shift(selected - 1, selected: -1))
            }
            if selected + 1 < count {
                #expect(abs(shift(selected + 1, selected: selected) - (enlarged - spacing + half) / 2) < positionTolerance)
            }
        }
    }
}
