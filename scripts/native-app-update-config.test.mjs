import { it, expect } from 'vitest';
import {
  validateNativeUpdateConfig,
  nativeUpdateConfigForBuild,
  nativeUpdateInfoPlistEntries,
  NATIVE_RELEASE_BUNDLE_IDENTIFIER,
  assertNativeVersionAdvances,
} from './native-app-update-config.mjs';
import { verifySparkleArchive, SPARKLE_SHA256 } from './prepare-sparkle-native.mjs';
const valid = { enabled: true, runtime: 'native-chromium', feedUrl: 'https://updates.example.invalid/native-appcast.xml', publicKey: Buffer.alloc(32, 7).toString('base64'), bundleVersion: '42', shortVersion: '1.2.3' };
it('leaves development and missing configuration disabled', () => {
  expect(validateNativeUpdateConfig({})).toEqual({ enabled: false });
  expect(() => validateNativeUpdateConfig({ enabled: true })).toThrow();
});
it('accepts only a configured native stable HTTPS feed and valid identity', () => {
  expect(validateNativeUpdateConfig(valid)).toEqual(valid);
  for (const bad of [
    { runtime: 'electron' }, { feedUrl: 'http://example.invalid/native-appcast.xml' },
    { feedUrl: 'https://example.invalid/latest-mac.yml' }, { feedUrl: 'https://user:pass@example.invalid/native-appcast.xml' },
    { feedUrl: 'https://example.invalid/native-appcast.xml?redirect=x' }, { publicKey: 'missing' },
    { bundleVersion: '0' }, { bundleVersion: '01' }, { shortVersion: '1.2.3-beta' },
  ]) expect(() => validateNativeUpdateConfig({ ...valid, ...bad })).toThrow();
});

it('keeps Sparkle disabled in development and requires a configured advancing release', () => {
  expect(nativeUpdateConfigForBuild({ releaseBuild: false, env: {
    KESTREL_NATIVE_UPDATE_FEED_URL: valid.feedUrl,
    KESTREL_NATIVE_UPDATE_PUBLIC_KEY: valid.publicKey,
  } })).toEqual({ enabled: false });
  expect(() => nativeUpdateConfigForBuild({ releaseBuild: true, env: {} })).toThrow(/HTTPS URL/);

  const env = {
    KESTREL_NATIVE_UPDATE_FEED_URL: valid.feedUrl,
    KESTREL_NATIVE_UPDATE_PUBLIC_KEY: valid.publicKey,
    KESTREL_NATIVE_BUNDLE_VERSION: '42',
    KESTREL_NATIVE_SHORT_VERSION: '1.2.3',
    KESTREL_NATIVE_PREVIOUS_BUNDLE_VERSION: '41',
  };
  const config = nativeUpdateConfigForBuild({ releaseBuild: true, env });
  expect(config).toMatchObject({ ...valid, bundleIdentifier: NATIVE_RELEASE_BUNDLE_IDENTIFIER });
  expect(nativeUpdateInfoPlistEntries(config)).toEqual([
    { key: 'CFBundleIdentifier', type: 'string', value: 'com.kestrel.desktop' },
    { key: 'CFBundleVersion', type: 'string', value: '42' },
    { key: 'CFBundleShortVersionString', type: 'string', value: '1.2.3' },
    { key: 'SUFeedURL', type: 'string', value: valid.feedUrl },
    { key: 'SUPublicEDKey', type: 'string', value: valid.publicKey },
    { key: 'SUEnableAutomaticChecks', type: 'bool', value: false },
    { key: 'SUAutomaticallyUpdate', type: 'bool', value: false },
  ]);
  expect(() => nativeUpdateConfigForBuild({ releaseBuild: true, env: {
    ...env,
    KESTREL_NATIVE_PREVIOUS_BUNDLE_VERSION: '42',
  } })).toThrow(/must advance/);
});
it('rejects any archive that does not match the pinned release checksum', () => {
  expect(SPARKLE_SHA256).toMatch(/^[a-f0-9]{64}$/);
  expect(() => verifySparkleArchive(Buffer.from('tampered'))).toThrow(/SHA-256/);
});

it('requires each published native build version to advance', () => {
  expect(() => assertNativeVersionAdvances('41', '42')).not.toThrow();
  for (const next of ['40', '41', '0', '042', '42.0']) expect(() => assertNativeVersionAdvances('41', next)).toThrow();
});
