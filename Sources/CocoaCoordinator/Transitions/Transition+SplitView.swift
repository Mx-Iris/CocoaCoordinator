#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// The role an `NSSplitViewItem` takes when inserted through a transition.
public enum SplitViewItemKind {
    case standard
    case sidebar
    case contentList
    case inspector
}

extension Transition where ViewController: NSSplitViewController {
    public static func set(_ presentables: [any ViewPresentable]) -> Self {
        Self(presentables: presentables) { windowController, viewController, _, completion in
            guard let splitViewController = resolveViewController(viewController, windowController: windowController) else {
                completion?()
                return
            }
            splitViewController.splitViewItems = presentables.map { NSSplitViewItem(viewController: $0.viewController) }
            presentables.forEach { $0.notifyPresented(from: splitViewController) }
            completion?()
        }
    }

    public static func set(sidebar: any ViewPresentable, content: any ViewPresentable, inspector: any ViewPresentable) -> Self {
        Self(presentables: [sidebar, content, inspector]) { windowController, viewController, _, completion in
            guard let splitViewController = resolveViewController(viewController, windowController: windowController) else {
                completion?()
                return
            }
            splitViewController.splitViewItems = [
                .init(sidebarWithViewController: sidebar.viewController),
                .init(viewController: content.viewController),
                .init(inspectorWithViewController: inspector.viewController),
            ]
            [sidebar, content, inspector].forEach { $0.notifyPresented(from: splitViewController) }
            completion?()
        }
    }

    public static func set(sidebar: any ViewPresentable, contentList: any ViewPresentable, editor: any ViewPresentable, inspector: any ViewPresentable) -> Self {
        Self(presentables: [sidebar, contentList, editor, inspector]) { windowController, viewController, _, completion in
            guard let splitViewController = resolveViewController(viewController, windowController: windowController) else {
                completion?()
                return
            }
            splitViewController.splitViewItems = [
                .init(sidebarWithViewController: sidebar.viewController),
                .init(contentListWithViewController: contentList.viewController),
                .init(viewController: editor.viewController),
                .init(inspectorWithViewController: inspector.viewController),
            ]
            [sidebar, contentList, editor, inspector].forEach { $0.notifyPresented(from: splitViewController) }
            completion?()
        }
    }

    /// Toggles the sidebar split view item. Animation is suppressed (best-effort)
    /// when the transition options disable it.
    public static func toggleSidebar() -> Self {
        Self(presentables: []) { windowController, viewController, options, completion in
            guard let splitViewController = resolveViewController(viewController, windowController: windowController) else {
                completion?()
                return
            }
            options.performWithAnimation {
                splitViewController.toggleSidebar(nil)
            }
            completion?()
        }
    }

    /// Toggles the inspector split view item. Animation is suppressed (best-effort)
    /// when the transition options disable it.
    @available(macOS 14.0, *)
    public static func toggleInspector() -> Self {
        Self(presentables: []) { windowController, viewController, options, completion in
            guard let splitViewController = resolveViewController(viewController, windowController: windowController) else {
                completion?()
                return
            }
            options.performWithAnimation {
                splitViewController.toggleInspector(nil)
            }
            completion?()
        }
    }

    public static func collapse(itemAt itemIndex: Int) -> Self {
        setCollapsed(true, itemAt: itemIndex)
    }

    public static func expand(itemAt itemIndex: Int) -> Self {
        setCollapsed(false, itemAt: itemIndex)
    }

    private static func setCollapsed(_ collapsed: Bool, itemAt itemIndex: Int) -> Self {
        Self(presentables: []) { windowController, viewController, options, completion in
            guard let splitViewController = resolveViewController(viewController, windowController: windowController),
                  splitViewController.splitViewItems.indices.contains(itemIndex)
            else {
                logger.warning("collapse/expand transition performed without a valid split view item at index \(itemIndex).")
                completion?()
                return
            }
            let splitViewItem = splitViewController.splitViewItems[itemIndex]
            if options.animated {
                NSAnimationContext.runAnimationGroup({ animationContext in
                    options.applyAnimationOverrides(to: animationContext)
                    splitViewItem.animator().isCollapsed = collapsed
                }, completionHandler: {
                    completion?()
                })
            } else {
                splitViewItem.isCollapsed = collapsed
                completion?()
            }
        }
    }

    public static func insert(_ presentable: any ViewPresentable, kind: SplitViewItemKind = .standard, at itemIndex: Int) -> Self {
        Self(presentables: [presentable]) { windowController, viewController, _, completion in
            guard let splitViewController = resolveViewController(viewController, windowController: windowController),
                  (0 ... splitViewController.splitViewItems.count).contains(itemIndex)
            else {
                logger.warning("insert transition performed without a valid split view item index \(itemIndex).")
                completion?()
                return
            }
            let splitViewItem: NSSplitViewItem
            switch kind {
            case .standard:
                splitViewItem = NSSplitViewItem(viewController: presentable.viewController)
            case .sidebar:
                splitViewItem = NSSplitViewItem(sidebarWithViewController: presentable.viewController)
            case .contentList:
                splitViewItem = NSSplitViewItem(contentListWithViewController: presentable.viewController)
            case .inspector:
                splitViewItem = NSSplitViewItem(inspectorWithViewController: presentable.viewController)
            }
            splitViewController.insertSplitViewItem(splitViewItem, at: itemIndex)
            presentable.notifyPresented(from: splitViewController)
            completion?()
        }
    }

    public static func removeItem(at itemIndex: Int) -> Self {
        Self(presentables: []) { windowController, viewController, _, completion in
            guard let splitViewController = resolveViewController(viewController, windowController: windowController),
                  splitViewController.splitViewItems.indices.contains(itemIndex)
            else {
                logger.warning("removeItem transition performed without a valid split view item at index \(itemIndex).")
                completion?()
                return
            }
            splitViewController.removeSplitViewItem(splitViewController.splitViewItems[itemIndex])
            completion?()
        }
    }
}

#endif
