# SwiftRip-Tools — Repository Instructions

Read the shared `AGENTS.md` first. The local folder is `SwiftRipTools`; the
GitHub repository is `fahlman/SwiftRip-Tools`.

## Purpose

- This repository builds, verifies, packages, and publishes HandBrakeCLI,
  libdvdcss, and their runtime support for SwiftRip. The app consumes completed
  artifacts; it must not depend on Homebrew, MacPorts, or local runtime libraries.
- Kind: command-line tools and the scripts that build them; there is no app or
  Swift package here. Platform: macOS on Apple silicon. Owner: Ryan
  (`fahlman`).
- Tools are built for Apple silicon (arm64) only. Intel was retired on
  2026-09-26 (fahlman/AgentGuidelines#3). Published Intel packages stay in their
  releases unchanged; `SOURCE_OFFER.md` lists the commit to rebuild each earlier
  release from.
- Key documents, to read before working here: `README.md`,
  `Notes/ArtifactLayout.md`, `SOURCE_OFFER.md`, and `SECURITY.md`.

## Toolchain

These tools are native upstream code built by zsh and build-system wrappers. The
scripts are zsh, some with Python inside, and the tests are Swift. Moving the
scripts to Swift, as the shared rules require, is #16.

- Minimum macOS: 27.0, set once as `SWIFTRIP_TOOLS_MIN_MACOS` in
  `Scripts/lib/common.zsh` and applied to HandBrakeCLI, its bundled libraries,
  and libdvdcss. Packages published before September 26, 2026 predate it.
- Architecture: arm64 only, set once as `TOOLS_ARCH` in the same file.
- Swift language mode: the native tools have no Swift sources. Test scripts in
  `Scripts/` run in the Swift 6 language mode.
- Compiler and SDK: the scripts pin neither. Record the Xcode, Apple Clang, and
  SDK actually used for each artifact build.
- Workflow toolchain: GitHub's `xcode-27` image (a public preview when adopted).
  Every Mac job runs `Scripts/select-xcode.zsh` after checkout. It is the only
  place the version is named: Xcode 27.3 (`27C47`), the newest release on
  2026-12-16. Image 20261216.0451 installs it at `Xcode_27.3.app`, a link to its
  `Xcode_27.3_Release_Candidate.app`; Apple's final 27.3 has the same build, so
  the build number is what the script checks. The image's default is older
  (27.1, `27A9275`, printed by CI on 2026-12-15), and runners still on image
  20261123.0387.2 lack 27.3, so the job fails there rather than build with
  another Xcode. Local commands use whatever `xcode-select` chooses.
- The deployment target is separate from the Xcode. `SWIFTRIP_TOOLS_MIN_MACOS`
  (27.0) in `Scripts/lib/common.zsh` is the only source, and both build scripts
  pass it explicitly. The candidate build of #18 (run 49967702053, head
  `1fdfbf8`) used Xcode 27.3 (`27C47`), Apple Clang 21.0.0 (`clang-2100.5.3.3`)
  and SDK 27.3, and its build records show minimum macOS 27.0. Moving to a newer
  Xcode or minimum is its own task.
- Local tools on 2026-12-21: Xcode 27.3 (`27C47`), Apple Clang 21.0.0
  (`clang-2100.5.3.3`), macOS SDK 27.3, and the Python 3.9.6 that comes with
  Xcode. This Mac had no Meson, Ninja, CMake, NASM, or pkg-config, so it could
  not build the tools.

Follow the shared latest-stable policy. Toolchain and deployment changes belong
in separate work, including any needed consumer compatibility updates. Dated
versions here are observations, not artifact pins.

## Commands

- `Scripts/bootstrap-tools.zsh` restores the pinned package, replacing existing
  artifacts. It builds only if the package cannot be downloaded, and stops if the
  package is wrong. `--force` builds from source.
- `Scripts/verify-swiftrip-tools.zsh` is the only check of finished tools, and
  building, packaging and restoring all run it. It checks the artifacts, linkage,
  and app-bundle loader path, that each binary contains only arm64, and that it
  loads only libraries macOS provides. It prints each binary's minimum macOS and
  SDK without enforcing them.
- `swift -swift-version 6 Scripts/test-verify-artifacts.swift` tests that check
  on small binaries it compiles; it runs none of them.
- `swift -swift-version 6 Scripts/test-package.swift` tests packaging on small
  stand-in files.
- `swift -swift-version 6 Scripts/test-library-licenses.swift` tests, on small
  stand-in archives, the script that writes `LIBRARY_LICENSES.md`. Each HandBrake
  build runs that script. It stops at a library whose license isn't recorded in it,
  and a build of the pinned commit also stops if the committed list is different.
- `swift -swift-version 6 Scripts/test-select-xcode.swift` tests how the workflows
  choose their Xcode.
- `Scripts/validate-repo.zsh` performs repository validation.
- `swift -swift-version 6 Scripts/test-automatic-update.swift` tests the scripts
  that find, prepare, publish, and restore the tools, with fakes and local
  repositories in place of everything remote; it publishes nothing.
- `Scripts/build-swiftrip-tools.zsh` builds both tools from source and verifies
  them. This Mac lacks the build tools, so build on GitHub instead:
  `gh workflow run prepare-tool-update.yml --ref <branch> -f handbrake_version=<version>`.
- `Scripts/package-swiftrip-tools.zsh` packages completed builds. Packaging or
  publication is distinct from source validation.
- `Scripts/prepare-tool-update.zsh` builds and packages a candidate, and writes it
  with its manifest, release notes and source pins to `PreparedToolUpdate/`.
- `Scripts/publish-swiftrip-tools.zsh` publishes that folder. It is the only code
  that makes a release: the automatic update runs it too. It stops if the release
  or its tag exists, and unless the folder was prepared from this checkout's
  commit, which must be the latest `main`. See Releases before running it.
- Launch: none. The tools run inside SwiftRip.

## Checks

GitHub runs `CI` on pull requests and pushes to `main`: the Xcode selector's
test, repository validation, the artifact verifier's test, the packaging test, the
library list's test, a fetch and verification of the pinned package, then the
publisher test. It builds no tools.

Match the checks to the path the change touches (shared rules, section 4). No
command here asks for every check on every commit.

- **Fast check, for changes that touch no build, package, or release behavior**
  (documentation, repository settings, workflow wiring, a toolchain note):
  `Scripts/validate-repo.zsh`. It checks whitespace in every tracked file, that no
  generated output is tracked, and shell syntax; it builds nothing. It reads the
  tracked files as they are in the working folder, so CI's clean checkout checks
  what is committed. It doesn't read untracked files, and a local edit can hide a
  fault that is already committed.
- **Publisher test**, for changes to any script it runs,
  `Scripts/lib/common.zsh`, or the release order:
  `swift -swift-version 6 Scripts/test-automatic-update.swift`. It runs against
  a fake `gh`, local repositories, and stand-ins for downloads and the build, so
  it publishes nothing and proves nothing about the real sources or builds.
- **One clean build**, for changes that can alter what is built: the build
  scripts, the source pins, the minimum macOS or Xcode. `Scripts/build-swiftrip-tools.zsh`
  already runs `Scripts/verify-swiftrip-tools.zsh`, so count that check once. A
  toolchain or minimum change needs that one build, not repeat runs. Where
  GitHub's runners can do it, use `Prepare Tool Update` instead of this Mac.
- **Verifier changes:** run its test, and verify the pinned package, as CI does.
- **Packaging changes:** run the packaging test,
  `swift -swift-version 6 Scripts/test-package.swift`, and check the candidate
  archive's contents and checksum, not a second run of the verifier.
- **Library list changes:** run its test, then one build of the pinned commit with
  `Prepare Tool Update`, which compares the committed list with what was built.
- **Manifest or download-URL changes:** run the pinned fetch from an empty
  package cache, as CI does (`Scripts/fetch-swiftrip-tools.zsh`). A
  native rebuild cannot validate a changed download.
- **Patch-helper changes:** check the helper on a disposable patch fixture. Source
  sync applies it, and both build routes consume an already patched fork.
- **Source pins:** `Manifest/sources.json` is the only place to write them. For a
  version pinned there, Prepare stops unless its tag names the pinned commit, and
  the fast check compares the versions with the package manifest and the HandBrake
  commit with the generated library list.
- **Reusing a result** needs the same commit, the same source pins, settings and
  dependencies, and the result must be a pass. An inconclusive or partial
  attempt does not count as one, and a later stage (a release, say) can need
  fresh proof even when nothing changed. Section 4 and register row 8 of the
  shared rules decide which checks still stand.
- **Mac scheduling:** the native build, `Scripts/bootstrap-tools.zsh` (with or
  without `--force`, since a failed download starts a native build), and the
  real-package fetch and verification run on this Mac only when scheduled under
  the shared reservation list and its scheduling rule in the shared
  guidelines. The fast check and the publisher test are light but follow the
  same schedule and any active reservation.

## Modules

- `Scripts/` owns the build and packaging workflow; `Manifest/` owns the package
  URL and checksum, and the source pins. `Build/`, `Artifacts/`, `Packages/`, and
  `PreparedToolUpdate/` contain generated outputs, including the sources each build
  checks out; do not treat them as source changes. A build removes its source when
  it ends, and stops if a copy is already there, which may hold someone's changes.
  `Source/` can hold copies from before #47, which nothing uses.
- `Scripts/lib/common.zsh` holds what the other scripts share. Scripts may use
  it and call one another; it depends on none of them.
- Packages used: none. The upstream sources are the pinned tags of the
  SwiftRip-HandBrake and SwiftRip-libdvdcss repositories.

## Tools

Where the commands' tools are, as found on 2026-12-21, and how to recover them.
This records locations and does not grant authority to install anything:

- Xcode, its command-line tools and the Metal toolchain: Xcode is
  `/Applications/Xcode.app` (`xcode-select -p`). `clang`, `gcc`, `git`,
  `install_name_tool`, `lipo`, `make`, `otool`, `python3`, `swift`,
  `vtool` and `xcodebuild` are `/usr/bin` shims into it. Recover with Apple's
  Xcode release that matches the recorded build;
  `xcodebuild -downloadComponent MetalToolchain` fetches the Metal toolchain, as
  the build workflows do.
- macOS itself: `/bin/zsh`, and in `/usr/bin`: `awk`, `base64`, `curl`, `file`,
  `gzip`, `plutil`, `sed`, `shasum`, `tar` and `xcrun`. If one is missing or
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
  - `Upstream Updates`, by schedule, by hand, or as a rerun: only the workflow's
    disabled state, set with `gh workflow disable upstream-updates.yml`. The job
    reads no switch of its own. Nobody has tested whether that state also stops
    a rerun, or a start by hand on an older branch or tag, and both run their own
    older copy of the workflow. Don't rely on it alone.
  - `Scripts/automatic-upstream-update.zsh`, run by hand with a token in
    `SWIFTRIP_AUTOMATION_TOKEN` or `GITHUB_TOKEN`: no switch. This is the script
    the workflow runs. It never reads the workflow's state, so it publishes even
    while the workflow is disabled.
  - `Scripts/publish-swiftrip-tools.zsh`, run by hand: no switch.
- **Written hold.** Only Ryan's approval holds the two scripts without a switch.
  Never run either on the real repository, or make a release or its tag any other
  way, before he approves that release. The publisher test runs both with fakes
  and is safe.
- `Scripts/sync-upstream-sources.zsh` publishes no release, but without
  `--dry-run` it pushes source tags to the two forks. It needs the same approval.
- `Upstream Updates`, or its script, can create source tags, build packages,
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
  license, then record it in `Scripts/write-library-licenses.swift`.
- Keep packages checksum-pinned. Updates must keep the consumer manifest,
  published assets, notices, and source offer consistent.
- Follow `SECURITY.md` for private vulnerability reporting. Preserve the exact
  source and license trail for every published executable package.
