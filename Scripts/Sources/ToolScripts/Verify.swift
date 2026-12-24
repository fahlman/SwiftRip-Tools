import Foundation

extension Context {
    /// The only check of finished tools. Building, packaging and restoring all run it.
    func verifyTools(in folder: URL) throws {
        say("SwiftRip-Tools: verify artifacts")
        say("Artifacts: \(folder.path)")

        let files = Tool.allCases.map(\.fileName)
        for file in files { try requireFile(folder.appending(path: file), "tool") }
        let handBrakeCLI = folder.appending(path: Tool.handbrake.fileName)
        guard FileManager.default.isExecutableFile(atPath: handBrakeCLI.path) else {
            throw ScriptError("Not executable: \(handBrakeCLI.path)")
        }
        let unexpected = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !files.contains($0) }
        guard unexpected.isEmpty else {
            throw ScriptError("Unexpected files with the tools: \(unexpected.sorted().joined(separator: ", "))")
        }

        for tool in Tool.allCases {
            let binary = folder.appending(path: tool.fileName)
            say("\n\(tool.fileName):")
            try run("file", [binary.path])
            // Records the minimum macOS and SDK the binary was built for.
            try run("/usr/bin/vtool", ["-show-build", binary.path])
            try requireOnlyArchitecture(binary)
            try requireSystemLibraries(binary)
            switch tool {
            case .handbrake: try requireAppLibraryPath(in: binary)
            case .libdvdcss: try run("otool", ["-D", binary.path])
            }
        }
        say("\nSwiftRip-Tools artifacts verified.")
    }

    /// Compares the binary's own slices. `file` also prints the path, and the folder is
    /// named for the architecture.
    private func requireOnlyArchitecture(_ binary: URL) throws {
        let slices = try capture("/usr/bin/lipo", ["-archs", binary.path])
        guard slices == Settings.architecture else {
            throw ScriptError("\(binary.lastPathComponent) must be \(Settings.architecture) only, but contains: \(slices)")
        }
    }

    /// SwiftRip ships only these two binaries, so each may load nothing but what macOS
    /// provides. HandBrakeCLI loads libdvdcss by path at run time, not by linking to it.
    private func requireSystemLibraries(_ binary: URL) throws {
        // LC_ID_DYLIB is a dynamic library's own name. Every other kind loads a library.
        var kind = ""
        var libraries: [(kind: String, path: String)] = []
        for line in try capture("/usr/bin/otool", ["-l", binary.path]).split(separator: "\n") {
            let entry = line.trimmingCharacters(in: .whitespaces)
            if entry.hasPrefix("cmd ") {
                kind = String(entry.dropFirst(4))
            } else if entry.hasPrefix("name "), kind.hasSuffix("_DYLIB") {
                let path = entry.dropFirst(5).replacing(#/ \(offset [0-9]+\)$/#, with: "")
                libraries.append((kind, String(path)))
            }
        }
        guard !libraries.isEmpty else {
            throw ScriptError("Could not read which libraries \(binary.lastPathComponent) loads.")
        }

        let unexpected = libraries.filter { kind, path in
            // A path with .. in it could lead out of the folders below.
            if path.split(separator: "/").contains("..") { return true }
            if path.hasPrefix("/usr/lib/") || path.hasPrefix("/System/Library/") { return false }
            return !(kind == "LC_ID_DYLIB" && path == "@rpath/\(Tool.libdvdcss.fileName)")
        }
        guard unexpected.isEmpty else {
            throw ScriptError("\(binary.lastPathComponent) loads libraries that macOS does not provide:\n"
                + unexpected.map { $0.path }.joined(separator: "\n"))
        }
    }
}

/// Checks HandBrake's patch before a build, and HandBrakeCLI after one.
func requireAppLibraryPath(in file: URL) throws {
    let contents = try Data(contentsOf: file, options: .mappedIfSafe)
    guard contents.range(of: Data(Settings.appLibraryPath.utf8)) != nil else {
        throw ScriptError("\(file.lastPathComponent) does not name the app's libdvdcss: \(Settings.appLibraryPath)")
    }
    guard contents.range(of: Data(Settings.legacyLibraryPath.utf8)) == nil else {
        throw ScriptError("\(file.lastPathComponent) still names a libdvdcss outside the app: \(Settings.legacyLibraryPath)")
    }
}
