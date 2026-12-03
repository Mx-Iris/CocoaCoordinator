import AppKit

open class SceneCoordinator<Route: Routable, Transition: TransitionProtocol>: Coordinator<Route, Transition>, WindowPresentable where Transition.WindowController: NSWindowController, Transition.ViewController: NSViewController {
    /// The typed root window controller managed by this coordinator.
    public let rootWindowController: Transition.WindowController

    /// WindowPresentable conformance. Returns the type-erased rootWindowController.
    public var windowController: NSWindowController {
        return rootWindowController
    }

    private var rootWindowCloseObserver: (any NSObjectProtocol)?

    #if StateRestoration
    ///
    /// Identifies the scene's window to AppKit state restoration.
    ///
    /// Setting it makes the root window restorable: it becomes the window's
    /// `identifier`, the window's restoration class is pointed at the library, and the
    /// scene's `restorationRoute` is saved with the window's restorable state. Register
    /// the same identifier with
    /// `AppCoordinator.registerSceneRestoration(_:routeType:makeScene:)` so the scene
    /// can be rebuilt on relaunch. Setting it to `nil` turns restoration off again.
    ///
    /// - Note:
    ///     Setting it loads the root window if it is not loaded yet. Set it before
    ///     anything starts key-value observing the root window controller: the route
    ///     is saved by swapping the controller's class at run time, which an instance
    ///     already carrying a KVO subclass cannot take, so such a scene restores its
    ///     window but not its route.
    ///
    public var restorationIdentifier: NSUserInterfaceItemIdentifier? {
        didSet {
            guard restorationIdentifier != oldValue else { return }
            updateRestorationConfiguration()
        }
    }

    ///
    /// The route that rebuilds the window's current content when the app relaunches.
    ///
    /// Return the route that leads to the current state, not the route that ran last:
    /// routes are commands, and the last one may have been a dismissal or a sheet.
    /// `nil`, the default, restores only the window itself, and its content comes from
    /// the route the registered closure passes to the initializer. Saved only when
    /// `Route` conforms to `Codable` and `restorationIdentifier` is set.
    ///
    /// AppKit saves restorable state when it is invalidated. The scene invalidates it
    /// after every transition; when state outside the routes changes what this
    /// property returns, call `rootWindowController.invalidateRestorableState()`.
    ///
    open var restorationRoute: Route? { nil }

    private var isRestorationEncodingInstalled = false

    /// Set on a scene rebuilt by state restoration until AppKit has finished restoring
    /// windows, so the scene is not pruned before AppKit orders its window in.
    var isAwaitingRestorationCompletion = false
    #endif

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

    ///
    /// `true` once the root window is neither visible, miniaturized, nor attached as
    /// a sheet. Never loads the window: one that was never loaded was never shown.
    ///
    /// A scene rebuilt by state restoration stays `false` until AppKit has finished
    /// restoring windows, because its window is not on screen before then.
    ///
    open override var isRemovableFromParent: Bool {
        #if StateRestoration
        // A restored scene's window is not on screen until AppKit orders it in, which
        // happens after restoration; pruning it before then would release it.
        if isAwaitingRestorationCompletion {
            return false
        }
        #endif
        guard let rootWindow = rootWindowController.windowIfLoaded else { return true }
        return !rootWindow.isInWindowHierarchy
    }

    open override func performTransition(_ transition: Transition, with options: TransitionOptions = .default, completion: PresentationHandler? = nil) {
        setupNextResponder()
        addChildren(of: transition)
        transition.perform(on: rootWindowController, in: rootWindowController.contentViewController as? Transition.ViewController, with: options) { [weak self] in
            self?.removeChildrenIfNeeded()
            #if StateRestoration
            self?.invalidateRestorationStateIfNeeded()
            #endif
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
    /// the screen and detaches this coordinator from its parent once
    /// `isRemovableFromParent` reports it can go. Override `isRemovableFromParent` to
    /// keep the scene, or this method to opt out of, or extend, that behaviour.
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
            // The same check the parent prunes with, so an override that keeps the
            // scene holds here too.
            if self.parent != nil, self.isRemovableFromParent {
                self.removeFromParent()
            }
        }
    }

    deinit {
        if let rootWindowCloseObserver {
            NotificationCenter.default.removeObserver(rootWindowCloseObserver)
        }
        #if StateRestoration
        if isRestorationEncodingInstalled {
            SceneRestorationEncodingSource.detach(from: rootWindowController)
            SceneRestorationEncodingHook.uninstall(from: rootWindowController)
        }
        #endif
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

#if StateRestoration
extension SceneCoordinator {
    private func updateRestorationConfiguration() {
        let window = rootWindowController.window
        if let restorationIdentifier {
            window?.identifier = restorationIdentifier
            window?.restorationClass = SceneRestorationHandler.self
            window?.isRestorable = true
            installRestorationEncodingIfNeeded()
        } else {
            window?.restorationClass = nil
            window?.isRestorable = false
            uninstallRestorationEncodingIfNeeded()
        }
    }

    private func installRestorationEncodingIfNeeded() {
        guard !isRestorationEncodingInstalled else { return }
        guard !SceneRestorationEncodingHook.isObservedByKeyValueObserving(rootWindowController) else {
            logger.fault("\(String(describing: type(of: self)), privacy: .public): the root window controller is already key-value observed, so its restoration route will not be saved. Set restorationIdentifier before observing the window controller.")
            return
        }
        SceneRestorationEncodingSource.attach(to: rootWindowController) { [weak self] in
            self?.encodedRestorationRoute()
        }
        SceneRestorationEncodingHook.install(on: rootWindowController)
        isRestorationEncodingInstalled = true
    }

    private func uninstallRestorationEncodingIfNeeded() {
        guard isRestorationEncodingInstalled else { return }
        SceneRestorationEncodingSource.detach(from: rootWindowController)
        SceneRestorationEncodingHook.uninstall(from: rootWindowController)
        isRestorationEncodingInstalled = false
    }

    private func encodedRestorationRoute() -> Data? {
        guard let restorationRoute else { return nil }
        guard let encodableRoute = restorationRoute as? any Encodable else {
            logger.fault("\(String(describing: type(of: self)), privacy: .public) returned a restorationRoute, but \(String(describing: Route.self), privacy: .public) does not conform to Encodable; the route is not saved.")
            return nil
        }
        return SceneRestorationCoding.encodedRoute(encodableRoute)
    }

    private func invalidateRestorationStateIfNeeded() {
        guard restorationIdentifier != nil else { return }
        rootWindowController.invalidateRestorableState()
    }
}
#endif

#if StateRestoration
/// Lets restoration code reach `restorationIdentifier` on a scene whose route and
/// transition types it does not know.
@MainActor
protocol SceneRestorationParticipant: AnyObject {
    var restorationIdentifier: NSUserInterfaceItemIdentifier? { get set }
    var isAwaitingRestorationCompletion: Bool { get set }
}

extension SceneCoordinator: SceneRestorationParticipant {}
#endif
