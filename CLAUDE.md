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

# Same, with the optional StateRestoration trait (pulls in FrameworkToolbox)
swift build --traits StateRestoration
swift test --traits StateRestoration
```

Verify both ways: code behind `#if StateRestoration` is invisible to a plain `swift build`, and the plain build must stay free of FrameworkToolbox.

## Package Structure

| Target | Depends On | Purpose |
|---|---|---|
| `CocoaCoordinator` | AppKit; `ObjCRuntimeToolbox` (FrameworkToolbox) only with the `StateRestoration` trait | Core framework |
| `RxCocoaCoordinator` | CocoaCoordinator + RxSwift/RxCocoa | Reactive extensions |
| `CocoaCoordinatorTests` | CocoaCoordinator | Unit tests (headless; never order windows in unless guarded by XCTSkip) |
| `RxCocoaCoordinatorTests` | RxCocoaCoordinator + RxSwift | Tests for the Rx bindings (`Binder` timing, `completedRoutes`) |

`OpenUXKitCoordinator`/`UXKitCoordinator` were extracted into a separate package.

The manifest is tools version 6.1 for package traits but keeps `swiftLanguageModes: [.v5]`; the sources have not been migrated to the Swift 6 language mode.

## Architecture: Abstraction Hierarchy

The framework implements the Coordinator pattern for macOS (AppKit). Abstractions from low-level to high-level:

**`Routable`** — Marker protocol (`Sendable`). User-defined route enums conform to this; routes are plain values.

**`Presentable`** — Base marker protocol (pure Swift, no requirements) for anything a transition can show; also the type of the `presented(from:)` context. Two refinements split the view and window worlds:
- **`ViewPresentable`** — requires `viewController: NSViewController`. `setRoot(for:)` is a plain extension method, not a requirement. Adopted by `NSViewController`, `ViewCoordinator`, `RedirectionRouter`.
- **`WindowPresentable`** — requires `windowController: NSWindowController`. Adopted by `NSWindowController`, `SceneCoordinator`.
- `NSWindow` keeps a marker-only conformance (used as the `presented(from:)` context in `setRoot(for:)`).

**`PresentationObserving`** — Opt-in presentation callback `presented(from:)`, deliberately separate from `Presentable`. Transitions deliver it through `Presentable.notifyPresented(from:)`, which dynamically casts to `any PresentationObserving`:
- Coordinators and `RedirectionRouter` conform on the base class with a class-body `open func presented(from:)`; subclasses `override` it.
- `NSViewController`/`NSWindowController` subclasses (generic ones included) declare `PresentationObserving` themselves and implement the method — no `override`.
- See `docs/PresentationCallbackDispatch.md` for the full reasoning, including why the earlier `@objc`-protocol approach was dropped.

**`Transition<WindowController, ViewController>`** — Generic value type wrapping navigation behavior in a closure `(Transition.Context, completion) -> Void`. `Context` carries `windowController`, `options` and `viewController`, which falls back to the window controller's `contentViewController` *when read* (so a later `.multiple` step sees what an earlier one installed); the completion is non-optional. The four-argument `PerformClosure` initializer is deprecated and still receives the unresolved view controller. Type aliases: `ViewTransition<VC>` / `BasicViewTransition`, `SceneTransition<WC, VC>` / `BasicSceneTransition`, `AppTransition` (= `Transition<Void, Void>`).

**`TransitionProtocol`** — What a Transition must implement (`perform`, `multiple`).

**`TransitionPerformer`** — Deprecated; `Coordinating` declares `performTransition(_:with:completion:)` itself. `Coordinator` keeps the conformance in a deprecated extension.

**`Router<Route>`** — External interface for triggering navigation. Callers hold `any Router<MyRoute>`. The requirement is `trigger(_:with:completion:)`; `contextTrigger(_:with:completion:)` is a deprecated requirement. The two have defaults that forward to each other, so old conformers that implement only `contextTrigger` keep working (and get a "deprecated default implementation" warning) — a conformer implementing neither recurses forever. `triggerAndWait(_:with:) async` returns once the transition finishes; it is deliberately not an `async` overload of `trigger`, because async contexts prefer async overloads and existing un-awaited `trigger` calls in `Task { }` would stop compiling.

**`CoordinatorNode`** — Non-generic `open` base class (`NSResponder`) that owns the coordinator tree: `parent`, `children`, `addChild`/`removeChild`/`removeAllChildren`/`removeAllChildren(of:)`/`removeFromParent`/`removeChildrenIfNeeded`, the pruning policy `open var isRemovableFromParent`, and the completed-route observers. Its `init()` is internal, so code outside the library cannot subclass it directly.

**`Coordinating`** — `Router` plus `prepareTransition(for:)`, `performTransition(_:with:completion:)` and the `completeTransition(for:)` hook, constrained to `CoordinatorNode` subclasses — so the tree comes from the base class and no conformer can implement it wrongly. `prepareTransition(for:)` is the single abstract method subclasses must implement.

**`Coordinator<Route, Transition>`** — Base class inheriting `CoordinatorNode`; conforms to `NSUserInterfaceValidations` (default: enables any UI item whose action the coordinator responds to; override `validateUserInterfaceItem(_:)` to gate on route state). `completedRoutes()` returns an `AsyncStream<Route>` of finished routes.

**`ViewCoordinator<Route, Transition>`** — Holds a typed `rootViewController`; conforms to `ViewPresentable`.

**`SceneCoordinator<Route, Transition>`** — Holds a typed `rootWindowController` (the `windowController` protocol witness is type-erased to `NSWindowController`); conforms to `WindowPresentable`, so window coordinators participate in transitions and child management like any presentable.

**`AppCoordinator<Route>`** — Application-level coordinator over `AppTransition`; manages multiple SceneCoordinators (multi-window apps) and inserts itself behind `NSApplication` in the responder chain.

**State restoration** (`StateRestoration` trait, `Sources/CocoaCoordinator/Restoration/`) — a scene with `restorationIdentifier` set gets its root window marked restorable and its `restorationRoute` (Codable, chosen by the subclass) saved with the window's restorable state; `AppCoordinator.registerSceneRestoration(_:routeType:makeScene:)` maps the identifier to a closure that rebuilds the scene from the decoded route on relaunch. AppKit collects restorable state only from the window, its delegate, its window controller and its document, so `SceneRestorationEncodingHook` (FrameworkToolbox `@DynamicSubclassHook`) swaps the window controller *instance's* class to add the route in `encodeRestorableState(with:)`. `SceneRestorationHandler` is the `NSWindowRestoration` class, `SceneRestorationRegistry` the identifier table. See `docs/Evolutions/0001-scene-state-restoration.md`.

**`RedirectionRouter<ParentRoute, Route>`** — Translates child-module routes to parent routes.

## Key Invariants (do not break)

- **Completion discipline**: every `Transition` perform closure must call its completion exactly once on every path (including all guard/early-return paths). `CompletionGuard` wraps every `perform` call and reports violations (assert in DEBUG, `Logger.fault` in release); `.multiple` chains stall on a dropped completion. Steps of a `.multiple` chain, and the `embed` fallback of `transition(to:in:)`, are performed with the internal `perform(in:completion:)`, which passes the context's *unresolved* view controller on so each step resolves it itself.
- **Child lifecycle**: presentable coordinators are added as children before `perform`; `removeChildrenIfNeeded()` runs in the perform completion, before the user completion, and drops every child whose `isRemovableFromParent` is `true`. That property is the only pruning policy: `CoordinatorNode` defaults to `false`; `ViewCoordinator` checks `presentingViewController/presentedViewControllers/parent/viewIfLoaded?.window` (never force-loads views); `SceneCoordinator` checks `isVisible || isMiniaturized || sheetParent != nil` on `windowIfLoaded` (never force-loads windows). Overrides must have no side effects. A window hidden for reuse counts as removable — its owner must retain the coordinator, or override `isRemovableFromParent`.
- **Window-close pruning**: `SceneCoordinator` observes `NSWindow.willCloseNotification` and prunes itself out of its parent as soon as its window closes, instead of waiting for the next transition (which may never come in an idle app). Two details are load-bearing: the observer is registered for *all* windows and matched on `windowIfLoaded` identity, because reading `.window` would force-load it and nothing on the pruning path may have side effects; and the check is deferred one main-actor turn, because the notification fires *before* the window leaves the screen. It asks `isRemovableFromParent`, so an override that keeps the scene holds on close too. Override `rootWindowWillClose()` to opt out entirely.
- **`removeChild` compares identity (`===`)**; `identifier` is a debugging label only.
- **Child detachment**: every removal path (`removeChild`, `removeAllChildren`, `removeAllChildren(of:)`, `removeChildrenIfNeeded`, `removeFromParent`) lives in `CoordinatorNode` and funnels through its private `detach(_:)`, which clears the child's own subtree and then writes its `parent` directly. `registerParent`/`unregisterParent` are deprecated and no longer used by the library.
- **Completed-route reporting**: every place that finishes a route (`trigger`, `init(initialRoute:)`, `Transition.route(_:on:)`) calls the internal `Coordinating.finishTransition(for:)`: the `completeTransition(for:)` hook first, then `CoordinatorNode.reportCompletedRoute(_:)`, which is not overridable. `completeTransition(for:)` does nothing by default, so overrides that skip `super` (most of them) cannot cut observers off — `completedRoutes()` and the Rx relay both register through the observer list.
- **AppKit allows simultaneous presentations**: `presentedViewControllers` is an array in presentation order, so the topmost entry is `.last`, not `.first` (UIKit's singular `presentedViewController` has no equivalent). `mostRecentlyPresentedViewController` walks it correctly; taking `.first` targets the *oldest* presentation.
- **Sheet timing**: AppKit sheet presentation is synchronous; `NSWindow.beginSheet`'s handler fires on sheet *dismissal* and is exposed via the `onEnd:` parameter, never used to gate the transition completion.
- **Initial route** executes synchronously in `init(initialRoute:)`; `completeTransition` fires inside the transition completion. Transitions that need a visible window (sheets, popovers) should be triggered after `showWindow`.
- **Responder chain**: `setupNextResponder()` is idempotent and re-applied before every transition. AppKit may rewrite a VC's `nextResponder` when views move between windows; apps sensitive to the gap can call `setupNextResponder()` from `viewDidAppear`/`windowDidBecomeKey`.
- **Presentation callback dispatch**: `presented(from:)` must stay off `Presentable`. `NSViewController`/`NSWindowController` adopt `Presentable` in a library extension, and a requirement there would bind statically for every subclass — the original bug. Every library call site goes through `notifyPresented(from:)`, never a direct call. On `Coordinator` and `RedirectionRouter`, both the `PresentationObserving` conformance on the class declaration and the class-body `open func presented(from:)` are load-bearing: moved into an extension, subclass overrides stop compiling or stop being reached. Do not make these protocols `@objc` again: that exposes unprefixed `viewController`/`windowController` selectors on every AppKit controller and silently misses generic view controllers. The tests in `CoordinatorTests` under "Presentation callbacks" pin all of this.
- **State restoration** (all of it inside `#if StateRestoration`; nothing restoration-related may compile without the trait): `SceneRestorationHandler`'s `@objc(CocoaCoordinatorSceneRestorationHandler)` name and `SceneRestorationCoding.routeKey` are part of the persisted archive — renaming either orphans every saved window. The encoding hook must be installed before anything key-value observes the window controller; the KVO check matches `NSKVONotifying_` *anywhere* in the class name because a Swift class's KVO subclass is `..NSKVONotifying_<Module>.<Type>` (FrameworkToolbox's own prefix check misses it). Restored scenes are held out of pruning (`isAwaitingRestorationCompletion`, checked first in `SceneCoordinator.isRemovableFromParent`) until one main-actor turn after `NSApplication.didFinishRestoringWindowsNotification`, because their windows are not on screen yet when AppKit's restoration entry point returns. `invalidateRestorableState()` is called from `SceneCoordinator.performTransition`'s completion, not `completeTransition(for:)`, which subclasses override without calling super.

## Transition Factory Map

Organized per host type:
- `Transition+Init.swift` — `present`/`presentOnRoot` (take a `ViewPresentationMode`: `.sheet`, `.modalWindow`, `.popover(relativeTo:of:preferredEdge:behavior:)` defaulting to `.transient`, `.animator(_:)`; `NSViewController.PresentationMode` and the `.asSheet`-style spellings are deprecated aliases)/`dismiss`/`dismissToRoot`, unconstrained `show(WindowPresentable)`/`none`/`multiple`/`route`/`trigger`/`perform`. The view-controller fallback lives in `Transition.Context.viewController`. The work is done by the internal `NSViewController.presentForTransition(_:mode:onRoot:completion:)`/`dismissForTransition(toRoot:completion:)`; the public `present(onRoot:…)`/`dismiss(toRoot:)` on every `NSViewController` are deprecated forwards. `route(on:to:)` is a deprecated spelling of `route(_:on:)`
- `Transition+SplitView.swift` — `set` (2/3/4-column), `toggleSidebar`, `toggleInspector` (macOS 14+), `collapseItem(at:)`/`expandItem(at:)` (old `collapse(itemAt:)`/`expand(itemAt:)` deprecated), `insert(_:kind:at:)`, `removeItem(at:)`
- `Transition+TabView.swift` — `selectItem(at:)`, `set`, `add`/`insert`, `removeItem(at:)`/`remove(_:)` (old `select(index:)`/`remove(at:)` deprecated)
- `Transition+Window.swift` — `show`, `close`, `makeKeyAndOrderFront`, `orderFront`, `orderOut`, `center`, `cascade(from:)`, `addTabbedWindow`/`selectTabbedWindow`/`removeFromTabGroup`, `beginSheet`/`endSheet`/`endSheetOnTop`, `closePopoverInContextWindow` (closes only the context window's popover, never loading the window). `beginSheet` is overloaded for `WindowPresentable`, `ViewPresentable`, `NSAlert` and `NSSavePanel` (which also covers `NSOpenPanel`); all obey the sheet timing rule — completion fires immediately, `onEnd` reports the response on dismissal
- `Transition+Embed.swift` — `embed(_:in:replacing:)` / `transition(to:in:options:)` / `removeEmbedded`, each `in:` overloaded for an `NSView` (parent = the view's owning view controller, found by walking the responder chain up to, never past, the window; else the context view controller) and an `NSViewController`. Both overloads share private implementations that read the container through closures, so nothing is loaded before the transition runs. The `Container` protocol and its `any Container` overloads are deprecated (`@_disfavoredOverload`, so `NSView` subclasses do not become ambiguous). `transition(to:in:)` is the only correct way to drive `NSViewController.transition(from:to:)`: that API swaps two existing *children* and raises `NSInternalInconsistencyException: We must be the parent of toViewController` unless both are already children of the receiver — so the factory adds the incoming controller as a child first and detaches the outgoing one on completion, falling back to `embed` when the container is empty. Do not reintroduce it as a `ViewPresentationMode` member; presentation can never satisfy that precondition.
- `Transition+Global.swift` — context-free transitions available on every `Transition` including `AppTransition`:
  - `beginModal`/`endModal` — non-blocking app-global modal sessions backed by `ModalWindowManager` (LIFO session stack; ended by `.endModal()` or closing the window)
  - `runModal(_:onEnd:)`/`stopModal`/`stopModal(withCode:)`/`abortModal` — blocking modal loop (`NSApp.runModal(for:)`); the transition completion and any subsequent `.multiple` step fire only after the loop ends; user-close yields `.cancel` via a willCloseNotification watch (never touches the window's delegate)
  - `runModal(_ alert:onEnd:)`/`runModal(_ savePanel:onEnd:)` — blocking application-modal alert / save-or-open panel. Completion fires only after dismissal, so a `.multiple` chain can act on the user's answer in its next step. Prefer the `beginSheet` overloads when the question belongs to a specific window
  - `popover(_:relativeTo:of:preferredEdge:behavior:)`/`closePopover` — popovers backed by `PopoverRegistry`, default behavior `.transient`. **One popover per window, not one per app**: opening one in a window replaces that window's, and leaves other windows' alone (a popover belongs to the window its anchor is in). Nothing is shown if the positioning view has no window. `closePopover()` is context-free and therefore closes all of them; `closePopoverInContextWindow()` (in `Transition+Window.swift`) closes one window's

`TransitionOptions` carries `animated` plus optional `duration`/`timingFunction` overrides. All three are honored only where AppKit hands over control of the animation (split item collapse/expand, sidebar/inspector toggles, `transition(to:in:options:)`); sheet/popover/modal presentation animations cannot be disabled or retimed and ignore them — which is why `presentForTransition(_:mode:onRoot:completion:)` takes no options at all. `performWithAnimation` runs `changes` bare when animating with no overrides, so AppKit's own defaults stay in force; `applyAnimationOverrides(to:)` is for transitions that run their own animation group to hook its completion handler.

**Adding a new route flow:**
1. Define a `Routable` enum for your routes
2. Subclass `ViewCoordinator` (embedded VC flow), `SceneCoordinator` (window flow), or `AppCoordinator` (multi-window app root)
3. Override `prepareTransition(for:) -> Transition` — return a `Transition` static factory method

**Rx bindings** (`RxCocoaCoordinator`):
- `router.rx.trigger()` → `Binder<Route>`, `router.rx.trigger(route)` → `Binder<Void>` — synchronous on the main thread, a main-queue hop otherwise. `Binder` needs a concrete class target and `any Router<Route>` is not one, so the binders are built by a generic helper that opens the existential; `Reactive<Base>` cannot be used for the same reason. `coordinator.rx` offers the same binders, since a coordinator's `rx` hides the router's
- `coordinator.rx.completedRoutes` → `Observable<Route>` — one `PublishRelay` per coordinator (associated object under a fixed-address key), fed by the completed-route observers, so it works whether or not `completeTransition(for:)` overrides call `super`. `didCompleteTransition()` is a deprecated alias

## Documentation

- `docs/architecture-review-2026-06-11.md` — the architecture review and refactor plan this codebase shape derives from (dead-code audit, correctness fixes, AppKit-first redesign).
- `docs/PresentationCallbackDispatch.md` — why `presented(from:)` silently never fired for subclasses, and the fix (a separate `PresentationObserving` protocol reached by dynamic cast; why an `@objc` protocol was tried and dropped).
- `docs/AppKitSemanticsCorrections.md` — four UIKit-isms corrected: dismissing the oldest instead of the topmost presentation, `setRoot(for:)` cleaning up what AppKit already cleaned, the always-crashing `.transition` presentation mode, and incomplete child detachment.
- `docs/StateRestorationAndDocumentPlan.md` — early design notes on window state restoration and NSDocument integration; the state-restoration half is superseded by the proposal below.
- `docs/Evolutions/` — evolution proposals for changes headed to `main` (index in `docs/Evolutions/README.md`). Implemented: `0001-scene-state-restoration.md` (restoring `SceneCoordinator` windows through AppKit state restoration), `0002-core-abstraction-consolidation.md` (`CoordinatorNode`, `isRemovableFromParent`, completed-route reporting, `Transition.Context`, `trigger` as the `Router` requirement), `0003-public-api-surface-cleanup.md` (`ViewPresentationMode`, `NSView`/`NSViewController` embedding, unified item labels, `closePopoverInContextWindow`, Rx `Binder` and `completedRoutes`). APIs deprecated by 0002 and 0003 are slated for removal in 0.7.0; each proposal's 后续项 lists them.
