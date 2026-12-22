// Tests that select-xcode.zsh stops when the reviewed Xcode is missing or is a
// different build, and exports it when it matches. Uses stand-in Xcode folders.
//
// Run: swift -swift-version 6 Scripts/test-select-xcode.swift

import Foundation

let script = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "select-xcode.zsh")
/// The version and build the script names, so that a newer Xcode changes only the script.
func named(_ setting: String) throws -> String {
    let lines = try String(contentsOf: script, encoding: .utf8).split(separator: "\n")
    guard let line = lines.first(where: { $0.hasPrefix("\(setting)=\"") }) else {
        print("FAIL: select-xcode.zsh does not set \(setting)")
        exit(1)
    }
    return String(line.dropFirst(setting.count + 2).dropLast())
}
let version = try named("XCODE_VERSION")
let reviewedBuild = try named("XCODE_BUILD")
let root = FileManager.default.temporaryDirectory.appending(path: "select-xcode-test-\(UUID().uuidString)")

func select(_ name: String, build: String?) throws -> (status: Int32, exported: String) {
    let applications = root.appending(path: name)
    let binaries = applications.appending(path: "Xcode_\(version).app/Contents/Developer/usr/bin")
    try FileManager.default.createDirectory(at: binaries, withIntermediateDirectories: true)
    if let build {
        let xcodebuild = binaries.appending(path: "xcodebuild")
        try "#!/bin/zsh\nprint 'Xcode \(version)'\nprint 'Build version \(build)'\n"
            .write(to: xcodebuild, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: xcodebuild.path)
    }
    let environmentFile = applications.appending(path: "github-env")
    try "".write(to: environmentFile, atomically: false, encoding: .utf8)

    let process = Process()
    process.executableURL = script
    process.arguments = [applications.path]
    var environment = ProcessInfo.processInfo.environment
    environment["GITHUB_ENV"] = environmentFile.path
    process.environment = environment
    try process.run()
    process.waitUntilExit()
    return (process.terminationStatus, try String(contentsOf: environmentFile, encoding: .utf8))
}

defer { try? FileManager.default.removeItem(at: root) }

let missing = try select("missing", build: nil)
let wrong = try select("wrong", build: "\(reviewedBuild)a")
let right = try select("right", build: reviewedBuild)

guard missing.status != 0, missing.exported.isEmpty,
      wrong.status != 0, wrong.exported.isEmpty,
      right.status == 0, right.exported.hasPrefix("DEVELOPER_DIR="),
      right.exported.contains("right/Xcode_\(version).app/Contents/Developer")
else {
    print("FAIL: missing \(missing), wrong build \(wrong), right build \(right)")
    exit(1)
}
print("Xcode selection tests passed.")
