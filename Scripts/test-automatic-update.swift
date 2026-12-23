// Tests the scripts that find, prepare, publish, and restore the tools: what they do
// when all goes well, and that they stop when they must. The real scripts run in a
// throwaway copy of the repository, with local repositories, a fake `gh`, and
// stand-ins for downloads and the build. Nothing is published.
//
// Run: swift -swift-version 6 Scripts/test-automatic-update.swift

import Foundation

let releaseTag = "handbrake-99.0.0-libdvdcss-9.9.9-macos-27.0"
let packageName = "swiftrip-tools-macos-arm64-\(releaseTag).tar.gz"
let handbrakeCommit = String(repeating: "1", count: 40)
let libdvdcssCommit = String(repeating: "2", count: 40)
let repositoryRoot = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

// These stand in for zsh scripts and `gh`, which the scripts under test run.
let fakeSync = """
#!/bin/zsh
set -eu
source "${0:A:h}/lib/common.zsh"
print sync >> "$FAKE_GH/log"
while (( $# )); do
    case $1 in
        --handbrake-version) HANDBRAKE_VERSION=$2 ;;
        --libdvdcss-version) LIBDVDCSS_VERSION=$2 ;;
        --output-file) output=$2 ;;
    esac
    shift
done
HANDBRAKE_COMMIT=\(handbrakeCommit) LIBDVDCSS_COMMIT=\(libdvdcssCommit)
write_sources "$output"
"""

let fakePrepare = """
#!/bin/zsh
set -eu
source "${0:A:h}/lib/common.zsh"
while (( $# )); do
    if [[ $1 == --output-dir ]]; then output=$2; fi
    shift
done
read_sources "$SOURCES_FILE"
version="$(swiftrip_tools_package_version $HANDBRAKE_VERSION $LIBDVDCSS_VERSION)"
name="$(swiftrip_tools_artifact_name $version)"
mkdir -p "$output/Manifest" "$output/ReleaseNotes" "$output/Packages"
print -r -- "${FAKE_PACKAGE:-package}" > "$output/Packages/$name"
sha="$(sha256_file "$output/Packages/$name")"
url="https://github.com/fahlman/SwiftRip-Tools/releases/download/$version/$name"
git -C "${0:A:h}" rev-parse HEAD > "$output/tools-revision.txt"
write_sources "$output/Manifest/sources.json"
print -r -- "{\\"version\\":\\"$version\\",\\"artifactName\\":\\"$name\\",\\"url\\":\\"$url\\",\\"sha256\\":\\"$sha\\"}" > "$output/Manifest/swiftrip-tools.json"
print -r -- "notes" > "$output/ReleaseNotes/$version.md"
print -r -- "the archives that a build of commit \\`\(handbrakeCommit)\\` downloaded" > "$output/LIBRARY_LICENSES.md"
print -r -- "${GH_TOKEN-}${GITHUB_TOKEN-}${SWIFTRIP_AUTOMATION_TOKEN-}" > "$FAKE_GH/prepare-settings"
if [[ -f "$FAKE_GH/move-main-during-build" ]]; then
    export GIT_DIR="$FAKE_ORIGIN"
    git update-ref refs/heads/main "$(git commit-tree 'main^{tree}' -p main -m Meanwhile)"
fi
if [[ -f "$FAKE_GH/commit-during-build" ]]; then
    git -C "${0:A:h}" commit --quiet --allow-empty -m Meanwhile
fi
if [[ -f "$FAKE_GH/stage-during-build" ]]; then
    print Meanwhile >> "${0:A:h}/../README.md"
    git -C "${0:A:h}/.." add README.md
fi
if [[ -f "$FAKE_GH/hide-during-build" ]]; then
    print Meanwhile >> "${0:A:h}/select-xcode.zsh"
    git -C "${0:A:h}/.." update-index --assume-unchanged Scripts/select-xcode.zsh
fi
"""

// $FAKE_GH holds one folder per fake release, named by its ID, and the switches
// that make calls misbehave. The run under test creates release 101.
let fakeGitHub = """
#!/bin/zsh
setopt null_glob
print -r -- "$*" >> "$FAKE_GH/log"
on() { [[ -f "$FAKE_GH/$1" ]] }
origin() { git --git-dir="$FAKE_ORIGIN" "$@" }
add_release() {
    mkdir -p "$FAKE_GH/releases/$1"
    print -rn -- "$2" > "$FAKE_GH/releases/$1/tag"
    print -rn -- "$3" > "$FAKE_GH/releases/$1/draft"
    : > "$FAKE_GH/releases/$1/assets"
}
tag_of() { print -r -- "$(<"$FAKE_GH/releases/$1/tag")" }
draft_of() { print -r -- "$(<"$FAKE_GH/releases/$1/draft")" }
show() {
    print -r -- "$1 $(tag_of $1) $(draft_of $1)"
    cat "$FAKE_GH/releases/$1/assets"
}
# Changes a shared build setting on main, as another author might.
move_main() {
    local copy="$FAKE_GH/copy"
    git clone --quiet "$FAKE_ORIGIN" "$copy"
    sed -i '' 's/^SWIFTRIP_TOOLS_MIN_MACOS=.*/SWIFTRIP_TOOLS_MIN_MACOS="28.0"/' "$copy/Scripts/lib/common.zsh"
    git -C "$copy" commit --quiet -a -m "Raise the minimum macOS"
    git -C "$copy" push --quiet origin main
}

[[ "$1" == api ]] || exit 64
shift
method=GET
if [[ "$1" == --method ]]; then method=$2; shift 2; fi
if [[ "$1" == --paginate ]]; then
    on fail-lookup && exit 1
    wanted="${4#*.tag_name == \\"}"
    wanted="${wanted%%\\"*}"
    for folder in "$FAKE_GH"/releases/*(/); do
        id="${folder:t}"
        [[ "$(tag_of $id)" == "$wanted" ]] && print -r -- "$id"$'\\t'"$(draft_of $id)"
    done
    exit 0
fi
url=$1
shift
case "$method $url" in
    "POST repos/fahlman/SwiftRip/dispatches") cat > "$FAKE_GH/dispatch.json" ;;
    "POST repos/"*"/releases")
        on fail-create && exit 1
        for argument in "$@"; do
            [[ $argument == tag_name=* ]] && tag="${argument#tag_name=}"
        done
        add_release 101 "$tag" true
        on second-draft && add_release 202 "$tag" true
        on late-tag && origin tag "$tag" main
        print -r -- "101 https://uploads.test/releases/101/assets{?name,label}" ;;
    "POST https://uploads.test/"*)
        on fail-upload && exit 1
        while (( $# )); do [[ $1 == --input ]] && file=$2; shift; done
        sha="$(shasum -a 256 "$file" | awk '{print $1}')"
        on wrong-digest && sha=0000
        on no-asset && exit 0
        id="${url#*/releases/}"
        print -r -- "${url##*name=} sha256:$sha" > "$FAKE_GH/releases/${id%%/*}/assets" ;;
    "PATCH repos/"*)
        on fail-publish && exit 1
        id="${url##*/}"
        print -rn -- false > "$FAKE_GH/releases/$id/draft"
        if on rival-publishes; then
            add_release 050 "$(tag_of $id)" false
            cp "$FAKE_GH/releases/$id/assets" "$FAKE_GH/releases/050/assets"
        fi
        on move-main && move_main
        on lose-response && exit 1
        exit 0 ;;
    "GET repos/"*"/releases/tags/"*)
        for folder in "$FAKE_GH"/releases/*(/); do
            id="${folder:t}"
            if [[ "$(tag_of $id)" == "${url##*/}" && "$(draft_of $id)" == false ]]; then
                show $id
                exit 0
            fi
        done
        exit 1 ;;
    "GET repos/"*"/releases/"*) show "${url##*/}" ;;
    *) exit 64 ;;
esac
"""

// Makes a push succeed on the server while reporting failure, a status check fail, or
// someone else commit the pins with an edit of their own while they are being checked.
let fakeGit = """
#!/bin/zsh
[[ -f "$FAKE_GH/fail-status" && "$*" == *" status --porcelain "* ]] && exit 128
if [[ -f "$FAKE_GH/commit-during-checks" && "$*" == "-C "*" diff --check" ]]; then
    print Meanwhile >> "$2/Scripts/select-xcode.zsh"
    /usr/bin/git -C "$2" commit --quiet --all -m Meanwhile
fi
/usr/bin/git "$@"
result=$?
[[ -f "$FAKE_GH/lose-push" && "$*" == *" push origin "*":refs/heads/main" ]] && exit 1
exit $result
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
    // The scripts read SWIFTRIP_* settings, which could name a real repository, so
    // none is inherited. Git may use only local repositories.
    var merged = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("SWIFTRIP_") }
    merged["GIT_ALLOW_PROTOCOL"] = "file"
    merged["GIT_CONFIG_GLOBAL"] = "/dev/null"
    merged["GIT_AUTHOR_NAME"] = "Test"
    merged["GIT_AUTHOR_EMAIL"] = "test@example.invalid"
    merged["GIT_COMMITTER_NAME"] = "Test"
    merged["GIT_COMMITTER_EMAIL"] = "test@example.invalid"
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
    let result = try run(["git"] + arguments, in: directory)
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
        try write(fakeGit, to: fake.appending(path: "git"), executable: true)

        try git("init", "--quiet", "--bare", "--initial-branch=main", origin.path, in: root)
        try git("init", "--quiet", "--initial-branch=main", in: work)
        try git("add", "--all", in: work)
        try git("commit", "--quiet", "-m", "Start", in: work)
        try git("remote", "add", "origin", origin.path, in: work)
        try git("push", "--quiet", "origin", "main", in: work)
    }

    /// What the scripts need to use the fake `gh` and its switches.
    var fakes: [String: String] {
        ["PATH": fake.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"),
         "FAKE_GH": fake.path,
         "FAKE_ORIGIN": origin.path]
    }

    func publish(handbrake: String = "99.0.0", libdvdcss: String = "9.9.9", in directory: URL? = nil) throws -> Result {
        try run(
            ["Scripts/automatic-upstream-update.zsh",
             "--handbrake-version", handbrake,
             "--libdvdcss-version", libdvdcss],
            in: directory ?? work,
            environment: fakes.merging(["SWIFTRIP_AUTOMATION_TOKEN": "fake", "SWIFTRIP_TOOLS_BRANCH": "main"]) { _, new in new }
        )
    }

    /// The two steps a person runs, with the stand-in for preparing.
    func prepareByHand(in directory: URL? = nil, contents: String = "package") throws -> Result {
        try run(
            ["Scripts/prepare-tool-update.zsh", "--output-dir", "PreparedToolUpdate"],
            in: directory ?? work,
            environment: fakes.merging(["FAKE_PACKAGE": contents, "SWIFTRIP_TOOLS_SOURCES": try sources().path]) { _, new in new }
        )
    }
    func publishByHand(in directory: URL? = nil) throws -> Result {
        try run(["Scripts/publish-swiftrip-tools.zsh"], in: directory ?? work, environment: fakes)
    }

    /// A sources file for versions this repository does not pin.
    func sources(handbrake: String = handbrakeCommit, libdvdcss: String = libdvdcssCommit, libdvdcssVersion: String = "9.9.9") throws -> URL {
        let file = root.appending(path: "sources-\(UUID().uuidString).json")
        try write(#"{"handbrake":{"version":"99.0.0","commit":"\#(handbrake)"},"libdvdcss":{"version":"\#(libdvdcssVersion)","commit":"\#(libdvdcss)"}}"#, to: file)
        return file
    }

    /// Runs again the way the next scheduled job would, from a new checkout.
    func publishFromFreshCheckout() throws -> Result { try publish(in: freshCheckout()) }
    func freshCheckout() throws -> URL {
        let checkout = root.appending(path: "fresh-\(UUID().uuidString)")
        try git("clone", "--quiet", origin.path, checkout.path, in: root)
        return checkout
    }

    func set(_ name: String) throws { try write("", to: fake.appending(path: name)) }
    func clear(_ name: String) throws { try FileManager.default.removeItem(at: fake.appending(path: name)) }
    func head() throws -> String { try git("rev-parse", "main", in: origin) }
    func tagCommit() throws -> String {
        try git("for-each-ref", "--format=%(objectname)", "refs/tags/\(releaseTag)", in: origin)
    }
    func file(_ path: String, at revision: String) throws -> String {
        try git("show", "\(revision):\(path)", in: origin)
    }
    func contents(_ name: String) -> String {
        (try? String(contentsOf: fake.appending(path: name), encoding: .utf8)) ?? ""
    }
    /// Makes the checkout's library list name another HandBrake commit.
    func listLibraries(of commit: String) throws {
        let list = work.appending(path: "LIBRARY_LICENSES.md")
        try String(contentsOf: list, encoding: .utf8).replacing(#/commit `[0-9a-f]{40}`/#, with: "commit `\(commit)`")
            .write(to: list, atomically: true, encoding: .utf8)
    }
    /// "true" while release `id` is a draft, "false" once published, empty if absent.
    func draft(_ id: Int = 101) -> String { contents("releases/\(id)/draft") }
    var uploads: Int { contents("log").split(separator: "\n").filter { $0.contains("https://uploads.test/") }.count }
    var publications: Int { contents("log").split(separator: "\n").filter { $0.contains("--method PATCH") }.count }
    var dispatched: Bool { !contents("dispatch.json").isEmpty }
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

/// A run that must fail without touching the branch or notifying SwiftRip.
func expectStopped(_ sandbox: Sandbox, _ result: Result, head: String) throws {
    expect(result.status != 0, "publishing fails", result)
    let current = try sandbox.head()
    expect(current == head, "the branch is untouched", result)
    expect(!sandbox.dispatched, "nothing is sent to SwiftRip", result)
}

try test("the update check never offers an older or unreadable version") { sandbox in
    let upstream = sandbox.root.appending(path: "libdvdcss")
    try FileManager.default.createDirectory(at: upstream, withIntermediateDirectories: true)
    try git("init", "--quiet", "--initial-branch=main", in: upstream)
    try git("commit", "--quiet", "--allow-empty", "-m", "Release", in: upstream)
    for tag in ["0.0.1", "99.0.0", "100.0.0-rc1", "preview/101.0.0"] { try git("tag", tag, in: upstream) }

    func check(handbrakeTag: String) throws -> (result: Result, outputs: String) {
        try write("#!/bin/zsh\nprint -r -- '{\"tag_name\":\"\(handbrakeTag)\"}'", to: sandbox.fake.appending(path: "curl"), executable: true)
        let outputs = sandbox.root.appending(path: "outputs-\(UUID().uuidString)")
        let result = try run(["Scripts/check-upstream-updates.zsh"], in: sandbox.work, environment: [
            "PATH": sandbox.fake.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"),
            "FAKE_GH": sandbox.fake.path,
            "GITHUB_OUTPUT": outputs.path,
            "GIT_CONFIG_COUNT": "1",
            "GIT_CONFIG_KEY_0": "url.file://\(upstream.path).insteadOf",
            "GIT_CONFIG_VALUE_0": "https://code.videolan.org/videolan/libdvdcss.git",
        ])
        return (result, (try? String(contentsOf: outputs, encoding: .utf8)) ?? "")
    }
    func output(_ name: String, in outputs: String) -> Substring? {
        outputs.split(separator: "\n").first { $0.hasPrefix("\(name)=") }?.dropFirst(name.count + 1)
    }

    let withdrawn = try check(handbrakeTag: "0.0.1")
    expect(withdrawn.result.status == 0 && output("update_available", in: withdrawn.outputs) == "true",
           "a newer libdvdcss is offered", withdrawn.result)
    expect(output("latest_libdvdcss_version", in: withdrawn.outputs) == "99.0.0", "only a release tag counts", withdrawn.result)
    let pinned = output("current_handbrake_version", in: withdrawn.outputs)
    expect(pinned != nil && output("latest_handbrake_version", in: withdrawn.outputs) == pinned,
           "HandBrake stays at its pin", withdrawn.result)
    let newer = try check(handbrakeTag: "v99.0.0")
    expect(output("latest_handbrake_version", in: newer.outputs) == "99.0.0", "a newer HandBrake is offered", newer.result)
    let unreadable = try check(handbrakeTag: "nightly")
    expect(unreadable.result.status != 0 && unreadable.outputs.isEmpty, "an unreadable version stops the check", unreadable.result)

    // An unreadable pin stops the check even when the other tool has an update.
    let file = sandbox.work.appending(path: "Manifest/sources.json")
    let original = try String(contentsOf: file, encoding: .utf8)
    for (name, handbrakeTag) in [("handbrake", "0.0.1"), ("libdvdcss", "99.0.0")] {
        let version = "\"\(name)\": {\n    \"version\": \""
        let broken = original.replacing(version, with: version + "nightly-")
        try broken.write(to: file, atomically: false, encoding: .utf8)
        let result = try check(handbrakeTag: handbrakeTag)
        expect(broken != original && result.result.status != 0 && result.outputs.isEmpty,
               "an unreadable \(name) pin stops the check", result.result)
        try original.write(to: file, atomically: false, encoding: .utf8)
    }

    for tag in ["0.0.1", "99.0.0"] { try git("tag", "--delete", tag, in: upstream) }
    let none = try check(handbrakeTag: "v99.0.0")
    expect(none.result.status != 0 && none.outputs.isEmpty, "no libdvdcss release stops the check", none.result)
}

try test("the release, branch, and notification share one recorded commit") { sandbox in
    let result = try sandbox.publish()
    expect(result.status == 0, "publishing succeeds", result)
    let tagged = try sandbox.tagCommit()
    let head = try sandbox.head()
    expect(tagged == head, "the tag names the pushed commit", result)
    expect(sandbox.draft() == "false", "the release is published", result)
    expect(sandbox.contents("dispatch.json").contains(tagged), "SwiftRip receives the tagged commit", result)
    expect(sandbox.contents("prepare-settings") == "\n", "preparing gets only the settings it uses", result)

    let manifest = try sandbox.file("Manifest/swiftrip-tools.json", at: tagged)
    let sha = sandbox.contents("releases/101/assets").split(separator: ":").last!.trimmingCharacters(in: .whitespacesAndNewlines)
    expect(manifest.contains(releaseTag) && manifest.contains(sha), "the manifest pins the uploaded package", result)
    let sources = try sandbox.file("Manifest/sources.json", at: tagged)
    expect(sources.contains("99.0.0") && sources.contains(handbrakeCommit), "the HandBrake source pin is current", result)
    expect(sources.contains("9.9.9") && sources.contains(libdvdcssCommit), "the libdvdcss source pin is current", result)
    expect(try sandbox.file("LIBRARY_LICENSES.md", at: tagged).contains(handbrakeCommit), "the library list is this build's", result)
    let changed = try git("diff", "--name-only", "\(tagged)~1", tagged, in: sandbox.origin)
    expect(changed == "LIBRARY_LICENSES.md\nManifest/sources.json\nManifest/swiftrip-tools.json", "nothing else is rewritten", result)
}

try test("a release that cannot be created changes nothing, and the next run succeeds") { sandbox in
    try sandbox.set("fail-create")
    let head = try sandbox.head()
    let result = try sandbox.publish()
    try expectStopped(sandbox, result, head: head)
    let tag = try sandbox.tagCommit()
    expect(sandbox.draft().isEmpty && tag.isEmpty, "no release or tag exists", result)
    try sandbox.clear("fail-create")
    let retry = try sandbox.publishFromFreshCheckout()
    expect(retry.status == 0 && sandbox.dispatched, "the retry publishes", retry)
}

try test("a draft left by a failed upload is kept and reported") { sandbox in
    try sandbox.set("fail-upload")
    let head = try sandbox.head()
    let result = try sandbox.publish()
    try expectStopped(sandbox, result, head: head)
    let retry = try sandbox.publishFromFreshCheckout()
    try expectStopped(sandbox, retry, head: head)
    let tag = try sandbox.tagCommit()
    expect(sandbox.uploads == 1 && sandbox.draft() == "true" && tag.isEmpty, "the draft is left alone", retry)
    expect(retry.output.contains("delete the draft release") && retry.output.contains("Release ID 101"),
           "recovery names the draft", retry)
}

for fault in ["wrong-digest", "no-asset"] {
    try test("a draft with \(fault) is never published") { sandbox in
        try sandbox.set(fault)
        let head = try sandbox.head()
        let result = try sandbox.publish()
        try expectStopped(sandbox, result, head: head)
        let tag = try sandbox.tagCommit()
        expect(tag.isEmpty && sandbox.publications == 0, "nothing is tagged or published", result)
    }
}

try test("a second draft with the same tag name stops publication") { sandbox in
    try sandbox.set("second-draft")
    let head = try sandbox.head()
    let result = try sandbox.publish()
    try expectStopped(sandbox, result, head: head)
    expect(sandbox.publications == 0 && sandbox.draft(202) == "true", "neither draft is published", result)
    expect(result.output.contains("Release ID 101") && result.output.contains("Release ID 202"),
           "both are identified", result)
}

try test("another published release for the tag is not mistaken for this one") { sandbox in
    try sandbox.set("rival-publishes")
    let head = try sandbox.head()
    let result = try sandbox.publish()
    try expectStopped(sandbox, result, head: head)
    expect(result.output.contains("This run created release ID 101"), "this run's release is identified", result)
}

try test("preparing never replaces a folder it did not make") { sandbox in
    // The real script, with the build replaced and the sandbox as every source.
    try FileManager.default.removeItem(at: sandbox.work.appending(path: "Scripts/prepare-tool-update.zsh"))
    try FileManager.default.copyItem(
        at: repositoryRoot.appending(path: "Scripts/prepare-tool-update.zsh"),
        to: sandbox.work.appending(path: "Scripts/prepare-tool-update.zsh"))
    try write("#!/bin/zsh\necho stand-in build\nexit 1", to: sandbox.work.appending(path: "Scripts/build-swiftrip-tools.zsh"), executable: true)
    for tag in ["swiftrip-handbrake-99.0.0", "swiftrip-libdvdcss-9.9.9"] {
        try git("tag", tag, "main", in: sandbox.origin)
    }
    func prepare(into folder: String, environment: [String: String] = [:]) throws -> Result {
        try run(
            ["Scripts/prepare-tool-update.zsh", "--handbrake-version", "99.0.0", "--libdvdcss-version", "9.9.9",
             "--output-dir", folder],
            in: sandbox.work,
            environment: [
                "SWIFTRIP_HANDBRAKE_REPOSITORY_URL": sandbox.origin.path,
                "SWIFTRIP_LIBDVDCSS_REPOSITORY_URL": sandbox.origin.path,
            ].merging(environment) { _, new in new }
        )
    }

    let document = sandbox.root.appending(path: "Documents/letter.txt")
    try write("letter", to: document)
    let refused = try prepare(into: document.deletingLastPathComponent().path)
    expect(FileManager.default.fileExists(atPath: document.path), "the folder is untouched", refused)
    expect(refused.status != 0 && refused.output.contains("already exists"), "preparing stops", refused)

    // A folder that appears while the tags are looked up is somebody else's too.
    let late = sandbox.root.appending(path: "Late/letter.txt")
    let tools = sandbox.root.appending(path: "tools")
    try write("""
        #!/bin/zsh
        mkdir -p "${LATE_FILE:h}" && print -r -- letter > "$LATE_FILE"
        exec /usr/bin/git "$@"
        """, to: tools.appending(path: "git"), executable: true)
    let interrupted = try prepare(into: late.deletingLastPathComponent().path, environment: [
        "PATH": tools.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"),
        "LATE_FILE": late.path,
    ])
    expect((try? String(contentsOf: late, encoding: .utf8)) == "letter\n", "the late folder is untouched", interrupted)
    expect(interrupted.status != 0 && interrupted.output.contains("could not be made"), "preparing stops at the late folder", interrupted)
    expect(!interrupted.output.contains("stand-in build"), "nothing is built", interrupted)

    let fresh = try prepare(into: sandbox.root.appending(path: "New/Output").path)
    expect(fresh.output.contains("stand-in build"), "preparing makes a new folder and its parent", fresh)

    // Its own folder is replaced, as each run always has.
    let earlier = sandbox.work.appending(path: "PreparedToolUpdate/earlier.txt")
    try write("earlier", to: earlier)
    let replaced = try prepare(into: "PreparedToolUpdate")
    expect(replaced.output.contains("stand-in build"), "preparing reaches the build", replaced)
    expect(!FileManager.default.fileExists(atPath: earlier.path), "the earlier output is gone", replaced)
}

try test("a failed lookup is not treated as absence") { sandbox in
    try sandbox.set("fail-lookup")
    let head = try sandbox.head()
    let result = try sandbox.publish()
    try expectStopped(sandbox, result, head: head)
    expect(sandbox.uploads == 0, "nothing is uploaded", result)
}

try test("repository validation reads committed files") { sandbox in
    let clean = try run(["Scripts/validate-repo.zsh"], in: sandbox.work)
    expect(clean.status == 0, "the repository is valid", clean)
    let notes = sandbox.work.appending(path: "Notes/ArtifactLayout.md")
    try write(try String(contentsOf: notes, encoding: .utf8) + "A line that ends with a space ", to: notes)
    try git("commit", "--quiet", "--all", "-m", "Add a line", in: sandbox.work)
    let result = try run(["Scripts/validate-repo.zsh"], in: sandbox.work)
    expect(result.status != 0 && result.output.contains("trailing whitespace"), "a committed trailing space is found", result)
}

try test("repository validation finds committed files that Git ignores") { sandbox in
    for path in ["PreparedToolUpdate/Packages/candidate.tar.gz", "Notes/.DS_Store"] {
        try write("generated", to: sandbox.work.appending(path: path))
        try git("add", "--force", path, in: sandbox.work)
        try git("commit", "--quiet", "-m", "Add a generated file", in: sandbox.work)
        let result = try run(["Scripts/validate-repo.zsh"], in: sandbox.work)
        expect(result.status != 0 && result.output.contains(path), "\(path) is found", result)
        try git("reset", "--quiet", "--hard", "HEAD~1", in: sandbox.work)
    }
}

try test("repository validation compares the package with the source pins") { sandbox in
    let manifest = sandbox.work.appending(path: "Manifest/swiftrip-tools.json")
    let original = try String(contentsOf: manifest, encoding: .utf8).trimmingCharacters(in: .newlines)
    try sandbox.listLibraries(of: handbrakeCommit)
    for (version, valid) in [("handbrake-99.0.0-libdvdcss-9.9.9", true), (releaseTag, true),
                             ("handbrake-99.0.0-libdvdcss-9.9.90", false), ("handbrake-98.0.0-libdvdcss-9.9.9", false)] {
        try write(original.replacing(/"version": "[^"]*"/, with: "\"version\": \"\(version)\""), to: manifest)
        try? FileManager.default.removeItem(at: sandbox.work.appending(path: "Manifest/sources.json"))
        try FileManager.default.copyItem(at: sandbox.sources(), to: sandbox.work.appending(path: "Manifest/sources.json"))
        let result = try run(["Scripts/validate-repo.zsh"], in: sandbox.work)
        expect((result.status == 0) == valid, "\(version) is \(valid ? "accepted" : "refused")", result)
    }
}

try test("repository validation finds a library list for another HandBrake") { sandbox in
    try sandbox.listLibraries(of: handbrakeCommit)
    let result = try run(["Scripts/validate-repo.zsh"], in: sandbox.work)
    expect(result.status != 0 && result.output.contains("LIBRARY_LICENSES.md"), "the wrong list is found", result)
}

try test("a publish whose response is lost is verified and completed") { sandbox in
    try sandbox.set("lose-response")
    let result = try sandbox.publish()
    expect(result.status == 0 && sandbox.dispatched, "the verified release is completed", result)
    let tagged = try sandbox.tagCommit()
    let head = try sandbox.head()
    expect(tagged == head, "the branch takes the tagged commit", result)
}

try test("a build uses only the pinned source, and leaves any other copy alone") { sandbox in
    // Stands in for both source repositories, with a build that prints what it was given.
    let fork = sandbox.root.appending(path: "fork")
    let standIn = fork.appending(path: "configure")
    try write("""
        #!/bin/zsh
        if [[ $1 == setup ]]; then cd "$3"; fi
        print -r -- "stand-in build of $(cat meson.build contrib/libdvdread/* download/*(N))"
        exit 1
        """, to: standIn, executable: true)
    try write("the pinned files", to: fork.appending(path: "meson.build"))
    try write("@executable_path/../Frameworks/libdvdcss.2.dylib",
              to: fork.appending(path: "contrib/libdvdread/A03-macOS-hardened-runtime-dlopen.patch"))
    try write("download/", to: fork.appending(path: ".gitignore"))
    try git("init", "--quiet", "--initial-branch=main", in: fork)
    try git("add", "--all", in: fork)
    try git("commit", "--quiet", "-m", "Source", in: fork)
    for tag in ["swiftrip-handbrake-99.0.0", "swiftrip-libdvdcss-99.0.0"] { try git("tag", tag, in: fork) }
    let commit = try git("rev-parse", "HEAD", in: fork)

    let sources = try sandbox.sources(handbrake: commit, libdvdcss: commit, libdvdcssVersion: "99.0.0")
    for (script, name) in [("build-handbrakecli.zsh", "HandBrake"), ("build-libdvdcss.zsh", "libdvdcss")] {
        func build(pinned file: URL = sources) throws -> Result {
            try run(["Scripts/\(script)"], in: sandbox.work, environment: [
                "SWIFTRIP_TOOLS_SOURCES": file.path,
                "SWIFTRIP_\(name.uppercased())_REPOSITORY_URL": fork.path,
                "MESON_CMD": standIn.path,
                "NINJA_CMD": "true",
            ])
        }
        // Builds used to keep their copies here, so one may hold someone's work.
        let earlier = sandbox.work.appending(path: "Source/\(name)-99.0.0-swiftrip/meson.build")
        try write("changed by hand", to: earlier)
        let source = sandbox.work.appending(path: "Build/\(name.lowercased())/source")
        for copy in ["first", "second"] {
            let result = try build()
            expect(result.output.contains("stand-in build of the pinned files"), "the \(copy) \(name) build gets the pinned files", result)
            expect(!result.output.contains("changed by hand"), "the \(copy) \(name) build gets nothing else", result)
            expect(!FileManager.default.fileExists(atPath: source.path), "the \(copy) \(name) build removes its own copy", result)
        }
        let moved = try build(pinned: sandbox.sources(libdvdcssVersion: "99.0.0"))
        expect(moved.status != 0 && moved.output.contains("revision mismatch") && !moved.output.contains("stand-in build"),
               "\(name) is not built from another commit", moved)

        // A copy where the build puts its own. Git reports none of these edits.
        for copy in ["checkout", "linked worktree", "plain folder"] {
            switch copy {
            case "checkout": try git("clone", "--quiet", fork.path, source.path, in: sandbox.root)
            case "linked worktree": try git("worktree", "add", "--quiet", "--detach", source.path, in: fork)
            default: break
            }
            if copy != "plain folder" { try git("update-index", "--assume-unchanged", "meson.build", in: source) }
            let edited = ["meson.build", "download/archive.tar.gz"].map { source.appending(path: $0) }
            for file in edited { try write("changed by hand", to: file) }
            let result = try build()
            expect(result.status != 0 && result.output.contains("is already there") && !result.output.contains("stand-in build"),
                   "\(name) is not built over an edited \(copy)", result)
            for file in edited {
                expect(try String(contentsOf: file, encoding: .utf8) == "changed by hand\n", "an edited \(copy) is kept", result)
            }
            try FileManager.default.moveItem(at: source, to: sandbox.root.appending(path: "\(name) \(copy)"))
        }
        expect(try String(contentsOf: earlier, encoding: .utf8) == "changed by hand\n", "an earlier copy is kept", moved)
    }
}

try test("a failed publish keeps the pins off the branch") { sandbox in
    try sandbox.set("fail-publish")
    let head = try sandbox.head()
    let result = try sandbox.publish()
    try expectStopped(sandbox, result, head: head)
    let tagged = try sandbox.tagCommit()
    let retry = try sandbox.publishFromFreshCheckout()
    try expectStopped(sandbox, retry, head: head)
    let after = try sandbox.tagCommit()
    expect(!tagged.isEmpty && after == tagged && sandbox.draft() == "true", "the draft and tag are left alone", retry)
    expect(retry.output.contains("publish that draft"), "recovery is explained", retry)
}

try test("a tag that appears after the last check blocks publication") { sandbox in
    try sandbox.set("late-tag")
    let head = try sandbox.head()
    let result = try sandbox.publish()
    try expectStopped(sandbox, result, head: head)
    let tag = try sandbox.tagCommit()
    expect(tag == head && sandbox.draft() == "true", "the tag is unmoved and nothing is published", result)
}

try test("only the branch's latest commit is ever published") { sandbox in
    func expectRefused(_ why: String) throws {
        let head = try sandbox.head()
        let result = try sandbox.publish()
        try expectStopped(sandbox, result, head: head)
        expect(result.output.contains("Nothing was published"), "a checkout \(why) is refused", result)
        expect(sandbox.contents("log").isEmpty, "a checkout \(why) is refused before anything else", result)
    }
    let readme = sandbox.work.appending(path: "README.md")
    try write("Not committed", to: readme)
    try expectRefused("with an edited file")
    try git("commit", "--quiet", "--all", "-m", "Not reviewed", in: sandbox.work)
    try expectRefused("with a commit of its own")
    try git("reset", "--quiet", "--hard", "HEAD~1", in: sandbox.work)
    let added = sandbox.work.appending(path: "Notes/Added.md")
    try write("Not committed", to: added)
    try expectRefused("with a new file")
    try FileManager.default.removeItem(at: added)
    // Git's own status leaves these out.
    let script = "Scripts/build-libdvdcss.zsh"
    for mark in ["assume-unchanged", "skip-worktree"] {
        try git("update-index", "--\(mark)", script, in: sandbox.work)
        try write("Not committed", to: sandbox.work.appending(path: script))
        try expectRefused("with an edited file marked \(mark)")
        try git("update-index", "--no-\(mark)", script, in: sandbox.work)
        try git("checkout", "--quiet", "--", script, in: sandbox.work)
    }
    try sandbox.set("fail-status")
    try expectRefused("whose state cannot be read")
    try sandbox.clear("fail-status")
    try git("update-ref", "refs/heads/main",
            try git("commit-tree", "main^{tree}", "-p", "main", "-m", "Meanwhile", in: sandbox.origin),
            in: sandbox.origin)
    try expectRefused("behind the branch")
}

try test("a branch that moved during the build stops before publishing") { sandbox in
    try sandbox.set("move-main-during-build")
    let result = try sandbox.publish()
    expect(result.status != 0 && result.output.contains("Nothing was published"), "publishing stops", result)
    let latest = try git("log", "-1", "--format=%s", "main", in: sandbox.origin)
    expect(latest == "Meanwhile", "the branch keeps the other commit", result)
    expect(sandbox.uploads == 0 && !sandbox.dispatched, "nothing is uploaded or sent", result)
}

for change in ["commit-during-build", "stage-during-build", "hide-during-build", "commit-during-checks"] {
    try test("a change to the checkout stops publishing: \(change)") { sandbox in
        try sandbox.set(change)
        let head = try sandbox.head()
        let result = try sandbox.publish()
        try expectStopped(sandbox, result, head: head)
        let tag = try sandbox.tagCommit()
        expect(result.output.contains("Nothing was published") && tag.isEmpty, "nothing is tagged", result)
        expect(!sandbox.contents("log").contains("POST"), "no release is made", result)
    }
}

try test("a longer ref that ends like the branch or tag is not mistaken for it") { sandbox in
    let other = try git("commit-tree", "main^{tree}", "-m", "Other", in: sandbox.origin)
    for ref in ["refs/heads/main", "refs/tags/\(releaseTag)"] {
        // Git lists these first.
        try git("update-ref", "refs/another/\(ref)", other, in: sandbox.origin)
    }
    let result = try sandbox.publish()
    expect(result.status == 0 && sandbox.dispatched, "publishing succeeds", result)
    let tagged = try sandbox.tagCommit()
    let head = try sandbox.head()
    expect(tagged == head, "the branch takes the tagged commit", result)
}

try test("a branch that changes during publication is left for a person") { sandbox in
    try sandbox.set("move-main")
    let result = try sandbox.publish()
    expect(result.status != 0 && !sandbox.dispatched, "nothing is sent to SwiftRip", result)
    let head = try sandbox.head()
    let tagged = try sandbox.tagCommit()
    let subject = try git("log", "-1", "--format=%s", "main", in: sandbox.origin)
    expect(subject == "Raise the minimum macOS" && head != tagged, "the branch is untouched", result)
    expect(sandbox.draft() == "false" && !tagged.isEmpty, "the verified release and tag remain", result)
}

try test("a branch push whose response is lost is recognized") { sandbox in
    try sandbox.set("lose-push")
    let result = try sandbox.publish()
    expect(result.status == 0 && sandbox.dispatched, "publishing completes", result)
    let tagged = try sandbox.tagCommit()
    let head = try sandbox.head()
    expect(tagged == head, "the branch holds the tagged commit", result)
}

try test("restoring the tools never loses or replaces them with the wrong ones") { sandbox in
    // A build that would succeed, and leaves a mark.
    let built = sandbox.root.appending(path: "built")
    try write("#!/bin/zsh\ntouch '\(built.path)'", to: sandbox.work.appending(path: "Scripts/build-swiftrip-tools.zsh"), executable: true)
    let verifier = sandbox.work.appending(path: "Scripts/verify-swiftrip-tools.zsh")
    try write("#!/bin/zsh", to: verifier, executable: true)
    // Artifacts of an older package, which verify.
    let artifacts = sandbox.work.appending(path: "Artifacts")
    let tool = artifacts.appending(path: "macos-arm64/HandBrakeCLI")
    try write("old", to: tool)

    let pinned = sandbox.root.appending(path: "pinned.tar.gz")
    try write("new", to: sandbox.root.appending(path: "macos-arm64/HandBrakeCLI"))
    let tar = try run(["tar", "-czf", pinned.path, "macos-arm64"], in: sandbox.root)
    expect(tar.status == 0, "the package is made", tar)
    let sha = try run(["shasum", "-a", "256", pinned.path], in: sandbox.root).output.prefix(64)
    try write(#"{"version":"new","artifactName":"fake.tar.gz","url":"https://example.invalid/fake.tar.gz","sha256":"\#(sha)"}"#,
              to: sandbox.work.appending(path: "Manifest/swiftrip-tools.json"))
    let package = sandbox.work.appending(path: "Packages/fake.tar.gz")

    /// Runs bootstrap with a download that ends as `download` says, and checks which
    /// tools are left and whether it built any.
    func bootstrap(_ message: String, download: String = "exit 1", succeeds: Bool, leaves contents: String, builds: Bool = false) throws {
        try write("#!/bin/zsh\nwhile [[ $1 != -o ]]; do shift; done\n\(download)", to: sandbox.fake.appending(path: "curl"), executable: true)
        try? FileManager.default.removeItem(at: built)
        let result = try run(["Scripts/bootstrap-tools.zsh"], in: sandbox.work, environment: [
            "PATH": sandbox.fake.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"),
            "FAKE_GH": sandbox.fake.path,
        ])
        expect((result.status == 0) == succeeds, message, result)
        expect(FileManager.default.fileExists(atPath: built.path) == builds, "\(message): \(builds ? "it builds" : "nothing is built")", result)
        expect(try String(contentsOf: tool, encoding: .utf8) == contents + "\n", "\(message): the \(contents) tools are there", result)
        expect(try FileManager.default.contentsOfDirectory(atPath: artifacts.path) == ["macos-arm64"], "\(message): nothing else is left", result)
    }
    try bootstrap("a dropped download is unavailable", download: "head -c 20 '\(pinned.path)' > \"$2\"\nexit 18",
                  succeeds: true, leaves: "old", builds: true)
    try bootstrap("a wrong download stops", download: "print wrong > \"$2\"", succeeds: false, leaves: "old")
    try write("#!/bin/zsh\nexit 1", to: verifier, executable: true)
    try bootstrap("a package that fails verification stops", download: "cp '\(pinned.path)' \"$2\"", succeeds: false, leaves: "old")
    try write("#!/bin/zsh", to: verifier, executable: true)
    try bootstrap("the pinned package is restored", succeeds: true, leaves: "new")
    try write("suspect", to: package)
    try bootstrap("a wrong local package stops", succeeds: false, leaves: "new")
    expect(try String(contentsOf: package, encoding: .utf8) == "suspect\n", "the wrong local package is kept", Result(status: 0, output: ""))
}

try test("an existing release tag is never reused") { sandbox in
    try git("tag", releaseTag, "main", in: sandbox.origin)
    let head = try sandbox.head()
    let result = try sandbox.publish()
    try expectStopped(sandbox, result, head: head)
    expect(sandbox.uploads == 0, "nothing is uploaded", result)
}

try test("publishing by hand follows the same steps") { sandbox in
    let prepared = try sandbox.prepareByHand()
    expect(prepared.status == 0, "preparing succeeds", prepared)
    let result = try sandbox.publishByHand()
    expect(result.status == 0, "publishing succeeds", result)
    let tagged = try sandbox.tagCommit()
    let head = try sandbox.head()
    expect(tagged == head, "the tag names the pushed commit", result)
    expect(sandbox.draft() == "false", "the release is published", result)
    let manifest = try sandbox.file("Manifest/swiftrip-tools.json", at: tagged)
    let sha = sandbox.contents("releases/101/assets").split(separator: ":").last!.trimmingCharacters(in: .whitespacesAndNewlines)
    expect(manifest.contains(releaseTag) && manifest.contains(sha), "the manifest pins the uploaded package", result)
    let sources = try sandbox.file("Manifest/sources.json", at: tagged)
    expect(sources.contains(handbrakeCommit), "the source pin is current", result)
    expect(!sandbox.dispatched, "only the automatic update notifies SwiftRip", result)

    // The same versions built again, from a new checkout.
    let published = sandbox.contents("releases/101/assets")
    let fresh = try sandbox.freshCheckout()
    let rebuilt = try sandbox.prepareByHand(in: fresh, contents: "rebuilt package")
    expect(rebuilt.status == 0, "preparing again succeeds", rebuilt)
    let refused = try sandbox.publishByHand(in: fresh)
    expect(refused.status != 0 && refused.output.contains("not confirmed absent"), "the rebuild is refused", refused)
    expect(sandbox.contents("releases/101/assets") == published, "the published file is unchanged", refused)
    let after = try sandbox.head()
    expect(after == head, "the branch is untouched", refused)
}

try test("a prepared folder that disagrees with itself is not published") { sandbox in
    let folder = sandbox.work.appending(path: "PreparedToolUpdate")
    func expectRefused(_ why: String, _ change: () throws -> Void) throws {
        let prepared = try sandbox.prepareByHand()
        expect(prepared.status == 0, "preparing succeeds", prepared)
        try change()
        let head = try sandbox.head()
        let result = try sandbox.publishByHand()
        try expectStopped(sandbox, result, head: head)
        expect(sandbox.contents("log").isEmpty, "\(why) is refused before GitHub is asked anything", result)
    }
    try expectRefused("another package") {
        try write("another package", to: folder.appending(path: "Packages/\(packageName)"))
    }
    try expectRefused("a manifest for another release") {
        try FileManager.default.removeItem(at: folder.appending(path: "Manifest/swiftrip-tools.json"))
        try FileManager.default.copyItem(at: sandbox.work.appending(path: "Manifest/swiftrip-tools.json"),
                                         to: folder.appending(path: "Manifest/swiftrip-tools.json"))
    }
    try expectRefused("a folder prepared from an earlier commit") {
        try git("commit", "--quiet", "--allow-empty", "-m", "Later", in: sandbox.work)
        try git("push", "--quiet", "origin", "main", in: sandbox.work)
    }
    try expectRefused("a folder without its sources") {
        try FileManager.default.removeItem(at: folder.appending(path: "Manifest/sources.json"))
    }
    try expectRefused("a folder without its library list") {
        try FileManager.default.removeItem(at: folder.appending(path: "LIBRARY_LICENSES.md"))
    }
}

for problem in ["mismatched", "missing", "unreachable"] { for tool in ["HandBrake", "libdvdcss"] {
    try test("preparing stops at a \(problem) \(tool) source tag") { sandbox in
        // The real script, with the build replaced and the sandbox as every source.
        try FileManager.default.removeItem(at: sandbox.work.appending(path: "Scripts/prepare-tool-update.zsh"))
        try FileManager.default.copyItem(
            at: repositoryRoot.appending(path: "Scripts/prepare-tool-update.zsh"),
            to: sandbox.work.appending(path: "Scripts/prepare-tool-update.zsh"))
        try write("#!/bin/zsh\ntouch \"${0:A:h}/built\"\nexit 1", to: sandbox.work.appending(path: "Scripts/build-swiftrip-tools.zsh"), executable: true)
        // A failed lookup is tried again after a wait, which this skips.
        try write("#!/bin/zsh", to: sandbox.fake.appending(path: "sleep"), executable: true)
        for (name, tag) in [("HandBrake", "swiftrip-handbrake-99.0.0"), ("libdvdcss", "swiftrip-libdvdcss-9.9.9")]
        where problem != "missing" || name != tool {
            try git("tag", tag, "main", in: sandbox.origin)
        }
        let head = try sandbox.head()
        func value(_ name: String, _ usual: String, _ wrong: String, when: String) -> String { name == tool && problem == when ? wrong : usual }
        let nowhere = sandbox.root.appending(path: "nowhere").path
        let result = try run(["Scripts/prepare-tool-update.zsh"], in: sandbox.work, environment: sandbox.fakes.merging([
            "SWIFTRIP_HANDBRAKE_REPOSITORY_URL": value("HandBrake", sandbox.origin.path, nowhere, when: "unreachable"),
            "SWIFTRIP_LIBDVDCSS_REPOSITORY_URL": value("libdvdcss", sandbox.origin.path, nowhere, when: "unreachable"),
            "SWIFTRIP_TOOLS_SOURCES": try sandbox.sources(handbrake: value("HandBrake", head, handbrakeCommit, when: "mismatched"),
                                                          libdvdcss: value("libdvdcss", head, libdvdcssCommit, when: "mismatched")).path,
        ]) { _, new in new })
        let reports = ["mismatched": "does not match the pinned commit", "missing": "\(tool) source tag does not exist",
                       "unreachable": "Could not look up the \(tool) source tag"]
        for (cause, report) in reports {
            expect(result.output.contains(report) == (cause == problem), "a \(problem) tag is reported as \(problem) only", result)
        }
        expect(result.status != 0, "preparing fails", result)
        expect(!FileManager.default.fileExists(atPath: sandbox.work.appending(path: "Scripts/built").path), "nothing is built", result)
    }
} }

try test("source tags reach repositories that lack the newer history") { sandbox in
    let patch = "contrib/libdvdread/A03-macOS-hardened-runtime-dlopen.patch"
    let define = "+  #define CSS_USR_LOCAL_LIB "
    var upstreamCommits: [String: String] = [:]
    // Each SwiftRip repository holds only the first of its upstream's three commits.
    for name in ["HandBrake", "libdvdcss"] {
        let upstream = sandbox.root.appending(path: name)
        let ours = sandbox.root.appending(path: "SwiftRip-\(name).git")
        try write(define + #""/usr/local/lib/libdvdcss.2.dylib""#, to: upstream.appending(path: patch))
        try git("init", "--quiet", "--initial-branch=main", in: upstream)
        try git("add", "--all", in: upstream)
        try git("commit", "--quiet", "-m", "One", in: upstream)
        try git("clone", "--quiet", "--bare", upstream.path, ours.path, in: sandbox.root)
        for message in ["Two", "Three"] {
            try git("commit", "--quiet", "--allow-empty", "-m", message, in: upstream)
        }
        try git("tag", "99.0.0", in: upstream)
        upstreamCommits[name] = try git("rev-parse", "HEAD", in: upstream)
        // A branch with the release's name, at another commit.
        try git("checkout", "--quiet", "-b", "99.0.0", "HEAD~1", in: upstream)
        try git("commit", "--quiet", "--allow-empty", "-m", "Not the release", in: upstream)
    }

    // The real script, with every repository it names replaced by these.
    let result = try run(
        [repositoryRoot.appending(path: "Scripts/sync-upstream-sources.zsh").path,
         "--handbrake-version", "99.0.0", "--libdvdcss-version", "99.0.0",
         "--output-file", sandbox.root.appending(path: "made.json").path],
        in: sandbox.root,
        environment: [
            "SWIFTRIP_AUTOMATION_TOKEN": "fake",
            "SWIFTRIP_HANDBRAKE_UPSTREAM_REPOSITORY_URL": sandbox.root.appending(path: "HandBrake").path,
            "SWIFTRIP_HANDBRAKE_REPOSITORY_URL": sandbox.root.appending(path: "SwiftRip-HandBrake.git").path,
            "SWIFTRIP_LIBDVDCSS_REPOSITORY_URL": sandbox.root.appending(path: "SwiftRip-libdvdcss.git").path,
            "GIT_CONFIG_COUNT": "1",
            "GIT_CONFIG_KEY_0": "url.file://\(sandbox.root.appending(path: "libdvdcss").path).insteadOf",
            "GIT_CONFIG_VALUE_0": "https://code.videolan.org/videolan/libdvdcss.git",
        ])
    expect(result.status == 0, "both source tags are created", result)
    let handbrake = sandbox.root.appending(path: "SwiftRip-HandBrake.git")
    let parent = try git("rev-parse", "swiftrip-handbrake-99.0.0^", in: handbrake)
    let patched = try git("show", "swiftrip-handbrake-99.0.0:\(patch)", in: handbrake)
    expect(parent == upstreamCommits["HandBrake"], "the HandBrake patch sits on the upstream release", result)
    expect(patched == define + #""@executable_path/../Frameworks/libdvdcss.2.dylib""#, "the patch is applied", result)
    let libdvdcss = try git("rev-parse", "swiftrip-libdvdcss-99.0.0", in: sandbox.root.appending(path: "SwiftRip-libdvdcss.git"))
    expect(libdvdcss == upstreamCommits["libdvdcss"], "libdvdcss is the unchanged upstream release", result)
    let made = try String(contentsOf: sandbox.root.appending(path: "made.json"), encoding: .utf8)
    let patchedCommit = try git("rev-parse", "swiftrip-handbrake-99.0.0", in: handbrake)
    expect(made.contains(patchedCommit) && made.contains(libdvdcss), "both commits are written down", result)
}

print("Publisher tests passed.")
