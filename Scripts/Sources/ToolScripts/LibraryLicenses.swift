import Foundation

/// What a library that HandBrake builds into HandBrakeCLI allows, and asks for.
struct LibraryLicense {
    var library: String
    /// What the library's own files say, as SPDX names.
    var name: String
    /// Every file in its archive with terms or notices for what is built into HandBrakeCLI.
    var files: [String]
    /// A sentence that the license asks for.
    var credit: String?
}

/// By the library's folder in HandBrake's contrib. A person has to read a license before it
/// is added here.
private let libraryLicenses = [
    "ffmpeg": LibraryLicense(library: "FFmpeg", name: "GPL-2.0-or-later, because HandBrake builds it with --enable-gpl",
                             files: ["LICENSE.md", "COPYING.GPLv2", "COPYING.LGPLv2.1"]),
    // It names zlib and HarfBuzz code too, but HandBrake builds it with the Mac's zlib and without HarfBuzz.
    "freetype": LibraryLicense(library: "FreeType", name: "(FTL OR GPL-2.0-or-later) AND MIT",
                               files: ["LICENSE.TXT", "docs/GPLv2.TXT", "docs/FTL.TXT", "src/bdf/README", "src/pcf/README"]),
    "fribidi": LibraryLicense(library: "FriBidi", name: "LGPL-2.1-or-later", files: ["COPYING"]),
    "harfbuzz": LibraryLicense(library: "HarfBuzz", name: "MIT-Modern-Variant AND MIT", files: ["COPYING", "src/ms-use/COPYING"]),
    "jansson": LibraryLicense(library: "Jansson", name: "MIT AND dtoa", files: ["LICENSE"]),
    "lame": LibraryLicense(library: "LAME", name: "LGPL-2.0-or-later", files: ["LICENSE", "COPYING"]),
    "libass": LibraryLicense(library: "libass", name: "ISC", files: ["COPYING"]),
    "libbluray": LibraryLicense(library: "libbluray", name: "LGPL-2.1-or-later", files: ["COPYING", "contrib/libudfread/COPYING"]),
    "libdav1d": LibraryLicense(library: "dav1d", name: "BSD-2-Clause", files: ["COPYING", "doc/PATENTS"]),
    "libdvdnav": LibraryLicense(library: "libdvdnav", name: "GPL-2.0-or-later", files: ["COPYING"]),
    "libdvdread": LibraryLicense(library: "libdvdread", name: "GPL-2.0-or-later", files: ["COPYING"]),
    "libjpeg-turbo": LibraryLicense(library: "libjpeg-turbo", name: "IJG AND BSD-3-Clause AND Zlib", files: ["LICENSE.md", "README.ijg"],
                                    credit: "This software is based in part on the work of the Independent JPEG Group."),
    "libogg": LibraryLicense(library: "libogg", name: "BSD-3-Clause", files: ["COPYING"]),
    "libopus": LibraryLicense(library: "Opus", name: "BSD-3-Clause", files: ["COPYING", "LICENSE_PLEASE_READ.txt"]),
    "libspeex": LibraryLicense(library: "Speex", name: "BSD-3-Clause", files: ["COPYING"]),
    "libtheora": LibraryLicense(library: "libtheora", name: "BSD-3-Clause", files: ["COPYING", "LICENSE"]),
    "libvorbis": LibraryLicense(library: "libvorbis", name: "BSD-3-Clause", files: ["COPYING"]),
    // Its third_party folder is only for tools and tests, which HandBrake doesn't build.
    "libvpx": LibraryLicense(library: "libvpx", name: "BSD-3-Clause", files: ["LICENSE", "PATENTS"]),
    "svt-av1": LibraryLicense(library: "SVT-AV1", name: "BSD-3-Clause-Clear AND BSD-2-Clause AND BSD-3-Clause AND MIT",
                              files: ["LICENSE.md", "LICENSE-BSD2.md", "PATENTS.md", "third_party/fastfeat/LICENSE", "third_party/safestringlib/LICENSE"]),
    "x264": LibraryLicense(library: "x264", name: "GPL-2.0-or-later", files: ["COPYING"]),
    // HandBrake uses only liblzma.
    "xz": LibraryLicense(library: "XZ Utils (liblzma)", name: "0BSD", files: ["COPYING", "COPYING.0BSD"]),
    "zimg": LibraryLicense(library: "zimg", name: "WTFPL", files: ["COPYING", "graphengine/COPYING"]),
]

/// A library whose archive a HandBrake build downloaded.
private struct BuiltLibrary {
    var license: LibraryLicense
    var version: String
    var address: String
    var sha256: String
    var texts: [(file: String, text: String)]
}

/// How the list for this HandBrake starts.
private func introduction(for handbrake: PinnedSource) -> String {
    """
    # Libraries in HandBrakeCLI

    HandBrakeCLI \(handbrake.version) contains these free libraries. HandBrake builds them in, and each keeps its own license. HandBrakeCLI as a whole is under the GNU General Public License version 2, as [Third-Party Notices](THIRD_PARTY_NOTICES.md) says.

    This list was made from the archives that a build of SwiftRip-HandBrake commit `\(handbrake.commit)` downloaded. HandBrake changes some of the libraries with the patches in that commit's [contrib folder](https://github.com/fahlman/SwiftRip-HandBrake/tree/\(handbrake.commit)/contrib).

    Each build of HandBrakeCLI writes this file. Don't edit it by hand.

    | Library | Version | License |
    | --- | --- | --- |

    """
}

/// Stops unless the list in `file` is for this HandBrake.
func requireLibraryList(_ file: URL, for handbrake: PinnedSource) throws {
    try requireFile(file, "library list")
    guard try String(contentsOf: file, encoding: .utf8).hasPrefix(introduction(for: handbrake)) else {
        throw ScriptError("""
            This is not a list of the libraries in HandBrake \(handbrake.version) at \(handbrake.commit): \(file.path)
            A build of that commit writes the right one to Build/handbrake/LIBRARY_LICENSES.md.
            """)
    }
}

extension Context {
    /// The list this repository publishes. The list of the last build is in Build.
    var libraryListFile: URL { root.appending(path: "LIBRARY_LICENSES.md") }
    var builtLibraryListFile: URL { root.appending(path: "Build/handbrake/LIBRARY_LICENSES.md") }

    /// The libraries that HandBrake built into HandBrakeCLI, each with its version, source and
    /// license texts. It reads the archives that the build downloaded, so the list is what was
    /// built. It stops at a library, or a license file, that it doesn't know.
    func libraryList(of handbrake: PinnedSource, builtIn source: URL) throws -> String {
        let downloads = source.appending(path: "download")
        let archives = (try? FileManager.default.contentsOfDirectory(at: downloads, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        guard !archives.isEmpty else { throw ScriptError("No downloaded libraries in \(downloads.path). Build HandBrake first.") }
        let sources = try archiveSources(in: source.appending(path: "contrib"))

        // A build takes a while, so one run names everything that needs a person.
        var libraries: [BuiltLibrary] = []
        var problems: [String] = []
        for archive in archives.sorted(by: { $0.path < $1.path }) {
            do {
                guard let found = sources[archive.lastPathComponent] else {
                    throw ScriptError("No library in HandBrake's contrib folder downloads \(archive.lastPathComponent).")
                }
                libraries.append(try readLibrary(archive, from: found))
            } catch {
                problems.append("\(error)")
            }
        }
        guard problems.isEmpty else { throw ScriptError(problems.joined(separator: "\n")) }
        libraries.sort { $0.license.library.lowercased() < $1.license.library.lowercased() }
        return page(listing: libraries, in: handbrake)
    }

    /// The address of each archive that HandBrake can download, by the archive's file name,
    /// with the contrib folder that asks for it. HandBrake lists its own copy first.
    private func archiveSources(in contrib: URL) throws -> [String: (folder: String, address: String)] {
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

    private func readLibrary(_ archive: URL, from source: (folder: String, address: String)) throws -> BuiltLibrary {
        let name = archive.lastPathComponent
        guard let license = libraryLicenses[source.folder] else {
            throw ScriptError("""
                HandBrake now builds in \(source.folder) (\(name)), and its license isn't recorded.
                Read its license, then add it to \(#fileID).
                """)
        }
        guard let version = name.firstMatch(of: #/-v?((?:[0-9]|snapshot-).*)\.tar\.[a-z0-9]+$/#)?.1 else {
            throw ScriptError("Could not read a version from \(name).")
        }
        let paths = Set(try capture("tar", ["-tf", archive.path]).split(separator: "\n").map(String.init))
        let top = paths.first.map { String($0.prefix { $0 != "/" }) } ?? ""
        let texts = try license.files.map { file in
            guard paths.contains("\(top)/\(file)") else {
                throw ScriptError("""
                    \(name) no longer holds the license file \(file).
                    Read its licenses, then correct the list in \(#fileID).
                    """)
            }
            let data = try captureData("tar", ["-xOf", archive.path, "\(top)/\(file)"])
            let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            guard !text.allSatisfy(\.isWhitespace) else { throw ScriptError("\(file) in \(name) is empty.") }
            return (file, text.replacing("\r\n", with: "\n").trimmingCharacters(in: .newlines))
        }
        return BuiltLibrary(license: license, version: String(version), address: source.address, sha256: try sha256(of: archive), texts: texts)
    }

    private func page(listing libraries: [BuiltLibrary], in handbrake: PinnedSource) -> String {
        var page = introduction(for: handbrake)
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
}
