// swift-tools-version: 6.0
import PackageDescription

// Everything testable lives here; the app target will be SwiftUI views and wiring.
let package = Package(
    name: "OpenRestoreKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Pipeline", targets: ["Pipeline"]),
        .library(name: "Models", targets: ["Models"]),
        .library(name: "Restore", targets: ["Restore"]),
    ],
    dependencies: [
        // Pinned exactly: a change in how the models compute should be a deliberate bump.
        .package(url: "https://github.com/ml-explore/mlx-swift.git", exact: "0.33.1"),
    ],
    targets: [
        .target(name: "Pipeline"),
        .target(name: "Models", dependencies: ["Pipeline"]),
        .target(name: "Kandinsky", dependencies: ["Pipeline", .product(name: "MLX", package: "mlx-swift"),
                                                 .product(name: "MLXFast", package: "mlx-swift"),
                                                 .product(name: "MLXRandom", package: "mlx-swift")]),
        .target(name: "SeedVR2", dependencies: ["Pipeline", .product(name: "MLX", package: "mlx-swift"),
                                               .product(name: "MLXFast", package: "mlx-swift"),
                                               .product(name: "MLXFFT", package: "mlx-swift"),
                                               .product(name: "MLXRandom", package: "mlx-swift")]),
        .testTarget(name: "SeedVR2Tests", dependencies: ["SeedVR2", "Pipeline"]),
        .testTarget(name: "KandinskyTests", dependencies: ["Kandinsky", "Pipeline"]),
        .target(name: "Restore", dependencies: ["Kandinsky", "SeedVR2", "Models", "Pipeline"]),
        .testTarget(name: "RestoreTests", dependencies: ["Restore", "Pipeline"]),
        .executableTarget(name: "openrestore-cli", dependencies: ["Kandinsky", "SeedVR2", "Models", "Pipeline"]),
        .testTarget(name: "PipelineTests", dependencies: ["Pipeline"], resources: [.copy("Fixtures")]),
    ]
)
