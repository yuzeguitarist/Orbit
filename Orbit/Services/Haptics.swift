import AppKit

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

    static var isEnabled: Bool {
        OrbitConfig.defaults.object(forKey: OrbitConfig.DefaultsKey.hoverFeedback) as? Bool ?? true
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
