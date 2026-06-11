#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

extension NSViewController {
    public enum PresentationMode {
        case asModalWindow
        case asSheet
        case asPopover(relativeToRect: NSRect, ofView: NSView, preferredEdge: NSRectEdge, behavior: NSPopover.Behavior)
        case transition(options: NSViewController.TransitionOptions)
        case animator(animator: NSViewControllerPresentationAnimator)
    }

    private var topPresentedViewController: NSViewController {
        guard let firstPresentedViewController = presentedViewControllers?.first else { return self }
        return firstPresentedViewController.topPresentedViewController
    }

    public func present(onRoot: Bool, _ viewController: NSViewController, mode: PresentationMode, options transitionOptions: CocoaCoordinator.TransitionOptions = .default, completion: PresentationHandler?) {
        let presentingViewController = onRoot ? self : topPresentedViewController
        switch mode {
        case .asSheet:
            presentingViewController.presentAsSheet(viewController)
        case .asModalWindow:
            presentingViewController.presentAsModalWindow(viewController)
        case let .asPopover(positioningRect, positioningView, preferredEdge, behavior):
            presentingViewController.present(viewController, asPopoverRelativeTo: positioningRect, of: positioningView, preferredEdge: preferredEdge, behavior: behavior)
        case let .transition(options):
            presentingViewController.transition(from: self, to: viewController, options: transitionOptions.animated ? options : [], completionHandler: completion)
            return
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
            let topViewController = topPresentedViewController
            topViewController.presentingViewController?.dismiss(topViewController)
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
