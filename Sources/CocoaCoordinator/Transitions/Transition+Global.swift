#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

// Context-free transitions: they respond globally and depend on no view or window
// context, so they are available on every Transition, including `AppTransition`.
extension Transition {
    ///
    /// Begins an application-global modal session showing the presentable in a
    /// standalone window.
    ///
    /// The session is non-blocking — it rides the application's main event loop —
    /// so the transition completion fires immediately. End it with `.endModal()`;
    /// closing the window directly also ends the session.
    ///
    public static func beginModal(_ presentable: any ViewPresentable) -> Self {
        Self(presentables: [presentable]) { _, _, _, completion in
            ModalWindowManager.shared.beginModalSession(for: presentable.viewController)
            presentable.presented(from: nil)
            completion?()
        }
    }

    /// Ends the most recently begun modal session and closes its window.
    public static func endModal() -> Self {
        Self(presentables: []) { _, _, _, completion in
            ModalWindowManager.shared.endModalSession()
            completion?()
        }
    }

    ///
    /// Shows the presentable in the application-global popover, positioned by the
    /// given view rather than by the transition's context.
    ///
    /// Only one global popover is shown at a time; showing a new one closes the
    /// previous. Close it explicitly with `.closePopover()`, or implicitly through
    /// `behavior` (`.transient` closes when the user clicks outside).
    ///
    public static func popover(_ presentable: any ViewPresentable, relativeTo positioningRect: NSRect, of positioningView: NSView, preferredEdge: NSRectEdge, behavior: NSPopover.Behavior = .transient) -> Self {
        Self(presentables: [presentable]) { _, _, _, completion in
            GlobalPopover.shared.show(viewController: presentable.viewController, relativeTo: positioningRect, of: positioningView, preferredEdge: preferredEdge, behavior: behavior)
            presentable.presented(from: nil)
            completion?()
        }
    }

    /// Closes the application-global popover if it is shown.
    public static func closePopover() -> Self {
        Self(presentables: []) { _, _, _, completion in
            GlobalPopover.shared.close()
            completion?()
        }
    }
}

#endif
