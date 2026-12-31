import Foundation

extension Context {
    /// Packages the tools in Artifacts and returns the package. It is named for the sources
    /// they were built from; the manifest names the package that is already published.
    @discardableResult
    func packageTools(builtFrom sources: ToolSources) throws -> URL {
        let folder = root.appending(path: "Packages")
        let package = folder.appending(path: sources.release.packageFile)
        say("SwiftRip-Tools package")
        say("Package: \(package.path)\n")
        try verifyTools(in: artifacts)
        try makeFolder(folder)
        try removeIfPresent(package)

        // The same two files always make the same package. A copy gets a fixed date and
        // permissions, and the archive names no account from this Mac.
        try withTemporaryFolder { staging in
            let tools = staging.appending(path: Settings.toolFolder)
            try makeFolder(tools)
            for file in Tool.allCases.map(\.fileName) {
                let copy = tools.appending(path: file)
                try FileManager.default.copyItem(at: artifacts.appending(path: file), to: copy)
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o755, .modificationDate: Date(timeIntervalSince1970: 946_684_800)], ofItemAtPath: copy.path)
            }
            let archive = staging.appending(path: package.deletingPathExtension().lastPathComponent)
            try setting(["COPYFILE_DISABLE": "1"]).run("/usr/bin/tar", [
                "-cf", archive.path, "--format", "ustar", "--no-xattrs", "--uid", "0", "--gid", "0", "--uname", "root", "--gname", "wheel",
                "-C", staging.path,
            ] + Tool.allCases.map { "\(Settings.toolFolder)/\($0.fileName)" })
            try run("/usr/bin/gzip", ["-n", archive.path])
            try FileManager.default.moveItem(at: archive.appendingPathExtension("gz"), to: package)
        }

        say("\nPackage contents:")
        try run("/usr/bin/tar", ["-tvzf", package.path])
        say("\nTool SHA-256:")
        for file in Tool.allCases.map(\.fileName) { try say("\(sha256(of: artifacts.appending(path: file)))  \(file)") }
        let checksum = try sha256(of: package)
        say("\nPackage SHA-256:\n\(checksum)  \(package.path)")
        return package
    }
}
