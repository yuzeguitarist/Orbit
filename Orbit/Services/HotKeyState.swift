import AppKit

/// Input decisions are independent of event taps so release/cancel ordering can be tested.
struct HotKeyState {
    struct Configuration: Equatable {
        var modifier: TriggerModifier
        var mode: ModifierTriggerMode
        var threshold: TimeInterval
        var cmdTabEnabled: Bool
        var customShortcut: TriggerShortcut?

        static var current: Configuration {
            Configuration(modifier: OrbitConfig.triggerModifier, mode: OrbitConfig.modifierTriggerMode,
                          threshold: OrbitConfig.longPressThreshold / 1000,
                          cmdTabEnabled: OrbitConfig.isCmdTabShortcutEnabled, customShortcut: OrbitConfig.customShortcut)
        }
    }

    enum Source: Equatable {
        case modifier(TriggerModifier)
        case cmdTab
        case cmdShiftTab
        case custom(TriggerShortcut)

        var notificationName: String {
            switch self {
            case .modifier: return "longPress"
            case .cmdTab: return "cmdTab"
            case .cmdShiftTab: return "cmdShiftTab"
            case .custom: return "customShortcut"
            }
        }

        /// The modifier keys that keep the ring open. Letting go of one commits the selection.
        var modifiers: NSEvent.ModifierFlags {
            switch self {
            case .modifier(let modifier): return NSEvent.ModifierFlags(rawValue: UInt(modifier.cgFlag.rawValue))
            case .cmdTab, .cmdShiftTab: return .command
            case .custom(let shortcut): return shortcut.modifiers
            }
        }
    }

    enum Action: Equatable {
        case show(Source)
        case dismiss(activate: Bool)
        case cycle(previous: Bool)
        case scheduleHold(TimeInterval)
        case cancelHold
    }

    private static let tapInterval: ClosedRange<TimeInterval> = 0...0.35

    var isVisible: Bool { activeSource != nil }
    private var activeSource: Source?
    private var ownedModifiers: NSEvent.ModifierFlags = []
    private var configuration: Configuration?
    private var modifierHeld = false
    private var interrupted = false
    private var pressStartedAt: TimeInterval?
    private var firstTapReleasedAt: TimeInterval?
    private var holdIsArmed = false
    private var consumedKeys: Set<UInt16> = []
    private var ownsShift = false
    private var shiftTapPending = false

    var usesShiftAsTrigger: Bool {
        if case .custom(let shortcut) = activeSource {
            return shortcut.modifiers.contains(.shift)
        }
        return false
    }

    mutating func reset() {
        self = HotKeyState()
    }

    mutating func cancel(presentationIsVisible: Bool = false) -> [Action] {
        var actions: [Action] = []
        cancel(presentationIsVisible: presentationIsVisible, into: &actions)
        return actions
    }

    private mutating func cancel(presentationIsVisible: Bool = false, into actions: inout [Action]) {
        let wasVisible = isVisible || presentationIsVisible
        activeSource = nil
        shiftTapPending = false
        interrupted = true
        holdIsArmed = false
        firstTapReleasedAt = nil
        if wasVisible {
            if actions.isEmpty {
                actions = [.cancelHold, .dismiss(activate: false)]
            } else {
                actions.reserveCapacity(actions.count + 2)
                actions.append(.cancelHold)
                actions.append(.dismiss(activate: false))
            }
        } else {
            actions.append(.cancelHold)
        }
    }

    mutating func flagsChanged(_ flags: NSEvent.ModifierFlags, at time: TimeInterval, config: Configuration) -> [Action] {
        var actions: [Action] = []
        updateConfiguration(config, into: &actions)
        if ownsShift, flags.contains(.shift) { shiftTapPending = false }
        if let source = activeSource {
            let required = source.modifiers
            if !required.isEmpty, !flags.contains(required) {
                activeSource = nil
                shiftTapPending = false
                actions.append(.dismiss(activate: true))
            }
        }

        let cgFlags = CGEventFlags(rawValue: UInt64(flags.rawValue))
        let pressed = config.modifier.isPressed(in: cgFlags)
        let others = config.modifier.otherModifiersPressed(in: cgFlags) || flags.contains(.shift)
        if !pressed, others { firstTapReleasedAt = nil }
        if pressed, !modifierHeld {
            modifierHeld = true
            interrupted = others || isVisible
            pressStartedAt = time
            let secondTap = firstTapReleasedAt.map { Self.tapInterval.contains(time - $0) } ?? false
            firstTapReleasedAt = nil
            if !interrupted, config.mode == .hold || secondTap {
                holdIsArmed = true
                actions.append(.scheduleHold(config.threshold))
            }
        } else if pressed, others, !isVisible {
            interruptHold(into: &actions)
        } else if !pressed, modifierHeld {
            modifierHeld = false
            holdIsArmed = false
            actions.append(.cancelHold)
            if config.mode == .doubleTapAndHold, !interrupted, !others,
               let start = pressStartedAt, Self.tapInterval.contains(time - start) {
                firstTapReleasedAt = time
            }
            pressStartedAt = nil
            interrupted = false
        }
        return actions
    }

    /// The modifier keys of a shortcut that Orbit used belong to it until they are up, even if the ring closes sooner.
    mutating func ownsModifierChange(to flags: NSEvent.ModifierFlags) -> Bool {
        let released = ownedModifiers.subtracting(flags)
        ownedModifiers.subtract(released)
        return !released.isEmpty
    }

    mutating func shiftChanged(pressed: Bool, bothPressed: Bool = false,
                               presentationIsVisible: Bool = false) -> (consumed: Bool, toggle: Bool) {
        // With Shift held by the shortcut, the other Shift key can still switch rings.
        if usesShiftAsTrigger, bothPressed { return (false, true) }
        if pressed {
            if !ownsShift, isVisible || presentationIsVisible, !usesShiftAsTrigger {
                ownsShift = true
                shiftTapPending = true
            }
            return (ownsShift, false)
        }
        defer {
            ownsShift = false
            shiftTapPending = false
        }
        return (ownsShift, shiftTapPending)
    }

    mutating func recordKeyDown(_ code: UInt16) {
        consumedKeys.insert(code)
    }

    mutating func keyDown(_ code: UInt16, flags: NSEvent.ModifierFlags, isRepeat: Bool, config: Configuration,
                          presentationIsVisible: Bool = false) -> (consumed: Bool, actions: [Action]) {
        var actions: [Action] = []
        updateConfiguration(config, into: &actions)
        shiftTapPending = false
        let modifiers = flags.intersection(TriggerShortcut.allowedModifierFlags)
        let cmdTab = config.cmdTabEnabled && code == 48 &&
            (modifiers == .command || modifiers == [.command, .shift])
        if isRepeat {
            guard !consumedKeys.isEmpty, consumedKeys.contains(code) else {
                interruptHold(into: &actions)
                return (false, actions)
            }
            if cmdTab, activeSource == .cmdTab || activeSource == .cmdShiftTab {
                actions.append(.cycle(previous: modifiers.contains(.shift)))
            }
            return (true, actions)
        }

        // A fresh press ends ownership of the previous press even when its key-up was lost.
        if !consumedKeys.isEmpty { consumedKeys.remove(code) }
        if code == 53, isVisible || presentationIsVisible {
            consumedKeys.insert(code)
            cancel(presentationIsVisible: presentationIsVisible, into: &actions)
            return (true, actions)
        }
        if let shortcut = config.customShortcut, code == shortcut.keyCode, modifiers == shortcut.modifiers {
            consumedKeys.insert(code)
            ownedModifiers.formUnion(modifiers)
            if case .custom = activeSource {
                cancel(into: &actions)
            } else if isVisible {
                activeSource = .custom(shortcut)
            } else {
                show(.custom(shortcut), into: &actions)
            }
            return (true, actions)
        }
        if cmdTab {
            consumedKeys.insert(code)
            ownedModifiers.formUnion(modifiers)
            let previous = modifiers.contains(.shift)
            if isVisible {
                activeSource = .cmdTab
                actions.append(.cycle(previous: previous))
            } else {
                show(previous ? .cmdShiftTab : .cmdTab, into: &actions)
            }
            return (true, actions)
        }
        interruptHold(into: &actions)
        return (false, actions)
    }

    private mutating func interruptHold(into actions: inout [Action]) {
        firstTapReleasedAt = nil
        guard modifierHeld, !isVisible else { return }
        interrupted = true
        guard holdIsArmed else { return }
        holdIsArmed = false
        actions.append(.cancelHold)
    }

    mutating func keyUp(_ code: UInt16) -> Bool {
        guard !consumedKeys.isEmpty else { return false }
        return consumedKeys.remove(code) != nil
    }

    mutating func holdElapsed(config: Configuration) -> [Action] {
        guard configuration == config, holdIsArmed, modifierHeld, !interrupted, !isVisible else { return [] }
        var actions: [Action] = []
        let source = Source.modifier(config.modifier)
        ownedModifiers.formUnion(source.modifiers)
        show(source, into: &actions)
        return actions
    }

    private mutating func show(_ source: Source, into actions: inout [Action]) {
        activeSource = source
        shiftTapPending = false
        holdIsArmed = false
        interrupted = true
        firstTapReleasedAt = nil
        if actions.isEmpty {
            actions = [.cancelHold, .show(source)]
        } else {
            actions.reserveCapacity(actions.count + 2)
            actions.append(.cancelHold)
            actions.append(.show(source))
        }
    }

    private mutating func updateConfiguration(_ config: Configuration, into actions: inout [Action]) {
        guard configuration != config else { return }
        configuration = config
        modifierHeld = false
        interrupted = false
        holdIsArmed = false
        pressStartedAt = nil
        firstTapReleasedAt = nil
        actions.append(.cancelHold)
    }
}
