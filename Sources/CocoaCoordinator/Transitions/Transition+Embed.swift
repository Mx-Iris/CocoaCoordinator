#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

extension Transition where ViewController: NSViewController {
    ///
    /// Embeds a presentable's view controller into a container.
    ///
    /// The embedded view controller is added as a child of the container's view
    /// controller (falling back to the transition's context view controller when the
    /// container is a plain view) and pinned to the container view with constraints.
    ///
    /// - Parameters:
    ///   - presentable: The presentable to embed.
    ///   - container: An `NSView` or `NSViewController` to embed into.
    ///   - replacing: When `true` (the default), removes previously embedded child
    ///     view controllers whose views are direct subviews of the container view.
    ///
    public static func embed(_ presentable: any ViewPresentable, in container: any Container, replacing: Bool = true) -> Self {
        Self(presentables: [presentable]) { windowController, viewController, _, completion in
            guard let containerViewController = container.containedViewController ?? resolveViewController(viewController, windowController: windowController) else {
                logger.warning("embed transition performed without a view controller context.")
                completion?()
                return
            }
            let containerView = container.view
            if replacing {
                for childViewController in containerViewController.children where childViewController.viewIfLoaded?.superview === containerView {
                    childViewController.view.removeFromSuperview()
                    childViewController.removeFromParent()
                }
            }
            let embeddedViewController = presentable.viewController
            containerViewController.addChild(embeddedViewController)
            embeddedViewController.view.translatesAutoresizingMaskIntoConstraints = false
            containerView.addSubview(embeddedViewController.view)
            NSLayoutConstraint.activate([
                embeddedViewController.view.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
                embeddedViewController.view.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
                embeddedViewController.view.topAnchor.constraint(equalTo: containerView.topAnchor),
                embeddedViewController.view.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            ])
            presentable.presented?(from:containerViewController)
            completion?()
        }
    }

    /// Removes a previously embedded presentable from its container.
    public static func removeEmbedded(_ presentable: any ViewPresentable) -> Self {
        Self(presentables: []) { _, _, _, completion in
            let embeddedViewController = presentable.viewController
            embeddedViewController.viewIfLoaded?.removeFromSuperview()
            embeddedViewController.removeFromParent()
            completion?()
        }
    }
}

#endif
