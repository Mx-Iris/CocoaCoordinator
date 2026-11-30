#if StateRestoration

import AppKit

///
/// The restoration class AppKit calls to rebuild a restorable scene's window.
///
/// It looks the identifier up in `SceneRestorationRegistry` and hands AppKit the
/// rebuilt window, or `nil` when nothing is registered for it.
///
/// - Important:
///     AppKit stores the restoration class's Objective-C name in the archive, so the
///     explicit name below is part of the persisted format. Changing it — or letting
///     it follow the Swift module or type name — orphans every archive already
///     written by a previous version of the app.
///
@objc(CocoaCoordinatorSceneRestorationHandler)
final class SceneRestorationHandler: NSObject, NSWindowRestoration {
    @MainActor
    static func restoreWindow(
        withIdentifier identifier: NSUserInterfaceItemIdentifier,
        state: NSCoder,
        completionHandler: @escaping (NSWindow?, (any Error)?) -> Void
    ) {
        let restoredWindow = SceneRestorationRegistry.shared.restoreWindow(withIdentifier: identifier, state: state)
        completionHandler(restoredWindow, nil)
    }
}

#endif
