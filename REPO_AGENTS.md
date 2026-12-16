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
  treat generated binaries as source changes.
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
  and app-bundle loader path, and prints each binary's minimum macOS and SDK
  without enforcing them. Its architecture check can pass the wrong binaries
  (#12), so confirm with `lipo -archs`.
- `Scripts/validate-repo.zsh` performs repository validation.
- `swift -swift-version 6 Scripts/test-automatic-update.swift` tests the
  automatic publisher's commit and release order with a fake `gh`; it publishes
  nothing.
- `Scripts/package-swiftrip-tools.zsh` packages completed builds;
  `Scripts/publish-swiftrip-tools.zsh` publishes them. Packaging or publication
  is distinct from source validation. The publish script replaces an existing
  release file without asking (#11).
- GitHub workflows:
  - `CI` runs on pull requests and pushes to `main`: repository validation, then
    a fetch and verification of the pinned package and the release-order test. It
    builds no tools.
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
- Follow `SECURITY.md` for private vulnerability reporting. Preserve the exact
  source and license trail for every published executable package.

## Checking a change

Match the checks to the change (shared rules, section 4). No command here asks
for every check on every commit.

- **Fast check, for changes that touch no build, package, or release behavior**
  (documentation, repository settings, workflow wiring, a toolchain note):
  `Scripts/validate-repo.zsh`. It checks whitespace, that no generated output is
  tracked, and shell syntax; it builds nothing.
- **Add the publisher test** when a change touches the automatic or prepare
  scripts, `Scripts/lib/common.zsh`, or the release order:
  `swift -swift-version 6 Scripts/test-automatic-update.swift`. It runs against
  a fake `gh` and a local `origin` and publishes nothing.
- **A clean build and the real-package checks** are for changes that can alter
  what is built or shipped: the build or patch scripts, the source pins, the
  minimum macOS or Xcode, packaging, or the manifest. Run one clean build with
  `Scripts/build-swiftrip-tools.zsh`, then `Scripts/verify-swiftrip-tools.zsh`
  (confirm slices with `lipo -archs`, #12). A change that only moves the
  toolchain or the minimum needs that one build, not repeat runs. Where GitHub's
  runners can do it, use `Prepare Tool Update` instead of this Mac.
- Reuse a passing result for the same commit. Rerun only what a new change or a
  failure calls for.
- **Keep this Mac hands-off:** the native build, `Scripts/bootstrap-tools.zsh
  --force`, and the real-package fetch and verification run for a long time or
  use much of the machine. Do not start them without a time from the coordinator,
  and never during a reservation. The fast check and the publisher test are
  light but still follow any reservation.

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
- CI runs on GitHub's `xcode-27` image (a public preview when adopted) and uses
  the image's default Xcode. On 2026-12-15 CI printed Xcode 27.1 (`27A9275`),
  behind the newest release. Moving to the newest waits for the image to carry
  it (#15, #18). Prepare Tool Update and the conditional update job in Upstream
  Updates use the runner's default Xcode for native builds. The deployment
  target for new tools remains macOS 27.0.
- Local tools on 2026-12-10: Xcode 27.2 (`27B52`), Apple Clang 21.0.0
  (`clang-2100.4.1.1`), macOS SDK 27.2. Xcode 27.2 was the newest release. This
  Mac had no Meson, Ninja, CMake, NASM, or pkg-config, so it could not build the
  tools.

Follow the shared latest-stable policy. Toolchain and deployment changes belong
in separate work, including any needed consumer compatibility updates. Dated
versions here are observations, not artifact pins.
