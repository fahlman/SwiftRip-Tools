import Foundation
import Testing
@testable import ToolScripts

/// The finished tools: checking, packaging and restoring them.
struct ToolTests {
    let sandbox: Sandbox
    let artifacts: URL
    let handBrakeCLI: URL

    init() throws {
        sandbox = try Sandbox()
        artifacts = sandbox.work.appending(path: "Artifacts/macos-arm64")
        handBrakeCLI = artifacts.appending(path: "HandBrakeCLI")
        try makeFolder(artifacts)
        for name in ["HandBrakeCLI", "libdvdcss.2.dylib"] {
            try FileManager.default.copyItem(at: standIns.get().appending(path: name), to: artifacts.appending(path: name))
        }
    }

    // MARK: Checking

    @Test(arguments: [
        (["arm64"], ["arm64"], nil),
        (["x86_64"], ["arm64"], "HandBrakeCLI"),
        (["arm64"], ["x86_64"], "libdvdcss.2.dylib"),
        (["arm64", "x86_64"], ["arm64"], "HandBrakeCLI"),
        (["arm64"], ["arm64", "x86_64"], "libdvdcss.2.dylib"),
    ] as [([String], [String], String?)])
    func `each tool is judged by its own slices, not by its folder's name`(handbrake: [String], libdvdcss: [String], refused: String?) throws {
        try compileHandBrakeCLI(in: artifacts, slices: handbrake)
        try compileLibdvdcss(in: artifacts, slices: libdvdcss)
        let result = try sandbox.run("verify")
        #expect(result.succeeded == (refused == nil), "\(result)")
        if let refused { #expect(result.output.contains("ERROR: \(refused) must be arm64 only"), "\(result)") }
    }

    /// A library the build machine has and a user's Mac does not. Neither a binary's own name
    /// nor a path that only starts in a macOS folder makes it one macOS provides.
    @Test(arguments: ["/Users/builder/lib/libextra.dylib", "@rpath/libextra.dylib", "/opt/homebrew/lib/libextra.dylib",
                      "@rpath/HandBrakeCLI", "/usr/lib/../../Users/builder/lib/libextra.dylib"])
    func `a tool that loads a library macOS does not provide is refused`(library: String) throws {
        let extra = sandbox.root.appending(path: "libextra.dylib")
        try compile("int extra(void) { return 0; }", to: extra, options: ["-dynamiclib", "-install_name", library])
        let link = ["-Wl,-needed_library,\(extra.path)"]
        try compileHandBrakeCLI(in: artifacts, options: link)
        let first = try sandbox.run("verify")
        #expect(!first.succeeded && first.output.contains("ERROR: HandBrakeCLI loads libraries") && first.output.contains(library), "\(first)")
        try compileHandBrakeCLI(in: artifacts)
        try compileLibdvdcss(in: artifacts, options: link)
        let second = try sandbox.run("verify")
        #expect(!second.succeeded && second.output.contains("ERROR: libdvdcss.2.dylib loads libraries") && second.output.contains(library), "\(second)")
    }

    @Test func `HandBrakeCLI must look for libdvdcss in the app alone`() throws {
        for (library, reason) in [
            ("/usr/local/lib/libdvdcss.2.dylib", "does not name the app's libdvdcss"),
            ("elsewhere", "does not name the app's libdvdcss"),
            ("@executable_path/../Frameworks/libdvdcss.2.dylib /usr/local/lib/libdvdcss.2.dylib", "still names a libdvdcss outside the app"),
        ] {
            try compileHandBrakeCLI(in: artifacts, library: library)
            let result = try sandbox.run("verify")
            #expect(!result.succeeded && result.output.contains(reason), "\(library): \(result)")
        }
    }

    @Test func `a missing or extra file is refused`() throws {
        #expect(try sandbox.run("verify").succeeded)
        let extra = artifacts.appending(path: "extra.txt")
        try place("extra", at: extra)
        let crowded = try sandbox.run("verify")
        #expect(!crowded.succeeded && crowded.output.contains("Unexpected files with the tools: extra.txt"), "\(crowded)")
        try FileManager.default.removeItem(at: extra)
        for name in ["HandBrakeCLI", "libdvdcss.2.dylib"] {
            let file = artifacts.appending(path: name), aside = sandbox.root.appending(path: name)
            try FileManager.default.moveItem(at: file, to: aside)
            let result = try sandbox.run("verify")
            #expect(!result.succeeded && result.output.contains("Missing tool"), "\(result)")
            try FileManager.default.moveItem(at: aside, to: file)
        }
    }

    // MARK: Packaging

    @Test func `the same tools always make the same package`() throws {
        try sandbox.makeSourceTags()
        try sandbox.pin()
        // Stands in for a gzip that a developer has installed.
        try place("#!/bin/zsh\nexit 1", at: sandbox.fake.appending(path: "gzip"), executable: true)
        let package = sandbox.work.appending(path: "Packages/\(packageName)")
        func makePackage(builtAt seconds: TimeInterval, permissions: Int) throws -> Data {
            for name in ["HandBrakeCLI", "libdvdcss.2.dylib"] {
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds), .posixPermissions: permissions],
                                                      ofItemAtPath: artifacts.appending(path: name).path)
            }
            let result = try sandbox.run("package")
            #expect(result.succeeded, "\(result)")
            return try Data(contentsOf: package)
        }
        #expect(try makePackage(builtAt: 1_600_000_000.5, permissions: 0o755) == makePackage(builtAt: 1_700_000_000, permissions: 0o700))

        let listing = try runTool(["tar", "-tvf", package.path], in: sandbox.root).output.split(separator: "\n").map { $0.split(separator: " ") }
        #expect(listing.map { "\($0[0]) \($0[2]) \($0[3])" } == ["-rwxr-xr-x root wheel", "-rwxr-xr-x root wheel"])
        #expect(listing.map(\.last) == ["macos-arm64/HandBrakeCLI", "macos-arm64/libdvdcss.2.dylib"])
        let unpacked = sandbox.root.appending(path: "unpacked")
        try makeFolder(unpacked)
        #expect(try runTool(["tar", "-xzf", package.path, "-C", unpacked.path], in: sandbox.root).succeeded)
        #expect(FileManager.default.contentsEqual(atPath: unpacked.appending(path: "macos-arm64").path, andPath: artifacts.path))
    }

    // MARK: Restoring

    /// Makes a package of the tools in `folder`, and pins it. Returns the package.
    func pinPackage(_ name: String, of folder: URL) throws -> URL {
        let package = sandbox.root.appending(path: "\(name).tar.gz")
        let contents = sandbox.root.appending(path: "\(name)/macos-arm64")
        try makeFolder(contents.deletingLastPathComponent())
        try FileManager.default.copyItem(at: folder, to: contents)
        let tar = try runTool(["tar", "-czf", package.path, "-C", contents.deletingLastPathComponent().path, "macos-arm64"], in: sandbox.root)
        try #require(tar.succeeded, "\(tar)")
        try place("""
            {"version": "\(name)", "artifactName": "\(name).tar.gz", "url": "https://example.invalid/\(name).tar.gz", "sha256": "\(sha256(of: package))"}
            """, at: sandbox.work.appending(path: "Manifest/swiftrip-tools.json"))
        return package
    }

    /// What `curl` does with the file it is asked for, which is "$2" there.
    func download(_ script: String) throws {
        try place("#!/bin/zsh\nwhile [[ $1 != -o ]]; do shift; done\n\(script)", at: sandbox.fake.appending(path: "curl"), executable: true)
    }

    /// Runs a command, and checks which tools are left, whether it built any, and that it
    /// left nothing else behind.
    func restore(_ command: String, succeeds: Bool, leaves contents: Data, builds: Bool = false, _ location: SourceLocation = #_sourceLocation) throws {
        try? sandbox.turnOff("builds")
        let result = try sandbox.run(command)
        #expect(result.succeeded == succeeds, "\(result)", sourceLocation: location)
        #expect(sandbox.isBuilt == builds, "\(result)", sourceLocation: location)
        #expect(try Data(contentsOf: handBrakeCLI) == contents, "\(result)", sourceLocation: location)
        #expect(try FileManager.default.contentsOfDirectory(atPath: artifacts.deletingLastPathComponent().path) == ["macos-arm64"], sourceLocation: location)
    }

    @Test func `restoring the tools never loses or replaces them with the wrong ones`() throws {
        try sandbox.makeSourceTags()
        try sandbox.pin()
        let new = try Data(contentsOf: handBrakeCLI), old = Data("old".utf8)
        let newTools = sandbox.root.appending(path: "new-tools")
        try FileManager.default.copyItem(at: artifacts, to: newTools)
        // Artifacts of an older package.
        try old.write(to: handBrakeCLI)

        // This package's checksum is right, but the tools in it are not.
        let unusable = try pinPackage("unusable", of: artifacts)
        try download("cp '\(unusable.path)' \"$2\"")
        try restore("bootstrap", succeeds: false, leaves: old)

        let package = try pinPackage("pinned", of: newTools)
        try download("print wrong > \"$2\"")
        try restore("bootstrap", succeeds: false, leaves: old)
        try download("head -c 20 '\(package.path)' > \"$2\"\nexit 18")
        try restore("fetch", succeeds: false, leaves: old)
        try restore("bootstrap", succeeds: true, leaves: new, builds: true)

        // A download that is cut off once is tried again.
        try old.write(to: handBrakeCLI)
        try download("""
            if [[ ! -f "$FAKE/tried" ]]; then print half > "$2"; print > "$FAKE/tried"; exit 18; fi
            cp '\(package.path)' "$2"
            """)
        try restore("bootstrap", succeeds: true, leaves: new)
        // The package is not downloaded again.
        try download("exit 1")
        try old.write(to: handBrakeCLI)
        try restore("fetch", succeeds: true, leaves: new)

        let local = sandbox.work.appending(path: "Packages/pinned.tar.gz")
        try place("suspect", at: local)
        try restore("bootstrap", succeeds: false, leaves: new)
        #expect(try text(of: local) == "suspect")
    }

    /// HandBrake is built second, so the new libdvdcss is ready by the time it fails.
    @Test(arguments: ["fail-handbrake", "wrong-handbrake"])
    func `a failed build leaves both earlier tools alone`(fault: String) throws {
        try sandbox.makeSourceTags()
        try sandbox.pin()
        let old = Data("old".utf8), libdvdcss = artifacts.appending(path: "libdvdcss.2.dylib")
        for file in [handBrakeCLI, libdvdcss] { try old.write(to: file) }
        try sandbox.turnOn(fault)
        try restore("build", succeeds: false, leaves: old, builds: true)
        #expect(sandbox.recorded("builds") == "libdvdcss\nHandBrake\n")
        #expect(try Data(contentsOf: libdvdcss) == old)

        try sandbox.turnOff(fault)
        let new = try Data(contentsOf: standIns.get().appending(path: "HandBrakeCLI"))
        try restore("build", succeeds: true, leaves: new, builds: true)
        #expect(try Data(contentsOf: libdvdcss) != old)
    }

    @Test func `the next run puts back tools that a killed run set aside`() throws {
        // It was killed after it moved the earlier tools away, before the new ones took their place.
        let tools = try Data(contentsOf: handBrakeCLI), replacing = artifacts.deletingLastPathComponent().appending(path: "replacing")
        try makeFolder(replacing)
        try FileManager.default.moveItem(at: artifacts, to: replacing.appending(path: "previous"))
        try place("half", at: replacing.appending(path: "macos-arm64/HandBrakeCLI"))
        try restore("fetch", succeeds: false, leaves: tools)
    }

    @Test func `forcing a build uses no package`() throws {
        try sandbox.makeSourceTags()
        try sandbox.pin()
        let result = try sandbox.run("bootstrap", "--force")
        #expect(result.succeeded, "\(result)")
        #expect(sandbox.recorded("builds") == "libdvdcss\nHandBrake\n")
        #expect(!isPresent(sandbox.work.appending(path: "Packages")))
    }
}
