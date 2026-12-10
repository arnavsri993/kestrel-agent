import { describe, expect, it } from "vitest";
import { CEF_VERSION } from "./prepare-native-chromium-runtime.mjs";
import {
	latestStableDesktopChromeRelease,
	latestStableCefForPlatform,
	REQUIRED_CEF_PLATFORMS,
	verifyNativeCefSecurityCurrency,
	verifyNativeCefFreshness,
} from "./check-native-cef-freshness.mjs";

function buildIndex({ stableVersion = CEF_VERSION, stableChromium = "158.0.8127.108" } = {}) {
	return Object.fromEntries(
		REQUIRED_CEF_PLATFORMS.map((platform) => [
			platform,
			{
				versions: [
					{
						channel: "beta",
						cef_version: "159.0.1+gabcdef0+chromium-159.0.1.1",
						chromium_version: "159.0.1.1",
						files: [],
					},
					{
						channel: "stable",
						cef_version: "156.0.34+g69a489b+chromium-156.0.8078.129",
						chromium_version: "156.0.8078.129",
						files: [
							{
								type: "standard",
								name: `cef_binary_156.0.34+g69a489b+chromium-156.0.8078.129_${platform}.tar.xz`,
								size: 90,
								sha1: "b".repeat(40),
							},
						],
					},
					{
						channel: "stable",
						cef_version: stableVersion,
						chromium_version: stableChromium,
						files: [
							{
								type: "standard",
								name: `cef_binary_${stableVersion}_${platform}.tar.bz2`,
								size: 100,
								sha1: "a".repeat(40),
							},
						],
					},
				],
			},
		]),
	);
}

function buildChromeFeed({
	linuxVersion = "159.0.8154.58",
	windowsMacVersion = "159.0.8154.59",
	securityFixCount = 273,
} = {}) {
	return {
		feed: {
			entry: [
				{
					title: { $t: "Stable Channel Update for Desktop" },
					published: { $t: "2026-12-01T20:08:25Z" },
					content: { $t: "Chrome 158.0.8127.100 (Linux)" },
				},
				{
					title: { $t: "Stable Channel Update for Desktop" },
					published: { $t: "2026-12-08T20:08:25Z" },
					content: {
						$t: `<p>Chrome ${linuxVersion} (Linux)&nbsp; ${linuxVersion}/.${windowsMacVersion.split(".").at(-1)}&nbsp; Windows/Mac</p><p>This update includes ${securityFixCount} security fixes.</p><p>Critical CVE-2026-147933</p><p>High CVE-2026-148031</p>`,
					},
				},
			],
		},
	};
}

describe("native CEF freshness gate", () => {
	it("accepts the current checksummed stable package for every supported target", () => {
		const checked = verifyNativeCefFreshness(buildIndex());
		expect(checked.map((entry) => entry.platform)).toEqual(REQUIRED_CEF_PLATFORMS);
		expect(checked.every((entry) => entry.cefVersion === CEF_VERSION)).toBe(true);
		expect(latestStableCefForPlatform(buildIndex(), "windows64")).toMatchObject({
			platform: "windows64",
			cefVersion: CEF_VERSION,
			chromiumVersion: "158.0.8127.108",
		});
	});

	it("fails closed when a newer stable CEF appears on any release target", () => {
		const newer = "159.0.1+gabcdef0+chromium-159.0.1.1";
		const index = buildIndex();
		const windowsStable = index.windows64.versions.find(
			(version) => version.cef_version === CEF_VERSION,
		);
		if (!windowsStable) throw new Error("Windows stable fixture is missing");
		windowsStable.cef_version = newer;
		windowsStable.chromium_version = "159.0.1.1";
		windowsStable.files[0].name = `cef_binary_${newer}_windows64.tar.bz2`;
		expect(() => verifyNativeCefFreshness(index)).toThrow(/not the latest stable runtime/);
	});

	it("rejects missing platform metadata or an unchecksummed standard archive", () => {
		const missingPlatform = buildIndex();
		delete missingPlatform.linux64;
		expect(() => verifyNativeCefFreshness(missingPlatform)).toThrow(/missing the linux64 platform/);

		const unverifiedArchive = buildIndex();
		unverifiedArchive.macosarm64.versions.find((version) => version.cef_version === CEF_VERSION)
			.files[0].sha1 = "not-a-vendor-digest";
		expect(() => verifyNativeCefFreshness(unverifiedArchive)).toThrow(/no checksummed standard package/);
	});

	it("rejects inconsistent Chromium metadata for the pinned CEF release", () => {
		expect(() => verifyNativeCefFreshness(buildIndex({ stableChromium: "158.0.8127.109" })))
			.toThrow(/not the latest stable runtime/);
	});

	it("reads the latest desktop Stable versions and security-fix counts", () => {
		expect(latestStableDesktopChromeRelease(buildChromeFeed())).toMatchObject({
			versions: {
				linux: "159.0.8154.58",
				windows: "159.0.8154.59",
				macos: "159.0.8154.59",
			},
			securityFixCount: 273,
			criticalCveCount: 1,
			highCveCount: 1,
		});
	});

	it("blocks release when pinned CEF trails Stable security fixes", () => {
		const release = latestStableDesktopChromeRelease(buildChromeFeed());
		expect(() => verifyNativeCefSecurityCurrency(CEF_VERSION, release)).toThrow(
			/behind Chrome Stable.*273 security fixes, including 1 Critical and 1 High CVEs/,
		);
	});

	it("accepts a CEF Chromium version at the desktop Stable security baseline", () => {
		const release = latestStableDesktopChromeRelease(
			buildChromeFeed({
				linuxVersion: "158.0.8127.108",
				windowsMacVersion: "158.0.8127.108",
				securityFixCount: 0,
			}),
		);
		expect(verifyNativeCefSecurityCurrency(CEF_VERSION, release).chromiumVersion).toBe(
			"158.0.8127.108",
		);
	});

	it("fails closed when the Chrome Stable security feed is malformed", () => {
		expect(() => latestStableDesktopChromeRelease({ feed: { entry: [] } })).toThrow(
			/no desktop Stable update/,
		);
		const invalidDate = buildChromeFeed();
		invalidDate.feed.entry[1].published.$t = "invalid-date";
		expect(() => latestStableDesktopChromeRelease(invalidDate)).toThrow(/invalid publication date/);
		const missingWindowsMac = buildChromeFeed();
		missingWindowsMac.feed.entry[1].content.$t = "Chrome 159.0.8154.58 (Linux)";
		expect(() => latestStableDesktopChromeRelease(missingWindowsMac)).toThrow(
			/no Windows\/macOS versions/,
		);

		const missingPlatform = latestStableDesktopChromeRelease(buildChromeFeed());
		delete missingPlatform.versions.windows;
		expect(() => verifyNativeCefSecurityCurrency(CEF_VERSION, missingPlatform)).toThrow(
			/behind Chrome Stable for .*windows undefined/,
		);
	});
});
