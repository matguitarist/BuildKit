import BuildKit
import Foundation
import ProcessKit
import Testing

@Suite("BuildKit Tests")
struct BuildKitTests {
    private func tempFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "BuildKitTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func targetArchitectureValues() {
        #expect(TargetArchitecture.arm64.cmakeValue == "arm64")
        #expect(TargetArchitecture.x86_64.cmakeValue == "x86_64")
        #expect(TargetArchitecture.universal.cmakeValue == "arm64;x86_64")
        #expect([TargetArchitecture.arm64, .x86_64].contains(TargetArchitecture.current))
    }

    @Test func buildRootAvoidsSpacesAndColons() {
        let tmp = URL(fileURLWithPath: "/tmp/Fallback", isDirectory: true)
        let clean = URL(fileURLWithPath: "/Users/test/Library/Caches/MyApp", isDirectory: true)
        let spaced = URL(fileURLWithPath: "/Users/test/Application Support/MyApp", isDirectory: true)
        let colon = URL(fileURLWithPath: "/Users/test/Dir:1/MyApp", isDirectory: true)

        #expect(ToolInstaller.buildRoot(caches: clean, temporary: tmp, appName: "MyApp") == clean)
        #expect(ToolInstaller.buildRoot(caches: spaced, temporary: tmp, appName: "MyApp") == tmp.appending(path: "MyApp", directoryHint: .isDirectory))
        #expect(ToolInstaller.buildRoot(caches: colon, temporary: tmp) == tmp)
    }

    @Test func toolStateCaseInsensitiveSHA256AndMissingExecutable() throws {
        let root = try tempFolder()
        defer { try? FileManager.default.removeItem(at: root) }

        let tool = PinnedTool(
            name: "demo",
            version: "1.0",
            url: URL(string: "https://example.com/demo.zip")!,
            sha256: "ABCDEF0123456789",
            executable: "bin/demo"
        )
        #expect(ToolInstaller.state(of: tool, in: root) == .missing)

        let home = root.appending(path: "demo-1.0", directoryHint: .isDirectory)
        let bin = home.appending(path: "bin", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let exe = bin.appending(path: "demo")
        try Data("#!/bin/sh\n".utf8).write(to: exe)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        try Data("abcdef0123456789\n".utf8).write(to: home.appending(path: ".sha256"))

        #expect(ToolInstaller.state(of: tool, in: root) == .ready)

        try Data("deadbeef".utf8).write(to: home.appending(path: ".sha256"))
        #expect(ToolInstaller.state(of: tool, in: root) == .mismatch)
    }

    @Test func librariesCacheKeyDependsOnPinsAndArch() {
        let k1 = PinnedLibrary.cacheKey(for: [.sdl2, .freetype], architecture: .arm64, deploymentTarget: "14.0")
        let k2 = PinnedLibrary.cacheKey(for: [.sdl2, .freetype], architecture: .arm64, deploymentTarget: "14.0")
        let k3 = PinnedLibrary.cacheKey(for: [.sdl2, .freetype], architecture: .x86_64, deploymentTarget: "14.0")
        let k4 = PinnedLibrary.cacheKey(for: [.sdl2], architecture: .arm64, deploymentTarget: "14.0")

        #expect(k1.count == 12)
        #expect(k1 == k2)
        #expect(k1 != k3)
        #expect(k1 != k4)
    }

    @Test func ninjaProgressParsesValidLinesAndIgnoresInvalid() {
        #expect(NinjaProgress.parse("[12/138] Building CXX object foo.o")?.completed == 12)
        #expect(NinjaProgress.parse("[12/138] Building CXX object foo.o")?.total == 138)
        #expect(NinjaProgress.parse("  [138/138] Linking CXX executable game")?.completed == 138)
        #expect(NinjaProgress.parse("[0/0] invalid") == nil)
        #expect(NinjaProgress.parse("[5/3] invalid") == nil)
        #expect(NinjaProgress.parse("not a progress line") == nil)
    }

    @Test func linkAuditDetectsHomebrewLibraries() {
        let sample = """
        /tmp/game:
        \t/System/Library/Frameworks/Metal.framework/Versions/A/Metal (compatibility version 1.0.0)
        \t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0)
        \t@rpath/libSDL2-2.0.0.dylib (compatibility version 1.0.0)
        \t/opt/homebrew/opt/freetype/lib/libfreetype.6.dylib (compatibility version 27.0.0)
        """
        let external = LinkAudit.externalLibraries(fromOtoolOutput: sample)
        #expect(external == ["/opt/homebrew/opt/freetype/lib/libfreetype.6.dylib"])
    }

    @Test func cmakeCommonArgumentsAndToolInvalidation() throws {
        let root = try tempFolder()
        defer { try? FileManager.default.removeItem(at: root) }

        let ninja = URL(fileURLWithPath: "/tmp/tools/ninja")
        let args = CMakeRunner.commonArguments(ninja: ninja, architecture: .x86_64, deploymentTarget: "15.0")
        #expect(args.contains("-DCMAKE_OSX_ARCHITECTURES=x86_64"))
        #expect(args.contains("-DCMAKE_OSX_DEPLOYMENT_TARGET=15.0"))
        #expect(args.contains("-DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local"))

        let build = root.appending(path: "build", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        try Data("CMAKE_MAKE_PROGRAM:FILEPATH=/opt/homebrew/bin/ninja\n".utf8)
            .write(to: build.appending(path: "CMakeCache.txt"))

        CMakeRunner.invalidateIfToolChanged(buildDirectory: build, ninja: ninja)
        #expect(!FileManager.default.fileExists(atPath: build.path))
    }

    @Test func patchApplierSanitizesNamesAndIsIdempotent() async throws {
        #expect(PatchApplier.sanitizedFilename("../../evil/patch name") == "evil_patch_name")
        #expect(PatchApplier.sanitizedFilename("///") == "patch")

        let root = try tempFolder()
        defer { try? FileManager.default.removeItem(at: root) }

        let repo = root.appending(path: "repo", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        let hello = repo.appending(path: "hello.txt")
        try Data("hello\n".utf8).write(to: hello)

        try await GitCheckout.git(["init", "-q"], in: repo)
        let diff = """
        --- a/hello.txt
        +++ b/hello.txt
        @@ -1 +1 @@
        -hello
        +world

        """
        let patch = PinnedPatch(name: "nested/change", diff: diff)
        try await PatchApplier.apply([patch], in: repo, workDirectory: root)
        #expect(try String(contentsOf: hello, encoding: .utf8) == "world\n")

        // Applying a second time skips cleanly via --reverse --check and leaves no .diff files behind.
        try await PatchApplier.apply([patch], in: repo, workDirectory: root)
        let leftoverDiffs = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "diff" }
        #expect(leftoverDiffs.isEmpty)
    }

    @Test func gitCheckoutFetchesCommitAndResetsDirtyTree() async throws {
        let root = try tempFolder()
        defer { try? FileManager.default.removeItem(at: root) }

        let upstream = root.appending(path: "upstream", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: upstream, withIntermediateDirectories: true)
        try await GitCheckout.git(["init", "-q"], in: upstream)
        try await GitCheckout.git(["config", "user.email", "test@example.com"], in: upstream)
        try await GitCheckout.git(["config", "user.name", "Test"], in: upstream)
        try Data("clean\n".utf8).write(to: upstream.appending(path: "file.txt"))
        try await GitCheckout.git(["add", "file.txt"], in: upstream)
        try await GitCheckout.git(["commit", "-q", "-m", "init"], in: upstream)
        let commit = try await GitCheckout.git(["rev-parse", "HEAD"], in: upstream)
            .text.trimmingCharacters(in: .whitespacesAndNewlines)

        let checkoutDir = root.appending(path: "checkout", directoryHint: .isDirectory)
        let src = PinnedSource(name: "demo", repository: upstream, commit: commit, path: "demo")
        try await GitCheckout.checkout(src, into: checkoutDir)
        #expect(try String(contentsOf: checkoutDir.appending(path: "file.txt"), encoding: .utf8) == "clean\n")

        // Dirty the tree and add an untracked file; re-checkout at same commit must reset cleanly.
        try Data("dirty\n".utf8).write(to: checkoutDir.appending(path: "file.txt"))
        try Data("junk".utf8).write(to: checkoutDir.appending(path: "untracked.tmp"))
        try await GitCheckout.checkout(src, into: checkoutDir, resetDirty: true)
        #expect(try String(contentsOf: checkoutDir.appending(path: "file.txt"), encoding: .utf8) == "clean\n")
        #expect(!FileManager.default.fileExists(atPath: checkoutDir.appending(path: "untracked.tmp").path))
    }

    @Test func buildCachePrunesStaleFoldersAndMeasuresDiskUsage() throws {
        let root = try tempFolder()
        defer { try? FileManager.default.removeItem(at: root) }

        let keep = root.appending(path: "libs-aaaaaaaaaaaa", directoryHint: .isDirectory)
        let old = root.appending(path: "libs-bbbbbbbbbbbb", directoryHint: .isDirectory)
        let partial = root.appending(path: ".cmake.partial-1234", directoryHint: .isDirectory)
        for dir in [keep, old, partial] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(repeating: 0x41, count: 1024).write(to: dir.appending(path: "data.bin"))
        }

        #expect(BuildCache.diskUsage(of: root) >= 3072)

        let pruned = BuildCache.prune(in: root, matchingPrefix: "libs-", keeping: ["libs-aaaaaaaaaaaa"])
        #expect(pruned.map(\.lastPathComponent) == ["libs-bbbbbbbbbbbb"])
        #expect(FileManager.default.fileExists(atPath: keep.path))
        #expect(!FileManager.default.fileExists(atPath: old.path))

        let cleaned = BuildCache.cleanIncompleteStaging(in: root)
        #expect(cleaned.map(\.lastPathComponent) == [".cmake.partial-1234"])
        #expect(!FileManager.default.fileExists(atPath: partial.path))
    }

    @Test func commandLineToolsInspectsFakeToolchain() throws {
        let root = try tempFolder()
        defer { try? FileManager.default.removeItem(at: root) }

        let bin = root.appending(path: "usr/bin", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let clang = bin.appending(path: "clang")
        try Data("#!/bin/sh\n".utf8).write(to: clang)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: clang.path)

        let found = CommandLineTools.inspect(root, requirePython: false)
        #expect(found?.clang == clang)
        #expect(found?.python3 == nil)
        #expect(CommandLineTools.inspect(root, requirePython: true) == nil)
    }
}
