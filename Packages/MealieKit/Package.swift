// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MealieKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v26), .macOS(.v26)], // macOS only so `swift test` runs without a simulator
    products: [.library(name: "MealieKit", targets: ["MealieKit"])],
    dependencies: [.package(url: "https://github.com/groue/GRDB.swift", from: "7.12.0")],
    targets: [
        .target(name: "MealieKit", dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
                resources: [.process("Resources")]),
        // The app's logic, which needs nothing from iOS: a link to App/Logic, so that it is tested here instead of in a
        // simulator. The app doesn't use this target: it compiles the same files itself.
        .target(name: "AppLogic", dependencies: ["MealieKit"], swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "MealieKitTests", dependencies: ["MealieKit", "AppLogic"], resources: [.copy("Fixtures")]),
    ]
)
