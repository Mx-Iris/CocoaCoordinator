import AppKit

open class SceneCoordinator<Route: Routable, Transition: TransitionProtocol>: Coordinator<Route, Transition>, WindowPresentable where Transition.WindowController: NSWindowController, Transition.ViewController: NSViewController {
    /// The typed root window controller managed by this coordinator.
    public let rootWindowController: Transition.WindowController

    /// WindowPresentable conformance. Returns the type-erased rootWindowController.
    public var windowController: NSWindowController {
        return rootWindowController
    }

    public init(windowController: Transition.WindowController, initialRoute: Route?) {
        self.rootWindowController = windowController
        super.init(initialRoute: initialRoute)
    }

    public init(windowController: Transition.WindowController, initialTransition: Transition?) {
        self.rootWindowController = windowController
        super.init(initialTransition: initialTransition)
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
