import AppKit
import Testing
@testable import Orbit

@MainActor
struct HotKeyServiceTests {
    private func configuration(
        modifier: TriggerModifier = .option,
        mode: ModifierTriggerMode = .hold,
        cmdTabEnabled: Bool = true,
        customShortcut: TriggerShortcut? = nil
    ) -> HotKeyState.Configuration {
        .init(modifier: modifier, mode: mode, threshold: 0.15,
              cmdTabEnabled: cmdTabEnabled, customShortcut: customShortcut)
    }

    @Test func escapeCancelsBeforeModifierRelease() {
        var state = HotKeyState()
        let config = configuration()
        let show = state.keyDown(48, flags: .command, isRepeat: false, config: config)
        #expect(show.consumed)
        #expect(show.actions.contains(.show(.cmdTab)))
        let cancel = state.keyDown(53, flags: .command, isRepeat: false, config: config)
        #expect(cancel.consumed)
        #expect(cancel.actions.contains(.dismiss(activate: false)))
        #expect(!state.isVisible)
        #expect(!state.flagsChanged([], at: 1, config: config).contains(.dismiss(activate: true)))
        let escapeKeyUpConsumed = state.keyUp(53)
        #expect(escapeKeyUpConsumed)
    }

    @Test func escapeOwnsBothEventsWhileAnAsynchronousCommitIsPending() {
        var state = HotKeyState()
        let config = configuration()
        _ = state.keyDown(48, flags: .command, isRepeat: false, config: config)
        _ = state.flagsChanged([], at: 1, config: config)
        #expect(!state.isVisible)
        let escape = state.keyDown(53, flags: [], isRepeat: false, config: config, presentationIsVisible: true)
        #expect(escape.consumed)
        #expect(escape.actions.contains(.dismiss(activate: false)))
        let keyUpConsumed = state.keyUp(53)
        #expect(keyUpConsumed)
    }

    @Test func cmdTabRepeatStaysOwnedByOrbit() {
        var state = HotKeyState()
        let config = configuration()
        _ = state.keyDown(48, flags: .command, isRepeat: false, config: config)
        let repeatEvent = state.keyDown(48, flags: .command, isRepeat: true, config: config)
        #expect(repeatEvent.consumed)
        #expect(repeatEvent.actions.contains(.cycle(previous: false)))
        #expect(state.keyDown(48, flags: [.command, .shift], isRepeat: false, config: config)
            .actions.contains(.cycle(previous: true)))
        #expect(state.flagsChanged([], at: 1, config: config).contains(.dismiss(activate: true)))
        let tabKeyUpConsumed = state.keyUp(48)
        #expect(tabKeyUpConsumed)
    }

    @Test func reverseShortcutStartsAtTheLastAppWithoutCyclingTwice() {
        var state = HotKeyState()
        let config = configuration()
        let show = state.keyDown(48, flags: [.command, .shift], isRepeat: false, config: config)
        #expect(show.consumed)
        #expect(show.actions.contains(.show(.cmdShiftTab)))
        #expect(!show.actions.contains(.cycle(previous: true)))
        #expect(!state.shiftChanged(pressed: false).consumed)
        #expect(!state.flagsChanged(.command, at: 1, config: config).contains(.dismiss(activate: true)))
        #expect(state.keyDown(48, flags: .command, isRepeat: true, config: config)
            .actions.contains(.cycle(previous: false)))
        #expect(state.flagsChanged([], at: 2, config: config).contains(.dismiss(activate: true)))
    }

    @Test func shiftTapTogglesOnlyWithoutAnInterveningKey() {
        var state = HotKeyState()
        let config = configuration()
        #expect(!state.shiftChanged(pressed: true).consumed)
        _ = state.keyDown(48, flags: .command, isRepeat: false, config: config)
        #expect(!state.shiftChanged(pressed: true).toggle)
        #expect(state.shiftChanged(pressed: false).toggle)
        #expect(!state.shiftChanged(pressed: false).toggle)
        _ = state.shiftChanged(pressed: true)
        let cycle = state.keyDown(48, flags: [.command, .shift], isRepeat: false, config: config)
        #expect(cycle.actions == [.cycle(previous: true)])
        let release = state.shiftChanged(pressed: false)
        #expect(release.consumed && !release.toggle)
        _ = state.shiftChanged(pressed: true)
        _ = state.flagsChanged([.command, .shift, .control], at: 1, config: config)
        _ = state.flagsChanged([.command, .shift], at: 2, config: config)
        #expect(!state.shiftChanged(pressed: false).toggle)
        _ = state.shiftChanged(pressed: true)
        _ = state.keyDown(53, flags: [.command, .shift], isRepeat: false, config: config)
        #expect(!state.shiftChanged(pressed: false).toggle)
    }

    @Test func recordingOwnsOnlyTheOriginalRepeatAndKeyUp() {
        var state = HotKeyState()
        let config = configuration()
        state.recordKeyDown(0)
        let repeated = state.keyDown(0, flags: [], isRepeat: true, config: config)
        #expect(repeated.consumed)
        #expect(!state.isVisible)
        let originalUp = state.keyUp(0)
        #expect(originalUp)
        let nextUp = state.keyUp(0)
        #expect(!nextUp)

        state.recordKeyDown(0)
        let fresh = state.keyDown(0, flags: [], isRepeat: false, config: config)
        #expect(!fresh.consumed)
        let freshUp = state.keyUp(0)
        #expect(!freshUp)
        state.recordKeyDown(48)
        state.reset()
        let upAfterReset = state.keyUp(48)
        #expect(!upAfterReset)
    }

    @Test func recorderClosingOnKeyDownStillConsumesTheMatchingCGEvents() throws {
        // Feed the event tap callback directly. No system event tap or key posting is needed.
        let service = HotKeyService.shared
        let down = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 40, keyDown: true))
        let up = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 40, keyDown: false))
        down.flags = [.maskControl, .maskAlternate]
        var recorded: [UInt16] = []
        service.startRecordingShortcut { event in
            recorded.append(event.keyCode)
            service.stopRecordingShortcut()
        }
        defer { service.stopRecordingShortcut() }
        #expect(service.handleEvent(type: .keyDown, event: down) == nil)
        down.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        #expect(service.handleEvent(type: .keyDown, event: down) == nil)
        #expect(service.handleEvent(type: .keyUp, event: up) == nil)
        #expect(service.handleEvent(type: .keyUp, event: up) != nil)
        #expect(recorded == [40])
    }

    @Test func missedKeyUpCannotSuppressAFreshShortcutOrItsNewOwner() {
        var state = HotKeyState()
        let shortcut = TriggerShortcut(keyCode: 40, modifiers: .command, keyLabel: "K")
        let config = configuration(customShortcut: shortcut)
        state.recordKeyDown(40)
        let trigger = state.keyDown(40, flags: .command, isRepeat: false, config: config)
        #expect(trigger.actions.contains(.show(.custom(shortcut))))
        _ = state.flagsChanged([], at: 1, config: config)
        let plain = state.keyDown(40, flags: [], isRepeat: false, config: config)
        #expect(!plain.consumed)
        let repeatEvent = state.keyDown(40, flags: .command, isRepeat: true, config: config)
        #expect(!repeatEvent.consumed)
        let up = state.keyUp(40)
        #expect(!up)
    }

    @Test func repeatAfterEscapeCannotReopenOrReachSystemSwitcher() {
        var state = HotKeyState()
        let config = configuration()
        _ = state.keyDown(48, flags: .command, isRepeat: false, config: config)
        _ = state.keyDown(53, flags: .command, isRepeat: false, config: config)
        let repeated = state.keyDown(48, flags: .command, isRepeat: true, config: config)
        #expect(repeated.consumed)
        #expect(!state.isVisible)
        #expect(!repeated.actions.contains(.show(.cmdTab)))
    }

    @Test func cmdTabDisabledLeavesSystemShortcutUntouched() {
        var state = HotKeyState()
        let result = state.keyDown(48, flags: .command, isRepeat: false,
                                   config: configuration(cmdTabEnabled: false))
        #expect(!result.consumed)
        #expect(!state.isVisible)
    }

    @Test(arguments: [NSEvent.ModifierFlags.command, [.command, .shift]])
    func configuredCmdTabShortcutTakesPrecedenceOverBuiltIn(modifiers: NSEvent.ModifierFlags) {
        var state = HotKeyState()
        let shortcut = TriggerShortcut(keyCode: 48, modifiers: modifiers, keyLabel: "Tab")
        let config = configuration(customShortcut: shortcut)
        let result = state.keyDown(48, flags: modifiers, isRepeat: false, config: config)
        #expect(result.consumed)
        #expect(result.actions.contains(.show(.custom(shortcut))))
        #expect(!result.actions.contains(.show(.cmdTab)))
        #expect(!result.actions.contains(.cycle(previous: true)))
        let repeated = state.keyDown(48, flags: modifiers, isRepeat: true, config: config)
        #expect(repeated.consumed)
        #expect(repeated.actions.isEmpty)
        #expect(state.keyDown(48, flags: modifiers, isRepeat: false, config: config)
            .actions.contains(.dismiss(activate: false)))
    }

    @Test func clipboardFailureLeavesShiftAvailableWhileThePanelIsVisible() {
        var state = HotKeyState()
        let config = configuration()
        _ = state.keyDown(48, flags: .command, isRepeat: false, config: config)
        _ = state.flagsChanged([], at: 1, config: config)
        #expect(state.shiftChanged(pressed: true, presentationIsVisible: true).consumed)
        #expect(state.shiftChanged(pressed: false, presentationIsVisible: true).toggle)
    }

    @Test func quickModifierReleaseInvalidatesPendingHold() {
        var state = HotKeyState()
        let config = configuration()
        #expect(state.flagsChanged(.option, at: 0, config: config).contains(.scheduleHold(0.15)))
        #expect(state.flagsChanged([], at: 0.05, config: config).contains(.cancelHold))
        #expect(state.holdElapsed(config: config).isEmpty)
        #expect(!state.isVisible)
    }

    @Test func typingOrAnotherModifierCancelsHoldUntilRelease() {
        var state = HotKeyState()
        let config = configuration()
        _ = state.flagsChanged(.option, at: 0, config: config)
        _ = state.keyDown(0, flags: .option, isRepeat: false, config: config)
        #expect(state.holdElapsed(config: config).isEmpty)
        _ = state.flagsChanged([], at: 0.1, config: config)
        _ = state.flagsChanged(.option, at: 0.2, config: config)
        #expect(state.flagsChanged([.option, .shift], at: 0.25, config: config).contains(.cancelHold))
        #expect(state.holdElapsed(config: config).isEmpty)
        _ = state.flagsChanged(.option, at: 0.3, config: config)
        #expect(state.holdElapsed(config: config).isEmpty)
    }

    @Test func longPressCommitsOnceOnReleaseAndEscapePreventsCommit() {
        var state = HotKeyState()
        let config = configuration()
        _ = state.flagsChanged(.option, at: 0, config: config)
        #expect(state.holdElapsed(config: config).contains(.show(.modifier(.option))))
        #expect(state.holdElapsed(config: config).isEmpty)
        #expect(state.flagsChanged([], at: 1, config: config).contains(.dismiss(activate: true)))
        #expect(!state.flagsChanged([], at: 1.1, config: config).contains(.dismiss(activate: true)))

        _ = state.flagsChanged(.option, at: 2, config: config)
        _ = state.holdElapsed(config: config)
        _ = state.keyDown(53, flags: .option, isRepeat: false, config: config)
        #expect(!state.flagsChanged([], at: 3, config: config).contains(.dismiss(activate: true)))
    }

    @Test func modifiersThatOpenARingBelongToOrbitUntilReleased() {
        for modifier in [TriggerModifier.option, .command, .control] {
            for escapes in [false, true] {
                var state = HotKeyState()
                let config = configuration(modifier: modifier)
                let held = NSEvent.ModifierFlags(rawValue: UInt(modifier.cgFlag.rawValue))
                _ = state.flagsChanged(held, at: 0, config: config)
                let ownsPress = state.ownsModifierChange(to: held)
                #expect(!ownsPress)
                _ = state.holdElapsed(config: config)
                if escapes { _ = state.keyDown(53, flags: held, isRepeat: false, config: config) }
                _ = state.flagsChanged([], at: 0.3, config: config)
                let ownsRelease = state.ownsModifierChange(to: [])
                #expect(ownsRelease)
                _ = state.flagsChanged(held, at: 0.4, config: config)
                let ownsNextPress = state.ownsModifierChange(to: held)
                #expect(!ownsNextPress)
            }
        }
    }

    @Test func modifiersOfAKeyShortcutBelongToOrbitUntilTheLastIsReleased() {
        var state = HotKeyState()
        let shortcut = TriggerShortcut(keyCode: 40, modifiers: [.command, .option], keyLabel: "K")
        _ = state.keyDown(40, flags: shortcut.modifiers, isRepeat: false, config: configuration(customShortcut: shortcut))
        let owned = [NSEvent.ModifierFlags.option, [], .option].map { state.ownsModifierChange(to: $0) }
        #expect(owned == [true, true, false])
    }

    @Test func everyModifierOfTheKeyPressBelongsToOrbitInAnyReleaseOrder() {
        for first in [NSEvent.ModifierFlags.command, .shift] {
            var state = HotKeyState()
            let held: NSEvent.ModifierFlags = [.command, .shift]
            _ = state.keyDown(48, flags: held, isRepeat: false, config: configuration())
            let owned = [held.subtracting(first), [], .shift].map { state.ownsModifierChange(to: $0) }
            #expect(owned == [true, true, false])
        }
    }

    @Test func otherModifiersPressedDuringARingStayWithOtherApps() {
        var state = HotKeyState()
        _ = state.keyDown(48, flags: .command, isRepeat: false, config: configuration())
        let owned = [[.command, .option], .command, []].map { state.ownsModifierChange(to: $0) }
        #expect(owned == [false, false, true])
    }

    @Test func modifiersThatOpenNoRingStayWithOtherApps() {
        var state = HotKeyState()
        let functionKey = TriggerShortcut(keyCode: 96, modifiers: [], keyLabel: "F5")
        let config = configuration(customShortcut: functionKey)
        _ = state.flagsChanged(.option, at: 0, config: config)
        _ = state.flagsChanged([], at: 0.05, config: config)
        let ownsTap = state.ownsModifierChange(to: [])
        #expect(!ownsTap)
        _ = state.keyDown(96, flags: [], isRepeat: false, config: config)
        #expect(state.isVisible)
        let ownsPress = state.ownsModifierChange(to: .command)
        #expect(!ownsPress)
    }

    @Test func doubleTapRequiresSecondPressWithinInterval() {
        var state = HotKeyState()
        let config = configuration(mode: .doubleTapAndHold)
        #expect(!state.flagsChanged(.option, at: 0, config: config).contains(.scheduleHold(0.15)))
        #expect(state.holdElapsed(config: config).isEmpty)
        _ = state.flagsChanged([], at: 0.05, config: config)
        #expect(state.flagsChanged(.option, at: 0.2, config: config).contains(.scheduleHold(0.15)))
        #expect(state.holdElapsed(config: config).contains(.show(.modifier(.option))))

        state.reset()
        _ = state.flagsChanged(.option, at: 0, config: config)
        _ = state.flagsChanged([], at: 0.05, config: config)
        #expect(!state.flagsChanged(.option, at: 0.5, config: config).contains(.scheduleHold(0.15)))
    }

    @Test func interveningTypingInvalidatesDoubleTap() {
        var state = HotKeyState()
        let config = configuration(mode: .doubleTapAndHold)
        _ = state.flagsChanged(.option, at: 0, config: config)
        _ = state.flagsChanged([], at: 0.05, config: config)
        _ = state.keyDown(0, flags: [], isRepeat: false, config: config)
        #expect(!state.flagsChanged(.option, at: 0.2, config: config).contains(.scheduleHold(0.15)))
    }

    @Test func interveningModifierInvalidatesDoubleTap() {
        var state = HotKeyState()
        let config = configuration(mode: .doubleTapAndHold)
        _ = state.flagsChanged(.option, at: 0, config: config)
        _ = state.flagsChanged([], at: 0.05, config: config)
        _ = state.flagsChanged(.command, at: 0.1, config: config)
        _ = state.flagsChanged([], at: 0.15, config: config)
        #expect(!state.flagsChanged(.option, at: 0.2, config: config).contains(.scheduleHold(0.15)))
    }

    @Test func disabledModifierNeverArmsHold() {
        var state = HotKeyState()
        let config = configuration(modifier: .disabled)
        #expect(!state.flagsChanged(.option, at: 0, config: config).contains(.scheduleHold(0.15)))
        #expect(state.holdElapsed(config: config).isEmpty)
    }

    @Test func customCombinationUsesExactModifiersAndCommitsOnRequiredRelease() {
        var state = HotKeyState()
        let shortcut = TriggerShortcut(keyCode: 49, modifiers: [.control, .shift], keyLabel: "Space")
        let config = configuration(customShortcut: shortcut)
        #expect(!state.keyDown(49, flags: [.control, .option, .shift], isRepeat: false, config: config).consumed)
        let result = state.keyDown(49, flags: [.control, .shift], isRepeat: false, config: config)
        #expect(result.actions.contains(.show(.custom(shortcut))))
        #expect(state.usesShiftAsTrigger)
        #expect(state.shiftChanged(pressed: true, bothPressed: true).toggle)
        #expect(!state.shiftChanged(pressed: true, bothPressed: false).toggle)
        #expect(!state.shiftChanged(pressed: true).consumed)
        #expect(!state.shiftChanged(pressed: false).toggle)
        #expect(!state.flagsChanged([.control, .shift], at: 0, config: config).contains(.dismiss(activate: true)))
        #expect(state.flagsChanged(.control, at: 1, config: config).contains(.dismiss(activate: true)))
    }

    @Test(arguments: [NSEvent.ModifierFlags.option, [.control, .option]])
    func customCombinationAdoptsRingOpenedByModifierHold(modifiers: NSEvent.ModifierFlags) {
        var state = HotKeyState()
        let shortcut = TriggerShortcut(keyCode: 40, modifiers: modifiers, keyLabel: "K")
        let config = configuration(customShortcut: shortcut)
        _ = state.flagsChanged(.option, at: 0, config: config)
        #expect(state.holdElapsed(config: config).contains(.show(.modifier(.option))))
        _ = state.flagsChanged(modifiers, at: 0.2, config: config)
        let result = state.keyDown(40, flags: modifiers, isRepeat: false, config: config)
        #expect(result.consumed)
        #expect(result.actions.isEmpty)
        #expect(state.isVisible)
        let remainingModifiers: NSEvent.ModifierFlags = modifiers == .option ? [] : .option
        #expect(state.flagsChanged(remainingModifiers, at: 1, config: config).contains(.dismiss(activate: true)))
        #expect(!state.flagsChanged([], at: 1.1, config: config).contains(.dismiss(activate: true)))
    }

    @Test func standaloneFunctionKeyStaysOpenUntilExplicitDismissal() {
        var state = HotKeyState()
        let shortcut = TriggerShortcut(keyCode: 97, modifiers: [], keyLabel: "F6")
        let config = configuration(customShortcut: shortcut)
        _ = state.keyDown(97, flags: [], isRepeat: false, config: config)
        let functionKeyUpConsumed = state.keyUp(97)
        #expect(functionKeyUpConsumed)
        #expect(!state.flagsChanged([], at: 1, config: config).contains(.dismiss(activate: true)))
        #expect(state.isVisible)
        #expect(state.keyDown(97, flags: [], isRepeat: false, config: config).actions.contains(.dismiss(activate: false)))
    }

    @Test func configurationChangeInvalidatesOldTimer() {
        var state = HotKeyState()
        let initial = configuration()
        _ = state.flagsChanged(.option, at: 0, config: initial)
        let changed = configuration(modifier: .control)
        #expect(state.holdElapsed(config: changed).isEmpty)
        #expect(state.flagsChanged(.control, at: 1, config: changed).contains(.scheduleHold(0.15)))
        #expect(state.holdElapsed(config: changed).contains(.show(.modifier(.control))))
    }

    @Test func shortcutValidationKeepsBareTypingAndEscapeAvailable() {
        #expect(!TriggerShortcut(keyCode: 0, modifiers: [], keyLabel: "A").isValidCustomShortcut)
        #expect(!TriggerShortcut(keyCode: 0, modifiers: .shift, keyLabel: "A").isValidCustomShortcut)
        #expect(!TriggerShortcut(keyCode: 53, modifiers: .command, keyLabel: "Esc").isValidCustomShortcut)
        #expect(!TriggerShortcut(keyCode: 55, modifiers: .command, keyLabel: "Command").isValidCustomShortcut)
        #expect(TriggerShortcut(keyCode: 49, modifiers: [.control, .option], keyLabel: "Space").isValidCustomShortcut)
        #expect(TriggerShortcut(keyCode: 97, modifiers: [], keyLabel: "F6").isValidCustomShortcut)
    }
}
