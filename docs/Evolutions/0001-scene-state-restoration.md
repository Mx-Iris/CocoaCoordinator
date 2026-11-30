# 0001 - 窗口状态恢复

- **状态**: Implemented
- **作者**: JH
- **创建日期**: 2026-11-30
- **最后更新**: 2026-11-30
- **所属愿景**: 无
- **关联提案**: 无。前置设计见 [`StateRestorationAndDocumentPlan.md`](../StateRestorationAndDocumentPlan.md) 第一节，本提案取代其中「状态恢复」部分的方案
- **实现分支 / PR**: `feature/scene-state-restoration`
- **配套文档**: 使用指南见 [`README.md`](../../README.md)「State Restoration」一节；不另写实现说明，维护约束在 [`CLAUDE.md`](../../CLAUDE.md) 的不变量里
- **网页版**: 同目录同名的 `.html`

## 摘要

让 `SceneCoordinator` 管理的窗口在 App 重启后经 AppKit 的状态恢复机制重建。用户给 scene 设一个 `restorationIdentifier`，并在子类里用 `restorationRoute` 给出「能重建当前内容的那个 route」；退出前库把这个 route 用 `Codable` 编码进 AppKit 的存档。重启时，AppKit 调用库的恢复入口，库按 identifier 找到 `AppCoordinator` 上注册的构造闭包，把解出的 route 当作 `initialRoute` 建出新的 scene，并把它挂到 `AppCoordinator` 下。AppKit 只向窗口控制器要状态，库用 FrameworkToolbox 的 `DynamicSubclass` 在运行时替换窗口控制器实例的 `encodeRestorableState(with:)`，用户不必继承基类，也不用手写转发。整个功能挂在默认关闭的 package trait `StateRestoration` 下：不开启的使用方既不编译这部分代码，也不会拉取 FrameworkToolbox。只覆盖非文档型窗口；NSDocument 集成另行处理。

## 动机

AppKit 的窗口恢复要求每个窗口做四件事：设 `identifier`、设 `restorationClass`、在窗口控制器的 `encodeRestorableState(with:)` 里存状态、在 restoration class 的静态方法里重建窗口。今天用这个库的 App 想恢复窗口，四件事都得手写，而且库帮不上忙：

- **coordinator 不在 AppKit 收集状态的对象之列。** AppKit 只收集窗口、窗口的 delegate、窗口控制器和文档的状态（见「前期调研」），coordinator 虽然插在响应链里，也收不到 `encodeRestorableState(with:)`。
- **恢复入口是静态方法，拿不到 coordinator 的构造方式。** 构造 scene 需要的依赖都在库外，库里没有任何地方能把 identifier 映射回「怎么造这个 scene」。
- **route 不可编码。** `Routable` 只要求 `Sendable`（`Sources/CocoaCoordinator/Routers/Routable.swift`），编不进 `NSCoder`。
- **仓库里没有任何恢复相关代码**：`restorationClass`、`encodeRestorableState`、`NSWindowRestoration` 在 `Sources/` 下零匹配。

在这个库里，窗口显示什么由 scene 的 route 决定，所以「存窗口状态」可以归约为「存一个能重建状态的 route」，用户不必逐字段编解码。这是 coordinator 模式在 macOS 上能拿到的实际好处，也是本库相对 UIKit 版 XCoordinator 的差异化能力。

## 前期调研

### AppKit 的契约（macOS 27.2 SDK，`AppKit.framework/Headers/NSWindowRestoration.h`）

- 恢复入口 `+restoreWindowWithIdentifier:state:completionHandler:` 标了 `NS_SWIFT_UI_ACTOR`，在 Swift 里是 `@MainActor`。
- 传给恢复入口的 coder 是「the combined restorable state of the window, its delegate, the window controller, and any document」。**窗口控制器存下的数据在恢复入口里就能解出来**，不必等 AppKit 之后再调新窗口控制器的 `restoreState(with:)`。
- 完成回调「may invoke the completion handler before or after the method returns, and on any queue」；恢复时「not necessary or recommended … to order restored windows onscreen」——上屏由 AppKit 决定（窗口可能是最小化的）。
- 识别不了的窗口，应以 `nil` 窗口调用完成回调。
- `encodeRestorableStateWithCoder:` 在主线程调用，覆写时要调 super；另有 10.13 起的 `encodeRestorableStateWithCoder:backgroundQueue:` 变体。
- `isRestorable` 对带标题栏的窗口默认为 `YES`。
- `NSApplicationDidFinishRestoringWindowsNotification` 在所有完成回调调用之后发出；它总在 `NSApplicationWillFinishLaunching` 之后，可能在 `NSApplicationDidFinishLaunching` 之前或之后。
- `-[NSWindowController setDocument:]` 会把窗口的 restoration class 设成 `NSDocumentController`：**文档窗口走另一条恢复路径**，与本提案互不干扰。
- 窗口 delegate 另有 `window(_:willEncodeRestorableState:)` / `window(_:didDecodeRestorableState:)`（`NSWindow.h:892`、`896`）。

### 现状代码

- `Coordinator.init(initialRoute:)` 在初始化器里同步执行初始 route 的转场（`Sources/CocoaCoordinator/Coordinators/Coordinator.swift:15`）。
- `SceneCoordinator.init(windowController:initialRoute:)`（`SceneCoordinator.swift:14`）持有 `rootWindowController`，并注册了窗口关闭的通知观察（`SceneCoordinator.swift:53`）。
- 子 coordinator 的自动移除：`removeChildrenIfNeeded()`（`Coordinator.swift:80`）经 `canBeRemovedAsChild()`（`Coordinator.swift:158`）判断；scene 一侧看已加载窗口的 `isVisible || isMiniaturized || sheetParent != nil`（`WindowPresentable.swift`）。**AppKit 还没让它上屏的窗口会被判为可移除。**
- `AppCoordinator` 在每次转场前把转场里的 coordinator 加为子节点（`AppCoordinator.swift:17`）。
- 库约定从不碰窗口的 delegate（`CLAUDE.md` 中 `runModal` 一条）。
- 现有日志是手写的 `os.Logger`（`Sources/CocoaCoordinator/Utils/Logging.swift:3`）。

### FrameworkToolbox 的 `ObjCRuntimeToolbox`（0.21.0，本机 `Personal/Library/Multi/FrameworkToolbox`）

- `@DynamicSubclassHook(of:prefix:suffix:adopts:)` 加 `@DynamicSubclassOverride(_:)`：按实例换 isa，生成引用计数的 `install(on:)` / `uninstall(from:)`，方法体里用 `callSuper(...)` 调原实现（`Sources/ObjCRuntimeToolbox/DynamicSubclassHookMacro.swift`）。
- 动态子类派生自 `DynamicSubclass.originalClass(of:)`，即**实例的真实类**；用户自己在窗口控制器子类里覆写的 `encodeRestorableState(with:)` 仍经 `callSuper` 调到。
- 拒绝装在已被 KVO 观察的实例上：检测到 `NSKVONotifying_` 前缀就打日志，DEBUG 下 `assertionFailure`（`DynamicSubclass.swift:436`–`450`）。
- hook 方法不能标 `@MainActor`，容器在没有隔离的上下文里被调用；selector 的首个参数标签不是 `_` 时，要显式写 selector。
- 产品 `ObjCRuntimeToolbox` 是 `.dynamic` 库，target 只依赖宏插件（宏经 swift-syntax 编译）；包的 tools 版本 6.2，最低 macOS 10.15。

### Package trait（SE-0450 原文、SwiftPM 与 Xcode 发布记录）

- SE-0450「Package traits」在 Swift 6.1 实现。包在 manifest 里用 `traits:` 声明 trait，用 `.default(enabledTraits:)` 定默认开启哪些；target 依赖写 `.product(name:package:condition: .when(traits: [...]))`；代码里用 `#if <TraitName>` 判断。
- 使用方开启：`.package(url:from:traits: ["StateRestoration"])`；命令行用 `--traits <名字>`、`--enable-all-traits`、`--disable-default-traits`（本机 Swift 6.4.2 的 `swift build --help` 已核对）。
- SE-0450 原文说 trait 只在依赖解析之后才起作用，没开启的可选依赖仍会被拉取；SwiftPM #8852（2025-07，回合进 6.2）改为「trait 保护的依赖不参与解析」。6.4.x 又修了几处边角：依赖经 `path:` 或 `branch:` 引入、或者 trait 请求来自更深层的包时，解析可能失败（#10755、#10754）。
- Xcode 26.4 起可以在 Package Dependencies 面板里给依赖开启 trait（发布说明 141748785），App 工程也能用。
- SE-0450：生成文档时只看得到实际编译的代码，文档工具应开启全部 trait。
- swift-tools-version 升到 6.x 后，target 默认按 Swift 6 语言模式编译；本库现在是 5.9、Swift 5 模式，要用 `swiftLanguageModes: [.v5]` 保持原样（推测，步骤 1 构建时确认）。

### 被证伪或放弃的假设

- **协议做不到自动转发编码调用。** AppKit 通过 Objective-C 方法表调 `encodeRestorableState(with:)`，协议扩展里的同名方法进不了这张表，也不能标 `@objc`。原因与 [`PresentationCallbackDispatch.md`](../PresentationCallbackDispatch.md) 记录的回调失效相同。
- **「重放最后一个完成的 route」不能代表窗口状态。** route 是命令，最后一个可能是 `.dismiss`、切换侧栏或弹出 sheet。

### 尚未验证（推测）

- AppKit 真实退出时，`encodeRestorableState(with:backgroundQueue:)` 的默认实现会不会再调 `encodeRestorableState(with:)`。如果不会，hook 要连同这个变体一起覆写。步骤 5 手测确认。
- 恢复出的窗口具体在哪一刻上屏。步骤 4 的「等待上屏期间不移除」按「`didFinishRestoringWindows` 之后的下一个主线程轮次」收尾，步骤 5 手测确认这个时机足够晚。

## 提议方案

1. **scene 声明自己可恢复。** `SceneCoordinator` 新增可写属性 `restorationIdentifier`。设了值，库就给根窗口设 `identifier`、`restorationClass`、`isRestorable`，并在根窗口控制器上装编码 hook。
2. **子类给出要存的 route。** `SceneCoordinator` 新增 `open var restorationRoute: Route?`，默认 `nil`：只恢复窗口本身（位置、大小、标签页），内容来自构造闭包里的默认 route。只有 `Route` 遵守 `Codable` 时才会被存下。
3. **编码由 hook 完成。** hook 替换窗口控制器实例的 `encodeRestorableStateWithCoder:`：先 `callSuper`，再把 `restorationRoute` 用 `JSONEncoder` 编成 `Data`，以固定 key 写进 coder。
4. **转场完成后自动标记存档过期。** 开启恢复的 scene 每次转场完成都调 `rootWindowController.invalidateRestorableState()`。route 之外的状态变了（比如列表里的选中项），由用户自己调这个 AppKit 方法。
5. **在 `AppCoordinator` 上注册构造闭包。** `registerSceneRestoration(_:routeType:makeScene:)` 把 identifier 绑到「给一个可选的 route，返回一个 scene」的闭包上，route 类型在注册时就确定，所以解码是强类型的。
6. **恢复入口。** 库的 restoration class 查注册表、解码 route（失败就当作 `nil`）、调用构造闭包、把 scene 加为 `AppCoordinator` 的子节点，再把窗口交给 AppKit。
7. **等待上屏期间不移除。** 恢复出的 scene 在恢复流程结束前不参与子节点的自动移除，避免窗口还没上屏就被释放。
8. **route 直接用 `Codable` 约束**，不另设 `RestorableRoute` 协议。
9. **整个功能挂在 package trait `StateRestoration` 下，默认关闭。** 对 FrameworkToolbox 的依赖只在开启时生效；第 1–7 条的代码（包括 `SceneCoordinator`、`AppCoordinator` 上新增的公开成员）都包在 `#if StateRestoration` 里。不开启的使用方编译出的库与今天相同。

### 非目标

- NSDocument 窗口：它们由 `NSDocumentController` 恢复，另行处理（前置设计第二节）。
- 恢复整棵 coordinator 树：子 coordinator 在重放 route 时自然重建。
- 恢复 sheet、popover、模态窗口。
- 自动追踪 route 之外的界面状态。
- 原方案里的 `currentRoute` 记录：要存的 route 改由子类给出，不再需要它。
- 把现有的 `os.Logger` 日志换成 FrameworkToolbox 的日志宏：另起改动。

## 改动地图

| 文件 / 类型 | 动作 | 改什么 | 为什么 | 步骤 |
|---|---|---|---|---|
| `Package.swift` | 修改 | tools 版本 5.9 → 6.1，加 `swiftLanguageModes: [.v5]`；声明 trait `StateRestoration` 与 `.default(enabledTraits: [])`；加 FrameworkToolbox 依赖（远端 `from: "0.21.0"`，与其它依赖它的包写法一致）；`CocoaCoordinator` target 以 `condition: .when(traits: ["StateRestoration"])` 依赖 `ObjCRuntimeToolbox` | 功能可选，不开启就不拉依赖 | 1 |
| `Sources/CocoaCoordinator/Restoration/SceneRestorationCoding.swift` · `SceneRestorationCoding` | 新增 | 存档 key、route 与 `NSData` 互转（`JSONEncoder` / `JSONDecoder`，安全解码 `decodeObject(of: NSData.self, forKey:)`） | 编码与恢复两端共用一套格式 | 2 |
| `Sources/CocoaCoordinator/Restoration/SceneRestorationEncodingHook.swift` · `SceneRestorationEncodingHook` | 新增 | `@DynamicSubclassHook(of: NSWindowController.self, prefix: "CocoaCoordinator", suffix: "SceneRestoration")`，覆写 `encodeRestorableStateWithCoder:`；窗口控制器上的关联对象保存弱引用编码闭包 | AppKit 只向窗口控制器要状态 | 2 |
| `Sources/CocoaCoordinator/Coordinators/SceneCoordinator.swift` · `SceneCoordinator` | 修改 | 新增 `restorationIdentifier`（`didSet` 时配置窗口、装 hook）、`restorationRoute`；`deinit` 卸 hook；`performTransition` 完成时标记存档过期 | scene 声明可恢复、给出 route | 2 |
| `Sources/CocoaCoordinator/Restoration/SceneRestorationRegistry.swift` · `SceneRestorationRegistry` | 新增 | internal，`[NSUserInterfaceItemIdentifier: Entry]`，`Entry` 是 `(NSCoder) -> NSWindow?`；记录恢复流程是否已结束 | 静态恢复入口要有地方查 | 3 |
| `Sources/CocoaCoordinator/Restoration/SceneRestorationHandler.swift` · `SceneRestorationHandler` | 新增 | `@objc(CocoaCoordinatorSceneRestorationHandler) final class SceneRestorationHandler: NSObject, NSWindowRestoration` | AppKit 的恢复入口 | 3 |
| `Sources/CocoaCoordinator/Coordinators/AppCoordinator.swift` · `AppCoordinator` | 修改 | 新增 `registerSceneRestoration(_:routeType:makeScene:)` | 注册构造闭包，并由 app coordinator 持有恢复出的 scene | 3 |
| `Sources/CocoaCoordinator/Coordinators/SceneCoordinator.swift` · `SceneCoordinator` | 修改 | internal 标记 `isAwaitingRestorationCompletion`，恢复流程结束后的下一个主线程轮次清除 | 窗口上屏前不被移除 | 4 |
| `Sources/CocoaCoordinator/Coordinators/Coordinator.swift` · `canBeRemovedAsChild()` | 修改 | 带标记的 scene 返回 `false` | 同上 | 4 |
| `Tests/CocoaCoordinatorTests/SceneRestorationTests.swift` | 新增 | 编码、恢复、注册表、等待上屏的测试（`NSKeyedArchiver` 充当 coder，无需上屏）；整文件包在 `#if StateRestoration` 里 | 锁住行为；trait 关闭时测试 target 照常编译 | 2–4 |
| `Tests/CocoaCoordinatorTests/SceneRestorationTests.swift`（测试替身） | 新增 | 可编码的测试 route、记录调用的窗口控制器、可恢复的测试 scene；放在这个文件里而不是 `TestSupport.swift`，跟着它一起受 trait 判断 | 测试替身 | 2 |
| `Sources/CocoaCoordinator/Restoration/*.swift`、`SceneCoordinator.swift`、`AppCoordinator.swift`、`Coordinator.swift` 中的新增部分 | 修改 | 整文件或新增成员包在 `#if StateRestoration` 里 | trait 关闭时不编译 | 2–4 |
| `README.md` | 修改 | 新增「State restoration」一节，含开启 trait 的写法（SwiftPM 与 Xcode 26.4 面板） | 使用方需要知道怎么接 | 6 |
| `CLAUDE.md` | 修改 | 构建命令补 `--traits StateRestoration` 的变体；架构与不变量：restoration class 的 Objective-C 类名不得改、hook 必须在 KVO 之前装、注册必须早于 AppKit 恢复窗口、恢复代码一律留在 trait 判断里 | 维护时会踩 | 6 |
| `docs/StateRestorationAndDocumentPlan.md` | 修改 | 第一节开头注明已由本提案取代 | 避免两份方案并存 | 现在 |
| `docs/Evolutions/README.md` | 新增 | 提案索引与项目类型 | 提案流程要求 | 现在 |

## 架构图

改了什么：

```text
Package.swift
  ~ swift-tools-version 5.9 -> 6.1, swiftLanguageModes: [.v5]
  + traits: [StateRestoration], default: []
  + .package(FrameworkToolbox)                       // ObjCRuntimeToolbox (dynamic, macro-only target)
  + CocoaCoordinator -> ObjCRuntimeToolbox  when(traits: [StateRestoration])

Sources/CocoaCoordinator/                            // every + / ~ below is inside #if StateRestoration
├── Coordinators/
│   ├── Coordinator.swift        ~ canBeRemovedAsChild(): false while a restored scene awaits restoration completion
│   ├── SceneCoordinator.swift   ~ + restorationIdentifier { didSet: configure window, install hook }
│   │                            ~ + open var restorationRoute: Route?
│   │                            ~ performTransition completion: invalidateRestorableState()
│   └── AppCoordinator.swift     ~ + registerSceneRestoration(_:routeType:makeScene:)
└── + Restoration/
    ├── + SceneRestorationCoding.swift         route <-> NSData, archive key
    ├── + SceneRestorationEncodingHook.swift   @DynamicSubclassHook(of: NSWindowController.self)
    ├── + SceneRestorationRegistry.swift       identifier -> (NSCoder) -> NSWindow?
    └── + SceneRestorationHandler.swift        @objc(CocoaCoordinatorSceneRestorationHandler), NSWindowRestoration
```

编码（退出前，或存档被标记过期之后）：

```text
AppKit
└── windowController.encodeRestorableState(with: coder)       // isa = _ObjCRuntimeToolbox_CocoaCoordinator_<Class>_SceneRestoration
    └── + SceneRestorationEncodingHook.encodeRestorableState(_:)
        ├── callSuper(coder)                                   // user's own override, then NSWindowController
        └── MainActor.assumeIsolated
            └── associated encoder closure (weak scene)
                └── scene.restorationRoute -> JSONEncoder -> NSData
                    └── coder.encode(data, forKey: SceneRestorationCoding.routeKey)
```

恢复（重启，在 `willFinishLaunching` 与 `didFinishRestoringWindows` 之间）：

```text
AppKit
└── + SceneRestorationHandler.restoreWindow(withIdentifier:state:completionHandler:)
    └── + SceneRestorationRegistry.entry(for: identifier)
        ├── none -> completionHandler(nil, nil)
        └── entry(state)
            ├── decode NSData -> JSONDecoder -> SceneRoute?        // failure -> nil
            ├── makeScene(restoredRoute)                           // user closure
            │   └── SceneCoordinator.init(windowController:initialRoute:)   // runs the route synchronously
            ├── appCoordinator.addChild(scene)
            ├── scene.isAwaitingRestorationCompletion = true
            └── completionHandler(scene.windowController.window, nil)

NSApplication.didFinishRestoringWindowsNotification
└── next main-actor turn: clear isAwaitingRestorationCompletion on every restored scene
```

## 详细设计

### trait 与 manifest

本库的 `Package.swift`（只列变化的部分）：

```swift
// swift-tools-version:6.1

let package = Package(
    name: "CocoaCoordinator",
    platforms: [.macOS(.v11)],
    products: [ /* unchanged */ ],
    traits: [
        .trait(
            name: "StateRestoration",
            description: "Restores SceneCoordinator windows through AppKit state restoration. Adds a dependency on FrameworkToolbox."
        ),
        .default(enabledTraits: []),
    ],
    dependencies: [
        .package(url: "https://github.com/ReactiveX/RxSwift", from: "6.0.0"),
        .package(url: "https://github.com/Mx-Iris/FrameworkToolbox", from: "0.21.0"),
    ],
    targets: [
        .target(
            name: "CocoaCoordinator",
            dependencies: [
                .product(
                    name: "ObjCRuntimeToolbox",
                    package: "FrameworkToolbox",
                    condition: .when(traits: ["StateRestoration"])
                ),
            ]
        ),
        // RxCocoaCoordinator and the test target unchanged
    ],
    swiftLanguageModes: [.v5]
)
```

使用方开启：

```swift
.package(url: "https://github.com/Mx-Iris/CocoaCoordinator", from: "<next minor>", traits: ["StateRestoration"])
```

Xcode App 工程在 Package Dependencies 面板里勾选 `StateRestoration`（Xcode 26.4 起）。本仓库自己开发时用 `swift build --traits StateRestoration` / `swift test --traits StateRestoration`。

源码里，`Restoration/` 下每个文件整体包在 `#if StateRestoration` … `#endif` 里，`SceneCoordinator`、`AppCoordinator`、`Coordinator` 里新增的成员和判断也各自包在里面。

### 使用方的三个调用点

最简单——只恢复窗口本身，内容走默认 route：

```swift
let scene = InspectorSceneCoordinator(windowController: InspectorWindowController(), initialRoute: .overview)
scene.restorationIdentifier = "Inspector"
```

最常见——子类给出要存的 route：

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
```

启动时注册（必须早于 AppKit 恢复窗口，即最迟在 `applicationWillFinishLaunching(_:)` 里）：

```swift
func applicationWillFinishLaunching(_ notification: Notification) {
    appCoordinator.registerSceneRestoration("Library", routeType: LibraryRoute.self) { restoredRoute in
        LibrarySceneCoordinator(
            windowController: LibraryWindowController(),
            initialRoute: restoredRoute ?? .list
        )
    }
}
```

### 公开 API

```swift
// SceneCoordinator.swift
open class SceneCoordinator<Route: Routable, Transition: TransitionProtocol>: Coordinator<Route, Transition>, WindowPresentable
    where Transition.WindowController: NSWindowController, Transition.ViewController: NSViewController {

    /// Identifies the scene's window to AppKit state restoration.
    ///
    /// Setting it marks the root window restorable, points its restoration class at
    /// the library, and starts saving `restorationRoute` with the window's state. The
    /// same identifier must be registered with
    /// `AppCoordinator.registerSceneRestoration(_:routeType:makeScene:)`.
    /// Setting it loads the root window if it is not loaded yet.
    public var restorationIdentifier: NSUserInterfaceItemIdentifier? { didSet { … } }

    /// The route that rebuilds the window's current content when the app relaunches.
    ///
    /// Return the route that leads to the current state, not the route that ran
    /// last: routes are commands, and the last one may have been a dismissal or a
    /// sheet. `nil`, the default, restores only the window itself; its content then
    /// comes from the route the registered closure passes to the initializer. Saved
    /// only when `Route` conforms to `Codable`.
    open var restorationRoute: Route? { nil }
}

// AppCoordinator.swift
extension AppCoordinator {
    /// Registers how to rebuild a restorable scene when AppKit restores its window.
    ///
    /// Call it before AppKit restores windows — no later than
    /// `applicationWillFinishLaunching(_:)`. The closure receives the decoded
    /// `restorationRoute`, or `nil` when none was saved or it no longer decodes, and
    /// returns the scene; the app coordinator adds the scene as a child.
    public func registerSceneRestoration<SceneRoute: Routable & Codable>(
        _ identifier: NSUserInterfaceItemIdentifier,
        routeType: SceneRoute.Type = SceneRoute.self,
        makeScene: @escaping @MainActor (_ restoredRoute: SceneRoute?) -> any WindowPresentable & Coordinating
    )
}
```

先例：`restorationIdentifier` 对应 UIKit 的 `UIViewController.restorationIdentifier`，类型取 AppKit 窗口标识用的 `NSUserInterfaceItemIdentifier`；`register…(_:…:)` 的形状对应 AppKit 的 `NSCollectionView.register(_:forItemWithIdentifier:)` 一类按 identifier 注册的 API。

### 编码 hook

```swift
@DynamicSubclassHook(of: NSWindowController.self, prefix: "CocoaCoordinator", suffix: "SceneRestoration")
struct SceneRestorationEncodingHook {
    @DynamicSubclassOverride("encodeRestorableStateWithCoder:")
    func encodeRestorableState(_ coder: NSCoder) {
        callSuper(coder)
        MainActor.assumeIsolated {
            SceneRestorationCoding.encodeRoute(of: base, into: coder)
        }
    }
}
```

- **scene 怎么被找到**：`restorationIdentifier` 的 `didSet` 用 `objc_setAssociatedObject` 在窗口控制器上挂一个盒子，里面是弱引用 scene 的编码闭包 `@MainActor () -> Data?`。scene 是泛型类，闭包把类型擦掉。
- **编码**：`restorationRoute` 为 `nil`，或 `Route` 不遵守 `Encodable`（`as? any Encodable` 判断），就什么都不写。
- **装与卸**：只给设了 `restorationIdentifier` 的 scene 装；改成 `nil` 或 scene 释放时卸。`install` / `uninstall` 是引用计数的，同一个窗口控制器被两个 scene 用时不会提前恢复 isa。
- **KVO**：装之前看 `object_getClass(windowController)` 的类名，含有 `NSKVONotifying_` 就不装，打一条 fault 日志（窗口本身仍会恢复，只是不存 route）。必须是「含有」而不是「以它开头」：Swift 类被 KVO 观察后，运行时类名是 `..NSKVONotifying_<Module>.<Type>`。
- **主线程**：AppKit 在主线程调这个方法；hook 方法不能标 `@MainActor`，所以在方法体里用 `MainActor.assumeIsolated`。

### 窗口配置

`restorationIdentifier` 设为非 `nil` 时：

```swift
let window = rootWindowController.window        // loads the window
window?.identifier = restorationIdentifier
window?.restorationClass = SceneRestorationHandler.self
window?.isRestorable = true
```

设回 `nil` 时把 `restorationClass` 清掉、`isRestorable` 设为 `false`。

### 恢复入口与注册表

```swift
@objc(CocoaCoordinatorSceneRestorationHandler)
final class SceneRestorationHandler: NSObject, NSWindowRestoration {
    static func restoreWindow(
        withIdentifier identifier: NSUserInterfaceItemIdentifier,
        state: NSCoder,
        completionHandler: @escaping (NSWindow?, (any Error)?) -> Void
    ) {
        completionHandler(SceneRestorationRegistry.shared.restoreWindow(withIdentifier: identifier, state: state), nil)
    }
}
```

- **类名不能改。** AppKit 把 restoration class 的名字存进存档，改名后旧存档就找不到入口。用显式的 `@objc(...)` 名字把它与 Swift 模块名、类型名脱钩。
- **注册表**是 `@MainActor` 的单例，键是 identifier，值是注册时就绑定了 route 类型的闭包 `(NSCoder) -> NSWindow?`。闭包弱引用 `AppCoordinator`；`AppCoordinator` 已释放时按「识别不了」处理。
- **解码失败**（比如新版本改了 route 的枚举）按 `nil` route 处理并打日志，窗口照常恢复，内容走默认 route。
- **注册太晚**：注册表观察 `didFinishRestoringWindows`，之后再注册在 DEBUG 下 `assertionFailure`，提示要在 `applicationWillFinishLaunching(_:)` 之前注册。
- **同一个 identifier 注册两次**：后一次覆盖前一次，DEBUG 下 `assertionFailure`。
- **恢复出的 scene 自动带上 identifier**：构造闭包返回的 `SceneCoordinator` 没设 `restorationIdentifier` 时，库替它设成注册时的 identifier，下次重启照样能恢复，闭包里不必重复写。经 internal 协议 `SceneRestorationParticipant` 访问，因为注册表不知道 scene 的泛型参数。

### 等待上屏期间不移除

- 恢复入口建出的 scene 加为 `AppCoordinator` 的子节点，同时设上 `isAwaitingRestorationCompletion`。
- `canBeRemovedAsChild()` 对带这个标记的 scene 返回 `false`。
- 注册表收到 `NSApplication.didFinishRestoringWindowsNotification` 后，在下一个主线程轮次清掉所有标记。之后窗口没上屏的 scene，在下一次转场时照常被移除。

### 标记存档过期

`SceneCoordinator.performTransition` 的完成回调里，`restorationIdentifier` 不为 `nil` 时调 `rootWindowController.invalidateRestorableState()`。放在库自己已经覆写的 `performTransition` 里，而不是 `completeTransition(for:)`，因为后者是用户常覆写的方法，用户忘了调 super 就不会标记。

## 替代方案考量

- **可选基类 `CoordinatedWindowController`**：要用户继承。用户否掉了这个方向，要求库自己接住编码调用。
- **让用户在窗口控制器里手写一行转发**：每个可恢复的窗口控制器都要写一遍样板，同样被否。
- **协议扩展提供默认实现**：做不到，见「被证伪或放弃的假设」。
- **窗口 delegate 的 `window(_:willEncodeRestorableState:)`**：库约定从不碰窗口的 delegate，用户往往已经设了自己的 delegate。
- **对 `NSWindowController` 整个类做 method swizzling**：影响进程里所有窗口控制器，包括不用这个库的；按实例换 isa 只影响开启恢复的那几个。
- **重放最后一个完成的 route**（原方案的 B 与 C）：route 是命令，见「被证伪或放弃的假设」。
- **恢复时先建 scene，再在窗口控制器的 `restoreState(with:)` 里 trigger route**（原方案 C 的 `restoreRoute(with:)`）：会先跑一遍默认的初始 route，再跑恢复的 route；AppKit 已经把状态交给了恢复入口，直接当 `initialRoute` 更简单，也不需要第二个 hook。
- **`RestorableRoute` 协议**（原方案 A）：除了 `Codable` 不提供任何东西，直接写 `Routable & Codable`。
- **存到 `UserDefaults` 之类的外部存储**：与 AppKit 存档的生命周期脱节。强制退出时 AppKit 会丢掉存档，用户选择不恢复窗口时也一样，外部存储却还留着。
- **全局注册表、不经 `AppCoordinator`**：恢复出的 scene 没有天然的持有者，用户得自己保证它不被释放；挂在 `AppCoordinator` 下与「多窗口 App 的根」这个定位一致。
- **核心 target 直接依赖 FrameworkToolbox**（起草时的第一版）：所有下游都会传递地拉取 FrameworkToolbox 和 swift-syntax，哪怕不用这个功能。用户要求改成可选。
- **把恢复功能拆成单独的 target / product**：做不到。子类要覆写的 `open var restorationRoute` 必须声明在 `SceneCoordinator` 的类体里，存储属性 `restorationIdentifier` 也不能由别的模块用扩展加上；hook 和注册表还要读写 `SceneCoordinator` 的内部状态。trait 让这些代码留在原处，只是按开关编译。
- **trait 默认开启、不想要的人关掉**：所有现有下游（UXKitCoordinator、StarLight、RuntimeViewer）都会在升级后自动拉进 FrameworkToolbox，要逐个改依赖声明才能去掉。默认关闭则只有真正要用的人付出代价。这是起草时自行做的取舍，用户可推翻。

## 影响

### 源码兼容性（source compatibility）

**纯新增，但最低工具链要求提高。** manifest 的 tools 版本升到 6.1，使用方至少要 Swift 6.1（Xcode 16.3）才能解析这个包；想在不开启 trait 时也不拉取 FrameworkToolbox，使用方要 Swift 6.2 及以上（经 `path:` 或 `branch:` 引入时最好 6.4.x，见「前期调研」）。

不开启 trait 时没有任何新 API。开启后，只有两种极少见的情况会编译不过：`SceneCoordinator` 子类里已经声明了同名的 `restorationIdentifier` 或 `restorationRoute`；`AppCoordinator` 子类里已有同名的 `registerSceneRestoration`。

### ABI 兼容性（条件项）

不适用 —— 本库以 SPM 源码分发，使用方每次重新编译。

### 下游影响

- 本仓库：开启 trait 时，`CocoaCoordinator` target 依赖 `ObjCRuntimeToolbox`，`RxCocoaCoordinator` 间接带上。
- **现有下游不受影响**：`UXKitCoordinator`、`StarLight/Components`、`RuntimeViewerPackages` 不开启 trait，就不会拉取 FrameworkToolbox，编出的库与今天相同。
- 开启 trait 的使用方：首次构建要编 swift-syntax（宏插件），Xcode 会要求信任 `ObjCRuntimeToolboxMacros` 宏；`ObjCRuntimeToolbox` 是 `.dynamic` 产品，App 会多嵌一个动态框架，它的 target 只依赖宏插件，不会再带进别的运行时依赖。

### 文档与示例

README 新增「State restoration」一节（开启 trait 的写法、三个调用点、注册时机、KVO 顺序、强制退出会丢存档）；CLAUDE.md 补构建命令的 trait 变体、架构与不变量。生成文档时要开启 `StateRestoration`，否则这部分 API 不出现在文档里。

## API 演进与废弃策略

- 没有被替代的旧 API。
- semver：0.x 版本内按 minor 递增发布。

## 落地步骤

1. **trait、依赖与骨架**（已完成） —— 改动地图 `Package.swift` 一行
   - 行为：不带 trait 的 `swift build` / `swift test` 通过，现有 47 条测试全部通过，且没有拉取 FrameworkToolbox。
   - 行为：`swift build --traits StateRestoration` 通过。
   - 行为：确认 tools 版本 6.1 加 `swiftLanguageModes: [.v5]` 后语言模式没变（没有新增 Swift 6 并发错误）。
   - 行为：确认开不开 trait 不会让本仓库的 `Package.resolved` 来回变化；会变就在 CLAUDE.md 里写明以哪种为准。
   - 结果：不带 trait 时只拉取 RxSwift，47 条测试通过，没有新的 Swift 6 诊断；带 trait 时多拉取 FrameworkToolbox 与 swift-syntax，`Package.resolved` 多出这两条，之后不带 trait 再解析也不会删掉它们，所以提交带 trait 的完整版本。
2. **编码**（已完成） —— `SceneRestorationCoding`、`SceneRestorationEncodingHook`、`SceneCoordinator` 的 `restorationIdentifier` / `restorationRoute` / 标记过期；测试替身放在 `SceneRestorationTests.swift` 里
   - 行为：`testSettingRestorationIdentifierConfiguresWindowForRestoration`
   - 行为：`testEncodingStoresRestorationRouteInCoder`
   - 行为：`testEncodingStillCallsWindowControllerOwnOverride`
   - 行为：`testNilRestorationRouteEncodesNothing`
   - 行为：`testHookIsSkippedForKVOObservedWindowController`
   - 行为：`testClearingRestorationIdentifierUninstallsHook`
   - 行为：`testTransitionCompletionInvalidatesRestorableState`
   - 另加：`testScenesWithoutRestorationIdentifierLeaveWindowControllerAlone`、`testReleasingSceneUninstallsHook`、`testTransitionWithoutRestorationIdentifierDoesNotInvalidate`
3. **恢复入口与注册表**（已完成） —— `SceneRestorationRegistry`、`SceneRestorationHandler`、`AppCoordinator.registerSceneRestoration`
   - 行为：`testRestoreRebuildsSceneWithDecodedRoute`
   - 行为：`testRestoreAddsSceneAsAppCoordinatorChild`
   - 行为：`testRestoreWithUnknownIdentifierCompletesWithNilWindow`
   - 行为：`testRestoreWithUndecodableRouteFallsBackToNilRoute`
   - 行为：`testRestorationHandlerObjectiveCNameIsStable`
   - 另加：`testRestoredSceneTakesRegisteredIdentifier`、`testRestoreWithoutSavedRoutePassesNilRoute`、`testRestoreAfterAppCoordinatorReleasedCompletesWithNilWindow`
4. **恢复期间的持有**（已完成） —— `isAwaitingRestorationCompletion`、`canBeRemovedAsChild()`
   - 行为：`testRestoredSceneSurvivesPruningBeforeRestorationFinishes`
   - 行为：`testRestoredSceneIsPrunableAfterRestorationFinishes`
   - 另加：`testSceneRestoredAfterRestorationFinishedIsNotHeld`
5. **端到端手测**（未做，转为后续项；要用户在本机用一次性的最小 App 运行，不进仓库）
   - 行为：Command-Q 退出再启动，窗口位置、大小与 `restorationRoute` 指向的内容都恢复。
   - 行为：确认 `encodeRestorableState(with:backgroundQueue:)` 路径也会经过 hook；不经过就在 hook 里补覆写这个变体。
   - 行为：确认恢复出的窗口在标记清除前已经上屏，没有被移除。
6. **文档**（已完成） —— `README.md`、`CLAUDE.md`、本提案状态
   - 行为：验证命令两种都跑：不带 trait 的全量测试，和 `--traits StateRestoration` 的全量测试。

**收尾时必须判断两件事**（判断结果写进决策日志，不允许沉默跳过）：

- **要不要配套专题文章** —— 预计要一份实现说明，记录 hook 与 KVO 的先后约束、restoration class 名字的稳定性、等待上屏的时机，这些从代码上看不出来。
- **有没有引入新术语** —— 预计没有：restoration identifier、restoration route 沿用 AppKit / UIKit 的说法。

## 后续项

- **端到端手测（落地步骤第 5 步）。** 单元测试覆盖不到真实的退出与重启，三件事要在一次性的最小 App 里 Command-Q 后重启来确认：窗口位置、大小与 `restorationRoute` 指向的内容都恢复；`encodeRestorableState(with:backgroundQueue:)` 路径也经过 hook（不经过就在 hook 里补覆写这个变体）；恢复出的窗口在保留标记清除前已经上屏。
- **FrameworkToolbox 的 KVO 检测漏掉 Swift 类。** `DynamicSubclass.classNameSuggestsKVO` 只认以 `NSKVONotifying_` 开头的类名（0.21.0，`DynamicSubclass.swift:911`），而 Swift 类的 KVO 子类叫 `..NSKVONotifying_<Module>.<Type>`，于是它会把动态子类装到 KVO 子类上面。本库自己的检查已经改成「含有」，不受影响；上游要在 FrameworkToolbox 里修。

## 决策日志

| 日期 | 变更 | 说明 |
|------|------|------|
| 2026-11-30 | Created as Draft | 由 `StateRestorationAndDocumentPlan.md` 第一节转成提案。用户定下两点：要存的 route 由 `SceneCoordinator` 子类显式给出；窗口控制器的编码调用由库用 FrameworkToolbox 的 `DynamicSubclass` 在运行时替换，不提供基类，也不要求用户转发 |
| 2026-11-30 | 方案调整 | 核对 AppKit 头文件后：恢复入口直接拿到窗口控制器存的状态，改为在入口里解码并作为 `initialRoute` 构造，去掉原方案的 `restoreRoute(with:)`；去掉 `RestorableRoute` 协议与 `currentRoute`；恢复出的 scene 由 `AppCoordinator` 持有，并在恢复流程结束前不参与自动移除 |
| 2026-11-30 | 改为可选功能 | 用户要求不想要这个功能的使用方不必依赖 FrameworkToolbox。整个功能挂到 package trait `StateRestoration` 下，默认关闭：Swift 6.2 起 trait 保护的依赖不参与解析，不开启就不拉取。manifest tools 版本因此升到 6.1，并用 `swiftLanguageModes: [.v5]` 保持语言模式不变 |
| 2026-11-30 | Accepted | 用户批准，开始实现 |
| 2026-11-30 | In Progress | 在 `feature/scene-state-restoration` 上开工 |
| 2026-11-30 | FrameworkToolbox 改用远端依赖 | 原计划照 UXKitCoordinator 写「本地路径优先」，但 FrameworkToolbox 不是本仓库的同级目录，在 `.worktrees/` 里相对路径会解析错位；其它依赖它的包（swift-build-slot、swift-device-input）也都直接写远端 `from: "0.21.0"`，照此办理 |
| 2026-11-30 | 第 2 步完成 | 恢复入口的类在这一步先建成只回 `nil` 的空壳（窗口配置要引用它），第 3 步补全；KVO 检查改为「类名含有 `NSKVONotifying_`」，测试发现 Swift 类的 KVO 子类名以 `..` 开头，FrameworkToolbox 的同类检查有同样漏洞，记为后续项 |
| 2026-11-30 | 第 3 步完成 | 新增一条提案没写的行为：构造闭包返回的 scene 没设 `restorationIdentifier` 时，库替它设成注册时的 identifier，否则恢复出的窗口下次重启就不再可恢复；提案「详细设计」里的调用点示例同步去掉了闭包里重复设置 identifier 的那一行 |
| 2026-11-30 | 第 4 步完成 | 按方案实现；先写的「恢复结束前不被移除」测试在实现前确实失败。恢复流程结束后才恢复出的 scene 不再标记，避免永远不被移除 |
| 2026-11-30 | 实现完成，待用户看过后收尾 | 第 1–4、6 步完成；不带 trait 47 条、带 trait 68 条测试全部通过。第 5 步端到端手测要在真实 App 里 Command-Q 后重启，等用户在本机做。文档判断：调用方契约写进了 README「State Restoration」一节，维护约束（存档里的类名与 key 不能改、KVO 先后、恢复期间的保留时机）写进了 CLAUDE.md 的不变量与代码注释，暂不另写实现说明，收尾时再确认；没有新术语 |
| 2026-11-30 | Implemented | 合进 `main`，编号 0001。第 5 步端到端手测没做，转为后续项。文档判断：不另写实现说明——维护约束已在 CLAUDE.md 的不变量与代码注释里，设计与取舍由本提案的「详细设计」记录，使用指南是 README 的「State Restoration」一节，已登记到「配套文档」；没有新术语，restoration identifier、restoration route 沿用 AppKit 的说法 |
