#!/bin/zsh
# For comparison only, and never merged. It runs the publisher's tests for #49 on that
# branch's own scripts, then with its script from before the last fix, where each new case
# must fail. It is zsh because it only starts Git and those tests.
set -eu; cd ${0:A:h}; new=4ea8375b3e41abfab4de0e41950ce499947accc5 old=0e07e6b54af998b9012c2608a0d1ff7d40d68a68
git fetch -q --depth 1 origin $new; git fetch -q --depth 1 origin $old
folder="$(mktemp -d)/new"; git worktree add -q --detach $folder $new; cd $folder
typeset -i bad=0; tests=Scripts/test-automatic-update.swift
if swift -swift-version 6 $tests > out.log 2>&1; then echo "ok: every case passes with the fix ($(grep -c '^Test:' out.log) cases)"; else tail -40 out.log; exit 1; fi
fails_at() { # what, the case that must fail
    if swift -swift-version 6 $tests > out.log 2>&1; then echo "STILL PASSES: $1"; bad+=1; return; fi
    if [[ "$(grep '^Test:' out.log | tail -1)" == "Test: $2" ]] && grep -q '^FAIL:' out.log; then echo "ok, fails without it: $1"; grep '^FAIL:' out.log; else echo "FAILED ELSEWHERE: $1"; grep '^Test:\|^FAIL:' out.log | tail -2; bad+=1; fi
}
git checkout -q $old -- Scripts/automatic-upstream-update.zsh
fails_at 'an edited file that Git was told to overlook' "only the branch's latest commit is ever published"
sed -i '' "/Git's own status leaves these out/,/^    }\$/d" $tests; git diff --quiet && { echo "NOT CHANGED"; exit 1 }
fails_at 'the same edit made during the build' 'a change to the checkout stops publishing: hide-during-build'
sed -i '' 's/"hide-during-build", //' $tests
fails_at "someone else's commit that takes the pins" 'a change to the checkout stops publishing: commit-during-checks'
echo "problems: $bad"; exit $(( bad > 0 ))
