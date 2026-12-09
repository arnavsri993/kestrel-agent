import { describe, expect, it } from "vitest";
import { join } from "node:path";
import sidecar from "../apps/desktop/build/agent-core-sidecar.cjs";

describe("Agent Core sidecar platform targets", () => {
	it.each([
		[
			"darwin",
			"arm64",
			"node-v22.23.2-darwin-arm64.tar.gz",
			"61130f394c1630d211dd50aecc4353d379480f36d3ac913cd85dbba1aed585c6",
			"darwin-arm64.node",
			"node",
		],
		[
			"win32",
			"x64",
			"node-v22.23.2-win-x64.zip",
			"1177b4137ba5adaa56354ae40f1080c7450e8ae09cecb47da459d1c52ac99f97",
			"win32-x64.node",
			"node.exe",
		],
		[
			"linux",
			"x64",
			"node-v22.23.2-linux-x64.tar.xz",
			"d60acfe00a2932254bb0ad20e01b0d74397a0875595de719654b214f4b03f307",
			"linux-x64.node",
			"node",
		],
	])("pins the %s/%s runtime and native SQLite prebuild", (platform, arch, archive, sha256, prebuild, executable) => {
		const runtime = sidecar.nodeRuntimeForTarget(platform, arch);
		expect(runtime).toMatchObject({
			target: `${platform}-${arch}`,
			archive,
			sha256,
			prebuild,
			executableName: executable,
			url: `https://nodejs.org/dist/v22.23.2/${archive}`,
		});
	});

	it("uses each platform's app resource layout and executable name", () => {
		expect(sidecar.sidecarPaths("/Apps/Kestrel.app", { platform: "darwin", arch: "arm64" })).toMatchObject({
			root: join("/Apps/Kestrel.app", "Contents", "Resources", "agent-core"),
			node: join("/Apps/Kestrel.app", "Contents", "Resources", "agent-core", "node", "bin", "node"),
		});
		expect(sidecar.sidecarPaths("C:/Apps/Kestrel", { platform: "win32", arch: "x64" })).toMatchObject({
			root: join("C:/Apps/Kestrel", "resources", "agent-core"),
			node: join("C:/Apps/Kestrel", "resources", "agent-core", "node", "bin", "node.exe"),
		});
		expect(sidecar.sidecarPaths("/opt/Kestrel", { platform: "linux", arch: "x64" })).toMatchObject({
			root: join("/opt/Kestrel", "resources", "agent-core"),
			node: join("/opt/Kestrel", "resources", "agent-core", "node", "bin", "node"),
		});
	});

	it("rejects unsupported targets and mismatched runtime identities", () => {
		expect(() => sidecar.nodeRuntimeForTarget("darwin", "x64")).toThrow("does not support target");
		expect(() => sidecar.nodeRuntimeForTarget("linux", "arm64")).toThrow("does not support target");
		expect(() => sidecar.assertRuntimeInfo({
			node: "22.23.2",
			electron: null,
			arch: "x64",
			platform: "win32",
		}, { platform: "linux", arch: "x64" })).toThrow("must run as linux-x64");
	});
});
