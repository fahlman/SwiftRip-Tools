#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMMON_SCRIPT="$SCRIPT_DIR/lib/common.zsh"
DEFAULT_OUTPUT_DIR="$ROOT_DIR/PreparedToolUpdate"
OUTPUT_DIR="$DEFAULT_OUTPUT_DIR"
HANDBRAKE_VERSION_INPUT=""
LIBDVDCSS_VERSION_INPUT=""

# shellcheck source=/dev/null
source "$COMMON_SCRIPT"

usage() {
    cat <<EOF
Usage: $0 --handbrake-version VERSION --libdvdcss-version VERSION [--output-dir PATH]

Builds and packages a proposed SwiftRip-Tools update for arm64 (Apple
silicon). The script verifies that matching SwiftRip source tags exist, builds
from those exact commits, generates package checksums, release notes,
candidate manifests, a manifest diff, and the source pins.

Results go to PreparedToolUpdate, which each run replaces. Any other folder
given with --output-dir must not exist yet.

This script publishes nothing and edits nothing else. publish-swiftrip-tools.zsh
publishes the folder it makes.
EOF
}

json_escape() {
    /usr/bin/python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$1"
}

write_manifest() {
    local output_path="$1"
    local version="$2"
    local artifact_name="$3"
    local url="$4"
    local sha256="$5"

    cat > "$output_path" <<EOF
{
  "version": $(json_escape "$version"),
  "artifactName": $(json_escape "$artifact_name"),
  "url": $(json_escape "$url"),
  "sha256": $(json_escape "$sha256")
}
EOF
}

# Prints the commit that a SwiftRip source tag names, which must be the pinned one if
# this version is pinned.
require_source_commit() {
    local label="$1"
    local repository_url="$2"
    local tag="$3"
    local pinned="$4"
    local commit

    if ! commit="$(source_tag_commit "$repository_url" "$tag")"; then
        echo "ERROR: Could not look up the $label source tag $tag, so it may or may not exist." >&2
        exit 1
    fi
    if [[ -z "$commit" ]]; then
        echo "ERROR: The $label source tag does not exist: $tag" >&2
        echo "Create it with sync-upstream-sources.zsh before preparing SwiftRip-Tools packages." >&2
        exit 1
    fi
    if [[ -n "$pinned" && "$pinned" != "$commit" ]]; then
        echo "ERROR: $label source tag $tag does not match the pinned commit." >&2
        echo "Pinned: $pinned" >&2
        echo "Tag:    $commit" >&2
        exit 1
    fi

    print -r -- "$commit"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --handbrake-version)
            HANDBRAKE_VERSION_INPUT="${2:-}"
            shift 2
            ;;
        --libdvdcss-version)
            LIBDVDCSS_VERSION_INPUT="${2:-}"
            shift 2
            ;;
        --output-dir)
            OUTPUT_DIR="${2:-}"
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

require_value "output directory" "$OUTPUT_DIR"
require_command git
require_command curl
require_command file
require_command otool
require_command tar
require_command xcrun

case "$OUTPUT_DIR" in
    /*)
        ;;
    *)
        OUTPUT_DIR="$ROOT_DIR/$OUTPUT_DIR"
        ;;
esac
# Only this script's own folder may be replaced. This early check saves the lookups.
if [[ "$OUTPUT_DIR" != "$DEFAULT_OUTPUT_DIR" && ( -e "$OUTPUT_DIR" || -L "$OUTPUT_DIR" ) ]]; then
    echo "ERROR: The output folder already exists, and preparing would replace it: $OUTPUT_DIR" >&2
    exit 1
fi

# A version that is not the pinned one has no pinned commit to compare with its tag.
read_sources "$SOURCES_FILE"
if [[ -n "$HANDBRAKE_VERSION_INPUT" && "${HANDBRAKE_VERSION_INPUT#v}" != "$HANDBRAKE_VERSION" ]]; then
    HANDBRAKE_VERSION="${HANDBRAKE_VERSION_INPUT#v}"
    HANDBRAKE_COMMIT=""
fi
if [[ -n "$LIBDVDCSS_VERSION_INPUT" && "${LIBDVDCSS_VERSION_INPUT#v}" != "$LIBDVDCSS_VERSION" ]]; then
    LIBDVDCSS_VERSION="${LIBDVDCSS_VERSION_INPUT#v}"
    LIBDVDCSS_COMMIT=""
fi
require_version HandBrake "$HANDBRAKE_VERSION"
require_version libdvdcss "$LIBDVDCSS_VERSION"
set_source_tags

PACKAGE_VERSION="$(swiftrip_tools_package_version "$HANDBRAKE_VERSION" "$LIBDVDCSS_VERSION")"
RELEASE_TAG="$PACKAGE_VERSION"
RELEASE_BASE_URL="https://github.com/${TOOLS_REPOSITORY}/releases/download/${RELEASE_TAG}"

echo "SwiftRip-Tools prepare update"
echo "Root:             $ROOT_DIR"
echo "Output:           $OUTPUT_DIR"
echo "HandBrake:        $HANDBRAKE_VERSION"
echo "HandBrake fork:   $HANDBRAKE_TAG"
echo "libdvdcss:        $LIBDVDCSS_VERSION"
echo "Release tag:      $RELEASE_TAG"

HANDBRAKE_COMMIT="$(require_source_commit HandBrake "$HANDBRAKE_SOURCE_URL" "$HANDBRAKE_TAG" "$HANDBRAKE_COMMIT")"
echo "HandBrake commit: $HANDBRAKE_COMMIT"
LIBDVDCSS_COMMIT="$(require_source_commit libdvdcss "$LIBDVDCSS_SOURCE_URL" "$LIBDVDCSS_TAG" "$LIBDVDCSS_COMMIT")"
echo "libdvdcss commit: $LIBDVDCSS_COMMIT"

# Something may have made the folder during the lookups. mkdir without -p then fails,
# so only a folder this run made is ever used.
if [[ "$OUTPUT_DIR" == "$DEFAULT_OUTPUT_DIR" ]]; then
    rm -rf "$DEFAULT_OUTPUT_DIR"
fi
mkdir -p "${OUTPUT_DIR:h}"
if ! mkdir "$OUTPUT_DIR"; then
    echo "ERROR: The output folder could not be made, so nothing was built: $OUTPUT_DIR" >&2
    exit 1
fi
mkdir "$OUTPUT_DIR/Manifest" "$OUTPUT_DIR/Packages" "$OUTPUT_DIR/ReleaseNotes"

# The commit whose scripts make this package. Uncommitted changes add "-dirty", which
# publish-swiftrip-tools.zsh refuses.
changes="$(uncommitted_changes "$ROOT_DIR")"
print -r -- "$(git -C "$ROOT_DIR" rev-parse HEAD)${changes:+-dirty}" > "$OUTPUT_DIR/tools-revision.txt"

# The build and the package both take their sources from here.
export SWIFTRIP_TOOLS_SOURCES="$OUTPUT_DIR/Manifest/sources.json"
write_sources "$SWIFTRIP_TOOLS_SOURCES"

typeset -A package_sha_by_arch
typeset -A package_name_by_arch
typeset -A package_url_by_arch

for arch in arm64; do
    assert_supported_tools_arch "$arch"

    artifact_name="$(swiftrip_tools_artifact_name "$PACKAGE_VERSION")"
    package_url="${RELEASE_BASE_URL}/${artifact_name}"
    package_name_by_arch[$arch]="$artifact_name"
    package_url_by_arch[$arch]="$package_url"

    echo ""
    echo "Preparing $arch package..."

    SWIFTRIP_TOOLS_ARCH="$arch" \
        "$SCRIPT_DIR/build-swiftrip-tools.zsh"

    "$SCRIPT_DIR/package-swiftrip-tools.zsh" --arch "$arch"

    cp "$ROOT_DIR/Build/handbrake/LIBRARY_LICENSES.md" "$OUTPUT_DIR/LIBRARY_LICENSES.md"

    package_path="$ROOT_DIR/Packages/$artifact_name"
    require_file "$package_path" "$arch package"

    package_sha="$(sha256_file "$package_path")"
    package_sha_by_arch[$arch]="$package_sha"
    cp "$package_path" "$OUTPUT_DIR/Packages/$artifact_name"

    echo "$package_sha  $artifact_name" > "$OUTPUT_DIR/Packages/${artifact_name}.sha256"

    case "$arch" in
        arm64)
            manifest_name="swiftrip-tools.json"
            ;;
    esac

    write_manifest \
        "$OUTPUT_DIR/Manifest/$manifest_name" \
        "$PACKAGE_VERSION" \
        "$artifact_name" \
        "$package_url" \
        "$package_sha"
done

release_notes_path="$OUTPUT_DIR/ReleaseNotes/${PACKAGE_VERSION}.md"
cat > "$release_notes_path" <<EOF
# HandBrake ${HANDBRAKE_VERSION} + libdvdcss ${LIBDVDCSS_VERSION}

Prepared SwiftRip-Tools package set for SwiftRip.app.

## Components

- HandBrakeCLI: ${HANDBRAKE_VERSION}, which contains [other free libraries](https://github.com/${TOOLS_REPOSITORY}/blob/${RELEASE_TAG}/LIBRARY_LICENSES.md)
- libdvdcss: ${LIBDVDCSS_VERSION}

## Assets

- \`${package_name_by_arch[arm64]}\`
  - SHA-256: \`${package_sha_by_arch[arm64]}\`

## Provenance

- Upstream HandBrake: ${HANDBRAKE_VERSION}
- SwiftRip-HandBrake fork tag: \`${HANDBRAKE_TAG}\`
- SwiftRip-HandBrake pinned commit: \`${HANDBRAKE_COMMIT}\`
- SwiftRip libdvdcss source tag: \`${LIBDVDCSS_TAG}\`
- SwiftRip libdvdcss pinned commit: \`${LIBDVDCSS_COMMIT}\`

The generated manifests pin the candidate release asset URLs and SHA-256 checksums. The assets are published after the build and verification steps succeed.
EOF

diff -u "$ROOT_DIR/Manifest/swiftrip-tools.json" "$OUTPUT_DIR/Manifest/swiftrip-tools.json" > "$OUTPUT_DIR/manifest.diff" || true

summary_path="$OUTPUT_DIR/summary.md"
cat > "$summary_path" <<EOF
# SwiftRip-Tools Prepared Update

## Requested Update

- HandBrake: ${HANDBRAKE_VERSION}
- HandBrake fork tag: \`${HANDBRAKE_TAG}\`
- HandBrake fork commit: \`${HANDBRAKE_COMMIT}\`
- libdvdcss: ${LIBDVDCSS_VERSION}
- libdvdcss source tag: \`${LIBDVDCSS_TAG}\`
- libdvdcss source commit: \`${LIBDVDCSS_COMMIT}\`
- Candidate release tag: \`${RELEASE_TAG}\`

## Packages

| Arch | Package | SHA-256 |
| --- | --- | --- |
| arm64 | \`${package_name_by_arch[arm64]}\` | \`${package_sha_by_arch[arm64]}\` |

## Generated Files

- \`Manifest/swiftrip-tools.json\`
- \`Manifest/sources.json\`
- \`tools-revision.txt\`
- \`ReleaseNotes/${PACKAGE_VERSION}.md\`
- \`LIBRARY_LICENSES.md\`
- \`manifest.diff\`
- Candidate package tarballs under \`Packages/\`

## Release Flow

\`Scripts/publish-swiftrip-tools.zsh\` commits both generated manifests,
publishes the package release tagged at that commit, and pushes it to
SwiftRip-Tools. The automatic update runs it, then sends that revision to
SwiftRip for its next release tag.
EOF

echo ""
echo "Prepared update artifacts:"
find "$OUTPUT_DIR" -maxdepth 3 -type f | sort
echo ""
echo "Summary: $summary_path"
