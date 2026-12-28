import Foundation

extension Context {
    /// Tells SwiftRip about a published release, so that it makes a release of its own.
    /// SwiftRip stops if it already uses the package, so telling it twice does no harm.
    func notifySwiftRip(of name: String) throws {
        say("Telling SwiftRip about release \(name)...")
        do {
            let notice = try updateNotice(of: name)
            // GitHub accepts the message even when this workflow, which reads it, is off.
            let state = try capture("gh", ["api", "repos/\(Settings.appRepository)/actions/workflows/\(Settings.appWorkflow)", "--jq", ".state"])
            guard state == "active" else {
                throw ScriptError("SwiftRip would ignore the message: its workflow \(Settings.appWorkflow) is off (\(state)).")
            }
            try run("gh", ["api", "--method", "POST", "repos/\(Settings.appRepository)/dispatches", "--input", "-"], input: notice.json())
        } catch {
            throw ScriptError("""
                \(error)
                SwiftRip may not know about release \(name). Once this is fixed, tell it with:
                swift run --package-path Scripts swiftrip-tools notify-swiftrip --release \(name)
                """)
        }
        say("SwiftRip was told about release \(name).")
    }

    /// Everything in the message comes from the commit the release is tagged at, the package's
    /// name too: these scripts would name a package after today's minimum macOS.
    private func updateNotice(of name: String) throws -> UpdateNotice {
        // GitHub finds no draft at this address.
        guard (try? capture("gh", ["api", "repos/\(Settings.repository)/releases/tags/\(name)", "--jq", ".draft"])) == "false",
              let revision = try commit(ofTag: name, in: "origin") else {
            throw ScriptError("Could not confirm that release \(name) is published.")
        }
        _ = try sourceGit(["fetch", "--quiet", "--no-tags", "origin", "refs/tags/\(name)"])
        let (manifest, sources) = try withTemporaryFolder { folder in
            let manifestFile = folder.appending(path: "swiftrip-tools.json"), sourcesFile = folder.appending(path: "sources.json")
            try write(capture("git", ["show", "\(revision):Manifest/swiftrip-tools.json"]), to: manifestFile)
            try write(capture("git", ["show", "\(revision):Manifest/sources.json"]), to: sourcesFile)
            return (try PackageManifest(contentsOf: manifestFile), try ToolSources(contentsOf: sourcesFile))
        }
        guard manifest.version == name else {
            throw ScriptError("Release \(name) is tagged at a commit whose manifest names \(manifest.version).")
        }
        guard manifest.isPackage(of: sources) else {
            throw ScriptError("Release \(name) is tagged at a commit that pins the sources of \(sources.release.versions).")
        }
        try requireSourceTags(of: sources)
        return UpdateNotice(manifest, sources, revision: revision)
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

    init(_ manifest: PackageManifest, _ sources: ToolSources, revision: String) {
        clientPayload = Payload(
            toolsRepository: Settings.repository, toolsRevision: revision,
            packageVersion: manifest.version, toolsReleaseTag: manifest.version,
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
