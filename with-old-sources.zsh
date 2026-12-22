#!/bin/zsh
# For comparison only, and never merged. It runs #47's test on that branch's own scripts,
# then with its scripts from before the last fix, where the test must fail. It is zsh
# because it only starts Git and that test.
set -eu; cd ${0:A:h}; new=9eed4206e3eb706bbd0d3ab181b7e0e4ab9c6066 old=54674ee866de8f77db83304b6200feb3261fa091 fix=4561c54e82b20b64bf78d499a8d040bb64f12801
git fetch -q --depth 1 origin $new; git fetch -q --depth 1 origin $old; git fetch -q --depth 1 origin $fix
folder="$(mktemp -d)/new"; git worktree add -q --detach $folder $new; cd $folder
typeset -i bad=0; tests=Scripts/test-automatic-update.swift
if swift -swift-version 6 $tests > out.log 2>&1; then echo "ok: every case passes with the fix ($(grep -c '^Test:' out.log) cases)"; else tail -40 out.log; exit 1; fi
fails_with() { # what, the failure that must be reported
    if swift -swift-version 6 $tests > out.log 2>&1; then echo "STILL PASSES: $1"; bad+=1; return; fi
    if grep -qF "FAIL: $2" out.log; then echo "ok, fails without it: $1 ($2)"; else echo "FAILED ELSEWHERE: $1"; grep '^Test:\|^FAIL:' out.log | tail -2; bad+=1; fi
}
# Only the fix is undone. The rest of these scripts is newer, from main.
git diff $old $fix -- Scripts/lib/common.zsh Scripts/build-handbrakecli.zsh Scripts/build-libdvdcss.zsh | git apply -R
fails_with 'a build that cleans up after itself' 'the first HandBrake build removes its own copy'
# Without that, the old scripts leave a copy where the test puts its own.
sed -i '' '/removes its own copy"/d; s/case "checkout": try git/case "checkout": try? FileManager.default.removeItem(at: source); try git/' $tests; git diff --quiet -- $tests && { echo "NOT CHANGED"; exit 1 }
fails_with 'stopping at a copy that is already there' 'HandBrake is not built over an edited checkout'
sed -i '' 's/("build-handbrakecli.zsh", "HandBrake"), //' $tests
fails_with 'the same for libdvdcss' 'libdvdcss is not built over an edited checkout'
echo "problems: $bad"; exit $(( bad > 0 ))
