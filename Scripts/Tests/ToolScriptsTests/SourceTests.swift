import Foundation
import Testing
@testable import ToolScripts

/// The source tags, HandBrake's patch, and the check for new upstream releases.
struct SourceTests {
    let sandbox: Sandbox

    init() throws { sandbox = try Sandbox() }

    @Test func `source tags reach repositories that lack the newer history`() throws {
        var released: [Tool: String] = [:]
        for tool in Tool.allCases {
            let upstream = sandbox.upstream(tool), version = tool == .handbrake ? "99.0.0" : "9.9.9"
            released[tool] = try git("rev-parse", "HEAD", in: upstream)
            // A branch with the release's name, at another commit.
            try git("checkout", "--quiet", "-b", version, "HEAD~1", in: upstream)
            try git("commit", "--quiet", "--allow-empty", "-m", "Not the release", in: upstream)
        }
        try sandbox.makeSourceTags()
        #expect(try sandbox.sourceTag(.libdvdcss) == released[.libdvdcss], "libdvdcss is the unchanged upstream release")
        let handbrake = sandbox.swiftRip(.handbrake), tag = try sandbox.sourceTag(.handbrake)
        #expect(try git("rev-parse", "\(tag)^", in: handbrake) == released[.handbrake], "the patch sits on the upstream release")
        #expect(try git("diff", "--name-status", "\(tag)^", tag, in: handbrake) == "D\t.github/workflows/build.yml\nM\t\(handBrakePatchPath)")
        #expect(try git("show", "\(tag):\(handBrakePatchPath)", in: handbrake)
            == #"+  #define CSS_USR_LOCAL_LIB "@executable_path/../Frameworks/libdvdcss.2.dylib""#)

        // The tags are right, so making them again changes nothing.
        try sandbox.makeSourceTags()
        #expect(try sandbox.sourceTag(.handbrake) == tag)
    }

    @Test(arguments: Tool.allCases, ["the tag holds something else", "upstream moved its tag"])
    func `an existing tag must match upstream's release, and is never moved`(tool: Tool, problem: String) throws {
        try sandbox.makeSourceTags()
        let version = tool == .handbrake ? "99.0.0" : "9.9.9"
        if problem == "upstream moved its tag" {
            try git("commit", "--quiet", "--allow-empty", "-m", "Later", in: sandbox.upstream(tool))
            try git("tag", "--annotate", "--force", "-m", "Moved", version, in: sandbox.upstream(tool))
        } else {
            // HandBrake without SwiftRip's changes, and the same libdvdcss files in a commit that is not upstream's.
            let repository = sandbox.swiftRip(tool), tag = try sandbox.sourceTag(tool)
            let other = try git("commit-tree", "\(tag)^^{tree}", "-p", "\(tag)^", "-m", "Other", in: repository)
            try git("update-ref", "refs/tags/swiftrip-\(tool.name.lowercased())-\(version)", other, in: repository)
        }
        let before = try sandbox.sourceTag(tool)
        let result = try sandbox.updateAutomatically()
        #expect(!result.succeeded && result.output.contains("The \(tool.name) source tag") && !sandbox.isBuilt, "\(result)")
        #expect(try sandbox.sourceTag(tool) == before)
    }

    @Test(arguments: ["the signature is not valid", "there is no signature", "another release was signed", "someone else signed"])
    func `HandBrake must have signed the release`(problem: String) throws {
        let upstream = sandbox.upstream(.handbrake)
        switch problem {
        case "the signature is not valid": try sandbox.turnOn("unverified")
        case "someone else signed": try sandbox.turnOn("another-signer")
        case "there is no signature": try git("tag", "--force", "99.0.0", "HEAD", in: upstream)
        default:
            try git("tag", "--annotate", "-m", "Earlier", "98.0.0", "HEAD~1", in: upstream)
            try git("update-ref", "refs/tags/99.0.0", "refs/tags/98.0.0", in: upstream)
        }
        let result = try sandbox.update("sync-sources")
        #expect(!result.succeeded && result.output.contains(problem == "someone else signed" ? "GitHub's answer: someone-else" : "signature on its tag 99.0.0"), "\(result)")
        #expect(try sandbox.sourceTag(.handbrake).isEmpty && sandbox.sourceTag(.libdvdcss).isEmpty)
    }

    @Test func `source tags are pushed only when asked and signed in`() throws {
        let versions = ["--handbrake-version", "99.0.0", "--libdvdcss-version", "9.9.9"]
        let trial = try sandbox.run("sync-sources", versions[0], versions[1], versions[2], versions[3], "--dry-run")
        #expect(trial.succeeded && trial.output.contains("Not pushed: swiftrip-handbrake-99.0.0"), "\(trial)")
        let unsigned = try sandbox.run("sync-sources", versions[0], versions[1], versions[2], versions[3])
        #expect(!unsigned.succeeded, "\(unsigned)")
        #expect(try sandbox.sourceTag(.handbrake).isEmpty && sandbox.sourceTag(.libdvdcss).isEmpty)
    }

    @Test func `HandBrake's patch changes exactly one line`() throws {
        let old = #"+  #define CSS_USR_LOCAL_LIB "/usr/local/lib/libdvdcss.2.dylib""#
        let new = #"+  #define CSS_USR_LOCAL_LIB "@executable_path/../Frameworks/libdvdcss.2.dylib""#
        let file = sandbox.root.appending(path: "A03.patch")
        let context = try sandbox.context(output: .nullDevice)
        for (before, after) in [("a\n\(old)\nb\n", "a\n\(new)\nb\n"), ("a\n\(new)\nb\n", "a\n\(new)\nb\n")] {
            try place(before, at: file)
            try context.applyAppLibraryPatch(to: file)
            #expect(try text(of: file) == after)
        }
        for unclear in ["a\n", "\(old)\n\(old)\n", "\(old)\n\(new)\n"] {
            try place(unclear, at: file)
            #expect(throws: ScriptError.self) { try context.applyAppLibraryPatch(to: file) }
            #expect(try text(of: file) == unclear)
        }
    }

    @Test func `a request is tried three times`() throws {
        var context = try sandbox.context(output: .nullDevice)
        var pauses: [Int] = [], tries = 0
        context.wait = { pauses.append($0) }
        func answer(onTry wanted: Int) throws -> Int {
            tries = 0
            return try context.request {
                tries += 1
                if tries < wanted { throw ScriptError("No answer") }
                return tries
            }
        }
        #expect(try answer(onTry: 3) == 3 && pauses == [5, 10])
        #expect(throws: ScriptError.self) { try answer(onTry: 4) }
        #expect(tries == 3)
    }

    // MARK: New releases

    /// Checks for updates when upstream's newest HandBrake release has this tag. The results
    /// are the ones the workflow reads, or empty if the check stopped.
    func check(handbrakeTag: String) throws -> (result: Outcome, outputs: [String: String]) {
        try place(handbrakeTag, at: sandbox.fake.appending(path: "latest-handbrake"))
        let file = sandbox.root.appending(path: "outputs-\(UUID().uuidString)")
        let result = try sandbox.run("check-updates") { $0.environment["GITHUB_OUTPUT"] = file.path }
        let lines = ((try? text(of: file)) ?? "").split(separator: "\n").map { $0.split(separator: "=", maxSplits: 1).map(String.init) }
        return (result, Dictionary(uniqueKeysWithValues: lines.map { ($0[0], $0[1]) }))
    }

    @Test func `the update check never offers an older or unreadable version`() throws {
        for tag in ["0.0.1", "99.0.0", "100.0.0-rc1", "preview/101.0.0"] { try git("tag", tag, in: sandbox.upstream(.libdvdcss)) }
        let pinned = try ToolSources(contentsOf: sandbox.work.appending(path: "Manifest/sources.json"))
        let withdrawn = try check(handbrakeTag: "0.0.1")
        #expect(withdrawn.outputs == ["update_available": "true", "latest_libdvdcss_version": "99.0.0",
                                      "latest_handbrake_version": "\(pinned.handbrake.version)"], "\(withdrawn.result)")
        #expect(try check(handbrakeTag: "v99.0.0").outputs["latest_handbrake_version"] == "99.0.0")
        let unreadable = try check(handbrakeTag: "nightly")
        #expect(!unreadable.result.succeeded && unreadable.outputs.isEmpty, "\(unreadable.result)")
    }

    @Test func `the update check offers nothing when both pins are the newest`() throws {
        try git("tag", "--delete", "9.9.9", in: sandbox.upstream(.libdvdcss))
        let pinned = try ToolSources(contentsOf: sandbox.work.appending(path: "Manifest/sources.json"))
        try git("tag", "\(pinned.libdvdcss.version)", in: sandbox.upstream(.libdvdcss))
        let result = try check(handbrakeTag: "\(pinned.handbrake.version)")
        #expect(result.result.succeeded && result.outputs["update_available"] == "false", "\(result.result)")
    }

    @Test(arguments: Tool.allCases)
    func `an unreadable pin stops the update check`(tool: Tool) throws {
        let file = sandbox.work.appending(path: "Manifest/sources.json")
        let pinned = try ToolSources(contentsOf: file)[tool].version
        let original = try text(of: file)
        let broken = original.replacing("\"version\": \"\(pinned)\"", with: "\"version\": \"nightly-\(pinned)\"")
        try #require(broken != original)
        try place(broken, at: file)
        // The other tool has an update.
        let result = try check(handbrakeTag: "99.0.0")
        #expect(!result.result.succeeded && result.outputs.isEmpty, "\(result.result)")
    }

    @Test func `the update check stops when libdvdcss has no release`() throws {
        try git("tag", "--delete", "9.9.9", in: sandbox.upstream(.libdvdcss))
        let result = try check(handbrakeTag: "99.0.0")
        #expect(!result.result.succeeded && result.outputs.isEmpty, "\(result.result)")
    }
}
