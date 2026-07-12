# CocoaCoordinator

A lightweight Coordinator-pattern library for macOS (AppKit), originally derived from [XCoordinator](https://github.com/quickbirdstudios/XCoordinator) and redesigned around AppKit idioms: windows as first-class citizens, responder-chain integration, and native menu validation.

![alt text](Images/MVVM-C.png?raw=true)

## Core Concepts

- **`Routable`** — a `Sendable` marker protocol your route enums conform to.
- **`Presentable`** — base lifecycle marker, refined into:
  - **`ViewPresentable`** (`viewController: NSViewController`) — adopted by `NSViewController` and `ViewCoordinator`
  - **`WindowPresentable`** (`windowController: NSWindowController`) — adopted by `NSWindowController` and `SceneCoordinator`
- **`Transition`** — a value wrapping one navigation step. Factories cover presentation (`present`, `beginSheet`/`endSheet`), window management (`show`, `close`, `center`, `cascade`, `addTabbedWindow`), split/tab view composition (`set`, `toggleSidebar`, `collapse`/`expand`, `insert`/`remove`), container embedding (`embed`/`removeEmbedded`), and combinators (`multiple`, `route`, `trigger`).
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

### Lifecycle guarantees

- Every transition completion fires exactly once on every path; violations are caught by an internal guard (assertion in DEBUG).
- Child coordinators contained in a transition's presentables are added automatically and pruned automatically once their views/windows leave the screen. Routing to a coordinator that conforms to `Presentable` includes that coordinator in the routed transition automatically.
- `TransitionOptions(animated:)` is honored wherever AppKit allows animation control.

## Reactive Extensions

The `RxCocoaCoordinator` target provides RxSwift bindings:

```swift
viewModel.route.bind(to: router.rx.trigger())
coordinator.rx.didCompleteTransition().subscribe(onNext: { route in ... })
```

## Requirements

- macOS 11+
- Swift 5.9+

## Acknowledgments

- [XCoordinator](https://github.com/quickbirdstudios/XCoordinator)
- [ModernCoordinator](https://github.com/phamdinhduc795397/ModernCoordinator) by Duc Pham, phamdinhduc795397@gmail.com

## License

CocoaCoordinator is available under the MIT license. See the LICENSE file for more info.
