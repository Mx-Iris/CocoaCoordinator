# CocoaCoordinator 架构审查与优化计划

> 日期：2026-06-11
> 范围：`Sources/CocoaCoordinator`、`Sources/RxCocoaCoordinator`（约 1100 行）
> 背景：本库移植自 iOS 的 [XCoordinator](https://github.com/QuickBirdEng/XCoordinator)，本文逐项审查移植后的死代码、正确性问题，并提出贴合 AppKit 设计习惯的架构优化方向。所有建议已确认采纳，按文末顺序实施。

---

## 一、死代码清单（已逐一 grep 确认零引用）

### 直接删除

| 位置 | 说明 |
|---|---|
| `Utils/SheetWindowManager.swift` 整个文件 | 全库零引用。`beginSheet` transition 直接用 `wc?.window?.beginSheet`，`endSheetOnTop` 用 `sheetParent`，没有走这个 manager。CLAUDE.md 中仍在介绍它（文档漂移） |
| `Presentable.childTransitionCompleted()` (`Presentable.swift:51`) | XCoordinator 中由 `registerParent` 注入的 `removeParentChildren` 闭包回调；本库整套机制未移植，声明 + 空默认实现无人调用 |
| `Presentable.registerParent(_:)` (`Presentable.swift:43`) | 同上。实际生效的是 `Coordinating.registerParent`，Presentable 这个是残留 |
| `Presentable.router(for:)` 整条链路 | XCoordinator deep linking 的入口，但 `deepLink` 机制完全没移植，`NSViewController`/`NSWindow`/`ViewCoordinator`/`RedirectionRouter` 上的所有实现都无人调用（与第三节第 7 条"deep linking 二选一"联动，决策：删除） |
| `Presentable.asPresentable` (`Presentable.swift:89`) | 零引用 |
| `ModalWindowManager.windowClass` (`ModalWindowManager.swift:8`) | 声明后从未读取 |
| `GlobalPopover.close()` | 没有任何 transition 调用它（随第三节第 5 条整体删除 `GlobalPopover`） |
| `Presentable.swift:83-85` 注释掉的 `StrongRouter` 代码 | XCoordinator 旧版类型擦除遗迹，本库已用 `any Router<R>` |
| `extension Router where Self: Presentable {}` (`Router.swift:61`) | 空扩展 |

### 需要决策的（决策已定）

| 位置 | 状态 | 决策 |
|---|---|---|
| `Protocols/Container.swift` | 零引用。XCoordinator 中服务于 `Embed` transition，本库未移植 embed | **保留并复活**：补 `embed` transition（见第三节第 3 条） |
| `Coordinator.removeChildrenIfNeeded()` (`Coordinator.swift:66`) | 零调用——不是该删，而是移植丢了调用点 | **接回调用点**（见第二节第 1 条） |
| `TransitionOptions.animated` | 全库没有任何 transition 读取 `options`（`rg "options\."` 零命中），参数透传到底后被丢弃 | **真正实现**：用 `NSAnimationContext` 消费（见第三节第 4 条） |

---

## 二、正确性问题（移植时丢失/走样的逻辑）

1. **子 coordinator 永远泄漏**
   XCoordinator 在 `performTransition` 完成回调里调用 `removeChildrenIfNeeded()`（XCoordinator `Coordinator.swift:118`），本库的 `ViewCoordinator`/`SceneCoordinator.performTransition` 只 `addChild` 不清理。`canBeRemovedAsChild()` 那套判断写好了却没人触发，CLAUDE.md 描述的"自动调用"与实现不符。**最高优先级。**

2. **`removeChild` 按类型名匹配，会删错对象**
   `Coordinator.swift:48` 用 `identifer`（即 `String(describing: Self.self)`）做相等判断。同一类型的两个子 coordinator（如两个同类窗口）会命中第一个而不是传入的那个。改为 `===` 身份比较。

3. **completion 丢失路径会卡死 `.multiple` 链**
   多处在失败/nil 路径上不调用 completion：
   - `present`/`presentOnRoot`/`dismiss`：`vc?.present(...)` 中 `vc` 为 nil 时 optional chain 直接吞掉整个闭包（`Transition+Init.swift:88、97、105、109`）
   - `endSheetOnTop` 的 guard 提前 return（`Transition+Init.swift:162`）

   `multiple` 靠上一个 completion 驱动下一个，任何一处丢失整条链停摆。立铁律：**每条路径必须恰好调用一次 completion**。

4. **`beginSheet` 的 completion 语义错位**
   `NSWindow.beginSheet(_:completionHandler:)` 的 handler 是 **sheet 关闭时**才回调（拿 `ModalResponse`），不是 UIKit `present(completion:)` 的"展示完成"。当前写法（`Transition+Init.swift:139、151`）意味着 `.multiple(.beginSheet(x), .somethingY)` 会等用户关掉 sheet 才执行 Y。AppKit 的 sheet 展示是同步的，completion 应在 `beginSheet` 返回后立即调用。

5. **`init(initialRoute:)` 的 completeTransition 时机错误**
   `Coordinator.swift:20-21` 先 `performTransition` 然后**同步**调用 `completeTransition`，没等 transition 的 completion；而 `contextTrigger` 是在 completion 里调，两条路径不一致，Rx 的 `didCompleteTransition` 订阅者在初始路由上拿到错误时序。另外 XCoordinator 特意把初始 transition 推迟到 window 出现之后（`performTransitionAfterWindowAppeared`），本库在 init 里同步执行——此时 window/view 多半未加载，`presentAsSheet` 之类直接失败。改为在 completion 中调用 `completeTransition`，并把初始路由推迟到合适时机（显式 `start()` 或 window 出现时）。

6. **`dismiss(toRoot:)` 名不副实**
   `NSViewController+Transition.swift:44-49`：`toRoot: true` 时调 `self.dismiss(nil)`，AppKit 里这只会 dismiss self 自己（若它是被 present 的），并不会逐层关闭回 root。需逐层关闭所有 `presentedViewControllers`。

7. **`ModalWindowManager` 的 modal session 用法可疑**
   `beginModalSession(for:)` 之后按文档需循环 `runModalSession(_:)` 才会给该窗口派发事件，当前只 begin 不 run（`ModalWindowManager.swift:16`）。决策：**整个废弃**。VC 级已有 `presentAsModalWindow`（`PresentationMode.asModalWindow`），窗口级用 `NSApp.runModal(for:)`。

8. **`canBeRemovedAsChild` 会强制加载 view**
   `Presentable.swift:147` 的 `view.window != nil` 对未加载 view 的 VC 有副作用（触发 `loadView`）。判断"在不在层级"不该改变状态，先用 `isViewLoaded` 短路。

---

## 三、贴合 AppKit 的架构优化（核心方向）

XCoordinator 的世界观是**单窗口 + UIViewController 栈**，AppKit 的世界观是**多窗口 + responder chain + 菜单栏**。以下是让本库"长成 AppKit 样子"的改造：

### 1. 让窗口成为一等公民

最大的结构性缺陷：`SceneCoordinator` 不是 `Presentable`（只有 `ViewCoordinator` 是），导致窗口 coordinator 无法作为 presentable 参与 transition，于是出现 `beginSheet(SceneCoordinator)` 特例重载（`Transition+Init.swift:148`）。引入窗口侧对等协议：

```swift
@MainActor public protocol WindowPresentable: Presentable {
    var windowController: NSWindowController? { get }
}
```

`SceneCoordinator` conform 之后，`show(_:)`、`beginSheet(_:)`、tab window 等 transition 统一收口，特例重载删除。再往上提供 `AppCoordinator`（管理多个 `SceneCoordinator` 的应用级 coordinator）——多窗口管理恰是 AppKit 应用最需要 coordinator 模式的地方。

### 2. 把 responder chain 集成做实

`Coordinator` 继承 `NSResponder` 并插入链中是本库最贴 AppKit 的设计，强化它：

- 当前 `setupNextResponder()` 只在每次 transition 时重插一次。如果 AppKit 因视图移动重设了 VC 的 `nextResponder`，coordinator 会掉链直到下一次 transition。至少把这个约束写进文档，或在 hook 点重挂。
- 补全 AppKit 菜单生态：coordinator 实现 `NSUserInterfaceValidations` 转发，让菜单项/工具栏项的 enable 状态沿 responder chain 由 coordinator 决定。这是 UIKit 没有、AppKit 必备的能力，也是本库与 XCoordinator 真正拉开差异的点。

### 3. 补 `embed` transition

AppKit 组合界面的最常用手段是容器视图嵌入子 VC（`addChild` + 约束）。XCoordinator 有 `Embed`，本库没移植，`Container` 协议因此成为死代码。补上：

```swift
public static func embed(_ presentable: Presentable, in container: Container) -> Self
```

`Container`（NSView/NSViewController 互换抽象）随之复活。

### 4. 真正实现 `TransitionOptions.animated`

AppKit 的动画不是布尔开关而是 `NSAnimationContext`/animator proxy。实现方式：`animated == false` 时用 `NSAnimationContext.runAnimationGroup { $0.duration = 0 }` 包住 perform，并让 split view collapse 等支持动画的 transition 实际消费它。

### 5. 收敛重复的 presentation 路径

- popover 双路径：`Transition.popover(...)` + `GlobalPopover` 单例（全应用同时只能一个 popover，且没有关闭 transition）vs `present(mode: .asPopover(...))` 走 AppKit 官方 API（生命周期由 AppKit 管理、多 popover 共存）。**删除 `GlobalPopover` 一路**。
- modal 双路径：`beginModal`/`ModalWindowManager` vs `.asModalWindow` 模式。**删除 `ModalWindowManager` 一路**（见第二节第 7 条）。

### 6. 补 AppKit 特有的细粒度 transition

- `NSSplitViewController`：`toggleSidebar`/`toggleInspector`、单个 `NSSplitViewItem` 的 collapse/expand（macOS 标准交互）、insert/remove 单项
- `NSTabViewController`：单个 tab 的 add/insert/remove
- 窗口侧：`makeKey`/`orderFront` 区分、center/cascade 定位、原生 window tabbing（`addTabbedWindow`）

### 7. Deep linking 二选一

要么移植 XCoordinator 的 `deepLink` 机制（`router(for:)` 链路就有意义），要么删整条链路。**决策：删除**（需要时再按 AppKit 多窗口语义重新设计）。

---

## 四、API 打磨

- 拼写：`identifer` → `identifier`（`Coordinator.swift:14`、`Coordinating.swift:9`），`initialTranstion` → `initialTransition`（三处 init 参数标签）。public API 改名加 `@available(*, deprecated, renamed:)` 过渡。
- `removeAllChild` → `removeAllChildren`（复数语法），同样加 deprecation 过渡。
- `Routable` 去掉 `@MainActor`（`Routable.swift:7`）：route 是纯值，标 `@MainActor` 会让 conform 的枚举整体被隔离，Swift 6 严格并发下在非隔离上下文构造/匹配 route 非常难受。改为 `public protocol Routable: Sendable {}`。
- `Transition.PerformClosure` 去掉 `@Sendable`（`Transition.swift:5`）：已经 `@MainActor` 隔离的闭包再标 `@Sendable` 只会强迫捕获值满足 Sendable，徒增摩擦。
- `Presentable.viewController` 由 `NSViewController?` 改为非可选 `NSViewController`：可选性扩散导致 `Transition+Init` 一堆 `guard let ... else { completion?(); return }` 噪音（XCoordinator 用非可选 `UIViewController!`）。
- 删 `Transition.perform` 里无意义的 `autoreleasepool`（`Transition.swift:28`）。
- split/tab transition 里 `viewController ?? ((windowController as? NSWindowController)?.contentViewController as? ViewController)` 的 fallback 三处重复（`Transition+Init.swift:8、19、39、74`），收口到一处。
- `topPresentedViewController`（`NSViewController+Transition.swift:14-20`）的 `for` 循环里直接 `return` 实际只看第一个元素，改写为 `presentedViewControllers?.first` 递归。

---

## 五、文档同步

CLAUDE.md 已与现状脱节，需更新：

- 还在描述 4 个 target（`OpenUXKitCoordinator`/`UXKitCoordinator` 已拆出独立包）
- local-first 依赖解析模式（已删除）
- `SheetWindowManager`（将删除）、`GlobalPopover`（将删除）、`ModalWindowManager`（将删除）
- "`removeChildrenIfNeeded()` 在每次 transition 后自动调用"（实现后此描述才成立）
- 本次新增的概念（`WindowPresentable`、`AppCoordinator`、embed、菜单 validation 等）

README.md 同步更新（英文，面向公众）。

---

## 六、实施顺序

| 阶段 | 内容 | 破坏性 |
|---|---|---|
| ① 正确性修复 | 子 coordinator 泄漏、`removeChild` 身份比较、completion 丢失、`beginSheet` completion 时机、`init` completeTransition 时序、`dismiss(toRoot:)`、`canBeRemovedAsChild` 副作用 | 无 |
| ② 死代码清理 | 第一节"直接删除"全部 + deep linking 链路 + `GlobalPopover` + `ModalWindowManager` | 仅删除无人能用的 API |
| ③ 窗口一等公民 | `WindowPresentable`、`SceneCoordinator` conform、统一 sheet/show transition、`AppCoordinator` | 小（删特例重载） |
| ④ AppKit 增强 | `embed`、split/tab 细粒度 transition、`NSUserInterfaceValidations`、`animated` 实现、窗口定位/tabbing | 无（纯增量） |
| ⑤ API 改名与并发清理 | typo 改名 + deprecation、`Routable`/`PerformClosure` 并发标注、`viewController` 非可选化 | 有（deprecation 过渡） |
| ⑥ 文档同步 | CLAUDE.md、README.md | 无 |

每阶段独立提交，①+② 可合并为一次 PR。

---

## 七、实施结果（2026-06-11 完成）

全部六个阶段已落地，每阶段一个独立提交，17 条单元测试全部通过、构建零警告：

- [x] **① 正确性修复 + 测试基建**（commit `a4ca69c`）——新增 `CompletionGuard`（completion 恰好一次的结构性保证，DEBUG assert / release `Logger.fault`，handler 可注入测试）；剪枝接回三处 `performTransition` completion；`removeChild` 改 `===`；`init(initialRoute:)` 时序修正；`beginSheet` 同步 completion；`dismiss(toRoot:)` 深度优先真实现；testTarget 重建（原 Tests 目录是孤儿且 import 旧模块名）。
- [x] **② 死代码清理**（commit `9aaa2b6`）——三个 Manager 文件 + `beginModal`/`endModal`/`popover` 工厂、deep-linking 链路、`registerParent`/`childTransitionCompleted`/`asPresentable`、空扩展全部删除。
- [x] **③ 协议三层拆分**（commit `7e6dfdb`）——`Presentable`（marker）/`ViewPresentable`/`WindowPresentable`；`SceneCoordinator` 存储属性改名 `rootWindowController` 并 conform `WindowPresentable`（可进 presentables、可被自动收编/剪枝）；window 版剪枝判定（`isVisible || isMiniaturized || sheetParent`，绝不强制 loadWindow）；新增 `AppCoordinator`（挂 `NSApp.nextResponder` 之后）；`beginSheet` 统一 + `onEnd:` ModalResponse 钩子 + 对称 `endSheet`；`Container` requirement 改名 `containedViewController` 消解与 `ViewPresentable` 的重声明冲突；`Routable: Sendable`、`TransitionContext` 补 `@MainActor`；RxCocoaCoordinator 零改动（验证成立）。
- [x] **④ AppKit 增强**（commit `c3109bd`）——`embed`/`removeEmbedded`；split 细粒度（toggle/collapse/expand/insert/remove，collapse 动画路径走 animator + 动画组结束触发 completion）；tab 细粒度；窗口侧（makeKeyAndOrderFront/orderFront/orderOut/center/cascade/addTabbedWindow）；`TransitionOptions.performWithAnimation`；`.transition` mode 消费 animated；`Coordinator` conform `NSUserInterfaceValidations`（泛型 NSResponder 子类 conformance 验证可用，含 responds(to:) 运行时测试）；工厂按宿主类型拆分为 `Transition+{SplitView,TabView,Window,Embed}.swift`。
- [x] **⑤ API 改名**（commit `9859d07`）——`identifier`/`initialTransition:`/`removeAllChildren`，旧名全部保留 `@available(*, deprecated, renamed:)` 转发一个版本周期。
- [x] **⑥ 文档同步**——CLAUDE.md 重写（新协议体系、关键不变量、工厂地图）、README 重写、本文档追加实施结果。

**与原计划的偏差**（均为无害的顺序调整）：
- `PerformClosure` 去 `@Sendable` 从⑤提前到①（`@Sendable` 禁止捕获可变局部变量，阻碍①的测试编写；本就是已批准的改动）。
- `ViewCoordinator.setupNextResponder` 的对称化随③的文件重写一并完成（原计划在④）。

**遗留说明**：
- `testSceneCoordinatorWithVisibleWindowIsNotPruned` 依赖 window server（`orderFrontRegardless`），无窗口服务环境自动 `XCTSkip`。
- `Transition.route(_:on:)` 内外层 coordinator 会各自收编同一批 presentables 的已知边界行为维持现状（剪枝在两边独立生效，不泄漏），已在设计中记录。

## 八、修订：恢复全局 transition（2026-06-11，用户决策变更）

第二节第 7 条与第三节第 5 条"删除 `beginModal`/`endModal`/`popover`"的决策被推翻：这些是**全局响应、不依赖任何 View/Window 上下文**的 transition，正适合用在 `AppCoordinator`/`AppTransition` 上，与上下文绑定的 `present(mode:)` 不是冗余关系。已恢复并修复原实现的问题（`Transition+Global.swift` + 重写的两个 Manager）：

- **`ModalWindowManager`**：改为显式 LIFO session 栈（AppKit 要求 modal session 后进先出地结束，嵌套时旧字典实现会乱序）；窗口 `isReleasedWhenClosed = false` 并由 manager 强持有（修复 ARC 过释放风险）；`endModalSession()` 不再依赖 delegate 链路，直接弹栈结束 session 并关窗，`windowWillClose`（用户直接关窗）与显式 `endModal` 双路径均安全、可重入；标 `@MainActor`。session 为非阻塞设计（搭主事件循环运行），transition completion 立即触发。
- **`GlobalPopover`**：修复 `behavior` 从未设置的问题（旧默认 `.applicationDefined` 点外部不会关闭，而 `close()` 又没有对应 transition——popover 一旦显示永远关不掉）；transition 暴露 `behavior` 参数默认 `.transient`；新增 `.closePopover()` transition；重复 show 先关旧 popover；标 `@MainActor`。
- 两个工厂的 `presentables` 现在包含 presentable，模态/popover 展示的 coordinator 会被正常收编与剪枝。
- 新增测试：modal session LIFO 栈、popover show/close（依赖 window server 的断言带 `XCTSkip` 降级）。

**追加（2026-06-12）：阻塞式 `runModal` 家族**——`runModal(_:onEnd:)`（ViewPresentable / WindowPresentable 双重载）、`stopModal()`、`stopModal(withCode:)`、`abortModal()`。与 `beginModal`（非阻塞 session）互补：`runModal` 在 perform 闭包内阻塞直到 modal 循环结束，completion 与 `.multiple` 链后续步骤在 modal 结束后才执行，`ModalResponse` 经 `onEnd:` 交付。Manager 层用 `willCloseNotification` 观察（不占用窗口 delegate）兜底「用户直接关窗」→ `stopModal(withCode: .cancel)`，并在 `runModal` 返回后先移除观察再关窗，避免向下一个 modal session 泄漏 stale stop 标记。`stop(_:)` 刻意未包装：它是通用 run loop 停止，无 modal 运行时会终止主事件循环，非 modal 专属语义。测试用挂在 `.modalPanel` mode 的 Timer 从循环内部停止 + 安全 abort 定时器防挂死。
