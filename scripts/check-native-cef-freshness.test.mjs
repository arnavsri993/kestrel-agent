import { describe, expect, it } from "vitest";
import { CEF_VERSION } from "./prepare-native-chromium-runtime.mjs";
import {
	latestStableCefForPlatform,
	REQUIRED_CEF_PLATFORMS,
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
});
