// Tests how automatic-upstream-update.zsh commits, releases, and pushes, and that
// it, prepare-tool-update.zsh and publish-swiftrip-tools.zsh stop when they must.
// The real scripts run in a throwaway copy of the repository, with a local bare
// repository as origin and a fake `gh`. Nothing is published.
//
// Run: swift -swift-version 6 Scripts/test-automatic-update.swift

import Foundation

let releaseTag = "handbrake-99.0.0-libdvdcss-9.9.9-macos-27.0"
let handbrakeCommit = String(repeating: "1", count: 40)
let libdvdcssCommit = String(repeating: "2", count: 40)
let repositoryRoot = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

// These stand in for zsh scripts and `gh`, which the scripts under test run.
let fakeSync = """
#!/bin/zsh
while (( $# )); do
    case $1 in
        --handbrake-version) handbrake=$2 ;;
        --libdvdcss-version) libdvdcss=$2 ;;
        --output-file) output=$2 ;;
    esac
    shift
done
cat > "$output" <<METADATA
handbrake_tag=swiftrip-handbrake-$handbrake
handbrake_commit=\(handbrakeCommit)
libdvdcss_tag=swiftrip-libdvdcss-$libdvdcss
libdvdcss_commit=\(libdvdcssCommit)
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
print -r -- "package" > "$output/Packages/fake.tar.gz"
sha="$(sha256_file "$output/Packages/fake.tar.gz")"
url="https://github.com/fahlman/SwiftRip-Tools/releases/download/$version/fake.tar.gz"
print -r -- "{\\"version\\":\\"$version\\",\\"artifactName\\":\\"fake.tar.gz\\",\\"url\\":\\"$url\\",\\"sha256\\":\\"$sha\\"}" > "$output/Manifest/swiftrip-tools.json"
print -r -- "notes" > "$output/ReleaseNotes/$version.md"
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

# The manual script's commands. As in gh, only --clobber replaces a file.
if [[ "$1" == release ]]; then
    folder="$FAKE_GH/releases/303"
    case $2 in
        view) [[ -d "$folder" && "$(tag_of 303)" == "$3" ]]; exit ;;
        create) add_release 303 "$3" false ;;
        upload)
            if [[ "$*" != *--clobber* ]] && grep -q "^${4:t} " "$folder/assets"; then
                print -r -- "asset under the same name already exists: [${4:t}]" >&2
                exit 1
            fi ;;
        *) exit 64 ;;
    esac
    print -r -- "${4:t} sha256:$(shasum -a 256 "$4" | awk '{print $1}')" > "$folder/assets"
    if on lost-response; then exit 1; fi
    exit 0
fi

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

// Makes a push succeed on the server while reporting failure.
let fakeGit = """
#!/bin/zsh
/usr/bin/git "$@"
result=$?
[[ -f "$FAKE_GH/lose-push" && "$*" == *"push origin HEAD:main" ]] && exit 1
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
    var merged = ProcessInfo.processInfo.environment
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

func earlierReleases(_ sourceOffer: String) -> Substring {
    guard let start = sourceOffer.range(of: "\n## Earlier Releases\n") else {
        fatalError("SOURCE_OFFER.md has no Earlier Releases section")
    }
    return sourceOffer[start.lowerBound...]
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

    func publish(handbrake: String = "99.0.0", libdvdcss: String = "9.9.9", in directory: URL? = nil) throws -> Result {
        try run(
            ["Scripts/automatic-upstream-update.zsh",
             "--handbrake-version", handbrake,
             "--libdvdcss-version", libdvdcss],
            in: directory ?? work,
            environment: [
                "PATH": fake.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"),
                "FAKE_GH": fake.path,
                "FAKE_ORIGIN": origin.path,
                "SWIFTRIP_AUTOMATION_TOKEN": "fake",
                "SWIFTRIP_TOOLS_BRANCH": "main",
            ]
        )
    }

    /// Runs again the way the next scheduled job would, from a new checkout.
    func publishFromFreshCheckout() throws -> Result {
        let checkout = root.appending(path: "fresh-\(UUID().uuidString)")
        try git("clone", "--quiet", origin.path, checkout.path, in: root)
        return try publish(in: checkout)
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

try test("the release, branch, and notification share one recorded commit") { sandbox in
    let original = try sandbox.file("SOURCE_OFFER.md", at: "main")
    let result = try sandbox.publish()
    expect(result.status == 0, "publishing succeeds", result)
    let tagged = try sandbox.tagCommit()
    let head = try sandbox.head()
    expect(tagged == head, "the tag names the pushed commit", result)
    expect(sandbox.draft() == "false", "the release is published", result)
    expect(sandbox.contents("dispatch.json").contains(tagged), "SwiftRip receives the tagged commit", result)

    let manifest = try sandbox.file("Manifest/swiftrip-tools.json", at: tagged)
    let sha = sandbox.contents("releases/101/assets").split(separator: ":").last!.trimmingCharacters(in: .whitespacesAndNewlines)
    expect(manifest.contains(releaseTag) && manifest.contains(sha), "the manifest pins the uploaded package", result)
    let handbrake = try sandbox.file("Scripts/build-handbrakecli.zsh", at: tagged)
    let libdvdcss = try sandbox.file("Scripts/build-libdvdcss.zsh", at: tagged)
    expect(handbrake.contains(handbrakeCommit), "the HandBrake source pin is current", result)
    expect(libdvdcss.contains(libdvdcssCommit), "the libdvdcss source pin is current", result)
    let offer = try sandbox.file("SOURCE_OFFER.md", at: tagged)
    expect(offer.contains(libdvdcssCommit), "the source offer's current commit is updated", result)
    expect(earlierReleases(offer) == earlierReleases(original), "earlier releases are not rewritten", result)
}

try test("a new version that begins with the old one is written once") { sandbox in
    func pinned(_ name: String, in script: String) throws -> String {
        let text = try sandbox.file(script, at: "main")
        guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix("\(name)=\"") }) else {
            fatalError("\(script) does not set \(name)")
        }
        return String(line.split(separator: "\"")[1])
    }
    let old = (handbrake: try pinned("HANDBRAKE_VERSION", in: "Scripts/build-handbrakecli.zsh"),
               libdvdcss: try pinned("LIBDVDCSS_VERSION", in: "Scripts/build-libdvdcss.zsh"))
    // 1.11.2 becomes 1.11.20, and replacing it twice would leave 1.11.200.
    let new = (handbrake: old.handbrake + "0", libdvdcss: old.libdvdcss + "0")
    let result = try sandbox.publish(handbrake: new.handbrake, libdvdcss: new.libdvdcss)
    expect(result.status == 0, "publishing succeeds", result)

    for document in ["README.md", "SOURCE_OFFER.md", "THIRD_PARTY_NOTICES.md"] {
        let text = try sandbox.file(document, at: "main").components(separatedBy: "\n## Earlier Releases\n")[0]
        for (old, new, link) in [(old.handbrake, new.handbrake, "SwiftRip-HandBrake/tree/swiftrip-handbrake-"),
                                 (old.libdvdcss, new.libdvdcss, "SwiftRip-libdvdcss/tree/swiftrip-libdvdcss-")] {
            expect(text.contains(link + new), "\(document) links to the new source", result)
            expect(!text.contains(new + "0"), "\(document) writes \(new) once", result)
            expect(!text.replacing(new, with: "").contains(old), "\(document) no longer names \(old)", result)
        }
    }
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

try test("a failed lookup is not treated as absence") { sandbox in
    try sandbox.set("fail-lookup")
    let head = try sandbox.head()
    let result = try sandbox.publish()
    try expectStopped(sandbox, result, head: head)
    expect(sandbox.uploads == 0, "nothing is uploaded", result)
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
    try git("tag", "source", in: fork)
    let commit = try git("rev-parse", "HEAD", in: fork)

    for (script, name) in [("build-handbrakecli.zsh", "HandBrake"), ("build-libdvdcss.zsh", "libdvdcss")] {
        let settings = "SWIFTRIP_\(name.uppercased())"
        func build(pinned: String = commit) throws -> Result {
            try run(["Scripts/\(script)"], in: sandbox.work, environment: [
                "\(settings)_VERSION": "99.0.0",
                "\(settings)_REPOSITORY_URL": fork.path,
                "\(settings)_SWIFTRIP_TAG": "source",
                "\(settings)_SWIFTRIP_COMMIT": pinned,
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
        let moved = try build(pinned: handbrakeCommit)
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

try test("a branch that moved during the build stops before publishing") { sandbox in
    try git("update-ref", "refs/heads/main",
            try git("commit-tree", "main^{tree}", "-p", "main", "-m", "Meanwhile", in: sandbox.origin),
            in: sandbox.origin)
    let head = try sandbox.head()
    let result = try sandbox.publish()
    try expectStopped(sandbox, result, head: head)
    expect(sandbox.uploads == 0, "nothing is uploaded", result)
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

try test("an existing release tag is never reused") { sandbox in
    try git("tag", releaseTag, "main", in: sandbox.origin)
    let head = try sandbox.head()
    let result = try sandbox.publish()
    try expectStopped(sandbox, result, head: head)
    expect(sandbox.uploads == 0, "nothing is uploaded", result)
}

try test("publishing by hand never replaces a published file") { sandbox in
    func publishByHand(_ contents: String) throws -> Result {
        let package = sandbox.work.appending(path: "Packages/fake.tar.gz")
        try write(contents, to: package)
        let sha = try run(["shasum", "-a", "256", package.path], in: sandbox.work).output.prefix(64)
        let url = "https://github.com/fahlman/SwiftRip-Tools/releases/download/\(releaseTag)/fake.tar.gz"
        try write(#"{"artifactName":"fake.tar.gz","url":"\#(url)","sha256":"\#(sha)"}"#,
                  to: sandbox.work.appending(path: "Manifest/swiftrip-tools.json"))
        return try run(["Scripts/publish-swiftrip-tools.zsh"], in: sandbox.work, environment: [
            "PATH": sandbox.fake.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"),
            "FAKE_GH": sandbox.fake.path,
        ])
    }

    let first = try publishByHand("package")
    let published = sandbox.contents("releases/303/assets")
    expect(first.status == 0 && published.hasPrefix("fake.tar.gz sha256:"), "a new release is published", first)
    let rebuilt = try publishByHand("rebuilt package")
    expect(rebuilt.status != 0 && rebuilt.output.contains("No published file was replaced"), "the rebuild is refused", rebuilt)
    expect(sandbox.contents("releases/303/assets") == published, "the published file is unchanged", rebuilt)

    // GitHub stores a file the release lacks, but gh never hears back.
    try write("", to: sandbox.fake.appending(path: "releases/303/assets"))
    try write("", to: sandbox.fake.appending(path: "lost-response"))
    let unconfirmed = try publishByHand("package")
    expect(sandbox.contents("releases/303/assets") == published, "the file was stored", unconfirmed)
    expect(unconfirmed.status != 0 && unconfirmed.output.contains("could not be confirmed"),
           "the script does not say it is absent", unconfirmed)
}

for mismatched in ["HandBrake", "libdvdcss"] {
    try test("preparing stops when the \(mismatched) tag differs from the supplied commit") { sandbox in
        // The real script, with the build replaced and the sandbox as every source.
        try FileManager.default.removeItem(at: sandbox.work.appending(path: "Scripts/prepare-tool-update.zsh"))
        try FileManager.default.copyItem(
            at: repositoryRoot.appending(path: "Scripts/prepare-tool-update.zsh"),
            to: sandbox.work.appending(path: "Scripts/prepare-tool-update.zsh"))
        try write("#!/bin/zsh\ntouch \"${0:A:h}/built\"\nexit 1", to: sandbox.work.appending(path: "Scripts/build-swiftrip-tools.zsh"), executable: true)
        for tag in ["99.0.0", "swiftrip-handbrake-99.0.0", "swiftrip-libdvdcss-9.9.9"] {
            try git("tag", tag, "main", in: sandbox.origin)
        }
        let head = try sandbox.head()
        let result = try run(
            ["Scripts/prepare-tool-update.zsh", "--handbrake-version", "99.0.0", "--libdvdcss-version", "9.9.9"],
            in: sandbox.work,
            environment: [
                "SWIFTRIP_HANDBRAKE_UPSTREAM_REPOSITORY_URL": sandbox.origin.path,
                "SWIFTRIP_HANDBRAKE_REPOSITORY_URL": sandbox.origin.path,
                "SWIFTRIP_LIBDVDCSS_REPOSITORY_URL": sandbox.origin.path,
                "SWIFTRIP_HANDBRAKE_SWIFTRIP_COMMIT": mismatched == "HandBrake" ? handbrakeCommit : head,
                "SWIFTRIP_LIBDVDCSS_SWIFTRIP_COMMIT": mismatched == "libdvdcss" ? libdvdcssCommit : head,
            ]
        )
        expect(result.status != 0 && result.output.contains("\(mismatched) source tag does not match"), "preparing fails", result)
        expect(!FileManager.default.fileExists(atPath: sandbox.work.appending(path: "Scripts/built").path), "nothing is built", result)
    }
}

print("Publisher tests passed.")
