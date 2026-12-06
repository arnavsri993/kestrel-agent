// Serialized by chrome.scripting.executeScript into the active page's
// isolated world. It sees only the approved profile and never reads form
// values; only standards-based autocomplete fields that are empty are filled.
export function fillAutofillProfileInPage(profile, expectedOrigin, page = globalThis) {
	let filled = 0;
	try {
		if (!profile || typeof profile !== "object" || Array.isArray(profile) || typeof expectedOrigin !== "string")
			return { ok: false, filled: 0 };
		let current;
		try { current = new URL(page.location.href); } catch { return { ok: false, filled: 0 }; }
		if (current.protocol !== "https:" || current.username || current.password || current.origin !== expectedOrigin)
			return { ok: false, filled: 0 };
		const fields = page.document.querySelectorAll("input,textarea,select");
		const allowed = new Set([
			"name", "given-name", "additional-name", "family-name", "email", "tel",
			"organization", "street-address", "address-line1", "address-line2",
			"address-line3", "address-level2", "address-level1", "postal-code",
			"country", "country-name", "bday", "bday-day", "bday-month", "bday-year",
		]);
		const inputTypes = new Set(["text", "email", "tel", "url", "date", "number"]);
		for (let index = 0; index < fields.length && index < 500; index++) {
			const node = fields[index];
			const tag = String(node.tagName || "").toUpperCase();
			if (!node.isConnected || node.disabled || node.readOnly ||
				(tag !== "INPUT" && tag !== "TEXTAREA" && tag !== "SELECT")) continue;
			if (tag === "INPUT" && !inputTypes.has(String(node.type || "text").toLowerCase())) continue;
			const style = page.getComputedStyle(node);
			if (style.display === "none" || style.visibility === "hidden" ||
				style.visibility === "collapse" || Number(style.opacity) <= 0 ||
				!node.getClientRects().length) continue;
			if (String(node.value ?? "").trim() !== "") continue;
			const tokens = String(node.getAttribute("autocomplete") || "").trim().toLowerCase().split(/\s+/);
			const token = tokens.at(-1);
			if (!allowed.has(token) || typeof profile[token] !== "string") continue;
			const requested = profile[token];
			if (!requested.trim() || requested.length > 500 || requested.includes("\0")) continue;
			let value = requested;
			if (tag === "SELECT") {
				const option = Array.from(node.options || []).find((candidate) => {
					if (candidate.disabled) return false;
					const matches = (candidateValue) => {
						const text = String(candidateValue ?? "").trim();
						return text.toLowerCase() === requested.trim().toLowerCase() ||
							(/^\d+$/.test(text) && /^\d+$/.test(requested.trim()) && Number(text) === Number(requested.trim()));
					};
					return matches(candidate.value) || matches(candidate.textContent);
				});
				if (!option) continue;
				value = String(option.value);
			}
			const setter = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(node), "value")?.set;
			if (setter) setter.call(node, value);
			else node.value = value;
			node.dispatchEvent(new page.Event("input", { bubbles: true, composed: true }));
			node.dispatchEvent(new page.Event("change", { bubbles: true, composed: true }));
			if (node.isConnected && String(node.value) === value) filled++;
		}
		return { ok: filled > 0, filled };
	} catch {
		return { ok: false, filled };
	} finally {
		for (const key of Object.keys(profile || {})) {
			if (typeof profile[key] === "string") profile[key] = "";
		}
	}
}
