#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMMON_SCRIPT="$SCRIPT_DIR/lib/common.zsh"
HANDBRAKE_SCRIPT="$SCRIPT_DIR/build-handbrakecli.zsh"
LIBDVDCSS_SCRIPT="$SCRIPT_DIR/build-libdvdcss.zsh"
TOOLS_REPOSITORY="${SWIFTRIP_TOOLS_REPOSITORY:-fahlman/SwiftRip-Tools}"
TARGET_BRANCH="${SWIFTRIP_TOOLS_BRANCH:-main}"
PREPARED_DIR="$ROOT_DIR/PreparedToolUpdate"
CHECK_ONLY=false
HANDBRAKE_VERSION=""
LIBDVDCSS_VERSION=""

# shellcheck source=/dev/null
source "$COMMON_SCRIPT"

usage() {
    cat <<'USAGE'
Usage: Scripts/publish-swiftrip-tools.zsh [--prepared-dir PATH]
       Scripts/publish-swiftrip-tools.zsh --check HANDBRAKE_VERSION LIBDVDCSS_VERSION

Publishes a folder made by prepare-tool-update.zsh, by default PreparedToolUpdate.
It commits the folder's pins, publishes its package as a release tagged at that
commit, then pushes the pins. The automatic update publishes with this script too,
and then notifies SwiftRip, which this script does not.

It needs a clean checkout of the latest main, a folder prepared from that same
commit, and gh signed in with write access. It never replaces, moves or deletes a
release, a file in one, or a tag.

With --check, it only checks that these versions could be published from here.

Every release needs its own approval first; see Releases in REPO_AGENTS.md.
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --prepared-dir)
            PREPARED_DIR="${2:-}"
            shift 2
            ;;
        --check)
            CHECK_ONLY=true
            HANDBRAKE_VERSION="${2:-}"
            LIBDVDCSS_VERSION="${3:-}"
            shift 3
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            usage >&2
            exit 64
            ;;
    esac
done

require_command git
require_command gh
require_command python3

SOURCES_FILE="$PREPARED_DIR/sources.json"
PREPARED_MANIFEST="$PREPARED_DIR/Manifest/swiftrip-tools.json"
if [[ "$CHECK_ONLY" == false ]]; then
    require_file "$SOURCES_FILE" "prepared sources; run prepare-tool-update.zsh first"
    require_file "$PREPARED_MANIFEST" "prepared manifest"
    PREPARED_REVISION="$(json_value "$SOURCES_FILE" toolsRevision)"
    HANDBRAKE_VERSION="$(json_value "$SOURCES_FILE" handbrake.version)"
    HANDBRAKE_TAG="$(json_value "$SOURCES_FILE" handbrake.tag)"
    HANDBRAKE_COMMIT="$(json_value "$SOURCES_FILE" handbrake.commit)"
    LIBDVDCSS_VERSION="$(json_value "$SOURCES_FILE" libdvdcss.version)"
    LIBDVDCSS_TAG="$(json_value "$SOURCES_FILE" libdvdcss.tag)"
    LIBDVDCSS_COMMIT="$(json_value "$SOURCES_FILE" libdvdcss.commit)"
fi
require_value "HandBrake version" "$HANDBRAKE_VERSION"
require_value "libdvdcss version" "$LIBDVDCSS_VERSION"

PACKAGE_VERSION="$(swiftrip_tools_package_version "$HANDBRAKE_VERSION" "$LIBDVDCSS_VERSION")"
ARTIFACT_NAME="$(swiftrip_tools_artifact_name "$PACKAGE_VERSION")"
RELEASE_TAG="$PACKAGE_VERSION"
PACKAGE_PATH="$PREPARED_DIR/Packages/$ARTIFACT_NAME"
RELEASE_NOTES_PATH="$PREPARED_DIR/ReleaseNotes/${PACKAGE_VERSION}.md"
LIBRARY_LIST_PATH="$PREPARED_DIR/LIBRARY_LICENSES.md"

update_assignment() {
    local file_path="$1"
    local variable_name="$2"
    local value="$3"

    /usr/bin/python3 - "$file_path" "$variable_name" "$value" <<'PY'
from pathlib import Path
import re
import sys

path = Path(sys.argv[1])
name = sys.argv[2]
value = sys.argv[3]
text = path.read_text(encoding="utf-8")
pattern = re.compile(rf'^{re.escape(name)}="[^"]*"$', re.MULTILINE)
replacement = f'{name}="{value}"'
text, count = pattern.subn(replacement, text, count=1)
if count != 1:
    raise SystemExit(f"Could not update {name} in {path}; matches={count}")
path.write_text(text, encoding="utf-8")
PY
}

replace_text() {
    local file_path="$1"
    shift

    /usr/bin/python3 - "$file_path" "$@" <<'PY'
from pathlib import Path
import re
import sys

path = Path(sys.argv[1])
arguments = sys.argv[2:]
if len(arguments) % 2:
    raise SystemExit("replace_text requires old/new pairs")

# Only current statements change. "Earlier Releases" records what was already
# published.
current, heading, history = path.read_text(encoding="utf-8").partition("\n## Earlier Releases\n")
# One pass, longest match first: a new version can begin with the old one, so text
# that was already replaced must not be matched again.
replacements = dict(zip(arguments[::2], arguments[1::2]))
pattern = "|".join(re.escape(old) for old in sorted(replacements, key=len, reverse=True))
current = re.sub(pattern, lambda match: replacements[match.group()], current)
path.write_text(current + heading + history, encoding="utf-8")
PY
}

# Set once this run has created its draft. Everything after that acts on this ID,
# because several releases can carry the same tag name.
RELEASE_ID=""

# Prints "ID<tab>isDraft" for each release with this tag name. The list includes
# drafts, so an empty answer is a confirmed absence and a failed request is never
# one.
release_records() {
    gh api --paginate "repos/$TOOLS_REPOSITORY/releases?per_page=100" \
        --jq ".[] | select(.tag_name == \"$RELEASE_TAG\") | [.id, .draft] | @tsv"
}

# True when the one release at this API path is this run's release, in the given
# draft state, holding exactly the package the manifest pins.
release_matches() {
    local release_path="$1"
    local draft="$2"
    local expected found

    expected="$RELEASE_ID $RELEASE_TAG $draft"$'\n'"$(json_value "$ROOT_DIR/Manifest/swiftrip-tools.json" artifactName) sha256:$(json_value "$ROOT_DIR/Manifest/swiftrip-tools.json" sha256)"
    found="$(gh api "repos/$TOOLS_REPOSITORY/releases/$release_path" \
        --jq '"\(.id) \(.tag_name) \(.draft)", (.assets[] | "\(.name) \(.digest)")')" || return 1
    [[ "$found" == "$expected" ]]
}

# Prints the commit a remote ref names, or nothing if it does not exist. Git also lists
# longer refs that end in the same name, so only the exact one counts.
remote_commit() {
    local listing line

    listing="$(git -C "$ROOT_DIR" ls-remote origin "$1")" || return 1
    for line in "${(f)listing}"; do
        if [[ "${line#*$'\t'}" == "$1" ]]; then
            print -r -- "${line%%$'\t'*}"
        fi
    done
}

# Releases and tags are never deleted or moved here. Report what exists so it
# can be recovered by hand.
stop_publishing() {
    local records tag_commit state line

    if ! records="$(release_records)"; then
        state="unknown"
    elif [[ -z "$records" ]]; then
        state="absent"
    elif [[ "$records" == *false* ]]; then
        state="published"
    else
        state="draft"
    fi
    tag_commit="$(remote_commit "refs/tags/$RELEASE_TAG")" || tag_commit="unknown"

    echo "ERROR: $1" >&2
    echo "Release $RELEASE_TAG: $state. Its tag: ${tag_commit:-none}." >&2
    if [[ "$state" == "draft" || "$state" == "published" ]]; then
        for line in "${(f)records}"; do
            echo "Release ID ${line%%$'\t'*}, draft: ${line#*$'\t'}" >&2
        done
    fi
    if [[ -n "$RELEASE_ID" ]]; then
        echo "This run created release ID $RELEASE_ID." >&2
    fi
    echo "Nothing was deleted or moved, and SwiftRip was not notified." >&2
    case "$state" in
        draft)
            if [[ -z "$tag_commit" ]]; then
                echo "To recover: delete the draft release, then run the update again." >&2
            else
                echo "To recover: confirm the tagged commit pins one draft's files, publish that draft by its ID, merge the tag into $TARGET_BRANCH, then notify SwiftRip." >&2
            fi
            ;;
        published)
            echo "To recover: confirm the tagged commit pins the published files, check that whatever else is on $TARGET_BRANCH does not change what was built, merge the tag into it, then notify SwiftRip." >&2
            ;;
        absent)
            if [[ -n "$tag_commit" ]]; then
                echo "To recover: this tag has no release, and release tags cannot be moved or deleted. Decide by hand." >&2
            fi
            ;;
        unknown)
            echo "To recover: check the release and tag on GitHub before running again." >&2
            ;;
    esac
    exit 1
}

require_unpublished_release() {
    local records tag_commit

    if ! records="$(release_records)"; then
        stop_publishing "Could not look up release $RELEASE_TAG."
    fi
    if ! tag_commit="$(remote_commit "refs/tags/$RELEASE_TAG")"; then
        stop_publishing "Could not check for release tag $RELEASE_TAG."
    fi
    if [[ -n "$records" || -n "$tag_commit" ]]; then
        stop_publishing "Release $RELEASE_TAG is not confirmed absent."
    fi
}

# What this checkout holds becomes the release and then the branch, so it must be
# exactly the branch's latest commit.
START_REVISION="$(git -C "$ROOT_DIR" rev-parse HEAD)"
require_latest_branch() {
    local branch_commit changes

    if ! changes="$(uncommitted_changes "$ROOT_DIR")"; then
        echo "ERROR: Could not read the state of this checkout. Nothing was published." >&2
        exit 1
    fi
    if [[ -n "$changes" ]]; then
        echo "ERROR: This checkout has changes that are not committed. Nothing was published." >&2
        print -r -- "$changes" >&2
        exit 1
    fi
    if ! branch_commit="$(remote_commit "refs/heads/$TARGET_BRANCH")"; then
        echo "ERROR: Could not read $TARGET_BRANCH. Nothing was published." >&2
        exit 1
    fi
    if [[ "$branch_commit" != "$START_REVISION" ]]; then
        echo "ERROR: This checkout is at $START_REVISION, but $TARGET_BRANCH is at ${branch_commit:-no commit}." >&2
        echo "Nothing was published. Run this again from a fresh copy of the latest $TARGET_BRANCH." >&2
        exit 1
    fi
}

# The prepared folder must agree with itself and with the naming rule, and come from the
# scripts in this checkout, which the release's tag offers as the package's source.
require_prepared_package() {
    local expected found

    if [[ "$PREPARED_REVISION" != "$START_REVISION" ]]; then
        echo "ERROR: The package was prepared from $PREPARED_REVISION, but this checkout is at $START_REVISION." >&2
        echo "Nothing was published. If $TARGET_BRANCH is still at $PREPARED_REVISION, run this from a fresh copy of it." >&2
        echo "Otherwise prepare it again from the latest $TARGET_BRANCH." >&2
        exit 1
    fi

    require_file "$PACKAGE_PATH" "prepared package"
    require_file "$RELEASE_NOTES_PATH" "prepared release notes"
    require_file "$LIBRARY_LIST_PATH" "prepared library list"
    expected="$PACKAGE_VERSION $ARTIFACT_NAME https://github.com/$TOOLS_REPOSITORY/releases/download/$RELEASE_TAG/$ARTIFACT_NAME $(sha256_file "$PACKAGE_PATH")"
    found="$(json_value "$PREPARED_MANIFEST" version) $(json_value "$PREPARED_MANIFEST" artifactName) $(json_value "$PREPARED_MANIFEST" url) $(json_value "$PREPARED_MANIFEST" sha256)"
    if [[ "$found" != "$expected" ]]; then
        echo "ERROR: The prepared manifest does not describe the prepared package. Nothing was published." >&2
        echo "Expected: $expected" >&2
        echo "Found:    $found" >&2
        exit 1
    fi
}

if [[ "$CHECK_ONLY" == false ]]; then
    require_prepared_package
fi
require_latest_branch
require_unpublished_release
if [[ "$CHECK_ONLY" == true ]]; then
    echo "Release $RELEASE_TAG can be published from here."
    exit 0
fi

echo "SwiftRip-Tools publish"
echo "Repository: $TOOLS_REPOSITORY"
echo "Release:    $RELEASE_TAG"
echo "Package:    $PACKAGE_PATH"

OLD_HANDBRAKE_VERSION="$(read_assignment "$HANDBRAKE_SCRIPT" HANDBRAKE_VERSION)"
OLD_HANDBRAKE_COMMIT="$(read_assignment "$HANDBRAKE_SCRIPT" HANDBRAKE_SWIFTRIP_COMMIT)"
OLD_LIBDVDCSS_VERSION="$(read_assignment "$LIBDVDCSS_SCRIPT" LIBDVDCSS_VERSION)"
OLD_LIBDVDCSS_COMMIT="$(read_assignment "$LIBDVDCSS_SCRIPT" LIBDVDCSS_SWIFTRIP_COMMIT)"
# The documentation names the package the repository pins now, whatever
# minimum macOS it was built for.
OLD_PACKAGE_VERSION="$(json_value "$ROOT_DIR/Manifest/swiftrip-tools.json" version)"

echo "Updating SwiftRip-Tools manifests and provenance..."
/bin/cp "$PREPARED_MANIFEST" "$ROOT_DIR/Manifest/swiftrip-tools.json"
/bin/cp "$LIBRARY_LIST_PATH" "$ROOT_DIR/LIBRARY_LICENSES.md"
update_assignment "$HANDBRAKE_SCRIPT" "HANDBRAKE_VERSION" "$HANDBRAKE_VERSION"
update_assignment "$HANDBRAKE_SCRIPT" "HANDBRAKE_SWIFTRIP_TAG" "$HANDBRAKE_TAG"
update_assignment "$HANDBRAKE_SCRIPT" "HANDBRAKE_SWIFTRIP_COMMIT" "$HANDBRAKE_COMMIT"
update_assignment "$LIBDVDCSS_SCRIPT" "LIBDVDCSS_VERSION" "$LIBDVDCSS_VERSION"
update_assignment "$LIBDVDCSS_SCRIPT" "LIBDVDCSS_SWIFTRIP_TAG" "$LIBDVDCSS_TAG"
update_assignment "$LIBDVDCSS_SCRIPT" "LIBDVDCSS_SWIFTRIP_COMMIT" "$LIBDVDCSS_COMMIT"

for documentation_path in README.md SOURCE_OFFER.md THIRD_PARTY_NOTICES.md; do
    replace_text "$ROOT_DIR/$documentation_path" \
        "$OLD_PACKAGE_VERSION" "$PACKAGE_VERSION" \
        "swiftrip-handbrake-$OLD_HANDBRAKE_VERSION" "$HANDBRAKE_TAG" \
        "swiftrip-libdvdcss-$OLD_LIBDVDCSS_VERSION" "$LIBDVDCSS_TAG" \
        "$OLD_HANDBRAKE_COMMIT" "$HANDBRAKE_COMMIT" \
        "$OLD_LIBDVDCSS_COMMIT" "$LIBDVDCSS_COMMIT" \
        "$OLD_HANDBRAKE_VERSION" "$HANDBRAKE_VERSION" \
        "$OLD_LIBDVDCSS_VERSION" "$LIBDVDCSS_VERSION"
done

typeset -a pin_paths
pin_paths=(
    Manifest/swiftrip-tools.json
    Scripts/build-handbrakecli.zsh
    Scripts/build-libdvdcss.zsh
    README.md
    SOURCE_OFFER.md
    THIRD_PARTY_NOTICES.md
    LIBRARY_LICENSES.md
)
# The release holds the commit this checkout started at and these pins as just written.
# Nothing else that is in this checkout, or comes into it, can be in the release.
add_pins() {
    git -C "$ROOT_DIR" update-index -- "${pin_paths[@]}" && git -C "$ROOT_DIR" write-tree
}
PINNED_TREE="$(with_new_index "$ROOT_DIR" "$START_REVISION" add_pins)"

echo "Checking generated metadata before publishing..."
git -C "$ROOT_DIR" diff --check
"$SCRIPT_DIR/validate-repo.zsh"

# The branch takes the new pins only after the release is verified, so it never
# names a package that cannot be downloaded.
echo "Committing updated SwiftRip-Tools pins..."
if [[ "$PINNED_TREE" == "$(git -C "$ROOT_DIR" rev-parse "$START_REVISION^{tree}")" ]]; then
    echo "SwiftRip-Tools pins are already committed."
    TOOLS_REVISION="$START_REVISION"
else
    TOOLS_REVISION="$(git -C "$ROOT_DIR" commit-tree "$PINNED_TREE" -p "$START_REVISION" \
        -m "Update HandBrake $HANDBRAKE_VERSION and libdvdcss $LIBDVDCSS_VERSION")"
fi
# This moves the checkout to that commit, and fails if anything else has moved it.
if ! git -C "$ROOT_DIR" update-ref HEAD "$TOOLS_REVISION" "$START_REVISION"; then
    echo "ERROR: Another commit was made in this checkout meanwhile. Nothing was published." >&2
    exit 1
fi
git -C "$ROOT_DIR" update-index -- "${pin_paths[@]}"

echo "Creating a draft of release $RELEASE_TAG..."
if ! created="$(gh api --method POST "repos/$TOOLS_REPOSITORY/releases" \
    -f tag_name="$RELEASE_TAG" \
    -f name="$RELEASE_TAG" \
    -F body=@"$RELEASE_NOTES_PATH" \
    -F draft=true \
    --jq '"\(.id) \(.upload_url)"')"; then
    stop_publishing "Could not create the draft release."
fi
RELEASE_ID="${created%% *}"
upload_url="${created#* }"
upload_url="${upload_url%%\{*}"
if ! gh api --method POST "$upload_url?name=$ARTIFACT_NAME" \
    -H "Content-Type: application/gzip" \
    --input "$PACKAGE_PATH" >/dev/null; then
    stop_publishing "Could not upload the package to the draft release."
fi
if ! release_matches "$RELEASE_ID" true; then
    stop_publishing "The draft release does not hold the package the manifest pins."
fi
if ! records="$(release_records)"; then
    stop_publishing "Could not look up release $RELEASE_TAG."
fi
for line in "${(f)records}"; do
    if [[ -n "$line" && "${line%%$'\t'*}" != "$RELEASE_ID" ]]; then
        stop_publishing "Another release also uses the tag name $RELEASE_TAG."
    fi
done

# Creating the tag fails if someone else already has, and GitHub would otherwise
# publish at their commit.
if ! git -C "$ROOT_DIR" push origin "${TOOLS_REVISION}:refs/tags/${RELEASE_TAG}"; then
    stop_publishing "Could not create tag $RELEASE_TAG at $TOOLS_REVISION."
fi

echo "Publishing SwiftRip-Tools release $RELEASE_TAG at $TOOLS_REVISION..."
if ! gh api --method PATCH "repos/$TOOLS_REPOSITORY/releases/$RELEASE_ID" \
    -f tag_name="$RELEASE_TAG" \
    -F draft=false >/dev/null; then
    echo "Publishing reported an error; checking the release." >&2
fi
# The public release for the tag must be this run's release, with its package.
if ! release_matches "tags/$RELEASE_TAG" false \
    || [[ "$(remote_commit "refs/tags/$RELEASE_TAG")" != "$TOOLS_REVISION" ]]; then
    stop_publishing "Could not verify the published release."
fi

# Anything else that reached the branch could change what these pins mean, so it
# is reconciled by hand. A push whose response was lost has already landed.
if ! git -C "$ROOT_DIR" push origin "${TOOLS_REVISION}:refs/heads/${TARGET_BRANCH}"; then
    if [[ "$(remote_commit "refs/heads/$TARGET_BRANCH")" != "$TOOLS_REVISION" ]]; then
        stop_publishing "The release is published, but $TARGET_BRANCH did not take its pins."
    fi
fi

# The automatic update tells SwiftRip exactly this revision.
print -r -- "$TOOLS_REVISION" > "$PREPARED_DIR/published-revision.txt"
echo "Published $RELEASE_TAG at $TOOLS_REVISION."
