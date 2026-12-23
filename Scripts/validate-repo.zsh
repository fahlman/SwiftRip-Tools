#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

# shellcheck source=/dev/null
source "$ROOT_DIR/Scripts/lib/common.zsh"

# Compares with an empty tree, so it reads every tracked file. A plain diff is empty
# on a clean checkout, which is what CI has.
echo "Checking whitespace..."
git -C "$ROOT_DIR" diff --check "$(git -C "$ROOT_DIR" hash-object -t tree /dev/null)"

echo "Checking generated artifacts are not tracked..."
# Everything .gitignore covers is generated, and only adding it by force tracks it.
TRACKED_GENERATED="$(git -C "$ROOT_DIR" ls-files --cached --ignored --exclude-from=.gitignore)"
if [[ -n "$TRACKED_GENERATED" ]]; then
    echo "ERROR: Files that .gitignore covers are tracked:"
    echo "$TRACKED_GENERATED"
    exit 1
fi

echo "Checking shell script syntax..."
while IFS= read -r script_path; do
    /bin/zsh -n "$ROOT_DIR/$script_path"
done < <(
    git -C "$ROOT_DIR" ls-files \
        'Scripts/*.zsh' \
        'Scripts/**/*.zsh'
)

echo "Checking JSON manifests..."
while IFS= read -r json_path; do
    /usr/bin/plutil -convert json -o /dev/null "$ROOT_DIR/$json_path"
done < <(
    git -C "$ROOT_DIR" ls-files 'Manifest/*.json'
)

echo "Checking the package manifest..."
MANIFEST_URL="$(json_value "$ROOT_DIR/Manifest/swiftrip-tools.json" url)"
if [[ "$MANIFEST_URL" != "https://github.com/$TOOLS_REPOSITORY/releases/download/"* ]]; then
    echo "ERROR: The manifest URL must point at $TOOLS_REPOSITORY release assets:"
    echo "$MANIFEST_URL"
    exit 1
fi

# A package from before the macOS 27 minimum has no -macos- part in its version.
read_sources "$PINNED_SOURCES_FILE"
MANIFEST_VERSION="$(json_value "$ROOT_DIR/Manifest/swiftrip-tools.json" version)"
PINNED_VERSION="handbrake-$HANDBRAKE_VERSION-libdvdcss-$LIBDVDCSS_VERSION"
if [[ "$MANIFEST_VERSION" != "$PINNED_VERSION" && "$MANIFEST_VERSION" != "$PINNED_VERSION-macos-"* ]]; then
    echo "ERROR: The manifest names package $MANIFEST_VERSION, but the source pins are $PINNED_VERSION."
    exit 1
fi

echo "Checking the library list is for the pinned HandBrake..."
if ! grep -Fq "commit \`$HANDBRAKE_COMMIT\` downloaded" "$ROOT_DIR/LIBRARY_LICENSES.md"; then
    echo "ERROR: LIBRARY_LICENSES.md doesn't list the libraries of the pinned HandBrake."
    echo "A build of that commit writes the right list to Build/handbrake/LIBRARY_LICENSES.md."
    exit 1
fi

echo "SwiftRip-Tools repository validation passed."
