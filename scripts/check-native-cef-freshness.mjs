import { execFileSync } from "node:child_process";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { CEF_VERSION } from "./prepare-native-chromium-runtime.mjs";

export const CEF_BUILD_INDEX_URL = "https://cef-builds.spotifycdn.com/index.json";
export const REQUIRED_CEF_PLATFORMS = Object.freeze([
	"macosarm64",
	"windows64",
	"linux64",
]);

function pinnedChromiumVersion(cefVersion) {
	return cefVersion.match(/\+chromium-(\d+\.\d+\.\d+\.\d+)$/)?.[1];
}

function compareDottedVersions(left, right) {
	const a = left.split(".").map(Number);
	const b = right.split(".").map(Number);
	for (let index = 0; index < Math.max(a.length, b.length); index += 1) {
		const difference = (a[index] ?? 0) - (b[index] ?? 0);
		if (difference !== 0) return difference;
	}
	return 0;
}

function cefReleaseVersion(cefVersion) {
	const version = cefVersion.match(/^(\d+\.\d+\.\d+)/)?.[1];
	return version ?? "0.0.0";
}

/** Return the newest stable, checksummed standard package listed by CEF. */
export function latestStableCefForPlatform(index, platform) {
	const versions = index?.[platform]?.versions;
	if (!Array.isArray(versions))
		throw new Error(`CEF build index is missing the ${platform} platform.`);
	const latest = versions
		.filter(
			(version) =>
				version?.channel === "stable" &&
				typeof version.cef_version === "string" &&
				typeof version.chromium_version === "string",
		)
		.sort((left, right) => {
			const chromiumOrder = compareDottedVersions(
				right.chromium_version,
				left.chromium_version,
			);
			if (chromiumOrder !== 0) return chromiumOrder;
			const cefOrder = compareDottedVersions(
				cefReleaseVersion(right.cef_version),
				cefReleaseVersion(left.cef_version),
			);
			if (cefOrder !== 0) return cefOrder;
			const leftTime = Date.parse(
				left.files?.find((file) => file?.type === "standard")?.last_modified ?? "",
			);
			const rightTime = Date.parse(
				right.files?.find((file) => file?.type === "standard")?.last_modified ?? "",
			);
			return (Number.isFinite(rightTime) ? rightTime : 0) -
				(Number.isFinite(leftTime) ? leftTime : 0);
		})[0];
	if (!latest || typeof latest.cef_version !== "string")
		throw new Error(`CEF build index has no stable CEF version for ${platform}.`);
	if (typeof latest.chromium_version !== "string")
		throw new Error(`CEF build index has no Chromium version for ${platform}.`);
	const packageFile = latest.files?.find(
		(file) =>
			file?.type === "standard" &&
			typeof file.name === "string" &&
			file.name.endsWith(`_${platform}.tar.bz2`) &&
			Number.isSafeInteger(file.size) &&
			file.size > 0 &&
			typeof file.sha1 === "string" &&
			/^[a-f0-9]{40}$/.test(file.sha1),
	);
	if (!packageFile)
		throw new Error(`CEF build index has no checksummed standard package for ${platform}.`);
	return {
		platform,
		cefVersion: latest.cef_version,
		chromiumVersion: latest.chromium_version,
		archive: packageFile.name,
		size: packageFile.size,
		sha1: packageFile.sha1,
	};
}

export function verifyNativeCefFreshness(index, pinnedVersion = CEF_VERSION) {
	const expectedChromium = pinnedChromiumVersion(pinnedVersion);
	if (!expectedChromium)
		throw new Error("The pinned native CEF version does not include a Chromium version.");

	const latest = REQUIRED_CEF_PLATFORMS.map((platform) =>
		latestStableCefForPlatform(index, platform),
	);
	const stale = latest.filter(
		(entry) =>
			entry.cefVersion !== pinnedVersion ||
			entry.chromiumVersion !== expectedChromium,
	);
	if (stale.length > 0) {
		const summary = stale
			.map((entry) => `${entry.platform}: ${entry.cefVersion} / Chromium ${entry.chromiumVersion}`)
			.join("; ");
		throw new Error(
			`Pinned CEF ${pinnedVersion} is not the latest stable runtime for every release target (${summary}). Refresh and review the CEF archive and source-patch pins before release.`,
		);
	}
	return latest;
}

export function readOfficialCefBuildIndex() {
	const json = execFileSync(
		"curl",
		[
			"--fail",
			"--silent",
			"--show-error",
			"--retry",
			"2",
			"--retry-connrefused",
			"--max-time",
			"45",
			"--max-filesize",
			String(32 * 1024 * 1024),
			"--proto",
			"=https",
			CEF_BUILD_INDEX_URL,
		],
		{ encoding: "utf8", maxBuffer: 32 * 1024 * 1024 },
	);
	return JSON.parse(json);
}

function main() {
	const versions = verifyNativeCefFreshness(readOfficialCefBuildIndex());
	console.log("Pinned CEF matches the latest official stable package on all release targets:");
	for (const entry of versions)
		console.log(`  ${entry.platform}: CEF ${entry.cefVersion}, Chromium ${entry.chromiumVersion}`);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url))
	main();
