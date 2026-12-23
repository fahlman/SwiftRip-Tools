import Foundation

/// SwiftRip's one change to HandBrake is in this file of its source.
let handBrakePatchPath = "contrib/libdvdread/A03-macOS-hardened-runtime-dlopen.patch"

extension Context {
    /// Builds the tools from these sources into Artifacts. Both are verified once both are
    /// built; one built alone is not, because the other may be missing or older.
    func buildTools(from sources: ToolSources, only chosen: Tool? = nil) throws {
        say("SwiftRip-Tools build")
        say("Artifacts: \(artifacts.path)")
        // HandBrake's build downloads its bundled libraries with curl.
        try requireTools(["curl", "file", "git", "install_name_tool", "meson", "ninja", "otool", "tar", "xcrun"])
        try makeFolder(artifacts)
        if chosen != .handbrake { try inBuildFolders(of: .libdvdcss, sources.libdvdcss, build: buildLibdvdcss) }
        if chosen != .libdvdcss {
            try inBuildFolders(of: .handbrake, sources.handbrake) { folders in
                try buildHandBrake(in: folders)
                try listLibraries(of: sources.handbrake, builtIn: folders.source)
            }
        }
        if chosen == nil { try verifyTools(in: artifacts) }
        say("\nSwiftRip-Tools build complete.")
    }

    private struct BuildFolders {
        var source: URL
        var build: URL
        var prefix: URL
    }

    /// Builds a tool in its own folder in Build, made anew each time. Its pinned source is
    /// there only during the build. One that is already there may hold someone's work, so the
    /// build stops and leaves it.
    private func inBuildFolders(of tool: Tool, _ pinned: PinnedSource, build: (BuildFolders) throws -> Void) throws {
        say("\nBuilding \(tool.fileName) \(pinned.version)...")
        let folder = root.appending(path: "Build/\(tool.name.lowercased())")
        let source = folder.appending(path: "source")
        guard !isPresent(source) else {
            throw ScriptError("""
                A copy of the \(tool.name) source is already there: \(source.path)
                It may hold someone's changes, or an interrupted build left it, so it was left alone.
                Move it, or delete it if nobody needs it, then build again.
                """)
        }
        try removeIfPresent(folder)
        try makeFolder(folder)
        defer { try? FileManager.default.removeItem(at: source) }
        try checkOutPinnedSource(tool, pinned, to: source)
        try build(BuildFolders(source: source, build: folder.appending(path: Settings.architecture),
                               prefix: folder.appending(path: "\(Settings.architecture)-prefix")))
    }

    /// Settings and libraries from the building Mac must not reach a tool. That includes the
    /// ones xcrun adds when it starts Swift, which would point both builds at /usr/local.
    private var withoutLocalSettings: Context {
        setting([
            "CPATH": nil, "LIBRARY_PATH": nil, "LD_LIBRARY_PATH": nil, "DYLD_LIBRARY_PATH": nil, "PKG_CONFIG_PATH": nil,
            "CFLAGS": nil, "CPPFLAGS": nil, "CXXFLAGS": nil, "LDFLAGS": nil, "SDKROOT": nil,
        ])
    }

    private func install(_ built: URL, as tool: Tool) throws -> URL {
        try requireFile(built, "built \(tool.name)")
        let artifact = artifacts.appending(path: tool.fileName)
        try removeIfPresent(artifact)
        try FileManager.default.copyItem(at: built, to: artifact)
        say("Built \(artifact.path)")
        return artifact
    }

    private func buildLibdvdcss(in folders: BuildFolders) throws {
        try requireFile(folders.source.appending(path: "meson.build"), "meson.build in the libdvdcss source")

        let target = "'-arch', '\(Settings.architecture)', '-mmacosx-version-min=\(Settings.minimumMacOS)'"
        let machine = folders.build.deletingLastPathComponent().appending(path: "\(Settings.architecture)-meson.ini")
        try write("""
            [binaries]
            c = 'clang'

            [built-in options]
            c_args = [\(target)]
            c_link_args = [\(target)]
            default_library = 'shared'

            [project options]

            [host_machine]
            system = 'darwin'
            cpu_family = '\(Settings.architecture)'
            cpu = '\(Settings.architecture)'
            endian = 'little'

            """, to: machine)
        let builder = withoutLocalSettings
        try builder.run("meson", ["setup", folders.build.path, folders.source.path, "--prefix", folders.prefix.path,
                                  "--libdir", "lib", "--buildtype", "release", "--default-library", "shared", "--native-file", machine.path])
        try builder.run("ninja", ["-C", folders.build.path])
        try builder.run("ninja", ["-C", folders.build.path, "install"])

        let artifact = try install(folders.prefix.appending(path: "lib/\(Tool.libdvdcss.fileName)"), as: .libdvdcss)
        try run("install_name_tool", ["-id", "@rpath/\(Tool.libdvdcss.fileName)", artifact.path])
    }

    private func buildHandBrake(in folders: BuildFolders) throws {
        // Checked now, since the same fault in the finished tool shows only after a long build.
        let patch = folders.source.appending(path: handBrakePatchPath)
        try requireFile(patch, "SwiftRip patch in the HandBrake source")
        try requireAppLibraryPath(in: patch)

        let builder = withoutLocalSettings.setting([
            "MACOSX_DEPLOYMENT_TARGET": Settings.minimumMacOS,
            "PKG_CONFIG_LIBDIR": folders.build.appending(path: "contrib/lib/pkgconfig").path,
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/opt/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        ])
        try builder.run("./configure", [
            "--force", "--disable-xcode", "--optimize", "size-aggressive",
            "--disable-x265", "--disable-fdk-aac", "--disable-ffmpeg-aac", "--disable-ffmpeg-prores", "--disable-libdovi",
            "--arch", Settings.architecture, "--minver", Settings.minimumMacOS,
            "--build", folders.build.path, "--prefix", folders.prefix.path, "--launch", "--launch-jobs", "0",
        ], in: folders.source)
        _ = try install(folders.build.appending(path: Tool.handbrake.fileName), as: .handbrake)
    }

    /// Lists the libraries in the new HandBrakeCLI. For the pinned HandBrake, that must be the
    /// list this repository publishes.
    private func listLibraries(of handbrake: PinnedSource, builtIn source: URL) throws {
        let list = Data(try libraryList(of: handbrake, builtIn: source).utf8)
        try list.write(to: builtLibraryListFile)
        say("Listed its libraries in \(builtLibraryListFile.path)")
        guard try handbrake.commit != pinnedSources().handbrake.commit || Data(contentsOf: libraryListFile) == list else {
            throw ScriptError("LIBRARY_LICENSES.md doesn't match the libraries in this build. Compare it with: \(builtLibraryListFile.path)")
        }
    }
}
