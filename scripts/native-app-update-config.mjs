// Native Sparkle release configuration. This module never reads private keys.
// The distinct appcast name prevents the Electron latest-mac.yml feed from
// being accidentally reused. Configuration is build-time, not an env override
// an arbitrary child process can use to redirect an installed app.
export const NATIVE_RELEASE_BUNDLE_IDENTIFIER = 'com.kestrel.desktop';

export function validateNativeUpdateConfig({ enabled, runtime, feedUrl, publicKey, bundleVersion, shortVersion }) {
  if (!enabled) return { enabled: false };
  if (runtime !== 'native-chromium') throw new Error('Native updates require the native-chromium runtime.');
  let url;
  try { url = new URL(feedUrl); } catch { throw new Error('Native update feed must be an HTTPS URL.'); }
  if (url.protocol !== 'https:' || !url.hostname || url.username || url.password || url.search || url.hash || !url.pathname.endsWith('/native-appcast.xml')) {
    throw new Error('Native update feed must be HTTPS and end in /native-appcast.xml without credentials, query or fragment.');
  }
  if (typeof publicKey !== 'string' || !/^[A-Za-z0-9+/]{43}=$/.test(publicKey) || Buffer.from(publicKey, 'base64').length !== 32 || Buffer.from(publicKey, 'base64').toString('base64') !== publicKey) {
    throw new Error('Native update public key must be a canonical 32-byte Ed25519 public key.');
  }
  if (typeof bundleVersion !== 'string' || !/^[1-9][0-9]{0,14}$/.test(bundleVersion)) throw new Error('Native bundle version must be a positive monotonic integer.');
  if (typeof shortVersion !== 'string' || !/^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$/.test(shortVersion)) throw new Error('Native release version must be a stable three-part version.');
  return { enabled: true, runtime, feedUrl: url.href, publicKey, bundleVersion, shortVersion };
}

export function nativeUpdateConfigForBuild({ releaseBuild, env = process.env } = {}) {
  if (typeof releaseBuild !== 'boolean') throw new TypeError('Native update release mode must be an explicit boolean.');
  if (!releaseBuild) return { enabled: false };
  const config = validateNativeUpdateConfig({
    enabled: true,
    runtime: 'native-chromium',
    feedUrl: env.KESTREL_NATIVE_UPDATE_FEED_URL,
    publicKey: env.KESTREL_NATIVE_UPDATE_PUBLIC_KEY,
    bundleVersion: env.KESTREL_NATIVE_BUNDLE_VERSION,
    shortVersion: env.KESTREL_NATIVE_SHORT_VERSION,
  });
  assertNativeVersionAdvances(env.KESTREL_NATIVE_PREVIOUS_BUNDLE_VERSION, config.bundleVersion);
  return { ...config, bundleIdentifier: NATIVE_RELEASE_BUNDLE_IDENTIFIER };
}

export function nativeUpdateInfoPlistEntries(config) {
  if (!config?.enabled) return [];
  return [
    { key: 'CFBundleIdentifier', type: 'string', value: config.bundleIdentifier },
    { key: 'CFBundleVersion', type: 'string', value: config.bundleVersion },
    { key: 'CFBundleShortVersionString', type: 'string', value: config.shortVersion },
    { key: 'SUFeedURL', type: 'string', value: config.feedUrl },
    { key: 'SUPublicEDKey', type: 'string', value: config.publicKey },
    { key: 'SUEnableAutomaticChecks', type: 'bool', value: false },
    { key: 'SUAutomaticallyUpdate', type: 'bool', value: false },
  ];
}

// Release automation must compare against the last published native build.
export function assertNativeVersionAdvances(previousVersion, nextVersion) {
  const valid = value => typeof value === 'string' && /^[1-9][0-9]{0,14}$/.test(value);
  if (!valid(previousVersion) || !valid(nextVersion) || BigInt(nextVersion) <= BigInt(previousVersion)) {
    throw new Error('Native bundle version must advance beyond the published native release.');
  }
}
