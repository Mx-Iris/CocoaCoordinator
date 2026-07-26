import AppKit

///
/// Container abstracts away from the difference of `NSView` and `NSViewController`
///
/// With the Container protocol, `NSView` and `NSViewController` objects can be used interchangeably,
/// e.g. when embedding containers into containers.

@MainActor
public protocol Container {

    ///
    /// The view of the Container.
    ///
    /// - Note:
    ///     It might not exist for a `NSViewController`.
    ///
    var view: NSView { get }

    ///
    /// The viewController of the Container.
    ///
    /// - Note:
    ///     It might not exist for a `NSView`.
    ///
    var containedViewController: NSViewController? { get }
}

// MARK: - Extensions

extension NSViewController: Container {
    public var containedViewController: NSViewController? { return self }
}

extension NSView: Container {
    public var containedViewController: NSViewController? {
        return viewController(for: self)
    }

    public var view: NSView { return self }
}

extension NSView {
    ///
    /// Walks the responder chain looking for the view controller that contains this view.
    ///
    /// The walk stops at the window on purpose. Past that point the chain continues into
    /// the window controller and whatever sits behind it — a coordinator, and possibly a
    /// view controller further back — none of which *contain* this view. Returning one of
    /// those would embed content into an unrelated container.
    ///
    private func viewController(for responder: NSResponder) -> NSViewController? {
        if let viewController = responder as? NSViewController {
            return viewController
        }

        if responder is NSWindow {
            return nil
        }

        if let nextResponder = responder.nextResponder {
            return viewController(for: nextResponder)
        }

        return nil
    }
}
