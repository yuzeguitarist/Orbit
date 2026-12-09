import AppKit
import Testing
@testable import Orbit

@MainActor
struct TriggerModifierTests {
    @Test func longPressClassificationMatchesHeldModifiers() {
        let triggerKeys: [(modifier: TriggerModifier, flag: CGEventFlags)] = [
            (.command, .maskCommand),
            (.option, .maskAlternate),
            (.control, .maskControl),
        ]
        let unrelatedFlags: [CGEventFlags] = [.maskShift, .maskAlphaShift, .maskSecondaryFn]

        for heldKeys in subsets(of: triggerKeys) {
            let heldModifiers = Set(heldKeys.map { $0.modifier })
            let heldFlags = heldKeys.reduce(into: CGEventFlags()) { $0.formUnion($1.flag) }
            for extraFlags in subsets(of: unrelatedFlags) {
                let flags = extraFlags.reduce(into: heldFlags) { $0.formUnion($1) }
                for trigger in TriggerModifier.allCases {
                    let context = "Trigger \(trigger.rawValue), flags \(flags.rawValue)"
                    let isHeld = heldModifiers.contains(trigger)
                    let hasCompetitor = trigger != .disabled && !heldModifiers.subtracting([trigger]).isEmpty
                    #expect(trigger.isPressed(in: flags) == isHeld, "\(context)")
                    #expect(trigger.otherModifiersPressed(in: flags) == hasCompetitor, "\(context)")
                }
            }
        }
    }

    @Test func shortcutIdentityOnlyDependsOnKeyCodeAndSupportedModifiers() {
        let supportedFlags: [NSEvent.ModifierFlags] = [.command, .option, .control, .shift]
        let unrelatedFlags: [NSEvent.ModifierFlags] = [.capsLock, .numericPad, .function, .help]

        for modifiers in subsets(of: supportedFlags) {
            let flags = modifiers.reduce(into: NSEvent.ModifierFlags()) { $0.formUnion($1) }
            let shortcut = TriggerShortcut(keyCode: 48, modifiers: flags, keyLabel: "Tab")
            #expect(shortcut.modifiers == flags)

            for extraFlags in subsets(of: unrelatedFlags) {
                let rawFlags = extraFlags.reduce(into: flags) { $0.formUnion($1) }
                let sameShortcut = TriggerShortcut(keyCode: 48, modifiers: rawFlags, keyLabel: "Tab alternate label")
                #expect(sameShortcut.modifiers == flags, "Flags \(rawFlags.rawValue)")
                #expect(sameShortcut == shortcut, "Flags \(rawFlags.rawValue)")
            }

            for flag in supportedFlags {
                let changedFlags = flags.symmetricDifference(flag)
                let changedShortcut = TriggerShortcut(keyCode: 48, modifiers: changedFlags, keyLabel: "Tab")
                #expect(changedShortcut != shortcut, "Toggled modifier \(flag.rawValue) in \(flags.rawValue)")
            }

            let differentKey = TriggerShortcut(keyCode: 49, modifiers: flags, keyLabel: "Tab")
            #expect(differentKey != shortcut, "Flags \(flags.rawValue)")
        }
    }

    private func subsets<Element>(of elements: [Element]) -> [[Element]] {
        elements.reduce([[]]) { subsets, element in
            subsets + subsets.map { $0 + [element] }
        }
    }
}
