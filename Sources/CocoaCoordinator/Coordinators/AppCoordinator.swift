import AppKit

///
/// An application-level coordinator managing multiple SceneCoordinators (windows).
///
/// AppCoordinator inserts itself behind NSApplication in the responder chain: action
/// dispatch walks the key window's responder chain first, then NSApp and its
/// `nextResponder` chain, so window-level coordinators take precedence and the app
/// coordinator acts as the application-wide fallback. One AppCoordinator per
/// application is expected, retained by the application delegate.
///
/// Window lifecycle is handled by the coordinator tree: SceneCoordinators contained in
/// a transition's presentables are added as children and pruned automatically once
/// their windows leave the screen.
///
open class AppCoordinator<Route: Routable>: Coordinator<Route, AppTransition> {
    open override func performTransition(_ transition: AppTransition, with options: TransitionOptions = .default, completion: PresentationHandler? = nil) {
        setupNextResponder()
        addChildren(of: transition)
        transition.perform(on: nil, in: nil, with: options) { [weak self] in
            self?.removeChildrenIfNeeded()
            completion?()
        }
    }

    ///
    /// Inserts the coordinator behind NSApplication in the responder chain.
    ///
    /// The method is idempotent; it is re-applied before every transition.
    ///
    open func setupNextResponder() {
        let application = NSApplication.shared
        let originalNextResponder = application.nextResponder
        if originalNextResponder !== self {
            nextResponder = originalNextResponder
        }
        if application.nextResponder !== self {
            application.nextResponder = self
        }
    }
}

#if StateRestoration
extension AppCoordinator {
    ///
    /// Registers how to rebuild a restorable scene when AppKit restores its window.
    ///
    /// When the app relaunches, AppKit asks the library to restore each window whose
    /// scene had `restorationIdentifier` set. For `identifier`, the library decodes the
    /// route the scene saved, calls `makeScene` with it, adds the scene as a child of
    /// this coordinator and hands its window back to AppKit. A `SceneCoordinator`
    /// returned without a `restorationIdentifier` gets `identifier`, so it stays
    /// restorable across the next relaunch.
    ///
    /// - Parameters:
    ///   - identifier: The scene's `restorationIdentifier`.
    ///   - routeType: The scene's route type; inferred from `makeScene` when omitted.
    ///   - makeScene: Builds the scene. Receives the saved `restorationRoute`, or `nil`
    ///     when none was saved or it no longer decodes — for example after the route
    ///     type changed between app versions. Pass the route to the scene's
    ///     initializer as its initial route.
    ///
    /// - Important:
    ///     Register before AppKit restores windows, which happens after
    ///     `applicationWillFinishLaunching(_:)`: register there or earlier, which means
    ///     the app coordinator has to exist by then.
    ///
    public func registerSceneRestoration<SceneRoute: Routable & Codable>(
        _ identifier: NSUserInterfaceItemIdentifier,
        routeType: SceneRoute.Type = SceneRoute.self,
        makeScene: @escaping @MainActor (_ restoredRoute: SceneRoute?) -> any WindowPresentable & Coordinating
    ) {
        SceneRestorationRegistry.shared.register(identifier) { [weak self] state in
            guard let self else { return nil }
            let restoredRoute = SceneRestorationCoding.decodeRoute(routeType, from: state)
            let scene = makeScene(restoredRoute)
            let participant = scene as? any SceneRestorationParticipant
            if let participant, participant.restorationIdentifier == nil {
                participant.restorationIdentifier = identifier
            }
            self.addChild(scene)
            if let participant {
                SceneRestorationRegistry.shared.holdUntilRestorationFinishes(participant)
            }
            return scene.windowController.window
        }
    }
}
#endif
