#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

///
/// Presentable represents all objects that can be presented (i.e. shown) to the user.
///
/// It only carries presentation lifecycle callbacks. Use `ViewPresentable` or
/// `WindowPresentable` when access to the underlying controller is required.
///
@MainActor
public protocol Presentable {
    ///
    /// This method is called whenever a Presentable is shown to the user.
    /// It further provides information about the context a presentable is shown in.
    ///
    /// - Parameter presentable:
    ///     The context in which the presentable is shown.
    ///     This could be a window, another viewController, a coordinator, etc.
    ///     `nil` is specified whenever a context cannot be easily determined.
    ///
    func presented(from presentable: (any Presentable)?)
}

extension Presentable {
    public func presented(from presentable: (any Presentable)?) {}
}

/// NSWindow participates only as a lifecycle context, e.g. the `from` parameter
/// of `presented(from:)` in `setRoot(for:)`.
extension NSWindow: Presentable {}

#endif
