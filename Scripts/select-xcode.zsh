#!/bin/zsh
# Selects the one reviewed Xcode for every workflow: the newest release, never a
# beta or release candidate. Moving to a newer Xcode means editing this file.
# It is zsh, not Swift, because it chooses the toolchain before Swift can run.
#
# Usage: Scripts/select-xcode.zsh [applications folder]
set -euo pipefail

XCODE_VERSION="27.3"
XCODE_BUILD="27C47"
developer_dir="${1:-/Applications}/Xcode_${XCODE_VERSION}.app/Contents/Developer"

if [[ ! -x "$developer_dir/usr/bin/xcodebuild" ]]; then
    echo "ERROR: Xcode $XCODE_VERSION was not found: $developer_dir" >&2
    exit 1
fi

found="$(DEVELOPER_DIR="$developer_dir" "$developer_dir/usr/bin/xcodebuild" -version)"
expected="Xcode $XCODE_VERSION"$'\n'"Build version $XCODE_BUILD"
if [[ "$found" != "$expected" ]]; then
    echo "ERROR: Expected Xcode $XCODE_VERSION ($XCODE_BUILD) at $developer_dir, found:" >&2
    echo "$found" >&2
    exit 1
fi

echo "Selected Xcode $XCODE_VERSION ($XCODE_BUILD): $developer_dir"
if [[ -n "${GITHUB_ENV:-}" ]]; then
    print -r -- "DEVELOPER_DIR=$developer_dir" >> "$GITHUB_ENV"
fi
