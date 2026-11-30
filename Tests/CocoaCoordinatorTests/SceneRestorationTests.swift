#if StateRestoration

import XCTest
import AppKit
import ObjectiveC
@testable import CocoaCoordinator

// MARK: - Test doubles

enum RestorableTestRoute: Routable, Codable, Equatable {
    case list
    case detail(itemNumber: Int)
}

/// A window controller that records the AppKit restoration calls it receives, so
/// the tests can tell that the encoding hook still reaches the class's own override.
final class RecordingRestorationWindowController: NSWindowController {
    private(set) var ownEncodingCallCount = 0
    private(set) var invalidationCount = 0

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        self.init(window: window)
    }

    override func encodeRestorableState(with coder: NSCoder) {
        super.encodeRestorableState(with: coder)
        ownEncodingCallCount += 1
    }

    // AppKit says not to override this; the test double does so only to observe it.
    override func invalidateRestorableState() {
        super.invalidateRestorableState()
        invalidationCount += 1
    }
}

@MainActor
final class RestorableTestSceneCoordinator: SceneCoordinator<RestorableTestRoute, BasicSceneTransition> {
    var routeToRestore: RestorableTestRoute?

    let recordingWindowController: RecordingRestorationWindowController

    init(windowController: RecordingRestorationWindowController = RecordingRestorationWindowController(), initialRoute: RestorableTestRoute? = nil) {
        self.recordingWindowController = windowController
        super.init(windowController: windowController, initialRoute: initialRoute)
    }

    override func prepareTransition(for route: RestorableTestRoute) -> BasicSceneTransition {
        .none()
    }

    override var restorationRoute: RestorableTestRoute? {
        routeToRestore
    }
}

// MARK: - Helpers

/// Runs AppKit's encoding entry point on the window controller the way AppKit does
/// before quitting, and hands back a decoder over what was written.
@MainActor
func encodeRestorableState(of windowController: NSWindowController) throws -> NSKeyedUnarchiver {
    let archiver = NSKeyedArchiver(requiringSecureCoding: true)
    windowController.encodeRestorableState(with: archiver)
    archiver.finishEncoding()
    return try NSKeyedUnarchiver(forReadingFrom: archiver.encodedData)
}

// MARK: - Encoding

@MainActor
final class SceneRestorationEncodingTests: XCTestCase {
    func testSettingRestorationIdentifierConfiguresWindowForRestoration() throws {
        let scene = RestorableTestSceneCoordinator()

        scene.restorationIdentifier = NSUserInterfaceItemIdentifier("TestScene")

        let window = try XCTUnwrap(scene.recordingWindowController.window)
        XCTAssertEqual(window.identifier, NSUserInterfaceItemIdentifier("TestScene"))
        XCTAssertTrue(window.isRestorable)
        let restorationClass = try XCTUnwrap(window.restorationClass)
        XCTAssertEqual(NSStringFromClass(restorationClass), "CocoaCoordinatorSceneRestorationHandler")
    }

    func testEncodingStoresRestorationRouteInCoder() throws {
        let scene = RestorableTestSceneCoordinator()
        scene.restorationIdentifier = NSUserInterfaceItemIdentifier("TestScene")
        scene.routeToRestore = .detail(itemNumber: 7)

        let decoder = try encodeRestorableState(of: scene.recordingWindowController)

        XCTAssertEqual(SceneRestorationCoding.decodeRoute(RestorableTestRoute.self, from: decoder), .detail(itemNumber: 7))
    }

    func testEncodingStillCallsWindowControllerOwnOverride() throws {
        let scene = RestorableTestSceneCoordinator()
        scene.restorationIdentifier = NSUserInterfaceItemIdentifier("TestScene")
        scene.routeToRestore = .list

        let decoder = try encodeRestorableState(of: scene.recordingWindowController)

        XCTAssertEqual(scene.recordingWindowController.ownEncodingCallCount, 1)
        XCTAssertEqual(SceneRestorationCoding.decodeRoute(RestorableTestRoute.self, from: decoder), .list)
    }

    func testNilRestorationRouteEncodesNothing() throws {
        let scene = RestorableTestSceneCoordinator()
        scene.restorationIdentifier = NSUserInterfaceItemIdentifier("TestScene")
        scene.routeToRestore = nil

        let decoder = try encodeRestorableState(of: scene.recordingWindowController)

        XCTAssertFalse(decoder.containsValue(forKey: SceneRestorationCoding.routeKey))
    }

    func testScenesWithoutRestorationIdentifierLeaveWindowControllerAlone() {
        let scene = RestorableTestSceneCoordinator()

        XCTAssertTrue(object_getClass(scene.recordingWindowController) === RecordingRestorationWindowController.self)
    }

    func testHookIsSkippedForKVOObservedWindowController() {
        let windowController = RecordingRestorationWindowController()
        let observation = windowController.observe(\.windowFrameAutosaveName) { _, _ in }
        defer { observation.invalidate() }
        let observedClass: AnyClass? = object_getClass(windowController)
        let scene = RestorableTestSceneCoordinator(windowController: windowController)

        scene.restorationIdentifier = NSUserInterfaceItemIdentifier("TestScene")

        let currentClass: AnyClass? = object_getClass(windowController)
        XCTAssertTrue(
            currentClass === observedClass,
            "The KVO layer must be left as it was: observed \(observedClass.map(NSStringFromClass) ?? "nil"), now \(currentClass.map(NSStringFromClass) ?? "nil")"
        )
    }

    func testClearingRestorationIdentifierUninstallsHook() throws {
        let scene = RestorableTestSceneCoordinator()
        scene.restorationIdentifier = NSUserInterfaceItemIdentifier("TestScene")
        XCTAssertFalse(object_getClass(scene.recordingWindowController) === RecordingRestorationWindowController.self)

        scene.restorationIdentifier = nil

        XCTAssertTrue(object_getClass(scene.recordingWindowController) === RecordingRestorationWindowController.self)
        let window = try XCTUnwrap(scene.recordingWindowController.window)
        XCTAssertNil(window.restorationClass)
        XCTAssertFalse(window.isRestorable)
    }

    func testReleasingSceneUninstallsHook() {
        let windowController = RecordingRestorationWindowController()
        autoreleasepool {
            let scene = RestorableTestSceneCoordinator(windowController: windowController)
            scene.restorationIdentifier = NSUserInterfaceItemIdentifier("TestScene")
        }

        XCTAssertTrue(object_getClass(windowController) === RecordingRestorationWindowController.self)
    }

    func testTransitionCompletionInvalidatesRestorableState() {
        let scene = RestorableTestSceneCoordinator()
        scene.restorationIdentifier = NSUserInterfaceItemIdentifier("TestScene")
        let invalidationCountBeforeTransition = scene.recordingWindowController.invalidationCount

        scene.trigger(.list)

        XCTAssertEqual(scene.recordingWindowController.invalidationCount, invalidationCountBeforeTransition + 1)
    }

    func testTransitionWithoutRestorationIdentifierDoesNotInvalidate() {
        let scene = RestorableTestSceneCoordinator()

        scene.trigger(.list)

        XCTAssertEqual(scene.recordingWindowController.invalidationCount, 0)
    }
}

// MARK: - Restoration

@MainActor
final class RestorationTestAppCoordinator: AppCoordinator<TestRoute> {
    override func prepareTransition(for route: TestRoute) -> AppTransition {
        .none()
    }
}

/// What AppKit's restoration entry point handed back.
@MainActor
final class RestorationOutcome {
    private(set) var completionCallCount = 0
    private(set) var restoredWindow: NSWindow?

    func record(_ window: NSWindow?, _ error: (any Error)?) {
        completionCallCount += 1
        restoredWindow = window
    }
}

@MainActor
final class SceneRestorationHandlerTests: XCTestCase {
    private let sceneIdentifier = NSUserInterfaceItemIdentifier("TestScene")

    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated { SceneRestorationRegistry.shared.removeAllRegistrations() }
    }

    override func tearDown() {
        MainActor.assumeIsolated { SceneRestorationRegistry.shared.removeAllRegistrations() }
        super.tearDown()
    }

    /// The archive a previous launch would have left for a scene showing `route`.
    private func archivedState(savingRoute route: RestorableTestRoute?) throws -> NSKeyedUnarchiver {
        let previousScene = RestorableTestSceneCoordinator()
        previousScene.restorationIdentifier = sceneIdentifier
        previousScene.routeToRestore = route
        return try encodeRestorableState(of: previousScene.recordingWindowController)
    }

    private func restoreWindow(identifier: NSUserInterfaceItemIdentifier, state: NSCoder) -> RestorationOutcome {
        let outcome = RestorationOutcome()
        SceneRestorationHandler.restoreWindow(withIdentifier: identifier, state: state) { window, error in
            MainActor.assumeIsolated { outcome.record(window, error) }
        }
        return outcome
    }

    func testRestoreRebuildsSceneWithDecodedRoute() throws {
        let appCoordinator = RestorationTestAppCoordinator(initialRoute: nil)
        var receivedRoutes: [RestorableTestRoute?] = []
        var restoredScene: RestorableTestSceneCoordinator?
        appCoordinator.registerSceneRestoration(sceneIdentifier, routeType: RestorableTestRoute.self) { restoredRoute in
            receivedRoutes.append(restoredRoute)
            let scene = RestorableTestSceneCoordinator(initialRoute: restoredRoute)
            restoredScene = scene
            return scene
        }

        let outcome = restoreWindow(identifier: sceneIdentifier, state: try archivedState(savingRoute: .detail(itemNumber: 3)))

        XCTAssertEqual(receivedRoutes, [.detail(itemNumber: 3)])
        XCTAssertEqual(outcome.completionCallCount, 1)
        let scene = try XCTUnwrap(restoredScene)
        XCTAssertTrue(outcome.restoredWindow === scene.recordingWindowController.window)
    }

    func testRestoreAddsSceneAsAppCoordinatorChild() throws {
        let appCoordinator = RestorationTestAppCoordinator(initialRoute: nil)
        var restoredScene: RestorableTestSceneCoordinator?
        appCoordinator.registerSceneRestoration(sceneIdentifier, routeType: RestorableTestRoute.self) { restoredRoute in
            let scene = RestorableTestSceneCoordinator(initialRoute: restoredRoute)
            restoredScene = scene
            return scene
        }

        _ = restoreWindow(identifier: sceneIdentifier, state: try archivedState(savingRoute: .list))

        let scene = try XCTUnwrap(restoredScene)
        XCTAssertTrue(appCoordinator.children.contains { $0 === scene })
        XCTAssertTrue(scene.parent === appCoordinator)
    }

    func testRestoredSceneTakesRegisteredIdentifier() throws {
        let appCoordinator = RestorationTestAppCoordinator(initialRoute: nil)
        var restoredScene: RestorableTestSceneCoordinator?
        appCoordinator.registerSceneRestoration(sceneIdentifier, routeType: RestorableTestRoute.self) { restoredRoute in
            let scene = RestorableTestSceneCoordinator(initialRoute: restoredRoute)
            restoredScene = scene
            return scene
        }

        _ = restoreWindow(identifier: sceneIdentifier, state: try archivedState(savingRoute: .list))

        let scene = try XCTUnwrap(restoredScene)
        XCTAssertEqual(scene.restorationIdentifier, sceneIdentifier)
        XCTAssertNotNil(scene.recordingWindowController.window?.restorationClass)
    }

    func testRestoreWithUnknownIdentifierCompletesWithNilWindow() throws {
        let outcome = restoreWindow(identifier: NSUserInterfaceItemIdentifier("Unregistered"), state: try archivedState(savingRoute: .list))

        XCTAssertEqual(outcome.completionCallCount, 1)
        XCTAssertNil(outcome.restoredWindow)
    }

    func testRestoreWithoutSavedRoutePassesNilRoute() throws {
        let appCoordinator = RestorationTestAppCoordinator(initialRoute: nil)
        var receivedRoutes: [RestorableTestRoute?] = []
        appCoordinator.registerSceneRestoration(sceneIdentifier, routeType: RestorableTestRoute.self) { restoredRoute in
            receivedRoutes.append(restoredRoute)
            return RestorableTestSceneCoordinator(initialRoute: restoredRoute)
        }

        let outcome = restoreWindow(identifier: sceneIdentifier, state: try archivedState(savingRoute: nil))

        XCTAssertEqual(receivedRoutes, [nil])
        XCTAssertNotNil(outcome.restoredWindow)
    }

    func testRestoreWithUndecodableRouteFallsBackToNilRoute() throws {
        let appCoordinator = RestorationTestAppCoordinator(initialRoute: nil)
        var receivedRoutes: [RestorableTestRoute?] = []
        appCoordinator.registerSceneRestoration(sceneIdentifier, routeType: RestorableTestRoute.self) { restoredRoute in
            receivedRoutes.append(restoredRoute)
            return RestorableTestSceneCoordinator(initialRoute: restoredRoute)
        }
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        archiver.encode(Data("\"a route from an older version\"".utf8) as NSData, forKey: SceneRestorationCoding.routeKey)
        archiver.finishEncoding()
        let state = try NSKeyedUnarchiver(forReadingFrom: archiver.encodedData)

        let outcome = restoreWindow(identifier: sceneIdentifier, state: state)

        XCTAssertEqual(receivedRoutes, [nil])
        XCTAssertNotNil(outcome.restoredWindow)
    }

    func testRestoreAfterAppCoordinatorReleasedCompletesWithNilWindow() throws {
        var makeSceneCallCount = 0
        autoreleasepool {
            let appCoordinator = RestorationTestAppCoordinator(initialRoute: nil)
            appCoordinator.registerSceneRestoration(sceneIdentifier, routeType: RestorableTestRoute.self) { restoredRoute in
                makeSceneCallCount += 1
                return RestorableTestSceneCoordinator(initialRoute: restoredRoute)
            }
        }

        let outcome = restoreWindow(identifier: sceneIdentifier, state: try archivedState(savingRoute: .list))

        XCTAssertEqual(makeSceneCallCount, 0)
        XCTAssertEqual(outcome.completionCallCount, 1)
        XCTAssertNil(outcome.restoredWindow)
    }

    func testRestorationHandlerObjectiveCNameIsStable() {
        XCTAssertEqual(NSStringFromClass(SceneRestorationHandler.self), "CocoaCoordinatorSceneRestorationHandler")
    }
}

// MARK: - Holding restored scenes

@MainActor
final class SceneRestorationHoldingTests: XCTestCase {
    private let sceneIdentifier = NSUserInterfaceItemIdentifier("TestScene")

    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated { SceneRestorationRegistry.shared.removeAllRegistrations() }
    }

    override func tearDown() {
        MainActor.assumeIsolated { SceneRestorationRegistry.shared.removeAllRegistrations() }
        super.tearDown()
    }

    /// Registers the test scene and has AppKit's entry point restore it. The restored
    /// window is never ordered in, like a window AppKit has not shown yet.
    private func restoreScene(into appCoordinator: RestorationTestAppCoordinator) throws -> RestorableTestSceneCoordinator {
        var restoredScene: RestorableTestSceneCoordinator?
        appCoordinator.registerSceneRestoration(sceneIdentifier, routeType: RestorableTestRoute.self) { restoredRoute in
            let scene = RestorableTestSceneCoordinator(initialRoute: restoredRoute)
            restoredScene = scene
            return scene
        }
        let previousScene = RestorableTestSceneCoordinator()
        previousScene.restorationIdentifier = sceneIdentifier
        previousScene.routeToRestore = .list
        let state = try encodeRestorableState(of: previousScene.recordingWindowController)
        SceneRestorationHandler.restoreWindow(withIdentifier: sceneIdentifier, state: state) { _, _ in }
        return try XCTUnwrap(restoredScene)
    }

    private func finishRestoringWindows() {
        NotificationCenter.default.post(name: NSApplication.didFinishRestoringWindowsNotification, object: NSApplication.shared)
        // The hold is released one main-actor turn after the notification.
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }

    func testRestoredSceneSurvivesPruningBeforeRestorationFinishes() throws {
        let appCoordinator = RestorationTestAppCoordinator(initialRoute: nil)
        let scene = try restoreScene(into: appCoordinator)

        appCoordinator.removeChildrenIfNeeded()

        XCTAssertTrue(appCoordinator.children.contains { $0 === scene })
    }

    func testRestoredSceneIsPrunableAfterRestorationFinishes() throws {
        let appCoordinator = RestorationTestAppCoordinator(initialRoute: nil)
        let scene = try restoreScene(into: appCoordinator)

        finishRestoringWindows()
        appCoordinator.removeChildrenIfNeeded()

        XCTAssertFalse(appCoordinator.children.contains { $0 === scene })
    }

    func testSceneRestoredAfterRestorationFinishedIsNotHeld() throws {
        let appCoordinator = RestorationTestAppCoordinator(initialRoute: nil)
        var restoredScene: RestorableTestSceneCoordinator?
        appCoordinator.registerSceneRestoration(sceneIdentifier, routeType: RestorableTestRoute.self) { restoredRoute in
            let scene = RestorableTestSceneCoordinator(initialRoute: restoredRoute)
            restoredScene = scene
            return scene
        }
        finishRestoringWindows()
        let previousScene = RestorableTestSceneCoordinator()
        previousScene.restorationIdentifier = sceneIdentifier
        let state = try encodeRestorableState(of: previousScene.recordingWindowController)

        SceneRestorationHandler.restoreWindow(withIdentifier: sceneIdentifier, state: state) { _, _ in }
        appCoordinator.removeChildrenIfNeeded()

        let scene = try XCTUnwrap(restoredScene)
        XCTAssertFalse(appCoordinator.children.contains { $0 === scene })
    }
}

#endif
