#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

public struct TransitionOptions {
    // MARK: Stored properties

    /// Specifies whether or not the transition should be animated.
    public let animated: Bool

    // MARK: Initialization

    ///
    /// Creates transition options on the basis of whether or not it should be animated.
    ///
    /// - Note:
    ///     Specifying `true` to enable animations does not necessarily lead to an animated transition,
    ///     if the transition does not support it.
    ///
    /// - Parameter animated:
    ///     Whether or not the animation should be animated.
    ///
    public init(animated: Bool) {
        self.animated = animated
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
    /// When `animated == true`, runs `changes` directly so AppKit defaults apply.
    ///
    /// This is best-effort: AppKit presentation animations that cannot be disabled
    /// (sheets, popovers, modal windows) ignore the flag entirely.
    ///
    @MainActor
    func performWithAnimation(_ changes: () -> Void) {
        if animated {
            changes()
        } else {
            NSAnimationContext.runAnimationGroup { animationContext in
                animationContext.duration = 0
                animationContext.allowsImplicitAnimation = false
                changes()
            }
        }
    }
}

#endif
