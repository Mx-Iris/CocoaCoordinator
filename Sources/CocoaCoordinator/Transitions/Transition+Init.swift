#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

extension Transition {
    /// Resolves the typed target view controller at perform time, falling back to the
    /// window controller's current contentViewController. The fallback must be evaluated
    /// lazily inside each perform closure: in a `.multiple` chain an earlier step
    /// (e.g. `.show(_:)`) may install the contentViewController that a later step targets.
    static func resolveViewController(_ viewController: ViewController?, windowController: WindowController?) -> ViewController? {
        viewController ?? ((windowController as? NSWindowController)?.contentViewController as? ViewController)
    }
}

extension Transition where ViewController: NSViewController {
    public static func presentOnRoot(_ presentable: any ViewPresentable, mode: NSViewController.PresentationMode) -> Self {
        Self(presentables: [presentable]) { windowController, viewController, options, completion in
            guard let presentingViewController = resolveViewController(viewController, windowController: windowController) else {
                logger.warning("presentOnRoot transition performed without a view controller context.")
                completion?()
                return
            }
            presentingViewController.present(onRoot: true, presentable.viewController, mode: mode, options: options) {
                presentable.notifyPresented(from: presentingViewController)
                completion?()
            }
        }
    }

    public static func present(_ presentable: any ViewPresentable, mode: NSViewController.PresentationMode) -> Self {
        Self(presentables: [presentable]) { windowController, viewController, options, completion in
            guard let presentingViewController = resolveViewController(viewController, windowController: windowController) else {
                logger.warning("present transition performed without a view controller context.")
                completion?()
                return
            }
            presentingViewController.present(onRoot: false, presentable.viewController, mode: mode, options: options) {
                presentable.notifyPresented(from: presentingViewController)
                completion?()
            }
        }
    }

    public static func dismissToRoot() -> Self {
        Self(presentables: []) { windowController, viewController, _, completion in
            guard let dismissingViewController = resolveViewController(viewController, windowController: windowController) else {
                completion?()
                return
            }
            dismissingViewController.dismiss(toRoot: true, completion: completion)
        }
    }

    public static func dismiss() -> Self {
        Self(presentables: []) { windowController, viewController, _, completion in
            guard let dismissingViewController = resolveViewController(viewController, windowController: windowController) else {
                completion?()
                return
            }
            dismissingViewController.dismiss(toRoot: false, completion: completion)
        }
    }
}

extension Transition {
    ///
    /// Shows the window of a WindowPresentable. Unconstrained on purpose so that
    /// `AppTransition` (`Transition<Void, Void>`) can show SceneCoordinators.
    ///
    public static func show(_ presentable: any WindowPresentable) -> Self {
        Self(presentables: [presentable]) { _, _, _, completion in
            presentable.windowController.showWindow(nil)
            presentable.notifyPresented(from: nil)
            completion?()
        }
    }

    public static func none() -> Self {
        Self(presentables: []) { _, _, _, completion in
            completion?()
        }
    }

    public static func multiple<C: Collection>(_ transitions: C) -> Self where C.Element == Transition {
        return Self(presentables: transitions.flatMap { $0.presentables }) { windowController, viewController, options, completion in
            guard let firstTransition = transitions.first else {
                completion?()
                return
            }
            firstTransition.perform(on: windowController, in: viewController, with: options) {
                let remainingTransitions = Array(transitions.dropFirst())
                Transition
                    .multiple(remainingTransitions)
                    .perform(on: windowController, in: viewController, with: options, completion: completion)
            }
        }
    }

    public static func route<RoutedCoordinator: Coordinating>(_ route: RoutedCoordinator.Route, on coordinator: RoutedCoordinator) -> Self {
        let transition = coordinator.prepareTransition(for: route)
        let routedCoordinatorPresentables: [any Presentable]
        if let routedCoordinatorPresentable = coordinator as? any Presentable {
            routedCoordinatorPresentables = [routedCoordinatorPresentable]
        } else {
            routedCoordinatorPresentables = []
        }
        return Transition(presentables: routedCoordinatorPresentables + transition.presentables) { _, _, options, completion in
            coordinator.performTransition(transition, with: options) {
                completion?()
                coordinator.completeTransition(for: route)
            }
        }
    }

    public static func route<RoutedCoordinator: Coordinating>(on coordinator: RoutedCoordinator, to route: RoutedCoordinator.Route) -> Self {
        self.route(route, on: coordinator)
    }

    public static func trigger<Route: Routable>(_ route: Route, on router: any Router<Route>) -> Self {
        Transition(presentables: []) { _, _, options, completion in
            router.trigger(route, with: options, completion: completion)
        }
    }

    public static func perform<TransitionType: TransitionProtocol>(
        _ transition: TransitionType,
        on windowController: TransitionType.WindowController,
        in viewController: TransitionType.ViewController
    ) -> Transition {
        Transition(presentables: transition.presentables) { _, _, options, completion in
            transition.perform(on: windowController, in: viewController, with: options, completion: completion)
        }
    }
}

#endif
