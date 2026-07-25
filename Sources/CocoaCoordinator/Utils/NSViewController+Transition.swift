#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

extension NSViewController {
    ///
    /// How a view controller is presented.
    ///
    /// - Note:
    ///     There is deliberately no case wrapping `NSViewController.transition(from:to:)`.
    ///     That API swaps two *children* of a container and requires both to already be
    ///     children of the receiver, which presentation never satisfies — it raises
    ///     `NSInternalInconsistencyException: We must be the parent of toViewController`.
    ///     Use `Transition.transition(to:in:options:)` for container-internal swaps.
    ///
    public enum PresentationMode {
        case asModalWindow
        case asSheet
        case asPopover(relativeToRect: NSRect, ofView: NSView, preferredEdge: NSRectEdge, behavior: NSPopover.Behavior)
        case animator(animator: NSViewControllerPresentationAnimator)
    }

    ///
    /// The most recently presented view controller reachable from the receiver.
    ///
    /// AppKit lets one view controller present several others at once, so
    /// `presentedViewControllers` is an array in presentation order and the *last*
    /// element is the topmost one. UIKit's singular `presentedViewController` has no
    /// direct equivalent here.
    ///
    private var mostRecentlyPresentedViewController: NSViewController {
        guard let latestPresentedViewController = presentedViewControllers?.last else { return self }
        return latestPresentedViewController.mostRecentlyPresentedViewController
    }

    ///
    /// - Parameter transitionOptions:
    ///     Currently ignored. AppKit does not allow the presentation animations of
    ///     sheets, popovers or modal windows to be disabled, and a custom animator
    ///     controls its own timing.
    ///
    public func present(onRoot: Bool, _ viewController: NSViewController, mode: PresentationMode, options transitionOptions: CocoaCoordinator.TransitionOptions = .default, completion: PresentationHandler?) {
        let presentingViewController = onRoot ? self : mostRecentlyPresentedViewController
        switch mode {
        case .asSheet:
            presentingViewController.presentAsSheet(viewController)
        case .asModalWindow:
            presentingViewController.presentAsModalWindow(viewController)
        case let .asPopover(positioningRect, positioningView, preferredEdge, behavior):
            presentingViewController.present(viewController, asPopoverRelativeTo: positioningRect, of: positioningView, preferredEdge: preferredEdge, behavior: behavior)
        case let .animator(animator):
            presentingViewController.present(viewController, animator: animator)
        }
        completion?()
    }

    public func dismiss(toRoot: Bool, completion: PresentationHandler?) {
        if toRoot {
            dismissPresentedViewControllersRecursively()
        } else {
            // Dismiss from the presenting side: the action variant `dismiss(_:)` only
            // works when the receiver itself was presented.
            let topmostViewController = mostRecentlyPresentedViewController
            topmostViewController.presentingViewController?.dismiss(topmostViewController)
        }
        completion?()
    }

    private func dismissPresentedViewControllersRecursively() {
        guard let currentlyPresentedViewControllers = presentedViewControllers, !currentlyPresentedViewControllers.isEmpty else { return }
        for presentedViewController in currentlyPresentedViewControllers {
            presentedViewController.dismissPresentedViewControllersRecursively()
            dismiss(presentedViewController)
        }
    }
}

#endif
