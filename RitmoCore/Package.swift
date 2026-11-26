// swift-tools-version:5.9
import PackageDescription

// Logica condivisa tra app iPhone e app Apple Watch.
// Non dipende da HealthKit, quindi si può testare con `swift test`.
let package = Package(
    name: "RitmoCore",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [
        .library(name: "RitmoCore", targets: ["RitmoCore"]),
    ],
    targets: [
        .target(name: "RitmoCore"),
        .testTarget(name: "RitmoCoreTests", dependencies: ["RitmoCore"]),
    ]
)
