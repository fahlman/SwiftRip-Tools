import Foundation
import Testing
@testable import ToolScripts

extension Sandbox {
    /// Does what the Upstream Updates workflow does, by reading it. Every job starts from a new
    /// checkout of the commit the run started at, and runs this package's commands with just
    /// the settings and results that the workflow gives each. It stops at the first failure,
    /// and at a job that waits for an approval it doesn't get. `beforeJob` is called with the
    /// name of each job, right before it starts.
    func updateAutomatically(adding settings: [String: String] = [:], isApproved: Bool = true,
                             beforeJob: (String) throws -> Void = { _ in }) throws -> Outcome {
        let workflow = try text(of: repositoryRoot.appending(path: ".github/workflows/upstream-updates.yml"))
        let start = try head(), artifact = root.appending(path: "artifact-\(UUID().uuidString)")
        // What the workflow's expressions mean.
        var values = ["secrets.SWIFTRIP_AUTOMATION_TOKEN": "automation-token", "github.token": "job-token"]
        var all = Outcome(status: 0, output: "")

        let jobs = try #require(workflow.split(separator: "\njobs:\n").last).split(separator: #/\n(?=  [a-z-]+:\n)/#)
        for job in jobs {
            let name = try #require(job.firstMatch(of: #/^  ([a-z-]+):/#)?.1)
            if let condition = job.firstMatch(of: #/\n    if: (needs\.\S+) == '(\w+)'/#), values[String(condition.1)] != String(condition.2) { continue }
            if job.contains("\n    environment: \(Settings.releaseEnvironment)\n"), !isApproved { return all }
            try beforeJob(String(name))
            let checkout = try freshCheckout()
            try git("reset", "--quiet", "--hard", start, in: checkout)
            let folder = checkout.appending(path: "PreparedToolUpdate")

            for step in job.split(separator: "\n      - name: ").dropFirst() {
                if step.contains("uses: actions/upload-artifact@") { try FileManager.default.copyItem(at: folder, to: artifact) }
                if step.contains("uses: actions/download-artifact@") { try FileManager.default.copyItem(at: artifact, to: folder) }
                guard let command = step.firstMatch(of: #/swiftrip-tools ((?:[^\n\\]|\\\n)+)/#)?.1 else { continue }

                var given = settings
                for setting in step.matches(of: #/\n          ([A-Z_]+): \$\{\{ (\S+) \}\}/#) {
                    let value: String = try #require(values[String(setting.2)], "\(setting.2) means nothing in \(name)")
                    given[String(setting.1)] = value
                }
                let words = try command.replacing("\\\n", with: " ").split(separator: " ").map { word in
                    guard let variable = word.wholeMatch(of: #/"\$([A-Z_]+)"/#) else { return String(word) }
                    return try #require(given[String(variable.1)], "\(word) is not set in \(name)")
                }
                let results = root.appending(path: "results-\(UUID().uuidString)")
                given["GITHUB_OUTPUT"] = results.path
                let result = try run(words, in: checkout) { $0.environment.merge(given) { $1 } }
                all = Outcome(status: result.status, output: all.output + result.output)
                guard result.succeeded else { return all }

                guard let id = step.firstMatch(of: #/\n        id: (\S+)/#)?.1, isPresent(results) else { continue }
                for line in try text(of: results).split(separator: "\n") {
                    let parts = line.split(separator: "=", maxSplits: 1)
                    values["steps.\(id).outputs.\(parts[0])"] = String(parts[1])
                }
            }
            for output in job.matches(of: #/\n      (\w+): \$\{\{ (steps\.\S+) \}\}/#) {
                values["needs.\(name).outputs.\(output.1)"] = values[String(output.2)]
            }
        }
        return all
    }
}
