// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LimpiaMac",
    platforms: [.macOS(Context.environment["LIMPIAMAC_RUST"] == "1" ? "26.0" : "13.0")],
    products: [.executable(name: "LimpiaMac", targets: ["LimpiaMac"])],
    targets: [
        .target(name: "LimpiaMacCore"),
        .executableTarget(name: "LimpiaMac", dependencies: ["LimpiaMacCore"]),
        .testTarget(name: "LimpiaMacCoreTests", dependencies: ["LimpiaMacCore"])
    ]
)
