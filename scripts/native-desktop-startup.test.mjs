import assert from "node:assert/strict";
import { describe, it } from "vitest";
import { nativeDesktopWindowPresented } from "./native-desktop-startup.mjs";

describe("native desktop first-window evidence", () => {
	it("requires the launched process and a visible active window", () => {
		const output = [
			"KESTREL_CHROMIUM_DESKTOP_TAB_READY pid=30307",
			"KESTREL_CHROMIUM_WINDOW_PRESENTED visible=1 key=1 active=1",
		].join("\n");
		assert.equal(nativeDesktopWindowPresented(output, 30307), true);
		assert.equal(nativeDesktopWindowPresented(output, 30336), false);
	});

	it("does not count an unpresented tab or an inactive window", () => {
		assert.equal(nativeDesktopWindowPresented("KESTREL_CHROMIUM_DESKTOP_TAB_READY pid=30307", 30307), false);
		assert.equal(nativeDesktopWindowPresented("KESTREL_CHROMIUM_DESKTOP_TAB_READY pid=30307\nKESTREL_CHROMIUM_WINDOW_PRESENTED visible=1 key=0 active=1", 30307), false);
	});
});
