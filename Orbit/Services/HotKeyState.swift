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
        let wasVisible = isVisible || presentationIsVisible
        activeSource = nil
        shiftTapPending = false
        interrupted = true
        holdIsArmed = false
        firstTapReleasedAt = nil
        return [.cancelHold] + (wasVisible ? [.dismiss(activate: false)] : [])
    }

    mutating func flagsChanged(_ flags: NSEvent.ModifierFlags, at time: TimeInterval, config: Configuration) -> [Action] {
        var actions = updateConfiguration(config)
        if ownsShift, flags.contains(.shift) { shiftTapPending = false }
        if let source = activeSource {
            let required: NSEvent.ModifierFlags
            switch source {
            case .modifier(let modifier): required = NSEvent.ModifierFlags(rawValue: UInt(modifier.cgFlag.rawValue))
            case .cmdTab, .cmdShiftTab: required = .command
            case .custom(let shortcut): required = shortcut.modifiers
            }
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
            actions += interruptHold()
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
        var actions = updateConfiguration(config)
        shiftTapPending = false
        let modifiers = flags.intersection(TriggerShortcut.allowedModifierFlags)
        let cmdTab = config.cmdTabEnabled && code == 48 &&
            (modifiers == .command || modifiers == [.command, .shift])
        if isRepeat {
            guard consumedKeys.contains(code) else { return (false, actions + interruptHold()) }
            if cmdTab, activeSource == .cmdTab || activeSource == .cmdShiftTab {
                actions.append(.cycle(previous: modifiers.contains(.shift)))
            }
            return (true, actions)
        }

        // A fresh press ends ownership of the previous press even when its key-up was lost.
        consumedKeys.remove(code)
        if code == 53, isVisible || presentationIsVisible {
            consumedKeys.insert(code)
            return (true, actions + cancel(presentationIsVisible: presentationIsVisible))
        }
        if let shortcut = config.customShortcut, code == shortcut.keyCode, modifiers == shortcut.modifiers {
            consumedKeys.insert(code)
            if case .custom = activeSource {
                actions += cancel()
            } else if isVisible {
                activeSource = .custom(shortcut)
            } else {
                actions += show(.custom(shortcut))
            }
            return (true, actions)
        }
        if cmdTab {
            consumedKeys.insert(code)
            let previous = modifiers.contains(.shift)
            if isVisible {
                activeSource = .cmdTab
                actions.append(.cycle(previous: previous))
            } else {
                actions += show(previous ? .cmdShiftTab : .cmdTab)
            }
            return (true, actions)
        }
        return (false, actions + interruptHold())
    }

    private mutating func interruptHold() -> [Action] {
        firstTapReleasedAt = nil
        guard modifierHeld, !isVisible else { return [] }
        interrupted = true
        guard holdIsArmed else { return [] }
        holdIsArmed = false
        return [.cancelHold]
    }

    mutating func keyUp(_ code: UInt16) -> Bool {
        consumedKeys.remove(code) != nil
    }

    mutating func holdElapsed(config: Configuration) -> [Action] {
        guard configuration == config, holdIsArmed, modifierHeld, !interrupted, !isVisible else { return [] }
        return show(.modifier(config.modifier))
    }

    private mutating func show(_ source: Source) -> [Action] {
        activeSource = source
        shiftTapPending = false
        holdIsArmed = false
        interrupted = true
        firstTapReleasedAt = nil
        return [.cancelHold, .show(source)]
    }

    private mutating func updateConfiguration(_ config: Configuration) -> [Action] {
        guard configuration != config else { return [] }
        configuration = config
        modifierHeld = false
        interrupted = false
        holdIsArmed = false
        pressStartedAt = nil
        firstTapReleasedAt = nil
        return [.cancelHold]
    }
}
