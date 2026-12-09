const { execFileSync, spawnSync } = require("node:child_process");
const {
	existsSync,
	lstatSync,
	readdirSync,
	readFileSync,
	statSync,
} = require("node:fs");
const { join, relative } = require("node:path");

// This runtime is intentionally an upstream Node distribution rather than the
// Electron executable in NODE_MODE. The latter would retain Electron in the
// production Agent Core process boundary.
const NODE_RUNTIME_VERSION = "22.23.2";

const NODE_RUNTIME_TARGETS = Object.freeze({
	"darwin-arm64": Object.freeze({
		archive: `node-v${NODE_RUNTIME_VERSION}-darwin-arm64.tar.gz`,
		sha256: "61130f394c1630d211dd50aecc4353d379480f36d3ac913cd85dbba1aed585c6",
		packageDirectory: `node-v${NODE_RUNTIME_VERSION}-darwin-arm64`,
		executablePath: "bin/node",
		executableName: "node",
		prebuild: "darwin-arm64.node",
		archiveFormat: "tar.gz",
	}),
	"win32-x64": Object.freeze({
		archive: `node-v${NODE_RUNTIME_VERSION}-win-x64.zip`,
		sha256: "1177b4137ba5adaa56354ae40f1080c7450e8ae09cecb47da459d1c52ac99f97",
		packageDirectory: `node-v${NODE_RUNTIME_VERSION}-win-x64`,
		executablePath: "node.exe",
		executableName: "node.exe",
		prebuild: "win32-x64.node",
		archiveFormat: "zip",
	}),
	"linux-x64": Object.freeze({
		archive: `node-v${NODE_RUNTIME_VERSION}-linux-x64.tar.xz`,
		sha256: "d60acfe00a2932254bb0ad20e01b0d74397a0875595de719654b214f4b03f307",
		packageDirectory: `node-v${NODE_RUNTIME_VERSION}-linux-x64`,
		executablePath: "bin/node",
		executableName: "node",
		prebuild: "linux-x64.node",
		archiveFormat: "tar.xz",
	}),
});

function nodeRuntimeForTarget(targetPlatform = process.platform, targetArch = process.arch) {
	const target = `${targetPlatform}-${targetArch}`;
	const pin = NODE_RUNTIME_TARGETS[target];
	if (!pin)
		throw new Error(`Agent Core sidecar does not support target ${target}.`);
	return {
		...pin,
		version: NODE_RUNTIME_VERSION,
		platform: targetPlatform,
		arch: targetArch,
		target,
		url: `https://nodejs.org/dist/v${NODE_RUNTIME_VERSION}/${pin.archive}`,
	};
}

const DEFAULT_NODE_RUNTIME = nodeRuntimeForTarget();
const NODE_RUNTIME_ARCHIVE = DEFAULT_NODE_RUNTIME.archive;
const NODE_RUNTIME_SHA256 = DEFAULT_NODE_RUNTIME.sha256;
const NODE_RUNTIME_URL = DEFAULT_NODE_RUNTIME.url;

function sidecarRoot(appPath, targetPlatform = process.platform) {
	const resources = targetPlatform === "darwin"
		? join(appPath, "Contents", "Resources")
		: join(appPath, "resources");
	return join(resources, "agent-core");
}

function sidecarPaths(appPath, target = {}) {
	const runtime = nodeRuntimeForTarget(target.platform, target.arch);
	const root = sidecarRoot(appPath, runtime.platform);
	return {
		root,
		node: join(root, "node", "bin", runtime.executableName),
		entry: join(root, "service", "index.js"),
		manifest: join(root, "runtime-manifest.json"),
		license: join(root, "NODE_LICENSE"),
	};
}

function assertRegularFile(path, label) {
	if (!existsSync(path) || !statSync(path).isFile())
		throw new Error(`Agent Core sidecar ${label} is missing: ${path}`);
}

function assertNoSymlinks(root) {
	const visit = (path) => {
		const metadata = lstatSync(path);
		if (metadata.isSymbolicLink())
			throw new Error(`Agent Core sidecar must not contain symlinks: ${path}`);
		if (!metadata.isDirectory()) return;
		for (const name of readdirSync(path)) visit(join(path, name));
	};
	visit(root);
}

function runtimeInfo(nodePath) {
	const output = execFileSync(
		nodePath,
		[
			"-p",
			"JSON.stringify({ node: process.versions.node, electron: process.versions.electron ?? null, arch: process.arch, platform: process.platform })",
		],
		{ encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] },
	).trim();
	try {
		return JSON.parse(output);
	} catch {
		throw new Error(`Agent Core sidecar Node returned invalid runtime data: ${output}`);
	}
}

function assertRuntimeInfo(info, target = {}) {
	const runtime = nodeRuntimeForTarget(target.platform, target.arch);
	if (info.node !== runtime.version)
		throw new Error(
			`Agent Core sidecar Node is ${info.node}; expected ${runtime.version}.`,
		);
	if (info.electron !== null)
		throw new Error("Agent Core sidecar must not report an Electron runtime.");
	if (info.arch !== runtime.arch || info.platform !== runtime.platform)
		throw new Error(
			`Agent Core sidecar must run as ${runtime.target}; received ${info.platform}-${info.arch}.`,
		);
	return info;
}

function assertStandaloneNode(nodePath, target = {}) {
	const info = runtimeInfo(nodePath);
	return assertRuntimeInfo(info, target);
}

function assertManifest(manifestPath, target = {}) {
	const runtime = nodeRuntimeForTarget(target.platform, target.arch);
	let manifest;
	try {
		manifest = JSON.parse(readFileSync(manifestPath, "utf8"));
	} catch (error) {
		throw new Error(
			`Agent Core sidecar manifest is unreadable: ${
				error instanceof Error ? error.message : "unknown error"
			}`,
		);
	}
	if (
		manifest.node?.version !== runtime.version ||
		manifest.node?.target !== runtime.target ||
		manifest.node?.archive !== runtime.archive ||
		manifest.node?.sha256 !== runtime.sha256 ||
		manifest.node?.source !== runtime.url
	)
		throw new Error("Agent Core sidecar manifest does not match the pinned Node runtime.");
	return manifest;
}

function relativeToSidecar(appPath, path, targetPlatform = process.platform) {
	return relative(sidecarRoot(appPath, targetPlatform), path).split("\\").join("/");
}

function collectMachOBinaries(root) {
	const binaries = [];
	const visit = (path) => {
		const metadata = lstatSync(path);
		if (metadata.isDirectory()) {
			for (const name of readdirSync(path).sort()) visit(join(path, name));
			return;
		}
		if (
			!metadata.isFile() ||
			!(metadata.mode & 0o111 || path.endsWith(".node") || path.endsWith(".dylib"))
		)
			return;
		try {
			execFileSync("/usr/bin/lipo", ["-info", path], {
			stdio: ["ignore", "ignore", "ignore"],
		});
			binaries.push(path);
		} catch {
			// Executable JavaScript and shell helper files are not code-signed Mach-O.
		}
	};
	visit(root);
	return binaries;
}

function assertNodeEntitlements(nodePath) {
	const result = spawnSync(
		"/usr/bin/codesign",
		["-d", "--entitlements", "-", nodePath],
		{ encoding: "utf8" },
	);
	if (result.status !== 0)
		throw new Error(
			`Could not inspect Agent Core sidecar Node entitlements: ${(result.stderr ?? "").trim()}`,
		);
	const output = `${result.stdout ?? ""}${result.stderr ?? ""}`;
	for (const entitlement of [
		"com.apple.security.cs.allow-jit",
		"com.apple.security.cs.allow-unsigned-executable-memory",
		"com.apple.security.cs.disable-library-validation",
	]) {
		if (!output.includes(entitlement))
			throw new Error(
				`Agent Core sidecar Node is missing required entitlement ${entitlement}.`,
			);
	}
}

function verifyAgentCoreSidecar(appPath, {
	verifySignature = false,
	platform: targetPlatform,
	arch: targetArch,
} = {}) {
	const target = { platform: targetPlatform, arch: targetArch };
	const runtime = nodeRuntimeForTarget(target.platform, target.arch);
	const paths = sidecarPaths(appPath, target);
	if (!existsSync(paths.root))
		throw new Error(`Packaged Agent Core sidecar is missing: ${paths.root}`);
	assertNoSymlinks(paths.root);
	assertRegularFile(paths.node, "Node executable");
	assertRegularFile(paths.entry, "service entry");
	assertRegularFile(paths.manifest, "runtime manifest");
	assertRegularFile(paths.license, "Node license");
	const manifest = assertManifest(paths.manifest, target);
	const info = assertStandaloneNode(paths.node, target);
	if (verifySignature) {
		if (runtime.platform !== "darwin")
			throw new Error("Agent Core sidecar code-sign verification is only supported on macOS.");
		for (const path of collectMachOBinaries(paths.root)) {
			execFileSync("/usr/bin/codesign", ["--verify", "--strict", "--verbose=2", path], {
				stdio: "inherit",
			});
		}
		assertNodeEntitlements(paths.node);
	}
	return {
		root: paths.root,
		node: relativeToSidecar(appPath, paths.node, runtime.platform),
		entry: relativeToSidecar(appPath, paths.entry, runtime.platform),
		manifest,
		info,
	};
}

module.exports = {
	NODE_RUNTIME_ARCHIVE,
	NODE_RUNTIME_SHA256,
	NODE_RUNTIME_TARGETS,
	NODE_RUNTIME_URL,
	NODE_RUNTIME_VERSION,
	assertNoSymlinks,
	assertRuntimeInfo,
	assertStandaloneNode,
	collectMachOBinaries,
	nodeRuntimeForTarget,
	sidecarPaths,
	verifyAgentCoreSidecar,
};
