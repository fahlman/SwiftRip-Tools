# SwiftRip-Tools Artifact Layout

SwiftRip-Tools produces finished command-line artifacts for SwiftRip.app.

## Final artifact output

```text
Artifacts/macos-arm64/
  HandBrakeCLI
  libdvdcss.2.dylib

```

## Intended app bundle layout

```text
SwiftRip.app/
  Contents/
    MacOS/
      SwiftRip
      HandBrakeCLI
    Frameworks/
      libdvdcss.2.dylib
    Resources/
      SwiftRip.json
```

## Rules
- SwiftRip release artifacts are built for Apple silicon (arm64) only.
- SwiftRip.app must not rely on Homebrew, MacPorts, /usr/local/lib, /opt/local/lib, or user-installed HandBrake.
- SwiftRip.app should consume artifacts produced by SwiftRip-Tools.
- Tool artifacts should be reproducible: the same sources, built in the same folder with the same Xcode and build tools, give the same files. HandBrakeCLI names the folder it was built in.
- Large generated artifacts should not be committed directly to Git.
- CI and clean checkouts should restore artifacts from the pinned package for the selected architecture under `Manifest/`.
- The app and bundled tools must be signed together.
- HandBrake source changes should live in the pinned `SwiftRip-HandBrake` fork tag, not as edits inside ignored extracted source trees.
- `HandBrakeCLI` must load `libdvdcss.2.dylib` from `@executable_path/../Frameworks/libdvdcss.2.dylib`.
- `Contents/MacOS/libdvdcss.2.dylib` should not exist in the built app bundle.
