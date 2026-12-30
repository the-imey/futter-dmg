// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FUtter",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "FUtter", targets: ["FUtter"])
    ],
    targets: [
        .systemLibrary(
            name: "CFUtterCore",
            path: "Sources/CFUtterCore"
        ),
        .executableTarget(
            name: "FUtter",
            dependencies: ["CFUtterCore"],
            path: "Sources/FUtter",
            resources: [
                .copy("Resources/YekanBakhFaNum-VF.ttf")
            ]
        )
    ]
)
