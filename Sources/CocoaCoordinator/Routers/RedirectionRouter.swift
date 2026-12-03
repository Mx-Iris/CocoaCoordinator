//
//  RedirectionRouter.swift
//  XCoordinator
//
//  Created by Paul Kraft on 26.10.18.
//  Copyright © 2018 QuickBird Studios. All rights reserved.
//

///
/// RedirectionRouters can be used to extract routes into different route types.
/// Instead of having one huge route and one or more huge coordinators, you can create separate redirecting routers.
///
/// Create a RedirectionRouter from a parent router by providing a reference to that parent.
/// Triggered routes of the RedirectionRouter will be redirected to this parent router according to the provided mapping.
/// Please provide either a `map` closure in the initializer or override the `mapToParentRoute` method.
///
/// A RedirectionRouter has a viewController which is used in transitions,
/// e.g. when you are presenting, pushing, or otherwise displaying it.
///

#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

@MainActor
open class RedirectionRouter<ParentRoute: Routable, Route: Routable>: Router, ViewPresentable, PresentationObserving {
    // MARK: Stored properties

    /// A type-erased Router object of the parent router.
    public unowned let parent: any Router<ParentRoute>

    private let _map: ((Route) -> ParentRoute)?

    ///
    /// The viewController used in transitions, e.g. when pushing, presenting
    /// or otherwise displaying the RedirectionRouter.
    ///
    public let viewController: NSViewController

    // MARK: Initialization

    ///
    /// Creates a RedirectionRouter with a certain viewController, a parent router
    /// and an optional mapping.
    ///
    /// - Note:
    ///     Make sure to either override `mapToSuperRoute` or to specify a closure for the `map` parameter.
    ///     If you override `mapToSuperRoute`, the `map` parameter is ignored.
    ///
    /// - Parameters:
    ///     - viewController:
    ///         The view controller to be used in transitions, e.g. when pushing, presenting or otherwise displaying the RedirectionRouter.
    ///     - parent:
    ///         Triggered routes will be rerouted to the parent router.
    ///     - map:
    ///         A mapping from this RedirectionRouter's routes to the parent's routes.
    ///
    public init(
        viewController: NSViewController,
        parent: any Router<ParentRoute>,
        map: ((Route) -> ParentRoute)?
    ) {
        self.viewController = viewController
        self.parent = parent
        self._map = map
    }

    // MARK: Methods

    /// Triggers the parent route that `route` maps to on the parent router.
    open func trigger(_ route: Route, with options: TransitionOptions, completion: PresentationHandler?) {
        parent.trigger(mapToParentRoute(route), with: options, completion: completion)
    }

    @available(*, deprecated, renamed: "trigger(_:with:completion:)")
    open func contextTrigger(_ route: Route,
                             with options: TransitionOptions,
                             completion: ContextPresentationHandler?) {
        parent.contextTrigger(mapToParentRoute(route), with: options, completion: completion)
    }

    ///
    /// Map RouteType to ParentRoute.
    ///
    /// This method is called when a route is triggered in the RedirectionRouter.
    /// It is used to translate RouteType routes to the parent's routes which are then triggered in the parent router.
    ///
    /// - Parameter route:
    ///     The route to be mapped.
    ///
    /// - Returns:
    ///     The mapped route for the parent router.
    ///
    open func mapToParentRoute(_ route: Route) -> ParentRoute {
        guard let map = self._map else {
            fatalError("Please implement \(#function) or use the `map` closure in the initializer.")
        }
        return map(route)
    }

    ///
    /// Called whenever the router is shown to the user by a transition, with the
    /// context it is shown in, or `nil` when the context cannot be determined.
    /// Override to react to it.
    ///
    /// - Note:
    ///     Like `Coordinator.presented(from:)`, this member must stay in the class
    ///     body, with the `PresentationObserving` conformance on the class
    ///     declaration, so that a subclass `override` is what transitions reach.
    ///
    open func presented(from presentable: (any Presentable)?) {}
}


#endif
