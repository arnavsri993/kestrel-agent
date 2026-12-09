import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { execFileSync, spawn, spawnSync } from "node:child_process";
import { copyFile, cp, mkdir, mkdtemp, readFile, realpath, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { createInterface } from "node:readline";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { buildNativeChromiumHost } from "./build-native-chromium-host.mjs";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const nativeResources = join(root, "apps", "native-chromium-host", "resources");
let resources;
let node;
let disposableResources;

if (process.env.KESTREL_NATIVE_TEST_APP) {
	const app = resolve(process.env.KESTREL_NATIVE_TEST_APP);
	resources = join(app, "Contents", "Resources");
	node = join(resources, "agent-core", "node", "bin", "node");
} else if (process.platform === "darwin" && process.arch === "arm64") {
	const app = await buildNativeChromiumHost();
	resources = join(app, "Contents", "Resources");
	node = join(resources, "agent-core", "node", "bin", "node");
} else if (process.platform === "linux" && process.arch === "x64") {
	// Run the real native Core relay and encryption boundary without requiring a
	// macOS app bundle. The only profile and broker key here are disposable tests.
	disposableResources = join(root, ".tmp", `native-core-durability-${process.pid}`);
	const sidecar = join(disposableResources, "agent-core-sidecar");
	resources = join(disposableResources, "resources");
	await mkdir(resources, { recursive: true });
	execFileSync(process.execPath, [
		join(root, "scripts", "prepare-agent-core-sidecar.mjs"),
		"--output",
		sidecar,
	], { cwd: root, stdio: "inherit" });
	await cp(join(sidecar, "service"), join(resources, "agent-core", "service"), {
		recursive: true,
		dereference: true,
	});
	for (const file of ["native-core-profile.mjs", "native-core-relay.mjs"])
		await copyFile(join(nativeResources, file), join(resources, file));
	node = join(sidecar, "node", "bin", "node");
} else {
	throw new Error(
		"Native Core durability smoke needs a packaged host, Apple Silicon macOS, or Linux x64.",
	);
}
const relay = join(resources, "native-core-relay.mjs");
const profile = await realpath(await mkdtemp(join(tmpdir(), "kestrel-native-core-durability-")));
const children = new Set();
const ownedCorePids = new Set();
// A test-only in-memory trusted host stands in for the Keychain service.
const protectedKeyBase64 = randomBytes(32).toString("base64");

function start() {
	const child = spawn(node,
		[relay, "--profile-root", profile, "--durable-profile"],
		{ stdio: ["pipe", "pipe", "pipe"] });
	children.add(child);
	const messages = [];
	let output = "";
	const readers = new Set();
	createInterface({ input: child.stdout }).on("line", (line) => {
		let message;
		try { message = JSON.parse(line); messages.push(message); } catch { output += "Invalid relay JSON\n"; }
		if (message?.type === "native-core-profile-key-request") {
			assert.equal(message.requestId, "native-core-profile-key-v1");
			child.stdin.write(JSON.stringify({ type: "native-core-profile-key-response", requestId: message.requestId, ok: true, keyBase64: protectedKeyBase64 }) + "\n");
		}
		for (const read of readers) read();
	});
	child.stderr.on("data", (chunk) => { output += chunk; });
	child.once("error", (error) => { output += error.message; for (const read of readers) read(); });
	const exited = new Promise((resolveExit) => child.once("exit", (code) => {
		children.delete(child);
		resolveExit(code);
		for (const read of readers) read();
	}));
	function waitFor(predicate) {
		return new Promise((resolveWait, rejectWait) => {
			const finish = (error, result) => {
				clearTimeout(timeout);
				readers.delete(check);
				if (error) rejectWait(error); else resolveWait(result);
			};
			const check = () => {
				const result = messages.find(predicate);
				if (result) finish(undefined, result);
				else if (child.exitCode !== null || child.signalCode !== null) finish(new Error(`Native relay exited before response: ${output}`));
			};
			const timeout = setTimeout(() => finish(new Error(`Native relay response timed out: ${output}`)), 20_000);
			readers.add(check);
			check();
		});
	}
	let requestId = 0;
	return {
		ready: () => waitFor((message) => message.type === "ready"),
		async request(request) {
			const id = `durability-${++requestId}`;
			child.stdin.write(JSON.stringify({ type: "request", id, request }) + "\n");
			const message = await waitFor((message) => message.type === "response" && message.id === id);
			assert.equal(message.response?.ok, true, JSON.stringify(message.response));
			return message.response;
		},
		async stop() {
			child.stdin.end(JSON.stringify({ type: "shutdown" }) + "\n");
			assert.equal(await exited, 0, output);
		},
		async closeOutput() {
			child.stdout.destroy();
			child.stdin.write(JSON.stringify({ type: "request", id: "closed-host-pipe", request: { type: "snapshot" } }) + "\n");
			const timer = setTimeout(() => child.kill("SIGKILL"), 5_000);
			try { assert.equal(await exited, 0, output); } finally { clearTimeout(timer); }
		},
		crash: async () => {
			const processes = spawnSync("/bin/ps", ["-axo", "pid=,ppid="], { encoding: "utf8" });
			assert.equal(processes.status, 0);
			const corePids = processes.stdout.trim().split("\n").flatMap((row) => {
				const [pid, ppid] = row.trim().split(/\s+/).map(Number);
				return ppid === child.pid ? [pid] : [];
			});
			assert.equal(corePids.length, 1, "The relay must own exactly one Node Core.");
			corePids.forEach((pid) => ownedCorePids.add(pid));
			child.kill("SIGKILL");
			await exited;
			for (const pid of corePids) {
				let exited = false;
				for (let attempt = 0; attempt < 100; attempt++) {
					const probe = spawnSync("/bin/ps", ["-o", "stat=", "-p", String(pid)], {
						encoding: "utf8",
					});
					if (probe.error) throw probe.error;
					if (probe.status !== 0 || /^[ZX]/u.test(probe.stdout.trim())) {
						exited = true;
						break;
					}
					await delay(50);
				}
				assert.equal(exited, true, "Core must stop when its relay IPC disconnects.");
				ownedCorePids.delete(pid);
			}
		},
	};
}

try {
	const first = start();
	await first.ready();
	const created = await first.request({ type: "runtime-create-session", title: "Native durable conversation", kind: "conversation" });
	assert.ok(created.session?.id);
	const keyPath = join(profile, "native-core", "database.key");
	await assert.rejects(readFile(keyPath), { code: "ENOENT" });
	await first.stop();
	const second = start();
	await second.ready();
	const restored = await second.request({ type: "runtime-list-sessions" });
	assert.ok(restored.sessions?.some((session) => session.id === created.session.id && session.title === "Native durable conversation"));
	await assert.rejects(readFile(keyPath), { code: "ENOENT" });
	await second.crash();
	const recovered = start();
	await recovered.ready();
	const afterCrash = await recovered.request({ type: "runtime-list-sessions" });
	assert.ok(afterCrash.sessions?.some((session) => session.id === created.session.id));
	await assert.rejects(readFile(keyPath), { code: "ENOENT" });
	await recovered.closeOutput();
	const final = start();
	await final.ready();
	const afterHostClose = await final.request({ type: "runtime-list-sessions" });
	assert.ok(afterHostClose.sessions?.some((session) => session.id === created.session.id));
	await final.stop();
	console.log("Native Core durability: conversation survives restart and relay recovery using an in-memory test host-key broker; no file-backed key or real Keychain access.");
} finally {
	for (const child of children) child.kill("SIGTERM");
	for (const pid of ownedCorePids) { try { process.kill(pid, "SIGTERM"); } catch { /* already exited */ } }
	await rm(profile, { recursive: true, force: true, maxRetries: 8, retryDelay: 250 });
	if (disposableResources) await rm(disposableResources, { recursive: true, force: true });
}
