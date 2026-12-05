// swift-tools-version:5.9
// Lets CI run the metadata reader / cleaner unit tests with `swift test` on macOS.
// The iOS app itself is built by XcodeGen + xcodebuild (Shared/Core is compiled straight into it).
import PackageDescription

let package = Package(
    name: "CleanEditCore",
    platforms: [.macOS(.v13), .iOS(.v16)],
    targets: [
        .target(name: "CleanEditCore", path: "Shared/Core"),
        .testTarget(name: "CleanEditCoreTests", dependencies: ["CleanEditCore"], path: "Tests/CleanEditCoreTests"),
    ]
)
