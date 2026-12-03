import AppKit

@MainActor
public struct Transition<WindowController, ViewController>: TransitionProtocol {
    ///
    /// What a transition works with when it is performed: the performing
    /// coordinator's window controller and view controller, and the options the
    /// route was triggered with.
    ///
    @MainActor
    public struct Context {
        /// The window controller of the coordinator performing the transition, or
        /// `nil` for coordinators without one.
        public let windowController: WindowController?

        /// The options the route was triggered with.
        public let options: TransitionOptions

        /// The view controller the coordinator passed in, before any fallback.
        let providedViewController: ViewController?

        ///
        /// The view controller the transition targets: the one the coordinator passed
        /// in, otherwise the window controller's current content view controller.
        ///
        /// Read it when it is needed rather than up front: in a `.multiple` chain an
        /// earlier step, such as `.show(_:)`, may install the content view controller
        /// that a later step targets.
        ///
        public var viewController: ViewController? {
            providedViewController
                ?? ((windowController as? NSWindowController)?.contentViewController as? ViewController)
        }
    }

    // MARK: Stored properties

    private let performClosure: @MainActor (_ context: Context, _ completion: @escaping () -> Void) -> Void

    public let presentables: [any Presentable]

    // MARK: Initialization

    ///
    /// Creates a transition from a closure that performs it.
    ///
    /// - Parameters:
    ///   - presentables: What the transition shows. Coordinators among them become
    ///     children of the performing coordinator.
    ///   - perform: Performs the transition. Call `completion` exactly once on every
    ///     path, early returns included; a `.multiple` chain stalls on a dropped
    ///     completion.
    ///
    public init(
        presentables: [any Presentable],
        perform: @escaping @MainActor (_ context: Context, _ completion: @escaping () -> Void) -> Void
    ) {
        self.presentables = presentables
        self.performClosure = perform
    }

    // MARK: Performing

    public func perform(on windowController: WindowController?, in viewController: ViewController?, with options: TransitionOptions, completion: PresentationHandler?) {
        let completionGuard = CompletionGuard(completion: completion, transitionDescription: String(describing: Self.self))
        let context = Context(windowController: windowController, options: options, providedViewController: viewController)
        performClosure(context) { completionGuard.fulfill() }
    }

    /// Performs the transition with a context another transition was given, keeping
    /// its view controller unresolved so this transition resolves it when it runs.
    func perform(in context: Context, completion: PresentationHandler?) {
        perform(on: context.windowController, in: context.providedViewController, with: context.options, completion: completion)
    }
}

// MARK: - Deprecated

extension Transition {
    @available(*, deprecated, message: "Use init(presentables:perform:) with a closure that takes a Context and a completion.")
    public typealias PerformClosure = @MainActor (
        _ windowController: WindowController?,
        _ viewController: ViewController?,
        _ options: TransitionOptions,
        _ completion: PresentationHandler?
    ) -> Void

    ///
    /// Creates a transition from a closure that takes the window controller, the
    /// view controller and the options as separate arguments.
    ///
    /// The closure receives the view controller the coordinator passed in, without
    /// falling back to the window controller's content view controller.
    ///
    @available(*, deprecated, message: "Use init(presentables:perform:) with a closure that takes a Context and a completion.")
    public init(presentables: [any Presentable], perform: @escaping PerformClosure) {
        self.init(presentables: presentables) { context, completion in
            perform(context.windowController, context.providedViewController, context.options, completion)
        }
    }
}
