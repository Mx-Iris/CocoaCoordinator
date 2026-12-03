#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

///
/// The presentables a transition shows.
///
/// - Note: Legacy. Its only use outside transitions is the completion of the
///   deprecated `contextTrigger(_:with:completion:)`, and it goes away together with
///   that requirement.
///
@MainActor
public protocol TransitionContext {
    /// The presentables being shown to the user by the transition.
    var presentables: [any Presentable] { get }
}

/// The completion handler for transitions.
public typealias PresentationHandler = () -> Void

///
/// The completion handler of the deprecated `contextTrigger(_:with:completion:)`,
/// which also receives the transition that was performed.
///
/// - Note: Legacy; goes away together with `contextTrigger(_:with:completion:)`.
///
public typealias ContextPresentationHandler = (any TransitionContext) -> Void

/// The context reported to `contextTrigger` callers by a router that has no
/// transition to report.
struct EmptyTransitionContext: TransitionContext {
    var presentables: [any Presentable] { [] }
}

#endif
