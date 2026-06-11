import Foundation

///
/// Wraps a transition completion handler and enforces the invariant that every
/// transition closure calls its completion exactly once on every path.
///
/// `fulfill()` forwards to the wrapped completion on the first call and reports a
/// violation on subsequent calls. If the guard is released without `fulfill()` ever
/// being called, the transition dropped its completion and `deinit` reports a
/// violation as well. A dropped completion silently stalls `.multiple` chains, so
/// surfacing it loudly is preferable to debugging a frozen navigation flow.
///
package final class CompletionGuard {
    package enum Violation: Equatable, CustomStringConvertible {
        case calledMoreThanOnce
        case droppedWithoutCalling

        package var description: String {
            switch self {
            case .calledMoreThanOnce: return "completion called more than once"
            case .droppedWithoutCalling: return "completion dropped without being called"
            }
        }
    }

    /// Reports completion violations. Replaceable for testing.
    package static var violationHandler: (Violation, String) -> Void = { violation, transitionDescription in
        #if DEBUG
        assertionFailure("Transition completion violation (\(violation)) in \(transitionDescription)")
        #else
        logger.fault("Transition completion violation (\(String(describing: violation), privacy: .public)) in \(transitionDescription, privacy: .public)")
        #endif
    }

    private var completion: PresentationHandler?
    private var wasFulfilled = false
    private let transitionDescription: String

    init(completion: PresentationHandler?, transitionDescription: String) {
        self.completion = completion
        self.transitionDescription = transitionDescription
    }

    func fulfill() {
        guard !wasFulfilled else {
            Self.violationHandler(.calledMoreThanOnce, transitionDescription)
            return
        }
        wasFulfilled = true
        let pendingCompletion = completion
        completion = nil
        pendingCompletion?()
    }

    deinit {
        if !wasFulfilled {
            Self.violationHandler(.droppedWithoutCalling, transitionDescription)
        }
    }
}
