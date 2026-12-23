import DownloadKit
import Foundation

/// A pinned binary tool downloaded as an archive and verified by SHA-256.
public struct PinnedTool: Codable, Equatable, Sendable {
    public var name: String
    public var version: String
    public var url: URL
    public var sha256: String
    /// Relative path to the executable inside the unpacked archive.
    public var executable: String

    public init(name: String, version: String, url: URL, sha256: String, executable: String) {
        self.name = name
        self.version = version
        self.url = url
        self.sha256 = sha256.lowercased()
        self.executable = executable
    }

    public var folderName: String { "\(name)-\(version)" }

    /// Official universal macOS CMake 4.5.1 release binary.
    public static let cmake = PinnedTool(
        name: "cmake",
        version: "4.5.1",
        url: URL(string: "https://github.com/Kitware/CMake/releases/download/v4.5.1/cmake-4.5.1-macos-universal.tar.gz")!,
        sha256: "e1fb288543e4eb2a410e385ecebc64323bda51f0205782f2b094ccd5d572ca2d",
        executable: "cmake-4.5.1-macos-universal/CMake.app/Contents/bin/cmake"
    )

    /// Official macOS Ninja 1.13.2 release binary.
    public static let ninja = PinnedTool(
        name: "ninja",
        version: "1.13.2",
        url: URL(string: "https://github.com/ninja-build/ninja/releases/download/v1.13.2/ninja-mac.zip")!,
        sha256: "c99048673aa765960a99cf10c6ddb9f1fad506099ff0a0e137ad8960a88f321b",
        executable: "ninja"
    )
}

/// A Git repository pinned to an exact commit hash.
public struct PinnedSource: Codable, Equatable, Sendable {
    public var name: String
    public var repository: URL
    public var commit: String
    /// Relative checkout path under a workspace folder (empty for the root).
    public var path: String

    public init(name: String, repository: URL, commit: String, path: String = "") {
        self.name = name
        self.repository = repository
        self.commit = commit
        self.path = path
    }
}

/// A native library built from a pinned Git source with explicit CMake flags.
public struct PinnedLibrary: Codable, Equatable, Sendable {
    public var source: PinnedSource
    public var options: [String]

    public init(source: PinnedSource, options: [String] = []) {
        self.source = source
        self.options = options
    }

    /// Deterministic 12-hex-character key derived from the libraries, architecture, and deployment target.
    public static func cacheKey(for libraries: [PinnedLibrary],
                                architecture: TargetArchitecture = .current,
                                deploymentTarget: String = CMakeRunner.defaultDeploymentTarget) -> String {
        struct KeyPayload: Encodable {
            let libraries: [PinnedLibrary]
            let architecture: String
            let deploymentTarget: String
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let payload = KeyPayload(libraries: libraries, architecture: architecture.cmakeValue, deploymentTarget: deploymentTarget)
        let data = (try? encoder.encode(payload)) ?? Data()
        return String(SHA256Hex.of(data).prefix(12))
    }

    /// Shared SDL2 library configured with `@rpath` install name and tests disabled.
    public static let sdl2 = PinnedLibrary(
        source: PinnedSource(
            name: "SDL2",
            repository: URL(string: "https://github.com/libsdl-org/SDL")!,
            commit: "5d249570393f7a37e037abf22cd6012a4cc56a71",
            path: "SDL2"
        ),
        options: ["-DSDL_SHARED=ON", "-DSDL_STATIC=OFF", "-DSDL_TEST=OFF", "-DCMAKE_INSTALL_NAME_DIR=@rpath"]
    )

    /// Static FreeType library using only macOS's built-in zlib.
    public static let freetype = PinnedLibrary(
        source: PinnedSource(
            name: "FreeType",
            repository: URL(string: "https://github.com/freetype/freetype")!,
            commit: "37515cf56ba3349656049edbed89ffc6f6466f2d",
            path: "FreeType"
        ),
        options: [
            "-DBUILD_SHARED_LIBS=OFF", "-DFT_DISABLE_BZIP2=ON", "-DFT_DISABLE_PNG=ON",
            "-DFT_DISABLE_HARFBUZZ=ON", "-DFT_DISABLE_BROTLI=ON", "-DFT_DISABLE_HVF=ON",
            "-DFT_REQUIRE_ZLIB=ON",
        ]
    )
}

/// A unified diff patch applied cleanly to a checked-out source tree.
public struct PinnedPatch: Codable, Equatable, Sendable {
    public var name: String
    public var diff: String

    public init(name: String, diff: String) {
        self.name = name
        self.diff = diff
    }
}
