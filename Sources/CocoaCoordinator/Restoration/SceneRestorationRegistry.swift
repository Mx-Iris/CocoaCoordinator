#if StateRestoration

import AppKit

///
/// Maps restoration identifiers to how the app rebuilds those scenes.
///
/// AppKit's restoration entry point is a static method with no instance context, so
/// it needs a process-wide place to look the identifier up. Each entry already knows
/// its route type, so decoding is strongly typed.
///
@MainActor
final class SceneRestorationRegistry {
    typealias WindowRestorer = @MainActor (_ state: NSCoder) -> NSWindow?

    static let shared = SceneRestorationRegistry()

    private var windowRestorers: [NSUserInterfaceItemIdentifier: WindowRestorer] = [:]

    private var hasFinishedRestoringWindows = false

    private var restorationFinishObserver: (any NSObjectProtocol)?

    /// Restored scenes kept out of pruning until AppKit finishes restoring windows.
    private let scenesAwaitingRestorationCompletion = NSHashTable<AnyObject>.weakObjects()

    private init() {
        restorationFinishObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didFinishRestoringWindowsNotification,
            object: nil,
            queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                SceneRestorationRegistry.shared.restorationDidFinish()
            }
        }
    }

    func register(_ identifier: NSUserInterfaceItemIdentifier, windowRestorer: @escaping WindowRestorer) {
        if hasFinishedRestoringWindows {
            assertionFailure("Scene restoration for \(identifier.rawValue) was registered after AppKit finished restoring windows, so windows saved by the previous launch were not restored. Register no later than applicationWillFinishLaunching(_:).")
        }
        if windowRestorers[identifier] != nil {
            assertionFailure("Scene restoration for \(identifier.rawValue) is registered twice; the later registration replaces the earlier one.")
        }
        windowRestorers[identifier] = windowRestorer
    }

    ///
    /// Rebuilds the window for `identifier`, or returns `nil` when nothing is
    /// registered for it — which AppKit takes as "this window cannot be restored".
    ///
    func restoreWindow(withIdentifier identifier: NSUserInterfaceItemIdentifier, state: NSCoder) -> NSWindow? {
        guard let windowRestorer = windowRestorers[identifier] else {
            logger.error("No scene restoration is registered for \(identifier.rawValue, privacy: .public); the window is not restored.")
            return nil
        }
        return windowRestorer(state)
    }

    ///
    /// Keeps a just-restored scene out of pruning until AppKit has finished restoring
    /// windows. AppKit orders restored windows in only after its restoration entry
    /// point returns, so until then the scene's window reads as off screen.
    ///
    func holdUntilRestorationFinishes(_ scene: any SceneRestorationParticipant) {
        guard !hasFinishedRestoringWindows else { return }
        scene.isAwaitingRestorationCompletion = true
        scenesAwaitingRestorationCompletion.add(scene)
    }

    private func restorationDidFinish() {
        hasFinishedRestoringWindows = true
        // Released one main-actor turn later rather than inside the notification, to
        // give AppKit room to order the restored windows in. That this is late enough
        // is checked by hand, not by the tests (see the scene-state-restoration
        // proposal, landing step 5).
        Task { @MainActor in
            self.releaseHeldScenes()
        }
    }

    private func releaseHeldScenes() {
        for case let scene as any SceneRestorationParticipant in scenesAwaitingRestorationCompletion.allObjects {
            scene.isAwaitingRestorationCompletion = false
        }
        scenesAwaitingRestorationCompletion.removeAllObjects()
    }

    /// Forgets every registration and the restoration progress. For tests.
    func removeAllRegistrations() {
        windowRestorers.removeAll()
        releaseHeldScenes()
        hasFinishedRestoringWindows = false
    }
}

#endif
