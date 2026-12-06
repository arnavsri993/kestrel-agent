/** Requests owned by the native Chromium profile vault. */
export const NATIVE_BROWSER_VAULT_REQUEST_TYPES = new Set([
	"autofill-profile-get",
	"autofill-profile-save",
	"password-list",
	"password-add",
	"password-remove",
	"password-update-username",
	"password-update",
	"password-copy",
	"password-reveal",
	"native-password-fill-credential",
]);

/** Native browser vault actions whose result can be discarded safely. */
export const NATIVE_BROWSER_CANCELLABLE_REQUEST_TYPES = new Set([
	"autofill-profile-get",
	"password-list",
	"password-copy",
	"password-reveal",
	"native-password-fill-credential",
]);
