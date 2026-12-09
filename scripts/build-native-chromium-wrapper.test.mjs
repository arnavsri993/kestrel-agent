import { describe, expect, it } from "vitest";
import {
	nativeChromiumWrapperCMakeArguments,
	nativeChromiumWrapperTarget,
} from "./build-native-chromium-wrapper.mjs";

describe("native CEF wrapper build plan", () => {
	it("selects the pinned wrapper artifact for each supported native target", () => {
		expect(nativeChromiumWrapperTarget({ platform: "darwin", arch: "arm64" })).toEqual({
			cefPlatform: "macosarm64",
			archive: "libcef_dll_wrapper.a",
			outputDirectory: "Release",
			compiler: "apple-clang-cxx20",
		});
		expect(nativeChromiumWrapperTarget({ platform: "win32", arch: "x64" })).toEqual({
			cefPlatform: "windows64",
			archive: "libcef_dll_wrapper.lib",
			outputDirectory: "",
			compiler: "cef-cmake-msvc-release",
		});
		expect(nativeChromiumWrapperTarget({ platform: "linux", arch: "x64" })).toEqual({
			cefPlatform: "linux64",
			archive: "libcef_dll_wrapper.a",
			outputDirectory: "",
			compiler: "cef-cmake-cxx20-release",
		});
	});

	it("configures the official CEF CMake project for x64 Windows and Linux", () => {
		for (const platform of ["win32", "linux"]) {
			expect(
				nativeChromiumWrapperCMakeArguments({
					platform,
					runtimePath: "/tmp/cef",
					buildRoot: "/tmp/build",
				}),
			).toEqual([
				"-S", "/tmp/cef",
				"-B", "/tmp/build",
				"-DCMAKE_BUILD_TYPE=Release",
				"-DPROJECT_ARCH=x86_64",
			]);
		}
	});

	it("keeps the direct Apple toolchain path and rejects unsupported targets", () => {
		expect(() => nativeChromiumWrapperCMakeArguments({
			platform: "darwin",
			runtimePath: "/tmp/cef",
			buildRoot: "/tmp/build",
		})).toThrow(/macOS wrapper uses the pinned Apple toolchain/);
		expect(() => nativeChromiumWrapperTarget({ platform: "linux", arch: "arm64" })).toThrow(/not pinned/);
	});
});
