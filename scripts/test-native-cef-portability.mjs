import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import { createReadStream } from "node:fs";
import { access, mkdir, readFile, rename, rm } from "node:fs/promises";
import { existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const cmake = process.env.CMAKE?.trim() || "cmake";
const cefVersion = "156.0.15+gcf671c0+chromium-156.0.8078.80";
const targets = {
	linux: {
		platform: "linux64",
		archive: `cef_binary_${cefVersion}_linux64_minimal.tar.bz2`,
		sha256: "6873f975bb047316680ea1839980ed5bd4c33c8cd4ce45761c94211856605388",
	},
	win32: {
		platform: "windows64",
		archive: `cef_binary_${cefVersion}_windows64_minimal.tar.bz2`,
		sha256: "371efdf09dce30569d9a0880727be79fea96ab5ba6f7be533c9332bb0790385a",
	},
};
const target = targets[process.platform];
if (!target || process.arch !== "x64")
	throw new Error("Pinned CEF portability checks support Linux x64 and Windows x64.");

const temporaryRoot = join(root, ".tmp");
const cacheRoot = join(temporaryRoot, "native-cef-portability-cache");
const outputRoot = join(temporaryRoot, `native-cef-portability-${process.pid}`);
const archivePath = join(cacheRoot, target.archive);
const cefDirectory = `cef_binary_${cefVersion}_${target.platform}_minimal`;

async function sha256(path) {
	const hash = createHash("sha256");
	for await (const chunk of createReadStream(path)) hash.update(chunk);
	return hash.digest("hex");
}

function run(command, arguments_) {
	execFileSync(command, arguments_, { cwd: root, stdio: "inherit" });
}

async function ensureArchive() {
	if (existsSync(archivePath) && (await sha256(archivePath)) !== target.sha256)
		await rm(archivePath, { force: true });
	if (!existsSync(archivePath)) {
		const downloadPath = `${archivePath}.download-${process.pid}`;
		const url = `https://cef-builds.spotifycdn.com/${encodeURIComponent(target.archive)}`;
		try {
			run("curl", [
				"--fail", "--silent", "--show-error", "--location", "--retry", "3",
				"--max-time", "600", "--proto", "=https", "--proto-redir", "=https",
				"--output", downloadPath, url,
			]);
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
	const buildRoot = join(outputRoot, "build");
	run(cmake, [
		"-S", join(root, "apps", "native-chromium-host", "tests", "cef-portability"),
		"-B", buildRoot,
		`-DCEF_ROOT=${cefRoot}`,
	]);
	run(cmake, ["--build", buildRoot, "--config", "Release", "--parallel", "2"]);
	console.log(`Pinned CEF ${cefVersion} shared app, bridge, and window delegates compile on ${process.platform} x64.`);
} finally {
	await rm(outputRoot, { recursive: true, force: true });
}
