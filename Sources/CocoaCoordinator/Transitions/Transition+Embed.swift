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
            presentable.notifyPresented(from: containerViewController)
            completion?()
        }
    }

    ///
    /// Transitions the container from its currently embedded child view controller to
    /// the given presentable, so the swap can be animated.
    ///
    /// AppKit's `NSViewController.transition(from:to:)` requires both controllers to be
    /// children of the container for the duration of the transition — presenting a
    /// controller that is not yet a child raises
    /// `NSInternalInconsistencyException: We must be the parent of toViewController`.
    /// This factory arranges that: the incoming presentable is added as a child before
    /// the transition starts, and the outgoing one is detached once it completes.
    ///
    /// AppKit also lays the incoming view out itself during the transition, so that
    /// view uses autoresizing here rather than the constraints `embed(_:in:)` installs.
    ///
    /// When the container has nothing embedded yet there is nothing to transition from,
    /// and this falls back to `embed(_:in:)`.
    ///
    /// - Parameters:
    ///   - presentable: The presentable to transition to.
    ///   - container: An `NSView` or `NSViewController` to transition inside of.
    ///   - viewTransitionOptions: AppKit's transition options, e.g. `.crossfade`.
    ///     Ignored when the transition options disable animation.
    ///
    public static func transition(
        to presentable: any ViewPresentable,
        in container: any Container,
        options viewTransitionOptions: NSViewController.TransitionOptions = []
    ) -> Self {
        Self(presentables: [presentable]) { windowController, viewController, options, completion in
            guard let containerViewController = container.containedViewController ?? resolveViewController(viewController, windowController: windowController) else {
                logger.warning("transition(to:in:) performed without a view controller context.")
                completion?()
                return
            }
            let containerView = container.view
            let incomingViewController = presentable.viewController
            guard let outgoingViewController = containerViewController.children.first(where: { $0.viewIfLoaded?.superview === containerView }),
                  outgoingViewController !== incomingViewController
            else {
                embed(presentable, in: container)
                    .perform(on: windowController, in: viewController, with: options, completion: completion)
                return
            }

            containerViewController.addChild(incomingViewController)
            incomingViewController.view.translatesAutoresizingMaskIntoConstraints = true
            incomingViewController.view.frame = containerView.bounds
            incomingViewController.view.autoresizingMask = [.width, .height]

            // Reported before the transition starts, mirroring `beginSheet`: the
            // callback marks the beginning of the presentation, and keeping it out of
            // AppKit's `@Sendable` completion handler avoids capturing a non-Sendable
            // presentable there.
            presentable.notifyPresented(from: containerViewController)

            containerViewController.transition(
                from: outgoingViewController,
                to: incomingViewController,
                options: options.animated ? viewTransitionOptions : []
            ) {
                MainActor.assumeIsolated {
                    outgoingViewController.removeFromParent()
                    completion?()
                }
            }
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
