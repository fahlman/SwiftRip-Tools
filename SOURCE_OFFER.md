# Source Offer

SwiftRip-Tools is free software distributed under the GNU General Public License version 2. See `LICENSE` for the full license text.

This repository provides the source/build workspace for the command-line tools bundled with SwiftRip.app.

## SwiftRip-Tools Source

The SwiftRip-Tools source repository is:

```text
https://github.com/fahlman/SwiftRip-Tools
```

It includes build scripts, package manifests, source provenance, and documentation needed to inspect, modify, rebuild, package, and verify the bundled tool artifacts consumed by SwiftRip.

## Third-Party Source

SwiftRip-Tools currently builds:

- HandBrakeCLI from the tag `swiftrip-handbrake-<version>` in https://github.com/fahlman/SwiftRip-HandBrake
- libdvdcss from the tag `swiftrip-libdvdcss-<version>` in https://github.com/fahlman/SwiftRip-libdvdcss

HandBrake builds other free libraries into HandBrakeCLI. [Libraries in HandBrakeCLI](LIBRARY_LICENSES.md) lists the exact source archive of each one, and HandBrake's own changes to them are in the fork's `contrib` folder.

The version of each, and the exact commit it is built from, are recorded in:

```text
Manifest/sources.json
```

The `publish` command tags each release at the commit of this repository that holds its copy of that file, and its notes give the same tags and commits. Before rebuilding a release, see [Earlier Releases](#earlier-releases).

Generated source checkouts, build folders, binary artifacts, and package tarballs are intentionally not committed to Git. They are reproduced locally by the build scripts or downloaded from the pinned GitHub release assets referenced by `Manifest/`.

## HandBrake Fork

SwiftRip's app-specific HandBrake change is in the `swiftrip-handbrake-<version>` tag, on top of the upstream release. The fork patch adjusts HandBrake's libdvdread contribution so the bundled `HandBrakeCLI` can load `libdvdcss.2.dylib` from SwiftRip.app's `Contents/Frameworks` directory instead of relying on `/usr/local/lib`.

## libdvdcss Source Pin

The `swiftrip-libdvdcss-<version>` tag points at VideoLAN's own commit for that release, unchanged.

## Rebuilding

A build needs Xcode and several other tools. [What a build needs](README.md#what-a-build-needs) in the README says which.

Build and verify Apple Silicon artifacts:

```sh
swift run --package-path Scripts swiftrip-tools bootstrap --force
```

Package a rebuilt artifact set:

```sh
swift run --package-path Scripts swiftrip-tools package
```

Prepare a package set with its manifest, release notes, and source pins:

```sh
swift run --package-path Scripts swiftrip-tools prepare
```

[Publishing](README.md#publishing) in the README says how SwiftRip-Tools releases one.

## Earlier Releases

The releases below were published before Intel builds were retired. Their packages, Intel and Apple silicon, stay available unchanged. Rebuild a package from the commit listed for its release, not from the release tag. That commit first recorded the package's SHA-256 in `Manifest/`, and its build scripts pin the sources listed. For the Intel package, run `Scripts/bootstrap-tools.zsh --force --arch x86_64` there.

For a later release, check its release tag first. At that commit, `Manifest/swiftrip-tools.json` must have the SHA-256 of the package you have, and `Manifest/sources.json` must give the versions in its name. The `publish` command makes sure of both for every release it publishes. If either differs, don't rebuild from the tag. Use the verified commit listed for that release here; a release published any other way needs such an entry.

- `handbrake-1.11.2-libdvdcss-1.6.0`
  - **Rebuild from:** `75e00ec5bc50c790122712f8e41ee03552718ffc`.
  - **HandBrake:** SwiftRip-HandBrake tag `swiftrip-handbrake-1.11.2` (`e1ac9de2cf1aa24c2b8a651b13735c21335a1229`).
  - **libdvdcss:** SwiftRip-libdvdcss tag `swiftrip-libdvdcss-1.6.0` (`9de0528e142d6dd31c4d198130d4a48ff3397d2b`).
  - **Release tag:** points at `ed2b00fdf832018bd39113cc2b57cdccd8e55bd1`, which still pins libdvdcss 1.5.0, because these pins were committed just after publishing.
- `handbrake-1.11.2-libdvdcss-1.5.0`
  - **Rebuild from:** `369f9c3fb2ed3cc60bf391e0e63d7033ad794657`, which is also its release tag.
  - **HandBrake:** `swiftrip-handbrake-1.11.2` (`e1ac9de2cf1aa24c2b8a651b13735c21335a1229`).
  - **libdvdcss:** `swiftrip-libdvdcss-1.5.0` (`c838ca97553aeb8505b7baf02b9a90f8505de212`).
- `handbrake-1.11.1-libdvdcss-1.5.0`
  - **Rebuild from:** `34c8b882640110478bbd8f23f28ed652d4c07083`.
  - **HandBrake:** `swiftrip-handbrake-1.11.1` (`49730cd08f092193ab0e16be8b68be80d7a989ce`).
  - **libdvdcss:** `swiftrip-libdvdcss-1.5.0` (`c838ca97553aeb8505b7baf02b9a90f8505de212`).
  - **Release tag:** points at `0c1315930da19c2af6f2004c8740347b9b381e68`, which builds from the upstream source archives instead. The release's current packages were uploaded later.
- `swiftrip-tools-1`
  - **Rebuild from:** `3e13ef322cd8a7f0125433e167a20fda40e2fa9d`.
  - **HandBrake:** the upstream HandBrake 1.11.1 source archive, plus the libdvdread patch in that commit's `Patches/HandBrake/`.
  - **libdvdcss:** VideoLAN's libdvdcss 1.5.0 archive. Both archives are pinned by SHA-256 in that commit's scripts.
  - **Release tag:** points at `bc0ed0f08124cc568752ecc827b24f07e09fd820`, which pins the same archives after its scripts were reorganized.
  - **Folder layout:** these scripts predate this repository's split from SwiftRip and expect to sit in a folder named `SwiftRipTools`. Run `SwiftRipTools/Scripts/bootstrap-tools.zsh --force --arch x86_64` from that folder's parent, as that commit's README shows.

## Binary Distribution Requirement

If SwiftRip distributes binaries built from these tools, recipients must be able to obtain the corresponding source code for the exact shipped binaries.

The intended approach is to keep the source/build scripts, manifests, fork commit pins, and release provenance public in this repository and to identify the exact third-party component versions used by each published package.

## No Warranty

SwiftRip-Tools and its bundled GPL-covered components are provided without warranty. See `LICENSE` for the full GPLv2 warranty disclaimer.
