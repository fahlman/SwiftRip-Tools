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
        _ = try publisher.publish(update)
        try publishing.notifySwiftRip(of: update.release.name)
        say("Automatic SwiftRip upstream update complete.")
    }
}
