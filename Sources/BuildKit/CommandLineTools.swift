import Foundation
import ProcessKit

/// Discovers Apple's Command Line Tools (or an installed Xcode toolchain) without requiring Homebrew.
public struct CommandLineTools: Equatable, Sendable {
    /// Directory suitable for `DEVELOPER_DIR`.
    public var developerDir: URL
    public var clang: URL
    public var python3: URL?

    public init(developerDir: URL, clang: URL, python3: URL? = nil) {
        self.developerDir = developerDir
        self.clang = clang
        self.python3 = python3
    }

    public static let standardFolder = URL(fileURLWithPath: "/Library/Developer/CommandLineTools", isDirectory: true)

    /// Finds Command Line Tools at `standard`, then `active` (`xcode-select -p`), optionally requiring `python3`.
    public static func find(requirePython: Bool = false,
                            standard: URL = standardFolder,
                            active: URL? = activeDeveloperFolder()) throws(BuildError) -> CommandLineTools {
        if let found = inspect(standard, requirePython: requirePython) { return found }
        if let active, let found = inspect(active, requirePython: requirePython) { return found }
        throw .missingCommandLineTools(requirePython ? ["clang", "python3"] : ["Command Line Tools"])
    }

    /// Inspects `folder` for `clang` (and optionally `python3`) inside `usr/bin` or Xcode's default toolchain.
    public static func inspect(_ folder: URL, requirePython: Bool = false) -> CommandLineTools? {
        let fm = FileManager.default
        for relative in ["usr/bin", "Toolchains/XcodeDefault.xctoolchain/usr/bin"] {
            let bin = folder.appending(path: relative, directoryHint: .isDirectory)
            let clang = bin.appending(path: "clang")
            guard fm.isExecutableFile(atPath: clang.path) else { continue }
            let pythonInBin = bin.appending(path: "python3")
            let pythonInUsr = folder.appending(path: "usr/bin/python3")
            let python: URL? = fm.isExecutableFile(atPath: pythonInBin.path)
                ? pythonInBin
                : (fm.isExecutableFile(atPath: pythonInUsr.path) ? pythonInUsr : nil)
            if requirePython, python == nil { continue }
            return CommandLineTools(developerDir: folder, clang: clang, python3: python)
        }
        return nil
    }

    /// Returns the active developer folder from `DEVELOPER_DIR` or `xcode-select -p`.
    public static func activeDeveloperFolder(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        if let env = environment["DEVELOPER_DIR"], !env.isEmpty {
            return URL(fileURLWithPath: env, isDirectory: true)
        }
        guard let output = try? Shell.runSync("/usr/bin/xcode-select", ["-p"], options: Shell.Options(timeout: .seconds(15))),
              output.succeeded else { return nil }
        let path = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Returns true when `xcrun --find clang` (or `find()`) resolves an executable `clang`.
    public static func hasClang() -> Bool {
        if (try? find(requirePython: false)) != nil { return true }
        guard let output = try? Shell.runSync("/usr/bin/xcrun", ["--find", "clang"], options: Shell.Options(timeout: .seconds(20))),
              output.succeeded else { return false }
        return FileManager.default.isExecutableFile(atPath: output.text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Prompts macOS to install Apple's Command Line Tools. Never call from unit tests.
    public static func requestInstall() {
        _ = try? Shell.runSync("/usr/bin/xcode-select", ["--install"], options: Shell.Options(timeout: .seconds(30)))
    }
}
