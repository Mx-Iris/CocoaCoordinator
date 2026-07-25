#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

@MainActor
@objc
public protocol WindowPresentable: Presentable {
    ///
    /// The windowController of the WindowPresentable.
    ///
    /// In the case of an `NSWindowController`, it returns itself.
    /// A `SceneCoordinator` returns its rootWindowController.
    ///
    var windowController: NSWindowController { get }
}

extension WindowPresentable {
    func canBeRemovedAsChild() -> Bool {
        guard !(self is NSWindowController) else { return true }
        // The check must not have side effects: never trigger loadWindow through
        // `.window`. A window that was never loaded was never shown.
        guard let window = windowController.windowIfLoaded else { return true }
        return !window.isInWindowHierarchy
    }
}

/// As with `NSViewController`, the conformance supplies no `presented(from:)`: the
/// requirement is optional, and a subclass that implements it gets `@objc` inferred.
extension NSWindowController: WindowPresentable {
    public var windowController: NSWindowController { self }
}

extension NSWindowController {
    var windowIfLoaded: NSWindow? {
        isWindowLoaded ? window : nil
    }
}

extension NSWindow {
    fileprivate var isInWindowHierarchy: Bool {
        // `isVisible` is false for miniaturized windows, so the Dock case is listed
        // separately. `sheetParent` covers begin/end timing edges around sheet
        // attachment. Note that `close()` merely orders a window out by default:
        // a window intentionally hidden for reuse counts as removable here, so its
        // coordinator must be retained by its owner instead of relying on the tree.
        isVisible
            || isMiniaturized
            || sheetParent != nil
    }
}

#endif
