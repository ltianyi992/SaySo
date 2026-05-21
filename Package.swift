// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ContextTranslator",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ContextTranslator", targets: ["ContextTranslator"])
    ],
    targets: [
        .executableTarget(
            name: "ContextTranslator",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("Security")
            ]
        )
    ]
)
