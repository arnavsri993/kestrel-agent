import { createNativeRequestScope } from "./native-request-scope.mjs";
import { createBrowserAdapter } from "./browser.mjs";
import { createNativeConnection } from "./native-connection.mjs";
import { trackNativePanels } from "./panel-state.mjs";
import { RendererRequestSchema } from "../../../../packages/shared-types/src/contracts.ts";
import { NativeLoginCodeBrowserRequestSchema } from "../../../../packages/shared-types/src/native-login-code.ts";
import { BrowserBackendWireRequestSchema } from "../../../core-service/src/browser-backend-wire.ts";
import { nativeRendererFrameFits } from "../../../../packages/shared-types/src/native-request-frame.ts";
import { fillNativeAutofillProfile } from "./native-autofill-fill.mjs";
import { fillNativePassword } from "./native-password-fill.mjs";
import { createNativePasswordSave } from "./native-password-save.mjs";

const ui = new Map();
const origin = new URL(chrome.runtime.getURL(""));
const emit = (channel, event) => { for (const port of ui.keys()) { try { port.postMessage({ kind: "event", channel, event }); } catch { ui.delete(port); } } };
const browser = createBrowserAdapter(chrome, { emit, uiUrl: chrome.runtime.getURL("index.html") });
const core = createNativeConnection({ runtime: chrome.runtime, emit,
	handleExternalOpenUrl: (url) => browser.openExternalUrl(url),
	handleOpenNativeWindow: () => browser.openNativeWindow(),
	handleBrowserRequest: (request, signal) => browser.backend(BrowserBackendWireRequestSchema.parse(request), signal),
	handleLoginCodeRequest: (request, signal) => browser.loginCode(NativeLoginCodeBrowserRequestSchema.parse(request), signal),
});
const passwordPopupWindows = new Map();
const passwordPopupOwners = new Map();
function invokeChrome(api, method, ...args) {
	return new Promise((resolve, reject) => {
		try {
			const result = api[method](...args, value => {
				const error = chrome.runtime.lastError;
				if (error) reject(new Error(error.message || "Chromium window operation failed."));
				else resolve(value);
			});
			if (result && typeof result.then === "function") result.then(resolve, reject);
		} catch (error) { reject(error); }
	});
}
function sendPasswordPrompt(submissionId, prompt) {
	for (const [port, details] of ui) {
		if (details.passwordPromptId !== submissionId) continue;
		try { port.postMessage({ kind: "event", channel: "password-prompt", event: prompt }); }
		catch { ui.delete(port); }
	}
}
const passwordSave = createNativePasswordSave({
	chromeApi: chrome,
	browser,
	core,
	openPrompt: async (submissionId, prompt) => {
		const url = new URL(chrome.runtime.getURL("index.html"));
		url.searchParams.set("passwordOverlay", "1");
		url.searchParams.set("passwordPromptId", submissionId);
		const window = await invokeChrome(chrome.windows, "create", { type: "popup", focused: true, width: 388, height: 300, url: url.toString() });
		if (!Number.isSafeInteger(window?.id) || window.id < 0) throw new Error("The password prompt could not be opened.");
		passwordPopupWindows.set(submissionId, window.id);
		passwordPopupOwners.set(window.id, submissionId);
		sendPasswordPrompt(submissionId, prompt);
	},
	closePrompt: async submissionId => {
		sendPasswordPrompt(submissionId, null);
		const windowId = passwordPopupWindows.get(submissionId);
		passwordPopupWindows.delete(submissionId);
		if (windowId !== undefined) passwordPopupOwners.delete(windowId);
		if (windowId !== undefined) setTimeout(() => { void invokeChrome(chrome.windows, "remove", windowId).catch(() => {}); }, 150);
	},
});
chrome.windows.onRemoved?.addListener(windowId => {
	const submissionId = passwordPopupOwners.get(windowId);
	if (submissionId) {
		passwordPopupOwners.delete(windowId);
		passwordPopupWindows.delete(submissionId);
		passwordSave.dismiss(submissionId);
	}
});
trackNativePanels(chrome);
// Register synchronously so a cold startup wakes Chromium's existing worker.
chrome.runtime.onStartup.addListener(() => core.reconnect());
chrome.sidePanel.setPanelBehavior({ openPanelOnActionClick: true });
chrome.runtime.onConnect.addListener((port) => {
	const sender = port.sender;
	let url;
	try { url = new URL(sender?.url); } catch { port.disconnect(); return; }
	const params = new URLSearchParams(url.search);
	const passwordPromptId = params.get("passwordOverlay") === "1" ? params.get("passwordPromptId") : null;
	const allowedPopupQuery = passwordPromptId && /^[0-9a-f-]{36}$/i.test(passwordPromptId) && params.size === 2 && params.has("passwordOverlay");
	if (port.name !== "kestrel-ui" || sender.id !== chrome.runtime.id || url.protocol !== origin.protocol || url.host !== origin.host || url.pathname !== "/index.html" || (sender.frameId !== undefined && sender.frameId !== 0) ||
		(params.has("passwordOverlay") && !allowedPopupQuery) || (params.has("passwordPromptId") && !allowedPopupQuery)) { port.disconnect(); return; }
	const details = { passwordPromptId: allowedPopupQuery ? passwordPromptId : undefined };
	ui.set(port, details);
	if (details.passwordPromptId) {
		const prompt = passwordSave.promptFor(details.passwordPromptId);
		if (prompt) sendPasswordPrompt(details.passwordPromptId, prompt);
	}
	const scope = createNativeRequestScope();
	port.onDisconnect.addListener(() => { scope.close(); ui.delete(port); });
	let count = 0;
	port.onMessage.addListener(async (message) => {
		if (message?.kind !== "request" || !Number.isSafeInteger(message.id) || ++count > 64 || !nativeRendererFrameFits(JSON.stringify(message), message.request?.type)) { port.disconnect(); return; }
		let response, owned;
		try {
			const parsed = RendererRequestSchema.safeParse(message.request);
			if (!parsed.success) throw new Error("Invalid Kestrel request.");
			owned = scope.begin(parsed.data);
			if (["password-save-suggestion", "password-dismiss", "password-mark-never-save"].includes(parsed.data.type)) {
				if (!details.passwordPromptId) response = { ok: false, error: "This password prompt is no longer available." };
				else response = await passwordSave.handleUiRequest(parsed.data, details.passwordPromptId);
			} else if (parsed.data.type === "autofill-profile-fill") {
				response = await fillNativeAutofillProfile({ core, browser, request: parsed.data, sender, signal: owned.signal });
			} else if (parsed.data.type === "password-fill-page") {
				response = await fillNativePassword({ core, browser, request: parsed.data, sender, signal: owned.signal });
			} else response = browser.handles(parsed.data.type) ? await browser.request(parsed.data, sender) : await core.request(parsed.data, { signal: owned.signal });
		}
		catch (error) { response = { ok: false, error: error instanceof Error ? error.message : "Kestrel could not complete this request." }; }
		finally { owned?.done(); --count; }
		try { port.postMessage({ kind: "response", id: message.id, response }); } catch { scope.close(); ui.delete(port); }
	});
});
