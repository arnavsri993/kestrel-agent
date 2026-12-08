export const APP_THEME_STORAGE_KEY = "kestrel:theme";

export type AppTheme = "dark" | "light";

export const DEFAULT_APP_THEME: AppTheme = "dark";

export function readAppTheme(
	storage?: Pick<Storage, "getItem">,
): AppTheme {
	try {
		const stored = storage?.getItem(APP_THEME_STORAGE_KEY);
		return stored === "light" || stored === "dark"
			? stored
			: DEFAULT_APP_THEME;
	} catch {
		return DEFAULT_APP_THEME;
	}
}

export function writeAppTheme(
	storage: Pick<Storage, "setItem"> | undefined,
	theme: AppTheme,
): void {
	try {
		storage?.setItem(APP_THEME_STORAGE_KEY, theme);
	} catch {
		// Appearance preferences are helpful but never block navigation.
	}
}
