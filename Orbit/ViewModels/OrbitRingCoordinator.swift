//
//  OrbitRingCoordinator.swift
//  Orbit
//
//  Created by Yuze Pan on 1/10/26.
//

import CoreGraphics
import Foundation
import Observation

@MainActor
@Observable
final class OrbitRingCoordinator {
    enum Mode {
        case apps
        case clipboard
    }

    private(set) var mode: Mode = .apps

    @ObservationIgnored let appViewModel = OrbitViewModel()
    @ObservationIgnored let clipboardViewModel: ClipboardRingViewModel
    @ObservationIgnored private var destination: Mode?

    var isTransitioning: Bool { destination != nil }

    init(clipboardViewModel: ClipboardRingViewModel = ClipboardRingViewModel()) {
        self.clipboardViewModel = clipboardViewModel
    }

    func prepareForShow(
        at location: CGPoint,
        contextAppId: String?,
        excludingProcessIdentifier: pid_t? = nil,
        autoSelectFirstApp: Bool = false
    ) {
        destination = nil
        mode = .apps
        appViewModel.setContextAppId(contextAppId)
        appViewModel.refreshApps(excludingProcessIdentifier: excludingProcessIdentifier)
        if autoSelectFirstApp, appViewModel.appCount > 0 {
            appViewModel.selectByIndex(0)
        }
        appViewModel.setAnchorPosition(location)
        clipboardViewModel.invalidatePendingShare()
        clipboardViewModel.resetState()
        appViewModel.startExpandAnimation()
    }

    func resetAfterDismiss() {
        destination = nil
        mode = .apps
        appViewModel.resetPresentationState()
        clipboardViewModel.resetState()
    }

    func toggleMode() {
        // While the current ring folds, each Shift press flips the intended destination.
        if let destination {
            self.destination = destination == .apps ? .clipboard : .apps
            return
        }

        let finish: () -> Void = { [weak self] in
            guard let self, let destination = self.destination else { return }
            if destination == .clipboard && self.mode == .clipboard {
                // Starting the collapse cancelled the previous read.
                self.clipboardViewModel.loadItemsForRing()
            }
            self.mode = destination
            self.destination = nil
            switch destination {
            case .apps:
                self.clipboardViewModel.resetState()
                self.appViewModel.startExpandAnimation()
            case .clipboard:
                self.clipboardViewModel.activatePresentation()
            }
        }

        switch mode {
        case .apps:
            destination = .clipboard
            clipboardViewModel.loadItemsForRing()
            appViewModel.startCollapseAnimation(completion: finish)
        case .clipboard:
            destination = .apps
            clipboardViewModel.startCollapseAnimation(completion: finish)
        }
    }
}
