import Foundation

extension Context {
    /// Runs Git for a source repository and returns what it printed. It never waits for a
    /// password, or for a stalled server, and tries a failed request three times.
    func askSourceRepository(_ arguments: [String]) throws -> String {
        let patient = setting(["GIT_TERMINAL_PROMPT": "0"])
        for delay in [5, 10, nil] {
            do {
                return try patient.capture("git", [
                    "-c", "http.connectTimeout=20", "-c", "http.lowSpeedLimit=1", "-c", "http.lowSpeedTime=20",
                ] + arguments)
            } catch {
                guard let delay else { break }
                warn("The Git request failed; trying again in \(delay)s.")
                wait(delay)
            }
        }
        throw ScriptError("The Git request failed after 3 attempts.")
    }

    /// The commit that a repository's tag names, or nil if it has no such tag. Throws if the
    /// repository could not be asked, which says nothing about the tag.
    func commit(ofTag tag: String, in repository: String) throws -> String? {
        let ref = "refs/tags/\(tag)"
        let commits = commitsByRef(try askSourceRepository(["ls-remote", "--tags", repository, ref, "\(ref)^{}"]))
        // For an annotated tag, Git also lists the commit it names, as ^{}.
        return commits["\(ref)^{}"] ?? commits[ref]
    }

    /// Reads what `git ls-remote` printed. It also lists longer refs that end in the name it
    /// was asked for, so a commit is looked up by its ref's exact name.
    func commitsByRef(_ listing: String) -> [String: String] {
        var commits: [String: String] = [:]
        for line in listing.split(separator: "\n") {
            let fields = line.split(separator: "\t")
            if fields.count == 2 { commits[String(fields[1])] = String(fields[0]) }
        }
        return commits
    }

    func head(of checkout: URL) throws -> String {
        try capture("git", ["-C", checkout.path, "rev-parse", "HEAD"])
    }

    /// Checks out exactly the pinned commit into a folder that must not exist yet. No copy is
    /// used twice: Git can miss changed files, and HandBrake builds from archives left in its
    /// copy even when their checksums are wrong.
    func checkOutPinnedSource(_ tool: Tool, _ source: PinnedSource, to folder: URL) throws {
        say("Checking out SwiftRip \(tool.name) source...")
        try run("git", ["clone", "--depth", "1", "--branch", Release.sourceTag(tool, source.version),
                        repositories[tool].swiftRip, folder.path])
        let found = try head(of: folder)
        guard found == source.commit else {
            throw ScriptError("The \(tool.name) source is at \(found), not at the pinned \(source.commit).")
        }
    }
}
