#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

extension Transition where ViewController: NSViewController {
    ///
    /// Embeds a presentable's view controller into a view.
    ///
    /// The embedded view controller becomes a child of the view controller that owns
    /// `containerView` — found by walking the responder chain up to, and not past, the
    /// window — or of the transition's context view controller when no view controller
    /// owns it. Its view is pinned to `containerView` with constraints.
    ///
    /// - Parameters:
    ///   - presentable: The presentable to embed.
    ///   - containerView: The view to embed into.
    ///   - replacing: When `true` (the default), removes previously embedded child
    ///     view controllers whose views are direct subviews of `containerView`.
    ///
    public static func embed(_ presentable: any ViewPresentable, in containerView: NSView, replacing: Bool = true) -> Self {
        embed(presentable, containerViewController: { containerView.owningViewController }, containerView: { containerView }, replacing: replacing)
    }

    ///
    /// Embeds a presentable's view controller into a view controller's view.
    ///
    /// The embedded view controller becomes a child of `containerViewController`, and
    /// its view is pinned to `containerViewController.view` with constraints.
    ///
    /// - Parameters:
    ///   - presentable: The presentable to embed.
    ///   - containerViewController: The view controller to embed into.
    ///   - replacing: When `true` (the default), removes previously embedded child
    ///     view controllers whose views are direct subviews of the container's view.
    ///
    public static func embed(_ presentable: any ViewPresentable, in containerViewController: NSViewController, replacing: Bool = true) -> Self {
        embed(presentable, containerViewController: { containerViewController }, containerView: { containerViewController.view }, replacing: replacing)
    }

    ///
    /// Transitions a view from its currently embedded child view controller to the
    /// given presentable, so the swap can be animated.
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
    /// When the view has nothing embedded yet there is nothing to transition from, and
    /// this falls back to `embed(_:in:)`.
    ///
    /// - Parameters:
    ///   - presentable: The presentable to transition to.
    ///   - containerView: The view to transition inside of. Its owning view controller
    ///     is found as for `embed(_:in:)`.
    ///   - viewTransitionOptions: AppKit's transition options, e.g. `.crossfade`.
    ///     Ignored when the transition options disable animation.
    ///
    public static func transition(
        to presentable: any ViewPresentable,
        in containerView: NSView,
        options viewTransitionOptions: NSViewController.TransitionOptions = []
    ) -> Self {
        transition(to: presentable, containerViewController: { containerView.owningViewController }, containerView: { containerView }, options: viewTransitionOptions)
    }

    ///
    /// Transitions a view controller's view from its currently embedded child view
    /// controller to the given presentable, so the swap can be animated.
    ///
    /// See `transition(to:in:options:)` taking an `NSView` for how the swap works.
    ///
    /// - Parameters:
    ///   - presentable: The presentable to transition to.
    ///   - containerViewController: The view controller to transition inside of.
    ///   - viewTransitionOptions: AppKit's transition options, e.g. `.crossfade`.
    ///     Ignored when the transition options disable animation.
    ///
    public static func transition(
        to presentable: any ViewPresentable,
        in containerViewController: NSViewController,
        options viewTransitionOptions: NSViewController.TransitionOptions = []
    ) -> Self {
        transition(to: presentable, containerViewController: { containerViewController }, containerView: { containerViewController.view }, options: viewTransitionOptions)
    }

    /// Removes a previously embedded presentable from its container.
    public static func removeEmbedded(_ presentable: any ViewPresentable) -> Self {
        Self(presentables: []) { _, completion in
            let embeddedViewController = presentable.viewController
            embeddedViewController.viewIfLoaded?.removeFromSuperview()
            embeddedViewController.removeFromParent()
            completion()
        }
    }

    // MARK: Implementation

    ///
    /// Shared by every `embed` overload. The container is read through closures so that
    /// nothing — not even a container view controller's view — is loaded before the
    /// transition is performed.
    ///
    private static func embed(
        _ presentable: any ViewPresentable,
        containerViewController containerViewControllerProvider: @escaping @MainActor () -> NSViewController?,
        containerView containerViewProvider: @escaping @MainActor () -> NSView,
        replacing: Bool
    ) -> Self {
        Self(presentables: [presentable]) { context, completion in
            guard let containerViewController = containerViewControllerProvider() ?? context.viewController else {
                logger.warning("embed transition performed without a view controller context.")
                completion()
                return
            }
            let containerView = containerViewProvider()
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
            completion()
        }
    }

    /// Shared by every `transition(to:in:options:)` overload; see the `embed`
    /// implementation for why the container is read through closures.
    private static func transition(
        to presentable: any ViewPresentable,
        containerViewController containerViewControllerProvider: @escaping @MainActor () -> NSViewController?,
        containerView containerViewProvider: @escaping @MainActor () -> NSView,
        options viewTransitionOptions: NSViewController.TransitionOptions
    ) -> Self {
        Self(presentables: [presentable]) { context, completion in
            guard let containerViewController = containerViewControllerProvider() ?? context.viewController else {
                logger.warning("transition(to:in:) performed without a view controller context.")
                completion()
                return
            }
            let containerView = containerViewProvider()
            let incomingViewController = presentable.viewController
            guard let outgoingViewController = containerViewController.children.first(where: { $0.viewIfLoaded?.superview === containerView }),
                  outgoingViewController !== incomingViewController
            else {
                embed(presentable, containerViewController: containerViewControllerProvider, containerView: containerViewProvider, replacing: true)
                    .perform(in: context, completion: completion)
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
                options: context.options.animated ? viewTransitionOptions : []
            ) {
                MainActor.assumeIsolated {
                    outgoingViewController.removeFromParent()
                    completion()
                }
            }
        }
    }
}

// MARK: - Deprecated

extension Transition where ViewController: NSViewController {
    @available(*, deprecated, message: "Pass the NSView or NSViewController directly.")
    @_disfavoredOverload
    public static func embed(_ presentable: any ViewPresentable, in container: any Container, replacing: Bool = true) -> Self {
        embed(presentable, containerViewController: { container.containedViewController }, containerView: { container.view }, replacing: replacing)
    }

    @available(*, deprecated, message: "Pass the NSView or NSViewController directly.")
    @_disfavoredOverload
    public static func transition(
        to presentable: any ViewPresentable,
        in container: any Container,
        options viewTransitionOptions: NSViewController.TransitionOptions = []
    ) -> Self {
        transition(to: presentable, containerViewController: { container.containedViewController }, containerView: { container.view }, options: viewTransitionOptions)
    }
}

#endif
