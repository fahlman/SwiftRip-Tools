import Foundation
import ToolScripts

// This file is Scripts/Sources/swiftrip-tools/main.swift in the repository it works on.
let repository = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
exit(runCommand(Array(CommandLine.arguments.dropFirst()), in: Context(root: repository)))
