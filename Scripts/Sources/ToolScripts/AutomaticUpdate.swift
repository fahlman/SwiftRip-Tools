import Foundation

extension Context {
    /// Makes the source tags for these versions, builds, packages and publishes the tools,
    /// then notifies SwiftRip.
    func updateAutomatically(handbrake: ReleaseVersion, libdvdcss: ReleaseVersion, token: String) throws {
        // Each step below is given the settings it uses, and no others.
        let plain = setting(["SWIFTRIP_AUTOMATION_TOKEN": nil, "GITHUB_TOKEN": nil, "GH_TOKEN": nil])
        let publishing = plain.setting([
            "GH_TOKEN": token,
            "GIT_AUTHOR_NAME": automationName, "GIT_AUTHOR_EMAIL": automationEmail,
            "GIT_COMMITTER_NAME": automationName, "GIT_COMMITTER_EMAIL": automationEmail,
        ])

        say("SwiftRip automatic upstream update")
        // Checked before the source tags are pushed and the tools are built, and again when
        // publishing.
        var publisher = Publisher(Release(handbrake: handbrake, libdvdcss: libdvdcss), in: publishing)
        try publisher.requirePublishable()

        let sources = try plain.syncSources(handbrake: handbrake, libdvdcss: libdvdcss, pushingWith: token)
        let update = try plain.prepareUpdate(
            handbrake: WantedSource(version: handbrake, commit: sources.handbrake.commit),
            libdvdcss: WantedSource(version: libdvdcss, commit: sources.libdvdcss.commit))
        let revision = try publisher.publish(update)

        say("Dispatching tool update to SwiftRip at \(revision)...")
        try publishing.run("gh", ["api", "--method", "POST", "repos/\(Settings.appRepository)/dispatches", "--input", "-"],
                           input: UpdateNotice(sources, revision: revision).json())
        say("Automatic SwiftRip upstream update complete.")
    }
}

/// What SwiftRip is told about a new release. SwiftRip reads these names.
private struct UpdateNotice: Encodable {
    struct Payload: Encodable {
        var toolsRepository: String
        var toolsRevision: String
        var packageVersion: String
        var toolsReleaseTag: String
        var handbrakeVersion: String
        var handbrakeSourceTag: String
        var handbrakeSourceCommit: String
        var libdvdcssVersion: String
        var libdvdcssSourceTag: String
        var libdvdcssSourceCommit: String
    }

    var eventType = "swiftrip-tools-updated"
    var clientPayload: Payload

    init(_ sources: ToolSources, revision: String) {
        clientPayload = Payload(
            toolsRepository: Settings.repository, toolsRevision: revision,
            packageVersion: sources.release.name, toolsReleaseTag: sources.release.name,
            handbrakeVersion: sources.handbrake.version.description,
            handbrakeSourceTag: Release.sourceTag(.handbrake, sources.handbrake.version),
            handbrakeSourceCommit: sources.handbrake.commit,
            libdvdcssVersion: sources.libdvdcss.version.description,
            libdvdcssSourceTag: Release.sourceTag(.libdvdcss, sources.libdvdcss.version),
            libdvdcssSourceCommit: sources.libdvdcss.commit)
    }

    func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
}
