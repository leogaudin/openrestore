// swift-tools-version: 6.0
import PackageDescription

// Everything testable lives here; the app target will be SwiftUI views and wiring.
let package = Package(
    name: "OpenRestoreKit",
    platforms: [.macOS(.v15)],
    products: [.library(name: "Pipeline", targets: ["Pipeline"])],
    targets: [
        .target(name: "Pipeline"),
        .testTarget(name: "PipelineTests", dependencies: ["Pipeline"], resources: [.copy("Fixtures")]),
    ]
)
