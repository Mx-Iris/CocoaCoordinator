#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

@MainActor
public protocol TransitionContext {
    /// The presentables being shown to the user by the transition.
    var presentables: [any Presentable] { get }
}

/// The completion handler for transitions.
public typealias PresentationHandler = () -> Void

/// The completion handler for transitions, which also provides the context of the transition.
public typealias ContextPresentationHandler = (any TransitionContext) -> Void

#endif
