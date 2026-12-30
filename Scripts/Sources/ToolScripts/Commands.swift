import Foundation

private let usage = """
    Usage: swift run --package-path Scripts swiftrip-tools COMMAND [OPTIONS]

    Commands for using the tools:
      bootstrap [--force]
          Restores the pinned package's tools to Artifacts, replacing what is there. Builds
          them only if the package cannot be downloaded. --force builds them from source.
      fetch
          The same, but never builds.
      verify
          Checks the tools in Artifacts.

    Commands for changing them:
      build [--only HandBrake|libdvdcss]
          Builds the tools from the pinned sources, and verifies them once both are built.
      package
          Packages the tools in Artifacts.
      validate
          Checks this repository's files. It builds nothing.
      check-updates
          Compares the pinned versions with the newest upstream releases.
      prepare [--handbrake-version VERSION] [--handbrake-commit COMMIT]
              [--libdvdcss-version VERSION] [--libdvdcss-commit COMMIT] [--output-dir PATH]
          Builds and packages an update, by default of the pinned versions, and writes it with
          its manifest, source pins, library list and release notes to PreparedToolUpdate,
          which each run replaces. Any other folder given must not exist yet. Stops if a source
          tag does not name the commit given, or the pinned one. Publishes nothing.
      check-release --handbrake-version VERSION --libdvdcss-version VERSION
          Stops unless a release of these versions could be published from this checkout: it
          must be the latest main, with no such release, draft or tag, and releases must need
          a reviewer's approval. Changes nothing. Only someone who may write to this repository
          can see its drafts.

    Commands that change GitHub. Each needs its own approval first; see Releases in REPO_AGENTS.md:
      sync-sources --handbrake-version VERSION --libdvdcss-version VERSION [--dry-run]
          Makes the SwiftRip source tags for these upstream versions and pushes them, with the
          token in SWIFTRIP_AUTOMATION_TOKEN. An existing tag is never moved, and one that does
          not match upstream's release is an error. HandBrake's release must be signed. With
          --dry-run, pushes nothing. Prints the commit that each tag names.
      publish --handbrake-version VERSION --handbrake-commit COMMIT
              --libdvdcss-version VERSION --libdvdcss-commit COMMIT [--prepared-dir PATH]
          Publishes these versions' package from a prepared folder, by default
          PreparedToolUpdate, and builds nothing. The commits are the ones sync-sources
          printed. The package must have been built from them, and the source tags must still
          name them. This must be a clean checkout of the latest main, which the folder was
          prepared from. Commits the pins, publishes the package as a release tagged at that
          commit, then pushes the pins. Does not notify SwiftRip.
      notify-swiftrip --release NAME
          Tells SwiftRip about a published release. SwiftRip then opens a pull request that
          takes its package.

    The Upstream Updates workflow runs check-updates, check-release, sync-sources, prepare,
    publish and notify-swiftrip, in that order. gh must be signed in for all of them but
    prepare, and GH_TOKEN signs in both gh and Git.
    """

/// The command was written wrongly, so nothing was done.
private struct UsageError: Error {
    let description: String
}

/// Runs one command and returns its exit status: 64 if it was written wrongly.
public func runCommand(_ arguments: [String], in context: Context) -> Int32 {
    if arguments.isEmpty || arguments.contains("--help") || arguments.contains("-h") {
        context.say(usage)
        return arguments.isEmpty ? 64 : 0
    }
    do {
        try perform(arguments[0], Options(arguments.dropFirst()), in: context)
        return 0
    } catch let error as UsageError {
        context.warn("ERROR: \(error.description)\nFor help, use --help.")
        return 64
    } catch {
        let reason = (error as? ScriptError)?.description ?? (error as? PackageUnavailable)?.description
        context.warn("ERROR: \(reason ?? error.localizedDescription)")
        return 1
    }
}

private func perform(_ command: String, _ options: Options, in context: Context) throws {
    switch command {
    case "bootstrap":
        try options.allowOnly("--force")
        try context.bootstrapTools(forcingBuild: options.has("--force"))
    case "fetch":
        try options.allowOnly()
        try context.fetchPinnedPackage()
    case "verify":
        try options.allowOnly()
        try context.verifyTools(in: context.artifacts)
    case "build":
        try options.allowOnly("--only")
        let only = try options.value("--only").map { name in
            guard let tool = Tool(rawValue: name) else { throw UsageError(description: "There is no tool named \(name).") }
            return tool
        }
        try context.buildTools(from: context.pinnedSources(), only: only)
    case "package":
        try options.allowOnly()
        try context.packageTools(builtFrom: context.pinnedSources())
    case "validate":
        try options.allowOnly()
        try context.validateRepository()
    case "check-updates":
        try options.allowOnly()
        try context.checkUpstreamUpdates()
    case "prepare":
        try options.allowOnly("--handbrake-version", "--handbrake-commit", "--libdvdcss-version", "--libdvdcss-commit", "--output-dir")
        let pinned = try context.pinnedSources()
        func wanted(_ tool: Tool) throws -> WantedSource {
            let version = try options.version(of: tool) ?? pinned[tool].version, commit = try options.commit(of: tool)
            // A version that is not the pinned one has no pinned commit to compare with.
            guard version.description == pinned[tool].version.description else { return WantedSource(version: version, commit: commit) }
            if let commit, commit != pinned[tool].commit {
                throw ScriptError("\(tool.name) \(version) is pinned at \(pinned[tool].commit), not at \(commit).")
            }
            return WantedSource(version: version, commit: pinned[tool].commit)
        }
        try context.prepareUpdate(handbrake: wanted(.handbrake), libdvdcss: wanted(.libdvdcss),
                                  in: options.value("--output-dir").map(context.folder))
    case "sync-sources":
        try options.allowOnly("--handbrake-version", "--libdvdcss-version", "--dry-run")
        let release = try options.requiredRelease()
        let token = try options.has("--dry-run") ? nil : context.automationToken()
        // Only the push is given the token.
        try context.setting(["SWIFTRIP_AUTOMATION_TOKEN": nil])
            .syncSources(handbrake: release.handbrake, libdvdcss: release.libdvdcss, pushingWith: token)
    case "check-release":
        try options.allowOnly("--handbrake-version", "--libdvdcss-version")
        try Publisher(options.requiredRelease(), in: context).requirePublishable()
    case "publish":
        try options.allowOnly("--handbrake-version", "--handbrake-commit", "--libdvdcss-version", "--libdvdcss-commit", "--prepared-dir")
        let sources = try options.requiredSources()
        var publisher = Publisher(sources.release, in: context)
        try publisher.publish(sources, preparedIn: options.value("--prepared-dir").map(context.folder) ?? context.preparedFolder)
    case "notify-swiftrip":
        try options.allowOnly("--release")
        guard let name = options.value("--release") else { throw UsageError(description: "--release is needed.") }
        try context.notifySwiftRip(of: name)
    default:
        throw UsageError(description: "There is no command named \(command).")
    }
}

extension Context {
    /// A folder named on the command line. A relative path starts at this repository.
    fileprivate func folder(_ path: String) -> URL {
        path.hasPrefix("/") ? URL(filePath: path) : root.appending(path: path)
    }

    /// The token that may write to the repositories. No other setting stands in for it.
    fileprivate func automationToken() throws -> String {
        guard let token = environment["SWIFTRIP_AUTOMATION_TOKEN"], !token.isEmpty else {
            throw ScriptError("Missing required value: SWIFTRIP_AUTOMATION_TOKEN")
        }
        return token
    }
}

/// The options after a command. Those with a value have it as the next argument.
private struct Options {
    private static let flags: Set = ["--force", "--dry-run"]
    private var given: [String: String] = [:]

    init(_ arguments: ArraySlice<String>) throws {
        var rest = arguments
        while let name = rest.popFirst() {
            guard name.hasPrefix("--"), given[name] == nil else {
                throw UsageError(description: "\(name) is not expected here.")
            }
            if Self.flags.contains(name) {
                given[name] = ""
            } else if let value = rest.popFirst(), !value.isEmpty {
                given[name] = value
            } else {
                throw UsageError(description: "\(name) needs a value.")
            }
        }
    }

    func allowOnly(_ names: String...) throws {
        if let other = given.keys.sorted().first(where: { !names.contains($0) }) {
            throw UsageError(description: "\(other) is not an option of this command.")
        }
    }

    func has(_ name: String) -> Bool { given[name] != nil }
    func value(_ name: String) -> String? { given[name] }

    func version(of tool: Tool) throws -> ReleaseVersion? {
        let name = Self.name("version", of: tool)
        guard let text = given[name] else { return nil }
        guard let version = ReleaseVersion(String(text.trimmingPrefix("v"))) else {
            throw UsageError(description: "\(name) needs a release's version, such as 1.11.2, not \"\(text)\".")
        }
        return version
    }

    func commit(of tool: Tool) throws -> String? {
        let name = Self.name("commit", of: tool)
        guard let text = given[name] else { return nil }
        guard PinnedSource.isCommit(text) else {
            throw UsageError(description: "\(name) needs a commit's full ID, not \"\(text)\".")
        }
        return text
    }

    /// The release named by both tools' versions.
    func requiredRelease() throws -> Release {
        Release(handbrake: try requiredVersion(of: .handbrake), libdvdcss: try requiredVersion(of: .libdvdcss))
    }

    /// The sources named by both tools' versions and commits.
    func requiredSources() throws -> ToolSources {
        ToolSources(handbrake: try requiredSource(of: .handbrake), libdvdcss: try requiredSource(of: .libdvdcss))
    }

    private func requiredVersion(of tool: Tool) throws -> ReleaseVersion {
        guard let version = try self.version(of: tool) else { throw UsageError(description: "\(Self.name("version", of: tool)) is needed.") }
        return version
    }

    private func requiredSource(of tool: Tool) throws -> PinnedSource {
        let version = try requiredVersion(of: tool)
        guard let commit = try self.commit(of: tool) else { throw UsageError(description: "\(Self.name("commit", of: tool)) is needed.") }
        return PinnedSource(version: version, commit: commit)
    }

    private static func name(_ value: String, of tool: Tool) -> String { "--\(tool.name.lowercased())-\(value)" }
}
