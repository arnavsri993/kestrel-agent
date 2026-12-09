import { execFile, execFileSync } from "node:child_process";
import { cpus } from "node:os";
import { access, copyFile, mkdir, readdir, readFile, rm, writeFile } from "node:fs/promises";
import { dirname, join, relative, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";
import {
	CEF_VERSION,
	nativeChromiumPlatformForTarget,
	prepareNativeChromiumRuntime,
} from "./prepare-native-chromium-runtime.mjs";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const temporaryRoot = join(root, ".tmp");
const compiler = "/Library/Developer/CommandLineTools/usr/bin/clang++";

function assertTemporaryPath(path) {
	const temporary = resolve(temporaryRoot);
	const relativePath = relative(temporary, path);
	if (
		relativePath === "" ||
		relativePath === ".." ||
		relativePath.startsWith(`..${sep}`) ||
		resolve(path) === temporary
	)
		throw new Error("Native Chromium wrapper output must stay in a dedicated .tmp path.");
}

function run(command, arguments_, options = {}) {
	return new Promise((resolvePromise, rejectPromise) => {
		const child = execFile(command, arguments_, { cwd: root, ...options }, (error) => {
			if (error) rejectPromise(error);
			else resolvePromise();
		});
		child.stdout?.pipe(process.stdout);
		child.stderr?.pipe(process.stderr);
	});
}

async function sourceFiles(directory) {
	const entries = await readdir(directory, { withFileTypes: true });
	const files = await Promise.all(
		entries.map(async (entry) => {
			const path = join(directory, entry.name);
			if (entry.isDirectory()) return sourceFiles(path);
			return entry.isFile() && /\.(cc|mm)$/.test(entry.name) ? [path] : [];
		}),
	);
	return files.flat().sort();
}

async function exists(path) {
	try {
		await access(path);
		return true;
	} catch {
		return false;
	}
}

function wrapperManifest({ sourcePaths }) {
	const target = nativeChromiumWrapperTarget({ platform: process.platform, arch: process.arch });
	return {
		format: 1,
		cef: { version: CEF_VERSION, platform: target.cefPlatform },
		wrapper: {
			compiler: target.compiler,
			...(target.cefPlatform === "macosarm64" ? { minMacOS: "13.0" } : {}),
			sourcePaths: sourcePaths.map((path) => path.replaceAll("\\", "/")),
		},
	};
}

export function nativeChromiumWrapperTarget({ platform, arch }) {
	const cefPlatform = nativeChromiumPlatformForTarget(platform, arch);
	if (cefPlatform === "macosarm64")
		return {
			cefPlatform,
			archive: "libcef_dll_wrapper.a",
			outputDirectory: "Release",
			compiler: "apple-clang-cxx20",
		};
	if (cefPlatform === "windows64")
		return {
			cefPlatform,
			archive: "libcef_dll_wrapper.lib",
			outputDirectory: "",
			compiler: "cef-cmake-msvc-release",
		};
	return {
		cefPlatform,
		archive: "libcef_dll_wrapper.a",
		outputDirectory: "",
		compiler: "cef-cmake-cxx20-release",
	};
}

export function nativeChromiumWrapperCMakeArguments({ platform, runtimePath, buildRoot }) {
	if (platform === "darwin") throw new Error("The macOS wrapper uses the pinned Apple toolchain directly.");
	if (platform !== "linux" && platform !== "win32")
		throw new Error(`CEF wrapper CMake is unsupported on ${platform}.`);
	return [
		"-S", runtimePath,
		"-B", buildRoot,
		"-DCMAKE_BUILD_TYPE=Release",
		"-DPROJECT_ARCH=x86_64",
	];
}

async function findBuiltWrapper(buildRoot, archiveName) {
	const pending = [buildRoot];
	const matches = [];
	while (pending.length) {
		const directory = pending.pop();
		for (const entry of await readdir(directory, { withFileTypes: true })) {
			const path = join(directory, entry.name);
			if (entry.isDirectory()) pending.push(path);
			else if (entry.isFile() && entry.name === archiveName) matches.push(path);
		}
	}
	const releaseMatches = matches.filter((path) => /(?:^|[\\/])Release(?:[\\/]|$)/.test(path));
	const selected = releaseMatches.length ? releaseMatches : matches;
	if (selected.length !== 1)
		throw new Error(`Expected one CEF ${archiveName} output from the Release wrapper build; found ${selected.length}.`);
	return selected[0];
}

export async function buildNativeChromiumWrapper({ runtime } = {}) {
	const target = nativeChromiumWrapperTarget({ platform: process.platform, arch: process.arch });
	if (target.cefPlatform === "macosarm64" && !(await exists(compiler)))
		throw new Error("clang++ is required to build the CEF C++ wrapper.");

	const runtimePath = resolve(runtime ?? (await prepareNativeChromiumRuntime()));
	assertTemporaryPath(runtimePath);
	const sourceRoot = join(runtimePath, "libcef_dll");
	const archive = join(runtimePath, target.outputDirectory, target.archive);
	const manifestPath = join(runtimePath, target.outputDirectory, "libcef_dll_wrapper.manifest.json");

	const sources = await sourceFiles(sourceRoot);
	if (sources.length < 100)
		throw new Error(`CEF C++ wrapper source set was incomplete (${sources.length} files).`);
	const relativeSources = sources.map((path) => relative(runtimePath, path));
	const expectedManifest = wrapperManifest({ sourcePaths: relativeSources });
	if ((await exists(archive)) && (await exists(manifestPath))) {
		try {
			const existingManifest = JSON.parse(await readFile(manifestPath, "utf8"));
			if (JSON.stringify(existingManifest) === JSON.stringify(expectedManifest)) return archive;
		} catch {
			// Rebuild an incomplete or hand-modified staging artifact.
		}
	}

	const buildRoot = join(runtimePath, "build-libcef-dll-wrapper");
	await rm(buildRoot, { recursive: true, force: true });
	try {
		if (target.cefPlatform === "macosarm64") {
			const sdkPath = execFileSync("/usr/bin/xcrun", ["--show-sdk-path"], {
				encoding: "utf8",
			}).trim();
			if (!sdkPath) throw new Error("A macOS SDK is required to build the CEF C++ wrapper.");
			await mkdir(buildRoot, { recursive: true });
			const objectPaths = sources.map((source) =>
				join(buildRoot, `${relative(sourceRoot, source).replaceAll(sep, "__")}.o`),
			);
			const flags = [
				"-std=c++20", "-stdlib=libc++", "-fno-exceptions", "-fno-rtti",
				"-fno-threadsafe-statics", "-fobjc-call-cxx-cdtors", "-fno-strict-aliasing",
				"-fstack-protector", "-funwind-tables", "-fvisibility=hidden",
				"-fvisibility-inlines-hidden", "-Wall", "-Werror", "-Wextra",
				"-Wendif-labels", "-Wnewline-eof", "-Wno-missing-field-initializers",
				"-Wno-unused-parameter", "-Wno-narrowing", "-Wno-undefined-var-template",
				"-Wsign-compare", "-O3", "-arch", "arm64", "-mmacosx-version-min=13.0",
				"-isysroot", sdkPath, "-D__STDC_CONSTANT_MACROS", "-D__STDC_FORMAT_MACROS",
				"-DNDEBUG", "-DWRAPPING_CEF_SHARED", "-I", runtimePath,
			];
			let next = 0;
			const workers = Array.from({ length: Math.min(6, cpus().length, sources.length) }, async () => {
				while (next < sources.length) {
					const index = next++;
					await run(compiler, [...flags, "-c", sources[index], "-o", objectPaths[index]]);
				}
			});
			await Promise.all(workers);
			execFileSync("/usr/bin/libtool", ["-static", "-o", archive, ...objectPaths], {
				cwd: root,
				stdio: "inherit",
			});
			execFileSync("/usr/bin/ranlib", [archive], { cwd: root, stdio: "inherit" });
			execFileSync("/usr/bin/lipo", [archive, "-verify_arch", "arm64"], {
				cwd: root,
				stdio: "inherit",
			});
		} else {
			await run(process.env.CMAKE?.trim() || "cmake", nativeChromiumWrapperCMakeArguments({
				platform: process.platform,
				runtimePath,
				buildRoot,
			}));
			await run(process.env.CMAKE?.trim() || "cmake", [
				"--build", buildRoot, "--config", "Release", "--target", "libcef_dll_wrapper",
				"--parallel", String(Math.max(2, Math.min(6, cpus().length))),
			]);
			const builtArchive = await findBuiltWrapper(buildRoot, target.archive);
			await copyFile(builtArchive, archive);
		}
		await writeFile(manifestPath, `${JSON.stringify(expectedManifest, null, "\t")}\n`);
	} finally {
		await rm(buildRoot, { recursive: true, force: true });
	}
	return archive;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
	const runtime = process.env.KESTREL_NATIVE_CEF_RUNTIME?.trim() || undefined;
	const archive = await buildNativeChromiumWrapper({ runtime });
	console.log(`Built the ${process.platform}/${process.arch} CEF C++ wrapper at ${archive}.`);
}
