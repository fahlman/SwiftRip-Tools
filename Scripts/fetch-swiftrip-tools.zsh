#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TOOLS_DIR="$ROOT_DIR"
DOWNLOAD_DIR="$TOOLS_DIR/Packages"
ARTIFACTS_ROOT="$TOOLS_DIR/Artifacts"
VERIFY_SCRIPT="$SCRIPT_DIR/verify-swiftrip-tools.zsh"
COMMON_SCRIPT="$SCRIPT_DIR/lib/common.zsh"

# shellcheck source=/dev/null
source "$COMMON_SCRIPT"

if (( $# )); then
    echo "Usage: $0" >&2
    exit 64
fi

MANIFEST_FILE="$TOOLS_DIR/Manifest/swiftrip-tools.json"
require_file "$MANIFEST_FILE" "package manifest"

VERSION="$(json_value "$MANIFEST_FILE" version)"
ARTIFACT_NAME="$(json_value "$MANIFEST_FILE" artifactName)"
ARTIFACT_URL="$(json_value "$MANIFEST_FILE" url)"
EXPECTED_SHA256="$(json_value "$MANIFEST_FILE" sha256)"
PACKAGE_PATH="$DOWNLOAD_DIR/$ARTIFACT_NAME"

echo "SwiftRip-Tools fetch"
echo "Root:     $ROOT_DIR"
echo "Manifest: $MANIFEST_FILE"
echo "Version:  $VERSION"
echo "Package:  $PACKAGE_PATH"

require_pinned_package() {
    local package_path="$1"
    local actual_sha256

    echo ""
    echo "Verifying package checksum..."
    actual_sha256="$(sha256_file "$package_path")"
    if [[ "$actual_sha256" != "$EXPECTED_SHA256" ]]; then
        echo "ERROR: SwiftRip-Tools package checksum mismatch: $package_path"
        echo "Expected: $EXPECTED_SHA256"
        echo "Actual:   $actual_sha256"
        return 1
    fi
}

# Everything is prepared here, and takes its final place only once it is checked.
mkdir -p "$DOWNLOAD_DIR" "$ARTIFACTS_ROOT"
INSTALLED_DIR="$ARTIFACTS_ROOT/macos-$TOOLS_ARCH"
STAGING_DIR="$(mktemp -d "$ARTIFACTS_ROOT/fetch.XXXXXX")"
clean_up() {
    # Puts the earlier artifacts back if the new ones did not take their place.
    if [[ -d "$STAGING_DIR/previous" && ! -e "$INSTALLED_DIR" ]]; then
        mv "$STAGING_DIR/previous" "$INSTALLED_DIR" || return
    fi
    rm -rf "$STAGING_DIR"
}
trap clean_up EXIT

echo ""
if [[ -f "$PACKAGE_PATH" ]]; then
    echo "Using existing package: $PACKAGE_PATH"
    if ! require_pinned_package "$PACKAGE_PATH"; then
        echo "It may be a local rebuild. Move it away to download the pinned package."
        exit 1
    fi
else
    echo "Downloading SwiftRip-Tools package..."
    if ! curl -fL "$ARTIFACT_URL" -o "$STAGING_DIR/download"; then
        echo "ERROR: The package could not be downloaded: $ARTIFACT_URL" >&2
        exit "$PACKAGE_UNAVAILABLE_STATUS"
    fi
    # The exit is needed: zsh skips the clean-up when a failing function ends the script.
    require_pinned_package "$STAGING_DIR/download" || exit 1
    mv "$STAGING_DIR/download" "$PACKAGE_PATH"
fi

echo ""
echo "Extracting SwiftRip-Tools artifacts..."
tar -xzf "$PACKAGE_PATH" -C "$STAGING_DIR"

echo ""
"$VERIFY_SCRIPT" "$STAGING_DIR/macos-$TOOLS_ARCH"

if [[ -e "$INSTALLED_DIR" ]]; then
    mv "$INSTALLED_DIR" "$STAGING_DIR/previous"
fi
mv "$STAGING_DIR/macos-$TOOLS_ARCH" "$INSTALLED_DIR"

echo ""
echo "SwiftRip-Tools fetch complete."
