#!/bin/zsh
# Runs #11's own test alone, with the fix (must pass) and with the script from before it (must fail).
set -u
SRC="${0:A:h}"
E="$SRC/evidence"; mkdir -p "$E"
S="$(mktemp -d "$RUNNER_TEMP/compare.XXXXXX")"
UPDATE=Scripts/test-automatic-update.swift
date; echo "copies in $S"
xcodebuild -version | tee $E/xcode.txt; swift --version 2>/dev/null | tee -a $E/xcode.txt
one() { # name test head old-commit old-scripts...
    local name=$1 test=$2 head=$3 old=$4 d=$S/$1; shift 4
    git clone -q --shared $SRC $d && git -C $d checkout -q $head && git -C $d checkout -q $old -- "$@" || return
    # The old build scripts kept their source copies elsewhere, so look for them there.
    if [[ $name == 43-* ]]; then
        sed -i '' 's#"Build/\\(name.lowercased())/source"#"Source/\\(name)-99.0.0-swiftrip"#' $d/$test
        git -C $d diff --stat -- $test; [[ -n "$(git -C $d diff -- $test)" ]] || { echo "$name: the test was not changed"; return; }
    fi
    # With ONLY set, every other test is skipped, so an earlier failure cannot hide this one.
    if [[ -n ${ONLY:-} ]]; then
        sed -i '' 's#^    print("Test: \\(name)")$#    guard name == ProcessInfo.processInfo.environment["ONLY"] else { return }\n&#' $d/$test
        git -C $d diff -- $test | grep '^[+-] '
    fi
    local r=0; (cd $d && swift -swift-version 6 $test) > $E/$name.log 2>&1 || r=$?
    echo; echo "$name: ${head:0:12} with ${old:0:12}'s $*: exit $r"
    grep '^Test: ' $E/$name.log | tail -1
    grep -m1 '^FAIL' $E/$name.log || { echo "no named failure; the log ends:"; tail -8 $E/$name.log; }
}
export ONLY="publishing by hand never replaces a published file"
H=d71cb52ac7270ec731a8055dd3185979942f4102
one 11-fixed $UPDATE $H $H Scripts/publish-swiftrip-tools.zsh
one 11-old $UPDATE $H 22a7514590a9d34f3e6a3360c7ca81a03a1d4a98 Scripts/publish-swiftrip-tools.zsh
date
