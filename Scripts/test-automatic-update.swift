// Tests the order in which automatic-upstream-update.zsh commits, pushes, and
// releases. It runs the real script in a throwaway copy of the repository, with
// a local bare repository as origin and a fake `gh`. Nothing is published.
//
// Run: swift -swift-version 6 Scripts/test-automatic-update.swift

import Foundation

let handbrakeVersion = "99.0.0"
let libdvdcssVersion = "9.9.9"
let repositoryRoot = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

// These stand in for zsh scripts and `gh`, which the script under test runs.
let fakeSync = """
#!/bin/zsh
while (( $# )); do [[ $1 == --output-file ]] && output=$2; shift; done
cat > "$output" <<'METADATA'
handbrake_tag=swiftrip-handbrake-99.0.0
handbrake_commit=1111111111111111111111111111111111111111
libdvdcss_tag=swiftrip-libdvdcss-9.9.9
libdvdcss_commit=2222222222222222222222222222222222222222
METADATA
"""

let fakePrepare = """
#!/bin/zsh
set -eu
source "${0:A:h}/lib/common.zsh"
while (( $# )); do
    case $1 in
        --handbrake-version) handbrake=$2 ;;
        --libdvdcss-version) libdvdcss=$2 ;;
        --output-dir) output=$2 ;;
    esac
    shift
done
version="$(swiftrip_tools_package_version $handbrake $libdvdcss)"
mkdir -p "$output/Manifest" "$output/ReleaseNotes" "$output/Packages"
print -r -- "{\\"version\\":\\"$version\\",\\"url\\":\\"https://github.com/fahlman/SwiftRip-Tools/releases/download/$version/fake.tar.gz\\"}" > "$output/Manifest/swiftrip-tools.json"
print -r -- "notes" > "$output/ReleaseNotes/$version.md"
print -r -- "package" > "$output/Packages/fake.tar.gz"
"""

let fakeGitHub = """
#!/bin/zsh
print -r -- "$1 $2" >> "$FAKE_GH/log"
case "$1 $2" in
    "release view") [[ -f "$FAKE_GH/released" ]] ;;
    "release create")
        [[ -f "$FAKE_GH/fail-create" ]] && exit 1
        while (( $# )); do [[ $1 == --target ]] && target=$2; shift; done
        print -rn -- "$target" > "$FAKE_GH/target"
        git --git-dir="$FAKE_ORIGIN" show "$target:Manifest/swiftrip-tools.json" > "$FAKE_GH/manifest-at-target"
        git --git-dir="$FAKE_ORIGIN" show "$target:Scripts/build-libdvdcss.zsh" > "$FAKE_GH/pins-at-target"
        : > "$FAKE_GH/released" ;;
    "api --method") cat > "$FAKE_GH/dispatch.json" ;;
    *) exit 64 ;;
esac
"""

struct Result {
    var status: Int32
    var output: String
}

func run(_ arguments: [String], in directory: URL, environment: [String: String] = [:]) throws -> Result {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = arguments
    process.currentDirectoryURL = directory
    var merged = ProcessInfo.processInfo.environment
    merged["GIT_CONFIG_GLOBAL"] = "/dev/null"
    merged["GITHUB_OUTPUT"] = nil
    merged.merge(environment) { _, new in new }
    process.environment = merged
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return Result(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
}

@discardableResult
func git(_ arguments: String..., in directory: URL) throws -> String {
    let identity = ["-c", "user.name=Test", "-c", "user.email=test@example.invalid"]
    let result = try run(["git"] + identity + arguments, in: directory)
    guard result.status == 0 else {
        fatalError("git \(arguments.joined(separator: " ")) failed: \(result.output)")
    }
    return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
}

func write(_ text: String, to url: URL, executable: Bool = false) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try (text + "\n").write(to: url, atomically: false, encoding: .utf8)
    if executable {
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
}

struct Sandbox {
    let root: URL
    let origin: URL
    let work: URL
    let fake: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "publisher-test-\(UUID().uuidString)")
        origin = root.appending(path: "origin.git")
        work = root.appending(path: "work")
        fake = root.appending(path: "gh")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        for path in try git("ls-files", in: repositoryRoot).split(separator: "\n").map(String.init) {
            let destination = work.appending(path: path)
            let source = repositoryRoot.appending(path: path)
            // The shared-rules links point outside the repository.
            if try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true { continue }
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: destination)
        }
        try write(fakeSync, to: work.appending(path: "Scripts/sync-upstream-sources.zsh"), executable: true)
        try write(fakePrepare, to: work.appending(path: "Scripts/prepare-tool-update.zsh"), executable: true)
        try write(fakeGitHub, to: fake.appending(path: "gh"), executable: true)

        try git("init", "--quiet", "--bare", "--initial-branch=main", origin.path, in: root)
        try git("init", "--quiet", "--initial-branch=main", in: work)
        try git("add", "--all", in: work)
        try git("commit", "--quiet", "-m", "Start", in: work)
        try git("remote", "add", "origin", origin.path, in: work)
        try git("push", "--quiet", "origin", "main", in: work)
    }

    func publish() throws -> Result {
        try run(
            ["Scripts/automatic-upstream-update.zsh",
             "--handbrake-version", handbrakeVersion,
             "--libdvdcss-version", libdvdcssVersion],
            in: work,
            environment: [
                "PATH": fake.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"),
                "FAKE_GH": fake.path,
                "FAKE_ORIGIN": origin.path,
                "SWIFTRIP_AUTOMATION_TOKEN": "fake",
                "SWIFTRIP_TOOLS_BRANCH": "main",
            ]
        )
    }

    func originHead() throws -> String { try git("rev-parse", "main", in: origin) }
    func originTree() throws -> String { try git("rev-parse", "main^{tree}", in: origin) }
    func contents(_ name: String) -> String {
        (try? String(contentsOf: fake.appending(path: name), encoding: .utf8)) ?? ""
    }
    var createdRelease: Bool { contents("log").contains("release create") }
}

func expect(_ condition: Bool, _ message: String, _ result: Result) {
    guard !condition else { return }
    print("FAIL: \(message)\n\(result.output)")
    exit(1)
}

func test(_ name: String, _ body: (Sandbox) throws -> Void) throws {
    print("Test: \(name)")
    let sandbox = try Sandbox()
    defer { try? FileManager.default.removeItem(at: sandbox.root) }
    try body(sandbox)
}

try test("the release targets the pushed commit that records it") { sandbox in
    let result = try sandbox.publish()
    let head = try sandbox.originHead()
    expect(result.status == 0, "publishing succeeds", result)
    expect(sandbox.contents("target") == head, "the release targets the exact pushed commit", result)
    expect(sandbox.contents("manifest-at-target").contains("handbrake-99.0.0-libdvdcss-9.9.9"),
           "the tagged commit's manifest names the release", result)
    expect(sandbox.contents("pins-at-target").contains("LIBDVDCSS_VERSION=\"9.9.9\""),
           "the tagged commit's build pins match the release", result)
    expect(sandbox.contents("dispatch.json").contains(head), "SwiftRip receives the same commit", result)
}

try test("a failed release leaves the branch's files as they were") { sandbox in
    try write("", to: sandbox.fake.appending(path: "fail-create"))
    let tree = try sandbox.originTree()
    let result = try sandbox.publish()
    let finalTree = try sandbox.originTree()
    expect(result.status != 0, "publishing fails", result)
    expect(finalTree == tree, "the pins are reverted", result)
    expect(sandbox.contents("dispatch.json").isEmpty, "nothing is sent to SwiftRip", result)
}

try test("nothing is published when the branch has moved") { sandbox in
    let other = sandbox.root.appending(path: "other")
    try git("clone", "--quiet", sandbox.origin.path, other.path, in: sandbox.root)
    try git("commit", "--quiet", "--allow-empty", "-m", "Meanwhile", in: other)
    try git("push", "--quiet", "origin", "main", in: other)
    let head = try sandbox.originHead()
    let result = try sandbox.publish()
    let finalHead = try sandbox.originHead()
    expect(result.status != 0, "publishing fails", result)
    expect(!sandbox.createdRelease, "no release is created", result)
    expect(finalHead == head, "the branch is untouched", result)
}

try test("an existing release tag is never reused") { sandbox in
    try git("tag", "handbrake-99.0.0-libdvdcss-9.9.9-macos-27.0", "main", in: sandbox.origin)
    let head = try sandbox.originHead()
    let result = try sandbox.publish()
    let finalHead = try sandbox.originHead()
    expect(result.status != 0, "publishing fails", result)
    expect(!sandbox.createdRelease, "no release is created", result)
    expect(finalHead == head, "the branch is untouched", result)
}

print("Publisher tests passed.")
