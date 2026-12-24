import Foundation

extension Context {
    /// Compares the pinned versions with the newest upstream releases, and writes the result
    /// to the file GitHub names in GITHUB_OUTPUT.
    func checkUpstreamUpdates() throws {
        say("Checking pinned upstream tool versions...")
        let pinned = try pinnedSources()

        var request = ["-fsSL", "-H", "Accept: application/vnd.github+json", "-H", "X-GitHub-Api-Version: 2022-11-28"]
        if let token = environment["GITHUB_TOKEN"], !token.isEmpty { request += ["-H", "Authorization: Bearer \(token)"] }
        struct LatestRelease: Decodable { var tag_name: String }
        let answer = try capture("curl", request + ["https://api.github.com/repos/HandBrake/HandBrake/releases/latest"])
        guard let latest = try? JSONDecoder().decode(LatestRelease.self, from: Data(answer.utf8)) else {
            throw ScriptError("GitHub's answer does not name HandBrake's latest release.")
        }
        let handbrake = try newest(.handbrake, among: [latest.tag_name], pinned: pinned.handbrake.version)

        let tags = try askSourceRepository(["ls-remote", "--tags", "--refs", repositories.libdvdcss.upstream])
            .split(separator: "\n").compactMap { $0.split(separator: "\t").last?.trimmingPrefix("refs/tags/") }
        let libdvdcss = try newest(.libdvdcss, among: tags.map(String.init), pinned: pinned.libdvdcss.version)

        let isAvailable = handbrake > pinned.handbrake.version || libdvdcss > pinned.libdvdcss.version
        say("\nHandBrake: current \(pinned.handbrake.version), latest \(handbrake)")
        say("libdvdcss: current \(pinned.libdvdcss.version), latest \(libdvdcss)")
        say(isAvailable ? "Upstream updates are available." : "Pinned upstream tools are up to date.")

        guard let outputs = environment["GITHUB_OUTPUT"], !outputs.isEmpty else { return }
        if !FileManager.default.fileExists(atPath: outputs) { FileManager.default.createFile(atPath: outputs, contents: nil) }
        let file = try FileHandle(forWritingTo: URL(filePath: outputs))
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data("""
            update_available=\(isAvailable)
            latest_handbrake_version=\(handbrake)
            latest_libdvdcss_version=\(libdvdcss)

            """.utf8))
    }

    /// The newest of these releases, or the pin if none is newer: an update rebuilds both
    /// tools, so one must not go back while the other goes forward, as when upstream
    /// withdraws a release. Anything that is not a release's version, such as a release
    /// candidate, is ignored, and having no version at all is an error.
    private func newest(_ tool: Tool, among tags: [String], pinned: ReleaseVersion) throws -> ReleaseVersion {
        guard let newest = tags.compactMap({ ReleaseVersion(String($0.trimmingPrefix("v"))) }).max() else {
            throw ScriptError("No \(tool.name) release was found.")
        }
        return newest > pinned ? newest : pinned
    }
}
