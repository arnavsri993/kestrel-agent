import assert from "node:assert/strict";
import test from "node:test";
import {
	nativeChromiumWrapperCMakeArguments,
	nativeChromiumWrapperTarget,
} from "./build-native-chromium-wrapper.mjs";

test("selects the pinned wrapper artifact for each supported native target", () => {
	assert.deepEqual(nativeChromiumWrapperTarget({ platform: "darwin", arch: "arm64" }), {
		cefPlatform: "macosarm64",
		archive: "libcef_dll_wrapper.a",
		outputDirectory: "Release",
		compiler: "apple-clang-cxx20",
	});
	assert.deepEqual(nativeChromiumWrapperTarget({ platform: "win32", arch: "x64" }), {
		cefPlatform: "windows64",
		archive: "libcef_dll_wrapper.lib",
		outputDirectory: "",
		compiler: "cef-cmake-msvc-release",
	});
	assert.deepEqual(nativeChromiumWrapperTarget({ platform: "linux", arch: "x64" }), {
		cefPlatform: "linux64",
		archive: "libcef_dll_wrapper.a",
		outputDirectory: "",
		compiler: "cef-cmake-cxx20-release",
	});
});

test("configures the official CEF CMake project for x64 Windows and Linux", () => {
	for (const platform of ["win32", "linux"]) {
		assert.deepEqual(
			nativeChromiumWrapperCMakeArguments({
				platform,
				runtimePath: "/tmp/cef",
				buildRoot: "/tmp/build",
			}),
			[
				"-S", "/tmp/cef",
				"-B", "/tmp/build",
				"-DCMAKE_BUILD_TYPE=Release",
				"-DPROJECT_ARCH=x86_64",
			],
		);
	}
});

test("keeps the direct Apple toolchain path and rejects unsupported targets", () => {
	assert.throws(
		() => nativeChromiumWrapperCMakeArguments({
			platform: "darwin",
			runtimePath: "/tmp/cef",
			buildRoot: "/tmp/build",
		}),
		/macOS wrapper uses the pinned Apple toolchain/,
	);
	assert.throws(
		() => nativeChromiumWrapperTarget({ platform: "linux", arch: "arm64" }),
		/not pinned/,
	);
});
