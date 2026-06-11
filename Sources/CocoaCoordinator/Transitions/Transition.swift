import AppKit

@MainActor
public struct Transition<WindowController, ViewController>: TransitionProtocol {
    public typealias PerformClosure = @MainActor (
        _ windowController: WindowController?,
        _ viewController: ViewController?,
        _ options: TransitionOptions,
        _ completion: PresentationHandler?
    ) -> Void

    // MARK: Stored properties

    private let _perform: PerformClosure

    private let _presentables: [any Presentable]

    public var presentables: [any Presentable] {
        return _presentables
    }

    public init(presentables: [any Presentable], perform: @escaping PerformClosure) {
        self._presentables = presentables
        self._perform = perform
    }

    public func perform(on windowController: WindowController?, in viewController: ViewController?, with options: TransitionOptions, completion: PresentationHandler?) {
        let completionGuard = CompletionGuard(completion: completion, transitionDescription: String(describing: Self.self))
        _perform(windowController, viewController, options) { completionGuard.fulfill() }
    }
}
