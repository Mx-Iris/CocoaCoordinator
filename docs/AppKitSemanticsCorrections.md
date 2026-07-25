# AppKit 语义修正：移植走样的四处

> 2026-07-26

## 摘要

修正四处从 UIKit（XCoordinator）移植时语义走样的地方。其中一处是**必崩**的：`PresentationMode.transition` 一旦使用就抛 `NSInternalInconsistencyException`。其余三处表现为悄悄做错事——关错视图控制器、漏清理、协调器树留下陈旧引用。

每项配了一条测试。测试有效性用反向验证确认过：把修复逐一改回旧逻辑，对应测试确实失败。

## 一、`dismiss` 关错了目标

**问题。** `dismiss(toRoot: false)` 关掉的是**最早**呈现的视图控制器，而不是最上层那个。`present(onRoot: false)` 同样挂到了最早那条链上。

**根因。** UIKit 的 `presentedViewController` 是单数——一个控制器同时只能呈现一个。AppKit 的 `presentedViewControllers` 是**数组**，可以同时呈现多个，按呈现顺序排列。移植时保留了 UIKit 的心智，取了 `.first`：

```swift
private var topPresentedViewController: NSViewController {
    guard let firstPresentedViewController = presentedViewControllers?.first else { return self }
    return firstPresentedViewController.topPresentedViewController
}
```

在 UIKit 下 `.first` 恰好等价于「最上层」，在 AppKit 下它是「最早的」。实测确认数组按呈现顺序排列：

```
presentedViewControllers = ["first", "second"]
.first = first   .last = second
```

**修法。** 取 `.last`，并把这个私有属性改名为 `mostRecentlyPresentedViewController`——`top` 在可以同时呈现多个的 AppKit 里有歧义。

## 二、`setRoot(for:)` 清理错了对象

**问题。** 替换窗口根视图控制器时，旧根**自己呈现出来的** sheet / popover 不会被清理，会挂在一个已经不属于任何窗口的控制器上。而代码里那三行「清理」全是空操作：

```swift
previousRoot.removeFromParent()
previousRoot.dismiss(nil)
previousRoot.viewIfLoaded?.removeFromSuperview()
```

**根因。** AppKit 在 `contentViewController` 被替换时已经自己把旧根摘干净了。实测替换后：

```
old.parent = nil                    // removeFromParent() 无事可做
old.view.superview = nil            // removeFromSuperview() 无事可做
old.presentingViewController = nil  // dismiss(nil) 语义也是错的：它用于关闭「自己被呈现出来」的场景
```

但 AppKit **不**动旧根呈现出来的东西：

```
before swap: outgoing.presentedViewControllers = ["sheetOfOutgoing"]
after  swap: outgoing.presentedViewControllers = ["sheetOfOutgoing"]
```

三行代码清理的是 AppKit 已经清好的，真正该清的反而漏了。

**修法。** 三行换成一行 `previousRoot?.dismiss(toRoot: true, completion: nil)`，用库里已有的递归关闭。

## 三、`PresentationMode.transition` 一用就崩

**问题。** 这个呈现模式无法使用，会直接抛异常：

```
NSInternalInconsistencyException: 'We must be the parent of toViewController'
```

**根因。** `NSViewController.transition(from:to:options:completionHandler:)` 不是「呈现」API，它是**容器内两个子控制器之间的切换**，要求 `from` 和 `to` **都已经是接收者的 child**。而呈现语境下传入的是一个全新的、尚未成为任何人 child 的控制器：

```swift
case let .transition(options):
    presentingViewController.transition(from: self, to: viewController, ...)
```

对应 UIKit 的 `UIViewController.transition(from:to:...)` 也是同样的容器内语义，移植时被误归到了 present 家族。

**修法。** 从 `PresentationMode` 移除该 case，改在 embed 一侧提供语义正确的工厂：

```swift
Transition.transition(to: presentable, in: container, options: .crossfade)
```

它按 AppKit 的要求编排：先把新控制器 `addChild` 建立父子关系，再调用 `transition(from:to:)`，切换完成后把旧控制器 `removeFromParent`。容器里还没有内容时没有 `from` 可用，此时降级为 `embed(_:in:)` 而不是抛异常。

两点实现细节：

- 过渡期间新视图用 autoresizing 而非 `embed(_:in:)` 那套约束——`transition(from:to:)` 会自行接管入场视图的布局。
- `presented(from:)` 在过渡**开始前**回调，与 `beginSheet` 的既有做法一致；这也避免了在 AppKit 的 `@Sendable` 完成回调里捕获非 Sendable 的 presentable。

## 四、子协调器分离不彻底

**问题。** 两处不一致：

1. `removeAllChildren(of:)` 只把子协调器从数组里删掉，不像 `removeChild(_:)` 那样递归清理它自己的子树；
2. 所有移除路径都不清 `parent`——`registerParent` 只设不清，所以 `removeFromParent()` 之后 `child.parent` 仍指向原来的父节点。

`parent` 是 `weak`，不会造成内存泄漏，但「已经不在树上的节点仍自称有父节点」在语义上是错的，任何据此判断归属的代码都会被误导。

**修法。** 所有移除路径（`removeChild`、`removeAllChildren`、`removeAllChildren(of:)`、`removeChildrenIfNeeded`）统一走一个私有的 `detach(_:)`：先递归清子树，再清 parent 引用。`Coordinating` 相应增加 `unregisterParent()`，带一个空的默认实现，因此既有的外部实现方不受影响——只有 `Coordinator` 能写 `parent`，由它提供真实实现。

顺带把 `removeAllChildren<T>(of:)` 的泛型参数改成描述性的 `CoordinatorType`，符合项目的命名约定。

## 影响面

**破坏性变更一处：** `NSViewController.PresentationMode.transition(options:)` 被移除。改用 `Transition.transition(to:in:options:)`。被移除的是一个必崩的 case，没有可用代码依赖它。

**行为变更三处**（都是从错误行为改为正确行为）：

- `dismiss(toRoot: false)` / `present(onRoot: false)` 现在作用于最上层而非最早的呈现。只在同时呈现多个控制器时才有区别。
- `setRoot(for:)` 现在会关掉旧根呈现出来的内容。
- 协调器被移除后 `parent` 变为 `nil`；`removeAllChildren(of:)` 现在会递归清理子树。

**新增 API：** `Transition.transition(to:in:options:)`、`Coordinating.unregisterParent()`（含默认实现）。

`present(onRoot:_:mode:options:completion:)` 的 `options` 参数保留，但现在对所有模式都无效——AppKit 不允许禁用 sheet / popover / 模态窗口的呈现动画，自定义 animator 自己控制时序。文档注释已标注。

## 遗留

`setRoot(for:)` 本身仍是 UIKit `UIWindow.rootViewController` 的移植残留，库内零调用点；`SceneCoordinator` + `WindowPresentable` 已经承担了窗口根的职责。本次只修正了它的行为，是否保留待定。

其余 AppKit 化方向（窗口关闭主动剪枝、状态恢复、NSAlert / 面板类转场、全局单例 popover 等）见 `architecture-review-2026-06-11.md`。
