import AppKit

open class SceneCoordinator<Route: Routable, Transition: TransitionProtocol>: Coordinator<Route, Transition>, WindowPresentable where Transition.WindowController: NSWindowController, Transition.ViewController: NSViewController {
    /// The typed root window controller managed by this coordinator.
    public let rootWindowController: Transition.WindowController

    /// WindowPresentable conformance. Returns the type-erased rootWindowController.
    public var windowController: NSWindowController {
        return rootWindowController
    }

    private var rootWindowCloseObserver: (any NSObjectProtocol)?

    public init(windowController: Transition.WindowController, initialRoute: Route?) {
        self.rootWindowController = windowController
        super.init(initialRoute: initialRoute)
        observeRootWindowClose()
    }

    public init(windowController: Transition.WindowController, initialTransition: Transition?) {
        self.rootWindowController = windowController
        super.init(initialTransition: initialTransition)
        observeRootWindowClose()
    }

    @available(*, deprecated, renamed: "init(windowController:initialTransition:)")
    public convenience init(windowController: Transition.WindowController, initialTranstion: Transition?) {
        self.init(windowController: windowController, initialTransition: initialTranstion)
    }

    open override func performTransition(_ transition: Transition, with options: TransitionOptions = .default, completion: PresentationHandler? = nil) {
        setupNextResponder()
        addChildren(of: transition)
        transition.perform(on: rootWindowController, in: rootWindowController.contentViewController as? Transition.ViewController, with: options) { [weak self] in
            self?.removeChildrenIfNeeded()
            completion?()
        }
    }

    ///
    /// Starts watching for the root window closing, so the coordinator tree can be
    /// pruned right away instead of waiting for the next transition.
    ///
    /// Without this, closing a window leaves its coordinator sitting in the parent's
    /// `children` until some later transition happens to run the completion-time
    /// pruning — which may never come in an app that is now idle.
    ///
    /// The observer is registered for *every* window rather than for
    /// `rootWindowController.window`: reading that property would force the window to
    /// load, and nothing on the pruning path may have side effects. The notification is
    /// matched against `windowIfLoaded` instead, which never loads anything.
    ///
    private func observeRootWindowClose() {
        rootWindowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self,
                      let closingWindow = notification.object as? NSWindow,
                      closingWindow === self.rootWindowController.windowIfLoaded
                else { return }
                self.rootWindowWillClose()
            }
        }
    }

    ///
    /// Called when the root window is about to close. Prunes children that have left
    /// the screen and detaches this coordinator from its parent once its own window is
    /// gone. Override to opt out of, or extend, that behaviour.
    ///
    /// - Note:
    ///     The pruning is deferred by one main-actor turn on purpose: the notification
    ///     fires *before* the window leaves the screen, so an immediate check would
    ///     still see it as visible and keep everything in place.
    ///
    open func rootWindowWillClose() {
        // Inherits this method's main-actor isolation; the hop is what defers the
        // check past the window actually leaving the screen.
        Task<Void, Never> { [weak self] in
            guard let self else { return }
            self.removeChildrenIfNeeded()
            // Disambiguated explicitly: `canBeRemovedAsChild()` exists on both
            // `Coordinating` and `WindowPresentable`, and this type is both. The
            // window-side check is the one that matters here.
            let windowPresentable: any WindowPresentable = self
            if self.parent != nil, windowPresentable.canBeRemovedAsChild() {
                self.removeFromParent()
            }
        }
    }

    deinit {
        if let rootWindowCloseObserver {
            NotificationCenter.default.removeObserver(rootWindowCloseObserver)
        }
    }

    ///
    /// Inserts the coordinator between the rootWindowController and its next responder.
    ///
    /// The method is idempotent; it is re-applied before every transition.
    ///
    open func setupNextResponder() {
        let originalNextResponder = rootWindowController.nextResponder
        if originalNextResponder !== self {
            nextResponder = originalNextResponder
        }
        if rootWindowController.nextResponder !== self {
            rootWindowController.nextResponder = self
        }
    }
}
