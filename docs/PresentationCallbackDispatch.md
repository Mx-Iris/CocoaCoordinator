# 呈现回调的派发修复

> 2026-07-25 初版；2026-11-30 改为纯 Swift 方案

## 摘要

`Presentable.presented(from:)` 这个呈现生命周期回调，此前对**所有子类**都是静默失效的：用户在 `NSViewController`、`NSWindowController`、`ViewCoordinator`、`SceneCoordinator` 的子类里实现它，转场时永远不会被调用，跑的是协议扩展里那个空的默认实现。库内部的调用点全部落空。

修复方式是把回调从 `Presentable` 里拿出来，放进独立的 Swift 协议 `PresentationObserving`；库里的转场经 `notifyPresented(from:)` 在运行时做类型转换找到它。coordinator 侧照 XCoordinator 在基类的类体里提供可覆盖的方法。

初版修复曾把 `Presentable` 改成 `@objc` 协议，后来放弃：它漏掉了泛型 view controller，还把不带前缀的 selector 挂到了所有 AppKit 控制器上。经过见「为什么不用 `@objc` 协议」。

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

但子类**可以**声明自己对**另一个**协议的遵守，而 `as?` 在运行时按类型查遵守记录，能找到子类自己声明的那一份。这是现在这个解法的立足点。

### 把实现搬进扩展也不行

在 `extension NSViewController: ViewPresentable` 里补一个实体方法，表确实会指向它，但子类依然覆盖不了：

```
error: instance method 'presented(from:)' is declared in extension of
'NSViewController' and cannot be overridden
```

扩展里的普通方法是静态派发的，不进虚方法表。唯一的例外是标了 `@objc` 的方法——它进 Objective-C 的方法表，走运行时派发。初版修复就立足于这一点，后来放弃了，见「为什么不用 `@objc` 协议」。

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

### 回调移到独立协议

```swift
@MainActor
public protocol Presentable {}                       // 只做标记，没有要求

@MainActor
public protocol PresentationObserving {
    func presented(from presentable: (any Presentable)?)
}

extension Presentable {
    public func notifyPresented(from presentable: (any Presentable)?) {
        (self as? any PresentationObserving)?.presented(from: presentable)
    }
}
```

要点：

- **回调不能留在 `Presentable` 上。** `NSViewController` / `NSWindowController` 在库的扩展里遵守 `Presentable`，那里的任何要求都会按「根因」一节静态绑定，子类永远够不着。
- **子类自己声明遵守 `PresentationObserving`。** 这份遵守属于子类自己，见证就是子类自己的方法；`as?` 在运行时找到它。泛型 view controller 也一样，没有任何「推断」环节。
- **coordinator 侧不需要用户声明遵守。** `Coordinator` 和 `RedirectionRouter` 在类声明上遵守 `PresentationObserving`，`open func presented(from:)` 写在类体里。见证是类体方法，走虚方法表，子类的 `override` 就是实际被调用的那个。这正是 XCoordinator `BaseCoordinator` 的做法。
- 全程是纯 Swift：三个协议都不是 `@objc`，Objective-C 运行时里不多出任何方法。

### 调用点

库里所有调用点都改成：

```swift
presentable.notifyPresented(from: containerViewController)
```

`notifyPresented(from:)` 是公开的：用 `Transition(presentables:perform:)` 自己写转场的人也调用它，观察者就能以同样的方式收到回调。

### `setRoot(for:)` 保持普通扩展方法

它在初版修复里从 `ViewPresentable` 的要求降成了普通扩展方法，这次没有改回去。它作为要求时只能由协议扩展的默认实现满足，同样会被静态绑定，子类本来也定制不了；库内也没有调用点。

## 为什么不用 `@objc` 协议

初版修复把 `Presentable`（连带 `ViewPresentable`、`WindowPresentable`）改成 `@objc` 协议，`presented(from:)` 声明为 `optional` 要求，让派发走 Objective-C 方法表。AppKit 的子类直接实现方法即可，coordinator 基类显式声明一个带 selector 的成员。它能修好最常见的情况，但有四个问题：

1. **泛型 view controller 收不到回调。** Swift 只对非泛型类自动推断 `@objc`。实测 `PresentationRecordingGenericViewController<Payload>` 在那个方案下回调次数为 0，没有编译警告——原来那个 bug 的同一种表现。（非泛型子类继承泛型基类时能收到，因为遵守声明在 `NSViewController` 上。）用户只能自己记得加 `@objc(cocoaCoordinatorPresentedFrom:)`。
2. **不带前缀的 selector 挂到了所有 AppKit 控制器上。** `@objc` 协议的每个要求都是 Objective-C 方法，于是 `viewController`、`windowController` 也被以 category 的形式加到了每个 `NSViewController` / `NSWindowController` 上；初版只给 `presented(from:)` 加了前缀。macOS 27.2 的 AppKit 里目前没有同名方法的 `NSViewController` 子类，但 Objective-C 子类或第三方框架里一个同名属性就会悄悄覆盖它，转场拿到的就不再是控制器自己。
3. **协议被锁死。** `@objc` 协议只能由 class 遵守，要求不能靠协议扩展给默认实现，也不能出现 Swift 独有的类型（泛型、关联类型、Swift 的 struct / enum）。三个核心协议以后都没法这样演进。
4. **规则不对称。** AppKit 子类不写 `override`，coordinator 子类必须写，泛型类又是另一套；这个差异来自 Objective-C 方法表的注册方式，用户很难记住。

## 取舍：遵守协议就是开关

现在这个方案的代价是：view controller 子类写了 `presented(from:)` 却忘了声明 `PresentationObserving`，照样能编译，回调不会触发，也不会有任何提示。这与 Swift 里所有 delegate 式协议的约定相同；`testImplementationWithoutConformanceIsNotCalled` 把这条约定钉住，文档与行为不会悄悄不一致。

自家的 view controller 基类要让子类覆盖这个回调时，方法要写在**类体**里：写在扩展里的方法，子类覆盖不了。

## 用法

Coordinator / RedirectionRouter 子类——基类已经遵守，用 `override`：

```swift
final class DetailCoordinator: ViewCoordinator<DetailRoute, BasicViewTransition> {
    override func presented(from presentable: (any Presentable)?) {
        startObserving()
    }
}
```

`NSViewController` / `NSWindowController` 子类——自己声明遵守，不写 `override`：

```swift
final class DetailViewController: NSViewController, PresentationObserving {
    func presented(from presentable: (any Presentable)?) {
        startObserving()
    }
}
```

泛型基类——在基类上遵守并在类体里给一个空实现，子类 `override`：

```swift
class BaseViewController<ViewModel>: NSViewController, PresentationObserving {
    func presented(from presentable: (any Presentable)?) {}
}

final class ListViewController: BaseViewController<ListViewModel> {
    override func presented(from presentable: (any Presentable)?) {
        startObserving()
    }
}
```

## 影响面

调用侧无变化：既有的转场调用点全部不动，裸的 `NSViewController` 仍可直接传给转场 API。相对此前发布的版本：

- **Coordinator / RedirectionRouter 子类：需要加 `override`**，编译器会报 `overriding declaration requires an 'override' keyword`。改完之后这个方法第一次真正执行。
- **系统类子类：要加 `PresentationObserving` 才会开始收到回调。** 不加的话，它和以前一样不执行，不会更坏。
- **直接对 `any Presentable` 调用 `presented(from:)` 的代码编译不过**，改用 `notifyPresented(from:)`。
- `ViewPresentable.setRoot(for:)` 不再是协议要求（见上）。

不论哪种，之前从没跑过的回调现在会第一次跑起来。里面如果有副作用（埋点、订阅、状态变更），值得逐个确认一遍。

## 测试

`CoordinatorTests` 里 "Presentation callbacks" 一组共 10 条，都经 `any Presentable` 走 `notifyPresented(from:)`，与转场的投递路径一致。覆盖：普通的 view / window controller 子类；泛型 view controller；继承泛型基类的子类自己声明遵守；泛型基类遵守、子类 `override`；`ViewCoordinator`、`SceneCoordinator` 子类 `override`；只实现方法、没声明遵守的不会被调用；什么都不实现的（包括只做标记的 `NSWindow`）不受影响；一次真实的 `embed` 转场恰好投递一次。

## 已知遗留

`setRoot(for:)` 的清理逻辑已在 `AppKitSemanticsCorrections.md` 里修正；它本身是否保留仍待定。
