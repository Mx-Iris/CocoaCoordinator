# 呈现回调的派发修复

> 2026-07-25

## 摘要

`Presentable.presented(from:)` 这个呈现生命周期回调，此前对**所有子类**都是静默失效的：用户在 `NSViewController`、`NSWindowController`、`ViewCoordinator`、`SceneCoordinator` 的子类里实现它，转场时永远不会被调用，跑的是协议扩展里那个空的默认实现。库内部有 19 处调用点，全部落空。

修复方式是把 `Presentable` 改成 `@objc` 协议，并把 `presented(from:)` 声明为 `optional` 要求，让派发走 Objective-C 的方法表。补了 6 个测试把派发行为锁住。

## 问题

```swift
final class DetailViewController: NSViewController {
    func presented(from presentable: (any Presentable)?) {
        startObserving()   // 从未执行
    }
}
```

没有编译错误，没有警告，没有运行时报错——回调只是不发生。

## 根因

### 协议见证表在声明遵守的那个类型上就固定了

Swift 编译期会为「某类型遵守某协议」生成一张对照表（protocol witness table），记录协议里每个方法实际该调哪个函数。这张表在**声明遵守的那个类型**上生成一次，之后所有子类共用同一张表。

修复前的结构是：

```swift
extension Presentable {
    public func presented(from presentable: (any Presentable)?) {}   // 默认实现
}

extension NSViewController: ViewPresentable {
    public var viewController: NSViewController { self }
    // 没有写 presented(from:)
}
```

`extension NSViewController: ViewPresentable` 这句里没有提供 `presented(from:)`，编译器就拿协议扩展里那个空实现把表填上，绑定就此固定在 `NSViewController` 这一层。子类写的同名方法只是一个新方法，不参与这张表。

这条因果链可以反向验证：把默认实现删掉之后，那行遵守声明直接编译不过——

```
error: type 'NSViewController' does not conform to protocol 'Presentable'
```

也就是说，**正是那个默认实现让 blanket conformance 得以成立，也正是它锁死了派发**。

### 子类无法自己抢回这张表

重新声明遵守会被编译器拒绝：

```
error: redundant conformance of 'DetailViewController' to protocol 'ViewPresentable'
note: inherits conformance to protocol 'ViewPresentable' from superclass here
```

### 把实现搬进扩展也不行

在 `extension NSViewController: ViewPresentable` 里补一个实体方法，表确实会指向它，但子类依然覆盖不了：

```
error: instance method 'presented(from:)' is declared in extension of
'NSViewController' and cannot be overridden
```

扩展里的普通方法是静态派发的，不进虚方法表。**唯一的例外是标了 `@objc` 的方法**——它进 Objective-C 的方法表，走运行时派发。这是解法的立足点。

## 与 XCoordinator 的对比

本库移植自 XCoordinator（UIKit）。对照上游源码后可以确认，两侧的成因并不相同：

| | XCoordinator | 本库（修复前） |
|---|---|---|
| 系统类侧 | `extension UIViewController: Presentable {}` + 协议扩展默认实现 → **同样失效** | 结构一致 → 同样失效 |
| Coordinator 侧 | `BaseCoordinator.swift:71` 有 `open func presented(from:)` 实体方法 → **正常** | `Coordinators/` 下零匹配 → 失效 |

所以：

- **系统类那一半**是上游本来就有的老问题，移植时原样带了过来；
- **Coordinator 那一半**是**移植过程中新引入的回归**——上游有那行 `open func`，本库把它弄丢了。

上游的 `BasicCoordinator.swift:90` 正是靠基类那行 `open func` 才能写 `open override func presented(from:)`。

## 解决方案

### `Presentable` 改为 `@objc` 协议，要求声明为 `optional`

```swift
@MainActor
@objc
public protocol Presentable {
    @objc(cocoaCoordinatorPresentedFrom:)
    optional func presented(from presentable: (any Presentable)?)
}
```

三个要点：

- **`@objc` 让派发走 Objective-C 方法表**，绕开见证表的静态绑定，子类实现因此能被找到。
- **`optional` 取代了原先那个空的默认实现**。语义上二者等价（原先的默认实现就是空的），但 `optional` 不需要协议扩展兜底——而 `@objc` 协议的要求本来就**不能**由协议扩展默认实现满足（`error: non-'@objc' method ... does not satisfy requirement of '@objc' protocol`）。它还顺带保住了 `NSWindow` 的 marker-only 遵守，以及「自定义类型不必被迫实现」。
- **selector 带库前缀**。Objective-C 的 selector 是全局命名空间，把协议加到 AppKit 自己的类上有撞名风险；前缀把它压到可忽略，同时 Swift 侧的名字仍是自然的 `presented(from:)`。

参数保留了完整的 `(any Presentable)?`：`@objc` 协议的存在类型在 Objective-C 里就是 `id<Presentable>`，能表达。

### 两条注册路径（这是唯一的不对称之处）

`optional` 要求的派发依赖方法出现在 Objective-C 方法表里，而**方法怎么进表，泛型类和非泛型类不一样**：

**AppKit 的非泛型类**——Swift 会为「匹配某个 optional 要求」的方法自动推断 `@objc`。所以库里不给 `NSViewController` / `NSWindowController` 提供任何实现，用户子类直接写就行，不需要 `override`：

```swift
extension NSViewController: ViewPresentable {
    public var viewController: NSViewController { self }
    // 有意不提供 presented(from:)
}
```

**泛型类**——Swift **不**做这个推断。实测中，`ViewCoordinator<Int, Int>` 的子类直接实现 `presented(from:)` 会静默不执行，正是我们在修的那个 bug。因此 `Coordinator` 和 `RedirectionRouter` 必须在类上显式声明这个成员，把 selector 注册一次，子类的 `override` 继承这份注册：

```swift
@objc(cocoaCoordinatorPresentedFrom:)
open func presented(from presentable: (any Presentable)?) {}
```

**这两处成员不能删。** 删掉之后代码照样编译，但所有 coordinator 子类的回调会重新静默失效。`CoordinatorTests` 里 "Presentation callbacks" 一组测试就是为了守住这条。

### 调用点

19 处调用点改为可选调用：

```swift
presentable.presented?(from: containerViewController)
```

### `setRoot(for:)` 降级

`@objc` 协议的要求不能由协议扩展默认实现满足，而 `setRoot(for:)` 正是这种形态。它从 `ViewPresentable` 的协议要求降级为普通扩展方法，调用方式和行为都不变（它本来也不可覆盖）。该方法在库内零调用点，属于 UIKit `UIWindow.rootViewController` 的移植残留。

## 用法

Coordinator / RedirectionRouter 子类——基类有实体成员，用 `override`：

```swift
final class DetailCoordinator: ViewCoordinator<DetailRoute, BasicViewTransition> {
    override func presented(from presentable: (any Presentable)?) {
        startObserving()
    }
}
```

`NSViewController` / `NSWindowController` 子类——直接实现，**不要**写 `override`：

```swift
final class DetailViewController: NSViewController {
    func presented(from presentable: (any Presentable)?) {
        startObserving()
    }
}
```

两侧方法名和参数类型完全一致，只有 `override` 关键字的有无不同——这个差异来自上一节那两条注册路径，不是风格选择。

## 影响面

调用侧无变化：既有的转场调用点全部不动，裸的 `NSViewController` 仍可直接传给转场 API。

**系统类子类：零改动。** 旧代码里写过的 `presented(from:)` 原样编译通过，并且**现在会真正开始执行**。如果它里面有副作用（埋点、订阅、状态变更），升级后会第一次真正跑起来——这正是修复的目的，但值得逐个确认一遍。

**Coordinator / RedirectionRouter 子类：需要加 `override`。** 这是本次唯一的编译期破坏：

```
error: overriding declaration requires an 'override' keyword
```

```swift
// 旧
func presented(from presentable: (any Presentable)?) {}
// 新
override func presented(from presentable: (any Presentable)?) {}
```

同样地，改完之后这个方法会第一次真正执行。

**其他：**

- `Presentable` / `ViewPresentable` / `WindowPresentable` 成为 `@objc` 协议，因而是 class-only。它们此前实际上也只被 class 遵守，但协议层面确实收紧了。
- `ViewPresentable.setRoot(for:)` 不再是协议要求（见上）。
- `NSViewController` / `NSWindowController` 的 Objective-C 方法表新增一个带前缀的 selector。

## 已知遗留

`setRoot(for:)` 仍带着移植期的问题：它对旧 `contentViewController` 做的三步清理（`removeFromParent()` / `dismiss(nil)` / `removeFromSuperview()`）在 AppKit 下全是空操作——替换 `contentViewController` 时 AppKit 已经把旧控制器的 `parent`、`view.superview`、`presentingViewController` 全部置 nil；而真正该清理的（旧 root 自己 present 出来的 sheet/popover）没有做。留待与其他移植缺陷一并处理，见 `architecture-review-2026-06-11.md`。
