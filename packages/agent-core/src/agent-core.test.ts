import { mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { KestrelDatabase } from "@kestrel/database";
import { createEncryptionKey } from "@kestrel/encryption";
import { describe, expect, it, vi } from "vitest";
import { AgentRuntime } from "./runtime";
import {
	AgentCore,
	DevelopmentCalendarConnector,
	DevelopmentEmailConnector,
	parseIndependentReviewerVerdict,
	type ModelProvider,
	OpportunityEngine,
	PersonalityRegistry,
	teacherOpportunity,
} from "./index";

function createCore() {
	const database = new KestrelDatabase(":memory:", createEncryptionKey());
	const email = new DevelopmentEmailConnector();
	const calendar = new DevelopmentCalendarConnector();
	const core = new AgentCore({
		database,
		email,
		calendar,
		seedDevelopmentFixtures: true,
		now: () => "2026-07-22T15:00:00.000Z",
	});
	return { core, email, calendar };
}

describe("fresh application state", () => {
	it("finishes Core cleanup and closes the database after a provider close failure", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const provider: ModelProvider = {
			id: "shutdown-fixture",
			capabilities: { streaming: false, tools: false, images: false, audio: false, documents: false, local: true },
			complete: async (request) => ({
				providerId: "shutdown-fixture",
				model: request.model,
				text: "unused",
				toolCalls: [],
				usage: { inputTokens: 0, outputTokens: 0 },
				finishReason: "stop",
			}),
			close: async () => { throw new Error("fixture close failed"); },
		};
		const core = new AgentCore({ database, modelProviders: [provider] });
		const runtimeClose = vi.spyOn(core.runtime, "close").mockResolvedValue();
		const databaseClose = vi.spyOn(database, "close");

		await expect(core.close()).rejects.toThrow("model providers");
		expect(runtimeClose).toHaveBeenCalledOnce();
		expect(databaseClose).toHaveBeenCalledOnce();
	});

	it("preserves stored Honcho namespaces for unavailable and symlinked non-pending roots", async () => {
		const root = mkdtempSync(join(tmpdir(), "kestrel-honcho-root-"));
		const alias = join(root, "alias");
		symlinkSync(root, alias);
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const provider: ModelProvider = {
			id: "honcho-root-fixture", capabilities: { streaming: true, tools: false, images: false, audio: false, documents: false, local: true },
			complete: async request => ({ providerId: "honcho-root-fixture", model: request.model, text: "Response", toolCalls: [], usage: { inputTokens: 2, outputTokens: 2 }, finishReason: "stop" }),
		};
		const core = new AgentCore({ database, workspaceRoots: [root], modelProviders: [provider] });
		try {
			const recall = vi.spyOn(core.honchoMemory, "contextFor").mockResolvedValue("");
			const capture = vi.spyOn(core.honchoMemory, "captureMessage").mockImplementation(() => {});
			for (const storedRoot of [join(root, "unavailable"), alias]) {
				const session = core.runtime.createSession({ title: "Existing conversation" });
				database.saveRuntimeSession({ ...session, workspaceRoot: storedRoot });
				recall.mockClear(); capture.mockClear();
				expect(await core.handle({ type: "runtime-run-agent", sessionId: session.id, message: "Original", model: "fixture", providerIds: [provider.id] })).toMatchObject({ ok: true });
				expect(await core.handle({ type: "runtime-retry-agent", sessionId: session.id, model: "fixture", providerIds: [provider.id] })).toMatchObject({ ok: true });
				expect(recall).toHaveBeenCalledTimes(2);
				for (const [input] of recall.mock.calls) expect(input.workspaceRoot).toBe(storedRoot);
				expect(capture).toHaveBeenCalled();
				for (const [, workspaceRoot] of capture.mock.calls) expect(workspaceRoot).toBe(storedRoot);
			}
		} finally { await core.close(); rmSync(root, { recursive: true, force: true }); }
	});
	it("does not use global or stale-root Honcho recall or capture for pending projects", async () => {
		const root = mkdtempSync(join(tmpdir(), "kestrel-pending-honcho-"));
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const provider: ModelProvider = {
			id: "pending-honcho-fixture", capabilities: { streaming: true, tools: false, images: false, audio: false, documents: false, local: true },
			complete: async request => ({ providerId: "pending-honcho-fixture", model: request.model, text: "Response", toolCalls: [], usage: { inputTokens: 2, outputTokens: 2 }, finishReason: "stop" }),
		};
		const core = new AgentCore({ database, workspaceRoots: [root], pendingProjectIds: ["pending"], modelProviders: [provider] });
		try {
			const recall = vi.spyOn(core.honchoMemory, "contextFor").mockResolvedValue("remote context");
			const capture = vi.spyOn(core.honchoMemory, "captureMessage").mockImplementation(() => {});
			const normal = core.runtime.ensureMainSession();
			expect(await core.handle({ type: "runtime-run-agent", sessionId: normal.id, message: "Normal", model: "fixture", providerIds: [provider.id] })).toMatchObject({ ok: true });
			expect(recall).toHaveBeenCalled();
			recall.mockClear(); capture.mockClear();
			const pending = core.runtime.createSession({ title: "Pending", projectId: "pending" });
			database.saveRuntimeSession({ ...pending, workspaceRoot: root });
			expect(await core.handle({ type: "runtime-run-agent", sessionId: pending.id, message: "Pending", model: "fixture", providerIds: [provider.id] })).toMatchObject({ ok: true });
			expect(await core.handle({ type: "runtime-retry-agent", sessionId: pending.id, model: "fixture", providerIds: [provider.id] })).toMatchObject({ ok: true });
			expect(recall).not.toHaveBeenCalled();
			expect(capture).not.toHaveBeenCalled();
		} finally { await core.close(); rmSync(root, { recursive: true, force: true }); }
	});
	it("rejects overlapping pending IDs before Core changes a persisted session", () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const runtime = new AgentRuntime(database);
		const session = runtime.createSession({ title: "Existing" });
		runtime.close();
		const project = { id: "pending", name: "Project", path: "/fixture", order: 0, createdAt: "2026-07-22T15:00:00.000Z", updatedAt: "2026-07-22T15:00:00.000Z" };
		expect(() => new AgentCore({ database, projects: [project], pendingProjectIds: [project.id] })).toThrow();
		expect(database.getRuntimeSession(session.id)).toEqual(session);
		database.close();
	});

	it("denies workspace attachments for a pending session even with a stale stored root", async () => {
		const root = mkdtempSync(join(tmpdir(), "kestrel-pending-attachment-"));
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const runtime = new AgentRuntime(database, [root]);
		const session = runtime.createSession({ title: "Existing", workspaceRoot: root });
		database.saveRuntimeSession({ ...session, projectId: "pending" });
		runtime.close();
		const core = new AgentCore({ database, workspaceRoots: [root], pendingProjectIds: ["pending"] });
		try {
			database.saveRuntimeSession({ ...core.runtime.getSession(session.id), workspaceRoot: root });
			const access = core as unknown as { attachmentParts(id: string, attachments: Array<{ path: string; name: string; mediaType: string; size: number; source: "workspace" }>): unknown };
			expect(() => access.attachmentParts(session.id, [{ path: join(root, "file.txt"), name: "file.txt", mediaType: "text/plain", size: 0, source: "workspace" }])).toThrow("Workspace attachments require a task workspace");
		} finally {
			await core.close();
			rmSync(root, { recursive: true, force: true });
		}
	});
	it("recovers to idle when persisted agent state is malformed", () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		database.setState("agentState", { corrupted: true });
		const core = new AgentCore({
			database,
			now: () => "2026-07-22T15:00:00.000Z",
		});

		expect(core.snapshot().agentState).toBe("idle");
		core.close();
	});

	it("starts idle without importing development fixtures", () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const core = new AgentCore({
			database,
			now: () => "2026-07-22T15:00:00.000Z",
		});
		const snapshot = core.snapshot();

		expect(snapshot.agentState).toBe("idle");
		expect(snapshot.approvals).toEqual([]);
		expect(snapshot.memories).toEqual([]);
		expect(snapshot.activity).toEqual([]);
		expect(snapshot.connections).toEqual([
			{
				id: "files",
				name: "Selected folders",
				status: "disconnected",
				detail: "No folder access granted",
			},
		]);
		expect(snapshot.opportunity).toMatchObject({
			id: "opportunity-empty",
			status: "suggested",
			requiredApprovalLevel: 0,
		});
		core.close();
	});
});

describe("first-run read-only purpose", () => {
	const purpose = "first-run-read-only-check" as const;
	const safeTools = new Set([
		"tools.search",
		"workspace.list",
		"workspace.read",
	]);

	it("keeps the policy intersection and four-turn cap scoped to the guided run", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const requests: Array<{
			tools?: Array<{ name: string }>;
		}> = [];
		const provider: ModelProvider = {
			id: "first-run-fixture",
			defaultModel: "first-run-model",
			capabilities: {
				streaming: true,
				tools: true,
				images: false,
				audio: false,
				documents: false,
				local: true,
			},
			profileHints: { features: { reasoningLevels: true } },
			complete: async (request) => {
				requests.push(request);
				if (requests.length === 1)
					return {
						providerId: provider.id,
						model: request.model,
						text: "",
						toolCalls: [
							{
								id: "first-run-search",
								name: "tools.search",
								arguments: { query: "read_only" },
							},
						],
						usage: { inputTokens: 2, outputTokens: 1 },
						finishReason: "tool_calls",
					};
				return {
					providerId: provider.id,
					model: request.model,
					text: "One local read-only check is complete.",
					toolCalls: [],
					usage: { inputTokens: 2, outputTokens: 1 },
					finishReason: "stop",
				};
			},
		};
		const core = new AgentCore({ database, modelProviders: [provider] });
		const session = core.runtime.ensureMainSession();
		const guided = await core.handle({
			type: "runtime-run-agent",
			sessionId: session.id,
			message: "Complete the guided read-only check.",
			model: "auto",
			providerIds: ["auto"],
			maximumTurns: 12,
			purpose,
		});
		expect(guided).toMatchObject({
			ok: true,
			run: { status: "completed", maximumTurns: 4 },
		});
		const guidedTools = requests[0]?.tools?.map((tool) => tool.name) ?? [];
		expect(guidedTools).toContain("tools.search");
		expect(guidedTools.every((name) => safeTools.has(name))).toBe(true);
		expect(
			core.runtime
				.listMessages(session.id)
				.some((message) => message.role === "tool" && message.toolName === "tools.search"),
		).toBe(true);

		const ordinary = await core.handle({
			type: "runtime-run-agent",
			sessionId: session.id,
			message: "Answer this normal question.",
			model: "auto",
			providerIds: ["auto"],
		});
		expect(ordinary).toMatchObject({ ok: true, run: { status: "completed" } });
		const ordinaryTools = requests[2]?.tools?.map((tool) => tool.name) ?? [];
		expect(ordinaryTools).toContain("tools.activate");
		expect(ordinaryTools.length).toBeGreaterThan(guidedTools.length);
		await core.close();
	});

	it("rejects a forged out-of-scope model tool call without invoking it", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		let requestedTools: string[] = [];
		let callCount = 0;
		const provider: ModelProvider = {
			id: "first-run-forgery-fixture",
			defaultModel: "first-run-forgery-model",
			capabilities: {
				streaming: true,
				tools: true,
				images: false,
				audio: false,
				documents: false,
				local: true,
			},
			profileHints: { features: { reasoningLevels: true } },
			complete: async (request) => {
				callCount += 1;
				requestedTools = request.tools?.map((tool) => tool.name) ?? [];
				return {
					providerId: provider.id,
					model: request.model,
					text: callCount === 1 ? "" : "The unavailable request was rejected.",
					toolCalls:
						callCount === 1
							? [{ id: "forged-events-list", name: "events.list", arguments: {} }]
							: [],
					usage: { inputTokens: 2, outputTokens: 1 },
					finishReason: callCount === 1 ? "tool_calls" : "stop",
				};
			},
		};
		const core = new AgentCore({ database, modelProviders: [provider] });
		const session = core.runtime.ensureMainSession();
		const response = await core.handle({
			type: "runtime-run-agent",
			sessionId: session.id,
			message: "Complete the guided read-only check.",
			model: "auto",
			providerIds: ["auto"],
			purpose,
		});
		expect(response).toMatchObject({ ok: true, run: { status: "completed" } });
		expect(requestedTools).not.toContain("events.list");
		expect(database.listToolExecutions(session.id)).toEqual([]);
		expect(
			core.runtime.listMessages(session.id).some(
				(message) =>
					message.role === "tool" &&
					message.toolName === "events.list" &&
					message.content.includes("unavailable"),
			),
		).toBe(true);
		await core.close();
	});
});

describe("independent verifier contract", () => {
	it("accepts only explicit first-line pass or fail verdicts", () => {
		expect(
			parseIndependentReviewerVerdict("VERDICT: PASS\nEvidence is sufficient."),
		).toBe("passed");
		expect(
			parseIndependentReviewerVerdict("VERDICT: FAIL\nA regression test is missing."),
		).toBe("failed");
		expect(
			parseIndependentReviewerVerdict("Looks good overall."),
		).toBe("unavailable");
	});
});

describe("custom personality bounds", () => {
	it("limits custom personality registrations while retaining built-ins", () => {
		const registry = new PersonalityRegistry();
		const personality = (index: number) => ({
			id: `custom-${index}`,
			name: `Custom ${index}`,
			description: "A bounded custom personality.",
			instructions: "Keep the task within scope.",
			memoryScope: "shared" as const,
		});
		for (let index = 0; index < 100; index += 1)
			registry.register(personality(index));

		expect(registry.list()).toHaveLength(103);
		expect(() => registry.register(personality(100))).toThrow(
			"100 custom personalities",
		);
		registry.remove("custom-0");
		expect(registry.register(personality(100)).id).toBe("custom-100");
	});
});

describe("teacher scheduling vertical slice", () => {
	it("uses calendar evidence to recommend Monday and waits for approval", () => {
		const { core, email, calendar } = createCore();
		const snapshot = core.snapshot();
		expect(snapshot.approvals[0]?.recommendation).toBe("Monday looks better.");
		expect(
			snapshot.approvals[0]?.evidence.some((item) =>
				item.value.includes("Swim"),
			),
		).toBe(true);
		expect(snapshot.approvals[0]?.status).toBe("pending");
		expect(snapshot.modelRouting).toMatchObject({
			model: "auto",
			reasoningEffort: "auto",
			fastMode: "auto",
		});
		expect(snapshot.modelRouting.currentDecision).toMatchObject({
			model: "local-rules",
			reasoningEffort: "none",
			fastMode: false,
			execution: "local",
		});
		expect(email.sent.size).toBe(0);
		expect(calendar.events.size).toBe(0);
		core.close();
	});

	it("executes once after approval, verifies providers, and records memory", () => {
		const { core, email, calendar } = createCore();
		const first = core.approve("approval-teacher-monday");
		const second = core.approve("approval-teacher-monday");
		expect(email.sent.size).toBe(1);
		expect(calendar.events.size).toBe(1);
		expect(first.approvals[0]?.status).toBe("executed");
		expect(
			second.memories.some((item) => item.id === "memory-test-date-decision"),
		).toBe(true);
		expect(
			second.activity.filter((item) => item.id === "activity-email-sent"),
		).toHaveLength(1);
		core.close();
	});

	it("retrieves prior DJI context and does not repeat failed basics", () => {
		const { core } = createCore();
		const response = core.troubleshoot("RC not connected to mobile device.");
		expect(response).toContain("iOS developer beta");
		expect(response).toContain("another cable already failed");
		expect(response).not.toContain("Try another cable");
		expect(response).not.toContain("restart your phone");
		core.close();
	});
});

describe("core agent request path", () => {
	it("creates and updates persistent agent planets through the core request path", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const core = new AgentCore({
			database,
			now: () => "2026-07-22T15:00:00.000Z",
		});

		const created = await core.handle({
			type: "runtime-create-session",
			title: "Research lead",
			kind: "agent",
			planetAssetId: "saturn",
		});
		expect(created).toMatchObject({
			ok: true,
			session: {
				title: "Research lead",
				kind: "agent",
				planetAssetId: "saturn",
			},
		});
		if (!created.ok || !created.session)
			throw new Error("Persistent agent was not created.");

		const updated = await core.handle({
			type: "runtime-update-agent-planet",
			sessionId: created.session.id,
			planetAssetId: "mars",
		});
		expect(updated).toMatchObject({
			ok: true,
			session: {
				id: created.session.id,
				kind: "agent",
				planetAssetId: "mars",
			},
		});

		const listed = await core.handle({ type: "runtime-list-sessions" });
		if (!listed.ok) throw new Error("Runtime sessions could not be listed.");
		expect(listed.sessions?.find((session) => session.id === created.session!.id)).toMatchObject({
			id: created.session.id,
			kind: "agent",
			planetAssetId: "mars",
		});
		await core.close();
	});

	it("turns model and provider auto-selection into an audited routed run", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		let received:
			| { model: string; reasoningEffort?: string; serviceTier?: string }
			| undefined;
		const provider: ModelProvider = {
			id: "routed-provider",
			defaultModel: "routed-model",
			capabilities: {
				streaming: true,
				tools: true,
				images: false,
				audio: false,
				documents: false,
				local: false,
			},
			profileHints: { features: { reasoningLevels: true } },
			complete: async (request) => {
				received = request;
				return {
					providerId: "routed-provider",
					model: request.model,
					text: "Routed",
					toolCalls: [],
					usage: { inputTokens: 2, outputTokens: 1 },
					finishReason: "stop",
				};
			},
		};
		const core = new AgentCore({
			database,
			modelProviders: [provider],
			now: () => "2026-07-22T15:00:00.000Z",
		});
		const session = core.runtime.ensureMainSession();
		const response = await core.handle({
			type: "runtime-run-agent",
			sessionId: session.id,
			message: "Review this repository architecture",
			model: "auto",
			providerIds: ["auto"],
		});
		expect(response).toMatchObject({
			ok: true,
			routing: {
				model: "routed-model",
				providerId: "routed-provider",
				reasoningEffort: "medium",
			},
			run: {
				model: "routed-model",
				providerIds: ["routed-provider"],
				reasoningEffort: "medium",
				status: "completed",
			},
		});
		expect(received).toMatchObject({
			model: "routed-model",
			reasoningEffort: "medium",
		});
		await core.close();
	});

	it("generates a New Tab greeting from bounded presence labels only", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		let received:
			| {
					messages: Array<{
						role: string;
						content: Array<{ type: string; text?: string }>;
					}>;
				}
			| undefined;
		const provider: ModelProvider = {
			id: "greeting-provider",
			defaultModel: "greeting-model",
			capabilities: {
				streaming: true,
				tools: true,
				images: false,
				audio: false,
				documents: false,
				local: false,
			},
			profileHints: { features: { reasoningLevels: true } },
			complete: async (request) => {
				received = request;
				return {
					providerId: "greeting-provider",
					model: request.model,
					text: "Up this late again, Arnav?",
					toolCalls: [],
					usage: { inputTokens: 40, outputTokens: 7 },
					finishReason: "stop",
				};
			},
		};
		const core = new AgentCore({
			database,
			modelProviders: [provider],
			now: () => "2026-07-22T15:00:00.000Z",
		});
		const mainSession = core.runtime.ensureMainSession();
		const messagesBefore = core.runtime.listMessages(mainSession.id).length;
		const response = await core.handle({
			type: "new-tab-greeting",
			firstName: "Arnav",
			currentTimeOfDay: "late-night",
			usualVisitTime: "early-morning",
			visitFrequency: "regular",
			todayVisit: "returning-today",
		});

		expect(response).toMatchObject({
			ok: true,
			newTabGreeting: "Up this late again, Arnav?",
			routing: { model: "greeting-model" },
		});
		const userMessage = received?.messages.find(
			(message) => message.role === "user",
		);
		expect(userMessage?.content[0]?.text).toContain('First name: "Arnav"');
		expect(userMessage?.content[0]?.text).toContain(
			"Visit frequency: regular",
		);
		expect(userMessage?.content[0]?.text).not.toMatch(
			/example\.com|Project notes|https?:\/\/|@/i,
		);
		expect(core.runtime.listMessages(mainSession.id)).toHaveLength(messagesBefore);
		await core.close();
	});

	it("uses an AI-generated label for each tab cluster without sending full URLs", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		let received:
			| {
					messages: Array<{
						role: string;
						content: Array<{ type: string; text?: string }>;
					}>;
			  }
			| undefined;
		const groups = [
			{
				id: "tab-folder-00000000-0000-0000-0000-000000000001",
				fallbackName: "Work",
				tabs: [{ title: "Product launch roadmap", host: "notion.so" }],
			},
			{
				id: "tab-folder-00000000-0000-0000-0000-000000000002",
				fallbackName: "Research",
				tabs: [{ title: "Browser automation paper", host: "google.com" }],
			},
		];
		const provider: ModelProvider = {
			id: "tab-label-provider",
			defaultModel: "tab-label-model",
			capabilities: {
				streaming: true,
				tools: false,
				images: false,
				audio: false,
				documents: false,
				local: false,
			},
			profileHints: { features: { reasoningLevels: true } },
			complete: async (request) => {
				received = request;
				return {
					providerId: "tab-label-provider",
					model: request.model,
					text: JSON.stringify([
						{ id: groups[0]!.id, name: "Product launch" },
						{ id: groups[1]!.id, name: "Browser research" },
					]),
					toolCalls: [],
					usage: { inputTokens: 40, outputTokens: 12 },
					finishReason: "stop",
				};
			},
		};
		const core = new AgentCore({
			database,
			modelProviders: [provider],
			now: () => "2026-07-22T15:00:00.000Z",
		});

		const response = await core.handle({
			type: "browser-name-tab-folders",
			groups,
		});

		expect(response).toEqual({
			ok: true,
			browserTabFolderNames: [
				{ id: groups[0]!.id, name: "Product launch" },
				{ id: groups[1]!.id, name: "Browser research" },
			],
		});
		const userPrompt = received?.messages.find(
			(message) => message.role === "user",
		)?.content[0]?.text;
		expect(userPrompt).toContain("notion.so");
		expect(userPrompt).not.toContain("https://");
		expect(userPrompt).not.toContain("Product launch roadmap?full-url");
		await core.close();
	});

	it("falls back to deterministic cluster labels when AI output is unsafe", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const provider: ModelProvider = {
			id: "unsafe-tab-label-provider",
			defaultModel: "unsafe-tab-label-model",
			capabilities: {
				streaming: true,
				tools: false,
				images: false,
				audio: false,
				documents: false,
				local: false,
			},
			complete: async (request) => ({
				providerId: "unsafe-tab-label-provider",
				model: request.model,
				text: JSON.stringify([
					{
						id: "tab-folder-00000000-0000-0000-0000-000000000003",
						name: "https://not-a-folder.example",
					},
				]),
				toolCalls: [],
				usage: { inputTokens: 10, outputTokens: 4 },
				finishReason: "stop",
			}),
		};
		const core = new AgentCore({
			database,
			modelProviders: [provider],
			now: () => "2026-07-22T15:00:00.000Z",
		});

		const response = await core.handle({
			type: "browser-name-tab-folders",
			groups: [
				{
					id: "tab-folder-00000000-0000-0000-0000-000000000003",
					fallbackName: "Development",
					tabs: [{ title: "Repository issues", host: "github.com" }],
				},
			],
		});

		expect(response).toEqual({
			ok: true,
			browserTabFolderNames: [
				{
					id: "tab-folder-00000000-0000-0000-0000-000000000003",
					name: "Development",
				},
			],
		});
		await core.close();
	});

	it("passes a manual thinking level through to the selected provider", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		let received: { model?: string; reasoningEffort?: string } | undefined;
		const provider: ModelProvider = {
			id: "openai",
			defaultModel: "gpt-5.6-terra",
			capabilities: {
				streaming: true,
				tools: true,
				images: false,
				audio: false,
				documents: false,
				local: false,
			},
			complete: async (request) => {
				received = request;
				return {
					providerId: "openai",
					model: request.model,
					text: "ok",
					toolCalls: [],
					usage: { inputTokens: 2, outputTokens: 1 },
					finishReason: "stop",
				};
			},
		};
		const core = new AgentCore({
			database,
			modelProviders: [provider],
			now: () => "2026-07-22T15:00:00.000Z",
		});
		const session = core.runtime.ensureMainSession();
		const response = await core.handle({
			type: "runtime-run-agent",
			sessionId: session.id,
			message: "Plan the demo",
			model: "gpt-5.6-luna",
			providerIds: ["openai"],
			reasoningEffort: "low",
		});
		expect(response).toMatchObject({
			ok: true,
			run: {
				model: "gpt-5.6-luna",
				providerIds: ["openai"],
				reasoningEffort: "low",
			},
		});
		expect(received).toMatchObject({
			model: "gpt-5.6-luna",
			reasoningEffort: "low",
		});
		await core.close();
	});

	it("routes automatic image work only to providers with image capability", async () => {
		const root = mkdtempSync(join(tmpdir(), "kestrel-core-auto-image-"));
		writeFileSync(join(root, "diagram.png"), Buffer.from("image fixture"));
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const calls: string[] = [];
		const makeProvider = (id: string, images: boolean): ModelProvider => ({
			id,
			defaultModel: `${id}-model`,
			capabilities: {
				streaming: true,
				tools: true,
				images,
				audio: false,
				documents: false,
				local: id === "vision",
			},
			...(images
				? {
						profileHints: {
							capabilities: { image_understanding: 0.98, reliability: 0.95 },
						},
					}
				: {}),
			complete: async (request) => {
				calls.push(id);
				return {
					providerId: id,
					model: request.model,
					text: id,
					toolCalls: [],
					usage: { inputTokens: 2, outputTokens: 1 },
					finishReason: "stop",
				};
			},
		});
		const core = new AgentCore({
			database,
			workspaceRoots: [root],
			modelProviders: [
				makeProvider("text", false),
				makeProvider("vision", true),
			],
			now: () => "2026-07-22T15:00:00.000Z",
		});
		const session = core.runtime.ensureMainSession();
		const response = await core.handle({
			type: "runtime-run-agent",
			sessionId: session.id,
			message: "Describe this diagram.",
			model: "auto",
			providerIds: ["auto"],
			attachments: [
				{
					path: join(root, "diagram.png"),
					name: "diagram.png",
					mediaType: "image/png",
					size: 13,
				},
			],
		});
		expect(response).toMatchObject({
			ok: true,
			run: { model: "vision-model", providerIds: ["vision"] },
		});
		expect(calls).toEqual(["vision"]);
		await core.close();
		rmSync(root, { recursive: true, force: true });
	});

	it("feeds a completed provider's quota telemetry into the next automatic route", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const provider: ModelProvider = {
			id: "quota-account",
			defaultModel: "quota-model",
			capabilities: {
				streaming: true,
				tools: true,
				images: false,
				audio: false,
				documents: false,
				local: false,
			},
			profileHints: {
				capabilities: { writing: 0.9, reliability: 0.95 },
				features: { reasoningLevels: true },
			},
			complete: async (request) => ({
				providerId: "quota-account",
				model: request.model,
				text: "A compact answer.",
				toolCalls: [],
				usage: { inputTokens: 2, outputTokens: 1 },
				finishReason: "stop",
				quota: {
					confidence: "exact",
					remainingFraction: 0.2,
					resetAt: "2026-07-23T15:00:00.000Z",
				},
			}),
		};
		const core = new AgentCore({
			database,
			modelProviders: [provider],
			now: () => "2026-07-22T15:00:00.000Z",
		});
		const session = core.runtime.ensureMainSession();
		for (let run = 0; run < 2; run += 1)
			await core.handle({
				type: "runtime-run-agent",
				sessionId: session.id,
				message: "Summarize this note in one sentence.",
				model: "auto",
				providerIds: ["auto"],
			});

		expect(core.accountAvailability.snapshot()).toContainEqual(
			expect.objectContaining({
				endpointId: "quota-account",
				quotaConfidence: "exact",
				remainingFraction: 0.2,
				resetAt: "2026-07-23T15:00:00.000Z",
			}),
		);
		await core.close();
	});

	it("requires an independent reviewer before accepting a consequential automatic result", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const calls: string[] = [];
		const makeProvider = (
			id: string,
			capabilities: Record<string, number>,
		): ModelProvider => ({
			id,
			defaultModel: `${id}-model`,
			capabilities: {
				streaming: true,
				tools: true,
				images: false,
				audio: false,
				documents: false,
				local: false,
			},
			profileHints: { capabilities, features: { reasoningLevels: true } },
			probe: async () => undefined,
			complete: async (request) => {
				calls.push(id);
				return {
					providerId: id,
					model: request.model,
					text:
						id === "reviewer"
							? "VERDICT: PASS\nThe result is supported by the available evidence."
							: `${id} result`,
					toolCalls: [],
					usage: { inputTokens: 3, outputTokens: 1 },
					finishReason: "stop",
				};
			},
		});
		const core = new AgentCore({
			database,
			modelProviders: [
				makeProvider("primary", {
					coding: 0.99,
					backend_architecture: 0.99,
					reliability: 0.98,
				}),
				makeProvider("reviewer", { code_review: 0.99, reliability: 0.99 }),
			],
			now: () => "2026-07-22T15:00:00.000Z",
		});
		const session = core.runtime.ensureMainSession();
		const response = await core.handle({
			type: "runtime-run-agent",
			sessionId: session.id,
			message: "Implement this production backend architecture change.",
			model: "auto",
			providerIds: ["auto"],
		});
		expect(response).toMatchObject({ ok: true, run: { status: "completed" } });
		expect(calls).toEqual(["primary", "reviewer"]);
		expect(core.routingOutcomes.list()).toContainEqual(
			expect.objectContaining({ verifierStatus: "passed", success: true }),
		);
		await core.close();
	});

	it("preserves a completed automatic result when the optional verifier is unavailable", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const calls: string[] = [];
		const makeProvider = (
			id: string,
			capabilities: Record<string, number>,
		): ModelProvider => ({
			id,
			defaultModel: `${id}-model`,
			capabilities: {
				streaming: true,
				tools: true,
				images: false,
				audio: false,
				documents: false,
				local: false,
			},
			profileHints: { capabilities, features: { reasoningLevels: true } },
			...(id === "reviewer" ? {} : { probe: async () => undefined }),
			complete: async (request) => {
				calls.push(id);
				const isVerifierRun = request.messages.some(
					(message) =>
						message.content.some(
							(part) =>
								part.type === "text" &&
								part.text.startsWith("Review the completed agent result"),
						),
				);
				if (isVerifierRun)
					throw new Error("Independent reviewer is temporarily unavailable.");
				return {
					providerId: id,
					model: request.model,
					text: "Completed executor result.",
					toolCalls: [],
					usage: { inputTokens: 3, outputTokens: 1 },
					finishReason: "stop",
				};
			},
		});
		const core = new AgentCore({
			database,
			modelProviders: [
				makeProvider("primary", {
					coding: 0.99,
					backend_architecture: 0.99,
					reliability: 0.98,
				}),
				makeProvider("reviewer", { code_review: 0.99, reliability: 0.99 }),
			],
			now: () => "2026-07-22T15:00:00.000Z",
		});
		const session = core.runtime.ensureMainSession();
		const response = await core.handle({
			type: "runtime-run-agent",
			sessionId: session.id,
			message: "Implement this production backend architecture change.",
			model: "auto",
			providerIds: ["auto"],
		});

		expect(response).toMatchObject({
			ok: true,
			run: { status: "completed" },
			messages: [{ content: "Completed executor result." }],
		});
		expect(calls).toEqual(["primary"]);
		expect(core.routingOutcomes.list()).toContainEqual(
			expect.objectContaining({ verifierStatus: "unavailable", success: true }),
		);
		await core.close();
	});

	it("applies one verifier-requested correction through the preserved automatic run", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const calls: string[] = [];
		let repairSawVerifierFeedback = false;
		const makeProvider = (
			id: string,
			capabilities: Record<string, number>,
		): ModelProvider => ({
			id,
			defaultModel: `${id}-model`,
			capabilities: {
				streaming: true,
				tools: true,
				images: false,
				audio: false,
				documents: false,
				local: false,
			},
			profileHints: { capabilities, features: { reasoningLevels: true } },
			probe: async () => undefined,
			complete: async (request) => {
				calls.push(id);
				if (id === "repair")
					repairSawVerifierFeedback = request.messages
						.flatMap((message) => message.content)
						.some(
							(part) =>
								part.type === "text" &&
								part.text.includes(
									"The initial answer lacks the required validation evidence.",
								),
						);
				return {
					providerId: id,
					model: request.model,
					text:
						id === "reviewer"
							? "VERDICT: FAIL\nThe initial answer lacks the required validation evidence."
							: id === "repair"
								? "Corrected answer with the requested validation evidence."
								: "Initial answer without validation evidence.",
					toolCalls: [],
					usage: { inputTokens: 3, outputTokens: 1 },
					finishReason: "stop",
				};
			},
		});
		const core = new AgentCore({
			database,
			modelProviders: [
				makeProvider("primary", {
					coding: 0.99,
					backend_architecture: 0.99,
					complex_reasoning: 0.99,
					reliability: 0.99,
				}),
				makeProvider("reviewer", {
					code_review: 0.99,
					reliability: 0.99,
				}),
				makeProvider("repair", {
					coding: 0.96,
					backend_architecture: 0.96,
					complex_reasoning: 0.96,
					reliability: 0.96,
				}),
			],
			now: () => "2026-07-22T15:00:00.000Z",
		});
		const session = core.runtime.ensureMainSession();
		const response = await core.handle({
			type: "runtime-run-agent",
			sessionId: session.id,
			message: "Implement this production backend architecture change.",
			model: "auto",
			providerIds: ["auto"],
		});

		expect(response).toMatchObject({
			ok: true,
			run: { status: "completed", model: "repair-model", refusalRecoveryCount: 1 },
			messages: [
				{ content: "Corrected answer with the requested validation evidence." },
			],
		});
		expect(calls).toEqual(["primary", "reviewer", "repair"]);
		expect(repairSawVerifierFeedback).toBe(true);
		expect(database.listAgentRuns(session.id)).toHaveLength(1);
		expect(core.routingOutcomes.list()).toContainEqual(
			expect.objectContaining({
				verifierStatus: "failed",
				escalated: true,
				success: true,
			}),
		);
		await core.close();
	});

	it("updates the same durable working task after an approval resume", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		let calls = 0;
		const core = new AgentCore({ database, seedDevelopmentFixtures: false, modelProviders: [{
			id: "resume-fixture", capabilities: { streaming: false, tools: true, images: false, audio: false, documents: false, local: true },
			complete: async request => ({ providerId: "resume-fixture", model: request.model, text: ++calls === 1 ? "" : "Fixture action completed.",
				toolCalls: calls === 1 ? [{ id: "fixture-call", name: "fixture.write", arguments: {} }] : [],
				usage: { inputTokens: 1, outputTokens: 1 }, finishReason: calls === 1 ? "tool_calls" : "stop" }),
		}] });
		try {
			core.runtime.registerExternalTool({ descriptor: { name: "fixture.write", title: "Synthetic action", description: "An in-memory test action", category: "memory", riskLevel: "sensitive", readOnly: false, requiresWorkspace: false, source: "builtin", tags: [] }, inputSchema: { type: "object", properties: {}, additionalProperties: false }, execute: () => ({ changed: true }) });
			const session = core.runtime.createSession({ title: "Resume fixture", kind: "agent", allowedTools: ["fixture.write"] });
			const waiting = await core.handle({ type: "runtime-run-agent", sessionId: session.id, message: "Use fixture.write once.", model: "fixture-model", providerIds: ["resume-fixture"] });
			expect(waiting).toMatchObject({ ok: true, run: { status: "waiting_approval" } });
			if (!waiting.ok || !waiting.run?.workingTaskId) throw new Error("Run/task link missing");
			const taskId = waiting.run.workingTaskId;
			expect(database.getWorkingTask(taskId)?.status).toBe("waiting");
			const other = core.runtime.createSession({ title: "Other owner", kind: "agent" });
			await expect(core.agentLoop.run({ sessionId: other.id, workingTaskId: taskId, model: "fixture-model", providerIds: ["resume-fixture"], userContent: [{ type: "text", text: "Use another task" }] })).rejects.toThrow(/does not belong/);
			const resumed = await core.handle({ type: "runtime-resume-agent", runId: waiting.run.id, approvalDecision: "approved" });
			expect(resumed).toMatchObject({ ok: true, run: { status: "completed", workingTaskId: taskId } });
			const pendingExecution = waiting.ok ? waiting.execution : undefined;
			expect(pendingExecution).toMatchObject({ status: "blocked", output: { approvalRequired: true } });
			expect(database.getToolExecution(pendingExecution!.id)).toMatchObject({ status: "cancelled", error: "The approved one-time grant was consumed." });
			const verifiedExecution = database.listToolExecutions(session.id, "fixture.write").find((execution) => execution.status === "verified");
			expect(verifiedExecution).toBeDefined();
			expect(database.getActionReceiptForExecution(pendingExecution!.id)?.approval).toEqual({ required: true, result: "approved_once" });
			expect(database.getActionReceiptForExecution(verifiedExecution!.id)?.approval).toEqual({ required: true, result: "approved_once" });
			expect(database.getWorkingTask(taskId)).toMatchObject({ status: "completed", outcomeSummary: "Fixture action completed.", evidence: expect.arrayContaining([{ type: "run", id: waiting.run.id, label: "Agent execution" }]) });
			expect(database.listWorkingTasks({ sessionId: session.id, includeCompleted: true })).toHaveLength(1);
			expect(calls).toBe(2);
		} finally { await core.close(); }
	});

	it("creates natural-language schedules through the public request contract", async () => {
		const { core } = createCore();
		const session = core.runtime.ensureMainSession();
		expect(
			await core.handle({
				type: "orchestration-schedule",
				sessionId: session.id,
				title: "Morning review",
				prompt: "Review pending work",
				model: "local",
				providerIds: ["ollama"],
				expression: "tomorrow at 9 am",
			}),
		).toMatchObject({
			ok: true,
			jobs: [
				{
					title: "Morning review",
					status: "pending",
					schedule: { kind: "once", nextRunAt: "2026-07-23T09:00:00.000Z" },
				},
			],
		});
		expect(await core.handle({ type: "orchestration-list" })).toMatchObject({
			ok: true,
			jobs: [{ title: "Morning review" }],
		});
		await core.close();
	});

	it("exposes explicit desktop memory correction and user-model review controls", async () => {
		const { core } = createCore();
		const remembered = await core.handle({
			type: "memory-remember",
			memoryType: "project",
			content: "Deploy from ops.md",
			sensitivity: "personal",
			sourceId: "desktop-user",
		});
		expect(remembered).toMatchObject({
			ok: true,
			memories: [{ content: "Deploy from ops.md", userConfirmed: true }],
		});
		if (!remembered.ok || !remembered.memories?.[0])
			throw new Error("Memory was not returned.");
		expect(
			await core.handle({
				type: "memory-correct",
				id: remembered.memories[0].id,
				content: "Deploy from RELEASE.md",
				memoryType: "project",
				sensitivity: "sensitive",
			}),
		).toMatchObject({
			ok: true,
			memories: [
				{ content: "Deploy from RELEASE.md", sourceType: "user-correction" },
			],
		});
		const proposed = core.userModel.propose({
			kind: "boundary",
			key: "external-messages",
			value: "Always ask first",
			sourceIds: ["desktop-user"],
			confidence: 1,
			sensitivity: "normal",
		});
		expect(await core.handle({ type: "memory-user-model-list" })).toMatchObject(
			{ ok: true, userModelFacts: [{ id: proposed.id, status: "proposed" }] },
		);
		expect(
			await core.handle({
				type: "memory-user-model-review",
				id: proposed.id,
				decision: "confirm",
			}),
		).toMatchObject({ ok: true, userModelFacts: [{ status: "confirmed" }] });
		expect(core.userModel.promptContext()).toContain("Always ask first");
		await core.close();
	});

	it("reports memory recall status and injects life context even when timeline capture is disabled", async () => {
		const root = mkdtempSync(join(tmpdir(), "kestrel-core-memory-inject-"));
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		let receivedSystem = "";
		const provider: ModelProvider = {
			id: "memory-provider",
			capabilities: {
				streaming: true,
				tools: true,
				images: false,
				audio: false,
				documents: false,
				local: true,
			},
			complete: async (request) => {
				const system = request.messages.find(
					(message) => message.role === "system",
				)?.content;
				receivedSystem =
					typeof system === "string"
						? system
						: Array.isArray(system)
							? system
									.filter((part) => part.type === "text")
									.map((part) => part.text)
									.join("\n")
							: "";
				return {
					providerId: "memory-provider",
					model: request.model,
					text: "Acknowledged.",
					toolCalls: [],
					usage: { inputTokens: 3, outputTokens: 2 },
					finishReason: "stop",
				};
			},
		};
		const core = new AgentCore({
			database,
			workspaceRoots: [root],
			modelProviders: [provider],
			now: () => "2026-07-22T15:00:00.000Z",
		});
		core.lifeContext.memory.remember({
			type: "project",
			content: "The launch brief is due Friday.",
			structuredData: { category: "deadlines" },
			sourceIds: ["message-deadline"],
			sourceType: "direct-user-statement",
			confidence: 1,
			importance: 0.9,
			sensitivity: "personal",
			entityIds: [],
			userConfirmed: true,
			inferred: false,
			confirmationStatus: "explicit",
		});
		const fact = core.userModel.propose({
			kind: "preference",
			key: "tone",
			value: "Keep updates concise",
			sourceIds: ["desktop-user"],
			confidence: 1,
			sensitivity: "normal",
		});
		core.userModel.review(fact.id, "confirm");
		// Disabling automatic timeline capture is not a request to stop using
		// explicit memories that the user already chose to retain.
		core.memorySubstrate.setCaptureEnabled(false);
		expect(core.snapshot().memoryRecall).toMatchObject({
			chatInjection: "active",
			activeMemories: 1,
			confirmedPreferences: 1,
			explicitCapture: true,
			personalityScope: "shared",
			useSharedContext: true,
		});
		const sessions = await core.handle({ type: "runtime-list-sessions" });
		if (!sessions.ok || !sessions.sessions?.[0])
			throw new Error("Main session missing");
		await core.handle({
			type: "runtime-run-agent",
			sessionId: sessions.sessions[0].id,
			message: "Help me plan the launch brief",
			model: "memory-model",
			providerIds: ["memory-provider"],
		});
		expect(receivedSystem).toContain("Selected memory documents");
		expect(receivedSystem).toContain("launch brief is due Friday");
		expect(receivedSystem).toContain("User-confirmed context");
		expect(receivedSystem).toContain("Keep updates concise");
		const runResult = await core.handle({
			type: "runtime-list-messages",
			sessionId: sessions.sessions[0].id,
		});
		if (!runResult.ok || !runResult.messages?.length)
			throw new Error("Expected assistant message with recall receipt.");
		const assistant = runResult.messages.find(
			(message) => message.role === "assistant",
		);
		expect(assistant?.memoryRecallReceipt).toEqual({
			memoryCount: 1,
			preferenceCount: 1,
		});
		await core.close();
		rmSync(root, { recursive: true, force: true });
	});

	it("runs a configured provider through the durable agent loop", async () => {
		const root = mkdtempSync(join(tmpdir(), "kestrel-core-loop-"));
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const provider: ModelProvider = {
			id: "test-provider",
			capabilities: {
				streaming: true,
				tools: true,
				images: false,
				audio: false,
				documents: false,
				local: true,
			},
			complete: async (request) => ({
				providerId: "test-provider",
				model: request.model,
				text: "The configured provider path is working.",
				toolCalls: [],
				usage: { inputTokens: 4, outputTokens: 7 },
				finishReason: "stop",
			}),
		};
		const core = new AgentCore({
			database,
			workspaceRoots: [root],
			modelProviders: [provider],
			now: () => "2026-07-22T15:00:00.000Z",
		});
		const sessions = await core.handle({ type: "runtime-list-sessions" });
		if (!sessions.ok || !sessions.sessions?.[0])
			throw new Error("Main session missing");
		const response = await core.handle({
			type: "runtime-run-agent",
			sessionId: sessions.sessions[0].id,
			message: "Prove the model path.",
			model: "test-model",
			providerIds: ["test-provider"],
		});
		expect(response).toMatchObject({
			ok: true,
			run: { status: "completed" },
			messages: [
				{
					role: "assistant",
					content: "The configured provider path is working.",
				},
			],
		});
		expect(
			await core.handle({
				type: "runtime-session-usage",
				sessionId: sessions.sessions[0].id,
			}),
		).toMatchObject({
			ok: true,
			usage: {
				runs: 1,
				modelCalls: 1,
				inputTokens: 4,
				outputTokens: 7,
				estimatedCostUsd: 0.000039,
				compactedMessages: 0,
			},
		});
		const policyResponse = await core.handle({
			type: "runtime-get-usage-policy",
		});
		expect(policyResponse).toMatchObject({
			ok: true,
			usagePolicy: { dailyBudgetUsd: 25, maximumConcurrentCalls: 4 },
		});
		if (!policyResponse.ok || !policyResponse.usagePolicy)
			throw new Error("Usage policy missing");
		expect(
			await core.handle({
				type: "runtime-set-usage-policy",
				policy: { ...policyResponse.usagePolicy, dailyBudgetUsd: 12 },
			}),
		).toMatchObject({ ok: true, usagePolicy: { dailyBudgetUsd: 12 } });
		core.close();
		rmSync(root, { recursive: true, force: true });
	});

	it("ignores malformed persisted compaction counts in session usage", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const core = new AgentCore({
			database,
			now: () => "2026-07-22T15:00:00.000Z",
		});
		const session = core.runtime.ensureMainSession();
		database.saveAgentRun({
			id: "run-malformed-compaction",
			sessionId: session.id,
			model: "model",
			providerIds: ["provider"],
			status: "completed",
			turn: 1,
			createdAt: "2026-07-22T15:00:00.000Z",
			updatedAt: "2026-07-22T15:00:00.000Z",
		});
		database.setPrivateState("agent-run-compaction.run-malformed-compaction", {
			removedMessages: "many",
		});

		const response = await core.handle({
			type: "runtime-session-usage",
			sessionId: session.id,
		});

		expect(response).toMatchObject({
			ok: true,
			usage: { compactedMessages: 0 },
		});
		await core.close();
	});

	it("persists a user-selected communication personality without changing safety policy", async () => {
		const { core } = createCore();
		const response = await core.handle({
			type: "set-personality",
			personalityId: "concise",
		});
		expect(response).toMatchObject({
			ok: true,
			snapshot: { personality: { selectedId: "concise" } },
		});
		expect(
			core.snapshot().personality.available.map((item) => item.id),
		).toEqual(["pragmatic", "friendly", "concise"]);
		core.close();
	});

	it("persists custom agents and enforces their model, provider, tool, and memory scopes", async () => {
		const root = mkdtempSync(join(tmpdir(), "kestrel-custom-agent-"));
		writeFileSync(join(root, "README.md"), "custom agent fixture\n");
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		let inspected = false;
		const provider: ModelProvider = {
			id: "scoped-provider",
			capabilities: {
				streaming: false,
				tools: true,
				images: false,
				audio: false,
				documents: false,
				local: true,
			},
			complete: async (request) => {
				expect(request.model).toBe("scoped-model");
				expect(request.tools?.map((tool) => tool.name)).toEqual([
					"workspace.read",
				]);
				expect(JSON.stringify(request.messages)).not.toContain(
					"private shared preference",
				);
				inspected = true;
				return {
					providerId: "scoped-provider",
					model: request.model,
					text: "Scoped agent complete.",
					toolCalls: [],
					usage: { inputTokens: 2, outputTokens: 2 },
					finishReason: "stop",
				};
			},
		};
		const core = new AgentCore({
			database,
			workspaceRoots: [root],
			modelProviders: [provider],
		});
		const fact = core.userModel.propose({
			kind: "preference",
			key: "private",
			value: "private shared preference",
			sourceIds: ["user"],
			confidence: 1,
			sensitivity: "normal",
		});
		core.userModel.review(fact.id, "confirm");
		const created = await core.handle({
			type: "create-personality",
			personality: {
				id: "reader",
				name: "Reader",
				description: "Read-only isolated agent",
				instructions: "Inspect precisely.",
				preferredModel: "scoped-model",
				providerIds: ["scoped-provider"],
				toolNames: ["workspace.read"],
				memoryScope: "isolated",
			},
		});
		expect(
			created.ok &&
				created.snapshot?.personality.available.find(
					(item) => item.id === "reader",
				),
		).toMatchObject({ id: "reader", builtin: false, memoryScope: "isolated" });
		await core.handle({ type: "set-personality", personalityId: "reader" });
		const session = core.runtime.ensureMainSession();
		expect(
			await core.handle({
				type: "runtime-run-agent",
				sessionId: session.id,
				message: "Inspect",
				model: "ignored",
				providerIds: ["ignored"],
			}),
		).toMatchObject({
			ok: true,
			run: {
				model: "scoped-model",
				providerIds: ["scoped-provider"],
				toolScope: ["workspace.read"],
			},
		});
		expect(inspected).toBe(true);
		const encrypted = database.db
			.prepare(
				"SELECT value_ciphertext FROM private_runtime_state WHERE key = ?",
			)
			.get("runtime.custom-personalities") as { value_ciphertext: string };
		expect(encrypted.value_ciphertext).not.toContain("Inspect precisely");
		expect(
			await core.handle({
				type: "remove-personality",
				personalityId: "reader",
			}),
		).toMatchObject({
			ok: true,
			snapshot: { personality: { selectedId: "pragmatic" } },
		});
		core.close();
		rmSync(root, { recursive: true, force: true });
	});

	it("streams a configured provider and contains selected attachments to the task workspace", async () => {
		const root = mkdtempSync(join(tmpdir(), "kestrel-core-attachment-"));
		const externalRoot = mkdtempSync(join(tmpdir(), "kestrel-core-external-"));
		writeFileSync(join(root, "context.txt"), "bounded attachment context\n");
		writeFileSync(join(externalRoot, "external.txt"), "validated external context\n");
		writeFileSync(
			join(root, "clip.mp4"),
			Buffer.from("0000002066747970", "hex"),
		);
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const deltas: string[] = [];
		let received = "";
		const provider: ModelProvider = {
			id: "attachment-provider",
			capabilities: {
				streaming: true,
				tools: true,
				images: true,
				audio: true,
				documents: true,
				video: true,
				local: true,
			},
			complete: async (request, call) => {
				received = JSON.stringify(request.messages);
				call?.onEvent?.({ type: "text_delta", delta: "streamed" });
				return {
					providerId: "attachment-provider",
					model: request.model,
					text: "streamed",
					toolCalls: [],
					usage: { inputTokens: 3, outputTokens: 1 },
					finishReason: "stop",
				};
			},
		};
		const core = new AgentCore({
			database,
			workspaceRoots: [root],
			modelProviders: [provider],
			onAgentTextDelta: (event) =>
				deltas.push(`${event.streamId}:${event.delta}`),
		});
		const session = core.runtime.ensureMainSession();
		expect(await core.handle({ type: "runtime-list-providers" })).toMatchObject(
			{
				ok: true,
				providers: [
					{
						id: "attachment-provider",
						capabilities: { documents: true, video: true },
					},
					{ id: "auto", capabilities: { documents: true, video: true } },
				],
			},
		);
		expect(
			await core.handle({
				type: "runtime-run-agent",
				sessionId: session.id,
				message: "Use the attachment",
				model: "fixture",
				providerIds: ["attachment-provider"],
				streamId: "desktop-stream",
				attachments: [
					{
						path: join(root, "context.txt"),
						name: "context.txt",
						mediaType: "text/plain",
						size: 27,
					},
				],
			}),
		).toMatchObject({ ok: true, run: { status: "completed" } });
		expect(received).toContain("bounded attachment context");
		expect(
			await core.handle({
				type: "runtime-run-agent",
				sessionId: session.id,
				message: "Use the explicitly opened external file",
				model: "fixture",
				providerIds: ["attachment-provider"],
				attachments: [
					{
						path: join(externalRoot, "external.txt"),
						name: "external.txt",
						mediaType: "text/plain",
						size: 28,
						source: "external",
					},
				],
			}),
		).toMatchObject({ ok: true, run: { status: "completed" } });
		expect(received).toContain("validated external context");
		expect(
			await core.handle({
				type: "runtime-run-agent",
				sessionId: session.id,
				message: "Inspect the clip",
				model: "fixture",
				providerIds: ["attachment-provider"],
				attachments: [
					{
						path: join(root, "clip.mp4"),
						name: "clip.mp4",
						mediaType: "video/mp4",
						size: 8,
					},
				],
			}),
		).toMatchObject({ ok: true, run: { status: "completed" } });
		expect(received).toContain('"type":"video"');
		expect(received).toContain('"mediaType":"video/mp4"');
		expect(deltas).toEqual(["desktop-stream:streamed"]);
		expect(
			await core.handle({
				type: "runtime-run-agent",
				sessionId: session.id,
				message: "Read outside",
				model: "fixture",
				providerIds: ["attachment-provider"],
				attachments: [
					{
						path: "/etc/hosts",
						name: "hosts",
						mediaType: "text/plain",
						size: 1,
					},
				],
			}),
		).toMatchObject({
			ok: false,
			error: "Attachment escapes the task workspace.",
		});
		await core.close();
		rmSync(root, { recursive: true, force: true });
		rmSync(externalRoot, { recursive: true, force: true });
	});

	it("cancels an active desktop model stream by its stream ID", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		let started!: () => void;
		const began = new Promise<void>((resolve) => {
			started = resolve;
		});
		const provider: ModelProvider = {
			id: "slow-provider",
			capabilities: {
				streaming: true,
				tools: false,
				images: false,
				audio: false,
				documents: false,
				local: true,
			},
			complete: async (_request, call) =>
				new Promise((_resolve, reject) => {
					started();
					call?.signal?.addEventListener(
						"abort",
						() => reject(call.signal?.reason),
						{ once: true },
					);
				}),
		};
		const core = new AgentCore({ database, modelProviders: [provider] });
		const session = core.runtime.ensureMainSession();
		const running = core.handle({
			type: "runtime-run-agent",
			sessionId: session.id,
			message: "Wait",
			model: "fixture",
			providerIds: ["slow-provider"],
			streamId: "cancel-me",
		});
		await began;
		expect(
			await core.handle({
				type: "runtime-cancel-stream",
				streamId: "cancel-me",
			}),
		).toMatchObject({ ok: true, answer: "Cancellation requested." });
		expect(await running).toMatchObject({
			ok: false,
			error: "Cancelled by the user.",
		});
		expect(database.listAgentRuns(session.id)).toMatchObject([
			{ status: "cancelled" },
		]);
		await core.close();
	});

	it("cancels an active desktop stream before restoring its session history", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		let reportStarted!: () => void;
		const started = new Promise<void>((resolvePromise) => {
			reportStarted = resolvePromise;
		});
		const provider: ModelProvider = {
			id: "rollback-provider",
			capabilities: {
				streaming: true,
				tools: false,
				images: false,
				audio: false,
				documents: false,
				local: true,
			},
			complete: async (_request, call) =>
				new Promise((_resolve, reject) => {
					reportStarted();
					call?.signal?.addEventListener(
						"abort",
						() => reject(call.signal?.reason),
						{ once: true },
					);
				}),
		};
		const core = new AgentCore({ database, modelProviders: [provider] });
		const session = core.runtime.ensureMainSession();
		const checkpoint = core.runtime.checkpoint(
			session.id,
			"Before the active request",
		).checkpoints[0]!;
		const running = core.handle({
			type: "runtime-run-agent",
			sessionId: session.id,
			message: "Wait for the provider",
			model: "fixture",
			providerIds: ["rollback-provider"],
			streamId: "rollback-stream",
		});
		await started;

		expect(
			await core.handle({
				type: "runtime-restore-checkpoint",
				sessionId: session.id,
				checkpointId: checkpoint.id,
			}),
		).toMatchObject({
			ok: true,
			session: { checkpoints: [checkpoint] },
		});
		expect(await running).toMatchObject({
			ok: false,
			error: expect.stringContaining("session history was rolled back"),
		});
		expect(database.listAgentRuns(session.id)).toMatchObject([
			{
				status: "cancelled",
				error:
					"Agent run and any pending approval were invalidated because the session was restored to an earlier checkpoint.",
			},
		]);
		expect(core.runtime.listMessages(session.id)).toEqual([]);
		expect(
			await core.handle({
				type: "runtime-cancel-stream",
				streamId: "rollback-stream",
			}),
		).toMatchObject({ ok: true, answer: "Agent stream is not active." });
		await core.close();
	});

	it("transcribes bounded voice data without exposing provider credentials to the request surface", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const received: Buffer[] = [];
		const core = new AgentCore({
			database,
			transcriptionProvider: {
				id: "voice-test",
				transcribe: async ({ data, mediaType }) => {
					received.push(Buffer.from(data));
					return {
						text: `${mediaType}:${data.byteLength}`,
						model: "voice-model",
						providerRequestId: "voice-1",
					};
				},
			},
		});
		const encoded = Buffer.from([1, 2, 3, 4]).toString("base64");
		for (const dataBase64 of [encoded, encoded.slice(0, -2)]) {
			expect(
				await core.handle({
					type: "media-transcribe",
					dataBase64,
					mediaType: "audio/webm",
				}),
			).toEqual({
				ok: true,
				transcription: {
					text: "audio/webm:4",
					model: "voice-model",
					providerRequestId: "voice-1",
				},
			});
		}
		for (const dataBase64 of [
			"",
			"not base64",
			"AA===",
			"AB==",
			`AA${"=".repeat(1_000_000)}!`,
		]) {
			expect(
				await core.handle({
					type: "media-transcribe",
					dataBase64,
					mediaType: "audio/webm",
				}),
			).toMatchObject({
				ok: false,
				error: "Voice recording contains invalid base64 data.",
			});
		}
		expect(
			await core.handle({
				type: "media-transcribe",
				dataBase64: Buffer.alloc(25 * 1024 * 1024 + 1).toString("base64"),
				mediaType: "audio/webm",
			}),
		).toMatchObject({
			ok: false,
			error: "Voice recording must be between 1 byte and 25 MB.",
		});
		expect(received).toEqual([
			Buffer.from([1, 2, 3, 4]),
			Buffer.from([1, 2, 3, 4]),
		]);
		await core.close();
	});

	it("queues session-owned steering into an active run at the next model boundary", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		let began!: () => void;
		let release!: () => void;
		const started = new Promise<void>((resolve) => {
			began = resolve;
		});
		const continueFirst = new Promise<void>((resolve) => {
			release = resolve;
		});
		let calls = 0;
		const provider: ModelProvider = {
			id: "steering-provider",
			capabilities: {
				streaming: true,
				tools: false,
				images: false,
				audio: false,
				documents: false,
				local: true,
			},
			complete: async (request) => {
				calls += 1;
				if (calls === 1) {
					began();
					await continueFirst;
					return {
						providerId: "steering-provider",
						model: request.model,
						text: "Initial answer",
						toolCalls: [],
						usage: { inputTokens: 2, outputTokens: 2 },
						finishReason: "stop",
					};
				}
				expect(request.messages.at(-1)).toMatchObject({
					role: "user",
					content: [{ type: "text", text: "Focus on the release path." }],
				});
				return {
					providerId: "steering-provider",
					model: request.model,
					text: "Updated answer",
					toolCalls: [],
					usage: { inputTokens: 4, outputTokens: 2 },
					finishReason: "stop",
				};
			},
		};
		const core = new AgentCore({ database, modelProviders: [provider] });
		const session = core.runtime.ensureMainSession();
		const other = core.runtime.createSession({ title: "Other" });
		const running = core.handle({
			type: "runtime-run-agent",
			sessionId: session.id,
			message: "Start",
			model: "fixture",
			providerIds: ["steering-provider"],
			streamId: "steer-me",
		});
		await started;
		expect(
			await core.handle({
				type: "runtime-steer-agent",
				streamId: "steer-me",
				sessionId: other.id,
				message: "Hijack",
			}),
		).toMatchObject({
			ok: false,
			error: "Agent stream is not active for this session.",
		});
		expect(
			await core.handle({
				type: "runtime-steer-agent",
				streamId: "steer-me",
				sessionId: session.id,
				message: "Focus on the release path.",
			}),
		).toMatchObject({ ok: true, answer: "Steering message queued." });
		release();
		expect(await running).toMatchObject({
			ok: true,
			run: { status: "completed", turn: 2 },
			messages: [{ content: "Updated answer" }],
		});
		expect(
			core.runtime
				.listMessages(session.id)
				.filter((message) => message.role === "user")
				.map((message) => message.content),
		).toEqual(["Start", "Focus on the release path."]);
		await core.close();
	});

	it("retries the exact last agent turn from its transcript and mutation baseline", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		let calls = 0;
		const provider: ModelProvider = {
			id: "retry-provider",
			capabilities: {
				streaming: true,
				tools: false,
				images: false,
				audio: false,
				documents: false,
				local: true,
			},
			complete: async (request) => {
				calls += 1;
				return {
					providerId: "retry-provider",
					model: request.model,
					text: calls === 1 ? "First answer" : "Retried answer",
					toolCalls: [],
					usage: { inputTokens: 2, outputTokens: 2 },
					finishReason: "stop",
				};
			},
		};
		const core = new AgentCore({
			database,
			modelProviders: [provider],
			now: () => "2026-07-22T15:00:00.000Z",
		});
		const session = core.runtime.ensureMainSession();
		expect(
			await core.handle({
				type: "runtime-run-agent",
				sessionId: session.id,
				message: "Try this once",
				model: "fixture",
				providerIds: ["retry-provider"],
			}),
		).toMatchObject({ ok: true, messages: [{ content: "First answer" }] });
		expect(
			await core.handle({
				type: "runtime-retry-agent",
				sessionId: session.id,
				model: "fixture",
				providerIds: ["retry-provider"],
			}),
		).toMatchObject({ ok: true, messages: [{ content: "Retried answer" }] });
		expect(
			core.runtime
				.listMessages(session.id)
				.filter((message) => message.role === "user")
				.map((message) => message.content),
		).toEqual(["Try this once"]);
		expect(
			core.runtime
				.listMessages(session.id)
				.filter((message) => message.role === "assistant")
				.map((message) => message.content),
		).toEqual(["Retried answer"]);
		await core.close();
	});

	it("rejects retry before rewinding an active turn in the same session", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		let calls = 0;
		let reportActiveStarted: () => void = () => undefined;
		let releaseActive: () => void = () => undefined;
		const activeStarted = new Promise<void>((resolvePromise) => {
			reportActiveStarted = resolvePromise;
		});
		const activeGate = new Promise<void>((resolvePromise) => {
			releaseActive = resolvePromise;
		});
		const provider: ModelProvider = {
			id: "retry-race-provider",
			capabilities: {
				streaming: true,
				tools: false,
				images: false,
				audio: false,
				documents: false,
				local: true,
			},
			complete: async (request) => {
				calls += 1;
				if (calls === 2) {
					reportActiveStarted();
					await activeGate;
				}
				return {
					providerId: "retry-race-provider",
					model: request.model,
					text: calls === 1 ? "Initial answer" : "Active answer",
					toolCalls: [],
					usage: { inputTokens: 2, outputTokens: 2 },
					finishReason: "stop",
				};
			},
		};
		const core = new AgentCore({
			database,
			modelProviders: [provider],
			now: () => "2026-07-22T15:00:00.000Z",
		});
		const session = core.runtime.ensureMainSession();
		await expect(
			core.handle({
				type: "runtime-run-agent",
				sessionId: session.id,
				message: "Initial request",
				model: "fixture",
				providerIds: ["retry-race-provider"],
			}),
		).resolves.toMatchObject({
			ok: true,
			messages: [{ content: "Initial answer" }],
		});

		const active = core.handle({
			type: "runtime-run-agent",
			sessionId: session.id,
			message: "Active request",
			model: "fixture",
			providerIds: ["retry-race-provider"],
		});
		await activeStarted;
		await expect(
			core.handle({
				type: "runtime-retry-agent",
				sessionId: session.id,
				model: "fixture",
				providerIds: ["retry-race-provider"],
			}),
		).resolves.toMatchObject({
			ok: false,
			error:
				"This session already has an active agent run. Wait for it to finish or stop it before starting another.",
		});
		expect(calls).toBe(2);
		expect(
			core.runtime
				.listMessages(session.id)
				.filter((message) => message.role === "user")
				.map((message) => message.content),
		).toEqual(["Initial request", "Active request"]);
		expect(
			database
				.listAgentRuns(session.id)
				.map((run) => run.status)
				.sort(),
		).toEqual(["completed", "running"]);

		releaseActive();
		await expect(active).resolves.toMatchObject({
			ok: true,
			messages: [{ content: "Active answer" }],
		});
		expect(
			core.runtime
				.listMessages(session.id)
				.filter((message) => message.role === "user")
				.map((message) => message.content),
		).toEqual(["Initial request", "Active request"]);
		await core.close();
	});
});

describe("runtime approval and audit listing", () => {
	it("returns restart-safe pending tool approvals and recent executions without a session filter", async () => {
		const database = new KestrelDatabase(":memory:", createEncryptionKey());
		const core = new AgentCore({
			database,
			now: () => "2026-08-19T15:00:00.000Z",
		});
		const session = core.runtime.ensureMainSession();
		const startedAt = "2026-08-19T15:00:00.000Z";
		database.saveAgentRun({
			id: "run-waiting",
			sessionId: session.id,
			model: "local",
			providerIds: ["ollama"],
			status: "waiting_approval",
			turn: 1,
			pendingToolExecutionId: "tool-blocked",
			createdAt: startedAt,
			updatedAt: startedAt,
		});
		database.saveToolExecution({
			id: "tool-blocked",
			sessionId: session.id,
			toolName: "workspace.apply_patch",
			status: "blocked",
			riskLevel: "sensitive",
			input: { path: "README.md" },
			output: { approvalRequired: true, preview: "Patch README.md" },
			error: "Approval level 3 is required before this action can execute.",
			idempotencyKey: "run-waiting:call-1",
			startedAt,
			completedAt: startedAt,
		});
		database.saveToolExecution({
			id: "tool-verified",
			sessionId: session.id,
			toolName: "workspace.read_file",
			status: "verified",
			riskLevel: "read_only",
			input: { path: "README.md" },
			output: { bytes: 12 },
			verification: {
				method: "workspace-read-digest",
				evidenceSha256: "ab".repeat(32),
				verifiedAt: startedAt,
			},
			startedAt,
			completedAt: startedAt,
		});
		database.saveActionReceipt({
			id: "action-receipt-blocked",
			sessionId: session.id,
			runId: "run-waiting",
			toolExecutionId: "tool-blocked",
			toolName: "workspace.apply_patch",
			action: {
				title: "Apply workspace patch",
				category: "workspace",
				riskLevel: "sensitive",
				summary: "Apply one bounded workspace patch.",
			},
			destination: { kind: "workspace", label: "Granted workspace · README.md" },
			approval: { required: true, result: "pending" },
			precondition: {
				status: "waiting",
				summary: "Kestrel is waiting for approval.",
			},
			expectedState: "README.md should contain the approved patch.",
			observedState: "No action ran. Kestrel is waiting at the approval boundary.",
			outcome: "waiting_approval",
			rollback: {
				status: "not_applicable",
				reason: "No verified change was recorded.",
			},
			startedAt,
			completedAt: startedAt,
			trust: "local_encrypted_bounded",
		});

		await expect(
			core.handle({ type: "runtime-list-pending-tool-approvals" }),
		).resolves.toMatchObject({
			ok: true,
			runs: [{ id: "run-waiting", status: "waiting_approval" }],
			executions: [{ id: "tool-blocked", toolName: "workspace.apply_patch" }],
		});
		await expect(
			core.handle({ type: "runtime-list-executions", limit: 10 }),
		).resolves.toMatchObject({
			ok: true,
			executions: [
				{ id: "tool-blocked" },
				{ id: "tool-verified", verification: { method: "workspace-read-digest" } },
			],
		});
		await expect(
			core.handle({
				type: "runtime-list-action-receipts",
				sessionId: session.id,
			}),
		).resolves.toMatchObject({
			ok: true,
			receipts: [
				{
					id: "action-receipt-blocked",
					outcome: "waiting_approval",
					approval: { result: "pending" },
				},
			],
		});
		await core.close();
	});
});

describe("opportunity governance", () => {
	it("stops work at the configured autonomous depth", () => {
		const engine = new OpportunityEngine();
		const scored = {
			...teacherOpportunity,
			priority: engine.score(teacherOpportunity),
		};
		expect(
			engine.canLaunch(
				scored,
				{
					dailyModelCostRemaining: 2,
					maximumAutonomousDepth: 2,
					activeTasks: 0,
					maximumConcurrentTasks: 2,
				},
				2,
			).allowed,
		).toBe(false);
	});

	it("fails closed when an opportunity score is non-finite", () => {
		const engine = new OpportunityEngine();
		expect(
			engine.score({ ...teacherOpportunity, expectedUtility: Number.NaN }),
		).toBe(0);
		expect(
			engine.score({
				...teacherOpportunity,
				expectedUtility: Number.POSITIVE_INFINITY,
			}),
		).toBe(0);
	});
});
