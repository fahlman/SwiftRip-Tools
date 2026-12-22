#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMMON_SCRIPT="$SCRIPT_DIR/lib/common.zsh"
SYNC_SCRIPT="$SCRIPT_DIR/sync-upstream-sources.zsh"
PREPARE_SCRIPT="$SCRIPT_DIR/prepare-tool-update.zsh"
PUBLISH_SCRIPT="$SCRIPT_DIR/publish-swiftrip-tools.zsh"
SWIFTRIP_REPOSITORY="${SWIFTRIP_APP_REPOSITORY:-fahlman/SwiftRip}"
HANDBRAKE_VERSION=""
LIBDVDCSS_VERSION=""
AUTOMATION_TOKEN="${SWIFTRIP_AUTOMATION_TOKEN:-${GITHUB_TOKEN:-}}"
WORK_DIR=""
OUTPUT_DIR="$ROOT_DIR/PreparedToolUpdate"

# shellcheck source=/dev/null
source "$COMMON_SCRIPT"

usage() {
    cat <<'USAGE'
Usage: Scripts/automatic-upstream-update.zsh --handbrake-version VERSION --libdvdcss-version VERSION

Synchronize exact upstream source tags, build and package the Apple silicon
tools, commit this repository's pins, publish a SwiftRip-Tools GitHub release
tagged at that commit, then push the pins and dispatch that revision to SwiftRip.

Required environment:
  SWIFTRIP_AUTOMATION_TOKEN  Token with write access to SwiftRip-Tools,
                             SwiftRip-HandBrake, SwiftRip-libdvdcss, and the
                             SwiftRip repository dispatch API.

Options:
  --handbrake-version VERSION  HandBrake version to publish.
  --libdvdcss-version VERSION  libdvdcss version to publish.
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

require_value "HandBrake version" "$HANDBRAKE_VERSION"
require_value "libdvdcss version" "$LIBDVDCSS_VERSION"
require_value "SWIFTRIP_AUTOMATION_TOKEN" "$AUTOMATION_TOKEN"
require_command git
require_command gh
require_command curl
require_command python3

if [[ ! "$HANDBRAKE_VERSION" =~ '^[0-9]+(\.[0-9]+){1,3}$' ]]; then
    echo "ERROR: Invalid HandBrake version: $HANDBRAKE_VERSION" >&2
    exit 64
fi
if [[ ! "$LIBDVDCSS_VERSION" =~ '^[0-9]+(\.[0-9]+){1,3}$' ]]; then
    echo "ERROR: Invalid libdvdcss version: $LIBDVDCSS_VERSION" >&2
    exit 64
fi

# Each step below is given the settings it uses, and no others.
unset SWIFTRIP_AUTOMATION_TOKEN GITHUB_TOKEN GH_TOKEN

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/swiftrip-automatic-update.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

echo "SwiftRip automatic upstream update"
echo "HandBrake:  $HANDBRAKE_VERSION"
echo "libdvdcss:  $LIBDVDCSS_VERSION"
echo "App repo:   $SWIFTRIP_REPOSITORY"

# Checked before the source tags are pushed and the tools are built, and again when
# publishing.
GH_TOKEN="$AUTOMATION_TOKEN" "$PUBLISH_SCRIPT" --check "$HANDBRAKE_VERSION" "$LIBDVDCSS_VERSION"

SOURCE_METADATA="$WORK_DIR/source.env"
SWIFTRIP_AUTOMATION_TOKEN="$AUTOMATION_TOKEN" \
    "$SYNC_SCRIPT" \
    --handbrake-version "$HANDBRAKE_VERSION" \
    --libdvdcss-version "$LIBDVDCSS_VERSION" \
    --output-file "$SOURCE_METADATA"

# The synchronization script writes only validated hexadecimal commits and
# version/tag values. Keep the generated metadata private to this job.
source "$SOURCE_METADATA"

SWIFTRIP_HANDBRAKE_VERSION="$HANDBRAKE_VERSION" \
    SWIFTRIP_HANDBRAKE_REPOSITORY_URL="https://github.com/fahlman/SwiftRip-HandBrake.git" \
    SWIFTRIP_HANDBRAKE_SWIFTRIP_TAG="$handbrake_tag" \
    SWIFTRIP_HANDBRAKE_SWIFTRIP_COMMIT="$handbrake_commit" \
    SWIFTRIP_LIBDVDCSS_VERSION="$LIBDVDCSS_VERSION" \
    SWIFTRIP_LIBDVDCSS_REPOSITORY_URL="https://github.com/fahlman/SwiftRip-libdvdcss.git" \
    SWIFTRIP_LIBDVDCSS_SWIFTRIP_TAG="$libdvdcss_tag" \
    SWIFTRIP_LIBDVDCSS_SWIFTRIP_COMMIT="$libdvdcss_commit" \
    "$PREPARE_SCRIPT" \
    --handbrake-version "$HANDBRAKE_VERSION" \
    --libdvdcss-version "$LIBDVDCSS_VERSION" \
    --output-dir "$OUTPUT_DIR"

GH_TOKEN="$AUTOMATION_TOKEN" \
    GIT_AUTHOR_NAME="SwiftRip upstream automation" \
    GIT_AUTHOR_EMAIL="41898282+github-actions[bot]@users.noreply.github.com" \
    GIT_COMMITTER_NAME="SwiftRip upstream automation" \
    GIT_COMMITTER_EMAIL="41898282+github-actions[bot]@users.noreply.github.com" \
    "$PUBLISH_SCRIPT" --prepared-dir "$OUTPUT_DIR"

PACKAGE_VERSION="$(json_value "$ROOT_DIR/Manifest/swiftrip-tools.json" version)"
RELEASE_TAG="$PACKAGE_VERSION"
TOOLS_REVISION="$(git -C "$ROOT_DIR" rev-parse HEAD)"

echo "Dispatching tool update to SwiftRip at $TOOLS_REVISION..."
/usr/bin/python3 - "$SWIFTRIP_REPOSITORY" "$TOOLS_REVISION" "$PACKAGE_VERSION" "$RELEASE_TAG" "$HANDBRAKE_VERSION" "$handbrake_tag" "$handbrake_commit" "$LIBDVDCSS_VERSION" "$libdvdcss_tag" "$libdvdcss_commit" <<'PY' | GH_TOKEN="$AUTOMATION_TOKEN" gh api --method POST "repos/$SWIFTRIP_REPOSITORY/dispatches" --input -
import json
import sys

(
    repository,
    tools_revision,
    package_version,
    release_tag,
    handbrake_version,
    handbrake_tag,
    handbrake_commit,
    libdvdcss_version,
    libdvdcss_tag,
    libdvdcss_commit,
) = sys.argv[1:]

json.dump(
    {
        "event_type": "swiftrip-tools-updated",
        "client_payload": {
            "tools_repository": "fahlman/SwiftRip-Tools",
            "tools_revision": tools_revision,
            "package_version": package_version,
            "tools_release_tag": release_tag,
            "handbrake_version": handbrake_version,
            "handbrake_source_tag": handbrake_tag,
            "handbrake_source_commit": handbrake_commit,
            "libdvdcss_version": libdvdcss_version,
            "libdvdcss_source_tag": libdvdcss_tag,
            "libdvdcss_source_commit": libdvdcss_commit,
        },
    },
    sys.stdout,
)
PY

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    {
        print -r -- "package_version=$PACKAGE_VERSION"
        print -r -- "release_tag=$RELEASE_TAG"
        print -r -- "tools_revision=$TOOLS_REVISION"
    } >> "$GITHUB_OUTPUT"
fi

echo "Automatic SwiftRip upstream update complete."
