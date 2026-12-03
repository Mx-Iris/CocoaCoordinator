# 0002 - 协调器核心抽象收敛

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-12-03
- **最后更新**: 2026-12-03
- **所属愿景**: 无
- **关联提案**: [公开 API 细节清理与 Rx 扩展对齐](0003-public-api-surface-cleanup.md)——在本提案之后落地，Rx 的完成流沿用本提案的观察入口与命名
- **实现分支 / PR**: `feature/core-abstraction-consolidation`
- **配套文档**: 不另写文章：调用方的用法见 [`README.md`](../../README.md) 的「Lifecycle guarantees」「Custom transitions」与 `triggerAndWait` / `completedRoutes()` 示例；维护约束见 [`CLAUDE.md`](../../CLAUDE.md) 的 Key Invariants（Child lifecycle、Window-close pruning、Child detachment、Completed-route reporting）
- **网页版**: 同目录同名的 `.html`

## 摘要

把协调器的几块核心抽象收紧，让库自己的不变量由类型保证，而不是靠使用方守约定。共五件事：一、新增非泛型基类 `CoordinatorNode`，由它持有 `parent` / `children` 并负责所有摘除路径，`Coordinating` 加上「必须是 `CoordinatorNode` 子类」的父类约束，`registerParent` / `unregisterParent` 标废弃；二、「能不能从父节点摘掉」从协议扩展里的类型判断改成基类上的 `open var isRemovableFromParent`，`ViewCoordinator`、`SceneCoordinator` 各自覆盖，app 的子类也能覆盖；三、路由完成的通知不再经过可覆盖的 `completeTransition(for:)`，子类不调 `super` 也不会让观察者断流，并新增不依赖 Rx 的 `completedRoutes() -> AsyncStream<Route>`；四、转场闭包改为接收一个 `Transition.Context` 和非可选的 completion，旧的四参数闭包保留并标废弃；五、`Router` 的协议要求改为 `trigger(_:with:completion:)`，`contextTrigger` 标废弃，新增 `async` 的 `triggerAndWait(_:with:)`，`TransitionPerformer` 标废弃。所有被替换的公开 API 都保留一个版本并标 `deprecated`，不改变任何转场的时序。

## 动机

2026-12-03 的架构评审在协调器核心找到五处结构问题。它们的共同点是：库的规则写在注释和 `CLAUDE.md` 里，类型系统却允许使用方（甚至库自己的子类）悄悄违反。

1. **摘除判断靠类型判断，无法覆盖。** 转场结束后，父协调器用 `Coordinating.canBeRemovedAsChild()`（`Sources/CocoaCoordinator/Coordinators/Coordinator.swift:158`）决定子协调器去留。它在协议扩展里用 `as? any ViewPresentable` / `as? any WindowPresentable` 分派到另外两个同名扩展方法（`Protocols/ViewPresentable.swift:45`、`Protocols/WindowPresentable.swift:17`）。三个同名方法挂在三个协议上，`SceneCoordinator.rootWindowWillClose()` 只能先把 `self` 转成 `any WindowPresentable` 来消歧义（`Coordinators/SceneCoordinator.swift:138`）；状态恢复的「暂不摘除」也用 `#if StateRestoration` 塞进这个通用扩展。更实际的问题是 app 无法参与：`CLAUDE.md` 写明「为复用而隐藏的窗口算可移除，其所有者必须自行持有协调器」，NSDocument 窗口的设计笔记（`docs/StateRestorationAndDocumentPlan.md` 第二节）也担心窗口关闭剪枝与文档关闭审批冲突——这些场景都只能靠覆盖 `rootWindowWillClose()` 整个关掉剪枝，没有「这个协调器我要留着」的表达方式。

2. **`completeTransition(for:)` 既是钩子又是通知。** 它是 `open` 的子类钩子，默认实现顺带调用 `package var didCompleteTransition` 闭包（`Coordinator.swift:9`、`:127`），而 RxCocoaCoordinator 的 `rx.didCompleteTransition()` 就挂在这个闭包上（`Sources/RxCocoaCoordinator/Router+Rx.swift`）。子类覆盖它却不调 `super`，Rx 流就静默断掉。这不是假设：下游 5 个项目里 `completeTransition(for:)` 被覆盖 10 处，只有 StarLight 的 `LoginCoordinator` 一处调了 `super`。状态恢复已经因为同一个原因不敢把 `invalidateRestorableState()` 放进 `completeTransition(for:)`（`CLAUDE.md` 的状态恢复不变量）。同时下游有不用 Rx 的观察需求：NeteaseCloudMusicUploader 覆盖 `completeTransition(for:)` 只为把完成事件转发给 delegate。

3. **树的写操作是公开的协议要求。** `Coordinating` 要求 `registerParent(_:)` 和 `unregisterParent()`（`Coordinators/Coordinating.swift:17`、`:27`），注释却写「内部使用，不要直接调」；`unregisterParent()` 还有一个空的默认实现（`Coordinating.swift:35`），理由是「让已有的遵循者继续编译」。外部遵循者如果没实现它，`detach(_:)` 就清不掉 parent，正好违反 `CLAUDE.md` 的「Child detachment」不变量，而编译器一声不吭。实际上 `Coordinating` 只有 `Coordinator` 一个遵循者，下游也没有自定义遵循者。

4. **转场闭包的签名无法演进。** `Transition.PerformClosure`（`Transitions/Transition.swift:5`）是四个位置参数的公开类型，UXKitCoordinator 用它写了 5 个工厂；以后给转场加任何上下文都是破坏性改动。completion 是 Optional，可 `Transition.perform` 总是传一个非空的 `CompletionGuard` 包装（`Transition.swift:28`），每个工厂因此都写 `completion?()`。「目标视图控制器要在执行时惰性解析」这条规则靠一个静态函数 `resolveViewController(_:windowController:)`（`Transitions/Transition+Init.swift:9`）在二十多个工厂里重复调用来维持。

5. **`Router` 唯一的要求是最冷门的那个。** 协议要求是 `contextTrigger(_:with:completion:)`（`Routers/Router.swift:11`），完成回调交回一个 `any TransitionContext`。库内部除了转发（`Routers/RedirectionRouter.swift:70`）没人读它；下游 RuntimeViewer 的两个自定义 `Router`（`DocumentState.swift` 里的选择路由器、`ExportingCompletionViewController.swift` 里的 `MockRouter`）为了调用 completion，分别硬造了一个 `EmptyRouteTransitionContext` 和一个 `AppTransition.none()`。便捷重载里 `trigger(_:)` 与 `trigger(_:completion: = nil)` 互相重叠。没有 `async` 写法，而下游已有多处在 `Task { }` 里调用 `trigger`。

## 前期调研

### 现状代码

- **剪枝**：`Coordinator.removeChildrenIfNeeded()`（`Coordinator.swift:80`）对每个子协调器调 `canBeRemovedAsChild()`；视图侧判据是 `presentingViewController` / `presentedViewControllers` / `parent` / `viewIfLoaded?.window`（`ViewPresentable.swift:58`），窗口侧是 `windowIfLoaded` 上的 `isVisible || isMiniaturized || sheetParent != nil`（`WindowPresentable.swift:39`），两者都不强制加载视图或窗口。纯 `Coordinator`（既非视图也非窗口）返回 `false`，永不被剪。状态恢复期间由 `SceneRestorationParticipant.isAwaitingRestorationCompletion` 挡住（`Coordinator.swift:162`）。
- **关窗剪枝**：`SceneCoordinator` 监听所有窗口的 `willCloseNotification`，按 `windowIfLoaded` 身份匹配，推迟一轮主线程后调 `removeChildrenIfNeeded()`，再用窗口侧判据决定是否 `removeFromParent()`（`SceneCoordinator.swift:129`）。
- **完成通知**：`Coordinator.contextTrigger` 在转场完成后先调调用方 completion，再调 `completeTransition(for:)`（`Coordinator.swift:107`）；`init(initialRoute:)` 和 `Transition.route(_:on:)`（`Transition+Init.swift:99`）也调 `completeTransition(for:)`。Rx 用关联对象存一个 `PublishRelay`，把它串进 `didCompleteTransition` 闭包。
- **转场执行**：`Transition` 存一个 `PerformClosure`，`perform(on:in:with:completion:)` 用 `CompletionGuard` 包装 completion 后调用它；`.multiple` 把原始的 `windowController` / `viewController` 逐步传给每一段，惰性回退依赖每段自己调 `resolveViewController`。
- **树**：`addChild` 先查重（`===`），再 `registerParent`；所有摘除路径汇入私有的 `detach(_:)`：先清子树，再 `unregisterParent()`（`Coordinator.swift:97`）。

### 下游用法（2026-12-03 在本机 grep CodeOrganizer、StarLight、NeteaseCloudMusicUploader、RuntimeViewer、UXKitCoordinator）

| API | 用量 | 说明 |
|---|---|---|
| 自定义 `Coordinating` 遵循者 | 0 | 加父类约束不影响任何下游 |
| `registerParent` / `unregisterParent` | 0 | |
| 自定义 `Router` 遵循者 | 2 | 都在 RuntimeViewer，都只实现 `contextTrigger` |
| `contextTrigger(...)` 调用 | 30+ | 全在 RuntimeViewer，都在具体的协调器子类上调用 |
| `completeTransition(for:)` 覆盖 | 10 | 只有 1 处调 `super` |
| `rx.didCompleteTransition()` | 0 | |
| `Transition(presentables:perform:)` 四参数闭包 | 5 | 都在 UXKitCoordinator |
| `TransitionContext` 遵循 | 1 | RuntimeViewer 的 `EmptyRouteTransitionContext` |
| `TransitionPerformer` | 0 | |
| 自己遵循 `ViewPresentable` / `WindowPresentable` 的协调器子类 | 0 | 剪枝判断改为覆盖后不受影响 |
| `Task { }` 里调用 `trigger` | ≥ 5 | StarLight、NeteaseCloudMusicUploader、RuntimeViewer |

另：UXKitCoordinator 的 `NavigationTransition.swift:26` 直接调用 `presentable.presented(from:)`，而 `ViewPresentable` 早已没有这个成员（见 `docs/PresentationCallbackDispatch.md`），它对当前 `main` 已经编不过，与本提案无关。

### Swift 编译器的相关规则（本机 `/Volumes/SwiftProjects/swift-project/swift`）

- **async 上下文优先选 async 重载，漏写 `await` 是错误而非警告。** `test/Constraints/async.swift` 的 `testOverloadedAsync()`：同步与异步同名重载并存时，在 async 函数里写 `let _ = overloaded()` 报 `expression is 'async' but is not marked with 'await'`。
- **`@_disfavoredOverload` 压不住这条规则。** `include/swift/Sema/Score.h` 里 `SK_SyncInAsync` 排在 `SK_DisfavoredOverload` 之前，优先级更高。
- **open 类的父类必须是 open。** `include/swift/AST/DiagnosticsSema.def` 的 `superclass_not_open`（「superclass %0 of open class must be open」），测试见 `test/attr/open.swift:45`。所以 `CoordinatorNode` 只能是 `open`，阻止外部直接继承要靠 internal 的初始化方法。
- **被标废弃的默认实现被拿来满足协议要求时，编译器在遵循处警告。** `DiagnosticsSema.def` 的 `witness_deprecated`（「deprecated default implementation is used to satisfy %kind0 required by protocol %1」），实现在 `lib/Sema/TypeCheckProtocol.cpp` 的 `CheckKind::DefaultWitnessDeprecated`。这正好用来提醒只实现了 `contextTrigger` 的旧遵循者。
- **遵循关系本身可以标废弃。** `DiagnosticsSema.def` 有 `conformance_availability_deprecated`，用于 `@available(*, deprecated) extension Foo: Bar {}`。

### 被证伪或放弃的假设

- **「`trigger` 的四个重载能合成一个带默认参数的方法」**：协议要求不能带默认参数，而扩展里再写一个同签名带默认值的方法就是默认实现本身，无法同时承担两种角色。能做到的是删掉与 `trigger(_:completion:)` 重叠的 `trigger(_:)`，从四个减到三个。
- **「同名的 `async trigger` 不会影响旧代码」**：上面的编译器规则证伪了它，下游至少 5 处会编译失败。
- **「`TransitionContext` 能和 `contextTrigger` 一起在本轮标废弃」**：`contextTrigger` 需要一个**不废弃**的默认实现（供只实现新要求的遵循者使用），它的签名必须引用 `ContextPresentationHandler`，而后者引用 `TransitionContext`；任何一个被标废弃，库自己的构建就会出现废弃警告。所以这两个类型本轮只在文档注释里标为旧接口，等移除 `contextTrigger` 要求时一并删除。
- **「`CoordinatorNode` 可以是 `public` 而非 `open`」**：见上面的 `superclass_not_open`。

### 尚未验证（推测）

以下几点由编译器源码推断，落地步骤里各有一个检查点：

- 把 `Router` 扩展里的默认 `trigger(_:with:completion:)` 标为 `deprecated` 后，只有依赖它的遵循者收到警告，库自己与只实现新要求的遵循者不受影响；在已废弃的默认实现体内调用已废弃的 `contextTrigger` 要求不再产生警告。（第 5 步）
- `@available(*, deprecated) extension Coordinator: TransitionPerformer {}` 在库内不产生警告。（第 5 步）
- `open class CoordinatorNode` 只提供 internal 的 `init()`，并把 `init?(coder:)` 标为 `unavailable`，外部模块就无法直接继承它；`Coordinating` 加父类约束后，`any Coordinating<Route, Transition>` 在 Swift 5 语言模式下照常可用。（第 1 步）

## 提议方案

分五块，每块都只动结构，不改变任何转场的时序（初始路由仍在 `init` 里同步执行，sheet 仍立即完成，completion 仍恰好调用一次）。

1. **`CoordinatorNode` 持有协调器树。** 新增非泛型的 `open class CoordinatorNode: NSResponder`，把 `parent`、`children`、`identifier` 与 `addChild` / `removeChild` / `removeAllChildren` / `removeAllChildren(of:)` / `removeFromParent` / `removeChildrenIfNeeded` 从 `Coordinator` 搬过去。`addChild` 直接写子节点的 `parent`，`detach` 直接清，不再经过协议要求。`Coordinating` 改为 `protocol Coordinating<Route, Transition>: CoordinatorNode, Router`，只保留路由相关的三个要求。`CoordinatorNode` 只有 internal 的 `init()`，外部只能经由 `Coordinator` 的三个子类进入这棵树。`registerParent` / `unregisterParent` 留在 `CoordinatorNode` 上，标废弃，行为不变。

2. **`isRemovableFromParent` 取代类型判断。** `CoordinatorNode` 上新增 `open var isRemovableFromParent: Bool`，默认 `false`；`ViewCoordinator` 用根视图控制器的层级判据覆盖，`SceneCoordinator` 先判状态恢复的暂缓、再判根窗口是否在屏幕上。`removeChildrenIfNeeded()` 和 `SceneCoordinator.rootWindowWillClose()` 都只问这一个属性。三个协议扩展里的 `canBeRemovedAsChild()` 删除。app 的子类覆盖它，就能留住「内容故意不在屏幕上」的协调器。

3. **完成通知与钩子分离。** 新增 internal 的 `Coordinating.finishTransition(for:)`：先调子类钩子 `completeTransition(for:)`，再由 `CoordinatorNode` 通知所有观察者。三个报告完成的地方（`trigger`、`init(initialRoute:)`、`Transition.route(_:on:)`）都改走它。`completeTransition(for:)` 的默认实现变为空，覆盖时调不调 `super` 都不影响通知。观察入口有两个：公开的 `Coordinator.completedRoutes() -> AsyncStream<Route>`，以及给 RxCocoaCoordinator 用的 `package` 级注册方法。

4. **`Transition.Context`。** 转场闭包改为 `(Context, completion) -> Void`。`Context` 带 `windowController`、`options`，以及在读取时惰性回退到 `contentViewController` 的 `viewController`；completion 非可选。旧的 `init(presentables:perform:)`（四参数闭包）与 `PerformClosure` 标废弃，内部转接到新形态并照旧传入未回退的视图控制器。库内所有工厂改用新形态。

5. **`Router` 以 `trigger` 为要求。** 协议要求改为 `trigger(_:with:completion:)`；`contextTrigger(_:with:completion:)` 仍是要求但标废弃。两者在扩展里互相转发：只实现新要求的遵循者自动满足旧要求；只实现旧要求的遵循者经一个标了废弃的默认 `trigger` 继续工作，并在遵循处收到警告。`Coordinator` 与 `RedirectionRouter` 实现 `trigger`，各自的 `contextTrigger` 标废弃（RuntimeViewer 的 30 多处调用因此得到带 fix-it 的警告）。删除与 `trigger(_:completion:)` 重叠的 `trigger(_:)`。新增 `triggerAndWait(_:with:) async`，另起名字以免和同步的 `trigger` 在 async 上下文里冲突。`TransitionPerformer` 标废弃，`Coordinating` 自己声明 `performTransition(_:with:completion:)`。

### 非目标

- 不把转场闭包改成 `async`：会让每次转场至少晚一轮主线程，初始路由不再同步执行（见替代方案）。
- 不改变 `init(initialRoute:)` 在初始化期间同步执行初始路由的行为。
- 不动 `Presentable` / `PresentationObserving` 的回调分派。
- 不删除任何被废弃的 API；删除放在下一个版本（见「API 演进与废弃策略」）。
- 本轮不给 `TransitionContext`、`ContextPresentationHandler` 加 `@available(deprecated)`（原因见「被证伪或放弃的假设」），只在文档注释里标为旧接口。
- 不迁移到 Swift 6 语言模式，不改 `Routable` 的 `@MainActor`。
- 公开 API 的细节清理（`PresentationMode`、`Container`、标签统一、Rx 的 `Binder` 等）属于关联提案，不在这里做。
- 不修 UXKitCoordinator 已有的编译错误。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Sources/CocoaCoordinator/Coordinators/CoordinatorNode.swift` · `CoordinatorNode` | 新增 | `parent`、`children`、`identifier`、树的增删与剪枝、`detach`；internal `init()`；`isRemovableFromParent`；已完成路由的观察者表与 `reportCompletedRoute(_:)`；废弃的 `registerParent` / `unregisterParent` | 让树的不变量由一个非泛型基类独占 | 1、2、3 |
| `Coordinators/Coordinating.swift` · `Coordinating` | 修改 | 加 `CoordinatorNode` 父类约束；删除树相关要求与空的 `unregisterParent()` 默认实现；自己声明 `associatedtype Transition` 和 `performTransition`；不再继承 `TransitionPerformer`；新增 internal 扩展 `finishTransition(for:)` | 协议只描述路由，树交给基类 | 1、3、5 |
| `Coordinators/Coordinator.swift` · `Coordinator` | 修改 | 改继承 `CoordinatorNode`，删掉搬走的树代码与 `didCompleteTransition` 闭包；`completeTransition(for:)` 默认实现置空；实现 `trigger(_:with:completion:)`，`contextTrigger` 标废弃，两者共用私有的 `performRoute`；新增 `completedRoutes()` 与 `package` 的观察者注册；`init(initialRoute:)` 改调 `finishTransition` | 第 1、3、5 块 | 1、3、5 |
| `Coordinators/Coordinator.swift` · `extension Coordinating` 里的 `canBeRemovedAsChild()` | 删除 | 由 `isRemovableFromParent` 取代 | 第 2 块 | 2 |
| `Coordinators/ViewCoordinator.swift` · `ViewCoordinator` | 修改 | 覆盖 `isRemovableFromParent` | 第 2 块 | 2 |
| `Coordinators/SceneCoordinator.swift` · `SceneCoordinator` | 修改 | 覆盖 `isRemovableFromParent`（含状态恢复暂缓）；`rootWindowWillClose()` 改问 `isRemovableFromParent`，去掉手动消歧义 | 第 2 块 | 2 |
| `Protocols/ViewPresentable.swift` · `canBeRemovedAsChild()` | 删除 | 删除扩展方法；`isInViewHierarchy` 由 `fileprivate` 改 internal | 供 `ViewCoordinator` 覆盖时使用 | 2 |
| `Protocols/WindowPresentable.swift` · `canBeRemovedAsChild()` | 删除 | 删除扩展方法；`isInWindowHierarchy` 由 `fileprivate` 改 internal | 供 `SceneCoordinator` 覆盖时使用 | 2 |
| `Transitions/Transition.swift` · `Transition` | 修改 | 新增 `Context` 与新的 `init(presentables:perform:)`；存储改为新闭包；`perform(on:in:with:completion:)` 构造 `Context`；旧 init 与 `PerformClosure` 标废弃并转接 | 第 4 块 | 4 |
| `Transitions/Transition+Init.swift` | 修改 | 删除 `resolveViewController`；所有工厂改用新闭包；`.multiple` 向每一段传未回退的视图控制器；`route(_:on:)` 改调 `finishTransition` | 第 3、4 块 | 3、4 |
| `Transitions/Transition+Window.swift`、`Transition+Global.swift`、`Transition+SplitView.swift`、`Transition+TabView.swift`、`Transition+Embed.swift` | 修改 | 所有工厂改用新闭包，`completion?()` 改 `completion()` | 第 4 块，消除库内的废弃警告 | 4 |
| `Transitions/TransitionPerformer.swift` · `TransitionPerformer` | 修改 | 标废弃；`Coordinator` 的遵循移进一个标废弃的扩展 | 第 5 块 | 5 |
| `Transitions/TransitionContext.swift` · `TransitionContext`、`ContextPresentationHandler` | 修改 | 只在文档注释里标为旧接口；新增 internal 的 `EmptyTransitionContext` | 供 `contextTrigger` 的默认实现使用 | 5 |
| `Routers/Router.swift` · `Router` | 修改 | 新要求 `trigger(_:with:completion:)`；`contextTrigger` 要求标废弃；两个互相转发的默认实现（`trigger` 的那个标废弃）；删除 `trigger(_:)`；新增 `triggerAndWait(_:with:)` | 第 5 块 | 5 |
| `Routers/RedirectionRouter.swift` · `RedirectionRouter` | 修改 | 实现 `trigger(_:with:completion:)`，`contextTrigger` 标废弃 | 第 5 块 | 5 |
| `Sources/RxCocoaCoordinator/Router+Rx.swift` | 修改 | Rx 的 relay 改为经 `package` 观察者注册接收完成事件 | `didCompleteTransition` 闭包被删除 | 3 |
| `Tests/CocoaCoordinatorTests/TestSupport.swift` | 修改 | 新增覆盖 `isRemovableFromParent` 的测试协调器、只实现 `contextTrigger` 的旧式路由器、只实现 `trigger` 的新式路由器 | 测试替身 | 2、5 |
| `Tests/CocoaCoordinatorTests/CoordinatorTests.swift` | 修改 | `didCompleteTransition` 闭包的用法改为观察者注册；补充各步的行为测试 | 见落地步骤 | 1–5 |
| `CLAUDE.md` | 修改 | 架构一节加 `CoordinatorNode`、改写 `Coordinating` / `Router`；不变量里的剪枝、关窗剪枝、完成纪律、状态恢复几条改用新名字 | 文档与代码同批 | 6 |
| `README.md` | 修改 | 用法示例改为 `trigger`；新增 `triggerAndWait`、`completedRoutes()`、`isRemovableFromParent`、自定义转场的新闭包写法 | 对外文档 | 6 |

## 架构图

类型与协议的关系（`+` 新增，`-` 删除，`~` 修改）：

```text
 NSResponder
 └── + CoordinatorNode                      open, internal init()
     │     parent / children / identifier     (moved from Coordinator)
     │     addChild / removeChild / removeAllChildren / removeFromParent / removeChildrenIfNeeded
     │   + isRemovableFromParent: Bool        open, default false
     │   + reportCompletedRoute(_:)           internal, not overridable
     │   ~ registerParent / unregisterParent  deprecated, still work
     └── ~ Coordinator<Route, Transition>
         │   ~ trigger(_:with:completion:)    open, primary entry
         │   ~ contextTrigger(...)            deprecated, forwards
         │   ~ completeTransition(for:)       hook only, empty default
         │   + completedRoutes() -> AsyncStream<Route>
         │   - didCompleteTransition          package closure, removed
         ├── ~ ViewCoordinator                overrides isRemovableFromParent
         ├── ~ SceneCoordinator               overrides isRemovableFromParent
         └──   AppCoordinator                 default (never pruned)

 protocol Router<Route>
   + trigger(_:with:completion:)              requirement
   ~ contextTrigger(_:with:completion:)       requirement, deprecated
   + triggerAndWait(_:with:) async            extension
   - trigger(_:)                              overlapped trigger(_:completion:)

 protocol Coordinating<Route, Transition>
   ~ : CoordinatorNode, Router                was: Router, TransitionPerformer
   - identifier / parent / children / addChild / removeChild / ... / registerParent / unregisterParent
     prepareTransition(for:) / performTransition(_:with:completion:) / completeTransition(for:)
   + finishTransition(for:)                   internal extension

 ~ protocol TransitionPerformer               deprecated
 - canBeRemovedAsChild()                      on Coordinating, ViewPresentable, WindowPresentable

 struct Transition<WindowController, ViewController>
   + Context { windowController, options, viewController (lazy fallback) }
   + init(presentables:perform: (Context, completion) -> Void)
   ~ init(presentables:perform: PerformClosure)   deprecated, adapts
   - static resolveViewController(_:windowController:)
```

路由完成的调用链：

```text
 router.trigger(route, with: options, completion: callerCompletion)
 └── Coordinator.trigger(_:with:completion:)
     └── performRoute(route, with: options)                     private
         ├── prepareTransition(for: route)
         └── performTransition(transition, with: options)
             └── transition completion
                 ├── removeChildrenIfNeeded()                    asks child.isRemovableFromParent
                 ├── callerCompletion()
                 └── + finishTransition(for: route)             Coordinating extension, internal
                     ├── completeTransition(for: route)         subclass hook, super optional
                     └── + reportCompletedRoute(route)          CoordinatorNode, not overridable
                         ├── completedRoutes() continuations
                         └── RxCocoaCoordinator relay

 init(initialRoute:) ──────────────► + finishTransition(for: initialRoute)
 Transition.route(_:on:) ──────────► + finishTransition(for: route)
```

## 详细设计

### 1. `CoordinatorNode`

```swift
import AppKit

///
/// The non-generic base class of every coordinator.
///
/// It owns the coordinator tree, so the tree's rules hold for every coordinator
/// whatever its route and transition types. Subclass `ViewCoordinator`,
/// `SceneCoordinator` or `AppCoordinator` instead of this class; its initializer is
/// internal on purpose.
///
@MainActor
open class CoordinatorNode: NSResponder {
    public private(set) weak var parent: (any Coordinating)?

    public private(set) var children: [any Coordinating] = []

    /// A debugging label. Children are compared by identity, never by this label.
    public var identifier: String {
        String(describing: type(of: self))
    }

    // See section 2.
    open var isRemovableFromParent: Bool { false }

    // See section 3.
    private var completedRouteObservers: [(identifier: Int, observer: @MainActor (any Routable) -> Void)] = []
    private var nextCompletedRouteObserverIdentifier = 0

    init() {
        super.init()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func addChild(_ coordinator: any Coordinating)
    public func removeChild(_ coordinator: any Coordinating)
    public func removeAllChildren<CoordinatorType>(of type: CoordinatorType.Type)
    public func removeAllChildren()
    public func removeFromParent()

    /// Removes every child whose `isRemovableFromParent` is `true`.
    public func removeChildrenIfNeeded()

    @available(*, deprecated, message: "The coordinator tree sets the parent itself. Call addChild(_:) on the parent instead.")
    public func registerParent(_ coordinator: any Coordinating)

    @available(*, deprecated, message: "The coordinator tree clears the parent itself. Call removeChild(_:) or removeFromParent() instead.")
    public func unregisterParent()

    /// Clears the subtree of a coordinator that has just left `children`, then its
    /// parent. Every removal path funnels through here.
    private func detach(_ coordinator: any Coordinating) {
        coordinator.removeAllChildren()
        coordinator.parent = nil
    }
}
```

- `addChild` 保留现在的语义：按 `===` 查重，追加，再把子节点的 `parent` 设为 `self as? any Coordinating`。`CoordinatorNode` 自身不是 `Coordinating`，但它唯一的直接子类 `Coordinator` 是，所以这个转换在库内总能成功；转换失败时 `assertionFailure`，不静默。
- `parent` 与 `children` 的公开类型保持 `any Coordinating`，调用方无需改动。`private(set)` 的 setter 在同一个类型声明里，对其他实例同样可写，所以 `detach` 不需要任何协议要求。
- 废弃的 `registerParent(_:)` / `unregisterParent()` 照旧写 `parent`，只是不再被库调用。
- `removeAllChild` / `removeAllChild(with:)` / `identifer` 这几个旧拼写的废弃转发保留在 `Coordinating` 扩展里不动。

`Coordinating` 变为：

```swift
@MainActor
public protocol Coordinating<Route, Transition>: CoordinatorNode, Router {
    associatedtype Transition: TransitionProtocol

    func prepareTransition(for route: Route) -> Transition

    func performTransition(_ transition: Transition, with options: TransitionOptions, completion: PresentationHandler?)

    ///
    /// Called after a route's transition has finished. Override to react to it;
    /// calling `super` is not required — observers of `completedRoutes()` are told
    /// either way.
    ///
    func completeTransition(for route: Route)
}

extension Coordinating {
    /// Reports a finished route: the subclass hook first, then every observer.
    func finishTransition(for route: Route) {
        completeTransition(for: route)
        reportCompletedRoute(route)
    }
}
```

### 2. `isRemovableFromParent`

```swift
extension CoordinatorNode {
    ///
    /// Whether the parent may drop this coordinator when it prunes its children.
    ///
    /// The parent prunes after each of its transitions, and a scene coordinator also
    /// detaches itself when its root window closes. Pruning releases the coordinator
    /// unless something else retains it.
    ///
    /// The default is `false`: a coordinator that shows nothing stays until it is
    /// removed explicitly. `ViewCoordinator` returns `true` once its root view
    /// controller is neither presented, presenting, a child, nor in a window.
    /// `SceneCoordinator` returns `true` once its root window is neither visible,
    /// miniaturized, nor attached as a sheet.
    ///
    /// Override to keep a coordinator whose content is off screen on purpose — a
    /// window hidden for reuse, a document window waiting for its document to approve
    /// closing — and return `super.isRemovableFromParent` otherwise. The override must
    /// have no side effects: never load a view or a window to answer.
    ///
    open var isRemovableFromParent: Bool   // declared in the class body; shown here for its documentation
}
```

```swift
// ViewCoordinator
open override var isRemovableFromParent: Bool {
    !rootViewController.isInViewHierarchy
}

// SceneCoordinator
open override var isRemovableFromParent: Bool {
    #if StateRestoration
    // A restored scene's window is not on screen until AppKit orders it in, which
    // happens after restoration; pruning it before then would release it.
    if isAwaitingRestorationCompletion {
        return false
    }
    #endif
    // Reading `window` would load it; a window that was never loaded was never shown.
    guard let rootWindow = rootWindowController.windowIfLoaded else { return true }
    return !rootWindow.isInWindowHierarchy
}
```

- `removeChildrenIfNeeded()` 对每个子节点读 `isRemovableFromParent`，属性是 `open` 的，经类的 vtable 分派，子类覆盖必然生效。
- `rootWindowWillClose()` 推迟一轮后改为 `if parent != nil, isRemovableFromParent { removeFromParent() }`。与现在的差别有两点：子类覆盖为 `false` 时关窗也不再摘除（这正是覆盖的用意）；状态恢复期间关窗也不摘除，而那时窗口还没上屏，用户关不到它。
- 原先挂在 `NSViewController` / `NSWindowController` 上的 `canBeRemovedAsChild()` 分支（视图控制器本身总可移除）只在协调器上被调用，删除后没有调用方受影响。

### 3. 完成通知

`CoordinatorNode` 内部：

```swift
extension CoordinatorNode {
    /// Tells every completed-route observer about `route`. Not overridable, so no
    /// subclass can cut observers off.
    func reportCompletedRoute(_ route: any Routable) {
        for (_, observer) in completedRouteObservers {
            observer(route)
        }
    }

    func addCompletedRouteObserver(erasingRouteType observer: @escaping @MainActor (any Routable) -> Void) -> Int
    package func removeCompletedRouteObserver(withIdentifier identifier: Int)
}
```

`Coordinator` 对外：

```swift
extension Coordinator {
    ///
    /// Returns an asynchronous sequence of the routes this coordinator finishes from
    /// now on, in the order their transitions complete.
    ///
    /// A route is reported after `completeTransition(for:)` runs, whether or not an
    /// override of it calls `super`. Each call returns an independent sequence; the
    /// coordinator stops feeding it once the consuming task ends or is cancelled.
    /// The initial route passed to `init(initialRoute:)` finishes before any caller
    /// can subscribe, so it never appears here.
    ///
    public func completedRoutes() -> AsyncStream<Route> {
        let (routeStream, routeContinuation) = AsyncStream.makeStream(of: Route.self)
        let observerIdentifier = addCompletedRouteObserver { route in
            routeContinuation.yield(route)
        }
        routeContinuation.onTermination = { [weak self] _ in
            Task { @MainActor in
                self?.removeCompletedRouteObserver(withIdentifier: observerIdentifier)
            }
        }
        return routeStream
    }

    /// Registers a closure called with every finished route. For RxCocoaCoordinator.
    package func addCompletedRouteObserver(_ observer: @escaping @MainActor (Route) -> Void) -> Int {
        addCompletedRouteObserver(erasingRouteType: { route in
            // Only this coordinator reports to its own observers, and it only ever
            // reports its own route type.
            guard let typedRoute = route as? Route else {
                assertionFailure("A route of another type reached an observer of \(Route.self).")
                return
            }
            observer(typedRoute)
        })
    }
}
```

- `AsyncStream` 用默认的无界缓冲：路由完成的频率由用户操作决定，量很小。
- `completeTransition(for:)` 的默认实现置为空。三个报告完成的地方改调 `finishTransition(for:)`：`performRoute` 的完成回调（先调调用方 completion，再 `finishTransition`，与现在的顺序一致）、`init(initialRoute:)`、`Transition.route(_:on:)`。`Transition.route` 的 `coordinator` 是 `RoutedCoordinator: Coordinating`，因为有了父类约束，可以直接调用 internal 的 `finishTransition`，不需要类型转换。
- RxCocoaCoordinator 的 relay 改为在首次访问时调用 `addCompletedRouteObserver { relay.accept($0) }`，关联对象的存法不变；关联提案再负责改名与 `Binder`。

### 4. `Transition.Context`

```swift
extension Transition {
    ///
    /// What a transition works with when it is performed.
    ///
    @MainActor
    public struct Context {
        /// The window controller of the coordinator performing the transition, or
        /// `nil` for coordinators without one.
        public let windowController: WindowController?

        /// The options the route was triggered with.
        public let options: TransitionOptions

        /// The view controller the coordinator passed in, before any fallback.
        let providedViewController: ViewController?

        ///
        /// The view controller the transition targets: the one the coordinator passed
        /// in, otherwise the window controller's current content view controller.
        ///
        /// Read it when it is needed rather than up front: in a `.multiple` chain an
        /// earlier step, such as `.show(_:)`, may install the content view controller
        /// that a later step targets.
        ///
        public var viewController: ViewController? {
            providedViewController
                ?? ((windowController as? NSWindowController)?.contentViewController as? ViewController)
        }
    }

    ///
    /// Creates a transition from a closure that performs it.
    ///
    /// - Parameters:
    ///   - presentables: What the transition shows. Coordinators among them become
    ///     children of the performing coordinator.
    ///   - perform: Performs the transition. Call `completion` exactly once on every
    ///     path, early returns included; a `.multiple` chain stalls on a dropped
    ///     completion.
    ///
    public init(
        presentables: [any Presentable],
        perform: @escaping @MainActor (_ context: Context, _ completion: @escaping () -> Void) -> Void
    )

    @available(*, deprecated, message: "Use init(presentables:perform:) with a closure that takes a Context and a completion.")
    public typealias PerformClosure = @MainActor (
        _ windowController: WindowController?,
        _ viewController: ViewController?,
        _ options: TransitionOptions,
        _ completion: PresentationHandler?
    ) -> Void

    @available(*, deprecated, message: "Use init(presentables:perform:) with a closure that takes a Context and a completion.")
    public init(presentables: [any Presentable], perform: @escaping PerformClosure) {
        self.init(presentables: presentables) { context, completion in
            perform(context.windowController, context.providedViewController, context.options, completion)
        }
    }
}
```

- 两个 init 的参数标签相同、闭包参数个数不同，尾随闭包按个数就能区分；旧闭包仍收到未回退的视图控制器，与现在完全一致。
- `perform(on:in:with:completion:)`（`TransitionProtocol` 的要求）签名不变：照旧建 `CompletionGuard`，再用传入的两个控制器和 options 构造 `Context`，以 `{ completionGuard.fulfill() }` 作为非可选 completion 调用闭包。
- `.multiple` 与 `transition(to:in:)` 的回退分支经 internal 的 `perform(in context: Context, completion:)` 执行下一段，它向下传 `context.windowController` 与 `context.providedViewController`（未回退的原值），保证后续每一段仍在自己执行时才回退。
- `presentables` 由私有存储加公开计算属性改为 `public let`。
- 改写后的工厂示例：

```swift
public static func present(_ presentable: any ViewPresentable, mode: NSViewController.PresentationMode) -> Self {
    Self(presentables: [presentable]) { context, completion in
        guard let presentingViewController = context.viewController else {
            logger.warning("present transition performed without a view controller context.")
            completion()
            return
        }
        presentingViewController.present(onRoot: false, presentable.viewController, mode: mode, options: context.options) {
            presentable.notifyPresented(from: presentingViewController)
            completion()
        }
    }
}
```

### 5. `Router`

```swift
@MainActor
public protocol Router<Route>: AnyObject {
    associatedtype Route: Routable

    ///
    /// Triggers `route`: prepares its transition and performs it.
    ///
    /// - Parameters:
    ///   - route: The route to trigger.
    ///   - options: How to perform the transition, for example whether to animate it.
    ///   - completion: Called once the transition has finished, animations included.
    ///
    func trigger(_ route: Route, with options: TransitionOptions, completion: PresentationHandler?)

    @available(*, deprecated, renamed: "trigger(_:with:completion:)")
    func contextTrigger(_ route: Route, with options: TransitionOptions, completion: ContextPresentationHandler?)
}

extension Router {
    ///
    /// Keeps a conformer written before `trigger(_:with:completion:)` became the
    /// requirement working, by forwarding to its `contextTrigger(_:with:completion:)`.
    ///
    /// - Important: A conformer must implement `trigger(_:with:completion:)` or
    ///   `contextTrigger(_:with:completion:)`. The two defaults forward to each other,
    ///   so a conformer implementing neither recurses until the stack overflows.
    ///
    @available(*, deprecated, message: "Implement trigger(_:with:completion:) instead of contextTrigger(_:with:completion:).")
    public func trigger(_ route: Route, with options: TransitionOptions, completion: PresentationHandler?) {
        contextTrigger(route, with: options) { _ in completion?() }
    }

    /// Satisfies the legacy requirement for conformers that implement only
    /// `trigger(_:with:completion:)`. The context reports no presentables.
    public func contextTrigger(_ route: Route, with options: TransitionOptions, completion: ContextPresentationHandler?) {
        trigger(route, with: options) { completion?(EmptyTransitionContext()) }
    }

    public func trigger(_ route: Route, with options: TransitionOptions) {
        trigger(route, with: options, completion: nil)
    }

    public func trigger(_ route: Route, completion: PresentationHandler? = nil) {
        trigger(route, with: .default, completion: completion)
    }

    ///
    /// Triggers `route` and returns once its transition has finished, animations
    /// included.
    ///
    /// A blocking modal transition (`runModal`) returns only after the modal loop
    /// ends. If a custom router never calls its completion, this never returns.
    ///
    public func triggerAndWait(_ route: Route, with options: TransitionOptions = .default) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var hasResumed = false
            trigger(route, with: options) {
                // A custom router is not wrapped in CompletionGuard and might call
                // its completion twice; a continuation must resume exactly once.
                guard !hasResumed else { return }
                hasResumed = true
                continuation.resume()
            }
        }
    }
}
```

`Coordinator`：

```swift
open func trigger(_ route: Route, with options: TransitionOptions, completion: PresentationHandler?) {
    performRoute(route, with: options) { _ in completion?() }
}

@available(*, deprecated, renamed: "trigger(_:with:completion:)")
open func contextTrigger(_ route: Route, with options: TransitionOptions = .default, completion: ContextPresentationHandler? = nil) {
    performRoute(route, with: options, completion: completion)
}

private func performRoute(_ route: Route, with options: TransitionOptions, completion: ContextPresentationHandler?) {
    let transition = prepareTransition(for: route)
    performTransition(transition, with: options) { [weak self] in
        guard let self else { return }
        completion?(transition)
        finishTransition(for: route)
    }
}
```

- 废弃的 `contextTrigger` 保留现在的默认参数，RuntimeViewer 的 `contextTrigger(.initial)` 照常编译，fix-it 把基名改成 `trigger` 即可。
- 子类覆盖 `contextTrigger` 不再能拦截 `trigger` 的调用；下游没有这样的覆盖。
- `RedirectionRouter` 同样实现 `trigger(_:with:completion:)`（转发 `parent.trigger(mapToParentRoute(route), ...)`），`contextTrigger` 标废弃并转发 `parent.contextTrigger`。
- `TransitionPerformer` 加 `@available(*, deprecated, message: "Coordinating declares performTransition(_:with:completion:) itself.")`；`Coordinator` 对它的遵循写成 `@available(*, deprecated) extension Coordinator: TransitionPerformer {}`，把协调器当 `any TransitionPerformer` 用的代码照常编译但收到警告。
- `TransitionContext` 与 `ContextPresentationHandler` 的文档注释加一句「旧接口，随 `contextTrigger` 一起移除」；internal 的 `EmptyTransitionContext` 遵循 `TransitionContext`，`presentables` 为空。

## 替代方案考量

- **把转场闭包改成 `async`**：完成纪律由语言保证，`CompletionGuard` 可以删掉。但从同步代码进入 async 闭包必须经过 `Task`，每次转场至少晚一轮主线程：初始路由不再在 `init` 里同步执行，sheet 不再立即完成，现有测试和 `CLAUDE.md` 的时序不变量都要重写。用户选择保留同步时序。
- **保持 `Coordinating` 开放，只把 `registerParent` / `unregisterParent` 标废弃**：自定义遵循者仍可存在，但「摘除时必须清掉 parent」继续靠约定。下游没有自定义遵循者，用户选择由类型保证。
- **摘除判断只在库内覆盖（internal）**：公开 API 不增加，但为复用而隐藏的窗口、文档窗口这类场景仍然只能整个关掉关窗剪枝。用户选择开放为 `open`。
- **`async` 版沿用 `trigger` 这个名字**：符合 Apple 的惯例（例如 `NSWorkspace.open` 的 async 版），但 async 上下文会优先选中它，下游 `Task { }` 里的现有调用直接编译失败；`@_disfavoredOverload` 也无效（见前期调研）。用户选择 `triggerAndWait`。
- **直接删掉 `contextTrigger` 要求，不做互相转发**：实现最简单，但 RuntimeViewer 的两个遵循者立刻编译失败，违背「旧 API 保留一个版本」的决定。
- **把 `trigger` 的便捷重载合成一个带默认参数的方法**：协议要求不能带默认参数，做不到（见被证伪的假设）。
- **`CoordinatorNode` 的 `children` 改为 `[CoordinatorNode]`**：类型更精确，但改变了公开属性的类型，所有读 `children` 的代码都要改，收益只是少一次存在类型包装。
- **`completedRoutes` 做成属性**：每次读取都会注册一个新的观察者，属性读取带副作用不合适；与 `NotificationCenter.notifications(named:)` 一样用方法。

## 影响

### 源码兼容性（source compatibility）

**有破坏，但都落在下游未使用的写法上**；下游实际用到的写法都只收到废弃警告。

真正的破坏（下游用量均为 0）：

- 不继承 `Coordinator` 而直接遵循 `Coordinating` 的自定义类型无法再编译。
- 自己遵循 `ViewPresentable` / `WindowPresentable`、却不继承 `ViewCoordinator` / `SceneCoordinator` 的协调器子类不再被自动剪枝，需要覆盖 `isRemovableFromParent`。
- 覆盖 `contextTrigger` 的子类不再拦截 `trigger` 的调用。
- 把 `router.trigger` 当作未调用的函数引用（不加括号）时，删除 `trigger(_:)` 会改变它解析到的重载。

只有废弃警告（附 fix-it 或迁移说明）：

```swift
// Custom transition — before
Transition(presentables: [presentable]) { windowController, viewController, options, completion in
    // ...
    completion?()
}
// after
Transition(presentables: [presentable]) { context, completion in
    // context.windowController, context.viewController, context.options
    completion()
}

// Custom router — before
func contextTrigger(_ route: SelectionRoute, with options: TransitionOptions, completion: ContextPresentationHandler?) {
    // ...
    completion?(EmptyRouteTransitionContext.shared)
}
// after
func trigger(_ route: SelectionRoute, with options: TransitionOptions, completion: PresentationHandler?) {
    // ...
    completion?()
}

// Triggering from inside a coordinator — before
contextTrigger(.initial)
// after
trigger(.initial)
```

`registerParent` / `unregisterParent`、`TransitionPerformer` 的使用处同样只有警告。行为变化只有一处：`completeTransition(for:)` 的覆盖不调 `super` 时，Rx 的完成流现在也会收到事件（以前收不到）。

### ABI 兼容性（条件项）

不适用 —— 本库以 SPM 源码分发，使用方每次重新编译。

### 下游影响

- 本仓库：`RxCocoaCoordinator` 改为经观察者注册接收完成事件；`CocoaCoordinatorTests` 随各步更新。
- RuntimeViewer：30 多处 `contextTrigger(...)` 调用和 2 个只实现 `contextTrigger` 的路由器收到废弃警告，均可按上面的对照改写。
- UXKitCoordinator：5 个四参数闭包的工厂收到废弃警告。它对当前 `main` 本就编不过（`presented(from:)`），需要单独修。
- CodeOrganizer、StarLight、NeteaseCloudMusicUploader：`completeTransition(for:)` 的覆盖照常生效；`Task { }` 里的 `trigger` 调用不受影响，因为 async 版另起了名字。

### 文档与示例

- `README.md`：Usage 示例改用 `trigger`；Lifecycle guarantees 补 `isRemovableFromParent`；新增 `triggerAndWait` 与 `completedRoutes()` 的示例；自定义转场改用新闭包写法；Reactive Extensions 一节说明完成流不再依赖 `super`。
- `CLAUDE.md`：架构一节新增 `CoordinatorNode`，改写 `Coordinating`、`Router`、`TransitionPerformer`；Key Invariants 的 Child lifecycle、Window-close pruning、Child detachment、Completion discipline、State restoration 几条改用新名字与新入口。

## API 演进与废弃策略

- 被替代的 API 一律保留一个版本并标 `@available(*, deprecated, ...)`：`registerParent(_:)`、`unregisterParent()`、`Transition.PerformClosure` 与对应 init、`Router.contextTrigger` 要求及 `Coordinator` / `RedirectionRouter` 上的实现、`TransitionPerformer`。能用 `renamed:` 的都用 `renamed:`，让 Xcode 给出 fix-it。
- 这些 API 在 0.6.0 标废弃，0.7.0 删除；`TransitionContext` 与 `ContextPresentationHandler` 在 0.7.0 随 `contextTrigger` 要求一起删除。
- 库仍在 0.x，按 semver 次版本号即可承载这些变化，不需要跳到 1.0。

## 落地步骤

每一步都要在两种配置下构建并测试通过：普通配置与 `--traits StateRestoration`。

1. **新增 `CoordinatorNode`，树迁入基类**（已完成）—— 改动地图里 `CoordinatorNode`（树部分）、`Coordinating`（父类约束、删树要求）、`Coordinator`（改继承）
   - 行为：`testAddChildMakesTheParentTheChildsParent`
   - 行为：`testRemoveChildClearsTheChildsParentAndItsSubtree`（现有树测试全部照常通过）
   - 行为：`testDeprecatedRegisterParentStillSetsTheParent`
   - 行为：`testConstrainedCoordinatingExistentialExposesTheTree`
   - 检查点：外部模块无法直接继承 `CoordinatorNode`——已用临时测试文件实测，结论记入决策日志。
2. **`isRemovableFromParent` 取代类型判断**（已完成）—— 改动地图里 `isRemovableFromParent`、`ViewCoordinator`、`SceneCoordinator`、三处 `canBeRemovedAsChild()` 删除、`TestSupport.swift`
   - 行为：`testViewCoordinatorIsRemovableOnceItsRootViewControllerLeavesTheHierarchy`
   - 行为：`testSceneCoordinatorWhoseWindowWasNeverLoadedIsRemovableWithoutLoadingIt`
   - 行为：`testChildThatOverridesRemovabilityIsKeptAfterTheParentsTransition`
   - 行为：`testClosingTheRootWindowKeepsASceneThatOverridesRemovability`
   - 行为：`testPruningDoesNotForceLoadView`（原 `testCanBeRemovedAsChildDoesNotForceLoadView` 改名）；状态恢复期间暂缓摘除由现有的 `testRestoredSceneSurvivesPruningBeforeRestorationFinishes` 等测试覆盖
3. **完成通知与钩子分离**（已完成）—— 改动地图里观察者表、`finishTransition(for:)`、`completedRoutes()`、`Transition.route(_:on:)`、`Router+Rx.swift`
   - 行为：`testCompleteTransitionOverrideWithoutSuperStillReportsTheRouteToObservers`（钩子先于观察者）
   - 行为：`testCompletedRoutesYieldsEachFinishedRouteInOrder`
   - 行为：`testRemovedCompletedRouteObserverIsNoLongerCalled`
   - 行为：`testRouteTransitionReportsCompletionOnTheRoutedCoordinator`
   - 行为：`testInitialRouteReachesTheCompleteTransitionHook`；原 `testInitialRouteCompletesAfterTransitionCompletion` 改用观察者注册
   - RxCocoaCoordinator 没有测试目标，以整个包构建通过为准。
4. **`Transition.Context`**（已完成）—— 改动地图里 `Transition.swift` 与全部 `Transition+*.swift`
   - 行为：`testContextViewControllerFallsBackToTheWindowControllersContent`
   - 行为：`testMultipleChainStepSeesTheContentViewControllerAnEarlierStepInstalled`
   - 行为：`testDeprecatedPerformClosureReceivesTheViewControllerWithoutFallback`
   - 行为：`testCompletionGuardReportsDroppedCompletion` 与 `testCompletionGuardReportsDoubleCall` 改用新闭包后照常通过
   - 检查点：库的构建零废弃警告（已确认，两种配置都是）。
5. **`Router` 以 `trigger` 为要求**（已完成）—— 改动地图里 `Router`、`RedirectionRouter`、`Coordinator` 的 `trigger` / `contextTrigger`、`TransitionPerformer`、`TransitionContext.swift`、`TestSupport.swift`
   - 行为：`testCoordinatorTriggerRunsTheTransitionAndCallsTheCompletion`
   - 行为：`testRouterImplementingOnlyContextTriggerStillTriggers`
   - 行为：`testRouterImplementingOnlyTriggerAnswersContextTriggerWithAnEmptyContext`
   - 行为：`testTriggerAndWaitReturnsAfterTheTransitionCompletes`
   - 行为：`testTriggerAndWaitReturnsOnceWhenTheRouterCallsItsCompletionTwice`
   - 行为：`testRedirectionRouterTriggersTheMappedRouteOnTheParent`
   - 检查点：两条推测都已实测成立，结论记入决策日志。
6. **文档**（已完成）—— 改动地图里 `CLAUDE.md`、`README.md`
   - 行为：README 里的每段示例代码都能对照新 API 编译（人工核对）。

**收尾时必须判断两件事**（判断结果写进决策日志，不允许沉默跳过）：

- **要不要配套专题文章** —— `isRemovableFromParent` 的覆盖契约（不得有副作用、与关窗剪枝的关系）和 `Router` 两个要求互相转发的陷阱，是「从签名看不出来」的契约，倾向于写进 README 与 `CLAUDE.md`，不另立文章；落地时再确认。
- **有没有引入新术语** —— `CoordinatorNode` 是新类型名，不是术语；项目没有术语表，届时判断是否需要。

## 后续项

- **0.7.0 删除本提案废弃的 API。** `registerParent` / `unregisterParent`、`Transition.PerformClosure` 与四参数的 `init(presentables:perform:)`、`Router.contextTrigger` 要求及 `Coordinator` / `RedirectionRouter` 上的实现、`TransitionPerformer`；同时删除只为 `contextTrigger` 存在的 `TransitionContext` 与 `ContextPresentationHandler`。
- **下游迁移。** RuntimeViewer 的两个自定义路由器改为实现 `trigger(_:with:completion:)`，30 多处 `contextTrigger(...)` 调用改成 `trigger(...)`；UXKitCoordinator 的 5 个四参数闭包改成 `{ context, completion in }`。UXKitCoordinator 还要先修与本提案无关的 `presented(from:)` 编译错误。
- **修基线上一直失败的测试。** `testGlobalPopoverShowsAndCloses` 在 `main` 上两种配置都稳定失败；关联提案发现改看 popover 窗口是否可见就能稳定判断关闭，单独修。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-12-03 | Created as Draft | 架构评审在协调器核心找出五处结构问题；用户决定全部处理，被替换的旧 API 一律保留并标废弃 |
| 2026-12-03 | 转场闭包保持回调式，改为接收 `Context` | 改成 `async` 会让每次转场至少晚一轮主线程，打破初始路由同步执行等既有时序；用户选择保留 |
| 2026-12-03 | 协调器树只接受 `Coordinator` 子类 | 下游没有自定义 `Coordinating` 遵循者；用户选择由类型保证摘除规则 |
| 2026-12-03 | 摘除判断开放为 `open` | 为复用而隐藏的窗口、文档窗口需要由 app 决定去留；用户批准 |
| 2026-12-03 | async 版命名为 `triggerAndWait` | 同名重载会让 async 上下文里现有的 `trigger` 调用编译失败（`test/Constraints/async.swift` 证实），`@_disfavoredOverload` 无效；用户选择另起名 |
| 2026-12-03 | `TransitionContext` 与 `ContextPresentationHandler` 本轮不正式标废弃 | `contextTrigger` 的非废弃默认实现必须引用它们，标废弃会让库自身出现警告；改为 0.7.0 随 `contextTrigger` 要求一起删除 |
| 2026-12-03 | `trigger` 便捷重载从四个减到三个 | 协议要求不能带默认参数，无法合成一个方法；只删与 `trigger(_:completion:)` 重叠的 `trigger(_:)` |
| 2026-12-03 | 关窗剪枝改为遵从 `isRemovableFromParent` | 让子类覆盖在关窗时同样生效，摘除规则只有一个入口 |
| 2026-12-03 | 用户批准，开始实现 | 状态改为 Accepted，在 `feature/core-abstraction-consolidation` 上实现 |
| 2026-12-03 | 开始实现 | 状态改为 In Progress |
| 2026-12-03 | 测试沿用现有 XCTest 写法 | 测试目标整体是 XCTest，新测试照它的 `test` 前缀命名；落地步骤里的行为名改成实际的测试名。改造成 Swift Testing 与建 `TestingSupport` 库不在本提案范围内 |
| 2026-12-03 | 确认外部模块无法直接继承 `CoordinatorNode` | 临时测试文件里写 `final class ProbeDirectNodeSubclass: CoordinatorNode { override init() { super.init() } }`，编译报「initializer does not override a designated initializer from its superclass」与「missing argument for parameter 'coder' in call」：外部只看得到标为 unavailable 的 `init?(coder:)`。文件已删 |
| 2026-12-03 | 记录基线上已有的失败 | `testGlobalPopoverShowsAndCloses` 在 `main` 上两种配置都稳定失败（关闭后 popover 内容视图 2 秒内仍挂在窗口上），与本提案无关，不在这条分支上修 |
| 2026-12-03 | 「窗口从未加载」的测试改用基于 nib 名的窗口控制器 | 实测不带 nib 创建的 `NSWindowController(window: nil)` 一开始就报告 `isWindowLoaded == true`，没法证明判断过程不加载窗口；改用 `NSWindowController(windowNibName:)`（nib 不存在，也从未读取 `window`） |
| 2026-12-03 | 观察者的增删拆成两层，`completedRoutes()` 用 `AsyncStream.makeStream` | `CoordinatorNode` 存类型擦除的观察者（`addCompletedRouteObserver(erasingRouteType:)`、`package` 的 `removeCompletedRouteObserver(withIdentifier:)`），`Coordinator` 提供按 `Route` 类型的 `package` 注册方法，两者用不同标签避免重载歧义。第 3 步计划里的「消费任务取消后不再接收」从外部观察不到（只体现在观察者表里），改为测试「移除观察者后不再被调用」 |
| 2026-12-03 | `.multiple` 与回退分支经 internal 的 `perform(in:completion:)` 传递上下文 | 它把 `Context` 里未回退的视图控制器原样交给下一段，比在每处展开三个字段更不容易写错；`presentables` 也由私有存储加计算属性改为 `public let` |
| 2026-12-03 | 「尚未验证」里关于废弃默认实现与废弃遵循的推测实测成立 | 两种配置下库与 RxCocoaCoordinator 的构建零警告：在已废弃的默认 `trigger` 体内调用已废弃的 `contextTrigger` 要求不报警，`@available(*, deprecated) extension Coordinator: TransitionPerformer {}` 也不报警；只实现 `contextTrigger` 的测试替身在遵循处收到「deprecated default implementation is used to satisfy instance method 'trigger(_:with:completion:)' required by protocol 'Router'」，提示文字就是迁移方法 |
| 2026-12-03 | 详细设计里的观察者 API 改成实际写法 | 与第 3 步的决策一致：类型擦除的注册方法带 `erasingRouteType:` 标签，`completedRoutes()` 用 `makeStream`，按 `Route` 转换失败时 `assertionFailure` 而不是强制转换 |
| 2026-12-03 | 收尾判断：不另写使用指南或实现说明 | `isRemovableFromParent` 的覆盖契约（不得有副作用、关窗时同样遵从）与 `Router` 两个要求互相转发的陷阱已写进 README 与 `CLAUDE.md` 的不变量，篇幅不足以单独成文。`CoordinatorNode` 是类型名，不是需要登记的术语，项目也没有术语表 |
| 2026-12-03 | 实现完成，待用户看过后收尾 | 六步全部完成；两种配置下除基线已有的 `testGlobalPopoverShowsAndCloses` 外全部通过，库与 RxCocoaCoordinator 构建零警告 |
| 2026-12-03 | 落地为 0002，状态改为 Implemented | 用户看过后正式收尾。未做的事记入「后续项」；配套文档不另写，登记在头部「配套文档」 |
