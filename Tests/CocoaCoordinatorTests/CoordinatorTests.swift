import XCTest
import AppKit
import CocoaCoordinator

@MainActor
final class CoordinatorTests: XCTestCase {
    // MARK: Child lifecycle

    func testChildrenArePrunedAfterTransitionCompletes() {
        let parentRootViewController = TestViewController()
        let parentCoordinator = TestViewCoordinator(rootViewController: parentRootViewController)
        let childCoordinator = TestViewCoordinator()
        parentRootViewController.addChild(childCoordinator.rootViewController)

        let embedTransition = BasicViewTransition(presentables: [childCoordinator]) { _, completion in
            completion()
        }
        parentCoordinator.performTransition(embedTransition)
        XCTAssertEqual(parentCoordinator.children.count, 1)

        childCoordinator.rootViewController.removeFromParent()
        parentCoordinator.performTransition(.none())
        XCTAssertTrue(parentCoordinator.children.isEmpty)
    }

    func testChildInHierarchyIsNotPruned() {
        let parentRootViewController = TestViewController()
        let parentCoordinator = TestViewCoordinator(rootViewController: parentRootViewController)
        let childCoordinator = TestViewCoordinator()
        parentRootViewController.addChild(childCoordinator.rootViewController)
        parentCoordinator.addChild(childCoordinator)

        parentCoordinator.performTransition(.none())

        XCTAssertEqual(parentCoordinator.children.count, 1)
        XCTAssertTrue(parentCoordinator.children.first === childCoordinator)
    }

    func testRemoveChildUsesIdentity() {
        let parentCoordinator = TestViewCoordinator()
        let firstChild = TestViewCoordinator()
        let secondChild = TestViewCoordinator()
        parentCoordinator.addChild(firstChild)
        parentCoordinator.addChild(secondChild)

        parentCoordinator.removeChild(secondChild)

        XCTAssertEqual(parentCoordinator.children.count, 1)
        XCTAssertTrue(parentCoordinator.children.first === firstChild)
    }

    func testAddingTheSameChildMoreThanOnceIsIdempotent() {
        let parentCoordinator = TestViewCoordinator()
        let childCoordinator = TestViewCoordinator()

        parentCoordinator.addChild(childCoordinator)
        parentCoordinator.addChild(childCoordinator)

        XCTAssertEqual(parentCoordinator.children.count, 1)
        XCTAssertTrue(parentCoordinator.children.first === childCoordinator)
    }

    func testAddChildMakesTheParentTheChildsParent() {
        let parentCoordinator = TestViewCoordinator()
        let childCoordinator = TestViewCoordinator()

        parentCoordinator.addChild(childCoordinator)

        XCTAssertTrue(childCoordinator.parent === parentCoordinator)
    }

    func testRemoveChildClearsTheChildsParentAndItsSubtree() {
        let parentCoordinator = TestViewCoordinator()
        let childCoordinator = TestViewCoordinator()
        let grandchildCoordinator = TestViewCoordinator()
        parentCoordinator.addChild(childCoordinator)
        childCoordinator.addChild(grandchildCoordinator)

        parentCoordinator.removeChild(childCoordinator)

        XCTAssertNil(childCoordinator.parent)
        XCTAssertTrue(childCoordinator.children.isEmpty)
        XCTAssertNil(grandchildCoordinator.parent)
    }

    /// `Coordinating` requires a `CoordinatorNode` superclass; existentials constrained
    /// by its primary associated types must keep working and expose the tree.
    func testConstrainedCoordinatingExistentialExposesTheTree() {
        let parentCoordinator = TestViewCoordinator()
        let childCoordinator: any Coordinating<TestRoute, BasicViewTransition> = TestViewCoordinator()

        parentCoordinator.addChild(childCoordinator)

        XCTAssertTrue(childCoordinator.parent === parentCoordinator)
        XCTAssertTrue(parentCoordinator.children.first === childCoordinator)
    }

    /// Calls the deprecated API on purpose; the deprecation keeps the call from warning.
    @available(*, deprecated)
    func testDeprecatedRegisterParentStillSetsTheParent() {
        let parentCoordinator = TestViewCoordinator()
        let childCoordinator = TestViewCoordinator()

        childCoordinator.registerParent(parentCoordinator)
        XCTAssertTrue(childCoordinator.parent === parentCoordinator)

        childCoordinator.unregisterParent()
        XCTAssertNil(childCoordinator.parent)
    }

    func testViewCoordinatorIsRemovableOnceItsRootViewControllerLeavesTheHierarchy() {
        let parentRootViewController = TestViewController()
        let childCoordinator = TestViewCoordinator()
        parentRootViewController.addChild(childCoordinator.rootViewController)
        XCTAssertFalse(childCoordinator.isRemovableFromParent)

        childCoordinator.rootViewController.removeFromParent()

        XCTAssertTrue(childCoordinator.isRemovableFromParent)
    }

    func testSceneCoordinatorWhoseWindowWasNeverLoadedIsRemovableWithoutLoadingIt() {
        // A nib-based controller: one created without a nib reports its window as
        // loaded from the start, so it cannot show whether the check loads it.
        let windowController = NSWindowController(windowNibName: "NeverLoadedWindow")
        let sceneCoordinator = TestSceneCoordinator(windowController: windowController)

        XCTAssertTrue(sceneCoordinator.isRemovableFromParent)
        XCTAssertFalse(windowController.isWindowLoaded)
    }

    func testChildThatOverridesRemovabilityIsKeptAfterTheParentsTransition() {
        let parentCoordinator = TestViewCoordinator()
        let keptCoordinator = KeptViewCoordinator()
        parentCoordinator.addChild(keptCoordinator)

        parentCoordinator.performTransition(.none())

        XCTAssertTrue(parentCoordinator.children.first === keptCoordinator)
    }

    func testPruningDoesNotForceLoadView() {
        let parentCoordinator = TestViewCoordinator()
        let childCoordinator = TestViewCoordinator()
        parentCoordinator.addChild(childCoordinator)

        parentCoordinator.performTransition(.none())

        XCTAssertTrue(parentCoordinator.children.isEmpty)
        XCTAssertFalse(childCoordinator.rootViewController.isViewLoaded)
    }

    // MARK: Completion discipline

    // MARK: Transition context

    func testContextViewControllerFallsBackToTheWindowControllersContent() {
        let contentViewController = TestViewController()
        let window = NSWindow(contentViewController: contentViewController)
        window.isReleasedWhenClosed = false
        let windowController = NSWindowController(window: window)

        var targetedViewController: NSViewController?
        let capturingTransition = BasicSceneTransition(presentables: []) { context, completion in
            targetedViewController = context.viewController
            completion()
        }
        capturingTransition.perform(on: windowController, in: nil, with: .default, completion: nil)

        XCTAssertTrue(targetedViewController === contentViewController)
    }

    /// The fallback is resolved when read, so a later step of a `.multiple` chain
    /// targets the content view controller an earlier step installed.
    func testMultipleChainStepSeesTheContentViewControllerAnEarlierStepInstalled() {
        let window = NSWindow(contentViewController: TestViewController())
        window.isReleasedWhenClosed = false
        let windowController = NSWindowController(window: window)
        let installedViewController = TestViewController()

        let installingStep = BasicSceneTransition(presentables: []) { context, completion in
            context.windowController?.contentViewController = installedViewController
            completion()
        }
        var targetedViewController: NSViewController?
        let capturingStep = BasicSceneTransition(presentables: []) { context, completion in
            targetedViewController = context.viewController
            completion()
        }
        BasicSceneTransition.multiple(installingStep, capturingStep).perform(on: windowController, in: nil, with: .default, completion: nil)

        XCTAssertTrue(targetedViewController === installedViewController)
    }

    /// Calls the deprecated initializer on purpose; the deprecation keeps the call from
    /// warning. Its closure keeps receiving the view controller exactly as passed.
    @available(*, deprecated)
    func testDeprecatedPerformClosureReceivesTheViewControllerWithoutFallback() {
        let window = NSWindow(contentViewController: TestViewController())
        window.isReleasedWhenClosed = false
        let windowController = NSWindowController(window: window)

        var receivedViewController: NSViewController?
        var receivedOptions: TransitionOptions?
        let legacyTransition = BasicSceneTransition(presentables: []) { _, viewController, options, completion in
            receivedViewController = viewController
            receivedOptions = options
            completion?()
        }
        var completed = false
        legacyTransition.perform(on: windowController, in: nil, with: TransitionOptions(animated: false)) {
            completed = true
        }

        XCTAssertNil(receivedViewController)
        XCTAssertEqual(receivedOptions?.animated, false)
        XCTAssertTrue(completed)
    }

    func testMultipleChainExecutesInOrderAndCompletesOnce() {
        var executionOrder: [Int] = []
        func step(_ stepIndex: Int) -> BasicViewTransition {
            BasicViewTransition(presentables: []) { _, completion in
                executionOrder.append(stepIndex)
                completion()
            }
        }

        var completionCallCount = 0
        BasicViewTransition.multiple(step(1), step(2), step(3)).perform(on: nil, in: nil, with: .default) {
            completionCallCount += 1
        }

        XCTAssertEqual(executionOrder, [1, 2, 3])
        XCTAssertEqual(completionCallCount, 1)
    }

    func testPresentWithNilContextStillCallsCompletion() {
        var completed = false
        BasicViewTransition.present(TestViewController(), mode: .sheet).perform(on: nil, in: nil, with: .default) {
            completed = true
        }
        XCTAssertTrue(completed)
    }

    func testCompletionGuardReportsDroppedCompletion() {
        var recordedViolations: [CompletionGuard.Violation] = []
        let originalHandler = CompletionGuard.violationHandler
        defer { CompletionGuard.violationHandler = originalHandler }
        CompletionGuard.violationHandler = { violation, _ in recordedViolations.append(violation) }

        let droppingTransition = BasicViewTransition(presentables: []) { _, _ in }
        droppingTransition.perform(on: nil, in: nil, with: .default) {}

        XCTAssertEqual(recordedViolations, [.droppedWithoutCalling])
    }

    func testCompletionGuardReportsDoubleCall() {
        var recordedViolations: [CompletionGuard.Violation] = []
        let originalHandler = CompletionGuard.violationHandler
        defer { CompletionGuard.violationHandler = originalHandler }
        CompletionGuard.violationHandler = { violation, _ in recordedViolations.append(violation) }

        var completionCallCount = 0
        let doubleCallingTransition = BasicViewTransition(presentables: []) { _, completion in
            completion()
            completion()
        }
        doubleCallingTransition.perform(on: nil, in: nil, with: .default) {
            completionCallCount += 1
        }

        XCTAssertEqual(completionCallCount, 1)
        XCTAssertEqual(recordedViolations, [.calledMoreThanOnce])
    }

    // MARK: Initial route timing

    func testInitialRouteCompletesAfterTransitionCompletion() {
        let driver = ManualTransitionDriver()
        let coordinator = TestViewCoordinator(initialRoute: .initial) { _ in driver.makeTransition() }

        var completedRoutes: [TestRoute] = []
        _ = coordinator.addCompletedRouteObserver { completedRoutes.append($0) }
        XCTAssertTrue(completedRoutes.isEmpty)

        driver.finish()
        XCTAssertEqual(completedRoutes, [.initial])
    }

    func testInitialRouteReachesTheCompleteTransitionHook() {
        let coordinator = HookRecordingViewCoordinator(initialRoute: .initial)

        XCTAssertEqual(coordinator.hookRoutes, [.initial])
    }

    // MARK: Completed routes

    /// Overrides of `completeTransition(for:)` rarely call `super`; observers must be
    /// told regardless, and after the hook has run.
    func testCompleteTransitionOverrideWithoutSuperStillReportsTheRouteToObservers() {
        let coordinator = HookRecordingViewCoordinator()
        var events: [String] = []
        coordinator.onHook = { events.append("hook \($0)") }
        _ = coordinator.addCompletedRouteObserver { events.append("observer \($0)") }

        coordinator.trigger(.next)

        XCTAssertEqual(events, ["hook next", "observer next"])
    }

    func testCompletedRoutesYieldsEachFinishedRouteInOrder() async {
        let coordinator = TestViewCoordinator()
        let completedRoutes = coordinator.completedRoutes()

        coordinator.trigger(.next)
        coordinator.trigger(.initial)

        var receivedRoutes: [TestRoute] = []
        for await route in completedRoutes {
            receivedRoutes.append(route)
            if receivedRoutes.count == 2 { break }
        }
        XCTAssertEqual(receivedRoutes, [.next, .initial])
    }

    func testRemovedCompletedRouteObserverIsNoLongerCalled() {
        let coordinator = TestViewCoordinator()
        var completedRoutes: [TestRoute] = []
        let observerIdentifier = coordinator.addCompletedRouteObserver { completedRoutes.append($0) }

        coordinator.trigger(.next)
        coordinator.removeCompletedRouteObserver(withIdentifier: observerIdentifier)
        coordinator.trigger(.initial)

        XCTAssertEqual(completedRoutes, [.next])
    }

    // MARK: Routers

    func testCoordinatorTriggerRunsTheTransitionAndCallsTheCompletion() {
        var transitionRan = false
        let coordinator = TestViewCoordinator { _ in
            BasicViewTransition(presentables: []) { _, completion in
                transitionRan = true
                completion()
            }
        }

        var completed = false
        coordinator.trigger(.next, with: .default) { completed = true }

        XCTAssertTrue(transitionRan)
        XCTAssertTrue(completed)
    }

    func testRouterImplementingOnlyContextTriggerStillTriggers() {
        let legacyRouter = LegacyContextTriggerRouter()
        let router: any Router<TestRoute> = legacyRouter

        var completed = false
        router.trigger(.next) { completed = true }

        XCTAssertEqual(legacyRouter.triggeredRoutes, [.next])
        XCTAssertTrue(completed)
    }

    /// Calls the deprecated requirement on purpose; the deprecation keeps the call from
    /// warning.
    @available(*, deprecated)
    func testRouterImplementingOnlyTriggerAnswersContextTriggerWithAnEmptyContext() {
        let triggerOnlyRouter = TriggerOnlyRouter()
        let router: any Router<TestRoute> = triggerOnlyRouter

        var reportedPresentables: [any Presentable]?
        router.contextTrigger(.next, with: .default) { context in
            reportedPresentables = context.presentables
        }

        XCTAssertEqual(triggerOnlyRouter.triggeredRoutes, [.next])
        XCTAssertEqual(reportedPresentables?.count, 0)
    }

    func testTriggerAndWaitReturnsAfterTheTransitionCompletes() async {
        let driver = ManualTransitionDriver()
        let coordinator = TestViewCoordinator { _ in driver.makeTransition() }

        var returned = false
        let waitingTask = Task {
            await coordinator.triggerAndWait(.next)
            returned = true
        }
        for _ in 0..<100 where driver.pendingCompletion == nil {
            await Task.yield()
        }
        XCTAssertNotNil(driver.pendingCompletion, "The transition should have started.")
        XCTAssertFalse(returned)

        driver.finish()
        await waitingTask.value

        XCTAssertTrue(returned)
    }

    func testTriggerAndWaitReturnsOnceWhenTheRouterCallsItsCompletionTwice() async {
        let triggerOnlyRouter = TriggerOnlyRouter()
        triggerOnlyRouter.callsCompletionTwice = true

        await triggerOnlyRouter.triggerAndWait(.next)

        XCTAssertEqual(triggerOnlyRouter.triggeredRoutes, [.next])
    }

    func testRedirectionRouterTriggersTheMappedRouteOnTheParent() {
        let parentRouter = TriggerOnlyRouter()
        let redirectionRouter = RedirectionRouter<TestRoute, ChildTestRoute>(
            viewController: TestViewController(),
            parent: parentRouter,
            map: { _ in .next }
        )

        var completed = false
        redirectionRouter.trigger(.detail) { completed = true }

        XCTAssertEqual(parentRouter.triggeredRoutes, [.next])
        XCTAssertTrue(completed)
    }

    func testRouteTransitionReportsCompletionOnTheRoutedCoordinator() {
        let appCoordinator = TestAppCoordinator(initialRoute: nil)
        let routedCoordinator = HookRecordingViewCoordinator()
        var observedRoutes: [TestRoute] = []
        _ = routedCoordinator.addCompletedRouteObserver { observedRoutes.append($0) }

        appCoordinator.performTransition(.route(.next, on: routedCoordinator))

        XCTAssertEqual(routedCoordinator.hookRoutes, [.next])
        XCTAssertEqual(observedRoutes, [.next])
    }

    // MARK: AppKit semantics

    func testDismissToRootDismissesAllPresentedViewControllers() {
        let rootViewController = TestViewController()
        let firstPresented = TestViewController()
        let secondPresented = TestViewController()
        let animator = TestPresentationAnimator()

        rootViewController.present(firstPresented, animator: animator)
        firstPresented.present(secondPresented, animator: animator)
        XCTAssertEqual(rootViewController.presentedViewControllers?.count, 1)
        XCTAssertEqual(firstPresented.presentedViewControllers?.count, 1)

        var completed = false
        BasicViewTransition.dismissToRoot().perform(on: nil, in: rootViewController, with: .default) { completed = true }

        XCTAssertTrue(completed)
        XCTAssertEqual(rootViewController.presentedViewControllers?.count ?? 0, 0)
        XCTAssertNil(firstPresented.presentingViewController)
        XCTAssertNil(secondPresented.presentingViewController)
    }

    func testBeginSheetCompletionFiresSynchronously() {
        let parentWindow = NSWindow(contentViewController: TestViewController())
        parentWindow.isReleasedWhenClosed = false
        let parentWindowController = NSWindowController(window: parentWindow)

        var completed = false
        var endResponse: NSApplication.ModalResponse?
        BasicSceneTransition.beginSheet(TestViewController(), onEnd: { endResponse = $0 }).perform(on: parentWindowController, in: nil, with: .default) {
            completed = true
        }

        XCTAssertTrue(completed)
        XCTAssertNil(endResponse)

        var endCompleted = false
        BasicSceneTransition.endSheet(response: .cancel).perform(on: parentWindowController, in: nil, with: .default) {
            endCompleted = true
        }
        XCTAssertTrue(endCompleted)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(endResponse, .cancel)
    }

    // MARK: Window as first-class citizen

    func testSceneCoordinatorIsAutoAddedAndPrunedByWindowState() {
        let parentCoordinator = TestViewCoordinator()
        let sceneCoordinator = TestSceneCoordinator()

        var pendingCompletion: PresentationHandler?
        let transition = BasicViewTransition(presentables: [sceneCoordinator]) { _, completion in
            pendingCompletion = completion
        }
        parentCoordinator.performTransition(transition)

        // Auto-added: SceneCoordinator participates in presentables via WindowPresentable.
        XCTAssertTrue(parentCoordinator.children.first === sceneCoordinator)

        // The window was never shown, so the completion-time pruning removes the child.
        pendingCompletion?()
        XCTAssertTrue(parentCoordinator.children.isEmpty)
    }

    func testRouteIncludesTheRoutedSceneCoordinatorAsAPresentable() {
        let sceneCoordinator = TestSceneCoordinator()
        let transition = AppTransition.route(.initial, on: sceneCoordinator)

        XCTAssertTrue(transition.presentables.contains { presentable in
            (presentable as AnyObject) === sceneCoordinator
        })
    }

    func testSceneCoordinatorWithVisibleWindowIsNotPruned() throws {
        let parentCoordinator = TestViewCoordinator()
        let sceneCoordinator = TestSceneCoordinator()
        parentCoordinator.addChild(sceneCoordinator)

        guard let window = sceneCoordinator.windowController.window else {
            return XCTFail("Test scene coordinator should have a loaded window.")
        }
        window.orderFrontRegardless()
        defer { window.close() }
        guard window.isVisible else {
            throw XCTSkip("Window server unavailable; cannot order windows in this environment.")
        }

        parentCoordinator.performTransition(.none())
        XCTAssertTrue(parentCoordinator.children.first === sceneCoordinator)

        window.close()
        parentCoordinator.performTransition(.none())
        XCTAssertTrue(parentCoordinator.children.isEmpty)
    }

    func testAppCoordinatorInsertsIntoApplicationResponderChain() {
        let originalNextResponder = NSApplication.shared.nextResponder
        defer { NSApplication.shared.nextResponder = originalNextResponder }

        let appCoordinator = TestAppCoordinator(initialRoute: nil)
        appCoordinator.trigger(.initial)

        XCTAssertTrue(NSApplication.shared.nextResponder === appCoordinator)
    }

    // MARK: Window-close pruning

    /// Closing a window must prune its coordinator immediately. Before this, the
    /// coordinator stayed in `children` until some later transition happened to run
    /// the completion-time pruning — which never comes in an app that is now idle.
    func testSceneCoordinatorIsPrunedWhenItsWindowCloses() throws {
        let parentCoordinator = TestViewCoordinator()
        let sceneCoordinator = TestSceneCoordinator()
        parentCoordinator.addChild(sceneCoordinator)

        guard let window = sceneCoordinator.windowController.window else {
            return XCTFail("Test scene coordinator should have a loaded window.")
        }
        window.orderFrontRegardless()
        defer { window.close() }
        guard window.isVisible else {
            throw XCTSkip("Window server unavailable; cannot order windows in this environment.")
        }

        // Attached while on screen, with no transition running.
        XCTAssertTrue(parentCoordinator.children.first === sceneCoordinator)

        window.close()
        // Pruning is deferred one main-actor turn past the close notification.
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        XCTAssertTrue(parentCoordinator.children.isEmpty)
    }

    /// Closing the window consults the same `isRemovableFromParent` the parent prunes
    /// with, so a scene that overrides it to stay is not detached on close either.
    func testClosingTheRootWindowKeepsASceneThatOverridesRemovability() throws {
        let parentCoordinator = TestViewCoordinator()
        let sceneCoordinator = KeptSceneCoordinator()
        parentCoordinator.addChild(sceneCoordinator)

        guard let window = sceneCoordinator.windowController.window else {
            return XCTFail("Kept scene coordinator should have a loaded window.")
        }
        window.orderFrontRegardless()
        defer { window.close() }
        guard window.isVisible else {
            throw XCTSkip("Window server unavailable; cannot order windows in this environment.")
        }

        window.close()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        XCTAssertTrue(parentCoordinator.children.first === sceneCoordinator)
    }

    /// The observer listens to every window's close notification, so it must match on
    /// identity — an unrelated window closing must not detach this coordinator.
    func testUnrelatedWindowClosingDoesNotPruneSceneCoordinator() throws {
        let parentCoordinator = TestViewCoordinator()
        let sceneCoordinator = TestSceneCoordinator()
        parentCoordinator.addChild(sceneCoordinator)

        guard let window = sceneCoordinator.windowController.window else {
            return XCTFail("Test scene coordinator should have a loaded window.")
        }
        window.orderFrontRegardless()
        defer { window.close() }
        guard window.isVisible else {
            throw XCTSkip("Window server unavailable; cannot order windows in this environment.")
        }

        let unrelatedWindow = NSWindow(contentViewController: TestViewController())
        unrelatedWindow.isReleasedWhenClosed = false
        unrelatedWindow.close()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        XCTAssertTrue(parentCoordinator.children.first === sceneCoordinator)
    }

    // MARK: Embedding containers

    /// A plain view as the container: its owning view controller, found through the
    /// responder chain, becomes the parent. An `NSView` subclass must pick the `NSView`
    /// overload without ambiguity against the deprecated `Container` one.
    func testEmbedInViewUsesTheViewsOwningViewControllerAsParent() {
        let owningViewController = TestViewController()
        let containerView = NSStackView()
        owningViewController.view.addSubview(containerView)
        let embeddedViewController = TestViewController()

        BasicViewTransition.embed(embeddedViewController, in: containerView).perform(on: nil, in: nil, with: .default, completion: nil)

        XCTAssertTrue(embeddedViewController.parent === owningViewController)
        XCTAssertTrue(embeddedViewController.view.superview === containerView)
    }

    /// The responder chain continues past the window into the window controller and
    /// whatever the library inserted behind it. A view controller found there does not
    /// contain the view, so the lookup stops at the window and the transition's own
    /// view controller becomes the parent instead.
    func testEmbedInViewStopsLookingForAnOwnerAtTheWindow() {
        let bareWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        bareWindow.isReleasedWhenClosed = false
        let bareWindowController = NSWindowController(window: bareWindow)

        // Stand in for a coordinator sitting behind the window controller, with an
        // unrelated view controller further back.
        let unrelatedViewController = TestViewController()
        bareWindowController.nextResponder = unrelatedViewController

        let orphanView = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        bareWindow.contentView?.addSubview(orphanView)
        let contextViewController = TestViewController()
        let embeddedViewController = TestViewController()

        BasicViewTransition.embed(embeddedViewController, in: orphanView).perform(on: nil, in: contextViewController, with: .default, completion: nil)

        XCTAssertTrue(embeddedViewController.parent === contextViewController)
        XCTAssertTrue(embeddedViewController.view.superview === orphanView)
    }

    /// Uses the deprecated overload on purpose; the deprecation keeps it from warning.
    @available(*, deprecated)
    func testDeprecatedContainerOverloadStillEmbeds() {
        let containerViewController = TestViewController()
        let container: any Container = containerViewController
        let embeddedViewController = TestViewController()

        BasicViewTransition.embed(embeddedViewController, in: container).perform(on: nil, in: nil, with: .default, completion: nil)

        XCTAssertTrue(embeddedViewController.parent === containerViewController)
        XCTAssertTrue(embeddedViewController.view.superview === containerViewController.view)
    }

    // MARK: Transition options

    func testTransitionOptionsCarryAnimationOverrides() {
        let timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        let options = TransitionOptions(animated: true, duration: 0.4, timingFunction: timingFunction)

        XCTAssertTrue(options.animated)
        XCTAssertEqual(options.duration, 0.4)
        XCTAssertTrue(options.timingFunction === timingFunction)

        // The defaults must stay as they were, so existing call sites are unaffected.
        let defaultOptions = TransitionOptions.default
        XCTAssertTrue(defaultOptions.animated)
        XCTAssertNil(defaultOptions.duration)
        XCTAssertNil(defaultOptions.timingFunction)
    }

    // MARK: Popovers

    /// A popover belongs to the window its anchor lives in. Opening one in a second
    /// window must not dismiss the first — the previous single app-wide popover did.
    func testPopoversInDifferentWindowsCoexist() throws {
        let firstHostViewController = TestViewController()
        let firstWindow = NSWindow(contentViewController: firstHostViewController)
        firstWindow.isReleasedWhenClosed = false
        firstWindow.setFrame(NSRect(x: 0, y: 0, width: 300, height: 300), display: true)
        firstWindow.orderFrontRegardless()
        defer { firstWindow.close() }

        let secondHostViewController = TestViewController()
        let secondWindow = NSWindow(contentViewController: secondHostViewController)
        secondWindow.isReleasedWhenClosed = false
        secondWindow.setFrame(NSRect(x: 400, y: 0, width: 300, height: 300), display: true)
        secondWindow.orderFrontRegardless()
        defer { secondWindow.close() }

        guard firstWindow.isVisible, secondWindow.isVisible else {
            throw XCTSkip("Window server unavailable; cannot order windows in this environment.")
        }

        let firstPopoverContent = TestViewController()
        AppTransition
            .popover(firstPopoverContent, relativeTo: firstHostViewController.view.bounds, of: firstHostViewController.view, preferredEdge: .minY)
            .perform(on: nil, in: nil, with: .default, completion: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        guard firstPopoverContent.view.window != nil else {
            throw XCTSkip("Popover did not attach; this environment cannot display popovers.")
        }

        let secondPopoverContent = TestViewController()
        AppTransition
            .popover(secondPopoverContent, relativeTo: secondHostViewController.view.bounds, of: secondHostViewController.view, preferredEdge: .minY)
            .perform(on: nil, in: nil, with: .default, completion: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        XCTAssertNotNil(secondPopoverContent.view.window)

        // Closing animates, so a dismissal would not detach the view immediately.
        // Poll long enough that a would-be dismissal has certainly landed; only then is
        // "still attached" evidence that the first popover was left alone.
        let observationDeadline = Date().addingTimeInterval(1.5)
        while firstPopoverContent.view.window != nil, Date() < observationDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertNotNil(firstPopoverContent.view.window, "A popover in another window must survive.")

        AppTransition.closePopover().perform(on: nil, in: nil, with: .default, completion: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }

    // MARK: Alerts and panels

    /// Sheet timing invariant: presentation is synchronous, so the transition completes
    /// right away, and the button response arrives separately via `onEnd` on dismissal.
    func testAlertSheetCompletesImmediatelyAndReportsResponseOnDismissal() throws {
        let parentWindow = NSWindow(contentViewController: TestViewController())
        parentWindow.isReleasedWhenClosed = false
        let parentWindowController = NSWindowController(window: parentWindow)
        parentWindow.orderFrontRegardless()
        defer { parentWindow.close() }
        guard parentWindow.isVisible else {
            throw XCTSkip("Window server unavailable; cannot order windows in this environment.")
        }

        let alert = NSAlert()
        alert.messageText = "Discard changes?"

        var completed = false
        var reportedResponse: NSApplication.ModalResponse?
        BasicSceneTransition
            .beginSheet(alert, onEnd: { reportedResponse = $0 })
            .perform(on: parentWindowController, in: nil, with: .default) { completed = true }

        XCTAssertTrue(completed)
        XCTAssertNil(reportedResponse, "The response must not be known until the alert is dismissed.")

        guard let attachedSheet = parentWindow.attachedSheet else {
            throw XCTSkip("Alert sheet did not attach in this environment.")
        }
        parentWindow.endSheet(attachedSheet, returnCode: .alertSecondButtonReturn)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        XCTAssertEqual(reportedResponse, .alertSecondButtonReturn)
    }

    /// Completion discipline: without a window to attach to there is nothing to show,
    /// but the completion must still fire exactly once or a `.multiple` chain stalls.
    func testAlertAndPanelSheetsStillCompleteWithoutAWindowContext() {
        var alertCompletionCount = 0
        BasicSceneTransition
            .beginSheet(NSAlert())
            .perform(on: nil, in: nil, with: .default) { alertCompletionCount += 1 }
        XCTAssertEqual(alertCompletionCount, 1)

        var panelCompletionCount = 0
        BasicSceneTransition
            .beginSheet(NSSavePanel())
            .perform(on: nil, in: nil, with: .default) { panelCompletionCount += 1 }
        XCTAssertEqual(panelCompletionCount, 1)
    }

    // MARK: Presentation modes

    func testAnimatorModePresentsFromTheMostRecentlyPresentedViewController() {
        let rootViewController = TestViewController()
        let earlierPresented = TestViewController()
        let newlyPresented = TestViewController()
        let animator = TestPresentationAnimator()
        rootViewController.present(earlierPresented, animator: animator)

        BasicViewTransition.present(newlyPresented, mode: .animator(animator)).perform(on: nil, in: rootViewController, with: .default, completion: nil)

        XCTAssertTrue(newlyPresented.presentingViewController === earlierPresented)
    }

    func testPresentOnRootPresentsFromTheRootEvenWhenItAlreadyPresents() {
        let rootViewController = TestViewController()
        let earlierPresented = TestViewController()
        let newlyPresented = TestViewController()
        let animator = TestPresentationAnimator()
        rootViewController.present(earlierPresented, animator: animator)

        BasicViewTransition.presentOnRoot(newlyPresented, mode: .animator(animator)).perform(on: nil, in: rootViewController, with: .default, completion: nil)

        XCTAssertTrue(newlyPresented.presentingViewController === rootViewController)
    }

    /// Uses the deprecated spellings on purpose; the deprecation keeps them from warning.
    @available(*, deprecated)
    func testDeprecatedPresentationSpellingsStillPresent() {
        let rootViewController = TestViewController()
        let presentedThroughTransition = TestViewController()
        let presentedDirectly = TestViewController()
        let animator = TestPresentationAnimator()

        let legacyMode: NSViewController.PresentationMode = .animator(animator: animator)
        BasicViewTransition.present(presentedThroughTransition, mode: legacyMode).perform(on: nil, in: rootViewController, with: .default, completion: nil)
        var completed = false
        rootViewController.present(onRoot: true, presentedDirectly, mode: .animator(animator: animator)) { completed = true }

        XCTAssertTrue(presentedThroughTransition.presentingViewController === rootViewController)
        XCTAssertTrue(presentedDirectly.presentingViewController === rootViewController)
        XCTAssertTrue(completed)
    }

    // MARK: AppKit semantics corrections

    /// AppKit allows several simultaneous presentations, so `presentedViewControllers`
    /// is an array in presentation order. Dismissing must target the last (topmost)
    /// entry — taking the first would close the oldest presentation instead.
    func testDismissTargetsTheMostRecentlyPresentedViewController() {
        let rootViewController = TestViewController()
        let earlierPresented = TestViewController()
        let latestPresented = TestViewController()
        let animator = TestPresentationAnimator()

        rootViewController.present(earlierPresented, animator: animator)
        rootViewController.present(latestPresented, animator: animator)
        XCTAssertEqual(rootViewController.presentedViewControllers?.count, 2)

        var completed = false
        BasicViewTransition.dismiss().perform(on: nil, in: rootViewController, with: .default) { completed = true }

        XCTAssertTrue(completed)
        let remainingPresented = rootViewController.presentedViewControllers ?? []
        XCTAssertFalse(remainingPresented.contains(latestPresented))
        XCTAssertTrue(remainingPresented.contains(earlierPresented))
    }

    /// AppKit detaches the outgoing root itself, but leaves whatever that root had
    /// presented attached to it.
    func testSetRootDismissesWhatTheOutgoingRootPresented() {
        let outgoingRoot = TestViewController()
        let window = NSWindow(contentViewController: outgoingRoot)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let presentedByOutgoingRoot = TestViewController()
        outgoingRoot.present(presentedByOutgoingRoot, animator: TestPresentationAnimator())
        XCTAssertEqual(outgoingRoot.presentedViewControllers?.count, 1)

        let incomingRoot = TestViewController()
        incomingRoot.setRoot(for: window)

        XCTAssertTrue(window.contentViewController === incomingRoot)
        XCTAssertEqual(outgoingRoot.presentedViewControllers?.count ?? 0, 0)
        XCTAssertNil(presentedByOutgoingRoot.presentingViewController)
    }

    /// `NSViewController.transition(from:to:)` raises if either controller is not
    /// already a child of the receiver, so the factory must establish parentage first.
    func testTransitionToSwapsTheEmbeddedChild() {
        let containerViewController = TestViewController()
        let outgoingChild = TestViewController()
        let incomingChild = TestViewController()

        BasicViewTransition
            .embed(outgoingChild, in: containerViewController)
            .perform(on: nil, in: containerViewController, with: .default, completion: nil)
        XCTAssertTrue(containerViewController.children.contains(outgoingChild))

        var completed = false
        BasicViewTransition
            .transition(to: incomingChild, in: containerViewController)
            .perform(on: nil, in: containerViewController, with: TransitionOptions(animated: false)) {
                completed = true
            }

        XCTAssertTrue(completed)
        XCTAssertTrue(containerViewController.children.contains(incomingChild))
        XCTAssertFalse(containerViewController.children.contains(outgoingChild))
        XCTAssertTrue(incomingChild.view.superview === containerViewController.view)
    }

    /// With nothing embedded there is no `from` controller, so the transition
    /// degenerates into an embed rather than raising.
    func testTransitionToFallsBackToEmbedOnAnEmptyContainer() {
        let containerViewController = TestViewController()
        let incomingChild = TestViewController()

        var completed = false
        BasicViewTransition
            .transition(to: incomingChild, in: containerViewController)
            .perform(on: nil, in: containerViewController, with: .default) { completed = true }

        XCTAssertTrue(completed)
        XCTAssertTrue(containerViewController.children.contains(incomingChild))
        XCTAssertTrue(incomingChild.view.superview === containerViewController.view)
    }

    func testRemoveAllChildrenOfTypeDetachesSubtreeAndParent() {
        let parentCoordinator = TestViewCoordinator()
        let childCoordinator = TestViewCoordinator()
        let grandchildCoordinator = TestViewCoordinator()
        parentCoordinator.addChild(childCoordinator)
        childCoordinator.addChild(grandchildCoordinator)

        XCTAssertTrue(childCoordinator.parent === parentCoordinator)
        XCTAssertEqual(childCoordinator.children.count, 1)

        parentCoordinator.removeAllChildren(of: TestViewCoordinator.self)

        XCTAssertTrue(parentCoordinator.children.isEmpty)
        XCTAssertTrue(childCoordinator.children.isEmpty)
        XCTAssertNil(childCoordinator.parent)
    }

    func testRemoveFromParentClearsTheParentReference() {
        let parentCoordinator = TestViewCoordinator()
        let childCoordinator = TestViewCoordinator()
        parentCoordinator.addChild(childCoordinator)
        XCTAssertTrue(childCoordinator.parent === parentCoordinator)

        childCoordinator.removeFromParent()

        XCTAssertTrue(parentCoordinator.children.isEmpty)
        XCTAssertNil(childCoordinator.parent)
    }

    // MARK: Presentation callbacks

    // `presented(from:)` lives on `PresentationObserving`, not on `Presentable`:
    // a requirement on `Presentable` would bind statically where the conformance is
    // declared — on NSViewController itself, in a library extension — and every
    // subclass would silently share that binding. Transitions instead look the
    // observer up with a dynamic cast, which finds a conformance a subclass declares
    // itself, and reaches a coordinator subclass `override` through the vtable.
    //
    // These tests deliver the callback the way transitions do, through
    // `any Presentable`, and assert the subclass actually ran — including the
    // generic shapes, which the earlier `@objc`-protocol approach silently missed.

    func testViewControllerSubclassReceivesPresentationCallback() {
        let viewController = PresentationRecordingViewController()
        let contextViewController = TestViewController()

        let presentable: any Presentable = viewController
        presentable.notifyPresented(from: contextViewController)

        XCTAssertEqual(viewController.presentationCallbackCount, 1)
        XCTAssertTrue((viewController.lastPresentationContext as? NSViewController) === contextViewController)
    }

    func testWindowControllerSubclassReceivesPresentationCallback() {
        let windowController = PresentationRecordingWindowController()
        let contextViewController = TestViewController()

        let presentable: any Presentable = windowController
        presentable.notifyPresented(from: contextViewController)

        XCTAssertEqual(windowController.presentationCallbackCount, 1)
        XCTAssertTrue((windowController.lastPresentationContext as? NSViewController) === contextViewController)
    }

    func testGenericViewControllerReceivesPresentationCallback() {
        let viewController = PresentationRecordingGenericViewController<Int>()
        let contextViewController = TestViewController()

        let presentable: any Presentable = viewController
        presentable.notifyPresented(from: contextViewController)

        XCTAssertEqual(viewController.presentationCallbackCount, 1)
        XCTAssertTrue((viewController.lastPresentationContext as? NSViewController) === contextViewController)
    }

    func testSubclassOfGenericBaseViewControllerReceivesPresentationCallback() {
        let viewController = PresentationRecordingGenericBaseSubclassViewController()
        let contextViewController = TestViewController()

        let presentable: any Presentable = viewController
        presentable.notifyPresented(from: contextViewController)

        XCTAssertEqual(viewController.presentationCallbackCount, 1)
        XCTAssertTrue((viewController.lastPresentationContext as? NSViewController) === contextViewController)
    }

    func testViewCoordinatorSubclassReceivesPresentationCallback() {
        let coordinator = PresentationRecordingViewCoordinator()
        let contextViewController = TestViewController()

        let presentable: any Presentable = coordinator
        presentable.notifyPresented(from: contextViewController)

        XCTAssertEqual(coordinator.presentationCallbackCount, 1)
        XCTAssertTrue((coordinator.lastPresentationContext as? NSViewController) === contextViewController)
    }

    func testSceneCoordinatorSubclassReceivesPresentationCallback() {
        let coordinator = PresentationRecordingSceneCoordinator()
        let contextViewController = TestViewController()

        let presentable: any Presentable = coordinator
        presentable.notifyPresented(from: contextViewController)

        XCTAssertEqual(coordinator.presentationCallbackCount, 1)
        XCTAssertTrue((coordinator.lastPresentationContext as? NSViewController) === contextViewController)
    }

    func testOverrideInSubclassOfObservingGenericBaseReceivesPresentationCallback() {
        let viewController = PresentationRecordingOverridingViewController()
        let contextViewController = TestViewController()

        let presentable: any Presentable = viewController
        presentable.notifyPresented(from: contextViewController)

        XCTAssertEqual(viewController.presentationCallbackCount, 1)
        XCTAssertTrue((viewController.lastPresentationContext as? NSViewController) === contextViewController)
    }

    /// Opting in is the conformance, not the method name: an implementation without
    /// `PresentationObserving` is not called. Pinned so that the documented contract
    /// and the behavior cannot drift apart.
    func testImplementationWithoutConformanceIsNotCalled() {
        let viewController = UndeclaredObserverViewController()

        let presentable: any Presentable = viewController
        presentable.notifyPresented(from: TestViewController())

        XCTAssertEqual(viewController.presentationCallbackCount, 0)
    }

    /// A presentable that observes nothing is skipped without effect.
    func testPresentableWithoutImplementationIsSkipped() {
        let silentViewController: any Presentable = SilentViewController()
        silentViewController.notifyPresented(from: TestViewController())

        // NSWindow keeps a marker-only conformance and must survive the same call.
        let window = NSWindow(contentViewController: TestViewController())
        window.isReleasedWhenClosed = false
        let windowPresentable: any Presentable = window
        windowPresentable.notifyPresented(from: nil)
    }

    /// End-to-end: a real transition must reach the subclass hook exactly once.
    func testTransitionDeliversPresentationCallbackToViewControllerSubclass() {
        let containerViewController = TestViewController()
        let embeddedViewController = PresentationRecordingViewController()

        BasicViewTransition
            .embed(embeddedViewController, in: containerViewController)
            .perform(on: nil, in: containerViewController, with: .default, completion: nil)

        XCTAssertEqual(embeddedViewController.presentationCallbackCount, 1)
        XCTAssertTrue((embeddedViewController.lastPresentationContext as? NSViewController) === containerViewController)
    }

    // MARK: AppKit enhancements

    func testEmbedReplacesAndRemoveEmbeddedCleansUp() {
        let containerViewController = TestViewController()
        let firstEmbedded = TestViewController()
        let secondEmbedded = TestViewController()

        var firstCompleted = false
        BasicViewTransition.embed(firstEmbedded, in: containerViewController).perform(on: nil, in: containerViewController, with: .default) {
            firstCompleted = true
        }
        XCTAssertTrue(firstCompleted)
        XCTAssertTrue(containerViewController.children.contains(firstEmbedded))
        XCTAssertTrue(firstEmbedded.view.superview === containerViewController.view)

        BasicViewTransition.embed(secondEmbedded, in: containerViewController).perform(on: nil, in: containerViewController, with: .default, completion: nil)
        XCTAssertFalse(containerViewController.children.contains(firstEmbedded))
        XCTAssertNil(firstEmbedded.view.superview)
        XCTAssertTrue(containerViewController.children.contains(secondEmbedded))

        BasicViewTransition.removeEmbedded(secondEmbedded).perform(on: nil, in: containerViewController, with: .default, completion: nil)
        XCTAssertTrue(containerViewController.children.isEmpty)
        XCTAssertNil(secondEmbedded.view.superview)
    }

    func testCollapseWithAnimatedFalseIsSynchronous() {
        let splitViewController = NSSplitViewController()
        splitViewController.splitViewItems = [
            NSSplitViewItem(viewController: TestViewController()),
            NSSplitViewItem(viewController: TestViewController()),
        ]
        _ = splitViewController.view

        var completed = false
        ViewTransition<NSSplitViewController>.collapseItem(at: 0).perform(on: nil, in: splitViewController, with: TransitionOptions(animated: false)) {
            completed = true
        }

        XCTAssertTrue(completed)
        XCTAssertTrue(splitViewController.splitViewItems[0].isCollapsed)

        ViewTransition<NSSplitViewController>.expandItem(at: 0).perform(on: nil, in: splitViewController, with: TransitionOptions(animated: false), completion: nil)
        XCTAssertFalse(splitViewController.splitViewItems[0].isCollapsed)
    }

    func testCoordinatorValidatesUserInterfaceItems() {
        let coordinator = ValidationTestCoordinator(initialRoute: nil)

        XCTAssertTrue(coordinator.responds(to: #selector(NSUserInterfaceValidations.validateUserInterfaceItem(_:))))

        let knownActionItem = NSMenuItem(title: "Test", action: #selector(ValidationTestCoordinator.coordinatorTestAction(_:)), keyEquivalent: "")
        XCTAssertTrue(coordinator.validateUserInterfaceItem(knownActionItem))

        let unknownActionItem = NSMenuItem(title: "Test", action: #selector(NSText.cut(_:)), keyEquivalent: "")
        XCTAssertFalse(coordinator.validateUserInterfaceItem(unknownActionItem))
    }

    // MARK: Tab and split items

    func testSelectItemSelectsTheTabAtIndex() {
        let tabViewController = NSTabViewController()
        tabViewController.addTabViewItem(NSTabViewItem(viewController: TestViewController()))
        tabViewController.addTabViewItem(NSTabViewItem(viewController: TestViewController()))

        ViewTransition<NSTabViewController>.selectItem(at: 1).perform(on: nil, in: tabViewController, with: .default, completion: nil)

        XCTAssertEqual(tabViewController.selectedTabViewItemIndex, 1)
    }

    func testRemoveItemRemovesTheTabAtIndex() {
        let tabViewController = NSTabViewController()
        let keptViewController = TestViewController()
        let removedViewController = TestViewController()
        tabViewController.addTabViewItem(NSTabViewItem(viewController: keptViewController))
        tabViewController.addTabViewItem(NSTabViewItem(viewController: removedViewController))

        ViewTransition<NSTabViewController>.removeItem(at: 1).perform(on: nil, in: tabViewController, with: .default, completion: nil)

        XCTAssertEqual(tabViewController.tabViewItems.map(\.viewController), [keptViewController])
    }

    /// Uses the deprecated names on purpose; the deprecation keeps them from warning.
    @available(*, deprecated)
    func testDeprecatedItemNamesStillWork() {
        let tabViewController = NSTabViewController()
        tabViewController.addTabViewItem(NSTabViewItem(viewController: TestViewController()))
        tabViewController.addTabViewItem(NSTabViewItem(viewController: TestViewController()))
        ViewTransition<NSTabViewController>.select(index: 1).perform(on: nil, in: tabViewController, with: .default, completion: nil)
        XCTAssertEqual(tabViewController.selectedTabViewItemIndex, 1)
        ViewTransition<NSTabViewController>.remove(at: 0).perform(on: nil, in: tabViewController, with: .default, completion: nil)
        XCTAssertEqual(tabViewController.tabViewItems.count, 1)

        let splitViewController = NSSplitViewController()
        splitViewController.addSplitViewItem(NSSplitViewItem(viewController: TestViewController()))
        ViewTransition<NSSplitViewController>.collapse(itemAt: 0).perform(on: nil, in: splitViewController, with: TransitionOptions(animated: false), completion: nil)
        XCTAssertTrue(splitViewController.splitViewItems[0].isCollapsed)
        ViewTransition<NSSplitViewController>.expand(itemAt: 0).perform(on: nil, in: splitViewController, with: TransitionOptions(animated: false), completion: nil)
        XCTAssertFalse(splitViewController.splitViewItems[0].isCollapsed)

        let routedCoordinator = HookRecordingViewCoordinator()
        AppTransition.route(on: routedCoordinator, to: .next).perform(on: nil, in: nil, with: .default, completion: nil)
        XCTAssertEqual(routedCoordinator.hookRoutes, [.next])
    }

    // MARK: Global (context-free) transitions

    func testBeginModalAndEndModalUnwindSessionsInLIFOOrder() throws {
        defer {
            // Always unwind, even on assertion failure, so later tests are unaffected.
            AppTransition.endModal().perform(on: nil, in: nil, with: .default, completion: nil)
            AppTransition.endModal().perform(on: nil, in: nil, with: .default, completion: nil)
        }

        var firstCompleted = false
        AppTransition.beginModal(TestViewController()).perform(on: nil, in: nil, with: .default) {
            firstCompleted = true
        }
        XCTAssertTrue(firstCompleted)
        guard let firstModalWindow = NSApplication.shared.modalWindow else {
            throw XCTSkip("Window server unavailable; cannot run modal sessions in this environment.")
        }

        AppTransition.beginModal(TestViewController()).perform(on: nil, in: nil, with: .default, completion: nil)
        let secondModalWindow = NSApplication.shared.modalWindow
        XCTAssertNotNil(secondModalWindow)
        XCTAssertFalse(secondModalWindow === firstModalWindow)

        AppTransition.endModal().perform(on: nil, in: nil, with: .default, completion: nil)
        XCTAssertTrue(NSApplication.shared.modalWindow === firstModalWindow)

        AppTransition.endModal().perform(on: nil, in: nil, with: .default, completion: nil)
        XCTAssertNil(NSApplication.shared.modalWindow)
    }

    /// Schedules `block` to run inside a blocking modal loop: `runModal(for:)` spins
    /// in the modal-panel run loop mode, where default-mode timers never fire.
    private func scheduleDuringModalLoop(after delay: TimeInterval, _ block: @escaping @MainActor () -> Void) {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in
            MainActor.assumeIsolated { block() }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
    }

    /// Prevents a hung test run if the modal loop never services the stop timer:
    /// the safety abort ends the loop with `.abort` so assertions fail instead.
    private func scheduleModalSafetyAbort() -> Timer {
        let timer = Timer(timeInterval: 3, repeats: false) { _ in
            MainActor.assumeIsolated { NSApplication.shared.abortModal() }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        return timer
    }

    func testRunModalBlocksUntilStoppedAndDeliversResponse() {
        let safetyAbortTimer = scheduleModalSafetyAbort()
        defer { safetyAbortTimer.invalidate() }

        var windowWasModalDuringLoop = false
        scheduleDuringModalLoop(after: 0.05) {
            windowWasModalDuringLoop = NSApplication.shared.modalWindow != nil
            AppTransition.stopModal(withCode: .OK).perform(on: nil, in: nil, with: .default, completion: nil)
        }

        var modalResponse: NSApplication.ModalResponse?
        var completed = false
        AppTransition.runModal(TestViewController(), onEnd: { modalResponse = $0 }).perform(on: nil, in: nil, with: .default) {
            completed = true
        }

        XCTAssertTrue(completed)
        XCTAssertTrue(windowWasModalDuringLoop)
        XCTAssertEqual(modalResponse, .OK)
        XCTAssertNil(NSApplication.shared.modalWindow)
    }

    func testRunModalStopsWhenWindowClosedDirectly() {
        let safetyAbortTimer = scheduleModalSafetyAbort()
        defer { safetyAbortTimer.invalidate() }

        scheduleDuringModalLoop(after: 0.05) {
            NSApplication.shared.modalWindow?.close()
        }

        var modalResponse: NSApplication.ModalResponse?
        AppTransition.runModal(TestViewController(), onEnd: { modalResponse = $0 }).perform(on: nil, in: nil, with: .default, completion: nil)

        XCTAssertEqual(modalResponse, .cancel)
        XCTAssertNil(NSApplication.shared.modalWindow)
    }

    /// Closes only the popover anchored in the context window. Closing animates, so the
    /// check waits for the closed popover's window to leave the screen.
    func testClosePopoverInContextWindowLeavesOtherWindowsPopoverOpen() throws {
        let firstHostViewController = TestViewController()
        let firstWindow = NSWindow(contentViewController: firstHostViewController)
        firstWindow.isReleasedWhenClosed = false
        firstWindow.setFrame(NSRect(x: 0, y: 0, width: 300, height: 300), display: true)
        firstWindow.orderFrontRegardless()
        defer { firstWindow.close() }
        let firstWindowController = NSWindowController(window: firstWindow)

        let secondHostViewController = TestViewController()
        let secondWindow = NSWindow(contentViewController: secondHostViewController)
        secondWindow.isReleasedWhenClosed = false
        secondWindow.setFrame(NSRect(x: 400, y: 0, width: 300, height: 300), display: true)
        secondWindow.orderFrontRegardless()
        defer { secondWindow.close() }

        guard firstWindow.isVisible, secondWindow.isVisible else {
            throw XCTSkip("Window server unavailable; cannot order windows in this environment.")
        }

        let firstPopoverContent = TestViewController()
        AppTransition
            .popover(firstPopoverContent, relativeTo: firstHostViewController.view.bounds, of: firstHostViewController.view, preferredEdge: .minY)
            .perform(on: nil, in: nil, with: .default, completion: nil)
        let secondPopoverContent = TestViewController()
        AppTransition
            .popover(secondPopoverContent, relativeTo: secondHostViewController.view.bounds, of: secondHostViewController.view, preferredEdge: .minY)
            .perform(on: nil, in: nil, with: .default, completion: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        guard firstPopoverContent.view.window?.isVisible == true, secondPopoverContent.view.window?.isVisible == true else {
            throw XCTSkip("Popovers did not attach; this environment cannot display popovers.")
        }
        defer { AppTransition.closePopover().perform(on: nil, in: nil, with: .default, completion: nil) }

        BasicSceneTransition.closePopoverInContextWindow().perform(on: firstWindowController, in: nil, with: .default, completion: nil)
        let closeDeadline = Date().addingTimeInterval(2.0)
        while firstPopoverContent.view.window?.isVisible == true, Date() < closeDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        XCTAssertNotEqual(firstPopoverContent.view.window?.isVisible, true, "The context window's popover must close.")
        XCTAssertEqual(secondPopoverContent.view.window?.isVisible, true, "A popover in another window must stay open.")
    }

    func testGlobalPopoverShowsAndCloses() throws {
        let hostViewController = TestViewController()
        hostViewController.view.frame = NSRect(x: 0, y: 0, width: 200, height: 200)
        let hostWindow = NSWindow(contentViewController: hostViewController)
        hostWindow.isReleasedWhenClosed = false
        NSApplication.shared.activate(ignoringOtherApps: true)
        hostWindow.makeKeyAndOrderFront(nil)
        defer { hostWindow.close() }
        guard hostWindow.isVisible else {
            throw XCTSkip("Window server unavailable; cannot order windows in this environment.")
        }

        let popoverContentViewController = TestViewController()
        var completed = false
        AppTransition.popover(popoverContentViewController, relativeTo: hostViewController.view.bounds, of: hostViewController.view, preferredEdge: .minY).perform(on: nil, in: nil, with: .default) {
            completed = true
        }
        XCTAssertTrue(completed)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        guard popoverContentViewController.view.window != nil else {
            throw XCTSkip("Popover did not attach; this environment cannot display popovers.")
        }

        AppTransition.closePopover().perform(on: nil, in: nil, with: .default, completion: nil)
        // Closing animates; poll until the content view detaches from the popover window.
        let closeDeadline = Date().addingTimeInterval(2.0)
        while popoverContentViewController.view.window != nil, Date() < closeDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertNil(popoverContentViewController.view.window)
    }
}
