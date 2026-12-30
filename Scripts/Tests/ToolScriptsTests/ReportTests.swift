import Foundation
import Testing
@testable import ToolScripts

/// The issue that Upstream Updates opens when an update fails. These read the workflow and
/// run the report's own script, with a stand-in for `gh`. Only GitHub can decide when the
/// report's job runs.
struct ReportTests {
    let otherJobs: Set<String>
    let report: Substring

    init() throws {
        let jobs = try splitJobs(of: text(of: repositoryRoot.appending(path: ".github/workflows/upstream-updates.yml")))
        report = try #require(jobs.last { $0.hasPrefix("  report-failure:") })
        otherJobs = Set(jobs.compactMap { $0.firstMatch(of: #/^  ([a-z-]+):/#).map { String($0.1) } }).subtracting(["report-failure"])
    }

    /// When one job fails, GitHub only skips those after it, so a job left out here could
    /// fail unseen.
    @Test func `the report looks at every other job`() throws {
        let needed = try #require(report.firstMatch(of: #/\n    needs: \[(.+)\]\n/#)?.1)
        #expect(Set(needed.split(separator: ", ").map(String.init)) == otherJobs)
    }

    @Test(arguments: ["check", "tag-sources", "build", "publish"], [nil, "7"])
    func `a failed update is reported with every job's result and a link to its run`(failed: String, openIssue: String?) throws {
        let order = ["check", "tag-sources", "build", "publish"], position = try #require(order.firstIndex(of: failed))
        let results = order.indices.map { $0 < position ? "success" : $0 == position ? "failure" : "skipped" }
        let versions = failed == "check" ? ["not read", "not read"] : ["99.0.0", "9.9.9"]

        let request = try requestMade(after: Dictionary(uniqueKeysWithValues: zip(order, results)),
                                      reading: failed == "check" ? nil : (handbrake: versions[0], libdvdcss: versions[1]), openIssue: openIssue)
        let opening = openIssue.map { "issue\ncomment\n\($0)" } ?? "issue\ncreate\n--title\nAutomatic SwiftRip upstream update failed"
        #expect(request == """
            \(opening)
            --body
            The automatic SwiftRip upstream update failed.

            - Version check: \(results[0])
            - Source tags: \(results[1])
            - Build: \(results[2])
            - Release: \(results[3])
            - HandBrake: \(versions[0])
            - libdvdcss: \(versions[1])

            Inspect the failed workflow run before rerunning it:
            https://github.test/owner/name/actions/runs/1/attempts/2

            """)
    }

    /// What the report asks `gh` to write, one argument to a line, when the jobs ended with
    /// these results.
    private func requestMade(after results: [String: String], reading versions: (handbrake: String, libdvdcss: String)?,
                             openIssue: String?) throws -> String {
        // What the workflow's expressions mean.
        var values = ["github.token": "job-token", "github.server_url": "https://github.test", "github.repository": "owner/name",
                      "github.run_id": "1", "github.run_attempt": "2"]
        for (job, result) in results { values["needs.\(job).result"] = result }
        values["needs.check.outputs.latest_handbrake_version"] = versions?.handbrake
        values["needs.check.outputs.latest_libdvdcss_version"] = versions?.libdvdcss

        let parts = report.split(separator: "\n        run: |\n")
        try #require(parts.count == 2)
        let settings = try parts[0].matches(of: #/\n          ([A-Z_]+): (.+)/#).map { setting in
            let value = try setting.2.replacing(#/\$\{\{ (\S+)(?: \|\| '(.+?)')? \}\}/#) { expression in
                try #require(values[String(expression.1)] ?? expression.2.map { String($0) }, "\(expression.1) means nothing")
            }
            return "\(setting.1)=\(value)"
        }
        let script = parts[1].split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingPrefix("          ") }

        return try withTemporaryFolder { folder in
            try place(openIssue ?? "", at: folder.appending(path: "open-issue"))
            try place("""
                #!/bin/zsh
                if [[ "$1 $2" == "issue list" ]]; then cat open-issue; else print -rl -- "$@" >> request; fi
                """, at: folder.appending(path: "gh"), executable: true)
            try place(script.joined(separator: "\n"), at: folder.appending(path: "report.sh"))
            let result = try runTool(["env", "PATH=\(folder.path):/usr/bin:/bin"] + settings + ["/bin/bash", "-e", "report.sh"], in: folder)
            try #require(result.succeeded, "\(result)")
            return try text(of: folder.appending(path: "request"))
        }
    }
}
