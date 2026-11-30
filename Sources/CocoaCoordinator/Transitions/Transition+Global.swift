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
            presentable.notifyPresented(from: nil)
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
    /// Shows the presentable in a popover anchored to the given view, rather than to the
    /// transition's context.
    ///
    /// One popover is kept per window: showing another one in the same window replaces
    /// it, while popovers anchored in *other* windows are left alone — a popover belongs
    /// to the window its anchor lives in. Close explicitly with `.closePopover()`, or
    /// implicitly through `behavior` (`.transient` closes when the user clicks outside).
    ///
    /// Nothing is shown if the positioning view is not in a window.
    ///
    public static func popover(_ presentable: any ViewPresentable, relativeTo positioningRect: NSRect, of positioningView: NSView, preferredEdge: NSRectEdge, behavior: NSPopover.Behavior = .transient) -> Self {
        Self(presentables: [presentable]) { _, _, _, completion in
            PopoverRegistry.shared.show(viewController: presentable.viewController, relativeTo: positioningRect, of: positioningView, preferredEdge: preferredEdge, behavior: behavior)
            presentable.notifyPresented(from: nil)
            completion?()
        }
    }

    /// Closes every popover opened by `.popover(_:relativeTo:of:preferredEdge:behavior:)`,
    /// across all windows. This transition is context-free, so it cannot narrow the scope
    /// to one window on its own.
    public static func closePopover() -> Self {
        Self(presentables: []) { _, _, _, completion in
            PopoverRegistry.shared.closeAll()
            completion?()
        }
    }

    ///
    /// Runs an application-blocking modal loop for the presentable in a standalone
    /// window.
    ///
    /// Unlike `.beginModal(_:)`, this blocks inside the transition until the modal
    /// loop ends (`.stopModal()`, `.stopModal(withCode:)`, `.abortModal()`, or the
    /// user closing the window, which yields `.cancel`). The transition completion —
    /// and any subsequent step in a `.multiple` chain — fires only after the modal
    /// ends; `onEnd` receives the modal response first.
    ///
    public static func runModal(_ presentable: any ViewPresentable, onEnd modalEndHandler: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil) -> Self {
        Self(presentables: [presentable]) { _, _, _, completion in
            presentable.notifyPresented(from: nil)
            let modalResponse = ModalWindowManager.shared.runModal(for: presentable.viewController)
            modalEndHandler?(modalResponse)
            completion?()
        }
    }

    /// Runs an application-blocking modal loop for the presentable's own window.
    /// The window is closed when the modal loop ends.
    public static func runModal(_ presentable: any WindowPresentable, onEnd modalEndHandler: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil) -> Self {
        Self(presentables: [presentable]) { _, _, _, completion in
            guard let modalWindow = presentable.windowController.window else {
                logger.warning("runModal transition performed without a loadable window.")
                completion?()
                return
            }
            presentable.notifyPresented(from: nil)
            let modalResponse = ModalWindowManager.shared.runModal(for: modalWindow)
            modalEndHandler?(modalResponse)
            completion?()
        }
    }

    ///
    /// Runs an alert as an application-modal dialog, blocking until it is dismissed.
    ///
    /// Unlike `beginSheet(_ alert:onEnd:)`, this blocks inside the transition: the
    /// completion — and any subsequent step in a `.multiple` chain — fires only after
    /// the alert closes, with `onEnd` receiving the button response first. That makes it
    /// the right choice for a confirmation that must gate what follows.
    ///
    /// Note that an alert run this way is not attached to any window; prefer the sheet
    /// variant when the question belongs to a specific window.
    ///
    public static func runModal(_ alert: NSAlert, onEnd alertEndHandler: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil) -> Self {
        Self(presentables: []) { _, _, _, completion in
            let modalResponse = alert.runModal()
            alertEndHandler?(modalResponse)
            completion?()
        }
    }

    ///
    /// Runs a save or open panel as an application-modal dialog, blocking until it is
    /// dismissed. `NSOpenPanel` is an `NSSavePanel`, so this covers both.
    ///
    /// Read `url`/`urls` off the panel you passed in once `onEnd` reports `.OK`; the
    /// transition completion fires after that, so a `.multiple` chain can act on the
    /// selection in its next step.
    ///
    public static func runModal(_ savePanel: NSSavePanel, onEnd panelEndHandler: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil) -> Self {
        Self(presentables: []) { _, _, _, completion in
            let modalResponse = savePanel.runModal()
            panelEndHandler?(modalResponse)
            completion?()
        }
    }

    /// Stops the current blocking modal loop started by `.runModal(_:)`.
    /// Use from within the modal loop (e.g. a button action in the modal window).
    public static func stopModal() -> Self {
        Self(presentables: []) { _, _, _, completion in
            NSApplication.shared.stopModal()
            completion?()
        }
    }

    /// Stops the current blocking modal loop, delivering the given response to
    /// `.runModal(_:onEnd:)`.
    public static func stopModal(withCode returnCode: NSApplication.ModalResponse) -> Self {
        Self(presentables: []) { _, _, _, completion in
            NSApplication.shared.stopModal(withCode: returnCode)
            completion?()
        }
    }

    /// Aborts the current blocking modal loop. Unlike `.stopModal()`, this also
    /// works when invoked outside the modal loop's own callouts (e.g. from another
    /// thread or a timer firing in a different run loop mode).
    public static func abortModal() -> Self {
        Self(presentables: []) { _, _, _, completion in
            NSApplication.shared.abortModal()
            completion?()
        }
    }
}

#endif
