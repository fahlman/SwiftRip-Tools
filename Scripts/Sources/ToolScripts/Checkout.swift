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
}
