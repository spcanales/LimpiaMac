import Combine
import Foundation
import Sparkle

@MainActor
final class UpdateController: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    @Published private(set) var canCheck = false
    @Published private(set) var automaticChecks = false
    private weak var model: AppModel?
    private var controller: SPUStandardUpdaterController?
    private var pendingPrompt = false
    private var pendingRelaunch: (() -> Void)?

    // Never replace a benchmark variant or an unbundled SwiftPM executable.
    let isAvailable = Bundle.main.bundleIdentifier == "cl.limpiamac.desktop"

    func startOrResume(model: AppModel) {
        guard isAvailable, !model.updateBlocked else { return }
        if let controller {
            if let resume = pendingRelaunch {
                pendingRelaunch = nil
                resume()
            } else if pendingPrompt {
                pendingPrompt = false
                controller.updater.checkForUpdates()
            }
            return
        }

        self.model = model
        let controller = SPUStandardUpdaterController(startingUpdater: false,
                                                      updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        controller.startUpdater()
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automaticChecks)
        if updater.automaticallyChecksForUpdates {
            updater.checkForUpdatesInBackground()
        }
    }

    func check() {
        guard canCheck, model?.updateBlocked == false else { return }
        controller?.updater.checkForUpdates()
    }

    func setAutomaticChecks(_ enabled: Bool) {
        controller?.updater.automaticallyChecksForUpdates = enabled
    }

    // A scan or confirmation may have started while the feed was in flight.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        MainActor.assumeIsolated { model?.updateBlocked == false }
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        MainActor.assumeIsolated { pendingPrompt = !handleShowingUpdate }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { pendingPrompt = false }
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard model?.updateBlocked == true else { return false }
        pendingRelaunch = installHandler
        return true
    }
}
