# 状态恢复与 NSDocument 集成方案

> 2026-07-26 · 设计方案，尚未实现

## 结论先行

**状态恢复值得做，是这个库相对 iOS 版最有差异化价值的能力**，但它需要新增一个协议、一个注册表，并要求 route 可编码——不是纯粹补 API。核心障碍有四个，其中两个是结构性的（见下）。

**NSDocument 集成比预想的小得多。** 查证 AppKit 契约后发现，它基本不需要新类型：`NSDocumentController` 本身已经承担了文档型应用的窗口恢复，需要的是一份「谁持有 coordinator」的约定和一处生命周期钩子。建议降级为「文档 + 小改动」，不作为大工程排期。

两项都建议在状态恢复之后再动 NSDocument，因为后者的恢复路径依赖前者的结论。

## 一、状态恢复

> 本节的方案已由提案 [`draft-scene-state-restoration.md`](Evolutions/draft-scene-state-restoration.md) 取代：要存的 route 改由子类显式给出，恢复时在入口里直接解码，窗口控制器的编码调用由库在运行时接住。下文保留作为调研记录。

### AppKit 的机制

查证自官方指南《Restoring your app's state with AppKit》。整套机制由三部分组成：

**1. 窗口注册**

```swift
window.identifier = NSUserInterfaceItemIdentifier("MainWindow")
window.setFrameAutosaveName("MainWindow")
window.restorationClass = WindowRestorationHandler.self
window.isRestorable = true
```

外加 app delegate 必须声明：

```swift
func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
```

**2. 编码**

AppKit 在退出前调用**窗口控制器**的 `encodeRestorableState(with:)`。状态变化时由代码主动调 `invalidateRestorableState()` 告知 AppKit「存档过期了」，AppKit 才会重新编码。

**3. 恢复**

重启时，AppKit 对上次每个打开过的窗口调用 restoration class 的静态方法：

```swift
static func restoreWindow(
    withIdentifier identifier: NSUserInterfaceItemIdentifier,
    state: NSCoder,
    completionHandler: @escaping (NSWindow?, Error?) -> Void
)
```

该方法负责按 identifier 重建窗口控制器并回传窗口。**窗口建好后，AppKit 再调用新窗口控制器的 `restoreState(with:)`** 解码状态。

注意：强制退出会让 macOS 丢弃存档，这是系统行为，测试时必须用 Command-Q 正常退出。

### 为什么和 Coordinator 特别契合

在这个库里，「一个窗口现在处于什么状态」几乎就等于「它的 `SceneCoordinator` 走到了哪个 route」。所以恢复可以归约为一句话：

> 重建 coordinator，然后重放它上次所在的 route。

用户不需要手写「选中项 / 标签页 / 编辑器是否打开」这类逐字段的编解码（官方示例里那一大段就是在做这件事）——route 本身已经是那个状态的压缩表示。这是 coordinator 模式在 macOS 上能拿到的实际红利。

### 四个障碍

**① route 不可编码。** `Routable` 目前只要求 `Sendable`，编不进 `NSCoder`。

**② coordinator 不记录当前 route。** `completeTransition(for:)` 拿得到 route，但没有存下来，所以「上次在哪」这个信息现在不存在。

**③ 恢复入口是静态的。** `restoreWindow(withIdentifier:state:completionHandler:)` 是 `static func`，拿不到任何实例上下文，也无法知道用户的 coordinator 该怎么构造（依赖注入、初始化参数都在库外）。必须有一张 identifier → 构造闭包的注册表。

**④ AppKit 只问窗口和窗口控制器，不遍历响应链。** 这一条是结构性的：coordinator 虽然被插进了响应链，但 AppKit 的状态恢复**不**沿链走，只调用 window 和 windowController 的 `encodeRestorableState`。因此 coordinator 的状态必须由窗口控制器转发出去，库无法在用户不改窗口控制器的前提下透明接管。

### 方案

分四块，按依赖顺序：

**A. 可恢复的 route**

```swift
public protocol RestorableRoute: Routable, Codable {}
```

编码时用 `JSONEncoder` 编成 `Data` 再 `coder.encode(_:forKey:)`，避免要求用户实现 `NSCoding`。恢复相关的 API 全部约束在 `Route: RestorableRoute` 上，不影响现有的 `Routable` 用法。

**B. 记录当前 route**

`Coordinator` 增加 `public private(set) var currentRoute: Route?`，在 `completeTransition(for:)` 中写入。这本身也是个独立的小改进——目前外部无法查询 coordinator 的当前位置。

**C. 编解码入口**

`SceneCoordinator` 提供一对方法，供窗口控制器转发：

```swift
extension SceneCoordinator where Route: RestorableRoute {
    open func encodeRestorableRoute(with coder: NSCoder)
    open func restoreRoute(with coder: NSCoder)   // 解码后 trigger 该 route
}
```

再提供一个**可选**基类，替已经在用库的人省掉样板：

```swift
open class CoordinatedWindowController: NSWindowController {
    // encodeRestorableState / restoreState 转发给关联的 coordinator
}
```

强调「可选」：不用它的人自己在窗口控制器里调那两个方法即可，库不强制继承。

**D. 重建注册表**

```swift
@MainActor
public final class SceneRestorationRegistry {
    public static let shared: SceneRestorationRegistry
    public func register(
        _ identifier: NSUserInterfaceItemIdentifier,
        makeCoordinator: @escaping @MainActor () -> any WindowPresentable
    )
}

public final class SceneRestorationHandler: NSObject, NSWindowRestoration {
    // 查注册表 → 构造 coordinator → 回传其窗口
}
```

用户在启动时注册一次（通常在 app delegate 或 AppCoordinator 的初始化里），把 identifier 和「怎么造这个 coordinator」绑定起来。这是绕开障碍③的唯一办法——静态入口必须有地方查。

### 待你决定的问题

1. **route 编码用 `Codable` 还是让用户实现 `NSCoding`？** 我倾向 `Codable`（现代、多数 enum 自动合成），代价是多一层 `Data` 转换。
2. **恢复的粒度：只恢复 scene 级 route，还是整棵 coordinator 树？** 我倾向只恢复 scene 级——子 coordinator 由 route 重放时自然重建，试图序列化整棵树会把库拖进一个很深的坑。
3. **`invalidateRestorableState()` 谁来调？** 可以在 `completeTransition` 里自动调（省心，但每次转场都标脏），也可以交给用户显式调。我倾向自动，因为转场本来就不频繁。
4. **是否提供 `CoordinatedWindowController` 基类？** 增加 API 面，但能显著减少样板。

### 工作量估计

四块里 A、B 很小；C 中等；D 需要仔细处理注册时机和生命周期。加上测试（状态恢复很难自动化测——AppKit 的存档流程依赖真实的退出重启，只能测编解码本身和注册表逻辑，端到端要手测）。

## 二、NSDocument 集成

### 查证到的契约

- 「Documents create and manage one or more window controllers and are in turn managed by a document controller.」——**窗口控制器归 NSDocument 所有**。
- `makeWindowControllers()` 是创建初始窗口控制器的钩子，创建后必须用 `addWindowController(_:)` 注册。
- 窗口关闭时，**document 先于 window delegate 被征询是否批准关闭**。
- `NSDocumentController` 本身已经 conform `NSWindowRestoration`——文档型应用的窗口恢复由它接管，不走自定义 restoration class。

### 结论：不需要新类型

最后一条最关键：**文档型应用的恢复路径与第一节的方案是并行的两条路**，不是要在其上再叠一层。文档型应用不需要注册表，NSDocumentController 会根据文档 URL 自己重开文档。

所以这一项要做的其实只有三件小事：

**1. 一份所有权约定（文档）**

在 `makeWindowControllers()` 里创建 `SceneCoordinator`，把它的 `rootWindowController` 交给 document，并由 **document 强引用持有 coordinator**：

```swift
final class MyDocument: NSDocument {
    private var sceneCoordinator: MySceneCoordinator?

    override func makeWindowControllers() {
        let coordinator = MySceneCoordinator(document: self)
        sceneCoordinator = coordinator
        addWindowController(coordinator.rootWindowController)
    }
}
```

这与库现有的规则一致（CLAUDE.md 已写明「窗口为复用而隐藏时算可移除，其所有者必须自行持有 coordinator」），只是没人把它落到文档场景上。

**2. 检查窗口关闭剪枝是否与文档关闭审批冲突**

我刚加的 `rootWindowWillClose()` 会在窗口关闭时把 coordinator 从父节点摘掉。文档场景下窗口关闭要先经 document 批准，两者时序需要实测确认没有打架。`rootWindowWillClose()` 是 open 的，最坏情况下文档场景可以覆盖掉——但更希望默认行为就是对的。

**3. 可能需要的一个便利入口**

`SceneCoordinator` 加一个 `weak var document: NSDocument?` 之类的关联，方便 route 处理时拿到文档。这个可有可无，取决于是否想让库对文档型应用有感知——也可能完全不必，用户自己在子类里存就行。

### 待你决定的问题

1. **是否要库对 NSDocument 有感知**，还是纯粹靠文档约定？我倾向后者——AppKit 的文档架构已经很完整，库插进去只会增加耦合。
2. 如果只做文档，这一项就不是「大工程」，可以随时并入其他改动。

## 三、建议顺序

1. **先做 B（记录 currentRoute）** ——独立小改进，本身有用，且是状态恢复的前提。
2. **再做 A + C** ——可恢复 route 与编解码入口，这一步做完就能手动接上 AppKit 的恢复流程。
3. **然后 D** ——注册表与恢复入口，补齐非文档型应用的自动恢复。
4. **NSDocument 那三件小事** ——放在最后，因为第 2 步的结论会影响文档里怎么写。

真正需要你拍板的是第一节末尾那四个问题，尤其是 route 编码方式和恢复粒度——它们决定了 API 形状，定下来之后实现是直的。
