#!/bin/zsh
# For comparison only, and never merged. It merges the approved pull requests into today's
# main one after another, and runs CI's checks on the result of each. It is zsh because it
# only starts Git and those checks. Nothing is pushed.
set -eu; cd ${0:A:h}
heads=(62:fcf1edf5f81184ad8d053c8a69aace89a082e41f 66:b3e0d53c26e230a3c791c40d742bbbdd13a07a19 68:47291c2004390bcd4c63c5366525487f72f476bf)
git fetch -q --unshallow origin || true; git fetch -q origin main; main=$(git rev-parse FETCH_HEAD); git fetch -q origin ${heads#*:}
echo "main is $main"; git merge-base --is-ancestor 9c949228a38cc08758b62d783e1712b56d14b615 $main && echo 'it has #71'
export GIT_AUTHOR_NAME=Check GIT_AUTHOR_EMAIL=check@example.invalid GIT_COMMITTER_NAME=Check GIT_COMMITTER_EMAIL=check@example.invalid
folder="$(mktemp -d)/combined"; git worktree add -q --detach $folder $main; cd $folder
for x in $heads; do
    git merge -q --no-edit ${x#*:}; echo "== main with #${x%%:*} added: tree $(git rev-parse 'HEAD^{tree}')"
    for step in 'swift -swift-version 6 Scripts/test-select-xcode.swift' 'Scripts/validate-repo.zsh' 'swift -swift-version 6 Scripts/test-verify-artifacts.swift' \
                'swift -swift-version 6 Scripts/test-package.swift' 'Scripts/fetch-swiftrip-tools.zsh --arch arm64' 'swift -swift-version 6 Scripts/test-automatic-update.swift'; do
        if ${=step} > ../out.log 2>&1; then echo "ok: $step"; else echo "FAILED: $step"; tail -40 ../out.log; exit 1; fi
    done
done
