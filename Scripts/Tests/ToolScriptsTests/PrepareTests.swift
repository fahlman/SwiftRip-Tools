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
            "./Manifest/sources.json", "./Manifest/swiftrip-tools.json", "./Packages/\(packageName)", "./Packages/\(packageName).sha256",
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

    @Test(arguments: Tool.allCases, ["does not match the pinned commit", "source tag does not exist", "Could not look up the"])
    func `preparing stops at a source tag it cannot trust`(tool: Tool, report: String) throws {
        try sandbox.pin()
        let nowhere = sandbox.root.appending(path: "nowhere").path
        var change: (inout Context) -> Void = { _ in }
        switch report {
        case "does not match the pinned commit":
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
        for other in ["does not match the pinned commit", "source tag does not exist", "Could not look up the"] {
            #expect(result.output.contains(other) == (other == report), "\(result)")
        }
        #expect(result.output.contains("\(tool.name) source tag"), "\(result)")
        #expect(!isPresent(sandbox.work.appending(path: "PreparedToolUpdate")))
    }

    @Test(arguments: Tool.allCases)
    func `a build uses only the pinned source, whatever an earlier copy holds`(tool: Tool) throws {
        try sandbox.pin()
        // Builds used to keep their copies here, so one may hold someone's work.
        let earlier = sandbox.work.appending(path: "Source/\(tool.name)-\(tool == .handbrake ? "99.0.0" : "9.9.9")-swiftrip/meson.build")
        try place("changed by hand", at: earlier)

        let source = sandbox.work.appending(path: "Build/\(tool.name.lowercased())/source")
        let pinned = tool == .handbrake ? handBrakePatchPath : "meson.build"
        let added = ["download/archive.tar.gz", "contrib/libdvdread/A99-added.patch"]
        for round in 1...3 {
            let result = try sandbox.run("build", "--only", tool.name)
            #expect(result.succeeded && sandbox.isBuilt, "\(result)")
            #expect(try git("rev-parse", "HEAD", in: source) == sandbox.sourceTag(tool))
            #expect(try !text(of: source.appending(path: pinned)).contains("changed by hand"))
            for path in added { #expect(!isPresent(source.appending(path: path))) }
            // First, changes that Git does not report: a marked file and ignored ones. The commit
            // waits a turn, since a build that noticed it would start over and pass.
            if round == 1 {
                try git("update-index", "--assume-unchanged", pinned, in: source)
                try place("*", at: source.appending(path: ".git/info/exclude"))
                for path in added + [pinned] { try place("changed by hand", at: source.appending(path: path)) }
            } else {
                try git("commit", "--quiet", "--allow-empty", "-m", "Made by hand", in: source)
            }
            #expect(try git("status", "--porcelain", in: source).isEmpty)
        }
        #expect(try text(of: earlier) == "changed by hand")
    }

    @Test func `a source tag that moved is not built`() throws {
        try sandbox.pin(libdvdcss: String(repeating: "1", count: 40))
        let result = try sandbox.run("build", "--only", "libdvdcss")
        #expect(!result.succeeded && !sandbox.isBuilt && result.output.contains("not at the pinned"), "\(result)")
    }
}
