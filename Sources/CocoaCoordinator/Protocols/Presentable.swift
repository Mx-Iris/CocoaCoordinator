#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

///
/// Presentable represents all objects that can be presented (i.e. shown) to the user.
///
/// It only carries presentation lifecycle callbacks. Use `ViewPresentable` or
/// `WindowPresentable` when access to the underlying controller is required.
///
/// - Note:
///     This is an `@objc` protocol on purpose. A conformance declared on a class
///     fixes the protocol witness table for that class and every subclass, and a
///     requirement satisfied by a protocol-extension default binds statically — so
///     with a plain Swift protocol, a subclass implementation of `presented(from:)`
///     is never reached. Routing the requirement through the Objective-C method
///     table restores dynamic dispatch to subclasses.
@MainActor
@objc
public protocol Presentable {
    ///
    /// This method is called whenever a Presentable is shown to the user.
    /// It further provides information about the context a presentable is shown in.
    ///
    /// Implementing it is optional: a presentable that does not care about the
    /// callback simply omits it.
    ///
    /// - Parameter presentable:
    ///     The context in which the presentable is shown.
    ///     This could be a window, another viewController, a coordinator, etc.
    ///     `nil` is specified whenever a context cannot be easily determined.
    ///
    /// - Note:
    ///     The selector carries a library prefix so that adopting the protocol on
    ///     AppKit's own classes does not squat a bare `presentedFrom:` on them.
    ///
    @objc(cocoaCoordinatorPresentedFrom:)
    optional func presented(from presentable: (any Presentable)?)
}

/// NSWindow participates only as a lifecycle context, e.g. the `from` parameter
/// of `presented(from:)` in `setRoot(for:)`.
extension NSWindow: Presentable {}

#endif
