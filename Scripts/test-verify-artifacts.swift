// Tests that verify-swiftrip-tools.zsh judges each binary by its own slices, not by
// the name of the folder it is in, and refuses one that loads a library macOS does
// not provide. The real script checks small binaries compiled here; none is run.
//
// Run: swift -swift-version 6 Scripts/test-verify-artifacts.swift

import Foundation

let scripts = URL(filePath: #filePath).deletingLastPathComponent()
let root = FileManager.default.temporaryDirectory.appending(path: "verify-artifacts-test-\(UUID().uuidString)")
let artifacts = root.appending(path: "Artifacts/macos-arm64")

func run(_ arguments: [String]) throws -> (status: Int32, output: String) {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = arguments
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

func compile(_ source: String, to name: String, in folder: URL = artifacts, slices: [String], options: [String] = []) throws {
    let file = root.appending(path: "\(name).c")
    try source.write(to: file, atomically: false, encoding: .utf8)
    let result = try run(["xcrun", "clang", "-mmacosx-version-min=11.0"] + slices.flatMap { ["-arch", $0] }
        + options + [file.path, "-o", folder.appending(path: name).path])
    guard result.status == 0 else { fatalError("Could not compile \(name): \(result.output)") }
}

/// Verifies minimal stand-ins for HandBrakeCLI and libdvdcss, each linked with the
/// extra options given.
func verify(handbrake: [String], libdvdcss: [String], handbrakeOptions: [String] = [],
            libdvdcssOptions: [String] = []) throws -> (status: Int32, output: String) {
    try compile("""
        __attribute__((used)) static const char loader[] = "@executable_path/../Frameworks/libdvdcss.2.dylib";
        int main(void) { return 0; }
        """, to: "HandBrakeCLI", slices: handbrake, options: handbrakeOptions)
    try compile("int dvdcss(void) { return 0; }", to: "libdvdcss.2.dylib", slices: libdvdcss,
                options: ["-dynamiclib", "-install_name", "@rpath/libdvdcss.2.dylib"] + libdvdcssOptions)
    return try run([root.appending(path: "Scripts/verify-swiftrip-tools.zsh").path])
}

defer { try? FileManager.default.removeItem(at: root) }
try FileManager.default.createDirectory(at: artifacts, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: root.appending(path: "Scripts/lib"), withIntermediateDirectories: true)
for script in ["verify-swiftrip-tools.zsh", "lib/common.zsh"] {
    try FileManager.default.copyItem(at: scripts.appending(path: script), to: root.appending(path: "Scripts/\(script)"))
}

let arm = ["arm64"], intel = ["x86_64"], universal = ["arm64", "x86_64"]
for (handbrake, libdvdcss, rejected) in [
    (arm, arm, nil),
    (intel, arm, "HandBrakeCLI"),
    (arm, intel, "libdvdcss.2.dylib"),
    (universal, arm, "HandBrakeCLI"),
    (arm, universal, "libdvdcss.2.dylib"),
] as [([String], [String], String?)] {
    let result = try verify(handbrake: handbrake, libdvdcss: libdvdcss)
    let expected = if let rejected {
        result.status != 0 && result.output.contains("ERROR: \(rejected) must be arm64 only")
    } else {
        result.status == 0
    }
    guard expected else {
        print("FAIL: HandBrakeCLI \(handbrake), libdvdcss \(libdvdcss)\n\(result.output)")
        exit(1)
    }
}

// A library the build machine has and a user's Mac does not. Neither a binary's own
// name nor a path that only starts in a macOS folder makes it one macOS provides.
for name in ["/Users/builder/lib/libextra.dylib", "@rpath/libextra.dylib", "/opt/homebrew/lib/libextra.dylib",
             "@rpath/HandBrakeCLI", "/usr/lib/../../Users/builder/lib/libextra.dylib"] {
    try compile("int extra(void) { return 0; }", to: "libextra.dylib", in: root, slices: arm,
                options: ["-dynamiclib", "-install_name", name])
    let link = ["-Wl,-needed_library,\(root.appending(path: "libextra.dylib").path)"]
    for (binary, result) in [
        ("HandBrakeCLI", try verify(handbrake: arm, libdvdcss: arm, handbrakeOptions: link)),
        ("libdvdcss.2.dylib", try verify(handbrake: arm, libdvdcss: arm, libdvdcssOptions: link)),
    ] {
        guard result.status != 0, result.output.contains("ERROR: \(binary) loads libraries"), result.output.contains(name) else {
            print("FAIL: \(binary) loads \(name)\n\(result.output)")
            exit(1)
        }
    }
}
print("Artifact verification tests passed.")
