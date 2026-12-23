#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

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

echo "Checking the library list is for the pinned HandBrake..."
HANDBRAKE_COMMIT="$(/usr/bin/awk -F'"' '/^HANDBRAKE_SWIFTRIP_COMMIT=/ { print $2; exit }' "$ROOT_DIR/Scripts/build-handbrakecli.zsh")"
if [[ -z "$HANDBRAKE_COMMIT" ]] || ! grep -Fq "commit \`$HANDBRAKE_COMMIT\` downloaded" "$ROOT_DIR/LIBRARY_LICENSES.md"; then
    echo "ERROR: LIBRARY_LICENSES.md doesn't list the libraries of the pinned HandBrake."
    echo "A build of that commit writes the right list to Build/handbrake/LIBRARY_LICENSES.md."
    exit 1
fi

echo "Checking JSON manifests..."
while IFS= read -r json_path; do
    /usr/bin/plutil -convert json -o /dev/null "$ROOT_DIR/$json_path"
done < <(
    git -C "$ROOT_DIR" ls-files 'Manifest/*.json'
)

echo "Checking manifest release host..."
while IFS= read -r manifest_path; do
    manifest_url="$(/usr/bin/plutil -extract url raw -o - "$ROOT_DIR/$manifest_path")"
    case "$manifest_url" in
        https://github.com/fahlman/SwiftRip-Tools/releases/download/*)
            ;;
        *)
            echo "ERROR: Manifest URL must point at fahlman/SwiftRip-Tools release assets:"
            echo "$manifest_path: $manifest_url"
            exit 1
            ;;
    esac
done < <(
    git -C "$ROOT_DIR" ls-files 'Manifest/*.json'
)

echo "SwiftRip-Tools repository validation passed."
