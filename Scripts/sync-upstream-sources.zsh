#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMMON_SCRIPT="$SCRIPT_DIR/lib/common.zsh"
PATCH_SCRIPT="$SCRIPT_DIR/apply-handbrake-libdvdcss-patch.zsh"
WORK_DIR=""
HANDBRAKE_VERSION=""
LIBDVDCSS_VERSION=""
DRY_RUN=false
OUTPUT_FILE=""

AUTOMATION_TOKEN="${SWIFTRIP_AUTOMATION_TOKEN:-${GITHUB_TOKEN:-}}"

# shellcheck source=/dev/null
source "$COMMON_SCRIPT"

usage() {
    cat <<'USAGE'
Usage: Scripts/sync-upstream-sources.zsh --handbrake-version VERSION --libdvdcss-version VERSION [options]

Create immutable SwiftRip source tags for the requested upstream versions.

HandBrake is cloned from the exact upstream release tag, the single SwiftRip
libdvdcss app-bundle patch is applied, and the resulting commit is pushed to
SwiftRip-HandBrake as swiftrip-handbrake-VERSION.

libdvdcss is cloned from the exact VideoLAN release tag and pushed unchanged
to SwiftRip-libdvdcss as swiftrip-libdvdcss-VERSION.

Options:
  --handbrake-version VERSION  Upstream HandBrake release, for example 1.11.2.
  --libdvdcss-version VERSION  Upstream libdvdcss release, for example 1.6.0.
  --output-file PATH            Write the versions and commits to PATH, as a sources file.
  --dry-run                     Build and verify source commits without pushing.
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --handbrake-version)
            HANDBRAKE_VERSION="${2:-}"
            shift 2
            ;;
        --libdvdcss-version)
            LIBDVDCSS_VERSION="${2:-}"
            shift 2
            ;;
        --output-file)
            OUTPUT_FILE="${2:-}"
            shift 2
            ;;
        --dry-run)
            DRY_RUN=true
            shift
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

require_version HandBrake "$HANDBRAKE_VERSION"
require_version libdvdcss "$LIBDVDCSS_VERSION"
set_source_tags
require_command git
if [[ "$DRY_RUN" == false ]]; then
    require_command base64
fi

if [[ "$DRY_RUN" == false ]]; then
    require_value "SWIFTRIP_AUTOMATION_TOKEN" "$AUTOMATION_TOKEN"
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/swiftrip-source-sync.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

authenticated_git() {
    if [[ "$DRY_RUN" == true || -z "$AUTOMATION_TOKEN" ]]; then
        git "$@"
        return
    fi

    local encoded_credentials
    encoded_credentials="$(printf 'x-access-token:%s' "$AUTOMATION_TOKEN" | base64 | tr -d '\n')"
    git -c "http.extraheader=Authorization: Basic $encoded_credentials" "$@"
}

# Prints the release's tag name and the commit it points to.
resolve_upstream_tag() {
    local repository_url="$1"
    local version="$2"
    local candidate
    local commit

    for candidate in "$version" "v$version" "v_${version//./_}"; do
        commit="$(source_tag_commit "$repository_url" "$candidate")" || return 1
        if [[ -n "$commit" ]]; then
            print -r -- "$candidate $commit"
            return 0
        fi
    done

    echo "ERROR: Could not find upstream release tag for $version in $repository_url" >&2
    return 1
}

# Checks out exactly the commit the release tag was resolved to. The ref is written
# in full because a branch can have the same name. The whole history comes with it: a
# repository that lacks the older commits refuses a push from a shallow copy.
check_out_tag() {
    local repository_url="$1"
    local tag_name="$2"
    local expected_commit="$3"
    local destination="$4"
    local commit

    git init --quiet "$destination"
    source_git -C "$destination" fetch --quiet --no-tags "$repository_url" "refs/tags/$tag_name"
    git -C "$destination" checkout --quiet --detach FETCH_HEAD
    commit="$(git -C "$destination" rev-parse HEAD)"
    if [[ "$commit" != "$expected_commit" ]]; then
        echo "ERROR: Tag $tag_name in $repository_url is $commit, not the expected $expected_commit." >&2
        exit 1
    fi
}

push_tag() {
    local source_dir="$1"
    local repository_url="$2"
    local tag_name="$3"

    if [[ "$DRY_RUN" == true ]]; then
        echo "DRY RUN: would push $tag_name to $repository_url" >&2
        return 0
    fi

    authenticated_git -C "$source_dir" \
        push --quiet "$repository_url" "HEAD:refs/tags/$tag_name"
}

# Prints the commit of a tool's SwiftRip source tag, making the tag if it is missing.
ensure_source_tag() {
    local label="$1"
    local version="$2"
    local upstream_url="$3"
    local source_url="$4"
    local source_tag="$5"
    local source_dir="$WORK_DIR/$label"
    local libdvdread_patch="contrib/libdvdread/A03-macOS-hardened-runtime-dlopen.patch"
    local upstream
    local commit

    commit="$(source_tag_commit "$source_url" "$source_tag")" || return 1
    if [[ -n "$commit" ]]; then
        echo "$label source tag already exists: $source_tag ($commit)" >&2
        print -r -- "$commit"
        return 0
    fi

    upstream="$(resolve_upstream_tag "$upstream_url" "$version")" || return 1
    echo "Creating $source_tag from upstream tag ${upstream% *}..." >&2
    check_out_tag "$upstream_url" "${upstream% *}" "${upstream#* }" "$source_dir"

    # libdvdcss is tagged unchanged. HandBrake gets SwiftRip's one patch.
    if [[ "$label" == HandBrake ]]; then
        "$PATCH_SCRIPT" "$source_dir/$libdvdread_patch" >&2
        git -C "$source_dir" add "$libdvdread_patch"
        if ! git -C "$source_dir" diff --cached --quiet; then
            git -C "$source_dir" \
                -c user.name="SwiftRip upstream automation" \
                -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
                commit --quiet -m "Load libdvdcss from app bundle frameworks"
        fi
    fi

    push_tag "$source_dir" "$source_url" "$source_tag"
    git -C "$source_dir" rev-parse HEAD
}

echo "SwiftRip upstream source synchronization"
echo "HandBrake:  $HANDBRAKE_VERSION"
echo "libdvdcss:  $LIBDVDCSS_VERSION"
echo "Dry run:    $DRY_RUN"

HANDBRAKE_COMMIT="$(ensure_source_tag HandBrake "$HANDBRAKE_VERSION" "$HANDBRAKE_UPSTREAM_URL" "$HANDBRAKE_SOURCE_URL" "$HANDBRAKE_TAG")"
LIBDVDCSS_COMMIT="$(ensure_source_tag libdvdcss "$LIBDVDCSS_VERSION" "$LIBDVDCSS_UPSTREAM_URL" "$LIBDVDCSS_SOURCE_URL" "$LIBDVDCSS_TAG")"

echo "HandBrake fork commit:  $HANDBRAKE_COMMIT"
echo "libdvdcss fork commit:  $LIBDVDCSS_COMMIT"

if [[ -n "$OUTPUT_FILE" ]]; then
    write_sources "$OUTPUT_FILE"
fi
