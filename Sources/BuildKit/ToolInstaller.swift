import ArchiveKit
import DownloadKit
import Foundation
import ProcessKit

/// A verified self-contained toolchain prepared under `<root>/Tools/`.
public struct Toolchain: Equatable, Sendable {
    public var cmake: URL
    public var ninja: URL
    /// Optional prefix where pinned native libraries (e.g. SDL2, FreeType) are installed.
    public var prefix: URL?
    /// Optional `DEVELOPER_DIR` override from `CommandLineTools`.
    public var developerDir: URL?

    public init(cmake: URL, ninja: URL, prefix: URL? = nil, developerDir: URL? = nil) {
        self.cmake = cmake
        self.ninja = ninja
        self.prefix = prefix
        self.developerDir = developerDir
    }

    /// Minimal PATH exposing Ninja, CMake, and macOS system utilities (never Homebrew).
    public var isolatedPath: String {
        var folders: [String] = []
        let ninjaDir = ninja.deletingLastPathComponent().path
        let cmakeDir = cmake.deletingLastPathComponent().path
        folders.append(ninjaDir)
        if cmakeDir != ninjaDir { folders.append(cmakeDir) }
        folders.append(contentsOf: ["/usr/bin", "/bin", "/usr/sbin", "/sbin"])
        return folders.joined(separator: ":")
    }

    /// Minimal isolated environment dictionary blocking Homebrew and user shell contamination.
    public func isolatedEnvironment(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                    temporary: URL = FileManager.default.temporaryDirectory,
                                    extra: [String: String] = [:]) -> [String: String] {
        var env: [String: String] = [
            "HOME": home.path,
            "TMPDIR": temporary.path,
            "LANG": "en_US.UTF-8",
            "PATH": isolatedPath,
            "CMAKE_IGNORE_PREFIX_PATH": "/opt/homebrew;/usr/local",
        ]
        if let developerDir {
            env["DEVELOPER_DIR"] = developerDir.path
        }
        for (key, value) in extra { env[key] = value }
        return env
    }
}

/// Downloads, verifies, unpacks, and builds pinned self-contained build tools and native libraries.
public enum ToolInstaller {
    public enum ToolState: Equatable, Sendable {
        case ready
        case mismatch
        case missing
    }

    /// Returns true if `path` contains no spaces or colons (which break CMake/Make/SDL install scripts).
    public static func isAllowedPath(_ path: String) -> Bool {
        !path.contains(" ") && !path.contains(":")
    }

    /// Picks `caches` when safe, falling back to `temporary/<appName>` if `caches` contains a space or colon.
    public static func buildRoot(caches: URL, temporary: URL, appName: String? = nil) -> URL {
        if isAllowedPath(caches.path) { return caches }
        if let appName, !appName.isEmpty {
            return temporary.appending(path: appName, directoryHint: .isDirectory)
        }
        return temporary
    }

    /// Checks whether `folder` already contains `tool` matching its SHA-256 stamp and executable path.
    public static func state(of tool: PinnedTool, in folder: URL) -> ToolState {
        let fm = FileManager.default
        let home = folder.appending(path: tool.folderName, directoryHint: .isDirectory)
        guard fm.fileExists(atPath: home.path) else { return .missing }
        let recorded = (try? String(contentsOf: home.appending(path: ".sha256"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard recorded == tool.sha256.lowercased(),
              fm.isExecutableFile(atPath: home.appending(path: tool.executable).path) else {
            return .mismatch
        }
        return .ready
    }

    /// Prepares CMake, Ninja, and any pinned libraries inside `folder`.
    public static func prepare(cmake: PinnedTool = .cmake,
                               ninja: PinnedTool = .ninja,
                               libraries: [PinnedLibrary] = [],
                               architecture: TargetArchitecture = .current,
                               deploymentTarget: String = CMakeRunner.defaultDeploymentTarget,
                               in folder: URL,
                               userAgent: String = "BuildKit",
                               cancel: Shell.CancelFlag? = nil,
                               log: @escaping @Sendable (String) -> Void = { _ in }) async throws -> Toolchain {
        guard isAllowedPath(folder.path) else { throw BuildError.pathNotAllowed(folder.path) }
        let clt = try CommandLineTools.find(requirePython: false)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let cmakeBin = try await prepareTool(cmake, in: folder, userAgent: userAgent, cancel: cancel, log: log)
        let ninjaBin = try await prepareTool(ninja, in: folder, userAgent: userAgent, cancel: cancel, log: log)

        let prefix: URL?
        if libraries.isEmpty {
            prefix = nil
        } else {
            prefix = try await prepareLibraries(
                libraries,
                cmake: cmakeBin,
                ninja: ninjaBin,
                developerDir: clt.developerDir,
                architecture: architecture,
                deploymentTarget: deploymentTarget,
                in: folder,
                cancel: cancel,
                log: log
            )
        }
        return Toolchain(cmake: cmakeBin, ninja: ninjaBin, prefix: prefix, developerDir: clt.developerDir)
    }

    /// Ensures `tool` is unpacked and verified inside `folder`, using UUID-scoped staging directories so
    /// concurrent builds cannot clobber each other and partial directories are always cleaned up on failure.
    public static func prepareTool(_ tool: PinnedTool,
                                   in folder: URL,
                                   userAgent: String = "BuildKit",
                                   cancel: Shell.CancelFlag? = nil,
                                   log: @escaping @Sendable (String) -> Void = { _ in }) async throws -> URL {
        let fm = FileManager.default
        let home = folder.appending(path: tool.folderName, directoryHint: .isDirectory)
        let executable = home.appending(path: tool.executable)

        switch state(of: tool, in: folder) {
        case .ready:
            return executable
        case .mismatch:
            log("\(tool.folderName) in Tools does not match pinned SHA-256; re-downloading")
            try? fm.removeItem(at: home)
        case .missing:
            break
        }

        if cancel?.isCancelled == true || Task.isCancelled { throw CancellationError() }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        let runID = UUID().uuidString
        let downloads = folder.appending(path: "downloads", directoryHint: .isDirectory)
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        let archive = downloads.appending(path: "\(runID)-\(tool.url.lastPathComponent)")
        defer { try? fm.removeItem(at: archive) }

        log("Downloading \(tool.folderName)")
        do {
            _ = try await withCancel(cancel) {
                try await Download.file(
                    tool.url,
                    to: archive,
                    sha256: tool.sha256,
                    options: DownloadOptions(userAgent: userAgent, retry: .standard)
                )
            }
        } catch _ where cancel?.isCancelled == true || Task.isCancelled {
            throw CancellationError()
        } catch DownloadError.checksumMismatch {
            throw BuildError.damagedTool(tool.folderName)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .timedOut {
            throw BuildError.timedOut(tool.folderName)
        } catch {
            throw BuildError.download(tool.folderName, "\(error)")
        }

        let partial = folder.appending(path: ".\(tool.folderName).partial-\(runID)", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: partial) }

        do {
            if Zip.isZip(archive) {
                try await Zip.unpack(archive, into: partial, replacing: true, replaced: .delete, cancel: cancel)
            } else {
                try await AnyArchive.unpack(archive, into: partial, replacing: true, replaced: .delete, cancel: cancel)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw BuildError.damagedTool(tool.folderName)
        }

        guard fm.isExecutableFile(atPath: partial.appending(path: tool.executable).path) else {
            throw BuildError.damagedTool(tool.folderName)
        }

        try Data(tool.sha256.lowercased().utf8).write(to: partial.appending(path: ".sha256"))
        // If a sibling build finished installing the exact same tool concurrently, keep it.
        if state(of: tool, in: folder) == .ready {
            return executable
        }
        try? fm.removeItem(at: home)
        try fm.moveItem(at: partial, to: home)
        return executable
    }

    /// Builds `libraries` into a content-addressed `libs-<key>/` prefix folder under `folder`.
    public static func prepareLibraries(_ libraries: [PinnedLibrary],
                                        cmake: URL,
                                        ninja: URL,
                                        developerDir: URL? = nil,
                                        architecture: TargetArchitecture = .current,
                                        deploymentTarget: String = CMakeRunner.defaultDeploymentTarget,
                                        in folder: URL,
                                        cancel: Shell.CancelFlag? = nil,
                                        log: @escaping @Sendable (String) -> Void = { _ in }) async throws -> URL {
        guard isAllowedPath(folder.path) else { throw BuildError.pathNotAllowed(folder.path) }
        let fm = FileManager.default
        let key = PinnedLibrary.cacheKey(for: libraries, architecture: architecture, deploymentTarget: deploymentTarget)
        let prefix = folder.appending(path: "libs-\(key)", directoryHint: .isDirectory)
        let complete = prefix.appending(path: ".complete")
        if fm.fileExists(atPath: complete.path) { return prefix }

        let runID = UUID().uuidString
        let stagingPrefix = folder.appending(path: ".libs-\(key).staging-\(runID)", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: stagingPrefix) }
        try fm.createDirectory(at: stagingPrefix, withIntermediateDirectories: true)

        let sources = folder.appending(path: "src", directoryHint: .isDirectory)
        try fm.createDirectory(at: sources, withIntermediateDirectories: true)

        let toolchain = Toolchain(cmake: cmake, ninja: ninja, prefix: stagingPrefix, developerDir: developerDir)
        let env = toolchain.isolatedEnvironment()
        let common = CMakeRunner.commonArguments(
            ninja: ninja,
            architecture: architecture,
            deploymentTarget: deploymentTarget
        )

        for library in libraries {
            let name = library.source.name
            let srcDir = sources.appending(path: library.source.path.isEmpty ? name : library.source.path, directoryHint: .isDirectory)
            let buildDir = sources.appending(path: ".\(name)-build-\(runID)", directoryHint: .isDirectory)
            defer { try? fm.removeItem(at: buildDir) }

            try await GitCheckout.checkout(library.source, into: srcDir, resetDirty: true, cancel: cancel, log: log)
            log("Building \(name)")

            let steps: [[String]] = [
                ["-S", srcDir.path, "-B", buildDir.path, "-DCMAKE_INSTALL_PREFIX=\(stagingPrefix.path)"] + common + library.options,
                ["--build", buildDir.path],
                ["--install", buildDir.path],
            ]
            for arguments in steps {
                let tail = RecentLines(keep: 8)
                let output = try await Shell.run(
                    cmake.path,
                    arguments,
                    options: Shell.Options(
                        directory: folder,
                        environment: env,
                        inheritsEnvironment: false,
                        stdout: .capture,
                        stderr: .merged,
                        timeout: .seconds(1800),
                        cancel: cancel,
                        onLine: { line in
                            tail.add(line)
                            log(line)
                        }
                    )
                )
                if output.cancelled || cancel?.isCancelled == true { throw CancellationError() }
                guard output.succeeded else {
                    throw BuildError.library(name, tail.lines.joined(separator: "\n"))
                }
            }
        }

        try Data(key.utf8).write(to: stagingPrefix.appending(path: ".complete"))
        if fm.fileExists(atPath: complete.path) { return prefix }
        try? fm.removeItem(at: prefix)
        try fm.moveItem(at: stagingPrefix, to: prefix)
        return prefix
    }

    /// Runs async `work` and cancels it promptly if `cancel` is triggered.
    public static func withCancel<T: Sendable>(_ cancel: Shell.CancelFlag?,
                                               _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        guard let cancel else { return try await work() }
        if cancel.isCancelled { throw CancellationError() }
        return try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await work() }
            group.addTask {
                while !cancel.isCancelled {
                    try await Task.sleep(for: .milliseconds(50))
                }
                return nil
            }
            defer { group.cancelAll() }
            guard let first = try await group.next(), let value = first else {
                throw CancellationError()
            }
            return value
        }
    }
}
