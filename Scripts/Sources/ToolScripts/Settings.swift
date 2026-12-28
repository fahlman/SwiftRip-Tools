/// What every step agrees on. Each value is written here and nowhere else.
enum Settings {
    /// Every tool targets the newest macOS, which runs only on Apple silicon, so arm64 is
    /// the only architecture (see the shared rules).
    static let minimumMacOS = "27.0"
    static let architecture = "arm64"
    /// The folder the tools are in, both in Artifacts and inside a package.
    static let toolFolder = "macos-\(architecture)"

    static let repository = "fahlman/SwiftRip-Tools"
    static let branch = "main"
    /// The GitHub environment of the job that publishes. Its reviewer approves each release.
    static let releaseEnvironment = "release"
    static let handBrakeRepository = "HandBrake/HandBrake"
    /// The GitHub account that signs HandBrake's release tags. Change it only once HandBrake
    /// itself says that someone else does.
    static let handBrakeSigner = "galad87"
    /// The app, which is notified of a new release.
    static let appRepository = "fahlman/SwiftRip"
    /// The app's workflow that reads the notice.
    static let appWorkflow = "consume-tool-update.yml"

    /// Where HandBrakeCLI looks for libdvdcss: inside the app, and never where upstream
    /// HandBrake looks.
    static let appLibraryPath = "@executable_path/../Frameworks/libdvdcss.2.dylib"
    static let legacyLibraryPath = "/usr/local/lib/libdvdcss.2.dylib"
}

/// The two tools this repository builds for SwiftRip.
enum Tool: String, CaseIterable {
    case handbrake = "HandBrake"
    case libdvdcss

    var name: String { rawValue }

    /// The finished file.
    var fileName: String {
        switch self {
        case .handbrake: "HandBrakeCLI"
        case .libdvdcss: "libdvdcss.2.dylib"
        }
    }
}

/// Where each tool's source comes from: the upstream project, and the SwiftRip repository
/// whose tags are built.
struct SourceRepositories {
    struct Addresses {
        var upstream: String
        var swiftRip: String
    }

    var handbrake = Addresses(upstream: "https://github.com/\(Settings.handBrakeRepository).git",
                              swiftRip: "https://github.com/fahlman/SwiftRip-HandBrake.git")
    var libdvdcss = Addresses(upstream: "https://code.videolan.org/videolan/libdvdcss.git",
                              swiftRip: "https://github.com/fahlman/SwiftRip-libdvdcss.git")

    subscript(tool: Tool) -> Addresses {
        switch tool {
        case .handbrake: handbrake
        case .libdvdcss: libdvdcss
        }
    }
}
