# 0003 - 公开 API 细节清理与 Rx 扩展对齐

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-03
- **最后更新**: 2026-12-03
- **所属愿景**: 无
- **关联提案**: [协调器核心抽象收敛](0002-core-abstraction-consolidation.md)——本提案在它之后落地：工厂沿用它的 `Transition.Context` 闭包写法，Rx 的完成流沿用它的观察入口与 `completedRoutes` 命名
- **实现分支 / PR**: `feature/public-api-surface-cleanup`（从 `feature/core-abstraction-consolidation` 切出）
- **配套文档**: 不另写文章：调用方的用法见 [`README.md`](../../README.md) 的「Choosing a sheet or a modal」「Reactive Extensions」与 Core Concepts 的工厂列表；维护约束见 [`CLAUDE.md`](../../CLAUDE.md) 的 Transition Factory Map 与 Rx bindings
- **网页版**: 同目录同名的 `.html`

## 摘要

清理一批不涉及架构的公开 API 问题，并让 Rx 扩展符合 RxCocoa 的惯例。具体是：把挂在 AppKit 类型上、本该是库内部细节的公开成员标废弃（`NSViewController.present(onRoot:…)` / `dismiss(toRoot:)`、`Container` 协议给每个 `NSView` 加的 `view` 属性）；用顶层的 `ViewPresentationMode`（struct 加静态成员）取代嵌在 `NSViewController` 里的 `PresentationMode` 枚举，顺带统一 popover 的参数标签与默认行为；`embed` / `transition(to:in:)` 改为接收 `NSView` 或 `NSViewController` 的两组重载；新增只关闭当前窗口 popover 的转场；统一 Tab 与 Split 转场的参数标签；废弃与 `route(_:on:)` 等价的 `route(on:to:)`；在文档里补一张 sheet 与模态写法的选择表。Rx 侧把 `rx.trigger()` 改为返回 `Binder`，让它在主线程上同步触发；给协调器的 `rx` 补上 `trigger`，修掉它遮住 `Router.rx` 的问题；`rx.didCompleteTransition()` 改名为属性 `rx.completedRoutes`。被替换的旧写法全部保留一个版本并标废弃。

## 动机

2026-12-03 的架构评审列出了这些问题，每条都附证据：

1. **库的内部细节以公开成员的形式挂在 AppKit 类型上。**
   - `NSViewController.present(onRoot:_:mode:options:completion:)` 与 `dismiss(toRoot:completion:)`（`Sources/CocoaCoordinator/Utils/NSViewController+Transition.swift:42`、`:57`）是公开的，会出现在使用方每个视图控制器的补全里；`options` 参数被明确忽略；第一个参数是 `Bool` 开关，第二个参数没有标签。下游用量为 0，它们只是转场工厂的实现细节。
   - `Container` 协议（`Protocols/Container.swift`）让每个 `NSView` 多出一个返回自身的 `view` 属性和一个 `containedViewController` 属性（`Container.swift:36`、`:40`）。它存在的唯一理由是让 `embed` / `transition(to:in:)` 同时接受视图和视图控制器，而两个重载就能做到。
2. **`NSViewController.PresentationMode` 的形状不利于演进。** 它是嵌在 AppKit 类命名空间里的封闭枚举（`NSViewController+Transition.swift:16`）：AppKit 将来若有同名嵌套类型就会冲突；枚举一旦加 case，使用方的 `switch` 就不再穷举。它的 `.asPopover(relativeToRect:ofView:preferredEdge:behavior:)` 与全局的 `.popover(_:relativeTo:of:preferredEdge:behavior:)` 标签不同，前者 `behavior` 必填、后者默认 `.transient`；`.animator(animator:)` 的标签与 case 名重复。
3. **只能一次关掉所有窗口的 popover。** `.closePopover()` 不依赖上下文，于是关掉所有窗口的 popover（`Transitions/Transition+Global.swift:54`）；`CLAUDE.md` 说「`PopoverRegistry.close(in:)` 可以只关一个窗口的」，但 `PopoverRegistry` 是 internal 类型（`Utils/PopoverRegistry.swift:14`），使用方调不到。
4. **同一件事有两种写法，标签风格不统一。**
   - `route(_:on:)` 与 `route(on:to:)` 完全等价（`Transitions/Transition+Init.swift:99`、`:115`）。
   - Tab 转场用 `select(index:)`、`remove(at:)`，Split 转场用 `removeItem(at:)`、`collapse(itemAt:)`、`expand(itemAt:)`（`Transition+TabView.swift`、`Transition+SplitView.swift`）。AppKit 两边都叫 item（`NSTabViewItem`、`NSSplitViewItem`）。
   - `multiple<C: Collection>` 用了单字母泛型参数（`Transition+Init.swift:84`），违反项目的命名规则。
5. **sheet 与模态有多条路，没有选择依据。** 把视图控制器显示成 sheet 有 `present(_:mode: .asSheet)`（AppKit 的视图控制器呈现，用 `.dismiss()` 关）和 `beginSheet(_: any ViewPresentable)`（包一个新窗口，用 `.endSheet` 关）两条路；模态窗口有 `.asModalWindow`、`beginModal`、`runModal` 三条。用错关闭方式不会报错，只是关不掉。
6. **Rx 扩展不合 RxCocoa 的惯例，且有一处用不了。**
   - `rx.trigger()` 返回 `AnyObserver`，内部经 `Task { @MainActor in }` 中转（`Sources/RxCocoaCoordinator/Router+Rx.swift:28`），所以每次触发都晚一轮主线程。RxCocoa 绑定 UI 的惯例是 `Binder`：已在主线程时同步执行。
   - `Coordinator` 上的 `rx`（返回 `ReactiveCoordinator`）与 `Router` 上的 `rx`（返回 `ReactiveRouter`）并存。对具体的协调器类型取 `rx`，类上的成员比协议扩展更具体，会选中 `ReactiveCoordinator`，而它没有 `trigger`。下游目前都是在 `any Router` 上调用，所以还没撞上。
   - `rx.didCompleteTransition()` 是方法，RxCocoa 的事件惯例是属性（如 `rx.didScroll`）。

## 前期调研

### 下游用法（2026-12-03 在本机 grep CodeOrganizer、StarLight、NeteaseCloudMusicUploader、RuntimeViewer、UXKitCoordinator）

| API | 用量 | 分布 |
|---|---|---|
| `mode: .asSheet` | 11 | CodeOrganizer 9、NeteaseCloudMusicUploader 1、RuntimeViewer 1 |
| `mode: .asPopover(...)` | 2 | CodeOrganizer 1、RuntimeViewer 1 |
| `.asModalWindow`、`.animator(animator:)`、对 `PresentationMode` 做 `switch` | 0 | |
| `present(onRoot:...)` / `dismiss(toRoot:)` | 0 | |
| `Container`、`embed`、`transition(to:in:)` | 0 | |
| `.select(index:)` | 5 | CodeOrganizer 2、RuntimeViewer 3 |
| `.remove(at:)`、`.collapse(itemAt:)`、`.expand(itemAt:)` | 0 | |
| `.route(on:to:)` | 5 | 全在 StarLight |
| `.closePopover()` | 0 | |
| `router.rx.trigger()` / `rx.trigger(route)` | 25 | 全部经 `emit(to:)` / `bind(to:)`，接收方都是 `any Router` |
| 对具体协调器调用 `.rx` | 0 | |
| `rx.didCompleteTransition()` | 0 | |
| 给协调器的 `rootViewController` 赋值 | 1 | CodeOrganizer 的 `RepositoryCoordinator` |

### RxSwift（6.10.2，本机构建目录里的 checkout）

- `Binder.init<Target: AnyObject>(_:scheduler:binding:)`（`RxSwift/Binder.swift:28`）弱持有 target，默认调度器是 `MainScheduler()`。
- `MainScheduler.scheduleInternal`（`RxSwift/Schedulers/MainScheduler.swift:58`）：当前在主线程、且没有排队中的任务时直接执行，否则 `DispatchQueue.main.async`。所以改用 `Binder` 后，从主线程发出的事件会同步触发路由。

### Swift 编译器的相关规则（本机 `/Volumes/SwiftProjects/swift-project/swift`）

- **同名的属性与无参方法互相冲突。** `lib/AST/Decl.cpp` 的 `swift::conflicting`：一个是复合名、一个不是时，只有当函数带参数才不冲突。所以无法在保留 `didCompleteTransition()` 方法的同时新增同名属性，属性只能另起名。
- **重载计分里只有空存在类型（`Any`）的转换有专门的分数**（`include/swift/Sema/Score.h` 的 `SK_EmptyExistentialConversion`）。`embed(_:in:)` 同时提供 `NSView` 重载与 `any Container` 重载时，传入 `NSView` 子类可能出现平局导致歧义，所以废弃的 `Container` 重载要加 `@_disfavoredOverload`。
- **访问器可以单独标 `@available`**（`test/attr/attr_availability.swift:953` 的 `@available(*, deprecated) set {}`）。本提案最终没有用到它（见被放弃的假设里关于 `rootViewController` 的一条）。

### 被证伪或放弃的假设

- **「Rx 扩展应该换成 RxSwift 的 `Reactive<Base>`」**：`Reactive<Base>` 的扩展要写 `where Base: Router`，而 `any Router<Route>` 这个存在类型不遵循 `Router`（带关联类型的协议不自我遵循）。下游 25 处调用全部发生在 `any Router` 上，换过去它们全部失效。保留 `ReactiveRouter`。
- **「把 `rx.didCompleteTransition()` 原名改成属性」**：与现有方法同名冲突（见上），改名为 `completedRoutes`，与关联提案的 `completedRoutes()` 对齐。
- **「`ViewCoordinator.rootViewController` 应与 `SceneCoordinator.rootWindowController` 一样改成 `let`」**：CodeOrganizer 依赖它的 setter，而可写本身并不导致错误（转场执行时才读它）。不改。
- **「给 `closePopover()` 加一个受窗口约束的同名重载」**：在 `SceneTransition` 上下文里更具体的重载会胜出，现有的 `.closePopover()` 会悄悄从「关全部」变成「只关本窗口」。改用新名字。
- **「`PresentationMode` 直接挪到顶层，名字不变」**：SwiftUI 有同名的 `PresentationMode`，同时 import 两者的文件里写类型名会歧义。

### 尚未验证（推测）

- 把 `base`（类型为 `any Router<Route>`）直接传给 `Binder.init<Target: AnyObject>`：类约束的存在类型应能满足 `AnyObject` 布局约束，`Target` 绑定为存在类型本身。若编译器不接受，就按 `Binder` 的同一做法手写一个 `ObserverType`（弱持有 router，经 `MainScheduler` 调度），返回类型改为 `some ObserverType`，调用方写法不变。（第 4 步）

## 提议方案

1. **AppKit 类型上的内部细节**：`NSViewController.present(onRoot:_:mode:options:completion:)` 与 `dismiss(toRoot:completion:)` 标废弃，库内改用两个 internal 的同功能方法。`Container` 协议及其在 `NSView`、`NSViewController` 上的遵循标废弃。
2. **`ViewPresentationMode`**：新增顶层 `struct ViewPresentationMode`，静态成员 `.sheet`、`.modalWindow`、`.popover(relativeTo:of:preferredEdge:behavior:)`（`behavior` 默认 `.transient`）、`.animator(_:)`。旧拼写 `.asSheet`、`.asModalWindow`、`.asPopover(relativeToRect:ofView:preferredEdge:behavior:)`、`.animator(animator:)` 作为废弃的静态成员保留在新类型上；`NSViewController.PresentationMode` 成为指向新类型的废弃 `typealias`。现有 13 处 `mode: .asSheet` / `.asPopover(...)` 照常编译，收到带 fix-it 的警告。
3. **`embed` / `transition(to:in:)` 的两组重载**：`in containerView: NSView` 与 `in containerViewController: NSViewController`，语义与现在一致（视图容器取其所属的视图控制器作父，取不到时退回转场上下文的视图控制器）。旧的 `in container: any Container` 重载标废弃并加 `@_disfavoredOverload`。
4. **`closePopoverInContextWindow()`**：放在 `Transition where WindowController: NSWindowController` 上，只关上下文窗口里由 `.popover(...)` 打开的那个 popover；`.closePopover()` 行为不变。
5. **标签与命名统一**：Tab 的 `select(index:)` → `selectItem(at:)`、`remove(at:)` → `removeItem(at:)`；Split 的 `collapse(itemAt:)` → `collapseItem(at:)`、`expand(itemAt:)` → `expandItem(at:)`；`route(on:to:)` 废弃并指向 `route(_:on:)`。旧名全部 `@available(*, deprecated, renamed:)`。`multiple` 的泛型参数 `C` 改名 `Transitions`（不影响调用方）。
6. **sheet 与模态的选择表**：写进 README，并在 `CLAUDE.md` 的工厂地图里引用。
7. **Rx**：`ReactiveRouter.trigger()` 返回 `Binder<Route>`、`trigger(_:)` 返回 `Binder<Void>`；`ReactiveCoordinator` 补上同样的两个方法（转给 `ReactiveRouter`）；新增 `ReactiveCoordinator.completedRoutes: Observable<Route>`，`didCompleteTransition()` 废弃并指向它。新增 `RxCocoaCoordinatorTests` 测试目标覆盖这些行为。

### 非目标

- 不删除任何旧 API，删除放在下一个版本。
- 不改 `ViewCoordinator.rootViewController` 的可写性（见被放弃的假设）。
- 不合并 sheet / 模态的多条路：它们的生命周期确实不同，只补选择依据。
- 不改 `.closePopover()`、`beginModal`、`runModal` 等全局转场的行为。
- 不动核心抽象（`CoordinatorNode`、`Router` 要求、`Transition.Context`），那是关联提案的范围。
- 不修 UXKitCoordinator。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Sources/CocoaCoordinator/Transitions/ViewPresentationMode.swift` · `ViewPresentationMode` | 新增 | struct 与四个静态成员；旧拼写作为废弃的静态成员 | 取代嵌套枚举，便于演进 | 1 |
| `Utils/NSViewController+Transition.swift` · `NSViewController.PresentationMode` | 修改 | 枚举改为指向 `ViewPresentationMode` 的废弃 `typealias` | 旧写法照常编译 | 1 |
| `Utils/NSViewController+Transition.swift` · `present(onRoot:...)`、`dismiss(toRoot:)` | 修改 | 标废弃，转给新的 internal 方法 `presentForTransition(_:mode:onRoot:completion:)`、`dismissForTransition(toRoot:completion:)` | 内部细节不该公开 | 1 |
| `Transitions/Transition+Init.swift` · `present`、`presentOnRoot`、`dismiss`、`dismissToRoot` | 修改 | 参数类型改为 `ViewPresentationMode`，内部改调 internal 方法 | 第 1、2 块 | 1 |
| `Protocols/ViewPresentable.swift` · `setRoot(for:)` | 修改 | 改调 internal 的 `dismissForTransition(toRoot:completion:)` | 避免库内废弃警告 | 1 |
| `Protocols/Container.swift` · `Container` 及两处遵循 | 修改 | 协议与遵循所在的扩展标废弃；视图向上找所属视图控制器的辅助方法改为 internal 的 `NSView.owningViewController` | 第 1、3 块 | 2 |
| `Transitions/Transition+Embed.swift` · `embed`、`transition(to:in:options:)` | 修改 | 新增 `NSView` 与 `NSViewController` 两组重载，共用一个私有实现；旧的 `any Container` 重载标废弃并加 `@_disfavoredOverload` | 第 3 块 | 2 |
| `Transitions/Transition+Window.swift` · `closePopoverInContextWindow()` | 新增 | 用上下文窗口调 `PopoverRegistry.shared.close(in:)` | 第 4 块 | 3 |
| `Transitions/Transition+TabView.swift` | 修改 | 新增 `selectItem(at:)`、`removeItem(at:)`；`select(index:)`、`remove(at:)` 标废弃 | 第 5 块 | 3 |
| `Transitions/Transition+SplitView.swift` | 修改 | 新增 `collapseItem(at:)`、`expandItem(at:)`；`collapse(itemAt:)`、`expand(itemAt:)` 标废弃 | 第 5 块 | 3 |
| `Transitions/Transition+Init.swift` · `route(on:to:)`、`multiple` | 修改 | `route(on:to:)` 标废弃；泛型参数 `C` 改名 `Transitions` | 第 5 块 | 3 |
| `Sources/RxCocoaCoordinator/Router+Rx.swift` | 修改 | `trigger()` / `trigger(_:)` 返回 `Binder`；`ReactiveCoordinator` 补 `trigger` 与 `completedRoutes`；`didCompleteTransition()` 标废弃 | 第 7 块 | 4 |
| `Package.swift` · `RxCocoaCoordinatorTests` | 新增 | 测试目标，依赖 `RxCocoaCoordinator` | Rx 的时序变化需要测试兜底 | 4 |
| `Tests/RxCocoaCoordinatorTests/RouterRxTests.swift` | 新增 | 见第 4 步的行为 | 同上 | 4 |
| `Tests/CocoaCoordinatorTests/CoordinatorTests.swift` | 修改 | 补第 1–3 步的行为测试；旧拼写的测试改用新名字，另留一条覆盖废弃转发 | 见落地步骤 | 1–3 |
| `README.md` | 修改 | 示例改用新拼写；新增 sheet 与模态的选择表；Reactive 一节说明 `Binder` 的同步时序与 `completedRoutes` | 对外文档 | 5 |
| `CLAUDE.md` | 修改 | 工厂地图更新（`ViewPresentationMode`、两组 `embed` 重载、新标签、`closePopoverInContextWindow()`）；`PopoverRegistry.close(in:)` 的说法改为指向新转场；Rx 一节更新 | 文档与代码同批 | 5 |

## 架构图

公开 API 的增删（`+` 新增，`~` 标废弃但保留，`-` 删除）：

```text
 CocoaCoordinator
 ├── + struct ViewPresentationMode
 │     + .sheet / .modalWindow / .popover(relativeTo:of:preferredEdge:behavior:) / .animator(_:)
 │     ~ .asSheet / .asModalWindow / .asPopover(relativeToRect:ofView:...) / .animator(animator:)
 ├── extension NSViewController
 │     ~ typealias PresentationMode = ViewPresentationMode
 │     ~ present(onRoot:_:mode:options:completion:)
 │     ~ dismiss(toRoot:completion:)
 ├── ~ protocol Container                         NSView.view, containedViewController
 └── extension Transition
       ├── + embed(_:in: NSView, replacing:)         + embed(_:in: NSViewController, replacing:)
       ├── + transition(to:in: NSView, options:)     + transition(to:in: NSViewController, options:)
       ├── ~ embed(_:in: any Container, ...)         ~ transition(to:in: any Container, ...)
       ├── + closePopoverInContextWindow()           where WindowController: NSWindowController
       ├── + selectItem(at:) / removeItem(at:)       ~ select(index:) / remove(at:)        (tab)
       ├── + collapseItem(at:) / expandItem(at:)     ~ collapse(itemAt:) / expand(itemAt:) (split)
       └── ~ route(on:to:)                           use route(_:on:)

 RxCocoaCoordinator
 ├── ReactiveRouter
 │     ~ trigger() -> AnyObserver<Route>        becomes  trigger() -> Binder<Route>
 │     ~ trigger(_:) -> AnyObserver<Void>       becomes  trigger(_:) -> Binder<Void>
 └── ReactiveCoordinator
       + trigger() / trigger(_:)                forwards to ReactiveRouter
       + completedRoutes: Observable<Route>
       ~ didCompleteTransition()                use completedRoutes
```

Rx 触发的时序变化：

```text
 before:  signal.emit(to: router.rx.trigger())
          └── AnyObserver.on(.next(route))
              └── Task { @MainActor in router.trigger(route) }   one main-actor turn later

 after:   signal.emit(to: router.rx.trigger())
          └── Binder.on(.next(route))
              └── MainScheduler.schedule
                  ├── on main thread, nothing queued ──► router.trigger(route)   synchronous
                  └── otherwise ─────────────────────► DispatchQueue.main.async
```

## 详细设计

### `ViewPresentationMode`

```swift
///
/// How `present(_:mode:)` and `presentOnRoot(_:mode:)` show a view controller.
///
@MainActor
public struct ViewPresentationMode {
    enum Kind {
        case sheet
        case modalWindow
        case popover(positioningRect: NSRect, positioningView: NSView, preferredEdge: NSRectEdge, behavior: NSPopover.Behavior)
        case animator(any NSViewControllerPresentationAnimator)
    }

    let kind: Kind

    /// As a sheet on the presenting view controller's window (`presentAsSheet(_:)`).
    /// Dismiss with `.dismiss()`.
    public static var sheet: Self { Self(kind: .sheet) }

    /// In a separate modal window (`presentAsModalWindow(_:)`). Dismiss with `.dismiss()`.
    public static var modalWindow: Self { Self(kind: .modalWindow) }

    /// In a popover anchored to `positioningView`
    /// (`present(_:asPopoverRelativeTo:of:preferredEdge:behavior:)`).
    public static func popover(
        relativeTo positioningRect: NSRect,
        of positioningView: NSView,
        preferredEdge: NSRectEdge,
        behavior: NSPopover.Behavior = .transient
    ) -> Self

    /// With a custom animator (`present(_:animator:)`).
    public static func animator(_ animator: any NSViewControllerPresentationAnimator) -> Self

    @available(*, deprecated, renamed: "sheet")
    public static var asSheet: Self { .sheet }

    @available(*, deprecated, renamed: "modalWindow")
    public static var asModalWindow: Self { .modalWindow }

    @available(*, deprecated, renamed: "popover(relativeTo:of:preferredEdge:behavior:)")
    public static func asPopover(relativeToRect positioningRect: NSRect, ofView positioningView: NSView, preferredEdge: NSRectEdge, behavior: NSPopover.Behavior) -> Self

    @available(*, deprecated, renamed: "animator(_:)")
    public static func animator(animator: any NSViewControllerPresentationAnimator) -> Self
}

extension NSViewController {
    @available(*, deprecated, renamed: "ViewPresentationMode")
    public typealias PresentationMode = ViewPresentationMode
}
```

- 选 struct 而不是顶层枚举：呈现方式会随 AppKit 增加，静态成员可以无破坏地加，枚举加 case 会让使用方的 `switch` 不再穷举。内部仍用一个 internal 枚举承载分派。
- 名字不用 `PresentationMode`：SwiftUI 有同名类型；也不叫 `…Style`，因为参数标签是 `mode:`，保持一致。
- `present` / `presentOnRoot` 的 `mode:` 参数类型改为 `ViewPresentationMode`；因为旧名是 `typealias`，类型其实没变。
- 文档注释里的「Use `Transition.transition(to:in:options:)` for container-internal swaps」照搬到新类型上，`CLAUDE.md` 里「不要把 `NSViewController.transition(from:to:)` 加回 `PresentationMode`」的规则改指 `ViewPresentationMode`。

### `present(onRoot:)` / `dismiss(toRoot:)`

```swift
extension NSViewController {
    @available(*, deprecated, message: "An implementation detail of the present and presentOnRoot transitions; use those transitions instead.")
    public func present(onRoot: Bool, _ viewController: NSViewController, mode: ViewPresentationMode, options transitionOptions: CocoaCoordinator.TransitionOptions = .default, completion: PresentationHandler?)

    @available(*, deprecated, message: "An implementation detail of the dismiss and dismissToRoot transitions; use those transitions instead.")
    public func dismiss(toRoot: Bool, completion: PresentationHandler?)

    func presentForTransition(_ viewController: NSViewController, mode: ViewPresentationMode, onRoot: Bool, completion: () -> Void)
    func dismissForTransition(toRoot: Bool, completion: () -> Void)
}
```

废弃的两个方法转给 internal 版本。internal 版本去掉了被忽略的 `options` 参数。

### `embed` / `transition(to:in:)`

```swift
extension Transition where ViewController: NSViewController {
    public static func embed(_ presentable: any ViewPresentable, in containerView: NSView, replacing: Bool = true) -> Self
    public static func embed(_ presentable: any ViewPresentable, in containerViewController: NSViewController, replacing: Bool = true) -> Self

    public static func transition(to presentable: any ViewPresentable, in containerView: NSView, options viewTransitionOptions: NSViewController.TransitionOptions = []) -> Self
    public static func transition(to presentable: any ViewPresentable, in containerViewController: NSViewController, options viewTransitionOptions: NSViewController.TransitionOptions = []) -> Self

    @available(*, deprecated, message: "Pass the NSView or NSViewController directly.")
    @_disfavoredOverload
    public static func embed(_ presentable: any ViewPresentable, in container: any Container, replacing: Bool = true) -> Self

    @available(*, deprecated, message: "Pass the NSView or NSViewController directly.")
    @_disfavoredOverload
    public static func transition(to presentable: any ViewPresentable, in container: any Container, options viewTransitionOptions: NSViewController.TransitionOptions = []) -> Self
}

extension NSView {
    /// The view controller that contains this view, found by walking the responder
    /// chain up to, and not past, the window.
    var owningViewController: NSViewController?
}
```

- 四个新重载共用两个私有实现，参数是「容器视图」与「作父的视图控制器（可选）」：视图容器的父取 `containerView.owningViewController`，视图控制器容器的父就是它自己、容器视图是它的 `view`；父取不到时退回转场上下文的 `viewController`，与现在一致。
- `Container` 协议加 `@available(*, deprecated, message: "Pass the NSView or NSViewController to embed(_:in:replacing:) or transition(to:in:options:) directly.")`；两处遵循写成 `@available(*, deprecated) extension NSView: Container { … }`，扩展里的 `view` 与 `containedViewController` 随之废弃，库自身不产生警告。

### `closePopoverInContextWindow()`

```swift
extension Transition where WindowController: NSWindowController {
    ///
    /// Closes the popover that `.popover(_:relativeTo:of:preferredEdge:behavior:)`
    /// opened in the context window, leaving other windows' popovers open.
    ///
    /// Does nothing if the context window is not loaded or shows no such popover.
    ///
    public static func closePopoverInContextWindow() -> Self
}
```

实现读 `context.windowController?.windowIfLoaded`，不强制加载窗口。

### Tab / Split / `route`

```swift
extension Transition where ViewController: NSTabViewController {
    public static func selectItem(at tabIndex: Int) -> Self
    public static func removeItem(at tabIndex: Int) -> Self

    @available(*, deprecated, renamed: "selectItem(at:)")
    public static func select(index: Int) -> Self
    @available(*, deprecated, renamed: "removeItem(at:)")
    public static func remove(at tabIndex: Int) -> Self
}

extension Transition where ViewController: NSSplitViewController {
    public static func collapseItem(at itemIndex: Int) -> Self
    public static func expandItem(at itemIndex: Int) -> Self

    @available(*, deprecated, renamed: "collapseItem(at:)")
    public static func collapse(itemAt itemIndex: Int) -> Self
    @available(*, deprecated, renamed: "expandItem(at:)")
    public static func expand(itemAt itemIndex: Int) -> Self
}

extension Transition {
    @available(*, deprecated, renamed: "route(_:on:)")
    public static func route<RoutedCoordinator: Coordinating>(on coordinator: RoutedCoordinator, to route: RoutedCoordinator.Route) -> Self

    public static func multiple<Transitions: Collection>(_ transitions: Transitions) -> Self where Transitions.Element == Transition
}
```

`selectItem(at:)` 与现在的 `select(index:)` 行为一致：索引越界时 AppKit 怎么处理就怎么处理，本提案不加检查（Tab 的 `removeItem(at:)` 与 `insert` 已有的越界检查照旧）。

### sheet 与模态的选择表（写进 README）

| 想要 | 用 | 关闭 | 完成时机 |
|---|---|---|---|
| 视图控制器作 sheet，由 AppKit 记录呈现关系 | `.present(viewController, mode: .sheet)` | `.dismiss()` | 立即 |
| 视图控制器包进新窗口作 sheet，要拿到 `ModalResponse` | `.beginSheet(viewPresentable, onEnd:)` | `.endSheet(response:)` | 立即；`onEnd` 在关闭时 |
| 窗口控制器作 sheet | `.beginSheet(windowPresentable, onEnd:)` | `.endSheet(response:)` 或 `.endSheet(windowPresentable)` | 立即；`onEnd` 在关闭时 |
| 视图控制器作独立模态窗口，不阻塞 | `.present(viewController, mode: .modalWindow)` 或 `.beginModal(_:)` | `.dismiss()` / `.endModal()` | 立即 |
| 阻塞直到用户作答 | `.runModal(_:onEnd:)` | `.stopModal()` / `.stopModal(withCode:)` / `.abortModal()` | 模态结束后 |
| 提问属于某个窗口 / 不属于任何窗口 | `.beginSheet(alert, onEnd:)` / `.runModal(alert, onEnd:)` | 用户点按钮 | 立即 / 作答后 |

`.present(…, mode: .modalWindow)` 与 `.beginModal(_:)` 的差别也写进表注：前者依附于呈现它的视图控制器，后者是不依赖上下文的全局会话，可以在 `AppTransition` 上用。

### Rx

```swift
extension ReactiveRouter {
    /// A binder that triggers every route it receives. On the main thread it
    /// triggers synchronously; from other threads it hops to the main queue.
    public func trigger() -> Binder<Route> {
        Self.makeBinder(targeting: base) { targetRouter, route in
            targetRouter.trigger(route)
        }
    }

    /// A binder that triggers `route` on every event it receives.
    public func trigger(_ route: Route) -> Binder<Void>

    /// `Binder` needs its target as a concrete class type, and `any Router<Route>` is
    /// not one. Passing `base` here opens the existential.
    private static func makeBinder<ConcreteRouter: Router, Value>(
        targeting router: ConcreteRouter,
        binding: @escaping @MainActor (ConcreteRouter, Value) -> Void
    ) -> Binder<Value> where ConcreteRouter.Route == Route {
        Binder(router) { targetRouter, value in
            MainActor.assumeIsolated {
                binding(targetRouter, value)
            }
        }
    }
}

extension ReactiveCoordinator {
    public func trigger() -> Binder<Route> { ReactiveRouter(base).trigger() }
    public func trigger(_ route: Route) -> Binder<Void> { ReactiveRouter(base).trigger(route) }

    /// The routes this coordinator finishes, after `completeTransition(for:)` runs,
    /// whether or not an override of it calls `super`.
    public var completedRoutes: Observable<Route>

    @available(*, deprecated, renamed: "completedRoutes")
    public func didCompleteTransition() -> Observable<Route> { completedRoutes }
}
```

- `MainActor.assumeIsolated` 成立的依据是 `Binder` 的默认调度器保证在主线程执行 binding。
- 返回类型从 `AnyObserver` 改为 `Binder`：`emit(to:)` 与 `bind(to:)` 都接受任意 `ObserverType`，下游 25 处调用写法不变。
- `completedRoutes` 读关联提案建好的 relay（经 `package` 观察者注册接入），只改名与暴露方式。

## 替代方案考量

- **换成 RxSwift 的 `Reactive<Base>`**：`any Router<Route>` 不遵循 `Router`，下游 25 处全部失效（见被证伪的假设）。
- **Rx 的 `trigger` 保持 `Task` 中转**：时序不变，但与 RxCocoa 其他 UI 绑定不一致，按钮点击到转场开始之间多一轮主线程。用户选择改用 `Binder`。
- **把 `rx.didCompleteTransition` 原名改成属性**：与现有方法冲突，编译不过。
- **`present(onRoot:)` / `dismiss(toRoot:)` 直接降为 internal**：下游用量为 0，可以直接改；但用户定的规则是旧 API 一律保留一个版本并标废弃。
- **`PresentationMode` 挪到顶层并保留枚举**：仍不能无破坏地加 case；名字与 SwiftUI 冲突。
- **`Container` 保留，只把 `view` 改名**：协议本身的唯一用途就是两种参数合一，重载更直接，也不往 AppKit 类型上挂成员。
- **`closePopover()` 加受约束的同名重载**：会悄悄改变现有调用的行为。
- **合并 sheet / 模态的多条路**：它们的生命周期与关闭方式确实不同（AppKit 视图控制器呈现、窗口 sheet、模态会话、阻塞模态循环），合并会丢能力；缺的只是选择依据。

## 影响

### 源码兼容性（source compatibility）

**下游实际用到的写法全部只收到废弃警告**，带 `renamed:` 的都有 fix-it：

```swift
// before
return .presentOnRoot(viewController, mode: .asSheet)
return .present(viewController, mode: .asPopover(relativeToRect: view.bounds, ofView: view, preferredEdge: .maxY, behavior: .transient))
return .select(index: 0)
return .route(on: mainCoordinator, to: .present)
// after
return .presentOnRoot(viewController, mode: .sheet)
return .present(viewController, mode: .popover(relativeTo: view.bounds, of: view, preferredEdge: .maxY))
return .selectItem(at: 0)
return .route(.present, on: mainCoordinator)
```

真正的破坏（下游用量均为 0）：

- 对 `NSViewController.PresentationMode` 做 `switch` / `if case` 的代码：它不再是枚举。
- 把 `rx.trigger()` 的返回值存进 `AnyObserver` 类型变量的代码：返回类型改为 `Binder`。

行为变化：`rx.trigger()` 在主线程上改为同步触发。下游 25 处绑定里，若有代码依赖「触发晚一轮」（例如在同一个事件处理里先 `emit` 路由、再修改该路由要读的状态），顺序会变。迁移时逐处检查。

### ABI 兼容性（条件项）

不适用 —— 本库以 SPM 源码分发，使用方每次重新编译。

### 下游影响

- CodeOrganizer：11 处 `.asSheet` / `.asPopover`、2 处 `select(index:)`、17 处 `rx.trigger` 的时序变化。
- StarLight：5 处 `route(on:to:)`。
- NeteaseCloudMusicUploader：1 处 `.asSheet`、2 处 `rx.trigger`。
- RuntimeViewer：1 处 `.asSheet`、1 处 `.asPopover`、3 处 `select(index:)`、6 处 `rx.trigger`。
- UXKitCoordinator：不受本提案影响。

### 文档与示例

- `README.md`：Core Concepts 里的工厂列表改用新名字；新增 sheet 与模态的选择表；Reactive Extensions 一节写明 `Binder` 的同步时序、`coordinator.rx.trigger()` 可用、`completedRoutes`。
- `CLAUDE.md`：Transition Factory Map（`Transition+Init` 的 `ViewPresentationMode`、`Transition+Embed` 的两组重载、`Transition+TabView` / `Transition+SplitView` 的新名字、`Transition+Window` 的 `closePopoverInContextWindow()`、`Transition+Global` 里关于 `PopoverRegistry.close(in:)` 的说法）、Rx bindings 一节。

## API 演进与废弃策略

- 所有被替代的写法保留一个版本并标 `@available(*, deprecated, ...)`，能用 `renamed:` 的都用。
- 0.6.0 标废弃，0.7.0 删除，与关联提案同一节奏。
- 库仍在 0.x，次版本号即可，不需要跳到 1.0。

## 落地步骤

前提：关联提案已经落地（工厂用 `Transition.Context` 写法，Rx 的 relay 已接入观察者注册）。每一步都要在普通配置与 `--traits StateRestoration` 下构建并测试通过，库的构建零警告。

1. **`ViewPresentationMode` 与 internal 的呈现 / 关闭方法**（已完成）—— 改动地图里 `ViewPresentationMode`、`NSViewController+Transition.swift` 两行、`Transition+Init.swift` 的四个工厂、`setRoot(for:)`
   - 行为：`testAnimatorModePresentsFromTheMostRecentlyPresentedViewController`
   - 行为：`testPresentOnRootPresentsFromTheRootEvenWhenItAlreadyPresents`
   - 行为：`testDeprecatedPresentationSpellingsStillPresent`（旧类型名、旧 `.animator(animator:)` 拼写与废弃的 `present(onRoot:)`）
   - 行为：`testDismissToRootDismissesAllPresentedViewControllers` 与 `testDismissTargetsTheMostRecentlyPresentedViewController` 改经 `dismissToRoot()` / `dismiss()` 转场验证，不再直接调用废弃方法
2. **`embed` / `transition(to:in:)` 的两组重载**（已完成）—— 改动地图里 `Container.swift`、`Transition+Embed.swift`
   - 行为：`testEmbedInViewUsesTheViewsOwningViewControllerAsParent`（容器是 `NSStackView`，顺带确认 `NSView` 子类不与废弃重载产生歧义）
   - 行为：`testEmbedInViewStopsLookingForAnOwnerAtTheWindow`（同时覆盖「找不到所属视图控制器时退回上下文」）
   - 行为：`testDeprecatedContainerOverloadStillEmbeds`
   - 行为：现有的 `testEmbedReplacesAndRemoveEmbeddedCleansUp`、`testTransitionToSwapsTheEmbeddedChild`、`testTransitionToFallsBackToEmbedOnAnEmptyContainer` 改走 `NSViewController` 重载后照常通过
3. **标签统一、`route(on:to:)`、`closePopoverInContextWindow()`**（已完成）—— 改动地图里 `Transition+TabView.swift`、`Transition+SplitView.swift`、`Transition+Init.swift` 的 `route` 与 `multiple`、`Transition+Window.swift`
   - 行为：`testSelectItemSelectsTheTabAtIndex`
   - 行为：`testRemoveItemRemovesTheTabAtIndex`
   - 行为：`testCollapseWithAnimatedFalseIsSynchronous` 改用 `collapseItem(at:)` / `expandItem(at:)` 后照常通过
   - 行为：`testDeprecatedItemNamesStillWork`（`select(index:)`、`remove(at:)`、`collapse(itemAt:)`、`expand(itemAt:)`、`route(on:to:)`）
   - 行为：`testClosePopoverInContextWindowLeavesOtherWindowsPopoverOpen`（本机有窗口服务，实际运行并通过）
4. **Rx**（已完成）—— 改动地图里 `Router+Rx.swift`、`Package.swift` 的测试目标、`RouterRxTests.swift`
   - 行为：`testTriggerBinderTriggersSynchronouslyOnTheMainThread`
   - 行为：`testTriggerBinderHopsToTheMainThreadFromABackgroundThread`
   - 行为：`testFixedRouteTriggerBinderTriggersItsRouteOnEveryEvent`
   - 行为：`testCoordinatorRxTriggerTriggersTheRoute`
   - 行为：`testCompletedRoutesEmitsWhenTheCompleteTransitionOverrideSkipsSuper`
   - 行为：`testEverySubscriberToCompletedRoutesSeesEachRouteOnce`
   - 行为：`testDeprecatedDidCompleteTransitionStillEmits`
   - 检查点：「尚未验证」那条推测不成立，按决策日志里的写法实现，返回类型仍是 `Binder`。
5. **文档**（已完成）—— 改动地图里 `README.md`、`CLAUDE.md`
   - 行为：README 里的示例与选择表对照新 API 编译（人工核对）。

**收尾时必须判断两件事**（判断结果写进决策日志，不允许沉默跳过）：

- **要不要配套专题文章** —— sheet 与模态的选择表是「从签名看不出来」的调用方契约，写进 README；不另立文章，落地时再确认。
- **有没有引入新术语** —— 「上下文窗口」（context window）已在注释里使用，若项目届时建术语表就登记。

## 后续项

- **0.7.0 删除本提案废弃的写法。** `NSViewController.PresentationMode` 与 `.asSheet` / `.asModalWindow` / `.asPopover(...)` / `.animator(animator:)`、`NSViewController.present(onRoot:…)` / `dismiss(toRoot:)`、`Container` 及其 `any Container` 重载、`select(index:)` / `remove(at:)` / `collapse(itemAt:)` / `expand(itemAt:)`、`route(on:to:)`、`rx.didCompleteTransition()`。
- **修 `testGlobalPopoverShowsAndCloses`。** 它判断的是「内容视图离开窗口」，在本机两种配置下都稳定失败；改看 popover 窗口是否可见（`testClosePopoverInContextWindowLeavesOtherWindowsPopoverOpen` 的做法）。
- **下游迁移。** CodeOrganizer 11 处 `.asSheet` / `.asPopover`、2 处 `select(index:)`；StarLight 5 处 `route(on:to:)`；NeteaseCloudMusicUploader 1 处 `.asSheet`；RuntimeViewer 1 处 `.asSheet`、1 处 `.asPopover`、3 处 `select(index:)`。25 处 `rx.trigger` 绑定在主线程上改为同步触发，迁移时逐处确认没有依赖「晚一轮」的写法。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-03 | Created as Draft | 架构评审列出一批公开 API 细节问题与 Rx 扩展的问题；用户决定全部处理，旧写法保留并标废弃 |
| 2026-12-03 | Rx 的 `trigger` 改用 `Binder` | 与 RxCocoa 其他 UI 绑定一致，主线程上同步触发；用户批准 |
| 2026-12-03 | 不换成 `Reactive<Base>` | `any Router<Route>` 不遵循 `Router`，下游 25 处调用会失效；撤回评审里的这条建议 |
| 2026-12-03 | Rx 完成流改名为 `completedRoutes` | 与现有方法同名的属性无法共存；名字与关联提案的 `completedRoutes()` 对齐 |
| 2026-12-03 | 不改 `rootViewController` 的可写性 | CodeOrganizer 依赖它的 setter，可写本身不导致错误；撤回评审里的这条建议 |
| 2026-12-03 | 单窗口关闭 popover 用新名字 `closePopoverInContextWindow()` | 同名的受约束重载会悄悄改变现有 `.closePopover()` 调用的行为 |
| 2026-12-03 | 用户批准，排在关联提案之后实现 | 状态改为 Accepted；依赖关联提案的 `Transition.Context` 与完成观察入口，所以从它的功能分支切出 |
| 2026-12-03 | 开始实现 | 状态改为 In Progress，分支从 `feature/core-abstraction-consolidation` 切出 |
| 2026-12-03 | 测试沿用现有 XCTest 写法，「popover 默认 `.transient`」不单独测试 | 与关联提案相同，新测试照 `test` 前缀命名、行为名改成实际测试名。`present(_:asPopoverRelativeTo:…)` 创建的 `NSPopover` 拿不到，默认值只能从签名上看出，改为测试呈现的来源（最近呈现者 / 根）与旧拼写的转发 |
| 2026-12-03 | 四个新重载经两个私有实现、以闭包读取容器 | 保持旧实现「执行转场时才读取容器的视图与所属视图控制器」的时机，创建转场时不会提前加载容器视图控制器的视图；废弃的 `Container` 重载也复用同一实现。原先 `Container.swift` 里递归的查找改写成 `NSView.owningViewController` 的循环，语义不变 |
| 2026-12-03 | 判断 popover 是否关闭改看它的窗口是否可见 | 新测试等待被关 popover 的窗口离开屏幕，稳定通过；基线上一直失败的 `testGlobalPopoverShowsAndCloses` 判断的是「内容视图离开窗口」，很可能是同一处判据问题。它不属于本提案，留作后续单独修 |
| 2026-12-03 | `Binder` 经泛型辅助函数打开存在类型 | 实测 `Binder(base)` 编译失败：「initializer 'init(_:scheduler:binding:)' requires that 'any Router<Route>' be a class type」，「尚未验证」里的推测不成立。没有退到备选的手写 `ObserverType`，而是把 `base` 传给 `makeBinder<ConcreteRouter: Router, Value>(targeting:binding:) where ConcreteRouter.Route == Route`，由编译器打开存在类型，返回类型仍是 `Binder` |
| 2026-12-03 | Rx 完成流的关联对象改用固定地址的 key | 原实现用 `#function` 字符串作 key，字符串到指针的隐式转换不保证每次得到同一地址，可能每次访问都新建一个 relay 并重复注册观察者。这段代码本就要重写，改成文件级 `UInt8` 的地址，`testEverySubscriberToCompletedRoutesSeesEachRouteOnce` 覆盖 |
| 2026-12-03 | Rx 测试文件 `@preconcurrency import RxSwift` | 消除 RxSwift 类型带来的 Sendable 警告，测试目标零新增警告 |
| 2026-12-03 | 收尾判断：不另写使用指南或实现说明 | sheet 与模态的选择表写进 README 的「Choosing a sheet or a modal」，`Binder` 的时序、存在类型的打开方式与 `Container` 的废弃写进 README 与 `CLAUDE.md`，篇幅不足以单独成文；「上下文窗口」只在注释与文档里使用，项目没有术语表，不登记 |
| 2026-12-03 | 实现完成，待用户看过后收尾 | 五步全部完成；两种配置下除基线已有的 `testGlobalPopoverShowsAndCloses` 外全部通过（新增的 `RxCocoaCoordinatorTests` 7 个测试全部通过），库与 RxCocoaCoordinator 构建零警告 |
| 2026-12-03 | 落地为 0003，状态改为 Implemented | 用户看过后正式收尾，与关联提案同批落地、排在它之后。未做的事记入「后续项」；配套文档不另写，登记在头部「配套文档」 |
