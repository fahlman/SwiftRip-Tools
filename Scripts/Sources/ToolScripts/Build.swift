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
            if chosen != .handbrake { try install(buildLibdvdcss(sources.libdvdcss), as: .libdvdcss, in: tools) }
            if chosen != .libdvdcss { try install(buildHandBrake(sources.handbrake), as: .handbrake, in: tools) }
        }
        say("\nThe built tools are in \(artifacts.path)")
    }

    private struct BuildFolders {
        var source: URL
        var build: URL
        var prefix: URL
    }

    /// A tool's own folder in Build, made anew for each build and holding its pinned source.
    private func startBuild(of tool: Tool, _ pinned: PinnedSource) throws -> BuildFolders {
        say("\nBuilding \(tool.fileName) \(pinned.version)...")
        let folder = root.appending(path: "Build/\(tool.name.lowercased())")
        try removeIfPresent(folder)
        try makeFolder(folder)
        let source = folder.appending(path: "source")
        try checkOutPinnedSource(tool, pinned, to: source)
        return BuildFolders(source: source, build: folder.appending(path: Settings.architecture),
                            prefix: folder.appending(path: "\(Settings.architecture)-prefix"))
    }

    /// Settings and libraries from the building Mac must not reach a tool. That includes the
    /// ones xcrun adds when it starts Swift, which would point both builds at /usr/local. A
    /// build also has no use for a sign-in.
    private var withoutLocalSettings: Context {
        setting([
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
    private func buildLibdvdcss(_ pinned: PinnedSource) throws -> URL {
        let folders = try startBuild(of: .libdvdcss, pinned)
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

        let built = folders.prefix.appending(path: "lib/\(Tool.libdvdcss.fileName)")
        try run("install_name_tool", ["-id", "@rpath/\(Tool.libdvdcss.fileName)", built.path])
        return built
    }

    /// Returns the finished HandBrakeCLI.
    private func buildHandBrake(_ pinned: PinnedSource) throws -> URL {
        let folders = try startBuild(of: .handbrake, pinned)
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
        return folders.build.appending(path: Tool.handbrake.fileName)
    }
}
