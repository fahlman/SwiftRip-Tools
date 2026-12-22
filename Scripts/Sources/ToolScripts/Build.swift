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
        if chosen != .handbrake { try buildLibdvdcss(sources.libdvdcss) }
        if chosen != .libdvdcss { try buildHandBrake(sources.handbrake) }
        if chosen == nil { try verifyTools(in: artifacts) }
        say("\nSwiftRip-Tools build complete.")
    }

    /// A tool's build and install folders, both made anew for each build.
    private func emptyBuildFolders(_ tool: Tool) throws -> (build: URL, prefix: URL) {
        let folder = root.appending(path: "Build/\(tool.name.lowercased())")
        let build = folder.appending(path: Settings.architecture)
        let prefix = folder.appending(path: "\(Settings.architecture)-prefix")
        try removeIfPresent(build)
        try removeIfPresent(prefix)
        try makeFolder(folder)
        return (build, prefix)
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

    private func buildLibdvdcss(_ pinned: PinnedSource) throws {
        say("\nBuilding libdvdcss \(pinned.version)...")
        let source = try preparePinnedSource(.libdvdcss, pinned)
        try requireFile(source.appending(path: "meson.build"), "meson.build in the libdvdcss source")

        let (build, prefix) = try emptyBuildFolders(.libdvdcss)
        let target = "'-arch', '\(Settings.architecture)', '-mmacosx-version-min=\(Settings.minimumMacOS)'"
        let machine = build.deletingLastPathComponent().appending(path: "\(Settings.architecture)-meson.ini")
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
        try builder.run("meson", ["setup", build.path, source.path, "--prefix", prefix.path, "--libdir", "lib",
                                  "--buildtype", "release", "--default-library", "shared", "--native-file", machine.path])
        try builder.run("ninja", ["-C", build.path])
        try builder.run("ninja", ["-C", build.path, "install"])

        let artifact = try install(prefix.appending(path: "lib/\(Tool.libdvdcss.fileName)"), as: .libdvdcss)
        try run("install_name_tool", ["-id", "@rpath/\(Tool.libdvdcss.fileName)", artifact.path])
    }

    private func buildHandBrake(_ pinned: PinnedSource) throws {
        say("\nBuilding HandBrakeCLI \(pinned.version)...")
        let source = try preparePinnedSource(.handbrake, pinned)
        // Checked now, since the same fault in the finished tool shows only after a long build.
        let patch = source.appending(path: handBrakePatchPath)
        try requireFile(patch, "SwiftRip patch in the HandBrake source")
        try requireAppLibraryPath(in: patch)

        let (build, prefix) = try emptyBuildFolders(.handbrake)
        let builder = withoutLocalSettings.setting([
            "MACOSX_DEPLOYMENT_TARGET": Settings.minimumMacOS,
            "PKG_CONFIG_LIBDIR": build.appending(path: "contrib/lib/pkgconfig").path,
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/opt/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        ])
        try builder.run("./configure", [
            "--force", "--disable-xcode", "--optimize", "size-aggressive",
            "--disable-x265", "--disable-fdk-aac", "--disable-ffmpeg-aac", "--disable-ffmpeg-prores", "--disable-libdovi",
            "--arch", Settings.architecture, "--minver", Settings.minimumMacOS,
            "--build", build.path, "--prefix", prefix.path, "--launch", "--launch-jobs", "0",
        ], in: source)
        _ = try install(build.appending(path: Tool.handbrake.fileName), as: .handbrake)
    }
}
