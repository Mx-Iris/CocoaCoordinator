#if StateRestoration

import AppKit
import ObjectiveC
import ObjCRuntimeToolbox

///
/// Replaces `encodeRestorableState(with:)` on one window controller instance so that
/// the scene's restoration route is written into the window's restorable state.
///
/// AppKit collects restorable state only from the window, its delegate, its window
/// controller and its document — never from the responder chain, so the scene
/// coordinator cannot receive the call itself. Swapping the instance's class at run
/// time puts the scene's route into the archive without asking the app to subclass a
/// library window controller or to forward the call by hand. The dynamic subclass
/// derives from the instance's own class, so an override the app wrote on its window
/// controller still runs through `callSuper`.
///
@DynamicSubclassHook(of: NSWindowController.self, prefix: "CocoaCoordinator", suffix: "SceneRestoration")
struct SceneRestorationEncodingHook {
    @DynamicSubclassOverride("encodeRestorableStateWithCoder:")
    func encodeRestorableState(_ coder: NSCoder) {
        callSuper(coder)
        // AppKit encodes restorable state on the main thread.
        MainActor.assumeIsolated {
            SceneRestorationEncodingSource.encodeRoute(of: base, into: coder)
        }
    }
}

///
/// What the encoding hook needs from a scene, attached to the scene's window
/// controller. The scene is generic, so the route arrives already encoded.
///
@MainActor
final class SceneRestorationEncodingSource: NSObject {
    // Only its address is used, as the association key; it is never read or written.
    nonisolated(unsafe) private static var associationKey: UInt8 = 0

    private let encodedRoute: @MainActor () -> Data?

    private init(encodedRoute: @escaping @MainActor () -> Data?) {
        self.encodedRoute = encodedRoute
    }

    static func attach(to windowController: NSWindowController, encodedRoute: @escaping @MainActor () -> Data?) {
        objc_setAssociatedObject(
            windowController,
            &associationKey,
            SceneRestorationEncodingSource(encodedRoute: encodedRoute),
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
    }

    // Nonisolated so a scene's deinit can call it; associated objects are thread-safe.
    nonisolated static func detach(from windowController: NSWindowController) {
        objc_setAssociatedObject(windowController, &associationKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    static func encodeRoute(of windowController: NSWindowController, into coder: NSCoder) {
        guard let source = objc_getAssociatedObject(windowController, &associationKey) as? SceneRestorationEncodingSource,
              let routeData = source.encodedRoute()
        else { return }
        SceneRestorationCoding.encode(routeData, into: coder)
    }
}

extension SceneRestorationEncodingHook {
    ///
    /// Whether `windowController` already carries a KVO subclass. Swapping the class
    /// of such an instance would layer the hook on top of the KVO subclass and break
    /// KVO's own bookkeeping, so the scene checks first and skips.
    ///
    /// - Note:
    ///     The check matches `NSKVONotifying_` anywhere in the class name, not only as
    ///     a prefix: for a Swift class the KVO subclass is named
    ///     `..NSKVONotifying_<Module>.<Type>`. `DynamicSubclass` itself only checks the
    ///     prefix (FrameworkToolbox 0.21.0), so it would install on top of a Swift
    ///     class's KVO subclass without noticing.
    ///
    static func isObservedByKeyValueObserving(_ windowController: NSWindowController) -> Bool {
        guard let currentClass = object_getClass(windowController) else { return false }
        return String(cString: class_getName(currentClass)).contains("NSKVONotifying_")
    }
}

#endif
