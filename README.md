# SwiftRip-Tools

SwiftRip-Tools is the separate build/package workspace for the command-line tools used by SwiftRip.app.

Its job is to produce known-good artifacts for SwiftRip to bundle and sign with the app, such as:

- HandBrakeCLI
- libdvdcss.2.dylib
- any required runtime support files

SwiftRip.app should consume finished artifacts from this workspace rather than relying on Homebrew, MacPorts, /usr/local/lib, or manually installed tools.

## Current package

Two files record what is current. Only `LIBRARY_LICENSES.md`, which a build writes, repeats any of it:

- `Manifest/swiftrip-tools.json` names the published package, its download address, and its SHA-256.
- `Manifest/sources.json` gives the version of HandBrake and of libdvdcss, and the exact commit each is built from.

## Contributor bootstrap

Generated tool artifacts are intentionally not committed to Git. On a clean checkout, prepare them with:

```sh
swift run --package-path Scripts swiftrip-tools bootstrap
```

Every command here is part of `swiftrip-tools`, a Swift package in `Scripts/`; `--help` lists them all. This one restores the pinned tool package, downloading it if it is not already in `Packages/`. That replaces any existing local artifacts, including a local build. If the package cannot be downloaded, it falls back to building the tools locally. If the package is there but is not the pinned one, or fails verification, it stops and leaves the existing artifacts alone. Either way, the tools are at:

- `Artifacts/macos-arm64/HandBrakeCLI`
- `Artifacts/macos-arm64/libdvdcss.2.dylib`

The tools are now built for Apple silicon only, with macOS 27 as the minimum. Packages published before September 26, 2026 were built for earlier versions of macOS; verification prints the minimum of each tool. Intel builds were retired because macOS 27 does not run on Intel Macs; Intel packages that were already published stay available from their releases. `SOURCE_OFFER.md` lists the commit to rebuild each earlier release from and the sources it pins.

Force a rebuild with:

```sh
swift run --package-path Scripts swiftrip-tools bootstrap --force
```

Run one of these commands at a time in a checkout. A command that restores or builds the tools clears what another one is still working on.

## What a build needs

Restoring the published package needs only Xcode. Building the tools from source needs an Apple silicon Mac with:

- The Xcode release named at the top of `Scripts/select-xcode.zsh`.
- Xcode's Metal toolchain, which `xcodebuild -downloadComponent MetalToolchain` installs.
- The tools in the `brew install` line of [`.github/actions/prepare-build/action.yml`](.github/actions/prepare-build/action.yml), which [Homebrew](https://brew.sh) installs. Every build on GitHub uses that same list.

The `Prepare Tool Update` GitHub Actions workflow does all of this on GitHub. It is started by hand, then builds, verifies and packages the tools, and uploads the result without publishing it.

## HandBrake fork

SwiftRip builds HandBrakeCLI from the tag `swiftrip-handbrake-<version>` in [SwiftRip-HandBrake](https://github.com/fahlman/SwiftRip-HandBrake).

That tag starts from the upstream HandBrake release, adds SwiftRip's app-specific `libdvdread` patch, and removes the workflow files that would run upstream's own builds in the fork. The patch makes HandBrake load `libdvdcss.2.dylib` from:

```text
@executable_path/../Frameworks/libdvdcss.2.dylib
```

That matches SwiftRip.app's bundle layout and avoids relying on `/usr/local/lib`.

## libdvdcss source pin

SwiftRip builds libdvdcss from the tag `swiftrip-libdvdcss-<version>` in [SwiftRip-libdvdcss](https://github.com/fahlman/SwiftRip-libdvdcss). That tag points at VideoLAN's own commit for the release, unchanged.

Before building either tool, the build checks that the source is at the exact commit in `Manifest/sources.json`.

## Verification

Run:

```sh
swift run --package-path Scripts swiftrip-tools verify
```

Verification checks that each generated artifact contains only arm64 and loads only libraries that macOS provides, and that `HandBrakeCLI` contains the app-bundle `libdvdcss` loader path instead of the legacy `/usr/local/lib/libdvdcss.2.dylib` fallback.

Run repository validation with:

```sh
swift run --package-path Scripts swiftrip-tools validate
```

## Upstream update monitoring

HandBrake and libdvdcss releases are monitored by:

```sh
swift run --package-path Scripts swiftrip-tools check-updates
```

The `Upstream Updates` GitHub Actions workflow runs that check every Monday while it is switched on, and can then also be started manually. `gh api repos/fahlman/SwiftRip-Tools/actions/workflows/upstream-updates.yml --jq .state` prints `active` when it is. When either upstream version is newer than the pinned SwiftRip-Tools version, it checks that HandBrake signed its release, creates the matching source tags with the single HandBrake app-bundle patch, builds and verifies the Apple silicon package, commits the new pins, publishes the SwiftRip-Tools release tagged at that commit, and only then pushes the pins and dispatches that revision to SwiftRip. It never deletes or moves a release or tag; if one is left half done, the run stops and says how to recover.

## Packaging

After a successful local rebuild, create the downloadable tool package with:

```sh
swift run --package-path Scripts swiftrip-tools package
```

SwiftRip CI verifies the manifest checksum before extracting the tools and running the full bundle integrity tests.

Package and release names follow `handbrake-<version>-libdvdcss-<version>-macos-<minimum macOS>`. Rebuilding the same tools for a newer macOS therefore publishes a new release and never replaces a package that SwiftRip already pins by checksum.

## Publishing

Every release is published the same way, by hand or by the automatic update. The `prepare` command builds and packages the tools, and writes the package, its manifest, its source pins, its library list and its release notes to `PreparedToolUpdate/`. From the same commit, which must be the latest `main`, this publishes the package in that folder with GitHub CLI:

```sh
swift run --package-path Scripts swiftrip-tools publish \
  --handbrake-version <version> --handbrake-commit <commit> \
  --libdvdcss-version <version> --libdvdcss-commit <commit>
```

The commits are the ones that `sync-sources` printed when it made or checked the source tags. The package must have been built from them, and the tags must still name them.

It builds nothing. It commits the new pins, publishes the release tagged at that commit, checks it, and then pushes the pins. It stops if the release or its tag already exists. Only the automatic update then notifies SwiftRip. If that fails, it prints the command that sends the notice again.

The automatic update runs these commands as separate jobs, each on its own runner: one tags the sources, one builds the package, and one publishes it. The first gives the other two the commits to use. The job that builds has no access to anything that can publish.

## Source and licenses

- `LICENSE` covers SwiftRip-Tools under GPLv2.
- `SOURCE_OFFER.md` describes source availability and rebuild steps.
- `THIRD_PARTY_NOTICES.md` lists the major upstream components and their licenses.
- `LIBRARY_LICENSES.md` lists the libraries inside HandBrakeCLI, with their license texts.

## SwiftRip integration

SwiftRip.app keeps a small fetch script and manifest copy in its own repository so GitHub Actions can restore the pinned packages during release builds. This repository owns the source/build/package/publish workflow and the release assets referenced by those manifests.
