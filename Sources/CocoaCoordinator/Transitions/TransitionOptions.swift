#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

public struct TransitionOptions {
    // MARK: Stored properties

    /// Specifies whether or not the transition should be animated.
    public let animated: Bool

    /// Overrides the animation duration where AppKit exposes it. `nil` keeps AppKit's default.
    public let duration: TimeInterval?

    /// Overrides the animation timing curve where AppKit exposes it. `nil` keeps AppKit's default.
    public let timingFunction: CAMediaTimingFunction?

    // MARK: Initialization

    ///
    /// Creates transition options on the basis of whether or not it should be animated.
    ///
    /// - Note:
    ///     Specifying `true` to enable animations does not necessarily lead to an animated transition,
    ///     if the transition does not support it.
    ///
    ///     The same applies to `duration` and `timingFunction`: they take effect only
    ///     where AppKit hands over control of the animation, which excludes sheet,
    ///     popover and modal presentation.
    ///
    /// - Parameters:
    ///     - animated: Whether or not the transition should be animated.
    ///     - duration: Animation duration override, or `nil` for AppKit's default.
    ///     - timingFunction: Animation timing curve override, or `nil` for AppKit's default.
    ///
    public init(animated: Bool, duration: TimeInterval? = nil, timingFunction: CAMediaTimingFunction? = nil) {
        self.animated = animated
        self.duration = duration
        self.timingFunction = timingFunction
    }

    // MARK: Static computed properties

    public static var `default`: TransitionOptions {
        return TransitionOptions(animated: true)
    }
}

extension TransitionOptions {
    ///
    /// Runs `changes` inside a zero-duration `NSAnimationContext` group when
    /// `animated == false`, suppressing implicit animations triggered by AppKit.
    /// When `animated == true`, runs `changes` bare so AppKit's own defaults apply —
    /// unless `duration` or `timingFunction` asks for something else, in which case an
    /// animation group carries those overrides.
    ///
    /// This is best-effort: AppKit presentation animations that cannot be disabled
    /// (sheets, popovers, modal windows) ignore all of it.
    ///
    @MainActor
    func performWithAnimation(_ changes: () -> Void) {
        guard animated else {
            NSAnimationContext.runAnimationGroup { animationContext in
                animationContext.duration = 0
                animationContext.allowsImplicitAnimation = false
                changes()
            }
            return
        }
        guard duration != nil || timingFunction != nil else {
            changes()
            return
        }
        NSAnimationContext.runAnimationGroup { animationContext in
            applyAnimationOverrides(to: animationContext)
            changes()
        }
    }

    ///
    /// Applies the duration and timing overrides to an animation context the caller
    /// already owns, for transitions that need to run their own animation group (e.g. to
    /// hook its completion handler).
    ///
    @MainActor
    func applyAnimationOverrides(to animationContext: NSAnimationContext) {
        if let duration {
            animationContext.duration = duration
        }
        if let timingFunction {
            animationContext.timingFunction = timingFunction
        }
    }
}

#endif
