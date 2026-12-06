import { describe, expect, it } from "vitest";
import { fillAutofillProfileInPage } from "./profile-autofill.mjs";

class FixtureControl {
	tagName = "INPUT";
	type = "text";
	isConnected = true;
	disabled = false;
	readOnly = false;
	options: Array<{ value: string; textContent: string; disabled?: boolean }> = [];
	_events: string[] = [];
	constructor(private autocomplete: string, value = "", private visible = true) {
		this._value = value;
	}
	private _value: string;
	get value() { return this._value; }
	set value(value: string) { this._value = value; }
	getAttribute(name: string) { return name === "autocomplete" ? this.autocomplete : null; }
	getClientRects() { return this.visible ? [{}] : []; }
	dispatchEvent(event: { type: string }) { this._events.push(event.type); return true; }
}

function page(url: string, controls: FixtureControl[]) {
	return {
		location: { href: url },
		document: { querySelectorAll: () => controls },
		getComputedStyle: () => ({ display: "block", visibility: "visible", opacity: "1" }),
		Event: class { constructor(readonly type: string) {} },
	};
}

describe("native personal-info autofill", () => {
	it("fills visible, empty, recognized HTTPS fields and clears the profile copy", () => {
		const name = new FixtureControl("section-home shipping given-name");
		const email = new FixtureControl("email", "already entered");
		const address = new FixtureControl("address-line1", "", false);
		const password = new FixtureControl("current-password"); password.type = "password";
		const ordinaryText = new FixtureControl("on");
		const controls = [name, email, address, password, ordinaryText];
		const saved = { "given-name": "Mira", email: "mira@example.test", "address-line1": "12 Test Lane" };

		expect(fillAutofillProfileInPage(saved, "https://example.test", page("https://example.test/account", controls))).toEqual({ ok: true, filled: 1 });
		expect(name.value).toBe("Mira");
		expect(name._events).toEqual(["input", "change"]);
		expect(email.value).toBe("already entered");
		expect(address.value).toBe("");
		expect(password.value).toBe("");
		expect(ordinaryText.value).toBe("");
		expect(saved).toEqual({ "given-name": "", email: "", "address-line1": "" });
	});

	it("fills a matching select but refuses insecure or cross-origin pages", () => {
		const country = new FixtureControl("country"); country.tagName = "SELECT";
		country.options = [{ value: "US", textContent: "United States" }];
		const saved = { country: "United States" };
		expect(fillAutofillProfileInPage(saved, "https://example.test", page("https://example.test/checkout", [country]))).toEqual({ ok: true, filled: 1 });
		expect(country.value).toBe("US");
		const crossOrigin = new FixtureControl("email");
		expect(fillAutofillProfileInPage({ email: "mira@example.test" }, "https://example.test", page("https://other.test/", [crossOrigin]))).toEqual({ ok: false, filled: 0 });
		expect(crossOrigin.value).toBe("");
		const insecure = new FixtureControl("email");
		expect(fillAutofillProfileInPage({ email: "mira@example.test" }, "http://example.test", page("http://example.test/", [insecure]))).toEqual({ ok: false, filled: 0 });
		expect(insecure.value).toBe("");
	});
});
