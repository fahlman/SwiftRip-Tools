#!/bin/zsh
# Runs everything combined (must pass) with inherited settings that name decoy repositories
# (must stay untouched), then each new test against the old scripts (must fail).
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
    local r=0; (cd $d && swift -swift-version 6 $test) > $E/$name.log 2>&1 || r=$?
    echo; echo "$name: ${head:0:12} with ${old:0:12}'s $*: exit $r"
    grep '^Test: ' $E/$name.log | tail -1
    grep -m1 '^FAIL' $E/$name.log || { echo "no named failure; the log ends:"; tail -8 $E/$name.log; }
}
d=$S/combined; git clone -q --shared $SRC $d; git -C $d checkout -q --detach $(git -C $SRC rev-parse origin/main)
for h in 949f79d02f3fe3117bbdc05b858e3e00289bcafa \
    07dc4b2e3122fa43fd77b70226a9e55629ee47e6 \
    aff7ee3b23f492ddb7303baf73dfc44b3bf2e506 \
    9585fb6904d5aa383bee9a22d32cba3497a7ca41 \
    57c3bb28867636efe6b762eff12d85db134d1e13 \
    bd5772e930d264ec858a447627ee69d06e3a8ff8 \
    ef55c9a3896cac4dbee9b674e38abe290d86dfa9 \
    efd723f902b51be2fdee7b9ccca0d0924756309c \
    54674ee866de8f77db83304b6200feb3261fa091 \
    02573f6eb0d27b272aa215910b3ff24260025b91 \
    0e07e6b54af998b9012c2608a0d1ff7d40d68a68 \
    4fb6e0efe9d970c30adee65fcc66575ddb2577e0; do
    echo "with $h"; git -C $d -c user.name=t -c user.email=t@example.invalid merge -q --no-edit $h || exit 1
done
echo "combined tree $(git -C $d rev-parse 'HEAD^{tree}')"
for name in HandBrake-upstream HandBrake libdvdcss; do git init -q --bare $S/decoy-$name; done
(cd $d && Scripts/validate-repo.zsh && swift -swift-version 6 Scripts/test-verify-artifacts.swift && swift -swift-version 6 Scripts/test-package.swift &&
    SWIFTRIP_HANDBRAKE_UPSTREAM_REPOSITORY_URL=$S/decoy-HandBrake-upstream SWIFTRIP_HANDBRAKE_REPOSITORY_URL=$S/decoy-HandBrake \
    SWIFTRIP_LIBDVDCSS_REPOSITORY_URL=$S/decoy-libdvdcss swift -swift-version 6 $UPDATE) > $E/combined.log 2>&1
echo "combined: exit $?"; grep -E 'passed' $E/combined.log; grep -A8 '^FAIL' $E/combined.log
for name in HandBrake-upstream HandBrake libdvdcss; do echo "decoy $name refs: $(git -C $S/decoy-$name for-each-ref | wc -l | tr -d ' ')"; done
date

M=22a7514590a9d34f3e6a3360c7ca81a03a1d4a98
one 19-old $UPDATE 0866f10731950963355126e8572c125d4b412da8 5fc0f3c00d595a721eead5afe6947b83ce370cc3 Scripts/automatic-upstream-update.zsh
one 11-old $UPDATE d71cb52ac7270ec731a8055dd3185979942f4102 $M Scripts/publish-swiftrip-tools.zsh
one 28-main $UPDATE 949f79d02f3fe3117bbdc05b858e3e00289bcafa $M Scripts/sync-upstream-sources.zsh
one 28-first-head $UPDATE 949f79d02f3fe3117bbdc05b858e3e00289bcafa c87fa1991480fc80491081bba99bc0ae6e5325f0 Scripts/sync-upstream-sources.zsh
one 30-main $UPDATE 07dc4b2e3122fa43fd77b70226a9e55629ee47e6 $M Scripts/check-upstream-updates.zsh
one 30-first-head $UPDATE 07dc4b2e3122fa43fd77b70226a9e55629ee47e6 c72941d18e5bbbae732972156a61c04c426fd2ba Scripts/check-upstream-updates.zsh
one 32-main $UPDATE aff7ee3b23f492ddb7303baf73dfc44b3bf2e506 $M Scripts/fetch-swiftrip-tools.zsh Scripts/bootstrap-tools.zsh
one 32-first-head $UPDATE aff7ee3b23f492ddb7303baf73dfc44b3bf2e506 358e2baec23d5200a1c480d6183fa1ace29f1058 Scripts/fetch-swiftrip-tools.zsh Scripts/bootstrap-tools.zsh
one 36-main $UPDATE 57c3bb28867636efe6b762eff12d85db134d1e13 $M Scripts/prepare-tool-update.zsh
one 36-first-head $UPDATE 57c3bb28867636efe6b762eff12d85db134d1e13 0f152b64a94bfe7ca7141933ae7cd598b70af145 Scripts/prepare-tool-update.zsh
one 38-main Scripts/test-verify-artifacts.swift bd5772e930d264ec858a447627ee69d06e3a8ff8 $M Scripts/verify-swiftrip-tools.zsh
one 38-first-head Scripts/test-verify-artifacts.swift bd5772e930d264ec858a447627ee69d06e3a8ff8 d6885d49e9cc0cee5dd4ab0c456484c6a9c93698 Scripts/lib/common.zsh Scripts/verify-swiftrip-tools.zsh
one 40-main $UPDATE ef55c9a3896cac4dbee9b674e38abe290d86dfa9 $M Scripts/validate-repo.zsh
one 43-main $UPDATE 54674ee866de8f77db83304b6200feb3261fa091 $M Scripts/build-handbrakecli.zsh Scripts/build-libdvdcss.zsh
one 43-first-head $UPDATE 54674ee866de8f77db83304b6200feb3261fa091 d5958cbcc78ca4879fa031ebdfb4fc5146c201bd Scripts/build-handbrakecli.zsh Scripts/build-libdvdcss.zsh Scripts/lib/common.zsh
one 49-main $UPDATE 0e07e6b54af998b9012c2608a0d1ff7d40d68a68 $M Scripts/automatic-upstream-update.zsh
one 49-first-head $UPDATE 0e07e6b54af998b9012c2608a0d1ff7d40d68a68 5f26b81c49952a9ef24126a437c6b040fd661acd Scripts/automatic-upstream-update.zsh
one 42-main Scripts/test-package.swift 22b908d585056b3bfd6f3a745a0f2e117a43477f $M Scripts/package-swiftrip-tools.zsh

# The Swift version must make the very same package as the zsh version from the same tools.
P=$S/same-package; mkdir -p $P/tools
print 'static const char l[] __attribute__((used)) = "@executable_path/../Frameworks/libdvdcss.2.dylib"; int main(void) { return 0; }' > $P/h.c
print 'int dvdcss(void) { return 0; }' > $P/d.c
xcrun clang -arch arm64 -mmacosx-version-min=27.0 $P/h.c -o $P/tools/HandBrakeCLI
xcrun clang -arch arm64 -mmacosx-version-min=27.0 -dynamiclib -install_name @rpath/libdvdcss.2.dylib $P/d.c -o $P/tools/libdvdcss.2.dylib
for x in zsh:8995712e6feae75a3b1d8ef949b74e0bce680c5c swift:92b4652f000b2757197087e9f2f86ad89d2b0c95; do
    d=$P/${x%%:*}; git clone -q --shared $SRC $d; git -C $d checkout -q ${x##*:}
    mkdir -p $d/Artifacts; cp -R $P/tools $d/Artifacts/macos-arm64
done
$P/zsh/Scripts/package-swiftrip-tools.zsh > $E/package-zsh.log 2>&1; echo "zsh package: exit $?"
swift run --package-path $P/swift/Scripts swiftrip-tools package > $E/package-swift.log 2>&1; echo "swift package: exit $?"
shasum -a 256 $P/zsh/Packages/* $P/swift/Packages/*
for f in $P/zsh/Packages/*(.); do cmp $f $P/swift/Packages/${f:t} && echo "identical: ${f:t}"; done
date
