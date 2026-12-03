import AppKit

open class ViewCoordinator<Route: Routable, Transition: TransitionProtocol>: Coordinator<Route, Transition>, ViewPresentable where Transition.ViewController: NSViewController {
    public var rootViewController: Transition.ViewController

    public init(rootViewController: Transition.ViewController, initialRoute: Route?) {
        self.rootViewController = rootViewController
        super.init(initialRoute: initialRoute)
    }

    public init(rootViewController: Transition.ViewController, initialTransition: Transition?) {
        self.rootViewController = rootViewController
        super.init(initialTransition: initialTransition)
    }

    @available(*, deprecated, renamed: "init(rootViewController:initialTransition:)")
    public convenience init(rootViewController: Transition.ViewController, initialTranstion: Transition?) {
        self.init(rootViewController: rootViewController, initialTransition: initialTranstion)
    }

    /// ViewPresentable conformance. Returns the type-erased rootViewController.
    public var viewController: NSViewController {
        return rootViewController
    }

    /// `true` once the root view controller is neither presented, presenting, a
    /// child, nor in a window. Never loads its view.
    open override var isRemovableFromParent: Bool {
        !rootViewController.isInViewHierarchy
    }

    open override func performTransition(_ transition: Transition, with options: TransitionOptions = .default, completion: PresentationHandler? = nil) {
        setupNextResponder()
        addChildren(of: transition)
        transition.perform(on: nil, in: rootViewController, with: options) { [weak self] in
            self?.removeChildrenIfNeeded()
            completion?()
        }
    }

    ///
    /// Inserts the coordinator between the rootViewController and its next responder.
    ///
    /// AppKit rewrites a view controller's `nextResponder` when its view moves between
    /// windows, which can drop the coordinator from the chain until the next transition
    /// re-inserts it. The method is idempotent; call it manually (e.g. from
    /// `viewDidAppear`) if the application is sensitive to that gap.
    ///
    open func setupNextResponder() {
        let originalNextResponder = rootViewController.nextResponder
        if originalNextResponder !== self {
            nextResponder = originalNextResponder
        }
        if rootViewController.nextResponder !== self {
            rootViewController.nextResponder = self
        }
    }
}
