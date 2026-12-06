import { describe, expect, it, vi } from "vitest";
import { fillNativeAutofillProfile } from "./native-autofill-fill.mjs";

describe("native personal-info fill boundary", () => {
	it("loads the protected profile only for a fill action and clears the worker copy", async () => {
		const saved = { ok: true, autofillProfile: { email: "mira@example.test", name: "Mira" } };
		const core = { request: vi.fn(async (request: unknown) => { expect(request).toEqual({ type: "autofill-profile-get" }); return saved; }) };
		let forwardedProfile: unknown;
		const browser = { fillAutofillProfile: vi.fn(async (profile: Record<string, string>) => { forwardedProfile = structuredClone(profile); return { ok: true, filled: 2 }; }) };
		const request = { type: "autofill-profile-fill" };
		const sender = { id: "kestrel" };
		const signal = new AbortController().signal;
		expect(await fillNativeAutofillProfile({ core, browser, request, sender, signal })).toEqual({ ok: true, filled: 2 });
		expect(forwardedProfile).toEqual({ email: "mira@example.test", name: "Mira" });
		expect(browser.fillAutofillProfile).toHaveBeenCalledWith(expect.any(Object), request, sender, signal);
		expect(saved.autofillProfile).toEqual({ email: "", name: "" });
	});

	it("clears profile data when filling fails and never calls the page without stored info", async () => {
		const profile = { email: "mira@example.test" };
		const browser = { fillAutofillProfile: vi.fn(async () => { throw new Error("refused"); }) };
		await expect(fillNativeAutofillProfile({ core: { request: async () => ({ ok: true, autofillProfile: profile }) }, browser, request: {}, sender: {} })).rejects.toThrow("refused");
		expect(profile.email).toBe("");
		const unavailableBrowser = { fillAutofillProfile: vi.fn() };
		const error = { ok: false, error: "vault unavailable" };
		expect(await fillNativeAutofillProfile({ core: { request: async () => error }, browser: unavailableBrowser, request: {}, sender: {} })).toBe(error);
		expect(unavailableBrowser.fillAutofillProfile).not.toHaveBeenCalled();
	});
});
