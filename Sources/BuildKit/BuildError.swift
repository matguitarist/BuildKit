import Foundation

/// Errors thrown while preparing self-contained native build toolchains, checking out pinned sources,
/// applying patches, or running isolated CMake/Ninja builds.
public enum BuildError: Error, Equatable, Sendable, LocalizedError {
    /// Apple's Command Line Tools (or Xcode toolchain) could not be found.
    case missingCommandLineTools([String])
    /// The host Mac architecture is not supported by this build configuration.
    case unsupportedArchitecture(String)
    /// The build directory path contains characters (spaces or colons) that CMake/Make/SDL scripts cannot handle.
    case pathNotAllowed(String)
    /// A downloaded tool failed SHA-256 verification, failed to unpack, or did not contain its expected executable.
    case damagedTool(String)
    /// Downloading a tool or library archive failed.
    case download(String, String)
    /// A network operation timed out.
    case timedOut(String)
    /// Fetching a pinned Git source failed.
    case fetch(String)
    /// After fetching, `HEAD` did not match the pinned commit.
    case wrongCommit(String)
    /// Applying a source patch failed.
    case patch(String)
    /// Building a pinned library failed; the trailing output lines are attached.
    case library(String, String)
    /// A CMake or Ninja command failed; the trailing output lines are attached.
    case command(String, String)
    /// A built binary links dynamic libraries outside macOS system paths and `@rpath`/`@executable_path`.
    case linksOutside([String])

    public var errorDescription: String? {
        switch self {
        case .missingCommandLineTools(let missing):
            if missing.isEmpty {
                return "Apple's Command Line Tools are missing. Install them with: xcode-select --install"
            }
            return "Missing required build tools: \(missing.joined(separator: ", ")). Install Apple's Command Line Tools with: xcode-select --install"
        case .unsupportedArchitecture(let detail):
            return "Unsupported architecture: \(detail)"
        case .pathNotAllowed(let path):
            return "The build folder path contains spaces or colons: \(path)"
        case .damagedTool(let name):
            return "\(name) did not match its expected checksum or could not be unpacked."
        case .download(let name, let detail):
            return "Could not download \(name): \(detail)"
        case .timedOut(let name):
            return "Timed out while downloading \(name)."
        case .fetch(let detail):
            return "Could not fetch source: \(detail)"
        case .wrongCommit(let name):
            return "\(name) did not resolve to the pinned commit."
        case .patch(let name):
            return "Could not apply patch: \(name)"
        case .library(let name, let detail):
            return "Could not build \(name): \(detail)"
        case .command(let step, let detail):
            return "Build step '\(step)' failed: \(detail)"
        case .linksOutside(let libraries):
            return "Built binary links external libraries: \(libraries.joined(separator: ", "))"
        }
    }
}

/// CPU architecture targeting for isolated CMake builds.
public enum TargetArchitecture: String, Codable, Equatable, Sendable {
    case arm64
    case x86_64
    case universal

    /// The running Mac's native architecture.
    public static var current: TargetArchitecture {
        #if arch(arm64)
        return .arm64
        #else
        return .x86_64
        #endif
    }

    /// Value suitable for `-DCMAKE_OSX_ARCHITECTURES=...`.
    public var cmakeValue: String {
        switch self {
        case .arm64: "arm64"
        case .x86_64: "x86_64"
        case .universal: "arm64;x86_64"
        }
    }
}
