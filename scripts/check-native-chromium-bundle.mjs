import { lstat, readdir } from "node:fs/promises";
import { join, relative, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const electronRuntimeNames = new Set([
	"electron",
	"electron.exe",
	"electron.dll",
	"electron.app",
	"electron.asar",
	"electron framework",
	"electron framework.framework",
	"libelectron.dylib",
	"libelectron.so",
]);

function isElectronRuntimeName(name) {
	const normalized = name.toLowerCase();
	return electronRuntimeNames.has(normalized) ||
		normalized === "electron helper" ||
		normalized === "electron helper.app" ||
		normalized.startsWith("electron helper (");
}

export async function assertNativeChromiumBundleElectronFree(candidate) {
	const root = resolve(candidate);
	const rootInfo = await lstat(root);
	if (!rootInfo.isDirectory() || rootInfo.isSymbolicLink()) {
		throw new Error("Native Chromium bundle must be a real application directory.");
	}
	const hostPath = join(root, "Contents", "MacOS", "Kestrel");
	const cefPath = join(root, "Contents", "Frameworks", "Chromium Embedded Framework.framework");
	const hostInfo = await lstat(hostPath).catch(() => undefined);
	const cefInfo = await lstat(cefPath).catch(() => undefined);
	if (!hostInfo?.isFile() || hostInfo.isSymbolicLink() || !cefInfo?.isDirectory() || cefInfo.isSymbolicLink()) {
		throw new Error("Native Chromium bundle must contain the Kestrel host and its CEF framework.");
	}

	const pending = [root];
	const findings = [];
	while (pending.length) {
		const directory = pending.pop();
		const entries = await readdir(directory, { withFileTypes: true });
		entries.sort((left, right) => left.name.localeCompare(right.name));
		for (const entry of entries) {
			const path = resolve(directory, entry.name);
			const relativePath = relative(root, path).split(sep).join("/");
			if (isElectronRuntimeName(entry.name)) findings.push(relativePath);
			if (entry.isDirectory() && !entry.isSymbolicLink()) pending.push(path);
		}
	}

	if (findings.length) {
		throw new Error(
			"Electron runtime files are forbidden in the native Chromium app bundle:\n" +
			findings.map(path => "- " + path).join("\n"),
		);
	}
	return { candidate: root, electronRuntimeEntries: 0 };
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
	const candidate = process.argv[2];
	if (!candidate) {
		console.error("Usage: check-native-chromium-bundle.mjs /path/to/Kestrel.app");
		process.exitCode = 2;
	} else {
		try {
			const result = await assertNativeChromiumBundleElectronFree(candidate);
			console.log("Native Chromium bundle has no Electron runtime files: " + result.candidate);
		} catch (error) {
			console.error(error instanceof Error ? error.message : String(error));
			process.exitCode = 1;
		}
	}
}
