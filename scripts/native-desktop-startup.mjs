export function nativeDesktopWindowPresented(output, expectedPid) {
	const expected = Number(expectedPid);
	if (!Number.isSafeInteger(expected) || expected <= 0) return false;
	const text = String(output);
	const matchingTab = [...text.matchAll(/KESTREL_CHROMIUM_DESKTOP_TAB_READY pid=(\d+)/gu)]
		.some((match) => Number(match[1]) === expected);
	return matchingTab && text.includes("KESTREL_CHROMIUM_WINDOW_PRESENTED visible=1 key=1 active=1");
}
