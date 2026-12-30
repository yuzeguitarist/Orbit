import AppKit
import Foundation
import os.lock

/// Trackpad taps for the ring. Macs without a Force Touch trackpad, and fingers off the trackpad, feel nothing.
enum Haptics {
    enum Event {
        /// The selection moved to another card.
        case selection
        /// A dragged item reached the centre, or the action offered there changed.
        case threshold
        /// A drop was accepted.
        case drop
    }

    private final class EnabledCache {
        private var cached: Bool?
        private let dirty = OSAllocatedUnfairLock(initialState: true)
        private var observer: NSObjectProtocol?

        init() {
            let dirtyLock = dirty
            observer = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: nil,
                queue: nil
            ) { _ in
                dirtyLock.withLock { $0 = true }
            }
        }

        func isEnabled() -> Bool {
            if let cached, !dirty.withLock({ $0 }) {
                return cached
            }
            dirty.withLock { $0 = false }
            let value = OrbitConfig.defaults.object(forKey: OrbitConfig.DefaultsKey.hoverFeedback) as? Bool ?? true
            cached = value
            return value
        }
    }

    private static let enabledCache = EnabledCache()

    static var isEnabled: Bool {
        enabledCache.isEnabled()
    }

    /// Replaced by tests, which cannot feel the trackpad.
    static var perform: (Event) -> Void = { event in
        let pattern: NSHapticFeedbackManager.FeedbackPattern = switch event {
        case .selection: .alignment
        case .threshold: .levelChange
        case .drop: .generic
        }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    static func play(_ event: Event) {
        guard isEnabled else { return }
        perform(event)
    }
}
