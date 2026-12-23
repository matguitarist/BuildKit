import Foundation
import ProcessKit

/// Helpers for Homebrew-isolated CMake/Ninja builds, Ninja progress parsing, and dynamic-link auditing.
public enum CMakeRunner {
    /// Default minimum macOS deployment target for self-contained native builds.
    public static let defaultDeploymentTarget = "14.0"

    /// Standard CMake configure arguments: Ninja generator, Release build, explicit architecture and deployment
    /// target, and Homebrew prefix isolation (`/opt/homebrew;/usr/local`).
    public static func commonArguments(ninja: URL,
                                       architecture: TargetArchitecture = .current,
                                       deploymentTarget: String = defaultDeploymentTarget) -> [String] {
        [
            "-G", "Ninja",
            "-DCMAKE_BUILD_TYPE=Release",
            "-DCMAKE_MAKE_PROGRAM=\(ninja.path)",
            "-DCMAKE_OSX_ARCHITECTURES=\(architecture.cmakeValue)",
            "-DCMAKE_OSX_DEPLOYMENT_TARGET=\(deploymentTarget)",
            "-DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local",
        ]
    }

    /// Removes a CMake build directory if its cached `CMAKE_MAKE_PROGRAM` points to a different Ninja binary.
    public static func invalidateIfToolChanged(buildDirectory: URL, ninja: URL) {
        let cacheURL = buildDirectory.appending(path: "CMakeCache.txt")
        guard let cache = try? String(contentsOf: cacheURL, encoding: .utf8), !cache.isEmpty else { return }
        if !cache.contains("CMAKE_MAKE_PROGRAM:FILEPATH=\(ninja.path)") {
            try? FileManager.default.removeItem(at: buildDirectory)
        }
    }

    /// Runs a CMake configure or build command inside an isolated environment, reporting Ninja progress lines.
    public static func run(step: String,
                           toolchain: Toolchain,
                           arguments: [String],
                           directory: URL,
                           timeout: Duration = .seconds(1800),
                           cancel: Shell.CancelFlag? = nil,
                           onProgress: (@Sendable (Int, Int) -> Void)? = nil,
                           log: @escaping @Sendable (String) -> Void = { _ in }) async throws {
        let tail = RecentLines(keep: 10)
        let output = try await Shell.run(
            toolchain.cmake.path,
            arguments,
            options: Shell.Options(
                directory: directory,
                environment: toolchain.isolatedEnvironment(),
                inheritsEnvironment: false,
                stdout: .capture,
                stderr: .merged,
                timeout: timeout,
                cancel: cancel,
                onLine: { line in
                    tail.add(line)
                    if let progress = NinjaProgress.parse(line) {
                        onProgress?(progress.completed, progress.total)
                    }
                    log(line)
                }
            )
        )
        if output.cancelled || cancel?.isCancelled == true { throw CancellationError() }
        guard output.succeeded else {
            throw BuildError.command(step, tail.lines.joined(separator: "\n"))
        }
    }
}

/// Parses Ninja's `[completed/total] ...` progress lines.
public enum NinjaProgress {
    public static func parse(_ line: String) -> (completed: Int, total: Int)? {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        guard trimmed.first == "[" else { return nil }
        let afterOpen = trimmed.dropFirst()
        guard let slash = afterOpen.firstIndex(of: "/"),
              let close = afterOpen[slash...].firstIndex(of: "]") else {
            return nil
        }
        guard let completed = Int(afterOpen[..<slash]),
              let total = Int(afterOpen[afterOpen.index(after: slash)..<close]),
              total > 0, completed >= 0, completed <= total else {
            return nil
        }
        return (completed, total)
    }
}

/// Verifies built macOS executables only link system libraries and bundled `@rpath` / `@executable_path` dylibs.
public enum LinkAudit {
    public static let defaultAllowedPrefixes = [
        "/System/Library/",
        "/usr/lib/",
        "@rpath/",
        "@executable_path/",
        "@loader_path/",
    ]

    /// Parses `otool -L` output and returns any linked library paths not starting with an allowed prefix.
    public static func externalLibraries(fromOtoolOutput output: String,
                                         allowedPrefixes: [String] = defaultAllowedPrefixes) -> [String] {
        var external: [String] = []
        for rawLine in output.split(separator: "\n").dropFirst() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let path = trimmed.components(separatedBy: " (compatibility version").first ?? trimmed
            if !allowedPrefixes.contains(where: { path.hasPrefix($0) }) {
                external.append(path)
            }
        }
        return external
    }

    /// Runs `/usr/bin/otool -L` on `binary` and throws `BuildError.linksOutside` if external libraries are linked.
    public static func verify(_ binary: URL, allowedPrefixes: [String] = defaultAllowedPrefixes) async throws {
        let output = try await Shell.run("/usr/bin/otool", ["-L", binary.path], options: Shell.Options(timeout: .seconds(30))).check()
        let external = externalLibraries(fromOtoolOutput: output.text, allowedPrefixes: allowedPrefixes)
        if !external.isEmpty {
            throw BuildError.linksOutside(external)
        }
    }
}

/// Thread-safe bounded ring of recent output lines for error diagnostics (macOS 14+ compatible).
final class RecentLines: @unchecked Sendable {
    private let keep: Int
    private let lock = NSLock()
    private var storage: [String] = []

    init(keep: Int) {
        self.keep = max(1, keep)
    }

    func add(_ line: String) {
        lock.withLock {
            storage.append(line)
            if storage.count > keep { storage.removeFirst(storage.count - keep) }
        }
    }

    var lines: [String] {
        lock.withLock { storage }
    }
}
