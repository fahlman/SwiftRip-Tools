import Foundation

extension Context {
    /// Compares the pinned versions with the newest upstream releases, and tells the
    /// workflow the result.
    func checkUpstreamUpdates() throws {
        say("Checking pinned upstream tool versions...")
        try requireTools(["gh", "git"])
        let pinned = try pinnedSources()

        let latest = try request {
            try capture("gh", ["api", "repos/\(Settings.handBrakeRepository)/releases/latest", "--jq", ".tag_name"])
        }
        let handbrake = try newest(.handbrake, among: [latest], pinned: pinned.handbrake.version)

        let tags = try sourceGit(["ls-remote", "--tags", "--refs", repositories.libdvdcss.upstream])
            .split(separator: "\n").compactMap { $0.split(separator: "\t").last?.trimmingPrefix("refs/tags/") }
        let libdvdcss = try newest(.libdvdcss, among: tags.map(String.init), pinned: pinned.libdvdcss.version)

        let isAvailable = handbrake > pinned.handbrake.version || libdvdcss > pinned.libdvdcss.version
        say("\nHandBrake: current \(pinned.handbrake.version), latest \(handbrake)")
        say("libdvdcss: current \(pinned.libdvdcss.version), latest \(libdvdcss)")
        say(isAvailable ? "Upstream updates are available." : "Pinned upstream tools are up to date.")

        try tellWorkflow(["update_available": "\(isAvailable)", "latest_handbrake_version": "\(handbrake)", "latest_libdvdcss_version": "\(libdvdcss)"])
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
