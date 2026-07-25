import AppKit
import CocoaCoordinator

enum TestRoute: Routable, Equatable {
    case initial
    case next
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
        BasicViewTransition(presentables: []) { _, _, _, completion in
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

/// Subclasses that record the presentation callback, so that dispatch to a
/// subclass implementation can be asserted rather than assumed.
///
/// Note the asymmetry, which the tests exist to pin down: the AppKit classes get
/// `@objc` inferred for a method matching the optional requirement, so no `override`
/// is involved, while the generic coordinators need the base-class member and
/// therefore do use `override`.

final class PresentationRecordingViewController: NSViewController {
    private(set) var presentationCallbackCount = 0
    private(set) var lastPresentationContext: (any Presentable)?

    override func loadView() { view = NSView() }

    func presented(from presentable: (any Presentable)?) {
        presentationCallbackCount += 1
        lastPresentationContext = presentable
    }
}

final class PresentationRecordingWindowController: NSWindowController {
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

/// A view controller that implements nothing — the optional requirement must be
/// skipped without tripping over a missing selector.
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
