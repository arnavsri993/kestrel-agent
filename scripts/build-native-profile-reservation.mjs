import { execFileSync } from "node:child_process";
import { existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const manifestPath = join(root, "apps/native-chromium-host/rust/profile-reservation/Cargo.toml");

export function buildNativeProfileReservation({
	targetDir = join(root, ".tmp/native-profile-reservation-target"),
	target = "aarch64-apple-darwin",
	stdio = "inherit",
} = {}) {
	const output = resolve(targetDir);
	execFileSync(
		process.env.CARGO ?? "cargo",
		[
			"build",
			"--locked",
			"--release",
			"--target",
			target,
			"--manifest-path",
			manifestPath,
			"--target-dir",
			output,
		],
		{ cwd: root, stdio, env: { ...process.env, MACOSX_DEPLOYMENT_TARGET: "13.0" } },
	);
	const library = join(output, target, "release/libkestrel_native_profile_reservation.a");
	if (!existsSync(library)) {
		throw new Error("The Rust profile reservation static library was not produced.");
	}
	return library;
}
