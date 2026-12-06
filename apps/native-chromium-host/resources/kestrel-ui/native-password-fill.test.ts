import { describe, expect, it, vi } from "vitest";
import { RendererRequestSchema } from "../../../../packages/shared-types/src/contracts";
import { NativePasswordFillCredentialRequestSchema } from "../../../../packages/shared-types/src/native-password-fill";
import { fillNativePassword } from "./native-password-fill.mjs";

const passwordId = "password-12345678-1234-1234-1234-123456789abc";

describe("native password fill bridge", () => {
	it("keeps the credential request outside the renderer contract", () => {
		const request = {
			type: "native-password-fill-credential",
			passwordId,
			origin: "https://example.test",
		};
		expect(NativePasswordFillCredentialRequestSchema.safeParse(request).success).toBe(true);
		expect(RendererRequestSchema.safeParse(request).success).toBe(false);
		expect(NativePasswordFillCredentialRequestSchema.safeParse({ ...request, extra: true }).success).toBe(false);
	});

	it("reads a credential only for the origin selected by the browser adapter", async () => {
		const nativeRequest = vi.fn(async (request) => request.type === "password-list" ? ({
			ok: true,
			passwords: [{ id: passwordId, origin: "https://example.test/" }],
		}) : ({
			ok: true, origin: "https://example.test", username: "fixture-user", password: "fixture-password",
		}));
		const fillPasswordPage = vi.fn(async (readCredential) => {
			const credential = await readCredential("https://example.test");
			expect(credential.password).toBe("fixture-password");
			return { ok: true, filled: 2 };
		});
		const response = await fillNativePassword({
			core: { request: nativeRequest },
			browser: { fillPasswordPage },
			request: { type: "password-fill-page", passwordId },
			sender: { url: "chrome-extension://kestrel/index.html" },
			signal: undefined,
		});
		expect(nativeRequest).toHaveBeenNthCalledWith(1, { type: "password-list" }, { signal: undefined });
		expect(nativeRequest).toHaveBeenNthCalledWith(2, {
			type: "native-password-fill-credential",
			passwordId,
			origin: "https://example.test",
		}, { signal: undefined });
		expect(fillPasswordPage).toHaveBeenCalledWith(expect.any(Function), { url: "chrome-extension://kestrel/index.html" }, undefined, "https://example.test");
		expect(response).toEqual({ ok: true, filled: 2 });
	});

	it("rejects a native credential response for a different origin", async () => {
		const nativeRequest = vi.fn(async (request) => request.type === "password-list" ? ({
			ok: true, passwords: [{ id: passwordId, origin: "https://example.test" }],
		}) : ({
			ok: true,
			origin: "https://other.test",
			username: "fixture-user",
			password: "fixture-password",
		}));
		const fillPasswordPage = vi.fn(async (readCredential) => readCredential("https://example.test"));
		await expect(fillNativePassword({
			core: { request: nativeRequest },
			browser: { fillPasswordPage },
			request: { type: "password-fill-page", passwordId },
			sender: undefined,
			signal: undefined,
		})).rejects.toThrow(/active website/);
	});

	it("does not request a secret when the selected login has been removed", async () => {
		const nativeRequest = vi.fn(async () => ({ ok: true, passwords: [] }));
		const fillPasswordPage = vi.fn();
		await expect(fillNativePassword({
			core: { request: nativeRequest },
			browser: { fillPasswordPage },
			request: { type: "password-fill-page", passwordId },
			sender: undefined,
			signal: undefined,
		})).rejects.toThrow(/no longer available/);
		expect(nativeRequest).toHaveBeenCalledTimes(1);
		expect(fillPasswordPage).not.toHaveBeenCalled();
	});
});
