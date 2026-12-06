#import <Foundation/Foundation.h>

#include "kestrel_native_browser_vault_bridge.h"

#include <algorithm>
#include <set>
#include <string>
#include <vector>

namespace {

void Clear(std::string* value) {
	if (!value) return;
	volatile char* bytes = value->data();
	for (size_t length = value->size(); length; --length) *bytes++ = 0;
	value->clear();
}

void ClearPasswords(std::vector<NativeBrowserPassword>* passwords) {
	if (!passwords) return;
	for (NativeBrowserPassword& password : *passwords) Clear(&password.password);
	passwords->clear();
}

NSString* NSStringFromUtf8(const std::string& value) {
	return [[NSString alloc] initWithBytes:value.data()
								 length:value.size()
								encoding:NSUTF8StringEncoding];
}

std::string Utf8(NSString* value) {
	if (![value isKindOfClass:NSString.class]) return {};
	const char* bytes = value.UTF8String;
	return bytes ? std::string(bytes) : std::string();
}

NSDictionary* Failure(NSString* error) {
	return @{@"ok": @NO, @"error": error ?: @"The protected browser vault request is invalid."};
}

bool HasOnlyKeys(NSDictionary* value, NSSet<NSString*>* allowed,
				 NSSet<NSString*>* required) {
	if (![value isKindOfClass:NSDictionary.class]) return false;
	for (id key in value) if (![key isKindOfClass:NSString.class] || ![allowed containsObject:key]) return false;
	for (NSString* key in required) if (!value[key]) return false;
	return true;
}

bool IsPasswordId(NSString* value) {
	if (![value isKindOfClass:NSString.class] || value.length > 64) return false;
	static NSRegularExpression* expression = [NSRegularExpression
		regularExpressionWithPattern:@"^password-[a-f0-9-]{36}$"
		options:0 error:nil];
	return expression && [expression numberOfMatchesInString:value options:0
		range:NSMakeRange(0, value.length)] == 1;
}

NSString* CanonicalHttpsOrigin(NSString* raw, NSString** display_host) {
	if (![raw isKindOfClass:NSString.class] || raw.length > 8192 ||
		[raw rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound)
		return nil;
	NSURLComponents* components = [NSURLComponents componentsWithString:raw];
	NSString* scheme = components.scheme.lowercaseString;
	NSString* host = components.host.lowercaseString;
	if (![scheme isEqualToString:@"https"] || !host.length || components.user.length || components.password.length)
		return nil;
	NSInteger port = components.port.integerValue;
	if (components.port && (port < 1 || port > 65535)) return nil;
	NSString* formatted_host = [host containsString:@":"]
		? [NSString stringWithFormat:@"[%@]", host] : host;
	NSString* authority = formatted_host;
	if (components.port && port != 443)
		authority = [NSString stringWithFormat:@"%@:%ld", formatted_host, (long)port];
	if (display_host) *display_host = host;
	return [NSString stringWithFormat:@"https://%@", authority];
}

NSString* Timestamp() {
	static NSISO8601DateFormatter* formatter = [[NSISO8601DateFormatter alloc] init];
	return [formatter stringFromDate:NSDate.date] ?: @"";
}

NSDictionary* PasswordSummaries(NativeBrowserVault* vault) {
	std::vector<NativeBrowserPassword> passwords;
	std::string error;
	if (!vault || !vault->ReadPasswords(&passwords, &error)) {
		ClearPasswords(&passwords);
		NSString* message = error.empty() ? @"Kestrel could not read protected saved passwords." : NSStringFromUtf8(error);
		return Failure(message);
	}
	NSMutableArray* summaries = [NSMutableArray arrayWithCapacity:passwords.size()];
	for (const NativeBrowserPassword& password : passwords) {
		NSString* identifier = NSStringFromUtf8(password.id);
		NSString* origin = NSStringFromUtf8(password.origin);
		NSString* title = NSStringFromUtf8(password.title);
		NSString* username = NSStringFromUtf8(password.username);
		NSString* created = NSStringFromUtf8(password.created_at);
		NSString* updated = NSStringFromUtf8(password.updated_at);
		NSString* last_used = NSStringFromUtf8(password.last_used_at);
		if (!identifier || !origin || !title || !username || !created || !updated) {
			ClearPasswords(&passwords);
			return Failure(@"Kestrel found an invalid saved login.");
		}
		NSMutableDictionary* summary = [@{@"id": identifier, @"origin": origin,
			@"title": title, @"username": username, @"createdAt": created,
			@"updatedAt": updated} mutableCopy];
		if (last_used.length) summary[@"lastUsedAt"] = last_used;
		[summaries addObject:summary];
	}
	ClearPasswords(&passwords);
	return @{@"ok": @YES, @"passwordBackend": @"chromium",
		@"kestrelPasswordVaultAvailable": @YES, @"passwords": summaries};
}

NSDictionary* AutofillProfileResponse(NativeBrowserVault* vault) {
	std::string json;
	std::string error;
	if (!vault || !vault->ReadAutofillProfile(&json, &error)) {
		return Failure(error.empty() ? @"Kestrel could not read protected form info." : NSStringFromUtf8(error));
	}
	NSData* data = [NSData dataWithBytes:json.data() length:json.size()];
	Clear(&json);
	NSError* parse_error = nil;
	id profile = data ? [NSJSONSerialization JSONObjectWithData:data
		options:NSJSONReadingFragmentsAllowed error:&parse_error] : nil;
	if (![profile isKindOfClass:NSDictionary.class])
		return Failure(@"Kestrel found invalid protected form info.");
	return @{@"ok": @YES, @"autofillProfile": profile};
}

NSDictionary* SaveAutofillProfile(NativeBrowserVault* vault, NSDictionary* input) {
	static NSSet<NSString*>* fields;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		fields = [NSSet setWithArray:@[@"name", @"given-name", @"additional-name", @"family-name",
			@"email", @"tel", @"organization", @"street-address", @"address-line1",
			@"address-line2", @"address-line3", @"address-level2", @"address-level1",
			@"postal-code", @"country", @"country-name", @"bday", @"bday-day",
			@"bday-month", @"bday-year"]];
	});
	if (![input isKindOfClass:NSDictionary.class]) return Failure(@"Saved form info was invalid.");
	NSMutableDictionary* normalized = [NSMutableDictionary dictionary];
	for (id key in input) {
		id value = input[key];
		if (![key isKindOfClass:NSString.class] || ![fields containsObject:key] ||
			![value isKindOfClass:NSString.class] || [value length] > 500 ||
			[value rangeOfString:@"\0"].location != NSNotFound)
			return Failure(@"Saved form info was invalid.");
		NSString* trimmed = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
		if (trimmed.length) normalized[key] = trimmed;
	}
	NSError* serialization_error = nil;
	NSData* data = [NSJSONSerialization dataWithJSONObject:normalized options:0 error:&serialization_error];
	if (!data) return Failure(@"Saved form info was invalid.");
	std::string json(static_cast<const char*>(data.bytes), data.length);
	std::string error;
	const bool saved = normalized.count == 0
		? vault->RemoveAutofillProfile(&error)
		: vault->SaveAutofillProfile(json, &error);
	Clear(&json);
	if (!saved) return Failure(error.empty() ? @"Kestrel could not save protected form info." : NSStringFromUtf8(error));
	return AutofillProfileResponse(vault);
}

}  // namespace

NSDictionary* KestrelNativeBrowserVaultRequest(NativeBrowserVault* vault,
											  NSDictionary* request) {
	if (!vault || ![request isKindOfClass:NSDictionary.class] ||
		![request[@"type"] isKindOfClass:NSString.class])
		return Failure(@"Invalid protected browser vault request.");
	NSString* type = request[@"type"];
	if ([type isEqualToString:@"autofill-profile-get"] &&
		HasOnlyKeys(request, [NSSet setWithArray:@[@"type"]], [NSSet setWithArray:@[@"type"]]))
		return AutofillProfileResponse(vault);
	if ([type isEqualToString:@"autofill-profile-save"] &&
		HasOnlyKeys(request, [NSSet setWithArray:@[@"type", @"profile"]], [NSSet setWithArray:@[@"type", @"profile"]]))
		return SaveAutofillProfile(vault, request[@"profile"]);
	if ([type isEqualToString:@"password-list"] &&
		HasOnlyKeys(request, [NSSet setWithArray:@[@"type"]], [NSSet setWithArray:@[@"type"]]))
		return PasswordSummaries(vault);

	if ([type isEqualToString:@"native-password-fill-credential"]) {
		NSSet* fields = [NSSet setWithArray:@[@"type", @"passwordId", @"origin"]];
		if (!HasOnlyKeys(request, fields, fields) || !IsPasswordId(request[@"passwordId"]))
			return Failure(@"Saved password details are invalid.");
		NSString* origin = CanonicalHttpsOrigin(request[@"origin"], nullptr);
		if (!origin || ![origin isEqualToString:request[@"origin"]])
			return Failure(@"Saved passwords can only be filled on the active HTTPS website.");
		std::vector<NativeBrowserPassword> passwords;
		std::string error;
		if (!vault->ReadPasswords(&passwords, &error)) {
			ClearPasswords(&passwords);
			return Failure(error.empty() ? @"Kestrel could not read the protected saved password." : NSStringFromUtf8(error));
		}
		const auto entry = std::find_if(passwords.begin(), passwords.end(), [&](const NativeBrowserPassword& value) {
			return value.id == Utf8(request[@"passwordId"]);
		});
		const bool missing = entry == passwords.end();
		const bool exact_origin = !missing && entry->origin == Utf8(origin);
		if (!exact_origin) {
			ClearPasswords(&passwords);
			return Failure(missing ? @"That saved login is no longer available." : @"That saved login is only available on its exact HTTPS website.");
		}
		NSString* username = NSStringFromUtf8(entry->username);
		NSString* password = NSStringFromUtf8(entry->password);
		ClearPasswords(&passwords);
		if (!username || !password) return Failure(@"Kestrel could not read the saved password.");
		return @{@"ok": @YES, @"origin": origin, @"username": username, @"password": password};
	}

	if ([type isEqualToString:@"password-add"]) {
		NSSet* fields = [NSSet setWithArray:@[@"type", @"origin", @"username", @"password"]];
		NSString* display_host = nil;
		NSString* origin = CanonicalHttpsOrigin(request[@"origin"], &display_host);
		NSString* username_value = request[@"username"];
		NSString* password_value = request[@"password"];
		if (!HasOnlyKeys(request, fields, fields) || !origin ||
			![username_value isKindOfClass:NSString.class] || username_value.length > 500 ||
			[username_value rangeOfString:@"\0"].location != NSNotFound ||
			![password_value isKindOfClass:NSString.class] || password_value.length == 0 || password_value.length > 4096 ||
			[password_value rangeOfString:@"\0"].location != NSNotFound)
			return Failure(@"Saved password details are invalid.");
		NSString* username = [username_value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
		std::vector<NativeBrowserPassword> current;
		std::string error;
		if (!vault->ReadPasswords(&current, &error)) {
			ClearPasswords(&current);
			return Failure(error.empty() ? @"Kestrel could not read protected saved passwords." : NSStringFromUtf8(error));
		}
		const std::string origin_utf8 = Utf8(origin), username_utf8 = Utf8(username);
		const bool duplicate = std::any_of(current.begin(), current.end(), [&](const NativeBrowserPassword& value) {
			return value.origin == origin_utf8 && value.username == username_utf8;
		});
		ClearPasswords(&current);
		if (duplicate) return Failure(@"This login is already saved. Edit the existing login to change its password.");
		NativeBrowserPassword password;
		password.id = "password-" + Utf8(NSUUID.UUID.UUIDString.lowercaseString);
		password.origin = origin_utf8;
		NSString* title = [display_host hasPrefix:@"www."] ? [display_host substringFromIndex:4] : display_host;
		password.title = Utf8(title.length ? title : origin);
		password.username = username_utf8;
		password.password = Utf8(password_value);
		password.created_at = Utf8(Timestamp());
		password.updated_at = password.created_at;
		const bool saved = vault->SavePassword(password, &error);
		Clear(&password.password);
		if (!saved) return Failure(error.empty() ? @"Kestrel could not save the password." : NSStringFromUtf8(error));
		return PasswordSummaries(vault);
	}

	if ([type isEqualToString:@"password-remove"]) {
		NSSet* fields = [NSSet setWithArray:@[@"type", @"passwordId"]];
		if (!HasOnlyKeys(request, fields, fields) || !IsPasswordId(request[@"passwordId"]))
			return Failure(@"Saved password ID is invalid.");
		std::string error;
		if (!vault->RemovePassword(Utf8(request[@"passwordId"]), &error))
			return Failure(error.empty() ? @"Kestrel could not remove the saved password." : NSStringFromUtf8(error));
		return PasswordSummaries(vault);
	}

	if ([type isEqualToString:@"password-update"] || [type isEqualToString:@"password-update-username"]) {
		NSSet* required = [NSSet setWithArray:@[@"type", @"passwordId", @"username"]];
		NSMutableSet* allowed = [required mutableCopy];
		[allowed addObject:@"password"];
		id requested_password = request[@"password"];
		if (!HasOnlyKeys(request, allowed, required) || !IsPasswordId(request[@"passwordId"]) ||
			![request[@"username"] isKindOfClass:NSString.class] || [request[@"username"] length] > 500 ||
			[request[@"username"] rangeOfString:@"\0"].location != NSNotFound ||
			([type isEqualToString:@"password-update-username"] && requested_password) ||
			(requested_password && (![requested_password isKindOfClass:NSString.class] ||
			 [requested_password length] == 0 || [requested_password length] > 4096 ||
			 [requested_password rangeOfString:@"\0"].location != NSNotFound)))
			return Failure(@"Saved password details are invalid.");
		NSString* username = [request[@"username"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
		std::vector<NativeBrowserPassword> passwords;
		std::string error;
		if (!vault->ReadPasswords(&passwords, &error)) {
			ClearPasswords(&passwords);
			return Failure(error.empty() ? @"Kestrel could not read protected saved passwords." : NSStringFromUtf8(error));
		}
		const std::string id = Utf8(request[@"passwordId"]), username_utf8 = Utf8(username);
		auto entry = std::find_if(passwords.begin(), passwords.end(), [&](const NativeBrowserPassword& value) { return value.id == id; });
		if (entry == passwords.end()) {
			ClearPasswords(&passwords);
			return Failure(@"That saved login no longer exists.");
		}
		const bool duplicate = std::any_of(passwords.begin(), passwords.end(), [&](const NativeBrowserPassword& value) {
			return value.id != id && value.origin == entry->origin && value.username == username_utf8;
		});
		if (duplicate) {
			ClearPasswords(&passwords);
			return Failure(@"That login name is already saved for this website.");
		}
		NativeBrowserPassword updated = *entry;
		updated.username = username_utf8;
		if ([requested_password isKindOfClass:NSString.class]) {
			Clear(&updated.password);
			updated.password = Utf8(requested_password);
		}
		updated.updated_at = Utf8(Timestamp());
		ClearPasswords(&passwords);
		const bool saved = vault->SavePassword(updated, &error);
		Clear(&updated.password);
		if (!saved) return Failure(error.empty() ? @"Kestrel could not update the saved password." : NSStringFromUtf8(error));
		return PasswordSummaries(vault);
	}

	return Failure(@"This protected browser vault action is unavailable.");
}

NSString* KestrelNativeBrowserVaultPassword(NativeBrowserVault* vault,
											   NSString* password_id,
											   NSString** error) {
	if (error) *error = nil;
	if (!vault || !IsPasswordId(password_id)) {
		if (error) *error = @"Saved password ID is invalid.";
		return nil;
	}
	std::vector<NativeBrowserPassword> passwords;
	std::string failure;
	if (!vault->ReadPasswords(&passwords, &failure)) {
		ClearPasswords(&passwords);
		if (error) *error = failure.empty() ? @"Kestrel could not read the protected saved password." : NSStringFromUtf8(failure);
		return nil;
	}
	const std::string id = Utf8(password_id);
	auto entry = std::find_if(passwords.begin(), passwords.end(), [&](const NativeBrowserPassword& value) { return value.id == id; });
	NSString* password = entry == passwords.end() ? nil : NSStringFromUtf8(entry->password);
	ClearPasswords(&passwords);
	if (!password && error) *error = @"That saved login no longer exists.";
	return password;
}
