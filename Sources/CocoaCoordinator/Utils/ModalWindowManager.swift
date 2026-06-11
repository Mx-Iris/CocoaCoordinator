import AppKit

///
/// Manages application-global modal sessions for standalone windows.
///
/// Sessions are non-blocking: `beginModalSession(for:)` rides the application's main
/// event loop (the session blocks interaction with other windows while the modal
/// window stays interactive), so transition completions can fire immediately.
///
/// AppKit requires modal sessions to unwind LIFO; the manager keeps an explicit
/// stack and tears down inner sessions first when an outer window is closed.
///
@MainActor
final class ModalWindowManager: NSObject, NSWindowDelegate {
    static let shared = ModalWindowManager()

    private struct ModalSessionEntry {
        let window: NSWindow
        let session: NSApplication.ModalSession
    }

    /// Active sessions in begin order.
    private var sessionStack: [ModalSessionEntry] = []

    @discardableResult
    func beginModalSession(for viewController: NSViewController) -> NSWindow {
        let window = NSWindow(contentViewController: viewController)
        window.styleMask = [.titled, .closable]
        window.titleVisibility = .hidden
        // The manager owns the window reference; AppKit's release-on-close would
        // over-release it under ARC once it leaves the screen.
        window.isReleasedWhenClosed = false
        window.delegate = self
        let session = NSApplication.shared.beginModalSession(for: window)
        window.center()
        sessionStack.append(ModalSessionEntry(window: window, session: session))
        return window
    }

    /// Ends the most recently begun modal session and closes its window.
    func endModalSession() {
        guard let topEntry = sessionStack.last else { return }
        end(topEntry, closingWindow: true)
    }

    ///
    /// Runs an application-blocking modal loop for the window, returning when the
    /// loop ends (`stopModal`/`stopModal(withCode:)`/`abortModal`, or the user
    /// closing the window, which yields `.cancel`).
    ///
    /// The window-close watch uses a notification observer instead of the window
    /// delegate, so a delegate owned by the caller is left untouched. Without the
    /// watch, closing the window directly would leave the application spinning a
    /// modal loop with no window.
    ///
    @discardableResult
    func runModal(for window: NSWindow) -> NSApplication.ModalResponse {
        let closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { _ in
            MainActor.assumeIsolated {
                NSApplication.shared.stopModal(withCode: .cancel)
            }
        }
        let modalResponse = NSApplication.shared.runModal(for: window)
        // Remove the observer before closing: a stopModal issued outside a running
        // modal loop would leak a stale stop flag into the next modal session.
        NotificationCenter.default.removeObserver(closeObserver)
        window.close()
        return modalResponse
    }

    /// Runs an application-blocking modal loop for the view controller in a
    /// standalone window, mirroring the `beginModalSession(for:)` window setup.
    @discardableResult
    func runModal(for viewController: NSViewController) -> NSApplication.ModalResponse {
        let window = NSWindow(contentViewController: viewController)
        window.styleMask = [.titled, .closable]
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.center()
        return runModal(for: window)
    }

    func windowWillClose(_ notification: Notification) {
        // Covers the user closing the window directly (title bar button); the session
        // must end even when `endModalSession()` was never called.
        guard let window = notification.object as? NSWindow,
              let entry = sessionStack.last(where: { $0.window === window })
        else { return }
        end(entry, closingWindow: false)
    }

    private func end(_ entry: ModalSessionEntry, closingWindow: Bool) {
        // Unwind LIFO: ending an entry first ends every session begun after it.
        // Entries are removed from the stack before any `close()` call, so the
        // reentrant `windowWillClose` lookup becomes a no-op.
        while let topEntry = sessionStack.last {
            sessionStack.removeLast()
            NSApplication.shared.endModalSession(topEntry.session)
            if topEntry.window === entry.window {
                if closingWindow {
                    topEntry.window.close()
                }
                break
            } else {
                topEntry.window.close()
            }
        }
    }
}
