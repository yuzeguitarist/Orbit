//
//  HotKeyService.swift
//  Orbit
//
//  Created by Yuze Pan on 1/7/26.
//

import AppKit
import Combine
import Foundation
import os.lock

/// 全局热键监听服务。事件和计时器都在主线程处理，避免取消后又触发切换。
final class HotKeyService: ObservableObject {
    static let shared = HotKeyService()

    private static let toggleModeNotification = NSNotification.Name("OrbitToggleMode")
    private static let shouldShowNotification = NSNotification.Name("OrbitShouldShow")
    private static let cycleSelectionNotification = NSNotification.Name("OrbitCycleSelection")
    /// "Orbt". Deck looks for it in eventSourceUserData, so that a key Orbit used is no double tap there.
    private static let ownedEventMark: Int64 = 0x4F72_6274

    @Published private(set) var hasPermission = false

    private var shortcutRecordingHandler: ((NSEvent) -> Void)?
    private var state = HotKeyState()
    private var presentationVisible = false
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var activationObserver: AnyCancellable?
    private var longPressTimer: DispatchWorkItem?
    private var cachedConfiguration: HotKeyState.Configuration?
    private let configDirty = OSAllocatedUnfairLock(initialState: true)
    private var defaultsObserver: NSObjectProtocol?

    private init() {
        let dirty = configDirty
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: nil
        ) { _ in
            dirty.withLock { $0 = true }
        }
    }

    private func currentConfiguration() -> HotKeyState.Configuration {
        if let cachedConfiguration, !configDirty.withLock({ $0 }) {
            return cachedConfiguration
        }
        configDirty.withLock { $0 = false }
        let configuration = HotKeyState.Configuration.current
        cachedConfiguration = configuration
        return configuration
    }

    func startListening(promptForPermission: Bool = false) {
        let granted = Self.checkAccessibilityPermission(prompt: promptForPermission)
        if hasPermission != granted { hasPermission = granted }
        if let eventTap {
            if granted, CFMachPortIsValid(eventTap), CGEvent.tapIsEnabled(tap: eventTap) { return }
            stopListening()
        }
        guard granted else {
            retryOnAppActivation()
            return
        }

        let eventMask: CGEventMask = (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<HotKeyService>.fromOpaque(refcon).takeUnretainedValue()
                return service.handleEvent(type: type, event: event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            retryOnAppActivation()
            return
        }
        activationObserver = nil
        eventTap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    // The Accessibility prompt is asynchronous. Retry silently after leaving System Settings.
    private func retryOnAppActivation() {
        guard activationObserver == nil else { return }
        activationObserver = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.startListening() }
    }

    func stopListening() {
        activationObserver = nil
        if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        eventTap = nil
        runLoopSource = nil
        resetInput()
    }

    /// Must be synchronous: a queued modifier release must not commit a cancelled selection.
    func notifyOrbitDismissed() {
        _ = state.cancel()
        cancelTimer()
        presentationVisible = false
    }

    private func resetInput() {
        perform(state.cancel(presentationIsVisible: presentationVisible))
        presentationVisible = false
        state.reset()
    }

    func startRecordingShortcut(_ handler: @escaping (NSEvent) -> Void) {
        resetInput()
        shortcutRecordingHandler = handler
    }

    func stopRecordingShortcut() {
        shortcutRecordingHandler = nil
    }

    static func checkAccessibilityPermission(prompt: Bool = false) -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["ORBIT_UI_TEST_DEFAULTS_SUITE"] != nil {
            guard ProcessInfo.processInfo.environment["ORBIT_UI_TEST_ENABLE_GLOBAL_HOTKEYS"] == "1" else { return false }
            return AXIsProcessTrusted()
        }
        #endif
        guard prompt else { return AXIsProcessTrusted() }
        let options = ["AXTrustedCheckOptionPrompt": true]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            resetInput()
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyUp {
            return state.keyUp(keyCode) ? nil : Unmanaged.passUnretained(event)
        }
        if let shortcutRecordingHandler {
            if type == .keyDown {
                state.recordKeyDown(keyCode)
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
                   let recordingEvent = NSEvent(cgEvent: event) {
                    shortcutRecordingHandler(recordingEvent)
                }
                return nil
            }
            return Unmanaged.passUnretained(event)
        }
        let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
        switch type {
        case .flagsChanged:
            // A busy main run loop can deliver two widely separated taps back-to-back.
            let time = TimeInterval(event.timestamp) / 1_000_000_000
            perform(state.flagsChanged(flags, at: time, config: currentConfiguration()))
            // Other apps must still learn that the key is up, so the event is marked and not withheld.
            if state.ownsModifierChange(to: flags) {
                event.setIntegerValueField(.eventSourceUserData, value: Self.ownedEventMark)
            }
            if keyCode == 56 || keyCode == 60 {
                let both = UInt(NX_DEVICELSHIFTKEYMASK | NX_DEVICERSHIFTKEYMASK)
                let shift = state.shiftChanged(pressed: flags.contains(.shift), bothPressed: flags.rawValue & both == both,
                                               presentationIsVisible: presentationVisible)
                if shift.toggle {
                    NotificationCenter.default.post(name: Self.toggleModeNotification, object: nil)
                }
                if shift.consumed { return nil }
            }
        case .keyDown:
            let result = state.keyDown(keyCode, flags: flags,
                                       isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                                       config: currentConfiguration(), presentationIsVisible: presentationVisible)
            perform(result.actions)
            if result.consumed { return nil }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    private func perform(_ actions: [HotKeyState.Action]) {
        guard !actions.isEmpty else { return }
        for action in actions {
            switch action {
            case .scheduleHold(let threshold):
                cancelTimer()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.perform(self.state.holdElapsed(config: self.currentConfiguration()))
                }
                longPressTimer = work
                DispatchQueue.main.asyncAfter(deadline: .now() + threshold, execute: work)
            case .cancelHold:
                cancelTimer()
            case .show(let source):
                presentationVisible = true
                NotificationCenter.default.post(
                    name: Self.shouldShowNotification, object: nil,
                    userInfo: ["show": true, "location": NSEvent.mouseLocation, "trigger": source.notificationName]
                )
            case .dismiss(let activate):
                NotificationCenter.default.post(
                    name: Self.shouldShowNotification, object: nil,
                    userInfo: ["show": false, "activate": activate]
                )
            case .cycle(let previous):
                NotificationCenter.default.post(
                    name: Self.cycleSelectionNotification, object: nil,
                    userInfo: ["direction": previous ? "previous" : "next"]
                )
            }
        }
    }

    private func cancelTimer() {
        longPressTimer?.cancel()
        longPressTimer = nil
    }
}
