import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { createReadStream } from "node:fs";
import {
	access,
	mkdtemp,
	mkdir,
	readdir,
	rename,
	rm,
	stat,
	writeFile,
} from "node:fs/promises";
import { existsSync } from "node:fs";
import { dirname, join, relative, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const temporaryRoot = join(root, ".tmp");

// CEF's own maintained binary distribution is the native Chromium runtime used
// for the real host. Keep this pin and checksum explicit so a release build
// never silently follows a browser binary from PATH or an unverified mirror.
// CEF 152 introduced the maintained GCM-disable patch retained by this pin.
// It prevents background registration traffic from older builds even when the
// host requests Chromium's background-networking flags.
export const CEF_VERSION = "158.0.7+g8900448+chromium-158.0.8127.108";
export const CEF_STANDARD_ARCHIVE_PINS = Object.freeze({
	macosarm64: Object.freeze({
		archive: `cef_binary_${CEF_VERSION}_macosarm64.tar.bz2`,
		size: 317346151,
		vendorSha1: "2f7c88edad247ca465a96e1521fd48fdeb6ba677",
		sha256: "fbece39bc7360b686d7aad21acdc9af706884e4f3c856483618b3c7485280c10",
	}),
	windows64: Object.freeze({
		archive: `cef_binary_${CEF_VERSION}_windows64.tar.bz2`,
		size: 371287712,
		vendorSha1: "b6d85537648a55226a158301d9f9668d3fd027fc",
		sha256: "8053a019ecee15f7c0bb45bdd5d9a9b2176409fec18b47ce5679181f0ef92e53",
	}),
	linux64: Object.freeze({
		archive: `cef_binary_${CEF_VERSION}_linux64.tar.bz2`,
		size: 709070088,
		vendorSha1: "6ef6c7d51412da014ef3d1256ec4341ac23886b5",
		sha256: "aa7b76bc8cf7f326c79ae270cc34a3c5bae480ed698f0b8e4e899e6f91a322da",
	}),
});

const CEF_TARGETS = Object.freeze({
	"darwin:arm64": "macosarm64",
	"win32:x64": "windows64",
	"linux:x64": "linux64",
});

export function nativeChromiumPlatformForTarget(platform, arch) {
	const target = CEF_TARGETS[`${platform}:${arch}`];
	if (!target)
		throw new Error(`Native Chromium CEF is not pinned for ${platform}/${arch}.`);
	return target;
}

export function nativeChromiumArchiveCurlArguments({
	url,
	outputPath,
	maxTimeSeconds,
	maxFileSizeBytes,
}) {
	if (typeof url !== "string" || new URL(url).protocol !== "https:")
		throw new TypeError("Native Chromium archives must use HTTPS.");
	if (typeof outputPath !== "string" || !outputPath.trim())
		throw new TypeError("Native Chromium archive output path is required.");
	if (!Number.isSafeInteger(maxTimeSeconds) || maxTimeSeconds < 1 || maxTimeSeconds > 3600)
		throw new RangeError("Native Chromium archive timeout must be between 1 and 3600 seconds.");
	if (maxFileSizeBytes !== undefined &&
		(!Number.isSafeInteger(maxFileSizeBytes) || maxFileSizeBytes < 1))
		throw new RangeError("Native Chromium archive size limit must be a positive safe integer.");

	const arguments_ = [
		"--fail",
		"--silent",
		"--show-error",
		"--http1.1",
		"--location",
		"--retry",
		"5",
		"--retry-connrefused",
		"--retry-all-errors",
		"--retry-max-time",
		"300",
		"--max-time",
		String(maxTimeSeconds),
		"--proto",
		"=https",
		"--proto-redir",
		"=https",
	];
	if (maxFileSizeBytes !== undefined)
		arguments_.push("--max-filesize", String(maxFileSizeBytes));
	arguments_.push("--output", outputPath, url);
	return arguments_;
}

export const CEF_PLATFORM = "macosarm64";
export const CEF_ARCHIVE_PIN = CEF_STANDARD_ARCHIVE_PINS[CEF_PLATFORM];
export const CEF_ARCHIVE = CEF_ARCHIVE_PIN.archive;
export const CEF_SHA256 = CEF_ARCHIVE_PIN.sha256;
export const CEF_URL = `https://cef-builds.spotifycdn.com/${encodeURIComponent(
	CEF_ARCHIVE,
)}`;

function argumentValue(name) {
	const index = process.argv.indexOf(name);
	return index === -1 ? undefined : process.argv[index + 1];
}

function assertTemporaryPath(path) {
	const temporary = resolve(temporaryRoot);
	const relativePath = relative(temporary, path);
	if (
		relativePath === "" ||
		relativePath === ".." ||
		relativePath.startsWith(`..${sep}`) ||
		resolve(path) === temporary
	)
		throw new Error("Native Chromium staging must stay in a dedicated .tmp path.");
}

async function digestFile(path) {
	const sha1 = createHash("sha1");
	const sha256 = createHash("sha256");
	for await (const chunk of createReadStream(path)) {
		sha1.update(chunk);
		sha256.update(chunk);
	}
	return {
		size: (await stat(path)).size,
		vendorSha1: sha1.digest("hex"),
		sha256: sha256.digest("hex"),
	};
}

async function downloadArchive(cachePath, pin, url) {
	if (existsSync(cachePath)) {
		const cached = await digestFile(cachePath);
		if (
			cached.size === pin.size &&
			cached.vendorSha1 === pin.vendorSha1 &&
			cached.sha256 === pin.sha256
		)
			return;
		await rm(cachePath, { force: true });
	}
	const temporaryDirectory = await mkdtemp(join(dirname(cachePath), ".cef-download-"));
	const temporaryPath = join(temporaryDirectory, pin.archive);
	try {
		run("curl", nativeChromiumArchiveCurlArguments({
			url,
			outputPath: temporaryPath,
			maxTimeSeconds: 900,
			maxFileSizeBytes: pin.size,
		}));
		const downloaded = await digestFile(temporaryPath);
		if (
			downloaded.size !== pin.size ||
			downloaded.vendorSha1 !== pin.vendorSha1 ||
			downloaded.sha256 !== pin.sha256
		)
			throw new Error("Downloaded CEF runtime size or checksum did not match the official pin.");
		await rename(temporaryPath, cachePath);
	} catch (error) {
		await rm(temporaryDirectory, { recursive: true, force: true });
		throw error;
	}
	await rm(temporaryDirectory, { recursive: true, force: true });
}

function run(command, arguments_, options = {}) {
	execFileSync(command, arguments_, { cwd: root, stdio: "inherit", ...options });
}

async function assertFile(path, description) {
	try {
		await access(path);
	} catch {
		throw new Error(`CEF runtime is missing ${description}: ${path}`);
	}
}

export function nativeChromiumRuntimeTarExtractArguments({
	archivePath,
	staging,
	selectedPaths,
}) {
	return [
		"-xjpf",
		archivePath,
		"-C",
		staging,
		"--strip-components",
		"1",
		...selectedPaths,
	];
}

export async function prepareNativeChromiumRuntime({
	output,
	platform = process.platform,
	arch = process.arch,
} = {}) {
	const cefPlatform = nativeChromiumPlatformForTarget(platform, arch);
	const pin = CEF_STANDARD_ARCHIVE_PINS[cefPlatform];
	const cefUrl = `https://cef-builds.spotifycdn.com/${encodeURIComponent(pin.archive)}`;
	const destination = resolve(
		output ??
			argumentValue("--output") ??
			join(temporaryRoot, "native-chromium-runtime", cefPlatform),
	);
	assertTemporaryPath(destination);
	await mkdir(temporaryRoot, { recursive: true });
	await mkdir(dirname(destination), { recursive: true });

	const cacheDirectory = join(temporaryRoot, "native-chromium-runtime-cache");
	await mkdir(cacheDirectory, { recursive: true });
	const archivePath = join(cacheDirectory, pin.archive);
	await downloadArchive(archivePath, pin, cefUrl);

	const staging = join(
		temporaryRoot,
		`native-chromium-runtime-stage-${process.pid}-${Date.now()}`,
	);
	assertTemporaryPath(staging);
	const archiveRoot = `cef_binary_${CEF_VERSION}_${cefPlatform}`;
	try {
		await mkdir(staging, { recursive: true });
		const selectedPaths = [
			"Release",
			...(cefPlatform === "macosarm64" ? [] : ["Resources"]),
			"include",
			"libcef_dll",
			"cmake",
			"LICENSE.txt",
			...(cefPlatform === "macosarm64" ? [] : ["CMakeLists.txt", "CREDITS.html"]),
		].map((path) => `${archiveRoot}/${path}`);
		run(
			platform === "darwin" ? "/usr/bin/tar" : "tar",
			nativeChromiumRuntimeTarExtractArguments({ archivePath, staging, selectedPaths }),
		);
		if (cefPlatform !== "macosarm64") {
			for (const directory of ["Release", "Resources"]) {
				const sourceDirectory = join(staging, directory);
				for (const entry of await readdir(sourceDirectory)) {
					await rename(join(sourceDirectory, entry), join(staging, entry));
				}
				await rm(sourceDirectory, { recursive: true, force: true });
			}
		}
		const runtimeFilesByPlatform = {
			macosarm64: [
				[
					join(
						staging,
						"Release",
						"Chromium Embedded Framework.framework",
						"Chromium Embedded Framework",
					),
					"the Apple Silicon Chromium framework",
				],
			],
			linux64: [
				[join(staging, "libcef.so"), "the x64 Linux CEF shared library"],
				[join(staging, "icudtl.dat"), "the Linux ICU data"],
				[join(staging, "locales"), "the Linux CEF locales"],
			],
			windows64: [
				[join(staging, "libcef.dll"), "the x64 Windows CEF library"],
				[join(staging, "libcef.lib"), "the Windows CEF import library"],
				[join(staging, "icudtl.dat"), "the Windows ICU data"],
				[join(staging, "locales"), "the Windows CEF locales"],
			],
		};
		const runtimeFiles = runtimeFilesByPlatform[cefPlatform];
		for (const [path, description] of runtimeFiles) await assertFile(path, description);
		await assertFile(join(staging, "include", "cef_app.h"), "CEF headers");
		await assertFile(
			join(staging, "libcef_dll", "CMakeLists.txt"),
			"CEF C++ wrapper sources",
		);
		await assertFile(
			join(staging, "cmake", "cef_macros.cmake"),
			"CEF helper-bundle build metadata",
		);
		await assertFile(join(staging, "LICENSE.txt"), "CEF license");
		if (cefPlatform !== "macosarm64") {
			await assertFile(join(staging, "CMakeLists.txt"), "CEF CMake project");
			await assertFile(join(staging, "CREDITS.html"), "CEF credits");
		}
		await writeFile(
			join(staging, "archive.json"),
			`${JSON.stringify({ type: "standard", name: pin.archive, sha1: pin.vendorSha1 }, null, 2)}\n`,
		);
		await writeFile(
			join(staging, "runtime-manifest.json"),
			`${JSON.stringify(
				{
					format: 1,
					cef: {
						version: CEF_VERSION,
						platform: cefPlatform,
						archive: pin.archive,
						size: pin.size,
						vendorSha1: pin.vendorSha1,
						sha256: pin.sha256,
						source: cefUrl,
						license: "LICENSE.txt",
					},
				},
				null,
				2,
			)}\n`,
		);
		await rm(destination, { recursive: true, force: true });
		await rename(staging, destination);
		console.log(`Prepared native Chromium runtime at ${destination}.`);
	} catch (error) {
		await rm(staging, { recursive: true, force: true });
		throw error;
	}
	return destination;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
	await prepareNativeChromiumRuntime();
}
