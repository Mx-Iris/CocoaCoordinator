#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

extension Transition where ViewController: NSTabViewController {
    /// Selects the tab view item at `tabIndex`.
    public static func selectItem(at tabIndex: Int) -> Self {
        Self(presentables: []) { context, completion in
            context.viewController?.selectedTabViewItemIndex = tabIndex
            completion()
        }
    }

    @available(*, deprecated, renamed: "selectItem(at:)")
    public static func select(index: Int) -> Self {
        selectItem(at: index)
    }

    public static func set(_ presentables: [any ViewPresentable]) -> Self {
        Self(presentables: presentables) { context, completion in
            guard let tabViewController = context.viewController else {
                completion()
                return
            }
            tabViewController.tabViewItems.forEach { tabViewController.removeTabViewItem($0) }
            presentables.forEach { tabViewController.addTabViewItem(NSTabViewItem(viewController: $0.viewController)) }
            presentables.forEach { $0.notifyPresented(from: tabViewController) }
            completion()
        }
    }

    public static func add(_ presentable: any ViewPresentable, label: String? = nil) -> Self {
        Self(presentables: [presentable]) { context, completion in
            guard let tabViewController = context.viewController else {
                completion()
                return
            }
            tabViewController.addTabViewItem(makeTabViewItem(for: presentable, label: label))
            presentable.notifyPresented(from: tabViewController)
            completion()
        }
    }

    public static func insert(_ presentable: any ViewPresentable, at tabIndex: Int, label: String? = nil) -> Self {
        Self(presentables: [presentable]) { context, completion in
            guard let tabViewController = context.viewController,
                  (0 ... tabViewController.tabViewItems.count).contains(tabIndex)
            else {
                logger.warning("insert transition performed without a valid tab view item index \(tabIndex).")
                completion()
                return
            }
            tabViewController.insertTabViewItem(makeTabViewItem(for: presentable, label: label), at: tabIndex)
            presentable.notifyPresented(from: tabViewController)
            completion()
        }
    }

    @available(*, deprecated, renamed: "removeItem(at:)")
    public static func remove(at tabIndex: Int) -> Self {
        removeItem(at: tabIndex)
    }

    /// Removes the tab view item at `tabIndex`; does nothing if there is none.
    public static func removeItem(at tabIndex: Int) -> Self {
        Self(presentables: []) { context, completion in
            guard let tabViewController = context.viewController,
                  tabViewController.tabViewItems.indices.contains(tabIndex)
            else {
                logger.warning("remove transition performed without a valid tab view item at index \(tabIndex).")
                completion()
                return
            }
            tabViewController.removeTabViewItem(tabViewController.tabViewItems[tabIndex])
            completion()
        }
    }

    public static func remove(_ presentable: any ViewPresentable) -> Self {
        Self(presentables: []) { context, completion in
            guard let tabViewController = context.viewController,
                  let tabViewItem = tabViewController.tabViewItems.first(where: { $0.viewController === presentable.viewController })
            else {
                completion()
                return
            }
            tabViewController.removeTabViewItem(tabViewItem)
            completion()
        }
    }

    private static func makeTabViewItem(for presentable: any ViewPresentable, label: String?) -> NSTabViewItem {
        let tabViewItem = NSTabViewItem(viewController: presentable.viewController)
        if let label {
            tabViewItem.label = label
        }
        return tabViewItem
    }
}

#endif
