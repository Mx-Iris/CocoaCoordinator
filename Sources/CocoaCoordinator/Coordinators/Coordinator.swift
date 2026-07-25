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

    public func unregisterParent() {
        parent = nil
    }

    public func removeChild(_ coordinator: any Coordinating) {
        if let childIndex = children.firstIndex(where: { $0 === coordinator }) {
            let childCoordinator = children[childIndex]
            children.remove(at: childIndex)
            detach(childCoordinator)
        } else {
            logger.warning("Couldn't remove coordinator: \(String(describing: coordinator)). It's not a child coordinator.")
        }
    }

    public func removeAllChildren<CoordinatorType>(of type: CoordinatorType.Type) {
        let removedChildren = children.filter { $0 is CoordinatorType }
        children.removeAll { $0 is CoordinatorType }
        removedChildren.forEach(detach)
    }

    public func removeAllChildren() {
        let removedChildren = children
        children.removeAll()
        removedChildren.forEach(detach)
    }

    public func removeChildrenIfNeeded() {
        var retainedChildren: [any Coordinating] = []
        var removedChildren: [any Coordinating] = []
        for child in children {
            if child.canBeRemovedAsChild() {
                removedChildren.append(child)
            } else {
                retainedChildren.append(child)
            }
        }
        children = retainedChildren
        removedChildren.forEach(detach)
    }

    /// Tears down a coordinator that has just been taken out of `children`: its own
    /// subtree goes first, then its parent reference is cleared. Every removal path
    /// funnels through here so the tree cannot be left holding a stale parent.
    private func detach(_ coordinator: any Coordinating) {
        coordinator.removeAllChildren()
        coordinator.unregisterParent()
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
    /// Called whenever the coordinator is shown to the user by a transition, with the
    /// context it is shown in — another view controller, a window, a coordinator — or
    /// `nil` when the context cannot be determined. Override to react to it.
    ///
    /// - Note:
    ///     This member must exist here, explicitly annotated, and must not be removed.
    ///     `Presentable.presented(from:)` is an optional `@objc` requirement, so it is
    ///     dispatched through the Objective-C method table. Swift infers `@objc` for a
    ///     subclass method matching such a requirement only on non-generic classes;
    ///     `Coordinator` is generic, so a subclass implementation would never be
    ///     registered and would silently never run. Declaring the member here — with
    ///     the selector the protocol specifies — puts it in the method table once, and
    ///     subclass `override`s inherit that registration.
    ///
    @objc(cocoaCoordinatorPresentedFrom:)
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
