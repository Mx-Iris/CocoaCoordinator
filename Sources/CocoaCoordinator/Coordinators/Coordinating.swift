//
// `Coordinating` is the protocol every coordinator conforms to.
//
// It requires an object to be able to add, remove its child and can be removed themselves from parent like `removeFromSuperview`.
//

@MainActor
public protocol Coordinating<Route, Transition>: Router, TransitionPerformer {
    var identifier: String { get }
    var parent: (any Coordinating)? { get }
    var children: [any Coordinating] { get }
    func addChild(_ coordinator: any Coordinating)
    func removeChild(_ coordinator: any Coordinating)
    func removeAllChildren<CoordinatorType>(of type: CoordinatorType.Type)
    func removeAllChildren()
    func removeFromParent()
    func registerParent(_ coordinator: any Coordinating)

    ///
    /// Clears the parent reference of a coordinator that has just been detached.
    ///
    /// - Note:
    ///     This method is used internally and should never be called directly.
    ///
    func unregisterParent()

    func prepareTransition(for route: Route) -> Transition
    func completeTransition(for route: Route)
}

extension Coordinating {
    /// No-op default so that existing conformances keep compiling. `Coordinator`
    /// overrides it with the real implementation, since only the concrete class can
    /// write to `parent`.
    public func unregisterParent() {}

    @available(*, deprecated, renamed: "identifier")
    public var identifer: String { identifier }

    @available(*, deprecated, renamed: "removeAllChildren()")
    public func removeAllChild() { removeAllChildren() }

    @available(*, deprecated, renamed: "removeAllChildren(of:)")
    public func removeAllChild<CoordinatorType>(with type: CoordinatorType.Type) { removeAllChildren(of: type) }
}
