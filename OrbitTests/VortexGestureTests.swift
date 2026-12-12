import AppKit
import ScreenCaptureKit
import SwiftUI
import Testing
@testable import Orbit

@MainActor
@Suite(.serialized)
struct VortexGestureTests {
    private final class DragPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    @Test func draggingAndHoldingKeepTheLiveGlassBackdrop() async throws {
        // ImageRenderer omits system glass. Compare three card states in our own
        // window behind the desktop, without capturing a display or any other window.
        if NSApp == nil { _ = NSApplication.shared.setActivationPolicy(.prohibited) }
        let screen = try #require(NSScreen.screens.first)
        let rect = NSRect(x: screen.frame.midX - 336, y: screen.frame.midY - 112, width: 672, height: 224)
        let panel = DragPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.backgroundColor = .white
        defer { panel.orderOut(nil) }

        func samples(_ last: CardDragState) -> some View {
            let states: [CardDragState] = [.idle, .dragging(offset: .zero), last]
            return HStack(spacing: 0) {
                ForEach(0..<3) { index in
                    OrbitCardView(
                        isSelected: true, animationProgress: 1, rotation: 0, dragState: .constant(states[index]),
                        dissolveProgress: 0, originalPosition: CGPoint(x: 0, y: -230), windowCenter: .zero,
                        windowBounds: rect, dragCoordinateSpaceName: "glass", usesLiquidGlass: true
                    ) { Color.clear }
                    .rotationEffect(.degrees(index == 2 ? 45 : 0))
                    .frame(width: 224, height: 224)
                    .background(index == 2 ? Color.black : Color.white)
                }
            }
            .environment(\.colorScheme, .light)
        }
        let host = NSHostingView(rootView: samples(.dragging(offset: .zero)))
        panel.contentView = host
        panel.order(.below, relativeTo: 0)
        try await Task.sleep(for: .milliseconds(150))
        host.rootView = samples(.nearVortex(offset: CGSize(width: 0, height: 230)))
        try await Task.sleep(for: .milliseconds(300))

        let content = try await SCShareableContent.currentProcess
        let window = try #require(content.windows.first {
            $0.windowID == CGWindowID(panel.windowNumber) && $0.owningApplication?.processID == getpid()
        })
        let config = SCScreenshotConfiguration()
        config.width = Int(rect.width)
        config.height = Int(rect.height)
        config.showsCursor = false
        config.ignoreShadows = true
        config.includeChildWindows = false
        let result = try await SCScreenshotManager.captureScreenshot(
            contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config
        )
        let pixels = NSBitmapImageRep(cgImage: try #require(result.sdrImage))
        func brightness(_ x: Int, _ y: Int) throws -> CGFloat {
            try #require(pixels.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)).brightnessComponent
        }
        let idle = try brightness(112, 112)
        let dragging = try brightness(336, 112)
        #expect(idle > 0.8)
        #expect(abs(dragging - idle) < 0.1)
        for (dx, dy) in [(-8, 0), (8, 0), (0, -8), (0, 8)] {
            let held = try brightness(560 + dx, 112 + dy)
            #expect(held > 0.72)
        }
    }

    @Test(arguments: [0, 59, 60, 84])
    func dragSurvivesAppearanceOfTheVortex(releaseDistance: Int) async throws {
        if NSApp == nil { _ = NSApplication.shared.setActivationPolicy(.prohibited) }
        let screenX = NSScreen.screens.map(\.frame.minX).min() ?? 0
        let side = ArcLayout.windowSize(forAppCount: 1)
        let rect = NSRect(x: screenX - 2 * side, y: 0, width: side, height: side)
        let panel = DragPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0
        panel.hasShadow = false
        panel.isMovable = false
        defer { panel.orderOut(nil) }

        let target = TestApplication(id: "fixture", name: "One", bundleURL: nil, pid: 101, acceptsTermination: true)
        let model = OrbitViewModel(apps: [AppInfo(target)])
        model.isFullyExpanded = true
        model.cardAnimationProgress = [1]
        model.selectByIndex(0)
        let host = NSHostingView(rootView: OrbitRingView(viewModel: model) { Issue.record("Unexpected activation") })
        host.frame = NSRect(origin: .zero, size: rect.size)
        panel.contentView = host
        panel.order(.below, relativeTo: 0)
        defer { model.resetPresentationState() }

        // Send only to this transparent, offscreen panel. Allow SwiftUI to rebuild between samples.
        func mouse(_ type: NSEvent.EventType, _ radius: CGFloat) async throws {
            host.layoutSubtreeIfNeeded()
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: side / 2, y: side / 2 + radius), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ))
            try #require(event.window === panel)
            panel.sendEvent(event)
            try await Task.sleep(for: .milliseconds(35))
        }

        let start = OrbitConfig.cardSize.orbitRadius
        try await mouse(.leftMouseDown, start)
        try await mouse(.leftMouseDragged, start - 24)
        #expect(model.getCardDragState(pid: target.pid).isDragging)
        try await mouse(.leftMouseDragged, 0)
        #expect(model.vortexProximity == 1)
        let distance = CGFloat(releaseDistance)
        if distance > 0 { try await mouse(.leftMouseDragged, distance) }
        try await mouse(.leftMouseUp, distance)
        if distance < OrbitConfig.vortexActivationRadius {
            #expect(target.terminationRequests == 1)
            #expect(model.getCardDragState(pid: target.pid).isDissolving)
        } else {
            #expect(target.terminationRequests == 0)
            #expect(!model.isVortexVisible)
        }
    }
}
