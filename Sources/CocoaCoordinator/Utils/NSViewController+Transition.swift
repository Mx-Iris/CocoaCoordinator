#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

extension NSViewController {
    @available(*, deprecated, renamed: "ViewPresentationMode")
    public typealias PresentationMode = ViewPresentationMode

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
    /// Presents `viewController` from the receiver, or from the most recently
    /// presented view controller above it, in the given mode.
    ///
    /// There is no options parameter: AppKit does not allow the presentation
    /// animations of sheets, popovers or modal windows to be disabled or retimed, and
    /// a custom animator controls its own timing.
    ///
    func presentForTransition(_ viewController: NSViewController, mode: ViewPresentationMode, onRoot: Bool, completion: () -> Void) {
        let presentingViewController = onRoot ? self : mostRecentlyPresentedViewController
        switch mode.kind {
        case .sheet:
            presentingViewController.presentAsSheet(viewController)
        case .modalWindow:
            presentingViewController.presentAsModalWindow(viewController)
        case let .popover(positioningRect, positioningView, preferredEdge, behavior):
            presentingViewController.present(viewController, asPopoverRelativeTo: positioningRect, of: positioningView, preferredEdge: preferredEdge, behavior: behavior)
        case let .animator(animator):
            presentingViewController.present(viewController, animator: animator)
        }
        completion()
    }

    ///
    /// Dismisses the most recently presented view controller above the receiver, or,
    /// with `toRoot`, everything the receiver presented, deepest first.
    ///
    func dismissForTransition(toRoot: Bool, completion: () -> Void) {
        if toRoot {
            dismissPresentedViewControllersRecursively()
        } else {
            // Dismiss from the presenting side: the action variant `dismiss(_:)` only
            // works when the receiver itself was presented.
            let topmostViewController = mostRecentlyPresentedViewController
            topmostViewController.presentingViewController?.dismiss(topmostViewController)
        }
        completion()
    }

    private func dismissPresentedViewControllersRecursively() {
        guard let currentlyPresentedViewControllers = presentedViewControllers, !currentlyPresentedViewControllers.isEmpty else { return }
        for presentedViewController in currentlyPresentedViewControllers {
            presentedViewController.dismissPresentedViewControllersRecursively()
            dismiss(presentedViewController)
        }
    }

    // MARK: Deprecated

    ///
    /// - Parameter transitionOptions:
    ///     Ignored. AppKit does not allow the presentation animations of sheets,
    ///     popovers or modal windows to be disabled, and a custom animator controls
    ///     its own timing.
    ///
    @available(*, deprecated, message: "An implementation detail of the present and presentOnRoot transitions; use those transitions instead.")
    public func present(onRoot: Bool, _ viewController: NSViewController, mode: ViewPresentationMode, options transitionOptions: CocoaCoordinator.TransitionOptions = .default, completion: PresentationHandler?) {
        presentForTransition(viewController, mode: mode, onRoot: onRoot) {
            completion?()
        }
    }

    @available(*, deprecated, message: "An implementation detail of the dismiss and dismissToRoot transitions; use those transitions instead.")
    public func dismiss(toRoot: Bool, completion: PresentationHandler?) {
        dismissForTransition(toRoot: toRoot) {
            completion?()
        }
    }
}

#endif
