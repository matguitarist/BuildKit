# BuildKit

Shared Swift 6 package for self-contained native CMake/Ninja/library builds on macOS 14+.

## Build and test

- Build: `swift build`
- Release build: `swift build -c release`
- Tests: `swift test`

## Conventions

- All builds are Homebrew-isolated (`-DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local`) and use UUID-scoped staging folders so concurrent builds never collide.
- Never hardcode `arm64`; default to `TargetArchitecture.current` with explicit override.
