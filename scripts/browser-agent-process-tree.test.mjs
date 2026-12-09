import { describe, expect, it } from "vitest";
import {
	parsePosixProcessTable,
	parseWindowsProcessTable,
	processTreeResidentBytes,
} from "./browser-agent-process-tree.mjs";

describe("browser-agent process-tree memory", () => {
	it("parses POSIX RSS in KiB as bytes", () => {
		expect(parsePosixProcessTable("  120  1  32\n121 120 64\n")).toEqual([
			{ pid: 120, parentPid: 1, residentBytes: 32 * 1024 },
			{ pid: 121, parentPid: 120, residentBytes: 64 * 1024 },
		]);
	});

	it("accepts a zero parent process ID", () => {
		expect(parsePosixProcessTable("120 0 32")).toEqual([
			{ pid: 120, parentPid: 0, residentBytes: 32 * 1024 },
		]);
	});

	it("parses a single Windows process object as well as an array", () => {
		expect(
			parseWindowsProcessTable('{"pid":120,"parentPid":1,"residentBytes":4096}'),
		).toEqual([{ pid: 120, parentPid: 1, residentBytes: 4096 }]);
		expect(
			parseWindowsProcessTable(
				'[{"pid":120,"parentPid":1,"residentBytes":4096},{"pid":121,"parentPid":120,"residentBytes":8192}]',
			),
		).toHaveLength(2);
	});

	it("sums only the root process and its descendants", () => {
		const processes = [
			{ pid: 120, parentPid: 1, residentBytes: 4_096 },
			{ pid: 121, parentPid: 120, residentBytes: 8_192 },
			{ pid: 122, parentPid: 121, residentBytes: 16_384 },
			{ pid: 123, parentPid: 1, residentBytes: 32_768 },
		];
		expect(processTreeResidentBytes(processes, 120)).toBe(28_672);
		expect(processTreeResidentBytes(processes, 999)).toBeNull();
	});

	it("handles malformed rows and repeated parent references safely", () => {
		const processes = [
			{ pid: 120, parentPid: 1, residentBytes: 100 },
			{ pid: 121, parentPid: 120, residentBytes: 200 },
			{ pid: 122, parentPid: 121, residentBytes: 300 },
			{ pid: 120, parentPid: 122, residentBytes: 100 },
			{ pid: 123, parentPid: 120, residentBytes: -1 },
		];
		expect(processTreeResidentBytes(processes, 120)).toBe(600);
		expect(parseWindowsProcessTable("not json")).toEqual([]);
	});
});
