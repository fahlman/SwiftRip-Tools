import Foundation
import Testing
@testable import ToolScripts

/// The list of the libraries in HandBrakeCLI, made from small stand-in archives: what it
/// says, and that it stops when a person has to look.
final class LibraryListTests {
    let source = FileManager.default.temporaryDirectory.appending(path: "swiftrip-tools-libraries-\(UUID().uuidString)")
    let commit = String(repeating: "1", count: 40)

    deinit { try? FileManager.default.removeItem(at: source) }

    func archive(_ name: String) -> URL { source.appending(path: "download/\(name)") }

    /// Adds a library, as if a build had downloaded it.
    func add(_ folder: String, archive name: String, holding files: [String: String]) throws {
        try place("""
            \(folder.uppercased()).FETCH.url    = https://example.com/copies/\(name)
            \(folder.uppercased()).FETCH.url   += https://example.com/original/\(name)
            """, at: source.appending(path: "contrib/\(folder)/module.defs"))
        try makeArchive(of: files, at: archive(name))
    }

    func list() throws -> String {
        let context = Context(root: source, environment: testEnvironment, output: .nullDevice, errors: .nullDevice,
                              repositories: SourceRepositories(), wait: { _ in })
        return try context.libraryList(of: PinnedSource(version: #require(ReleaseVersion("99.0")), commit: commit), builtIn: source)
    }

    /// Why no list was made, or nothing if one was.
    func refusal() -> String {
        do {
            _ = try list()
            return ""
        } catch {
            return "\(error)"
        }
    }

    @Test func `the list is of what was built`() throws {
        try add("x264", archive: "x264-snapshot-20250729-3222.tar.gz", holding: ["COPYING": "Shared terms\r\nLine two\n"])
        try add("libdvdnav", archive: "libdvdnav-v7.0.0.tar.gz", holding: ["COPYING": "Shared terms\nLine two\n"])
        try add("libjpeg-turbo", archive: "libjpeg-turbo-3.1.3.tar.gz", holding: ["LICENSE.md": "Turbo terms", "README.ijg": "Group terms"])
        // HandBrake can download this one, but this build didn't.
        try place("ZLIB.FETCH.url = https://example.com/zlib-1.3.tar.gz\n", at: source.appending(path: "contrib/zlib/module.defs"))
        let list = try list()
        for text in try ["HandBrakeCLI 99.0", commit, "| libdvdnav | 7.0.0 | GPL-2.0-or-later |", "| x264 | snapshot-20250729-3222 |",
                         "<https://example.com/copies/libdvdnav-v7.0.0.tar.gz>", "Turbo terms", "Group terms",
                         "based in part on the work of the Independent JPEG Group", "`COPYING` is the same text as libdvdnav's `COPYING`, above.",
                         sha256(of: archive("libdvdnav-v7.0.0.tar.gz"))] {
            #expect(list.contains(text), "\(text)")
        }
        #expect(list.components(separatedBy: "Shared terms").count == 2, "the same text is printed once")
        #expect(!list.contains("zlib"), "a library that wasn't built isn't listed")
    }

    @Test func `one run names everything that needs a person`() throws {
        try makeFolder(source.appending(path: "contrib"))
        #expect(refusal().contains("Build HandBrake first"))
        try add("newlib", archive: "newlib-1.0.tar.gz", holding: ["COPYING": "New terms"])
        try add("libogg", archive: "libogg-1.3.6.tar.gz", holding: ["LICENSE": "Moved terms"])
        try place("stray", at: archive("stray-1.0.tar.gz"))
        let reason = refusal()
        #expect(reason.contains("newlib") && reason.contains("its license isn't recorded"), "\(reason)")
        #expect(reason.contains("no longer holds the license file COPYING"), "\(reason)")
        #expect(reason.contains("downloads stray-1.0.tar.gz"), "\(reason)")
    }
}
