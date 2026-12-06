import { z } from "zod";
import { PasswordEntryIdSchema } from "./contracts";

// This request exists only between Kestrel's authenticated extension worker
// and the native browser host. It must never be accepted from the renderer.
export const NativePasswordFillCredentialRequestSchema = z.object({
	type: z.literal("native-password-fill-credential"),
	passwordId: PasswordEntryIdSchema,
	origin: z.string().url().max(8192),
}).strict();
