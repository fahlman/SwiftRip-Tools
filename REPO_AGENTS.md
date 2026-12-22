# SwiftRip-Tools — Repository Instructions

Read the shared `AGENTS.md` first. The local folder is `SwiftRipTools`; the
GitHub repository is `fahlman/SwiftRip-Tools`. Read `README.md`,
`Notes/ArtifactLayout.md`, `SOURCE_OFFER.md`, and `SECURITY.md`.

## Ownership and artifacts

- This repository builds, verifies, packages, and publishes HandBrakeCLI,
  libdvdcss, and their runtime support for SwiftRip. The app consumes completed
  artifacts; it must not depend on Homebrew, MacPorts, or local runtime libraries.
- `Scripts/` owns the build and packaging workflow; `Manifest/` owns package
  URLs and checksums. `Source/`, `Build/`, `Artifacts/`, `Packages/`, and
  `PreparedToolUpdate/` contain source workspaces or generated outputs; do not
  treat generated binaries as source changes. A build checks out its source in
  `Build/` and removes it when it ends. It stops if a copy is already there, which
  may hold someone's changes.
- Preserve exact upstream/fork revision checks and the app-relative libdvdcss
  loader patch. Verify the pins in the current scripts and manifests rather than
  treating a README version as proof of the revision being built.
- Tools are built for Apple silicon (arm64) only. Intel was retired on
  2026-09-26 (fahlman/AgentGuidelines#3). Published Intel packages stay in their
  releases unchanged; `SOURCE_OFFER.md` lists the commit to rebuild each earlier
  release from.
- Keep packages checksum-pinned. Updates must keep the consumer manifest,
  published assets, notices, and source offer consistent.
- Package and release names are
  `handbrake-<version>-libdvdcss-<version>-macos-<minimum macOS>`. Never replace
  a published package file: SwiftRip pins packages by checksum.

## Existing commands

- `Scripts/bootstrap-tools.zsh` verifies existing artifacts, else fetches the
  pinned package, else builds. `--force` builds from source.
- `Scripts/verify-swiftrip-tools.zsh` checks the generated artifacts, linkage,
  and app-bundle loader path, and that each binary contains only arm64. It
  prints each binary's minimum macOS and SDK without enforcing them.
- `swift -swift-version 6 Scripts/test-verify-artifacts.swift` tests that check
  on small binaries it compiles; it runs none of them.
- `Scripts/validate-repo.zsh` performs repository validation.
- `swift -swift-version 6 Scripts/test-automatic-update.swift` tests the
  automatic publisher's commit and release order, and that the manual script
  replaces nothing, with a fake `gh`; it publishes nothing.
- `Scripts/package-swiftrip-tools.zsh` packages completed builds;
  `Scripts/publish-swiftrip-tools.zsh` publishes them. Packaging or publication
  is distinct from source validation. The publish script stops instead of
  replacing a file the release already has.
- GitHub workflows:
  - `CI` runs on pull requests and pushes to `main`: the Xcode selector's test,
    repository validation, the artifact verifier's test, a fetch and verification
    of the pinned package, then the release-order test. It builds no tools.
  - `Prepare Tool Update` is started by hand. It builds and uploads candidate
    packages without publishing.
  - `Upstream Updates` can create source tags, build packages, publish releases,
    push to `main`, and dispatch updates to SwiftRip. It is not a read-only
    version check. Never assume it is paused: on 2026-12-09 GitHub reported it
    disabled for inactivity, and on 2026-12-10 it reported it active again
    (#14). Check the live state with
    `gh api repos/fahlman/SwiftRip-Tools/actions/workflows/upstream-updates.yml`.
    Enabling, disabling, or running it needs Ryan's OK. It tags the
    commit that records the pins, and pushes it to `main` only after the
    release is verified. Release tags created before this change
    can record the previous tool pins; do not move them.
- Paths that can publish, and what holds each (full map: #22). Every release needs
  Ryan's approval, and that binds even where no switch works:
  - `Upstream Updates`, by schedule, by hand, or as a rerun: only the workflow's
    disabled state, set with `gh workflow disable upstream-updates.yml`. The job
    reads no switch of its own. Nobody has tested whether that state also stops
    a rerun, or a start by hand on an older branch or tag, and both run their own
    older copy of the workflow. Don't rely on it alone.
  - `Scripts/publish-swiftrip-tools.zsh`, run by hand: no switch.
- Follow `SECURITY.md` for private vulnerability reporting. Preserve the exact
  source and license trail for every published executable package.

## Checking a change

Match the checks to the path the change touches (shared rules, section 4). No
command here asks for every check on every commit.

- **Fast check, for changes that touch no build, package, or release behavior**
  (documentation, repository settings, workflow wiring, a toolchain note):
  `Scripts/validate-repo.zsh`. It checks unstaged whitespace, that no generated
  output is tracked, and shell syntax; it builds nothing. On a clean checkout it
  cannot see whitespace in committed changes.
- **Publisher test**, for changes to any script it runs,
  `Scripts/lib/common.zsh`, or the release order:
  `swift -swift-version 6 Scripts/test-automatic-update.swift`. It runs against
  a fake `gh`, a local `origin` and a stand-in for source sync and package
  preparation, so it publishes nothing and proves nothing about sources or
  builds.
- **One clean build**, for changes that can alter what is built: the build
  scripts, the source pins, the minimum macOS or Xcode. `Scripts/build-swiftrip-tools.zsh`
  already runs `Scripts/verify-swiftrip-tools.zsh`, so count that check once. A
  toolchain or minimum change needs that one build, not repeat runs. Where
  GitHub's runners can do it, use `Prepare Tool Update` instead of this Mac.
- **Verifier changes:** run its test, and verify the pinned package, as CI does.
- **Packaging changes:** check the candidate archive's contents and checksum, not
  a second run of the verifier.
- **Manifest or download-URL changes:** run the pinned fetch from an empty
  package cache, as CI does (`Scripts/fetch-swiftrip-tools.zsh --arch arm64`). A
  native rebuild cannot validate a changed download.
- **Patch-helper changes:** check the helper on a disposable patch fixture. Source
  sync applies it, and both build routes consume an already patched fork.
- **Source pins:** Prepare passes resolved tag commits as overrides, so a wrong
  default commit in a build script can still pass it. Check the pins in the
  scripts and manifests themselves.
- **Reusing a result** needs the same commit, the same source pins, settings and
  dependencies, and the result must be a pass. An inconclusive or partial
  attempt does not count as one, and a later stage (a release, say) can need
  fresh proof even when nothing changed. Section 4 and register row 8 of the
  shared rules decide which checks still stand.
- **Mac scheduling:** the native build, `Scripts/bootstrap-tools.zsh` (with or
  without `--force`, since a failed fetch starts a native build), and the
  real-package fetch and verification run on this Mac only when scheduled under
  the shared reservation list and its scheduling rule in the shared
  guidelines. The fast check and the publisher test are light but follow the
  same schedule and any active reservation.

## Toolchain and platforms

These tools are native upstream code built by zsh and build-system wrappers.
Moving the scripts to Swift, as the shared rules require, is #16.

- Minimum macOS: 27.0, set once as `SWIFTRIP_TOOLS_MIN_MACOS` in
  `Scripts/lib/common.zsh` and applied to HandBrakeCLI, its bundled libraries,
  and libdvdcss. A package without `-macos-` in its name predates this minimum.
- Architecture: arm64 only.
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
- Local tools on 2026-12-10: Xcode 27.2 (`27B52`), Apple Clang 21.0.0
  (`clang-2100.4.1.1`), macOS SDK 27.2. Xcode 27.2 was the newest release. This
  Mac had no Meson, Ninja, CMake, NASM, or pkg-config, so it could not build the
  tools.
- Where the commands' tools are, as found on 2026-12-18, and how to recover
  them. This records locations and does not grant authority to install anything:
  - Xcode, its command-line tools and the Metal toolchain: Xcode is
    `/Applications/Xcode.app` (`xcode-select -p`). `xcodebuild`, `swift`, `git`
    and `lipo` are `/usr/bin` shims into it, `shasum` is `/usr/bin/shasum` and
    `zsh` is `/bin/zsh`. Recover with Apple's Xcode release that matches the
    recorded build; `xcodebuild -downloadComponent MetalToolchain` fetches the
    Metal toolchain, as the build workflows do.
  - GitHub CLI: `/opt/local/bin/gh`, the MacPorts `gh` package. Reinstalling it
    needs an administrator, so ask Ryan.
  - Native build tools (autoconf, automake, cmake, libtool, meson, nasm, ninja,
    pkg-config, yasm): absent from this Mac, which also has no Homebrew. GitHub's
    runners install them with Homebrew in Prepare Tool Update, so native builds
    go there rather than to this Mac.

Follow the shared latest-stable policy. Toolchain and deployment changes belong
in separate work, including any needed consumer compatibility updates. Dated
versions here are observations, not artifact pins.
