import Foundation

/// Where a command works and what it uses. The tests give it a throwaway copy of the
/// repository, stand-in tools on the path, and local source repositories.
public struct Context {
    /// The checkout of this repository that the command works on.
    var root: URL
    var environment: [String: String]
    var output: FileHandle
    var errors: FileHandle
    var repositories: SourceRepositories
    /// Waits this many seconds before a failed request is tried again.
    var wait: (Int) -> Void

    public init(root: URL) {
        self.init(root: root, environment: ProcessInfo.processInfo.environment, output: .standardOutput,
                  errors: .standardError, repositories: SourceRepositories(), wait: { Thread.sleep(forTimeInterval: Double($0)) })
    }

    init(root: URL, environment: [String: String], output: FileHandle, errors: FileHandle,
         repositories: SourceRepositories, wait: @escaping (Int) -> Void) {
        self.root = root
        self.environment = environment
        self.output = output
        self.errors = errors
        self.repositories = repositories
        self.wait = wait
    }

    func say(_ text: String = "") { try? output.write(contentsOf: Data((text + "\n").utf8)) }
    func warn(_ text: String) { try? errors.write(contentsOf: Data((text + "\n").utf8)) }

    /// This context with other settings for the tools it runs. Nil removes one.
    func setting(_ changes: [String: String?]) -> Context {
        var copy = self
        for (name, value) in changes { copy.environment[name] = value }
        return copy
    }
}

/// A reason to stop, in words for the person who ran the command.
struct ScriptError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

// MARK: - Running tools

extension Context {
    /// Runs a tool, whose output goes where this command's goes. Stops if it fails.
    func run(_ tool: String, _ arguments: [String], in directory: URL? = nil, input: String? = nil) throws {
        let status = try self.status(of: tool, arguments, in: directory, input: input)
        if status != 0 { throw failure(of: tool, status: status) }
    }

    /// Runs a tool and returns its exit status. Its output goes where this command's goes.
    func status(of tool: String, _ arguments: [String], in directory: URL? = nil, input: String? = nil) throws -> Int32 {
        let process = try start(tool, arguments, in: directory, input: input, output: output)
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// Runs a tool and returns what it printed, without the line breaks at the end.
    func capture(_ tool: String, _ arguments: [String], in directory: URL? = nil, input: String? = nil,
                 allowing accepted: Set<Int32> = [0]) throws -> String {
        var text = Substring(String(decoding: try captureData(tool, arguments, in: directory, input: input, allowing: accepted), as: UTF8.self))
        while text.last == "\n" { text.removeLast() }
        return String(text)
    }

    /// Runs a tool and returns exactly what it printed.
    func captureData(_ tool: String, _ arguments: [String], in directory: URL? = nil, input: String? = nil,
                     allowing accepted: Set<Int32> = [0]) throws -> Data {
        let pipe = Pipe()
        let process = try start(tool, arguments, in: directory, input: input, output: pipe)
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        guard accepted.contains(process.terminationStatus) else {
            throw failure(of: tool, status: process.terminationStatus)
        }
        return data
    }

    /// Stops unless each tool is on the path, before any long work begins.
    func requireTools(_ tools: [String]) throws {
        let folders = (environment["PATH"] ?? "").split(separator: ":")
        for tool in tools where !folders.contains(where: { FileManager.default.isExecutableFile(atPath: "\($0)/\(tool)") }) {
            throw ScriptError("Required command not found: \(tool)")
        }
    }

    private func start(_ tool: String, _ arguments: [String], in directory: URL?, input: String?, output: Any) throws -> Process {
        let process = Process()
        // env finds the tool on this context's path, not on the path of this process.
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = [tool] + arguments
        process.currentDirectoryURL = directory ?? root
        process.environment = environment
        process.standardOutput = output
        process.standardError = errors
        if let input {
            // What is sent here is far smaller than a pipe holds, so this never blocks.
            let pipe = Pipe()
            try pipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try pipe.fileHandleForWriting.close()
            process.standardInput = pipe.fileHandleForReading
        } else {
            process.standardInput = FileHandle.nullDevice
        }
        try process.run()
        return process
    }

    /// Names the tool only: its arguments can hold settings that must not be printed.
    private func failure(of tool: String, status: Int32) -> ScriptError {
        ScriptError("\(tool) failed with status \(status).")
    }
}

// MARK: - Asking servers

extension Context {
    /// Makes a request that is safe to repeat, up to three times.
    func request<Answer>(_ body: () throws -> Answer) throws -> Answer {
        for delay in [5, 10] {
            do {
                return try body()
            } catch {
                warn("\(error)\nTrying again in \(delay)s.")
                wait(delay)
            }
        }
        return try body()
    }

    /// Makes a request of GitHub's API that is safe to repeat, and returns the answer.
    @discardableResult
    func gitHub(_ arguments: [String], input: String? = nil) throws -> String {
        try request { try capture("gh", ["api"] + arguments, input: input) }
    }

    /// Runs a Git command that reaches another repository, and returns what it printed. It
    /// never waits for a password, or for a connection that stalled.
    @discardableResult
    func remoteGit(_ arguments: [String]) throws -> String {
        let patient = setting(["GIT_TERMINAL_PROMPT": "0"])
        return try request {
            try patient.capture("git", ["-c", "http.lowSpeedLimit=1", "-c", "http.lowSpeedTime=20"] + arguments)
        }
    }

    /// This context with Git signed in to GitHub, and to no other server. Settings carry the
    /// token because anything on this Mac can read a command line.
    func signedIn(with token: String) -> Context {
        let credentials = Data("x-access-token:\(token)".utf8).base64EncodedString()
        return setting([
            "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "http.https://github.com/.extraheader",
            "GIT_CONFIG_VALUE_0": "Authorization: Basic \(credentials)",
        ])
    }

    /// Downloads with curl, and returns what it printed. It stops waiting for a server that
    /// does not answer, or for a download that stalled.
    func download(_ arguments: [String]) throws -> String {
        try request {
            try capture("curl", ["-fL", "--connect-timeout", "20", "--speed-limit", "1", "--speed-time", "20"] + arguments)
        }
    }
}

extension Context {
    /// Writes results to the file that GitHub names, for the workflow's later steps.
    func tellWorkflow(_ results: KeyValuePairs<String, String>) throws {
        guard let path = environment["GITHUB_OUTPUT"], !path.isEmpty else { return }
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        let file = try FileHandle(forWritingTo: URL(filePath: path))
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data(results.map { "\($0.key)=\($0.value)\n" }.joined().utf8))
    }
}

// MARK: - Files

/// True if anything is there, even a link that leads nowhere.
func isPresent(_ url: URL) -> Bool {
    (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
}

func requireFile(_ url: URL, _ label: String) throws {
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
        throw ScriptError("Missing \(label): \(url.path)")
    }
}

func makeFolder(_ url: URL) throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
}

func removeIfPresent(_ url: URL) throws {
    if isPresent(url) { try FileManager.default.removeItem(at: url) }
}

/// Runs `body` with a new, empty folder, and removes the folder afterward.
func withTemporaryFolder<Result>(_ body: (URL) throws -> Result) throws -> Result {
    let folder = FileManager.default.temporaryDirectory.appending(path: "swiftrip-tools-\(UUID().uuidString)")
    try makeFolder(folder)
    defer { try? FileManager.default.removeItem(at: folder) }
    return try body(folder)
}

func write(_ text: String, to url: URL) throws {
    try Data(text.utf8).write(to: url)
}

func readJSON<Value: Decodable>(_ type: Value.Type, from url: URL, _ label: String) throws -> Value {
    try requireFile(url, label)
    do {
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    } catch {
        throw ScriptError("Could not read the \(label) in \(url.path): \(error)")
    }
}
