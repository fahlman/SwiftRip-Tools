# SwiftRip-Tools — Repository Instructions

Read the shared `AGENTS.md` first. The local folder is `SwiftRipTools`; the
GitHub repository is `fahlman/SwiftRip-Tools`.

## Purpose

- This repository builds, verifies, packages, and publishes HandBrakeCLI,
  libdvdcss, and their runtime support for SwiftRip. The app consumes completed
  artifacts; it must not depend on Homebrew, MacPorts, or local runtime libraries.
- Kind: command-line tools, and the Swift package in `Scripts/` that builds them;
  there is no app here. Platform: macOS on Apple silicon. Owner: Ryan (`fahlman`).
- Tools are built for Apple silicon (arm64) only. Intel was retired on
  2026-09-26 (fahlman/AgentGuidelines#3). Published Intel packages stay in their
  releases unchanged; `SOURCE_OFFER.md` lists the commit to rebuild each earlier
  release from.
- Key documents, to read before working here: `README.md`,
  `Notes/ArtifactLayout.md`, `SOURCE_OFFER.md`, and `SECURITY.md`.

## Toolchain

These tools are native upstream code. The Swift package in `Scripts/` runs their own
build systems, and packages, checks and publishes the results. Three zsh scripts
remain, and each says why at its top: `select-xcode.zsh` chooses the toolchain before
Swift can run, and SwiftRip's source offer links to `build-libdvdcss.zsh` and
`build-swiftrip-tools.zsh`.

- Minimum macOS: 27.0, set once as `minimumMacOS` in
  `Scripts/Sources/ToolScripts/Settings.swift` and applied to HandBrakeCLI, its
  bundled libraries, and libdvdcss. Packages published before September 26, 2026
  predate it. `Scripts/Package.swift` names the same minimum for the scripts
  themselves; change both together.
- Architecture: arm64 only, set once as `architecture` in `Settings.swift`.
- Swift language mode: 6, for the package in `Scripts/`. The native tools have no
  Swift sources.
- Compiler and SDK: the package needs Swift 6.4 or newer. Nothing pins the compiler or
  SDK for the native tools, so record the Xcode, Apple Clang, and SDK actually used
  for each artifact build.
- Workflow toolchain: GitHub's `xcode-27` image (a public preview when adopted).
  Every Mac job runs `Scripts/select-xcode.zsh` after checkout. It is the only
  place the version is named: Xcode 27.3 (`27C47`), the newest release on
  2026-12-16. Image 20261216.0451 installs it at `Xcode_27.3.app`, a link to its
  `Xcode_27.3_Release_Candidate.app`; Apple's final 27.3 has the same build, so
  the build number is what the script checks. The image's default is older
  (27.1, `27A9275`, printed by CI on 2026-12-15), and runners still on image
  20261123.0387.2 lack 27.3, so the job fails there rather than build with
  another Xcode. Local commands use whatever `xcode-select` chooses.
- The deployment target is separate from the Xcode. `minimumMacOS` (27.0) in
  `Settings.swift` is the only source for the native tools, and both builds are given
  it explicitly. The candidate build of #18 (run 49967702053, head `1fdfbf8`) used
  Xcode 27.3 (`27C47`), Apple Clang 21.0.0 (`clang-2100.5.3.3`) and SDK 27.3, and its
  build records show minimum macOS 27.0. Moving to a newer Xcode or minimum is its
  own task.
- Local tools on 2026-12-21: Xcode 27.3 (`27C47`), Swift 6.4.4, Apple Clang 21.0.0
  (`clang-2100.5.3.3`), and macOS SDK 27.3. This Mac had no Meson, Ninja, CMake,
  NASM, or pkg-config, so it could not build the tools.

Follow the shared latest-stable policy. Toolchain and deployment changes belong
in separate work, including any needed consumer compatibility updates. Dated
versions here are observations, not artifact pins.

## Commands

Every command but the tests is `swift run --package-path Scripts swiftrip-tools
<command>`, run from anywhere in this repository. `--help` lists them with their
options. A command written wrongly does nothing and exits with 64.

- `bootstrap` restores the pinned package, replacing existing artifacts. It builds
  only if the package cannot be downloaded, and stops if the package is wrong.
  `--force` builds from source. `fetch` is the same but never builds.
- `verify` is the only check of finished tools, and building, packaging and restoring
  all run it. It checks the artifacts, linkage, and app-bundle loader path, that each
  binary contains only arm64, and that it loads only libraries macOS provides. It
  prints each binary's minimum macOS and SDK without enforcing them.
- `validate` performs repository validation.
- `build` builds both tools from source and verifies them. Building HandBrake also
  lists the libraries in it. It stops at a library whose license isn't recorded, and
  a build of the pinned commit also stops if `LIBRARY_LICENSES.md` is different. This
  Mac lacks the build tools, so build on GitHub instead:
  `gh workflow run prepare-tool-update.yml --ref <branch> -f handbrake_version=<version>`.
- `package` packages completed builds. Packaging or publication is distinct from
  source validation.
- `check-updates` compares the pins with the newest upstream releases.
- `prepare` builds and packages a candidate, and writes it with its manifest, release
  notes, library list and source pins to `PreparedToolUpdate/`. It stops if a source tag
  doesn't name the commit given, or the pinned one.
- `check-release` stops unless a release of the given versions could be published from
  this checkout. It changes nothing.
- `publish` publishes the package in that folder, and builds nothing. It is the only
  code that makes a release: the automatic update runs it too. It writes the pins and
  the release's notes itself. Only the package, and the list of the libraries in it,
  come from the folder. It is given the source commits that `sync-sources` printed. It
  stops if the release or its tag exists. It also stops unless the folder was prepared from
  this checkout's commit, which must be the latest `main`, and from those source commits,
  which the source tags must still name. See Releases before running it, `sync-sources` or
  `notify-swiftrip`.
- `swift test --package-path Scripts` tests all of the above, and
  `Scripts/select-xcode.zsh`. The real commands run in throwaway copies of this
  repository, with fakes and local repositories in place of everything remote and
  small stand-ins for the two tools. It publishes nothing. Add `--filter` with a
  suite's name, such as `PublishTests`, to run part of it.
- Launch: none. The tools run inside SwiftRip.

## Checks

GitHub runs `CI` on pull requests and pushes to `main`: repository validation, the
script tests, then a fetch and verification of the pinned package. It builds none of
the native tools. An automatic update's own push to `main` doesn't start it: GitHub
starts nothing for a push made with a job's own token. SwiftRip checks that package when
it takes it, and the next pull request here does too.

Match the checks to the path the change touches (shared rules, section 4). No
command here asks for every check on every commit.

- **Fast check, for changes that touch no build, package, or release behavior**
  (documentation, repository settings, workflow wiring, a toolchain note):
  `swiftrip-tools validate`. It checks whitespace in every tracked file, that no
  generated output is tracked, shell syntax, and that both manifests and the library
  list are readable and agree. It reads the tracked files as they are in the working
  folder, so CI's clean checkout checks what is committed. It doesn't read untracked
  files, and a local edit can hide a fault that is already committed.
- **Script tests**, for changes to anything in `Scripts/`:
  `swift test --package-path Scripts`. They prove nothing about the real sources,
  builds, downloads or GitHub.
- **One clean build**, for changes that can alter what is built: building
  (`Build.swift`, `SourceTags.swift`), the source pins, the minimum macOS or Xcode.
  Building already verifies the tools, so count that check once. A toolchain or
  minimum change needs that one build, not repeat runs. Where GitHub's runners can do
  it, use `Prepare Tool Update` instead of this Mac.
- **Library list changes** (`LibraryLicenses.swift`): also one build of the pinned
  commit, which compares the committed list with what was built.
- **Verifier changes:** also verify the pinned package, as CI does.
- **Packaging changes:** also check a candidate archive's contents and checksum, not a
  second run of the verifier.
- **Manifest or download-URL changes:** run the pinned fetch from an empty package
  cache, as CI does (`swiftrip-tools fetch`). A native rebuild cannot validate a
  changed download.
- **Source pins:** `Manifest/sources.json` is the only place to write them. For a
  version pinned there, Prepare stops unless its tag names the pinned commit, and
  the fast check compares the versions with the package manifest and the HandBrake
  commit with the generated library list.
- **Reusing a result** needs the same commit, the same source pins, settings and
  dependencies, and the result must be a pass. An inconclusive or partial
  attempt does not count as one, and a later stage (a release, say) can need
  fresh proof even when nothing changed. Section 4 and register row 8 of the
  shared rules decide which checks still stand.
- **Mac scheduling:** every command here, the tests and the fast check included,
  first compiles the package in `Scripts/`, so on this Mac each follows the shared
  reservation list and its scheduling rule in the shared guidelines. `bootstrap` (with
  or without `--force`, since a failed download starts a native build), `build`,
  `prepare` and the real-package fetch are the long ones.

## Modules

- `Scripts/` is a Swift package that owns the build, packaging and release workflow;
  `Manifest/` owns the package URL and checksum, and the source pins. `Build/`,
  `Artifacts/`, `Packages/`, and `PreparedToolUpdate/` contain generated outputs,
  including the sources each build checks out; do not treat them as source changes.
  A build removes its source when it ends, and stops if a copy is already there, which
  may hold someone's changes.
  `Source/` can hold copies from before #47, which nothing uses.
- In the package, `ToolScripts` holds everything the commands do and
  `swiftrip-tools` only starts them. `Commands.swift` alone reads the command line.
  `Settings.swift` holds what every step agrees on, `Release.swift` the versions, pins
  and names, `Context.swift` how tools are run, and `Checkout.swift` how this checkout
  is compared with its commit. Each other file is one step, and uses those four and the
  steps before it.
- `Context` is the only way to run another program or to reach a source repository, so
  the tests can replace either. It carries a token in settings, never on a command line.
- Reach GitHub's API with its `gitHub`, another repository with `remoteGit`, and a download
  with `download`. Each repeats a request that failed, up to three times, so give it only
  what is safe to repeat. The tests fail every request of an update once.
- `Upstream Updates` runs the steps of an automatic update as jobs on separate runners,
  each with only the access it needs. The jobs that tag and publish don't build the
  tools, and publishing takes only the package and the list of the libraries in it from
  the build. The job that tags the sources gives the other two the commits, and they use no
  others. The tests read that workflow and run its commands with the settings it gives each.
  Keep every value it passes to a command in `env:`.
- Packages used: none. The upstream sources are the pinned tags of the
  SwiftRip-HandBrake and SwiftRip-libdvdcss repositories.

## Tools

Where the commands' tools are, as found on 2026-12-21, and how to recover them.
This records locations and does not grant authority to install anything:

- Xcode, its command-line tools and the Metal toolchain: Xcode is
  `/Applications/Xcode.app` (`xcode-select -p`). `clang`, `gcc`, `git`,
  `install_name_tool`, `lipo`, `make`, `otool`, `swift`, `vtool` and `xcodebuild` are
  `/usr/bin` shims into it. Recover with Apple's Xcode release that matches the
  recorded build;
  `xcodebuild -downloadComponent MetalToolchain` fetches the Metal toolchain, as
  the build workflows do.
- macOS itself: `/bin/zsh`, and in `/usr/bin`: `curl`, `diff`, `env`, `file`, `gzip`,
  `tar` and `xcrun`; the tests also use `awk`, `sed` and `shasum`. If one is missing or
  damaged, only reinstalling macOS restores it, so ask Ryan.
- GitHub CLI: `/opt/local/bin/gh`, the MacPorts `gh` package. Reinstalling it
  needs an administrator, so ask Ryan.
- Native build tools (autoconf, automake, cmake, libtool, meson, nasm, ninja,
  pkg-config, yasm): absent from this Mac, which also has no Homebrew. GitHub's
  runners install them with Homebrew in Prepare Tool Update, so native builds
  go there rather than to this Mac.

## Releases

- Every release needs Ryan's approval, and that binds even where no switch works.
  No release process is recorded as approved.
- Paths that can publish, and what holds each (full map: #22):
  - `Upstream Updates`, by schedule, by hand, or as a rerun: the workflow's
    disabled state, set with `gh workflow disable upstream-updates.yml`, and the
    `release` environment, where its publish job waits for approval. Nobody has
    tested whether the disabled state also stops a rerun, or a start by hand on an
    older branch or tag. Both run their own older copy of the workflow, which may
    not wait. Don't rely on either alone.
  - `swiftrip-tools publish`, run by hand: no switch. This is the command the workflow
    runs. It never reads the workflow's state, so it publishes even while the workflow
    is disabled.
  - `swiftrip-tools notify-swiftrip`, run by hand: no switch here. It publishes
    nothing. SwiftRip then opens a pull request that takes the package, unless its own
    workflow is disabled.
  - The zsh scripts these replaced, in a checkout of an older commit: no switch.
- **Written hold.** Only Ryan's approval holds the commands without a switch.
  Never run one on the real repository, or make a release or its tag any other
  way, before he approves that release. The tests run them with fakes and are safe.
- **Approving a waiting update.** Only Ryan approves or rejects one, on the run's page
  on GitHub. An agent never does, with any tool, even though it uses his account. By
  then the source tags are made and the tools are built, but nothing is published. Don't
  merge into `main` while one waits: publishing would stop, and the update would have to
  run again. A rejected run counts as failed and is recorded like any other failure.
- `check-release` and `publish` stop unless the `release` environment has a required
  reviewer, because a job doesn't wait for one without. Only Ryan changes that
  environment. `gh api repos/fahlman/SwiftRip-Tools/environments/release` shows its rules.
- `swiftrip-tools sync-sources` publishes no release, but without
  `--dry-run` it pushes source tags to the two forks. It needs the same approval.
- `Upstream Updates` can create source tags, build packages,
  publish releases, push to `main`, and dispatch updates to SwiftRip. It is not
  a read-only version check. Never assume it is paused: on 2026-12-09 GitHub
  reported it disabled for inactivity, and on 2026-12-10 it reported it active
  again (#14). Check the live state with `gh api
  repos/fahlman/SwiftRip-Tools/actions/workflows/upstream-updates.yml`.
  Enabling, disabling, or running it needs Ryan's OK. It tags the commit that
  records the pins, and pushes it to `main` only after the release is verified.
  Release tags created before #17 can record the previous tool pins; do not move
  them.
- `Prepare Tool Update` is not a release path. It is started by hand, and builds
  and uploads candidate packages without publishing.
- Package and release names, and the release tags, are
  `handbrake-<version>-libdvdcss-<version>-macos-<minimum macOS>`. Never replace
  a published package file: SwiftRip pins packages by checksum. Older tags have
  no `-macos-` part, and the first is `swiftrip-tools-1`.

## Project rules

- Preserve exact upstream/fork revision checks and the app-relative libdvdcss
  loader patch. The pins are in `Manifest/sources.json`; documents point to it and
  don't repeat them.
- `LIBRARY_LICENSES.md` is generated, and is the one document that repeats a pin.
  For a library that a new HandBrake adds, or a license file that moved, read the
  license, then record it in `LibraryLicenses.swift`.
- Keep packages checksum-pinned. Updates must keep the consumer manifest,
  published assets, notices, and source offer consistent.
- Follow `SECURITY.md` for private vulnerability reporting. Preserve the exact
  source and license trail for every published executable package.
