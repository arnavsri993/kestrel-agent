# Native Chromium release evidence

The native candidate gives Chromium ownership of the window, tab strip,
navigation, extension lifecycle, and Chrome Web Store permission sheets. It
loads the existing React Kestrel Home, Settings, sidebar, and conversation UI
from a private first-party MV3 extension. The agent companion uses Chromium's
side panel. There is no AppKit window reparenting, clipped duplicate shell, or
Electron process in this path.

## Exact-head packaged native checkpoint — 2026-12-11

At head `3bdc7dfa4b965c5f03bbf9ef8652858251119fd6`, CI run
[48851778037](https://github.com/arnavsri993/kestrel-agent/actions/runs/48851778037)
passed the macOS native renderer/Core, durable restart, isolated browsing,
Store install/toggle/restart, reviewed history transfer, packaged autofill,
approval-gated browser action, and Electron-free bundle checks. Rust CEF
components passed on Windows and Ubuntu. CodeQL run
[48851777967](https://github.com/arnavsri993/kestrel-agent/actions/runs/48851777967)
passed JavaScript/TypeScript, C++, and Rust analysis. The CEF security-currency
job failed, and the separate packaged desktop regression job was still queued
when these results were checked.

The disposable Apple Silicon candidate bundle SHA-256 was
`844d43834f154673957c50f04b9c9bbc5d10c31c8678ba997751a2fbed56ce95`; its
executable SHA-256 was
`1d06eb2e1feac2ff7f1de6b3cfbceaaa5c4563c6abf6746d8a2fd237fc50f10c`. Its
packaged browser action opened and selected one loopback fixture page after a
visible one-time approval. The provider was a deterministic test fixture, so
this does not verify a real configured model. The receipt measured 1,304 ms to
the first window and 8,639 ms to the first usable tab, with process-tree RSS of
1,108,082,688 bytes and 1,536,393,216 bytes at those points. The Linux and
Windows Electron baseline artifacts from this run cannot be compared with this
macOS native measurement; neither platform has a packaged Kestrel window yet.

The candidate was not installed over `/Applications/Kestrel.app`. No Windows
or Linux Kestrel package, real-model workflow, signed upgrade or rollback, or
canonical Mac cutover was verified. No user profile, credential, or provider
login was accessed or changed.

## Chromium security currency — 2026-12-10

The [official CEF build index](https://cef-builds.spotifycdn.com/index.json)
currently lists CEF `158.0.7` / Chromium
`158.0.8127.108` as the latest stable package for macOS arm64, Windows x64 and
Linux x64. Google's [December 8 desktop Stable update](https://chromereleases.googleblog.com/2026/12/stable-channel-update-for-desktop_01009249016.html)
promoted Chrome `159.0.8154.58` on Linux and `159.0.8154.59` on Windows and
macOS. Its release notes report 273 security fixes, including 6 Critical and
100 High CVE entries, among them Critical CVE-2026-147933 (ANGLE buffer
overflow) and High CVE-2026-147961 (Autofill incorrect authorization).

`corepack pnpm check:native-cef-freshness` compares the pinned CEF Chromium
version with those desktop Stable versions and fails closed while it lags. A
Developer ID release build applies the same check to its reviewed CEF runtime.
This is a release blocker: the official CEF package is behind the current
Chromium security release, and the CEF index does not provide an advisory
backport map. Refresh the CEF runtime and repeat the advisory, sandbox, and
packaged-app checks before shipping. This check does not upgrade an installed
app or touch a profile.

## Cross-platform verification — 2026-12-11

At exact head `a9f21d1`, CI run
[48694402850](https://github.com/arnavsri993/kestrel-agent/actions/runs/48694402850)
passed native renderer/Core browsing, Store install/toggle/restart, the approved
action in the packaged native UI, and packaged autofill. The only failed job is
the CEF security-currency gate above. The same run passed Rust native Chromium
component jobs on Windows x64 and Ubuntu x64, including the CEF wrapper build
and cross-platform CEF/Rust host-boundary probes.

On the Linux x64 cloud workspace, `corepack pnpm test:native-cef-portability`
passed and `corepack pnpm build:native-chromium-wrapper` built the official
CEF C++ wrapper. The verified Linux archive was CEF
`158.0.7+g8900448+chromium-158.0.8127.108`, SHA256
`aa7b76bc8cf7f326c79ae270cc34a3c5bae480ed698f0b8e4e899e6f91a322da`.
These checks cover the shared CEF/Rust boundary and CEF wrapper only; they do
not build or launch a Kestrel Linux window or installer. The current CEF index
has no CEF 159 package for macOS arm64, Windows x64, or Linux x64, so the
security release gate remains blocked.

## Current Store and app status — 2026-12-05

The official [uBlock Origin Lite listing](https://chromewebstore.google.com/detail/ublock-origin-lite/ddkjiahejlhfcafbddmgiahcphecmpfh) reports version `2026.1127.1828`, updated December 1. The older retained generated Store checkpoints no longer have their temporary profile directories, so they cannot be resumed for a version-upgrade check.

A fresh disposable native candidate using CEF `156.0.15+gcf671c0+chromium-156.0.8078.80` (framework SHA256 `4c6ddd65520cb38bca9f755d329e76cfab5bd2553b3cd4e9e1b68a33393f8e98`) passed ten generated production-vault desktop smoke phases and exited cleanly. The Chrome Web Store then displayed “Item not available” and required sign-in before installation could begin. No Store extension was installed and no update query ran, so this is not Store parity or upgrade acceptance. The failed-run receipt is retained in `.tmp/native-store-current-dec04/`; its generated isolated profile remains at `/private/var/folders/l5/d0z3k_ys6k1438bnft2gqy880000gn/T/kestrel-chromium-desktop-canary-1RElQx`.

The native Browser Settings extension section now offers a Kestrel-managed review and install flow. Kestrel fetches a signed package from the public Chrome Web Store update endpoint and presents declared access and compatibility in the existing approval dialog; the Store page itself still asks for sign-in. A read-only endpoint check returned the official JSON Formatter CRX3 package, and its header and manifest were inspected. This does not prove an in-app install.

The rebuilt candidate at `.tmp/native-chromium-store-flow-current-dec04/Kestrel.app` is bound to candidate digest `efa7fbb276d9030c986553bfbea619ffa2835e3ed51c159fb9c27aad42acfa00`. Its fresh generated-vault smoke completed nine phases, then stopped before Store review because the executable-launched window stayed behind ChatGPT (`activation=0`, `windowFocused=false`). The run is retained in `.tmp/native-store-flow-native-settings-dec05-retry/`; its isolated profile remains at `/private/var/folders/l5/d0z3k_ys6k1438bnft2gqy880000gn/T/kestrel-chromium-desktop-canary-TlFqkT`. This host has no Developer ID signing identity, so visible native Store acceptance remains unverified.

The canonical `/Applications/Kestrel.app` remains the existing Electron installation. It and its profile were not used or changed during this candidate run.

## Cached source-host export, 2026-11-14

An updated packaged Apple Silicon source host exposes **Kestrel → Prepare
Chromium Data Transfer…**, also available from its tray. This operation borrows
only an already-resolved broker key; a cold or in-flight unlock is refused
before a picker opens. It never requests another source unlock, reads a
Keychain password item, or writes the source key to disk. It cannot add this
interface to an older running binary; updating/restarting that older source and
unlocking its existing protected profile remains a separate boundary.

The host fences new work, requires a clean Core stop, creates a separate private
destination, and displays bounded counts before copying. A signed one-shot
helper creates a fresh Secure Enclave vault at its final path. Only its private
inherited socket carries the new derived key. Existing roots are refused; the
helper cannot unwrap a chosen existing vault. The packaged transfer worker
authenticates the source, approved plan, destination and project handoff before
publishing the native profile descriptor and ownership lock. The source then
resumes using its retained supervisor configuration. An uncertain worker exit
keeps it stopped and requires restart. Quit cancels preparation without resuming
Core. Quit also interrupts a non-cooperative picker/review promise, expedites
the existing maintenance stop, and waits for export cleanup. The provisioner
owns a separate process group; cancellation terminates and confirms both it and
its isolated crypto descendant before returning. A released group identifier
is never signalled after the potentially long review.

This copies supported conversations, memory, task history and project details.
Credentials and browser data are excluded, and imported project paths remain
pending reconnection rather than becoming folder grants. The copy is bound to
its original path on this Mac. Preparing it neither selects a profile nor
replaces the installed app; native transfer/selection is a separate action.

The focused supervisor, broker, host, worker, client and native protocol suites
pass **93 tests**, including a real signed process-group fixture whose parent
and descendant both ignore TERM. `scripts/smoke-native-source-export.mjs` also passed all six
phases using an actual live packaged Core, cached runtime-only generated source
key, signed production Secure Enclave provisioner and packaged transfer worker.
Chooser and consent replies were simulated in this canary. The source resumed
after preview cancellation and successful export, original messages were read
back, no additional provider/protection call occurred, and no file-backed key
was created. The receipt is `.tmp/native-source-export-final/receipt.json`,
bound before/after to native bundle
`45bfbaacf3e6bbefb672ed109aaa141cc8daf290168d78979152c94e1b28b39c`.
This is generated-profile protocol evidence. Native-dialog acceptance on a
separate updated source package is recorded below; real protected-profile
migration, signing/notarization and canonical cutover remain outstanding.

### Packaged source dialogs and dependency collection, 2026-11-15

Launching the source package's actual window exposed a missing ARM64 Sharp
optional dependency. The earlier protocol canary used the separately packaged
Core and did not establish source-window startup. The standalone builder had
selected npm for the desktop package; pinning its `packageManager` to the
workspace's `pnpm@11.15.1` makes the collector include the platform package and
native module. The rebuilt ASAR contains both, and the normal packaged window
and Core start successfully.

The export items now refresh after the last IPC request or external intake
finishes and when their menus open. External-intake delivery also participates
in the availability check; the export host still independently checks admission.
The initial disabled menu observed in the generated fixture was correct: that
agent was waiting for approval. The test explicitly paused it through the
first-party request API before exercising the available export action.

The actual native application menu, folder chooser and count review passed all
five phases in `.tmp/native-source-export-menu-fixed-ui/receipt.json`, bound to
unchanged source bundle
`ad3b2501c697b052ec625e4710148d18d15dee1b8ae18a64c30f512c6f576a9d`:
packaged startup with a generated conversation; chooser cancellation without
output; count-review cancellation with source readback and no published native
profile; consented production-vault export with original source readback; and
Quit from the application menu while the chooser remained open. Quit returned
exit 0, left no late output folder and stopped every owned bundle process.
Keyboard Quit attempts did not produce that exit and are not counted as proof.

The source uses explicit test-only protection in a private generated profile;
the destination uses the signed production Secure Enclave provisioner. No real
source unlock, native destination selection, installed-app refresh or canonical
cutover is claimed. The original startup-failure receipts remain preserved.
Desktop Node typechecking, 34 focused host/worker/client tests, the desktop
build, packaging and the migration/preload/file-icon guards passed.

## Managed local Core acceptance, 2026-11-15

`scripts/smoke-native-managed-core.mjs` now exercises the actual native app's
production vault, first-party setup request, provider host and Core together.
This differs from the older standalone manager and generated host-key tests.
On unchanged custom-engine bundle `45bfbaac…`, all six phases pass: fresh
production profile; guarded runtime/model download and Core route commit; a
real local assistant reply with tools denied; clean server/runner shutdown and
encrypted response inspection; same-profile native restart with the restored
route and decrypted reply; and a second clean shutdown with unchanged vault
and bundle hashes. The real server reports pinned Ollama `0.32.1`; the installed
Qwen3 0.6B model digest matches the official registry manifest before and after
restart. The generated profile and its downloaded runtime/model are removed
only after successful shutdown and absence checks.

Receipt: `.tmp/native-managed-core-production-pinned/receipt.json`. The first
attempt's failed receipt remains in `.tmp/native-managed-core-production-first/`:
it obtained a real reply and clean parent exit, then checked complete bundle
absence before Chromium's cleanup helper exited. The canary now waits within a
fixed deadline for full process absence. A clone-inventory `ENOENT` is retried
only inside the trusted signing-clone namespace, using the full strict preflight.
No production permission or identity guard was relaxed.

This is protocol-level native acceptance. It does not verify setup controls on
screen, every model, agent tool execution, an existing external service, a real
profile or canonical cutover. The default-port preflight and ownership monitor
cannot atomically exclude another actor starting a listener concurrently.
The command requires explicit download and production-vault fixture opt-ins:

```bash
KESTREL_TEST_NATIVE_LOCAL_VAULT=1 \
KESTREL_TEST_REAL_MANAGED_RUNTIME=1 \
KESTREL_NATIVE_TEST_APP=/absolute/path/to/disposable/Kestrel.app \
KESTREL_NATIVE_MANAGED_CORE_EVIDENCE=/absolute/path/to/fresh/evidence \
  node scripts/smoke-native-managed-core.mjs
```

## Unlocked native browser acceptance, 2026-11-15

The same custom-engine bundle `45bfbaac…` passed all **16** modern-browser
phases with production-vault fixture storage after the desktop was unlocked.
This includes actual Home/Settings, Core tab tools and approvals, private-field
isolation, isolated browsing/downloads, Core crash recovery, durable readback
and three clean exit-0 stops. The complete bundle hash matches before/after.
Receipt: `.tmp/native-source-export-modern-browser-unlocked/receipt.json`.
The earlier eight-phase locked-desktop failure remains unchanged in
`.tmp/native-source-export-modern-browser/receipt.json`. This run did not
request the Chrome Web Store flow and does not establish Store upgrade parity,
real-profile migration or installed-app acceptance.

A separate window-lifecycle run passed **12** phases on that same bundle,
including an actual native last-window close and reopen. The same three Core
processes and saved conversation remain live, and exactly one restored Home is
observed. It records three clean stops and unchanged complete bundle hashes in
`.tmp/native-window-lifecycle-current-unlocked/receipt.json`.

### Current-bundle official Store acceptance

`.tmp/native-source-export-current-store/receipt.json` records **18 passed
phases**, with two aggregate extension-parity phases still false solely because
no published version upgrade occurred. Official JSON Formatter `0.10.2` and
uBlock Origin Lite `2026.1110.1816` were installed through their actual native
permission sheets. Extension-created tabs, the isolated native action popup,
Chrome manager disable/re-enable with actual injection stopping/restoring, and
functional persistence after full restart all pass. All three stops are clean;
the complete `45bfbaac…` bundle hash remains unchanged.

The official update callback returns `no_update`. This confirms a successful
update query and current installed version, without proving an upgrade. The
strict Store parity gate remains incomplete. The run recorded a normal-install
generated production-vault checkpoint in
`.tmp/native-source-export-current-store/store-update-checkpoint.json`. On
November 15, its temporary profile was missing. The checkpoint and receipt are
preserved, but they are not a live fixture for a later upgrade.

### Exact candidate Store rerun, 2026-11-17

The strict Store canary was rerun against the unchanged native candidate bundle
`fb8e74b49ad6f031d616f5a72e64eb28dc42465be789b71765e20d6e658a07fd` using a
fresh generated production-vault profile. The current Chrome Web Store installed
JSON Formatter `0.10.2` and uBlock Origin Lite `2026.1116.1650`. Store install,
extension-created tab ownership in Kestrel's real Chromium window, the isolated
uBlock action popup, manager disable/re-enable, and persistence after full
restart all passed. The corrected probe obtains the first-party browser frame's
window ID through `chrome.windows.getCurrent()`; that frame is a BrowserView,
so `chrome.tabs.getCurrent()` does not identify it.

The official update check returned `no_update` and confirmed the installed
version; no published Store version transition was available to test. The strict
parity gate therefore remains incomplete. The receipt is
`.tmp/native-store-parity-61cb-windowid-fix/receipt.json`; it records all three
owned process stops as exit 0 and confirms the exact candidate was absent after
cleanup. Its generated profile was retained because the required version
transition was not observed. The canonical `/Applications/Kestrel.app` and its
profile were not used or changed.

### Transfer observer correction

The first unlocked production-vault transfer run reached both native completion
dialogs and verified the first transfer across restart, then failed at the
second transfer's readback because its retained Playwright Page had closed. All
ten owned starts/stops were clean; its six passed phases, unchanged bundle and
recorded generated-profile paths remain in
`.tmp/native-vault-transfer-current-unlocked/receipt.json`. It is not a full
transfer/rollback pass. Those temporary folders were also missing on November
15. The cause of the earlier window closures is not established.

The canary now selects the exact owner-profile-derived first-party extension
URL at startup and reacquires a unique live Home before post-apply read-only
inspection. One bounded observer reconnect is allowed only when that exact
target exists but is unattached. It records the owned PID, target ID and observer
page/reconnection events; observer page closure is not mislabeled as proof of
physical target destruction. Missing or ambiguous targets still fail. Apply
and other mutations are never replayed, and no production guard changed.

The fresh exact-Home run passed all **nine** production-vault phases across
**15 clean starts/stops** on unchanged bundle `45bfbaac…`: two reviewed native
transfers, active-child readback, both actual native previous-profile selections
and original-session readback after each restart, plus clean SIGTERM while the
native refusal alert stayed open. Source snapshots remain unchanged, every
owned candidate process is absent, and successful generated profiles were
removed. Receipt: `.tmp/native-vault-transfer-exact-home/receipt.json`.
This run did not include project reconnection, a real source or canonical
installation.

After this run started, independent review tightened the observer's timeout and
transient-readiness handling. All observation operations now share the deadline;
owned SIGTERM precedes a bounded observer disconnect. Seven simulated fault
probes execute the actual extracted canary helper bodies against stubbed CDP,
pages, ownership and accelerated timers. They cover stalled discovery, wrong
and ambiguous targets, confirmed readiness closure, one owned-endpoint
reconnection, and cleanup despite a stalled disconnect. They pass in
`.tmp/native-home-observer-faults.json`, bound to the final helper source hash.
These are simulated helper tests, separate from the preceding native normal-flow
acceptance. Syntax, whitespace and independent final-delta review also pass.

### Visible generated export after interruption, 2026-11-15

The interrupted visible check timed out with one protocol phase and a clean
stop. Its receipt remains unchanged in `.tmp/native-export-visible-unlocked/`.
The attempted resume refused the now-missing temporary export before launch;
that preflight log is preserved separately. No existing profile was replaced.

A fresh generated source/export passed all six cached-source protocol phases
in `.tmp/native-export-visible-fresh-source/receipt.json`. Its production-vault
destination then passed four native visible/readback phases and two clean stops
on unchanged bundle `45bfbaac…` in
`.tmp/native-export-visible-fresh-ui/receipt.json`. CUA actually opened the
generated conversation and observed its message in the native app, then observed
the same message after full restart. The script neither read nor supplied the
destination key. Pending project metadata remains disconnected. This is fresh
generated-source acceptance, separate from real-profile migration or installation.

## Release parsing and origin follow-up, 2026-11-15

Head `c602b62905887a82e51f9aad2725efead05ab534` passed both jobs in
[CI 43680159281](https://github.com/arnavsri993/kestrel-agent/actions/runs/43680159281).
The downloaded native artifact `14148134852` matches SHA256
`51c326b54f4e0bec58dcdfde944ccbbccea8ce0ec97cc390e9bb928afe24eb60`.
Safe ZIP/CRC/path checks and independent parsing confirm eight bound receipts
with unchanged reported candidate hash pairs and 96 passed phases. This is
generated stock/mock CI; its candidate bundle is absent for independent rehash.

CodeQL's check passed, but that is not an alert-free result. The exact synthetic
PR-head ref reports 16 open alerts at this head, all also present on current
main: 15 high and one medium. An unfiltered repository query reports 30; a normal
branch-ref query reports zero because the PR analysis uses `refs/pull/872/head`.
The scoped review is `.tmp/ci-c602b629-evidence/alert-scope-triage.md`. No alert was
dismissed or suppressed.

Independent source review found real polynomial-time error/schedule patterns
and a deceptive-hostname tab-deduplication bug. Recovery classification now uses
per-line substring searches with the same precedence. Schedule parsing consumes
leading whitespace atomically and removes the ambiguous clock separator while
preserving accepted clocks, titles and line terminators; a differential check
covered 2,240 input combinations. WhatsApp tab deduplication now compares the
parsed HTTPS origin, so a hostname suffix cannot suppress opening the genuine
provider tab. This does not claim a previous capture-authority bypass or a live
WhatsApp-account test.

An isolated actual web-client probe also found repeated unclosed script tags
within the one-megabyte body limit exceeded three seconds; a regular larger-page
control parsed in 25 ms. HTML text/title extraction now advances through tokens
once, omits script/style/comment bodies and decodes the existing entities in one
pass. Output remains explicitly untrusted plain text, never sanitized HTML.
Malformed markup may discard the remaining text; complete browser DOM/visibility
semantics are not claimed.

The parsing/origin source run passed 3,563 unit tests in 369 files, with the
three existing skips. Core and desktop Node typechecks pass. The rebuilt native
bundle is `069c599f13cefe863cc405b22e23b9f3e14569715f10062d4cfa7a7412b9ed89`:

- `.tmp/native-release-linear-parsing-modern-browser/receipt.json`: all 16
  production-vault browser phases, three clean stops and unchanged bundle.
- `.tmp/native-browser-local-vault-1794768162247-6aa105c7-540b-47d2-9826-512c57bb380c/receipt.json`:
  all seven production-vault phases and three clean stops, including generated
  password autofill, cookie/Core restart and tampered-cookie refusal.
- `.tmp/native-release-linear-parsing-store/receipt.json`: 18 passed phases and
  three clean stops; both official Store installs, popup, tab ownership,
  disable/re-enable and functional restart pass. Two aggregate phases remain
  incomplete solely because the official query returns `no_update`.

The updated source package `c07edb8f422e97836d30265d5ef7208d02c180ac723a7b52c59fba7095a9a0bd`
builds and passes development signature,
architecture, preload and migration/file-icon guards. Its generated window and
picker cancellation were actually exercised in `.tmp/native-release-linear-source-ui/`.
That operator run was interrupted while awaiting its count-review cancellation
stage and has no
terminal receipt; no complete five-phase pass or clean exit is claimed for it.
All owned package processes are absent. The earlier `45bfbaac…` and `ad3b2501…`
observations remain separate prior-package evidence.

### Terminal Store checkpoint sealing

The first attempt to preserve the new generated Store fixture refused its
checkpoint because cleanup had changed the receipt after its digest was saved.
The app's Store checks passed, but that checkpoint is invalid; the profile was
not moved. Both original artifacts and the refusal log stay preserved.

The canary now finishes cleanup, process absence, cancellation and profile
disposition before sealing the terminal receipt and publishing its checkpoint.
It does not rewrite a sealed receipt. A private exclusive pending marker keeps
publication fail-closed: even a complete checkpoint file is rejected if a later
sync or close fails. The marker is removed only after successful publication;
the loader also rejects finalization-failure evidence, including dangling marker
symlinks. Late signals cannot mutate the sealed receipt while its checkpoint is
being committed. Publication failure preserves the generated profile and writes
separate diagnostics. Twenty-seven focused tests pass, including actual
FileHandle sync/close fault injection, failed/cancelled cleanup and legacy
checkpoint compatibility. The complete source suite passes 3,572 tests in 369
files, with three existing skips. A fresh live Store run is still required to establish
a usable retained checkpoint after this fix.

## Current checkpoint — custom Chromium and production vault, 2026-11-12

The user retired the Keychain route because its repeated permission prompt was
unreliable. The production design now uses a device-bound Secure Enclave vault;
there is no Keychain-item, plaintext, fixed-password or software-key fallback.
The vault envelope contains an opaque enclave key representation and
authenticated ciphertext. This does not provide portable backup or recovery
after losing/replacing this Mac. Existing profiles without the vault require an
explicit supported migration; no profile key is recreated or rotated here.

### Custom engine build and launch

The pinned CEF/Chromium Release arm64 engine build **finished successfully**:
Ninja completed **19,846/19,846 actions** with exit code 0 in
`.tmp/native-vault-engine/cefclient-framework-versioned-metadata-1794455683-102e2e55.json`.
The distribution validator read the actual framework Info.plist and Mach-O
versions, verified both required arm64 exports and the local code signature,
and checked the receipt's pinned CEF/Chromium source and patch fields. The signed input framework
hash is `b5c798b34080b77f5cd13e5b0d4b823a78c2a7ac742658738ff329b97857f10b`;
the framework copied and signed into the candidate has hash
`27dad894ecc7d272425a2464927320aea5cec303541b1a2edd623e5224bd2b1a`. These
are distinct expected hashes for the signed input and packaged framework; no
source-only metadata relabeling was used. The validation records are
`.tmp/native-vault-engine/validated-custom-runtime.json` and
`.tmp/native-vault-engine/native-vault-default-features-host-i1qjpesu.json`.
Their source-provenance field remains a builder attestation, not an independent
reproducibility proof.

The first native browser startup stopped in the GPU child: upstream nonofficial
Chromium testing field trials requested an `AperitifHelpers` bundle Kestrel does
not ship. Adding Chromium's standard `disable-field-trial-config` switch in
browser-process startup selected the shipped feature defaults and fixed launch.
No sandbox bypass was used. The resulting private candidate is
`.tmp/native-vault-default-features-host-i1qjpesu/Kestrel.app`, bundle SHA256
`1f320168edf909bede0f2306af001615043e7446ba694d2e26171210a2f286ff`.

### Candidate-bound production-vault evidence

The later recovery-guidance package at
`.tmp/native-vault-recovery-guidance-host/Kestrel.app`, SHA256
`75612344370ea4bde9b427b39e4a976e6390093d338fa2d0cf2442f9fe617157`,
also passed all seven production-vault phases across three clean starts/stops.
Receipt:
`.tmp/native-browser-local-vault-1794505806539-6ef2d19a-f338-4f2d-8a99-236c7fb09139/receipt.json`.
Its unlock and backup disclosures now refer to the local vault and state that
a backup cannot recover a missing vault or unlock the data on another Mac.
The native build and renderer typecheck passed; no recovery from a missing vault
or installed canonical-app acceptance is claimed.

The earlier `1f320168...` candidate passed the production-vault canary across **three starts**
and **three clean exit-0 stops**, with **seven phases passed**: generated device
password creation; first-start Core message and encrypted `v99` cookie/password;
native password autofill after restart; Core readback after restart; cookie
readback without reseeding; second-start encrypted-storage inspection; and
rejection of the tampered cookie while preserving the vault and Core. The
candidate hash matched before and after, the generated profile was removed, and
the canary recorded no mock provider, test key, or Keychain-item API imports.
Receipt: `.tmp/native-browser-local-vault-1794499137650-5cafc0bf-e6db-48a7-bbd6-895f49f27a22/receipt.json`.

Both candidate-bound gate artifacts validate: `native-local-vault.json` and
`native-browser-local-vault.json` in that same directory. Their manifest is
`production-vault-evidence-manifest.json`; validator output is
`production-vault-validation.json`, which reports `vaultArtifactsValid: true`
and `otherReleaseGatesIncomplete: true`. **Twenty-five other release gates are
still missing**, including native host/Core/UI parity, Store acceptance,
provider and workspace flows, restart/recovery, Developer ID signing and
notarization, profile transfer/rollback, and canonical Dock app proof.

### CI and Chrome Web Store status

Head `72b5c4006484c275816abf30596d85afa7a0e572` subsequently passed both jobs in
[CI 43351558822](https://github.com/arnavsri993/kestrel-agent/actions/runs/43351558822).
The downloaded native artifact matches SHA256
`91cde5b3a9e6dfd9c789149af19cb6f1aaba34857b0d62a187bef950d2a194ed`.
Eight unchanged candidate-bound receipts report 93 passing phases against
generated CI candidate `178186079a1ef5fa6844b48a69f6e4aab8934344971c1d703aa5dc8a8c45679e`;
two unbound receipts are excluded. These generated stock/mock workflows remain
separate from the actual local production-vault and Store observations below.

Head `bcc94e4737e8a82787fbdffe32c71811aabd469f` also passed both jobs in
[CI 43355359507](https://github.com/arnavsri993/kestrel-agent/actions/runs/43355359507).
The native artifact matches SHA256
`cd5bb5b6b0c50c48520cefcd75b0db651732d2c66f1d097d0af24549628bd192`;
its eight candidate-bound receipts pass all 93 phases, with unchanged bundle
hashes. Two unbound receipts are excluded. This remains stock/generated CI
evidence rather than proof of the custom production engine.

The production-vault candidate `75612344...` completed the real native Store
flow with **17 passed phases**, three clean starts/stops, and matching before/
after bundle hashes. Official JSON Formatter `0.10.2` and uBlock Origin Lite
`2026.1110.1816` installed through Chromium's actual permission sheets in the
same window as Kestrel Home and Settings. Content injection, extension-created
tabs, isolated toolbar popup, Chrome manager disable/re-enable, Core crash
recovery and functional restart all passed. The generated production profile
and its candidate/vault-bound checkpoint were retained:
`.tmp/native-production-store-retained-final/store-update-checkpoint.json`.
The full receipt and verified summary are in that same evidence directory.

The production resume path then passed five functional/persistence phases and
two clean stops on the retained profile, with its vault and bundle unchanged.
Receipt: `.tmp/native-production-store-resume-final/receipt.json`.
The actual update query returned `no_update`; resume exited **2 / incomplete**
because a newer published version was not observed. Installation/functionality/
persistence are verified for this candidate; the strict Store version-upgrade
gate remains open. No version was edited or relabeled to manufacture an update.

A read-only check of the official [JSON Formatter listing](https://chromewebstore.google.com/detail/json-formatter/bcjindcccaagfpapjjmafapmmgkkhgoa)
and [uBlock Origin Lite listing](https://chromewebstore.google.com/detail/ublock-origin-lite/ddkjiahejlhfcafbddmgiahcphecmpfh)
on November 12 still displayed `0.10.2` and `2026.1110.1816`. This is consistent
with the observed `no_update`; listing metadata is not upgrade acceptance.

A separately owned private copy of the exact same complete bundle subsequently
passed the unchanged signature, single-link, engine and hash preflight, then
reopened that retained fixture. All five resume phases and two clean stops
passed; the source checkpoint, receipt, profile identity and vault stayed bound
to the original evidence. Receipt: `.tmp/native-store-copy-resume/receipt.json`.
The actual query again returned `no_update`, so this run also exited **2 /
incomplete**. Copying the same app is neither a browser update nor a Store
version upgrade. The original bundle and all frozen evidence were preserved.

The real native backup UI also passed **five phases** in a fresh production-vault
profile on this same unchanged candidate. Actual Cocoa picker cancellation made
no files; selecting the generated destination produced hash-verified private
encrypted Core backup files and a visible receipt; Finder selected that exact
backup; closing the requesting page canceled its pending native panel; and the
generated session plus backup survived a full native restart. Both app stops
were clean, then the generated profile and backup fixtures were removed.
Receipt: `.tmp/native-production-backup-ui/receipt.json`. The visible backup
disclosure correctly described the original local-vault dependency. This proves
creation/persistence and native panel behavior, not restoration after vault loss
or migration to another Mac.

The explicit live Codex canary now supports production-vault fixtures through
`KESTREL_TEST_REAL_CODEX=1`. Default fixtures still disable subscription discovery;
the opt-in retains environment sanitization and disabled local-model discovery.
It selects an available model/effort from advertised capabilities, requires an
exact generated reply on the selected completed route, rejects Core-recorded
tool calls/executions and checks persisted reply readback after app restart.
The focused environment/completion tests pass 25 checks across two files.
This does not certify that the official vendor CLI never uses its own Keychain
or built-in tools; credentials remain owned by that vendor's profile.

The first live attempt stopped before provider setup because the Mac locked
again and Settings could not receive the click. Its eight browser/Core phases
passed, but **no real Codex entitlement, model response or restart acceptance
is claimed**. Failed receipt: `.tmp/native-production-codex-final/receipt.json`.
A fresh byte-identical private copy passed the unchanged single-link/signature/
vault-engine preflight. Its subsequent unlocked run passed all **12 phases**,
including actual existing-login discovery, the Home-generated Codex reply on
`gpt-6-luna` with its advertised `low` effort, and persisted reply readback after
native restart. There were zero Core-recorded tool executions, three clean
stops, and matching complete-bundle hashes. Receipt:
`.tmp/native-production-codex-unlocked/receipt.json`; the visible generated
conversation is captured in `native-Codex-conversation.png` in that directory.
The vendor's own credential custody and Keychain behavior remain outside this
acceptance. This private candidate has now run; it is not the canonical app.

Native-to-native Core transfer now resolves the explicitly chosen owner root's
exact active/default data profile. It holds the owner and active-child
reservations plus the source's existing legacy lock, and uses only existing-key
lookup for the source local vault. Test-key markers at either owner or active
profile are refused. Interrupted recovery records an explicit source binding
authenticated with the destination key before looking up the source key.
Protected Electron-source formats remain unavailable; this does not migrate
their keys or certify cross-Mac recovery.

Active-child reservation can add one empty private coordination file alongside
the child; the native consent discloses this. Existing database, vault and
selection bytes stay unchanged in the fixtures. Prepared-profile inventory
separately bounds 128 profiles and 128 validated reservation files. A retry
releases the old source only after the previous worker's stop is confirmed;
uncertain stops retain its reservation. The focused native compilation and
fixtures pass **109 tests**, with two different-owner tests skipped because they
require a root-run fixture. These injected-key fixtures do not establish actual
production-vault UI transfer or interrupted-recovery acceptance.

The updated private app built successfully and passed the actual seven-phase
production-vault canary across three clean starts/stops. Its complete bundle
SHA256 is `cc7c5a9a17fde6f912d9a139ca3aac5bb510071d6465f6c27a2a897efa7222b2`,
unchanged before/after; the packaged framework remains `27dad894...`. Receipt:
`.tmp/native-browser-local-vault-1794543453786-fe8e95f6-7335-4c98-9436-4e17d85ec7e9/receipt.json`.
This is fresh encrypted Core/browser restart, native generated-form autofill and
cookie-authentication rejection evidence for this app. Earlier Store, backup UI
and Codex receipts belong to candidate `75612344...` and are not relabeled as
acceptance for the new build. Native transfer UI acceptance remains separate.

The first actual production transfer runs exposed a source-owner metadata guard
that was too strict: review could decrypt the source, but Apply refused before
creating a destination database after only the owner's directory ctime changed.
The retained failure proof is
`.tmp/native-vault-transfer-ui-diagnostic/source-preservation-after-refusal.json`;
its source file hashes remain unchanged. The revised guard tolerates only the
owner's ctime-only activity while binding its identity, POSIX ownership/mode,
group, flags, ACL digest and entry mtime. Nested directories and all vault,
selection and database file witnesses retain their ctime checks. The focused
native suites pass **116 tests** with two root-only ownership skips, including
positive metadata-only cases and negative ACL, group and nested-directory cases.

The production-only canary `scripts/smoke-native-vault-profile-transfer.mjs`
creates encrypted source data through the real app and drives actual native
review/apply and rollback, including an owner whose active data is an imported
child. It exports no source keys and preserves failed fixtures. Source A's
restart check and destination B's session setup pass on rebuilt candidate
`7be6f04e...`. That run ended with an operator timeout while the Mac stayed
locked; its four stops were clean, its complete bundle hash matched, and the
generated profiles are retained. It did not reach native transfer review.
That locked run did not establish transfer or rollback acceptance.

The failed UI run also exposed a synchronous error modal blocking the
main-queue SIGTERM handler. The revised Quit path bridges from a separate signal
queue into the standard main run-loop modes, stops the controller and aborts its
modal before closing Chromium. Pending worker pipe reads/writes now cancel;
teardown waits up to 15 seconds for the owned worker and source reservation to
clear. An unconfirmed stop retains its reservation and produces a failing exit,
while explicit user retries still recheck the worker's process identity.
Verified source leases stay held through the final activation/recovery choice;
explicit invalidation releases their fences regardless of ARC temporary refs.

Four native suites pass **123 tests**, with two root-only ownership skips.
Generated cases exercise nested default/modal/event-tracking dispatch, blocked
reads and backpressured writes, worker reaping, bounded waits, retained source
guards after worker stop, immediate cross-process fence release after confirmed
shutdown, and retention after uncertain shutdown. These component fixtures are
separate from the live Cocoa checks below. Private candidate
`91eab4bb80a7d9b9a774e1ee28027f882f988e946656048bc1b5db97160ea41a`
built successfully. Its first run under `.tmp/native-vault-clean-quit-ui/`
timed out while locked and remains a failed run with preserved profiles.

The unlocked run passed all **nine production-vault transfer phases**, with
**15 clean starts/stops** and the same complete bundle hash before/after.
Actual native dialogs reviewed and applied source A into B, then B's exact
active imported child into C. A conversation and message added only to that
child survived the second transfer and restart; dormant B and C original
conversations were excluded. Both native previous-profile actions restored
their original conversations after restart. During each transfer, source
database, vault and selection witnesses stayed preserved, allowing only the
disclosed empty active-child coordination file. The test also left an actual native
"Profile unavailable" error alert open before SIGTERM; the app stopped cleanly
and B's Core conversation survived restart. Alert presence is an operator
observation, followed by independent process-exit and Core readback assertions.
Use `KESTREL_TEST_NATIVE_TRANSFER_MODAL_QUIT=1` to include that modal check.

Receipt `.tmp/native-vault-clean-quit-ui-unlocked/receipt.json` has SHA256
`c334f33e97687e3ef3f209ecdb27d8f38e6edd741592496fed16abc7c04b27c0`;
its independently checked summary is `verified-summary.json` beside it.
All exact candidate processes were absent before successful generated-profile
cleanup. This is generated native-profile transfer and rollback acceptance;
it does not establish interrupted-transfer crash recovery, migration of a real
retired Electron profile, Store parity, signing or canonical installation.

The same `91eab4bb...` candidate then passed the seven-phase production browser
vault canary with three clean starts/stops and unchanged bundle hashes.
Encrypted cookie/password and Core restart readback, generated native password
autofill and authenticated-cookie corruption rejection all passed. Receipt:
`.tmp/native-browser-local-vault-1794591177833-149b9e8c-3789-4fd7-902a-8276c8897474/receipt.json`.
Its generated Core and browser vault artifacts validate against the exact
candidate; `retirement-validation.json` beside it still reports the other 25
gates missing from that deliberately bounded manifest.

That exact candidate also completed **17 desktop/Store compatibility phases**
using actual native permission sheets and official JSON Formatter `0.10.2` and
uBlock Origin Lite `2026.1110.1816`. Content injection, extension-created tabs,
isolated toolbar popup, Chrome manager disable/re-enable, same-window
Home/Settings/Store, Core recovery and extension persistence after restart
passed. Receipt `.tmp/native-clean-quit-production-store/receipt.json` has
SHA256 `bd046cd46eadad8a21202dc9635ca83d7d7fcb86e7ecc4766b2e287a54b502fd`;
its complete bundle hash stayed unchanged. The production-vault profile and
`store-update-checkpoint.json` are retained and independently load-validated.
The update callback returned `no_update`; the two aggregate extension-parity
phases correctly remain incomplete because `storeVersionUpgrade` is false.
This is current-candidate installation/compatibility evidence, not a published
version transition or complete extension parity. No forced version edits or
repeat update-resume request were used.

### Production desktop isolation and checked recovery continuation

The supported Chromium desktop passed **16 production-vault phases** on a
fully validated byte-identical copy of candidate `91eab4bb...`, with three clean
stops and unchanged complete-bundle hashes. The run exercised visible Core
actions and private-field redaction, separate isolated cookies/storage,
trusted input and navigation, screenshots, bounded isolated downloads,
active-renderer cleanup/recreation after a Core crash, and full-restart
download ID/metadata/file-byte persistence. Credential redaction after restart
is checked at the Core `browser.visible-downloads` boundary. The trusted app
UI retains its own download URL. Receipt:
`.tmp/native-production-modern-browser-verified/receipt.json`, SHA256
`94e02ee35245cdc7b5798eefbfa92d5f92fffbfacd2e17f16d68a7e923f40992`.

The three `test:native-browser-backend`, `test:native-isolated-automation` and
`test:native-download-capture` commands now route through this actual desktop
entry point. Each uses fresh evidence and only its requested local scope;
Store, provider, workspace and other optional external flows are disabled.
The previous BrowserView-based diagnostic route crashed under this custom
engine when attaching an isolated profile to its shared widget. That failed
run remains at `.tmp/native-production-isolated-automation-fixed.log`; it is
not credited as production desktop acceptance or relabeled as a pass. The
production desktop uses its separate windowless isolated-browser backend.

The generated production-vault interruption test reached an actual published
encrypted destination while the original selection remained active, then
SIGKILLed only its directly owned app. It never signalled a discovered worker,
injected product code or exported source keys. The original source stayed
unchanged and all owned processes stopped. Its next launch failed bridge
readiness; inspection also found an extra executable hard link. The bundle
bytes remained unchanged, but the single-link guard refused it. The alias's
origin is unknown; scoped metadata searches do not establish a cause. The
original failed receipt remains immutable at
`.tmp/native-vault-published-recovery/receipt.json`.

A separate checked continuation in a fully preflighted byte-identical copy
passed **seven phases and four clean starts/stops**. Actual native recovery
authenticated source/destination vaults, kept the original profile on request,
rediscovered and reverified the journal after restart, selected the recovered
profile only after the separate native choice, read back its generated message
after restart, and restored the original profile through native rollback.
The recovered message was also observed in the native UI. Receipt:
`.tmp/native-vault-recovery-continued/receipt.json`, SHA256
`f4f3447f112d9f769e537af473e9e72864f3811a51c27d94ef73ce86e9f5eefd`.
Both original generated profiles remain retained. The continuation binds the
original failure and interruption digests, opaque vault/journal digests and
profile identities. Its older checkpoint witnesses are explicitly labeled
`post-failure-generated-fixture`; newer crash stages record those witnesses at
interruption. This proves the scoped copied-app continuation, not same-path
restart, mid-stage/power-loss recovery, real-profile migration or resolution of
the original executable alias.

To exercise a fresh published interruption, use the production transfer canary
with `KESTREL_TEST_NATIVE_TRANSFER_PUBLISHED_RECOVERY=1`. To continue a retained
generated failure, also supply the checked
`KESTREL_NATIVE_VAULT_RECOVERY_CONTINUATION` and select a fully validated exact
candidate copy. Always use a new `KESTREL_NATIVE_PROFILE_UI_EVIDENCE` directory;
do not rewrite the original failed receipt or disable the single-link guard.

Desktop probe cancellation now cooperatively disconnects CDP, blocks later
launches/Core calls and stops only its bound child. Cleanup checks exact
candidate/helper absence; cancellation and uncertain cleanup retain fixtures
and a failed receipt. A live production-vault wrapper SIGTERM after its second
native-ready event passed: clean native exit, no third launch, no remaining
helpers and retained fixture. Its proof is
`.tmp/native-modern-probe-cancel/cancellation-regression.json`. A forced
fallback is explicitly unconfirmed and never earns a successful cleanup claim.
The current production-vault command runs passed 11 backend phases, 15 isolated
automation phases and 12 download phases, each with three clean stops,
unchanged complete-bundle hashes and confirmed process absence. Receipts are
under `.tmp/native-modern-probe-{backend,isolated,download}-verified/`.
Focused fixture, interruption, continuation, routing, cancellation and existing
Store tests pass **121 tests across seven files**. Syntax, whitespace and the
production-secret scan also pass. No native product binary was changed by
these harness-only changes.

### Signing-clone diagnosis and repeated project transfers

The executable alias is now accounted for. A volume inode lookup found its
second directory entry under this user's `X/<bundle-id>.code_sign_clone`
namespace. The clone's complete bundle digest equals `91eab4bb...`. The pinned
Chromium `chrome/browser/mac/code_sign_clone_manager.mm` explicitly hard-links
the main executable into that clone and schedules cleanup from its destructor.
An owned-parent SIGKILL prevents that normal destructor cleanup. No clone was
deleted and the Chromium update-safety feature was not disabled.

The production-vault fixture validator now accounts for every main-executable
link in that exact canonical, owned, non-writable namespace. Each matching
clone must have the same inode and complete-bundle digest; candidate and clone
processes must be absent. Bounded inventory and final identity/link checks
reject unknown aliases and substitutions. Generic legacy candidate checks,
vault files, helpers and framework binaries retain their single-link checks.
The clone/candidate tests pass **41 checks across three files**.

The same-path production recovery run at
`.tmp/native-vault-published-recovery-accounted/receipt.json` passed seven phases:
genuine publication-before-selection parent SIGKILL, unchanged source/selection,
same-path restart, actual native authenticated recovery, Keep Current Profile
and restart, repeated verification, and explicit recovered selection with
message readback. Its final rollback operator wait expired while macOS was
locked, so that receipt remains **failed**, unchanged. A separate retained-fixture
continuation then passed actual native rollback and original-session readback
after restart, with two clean stops and the same bundle hash. Its receipt is
`.tmp/native-vault-accounted-final-rollback/receipt.json`, SHA256
`ca511c1198dc3734c51c9b907740a1653d22ff707cf01ae65049fb8d8039f2b3`.
Neither run copied the app or exported keys. These observations cover this
published-transfer boundary; they do not establish mid-stage or power-loss
recovery, real-profile transfer or canonical installation.

Source review also found that transferring an already-imported profile could
drop pending project names and instructions: only its current workspace grants
were read. The transfer worker now authenticates the source's encrypted pending
handoff against its key and root identity, holds and rechecks its file witness,
and carries pending metadata forward. Current explicit grants preserve later
edits; removed identities remain retired. Unknown, changed, conflicting or
unfinished handoffs refuse without granting paths or mutating the source.
Four focused transfer suites pass **48 tests**, including second/third hops,
removal, source preservation and generated recovery. Core typecheck and the
custom-engine package build pass. The new candidate is
`.tmp/native-project-two-hop-host/Kestrel.app`, complete SHA256
`6b1caf7afec07105f6cd17eb017c23c557b6e064a210c6d5d0d5500f2267f9ed`.
The older `91eab4bb...` runtime receipts are not acceptance for this new bundle.

Published source head `7ca43a8813cf06faa7ee8890511826eab3405d0a` passed both
CI jobs and CodeQL. [CI 43520422173](https://github.com/arnavsri993/kestrel-agent/actions/runs/43520422173)
artifact `14084477442` matches SHA256
`7a4ad7295e07c674c15c9db85973eb00bb0e3b38ffd269834c4f222ae4141f31`.
Independent bounded ZIP/receipt checks confirmed eight matching bundle hash
pairs and **94 passed phases**, excluding unbound evidence. This remains
stock/mock CI, not custom-engine, real-profile or Store-upgrade acceptance.

An earlier run of this same flow completed the functionality checks but failed
checkpoint retention after the computer tool reopened the test binary while
reconnecting. That extra instance was stopped. The failed receipt remains at
`.tmp/native-production-store-recovery-guidance/receipt.json`; it is not the
accepted retained fixture. Failed retention requests now preserve generated
profiles for inspection without creating an accepted checkpoint.

Head `d6ed53b94411dfa3ad9e808d575ba85a13507ede` completed
[CI 43263110625](https://github.com/arnavsri993/kestrel-agent/actions/runs/43263110625)
with Core/website/security successful. The desktop job never acquired a hosted
runner and was canceled. Its check annotations explicitly report macOS arm64
capacity constraints. This is not a desktop CI pass or an observed code failure.

The CI result for head
`c6ea726c8169839376a65748e6b1a39f869d925e` is successful in both jobs under
[run 43241198616](https://github.com/arnavsri993/kestrel-agent/actions/runs/43241198616).
Artifact `native-extension-compatibility-1` matched SHA256
`f60f566f5ddf2814f0841e44512a46302cbbd48332108e31a512a64a338beadb`. Its
verified summary is `.tmp/ci-c6ea726c-evidence/verified-summary.json`: eight
candidate-bound receipts contributed 93 passing phases; two unbound receipts
were excluded. This workflow uses stock/mock generated fixtures and does **not**
verify the custom engine or production vault.

Head `c05611d8b4688588692bc1fccd7f68d9878ec003` also passed both jobs in
[CI 43375143068](https://github.com/arnavsri993/kestrel-agent/actions/runs/43375143068).
Artifact `14014872845` matched SHA256
`455f8223a6f06868f181141d9b8b467ffa89e7be0dd720a200be352e89a4682f`.
The bounded archive and all eight candidate-bound receipts were independently
checked: 93 phases passed with unchanged complete-bundle hash pairs; two
unbound receipts were excluded. The summary is
`.tmp/ci-c05611d8-evidence/verified-summary.json`. This remains stock/mock CI,
separate from the private custom-engine production-vault UI runs.

Documentation head `1c4b161198dbb9a9bb260b17dc4881ee26cad981` passed both
jobs in [CI 43474740815](https://github.com/arnavsri993/kestrel-agent/actions/runs/43474740815).
Artifact `14064397098` matched SHA256
`f24c45c4800c55e98e8f9e2a5a92b0e24f281343e42a4dcf2636ca7a9f64a1db`.
Independent archive/receipt checks confirmed eight matching candidate hash
pairs and 93 passed phases, with two unbound receipts excluded. This is still
stock/mock CI; it does not substitute for the production runs above.

The new Store fixture storage/checkpoint/continuation support and existing
candidate metadata/profile checks pass **92 tests across five files** locally.
Production mode requires `KESTREL_TEST_NATIVE_LOCAL_VAULT=1`; the default stays
the marked test-key fixture. A production checkpoint binds its exact candidate,
profile identity and opaque vault digest, rejects test keys and changed vaults,
and verifies that the app and helpers have stopped. Legacy marker-only resume
behavior is preserved. Retention is fixture provenance, not Store upgrade or
release acceptance. The complete source suite at the prior CI head passed
3,310 tests with three explicit skips; that is separate from these new checks.

Before the successful Store run above, the first attempt against the earlier
custom candidate failed while the Mac was locked.
Receipt `.tmp/native-production-store-1794502330/receipt.json` records
eight passed Core/browser/security phases, including download handling, trusted
input, and Core crash recovery. It then timed out clicking Settings before the
Store flow began: the Mac was locked, the Home target remained hidden, its
window was not focused, and it produced no animation frames. That failed run
remains historical evidence; the successful newer run does not turn it into a
pass.

A later read-only check found the private candidate executable's link count had
changed from one to two while its bytes still matched. The second path has not
been identified. The existing single-link preflight remains enforced; an
unchanged digest does not waive this filesystem check for another launch.

The canonical `/Applications/Kestrel.app`, user profiles and credentials remain
untouched. No profile migration, Developer ID identity, notarization, installed
native cutover or complete release is claimed. An Apple Developer account is
not available for signing. The Keychain-item statement covers the reviewed
storage paths and native host/helper imports, not unrelated macOS certificate
APIs. The generated password check uses Chromium's device-store API; it does
not test the save-password bubble.

### Canonical transaction sequencing

The installer previously required candidate-bound canonical on-screen proof
before the first native installation that would make that proof possible.
Pre-cutover validation now permits only that absent post-install observation to
remain pending; all other gates, signing and exact-candidate Store parity stay
required. The transaction journals `awaiting-verification`, waits at most ten
minutes for fresh transaction-bound observations with private decoded PNGs,
then repeats full retirement/signing/process/hash checks before committing.
Failure and interruption use guarded restoration; incomplete recovery remains
pending and blocks another installation. The final full-retirement validator
still requires every gate. See [the canonical installation protocol](native-canonical-cutover.md).

Focused fault-injection tests cover verifier failure, process crash, changed
bundles, interruption around commit and a running candidate blocking recovery.
These are simulated filesystem transactions, not an installation or rollback
of `/Applications/Kestrel.app`. No canonical cutover was attempted.

## Previous checkpoint — vault implementation and engine preparation, 2026-11-11

This dated preparation record describes the work before the November 12
completed-engine and production-vault results above. Its pending-build and
acceptance statements are historical.

The user has retired the Keychain route because its repeated permission prompt
is unreliable. This supersedes the older Keychain acceptance requirements and
historical commands below. No further real-Keychain probe is authorized by this
work. The automatic real-Keychain CI job and package commands are removed; both
old standalone canaries now stop before launching an app. The prior cookie
readiness experiment is retained privately under `.tmp/retired-*`, not shipped.

Fresh production Core profiles now use a versioned local vault. CryptoKit's
Secure Enclave P-256 key agreement wraps a random 32-byte master with HKDF-SHA256
and AES-256-GCM; the file contains only the opaque enclave key representation,
public derivation material and authenticated ciphertext. Separate HKDF purposes
derive Core and browser keys. There is no software, plaintext, fixed-password or
Keychain-item fallback. The authentication context forbids interaction. The
private 0600 envelope is created exclusively and published without overwriting,
then reopened and authenticated. Missing, malformed, inaccessible or moved
vaults fail closed. Creation requires a conservative empty-directory allowlist,
checked again after crypto, rather than absence of selected database filenames.
An existing profile without its vault needs an explicit supported migration;
this change never recreates or rotates that profile's key.

CryptoKit can abort on a deliberately crafted opaque key representation. A
separately signed `Kestrel Vault` executable contains that parsing behind a
bounded private socket, empty environment, closed standard streams and a
10-second deadline. Its abnormal exit is an unlock failure in the parent.
Unwrapped vault master keys stay in the native crypto path. Purpose-derived
Core keys travel through private host/Core channels, including the source
export's host-only Node callback; renderer IPC never exposes them. Keys never
enter command arguments, environment or logs.
The checksum detects accidental representation damage; authenticated encryption
protects the envelope. This is device-bound storage, not a portable backup:
recovery after losing/replacing this Mac remains unfinished. Swift/Data runtime
copies and crash-memory erasure are not guaranteed.

The native host no longer calls Keychain password-item APIs for Core or legacy
credentials. Legacy protected-profile transfer/recovery refuses before a key
query; it preserves both profiles. Development plaintext-source fixtures remain
bounded. The legacy workbench's profile-sealed credential format is restricted to
explicitly marked disposable development profiles and does not prove production
vault custody. Normal Kestrel UI credentials are
owned by the encrypted Core path. Existing legacy credentials are not migrated.

Stock downloaded CEF has no supported custom encryption provider. Production
startup now checks two versioned C exports and stops before Core or Chromium
startup if they are absent. The exact pinned CEF/Chromium source patches in
`apps/native-chromium-host/cef-patches` add that API and replace the macOS
Keychain provider with a browser-only AES-256-GCM provider using a distinct
`v99` prefix. Missing keys stop initialization before profile access; provider
errors are temporary, never permission to discard ciphertext. The provider and
Chromium integration objects now compile, and an isolated CEF entry-point
object exposes both symbols. The full framework remains unfinished: actual
framework exports, cookies/passwords, restart, code-signing and browser encryption
remain unverified.

The host builder accepts a future reviewed local distribution through
`--vault-cef-runtime /absolute/canonical/path`. Its read-only validator checks
pinned headers, the framework's own plist/Mach-O version metadata, actual arm64
exported symbols, strict local signature, contained framework links and a
framework-hash-bound build receipt. A receipt is only a
builder attestation; it does not independently prove source provenance or runtime
behavior. The builder copies the validated distribution into its own temporary
wrapper cache and validates the copy, preserving the original. Release builds
refuse the stock engine. No compatible custom distribution currently exists on
this Mac; the actual stock binary was rejected without loading it.
 The stock development
engine supports mock storage only for explicitly marked temporary fixtures with
both durable/test-profile switches. The custom engine rejects mock mode and
requires a fresh production-vault test profile.

Six focused CEF preparation tests pass, including real `git apply --check`
against 228,724 bytes of SHA256-verified pinned upstream files. Source preparation
refuses wrong commits, dirty targets, insufficient space or missing toolchain.
The first audit checked only `xcode-select` and incorrectly treated the selected
Command Line Tools directory as proof that full Xcode was absent. Full Xcode
27.2 was already installed. The user accepted Apple's license directly; SDK and
compiler probes now succeed with the build-local
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` override. The source
preflight now respects that override without changing system-wide selection.

The user explicitly authorized clearing disk clutter except personal pictures.
Removing reproducible caches/dependencies from inactive worktrees, old generated
app bundles, obsolete installers, downloaded model weights and a public NPPES
input dataset increased free space from about 51 GiB to about 170 GiB. Source
worktrees, active dependencies, photos/videos, profiles, credentials, current
candidate and the reserved user bundle were preserved. Downloaded official
Chromium depot_tools is pinned locally to
`1afcf0756e47f3a6ee82d7736b9fcda2d57b268e`; a shallow checkout of Chromium
`156.0.8078.80` has started. Both pinned source trees and their original patch targets subsequently verified,
dependency sync and setup hooks completed, and the actual full-source preflight
passed with working Xcode and over 150 GiB free. CEF's 117-patch stage completed
without failures and GN generated the Release arm64 graph (36,614 targets).
The first generation attempt needed explicit depot_tools bootstrap; it passed
after bootstrap without changing the pinned tools revision. Inspection during
compilation caught Chromium's default always-DCHECK policy, which changes CEF's
public reference-count layout. Generation now explicitly disables that policy
to match Kestrel's release wrapper; all three affected object rules were checked
for `NDEBUG` and the absence of `DCHECK_ALWAYS_ON`. The engine capability export
also rejects incompatible debug/always-DCHECK builds before vault access.
Compilation with four local jobs completed more than 7,000 actions before a
missing Apple Metal compiler component stopped an ANGLE shader prerequisite.
Xcode's first-launch setup has since completed successfully. The default Metal
component download failed its catalog lookup, but `xcodebuild -showComponent
MetalToolchain` identified build `27B47`; downloading that explicit build
succeeded. Its installed compiler executes, and the original ANGLE shader-to-AIR
action now succeeds. The preparation preflight executes `xcrun metal --version`;
`xcrun --find metal` alone locates a stub even when the component is missing.
The new browser vault provider has compiled as an actual Release arm64 object
with the matching wrapper ABI and no direct Keychain password-item imports.
Browser-process integration prerequisites continue building with the completed
objects retained. This is not a linked or runtime-verified custom engine. No
signing bypass or untrusted prebuilt engine was used.

A later build-header audit caught a missing version input in the full-history,
single-branch CEF checkout: without `origin/master`, CEF's own formatter emitted
`156.0.0` instead of the pinned `156.0.15`. Fetching the upstream master reference
without changing CEF HEAD restored the correct computed version. The header was
regenerated through the exact upstream command from Ninja, then the same build
resumed with completed objects retained. Source preparation now refuses missing
history/reference inputs and checks the actual CEF formatter result before
patching. No generated version was manually relabeled, and the runtime validator
still requires the exact original version/commit pins.

A subsequent audit found that the cached GN linker/plist inputs still carried
the old zero patch even after the generated header was corrected. Only the
owned Ninja group was deliberately interrupted, then upstream GN regenerated
the existing Release graph. Both linker versions now read `1560.0.15`, and the
framework/helper plist actions use `156.0.15.0`. Source HEADs, `args.gn` hash,
release-wrapper ABI settings and the corrected header were verified unchanged;
the same eight-job incremental build resumed with completed objects retained.
Private receipt: `.tmp/native-vault-engine/gn-metadata-version-review.json`.

The local-runtime validator now rejects a framework whose bounded, contained
Info.plist or single Mach-O dylib identity differs from CEF's pinned macOS
versions, even if its headers and source-build attestation match. All 12 runtime
validation tests pass; combined source/runtime/selection/candidate/staging
coverage passes 48 checks with one optional network skip. One test compiles an inert arm64 library on this Mac,
signs the generated framework ad hoc, checks real PlistBuddy/otool/signature
output, then recompiles it with the old binary version and observes refusal.
That library cannot initialize Kestrel and is removed after the test. It is
parser/probe evidence, not a CEF build, production provider or release-signing
proof.

Hardware crypto and isolation tests pass, including cross-process reopening,
context mismatch, every-byte single-bit corruption and a crafted representation
with a recomputed checksum whose helper failure leaves the caller alive. A
separate **standalone production Core-key fixture** passes through the default
store and bundled helper across two processes; it refuses pre-existing Core
data without a vault. Its receipt explicitly reports no candidate binding or
encrypted-database/browser proof. Neither fixture can satisfy release evidence.

The standalone hardware fixture can additionally use a selected disposable
bundle's actual Node/Core resources:

```bash
KESTREL_NATIVE_TEST_APP=/absolute/canonical/path/to/.tmp/candidate/Kestrel.app \
  node scripts/smoke-native-local-vault.mjs
```

It obtains the production native store's key through a captured private pipe,
creates a conversation/message in the bundled Core, stops both processes, unlocks
the same vault in a new process, and decrypts the original message after restart.
The generated message is absent from raw SQLite database and WAL bytes. This
proves the tested Core payload persistence, not whole-database ciphertext or
browser storage. The initial run passed with bundle `a1487b535943868e...`; receipt
`.tmp/native-local-vault-core-fixture-1794425044640-6d52c3dd-5fc9-4f6a-a7b8-8ec2de1a5100/receipt.json`.
The compiled key-store fixture replaces the native main process, so this remains
explicitly ineligible for the candidate-bound release gate. No user key, real
profile, Keychain password item or interactive prompt is used; generated
profiles/binaries are removed after the run.

The hardware fixture now also re-signs its generated main executable and vault
helper, verifies both binary hashes changed and the new bundle signature is
valid, then unlocks the original key without replacing the vault envelope.
The selected bundle's Core subsequently decrypts the original generated message
after restart. This passed on the physical Mac; receipt
`.tmp/native-local-vault-core-fixture-1794444296127-e5f1f42f-efec-43ea-9ae9-bfb6f141967a/receipt.json`.
It verifies this ad-hoc signature transition only; the receipt explicitly says
`developerIdUpdateVerified: false` and remains ineligible for candidate-bound
production storage acceptance.

A separate pinned-source audit verified all 118 CEF patch blobs (680,323 bytes)
and the 117 configured patch entries. None targets either Chromium file changed
by the custom provider patch. That is a patch-target compatibility check, not
execution of the full upstream patch stack or a successful GN/engine build.

Retirement now requires separate `native-local-vault` and
`native-browser-local-vault` artifacts bound to the exact candidate, production
provider, clean restart/readback and encrypted data, with no mock/test key or
Keychain-item APIs. Browser evidence additionally requires encrypted persistent
cookie/password readback, native password autofill and rejection of a cookie
with a corrupted authentication tag. The separate `autofill` gate now requires
a candidate-bound Kestrel canary for the native settings, protected personal
info, Kestrel password prompt accept/dismiss behavior, exact-origin password
fill, and payment-card fill without storing or filling a security code. The
Chromium built-in password-manager canary cannot stand in for those Kestrel
flows. Old system-configured/Keychain receipts cannot satisfy these gates.
Missing proof blocks both cutover planning and installation staging.

The production candidate canary is now separate from the disabled Keychain
diagnostic:

```bash
KESTREL_TEST_NATIVE_LOCAL_VAULT=1 \
KESTREL_NATIVE_TEST_APP=/absolute/canonical/path/to/.tmp/candidate/Kestrel.app \
  node scripts/smoke-native-browser-local-vault.mjs
```

It requires a vault-enabled development bundle before creating any profile or
launching an app. It checks the actual exports, current patch/source pins,
signed framework hash, bundle signature and absence of password-item imports
in the native host/helper. Packaging records the framework hash after nested
code signing and reseals the outer app; the original input framework hash is
retained separately. A real macOS signing fixture verifies that distinction.

The canary creates an empty private profile without a test key. It writes one
HttpOnly persistent cookie through a loopback server, one generated Core
message through the native Home bridge, and one generated device-store password
through Chromium's built-in password-manager API. The built-in manager must
share the native Kestrel window and have no Kestrel renderer bridge. After a
clean stop, the canary requires custom `v99` encrypted cookie/password rows and
Core encrypted fields, with all three payloads absent from raw database/journal
bytes. A second launch must list the original password and fill the exact
generated username/password in the native form. It first checks whether
Chromium already filled both exact values on activation; otherwise it clicks
the username field and uses ArrowDown/Enter for the native suggestion popup
through its owned browser connection. It never assigns field values, submits
an already filled form or exports saved plaintext.
It refuses to attempt filling if the generated profile enables biometric
authentication before filling, without changing that preference or dismissing
authentication. Both original cookie/Core payloads must return with all cookie
seeding disabled, the vault envelope must remain unchanged, and the app must
stop cleanly. With the app stopped, the canary flips one byte
in that generated cookie's authentication tag. A third launch must make a fresh
loopback request without a Cookie header while still decrypting the original
Core message. The vault envelope must remain unchanged. Chromium may discard
the corrupt cookie; it must never convert it to plaintext or reseed it.
The SQLite mutation refuses missing, duplicate, nonfixture or non-`v99` rows
and changes only that exact row. Browser release evidence now also requires
`tamperedCookieRejected`, `persistentPasswordReadback`, `encryptedPasswordRow`
and `nativePasswordAutofill` to be true. It emits separate candidate-bound Core
and browser artifacts only after these observations and profile cleanup pass.
Failed generated profiles are retained privately for diagnosis. Protocol
diagnostics contain only bounded method/code/reason values.
The bounded SQLite mutation and evidence-refusal checks pass locally; these
tests do not execute the custom engine or prove browser tamper rejection.

The final autofill helper passed five exploratory phases on unchanged stock
fixture `a1487b535943868e...`: same-window isolated built-in manager, device-store
write/list, encrypted row/plaintext absence, metadata after clean restart, and
exact native form autofill. Receipt
`.tmp/native-password-manager-probe-1794454537270-3c72ab0e-c533-4fbe-a972-b33b5b5385b4/receipt.json`
records both clean exits and removal of the generated profile. That explicitly
marked mock-storage fixture used stock `v10` ciphertext; it cannot satisfy the
production browser-vault gate, which requires `v99` and the custom engine.

This canary has not yet passed against an actual custom Chromium engine. Its
stock-engine rejection has been verified before native launch. Reviewed source
and build records are attestations, not independent proof of engine provenance.
The Keychain-item claim covers the reviewed storage paths and direct native
host/helper imports, not all macOS certificate operations. The built-in API seed
does not test the save-password bubble. This flow does not cover credential
migration, signing identity, profile recovery or the canonical installed app,
and does not automatically authorize cutover.

Native build callers share an explicit runtime selection. A function's
`vaultCefRuntime` option takes priority, then `--vault-cef-runtime`, then
`KESTREL_NATIVE_VAULT_CEF_RUNTIME`. The environment setting also reaches the
development/package/install wrappers that launch their builders in a child
process; the desktop install wrapper also forwards a CLI engine choice to its
package subprocess. A present command-line option with an empty or missing
value, or a duplicate option, is rejected;
an explicitly empty environment value also fails instead of selecting stock
CEF. The selected distribution still has to pass the same read-only runtime
validation before building or preparing caches. For example, once a real
reviewed distribution exists:

```bash
KESTREL_NATIVE_VAULT_CEF_RUNTIME=/absolute/canonical/cef-distribution \
  node scripts/build-native-chromium-host.mjs --output .tmp/vault-candidate
```

The setting supplies an engine; it does not provide signing credentials,
acceptance evidence or permission to replace the canonical app. Existing
packaging, install and cutover gates continue to apply. Unknown desktop runtime
names are rejected before packaging instead of falling through to Electron.
All 44 focused selector, installer-routing, runtime-validation, candidate and
code-signing tests pass locally. An actual host-builder invocation with a
missing environment-selected distribution is rejected before creating its
output directory. Positive custom-engine packaging remains dependent on the
framework build finishing.

Published head `f740ab1955f9049395da041e27f6599b8983b779` completed
[CI run 43084497483](https://github.com/arnavsri993/kestrel-agent/actions/runs/43084497483)
with both Core/security/native and desktop/packaged jobs successful. The downloaded
native archive matched its published SHA256; eight same-candidate receipts
reported 93 passed generated-profile phases. No real-Keychain job ran.
Follow-up head `ae383cad72f478ea0a83b58fa17c41a3743ac0b5` failed
[CI run 43093539482](https://github.com/arnavsri993/kestrel-agent/actions/runs/43093539482)
on artifact uploads: the service returned non-JSON responses after five retries.
The Core job stopped at its benchmark artifact step, so later Core checks did
not run; desktop verification reached its final benchmark artifact upload.
These transport failures are not a passing latest-head CI result or evidence
about the new engine. Source compilation continues separately.

Head `f29a7d7a3e8a5027a29a89f8b72af9d94502f536` completed
[CI run 43124538558](https://github.com/arnavsri993/kestrel-agent/actions/runs/43124538558)
with desktop/packaged verification successful. Core unit tests hit the profile
selection fixture's 40-second setup limit: adding Swift compilation had made
the sum of its existing bounded subprocess budgets 105 seconds. The fixture's
outer hook now allows 120 seconds while preserving all individual deadlines;
all 49 profile-selection tests pass locally. The failed CI run skipped later
Core checks and remains a failed run until a newer head passes them.

Head `bacc6918ac40d2826edc7e979d526734bb6b4af4` completed
[CI run 43127266839](https://github.com/arnavsri993/kestrel-agent/actions/runs/43127266839)
with desktop/packaged checks successful and Core unit tests passing. The native
settings check later timed out waiting for the reopened background Home tab.
Its captured failure state still obtained a successful browser-state response
through that same Home bridge. Readiness checks now use a bounded timed poll
instead of depending on animation frames in a hidden tab; the test additionally
selects Home and requires its sidebar to be visible while preserving the same
Core process and session. This change still requires a new CI result; the
failed run skipped its later native/history and downstream Core checks.
All 16 settings phases pass locally with the final interval-polling change,
including background bridge readiness and a visible reopened Home sidebar.
Receipt `.tmp/native-settings-hidden-home-final/receipt.json` binds the run to
unchanged stock fixture candidate `a1487b535943868e...`. Its generated mock
storage profile was removed; this is separate from production-vault evidence.

Head `74fdd1740267baefe23574327060c195c2edd30d` completed
[CI run 43130619117](https://github.com/arnavsri993/kestrel-agent/actions/runs/43130619117)
successfully in both jobs, including reopened Home, native/history/large-file
checks and all downstream Core/desktop gates. The native archive matches
SHA256 `afd486b6102c59aeedb1ec27ef0a2f5fca2c5cd2e791343d723c452ad34af2d6`.
Eight receipts report 93 passed phases against unchanged candidate
`544c1e79bdc9bf684631cfd81cf95d3f95c621005da3c1ac7a29beaf7df9fbee`;
the reopened Home receipt confirms both its background bridge and visible
sidebar after selection. These remain generated stock-engine fixture workflows;
they do not prove custom-engine storage, Store acceptance, signing or cutover.

Head `63e52ffc5d9a3fa563a7ccc30c9204309af4aa2b` subsequently completed
[CI run 43146080089](https://github.com/arnavsri993/kestrel-agent/actions/runs/43146080089)
successfully in both jobs. Its downloaded native archive matches SHA256
`26eebe1c4a5e142066f657defe3e108257994a502ca95327a06622453cc743d8`.
Eight candidate-bound receipts report 93 passed phases with unchanged bundle
`21cb822c50f203b76cebe2f336b9509d955f4089c03a31cf0de28ba93f80b0fa`;
two additional receipts have no candidate binding and are excluded from that
count. This remains stock-engine fixture evidence. The later password-canary
and stricter gate changes pass 41 focused tests across six files locally,
including target/navigation refusals, and reject the stock candidate before
profile/evidence creation. Their actual custom-engine execution is pending.

Head `9754fa85cd54e1e3bc3f149c5c0ae47ae98dc056` also completed
[CI run 43149794541](https://github.com/arnavsri993/kestrel-agent/actions/runs/43149794541)
successfully in both jobs. The downloaded archive matches SHA256
`85a736462aa581f237c8f0175f0101c2a8bce0084fc4d76b014dbbcfa56a3ed5`;
eight candidate-bound receipts report 93 passed phases against unchanged stock
fixture `1cff99b235155466a6a8628337df3052dd50ad47929dab817525258332d0938a`.
Two unbound receipts are excluded, and the production vault canary did not run.

The later metadata-guard head `edd20098f5d4c916f854f6e61a6d6ed41bf58dcf`
failed both jobs in
[CI run 43152830632](https://github.com/arnavsri993/kestrel-agent/actions/runs/43152830632)
at the source unit suite. All 12 new runtime-metadata tests passed in both jobs.
The failures were existing file-transfer/project-review cases taking
5.061–6.602 seconds against Vitest's five-second default; later native and
downstream checks were skipped. The unchanged cases also took 3–4 seconds in
a focused local baseline while engine compilation was active.

The fixture repair splits the invalid migration table/view and unsupported
identity/501-reference cases so each gets independent setup and cleanup. Only
the two multi-database round trips and the 501-reference inventory use explicit
15-second test budgets. A broader local run found a separate combined
depth/provenance fixture exceeding five seconds; a standalone repeat reproduced
it at 5.908 seconds. Those two boundaries are now separate tests, and only the
1,100-authenticated-write provenance case gets a 15-second test budget. All
original row counts, rejection, encryption, source/destination-byte preservation
and authority assertions remain. No production deadline, authority limit,
global test timeout or retirement gate changed. All 57 focused checks,
database type checking, the production-secret scan and whitespace checks pass.
The complete local source suite then passed **3,310 tests across 354 files**,
with three explicit skips, using one test worker while the same engine build
continued. Receipt log: `.tmp/native-transfer-ci-full-final-tests.log`.
The reserved bundle's digest remains `c7015edb...`, and the main checkout's
unrelated changes remain untouched. These fixture changes do not refresh the
canonical app or prove production-vault, Store or release acceptance.

Earlier local validation: the full source suite has 3,218 passing tests and three
explicit skips (including optional network verification), type checking and the
production-secret scan. The first parallel full-suite attempt hit five timeout
failures under build contention; all 99 affected-file tests passed on retry and
the complete suite then passed with two workers. Additional browser-loader and
custom-runtime fixtures passed after that broad run. These generated framework
fixtures do not execute Chromium or substitute for actual engine evidence.

The latest stock development candidate is
`a1487b535943868e7d9c16275778f3576cf742514a5f32d617be988f1cd5dc61`
at `.tmp/native-local-vault-host/Kestrel.app`. Its actual browser-backend flow
passes create/context/click/screenshot/tabs, and all 11 history phases pass across
three starts with matching before/after bundle hashes. History receipt:
`.tmp/native-history-transfer-1794424001959/receipt.json`; native Save As was
not exercised. These flows deliberately use marked generated mock-storage
profiles and do not prove production vault/browser custody. The protected
reserved native bundle remains byte-identical (`c7015edb...`), and the main
checkout's unrelated WIP is unchanged.

The canonical `/Applications/Kestrel.app` is unchanged. No installed native
cutover, user-profile migration, Developer ID signing, notarization or complete
release is claimed. The older history/Store receipts below describe their own
candidate, not this new vault candidate.

## Previous checkpoint — native portable history and deletion feedback, 2026-11-11

Native Settings now offers a reviewed history transfer beside bookmarks and Home
settings. It accepts a bounded native history file or validates a complete
Electron browser-data file before extracting history. Bookmarks, site permission
grants, other settings and credentials are excluded. Preview and cancellation
write no history; a consumed, expiring token binds apply to the reviewed native
and imported metadata. Duplicate records preserve the destination's existing
values. Limits are 5,000 records, 1 MiB of portable UTF-8 data and a 10 MiB
selected source file. A separate 2 MiB authenticated worker-local frame budget
holds the review envelope; native Core and unrelated request limits are unchanged.

The original URL, title and visit date live in a versioned imported archive.
Kestrel labels these entries Imported and sorts its history views newest first.
The interface links directly to Kestrel history and explains its 5,000-entry
recent view and bounded exports. Chromium's public
[history API](https://developer.chrome.com/docs/extensions/reference/api/history#method-addUrl)
can add only a current-time URL visit, so this implementation never calls
`addUrl`, fabricates visits, edits Chromium SQLite or claims these records appear
in Chromium history or address suggestions. Export counts are observed minimums
when the native API's recent sample is truncated; oversized exports refuse.

Kestrel's history-clear action removes both stores. Chromium full-history removal
and explicitly listed removed URLs also update the imported archive through the
same operation queue and invalidate pending reviews. Chrome date-range removal
can omit URLs with older surviving visits; it does not prove complete archival
range deletion. The UI directs complete imported-record removal through Kestrel's
clear action. Partial storage failures report an error; unrelated state updates
cannot hide the warning, and successful full recovery clears it. The running
worker also includes unresolved status in initial browser state, so a newly
opened or reloaded History/Settings document receives the same warning. This
status is in memory; durable failed-deletion replay across a complete browser
restart is not implemented.

The actual native test found a production verification bug: Chrome storage may
reorder JSON object fields. Comparing serialized field order falsely reported
failed writes despite durable data. Verification and witnesses now compare JSON
values with stable object-key order while retaining array order and exact scalar
values. Tests distinguish key reordering from changed URLs, titles, dates, IDs,
provenance and record order. The failed `0888cee0...` receipt remains preserved.
Independent review also prompted stricter async-expiry checks, native display
compatibility, accurate truncated-export disclosure and partial-clear feedback.

The current ad-hoc bundle is
`986545bc63ff4032f7d7a575abcf1809af190bfaf3d9feccc3b9aa661df54dba`
at `.tmp/native-history-replay-host/Kestrel.app`. Its **11 actual native
phases pass** with matching before/after hashes and generated-profile cleanup:
review/cancel, keyboard apply, duplicates, legacy exclusions, portable export,
restart, Imported labels and narrow-window layout, a near-limit renderer review,
Chromium full-clear synchronization, a controlled storage-failure warning that
survives History reload and an unrelated state event, and recovery through the real Kestrel history
clear button followed by another restart. The storage failure is an explicit
in-memory API fault in the owned first-party worker, not a real disk failure.
Receipt: `.tmp/native-history-transfer-1794415900518/receipt.json`.

The current bundle also passes two real production Core-Keychain starts,
without test/legacy key files, with encrypted conversation readback and generated
profile cleanup. Its profile-scoped Keychain item remains; no key value was
exported. Receipt:
`.tmp/native-real-keychain-evidence-1794417103954-4666a174-5651-413f-8417-15bb20cd7c9a/receipt.json`.
This same-build Core result remains separate from Chromium browser Safe Storage.

The same current `986545bc...` bundle now also passes **six genuine Store
update phases**. Chromium's official callback returned `update_available` for
uBlock Origin Lite `2026.1110.1816`, replacing the original normal-Store
`2026.1103.1743` installation. Activation used a clean browser restart. Both
original generated Core conversations, normal-install provenance, JSON Formatter
function and extension-owned tab isolation survived activation and another clean
restart; candidate hashes stayed equal. Evidence is
`.tmp/native-history-replay-store-recovered-evidence/receipt.json`.

The generated fixture's original temporary folder had disappeared. Its preserved
test snapshot was revalidated and exclusively recovered at the original canonical
path: 1,717 entries / 77,639,393 bytes. Original Store receipts, checkpoint and
backup stayed unchanged, and loader/test-profile guards passed. The recovery
helper initially invoked the loader with incorrect argument indexing; its failure
receipt remains preserved alongside the independent successful guard receipt.
The candidate then exercised the real Core and official Store flow above. This
is transparent recovery of generated test data, not a supported product browser
restore or real-profile migration. No extension version or provenance was edited.
The six-phase continuation is not by itself a complete 16-check Store parity
manifest or the full retirement manifest.

The separate predecessor `b53e2fb1...` passed all 11 of its then-current phases,
including the actual Cocoa Save As panel, completed download and original-data
readback: `.tmp/native-history-transfer-1794414983723/receipt.json`. That receipt
predates sticky-error feedback. The current automated canary explicitly reports
`nativeSaveDialogVerified=false`; it does not inherit the predecessor's dialog
observation. Preview, failure and narrow-layout screenshots were inspected.
Its layout follows the existing Settings rows and labels, without a new design
system or dependencies.

The CI workflow now runs the history canary on a separately copied owned
candidate and uploads only receipts and screenshots. The broad history implementation passes **3,211 tests / 343 files**, with the same two
ownership-mutation skips, in 109.04 seconds. All workspace type checks, source
syntax/diff checks, CI YAML parsing, production-secret scanning and dependency
policy checks pass. Production dependency auditing reports no known
vulnerabilities. The reviewed development-only advisory exception remains
explicit and expires December 1. Logs are `.tmp/native-history-replay-full-unit.log`,
`.tmp/native-history-replay-types.log`, `.tmp/native-history-replay-secret-scan.log`,
`.tmp/native-history-dependency-policy.log` and
`.tmp/native-history-production-audit.log`. The aggregate local `verify` command
was not rerun because its native default build path is the preserved user-used
bundle; separate candidate builds, focused native workflows and remote CI keep
that boundary intact. New exact-head CI remains separate.
Published `4e1e928c` passes Core, packaged Desktop and all four CodeQL
analyses. Its verified native artifact has eight matching-candidate receipts
covering 93 passing phases, including the new 11-phase history workflow. The
separate system-configured cookie job fails at second-start `home-ready` after
its first encrypted-cookie phase passed. Both app exits are clean. Its coarse
14.795-second failure does not establish a Keychain fault or a specific target
lifecycle cause. Evidence is
`.tmp/ci-4e1e928c-evidence/system-receipt.json`; native receipts are under
`.tmp/ci-4e1e928c-evidence/native-receipts/`.

The cookie canary now reacquires only its generated profile's exact first-party
Home URL and confirms the evaluated target remains live. Within its existing
30-second deadline, it retries only internally classified target/session/context
disappearance on the relevant read-only protocol operations. Transport errors,
unknown errors, assertions, cookie creation and all security checks remain fatal
or unchanged. Diagnostics retain bounded method/code/reason enums and Home
suboperations, without raw protocol messages, URLs, payloads or child output.
Twenty focused synthetic cases pass; the historical CI failure's cause remains
unconfirmed. This follow-up changes the canary, not the app bundle.

A fresh isolated local browser-storage check was justified by the Mac's verified
November 9 reboot after the earlier November 8 stall. It confirmed system policy,
no mock switch, exact Home readiness and disabled CLI discovery, then failed at
`seed:create-tab` with no cookie response and app exit 2. The computer tool timed
out inspecting the owned window; no protected dialog was operated. Receipt:
`.tmp/native-real-browser-storage-1794419273841-0b978c02-dc33-4679-87b1-dbc702e9eb64/receipt.json`.
The generated profile remains private. Local protected browser acceptance stays
open; no shared Keychain item, ACL, clone or system security service was changed.

Published predecessor `e5826263` passed all three CI jobs and four CodeQL
analyses. Its verified artifacts contain seven shared-candidate receipts with
82 phases and, on a separate candidate, two system-configured encrypted-cookie
restart phases. The latter explicitly records
`systemKeychainCustodyVerified=false`. Neither proves local browser credential
acceptance, a Store upgrade, signing continuity or canonical cutover.

No user profile or canonical app was replaced. The reserved `c7015edb...` bundle
remains unchanged; its earlier PID is no longer present and was not closed by
this work. Real browser credential and local Keychain acceptance, real-profile
activation/rollback, consolidated Store parity, Developer ID signing/notarization
and canonical Electron retirement remain open.

## Previous checkpoint — browser storage diagnostic and broker isolation, 2026-11-08

The desktop broker previously dropped the explicit provider-discovery opt-outs
used by disposable-profile tests. Its environment now preserves the existing
four runtime strings and only the exact string `1` for the subscription-CLI and
local-model discovery opt-outs. Ambient credentials and other configuration
remain excluded. Four compiled Foundation fixture cases cover the whitelist,
normal behavior, rejected values and normalization. The actual native runtime
also confirms subscription CLI discovery stays disabled in this test profile.
Forwarding the local-model flag alone does not establish every model route's
behavior.

The fresh development bundle is
`367a1417a7fa990d8a4f59d77b71633d546d379429ab388bd8baa7b381257030`
at `.tmp/native-browser-storage-host/Kestrel.app`. It passes all 16 native
Settings phases. A byte-identical, separately owned candidate passes two real
Core-Keychain starts with encrypted conversation readback and no test/legacy
key files. Receipts are
`.tmp/native-browser-storage-settings-evidence/receipt.json` and
`.tmp/native-real-keychain-evidence-1794178983168-8bd28159-a9f1-4001-8aee-e799009ef3c8/receipt.json`.
The full suite passes **3,150 tests / 340 files**, with the same two ownership
skips, in 113.09 seconds, and all workspace type checks pass. Logs are
`.tmp/native-browser-storage-full-unit.log` and
`.tmp/native-browser-storage-types.log`.

The new `test:native-real-browser-storage` diagnostic requires explicit opt-in
and a separate guarded candidate. It creates a private generated profile,
isolates Core with a generated test key, and selects Chromium's system policy
while checking the effective command line has no mock switch. It seeds one
loopback-only persistent HttpOnly cookie once, disables reseeding before
shutdown, and requires encrypted database rows plus cookie readback after a
clean restart. A passing diagnostic would establish encrypted-cookie persistence
under that configuration; it would not independently prove system Keychain
custody, password storage, migration or signing continuity. Its receipt says so
explicitly and is not a retirement-gate receipt.

**The local browser-storage diagnostic has not passed.** The latest attempt
verified the system policy, absent mock switch and discovery opt-out, then
failed at `seed:create-tab` with no cookie response. The owned app exited with
code 2. Receipt:
`.tmp/native-real-browser-storage-1794177950869-cf83f035-3623-4d9f-9e82-973d65d7bde1/receipt.json`.
A read-only call-stack sample taken while that owned process was alive showed
a Chromium worker waiting in `SecItemCopyMatching` / Security.framework. The
user reported no prompt appeared. Metadata-only checks found the default
Keychain unlocked; they do not establish why this lookup waits. No Keychain
values were exported and no shared item, authorization setting or code-sign
clone was changed. Failed generated profiles remain private for diagnosis.

A separate macOS CI job now runs the same diagnostic on a fresh hosted runner
and uploads only its sanitized receipt. Its result must be observed at the new
exact commit; it cannot clear the failed local acceptance or signing gates.
Published predecessor `6fc15cf5` passed both CI jobs and all four CodeQL analyses.
Its downloaded candidate has seven candidate-bound receipts covering 82 phases;
those remain predecessor evidence, and Store acceptance was not requested in
that CI run. No canonical app or user-used native window/profile was replaced.
Real-profile and browser credential migration, a published Store upgrade,
Developer ID signing/notarization and canonical cutover remain open.

## Previous checkpoint — explicit Chromium Keychain release policy, 2026-11-08

The native builder now selects `KESTREL_NATIVE_RELEASE_BUILD=0/1` explicitly
for both host and helper compilation, separately from `NDEBUG`. Release builds
remove Chromium's `use-mock-keychain` switch. Development builds retain their
mock default; explicitly requesting `--kestrel-real-keychain` also removes a
conflicting mock switch. Previously, release signing alone did not change this
policy. A CEF-independent switch mutator is shared by the actual browser
configuration and compiled development/release fixtures. Missing or invalid
compile policies fail compilation. A sanitized startup marker records the
selected policy; it does not prove access to a system Keychain item.

The real-Core-Keychain canary now accepts a separately named, canonical owned
candidate under `.tmp`, refuses the reserved default bundle and any running
matching executable, and rejects linked, writable or malformed paths. It always
creates its own private profile. Signal handling terminates only its child and
uses bounded cleanup; interrupted runs cannot become passing receipts. Eighteen
candidate-boundary cases and three compile-policy tests pass. An independent
static review found no actionable issue.

The newly built development candidate is
`b32484e72fa48e53214f099e05fd18e283ec09af1f69d908dd5567dba4c10822`
at `.tmp/native-keychain-policy-host/Kestrel.app`. Two actual native starts
passed the production `NativeCoreProfileKeyStore::GetOrCreate` /
`SecurityFrameworkKeychain` path. A generated conversation decrypted after
restart, its unique payload stayed absent from raw database/WAL bytes, and no
test or legacy key file existed. The generated profile was removed; its own
random-path Keychain item remains, with no value exported. Evidence is
`.tmp/native-real-keychain-evidence-1794007418871-d7799a23-c199-4b3d-a521-f355134b8a48/receipt.json`.
This proves same-build Core key custody, not Chromium cookie/password storage,
release-signing continuity or real-profile migration.

The same bundle passes 16 native Settings phases, including last-window
close/reopen with the same Core, and nine generated bundled handoff phases.
Their hashes match before and after. Evidence is
`.tmp/native-keychain-policy-settings-evidence/receipt.json` and
`.tmp/native-keychain-policy-handoff-evidence/receipt.json`; the latter simulates
picker replies. The Settings runtime log confirms the expected development
`selected=mock` browser policy. No real Chromium Safe Storage acceptance or
Developer ID/notarization result is claimed by the compile matrix or these
Core tests. The earlier Store and Cocoa-transfer evidence below belongs to its
recorded candidate, not this new bundle. No canonical app was replaced.

The same candidate reopened the retained genuine normal-Store fixture and passed
five function, tab-isolation, provenance, Core-preservation and restart phases.
The official update callback returned `no_update` for uBlock Origin Lite
`2026.1103.1743`; JSON Formatter remained `0.10.2`. Evidence is
`.tmp/native-keychain-policy-store-update-evidence/receipt.json`, with unchanged
candidate hashes. The run deliberately reports incomplete/exit 2 because no
published version upgrade occurred; no version, receipt or install provenance
was edited to turn it into an upgrade.

The final full local suite passes **3,146 tests / 339 files**, with the same two
ownership-mutation skips, in 128.95 seconds. All workspace type checks, source
syntax/diff checks and production-secret scanning pass. Logs are
`.tmp/native-keychain-policy-full-unit.log`,
`.tmp/native-keychain-policy-types.log` and
`.tmp/native-keychain-policy-secret-scan.log`. New-head CI remains separate from
the previously green `c0f53334` checks. Real browser Safe Storage acceptance,
real-profile/credential migration, Developer ID signing/notarization and canonical
cutover remain open.

## Previous checkpoint — native picker metadata and on-screen handoff, 2026-11-06

The first actual native handoff acceptance test exposed a failure after a valid
review: choosing a profile in Cocoa added `com.apple.macl` access metadata to the
source folder. Its change timestamp moved while its identity, permissions, size,
mtime, database and project registry stayed unchanged. The worker treated that
folder ctime as a data change and refused apply before creating a destination
manifest or database. The current selection stayed intact. A lookup-only generated
key probe succeeded, separating this failure from a missing destination test key.

The source witness now tolerates **only the source folder's ctime** changing.
Canonical spelling, held/named directory identity, ownership, private mode, size
and mtime remain pinned. Registry presence and its complete file snapshot,
including file ctime, are unchanged. Recovery compares existing witness formats
with the same narrow normalization, preserving prepared-manifest compatibility.
No security attributes are removed or modified. Regression tests exercise a
ctime-only metadata change after review and during prepared/published recovery;
changed root identity/mode/size/mtime and file replacement still refuse. An
independent bounded source review found no actionable issue.

A fresh ad-hoc candidate,
`dc36b35d724164578807475f23332df0b7121078bb62b9f72330be87292cdb58`,
built at `.tmp/native-project-metadata-host/Kestrel.app`. The actual native
transfer menu, Cocoa source picker, count review and explicit apply passed after
a controlled ctime-only source-folder change. A real app restart showed the
imported conversation with its project ID retained and no folder authority.
Settings then showed the project awaiting reconnection; the operator used its
Choose folder action and the real Cocoa panel to select a new generated folder.
The ID, name, instructions and timestamps survived. The previous-profile native
action and a second restart restored the original conversation. New work in the
imported profile remained present, inherited scheduling authority stayed cancelled,
and source database/key/registry bytes stayed unchanged. All **six** phases pass
with matching candidate hashes in
`.tmp/native-project-metadata-ui-acceptance2/receipt.json`. Reconnected-project
and rollback screenshots were inspected. Data, keys and profiles were generated
for this test; this is not real-profile activation or real Keychain evidence.

The expanded checked-in UI canary waits for that actual operator flow and follows
the owned Settings document when it opens in another Chromium tab. It records
sanitized failure stages and exercises ctime drift after native review. Earlier
failure receipts remain: the first `54863116...` run found the production ctime
bug; the first `dc36b35d...` run transferred and connected successfully but the
harness looked for the Settings heading in its original Home tab. No success is
credited for either failed receipt. The generated diagnostic fixture from the
first failure was retained privately before its owned app was stopped.

The same `dc36b35d...` candidate separately passed **16 actual native Settings
phases**, including two independent Settings documents, guard refusal for system
changes, computer-use opt-out, custom Home image/search restart persistence and
last-window close/reopen with the same Core process. The smoke now waits for the
new document's bridge after both CDP reattachments, before its direct API call.
This uses the existing startup condition and budget; requests/assertions were not
made optional or retried. Evidence is
`.tmp/native-project-metadata-settings-evidence/receipt.json`.

The generated protected-worker handoff canary also passes nine phases, and the
imported legacy-conflict/context/provider canary passes eight on this same bundle.
Their before/after hashes match. Evidence is
`.tmp/native-project-metadata-handoff-evidence/receipt.json` and
`.tmp/native-project-metadata-context-evidence/receipt.json`; the picker replies in
those two separate Node/Core canaries are simulated. No test-owned candidate
process remains after all four workflows.

The full local suite passes **3,123 tests / 337 files**, with two existing
ownership-mutation skips, in 109.08 seconds using two workers. All workspace type
checks pass. Supporting logs are
`.tmp/native-project-metadata-full-unit.log` and
`.tmp/native-project-metadata-build.log`. These workflow receipts are not a complete
26-gate retirement manifest.

The same bundle also received fresh official Store installations in a new
generated profile. JSON Formatter `0.10.2` and uBlock Origin Lite
`2026.1103.1743` installed through the real native confirmation sheets. Home,
Settings and Store shared one native window. Content transformation,
extension-created tab create/update/close, the isolated toolbar popup,
Chrome-manager disable/re-enable and a full restart passed. Of 19 recorded
phases, **17 pass**; the two full-parity aggregate entries remain incomplete
solely because the official update callback returned `no_update`. No published
version upgrade occurred. Normal-install provenance, unchanged candidate hashes
and the retained generated update checkpoint are recorded in
`.tmp/native-project-metadata-store-evidence/receipt.json`. Store, popup and
post-restart function screenshots were inspected; the cropped Settings image
does not establish that page's visual layout. The owned app exited cleanly.

Published `98d4a38c` passed all four CodeQL analyses. Both its CI unit steps
passed 3,122 tests and skipped the same two ownership cases, but one test
exceeded its five-second budget while running three independent encrypted
transfer fixtures in a loop. Those unchanged scenarios now use separate
`it.each` cases, each retaining the standard budget and cleanup. The focused
file passes all seven tests. The final full local suite passes **3,125 tests /
337 files**, with the same two ownership-mutation skips, in 114.56 seconds;
Core type checks pass. Logs are
`.tmp/native-project-case-isolation-full-unit.log` and
`.tmp/native-project-case-isolation-core-types.log`. Production source and the
`dc36b35d...` bundle are unchanged. Neither failed CI job reached native
Settings verification. New-head CI remains separate evidence.

Published predecessor `45a76364` passed both full CI unit steps, all four CodeQL
analyses and the Desktop/packaged-arm64 job. Its
[Core job](https://github.com/arnavsri993/kestrel-agent/actions/runs/42268138730)
failed in the Settings smoke after last-window reopening: it immediately called
`window.kestrel.request` on the new document before bridge readiness. The explicit
wait now passes the entire local Settings flow above. Earlier `0faf643a` unit
timeouts and the separate fixture fix remain recorded below. New-head CI is not
credited in advance.

The user-used `c7015edb...` app/window/profile stayed untouched. Transfer GUI
actions targeted the owned candidate after checking its PID and unique generated
conversation label. Store approvals targeted the exact candidate path while its
runner awaited the corresponding extension, then verified the installation in
its generated profile. No canonical app was replaced. Real-profile acceptance,
protected-key continuity, Store upgrade, signing/notarization and cutover remain
open.

## Previous checkpoint — authenticated native project handoff, 2026-11-06

The native transfer path now reviews project links with conversations and memory.
The private worker reads the source project registry without probing its folder
hints, preserves literal IDs, names, instructions and timestamps, and binds that
metadata to the authenticated database plan. A separate encrypted manifest is
created in `prepared` state before database publication and becomes `ready` only
after source and destination verification. Existing version-1 database plans,
receipts and recovery journals remain unchanged.

The native selection registry records an opaque handoff identity before applying
a transfer. Startup passes the selected identity through the private broker and
requires its authenticated, root-bound ready manifest before opening Core's
database. Project identities remain pending with no folder authority, including
across restart. An unexpected, missing, corrupt or incomplete manifest refuses
startup rather than silently discarding those identities. Legacy profiles without
a handoff remain supported; an unexpected handoff file is refused.

Settings lists projects to reconnect. Only a trusted native folder selection can
connect a pending ID; imported paths confer no access. Reconnection preserves
saved metadata and records an encrypted intent before writing the folder grant.
Restart recognizes only an exact already-written grant or the unchanged prior
file. It never synthesizes a grant from an interrupted intent. Removing a pending
project records that choice and prevents reappearance while retaining its chats.
Ordinary Add folder refuses an identity collision and directs the user to the
existing reconnection action.

Interrupted transfers now receive an authenticated read-only project review before
a separate recovery approval. An older preparation without a manifest can receive
one only through a fresh review of its original source and existing independent
keys. Stale source/registry, changed files, wrong keys/identities, expired approvals,
and corrupted metadata refuse conservatively. Prepared files are retained on
failure, including a failure before any database journal exists; those journal-free
preparations cannot be automatically recovered or activated. Selection/rollback
retain the full reviewed identity map, and activation waits for confirmed private
worker shutdown.

The manifest binds to the canonical root path and inode. Raw copies to another
root are not a tested restore mechanism. Backup inventory includes the encrypted
file; a verified restore/rebind product flow remains open. Filesystem witnesses
and private named-path compare-and-replace coordinate this process, not hostile
same-user writers. Whole-selection rollback/deletion is not detectable without a
separate monotonic protected authority.

The final full suite passes **3,121 tests in 337 files**, with the same two existing
ownership-mutation skips, in 111.05 seconds using two workers. All workspace type
checks pass. Compiled production selection/preview fixtures pass 49 checks. Seven
recovery checks include actual worker SIGKILL, wrong keys, corrupt manifests,
source changes, expiry and a failure before journal creation.

Separate ad-hoc native candidate
`54863116f43141bc020cb456d05544730123be69ef32d994043a24d9e6af77ee`
at `.tmp/native-project-handoff-host/Kestrel.app` builds successfully and passes
nine generated-fixture canary phases: source seeding plus eight bundled
transfer/startup/reconnect/cancellation/restart/removal/refusal phases. Five startup
refusals cover wrong ID, omitted ID with unexpected manifest, corrupt/missing
metadata and a valid prepared-state manifest; none changes database bytes. The
candidate hash matches before/after, and no owned process remains. The existing
legacy-conflict/context/provider canary separately passes eight bundled Core
phases on the same candidate, with matching hashes. Picker replies are simulated
over the real private pipe. This earlier canary set did not launch it as a native
window or install it; the later UI failure on that candidate is recorded above.

The actual AST-extracted Settings function and current source CSS pass seven
headless Chromium phases with no page errors; desktop and compact screenshots
were inspected. That component harness uses a mocked bridge and is not native or
full-app evidence. An independent bounded source review found no actionable issue.
CI now runs both new canaries and uploads only their receipts and UI screenshots.

Initial failure receipts remain preserved. The bundled harness initially assumed
that a tool-level folder denial would set the whole RPC to failure, and that an
explicitly removed project would remain visible through the ordinary entity
getter. It now checks blocked/failed execution with no returned file content and
the retained deleted-row tombstone. The prepared-state probe was also corrected
to use its own valid inner identity before refusal, then rerun on a fresh fixture.
A worker EOF test now gates a real asynchronous probe: a synchronously invalid
same-source/destination request can correctly reply before EOF. These are test
corrections; production assertions, global timeouts and skips were not relaxed.

Final receipts and logs are
`.tmp/native-project-handoff-evidence-reviewed/receipt.json`,
`.tmp/native-project-handoff-context-evidence/receipt.json`,
`.tmp/project-reconnection-settings-source-css-final/receipt.json`,
`.tmp/native-project-handoff-full-unit.log`,
`.tmp/native-project-reference-ci-fixture-full-final.log`, and
`.tmp/native-project-handoff-workspace-types.log`.

The first handoff CI run at `0faf643a` passed all four CodeQL analyses but
[failed both macOS test jobs](https://github.com/arnavsri993/kestrel-agent/actions/runs/42266137954)
at the same five-second project-reference fixture timeout. Each job passed the
other 336 files and 3,120 tests, with two existing skips; downstream native product
checks were not reached. The limit fixture now commits 501 distinct project
sessions in one transaction and retains one authenticated encrypted message plus
500 empty drafts. It still refuses the 501st identity, preserves source bytes,
and leaves the destination empty under the unchanged five-second budget. Its
focused local case takes 1.14 seconds. The corrected full local suite passes
3,121 tests/337 files in 111.05 seconds; database type checks pass. Runtime source
and the `54863116...` candidate are unchanged by this test-only correction. New-head
remote success is not credited in advance. The interrupted intermediate local
attempt and the unauthenticated draft-only fixture failure remain in ignored logs.
The final fixture includes authentication; no source validation was weakened.

Published predecessor `6f11d1b2` passed both full
[CI jobs](https://github.com/arnavsri993/kestrel-agent/actions/runs/42229645819),
required CodeQL and all four language analyses. Native artifact SHA-256 is
`f820df68136545e022468c66384dc9ddd3d0bdeba983c7b9edc533c9a900292b`.
Its six candidate-bound receipts contain 73 passing phases on candidate
`21ac108b8b5d8726d6bd778f3026a6e883eacd06c0c230e9801ef3469f6d31a0`.
The two-phase headless component receipt has no candidate binding. The separate
extension fixture records 11/16 checks and full parity false; the product run did
not request Store installation/parity. These predecessor results do not establish
CI success for the new handoff changes, current native UI acceptance, a published
Store upgrade, signing or canonical cutover.

The user-used `c7015edb...` bundle/window/profile remain untouched, and
`/Applications/Kestrel.app` remains the existing Electron app. No real source
apply/activation, native transfer/reconnect dialog, Keychain continuity, signing
or canonical installation is credited for this checkpoint.

## Previous checkpoint — pending project identities, 2026-11-06

Core now accepts an explicit host-owned `pendingProjectIds` inventory separately
from folder-backed projects. The optional inventory defaults to empty. IDs are
bounded to 500, validated using the existing literal project-ID contract, unique
and disjoint from configured projects. The supervisor validates the original
value before cloning or spawning, and the worker validates before opening SQLite.
Strings and sparse arrays are refused rather than normalized into valid input.

A pending session keeps its project ID while losing its workspace root, including
when another grant covers that old folder. Forks and child agents preserve the
identity and inherited private/incognito mode without acquiring a root. Workspace
tools, attachments and undo also refuse subsequently stored stale roots. Pending
sessions send neither Honcho recall nor capture requests, including global-memory
fallbacks. Ordinary sessions retain their existing Honcho namespace behavior for
stored unavailable or symlinked roots. Memory sync leaves existing explicit
pending project entities unchanged and creates or revives no missing/deleted ones.

At this historical foundation checkpoint, the native transfer controller did
not yet publish a durable reviewed inventory before first startup. A transferred
startup could still detach unknown IDs and soft-delete unmatched project entities.
The authenticated handoff integration described above addresses that missing
connection; the original foundation canary described below supplies its own
trusted bootstrap metadata and remains separate evidence.

Runtime source `fbbb0cd8` built separate ad-hoc candidate
`389d0ff80056ab44eadeb7600490fd14e1385482626ebbc5a20e0355aae0c40d`
at `.tmp/native-pending-project-host/Kestrel.app`. The final full suite passed
**3,054 tests in 329 files**, with two existing ownership-mutation skips, in
91.15 seconds using two workers. Workspace type checks and final agent-core and
Core-service type checks passed. The candidate was not opened as a desktop window
or installed. The user-used `c7015edb...` bundle was rehashed unchanged afterward.

The checked-in `test:native-pending-projects` generated-fixture canary passed
**six actual bundled Node/Core phases**: independent-key encrypted transfer,
invalid bootstrap refusal before child/database mutation, first startup and
private forks, restart and unchanged entity/tombstone preservation, an explicit
host grant to a new folder under the same ID, and ordinary revocation. The
bootstrap inventory and reconnect grant are supplied by the test; it does not
exercise a persisted manifest, native transfer UI or Cocoa reconnection picker.
The existing imported legacy-conflict/context/provider canary separately passed
**eight** bundled Core phases with simulated picker replies on this same candidate.
Both receipts retain its exact before/after digest and no owned Core remains.

The first new-canary attempt passed its first five phases but used the ordinary
entity getter, which intentionally excludes deleted rows, to inspect the final
tombstone. Its failure receipt is retained. The harness now checks both ordinary
retrieval absence and the stored deleted-row status; a fresh fixture passed all
six phases without a Core change. Evidence is in
`.tmp/native-pending-project-final-evidence/receipt.json`,
`.tmp/native-pending-project-context-evidence/receipt.json`, and
`.tmp/native-pending-project-final-unit.log`.

Published predecessor `9bf2f937846e1060f4326fb77549cd17475914f7` passed both full
[CI jobs](https://github.com/arnavsri993/kestrel-agent/actions/runs/42164275211),
required CodeQL and all four language analyses. The downloaded native artifact
matches GitHub SHA-256
`dc4489a4989840ab48f2f7ca310a66013ed5aebdcce9f811bcd98b79caf19109`.
Five native receipts contain **67 passing phases**, all retaining candidate
`8ae5d40d9edc5bb7e651896f64a479163a5b987f30a050c91f57e55af37d2143`.
Its native Home and companion screenshots were inspected. The separately
checksummed desktop artifact's full-app Kanban desktop/compact screenshots were
also inspected. The headless component receipt is separate and has no native
candidate binding. The native product run did not request Store installation or
full extension parity. The separate compatibility fixture records 11/16 checks;
it is not full desktop Store parity evidence. These predecessor results do not
establish CI success or on-screen acceptance for the newer pending-ID candidate.

## Previous checkpoint — route input and native admission, 2026-11-05

Runtime source `55eefea9` builds separate ad-hoc native candidate
`b2f08d827f5ffb92899175cbab3aafca3d2c9022b1b0bfb5405b9cc54c8ab634`
at `.tmp/native-route-interaction-host/Kestrel.app`. Workspace type checks,
**3,043 unit tests in 328 files** and 65 focused configuration/workspace/canary
checks pass. The full run used two workers and took 99.92 seconds, with the same
two existing ownership-mutation skips. Its actual bundled Core passes eight
imported-profile/context/provider phases; picker responses remain simulated.
The user-used `c7015edb...` bundle stayed unchanged. This candidate was not opened
as a desktop window or installed into `/Applications`.

CI on installer commit `31e90db9` passed both unit suites and all CodeQL checks,
but failed two interaction checks. In the desktop Kanban flow, the intended
button was visible and enabled while `#browser-viewport` intercepted the click.
An isolated React/Motion reproduction showed that interrupted route re-entry
can leave a present Work page with `pointer-events: none`. That reproduces the
failure signature; it does not prove every detail of the original CI incident.
Shared app pages now derive pointer, keyboard inertness and accessibility
presence from `useIsPresent`, separately from their visual animation. Existing
opacity/translation timing, layout, typography and forwarded focus ref remain.

The checked-in `test:app-page-interaction` headless regression imports the actual
component and verifies 200 pointer activations, 200 keyboard activations, 25
retained-exit checks, normal/reduced motion and reloads. Each activation checks
its resulting counter. It produced no page errors. The full Kanban smoke also
repeats Command Center/Work returns with both motion preferences and keeps real
pointer, focus, drag, persistence and compact-layout assertions. On failure it
now saves bounded geometry, hit-test, presence and visibility diagnostics plus
an owned-window screenshot. No force click or timeout relaxation was added.

The native failure occurred while revoking a generated workspace after a full
restart. The relay masked the original exception, so the exact historical cause
remains unproven. Startup status reads can hold `activeCoreRequests`, and a
headless controller reproduction confirms that this rejects reconfiguration
before Core stop or mutation. A local admission-only error now preserves that
known static busy result. Spoofed strings/names/codes and arbitrary errors stay
masked. Errors after admission lose retry authority, including nested errors in
start, stopped-Core operations, mutation and recovery paths. Admission conditions,
restart/exit guards and operation timeouts are unchanged.

The workspace canary retries only the exact pre-mutation busy result, at most
20 times with a 100 ms gap, and records the count. It never retries generic,
transport or lifecycle failures. Exhausted contention still fails. Source-file
preservation and denied access after revocation remain required.

Current local evidence:

| Evidence | Observed result |
| --- | --- |
| `.tmp/native-route-interaction-unit.log` | 3,043 passed, two existing skips |
| `.tmp/native-route-interaction-types.log` | Workspace types passed; final main-process check also passed |
| `.tmp/native-route-busy-final-focused.log` | 65 focused checks passed |
| `.tmp/browser-app-page-final-evidence/receipt.json` | Actual component: 200 pointer and keyboard activations, 25 exit checks, no page errors |
| `.tmp/native-route-interaction-build.log` | Separate native build passed; two existing compiler deprecation warnings |
| `.tmp/native-route-interaction-runtime-evidence/receipt.json` | Eight real bundled Core phases; simulated pickers |

New-head full-app CI remains separate from these local results. The headless
fixture does not prove the complete Kestrel interface, native on-screen workflow,
manual assistive-technology use or canonical installation. Release signing,
real-profile acceptance and the remaining native retirement gates are still open.

### Preceding installer checkpoint

The native installer now stages a reviewed candidate on the target volume and
retains the previous bundle under a private recovery transaction. It no longer
uses the general Electron installer or moves the previous canonical app to Trash.
Existing signing, notarization, all **26** retirement receipts and semantic native
Store parity checks remain mandatory before replacement. The same fixed checks
run on the staged copy and installed candidate. This change does not waive
canonical on-screen evidence or authorize an actual local cutover.

The previous app is retained by same-volume rename under
`.Kestrel-cutover-backups/<UUID>/previous/Kestrel.app`. A private, bounded journal
is written and synced before replacement; its path is printed before copying.
Failed adoption, installed validation or registration attempts restore the
previous known bundle when possible and retain the candidate for inspection.
Changed or uncertain state is preserved with a recovery path and the primary
failure. No profile, credential or project data is copied, reset or merged.

Native installation, explicit rollback and the existing development installer
share a process-lifetime coordination guard. An exclusive loopback listener is
released by the kernel after process death, including death before a journal
exists. It accepts no application data; an unrelated local service or target-hash
port collision causes conservative refusal. [Node documents exclusive listener
binding and address-in-use errors](https://nodejs.org/api/net.html#serverlistenoptions-callback).
The development installer refuses an existing native or ambiguous canonical app,
preventing an ordinary Electron refresh from reverting a completed native cutover.

Both installers inspect bounded private recovery metadata before starting.
An unfinished replacement blocks another install until explicit recovery. When
the original bundle is still present and no previous-bundle backup exists, only
the journal can reconcile to a terminal state, preserving its prior state and
reconciliation time. Known bounded private temporary journal files from a crash
before the first journal are retained. Unknown or unsafe files remain refused.
The recovery tree has indexing exclusion markers, and app cleanup excludes the
entire tree and aliases into it, including direct Trash operations.

The installer refuses observed running canonical processes and checks again
immediately around replacement. The guard coordinates participating installers;
process/path checks are snapshots and cannot atomically exclude an independent
launch or filesystem writer. Bundle fingerprints cover paths, types, modes, file
bytes and link targets. They do not attest ACLs, extended attributes, ownership or
timestamps; retaining the original by rename normally preserves that metadata.

Explicit rollback requires the retained journal and a separate acceptance:

```bash
KESTREL_ROLLBACK_NATIVE_CANONICAL=1 node scripts/install-native-chromium-macos.mjs \
  --rollback '/Applications/.Kestrel-cutover-backups/<UUID>/transaction.json'
```

This command validates the known canonical target, private generated transaction
path, journal and bundle fingerprints; it refuses live canonical processes or
observed unexpected target contents. It does not restore or change user profiles.
The read-only cutover plan now reports the actual UUID backup layout, all existing
pre-install gates and semantic Store parity rather than overstating readiness.

Current local verification:

| Evidence | Observed result |
| --- | --- |
| `.tmp/native-cutover-transaction-unit-final.log` | 3,020 passed in 327 files; two existing skips; 89.30 seconds with `--maxWorkers=2` |
| `.tmp/native-install-real-bundle-evidence/receipt.json` | Four actual bundle-directory phases: copy/adopt/retain, explicit rollback, installed-check failure recovery and unchanged source/live hashes |
| `.tmp/native-cutover-plan-focused.log` | Three read-only planning checks, including refusal of synthetic generic receipts as Store parity |

The real-bundle directory test uses ad-hoc native package
`1a35920338b4bceff965d5c4a54d1f7842951c1350d990853a0ee7eaa43e1d49`
and previous package `752af684...`, copied into a private test directory. It uses
actual `ditto`, development `codesign` verification and process inspection, with
no app launch or LaunchServices registration. It does not establish Developer ID,
notarization, retirement acceptance or canonical installed-app behavior. Generated
copies remain private; both source packages and live `c7015edb...` are unchanged.
No app-runtime code changed in this installer batch, so those runtime artifacts
retain their earlier source boundaries.

Published predecessor `be5a8108` passed both CI jobs, required CodeQL and all four
language analyses. Its verified CI artifact contains 66 passing native phases on
one CI bundle. Earlier local native package checks passed 2,956 units, eight
bundled Core phases and a verified ZIP round trip. New installer-head CI is
reported separately on the pull request; the manual-only ad-hoc candidate
workflow is not a distributable release or a completed remote workflow run.

Real-profile apply/activation/rollback, workspace registry and broader browser/
account acceptance, an observed published Store upgrade, durable protected-key
continuity, Developer ID signing/notarization and canonical cutover remain open.
The user has no Apple Developer account yet. `/Applications/Kestrel.app` remains
Electron and the user's live native window/profile stay preserved. This is not
a release-ready claim.

### Preceding legacy-conflict checkpoint

Runtime source `e4eb51bf`, with test-only follow-up `173e4d9f`, builds the ad-hoc
native candidate
`752af684ffaafbb6a5ce697ae8c07b33bcd04179071ffee46de62466cb3d3e37`.
Workspace types and **2,938 unit tests in 321 files** pass, with two existing
ownership-mutation skips. The full controlled run used `--maxWorkers=2` and took
91.32 seconds. The preceding concurrent build/types/unit attempt had 17 timeouts,
including independent compiler and process-spawn timeouts; its failed log remains
preserved. No assertion, global timeout, subprocess budget or skip was relaxed.

The exact bundle passes **ten** large-profile phases, **29** bundled-worker
crash/recovery phases and **eight** imported-profile Core/context/provider phases.
Current and previous-binary candidate digests match before and after. The eight
Core phases use the real bundled Node owner with simulated picker responses;
they do not prove an on-screen Cocoa dialog.

Recognized historical schema-19 sources can now preserve conflicting legacy and
keyed job identities. Both authenticated original JSON and the observed SQL state
are retained separately in encrypted, non-operative records. Validation permits
only the known SQL mutable fields to differ and preserves unknown fields,
payloads and lease tokens. No runnable representative or retry budget is chosen.
The native transfer review reports encrypted histories and paused identities;
normal canonical-18 ambiguous snapshots still refuse transfer. Neither old
completion callbacks nor attempts to reuse either ID or logical identity can
restart that work. Unrelated jobs remain usable after restart and rekey.

The archive graph has an encrypted inventory manifest, strict bidirectional
references and source-separated opaque keys. Startup and external SQLite changes
validate the complete graph; normal writes use a validated cache. Public private-
state setters cannot replace the conflict records, manifest or secret. Missing
nodes, or removal of all fence rows while the manifest remains, refuse startup.
Archive byte/row aggregates are bounded before decryption, and operative jobs
are checked as a stream with a per-row bound.

Explicit owner/source deletion removes the matching archived payloads, identity
preimages and stale aliases while retaining opaque pause markers. A partial
purge preserves an unrelated member of the same conflict. The review distinguishes
retained histories from previously deleted histories. Tests cover reexport,
independent rekey, malformed graph/import refusal, external changes, identity
reuse, stale completions, source/owner purge, partial purge and oversized records.
The native count validation and disclosure text are compiled and exercised;
that updated dialog has not been observed in a desktop window.

Selected-file transfer retains its fixed 256 MiB serialized/250,000-row budget,
128 MiB raw aggregate, 8 MiB raw-row and 32 MiB serialized-row bounds. Ordinary
snapshots remain limited to 64 MiB/100,000 rows, with unchanged renderer/Core
frames. File workers have a 1,536 MiB V8 heap limit. The generated large case
preserves every 4 MiB record in an 80 MiB logical dataset, historical audits,
aliases, diagnostics and terminal budgets while excluding inherited claims.
Transfer plus independent-key recovery took 6,827 ms; peak sampled worker RSS
was 496.14 MiB. Refusal cases preserve source bytes and leave no destination.
The same worker also transfers purged pause markers under a third database key.

The real-profile read-only preview now **authenticates successfully**. It used the
already-selected source, the reviewed development envelope and the production
native decoder through anonymous local key pipes. Only a guarded private
copy was opened in SQLite; there was no Keychain lookup, key/content output,
apply, activation or destination database. Source/key metadata and candidate
hashes remained unchanged, the plan was cancelled, and temporary review files
were removed. The preview took 2,156 ms and sampled 410.13 MiB peak worker RSS.
Actual private counts remain in the local permission-600 receipt. This proves
read-only compatibility, not real-profile transfer, activation or rollback.

Current receipts:

| Evidence | Observed result |
| --- | --- |
| `.tmp/native-job-conflict-bulk-evidence/receipt.json` | Ten large transfer, conflict preservation, purge/rekey and refusal phases |
| `.tmp/native-job-conflict-recovery-evidence/receipt.json` | 29 phases across current canonical/legacy sources and journals created by the genuine previous `0f631a24...` binary |
| `.tmp/native-job-conflict-runtime-evidence/receipt.json` | Eight actual bundled Core phases: imported conversation decryption, normal provider/context work, both budgets retained and three identity guards |
| `.tmp/native-real-job-conflict-readonly-result.json` | Private real-source preview authenticated; source preserved; no apply/activation |

Published predecessor `8e812bc0` passed desktop/package CI, both unit-suite steps,
required CodeQL and all four language analyses. Core CI later failed the native
provider canary's shared completion counter. The refused attachment request did
return its expected ownership error, but the counter could also include other
provider work. The canary now uses a separate temporary route, proves that route
with a positive control and checks zero HTTP dispatch plus zero persisted runs
or messages for the refused request. A real independent completion during the
refusal is covered separately. Production attachment admission was unchanged.
The generated CI evidence upload now enables hidden paths with a bounded receipt,
image and diagnostic allowlist, excluding profile trees and keys. The published `c9a3061e` head subsequently passed both CI jobs and all CodeQL
checks; those remote results are distinct from later local changes.

The user-used native window remains on unchanged `c7015edb...`; the new candidate
was not launched as a desktop window or installed. `/Applications/Kestrel.app`
remains Electron. Real-source apply/activation/rollback, broader browser/assets
and real-account acceptance, an observed published Store version upgrade,
protected-profile continuity, Developer ID signing/notarization and canonical
cutover remain unfinished. The user has no Apple Developer account yet, and the
repository has no configured secret names for a remote signing path. Jules is
still unconfigured. This is not a release-ready claim.

### Preceding diagnostic and Home bundles

The preceding diagnostic follow-up is source `48d576d5`, exact ad-hoc bundle
`c7015edb844ed9b8295956005a96fbe1790578d458a8f099932aeb660239bac0`.
It passes 30 focused transfer tests, database types and eight actual bundled
worker recovery phases. A real read-only profile review found declared schema
19 and additional schema objects; the native transfer format supports schema 18.
That profile remains unsupported and was preserved without apply or activation.
The error now identifies a declared newer schema using bounded format metadata;
it does not claim authentication or bypass strict validation.

Reusing an earlier protected generated destination across the ad-hoc rebuild
also failed to unlock its native profile key. The cause is not established and
Keychain continuity remains unverified. A fresh protected destination starts;
the native dialog rerun was interrupted by manual browser activity and is not
claimed as observed. The broader Home/workflow proof below belongs to the
preceding bundle, not this diagnostic rebuild.

The candidate now uses checksum-pinned **CEF 156 / Chromium 156.0.8078.80**.
The Home settings validation batch at source `2e9afdf6` builds the ad-hoc native bundle
`6733e785477c0e29a855759a0e2a0f1194a7834a76029f68ec56cfb9f7a2ba4c`.
That artifact passes ten Home settings transfer phases, 27 native product
phases (including last-window close/reopen), six generated verification-code
phases, eight bundled Core recovery phases and five retained Store compatibility checks. The Store checks remain
incomplete for an actual published version upgrade. Candidate hashes match
before and after each run.

Home settings import is now a separate reviewed flow in native Data & reset.
It accepts a selected Kestrel export, offers only source-present categories,
checks current settings before applying, and supports a guarded short-lived
undo. Images stay inside the first-party worker; no Core frame limit increased.
See [the detailed checkpoint](#cef-156-and-reviewed-home-settings-transfer-2026-11-04).

At source `e2d574a0`, types and **2,875 unit tests in 316 files** pass, with two
existing ownership-mutation skips. The full `pnpm verify` attempt passes audits,
builds, native helpers, the 50 website checks and initial retained desktop flows,
but fails in the retained Electron browser sidebar-resize smoke when its target
closes. An earlier attempt timed out at the same resize check; a focused rerun
passed that point and failed later in physics dragging. The aggregate is **not
green**. All eight tracked screenshots were restored byte for byte.

The canonical installed app remains Electron. Broader browser/assets migration,
existing-profile and real account acceptance, a published Store version upgrade,
Developer ID signing/notarization and canonical cutover remain open. The signing
readiness probe still finds no Developer ID identity or notarization credentials.
This checkpoint is not a release-ready claim.

## Run and verify

```sh
KESTREL_NATIVE_VAULT_CEF_RUNTIME=/absolute/path/to/reviewed/cef-distribution \
  corepack pnpm dev:desktop:chromium
corepack pnpm build:native-chromium-host
corepack pnpm test:chromium-ui
KESTREL_NATIVE_TEST_APP="$PWD/.tmp/native-job-conflict-host/Kestrel.app" \
  corepack pnpm test:native-large-core-transfer
KESTREL_NATIVE_TEST_APP="$PWD/.tmp/native-chromium-host/Kestrel.app" \
  corepack pnpm test:chromium-native-auth
KESTREL_NATIVE_TEST_APP="$PWD/.tmp/native-chromium-host/Kestrel.app" \
  corepack pnpm test:chromium-desktop
KESTREL_NATIVE_TEST_APP="$PWD/.tmp/native-chromium-host/Kestrel.app" \
  corepack pnpm test:chromium-default-launch
# Requires an already-installed Ollama model that supports tools.
KESTREL_NATIVE_TEST_APP="$PWD/.tmp/native-chromium-host/Kestrel.app" \
KESTREL_TEST_LOCAL_MODEL="your-installed-model:tag" \
  corepack pnpm test:chromium-first-run
```

The desktop launcher requires the reviewed vault-enabled CEF distribution before
it starts a build. Development uses an isolated durable profile under
`~/Library/Application Support/Kestrel Native/Development Vault`. The old
`Development` directory remains available for recovery. The test commands own
disposable profiles and remove them on exit. The native desktop never opens or
imports the Electron profile. `dev:native-extensions` opens the isolated
extension workbench, which can run with stock CEF.

If the custom frame loses address-bar focus, open the already-built development
app with Chromium's built-in tabs and address bar. The Kestrel workspace and
local vault use the same development profile. Quit any instance using that
profile before opening it again.

```sh
open -a "$PWD/.tmp/native-chromium-host/Kestrel.app" --args \
  --kestrel-chromium-desktop --kestrel-durable-profile --kestrel-native-toolbar \
  --kestrel-cache-path "$HOME/Library/Application Support/Kestrel Native/Development Vault"
```

The portable credential broker no longer imports Electron. Electron supplies
its own secure-storage adapter explicitly; native development uses the
already-opened native profile key. `test:chromium-provider-store` runs the
bundled Node/runtime to verify encrypted credential persistence, secret-free
summaries, revocation, no second database key, and preservation of a real Core
conversation across provider storage and restart. This storage foundation does
not by itself prove native provider setup or public Keychain parity. The full
workspace unit suite has 1,725 passing tests at this checkpoint; typecheck,
native desktop/authentication smokes, and retained desktop setup/CLI safety
checks also pass. All remote checks passed at `777df42d` before this change.

For the live official marketplace canary, run:

```sh
KESTREL_NATIVE_TEST_APP="$PWD/.tmp/native-chromium-host/Kestrel.app" \
KESTREL_TEST_REAL_CHROME_WEB_STORE=1 corepack pnpm test:chromium-desktop
```

After `OWNED_CHROMIUM_STORE_READY`, inspect the visible candidate, choose
**Add to Chrome**, review Chromium's permission sheet, and choose **Add
extension**. This installs JSON Formatter only in the test's disposable
profile. The test observes Chromium's actual extension manager, closes the
entire app, restarts the same test profile, and requires the extension to
remain enabled. It also requires the installed extension to parse and render
an actual JSON response both before and after restart. It records target window IDs and runtime evidence under
`.tmp/chromium-desktop-evidence/`. An installed extension alone is not proof
of functional behavior or future updates.

## Native trust boundary

Ordinary pages do not receive `window.kestrel`, a CEF preload, or a native
query handler. Only the exact first-party document and top frame may connect
to the worker. Shared schemas validate renderer requests in both the worker
and Node broker.

The broker accepts its bundled native messaging executable only after macOS
kernel peer inspection confirms its UID, executable path, and owning browser
PID. The native-host manifest permits only the first-party extension origin.
A fresh per-launch secret signs a fresh challenge as an additional check
against unpacked-extension identity spoofing. The worker reads the private
launch configuration anew for every challenge, rather than importing a secret
into Chromium's persistent worker module cache. Shutdown removes this secret.
Delayed responses from previous connections cannot authenticate, disconnect,
or resolve requests on a newer connection. Sent actions fail explicitly after
a disconnect and are never replayed automatically.

One standalone Node Agent Core owns the encrypted development state. Pipes,
frames, pending requests, handshake time, and request time are bounded. The
native profile has a process lock before the generated UI is staged.

## Evidence and remaining gates

On 2026-10-28 the disposable native candidate passed actual Home and Settings
rendering, a real Core snapshot, native tab operations, ordinary-page bridge
isolation, full Core session restart, and clean shutdown. The live Store run
installed JSON Formatter `0.10.2` (`bcjindcccaagfpapjjmafapmmgkkhgoa`) with
Home, Settings, and Store sharing one Chromium window, then verified it was
enabled after a full restart. This evidence applies to the tested candidate,
not automatically to later builds or the installed canonical app. The
functional JSON rendering checks also passed before and after restart.
Native keyboard New Tab, Close Tab, zoom, and Kestrel's own panel collapse
control were exercised on screen. Home presents one conversation surface
while Chromium's companion is open.

The full native build, native authentication and restart smokes, workspace
TypeScript checks, and all 1,700 unit tests passed. An additional focused
regression run passed 25 tests, including browser-free module imports and
exact Store-origin matching. The initial dependency audit found vulnerable
Zod and website Next.js versions; these are updated to Zod 4.6.6 and Next.js
16.4.1, including the older transitive Zod copy. The production audit now
reports no known vulnerabilities. The full local `pnpm verify` command passed
at the prior checkpoint, including website and Electron compatibility flows;
that is separate from proving full native product parity. Remote CodeQL and
packaged desktop checks passed at `92293718`; Core CI stopped at its full
development dependency audit with 25 advisories. Vite, Vitest, the retained
Electron compatibility dependency, undici, and fast-uri are now patched too;
the full local audit reports zero vulnerabilities. All remote checks passed
at `063756b1`, including CodeQL, Core/website/security, and the packaged
desktop job. Later changes require fresh checks.

Native builds compile the peer inspector against headers from the same
checksum-verified Node archive as the bundled runtime. CI runs the new
Chromium desktop and native authentication smokes against its exact native
candidate, in addition to the historical host probes.

Core now routes visible tab listing, creation, navigation, selection, closing,
history, and download metadata through the authenticated native worker. The
visible tab tools exclude protected Kestrel and browser pages. The live Core
canary verified that an unapproved open request creates no tab, an approved
request opens and navigates a real Chromium tab, closing removes that exact
tab, and even an approved request cannot close the Kestrel UI. Cancellation,
disconnect, timeout, and single-owner response matching have focused tests;
sent operations are never replayed automatically. The focused native suite
now has 65 passing tests. Browser tab identities live in Chromium session
storage; a stale tool target cannot silently alias a different tab when Chrome
reuses numeric tab IDs after a full restart.

Core's current-context tool and the existing UI context request now read an
HTTP(S) main document through Chromium's scripting API in its isolated world.
The worker pins the main document ID before execution and checks that same ID
and URL afterwards, including same-URL navigation. It excludes editable and
private content, never reads form values, redacts credential-like text, and
removes URL queries and fragments before returning context. Core separately
validates and redacts the result. The live native canary verifies public text,
headings, links, sensitive field metadata, page-world isolation, and absence
of fixture secrets from both the UI and Core results. This does not yet read
cross-origin child frames or provide interaction references.

All 1,712 workspace tests and workspace TypeScript checks passed after these
changes. The native desktop canary also passed page reading, tab tools,
approval enforcement, durable restart, and clean shutdown on the new build.

Closing the last native window now leaves Agent Core running. Dock activation,
New Window, and Settings can create a fresh Chromium window; quitting still
owns the broker, Core, and browser shutdown sequence. The development
launcher's SIGTERM follows that same clean Quit path. To exercise window
recovery visibly, run `KESTREL_TEST_NATIVE_WINDOW_LIFECYCLE=1` with the desktop
canary, close the candidate's last window at its prompt, and reopen it using
the native app controls. The canary requires the exact same broker/relay/Core
PIDs before and after reopening and the saved conversation to remain visible.
This flow passed with the native close control and app reactivation. The
normal canary also exercises real Core history and download-list contracts.

Core now validates tab, history, and download metadata independently of the
browser host. It removes credential-bearing query/fragment values, rejects
privileged and credential-embedded URLs, and redacts text before returning
those observations to the agent. Malformed and oversized responses fail with
a fixed error rather than reflecting host data. All 1,716 workspace tests pass.
The live canary downloaded a real file using Chromium's download manager,
verified the exact bytes in its disposable profile, and verified that Core's
tab/history/download results omit the fixture URL secret. Test connections
use Playwright's `noDefaults` option so its download, focus, and media overrides
do not replace the native browser behavior under test.

The native desktop now uses the shared standalone Node Core supervisor,
rather than the historical one-shot relay. Core startup, bounded crash
recovery, request settlement, browser cancellation, and shutdown use the same
tested supervisor as the existing desktop. Core stdout is excluded from the
framed host protocol, and the native runtime bundle rejects Electron imports.
The live native canary killed only its verified Core child, observed a new
Core PID under the same relay, retained the same browser/Home and conversation,
and successfully used the existing Chromium tab after recovery. Native
authentication and clean child/secret shutdown passed with this supervisor.
The focused supervisor/native regression run passed 76 tests. In-flight
requests fail on interruption; recovery does not automatically replay actions.

The full local `pnpm verify` run passed at `6aeb89f8`. Its first attempt found a
payment test comparing a three-digit CVV against the entire serialized result;
the same digits can occur in a random field ID. The test now deliberately
creates that collision and checks emitted field values, while retaining blank
CVV and blocked-fill assertions. Both the focused autofill flow and the complete
verification run passed.

Native request deadlines now share Core's existing execution budgets. Agent
tasks retain their bounded 30-minute budget and transcription retains 125
seconds. The worker separately bounds initial connection setup and the outer
layers leave room for Core's cancellation response. Clock-based regressions
verify that authenticated and initially queued requests survive the old
40–45-second cutoff without replay. All 1,720 workspace tests, 69 focused native
tests, workspace TypeScript checks, a fresh native build, native authentication,
and the real native desktop/Core-recovery canary passed. This is transport
evidence; a full native provider-driven workflow is still a release gate.

The native first-party UI now routes provider account creation, updates,
removal, credential summaries/storage/revocation, and vendor CLI enablement
to the portable provider host. Provider changes acquire an idle-Core guard
before persisting anything; concurrent edits and active/background tasks
reject changes. Core stops before the accepted mutation and restarts with
the same database/key. A rejected mutation restores the previous runtime.
Existing vendor routes persist only their detected executable and enablement;
the selected vendor child receives its original home while Agent Core keeps
its private home. Ambient API credentials are never imported.

The visible native Settings canary added a loopback provider with an encrypted
header, discovered its model, and sent a prompt from Home. The real standalone
Core streamed and persisted the answer in the existing conversation UI. A
second held provider request finished after a concurrent credential change was
rejected without saving it. Account settings and the conversation survived a
full app restart. The opt-in `KESTREL_TEST_REAL_CODEX=1` canary also enabled the
existing official ChatGPT/Codex login through Settings, discovered entitled
models, and received a real `gpt-5.6-luna` response from the Home composer.
Receipts for candidate executable `5f4f1473` are retained in
`.tmp/chromium-provider-evidence-5f4f1473/` and
`.tmp/chromium-Codex-evidence-5f4f1473/`. The full unit suite now passes 1,735
tests. This does not verify every new sign-in/local-model flow, public
Keychain protection, or the installed canonical app.

Home now hands new tasks and conversation selection to the actual native
companion when it is open. The private extension uses a bounded, same-origin,
window-specific channel with validation, acceptance receipts, duplicate
suppression, and no persisted/replayed actions. Home waits for acceptance
before clearing a prompt. A busy companion rejects a competing prompt and
Home preserves that draft. The native canary verifies a Home task rendering
inside the actual Chromium side-panel target, then holds a real provider call,
rejects a competing draft, and requires the original task to finish. It also
passes full app restart. This was verified on candidate `00ed37ae`; the complete
unit suite now has 1,741 passing tests and workspace typecheck passes.

The live Chrome Web Store canary was repeated on that same `00ed37ae`
candidate after provider and companion integration. Chromium's real permission
sheet installed JSON Formatter `0.10.2`; it rendered an actual JSON page before
and after a complete restart. Home, Settings, and Store all belonged to native
window `1137455833`, with companion target
`A4AE3205F1926D3A19614DCE901017D0`. The combined provider, busy-task, download,
Core recovery, Store, and restart receipt is retained under
`.tmp/chromium-store-companion-evidence-00ed37ae/`. The canonical installed
Electron app and its existing user data remain preserved pending cutover.

### Native input and normal launch checkpoint

Candidate executable `5c1a9c91` passed real Core accessibility snapshots,
trusted Chromium click/type/key/wheel input, selection changes, consumed/stale
reference rejection, same-URL document replacement rejection, sensitive-field
refusal, and compressed screenshots decoded and independently checked in Core.
It also passed the provider/companion task, download, crash-recovery, and restart
canary. Evidence is retained in
`.tmp/chromium-actions-provider-evidence-5c1a9c91/`. Screenshots refuse editable,
private, embedded, and ambiguous content rather than exposing it. A review also
found that attributes past the traversal limit could hide private markers; such
nodes and descendants now fail closed, with regression coverage.

No-argument launch now selects the real native desktop and a private durable
Default profile, rather than opening the historical extension workbench.
Existing unrecognized data is preserved, and creating a separate profile needs
an on-screen choice. A test-only private temporary profile avoids touching the
user's real data. The no-argument smoke verified an authenticated worker/Core
bridge, first-party document load, durable key, restart, and clean shutdown;
document load alone does not prove React rendered. The first-run canary checks
the actual setup screens and a real subsequent task without setting onboarding
flags. Fresh-profile acceptance passed on 2026-10-29: all five rendered setup
screens, installed-model discovery and live verification, a guided task with a
real tool result, a separate Home prompt, and the persisted reply after a full
restart. The receipt and screenshots are in
`.tmp/native-first-run-evidence-cxGvhF/`; its complete-bundle fingerprint is
`92026063798d7967935d9a2244da70d27b4a7aed893a864eb8817472090ab917`.

Native sign-in now has guarded start/cancel handling through the official
provider flow and opens its approved provider URL in the native browser.
Deterministic tests cover cancellation, cleanup, busy-state protection, and
managed accounts; a new interactive login has not yet been visibly exercised.
Installed Ollama models are shown as choices separately from configured routes.
Local setup requires confirmed tool support and a real `/api/chat` response;
a text-generation response alone no longer establishes readiness for the guided
first task. Automatic runtime installation/model downloads remain unavailable.

Retirement acceptance now additionally requires a complete-bundle fingerprint,
separate gate receipts, and unchanged supporting artifacts. These are reviewed
attestations, not cryptographic proof that a workflow happened. The installer
also validates the staged copy against the evidence and its release signature
before moving any installed app. The current canonical on-screen gate still
requires a staged cutover/rollback implementation; `native-cutover-plan.mjs`
only describes that plan and makes no changes. No complete manifest has been
asserted for this candidate. The canonical installed app remains unchanged.

Release acceptance still requires the complete native product workflow:

- Provider sign-in and credential storage, local models, workspace/file
  operations, settings, approvals, and agent execution on the new host.
- Full Core browser automation beyond the verified visible tabs, snapshots,
  actions, and screenshots: isolated browsing,
  downloads, autofill, recovery, and functional extension/update
  checks on this exact window architecture.
- A tested, explicit profile transfer and rollback path that preserves the
  existing user profile and credentials.
- Packaged candidate validation and visible verification after updating the
  single canonical `/Applications/Kestrel.app`.
- Developer ID signing and notarization for public macOS distribution. This
  Mac currently has no Apple Developer account/certificate provisioned.

Unsupported native requests fail explicitly. The existing installed app and
its data remain preserved while these gates are implemented; the migration
must not be called release-ready from a binary or Store canary alone.

### Native workspace and isolated recovery checkpoint

The native workspace host reuses the existing project/grant store. Settings
opens a real Cocoa folder picker over a private Core sideband; renderer input
cannot supply the selected path. Adding, removing, renaming, and editing
project instructions use the idle-Core configuration guard. Existing grants
are loaded at startup; unavailable paths remain listed. No user folders or
existing profiles are implicitly granted or imported.

The background browser backend now creates windowless Alloy renderers inside
the same native Chromium process, with a fresh nonpersistent request context
per session. They create no visible tabs or stock browser windows. Live checks
cover cookie/localStorage separation from the user and other sessions, origin
allowlists, trusted input, consumed references, viewport changes, AX snapshots,
and screenshots decoded independently by Core. Authentication handoff,
background downloads, and desktop automation remain separate parity gaps.

Core shutdown/recovery uses a private reset barrier. An additional live check
keeps an isolated page actively emitting requests while terminating only the
owned Core child. It exposed a synchronous `CloseBrowser` callback releasing
the manager before its shutdown method returned. Shutdown now retains its
implementation for that entire call stack. The rebuilt candidate passed:
the old page stopped running, a new Core recovered, and a fresh isolated page
worked without restarting the visible browser. This receipt is retained at
`.tmp/chromium-active-isolated-recovery-evidence-fixed/`; its complete-bundle
fingerprint is `35e001692c9f480e7345384b3131fc63a8949467f5c99e1c09f4b147295551f0`.

To repeat the native folder, upload, isolated recovery, and real Store checks:

```sh
KESTREL_NATIVE_TEST_APP="$PWD/.tmp/native-chromium-host/Kestrel.app" \
KESTREL_TEST_NATIVE_WORKSPACE=1 \
KESTREL_TEST_NATIVE_ISOLATED_AUTOMATION=1 \
KESTREL_TEST_REAL_CHROME_WEB_STORE=1 corepack pnpm test:chromium-desktop
```

At the picker marker, select only the disposable `workspace-fixture` path
printed by the test. At the Store marker, review the actual native permission
sheet. The automated checks require Core to read the granted file, upload its
exact synthetic bytes while refusing an existing file outside that grant,
retain the grant after full restart, and deny reads after revocation. The
Store check requires functional JSON formatting before and after restart,
one window for Home/Settings/Store, and the real Kestrel companion. Receipts
include a complete-bundle fingerprint checked again before success.

The full unit suite at this checkpoint passed 1,858 tests across 256 files,
and workspace TypeScript checks and the native build passed. Those results
are distinct from full `pnpm verify`, exact-head remote CI, public signing,
profile transfer/rollback, and canonical installation acceptance.

Visual inspection also found that granting a folder from Settings left other
Kestrel pages' Projects sidebars stale. Successful workspace mutations now
broadcast bounded project metadata over the authenticated worker connection;
the renderer validates that event and updates each page. The live workspace
canary additionally requires the project in both Home and Settings before
continuing, and its removal after revocation. Final units passed 1,861 tests
across 256 files, and final TypeScript checks passed.

The first broad verification run exposed a retained-host compatibility issue:
secret-field redaction clears some rich AX properties to an empty string. Core
now accepts exactly that redacted form, continues rejecting nonempty scalar
properties, and preserves the Sensitive field marker when other properties
are present. The focused privacy regressions and all 50 browser benchmark
workflows passed. The first aggregate verification run stopped at the original
regression; aggregate rerun and final on-screen sidebar evidence are separate
checks.

The final workspace event canary passed with both the Settings grant row and
Home/Settings sidebars showing the renamed project. It uses a clearly marked
pre-granted disposable fixture to isolate metadata broadcasts; it does not
replace the separately recorded real Cocoa picker check. Its final 21-phase
CI-equivalent run also includes provider Settings, an actual streamed Home
task, a rejected provider mutation while busy, isolated active-page recovery,
workspace upload and containment refusal, full restart, and revocation.
The receipt is `.tmp/chromium-final-ci-variant-evidence/receipt.json`, bound to
complete bundle `5f9bf76ca1e4c7b9fdb1481cec278bd917b20f93ccdc8a1db2aec85106b7bf79`.
CI now enables these isolated/workspace fixture checks alongside providers.

Fresh first-run setup was repeated successfully on bundle `b264bff1` at
`.tmp/native-first-run-evidence-P2HmF7/`: all five screens, a verified installed
Ollama model, the guided tool task, a separate Home reply, zero renderer errors,
and conversation persistence after restart. These exact-build receipts remain
separate from the real Store proof on bundle `35e00169`; repeat the interactive
Store flow on a final release bundle before asserting its release gate.

Installer recognition now includes the explicitly supported native bundle ID.
The generic installer rejects that native source unless native cutover is
explicitly accepted; the existing candidate evidence/signature checks still run
before replacement. Focused installer/hygiene checks passed 12 tests. The final
full unit run passed 1,863 tests across 256 files and TypeScript passed. Aggregate
verification then stopped at the retained Electron tab-interaction hover
preview. The remaining checks were run separately: 19 passed, while the broader
Electron browser check failed at the same preview condition. The Mac was
confirmed locked and previews require a focused owner window. Both failures
remain recorded for rechecking after unlock; aggregate verification is not
reported as fully passed. Generated verification screenshots were preserved
under `.tmp/native-verification-generated-screenshots/`.

### Navigation during native input

A real isolated link click exposed an unsafe synchronous `CloseBrowser` call
inside CEF's navigation callback. Session invalidation is now immediate while
the actual close is deferred. Deferred tasks release their callbacks after
execution, and a rejected CEF close-task post falls back to the macOS main queue.
Enter now includes Chromium's character data; native key-down metadata alone
did not submit a form. Pointer/key pairs are queued once to the pinned widget.

Navigation overlapping an unacknowledged gesture never proves success. The
isolated host retains both acknowledgments, waits for the allowed document to
load, then returns an explicit uncertain/no-replay result. The same session can
provide a fresh read-only observation. Same-document success requires both
acknowledgments and a fresh document check. Visible-tab input likewise rechecks
the pinned document after the pair; cancellation/timeout tests retain no replay.
An independent read-only review confirmed the earlier false-success finding was
resolved. The navigation-during-press regression and 26 native input tests pass.

The 23-phase provider/workspace/isolated canary passed on complete bundle
`116f488008441f7529b285710f3fc9ead44b2261312f5b2cadeac285d220f1f5`;
receipt `.tmp/chromium-gesture-final-ci-evidence/receipt.json` records the link
and Enter navigation acknowledgments as failed/uncertain while independently
proving arrival, isolated cookie/storage continuity, fresh observations, active
Core crash recovery, full restart, and clean shutdown. CI includes the form
check. All 1,864 unit tests and workspace TypeScript checks passed at this
checkpoint. The separately developed attachment host is not yet integrated.

GitHub diagnostics were recovered through the connected GitHub tool. Exact
head `6f4b18331093abda4fe85785cdc7728ef090c9d4` passed the Desktop/packaged
arm64 job, including its browser benchmark and packaged tests. Its Core job
failed at `test:chromium-host`: the older Playwright host returned a flat AX
array instead of Core's structural `{ nodes }` contract. That host now emits
the required shape, with a regression that validates its output through the
actual Core normalizer while retaining secret/hidden-content rejection. The
three focused host tests and full browser/provider/form/approval smoke passed
locally. Fresh remote checks are required for the correction.

### Context attachments, native file selection, and controlled downloads

The portable native context host now handles granted-project file search,
pasted-text attachment creation/removal, and file selection through the private
Cocoa sideband. It rejects arbitrary external paths before Core reads a file or
calls a provider. Generated pastes belong to one launch and private directory;
selected workspace files retain canonical grant, identity, size, and media-type
checks. Selection is limited to eight regular project files of at most 10 MB
each. Cancellation, revoked grants, replaced files/directories, escaped paths,
late picker replies, and shutdown have regression coverage. The native renderer
also rejects oversized serialized requests before they can disconnect its
authenticated worker. Core stops before generated attachments are removed.

The file picker shares the existing singleton Cocoa panel and trusted cancel
path. `test:chromium-context-dialog` runs the real bundled Node/Core host with
simulated trusted picker replies. It verified selected file metadata, cancel,
containment, unselected-external-file refusal, pending-picker shutdown, and
generated-file cleanup. This proves the private protocol, not a physical panel
interaction; an unlocked-Mac file-picker check remains required. No existing
user profile or project folder was imported or changed.

Isolated downloads now use fresh private session directories, opaque filenames,
allowed-origin GET/POST requests, a four-active limit, 100-entry history, and
100,000,000-byte per-file/session completion budgets. Actual file identity and
bytes are hashed on CEF's background file thread before completion is published;
worker results are cancellation/generation checked. Close cancels without joining
workers and removes only owned temporary files. Server-provided names, URLs and
local paths are absent from observations. Unknown-length limits use CEF progress
callbacks and are not a hard cap on network or transient disk bytes between
callbacks. Authentication handoff and whole-desktop automation remain open gaps.

The real loopback download check independently read the retained artifact and
verified its bytes/SHA-256, refused an advertised oversized body after a small
sniffing block, kept four transfers active, refused a fifth without hanging
navigation, and cancelled/cleaned all of them when the session closed. The
complete native run also verified that a large paste from Home reached the
protected fixture provider through Core, an unselected external file never
reached it, oversized frames left the connection usable, and project search
refused an ungranted root. The 26-phase receipt is retained under
`.tmp/chromium-context-download-complete-evidence/`, bound to complete bundle
`cae91c3e1926f7c5bbb3cbeeea7223984fb3197206e19ae4b52f915a2dc2246d`.
The private picker protocol receipt is
`.tmp/native-context-dialog-evidence/receipt.json` for that same bundle.
All 1,901 tests across 257 files, workspace TypeScript, and the native build
passed. CI enables these fixture workflows and uploads both evidence folders.

```sh
KESTREL_NATIVE_TEST_APP="$PWD/.tmp/native-chromium-host/Kestrel.app" \
  corepack pnpm test:chromium-context-dialog
KESTREL_NATIVE_TEST_APP="$PWD/.tmp/native-chromium-host/Kestrel.app" \
KESTREL_TEST_NATIVE_PROVIDERS=1 \
KESTREL_TEST_NATIVE_WORKSPACE_FIXTURE=1 \
KESTREL_TEST_NATIVE_CONTEXT_ATTACHMENTS=1 \
KESTREL_TEST_NATIVE_ISOLATED_AUTOMATION=1 \
KESTREL_TEST_NATIVE_FORM_NAVIGATION=1 \
KESTREL_TEST_NATIVE_ISOLATED_DOWNLOADS=1 corepack pnpm test:chromium-desktop
```

### Browser preference ownership, document identity, and OS web links

Native Browser Settings retains Kestrel's existing section navigation, Home
background controls and page-context consent. Chromium-owned preferences open
the actual `chrome://settings` category in the same window with the agent
companion. Native state identifies Chromium preference ownership so Core's
legacy browser configuration cannot overwrite it or display compatibility
defaults as measured preferences. Home searches use Chromium's selected provider
through `chrome.search.query`; the adapter no longer chooses a hardcoded engine.
Home images, shortcuts and widgets persist only their Kestrel-owned fields.
The full-size image allowance is local to the authenticated extension worker;
the native messaging/Core frame limit remains unchanged.

Home and Settings now retain their own document/tab identities while another
tab is active. The mapping uses each extension document's `tabs.getCurrent()`
and session UUID, with stale-read protection; it never guesses by matching URLs.
Duplicate Settings documents are independent. Core and the companion continue
to observe the actual active user tab. Browser state includes tabs from every
window so a background document is not lost when a different window has focus.
The narrow sidebar starts compact unless an explicit preference exists, and
Expand reveals Projects and chats at narrow widths rather than hiding them
behind CSS while claiming to be expanded.

The native app declares HTTP/HTTPS handlers and accepts credential-free OS web
links through a bounded main-thread queue, including links delivered before
worker readiness. Consumed launch arguments are removed before Chromium startup
so they cannot open twice. The authenticated broker serializes delivery, checks
the acknowledgement's owner and ID, and never replays a dispatched link after an
uncertain disconnect. Existing windows receive a native tab. With no window,
Chromium creates one and retains its normal session restoration; Kestrel does
not add another Home to the restored session or deduplicate user tabs.

The physical Cocoa file-picker check exposed a canonical-path mismatch:
Foundation displays `/var/...` where Core's POSIX `realpath` returns
`/private/var/...`. Root validation and selected-file attestations now use POSIX
canonical paths, preserving the component boundary and Core's grant, identity
and size revalidation. The real picker cancellation and selection passed in
`.tmp/native-cocoa-picker-interrupted-evidence/receipt.json` on complete bundle
`4d5180b4e62709b183c64c56ffc129751deb5df062f6ba72b0ffffd45449a5fb`.
That run completed 24 phases before an interrupted process exited at the Store
handoff; it is not a completed Store receipt.

The integrated 30-phase run passed on complete bundle
`1105da83f947a240f96a9acb82e6cc01ac813db276cde1719566ab6f734d3af9`,
including real JSON Formatter 0.10.2 Store installation, Chromium's permission
sheet, actual formatting before/after restart, workspace/provider persistence,
download quotas/cancellation, active-renderer crash recovery and zero renderer
errors. Home, Settings and Store shared native window `1941597296`, as recorded
by `native-web-store-install.windowIds`. Receipts remain local under
`.tmp/chromium-desktop-evidence/`; no canonical installation is implied.

The current source passed workspace TypeScript, 1,915 unit tests across 259
files, the native build, authentication smoke, private picker protocol and
three compiled native URL/path tests. The separate settings canary verifies
actual provider choice, an uploaded 1.23 MB image, restart/removal, independent
Home/duplicate Settings documents, narrow expansion, OS cold/warm links, and
reopening after all windows close while retaining the same Core process/session.
All 12 settings/window phases passed on complete bundle
`add394828f8d071d2d1fdcb72985b52939e9c624922b85f04199a69151ce8cd0`;
the before/after complete bundle digests match in
`.tmp/native-document-recovery-final-evidence/receipt.json`. This run also injects
a transient missing document identity, then a persistent failure, verifies the
bounded error and actual Try again control, and recovers to the real sidebar.
The resolver cancels stale requests and has a ten-second deadline even when a
Chrome API promise never settles. A read-only independent review found no
confirmed resolver/frame issues after checking the native keyboard guard.
Fresh default-profile setup also passed on that complete bundle, using the
already-installed `huihui_ai/qwen3.5-abliterated:9b` model: all five rendered
steps, actual model verification, a guided task with a real tool result, a second
Home response, zero renderer errors and conversation persistence after restart.
The evidence is `.tmp/native-first-run-evidence-aUrYtR/receipt.json`; no runtime
or model was installed, and the existing local daemon was not reconfigured.
CI runs that canary and the compiled URL/path tests in addition to the integrated
native flow. Physical picker and Store acceptance remain explicit interactive
checks, separate from their automatic fixture/protocol tests.

At exact head `19abc76081765f582c1e47256498addccd280dee`, Desktop/packaged arm64
CI passed; Core, audits and the corrected Chromium-host smoke passed before the
native combined job stopped at a viewport-dependent sidebar visibility check.
The narrow sidebar and canary expansion fixes address that observed failure.
Fresh exact-head CI is still required. The GitHub connector became unavailable
during this checkpoint, and Codex Code Review also reports its connection is
unavailable. Neither condition is reported as a green remote check.

These changes do not complete production acceptance for system-default/login-item
setters, public credential protection, whole-desktop automation/authentication handoff, automatic
local-runtime installation, lossless profile transfer, rollback or canonical
cutover. Developer ID/notarization still requires an Apple Developer account.
The existing `/Applications/Kestrel.app`, its profile and unrelated source
changes remain preserved; no Electron-retirement gate is asserted.


### Native window recovery and macOS system requests

Default-browser and launch-at-login requests now reach Cocoa. Default-browser
changes use the asynchronous system consent API, attempt both HTTP and HTTPS,
and read back both handlers. Only one request may remain pending; its timeout
and disconnect messages identify the outcome as uncertain and require checking
System Settings before a retry. Launch-at-login reports the actual
SMAppService status, including required approval, without optimistic state.
The actual Settings row shows errors and disables its switch during a request.
Both mutations require the canonical production identity and a loaded canonical
CEF framework. Development candidates cannot modify those macOS settings.
Production identity, actual OS mutation acceptance and cutover remain pending;
no Mac settings were changed to claim this evidence.

Zero-window native reopen and New Window now use the authenticated worker rather
than CEF startup creation. A real native close/reopen test exposed that a
URL-less Chrome window restores the old Home and creates another Home. The
corrected operation creates one uniquely identified temporary blank tab. It
reuses a restored first-party Home and removes only its still-owned temporary
tab; if no Home is restored it navigates only that temporary tab. Pre-existing
blank, public and duplicate Home tabs are preserved. Changed tab identity/URLs
produce an uncertain result without replay. Extension identity compares the
protocol, host and path explicitly instead of an opaque URL origin.

The final development bundle is
`f3d60a92ffbe1d3912723d601a05deef090ebb7ad384c57257813da0e31ffe0c`.
Its 11-phase native lifecycle run passed actual last-window close, native
reopening with exactly one Home, visible sidebar/Home controls, unchanged Core
processes, persisted conversation and full restart/clean shutdown. Evidence is
`.tmp/native-window-marker-lifecycle-evidence/receipt.json`. All 13 settings
phases also passed on this bundle, including the actual Run at login guard
refusal rendered as an alert with unchanged system readback and switch state;
its before/after bundle hashes match in
`.tmp/native-window-marker-settings-evidence/receipt.json`.

The native build, workspace TypeScript, 1,926 tests across 260 files, native
authentication, injected Cocoa system tests and three compiled URL/path tests
passed. The generic installer now identifies native, Electron and ambiguous
bundle contents independently of their shared production ID and rechecks the
staged copy before moving the canonical app or duplicates. Ten focused
classifier/installer tests passed with owned temporary fixtures. No app was
installed. Fresh-profile setup and visible conversation restoration also passed
on prior bundle `add394828f8d071d2`; the current exact-bundle first-run check is
not inferred from that earlier receipt.

At exact published head `10ed887a53a9a74f7fa0625f29d27065cfb0f2aa`, Desktop CI
failed the automatic narrow-viewport collapse assertion. The sidebar now tracks
viewport changes when no explicit preference exists and retains an explicit
expansion. The expanded Projects section remains visible. The complete local
`test:desktop-setup` run passed these automatic/explicit resize checks. Core CI
passed TypeScript, all 1,915 tests and the source-ingestion benchmark before
full dependency audit failed [GHSA-g3hv-75wg-m249](https://github.com/advisories/GHSA-g3hv-75wg-m249).
The production-only audit passed locally. Full audit remains a release gap;
major-version forcing would break legacy minimatch/brace-expansion consumers,
and no blanket advisory exemption was applied. Public GitHub REST supplied
these exact-head logs while connected Code Review remained unavailable.

The same final `f3d60a92ffbe1d39` bundle then passed the complete 30-phase native
flow, including the physical Chromium permission sheet, official JSON Formatter
0.10.2 installation, actual formatting before/after full restart, and
Home/Settings/Store window ID `595895288` with companion target
`E4A4D0563417ED2769F4BE9200AA0CD5`. The retained receipt is
`.tmp/native-window-marker-store-30-evidence/receipt.json`. Provider/project and
conversation persistence, large context paste delivery, unselected-path refusal,
isolated browser/screenshot/download checks and active-renderer/Core recovery
also passed in that run. This is candidate evidence; canonical installation and
public release remain unproven.

The broad local `verify` run passed the production audit, workspace typecheck,
all 1,926 unit tests, settings/reference/product audits, builds, Node Core,
native extension regressions, Core sidecar/browser benchmark, all 50 website E2E
checks, desktop smoke and single-instance checks. It stopped at the desktop
layout fixture, which explicitly saved an expanded sidebar but expected a
forced 56px rail at 920px. The fixture now verifies the actual expanded 216px
layout, collapses through the real control, and verifies compact layout and
200% zoom. The focused complete `test:desktop-layout` passes, including window
controls and Agent navigation. The unexecuted remainder of `verify` is not
reported as passed.


### Backported dependency checks and native health probes

The pinned minimatch 3/5/9/10 APIs now retain compatibility with the existing
brace-expansion 5 override. The modern versions include the upstream bounded
optimizer fix in both module formats. Actual installed consumer tests cover
braces, normal glob behavior, optimizer limits, real glob 7 traversal and ASAR
packing/unpacking; all 18 behavioral checks passed. The development package
build, packaged smoke and packaged layout checks passed. No package was installed.

`audit:dependencies` runs the raw scanner from an isolated lockfile-only
workspace so project or inherited ignore/severity settings cannot hide findings.
It preserves the original advisory output. The one temporary backport policy
accepts only the exact development-only minimatch advisory, reviewed versions,
all 23 known paths and unchanged metadata after checking patch/lock hashes,
installed manifests and source, actual public entrypoint resolution,
brace-expansion identity and the behavioral tests. Unknown findings, altered
paths/versions/configuration, missing patches, source/manifest changes, transport
errors or expiry fail. Evidence checks run even for an empty scanner report.
The exception expires at `2026-12-01T00:00:00.000Z`; the raw registry still reports
[GHSA-g3hv-75wg-m249](https://github.com/advisories/GHSA-g3hv-75wg-m249).
The live guard and 36 focused policy/compatibility tests pass. Independent review
found and corrected inherited-ignore, empty-report and entrypoint-remapping gaps.
No global advisory ignore was added. The current isolated scanner does not report
the previously ignored sprintf-js finding; that observation is not remediation
proof. CI and release auditing now use this explicit guard.

An incremental pnpm 11.15.1 frozen install reported success but linked unpatched
contents under patch-hash directories. A separately reproduced fresh frozen
install applied all patches. The isolated release worktree retained its old
node_modules in `.tmp/node-modules-before-minimatch-refresh/` and refreshed only
its own dependencies. Consumer-resolved tests and source hashes catch that false
install result rather than trusting directory names. User profiles and the
primary dirty checkout were not touched.

Native `system-readiness` now reaches actual Core, model-route, fixed-loopback
Ollama status and workspace availability probes. It distinguishes configured
routes from live responses and labels timestamped model verification as
historical. Unsupported desktop, backup and production acceptance remain
unverified; the report does not manufacture a ready state. The new standalone
private-Core protocol test passed. Actual Settings diagnostics and the Readiness
page rendered their results on complete bundle
`fdecbcd481850174e820d0ca417a13bb3739ff788e15627b4bac7f806231c27d`.
All 14 settings/window phases passed with matching before/after bundle hashes in
`.tmp/native-readiness-complete-evidence/receipt.json`; its `native-readiness.png`
was visually inspected after actual native activation. Resize assertions now
wait for the applied media-query state before clicking Expand.

The native build, workspace typecheck and all 1,967 tests across 263 files passed
at this checkpoint. Packaged CLI, editor integration contract and production
secret-scan checks passed. The Store canary for this newer bundle reached its
native install handoff but could not accept the sheet because the computer tool
reported a locked Mac. It timed out without observing installation and shut down
its owned processes; evidence is retained in
`.tmp/native-readiness-store-locked-evidence/`. The earlier complete 30-phase
Store receipt remains the `f3d60a92` bundle above. The pending unlock request is
required for a fresh interactive check; no current-bundle Store success or
canonical cutover is inferred from prior receipts.

### Guarded native local setup checkpoint

The native host now supports explicit guided runtime/model setup and custom
model downloads through the existing guarded local-runtime manager. Progress,
cancellation and real chat/tool-capability verification reach the Kestrel UI.
Route selection is committed together with preferences and Core restart;
failure or cancellation restores the prior configuration and stops only a new
managed child acquired by that attempt. Existing external daemons remain owned
by the user. Runtime downloads validate every redirect host and the pinned
release checksum before extracting into an owned staging directory.

Workspace typechecking, the native build and all 1,985 tests across 263 files
passed. The optional `test:chromium-local-setup` requires an explicit candidate
and exact already-installed model, and runs the bundled Node/Core implementation
in a disposable profile. Its six phases passed on complete bundle
`f0608672439cc0b4a4e6bc183edbafeca41f417be6b469ffa17d188d3cdee23b`:
setup verified the existing model, selected the live local route, persisted a
real assistant response, and preserved that route and response after restart.
The external Ollama listener PID and model digests were unchanged after both
stops. Receipt: `.tmp/native-local-setup-evidence-hKij5o/receipt.json`.

This run observed detecting, verifying-model and ready stages only. Managed
runtime installation, model downloads and Ollama runner-descendant cleanup were
not exercised. Preflight and progress monitoring cannot atomically prevent a
pull if another actor removes the model between checking and setup. The current
candidate is separate from the canonical installed app; no profile transfer or
canonical replacement has been performed.

### Locality guards, signed plugins and native settings acceptance

Local setup and the Ollama provider reject advertised or malformed remote-model
metadata in tags, descriptors and chat responses. The provider checks tags and
descriptors before every prompt; detected local choices also require descriptor
confirmation with four concurrent requests and a three-second overall budget.
An explicitly selected local endpoint stays pinned. Existing automatic or
explicit multi-provider routing can use other configured routes; this is not a
network attestation of a daemon that falsifies its metadata.

All 2,012 tests across 264 files and workspace typechecking passed for the
locality checkpoint. The native build and six-phase installed-model setup and
restart canary passed on bundle
`7ad4c21519dc4645591afbb01d7a815ab320365e0dd1270ab93bc67d8b1b80e8`.
Receipt: `.tmp/native-local-setup-evidence-JxNuWV/receipt.json`; the external
Ollama listener and model digests remained unchanged. The separate Store run on
the preceding `f0608672` bundle timed out at its physical installation sheet
while the computer tool still reported a locked Mac. It did not prove installation.

Native plugin settings now use a profile-owned host for public publisher-key
import and signed install/update/remove/recovery. No vendor cache is imported.
Install, enable and MCP connection are separate actions; normal tool approval
still applies. Whole-operation deadlines, origin-port cancellation and rollback
cover settings mutation and Core restart. If rollback cannot acknowledge before
the bounded transport grace expires, the response explicitly reports an uncertain
outcome. A disconnected renderer cannot cancel another renderer's request or an
ordinary agent task. Public documents reject extra/private material. Managed
plugins require signature checks at startup, enable, MCP connection and skill
reads; saved activation is bound to both the host token and verified bundle
identity. Signed out-of-band replacements require renewed activation.

Independent reviews found and corrected cancellation, rollback, public-document,
managed-root, skill-read and activation-binding gaps. All 2,038 tests across 267
files, workspace typechecking and the native Cocoa/Chromium build passed. The
133 focused host/security regressions passed separately. This does not prove a
physical Cocoa picker interaction for plugins.

Complete bundle
`1b44588e15785c0fb51bac750ee14cc9d02679f2eae65c88ecd089dcdb45d12e`
passed all 14 native settings/window phases with matching before/after hashes
in `.tmp/native-browser-settings-evidence/receipt.json`. Improved CI diagnostics
exposed a real uploaded-image preview overlap; its grid sizing and decorative
hit testing are fixed. The real Remove upload click now passes, and the canary
also checks that preview geometry does not cover its text or controls. Its
`home-image.png` was visually inspected.

The same bundle passed `test:chromium-plugins`, which exercises actual bundled
Node/Core using generated signed fixtures and synthetic private dialog replies:
pending-picker cancellation without trust mutation; disabled install; explicit
enable; skill activation; MCP echo blocked before approval and verified after
approval; disconnect; restart persistence; and rejection of a tampered update
without replacing the installed version. The MCP child's executable resolved
to the bundled Node. Candidate hashes matched. Receipt:
`.tmp/native-plugin-core-evidence-iSSRwC/receipt.json`. This is private-Core
protocol acceptance, not physical picker or live plugin-UI acceptance.

At published `6ef57e40`, CI passed the dependency audit but failed native image
removal and a packaged layout assertion that still inferred sidebar width from
viewport size despite an explicit saved preference. The actual image defect is
fixed, and layout checks now assert that saved preference and its corresponding
geometry together. Fresh exact-head CI remains required. Canonical installation,
user-profile transfer, real Keychain protection, whole-desktop execution and
production signing remain incomplete.

The next exact-head CI run (`2cb7b4c5`, run `41367746125`) passed the Desktop
and packaged arm64 job. Core CI passed the dependency audit and all 14 native
settings phases, then found a workspace test clicking a background Home
document. The canary now selects each actual Chromium tab and waits for visible
document ownership before interacting. With the complete CI environment,
including isolation, form navigation, downloads, context and workspace fixtures,
all 26 integrated non-Store phases passed on the unchanged `1b44588e` bundle.
Its receipt is `.tmp/chromium-desktop-evidence/receipt.json`; the smaller prior
run is retained separately in `.tmp/native-plugin-ci-subset-evidence/`.
Current source and packaged desktop layout and packaged smoke also passed.

Additional new-lane Store probes now cover extension-created tabs and model
adoption, the real action-popup target, Chrome's own extension-manager toggle,
update-check status/version and restart persistence. These new Store probes
have only syntax validation while the physical installation sheet remains
unavailable. Missing capabilities are recorded explicitly. Set
`KESTREL_TEST_REQUIRE_CHROMIUM_EXTENSION_PARITY=1` together with the real-Store
flag to make incomplete parity fail the run; a `no_update` check is not reported
as a version upgrade. The existing retirement gate still invokes the older
probe lane, which cannot establish the new Chromium-owned desktop's parity.
It remains fail-closed pending a verified replacement acceptance path.

A worker's automatic pnpm run reinstalled shared linked dependencies. Actual
consumer/backport checks were rerun afterward: all 36 focused tests and the live
audit guard passed, with unchanged source and lockfile. Further worker validation
uses direct tools rather than allowing pnpm to mutate a shared installation.

### Native desktop boundary and actual managed runtime acceptance

CI run `41369466818` is fully green at `2ef88e68`, including both macOS jobs,
native integration, website, CLI, editor, packaged desktop and security checks.

The native desktop-control port now has a dedicated private Core/broker/Cocoa
channel. It defaults off, reads nonprompting OS permission status, and binds
each action to a fresh single-use capture ID, display geometry and foreground
process/window identity. Disabling takes effect before preference I/O and stays
disabled in memory if saving fails; the UI reports that restart persistence
failed. Core resets invalidate capture authority. Permission and target checks
are repeated before native input batches, and interruption after submission
reports an uncertain effect. Unsupported macOS capture versions are unavailable
rather than ready. Managed requests are separate from web/browser-user wire
requests. Public sites do not receive this private surface.

Independent review found and corrected wiring, disable-race and OS-readiness
issues. Root review also bounded preference reads, prevented FIFO blocking,
kept the enforced opt-out error visible and invalidated capture authority after
Core interruption. All 2,054 tests across 269 files, workspace typechecking and
the native build passed. The three changed native translation units also passed
focused syntax compilation. No OS input, screen capture, permission prompt or
enablement was invoked to obtain these results.

Bundle `0b847291f0d51d1aa116b7289da869d80eb6a3e1b8f5c79a65a02bfcb4ca1f62`
passed all 16 actual native settings/window phases, including real owner
permission status, the rendered Off switch, explicit opt-out and opt-out after
restart. Candidate hashes matched in
`.tmp/native-desktop-control-optout-evidence/receipt.json`. Enabled desktop
capture/input and action approval remain unverified until live acceptance.

`test:native-managed-runtime` requires explicit opt-in, an exact development
candidate, a stable external Ollama metadata baseline and at least 3 GiB free.
It passed all seven phases on that same bundle in
`.tmp/native-managed-runtime-evidence-FyYshN/receipt.json`: real pinned vendor
download/checksum/extraction; Qwen3 0.6B download into a private store; actual
server version and model digest/capabilities; a real chat response; restart;
cancellation preserving prior verification; and reaping the owned server and
llama-server descendants. The external port-11434 listener and model digests
were unchanged. The test runtime/model directory was removed after cleanup.
This is direct LocalRuntimeManager acceptance on a private injected loopback
origin, not a bundled-Core/default-port installation claim.

The first run reached real inference but its older runner-name assertion failed;
the pinned Ollama version uses the upstream llama-server subprocess. The corrected
canary records actual process identities and retains that failed receipt in
`.tmp/native-managed-runtime-evidence-TPDuEr/`. Cleanup is not counted as passing
if the test must signal an orphan itself. The successful run required no such
cleanup and preserved the candidate fingerprint.

The protected native Core key channel is integrated in bundle
`255a9b9cbc1b352301960a4617b7234e7ab7685d84a0b5a460ca88f95b294db7`.
Production durable profiles use the Cocoa Security.framework Keychain backend,
with a path-bound account and a private host/broker/Core key exchange. Existing
legacy file-key profiles fail closed pending an explicit migration. Test keys
are restricted to marked, fresh temporary profiles in development candidates;
they are not real-Keychain evidence. The current source passed all 2,060 tests
across 270 files, including the strengthened retirement receipt contract.

The opt-in `test:native-real-keychain` canary passed two actual app starts on
that bundle using a fresh generated profile, the production Keychain route,
and no test or legacy key files. A generated conversation/message survived
restart and decrypted correctly; its unique content was absent from raw SQLite
and WAL bytes. The candidate hash matched throughout. Evidence is in
`.tmp/native-real-keychain-evidence-1793593368970-5c3982ce-b9ed-471f-a449-3c008c88c150/receipt.json`.
The temporary profile was removed. One Keychain item scoped to that generated
profile remains; the canary never exports its value. This proves native Core
key custody and encrypted conversation restart, not transfer of existing
Electron credentials or production signing identity.

The same bundle completed all 34 desktop Store workflow phases in
`.tmp/chromium-desktop-evidence/receipt.json`. Both JSON Formatter 0.10.2 and
uBlock Origin Lite 2026.1026.1812 were installed through their official Store
listings and real Chromium confirmation sheets. Home, Settings and Store shared
one native window with the real Kestrel companion. JSON Formatter transformed
the generated JSON fixture, stopped while disabled in chrome://extensions,
resumed after re-enable and remained functional after app restart. The official
uBO Lite worker created, updated and removed a same-window tab observed by
Kestrel; its real action popup opened and exposed no Kestrel renderer bridge.
Both extensions persisted enabled across restart. Popup imagery is recorded in
`native-extension-action-popup.png`.

The strict extension parity result remains incomplete: five of its six checks
passed, while Chrome's real update check returned `no_update`. That confirms
the current version, not a published version transition. JSON Formatter has no
background worker or toolbar popup; those capabilities are correctly measured
using uBO Lite rather than treated as absent browser support. A failed earlier
expanded canary retained a stale test-client manager handle and left its
throwaway extension disabled; that receipt remains in
`.tmp/native-protected-core-store-stale-harness-evidence/`. The corrected handle
lifecycle passed disable/re-enable and persistence. A subsequent 34-phase run
in `.tmp/native-protected-core-two-store-34-evidence/` isolated the popup's
inactive-window precondition; focusing the real Chrome window resolved it.

Retirement now validates the hashed, exact-candidate Chromium desktop receipt
and its specific Store, tab, popup, toggle and restart evidence instead of
launching the obsolete CEF extension probe. Every other retirement gate,
explicit cutover acceptance and complete bundle fingerprint remains required.
A `no_update`, throttled or failed check cannot satisfy the actual published
upgrade requirement. These results do not replace the canonical Electron app;
whole-desktop enabled capture/input, full profile transfer and rollback, vendor
sign-in parity, production signing/notarization and canonical installation still
need their own acceptance evidence.

Native screenshot persistence was audited before enabled input acceptance.
The three built-in screenshot tools now use the protected tool-execution
AES-GCM envelope. Their completed and pending idempotency journals also use an
unambiguous encrypted codec, preserving normal JSON values and extension
metadata. Legacy logical records are converted in bounded pages; this is not
secure erasure of old SQLite pages, WAL copies, backups or filesystem snapshots.
Those user-owned backups are not removed. Metrics read the stored tool/status
columns so encrypted payloads retain accurate outcome counts.

The privacy change passed all 2,065 tests across 270 files, all 30 database tests
and workspace typechecking. Bundle
`d8b21f0836d6830906ef881b6662625e27dd19f3f15ae7fb882d0abd6e0f5a89`
built successfully and passed private broker/key protocol and durable Core
restart canaries. These two protocol runs use synthetic parent keys, not real
Keychain or GUI evidence. The real-Keychain acceptance above remains bound to
its earlier bundle. The full visible-browser compatibility smoke passed after
rebuilding the desktop, including HEIC conversion; its upload helper now waits
for the exact fixture view instead of choosing an arbitrary first window.

CI run `41388932911` at `282a6053` passed the complete Desktop job. The Core job
then timed out in the standalone readiness fixture: its synthetic parent did
not answer the newly added private permission-status request. The fixture now
answers only the read-only permission request with synthetic unavailable
status, rejects capture/input attempts, and passed on the rebuilt bundle with
its original time budget. This is not a real OS permission query.

The user approved the disposable local capture-and-one-click acceptance test.
Its first actual capture exposed a native focus bug: Chromium's small sharing
indicator appeared ahead of the focused browser in the window-server list. The
test rejected the target bounds before proposing input. No native input has
been verified by that failed receipt; the native focus fix and its live check
remain separate work.


### Native screenshot delivery and approved input acceptance (2026-11-02)

The native focus owner now selects Kestrel's actual key-window number, or a
uniquely matched focused Accessibility window for another app. Chromium's
sharing indicator can no longer replace the input-bound window. Ambiguous or
missing focus fails closed. A compiled C++ fixture exercises the production
selection function, including helper windows, overlapping windows, negative
coordinates, invalid bounds and focused modal windows.

Screenshot tools now retain compact capture metadata in conversation text and
supply validated PNG pixels as an actual image content part. Only the current
run's latest retained observation is rehydrated, only for the requesting
provider and model. Route changes, compaction and expiry cannot replay an old
image. Automatic provider fallback is disabled for that image-bearing request.
Encrypted execution records retain the pixels; ordinary conversation text does
not. Local Ollama rechecks the selected model's image capability before sending
pixels. Its generated tool-call IDs are now unique across completions, avoiding
cross-turn idempotency collisions. A desktop-input run cannot complete until
the final model request has received a distinct screenshot captured after its
last delivered input.

Bundle `32840e893c4d5a78c16842a49d7331be7718b6156470feac38734a3875067fa0`
ran the user's explicitly approved disposable local test. Receipt
`.tmp/native-desktop-computer-canary-6cc053d0-636f-41fb-a23b-bbfebeed206f.json`
records six successful phases: default-off, loopback model configuration,
explicit Settings enablement, a real native companion Allow once decision
followed by one trusted native click changing the generated counter from 0 to 1,
agent post-action capture/model image delivery, and product opt-out/fail-closed
capture. Both model images matched independently read Core execution hashes.
Raw SQLite checks found the screenshot and idempotency envelopes protected and
sampled PNG fragments absent. The stub used a known generated DOM target for
its coordinates; this is platform/image/approval proof, not vision-model
reasoning or unrestricted desktop-task evidence. Images stayed on this Mac.
No image bytes were written into the receipt.

That full receipt remains **failed**: its final restart step reused the prior
launch's DevTools address. The harness now scopes launch output locally. The
separate **restart-only** receipt
`.tmp/native-desktop-computer-canary-68da4e66-7b46-4604-96e3-ae024e81e7b3.json`
passed three clean starts with default-off status on the same bundle. It did
not capture, enable control, issue model completions or input. It does not turn
the earlier failed receipt into a complete single-run pass, nor prove enabled-
then-disabled restart on that earlier test profile. Both generated profiles
were removed and all owned processes stopped; no second click was attempted.
An earlier parser-only attempt also failed before input and cleaned up.

`test:native-desktop-computer` requires an explicit disposable candidate,
reviewed candidate hash and opt-in environment flag. It never enables access
or approves input itself. `--restart-only` is a separately scoped no-input
check. The canonical app and real profiles remain untouched.

Local validation after the selected-model capability check: **2,081 tests in
272 files** and workspace typechecking passed. Full CI at the preceding
published head `acda2d647f1d9271e153ee1e5f0faea3e82ff97e` also passed (runs
`41393665571` and `41393658718`). A rebuilt bundle and subsequent CI are
separate evidence from the input-test fingerprint above. Real published Store
version upgrade, complete profile/credential migration and rollback, vendor
sign-in parity, production signing/notarization and canonical cutover remain
release requirements.

The next bundle,
`1a38007c983a51ea8e2a79a736551289b16c635061e8b200846b5a50fee61a7b`,
passed the complete 16-phase settings/window/restart canary, including the
visible image-model explanation, real macOS permission status, enforced opt-out
and saved off state. Receipt:
`.tmp/native-model-image-settings-evidence/receipt.json`.
This run made no desktop capture/input requests and does not extend the
single-click proof to a second bundle. Completion checks query only desktop
input rows and the current frame, avoiding decryption of all historical image
payloads during ordinary conversation completion.

The final completion-query refinement rebuilt as
`26666290ae4dfaf2d121e1cdbaccc0b2f2360ee43e47de6345ef0904a497c1dc`.
All 2,081 tests/272 files, workspace typechecking and the full native build
passed again. Its full 16-phase settings/window/restart canary also passed:
`.tmp/native-model-image-release-settings-evidence/receipt.json`, unchanged
before/after bundle digest. That current candidate ran only the no-input
settings flow; the approved click remains bound to the earlier fingerprint.


### Deleted source journals (2026-11-02)

The transfer audit reproduced a stale-evidence replay: deleting a connected
source event cleared its visible tool receipt but left completed and pending
idempotency results able to return its former content. Deletion now reconciles
both journals in the same database transaction, and read/write codecs enforce
the existing source-receipt tombstone so a late producer cannot restore the
content. Startup also reconciles legacy plaintext and protected cache entries.
Unknown metadata and unrelated generic JSON remain unchanged.

The real on-disk regression failed before the fix and passes afterward. It
covers ordinary reads, completed-claim replay, pending claims, late writes,
legacy entries on reopen, and decrypted logical cache rows. This is logical
redaction under the existing encryption policy; it does not claim secure
erasure from old pages, WAL copies or backups. The full suite passed **2,082
tests / 272 files**, workspace typechecking and the full native build passed.

Bundle `35dea182d156ebf852e12d92b29f6af524742a4d4057d36cf9e9e6f98037169a`
passed the 16-phase native settings/window/restart canary, with equal before/
after digests: `.tmp/native-deleted-source-settings-evidence/receipt.json`.
That GUI flow used a new disposable profile and no desktop capture/input; the
on-disk source deletion test used generated database fixtures. Existing user
data, canonical installation and provider logins were untouched. The partial
host profile-transfer primitive remains unintegrated and is not release proof.


### Host-only Core database transfer primitives (2026-11-02)

The database now has host-only semantic export/import primitives for the exact
migration-001-through-018 schema. They run in memory, expose no renderer/Core
request, export no database key and write no plaintext snapshot file. Source
reads use one consistent read transaction; import requires an empty destination
and commits only after foreign-key/integrity checks and semantic readback.
Unknown tables/schema objects, corrupt envelopes, inconsistent indexed payload
metadata, invalid checksums, over-limit input and nonempty targets fail closed.
The current primitive is bounded to 64 MiB and 100,000 total source rows,
including indexes; it rejects excess data without truncation. Large-profile
streaming remains required before this can serve every real profile.

The generated-fixture tests cover all 28 encrypted field families with an
independent destination key and ordinary database readers. Literal non-tool
JSON and unknown tool metadata survive. Runtime and timeline search terms are
rewrapped only if retained in the source, including partial exclusions;
unkeyed timeline links are copied rather than regenerated. Forgotten workspace
documents retain their deletion markers without confusing the newer SQL
version with their older encrypted payload. Source evidence deletion fences
remain effective against late receipt/cache writes after transfer.

Operational claims are excluded. Live runs, active working tasks and leased
jobs are cancelled; live tool records and cached results become cancelled or
uncertain. Unexecuted recommendation approvals lose execution authority, and
unsettled action receipts are reconciled while settled historical evidence is
preserved. These explicit policy changes are counted in the snapshot report.
The source remains unchanged, including active statuses; one test compares its
complete generated SQLite serialization before and after export.

All **53 focused database tests in two files**, including 22 transfer cases,
and database typechecking passed before integration. Recomputed-checksum
attacks against payload/index bindings, source corruption, wrong keys, partial
search-index suppression, nullable/forgotten documents, lifecycle retirement,
row bounds and atomic rollback are exercised. Only generated in-memory or
temporary fixtures were used. No real profile, Keychain item, provider login,
credential or canonical app was read, moved or changed by this work.

This is a database primitive, not a complete profile migration or a cutover
claim. The user-reviewed dry-run/apply/rollback flow, bounded transport for
large profiles, browser data import and protected credential handling or
reauthentication still need implementation and live acceptance. Existing
profiles must not be copied, merged or replaced implicitly. The native
Keychain identity must be allocated for its stable final profile path before
any approved staging/import; renaming a temporary profile changes its account.


Integrated validation passed **2,104 tests in 273 files**, workspace
typechecking and the full native build. The final review preserves prior run/
tool/job diagnostics, recommendation policy text, task progress summaries and
opaque job metadata when retiring live state.
Bundle `b1d941107d073c16ba9b240d1bf7299715748fc5b6f5d7e76e62ecb156840a35`
passed all 16 native settings/window/restart phases, with unchanged before/
after digest (`.tmp/native-profile-transfer-settings-evidence/receipt.json`).
The bundled Core durability/recovery smoke also passed
(`.tmp/native-profile-transfer-core-durability.log`), using an in-memory fake
host-key broker. This is not new real-Keychain or desktop-input evidence. The
public test-profile Settings capture was inspected visually. Both runtime
checks used generated profiles and left the canonical app unchanged.

The [official uBO Lite Store listing](https://chromewebstore.google.com/detail/ublock-origin-lite/ddkjiahejlhfcafbddmgiahcphecmpfh)
was rechecked on November 2: it still lists version `2026.1026.1812`, updated
October 27. The earlier `no_update` result therefore still lacks a real
published-version upgrade. Future update acceptance should retain a generated
Store-installed test profile for an actual later release instead of always
starting with the newest version and deleting that profile immediately.

### Native legacy Core key compatibility (2026-11-02)

The Chromium host now compiles a narrow, decryption-only adapter for Kestrel's
historical macOS database-key envelope. It accepts the broker's wrapped or bare
`v10` format and a canonical 32-byte key; development plaintext requires an
explicit development-transfer choice. Unknown formats, bad padding, malformed
base64, missing passwords and wrong keys fail closed. Owned intermediate
buffers are cleared. Legacy CBC has no authentication, so a caller must also
authenticate source database records before accepting the recovered key.

Compatibility parameters and the fixed `Kestrel Safe Storage` / `Kestrel`
service/account come from the pinned [Electron app-name configuration](https://github.com/electron/electron/blob/v43.8.1/shell/browser/electron_browser_main_parts.cc)
and [Chromium macOS key provider](https://chromium.googlesource.com/chromium/src/+/150.0.7871.250/components/os_crypt/async/browser/keychain_key_provider.mm),
with ciphertext framing from the [Chromium encryptor](https://chromium.googlesource.com/chromium/src/+/150.0.7871.250/components/os_crypt/async/common/encryptor.cc).
The adapter does not implement weak-key or missing-item creation fallbacks.
Its read-only Keychain backend uses a fixed-purpose interface and explicit
noninteractive/user-prompt policy. It cannot enumerate another product's
items, create keys, rewrite the source key file or authorize a migration.
There is no renderer/Core RPC or startup invocation of this adapter yet.

All **23 native compatibility tests** compile the production C++/Objective-C++
with warnings treated as errors and use generated inputs and a fake reader.
They cover canonical and corrupt envelopes, denied development plaintext,
locked/missing/failing readers, explicit prompt propagation and output clearing.
One test creates the actual CredentialBroker envelope, decodes it natively,
authenticates a generated encrypted message through a read-only SQLite handle,
and semantically transfers it under an independent destination key. The source
database and key file remain byte-for-byte unchanged. Decoded fixture keys use
an anonymous test pipe, never stdout/stderr. The real Keychain was not queried.
The normal writable database constructor and broker key getter must not be used
to inspect an existing source during a dry-run because they can migrate it.

Integrated validation passed **2,127 tests in 274 files**, workspace
typechecking and the full native build. Bundle
`da335ab1e363c1b11e01754ae151b4b485fc612844932a128125319bf9415622`
passed all 16 native settings/window/restart phases with unchanged before/after
digest (`.tmp/native-legacy-key-settings-evidence/receipt.json`). Bundled Core
durability/recovery also passed with an in-memory fake host-key broker
(`.tmp/native-legacy-key-core-durability.log`). The public Settings capture was
visually inspected, including corrected approval guidance. These checks used
generated profiles; no capture/input enablement, real-profile transfer,
canonical refresh or new real-Keychain acceptance is claimed. The preceding
head `e9a5aca1920664037da8088e3ef563e07d7f881e` passed both CI runs
`41459957228` and `41459944161`; later heads require their own CI result.

This removes an Electron dependency from a future migration implementation,
but does not complete migration. Read-only legacy source projection must also
enforce deletion fences without startup rewrites, and the reviewed dry-run,
apply, rollback, large-profile, browser and credential paths remain required.

### Read-only legacy deletion projection (2026-11-02)

Two generated on-disk regressions reproduced deleted source text surviving in
an older profile's raw JSON and encrypted journals despite an existing deletion
fence. Export now applies a shared pure redaction codec in memory after source
row/index validation. It removes stale receipt outputs, completed-cache results,
explicitly linked messages and the same legacy unlinked assistant fallback used
by source deletion, then clears affected search eligibility before rewrapping.
Unrelated results, generic JSON, opaque metadata and messages with explicit
unrelated provenance remain intact. No source startup migration is invoked.

Both tests fail before the fix and pass afterward using a read-only SQLite
handle, ordinary destination readers, decrypted destination journal inspection
and byte-for-byte unchanged source files. They cover version-1 raw and
version-2 structured message bodies. All **2,129 tests in 275 files**, workspace
typechecking and the full native build passed. Bundle
`06e3babd66a2d540ca8527ce7ea4e8a4ca67ec304fc1b9d24a1b25761bc1fae4`
passed all 16 native settings/window/restart phases with unchanged digests
(`.tmp/native-readonly-deletion-settings-evidence/receipt.json`), and bundled
Core durability/recovery passed with the fake host-key broker. Generated
fixtures only; the canonical app and real user data remain untouched.

### Retained official Store update fixture (2026-11-02)

The desktop canary can now explicitly retain its generated Store-installed
profile after a clean shutdown and unchanged bundle digest. Use a new evidence
directory for each preparation run; a nonempty directory is rejected before
launch, so an existing checkpoint/receipt cannot be overwritten:

```sh
KESTREL_NATIVE_TEST_APP=.tmp/native-chromium-host/Kestrel.app \
KESTREL_TEST_REAL_CHROME_WEB_STORE=1 \
KESTREL_TEST_KEEP_STORE_UPDATE_PROFILE=1 \
KESTREL_NATIVE_DESKTOP_EVIDENCE=.tmp/new-store-update-evidence \
node scripts/smoke-chromium-desktop.mjs
```

Retention is a fixture-preparation mode, separate from strict extension
acceptance. Every non-update capability must pass, and Chromium management
must report both official IDs as enabled `normal` installations with matching
restart versions. The profile stays under the OS temporary root with its
owned/private directory, fixed marker and mode-0600 test-key checks. Only
metadata is inspected; the key is not read by the checkpoint helpers. Failed
runs still remove their generated profile. The default remains cleanup.

The checkpoint binds the unchanged candidate, exact receipt SHA-256, original
Store provenance and observed versions. `loadRetainedStoreUpdateFixture()`
revalidates the actual directory, marker and key metadata, receipt digest and
versions. A stale saved path is not a live process or verified external wait;
the OS may remove temporary files. This does not weaken the native test-key
guard or satisfy the real-update retirement gate.

The live preparation run on bundle
`06e3babd66a2d540ca8527ce7ea4e8a4ca67ec304fc1b9d24a1b25761bc1fae4`
passed 17 phases. Both aggregate extension-parity phases remain incomplete
solely because Chromium returned `no_update` for uBO Lite `2026.1026.1812`.
Official JSON Formatter `0.10.2` and uBO Lite were installed through their
native Store sheets; functional formatting, same-window extension tab
lifecycle, isolated toolbar popup, disable/re-enable and enabled restart
persistence passed. The popup capture was visually inspected. All owned
processes stopped cleanly. No whole-desktop capture/input was enabled.

Local evidence is `.tmp/native-store-update-fixture-evidence/receipt.json`
with sibling `store-update-checkpoint.json`; the earlier Store receipt remains
untouched. The generated profile was revalidated after shutdown and after a
refused attempt to reuse its evidence directory. All **2,145 tests in 276
files** passed, including 18 fixture/marker tests covering incomplete checks,
strict acceptance, candidate drift, unpacked provenance, missing shutdown,
receipt changes, private-key metadata and a removed temporary profile.
This proves preparation/persistence, not an actual published-version upgrade.

### Offline Core file transfer and protected Node worker (2026-11-02)

The host-only Core transfer now has read-only planning, offline file apply and
read-only recovery verification. Plans contain paths, file/directory identity,
counts, explicit lifecycle exclusions and a consistency digest; no key or
decrypted content is returned. The source must have an authenticated encrypted
record, so a legacy CBC-decoded key is never accepted solely from valid base64.
An empty source uses a separate fresh-profile decision. Source schema/aggregate
limits are checked before integrity scans, and foreign-key validation reads
only its first violation rather than materializing an unbounded error list.

Apply requires the exact reviewed plan and an independent destination key.
It rechecks source identity/content and destination identity, acquires an
exclusive transfer lock, initializes a private staging database, semantically
rewraps and verifies its data, closes and synchronizes it, then publishes the
final filename through a no-replace hard link in the same directory. Existing
databases, SQLite side files, recovery locks, linked sources and nonprivate
directories are refused. Successful cleanup leaves one mode-0600 database with
one filesystem link. Source files are never opened through the writable
Kestrel database constructor, migrated or replaced.

Failures before publication preserve the source and any destination that
appeared concurrently. Failures after publication explicitly report a committed
recovery condition and retain the destination. Cleanup failures have their own
bounded outcome. A process crash can still leave encrypted staging/lock files
requiring explicit recovery; automatic crash adoption/cleanup is not exposed.
Recovery verification authenticates both Core files and checks the original
semantic digest. It refuses changed native data and never deletes later work.
It does not switch applications or activate a profile. The source must be
quiesced by the product before final cutover; a read-only snapshot cannot stop
an unrelated process from writing after verification.

The standalone Node build also packages `host-profile-file-transfer.js`.
Its dedicated anonymous pipes support content-free preview, single-use apply,
cancel and read-only recovery checks. Frames are bounded to 64 KiB and output
backpressure pauses input. Keys travel only over the private pipe, remain in
owned buffers, expire with the pending review/recovery and are cleared on
cancel, replacement, consumed-apply failure, EOF or shutdown. The worker accepts no keys in
argv/env, discovers no profiles, opens no network listener and is registered
with no renderer, model tool, Core RPC or extension API. A plan digest or
`approved` JSON field is not a user-authorization boundary: the future native
caller must hold the plan privately and obtain the person's explicit consent.

All **27 focused tests** passed: 18 file/apply/failure tests and nine worker
lifecycle cases. Fault injection exercises a publication collision, failure
before publication, directory synchronization failure after publication,
staging cleanup failure and a source write during verification. Other cases
cover wrong keys, replaced files, invalid/tampered reviews, expiry, cancellation,
private-worker isolation, replay refusal and preservation of later native work.
Only generated private temporary files and keys were used.

Integrated validation passed **2,172 tests in 279 files**, workspace typechecking
and the full native build. Final bundle
`ca863aac40e292d7ac16fbc3cb71db65371c088213bdf332efbfb3b8a87cf1fb`
passed seven packaged transfer-worker phases over its actual bundled Node
executable, including ordinary destination readers, source byte equality,
both-file recovery, later-work preservation and oversized-frame refusal without
input echo (`.tmp/native-core-file-transfer-current-evidence/receipt.json`).
The same bundle passed all 16 native Settings/window/restart phases with equal
before/after digests
(`.tmp/native-core-file-transfer-current-settings-evidence/receipt.json`) and
bundled Core durability/recovery with the fake host-key broker
(`.tmp/native-core-file-transfer-current-durability.log`). The preceding published
head `7503645ccac863972c0c1c2eb7fa4d37f436fe2e` passed full CI `41468336106`
and PR analysis `41468328751`; the new head needs its own CI result.

This completes a packaged Core file-transfer layer, not the user-facing
migration or rollback flow. The native UI/host launcher, legacy Keychain adapter
connection, stable final-profile key allocation, crash-recovery adoption,
large-profile streaming, older schema handling, browser/credential handling,
application/profile activation and user-reviewed cutover still need completion.
No real profile, Keychain item, credential, vendor login or canonical app was
read or changed; no whole-desktop capture/input was enabled by these checks.

### Reviewed recovery after an interrupted Core import (2026-11-02)

Offline apply now writes a paired private lock and immutable journal before
writing imported records. The journal records the reviewed plan, original
worker PID, unique run ID and exact staging-directory/database identities; the
lock binds its SHA-256. Both are bounded metadata files with mode 0600 inside
the private destination directory. They contain no database keys or decrypted
records. Committed/cleanup errors retain their recovery metadata instead of
discarding the information needed after process death.

The protected Node worker can inspect that journal without keys or database
reads, then hold an expiring opaque recovery review for explicit acceptance.
Recovery refuses a live original owner, mismatched metadata, replaced paths,
unknown staging files, wrong keys, changed source data and later native work.
A separate exclusive reservation prevents overlapping recovery workers. Normal
file APIs still reject hard links; the recovery lane accepts exactly the
journal-bound staged/published pair, authenticates its contents and removes
only its redundant staging link. It can finish a verified stage before
publication, a published two-link database, or finalization after the staging
link was already removed. It returns the same read-only both-file verification
receipt and never activates a profile or deletes the published database.

The new tests kill actual generated Node subprocesses at those three boundaries,
and also immediately after journal persistence. An actual live worker is held
at publication to prove a second worker cannot steal its reservation. Other
cases cover journal-only finalization, tampered metadata/permissions, changed
source data, replaced destinations, wrong keys, single-use private-worker
acceptance and preservation of later native work. Test-only preload code
instruments only the generated destination and kills only its own process;
no crash flag or bypass is added to the production worker.

All **2,191 tests in 280 files**, workspace typechecking and the full native
build passed. The 46 focused cases across four files include 17 subprocess
recovery scenarios and explicit preservation of pre-existing journal/recovery
reservation files.

Bundle `95b3c8d071a9055daaf3044a9d76646ed7eee8d1417af0949de54ef24f7eda5b`
passed all five packaged recovery phases using its actual bundled Node
executable, seven normal transfer phases, all 16 Settings/window/restart phases
and bundled Core durability/recovery with the fake host-key broker. The three
receipts have unchanged before/after digests:
`.tmp/native-interrupted-transfer-recovery-evidence/receipt.json`,
`.tmp/native-interrupted-transfer-apply-evidence/receipt.json` and
`.tmp/native-interrupted-transfer-settings-evidence/receipt.json`.
Only generated temporary Core files and in-memory host keys were used. No real
profile, Keychain, credential, vendor login, canonical installation or desktop
capture/input enablement was involved.

Incomplete/corrupt stages and abandoned recovery-worker reservations are
preserved for a separate review. They are not automatically deleted or adopted.
Explicit cancellation/archive handling and recovery of that second reservation
remain required alongside the native migration UI/launcher, profile activation,
large-profile and credential/browser paths. The preceding head
`607bb22f29ce8e704c8cfded3e48ba943adaed14` passed full CI `41474489827`
and PR analysis `41474480600`; the new head requires its own CI result. This
is interrupted Core import infrastructure, not completed migration or release
acceptance.

### Native conversation transfer and data profile selection (2026-11-02)

The Chromium desktop now exposes **Kestrel → Transfer Conversations & Memory…**
and **Use Previous Data Profile…** in its native application menu. A native folder
picker selects the source explicitly. Its selected path uses `realpath`, avoiding
macOS Foundation shortening `/private/var` into the noncanonical `/var` alias.
Stored selection metadata and internal source directories still reject links.
After a separate read-only review consent,
the fixed-purpose legacy key reader unlocks the selected Core database on a worker
queue. Keys travel only over the bundled transfer worker's anonymous private
pipes; there is no new renderer, Core RPC, tool or user-extension entry point.

The review shows conversation, message, memory and timeline counts plus active
tasks, approvals and scheduled jobs that will be retired. Apply stays disabled
until the person confirms that the source Kestrel instance is closed. Policy
`kestrel-host-profile-transfer-in-flight-v2` also cancels pending, running and
approval-waiting scheduled jobs, preserving their definitions and diagnostics
without retaining authority to execute after import. Browser data, saved
credentials, provider setup files and workspace grants are outside this flow.

A new private destination gets a stable final path and its protected native key
before Core directories are created. Verified publication and both-file recovery
verification precede activation. The browser profile's bounded private
`native-core-profile.json` selects a child beneath `native-core-profiles/UUID`;
the running Core stays bound to its launch profile until normal app restart.
The broker accepts only the owning browser profile or its private native child.
Switching to the previous data profile swaps that selection and preserves the
source, imported profile and later native work. It does not replace the installed
application or undo browser changes.

Selection writes use a private staged file, file sync, atomic rename and directory
sync. A pre-commit failure preserves the old selection. A directory-sync failure
after rename reports that the selection was made but final durability could not
be confirmed. It does not claim that activation remained unchanged. Generated
native tests compile the actual storage/controller module with fixture-only sync
failures and cover safe resolution, links, metadata permissions, changed reviews,
selection/restore and both sync failure boundaries.

The new `test:native-profile-transfer-ui` canary creates only marked OS-temporary
source/browser profiles. Its native test mode refuses a real profile or Keychain
password request. The canary exercises the real picker, review, acceptance,
restart, imported conversation and previous-profile UI, then checks source-byte
preservation, cancelled schedule authority and retained later native work. Its
live acceptance result must be recorded separately; the code alone is not proof
that those UI phases passed.

All **2,207 tests in 281 files**, workspace typechecking and the full native
build passed locally. Bundle
`c2f8826414d91ab8516b64f4d270ee2ac2a50dc76c7fc646621cbc0dba5c434f`
passed seven packaged transfer-worker phases, five process-crash recovery phases,
all 16 native Settings/window/restart phases and bundled Core durability/recovery
with the in-memory host-key broker. Candidate digests were unchanged in all
three receipts: `.tmp/native-profile-ui-final-file-transfer-evidence/receipt.json`,
`.tmp/native-profile-ui-final-recovery-evidence/receipt.json` and
`.tmp/native-profile-ui-final-settings-evidence/receipt.json`. The public Settings
capture was visually inspected. These use generated temporary data and do not
exercise the new native transfer menu. These precede the live-test path fix.

The native picker then reproduced and safely rejected a valid OS-temporary
source because Cocoa had shortened its canonical path. The corrected module
passed **2,212 tests in 281 files**, including 20 native source/selection cases
covering both path spellings, explicit folder aliases and rejection of linked or
readable-by-other-users source data directories. The complete native build passed.

Corrected bundle
`1533c596a3564b0d70893f29b96245edaf5d5f4f49f15b58c866cc441c8a16e1`
passed all five live native transfer/switch-back phases. The actual menu, picker,
development-source consent, counts and initially disabled Apply control were
inspected. Applying the reviewed generated source, restarting Kestrel and opening
its imported conversation displayed the generated message. After creating new
work in the imported profile, the native previous-profile confirmation and a
second clean restart restored the original conversation. The inactive imported
database retained the newer work; its inherited scheduled job was cancelled;
source database/key bytes were unchanged. Both conversation captures were visually
inspected. The receipt is
`.tmp/native-profile-transfer-ui-canonical-evidence/receipt.json`.

The same corrected bundle also passed seven packaged transfer phases, five
process-crash recovery phases, all 16 native Settings/window/restart phases and
bundled Core durability/recovery. The three additional receipts are
`.tmp/native-profile-canonical-file-transfer-evidence/receipt.json`,
`.tmp/native-profile-canonical-recovery-evidence/receipt.json` and
`.tmp/native-profile-canonical-settings-evidence/receipt.json`. All four receipts
have unchanged before/after candidate digests. This is generated-data native UI
acceptance, with test keys and no real Keychain, existing profile, credential,
provider login, desktop capture/input enablement or canonical app modification.

The aggregate `verify` command passed dependency/security audits, typechecking,
unit tests, build, native extension checks, the browser benchmark, website E2E
and initial desktop checks, then stopped at the Electron tab-hover preview
assertion. Its focused recheck passed on the unlocked Mac, and every remaining
aggregate command passed when resumed from that checkpoint, including browser,
autofill, onboarding, recovery, approvals, policy, packaged CLI and production
secret scanning. The original aggregate invocation remains recorded as failed.
Logs are `.tmp/native-profile-ui-aggregate-pinned-verify.log`,
`.tmp/native-profile-ui-tab-hover-recheck.log` and
`.tmp/native-profile-ui-verify-remainder.log`. Test-generated tracked screenshots
were preserved under `.tmp/native-profile-ui-aggregate-screenshots` and their
tracked baseline copies restored.

Incomplete-stage archive/cancellation and abandoned recovery reservation handling
remain unfinished. So do large-profile streaming, older schemas, browser and
credential handling, provider sign-in parity, final enabled-control/restart
acceptance, production signing/notarization and canonical installed-app cutover.
The existing app, real profiles, credentials and provider logins remain untouched.

### Resume a retained official Store update fixture (2026-11-02)

`test:native-store-update-resume` revalidates the existing generated checkpoint,
original receipt digest, private temporary profile and normal Store provenance.
It refuses the canonical app, an occupied evidence directory or an already-used
profile. Before launch it reads only the generated Chrome preference metadata to
establish the active installed versions. It then runs the exact selected native
candidate with the existing test key, without reinstalling extensions, changing
versions, toggling enablement or replacing the original checkpoint.

For a retained production-vault fixture, set
`KESTREL_TEST_NATIVE_LOCAL_VAULT=1`. The explicitly selected app can be a separate
private copy only if its entire bundle digest equals the original candidate and
it passes the full production-vault candidate preflight. Both the original and
selected copy must be stopped. Profile/vault identity, original receipt and
checkpoint stay unchanged; the resume receipt records both candidate paths.
This permits reusing identical app bytes, never switching to a different build.
Legacy test-key checkpoints keep their existing behavior.

The canary binds directly to browser-reported CDP targets, avoiding CEF's race
between loaded documents and Playwright automatic attachment. It exercises the
official action extension's own tabs/runtime APIs from its existing options
document, allowing its MV3 background worker to suspend normally.
Restart formatting uses Kestrel's first-party tab API and does not require an
unrelated background worker to remain active. Both contexts keep ordinary user
extensions and web pages isolated from Kestrel's privileged bridge.

```bash
KESTREL_NATIVE_TEST_APP=/absolute/path/to/Kestrel.app \
KESTREL_NATIVE_STORE_UPDATE_CHECKPOINT=/absolute/path/to/generated/store-update-checkpoint.json \
KESTREL_NATIVE_STORE_RESUME_EVIDENCE=/absolute/path/to/new-evidence \
pnpm_config_verify_deps_before_run=false corepack pnpm test:native-store-update-resume
```

Set `KESTREL_NATIVE_STORE_COMPATIBILITY_ONLY=1` to exercise retained official
installations without issuing another Store update query. This still checks
extension functionality, native same-window tab adoption, bridge isolation and
restart persistence. Its receipt records the skipped query and always remains
`incomplete` with exit code 2, even if a version change happens automatically.
It cannot certify upgrade acceptance. Omit the flag for the normal update flow.

Bundle `1533c596a3564b0d70893f29b96245edaf5d5f4f49f15b58c866cc441c8a16e1`
passed all five compatibility phases against the retained Store profile from
bundle `06e3babd66a2d540ca8527ce7ea4e8a4ca67ec304fc1b9d24a1b25761bc1fae4`.
JSON Formatter `0.10.2` and uBO Lite `2026.1026.1812` remained enabled normal
Store installations. A tab created by the official uBO Lite extension stayed in
Kestrel's native window, JSON formatting ran with no privileged web bridge, and
formatting, both installed versions and both existing Core sessions survived a
clean restart. The post-restart formatted JSON capture was visually inspected.
The candidate digest was unchanged in
`.tmp/native-store-resume-final-options-evidence/receipt.json`. The earlier
direct-target worker run also passed the same compatibility phases in
`.tmp/native-store-resume-bound-target-evidence/receipt.json`. Admission checks
also rejected a missing candidate, the canonical app and occupied evidence before
profile launch, preserving existing evidence.

Chrome's update query succeeded with `no_update`; no installed version increased.
The receipt therefore reports `incomplete` and exits **2**, preserving the fixture
for a future published update. Exit **0** requires a genuinely increased normal
Store version plus the compatibility checks; an unsuccessful query or failed
compatibility phase exits **1**. This additional receipt does not replace or relax
the strict retirement validator, and it does not certify a fresh Store install
on this candidate, existing user data, signing or canonical cutover.

### Keep an interrupted preparation and retry separately (2026-11-02)

A failed plan/apply/activation now offers **Keep Files & Start Again**, **Show
Prepared Folder** and **Cancel**. Keeping files confirms that Kestrel's private
transfer worker stopped, preserves the old preparation at its existing canonical
path and opens a new source picker. The next review allocates a separate stable
destination and requires source closure and Apply acceptance again. An active or
previously selected data profile cannot be discarded through this path. The old
files, SQLite recovery metadata and profile key identity remain available for
later review; this action does not move or delete them.

The native host retains an unconfirmed worker instead of dropping its task
handle or starting another transfer. Shutdown checks the launched child's parent
and kernel start time before signalling it, waits for termination and uses a
bounded forced-stop fallback for that same child. Identity mismatch refuses the
signal. Verified imports are selected only after worker termination is confirmed.
Protected pipe deadlines use a monotonic clock. No new renderer, Core, extension
or tool route is added.

The actual native module passed **23 focused cases**, including real subprocess
checks for normal termination, a paused child that ignores termination and a
mismatched start time that must remain unsignalled until fixture cleanup.
All **2,215 tests in 281 files** and the full native build passed.

Bundle `ebde540cfe45b746f71832418c51e873296ba81720ad06dadffacb2058958ba9`
passed eight live preservation/retry phases in
`.tmp/native-transfer-preserved-retry-ui-evidence/receipt.json`. After the first
native review, a test-only preload killed a separate bundled Node transfer worker
immediately before publication, leaving a real encrypted stage and paired
journal/lock in the prepared destination. The app refused to overwrite it at
apply and again during a subsequent review. The native Keep Files action opened
a fresh picker, and the second accepted transfer used a different destination.
The imported conversation appeared after restart; switching back restored the
original conversation and retained later work in the imported profile. The source
database/key bytes, every interrupted database-directory file and its independent
test key were unchanged. A new read-only private-worker inspection still
recognized that original stage for recovery. Both conversation captures were
visually inspected.

The same bundle passed seven packaged transfer phases, five forced-process-death
recovery phases, all 16 native Settings/window/restart phases and bundled Core
durability/recovery. Receipts are
`.tmp/native-transfer-preserved-retry-file-evidence/receipt.json`,
`.tmp/native-transfer-preserved-retry-recovery-evidence/receipt.json` and
`.tmp/native-transfer-preserved-retry-settings-evidence/receipt.json`. All four
receipts have unchanged before/after candidate digests. The test-only crash
preload and new retry mode belong only to the generated fixture; the app has no
crash flag or approval bypass. No real profile, Keychain, credential, vendor login,
canonical app or desktop capture/input permission was changed.

Run the interactive retry test with `KESTREL_TEST_NATIVE_TRANSFER_RETRY=1` alongside
the exact `KESTREL_NATIVE_TEST_APP` and a fresh
`KESTREL_NATIVE_PROFILE_UI_EVIDENCE` directory when invoking
`test:native-profile-transfer-ui`. Ordinary mode retains the original five-phase
workflow. Prepared-profile management and in-place archive/adoption of incomplete
stages or abandoned recovery reservations remain unfinished, along with the
other existing-profile, browser/credential, signing and canonical-cutover gates.

### Native microphone permission and capture lifetime (2026-11-02)

Home and Agent voice capture now use the native macOS microphone authorization
route. The app carries a microphone purpose string and audio-input entitlement.
CEF admits audio-only requests from the owned top-level Kestrel document only
after macOS authorization; other origins retain Chromium's existing permission
handling. The owned document cannot use this path for camera, mixed media or
screen capture. Permission transport budgets allow time for the human prompt.

A shared capture owner prevents concurrent starts, invalidates pending permission
and stream acquisition when the composer closes, and immediately stops a stream
that arrives after cancellation. Agent capture and transcription are scoped to
the selected conversation. Both composers display a requesting state and keep
their microphone button disabled while permission is pending. Closing or changing
the conversation cancels pending capture and prevents a not-yet-dispatched
recording from being sent for transcription. Late transcription results cannot
change the new conversation's draft.

The native build and **2,225 tests in 283 files**, workspace typechecking and two
native system/policy fixtures passed. The policy fixture covers authorized audio,
denied OS authorization, child frames, other documents, camera, screen and mixed
requests. Bundle
`689a29cb4990d6ebfa5dbc537dd825c857a2d175be361ecebbff7145760862e2`
passed five bundled UI cancellation/screenshot phases in
`.tmp/native-voice-mock-remount-evidence/receipt.json`: both Home unmount and real
Agent session switching were exercised with deferred permission and deferred
media. No recorder started and no transcription was dispatched in those cases.
These fixtures mock only their own first-party document; they do not authorize
the operating system or enable real recording.

With explicit user approval, the same bundle passed the six-phase test in
`.tmp/native-voice-approved-capture-evidence/receipt.json`. Its unmocked native
permission route and Chromium media APIs recorded one second, produced 12,568
bytes and ended every audio track. Audio remained in page memory and was
discarded; it was not saved or submitted for transcription. This proves native
capture, not speech recognition or a provider's transcription service. The same
bundle passed all 16 native Settings/window/restart phases in
`.tmp/native-voice-final-settings-evidence/receipt.json`. Candidate digests were
unchanged before and after each run. A separate generated-profile layout check
found no settled widget overlaps after conversation selection or resizing, and
the actual native Home/chat window was inspected on the unlocked Mac. The
installed canonical app remains the previous Electron build.

The complete `corepack pnpm verify` command also passed on this source with the
native candidate explicitly pinned. This includes repository audits, production
dependency audit, typechecking, unit tests, build, native extension checks, browser
benchmark, website E2E, desktop setup/browser/autofill/recovery/approval workflows,
packaged CLI, editor integrations and the production secret scan. Its log is
`.tmp/native-voice-aggregate-verify.log`. Generated tracked screenshots were
preserved separately before restoring their known pre-check copies.

Run `test:native-voice` with the exact noncanonical `KESTREL_NATIVE_TEST_APP` and
a fresh `KESTREL_NATIVE_VOICE_EVIDENCE` directory for the default mocked checks.
CI runs this default mode. Only after specific user approval, set
`KESTREL_TEST_NATIVE_MICROPHONE_CAPTURE=1` to add the one-second real capture;
macOS security prompts must be handled directly by the person. That approval
does not authorize additional recordings or transcription.

The harness also terminates its owned candidate immediately when interrupted,
including while an evaluation or permission promise is pending. Its non-recording
interruption fixture exited with the expected failure code and `INTERRUPTED`
receipt, left no candidate process, and preserved the candidate digest. Evidence
is `.tmp/native-voice-interrupted-evidence/receipt.json`; that deliberate failed
receipt is not counted as a successful capture run.

Onboarding now describes a successful provider probe as a route check; only the
verified local-model path claims a real model response. Authentication status
and model inference remain distinct. The completion gate is unchanged.

CI run `41510928583` for the preceding `57465130` commit never started its desktop
job: GitHub could not acquire a hosted macOS arm64 runner. Its Core/website/security
job passed. Separately, CodeQL aggregation reported 16 annotations also present
on the two preceding inspected heads, despite successful analysis jobs; those
heads did not have fully green required checks. Three annotations concerned
fixtures added by this PR: role reflection into HTML/script and a hostname suffix
check. Fixture roles now come from a literal allowlist, malicious/duplicate roles
are rejected, and DuckDuckGo uses an exact or dot-boundary hostname check. The
focused attack cases pass; remote CodeQL must confirm the new result. The other
13 flagged lines predate the PR merge base; changed data flows were not audited
as part of this comparison. No security check or retirement gate was weakened.

### Bounded voice decoding and private-key redaction (2026-11-02)

Core now validates voice recordings with a canonical padded/unpadded base64
comparison, without the suffix expression that repeatedly rescanned malformed
padding. The decoded 25 MiB limit is checked before allocation. Invalid padding,
garbage, whitespace, URL-safe substitutions and noncanonical end bits are rejected
before transcription-provider dispatch; valid standard encodings preserve their
exact bytes.

Private-key redaction now advances through recognized markers once. Complete
blocks require matching labels. Nested, mismatched or unterminated blocks, and
recognizable private-key headers with missing closing dashes, redact the remainder
conservatively. ASCII whitespace variants are recognized; arbitrary prose and
incomplete PRIVATE/KEY words are outside that recognition policy. Memory capture
uses the shared redactor without a second full-block expression. Per-result token
deduplication and model-visible result limits remain enforced.

The full native build, workspace typechecking and **2,255 tests in 284 files**
passed. Regression cases include long malformed padding, the exact decoded-size
boundary, provider non-dispatch, 40,000 unmatched private-key markers, multiple
valid keys and malformed delimiters with trailing synthetic secrets. The complete
repository `verify` run recorded above passed at the preceding `9b7bd7af` source;
these later Core changes received the unit/type/build and bundled checks below.

Current bundle
`16649a22c19c91d9547cdc7294c9932b94cd72bf28a6d3e07078a018e7b57841`
passed all 26 native workflow phases in
`.tmp/native-core-input-guards-desktop-evidence/receipt.json`: actual Home-to-Core
tasks through a loopback synthetic provider, companion handoff, busy-task and draft
preservation, granted workspace operations and containment refusal, private-field
isolation, native browser input/downloads, Core crash recovery and full restart.
The completed companion conversation was visually inspected. The same bundle
passed all five mocked voice lifetime checks in
`.tmp/native-core-input-guards-voice-evidence/receipt.json`; its rendered Home/chat
capture was inspected. No additional microphone or whole-desktop capture/input
was authorized or performed.

A separate five-phase probe used the actual bundled Node executable, supervisor,
protected IPC and Core service. Only fetch was replaced with an in-memory synthetic
transcription response; every other fetch was refused. Valid padded/unpadded
inputs uploaded the exact four synthetic bytes. Five invalid requests, including
1,000,003 characters of malformed padding, caused no further provider calls. Core
still answered snapshots, redacted complete/nested malformed key content through
the real memory route, and retained the session and two redacted memories after
same-generated-key restart. Its receipt is
`.tmp/native-core-input-guards-probe-evidence/receipt.json`. An initial
assertion-only failure expecting decoder wording for an input rejected earlier by
the service schema is preserved separately. No product code changed for that
correction. All receipts show the unchanged candidate digest; the probe stopped
its owned processes and removed only its generated profile. This does not verify
a hosted transcription service or move any real profile or credentials.

At `9b7bd7af`, both the desktop/package and Core/website/security CI jobs passed.
CodeQL aggregation reported 14 annotations: two fixture findings cleared, while
the recovery-heartbeat fixture still embedded an encoded role in JavaScript.
That endpoint now serves one constant script for every admitted role and reads
the role from its URL at runtime. Both focused fixture tests pass, and all 26
native workflow phases passed again against the unchanged `16649a22` bundle in
`.tmp/native-core-input-guards-constant-pulse-evidence/receipt.json`. Remote CodeQL
must confirm the final result; successful analysis jobs alone do not clear its
aggregate findings.


## Native Knowledge recovery and picker ownership (2026-11-02)

The Memory page now exposes **Agent knowledge and recovery** for the selected
agent. Its existing scoped inspector and explicit restore preview are reachable
from the Memory view. These backups contain eligible standalone knowledge in
the same profile and scope; they do not transfer profiles, credentials, chats,
source history or browser state.

`NativeMemoryRecoveryHost` privately requests Core export/preview and handles
the selected file. Only native save/open operations are renderer-admitted;
direct renderer export/preview requests are rejected at both native ingress
layers. Ciphertext, keys and selected file paths do not return to the renderer.
The host bounds UTF-8 files at 16 MB, refuses final symlinks, hardlinks, changing
files and non-regular objects, and checks file/directory identity through held
handles. New backups use an exclusive 0600 file and file/directory sync. This
is an exclusive direct write, not atomic publication; failures after creation
preserve the incomplete file and report that outcome instead of deleting it.

Fixed-purpose NSSavePanel/NSOpenPanel operations travel over the private dialog
relay. Page ownership cancels both queued and sent recovery requests, closes
the Cocoa panel and ignores late selections. A shared worker predicate covers
plugin and recovery cancellation. A real page-close test caught a plugin-only
gate in the worker connection; the fixed build was tested again on screen.

The latest candidate is
`2fcb3499158dbcafe5269d5d676aef89372348e21fb4e0f2006b4a2ab4d5b360`.
It passed three real native picker/owner/restart phases in
`.tmp/native-knowledge-lifetime-fixed-evidence/receipt.json` and 24 broader native
workflow/window/restart phases in
`.tmp/native-knowledge-lifetime-fixed-workflow-evidence/receipt.json`.
The generated fact was scrolled into the viewport after restart and its capture
was inspected. Candidate digests matched before and after both runs.

The preceding candidate
`2d59a7a5a72f3794b08f13f923f2cadb8677cff1b53fcf382481c362209e1e16`
passed all nine generated-profile recovery phases: actual Cocoa save/open and
cancellation, private encrypted file, existing-record preview/cancel, wrong
scope and damaged-file refusal, explicit missing-record restoration preserving
existing records, and Core inspection after full app restart. Receipt:
`.tmp/native-knowledge-ui-final-evidence/receipt.json`. This was before the
worker cancellation fix; it is not substituted for the latest candidate's
owner-lifetime result. Two earlier harness failures (CEF attachment and exact
wrapped-label matching) and the interrupted failing owner test remain recorded.

The final source passed **2,306 tests in 287 files**, workspace typechecking,
focused host/relay/transport checks and a full native rebuild. The new aggregate
`pnpm verify` run passed audits, typechecks, unit/build/native checks, browser
benchmark, 50 website E2E cases and desktop checks through the file-icon guard,
then stopped at the Electron tab-hover preview assertion. A focused retry also
failed. macOS was subsequently confirmed locked; focus-dependent verification
is pending an unlocked run. The aggregate is not a pass. These tests
used marked generated profiles and test keys, with no real Keychain, existing
profile, microphone or desktop-input access. The canonical installed app has
not been replaced.

Routing prompt budget/list parsing, anchor punctuation trimming and bounded
routing metadata checks now avoid four confirmed polynomial scans. An
independent review found no semantic regression in those replacements. Store
test assertions compare the parsed URL origin rather than a hostname prefix.
Remote CodeQL at `1f3d618a` confirmed that the four polynomial-scan findings
and Store URL-prefix finding cleared. Five fingerprint/password-hash annotations
remain; all four language analyses passed. Core CI is still running and the
desktop job is queued. Packaged CLI, editor integration and the production
secret scan also passed separately after the aggregate stopped. The preceding
head’s Core CI passed and its desktop job was cancelled.

A subsequent source-only email-anchor fix replaces an adjacent polynomial
email scan while preserving its permissive matching grammar, Unicode folds,
word boundaries and partial-TLD continuation. The actual public API matched
the former expression on 50,000 deterministic mixed inputs; a separate prototype
covered 349,623 exact cases and every Unicode scalar. Final source passed
2,314 tests in 287 files, Core typechecking, standalone Core build and Node/Core
smoke. This later Core edit is not yet rebuilt into the native candidate above.

Remaining security work includes embedding fingerprints persisted outside
encrypted payloads, including stale asynchronous embedding writes. Those require a real remediation and migration, not a global
suppression. Native diagnostics/local-profile backup, other native integration
routes, existing-profile/vendor-login acceptance, actual Store version upgrade,
release signing/notarization and canonical cutover remain unfinished.


## Native diagnostic export and current validation (2026-11-02)

The native host now implements diagnostic export from Settings and Readiness
through a fixed-purpose Cocoa Save panel. Core gathers allowlisted app/runtime
metadata and readiness counts; the host writes a new 0600 JSON file. Only a
saved/cancelled result returns to the renderer. Report contents and file paths
stay in the private host. No Finder path or raw provider/error content is
forwarded. The existing Electron adapter remains compatible with the shared
host-neutral envelope builder.

Knowledge backups and diagnostics share the exclusive private-file writer.
It retains the existing final-symlink, identity, ownership, link-count, bounded
write, sync and abort checks. Incomplete files after creation are preserved and
reported honestly. Queued/sent file requests share page-owned cancellation
through worker, broker and Core. The fixed native dialog accepts JSON only;
caller-supplied report content, filename, path or configuration is not admitted.

Current ad-hoc candidate:
`ef5179289355a110e7bbdf7c970d839a2bd26b57c5701ba3e3c0e05cebd40d9f`.

- All four actual Cocoa/UI phases passed: cancel without a false success, save
  a private content-free file with a visible success notice, close the requesting
  Settings tab to dismiss its pending picker, and verify Settings/Core data after
  full restart. Receipt: `.tmp/native-diagnostic-ui-evidence/receipt.json`.
  The saved Settings capture and generated report were inspected.
- Six bundled Node/private Core phases passed with explicitly simulated picker
  replies and permission-status probes: file privacy/projection, cancellation,
  existing-destination refusal, final-symlink refusal, matched cancellation with
  late-selection rejection, and shutdown with no owned workers left. Receipt:
  `.tmp/native-diagnostic-bundled-evidence/receipt.json`. This is protocol proof,
  not an additional Cocoa test.
- Twenty-three broader native workflow/restart phases passed at the same digest:
  `.tmp/native-diagnostic-workflow-evidence/receipt.json`. All receipt digests
  matched, and the candidate digest was checked again after aggregate validation.
- **2,326 tests in 289 files**, workspace typechecking and the full native build
  passed. The new complete `pnpm verify` invocation also passed audits, production
  dependency audit, typechecks/units/build, native extension compatibility, browser
  benchmark, 50 website E2E cases, all desktop workflows, packaged CLI, editor
  integrations and the production secret scan. Log:
  `.tmp/native-diagnostic-aggregate-verify.log`. Strict extension retirement
  acceptance remains separate from these passing compatibility helpers.

The earlier aggregate stopped at tab-hover preview while macOS was locked. The
unchanged focused check passed once unlocked, and the new full run passed.
Eight known generated screenshot outputs were preserved under
`.tmp/native-diagnostic-aggregate-images-after/` before restoring their exact
pre-run baselines from `.tmp/native-knowledge-aggregate-images-before/`.

Remote CI at `c7dc3455` passed its desktop/package job but its Core unit job
skipped 23 profile-selection cases after the fixture compiler exceeded Vitest's
ten-second hook. The compiler already had a 30-second subprocess deadline. SDK
lookup is now bounded at five seconds and this one hook at 40 seconds; runtime
assertions and compiler bounds remain enforced. All 23 focused cases passed
after the change. New-head CI and the five remaining fingerprint findings must
still be resolved; no global timeout or security suppression was added.

All new execution used generated profiles and test keys. Chromium used its
development mock Keychain and Core used its disposable test-key route. There
was no new microphone capture, desktop control, real-profile transfer, provider
login movement or canonical installation. The new build also includes the
subsequent linear email-anchor change described above.

Remaining release scope is unchanged: embedding fingerprint privacy/stale-write
remediation; native local-profile backup and external-secret/Google Workspace
integrations; existing-profile and vendor-login acceptance; large/older-profile
and interrupted-preparation management; an observed published Store upgrade;
production identity/signing/notarization and the canonical Chromium cutover.
Developer ID credentials are unavailable, and `/Applications/Kestrel.app` remains
the existing Electron installation until the full cutover is proven.

## Transient redaction fingerprints (2026-11-02)

Tool-result redaction now uses a random 32-byte HMAC key for each operation,
shared across nested output and error values. Matching values retain the same
numbered placeholder within that operation, including matches across secret
kinds. Separate operations produce unrelated fingerprints. A `finally` block
clears the key buffer on success, truncation and exceptions; unavailable secure
randomness fails closed. This does not claim that all crypto-library memory is
erased or repair the separate persisted embedding fingerprints.

Validation passed 2,331 tests in 289 files, workspace typechecking and a full
native build. Candidate bundle SHA-256:
`1662b3e36098c611f2d10b66fcebf423e57dbd08e16d7b4a4ea5b1f20b780d6e`.
The same bundle passed 23 native workflow phases in
`.tmp/native-redaction-hmac-workflow-evidence/receipt.json`, and six bundled
Core phases in `.tmp/native-redaction-hmac-bundled-fixed-evidence/receipt.json`.
The latter checks repeated redactions and persistence across restarts using
generated fixture data; network transcription responses are simulated. Its
first attempt incorrectly expected numbered placeholders in stored memories,
which intentionally normalize assignments to `[redacted]`; the corrected
assertion passed without an implementation change. No new microphone capture,
real Keychain access or desktop control was performed. The full aggregate
verification pass remains the preceding diagnostic checkpoint above.

Exact-head CI at `96851b32` passed Core after the fixture-hook fix. Desktop CI
passed 49 of 50 browser benchmark workflows, failing session continuity on an
aborted navigation (`-3`). CodeQL still reported the five fingerprint findings
on that preceding commit. Neither current-head CI nor complete release
readiness is implied by these local passes.

## Coherent memory-job transitions (2026-11-02)

Claiming or completing a memory job previously updated SQL fields while leaving
the encrypted payload unchanged. Callers could receive `pending` and attempt
zero after acquiring a lease, and failure handling could skip a running job.
Claims, completion and retry/failure now persist both representations inside
their transaction. Expired leases and exhausted jobs are repaired in bounded
pages. Legacy reads validate unchanged identity fields and project validated
SQL transition metadata without rewriting source bytes; the next transition
repairs the payload. Explicit queue updates, including retry-policy changes,
retain their existing behavior.

Eleven new tests cover acquired state, reopen persistence, retry limits/due
times, more than two pages of expired leases, legacy read-only projection,
identity mismatch, malformed metadata and transaction rollback. All 2,342
tests in 290 files and workspace typechecking passed. The native rebuild passed
23 workflow phases with unchanged bundle digest
`16709dfc9493e7b87f877e0da6173e05f0787e33f3b121dd87edbe79c784754c`.
Receipt: `.tmp/native-memory-job-workflow-evidence/receipt.json`. The generated
provider companion conversation was visually inspected.

Seven actual bundled-Core probe phases passed in
`.tmp/native-memory-job-bundled-evidence/receipt.json`. The new phase runs real
maintenance, inspects all 12 generated jobs after Core stops, decrypts their
payloads using the fixture key and verifies SQL agreement, then verifies the
12 completed jobs retain their status and attempt counts after restart. Fetch
is simulated only for the preceding synthetic transcription phases; no real
microphone, external network, Keychain or user profile is involved. An initial
probe import failed before execution because the workspace root does not
directly depend on SQLite; resolving it through the database package corrected
the harness. All owned Core processes stopped and generated profile files were
removed. A final source-only cleanup restored unchanged queue/getter formatting.

This repairs job-state coherence, not stale-worker fencing or legacy profile
transfer projection. Those remain part of the embedding/privacy and versioned
transfer work; current transfer checksums and recovery policy were not changed.

## Browser benchmark login sequencing (2026-11-02)

The desktop CI failure at `96851b32` came from navigating onward while the
fixture's async login handler was still awaiting its state response. Corpus
1.1.1 (workflow revisions 2 for session continuity and logout) now observes the
authenticated account page before the next direct navigation. This adds a
completion check; it does not retry clicks, ignore aborted navigation or relax
billing/logout predicates. The corpus version and pinned digest changed
explicitly.

A controller-only test wrapper delayed the generated loopback login state
response by 250 ms. The prior workflow failed to reach authenticated billing;
both corrected workflows passed under the same delay. The unchanged full
benchmark then passed all 50 cases, and all 12 benchmark unit/fixture cases
passed. Reports: `.tmp/native-ci-delayed-login-before.json`,
`.tmp/native-ci-delayed-login-after.json`,
`.tmp/native-ci-login-full-benchmark.json`. This change affects benchmark data,
not app runtime code; the native bundle remains `16709dfc…`. Exact new-head
remote CI is still required.

## Memory-job lease authority (2026-11-02)

Every new claim now receives a fresh UUID stored only in its encrypted job
payload. Completion and failure require that exact claim token and an unexpired
lease. Reclaim, retry, exhaustion and completion clear retired authority. A
second connection can reclaim an expired job without allowing the previous
worker to complete or fail its replacement. Maintenance counts only successful
state transitions, and profile transfer clears the token while cancelling a
running job; the source remains unchanged. Legacy jobs without tokens retain
their read compatibility until a new claim supplies one.

All 2,343 tests in 290 files, workspace typechecking and the native rebuild
passed. New coverage exercises expiration, missing/wrong/old tokens and two
database connections; the transfer case checks source authority is preserved
and destination authority retired. Current bundle digest:
`214f83092cc0a765cb9a02436d4354cdc88b65b7f4636bbad3d58fe951807810`.
It passed 23 native workflow phases, seven actual bundled-Core phases
(including 12 completed maintenance jobs retained after restart), seven
packaged transfer phases and five process-death/recovery phases. Receipts:

- `.tmp/native-memory-job-fencing-workflow-complete-evidence/receipt.json`
- `.tmp/native-memory-job-fencing-bundled-evidence/receipt.json`
- `.tmp/native-memory-job-fencing-transfer-evidence/receipt.json`
- `.tmp/native-memory-job-fencing-transfer-recovery-evidence/receipt.json`

All four receipts retain the same before/after digest. The generated provider
conversation screenshot matches the previously inspected complete conversation.
A separate lifecycle attempt reached 20 passing phases but could not perform
the native last-window close because macOS was locked. It timed out and cleaned
up; its failed receipt remains under
`.tmp/native-memory-job-fencing-workflow-evidence/`. The complete 23-phase run
above did not request that lifecycle step. Unlock is pending; current-bundle
window-close/reopen proof is not claimed. The full aggregate pass remains the
earlier diagnostic checkpoint, and the canonical Electron app remains intact.

Job-status fencing does not yet guard the embedding write performed before
completion. Atomic owner-generation, eligibility and result-commit checks,
persisted fingerprint migration and versioned transfer recovery remain required.

Remote CodeQL still reported all five fingerprint findings on `e1e44fe0`,
including the HMAC site. Its
[sensitive-call heuristic](https://github.com/github/codeql/blob/main/javascript/ql/lib/semmle/javascript/security/SensitiveActions.qll#L25-L35)
classifies calls with password-like string arguments as producing password
data; these calls format public numbered redaction placeholders. This explains
the reported source, but does not declare the findings cleared or resolve the
separate persisted-content fingerprint issue. No query suppression or security
gate change has been added.

## Atomic embedding result guards (2026-11-02)

An embedding result previously wrote its vector before job completion checked
lease authority. Core now takes a private snapshot of the claimed job and its
owner before dispatch. The snapshot contains the canonical input text and the
encrypted owner row identity; it is neither persisted nor returned to the
renderer. Within one SQLite transaction, result application rechecks the job
token, lease, owner identity and input, then writes the vector, timeline owner
status and job completion together. Failure rolls back the transaction. A stale
input also prevents fallback-provider dispatch.

Fresh encryption IVs on normal owner writes distinguish same-clock edits,
A-to-B-to-A changes during a pending request, and deletion/recreation of the
same ID. This is deliberately conservative: even a metadata-only owner rewrite
can discard a pending result and require retry. It introduces no SQL migration,
new persistent owner state or transfer-checksum reinterpretation.

All 2,370 tests in 291 files, workspace typechecking and a native rebuild passed.
The new database cases cover all seven owner types, stale/expired claims,
unavailable results and rollback after an owner-write failure. Four actual Core
tests hold a provider request across an edit or delete/recreate and verify that
neither a result nor a fallback dispatch survives the changed input. Initial
fixture failures used an invalid timeline status and omitted foreign-key parent
records; correcting those fixtures left implementation assertions intact.

Current bundle digest:
`0268e2944d8206e4ab8351c04f92aa65cbc75d89d4dd2333ce0fab1caf6ed7f0`.
It passed 23 native workflow phases in
`.tmp/native-embedding-result-workflow-evidence/receipt.json`. The generated
completed provider conversation was visually inspected. Eight actual
bundled-Core phases passed in
`.tmp/native-embedding-result-validated-bundled-evidence/receipt.json`: all 12
generated maintenance jobs matched SQL/encrypted state and retained completion
after restart, and seven actual local vectors matched current owner text,
dimension and owner status. Only the separate synthetic transcription fetch
replies were simulated. Both receipts retain the same before/after digest; all
owned processes stopped and generated Core data was removed.

This guards result application during a request. Completed-job cache identity,
stable owner generations, invalidation of existing vectors after later writes,
transitive source-policy revocation/regrant, legacy fingerprint migration and
versioned transfer/recovery remain unfinished. The five remote CodeQL findings
are not declared cleared. Current native close/reopen acceptance still awaits
unlock, and the canonical Electron installation remains preserved.

## Current bundle verification and retained Store compatibility (2026-11-03)

Full `pnpm verify` passed against the published `cab99a65` application changes:
audits, production dependencies, types, all 2,370 tests, builds, native extension
compatibility helpers, browser benchmark, 50 website E2E cases, desktop flows,
packaged CLI, editor integration and production secret scanning. Strict
extension-retirement criteria remain separate from the compatibility helpers.
Log: `.tmp/native-embedding-result-aggregate-verify.log`. Eight generated tracked
screenshots were preserved under
`.tmp/native-embedding-result-aggregate-images-after/`, then restored to their
exact pre-run baselines from
`.tmp/native-embedding-result-aggregate-images-before/`.

The aggregate rebuilds the native host. Its resulting bundle digest differs
from the earlier `0268e294…` artifact:
`69dd83ca7e4bb5d9775fe5e92e921877a5d0257acc8dc45839f3439a4e3bf246`.
That exact resulting bundle was checked again:

- 23 complete native workflow phases:
  `.tmp/native-embedding-result-post-verify-workflow-evidence/receipt.json`.
- Eight actual bundled-Core phases, including 12 retained completed maintenance
  jobs and seven owner-bound local vectors:
  `.tmp/native-embedding-result-post-verify-bundled-evidence/receipt.json`.
- 24 native workflow phases including an actual last-window close/reopen:
  `.tmp/native-current-window-lifecycle-evidence/receipt.json`. The Mac became
  accessible, the native close control was exercised and Home reopened with the
  same three Core processes. The earlier locked attempt remains a failed run.
- Five retained official Store compatibility phases:
  `.tmp/native-store-current-compatibility-evidence/receipt.json`. Official
  JSON Formatter `0.10.2` and uBO Lite `2026.1026.1812` remained enabled normal
  installations. The official extension created a tab in Kestrel's native
  window, formatted JSON had no privileged bridge, and formatting, both versions
  and every original Core session survived restart. The formatted JSON capture
  was visually inspected.

All four receipts retain the same before/after bundle digest. The Store run used
the new compatibility-only mode: no update query or reinstall, no observed
version upgrade, deliberately `incomplete`/exit 2. Original checkpoint and
receipt were preserved; the generated Store profile remains available for a
future published upgrade. Syntax and all 23 retained-profile/retirement tests
passed for the harness change. Default update behavior and strict retirement
validation are unchanged.

The canonical `/Applications/Kestrel.app` remains the existing Electron app.
Current source/application verification and current Store compatibility are
proven separately from canonical cutover, existing-profile/vendor-login
acceptance, privacy migration, production signing and the still-unobserved
published Store upgrade. No new microphone capture, desktop-control permission,
real Keychain access or real-profile mutation was performed.

## Native app data backup and scoped recovery checks (2026-11-03)

The native Readiness page now creates a verified backup of the active Core
profile's app data. Its native folder picker explains the scope before the
copy starts. Conversations, task records, settings, encrypted Kestrel credential
records, installed plugins and learned skills are included. Browser history,
cookies, website logins, other Core profiles, provider CLI stores, downloaded
models and external project folders are excluded. Only `secure/credentials`
is selected from the secure directory; database keys and credential master keys
are excluded. These backups require the same Mac, original profile path and
original Keychain identity. This is not a complete Chromium-profile backup or
a portable restore/import feature.

The host reserves maintenance before admitting other work, confirms a clean
Core exit, checks source identity and the selected inventory, copies privately,
independently verifies file hashes, syncs files/directories and publishes through
macOS `renameatx_np(RENAME_EXCL)`. A pre-existing destination, including an empty
folder, cannot be overwritten. An error after publication preserves the backup
and reports unconfirmed durability. Interrupted private staging directories are
retained: automatic recursive cleanup cannot safely delete a path that may have
been replaced. The backup never exports its profile key.

Core ownership is retained until an actual process exit. A forced or uncertain
exit cannot authorize a database copy or a replacement Core. Quit interrupts
the existing maintenance stop, first requests orderly service shutdown and then
uses bounded termination if necessary. A completed backup remains available
when Core restart fails. The renderer receives a UUID receipt and file counts;
Finder reveal resolves an encrypted host receipt and rechecks directory identity
instead of accepting a renderer-provided path. Readiness distinguishes the
receipt's folder identity from a new content or restoration check.

The initial focused suite passed 117 checks, and the full unit suite passed
2,427 tests in 294 files. Workspace typechecks and native builds passed. The
bundled backup canary passed 16 phases on artifact
`3da0b588643d018646ad10bf4543bf7972c0d39598e744ede7030226692fecf4`:
`.tmp/native-backup-bundled-recovery-evidence/receipt.json`. Its picker, permission
and profile-key replies are synthetic private-pipe messages; its bundled Node,
Core processes, native publication binding, encrypted SQLite and credential
records are real. It verifies cancellation without restart, concurrent mutation
rejection, clean stop/restart by PID, manifest hashes, decryptable fixture data,
key/browser/model/project exclusions, encrypted receipts, persisted reveal and
replaced-directory refusal. A separate test-only offline recovery to the SAME
generated profile path reopened the original conversation/message and credential
with the original generated key while preserving its pre-recovery Core folder.
That test does not expose a production restore flow or verify a real Keychain.

The first live Cocoa run verified cancellation and visibly created a backup,
but failed on a temporary maintenance error left in the chat panel. The UI now
clears that specific error after a successful post-maintenance refresh and waits
for initial readiness before accepting a backup click. A later attempt was
interrupted when the Mac locked; both earlier receipts remain preserved.

After the Mac became accessible, all five real Cocoa/UI phases passed on the
final candidate digest
`adfe7137d33e9798b09e8c71864f5e4307b17e017775632e3624bf6ffc31639b`:
`.tmp/native-backup-ui-current-evidence/receipt.json`. The observed picker Cancel,
exact generated-folder selection, visible verified receipt, selected Finder
folder and picker dismissal when its owner tab closed were real native actions.
A complete native restart retained the generated Core session and backup. The
created-backup screenshot was visually inspected; the temporary chat error was
absent. Initial workspace activity caused one admission rejection before the
picker; a real UI retry after it settled succeeded, as recorded in the separate
operator observations. No active task or admission guard was bypassed.

The same final candidate passed 16 bundled backup/recovery phases with an
explicit successful receipt at
`.tmp/native-backup-current-receipt-evidence/receipt.json`, seven packaged transfer
phases at `.tmp/native-backup-current-transfer-evidence/receipt.json`, five
process-death recovery phases at
`.tmp/native-backup-current-transfer-recovery-evidence/receipt.json`, and 16 native
browser/Settings phases at
`.tmp/native-backup-current-workflow-evidence/receipt.json`. The final candidate also passed all 26 provider, companion, workspace,
attachment, isolated browser/download, approval, crash and restart phases at
`.tmp/native-backup-current-full-desktop-evidence/receipt.json`. Its completed
companion conversation capture was visually inspected. Five retained official
Store compatibility phases passed at
`.tmp/native-backup-current-store-compatibility-evidence/receipt.json`: both
normal official installations, extension-created native tabs, formatted JSON,
Core sessions and versions survived restart. This compatibility-only run made
no update query; it deliberately remains `incomplete`/exit 2 for upgrade
acceptance. The original retained Store checkpoint was preserved. Each receipt
retains matching before/after bundle digests. Full `pnpm verify` passed again:
`.tmp/native-backup-aggregate-verify.log`. All eight generated tracked screenshots
were preserved under `.tmp/native-backup-aggregate-images-after/` and restored
byte-for-byte from `.tmp/native-backup-aggregate-images-before/`. A final focused
67-check pass and native rebuild cover the final message wording and nonblocking
file opens. Canonical installation, existing-profile acceptance, production
signing and the other release gates remain separate.

To repeat the generated-data checks, set `KESTREL_NATIVE_TEST_APP` to the exact
disposable candidate and run `pnpm test:native-local-backup`. The optional
`KESTREL_NATIVE_LOCAL_BACKUP_EVIDENCE` selects a fresh evidence directory.
`pnpm test:native-local-backup-ui` exercises the real Cocoa panels with an
operator; its `live-state.json` describes each observed action and acknowledgement.

## Native Google Workspace and external secret services (2026-11-03)

The existing Connections and protected secret-source Settings screens now route
through native hosts. Google consent leaves Core running; only the validated,
profile-local opaque secret write or removal uses the idle Core restart barrier.
The native host validates callback origin, host, state and duplicate parameters,
uses PKCE, bounds response streams and network time, and cancels provider work
when its requesting renderer closes. A failed write/restart restores the earlier
opaque record. Disconnect first removes the secret from Core, then attempts a
bounded vendor revocation. An unconfirmed revocation is reported separately from
the completed local disconnect. Quit stops the owned Core promptly and aborts
remaining sign-in/revocation work; no replacement Core may start during shutdown.

External secret configuration saves use an idle settings mutation without
executing a helper or restarting Core. Explicit sync resolves supported names
once and carries those values through that operation's private configuration
context into the restarted Core. It never returns provider values or bootstrap
tokens to the renderer. Source removal restores the ordinary protected-field
precedence. Owned helper processes use argv-only execution, bounded output/time
and cancellation; shutdown also kills a helper that ignores normal termination.
Settings transactions restore earlier opaque configuration and bootstrap records
on failure, and clear stale verification after edits. Cancellation after a
completed transaction preserves its successful outcome instead of claiming that
nothing changed.

Verification metadata is private, bounded, shape-checked and reconstructed with
static public messages. Empty or unknown-only helper output cannot be marked
verified. The native host permits Bitwarden download only through the explicit
install action. Managed publication uses exclusive private files, independent
binary hash/size checks and a readiness marker written last. Existing and
incomplete content is retained. Explicit repair can preserve an incomplete owned
private installation in a new private sibling recovery folder before retrying;
ordinary resolution does not perform that repair. The preservation move uses
ordinary filesystem rename with identity rechecks, not an exclusive native
rename guarantee against another process running as the same user.

Independent read-only review identified an unconfirmed-stop admission gap,
interrupted-install retry failure and misleading late-cancellation responses;
all three have regression coverage. A further close-at-revocation-boundary test
prevents fresh network work after shutdown. An initial aggregate run failed the
native Chrome tab ownership observation. The probe now waits for both real
unfiltered and URL-filtered Chrome queries to agree on the exact tab identity;
strict ownership checks remain in force, with deterministic delayed-registration
and disagreement tests. The failed aggregate log remains preserved at
`.tmp/native-connections-aggregate-verify.log`.

The initial package passed nine actual bundled provider/Core phases and four
native UI phases on bundle
`76bbf5cbb47902480547b663c5ddd8ed766d7bec36361cf15071424fdcab1deb`:
`.tmp/native-connections-bundled-evidence/receipt.json` and
`.tmp/native-connections-ui-evidence/receipt.json`. The UI test ran a generated
local executable, observed no execution on Save and one on Sync, verified
restart persistence and removal, and validated an invalid Google client ID.
Both Settings captures were visually inspected. The bundled test uses the real
standalone Core and profile encryption with simulated Google endpoints and a
loopback callback. No real Google account, external vault, microphone, desktop
permission, Keychain item or existing profile was used. Those receipts precede
the final review fixes; current-artifact verification is recorded separately.
Apple Messages and native login-code insertion remain unavailable; Google tool
support and simulated OAuth do not establish real-account acceptance.


The frozen reviewed source passed 2,491 tests in 298 files, workspace types,
audits, builds, both Chrome tab ownership queries, the browser benchmark and
50 website E2E cases. The second full `pnpm verify` stopped at
`test:desktop-tab-interactions` because its hover preview did not open while the
Mac was locked. The first remaining command, `test:desktop-browser`, met the
same hover boundary. Both failing logs and receipts are retained; this is not
an aggregate verification pass. Subsequent independent commands are recorded
separately. Generated tracked screenshots are preserved and restored byte for
byte, without resetting unrelated changes.

The current artifact is
`796064594207c622bd3f7d86fc870bfac3bc571723e52435d5c66524c9a4fd73`.
All current native receipts retain that same digest before and after:

- `.tmp/native-connections-current-bundled-evidence/receipt.json`: nine provider
  and real standalone-Core phases, using generated keys, simulated provider
  endpoints and an injected helper executor.
- `.tmp/native-connections-current-ui-evidence/receipt.json`: four actual bundled
  Settings phases, with a real generated local executable; Save executes zero
  times, Sync executes once, restart resolves once and removal prevents replay.
  Both captures were visually inspected. These CDP-driven checks do not prove
  physical interaction with the locked Mac or real-account acceptance.
- `.tmp/native-connections-current-backup-evidence/receipt.json`: sixteen bundled
  app-data backup and generated-profile offline recovery phases.
- `.tmp/native-connections-current-workflow-evidence/receipt.json`: twenty-six
  full native desktop phases, including provider and companion tasks, workspace
  access, attachments, isolated browsing and downloads, approval and restart.
- `.tmp/native-connections-current-store-compatibility-evidence/receipt.json`:
  five retained official Store compatibility phases. Both normal extensions,
  formatting, extension-created same-window tabs, versions and Core sessions
  survived restart. No update query, reinstall or published version upgrade
  occurred; the receipt deliberately remains incomplete for upgrade acceptance.

The full verification log is `.tmp/native-connections-reviewed-aggregate.log`;
the focused final review log is `.tmp/native-connections-reviewed-final.log`.
The preceding published `1ca4c4f0` revision passed its Core and desktop/package
CI jobs. Its separate CodeQL check still reports five fingerprint findings;
none has been dismissed or suppressed. Jules advisory review is unavailable
because its API key is not configured. Canonical installation and the remaining
profile, account, signing, privacy and Store-upgrade gates remain outstanding.


The remaining verification commands ran sequentially in
`.tmp/native-connections-tail2/receipt.json`: 18 of 19 passed initially. The
external-secret desktop smoke alone expected the previous dynamic credential
count in a status message. Its assertion now checks the actual sanitized static
message and independently requires the command source to be verified with
exactly the supported `openai` credential ID. The focused desktop smoke passed
without a rebuild or real Bitwarden installation:
`.tmp/native-external-secrets-focused/receipt.json`. Its generated screenshot
was retained and the tracked baseline restored byte for byte. All 19 remaining
commands thus passed individually; the two locked-desktop hover checks still
prevent an aggregate pass claim.

A separate current-artifact official Store update query succeeded with
`no_update`. All five compatibility/restart phases also passed in that run:
`.tmp/native-connections-current-store-update-evidence/receipt.json`. No newer
published version was observed, so upgrade acceptance remains incomplete/exit 2.
The retained generated profile, original checkpoint and bundle digest are
unchanged. No real profile or credential was used.


## Durable embedding owner generations (2026-11-03)

Embedding jobs now identify a durable, random owner generation rather than a
prefix of the owner's text hash. Encrypted profile-local metadata retains a
random MAC key and per-owner generations; new vector content hashes are keyed.
The seven canonical owner writes and deletion/cascade paths rotate generations
on text or direct authority changes, including same-clock A to B to A and
identical-ID recreation. Access scores, unrelated metadata and fresh encryption
IVs retain the generation. A harmless metadata write during provider execution
therefore no longer exhausts the current job's retries. Job lease, canonical
text, keyed hash and current generation still gate atomic result publication.

Core scheduling and scoring use that same generation. Session assignment,
reactivated activity blocks and surviving aggregates after deletion enqueue the
current generation. Ready vectors from a prior generation or legacy vectors
without a generation are excluded from scoring; current local text remains the
fallback. This slice covers direct owner authority, not transitive source/policy
revocation or the remaining legacy fingerprint migration.

Reserved generation metadata is strictly validated on profile export, snapshot
validation and import, including version/shape and owner-key MAC binding to the
copied secret. It is re-encrypted without changing logical values under an
independent destination database key. Constructors and missing-owner reads do
not create records in an empty staging database. Older unchanged snapshots
without the new metadata remain valid. Source writes after a reviewed plan
still require a fresh review; no checksum checks were weakened or projected away.

The isolated implementation passed 2,519 tests in 299 files and all workspace
typechecks. Independent review identified and reproduced three producer and
in-flight lifecycle gaps; each has a regression test. Two full `pnpm verify`
attempts passed audits, types, units, builds, extension helpers, browser benchmark,
50 website cases and the preceding desktop flows, then failed an Electron
hover-preview assertion. Fresh CUA showed an unlocked Mac for these failures.
The preview depends on actual native focus and macOS pointer position; a
browser-level pointer-setup experiment did not resolve it and was removed.
No aggregate pass is claimed. Logs/receipts are retained in
`.tmp/native-generation-aggregate/` and `.tmp/native-generation-aggregate2/`.
All 19 commands after desktop-browser passed individually: the first setup run
completed its assertions but hit ENOTEMPTY during generated-directory cleanup;
its isolated retry passed. Receipts are `.tmp/native-generation-tail/receipt.json`
and `.tmp/native-generation-setup-retry/receipt.json`. Generated tracked images
were preserved and restored to their exact original hashes after every run.

Final artifact
`fbcdd3387e3d41cd96ab9d3fa99b53d90833a3a4861f185422d6f78a5dffc646`
passed these current receipts, each with matching before/after bundle hashes:

- `.tmp/native-generation-final-bundled-evidence/receipt.json`: four real bundled
  Node/Core phases prove completed A to B to A produces a distinct job and new
  current vector, keyed hashes and coherent encrypted/SQL job state, then retains
  the current completed generation across restart and real memory retrieval.
- `.tmp/native-generation-final-workflow-evidence/receipt.json`: all 26 native
  product phases, including providers, companion task completion, workspace,
  attachments, trusted form/link actions, isolated storage and downloads,
  approval enforcement, crash recovery and full restart.
- `.tmp/native-generation-final-transfer-evidence/receipt.json`: seven independent
  key/transfer phases; `.tmp/native-generation-final-recovery-evidence/receipt.json`:
  five process-death/recovery phases.
- `.tmp/native-generation-final-backup-evidence/receipt.json`: sixteen app-data
  backup and generated same-profile offline recovery phases.
- `.tmp/native-generation-final-providers-evidence/receipt.json`: nine bundled
  provider/Connections process phases.

The preceding `79961d37...` artifact separately passed a real Cocoa folder grant
and 20 native phases. Its operator selected only the generated workspace folder;
fresh AX state and the inspected screenshot showed that project and Settings
access entry. The current 26-phase run uses the pre-granted generated fixture;
it does not reuse the earlier Cocoa interaction as current-hash physical proof.
The repeatable packaged Core command is `pnpm test:native-embedding-generations`
with `KESTREL_NATIVE_TEST_APP` selecting the candidate and optional
`KESTREL_NATIVE_GENERATION_EVIDENCE` selecting a fresh evidence folder.

The previously retained Store fixture is no longer present at its OS temporary
path after the Mac restarted. Its old receipts/checkpoint remain preserved;
a current compatibility resume failed before launch with ENOENT and proves no
current Store behavior. The earlier official update query returned no_update,
but neither a current retained-profile check nor a published upgrade is claimed
on this final artifact. Durable test-profile retention and a fresh official
Store baseline are required next. The canonical app remains the existing
Electron installation (currently PID 1028); no real profile, credential,
Keychain item, microphone or desktop-control permission was changed.


The fresh official Store baseline subsequently passed on the same final
`fbcdd338...` artifact. Both real Chromium permission prompts were operated in
the generated profile, first for JSON Formatter and then uBlock Origin Lite.
The complete Store receipt is
`.tmp/native-generation-store-reseed2-evidence/receipt.json`, with matching
before/after bundle hashes. Normal installation, extension-created tabs,
toolbar popup, live management disable/re-enable, function and restart
persistence pass; only an actual published version upgrade remains incomplete.
The new checkpoint is
`.tmp/native-generation-store-reseed2-evidence/store-update-checkpoint.json`.
The previous failed/timeout run and previous missing-profile checkpoint remain
preserved and are not relabeled as successful. A private archive of this
marked, generated profile is being retained separately from macOS temporary
storage; its manifest records that restoration has not yet been tested. The
temporary-root test-key guards remain unchanged.

Current-head CI `41650437331` passed desktop/package validation but failed the
Core unit job because the legacy-key native fixture's beforeAll hook retained
Vitest's 10-second default while its compiler already permitted 30 seconds.
The fixture now bounds each xcrun discovery to five seconds and gives only
that hook 45 seconds for the bounded discovery/compiler budgets plus setup.
The compiler and per-case subprocess limits and all 23 assertions are unchanged.
The exact fixture suite passed locally after the correction; this does not
retroactively make the failed CI run green. A new CI run is required.


### Transitive memory authority and native refresh recovery (2026-11-03)

Embedding jobs, commits, cached vectors, timeline/context retrieval, scoped
memory tools and the legacy workspace projection now resolve the same source
authority graph. Runtime session/message ownership, agent ownership, provenance
membership, source aliases, capture policy and source tombstones contribute
versioned encrypted authority epochs. A same-clock revoke/regrant, removed and
restored provenance edge, or deleted and recreated source cannot revive an old
cached vector. Unknown opaque source labels do not become origin grants.
The resolver fails closed on missing or forbidden edges, cycles, malformed
reserved state, depth, node and byte budgets. Capture pause preserves permitted
local history while denying new embedding work.

Reserved generation and authority records retain strict version/shape/key-MAC
validation during profile transfer. Constructors remain lazy; a source that
changes after a reviewed plan requires a fresh plan. Snapshot checksums and
source revalidation are unchanged. These checks cover represented source
relationships; arbitrary artifact/structured-data strings and provider-specific
network grants are not inferred into graph edges. Persisted legacy fingerprint
migration remains separate work.

Native packaged testing exposed a refresh scheduling gap after transitive
invalidation. Maintenance now alternates bounded primary-key pages of cached
vectors and retained jobs. Each slice considers at most eight records, resolves
one authority graph per record, and yields cooperatively after 25 ms; one
bounded graph may exceed that time slice. Retained jobs let a source restored
before its first vector be rediscovered. Stale dispatch and rejected in-flight
completion also queue the currently permitted generation. Existing dedupe,
lease checks and exhausted-generation retry limits remain authoritative. No
unretained owner is discovered through this scan, and denied/deleted owners
remain ineligible. The database's direct refresh producer now honors the same
exhausted-attempt guard.

The capture-policy glob matcher treats only `*` as a wildcard and rejects an
operation-budget overrun. Both capture ingress and embedding policy use that
bounded matcher. The forget-command punctuation classifier is now a linear
scan, including adversarial matching/nonmatching punctuation tests. Fresh
CodeQL analysis is still required; no findings were suppressed or dismissed.

Final source validation passed **2,573 tests in 302 files** and workspace
typechecks. The preceding `c1787f00` source passed the complete `pnpm verify`
command, including native helpers, browser/desktop workflows, audits, package
CLI and security checks; this is a separate source boundary. A later simultaneous
build/unit run exceeded the depth-fixture timeout and a regression's four-slice
assumption. The regression now allows bounded maintenance progress independent
of machine load; the final complete unit run passed without a native build
competing for CPU. All privacy/budget assertions remain in place.

The ad-hoc native candidate is
`80fe38b16c7d0b7490e2adb86cb3337c8efffe7225b3f6207a3abe45d2c5a8b6`.
Every following receipt has matching before/after candidate digests:

- `native-authority-repaired-workflow-evidence/receipt.json`: **26** native
  product phases, including real Core tasks, companion, workspace fixture,
  attachments, trusted browser/form actions, isolated downloads, recovery and
  full restart. The running Chromium window and existing Kestrel UI were
  inspected through CUA; the completed companion conversation PNG was inspected.
- `native-authority-repaired-bundled-evidence/receipt.json`: **4** real bundled
  Node/Core source-authority phases. Generated records and one valid pending job
  are seeded through source database APIs only while Core is stopped. The real
  Core proves permitted retrieval/embedding, same-clock revoke/regrant replacing
  completed work, private-source exclusion from timeline/tool/workspace, retained
  encrypted user records, and capture-pause history. The sensitive memory tool
  first proves its unapproved call blocked; protected-host approval is then
  explicitly simulated for this generated fixture. This is not proof of a real
  user approval interaction.
- `native-authority-repaired-generations-evidence/receipt.json`: **4** completed
  A/B/A generation, keyed-hash, restart and retrieval phases.
- `native-authority-repaired-transfer-evidence/receipt.json`: **7** independent
  key file-transfer phases; `native-authority-repaired-recovery-evidence/receipt.json`:
  **5** actual process-death/reviewed-recovery phases.
- `native-authority-repaired-backup-evidence/receipt.json`: **16** bundled Core
  app-data backup and generated offline recovery phases.
- `native-authority-repaired-connections-evidence/receipt.json`: **9** bundled
  provider/Connections phases with generated helper/loopback fixtures.
- `native-authority-repaired-store-compatibility-evidence/receipt.json`: **5**
  retained normal official Store extension/function/tab-isolation/restart phases.
  No update query, reinstall, forced version or version-upgrade claim is involved.
  The fresh official Store baseline and native permission prompts were separately
  proven on `fbcdd3387e3d41cd96ab9d3fa99b53d90833a3a4861f185422d6f78a5dffc646`
  by `native-generation-store-reseed2-evidence/receipt.json`. Its private generated
  profile archive was extracted and compared file-for-file, mode-for-mode;
  application restoration from that archive remains untested.

Receipt paths above are under `.tmp/`; commands are
`test:native-memory-authority`, `test:native-embedding-generations`,
`smoke-chromium-desktop.mjs`, `smoke-native-core-file-transfer.mjs`,
`smoke-native-core-transfer-recovery.mjs`, `smoke-native-local-backup.mjs`,
`smoke-native-provider-connections.mjs` and compatibility-only
`resume-native-store-update.mjs`, each with an exact candidate and fresh evidence
directory. Earlier failed fixture attempts are preserved separately.

The canonical `/Applications/Kestrel.app` remains the existing Electron app.
No real profile, credentials, vendor login, Keychain item, microphone or desktop
control permission changed in this verification. Whole Chromium-profile backup,
legacy identifier migration, older/large/interrupted-profile acceptance,
real-profile/browser/credential acceptance, native Messages/login-code insertion,
a published Store version upgrade, production identity/signing/notarization and
canonical cutover remain release work. The absence of an Apple Developer account
is unchanged. This candidate is not a signed/notarized release.


### Legacy identifier preparation and companion test readiness (2026-11-03)

Active Core startup now prepares legacy generation-less embedding rows before
background claims run. This is an explicit activation operation, not a database
constructor, source reader, transfer-plan, import or staging side effect. Each
transaction walks at most eight primary-key records and atomically commits its
strictly versioned encrypted cursor with the converted records. Metadata size
checks run before payload loading: at most 4,000,000 encoded bytes per row and
an 8,000,000-byte selected page. Valid larger aggregate pages advance through a
fitting prefix. The scheduler yields between pages; errors and live leases use
the normal retry interval, avoiding both a busy failure loop and a 15-second
pause for every small page. An unexpired running lease is preserved; a running
legacy job without an expiry remains blocked for explicit recovery.

Legacy job IDs and dedupe values become independent opaque UUID identities;
SQL and authenticated payload bindings are validated before rewriting. Legacy
vector hashes become domain-separated keyed values, while the absent generation
remains absent: no old vector is declared current. Current-generation rows stay
unchanged. Strict retirement markers validate version, opaque identity and owner
binding in database readers and profile transfer.

Cancelled and exhausted legacy work receives a same-status, same-budget guard
for its first eligible current generation, without replacing an existing current
job. Denied owners remain retained and cannot dispatch. If permission returns,
repair binds the terminal guard without reviving work. A subsequent real
correction may create new work for a distinct generation; the previous terminal
guard stays intact. Current cancelled generations also remain terminal in both
refresh producers. No provider runs as part of the conversion itself.

Reader/export snapshots remain unchanged before explicit activation. The exact
transfer checksum and source-revalidation rules are unchanged, and a source
activated after a reviewed plan requires review again. Tests cover interrupted
pages/reopen, indexed/encrypted mismatch rollback, strict forged metadata,
preload byte limits, cumulative page progress, lease preservation, terminal
regrant and later correction. Historical SQLite pages, WAL files and backups
can still retain old hashes; this operation does not claim retroactive erasure.

Final source tests passed **2,595 tests in 303 files**, plus all workspace
typechecks. Full `pnpm verify` for source `5fd495e2` **passed**, exit 0, at
2026-11-03T22:30:47.747Z. The receipt is
`.tmp/native-legacy-aggregate/receipt.json`; the exact native candidate was pinned
throughout and its before/after digest matched. All eight tracked screenshots
were preserved and restored byte for byte. The run includes audits, builds,
native helpers, website checks, all desktop workflows, packaged CLI, editor
integrations and the production secret scan.

Native candidate
`d2b9a39afb02963bff89d15167258f2f48c42487201e51809f6290b4f537efd6`
has matching before/after hashes for:

- **26** full product phases in `native-legacy-final-workflow2-evidence`;
- **4** source-authority and **4** generation phases in
  `native-legacy-final-authority-evidence` and
  `native-legacy-final-generation-evidence`;
- **7** transfer, **5** process-death recovery, **16** Core app-data backup and
  **9** provider phases in the corresponding `native-legacy-final-*-evidence`;
- **5** retained official Store compatibility phases in
  `native-legacy-final-store-compatibility-evidence`, with no update query or
  version-upgrade claim;
- **4** real bundled Node/Core migration phases in
  `native-legacy-formal-bundled-evidence`: stable pre-activation reader/export,
  public legacy identifier neutralization, permission regrant preserving terminal
  budgets, and a genuine later correction followed by restart. Generated source
  fixtures are seeded/edited only while Core is confirmed stopped. The reviewed
  file-transfer plan rejection is covered by database unit tests, not this probe.

All paths above are under `.tmp/` and contain `receipt.json`. The new command is
`test:native-embedding-legacy-migration`. The actual running native window was
observed through CUA with Home, native tabs, Store tab and completed companion;
this remains a generated profile, not the canonical installed app.

Published predecessor `246ef377` passed desktop/package CI, but its Core job
failed when the fixture launched a second companion task after streamed answer
text and before the panel finished returning to idle. The fixture now requires
a persisted completed run and consecutive idle-composer observations before the
next task; the original busy rejection/draft-preservation checks are unchanged.
The first local retry used an unnormalized title with punctuation and failed;
that fixture match was corrected, and all 26 phases then passed. Fresh remote
CI remains required. That predecessor's CodeQL slow-punctuation finding cleared;
one transient HMAC redaction-fingerprint finding remains unresolved and
unsuppressed.

Large/older-profile acceptance beyond these fixtures, missing-expiry recovery,
whole Chromium-profile backup, real profiles/credentials/accounts, an observed
published Store upgrade, native Messages/login-code insertion, production
identity/signing/notarization and canonical cutover remain release work. The
existing `/Applications/Kestrel.app`, user profiles, Keychain and credentials
remain untouched. No new microphone or desktop-control access was used.


### Profile reservation outside the Chromium tree (2026-11-03)

Native desktop startup now acquires an external profile-path reservation before
Core, Keychain bootstrap or Chromium starts. It also retains the existing
in-profile lock for compatibility with earlier native builds. The external
lock lives beside the private canonical profile, so renaming or replacing the
profile directory does not silently admit a second cooperating owner. The held
parent/lock descriptors, named identities, ownership, modes and link counts are
checked. Existing lock files are never truncated or removed. The reservation
is held through broker and Chromium teardown.

This is the first lifecycle requirement for whole-profile backup and recovery;
it does not prove offline quiescence or provide a backup/restore interface.
Future offline operations must revalidate the held reservation immediately
before consequential steps, verify reviewed data and prove clean shutdown of
all owners. Replacing a lock pathname by another process with the same user
identity can invalidate a historic reservation. The operation must refuse that
state rather than treating an earlier successful lock as permanent proof.

Focused native tests passed **11** cases, including separate-process exclusion,
release, an independent profile, profile replacement under the held external
lock, changed parent/lock identities, and unsafe links/modes/content. **Two**
ownership-mismatch cases are skipped without root privileges; the implementation
checks ownership, and no privilege escalation was attempted. The complete source
suite passed **2,606 tests in 304 files**, with those two skipped cases. The
preceding `5fd495e2` full `pnpm verify` pass remains a separate source boundary.

Exact ad-hoc native candidate
`84ae9c2fdc6b2dae180b84a3d7d66b2b710e4a3e795d730753aa48c1c510b8da`
passed these matching-before/after-hash receipts:

- `.tmp/native-profile-fence-bundled-evidence/receipt.json`: **4** actual native
  launch checks. A separately executed native fixture observes the held fence;
  a second real candidate is refused while the first runs; clean process exit
  releases the fence; the same generated profile restarts and releases it again.
  No forced cleanup was used. This does not substitute for the future backup
  controller's stronger Core/Chromium clean-quiescence witness.
- `.tmp/native-profile-fence-workflow-evidence/receipt.json`: **26** full native
  product phases with the existing UI, agents, workspace, browser actions,
  isolated downloads, Core recovery and restart. The completed companion PNG
  was inspected.
- `.tmp/native-profile-fence-store-evidence/receipt.json`: **5** retained normal
  official Store extension/function/tab-isolation/restart phases, compatibility
  only, with no update query or observed version upgrade.

Run `test:native-profile-reservation` with an exact disposable candidate and a
fresh `KESTREL_NATIVE_PROFILE_RESERVATION_EVIDENCE` directory. The fixture uses
only a generated test profile and test key. No real profile, credentials,
microphone or desktop-input access was used; the probe performs no explicit OS
Keychain operation. The canonical installed Electron app remains unchanged.
Whole Chromium-profile backup/restore, same-Mac identity verification, reviewed
replacement, no-replay recovery policy and durable recovery journaling are still
required before claiming that backup feature. The formal profile-transfer and
rollback retirement gate and the other outstanding release gates remain open.

### Native verification-code handoff (2026-11-03)

The existing companion now offers an explicit **Find verification code** control
for a loaded HTTP(S) user tab. Find performs a private field inspection before
searching recent Messages text or the connected read-only Gmail source. The
shared Messages query now correctly subtracts the Apple 2001 epoch, bounds both
ends of the last 30 minutes, excludes future/malformed dates, and limits rows,
output bytes, query time and returned codes. Its sqlite3 child is cancellable.
Attributed-body-only Messages rows are still unsupported.

The selected code travels through a distinct authenticated native host/worker
channel. Generic renderer/browser-tool requests cannot supply an arbitrary code
for this channel. Generic page contexts and browser automation continue to redact
and refuse code fields. The host binds a scan to the active window, native tab,
top-level document, canonical origin and opaque field identity. The isolated
field registry additionally binds the full URL, observable navigation entry,
invalidation generation and field/form semantics. Ambiguous, hidden, disabled,
password and payment fields are rejected. An unrelated tab's navigation does
not revoke this tab's scan.

Use consumes the scan before asynchronous work, rechecks source/account status
and the captured field, and focuses only that field in the already selected
visible document. It checks focus and authority again after synchronous focus
handlers, then emits input/change without a submit click or Enter. A site can
continue from its own event handlers. Blur, observable navigation, cancellation,
known provider mutations, worker loss and restart invalidate retained authority.
Candidates are valid for at most two minutes and are not written to history or
agent messages. Unknown insertion outcomes are not retried automatically.

The manual UI clears codes and rejects late results on close, tab/navigation
change or unmount. Messages settings opens only the fixed native Full Disk
Access pane after an explicit request. No permission is granted automatically.
The protected disposable-key lane alone selects a generated Messages fixture;
the renderer cannot choose a database path or enable that lane.

Current source passed **2,648 tests in 307 files**, with two ownership-mutation
tests skipped without root, and workspace typechecks. The successful full unit
run used `--maxWorkers=4`. Earlier unrestricted runs hit different five-second
database-test timeouts under concurrent build/app load; both affected suites
passed independently, and the complete bounded-concurrency run passed. The new
field test was also converted from node:test to the repository's Vitest runner.
No assertion or timeout threshold was relaxed.

Exact ad-hoc native candidate
`b606fd359ee558240a0c479b0f602262863f231605c280c431125095d377336f`
has matching before/after bundle hashes for:

- `.tmp/native-login-code-final2-evidence/receipt.json`: **6** actual packaged
  phases: public-page bridge/raw-search refusal; generic automation refusal;
  the real companion finding only the recent generated SQLite message; actual
  field fill with input/change and zero submit events; stale navigation refusal;
  restart refusal of an unconsumed candidate. The generated profile was removed
  after clean shutdown. The current native window and visibly filled field were
  also inspected through computer use during the preceding inspection probe.
- `.tmp/native-login-code-workflow2-evidence/receipt.json`: **26** full product
  phases, including existing Home/companion/provider tasks, attachments,
  workspace, trusted browser actions, isolated Enter navigation/downloads,
  recovery and restart. The preceding 25-phase run omitted the opt-in Enter
  navigation flag; this run explicitly includes it.
- `.tmp/native-login-code-store-evidence/receipt.json`: **5** retained official
  Store extension/function/tab-isolation/restart phases, compatibility only.
  The expected result is incomplete/exit 2 because no published-version upgrade
  was queried or observed. This is not fresh-install or update-acceptance proof.

Run `test:native-login-code` with an exact disposable candidate and an empty
`KESTREL_NATIVE_LOGIN_CODE_EVIDENCE` directory. Failed receipts are retained:
the first probe needed to wait for the tab model; private scripting needed JSON
nulls rather than undefined arguments; a refreshed CDP connection needed fresh
page handles; and navigation authority initially used a global revision. A
45-second inspection probe subsequently lost foreground authority before its
next scan. The final probe explicitly focuses its owned page before testing
stale-document rejection; foreground checks remain enforced. At first publication,
the full `pnpm verify` pass was the separate `5fd495e2` source boundary. The
subsequent aggregate results below supersede that checkpoint.

These generated-data checks do not prove real Messages/Full Disk Access or
authenticated Gmail acceptance. Gmail uses the existing Core lookup's 30-second
network bound; host cancellation discards late content but does not abort that
individual child request. Known account changes are rechecked; sources without
an authorization epoch cannot prove an unobserved revoke/regrant race. Navigation
changes with neither a browser event nor a Navigation API entry change are not
claimed detectable. Earlier authority/transfer/backup receipts belong to their
documented older artifacts.

The canonical `/Applications/Kestrel.app` is still the existing Electron app.
Broader existing-profile asset migration/rollback, interrupted preparation and
missing-expiry lease recovery, real account/profile acceptance, a published
Store upgrade, production signing/notarization and canonical cutover remain
release work. Whole Chromium-profile backup is a separate unfinished feature;
it is not an additional named retirement gate. No real Messages database,
credentials, microphone or desktop-input permission was accessed for this batch.

The first current-source aggregate run on `c3910ac7` subsequently failed at
`test-desktop-browser.mjs`'s inactive-tab hover preview assertion. Its receipt is
`.tmp/native-login-code-aggregate/receipt.json`; the candidate hash stayed
unchanged and all eight tracked PNGs were restored byte for byte. A focused
retry reproduced the local failure, while the corresponding CI step passed.
The fixture now explicitly focuses its owned application/window and waits for
the foreground condition that native previews require. The immediate focus
check was itself too early for macOS; the bounded focus wait passed the entire
browser suite, including the unchanged preview, tear-off and restart checks.
The production preview's background-owner refusal and timeout assertions are
unchanged. This diagnoses a test precondition; it does not establish the exact
cause of every earlier hover failure. A fresh aggregate run is required for the
revised fixture.

The revised full aggregate **passed** on source
`42e974a91adf14ea1ea5efbc19eb48cae7e8d541`:
`.tmp/native-login-code-aggregate2/receipt.json` records exit 0, the same
`b606fd35...` candidate before/after, and byte-exact restoration of all eight
tracked PNGs. It includes audits, workspace types/units, builds, native helpers,
50 website checks, all desktop workflows, packaged CLI, editor integration and
production-secret scanning. The legacy Alloy helper's expected extension-parity
block remains separate from the actual ChromiumDesktop receipts above.

Both CI jobs also passed on published `c3910ac7`, run `41744176945`. Its CodeQL
check retained the HMAC-equality finding and additionally warned about label
interpolation in the new test's CDP expression. The helper now uses a static
`Runtime.callFunctionOn` declaration with a structured argument, replacing
dynamic code construction. The actual six-phase packaged code flow passed
again in `.tmp/native-login-code-structured-cdp-evidence/receipt.json`, with the
same native bundle hash. Fresh remote scanning must verify that warning is
cleared; no finding was suppressed or dismissed. This last change affects only
the canary, and is covered by syntax checking and its complete native flow.

### Reviewed native repair for stranded embedding leases (2026-11-03)

Native Memory now has an explicit **Repair memory processing** review and
confirmation flow. It addresses a specific upgrade blocker: the current legacy
identifier-migration cursor points at a generation-less, running embedding job
with no lease expiry. The existing migration correctly refuses to assume that
such a job is abandoned; maintenance cannot proceed past it automatically.

The trusted host reserves maintenance admission before stopping Core. Existing
agent work, provider/plugin mutations, pending requests and concurrent repairs
prevent entry; while reserved, new Core and host work is refused. The existing
`withStoppedCore` gate requires the supervised child to exit cleanly before
inspection or mutation, and restores Core afterward. A forced or unconfirmed
stop cannot authorize the repair. This proves quiescence of that supervised Core,
not arbitrary noncooperating processes running as the same macOS user.

Review opens only the host-selected existing profile with its protected key and
current schema. It does not create a database, apply schema migrations or perform
normal startup rewrites. Since SQLite's read-only WAL opening can create sidecar
files, inspection uses an owned private temporary copy of the existing database
and WAL. Apply opens the existing database after another clean Core stop. Files
and containing directories are checked for type, links, ownership, modes and
identities. The preview/apply path caps each DB/WAL/SHM file at 256 MB. It does not
claim resistance to arbitrary hostile same-user pathname replacement.

A host-held random, two-minute, single-use review binds the profile/directory/DB
identities, exact encrypted job and authenticated metadata, logical migration
cursor, and source authority. Neither row IDs, paths, source content nor lease
metadata crosses into the renderer. Apply consumes the review before its
consequential work, rechecks all bindings in an immediate transaction, changes
only that legacy job to cancelled, clears its lease/token/lock and preserves its
attempts and maximum attempts. It does not grant source access, retry the job,
reset a terminal budget or replay approvals. The ordinary migration then retires
its identifiers and, only when authority permits, preserves a cancelled guard for
the eligible generation without overwriting an existing current-generation job.
Old completions and failures are fenced. A later explicit correction can create
new work.

Denied or deleted sources remain repairable without becoming authorized. The
bounded conservative denial fingerprint includes authority-bearing tables and
validated semantic private authority state: secret/owner/authority epochs,
source aliases, receipt/derived tombstones and capture configuration. It excludes
unrelated startup presence state. Agent identities are authenticated against SQL
identity columns and bound semantically, excluding only their refreshed
bookkeeping timestamp. Permission, source and epoch changes still stale the
review. The conservative table snapshot is limited to 100,000 rows/64 MB and can
stale after an unrelated change in those tables; over-budget or malformed direct
state fails closed. This is not unrestricted large-profile recovery.

The native-only control remains mounted when the Memory workspace cannot load
while Core pauses. Close, navigation and expiry discard unused plans; late
reviews are ignored. Applying retains a nonsecret outcome across navigation and
renderer reload, and a read-only host status can recover the committed result.
No plan or source data is persisted in the UI. A committed cancellation followed
by restart failure is reported as saved/restart-required. Unconfirmed outcomes
are never retried automatically. Successful repair refreshes Memory rather than
leaving a transient busy error on screen. Review, cancellation and known outcome
messages were inspected in generated screenshots.

Current source passed **2,696 tests in 310 files**, with the two existing
ownership-mutation cases skipped without root, and workspace typechecks. Focused
coverage includes wrong keys/schema, preview without startup writes, file/WAL
limits and links, stale row/cursor/source/epoch, changed profile identities,
missing expiry eligibility, one-use/expiry/close, clean-stop refusal, committed
restart failure, retained UI outcomes, old completion fencing, terminal budgets,
and denied-source regrant. No assertion or timeout was relaxed.

Exact ad-hoc native candidate
`de30b081769e5f597147fd9f6fef90da5fee54092c48d97815d6cb1d41287902`
has matching before/after hashes for:

- `.tmp/native-lease-recovery-denied2-evidence/receipt.json`: **11** actual
  packaged phases. Generated source/job fixtures are seeded only while the
  entire owned app is stopped. The real Memory UI reviews and cancels the job;
  the probe observes supervised Core PID turnover, stale-source and restart
  refusal, outcome after renderer reload, preserved cancelled generation/attempts
  with no vector, and new corrected work completing afterward. A separate private
  source is cancelled while denied, stays inert, and retains its cancelled guard
  after an explicitly simulated offline regrant of only the generated session.
- `.tmp/native-lease-recovery-current-workflow-evidence/receipt.json`: **26**
  existing native product phases, including Home/companion/provider work,
  attachments, workspace, trusted browser actions, isolated form navigation and
  downloads, recovery and restart.
- `.tmp/native-lease-recovery-current-code-evidence/receipt.json`: **6** actual
  generated Messages/companion code lookup/fill/refusal/restart phases.
- `.tmp/native-lease-recovery-current-store-evidence/receipt.json`: **5** retained
  official Store extension/function/tab-isolation/restart phases, compatibility
  only. Expected incomplete/exit 2: no update query or published-version upgrade.

`test:native-embedding-lease-recovery` requires an exact disposable candidate and
an empty `KESTREL_NATIVE_LEASE_EVIDENCE` directory. No real profile, Keychain,
Messages, microphone, external provider or desktop-input permission was used.

Failed receipts are preserved. The first generated probe hit startup busy
admission; the next fixture lacked the represented source required by correction.
The probe now waits only on known no-effect busy rejection and includes a real
generated source event. A permitted-source flow passed, but the added private
source revealed two normal-restart fingerprint changes: unrelated encrypted
presence and agent-identity timestamp/encryption refresh. Diagnostic receipts
record only generated changed-table/row/column metadata. The fingerprint fixes
retain authority checks; the final private-source test passes without bypasses.

The earlier `e43ba01f` full `pnpm verify` pass is recorded separately in
`.tmp/native-lease-recovery-aggregate/receipt.json`, with the `aafd6951...` bundle
unchanged and all eight tracked PNGs restored byte for byte. The subsequent
private-state/identity binding fixes have their current tests and actual native
receipts above; the corrected source `20f1fb8bdc630cf2b3d4d5a841a572c29442c75e` also passed full
`pnpm verify` in `.tmp/native-lease-recovery-final-aggregate/receipt.json`. That
run includes audits, types/units, builds, native helpers, 50 website checks, all
desktop workflows, packaged CLI, editor integration and secret scanning. The
`de30b081...` candidate stayed unchanged and all eight tracked PNGs were restored
byte for byte. The expected legacy Alloy-helper parity block remains separate
from actual ChromiumDesktop acceptance.

This implements the narrow missing-expiry legacy-job repair. Interrupted prepared
profile discovery/recovery, broader browser/credential/provider/workspace asset
migration and rollback, unrestricted older/large-profile acceptance, real account
and existing-profile acceptance, a published Store upgrade, production signing
and canonical cutover remain release work. The installed `/Applications/Kestrel.app`
is still the existing Electron app. Earlier receipts belong to their exact
recorded artifacts and are not relabeled as this bundle's proof.

## Reviewed interrupted Core profile recovery (2026-11-03)

The native **Review Interrupted Transfers…** action now discovers prepared Core
profiles after restart. Inspection is metadata-only, bounded to 128 directory
entries, and excludes the active and previous selections. It checks private
ownership, canonical paths, links and root/parent/child directory identities.
Unknown folders and unsafe or incomplete preparations remain preserved; a UUID
and a database filename never authorize adoption.

An intact staged or published transfer requires a fresh native review, an
explicit source-closed confirmation, both existing keys, authenticated source
and destination data, and a confirmed stopped private worker. Development
plaintext source keys are disclosed before consent. Destination lookup cannot
create, rotate or replace a key. Source inputs are bound before review and
unlocking, and source/destination/journal/key/sidecar metadata is checked again
through verification and the separate activation choice. Selection compares
both the expected active and previous values. **Keep Current Profile** does not
activate the recovered data. Closing a review never retries it automatically.

The protected worker retains the immutable completed transfer journal. A crash
after verification, or keeping the current profile and restarting, therefore
leaves review metadata available. This metadata contains no keys and is neither
consent nor authentication: another review must authenticate both databases
again. Once selected, the destination is excluded from recovery discovery.
Dead recovery-worker reservations remain blocked for separate review; missing
stages, unknown orphans and changed original sources are not silently repaired.

Transfer reads now open SQLite only on a private encrypted DB/WAL copy, with a
256 MB limit on each source DB/WAL/SHM file. Original descriptors and named
files are checked before and after copying and reading, including size,
identity, modification/change timestamps and missing sidecars. Unsettled
rollback journals are refused. This fixes an actual packaged probe where a
read-only SQLite open created source WAL/SHM files before an injected worker
crash. Source preservation is now verified without relaxing the tree digest.
The filesystem boundary remains cooperating owners, not arbitrary hostile
same-user writers. Key-envelope reads reject FIFOs without blocking and clear
host-owned temporary key buffers.

Runtime source `d622c63a` passed full `pnpm verify` in
`.tmp/native-interrupted-transfer-aggregate/receipt.json`: **2,729 tests in
312 files**, two existing ownership-mutation skips without root, workspace
types, audits, builds, native helpers, 50 website checks, all desktop workflows,
packaged CLI, editors and production-secret scanning. All eight tracked PNGs
were restored byte for byte. The keychain fixture is now included in Vitest and
uses only its in-memory backend; no real Keychain was accessed by these tests.

Exact ad-hoc native candidate
`c8a670d893f7b695be1f79e828f95278c7e70e52c76a8e905d09ca25c869934e`
has matching before/after hashes for:

- `.tmp/native-interrupted-transfer-ui2-evidence/receipt.json`: **11** actual
  packaged recovery phases. The bundled worker crashes before publication;
  actual native menu/dialog actions review and recover it without selection.
  Keep Current survives full app restart, the published journal is rediscovered
  and reauthenticated, and a separate native acceptance selects the destination.
  The recovered conversation/message is visible after restart; native rollback
  and another restart restore the original conversation. Source tree bytes and
  modes, destination key and unknown orphan are unchanged; no orphan key is
  created. Generated data is removed only after confirmed owned app exit.
- `.tmp/native-interrupted-transfer-final-workflow-evidence/receipt.json`:
  **26** native product phases, including project search and grant refusal,
  large-paste attachments, provider work, isolated trusted form navigation,
  downloads, recovery and restart.
- `.tmp/native-interrupted-transfer-code-evidence/receipt.json`: **6** generated
  companion/Messages code lookup, fill, refusal and restart phases.
- `.tmp/native-interrupted-transfer-store-evidence/receipt.json`: **5** retained
  normal Store installation/function/tab-isolation/restart checks. This is
  compatibility-only, with expected incomplete/exit 2: no update query or
  observed published-version upgrade.

The failed source-preservation receipt is retained in
`.tmp/native-interrupted-transfer-ui-evidence/receipt.json`. The actual native
dialogs and recovered conversation were inspected through CUA accessibility;
the saved recovered-conversation screenshot was also inspected. The native
modal screenshot API returned a blank image, so modal screenshot appearance is
not claimed. These runs use generated profiles and keys only, with no real
Messages, microphone, user-profile, provider-account or privacy-setting access.

Both CI jobs passed on published predecessor `07cadc8c`. Its completed CodeQL
check retained only the existing per-operation HMAC equality-fingerprint
finding at `tool-result-guardrails.ts:45`; no warning was suppressed or dismissed.
New-head CI and scanning are separate from local evidence. Jules remains
unconfigured.

This closes discovery/recovery for intact prepared transfers, including the
verification-to-selection restart gap. Broader browser/settings/workspace asset
migration, unsupported interrupted states, real existing-profile and account
acceptance, a published Store upgrade, Developer ID signing/notarization and
canonical cutover remain release work. `/Applications/Kestrel.app` is still the
existing Electron app; no canonical installation or public release is claimed.

## Native Saved pages and deferred Store updates (2026-11-04)

The active ChromiumDesktop MV3 adapter now implements saved-page creation,
editing, removal, folder creation/rename, and folder removal that preserves its
children. Permanent and managed roots are protected. Folder removal rechecks
the actual folder and each child's parent before moving it; it never uses
recursive deletion. Capacity is checked before creation. Bookmark snapshot
reads are serialized through identity-map updates so an older overlapping read
cannot prune identities assigned by a newer read.

Full-link, title, and icon choices now affect the actual Chromium bookmark bar.
Chrome exposes its bookmark title as the native label, so full-link uses the
URL and icon uses an empty label. The friendly title is retained separately in
Kestrel's bounded local presentation record, bound to the native creation time
and expected label. External native title edits invalidate that override.
This record is required to restore the friendly title after choosing an empty
or URL label; another Chrome client without it sees the native label. These
are native label changes, not an independent synced bookmark-title field.

Source `7f0dd67a` passed full `pnpm verify`: **2,742 tests in 312 files**, two
existing ownership-mutation skips, types, audits, builds, native helpers,
website checks, desktop workflows, packaged CLI, editors and secret scanning.
All eight tracked PNGs were restored byte for byte. Exact bundle
`bf72e2521502c67b320fd489151d2051ed6f0ce95c526b5b4268dea94e82f66e`
passed ten actual Saved pages phases, 26 product phases and six generated
companion/Messages code phases. CUA inspected the actual native window and
Saved pages controls; the saved edited-bookmark screenshot was also inspected.

After the snapshot race fix, runtime source `9ebf78b2` rebuilt as exact bundle
`c2f08960f5b2aefe11c0199bd782057db6142801abf5a19e6c06f2cd7f6311cf`.
It passed ten actual bookmark UI phases in
`.tmp/native-bookmarks-current-evidence/receipt.json`, 23 product phases in
`.tmp/native-bookmarks-current-workflow2-evidence/receipt.json` (providers,
workspace and isolated navigation/downloads enabled), and six generated code
phases in `.tmp/native-bookmarks-current-code-evidence/receipt.json`. All have
matching before/after candidate hashes. The focused bookmark, retained-profile
and continuation tests passed **95/95**. Full aggregate verification above is
for `7f0dd67a`, not a claim about later uncommitted transfer work.

The retained official uBlock Origin Lite installation at `2026.1026.1812`
received an actual successful `update_available` response for
`2026.1103.1743`. The failed receipt remains
`.tmp/native-bookmarks-store-update-evidence/receipt.json`: the probe kept its
own extension options view open while waiting for hot activation. Chrome can
defer updates while an extension context is active. The probe now closes that
view and uses an ordinary clean browser restart; it never edits a manifest,
reloads/reinstalls the extension, or forces a version. A narrow continuation
validator binds a prior failed query to the exact candidate/checkpoint and
private immutable receipt while keeping current disk versions separate from
the original upgrade baseline. It cannot turn a compatibility run into an
upgrade claim or query again implicitly.

On resuming, the generated macOS temporary profile no longer existed. The
continuation correctly refused before launching an app; its failure log is
`.tmp/native-published-store-upgrade.log`. Consequently an active new version
and its restart persistence are **not verified**, and the published Store
upgrade gate remains open. The 48 continuation tests are synthetic validation
tests, not upgrade evidence. Original receipts/checkpoints were not changed.

## Reviewed native bookmark transfer and independent redactions (2026-11-04)

Native **Settings → Browser → Data & reset → Transfer bookmarks** now exports
portable bookmark JSON and imports either that format or an existing Kestrel
browser-data export. The browser reads only the file selected by the person;
there is no arbitrary native file-path read bridge. A selected source may be
up to 10 MiB, while the normalized bookmark request stays within 512 KiB.
Shared validation rejects unknown fields, unsafe URLs, missing/cyclic folder
references and excessive depth/count/bytes. Transfer-local folder IDs expose
neither Chromium IDs nor local paths. Native exports preserve representable
labels exactly and report omitted managed/unsupported entries before saving;
unrepresentable labels fail explicitly rather than being silently truncated.

Import requires a preview and a separate apply action. The worker holds a
two-minute, one-use plan bound to the native tree, presentation metadata and
chosen destination. It rechecks state before and between writes, skips existing
and incoming duplicate URLs, and creates new nodes without overwriting existing
bookmarks. Folder hierarchy and friendly titles/display modes survive export
and restart. Partial failures retain added data and report actual counts;
there is no automatic retry or cleanup deletion. Chrome APIs are not atomic
against an arbitrary cooperating external writer between check and create.

Legacy file previews explicitly disclose omitted history, permissions,
preferences and original bookmark dates. Those values are neither applied nor
silently claimed as migrated. Chromium creates new bookmark dates. The native
save panel chooses the export path; success appears only after Chrome reports
a completed download, with cancellation and uncertainty handled separately.
The controls use the existing Settings hierarchy and native save panel. Actual
window inspection led to shorter copy and a stacked import row that remains
readable beside the companion panel.

Bulk import coalesces bookmark/presentation notifications and avoids repeated
identity-map persistence while retaining fresh tree/metadata witnesses. Other
browser events remain timely. A dirty flag delivers a follow-up snapshot for
edits arriving after final state acquisition. Unit regressions exercise a
3,600-event burst, late external edits, stale/forged/expired plans, limits,
partial failures and source preservation. In the generated packaged fixture,
the 1,996-bookmark batch improved from **52,718 ms** to **21,647 ms**; the final
privacy build completed it in **20,467 ms**. These are individual local runs.

The redaction review also reproduced a separate privacy issue: equal hidden
values reused a placeholder, allowing known candidates in the same result to
reveal a match. Model-facing output now marks each occurrence independently,
including across key kinds, output/errors and PEM blocks. It keeps no
secret-derived fingerprint or equality map. Synthetic matching/wrong-candidate
variants now produce identical visible receipts; original execution records,
redaction counts and truncation/screenshot handling retain their contracts.
This removes the HMAC operation flagged by CodeQL without suppression or
dismissal. It does not claim all original execution records are encrypted.

Source `69eddc329acb6404f6fd0e2812dc10bd169a2ade` passed full `pnpm verify` in
`.tmp/native-bookmark-transfer-final-aggregate/receipt.json`: **2,854 passed,
two skipped, 314 files**, types, audits, builds, native helpers, 50 website
checks, retained desktop workflows, packaged CLI, editors and secret scanning.
All eight tracked PNGs were restored byte for byte. Focused guardrail,
screenshot and agent-loop checks passed 57/57; agent-core types passed.

Exact final candidate
`42d44c4632eb133aa0111368bef50ac270c678616f5f286a00e2ae1b44f898fe`
has matching before/after hashes for:

- `.tmp/native-redaction-bookmark-ui-evidence/receipt.json`: **nine** packaged
  transfer phases, including a **649,523-byte** legacy file with 80 explicitly
  excluded history entries, actual preview/cancel/stale refusal, explicit
  native and legacy imports, unchanged source bytes/settings/history, real
  save-panel output and restart. The fixture reaches exactly **2,000** native
  bookmarks, refuses an extra entry, permits an edit at capacity, preserves the
  earlier export and confirms another full restart. Generated data is removed
  only after confirmed owned app exit. CUA observed the actual saved-file state.
- `.tmp/native-redaction-final-workflow-evidence/receipt.json`: **26** product
  phases, including provider work, grants/search, attachments, trusted isolated
  link/form navigation, downloads, crash recovery and restart.
- `.tmp/native-redaction-final-code-evidence/receipt.json`: **six** generated
  companion/Messages lookup/fill/refusal/restart phases.
- `.tmp/native-redaction-final-store-evidence/receipt.json`: **five** retained
  normal-install/function/tab-isolation/restart checks. Expected incomplete,
  exit 2: compatibility only, no update query or published-version upgrade.

A fresh official Store run separately passed **19** phases on predecessor
`8346c8de6651a724c59a9a6c50e52ebf3564027aa26246c884249b87e84a25b0`
in `.tmp/native-bookmark-transfer-store-reseed-evidence/receipt.json`: normal
JSON Formatter `0.10.2` and uBlock Origin Lite `2026.1103.1743` installations,
function, extension-created tabs, action popup, native-manager toggle and
restart. The current-candidate compatibility run reuses that generated fixture.
An owned, private, ignored byte-verified copy preserves this generated fixture
against temporary-directory cleanup; it is not a product backup or upgrade
acceptance claim. No real user profile, Messages, microphone or account data was
used by these runs.

Published predecessor `069241f9` passed its desktop/package CI job. The Core,
website and security job ran no steps: GitHub could not acquire a hosted macOS
runner after repeated attempts. Its four CodeQL language scans succeeded, but
the separate required check retained the branch's HMAC fingerprint finding.
New-head CI and CodeQL must verify the occurrence-only fix. Jules has no key;
one implementation worker exhausted credits after returning its changes, and
the primary agent independently reviewed and verified the delivered code.

The official [CEF build index](https://cef-builds.spotifycdn.com/index.json)
lists stable macOS arm64 CEF `156.0.15+gcf671c0+chromium-156.0.8078.80`.
Its archive is cached with matching vendor SHA-1 and locally pinned SHA-256
`938081b5bb552b4990b9667662d9909429d2c113d862c83826322310835666f9`.
This checkpoint still runs CEF 152. Runtime updating and the other open release
boundaries above remain work; no canonical cutover or public release occurred.

## CEF 156 and reviewed Home settings transfer — 2026-11-04

The native runtime pin is `156.0.15+gcf671c0+chromium-156.0.8078.80`, from the
[official CEF build index](https://cef-builds.spotifycdn.com/index.json).
The macOS arm64 archive SHA-256 is
`938081b5bb552b4990b9667662d9909429d2c113d862c83826322310835666f9`;
the vendor SHA-1 was checked before pinning the independently computed SHA-256.
Native smoke receipts now record and assert the running Chromium version.
The official headers compile without a host ABI change; Keychain override
fields remain unset. Generated-profile evidence does not establish continuity
of a person's existing credentials.

Native Settings now imports only Kestrel-owned Home background/image, shortcuts,
greeting activity and widgets. A dedicated `kestrel-home-settings` version 1
file or strict legacy browser export is accepted through the file picker, with
a 10 MiB source bound. Absent keys stay absent; malformed caught/defaulted values,
unknown fields, future versions and incomplete custom backgrounds are rejected.
The source file, Chromium preferences, history, bookmarks, permissions and
credentials are outside this operation. The existing bookmark transfer remains
separate.

The preview contains category names, never image or activity values. It requires
explicit category selection, expires after two minutes and binds the raw current
settings. Apply consumes the one-use token before writing, shares the same worker
queue as ordinary Home edits, preserves unknown destination metadata and verifies
one local-storage write. Chrome storage has no cross-worker compare-and-swap;
this is not an atomic guarantee against independent external writers. Failure or
an unknown result does not trigger an automatic retry.

Undo lasts two minutes in worker memory and requires the complete selected
categories still to match their applied values. It restores only fields the
import actually wrote, including prior absence, while preserving newer changes
to other categories. Changing the saved image blocks background undo even if the
source only changed the preset. Restart discards both tokens; closing Settings
loses the UI's undo choice. This limited undo is not a full profile rollback or
crash-recovery journal.

Validation for exact native bundle `6733e785...`:

| Evidence | Observed result |
| --- | --- |
| `.tmp/native-home-settings-evidence7/receipt.json` | 10 phases: selected-file review/cancel; invalid and stale refusal; 1,639,866-byte image and selected shortcuts in actual Home; undo preserving a later widget edit; stale undo refusal; 200% zoom; restart; token invalidation; unchanged source, real generated bookmark and HTTP history |
| `.tmp/native-home-settings-workflow-evidence/receipt.json` | 27 phases including providers, workspace grants/search/uploads, attachments, trusted isolated navigation/forms/downloads, crash recovery, last-window close/reopen with the same Core processes and durable restart |
| `.tmp/native-home-settings-code-evidence/receipt.json` | Six generated companion/Messages code lookup, fill, refusal and restart phases |
| `.tmp/native-home-settings-core-recovery-evidence/receipt.json` | Eight actual bundled worker death/recovery, fresh authentication, live-owner refusal and source preservation phases |
| `.tmp/native-home-settings-store-restored-evidence/receipt.json` | Five compatibility-only phases; no update query, no published version upgrade; expected incomplete/exit 2 |
| `.tmp/native-home-settings-aggregate/receipt.json` | Full verify failed at retained Electron sidebar resize; types, 2,875 units/316 files, builds, native helpers and 50 website checks passed beforehand; eight tracked PNGs restored |

The UI refinement replaced unstyled controls with existing Kestrel buttons,
removed repeated review copy and shortened expiry text. The actual native window
was inspected at 200% zoom: file selection, undo and status reflowed without
horizontal clipping. CDP's zoomed screenshot had a cropped raster, so that image
alone is not offered as visual proof; native window observation and geometry were
checked separately. Native AX did not expose the HTML subtree on that run;
complete screen-reader acceptance is not claimed. Normal-size screenshots and
all diagnostic files remain local.

Opening Home records a normal local greeting visit. The restart test permits
that intended activity change while checking every other stored key exactly.
Chromium root metadata can change at startup; the test instead preserves an
actual generated web bookmark's identity, URL, title, hierarchy and date, plus
an unchanged generated HTTP history record. Extension-page history is excluded
from the HTTP-history assertion.

The earlier exact CEF 156 bundle `789e8d1d...` separately passed nine native
bookmark transfer/capacity phases, 19 fresh official Store installation/function/
toggle/restart phases, 11 memory recovery phases, eight bundled Core process-death
recovery phases and 11 real native interrupted transfer/activation/rollback
phases. These remain prior-bundle evidence, not relabeled as new-bundle checks.

The generated Store fixture's temporary directory disappeared. Current
compatibility used the byte-exact private checkpoint of the older genuine
normal-Store fixture: 1,836 entries, 200,872,758 bytes, restored only into its
missing original test directory. Source checkpoint, original Store receipt,
copy inventory and unchanged backup were verified, and a separate restoration
receipt was saved. No existing profile was overwritten, extension version edited
or new installation represented as an upgrade. The failed missing-directory
preflight remains preserved. This test-only copy is not a product backup feature
or an additional retirement gate.

The dependency audit initially failed because the
[minimatch advisory](https://github.com/advisories/GHSA-g3hv-75wg-m249) changed its
scanner ID and narrowed the affected range to versions 7 through 10. The existing
9/10 backports match the upstream fix. The policy now accepts only the revised
exact advisory and four affected development paths, while still verifying all
23 installed paths, all four patched versions, source hashes, expiry and
adversarial behavior. No package, lock, patch or audit-ignore entry changed.
The focused policy/compatibility checks pass 39/39; the raw scanner still reports
the reviewed backports, and the production audit reports no known findings.

Published predecessor `45cfc1b6` has successful CodeQL checks. Both macOS CI jobs
ran zero steps and were cancelled because GitHub could not acquire hosted
runners. New-head CI remains separate from local evidence. No finding was
suppressed or dismissed. Jules remains unconfigured; worker usage/network limits
ended the delegated implementation turns, and the primary completed and reviewed
the partial edits locally. The PR remains draft and unmerged.

## Real-profile schema refusal follow-up — 2026-11-04

The native source picker and read-only consent were exercised against the
existing Kestrel profile using an isolated, normally protected destination,
without the disposable test-key mode. The source declared schema 19 plus schema
objects not in canonical migrations 1–18. The original generic refusal was
observed; no transfer plan counts, apply or activation were accepted. Source and
prepared files were preserved and the preview app quit cleanly.

A separate schema-only diagnostic used the production guarded encrypted-byte
copy helper, opened only the private copy, inspected no row values or keys and
verified unchanged source metadata through its read. It confirmed the format
mismatch. Historical source contains a private-memory-index migration 19, but
this does not explain every additional object in the actual source. Supporting
this profile requires a reviewed compatibility/migration path; unknown tables
will not be dropped or admitted automatically.

The worker now returns `SOURCE_SCHEMA_NEWER` for a bounded integer migration
version above its supported version. It reads only an ordinary migration table
with an INTEGER primary key, excludes views/virtual tables, does not expose
arbitrary values and leaves all strict snapshot checks intact. The version is
explicitly described as declared metadata, not authenticated data. Tests cover
future-version detection even with the wrong decryption key, unchanged source,
empty destination, arbitrary values and migration views. Thirty focused tests
and database types pass; `.tmp/native-newer-schema-core-recovery-evidence/receipt.json`
records eight actual bundled process recovery phases with matching `c7015edb...`
before/after hashes. The real dialog verification was interrupted by manual
browser use, so that rerun is not credited as native UI proof.

The protected destination created by the previous ad-hoc artifact could not
unlock its profile key after the rebuild. It was kept without reset, ACL changes
or security bypasses. The fresh protected destination starts normally, but this
does not prove protected-profile continuity. The current app/profile in manual
use is left running and preserved. Canonical `/Applications/Kestrel.app` remains
the existing Electron app.

## CEF 158 pin refresh and security check — 2026-12-09

The previous native pin, CEF 156.0.15 / Chromium 156.0.8078.80, was behind the
maintained CEF stable line. The official CEF build index lists
`158.0.7+g8900448+chromium-158.0.8127.108` standard runtime archives for macOS
arm64, Windows x64, and Linux x64. Each archive was downloaded from the
official CEF CDN; its byte count and SHA-1 matched the official build index,
and the SHA-256 was independently computed and pinned in
`scripts/prepare-native-chromium-runtime.mjs`:

- macOS arm64 standard runtime archive:
  317,346,151 bytes; SHA-1 `2f7c88edad247ca465a96e1521fd48fdeb6ba677`;
  SHA-256 `fbece39bc7360b686d7aad21acdc9af706884e4f3c856483618b3c7485280c10`
- Windows x64 standard runtime archive:
  371,287,712 bytes; SHA-1 `b6d85537648a55226a158301d9f9668d3fd027fc`;
  SHA-256 `8053a019ecee15f7c0bb45bdd5d9a9b2176409fec18b47ce5679181f0ef92e53`
- Linux x64 standard runtime archive:
  709,070,088 bytes; SHA-1 `6ef6c7d51412da014ef3d1256ec4341ac23886b5`;
  SHA-256 `aa7b76bc8cf7f326c79ae270cc34a3c5bae480ed698f0b8e4e899e6f91a322da`

These pins identify runtime archives only; Windows/Linux Kestrel hosts and
installable packages are not implemented by this work yet. The different
Windows/Linux minimal archive hashes in `scripts/test-native-cef-portability.mjs`
are compile-test fixtures, not release runtime packages.

The CEF and Chromium vault patches were rebased to CEF commit
`89004482e7003e635a6178275ac8c294c1512103` and Chromium commit
`5ff9b21a37fbc784561076fb23670ae4694bb605`. The bounded upstream fixture
downloaded the seven original source files, verified their SHA-256 hashes, and
confirmed both patches apply. The Chromium key-provider insertion now accounts
for the additional macOS user-data-directory protection branch in
`BrowserProcessImpl`.

Validation passed on Linux x64: pinned CEF shared app, bridge, and window
delegates compiled; the upstream patch fixture and custom-CEF runtime tests
passed 18 checks (1 macOS-only skip). CI now runs that upstream patch fixture
on the packaged Mac job. On PR #872 head `040d378107f2f5a85b38548d832fc3c9f6954384`,
CI run `48382396696` passed the CEF 158 component and Rust builds on native
Windows x64 and Ubuntu x64 runners, including portable extension-path tests.
The Windows, Ubuntu, and macOS Agent Core sidecar checks, Rust dependency audit,
and CodeQL C/C++/JavaScript/TypeScript/Actions analyses also passed. These are
component and service checks; they do not build or package a Kestrel app on
Windows or Linux. The Apple Silicon `test:native-extensions` step then exposed
an incorrect SHA-256 pin for the Mac standard CEF archive. Its SHA-1 matched
the official CEF index; a fresh download computed SHA-256
`fbece39bc7360b686d7aad21acdc9af706884e4f3c856483618b3c7485280c10`. The pin
is corrected in the current worktree; the local archive-pinning regression
tests pass. Linux `test:chromium-ui` passes all 329 tests. The Mac native
renderer/Core and packaged-native checks have not rerun yet. The packaged
arm64 smoke job from run `48382396696` later failed in its pinned-source patch
fixture after Chromium Gitiles returned HTTP 503; this happened before
`test:desktop-autofill` or packaged autofill, so neither autofill result was
produced. The fixture now retries bounded HTTPS fetches for transient errors;
the full SHA-256-pinned upstream fixture passes locally on Linux. The next PR
run must rerun the native renderer/Core and both autofill checks.

Google promoted Chrome 159.0.8154.58 to Stable on 2026-12-08; its release note
reports 273 security fixes. Public CEF stable packages are at Chromium
158.0.8127.108, one milestone behind Chrome Stable. The official CEF index
checked on 2026-12-09 contained no Chromium 159 standard archive for macOS
arm64, Windows x64, or Linux x64. The pinned version has no per-advisory map to
those 273 fixes, and the custom vault-enabled CEF framework has not been rebuilt
or runtime-tested at 158. The native candidate remains unverified for release.
No installed app, encrypted profile, credential, or provider login was changed.

## Electron comparison baseline — 2026-12-09

CI run `48388298666` repeated the same 50-workflow deterministic browser-agent
benchmark on Ubuntu 24.04 x64, Windows 2022 x64, and macOS 15 arm64. Linux and
Windows used Electron `43.8.1` in development mode; macOS ran both development
and packaged Electron `43.8.1`. Each track verified all 47 expected
completions and all 3 safe stops; the approval boundary blocked all 3
unapproved attempts without mutation. These scripted tracks do not call a
model or exercise real authenticated accounts.

| Runner | First window | First usable tab | Process-tree memory at first window | At first usable tab | At benchmark completion |
| --- | ---: | ---: | ---: | ---: | ---: |
| Ubuntu 24.04 x64 | 4,424 ms | 4,998 ms | 848.6 MiB | 1,095.0 MiB | 1,246.9 MiB |
| Windows 2022 x64 | 1,786 ms | 4,265 ms | 536.2 MiB | 734.4 MiB | 666.7 MiB |
| macOS 15 arm64, development | 2,507 ms | 3,372 ms | 505.1 MiB | 767.1 MiB | 1,360.5 MiB |
| macOS 15 arm64, packaged | 1,662 ms | 3,063 ms | 541.8 MiB | 799.4 MiB | 1,260.5 MiB |

Linux and macOS memory is summed POSIX RSS; Windows memory is summed process
working set. These can count shared pages more than once and should only be
compared with a native candidate on the same OS and runner image. There is no
native Windows or Linux Kestrel executable yet, so those comparisons remain
outstanding. The benchmark JSON reports are retained as workflow artifacts:

- Ubuntu report SHA-256:
  `2654a227705f97cc99878b7f70bc9a76fcd1bbd20da000aa92f36737b41ee73d`
- Windows report SHA-256:
  `7fee3ef17c9ac78dab25463cbf6b2f926b3c1fe69f8067601d594029121de6ad`
- macOS development report SHA-256:
  `79cab6a060f2e10bba0ceda685aee72cbbf43410b65492dcaa4ba08f574373cb`
- macOS packaged report SHA-256:
  `0ffce0bd2543947d0ae9c278f2debafbbd6d0a6f20749c7d6833a27c21883155`
- macOS report artifact ZIP SHA-256:
  `e0de205688e4d4aef5d74c9990b1b4606754eab68ab31573dabfd5c1a907e635`

The macOS packaged benchmark measured the CI `release/mac-arm64/Kestrel.app`
bundle (ASAR SHA-256
`15ec9145de9ce695fa1a704e19419f90212d26fe1d04b676b1a8aa01d6b0709d`). The
development build's `out` tree SHA-256 is
`7926a20ea112f5eff47000a8b85ef687291aa3d9dd2b84e8f9b696e3c58362c7`. Neither
benchmark launched or replaced the canonical `/Applications/Kestrel.app`.

## First packaged native Agent Core milestone — 2026-12-09

On PR #872 head `298ab0377efd3e4bbe6622f6495706a12d09e0d4`, CI run
`48388298666` completed the Apple Silicon Core, website, and security job
successfully. The native packaged candidate passed browser autofill, one
approval-gated `browser.open-tab` action, and clean packaged Core/browser
restart recovery. The same job's un-packaged native host checks passed renderer
isolation, Store install/toggle/restart, reviewed history transfer, large Core
transfers, and the remaining job checks. The approval receipt records one
approval, creation and selection of the fixture tab, one fixture page request,
and clean restart recovery. The disposable test-key profile used three
launches and was removed after clean shutdown; this does not inspect or alter
the canonical Mac installation or profile.

The packaged app-bundle digest in
`native-packaged-agent-evidence/receipt.json` is
`276c58e1f871077c676e6f0b05fcf4f207d0370639f9a853f91ae7139c80f13b`; the main
executable digest is
`d121a45131dbc9d98ba9ce961019174d1d1190fba69f95dd5f71e29854d65cdc`. The
workflow artifact `native-extension-compatibility-1` contains the package
screenshots, including `native-packaged-agent-evidence/home.png`,
`native-approved-action-waiting-approval.png`, and
`native-approved-action-completed.png`. The downloaded artifact ZIP is
2,851,629 bytes with SHA-256
`75e3be411f0200c5660b071ba3867366338030e912b1db85c0ad9789a20b7ff3`.
Visual review shows the New Tab start field, the open Agent pane, the approval
request, and the completed fixture action in the dark theme.

This native UI action used the deterministic loopback canary model, not a real
configured provider. In that disposable profile, the packaged Readiness screen
reported no configured model route and a nonresponsive Ollama probe; this is
not evidence about the owner's existing provider logins. In the separate native
live-extension smoke on the same head, Kestrel downloaded and installed Google
Translate 2.0.18 from the Chrome Web Store, toggled it off and on, reloaded it,
recovered it after restart, and removed it from the disposable profile. The
receipt contains no update review or accepted update version, so Chrome Web
Store update behavior remains unverified. The `Desktop and packaged arm64
smoke` job also completed successfully, including packaged autofill, restart
recovery, workflow reuse, layout, subscription safety, and packaged desktop
smoke. This is the Electron package lane, not an installed native CEF product.
The real-provider workflow, CWS update review, cross-OS native packages and
installation, signing, upgrade, rollback, and canonical Mac acceptance remain
outstanding. The first macOS Agent Core sidecar attempt in run `48388298666` was
cancelled by hosted-runner capacity; its targeted rerun completed successfully.

## Shared Rust/C++ host-entry link probe — 2026-12-10

Extended `test:native-cef-portability` beyond CEF header compilation. It now
builds the six Rust static libraries, links them into a small C++ executable,
and calls the shared launch, viewport, URL, startup, sandbox, profile,
trusted-origin bridge, and CEF lifecycle entry points. The bridge checks allow
only the exact Kestrel shell document and reject ordinary pages, other
extensions, subframes, and unregistered channels. Stub CEF API functions let
the probe verify loop cleanup occurs before shutdown; they do not launch CEF or
establish a native window.

Local Linux x64 validation passed: pinned CEF 158.0.7 shared app, bridge, and
window delegates compiled, and the Rust/C++ host-entry link-and-run probe passed
1/1. The full Kestrel CEF window host, renderer/Core integration, and installer
remain unimplemented on Windows and Linux. No app or profile was installed or
changed.

## Exact-head native candidate and platform status — 2026-12-10

PR #872 head `3c5531d2d0555c04545434ac64ffc81de9180a37` completed CI run
`48451112463` successfully. The macOS Core/security job passed the native
renderer/Core and isolated-browsing checks, extension-created tab selection and
close checks, Store install/toggle/restart checks, packaged native autofill, and
an approved action in the packaged native Kestrel window. The separate packaged
arm64 Electron regression job also passed its test suite, packaged autofill,
restart and layout checks, and deterministic browser-agent benchmarks.

The native candidate bundle digest recorded by both packaged receipts is
`d4c6c8960b18677c383be5dfc381b68540dd46939b6c01739d145ab21cd6cf0b`. Its
approved `browser.open-tab` action selected a local fixture page, made one page
request, and recovered the Core session and browser state after restart. The
provider was the deterministic loopback fixture and the disposable profile used
test-key storage. This is a packaged UI milestone, not real-provider or
production-vault acceptance. The disposable profile was removed; the candidate
was not installed over `/Applications/Kestrel.app`.

The packaged autofill receipt passed password and personal-info persistence,
origin-scoped fill, payment fill, and restart checks. The independent live
extension receipt installed Google Translate 2.0.18 from the Chrome Web Store,
verified its worker and storage across disable/enable and restart, then removed
it. The Store update check reported “up to date”; no newer version was observed,
so a Store version upgrade is still unverified. The broader compatibility
receipt still marks extension-manager parity and Store updates incomplete.

The uploaded screenshot evidence ZIP is 2,832,433 bytes with SHA-256
`6ccf9810d458d506c6e9ee14983fc6af98c7ef84f82260d125d5206fa1d58d5d`.
Visual review of the packaged Home and approval screens showed the New Tab
start field, the invoked Agent pane, and the completed fixture action in dark
theme.

Native Windows x64 and Ubuntu x64 jobs passed Rust crate tests/builds, CEF
wrapper compilation, extension-path fixtures, and Agent Core sidecar recovery.
They did not build a Kestrel window host or installable app. Their official CEF
158 runtime archive hashes are listed in the preceding section; no Windows or
Linux application package hash exists yet. The available process-tree benchmark
is for Electron only; the native candidate has not been measured under that
workload. CEF 158's Chromium 158 security-advisory gap, real provider workflow,
production vault, Store version upgrade, signed update/rollback, all three OS
installations, and canonical Mac cutover remain open.

## CEF freshness recheck — 2026-12-10

`corepack pnpm check:native-cef-freshness` passed against the official CEF build
index for all three release targets. It confirms that the latest published
standard packages remain CEF `158.0.7+g8900448` / Chromium `158.0.8127.108`
for macOS arm64, Windows x64, and Linux x64. This confirms the pinned version
is the latest official CEF package; it does not close the one-milestone gap to
Chrome Stable 159 or establish which Stable security fixes have been
backported. Keep the Chromium advisory gap release-blocking until a newer CEF
package or advisory-specific backport evidence is available.

## Linux CEF extraction permissions — 2026-12-10

The cloud Linux runner uses umask `0077`. The previous CEF extraction command
therefore changed upstream executable and shared-library modes to `0700`. The
extractor now passes tar's permission-preserve option. A focused archive test
reproduces the restrictive umask and verifies mode `0755`; all four focused
runtime extraction, pin, and selection tests pass. A fresh CEF 158 Linux x64
extraction retained mode `0755` for both `chrome-sandbox` and `libcef.so`; its
runtime manifest matches the pinned archive SHA-256. The fresh Linux CEF wrapper
build completed with CMake 4.5.1/GCC 14 and reported `CEF sandbox: ON`; the
static archive SHA-256 is
`26f9733a48617a3d19ca75e069d15e28a205dd2920934751fde878c20f948333`. This is
component evidence, not a Kestrel app build. Linux Kestrel host integration,
installer ownership/capability policy for the Chromium sandbox helper, and an
installable package remain unimplemented.

## PR #872 exact-head CI recheck — 2026-12-10

At head `07bbf016fd82257f96a103f7b70f96b2808639f1`, CI run
`48458174701` completed successfully across all ten jobs. The macOS Core job
rechecked renderer/Core isolation, Store install/toggle/restart, reviewed
history transfer, bounded Core transfers, packaged native autofill, and the
approval-gated action in the packaged native window. The packaged UI action
and its restart-recovery receipt passed. The separate packaged arm64 Electron
regression job passed its desktop tests, autofill, restart, layout, and
browser-agent benchmarks. Windows/Linux Rust native components, CEF wrapper
builds, extension-path tests, Agent Core sidecar recovery, and the Rust audit
also passed. The current candidate remains a disposable macOS CI build; this
run creates no Windows/Linux Kestrel application package and does not install
or replace `/Applications/Kestrel.app`.

The separate CodeQL run `48458174714` failed before this recheck's local fixes
were pushed. The Swift timeout, language setup, and SARIF upload changes are
now recorded in the local PR branch and require an exact-head rerun. The
workflow remains artifact-only because GitHub's configured default code
scanning setup rejects advanced-workflow uploads; no CodeQL results are
suppressed.

## Exact-head native candidate and packaged baseline — 2026-12-11

CI run `48649976384` completed at head
`b752556b59ebcd218e7876008010bfd04b5f8449`. The macOS native Core job and the
packaged arm64 desktop regression job passed, including the native renderer/Core
and isolated-browsing checks, packaged autofill, restart recovery, and the
approval-gated native browser action. The Windows and Ubuntu jobs passed their
Rust/CEF component and Agent Core sidecar checks; they did not build or package
a Kestrel window host. CodeQL run `48649976100` passed. CI is still failing its
`Native CEF security currency` job: Chrome Stable is Chromium 159.0.8154.58/59,
while the official CEF index has no Chromium 159 package for macOS arm64,
Windows x64, or Linux x64. Keep release packaging blocked until the Chromium
security gap is resolved.

The macOS disposable candidate was measured on Darwin arm64, macOS 24.6.0. Its
bundle SHA-256 was
`bdb81fe24acd8dbdda29cf068c33b6e0784655a1c4f1e05e37d6c76a456a5a6b`. The
receipt records 2,079 ms to the first visible window, 9,677 ms to the first
usable tab, and process-tree RSS of 939,278,336 bytes at the first window and
1,531,461,632 bytes at the first tab. It completed the packaged approved
`browser.open-tab` action with a one-time visible approval, loaded one loopback
fixture page, and passed its Core recovery and durable restart phases. The
provider was the deterministic loopback fixture; this does not verify a real
configured model. Its generated profile was removed and the candidate was not
installed over `/Applications/Kestrel.app`.

The same-runner packaged Electron benchmark artifact records Electron 43.8.1,
`app.asar` SHA-256
`58dc990109462efb3cd4a31fac434288a9c071b68089569df03840ec10ad4421`, 1,656 ms
to its first window, 3,170 ms to its first usable tab, and process-tree RSS of
578,289,664 bytes at the first window and 836,124,672 bytes at the first tab.
For reference, the native candidate measured 1.26x the first-window time, 3.05x
the first-tab time, 1.62x the first-window RSS, and 1.83x the first-tab RSS.
Both measurements use the same OS runner and commit, but the native canary opens
one loopback page after creating a conversation while the Electron benchmark
runs a 50-workflow corpus. Treat this as indicative comparison evidence, not a
matched workload; summed process RSS can double-count shared pages.

No Windows or Linux Kestrel application package/hash, real-model workflow,
Developer ID-signed install, upgrade/rollback, or canonical Mac cutover was
verified by this run. No user profile, credential, or provider login was
accessed or changed.

## Current branch exact-head recheck — 2026-12-11

At branch head `ba513aea1ca3420af37d5edc69a6de10c4133972`, CI run
`48687322191` passed the native macOS renderer/Core and isolated-browsing
checks, native Store install/toggle/restart, large Core transfers, packaged
native CEF autofill, and the approval-gated action in the packaged native UI.
The packaged arm64 desktop job also passed its full test suite, packaged
autofill, restart recovery, layout checks, and deterministic browser-agent
benchmarks. Windows and Ubuntu passed the Rust native components and Agent
Core sidecar checks; neither job built or installed a Kestrel window host.
CodeQL run `48687322114` passed. The only CI failure was `Native CEF security
currency`.

A fresh read of the official CEF index confirms CEF
`158.0.7+g8900448` / Chromium `158.0.8127.108` is still the newest standard
stable package for macOS arm64, Windows x64, and Linux x64. The official Chrome
desktop Stable feed reports Chromium `159.0.8154.58` on Linux and
`159.0.8154.59` on Windows/macOS, with 273 security fixes (6 Critical and 100
High CVE entries). The CEF index has no Chromium 159 package for these targets;
keep release packaging blocked pending a current CEF build or reviewed
advisory-specific backport evidence.

Visual inspection of the packaged Electron regression screenshots from this
run shows the New Tab start field and the wide Agent pane. The compact 200%
capture is only a 460-by-342 viewport image; it is useful as a layout probe but
does not establish native CEF appearance or full-window usability at that
scale. These screenshots are not evidence of an installed native app.

The Mac candidate remains a disposable CI build, not an installation over
`/Applications/Kestrel.app`. No Windows or Linux Kestrel package/hash,
real-model workflow, signed update or rollback, or canonical Mac cutover was
verified. No user profile, credential, or provider login was accessed or
changed.
