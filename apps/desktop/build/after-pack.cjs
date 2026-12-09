const { execFileSync } = require("node:child_process");
const {
	chmodSync,
	cpSync,
	existsSync,
	mkdirSync,
	rmSync,
	copyFileSync,
	writeFileSync,
} = require("node:fs");
const { join } = require("node:path");
const { auditPackagedMacApp } = require("../../../scripts/macos-architecture-audit.cjs");
const { sidecarPaths, verifyAgentCoreSidecar } = require("./agent-core-sidecar.cjs");

exports.default = async function architectureAudit(context) {
	const targetPlatform = context.electronPlatformName ?? process.platform;
	const isMacOS = targetPlatform === "darwin";
	const appPath = isMacOS
		? join(
				context.appOutDir,
				`${context.packager.appInfo.productFilename}.app`,
			)
		: context.appOutDir;
	installAgentCoreSidecar(appPath, {
		platform: targetPlatform,
		arch: process.arch,
	});
	if (!isMacOS) return;
	installAskKestrelService(appPath);
	const configuredIdentity = context.packager?.platformSpecificBuildOptions?.identity;
	const identity =
		typeof configuredIdentity === "string"
			? configuredIdentity
			: process.env.KESTREL_MACOS_WIDGETS_IDENTITY || process.env.CSC_NAME || "-";
	// electron-builder's Arch.arm64 is 3; use the target, not the build Mac.
	if (context.arch === 3 || (context.arch === undefined && (process.env.npm_config_arch || process.arch) === "arm64")) {
		const { pathToFileURL } = require("node:url");
		const { buildNativeVaultTools } = await import(pathToFileURL(join(__dirname, "../../../scripts/build-native-vault-tools.mjs")).href);
		await buildNativeVaultTools({ macos: join(appPath, "Contents/MacOS"), identity });
	}
	execFileSync(
		process.execPath,
		[
			join(__dirname, "../../../scripts/build-macos-widgets.mjs"),
			"--app-path",
			appPath,
			"--arch",
			process.env.npm_config_arch || process.arch,
			"--identity",
			identity,
		],
		{ stdio: "inherit" },
	);
	auditPackagedMacApp(appPath);
	copyDatabaseMigrations(appPath);

	const lsregister =
		"/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister";
	const noindexFile = join(context.outDir, ".metadata_never_index");
	if (!existsSync(noindexFile)) {
		try {
			writeFileSync(noindexFile, "");
		} catch {
			/* Best effort Spotlight indexing exclusion */
		}
	}
	if (existsSync(lsregister)) {
		try {
			execFileSync(lsregister, ["-u", appPath], { stdio: "ignore" });
		} catch {
			/* Best effort LaunchServices unregister */
		}
	}
};

function installAgentCoreSidecar(appPath, runtimeTarget) {
	const source = join(__dirname, "../../../.tmp/agent-core-sidecar");
	const destination = sidecarPaths(appPath, runtimeTarget).root;
	if (!existsSync(source))
		throw new Error(
			"Standalone Agent Core sidecar is missing. Run scripts/prepare-agent-core-sidecar.mjs before packaging.",
		);
	rmSync(destination, { recursive: true, force: true });
	cpSync(source, destination, { recursive: true, dereference: true });
	verifyAgentCoreSidecar(appPath, runtimeTarget);
}

function copyDatabaseMigrations(appPath) {
	const source = join(__dirname, "../../../packages/database/migrations");
	const target = join(appPath, "Contents", "Resources", "database-migrations");
	if (!existsSync(join(source, "001_initial.sql")))
		throw new Error("Canonical database migrations are missing from the repository.");
	mkdirSync(target, { recursive: true });
	cpSync(source, target, { recursive: true });
}

function installAskKestrelService(appPath) {
	const serviceSource = join(__dirname, "macos", "AskKestrelService");
	const serviceRoot = join(
		appPath,
		"Contents",
		"Resources",
		"Ask Kestrel.app",
	);
	const executablePath = join(serviceRoot, "Contents", "MacOS", "Ask Kestrel");
	const infoPath = join(serviceSource, "Info.plist");
	const swiftSource = join(serviceSource, "main.swift");
	if (!existsSync(infoPath) || !existsSync(swiftSource))
		throw new Error("Ask Kestrel macOS Service sources are missing.");
	const swiftc = "/usr/bin/swiftc";
	if (!existsSync(swiftc))
		throw new Error(
			"swiftc is required to package the native Ask Kestrel macOS Service.",
		);
	rmSync(serviceRoot, { recursive: true, force: true });
	mkdirSync(join(serviceRoot, "Contents", "MacOS"), { recursive: true });
	mkdirSync(join(serviceRoot, "Contents", "Resources"), { recursive: true });
	copyFileSync(infoPath, join(serviceRoot, "Contents", "Info.plist"));
	execFileSync(
		swiftc,
		[
			"-O",
			"-target",
			"arm64-apple-macos13.0",
			"-framework",
			"AppKit",
			"-o",
			executablePath,
			swiftSource,
		],
		{ stdio: "inherit" },
	);
	chmodSync(executablePath, 0o755);
}
