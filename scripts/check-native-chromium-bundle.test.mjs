import { mkdtemp, mkdir, rm, writeFile, symlink } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, expect, it } from "vitest";
import { assertNativeChromiumBundleElectronFree } from "./check-native-chromium-bundle.mjs";

const fixtures = [];

async function createBundle() {
	const root = await mkdtemp(join(tmpdir(), "kestrel-native-bundle-"));
	fixtures.push(root);
	await mkdir(join(root, "Contents", "MacOS"), { recursive: true });
	await mkdir(join(root, "Contents", "Frameworks", "Chromium Embedded Framework.framework"), { recursive: true });
	await writeFile(join(root, "Contents", "MacOS", "Kestrel"), "native host");
	await writeFile(
		join(root, "Contents", "Frameworks", "Chromium Embedded Framework.framework", "Chromium Embedded Framework"),
		"CEF runtime",
	);
	return root;
}

afterEach(async () => {
	await Promise.all(fixtures.splice(0).map(path => rm(path, { recursive: true, force: true })));
});

it("accepts the CEF native host bundle and reports no Electron runtime", async () => {
	const bundle = await createBundle();
	await expect(assertNativeChromiumBundleElectronFree(bundle)).resolves.toMatchObject({
		candidate: bundle,
		electronRuntimeEntries: 0,
	});
});

it.each([
	["Electron Framework.framework", "Contents/Frameworks"],
	["Electron Helper (Renderer).app", "Contents/Frameworks"],
	["Electron Helper (GPU)", "Contents/MacOS"],
	["Electron.app", "Contents/Frameworks"],
	["electron.exe", "Contents/MacOS"],
	["electron.dll", "Contents/MacOS"],
	["libelectron.dylib", "Contents/Frameworks"],
	["libelectron.so", "Contents/Resources"],
	["electron.asar", "Contents/Resources"],
])("rejects Electron runtime entry %s", async (name, parent) => {
	const bundle = await createBundle();
	const path = join(bundle, parent, name);
	await mkdir(join(bundle, parent), { recursive: true });
	await writeFile(path, "Electron runtime");
	await expect(assertNativeChromiumBundleElectronFree(bundle)).rejects.toThrow(name);
});

it("rejects a symlink as the app root", async () => {
	const bundle = await createBundle();
	const alias = join(tmpdir(), "kestrel-native-bundle-alias-" + process.pid);
	fixtures.push(alias);
	await rm(alias, { force: true });
	await symlink(bundle, alias);
	await expect(assertNativeChromiumBundleElectronFree(alias)).rejects.toThrow("real application directory");
});
