import Foundation

extension Context {
    /// Makes sure that each SwiftRip source repository has the tag for this version. An
    /// existing tag is never moved, and must hold just what this would make. With no token, a
    /// missing tag is made only here and not pushed. Gives the workflow the commits the tags
    /// name, for the steps that build and publish.
    func syncSources(handbrake: ReleaseVersion, libdvdcss: ReleaseVersion, pushingWith token: String?) throws {
        say("SwiftRip upstream source synchronization")
        try requireTools(["gh", "git"])
        try withTemporaryFolder { folder in
            func sourceCommit(_ tool: Tool, _ version: ReleaseVersion) throws -> String {
                let commit = try ensureSourceTag(tool, version, in: folder.appending(path: tool.name), pushingWith: token)
                say("\(tool.name) \(version): \(commit)")
                return commit
            }
            try tellWorkflow(["handbrake_commit": sourceCommit(.handbrake, handbrake), "libdvdcss_commit": sourceCommit(.libdvdcss, libdvdcss)])
        }
    }

    private func ensureSourceTag(_ tool: Tool, _ version: ReleaseVersion, in folder: URL, pushingWith token: String?) throws -> String {
        let tag = Release.sourceTag(tool, version)
        let ours = repositories[tool].swiftRip
        let existing = try commit(ofTag: tag, in: ours)
        let upstream = try upstreamRelease(tool, version)
        say("\(existing == nil ? "Creating" : "Checking") \(tag) from upstream tag \(upstream.tag)...")
        try checkOut(upstream.tag, at: upstream.commit, from: repositories[tool].upstream, to: folder)

        // libdvdcss is tagged unchanged. HandBrake gets SwiftRip's one patch, and loses the
        // workflows that would run upstream's own builds in SwiftRip's repository.
        if tool == .handbrake {
            try requireHandBrakeSignature(on: upstream.tag, in: folder)
            try applyAppLibraryPatch(to: folder.appending(path: handBrakePatchPath))
            try run("git", ["-C", folder.path, "add", handBrakePatchPath])
            try run("git", ["-C", folder.path, "rm", "-r", "--quiet", "--ignore-unmatch", ".github/workflows"])
            if try status(of: "git", ["-C", folder.path, "diff", "--cached", "--quiet"]) != 0 {
                try run("git", ["-C", folder.path] + automationIdentity
                    + ["commit", "--quiet", "-m", "Load libdvdcss from the app, and remove upstream's workflows"])
            }
        }
        let made = try head(of: folder)

        if let existing {
            _ = try sourceGit(["-C", folder.path, "fetch", "--quiet", "--no-tags", ours, "refs/tags/\(tag)"])
            // SwiftRip's commit on HandBrake has its own date, so what it holds is compared.
            func contents(_ commit: String) throws -> String {
                try capture("git", ["-C", folder.path, "rev-parse", "\(commit)^{tree}", "\(commit)^@"])
            }
            guard try existing == made || (tool == .handbrake && contents(existing) == contents(made)) else {
                throw ScriptError("""
                    The \(tool.name) source tag \(tag) does not hold upstream's release with only SwiftRip's changes.
                    Tag:      \(existing)
                    Upstream: \(upstream.commit)
                    Nothing was changed. Find out which of the two is wrong before updating.
                    """)
            }
            say("\(tool.name) source tag is already right: \(tag)")
            return existing
        }

        if let token {
            // Pushing the same commit to the same tag again changes nothing.
            _ = try signedIn(with: token).sourceGit(["-C", folder.path, "push", "--quiet", ours, "HEAD:refs/tags/\(tag)"])
        } else {
            say("Not pushed: \(tag)")
        }
        return made
    }

    /// The upstream tag for this version, in whichever way that project writes it.
    private func upstreamRelease(_ tool: Tool, _ version: ReleaseVersion) throws -> (tag: String, commit: String) {
        let repository = repositories[tool].upstream
        let underscored = version.description.replacing(".", with: "_")
        for tag in ["\(version)", "v\(version)", "v_\(underscored)"] {
            if let commit = try commit(ofTag: tag, in: repository) { return (tag, commit) }
        }
        throw ScriptError("Could not find an upstream release tag for \(tool.name) \(version) in \(repository)")
    }

    /// Checks out exactly the commit the release tag was resolved to. The ref is written in
    /// full because a branch can have the same name. The whole history comes with it: a
    /// repository that lacks the older commits refuses a push from a shallow copy.
    private func checkOut(_ tag: String, at expected: String, from repository: String, to folder: URL) throws {
        try run("git", ["init", "--quiet", folder.path])
        _ = try sourceGit(["-C", folder.path, "fetch", "--quiet", "--no-tags", repository, "refs/tags/\(tag)"])
        try run("git", ["-C", folder.path, "checkout", "--quiet", "--detach", "FETCH_HEAD"])
        let found = try head(of: folder)
        guard found == expected else {
            throw ScriptError("Tag \(tag) in \(repository) is \(found), not the expected \(expected).")
        }
    }

    /// HandBrake signs its release tags, and GitHub checks the signatures. GitHub is asked
    /// about the very tag that was fetched, which also says what release it was signed for.
    /// GitHub confirms a signature only for the account that the tagger's address belongs
    /// to, so that account is who signed. libdvdcss has no such check: its server is not
    /// GitHub.
    private func requireHandBrakeSignature(on tag: String, in folder: URL) throws {
        let fetched = try capture("git", ["-C", folder.path, "rev-parse", "FETCH_HEAD"])
        let answer = try? request {
            try capture("gh", ["api", "repos/\(Settings.handBrakeRepository)/git/tags/\(fetched)", "--jq", #""\(.verification.verified) \(.tag)""#])
        }
        guard answer == "true \(tag)" else {
            throw ScriptError("GitHub did not confirm HandBrake's signature on its tag \(tag) (\(fetched)). No source tag was made.")
        }
        let repository = Settings.handBrakeRepository.split(separator: "/")
        let signer = try? request {
            try capture("gh", ["api", "graphql", "-f", "tag=\(fetched)", "-f", """
                query=query($tag: GitObjectID!) {
                  repository(owner: "\(repository[0])", name: "\(repository[1])") { object(oid: $tag) { ... on Tag { tagger { user { login } } } } }
                }
                """, "--jq", ".data.repository.object.tagger.user.login"])
        }
        guard signer == Settings.handBrakeSigner else {
            throw ScriptError("""
                The signature on HandBrake's tag \(tag) (\(fetched)) is not confirmed as \(Settings.handBrakeSigner)'s. No source tag was made.
                GitHub's answer: \(signer ?? "none")
                """)
        }
    }

    /// Makes HandBrake's own patch load libdvdcss from the app instead of /usr/local/lib.
    func applyAppLibraryPatch(to file: URL) throws {
        try requireFile(file, "HandBrake libdvdread patch")
        let text = try String(contentsOf: file, encoding: .utf8)
        func line(_ library: String) -> String { "+  #define CSS_USR_LOCAL_LIB \"\(library)\"" }
        let old = line(Settings.legacyLibraryPath), new = line(Settings.appLibraryPath)
        let counts = (old: text.ranges(of: old).count, new: text.ranges(of: new).count)
        switch counts {
        case (old: 0, new: 1):
            say("HandBrake's libdvdcss patch is already applied.")
        case (old: 1, new: 0):
            try write(text.replacing(old, with: new), to: file)
            say("Applied HandBrake's libdvdcss patch.")
        default:
            throw ScriptError("""
                HandBrake's libdvdread patch no longer has the one line to change: \(file.path)
                It names /usr/local/lib \(counts.old) times, and the app's library \(counts.new) times.
                """)
        }
    }
}

/// Who these scripts' commits are from. They write each one, whoever runs them.
let automationIdentity = ["-c", "user.name=SwiftRip upstream automation",
                          "-c", "user.email=41898282+github-actions[bot]@users.noreply.github.com"]
