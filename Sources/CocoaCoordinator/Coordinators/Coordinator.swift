import AppKit

@MainActor
open class Coordinator<Route: Routable, Transition: TransitionProtocol>: NSResponder, Coordinating, NSUserInterfaceValidations {
    public private(set) weak var parent: (any Coordinating)?

    public private(set) var children: [any Coordinating] = []

    package var didCompleteTransition: (Route) -> Void = { _ in }

    public var identifier: String {
        String(describing: Self.self)
    }

    public init(initialRoute: Route?) {
        super.init()
        if let initialRoute {
            let initialTransition = prepareTransition(for: initialRoute)
            performTransition(initialTransition) { [weak self] in
                self?.completeTransition(for: initialRoute)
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

    public func removeFromParent() {
        parent?.removeChild(self)
    }

    public func addChild(_ coordinator: any Coordinating) {
        guard !children.contains(where: { $0 === coordinator }) else { return }
        children.append(coordinator)
        coordinator.registerParent(self)
    }

    public func registerParent(_ coordinator: any Coordinating) {
        parent = coordinator
    }

    public func removeChild(_ coordinator: any Coordinating) {
        if let childIndex = children.firstIndex(where: { $0 === coordinator }) {
            let childCoordinator = children[childIndex]
            childCoordinator.removeAllChildren()
            children.remove(at: childIndex)
        } else {
            logger.warning("Couldn't remove coordinator: \(String(describing: coordinator)). It's not a child coordinator.")
        }
    }

    public func removeAllChildren<T>(of type: T.Type) {
        children.removeAll(where: { $0 is T })
    }

    public func removeAllChildren() {
        children.forEach { $0.removeAllChildren() }
        children.removeAll()
    }

    public func removeChildrenIfNeeded() {
        children.removeAll { $0.canBeRemovedAsChild() }
    }

    /// Adds every coordinator contained in the transition's presentables as a child.
    func addChildren(of transition: Transition) {
        transition.presentables.compactMap { $0 as? (any Coordinating) }.forEach(addChild(_:))
    }

    open func contextTrigger(_ route: Route, with options: TransitionOptions = .default, completion: ContextPresentationHandler? = nil) {
        let transition = prepareTransition(for: route)
        performTransition(transition, with: options) { [weak self] in
            guard let self else { return }
            completion?(transition)
            completeTransition(for: route)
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

    open func completeTransition(for route: Route) {
        didCompleteTransition(route)
    }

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

extension Coordinating {
    func canBeRemovedAsChild() -> Bool {
        if let viewPresentable = self as? any ViewPresentable {
            return viewPresentable.canBeRemovedAsChild()
        } else if let windowPresentable = self as? any WindowPresentable {
            return windowPresentable.canBeRemovedAsChild()
        } else {
            return false
        }
    }
}
