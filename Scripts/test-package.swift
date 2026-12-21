// Tests that package-swiftrip-tools.zsh makes the same package from the same two
// files, whoever builds it and when. The real script packages small text files, with
// verification replaced.
//
// Run: swift -swift-version 6 Scripts/test-package.swift

import Foundation

let scripts = URL(filePath: #filePath).deletingLastPathComponent()
let root = FileManager.default.temporaryDirectory.appending(path: "package-test-\(UUID().uuidString)")
let artifacts = root.appending(path: "Artifacts/macos-arm64")
let package = root.appending(path: "Packages/fake.tar.gz")
let names = ["HandBrakeCLI", "libdvdcss.2.dylib"]

func run(_ arguments: String...) throws -> (status: Int32, output: String) {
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

func expect(_ condition: Bool, _ message: String, _ output: String) {
    guard !condition else { return }
    print("FAIL: \(message)\n\(output)")
    exit(1)
}

/// Packages the two files as if they had been built at `date` with `permissions`.
func makePackage(builtAt date: Date, permissions: Int) throws -> Data {
    for name in names {
        let file = artifacts.appending(path: name)
        try Data(name.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date, .posixPermissions: permissions], ofItemAtPath: file.path)
    }
    let result = try run(root.appending(path: "Scripts/package-swiftrip-tools.zsh").path)
    expect(result.status == 0, "packaging succeeds", result.output)
    return try Data(contentsOf: package)
}

defer { try? FileManager.default.removeItem(at: root) }
for folder in [artifacts, root.appending(path: "Scripts/lib"), root.appending(path: "Manifest")] {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
}
for script in ["package-swiftrip-tools.zsh", "lib/common.zsh"] {
    try FileManager.default.copyItem(at: scripts.appending(path: script), to: root.appending(path: "Scripts/\(script)"))
}
let verifier = root.appending(path: "Scripts/verify-swiftrip-tools.zsh")
try Data("#!/bin/zsh\n".utf8).write(to: verifier)
try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: verifier.path)
try Data(#"{"version":"fake","artifactName":"fake.tar.gz","sha256":"0"}"#.utf8)
    .write(to: root.appending(path: "Manifest/swiftrip-tools.json"))

let first = try makePackage(builtAt: Date(timeIntervalSince1970: 1_600_000_000.5), permissions: 0o755)
let second = try makePackage(builtAt: Date(timeIntervalSince1970: 1_700_000_000), permissions: 0o700)
let listing = try run("tar", "-tvzf", package.path).output
expect(first == second, "the same files make the same package", listing)
expect(!listing.contains(NSUserName()), "the package does not name the account that built it", listing)

let unpacked = root.appending(path: "Unpacked")
try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
let extraction = try run("tar", "-xzf", package.path, "-C", unpacked.path)
expect(extraction.status == 0, "the package unpacks", extraction.output)
for name in names {
    let file = unpacked.appending(path: "macos-arm64/\(name)")
    expect(FileManager.default.contentsEqual(atPath: file.path, andPath: artifacts.appending(path: name).path), "\(name) is unchanged", listing)
    expect(FileManager.default.isExecutableFile(atPath: file.path), "\(name) can run", listing)
}
print("Packaging tests passed.")
