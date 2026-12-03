import XCTest
import AppKit
@preconcurrency import RxSwift
import CocoaCoordinator
import RxCocoaCoordinator

enum RxTestRoute: Routable, Equatable {
    case first
    case second
}

/// A router that records the routes it is asked to trigger, and on which thread.
@MainActor
final class RecordingRouter: Router {
    private(set) var triggeredRoutes: [RxTestRoute] = []
    private(set) var triggeredOnMainThread: [Bool] = []
    var onTrigger: () -> Void = {}

    func trigger(_ route: RxTestRoute, with options: TransitionOptions, completion: PresentationHandler?) {
        triggeredRoutes.append(route)
        triggeredOnMainThread.append(Thread.isMainThread)
        onTrigger()
        completion?()
    }
}

final class RxTestViewController: NSViewController {
    override func loadView() {
        view = NSView()
    }
}

/// A coordinator whose `completeTransition(for:)` override, like most app overrides,
/// never calls `super`.
@MainActor
final class RxTestCoordinator: ViewCoordinator<RxTestRoute, BasicViewTransition> {
    private(set) var hookRoutes: [RxTestRoute] = []

    init() {
        super.init(rootViewController: RxTestViewController(), initialRoute: nil)
    }

    override func prepareTransition(for route: RxTestRoute) -> BasicViewTransition {
        .none()
    }

    override func completeTransition(for route: RxTestRoute) {
        hookRoutes.append(route)
    }
}

@MainActor
final class RouterRxTests: XCTestCase {
    func testTriggerBinderTriggersSynchronouslyOnTheMainThread() {
        let recordingRouter = RecordingRouter()
        let router: any Router<RxTestRoute> = recordingRouter
        let routes = PublishSubject<RxTestRoute>()
        let disposeBag = DisposeBag()
        routes.bind(to: router.rx.trigger()).disposed(by: disposeBag)

        routes.onNext(.first)

        XCTAssertEqual(recordingRouter.triggeredRoutes, [.first])
    }

    func testTriggerBinderHopsToTheMainThreadFromABackgroundThread() {
        let recordingRouter = RecordingRouter()
        let router: any Router<RxTestRoute> = recordingRouter
        let routes = PublishSubject<RxTestRoute>()
        let disposeBag = DisposeBag()
        routes.bind(to: router.rx.trigger()).disposed(by: disposeBag)
        let triggered = expectation(description: "route triggered")
        recordingRouter.onTrigger = { triggered.fulfill() }

        DispatchQueue.global().async {
            routes.onNext(.second)
        }
        wait(for: [triggered], timeout: 2)

        XCTAssertEqual(recordingRouter.triggeredRoutes, [.second])
        XCTAssertEqual(recordingRouter.triggeredOnMainThread, [true])
    }

    func testFixedRouteTriggerBinderTriggersItsRouteOnEveryEvent() {
        let recordingRouter = RecordingRouter()
        let router: any Router<RxTestRoute> = recordingRouter
        let taps = PublishSubject<Void>()
        let disposeBag = DisposeBag()
        taps.bind(to: router.rx.trigger(.second)).disposed(by: disposeBag)

        taps.onNext(())
        taps.onNext(())

        XCTAssertEqual(recordingRouter.triggeredRoutes, [.second, .second])
    }

    /// A concrete coordinator's `rx` is the coordinator's, which must still offer the
    /// router's binders.
    func testCoordinatorRxTriggerTriggersTheRoute() {
        let coordinator = RxTestCoordinator()
        let routes = PublishSubject<RxTestRoute>()
        let disposeBag = DisposeBag()
        routes.bind(to: coordinator.rx.trigger()).disposed(by: disposeBag)

        routes.onNext(.first)

        XCTAssertEqual(coordinator.hookRoutes, [.first])
    }

    func testCompletedRoutesEmitsWhenTheCompleteTransitionOverrideSkipsSuper() {
        let coordinator = RxTestCoordinator()
        var emittedRoutes: [RxTestRoute] = []
        let disposeBag = DisposeBag()
        coordinator.rx.completedRoutes.subscribe(onNext: { emittedRoutes.append($0) }).disposed(by: disposeBag)

        coordinator.trigger(.second)

        XCTAssertEqual(coordinator.hookRoutes, [.second])
        XCTAssertEqual(emittedRoutes, [.second])
    }

    /// Every access shares the coordinator's one relay, so each subscriber sees each
    /// route exactly once.
    func testEverySubscriberToCompletedRoutesSeesEachRouteOnce() {
        let coordinator = RxTestCoordinator()
        var firstSubscriberRoutes: [RxTestRoute] = []
        var secondSubscriberRoutes: [RxTestRoute] = []
        let disposeBag = DisposeBag()
        coordinator.rx.completedRoutes.subscribe(onNext: { firstSubscriberRoutes.append($0) }).disposed(by: disposeBag)
        coordinator.rx.completedRoutes.subscribe(onNext: { secondSubscriberRoutes.append($0) }).disposed(by: disposeBag)

        coordinator.trigger(.first)

        XCTAssertEqual(firstSubscriberRoutes, [.first])
        XCTAssertEqual(secondSubscriberRoutes, [.first])
    }

    /// Uses the deprecated name on purpose; the deprecation keeps it from warning.
    @available(*, deprecated)
    func testDeprecatedDidCompleteTransitionStillEmits() {
        let coordinator = RxTestCoordinator()
        var emittedRoutes: [RxTestRoute] = []
        let disposeBag = DisposeBag()
        coordinator.rx.didCompleteTransition().subscribe(onNext: { emittedRoutes.append($0) }).disposed(by: disposeBag)

        coordinator.trigger(.first)

        XCTAssertEqual(emittedRoutes, [.first])
    }
}
