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
      prepare [--handbrake-version VERSION] [--libdvdcss-version VERSION] [--output-dir PATH]
          Builds and packages an update, by default of the pinned versions, and writes it with
          its manifest, source pins, library list and release notes to PreparedToolUpdate,
          which each run replaces. Any other folder given must not exist yet. Publishes nothing.

    Commands that change GitHub. Each needs its own approval first; see Releases in REPO_AGENTS.md:
      sync-sources --handbrake-version VERSION --libdvdcss-version VERSION [--dry-run]
          Makes the SwiftRip source tags for these upstream versions and pushes them, with the
          token in SWIFTRIP_AUTOMATION_TOKEN. An existing tag is never moved, and one that does
          not match upstream's release is an error. With --dry-run, pushes nothing.
      publish [--prepared-dir PATH]
          Publishes a prepared folder, by default PreparedToolUpdate, from a clean checkout of
          the latest main that the folder was prepared from. Commits its pins, publishes its
          package as a release tagged at that commit, then pushes the pins. Does not notify
          SwiftRip.
      automatic-update --handbrake-version VERSION --libdvdcss-version VERSION
          Runs sync-sources, prepare and publish, then notifies SwiftRip. The token in
          SWIFTRIP_AUTOMATION_TOKEN needs write access to all four repositories.
      notify-swiftrip --release NAME
          Tells SwiftRip about a published release, which starts a release of SwiftRip. The
          automatic update does this itself, so this is only for when that failed.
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
        try options.allowOnly("--handbrake-version", "--libdvdcss-version", "--output-dir")
        let pinned = try context.pinnedSources()
        func wanted(_ option: String, _ pinned: PinnedSource) throws -> WantedSource {
            // A version that is not the pinned one has no pinned commit to compare with its tag.
            guard let version = try options.version(option), version.description != pinned.version.description else {
                return WantedSource(version: pinned.version, commit: pinned.commit)
            }
            return WantedSource(version: version, commit: nil)
        }
        try context.prepareUpdate(handbrake: wanted("--handbrake-version", pinned.handbrake),
                                  libdvdcss: wanted("--libdvdcss-version", pinned.libdvdcss),
                                  in: options.value("--output-dir").map(context.folder))
    case "sync-sources":
        try options.allowOnly("--handbrake-version", "--libdvdcss-version", "--dry-run")
        _ = try context.syncSources(handbrake: options.requiredVersion("--handbrake-version"),
                                    libdvdcss: options.requiredVersion("--libdvdcss-version"),
                                    pushingWith: options.has("--dry-run") ? nil : context.automationToken())
    case "publish":
        try options.allowOnly("--prepared-dir")
        let folder = options.value("--prepared-dir").map(context.folder) ?? context.preparedFolder
        let update = PreparedUpdate(folder: folder, release: try ToolSources(contentsOf: PreparedUpdate.sources(in: folder)).release)
        var publisher = Publisher(update.release, in: context)
        _ = try publisher.publish(update)
    case "automatic-update":
        try options.allowOnly("--handbrake-version", "--libdvdcss-version")
        try context.updateAutomatically(handbrake: options.requiredVersion("--handbrake-version"),
                                        libdvdcss: options.requiredVersion("--libdvdcss-version"),
                                        token: context.automationToken())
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

    func version(_ name: String) throws -> ReleaseVersion? {
        guard let text = given[name] else { return nil }
        guard let version = ReleaseVersion(String(text.trimmingPrefix("v"))) else {
            throw UsageError(description: "\(name) needs a release's version, such as 1.11.2, not \"\(text)\".")
        }
        return version
    }

    func requiredVersion(_ name: String) throws -> ReleaseVersion {
        guard let version = try self.version(name) else { throw UsageError(description: "\(name) is needed.") }
        return version
    }
}
