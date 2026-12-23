// Writes the list of libraries that HandBrake built into HandBrakeCLI, each with its
// version, source and license text. It reads the archives that the build downloaded, so
// the list is what was built.
//
// It stops at a library, or a license file, that it doesn't know. A person has to read
// that license and add it to `licenses` below.
//
// Run: swift -swift-version 6 Scripts/write-library-licenses.swift SOURCE VERSION OUTPUT
// SOURCE is HandBrake's source folder after a build.

import CryptoKit
import Foundation

struct License {
    var library: String
    /// What the library's own files say, as SPDX names.
    var name: String
    /// Every file in its archive with terms or notices for what is built into HandBrakeCLI.
    var files: [String]
    /// A sentence that the license asks for.
    var credit: String?
}

/// By the library's folder in HandBrake's contrib.
let licenses = [
    "ffmpeg": License(library: "FFmpeg", name: "GPL-2.0-or-later, because HandBrake builds it with --enable-gpl",
                      files: ["LICENSE.md", "COPYING.GPLv2", "COPYING.LGPLv2.1"]),
    // It names zlib and HarfBuzz code too, but HandBrake builds it with the Mac's zlib and without HarfBuzz.
    "freetype": License(library: "FreeType", name: "(FTL OR GPL-2.0-or-later) AND MIT",
                        files: ["LICENSE.TXT", "docs/GPLv2.TXT", "docs/FTL.TXT", "src/bdf/README", "src/pcf/README"]),
    "fribidi": License(library: "FriBidi", name: "LGPL-2.1-or-later", files: ["COPYING"]),
    "harfbuzz": License(library: "HarfBuzz", name: "MIT-Modern-Variant AND MIT", files: ["COPYING", "src/ms-use/COPYING"]),
    "jansson": License(library: "Jansson", name: "MIT AND dtoa", files: ["LICENSE"]),
    "lame": License(library: "LAME", name: "LGPL-2.0-or-later", files: ["LICENSE", "COPYING"]),
    "libass": License(library: "libass", name: "ISC", files: ["COPYING"]),
    "libbluray": License(library: "libbluray", name: "LGPL-2.1-or-later", files: ["COPYING", "contrib/libudfread/COPYING"]),
    "libdav1d": License(library: "dav1d", name: "BSD-2-Clause", files: ["COPYING", "doc/PATENTS"]),
    "libdvdnav": License(library: "libdvdnav", name: "GPL-2.0-or-later", files: ["COPYING"]),
    "libdvdread": License(library: "libdvdread", name: "GPL-2.0-or-later", files: ["COPYING"]),
    "libjpeg-turbo": License(library: "libjpeg-turbo", name: "IJG AND BSD-3-Clause AND Zlib", files: ["LICENSE.md", "README.ijg"],
                             credit: "This software is based in part on the work of the Independent JPEG Group."),
    "libogg": License(library: "libogg", name: "BSD-3-Clause", files: ["COPYING"]),
    "libopus": License(library: "Opus", name: "BSD-3-Clause", files: ["COPYING", "LICENSE_PLEASE_READ.txt"]),
    "libspeex": License(library: "Speex", name: "BSD-3-Clause", files: ["COPYING"]),
    "libtheora": License(library: "libtheora", name: "BSD-3-Clause", files: ["COPYING", "LICENSE"]),
    "libvorbis": License(library: "libvorbis", name: "BSD-3-Clause", files: ["COPYING"]),
    // Its third_party folder is only for tools and tests, which HandBrake doesn't build.
    "libvpx": License(library: "libvpx", name: "BSD-3-Clause", files: ["LICENSE", "PATENTS"]),
    "svt-av1": License(library: "SVT-AV1", name: "BSD-3-Clause-Clear AND BSD-2-Clause AND BSD-3-Clause AND MIT",
                       files: ["LICENSE.md", "LICENSE-BSD2.md", "PATENTS.md", "third_party/fastfeat/LICENSE", "third_party/safestringlib/LICENSE"]),
    "x264": License(library: "x264", name: "GPL-2.0-or-later", files: ["COPYING"]),
    // HandBrake uses only liblzma.
    "xz": License(library: "XZ Utils (liblzma)", name: "0BSD", files: ["COPYING", "COPYING.0BSD"]),
    "zimg": License(library: "zimg", name: "WTFPL", files: ["COPYING", "graphengine/COPYING"]),
]

struct Problem: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

struct BuiltLibrary {
    var license: License
    var version: String
    var address: String
    var sha256: String
    var texts: [(file: String, text: String)]
}

func capture(_ arguments: String...) throws -> Data {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = arguments
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw Problem("Failed: \(arguments.joined(separator: " "))") }
    return data
}

/// The address of each archive that HandBrake can download, by the archive's file name,
/// with the contrib folder that asks for it. HandBrake lists its own copy first.
func archiveSources(in contrib: URL) throws -> [String: (folder: String, address: String)] {
    var sources: [String: (folder: String, address: String)] = [:]
    for folder in try FileManager.default.contentsOfDirectory(atPath: contrib.path).sorted() {
        guard let settings = try? String(contentsOf: contrib.appending(path: "\(folder)/module.defs"), encoding: .utf8) else { continue }
        for match in settings.matches(of: #/^[ \t]*[A-Z0-9_\-]+\.FETCH\.url[ \t]*=[ \t]*(\S+)/#.anchorsMatchLineEndings()) {
            let address = String(match.1)
            sources[String(address.split(separator: "/").last ?? "")] = (folder, address)
        }
    }
    return sources
}

func readLibrary(_ archive: URL, from source: (folder: String, address: String)) throws -> BuiltLibrary {
    let name = archive.lastPathComponent
    guard let license = licenses[source.folder] else {
        throw Problem("""
            HandBrake now builds in \(source.folder) (\(name)), and its license isn't recorded.
            Read its license, then add it to \(#filePath).
            """)
    }
    guard let version = name.firstMatch(of: #/-v?((?:[0-9]|snapshot-).*)\.tar\.[a-z0-9]+$/#)?.1 else {
        throw Problem("Could not read a version from \(name).")
    }
    let paths = Set(String(decoding: try capture("/usr/bin/tar", "-tf", archive.path), as: UTF8.self).split(separator: "\n").map(String.init))
    let top = paths.first.map { String($0.prefix { $0 != "/" }) } ?? ""
    let texts = try license.files.map { file in
        guard paths.contains("\(top)/\(file)") else {
            throw Problem("""
                \(name) no longer holds the license file \(file).
                Read its licenses, then correct the list in \(#filePath).
                """)
        }
        let data = try capture("/usr/bin/tar", "-xOf", archive.path, "\(top)/\(file)")
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        guard !text.allSatisfy(\.isWhitespace) else { throw Problem("\(file) in \(name) is empty.") }
        return (file, text.replacing("\r\n", with: "\n").trimmingCharacters(in: .newlines))
    }
    let sha256 = SHA256.hash(data: try Data(contentsOf: archive)).map { String(format: "%02x", $0) }.joined()
    return BuiltLibrary(license: license, version: String(version), address: source.address, sha256: sha256, texts: texts)
}

func document(_ libraries: [BuiltLibrary], handBrake version: String, commit: String) -> String {
    var page = """
        # Libraries in HandBrakeCLI

        HandBrakeCLI \(version) contains these free libraries. HandBrake builds them in, and each keeps its own license. HandBrakeCLI as a whole is under the GNU General Public License version 2, as [Third-Party Notices](THIRD_PARTY_NOTICES.md) says.

        This list was made from the archives that a build of SwiftRip-HandBrake commit `\(commit)` downloaded. HandBrake changes some of the libraries with the patches in that commit's [contrib folder](https://github.com/fahlman/SwiftRip-HandBrake/tree/\(commit)/contrib).

        `Scripts/write-library-licenses.swift` writes this file. Don't edit it by hand.

        | Library | Version | License |
        | --- | --- | --- |

        """
    for library in libraries { page += "| \(library.license.library) | \(library.version) | \(library.license.name) |\n" }

    // Several libraries carry the same GNU license, letter for letter.
    var printed: [String: String] = [:]
    for library in libraries {
        page += "\n## \(library.license.library)\n\n"
        page += "- Version: \(library.version)\n- License: \(library.license.name)\n"
        page += "- Source: <\(library.address)>\n- SHA-256: `\(library.sha256)`\n"
        if let credit = library.license.credit { page += "\n\(credit)\n" }
        for (file, text) in library.texts {
            if let earlier = printed[text] {
                page += "\n`\(file)` is the same text as \(earlier).\n"
            } else {
                printed[text] = "\(library.license.library)'s `\(file)`, above"
                page += "\n`\(file)`:\n\n`````text\n\(text)\n`````\n"
            }
        }
    }
    return page
}

do {
    guard CommandLine.arguments.count == 4 else {
        throw Problem("Usage: write-library-licenses.swift SOURCE VERSION OUTPUT")
    }
    let source = URL(filePath: CommandLine.arguments[1])
    let downloads = source.appending(path: "download")
    let archives = (try? FileManager.default.contentsOfDirectory(at: downloads, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    guard !archives.isEmpty else { throw Problem("No downloaded libraries in \(downloads.path). Build HandBrake first.") }
    let sources = try archiveSources(in: source.appending(path: "contrib"))

    // A build takes a while, so one run names everything that needs a person.
    var libraries: [BuiltLibrary] = []
    var problems: [String] = []
    for archive in archives.sorted(by: { $0.path < $1.path }) {
        do {
            guard let found = sources[archive.lastPathComponent] else {
                throw Problem("No library in HandBrake's contrib folder downloads \(archive.lastPathComponent).")
            }
            libraries.append(try readLibrary(archive, from: found))
        } catch {
            problems.append("\(error)")
        }
    }
    guard problems.isEmpty else { throw Problem(problems.joined(separator: "\n")) }
    libraries.sort { $0.license.library.lowercased() < $1.license.library.lowercased() }

    let commit = String(decoding: try capture("git", "-C", source.path, "rev-parse", "HEAD"), as: UTF8.self)
        .trimmingCharacters(in: .newlines)
    let output = URL(filePath: CommandLine.arguments[3])
    try document(libraries, handBrake: CommandLine.arguments[2], commit: commit).write(to: output, atomically: true, encoding: .utf8)
    print("Listed \(libraries.count) libraries in \(output.path)")
} catch {
    FileHandle.standardError.write(Data("ERROR: \(error)\n".utf8))
    exit(1)
}
