#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

extension Transition {
    /// Resolves the typed target view controller at perform time, falling back to the
    /// window controller's current contentViewController. The fallback must be evaluated
    /// lazily inside each perform closure: in a `.multiple` chain an earlier step
    /// (e.g. `.show(_:)`) may install the contentViewController that a later step targets.
    fileprivate static func resolveViewController(_ viewController: ViewController?, windowController: WindowController?) -> ViewController? {
        viewController ?? ((windowController as? NSWindowController)?.contentViewController as? ViewController)
    }
}

extension Transition where ViewController: NSSplitViewController {
    public static func set(_ presentables: [any ViewPresentable]) -> Self {
        Self(presentables: presentables) { windowController, viewController, _, completion in
            guard let splitViewController = resolveViewController(viewController, windowController: windowController) else {
                completion?()
                return
            }
            splitViewController.splitViewItems = presentables.map { NSSplitViewItem(viewController: $0.viewController) }
            presentables.forEach { $0.presented(from: splitViewController) }
            completion?()
        }
    }

    public static func set(sidebar: any ViewPresentable, content: any ViewPresentable, inspector: any ViewPresentable) -> Self {
        Self(presentables: [sidebar, content, inspector]) { windowController, viewController, _, completion in
            guard let splitViewController = resolveViewController(viewController, windowController: windowController) else {
                completion?()
                return
            }
            splitViewController.splitViewItems = [
                .init(sidebarWithViewController: sidebar.viewController),
                .init(viewController: content.viewController),
                .init(inspectorWithViewController: inspector.viewController),
            ]
            [sidebar, content, inspector].forEach { $0.presented(from: splitViewController) }
            completion?()
        }
    }

    public static func set(sidebar: any ViewPresentable, contentList: any ViewPresentable, editor: any ViewPresentable, inspector: any ViewPresentable) -> Self {
        Self(presentables: [sidebar, contentList, editor, inspector]) { windowController, viewController, _, completion in
            guard let splitViewController = resolveViewController(viewController, windowController: windowController) else {
                completion?()
                return
            }
            splitViewController.splitViewItems = [
                .init(sidebarWithViewController: sidebar.viewController),
                .init(contentListWithViewController: contentList.viewController),
                .init(viewController: editor.viewController),
                .init(inspectorWithViewController: inspector.viewController),
            ]
            [sidebar, contentList, editor, inspector].forEach { $0.presented(from: splitViewController) }
            completion?()
        }
    }
}

extension Transition where ViewController: NSTabViewController {
    public static func select(index: Int) -> Self {
        Self(presentables: []) { windowController, viewController, _, completion in
            resolveViewController(viewController, windowController: windowController)?.selectedTabViewItemIndex = index
            completion?()
        }
    }

    public static func set(_ presentables: [any ViewPresentable]) -> Self {
        Self(presentables: presentables) { windowController, viewController, _, completion in
            guard let tabViewController = resolveViewController(viewController, windowController: windowController) else {
                completion?()
                return
            }
            tabViewController.tabViewItems.forEach { tabViewController.removeTabViewItem($0) }
            presentables.forEach { tabViewController.addTabViewItem(NSTabViewItem(viewController: $0.viewController)) }
            presentables.forEach { $0.presented(from: tabViewController) }
            completion?()
        }
    }
}

extension Transition where ViewController: NSViewController {
    public static func presentOnRoot(_ presentable: any ViewPresentable, mode: NSViewController.PresentationMode) -> Self {
        Self(presentables: [presentable]) { windowController, viewController, _, completion in
            guard let presentingViewController = resolveViewController(viewController, windowController: windowController) else {
                logger.warning("presentOnRoot transition performed without a view controller context.")
                completion?()
                return
            }
            presentingViewController.present(onRoot: true, presentable.viewController, mode: mode) {
                presentable.presented(from: presentingViewController)
                completion?()
            }
        }
    }

    public static func present(_ presentable: any ViewPresentable, mode: NSViewController.PresentationMode) -> Self {
        Self(presentables: [presentable]) { windowController, viewController, _, completion in
            guard let presentingViewController = resolveViewController(viewController, windowController: windowController) else {
                logger.warning("present transition performed without a view controller context.")
                completion?()
                return
            }
            presentingViewController.present(onRoot: false, presentable.viewController, mode: mode) {
                presentable.presented(from: presentingViewController)
                completion?()
            }
        }
    }

    public static func dismissToRoot() -> Self {
        Self(presentables: []) { windowController, viewController, _, completion in
            guard let dismissingViewController = resolveViewController(viewController, windowController: windowController) else {
                completion?()
                return
            }
            dismissingViewController.dismiss(toRoot: true, completion: completion)
        }
    }

    public static func dismiss() -> Self {
        Self(presentables: []) { windowController, viewController, _, completion in
            guard let dismissingViewController = resolveViewController(viewController, windowController: windowController) else {
                completion?()
                return
            }
            dismissingViewController.dismiss(toRoot: false, completion: completion)
        }
    }
}

extension Transition where WindowController: NSWindowController {
    public static func show() -> Self {
        Self(presentables: []) { windowController, _, _, completion in
            windowController?.showWindow(nil)
            completion?()
        }
    }

    public static func show(_ presentable: any ViewPresentable) -> Self {
        Self(presentables: [presentable]) { windowController, _, _, completion in
            guard let windowController else {
                completion?()
                return
            }
            windowController.contentViewController = presentable.viewController
            windowController.showWindow(nil)
            presentable.presented(from: windowController)
            completion?()
        }
    }

    public static func close() -> Self {
        Self(presentables: []) { windowController, _, _, completion in
            windowController?.close()
            completion?()
        }
    }

    ///
    /// Presents the window of a WindowPresentable as a sheet on the context window.
    ///
    /// Sheet presentation is synchronous in AppKit, so the transition completion fires
    /// immediately after `beginSheet` returns. `NSWindow.beginSheet`'s own handler fires
    /// on sheet dismissal and is exposed through `onEnd` instead of gating completion.
    ///
    public static func beginSheet(_ presentable: any WindowPresentable, onEnd sheetEndHandler: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil) -> Self {
        Self(presentables: [presentable]) { windowController, _, _, completion in
            // Accessing `window` loads it on purpose: presenting a sheet requires the
            // window to materialize, matching showWindow(_:) semantics.
            guard let parentWindow = windowController?.window, let sheetWindow = presentable.windowController.window else {
                logger.warning("beginSheet transition performed without a window context.")
                completion?()
                return
            }
            parentWindow.beginSheet(sheetWindow) { modalResponse in
                MainActor.assumeIsolated {
                    sheetEndHandler?(modalResponse)
                }
            }
            presentable.presented(from: windowController)
            completion?()
        }
    }

    /// Wraps a view-level presentable in a fresh `NSWindow` and presents it as a sheet.
    public static func beginSheet(_ presentable: any ViewPresentable, onEnd sheetEndHandler: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil) -> Self {
        Self(presentables: [presentable]) { windowController, _, _, completion in
            guard let parentWindow = windowController?.window else {
                logger.warning("beginSheet transition performed without a window context.")
                completion?()
                return
            }
            let sheetWindow = NSWindow(contentViewController: presentable.viewController)
            parentWindow.beginSheet(sheetWindow) { modalResponse in
                MainActor.assumeIsolated {
                    sheetEndHandler?(modalResponse)
                }
            }
            presentable.presented(from: windowController)
            completion?()
        }
    }

    /// Ends the sheet currently attached to the context window (found via `attachedSheet`).
    public static func endSheet(response: NSApplication.ModalResponse = .OK) -> Self {
        Self(presentables: []) { windowController, _, _, completion in
            if let hostWindow = windowController?.window, let attachedSheetWindow = hostWindow.attachedSheet {
                hostWindow.endSheet(attachedSheetWindow, returnCode: response)
            }
            completion?()
        }
    }

    /// Ends the given presentable's window if it is currently shown as a sheet (found via `sheetParent`).
    public static func endSheet(_ presentable: any WindowPresentable, response: NSApplication.ModalResponse = .OK) -> Self {
        Self(presentables: []) { _, _, _, completion in
            if let sheetWindow = presentable.windowController.windowIfLoaded, let sheetParentWindow = sheetWindow.sheetParent {
                sheetParentWindow.endSheet(sheetWindow, returnCode: response)
            }
            completion?()
        }
    }

    /// Ends the context window itself if it is currently shown as a sheet.
    public static func endSheetOnTop() -> Self {
        Self(presentables: []) { windowController, _, _, completion in
            if let currentWindow = windowController?.window, let sheetParentWindow = currentWindow.sheetParent {
                sheetParentWindow.endSheet(currentWindow)
            }
            completion?()
        }
    }
}

extension Transition {
    ///
    /// Shows the window of a WindowPresentable. Unconstrained on purpose so that
    /// `AppTransition` (`Transition<Void, Void>`) can show SceneCoordinators.
    ///
    public static func show(_ presentable: any WindowPresentable) -> Self {
        Self(presentables: [presentable]) { _, _, _, completion in
            presentable.windowController.showWindow(nil)
            presentable.presented(from: nil)
            completion?()
        }
    }

    public static func none() -> Self {
        Self(presentables: []) { _, _, _, completion in
            completion?()
        }
    }

    public static func multiple<C: Collection>(_ transitions: C) -> Self where C.Element == Transition {
        return Self(presentables: transitions.flatMap { $0.presentables }) { windowController, viewController, options, completion in
            guard let firstTransition = transitions.first else {
                completion?()
                return
            }
            firstTransition.perform(on: windowController, in: viewController, with: options) {
                let remainingTransitions = Array(transitions.dropFirst())
                Transition
                    .multiple(remainingTransitions)
                    .perform(on: windowController, in: viewController, with: options, completion: completion)
            }
        }
    }

    public static func route<C: Coordinating>(_ route: C.Route, on coordinator: C) -> Self {
        let transition = coordinator.prepareTransition(for: route)
        return Transition(presentables: transition.presentables) { _, _, options, completion in
            coordinator.performTransition(transition, with: options) {
                completion?()
                coordinator.completeTransition(for: route)
            }
        }
    }

    public static func route<C: Coordinating>(on coordinator: C, to route: C.Route) -> Self {
        self.route(route, on: coordinator)
    }

    public static func trigger<Route: Routable>(_ route: Route, on router: any Router<Route>) -> Self {
        Transition(presentables: []) { _, _, options, completion in
            router.trigger(route, with: options, completion: completion)
        }
    }

    public static func perform<TransitionType: TransitionProtocol>(
        _ transition: TransitionType,
        on windowController: TransitionType.WindowController,
        in viewController: TransitionType.ViewController
    ) -> Transition {
        Transition(presentables: transition.presentables) { _, _, options, completion in
            transition.perform(on: windowController, in: viewController, with: options, completion: completion)
        }
    }
}

#endif
