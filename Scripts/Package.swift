// swift-tools-version: 6.4
import PackageDescription

// The scripts that build, check, package and publish the tools. `swiftrip-tools` is the
// command. Everything it does is in ToolScripts, where the tests can reach it.
let package = Package(
    name: "swiftrip-tools",
    // The same minimum as the tools (Settings.swift), so that any Mac that can run them can
    // build them.
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "ToolScripts"),
        .executableTarget(name: "swiftrip-tools", dependencies: ["ToolScripts"]),
        .testTarget(name: "ToolScriptsTests", dependencies: ["ToolScripts"]),
    ],
    swiftLanguageModes: [.v6]
)
