import AppKit

///
/// The non-generic base class of every coordinator.
///
/// It owns the coordinator tree, so the tree's rules hold for every coordinator
/// whatever its route and transition types: a child gets its parent the moment it
/// is added, and every removal path clears the removed coordinator's own subtree and
/// then its parent.
///
/// Subclass `ViewCoordinator`, `SceneCoordinator` or `AppCoordinator` instead of
/// this class. Its initializer is internal on purpose, so the tree only ever holds
/// coordinators, and `Coordinating` can only be adopted by them.
///
@MainActor
open class CoordinatorNode: NSResponder {
    /// The coordinator this one is a child of, if any.
    public private(set) weak var parent: (any Coordinating)?

    /// The coordinators this one manages, in the order they were added.
    public private(set) var children: [any Coordinating] = []

    /// Observers told about every route this coordinator finishes, in registration
    /// order. Kept here rather than on `Coordinator`, so that reporting does not depend
    /// on anything a subclass overrides.
    private var completedRouteObservers: [(identifier: Int, observer: @MainActor (any Routable) -> Void)] = []

    private var nextCompletedRouteObserverIdentifier = 0

    /// A debugging label. Children are compared by identity, never by this label.
    public var identifier: String {
        String(describing: type(of: self))
    }

    ///
    /// Whether the parent may drop this coordinator when it prunes its children.
    ///
    /// The parent prunes after each of its transitions, and a scene coordinator also
    /// detaches itself when its root window closes. Pruning releases the coordinator
    /// unless something else retains it.
    ///
    /// The default is `false`: a coordinator that shows nothing stays until it is
    /// removed explicitly. `ViewCoordinator` returns `true` once its root view
    /// controller is neither presented, presenting, a child, nor in a window.
    /// `SceneCoordinator` returns `true` once its root window is neither visible,
    /// miniaturized, nor attached as a sheet.
    ///
    /// Override to keep a coordinator whose content is off screen on purpose — a
    /// window hidden for reuse, a document window waiting for its document to approve
    /// closing — and return `super.isRemovableFromParent` otherwise. The override must
    /// have no side effects: never load a view or a window to answer.
    ///
    open var isRemovableFromParent: Bool {
        false
    }

    override init() {
        super.init()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: Adding children

    ///
    /// Adds `coordinator` as a child and makes this coordinator its parent.
    ///
    /// Adding a coordinator that is already a child does nothing; children are
    /// compared by identity.
    ///
    public func addChild(_ coordinator: any Coordinating) {
        guard !children.contains(where: { $0 === coordinator }) else { return }
        guard let parentCoordinator = self as? any Coordinating else {
            // Only `Coordinator` derives from this class, and it is `Coordinating`.
            assertionFailure("\(identifier) is not Coordinating, so it cannot hold children.")
            return
        }
        children.append(coordinator)
        coordinator.parent = parentCoordinator
    }

    // MARK: Removing children

    /// Removes `coordinator` from the children, together with its own subtree.
    public func removeChild(_ coordinator: any Coordinating) {
        removeChildNode(coordinator)
    }

    /// Removes every child that is an instance of `type`, together with its subtree.
    public func removeAllChildren<CoordinatorType>(of type: CoordinatorType.Type) {
        let removedChildren = children.filter { $0 is CoordinatorType }
        children.removeAll { $0 is CoordinatorType }
        removedChildren.forEach(detach)
    }

    /// Removes every child, together with its subtree.
    public func removeAllChildren() {
        let removedChildren = children
        children.removeAll()
        removedChildren.forEach(detach)
    }

    /// Removes this coordinator from its parent's children.
    public func removeFromParent() {
        parent?.removeChildNode(self)
    }

    ///
    /// Removes every child whose `isRemovableFromParent` is `true`.
    ///
    /// Coordinators call this when each of their transitions completes, and a scene
    /// coordinator also calls it when its root window closes.
    ///
    public func removeChildrenIfNeeded() {
        var retainedChildren: [any Coordinating] = []
        var removedChildren: [any Coordinating] = []
        for child in children {
            if child.isRemovableFromParent {
                removedChildren.append(child)
            } else {
                retainedChildren.append(child)
            }
        }
        children = retainedChildren
        removedChildren.forEach(detach)
    }

    private func removeChildNode(_ node: CoordinatorNode) {
        guard let childIndex = children.firstIndex(where: { $0 === node }) else {
            logger.warning("Couldn't remove coordinator: \(String(describing: node)). It's not a child coordinator.")
            return
        }
        let removedChild = children.remove(at: childIndex)
        detach(removedChild)
    }

    /// Tears down a coordinator that has just been taken out of `children`: its own
    /// subtree goes first, then its parent reference is cleared. Every removal path
    /// funnels through here so the tree cannot be left holding a stale parent.
    private func detach(_ coordinator: any Coordinating) {
        coordinator.removeAllChildren()
        coordinator.parent = nil
    }

    // MARK: Completed routes

    /// Registers `observer` to be called with every route this coordinator finishes.
    /// Returns the identifier that removes it again.
    func addCompletedRouteObserver(erasingRouteType observer: @escaping @MainActor (any Routable) -> Void) -> Int {
        let identifier = nextCompletedRouteObserverIdentifier
        nextCompletedRouteObserverIdentifier += 1
        completedRouteObservers.append((identifier: identifier, observer: observer))
        return identifier
    }

    /// Stops calling the observer registered under `identifier`.
    package func removeCompletedRouteObserver(withIdentifier identifier: Int) {
        completedRouteObservers.removeAll { $0.identifier == identifier }
    }

    /// Tells every completed-route observer about `route`. Not overridable, so no
    /// subclass can cut the observers off.
    func reportCompletedRoute(_ route: any Routable) {
        for (_, observer) in completedRouteObservers {
            observer(route)
        }
    }

    // MARK: Deprecated

    @available(*, deprecated, message: "The coordinator tree sets the parent itself. Call addChild(_:) on the parent instead.")
    public func registerParent(_ coordinator: any Coordinating) {
        parent = coordinator
    }

    @available(*, deprecated, message: "The coordinator tree clears the parent itself. Call removeChild(_:) or removeFromParent() on the parent instead.")
    public func unregisterParent() {
        parent = nil
    }
}
