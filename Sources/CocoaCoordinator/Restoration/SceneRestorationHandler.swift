#if StateRestoration

import AppKit

///
/// The restoration class AppKit calls to rebuild a restorable scene's window.
///
/// - Important:
///     AppKit stores the restoration class's Objective-C name in the archive, so the
///     explicit name below is part of the persisted format. Changing it — or letting
///     it follow the Swift module or type name — orphans every archive already
///     written by a previous version of the app.
///
@objc(CocoaCoordinatorSceneRestorationHandler)
final class SceneRestorationHandler: NSObject, NSWindowRestoration {
    static func restoreWindow(
        withIdentifier identifier: NSUserInterfaceItemIdentifier,
        state: NSCoder,
        completionHandler: @escaping (NSWindow?, (any Error)?) -> Void
    ) {
        completionHandler(nil, nil)
    }
}

#endif
