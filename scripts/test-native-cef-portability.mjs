import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import { createReadStream } from "node:fs";
import { access, mkdir, readFile, rename, rm } from "node:fs/promises";
import { existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { nativeChromiumArchiveCurlArguments } from "./prepare-native-chromium-runtime.mjs";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const cmake = process.env.CMAKE?.trim() || "cmake";
const cargo = process.env.CARGO?.trim() || "cargo";
const cefVersion = "158.0.7+g8900448+chromium-158.0.8127.108";
const rustStaticLibraries = [
	["native-host-entry", "kestrel_native_host_entry", "KESTREL_RUST_HOST_ENTRY"],
	["external-url-policy", "kestrel_native_external_url_policy", "KESTREL_RUST_EXTERNAL_URL_POLICY"],
	["chromium-startup-policy", "kestrel_native_chromium_startup_policy", "KESTREL_RUST_CHROMIUM_STARTUP_POLICY"],
	["chromium-cef-lifecycle", "kestrel_native_chromium_cef_lifecycle", "KESTREL_RUST_CEF_LIFECYCLE"],
	["profile-reservation", "kestrel_native_profile_reservation", "KESTREL_RUST_PROFILE_RESERVATION"],
	["bridge-policy", "kestrel_native_bridge_policy", "KESTREL_RUST_BRIDGE_POLICY"],
];
const targets = {
	linux: {
		platform: "linux64",
		archive: `cef_binary_${cefVersion}_linux64_minimal.tar.bz2`,
		sha256: "c3000d1c405d083ecc8607908a1c211a1ea069c208a129de32d1fdf462381085",
	},
	win32: {
		platform: "windows64",
		archive: `cef_binary_${cefVersion}_windows64_minimal.tar.bz2`,
		sha256: "023833365c59078555fc083642083dfdd047213bc91f2fbf54074089bfc3e9af",
	},
};
const target = targets[process.platform];
if (!target || process.arch !== "x64")
	throw new Error("Pinned CEF portability checks support Linux x64 and Windows x64.");

const temporaryRoot = join(root, ".tmp");
const cacheRoot = join(temporaryRoot, "native-cef-portability-cache");
const outputRoot = join(temporaryRoot, `native-cef-portability-${process.pid}`);
const rustTargetRoot = join(temporaryRoot, "native-cef-portability-rust-target");
const archivePath = join(cacheRoot, target.archive);
const cefDirectory = `cef_binary_${cefVersion}_${target.platform}_minimal`;

async function sha256(path) {
	const hash = createHash("sha256");
	for await (const chunk of createReadStream(path)) hash.update(chunk);
	return hash.digest("hex");
}

function run(command, arguments_, options = {}) {
	execFileSync(command, arguments_, { cwd: root, stdio: "inherit", ...options });
}

function rustStaticLibraryPath(library) {
	const extension = process.platform === "win32" ? ".lib" : ".a";
	const prefix = process.platform === "win32" ? "" : "lib";
	return join(rustTargetRoot, "release", `${prefix}${library}${extension}`);
}

async function ensureArchive() {
	if (existsSync(archivePath) && (await sha256(archivePath)) !== target.sha256)
		await rm(archivePath, { force: true });
	if (!existsSync(archivePath)) {
		const downloadPath = `${archivePath}.download-${process.pid}`;
		const url = `https://cef-builds.spotifycdn.com/${encodeURIComponent(target.archive)}`;
		try {
			run("curl", nativeChromiumArchiveCurlArguments({
				url,
				outputPath: downloadPath,
				maxTimeSeconds: 600,
			}));
			assert.equal(await sha256(downloadPath), target.sha256,
				"Pinned CEF distribution checksum did not match.");
			await rename(downloadPath, archivePath);
		} catch (error) {
			await rm(downloadPath, { force: true });
			throw error;
		}
	}
	assert.equal(await sha256(archivePath), target.sha256,
		"Cached pinned CEF distribution checksum did not match.");
}

await mkdir(cacheRoot, { recursive: true });
await ensureArchive();
await mkdir(outputRoot, { recursive: true });

try {
	run("tar", [
		"-xjf", archivePath, "-C", outputRoot,
		cefDirectory + "/include",
		cefDirectory + "/libcef_dll",
	]);
	const cefRoot = join(outputRoot, cefDirectory);
	const versionHeader = await readFile(join(cefRoot, "include", "cef_version.h"), "utf8");
	assert.ok(versionHeader.includes("#define CEF_VERSION \"" + cefVersion + "\""),
		"Extracted CEF headers did not match the pinned version.");
	await access(join(cefRoot, "include", "cef_app.h"));
	const cargoArguments = [];
	for (const [crate, library, variable] of rustStaticLibraries) {
		run(cargo, [
			"build", "--locked", "--release", "--manifest-path",
			join(root, "apps", "native-chromium-host", "rust", crate, "Cargo.toml"),
		], { env: { ...process.env, CARGO_TARGET_DIR: rustTargetRoot } });
		const libraryPath = rustStaticLibraryPath(library);
		await access(libraryPath);
		cargoArguments.push(`-D${variable}=${libraryPath}`);
	}
	const buildRoot = join(outputRoot, "build");
	run(cmake, [
		"-S", join(root, "apps", "native-chromium-host", "tests", "cef-portability"),
		"-B", buildRoot,
		`-DCEF_ROOT=${cefRoot}`,
		...cargoArguments,
	]);
	run(cmake, ["--build", buildRoot, "--config", "Release", "--parallel", "2"]);
	run("ctest", ["--test-dir", buildRoot, "-C", "Release", "--output-on-failure"]);
	console.log(`Pinned CEF ${cefVersion} shared app, helper, and window delegates compile, and the Rust/C++ host-entry link probe passes on ${process.platform} x64.`);
} finally {
	await rm(outputRoot, { recursive: true, force: true });
}
