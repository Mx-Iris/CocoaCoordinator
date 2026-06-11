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
