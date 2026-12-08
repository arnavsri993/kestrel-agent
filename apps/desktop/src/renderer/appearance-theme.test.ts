import { describe, expect, it } from "vitest";
import {
	APP_THEME_STORAGE_KEY,
	DEFAULT_APP_THEME,
	readAppTheme,
	writeAppTheme,
} from "./appearance-theme";

function storage(initial: string | null = null) {
	let value = initial;
	return {
		getItem: () => value,
		setItem: (_key: string, next: string) => {
			value = next;
		},
		read: () => value,
	};
}

describe("app appearance theme", () => {
	it("defaults to dark and ignores unknown stored values", () => {
		expect(readAppTheme()).toBe(DEFAULT_APP_THEME);
		expect(readAppTheme(storage("system"))).toBe("dark");
	});

	it("restores and writes the supported theme choices", () => {
		const fixture = storage("light");
		expect(readAppTheme(fixture)).toBe("light");

		writeAppTheme(fixture, "dark");
		expect(fixture.read()).toBe("dark");
		expect(APP_THEME_STORAGE_KEY).toBe("kestrel:theme");
	});

	it("keeps storage failures non-fatal", () => {
		const unavailable = {
			getItem: () => { throw new Error("storage unavailable"); },
			setItem: () => { throw new Error("storage unavailable"); },
		};
		expect(readAppTheme(unavailable)).toBe("dark");
		expect(() => writeAppTheme(unavailable, "light")).not.toThrow();
	});
});
