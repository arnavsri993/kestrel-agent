import { PasswordEntrySummarySchema, PasswordPromptSchema } from "../../../../packages/shared-types/src/contracts.ts";

const MAX_AGE_MS = 5 * 60_000;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function invoke(api, method, ...args) {
	return new Promise((resolve, reject) => {
		if (typeof api?.[method] !== "function") return reject(new Error(`Chrome API ${method} is unavailable.`));
		try {
			const callback = result => {
				const error = globalThis.chrome?.runtime?.lastError;
				if (error) reject(new Error(error.message || `Chrome API ${method} failed.`));
				else resolve(result);
			};
			const result = api[method](...args, callback);
			if (result && typeof result.then === "function") result.then(resolve, reject);
		} catch (error) { reject(error); }
	});
}

// This function is serialized by chrome.scripting into the isolated world.
// Its only outbound message is the transient form candidate to the extension
// service worker; page scripts cannot read the isolated world's listener.
export function installNativePasswordCapture() {
	const key = "__kestrelNativePasswordCaptureV1";
	if (globalThis[key]) return { installed: true };
	globalThis[key] = true;
	const visible = input => {
		if (!(input instanceof HTMLInputElement) || input.disabled || input.readOnly) return false;
		const style = getComputedStyle(input);
		return style.display !== "none" && style.visibility !== "hidden" && input.getClientRects().length > 0;
	};
	document.addEventListener("submit", event => {
		if (!event.isTrusted || location.protocol !== "https:") return;
		const form = event.target;
		if (!(form instanceof HTMLFormElement)) return;
		const passwords = Array.from(form.querySelectorAll('input[type="password"]')).filter(visible);
		if (passwords.length !== 1) return;
		const password = passwords[0].value;
		if (!password || password.length > 4096 || password.includes("\0")) return;
		const fields = Array.from(form.querySelectorAll("input")).filter(input => visible(input) && input !== passwords[0] && input.type !== "password");
		const tagged = fields.filter(input => input.autocomplete.split(/\s+/).some(token => token === "username" || token === "email"));
		const usernames = tagged.length === 1 ? tagged : tagged.length === 0 ? fields.filter(input => ["text", "email"].includes(input.type)) : [];
		const username = usernames.length === 1 ? usernames[0].value.trim().slice(0, 500) : "";
		try {
			chrome.runtime.sendMessage({
				kind: "kestrel-password-candidate",
				submissionId: crypto.randomUUID(),
				url: location.href,
				username,
				password,
			}, () => { void chrome.runtime.lastError; });
		} catch { /* A closed extension worker drops the in-memory candidate. */ }
	}, true);
	return { installed: true };
}

export function inspectNativePasswordCompletion() {
	if (location.protocol !== "https:") return { eligible: false };
	const controls = Array.from(document.querySelectorAll('input[type="password"]'));
	return { eligible: controls.length === 0 };
}

function originOf(value) {
	try {
		const url = new URL(value);
		return url.protocol === "https:" && !url.username && !url.password && url.origin !== "null" ? url.origin : undefined;
	} catch { return undefined; }
}

export function createNativePasswordSave({ chromeApi, browser, core, openPrompt, closePrompt, now = () => Date.now() }) {
	if (!chromeApi?.runtime || !chromeApi?.tabs || !browser || !core || typeof openPrompt !== "function" || typeof closePrompt !== "function")
		throw new TypeError("Native password save requires Chromium, the browser adapter, Core, and popup handlers.");
	let candidate;
	let timer;
	let closed = false;

	function clearSecret(value) {
		if (!value) return;
		value.password = "";
		value.username = "";
	}
	function clear(expected = candidate, { close = true } = {}) {
		if (!expected || candidate !== expected) return;
		candidate = undefined;
		clearTimeout(timer);
		timer = undefined;
		const id = expected.submissionId;
		clearSecret(expected);
		if (close && expected.prompt) void closePrompt(id);
	}
	function schedule(expected, delay = 650) {
		if (candidate !== expected || expected.prompt || closed) return;
		clearTimeout(timer);
		timer = setTimeout(() => { void inspect(expected); }, delay);
	}
	async function settingsFor(expected) {
		const settings = await browser.passwordSaveSettings();
		if (!settings || settings.passwordAutofillEnabled === false || settings.offerToSavePasswords === false ||
			settings.neverSavePasswordOrigins?.includes(expected.origin)) return undefined;
		return settings;
	}
	async function install(tabId, documentId) {
		const target = typeof documentId === "string" && documentId.length > 0
			? { tabId, documentIds: [documentId] }
			: { tabId, frameIds: [0] };
		try {
			await invoke(chromeApi.scripting, "executeScript", { target, world: "ISOLATED", func: installNativePasswordCapture });
		} catch { /* Restricted browser pages have no form-capture script. */ }
	}
	async function capture(message, sender) {
		if (closed || sender?.id !== chromeApi.runtime.id || sender.frameId !== 0 || !Number.isInteger(sender.tab?.id) ||
			sender.tab.incognito || typeof sender.url !== "string" || !UUID.test(message?.submissionId || "") ||
			typeof message.url !== "string" || message.url.length > 8192 || message.url !== sender.url ||
			typeof message.username !== "string" || message.username.length > 500 ||
			typeof message.password !== "string" || !message.password || message.password.length > 4096 || message.password.includes("\0")) return;
		const origin = originOf(message.url);
		if (!origin) return;
		let username = message.username.trim();
		let password = message.password;
		message.username = "";
		message.password = "";
		let tab;
		try {
			tab = await invoke(chromeApi.tabs, "get", sender.tab.id);
			if (!tab || tab.incognito || tab.discarded || !tab.active || tab.windowId !== sender.tab.windowId || originOf(tab.pendingUrl || tab.url) !== origin) return;
			const next = {
				submissionId: message.submissionId,
				tabId: tab.id,
				windowId: tab.windowId,
				origin,
				submittedUrl: message.url,
				lastUrl: tab.url,
				username,
				password,
				createdAt: now(),
				absenceAt: undefined,
				confirmedDocumentId: undefined,
				prompt: undefined,
				checking: false,
			};
			username = "";
			password = "";
			clear(candidate);
			candidate = next;
			try { if (!(await settingsFor(next))) { clear(next); return; } } catch { clear(next); return; }
			schedule(next, 650);
		} finally { username = ""; password = ""; }
	}
	async function inspect(expected) {
		if (candidate !== expected || expected.prompt || closed) return;
		if (now() - expected.createdAt > MAX_AGE_MS) { clear(expected); return; }
		expected.checking = true;
		try {
			const settings = await settingsFor(expected);
			if (!settings) { clear(expected); return; }
			const tab = await invoke(chromeApi.tabs, "get", expected.tabId);
			const pageUrl = originOf(tab?.url || "");
			if (!tab || tab.incognito || tab.discarded || !tab.active || tab.windowId !== expected.windowId ||
				pageUrl !== expected.origin || tab.pendingUrl && tab.pendingUrl !== tab.url || tab.status !== "complete") {
				if (tab && originOf(tab.pendingUrl || tab.url) && originOf(tab.pendingUrl || tab.url) !== expected.origin) clear(expected);
				else schedule(expected, 650);
				return;
			}
			const frame = await invoke(chromeApi.webNavigation, "getFrame", { tabId: tab.id, frameId: 0 });
			if (!frame?.documentId || frame.documentLifecycle !== "active" || frame.url !== tab.url) { schedule(expected, 650); return; }
			const results = await invoke(chromeApi.scripting, "executeScript", {
				target: { tabId: tab.id, documentIds: [frame.documentId] }, world: "ISOLATED", func: inspectNativePasswordCompletion,
			});
			const result = results?.[0];
			if (results?.length !== 1 || result.frameId !== 0 || result.documentId !== frame.documentId || result.result?.eligible !== true) {
				expected.absenceAt = undefined;
				schedule(expected, 1000);
				return;
			}
			if (candidate !== expected || expected.prompt) return;
			const sameDocumentUrl = tab.url === expected.submittedUrl;
			if (sameDocumentUrl && expected.absenceAt === undefined) {
				expected.absenceAt = now();
				schedule(expected, 650);
				return;
			}
			if (sameDocumentUrl && now() - expected.absenceAt < 600) { schedule(expected, 650); return; }
			expected.lastUrl = tab.url;
			expected.confirmedDocumentId = frame.documentId;
			await confirm(expected, tab);
		} catch {
			if (candidate === expected) schedule(expected, 1000);
		} finally { expected.checking = false; }
	}
	async function readEntries(expected) {
		const result = await core.request({ type: "password-list" });
		if (!result?.ok || !Array.isArray(result.passwords)) throw new Error(result?.error || "Saved logins are unavailable.");
		const entries = [];
		for (const value of result.passwords) {
			const parsed = PasswordEntrySummarySchema.safeParse(value);
			if (parsed.success && parsed.data.origin === expected.origin) entries.push(parsed.data);
		}
		return entries;
	}
	async function sameExistingPassword(expected, entries) {
		const entry = entries.find(item => item.username === expected.username);
		if (!entry) return false;
		let result;
		try { result = await core.request({ type: "native-password-fill-credential", passwordId: entry.id, origin: expected.origin }); }
		catch { return false; }
		const same = result?.ok === true && result.origin === expected.origin && result.username === expected.username && result.password === expected.password;
		if (result && typeof result === "object") { result.username = ""; result.password = ""; }
		return same;
	}
	async function write(expected, username, existing) {
		let password = expected.password;
		const request = existing
			? { type: "password-update", passwordId: existing.id, username, password }
			: { type: "password-add", origin: expected.origin, username, password };
		let saved = false;
		try {
			const result = await core.request(request);
			if (!result?.ok) throw new Error(result?.error || "The password could not be saved.");
			saved = true;
			return result;
		} finally {
			request.password = "";
			password = "";
			if (saved) expected.password = "";
		}
	}
	async function confirm(expected, tab) {
		const settings = await settingsFor(expected);
		if (!settings || candidate !== expected) { clear(expected); return; }
		const current = await invoke(chromeApi.tabs, "get", expected.tabId);
		const frame = await invoke(chromeApi.webNavigation, "getFrame", { tabId: expected.tabId, frameId: 0 });
		if (!current?.active || current.windowId !== expected.windowId || current.url !== tab.url ||
			frame?.documentId !== expected.confirmedDocumentId || frame?.documentLifecycle !== "active") { clear(expected); return; }
		const entries = await readEntries(expected);
		if (candidate !== expected || expected.prompt) return;
		if (await sameExistingPassword(expected, entries)) { clear(expected); return; }
		const existing = entries.find(item => item.username === expected.username);
		if (settings.autoSavePasswords && !existing && expected.username) {
			try {
				await write(expected, expected.username, undefined);
				clear(expected);
				return;
			} catch {
				// Keep the confirmed value only long enough to offer a user-reviewed save.
			}
		}
		const prompt = PasswordPromptSchema.parse({
			tabId: await browser.tabIdentity(expected.tabId),
			origin: expected.origin,
			title: new URL(expected.origin).hostname,
			mode: "save",
			fields: [],
			entries: entries.slice(0, 24),
			candidate: { username: expected.username, submissionId: expected.submissionId },
			anchor: { x: 0, y: 0, width: 0, height: 0 },
		});
		expected.prompt = prompt;
		try { await openPrompt(expected.submissionId, prompt); }
		catch (error) { expected.prompt = undefined; throw error; }
	}
	async function observe(details) {
		if (!candidate || details?.tabId !== candidate.tabId || details.frameId !== 0 || typeof details.url !== "string") return;
		const origin = originOf(details.url);
		if (origin !== candidate.origin) { clear(candidate); return; }
		candidate.lastUrl = details.url;
		candidate.absenceAt = undefined;
		if (details.documentId) candidate.confirmedDocumentId = undefined;
		schedule(candidate, 250);
	}
	function onMessage(message, sender) {
		if (message?.kind !== "kestrel-password-candidate") return undefined;
		void capture(message, sender);
		return false;
	}
	chromeApi.runtime.onMessage?.addListener(onMessage);
	chromeApi.webNavigation?.onCommitted?.addListener(details => {
		if (details?.frameId !== 0) return;
		if (Number.isInteger(details.tabId) && typeof details.url === "string" && originOf(details.url)) void install(details.tabId, details.documentId);
		void observe(details);
	});
	chromeApi.webNavigation?.onHistoryStateUpdated?.addListener(details => { void observe(details); });
	chromeApi.webNavigation?.onReferenceFragmentUpdated?.addListener(details => { void observe(details); });
	chromeApi.tabs.onUpdated?.addListener((tabId, change, tab) => {
		if (typeof tab?.url === "string" && originOf(tab.url) && change?.status === "complete") void install(tabId);
		if (candidate?.tabId === tabId && (change?.status === "complete" || change?.url)) void observe({ tabId, frameId: 0, url: tab.url || change.url });
	});
	chromeApi.tabs.onActivated?.addListener(active => {
		if (candidate && active?.windowId === candidate.windowId && active.tabId !== candidate.tabId) clear(candidate);
	});
	chromeApi.tabs.onRemoved?.addListener(tabId => { if (candidate?.tabId === tabId) clear(candidate); });
	void invoke(chromeApi.tabs, "query", {}).then(tabs => {
		for (const tab of tabs || []) if (Number.isInteger(tab.id) && originOf(tab.url || "")) void install(tab.id);
	}).catch(() => {});
	return {
		promptFor(submissionId) { return candidate?.submissionId === submissionId && candidate.prompt ? candidate.prompt : undefined; },
		async handleUiRequest(input, submissionId) {
			const expected = candidate;
			if (!expected || !expected.prompt || !UUID.test(submissionId || "") || expected.submissionId !== submissionId ||
				input.submissionId !== submissionId) return { ok: false, error: "This password prompt has expired. Submit the login again to try once more." };
			if (input.type === "password-dismiss") { clear(expected); return { ok: true }; }
			if (input.type === "password-mark-never-save") {
				try {
					const settings = await browser.passwordSaveSettings();
					const origins = [...new Set([...(settings.neverSavePasswordOrigins || []), expected.origin])];
					await browser.updatePasswordSaveSettings({ neverSavePasswordOrigins: origins });
					clear(expected);
					return { ok: true };
				} catch { return { ok: false, error: "The never-save setting could not be updated." }; }
			}
			if (input.type !== "password-save-suggestion" || typeof input.username !== "string" || input.username.length > 500 || input.username.includes("\0"))
				return { ok: false, error: "This password request is invalid." };
			const username = input.username.trim();
			try {
				const settings = await settingsFor(expected);
				const tab = await invoke(chromeApi.tabs, "get", expected.tabId);
				const frame = await invoke(chromeApi.webNavigation, "getFrame", { tabId: expected.tabId, frameId: 0 });
				if (!settings || !tab?.active || tab.windowId !== expected.windowId || tab.url !== expected.lastUrl ||
					frame?.documentId !== expected.confirmedDocumentId || frame?.documentLifecycle !== "active")
					throw new Error("The page changed before the password could be saved. Submit the login again.");
				const entries = await readEntries(expected);
				const existing = entries.find(item => item.username === username);
				await write(expected, username, existing);
				clear(expected);
				return { ok: true };
			} catch (error) {
				return { ok: false, error: error instanceof Error ? error.message.slice(0, 300) : "The password could not be saved. Try again." };
			}
		},
		dismiss(submissionId) { if (candidate?.submissionId === submissionId) clear(candidate); },
		close() { closed = true; clear(candidate); chromeApi.runtime.onMessage?.removeListener?.(onMessage); },
	};
}
