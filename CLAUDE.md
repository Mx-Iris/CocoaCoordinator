# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build & Test Commands

```bash
# Build all targets
swift build

# Run tests
swift test

# Build specific target
swift build --target CocoaCoordinator
```

## Package Structure

| Target | Depends On | Purpose |
|---|---|---|
| `CocoaCoordinator` | AppKit | Core framework |
| `RxCocoaCoordinator` | CocoaCoordinator + RxSwift/RxCocoa | Reactive extensions |
| `CocoaCoordinatorTests` | CocoaCoordinator | Unit tests (headless; never order windows in unless guarded by XCTSkip) |

`OpenUXKitCoordinator`/`UXKitCoordinator` were extracted into a separate package.

## Architecture: Abstraction Hierarchy

The framework implements the Coordinator pattern for macOS (AppKit). Abstractions from low-level to high-level:

**`Routable`** — Marker protocol (`Sendable`). User-defined route enums conform to this; routes are plain values.

**`Presentable`** — Base lifecycle marker protocol, `@objc`, carrying only the `optional` requirement `presented(from:)` (selector `cocoaCoordinatorPresentedFrom:`). Two refinements split the view and window worlds:
- **`ViewPresentable`** — `@objc`; requires `viewController: NSViewController`. `setRoot(for:)` is a plain extension method, not a requirement (an `@objc` requirement cannot be satisfied by a protocol-extension default). Adopted by `NSViewController`, `ViewCoordinator`, `RedirectionRouter`.
- **`WindowPresentable`** — `@objc`; requires `windowController: NSWindowController`. Adopted by `NSWindowController`, `SceneCoordinator`.
- `NSWindow` keeps a marker-only conformance (used as the `presented(from:)` context in `setRoot(for:)`); `optional` is what lets it stay marker-only.

**Receiving `presented(from:)` in a subclass** — same signature on both sides; only the `override` keyword differs, and that difference is forced by how a method gets registered in the Objective-C method table:
- `NSViewController`/`NSWindowController` subclasses just implement `presented(from:)` — **no `override`**. Swift infers `@objc` for a method matching an optional requirement on non-generic classes, and the library deliberately supplies no implementation on those extensions.
- Coordinators and `RedirectionRouter` use `override func presented(from:)`. Swift does **not** infer `@objc` on generic classes, so `Coordinator`/`RedirectionRouter` declare the member explicitly to register the selector once; subclass overrides inherit that registration.
- See `docs/PresentationCallbackDispatch.md` for the full reasoning.

**`Transition<WindowController, ViewController>`** — Generic value type wrapping navigation behavior in a closure. Type aliases: `ViewTransition<VC>` / `BasicViewTransition`, `SceneTransition<WC, VC>` / `BasicSceneTransition`, `AppTransition` (= `Transition<Void, Void>`).

**`TransitionProtocol`** — What a Transition must implement (`perform`, `multiple`).

**`TransitionPerformer`** — Single method `performTransition(_:with:completion:)`.

**`Router<Route>`** — External interface for triggering navigation. Callers hold `any Router<MyRoute>`.

**`Coordinating`** — Combines `Router` + `TransitionPerformer` + parent/children tree management. `prepareTransition(for:)` is the single abstract method subclasses must implement.

**`Coordinator<Route, Transition>`** — Base class inheriting `NSResponder`; conforms to `NSUserInterfaceValidations` (default: enables any UI item whose action the coordinator responds to; override `validateUserInterfaceItem(_:)` to gate on route state).

**`ViewCoordinator<Route, Transition>`** — Holds a typed `rootViewController`; conforms to `ViewPresentable`.

**`SceneCoordinator<Route, Transition>`** — Holds a typed `rootWindowController` (the `windowController` protocol witness is type-erased to `NSWindowController`); conforms to `WindowPresentable`, so window coordinators participate in transitions and child management like any presentable.

**`AppCoordinator<Route>`** — Application-level coordinator over `AppTransition`; manages multiple SceneCoordinators (multi-window apps) and inserts itself behind `NSApplication` in the responder chain.

**`RedirectionRouter<ParentRoute, Route>`** — Translates child-module routes to parent routes.

## Key Invariants (do not break)

- **Completion discipline**: every `Transition` perform closure must call its completion exactly once on every path (including all guard/early-return paths). `CompletionGuard` wraps every `perform` call and reports violations (assert in DEBUG, `Logger.fault` in release); `.multiple` chains stall on a dropped completion.
- **Child lifecycle**: presentable coordinators are added as children before `perform`; `removeChildrenIfNeeded()` runs in the perform completion, before the user completion. Pruning rules: view side checks `presentingViewController/presentedViewControllers/parent/viewIfLoaded?.window` (never force-loads views); window side checks `isVisible || isMiniaturized || sheetParent != nil` on `windowIfLoaded` (never force-loads windows). A window hidden for reuse counts as removable — its owner must retain the coordinator.
- **Window-close pruning**: `SceneCoordinator` observes `NSWindow.willCloseNotification` and prunes itself out of its parent as soon as its window closes, instead of waiting for the next transition (which may never come in an idle app). Two details are load-bearing: the observer is registered for *all* windows and matched on `windowIfLoaded` identity, because reading `.window` would force-load it and nothing on the pruning path may have side effects; and the check is deferred one main-actor turn, because the notification fires *before* the window leaves the screen. Override `rootWindowWillClose()` to opt out.
- **`removeChild` compares identity (`===`)**; `identifier` is a debugging label only.
- **Child detachment**: every removal path (`removeChild`, `removeAllChildren`, `removeAllChildren(of:)`, `removeChildrenIfNeeded`) funnels through the private `detach(_:)`, which clears the child's own subtree and then its `parent`. A path that skips it leaves a detached coordinator still reporting a parent.
- **AppKit allows simultaneous presentations**: `presentedViewControllers` is an array in presentation order, so the topmost entry is `.last`, not `.first` (UIKit's singular `presentedViewController` has no equivalent). `mostRecentlyPresentedViewController` walks it correctly; taking `.first` targets the *oldest* presentation.
- **Sheet timing**: AppKit sheet presentation is synchronous; `NSWindow.beginSheet`'s handler fires on sheet *dismissal* and is exposed via the `onEnd:` parameter, never used to gate the transition completion.
- **Initial route** executes synchronously in `init(initialRoute:)`; `completeTransition` fires inside the transition completion. Transitions that need a visible window (sheets, popovers) should be triggered after `showWindow`.
- **Responder chain**: `setupNextResponder()` is idempotent and re-applied before every transition. AppKit may rewrite a VC's `nextResponder` when views move between windows; apps sensitive to the gap can call `setupNextResponder()` from `viewDidAppear`/`windowDidBecomeKey`.
- **Presentation callback dispatch**: `Presentable` is `@objc` with an `optional` `presented(from:)` so dispatch goes through the Objective-C method table instead of binding statically in the protocol witness table. Two things must not be undone: (1) the explicitly annotated `open func presented(from:)` on `Coordinator` and `RedirectionRouter` — generic classes get no `@objc` inference, so without it every coordinator subclass's callback silently stops firing; (2) the *absence* of an implementation on the `NSViewController`/`NSWindowController` extensions — adding one there would force `override` on user subclasses for no gain. Either mistake still compiles; the tests in `CoordinatorTests` under "Presentation callbacks" are what catch it.

## Transition Factory Map

Organized per host type:
- `Transition+Init.swift` — context resolver (`resolveViewController`), `present`/`presentOnRoot`/`dismiss`/`dismissToRoot`, unconstrained `show(WindowPresentable)`/`none`/`multiple`/`route`/`trigger`/`perform`
- `Transition+SplitView.swift` — `set` (2/3/4-column), `toggleSidebar`, `toggleInspector` (macOS 14+), `collapse`/`expand(itemAt:)`, `insert(_:kind:at:)`, `removeItem(at:)`
- `Transition+TabView.swift` — `select`, `set`, `add`/`insert`/`remove`
- `Transition+Window.swift` — `show`, `close`, `makeKeyAndOrderFront`, `orderFront`, `orderOut`, `center`, `cascade(from:)`, `addTabbedWindow`/`selectTabbedWindow`/`removeFromTabGroup`, `beginSheet`/`endSheet`/`endSheetOnTop`. `beginSheet` is overloaded for `WindowPresentable`, `ViewPresentable`, `NSAlert` and `NSSavePanel` (which also covers `NSOpenPanel`); all obey the sheet timing rule — completion fires immediately, `onEnd` reports the response on dismissal
- `Transition+Embed.swift` — `embed(_:in:replacing:)` / `transition(to:in:options:)` / `removeEmbedded` (uses the `Container` protocol; container's VC requirement is `containedViewController`). `transition(to:in:)` is the only correct way to drive `NSViewController.transition(from:to:)`: that API swaps two existing *children* and raises `NSInternalInconsistencyException: We must be the parent of toViewController` unless both are already children of the receiver — so the factory adds the incoming controller as a child first and detaches the outgoing one on completion, falling back to `embed` when the container is empty. Do not reintroduce it as a `PresentationMode` case; presentation can never satisfy that precondition.
- `Transition+Global.swift` — context-free transitions available on every `Transition` including `AppTransition`:
  - `beginModal`/`endModal` — non-blocking app-global modal sessions backed by `ModalWindowManager` (LIFO session stack; ended by `.endModal()` or closing the window)
  - `runModal(_:onEnd:)`/`stopModal`/`stopModal(withCode:)`/`abortModal` — blocking modal loop (`NSApp.runModal(for:)`); the transition completion and any subsequent `.multiple` step fire only after the loop ends; user-close yields `.cancel` via a willCloseNotification watch (never touches the window's delegate)
  - `runModal(_ alert:onEnd:)`/`runModal(_ savePanel:onEnd:)` — blocking application-modal alert / save-or-open panel. Completion fires only after dismissal, so a `.multiple` chain can act on the user's answer in its next step. Prefer the `beginSheet` overloads when the question belongs to a specific window
  - `popover(_:relativeTo:of:preferredEdge:behavior:)`/`closePopover` — popovers backed by `PopoverRegistry`, default behavior `.transient`. **One popover per window, not one per app**: opening one in a window replaces that window's, and leaves other windows' alone (a popover belongs to the window its anchor is in). Nothing is shown if the positioning view has no window. `closePopover()` is context-free and therefore closes all of them; `PopoverRegistry.close(in:)` narrows it to one window

`TransitionOptions` carries `animated` plus optional `duration`/`timingFunction` overrides. All three are honored only where AppKit hands over control of the animation (split item collapse/expand, sidebar/inspector toggles, `transition(to:in:options:)`); sheet/popover/modal presentation animations cannot be disabled or retimed and ignore them — which is why `present(onRoot:_:mode:options:completion:)` ignores its `options` argument entirely for every remaining mode. `performWithAnimation` runs `changes` bare when animating with no overrides, so AppKit's own defaults stay in force; `applyAnimationOverrides(to:)` is for transitions that run their own animation group to hook its completion handler.

**Adding a new route flow:**
1. Define a `Routable` enum for your routes
2. Subclass `ViewCoordinator` (embedded VC flow), `SceneCoordinator` (window flow), or `AppCoordinator` (multi-window app root)
3. Override `prepareTransition(for:) -> Transition` — return a `Transition` static factory method

**Rx bindings** (`RxCocoaCoordinator`):
- `router.rx.trigger()` → `AnyObserver<Route>` — bind Observable<Route> directly to routing
- `coordinator.rx.didCompleteTransition()` → `Observable<Route>` — observe route completions

## Documentation

- `docs/architecture-review-2026-06-11.md` — the architecture review and refactor plan this codebase shape derives from (dead-code audit, correctness fixes, AppKit-first redesign).
- `docs/PresentationCallbackDispatch.md` — why `presented(from:)` silently never fired for subclasses, and the fix (`@objc` protocol with an `optional` requirement, plus the explicit member generic classes need).
- `docs/AppKitSemanticsCorrections.md` — four UIKit-isms corrected: dismissing the oldest instead of the topmost presentation, `setRoot(for:)` cleaning up what AppKit already cleaned, the always-crashing `.transition` presentation mode, and incomplete child detachment.
