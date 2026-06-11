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
