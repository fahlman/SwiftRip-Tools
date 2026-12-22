# Every SwiftRip tool artifact targets the newest macOS, which runs only on
# Apple silicon, so arm64 is the only architecture (see the shared rules).
SWIFTRIP_TOOLS_MIN_MACOS="27.0"

# A package's name includes its minimum macOS, so rebuilding the same HandBrake
# and libdvdcss for a newer macOS publishes a new release instead of replacing
# a package that SwiftRip pins by checksum.
swiftrip_tools_package_version() {
    local handbrake_version="$1"
    local libdvdcss_version="$2"

    print -r -- "handbrake-${handbrake_version}-libdvdcss-${libdvdcss_version}-macos-${SWIFTRIP_TOOLS_MIN_MACOS}"
}

# The file name of a package, given its version from the function above.
swiftrip_tools_artifact_name() {
    print -r -- "swiftrip-tools-macos-arm64-$1.tar.gz"
}

TOOLS_REPOSITORY="fahlman/SwiftRip-Tools"

# Where each tool's source comes from: the upstream project, and the SwiftRip
# repository whose tags we build. Every script takes the addresses from here, so the
# settings the tests use apply to every step.
HANDBRAKE_UPSTREAM_URL="${SWIFTRIP_HANDBRAKE_UPSTREAM_REPOSITORY_URL:-https://github.com/HandBrake/HandBrake.git}"
HANDBRAKE_SOURCE_URL="${SWIFTRIP_HANDBRAKE_REPOSITORY_URL:-https://github.com/fahlman/SwiftRip-HandBrake.git}"
LIBDVDCSS_UPSTREAM_URL="https://code.videolan.org/videolan/libdvdcss.git"
LIBDVDCSS_SOURCE_URL="${SWIFTRIP_LIBDVDCSS_REPOSITORY_URL:-https://github.com/fahlman/SwiftRip-libdvdcss.git}"

# The source pins: each tool's version, and the commit its SwiftRip tag must name. A
# candidate is built and packaged from its own file, in the same form.
PINNED_SOURCES_FILE="${${(%):-%x}:A:h:h:h}/Manifest/sources.json"
SOURCES_FILE="${SWIFTRIP_TOOLS_SOURCES:-$PINNED_SOURCES_FILE}"

# Both tools' releases have two to four numbers, such as 1.11.2.
is_version() {
    [[ "$1" =~ '^[0-9]+(\.[0-9]+){1,3}$' ]]
}

require_version() {
    local label="$1"
    local version="$2"

    if ! is_version "$version"; then
        echo "ERROR: Invalid $label version: \"$version\"" >&2
        exit 64
    fi
}

# Sets both tools' source tags from their versions.
set_source_tags() {
    HANDBRAKE_TAG="swiftrip-handbrake-$HANDBRAKE_VERSION"
    LIBDVDCSS_TAG="swiftrip-libdvdcss-$LIBDVDCSS_VERSION"
}

# Sets HANDBRAKE_ and LIBDVDCSS_ VERSION, COMMIT and TAG from a sources file.
read_sources() {
    local sources_file="$1"
    local commit

    require_file "$sources_file" "source pins"
    HANDBRAKE_VERSION="$(json_value "$sources_file" handbrake.version)"
    HANDBRAKE_COMMIT="$(json_value "$sources_file" handbrake.commit)"
    LIBDVDCSS_VERSION="$(json_value "$sources_file" libdvdcss.version)"
    LIBDVDCSS_COMMIT="$(json_value "$sources_file" libdvdcss.commit)"
    require_version HandBrake "$HANDBRAKE_VERSION"
    require_version libdvdcss "$LIBDVDCSS_VERSION"
    for commit in "$HANDBRAKE_COMMIT" "$LIBDVDCSS_COMMIT"; do
        if [[ ! "$commit" =~ '^[0-9a-f]{40}$' ]]; then
            echo "ERROR: Not a full commit in $sources_file: \"$commit\"" >&2
            exit 1
        fi
    done
    set_source_tags
}

# Writes the current versions and commits as a sources file.
write_sources() {
    cat > "$1" <<EOF
{
  "handbrake": {
    "version": "$HANDBRAKE_VERSION",
    "commit": "$HANDBRAKE_COMMIT"
  },
  "libdvdcss": {
    "version": "$LIBDVDCSS_VERSION",
    "commit": "$LIBDVDCSS_COMMIT"
  }
}
EOF
}

# How fetch-swiftrip-tools.zsh exits when the pinned package could not be downloaded.
# Any other failure means that a package is there but cannot be trusted or used.
PACKAGE_UNAVAILABLE_STATUS=69

require_command() {
    local command_name="$1"

    if [[ "$command_name" == /* ]]; then
        if [[ -x "$command_name" ]]; then
            return 0
        fi

        echo "ERROR: Required command not found: $command_name" >&2
        exit 1
    fi

    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "ERROR: Required command not found: $command_name" >&2
        exit 1
    fi
}

# Git for a source repository. It never waits for a password, or for a stalled server.
source_git() {
    GIT_TERMINAL_PROMPT=0 git \
        -c http.connectTimeout=20 \
        -c http.lowSpeedLimit=1 \
        -c http.lowSpeedTime=20 \
        "$@"
}

source_git_retry() {
    local attempt
    local delay
    local output

    for attempt in 1 2 3; do
        if output="$(source_git "$@")"; then
            print -r -- "$output"
            return 0
        fi

        if (( attempt < 3 )); then
            delay=$((attempt * 5))
            echo "The Git request failed; retrying in ${delay}s (attempt $((attempt + 1))/3)." >&2
            sleep "$delay"
        fi
    done

    echo "ERROR: The Git request failed after 3 attempts." >&2
    return 1
}

# Prints the commit that a repository's tag names, or nothing if it has no such tag.
# Fails if the repository could not be asked, which says nothing about the tag.
source_tag_commit() {
    local repository_url="$1"
    local tag_name="$2"
    local listing

    listing="$(source_git_retry ls-remote --tags "$repository_url" "refs/tags/$tag_name" "refs/tags/$tag_name^{}")" || return 1
    # Git lists an annotated tag first and then, as ^{}, the commit it names.
    listing="${listing##*$'\n'}"
    print -r -- "${listing%%[[:space:]]*}"
}

# Puts exactly the pinned commit in source_dir. A copy that is already there is used
# again, unless files in it were changed or added: the build would not match its
# recorded source. A build itself changes and adds none. Finder's files are harmless.
prepare_pinned_source() {
    local label="$1"
    local source_dir="$2"
    local repository_url="$3"
    local tag="$4"
    local commit="$5"
    local actual_commit
    local changes

    if [[ -d "$source_dir/.git" ]]; then
        echo "Using existing source: $source_dir"
        changes="$(git -C "$source_dir" status --porcelain --untracked-files=all -- . ':(exclude,glob)**/.DS_Store')"
        if [[ -n "$changes" ]]; then
            echo "ERROR: These $label source files were changed or added. Move the folder away to build the pinned source:" >&2
            echo "$source_dir" >&2
            echo "$changes" >&2
            exit 1
        fi
        actual_commit="$(git -C "$source_dir" rev-parse HEAD)"
        if [[ "$actual_commit" != "$commit" ]]; then
            echo "Existing $label source is not the pinned SwiftRip revision; refreshing..."
            rm -rf "$source_dir"
        fi
    elif [[ -e "$source_dir" ]]; then
        echo "Removing non-Git $label source directory: $source_dir"
        rm -rf "$source_dir"
    fi

    if [[ ! -d "$source_dir/.git" ]]; then
        echo "Cloning SwiftRip $label source..."
        git clone --depth 1 --branch "$tag" "$repository_url" "$source_dir"
    fi

    actual_commit="$(git -C "$source_dir" rev-parse HEAD)"
    if [[ "$actual_commit" != "$commit" ]]; then
        echo "ERROR: SwiftRip $label source revision mismatch." >&2
        echo "Expected: $commit" >&2
        echo "Actual:   $actual_commit" >&2
        exit 1
    fi
}

require_file() {
    local file_path="$1"
    local label="${2:-file}"

    if [[ ! -f "$file_path" ]]; then
        echo "ERROR: Missing $label:" >&2
        echo "$file_path" >&2
        exit 1
    fi
}

require_executable() {
    local executable_path="$1"

    if [[ ! -x "$executable_path" ]]; then
        echo "ERROR: Missing executable:" >&2
        echo "$executable_path" >&2
        exit 1
    fi
}

require_value() {
    local name="$1"
    local value="$2"

    if [[ -z "$value" ]]; then
        echo "ERROR: Missing required value: $name" >&2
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

assert_supported_tools_arch() {
    local arch="$1"
    local label="${2:-SwiftRip-Tools}"

    case "$arch" in
        arm64)
            ;;
        *)
            echo "ERROR: Unsupported $label architecture: $arch" >&2
            echo "Supported architecture: arm64. Intel builds were retired: macOS $SWIFTRIP_TOOLS_MIN_MACOS runs only on Apple silicon." >&2
            exit 64
            ;;
    esac
}

manifest_file_for_arch() {
    local tools_dir="$1"
    local arch="$2"

    assert_supported_tools_arch "$arch"

    case "$arch" in
        arm64)
            echo "$tools_dir/Manifest/swiftrip-tools.json"
            ;;
    esac
}

json_value() {
    local plist_path="$1"
    local key="$2"

    /usr/bin/plutil -extract "$key" raw -o - "$plist_path"
}

sha256_file() {
    local file_path="$1"

    /usr/bin/shasum -a 256 "$file_path" | /usr/bin/awk '{print $1}'
}
