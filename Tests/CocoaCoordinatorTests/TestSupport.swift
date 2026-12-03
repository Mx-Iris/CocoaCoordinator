import AppKit
import CocoaCoordinator

enum TestRoute: Routable, Equatable {
    case initial
    case next
}

/// Routes of a child module, mapped onto `TestRoute` by a redirection router.
enum ChildTestRoute: Routable, Equatable {
    case detail
}

/// A view controller usable without a nib in headless tests.
final class TestViewController: NSViewController {
    override func loadView() {
        view = NSView()
    }
}

@MainActor
final class TestViewCoordinator: ViewCoordinator<TestRoute, BasicViewTransition> {
    private let transitionProvider: @MainActor (TestRoute) -> BasicViewTransition

    init(
        rootViewController: NSViewController = TestViewController(),
        initialRoute: TestRoute? = nil,
        transitionProvider: @escaping @MainActor (TestRoute) -> BasicViewTransition = { _ in .none() }
    ) {
        self.transitionProvider = transitionProvider
        super.init(rootViewController: rootViewController, initialRoute: initialRoute)
    }

    override func prepareTransition(for route: TestRoute) -> BasicViewTransition {
        transitionProvider(route)
    }
}

/// Produces a transition whose completion is captured and fired manually,
/// for asserting on completion ordering.
@MainActor
final class ManualTransitionDriver {
    private(set) var pendingCompletion: PresentationHandler?

    func makeTransition() -> BasicViewTransition {
        BasicViewTransition(presentables: []) { _, completion in
            self.pendingCompletion = completion
        }
    }

    func finish() {
        let completion = pendingCompletion
        pendingCompletion = nil
        completion?()
    }
}

/// A no-op presentation animator so presentation bookkeeping can be exercised
/// without a visible window.
final class TestPresentationAnimator: NSObject, NSViewControllerPresentationAnimator {
    func animatePresentation(of viewController: NSViewController, from fromViewController: NSViewController) {}
    func animateDismissal(of viewController: NSViewController, from fromViewController: NSViewController) {}
}

@MainActor
final class TestSceneCoordinator: SceneCoordinator<TestRoute, BasicSceneTransition> {
    init() {
        let window = NSWindow(contentViewController: TestViewController())
        window.isReleasedWhenClosed = false
        super.init(windowController: NSWindowController(window: window), initialRoute: nil)
    }

    /// A scene over a window controller of the caller's choosing, for example one
    /// whose window was never loaded.
    init(windowController: NSWindowController) {
        super.init(windowController: windowController, initialRoute: nil)
    }

    override func prepareTransition(for route: TestRoute) -> BasicSceneTransition {
        .none()
    }
}

/// A router written before `trigger(_:with:completion:)` became the requirement: it
/// implements only `contextTrigger`. Its conformance is expected to warn that a
/// deprecated default implementation satisfies `trigger(_:with:completion:)`.
@MainActor
final class LegacyContextTriggerRouter: Router {
    private(set) var triggeredRoutes: [TestRoute] = []

    func contextTrigger(_ route: TestRoute, with options: TransitionOptions, completion: ContextPresentationHandler?) {
        triggeredRoutes.append(route)
        completion?(AppTransition.none())
    }
}

/// A router that implements only the current requirement.
@MainActor
final class TriggerOnlyRouter: Router {
    private(set) var triggeredRoutes: [TestRoute] = []

    /// Calls the completion a second time, as a careless custom router might.
    var callsCompletionTwice = false

    func trigger(_ route: TestRoute, with options: TransitionOptions, completion: PresentationHandler?) {
        triggeredRoutes.append(route)
        completion?()
        if callsCompletionTwice {
            completion?()
        }
    }
}

/// A view coordinator whose `completeTransition(for:)` override records the route
/// and, like most app overrides, never calls `super`.
@MainActor
final class HookRecordingViewCoordinator: ViewCoordinator<TestRoute, BasicViewTransition> {
    private(set) var hookRoutes: [TestRoute] = []

    /// Called from the hook, so a test can record when the hook ran relative to
    /// other observers.
    var onHook: (TestRoute) -> Void = { _ in }

    init(initialRoute: TestRoute? = nil) {
        super.init(rootViewController: TestViewController(), initialRoute: initialRoute)
    }

    override func prepareTransition(for route: TestRoute) -> BasicViewTransition {
        .none()
    }

    override func completeTransition(for route: TestRoute) {
        hookRoutes.append(route)
        onHook(route)
    }
}

/// A view coordinator that asks to stay in the tree even when its content is off
/// screen — the shape of a coordinator whose view is hidden for reuse.
@MainActor
final class KeptViewCoordinator: ViewCoordinator<TestRoute, BasicViewTransition> {
    init() {
        super.init(rootViewController: TestViewController(), initialRoute: nil)
    }

    override var isRemovableFromParent: Bool {
        false
    }

    override func prepareTransition(for route: TestRoute) -> BasicViewTransition {
        .none()
    }
}

/// A scene coordinator that asks to stay in the tree after its window closes — the
/// shape of a window hidden for reuse, or a document window.
@MainActor
final class KeptSceneCoordinator: SceneCoordinator<TestRoute, BasicSceneTransition> {
    init() {
        let window = NSWindow(contentViewController: TestViewController())
        window.isReleasedWhenClosed = false
        super.init(windowController: NSWindowController(window: window), initialRoute: nil)
    }

    override var isRemovableFromParent: Bool {
        false
    }

    override func prepareTransition(for route: TestRoute) -> BasicSceneTransition {
        .none()
    }
}

@MainActor
final class TestAppCoordinator: AppCoordinator<TestRoute> {
    override func prepareTransition(for route: TestRoute) -> AppTransition {
        .none()
    }
}

@MainActor
final class ValidationTestCoordinator: AppCoordinator<TestRoute> {
    override func prepareTransition(for route: TestRoute) -> AppTransition {
        .none()
    }

    @objc func coordinatorTestAction(_ sender: Any?) {}
}

// MARK: - Presentation callback recorders

/// Types that record the presentation callback, so that delivery to a subclass
/// implementation can be asserted rather than assumed.
///
/// AppKit's classes adopt `Presentable` in a library extension, so their subclasses
/// opt in to the callback by declaring `PresentationObserving` themselves. The
/// coordinators already conform on their base class and are overridden instead.

final class PresentationRecordingViewController: NSViewController, PresentationObserving {
    private(set) var presentationCallbackCount = 0
    private(set) var lastPresentationContext: (any Presentable)?

    override func loadView() { view = NSView() }

    func presented(from presentable: (any Presentable)?) {
        presentationCallbackCount += 1
        lastPresentationContext = presentable
    }
}

final class PresentationRecordingWindowController: NSWindowController, PresentationObserving {
    private(set) var presentationCallbackCount = 0
    private(set) var lastPresentationContext: (any Presentable)?

    convenience init() {
        let window = NSWindow(contentViewController: TestViewController())
        window.isReleasedWhenClosed = false
        self.init(window: window)
    }

    func presented(from presentable: (any Presentable)?) {
        presentationCallbackCount += 1
        lastPresentationContext = presentable
    }
}

/// A generic view controller that records the callback itself — the shape of an
/// app-level `ListViewController<Item>`.
final class PresentationRecordingGenericViewController<Payload>: NSViewController, PresentationObserving {
    private(set) var presentationCallbackCount = 0
    private(set) var lastPresentationContext: (any Presentable)?

    override func loadView() { view = NSView() }

    func presented(from presentable: (any Presentable)?) {
        presentationCallbackCount += 1
        lastPresentationContext = presentable
    }
}

/// A generic base view controller with no callback of its own.
class GenericBaseViewController<Payload>: NSViewController {
    override func loadView() { view = NSView() }
}

/// A non-generic subclass of a generic base view controller, opting in itself.
final class PresentationRecordingGenericBaseSubclassViewController: GenericBaseViewController<Int>, PresentationObserving {
    private(set) var presentationCallbackCount = 0
    private(set) var lastPresentationContext: (any Presentable)?

    func presented(from presentable: (any Presentable)?) {
        presentationCallbackCount += 1
        lastPresentationContext = presentable
    }
}

/// A generic app-level base view controller that observes the callback with an
/// empty default — the shape of a `BaseViewController<ViewModel>` whose subclasses
/// override the hook.
class PresentationObservingGenericBaseViewController<Payload>: NSViewController, PresentationObserving {
    override func loadView() { view = NSView() }

    func presented(from presentable: (any Presentable)?) {}
}

final class PresentationRecordingOverridingViewController: PresentationObservingGenericBaseViewController<Int> {
    private(set) var presentationCallbackCount = 0
    private(set) var lastPresentationContext: (any Presentable)?

    override func presented(from presentable: (any Presentable)?) {
        presentationCallbackCount += 1
        lastPresentationContext = presentable
    }
}

/// Implements the callback but never declares `PresentationObserving` — the
/// documented opt-in contract says it is not called.
final class UndeclaredObserverViewController: NSViewController {
    private(set) var presentationCallbackCount = 0

    override func loadView() { view = NSView() }

    func presented(from presentable: (any Presentable)?) {
        presentationCallbackCount += 1
    }
}

/// A view controller that observes nothing.
final class SilentViewController: NSViewController {
    override func loadView() { view = NSView() }
}

@MainActor
final class PresentationRecordingViewCoordinator: ViewCoordinator<TestRoute, BasicViewTransition> {
    private(set) var presentationCallbackCount = 0
    private(set) var lastPresentationContext: (any Presentable)?

    init() {
        super.init(rootViewController: TestViewController(), initialRoute: nil)
    }

    override func prepareTransition(for route: TestRoute) -> BasicViewTransition {
        .none()
    }

    override func presented(from presentable: (any Presentable)?) {
        presentationCallbackCount += 1
        lastPresentationContext = presentable
    }
}

@MainActor
final class PresentationRecordingSceneCoordinator: SceneCoordinator<TestRoute, BasicSceneTransition> {
    private(set) var presentationCallbackCount = 0
    private(set) var lastPresentationContext: (any Presentable)?

    init() {
        let window = NSWindow(contentViewController: TestViewController())
        window.isReleasedWhenClosed = false
        super.init(windowController: NSWindowController(window: window), initialRoute: nil)
    }

    override func prepareTransition(for route: TestRoute) -> BasicSceneTransition {
        .none()
    }

    override func presented(from presentable: (any Presentable)?) {
        presentationCallbackCount += 1
        lastPresentationContext = presentable
    }
}
