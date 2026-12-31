import Foundation
import Testing
@testable import ToolScripts

struct PrepareTests {
    let sandbox: Sandbox

    init() throws {
        sandbox = try Sandbox()
        try sandbox.makeSourceTags()
    }

    /// Prepares the pinned versions.
    func prepare(into folder: String? = nil, changing change: (inout Context) -> Void = { _ in }) throws -> Outcome {
        if let folder { try sandbox.run("prepare", "--output-dir", folder, changing: change) } else { try sandbox.run("prepare", changing: change) }
    }

    @Test func `a prepared folder holds everything a release needs`() throws {
        let pins = try text(of: sandbox.work.appending(path: "Manifest/sources.json"))
        let requests = sandbox.requests
        let result = try sandbox.update("prepare")
        #expect(result.succeeded, "\(result)")
        let folder = sandbox.work.appending(path: "PreparedToolUpdate")
        let files = try runTool(["find", ".", "-type", "f"], in: folder).output.split(separator: "\n").sorted()
        #expect(files == [
            "./LIBRARY_LICENSES.md", "./Manifest/sources.json", "./Manifest/swiftrip-tools.json", "./Packages/\(packageName)", "./Packages/\(packageName).sha256",
            "./ReleaseNotes/\(release).md", "./manifest.diff", "./summary.md", "./tools-revision.txt",
        ])
        let check = try runTool(["shasum", "-a", "256", "-c", "\(packageName).sha256"], in: folder.appending(path: "Packages"))
        #expect(check.succeeded, "\(check)")
        let manifest = try PackageManifest(contentsOf: folder.appending(path: "Manifest/swiftrip-tools.json"))
        #expect(manifest.url == "https://github.com/fahlman/SwiftRip-Tools/releases/download/\(release)/\(packageName)")
        let revision = try git("rev-parse", "HEAD", in: sandbox.work)
        #expect(try text(of: folder.appending(path: "tools-revision.txt")) == revision + "\n")
        #expect(try text(of: folder.appending(path: "manifest.diff")).contains("+  \"version\": \"\(release)\""))
        let notes = try text(of: folder.appending(path: "ReleaseNotes/\(release).md"))
        #expect(try notes.contains(manifest.sha256) && notes.contains(sandbox.sourceTag(.handbrake)) && notes.contains(sandbox.sourceTag(.libdvdcss)))
        #expect(try text(of: folder.appending(path: "LIBRARY_LICENSES.md")).contains(sandbox.sourceTag(.handbrake)))
        #expect(try text(of: sandbox.work.appending(path: "Manifest/sources.json")) == pins, "preparing changes no pins")
        #expect(sandbox.requests == requests, "preparing asks GitHub for nothing")
    }

    @Test func `preparing never replaces a folder it did not make`() throws {
        try sandbox.pin()
        try sandbox.turnOn("fail-build")
        let letter = sandbox.root.appending(path: "Documents/letter.txt")
        try place("letter", at: letter)
        let refused = try prepare(into: letter.deletingLastPathComponent().path)
        #expect(!refused.succeeded && refused.output.contains("already exists"), "\(refused)")
        #expect(try text(of: letter) == "letter")

        // A folder that appears while the tags are looked up is somebody else's too.
        let late = sandbox.root.appending(path: "Late/letter.txt")
        try place(late.path, at: sandbox.fake.appending(path: "late-file"))
        let interrupted = try prepare(into: late.deletingLastPathComponent().path)
        #expect(!interrupted.succeeded && interrupted.output.contains("could not be made"), "\(interrupted)")
        #expect(try text(of: late) == "letter" && !sandbox.isBuilt)
        try sandbox.turnOff("late-file")

        // It makes a new folder and its parent, and reaches the build.
        let fresh = try prepare(into: sandbox.root.appending(path: "New/Output").path)
        #expect(sandbox.recorded("builds") == "libdvdcss\n", "\(fresh)")

        // Its own folder is replaced, however it is named.
        for folder in [nil, "PreparedToolUpdate", sandbox.work.appending(path: "PreparedToolUpdate").path] {
            let earlier = sandbox.work.appending(path: "PreparedToolUpdate/earlier.txt")
            try place("earlier", at: earlier)
            let replaced = try prepare(into: folder)
            #expect(replaced.output.contains("Building libdvdcss") && !isPresent(earlier), "\(replaced)")
        }
    }

    @Test(arguments: Tool.allCases, ["does not name the expected commit", "source tag does not exist", "Could not look up the"])
    func `preparing stops at a source tag it cannot trust`(tool: Tool, report: String) throws {
        try sandbox.pin()
        let nowhere = sandbox.root.appending(path: "nowhere").path
        var change: (inout Context) -> Void = { _ in }
        switch report {
        case "does not name the expected commit":
            let wrong = String(repeating: "1", count: 40)
            try tool == .handbrake ? sandbox.pin(handbrake: wrong) : sandbox.pin(libdvdcss: wrong)
        case "source tag does not exist":
            let tag = tool == .handbrake ? "swiftrip-handbrake-99.0.0" : "swiftrip-libdvdcss-9.9.9"
            try git("tag", "--delete", tag, in: sandbox.swiftRip(tool))
        default:
            change = { tool == .handbrake ? ($0.repositories.handbrake.swiftRip = nowhere) : ($0.repositories.libdvdcss.swiftRip = nowhere) }
        }
        let result = try prepare(changing: change)
        #expect(!result.succeeded && !sandbox.isBuilt, "\(result)")
        for other in ["does not name the expected commit", "source tag does not exist", "Could not look up the"] {
            #expect(result.output.contains(other) == (other == report), "\(result)")
        }
        #expect(result.output.contains("\(tool.name) source tag"), "\(result)")
        #expect(!isPresent(sandbox.work.appending(path: "PreparedToolUpdate")))
    }

    @Test(arguments: Tool.allCases)
    func `a pinned version is prepared only from its pinned commit`(tool: Tool) throws {
        try sandbox.pin()
        let option = "--\(tool.name.lowercased())-commit"
        let same = try sandbox.run("prepare", option, sandbox.sourceTag(tool))
        #expect(same.succeeded, "\(same)")
        let builds = sandbox.recorded("builds")
        try sandbox.moveSourceTag(tool)
        let moved = try sandbox.run("prepare", option, sandbox.sourceTag(tool))
        #expect(!moved.succeeded && moved.output.contains("is pinned at") && sandbox.recorded("builds") == builds, "\(moved)")
    }

    @Test(arguments: Tool.allCases)
    func `a build uses only the pinned source, and leaves any other copy alone`(tool: Tool) throws {
        try sandbox.pin()
        // Builds used to keep their copies here, so one may hold someone's work.
        let earlier = sandbox.work.appending(path: "Source/\(tool.name)-\(tool == .handbrake ? "99.0.0" : "9.9.9")-swiftrip/meson.build")
        try place("changed by hand", at: earlier)

        let source = sandbox.work.appending(path: "Build/\(tool.name.lowercased())/source")
        for _ in 1...2 {
            let result = try sandbox.run("build", "--only", tool.name)
            #expect(result.succeeded && !isPresent(source), "\(result)")
        }
        // Each build recorded its source's commit, and any file that is not in it.
        let used = try "\(sandbox.sourceTag(tool))\n"
        #expect(sandbox.recorded("sources") == used + used)
        // Each took its source's date for its own, so the date never makes two builds differ.
        let date = try git("log", "-1", "--format=%ct", sandbox.sourceTag(tool), in: sandbox.swiftRip(tool))
        #expect(!date.isEmpty && sandbox.recorded("build-dates") == "\(date)\n\(date)\n")

        // A copy where the build puts its own, with an edit that Git is told to skip.
        for copy in ["checkout", "linked worktree", "plain folder"] {
            let pinned = tool == .handbrake ? handBrakePatchPath : "meson.build"
            switch copy {
            case "checkout": try git("clone", "--quiet", sandbox.swiftRip(tool).path, source.path, in: sandbox.root)
            case "linked worktree": try git("worktree", "add", "--quiet", "--detach", source.path, in: sandbox.swiftRip(tool))
            default: break
            }
            if copy != "plain folder" { try git("update-index", "--assume-unchanged", pinned, in: source) }
            let edited = [pinned, "download/archive.tar.gz"].map { source.appending(path: $0) }
            for file in edited { try place("changed by hand", at: file) }
            let result = try sandbox.run("build", "--only", tool.name)
            #expect(!result.succeeded && result.output.contains("is already there"), "\(copy): \(result)")
            for file in edited { #expect(try text(of: file) == "changed by hand", "\(copy): \(result)") }
            try FileManager.default.moveItem(at: source, to: sandbox.root.appending(path: "moved \(copy)"))
        }
        #expect(sandbox.recorded("sources") == used + used)
        #expect(try text(of: earlier) == "changed by hand")
    }

    @Test func `a build of the pinned HandBrake must match the list of its libraries`() throws {
        try sandbox.pin()
        #expect(try sandbox.run("build", "--only", "HandBrake").succeeded)
        let list = sandbox.work.appending(path: "LIBRARY_LICENSES.md")
        try place(text(of: list).replacing("Stand-in terms", with: "Other terms"), at: list)
        let result = try sandbox.run("build", "--only", "HandBrake")
        #expect(!result.succeeded && result.output.contains("doesn't match the libraries in this build"), "\(result)")
        let written = try text(of: sandbox.work.appending(path: "Build/handbrake/LIBRARY_LICENSES.md"))
        #expect(written.contains("Stand-in terms"), "the right list is kept")
    }

    @Test func `a source tag that moved is not built`() throws {
        try sandbox.pin(libdvdcss: String(repeating: "1", count: 40))
        let result = try sandbox.run("build", "--only", "libdvdcss")
        #expect(!result.succeeded && !sandbox.isBuilt && result.output.contains("not at the pinned"), "\(result)")
    }
}
