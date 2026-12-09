import type { WebContents } from "electron";
import { describe, expect, it, vi } from "vitest";
import {
	dispatchBrowserKey,
	dispatchBrowserMouseClick,
	targetPointFromBackendNode,
} from "./browser-backend-node-target";

function webContentsWith(
	sendCommand: (
		method: string,
		params: Record<string, unknown>,
	) => Promise<unknown>,
): WebContents {
	let attached = false;
	return {
		debugger: {
			isAttached: () => attached,
			attach: () => {
				attached = true;
			},
			sendCommand,
		},
	} as unknown as WebContents;
}

describe("bounded browser debugger input", () => {
	it("keeps the default target operation deadline finite at ten seconds", async () => {
		vi.useFakeTimers();
		try {
			const sendCommand = vi.fn(
				() => new Promise<never>(() => undefined),
			);
			const running = targetPointFromBackendNode(
				webContentsWith(sendCommand),
				42,
				false,
				new AbortController().signal,
			);
			const rejection = expect(running).rejects.toThrow(
				"Browser target operation timed out.",
			);
			const settled = vi.fn();
			void running.then(settled, settled);

			await vi.advanceTimersByTimeAsync(9_999);
			expect(settled).not.toHaveBeenCalled();
			expect(sendCommand).toHaveBeenCalledTimes(1);
			await vi.advanceTimersByTimeAsync(1);
			await rejection;
			expect(settled).toHaveBeenCalledTimes(1);
		} finally {
			vi.useRealTimers();
		}
	});

	it("times out a stranded mouse press and still releases the button", async () => {
		const sendCommand = vi.fn(
			async (_method: string, params: Record<string, unknown>) => {
				if (params.type === "mousePressed")
					return new Promise<never>(() => undefined);
				return {};
			},
		);

		await expect(
			dispatchBrowserMouseClick(
				webContentsWith(sendCommand),
				{ x: 20, y: 30 },
				new AbortController().signal,
				5,
			),
		).rejects.toThrow("timed out");
		expect(sendCommand).toHaveBeenCalledWith(
			"Input.dispatchMouseEvent",
			expect.objectContaining({ type: "mouseReleased", buttons: 0 }),
		);
	});

	it("cancels a stranded key-down and still releases the key", async () => {
		const sendCommand = vi.fn(
			async (_method: string, params: Record<string, unknown>) => {
				if (params.type === "keyDown")
					return new Promise<never>(() => undefined);
				return {};
			},
		);
		const controller = new AbortController();
		const running = dispatchBrowserKey(
			webContentsWith(sendCommand),
			"Enter",
			controller.signal,
			1_000,
		);
		await vi.waitFor(() =>
			expect(sendCommand).toHaveBeenCalledWith("Input.dispatchKeyEvent", {
				type: "keyDown",
				key: "Enter",
			}),
		);
		controller.abort(new Error("cancelled browser key"));

		await expect(running).rejects.toThrow("cancelled browser key");
		expect(sendCommand).toHaveBeenCalledWith("Input.dispatchKeyEvent", {
			type: "keyUp",
			key: "Enter",
		});
	});

	it("rechecks a ref against the live DOM before sensitive typing", async () => {
		const sendCommand = vi.fn(async (method: string) => {
			if (method === "DOM.resolveNode")
				return { object: { objectId: "live-field" } };
			if (method === "Runtime.callFunctionOn")
				return { result: { value: { ok: false, code: "sensitive" } } };
			return {};
		});

		await expect(
			targetPointFromBackendNode(
				webContentsWith(sendCommand),
				42,
				true,
				new AbortController().signal,
				true,
			),
		).rejects.toThrow("will not type into a sensitive browser field");
		expect(sendCommand).toHaveBeenCalledWith(
			"Runtime.callFunctionOn",
			expect.objectContaining({
				arguments: [{ value: true }, { value: true }],
			}),
		);
	});
});
