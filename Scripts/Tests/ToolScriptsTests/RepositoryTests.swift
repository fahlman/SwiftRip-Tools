import Foundation
import Testing
@testable import ToolScripts

/// This repository's own files, the command line, and the choice of Xcode.
struct RepositoryTests {
    // MARK: Validation

    @Test func `validation reads committed files`() throws {
        let sandbox = try Sandbox()
        let clean = try sandbox.run("validate")
        #expect(clean.succeeded, "\(clean)")
        let notes = sandbox.work.appending(path: "Notes/ArtifactLayout.md")
        try place(text(of: notes) + "A line that ends with a space \n", at: notes)
        try commitAll("Add a line", in: sandbox.work)
        let result = try sandbox.run("validate")
        #expect(!result.succeeded && result.output.contains("trailing whitespace"), "\(result)")
    }

    @Test(arguments: ["PreparedToolUpdate/Packages/candidate.tar.gz", "Notes/.DS_Store", "Scripts/.build/debug.yaml"])
    func `validation finds committed files that Git ignores`(path: String) throws {
        let sandbox = try Sandbox()
        try place("generated\n", at: sandbox.work.appending(path: path))
        try git("add", "--force", path, in: sandbox.work)
        try git("commit", "--quiet", "-m", "Add a generated file", in: sandbox.work)
        let result = try sandbox.run("validate")
        #expect(!result.succeeded && result.output.contains(path), "\(result)")
    }

    @Test(arguments: [("handbrake-99.0.0-libdvdcss-9.9.9", true), (release, true),
                      ("handbrake-99.0.0-libdvdcss-9.9.90", false), ("handbrake-98.0.0-libdvdcss-9.9.9", false)])
    func `validation compares the package with the source pins`(version: String, isValid: Bool) throws {
        let sandbox = try Sandbox()
        let commit = String(repeating: "1", count: 40)
        try sandbox.pin(handbrake: commit, libdvdcss: commit)
        let manifest = sandbox.work.appending(path: "Manifest/swiftrip-tools.json")
        try place(text(of: manifest).replacing(/"version": "[^"]*"/, with: "\"version\": \"\(version)\""), at: manifest)
        let result = try sandbox.run("validate")
        #expect(result.succeeded == isValid, "\(result)")
    }

    @Test func `validation finds a library list for another HandBrake`() throws {
        let sandbox = try Sandbox()
        let list = sandbox.work.appending(path: "LIBRARY_LICENSES.md"), pinned = try sandbox.context(output: .nullDevice).pinnedSources().handbrake.commit
        try place(text(of: list).replacing(pinned, with: String(repeating: "1", count: 40)), at: list)
        let result = try sandbox.run("validate")
        #expect(!result.succeeded && result.output.contains("not a list of the libraries"), "\(result)")
    }

    @Test func `validation finds a broken shell script`() throws {
        let sandbox = try Sandbox()
        try place("#!/bin/zsh\nif true; then\n", at: sandbox.work.appending(path: "Scripts/select-xcode.zsh"))
        #expect(try !sandbox.run("validate").succeeded)
    }

    // MARK: Versions and pins

    @Test func `versions compare by number`() throws {
        func version(_ text: String) throws -> ReleaseVersion { try #require(ReleaseVersion(text)) }
        #expect(try version("1.9.9") < version("1.10"))
        #expect(try version("1.11") == version("1.11.0"))
        #expect(try version("1.11.0.1") > version("1.11"))
        #expect(try version("1.11").description == "1.11")
        for text in ["", "1", "v1.2", "1.2.3.4.5", "1..2", "1.2.", "1.2-rc1", "+1.2", "1.2\n", "1.٢"] {
            #expect(ReleaseVersion(text) == nil, "\(text)")
        }
    }

    @Test func `the pins are written the way they are read`() throws {
        let copy = FileManager.default.temporaryDirectory.appending(path: "swiftrip-tools-pins-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: copy) }
        let sources = repositoryRoot.appending(path: "Manifest/sources.json"), manifest = repositoryRoot.appending(path: "Manifest/swiftrip-tools.json")
        try ToolSources(contentsOf: sources).write(to: copy)
        #expect(try text(of: copy) == text(of: sources))
        try PackageManifest(contentsOf: manifest).write(to: copy)
        #expect(try text(of: copy) == text(of: manifest))
    }

    // MARK: The command line

    @Test(arguments: [
        [], ["unknown"], ["fetch", "--arch", "arm64"], ["build", "--only", "ffmpeg"], ["prepare", "--output-dir"], ["prepare", "extra"],
        ["prepare", "--handbrake-version", "$(id)"], ["sync-sources", "--handbrake-version", "1.2", "--dry-run"],
        ["check-release", "--handbrake-version", "1.2"], ["prepare", "--libdvdcss-commit", "9de0528e"],
        ["publish"], ["publish", "--handbrake-version", "1.2", "--libdvdcss-version", "1.2"], ["bootstrap", "--force", "--force"],
    ])
    func `a command written wrongly does nothing`(arguments: [String]) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "swiftrip-tools-usage-\(UUID().uuidString)")
        try makeFolder(folder.appending(path: "Manifest"))
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["sources.json", "swiftrip-tools.json"] {
            try FileManager.default.copyItem(at: repositoryRoot.appending(path: "Manifest/\(name)"), to: folder.appending(path: "Manifest/\(name)"))
        }
        // No tool can be found on this path.
        let context = Context(root: folder, environment: ["PATH": "/nowhere"], output: .nullDevice, errors: .nullDevice,
                              repositories: SourceRepositories(), wait: { _ in })
        #expect(runCommand(arguments, in: context) == 64)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Manifest"])
    }

    // MARK: Choosing Xcode

    /// Runs the real script on a stand-in Xcode: none, another build of the version that the
    /// script names, or that exact build. Only the script names the version.
    @Test(arguments: [nil, "another", "reviewed"])
    func `only the reviewed Xcode is chosen`(found: String?) throws {
        let script = repositoryRoot.appending(path: "Scripts/select-xcode.zsh"), settings = try text(of: script)
        let version = try #require(settings.firstMatch(of: #/XCODE_VERSION="(.+)"/#)?.1)
        let reviewed = try #require(settings.firstMatch(of: #/XCODE_BUILD="(.+)"/#)?.1)
        let isChosen = found == "reviewed"

        let applications = FileManager.default.temporaryDirectory.appending(path: "swiftrip-tools-xcode-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: applications) }
        let developer = applications.appending(path: "Xcode_\(version).app/Contents/Developer")
        try makeFolder(developer)
        if found != nil {
            try place("#!/bin/zsh\nprint 'Xcode \(version)'\nprint 'Build version \(isChosen ? "" : "9")\(reviewed)'\n",
                      at: developer.appending(path: "usr/bin/xcodebuild"), executable: true)
        }
        let exported = applications.appending(path: "github-env")
        try place("", at: exported)
        let result = try runTool(["env", "GITHUB_ENV=\(exported.path)", script.path, applications.path], in: applications)
        #expect(result.succeeded == isChosen, "\(result)")
        #expect(try text(of: exported) == (isChosen ? "DEVELOPER_DIR=\(developer.path)\n" : ""))
    }
}
