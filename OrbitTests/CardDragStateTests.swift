import CoreGraphics
import Testing
@testable import Orbit

@MainActor
struct CardDragStateTests {
    @Test func renderingEquivalenceMatchesPhaseAndDistanceModel() {
        let thresholds: [CGFloat] = [0.25, 0.5, 1]
        for threshold in thresholds {
            let below = threshold.nextDown
            let above = threshold.nextUp
            let coordinates = [-above, -threshold, -below, 0, below, threshold, above]

            for leftPhase in Phase.allCases {
                let left = leftPhase.state(at: .zero)
                for rightPhase in Phase.allCases {
                    for width in coordinates {
                        for height in coordinates {
                            let offset = CGSize(width: width, height: height)
                            let right = rightPhase.state(at: offset)
                            let distance = max(abs(width), abs(height))
                            let expected = leftPhase == rightPhase && leftPhase.accepts(distance, threshold: threshold)

                            #expect(
                                left.isEquivalentForRendering(to: right, movementThreshold: threshold) == expected,
                                "\(leftPhase) to \(rightPhase), offset \(offset), threshold \(threshold)"
                            )
                        }
                    }
                }
            }
        }
    }

    @Test func renderingEquivalenceIsSymmetricAndTranslationInvariant() {
        let start = CGSize(width: 12.5, height: -8.25)
        let coordinates: [CGFloat] = [-0.75, -0.5, -0.25, 0, 0.25, 0.5, 0.75]

        for leftPhase in Phase.allCases {
            let left = leftPhase.state(at: .zero)
            let translatedLeft = leftPhase.state(at: start)
            for rightPhase in Phase.allCases {
                for width in coordinates {
                    for height in coordinates {
                        let right = rightPhase.state(at: CGSize(width: width, height: height))
                        let translatedRight = rightPhase.state(at: CGSize(width: start.width + width, height: start.height + height))
                        let equivalent = left.isEquivalentForRendering(to: right)

                        #expect(right.isEquivalentForRendering(to: left) == equivalent)
                        #expect(translatedLeft.isEquivalentForRendering(to: translatedRight) == equivalent)
                    }
                }
            }
        }
    }

    private enum Phase: CaseIterable {
        case idle
        case dragging
        case nearBlackHole
        case releasedInBlackHole
        case dissolving

        @MainActor func state(at offset: CGSize) -> CardDragState {
            switch self {
            case .idle: .idle
            case .dragging: .dragging(offset: offset)
            case .nearBlackHole: .nearBlackHole(offset: offset)
            case .releasedInBlackHole: .releasedInBlackHole(offset: offset)
            case .dissolving: .dissolving(offset: offset)
            }
        }

        func accepts(_ distance: CGFloat, threshold: CGFloat) -> Bool {
            switch self {
            case .idle: true
            case .dragging, .nearBlackHole: distance < threshold
            case .releasedInBlackHole, .dissolving: distance == 0
            }
        }
    }
}
