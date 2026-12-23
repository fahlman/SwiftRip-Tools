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

# SwiftRip ships only these two binaries, so each may load nothing but what macOS
# provides. HandBrakeCLI loads libdvdcss by path at run time, not by linking to it.
require_system_libraries() {
    local binary_path="$1"
    local entries
    local entry
    local library
    local -a unexpected

    # One line for each library the binary names: the kind of entry, then the path.
    # LC_ID_DYLIB is a dynamic library's own name. Every other kind loads a library.
    entries="$(/usr/bin/otool -l "$binary_path" | /usr/bin/awk '
        $1 == "cmd" { kind = $2 }
        $1 == "name" && kind ~ /_DYLIB$/ {
            sub(/^ *name /, ""); sub(/ \(offset [0-9]+\)$/, ""); print kind, $0
        }')"
    require_value "libraries ${binary_path:t} loads" "$entries"

    for entry in "${(f)entries}"; do
        library="${entry#* }"
        case "$library" in
            */../*|*/..)
                # It could lead out of the folders below.
                ;;
            /usr/lib/*|/System/Library/*)
                continue
                ;;
            @rpath/libdvdcss.2.dylib)
                if [[ "$entry" == "LC_ID_DYLIB "* ]]; then continue; fi
                ;;
        esac
        unexpected+=("$library")
    done
    if (( ${#unexpected} )); then
        echo "ERROR: ${binary_path:t} loads libraries that macOS does not provide:" >&2
        print -rl -- "${unexpected[@]}" >&2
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

require_system_libraries "$HANDBRAKE_ARTIFACT"
require_libdvdcss_app_path "$HANDBRAKE_ARTIFACT"

echo ""
echo "libdvdcss.2.dylib:"
file "$LIBDVDCSS_ARTIFACT"
# Record the minimum macOS and SDK the binary was built for.
/usr/bin/vtool -show-build "$LIBDVDCSS_ARTIFACT"
require_only_arch "$LIBDVDCSS_ARTIFACT"

require_system_libraries "$LIBDVDCSS_ARTIFACT"

otool -D "$LIBDVDCSS_ARTIFACT"

echo ""
echo "SwiftRip-Tools artifacts verified."
