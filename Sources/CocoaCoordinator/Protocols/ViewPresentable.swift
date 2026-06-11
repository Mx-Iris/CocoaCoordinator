#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

@MainActor
public protocol ViewPresentable: Presentable {
    ///
    /// The viewController of the ViewPresentable.
    ///
    /// In the case of an `NSViewController`, it returns itself.
    /// A `ViewCoordinator` returns its rootViewController.
    ///
    var viewController: NSViewController { get }

    ///
    /// Sets the presentable as the root of the window.
    ///
    /// This method sets the contentViewController of the window and makes it key and visible.
    /// Furthermore, it calls `presented(from:)` with the window as its parameter.
    ///
    /// - Parameter window:
    ///     The window to set the root of.
    ///
    func setRoot(for window: NSWindow)
}

extension ViewPresentable {
    public func setRoot(for window: NSWindow) {
        let previousRoot = window.contentViewController
        window.contentViewController = viewController
        window.makeKeyAndOrderFront(nil)
        presented(from: window)

        if let previousRoot {
            previousRoot.removeFromParent()
            previousRoot.dismiss(nil)
            previousRoot.viewIfLoaded?.removeFromSuperview()
        }
    }

    func canBeRemovedAsChild() -> Bool {
        guard !(self is NSViewController) else { return true }
        return !viewController.isInViewHierarchy
    }
}

extension NSViewController: ViewPresentable {
    public var viewController: NSViewController { self }
}

extension NSViewController {
    fileprivate var isInViewHierarchy: Bool {
        presentingViewController != nil
            || presentedViewControllers?.isEmpty == false
            || parent != nil
            || viewIfLoaded?.window != nil
    }
}

extension NSViewController {
    var viewIfLoaded: NSView? {
        isViewLoaded ? view : nil
    }
}

#endif
