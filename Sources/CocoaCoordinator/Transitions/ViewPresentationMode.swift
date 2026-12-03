#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

///
/// How `present(_:mode:)` and `presentOnRoot(_:mode:)` show a view controller.
///
/// - Note:
///     There is deliberately no mode wrapping `NSViewController.transition(from:to:)`.
///     That API swaps two *children* of a container and requires both to already be
///     children of the receiver, which presentation never satisfies — it raises
///     `NSInternalInconsistencyException: We must be the parent of toViewController`.
///     Use `Transition.transition(to:in:options:)` for container-internal swaps.
///
public struct ViewPresentationMode {
    enum Kind {
        case sheet
        case modalWindow
        case popover(positioningRect: NSRect, positioningView: NSView, preferredEdge: NSRectEdge, behavior: NSPopover.Behavior)
        case animator(any NSViewControllerPresentationAnimator)
    }

    let kind: Kind

    /// As a sheet on the presenting view controller's window (`presentAsSheet(_:)`).
    /// Dismiss it with `.dismiss()`.
    public static var sheet: Self {
        Self(kind: .sheet)
    }

    /// In a separate modal window (`presentAsModalWindow(_:)`). Dismiss it with
    /// `.dismiss()`.
    public static var modalWindow: Self {
        Self(kind: .modalWindow)
    }

    ///
    /// In a popover anchored to `positioningView`
    /// (`present(_:asPopoverRelativeTo:of:preferredEdge:behavior:)`).
    ///
    /// - Parameters:
    ///   - positioningRect: The rectangle in `positioningView`'s coordinates the
    ///     popover points at.
    ///   - positioningView: The view the popover is anchored to.
    ///   - preferredEdge: The edge of `positioningRect` the popover prefers to attach to.
    ///   - behavior: When the popover closes. `.transient`, the default, closes it when
    ///     the user clicks outside it.
    ///
    public static func popover(
        relativeTo positioningRect: NSRect,
        of positioningView: NSView,
        preferredEdge: NSRectEdge,
        behavior: NSPopover.Behavior = .transient
    ) -> Self {
        Self(kind: .popover(positioningRect: positioningRect, positioningView: positioningView, preferredEdge: preferredEdge, behavior: behavior))
    }

    /// With a custom animator (`present(_:animator:)`), which controls its own timing.
    public static func animator(_ animator: any NSViewControllerPresentationAnimator) -> Self {
        Self(kind: .animator(animator))
    }

    // MARK: Deprecated spellings

    @available(*, deprecated, renamed: "sheet")
    public static var asSheet: Self {
        .sheet
    }

    @available(*, deprecated, renamed: "modalWindow")
    public static var asModalWindow: Self {
        .modalWindow
    }

    @available(*, deprecated, renamed: "popover(relativeTo:of:preferredEdge:behavior:)")
    public static func asPopover(relativeToRect positioningRect: NSRect, ofView positioningView: NSView, preferredEdge: NSRectEdge, behavior: NSPopover.Behavior) -> Self {
        .popover(relativeTo: positioningRect, of: positioningView, preferredEdge: preferredEdge, behavior: behavior)
    }

    @available(*, deprecated, renamed: "animator(_:)")
    public static func animator(animator: any NSViewControllerPresentationAnimator) -> Self {
        .animator(animator)
    }
}

#endif
