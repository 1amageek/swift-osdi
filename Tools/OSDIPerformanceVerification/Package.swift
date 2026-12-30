// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "OSDIPerformanceVerification",
    platforms: [.macOS(.v26)],
    dependencies: [.package(name: "swift-osdi", path: "../.."),
                   .package(url: "https://github.com/1amageek/CircuiteFoundation.git", exact: "26.1021.1")],
    targets: [
        .target(name: "DirectABI", cSettings: [.unsafeFlags(["-O2"])]),
        .executableTarget(name: "PerformanceProbe", dependencies: [
            "DirectABI",
            .product(name: "OSDIRuntime", package: "swift-osdi"),
            .product(name: "OSDIContracts", package: "swift-osdi"),
            .product(name: "CircuiteFoundation", package: "CircuiteFoundation"),
            .product(name: "CircuiteFoundationCrypto", package: "CircuiteFoundation"),
            .product(name: "CircuiteFoundationFoundation", package: "CircuiteFoundation"),
            .product(name: "CircuiteFoundationFileSystem", package: "CircuiteFoundation")])
    ])
