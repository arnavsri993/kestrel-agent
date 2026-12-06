export async function fillNativeAutofillProfile({ core, browser, request, sender, signal }) {
	const saved = await core.request({ type: "autofill-profile-get" }, { signal });
	if (!saved?.ok || !saved.autofillProfile)
		return saved?.ok ? { ok: false, error: "Saved form info is unavailable." } : saved;
	const profile = { ...saved.autofillProfile };
	try {
		return await browser.fillAutofillProfile(profile, request, sender, signal);
	} finally {
		for (const record of [saved.autofillProfile, profile]) for (const key of Object.keys(record))
			if (typeof record[key] === "string") record[key] = "";
	}
}
