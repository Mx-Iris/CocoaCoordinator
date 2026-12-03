// swift-tools-version:6.1
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "CocoaCoordinator",
    platforms: [.macOS(.v11)],
    products: [
        .library(
            name: "CocoaCoordinator",
            targets: ["CocoaCoordinator"]
        ),
        .library(
            name: "RxCocoaCoordinator",
            targets: ["RxCocoaCoordinator"]
        ),
    ],
    traits: [
        .trait(
            name: "StateRestoration",
            description: "Restores SceneCoordinator windows through AppKit state restoration. Adds a dependency on FrameworkToolbox."
        ),
        // Off by default: a client that does not enable it neither compiles the
        // restoration code nor resolves FrameworkToolbox.
        .default(enabledTraits: []),
    ],
    dependencies: [
        .package(
            url: "https://github.com/ReactiveX/RxSwift",
            from: "6.0.0"
        ),
        .package(
            url: "https://github.com/Mx-Iris/FrameworkToolbox",
            from: "0.21.0"
        ),
    ],
    targets: [
        .target(
            name: "CocoaCoordinator",
            dependencies: [
                .product(
                    name: "ObjCRuntimeToolbox",
                    package: "FrameworkToolbox",
                    condition: .when(traits: ["StateRestoration"])
                ),
            ]
        ),
        .target(
            name: "RxCocoaCoordinator", dependencies: [
                "CocoaCoordinator",
                .product(name: "RxSwift", package: "RxSwift"),
                .product(name: "RxCocoa", package: "RxSwift"),
            ]
        ),
        .testTarget(
            name: "CocoaCoordinatorTests",
            dependencies: ["CocoaCoordinator"]
        ),
        .testTarget(
            name: "RxCocoaCoordinatorTests",
            dependencies: [
                "CocoaCoordinator",
                "RxCocoaCoordinator",
                .product(name: "RxSwift", package: "RxSwift"),
            ]
        ),
    ],
    // Tools version 6 defaults targets to the Swift 6 language mode; the package
    // has not been migrated, so it stays in Swift 5 mode.
    swiftLanguageModes: [.v5]
)
