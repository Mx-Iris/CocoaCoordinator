import AppKit

extension NSView {
    ///
    /// The view controller that contains this view, found by walking the responder
    /// chain from the view.
    ///
    /// The walk stops at the window on purpose. Past that point the chain continues into
    /// the window controller and whatever sits behind it — a coordinator, and possibly a
    /// view controller further back — none of which *contain* this view. Returning one of
    /// those would embed content into an unrelated container.
    ///
    var owningViewController: NSViewController? {
        var currentResponder: NSResponder? = self
        while let responder = currentResponder {
            if let viewController = responder as? NSViewController {
                return viewController
            }
            if responder is NSWindow {
                return nil
            }
            currentResponder = responder.nextResponder
        }
        return nil
    }
}

// MARK: - Deprecated

///
/// Container abstracts away from the difference of `NSView` and `NSViewController`
///
/// With the Container protocol, `NSView` and `NSViewController` objects can be used interchangeably,
/// e.g. when embedding containers into containers.
///
@available(*, deprecated, message: "Pass the NSView or NSViewController to embed(_:in:replacing:) or transition(to:in:options:) directly.")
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

@available(*, deprecated, message: "Pass the NSView or NSViewController to embed(_:in:replacing:) or transition(to:in:options:) directly.")
extension NSViewController: Container {
    public var containedViewController: NSViewController? { return self }
}

@available(*, deprecated, message: "Pass the NSView or NSViewController to embed(_:in:replacing:) or transition(to:in:options:) directly.")
extension NSView: Container {
    public var containedViewController: NSViewController? {
        owningViewController
    }

    public var view: NSView { return self }
}
