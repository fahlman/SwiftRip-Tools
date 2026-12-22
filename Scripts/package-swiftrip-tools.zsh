#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TOOLS_DIR="$ROOT_DIR"
PACKAGE_DIR="$TOOLS_DIR/Packages"
VERIFY_SCRIPT="$SCRIPT_DIR/verify-swiftrip-tools.zsh"
COMMON_SCRIPT="$SCRIPT_DIR/lib/common.zsh"

# shellcheck source=/dev/null
source "$COMMON_SCRIPT"

if (( $# )); then
    echo "Usage: $0" >&2
    exit 64
fi

# The package is named for the sources that were built. The manifest names the package
# that is already published.
read_sources "$SOURCES_FILE"
PACKAGE_VERSION="$(swiftrip_tools_package_version "$HANDBRAKE_VERSION" "$LIBDVDCSS_VERSION")"
ARTIFACT_NAME="$(swiftrip_tools_artifact_name "$PACKAGE_VERSION")"
PACKAGE_PATH="$PACKAGE_DIR/$ARTIFACT_NAME"
TAR_PATH="$PACKAGE_DIR/${ARTIFACT_NAME:r}"

echo "SwiftRip-Tools package"
echo "Root:     $ROOT_DIR"
echo "Version:  $PACKAGE_VERSION"
echo "Package:  $PACKAGE_PATH"

"$VERIFY_SCRIPT"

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
    cp "$TOOLS_DIR/Artifacts/macos-$TOOLS_ARCH/$file_name" "$STAGING_DIR/macos-$TOOLS_ARCH/$file_name"
done
chmod 755 "$STAGING_DIR/macos-$TOOLS_ARCH/"*
TZ=UTC touch -t 200001010000 "$STAGING_DIR/macos-$TOOLS_ARCH/"*
COPYFILE_DISABLE=1 /usr/bin/tar -cf "$TAR_PATH" \
    --format ustar --no-xattrs --uid 0 --gid 0 --uname root --gname wheel \
    -C "$STAGING_DIR" \
    "macos-$TOOLS_ARCH/HandBrakeCLI" \
    "macos-$TOOLS_ARCH/libdvdcss.2.dylib"
/usr/bin/gzip -n "$TAR_PATH"

echo ""
echo "Package contents:"
/usr/bin/tar -tvzf "$PACKAGE_PATH"

echo ""
echo "Package SHA-256:"
echo "$(sha256_file "$PACKAGE_PATH")  $PACKAGE_PATH"
