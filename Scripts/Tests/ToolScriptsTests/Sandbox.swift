import Foundation
import Testing
@testable import ToolScripts

/// This repository, whose real files the tests copy.
let repositoryRoot = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

let release = "handbrake-99.0.0-libdvdcss-9.9.9-macos-27.0"
let packageName = "swiftrip-tools-macos-arm64-\(release).tar.gz"

struct Outcome: CustomStringConvertible {
    var status: Int32
    var output: String
    var succeeded: Bool { status == 0 }
    var description: String { "status \(status)\n\(output)" }
}

/// A throwaway copy of this repository, with local repositories in place of every remote
/// one. The real commands run in it from start to finish. Only four things are replaced:
/// `gh`, downloads, the two builds' compilers, and one Git push. Nothing is published.
final class Sandbox {
    let root = FileManager.default.temporaryDirectory.appending(path: "swiftrip-tools-test-\(UUID().uuidString)")
    var origin: URL { root.appending(path: "origin.git") }
    var work: URL { root.appending(path: "work") }
    /// Holds the replaced tools, the switches that make them misbehave, and what they record.
    var fake: URL { root.appending(path: "fake") }

    init() throws {
        try makeFolder(work)
        for path in try git("ls-files", in: repositoryRoot).split(separator: "\n").map(String.init) {
            let source = repositoryRoot.appending(path: path), copy = work.appending(path: path)
            // The shared-rules links point outside the repository.
            if try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true { continue }
            try makeFolder(copy.deletingLastPathComponent())
            try FileManager.default.copyItem(at: source, to: copy)
        }
        for (name, script) in ["gh": fakeGitHub, "git": fakeGit, "meson": fakeMeson, "ninja": fakeNinja, "curl": "#!/bin/zsh\nexit 1"] {
            try place(script, at: fake.appending(path: name), executable: true)
        }

        try git("init", "--quiet", "--bare", "--initial-branch=main", origin.path, in: root)
        try git("init", "--quiet", "--initial-branch=main", in: work)
        try commitAll("Start", in: work)
        try git("remote", "add", "origin", origin.path, in: work)
        try git("push", "--quiet", "origin", "main", in: work)

        // Each SwiftRip repository holds only the first of its upstream's three commits.
        for tool in Tool.allCases {
            let source = upstream(tool)
            switch tool {
            case .handbrake:
                try place(fakeConfigure, at: source.appending(path: "configure"), executable: true)
                try place(#"+  #define CSS_USR_LOCAL_LIB "/usr/local/lib/libdvdcss.2.dylib""#, at: source.appending(path: handBrakePatchPath))
                try place("on: push", at: source.appending(path: ".github/workflows/build.yml"))
                try place("LIBDVDNAV.FETCH.url = https://example.invalid/\(standInLibrary)\n", at: source.appending(path: "contrib/libdvdnav/module.defs"))
            case .libdvdcss:
                try place("original", at: source.appending(path: "meson.build"))
            }
            try git("init", "--quiet", "--initial-branch=main", in: source)
            try commitAll("One", in: source)
            try git("clone", "--quiet", "--bare", source.path, swiftRip(tool).path, in: root)
            for message in ["Two", "Three"] { try git("commit", "--quiet", "--allow-empty", "-m", message, in: source) }
            // As upstream's: HandBrake's is a tag object, which is what can be signed.
            if tool == .handbrake { try git("tag", "--annotate", "-m", "Release", "99.0.0", in: source) } else { try git("tag", "9.9.9", in: source) }
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func upstream(_ tool: Tool) -> URL { root.appending(path: "upstream/\(tool.name)") }
    func swiftRip(_ tool: Tool) -> URL { root.appending(path: "swiftrip/\(tool.name).git") }

    // MARK: Running commands

    /// What a command is given: only local repositories, and none of this Mac's settings.
    func context(in directory: URL? = nil, output: FileHandle) throws -> Context {
        var environment = testEnvironment
        environment["PATH"] = "\(fake.path):\(environment["PATH"] ?? "/usr/bin:/bin")"
        environment["FAKE"] = fake.path
        environment["FAKE_ORIGIN"] = origin.path
        environment["STAND_INS"] = try standIns.get().path
        func addresses(_ tool: Tool) -> SourceRepositories.Addresses {
            SourceRepositories.Addresses(upstream: upstream(tool).path, swiftRip: swiftRip(tool).path)
        }
        return Context(root: directory ?? work, environment: environment, output: output, errors: output,
                       repositories: SourceRepositories(handbrake: addresses(.handbrake), libdvdcss: addresses(.libdvdcss)),
                       wait: { _ in })
    }

    /// Runs one command as a person or a workflow would.
    @discardableResult
    func run(_ arguments: String..., in directory: URL? = nil, changing change: (inout Context) -> Void = { _ in }) throws -> Outcome {
        try run(arguments, in: directory, changing: change)
    }

    @discardableResult
    func run(_ arguments: [String], in directory: URL? = nil, changing change: (inout Context) -> Void = { _ in }) throws -> Outcome {
        let log = root.appending(path: "output-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let output = try FileHandle(forWritingTo: log)
        defer { try? output.close() }
        var context = try self.context(in: directory, output: output)
        change(&context)
        let status = runCommand(arguments, in: context)
        return Outcome(status: status, output: String(decoding: try Data(contentsOf: log), as: UTF8.self))
    }

    /// Runs one command for the new versions, with the token in the setting that only
    /// sync-sources reads.
    @discardableResult
    func update(_ command: String, in directory: URL? = nil) throws -> Outcome {
        // Publishing also needs the commits, which sync-sources printed.
        let options = try command == "publish" ? sourceOptions() : ["--handbrake-version", "99.0.0", "--libdvdcss-version", "9.9.9"]
        return try run([command] + options, in: directory) {
            $0.environment["SWIFTRIP_AUTOMATION_TOKEN"] = "automation-token"
        }
    }

    /// The options that name the new versions, and the commits that their source tags name now.
    func sourceOptions() throws -> [String] {
        try ["--handbrake-version", "99.0.0", "--handbrake-commit", sourceTag(.handbrake),
             "--libdvdcss-version", "9.9.9", "--libdvdcss-commit", sourceTag(.libdvdcss)]
    }

    /// Makes both source tags.
    func makeSourceTags() throws {
        let made = try update("sync-sources")
        try #require(made.succeeded, "\(made)")
    }

    /// Runs an update's commands in one checkout until one fails, as a person would.
    func updateByHand() throws -> Outcome {
        var all = Outcome(status: 0, output: "")
        for command in ["check-release", "sync-sources", "prepare", "publish"] where all.succeeded {
            let result = try update(command)
            all = Outcome(status: result.status, output: all.output + result.output)
        }
        return all
    }

    /// Pins both tools at their SwiftRip tags' commits, or at others, with the list that a
    /// build of that HandBrake writes.
    func pin(handbrake: String? = nil, libdvdcss: String? = nil) throws {
        func source(_ tool: Tool, _ version: String, _ commit: String?) throws -> PinnedSource {
            PinnedSource(version: try #require(ReleaseVersion(version)), commit: try commit ?? sourceTag(tool))
        }
        let sources = try ToolSources(handbrake: source(.handbrake, "99.0.0", handbrake), libdvdcss: source(.libdvdcss, "9.9.9", libdvdcss))
        try sources.write(to: work.appending(path: "Manifest/sources.json"))
        try withTemporaryFolder { built in
            try makeFolder(built.appending(path: "download"))
            try FileManager.default.copyItem(at: upstream(.handbrake).appending(path: "contrib"), to: built.appending(path: "contrib"))
            try FileManager.default.copyItem(at: standIns.get().appending(path: standInLibrary), to: built.appending(path: "download/\(standInLibrary)"))
            try place(context(output: .nullDevice).libraryList(of: sources.handbrake, builtIn: built), at: work.appending(path: "LIBRARY_LICENSES.md"))
        }
    }

    // MARK: Looking at the results

    func freshCheckout() throws -> URL {
        let checkout = root.appending(path: "fresh-\(UUID().uuidString)")
        try git("clone", "--quiet", origin.path, checkout.path, in: root)
        return checkout
    }

    /// Adds a release that is already public, as an earlier run would have left it.
    func addPublishedRelease(_ name: String) throws {
        for (file, contents) in [("tag", name), ("draft", "false"), ("assets", "")] {
            try place(contents, at: fake.appending(path: "releases/100/\(file)"))
        }
    }

    func turnOn(_ fault: String) throws { try place("", at: fake.appending(path: fault)) }
    func turnOff(_ fault: String) throws { try FileManager.default.removeItem(at: fake.appending(path: fault)) }

    func head() throws -> String { try git("rev-parse", "main", in: origin) }
    /// The commit a release's tag names, or nothing if there is no tag.
    func releaseTag(_ name: String = release) throws -> String {
        try git("for-each-ref", "--format=%(objectname)", "refs/tags/\(name)", in: origin)
    }
    private func sourceRef(_ tool: Tool) -> String { "refs/tags/swiftrip-\(tool.name.lowercased())-\(tool == .handbrake ? "99.0.0" : "9.9.9")" }
    func sourceTag(_ tool: Tool) throws -> String { try git("for-each-ref", "--format=%(objectname)", sourceRef(tool), in: swiftRip(tool)) }
    /// Points a source tag at another commit, with the same files and parent.
    func moveSourceTag(_ tool: Tool) throws {
        let tag = try sourceTag(tool), repository = swiftRip(tool)
        let other = try git("commit-tree", "\(tag)^{tree}", "-p", "\(tag)^", "-m", "Moved", in: repository)
        try git("update-ref", sourceRef(tool), other, in: repository)
    }
    func file(_ path: String, at revision: String) throws -> String { try git("show", "\(revision):\(path)", in: origin) }

    /// What a replaced tool recorded, or nothing if it recorded nothing.
    func recorded(_ name: String) -> String {
        (try? String(contentsOf: fake.appending(path: name), encoding: .utf8)) ?? ""
    }
    /// "true" while release `id` is a draft, "false" once published, empty if absent.
    func draft(_ id: Int = 101) -> String { recorded("releases/\(id)/draft") }
    var requests: [Substring] { recorded("log").split(separator: "\n") }
    var uploads: Int { requests.count { $0.contains("https://uploads.test/") } }
    var publications: Int { requests.count { $0.contains("--method PATCH") } }
    var isSwiftRipNotified: Bool { !recorded("dispatch.json").isEmpty }
    /// True if either tool's build was started.
    var isBuilt: Bool { !recorded("builds").isEmpty }
}

/// None of this Mac's settings that could change a result or name a real repository. Git
/// may use only local repositories.
let testEnvironment: [String: String] = {
    var environment = ProcessInfo.processInfo.environment.filter { name, _ in
        !["SWIFTRIP_", "GIT_", "GITHUB_", "GH_"].contains { name.hasPrefix($0) }
    }
    environment["GIT_ALLOW_PROTOCOL"] = "file"
    environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
    for role in ["AUTHOR", "COMMITTER"] {
        environment["GIT_\(role)_NAME"] = "Test"
        environment["GIT_\(role)_EMAIL"] = "test@example.invalid"
    }
    return environment
}()

/// Runs a tool for a test itself, not for the command it tests.
func runTool(_ arguments: [String], in directory: URL) throws -> Outcome {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = arguments
    process.currentDirectoryURL = directory
    process.environment = testEnvironment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = try pipe.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    return Outcome(status: process.terminationStatus, output: String(decoding: output, as: UTF8.self))
}

@discardableResult
func git(_ arguments: String..., in directory: URL) throws -> String {
    let result = try runTool(["git"] + arguments, in: directory)
    guard result.succeeded else { throw ScriptError("git \(arguments.joined(separator: " ")): \(result)") }
    return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
}

func commitAll(_ message: String, in directory: URL) throws {
    try git("add", "--all", in: directory)
    try git("commit", "--quiet", "-m", message, in: directory)
}

/// Writes a file, and first makes the folder it goes in.
func place(_ text: String, at file: URL, executable: Bool = false) throws {
    try makeFolder(file.deletingLastPathComponent())
    try Data(text.utf8).write(to: file)
    if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path) }
}

func text(of file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }

/// Makes a library's source archive, with every file in one folder, as real ones have.
func makeArchive(of files: [String: String], at archive: URL) throws {
    try withTemporaryFolder { folder in
        for (path, text) in files { try place(text, at: folder.appending(path: "top/\(path)")) }
        try makeFolder(archive.deletingLastPathComponent())
        let result = try runTool(["tar", "-czf", archive.path, "-C", folder.path, "top"], in: folder)
        guard result.succeeded else { throw ScriptError("Could not make \(archive.lastPathComponent): \(result)") }
    }
}

// MARK: - Stand-ins for the tools

func compile(_ source: String, to file: URL, slices: [String] = ["arm64"], options: [String] = []) throws {
    let code = file.deletingLastPathComponent().appending(path: "\(file.lastPathComponent)-\(UUID().uuidString).c")
    try place(source, at: code)
    defer { try? FileManager.default.removeItem(at: code) }
    let result = try runTool(["xcrun", "clang", "-mmacosx-version-min=11.0"] + slices.flatMap { ["-arch", $0] }
        + options + [code.path, "-o", file.path], in: file.deletingLastPathComponent())
    guard result.succeeded else { throw ScriptError("Could not compile \(file.lastPathComponent): \(result)") }
}

func compileHandBrakeCLI(in folder: URL, library: String = "@executable_path/../Frameworks/libdvdcss.2.dylib",
                         slices: [String] = ["arm64"], options: [String] = []) throws {
    try compile("""
        __attribute__((used)) static const char library[] = "\(library)";
        int main(void) { return 0; }
        """, to: folder.appending(path: "HandBrakeCLI"), slices: slices, options: options)
}

func compileLibdvdcss(in folder: URL, slices: [String] = ["arm64"], options: [String] = []) throws {
    try compile("int dvdcss(void) { return 0; }", to: folder.appending(path: "libdvdcss.2.dylib"), slices: slices,
                options: ["-dynamiclib", "-install_name", "@rpath/libdvdcss.2.dylib"] + options)
}

/// The only library that the stand-in HandBrake downloads.
let standInLibrary = "libdvdnav-7.0.0.tar.gz"

/// Small binaries that pass verification, compiled once for every test, and that library.
/// No binary is ever run. They stay in the temporary folder, which macOS empties.
let standIns = Result {
    let folder = FileManager.default.temporaryDirectory.appending(path: "swiftrip-tools-stand-ins-\(UUID().uuidString)")
    try makeFolder(folder)
    try compileHandBrakeCLI(in: folder)
    try compileLibdvdcss(in: folder)
    try makeArchive(of: ["COPYING": "Stand-in terms\n"], at: folder.appending(path: standInLibrary))
    return folder
}

// MARK: - Replaced tools

/// HandBrake's own build script. It is in HandBrake's source, because that build is given a
/// path of its own, without the replaced tools.
private let fakeConfigure = """
#!/bin/zsh
set -eu
while (( $# )); do
    if [[ $1 == --build ]]; then build=$2; fi
    shift
done
print HandBrake >> "$FAKE/builds"
print -r -- "$(git rev-parse HEAD)$(git status --porcelain --ignored)" >> "$FAKE/sources"
print -r -- "${GH_TOKEN-}${GITHUB_TOKEN-}${SWIFTRIP_AUTOMATION_TOKEN-}${CPATH-}${LIBRARY_PATH-}${SDKROOT-}" >> "$FAKE/build-settings"
if [[ -f "$FAKE/fail-build" || -f "$FAKE/fail-handbrake" ]]; then exit 1; fi
if [[ -f "$FAKE/move-main-during-build" ]]; then
    export GIT_DIR="$FAKE_ORIGIN"
    git update-ref refs/heads/main "$(git commit-tree 'main^{tree}' -p main -m Meanwhile)"
fi
# This source is in Build/handbrake/source.
if [[ -f "$FAKE/commit-during-build" ]]; then
    git -C ../../.. commit --quiet --allow-empty -m Meanwhile
fi
if [[ -f "$FAKE/stage-during-build" ]]; then
    print Meanwhile >> ../../../README.md
    git -C ../../.. add README.md
fi
if [[ -f "$FAKE/hide-during-build" ]]; then
    print Meanwhile >> ../../../Scripts/select-xcode.zsh
    git -C ../../.. update-index --assume-unchanged Scripts/select-xcode.zsh
fi
mkdir -p "$build" download
cp "$STAND_INS/\(standInLibrary)" download
if [[ -f "$FAKE/wrong-handbrake" ]]; then print wrong > "$build/HandBrakeCLI"; exit; fi
cp "$STAND_INS/HandBrakeCLI" "$build/HandBrakeCLI"
"""

private let fakeMeson = """
#!/bin/zsh
set -eu
[[ $1 == setup && $4 == --prefix ]]
print libdvdcss >> "$FAKE/builds"
print -r -- "$(git -C "$3" rev-parse HEAD)$(git -C "$3" status --porcelain --ignored)" >> "$FAKE/sources"
print -r -- "${GH_TOKEN-}${GITHUB_TOKEN-}${SWIFTRIP_AUTOMATION_TOKEN-}${CPATH-}${LIBRARY_PATH-}${SDKROOT-}" >> "$FAKE/build-settings"
if [[ -f "$FAKE/fail-build" ]]; then exit 1; fi
mkdir -p "$2"
print -r -- "$5" > "$2/prefix"
"""

private let fakeNinja = """
#!/bin/zsh
set -eu
[[ $1 == -C ]]
if [[ "${3-}" == install ]]; then
    prefix="$(<"$2/prefix")"
    mkdir -p "$prefix/lib"
    cp "$STAND_INS/libdvdcss.2.dylib" "$prefix/lib/libdvdcss.2.dylib"
fi
"""

/// Fails a request the first time it is made, before anything reaches the server.
private let failFirst = """
fail_first() {
    [[ -f "$FAKE/fail-first" ]] || return 0
    local request="$FAKE/seen/$(print -r -- "$*" | shasum | cut -c1-40)"
    [[ -e "$request" ]] && return 0
    mkdir -p "$FAKE/seen"
    : > "$request"
    exit 1
}
"""

/// The real Git. It can make a push succeed on the server while reporting failure, make a
/// status check fail, and make somebody else's file appear while tags are looked up. It can
/// also commit the pins for somebody else, with an edit of theirs, while they are checked.
private let fakeGit = """
#!/bin/zsh
\(failFirst)
print -r -- "$*" >> "$FAKE/git-log"
[[ " $* " == *" "(clone|fetch|ls-remote|push)" "* ]] && fail_first "$@"
if [[ "$1" == push || "$*" == *" push "* ]]; then
    print -r -- "${GIT_CONFIG_KEY_0-} ${GIT_CONFIG_VALUE_0-}" >> "$FAKE/pushes"
fi
[[ -f "$FAKE/fail-status" && "$*" == "status --porcelain "* ]] && exit 128
if [[ -f "$FAKE/late-file" && "$*" == *ls-remote* ]]; then
    file="$(<"$FAKE/late-file")"
    mkdir -p "${file:h}"
    print -rn -- letter > "$file"
fi
if [[ -f "$FAKE/commit-during-checks" && "$*" == "diff --check"* ]]; then
    print Meanwhile >> Scripts/select-xcode.zsh
    /usr/bin/git commit --quiet --all -m Meanwhile
fi
if [[ -f "$FAKE/stage-during-checks" && "$*" == "diff --check"* ]]; then
    # Stages another version of the file named there, and leaves the file itself alone.
    blob="$(print Meanwhile | /usr/bin/git hash-object -w --stdin)"
    /usr/bin/git update-index --cacheinfo "100644,$blob,$(<"$FAKE/stage-during-checks")"
fi
/usr/bin/git "$@"
result=$?
[[ -f "$FAKE/lose-push" && "$*" == *" push origin "*":refs/heads/main" ]] && exit 1
if [[ -f "$FAKE/lose-tag" && "$*" == *" push origin "*":refs/tags/"* ]]; then
    rm "$FAKE/lose-tag"
    exit 1
fi
exit $result
"""

/// $FAKE holds one folder per fake release, named by its ID. The run under test creates
/// release 101.
private let fakeGitHub = """
#!/bin/zsh
setopt null_glob
\(failFirst)
print -r -- "$*" >> "$FAKE/log"
print -r -- "${GH_TOKEN-} ${@[1,4]}" >> "$FAKE/sign-ins"
fail_first "$@"
on() { [[ -f "$FAKE/$1" ]] }
origin() { git --git-dir="$FAKE_ORIGIN" "$@" }
add_release() {
    mkdir -p "$FAKE/releases/$1"
    print -rn -- "$2" > "$FAKE/releases/$1/tag"
    print -rn -- "$3" > "$FAKE/releases/$1/draft"
    : > "$FAKE/releases/$1/assets"
}
tag_of() { print -r -- "$(<"$FAKE/releases/$1/tag")" }
draft_of() { print -r -- "$(<"$FAKE/releases/$1/draft")" }
show() {
    print -r -- "$1 $(tag_of $1) $(draft_of $1)"
    cat "$FAKE/releases/$1/assets"
}
# Changes a shared build setting on main, as another author might.
move_main() {
    local copy="$FAKE/copy"
    git clone --quiet "$FAKE_ORIGIN" "$copy"
    sed -i '' 's/minimumMacOS = .*/minimumMacOS = "28.0"/' "$copy/Scripts/Sources/ToolScripts/Settings.swift"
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
    for folder in "$FAKE"/releases/*(/); do
        id="${folder:t}"
        [[ "$(tag_of $id)" == "$wanted" ]] && print -r -- "$id"$'\\t'"$(draft_of $id)"
    done
    exit 0
fi
url=$1
shift
case "$method $url" in
    "GET repos/HandBrake/HandBrake/releases/latest")
        if on latest-handbrake; then cat "$FAKE/latest-handbrake"; else print 99.0.0; fi ;;
    "GET repos/HandBrake/HandBrake/git/tags/"*)
        tag="$(git -C "${FAKE:h}/upstream/HandBrake" cat-file tag "${url##*/}")" || exit 1
        if on unverified; then verified=false; else verified=true; fi
        print -r -- "$verified $(sed -n 's/^tag //p' <<< "$tag")" ;;
    "GET repos/fahlman/SwiftRip-Tools/environments/release")
        on no-environment && exit 1
        if on no-reviewer; then print 0; else print 1; fi ;;
    "GET graphql")
        git -C "${FAKE:h}/upstream/HandBrake" cat-file tag "${2#tag=}" > /dev/null || exit 1
        if on another-signer; then print someone-else; else print \(Settings.handBrakeSigner); fi ;;
    "GET repos/fahlman/SwiftRip/actions/workflows/consume-tool-update.yml")
        if on receiver-off; then print disabled_manually; else print active; fi ;;
    "POST repos/fahlman/SwiftRip/dispatches")
        on fail-dispatch && exit 1
        cat > "$FAKE/dispatch.json" ;;
    "POST repos/fahlman/SwiftRip-Tools/releases")
        on fail-create && exit 1
        for argument in "$@"; do
            [[ $argument == tag_name=* ]] && tag="${argument#tag_name=}"
        done
        add_release 101 "$tag" true
        on second-draft && add_release 202 "$tag" true
        on late-tag && origin tag "$tag" main
        on lose-draft && exit 1
        print -r -- "101 https://uploads.test/releases/101/assets{?name,label}" ;;
    "POST https://uploads.test/"*)
        on fail-upload && exit 1
        while (( $# )); do [[ $1 == --input ]] && file=$2; shift; done
        sha="$(shasum -a 256 "$file" | awk '{print $1}')"
        on wrong-digest && sha=0000
        on no-asset && exit 0
        id="${url#*/releases/}"
        # GitHub takes only one file of each name.
        [[ -s "$FAKE/releases/${id%%/*}/assets" ]] && exit 1
        print -r -- "${url##*name=} sha256:$sha" > "$FAKE/releases/${id%%/*}/assets"
        on lose-upload && exit 1
        exit 0 ;;
    "PATCH repos/fahlman/SwiftRip-Tools/releases/"*)
        on fail-publish && exit 1
        id="${url##*/}"
        print -rn -- false > "$FAKE/releases/$id/draft"
        if on rival-publishes; then
            add_release 050 "$(tag_of $id)" false
            cp "$FAKE/releases/$id/assets" "$FAKE/releases/050/assets"
        fi
        on move-main && move_main
        on lose-response && exit 1
        exit 0 ;;
    "GET repos/fahlman/SwiftRip-Tools/releases/tags/"*)
        for folder in "$FAKE"/releases/*(/); do
            id="${folder:t}"
            if [[ "$(tag_of $id)" == "${url##*/}" && "$(draft_of $id)" == false ]]; then
                if [[ "$*" == "--jq .draft" ]]; then draft_of $id; else show $id; fi
                exit 0
            fi
        done
        exit 1 ;;
    "GET repos/fahlman/SwiftRip-Tools/releases/"*) show "${url##*/}" ;;
    *) exit 64 ;;
esac
"""
