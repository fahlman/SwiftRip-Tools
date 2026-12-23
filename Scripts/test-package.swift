// Tests that package-swiftrip-tools.zsh makes the same package from the same two
// files, whoever builds it and when. The real script packages small text files, with
// verification replaced.
//
// Run: swift -swift-version 6 Scripts/test-package.swift

import Foundation

let scripts = URL(filePath: #filePath).deletingLastPathComponent()
let root = FileManager.default.temporaryDirectory.appending(path: "package-test-\(UUID().uuidString)")
let artifacts = root.appending(path: "Artifacts/macos-arm64")
let package = root.appending(path: "Packages/swiftrip-tools-macos-arm64-handbrake-9.8.7-libdvdcss-6.5.4-macos-27.0.tar.gz")
let tools = root.appending(path: "tools")
let names = ["HandBrakeCLI", "libdvdcss.2.dylib"]

func run(_ arguments: String...) throws -> (status: Int32, output: String) {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = arguments
    // The scripts read SWIFTRIP_* settings, which could name another package, so none
    // is inherited. A gzip that fails stands in for one a developer has installed.
    var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("SWIFTRIP_") }
    environment["PATH"] = tools.path + ":" + (environment["PATH"] ?? "/usr/bin:/bin")
    process.environment = environment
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

/// The owner and group recorded for each file in an archive.
func owners(in archive: URL) throws -> [String] {
    let listing = try run("/usr/bin/tar", "-tvf", archive.path)
    expect(listing.status == 0, "the archive can be listed", listing.output)
    return listing.output.split(separator: "\n").map { $0.split(separator: " ")[2...3].joined(separator: " ") }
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
    expect(!result.output.contains("WARNING"), "a correct run prints no warning", result.output)
    return try Data(contentsOf: package)
}

defer { try? FileManager.default.removeItem(at: root) }
for folder in [artifacts, tools, root.appending(path: "Scripts/lib"), root.appending(path: "Manifest")] {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
}
for script in ["package-swiftrip-tools.zsh", "lib/common.zsh"] {
    try FileManager.default.copyItem(at: scripts.appending(path: script), to: root.appending(path: "Scripts/\(script)"))
}
for (path, script) in [
    ("Scripts/verify-swiftrip-tools.zsh", "#!/bin/zsh\n"), ("tools/gzip", "#!/bin/zsh\nexit 1\n"),
] {
    let file = root.appending(path: path)
    try Data(script.utf8).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
}
// The package is named for the versions pinned here.
let commit = String(repeating: "1", count: 40)
try Data(#"{"handbrake":{"version":"9.8.7","commit":"\#(commit)"},"libdvdcss":{"version":"6.5.4","commit":"\#(commit)"}}"#.utf8)
    .write(to: root.appending(path: "Manifest/sources.json"))

let first = try makePackage(builtAt: Date(timeIntervalSince1970: 1_600_000_000.5), permissions: 0o755)
let second = try makePackage(builtAt: Date(timeIntervalSince1970: 1_700_000_000), permissions: 0o700)
let listing = try run("/usr/bin/tar", "-tvf", package.path).output
expect(first == second, "the same files make the same package", listing)
expect(try owners(in: package) == ["root wheel", "root wheel"], "the package names no account from this Mac", listing)

// The same files under another owner, whose name is also in their path.
let other = root.appending(path: "other.tar")
let archived = try run("/usr/bin/tar", "-cf", other.path, "--uname", "mac", "--gname", "staff",
                       "-C", root.appending(path: "Artifacts").path, "macos-arm64/HandBrakeCLI", "macos-arm64/libdvdcss.2.dylib")
expect(archived.status == 0, "another archive can be made", archived.output)
expect(try owners(in: other) == ["mac staff", "mac staff"], "the check reads the owner, not the path", archived.output)

let unpacked = root.appending(path: "Unpacked")
try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
let extraction = try run("/usr/bin/tar", "-xzf", package.path, "-C", unpacked.path)
expect(extraction.status == 0, "the package unpacks", extraction.output)
for name in names {
    let file = unpacked.appending(path: "macos-arm64/\(name)")
    expect(FileManager.default.contentsEqual(atPath: file.path, andPath: artifacts.appending(path: name).path), "\(name) is unchanged", listing)
    expect(FileManager.default.isExecutableFile(atPath: file.path), "\(name) can run", listing)
}
print("Packaging tests passed.")
