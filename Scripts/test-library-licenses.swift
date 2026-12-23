// Tests write-library-licenses.swift on small stand-in archives: what it lists, and that
// it stops when a person has to look.
//
// Run: swift -swift-version 6 Scripts/test-library-licenses.swift

import Foundation

let writer = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "write-library-licenses.swift")
let root = FileManager.default.temporaryDirectory.appending(path: "library-licenses-test-\(UUID().uuidString)")
let source = root.appending(path: "source")
let output = root.appending(path: "LIBRARY_LICENSES.md")

func run(_ arguments: String...) throws -> (status: Int32, output: String) {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = arguments
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

func expect(_ condition: Bool, _ message: String, _ output: String) {
    guard !condition else { return }
    print("FAIL: \(message)\n\(output)")
    exit(1)
}

func write(_ text: String, to file: URL) throws {
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
}

/// Adds a library to the stand-in source, as if a build had downloaded it.
func add(_ folder: String, archive: String, holding files: [String: String]) throws {
    try write("""
        \(folder.uppercased()).FETCH.url    = https://example.com/copies/\(archive)
        \(folder.uppercased()).FETCH.url   += https://example.com/original/\(archive)
        """, to: source.appending(path: "contrib/\(folder)/module.defs"))
    let unpacked = root.appending(path: "unpacked/\(archive)")
    for (path, text) in files { try write(text, to: unpacked.appending(path: "top/\(path)")) }
    let made = try run("/usr/bin/tar", "-czf", source.appending(path: "download/\(archive)").path, "-C", unpacked.path, "top")
    expect(made.status == 0, "a stand-in archive can be made", made.output)
}

func writeList() throws -> (status: Int32, output: String) {
    try run("swift", "-swift-version", "6", writer.path, source.path, "99.0", output.path)
}

defer { try? FileManager.default.removeItem(at: root) }
try FileManager.default.createDirectory(at: source.appending(path: "download"), withIntermediateDirectories: true)
let made = try run("git", "-C", source.path, "init", "--quiet")
expect(made.status == 0, "a stand-in source can be made", made.output)
let committed = try run("git", "-C", source.path, "-c", "user.name=Test", "-c", "user.email=test@example.com",
                        "commit", "--quiet", "--allow-empty", "-m", "Source")
expect(committed.status == 0, "the stand-in source has a commit", committed.output)

let nothing = try writeList()
expect(nothing.status != 0 && nothing.output.contains("Build HandBrake first"), "it stops before a build", nothing.output)

try add("x264", archive: "x264-snapshot-20250729-3222.tar.gz", holding: ["COPYING": "Shared terms\r\nLine two\n"])
try add("libdvdnav", archive: "libdvdnav-v7.0.0.tar.gz", holding: ["COPYING": "Shared terms\nLine two\n"])
try add("libjpeg-turbo", archive: "libjpeg-turbo-3.1.3.tar.gz", holding: ["LICENSE.md": "Turbo terms", "README.ijg": "Group terms"])
// HandBrake can download this one, but this build didn't.
try write("ZLIB.FETCH.url = https://example.com/zlib-1.3.tar.gz\n", to: source.appending(path: "contrib/zlib/module.defs"))
let listed = try writeList()
expect(listed.status == 0, "the list is written", listed.output)
let list = try String(contentsOf: output, encoding: .utf8)
let commit = try run("git", "-C", source.path, "rev-parse", "HEAD").output.trimmingCharacters(in: .newlines)
for text in ["HandBrakeCLI 99.0", commit, "| libdvdnav | 7.0.0 | GPL-2.0-or-later |", "| x264 | snapshot-20250729-3222 |",
             "<https://example.com/copies/libdvdnav-v7.0.0.tar.gz>", "Turbo terms", "Group terms",
             "based in part on the work of the Independent JPEG Group", "`COPYING` is the same text as libdvdnav's `COPYING`, above."] {
    expect(list.contains(text), "the list says: \(text)", list)
}
expect(list.components(separatedBy: "Shared terms").count == 2, "the same text is printed once", list)
expect(!list.contains("zlib"), "a library that wasn't built isn't listed", list)
let digest = try run("/usr/bin/shasum", "-a", "256", source.appending(path: "download/libdvdnav-v7.0.0.tar.gz").path).output.prefix(64)
expect(list.contains(digest), "the list names the archive by checksum", list)

try add("newlib", archive: "newlib-1.0.tar.gz", holding: ["COPYING": "New terms"])
let unknown = try writeList()
expect(unknown.status != 0 && unknown.output.contains("newlib"), "it stops at a library whose license isn't recorded", unknown.output)

try write("stray", to: source.appending(path: "download/stray-1.0.tar.gz"))
let stray = try writeList()
expect(stray.status != 0 && stray.output.contains("stray-1.0.tar.gz"), "it stops at an archive no library asked for", stray.output)
try FileManager.default.removeItem(at: source.appending(path: "download/stray-1.0.tar.gz"))

try add("libogg", archive: "libogg-1.3.6.tar.gz", holding: ["LICENSE": "Moved terms"])
let moved = try writeList()
expect(moved.status != 0 && moved.output.contains("no longer holds the license file COPYING"), "it stops when a license file is gone", moved.output)
expect(moved.output.contains("newlib"), "one run names every library that needs a person", moved.output)
expect(try String(contentsOf: output, encoding: .utf8) == list, "a failed run leaves the earlier list alone", moved.output)
print("Library license tests passed.")
