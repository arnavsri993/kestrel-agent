import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { mkdtemp, rm } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { buildNativeChromiumHost } from "./build-native-chromium-host.mjs";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const app = process.env.KESTREL_NATIVE_TEST_APP
	? resolve(process.env.KESTREL_NATIVE_TEST_APP)
	: await buildNativeChromiumHost();
const executable = join(app, "Contents", "MacOS", "Kestrel");
const profile = await mkdtemp(
	join(tmpdir(), "kestrel-native-browser-backend-"),
);

let pageHits = 0;
let actHits = 0;
const server = createServer((request, response) => {
	if (request.url === "/native-browser-backend-smoke") {
		pageHits += 1;
		response.writeHead(200, { "content-type": "text/html; charset=utf-8" });
		response.end(`<!doctype html>
<title>Kestrel native browser backend</title>
<form id="smoke-login" hidden>
<label>Username <input id="smoke-user" name="username" type="text" autocomplete="username"></label>
<label>Password <input id="smoke-pass" name="password" type="password" autocomplete="current-password"></label>
</form>
<button id="smoke-act" type="button">Act</button>
<script>
document.getElementById("smoke-act").addEventListener("click", () => {
  document.getElementById("smoke-login").hidden = false;
  fetch("/native-browser-backend-act-ok").catch(() => {});
});
</script>`);
		return;
	}
	if (request.url === "/native-browser-backend-act-ok") {
		actHits += 1;
		response.writeHead(204);
		response.end();
		return;
	}
	response.writeHead(404);
	response.end("missing");
});
await new Promise((resolvePromise, rejectPromise) => {
	server.once("error", rejectPromise);
	server.listen(0, "127.0.0.1", resolvePromise);
});
const address = server.address();
assert(address && typeof address !== "string");
const pageUrl = `http://127.0.0.1:${address.port}/native-browser-backend-smoke`;

function waitForChildExit(child, timeoutMs) {
	if (child.exitCode !== null || child.signalCode !== null) return Promise.resolve(true);
	return new Promise((resolvePromise) => {
		const timeout = setTimeout(() => {
			child.removeListener("exit", onExit);
			resolvePromise(false);
		}, timeoutMs);
		function onExit() {
			clearTimeout(timeout);
			resolvePromise(true);
		}
		child.once("exit", onExit);
	});
}

async function waitForProfileProcessesToExit(timeoutMs) {
	const deadline = Date.now() + timeoutMs;
	while (Date.now() < deadline) {
		const processes = execFileSync("/bin/ps", ["-axo", "command="], {
			encoding: "utf8",
		}).split("\n");
		if (!processes.some((command) => command.includes(profile))) return true;
		await new Promise((resolvePromise) => setTimeout(resolvePromise, 100));
	}
	return false;
}

let output = "";
const child = spawn(
	executable,
	[
		"--kestrel-cache-path",
		profile,
		"--kestrel-ephemeral-core",
		"--kestrel-smoke-browser-backend",
		"--kestrel-smoke-browser-backend-url",
		pageUrl,
		"--kestrel-exit-after-ready-ms",
		"45000",
	],
	{ stdio: ["ignore", "pipe", "pipe"] },
);
child.stdout.setEncoding("utf8");
child.stderr.setEncoding("utf8");
child.stdout.on("data", (chunk) => {
	output += chunk;
});
child.stderr.on("data", (chunk) => {
	output += chunk;
});

let smokeError;
try {
	await new Promise((resolvePromise, rejectPromise) => {
		const timeout = setTimeout(
			() =>
				rejectPromise(
					new Error(
						`Timed out waiting for native browser backend smoke: ${output}`,
					),
				),
			45_000,
		);
		const check = () => {
			if (
				output.includes("KESTREL_NATIVE_CHROMIUM_BROWSER_BACKEND_OK") &&
				output.includes("KESTREL_NATIVE_CHROMIUM_CORE_READY")
			) {
				clearTimeout(timeout);
				resolvePromise();
			}
		};
		child.stdout.on("data", check);
		child.stderr.on("data", check);
		child.once("error", (error) => {
			clearTimeout(timeout);
			rejectPromise(error);
		});
		child.once("exit", (code) => {
			if (
				!output.includes("KESTREL_NATIVE_CHROMIUM_BROWSER_BACKEND_OK")
			) {
				clearTimeout(timeout);
				rejectPromise(
					new Error(`Native Chromium host exited ${code}: ${output}`),
				);
			}
		});
		check();
	});
	const code = await new Promise((resolvePromise) => {
		if (child.exitCode !== null) {
			resolvePromise(child.exitCode);
			return;
		}
		child.once("exit", (exitCode) => resolvePromise(exitCode));
	});
	assert.equal(code, 0, output);
	assert.match(
		output,
		/KESTREL_NATIVE_CHROMIUM_BROWSER_BACKEND_OK tabs=[1-9]\d*/,
	);
	assert.match(output, /KESTREL_NATIVE_CHROMIUM_VISIBLE_SNAPSHOT_OK/);
	assert.match(output, /KESTREL_NATIVE_CHROMIUM_VISIBLE_ACT_OK/);
	assert.match(output, /KESTREL_NATIVE_CHROMIUM_VISIBLE_SCREENSHOT_OK/);
	assert.match(output, /KESTREL_NATIVE_CHROMIUM_VISIBLE_CONTEXT_OK/);
	assert.match(
		output,
		/KESTREL_NATIVE_CHROMIUM_PASSWORD_VAULT_SMOKE_SEEDED/,
	);
	assert.match(
		output,
		/KESTREL_NATIVE_CHROMIUM_VISIBLE_AUTOFILL_FILLED/,
	);
	assert.doesNotMatch(
		output,
		/Native Chromium browser automation is not migrated yet/,
	);
	assert.doesNotMatch(
		output,
		/Native Chromium browser backend operation is not migrated yet/,
	);
	assert.equal(
		pageHits > 0,
		true,
		"visible-create through the Core relay must load the smoke page in CEF.",
	);
	assert.equal(
		actHits > 0,
		true,
		"visible-act through the Core relay must click the inspected button.",
	);
	console.log(
		"Native Chromium browser backend: Core relay visible-create→snapshot→screenshot→act→context→autofill→tabs on CEF.",
	);
} catch (error) {
	smokeError = error;
}

let shutdownError;
try {
	if (child.exitCode === null && child.signalCode === null) {
		child.kill("SIGTERM");
		if (!(await waitForChildExit(child, 5_000))) {
			child.kill("SIGKILL");
			if (!(await waitForChildExit(child, 5_000))) {
				throw new Error(
					"Native browser backend host did not stop; preserving its generated profile.",
				);
			}
		}
	}
	await new Promise((resolvePromise) => server.close(resolvePromise));
	if (!(await waitForProfileProcessesToExit(5_000))) {
		throw new Error(
			"Native browser backend helpers still reference the generated profile; preserving it.",
		);
	}
	await rm(profile, { recursive: true, force: true });
} catch (error) {
	shutdownError = error;
}

if (smokeError && shutdownError) {
	throw new AggregateError(
		[smokeError, shutdownError],
		"Native browser backend smoke and teardown both failed.",
	);
}
if (smokeError) throw smokeError;
if (shutdownError) throw shutdownError;
