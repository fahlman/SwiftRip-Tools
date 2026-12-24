#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TOOLS_DIR="$ROOT_DIR"
SCRIPTS_DIR="$SCRIPT_DIR"
COMMON_SCRIPT="$SCRIPTS_DIR/lib/common.zsh"

# shellcheck source=/dev/null
source "$COMMON_SCRIPT"

ARTIFACTS_DIR="$TOOLS_DIR/Artifacts/macos-$TOOLS_ARCH"

echo "SwiftRip-Tools build"
echo "Root:      $ROOT_DIR"
echo "Tools:     $TOOLS_DIR"
echo "Scripts:   $SCRIPTS_DIR"
echo "Artifacts: $ARTIFACTS_DIR"

mkdir -p "$ARTIFACTS_DIR"

echo ""
echo "Checking required build tools..."
require_command curl
require_command file
require_command otool
require_command tar
require_command xcrun
echo "Required build tools found."

echo ""
echo "Building libdvdcss..."
"$SCRIPTS_DIR/build-libdvdcss.zsh"

echo ""
echo "Building HandBrakeCLI..."
"$SCRIPTS_DIR/build-handbrakecli.zsh"

echo ""
echo "Final artifact check:"
ls -lh "$ARTIFACTS_DIR"
"$SCRIPTS_DIR/verify-swiftrip-tools.zsh"

echo ""
echo "SwiftRip-Tools build complete."

echo ""
echo "To create the distributable CI/local bootstrap package, run:"
echo "$SCRIPTS_DIR/package-swiftrip-tools.zsh"
