#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

@MainActor
public protocol Presentable {
    ///
    /// The viewController of the Presentable.
    ///
    /// In the case of a `NSViewController`, it returns itself.
    /// A coordinator returns its rootViewController.
    ///
    var viewController: NSViewController? { get }

    ///
    /// This method is called whenever a Presentable is shown to the user.
    /// It further provides information about the context a presentable is shown in.
    ///
    /// - Parameter presentable:
    ///     The context in which the presentable is shown.
    ///     This could be a window, another viewController, a coordinator, etc.
    ///     `nil` is specified whenever a context cannot be easily determined.
    ///
    func presented(from presentable: (any Presentable)?)

    ///
    /// Sets the presentable as the root of the window.
    ///
    /// This method sets the rootViewController of the window and makes it key and visible.
    /// Furthermore, it calls `presented(from:)` with the window as its parameter.
    ///
    /// - Parameter window:
    ///     The window to set the root of.
    ///
    func setRoot(for window: NSWindow)
}

extension Presentable {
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

    public func presented(from presentable: Presentable?) {}
}

extension NSViewController: Presentable {}

extension NSWindow: Presentable {
    public var viewController: NSViewController? { contentViewController }
}

/// The completion handler for transitions.
public typealias PresentationHandler = () -> Void

public typealias ContextPresentationHandler = (TransitionContext) -> Void

extension Coordinating {
    func canBeRemovedAsChild() -> Bool {
        if let presentable = self as? Presentable {
            return presentable.canBeRemovedAsChild()
        } else {
            return false
        }
    }
}

extension Presentable {
    func canBeRemovedAsChild() -> Bool {
        guard !(self is NSViewController) else { return true }
        guard let viewController else { return true }
        return !viewController.isInViewHierarchy
            && viewController.children.allSatisfy { $0.canBeRemovedAsChild() }
    }
}

extension NSViewController {
    fileprivate var isInViewHierarchy: Bool {
        if isInViewHierarchy(on: NSApplication.shared.keyWindow) {
            return true
        }

        if isInViewHierarchy(on: NSApplication.shared.mainWindow) {
            return true
        }

        if isInViewHierarchy(on: NSApplication.shared.modalWindow) {
            return true
        }

        return presentingViewController != nil
            || presentedViewControllers?.isEmpty == false
            || parent != nil
            || viewIfLoaded?.window != nil
    }

    func isInViewHierarchy(on window: NSWindow?) -> Bool {
        guard let window else { return false }
        return window.contentViewController === self
    }
}

extension NSViewController {
    @inlinable
    var viewIfLoaded: NSView? {
        isViewLoaded ? view : nil
    }
}

#endif
