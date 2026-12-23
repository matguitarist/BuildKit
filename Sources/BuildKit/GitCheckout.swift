import Foundation
import ProcessKit

/// Shallow pinned Git checkout and clean patch application helpers.
public enum GitCheckout {
    /// Checks out `source` at its exact pinned `commit` into `folder`.
    /// When `folder` is already at `source.commit` and `resetDirty` is true, resets tracked modifications
    /// cleanly so rebuilds never wedge on dirty trees from interrupted patch/build runs.
    public static func checkout(_ source: PinnedSource,
                                into folder: URL,
                                keepsFiles: Bool = false,
                                resetDirty: Bool = true,
                                cancel: Shell.CancelFlag? = nil,
                                log: @escaping @Sendable (String) -> Void = { _ in }) async throws {
        if cancel?.isCancelled == true || Task.isCancelled { throw CancellationError() }
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.appending(path: ".git").path),
           let current = try? await git(["rev-parse", "HEAD"], in: folder, cancel: cancel),
           current.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == source.commit.lowercased() {
            if resetDirty {
                _ = try? await git(["reset", "--hard", "-q", "HEAD"], in: folder, cancel: cancel)
                if !keepsFiles {
                    _ = try? await git(["clean", "-fdq"], in: folder, cancel: cancel)
                }
            }
            return
        }

        log("Fetching \(source.name) at \(source.commit.prefix(10))")
        if keepsFiles {
            try? fm.removeItem(at: folder.appending(path: ".git"))
        } else {
            try? fm.removeItem(at: folder)
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        do {
            try await git(["init", "-q"], in: folder, cancel: cancel)
            try await git(["fetch", "-q", "--depth", "1", source.repository.absoluteString, source.commit],
                          in: folder, cancel: cancel, timeout: .seconds(600))
            try await git(["checkout", "-q", "-f", "FETCH_HEAD"], in: folder, cancel: cancel)
        } catch _ where cancel?.isCancelled == true || Task.isCancelled {
            throw CancellationError()
        } catch let error as ShellError {
            let detail = error.output?.errorText.trimmingCharacters(in: .whitespacesAndNewlines) ?? "\(error)"
            throw BuildError.fetch("\(source.name): \(detail)")
        }

        let head = try await git(["rev-parse", "HEAD"], in: folder, cancel: cancel)
            .text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard head.lowercased() == source.commit.lowercased() else {
            throw BuildError.wrongCommit(source.name)
        }
    }

    @discardableResult
    public static func git(_ arguments: [String],
                           in folder: URL,
                           cancel: Shell.CancelFlag? = nil,
                           timeout: Duration = .seconds(60)) async throws -> Shell.Output {
        try await Shell.run(
            "/usr/bin/git",
            arguments,
            options: Shell.Options(directory: folder, timeout: timeout, cancel: cancel)
        ).check()
    }
}

/// Applies unified diff patches idempotently, sanitizing filenames and cleaning up temporary `.diff` files.
public enum PatchApplier {
    /// Sanitizes a patch name for safe temporary file naming (no path separators or leading dots).
    public static func sanitizedFilename(_ name: String) -> String {
        let cleaned = name.map { ch -> Character in
            (ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_")) ? ch : "_"
        }
        let stem = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "._"))
        return stem.isEmpty ? "patch" : stem
    }

    /// Applies `patches` in order inside `directory`. Each patch already applied (`git apply --reverse --check`)
    /// is skipped. Temporary `.diff` files are written inside `workDirectory` (or system temporary directory)
    /// and deleted on return.
    public static func apply(_ patches: [PinnedPatch],
                             in directory: URL,
                             workDirectory: URL? = nil,
                             cancel: Shell.CancelFlag? = nil,
                             log: @escaping @Sendable (String) -> Void = { _ in }) async throws {
        let fm = FileManager.default
        let tempRoot = workDirectory ?? fm.temporaryDirectory
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        for patch in patches {
            if cancel?.isCancelled == true || Task.isCancelled { throw CancellationError() }
            let file = tempRoot.appending(path: ".\(sanitizedFilename(patch.name))-\(UUID().uuidString).diff")
            defer { try? fm.removeItem(at: file) }
            let text = patch.diff.hasSuffix("\n") ? patch.diff : patch.diff + "\n"
            try Data(text.utf8).write(to: file)

            if (try? await GitCheckout.git(["apply", "--reverse", "--check", file.path], in: directory, cancel: cancel)) != nil {
                continue
            }
            if cancel?.isCancelled == true || Task.isCancelled { throw CancellationError() }
            do {
                try await GitCheckout.git(["apply", file.path], in: directory, cancel: cancel)
                log("Applied \(patch.name)")
            } catch _ where cancel?.isCancelled == true || Task.isCancelled {
                throw CancellationError()
            } catch {
                throw BuildError.patch(patch.name)
            }
        }
    }
}
