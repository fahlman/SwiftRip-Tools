import Foundation

/// SwiftRip's one change to HandBrake is in this file of its source.
let handBrakePatchPath = "contrib/libdvdread/A03-macOS-hardened-runtime-dlopen.patch"

extension Context {
    /// Builds the tools from these sources, and puts them in Artifacts once both are built
    /// and verified. One built alone joins the tools that are there and is not verified,
    /// because the other may be missing or older.
    func buildTools(from sources: ToolSources, only chosen: Tool? = nil) throws {
        say("SwiftRip-Tools build")
        // HandBrake's build downloads its bundled libraries with curl.
        try requireTools(["curl", "file", "git", "install_name_tool", "meson", "ninja", "otool", "tar", "xcrun"])
        try replaceTools(verifying: chosen == nil) { tools in
            if chosen != nil, isPresent(artifacts) {
                try FileManager.default.copyItem(at: artifacts, to: tools)
            } else {
                try makeFolder(tools)
            }
            if chosen != .handbrake {
                try inBuildFolders(of: .libdvdcss, sources.libdvdcss) { try install(buildLibdvdcss(in: $0), as: .libdvdcss, in: tools) }
            }
            if chosen != .libdvdcss {
                try inBuildFolders(of: .handbrake, sources.handbrake) { folders in
                    try install(buildHandBrake(in: folders), as: .handbrake, in: tools)
                    try listLibraries(of: sources.handbrake, builtIn: folders.source)
                }
            }
        }
        say("\nThe built tools are in \(artifacts.path)")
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
    /// ones xcrun adds when it starts Swift, which would point both builds at /usr/local. A
    /// build also has no use for a sign-in. The date a build writes into its tool is its
    /// source's, so that building the same source again gives the same tool.
    private func buildContext(for source: URL) throws -> Context {
        try setting([
            "SOURCE_DATE_EPOCH": capture("git", ["-C", source.path, "log", "-1", "--format=%ct"]),
            "CPATH": nil, "LIBRARY_PATH": nil, "LD_LIBRARY_PATH": nil, "DYLD_LIBRARY_PATH": nil, "PKG_CONFIG_PATH": nil,
            "CFLAGS": nil, "CPPFLAGS": nil, "CXXFLAGS": nil, "LDFLAGS": nil, "SDKROOT": nil,
            "SWIFTRIP_AUTOMATION_TOKEN": nil, "GH_TOKEN": nil, "GITHUB_TOKEN": nil,
        ])
    }

    private func install(_ built: URL, as tool: Tool, in tools: URL) throws {
        try requireFile(built, "built \(tool.name)")
        let copy = tools.appending(path: tool.fileName)
        try removeIfPresent(copy)
        try FileManager.default.copyItem(at: built, to: copy)
    }

    /// Returns the finished library.
    private func buildLibdvdcss(in folders: BuildFolders) throws -> URL {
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
        let builder = try buildContext(for: folders.source)
        try builder.run("meson", ["setup", folders.build.path, folders.source.path, "--prefix", folders.prefix.path,
                                  "--libdir", "lib", "--buildtype", "release", "--default-library", "shared", "--native-file", machine.path])
        try builder.run("ninja", ["-C", folders.build.path])
        try builder.run("ninja", ["-C", folders.build.path, "install"])

        let built = folders.prefix.appending(path: "lib/\(Tool.libdvdcss.fileName)")
        try run("install_name_tool", ["-id", "@rpath/\(Tool.libdvdcss.fileName)", built.path])
        return built
    }

    /// Returns the finished HandBrakeCLI.
    private func buildHandBrake(in folders: BuildFolders) throws -> URL {
        // Checked now, since the same fault in the finished tool shows only after a long build.
        let patch = folders.source.appending(path: handBrakePatchPath)
        try requireFile(patch, "SwiftRip patch in the HandBrake source")
        try requireAppLibraryPath(in: patch)

        let builder = try buildContext(for: folders.source).setting([
            "MACOSX_DEPLOYMENT_TARGET": Settings.minimumMacOS,
            "PKG_CONFIG_LIBDIR": folders.build.appending(path: "contrib/lib/pkgconfig").path,
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/opt/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        ])
        try builder.run("./configure", [
            "--force", "--disable-xcode", "--optimize", "size-aggressive",
            "--disable-x265", "--disable-fdk-aac", "--disable-ffmpeg-aac", "--disable-ffmpeg-prores", "--disable-libdovi",
            "--arch", Settings.architecture, "--minver", Settings.minimumMacOS,
            "--build", folders.build.path, "--prefix", folders.prefix.path, "--launch", "--launch-jobs", "0",
            // HandBrake compiles its shaders with -frecord-sources, which also records where the
            // compiler is. macOS keeps that in a folder with a random name, so leave it out.
            "LIBHB.METAL.c=-c $(4)",
        ], in: folders.source)
        return folders.build.appending(path: Tool.handbrake.fileName)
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
