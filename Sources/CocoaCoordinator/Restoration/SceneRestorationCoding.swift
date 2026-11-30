#if StateRestoration

import AppKit

///
/// The archive format shared by the encoding hook and the restoration handler: a
/// scene's restoration route, JSON-encoded, stored as data under one key of the
/// window's restorable state.
///
/// - Important:
///     `routeKey` is part of the persisted format. Renaming it orphans every archive
///     already written by a previous version of the app.
///
enum SceneRestorationCoding {
    static let routeKey = "CocoaCoordinatorSceneRestorationRoute"

    static func encodedRoute(_ route: some Encodable) -> Data? {
        do {
            return try JSONEncoder().encode(route)
        } catch {
            logger.error("Failed to encode a scene restoration route: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    static func encode(_ routeData: Data, into coder: NSCoder) {
        coder.encode(routeData as NSData, forKey: routeKey)
    }

    ///
    /// Decodes the restoration route stored in `coder`.
    ///
    /// Returns `nil` when none was stored, and also when the stored data no longer
    /// decodes — for example after the route enum changed between app versions. The
    /// caller then restores the window with its default content.
    ///
    static func decodeRoute<SceneRoute: Decodable>(_ routeType: SceneRoute.Type, from coder: NSCoder) -> SceneRoute? {
        guard let routeData = coder.decodeObject(of: NSData.self, forKey: routeKey) as Data? else {
            return nil
        }
        do {
            return try JSONDecoder().decode(routeType, from: routeData)
        } catch {
            logger.error("Discarding a scene restoration route that no longer decodes as \(String(describing: routeType), privacy: .public): \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}

#endif
