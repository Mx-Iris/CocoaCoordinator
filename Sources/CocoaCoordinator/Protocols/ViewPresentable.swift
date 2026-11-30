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
}

extension ViewPresentable {
    ///
    /// Sets the presentable as the root of the window.
    ///
    /// This method sets the contentViewController of the window and makes it key and visible.
    /// Furthermore, it calls `presented(from:)` with the window as its parameter.
    ///
    /// - Parameter window:
    ///     The window to set the root of.
    ///
    /// - Note:
    ///     This is a plain extension method rather than a protocol requirement: a
    ///     requirement satisfied by a protocol-extension default binds statically at
    ///     the point the conformance is declared, so it could never be customized by
    ///     a subclass anyway.
    ///
    public func setRoot(for window: NSWindow) {
        let previousRoot = window.contentViewController
        window.contentViewController = viewController
        window.makeKeyAndOrderFront(nil)
        notifyPresented(from: window)

        // AppKit detaches the outgoing root on its own: by this point its `parent`,
        // `view.superview` and `presentingViewController` are all nil already. What it
        // does *not* touch is whatever that root itself presented — those stay attached
        // to a controller that no longer belongs to any window, so dismiss them here.
        previousRoot?.dismiss(toRoot: true, completion: nil)
    }

    func canBeRemovedAsChild() -> Bool {
        guard !(self is NSViewController) else { return true }
        return !viewController.isInViewHierarchy
    }
}

/// A subclass that wants the presentation callback adopts `PresentationObserving`
/// itself; see `Presentable` for why the callback cannot ride on this conformance.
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
