import AppKit

///
/// Keeps track of the popovers shown by the `.popover` transition, one per window.
///
/// Showing a popover in a window replaces whatever that window was already showing,
/// while popovers anchored in *other* windows stay up. A single app-wide popover would
/// close an unrelated window's popover — iOS-shaped thinking, since macOS windows are
/// independent and a popover belongs to the window its anchor lives in.
///
/// The content view controller is released when a popover closes.
///
@MainActor
final class PopoverRegistry: NSObject, NSPopoverDelegate {
    static let shared = PopoverRegistry()

    private var popoversByHostWindow: [ObjectIdentifier: NSPopover] = [:]

    private override init() {
        super.init()
    }

    func show(viewController: NSViewController, relativeTo positioningRect: NSRect, of positioningView: NSView, preferredEdge: NSRectEdge, behavior: NSPopover.Behavior) {
        guard let hostWindow = positioningView.window else {
            logger.warning("popover transition skipped: the positioning view is not in a window.")
            return
        }

        let popover = NSPopover()
        popover.delegate = self
        popover.behavior = behavior
        popover.contentViewController = viewController

        let hostWindowKey = ObjectIdentifier(hostWindow)
        popoversByHostWindow[hostWindowKey]?.close()
        popoversByHostWindow[hostWindowKey] = popover

        popover.show(relativeTo: positioningRect, of: positioningView, preferredEdge: preferredEdge)
    }

    /// Closes every popover this registry is currently showing, across all windows.
    func closeAll() {
        let shownPopovers = Array(popoversByHostWindow.values)
        popoversByHostWindow.removeAll()
        shownPopovers.forEach { $0.close() }
    }

    /// Closes the popover anchored in the given window, if there is one.
    func close(in hostWindow: NSWindow) {
        guard let popover = popoversByHostWindow.removeValue(forKey: ObjectIdentifier(hostWindow)) else { return }
        popover.close()
    }

    /// Whether a popover is currently registered for the given window.
    func isShowingPopover(in hostWindow: NSWindow) -> Bool {
        popoversByHostWindow[ObjectIdentifier(hostWindow)] != nil
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closedPopover = notification.object as? NSPopover else { return }
        closedPopover.contentViewController = nil
        // Covers popovers the user dismissed (`.transient` behaviour) as well as ones
        // closed here, so the registry never holds on to a closed popover.
        if let registeredEntry = popoversByHostWindow.first(where: { $0.value === closedPopover }) {
            popoversByHostWindow.removeValue(forKey: registeredEntry.key)
        }
    }
}
