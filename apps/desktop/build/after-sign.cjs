const { join } = require("node:path");
const { verifyAgentCoreSidecar } = require("./agent-core-sidecar.cjs");

exports.default = async function verifySignedAgentCoreSidecar(context) {
	const targetPlatform = context.electronPlatformName ?? process.platform;
	const isMacOS = targetPlatform === "darwin";
	const appPath = isMacOS
		? join(
				context.appOutDir,
				`${context.packager.appInfo.productFilename}.app`,
			)
		: context.appOutDir;
	// The app-level signature is not enough evidence for a runtime that executes
	// from resources. Verify the standalone Node runtime after packaging; macOS
	// additionally checks its signed Mach-O components and entitlements.
	verifyAgentCoreSidecar(appPath, {
		platform: targetPlatform,
		arch: process.arch,
		verifySignature: isMacOS,
	});
};
