#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

///
/// Adopted by a presentable that wants to know when a transition shows it.
///
/// Coordinators and `RedirectionRouter` already adopt it: override
/// `presented(from:)` in a subclass. A view controller, window controller or custom
/// presentable opts in by declaring the conformance itself:
///
/// ```swift
/// final class DetailViewController: NSViewController, PresentationObserving {
///     func presented(from presentable: (any Presentable)?) {
///         startObserving()
///     }
/// }
/// ```
///
/// - Important:
///     Implementing `presented(from:)` without declaring the conformance compiles
///     and is silently never called. Declare the conformance on the class whose
///     body implements the method; if subclasses should be able to override it,
///     implement it in the class body, not in an extension — a method declared in
///     an extension cannot be overridden.
///
@MainActor
public protocol PresentationObserving {
    ///
    /// Called whenever a transition shows this object to the user, with the context
    /// it is shown in.
    ///
    /// - Parameter presentable:
    ///     The context in which the presentable is shown.
    ///     This could be a window, another viewController, a coordinator, etc.
    ///     `nil` is specified whenever a context cannot be easily determined.
    ///
    func presented(from presentable: (any Presentable)?)
}

#endif
