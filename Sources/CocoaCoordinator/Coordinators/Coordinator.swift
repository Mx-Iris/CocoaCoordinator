import AppKit

@MainActor
open class Coordinator<Route: Routable, Transition: TransitionProtocol>: CoordinatorNode, Coordinating, PresentationObserving, NSUserInterfaceValidations {
    public init(initialRoute: Route?) {
        super.init()
        if let initialRoute {
            let initialTransition = prepareTransition(for: initialRoute)
            performTransition(initialTransition) { [weak self] in
                self?.finishTransition(for: initialRoute)
            }
        }
    }

    public init(initialTransition: Transition?) {
        super.init()
        initialTransition.map { performTransition($0) }
    }

    @available(*, deprecated, renamed: "init(initialTransition:)")
    public convenience init(initialTranstion: Transition?) {
        self.init(initialTransition: initialTranstion)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Adds every coordinator contained in the transition's presentables as a child.
    func addChildren(of transition: Transition) {
        transition.presentables.compactMap { $0 as? (any Coordinating) }.forEach(addChild(_:))
    }

    ///
    /// Triggers `route`: prepares its transition, performs it, and once it has
    /// finished calls `completion`, then reports the route to `completeTransition(for:)`
    /// and to the observers of `completedRoutes()`.
    ///
    open func trigger(_ route: Route, with options: TransitionOptions, completion: PresentationHandler?) {
        performRoute(route, with: options) { _ in completion?() }
    }

    @available(*, deprecated, renamed: "trigger(_:with:completion:)")
    open func contextTrigger(_ route: Route, with options: TransitionOptions = .default, completion: ContextPresentationHandler? = nil) {
        performRoute(route, with: options, completion: completion)
    }

    private func performRoute(_ route: Route, with options: TransitionOptions, completion: ContextPresentationHandler?) {
        let transition = prepareTransition(for: route)
        performTransition(transition, with: options) { [weak self] in
            guard let self else { return }
            completion?(transition)
            finishTransition(for: route)
        }
    }

    open func prepareTransition(for route: Route) -> Transition {
        fatalError("Please override the \(#function) method.")
    }

    open func performTransition(_ transition: Transition, with options: TransitionOptions = .default, completion: PresentationHandler? = nil) {
        transition.perform(on: nil, in: nil, with: options) { [weak self] in
            self?.removeChildrenIfNeeded()
            completion?()
        }
    }

    ///
    /// Called after a route's transition has finished. Does nothing by default;
    /// override to react to it. Calling `super` is not required: observers of
    /// `completedRoutes()` are told either way.
    ///
    open func completeTransition(for route: Route) {}

    ///
    /// Called whenever the coordinator is shown to the user by a transition, with the
    /// context it is shown in — another view controller, a window, a coordinator — or
    /// `nil` when the context cannot be determined. Override to react to it.
    ///
    /// - Note:
    ///     This member must stay in the class body, and the `PresentationObserving`
    ///     conformance on the class declaration. The conformance's witness is this
    ///     method, and a class-body method dispatches through the vtable, so a
    ///     subclass `override` is what runs. Moved into an extension, the method could
    ///     no longer be overridden; without the conformance, transitions would never
    ///     find it.
    ///
    open func presented(from presentable: (any Presentable)?) {}

    ///
    /// Menu items and toolbar items whose action lands on this coordinator via the
    /// responder chain are validated here. Defaults to enabling any item whose action
    /// this coordinator responds to. Override to gate items on route state.
    ///
    open func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        guard let itemAction = item.action else { return false }
        return responds(to: itemAction)
    }
}

extension Coordinator {
    ///
    /// Returns an asynchronous sequence of the routes this coordinator finishes from
    /// now on, in the order their transitions complete.
    ///
    /// A route is reported after `completeTransition(for:)` runs, whether or not an
    /// override of it calls `super`. Each call returns an independent sequence; the
    /// coordinator stops feeding it once the consuming task ends or is cancelled.
    /// The initial route passed to `init(initialRoute:)` usually finishes before any
    /// caller can subscribe, so it does not appear here.
    ///
    public func completedRoutes() -> AsyncStream<Route> {
        let (routeStream, routeContinuation) = AsyncStream.makeStream(of: Route.self)
        let observerIdentifier = addCompletedRouteObserver { route in
            routeContinuation.yield(route)
        }
        routeContinuation.onTermination = { [weak self] _ in
            Task { @MainActor in
                self?.removeCompletedRouteObserver(withIdentifier: observerIdentifier)
            }
        }
        return routeStream
    }

    ///
    /// Registers `observer` to be called with every route this coordinator finishes,
    /// after `completeTransition(for:)` runs. Returns the identifier that
    /// `removeCompletedRouteObserver(withIdentifier:)` takes.
    ///
    package func addCompletedRouteObserver(_ observer: @escaping @MainActor (Route) -> Void) -> Int {
        addCompletedRouteObserver(erasingRouteType: { route in
            // Only this coordinator reports to its own observers, and it only ever
            // reports its own route type.
            guard let typedRoute = route as? Route else {
                assertionFailure("\(String(describing: type(of: route))) reported to an observer of \(String(describing: Route.self)).")
                return
            }
            observer(typedRoute)
        })
    }
}

/// Kept so code that treats a coordinator as `any TransitionPerformer` still compiles.
@available(*, deprecated, message: "Coordinating declares performTransition(_:with:completion:) itself.")
extension Coordinator: TransitionPerformer {}
