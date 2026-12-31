// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LimpiaMac",
    platforms: [.macOS(Context.environment["LIMPIAMAC_RUST"] == "1" ? "26.0" : "13.0")],
    products: [.executable(name: "LimpiaMac", targets: ["LimpiaMac"])],
    targets: [
        .target(name: "LimpiaMacCore"),
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.2/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "0510ce38ba0f7404ea1898c90eb6126990f995fca74e6d0e6145651e5896fa68"
        ),
        .executableTarget(name: "LimpiaMac", dependencies: ["LimpiaMacCore", "Sparkle"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(name: "LimpiaMacCoreTests", dependencies: ["LimpiaMacCore"])
    ]
)
