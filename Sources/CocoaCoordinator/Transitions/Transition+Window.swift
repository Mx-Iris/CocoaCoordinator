#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

extension Transition where WindowController: NSWindowController {
    public static func show() -> Self {
        Self(presentables: []) { context, completion in
            context.windowController?.showWindow(nil)
            completion()
        }
    }

    public static func show(_ presentable: any ViewPresentable) -> Self {
        Self(presentables: [presentable]) { context, completion in
            guard let windowController = context.windowController else {
                completion()
                return
            }
            windowController.contentViewController = presentable.viewController
            windowController.showWindow(nil)
            presentable.notifyPresented(from: windowController)
            completion()
        }
    }

    public static func close() -> Self {
        Self(presentables: []) { context, completion in
            context.windowController?.close()
            completion()
        }
    }

    /// Orders the context window front and makes it key, without the `showWindow`
    /// side effects (no window-controller bookkeeping).
    public static func makeKeyAndOrderFront() -> Self {
        Self(presentables: []) { context, completion in
            context.windowController?.window?.makeKeyAndOrderFront(nil)
            completion()
        }
    }

    /// Orders the context window front without making it key.
    public static func orderFront() -> Self {
        Self(presentables: []) { context, completion in
            context.windowController?.window?.orderFront(nil)
            completion()
        }
    }

    /// Removes the context window from the screen without closing it.
    public static func orderOut() -> Self {
        Self(presentables: []) { context, completion in
            context.windowController?.window?.orderOut(nil)
            completion()
        }
    }

    /// Centers the context window on the screen.
    public static func center() -> Self {
        Self(presentables: []) { context, completion in
            context.windowController?.window?.center()
            completion()
        }
    }

    ///
    /// Cascades the context window relative to the given presentable's window.
    ///
    /// `cascadeTopLeft(from: .zero)` on the reference window is a pure query (it does
    /// not move the reference window); the returned point positions the context window.
    ///
    public static func cascade(from referenceWindowPresentable: any WindowPresentable) -> Self {
        Self(presentables: []) { context, completion in
            if let contextWindow = context.windowController?.window,
               let referenceWindow = referenceWindowPresentable.windowController.windowIfLoaded {
                let nextTopLeftPoint = referenceWindow.cascadeTopLeft(from: .zero)
                contextWindow.cascadeTopLeft(from: nextTopLeftPoint)
            }
            completion()
        }
    }

    /// Adds the presentable's window as a native tab of the context window.
    public static func addTabbedWindow(_ presentable: any WindowPresentable, ordered orderingMode: NSWindow.OrderingMode = .above) -> Self {
        Self(presentables: [presentable]) { context, completion in
            guard let hostWindow = context.windowController?.window, let newWindow = presentable.windowController.window else {
                logger.warning("addTabbedWindow transition performed without a window context.")
                completion()
                return
            }
            hostWindow.addTabbedWindow(newWindow, ordered: orderingMode)
            presentable.notifyPresented(from: context.windowController)
            completion()
        }
    }

    ///
    /// Presents the window of a WindowPresentable as a sheet on the context window.
    ///
    /// Sheet presentation is synchronous in AppKit, so the transition completion fires
    /// immediately after `beginSheet` returns. `NSWindow.beginSheet`'s own handler fires
    /// on sheet dismissal and is exposed through `onEnd` instead of gating completion.
    ///
    public static func beginSheet(_ presentable: any WindowPresentable, onEnd sheetEndHandler: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil) -> Self {
        Self(presentables: [presentable]) { context, completion in
            // Accessing `window` loads it on purpose: presenting a sheet requires the
            // window to materialize, matching showWindow(_:) semantics.
            guard let parentWindow = context.windowController?.window, let sheetWindow = presentable.windowController.window else {
                logger.warning("beginSheet transition performed without a window context.")
                completion()
                return
            }
            parentWindow.beginSheet(sheetWindow) { modalResponse in
                MainActor.assumeIsolated {
                    sheetEndHandler?(modalResponse)
                }
            }
            presentable.notifyPresented(from: context.windowController)
            completion()
        }
    }

    /// Wraps a view-level presentable in a fresh `NSWindow` and presents it as a sheet.
    public static func beginSheet(_ presentable: any ViewPresentable, onEnd sheetEndHandler: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil) -> Self {
        Self(presentables: [presentable]) { context, completion in
            guard let parentWindow = context.windowController?.window else {
                logger.warning("beginSheet transition performed without a window context.")
                completion()
                return
            }
            let sheetWindow = NSWindow(contentViewController: presentable.viewController)
            parentWindow.beginSheet(sheetWindow) { modalResponse in
                MainActor.assumeIsolated {
                    sheetEndHandler?(modalResponse)
                }
            }
            presentable.notifyPresented(from: context.windowController)
            completion()
        }
    }

    ///
    /// Brings the presentable's window to the front of the tab group it belongs to.
    ///
    /// Does nothing if that window is not currently tabbed.
    ///
    public static func selectTabbedWindow(_ presentable: any WindowPresentable) -> Self {
        Self(presentables: []) { _, completion in
            guard let targetWindow = presentable.windowController.windowIfLoaded,
                  let tabGroup = targetWindow.tabGroup
            else {
                logger.warning("selectTabbedWindow transition performed on a window that is not in a tab group.")
                completion()
                return
            }
            tabGroup.selectedWindow = targetWindow
            completion()
        }
    }

    ///
    /// Closes the popover that `.popover(_:relativeTo:of:preferredEdge:behavior:)`
    /// opened in the context window, leaving other windows' popovers open.
    ///
    /// Does nothing if the context window is not loaded or shows no such popover.
    /// `.closePopover()` closes the popovers of every window instead.
    ///
    public static func closePopoverInContextWindow() -> Self {
        Self(presentables: []) { context, completion in
            // A window that was never loaded cannot show a popover; do not load it.
            if let contextWindow = context.windowController?.windowIfLoaded {
                PopoverRegistry.shared.close(in: contextWindow)
            }
            completion()
        }
    }

    ///
    /// Pulls the context window out of its tab group, leaving it standalone.
    ///
    /// Does nothing if the window is not currently tabbed.
    ///
    public static func removeFromTabGroup() -> Self {
        Self(presentables: []) { context, completion in
            guard let contextWindow = context.windowController?.windowIfLoaded,
                  let tabGroup = contextWindow.tabGroup
            else {
                completion()
                return
            }
            tabGroup.removeWindow(contextWindow)
            completion()
        }
    }

    ///
    /// Presents an alert as a sheet on the context window.
    ///
    /// Timing matches the other sheet transitions: presentation is synchronous, so the
    /// transition completion fires immediately, while `onEnd` receives the button
    /// response when the user dismisses the alert. Use `runModal(_:onEnd:)` instead when
    /// the flow must not continue until the alert is answered.
    ///
    public static func beginSheet(_ alert: NSAlert, onEnd alertEndHandler: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil) -> Self {
        Self(presentables: []) { context, completion in
            guard let parentWindow = context.windowController?.window else {
                logger.warning("beginSheet(NSAlert) transition performed without a window context.")
                completion()
                return
            }
            alert.beginSheetModal(for: parentWindow) { modalResponse in
                MainActor.assumeIsolated {
                    alertEndHandler?(modalResponse)
                }
            }
            completion()
        }
    }

    ///
    /// Presents a save or open panel as a sheet on the context window.
    ///
    /// `NSOpenPanel` is an `NSSavePanel`, so this covers both. Read `url`/`urls` off the
    /// panel you passed in once `onEnd` reports `.OK`.
    ///
    public static func beginSheet(_ savePanel: NSSavePanel, onEnd panelEndHandler: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil) -> Self {
        Self(presentables: []) { context, completion in
            guard let parentWindow = context.windowController?.window else {
                logger.warning("beginSheet(NSSavePanel) transition performed without a window context.")
                completion()
                return
            }
            savePanel.beginSheetModal(for: parentWindow) { modalResponse in
                MainActor.assumeIsolated {
                    panelEndHandler?(modalResponse)
                }
            }
            completion()
        }
    }

    /// Ends the sheet currently attached to the context window (found via `attachedSheet`).
    public static func endSheet(response: NSApplication.ModalResponse = .OK) -> Self {
        Self(presentables: []) { context, completion in
            if let hostWindow = context.windowController?.window, let attachedSheetWindow = hostWindow.attachedSheet {
                hostWindow.endSheet(attachedSheetWindow, returnCode: response)
            }
            completion()
        }
    }

    /// Ends the given presentable's window if it is currently shown as a sheet (found via `sheetParent`).
    public static func endSheet(_ presentable: any WindowPresentable, response: NSApplication.ModalResponse = .OK) -> Self {
        Self(presentables: []) { _, completion in
            if let sheetWindow = presentable.windowController.windowIfLoaded, let sheetParentWindow = sheetWindow.sheetParent {
                sheetParentWindow.endSheet(sheetWindow, returnCode: response)
            }
            completion()
        }
    }

    /// Ends the context window itself if it is currently shown as a sheet.
    public static func endSheetOnTop() -> Self {
        Self(presentables: []) { context, completion in
            if let currentWindow = context.windowController?.window, let sheetParentWindow = currentWindow.sheetParent {
                sheetParentWindow.endSheet(currentWindow)
            }
            completion()
        }
    }
}

#endif
