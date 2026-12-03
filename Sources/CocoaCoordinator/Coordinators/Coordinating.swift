///
/// The protocol every coordinator conforms to: a router that turns routes into
/// transitions and performs them.
///
/// Only subclasses of `CoordinatorNode` can conform, which in practice means
/// subclasses of `ViewCoordinator`, `SceneCoordinator` and `AppCoordinator`. The
/// coordinator tree — `parent`, `children` and the methods that add and remove
/// children — comes from `CoordinatorNode`, so its rules hold for every conformer.
///
@MainActor
public protocol Coordinating<Route, Transition>: CoordinatorNode, Router, TransitionPerformer {
    func prepareTransition(for route: Route) -> Transition
    func completeTransition(for route: Route)
}

extension Coordinating {
    @available(*, deprecated, renamed: "identifier")
    public var identifer: String { identifier }

    @available(*, deprecated, renamed: "removeAllChildren()")
    public func removeAllChild() { removeAllChildren() }

    @available(*, deprecated, renamed: "removeAllChildren(of:)")
    public func removeAllChild<CoordinatorType>(with type: CoordinatorType.Type) { removeAllChildren(of: type) }
}
