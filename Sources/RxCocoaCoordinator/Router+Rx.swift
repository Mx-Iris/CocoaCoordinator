import RxSwift
import RxCocoa
import CocoaCoordinator
import Foundation

@MainActor
public struct ReactiveRouter<Route: Routable> {
    // MARK: Stored Properties

    public let base: any Router<Route>

    // MARK: Initialization

    public init(_ base: any Router<Route>) {
        self.base = base
    }
}

extension Router {
    /// Use this to access the reactive extensions of `Router` objects.
    public var rx: ReactiveRouter<Route> {
        // swiftlint:disable:previous identifier_name
        ReactiveRouter(self)
    }
}

extension ReactiveRouter {
    ///
    /// A binder that triggers every route it receives on the router.
    ///
    /// Like RxCocoa's other UI binders, it triggers synchronously when the event
    /// arrives on the main thread, and hops to the main queue otherwise. The router is
    /// held weakly.
    ///
    public func trigger() -> Binder<Route> {
        Self.makeBinder(targeting: base) { targetRouter, route in
            targetRouter.trigger(route)
        }
    }

    ///
    /// A binder that triggers `route` on every event it receives, with the same timing
    /// as `trigger()`.
    ///
    public func trigger(_ route: Route) -> Binder<Void> {
        Self.makeBinder(targeting: base) { (targetRouter, _: Void) in
            targetRouter.trigger(route)
        }
    }

    ///
    /// Builds a binder that holds the router weakly and runs `binding` on the main
    /// thread.
    ///
    /// `Binder` needs its target as a concrete class type, and `any Router<Route>` is
    /// not one. Passing `base` to this generic function opens the existential, so the
    /// binder targets the router's concrete type.
    ///
    private static func makeBinder<ConcreteRouter: Router, Value>(
        targeting router: ConcreteRouter,
        binding: @escaping @MainActor (ConcreteRouter, Value) -> Void
    ) -> Binder<Value> where ConcreteRouter.Route == Route {
        Binder(router) { targetRouter, value in
            // Binder's default scheduler delivers on the main thread.
            MainActor.assumeIsolated {
                binding(targetRouter, value)
            }
        }
    }
}

@MainActor
public struct ReactiveCoordinator<Route: Routable, Transition: TransitionProtocol> {
    public let base: Coordinator<Route, Transition>

    public init(_ base: Coordinator<Route, Transition>) {
        self.base = base
    }
}

extension Coordinator {
    /// Use this to access the reactive extensions of coordinators. It also offers the
    /// router's `trigger` binders, which a coordinator's `rx` would otherwise hide.
    public var rx: ReactiveCoordinator<Route, Transition> {
        ReactiveCoordinator(self)
    }
}

// Only its address is used, as the association key; it is never read or written.
nonisolated(unsafe) private var completedRouteRelayAssociationKey: UInt8 = 0

extension Coordinator {
    /// One relay per coordinator, fed by its completed-route observers, which no
    /// override of `completeTransition(for:)` can bypass.
    fileprivate var completedRouteRelay: PublishRelay<Route> {
        if let relay = objc_getAssociatedObject(self, &completedRouteRelayAssociationKey) as? PublishRelay<Route> {
            return relay
        }
        let relay = PublishRelay<Route>()
        _ = addCompletedRouteObserver { relay.accept($0) }
        objc_setAssociatedObject(self, &completedRouteRelayAssociationKey, relay, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return relay
    }
}

extension ReactiveCoordinator {
    /// A binder that triggers every route it receives on the coordinator; see
    /// `ReactiveRouter.trigger()`.
    public func trigger() -> Binder<Route> {
        ReactiveRouter(base).trigger()
    }

    /// A binder that triggers `route` on every event it receives; see
    /// `ReactiveRouter.trigger(_:)`.
    public func trigger(_ route: Route) -> Binder<Void> {
        ReactiveRouter(base).trigger(route)
    }

    ///
    /// The routes the coordinator finishes, each emitted after `completeTransition(for:)`
    /// runs, whether or not an override of it calls `super`. Emits on the main thread.
    ///
    public var completedRoutes: Observable<Route> {
        base.completedRouteRelay.asObservable()
    }

    @available(*, deprecated, renamed: "completedRoutes")
    public func didCompleteTransition() -> Observable<Route> {
        completedRoutes
    }
}
