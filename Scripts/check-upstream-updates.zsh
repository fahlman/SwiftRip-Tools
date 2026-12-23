#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMMON_SCRIPT="$SCRIPT_DIR/lib/common.zsh"

# shellcheck source=/dev/null
source "$COMMON_SCRIPT"

# Prints the newest of these versions. Anything else, such as a release candidate,
# is ignored, and having no version at all is an error.
version_latest() {
    local candidate
    local versions=()

    for candidate in "$@"; do
        if is_version "${candidate#v}"; then
            versions+=("${candidate#v}")
        fi
    done
    if (( ${#versions} == 0 )); then
        echo "ERROR: No version was found." >&2
        return 1
    fi

    /usr/bin/python3 -c 'import sys; print(max(sys.argv[1:], key=lambda version: tuple(map(int, version.split(".")))))' "${versions[@]}"
}

version_greater_than() {
    /usr/bin/python3 - "$1" "$2" <<'PY'
import sys

left = tuple(int(part) for part in sys.argv[1].split("."))
right = tuple(int(part) for part in sys.argv[2].split("."))
width = max(len(left), len(right))
left = left + (0,) * (width - len(left))
right = right + (0,) * (width - len(right))
raise SystemExit(0 if left > right else 1)
PY
}

github_api_curl_args=(
    -fsSL
    -H "Accept: application/vnd.github+json"
    -H "X-GitHub-Api-Version: 2022-11-28"
)
if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    github_api_curl_args+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
fi

echo "Checking pinned upstream tool versions..."

read_sources "$SOURCES_FILE"

handbrake_json="$(curl "${github_api_curl_args[@]}" "https://api.github.com/repos/HandBrake/HandBrake/releases/latest")"
handbrake_tag="$(/usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])' <<< "$handbrake_json")"
latest_handbrake_version="$(version_latest "$handbrake_tag")"

libdvdcss_tags="$(
    source_git_retry ls-remote --tags --refs "$LIBDVDCSS_UPSTREAM_URL" \
        | /usr/bin/awk 'sub("^refs/tags/", "", $2) { print $2 }'
)"
latest_libdvdcss_version="$(version_latest ${(f)libdvdcss_tags})"

# An update rebuilds both tools, so one must not go back while the other goes
# forward, as when upstream withdraws a release.
latest_handbrake_version="$(version_latest "$HANDBRAKE_VERSION" "$latest_handbrake_version")"
latest_libdvdcss_version="$(version_latest "$LIBDVDCSS_VERSION" "$latest_libdvdcss_version")"

update_available="false"
if version_greater_than "$latest_handbrake_version" "$HANDBRAKE_VERSION" ||
    version_greater_than "$latest_libdvdcss_version" "$LIBDVDCSS_VERSION"; then
    update_available="true"
fi

echo ""
echo "HandBrake: current $HANDBRAKE_VERSION, latest $latest_handbrake_version"
echo "libdvdcss: current $LIBDVDCSS_VERSION, latest $latest_libdvdcss_version"

if [[ "$update_available" == "true" ]]; then
    echo "Upstream updates are available."
else
    echo "Pinned upstream tools are up to date."
fi

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    {
        print -r -- "update_available=$update_available"
        print -r -- "current_handbrake_version=$HANDBRAKE_VERSION"
        print -r -- "latest_handbrake_version=$latest_handbrake_version"
        print -r -- "latest_libdvdcss_version=$latest_libdvdcss_version"
    } >> "$GITHUB_OUTPUT"
fi
