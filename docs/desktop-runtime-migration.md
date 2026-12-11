# Incremental desktop runtime migration

The current native desktop candidate uses a normal Chromium-owned window and
the existing Kestrel UI as a private extension. See
[Native Chromium release evidence](native-chromium-release.md) for its commands,
security boundary, verified Store behavior, and remaining release gates. The
Alloy and reparented-window probes below are historical implementation work;
their passes do not establish parity for the current desktop candidate.

Kestrel's installed desktop still uses Electron for its window and browser host.
Chromium is the target browser engine, but migration is now happening on the
shipping process path as well as in the thin Chromium host: packaged Kestrel
launches Agent Core as a standalone Node sidecar rather than an Electron utility
process. That removes Electron from the long-running agent/core failure domain;
it does not yet replace the desktop window or browser surface.

## Agent Core supervision boundary

`apps/core-service/src/core-supervisor.ts` no longer imports Electron or chooses
how to launch a process. Its required `processFactory` supplies the small
`CoreProcess` contract from `core-process.ts`. The supervisor retains bootstrap,
validated messages, request deadlines, browser cancellation, crash recovery and
shutdown. A future host can use it without loading Electron.

The current desktop entry point supplies `desktopCoreProcess` from
`electron-core-process.ts`. Packaged apps launch the signed Node executable at
`Contents/Resources/agent-core/node/bin/node` with the built service at
`Contents/Resources/agent-core/service/index.js`. Development retains the
existing explicit Node opt-in or Electron utility adapter so normal source
iteration stays fast. Credential filtering stays at that desktop composition
boundary. Credentials needed by Agent Core continue to arrive through protected
bootstrap IPC.

`node-core-process.ts` takes an executable, entry path and environment explicitly.
It uses Node child-process IPC with the existing binary codec. It does not choose
a runtime from PATH or inherit the supervisor's environment implicitly.

## Packaged Agent Core sidecar

`scripts/prepare-agent-core-sidecar.mjs` builds the Electron-free service,
downloads a pinned and checksummed Node 22.23.2 distribution for Apple Silicon
macOS, Windows x64, or Linux x64, and creates a symlink-free Node dependency
tree. Native SQLite and Sharp artifacts are copied from the Node-compatible
workspace installation, never from electron-builder's Electron-ABI rebuild
output. The sidecar carries Node's license and a target-specific provenance
manifest. Packaging refuses to continue if that tree is missing; verification
runs the sidecar's Node executable and checks its version, platform, and
architecture and that it reports no Electron runtime. macOS additionally checks
the executable's signature and entitlements.

Run the source-level sidecar smoke with:

```sh
corepack pnpm test:agent-core-sidecar
```

It starts the actual bundled Node runtime and service with a disposable profile,
requests a snapshot, kills the child, observes automatic recovery, and reads a
second snapshot. CI builds and runs it on native macOS, Windows, and Ubuntu
runners. The smoke asserts that the launched child command is the resource Node
executable and service entry; it does not open or mutate a person's profile.

## Reproducible non-Electron proof

With a supported Node runtime and Node-compatible native dependencies:

```sh
corepack pnpm build:core
corepack pnpm test:node-core
```

The smoke runner imports the real supervisor without mocking Electron, launches
the standalone Agent Core build with Node, opens a disposable database, requests
a validated workspace snapshot, kills the child, waits for automatic recovery, reads another
snapshot, and shuts down. It uses a temporary home and empty provider configuration;
it does not open the user's profile or require a model account.

## Standalone service

`apps/core-service` owns core bootstrap and the Node parent-port transport. Its
esbuild build bundles JavaScript dependencies, leaves native SQLite and Sharp
modules external, copies database migrations, and rejects Electron imports. The
build is independent of electron-vite and emits `apps/core-service/out/index.js`.
The Node host uses that entry with the current workspace's Node-compatible native
dependencies. This is a runnable service artifact, not a self-contained installer.

The desktop utility entry only selects its Electron parent port or Node adapter
and calls the same service bootstrap. No duplicate core implementation exists.
CI runs the Node smoke after the workspace build, before desktop packaging can
rebuild native dependencies for Electron. Packaging may change native module ABI;
restore Node-compatible native dependencies before repeating a Node smoke if needed.

Passing the Node sidecar smoke proves core bootstrap, requests and recovery work
without Electron in the same executable shape that the packaged app uses. It
does not prove a replacement browser window, credential store or renderer bridge.

## Native Chromium desktop host

`apps/native-chromium-host` is the native macOS desktop-host migration lane. It
packages the existing Kestrel renderer with a CEF Chromium browser process and
its renderer, GPU, network, and utility helpers, plus the standalone Node Agent
Core sidecar. It is not a Playwright shell or a second renderer: the full
Kestrel renderer reaches the host through a local-only CEF bridge, and user
browser tabs run as sibling native `CefBrowserView`s in the same window.

The CEF host calls Rust static libraries for HTTP/HTTPS external URL policy,
browser startup policy, profile reservation, and CEF process initialization,
message-loop control, and shutdown. The lifecycle crate keeps CEF structs opaque
and calls only pointer-based C API functions through the existing pinned CEF
wrapper archive. Profile reservation runs in Rust on Unix and Windows. Unix
enforces private owner-only directories and a nonblocking OS file lock. Windows
allows ownership by the current user, LocalSystem, or built-in Administrators,
rejects broad DACL grants, and uses a nonblocking exclusive file-range lock.
Both implementations validate the private profile
before and after acquiring the fence, then compare the parent and lock paths
with the identities held by the reservation. The fence belongs to the
canonical profile path: replacing its directory keeps the path reserved, while
replacing its parent or lock invalidates the handle. The C++ reservation class
is a small RAII adapter around that Rust handle. Linux CI tests the Unix
implementation and Windows CI tests the native Windows path. A narrow C++
adapter still translates Kestrel's C++ `CefApp` callbacks into the CEF C
callback object. The app host and its Objective-C++ window integration remain
macOS-only, so these Rust components do not establish cross-platform desktop
support.

The Rust CEF lifecycle wrapper enforces one initialization path, permits the
message loop only after successful initialization, and allows shutdown only
after initialization. Exit-code lookup is limited to initialization failure.
Windows and Ubuntu CI exercise these transitions through a C ABI fixture and
compile the static library; the fixture does not link CEF or validate either
platform's native window host.

The browser-side bridge query handler is kept in a CEF-only C++ translation
unit, separate from the Objective-C++ window host. Its URL and subscription
channel decisions still come from the Rust bridge-policy library.

The CEF helper entry now keeps sandbox setup platform-specific and small:
macOS initializes `CefScopedSandboxContext`, Windows passes CEF's scoped
sandbox-info object, and Linux passes no Windows-only sandbox pointer so CEF
uses its packaged Chromium sandbox helper. The pinned Linux/Windows portability
build compiles this helper with the shared app, bridge, window delegates, and
Rust host-entry link probe. It does not launch a Kestrel browser process or
establish a Linux/Windows Kestrel window host or installer.

A Windows x64 GNU-target compile on 2026-12-10 built the pinned CEF helper,
shared app, bridge, window delegates, and C++ host-entry probe using Zig 0.17.1
(SHA-256 `3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a`)
and the CEF 158 Windows minimal archive (SHA-256
`023833365c59078555fc083642083dfdd047213bc91f2fbf54074089bfc3e9af`). It
caught the Windows `CefMainArgs` mismatch; the helper now uses CEF's
`HINSTANCE` entry form. This cross-compile does not replace a native Windows
MSVC build, CEF link, sandbox runtime check, app launch, or installer test.
The six Rust host crates also pass `cargo check --locked --target
x86_64-pc-windows-msvc` on this Linux executor; that checks the Rust source but
does not link or run the Windows libraries.

The production host now calls a shared Rust C ABI facade for CEF lifecycle,
startup and sandbox policy, external URL checks, profile reservation, and
privileged bridge checks. The Rust facade sequences CEF loop exit, a synchronous
native cleanup callback, and CEF shutdown for both the default shell and the
native desktop compatibility host; macOS-specific cleanup remains in
Objective-C++. The facade also selects the default-shell, explicit desktop, or
legacy fixture launch path from the process arguments. The implementation
crates remain independently testable; the facade gives the C++ CEF adapter one
host-facing Rust boundary. CEF callback objects and the macOS process/window
integration are still C++ and Objective-C++, so this is an integration step
rather than a Rust app entrypoint.

The six native Rust crates share the `apps/native-chromium-host/rust` Cargo
workspace and one audited lockfile. Existing crate-level `--manifest-path`
commands remain supported for focused tests and static-library builds.

The CEF `CefBrowserViewDelegate` and `CefWindowDelegate` implementations and
the top-level `CefWindow` factory live in a CEF-only C++ translation unit. The
macOS Objective-C++ host supplies callbacks for global window state,
extension-surface layout and native `NSWindow` diagnostics. This narrows
platform glue but does not add Windows or Linux app support.

The shared persisted-extension path policy uses `std::filesystem` absolute-path
validation and manifest lookup. It accepts Windows drive and UNC path forms
alongside Unix paths. The persisted extension list and each extension manifest
are opened through UTF-8 filesystem paths. A small CMake smoke on Windows and
Linux checks these path forms, loads a manifest from a disposable UTF-8
directory, and compiles the shared viewport ABI header. These checks do not
establish a native CEF window host on either OS.

The shared Rust host entry computes the clipped browser viewport from renderer
DIPs, rejects non-finite geometry, and converts its top-left renderer bounds to
the target's native origin. Rust selects bottom-left coordinates on AppKit and
top-left coordinates on Windows and Linux, so each platform adapter uses the
same FFI without duplicating that policy. Rust tests cover target selection,
both origins, clipping, hidden/empty bounds, and invalid inputs; the C header
asserts the shared FFI layout. Each OS still needs its own CEF window host.

Use the native lane directly during development:

```sh
corepack pnpm build:native-chromium-host
corepack pnpm dev:native-chromium-host
corepack pnpm test:native-chromium-host
corepack pnpm test:native-chromium-core-relay
```

Building the native host also requires the stable Rust toolchain and Cargo for
the external URL, startup, CEF lifecycle, and profile reservation static
libraries. CI installs this toolchain before its macOS native-host checks.

The foreground launcher builds the app into `.tmp`. By default it gives it one
newly-created temporary profile, starts an ephemeral Core, and removes only
that temporary profile after the app exits. `dev:desktop:chromium` selects
`--durable`: the native browser library and Core database persist separately at
`~/Library/Application Support/Kestrel Native/Development`. The Core keeps its
database under `native-core/database/` and a 32-byte database key in a private
`native-core/database.key` file (0600, inside a 0700 directory). This is a
development storage boundary, not hardware-backed or Keychain protection.
Missing/corrupt keys fail without rotating a key or resetting existing data;
linked or non-private key files and linked database paths are rejected.
`test:native-core-durability` proves conversation restoration after normal
restart and relay crash. Core shuts down when the relay's IPC disconnects.
The native launcher never reads, copies, migrates, or writes the
installed Electron profile. Chromium defaults to mock Keychain storage and
disables background account/update paths, so native startup does not request
Keychain access or launch an authentication flow. Provider credentials use a
profile-sealed store under `{isolated-profile}/secure/` (never Electron's
Application Support path or `Kestrel Safe Storage` Keychain service). Real
macOS Keychain / Chromium Keychain is opt-in via `--kestrel-real-keychain` /
`KESTREL_USE_REAL_KEYCHAIN=1` and uses the separate service name
`Kestrel Native Safe Storage` so Electron items are never silently opened.
Remote pages receive no Kestrel bridge.

In the explicit stock-CEF test-key mode, Chromium keeps mock storage. A marked
disposable temporary profile may provision Kestrel's browser-vault key using a
development-only software envelope, because hosted smoke runners may not have
a Secure Enclave. The generated test profile is private and disposable; the
software envelope does not prove production key protection or device binding.
Creation is bounded by the disposable-profile marker, Core test-key metadata,
and `NativeLocalVault` freshness checks; release builds reject this mode.
Production profiles always require the Secure Enclave vault path.

`build:native-chromium-host` produces an ad-hoc-signed development bundle with
a separate development identity. It does not call `install:mac:dev`, replace
`/Applications/Kestrel.app`, or change the canonical desktop app. A canonical
cutover still requires a separately reviewed profile/credential compatibility
design, production signing/notarization, and proof of the remaining desktop
capabilities. Keep the Electron adapter in place until those replacement
boundaries have been exercised.

## Cross-platform Rust CEF host evaluation

The current native product candidate remains a macOS C++/Objective-C++ host.
The repository now has locked Rust crates for external URL policy, Chromium
startup policy, profile reservation, and CEF lifecycle entrypoints. The Rust
lifecycle and profile reservation crates are compiled into the macOS CEF host;
CI tests the Unix reservation on Linux and the Windows ACL/file-lock
implementation on Windows. The C++ adapter still owns CEF callback objects and
converts `CefApp` to the C API; Objective-C++ still owns macOS windows and process
integration. This moves more shared host behavior into Rust but does not yet
replace the host process or complete the Electron retirement.

The `native-host-entry` static library is built on macOS, Windows, and Linux.
Windows/Linux CI links the host facade and all five policy, lifecycle, and
profile libraries into a C++ probe, then calls the launch, viewport, URL,
startup, bridge, sandbox, profile, and CEF lifecycle entry points. Stubbed CEF
C functions let the probe verify cleanup-before-shutdown ordering without
pretending to start a browser. The same lane compiles the shared CEF app, bridge,
and Views window delegates against SHA-256-pinned vendor headers. These checks
verify the common Rust/C++ boundary but still do not build a Kestrel window host
or installer on either OS.

The shared Rust facade now owns the CEF window lifecycle state used by the
cross-platform `KestrelWindowDelegate` and the current macOS Chrome-window
wrapper. Each native window reports creation, CEF-approved close, and
destruction callbacks in order; repeated close requests are allowed while
closing, and invalid transitions fail closed. The Windows/Linux link probe
exercises the same lifecycle API used by the macOS adapters. This provides a
shared integration contract, but it does not add a Windows or Linux Kestrel
window host.

`prepare:native-chromium-runtime` now selects the pinned standard archive for
Apple Silicon macOS, Windows x64, or Linux x64, streams it through `curl`, and
checks the official size and SHA-1 together with the pinned SHA-256 before
extraction. Linux and Windows staging place the CEF `Release` and `Resources`
files beside the CMake project, matching the layout consumed by `cef-rs`;
macOS keeps its framework bundle layout. Local Linux x64 staging succeeded and
the upstream `cefsimple` target built from that staged directory with SHA-256
`4d7b03d4d5f9066dc66baecdbbcc87b039c0597843ea0670ac00fdc07797b515`. Local
Linux CEF archive SHA-256 is
`aa7b76bc8cf7f326c79ae270cc34a3c5bae480ed698f0b8e4e899e6f91a322da`.
Windows x64 staging also succeeded; its archive SHA-256 is
`8053a019ecee15f7c0bb45bdd5d9a9b2176409fec18b47ce5679181f0ef92e53`, and the
staged `libcef.dll` is PE32+ x86-64.
CI is configured to stage the pinned full runtime on native Ubuntu and Windows
runners and upload the archive manifests. This validates CEF staging and
bindings only; it does not establish a Kestrel host, window, or installer on
either OS.

The maintained [`cef-rs` bindings](https://github.com/tauri-apps/cef-rs) remain
the first candidate for a full Rust host. Their upstream target matrix lists
Linux, macOS, and Windows on both x86_64 and ARM64. The latest upstream release
observed on 2026-12-09 is `158.1.0+158.0.7`, published December 6; it matches
the refreshed standard CEF `158.0.7` / Chromium `158.0.8127.108` pin. The
upstream `cefsimple` release binary built on this Cloud machine's Debian
GNU/Linux 13 x86_64 environment against the full standard CEF archive whose
SHA-256 is pinned in `scripts/prepare-native-chromium-runtime.mjs`. Its ELF
SHA-256 is
`4d7b03d4d5f9066dc66baecdbbcc87b039c0597843ea0670ac00fdc07797b515`.
`ldd` resolves `libcef.so`, X11, ALSA, and the remaining linked system
dependencies when pointed at the staged CEF runtime. It was not launched
because this Cloud runner has no X server. The upstream sample was previously
built on Apple Silicon against CEF 156; this isolated sample evaluation did not
repeat that build with CEF 158. Separately, PR #872's Apple Silicon CI built and
ran a disposable Kestrel package using the CEF 158 runtime. These sample builds
verify bindings and build tools only: the repository still has no full Rust
Kestrel host, and no Linux Kestrel renderer, bridge, profile, or feature path
was exercised. A full Rust CEF build requires the standard package with its
CMake sources.

The custom local-vault CEF and Chromium patches are pinned to the 158 source
commits in `apps/native-chromium-host/cef-patches/manifest.json`. Their bounded
upstream source fixtures now pass `git apply --check`, including the two
updated Chromium `BrowserProcessImpl` contexts. The patched CEF framework has
not been rebuilt or runtime-verified at this pin. The official CEF index lists
CEF 158.0.7 / Chromium 158.0.8127.108 across Apple Silicon, Windows x64, and
Linux x64. Chrome Stable is 159.0.8154.58; Google's [December 8 release
note](https://chromereleases.googleblog.com/2026/12/stable-channel-update-for-desktop_01009249016.html)
reports 273 security fixes, including critical ANGLE, Dawn, WebAudio, and
ShapeDetection issues. NVD records [CVE-2026-147937](https://nvd.nist.gov/vuln/detail/CVE-2026-147937)
as a WebAudio use-after-free in Chrome versions before 159.0.8154.58, while
the pinned CEF embeds Chromium 158.0.8127.108. That indicates potential
exposure, but does not establish whether CEF backported the fix. Treat it as a
release blocker until the CEF-specific patch status is verified or the fix is
included in a reviewed rebuild. The patch refresh does not establish release
readiness; complete the per-advisory mapping and rebuild, package, and verify
the patched engine on all target platforms before shipment.

An upstream [macOS ARM64 login crash report](https://github.com/tauri-apps/cef-rs/issues/456)
describes a browser-process crash after submitting Google credentials with
CEF 150/151. The report does not establish whether CEF/Chromium or its host
integration caused the crash, and it does not show whether the pinned CEF 156
line is affected. Treat provider sign-in and credential use as explicit
end-to-end gates for every supported platform.

Keep the existing React renderer and Core protocol while evaluating the Rust
process/window lifecycle and CEF bridge. The custom local-vault CEF hooks and
their native profile, credential, and extension behavior still need
platform-specific porting and verification.

Do not base a production cutover on Tauri's CEF runtime yet: its official
[runtime guide](https://v3.tauri.app/develop/webview-runtime/) identifies the
documented Tauri 3 line as alpha. Direct CEF bindings also do not remove the
Chromium runtime or its bundle size. A Rust host alone does not establish lower
startup time, memory use, or CPU use.

Before promoting the Rust host, require:

- A real Kestrel renderer and same-window browser tabs on Windows, macOS, and
  Linux, with the existing isolated profile, extension, downloads, automation,
  credential, and shutdown contracts preserved.
- Keyboard-complete navigation, visible focus, and accurate accessible names
  and state across the migrated shell and browser controls.
- Repeatable cold-start, idle/resident-memory, and CPU measurements comparing
  the Electron app and Rust/CEF candidate on the same machines and profiles.
- A tested profile/credential transfer and rollback, signed production
  packages, and canonical-app verification before replacing the installed
  Electron app.

### Electron startup and memory reference

CI run [48472320224](https://github.com/arnavsri993/kestrel-agent/actions/runs/48472320224)
captured the 50-workflow Electron development baseline from tree
`abd726ade1116c719da46acf966eea44b9fabde8` on Windows Server 2022 x64 and
Ubuntu 24.04 x64. All 50 workflows passed on both runners. The baseline is
unpackaged Electron 43.8.1, so native comparisons still need to use matching
machines and equivalent workloads.

| Runner | First window | First usable tab | Process tree at first window | At usable tab | At benchmark end | Workflow p50 / p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Windows Server 2022 x64 | 1,828 ms | 3,897 ms | 556,228,608 B | 760,082,432 B | 734,486,528 B | 1,491 / 6,742 ms |
| Ubuntu 24.04 x64 | 3,054 ms | 3,859 ms | 898,162,688 B | 1,148,153,856 B | 1,372,557,312 B | 589 / 5,653 ms |

The Windows process tree is summed working set; Linux is summed `ps` RSS.
Summed process memory can double-count shared pages, and these two measurement
methods are not comparable across operating systems. Compare native and
Electron only within the same OS runner. The evidence archives are
`electron-browser-agent-baseline-windows-2022-1` (SHA-256
`892b1e4279a7ac342bcb077767b44ed42a3afe105590984c4399bd90047fe767`) and
`electron-browser-agent-baseline-ubuntu-24.04-1` (SHA-256
`4d74c4b9aaf7301222ff0cd7a74dac442d5eb7c936bbaff2735cc8f5942f3a6b`).

## Native extension workbench

Run `corepack pnpm dev:native-extensions` on Apple Silicon macOS to build and
open the same native CEF executable in an opt-in Chrome-style mode, starting at
`chrome://extensions/`. Chromium supplies its toolbar, extension manager,
permission dialogs, and popup windows. Enable Developer mode and use **Load
unpacked** to test a local extension, or follow the manager's Chrome Web Store
link. No Electron process is involved.

This is a compatibility workbench, not a replacement for the installed Kestrel
app. The launcher creates a disposable profile and removes it after exit,
including installed extensions, their settings, and browser sessions. It has no
Kestrel shell, Core relay, custom `kestrel:` scheme, or native message-router
bridge, including in renderer helpers. Combining the workbench flag with the
privileged renderer or ephemeral Core flags is rejected. Mock Keychain and the
existing background-networking restrictions remain enabled. Those flags are
not a network firewall: visiting the store and running extensions can make
network requests. Use test data here, not personal accounts.

`corepack pnpm test:native-extensions` builds the native artifact and checks:

- Chromium's real extension manager displays a locally loaded MV3 fixture.
- A content script sends a message to its service worker and receives a reply.
- `chrome.storage.local` retains an incremented value across page reloads.
- Extension pages render, ordinary popups survive closing their opener, and
  closing the browser exits cleanly.
- Remote pages, extension pages, and even the bundled shell file have no native
  bridge in this mode; renderer/GPU/utility processes remain sandboxed.

This smoke is part of `corepack pnpm verify` and the macOS core CI job so the
extension workbench's defining security and compatibility boundary is checked
by broad local and pull-request validation.

Screenshots are written to `.tmp/native-extension-evidence`. A just-built
artifact can be tested without rebuilding by setting `KESTREL_NATIVE_TEST_APP`
to its absolute `.app` path. The test always creates its own temporary profile
and uses a local HTTP server; it does not install a third-party extension or
require the Web Store to be online.

A manual check on 2026-09-21 opened the real Chrome Web Store and reached the
native permission dialog for uBlock Origin Lite. The dialog was canceled.
End-to-end store installation, update delivery, toolbar action popups, and broad
extension API compatibility are
**not yet verified**. Store pages also displayed a “Switch to Chrome” banner;
reaching a permission dialog alone is not evidence of complete store support.
CEF's upstream [extension management issue](https://github.com/chromiumembedded/cef/issues/3450)
documents Chrome-style management and the remaining programmatic API boundary.

The product-shell user-extension lane is available with
`--kestrel-user-extensions` plus Chromium's `--load-extension=` path. In that
mode the privileged shell uses a separate `shell-privileged` request context
while user tabs share the default Chromium profile that receives loaded
extensions. `corepack pnpm test:native-user-extensions` exercises the persisted
host-port registration, MV3 content scripts and worker messaging, storage and
extension identity across two complete app launches, `tabs.get`, scripting,
and actual declarative network request blocking. It checks bridge presence on
the shell and no content-script injection into the privileged document. It
uses a copied fixture in a path with spaces and quotes and a generated manifest
public key. The registry ID must match Chromium's real key-derived ID, and
neither launch passes `--load-extension`. This still does
not replace `/Applications/Kestrel.app`. Next: durable native-profile ownership,
`ChromiumExtensionRuntime` wiring to `BrowserExtensionManager`, store
install/update/removal tests, and the remaining browser/agent parity gates
before any canonical-app cutover.
The file registration port reports readiness as `not_checked` and rejects a
worker-start verification request: an existing startup entry alone cannot
prove live activation. The browser smoke verifies actual worker execution.

The user-extension smoke loads the real React renderer with a durable test
profile. The privileged request context registers its own bundled-resource
handler: global scheme registration alone cannot serve the app in that separate
context. The smoke checks a mounted React root and a real Core snapshot while
retaining the extension-injection and bridge-isolation checks.
The app renderer and user web tabs explicitly enable CEF's platform
accessibility tree; hidden automation views keep their separate behavior.

### Same-product and extension acceptance

The existing React interface remains the visual and workflow target. Retiring
Electron must preserve onboarding, provider sign-in, local model setup, agents,
tools and approvals, projects/files, settings, browsing, autofill, credentials,
and restart recovery. A mounted renderer and a responding Core do not establish
those complete workflows.

The expanded extension probe exposed an important product-lane limitation:
`chrome.tabs.get` returns the actual Alloy user tab, but `chrome.tabs.query`
does not enumerate it. The same query succeeds in the Chrome-style workbench.
The native host now has a bounded `--kestrel-chrome-extension-view` probe that
keeps the real React Kestrel shell as an Alloy sibling, changes the same
top-level Kestrel window to Chrome style, and gives one user BrowserView Chrome
style with Chromium's toolbar hidden. The user-extension smoke requires
`chrome.tabs.query` to find that real user page while preserving the shell's
separate request context and bridge isolation. The Chrome view must attach
before the Alloy shell, then move above the shell in native painting order;
attaching Alloy first makes CEF reject the later Chrome view. The host checks
that both views report the same actual `CefWindow`, and the smoke captures that
native window with the normal React browser layout. Its disposable profile
skips first-run UI only; it does not establish onboarding or account readiness.
After CEF's default FillLayout runs, the host restores React's reported content
bounds so the Chrome surface cannot cover the tab rail or agent sidebar. The
smoke checks the actual page viewport against those DOM bounds before capture.
The flag is rejected unless
`--kestrel-user-extensions` is also present. It is not enabled by the normal
product launcher and does not touch the installed app or an existing profile.

The older `--kestrel-chrome-extension-view` probe still cannot claim full Chrome
extension support. Do not patch extension JavaScript to fake missing APIs. CEF
allows only one Chrome-style BrowserView in a Chrome-style window, so additional
BrowserViews in that probe stay Alloy. A product cutover
needs a deliberate mapping between Kestrel's React tab rail and Chromium's
single Chrome-style browser surface, plus extension action/popup integration,
before this probe can become the default.
CEF's [runtime-style contract](https://github.com/chromiumembedded/cef/blob/708dc14/include/internal/cef_types_runtime.h)
allows only one Chrome-style BrowserView per Chrome-style window, so switching
each existing sibling Alloy view to Chrome style is not a valid repair.

The opt-in `--kestrel-chrome-tab-model` lane now uses a non-Views, normal Chrome
window and its real TabStripModel. The existing Kestrel React renderer runs as
an Alloy native child in a separate request context in that same NSWindow.
Native browser IDs map to Kestrel's tab rail; real Chrome commands create user
tabs, and extension-created tabs are observed through normal CEF callbacks.
There are no extension JavaScript API shims. A clipped native viewport and
deferred AppKit resize notifications keep Chrome's content and controls inside
React's reported browser bounds, clear of the agent pane.

Run `corepack pnpm test:native-chrome-tab-model` against an explicit candidate
with `KESTREL_NATIVE_TEST_APP=/absolute/path/to/Kestrel.app`. It proves both
Kestrel-created and extension-created tabs share the same Chrome window,
background creation preserves selection, extension updates/removal reach the
React tab model, last-tab close retains Kestrel Home, and an actual
`chrome.action.openPopup` target renders without the privileged bridge. The
native Chrome toolbar remains visible inside the browser region in this
experimental lane. It is not enabled by the canonical launcher. Isolated
automation still uses the older Views path and is not migrated in this mode.

`test:native-user-extensions` writes the observed subset and remaining gaps to
`.tmp/native-user-extension-evidence/compatibility.json`, bound to the tested
executable's SHA-256. `corepack pnpm test:native-extension-parity` runs the same
checks with the normal Chrome tab model and exits nonzero until every required
extension acceptance item has evidence. The normal Chrome tab model derives
tab ownership from actual create/update/remove behavior; the older Views probe
still reports failed tab ownership. Loading an unpacked fixture does not
establish arbitrary Store compatibility.

The live Store canary now covers one bounded install case. On the disposable
test-key profile, the native UI downloaded and verified the official Google
Translate MV3 package (version 2.0.18), showed its declared access and
compatibility review, and installed it only after approval. The smoke verified
that its worker had no Kestrel bridge and that extension storage survived
disable/re-enable, reload and restart before uninstall. The package reported
partial support: context menus, the extension action, `activeTab`, and other
declared APIs remain unverified or unsupported. This canary is not general
Chrome Web Store compatibility or production-vault evidence.

The visible **Check updates** flow fetched the current Store package and
reported version 2.0.18 as up to date. It did not exercise a version-changing
update. Background extension updates remain disabled by
`--disable-background-networking`; see Chromium's
[background-update check](https://chromium.googlesource.com/chromium/src/+/refs/tags/152.0.7977.83/chrome/browser/extensions/chrome_extensions_browser_client.cc#599).
A separate disposable-profile probe for the JSON Formatter listing received an
empty HTTP 204 response from the Store and did not install. Store update
transition, background updates and the remaining supported-API matrix are
still release blockers.

The retirement gate requires an explicit app candidate and runs strict extension
acceptance against that candidate. Setting `KESTREL_ACCEPT_ELECTRON_RETIREMENT=1`
cannot override a missing or failing extension check. Canonical installation
still requires signing/notarization and the remaining same-product workflow
evidence; the installed app stays in place while any required parity is missing.

## Next boundaries

Current native-host progress toward cutover:

- `--kestrel-user-extensions` keeps the privileged shell extension-free while
  user tabs share Chromium's default profile for `--load-extension`
- `ChromiumExtensionRuntime` + file host port persist verified unpack paths for
  startup loading (CEF 152 has no programmatic LoadExtension API)
- `--kestrel-durable-profile` opts into persistent session cookies on the
  isolated user-browser context and writes
  `{isolated-profile}/browser-library.json` for bookmarks, history, downloads,
  and site permissions (never the Electron Application Support profile)
- Bridge commands `browser-toggle-bookmark`, `browser-remove-bookmark`,
  `browser-clear-history`, `browser-set-site-permission`,
  `browser-clear-site-permission`, and `browser-clear-data` mutate that library
- `corepack pnpm test:native-durable-browser-library` proves seed → restart restore
- CEF `DownloadHandler` captures live HTTP(S) attachments into
  `{isolated-profile}/downloads/` and durable library metadata;
  `browser-cancel-download` cancels in-flight items
- `corepack pnpm test:native-download-capture` proves live capture + restart
- Native Core relay forwards `browser-backend-request` to CEF instead of
  fail-closing; host owns `visible-tabs` / `visible-create` /
  `visible-navigate` / `visible-select` / `visible-close` /
  `visible-history` / `visible-downloads` / `visible-context`
- `corepack pnpm test:native-browser-backend` proves relay→CEF visible-tab
  automation
- Isolated automation sessions use hidden Alloy BrowserViews with a fresh
  in-memory request context for each session. User-tab cookies/localStorage
  and other sessions' storage remain separate. Context initialization waits
  for CEF's callback and rejects shared storage; a hidden view alone is not
  treated as isolation. Sessions enforce an origin allowlist and answer `create` /
  `navigate` / `snapshot` / `act` / `close` (async navigate completes on the
  target load; snapshot/act use CEF DevTools `Runtime.evaluate` with fixed
  host scripts and `data-kestrel-ref` targets)
- `corepack pnpm test:native-isolated-automation` proves
  create→navigate→viewport→upload→snapshot→act(click)→screenshot→close through
  the Core relay, plus cookie/localStorage separation from a user tab and
  another automation session on the same HTTP origin
- `visible-context` captures bounded visible text, headings, safe links,
  selected text, form descriptions and viewport metadata through CEF. It
  excludes field contents, labels sensitive controls generically and rejects
  a changed page. Core independently validates the shared page-context schema
  and redacts sensitive text and URL query/fragment values before model use
- Profile-sealed credential bootstrap answers `credential-list` /
  `credential-set` / `credential-remove` without Keychain prompts;
  `corepack pnpm test:native-credential-bootstrap` proves set→has→remove
- HTTP(S) `window.open` popups are adopted as sibling Alloy user tabs
- `corepack pnpm package:mac:native` packages the CEF host;
  `install:mac:native` replaces the same canonical `/Applications/Kestrel.app`
  only with explicit retirement acceptance and passing live signing checks.
  It refuses an unsigned/unaccepted cutover without creating a second app
- `test:packaged-native:arm64` uses the selected package directly; the host
  smoke and relay smoke honor `KESTREL_NATIVE_TEST_APP` instead of rebuilding
  an unrelated source artifact

`pnpm-workspace.yaml` `auditConfig.ignoreGhsas` ignores `GHSA-hp3w-g68c-fv3c`
(`sprintf-js` via `electron-builder`) until Electron packaging is removed: no
`>=1.1.4` release exists on npm yet.

## Electron → native profile transfer design

Native Chromium must never silently open, merge, or overwrite the Electron
Application Support profile. Transfer is an explicit, bounded product step:

1. **Dry-run first.** A plan lists categories (settings JSON that is
   non-secret, bookmarks/history/downloads from `browser-library.json` if
   present, instruction files such as `AGENTS.md`, agent/skill trees) with
   source and target paths, checksums, and conflict status. Nothing is written
   until the person approves apply.
2. **No credential copy by default.** Keychain items, OAuth tokens, cookies,
   provider login caches, and the encrypted desktop database stay on the
   source profile. Re-auth or a future dedicated Keychain migration path is
   required; raw-copying encrypted DB + Keychain into another profile is
   rejected.
3. **No overwrite by default.** Conflicts skip unless the person opts into
   overwrite for that category. Sources are preserved; apply is reversible via
   a recoverable backup of the target before mutation.
4. **Containment.** Reject symlinks, binaries, oversized files, and paths that
   escape the declared source/target roots. Changed checksums abort apply.
5. **Separate development profile until cutover.** Shipping default remains
   Electron. Native development uses its explicit isolated profile root.
   Canonical Dock replacement (`KESTREL_INSTALL_NATIVE_CANONICAL=1`) is gated
   on retirement acceptance with live evidence — not on transfer design alone.

Until a tested Kestrel-to-Kestrel restore CLI exists for the Chromium durable
profile, operators keep both profiles untouched and use the supported
reference-product migration CLI only for OpenClaw/Hermes/Codex/Claude Code
imports into an isolated target.

### Developer ID signing + notarization (native Chromium)

Ad-hoc `package:mac:native` is enough for local smokes. Canonical Dock cutover requires a release-signed,
notarized package:

```sh
# Requires a Developer ID Application identity in the keychain.
export KESTREL_NATIVE_CODESIGN_IDENTITY="Developer ID Application: Example Inc (TEAMID)"

# Optional readiness check (identity + notary credentials only):
corepack pnpm check:native-signing -- --readiness

corepack pnpm package:mac:native:release

# Notary credentials: NOTARYTOOL_PROFILE / KESTREL_NOTARY_PROFILE, or
# APPLE_ID + APPLE_APP_SPECIFIC_PASSWORD + APPLE_TEAM_ID
corepack pnpm notarize:mac:native

# Full evidence gate (codesign + stapler + spctl):
corepack pnpm check:native-signing
```

Until `check:native-signing` exits 0 against
`release/native-mac-arm64/Kestrel.app`, Electron packaging remains required and
`KESTREL_INSTALL_NATIVE_CANONICAL=1` must not be used for Dock replacement.

`install:desktop-runtime` keeps Electron as its default. For an accepted native
cutover, first build and validate the candidate with the native packaging
commands above, then pass that exact existing `.app` to the installer:

```sh
KESTREL_DESKTOP_RUNTIME=chromium KESTREL_INSTALL_NATIVE_CANONICAL=1 \
  corepack pnpm install:desktop-runtime /absolute/path/to/Kestrel.app
```

The wrapper does not rebuild the candidate, so the signed package and the
retirement evidence remain bound to the same app digest. Native build options
belong on `package:mac:native`; the installer accepts only one candidate path.

Still required before retiring Electron:

- Real Keychain path on a Developer ID–signed durable build (no ad-hoc prompt
  spam); profile-sealed bootstrap is proven for development/cutover
- Remaining desktop command surface beyond isolated
  act/screenshot/viewport/upload and visible snapshot/act/screenshot
  (autofill parity and related tools) on CEF
- Candidate-bound whole-desktop computer-use acceptance: one human-approved
  fixture click, a fresh post-action image delivered to the local model,
  encrypted screenshot persistence, fail-closed opt-out, restart and cleanup.
  The automated three-start default-off receipt does not satisfy this gate.
- Production Developer ID signing + notarization (`check:native-signing`)
- Retargeted desktop smokes against the native binary on a durable profile
- Live acceptance of the profile transfer design above on a real dual-profile
  dry-run/apply (not silent merge)

## Chromium preview host

`apps/chromium-host` launches sandboxed Chromium through Playwright and the shared
Node core, without Electron. Run:

```sh
corepack pnpm exec playwright install chromium
corepack pnpm dev:chromium
```

The preview has conversations, provider/model selection, cancellation, and real
web tabs. It uses a temporary database and Chromium context; closing its Kestrel
tab deletes the preview data. It never imports the installed desktop profile,
Keychain, or provider login caches. Supported provider environment variables are
explicitly selected in `src/index.ts`; do not enter secrets in chat. With no
provider configured, the shell and web tabs work and Send is disabled.

The conversation bridge is scoped to the local main frame of the original shell
page, with an explicit command allowlist. Remote web pages receive no binding.
The model receives no tools; tools, approvals, browser context, durable profiles,
secure credential setup, download management and native app packaging still need
migration. This is a development preview, not a second installed Kestrel app.

`corepack pnpm test:chromium-host` runs real Chromium and Agent Core against a
local model fixture. It verifies conversation replies, reload, cancellation,
web navigation, bridge rejection, draft isolation and narrow layout. Set
`KESTREL_CHROMIUM_HEADED=1` to run the same checks visibly. Fixture responses
prove integration, not a live provider login or model-quality claim.

The Chromium tab manager owns both explicitly opened tabs and page-created
popups (`target=_blank` / `window.open`). Context page events register each page
once, excluding the privileged shell; navigation and close events refresh the
sidebar. A shared 16-tab limit also applies to popups, and excess pages close.
Closing a tab releases capacity. Remote pages and their popups never receive the
shell binding. Browser history and document navigation remain Chromium-owned.
