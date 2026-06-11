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
    func removeAllChildren<T>(of type: T.Type)
    func removeAllChildren()
    func removeFromParent()
    func registerParent(_ coordinator: any Coordinating)
    func prepareTransition(for route: Route) -> Transition
    func completeTransition(for route: Route)
}

extension Coordinating {
    @available(*, deprecated, renamed: "identifier")
    public var identifer: String { identifier }

    @available(*, deprecated, renamed: "removeAllChildren()")
    public func removeAllChild() { removeAllChildren() }

    @available(*, deprecated, renamed: "removeAllChildren(of:)")
    public func removeAllChild<T>(with type: T.Type) { removeAllChildren(of: type) }
}
