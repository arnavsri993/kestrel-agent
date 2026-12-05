# Native application updates: release boundary

Native application updates are **not enabled for development builds**. The
native candidate now bundles the SHA-256-pinned Sparkle 2.10.1 framework and
links its standard updater controller. Its **Check for Updates…** menu item
appears only in an explicitly configured release build. Development builds
have no native feed in `Info.plist`, so they create no updater controller and
make no update requests. The existing Electron updater and `latest-mac.yml`
remain scoped to the Electron application.

`scripts/native-app-update-config.mjs` provides fail-closed release-build
validation for a separate HTTPS `native-appcast.xml`, an Ed25519 public key,
stable release version, positive numeric bundle version, and advancement over
the prior native version. It writes the native feed/key and production bundle
identity into `Info.plist` only for release builds. Required build inputs are
`KESTREL_NATIVE_UPDATE_FEED_URL`, `KESTREL_NATIVE_UPDATE_PUBLIC_KEY`,
`KESTREL_NATIVE_BUNDLE_VERSION`, `KESTREL_NATIVE_SHORT_VERSION`, and
`KESTREL_NATIVE_PREVIOUS_BUNDLE_VERSION`. The release pipeline must source the
previous version from authenticated native release metadata. No private signing
key belongs in the source or app; signing should use a CI secret or protected
file, with no Keychain API requirement.

The standard updater checks are manual only: automatic checks and installations
are disabled. Kestrel's native quit flow owns CEF, Core, and profile-transfer
shutdown. The signed two-version canary must prove Sparkle reaches a clean
process exit, installs and relaunches the newer bundle, and preserves a
disposable profile and vault. Source wiring alone is not update acceptance.
The native builder re-signs Sparkle's XPC services and helper tools individually,
preserves the Downloader entitlement metadata, then re-seals the enclosing app
without recursively applying Kestrel's entitlements to Sparkle.
See Sparkle's [updater delegate API](https://sparkle-project.org/documentation/api-reference/Protocols/SPUUpdaterDelegate.html)
and [standard updater controller](https://sparkle-project.org/documentation/api-reference/Classes/SPUStandardUpdaterController.html).

The separate `native-app-update` retirement gate requires a candidate-bound
`native-app-update-canary` supporting artifact. Its schema is implemented in
`scripts/native-retirement-evidence.mjs`; the proof requires two Developer ID
signed and notarized native versions, an HTTPS feed, an orderly upgrade and
restart, and disposable-profile and vault readback. This is an attestation and
must be reviewed alongside its supporting run evidence. Synthetic test fixtures
are not release evidence. A signed isolated two-version run, configured feed,
public key and release signing credentials are still required. This Mac has no
valid signing identity.
