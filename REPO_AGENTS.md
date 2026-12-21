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
  automatic publisher's commit and release order, and that the manual script
  replaces nothing, with a fake `gh`; it publishes nothing.
- `Scripts/package-swiftrip-tools.zsh` packages completed builds;
  `Scripts/publish-swiftrip-tools.zsh` publishes them. Packaging or publication
  is distinct from source validation. The publish script stops instead of
  replacing a file the release already has.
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
- Paths that can publish, and what holds each (full map: #22). Every release needs
  Ryan's approval, and that binds even where no switch works:
  - `Upstream Updates`, by schedule, by hand, or as a rerun: only the workflow's
    disabled state, set with `gh workflow disable upstream-updates.yml`. The job
    reads no switch of its own, and a rerun or an older branch or tag uses its
    own older copy.
  - `Scripts/publish-swiftrip-tools.zsh`, run by hand: no switch.
- Follow `SECURITY.md` for private vulnerability reporting. Preserve the exact
  source and license trail for every published executable package.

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
- Builds run on GitHub's `xcode-27` image (a public preview when adopted). On
  2026-12-10 its default was Xcode 27.1 (`27A9275`), behind the newest release
  (#15).
- Local tools on 2026-12-10: Xcode 27.2 (`27B52`), Apple Clang 21.0.0
  (`clang-2100.4.1.1`), macOS SDK 27.2. Xcode 27.2 was the newest release. This
  Mac had no Meson, Ninja, CMake, NASM, or pkg-config, so it could not build the
  tools.

Follow the shared latest-stable policy. Toolchain and deployment changes belong
in separate work, including any needed consumer compatibility updates. Dated
versions here are observations, not artifact pins.
