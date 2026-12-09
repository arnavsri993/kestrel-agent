import { execFileSync } from "node:child_process";

function positiveInteger(value) {
	const number = Number(value);
	return Number.isSafeInteger(number) && number > 0 ? number : undefined;
}

function nonNegativeInteger(value) {
	const number = Number(value);
	return Number.isSafeInteger(number) && number >= 0 ? number : undefined;
}

export function parsePosixProcessTable(output) {
	return String(output)
		.split(/\r?\n/u)
		.map((line) => {
			const [pidText, parentPidText, residentKiBText] = line.trim().split(/\s+/u);
			const pid = positiveInteger(pidText);
			const parentPid = nonNegativeInteger(parentPidText);
			const residentKiB = Number(residentKiBText);
			if (
				!pid ||
				parentPid === undefined ||
				!Number.isSafeInteger(residentKiB) ||
				residentKiB < 0
			) {
				return undefined;
			}
			return { pid, parentPid, residentBytes: residentKiB * 1024 };
		})
		.filter(Boolean);
}

export function parseWindowsProcessTable(output) {
	let parsed;
	try {
		parsed = JSON.parse(String(output));
	} catch {
		return [];
	}
	const rows = Array.isArray(parsed) ? parsed : [parsed];
	return rows
		.map((row) => {
			const pid = positiveInteger(row?.pid);
			const parentPid = nonNegativeInteger(row?.parentPid);
			const residentBytes = Number(row?.residentBytes);
			if (
				!pid ||
				parentPid === undefined ||
				!Number.isSafeInteger(residentBytes) ||
				residentBytes < 0
			) {
				return undefined;
			}
			return { pid, parentPid, residentBytes };
		})
		.filter(Boolean);
}

export function processTreeResidentBytes(processes, rootPid) {
	const root = positiveInteger(rootPid);
	if (!root) return null;
	const children = new Map();
	for (const process of processes) {
		if (
			!positiveInteger(process?.pid) ||
			nonNegativeInteger(process?.parentPid) === undefined ||
			!Number.isSafeInteger(process?.residentBytes) ||
			process.residentBytes < 0
		) {
			continue;
		}
		const siblings = children.get(process.parentPid) ?? [];
		siblings.push(process);
		children.set(process.parentPid, siblings);
	}
	const rootProcess = processes.find((process) => process?.pid === root);
	if (!rootProcess) return null;
	let total = 0;
	const pending = [rootProcess];
	const visited = new Set();
	while (pending.length > 0) {
		const process = pending.pop();
		if (visited.has(process.pid)) continue;
		visited.add(process.pid);
		total += process.residentBytes;
		pending.push(...(children.get(process.pid) ?? []));
	}
	return total;
}

export function readProcessTreeResidentBytes(rootPid, targetPlatform = process.platform) {
	const root = positiveInteger(rootPid);
	if (!root) return null;
	try {
		if (targetPlatform === "win32") {
			const command =
				"$ErrorActionPreference='Stop'; Get-CimInstance Win32_Process | ForEach-Object { [pscustomobject]@{ pid=[int]$_.ProcessId; parentPid=[int]$_.ParentProcessId; residentBytes=[int64]$_.WorkingSetSize } } | ConvertTo-Json -Compress";
			const output = execFileSync("powershell.exe", ["-NoProfile", "-Command", command], {
				encoding: "utf8",
				stdio: ["ignore", "pipe", "ignore"],
			});
			return processTreeResidentBytes(parseWindowsProcessTable(output), root);
		}
		if (targetPlatform !== "linux" && targetPlatform !== "darwin") return null;
		const output = execFileSync("ps", ["-Ao", "pid=,ppid=,rss="], {
			encoding: "utf8",
			stdio: ["ignore", "pipe", "ignore"],
		});
		return processTreeResidentBytes(parsePosixProcessTable(output), root);
	} catch {
		return null;
	}
}
