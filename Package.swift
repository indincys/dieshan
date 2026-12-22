// swift-tools-version: 6.0
import PackageDescription

let vendor = Context.packageDirectory + "/Vendor"

let package = Package(
    name: "TokenDaily",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "CZstd", linkerSettings: [.unsafeFlags(["\(vendor)/libzstd.a"])]),
        .target(name: "UsageCore", dependencies: ["CZstd"],
                swiftSettings: [.swiftLanguageMode(.v5)],
                linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "PriceLink", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "PriceService", dependencies: ["PriceLink"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "TokenDaily", dependencies: ["UsageCore", "PriceLink"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "UsageCoreTests", dependencies: ["UsageCore"],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
