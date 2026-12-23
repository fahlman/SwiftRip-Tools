#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMMON_SCRIPT="$SCRIPT_DIR/lib/common.zsh"
HANDBRAKE_SCRIPT="$SCRIPT_DIR/build-handbrakecli.zsh"
LIBDVDCSS_SCRIPT="$SCRIPT_DIR/build-libdvdcss.zsh"
DEFAULT_OUTPUT_DIR="$ROOT_DIR/PreparedToolUpdate"
OUTPUT_DIR="$DEFAULT_OUTPUT_DIR"
HANDBRAKE_VERSION_INPUT=""
LIBDVDCSS_VERSION_INPUT=""
TOOLS_REPOSITORY="${SWIFTRIP_TOOLS_REPOSITORY:-fahlman/SwiftRip-Tools}"
HANDBRAKE_UPSTREAM_REPOSITORY_URL="${SWIFTRIP_HANDBRAKE_UPSTREAM_REPOSITORY_URL:-https://github.com/HandBrake/HandBrake.git}"
HANDBRAKE_SWIFTRIP_REPOSITORY_URL="${SWIFTRIP_HANDBRAKE_REPOSITORY_URL:-https://github.com/fahlman/SwiftRip-HandBrake.git}"
LIBDVDCSS_SWIFTRIP_REPOSITORY_URL="${SWIFTRIP_LIBDVDCSS_REPOSITORY_URL:-https://github.com/fahlman/SwiftRip-libdvdcss.git}"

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

# What publish-swiftrip-tools.zsh records as this repository's pins, and the commit
# whose scripts made the package. Uncommitted changes add "-dirty", which it refuses.
write_sources() {
    local tools_revision changes

    tools_revision="$(git -C "$ROOT_DIR" rev-parse HEAD)"
    changes="$(uncommitted_changes "$ROOT_DIR")"
    if [[ -n "$changes" ]]; then
        tools_revision+="-dirty"
    fi
    cat > "$1" <<EOF
{
  "toolsRevision": $(json_escape "$tools_revision"),
  "handbrake": {
    "version": $(json_escape "$HANDBRAKE_VERSION"),
    "tag": $(json_escape "$HANDBRAKE_SWIFTRIP_TAG"),
    "commit": $(json_escape "$HANDBRAKE_SWIFTRIP_COMMIT")
  },
  "libdvdcss": {
    "version": $(json_escape "$LIBDVDCSS_VERSION"),
    "tag": $(json_escape "$LIBDVDCSS_SWIFTRIP_TAG"),
    "commit": $(json_escape "$LIBDVDCSS_SWIFTRIP_COMMIT")
  }
}
EOF
}

resolve_tag_commit() {
    local repository_url="$1"
    local tag_name="$2"
    local commit

    commit="$(
        git ls-remote --tags "$repository_url" "refs/tags/${tag_name}^{}" \
            | /usr/bin/awk '{ print $1; exit }'
    )"
    if [[ -z "$commit" ]]; then
        commit="$(
            git ls-remote --tags "$repository_url" "refs/tags/${tag_name}" \
                | /usr/bin/awk '{ print $1; exit }'
        )"
    fi

    print -r -- "$commit"
}

# A caller that already recorded a source commit must build that commit.
require_supplied_commit() {
    local label="$1"
    local supplied="$2"
    local resolved="$3"

    if [[ -n "$supplied" && "$supplied" != "$resolved" ]]; then
        echo "ERROR: $label source tag does not match the supplied commit." >&2
        echo "Supplied: $supplied" >&2
        echo "Resolved: $resolved" >&2
        exit 1
    fi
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

if [[ -z "$HANDBRAKE_VERSION_INPUT" ]]; then
    HANDBRAKE_VERSION_INPUT="$(read_assignment "$HANDBRAKE_SCRIPT" "HANDBRAKE_VERSION")"
fi
if [[ -z "$LIBDVDCSS_VERSION_INPUT" ]]; then
    LIBDVDCSS_VERSION_INPUT="$(read_assignment "$LIBDVDCSS_SCRIPT" "LIBDVDCSS_VERSION")"
fi

HANDBRAKE_VERSION="${HANDBRAKE_VERSION_INPUT#v}"
LIBDVDCSS_VERSION="${LIBDVDCSS_VERSION_INPUT#v}"
require_value "handbrake version" "$HANDBRAKE_VERSION"
require_value "libdvdcss version" "$LIBDVDCSS_VERSION"
if [[ ! "$HANDBRAKE_VERSION" =~ '^[0-9]+(\.[0-9]+){1,3}$' ]]; then
    echo "ERROR: HandBrake version must look like 1.11.2." >&2
    exit 64
fi
if [[ ! "$LIBDVDCSS_VERSION" =~ '^[0-9]+(\.[0-9]+){1,3}$' ]]; then
    echo "ERROR: libdvdcss version must look like 1.6.0." >&2
    exit 64
fi

LIBDVDCSS_SWIFTRIP_TAG="swiftrip-libdvdcss-${LIBDVDCSS_VERSION}"
HANDBRAKE_SWIFTRIP_TAG="swiftrip-handbrake-${HANDBRAKE_VERSION}"
PACKAGE_VERSION="$(swiftrip_tools_package_version "$HANDBRAKE_VERSION" "$LIBDVDCSS_VERSION")"
RELEASE_TAG="$PACKAGE_VERSION"
RELEASE_BASE_URL="https://github.com/${TOOLS_REPOSITORY}/releases/download/${RELEASE_TAG}"

echo "SwiftRip-Tools prepare update"
echo "Root:             $ROOT_DIR"
echo "Output:           $OUTPUT_DIR"
echo "HandBrake:        $HANDBRAKE_VERSION"
echo "HandBrake fork:   $HANDBRAKE_SWIFTRIP_TAG"
echo "libdvdcss:        $LIBDVDCSS_VERSION"
echo "Release tag:      $RELEASE_TAG"

HANDBRAKE_UPSTREAM_TAG=""
for candidate_tag in "$HANDBRAKE_VERSION" "v$HANDBRAKE_VERSION" "v_${HANDBRAKE_VERSION//./_}"; do
    if git ls-remote --exit-code --tags "$HANDBRAKE_UPSTREAM_REPOSITORY_URL" \
        "refs/tags/${candidate_tag}" "refs/tags/${candidate_tag}^{}" >/dev/null 2>&1; then
        HANDBRAKE_UPSTREAM_TAG="$candidate_tag"
        break
    fi
done
if [[ -z "$HANDBRAKE_UPSTREAM_TAG" ]]; then
    echo "ERROR: Upstream HandBrake tag was not found for version: $HANDBRAKE_VERSION" >&2
    echo "Repository: $HANDBRAKE_UPSTREAM_REPOSITORY_URL" >&2
    exit 1
fi
echo "HandBrake upstream tag: $HANDBRAKE_UPSTREAM_TAG"

HANDBRAKE_SWIFTRIP_COMMIT="$(resolve_tag_commit "$HANDBRAKE_SWIFTRIP_REPOSITORY_URL" "$HANDBRAKE_SWIFTRIP_TAG")"
if [[ -z "$HANDBRAKE_SWIFTRIP_COMMIT" ]]; then
    echo "ERROR: SwiftRip-HandBrake fork tag was not found: $HANDBRAKE_SWIFTRIP_TAG" >&2
    echo "Create and push that fork tag before preparing SwiftRip-Tools packages." >&2
    exit 1
fi

require_supplied_commit HandBrake "${SWIFTRIP_HANDBRAKE_SWIFTRIP_COMMIT:-}" "$HANDBRAKE_SWIFTRIP_COMMIT"
echo "HandBrake fork commit: $HANDBRAKE_SWIFTRIP_COMMIT"

LIBDVDCSS_SWIFTRIP_COMMIT="$(resolve_tag_commit "$LIBDVDCSS_SWIFTRIP_REPOSITORY_URL" "$LIBDVDCSS_SWIFTRIP_TAG")"
if [[ -z "$LIBDVDCSS_SWIFTRIP_COMMIT" ]]; then
    echo "ERROR: SwiftRip-libdvdcss source tag was not found: $LIBDVDCSS_SWIFTRIP_TAG" >&2
    echo "Create and push that source tag before preparing SwiftRip-Tools packages." >&2
    exit 1
fi

require_supplied_commit libdvdcss "${SWIFTRIP_LIBDVDCSS_SWIFTRIP_COMMIT:-}" "$LIBDVDCSS_SWIFTRIP_COMMIT"
echo "libdvdcss fork commit: $LIBDVDCSS_SWIFTRIP_COMMIT"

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
write_sources "$OUTPUT_DIR/sources.json"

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

    SWIFTRIP_HANDBRAKE_VERSION="$HANDBRAKE_VERSION" \
    SWIFTRIP_HANDBRAKE_REPOSITORY_URL="$HANDBRAKE_SWIFTRIP_REPOSITORY_URL" \
    SWIFTRIP_HANDBRAKE_SWIFTRIP_TAG="$HANDBRAKE_SWIFTRIP_TAG" \
    SWIFTRIP_HANDBRAKE_SWIFTRIP_COMMIT="$HANDBRAKE_SWIFTRIP_COMMIT" \
    SWIFTRIP_LIBDVDCSS_VERSION="$LIBDVDCSS_VERSION" \
    SWIFTRIP_LIBDVDCSS_REPOSITORY_URL="$LIBDVDCSS_SWIFTRIP_REPOSITORY_URL" \
    SWIFTRIP_LIBDVDCSS_SWIFTRIP_TAG="$LIBDVDCSS_SWIFTRIP_TAG" \
    SWIFTRIP_LIBDVDCSS_SWIFTRIP_COMMIT="$LIBDVDCSS_SWIFTRIP_COMMIT" \
    SWIFTRIP_TOOLS_ARCH="$arch" \
        "$SCRIPT_DIR/build-swiftrip-tools.zsh"

    SWIFTRIP_HANDBRAKE_VERSION="$HANDBRAKE_VERSION" \
    SWIFTRIP_LIBDVDCSS_VERSION="$LIBDVDCSS_VERSION" \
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
- SwiftRip-HandBrake fork tag: \`${HANDBRAKE_SWIFTRIP_TAG}\`
- SwiftRip-HandBrake pinned commit: \`${HANDBRAKE_SWIFTRIP_COMMIT}\`
- SwiftRip libdvdcss source tag: \`${LIBDVDCSS_SWIFTRIP_TAG}\`
- SwiftRip libdvdcss pinned commit: \`${LIBDVDCSS_SWIFTRIP_COMMIT}\`

The generated manifests pin the candidate release asset URLs and SHA-256 checksums. The assets are published after the build and verification steps succeed.
EOF

diff -u "$ROOT_DIR/Manifest/swiftrip-tools.json" "$OUTPUT_DIR/Manifest/swiftrip-tools.json" > "$OUTPUT_DIR/manifest.diff" || true

summary_path="$OUTPUT_DIR/summary.md"
cat > "$summary_path" <<EOF
# SwiftRip-Tools Prepared Update

## Requested Update

- HandBrake: ${HANDBRAKE_VERSION}
- HandBrake fork tag: \`${HANDBRAKE_SWIFTRIP_TAG}\`
- HandBrake fork commit: \`${HANDBRAKE_SWIFTRIP_COMMIT}\`
- libdvdcss: ${LIBDVDCSS_VERSION}
- libdvdcss source tag: \`${LIBDVDCSS_SWIFTRIP_TAG}\`
- libdvdcss source commit: \`${LIBDVDCSS_SWIFTRIP_COMMIT}\`
- Candidate release tag: \`${RELEASE_TAG}\`

## Packages

| Arch | Package | SHA-256 |
| --- | --- | --- |
| arm64 | \`${package_name_by_arch[arm64]}\` | \`${package_sha_by_arch[arm64]}\` |

## Generated Files

- \`Manifest/swiftrip-tools.json\`
- \`sources.json\`
- \`ReleaseNotes/${PACKAGE_VERSION}.md\`
- \`LIBRARY_LICENSES.md\`
- \`manifest.diff\`
- Candidate package tarballs under \`Packages/\`

## Release Flow

\`Scripts/publish-swiftrip-tools.zsh\` commits the generated manifest and source
pins, publishes the package release tagged at that commit, and pushes it to
SwiftRip-Tools. The automatic update runs it, then sends that revision to
SwiftRip for its next release tag.
EOF

echo ""
echo "Prepared update artifacts:"
find "$OUTPUT_DIR" -maxdepth 3 -type f | sort
echo ""
echo "Summary: $summary_path"
