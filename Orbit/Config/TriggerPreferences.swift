import AppKit

enum ModifierTriggerMode: String, CaseIterable, Identifiable {
    case hold
    case doubleTapAndHold

    var id: String { rawValue }

    var localizedName: String {
        NSLocalizedString("triggerMode.\(rawValue)", comment: "")
    }
}

extension OrbitConfig {
    static var modifierTriggerMode: ModifierTriggerMode {
        get { modifierTriggerModeValue }
        set { defaults.set(newValue.rawValue, forKey: "orbit.modifierTriggerMode") }
    }

    static var customShortcut: TriggerShortcut? {
        get { customShortcutValue }
        set {
            guard let newValue, newValue.isValidCustomShortcut else {
                defaults.removeObject(forKey: "orbit.customShortcut")
                return
            }
            defaults.set([
                "keyCode": Int(newValue.keyCode),
                "modifiers": newValue.modifiers.rawValue,
                "keyLabel": newValue.keyLabel
            ], forKey: "orbit.customShortcut")
        }
    }
}

extension TriggerShortcut {
    private static let functionKeys: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90
    ]

    var isValidCustomShortcut: Bool {
        // Escape and the modifier keys cannot themselves be the recorded key.
        guard !(53...63).contains(keyCode) else { return false }
        return !modifiers.intersection([.command, .control, .option]).isEmpty || Self.functionKeys.contains(keyCode)
    }
}
