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
        get {
            ModifierTriggerMode(rawValue: defaults.string(forKey: "orbit.modifierTriggerMode") ?? "") ?? .hold
        }
        set {
            defaults.set(newValue.rawValue, forKey: "orbit.modifierTriggerMode")
        }
    }

    static var customShortcut: TriggerShortcut? {
        get {
            guard let stored = defaults.dictionary(forKey: "orbit.customShortcut"),
                  let keyCode = stored["keyCode"] as? Int,
                  let modifiers = stored["modifiers"] as? UInt,
                  let keyLabel = stored["keyLabel"] as? String,
                  let code = UInt16(exactly: keyCode) else { return nil }
            let shortcut = TriggerShortcut(keyCode: code, modifiers: NSEvent.ModifierFlags(rawValue: modifiers), keyLabel: keyLabel)
            return shortcut.isValidCustomShortcut ? shortcut : nil
        }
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
