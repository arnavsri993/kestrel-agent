import { expect, it } from "vitest";
import { execFileSync } from "node:child_process";
import { chmodSync, mkdtempSync, mkdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
	CEF_ARCHIVE,
	CEF_ARCHIVE_PIN,
	CEF_PLATFORM,
	CEF_STANDARD_ARCHIVE_PINS,
	CEF_SHA256,
	CEF_URL,
	CEF_VERSION,
	nativeChromiumArchiveCurlArguments,
	nativeChromiumPlatformForTarget,
	nativeChromiumRuntimeTarExtractArguments,
} from "./prepare-native-chromium-runtime.mjs";

it("pins the official Apple Silicon CEF standard archive and verified digest", () => {
	expect(CEF_VERSION).toBe("158.0.7+g8900448+chromium-158.0.8127.108");
	expect(CEF_PLATFORM).toBe("macosarm64");
	expect(CEF_ARCHIVE).toBe(
		"cef_binary_158.0.7+g8900448+chromium-158.0.8127.108_macosarm64.tar.bz2",
	);
	expect(CEF_SHA256).toBe(
		"fbece39bc7360b686d7aad21acdc9af706884e4f3c856483618b3c7485280c10",
	);
	expect(CEF_URL).toBe(`https://cef-builds.spotifycdn.com/${encodeURIComponent(CEF_ARCHIVE)}`);
});

it("pins verified CEF standard runtime archives for all release architectures", () => {
	expect(CEF_ARCHIVE_PIN).toBe(CEF_STANDARD_ARCHIVE_PINS.macosarm64);
	expect(CEF_STANDARD_ARCHIVE_PINS).toEqual({
		macosarm64: {
			archive: "cef_binary_158.0.7+g8900448+chromium-158.0.8127.108_macosarm64.tar.bz2",
			size: 317346151,
			vendorSha1: "2f7c88edad247ca465a96e1521fd48fdeb6ba677",
			sha256: "fbece39bc7360b686d7aad21acdc9af706884e4f3c856483618b3c7485280c10",
		},
		windows64: {
			archive: "cef_binary_158.0.7+g8900448+chromium-158.0.8127.108_windows64.tar.bz2",
			size: 371287712,
			vendorSha1: "b6d85537648a55226a158301d9f9668d3fd027fc",
			sha256: "8053a019ecee15f7c0bb45bdd5d9a9b2176409fec18b47ce5679181f0ef92e53",
		},
		linux64: {
			archive: "cef_binary_158.0.7+g8900448+chromium-158.0.8127.108_linux64.tar.bz2",
			size: 709070088,
			vendorSha1: "6ef6c7d51412da014ef3d1256ec4341ac23886b5",
			sha256: "aa7b76bc8cf7f326c79ae270cc34a3c5bae480ed698f0b8e4e899e6f91a322da",
		},
	});
});

it("selects only the pinned macOS arm64, Windows x64, and Linux x64 CEF runtimes", () => {
	expect(nativeChromiumPlatformForTarget("darwin", "arm64")).toBe("macosarm64");
	expect(nativeChromiumPlatformForTarget("win32", "x64")).toBe("windows64");
	expect(nativeChromiumPlatformForTarget("linux", "x64")).toBe("linux64");
	expect(() => nativeChromiumPlatformForTarget("linux", "arm64")).toThrow(
		"Native Chromium CEF is not pinned for linux/arm64.",
	);
	expect(() => nativeChromiumPlatformForTarget("win32", "arm64")).toThrow(
		"Native Chromium CEF is not pinned for win32/arm64.",
	);
});

it("downloads pinned CEF archives over HTTP/1.1 with bounded retries and HTTPS redirects", () => {
	const url = "https://cef-builds.spotifycdn.com/cef.tar.bz2";
	const args = nativeChromiumArchiveCurlArguments({
		url,
		outputPath: "/tmp/cef.tar.bz2",
		maxTimeSeconds: 600,
		maxFileSizeBytes: 1024,
	});

	expect(args).toContain("--http1.1");
	expect(args).toContain("--retry-all-errors");
	expect(args).toContain("--retry-max-time");
	expect(args).toContain("--max-filesize");
	expect(args).toContain("--proto-redir");
	expect(args.at(-1)).toBe(url);
	expect(() => nativeChromiumArchiveCurlArguments({
		url: "http://cef-builds.spotifycdn.com/cef.tar.bz2",
		outputPath: "/tmp/cef.tar.bz2",
		maxTimeSeconds: 600,
	})).toThrow("Native Chromium archives must use HTTPS.");
	expect(() => nativeChromiumArchiveCurlArguments({
		url,
		outputPath: "/tmp/cef.tar.bz2",
		maxTimeSeconds: 3601,
	})).toThrow("Native Chromium archive timeout must be between 1 and 3600 seconds.");
});

it.skipIf(process.platform === "win32")("preserves upstream CEF file modes while extracting under restrictive umasks", () => {
	const temporary = mkdtempSync(join(tmpdir(), "kestrel-cef-mode-test-"));
	const source = join(temporary, "source");
	const staging = join(temporary, "staging");
	const archivePath = join(temporary, "fixture.tar.bz2");
	const previousUmask = process.umask(0o077);
	try {
		mkdirSync(join(source, "fixture"), { recursive: true });
		mkdirSync(staging);
		writeFileSync(join(source, "fixture", "binary"), "fixture");
		chmodSync(join(source, "fixture", "binary"), 0o755);
		execFileSync("tar", ["-cjf", archivePath, "-C", source, "fixture/binary"]);
		execFileSync("tar", nativeChromiumRuntimeTarExtractArguments({
			archivePath,
			staging,
			selectedPaths: ["fixture/binary"],
		}));
		expect(statSync(join(staging, "binary")).mode & 0o777).toBe(0o755);
	} finally {
		process.umask(previousUmask);
		rmSync(temporary, { recursive: true, force: true });
	}
});
