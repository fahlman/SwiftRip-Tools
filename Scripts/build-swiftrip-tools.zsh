#!/bin/zsh
# Builds both tools. It is zsh, not Swift, only because SwiftRip's source offer links to
# this path for each release. The build is in Scripts/Sources/ToolScripts/Build.swift.
exec swift run --package-path "${0:A:h}" swiftrip-tools build "$@"
