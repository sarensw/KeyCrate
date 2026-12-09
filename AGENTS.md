# AGENTS.md

Rules for every change to KeyCrate, whether a person or an agent writes it.

## Build and test

- `./build.sh run` builds `build/KeyCrate.app` with xcodebuild and relaunches it. It needs Xcode 26 or later (for the Icon Composer icon), XcodeGen (`brew install xcodegen`) and Rust with `rustup target add wasm32-wasip1` (the bundled extensions are Rust compiled to WebAssembly).
- `swift test` runs the unit tests.
- `scripts/check-command.sh` checks the `keycrate` command line against the built app.
- Signing lives in `Config/*.xcconfig`. A Debug build is an app of its own ("KeyCrate Debug", `app.KeyCrate.debug`), signed to run locally. `./build.sh` makes a Release build, signed with the team's Developer ID, so macOS keeps its Accessibility access through new builds. Without that certificate, `./build.sh` signs it to run locally.
- KeyCrate needs macOS 26.4 or later. The minimum is in `project.yml` and `Package.swift`, and in the extension skill's build command.
- `project.yml` is the source of the Xcode project. After changing it, run `xcodegen generate` (`./build.sh` does too) and commit `KeyCrate.xcodeproj` with it.

## Work in issues

- Every change starts from a GitHub issue. Branch as `NN-short-slug`, for example `12-hotkey-recorder`.
- Commit titles reference the issue: `Add the hotkey recorder (#12)`.
- A pull request that finishes an issue says `Closes #12`. Partial work says `Part of #12`.
- AI-assisted pull requests follow [AI_CONTRIBUTING.md](AI_CONTRIBUTING.md). Commits carry no AI co-author lines.

## Logging

- Log through TailBeatKit, never `os` directly: `import tb`, then one `private let log = tb.Logger(subsystem: "app.KeyCrate", category: "<feature>")` per file.
- Use `.info` for milestones you check, `.debug` for detail, and `.error` or `.fault` for failures.
- Values you check in logs are `privacy: .public`. Never log secrets, license keys, user text or file contents.

## Extensions

The extension protocol is documented in [.claude/skills/keycrate-extension/SKILL.md](.claude/skills/keycrate-extension/SKILL.md). Change it there when the host changes: AI assistants build extensions from it, and `keycrate guide` prints it. Its Rust and Go templates must keep passing `keycrate check`.

The host is `Sources/KeyCrate/ExtensionHost.swift`. Extensions in the marketplace live in their own repository, [keycrate-marketplace](https://github.com/sarensw/keycrate-marketplace).
