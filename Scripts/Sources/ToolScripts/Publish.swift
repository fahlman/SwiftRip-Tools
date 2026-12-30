import Foundation

/// Publishes one release, and builds nothing. Nothing else makes a release: the automatic
/// update publishes with this too. It never replaces, moves or deletes a release, a file in
/// one, or a tag.
struct Publisher {
    let context: Context
    let release: Release
    /// Set once this run has created its draft. Everything after that acts on this ID,
    /// because several releases can carry the same tag name.
    private var draftID: String?

    init(_ release: Release, in context: Context) {
        self.release = release
        // gh signs in with GH_TOKEN by itself, and Git must be told to. Without one, both use
        // the sign-ins of the person who runs this.
        let token = context.environment["GH_TOKEN"] ?? ""
        self.context = token.isEmpty ? context : context.signedIn(with: token)
    }

    private var releases: String { "repos/\(Settings.repository)/releases" }

    /// Stops unless this release could be published from this checkout.
    func requirePublishable() throws {
        try context.requireTools(["gh", "git"])
        _ = try requireLatestBranch()
        try requireApproval()
        try requireUnpublishedRelease()
    }

    /// Commits the pins for the update's package, publishes it as a release tagged at that
    /// commit, then pushes the pins. Only the package, and the build's list of the libraries
    /// in it, come from the prepared folder. The rest of what is written about it is written
    /// here, from this release's sources, which must be the ones the package was built from.
    mutating func publish(_ sources: ToolSources, preparedIn folder: URL) throws {
        try context.requireTools(["gh", "git"])
        let start = try requireLatestBranch()
        let update = PreparedUpdate(folder: folder, release: release)
        let manifest = try check(update, builtFrom: sources, preparedFrom: start)
        try requireApproval()
        try requireUnpublishedRelease()
        context.say("SwiftRip-Tools publish")
        context.say("Release: \(release.name)")
        context.say("Package: \(update.package.path)")

        try sources.write(to: context.sourcesFile)
        try manifest.write(to: context.manifestFile)
        try Data(contentsOf: update.libraryList).write(to: context.libraryListFile)
        // The release holds the starting commit and these pins as just written. Nothing else
        // that is in this checkout, or comes into it, can be in the release.
        let pins = ["Manifest/swiftrip-tools.json", "Manifest/sources.json", "LIBRARY_LICENSES.md"]
        let pinned = try context.tree(of: start, with: pins)
        try context.validateRepository()

        // The branch takes the new pins only after the release is verified, so it never
        // names a package that cannot be downloaded.
        context.say("Committing updated SwiftRip-Tools pins...")
        let revision: String
        if try context.capture("git", ["rev-parse", "\(start)^{tree}"]) == pinned {
            context.say("SwiftRip-Tools pins are already committed.")
            revision = start
        } else {
            revision = try context.capture("git", automationIdentity + [
                "commit-tree", pinned, "-p", start, "-m", "Update HandBrake \(release.handbrake) and libdvdcss \(release.libdvdcss)",
            ])
        }
        try context.moveCheckout(from: start, to: revision)

        context.say("Creating a draft of release \(release.name)...")
        guard let created = try? createDraft(notes: context.releaseNotes(for: sources, manifest)).split(separator: " "),
              created.count == 2 else {
            throw stopped("Could not create the draft release.")
        }
        let draft = String(created[0])
        draftID = draft
        let uploads = created[1].prefix { $0 != "{" }
        // GitHub refuses a second file of the same name, so a repeated upload replaces nothing.
        if (try? api("--method", "POST", "\(uploads)?name=\(release.packageFile)", "-H", "Content-Type: application/gzip",
                     "--input", update.package.path)) == nil {
            context.warn("Uploading reported an error; checking the draft.")
        }
        guard holdsPackage("\(releases)/\(draft)", manifest, isDraft: true) else {
            throw stopped("The draft release does not hold the package the manifest pins.")
        }
        guard let records = try? existingReleases() else { throw stopped("Could not look up release \(release.name).") }
        guard records.allSatisfy({ $0.id == draft }) else {
            throw stopped("Another release also uses the tag name \(release.name).")
        }

        // Creating the tag fails if it is already at another commit, where GitHub would
        // otherwise publish.
        guard (try? context.remoteGit(["push", "origin", "\(revision):refs/tags/\(release.name)"])) != nil else {
            throw stopped("Could not create tag \(release.name) at \(revision).")
        }
        context.say("Publishing SwiftRip-Tools release \(release.name) at \(revision)...")
        if (try? api("--method", "PATCH", "\(releases)/\(draft)", "-f", "tag_name=\(release.name)", "-F", "draft=false")) == nil {
            context.warn("Publishing reported an error; checking the release.")
        }
        // The public release for the tag must be this run's release, with its package.
        guard holdsPackage("\(releases)/tags/\(release.name)", manifest, isDraft: false),
              (try? remoteCommit("refs/tags/\(release.name)")) == revision else {
            throw stopped("Could not verify the published release.")
        }

        // Anything else that reached the branch could change what these pins mean, so it is
        // reconciled by hand. A push whose response was lost has already landed.
        if (try? context.remoteGit(["push", "origin", "\(revision):refs/heads/\(Settings.branch)"])) == nil,
           (try? remoteCommit("refs/heads/\(Settings.branch)")) != revision {
            throw stopped("The release is published, but \(Settings.branch) did not take its pins.")
        }
        context.say("Published \(release.name) at \(revision).")
        try context.tellWorkflow(["release": release.name])
    }

    // MARK: - Checks before anything changes

    /// The prepared folder must hold this release and agree with itself. It must also come from
    /// the scripts in this checkout and from these sources. The source tags must still name
    /// their commits, because that is where the release offers the package's source. Returns
    /// what to record about the package.
    private func check(_ update: PreparedUpdate, builtFrom sources: ToolSources, preparedFrom revision: String) throws -> PackageManifest {
        try requireFile(update.toolsRevision, "record of the commit the folder was prepared from")
        let prepared = try String(contentsOf: update.toolsRevision, encoding: .utf8).trimmingCharacters(in: .newlines)
        guard prepared == revision else {
            throw ScriptError("""
                The package was prepared from \(prepared), but this checkout is at \(revision).
                Nothing was published. If \(Settings.branch) is still at \(prepared), run this from a fresh copy of it.
                Otherwise prepare it again from the latest \(Settings.branch).
                """)
        }
        let built = try ToolSources(contentsOf: update.sources)
        guard built.release.name == release.name else {
            throw ScriptError("The folder holds \(built.release.name), not \(release.name). Nothing was published.")
        }
        for tool in Tool.allCases {
            guard built[tool].commit == sources[tool].commit else {
                throw ScriptError("""
                    The folder's \(tool.name) was built from \(built[tool].commit), not from \(sources[tool].commit).
                    Nothing was published.
                    """)
            }
        }
        try context.requireSourceTags(of: sources)
        try requireFile(update.package, "prepared package")
        try requireLibraryList(update.libraryList, for: sources.handbrake)
        let found = try PackageManifest(contentsOf: update.manifest)
        let expected = try PackageManifest(release, package: update.package)
        guard found == expected else {
            throw ScriptError("""
                The prepared manifest does not describe the prepared package. Nothing was published.
                Expected: \(expected)
                Found:    \(found)
                """)
        }
        return expected
    }

    /// What this checkout holds becomes the release and then the branch, so it must be
    /// exactly the branch's latest commit. Returns that commit.
    private func requireLatestBranch() throws -> String {
        guard let changes = try? context.uncommittedChanges(),
              let revision = try? context.head(of: context.root) else {
            throw ScriptError("Could not read the state of this checkout. Nothing was published.")
        }
        guard changes.isEmpty else {
            throw ScriptError("This checkout has changes that are not committed. Nothing was published.\n\(changes)")
        }
        let latest: String?
        do {
            latest = try remoteCommit("refs/heads/\(Settings.branch)")
        } catch {
            throw ScriptError("Could not read \(Settings.branch). Nothing was published.")
        }
        guard latest == revision else {
            throw ScriptError("""
                This checkout is at \(revision), but \(Settings.branch) is at \(latest ?? "no commit").
                Nothing was published. Run this again from a fresh copy of the latest \(Settings.branch).
                """)
        }
        return revision
    }

    /// A job that names an environment waits only if the environment has a reviewer. GitHub
    /// makes one that is missing, without any, so the name alone holds nothing.
    private func requireApproval() throws {
        let environment = "repos/\(Settings.repository)/environments/\(Settings.releaseEnvironment)"
        let rules = #"[.protection_rules[] | select(.type == "required_reviewers") | .reviewers[]] | length"#
        guard let answer = try? api(environment, "--jq", rules), let reviewers = Int(answer), reviewers > 0 else {
            throw ScriptError("""
                The \(Settings.releaseEnvironment) environment is not confirmed to need a reviewer's approval.
                Nothing was published. See Releases in REPO_AGENTS.md.
                """)
        }
    }

    private func requireUnpublishedRelease() throws {
        guard let records = try? existingReleases() else { throw stopped("Could not look up release \(release.name).") }
        let tagged: String?
        do {
            tagged = try remoteCommit("refs/tags/\(release.name)")
        } catch {
            throw stopped("Could not check for release tag \(release.name).")
        }
        guard records.isEmpty, tagged == nil else {
            throw stopped("Release \(release.name) is not confirmed absent.")
        }
    }

    // MARK: - Asking GitHub

    @discardableResult
    private func api(_ arguments: String...) throws -> String { try context.gitHub(arguments) }

    /// Creates the draft, and returns its ID and the address for its files. This is the one
    /// request here that would do harm if it were just repeated, because a try whose answer was
    /// lost may have made a draft. So it is made only while GitHub lists none.
    private func createDraft(notes: String) throws -> String {
        try context.request {
            guard try existingReleases().isEmpty else { throw ScriptError("GitHub already lists release \(release.name).") }
            return try context.capture("gh", ["api", "--method", "POST", releases, "-f", "tag_name=\(release.name)", "-f", "name=\(release.name)",
                                              "-f", "body=\(notes)", "-F", "draft=true", "--jq", #""\(.id) \(.upload_url)""#])
        }
    }

    private struct Record {
        var id: String
        var isDraft: Bool
    }

    /// Every release with this tag name. The list includes drafts, so an empty answer is a
    /// confirmed absence, and a failed request is never one.
    private func existingReleases() throws -> [Record] {
        let listing = try api("--paginate", "\(releases)?per_page=100",
                              "--jq", #".[] | select(.tag_name == "\#(release.name)") | [.id, .draft] | @tsv"#)
        return try listing.split(separator: "\n").map { line in
            let fields = line.split(separator: "\t")
            guard fields.count == 2, let isDraft = Bool(String(fields[1])) else {
                throw ScriptError("GitHub's list of releases could not be read: \(line)")
            }
            return Record(id: String(fields[0]), isDraft: isDraft)
        }
    }

    /// True when the one release at this address is this run's release, in the given draft
    /// state, holding exactly the package the manifest pins.
    private func holdsPackage(_ address: String, _ manifest: PackageManifest, isDraft: Bool) -> Bool {
        guard let draftID else { return false }
        let expected = "\(draftID) \(release.name) \(isDraft)\n\(manifest.artifactName) sha256:\(manifest.sha256)"
        return expected == (try? api(address, "--jq", #""\(.id) \(.tag_name) \(.draft)", (.assets[] | "\(.name) \(.digest)")"#))
    }

    /// The commit a ref names in this repository on GitHub, or nil if it does not exist.
    private func remoteCommit(_ ref: String) throws -> String? {
        context.commitsByRef(try context.remoteGit(["ls-remote", "origin", ref]))[ref]
    }

    // MARK: - Stopping

    /// Releases and tags are never deleted or moved here. Reports what exists, so that it can
    /// be recovered by hand.
    private func stopped(_ reason: String) -> ScriptError {
        let records = try? existingReleases()
        let tagged = Result { try remoteCommit("refs/tags/\(release.name)") }
        let tag = switch tagged {
        case .success(let commit): commit ?? "none"
        case .failure: "unknown"
        }

        let state: String
        var recovery: String?
        switch records {
        case nil:
            state = "unknown"
            recovery = "check the release and tag on GitHub before running again."
        case let records? where records.isEmpty:
            state = "absent"
            if tag != "none" {
                recovery = "this tag has no release, and release tags cannot be moved or deleted. Decide by hand."
            }
        case let records? where records.contains(where: { !$0.isDraft }):
            state = "published"
            recovery = "confirm the tagged commit pins the published files, check that whatever else is on \(Settings.branch) does not change what was built, merge the tag into it, then run notify-swiftrip --release \(release.name)."
        default:
            state = "draft"
            recovery = tag == "none"
                ? "delete the draft release, then run the update again."
                : "confirm the tagged commit pins one draft's files, publish that draft by its ID, merge the tag into \(Settings.branch), then run notify-swiftrip --release \(release.name)."
        }

        var lines = [reason, "Release \(release.name): \(state). Its tag: \(tag)."]
        lines += (records ?? []).map { "Release ID \($0.id), draft: \($0.isDraft)" }
        if let draftID { lines.append("This run created release ID \(draftID).") }
        lines.append("Nothing was deleted or moved, and SwiftRip was not notified.")
        if let recovery { lines.append("To recover: \(recovery)") }
        return ScriptError(lines.joined(separator: "\n"))
    }
}
