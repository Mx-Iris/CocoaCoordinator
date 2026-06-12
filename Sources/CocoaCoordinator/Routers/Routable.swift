///
/// This is the protocol your `route` types need to conform to.
///
/// Routes should be plain values (typically enums); `Sendable` makes that contract
/// explicit so routes can cross concurrency domains, e.g. reactive trigger bindings.
///
@MainActor
public protocol Routable: Sendable {}
