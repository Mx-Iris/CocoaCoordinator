# CocoaCoordinator

> [!IMPORTANT]
> This library is archived. Use [swift-coordinator](https://github.com/Mx-Iris/swift-coordinator) instead, which covers AppKit and UIKit; see [how to migrate](https://github.com/Mx-Iris/swift-coordinator/blob/main/docs/MigratingToSwiftCoordinator.md#from-cocoacoordinator). The released versions remain available.

A lightweight Coordinator-pattern library for macOS (AppKit), originally derived from [XCoordinator](https://github.com/quickbirdstudios/XCoordinator) and redesigned around AppKit idioms: windows as first-class citizens, responder-chain integration, and native menu validation.

![alt text](Images/MVVM-C.png?raw=true)

## Core Concepts

- **`Routable`** — a `Sendable` marker protocol your route enums conform to.
- **`Presentable`** — base marker for anything a transition can show, refined into:
  - **`ViewPresentable`** (`viewController: NSViewController`) — adopted by `NSViewController` and `ViewCoordinator`
  - **`WindowPresentable`** (`windowController: NSWindowController`) — adopted by `NSWindowController` and `SceneCoordinator`
- **`PresentationObserving`** — opt-in presentation callback `presented(from:)`; adopted by every coordinator and `RedirectionRouter`
- **`Transition`** — a value wrapping one navigation step. Factories cover presentation (`present(_:mode:)` with `.sheet`, `.modalWindow`, `.popover(relativeTo:of:preferredEdge:)` or `.animator(_:)`; `beginSheet`/`endSheet`), window management (`show`, `close`, `center`, `cascade`, `addTabbedWindow`), alerts and file panels (`beginSheet`/`runModal` overloaded for `NSAlert` and `NSSavePanel`/`NSOpenPanel`), split/tab view composition (`set`, `toggleSidebar`, `collapseItem`/`expandItem`, `selectItem`, `insert`/`removeItem`), container embedding (`embed`, `transition(to:in:)` into an `NSView` or an `NSViewController`, `removeEmbedded`), and combinators (`multiple`, `route`, `trigger`).
- **Coordinators** — `ViewCoordinator` (view flow), `SceneCoordinator` (window flow), `AppCoordinator` (multi-window application root). All inherit `NSResponder`, insert themselves into the responder chain, and implement `NSUserInterfaceValidations` so menu items and toolbar items validate against coordinator actions.

## Usage

```swift
enum HomeRoute: Routable {
    case overview
    case settings
}

final class HomeCoordinator: SceneCoordinator<HomeRoute, BasicSceneTransition> {
    init() {
        super.init(windowController: HomeWindowController(), initialRoute: .overview)
    }

    override func prepareTransition(for route: HomeRoute) -> BasicSceneTransition {
        switch route {
        case .overview:
            return .multiple(.show(), .set([overviewViewController]))
        case .settings:
            return .beginSheet(SettingsCoordinator(), onEnd: { response in
                // handle NSApplication.ModalResponse
            })
        }
    }
}
```

Callers hold `any Router<HomeRoute>` and trigger routes without knowing the concrete coordinator:

```swift
let router: any Router<HomeRoute> = homeCoordinator
router.trigger(.settings)
```

From async code, `triggerAndWait` returns once the transition has finished, animations included:

```swift
await router.triggerAndWait(.settings)
```

A custom router implements `trigger(_:with:completion:)`. Routers written against the older `contextTrigger(_:with:completion:)` requirement keep working; the compiler warns at their conformance and names the method to implement instead.

To follow the routes a coordinator finishes from outside it, iterate `completedRoutes()`:

```swift
for await route in homeCoordinator.completedRoutes() {
    analytics.record(route)
}
```

### Lifecycle guarantees

- Every transition completion fires exactly once on every path; violations are caught by an internal guard (assertion in DEBUG).
- Child coordinators contained in a transition's presentables are added automatically and pruned automatically once their views/windows leave the screen. Routing to a coordinator that conforms to `Presentable` includes that coordinator in the routed transition automatically.
- Whether a coordinator may be pruned is its own `isRemovableFromParent`. Override it to keep a coordinator whose content is off screen on purpose, such as a window hidden for reuse; the override must not load views or windows.
- A `SceneCoordinator` detaches itself as soon as its window closes, rather than waiting for the next transition to notice — unless its `isRemovableFromParent` says otherwise. Override `rootWindowWillClose()` to opt out entirely.
- `completeTransition(for:)` is a hook that does nothing by default; overrides do not need to call `super`. `completedRoutes()` and the Rx `rx.completedRoutes` stream report every finished route either way.
- The coordinator tree belongs to the `CoordinatorNode` base class, so `Coordinating` can only be adopted by subclasses of the library's coordinators.
- `TransitionOptions(animated:duration:timingFunction:)` is honored wherever AppKit hands over control of the animation. Sheet, popover and modal presentation animations cannot be retimed and ignore it.
- Popovers are tracked per window: opening one replaces that window's popover and leaves other windows' alone. `.closePopoverInContextWindow()` closes the context window's popover only; `.closePopover()` closes all of them.

### Choosing a sheet or a modal

Several transitions show something modally. They differ in what owns the presentation, and each is closed by its own counterpart:

| To show | Use | Close with | Completion fires |
|---|---|---|---|
| A view controller as a sheet, tracked as an AppKit presentation | `.present(viewController, mode: .sheet)` | `.dismiss()` | immediately |
| A view controller in its own sheet window, with a modal response | `.beginSheet(viewPresentable, onEnd:)` | `.endSheet(response:)` | immediately; `onEnd` on dismissal |
| A window controller as a sheet | `.beginSheet(windowPresentable, onEnd:)` | `.endSheet(response:)` or `.endSheet(windowPresentable)` | immediately; `onEnd` on dismissal |
| A view controller in a non-blocking modal window | `.present(viewController, mode: .modalWindow)` or `.beginModal(_:)` | `.dismiss()` / `.endModal()` | immediately |
| Anything that must be answered before the flow continues | `.runModal(_:onEnd:)` | `.stopModal()`, `.stopModal(withCode:)` or `.abortModal()` | after the modal loop ends |
| A question about one window / about the whole app | `.beginSheet(alert, onEnd:)` / `.runModal(alert, onEnd:)` | the alert's buttons | immediately / after the answer |

`.present(…, mode: .modalWindow)` belongs to the view controller that presents it; `.beginModal(_:)` is an application-wide session that needs no context, so it also works on `AppTransition`.

### Presentation callbacks

A presentable that adopts `PresentationObserving` is notified when a transition shows it, along with the context it was shown in:

```swift
// NSViewController / NSWindowController subclasses — declare the conformance
final class DetailViewController: NSViewController, PresentationObserving {
    func presented(from presentable: (any Presentable)?) {
        startObserving()
    }
}

// Coordinators and RedirectionRouter — with `override`
final class DetailCoordinator: ViewCoordinator<DetailRoute, BasicViewTransition> {
    override func presented(from presentable: (any Presentable)?) {
        startObserving()
    }
}
```

Same signature on both sides. Coordinators already conform on their base class, so you override; view and window controllers adopt `Presentable` in a library extension, so a subclass opts in by declaring `PresentationObserving` itself. **The conformance is the opt-in:** a `presented(from:)` written without it compiles and is never called. If subclasses of your own base class should override the hook, implement it in the class body — a method declared in an extension cannot be overridden. Generic view controllers work the same way.

Custom transitions built with `Transition(presentables:perform:)` deliver the callback by calling `presentable.notifyPresented(from:)`.

### Custom transitions

A transition is a closure over a `Transition.Context` — the performing coordinator's window controller and view controller, and the options the route was triggered with — and a completion that must be called exactly once on every path, early returns included:

```swift
extension Transition where WindowController: NSWindowController {
    static func zoom() -> Self {
        Self(presentables: []) { context, completion in
            context.windowController?.window?.zoom(nil)
            completion()
        }
    }
}
```

`context.viewController` falls back to the window controller's content view controller when it is read, so a later step of a `.multiple` chain targets what an earlier step installed. The four-argument closure of earlier versions still compiles, with a deprecation warning.

> **Upgrading:** earlier versions never delivered this callback to subclasses, so any `presented(from:)` you wrote was dead code. Coordinator subclasses get a compile error asking for `override`, after which the method starts running. View and window controller subclasses need `PresentationObserving` added to start receiving it. Both are worth reviewing for side effects that had never run. Code that called `presented(from:)` on an `any Presentable` should call `notifyPresented(from:)` instead. See `docs/PresentationCallbackDispatch.md`.

## State Restoration

Windows driven by a `SceneCoordinator` can come back after a relaunch through AppKit's window restoration, content included. The feature is behind the `StateRestoration` package trait, off by default: without it the library compiles exactly as before and does not depend on [FrameworkToolbox](https://github.com/Mx-Iris/FrameworkToolbox).

Enable the trait on the dependency (in Xcode 26.4 or later, in the Package Dependencies view):

```swift
.package(url: "https://github.com/Mx-Iris/CocoaCoordinator", from: "<version>", traits: ["StateRestoration"])
```

Give the scene a `restorationIdentifier` and tell it which route rebuilds its current content. Routes are commands, so return the route that leads to the current state, not the last one that ran:

```swift
enum LibraryRoute: Routable, Codable {
    case list
    case detail(itemID: UUID)
    case showSettingsSheet
}

final class LibrarySceneCoordinator: SceneCoordinator<LibraryRoute, BasicSceneTransition> {
    private var selectedItemID: UUID?

    override var restorationRoute: LibraryRoute? {
        selectedItemID.map { .detail(itemID: $0) } ?? .list
    }
}

let scene = LibrarySceneCoordinator(windowController: LibraryWindowController(), initialRoute: .list)
scene.restorationIdentifier = "Library"
```

Register how to rebuild the scene on the app coordinator, no later than `applicationWillFinishLaunching(_:)` — AppKit restores windows right after it:

```swift
func applicationWillFinishLaunching(_ notification: Notification) {
    appCoordinator.registerSceneRestoration("Library", routeType: LibraryRoute.self) { restoredRoute in
        LibrarySceneCoordinator(windowController: LibraryWindowController(), initialRoute: restoredRoute ?? .list)
    }
}
```

On relaunch the closure receives the saved route (or `nil` when none was saved or it no longer decodes), the scene is added as a child of the app coordinator, and AppKit restores the window's frame and tabs around it.

- **No base class, no forwarding.** AppKit asks only the window controller for its state, so the library swaps the window controller instance's class at run time to add the route. Your own `encodeRestorableState(with:)` override keeps running.
- **Set `restorationIdentifier` before key-value observing the window controller.** An instance that already carries a KVO subclass cannot take the swap; its window is still restored, but not its route (a fault is logged).
- **Saving happens when the state is invalidated.** The scene invalidates it after every transition; if something outside the routes changes what `restorationRoute` returns, call `rootWindowController.invalidateRestorableState()`.
- Setting `restorationIdentifier` loads the root window and becomes the window's `identifier`.
- Force-quitting discards the saved state; test with ⌘Q. Document-based windows are restored by `NSDocumentController` and are not covered.

## Reactive Extensions

The `RxCocoaCoordinator` target provides RxSwift bindings:

```swift
viewModel.route.bind(to: router.rx.trigger())
cancelButton.rx.tap.bind(to: router.rx.trigger(.cancel))
coordinator.rx.completedRoutes.subscribe(onNext: { route in ... })
```

`rx.trigger()` returns a `Binder`: like RxCocoa's other UI bindings it triggers synchronously when the event arrives on the main thread, and hops to the main queue otherwise. A concrete coordinator's `rx` offers the same `trigger` binders as a router's.

## Requirements

- macOS 11+
- Swift 6.1+ (the package manifest uses package traits; the library itself builds in the Swift 5 language mode)
- With `StateRestoration` off, Swift 6.2+ does not fetch FrameworkToolbox at all; Swift 6.1 fetches it but does not build it

## Acknowledgments

- [XCoordinator](https://github.com/quickbirdstudios/XCoordinator)
- [ModernCoordinator](https://github.com/phamdinhduc795397/ModernCoordinator) by Duc Pham, phamdinhduc795397@gmail.com

## License

CocoaCoordinator is available under the MIT license. See the LICENSE file for more info.
