#!/bin/zsh
# For comparison only, and never merged. It takes one part of the change away at a time and
# expects the named test to fail. It is zsh because it edits the Swift it would be built from.
cd ${0:A:h}; S=Scripts/Sources/ToolScripts U=.github/workflows/upstream-updates.yml; typeset -i bad=0
without() { # what, suite, the test that must fail, file, sed program
    git checkout -q -- Scripts .github; sed -i '' -E "$5" $4
    if git diff --quiet; then echo "NOT CHANGED: $1"; bad+=1; return; fi
    swift test --package-path Scripts --filter "$2" > out.log 2>&1; local r=$?
    if ! grep -q 'Test run with' out.log; then echo "DID NOT RUN: $1"; tail -20 out.log; bad+=1; return; fi
    if (( r )) && grep -qF "✘ Test \"$3\"" out.log; then echo "ok, fails without it: $1"; else echo "STILL PASSES: $1 (exit $r)"; grep '✘ Test "' out.log | head; bad+=1; fi
}
echo "== everything in place"; swift test --package-path Scripts 2>&1 | grep -E 'warning:|✘|Test run with'; (( pipestatus[1] )) && exit 1
signed='HandBrake must have signed the release' settings='each step gets only the settings it uses' package='only the package is taken from a prepared folder'
without 'the signature check' SourceTests $signed $S/SyncSources.swift 's/guard answer == "true .*" else/guard answer != nil || answer == nil else/'
without "the name in the signed tag" SourceTests $signed $S/SyncSources.swift 's/guard answer == "true .*" else/guard answer?.hasPrefix("true ") == true else/'
without 'a build without tokens' PublishTests 'publishing by hand follows the same steps' $S/Build.swift '/"SWIFTRIP_AUTOMATION_TOKEN": nil/d'
without 'the second look at the source tags' PublishTests 'a prepared folder that disagrees with itself is not published' $S/Publish.swift 's/_ = try context.taggedSource\(.*/_ = tool/'
without "the publisher's own notes" PublishTests $package $S/Publish.swift 's/"body=.*releaseNotes\(for: sources, manifest\)\)"/"body=\\((try? String(contentsOf: update.releaseNotes, encoding: .utf8)) ?? "")"/'
without "the publisher's own pins" PublishTests $package $S/Publish.swift 's/try sources.write\(to: context.sourcesFile\)/try Data(contentsOf: update.sources).write(to: context.sourcesFile)/'
without 'a sign-in for GitHub only' PublishTests $settings $S/Context.swift 's/"http.https:\/\/github.com\/.extraheader"/"http.extraheader"/'
without "the job's own token for publishing" PublishTests $settings $U '/id: publish/,/HANDBRAKE/s/github.token/secrets.SWIFTRIP_AUTOMATION_TOKEN/'
without 'the right name for a result' PublishTests 'the release, branch and notice share one recorded commit' $U 's/steps.publish.outputs.release/steps.publish.outputs.name/'
without 'comparing the files themselves' PublishTests 'only the branch'"'"'s latest commit is ever published' $S/Checkout.swift 's/try withNewIndex\(holding: "HEAD"\) \{ try \$0\.capture(.*) \}$/try capture\1/'
without 'moving the checkout only from where it started' PublishTests 'a commit that takes the pins with something else is not published' $S/Publish.swift 's/"update-ref", "HEAD", revision, start/"update-ref", "HEAD", revision/'
without 'new files when preparing' PublishTests 'a prepared folder that disagrees with itself is not published' $S/Prepare.swift 's/uncommittedChanges\(\)\.isEmpty/capture("git", ["diff", "HEAD"]).isEmpty/'
sources='a build uses only the pinned source, and leaves any other copy alone'
without 'stopping at a source copy that is already there' PrepareTests $sources $S/Build.swift 's/guard !isPresent\(source\) else/guard !isPresent(source) || true else/'
without 'removing its own source copy' PrepareTests $sources $S/Build.swift '/defer \{ try\? FileManager.default.removeItem\(at: source\) \}/d'
git checkout -q -- Scripts .github; echo "problems: $bad"; exit $(( bad > 0 ))
