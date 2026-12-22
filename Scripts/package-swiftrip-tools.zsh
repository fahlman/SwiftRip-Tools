#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TOOLS_DIR="$ROOT_DIR"
ARTIFACTS_ROOT="$TOOLS_DIR/Artifacts"
TOOLS_ARCH="${SWIFTRIP_TOOLS_ARCH:-arm64}"
PACKAGE_DIR="$TOOLS_DIR/Packages"
VERIFY_SCRIPT="$SCRIPT_DIR/verify-swiftrip-tools.zsh"
COMMON_SCRIPT="$SCRIPT_DIR/lib/common.zsh"

# shellcheck source=/dev/null
source "$COMMON_SCRIPT"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --arch)
            TOOLS_ARCH="${2:-}"
            shift 2
            ;;
        *)
            echo "Usage: $0 [--arch arm64]"
            exit 64
            ;;
    esac
done

assert_supported_tools_arch "$TOOLS_ARCH"

MANIFEST_FILE="$(manifest_file_for_arch "$TOOLS_DIR" "$TOOLS_ARCH")"
if [[ ! -f "$MANIFEST_FILE" ]]; then
    echo "ERROR: Missing SwiftRip-Tools manifest for $TOOLS_ARCH:"
    echo "$MANIFEST_FILE"
    exit 1
fi

PACKAGE_VERSION="${SWIFTRIP_TOOLS_PACKAGE_VERSION:-$(json_value "$MANIFEST_FILE" version)}"
ARTIFACT_NAME="${SWIFTRIP_TOOLS_ARTIFACT_NAME:-$(json_value "$MANIFEST_FILE" artifactName)}"
EXPECTED_SHA256="${SWIFTRIP_TOOLS_EXPECTED_SHA256:-$(json_value "$MANIFEST_FILE" sha256)}"
PACKAGE_PATH="$PACKAGE_DIR/$ARTIFACT_NAME"
TAR_PATH="$PACKAGE_DIR/${ARTIFACT_NAME:r}"

echo "SwiftRip-Tools package"
echo "Root:     $ROOT_DIR"
echo "Manifest: $MANIFEST_FILE"
echo "Version:  $PACKAGE_VERSION"
echo "Package:  $PACKAGE_PATH"
echo "Arch:     $TOOLS_ARCH"

SWIFTRIP_TOOLS_ARCH="$TOOLS_ARCH" "$VERIFY_SCRIPT"

mkdir -p "$PACKAGE_DIR"
rm -f "$PACKAGE_PATH"
rm -f "$TAR_PATH"

echo ""
echo "Creating package..."
# The same two files always make the same package. A copy gets a fixed date and
# permissions, and the archive names no account from this Mac.
STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/swiftrip-tools-package.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT
mkdir "$STAGING_DIR/macos-$TOOLS_ARCH"
for file_name in HandBrakeCLI libdvdcss.2.dylib; do
    cp "$ARTIFACTS_ROOT/macos-$TOOLS_ARCH/$file_name" "$STAGING_DIR/macos-$TOOLS_ARCH/$file_name"
done
chmod 755 "$STAGING_DIR/macos-$TOOLS_ARCH/"*
TZ=UTC touch -t 200001010000 "$STAGING_DIR/macos-$TOOLS_ARCH/"*
COPYFILE_DISABLE=1 /usr/bin/tar -cf "$TAR_PATH" \
    --format ustar --no-xattrs --uid 0 --gid 0 --uname root --gname wheel \
    -C "$STAGING_DIR" \
    "macos-$TOOLS_ARCH/HandBrakeCLI" \
    "macos-$TOOLS_ARCH/libdvdcss.2.dylib"
/usr/bin/gzip -n "$TAR_PATH"

ACTUAL_SHA256="$(sha256_file "$PACKAGE_PATH")"

echo ""
echo "Package contents:"
/usr/bin/tar -tvzf "$PACKAGE_PATH"

echo ""
echo "Package SHA-256:"
echo "$ACTUAL_SHA256  $PACKAGE_PATH"

if [[ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]]; then
    echo ""
    echo "WARNING: Package checksum does not match the manifest."
    echo "Manifest: $EXPECTED_SHA256"
    echo "Package:  $ACTUAL_SHA256"
    echo "Update $MANIFEST_FILE before publishing this package."
fi
