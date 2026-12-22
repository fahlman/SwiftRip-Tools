#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TOOLS_DIR="$ROOT_DIR"
COMMON_SCRIPT="$SCRIPT_DIR/lib/common.zsh"
SOURCE_DIR="$TOOLS_DIR/Source"
BUILD_DIR="$TOOLS_DIR/Build/libdvdcss"

# shellcheck source=/dev/null
source "$COMMON_SCRIPT"
read_sources "$SOURCES_FILE"

ARTIFACTS_DIR="$TOOLS_DIR/Artifacts/macos-$TOOLS_ARCH"
LIBDVDCSS_SOURCE_DIR="$SOURCE_DIR/libdvdcss-${LIBDVDCSS_VERSION}-swiftrip"

ARCH_BUILD_DIR="$BUILD_DIR/$TOOLS_ARCH"
ARCH_PREFIX_DIR="$BUILD_DIR/$TOOLS_ARCH-prefix"
MACHINE_FILE="$BUILD_DIR/$TOOLS_ARCH-meson.ini"

MESON_CMD="${MESON_CMD:-}"
NINJA_CMD="${NINJA_CMD:-}"

echo "SwiftRip-Tools: build libdvdcss"
echo "Root:      $ROOT_DIR"
echo "Source:    $SOURCE_DIR"
echo "Build:     $BUILD_DIR"
echo "Artifacts: $ARTIFACTS_DIR"
echo "Version:   $LIBDVDCSS_VERSION"
echo "Source tag: $LIBDVDCSS_TAG"

require_command git

mkdir -p "$SOURCE_DIR"
mkdir -p "$BUILD_DIR"
mkdir -p "$ARTIFACTS_DIR"

cd "$SOURCE_DIR"

prepare_pinned_source libdvdcss "$LIBDVDCSS_SOURCE_DIR" "$LIBDVDCSS_SOURCE_URL" \
    "$LIBDVDCSS_TAG" "$LIBDVDCSS_COMMIT"

if [[ -z "$MESON_CMD" ]]; then
    if command -v meson >/dev/null 2>&1; then
        MESON_CMD="meson"
    else
        echo "Meson was not found. Install it first, for example: python3 -m pip install --user meson" >&2
        exit 1
    fi
fi

if [[ -z "$NINJA_CMD" ]]; then
    if command -v ninja >/dev/null 2>&1; then
        NINJA_CMD="ninja"
    else
        echo "Ninja was not found. Install it first, for example: brew install ninja or python3 -m pip install --user ninja" >&2
        exit 1
    fi
fi

if [[ ! -f "$LIBDVDCSS_SOURCE_DIR/meson.build" ]]; then
    echo "Expected SwiftRip libdvdcss source to contain meson.build, but it was not found." >&2
    echo "Source directory: $LIBDVDCSS_SOURCE_DIR" >&2
    exit 1
fi

echo ""
echo "Building libdvdcss..."

rm -rf "$ARCH_BUILD_DIR" "$ARCH_PREFIX_DIR" "$MACHINE_FILE"
mkdir -p "$ARCH_BUILD_DIR" "$ARCH_PREFIX_DIR"

cat > "$MACHINE_FILE" <<EOF
[binaries]
c = 'clang'

[built-in options]
c_args = ['-arch', '$TOOLS_ARCH', '-mmacosx-version-min=$SWIFTRIP_TOOLS_MIN_MACOS']
c_link_args = ['-arch', '$TOOLS_ARCH', '-mmacosx-version-min=$SWIFTRIP_TOOLS_MIN_MACOS']
default_library = 'shared'

[project options]

[host_machine]
system = 'darwin'
cpu_family = '$TOOLS_ARCH'
cpu = '$TOOLS_ARCH'
endian = 'little'
EOF

"$MESON_CMD" setup "$ARCH_BUILD_DIR" "$LIBDVDCSS_SOURCE_DIR" \
    --prefix "$ARCH_PREFIX_DIR" \
    --libdir lib \
    --buildtype release \
    --default-library shared \
    --native-file "$MACHINE_FILE"

"$NINJA_CMD" -C "$ARCH_BUILD_DIR"
"$NINJA_CMD" -C "$ARCH_BUILD_DIR" install

BUILT_DYLIB="$ARCH_PREFIX_DIR/lib/libdvdcss.2.dylib"
ARTIFACT_DYLIB="$ARTIFACTS_DIR/libdvdcss.2.dylib"
require_file "$BUILT_DYLIB" "built libdvdcss"

echo ""
echo "Copying libdvdcss artifact..."
cp "$BUILT_DYLIB" "$ARTIFACT_DYLIB"

install_name_tool -id "@rpath/libdvdcss.2.dylib" "$ARTIFACT_DYLIB"

echo ""
echo "Built artifact: $ARTIFACT_DYLIB"
echo "libdvdcss build complete."
