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

# The package is named for the versions the build scripts used: the pinned ones, or the
# same overrides. The manifest names the package that is already published.
HANDBRAKE_VERSION="${SWIFTRIP_HANDBRAKE_VERSION:-$(read_assignment "$SCRIPT_DIR/build-handbrakecli.zsh" HANDBRAKE_VERSION)}"
LIBDVDCSS_VERSION="${SWIFTRIP_LIBDVDCSS_VERSION:-$(read_assignment "$SCRIPT_DIR/build-libdvdcss.zsh" LIBDVDCSS_VERSION)}"
PACKAGE_VERSION="$(swiftrip_tools_package_version "$HANDBRAKE_VERSION" "$LIBDVDCSS_VERSION")"
ARTIFACT_NAME="$(swiftrip_tools_artifact_name "$PACKAGE_VERSION")"
PACKAGE_PATH="$PACKAGE_DIR/$ARTIFACT_NAME"
TAR_PATH="$PACKAGE_DIR/${ARTIFACT_NAME:r}"

echo "SwiftRip-Tools package"
echo "Root:     $ROOT_DIR"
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

echo ""
echo "Package contents:"
/usr/bin/tar -tvzf "$PACKAGE_PATH"

echo ""
echo "Package SHA-256:"
echo "$(sha256_file "$PACKAGE_PATH")  $PACKAGE_PATH"
