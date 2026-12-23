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

require_version HandBrake "$HANDBRAKE_VERSION"
require_version libdvdcss "$LIBDVDCSS_VERSION"
require_value "SWIFTRIP_AUTOMATION_TOKEN" "$AUTOMATION_TOKEN"
require_command git
require_command gh
require_command python3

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

SWIFTRIP_AUTOMATION_TOKEN="$AUTOMATION_TOKEN" \
    "$SYNC_SCRIPT" \
    --handbrake-version "$HANDBRAKE_VERSION" \
    --libdvdcss-version "$LIBDVDCSS_VERSION" \
    --output-file "$WORK_DIR/sources.json"

SWIFTRIP_TOOLS_SOURCES="$WORK_DIR/sources.json" "$PREPARE_SCRIPT" --output-dir "$OUTPUT_DIR"

GH_TOKEN="$AUTOMATION_TOKEN" \
    GIT_AUTHOR_NAME="SwiftRip upstream automation" \
    GIT_AUTHOR_EMAIL="41898282+github-actions[bot]@users.noreply.github.com" \
    GIT_COMMITTER_NAME="SwiftRip upstream automation" \
    GIT_COMMITTER_EMAIL="41898282+github-actions[bot]@users.noreply.github.com" \
    "$PUBLISH_SCRIPT" --prepared-dir "$OUTPUT_DIR"

PACKAGE_VERSION="$(json_value "$ROOT_DIR/Manifest/swiftrip-tools.json" version)"
RELEASE_TAG="$PACKAGE_VERSION"
TOOLS_REVISION="$(<"$OUTPUT_DIR/published-revision.txt")"
read_sources "$PINNED_SOURCES_FILE"

echo "Dispatching tool update to SwiftRip at $TOOLS_REVISION..."
/usr/bin/python3 - "$TOOLS_REPOSITORY" "$TOOLS_REVISION" "$PACKAGE_VERSION" "$RELEASE_TAG" "$HANDBRAKE_VERSION" "$HANDBRAKE_TAG" "$HANDBRAKE_COMMIT" "$LIBDVDCSS_VERSION" "$LIBDVDCSS_TAG" "$LIBDVDCSS_COMMIT" <<'PY' | GH_TOKEN="$AUTOMATION_TOKEN" gh api --method POST "repos/$SWIFTRIP_REPOSITORY/dispatches" --input -
import json
import sys

(
    tools_repository,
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
            "tools_repository": tools_repository,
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

echo "Automatic SwiftRip upstream update complete."
