import Foundation

/// What this checkout holds, going by the files themselves.
extension Context {
    /// Runs Git with a new index that holds this commit. The checkout's own index may hold
    /// someone's staged edits, or be told to overlook an edited file.
    private func withNewIndex<Result>(holding commit: String, _ body: (Context) throws -> Result) throws -> Result {
        try withTemporaryFolder { folder in
            let context = setting(["GIT_INDEX_FILE": folder.appending(path: "index").path])
            try context.run("git", ["read-tree", commit])
            return try body(context)
        }
    }

    /// Whatever makes this checkout differ from its commit: its files, or edits that are only
    /// staged.
    func uncommittedChanges() throws -> String {
        let files = try withNewIndex(holding: "HEAD") { try $0.capture("git", ["status", "--porcelain", "--untracked-files=all"]) }
        let staged = try capture("git", ["diff", "--cached", "--name-status", "HEAD"])
        return [files, staged.isEmpty ? "" : "Staged:\n\(staged)"].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// The tree of this commit, with these files as they are now.
    func tree(of commit: String, with files: [String]) throws -> String {
        try withNewIndex(holding: commit) {
            try $0.run("git", ["update-index", "--"] + files)
            return try $0.capture("git", ["write-tree"])
        }
    }

    /// Moves this checkout to a commit whose files it already has. Fails if anything else has
    /// moved it. The index follows in one step: each file that differs between the two commits
    /// takes its new version, and whatever else is staged stays staged. If such a file is
    /// staged with other contents, the index is left alone and the checkout goes back.
    func moveCheckout(from start: String, to revision: String) throws {
        guard (try? run("git", ["update-ref", "HEAD", revision, start])) != nil else {
            throw ScriptError("Another commit was made in this checkout meanwhile. Nothing was published.")
        }
        // Without -i, Git would also stop because the files already have their new contents.
        guard (try? run("git", ["read-tree", "-i", "-m", start, revision])) != nil else {
            let isBack = (try? run("git", ["update-ref", "HEAD", start, revision])) != nil
            throw ScriptError("""
                The new pins could not be staged, because other changes to them are staged or the index is in use.
                What is staged was left as it is. Nothing was published.\(isBack ? "" : "\nThis checkout still has commit \(revision).")
                """)
        }
    }
}
