#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

@MainActor
@objc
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
    ///     This is a plain extension method rather than a protocol requirement: an
    ///     `@objc` protocol requirement cannot be satisfied by a protocol-extension
    ///     default implementation.
    ///
    public func setRoot(for window: NSWindow) {
        let previousRoot = window.contentViewController
        window.contentViewController = viewController
        window.makeKeyAndOrderFront(nil)
        presented?(from: window)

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

/// The conformance deliberately supplies no `presented(from:)`. The requirement is
/// optional, so a subclass that wants the callback simply implements it — Swift
/// infers `@objc` for a method matching an optional requirement of a protocol the
/// class already conforms to, which is what makes it dispatch.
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
