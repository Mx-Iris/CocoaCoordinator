import AppKit

///
/// Maintains the single application-global popover used by the context-free
/// `.popover` transition. Showing a new popover closes the previous one; the
/// content view controller is released on close.
///
@MainActor
final class GlobalPopover: NSObject, NSPopoverDelegate {
    static let shared = GlobalPopover()

    private let popover = NSPopover()

    private override init() {
        super.init()
        popover.delegate = self
    }

    func show(viewController: NSViewController, relativeTo positioningRect: NSRect, of positioningView: NSView, preferredEdge: NSRectEdge, behavior: NSPopover.Behavior) {
        if popover.isShown {
            popover.close()
        }
        popover.behavior = behavior
        popover.contentViewController = viewController
        popover.show(relativeTo: positioningRect, of: positioningView, preferredEdge: preferredEdge)
    }

    func close() {
        popover.close()
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }
}
