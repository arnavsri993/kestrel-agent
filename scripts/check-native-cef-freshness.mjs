import { execFileSync } from "node:child_process";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { CEF_VERSION } from "./prepare-native-chromium-runtime.mjs";

export const CEF_BUILD_INDEX_URL = "https://cef-builds.spotifycdn.com/index.json";
export const CHROME_RELEASES_FEED_URL =
	"https://chromereleases.googleblog.com/feeds/posts/default?alt=json&max-results=20";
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

/** Read the current desktop Stable release and its published security-fix count. */
export function latestStableDesktopChromeRelease(feed) {
	const entries = feed?.feed?.entry;
	if (!Array.isArray(entries))
		throw new Error("The official Chrome release feed has no entries.");
	const stableEntries = entries
		.filter((entry) => entry?.title?.$t === "Stable Channel Update for Desktop")
		.map((entry) => ({
			entry,
			publishedAt: Date.parse(entry?.published?.$t ?? ""),
		}));
	if (stableEntries.some(({ publishedAt }) => !Number.isFinite(publishedAt)))
		throw new Error("The official Chrome desktop Stable feed has an invalid publication date.");
	stableEntries.sort((left, right) => right.publishedAt - left.publishedAt);
	const latest = stableEntries[0]?.entry;
	if (!latest)
		throw new Error("The official Chrome release feed has no desktop Stable update.");
	const html = latest.content?.$t;
	if (typeof html !== "string")
		throw new Error("The official Chrome desktop Stable update has no content.");
	const content = html
		.replace(/<[^>]*>/g, " ")
		.replace(/&nbsp;/gi, " ")
		.replace(/&amp;/gi, "&")
		.replace(/\s+/g, " ");
	const linuxVersion = content.match(/Chrome\s+(\d+\.\d+\.\d+\.\d+)\s+\(Linux\)/i)?.[1];
	if (!linuxVersion)
		throw new Error("The latest Chrome desktop Stable update has no Linux version.");
	const windowsMacMatch = content.match(
		/\b(\d+\.\d+\.\d+\.\d+)(?:\/\.(\d+))?\s+Windows\/Mac\b/i,
	);
	if (!windowsMacMatch)
		throw new Error("The latest Chrome desktop Stable update has no Windows/macOS versions.");
	const windowsMacVersion = windowsMacMatch[2]
		? `${windowsMacMatch[1].replace(/\.\d+$/, "")}.${windowsMacMatch[2]}`
		: windowsMacMatch[1];
	const securityFixCount = Number(
		content.match(/This update includes\s+(\d+)\s+security fixes\b/i)?.[1] ?? NaN,
	);
	return {
		publishedAt: latest.published.$t,
		versions: {
			linux: linuxVersion,
			windows: windowsMacVersion,
			macos: windowsMacVersion,
		},
		securityFixCount: Number.isSafeInteger(securityFixCount) ? securityFixCount : null,
		criticalCveCount: (content.match(/\bCritical\s+CVE-\d{4}-\d+\b/gi) ?? []).length,
		highCveCount: (content.match(/\bHigh\s+CVE-\d{4}-\d+\b/gi) ?? []).length,
	};
}

/** Fail closed when the pinned Chromium is older than Google's desktop Stable security release. */
export function verifyNativeCefSecurityCurrency(pinnedVersion, chromeRelease) {
	const chromiumVersion = pinnedChromiumVersion(pinnedVersion);
	if (!chromiumVersion)
		throw new Error("The pinned native CEF version does not include a Chromium version.");
	const releasedVersions = chromeRelease?.versions;
	if (!releasedVersions || typeof releasedVersions !== "object")
		throw new Error("The official Chrome desktop Stable versions are unavailable.");
	const lagging = ["linux", "windows", "macos"]
		.map((platform) => [platform, releasedVersions[platform]])
		.filter(
			([, stableVersion]) =>
				typeof stableVersion !== "string" ||
				!/^\d+\.\d+\.\d+\.\d+$/.test(stableVersion) ||
				compareDottedVersions(chromiumVersion, stableVersion) < 0,
		);
	if (lagging.length > 0) {
		const versions = lagging
			.map(([platform, version]) => `${platform} ${version}`)
			.join(", ");
		const advisorySummary = Number.isSafeInteger(chromeRelease.securityFixCount)
			? `; the Stable update reports ${chromeRelease.securityFixCount} security fixes, including ${chromeRelease.criticalCveCount ?? 0} Critical and ${chromeRelease.highCveCount ?? 0} High CVEs`
			: "; the Stable update's security-fix count could not be read";
		throw new Error(
			`Pinned CEF ${pinnedVersion} (Chromium ${chromiumVersion}) is behind Chrome Stable for ${versions}${advisorySummary}. Update and review the Chromium runtime before packaging a release.`,
		);
	}
	return { chromiumVersion, versions: releasedVersions };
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

export function readOfficialChromeReleaseFeed() {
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
			CHROME_RELEASES_FEED_URL,
		],
		{ encoding: "utf8", maxBuffer: 32 * 1024 * 1024 },
	);
	return JSON.parse(json);
}

function main() {
	const versions = verifyNativeCefFreshness(readOfficialCefBuildIndex());
	const chromeStable = latestStableDesktopChromeRelease(readOfficialChromeReleaseFeed());
	verifyNativeCefSecurityCurrency(CEF_VERSION, chromeStable);
	console.log("Pinned CEF matches the latest official stable package on all release targets:");
	for (const entry of versions)
		console.log(`  ${entry.platform}: CEF ${entry.cefVersion}, Chromium ${entry.chromiumVersion}`);
	console.log(
		`  Chrome Stable security baseline: ${Object.entries(chromeStable.versions)
			.map(([platform, version]) => `${platform} ${version}`)
			.join(", ")}`,
	);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url))
	main();
