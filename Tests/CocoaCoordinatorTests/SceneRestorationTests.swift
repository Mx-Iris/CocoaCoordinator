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

#endif
