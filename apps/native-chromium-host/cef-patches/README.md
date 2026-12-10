# Pinned Kestrel local-vault CEF source extension

This is a source patch set with focused object compilation verified locally;
the full framework build remains unfinished. It is not a usable CEF binary or a
verified replacement for the installed app. `manifest.json` pins CEF
`89004482e7003e635a6178275ac8c294c1512103` and Chromium
`5ff9b21a37fbc784561076fb23670ae4694bb605` (tag `158.0.8127.108`), records patch
SHA256 digests, and records the exact original-file SHA256 values used to check
application. Seven bounded original files are needed for the apply fixture.

## Chromium security freshness check (2026-12-10)

The official CEF build index lists CEF `158.0.7+g8900448` with Chromium
`158.0.8127.108` for macOS arm64, Windows x64, and Linux x64. Google promoted
Chrome `159.0.8154.58` to Stable on 2026-12-08 and its release note reports 273
security fixes. The CEF engine is one milestone behind Chrome Stable. The
available public CEF stable index has no CEF 159 build, and this check does not
map every Chrome 159 fix to the CEF 158 branch. Recheck this pin before shipment
and complete that advisory mapping; the custom framework still needs a full
rebuild and runtime verification.

CI runs `corepack pnpm check:native-cef-freshness` against the official index
for all three release targets and fails if any target publishes a newer stable
CEF package. This guards against a stale pin; it does not replace the per-advisory
Chrome security review or verify the custom vault patches in a rebuilt framework.

Sources: [CEF build index](https://cef-builds.spotifycdn.com/index.json),
[Chrome 159 stable release note](https://chromereleases.googleblog.com/2026/12/stable-channel-update-for-desktop_01009249016.html).

## API and startup boundary

The custom macOS framework exports a hand-written C ABI in
`include/cef_kestrel_vault.h`, included in the CEF distribution through
`cef_paths2.gypi`:

```c
unsigned int cef_kestrel_vault_api_version(void);  /* must return 1 */
int cef_kestrel_vault_configure(uint8_t* browser_key, size_t browser_key_size);
```

The host must find both exported symbols in its loaded, trusted framework and
require API version 1 before opening the browser profile or calling
`CefInitialize`. Stock CEF has no such API and is unsupported. No fallback to
Keychain, a mock Keychain, a basic password store, or a static key is authorized.
These are direct C exports, not generated `cef_app_capi.h` methods: there are no
changes to generated CEF structures, the stock API hash, or C++ wrapper layout.
Full framework compilation, exported-symbol inspection and an actual C/C++ consumer link remain
required before this extension's ABI can be called build-supported.

The capability function returns zero for debug or always-DCHECK framework builds
whose public reference-count object layout differs from the release host and
wrapper. Use explicit `dcheck_always_on=false` with `is_debug=false`; Chromium
currently enables always-DCHECK in non-official builds unless overridden. The
host rejects a zero capability version before vault access. This guard does not
replace the required actual framework/consumer startup test.


On the browser main thread, unlock the host vault and derive a distinct 32-byte
browser key using the host's versioned HKDF context. Copy it into a separate,
writable 32-byte buffer and call configure once before `CefInitialize`. The
function copies the accepted key and securely zeros that caller buffer on
success or rejection (for a non-null exactly-32-byte input). Clear the host
buffer as well. Never pass the master secret, send the key through argv/env,
write it to a sidecar, or provide it to helpers or renderer/JavaScript code.

A main executable using `CefExecuteProcess` must wait for its `-1` browser return
before deriving a key; a normal macOS separate-helper executable layout need
not call it in the main host. Configure rejects a known subprocess commandline;
`CefInitialize` independently rejects `--type` arguments and an absent/late key
before constructing `CefContext` or normalizing/accessing cache/profile paths.

The Chromium patch registers `KestrelVaultKeyProvider` as the **sole** provider
in Kestrel mode, replacing `KeychainKeyProvider` rather than appending a fallback.
The provider uses the distinct `v99` prefix and Chromium's AES-256-GCM Encryptor;
it securely erases its configuration staging copy after constructing the
Encryptor key. Only the derived key enters Chromium's normal private Encryptor
Mojo distribution to its network service. If the provider cannot supply a key,
it reports `kTemporarilyUnavailable`, never `kPermanentlyUnavailable` (which
Chromium consumers may interpret as permission to discard ciphertext).

This is a fresh, vault-bound browser-profile format. It does not decrypt or
migrate legacy `v10`/system-Keychain profiles. The host must enforce its fresh
profile/format/key-binding guard and preserve existing user profiles. No import,
master-key rotation, crash-memory erasure guarantee, or legacy conversion is
implemented by these patches.

## Bounded verification and source preparation

```bash
# At most 300 KB of pinned primary-source files; disposable .tmp fixture only.
node scripts/prepare-native-vault-cef.mjs --verify-upstream-patches
KESTREL_VERIFY_UPSTREAM_PATCHES=1 corepack pnpm exec vitest run scripts/prepare-native-vault-cef.test.mjs

# A separately provisioned full Chromium src checkout with CEF at src/cef.
# Default is read-only preflight. No checkout/download/build is performed.
node scripts/prepare-native-vault-cef.mjs --chromium-source /absolute/path/to/src
# Apply only after that preflight passes:
node scripts/prepare-native-vault-cef.mjs --chromium-source /absolute/path/to/src --apply
```

Source preflight requires exact Git HEAD pins, distinct Git roots, unchanged
upstream patch targets, no pre-existing new target files, `git apply --check`,
**at least 150 GiB free**, macOS arm64, full Xcode with a macOS SDK, and
`git`, `python3`, `gclient`, `gn`, `autoninja`, `clang`, and an executable Metal
compiler (`xcrun metal --version`, not just a `--find` stub). CEF must have full
history, its upstream `origin/master` reference, and an actual upstream version
formatter result matching the pinned version. A full-history single-branch clone
without `origin/master` can silently report patch version zero; fetching that
reference preserves HEAD and lets CEF compute its real release version. Do not
manually relabel headers or relax the runtime version check. It refuses mismatched
or already CEF-modified target files; it does not reset/overwrite them. If normal
CEF patching changes these same targets, preparation must stop for an explicit
source integration review. Successful apply writes a source-only receipt with
pins and digests, and rolls back its own patches if applying fails. The script
never builds, signs, installs, launches, prompts for Keychain access, or changes
the user's installed app/profile. A machine with about 55 GB free cannot pass
this build preflight and must not attempt a full source checkout/build.

Remaining evidence requires a sufficiently provisioned build machine: compile
the trusted pinned engine through CEF's normal build/distribution process,
verify both actual framework exports, test the startup guard and key lifecycle,
then test restart/cookies/credentials/GCM tamper behavior on a generated fresh
profile. Focused source-object compilation does not establish a finished
framework build, runtime behavior, signing identity or real-profile acceptance.
