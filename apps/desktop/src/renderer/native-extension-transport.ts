import { createRendererBridge, isChromeWebStoreUrl, isNativeBrowserSettingsUrl, nativeRendererFrameFits, nativeRequestTimeoutMs, type RendererTransport, type RendererResponse } from "@kestrel/shared-types";
import { useSyncExternalStore } from "react";
import { createNativeDocumentTabResolver, type NativeDocumentTabStatus } from "./native-document-tab";
import { createNativeAgentChannel, type NativeAgentAction } from "./native-agent-channel";

interface ExtensionPort {
	postMessage(message: unknown): void;
	onMessage: { addListener(callback: (message: any) => void): void };
	onDisconnect: { addListener(callback: () => void): void };
}
interface ExtensionRuntime {
	id: string;
	connect(options: { name: string }): ExtensionPort;
}
interface NativeChromeUi {
	runtime?: ExtensionRuntime;
	storage?: {
		session: { get(key: string): Promise<Record<string, unknown>> };
		onChanged: { addListener(callback: (changes: Record<string, { newValue?: unknown }>, area: string) => void): void; removeListener(callback: (changes: Record<string, { newValue?: unknown }>, area: string) => void): void };
	};
	windows?: { getCurrent(): Promise<{ id?: number }> };
	tabs?: {
		getCurrent(): Promise<{ id?: number; windowId?: number } | undefined>;
		query?(query: { active: boolean; currentWindow: boolean }): Promise<Array<{ id?: number; windowId?: number }>>;
		onActivated?: {
			addListener(callback: (active: { tabId: number; windowId: number }) => void): void;
			removeListener(callback: (active: { tabId: number; windowId: number }) => void): void;
		};
	};
	sidePanel?: {
		open(options: { windowId: number }): Promise<void>;
		close(options: { windowId: number }): Promise<void>;
	};
}

const chromeUi = (globalThis as typeof globalThis & { chrome?: NativeChromeUi }).chrome;
const runtime = chromeUi?.runtime;
export const nativeChromiumSurface = typeof location !== "undefined" && location.protocol === "chrome-extension:" && runtime?.id === location.hostname;
export const nativeChromiumPanel = nativeChromiumSurface && new URLSearchParams(location.search).get("surface") === "panel";
export const nativeChromiumFrameShell = nativeChromiumSurface && new URLSearchParams(location.search).get("surface") === "frame";
let nativeWindowId: number | undefined;
const openPanelsKey = "kestrel.native.openPanels.v1";
const tabIdsKey = "kestrel.native.browser.tabIds.v1";
const inactiveDocumentStatus: NativeDocumentTabStatus = { state: "loading" };
const documentTabResolver = nativeChromiumSurface && !nativeChromiumPanel
	? createNativeDocumentTabResolver({
		getCurrent: async () => {
			if (nativeChromiumFrameShell) {
				const active = await chromeUi?.tabs?.query?.({ active: true, currentWindow: true });
				return active?.[0];
			}
			return chromeUi?.tabs?.getCurrent() ?? undefined;
		},
		subscribeCurrent: callback => {
			const event = nativeChromiumFrameShell ? chromeUi?.tabs?.onActivated : undefined;
			if (!event) return () => {};
			const handler = (active: { tabId: number; windowId: number }) =>
				callback({ id: active.tabId, windowId: active.windowId });
			event.addListener(handler);
			return () => event.removeListener(handler);
		},
		readMapping: async () => (await chromeUi?.storage?.session.get(tabIdsKey))?.[tabIdsKey],
		subscribeMapping: callback => {
			// Chrome's event supports removeListener; keep the subscription scoped to
			// this document so pagehide cancels retries and late results.
			const handler = (changes: Record<string, { newValue?: unknown }>, area: string) => {
				if (area === "session" && changes[tabIdsKey]) callback(changes[tabIdsKey].newValue);
			};
			chromeUi?.storage?.onChanged.addListener(handler);
			return () => chromeUi?.storage?.onChanged.removeListener(handler);
		},
	}) : undefined;
export function useNativeDocumentStatus(): NativeDocumentTabStatus {
	return useSyncExternalStore(
		(listener) => documentTabResolver?.subscribe(listener) ?? (() => {}),
		() => documentTabResolver?.getSnapshot() ?? inactiveDocumentStatus,
		() => inactiveDocumentStatus,
	);
}
export function useNativeDocumentTabId(): string | undefined {
	const status = useNativeDocumentStatus();
	return status.state === "ready" ? status.id : undefined;
}
export function retryNativeDocumentTab(): void { documentTabResolver?.retry(); }
const panelListeners = new Set<() => void>();
let companionOpen = false;
let panelRevision = 0;
let panelWindows: Record<string, unknown> = {};
let agentChannel: ReturnType<typeof createNativeAgentChannel> | undefined;
let agentActionHandler: ((action: NativeAgentAction) => void | Promise<void>) | undefined;
let unsubscribeAgentAction: (() => void) | undefined;
export function sendNativeAgentAction(action: NativeAgentAction): Promise<void> {
	return agentChannel?.send(action) ?? Promise.reject(new Error("Kestrel's agent panel is not ready in this window."));
}
export function subscribeNativeAgentActions(handler: (action: NativeAgentAction) => void | Promise<void>): () => void {
	agentActionHandler = handler;
	unsubscribeAgentAction?.(); unsubscribeAgentAction = agentChannel?.subscribe(handler);
	return () => { if (agentActionHandler === handler) { unsubscribeAgentAction?.(); unsubscribeAgentAction = undefined; agentActionHandler = undefined; } };
}
function updateCompanion() {
	const next = !nativeChromiumPanel && nativeWindowId !== undefined && panelWindows[nativeWindowId] === true;
	if (next === companionOpen) return;
	companionOpen = next;
	for (const listener of panelListeners) listener();
}
if (nativeChromiumSurface) {
	chromeUi?.storage?.onChanged.addListener((changes, area) => {
		if (area !== "session" || !changes[openPanelsKey]) return;
		++panelRevision;
		const value = changes[openPanelsKey]?.newValue;
		panelWindows = value && typeof value === "object" ? value as Record<string, unknown> : {};
		updateCompanion();
	});
	void chromeUi?.windows?.getCurrent().then(async (window) => {
		nativeWindowId = window.id;
		if (window.id !== undefined && typeof BroadcastChannel !== "undefined") {
			agentChannel = createNativeAgentChannel({ channel: new BroadcastChannel("kestrel.native.agent-actions.v1"), windowId: window.id, panel: nativeChromiumPanel });
			if (agentActionHandler) unsubscribeAgentAction = agentChannel.subscribe(agentActionHandler);
		}
		const revision = panelRevision;
		const stored = await chromeUi?.storage?.session.get(openPanelsKey);
		if (revision === panelRevision) {
			const value = stored?.[openPanelsKey];
			panelWindows = value && typeof value === "object" ? value as Record<string, unknown> : {};
		}
		updateCompanion();
	}).catch(() => {});
	window.addEventListener("pagehide", () => { agentChannel?.close(); documentTabResolver?.close(); }, { once: true });
}
export function useNativeCompanionOpen(): boolean {
	return useSyncExternalStore(
		(listener) => { panelListeners.add(listener); return () => panelListeners.delete(listener); },
		() => companionOpen,
		() => false,
	);
}
export function openNativeAgentPanel(): Promise<void> {
	if (!nativeChromiumSurface || nativeWindowId === undefined || !chromeUi?.sidePanel) return Promise.reject(new Error("Kestrel's agent panel is not available in this window."));
	return chromeUi.sidePanel.open({ windowId: nativeWindowId });
}
export function closeNativeAgentPanel(): Promise<void> {
	if ((!nativeChromiumPanel && !nativeChromiumFrameShell) || nativeWindowId === undefined || !chromeUi?.sidePanel) return Promise.reject(new Error("Kestrel's agent panel is not available in this window."));
	return chromeUi.sidePanel.close({ windowId: nativeWindowId });
}

// This module is packaged only in the first-party UI. It never injects a
// transport into user tabs; the worker authenticates its native channel first.
if (nativeChromiumSurface && runtime) {
	document.documentElement.dataset.desktopRuntime = "chromium";
	document.documentElement.dataset.nativeSurface = nativeChromiumPanel ? "panel" : nativeChromiumFrameShell ? "frame" : "home";
	const port = runtime.connect({ name: "kestrel-ui" });
	let sequence = 0;
	let closed = false;
	let hasPasswordPrompt = false;
	let currentPasswordPrompt: unknown;
	const pending = new Map<number, { resolve: (value: RendererResponse) => void; reject: (error: Error) => void; timeout: ReturnType<typeof setTimeout> }>();
	const listeners = new Map<string, Set<(value: unknown) => void>>();
	port.onMessage.addListener((message) => {
		if (message?.kind === "response" && Number.isSafeInteger(message.id)) {
			const request = pending.get(message.id);
			if (!request) return;
			clearTimeout(request.timeout);
			pending.delete(message.id);
			request.resolve(message.response);
		} else if (message?.kind === "event" && typeof message.channel === "string") {
			if (message.channel === "password-prompt") { hasPasswordPrompt = true; currentPasswordPrompt = message.event; }
			for (const listener of listeners.get(message.channel) ?? []) listener(message.event);
		}
	});
	port.onDisconnect.addListener(() => {
		closed = true;
		for (const request of pending.values()) {
			clearTimeout(request.timeout);
			request.reject(new Error("Kestrel's browser connection closed. Reopen this page to reconnect."));
		}
		pending.clear();
	});
	const transport: RendererTransport = {
		request(request) {
			if (request.type === "browser-create-tab" && request.input && (isChromeWebStoreUrl(request.input) || isNativeBrowserSettingsUrl(request.input))) {
				// Called in the original UI gesture before awaiting any tab work.
				void openNativeAgentPanel().catch(() => {});
			}
			if (closed || pending.size >= 64) return Promise.reject(new Error("Kestrel's browser connection is unavailable."));
			return new Promise((resolve, reject) => {
				const id = ++sequence;
				const frame = { kind: "request", id, request };
				const serialized = JSON.stringify(frame);
				if (!nativeRendererFrameFits(serialized, request.type)) {
					reject(new Error("This request is too large for Kestrel's native connection. Reduce the text and try again."));
					return;
				}
				const timeout = setTimeout(() => { pending.delete(id); reject(new Error(request.type === "set-default-browser" ? "The default-browser request timed out; its outcome is uncertain. Check System Settings before retrying." : "Kestrel's browser request timed out. Check the task or browser state before retrying.")); }, nativeRequestTimeoutMs(request, "renderer"));
				pending.set(id, { resolve, reject, timeout });
				try { port.postMessage(frame); }
				catch (error) { clearTimeout(timeout); pending.delete(id); reject(error); }
			});
		},
		subscribe(channel, listener) {
			const group = listeners.get(channel) ?? new Set();
			listeners.set(channel, group);
			group.add(listener);
			if (channel === "password-prompt" && hasPasswordPrompt) listener(currentPasswordPrompt);
			return () => { group.delete(listener); if (!group.size) listeners.delete(channel); };
		},
	};
	Object.defineProperty(window, "kestrel", { value: createRendererBridge(transport), writable: false, configurable: false });
}
