import { afterEach, describe, expect, it, vi } from "vitest";
import { createNativePasswordSave, inspectNativePasswordCompletion } from "./native-password-save.mjs";

function makeEvent() {
	const listeners: Array<(...args: any[]) => void> = [];
	return {
		addListener(listener: (...args: any[]) => void) { listeners.push(listener); },
		removeListener(listener: (...args: any[]) => void) { const index = listeners.indexOf(listener); if (index >= 0) listeners.splice(index, 1); },
		fire(...args: any[]) { for (const listener of [...listeners]) listener(...args); },
	};
}

function setup() {
	const url = "https://example.test/login";
	const tab = { id: 9, windowId: 4, active: true, status: "complete", url, incognito: false, discarded: false };
	const message = makeEvent(), committed = makeEvent(), history = makeEvent(), fragment = makeEvent(), updated = makeEvent(), activated = makeEvent(), removed = makeEvent();
	const requests: any[] = [];
	const scriptTargets: any[] = [];
	let settings: any = { passwordAutofillEnabled: true, offerToSavePasswords: true, autoSavePasswords: false, neverSavePasswordOrigins: [] };
	const chromeApi: any = {
		runtime: { id: "a".repeat(32), onMessage: message },
		tabs: {
			get(_id: number, callback: (value: unknown) => void) { callback(tab); return Promise.resolve(tab); },
			query(_query: unknown, callback: (value: unknown) => void) { callback([tab]); return Promise.resolve([tab]); },
			onUpdated: updated, onActivated: activated, onRemoved: removed,
		},
		webNavigation: {
			getFrame(_frame: unknown, callback: (value: unknown) => void) { const value = { documentId: "doc-9", documentLifecycle: "active", url: tab.url }; callback(value); return Promise.resolve(value); },
			onCommitted: committed, onHistoryStateUpdated: history, onReferenceFragmentUpdated: fragment,
		},
		scripting: {
			executeScript(options: any, callback: (value: unknown) => void) {
				scriptTargets.push(options.target);
				const value = [{ frameId: 0, documentId: options.target.documentIds?.[0] ?? "doc-9", result: options.func === inspectNativePasswordCompletion ? { eligible: true } : { installed: true } }];
				callback(value); return Promise.resolve(value);
			},
		},
	};
	const browser = {
		passwordSaveSettings: vi.fn(async () => settings),
		updatePasswordSaveSettings: vi.fn(async (patch: any) => { settings = { ...settings, ...patch }; return settings; }),
		tabIdentity: vi.fn(async () => `tab-${"b".repeat(36)}`),
	};
	const core = { request: vi.fn(async (request: any) => {
		requests.push(structuredClone(request));
		if (request.type === "password-list") return { ok: true, passwords: [] };
		if (request.type === "password-add") return { ok: true, passwords: [] };
		return { ok: false, error: "unexpected request" };
	}) };
	const openPrompt = vi.fn(async (..._args: any[]) => {});
	const closePrompt = vi.fn(async (..._args: any[]) => {});
	const manager = createNativePasswordSave({ chromeApi, browser, core, openPrompt, closePrompt });
	const submit = (submissionId = "123e4567-e89b-42d3-a456-426614174000", password = "private-password") => {
		message.fire({ kind: "kestrel-password-candidate", submissionId, url, username: "alice", password }, {
			id: chromeApi.runtime.id, frameId: 0, url, tab: { id: tab.id, windowId: tab.windowId, incognito: false },
		});
	};
	return { manager, browser, core, openPrompt, closePrompt, requests, scriptTargets, submit, committed, tab };
}

afterEach(() => { vi.useRealTimers(); vi.restoreAllMocks(); });

describe("native password save prompts", () => {
	it("keeps the submitted secret out of the prompt and writes it only after Save", async () => {
		vi.useFakeTimers();
		const fixture = setup();
		fixture.committed.fire({ tabId: fixture.tab.id, frameId: 0, documentId: "doc-9", url: fixture.tab.url });
		await vi.waitFor(() => expect(fixture.scriptTargets).toContainEqual({ tabId: fixture.tab.id, documentIds: ["doc-9"] }));
		fixture.submit();
		await vi.advanceTimersByTimeAsync(1400);
		expect(fixture.openPrompt).toHaveBeenCalledTimes(1);
		const [submissionId, prompt] = fixture.openPrompt.mock.calls[0];
		expect(prompt).toMatchObject({ mode: "save", origin: "https://example.test", candidate: { username: "alice", submissionId } });
		expect(JSON.stringify(prompt)).not.toContain("private-password");
		expect(fixture.manager.promptFor(submissionId)).toEqual(prompt);
		const result = await fixture.manager.handleUiRequest({ type: "password-save-suggestion", username: "alice", submissionId }, submissionId);
		expect(result).toEqual({ ok: true });
		expect(fixture.requests.find(request => request.type === "password-add")).toMatchObject({ origin: "https://example.test", username: "alice", password: "private-password" });
		expect(fixture.manager.promptFor(submissionId)).toBeUndefined();
	});

	it("discards a submitted secret when the person dismisses the prompt", async () => {
		vi.useFakeTimers();
		const fixture = setup();
		fixture.submit();
		await vi.advanceTimersByTimeAsync(1400);
		const [submissionId] = fixture.openPrompt.mock.calls[0];
		const result = await fixture.manager.handleUiRequest({ type: "password-dismiss", submissionId }, submissionId);
		expect(result).toEqual({ ok: true });
		expect(fixture.requests.some(request => request.type === "password-add" || request.type === "password-update")).toBe(false);
		expect(fixture.manager.promptFor(submissionId)).toBeUndefined();
		expect(fixture.closePrompt).toHaveBeenCalledWith(submissionId);
	});
});
