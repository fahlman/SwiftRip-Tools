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

# Prints a value that a build script sets on a line of its own, such as a pin.
read_assignment() {
    local file_path="$1"
    local variable_name="$2"
    local value

    value="$(/usr/bin/awk -F'"' -v name="$variable_name" '$0 ~ "^" name "=" { print $2; exit }' "$file_path")"
    if [[ -z "$value" ]]; then
        echo "ERROR: Could not read $variable_name from $file_path" >&2
        exit 1
    fi

    print -r -- "$value"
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

# Runs a command while Git uses a new index that holds this commit. The checkout's own
# index may hold someone's staged edits, or be told to overlook an edited file.
with_new_index() {
    local checkout="$1"
    local commit="$2"
    local new_index
    local result=0
    shift 2

    new_index="$(mktemp "${TMPDIR:-/tmp}/swiftrip-index.XXXXXX")" || return 1
    GIT_INDEX_FILE="$new_index" git -C "$checkout" read-tree "$commit" \
        && GIT_INDEX_FILE="$new_index" "$@" || result=$?
    rm -f "$new_index"
    return "$result"
}

# Prints whatever makes this checkout differ from its commit, going by the files themselves.
uncommitted_changes() {
    with_new_index "$1" HEAD git -C "$1" status --porcelain --untracked-files=all
}

videolan_git() {
    GIT_TERMINAL_PROMPT=0 git \
        -c http.connectTimeout=20 \
        -c http.lowSpeedLimit=1 \
        -c http.lowSpeedTime=20 \
        "$@"
}

videolan_git_retry() {
    local attempt
    local delay
    local output

    for attempt in 1 2 3; do
        if output="$(videolan_git "$@")"; then
            print -r -- "$output"
            return 0
        fi

        if (( attempt < 3 )); then
            delay=$((attempt * 5))
            echo "VideoLAN Git request failed; retrying in ${delay}s (attempt $((attempt + 1))/3)." >&2
            sleep "$delay"
        fi
    done

    echo "ERROR: VideoLAN Git request failed after 3 attempts." >&2
    return 1
}

# Removes the source copy that this build made, and never one that was there before it.
# Builds run this however they end: zsh skips EXIT's trap when a function's command fails,
# and runs ZERR's.
OWN_SOURCE_DIR=""
remove_own_source() {
    if [[ -n "$OWN_SOURCE_DIR" && "$ZSH_SUBSHELL" == 0 ]]; then
        rm -rf "$OWN_SOURCE_DIR"
        OWN_SOURCE_DIR=""
    fi
}

# Checks out exactly the pinned commit into source_dir, for this build alone. No copy is
# used twice: Git can miss changed files, and HandBrake builds from archives left in its
# copy even when their checksums are wrong. A copy that is already there may hold
# someone's work, so the build stops and leaves it.
prepare_pinned_source() {
    local label="$1"
    local source_dir="$2"
    local repository_url="$3"
    local tag="$4"
    local commit="$5"
    local actual_commit

    if [[ -e "$source_dir" || -L "$source_dir" ]]; then
        echo "ERROR: A copy of the $label source is already there: $source_dir" >&2
        echo "It may hold someone's changes, or an interrupted build left it, so it was left alone." >&2
        echo "Move it, or delete it if nobody needs it, then build again." >&2
        exit 1
    fi

    echo "Checking out SwiftRip $label source..."
    git clone --depth 1 --branch "$tag" "$repository_url" "$source_dir"
    OWN_SOURCE_DIR="$source_dir"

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
