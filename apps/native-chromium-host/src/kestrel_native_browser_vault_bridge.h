#pragma once

#import <Foundation/Foundation.h>

#include "kestrel_native_browser_vault.h"

NSDictionary* KestrelNativeBrowserVaultRequest(
    NativeBrowserVault* vault, NSDictionary* request);
NSString* KestrelNativeBrowserVaultPassword(
    NativeBrowserVault* vault, NSString* password_id, NSString** error);
