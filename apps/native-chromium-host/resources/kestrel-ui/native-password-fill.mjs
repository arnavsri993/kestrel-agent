export async function fillNativePassword({ core, browser, request, sender, signal }) {
	const listing = await core.request({ type: "password-list" }, { signal });
	if (!listing?.ok || !Array.isArray(listing.passwords)) {
		throw new Error(listing?.error || "Saved logins could not be loaded.");
	}
	const entry = listing.passwords.find((item) => item?.id === request.passwordId);
	if (!entry || typeof entry.origin !== "string") throw new Error("That saved login is no longer available.");
	let expectedOrigin;
	try {
		const savedUrl = new URL(entry.origin);
		if (savedUrl.protocol !== "https:" || savedUrl.username || savedUrl.password || savedUrl.origin === "null") throw new Error();
		expectedOrigin = savedUrl.origin;
	} catch { throw new Error("Saved logins can only be filled on their exact HTTPS website."); }
	return browser.fillPasswordPage(async (origin) => {
		if (origin !== expectedOrigin) throw new Error("That saved login belongs to a different HTTPS website.");
		const response = await core.request({
			type: "native-password-fill-credential",
			passwordId: request.passwordId,
			origin,
		}, { signal });
		if (!response?.ok) throw new Error(response?.error || "That saved login could not be read.");
		if (response.origin !== origin || typeof response.username !== "string" || typeof response.password !== "string") {
			for (const key of ["username", "password"]) if (typeof response[key] === "string") response[key] = "";
			throw new Error("The saved login did not match the active website.");
		}
		return response;
	}, sender, signal, expectedOrigin);
}

export function fillNativePasswordInPage(origin, username, password) {
	const visibleAndEmpty = (field) => {
		if (!(field instanceof HTMLInputElement) || field.disabled || field.readOnly || field.value !== "") return false;
		const style = getComputedStyle(field);
		return style.display !== "none" && style.visibility !== "hidden" &&
			field.getClientRects().length > 0;
	};
	if (location.protocol !== "https:" || location.origin !== origin) return { ok: false, reason: "origin-changed" };
	const allPasswords = Array.from(document.querySelectorAll('input[type="password"]'));
	const currentPasswords = allPasswords.filter((field) =>
		visibleAndEmpty(field) && !field.autocomplete.split(/\s+/).includes("new-password") &&
		field.autocomplete.split(/\s+/).includes("current-password"));
	const eligiblePasswords = allPasswords.filter((field) =>
		visibleAndEmpty(field) && !field.autocomplete.split(/\s+/).includes("new-password"));
	const passwordField = currentPasswords.length === 1
		? currentPasswords[0]
		: currentPasswords.length === 0 && eligiblePasswords.length === 1
			? eligiblePasswords[0] : null;
	const root = passwordField?.form || document;
	const usernameFields = Array.from(root.querySelectorAll(
		'input[autocomplete~="username"], input[autocomplete~="email"]'))
		.filter((field) => visibleAndEmpty(field) && field.type !== "password");
	const exactUsernames = usernameFields.filter((field) => field.autocomplete.split(/\s+/).includes("username"));
	const emailFields = usernameFields.filter((field) => field.autocomplete.split(/\s+/).includes("email"));
	const usernameField = exactUsernames.length === 1 ? exactUsernames[0]
		: exactUsernames.length === 0 && emailFields.length === 1 ? emailFields[0] : null;
	const setValue = (field, value) => {
		const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
		if (!setter) return false;
		setter.call(field, value);
		field.dispatchEvent(new Event("input", { bubbles: true }));
		field.dispatchEvent(new Event("change", { bubbles: true }));
		return true;
	};
	let filled = 0;
	if (usernameField && username.length > 0 && setValue(usernameField, username)) filled++;
	if (passwordField && setValue(passwordField, password)) filled++;
	return filled ? { ok: true, filled } : { ok: false, reason: "no-matching-fields" };
}
