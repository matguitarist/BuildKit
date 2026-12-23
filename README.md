# BuildKit

Self-contained native build toolchain plumbing for macOS Swift launchers and apps (CMake, Ninja, pinned Git checkouts, patch application, Homebrew-isolated library builds, `otool` link auditing, and cache pruning).

## What It Provides

- **`CommandLineTools`**: Discovers Apple's Command Line Tools or Xcode toolchain (`clang`, optional `python3`).
- **`PinnedTool` / `PinnedSource` / `PinnedLibrary` / `PinnedPatch`**: Version- and SHA-256-pinned tool, source, library, and patch descriptors (with defaults for CMake, Ninja, SDL2, and FreeType).
- **`ToolInstaller` & `Toolchain`**: Downloads, SHA-256 checks, unpacks, and builds isolated native toolchains using UUID-scoped staging folders and content-addressed `libs-<key>/` prefixes.
- **`GitCheckout` & `PatchApplier`**: Shallow pinned checkouts with dirty-tree reset on rebuild and idempotent, sanitized patch application.
- **`CMakeRunner`, `NinjaProgress` & `LinkAudit`**: Native/universal architecture CMake arguments (`-DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local`), Ninja `[completed/total]` parsing, and `otool -L` external library checks.
- **`BuildCache`**: Disk usage measurement and pruning for stale `libs-*` and build folders.

## Installation

```swift
.package(url: "https://github.com/matguitarist/BuildKit", from: "0.1.0")
```
