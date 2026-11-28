# WebAssembly plugins: proof of concept

For #15, part of #14. A small standalone host runs a KeyCrate plugin compiled to WebAssembly with [WasmKit](https://github.com/swiftwasm/WasmKit) 0.5.0. WasmKit is an interpreter written in Swift, so there's no JIT.

```sh
(cd plugins/hello && cargo build --release --target wasm32-unknown-unknown)   # rustup target add wasm32-unknown-unknown
swift run -c release WasmPoC plugins/hello/target/wasm32-unknown-unknown/release/hello.wasm
```

## The host interface

Every plugin gets the same interface, whatever language built it.

- **Imports**, module `keycrate`:
  - `set_title(ptr, len)`: always granted.
  - `http_get(ptr, len) -> id`: the `network` capability.
- **Exports:** `memory`, `alloc(len)`, `on_press()`, and `on_http(id, status, ptr, len)` for plugins that use the network.
- **Capabilities are imports.** One the user didn't grant isn't linked, so a plugin that needs it fails to load: `unknown import keycrate.http_get`.
- **HTTP is asynchronous.** URLSession runs the request, and the host writes the body into memory the plugin allocates, then calls `on_http`. All calls into a plugin run on the main thread, because a WasmKit `Store` is thread-confined.
- **Limits:**
  - **Time:** epoch interruption. A watchdog advances the engine's epoch after the limit, and a call that runs too long traps. The plugin stays usable afterwards.
  - **Cancel:** any thread can advance the epoch to stop a call at once.
  - **Memory:** a `ResourceLimiter` caps `memory.grow`. It is `@_spi(Fuzzing)` in WasmKit 0.5.0.
  - **Fuel metering** is also available, for budgets counted in instructions rather than time.

## Measurements

MacBook Pro (Apple silicon), macOS 27.2, release build, the Rust plugin `plugins/hello` (25.7 KB `.wasm`):

| | |
|---|---|
| Load: parse, lazy translation, instantiate | 1.0 ms, +0.4 MB (process at 1.9 MB before) |
| First key press, with translation | 1.0 ms |
| Every later press | 0.002 ms |
| A runaway loop with a 100 ms limit | stopped after 105 ms |
| Cancelled from another thread after 50 ms | stopped after 60 ms |
| Memory cap of 16 MB | the plugin got 14 MB more, then `memory.grow` failed |
| Each extra plugin, loaded and pressed once | 0.1 MB |
| Async HTTP (example.com) | 11–352 ms, while the host kept running |
| Releasing 20 plugins | 8.2 MB → 6.7 MB (5.4 MB before loading them) |
| Peak | 8.2–9.4 MB for the whole run |

The process runs signed with Hardened Runtime (`codesign -s - --options runtime`) and needs no JIT entitlement.

## Not done yet

- **A plugin written in Swift.** It needs the Swift SDK for WebAssembly, which needs a swift.org toolchain. Xcode's can't use it. That's a large install on the developer's Mac, so it waits for an OK.
- **Notarization.** It needs a Developer ID certificate and an App Store Connect key.
- **WasmKit 0.5 needs macOS 15.** KeyCrate targets macOS 14 today.
- **Freed memory isn't all returned at once.** After releasing plugins, about half of their memory stays in the process: likely the allocator's caches. Check again under memory pressure.
