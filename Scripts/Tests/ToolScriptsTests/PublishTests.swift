import Foundation
import Testing
@testable import ToolScripts

/// Publishing, by the automatic update and by hand, from source tags to the notice that
/// SwiftRip receives.
struct PublishTests {
    let sandbox: Sandbox
    /// The branch before the run.
    let head: String

    init() throws {
        sandbox = try Sandbox()
        head = try sandbox.head()
    }

    /// A run that must fail without touching the branch or notifying SwiftRip.
    func expectStopped(_ result: Outcome, _ location: SourceLocation = #_sourceLocation) throws {
        #expect(!result.succeeded, "\(result)", sourceLocation: location)
        #expect(try sandbox.head() == head, "\(result)", sourceLocation: location)
        #expect(!sandbox.isSwiftRipNotified, "\(result)", sourceLocation: location)
    }

    @Test func `the release, branch and notice share one recorded commit`() throws {
        let result = try sandbox.updateAutomatically()
        #expect(result.succeeded, "\(result)")
        let tagged = try sandbox.releaseTag()
        #expect(try !tagged.isEmpty && tagged == sandbox.head())
        #expect(sandbox.draft() == "false")

        let folder = sandbox.root.appending(path: "published")
        let manifestFile = folder.appending(path: "swiftrip-tools.json"), sourcesFile = folder.appending(path: "sources.json")
        try place(sandbox.file("Manifest/swiftrip-tools.json", at: tagged), at: manifestFile)
        try place(sandbox.file("Manifest/sources.json", at: tagged), at: sourcesFile)
        let manifest = try PackageManifest(contentsOf: manifestFile)
        #expect(manifest.version == release)
        #expect(sandbox.recorded("releases/101/assets") == "\(packageName) sha256:\(manifest.sha256)\n")
        let sources = try ToolSources(contentsOf: sourcesFile)
        #expect(sources.release.name == release)
        #expect(try sources.handbrake.commit == sandbox.sourceTag(.handbrake))
        #expect(try sources.libdvdcss.commit == sandbox.sourceTag(.libdvdcss))
        #expect(try git("diff", "--name-only", "\(tagged)~1", tagged, in: sandbox.origin)
                == "LIBRARY_LICENSES.md\nManifest/sources.json\nManifest/swiftrip-tools.json")
        #expect(try sandbox.file("LIBRARY_LICENSES.md", at: tagged).contains(sources.handbrake.commit))

        try expectNotice()
    }

    /// SwiftRip was sent the whole notice for the tagged commit. Its workflow reads these names.
    func expectNotice(of name: String = release, _ location: SourceLocation = #_sourceLocation) throws {
        let notice = try #require(JSONSerialization.jsonObject(with: Data(sandbox.recorded("dispatch.json").utf8)) as? [String: Any], sourceLocation: location)
        #expect(notice["event_type"] as? String == "swiftrip-tools-updated", sourceLocation: location)
        #expect(try notice["client_payload"] as? [String: String] == [
            "tools_repository": "fahlman/SwiftRip-Tools", "tools_revision": sandbox.releaseTag(name),
            "package_version": name, "tools_release_tag": name,
            "handbrake_version": "99.0.0", "handbrake_source_tag": "swiftrip-handbrake-99.0.0",
            "handbrake_source_commit": sandbox.sourceTag(.handbrake),
            "libdvdcss_version": "9.9.9", "libdvdcss_source_tag": "swiftrip-libdvdcss-9.9.9",
            "libdvdcss_source_commit": sandbox.sourceTag(.libdvdcss),
        ], sourceLocation: location)
    }

    @Test func `each step gets only the settings it uses`() throws {
        // xcrun adds these when it starts Swift.
        let result = try sandbox.updateAutomatically(adding: ["CPATH": "/nowhere", "LIBRARY_PATH": "/nowhere", "SDKROOT": "macosx"])
        #expect(result.succeeded, "\(result)")
        #expect(sandbox.recorded("build-settings") == "\n\n")

        // SwiftRip is told with the automation's token. Everything else uses the job's own.
        for request in sandbox.recorded("sign-ins").split(separator: "\n") {
            #expect(request.hasPrefix(request.contains("/SwiftRip/") ? "automation-token " : "job-token ") || request.contains("/releases/tags/"))
        }
        let pushes = sandbox.recorded("pushes").split(separator: "\n").map(String.init)
        #expect(pushes == ["automation-token", "automation-token", "job-token", "job-token"].map {
            "http.https://github.com/.extraheader Authorization: Basic \(Data("x-access-token:\($0)".utf8).base64EncodedString())"
        })
        for log in ["log", "git-log"] {
            #expect(!sandbox.recorded(log).contains("-token") && !sandbox.recorded(log).contains("Authorization"), "no token is on a command line")
        }
    }

    @Test func `an update completes when every request fails the first time`() throws {
        try sandbox.turnOn("fail-first")
        let result = try sandbox.updateAutomatically()
        #expect(result.succeeded, "\(result)")
        #expect(try sandbox.draft() == "false" && sandbox.releaseTag() == sandbox.head())
        #expect(sandbox.uploads == 2, "the first failed")
        try expectNotice()
    }

    @Test func `publishing by hand follows the same steps`() throws {
        let result = try sandbox.updateByHand()
        #expect(result.succeeded, "\(result)")
        #expect(sandbox.recorded("build-settings") == "\n\n", "a build never gets a token")
        let tagged = try sandbox.releaseTag()
        #expect(try !tagged.isEmpty && tagged == sandbox.head())
        #expect(sandbox.draft() == "false")
        #expect(try sandbox.file("Manifest/swiftrip-tools.json", at: tagged).contains(release))
        #expect(try sandbox.file("Manifest/sources.json", at: tagged).contains(sandbox.sourceTag(.handbrake)))
        #expect(!sandbox.isSwiftRipNotified, "publishing does not notify SwiftRip")

        // The same versions built again, from a new checkout.
        let published = sandbox.recorded("releases/101/assets")
        let fresh = try sandbox.freshCheckout()
        let rebuilt = try sandbox.update("prepare", in: fresh)
        #expect(rebuilt.succeeded, "\(rebuilt)")
        let refused = try sandbox.update("publish", in: fresh)
        #expect(!refused.succeeded && refused.output.contains("not confirmed absent"), "\(refused)")
        #expect(sandbox.recorded("releases/101/assets") == published && sandbox.uploads == 1)
        #expect(try sandbox.head() == tagged)
    }

    // MARK: Before anything is published

    @Test func `an automatic update waits for approval once it is built`() throws {
        let result = try sandbox.updateAutomatically(isApproved: false)
        #expect(result.succeeded && sandbox.isBuilt, "\(result)")
        #expect(try sandbox.draft().isEmpty && sandbox.releaseTag().isEmpty && sandbox.head() == head)
        #expect(!sandbox.isSwiftRipNotified)
    }

    @Test(arguments: ["no-environment", "no-reviewer"])
    func `nothing is tagged, built or published unless releases need approval`(fault: String) throws {
        try sandbox.turnOn(fault)
        let result = try sandbox.updateAutomatically()
        try expectStopped(result)
        #expect(try sandbox.sourceTag(.handbrake).isEmpty && !sandbox.isBuilt && sandbox.draft().isEmpty, "\(result)")
    }

    @Test func `publishing checks again that releases need approval`() throws {
        try sandbox.makeSourceTags()
        let prepared = try sandbox.update("prepare")
        #expect(prepared.succeeded, "\(prepared)")
        try sandbox.turnOn("no-reviewer")
        let result = try sandbox.update("publish")
        try expectStopped(result)
        #expect(try result.output.contains("reviewer's approval") && sandbox.draft().isEmpty && sandbox.releaseTag().isEmpty)
    }

    @Test(arguments: ["with an edited file", "with an edited file marked assume-unchanged", "with an edited file marked skip-worktree",
                      "with a new file", "with pins that are only staged", "with a commit of its own", "whose state cannot be read",
                      "behind the branch"])
    func `only the branch's latest commit is ever published`(checkout: String) throws {
        switch checkout {
        case "with an edited file":
            try place("Not committed", at: sandbox.work.appending(path: "README.md"))
        case "with an edited file marked assume-unchanged", "with an edited file marked skip-worktree":
            // Git's own status leaves these out.
            try git("update-index", "--\(checkout.split(separator: " ").last!)", "README.md", in: sandbox.work)
            try place("Not committed", at: sandbox.work.appending(path: "README.md"))
        case "with a new file":
            try place("Not committed", at: sandbox.work.appending(path: "Notes/Added.md"))
        case "with pins that are only staged":
            let pins = sandbox.work.appending(path: "Manifest/sources.json"), original = try text(of: pins)
            try place(original + "\n", at: pins)
            try git("add", "Manifest/sources.json", in: sandbox.work)
            try place(original, at: pins)
        case "whose state cannot be read":
            try sandbox.turnOn("fail-status")
        case "with a commit of its own":
            try git("commit", "--quiet", "--allow-empty", "-m", "Not reviewed", in: sandbox.work)
        default:
            let meanwhile = try git("commit-tree", "main^{tree}", "-p", "main", "-m", "Meanwhile", in: sandbox.origin)
            try git("update-ref", "refs/heads/main", meanwhile, in: sandbox.origin)
        }
        let latest = try sandbox.head(), staged = try git("write-tree", in: sandbox.work)
        let result = try sandbox.updateByHand()
        #expect(!result.succeeded && result.output.contains("Nothing was published"), "\(result)")
        #expect(try sandbox.head() == latest)
        #expect(try git("write-tree", in: sandbox.work) == staged, "what was staged still is")
        #expect(try sandbox.requests.isEmpty && sandbox.sourceTag(.handbrake).isEmpty && !sandbox.isBuilt, "it is refused before anything else")
    }

    @Test func `a branch that moved during the build stops before publishing`() throws {
        try sandbox.turnOn("move-main-during-build")
        let result = try sandbox.updateAutomatically()
        #expect(!result.succeeded && result.output.contains("Nothing was published"), "\(result)")
        #expect(try git("log", "-1", "--format=%s", "main", in: sandbox.origin) == "Meanwhile")
        #expect(sandbox.uploads == 0 && !sandbox.isSwiftRipNotified)
    }

    @Test(arguments: ["commit", "stage", "hide"])
    func `a checkout that changed during the build is not published`(change: String) throws {
        try sandbox.turnOn("\(change)-during-build")
        let result = try sandbox.updateByHand()
        try expectStopped(result)
        #expect(sandbox.isBuilt && result.output.contains("Nothing was published"), "\(result)")
        #expect(try sandbox.uploads == 0 && sandbox.draft().isEmpty && sandbox.releaseTag().isEmpty)

        // The automatic update publishes from a checkout that the build never had.
        let automatic = try sandbox.updateAutomatically()
        #expect(automatic.succeeded, "\(automatic)")
        let tagged = try sandbox.releaseTag()
        #expect(try git("diff", "--name-only", head, tagged, in: sandbox.origin)
                == "LIBRARY_LICENSES.md\nManifest/sources.json\nManifest/swiftrip-tools.json")
        #expect(try git("rev-parse", "\(tagged)^", in: sandbox.origin) == head)
    }

    @Test func `only the package and its library list are taken from a prepared folder`() throws {
        try sandbox.makeSourceTags()
        let prepared = try sandbox.update("prepare")
        #expect(prepared.succeeded, "\(prepared)")
        let folder = sandbox.work.appending(path: "PreparedToolUpdate")
        try place("Added by hand", at: folder.appending(path: "ReleaseNotes/\(release).md"))
        for name in ["sources.json", "swiftrip-tools.json"] {
            let file = folder.appending(path: "Manifest/\(name)"), original = try text(of: file)
            try place("{\n  \"note\": \"Added by hand\"," + original.dropFirst(), at: file)
        }
        let result = try sandbox.update("publish")
        #expect(result.succeeded, "\(result)")
        let manifest = try sandbox.file("Manifest/swiftrip-tools.json", at: sandbox.releaseTag())
        #expect(try !manifest.contains("Added by hand") && !sandbox.file("Manifest/sources.json", at: sandbox.releaseTag()).contains("Added by hand"))
        #expect(try sandbox.file("LIBRARY_LICENSES.md", at: sandbox.releaseTag()).contains("Stand-in terms"))
        let checksum = try #require(manifest.firstMatch(of: #/"sha256": "([0-9a-f]{64})"/#)?.1)
        #expect(sandbox.recorded("log").contains("SHA-256: `\(checksum)`") && !sandbox.recorded("log").contains("Added by hand"))
    }

    @Test(arguments: Tool.allCases, ["build", "publish"])
    func `a source tag that moves during an update stops it`(tool: Tool, job: String) throws {
        let result = try sandbox.updateAutomatically(beforeJob: { if $0 == job { try sandbox.moveSourceTag(tool) } })
        try expectStopped(result)
        #expect(result.output.contains("\(tool.name) source tag") && result.output.contains("does not name the expected commit"), "\(result)")
        #expect(try sandbox.isBuilt == (job == "publish") && sandbox.draft().isEmpty && sandbox.releaseTag().isEmpty)
    }

    @Test(arguments: Tool.allCases)
    func `a package built from other sources is not published`(tool: Tool) throws {
        try sandbox.makeSourceTags()
        let sources = try sandbox.sourceOptions()
        // The package and the tag agree, but not with the sources to publish.
        try sandbox.moveSourceTag(tool)
        let prepared = try sandbox.update("prepare")
        #expect(prepared.succeeded, "\(prepared)")
        let result = try sandbox.run(["publish"] + sources)
        try expectStopped(result)
        #expect(result.output.contains("The folder's \(tool.name) was built from"), "\(result)")
        #expect(try sandbox.draft().isEmpty && sandbox.releaseTag().isEmpty)
    }

    @Test func `a commit that takes the pins with something else is not published`() throws {
        try sandbox.turnOn("commit-during-checks")
        let result = try sandbox.updateAutomatically()
        try expectStopped(result)
        #expect(sandbox.isBuilt && result.output.contains("Nothing was published"), "\(result)")
        #expect(try sandbox.uploads == 0 && sandbox.draft().isEmpty && sandbox.releaseTag().isEmpty)
    }

    @Test(arguments: ["Manifest/swiftrip-tools.json", "Manifest/sources.json", "LIBRARY_LICENSES.md"])
    func `a pin that is staged while publishing stays staged, and nothing is published`(pin: String) throws {
        try place(pin, at: sandbox.fake.appending(path: "stage-during-checks"))
        let result = try sandbox.updateByHand()
        try expectStopped(result)
        #expect(sandbox.isBuilt && result.output.contains("Nothing was published"), "\(result)")
        #expect(try git("show", ":\(pin)", in: sandbox.work) == "Meanwhile")
        #expect(try git("diff", "--cached", "--name-only", head, in: sandbox.work) == pin)
        #expect(try git("rev-parse", "HEAD", in: sandbox.work) == head, "no commit is left in the checkout")
        #expect(try sandbox.uploads == 0 && sandbox.draft().isEmpty && sandbox.releaseTag().isEmpty)
    }

    @Test func `anything else that is staged while publishing stays staged, and out of the release`() throws {
        try place("README.md", at: sandbox.fake.appending(path: "stage-during-checks"))
        let result = try sandbox.updateByHand()
        #expect(result.succeeded, "\(result)")
        let tagged = try sandbox.releaseTag()
        #expect(try git("show", ":README.md", in: sandbox.work) == "Meanwhile")
        #expect(try git("diff", "--cached", "--name-only", tagged, in: sandbox.work) == "README.md")
        #expect(try git("rev-parse", "HEAD", in: sandbox.work) == tagged)
        #expect(try git("diff", "--name-only", head, tagged, in: sandbox.origin)
                == "LIBRARY_LICENSES.md\nManifest/sources.json\nManifest/swiftrip-tools.json")
    }

    @Test func `a longer ref that ends like the branch or tag is not mistaken for it`() throws {
        let other = try git("commit-tree", "main^{tree}", "-m", "Other", in: sandbox.origin)
        // Git lists these first.
        for ref in ["refs/heads/main", "refs/tags/\(release)"] {
            try git("update-ref", "refs/another/\(ref)", other, in: sandbox.origin)
        }
        let result = try sandbox.updateAutomatically()
        #expect(result.succeeded && sandbox.isSwiftRipNotified, "\(result)")
        #expect(try sandbox.releaseTag() == sandbox.head())
    }

    @Test func `a failed lookup is not treated as absence`() throws {
        try sandbox.turnOn("fail-lookup")
        let result = try sandbox.updateAutomatically()
        try expectStopped(result)
        #expect(sandbox.uploads == 0 && !sandbox.isBuilt, "\(result)")
    }

    @Test func `an existing release tag is never reused`() throws {
        try git("tag", release, "main", in: sandbox.origin)
        let result = try sandbox.updateAutomatically()
        try expectStopped(result)
        #expect(sandbox.uploads == 0 && !sandbox.isBuilt, "\(result)")
    }

    @Test(arguments: ["another package", "a manifest for another release", "sources for another release", "sources from another commit",
                      "a folder prepared from an earlier commit", "a folder prepared with uncommitted changes",
                      "a folder prepared with a new file", "a folder without its sources",
                      "a folder without its library list", "a library list for another HandBrake"])
    func `a prepared folder that disagrees with itself is not published`(problem: String) throws {
        try sandbox.makeSourceTags()
        let folder = sandbox.work.appending(path: "PreparedToolUpdate")
        let readme = sandbox.work.appending(path: "README.md"), original = try text(of: readme)
        let added = sandbox.work.appending(path: "Notes/Added.md")
        if problem == "a folder prepared with uncommitted changes" { try place("Not committed", at: readme) }
        if problem == "a folder prepared with a new file" { try place("Not committed", at: added) }
        let prepared = try sandbox.update("prepare")
        #expect(prepared.succeeded, "\(prepared)")
        switch problem {
        case "another package":
            try place("another package", at: folder.appending(path: "Packages/\(packageName)"))
        case "a manifest for another release":
            try place(text(of: sandbox.work.appending(path: "Manifest/swiftrip-tools.json")), at: folder.appending(path: "Manifest/swiftrip-tools.json"))
        case "sources for another release":
            try place(text(of: sandbox.work.appending(path: "Manifest/sources.json")), at: folder.appending(path: "Manifest/sources.json"))
        case "sources from another commit":
            let sources = folder.appending(path: "Manifest/sources.json")
            try place(text(of: sources).replacing(sandbox.sourceTag(.libdvdcss), with: String(repeating: "1", count: 40)), at: sources)
        case "a folder prepared from an earlier commit":
            try git("commit", "--quiet", "--allow-empty", "-m", "Later", in: sandbox.work)
            try git("push", "--quiet", "origin", "main", in: sandbox.work)
        case "a folder prepared with uncommitted changes":
            try place(original, at: readme)
        case "a folder prepared with a new file":
            try FileManager.default.removeItem(at: added)
        case "a folder without its library list":
            try FileManager.default.removeItem(at: folder.appending(path: "LIBRARY_LICENSES.md"))
        case "a library list for another HandBrake":
            try place(text(of: sandbox.work.appending(path: "LIBRARY_LICENSES.md")), at: folder.appending(path: "LIBRARY_LICENSES.md"))
        default:
            try FileManager.default.removeItem(at: folder.appending(path: "Manifest/sources.json"))
        }
        let latest = try sandbox.head(), requests = sandbox.requests
        let result = try sandbox.update("publish")
        #expect(try !result.succeeded && sandbox.head() == latest, "\(result)")
        #expect(sandbox.requests == requests, "it is refused before GitHub is asked anything")
    }

    // MARK: While publishing

    @Test func `a release that cannot be created changes nothing, and the next run succeeds`() throws {
        try sandbox.turnOn("fail-create")
        let result = try sandbox.updateAutomatically()
        try expectStopped(result)
        #expect(try sandbox.draft().isEmpty && sandbox.releaseTag().isEmpty)
        try sandbox.turnOff("fail-create")
        let retry = try sandbox.updateAutomatically()
        #expect(retry.succeeded && sandbox.isSwiftRipNotified, "\(retry)")
    }

    @Test(arguments: ["fail-upload", "lose-draft"])
    func `a draft that could not be finished is kept and reported`(fault: String) throws {
        try sandbox.turnOn(fault)
        try expectStopped(sandbox.updateAutomatically())
        let uploads = sandbox.uploads
        let retry = try sandbox.updateAutomatically()
        try expectStopped(retry)
        #expect(sandbox.uploads == uploads, "the next run uploads nothing")
        #expect(sandbox.requests.count { $0.contains("-F draft=true") } == 1, "a second draft is never made")
        #expect(try sandbox.draft() == "true" && sandbox.releaseTag().isEmpty)
        #expect(retry.output.contains("delete the draft release") && retry.output.contains("Release ID 101"), "\(retry)")
    }

    @Test(arguments: ["wrong-digest", "no-asset"])
    func `a draft that does not hold the package is never published`(fault: String) throws {
        try sandbox.turnOn(fault)
        try expectStopped(sandbox.updateAutomatically())
        #expect(try sandbox.releaseTag().isEmpty && sandbox.publications == 0)
    }

    @Test func `a second draft with the same tag name stops publication`() throws {
        try sandbox.turnOn("second-draft")
        let result = try sandbox.updateAutomatically()
        try expectStopped(result)
        #expect(sandbox.publications == 0 && sandbox.draft(202) == "true")
        #expect(result.output.contains("Release ID 101") && result.output.contains("Release ID 202"), "\(result)")
    }

    @Test func `a tag that appears after the last check blocks publication`() throws {
        try sandbox.turnOn("late-tag")
        try expectStopped(sandbox.updateAutomatically())
        #expect(try sandbox.releaseTag() == head && sandbox.draft() == "true")
    }

    @Test func `another published release for the tag is not mistaken for this one`() throws {
        try sandbox.turnOn("rival-publishes")
        let result = try sandbox.updateAutomatically()
        try expectStopped(result)
        #expect(result.output.contains("This run created release ID 101"), "\(result)")
    }

    @Test(arguments: ["lose-upload", "lose-tag", "lose-response", "lose-push"])
    func `a request whose answer is lost is recognized, and the update completes`(fault: String) throws {
        try sandbox.turnOn(fault)
        let result = try sandbox.updateAutomatically()
        #expect(result.succeeded && sandbox.isSwiftRipNotified, "\(result)")
        #expect(try sandbox.releaseTag() == sandbox.head())
    }

    @Test func `a failed publish keeps the pins off the branch`() throws {
        try sandbox.turnOn("fail-publish")
        try expectStopped(sandbox.updateAutomatically())
        let tagged = try sandbox.releaseTag()
        let retry = try sandbox.updateAutomatically()
        try expectStopped(retry)
        #expect(try !tagged.isEmpty && sandbox.releaseTag() == tagged && sandbox.draft() == "true")
        #expect(retry.output.contains("publish that draft"), "\(retry)")
    }

    // MARK: After publishing

    @Test(arguments: ["fail-dispatch", "receiver-off"])
    func `a notice SwiftRip did not get is reported, and can be sent again`(fault: String) throws {
        try sandbox.turnOn(fault)
        let result = try sandbox.updateAutomatically()
        #expect(!result.succeeded && !sandbox.isSwiftRipNotified, "\(result)")
        #expect(result.output.contains("notify-swiftrip --release \(release)"), "\(result)")
        #expect(try sandbox.draft() == "false" && sandbox.releaseTag() == sandbox.head(), "the release itself is finished")

        try sandbox.turnOff(fault)
        let again = try sandbox.run("notify-swiftrip", "--release", release, in: sandbox.freshCheckout())
        #expect(again.succeeded, "\(again)")
        try expectNotice()
    }

    /// Tags a commit that holds these pins and this package's name, and makes the tag a
    /// published release.
    func publishEarlier(_ name: String, holding packageVersion: String) throws {
        let manifest = sandbox.work.appending(path: "Manifest/swiftrip-tools.json")
        try place(text(of: manifest).replacing(/"version": "[^"]*"/, with: "\"version\": \"\(packageVersion)\""), at: manifest)
        try commitAll("Release \(name)", in: sandbox.work)
        try git("push", "--quiet", "origin", "HEAD:refs/tags/\(name)", in: sandbox.work)
        try sandbox.addPublishedRelease(name)
    }

    @Test func `a release for an earlier minimum macOS can be announced again`() throws {
        try sandbox.makeSourceTags()
        try sandbox.pin()
        let earlier = "handbrake-99.0.0-libdvdcss-9.9.9-macos-26.0"
        try publishEarlier(earlier, holding: earlier)
        let result = try sandbox.run("notify-swiftrip", "--release", earlier, in: sandbox.freshCheckout())
        #expect(result.succeeded, "\(result)")
        try expectNotice(of: earlier)
    }

    @Test(arguments: ["whose manifest names", "that pins the sources of", "does not name the expected commit"])
    func `a release is not announced unless its tagged commit and the source tags are about it`(report: String) throws {
        try sandbox.makeSourceTags()
        switch report {
        case "that pins the sources of": break // The commit still has this repository's own pins.
        case "does not name the expected commit": try sandbox.pin(libdvdcss: String(repeating: "1", count: 40))
        default: try sandbox.pin()
        }
        try publishEarlier(release, holding: report == "whose manifest names" ? "handbrake-99.0.0-libdvdcss-9.9.9-macos-26.0" : release)
        let result = try sandbox.run("notify-swiftrip", "--release", release, in: sandbox.freshCheckout())
        #expect(!result.succeeded && !sandbox.isSwiftRipNotified && result.output.contains(report), "\(result)")
    }

    @Test func `SwiftRip is never told about a release that is not public`() throws {
        try sandbox.turnOn("fail-publish")
        try expectStopped(sandbox.updateAutomatically())
        let result = try sandbox.run("notify-swiftrip", "--release", release)
        #expect(!result.succeeded && !sandbox.isSwiftRipNotified, "\(result)")
    }

    @Test func `a branch that changes during publication is left for a person`() throws {
        try sandbox.turnOn("move-main")
        let result = try sandbox.updateAutomatically()
        #expect(!result.succeeded && !sandbox.isSwiftRipNotified, "\(result)")
        #expect(try git("log", "-1", "--format=%s", "main", in: sandbox.origin) == "Raise the minimum macOS")
        #expect(try sandbox.draft() == "false" && !sandbox.releaseTag().isEmpty && sandbox.releaseTag() != sandbox.head())
    }
}
