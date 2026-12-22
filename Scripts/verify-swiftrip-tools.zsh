#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMMON_SCRIPT="$SCRIPT_DIR/lib/common.zsh"
TOOLS_ARCH="${SWIFTRIP_TOOLS_ARCH:-arm64}"
# A fetched package is checked in another folder before it replaces this one.
ARTIFACTS_DIR="${1:-$ROOT_DIR/Artifacts/macos-$TOOLS_ARCH}"
HANDBRAKE_ARTIFACT="$ARTIFACTS_DIR/HandBrakeCLI"
LIBDVDCSS_ARTIFACT="$ARTIFACTS_DIR/libdvdcss.2.dylib"
LIBDVDCSS_FRAMEWORKS_PATH="@executable_path/../Frameworks/libdvdcss.2.dylib"
LEGACY_LIBDVDCSS_PATH="/usr/local/lib/libdvdcss.2.dylib"

# shellcheck source=/dev/null
source "$COMMON_SCRIPT"

assert_supported_tools_arch "$TOOLS_ARCH"

# Compares the binary's own slices. `file` also prints the path, and the folder is
# named for the architecture.
require_only_arch() {
    local binary_path="$1"
    local slices

    slices="$(/usr/bin/lipo -archs "$binary_path")"
    if [[ "$slices" != "$TOOLS_ARCH" ]]; then
        echo "ERROR: ${binary_path:t} must be $TOOLS_ARCH only, but contains: $slices"
        exit 1
    fi
}

echo "SwiftRip-Tools: verify artifacts"
echo "Artifacts: $ARTIFACTS_DIR"
echo "Arch:      $TOOLS_ARCH"

require_executable "$HANDBRAKE_ARTIFACT"
require_file "$LIBDVDCSS_ARTIFACT" "libdvdcss.2.dylib artifact"

UNEXPECTED_ARTIFACTS="$(
    find "$ARTIFACTS_DIR" \
        -mindepth 1 \
        -maxdepth 1 \
        ! -name HandBrakeCLI \
        ! -name libdvdcss.2.dylib
)"
if [[ -n "$UNEXPECTED_ARTIFACTS" ]]; then
    echo "ERROR: Unexpected SwiftRip-Tools artifact files:"
    echo "$UNEXPECTED_ARTIFACTS"
    exit 1
fi

echo ""
echo "HandBrakeCLI:"
file "$HANDBRAKE_ARTIFACT"
# Record the minimum macOS and SDK the binary was built for.
/usr/bin/vtool -show-build "$HANDBRAKE_ARTIFACT"
require_only_arch "$HANDBRAKE_ARTIFACT"

if otool -L "$HANDBRAKE_ARTIFACT" | grep -Eq "(/opt/local|/opt/homebrew|/usr/local)"; then
    echo "ERROR: HandBrakeCLI links against package-manager libraries."
    exit 1
fi

if ! grep -aFq "$LIBDVDCSS_FRAMEWORKS_PATH" "$HANDBRAKE_ARTIFACT"; then
    echo "ERROR: HandBrakeCLI does not contain the app Frameworks libdvdcss loader path:"
    echo "$LIBDVDCSS_FRAMEWORKS_PATH"
    exit 1
fi

if grep -aFq "$LEGACY_LIBDVDCSS_PATH" "$HANDBRAKE_ARTIFACT"; then
    echo "ERROR: HandBrakeCLI still contains the legacy libdvdcss loader path:"
    echo "$LEGACY_LIBDVDCSS_PATH"
    exit 1
fi

echo ""
echo "libdvdcss.2.dylib:"
file "$LIBDVDCSS_ARTIFACT"
# Record the minimum macOS and SDK the binary was built for.
/usr/bin/vtool -show-build "$LIBDVDCSS_ARTIFACT"
require_only_arch "$LIBDVDCSS_ARTIFACT"

if otool -L "$LIBDVDCSS_ARTIFACT" | grep -Eq "(/opt/local|/opt/homebrew|/usr/local)"; then
    echo "ERROR: libdvdcss.2.dylib links against package-manager libraries."
    exit 1
fi

otool -D "$LIBDVDCSS_ARTIFACT"

echo ""
echo "SwiftRip-Tools artifacts verified."
