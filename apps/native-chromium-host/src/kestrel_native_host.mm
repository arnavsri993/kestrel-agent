#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <Sparkle/Sparkle.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cerrno>
#include <csignal>
#include <cmath>
#include <cctype>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <ctime>
#include <deque>
#include <functional>
#include <iostream>
#include <limits.h>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <sys/stat.h>
#include <sys/file.h>
#include <unistd.h>
#include <utility>
#include <vector>

SPUStandardUpdaterController* CreateNativeUpdateControllerIfConfigured();
static SPUStandardUpdaterController* native_update_controller;

#include "include/cef_application_mac.h"
#include "include/cef_browser.h"
#include "include/cef_client.h"
#include "include/cef_command_line.h"
#include "include/cef_devtools_message_observer.h"
#include "include/cef_display_handler.h"
#include "include/cef_download_handler.h"
#include "include/cef_focus_handler.h"
#include "include/cef_id_mappers.h"
#include "include/cef_life_span_handler.h"
#include "include/cef_load_handler.h"
#include "include/cef_parser.h"
#include "include/cef_request_context.h"
#include "include/cef_request_context_handler.h"
#include "include/cef_request_handler.h"
#include "include/cef_scheme.h"
#include "include/cef_stream.h"
#include "include/cef_task.h"
#include "include/cef_version.h"
#include "include/views/cef_browser_view.h"
#include "include/views/cef_window.h"
#include "include/wrapper/cef_library_loader.h"
#include "include/wrapper/cef_message_router.h"
#include "include/wrapper/cef_stream_resource_handler.h"
#include "kestrel_chromium_app.h"
#include "kestrel_cef_lifecycle.h"
#include "kestrel_chromium_desktop.h"
#include "kestrel_durable_browser_library.h"
#include "kestrel_extension_workbench.h"
#include "kestrel_native_credentials.h"
#include "kestrel_native_core_keychain.h"
#include "kestrel_native_sandbox_policy.h"
#include "kestrel_native_profile_transfer.h"
#include "kestrel_browser_local_vault.h"
#include "kestrel_profile_reservation.h"
#include "kestrel_chrome_window_mac.h"
#include "kestrel_live_extension_control.h"
#include "kestrel_native_browser_vault.h"
#include "kestrel_native_run_loop_dispatch.h"

@interface KestrelNativeCoreRelay : NSObject
- (instancetype)initWithProfileRoot:(NSString*)profileRoot
                     durableProfile:(BOOL)durableProfile
                        environment:(NSDictionary<NSString*, NSString*>*)environment
                        lineHandler:(void (^)(NSString* line))lineHandler
                 terminationHandler:(void (^)(NSString* error))terminationHandler;
- (BOOL)start:(NSError**)error;
- (BOOL)sendLine:(NSString*)line;
- (BOOL)shutdown;
@end

@interface KestrelNativeCoreRelay ()
@property(nonatomic, copy) NSString* profileRoot;
@property(nonatomic) BOOL durableProfile;
@property(nonatomic, copy) NSDictionary<NSString*, NSString*>* environment;
@property(nonatomic, copy) void (^lineHandler)(NSString* line);
@property(nonatomic, copy) void (^terminationHandler)(NSString* error);
@property(nonatomic, strong) NSTask* task;
@property(nonatomic, strong) NSFileHandle* input;
@property(nonatomic, strong) NSFileHandle* output;
@property(nonatomic, strong) NSMutableData* outputBuffer;
@property(atomic) BOOL stopping;
@end

@implementation KestrelNativeCoreRelay

- (instancetype)initWithProfileRoot:(NSString*)profileRoot
                     durableProfile:(BOOL)durableProfile
                        environment:(NSDictionary<NSString*, NSString*>*)environment
                        lineHandler:(void (^)(NSString* line))lineHandler
                 terminationHandler:(void (^)(NSString* error))terminationHandler {
  self = [super init];
  if (!self) return nil;
  _profileRoot = [profileRoot copy];
  _durableProfile = durableProfile;
  _environment = [environment copy];
  _lineHandler = [lineHandler copy];
  _terminationHandler = [terminationHandler copy];
  _outputBuffer = [[NSMutableData alloc] init];
  return self;
}

- (BOOL)start:(NSError**)error {
  NSString* resources = [[NSBundle mainBundle] resourcePath];
  NSString* node =
      [resources stringByAppendingPathComponent:@"agent-core/node/bin/node"];
  NSString* relay =
      [resources stringByAppendingPathComponent:@"native-core-relay.mjs"];
  NSFileManager* files = [NSFileManager defaultManager];
  if (![files isExecutableFileAtPath:node] || ![files isReadableFileAtPath:relay]) {
    if (error) {
      *error = [NSError
          errorWithDomain:@"com.kestrel.native-chromium-host"
                     code:1
                 userInfo:@{
                   NSLocalizedDescriptionKey :
                       @"Kestrel's standalone Node Core bundle is missing."
                 }];
    }
    return NO;
  }

  self.task = [[NSTask alloc] init];
  self.task.executableURL = [NSURL fileURLWithPath:node];
  self.task.arguments = self.durableProfile
      ? @[ relay, @"--profile-root", self.profileRoot, @"--durable-profile" ]
      : @[ relay, @"--profile-root", self.profileRoot ];
  if (self.environment.count > 0) {
    NSMutableDictionary* environment =
        [[[NSProcessInfo processInfo] environment] mutableCopy];
    [environment addEntriesFromDictionary:self.environment];
    self.task.environment = environment;
  }
  NSPipe* inputPipe = [NSPipe pipe];
  NSPipe* outputPipe = [NSPipe pipe];
  self.input = [inputPipe fileHandleForWriting];
  self.output = [outputPipe fileHandleForReading];
  self.task.standardInput = inputPipe;
  self.task.standardOutput = outputPipe;
  self.task.standardError = [NSFileHandle fileHandleWithStandardError];

  __weak KestrelNativeCoreRelay* weakSelf = self;
  self.output.readabilityHandler = ^(NSFileHandle* handle) {
    KestrelNativeCoreRelay* strongSelf = weakSelf;
    if (!strongSelf) return;
    NSData* data = [handle availableData];
    if (data.length == 0) {
      handle.readabilityHandler = nil;
      return;
    }
    // Keep draining after shutdown starts: Core can flush more than a pipe
    // buffer while the UI thread waits for its relay to exit.
    if (!strongSelf.stopping) [strongSelf consumeOutput:data];
  };
  self.task.terminationHandler = ^(NSTask* task) {
    KestrelNativeCoreRelay* strongSelf = weakSelf;
    if (!strongSelf || strongSelf.stopping) return;
    NSString* error = [NSString
        stringWithFormat:@"Kestrel's standalone Node Core relay exited (%d).",
                         task.terminationStatus];
    if (strongSelf.terminationHandler) strongSelf.terminationHandler(error);
  };
  return [self.task launchAndReturnError:error];
}

- (void)consumeOutput:(NSData*)data {
  [self.outputBuffer appendData:data];
  const uint8_t newline = '\n';
  while (true) {
    NSRange range = [self.outputBuffer
        rangeOfData:[NSData dataWithBytes:&newline length:1]
            options:0
              range:NSMakeRange(0, self.outputBuffer.length)];
    if (range.location == NSNotFound) return;
    NSData* lineData =
        [self.outputBuffer subdataWithRange:NSMakeRange(0, range.location)];
    [self.outputBuffer
        replaceBytesInRange:NSMakeRange(0, range.location + 1)
                  withBytes:nullptr
                     length:0];
    NSString* line =
        [[NSString alloc] initWithData:lineData encoding:NSUTF8StringEncoding];
    if (line && self.lineHandler) self.lineHandler(line);
  }
}

- (BOOL)sendLine:(NSString*)line {
  if (self.stopping || !self.task.isRunning || !self.input) return NO;
  NSData* data =
      [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
  @try {
    [self.input writeData:data];
    return YES;
  } @catch (NSException*) {
    return NO;
  }
}

- (BOOL)shutdown {
  self.stopping = YES;
  self.task.terminationHandler = nil;
  @try {
    [self.input closeFile];
  } @catch (NSException*) {
  }
  const pid_t relay = self.task.processIdentifier;
  if (relay <= 0) return YES;
  // NSTask puts the relay (and its Node children) in a separate process group.
  // Waiting only for the CEF host or even the relay leader misses live Core
  // children. Preserve the output reader until this entire group has exited.
  const auto stopped = [&]() {
    if (self.task.isRunning) return false;
    errno = 0;
    return kill(-relay, 0) == -1 && errno == ESRCH;
  };
  const auto wait = [&](int milliseconds) {
    const auto deadline = std::chrono::steady_clock::now() +
        std::chrono::milliseconds(milliseconds);
    while (!stopped() && std::chrono::steady_clock::now() < deadline)
      [NSThread sleepForTimeInterval:0.01];
    return stopped();
  };
  if (self.task.isRunning) [self.task terminate];
  BOOL confirmed = wait(8000);
  if (!confirmed) {
    kill(-relay, SIGTERM);
    confirmed = wait(2000);
  }
  if (!confirmed) {
    kill(-relay, SIGKILL);
    confirmed = wait(2000);
  }
  if (!confirmed) return NO;
  self.output.readabilityHandler = nil;
  @try {
    [self.output closeFile];
  } @catch (NSException*) {
  }
  return YES;
}

@end

namespace {

std::string shell_url;
std::string isolated_profile_path;
std::string isolated_core_profile_path;
std::string renderer_resource_root;
int exit_after_ready_ms = 0;
bool ephemeral_core_enabled = false;
bool full_renderer_enabled = false;
bool user_extensions_enabled = false;
bool chrome_extension_view_enabled = false;
bool chrome_tab_model_enabled = false;
std::shared_ptr<KestrelPrivateChromePipe> private_chrome_pipe;
std::shared_ptr<KestrelLiveExtensionControl> live_extension_control;
bool durable_profile_enabled = false;
bool disposable_test_profile_key_enabled = false;
bool real_keychain_enabled = false;
bool native_default_shell_enabled = false;
std::unique_ptr<kestrel::ProfileReservation> native_default_profile_reservation;
std::unique_ptr<kestrel::ProfileReservation> native_default_core_profile_reservation;
int native_default_profile_lock_fd = -1;
KestrelNativeProfileTransferController* native_profile_transfer = nil;
bool smoke_durable_library_seed = false;
bool smoke_durable_library_verify = false;
bool smoke_browser_backend = false;
bool smoke_isolated_automation = false;
bool smoke_isolated_automation_done = false;
bool smoke_credentials = false;
std::optional<std::string> smoke_user_browser_url;
std::optional<std::string> smoke_download_url;
std::optional<std::string> smoke_browser_backend_url;
std::optional<std::string> smoke_isolated_automation_url;
std::optional<std::string> smoke_isolated_upload_path;
bool smoke_user_browser_via_bridge = false;
CefRefPtr<CefWindow> kestrel_window;

std::optional<std::string> argument_value(int argc,
                                          char* argv[],
                                          const std::string& name) {
  for (int index = 1; index < argc - 1; ++index) {
    if (name == argv[index]) {
      return std::string(argv[index + 1]);
    }
  }
  return std::nullopt;
}

bool has_argument(int argc, char* argv[], const std::string& name) {
  for (int index = 1; index < argc; ++index) {
    if (name == argv[index]) {
      return true;
    }
  }
  return false;
}

std::string trim_ascii(std::string value) {
  const auto is_space = [](unsigned char character) {
    return std::isspace(character) != 0;
  };
  while (!value.empty() && is_space(value.front())) value.erase(value.begin());
  while (!value.empty() && is_space(value.back())) value.pop_back();
  return value;
}

bool has_control_character(const std::string& value) {
  return std::any_of(value.begin(), value.end(), [](unsigned char character) {
    return character < 0x20 || character == 0x7f;
  });
}

std::string renderer_safe_text(std::string value, size_t limit,
                               std::string_view fallback = "Untitled") {
  value.erase(std::remove_if(value.begin(), value.end(),
                             [](unsigned char character) {
                               return character < 0x20 || character == 0x7f;
                             }),
              value.end());
  if (value.size() > limit) value.resize(limit);
  return value.empty() ? std::string(fallback) : value;
}

std::string iso8601_now() {
  const auto now = std::chrono::system_clock::now();
  const auto seconds = std::chrono::time_point_cast<std::chrono::seconds>(now);
  const auto milliseconds = std::chrono::duration_cast<std::chrono::milliseconds>(
      now - seconds);
  const std::time_t seconds_since_epoch =
      std::chrono::system_clock::to_time_t(seconds);
  std::tm utc{};
  gmtime_r(&seconds_since_epoch, &utc);
  char date[32]{};
  std::strftime(date, sizeof(date), "%Y-%m-%dT%H:%M:%S", &utc);
  char result[40]{};
  std::snprintf(result, sizeof(result), "%s.%03lldZ", date,
                static_cast<long long>(milliseconds.count()));
  return result;
}

std::string native_uuid() {
  NSString* uuid = [[[NSUUID UUID] UUIDString] lowercaseString];
  return std::string([uuid UTF8String] ?: "");
}

std::string json_escape(const std::string& value) {
  std::string escaped;
  escaped.reserve(value.size() + 8);
  for (const unsigned char character : value) {
    switch (character) {
      case '\\':
        escaped += "\\\\";
        break;
      case '"':
        escaped += "\\\"";
        break;
      case '\n':
        escaped += "\\n";
        break;
      case '\r':
        escaped += "\\r";
        break;
      case '\t':
        escaped += "\\t";
        break;
      default:
        if (character < 0x20) {
          char buffer[8];
          std::snprintf(buffer, sizeof(buffer), "\\u%04x", character);
          escaped += buffer;
        } else {
          escaped.push_back(static_cast<char>(character));
        }
        break;
    }
  }
  return escaped;
}

std::string base64_encode_bytes(const uint8_t* data, size_t length) {
  if (!data || length == 0) return {};
  NSData* payload = [NSData dataWithBytes:data length:length];
  NSString* encoded =
      [payload base64EncodedStringWithOptions:0];
  return encoded ? std::string([encoded UTF8String] ?: "") : std::string();
}

std::vector<uint8_t> base64_decode_bytes(const std::string& encoded) {
  if (encoded.empty()) return {};
  NSData* payload = [[NSData alloc]
      initWithBase64EncodedString:@(encoded.c_str())
                          options:NSDataBase64DecodingIgnoreUnknownCharacters];
  if (!payload || payload.length == 0) return {};
  const auto* bytes = static_cast<const uint8_t*>(payload.bytes);
  return std::vector<uint8_t>(bytes, bytes + payload.length);
}

bool decode_png_to_rgba(const std::vector<uint8_t>& png, int* width,
                        int* height, std::vector<uint8_t>* rgba) {
  if (!width || !height || !rgba || png.empty()) return false;
  NSData* data = [NSData dataWithBytes:png.data() length:png.size()];
  CGImageSourceRef source =
      CGImageSourceCreateWithData((__bridge CFDataRef)data, nullptr);
  if (!source) return false;
  CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, nullptr);
  CFRelease(source);
  if (!image) return false;
  const size_t image_width = CGImageGetWidth(image);
  const size_t image_height = CGImageGetHeight(image);
  if (image_width == 0 || image_height == 0 ||
      image_width > 7680 || image_height > 4320) {
    CGImageRelease(image);
    return false;
  }
  std::vector<uint8_t> pixels(image_width * image_height * 4, 0);
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef context = CGBitmapContextCreate(
      pixels.data(), image_width, image_height, 8, image_width * 4, space,
      static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast) |
          static_cast<CGBitmapInfo>(kCGBitmapByteOrder32Big));
  CGColorSpaceRelease(space);
  if (!context) {
    CGImageRelease(image);
    return false;
  }
  CGContextDrawImage(context, CGRectMake(0, 0, image_width, image_height),
                     image);
  CGContextRelease(context);
  CGImageRelease(image);
  *width = static_cast<int>(image_width);
  *height = static_cast<int>(image_height);
  *rgba = std::move(pixels);
  return true;
}

std::string encode_screenshot_frame_json(int width, int height,
                                         const std::vector<uint8_t>& rgba,
                                         const std::vector<uint8_t>& png,
                                         bool visible_tab = false) {
  const std::string rgba_b64 =
      base64_encode_bytes(rgba.data(), rgba.size());
  const std::string png_b64 = base64_encode_bytes(png.data(), png.size());
  std::string json = "{\"width\":" + std::to_string(width) + ",\"height\":" +
                     std::to_string(height) +
                     ",\"rgba\":{\"__kestrel_binary_base64__\":\"" + rgba_b64 +
                     "\"},\"png\":{\"__kestrel_binary_base64__\":\"" + png_b64 +
                     "\"}";
  if (visible_tab) json += ",\"trust\":\"untrusted_browser\"";
  json += "}";
  return json;
}

std::string json_string_literal(const std::string& value) {
  CefRefPtr<CefValue> root = CefValue::Create();
  root->SetString(value);
  return CefWriteJSON(root, JSON_WRITER_DEFAULT).ToString();
}

std::string native_local_model_status() {
  // Reading this process-local hardware summary does not consult Keychain,
  // start a local runtime, or ask macOS for protected data. The native host
  // intentionally reports its local-model capability as unavailable until it
  // owns an explicit, user-approved local runtime lifecycle.
  NSProcessInfo* const process_info = [NSProcessInfo processInfo];
  const uint64_t memory_bytes =
      std::max<uint64_t>(1, static_cast<uint64_t>(process_info.physicalMemory));
  const int logical_cpus =
      std::max(1, static_cast<int>(process_info.activeProcessorCount));
  return "{\"ok\":true,\"systemProfile\":{\"platform\":\"darwin\","
         "\"architecture\":\"arm64\",\"memoryBytes\":" +
         std::to_string(memory_bytes) + ",\"logicalCpus\":" +
         std::to_string(logical_cpus) +
         "},\"ollamaAvailable\":false,\"localModels\":[],"
         "\"localRuntime\":{\"automaticSupported\":false,"
         "\"managedRuntime\":false,\"ollamaAvailable\":false,"
         "\"source\":\"none\",\"runtimeDownloadBytes\":145355166,"
         "\"localModels\":[],\"unavailableReason\":"
         "\"Local model setup is not available in the native Chromium host "
         "yet. Continue without a model or add one after this host migrates "
         "that runtime.\"},\"localModelError\":"
         "\"Local model setup is not available in the native Chromium host yet.\""
         "}";
}

std::optional<std::string> safe_user_browser_url(
    const std::string& candidate) {
  if (candidate.empty() || candidate.size() > 8 * 1024 ||
      has_control_character(candidate)) {
    return std::nullopt;
  }
  CefURLParts parts;
  if (!CefParseURL(candidate, parts)) return std::nullopt;
  const std::string scheme = CefString(&parts.scheme).ToString();
  const std::string host = CefString(&parts.host).ToString();
  if ((scheme != "http" && scheme != "https") || host.empty() ||
      !CefString(&parts.username).ToString().empty() ||
      !CefString(&parts.password).ToString().empty()) {
    return std::nullopt;
  }
  const std::string canonical = CefString(&parts.spec).ToString();
  if (canonical.empty() || canonical.size() > 8 * 1024) return std::nullopt;
  return canonical;
}

std::string http_origin_from_url(const std::string& url) {
  const auto scheme_end = url.find("://");
  if (scheme_end == std::string::npos) return {};
  const size_t host_start = scheme_end + 3;
  const size_t host_end = url.find_first_of("/?#", host_start);
  if (host_end == std::string::npos) return url;
  return url.substr(0, host_end);
}

std::optional<std::string> safe_extension_page_url(const std::string& candidate) {
  if (!chrome_tab_model_enabled || !user_extensions_enabled || candidate.size() > 8192 ||
      has_control_character(candidate)) return std::nullopt;
  CefURLParts parts;
  if (!CefParseURL(candidate, parts)) return std::nullopt;
  const std::string id = CefString(&parts.host).ToString();
  if (CefString(&parts.scheme) != "chrome-extension" || id.size() != 32 ||
      id.find_first_not_of("abcdefghijklmnop") != std::string::npos ||
      !CefString(&parts.username).empty() || !CefString(&parts.password).empty() ||
      !CefString(&parts.port).empty()) return std::nullopt;
  return CefString(&parts.spec).ToString();
}

bool is_about_blank_url(const std::string& url) {
  return url == "about:blank" || url.rfind("about:blank?", 0) == 0;
}

std::optional<std::string> normalize_user_browser_input(std::string input) {
  input = trim_ascii(std::move(input));
  if (input.empty()) return std::nullopt;
  if (input.size() > 8 * 1024 || has_control_character(input)) {
    return std::nullopt;
  }

  const size_t separator = input.find_first_of("/?#");
  const size_t colon = input.find(':');
  const bool has_explicit_scheme =
      colon != std::string::npos &&
      (separator == std::string::npos || colon < separator);
  if (has_explicit_scheme) {
    const auto web = safe_user_browser_url(input);
    return web ? web : safe_extension_page_url(input);
  }

  const bool has_whitespace = std::any_of(
      input.begin(), input.end(), [](unsigned char character) {
        return std::isspace(character) != 0;
      });
  const bool looks_like_loopback =
      input.starts_with("localhost") || input.starts_with("127.") ||
      input.starts_with("[::1]");
  const bool looks_like_host = looks_like_loopback ||
                               input.find('.') != std::string::npos;
  if (looks_like_host && !has_whitespace) {
    return safe_user_browser_url(
        std::string(looks_like_loopback ? "http://" : "https://") + input);
  }

  const std::string query = CefURIEncode(input, false).ToString();
  return safe_user_browser_url("https://www.google.com/search?q=" + query);
}

class KestrelRendererSchemeFactory final : public CefSchemeHandlerFactory {
 public:
  explicit KestrelRendererSchemeFactory(std::string resource_root)
      : resource_root_(std::move(resource_root)) {}

  CefRefPtr<CefResourceHandler> Create(
      CefRefPtr<CefBrowser> browser,
      CefRefPtr<CefFrame> frame,
      const CefString& scheme_name,
      CefRefPtr<CefRequest> request) override {
    CefURLParts parts;
    if (!request || !CefParseURL(request->GetURL(), parts) ||
        CefString(&parts.host).ToString() != "app") {
      return nullptr;
    }
    std::string path = CefString(&parts.path).ToString();
    if (path.empty() || path == "/") path = "/index.html";
    if (path.front() != '/') return nullptr;
    const std::string relative_path = path.substr(1);
    if (!is_allowed_path(relative_path)) return nullptr;
    const std::string file_path = resource_root_ + "/" + relative_path;
    CefRefPtr<CefStreamReader> stream =
        CefStreamReader::CreateForFile(file_path);
    if (!stream) return nullptr;

    const size_t extension_start = relative_path.rfind('.');
    CefString mime_type =
        extension_start == std::string::npos
            ? CefString()
            : CefGetMimeType(relative_path.substr(extension_start + 1));
    if (mime_type.empty()) mime_type = "application/octet-stream";
    CefResponse::HeaderMap headers;
    headers.insert({"Cross-Origin-Resource-Policy", "same-origin"});
    headers.insert({"X-Content-Type-Options", "nosniff"});
    return new CefStreamResourceHandler(
        200, "OK", mime_type, headers, stream);
  }

 private:
  static bool is_allowed_path(const std::string& path) {
    if (path.empty() || path.size() > 4 * 1024 ||
        path.find("..") != std::string::npos) {
      return false;
    }
    for (const unsigned char character : path) {
      if (!(std::isalnum(character) || character == '/' ||
            character == '.' || character == '-' || character == '_')) {
        return false;
      }
    }
    return true;
  }

  std::string resource_root_;

  IMPLEMENT_REFCOUNTING(KestrelRendererSchemeFactory);
};

CefRefPtr<KestrelRendererSchemeFactory> renderer_scheme_factory;

bool register_renderer_scheme() {
  if (!full_renderer_enabled) return true;
  renderer_scheme_factory =
      new KestrelRendererSchemeFactory(renderer_resource_root);
  return CefRegisterSchemeHandlerFactory(
      "kestrel", "app", renderer_scheme_factory);
}

// Kestrel owns its browser chrome in the React renderer. Alloy BrowserViews
// keep CEF in content-runtime mode, which supports multiple sibling views in
// one native window and avoids bringing Chrome's own profile UI/services along
// for the ride.
class KestrelAlloyBrowserViewDelegate final : public CefBrowserViewDelegate {
 public:
  cef_runtime_style_t GetBrowserRuntimeStyle() override {
    return CEF_RUNTIME_STYLE_ALLOY;
  }

 private:
  IMPLEMENT_REFCOUNTING(KestrelAlloyBrowserViewDelegate);
};

// CEF's Chrome runtime supplies Chrome tab ownership for extension APIs. Keep this
// delegate limited to the one extension-capable user surface in the opt-in
// same-window probe; the privileged React shell remains an Alloy sibling and
// continues to own Kestrel's visible chrome.
class KestrelChromeBrowserViewDelegate final : public CefBrowserViewDelegate {
 public:
  cef_runtime_style_t GetBrowserRuntimeStyle() override {
    return CEF_RUNTIME_STYLE_CHROME;
  }

  ChromeToolbarType GetChromeToolbarType(
      CefRefPtr<CefBrowserView> browser_view) override {
    return CEF_CTT_NONE;
  }

 private:
  IMPLEMENT_REFCOUNTING(KestrelChromeBrowserViewDelegate);
};

class KestrelClient;
KestrelClient* client_instance = nullptr;
void schedule_close_after_ready();
void post_bridge_teardown(CefRefPtr<KestrelClient> client);
void post_bridge_router_release(CefRefPtr<KestrelClient> client);
void post_core_relay_line(CefRefPtr<KestrelClient> client, std::string line);
void post_core_relay_termination(CefRefPtr<KestrelClient> client);
void post_user_browser_close_cleanup(CefRefPtr<KestrelClient> client);
void post_user_browser_creation(
    CefRefPtr<KestrelClient> client,
    std::string input,
    bool active,
    CefRefPtr<CefMessageRouterBrowserSide::Callback> callback);

// Fixed host scripts for isolated automation. Never concatenate model text into
// these expressions; action payloads are JSON-escaped and passed as literals.
constexpr char kAutomationSnapshotScript[] = R"JS(
(() => {
  const nodes = Array.from(document.querySelectorAll(
    'button, a[href], input:not([type="hidden"]), textarea, select'));
  const interactive = [];
  const children = [];
  let truncated = false;
  let index = 0;
  for (const el of nodes) {
    if (interactive.length >= 200) { truncated = true; break; }
    const style = getComputedStyle(el);
    if (style.display === 'none' || style.visibility === 'hidden' ||
        style.visibility === 'collapse' || Number(style.opacity) <= 0 ||
        el.getClientRects().length === 0) continue;
    const inputType = (el.getAttribute('type') || '').toLowerCase();
    const hint = [inputType, el.autocomplete, el.name, el.id,
      el.getAttribute('aria-label'), el.getAttribute('placeholder')].filter(Boolean).join(' ');
    if (inputType === 'password' ||
        /(?:current|new)[-_ ]password|one[-_ ]time[-_ ]code|\botp\b|recovery[-_ ]code|verification[-_ ]code|security[-_ ]code|\b(?:cvv|cvc)\b|api[-_ ]key|access[-_ ]token|private[-_ ]key/i.test(hint)) continue;
    const ref = 'e' + (++index);
    el.setAttribute('data-kestrel-ref', ref);
    let role = 'button';
    const tag = el.tagName;
    if (tag === 'INPUT' || tag === 'TEXTAREA') role = 'textbox';
    else if (tag === 'SELECT') role = 'combobox';
    else if (tag === 'A') role = 'link';
    const name = String(
      el.getAttribute('aria-label') || el.labels?.[0]?.innerText || el.innerText ||
      el.getAttribute('name') || el.id || tag).slice(0, 200);
    interactive.push({ ref, role, name, tag, inputType });
    children.push({ role, name, ref });
  }
  return JSON.stringify({
    interactive,
    accessibilityTree: {
      role: 'RootWebArea',
      name: String(document.title || '').slice(0, 500),
      children
    },
    truncated
  });
})()
)JS";

constexpr char kAutomationScreenshotGuardScript[] = R"JS(
(() => {
  const sensitiveName =
    /(?:\b(?:new|current|old|confirm(?:ation)?|repeat)?\s*password\b|\b(?:one\s*time|recovery|verification|security)\s*(?:code|passcode|pin)\b|\botp\b|\b(?:cvv|cvc)\b|\bapi\s*(?:key|token)\b|\baccess\s*token\b|\bprivate\s*key\b)/i;
  const nodes = Array.from(document.querySelectorAll(
    'input:not([type="hidden"]), textarea'));
  for (const el of nodes) {
    const style = getComputedStyle(el);
    if (style.display === 'none' || style.visibility === 'hidden' ||
        style.visibility === 'collapse' || Number(style.opacity) <= 0 ||
        el.getClientRects().length === 0) continue;
    const inputType = (el.getAttribute('type') || '').toLowerCase();
    if (inputType === 'password') return JSON.stringify({ sensitive: true });
    const name = String(
      el.getAttribute('aria-label') || el.getAttribute('placeholder') ||
      el.getAttribute('name') || el.id || '').slice(0, 200);
    if (sensitiveName.test(name)) return JSON.stringify({ sensitive: true });
  }
  return JSON.stringify({ sensitive: false });
})()
)JS";

constexpr char kVisibleContextScript[] = R"JS(
(() => {
  const limit = (value, maximum) =>
    String(value ?? "").replace(/\s+/g, " ").trim().slice(0, maximum);
  const visible = (node) => {
    const rect = node.getBoundingClientRect();
    const style = getComputedStyle(node);
    return rect.width > 0 && rect.height > 0 && rect.bottom >= 0 &&
      rect.right >= 0 && rect.top <= innerHeight && rect.left <= innerWidth &&
      style.visibility !== "hidden" && style.display !== "none" &&
      Number(style.opacity) > 0;
  };
  const sensitiveField = (node) => {
    const hint = [
      node.type, node.autocomplete, node.name, node.id,
      node.getAttribute("aria-label"), node.placeholder
    ].filter(Boolean).join(" ").toLowerCase();
    return (node instanceof HTMLInputElement || node instanceof HTMLTextAreaElement) && (
      node.type === "password" ||
      /(?:current|new)[-_ ]password|one[-_ ]time[-_ ]code|\botp\b|recovery[-_ ]code|verification[-_ ]code|security[-_ ]code|\b(?:cvv|cvc)\b|api[-_ ]key|access[-_ ]token|private[-_ ]key/.test(hint)
    );
  };
  const readableText = (node) => {
    const walker = document.createTreeWalker(node, NodeFilter.SHOW_TEXT);
    const parts = [];
    let length = 0;
    let current;
    while ((current = walker.nextNode())) {
      const parent = current.parentElement;
      if (!parent || parent.closest("input,textarea,select,script,style,[contenteditable]")) continue;
      if (visible(parent)) {
        parts.push(current.textContent);
        length += current.textContent.length + 1;
      }
      if (length >= 40000) break;
    }
    return parts.join(" ");
  };
  const visibleText = limit(document.body ? readableText(document.body) : "", 40000);
  const links = Array.from(document.querySelectorAll("a[href]"))
    .filter((node) => {
      try {
        const url = new URL(node.href);
        return visible(node) && /^https?:$/.test(url.protocol) && !url.username && !url.password;
      } catch { return false; }
    })
    .slice(0, 100).map((node) => ({
      text: limit(node.innerText || node.textContent, 500),
      url: String(node.href || "").slice(0, 8192)
    }));
  const forms = Array.from(document.querySelectorAll(
    "input,textarea,select,button")).filter(visible).slice(0, 60).map((node) =>
    sensitiveField(node)
      ? { label: "Sensitive field", type: "sensitive", name: "" }
      : {
          label: limit(
            node.labels?.[0]?.innerText || node.getAttribute("aria-label") ||
            node.placeholder || node.innerText, 500),
          type: limit(node.type || node.tagName.toLowerCase(), 100),
          name: limit(node.name || node.id, 500)
        });
  const active = document.activeElement;
  return JSON.stringify({
    description: limit(
      document.querySelector('meta[name="description"]')?.content, 2000),
    selectedText: active instanceof Element && sensitiveField(active)
      ? ""
      : limit(getSelection()?.toString(), 20000),
    visibleText,
    headings: Array.from(document.querySelectorAll("h1,h2,h3,h4,h5,h6"))
      .filter(visible).slice(0, 60)
      .map((node) => limit(node.innerText || node.textContent, 500))
      .filter(Boolean),
    links,
    forms,
    viewport: {
      width: Math.max(1, Math.round(innerWidth)),
      height: Math.max(1, Math.round(innerHeight)),
      scrollX, scrollY
    }
  });
})()
)JS";

class KestrelAutomationDevToolsObserver final
    : public CefDevToolsMessageObserver {
 public:
  using ResultHandler =
      std::function<void(int message_id, bool success, std::string result_json)>;
  using AttachHandler = std::function<void()>;

  KestrelAutomationDevToolsObserver(ResultHandler on_result,
                                    AttachHandler on_attached)
      : on_result_(std::move(on_result)),
        on_attached_(std::move(on_attached)) {}

  void OnDevToolsMethodResult(CefRefPtr<CefBrowser> browser,
                              int message_id,
                              bool success,
                              const void* result,
                              size_t result_size) override {
    (void)browser;
    if (!on_result_) return;
    std::string json;
    if (result && result_size > 0) {
      json.assign(static_cast<const char*>(result), result_size);
    }
    on_result_(message_id, success, std::move(json));
  }

  void OnDevToolsAgentAttached(CefRefPtr<CefBrowser> browser) override {
    (void)browser;
    if (on_attached_) on_attached_();
  }

 private:
  ResultHandler on_result_;
  AttachHandler on_attached_;
  IMPLEMENT_REFCOUNTING(KestrelAutomationDevToolsObserver);
};

// A request context is created asynchronously. In particular, CEF 152 will
// return a context object before it is ready to create a BrowserView. Keep the
// native browser profile lazy, but wait for this callback before attaching the
// first user tab to the window.
class KestrelUserBrowserContextHandler final : public CefRequestContextHandler {
 public:
  using ContextInitialized =
      std::function<void(CefRefPtr<CefRequestContext> request_context)>;

  explicit KestrelUserBrowserContextHandler(ContextInitialized on_initialized)
      : on_initialized_(std::move(on_initialized)) {}

  void OnRequestContextInitialized(
      CefRefPtr<CefRequestContext> request_context) override {
    if (on_initialized_) on_initialized_(request_context);
  }

 private:
  ContextInitialized on_initialized_;

  IMPLEMENT_REFCOUNTING(KestrelUserBrowserContextHandler);
};

// User pages deliberately use a different client from the privileged Kestrel
// UI. It owns no renderer bridge, rejects non-HTTP(S) top-level navigation,
// and captures downloads into the host's durable browser library.
class KestrelUserBrowserClient final : public CefClient,
                                       public CefLifeSpanHandler,
                                       public CefLoadHandler,
                                       public CefDisplayHandler,
                                       public CefRequestHandler,
                                       public CefDownloadHandler,
                                       public CefFocusHandler {
 public:
  using BrowserCreated = std::function<void(const std::string&,
                                            CefRefPtr<CefBrowser>)>;
  using LoadingChanged = std::function<void(const std::string&, bool, bool,
                                            bool)>;
  using StringChanged =
      std::function<void(const std::string&, const std::string&)>;
  using NavigationBlocked = std::function<void(const std::string&)>;
  using BrowserClosed = std::function<void(const std::string&, int)>;
  using PopupRequested =
      std::function<void(const std::string& opener_tab_id, const std::string& url)>;
  using DownloadPathResolver =
      std::function<std::string(const std::string& suggested_name)>;
  using DownloadUpdated = std::function<void(
      const std::string& tab_id, uint32_t cef_download_id,
      const std::string& source_url, const std::string& filename,
      const std::string& full_path, int64_t received_bytes, int64_t total_bytes,
      const std::string& status, CefRefPtr<CefDownloadItemCallback> callback)>;

  KestrelUserBrowserClient(std::string tab_id, BrowserCreated on_created,
                           LoadingChanged on_loading,
                           StringChanged on_address,
                           StringChanged on_title,
                           StringChanged on_load_end,
                           NavigationBlocked on_navigation_blocked,
                           BrowserClosed on_closed,
                           PopupRequested on_popup,
                           DownloadPathResolver resolve_download_path,
                           DownloadUpdated on_download_updated,
                           bool automation_mode = false,
                           std::set<std::string> allowed_origins = {})
      : tab_id_(std::move(tab_id)),
        on_created_(std::move(on_created)),
        on_loading_(std::move(on_loading)),
        on_address_(std::move(on_address)),
        on_title_(std::move(on_title)),
        on_load_end_(std::move(on_load_end)),
        on_navigation_blocked_(std::move(on_navigation_blocked)),
        on_closed_(std::move(on_closed)),
        on_popup_(std::move(on_popup)),
        resolve_download_path_(std::move(resolve_download_path)),
        on_download_updated_(std::move(on_download_updated)),
        automation_mode_(automation_mode),
        allowed_origins_(std::move(allowed_origins)) {}

  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

  CefRefPtr<CefDownloadHandler> GetDownloadHandler() override { return this; }
  CefRefPtr<CefFocusHandler> GetFocusHandler() override { return this; }

  void UseChromeTabModel(
      std::function<std::string(CefRefPtr<CefBrowser>)> resolve_tab,
      std::function<void(const std::string&)> on_focus) {
    resolve_tab_ = std::move(resolve_tab);
    on_focus_ = std::move(on_focus);
  }

  void OnGotFocus(CefRefPtr<CefBrowser> browser) override {
    if (on_focus_) on_focus_(TabId(browser));
  }

  bool CanDownload(CefRefPtr<CefBrowser> browser,
                   const CefString& url,
                   const CefString& request_method) override {
    const std::string method = request_method.ToString();
    if (method != "GET" && method != "POST") return false;
    const auto safe = safe_user_browser_url(url.ToString());
    if (!safe) return false;
    if (!automation_mode_ || allowed_origins_.empty()) return true;
    return allowed_origins_.count(http_origin_from_url(*safe)) > 0;
  }

  bool OnBeforeDownload(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefDownloadItem> download_item,
                        const CefString& suggested_name,
                        CefRefPtr<CefBeforeDownloadCallback> callback) override {
    if (!download_item || !download_item->IsValid() || !callback) return false;
    const auto source = safe_user_browser_url(download_item->GetURL().ToString());
    if (!source || !resolve_download_path_) return false;
    const std::string path = resolve_download_path_(suggested_name.ToString());
    if (path.empty()) return false;
    callback->Continue(path, false);
    return true;
  }

  void OnDownloadUpdated(CefRefPtr<CefBrowser> browser,
                         CefRefPtr<CefDownloadItem> download_item,
                         CefRefPtr<CefDownloadItemCallback> callback) override {
    if (!download_item || !download_item->IsValid() || !on_download_updated_) {
      return;
    }
    std::string status = "progressing";
    if (download_item->IsComplete()) status = "completed";
    else if (download_item->IsCanceled()) status = "cancelled";
    else if (download_item->IsInterrupted()) status = "failed";
    else if (download_item->IsInProgress()) status = "progressing";
    std::string filename = download_item->GetSuggestedFileName().ToString();
    if (filename.empty()) {
      const std::string full_path = download_item->GetFullPath().ToString();
      const auto slash = full_path.find_last_of('/');
      filename = slash == std::string::npos ? full_path
                                            : full_path.substr(slash + 1);
    }
    on_download_updated_(
        TabId(browser), download_item->GetId(), download_item->GetURL().ToString(),
        filename, download_item->GetFullPath().ToString(),
        download_item->GetReceivedBytes(), download_item->GetTotalBytes(),
        status, callback);
  }

  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    if (!automation_mode_) browser->GetHost()->SetAccessibilityState(STATE_ENABLED);
    if (on_created_) on_created_(TabId(browser), browser);
  }

  bool OnBeforePopup(CefRefPtr<CefBrowser> browser,
                     CefRefPtr<CefFrame> frame,
                     int popup_id,
                     const CefString& target_url,
                     const CefString& target_frame_name,
                     WindowOpenDisposition target_disposition,
                     bool user_gesture,
                     const CefPopupFeatures& popup_features,
                     CefWindowInfo& window_info,
                     CefRefPtr<CefClient>& client,
                     CefBrowserSettings& settings,
                     CefRefPtr<CefDictionaryValue>& extra_info,
                     bool* no_javascript_access) override {
    // The normal Chrome host owns the real TabStripModel. Let Chromium create
    // its HTTP(S) popup/tab without replaying the URL into another browser.
    if (resolve_tab_) {
      const std::string url = target_url.ToString();
      if (safe_user_browser_url(url) || is_about_blank_url(url) ||
          url.starts_with("chrome-extension://")) return false;
    }
    // Adopt HTTP(S) popups as sibling user tabs in the Alloy window. Cancel the
    // default CEF popup window so opener/context stays inside Kestrel's host.
    const auto safe_url = safe_user_browser_url(target_url.ToString());
    if (safe_url && on_popup_) {
      on_popup_(TabId(browser), *safe_url);
      std::cout << "KESTREL_NATIVE_CHROMIUM_USER_BROWSER_POPUP_ADOPTED url="
                << *safe_url << std::endl;
    }
    return true;
  }

  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                            bool is_loading,
                            bool can_go_back,
                            bool can_go_forward) override {
    if (on_loading_)
      on_loading_(TabId(browser), is_loading, can_go_back, can_go_forward);
  }

  void OnLoadEnd(CefRefPtr<CefBrowser> browser,
                 CefRefPtr<CefFrame> frame,
                 int http_status_code) override {
    if (!frame || !frame->IsMain() || !on_load_end_) return;
    on_load_end_(TabId(browser), frame->GetURL().ToString());
  }

  void OnAddressChange(CefRefPtr<CefBrowser> browser,
                       CefRefPtr<CefFrame> frame,
                       const CefString& url) override {
    if (!frame || !frame->IsMain() || !on_address_) return;
    auto safe_url = safe_user_browser_url(url.ToString());
    if (!safe_url) safe_url = safe_extension_page_url(url.ToString());
    if (safe_url) on_address_(TabId(browser), *safe_url);
  }

  void OnTitleChange(CefRefPtr<CefBrowser> browser,
                     const CefString& title) override {
    if (on_title_)
      on_title_(TabId(browser), renderer_safe_text(title.ToString(), 500));
  }

  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> request,
                      bool user_gesture,
                      bool is_redirect) override {
    if (!frame || !frame->IsMain() || !request) return false;
    const std::string url = request->GetURL().ToString();
    if (resolve_tab_ && (is_about_blank_url(url) ||
                        url == "chrome://newtab/" ||
                        url == "chrome://extensions/" ||
                        url.starts_with("chrome-extension://"))) return false;
    if (automation_mode_ && is_about_blank_url(url)) return false;
    const auto safe = safe_user_browser_url(url);
    if (safe) {
      if (automation_mode_ && !allowed_origins_.empty() &&
          allowed_origins_.count(http_origin_from_url(*safe)) == 0) {
        if (on_navigation_blocked_) on_navigation_blocked_(TabId(browser));
        return true;
      }
      return false;
    }
    if (on_navigation_blocked_) on_navigation_blocked_(TabId(browser));
    return true;
  }

  bool DoClose(CefRefPtr<CefBrowser> browser) override {
    (void)browser;
    return false;
  }

  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    if (on_closed_) on_closed_(TabId(browser), browser ? browser->GetIdentifier() : 0);
  }

 private:
  std::string TabId(CefRefPtr<CefBrowser> browser) {
    return resolve_tab_ ? resolve_tab_(browser) : tab_id_;
  }
  std::function<std::string(CefRefPtr<CefBrowser>)> resolve_tab_;
  std::function<void(const std::string&)> on_focus_;
  std::string tab_id_;
  BrowserCreated on_created_;
  LoadingChanged on_loading_;
  StringChanged on_address_;
  StringChanged on_title_;
  StringChanged on_load_end_;
  NavigationBlocked on_navigation_blocked_;
  BrowserClosed on_closed_;
  PopupRequested on_popup_;
  DownloadPathResolver resolve_download_path_;
  DownloadUpdated on_download_updated_;
  bool automation_mode_ = false;
  std::set<std::string> allowed_origins_;

  IMPLEMENT_REFCOUNTING(KestrelUserBrowserClient);
};

struct NativeAutomationElementRef {
  std::string role;
  std::string tag;
  std::string input_type;
};

struct NativeAutomationSession {
  std::string id;
  std::set<std::string> allowed_origins;
  std::string url = "about:blank";
  std::string title = "New Tab";
  bool loading = false;
  bool closing = false;
  bool browser_ready = false;
  bool context_ready = false;
  bool devtools_attached = false;
  std::string pending_navigate_request_id;
  std::string pending_navigate_target_url;
  std::string pending_navigate_url;
  std::string pending_snapshot_request_id;
  std::string pending_act_request_id;
  std::string pending_screenshot_request_id;
  std::string pending_viewport_request_id;
  std::string pending_upload_request_id;
  std::string pending_upload_selector;
  std::vector<std::string> pending_upload_paths;
  int viewport_width = 1280;
  int viewport_height = 720;
  double viewport_device_scale_factor = 1.0;
  std::map<std::string, NativeAutomationElementRef> element_refs;
  std::map<int, std::string> pending_devtools_kinds;
  CefRefPtr<KestrelUserBrowserClient> client;
  CefRefPtr<CefBrowserView> view;
  CefRefPtr<CefRequestContext> context;
  CefRefPtr<KestrelUserBrowserContextHandler> context_handler;
  CefRefPtr<CefRegistration> devtools_registration;
};

struct NativeUserBrowserTab {
  std::string id;
  std::string title;
  std::string url;
  std::string created_at;
  std::string last_active_at;
  std::string error;
  bool loading = false;
  bool can_go_back = false;
  bool can_go_forward = false;
  bool discarded = false;
  bool crashed = false;
  bool closing = false;
  bool browser_closed = false;
  bool devtools_attached = false;
  bool chrome_style = false;
  bool native_home = false;
  int browser_id = 0;
  int viewport_width = 1280;
  int viewport_height = 720;
  std::string pending_screenshot_request_id;
  std::string pending_snapshot_request_id;
  std::string pending_act_request_id;
  std::string pending_context_request_id;
  std::string pending_context_url;
  std::map<std::string, NativeAutomationElementRef> element_refs;
  std::map<int, std::string> pending_devtools_kinds;
  std::map<int, CefRefPtr<CefMessageRouterBrowserSide::Callback>>
      pending_password_fill_callbacks;
  std::map<int, std::string> pending_password_fill_urls;
  CefRefPtr<KestrelUserBrowserClient> client;
  CefRefPtr<CefBrowserView> view;
  CefRefPtr<CefBrowser> native_browser;
  CefRefPtr<CefBrowser> Browser() const {
    return native_browser ? native_browser : (view ? view->GetBrowser() : nullptr);
  }
  CefRefPtr<CefRegistration> devtools_registration;
};

class KestrelBridgeQueryHandler final
    : public CefMessageRouterBrowserSide::Handler {
 public:
  using CoreRequestDispatcher = std::function<void(
      const std::string& request,
      CefRefPtr<CefMessageRouterBrowserSide::Callback> callback)>;
  using HostRequestDispatcher = std::function<bool(
      CefRefPtr<CefDictionaryValue> request,
      CefRefPtr<CefMessageRouterBrowserSide::Callback> callback)>;

  KestrelBridgeQueryHandler(std::string allowed_shell_url,
                            HostRequestDispatcher host_request_dispatcher,
                            CoreRequestDispatcher core_request_dispatcher)
      : allowed_shell_url_(std::move(allowed_shell_url)),
        host_request_dispatcher_(std::move(host_request_dispatcher)),
        core_request_dispatcher_(std::move(core_request_dispatcher)) {}

  bool OnQuery(
      CefRefPtr<CefBrowser> browser,
      CefRefPtr<CefFrame> frame,
      int64_t query_id,
      const CefString& request,
      bool persistent,
      CefRefPtr<CefMessageRouterBrowserSide::Callback> callback) override {
    if (!frame || !frame->IsMain() ||
        frame->GetURL().ToString() != allowed_shell_url_) {
      callback->Failure(403, "Kestrel native bridge rejects this document.");
      return true;
    }
    if (request.length() > 256 * 1024) {
      callback->Failure(413, "Kestrel native bridge request was too large.");
      return true;
    }
    if (!bridge_ready_logged_) {
      bridge_ready_logged_ = true;
      std::cout << "KESTREL_NATIVE_CHROMIUM_RENDERER_BRIDGE_READY"
                << std::endl;
    }
    CefRefPtr<CefValue> envelope =
        CefParseJSON(request, JSON_PARSER_RFC);
    if (!envelope || envelope->GetType() != VTYPE_DICTIONARY) {
      callback->Failure(400, "Kestrel native bridge request was invalid.");
      return true;
    }
    CefRefPtr<CefDictionaryValue> value = envelope->GetDictionary();
    const std::string kind = value->GetString("kind").ToString();
    if (kind == "subscribe") {
      const std::string channel = value->GetString("channel").ToString();
      if (!persistent || !is_allowed_channel(channel)) {
        callback->Failure(400, "Kestrel native bridge subscription was invalid.");
        return true;
      }
      subscriptions_.emplace(
          query_id,
          Subscription{channel, callback});
      return true;
    }
    if (kind != "request" || persistent) {
      callback->Failure(400, "Kestrel native bridge envelope was invalid.");
      return true;
    }
    CefRefPtr<CefDictionaryValue> bridge_request =
        value->GetDictionary("request");
    if (!bridge_request ||
        bridge_request->GetType("type") != VTYPE_STRING) {
      callback->Failure(400, "Kestrel native bridge command was invalid.");
      return true;
    }
    if (bridge_request->GetString("type").ToString() ==
        "native-host-status") {
      const std::string status = std::string("{\"ok\":true,\"host\":\"chromium-cef\",\"profile\":\"") +
          (durable_profile_enabled ? "durable-isolated" : "isolated") +
          "\",\"credentialStorage\":\"disabled\",\"core\":\"ephemeral-or-unavailable\",\"browser\":\"" +
          (durable_profile_enabled
               ? "native-cef-durable-library"
               : "native-cef-in-memory-tabs") +
          "\",\"userExtensions\":\"" +
          (user_extensions_enabled ? "enabled-on-user-profile" : "disabled") +
          "\",\"durableProfile\":" +
          (durable_profile_enabled ? "true" : "false") +
          ",\"durableBrowserLibrary\":" +
          (durable_profile_enabled ? "true" : "false") + "}";
      callback->Success(status);
      std::cout << "KESTREL_NATIVE_CHROMIUM_BRIDGE_REQUEST_OK"
                << std::endl;
      return true;
    }
    if (host_request_dispatcher_ &&
        host_request_dispatcher_(bridge_request->Copy(false), callback)) {
      return true;
    }
    CefRefPtr<CefValue> core_request = CefValue::Create();
    if (!core_request->SetDictionary(bridge_request->Copy(false))) {
      callback->Failure(500, "Kestrel native bridge could not serialize the command.");
      return true;
    }
    const CefString serialized =
        CefWriteJSON(core_request, JSON_WRITER_DEFAULT);
    if (serialized.empty()) {
      callback->Failure(500, "Kestrel native bridge could not encode the command.");
      return true;
    }
    core_request_dispatcher_(serialized.ToString(), callback);
    return true;
  }

  void OnQueryCanceled(CefRefPtr<CefBrowser> browser,
                       CefRefPtr<CefFrame> frame,
                       int64_t query_id) override {
    subscriptions_.erase(query_id);
  }

  void Publish(const std::string& channel, const std::string& event) {
    for (const auto& [query_id, subscription] : subscriptions_) {
      if (subscription.channel == channel) {
        subscription.callback->Success(event);
      }
    }
  }

 private:
  struct Subscription {
    std::string channel;
    CefRefPtr<CefMessageRouterBrowserSide::Callback> callback;
  };

  static bool is_allowed_channel(const std::string& channel) {
    return channel == "browser-event" || channel == "window-focus" ||
           channel == "password-prompt" || channel == "payment-prompt" ||
           channel == "browser-command" || channel == "deep-link" ||
           channel == "external-intake" || channel == "snapshot" ||
           channel == "pet-status" || channel == "pet-activity" ||
           channel == "runtime-event" || channel == "agent-stream" ||
           channel == "local-runtime-progress";
  }

  std::string allowed_shell_url_;
  HostRequestDispatcher host_request_dispatcher_;
  CoreRequestDispatcher core_request_dispatcher_;
  std::map<int64_t, Subscription> subscriptions_;
  bool bridge_ready_logged_ = false;
};

class KestrelClient : public CefClient,
                      public CefLifeSpanHandler,
                      public CefLoadHandler,
                      public CefRequestHandler {
 public:
  KestrelClient(std::string allowed_shell_url,
                NSString* isolated_profile_root,
                NSString* isolated_core_profile_root,
                bool enable_ephemeral_core,
                bool enable_user_extensions,
                bool enable_chrome_extension_view)
      : user_extensions_enabled_(enable_user_extensions),
        chrome_extension_view_enabled_(enable_chrome_extension_view),
        bridge_handler_(
            std::make_unique<KestrelBridgeQueryHandler>(
                std::move(allowed_shell_url),
                [this](
                    CefRefPtr<CefDictionaryValue> request,
                    CefRefPtr<CefMessageRouterBrowserSide::Callback> callback) {
                  return DispatchNativeHostRequest(request, callback);
                },
                [this](
                    const std::string& request,
                    CefRefPtr<CefMessageRouterBrowserSide::Callback> callback) {
                  DispatchCoreRequest(request, callback);
        })) {
    client_instance = this;
    // The raw-shell backend fixture has no React layout reporter. Give its
    // actual user tab a visible viewport, as browser-set-content-bounds does
    // in the product, so the smoke exercises rendered text and form metadata.
    if (smoke_browser_backend) user_browser_view_visible_ = true;
    bridge_router_ =
        CefMessageRouterBrowserSide::Create(KestrelBridgeRouterConfig());
    if (isolated_profile_root) {
      isolated_profile_root_ =
          std::string([isolated_profile_root fileSystemRepresentation] ?: "");
      // When user extensions are enabled, Chromium's --load-extension path
      // lands in the default profile (isolated root). Keep the privileged
      // shell on a separate cache so extension storage never shares it.
      user_browser_cache_path_ =
          user_extensions_enabled_
              ? isolated_profile_root_
              : isolated_profile_root_ + "/user-browser";
      isolated_core_profile_root_ = isolated_core_profile_root
          ? std::string([isolated_core_profile_root fileSystemRepresentation] ?: "")
          : isolated_profile_root_;
      if (durable_profile_enabled) {
        browser_library_.Load(isolated_profile_root_);
        std::cout << "KESTREL_NATIVE_CHROMIUM_DURABLE_LIBRARY_LOADED"
                  << " bookmarks=" << browser_library_.bookmarks.size()
                  << " history=" << browser_library_.history.size()
                  << " downloads=" << browser_library_.downloads.size()
                  << " permissions="
                  << browser_library_.site_permissions.size() << std::endl;
      }
      std::string browser_vault_error;
      native_browser_vault_opened_ =
          native_browser_vault_.Open(isolated_profile_root_,
                                     &browser_vault_error);
      if (!native_browser_vault_opened_) {
        std::cerr << "KESTREL_NATIVE_CHROMIUM_BROWSER_VAULT_UNAVAILABLE: "
                  << browser_vault_error << std::endl;
      }
      std::string credential_error;
      const NativeCredentialStorageMode credential_mode =
          real_keychain_enabled ? NativeCredentialStorageMode::Keychain
                                : NativeCredentialStorageMode::ProfileSealed;
      // This legacy workbench's sealed fixture format keeps a local raw key.
      // Production UI credentials belong to the protected Core store. Never
      // turn this historical test format into the no-Keychain production path.
      if (!disposable_test_profile_key_enabled ||
          !credential_store_.Open(isolated_profile_root_, credential_mode,
                                  &credential_error)) {
        if (credential_error.empty()) credential_error = "Legacy credential fixtures require an explicitly marked disposable test profile.";
        credential_store_opened_ = false;
        std::cerr << "Kestrel credential bootstrap unavailable: "
                  << credential_error << std::endl;
      } else {
        credential_store_opened_ = true;
        std::cout << "KESTREL_NATIVE_CHROMIUM_CREDENTIAL_STORAGE mode="
                  << credential_store_.mode_name() << std::endl;
      }
    }
    NativeUserBrowserTab& initial_tab = CreateBlankUserBrowserTab(true);
    if (chrome_extension_view_enabled_ || chrome_tab_model_enabled) {
      // A Chrome BrowserView must be the first BrowserView attached to a
      // Chrome Window. Create it before the privileged Alloy shell is added;
      // the React tab rail can navigate this initial about:blank surface.
      initial_tab.url = "about:blank";
      initial_tab.native_home = chrome_tab_model_enabled;
      std::string error;
      if (!EnsureUserBrowserContext(&error)) {
        std::cerr << "Kestrel could not initialize its Chrome extension view: "
                  << error << std::endl;
      }
    }
    if (!bridge_router_ ||
        !bridge_router_->AddHandler(bridge_handler_.get(), true)) {
      std::cerr << "Kestrel could not initialize its native Chromium bridge."
                << std::endl;
    }
    if (enable_ephemeral_core) {
      StartEphemeralCore(isolated_core_profile_root ?: isolated_profile_root);
    }
  }
  ~KestrelClient() override {
    if (native_owner_alive_) *native_owner_alive_ = false;
    // CEF has already started releasing the BrowserView graph by the time the
    // owning client is destructed. Do not mutate that graph here: CEF 152
    // correctly rejects retaining or releasing an object while its destructor
    // is active. BrowserView teardown happens in DoClose(), while the top-level
    // window is still valid.
    StopCoreRelay();
    client_instance = nullptr;
  }

  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    browser_ = browser;
    if (chrome_window_) {
      chrome_window_->SetShellBrowser(browser);
      chrome_window_->Present();
      std::cout << "KESTREL_NATIVE_CHROMIUM_MAIN_WINDOW_READY pid=" << getpid()
                << " window=" << chrome_window_->WindowNumber() << std::endl;
      std::cout << "KESTREL_NATIVE_CHROMIUM_EXTENSION_SAME_WINDOW_OK" << std::endl;
      std::cout << "KESTREL_NATIVE_CHROMIUM_EXTENSION_OS_WINDOW "
                << chrome_window_->WindowNumber() << std::endl;
    }
    // CEF disables platform accessibility by default. Expose the app's real
    // semantics to macOS assistive technologies, as the Electron host does.
    browser->GetHost()->SetAccessibilityState(STATE_ENABLED);
  }

  CefRefPtr<CefBrowserView> chrome_extension_view() const {
    return chrome_extension_view_;
  }

  CefRefPtr<CefBrowser> ChromeTabModelOwner() const {
    for (const auto& tab : user_browser_tabs_) {
      if (tab.native_browser) return tab.native_browser;
    }
    return nullptr;
  }

  CefRefPtr<CefClient> ChromeDefaultClient() const {
    const auto owner = ChromeTabModelOwner();
    return owner ? owner->GetHost()->GetClient() : nullptr;
  }

  void SetChromeWindow(std::unique_ptr<KestrelChromeWindowContainer> window) {
    chrome_window_ = std::move(window);
  }

  void PresentMainWindow() {
    if (chrome_window_) chrome_window_->Present();
  }

  void ChromeWindowClosing() {
    if (live_extension_control) live_extension_control->Shutdown();
    if (private_chrome_pipe) private_chrome_pipe->Quiesce();
    if (closing_) return;
    closing_ = true;
    for (auto& tab : user_browser_tabs_) {
      if (tab.native_browser && !tab.browser_closed) {
        tab.closing = true;
        pending_user_browser_closures_.insert(tab.id);
      }
    }
    if (chrome_window_) chrome_window_->DetachShell();
  }

  void RestoreChromeExtensionViewBounds() {
    if (chrome_extension_view_enabled_ && !closing_) {
      SyncUserBrowserViewVisibility();
    }
  }

  bool DoClose(CefRefPtr<CefBrowser> browser) override {
    if (live_extension_control) live_extension_control->Shutdown();
    if (private_chrome_pipe) private_chrome_pipe->Quiesce();
    if (!closing_) {
      closing_ = true;
      std::cout << "KESTREL_NATIVE_CHROMIUM_MAIN_CLOSE_BEGIN" << std::endl;
      if (native_owner_alive_) *native_owner_alive_ = false;
      // The CEF Views hierarchy owns sibling BrowserViews. Let top-level
      // window teardown close them in the framework's ordering, and delay
      // CefShutdown until each user browser reports OnBeforeClose.
      for (NativeUserBrowserTab& tab : user_browser_tabs_) {
        CefRefPtr<CefBrowser> user_browser =
            tab.Browser();
        if (user_browser && user_browser->IsValid()) {
          tab.closing = true;
          pending_user_browser_closures_.insert(tab.id);
        }
      }
    }
    return false;
  }

  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    if (native_owner_alive_) *native_owner_alive_ = false;
    StopCoreRelay();
    ShutdownBridge(browser);
    // The router has canceled all bridge queries for this closing document.
    // Drop the Core relay's retained callback references without trying to
    // complete them after cancellation. Retaining them into router teardown
    // can release the router from inside its own destructor on CEF 152.
    DiscardPendingCoreRequests();
    browser_ = nullptr;
    main_browser_closed_ = true;
    std::cout << "KESTREL_NATIVE_CHROMIUM_MAIN_CLOSE_READY pending_tabs="
              << pending_user_browser_closures_.size() << std::endl;
    MaybeQuitMessageLoop();
  }

  void OnLoadEnd(CefRefPtr<CefBrowser> browser,
                 CefRefPtr<CefFrame> frame,
                 int http_status_code) override {
    if (browser && browser_ && browser->IsSame(browser_) && chrome_window_ &&
        frame && frame->IsMain()) {
      chrome_window_->Present();
    }
    if (!frame || !frame->IsMain() || host_ready_logged_) {
      return;
    }
    host_ready_logged_ = true;
    const CefRefPtr<CefCommandLine> command_line =
        CefCommandLine::GetGlobalCommandLine();
    std::cout << "KESTREL_NATIVE_CHROMIUM_HOST_READY pid=" << getpid()
              << " credential_storage="
              << (credential_store_ready()
                      ? credential_store_.mode_name()
                      : (command_line &&
                                 command_line->HasSwitch("use-mock-keychain")
                             ? "disabled"
                             : "unsafe"))
              << " chromium_keychain="
              << (command_line && command_line->HasSwitch("use-mock-keychain")
                      ? "mock"
                      : "real")
              << " background_networking="
              << (command_line &&
                          command_line->HasSwitch("disable-background-networking")
                      ? "disabled"
                      : "enabled")
              << " user_extensions="
              << (user_extensions_enabled ? "enabled" : "disabled")
              << " durable_profile="
              << (durable_profile_enabled ? "enabled" : "disabled")
              << std::endl;
    if (user_extensions_enabled) {
      std::cout << "KESTREL_NATIVE_CHROMIUM_USER_EXTENSIONS_ENABLED"
                << std::endl;
    }
    if (durable_profile_enabled) {
      std::cout << "KESTREL_NATIVE_CHROMIUM_DURABLE_PROFILE_ENABLED"
                << std::endl;
    }
    if (smoke_credentials) {
      RunCredentialBootstrapSmoke();
    }
    if (smoke_durable_library_verify) {
      VerifyDurableLibrarySmoke();
    } else if (smoke_durable_library_seed) {
      SeedDurableLibrarySmoke();
    }
    if (smoke_user_browser_url && !smoke_user_browser_via_bridge &&
        !smoke_user_browser_started_) {
      smoke_user_browser_started_ = true;
      std::string error;
      bool started = false;
      if (chrome_extension_view_enabled_ || chrome_tab_model_enabled) {
        NativeUserBrowserTab* active =
            FindUserBrowserTab(user_browser_active_tab_id_);
        if (active && active->chrome_style) {
          started = NavigateUserBrowserTab(
              *active, *smoke_user_browser_url, &error);
        }
      } else {
        started = CreateUserBrowserTab(*smoke_user_browser_url, true, &error);
      }
      if (!started) {
        std::cerr << "Kestrel native user-browser smoke setup failed: "
                  << error << std::endl;
      }
    }
    if (smoke_download_url && !smoke_download_started_) {
      smoke_download_started_ = true;
      std::string error;
      if (!CreateUserBrowserTab(*smoke_download_url, true, &error)) {
        std::cerr << "Kestrel native download smoke setup failed: " << error
                  << std::endl;
      }
    }
    schedule_close_after_ready();
  }

  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> request,
                      bool user_gesture,
                      bool is_redirect) override {
    if (request->GetURL().ToString() != shell_url) {
      // The bridge is only made available to this bundled local document.
      // Reject all navigation, including subframes, until a trusted browser
      // runtime owns a separate profile and permission policy.
      return true;
    }
    if (bridge_router_) {
      bridge_router_->OnBeforeBrowse(browser, frame);
    }
    return false;
  }

  bool OnProcessMessageReceived(CefRefPtr<CefBrowser> browser,
                                CefRefPtr<CefFrame> frame,
                                CefProcessId source_process,
                                CefRefPtr<CefProcessMessage> message) override {
    return bridge_router_ &&
           bridge_router_->OnProcessMessageReceived(
               browser, frame, source_process, message);
  }

  void OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser,
                                 TerminationStatus status,
                                 int error_code,
                                 const CefString& error_string) override {
    if (bridge_router_) {
      bridge_router_->OnRenderProcessTerminated(browser);
    }
  }

  bool IsClosing() const { return closing_; }

  void CloseBrowser() {
    if (live_extension_control) live_extension_control->Shutdown();
    if (chrome_tab_model_enabled) {
      ChromeWindowClosing();
      std::vector<CefRefPtr<CefBrowser>> browsers;
      for (const auto& tab : user_browser_tabs_) {
        if (tab.native_browser && tab.native_browser->IsValid())
          browsers.push_back(tab.native_browser);
      }
      for (const auto& browser : browsers) browser->GetHost()->CloseBrowser(true);
      return;
    }
    if (browser_ && !closing_) {
      browser_->GetHost()->CloseBrowser(false);
    }
  }

  void OnCoreRelayLine(const std::string& line) {
    CefRefPtr<CefValue> message = CefParseJSON(line, JSON_PARSER_RFC);
    if (!message || message->GetType() != VTYPE_DICTIONARY) {
      FailPendingCoreRequests("Kestrel native Core sent an invalid response.");
      return;
    }
    CefRefPtr<CefDictionaryValue> value = message->GetDictionary();
    const std::string type = value->GetString("type").ToString();
    if (type == "native-core-profile-key-request") {
      const std::string request_id = value->GetString("requestId").ToString();
      if (request_id != "native-core-profile-key-v1" || !durable_profile_enabled ||
          !core_relay_) {
        return;
      }
      std::string key_base64;
      std::string error;
      const bool ok = disposable_test_profile_key_enabled
          ? core_profile_key_store_.GetOrCreateDisposableTestKey(
                isolated_profile_root_,
                std::string(NSBundle.mainBundle.bundleIdentifier.UTF8String ?: ""),
                std::string(NSBundle.mainBundle.bundlePath.fileSystemRepresentation ?: ""),
                &key_base64, &error)
          : core_profile_key_store_.GetOrCreate(
                isolated_core_profile_root_, &key_base64, &error);
      auto response = CefDictionaryValue::Create();
      response->SetString("type", "native-core-profile-key-response");
      response->SetString("requestId", request_id);
      response->SetBool("ok", ok);
      if (ok) response->SetString("keyBase64", key_base64);
      else response->SetString("error", "Protected native profile key is unavailable.");
      auto envelope = CefValue::Create();
      envelope->SetDictionary(response);
      std::string serialized =
          CefWriteJSON(envelope, JSON_WRITER_DEFAULT).ToString();
      [core_relay_ sendLine:[NSString stringWithUTF8String:serialized.c_str()]];
      std::fill(serialized.begin(), serialized.end(), '\0');
      std::fill(key_base64.begin(), key_base64.end(), '\0');
      return;
    }
    if (type == "extension-runtime-status") {
      std::cout << "KESTREL_NATIVE_EXTENSION_SERVICE_READY ok="
                << value->GetBool("ok") << std::endl;
      return;
    }
    if (type == "extension-runtime-request") {
      const std::string id = value->GetString("requestId").ToString();
      if (id.empty() || id.size() > 128) return;
      const std::weak_ptr<bool> owner_token = native_owner_alive_;
      auto respond = [this, owner_token, id](CefRefPtr<CefDictionaryValue> result, const std::string& error) {
        const auto alive = owner_token.lock();
        if (!alive || !*alive || !core_relay_) return;
        auto envelope = CefDictionaryValue::Create();
        envelope->SetString("type", "extension-runtime-response");
        envelope->SetString("requestId", id);
        envelope->SetBool("ok", error.empty() && result != nullptr);
        if (result) envelope->SetDictionary("result", result->Copy(false));
        auto root = CefValue::Create(); root->SetDictionary(envelope);
        const std::string serialized = CefWriteJSON(root, JSON_WRITER_DEFAULT).ToString();
        [core_relay_ sendLine:[NSString stringWithUTF8String:serialized.c_str()]];
      };
      if (!live_extension_control) respond(nullptr, "Native extension control unavailable.");
      else live_extension_control->Handle(value->GetDictionary("request"), respond);
      return;
    }
    if (type == "ready") {
      core_ready_ = true;
      std::cout << "KESTREL_NATIVE_CHROMIUM_CORE_READY" << std::endl;
      FlushQueuedCoreRequests();
      return;
    }
    if (type == "response") {
      const std::string id = value->GetString("id").ToString();
      auto pending = core_requests_.find(id);
      if (pending == core_requests_.end()) return;
      CefRefPtr<CefValue> response = value->GetValue("response");
      const CefString serialized =
          // CefWriteJSON takes ownership of its input value. The parsed relay
          // envelope still owns this child, so serialize a copy rather than
          // invalidating a value the envelope may release afterwards.
          response ? CefWriteJSON(response->Copy(), JSON_WRITER_DEFAULT)
                   : CefString();
      if (serialized.empty()) {
        pending->second.callback->Success(
            R"JSON({"ok":false,"error":"Kestrel native Core returned an invalid response."})JSON");
      } else {
        pending->second.callback->Success(serialized);
        if (pending->second.is_snapshot) {
          std::cout << "KESTREL_NATIVE_CHROMIUM_CORE_SNAPSHOT_OK"
                    << std::endl;
        }
      }
      core_requests_.erase(pending);
      return;
    }
    if (type == "event") {
      const std::string channel = value->GetString("channel").ToString();
      CefRefPtr<CefValue> event = value->GetValue("event");
      const CefString serialized =
          event ? CefWriteJSON(event->Copy(), JSON_WRITER_DEFAULT)
                : CefString();
      if (!channel.empty() && !serialized.empty() && bridge_handler_) {
        bridge_handler_->Publish(channel, serialized.ToString());
      }
      return;
    }
    if (type == "browser-backend-request") {
      const std::string request_id = value->GetString("requestId").ToString();
      CefRefPtr<CefDictionaryValue> request = value->GetDictionary("request");
      if (request_id.empty() || !request) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium browser backend request was invalid.");
        return;
      }
      HandleBrowserBackendRequest(request_id, request);
      return;
    }
    if (type == "smoke-event") {
      const std::string name = value->GetString("name").ToString();
      if (name == "browser-backend-ok") {
        const int tab_count =
            value->GetType("tabCount") == VTYPE_INT ? value->GetInt("tabCount")
                                                     : 0;
        std::cout << "KESTREL_NATIVE_CHROMIUM_BROWSER_BACKEND_OK tabs="
                  << tab_count << std::endl;
        CloseBrowser();
      } else if (name == "browser-backend-failed") {
        std::cerr << "KESTREL_NATIVE_CHROMIUM_BROWSER_BACKEND_FAILED error="
                  << value->GetString("error").ToString() << std::endl;
        CloseBrowser();
      } else if (name == "isolated-automation-ok") {
        smoke_isolated_automation_done = true;
        std::cout << "KESTREL_NATIVE_CHROMIUM_ISOLATED_AUTOMATION_OK"
                  << std::endl;
        CloseBrowser();
      } else if (name == "isolated-automation-failed") {
        smoke_isolated_automation_done = true;
        std::cerr << "KESTREL_NATIVE_CHROMIUM_ISOLATED_AUTOMATION_FAILED error="
                  << value->GetString("error").ToString() << std::endl;
        CloseBrowser();
      }
      return;
    }
    if (type == "start-error" || type == "core-exit" ||
        type == "protocol-error") {
      core_ready_ = false;
      FailPendingCoreRequests("Kestrel native Core is unavailable.");
    }
  }

  void OnCoreRelayTerminated() {
    core_ready_ = false;
    FailPendingCoreRequests("Kestrel native Core stopped unexpectedly.");
  }

  // Called from a UI task only after a user BrowserView's OnBeforeClose
  // callback has returned. Releasing its CEF client inside that callback can
  // destroy the callback receiver re-entrantly.
  void FinalizeClosedUserBrowserTabs() {
    closed_tab_cleanup_scheduled_ = false;
    if (closing_) {
      for (NativeUserBrowserTab& tab : user_browser_tabs_) {
        if (!tab.browser_closed) continue;
        tab.view = nullptr;
        tab.client = nullptr;
        tab.browser_id = 0;
      }
      MaybeQuitMessageLoop();
      return;
    }
    user_browser_tabs_.erase(
        std::remove_if(user_browser_tabs_.begin(), user_browser_tabs_.end(),
                       [](const NativeUserBrowserTab& tab) {
                         return tab.browser_closed;
                       }),
        user_browser_tabs_.end());
    if (user_browser_tabs_.empty()) CreateBlankUserBrowserTab(true);
    if (!FindUserBrowserTab(user_browser_active_tab_id_)) {
      user_browser_active_tab_id_ = user_browser_tabs_.front().id;
    }
    SyncUserBrowserViewVisibility();
    PublishUserBrowserState();
  }

  // The only safe point to discard BrowserView and CefClient references during
  // app termination is after every browser's OnBeforeClose callback and after
  // the CEF message loop has returned. main() invokes this immediately before
  // releasing the final KestrelClient owner and calling CEF shutdown.
  void FinalizeUserBrowserShutdown() {
    chrome_window_.reset();
    for (NativeUserBrowserTab& tab : user_browser_tabs_) {
      tab.native_browser = nullptr;
      tab.view = nullptr;
      tab.client = nullptr;
      tab.browser_id = 0;
    }
    user_browser_tabs_.clear();
    pending_user_browser_closures_.clear();
    user_browser_context_handler_ = nullptr;
    user_browser_context_ = nullptr;
    user_browser_context_initializing_ = false;
    user_browser_context_ready_ = false;
  }

  // Remove the bridge handler and release the router from a trailing UI task.
  // CEF's message-router callbacks post their completion work back to this
  // queue. Waiting until every browser close callback has returned lets that
  // work drain before the router and its handler are destroyed.
  void FinalizeBridgeTeardown() {
    bridge_teardown_scheduled_ = false;
    if (!closing_ || !main_browser_closed_ ||
        closed_tab_cleanup_scheduled_ ||
        !pending_user_browser_closures_.empty()) {
      return;
    }
    if (bridge_router_) {
      if (bridge_handler_) {
        bridge_router_->RemoveHandler(bridge_handler_.get());
        bridge_handler_.reset();
      }
      // Let the handler-removal cancellation and any already-posted router
      // callback tasks finish before releasing the router itself. Keeping this
      // as a separate UI task avoids releasing a callback-owned router from
      // inside the router's own cancellation stack on CEF 152.
      if (!bridge_router_release_scheduled_) {
        bridge_router_release_scheduled_ = true;
        post_bridge_router_release(CefRefPtr<KestrelClient>(this));
      }
      return;
    }
    FinalizeBridgeRouterRelease();
  }

  void FinalizeBridgeRouterRelease() {
    bridge_router_release_scheduled_ = false;
    if (!closing_ || !main_browser_closed_ ||
        closed_tab_cleanup_scheduled_ ||
        !pending_user_browser_closures_.empty()) {
      return;
    }
    bridge_router_ = nullptr;
    bridge_teardown_complete_ = true;
    std::cout << "KESTREL_NATIVE_CHROMIUM_BRIDGE_TEARDOWN_COMPLETE"
              << std::endl;
    MaybeQuitMessageLoop();
  }

  // BrowserView creation changes CEF's native view hierarchy. A renderer
  // bridge query is itself dispatched from the CEF UI thread, so create the
  // view in a follow-up task rather than nesting native view creation inside
  // the message-router callback.
  void CompleteCreateUserBrowserTab(
      std::string input,
      bool active,
      CefRefPtr<CefMessageRouterBrowserSide::Callback> callback) {
    if (!callback || closing_) return;
    std::string error;
    if (!CreateUserBrowserTab(input, active, &error)) {
      RespondNativeError(callback, error);
      return;
    }
    SyncUserBrowserViewVisibility();
    RespondWithBrowserState(callback);
    std::cout << "KESTREL_NATIVE_CHROMIUM_BRIDGE_BROWSER_REQUEST_OK"
              << std::endl;
    PublishUserBrowserState();
  }

 private:
  struct PendingCoreRequest {
    CefRefPtr<CefMessageRouterBrowserSide::Callback> callback;
    bool is_snapshot;
  };

  struct QueuedCoreRequest {
    std::string request;
    CefRefPtr<CefMessageRouterBrowserSide::Callback> callback;
  };

  using BridgeCallback = CefRefPtr<CefMessageRouterBrowserSide::Callback>;

  NativeUserBrowserTab* FindUserBrowserTab(const std::string& tab_id) {
    const auto found = std::find_if(
        user_browser_tabs_.begin(), user_browser_tabs_.end(),
        [&tab_id](const NativeUserBrowserTab& tab) { return tab.id == tab_id; });
    return found == user_browser_tabs_.end() ? nullptr : &*found;
  }

  NativeUserBrowserTab* ResolveVisibleTab(const std::string& tab_id,
                                          std::string* error) {
    NativeUserBrowserTab* tab = nullptr;
    if (!tab_id.empty()) {
      tab = FindUserBrowserTab(tab_id);
    } else if (!user_browser_active_tab_id_.empty()) {
      tab = FindUserBrowserTab(user_browser_active_tab_id_);
    }
    if (!tab || tab->closing) {
      if (error)
        *error = "The requested native browser tab no longer exists.";
      return nullptr;
    }
    return tab;
  }

  void EnsureUserBrowserDevTools(NativeUserBrowserTab& tab,
                                 CefRefPtr<CefBrowser> browser) {
    if (!browser || !browser->IsValid() || tab.devtools_registration) return;
    const std::weak_ptr<bool> owner_token = native_owner_alive_;
    const std::string tab_id = tab.id;
    CefRefPtr<KestrelAutomationDevToolsObserver> observer =
        new KestrelAutomationDevToolsObserver(
            [this, owner_token, tab_id](int message_id, bool success,
                                       std::string result_json) {
              const std::shared_ptr<bool> alive = owner_token.lock();
              if (!alive || !*alive) return;
              OnUserBrowserDevToolsResult(tab_id, message_id, success,
                                          std::move(result_json));
            },
            [this, owner_token, tab_id]() {
              const std::shared_ptr<bool> alive = owner_token.lock();
              if (!alive || !*alive) return;
              NativeUserBrowserTab* found = FindUserBrowserTab(tab_id);
              if (found) found->devtools_attached = true;
            });
    tab.devtools_registration =
        browser->GetHost()->AddDevToolsMessageObserver(observer);
  }

  bool CallUserBrowserDevToolsMethod(NativeUserBrowserTab& tab,
                                     const std::string& method,
                                     CefRefPtr<CefDictionaryValue> params,
                                     const std::string& kind,
                                     std::string* error,
                                     int* message_id_output = nullptr) {
    CefRefPtr<CefBrowser> browser = tab.Browser();
    if (!browser || !browser->IsValid()) {
      if (error) *error = "Native Chromium browser tab is unavailable.";
      return false;
    }
    EnsureUserBrowserDevTools(tab, browser);
    const int message_id = browser->GetHost()->ExecuteDevToolsMethod(
        0, method, params ? params : CefDictionaryValue::Create());
    if (message_id <= 0) {
      if (error)
        *error = "Kestrel could not call DevTools in the visible browser tab.";
      return false;
    }
    tab.pending_devtools_kinds[message_id] = kind;
    if (message_id_output) *message_id_output = message_id;
    return true;
  }

  bool BeginNativePasswordFill(const std::string& password_id,
                               BridgeCallback callback) {
    auto fail = [&](const std::string& message) {
      RespondNativeError(callback, message);
      return true;
    };
    NativeUserBrowserTab* tab = FindUserBrowserTab(user_browser_active_tab_id_);
    if (!tab || tab->closing || tab->loading || tab->native_home) {
      return fail("The active browser page is not ready for password filling.");
    }
    CefRefPtr<CefBrowser> browser = tab->Browser();
    if (!browser || !browser->IsValid() || !browser->GetMainFrame()) {
      return fail("The active browser page is not available.");
    }
    const std::string current_url =
        browser->GetMainFrame()->GetURL().ToString();
    const std::optional<std::string> safe_url =
        safe_user_browser_url(current_url);
    CefURLParts parts;
    if (!safe_url || !CefParseURL(*safe_url, parts) ||
        CefString(&parts.scheme) != "https") {
      return fail("Saved passwords can only be filled on HTTPS websites.");
    }
    const std::string current_origin = http_origin_from_url(*safe_url);
    if (current_origin.empty()) {
      return fail("The active website origin could not be verified.");
    }

    std::vector<NativeBrowserPassword> entries;
    std::string error;
    if (!native_browser_vault_.ReadPasswords(&entries, &error)) {
      return fail(error.empty()
          ? "Kestrel could not read the protected saved password."
          : error);
    }
    auto clear_sensitive = [](std::string* value) {
      if (!value) return;
      volatile char* data = value->data();
      for (size_t n = value->size(); n; --n) *data++ = 0;
      value->clear();
    };
    auto entry = std::find_if(
        entries.begin(), entries.end(), [&](const NativeBrowserPassword& item) {
          return item.id == password_id;
        });
    if (entry == entries.end()) {
      for (NativeBrowserPassword& item : entries)
        clear_sensitive(&item.password);
      return fail("That saved login is no longer available.");
    }
    if (entry->origin != current_origin) {
      for (NativeBrowserPassword& item : entries)
        clear_sensitive(&item.password);
      return fail("That saved login is only available on its exact HTTPS website.");
    }
    std::string username = entry->username;
    std::string password = entry->password;
    for (NativeBrowserPassword& item : entries)
      clear_sensitive(&item.password);
    entries.clear();

    CefRefPtr<CefDictionaryValue> fill_data = CefDictionaryValue::Create();
    fill_data->SetString("url", *safe_url);
    fill_data->SetString("origin", current_origin);
    fill_data->SetString("username", username);
    fill_data->SetString("password", password);
    clear_sensitive(&username);
    clear_sensitive(&password);
    CefRefPtr<CefValue> fill_value = CefValue::Create();
    fill_value->SetDictionary(fill_data);
    std::string fill_json =
        CefWriteJSON(fill_value, JSON_WRITER_DEFAULT).ToString();
    fill_data->SetString("password", "");
    if (fill_json.empty()) {
      clear_sensitive(&fill_json);
      return fail("Kestrel could not prepare the saved login for this page.");
    }

    std::string expression = "(() => { const data = " + fill_json + R"JS(;
      const result = (ok, reason, filled = 0) =>
        JSON.stringify({ ok, reason, filled });
      if (window.top !== window || location.href !== data.url ||
          location.protocol !== "https:" || location.origin !== data.origin) {
        return result(false, "page-changed");
      }
      const visible = (field) => {
        const rect = field.getBoundingClientRect();
        const style = window.getComputedStyle(field);
        return rect.width > 0 && rect.height > 0 &&
          style.display !== "none" && style.visibility !== "hidden";
      };
      const eligible = (field) => field instanceof HTMLInputElement &&
        !field.disabled && !field.readOnly && field.value === "" && visible(field);
      const passwordFields = Array.from(
        document.querySelectorAll('input[type="password"]'))
        .filter((field) => eligible(field) &&
          !field.autocomplete.split(/\s+/).includes("new-password"));
      const currentPasswordFields = passwordFields.filter((field) =>
        field.autocomplete.split(/\s+/).includes("current-password"));
      const passwordField = currentPasswordFields.length === 1
        ? currentPasswordFields[0]
        : currentPasswordFields.length === 0 && passwordFields.length === 1
          ? passwordFields[0] : null;
      const root = passwordField && passwordField.form
        ? passwordField.form : document;
      const usernameFields = Array.from(root.querySelectorAll(
        'input[autocomplete~="username"], input[autocomplete~="email"]'))
        .filter((field) => eligible(field) && field.type !== "password");
      const exactUsernameFields = usernameFields.filter((field) =>
        field.autocomplete.split(/\s+/).includes("username"));
      const emailFields = usernameFields.filter((field) =>
        field.autocomplete.split(/\s+/).includes("email"));
      const usernameField = exactUsernameFields.length === 1
        ? exactUsernameFields[0]
        : exactUsernameFields.length === 0 && emailFields.length === 1
          ? emailFields[0] : null;
      const setValue = (field, value) => {
        const descriptor = Object.getOwnPropertyDescriptor(
          HTMLInputElement.prototype, "value");
        if (!descriptor || !descriptor.set) return false;
        descriptor.set.call(field, value);
        field.dispatchEvent(new Event("input", { bubbles: true }));
        field.dispatchEvent(new Event("change", { bubbles: true }));
        return true;
      };
      let filled = 0;
      if (usernameField && data.username.length > 0 &&
          setValue(usernameField, data.username)) filled++;
      if (passwordField && setValue(passwordField, data.password)) filled++;
      return filled ? result(true, "", filled) :
        result(false, "no-matching-fields");
    })())JS";
    clear_sensitive(&fill_json);

    CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
    params->SetString("expression", expression);
    params->SetBool("returnByValue", true);
    params->SetBool("awaitPromise", false);
    clear_sensitive(&expression);
    int message_id = 0;
    if (!CallUserBrowserDevToolsMethod(*tab, "Runtime.evaluate", params,
                                       "password-fill", &error,
                                       &message_id)) {
      params->SetString("expression", "");
      return fail(error.empty()
          ? "Kestrel could not reach the active login page."
          : error);
    }
    params->SetString("expression", "");
    tab->pending_password_fill_callbacks[message_id] = callback;
    tab->pending_password_fill_urls[message_id] = *safe_url;
    return true;
  }

  bool VisibleScreenshotDevToolsInFlight(const NativeUserBrowserTab& tab) const {
    for (const auto& entry : tab.pending_devtools_kinds) {
      if (entry.second.rfind("visible-screenshot", 0) == 0) return true;
    }
    return false;
  }

  bool StartPendingVisibleScreenshot(NativeUserBrowserTab& tab,
                                     std::string* error) {
    if (tab.pending_screenshot_request_id.empty() ||
        VisibleScreenshotDevToolsInFlight(tab)) {
      return true;
    }
    CefRefPtr<CefBrowser> browser = tab.Browser();
    if (!browser || !browser->IsValid() || tab.loading) {
      // Wait for a finished load so Runtime.evaluate sees a real document.
      return true;
    }
    CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
    params->SetString("expression", kAutomationScreenshotGuardScript);
    params->SetBool("returnByValue", true);
    params->SetBool("awaitPromise", false);
    if (!CallUserBrowserDevToolsMethod(tab, "Runtime.evaluate", params,
                                       "visible-screenshot-guard", error)) {
      return false;
    }
    return true;
  }

  bool VisibleTabBusy(const NativeUserBrowserTab& tab) const {
    return !tab.pending_screenshot_request_id.empty() ||
           !tab.pending_snapshot_request_id.empty() ||
           !tab.pending_act_request_id.empty() ||
           !tab.pending_context_request_id.empty();
  }

  bool StartPendingVisibleContext(NativeUserBrowserTab& tab,
                                  std::string* error) {
    if (tab.pending_context_request_id.empty()) return true;
    for (const auto& entry : tab.pending_devtools_kinds) {
      if (entry.second == "visible-context") return true;
    }
    CefRefPtr<CefBrowser> browser = tab.Browser();
    if (!browser || !browser->IsValid() || tab.loading) return true;
    CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
    params->SetString("expression", kVisibleContextScript);
    params->SetBool("returnByValue", true);
    params->SetBool("awaitPromise", false);
    return CallUserBrowserDevToolsMethod(tab, "Runtime.evaluate", params,
                                         "visible-context", error);
  }

  bool BeginVisibleContext(const std::string& tab_id,
                           const std::string& request_id, std::string* error) {
    NativeUserBrowserTab* tab = ResolveVisibleTab(tab_id, error);
    if (!tab) return false;
    if (VisibleTabBusy(*tab)) {
      if (error) *error = "Native Chromium browser tab is busy.";
      return false;
    }
    if (tab->url.empty() || tab->url.rfind("about:", 0) == 0 ||
        tab->url.rfind("chrome:", 0) == 0 ||
        tab->url.rfind("kestrel:", 0) == 0) {
      if (error)
        *error = "The selected tab does not have a readable web page.";
      return false;
    }
    tab->pending_context_request_id = request_id;
    tab->pending_context_url = tab->url;
    if (!StartPendingVisibleContext(*tab, error)) {
      tab->pending_context_request_id.clear();
      tab->pending_context_url.clear();
      return false;
    }
    return true;
  }

  bool BeginVisibleScreenshot(const std::string& tab_id,
                              const std::string& request_id,
                              std::string* error) {
    NativeUserBrowserTab* tab = ResolveVisibleTab(tab_id, error);
    if (!tab) return false;
    if (VisibleTabBusy(*tab)) {
      if (error) *error = "Native Chromium browser tab is busy.";
      return false;
    }
    tab->pending_screenshot_request_id = request_id;
    if (!StartPendingVisibleScreenshot(*tab, error)) {
      tab->pending_screenshot_request_id.clear();
      return false;
    }
    return true;
  }

  bool StartPendingVisibleSnapshot(NativeUserBrowserTab& tab,
                                   std::string* error) {
    if (tab.pending_snapshot_request_id.empty()) return true;
    for (const auto& entry : tab.pending_devtools_kinds) {
      if (entry.second == "visible-snapshot") return true;
    }
    CefRefPtr<CefBrowser> browser = tab.Browser();
    if (!browser || !browser->IsValid() || tab.loading) return true;
    CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
    params->SetString("expression", kAutomationSnapshotScript);
    params->SetBool("returnByValue", true);
    params->SetBool("awaitPromise", false);
    return CallUserBrowserDevToolsMethod(tab, "Runtime.evaluate", params,
                                         "visible-snapshot", error);
  }

  bool BeginVisibleSnapshot(const std::string& tab_id,
                            const std::string& request_id,
                            std::string* error) {
    NativeUserBrowserTab* tab = ResolveVisibleTab(tab_id, error);
    if (!tab) return false;
    if (VisibleTabBusy(*tab)) {
      if (error) *error = "Native Chromium browser tab is busy.";
      return false;
    }
    tab->pending_snapshot_request_id = request_id;
    if (!StartPendingVisibleSnapshot(*tab, error)) {
      tab->pending_snapshot_request_id.clear();
      return false;
    }
    return true;
  }

  bool BeginVisibleAct(const std::string& tab_id,
                       CefRefPtr<CefDictionaryValue> action,
                       const std::string& request_id, std::string* error) {
    NativeUserBrowserTab* tab = ResolveVisibleTab(tab_id, error);
    if (!tab) return false;
    if (!action || action->GetType("type") != VTYPE_STRING) {
      if (error) *error = "Native visible-act was invalid.";
      return false;
    }
    if (VisibleTabBusy(*tab)) {
      if (error) *error = "Native Chromium browser tab is busy.";
      return false;
    }
    CefRefPtr<CefBrowser> browser = tab->Browser();
    if (!browser || !browser->IsValid() || tab->loading) {
      if (error) *error = "Native Chromium browser tab is unavailable.";
      return false;
    }
    const std::string type = action->GetString("type").ToString();
    if (type != "click") {
      if (error) *error = "Native visible-act type is unsupported.";
      return false;
    }
    if (action->GetType("target") != VTYPE_STRING) {
      if (error) *error = "Native visible-act target was invalid.";
      return false;
    }
    const std::string target = action->GetString("target").ToString();
    if (target.size() > 2000 || target.find('"') != std::string::npos ||
        target.find('\\') != std::string::npos) {
      if (error) *error = "Native visible-act target was invalid.";
      return false;
    }
    const auto ref = tab->element_refs.find(target);
    if (ref == tab->element_refs.end()) {
      if (error) *error = "Browser target ref is stale. Take a new snapshot.";
      return false;
    }
    if (ref->second.tag != "BUTTON" && ref->second.tag != "A") {
      if (error) *error = "Only inspected buttons and links can be clicked.";
      return false;
    }
    const std::string expression =
        std::string("(() => { const el = document.querySelector('[data-"
                    "kestrel-ref=\"") +
        target +
        "\"]'); if (!el || !el.isConnected) throw new Error('stale'); "
        "if (el.tagName !== 'BUTTON' && el.tagName !== 'A') throw new "
        "Error('role'); el.click(); return JSON.stringify({ok:true}); })()";
    tab->pending_act_request_id = request_id;
    CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
    params->SetString("expression", expression);
    params->SetBool("returnByValue", true);
    params->SetBool("awaitPromise", false);
    if (!CallUserBrowserDevToolsMethod(*tab, "Runtime.evaluate", params,
                                       "visible-act", error)) {
      tab->pending_act_request_id.clear();
      return false;
    }
    return true;
  }

  bool CaptureVisibleScreenshot(NativeUserBrowserTab& tab, std::string* error) {
    if (tab.view) {
      tab.view->SetBounds(
          CefRect(0, 0, tab.viewport_width, tab.viewport_height));
      tab.view->SetVisible(true);
    }
    CefRefPtr<CefDictionaryValue> enable_params = CefDictionaryValue::Create();
    if (!CallUserBrowserDevToolsMethod(tab, "Page.enable", enable_params,
                                       "visible-screenshot-enable", error)) {
      return false;
    }
    return true;
  }

  bool CaptureVisibleScreenshotFrame(NativeUserBrowserTab& tab,
                                     std::string* error) {
    CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
    params->SetString("format", "png");
    params->SetBool("fromSurface", true);
    params->SetBool("captureBeyondViewport", false);
    return CallUserBrowserDevToolsMethod(tab, "Page.captureScreenshot", params,
                                         "visible-screenshot", error);
  }

  void OnUserBrowserDevToolsResult(const std::string& tab_id, int message_id,
                                   bool success, std::string result_json) {
    NativeUserBrowserTab* tab = FindUserBrowserTab(tab_id);
    if (!tab) return;
    const auto kind_it = tab->pending_devtools_kinds.find(message_id);
    if (kind_it == tab->pending_devtools_kinds.end()) return;
    const std::string kind = kind_it->second;
    tab->pending_devtools_kinds.erase(kind_it);

    auto extract_evaluate_value = [&](std::string* value_json) -> bool {
      if (!success) return false;
      CefRefPtr<CefValue> parsed = CefParseJSON(result_json, JSON_PARSER_RFC);
      if (!parsed || parsed->GetType() != VTYPE_DICTIONARY) return false;
      CefRefPtr<CefDictionaryValue> root = parsed->GetDictionary();
      if (root->HasKey("exceptionDetails")) return false;
      if (root->GetType("result") != VTYPE_DICTIONARY) return false;
      CefRefPtr<CefDictionaryValue> result = root->GetDictionary("result");
      if (result->GetType("value") != VTYPE_STRING) return false;
      *value_json = result->GetString("value").ToString();
      return !value_json->empty();
    };

    if (kind == "password-fill") {
      auto callback_it = tab->pending_password_fill_callbacks.find(message_id);
      auto url_it = tab->pending_password_fill_urls.find(message_id);
      BridgeCallback callback = callback_it ==
              tab->pending_password_fill_callbacks.end()
          ? nullptr : callback_it->second;
      const std::string expected_url = url_it ==
              tab->pending_password_fill_urls.end()
          ? "" : url_it->second;
      if (callback_it != tab->pending_password_fill_callbacks.end())
        tab->pending_password_fill_callbacks.erase(callback_it);
      if (url_it != tab->pending_password_fill_urls.end())
        tab->pending_password_fill_urls.erase(url_it);
      if (!callback) return;

      CefRefPtr<CefBrowser> browser = tab->Browser();
      std::string value_json;
      if (!browser || !browser->IsValid() || tab->loading ||
          expected_url.empty() ||
          browser->GetMainFrame()->GetURL().ToString() != expected_url ||
          !extract_evaluate_value(&value_json)) {
        RespondNativeError(callback,
            "The login page changed before Kestrel could fill it.");
        return;
      }
      CefRefPtr<CefValue> payload =
          CefParseJSON(value_json, JSON_PARSER_RFC);
      if (!payload || payload->GetType() != VTYPE_DICTIONARY) {
        RespondNativeError(callback,
            "Kestrel could not verify the login fields on this page.");
        return;
      }
      CefRefPtr<CefDictionaryValue> result = payload->GetDictionary();
      if (!result->GetBool("ok") || result->GetType("filled") != VTYPE_INT ||
          result->GetInt("filled") < 1) {
        RespondNativeError(callback,
            "Kestrel could not find an empty matching login field on this page.");
        return;
      }
      CefRefPtr<CefDictionaryValue> response = CefDictionaryValue::Create();
      response->SetBool("ok", true);
      response->SetInt("filled", result->GetInt("filled"));
      CefRefPtr<CefValue> response_value = CefValue::Create();
      response_value->SetDictionary(response);
      callback->Success(CefWriteJSON(response_value, JSON_WRITER_DEFAULT));
      return;
    }

    if (kind == "visible-context") {
      const std::string request_id = tab->pending_context_request_id;
      const std::string captured_url = tab->pending_context_url;
      tab->pending_context_request_id.clear();
      tab->pending_context_url.clear();
      if (request_id.empty()) return;
      std::string value_json;
      CefRefPtr<CefBrowser> browser = tab->Browser();
      if (!browser || !browser->IsValid() || tab->loading ||
          browser->GetMainFrame()->GetURL().ToString() != captured_url ||
          !extract_evaluate_value(&value_json)) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium visible context failed.");
        return;
      }
      CefRefPtr<CefValue> payload = CefParseJSON(value_json, JSON_PARSER_RFC);
      if (!payload || payload->GetType() != VTYPE_DICTIONARY) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium visible context was invalid.");
        return;
      }
      CefRefPtr<CefDictionaryValue> body = payload->GetDictionary();
      const std::optional<std::string> safe_url = safe_user_browser_url(captured_url);
      if (!safe_url) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "The selected tab does not have a safe readable URL.");
        return;
      }
      auto clip = [](std::string value, size_t maximum) {
        if (value.size() > maximum) value.resize(maximum);
        return value;
      };
      CefRefPtr<CefDictionaryValue> response = CefDictionaryValue::Create();
      response->SetString("tabId", tab->id);
      response->SetString("url", *safe_url);
      const std::string title =
          tab->title.empty() ? "Untitled" : clip(tab->title, 500);
      response->SetString("title", title);
      if (body->GetType("description") == VTYPE_STRING) {
        response->SetString(
            "description",
            clip(body->GetString("description").ToString(), 2000));
      }
      response->SetString(
          "selectedText",
          body->GetType("selectedText") == VTYPE_STRING
              ? clip(body->GetString("selectedText").ToString(), 20'000)
              : "");
      response->SetString(
          "visibleText",
          body->GetType("visibleText") == VTYPE_STRING
              ? clip(body->GetString("visibleText").ToString(), 40'000)
              : "");
      CefRefPtr<CefListValue> headings = CefListValue::Create();
      if (body->GetType("headings") == VTYPE_LIST) {
        CefRefPtr<CefListValue> source = body->GetList("headings");
        for (size_t index = 0;
             index < source->GetSize() && headings->GetSize() < 60; ++index) {
          if (source->GetType(index) != VTYPE_STRING) continue;
          const std::string heading =
              clip(source->GetString(index).ToString(), 500);
          if (heading.empty()) continue;
          headings->SetString(headings->GetSize(), heading);
        }
      }
      response->SetList("headings", headings);
      CefRefPtr<CefListValue> links = CefListValue::Create();
      if (body->GetType("links") == VTYPE_LIST) {
        CefRefPtr<CefListValue> source = body->GetList("links");
        for (size_t index = 0;
             index < source->GetSize() && links->GetSize() < 100; ++index) {
          if (source->GetType(index) != VTYPE_DICTIONARY) continue;
          CefRefPtr<CefDictionaryValue> item = source->GetDictionary(index);
          if (item->GetType("url") != VTYPE_STRING) continue;
          const std::optional<std::string> link_url =
              safe_user_browser_url(item->GetString("url").ToString());
          if (!link_url) continue;
          CefRefPtr<CefDictionaryValue> link = CefDictionaryValue::Create();
          link->SetString(
              "text",
              item->GetType("text") == VTYPE_STRING
                  ? clip(item->GetString("text").ToString(), 500)
                  : "");
          link->SetString("url", *link_url);
          links->SetDictionary(links->GetSize(), link);
        }
      }
      response->SetList("links", links);
      CefRefPtr<CefListValue> forms = CefListValue::Create();
      if (body->GetType("forms") == VTYPE_LIST) {
        CefRefPtr<CefListValue> source = body->GetList("forms");
        for (size_t index = 0;
             index < source->GetSize() && forms->GetSize() < 60; ++index) {
          if (source->GetType(index) != VTYPE_DICTIONARY) continue;
          CefRefPtr<CefDictionaryValue> item = source->GetDictionary(index);
          CefRefPtr<CefDictionaryValue> form = CefDictionaryValue::Create();
          form->SetString(
              "label",
              item->GetType("label") == VTYPE_STRING
                  ? clip(item->GetString("label").ToString(), 500)
                  : "");
          form->SetString(
              "type",
              item->GetType("type") == VTYPE_STRING
                  ? clip(item->GetString("type").ToString(), 100)
                  : "");
          form->SetString(
              "name",
              item->GetType("name") == VTYPE_STRING
                  ? clip(item->GetString("name").ToString(), 500)
                  : "");
          forms->SetDictionary(forms->GetSize(), form);
        }
      }
      response->SetList("forms", forms);
      CefRefPtr<CefDictionaryValue> viewport = CefDictionaryValue::Create();
      int width = 1;
      int height = 1;
      double scroll_x = 0;
      double scroll_y = 0;
      if (body->GetType("viewport") == VTYPE_DICTIONARY) {
        CefRefPtr<CefDictionaryValue> source = body->GetDictionary("viewport");
        if (source->GetType("width") == VTYPE_INT) {
          width = std::clamp(source->GetInt("width"), 1, 10'000);
        } else if (source->GetType("width") == VTYPE_DOUBLE) {
          width = std::clamp(static_cast<int>(std::lround(source->GetDouble("width"))),
                             1, 10'000);
        }
        if (source->GetType("height") == VTYPE_INT) {
          height = std::clamp(source->GetInt("height"), 1, 10'000);
        } else if (source->GetType("height") == VTYPE_DOUBLE) {
          height = std::clamp(
              static_cast<int>(std::lround(source->GetDouble("height"))), 1,
              10'000);
        }
        if (source->GetType("scrollX") == VTYPE_DOUBLE) {
          scroll_x = source->GetDouble("scrollX");
        } else if (source->GetType("scrollX") == VTYPE_INT) {
          scroll_x = source->GetInt("scrollX");
        }
        if (source->GetType("scrollY") == VTYPE_DOUBLE) {
          scroll_y = source->GetDouble("scrollY");
        } else if (source->GetType("scrollY") == VTYPE_INT) {
          scroll_y = source->GetInt("scrollY");
        }
      }
      viewport->SetInt("width", width);
      viewport->SetInt("height", height);
      viewport->SetDouble("scrollX", scroll_x);
      viewport->SetDouble("scrollY", scroll_y);
      response->SetDictionary("viewport", viewport);
      response->SetString("capturedAt", iso8601_now());
      response->SetString("trust", "untrusted_browser");
      CefRefPtr<CefValue> root = CefValue::Create();
      root->SetDictionary(response);
      std::cout << "KESTREL_NATIVE_CHROMIUM_VISIBLE_CONTEXT_OK id=" << tab_id
                << std::endl;
      SendBrowserBackendResponse(
          request_id, true,
          CefWriteJSON(root, JSON_WRITER_DEFAULT).ToString(), "");
      return;
    }

    if (kind == "visible-snapshot") {
      const std::string request_id = tab->pending_snapshot_request_id;
      tab->pending_snapshot_request_id.clear();
      if (request_id.empty()) return;
      std::string value_json;
      if (!extract_evaluate_value(&value_json)) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium visible snapshot failed.");
        return;
      }
      CefRefPtr<CefValue> payload = CefParseJSON(value_json, JSON_PARSER_RFC);
      if (!payload || payload->GetType() != VTYPE_DICTIONARY) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium visible snapshot was invalid.");
        return;
      }
      CefRefPtr<CefDictionaryValue> body = payload->GetDictionary();
      tab->element_refs.clear();
      if (body->GetType("interactive") == VTYPE_LIST) {
        CefRefPtr<CefListValue> interactive = body->GetList("interactive");
        for (size_t index = 0; index < interactive->GetSize(); ++index) {
          if (interactive->GetType(index) != VTYPE_DICTIONARY) continue;
          CefRefPtr<CefDictionaryValue> item = interactive->GetDictionary(index);
          if (item->GetType("ref") != VTYPE_STRING) continue;
          NativeAutomationElementRef entry;
          entry.role = item->GetType("role") == VTYPE_STRING
                           ? item->GetString("role").ToString()
                           : "";
          entry.tag = item->GetType("tag") == VTYPE_STRING
                          ? item->GetString("tag").ToString()
                          : "";
          entry.input_type = item->GetType("inputType") == VTYPE_STRING
                                 ? item->GetString("inputType").ToString()
                                 : "";
          tab->element_refs[item->GetString("ref").ToString()] = entry;
          item->Remove("tag");
          item->Remove("inputType");
        }
      }
      CefRefPtr<CefDictionaryValue> response = CefDictionaryValue::Create();
      response->SetString("url", tab->url);
      response->SetString("title", tab->title);
      if (body->HasKey("accessibilityTree")) {
        response->SetValue("accessibilityTree",
                           body->GetValue("accessibilityTree"));
      }
      if (body->HasKey("interactive")) {
        response->SetValue("interactive", body->GetValue("interactive"));
      }
      response->SetBool("truncated", body->GetBool("truncated"));
      response->SetString("trust", "untrusted_browser");
      CefRefPtr<CefValue> root = CefValue::Create();
      root->SetDictionary(response);
      std::cout << "KESTREL_NATIVE_CHROMIUM_VISIBLE_SNAPSHOT_OK id=" << tab_id
                << std::endl;
      SendBrowserBackendResponse(
          request_id, true,
          CefWriteJSON(root, JSON_WRITER_DEFAULT).ToString(), "");
      return;
    }

    if (kind == "visible-act") {
      const std::string request_id = tab->pending_act_request_id;
      tab->pending_act_request_id.clear();
      if (request_id.empty()) return;
      std::string value_json;
      bool ok = false;
      if (extract_evaluate_value(&value_json)) {
        CefRefPtr<CefValue> payload = CefParseJSON(value_json, JSON_PARSER_RFC);
        if (payload && payload->GetType() == VTYPE_DICTIONARY) {
          ok = payload->GetDictionary()->GetBool("ok");
        }
      }
      if (!ok) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium visible action was refused or the target changed.");
        return;
      }
      std::cout << "KESTREL_NATIVE_CHROMIUM_VISIBLE_ACT_OK id=" << tab_id
                << std::endl;
      SendBrowserBackendResponse(request_id, true, "{\"performed\":true}", "");
      return;
    }

    if (kind == "visible-screenshot-guard") {
      const std::string request_id = tab->pending_screenshot_request_id;
      if (request_id.empty()) return;
      std::string value_json;
      if (!extract_evaluate_value(&value_json)) {
        tab->pending_screenshot_request_id.clear();
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium visible screenshot guard failed.");
        return;
      }
      CefRefPtr<CefValue> payload = CefParseJSON(value_json, JSON_PARSER_RFC);
      if (payload && payload->GetType() == VTYPE_DICTIONARY &&
          payload->GetDictionary()->GetBool("sensitive")) {
        tab->pending_screenshot_request_id.clear();
        SendBrowserBackendResponse(
            request_id, false, "",
            "Kestrel does not share browser screenshots from pages with "
            "sensitive input fields.");
        return;
      }
      std::string error;
      if (!CaptureVisibleScreenshot(*tab, &error)) {
        tab->pending_screenshot_request_id.clear();
        SendBrowserBackendResponse(
            request_id, false, "",
            error.empty() ? "Native Chromium visible screenshot failed."
                          : error);
      }
      return;
    }

    if (kind == "visible-screenshot-enable") {
      const std::string request_id = tab->pending_screenshot_request_id;
      if (request_id.empty()) return;
      if (!success) {
        tab->pending_screenshot_request_id.clear();
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium visible screenshot could not enable Page domain.");
        return;
      }
      std::string error;
      if (!CaptureVisibleScreenshotFrame(*tab, &error)) {
        tab->pending_screenshot_request_id.clear();
        SendBrowserBackendResponse(
            request_id, false, "",
            error.empty() ? "Native Chromium visible screenshot failed."
                          : error);
      }
      return;
    }

    if (kind == "visible-screenshot") {
      const std::string request_id = tab->pending_screenshot_request_id;
      tab->pending_screenshot_request_id.clear();
      if (request_id.empty()) return;
      if (!success) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium visible screenshot failed.");
        return;
      }
      CefRefPtr<CefValue> parsed = CefParseJSON(result_json, JSON_PARSER_RFC);
      if (!parsed || parsed->GetType() != VTYPE_DICTIONARY ||
          parsed->GetDictionary()->GetType("data") != VTYPE_STRING) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium visible screenshot was invalid.");
        return;
      }
      const std::string png_b64 =
          parsed->GetDictionary()->GetString("data").ToString();
      std::vector<uint8_t> png = base64_decode_bytes(png_b64);
      int width = 0;
      int height = 0;
      std::vector<uint8_t> rgba;
      if (png.size() < 8 || png[0] != 0x89 || png[1] != 'P' || png[2] != 'N' ||
          png[3] != 'G' || !decode_png_to_rgba(png, &width, &height, &rgba) ||
          width <= 0 || height <= 0 ||
          static_cast<size_t>(width) * static_cast<size_t>(height) * 4 !=
              rgba.size() ||
          png.size() > 10'000'000) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium visible screenshot frame was invalid.");
        return;
      }
      std::cout << "KESTREL_NATIVE_CHROMIUM_VISIBLE_SCREENSHOT_OK id=" << tab_id
                << " width=" << width << " height=" << height << std::endl;
      SendBrowserBackendResponse(
          request_id, true,
          encode_screenshot_frame_json(width, height, rgba, png, true), "");
      return;
    }
  }

  NativeUserBrowserTab& CreateBlankUserBrowserTab(bool active) {
    const std::string timestamp = iso8601_now();
    NativeUserBrowserTab tab;
    tab.id = "tab-" + native_uuid();
    tab.title = "New Tab";
    tab.created_at = timestamp;
    tab.last_active_at = timestamp;
    user_browser_tabs_.push_back(std::move(tab));
    if (active || user_browser_active_tab_id_.empty()) {
      user_browser_active_tab_id_ = user_browser_tabs_.back().id;
    }
    return user_browser_tabs_.back();
  }

  std::string SerializeUserBrowserState() const {
    CefRefPtr<CefDictionaryValue> state = CefDictionaryValue::Create();
    CefRefPtr<CefListValue> tabs = CefListValue::Create();
    size_t tab_count = 0;
    for (const NativeUserBrowserTab& tab : user_browser_tabs_) {
      if (!tab.closing) ++tab_count;
    }
    tabs->SetSize(tab_count);
    size_t state_index = 0;
    for (const NativeUserBrowserTab& tab : user_browser_tabs_) {
      if (tab.closing) continue;
      CefRefPtr<CefDictionaryValue> item = CefDictionaryValue::Create();
      item->SetString("id", tab.id);
      item->SetString("title", tab.title);
      item->SetString("url", tab.url);
      item->SetBool("loading", tab.loading);
      item->SetBool("canGoBack", tab.can_go_back);
      item->SetBool("canGoForward", tab.can_go_forward);
      item->SetBool("discarded", tab.discarded);
      item->SetBool("crashed", tab.crashed);
      item->SetBool("pinned", false);
      item->SetBool("muted", false);
      item->SetString("createdAt", tab.created_at);
      item->SetString("lastActiveAt", tab.last_active_at);
      if (!tab.error.empty()) item->SetString("error", tab.error);
      tabs->SetDictionary(state_index++, item);
    }
    state->SetList("tabs", tabs);
    state->SetList("tabFolders", CefListValue::Create());
    if (user_browser_active_tab_id_.empty()) {
      state->SetNull("activeTabId");
    } else {
      state->SetString("activeTabId", user_browser_active_tab_id_);
    }
    state->SetList("history", browser_library_.SerializeHistory());
    state->SetList("originFavicons", CefListValue::Create());
    state->SetList("downloads", browser_library_.SerializeDownloads());
    state->SetList("bookmarks", browser_library_.SerializeBookmarks());
    state->SetList("bookmarkFolders",
                   browser_library_.SerializeBookmarkFolders());
    state->SetList("recentlyClosedTabs", CefListValue::Create());
    state->SetList("sitePermissions",
                   browser_library_.SerializeSitePermissions());

    // Settings stay at honest new-profile defaults. Bookmarks/history/
    // downloads/permissions persist only under --kestrel-durable-profile into
    // the isolated native profile, never the Electron Application Support path.
    CefRefPtr<CefDictionaryValue> settings = CefDictionaryValue::Create();
    settings->SetString("startupBehavior", "new_tab");
    settings->SetString("homepageUrl", "");
    settings->SetList("startupPages", CefListValue::Create());
    settings->SetString("searchEngine", "google");
    settings->SetString("tabLayout", "horizontal");
    settings->SetString("tabSizing", "scrolling");
    settings->SetString("newTabBackground", "graphite");
    CefRefPtr<CefDictionaryValue> greeting = CefDictionaryValue::Create();
    greeting->SetInt("version", 1);
    greeting->SetList("days", CefListValue::Create());
    settings->SetDictionary("newTabGreetingActivity", greeting);
    CefRefPtr<CefDictionaryValue> widgets = CefDictionaryValue::Create();
    widgets->SetInt("version", 1);
    CefRefPtr<CefListValue> widget_ids = CefListValue::Create();
    widget_ids->SetSize(4);
    widget_ids->SetString(0, "frequent-tabs");
    widget_ids->SetString(1, "recent-work");
    widget_ids->SetString(2, "recent-memories");
    widget_ids->SetString(3, "quick-actions");
    widgets->SetList("enabled", widget_ids);
    widgets->SetDictionary("layouts", CefDictionaryValue::Create());
    settings->SetDictionary("newTabWidgets", widgets);
    settings->SetBool("restoreSession", true);
    settings->SetInt("historyRetentionDays", 90);
    settings->SetBool("sleepingTabsEnabled", true);
    settings->SetInt("sleepingTabTimeoutMinutes", 30);
    settings->SetList("sleepingTabExcludedDomains", CefListValue::Create());
    settings->SetBool("memorySaverMode", true);
    settings->SetBool("showBookmarksBar", true);
    settings->SetBool("addressBarSuggestionsEnabled", true);
    settings->SetBool("passwordAutofillEnabled", true);
    settings->SetBool("offerToSavePasswords", true);
    settings->SetBool("autofillPasswords", true);
    settings->SetBool("autofillUsernames", true);
    settings->SetBool("offerStrongPasswords", true);
    settings->SetList("neverSavePasswordOrigins", CefListValue::Create());
    settings->SetBool("paymentAutofillEnabled", true);
    settings->SetInt("defaultZoomPercent", 100);
    settings->SetInt("minimumFontSize", 0);
    settings->SetString("defaultFontFamily", "system-ui");
    settings->SetBool("spellcheckEnabled", true);
    settings->SetString("spellcheckLanguage", "en-US");
    settings->SetBool("hardwareAccelerationEnabled", true);
    settings->SetString("downloadBehavior", "automatic");
    settings->SetString("downloadDirectory", "");
    state->SetDictionary("settings", settings);

    CefRefPtr<CefValue> root = CefValue::Create();
    if (!root->SetDictionary(state)) return "";
    return CefWriteJSON(root, JSON_WRITER_DEFAULT).ToString();
  }

  std::string BrowserStateResponse() const {
    const std::string state = SerializeUserBrowserState();
    if (state.empty()) {
      return R"JSON({"ok":false,"error":"Kestrel could not serialize the native browser state."})JSON";
    }
    return "{\"ok\":true,\"browserState\":" + state + "}";
  }

  void PublishUserBrowserState() {
    if (!bridge_handler_) return;
    const std::string state = SerializeUserBrowserState();
    if (!state.empty()) {
      bridge_handler_->Publish("browser-event",
                               "{\"type\":\"state\",\"state\":" + state +
                                   "}");
    }
  }

  void RespondWithBrowserState(BridgeCallback callback) {
    callback->Success(BrowserStateResponse());
  }

  void RespondNativeError(BridgeCallback callback, const std::string& error) {
    callback->Success("{\"ok\":false,\"error\":\"" + error + "\"}");
  }

  void RequestPasswordUserPresence(const std::string& reason,
                                   std::function<void(bool)> completion) {
    LAContext* context = [[LAContext alloc] init];
    NSError* availability_error = nil;
    if (![context canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication
                              error:&availability_error]) {
      dispatch_async(dispatch_get_main_queue(), ^{ completion(false); });
      return;
    }
    NSString* localized_reason =
        [NSString stringWithUTF8String:reason.c_str()];
    if (!localized_reason) {
      completion(false);
      return;
    }
    [context evaluatePolicy:LAPolicyDeviceOwnerAuthentication
            localizedReason:localized_reason
                      reply:^(BOOL success, NSError* authentication_error) {
        dispatch_async(dispatch_get_main_queue(), ^{
          completion(success == YES);
          [context invalidate];
        });
    }];
  }

  void CompleteNativePasswordAction(const std::string& type,
                                    const std::string& password_id,
                                    BridgeCallback callback) {
    if (!callback || closing_ || !native_browser_vault_opened_) return;
    auto clear_sensitive = [](std::string* value) {
      if (!value) return;
      volatile char* data = value->data();
      for (size_t n = value->size(); n; --n) *data++ = 0;
      value->clear();
    };
    std::vector<NativeBrowserPassword> entries;
    std::string error;
    if (!native_browser_vault_.ReadPasswords(&entries, &error)) {
      RespondNativeError(callback, error.empty()
          ? "Kestrel could not read the protected saved password." : error);
      return;
    }
    const auto entry = std::find_if(
        entries.begin(), entries.end(), [&](const NativeBrowserPassword& item) {
          return item.id == password_id;
        });
    if (entry == entries.end()) {
      for (NativeBrowserPassword& item : entries)
        clear_sensitive(&item.password);
      RespondNativeError(callback, "That saved login no longer exists.");
      return;
    }
    NSString* password = [[NSString alloc]
        initWithBytes:entry->password.data()
               length:entry->password.size()
             encoding:NSUTF8StringEncoding];
    for (NativeBrowserPassword& item : entries)
      clear_sensitive(&item.password);
    entries.clear();
    if (!password) {
      RespondNativeError(callback,
                         "Kestrel could not read the saved password.");
      return;
    }

    if (type == "password-copy") {
      NSPasteboard* pasteboard = [NSPasteboard generalPasteboard];
      [pasteboard clearContents];
      if (![pasteboard setString:password forType:NSPasteboardTypeString]) {
        RespondNativeError(callback,
                           "Kestrel could not copy the saved password.");
        return;
      }
      const NSInteger copied_change_count = pasteboard.changeCount;
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC),
                     dispatch_get_main_queue(), ^{
        NSPasteboard* current = [NSPasteboard generalPasteboard];
        if (current.changeCount == copied_change_count)
          [current clearContents];
      });
    } else if (type == "password-reveal") {
      NSAlert* alert = [[NSAlert alloc] init];
      alert.messageText = @"Saved password";
      alert.informativeText = [NSString stringWithFormat:
          @"%@\n\nShown after local device verification. Anyone who can see this window can read it.",
          password];
      [alert addButtonWithTitle:@"Done"];
      [alert runModal];
      alert.informativeText = @"";
    } else {
      password = nil;
      RespondNativeError(callback, "This saved-password action is unavailable.");
      return;
    }
    password = nil;
    callback->Success("{\"ok\":true}");
  }

  void DispatchNativePasswordAction(const std::string& type,
                                    const std::string& password_id,
                                    BridgeCallback callback) {
    CefRefPtr<KestrelClient> keep_alive(this);
    const std::string reason = type == "password-copy"
        ? "Copy a saved password" : "Reveal a saved password";
    RequestPasswordUserPresence(reason, [keep_alive, type, password_id, callback](
                                            bool verified) mutable {
      if (!keep_alive || keep_alive->closing_) return;
      if (!verified) {
        keep_alive->RespondNativeError(
            callback,
            "Local device verification was not completed. No password was exposed.");
        return;
      }
      keep_alive->CompleteNativePasswordAction(type, password_id, callback);
    });
  }

  void ShutdownBridge(CefRefPtr<CefBrowser> browser) {
    if (!bridge_router_ || bridge_shutdown_pending_) return;
    // This call is required by CEF's router contract. It cancels queries for
    // the closing main browser. The router itself remains alive until the
    // native message loop has completely exited.
    bridge_router_->OnBeforeClose(browser);
    bridge_shutdown_pending_ = true;
  }

  void MaybeQuitMessageLoop() {
    if (main_browser_closed_ && !closed_tab_cleanup_scheduled_ &&
        pending_user_browser_closures_.empty()) {
      if (!bridge_teardown_complete_) {
        if (!bridge_teardown_scheduled_) {
          bridge_teardown_scheduled_ = true;
          std::cout << "KESTREL_NATIVE_CHROMIUM_BRIDGE_TEARDOWN_SCHEDULED"
                    << std::endl;
          post_bridge_teardown(CefRefPtr<KestrelClient>(this));
        }
        return;
      }
      std::cout << "KESTREL_NATIVE_CHROMIUM_MAIN_CLOSE_COMPLETE" << std::endl;
      kestrel_cef_quit_message_loop();
    }
  }

  void ScheduleClosedUserBrowserCleanup() {
    if (closed_tab_cleanup_scheduled_) return;
    closed_tab_cleanup_scheduled_ = true;
    post_user_browser_close_cleanup(CefRefPtr<KestrelClient>(this));
  }

  bool credential_store_ready() const { return credential_store_opened_; }

  std::string SerializeCredentialListJson() const {
    std::string json = "{\"ok\":true,\"credentials\":[";
    bool first = true;
    if (credential_store_opened_) {
      for (const NativeCredentialSummary& item : credential_store_.List()) {
        if (!first) json += ",";
        first = false;
        json += "{\"id\":\"" + json_escape(item.id) + "\",\"label\":\"" +
                json_escape(item.label) + "\",\"configured\":" +
                (item.configured ? "true" : "false") + "}";
      }
    }
    json += "]}";
    return json;
  }

  void RunCredentialBootstrapSmoke() {
    if (!credential_store_opened_) {
      std::cerr << "KESTREL_NATIVE_CHROMIUM_CREDENTIAL_BOOTSTRAP_FAILED error="
                   "Credential storage did not open."
                << std::endl;
      return;
    }
    if (credential_store_.mode() != NativeCredentialStorageMode::ProfileSealed) {
      std::cerr << "KESTREL_NATIVE_CHROMIUM_CREDENTIAL_BOOTSTRAP_FAILED error="
                   "Credential smoke requires profile-sealed storage."
                << std::endl;
      return;
    }
    std::string error;
    constexpr char kSmokeId[] = "openai";
    constexpr char kSmokeValue[] = "sk-kestrel-native-credential-smoke";
    if (!credential_store_.Set(kSmokeId, kSmokeValue, &error) ||
        !credential_store_.Has(kSmokeId) ||
        !credential_store_.Remove(kSmokeId, &error) ||
        credential_store_.Has(kSmokeId)) {
      std::cerr << "KESTREL_NATIVE_CHROMIUM_CREDENTIAL_BOOTSTRAP_FAILED error="
                << (error.empty() ? "Credential smoke round-trip failed."
                                  : error)
                << std::endl;
      return;
    }
    std::cout << "KESTREL_NATIVE_CHROMIUM_CREDENTIAL_BOOTSTRAP_OK mode="
              << credential_store_.mode_name() << std::endl;
  }

  void SyncUserBrowserViewVisibility() {
    if (chrome_tab_model_enabled && chrome_window_) {
      NativeUserBrowserTab* active = FindUserBrowserTab(user_browser_active_tab_id_);
      chrome_window_->SetBrowserBounds(user_browser_bounds_,
          user_browser_view_visible_ && active && !active->url.empty());
      if (active && active->native_browser && !active->closing &&
          chrome_selected_tab_id_ != active->id) {
        chrome_selected_tab_id_ = active->id;
        active->native_browser->GetHost()->SetFocus(true);
      }
    }
    for (NativeUserBrowserTab& tab : user_browser_tabs_) {
      if (!tab.view) continue;
      tab.view->SetBounds(user_browser_bounds_);
      tab.view->SetVisible(!tab.closing && user_browser_view_visible_ &&
                           tab.id == user_browser_active_tab_id_ &&
                           !tab.url.empty());
    }
  }

  void FailPendingNativePasswordFills(NativeUserBrowserTab& tab,
                                     const std::string& message) {
    for (const auto& pending : tab.pending_password_fill_callbacks) {
      RespondNativeError(pending.second, message);
    }
    tab.pending_password_fill_callbacks.clear();
    tab.pending_password_fill_urls.clear();
  }

  void CloseUserBrowserView(NativeUserBrowserTab& tab) {
    if (tab.closing) return;
    tab.closing = true;
    tab.loading = false;
    FailPendingNativePasswordFills(
        tab, "The browser tab closed before Kestrel could fill the login.");
    if (!tab.pending_context_request_id.empty()) {
      SendBrowserBackendResponse(tab.pending_context_request_id, false, "",
                                 "Native Chromium browser tab closed.");
      tab.pending_context_request_id.clear();
      tab.pending_context_url.clear();
    }
    if (!tab.pending_screenshot_request_id.empty()) {
      SendBrowserBackendResponse(tab.pending_screenshot_request_id, false, "",
                                 "Native Chromium browser tab closed.");
      tab.pending_screenshot_request_id.clear();
    }
    if (!tab.pending_snapshot_request_id.empty()) {
      SendBrowserBackendResponse(tab.pending_snapshot_request_id, false, "",
                                 "Native Chromium browser tab closed.");
      tab.pending_snapshot_request_id.clear();
    }
    if (!tab.pending_act_request_id.empty()) {
      SendBrowserBackendResponse(tab.pending_act_request_id, false, "",
                                 "Native Chromium browser tab closed.");
      tab.pending_act_request_id.clear();
    }
    tab.pending_devtools_kinds.clear();
    tab.element_refs.clear();
    tab.devtools_registration = nullptr;
    if (tab.native_browser) {
      pending_user_browser_closures_.insert(tab.id);
      tab.native_browser->GetHost()->CloseBrowser(true);
      return;
    }
    if (!tab.view) return;
    tab.view->SetVisible(false);
    CefRefPtr<CefBrowser> browser = tab.view->GetBrowser();
    const bool browser_is_live = browser && browser->IsValid();
    // Alloy's default close notification targets its containing CefWindow.
    // Detach this tab first so closing a sibling cannot close Kestrel's shell
    // or the extension-capable Chrome surface in that same window.
    if (kestrel_window && !kestrel_window->IsClosed()) {
      kestrel_window->RemoveChildView(tab.view);
    }
    if (browser_is_live) {
      pending_user_browser_closures_.insert(tab.id);
      std::cout << "KESTREL_NATIVE_CHROMIUM_USER_BROWSER_CLOSE_BEGIN tab="
                << tab.id << std::endl;
      browser->GetHost()->CloseBrowser(true);
      // A detached BrowserView owns its underlying Views graph again. Release
      // it to finish WindowDestroyed/OnBeforeClose; retaining it until that
      // callback would leave a detached tab permanently half closed. Retain
      // the client until the trailing cleanup task to avoid reentrant release.
      tab.view = nullptr;
    }
    // Keep the CEF references until the user browser's OnBeforeClose callback.
    // The top-level host must not quit while that callback is still pending.
    if (!browser_is_live) {
      tab.view = nullptr;
      tab.client = nullptr;
      tab.browser_id = 0;
      tab.browser_closed = true;
    }
  }

  void CloseAllUserBrowserViews() {
    for (NativeUserBrowserTab& tab : user_browser_tabs_) {
      CloseUserBrowserView(tab);
    }
  }

  bool EnsureUserBrowserContext(std::string* error) {
    if (user_browser_context_ || user_browser_context_initializing_) return true;
    if (isolated_profile_root_.empty()) {
      if (error) {
        *error = "The isolated native browser profile is unavailable.";
      }
      return false;
    }

    // Extension-capable user browsing shares the default Chromium profile so
    // --load-extension and chrome.storage survive with the same storage that
    // Chromium owns. The privileged shell uses a separate cache path.
    if (user_extensions_enabled_) {
      user_browser_context_ = CefRequestContext::GetGlobalContext();
      if (!user_browser_context_) {
        if (error) {
          *error = "The native Chromium user-browser profile is unavailable.";
        }
        return false;
      }
      OnUserBrowserContextInitialized(user_browser_context_);
      return true;
    }

    CefRequestContextSettings user_browser_settings;
    CefString(&user_browser_settings.cache_path) = user_browser_cache_path_;
    // Durable profiles keep session cookies on disk. Ephemeral profiles stay
    // transient until an explicit migration/credential path exists.
    user_browser_settings.persist_session_cookies = durable_profile_enabled;
    const std::weak_ptr<bool> owner_token = native_owner_alive_;
    user_browser_context_initializing_ = true;
    user_browser_context_handler_ = new KestrelUserBrowserContextHandler(
        [this, owner_token](CefRefPtr<CefRequestContext> request_context) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          OnUserBrowserContextInitialized(request_context);
        });
    user_browser_context_ =
        CefRequestContext::CreateContext(user_browser_settings,
                                         user_browser_context_handler_);
    if (user_browser_context_) return true;
    user_browser_context_handler_ = nullptr;
    user_browser_context_initializing_ = false;
    if (error) {
      *error = "The isolated native browser context is unavailable.";
    }
    return false;
  }

  void OnUserBrowserContextInitialized(
      CefRefPtr<CefRequestContext> request_context) {
    if (!request_context || closing_) return;
    if (user_browser_context_ &&
        !user_browser_context_->IsSame(request_context)) {
      return;
    }
    user_browser_context_ = request_context;
    user_browser_context_initializing_ = false;
    user_browser_context_ready_ = true;

    bool browser_creation_failed = false;
    for (NativeUserBrowserTab& tab : user_browser_tabs_) {
      if (tab.closing || tab.url.empty() || tab.Browser()) continue;
      std::string error;
      if (!EnsureLiveUserBrowser(tab, &error)) {
        tab.loading = false;
        tab.error = error.empty()
                        ? "Kestrel could not create the native Chromium tab."
                        : error;
        browser_creation_failed = true;
      }
    }
    SyncUserBrowserViewVisibility();
    if (browser_creation_failed || !user_browser_tabs_.empty()) {
      PublishUserBrowserState();
    }
  }

  bool EnsureLiveUserBrowser(NativeUserBrowserTab& tab,
                             std::string* error) {
    if (tab.url.empty()) return true;
    if (!EnsureUserBrowserContext(error)) return false;
    // CefRequestContext::CreateContext returns before the profile has finished
    // initializing. The tab remains in the in-memory browser state and is
    // attached by OnUserBrowserContextInitialized(), preserving lazy profile
    // startup without attempting an invalid BrowserView creation.
    if (!user_browser_context_ready_) return true;
    if (tab.Browser()) {
      CefRefPtr<CefBrowser> browser = tab.Browser();
      if (browser && browser->IsValid()) {
        browser->GetMainFrame()->LoadURL(tab.url);
      }
      SyncUserBrowserViewVisibility();
      return true;
    }
    const bool can_create_before_window =
        chrome_tab_model_enabled ||
        (chrome_extension_view_enabled_ && !chrome_extension_view_created_);
    if ((!kestrel_window || kestrel_window->IsClosed()) &&
        !can_create_before_window) {
      if (error) *error = "The native Kestrel window is unavailable.";
      return false;
    }

    if (chrome_tab_model_enabled && ChromeTabModelOwner()) {
      CefRefPtr<CefBrowser> owner = ChromeTabModelOwner();
      const int new_tab = cef_id_for_command_id_name("IDC_NEW_TAB");
      if (new_tab < 0 || !owner->GetHost()->CanExecuteChromeCommand(new_tab)) {
        if (error) *error = "The native Chrome tab command is unavailable.";
        return false;
      }
      chrome_pending_tab_id_ = tab.id;
      owner->GetHost()->ExecuteChromeCommand(new_tab, CEF_WOD_CURRENT_TAB);
      chrome_pending_tab_id_.clear();
      if (!tab.native_browser) {
        if (error) *error = "Chromium did not register the new native tab.";
        return false;
      }
      tab.native_browser->GetMainFrame()->LoadURL(tab.url);
      return true;
    }

    const std::weak_ptr<bool> owner_token = native_owner_alive_;
    tab.client = new KestrelUserBrowserClient(
        tab.id,
        [this, owner_token](const std::string& tab_id,
                            CefRefPtr<CefBrowser> browser) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          OnNativeUserBrowserCreated(tab_id, browser);
        },
        [this, owner_token](const std::string& tab_id, bool loading,
                            bool can_go_back, bool can_go_forward) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          OnNativeUserBrowserLoadingChanged(tab_id, loading, can_go_back,
                                            can_go_forward);
        },
        [this, owner_token](const std::string& tab_id,
                            const std::string& url) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          OnNativeUserBrowserAddressChanged(tab_id, url);
        },
        [this, owner_token](const std::string& tab_id,
                            const std::string& title) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          OnNativeUserBrowserTitleChanged(tab_id, title);
        },
        [this, owner_token](const std::string& tab_id,
                            const std::string& url) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          OnNativeUserBrowserLoadEnd(tab_id, url);
        },
        [this, owner_token](const std::string& tab_id) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          OnNativeUserBrowserNavigationBlocked(tab_id);
        },
        [this, owner_token](const std::string& tab_id, int browser_id) {
          // The host intentionally makes all ordinary browser callbacks inert
          // once teardown starts. This lifecycle callback is the exception:
          // it is how the main process waits for every native BrowserView to
          // finish closing before CEF shutdown.
          if (!owner_token.lock()) return;
          OnNativeUserBrowserClosed(tab_id, browser_id);
        },
        [this, owner_token](const std::string& /*opener_tab_id*/,
                            const std::string& url) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          std::string create_error;
          if (!CreateUserBrowserTab(url, true, &create_error)) {
            std::cerr << "Kestrel could not adopt a native browser popup: "
                      << create_error << std::endl;
          }
        },
        [this, owner_token](const std::string& suggested_name) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return std::string();
          return ResolveDownloadPath(suggested_name);
        },
        [this, owner_token](const std::string& tab_id, uint32_t cef_download_id,
                            const std::string& source_url,
                            const std::string& filename,
                            const std::string& full_path,
                            int64_t received_bytes, int64_t total_bytes,
                            const std::string& status,
                            CefRefPtr<CefDownloadItemCallback> callback) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          OnNativeUserBrowserDownload(tab_id, cef_download_id, source_url,
                                      filename, full_path, received_bytes,
                                      total_bytes, status, callback);
        });
    CefBrowserSettings browser_settings;
    if (chrome_tab_model_enabled) {
      tab.client->UseChromeTabModel(
          [this, owner_token](CefRefPtr<CefBrowser> browser) {
            if (!owner_token.lock()) return std::string();
            return ResolveChromeTab(browser);
          },
          [this, owner_token](const std::string& id) {
            if (!owner_token.lock() || closing_ || id.empty()) return;
            user_browser_active_tab_id_ = id;
            chrome_selected_tab_id_ = id;
            PublishUserBrowserState();
          });
      chrome_pending_tab_id_ = tab.id;
      CefWindowInfo window_info;
      window_info.runtime_style = CEF_RUNTIME_STYLE_CHROME;
      CefRefPtr<CefBrowser> browser = CefBrowserHost::CreateBrowserSync(
          window_info, tab.client, tab.url, browser_settings, nullptr,
          user_browser_context_);
      chrome_pending_tab_id_.clear();
      if (!browser) {
        if (error) *error = "Kestrel could not create its normal Chrome tab host.";
        return false;
      }
      tab.native_browser = browser;
      tab.chrome_style = true;
      std::cout << "KESTREL_NATIVE_CHROMIUM_NORMAL_TAB_MODEL_READY" << std::endl;
      return true;
    }
    const bool use_chrome_style =
        chrome_extension_view_enabled_ && !chrome_extension_view_created_;
    CefRefPtr<CefBrowserViewDelegate> browser_view_delegate;
    if (use_chrome_style) {
      browser_view_delegate = new KestrelChromeBrowserViewDelegate();
    } else {
      browser_view_delegate = new KestrelAlloyBrowserViewDelegate();
    }
    tab.view = CefBrowserView::CreateBrowserView(
        tab.client, tab.url, browser_settings, nullptr, user_browser_context_,
        browser_view_delegate);
    if (!tab.view) {
      tab.client = nullptr;
      if (error) *error = "Kestrel could not create the native Chromium tab.";
      return false;
    }
    const cef_runtime_style_t expected_style =
        use_chrome_style ? CEF_RUNTIME_STYLE_CHROME : CEF_RUNTIME_STYLE_ALLOY;
    if (tab.view->GetRuntimeStyle() != expected_style) {
      tab.view = nullptr;
      tab.client = nullptr;
      if (error) {
        *error = "Kestrel created the native Chromium tab with an unexpected "
                 "runtime style.";
      }
      return false;
    }
    if (use_chrome_style) {
      chrome_extension_view_created_ = true;
      tab.chrome_style = true;
      chrome_extension_view_ = tab.view;
      std::cout << "KESTREL_NATIVE_CHROMIUM_EXTENSION_VIEW_STYLE chrome"
                << std::endl;
    } else if (chrome_extension_view_enabled_) {
      // A Chrome-style CEF window permits at most one Chrome-style BrowserView.
      // Never attempt a second one; additional Kestrel tabs remain Alloy and
      // are explicitly outside complete extension-tab parity.
      std::cout << "KESTREL_NATIVE_CHROMIUM_EXTENSION_VIEW_STYLE alloy "
                   "reason=single-chrome-view-limit"
                << std::endl;
    }
    tab.view->SetBounds(user_browser_bounds_);
    tab.view->SetVisible(false);
    if (kestrel_window && !kestrel_window->IsClosed()) {
      kestrel_window->AddChildView(tab.view);
    }
    SyncUserBrowserViewVisibility();
    return true;
  }

  bool NavigateUserBrowserTab(NativeUserBrowserTab& tab,
                              const std::string& input,
                              std::string* error) {
    const std::optional<std::string> url = normalize_user_browser_input(input);
    if (!url) {
      if (error) *error = "Enter an HTTP(S) address or search.";
      return false;
    }
    tab.url = *url;
    tab.native_home = false;
    tab.title = "Loading…";
    tab.loading = true;
    tab.discarded = false;
    tab.crashed = false;
    tab.error.clear();
    tab.last_active_at = iso8601_now();
    return EnsureLiveUserBrowser(tab, error);
  }

  bool CreateUserBrowserTab(const std::string& input, bool active,
                            std::string* error) {
    if (input.empty()) {
      NativeUserBrowserTab& tab = CreateBlankUserBrowserTab(active);
      if (chrome_tab_model_enabled) {
        tab.native_home = true;
        tab.url = "about:blank";
        if (!EnsureLiveUserBrowser(tab, error)) return false;
        tab.url.clear();
      }
      SyncUserBrowserViewVisibility();
      return true;
    }
    const std::optional<std::string> url = normalize_user_browser_input(input);
    if (!url) {
      if (error) *error = "Enter an HTTP(S) address or search.";
      return false;
    }
    NativeUserBrowserTab& tab = CreateBlankUserBrowserTab(active);
    tab.url = *url;
    tab.title = "Loading…";
    tab.loading = true;
    if (!EnsureLiveUserBrowser(tab, error)) {
      const std::string failed_id = tab.id;
      user_browser_tabs_.erase(std::remove_if(user_browser_tabs_.begin(),
                                               user_browser_tabs_.end(),
                                               [&failed_id](const auto& item) {
                                                 return item.id == failed_id;
                                               }),
                               user_browser_tabs_.end());
      if (user_browser_active_tab_id_ == failed_id &&
          !user_browser_tabs_.empty()) {
        user_browser_active_tab_id_ = user_browser_tabs_.front().id;
      }
      return false;
    }
    return true;
  }

  bool PrepareNativeTabClose(const std::string& tab_id, std::string* error) {
    if (!chrome_tab_model_enabled || closing_) return true;
    NativeUserBrowserTab* target = FindUserBrowserTab(tab_id);
    if (!target || !target->native_browser) return true;
    size_t live = 0;
    for (const auto& tab : user_browser_tabs_) {
      if (tab.native_browser && !tab.closing && !tab.browser_closed) ++live;
    }
    // Chrome closes its native window when its last real tab closes. Create
    // the replacement Home tab first, before callers retain vector iterators.
    return live > 1 || CreateUserBrowserTab("", true, error);
  }

  void OnNativeUserBrowserCreated(const std::string& tab_id,
                                  CefRefPtr<CefBrowser> browser) {
    NativeUserBrowserTab* tab = FindUserBrowserTab(tab_id);
    if (!tab || !browser) return;
    tab->browser_id = browser->GetIdentifier();
    SyncUserBrowserViewVisibility();
    PublishUserBrowserState();
  }

  std::string ResolveChromeTab(CefRefPtr<CefBrowser> browser) {
    if (!browser) return {};
    const int id = browser->GetIdentifier();
    for (auto& tab : user_browser_tabs_) {
      if (tab.browser_id == id) return tab.id;
    }
    if (closing_) return {};
    NativeUserBrowserTab* tab = FindUserBrowserTab(chrome_pending_tab_id_);
    if (!tab) tab = &CreateBlankUserBrowserTab(false);
    tab->native_browser = browser;
    tab->browser_id = id;
    tab->chrome_style = true;
    return tab->id;
  }

  void OnNativeUserBrowserLoadingChanged(const std::string& tab_id,
                                         bool loading,
                                         bool can_go_back,
                                         bool can_go_forward) {
    NativeUserBrowserTab* tab = FindUserBrowserTab(tab_id);
    if (!tab) return;
    tab->loading = loading;
    tab->can_go_back = can_go_back;
    tab->can_go_forward = can_go_forward;
    PublishUserBrowserState();
  }

  void OnNativeUserBrowserAddressChanged(const std::string& tab_id,
                                         const std::string& url) {
    auto automation = automation_sessions_.find(tab_id);
    if (automation != automation_sessions_.end()) {
      automation->second.url = url;
      return;
    }
    NativeUserBrowserTab* tab = FindUserBrowserTab(tab_id);
    if (!tab) return;
    if (tab->native_home && is_about_blank_url(url)) return;
    tab->url = url;
    tab->error.clear();
    PublishUserBrowserState();
  }

  void OnNativeUserBrowserTitleChanged(const std::string& tab_id,
                                       const std::string& title) {
    auto automation = automation_sessions_.find(tab_id);
    if (automation != automation_sessions_.end()) {
      automation->second.title = title;
      return;
    }
    NativeUserBrowserTab* tab = FindUserBrowserTab(tab_id);
    if (!tab) return;
    if (tab->native_home) return;
    tab->title = title;
    PublishUserBrowserState();
  }

  void OnNativeUserBrowserLoadEnd(const std::string& tab_id,
                                  const std::string& url) {
    auto automation = automation_sessions_.find(tab_id);
    if (automation != automation_sessions_.end()) {
      automation->second.url = url;
      automation->second.loading = false;
      // Ignore about:blank (and other non-target loads) while a navigate is
      // outstanding so the create→navigate smoke does not complete early.
      if (!automation->second.pending_navigate_request_id.empty() &&
          !automation->second.pending_navigate_target_url.empty()) {
        const auto loaded = safe_user_browser_url(url);
        const std::string target =
            automation->second.pending_navigate_target_url;
        if (loaded &&
            (url == target ||
             http_origin_from_url(*loaded) == http_origin_from_url(target))) {
          SendBrowserBackendResponse(
              automation->second.pending_navigate_request_id, true, "null", "");
          automation->second.pending_navigate_request_id.clear();
          automation->second.pending_navigate_target_url.clear();
        }
      }
      return;
    }
    if (smoke_user_browser_url && url == *smoke_user_browser_url) {
      std::cout << "KESTREL_NATIVE_CHROMIUM_USER_BROWSER_LOAD_OK url=" << url
                << std::endl;
    }
    RecordHistoryVisit(tab_id, url);
    NativeUserBrowserTab* tab = FindUserBrowserTab(tab_id);
    if (tab) {
      // LoadEnd can race ahead of LoadingStateChange(false). Treat the document
      // as ready here so a queued visible-screenshot can start.
      tab->loading = false;
      if (!(tab->native_home && is_about_blank_url(url))) tab->url = url;
    }
    PublishUserBrowserState();
    if (tab && !tab->pending_context_request_id.empty()) {
      std::string error;
      if (!StartPendingVisibleContext(*tab, &error)) {
        const std::string request_id = tab->pending_context_request_id;
        tab->pending_context_request_id.clear();
        tab->pending_context_url.clear();
        SendBrowserBackendResponse(request_id, false, "",
                                   error.empty() ? "Native Chromium visible context failed." : error);
      }
    }
    if (tab && !tab->pending_snapshot_request_id.empty()) {
      std::string error;
      if (!StartPendingVisibleSnapshot(*tab, &error)) {
        const std::string request_id = tab->pending_snapshot_request_id;
        tab->pending_snapshot_request_id.clear();
        SendBrowserBackendResponse(
            request_id, false, "",
            error.empty() ? "Native Chromium visible snapshot failed." : error);
      }
    }
    if (tab && !tab->pending_screenshot_request_id.empty()) {
      std::string error;
      if (!StartPendingVisibleScreenshot(*tab, &error)) {
        const std::string request_id = tab->pending_screenshot_request_id;
        tab->pending_screenshot_request_id.clear();
        SendBrowserBackendResponse(
            request_id, false, "",
            error.empty() ? "Native Chromium visible screenshot failed."
                          : error);
      }
    }
  }

  std::string SanitizeDownloadFilename(std::string requested) const {
    for (char& character : requested) {
      const unsigned char value = static_cast<unsigned char>(character);
      if (!(std::isalnum(value) || character == '.' || character == '_' ||
            character == '-')) {
        character = '-';
      }
    }
    if (requested.size() > 120) requested.resize(120);
    while (!requested.empty() &&
           (requested.front() == '.' || requested.front() == '-')) {
      requested.erase(requested.begin());
    }
    return requested.empty() ? "download.bin" : requested;
  }

  std::string ResolveDownloadPath(const std::string& suggested_name) {
    if (isolated_profile_root_.empty()) return {};
    const std::string directory = isolated_profile_root_ + "/downloads";
    NSFileManager* files = [NSFileManager defaultManager];
    NSString* directory_ns =
        [NSString stringWithUTF8String:directory.c_str()];
    if (![files fileExistsAtPath:directory_ns]) {
      NSError* error = nil;
      if (![files createDirectoryAtPath:directory_ns
            withIntermediateDirectories:YES
                             attributes:@{NSFilePosixPermissions : @0700}
                                  error:&error]) {
        return {};
      }
    }
    std::string filename = SanitizeDownloadFilename(suggested_name);
    std::string path = directory + "/" + filename;
    NSString* path_ns = [NSString stringWithUTF8String:path.c_str()];
    if (![files fileExistsAtPath:path_ns]) return path;
    const auto dot = filename.find_last_of('.');
    const std::string stem =
        dot == std::string::npos ? filename : filename.substr(0, dot);
    const std::string extension =
        dot == std::string::npos ? "" : filename.substr(dot);
    for (int index = 2; index < 10'000; ++index) {
      path = directory + "/" + stem + "-" + std::to_string(index) + extension;
      path_ns = [NSString stringWithUTF8String:path.c_str()];
      if (![files fileExistsAtPath:path_ns]) return path;
    }
    return directory + "/download-" + native_uuid() + ".bin";
  }

  void OnNativeUserBrowserDownload(
      const std::string& tab_id, uint32_t cef_download_id,
      const std::string& source_url, const std::string& filename,
      const std::string& full_path, int64_t received_bytes, int64_t total_bytes,
      const std::string& status,
      CefRefPtr<CefDownloadItemCallback> callback) {
    if (!is_http_url(source_url)) return;
    std::string download_id;
    const auto existing_id = cef_download_ids_.find(cef_download_id);
    if (existing_id != cef_download_ids_.end()) {
      download_id = existing_id->second;
    } else {
      download_id = "download-" + native_uuid();
      cef_download_ids_[cef_download_id] = download_id;
      DurableDownload download;
      download.id = download_id;
      download.tab_id = tab_id;
      download.filename = SanitizeDownloadFilename(filename);
      download.source_url = source_url;
      download.received_bytes = std::max<int64_t>(0, received_bytes);
      download.total_bytes = std::max<int64_t>(0, total_bytes);
      download.status = status;
      download.started_at = iso8601_now();
      download.can_reveal = false;
      browser_library_.downloads.insert(browser_library_.downloads.begin(),
                                        std::move(download));
      if (browser_library_.downloads.size() >
          DurableBrowserLibrary::kMaxDownloads) {
        browser_library_.downloads.resize(
            DurableBrowserLibrary::kMaxDownloads);
      }
    }
    if (callback) download_cancel_callbacks_[download_id] = callback;
    if (!full_path.empty()) download_paths_[download_id] = full_path;

    DurableDownload* record = nullptr;
    for (DurableDownload& item : browser_library_.downloads) {
      if (item.id == download_id) {
        record = &item;
        break;
      }
    }
    if (!record) return;
    record->filename = SanitizeDownloadFilename(
        filename.empty() ? record->filename : filename);
    record->source_url = source_url;
    record->received_bytes = std::max<int64_t>(0, received_bytes);
    record->total_bytes = std::max<int64_t>(0, total_bytes);
    record->status = status;
    if (status == "completed") {
      record->completed_at = iso8601_now();
      record->can_reveal = !full_path.empty();
      download_cancel_callbacks_.erase(download_id);
      if (smoke_download_url && source_url == *smoke_download_url) {
        std::cout << "KESTREL_NATIVE_CHROMIUM_DOWNLOAD_CAPTURE_OK"
                  << " filename=" << record->filename
                  << " bytes=" << record->received_bytes << std::endl;
      }
    } else if (status == "cancelled" || status == "failed") {
      record->completed_at = iso8601_now();
      record->can_reveal = false;
      download_cancel_callbacks_.erase(download_id);
    }
    PersistBrowserLibrary();
    PublishUserBrowserState();
  }

  bool PersistBrowserLibrary() {
    if (!durable_profile_enabled || isolated_profile_root_.empty()) {
      return true;
    }
    if (!browser_library_.Save(isolated_profile_root_)) {
      std::cerr << "Kestrel could not persist the durable browser library."
                << std::endl;
      return false;
    }
    return true;
  }

  void RecordHistoryVisit(const std::string& tab_id, const std::string& url) {
    if (!is_http_url(url) || tab_id.empty()) return;
    NativeUserBrowserTab* tab = FindUserBrowserTab(tab_id);
    DurableHistoryEntry entry;
    entry.id = "visit-" + native_uuid();
    entry.tab_id = tab_id;
    entry.url = url;
    entry.title =
        renderer_safe_text(tab ? tab->title : "", 500, "Untitled");
    entry.visited_at = iso8601_now();
    browser_library_.history.insert(browser_library_.history.begin(),
                                    std::move(entry));
    if (browser_library_.history.size() >
        DurableBrowserLibrary::kMaxHistory) {
      browser_library_.history.resize(DurableBrowserLibrary::kMaxHistory);
    }
    PersistBrowserLibrary();
  }

  bool is_http_url(const std::string& url) const {
    return url.rfind("http://", 0) == 0 || url.rfind("https://", 0) == 0;
  }

  std::string OriginFromUrl(const std::string& url) const {
    const auto scheme_end = url.find("://");
    if (scheme_end == std::string::npos) return {};
    const size_t host_start = scheme_end + 3;
    const size_t host_end = url.find_first_of("/?#", host_start);
    if (host_end == std::string::npos) return url;
    return url.substr(0, host_end);
  }

  void SeedDurableLibrarySmoke() {
    DurableBookmark bookmark;
    bookmark.id = "bookmark-" + native_uuid();
    bookmark.url = "https://example.com/kestrel-durable-bookmark";
    bookmark.title = "Kestrel durable bookmark";
    bookmark.display_mode = "full";
    bookmark.created_at = iso8601_now();
    browser_library_.bookmarks.insert(browser_library_.bookmarks.begin(),
                                      std::move(bookmark));

    DurableHistoryEntry visit;
    visit.id = "visit-" + native_uuid();
    visit.tab_id = user_browser_active_tab_id_.empty()
                       ? "tab-" + native_uuid()
                       : user_browser_active_tab_id_;
    visit.url = "https://example.com/kestrel-durable-history";
    visit.title = "Kestrel durable history";
    visit.visited_at = iso8601_now();
    browser_library_.history.insert(browser_library_.history.begin(),
                                    std::move(visit));

    DurableDownload download;
    download.id = "download-" + native_uuid();
    download.filename = "kestrel-durable.txt";
    download.source_url = "https://example.com/kestrel-durable.txt";
    download.received_bytes = 12;
    download.total_bytes = 12;
    download.status = "completed";
    download.started_at = iso8601_now();
    download.completed_at = download.started_at;
    download.can_reveal = false;
    browser_library_.downloads.insert(browser_library_.downloads.begin(),
                                      std::move(download));

    DurableSitePermission permission;
    permission.origin = "https://example.com";
    permission.permission = "notifications";
    permission.decision = "deny";
    permission.updated_at = iso8601_now();
    browser_library_.site_permissions = {std::move(permission)};

    if (!PersistBrowserLibrary()) {
      std::cerr << "KESTREL_NATIVE_CHROMIUM_DURABLE_LIBRARY_WRITE_FAILED"
                << std::endl;
      return;
    }
    std::cout << "KESTREL_NATIVE_CHROMIUM_DURABLE_LIBRARY_WRITE_OK"
              << " bookmarks=" << browser_library_.bookmarks.size()
              << " history=" << browser_library_.history.size()
              << " downloads=" << browser_library_.downloads.size()
              << " permissions="
              << browser_library_.site_permissions.size() << std::endl;
  }

  void VerifyDurableLibrarySmoke() {
    const bool bookmarks_ok = std::any_of(
        browser_library_.bookmarks.begin(), browser_library_.bookmarks.end(),
        [](const DurableBookmark& bookmark) {
          return bookmark.url ==
                 "https://example.com/kestrel-durable-bookmark";
        });
    const bool history_ok = std::any_of(
        browser_library_.history.begin(), browser_library_.history.end(),
        [](const DurableHistoryEntry& entry) {
          return entry.url == "https://example.com/kestrel-durable-history";
        });
    const bool downloads_ok = std::any_of(
        browser_library_.downloads.begin(), browser_library_.downloads.end(),
        [](const DurableDownload& download) {
          return download.filename == "kestrel-durable.txt";
        });
    const bool permissions_ok = std::any_of(
        browser_library_.site_permissions.begin(),
        browser_library_.site_permissions.end(),
        [](const DurableSitePermission& permission) {
          return permission.origin == "https://example.com" &&
                 permission.permission == "notifications" &&
                 permission.decision == "deny";
        });
    if (bookmarks_ok && history_ok && downloads_ok && permissions_ok) {
      std::cout << "KESTREL_NATIVE_CHROMIUM_DURABLE_LIBRARY_RESTORE_OK"
                << std::endl;
    } else {
      std::cerr << "KESTREL_NATIVE_CHROMIUM_DURABLE_LIBRARY_RESTORE_FAILED"
                << " bookmarks=" << bookmarks_ok << " history=" << history_ok
                << " downloads=" << downloads_ok
                << " permissions=" << permissions_ok << std::endl;
    }
  }

  void OnNativeUserBrowserClosed(const std::string& tab_id, int browser_id) {
    NativeUserBrowserTab* tab = FindUserBrowserTab(tab_id);
    if (tab) {
      FailPendingNativePasswordFills(
          *tab, "The browser tab closed before Kestrel could fill the login.");
      tab->browser_closed = true;
      tab->browser_id = browser_id;
      tab->loading = false;
    }
    pending_user_browser_closures_.erase(tab_id);
    std::cout << "KESTREL_NATIVE_CHROMIUM_USER_BROWSER_CLOSE_READY tab="
              << tab_id << std::endl;
    // Do not release |tab->client| here. This method runs synchronously from
    // that client's OnBeforeClose callback, so release is deferred to a UI
    // task (or to the post-loop shutdown finalizer).
    ScheduleClosedUserBrowserCleanup();
    MaybeQuitMessageLoop();
  }

  void OnNativeUserBrowserNavigationBlocked(const std::string& tab_id) {
    auto automation = automation_sessions_.find(tab_id);
    if (automation != automation_sessions_.end()) {
      automation->second.loading = false;
      if (!automation->second.pending_navigate_request_id.empty()) {
        SendBrowserBackendResponse(
            automation->second.pending_navigate_request_id, false, "",
            "Native Chromium browser navigation is outside the origin allowlist.");
        automation->second.pending_navigate_request_id.clear();
        automation->second.pending_navigate_target_url.clear();
      }
      return;
    }
    NativeUserBrowserTab* tab = FindUserBrowserTab(tab_id);
    if (!tab) return;
    tab->loading = false;
    tab->error = "Kestrel blocked a non-HTTP(S) browser navigation.";
    PublishUserBrowserState();
  }

  bool DispatchNativeHostRequest(CefRefPtr<CefDictionaryValue> request,
                                 BridgeCallback callback) {
    if (!request || request->GetType("type") != VTYPE_STRING) return false;
    const std::string type = request->GetString("type").ToString();
    if (live_extension_control &&
        (type == "browser-list-extensions" || type == "browser-inspect-extension-url" ||
         type == "browser-install-extension-url" || type == "browser-toggle-extension" ||
         type == "browser-reload-extension" || type == "browser-uninstall-extension")) return false;
    static const std::set<std::string> kPasswordRequests = {
        "autofill-profile-get", "autofill-profile-preview",
        "autofill-profile-save", "autofill-profile-fill", "password-list",
        "password-add", "password-remove", "password-update-username",
        "password-update", "password-copy", "password-reveal",
        "password-fill-page", "password-fill-field",
        "password-save-suggestion", "password-mark-never-save",
        "password-generate", "password-dismiss"};
    if (kPasswordRequests.contains(type)) {
      if (!native_browser_vault_opened_) {
        RespondNativeError(callback,
                           "Kestrel's protected browser vault is unavailable.");
        return true;
      }
      auto clear_sensitive = [](std::string* value) {
        if (!value) return;
        volatile char* data = value->data();
        for (size_t n = value->size(); n; --n) *data++ = 0;
        value->clear();
      };
      auto clear_password_entries = [&](std::vector<NativeBrowserPassword>* entries) {
        if (!entries) return;
        for (NativeBrowserPassword& entry : *entries)
          clear_sensitive(&entry.password);
        entries->clear();
      };
      auto respond_with_passwords = [&]() {
        std::vector<NativeBrowserPassword> entries;
        std::string error;
        if (!native_browser_vault_.ReadPasswords(&entries, &error)) {
          RespondNativeError(callback, error.empty()
              ? "Kestrel could not read protected saved passwords." : error);
          return;
        }
        CefRefPtr<CefListValue> summaries = CefListValue::Create();
        for (const NativeBrowserPassword& entry : entries) {
          CefRefPtr<CefDictionaryValue> summary = CefDictionaryValue::Create();
          summary->SetString("id", entry.id);
          summary->SetString("origin", entry.origin);
          summary->SetString("title", entry.title);
          summary->SetString("username", entry.username);
          summary->SetString("createdAt", entry.created_at);
          summary->SetString("updatedAt", entry.updated_at);
          if (!entry.last_used_at.empty())
            summary->SetString("lastUsedAt", entry.last_used_at);
          summaries->SetDictionary(summaries->GetSize(), summary);
        }
        clear_password_entries(&entries);
        CefRefPtr<CefDictionaryValue> response = CefDictionaryValue::Create();
        response->SetBool("ok", true);
        response->SetString("passwordBackend", "chromium");
        response->SetBool("kestrelPasswordVaultAvailable", true);
        response->SetList("passwords", summaries);
        CefRefPtr<CefValue> result = CefValue::Create();
        result->SetDictionary(response);
        const CefString serialized = CefWriteJSON(result, JSON_WRITER_DEFAULT);
        if (serialized.empty()) {
          RespondNativeError(callback,
                             "Kestrel could not serialize saved passwords.");
        } else {
          callback->Success(serialized);
        }
      };

      if (type == "password-list") {
        respond_with_passwords();
        return true;
      }

      if (type == "password-copy" || type == "password-reveal") {
        if (request->GetType("passwordId") != VTYPE_STRING) {
          RespondNativeError(callback, "Saved password ID is invalid.");
          return true;
        }
        const std::string password_id =
            request->GetString("passwordId").ToString();
        if (password_id.empty() || password_id.size() > 128 ||
            password_id.find('\0') != std::string::npos) {
          RespondNativeError(callback, "Saved password ID is invalid.");
          return true;
        }
        DispatchNativePasswordAction(type, password_id, callback);
        return true;
      }

      if (type == "password-fill-page") {
        if (request->GetType("passwordId") != VTYPE_STRING) {
          RespondNativeError(callback, "Saved password ID is invalid.");
          return true;
        }
        const std::string password_id =
            request->GetString("passwordId").ToString();
        if (password_id.empty() || password_id.size() > 128 ||
            password_id.find('\0') != std::string::npos) {
          RespondNativeError(callback, "Saved password ID is invalid.");
          return true;
        }
        BeginNativePasswordFill(password_id, callback);
        return true;
      }

      if (type == "password-add" || type == "password-update" ||
          type == "password-update-username" || type == "password-remove") {
        if (type == "password-remove") {
          if (request->GetType("passwordId") != VTYPE_STRING) {
            RespondNativeError(callback, "Saved password ID is invalid.");
            return true;
          }
          std::string error;
          if (!native_browser_vault_.RemovePassword(
                  request->GetString("passwordId").ToString(), &error)) {
            RespondNativeError(callback, error.empty()
                ? "Kestrel could not remove the saved password." : error);
            return true;
          }
          respond_with_passwords();
          return true;
        }

        NativeBrowserPassword updated;
        std::vector<NativeBrowserPassword> entries;
        std::string error;
        if (type == "password-add") {
          if (request->GetType("origin") != VTYPE_STRING ||
              request->GetType("username") != VTYPE_STRING ||
              request->GetType("password") != VTYPE_STRING) {
            RespondNativeError(callback, "Saved password details are invalid.");
            return true;
          }
          const std::string candidate =
              request->GetString("origin").ToString();
          const auto safe = safe_user_browser_url(candidate);
          CefURLParts parts;
          if (!safe || !CefParseURL(*safe, parts) ||
              CefString(&parts.scheme) != "https") {
            RespondNativeError(callback,
                               "Passwords can only be saved for a valid HTTPS website.");
            return true;
          }
          updated.origin = http_origin_from_url(*safe);
          std::string host = CefString(&parts.host).ToString();
          if (host.rfind("www.", 0) == 0) host.erase(0, 4);
          updated.title = host.empty() ? updated.origin : host;
          updated.id = "password-" + native_uuid();
          updated.username = trim_ascii(
              request->GetString("username").ToString());
          updated.password = request->GetString("password").ToString();
          updated.created_at = iso8601_now();
          updated.updated_at = updated.created_at;
          if (updated.origin.empty() || updated.username.size() > 500 ||
              updated.username.find('\0') != std::string::npos ||
              updated.password.empty() || updated.password.size() > 4'096 ||
              updated.password.find('\0') != std::string::npos) {
            clear_sensitive(&updated.password);
            RespondNativeError(callback, "Saved password details are invalid.");
            return true;
          }
          if (!native_browser_vault_.ReadPasswords(&entries, &error)) {
            clear_sensitive(&updated.password);
            RespondNativeError(callback, error.empty()
                ? "Kestrel could not read protected saved passwords." : error);
            return true;
          }
          const bool duplicate = std::any_of(
              entries.begin(), entries.end(), [&](const NativeBrowserPassword& entry) {
                return entry.origin == updated.origin &&
                       entry.username == updated.username;
              });
          clear_password_entries(&entries);
          if (duplicate) {
            clear_sensitive(&updated.password);
            RespondNativeError(callback,
                "This login is already saved. Edit the existing login to change its password.");
            return true;
          }
        } else {
          if (request->GetType("passwordId") != VTYPE_STRING ||
              request->GetType("username") != VTYPE_STRING) {
            RespondNativeError(callback, "Saved password details are invalid.");
            return true;
          }
          const std::string id = request->GetString("passwordId").ToString();
          std::string username =
              trim_ascii(request->GetString("username").ToString());
          if (username.size() > 500 || username.find('\0') != std::string::npos) {
            RespondNativeError(callback,
                               "Usernames must be 500 characters or fewer.");
            return true;
          }
          const bool has_password = request->HasKey("password");
          if (has_password && request->GetType("password") != VTYPE_STRING) {
            RespondNativeError(callback, "Saved password details are invalid.");
            return true;
          }
          std::string replacement_password;
          if (has_password) {
            replacement_password = request->GetString("password").ToString();
            if (replacement_password.empty() ||
                replacement_password.size() > 4'096 ||
                replacement_password.find('\0') != std::string::npos) {
              clear_sensitive(&replacement_password);
              RespondNativeError(callback,
                                 "Passwords must be between 1 and 4,096 characters.");
              return true;
            }
          }
          if (!native_browser_vault_.ReadPasswords(&entries, &error)) {
            clear_sensitive(&replacement_password);
            RespondNativeError(callback, error.empty()
                ? "Kestrel could not read protected saved passwords." : error);
            return true;
          }
          auto existing = std::find_if(
              entries.begin(), entries.end(), [&](const NativeBrowserPassword& entry) {
                return entry.id == id;
              });
          if (existing == entries.end()) {
            clear_password_entries(&entries);
            clear_sensitive(&replacement_password);
            RespondNativeError(callback, "That saved login no longer exists.");
            return true;
          }
          const bool duplicate = std::any_of(
              entries.begin(), entries.end(), [&](const NativeBrowserPassword& entry) {
                return entry.id != id && entry.origin == existing->origin &&
                       entry.username == username;
              });
          if (duplicate) {
            clear_password_entries(&entries);
            clear_sensitive(&replacement_password);
            RespondNativeError(callback,
                               "That login name is already saved for this website.");
            return true;
          }
          updated = *existing;
          updated.username = std::move(username);
          if (has_password) {
            clear_sensitive(&updated.password);
            updated.password = std::move(replacement_password);
          }
          updated.updated_at = iso8601_now();
          clear_password_entries(&entries);
          clear_sensitive(&replacement_password);
        }
        const bool saved = native_browser_vault_.SavePassword(updated, &error);
        clear_sensitive(&updated.password);
        if (!saved) {
          RespondNativeError(callback, error.empty()
              ? "Kestrel could not save the password." : error);
          return true;
        }
        respond_with_passwords();
        return true;
      }

      if (type != "autofill-profile-get" &&
          type != "autofill-profile-save") {
        RespondNativeError(callback,
                           "This password action is not available in the native Chromium host yet.");
        return true;
      }
      std::string profile_json;
      if (type == "autofill-profile-save") {
        if (request->GetType("profile") != VTYPE_DICTIONARY) {
          RespondNativeError(callback, "Saved form info was invalid.");
          return true;
        }
        CefRefPtr<CefDictionaryValue> incoming = request->GetDictionary("profile");
        static const std::set<std::string> kProfileFields = {
            "name", "given-name", "additional-name", "family-name", "email",
            "tel", "organization", "street-address", "address-line1",
            "address-line2", "address-line3", "address-level2",
            "address-level1", "postal-code", "country", "country-name",
            "bday", "bday-day", "bday-month", "bday-year"};
        std::vector<CefString> keys;
        incoming->GetKeys(keys);
        CefRefPtr<CefDictionaryValue> normalized = CefDictionaryValue::Create();
        bool valid = true;
        for (const CefString& key : keys) {
          const std::string name = key.ToString();
          if (!kProfileFields.contains(name) ||
              incoming->GetType(key) != VTYPE_STRING) {
            valid = false;
            break;
          }
          std::string value = incoming->GetString(key).ToString();
          if (value.size() > 500 || value.find('\0') != std::string::npos) {
            clear_sensitive(&value);
            valid = false;
            break;
          }
          const auto is_space = [](unsigned char character) {
            return std::isspace(character) != 0;
          };
          const auto first = std::find_if_not(value.begin(), value.end(), is_space);
          const auto last = std::find_if_not(value.rbegin(), value.rend(), is_space).base();
          if (first >= last) {
            clear_sensitive(&value);
            continue;
          }
          std::string trimmed(first, last);
          clear_sensitive(&value);
          normalized->SetString(key, trimmed);
          clear_sensitive(&trimmed);
        }
        if (!valid) {
          RespondNativeError(callback, "Saved form info was invalid.");
          return true;
        }
        CefRefPtr<CefValue> payload = CefValue::Create();
        payload->SetDictionary(normalized);
        profile_json = CefWriteJSON(payload, JSON_WRITER_DEFAULT).ToString();
        std::string error;
        const bool saved = normalized->GetSize() == 0
            ? native_browser_vault_.RemoveAutofillProfile(&error)
            : native_browser_vault_.SaveAutofillProfile(profile_json, &error);
        if (!saved) {
          clear_sensitive(&profile_json);
          RespondNativeError(callback, error.empty()
              ? "Kestrel could not save protected form info." : error);
          return true;
        }
      } else if (!native_browser_vault_.ReadAutofillProfile(&profile_json,
                                                             nullptr)) {
        RespondNativeError(callback,
                           "Kestrel could not read protected form info.");
        return true;
      }
      CefRefPtr<CefValue> autofill_profile =
          CefParseJSON(profile_json, JSON_PARSER_RFC);
      clear_sensitive(&profile_json);
      if (!autofill_profile || autofill_profile->GetType() != VTYPE_DICTIONARY) {
        RespondNativeError(callback,
                           "Kestrel found invalid protected form info.");
        return true;
      }
      CefRefPtr<CefDictionaryValue> response = CefDictionaryValue::Create();
      response->SetBool("ok", true);
      response->SetValue("autofillProfile", autofill_profile);
      CefRefPtr<CefValue> result = CefValue::Create();
      result->SetDictionary(response);
      const CefString serialized = CefWriteJSON(result, JSON_WRITER_DEFAULT);
      if (serialized.empty()) {
        RespondNativeError(callback,
                           "Kestrel could not serialize protected form info.");
      } else {
        callback->Success(serialized);
      }
      return true;
    }
    if (type == "window-minimize" || type == "window-toggle-zoom" ||
        type == "window-close") {
      if (chrome_window_) {
        callback->Success(R"JSON({"ok":true})JSON");
        if (type == "window-minimize") chrome_window_->Minimize();
        else if (type == "window-toggle-zoom") chrome_window_->ToggleZoom();
        else CloseBrowser();
        return true;
      }
      if (!kestrel_window || kestrel_window->IsClosed()) {
        RespondNativeError(callback, "The native Kestrel window is unavailable.");
        return true;
      }
      callback->Success(R"JSON({"ok":true})JSON");
      if (type == "window-minimize") {
        kestrel_window->Minimize();
      } else if (type == "window-toggle-zoom") {
        if (kestrel_window->IsFullscreen()) {
          kestrel_window->SetFullscreen(false);
        } else if (kestrel_window->IsMaximized()) {
          kestrel_window->Restore();
        } else {
          kestrel_window->Maximize();
        }
      } else {
        CloseBrowser();
      }
      return true;
    }

    if (type == "credential-list") {
      callback->Success(SerializeCredentialListJson());
      std::cout << "KESTREL_NATIVE_CHROMIUM_CREDENTIAL_LIST_OK mode="
                << (credential_store_ready() ? credential_store_.mode_name()
                                             : "unavailable")
                << std::endl;
      return true;
    }
    if (type == "credential-set") {
      if (request->GetType("credentialId") != VTYPE_STRING ||
          request->GetType("value") != VTYPE_STRING) {
        RespondNativeError(callback, "Native credential-set was invalid.");
        return true;
      }
      if (!credential_store_ready()) {
        RespondNativeError(callback,
                           "Native credential storage is unavailable.");
        return true;
      }
      std::string error;
      if (!credential_store_.Set(request->GetString("credentialId").ToString(),
                                 request->GetString("value").ToString(),
                                 &error)) {
        RespondNativeError(callback, error);
        return true;
      }
      callback->Success(SerializeCredentialListJson());
      std::cout << "KESTREL_NATIVE_CHROMIUM_CREDENTIAL_SET_OK id="
                << request->GetString("credentialId").ToString() << std::endl;
      return true;
    }
    if (type == "credential-remove") {
      if (request->GetType("credentialId") != VTYPE_STRING) {
        RespondNativeError(callback, "Native credential-remove was invalid.");
        return true;
      }
      if (!credential_store_ready()) {
        RespondNativeError(callback,
                           "Native credential storage is unavailable.");
        return true;
      }
      std::string error;
      if (!credential_store_.Remove(
              request->GetString("credentialId").ToString(), &error)) {
        RespondNativeError(callback, error);
        return true;
      }
      callback->Success(SerializeCredentialListJson());
      std::cout << "KESTREL_NATIVE_CHROMIUM_CREDENTIAL_REMOVE_OK id="
                << request->GetString("credentialId").ToString() << std::endl;
      return true;
    }
    // Subscription CLI and local-model probes stay deferred/empty until those
    // ownership paths are migrated. Keep them prompt-free.
    if (type == "subscription-cli-status") {
      callback->Success(R"JSON({"ok":true,"subscriptionClis":[]})JSON");
      std::cout << "KESTREL_NATIVE_CHROMIUM_SUBSCRIPTION_CLI_STATUS_EMPTY"
                << std::endl;
      return true;
    }
    if (type == "local-model-status") {
      const std::string status = native_local_model_status();
      const CefRefPtr<CefValue> parsed = CefParseJSON(status, JSON_PARSER_RFC);
      if (!parsed || parsed->GetType() != VTYPE_DICTIONARY) {
        RespondNativeError(callback,
                           "The native local-model status was invalid.");
        return true;
      }
      callback->Success(status);
      std::cout << "KESTREL_NATIVE_CHROMIUM_LOCAL_MODEL_STATUS_DEFERRED"
                << std::endl;
      return true;
    }

    if (type == "browser-get-state") {
      RespondWithBrowserState(callback);
      return true;
    }
    if (type == "browser-create-tab") {
      if (request->HasKey("input") && request->GetType("input") != VTYPE_STRING) {
        RespondNativeError(callback, "The native browser tab input was invalid.");
        return true;
      }
      if (request->HasKey("active") && request->GetType("active") != VTYPE_BOOL) {
        RespondNativeError(callback, "The native browser tab activation was invalid.");
        return true;
      }
      const std::string input = request->HasKey("input")
                                    ? request->GetString("input").ToString()
                                    : "";
      const bool active = !request->HasKey("active") || request->GetBool("active");
      post_user_browser_creation(CefRefPtr<KestrelClient>(this), input,
                                 active, callback);
      return true;
    }
    if (type == "browser-select-tab") {
      if (request->GetType("tabId") != VTYPE_STRING) {
        RespondNativeError(callback, "The native browser tab was invalid.");
        return true;
      }
      NativeUserBrowserTab* tab =
          FindUserBrowserTab(request->GetString("tabId").ToString());
      if (!tab) {
        RespondNativeError(callback, "The requested native browser tab no longer exists.");
        return true;
      }
      user_browser_active_tab_id_ = tab->id;
      tab->last_active_at = iso8601_now();
      SyncUserBrowserViewVisibility();
      RespondWithBrowserState(callback);
      PublishUserBrowserState();
      return true;
    }
    if (type == "browser-navigate") {
      if (request->GetType("tabId") != VTYPE_STRING ||
          request->GetType("input") != VTYPE_STRING) {
        RespondNativeError(callback, "The native browser navigation was invalid.");
        return true;
      }
      NativeUserBrowserTab* tab =
          FindUserBrowserTab(request->GetString("tabId").ToString());
      if (!tab) {
        RespondNativeError(callback, "The requested native browser tab no longer exists.");
        return true;
      }
      std::string error;
      if (!NavigateUserBrowserTab(*tab, request->GetString("input").ToString(),
                                  &error)) {
        RespondNativeError(callback, error);
        return true;
      }
      SyncUserBrowserViewVisibility();
      RespondWithBrowserState(callback);
      PublishUserBrowserState();
      return true;
    }
    if (type == "browser-close-tab") {
      if (request->GetType("tabId") != VTYPE_STRING) {
        RespondNativeError(callback, "The native browser tab was invalid.");
        return true;
      }
      const std::string tab_id = request->GetString("tabId").ToString();
      std::string close_error;
      if (!PrepareNativeTabClose(tab_id, &close_error)) {
        RespondNativeError(callback, close_error);
        return true;
      }
      const auto found = std::find_if(
          user_browser_tabs_.begin(), user_browser_tabs_.end(),
          [&tab_id](const NativeUserBrowserTab& tab) { return tab.id == tab_id; });
      if (found == user_browser_tabs_.end()) {
        RespondNativeError(callback, "The requested native browser tab no longer exists.");
        return true;
      }
      CloseUserBrowserView(*found);
      const std::string closed_tab_id = found->id;
      const auto next_active = std::find_if(
          user_browser_tabs_.begin(), user_browser_tabs_.end(),
          [&closed_tab_id](const NativeUserBrowserTab& tab) {
            return tab.id != closed_tab_id && !tab.closing;
          });
      if (next_active != user_browser_tabs_.end()) {
        user_browser_active_tab_id_ = next_active->id;
      } else {
        CreateBlankUserBrowserTab(true);
      }
      SyncUserBrowserViewVisibility();
      RespondWithBrowserState(callback);
      PublishUserBrowserState();
      return true;
    }
    if (type == "browser-back" || type == "browser-forward" ||
        type == "browser-reload" || type == "browser-stop") {
      if (request->GetType("tabId") != VTYPE_STRING) {
        RespondNativeError(callback, "The native browser tab was invalid.");
        return true;
      }
      NativeUserBrowserTab* tab =
          FindUserBrowserTab(request->GetString("tabId").ToString());
      CefRefPtr<CefBrowser> browser = tab ? tab->Browser() : nullptr;
      if (!browser || !browser->IsValid()) {
        RespondNativeError(callback, "The native browser page is not loaded yet.");
        return true;
      }
      if (type == "browser-back") {
        browser->GoBack();
      } else if (type == "browser-forward") {
        browser->GoForward();
      } else if (type == "browser-reload") {
        const bool ignore_cache = request->HasKey("ignoreCache") &&
                                  request->GetType("ignoreCache") == VTYPE_BOOL &&
                                  request->GetBool("ignoreCache");
        if (ignore_cache) browser->ReloadIgnoreCache();
        else browser->Reload();
      } else {
        browser->StopLoad();
      }
      RespondWithBrowserState(callback);
      return true;
    }
    if (type == "browser-set-content-bounds") {
      CefRefPtr<CefDictionaryValue> bounds = request->GetDictionary("bounds");
      if (!bounds || request->GetType("visible") != VTYPE_BOOL ||
          bounds->GetType("x") != VTYPE_INT ||
          bounds->GetType("y") != VTYPE_INT ||
          bounds->GetType("width") != VTYPE_INT ||
          bounds->GetType("height") != VTYPE_INT) {
        RespondNativeError(callback, "The native browser bounds were invalid.");
        return true;
      }
      const int x = bounds->GetInt("x");
      const int y = bounds->GetInt("y");
      const int width = bounds->GetInt("width");
      const int height = bounds->GetInt("height");
      if (x < 0 || y < 0 || width < 0 || height < 0 || x > 20000 ||
          y > 20000 || width > 20000 || height > 20000) {
        RespondNativeError(callback, "The native browser bounds were out of range.");
        return true;
      }
      user_browser_bounds_ = CefRect(x, y, width, height);
      user_browser_view_visible_ = request->GetBool("visible");
      SyncUserBrowserViewVisibility();
      callback->Success(R"JSON({"ok":true})JSON");
      return true;
    }
    if (type == "browser-toggle-bookmark") {
      std::string url =
          request->HasKey("url") && request->GetType("url") == VTYPE_STRING
              ? request->GetString("url").ToString()
              : "";
      std::string title =
          request->HasKey("title") && request->GetType("title") == VTYPE_STRING
              ? request->GetString("title").ToString()
              : "";
      if (url.empty()) {
        NativeUserBrowserTab* active =
            FindUserBrowserTab(user_browser_active_tab_id_);
        if (active) {
          url = active->url;
          if (title.empty()) title = active->title;
        }
      }
      if (!is_http_url(url)) {
        RespondNativeError(callback,
                           "Only HTTP and HTTPS pages can be bookmarked.");
        return true;
      }
      const auto existing = std::find_if(
          browser_library_.bookmarks.begin(), browser_library_.bookmarks.end(),
          [&url](const DurableBookmark& bookmark) {
            return bookmark.url == url;
          });
      if (existing != browser_library_.bookmarks.end()) {
        browser_library_.bookmarks.erase(existing);
      } else {
        if (browser_library_.bookmarks.size() >=
            DurableBrowserLibrary::kMaxBookmarks) {
          RespondNativeError(callback,
                             "Kestrel supports up to 2,000 bookmarks.");
          return true;
        }
        DurableBookmark bookmark;
        bookmark.id = "bookmark-" + native_uuid();
        bookmark.url = url;
        bookmark.title = renderer_safe_text(title, 500, "Untitled");
        bookmark.display_mode = "full";
        bookmark.created_at = iso8601_now();
        browser_library_.bookmarks.insert(browser_library_.bookmarks.begin(),
                                          std::move(bookmark));
      }
      PersistBrowserLibrary();
      RespondWithBrowserState(callback);
      PublishUserBrowserState();
      return true;
    }
    if (type == "browser-remove-bookmark") {
      if (request->GetType("bookmarkId") != VTYPE_STRING) {
        RespondNativeError(callback, "The bookmark was invalid.");
        return true;
      }
      const std::string bookmark_id =
          request->GetString("bookmarkId").ToString();
      const auto before = browser_library_.bookmarks.size();
      browser_library_.bookmarks.erase(
          std::remove_if(browser_library_.bookmarks.begin(),
                         browser_library_.bookmarks.end(),
                         [&bookmark_id](const DurableBookmark& bookmark) {
                           return bookmark.id == bookmark_id;
                         }),
          browser_library_.bookmarks.end());
      if (browser_library_.bookmarks.size() == before) {
        RespondNativeError(callback, "This bookmark no longer exists.");
        return true;
      }
      PersistBrowserLibrary();
      RespondWithBrowserState(callback);
      PublishUserBrowserState();
      return true;
    }
    if (type == "browser-clear-history") {
      browser_library_.history.clear();
      PersistBrowserLibrary();
      RespondWithBrowserState(callback);
      PublishUserBrowserState();
      return true;
    }
    if (type == "browser-cancel-download") {
      if (request->GetType("downloadId") != VTYPE_STRING) {
        RespondNativeError(callback, "The download was invalid.");
        return true;
      }
      const std::string download_id =
          request->GetString("downloadId").ToString();
      const auto cancel = download_cancel_callbacks_.find(download_id);
      if (cancel != download_cancel_callbacks_.end() && cancel->second) {
        cancel->second->Cancel();
        download_cancel_callbacks_.erase(cancel);
      }
      for (DurableDownload& item : browser_library_.downloads) {
        if (item.id == download_id && item.status == "progressing") {
          item.status = "cancelled";
          item.completed_at = iso8601_now();
          item.can_reveal = false;
          break;
        }
      }
      PersistBrowserLibrary();
      RespondWithBrowserState(callback);
      PublishUserBrowserState();
      return true;
    }
    if (type == "browser-set-site-permission") {
      if (request->GetType("origin") != VTYPE_STRING ||
          request->GetType("permission") != VTYPE_STRING ||
          request->GetType("decision") != VTYPE_STRING) {
        RespondNativeError(callback, "The site permission was invalid.");
        return true;
      }
      const std::string origin = request->GetString("origin").ToString();
      const std::string permission =
          request->GetString("permission").ToString();
      const std::string decision = request->GetString("decision").ToString();
      if (origin.empty() || permission.empty() ||
          (decision != "allow" && decision != "deny")) {
        RespondNativeError(callback, "The site permission was invalid.");
        return true;
      }
      const std::string normalized_origin = OriginFromUrl(origin).empty()
                                                ? origin
                                                : OriginFromUrl(origin);
      auto existing = std::find_if(
          browser_library_.site_permissions.begin(),
          browser_library_.site_permissions.end(),
          [&](const DurableSitePermission& item) {
            return item.origin == normalized_origin &&
                   item.permission == permission;
          });
      if (existing != browser_library_.site_permissions.end()) {
        existing->decision = decision;
        existing->updated_at = iso8601_now();
      } else {
        if (browser_library_.site_permissions.size() >=
            DurableBrowserLibrary::kMaxSitePermissions) {
          RespondNativeError(
              callback, "Kestrel supports up to 500 site permissions.");
          return true;
        }
        DurableSitePermission item;
        item.origin = normalized_origin;
        item.permission = permission;
        item.decision = decision;
        item.updated_at = iso8601_now();
        browser_library_.site_permissions.push_back(std::move(item));
      }
      PersistBrowserLibrary();
      RespondWithBrowserState(callback);
      PublishUserBrowserState();
      return true;
    }
    if (type == "browser-clear-site-permission") {
      if (request->GetType("origin") != VTYPE_STRING ||
          request->GetType("permission") != VTYPE_STRING) {
        RespondNativeError(callback, "The site permission was invalid.");
        return true;
      }
      const std::string origin = request->GetString("origin").ToString();
      const std::string permission =
          request->GetString("permission").ToString();
      const std::string normalized_origin = OriginFromUrl(origin).empty()
                                                ? origin
                                                : OriginFromUrl(origin);
      browser_library_.site_permissions.erase(
          std::remove_if(
              browser_library_.site_permissions.begin(),
              browser_library_.site_permissions.end(),
              [&](const DurableSitePermission& item) {
                return item.origin == normalized_origin &&
                       item.permission == permission;
              }),
          browser_library_.site_permissions.end());
      PersistBrowserLibrary();
      RespondWithBrowserState(callback);
      PublishUserBrowserState();
      return true;
    }
    if (type == "browser-clear-data") {
      const bool clear_history =
          request->HasKey("history") && request->GetType("history") == VTYPE_BOOL
              ? request->GetBool("history")
              : false;
      const bool clear_cookies =
          request->HasKey("cookies") && request->GetType("cookies") == VTYPE_BOOL
              ? request->GetBool("cookies")
              : false;
      if (clear_history) {
        browser_library_.history.clear();
      }
      if (clear_cookies) {
        browser_library_.site_permissions.clear();
      }
      PersistBrowserLibrary();
      RespondWithBrowserState(callback);
      PublishUserBrowserState();
      return true;
    }
    if (type.starts_with("browser-") || type.starts_with("window-")) {
      RespondNativeError(
          callback,
          "This native Chromium browser command is not migrated yet.");
      return true;
    }
    return false;
  }

  void SendBrowserBackendResponse(const std::string& request_id, bool ok,
                                  const std::string& result_json,
                                  const std::string& error) {
    if (!core_relay_ || request_id.empty()) return;
    std::string line = "{\"type\":\"browser-backend-response\",\"requestId\":\"" +
                       json_escape(request_id) + "\",\"ok\":" +
                       (ok ? "true" : "false");
    if (ok) {
      line += ",\"result\":" + (result_json.empty() ? "null" : result_json);
    } else {
      line += ",\"error\":\"" + json_escape(error) + "\"";
    }
    line += "}";
    if (![core_relay_ sendLine:[NSString stringWithUTF8String:line.c_str()]]) {
      std::cerr << "Kestrel could not return a native browser backend response."
                << std::endl;
    }
  }

  void HandleBrowserBackendRequest(const std::string& request_id,
                                   CefRefPtr<CefDictionaryValue> request) {
    if (!request || request->GetType("operation") != VTYPE_STRING) {
      SendBrowserBackendResponse(request_id, false, "",
                                 "Native browser backend request was invalid.");
      return;
    }
    const std::string operation = request->GetString("operation").ToString();
    if (operation == "visible-tabs") {
      CefRefPtr<CefListValue> tabs = CefListValue::Create();
      size_t count = 0;
      for (const NativeUserBrowserTab& tab : user_browser_tabs_) {
        if (tab.closing) continue;
        ++count;
      }
      tabs->SetSize(count);
      size_t index = 0;
      for (const NativeUserBrowserTab& tab : user_browser_tabs_) {
        if (tab.closing) continue;
        CefRefPtr<CefDictionaryValue> item = CefDictionaryValue::Create();
        item->SetString("id", tab.id);
        item->SetString("title", tab.title);
        item->SetString("url", tab.url);
        item->SetBool("active", tab.id == user_browser_active_tab_id_);
        item->SetBool("loading", tab.loading);
        item->SetBool("discarded", tab.discarded);
        item->SetString("trust", "untrusted_browser");
        tabs->SetDictionary(index++, item);
      }
      CefRefPtr<CefValue> root = CefValue::Create();
      root->SetList(tabs);
      SendBrowserBackendResponse(
          request_id, true,
          CefWriteJSON(root, JSON_WRITER_DEFAULT).ToString(), "");
      return;
    }
    if (operation == "visible-create") {
      const std::string input =
          request->HasKey("input") && request->GetType("input") == VTYPE_STRING
              ? request->GetString("input").ToString()
              : "";
      std::string error;
      if (!CreateUserBrowserTab(input, true, &error)) {
        SendBrowserBackendResponse(
            request_id, false, "",
            error.empty() ? "Kestrel could not create a native browser tab."
                          : error);
        return;
      }
      SyncUserBrowserViewVisibility();
      PublishUserBrowserState();
      SendBrowserBackendResponse(
          request_id, true,
          "{\"tabId\":\"" + json_escape(user_browser_active_tab_id_) + "\"}",
          "");
      return;
    }
    if (operation == "visible-navigate") {
      if (request->GetType("tabId") != VTYPE_STRING ||
          request->GetType("input") != VTYPE_STRING) {
        SendBrowserBackendResponse(request_id, false, "",
                                   "Native visible-navigate was invalid.");
        return;
      }
      NativeUserBrowserTab* tab =
          FindUserBrowserTab(request->GetString("tabId").ToString());
      if (!tab) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "The requested native browser tab no longer exists.");
        return;
      }
      std::string error;
      if (!NavigateUserBrowserTab(*tab, request->GetString("input").ToString(),
                                  &error)) {
        SendBrowserBackendResponse(request_id, false, "", error);
        return;
      }
      SyncUserBrowserViewVisibility();
      PublishUserBrowserState();
      SendBrowserBackendResponse(request_id, true, "{\"navigated\":true}", "");
      return;
    }
    if (operation == "visible-select") {
      if (request->GetType("tabId") != VTYPE_STRING) {
        SendBrowserBackendResponse(request_id, false, "",
                                   "Native visible-select was invalid.");
        return;
      }
      NativeUserBrowserTab* tab =
          FindUserBrowserTab(request->GetString("tabId").ToString());
      if (!tab) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "The requested native browser tab no longer exists.");
        return;
      }
      user_browser_active_tab_id_ = tab->id;
      tab->last_active_at = iso8601_now();
      SyncUserBrowserViewVisibility();
      PublishUserBrowserState();
      SendBrowserBackendResponse(request_id, true, "{\"selected\":true}", "");
      return;
    }
    if (operation == "visible-close") {
      if (request->GetType("tabId") != VTYPE_STRING) {
        SendBrowserBackendResponse(request_id, false, "",
                                   "Native visible-close was invalid.");
        return;
      }
      const std::string tab_id = request->GetString("tabId").ToString();
      std::string close_error;
      if (!PrepareNativeTabClose(tab_id, &close_error)) {
        SendBrowserBackendResponse(request_id, false, "", close_error);
        return;
      }
      const auto found = std::find_if(
          user_browser_tabs_.begin(), user_browser_tabs_.end(),
          [&tab_id](const NativeUserBrowserTab& tab) {
            return tab.id == tab_id;
          });
      if (found == user_browser_tabs_.end()) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "The requested native browser tab no longer exists.");
        return;
      }
      CloseUserBrowserView(*found);
      const auto next_active = std::find_if(
          user_browser_tabs_.begin(), user_browser_tabs_.end(),
          [&tab_id](const NativeUserBrowserTab& tab) {
            return tab.id != tab_id && !tab.closing;
          });
      if (next_active != user_browser_tabs_.end()) {
        user_browser_active_tab_id_ = next_active->id;
      } else {
        CreateBlankUserBrowserTab(true);
      }
      SyncUserBrowserViewVisibility();
      PublishUserBrowserState();
      SendBrowserBackendResponse(request_id, true, "{\"closed\":true}", "");
      return;
    }
    if (operation == "visible-history") {
      CefRefPtr<CefValue> root = CefValue::Create();
      root->SetList(browser_library_.SerializeHistory());
      SendBrowserBackendResponse(
          request_id, true,
          CefWriteJSON(root, JSON_WRITER_DEFAULT).ToString(), "");
      return;
    }
    if (operation == "visible-downloads") {
      CefRefPtr<CefValue> root = CefValue::Create();
      root->SetList(browser_library_.SerializeDownloads());
      SendBrowserBackendResponse(
          request_id, true,
          CefWriteJSON(root, JSON_WRITER_DEFAULT).ToString(), "");
      return;
    }
    if (operation == "visible-screenshot") {
      std::string tab_id;
      if (request->HasKey("tabId") && request->GetType("tabId") == VTYPE_STRING) {
        tab_id = request->GetString("tabId").ToString();
      }
      std::string error;
      if (!BeginVisibleScreenshot(tab_id, request_id, &error)) {
        SendBrowserBackendResponse(request_id, false, "", error);
      }
      return;
    }
    if (operation == "visible-context") {
      std::string tab_id;
      if (request->HasKey("tabId") && request->GetType("tabId") == VTYPE_STRING) {
        tab_id = request->GetString("tabId").ToString();
      }
      std::string error;
      if (!BeginVisibleContext(tab_id, request_id, &error)) {
        SendBrowserBackendResponse(request_id, false, "", error);
      }
      return;
    }
    if (operation == "visible-snapshot") {
      std::string tab_id;
      if (request->HasKey("tabId") && request->GetType("tabId") == VTYPE_STRING) {
        tab_id = request->GetString("tabId").ToString();
      }
      std::string error;
      if (!BeginVisibleSnapshot(tab_id, request_id, &error)) {
        SendBrowserBackendResponse(request_id, false, "", error);
      }
      return;
    }
    if (operation == "visible-act") {
      if (request->GetType("action") != VTYPE_DICTIONARY) {
        SendBrowserBackendResponse(request_id, false, "",
                                   "Native visible-act was invalid.");
        return;
      }
      std::string tab_id;
      if (request->HasKey("tabId") && request->GetType("tabId") == VTYPE_STRING) {
        tab_id = request->GetString("tabId").ToString();
      }
      std::string error;
      if (!BeginVisibleAct(tab_id, request->GetDictionary("action"), request_id,
                           &error)) {
        SendBrowserBackendResponse(request_id, false, "", error);
      }
      return;
    }
    if (operation == "create") {
      if (request->GetType("allowedOrigins") != VTYPE_LIST) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native isolated browser create requires allowedOrigins.");
        return;
      }
      std::string error;
      const std::string session_id =
          CreateAutomationSession(request->GetList("allowedOrigins"), &error);
      if (session_id.empty()) {
        SendBrowserBackendResponse(
            request_id, false, "",
            error.empty()
                ? "Kestrel could not create an isolated native browser session."
                : error);
        return;
      }
      SendBrowserBackendResponse(
          request_id, true, "\"" + json_escape(session_id) + "\"", "");
      return;
    }
    if (operation == "navigate") {
      if (request->GetType("sessionId") != VTYPE_STRING ||
          request->GetType("url") != VTYPE_STRING) {
        SendBrowserBackendResponse(request_id, false, "",
                                   "Native isolated navigate was invalid.");
        return;
      }
      std::string error;
      if (!NavigateAutomationSession(request->GetString("sessionId").ToString(),
                                     request->GetString("url").ToString(),
                                     request_id, &error)) {
        SendBrowserBackendResponse(request_id, false, "", error);
      }
      // Successful navigate answers asynchronously after load end.
      return;
    }
    if (operation == "snapshot") {
      if (request->GetType("sessionId") != VTYPE_STRING) {
        SendBrowserBackendResponse(request_id, false, "",
                                   "Native isolated snapshot was invalid.");
        return;
      }
      std::string error;
      if (!BeginAutomationSnapshot(request->GetString("sessionId").ToString(),
                                   request_id, &error)) {
        SendBrowserBackendResponse(request_id, false, "", error);
      }
      return;
    }
    if (operation == "act") {
      if (request->GetType("sessionId") != VTYPE_STRING ||
          request->GetType("action") != VTYPE_DICTIONARY) {
        SendBrowserBackendResponse(request_id, false, "",
                                   "Native isolated act was invalid.");
        return;
      }
      std::string error;
      if (!BeginAutomationAct(request->GetString("sessionId").ToString(),
                              request->GetDictionary("action"), request_id,
                              &error)) {
        SendBrowserBackendResponse(request_id, false, "", error);
      }
      return;
    }
    if (operation == "screenshot") {
      if (request->GetType("sessionId") != VTYPE_STRING) {
        SendBrowserBackendResponse(request_id, false, "",
                                   "Native isolated screenshot was invalid.");
        return;
      }
      std::string error;
      if (!BeginAutomationScreenshot(
              request->GetString("sessionId").ToString(), request_id, &error)) {
        SendBrowserBackendResponse(request_id, false, "", error);
      }
      return;
    }
    if (operation == "viewport") {
      if (request->GetType("sessionId") != VTYPE_STRING ||
          request->GetType("viewport") != VTYPE_DICTIONARY) {
        SendBrowserBackendResponse(request_id, false, "",
                                   "Native isolated viewport was invalid.");
        return;
      }
      std::string error;
      if (!BeginAutomationViewport(request->GetString("sessionId").ToString(),
                                   request->GetDictionary("viewport"),
                                   request_id, &error)) {
        SendBrowserBackendResponse(request_id, false, "", error);
      }
      return;
    }
    if (operation == "upload") {
      if (request->GetType("sessionId") != VTYPE_STRING ||
          request->GetType("selector") != VTYPE_STRING ||
          request->GetType("paths") != VTYPE_LIST) {
        SendBrowserBackendResponse(request_id, false, "",
                                   "Native isolated upload was invalid.");
        return;
      }
      std::string error;
      if (!BeginAutomationUpload(request->GetString("sessionId").ToString(),
                                 request->GetString("selector").ToString(),
                                 request->GetList("paths"), request_id,
                                 &error)) {
        SendBrowserBackendResponse(request_id, false, "", error);
      }
      return;
    }
    if (operation == "close") {
      if (request->GetType("sessionId") != VTYPE_STRING) {
        SendBrowserBackendResponse(request_id, false, "",
                                   "Native isolated close was invalid.");
        return;
      }
      // Answer the relay before tearing down the BrowserView. CloseBrowser on a
      // still-attached Alloy child can synchronously cascade into window close
      // and stop the Core relay before this response is written.
      SendBrowserBackendResponse(request_id, true, "null", "");
      std::string error;
      if (!CloseAutomationSession(request->GetString("sessionId").ToString(),
                                  &error)) {
        std::cerr << "KESTREL_NATIVE_CHROMIUM_AUTOMATION_CLOSE_FAILED error="
                  << error << std::endl;
      }
      return;
    }
    if (operation == "diagnostics") {
      if (request->GetType("sessionId") != VTYPE_STRING ||
          !automation_sessions_.count(
              request->GetString("sessionId").ToString())) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium browser session is unavailable.");
        return;
      }
      SendBrowserBackendResponse(request_id, true, "[]", "");
      return;
    }
    if (operation == "downloads") {
      if (request->GetType("sessionId") != VTYPE_STRING ||
          !automation_sessions_.count(
              request->GetString("sessionId").ToString())) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium browser session is unavailable.");
        return;
      }
      SendBrowserBackendResponse(request_id, true, "[]", "");
      return;
    }
    SendBrowserBackendResponse(
        request_id, false, "",
        "Native Chromium browser backend operation is not migrated yet: " +
            operation);
  }

  std::string CreateAutomationSession(CefRefPtr<CefListValue> allowed_origins,
                                      std::string* error) {
    if (!allowed_origins || allowed_origins->GetSize() == 0) {
      if (error) *error = "Isolated browser sessions require allowed origins.";
      return {};
    }
    if (automation_sessions_.size() >= 8) {
      if (error) *error = "Kestrel supports up to 8 isolated browser sessions.";
      return {};
    }
    if (!kestrel_window || kestrel_window->IsClosed()) {
      if (error) *error = "The native Kestrel window is unavailable.";
      return {};
    }
    if (isolated_profile_root_.empty()) {
      if (error) *error = "The isolated native browser profile is unavailable.";
      return {};
    }
    std::set<std::string> origins;
    for (size_t index = 0; index < allowed_origins->GetSize(); ++index) {
      if (allowed_origins->GetType(index) != VTYPE_STRING) continue;
      const auto safe =
          safe_user_browser_url(allowed_origins->GetString(index).ToString());
      if (!safe) continue;
      const std::string origin = http_origin_from_url(*safe);
      if (!origin.empty()) origins.insert(origin);
    }
    if (origins.empty()) {
      if (error)
        *error = "Isolated browser sessions require valid HTTP(S) origins.";
      return {};
    }
    // Every automation session gets a fresh in-memory Chromium context. A
    // hidden view alone is not isolation: sharing the user context also shares
    // account cookies, local storage, service workers and extensions.
    NativeAutomationSession session;
    session.id = "native-browser-" + native_uuid();
    session.allowed_origins = origins;
    const std::weak_ptr<bool> owner_token = native_owner_alive_;
    const std::string session_id = session.id;
    session.client = new KestrelUserBrowserClient(
        session.id,
        [this, owner_token](const std::string& id, CefRefPtr<CefBrowser> browser) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          auto found = automation_sessions_.find(id);
          if (found == automation_sessions_.end()) return;
          found->second.browser_ready = true;
          found->second.loading = false;
          EnsureAutomationDevTools(found->second, browser);
          if (!found->second.pending_navigate_url.empty() && browser &&
              browser->IsValid()) {
            const std::string pending_url = found->second.pending_navigate_url;
            found->second.pending_navigate_url.clear();
            found->second.loading = true;
            found->second.url = pending_url;
            browser->GetMainFrame()->LoadURL(pending_url);
          }
        },
        [this, owner_token](const std::string& id, bool loading, bool, bool) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          auto found = automation_sessions_.find(id);
          if (found != automation_sessions_.end()) found->second.loading = loading;
        },
        [this, owner_token](const std::string& id, const std::string& url) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          OnNativeUserBrowserAddressChanged(id, url);
        },
        [this, owner_token](const std::string& id, const std::string& title) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          OnNativeUserBrowserTitleChanged(id, title);
        },
        [this, owner_token](const std::string& id, const std::string& url) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          OnNativeUserBrowserLoadEnd(id, url);
        },
        [this, owner_token](const std::string& id) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive) return;
          OnNativeUserBrowserNavigationBlocked(id);
        },
        [this, owner_token](const std::string& id, int) {
          if (!owner_token.lock()) return;
          auto found = automation_sessions_.find(id);
          if (found == automation_sessions_.end()) return;
          found->second.closing = true;
          found->second.devtools_registration = nullptr;
          found->second.view = nullptr;
          found->second.client = nullptr;
          found->second.context = nullptr;
          if (!found->second.pending_navigate_request_id.empty()) {
            SendBrowserBackendResponse(
                found->second.pending_navigate_request_id, false, "",
                "Native Chromium browser session closed.");
            found->second.pending_navigate_request_id.clear();
            found->second.pending_navigate_target_url.clear();
          }
          if (!found->second.pending_snapshot_request_id.empty()) {
            SendBrowserBackendResponse(
                found->second.pending_snapshot_request_id, false, "",
                "Native Chromium browser session closed.");
            found->second.pending_snapshot_request_id.clear();
          }
          if (!found->second.pending_act_request_id.empty()) {
            SendBrowserBackendResponse(
                found->second.pending_act_request_id, false, "",
                "Native Chromium browser session closed.");
            found->second.pending_act_request_id.clear();
          }
          if (!found->second.pending_screenshot_request_id.empty()) {
            SendBrowserBackendResponse(
                found->second.pending_screenshot_request_id, false, "",
                "Native Chromium browser session closed.");
            found->second.pending_screenshot_request_id.clear();
          }
          if (!found->second.pending_viewport_request_id.empty()) {
            SendBrowserBackendResponse(
                found->second.pending_viewport_request_id, false, "",
                "Native Chromium browser session closed.");
            found->second.pending_viewport_request_id.clear();
          }
          if (!found->second.pending_upload_request_id.empty()) {
            SendBrowserBackendResponse(
                found->second.pending_upload_request_id, false, "",
                "Native Chromium browser session closed.");
            found->second.pending_upload_request_id.clear();
            found->second.pending_upload_selector.clear();
            found->second.pending_upload_paths.clear();
          }
          automation_sessions_.erase(found);
        },
        [](const std::string&, const std::string&) {},
        [](const std::string&) { return std::string(); },
        [](const std::string&, uint32_t, const std::string&, const std::string&,
           const std::string&, int64_t, int64_t, const std::string&,
           CefRefPtr<CefDownloadItemCallback>) {},
        true, origins);
    // Register the owner before requesting asynchronous context initialization.
    automation_sessions_.emplace(session_id, std::move(session));
    auto stored = automation_sessions_.find(session_id);
    if (stored == automation_sessions_.end()) {
      if (error) *error = "Kestrel could not register the isolated session.";
      return {};
    }
    CefRequestContextSettings settings;
    stored->second.context_handler = new KestrelUserBrowserContextHandler(
        [this, owner_token, session_id](CefRefPtr<CefRequestContext> context) {
          const std::shared_ptr<bool> alive = owner_token.lock();
          if (!alive || !*alive || closing_) return;
          auto found = automation_sessions_.find(session_id);
          if (found == automation_sessions_.end() || found->second.closing) return;
          if (!context || !context->GetCachePath().empty() ||
              context->IsSharingWith(CefRequestContext::GetGlobalContext()) ||
              (user_browser_context_ && context->IsSharingWith(user_browser_context_))) {
            FailAutomationContext(session_id, "Isolated Chromium storage is unavailable.");
            return;
          }
          for (const auto& [other_id, other] : automation_sessions_) {
            if (other_id != session_id && other.context &&
                context->IsSharingWith(other.context)) {
              FailAutomationContext(session_id, "Isolated Chromium storage is unavailable.");
              return;
            }
          }
          found->second.context = context;
          found->second.context_ready = true;
          std::string error;
          if (!AttachAutomationBrowserView(found->second, &error)) {
            FailAutomationContext(session_id, error);
          }
        });
    stored->second.context = CefRequestContext::CreateContext(
        settings, stored->second.context_handler);
    if (!stored->second.context) {
      automation_sessions_.erase(stored);
      if (error) *error = "Kestrel could not create isolated Chromium storage.";
      return {};
    }
    std::cout << "KESTREL_NATIVE_CHROMIUM_AUTOMATION_SESSION_CREATED id="
              << session_id << std::endl;
    return session_id;
  }

  void FailAutomationContext(const std::string& session_id, const std::string& error) {
    auto found = automation_sessions_.find(session_id);
    if (found == automation_sessions_.end()) return;
    if (!found->second.pending_navigate_request_id.empty()) {
      SendBrowserBackendResponse(found->second.pending_navigate_request_id, false, "", error);
    }
    automation_sessions_.erase(found);
  }

  bool AttachAutomationBrowserView(NativeAutomationSession& session,
                                   std::string* error) {
    if (session.view) return true;
    if (!session.context_ready || !session.context || !session.client) {
      if (error) *error = "The isolated automation profile is unavailable.";
      return false;
    }
    if (!kestrel_window || kestrel_window->IsClosed()) {
      if (error) *error = "The native Kestrel window is unavailable.";
      return false;
    }
    CefBrowserSettings browser_settings;
    session.view = CefBrowserView::CreateBrowserView(
        session.client, "about:blank", browser_settings, nullptr,
        session.context, new KestrelAlloyBrowserViewDelegate());
    if (!session.view) {
      if (error) *error = "Kestrel could not create the isolated browser view.";
      return false;
    }
    // Keep the isolated view hidden, but give the compositor a real viewport so
    // Page.captureScreenshot and layout-based automation stay usable.
    session.view->SetBounds(CefRect(0, 0, 1280, 720));
    session.view->SetVisible(false);
    kestrel_window->AddChildView(session.view);
    return true;
  }

  bool NavigateAutomationSession(const std::string& session_id,
                                 const std::string& url,
                                 const std::string& request_id,
                                 std::string* error) {
    auto found = automation_sessions_.find(session_id);
    if (found == automation_sessions_.end() || found->second.closing) {
      if (error) *error = "Native Chromium browser session is unavailable.";
      return false;
    }
    const auto safe = safe_user_browser_url(url);
    if (!safe) {
      if (error)
        *error = "Native Chromium browser navigation is outside the origin allowlist.";
      return false;
    }
    if (found->second.allowed_origins.count(http_origin_from_url(*safe)) == 0) {
      if (error)
        *error = "Native Chromium browser navigation is outside the origin allowlist.";
      return false;
    }
    if (!found->second.pending_navigate_request_id.empty()) {
      if (error) *error = "Native Chromium browser session is already navigating.";
      return false;
    }
    found->second.pending_navigate_request_id = request_id;
    found->second.pending_navigate_target_url = *safe;
    found->second.element_refs.clear();
    found->second.loading = true;
    found->second.url = *safe;
    CefRefPtr<CefBrowser> browser =
        found->second.view ? found->second.view->GetBrowser() : nullptr;
    if (!browser || !browser->IsValid() || !found->second.browser_ready) {
      found->second.pending_navigate_url = *safe;
      return true;
    }
    browser->GetMainFrame()->LoadURL(*safe);
    return true;
  }

  void EnsureAutomationDevTools(NativeAutomationSession& session,
                                CefRefPtr<CefBrowser> browser) {
    if (!browser || !browser->IsValid() || session.devtools_registration) return;
    const std::weak_ptr<bool> owner_token = native_owner_alive_;
    const std::string session_id = session.id;
    CefRefPtr<KestrelAutomationDevToolsObserver> observer =
        new KestrelAutomationDevToolsObserver(
            [this, owner_token, session_id](int message_id, bool success,
                                           std::string result_json) {
              const std::shared_ptr<bool> alive = owner_token.lock();
              if (!alive || !*alive) return;
              OnAutomationDevToolsResult(session_id, message_id, success,
                                         std::move(result_json));
            },
            [this, owner_token, session_id]() {
              const std::shared_ptr<bool> alive = owner_token.lock();
              if (!alive || !*alive) return;
              auto found = automation_sessions_.find(session_id);
              if (found != automation_sessions_.end()) {
                found->second.devtools_attached = true;
              }
            });
    session.devtools_registration =
        browser->GetHost()->AddDevToolsMessageObserver(observer);
  }

  bool CallAutomationDevToolsMethod(NativeAutomationSession& session,
                                    const std::string& method,
                                    CefRefPtr<CefDictionaryValue> params,
                                    const std::string& kind,
                                    std::string* error) {
    CefRefPtr<CefBrowser> browser =
        session.view ? session.view->GetBrowser() : nullptr;
    if (!browser || !browser->IsValid()) {
      if (error) *error = "Native Chromium browser session is unavailable.";
      return false;
    }
    EnsureAutomationDevTools(session, browser);
    const int message_id = browser->GetHost()->ExecuteDevToolsMethod(
        0, method, params ? params : CefDictionaryValue::Create());
    if (message_id <= 0) {
      if (error)
        *error = "Kestrel could not call DevTools in the isolated browser.";
      return false;
    }
    session.pending_devtools_kinds[message_id] = kind;
    return true;
  }

  bool EvaluateAutomationScript(NativeAutomationSession& session,
                                const std::string& expression,
                                const std::string& kind,
                                std::string* error) {
    CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
    params->SetString("expression", expression);
    params->SetBool("returnByValue", true);
    params->SetBool("awaitPromise", false);
    return CallAutomationDevToolsMethod(session, "Runtime.evaluate", params,
                                        kind, error);
  }

  bool CaptureAutomationScreenshot(NativeAutomationSession& session,
                                   std::string* error) {
    // Hidden Alloy views often never produce a compositor surface. Briefly show
    // the session (still behind the shell) so Page.captureScreenshot can paint.
    if (session.view) {
      session.view->SetBounds(CefRect(0, 0, session.viewport_width,
                                      session.viewport_height));
      session.view->SetVisible(true);
    }
    CefRefPtr<CefDictionaryValue> enable_params = CefDictionaryValue::Create();
    if (!CallAutomationDevToolsMethod(session, "Page.enable", enable_params,
                                      "screenshot-enable", error)) {
      if (session.view) session.view->SetVisible(false);
      return false;
    }
    return true;
  }

  bool CaptureAutomationScreenshotFrame(NativeAutomationSession& session,
                                        std::string* error) {
    CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
    params->SetString("format", "png");
    params->SetBool("fromSurface", true);
    params->SetBool("captureBeyondViewport", false);
    if (!CallAutomationDevToolsMethod(session, "Page.captureScreenshot", params,
                                      "screenshot", error)) {
      if (session.view) session.view->SetVisible(false);
      return false;
    }
    return true;
  }

  bool AutomationSessionBusy(const NativeAutomationSession& session) const {
    return !session.pending_snapshot_request_id.empty() ||
           !session.pending_act_request_id.empty() ||
           !session.pending_screenshot_request_id.empty() ||
           !session.pending_viewport_request_id.empty() ||
           !session.pending_upload_request_id.empty();
  }

  void FailAutomationUpload(NativeAutomationSession& session,
                            const std::string& error) {
    const std::string request_id = session.pending_upload_request_id;
    session.pending_upload_request_id.clear();
    session.pending_upload_selector.clear();
    session.pending_upload_paths.clear();
    if (!request_id.empty()) {
      SendBrowserBackendResponse(request_id, false, "", error);
    }
  }

  bool ContinueAutomationUploadQuery(NativeAutomationSession& session,
                                     int root_node_id, std::string* error) {
    if (root_node_id <= 0) {
      if (error) *error = "Browser upload document root was invalid.";
      return false;
    }
    CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
    params->SetInt("nodeId", root_node_id);
    params->SetString("selector", session.pending_upload_selector);
    return CallAutomationDevToolsMethod(session, "DOM.querySelector", params,
                                        "upload-query", error);
  }

  bool ContinueAutomationUploadSet(NativeAutomationSession& session,
                                   int node_id, std::string* error) {
    if (node_id <= 0) {
      if (error) *error = "Browser upload target was not found.";
      return false;
    }
    CefRefPtr<CefListValue> files = CefListValue::Create();
    for (size_t index = 0; index < session.pending_upload_paths.size();
         ++index) {
      files->SetString(index, session.pending_upload_paths[index]);
    }
    CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
    params->SetInt("nodeId", node_id);
    params->SetList("files", files);
    return CallAutomationDevToolsMethod(session, "DOM.setFileInputFiles",
                                        params, "upload-set", error);
  }

  void OnAutomationDevToolsResult(const std::string& session_id,
                                  int message_id,
                                  bool success,
                                  std::string result_json) {
    auto found = automation_sessions_.find(session_id);
    if (found == automation_sessions_.end()) return;
    const auto kind_it = found->second.pending_devtools_kinds.find(message_id);
    if (kind_it == found->second.pending_devtools_kinds.end()) return;
    const std::string kind = kind_it->second;
    found->second.pending_devtools_kinds.erase(kind_it);

    if (kind == "viewport") {
      const std::string request_id = found->second.pending_viewport_request_id;
      found->second.pending_viewport_request_id.clear();
      if (request_id.empty()) return;
      if (!success) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium browser viewport update failed.");
        return;
      }
      std::cout << "KESTREL_NATIVE_CHROMIUM_AUTOMATION_VIEWPORT_OK id="
                << session_id << " width=" << found->second.viewport_width
                << " height=" << found->second.viewport_height << std::endl;
      SendBrowserBackendResponse(request_id, true, "null", "");
      return;
    }

    if (kind == "upload-document") {
      if (found->second.pending_upload_request_id.empty()) return;
      if (!success) {
        FailAutomationUpload(found->second,
                             "Native Chromium browser upload could not read the "
                             "document.");
        return;
      }
      int root_node_id = 0;
      CefRefPtr<CefValue> parsed = CefParseJSON(result_json, JSON_PARSER_RFC);
      if (parsed && parsed->GetType() == VTYPE_DICTIONARY) {
        CefRefPtr<CefDictionaryValue> root = parsed->GetDictionary();
        if (root->GetType("root") == VTYPE_DICTIONARY) {
          CefRefPtr<CefDictionaryValue> document = root->GetDictionary("root");
          if (document->GetType("nodeId") == VTYPE_INT) {
            root_node_id = document->GetInt("nodeId");
          } else if (document->GetType("nodeId") == VTYPE_DOUBLE) {
            root_node_id = static_cast<int>(document->GetDouble("nodeId"));
          }
        }
      }
      std::string error;
      if (!ContinueAutomationUploadQuery(found->second, root_node_id, &error)) {
        FailAutomationUpload(
            found->second,
            error.empty() ? "Browser upload target was not found." : error);
      }
      return;
    }

    if (kind == "upload-query") {
      if (found->second.pending_upload_request_id.empty()) return;
      if (!success) {
        FailAutomationUpload(found->second,
                             "Browser upload target was not found.");
        return;
      }
      int node_id = 0;
      CefRefPtr<CefValue> parsed = CefParseJSON(result_json, JSON_PARSER_RFC);
      if (parsed && parsed->GetType() == VTYPE_DICTIONARY) {
        CefRefPtr<CefDictionaryValue> root = parsed->GetDictionary();
        if (root->GetType("nodeId") == VTYPE_INT) {
          node_id = root->GetInt("nodeId");
        } else if (root->GetType("nodeId") == VTYPE_DOUBLE) {
          node_id = static_cast<int>(root->GetDouble("nodeId"));
        }
      }
      std::string error;
      if (!ContinueAutomationUploadSet(found->second, node_id, &error)) {
        FailAutomationUpload(
            found->second,
            error.empty() ? "Browser upload target was not found." : error);
      }
      return;
    }

    if (kind == "upload-set") {
      const std::string request_id = found->second.pending_upload_request_id;
      found->second.pending_upload_request_id.clear();
      found->second.pending_upload_selector.clear();
      found->second.pending_upload_paths.clear();
      if (request_id.empty()) return;
      if (!success) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium browser upload failed.");
        return;
      }
      std::cout << "KESTREL_NATIVE_CHROMIUM_AUTOMATION_UPLOAD_OK id="
                << session_id << std::endl;
      SendBrowserBackendResponse(request_id, true, "null", "");
      return;
    }

    if (kind == "screenshot-enable") {
      const std::string request_id = found->second.pending_screenshot_request_id;
      if (request_id.empty()) return;
      if (!success) {
        if (found->second.view) found->second.view->SetVisible(false);
        found->second.pending_screenshot_request_id.clear();
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium browser screenshot could not enable Page domain.");
        return;
      }
      std::string error;
      if (!CaptureAutomationScreenshotFrame(found->second, &error)) {
        if (found->second.view) found->second.view->SetVisible(false);
        found->second.pending_screenshot_request_id.clear();
        SendBrowserBackendResponse(
            request_id, false, "",
            error.empty() ? "Native Chromium browser screenshot failed."
                          : error);
      }
      return;
    }

    if (kind == "screenshot") {
      const std::string request_id = found->second.pending_screenshot_request_id;
      found->second.pending_screenshot_request_id.clear();
      if (found->second.view) found->second.view->SetVisible(false);
      if (request_id.empty()) return;
      if (!success) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium browser screenshot failed.");
        return;
      }
      CefRefPtr<CefValue> parsed = CefParseJSON(result_json, JSON_PARSER_RFC);
      if (!parsed || parsed->GetType() != VTYPE_DICTIONARY ||
          parsed->GetDictionary()->GetType("data") != VTYPE_STRING) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium browser screenshot was invalid.");
        return;
      }
      const std::string png_b64 =
          parsed->GetDictionary()->GetString("data").ToString();
      std::vector<uint8_t> png = base64_decode_bytes(png_b64);
      int width = 0;
      int height = 0;
      std::vector<uint8_t> rgba;
      if (png.size() < 8 || png[0] != 0x89 || png[1] != 'P' || png[2] != 'N' ||
          png[3] != 'G' || !decode_png_to_rgba(png, &width, &height, &rgba) ||
          width <= 0 || height <= 0 ||
          static_cast<size_t>(width) * static_cast<size_t>(height) * 4 !=
              rgba.size() ||
          png.size() > 10'000'000) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium browser screenshot frame was invalid.");
        return;
      }
      std::cout << "KESTREL_NATIVE_CHROMIUM_AUTOMATION_SCREENSHOT_OK id="
                << session_id << " width=" << width << " height=" << height
                << std::endl;
      SendBrowserBackendResponse(
          request_id, true,
          encode_screenshot_frame_json(width, height, rgba, png), "");
      return;
    }

    std::string value_json;
    bool evaluate_ok = success;
    if (success) {
      CefRefPtr<CefValue> parsed =
          CefParseJSON(result_json, JSON_PARSER_RFC);
      if (parsed && parsed->GetType() == VTYPE_DICTIONARY) {
        CefRefPtr<CefDictionaryValue> root = parsed->GetDictionary();
        if (root->HasKey("exceptionDetails")) {
          evaluate_ok = false;
        } else {
          CefRefPtr<CefValue> result_value = root->GetValue("result");
          if (result_value && result_value->GetType() == VTYPE_DICTIONARY) {
            CefRefPtr<CefDictionaryValue> result = result_value->GetDictionary();
            if (result->GetType("value") == VTYPE_STRING) {
              value_json = result->GetString("value").ToString();
            } else if (result->HasKey("value")) {
              value_json =
                  CefWriteJSON(result->GetValue("value"), JSON_WRITER_DEFAULT)
                      .ToString();
            }
          }
        }
      } else {
        evaluate_ok = false;
      }
    }
    success = evaluate_ok;

    if (kind == "screenshot-guard") {
      const std::string request_id = found->second.pending_screenshot_request_id;
      if (request_id.empty()) return;
      if (!success || value_json.empty()) {
        found->second.pending_screenshot_request_id.clear();
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium browser screenshot guard failed.");
        return;
      }
      CefRefPtr<CefValue> payload = CefParseJSON(value_json, JSON_PARSER_RFC);
      if (payload && payload->GetType() == VTYPE_DICTIONARY &&
          payload->GetDictionary()->GetBool("sensitive")) {
        found->second.pending_screenshot_request_id.clear();
        SendBrowserBackendResponse(
            request_id, false, "",
            "Kestrel does not share browser screenshots from pages with "
            "sensitive input fields.");
        return;
      }
      std::string error;
      if (!CaptureAutomationScreenshot(found->second, &error)) {
        found->second.pending_screenshot_request_id.clear();
        SendBrowserBackendResponse(
            request_id, false, "",
            error.empty() ? "Native Chromium browser screenshot failed."
                          : error);
      }
      return;
    }

    if (kind == "snapshot") {
      const std::string request_id = found->second.pending_snapshot_request_id;
      found->second.pending_snapshot_request_id.clear();
      if (request_id.empty()) return;
      if (!success || value_json.empty()) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium browser snapshot failed.");
        return;
      }
      CefRefPtr<CefValue> payload = CefParseJSON(value_json, JSON_PARSER_RFC);
      if (!payload || payload->GetType() != VTYPE_DICTIONARY) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium browser snapshot was invalid.");
        return;
      }
      CefRefPtr<CefDictionaryValue> body = payload->GetDictionary();
      found->second.element_refs.clear();
      if (body->GetType("interactive") == VTYPE_LIST) {
        CefRefPtr<CefListValue> interactive = body->GetList("interactive");
        for (size_t index = 0; index < interactive->GetSize(); ++index) {
          if (interactive->GetType(index) != VTYPE_DICTIONARY) continue;
          CefRefPtr<CefDictionaryValue> item = interactive->GetDictionary(index);
          if (item->GetType("ref") != VTYPE_STRING) continue;
          NativeAutomationElementRef entry;
          entry.role = item->GetType("role") == VTYPE_STRING
                           ? item->GetString("role").ToString()
                           : "";
          entry.tag = item->GetType("tag") == VTYPE_STRING
                          ? item->GetString("tag").ToString()
                          : "";
          entry.input_type = item->GetType("inputType") == VTYPE_STRING
                                 ? item->GetString("inputType").ToString()
                                 : "";
          found->second.element_refs[item->GetString("ref").ToString()] = entry;
          // Wire-facing interactive entries omit host-only tag metadata.
          item->Remove("tag");
          item->Remove("inputType");
        }
      }
      CefRefPtr<CefDictionaryValue> response = CefDictionaryValue::Create();
      response->SetString("url", found->second.url);
      response->SetString("title", found->second.title);
      if (body->HasKey("accessibilityTree")) {
        response->SetValue("accessibilityTree",
                           body->GetValue("accessibilityTree"));
      }
      if (body->HasKey("interactive")) {
        response->SetValue("interactive", body->GetValue("interactive"));
      }
      response->SetBool("truncated", body->GetBool("truncated"));
      CefRefPtr<CefValue> root = CefValue::Create();
      root->SetDictionary(response);
      SendBrowserBackendResponse(
          request_id, true,
          CefWriteJSON(root, JSON_WRITER_DEFAULT).ToString(), "");
      return;
    }

    if (kind == "act") {
      const std::string request_id = found->second.pending_act_request_id;
      found->second.pending_act_request_id.clear();
      if (request_id.empty()) return;
      if (!success) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium browser action failed.");
        return;
      }
      bool ok = false;
      if (!value_json.empty()) {
        CefRefPtr<CefValue> payload = CefParseJSON(value_json, JSON_PARSER_RFC);
        if (payload && payload->GetType() == VTYPE_DICTIONARY) {
          ok = payload->GetDictionary()->GetBool("ok");
        }
      }
      if (!ok) {
        SendBrowserBackendResponse(
            request_id, false, "",
            "Native Chromium browser action was refused or the target changed.");
        return;
      }
      std::cout << "KESTREL_NATIVE_CHROMIUM_AUTOMATION_ACT_OK id=" << session_id
                << std::endl;
      SendBrowserBackendResponse(request_id, true, "null", "");
    }
  }

  bool BeginAutomationSnapshot(const std::string& session_id,
                               const std::string& request_id,
                               std::string* error) {
    auto found = automation_sessions_.find(session_id);
    if (found == automation_sessions_.end() || found->second.closing) {
      if (error) *error = "Native Chromium browser session is unavailable.";
      return false;
    }
    if (AutomationSessionBusy(found->second)) {
      if (error) *error = "Native Chromium browser session is busy.";
      return false;
    }
    found->second.pending_snapshot_request_id = request_id;
    if (!EvaluateAutomationScript(found->second, kAutomationSnapshotScript,
                                  "snapshot", error)) {
      found->second.pending_snapshot_request_id.clear();
      return false;
    }
    return true;
  }

  bool BeginAutomationScreenshot(const std::string& session_id,
                                 const std::string& request_id,
                                 std::string* error) {
    auto found = automation_sessions_.find(session_id);
    if (found == automation_sessions_.end() || found->second.closing) {
      if (error) *error = "Native Chromium browser session is unavailable.";
      return false;
    }
    if (AutomationSessionBusy(found->second)) {
      if (error) *error = "Native Chromium browser session is busy.";
      return false;
    }
    found->second.pending_screenshot_request_id = request_id;
    if (!EvaluateAutomationScript(found->second,
                                  kAutomationScreenshotGuardScript,
                                  "screenshot-guard", error)) {
      found->second.pending_screenshot_request_id.clear();
      return false;
    }
    return true;
  }

  bool BeginAutomationViewport(const std::string& session_id,
                               CefRefPtr<CefDictionaryValue> viewport,
                               const std::string& request_id,
                               std::string* error) {
    auto found = automation_sessions_.find(session_id);
    if (found == automation_sessions_.end() || found->second.closing) {
      if (error) *error = "Native Chromium browser session is unavailable.";
      return false;
    }
    if (!viewport || viewport->GetType("name") != VTYPE_STRING) {
      if (error) *error = "Native isolated viewport was invalid.";
      return false;
    }
    const auto read_dimension = [&](const char* key, int* out) -> bool {
      if (viewport->GetType(key) == VTYPE_INT) {
        *out = viewport->GetInt(key);
        return true;
      }
      if (viewport->GetType(key) == VTYPE_DOUBLE) {
        *out = static_cast<int>(viewport->GetDouble(key));
        return true;
      }
      return false;
    };
    int width = 0;
    int height = 0;
    if (!read_dimension("width", &width) || !read_dimension("height", &height)) {
      if (error) *error = "Native isolated viewport was invalid.";
      return false;
    }
    if (width < 240 || width > 3840 || height < 240 || height > 2160) {
      if (error) *error = "Native isolated viewport size is out of range.";
      return false;
    }
    double device_scale = 1.0;
    if (viewport->HasKey("deviceScaleFactor")) {
      if (viewport->GetType("deviceScaleFactor") != VTYPE_DOUBLE &&
          viewport->GetType("deviceScaleFactor") != VTYPE_INT) {
        if (error) *error = "Native isolated viewport was invalid.";
        return false;
      }
      device_scale = viewport->GetType("deviceScaleFactor") == VTYPE_DOUBLE
                         ? viewport->GetDouble("deviceScaleFactor")
                         : static_cast<double>(viewport->GetInt("deviceScaleFactor"));
      if (device_scale < 0.5 || device_scale > 4.0) {
        if (error) *error = "Native isolated viewport scale is out of range.";
        return false;
      }
    }
    if (AutomationSessionBusy(found->second)) {
      if (error) *error = "Native Chromium browser session is busy.";
      return false;
    }
    found->second.viewport_width = width;
    found->second.viewport_height = height;
    found->second.viewport_device_scale_factor = device_scale;
    if (found->second.view) {
      found->second.view->SetBounds(CefRect(0, 0, width, height));
    }
    found->second.pending_viewport_request_id = request_id;
    CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
    params->SetInt("width", width);
    params->SetInt("height", height);
    params->SetDouble("deviceScaleFactor", device_scale);
    params->SetBool("mobile", width < 768);
    if (!CallAutomationDevToolsMethod(found->second,
                                      "Emulation.setDeviceMetricsOverride",
                                      params, "viewport", error)) {
      found->second.pending_viewport_request_id.clear();
      return false;
    }
    return true;
  }

  bool BeginAutomationUpload(const std::string& session_id,
                             const std::string& selector,
                             CefRefPtr<CefListValue> paths,
                             const std::string& request_id,
                             std::string* error) {
    auto found = automation_sessions_.find(session_id);
    if (found == automation_sessions_.end() || found->second.closing) {
      if (error) *error = "Native Chromium browser session is unavailable.";
      return false;
    }
    if (selector.empty() || selector.size() > 2000 ||
        selector.find('\0') != std::string::npos) {
      if (error) *error = "Native isolated upload selector was invalid.";
      return false;
    }
    if (!paths || paths->GetSize() == 0 || paths->GetSize() > 20) {
      if (error) *error = "Native isolated upload paths were invalid.";
      return false;
    }
    std::vector<std::string> resolved_paths;
    resolved_paths.reserve(paths->GetSize());
    for (size_t index = 0; index < paths->GetSize(); ++index) {
      if (paths->GetType(index) != VTYPE_STRING) {
        if (error) *error = "Native isolated upload paths were invalid.";
        return false;
      }
      const std::string path = paths->GetString(index).ToString();
      if (path.empty() || path.size() > 4096 || path.front() != '/' ||
          path.find('\0') != std::string::npos) {
        if (error) *error = "Native isolated upload paths were invalid.";
        return false;
      }
      BOOL is_directory = NO;
      if (![[NSFileManager defaultManager] fileExistsAtPath:@(path.c_str())
                                               isDirectory:&is_directory] ||
          is_directory) {
        if (error) *error = "Native isolated upload file was not found.";
        return false;
      }
      resolved_paths.push_back(path);
    }
    if (AutomationSessionBusy(found->second)) {
      if (error) *error = "Native Chromium browser session is busy.";
      return false;
    }
    found->second.pending_upload_request_id = request_id;
    found->second.pending_upload_selector = selector;
    found->second.pending_upload_paths = std::move(resolved_paths);
    CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
    params->SetInt("depth", 0);
    if (!CallAutomationDevToolsMethod(found->second, "DOM.getDocument", params,
                                      "upload-document", error)) {
      found->second.pending_upload_request_id.clear();
      found->second.pending_upload_selector.clear();
      found->second.pending_upload_paths.clear();
      return false;
    }
    return true;
  }

  bool BeginAutomationAct(const std::string& session_id,
                          CefRefPtr<CefDictionaryValue> action,
                          const std::string& request_id,
                          std::string* error) {
    auto found = automation_sessions_.find(session_id);
    if (found == automation_sessions_.end() || found->second.closing) {
      if (error) *error = "Native Chromium browser session is unavailable.";
      return false;
    }
    if (!action || action->GetType("type") != VTYPE_STRING) {
      if (error) *error = "Native isolated act was invalid.";
      return false;
    }
    if (AutomationSessionBusy(found->second)) {
      if (error) *error = "Native Chromium browser session is busy.";
      return false;
    }
    const std::string type = action->GetString("type").ToString();
    std::string expression;
    if (type == "click" || type == "type" || type == "select") {
      if (action->GetType("target") != VTYPE_STRING) {
        if (error) *error = "Native isolated act target was invalid.";
        return false;
      }
      const std::string target = action->GetString("target").ToString();
      if (target.size() > 2000 || target.find('"') != std::string::npos ||
          target.find('\\') != std::string::npos) {
        if (error) *error = "Native isolated act target was invalid.";
        return false;
      }
      const auto ref = found->second.element_refs.find(target);
      if (ref == found->second.element_refs.end()) {
        if (error)
          *error = "Browser target ref is stale. Take a new snapshot.";
        return false;
      }
      if (type == "click") {
        if (ref->second.tag != "BUTTON" && ref->second.tag != "A") {
          if (error) *error = "Only inspected buttons and links can be clicked.";
          return false;
        }
        expression =
            std::string("(() => { const el = document.querySelector('[data-"
                        "kestrel-ref=\"") +
            target +
            "\"]'); if (!el || !el.isConnected) throw new Error('stale'); "
            "if (el.tagName !== 'BUTTON' && el.tagName !== 'A') throw new "
            "Error('role'); el.click(); return JSON.stringify({ok:true}); })()";
      } else if (type == "type") {
        if (action->GetType("text") != VTYPE_STRING) {
          if (error) *error = "Native isolated type text was invalid.";
          return false;
        }
        if (ref->second.input_type == "password" ||
            ref->second.role != "textbox") {
          if (error)
            *error = "This target does not support typing.";
          return false;
        }
        const std::string text = action->GetString("text").ToString();
        if (text.size() > 20000) {
          if (error) *error = "Native isolated type text was too long.";
          return false;
        }
        const std::string text_json = json_string_literal(text);
        expression =
            std::string("(() => { const el = document.querySelector('[data-"
                        "kestrel-ref=\"") +
            target +
            "\"]'); if (!el || !el.isConnected) throw new Error('stale'); "
            "if (el.tagName !== 'INPUT' && el.tagName !== 'TEXTAREA') throw new "
            "Error('role'); if ((el.getAttribute('type')||'').toLowerCase()==="
            "'password') throw new Error('sensitive'); "
            "const proto = el.tagName === 'TEXTAREA' ? "
            "HTMLTextAreaElement.prototype : HTMLInputElement.prototype; "
            "const setter = Object.getOwnPropertyDescriptor(proto,'value').set; "
            "setter.call(el, " +
            text_json +
            "); el.dispatchEvent(new Event('input',{bubbles:true})); "
            "el.dispatchEvent(new Event('change',{bubbles:true})); "
            "return JSON.stringify({ok: el.value === " +
            text_json + "}); })()";
      } else {
        if (action->GetType("value") != VTYPE_STRING ||
            ref->second.tag != "SELECT") {
          if (error) *error = "Native isolated select was invalid.";
          return false;
        }
        const std::string value = action->GetString("value").ToString();
        if (value.size() > 2000) {
          if (error) *error = "Native isolated select value was too long.";
          return false;
        }
        const std::string value_json = json_string_literal(value);
        expression =
            std::string("(() => { const el = document.querySelector('[data-"
                        "kestrel-ref=\"") +
            target +
            "\"]'); if (!(el instanceof HTMLSelectElement)) throw new "
            "Error('stale'); el.value = " +
            value_json +
            "; el.dispatchEvent(new Event('input',{bubbles:true})); "
            "el.dispatchEvent(new Event('change',{bubbles:true})); "
            "return JSON.stringify({ok: el.value === " +
            value_json + "}); })()";
      }
    } else if (type == "key") {
      if (action->GetType("key") != VTYPE_STRING) {
        if (error) *error = "Native isolated key was invalid.";
        return false;
      }
      const std::string key = action->GetString("key").ToString();
      if (key.size() > 20 || key.find('"') != std::string::npos) {
        if (error) *error = "Native isolated key was invalid.";
        return false;
      }
      expression =
          std::string("(() => { const key = \"") + key +
          "\"; const el = document.activeElement || document.body; "
          "el.dispatchEvent(new KeyboardEvent('keydown',{key,bubbles:true})); "
          "el.dispatchEvent(new KeyboardEvent('keyup',{key,bubbles:true})); "
          "return JSON.stringify({ok:true}); })()";
    } else if (type == "scroll") {
      const int x = action->GetType("x") == VTYPE_INT ? action->GetInt("x")
                    : action->GetType("x") == VTYPE_DOUBLE
                        ? static_cast<int>(action->GetDouble("x"))
                        : 0;
      const int y = action->GetType("y") == VTYPE_INT ? action->GetInt("y")
                    : action->GetType("y") == VTYPE_DOUBLE
                        ? static_cast<int>(action->GetDouble("y"))
                        : 0;
      expression = "(() => { window.scrollBy(" + std::to_string(x) + ", " +
                   std::to_string(y) +
                   "); return JSON.stringify({ok:true}); })()";
    } else {
      if (error) *error = "Native isolated act type is unsupported.";
      return false;
    }

    found->second.pending_act_request_id = request_id;
    if (!EvaluateAutomationScript(found->second, expression, "act", error)) {
      found->second.pending_act_request_id.clear();
      return false;
    }
    return true;
  }

  bool CloseAutomationSession(const std::string& session_id, std::string* error) {
    auto found = automation_sessions_.find(session_id);
    if (found == automation_sessions_.end()) {
      if (error) *error = "Native Chromium browser session is unavailable.";
      return false;
    }
    std::cout << "KESTREL_NATIVE_CHROMIUM_AUTOMATION_CLOSE id=" << session_id
              << std::endl;
    found->second.closing = true;
    if (found->second.view) {
      found->second.view->SetVisible(false);
      // Detach before CloseBrowser so Alloy does not treat the child teardown
      // as a top-level window close (same ordering as CloseUserBrowserView).
      if (kestrel_window && !kestrel_window->IsClosed()) {
        kestrel_window->RemoveChildView(found->second.view);
      }
    }
    CefRefPtr<CefBrowser> browser =
        found->second.view ? found->second.view->GetBrowser() : nullptr;
    if (browser && browser->IsValid()) {
      browser->GetHost()->CloseBrowser(true);
    } else {
      found->second.view = nullptr;
      found->second.client = nullptr;
      found->second.context = nullptr;
      automation_sessions_.erase(found);
    }
    return true;
  }

  void StartEphemeralCore(NSString* isolated_profile_root) {
    if (!isolated_profile_root) return;
    KestrelClient* const relay_client = this;
    const std::weak_ptr<bool> owner_token = native_owner_alive_;
    NSMutableDictionary<NSString*, NSString*>* environment =
        [NSMutableDictionary dictionary];
    if (live_extension_control) {
      environment[@"KESTREL_NATIVE_LIVE_EXTENSIONS"] = @"1";
      environment[@"KESTREL_NATIVE_CHROMIUM_VERSION"] = [NSString stringWithFormat:@"%d.%d.%d.%d",
          CHROME_VERSION_MAJOR, CHROME_VERSION_MINOR, CHROME_VERSION_BUILD, CHROME_VERSION_PATCH];
    }
    if (smoke_browser_backend) {
      environment[@"KESTREL_SMOKE_BROWSER_BACKEND"] = @"1";
      if (smoke_browser_backend_url) {
        environment[@"KESTREL_SMOKE_BROWSER_BACKEND_URL"] =
            [NSString stringWithUTF8String:smoke_browser_backend_url->c_str()];
      }
    }
    if (smoke_isolated_automation) {
      environment[@"KESTREL_SMOKE_ISOLATED_AUTOMATION"] = @"1";
      if (smoke_isolated_automation_url) {
        environment[@"KESTREL_SMOKE_ISOLATED_AUTOMATION_URL"] = [NSString
            stringWithUTF8String:smoke_isolated_automation_url->c_str()];
      }
      if (smoke_isolated_upload_path) {
        environment[@"KESTREL_SMOKE_UPLOAD_PATH"] = [NSString
            stringWithUTF8String:smoke_isolated_upload_path->c_str()];
      }
    }
    core_relay_ = [[KestrelNativeCoreRelay alloc]
        initWithProfileRoot:isolated_profile_root
             durableProfile:durable_profile_enabled
                environment:environment
                lineHandler:^(NSString* line) {
                  const std::shared_ptr<bool> alive = owner_token.lock();
                  KestrelClient* client = relay_client;
                  if (!alive || !*alive || !client || !line) return;
                  CefRefPtr<KestrelClient> retained(client);
                  post_core_relay_line(
                      retained,
                      std::string([line UTF8String] ?: ""));
         }
         terminationHandler:^(NSString* error) {
                  const std::shared_ptr<bool> alive = owner_token.lock();
                  KestrelClient* client = relay_client;
                  if (!alive || !*alive || !client) return;
                  CefRefPtr<KestrelClient> retained(client);
                  post_core_relay_termination(retained);
                }];
    NSError* error = nil;
    if (![core_relay_ start:&error]) {
      std::cerr << "Kestrel could not start its standalone native Core relay."
                << std::endl;
      core_relay_ = nil;
    }
  }

  void StopCoreRelay() {
    if (core_relay_) {
      if (![core_relay_ shutdown]) {
        std::cerr << "KESTREL_NATIVE_CORE_SHUTDOWN_UNCONFIRMED: "
                  << "Core relay process group remains alive." << std::endl;
        std::exit(1);
      }
      core_relay_ = nil;
    }
    core_ready_ = false;
  }

  void DispatchCoreRequest(
      const std::string& request,
      CefRefPtr<CefMessageRouterBrowserSide::Callback> callback) {
    if (!core_relay_) {
      callback->Success(
          R"JSON({"ok":false,"error":"Kestrel native Core is unavailable. Start this isolated host with --kestrel-ephemeral-core while profile migration is deferred."})JSON");
      return;
    }
    if (!core_ready_) {
      queued_core_requests_.push_back({request, callback});
      return;
    }
    SendCoreRequest(request, callback);
  }

  void FlushQueuedCoreRequests() {
    auto queued = std::move(queued_core_requests_);
    queued_core_requests_.clear();
    for (const auto& request : queued) {
      SendCoreRequest(request.request, request.callback);
    }
  }

  void SendCoreRequest(
      const std::string& request,
      CefRefPtr<CefMessageRouterBrowserSide::Callback> callback) {
    if (!core_relay_) {
      callback->Success(
          R"JSON({"ok":false,"error":"Kestrel native Core is unavailable."})JSON");
      return;
    }
    const std::string id =
        "native-core-" + std::to_string(++next_core_request_id_);
    const std::string line =
        "{\"type\":\"request\",\"id\":\"" + id +
        "\",\"request\":" + request + "}";
    const bool is_snapshot = request.find("\"type\":\"snapshot\"") !=
                             std::string::npos;
    core_requests_.emplace(id, PendingCoreRequest{callback, is_snapshot});
    if (![core_relay_ sendLine:[NSString stringWithUTF8String:line.c_str()]]) {
      core_requests_.erase(id);
      callback->Success(
          R"JSON({"ok":false,"error":"Kestrel native Core could not receive the request."})JSON");
    }
  }

  void FailPendingCoreRequests(const char* error) {
    const std::string response =
        std::string("{\"ok\":false,\"error\":\"") + error + "\"}";
    for (auto& [id, request] : core_requests_) {
      request.callback->Success(response);
    }
    core_requests_.clear();
    for (const auto& request : queued_core_requests_) {
      request.callback->Success(response);
    }
    queued_core_requests_.clear();
  }

  void DiscardPendingCoreRequests() {
    core_requests_.clear();
    queued_core_requests_.clear();
  }

  CefRefPtr<CefBrowser> browser_;
  bool closing_ = false;
  bool main_browser_closed_ = false;
  bool bridge_shutdown_pending_ = false;
  bool bridge_teardown_scheduled_ = false;
  bool bridge_router_release_scheduled_ = false;
  bool bridge_teardown_complete_ = false;
  bool closed_tab_cleanup_scheduled_ = false;
  bool host_ready_logged_ = false;
  bool core_ready_ = false;
  bool smoke_user_browser_started_ = false;
  uint64_t next_core_request_id_ = 0;
  bool user_extensions_enabled_ = false;
  bool chrome_extension_view_enabled_ = false;
  bool chrome_extension_view_created_ = false;
  std::string isolated_profile_root_;
  std::string isolated_core_profile_root_;
  std::string user_browser_cache_path_;
  DurableBrowserLibrary browser_library_;
  NativeCredentialStore credential_store_;
  NativeBrowserVault native_browser_vault_;
  NativeCoreProfileKeyStore core_profile_key_store_;
  bool credential_store_opened_ = false;
  bool native_browser_vault_opened_ = false;
  std::map<std::string, NativeAutomationSession> automation_sessions_;
  std::map<uint32_t, std::string> cef_download_ids_;
  std::map<std::string, std::string> download_paths_;
  std::map<std::string, CefRefPtr<CefDownloadItemCallback>>
      download_cancel_callbacks_;
  std::shared_ptr<bool> native_owner_alive_ = std::make_shared<bool>(true);
  std::deque<NativeUserBrowserTab> user_browser_tabs_;
  std::set<std::string> pending_user_browser_closures_;
  std::string user_browser_active_tab_id_;
  // Background tabs still need a real viewport before the renderer reports
  // browser layout, including context reads issued immediately after create.
  CefRect user_browser_bounds_ = CefRect(0, 0, 1280, 720);
  bool user_browser_view_visible_ = false;
  bool user_browser_context_initializing_ = false;
  bool user_browser_context_ready_ = false;
  bool smoke_download_started_ = false;
  CefRefPtr<KestrelUserBrowserContextHandler> user_browser_context_handler_;
  CefRefPtr<CefRequestContext> user_browser_context_;
  CefRefPtr<CefBrowserView> chrome_extension_view_;
  std::unique_ptr<KestrelChromeWindowContainer> chrome_window_;
  std::string chrome_pending_tab_id_;
  std::string chrome_selected_tab_id_;
  __strong KestrelNativeCoreRelay* core_relay_ = nil;
  std::map<std::string, PendingCoreRequest> core_requests_;
  std::vector<QueuedCoreRequest> queued_core_requests_;
  std::unique_ptr<KestrelBridgeQueryHandler> bridge_handler_;
  CefRefPtr<CefMessageRouterBrowserSide> bridge_router_;

  IMPLEMENT_REFCOUNTING(KestrelClient);
};

class CoreRelayLineTask final : public CefTask {
 public:
  CoreRelayLineTask(CefRefPtr<KestrelClient> client, std::string line)
      : client_(std::move(client)), line_(std::move(line)) {}

  void Execute() override {
    if (client_) client_->OnCoreRelayLine(line_);
  }

 private:
  CefRefPtr<KestrelClient> client_;
  std::string line_;

  IMPLEMENT_REFCOUNTING(CoreRelayLineTask);
};

class UserBrowserCloseCleanupTask final : public CefTask {
 public:
  explicit UserBrowserCloseCleanupTask(CefRefPtr<KestrelClient> client)
      : client_(std::move(client)) {}

  void Execute() override {
    if (client_) client_->FinalizeClosedUserBrowserTabs();
  }

 private:
  CefRefPtr<KestrelClient> client_;

  IMPLEMENT_REFCOUNTING(UserBrowserCloseCleanupTask);
};

class UserBrowserCreateTask final : public CefTask {
 public:
  UserBrowserCreateTask(
      CefRefPtr<KestrelClient> client,
      std::string input,
      bool active,
      CefRefPtr<CefMessageRouterBrowserSide::Callback> callback)
      : client_(std::move(client)),
        input_(std::move(input)),
        active_(active),
        callback_(std::move(callback)) {}

  void Execute() override {
    if (client_) {
      client_->CompleteCreateUserBrowserTab(std::move(input_), active_,
                                            std::move(callback_));
    }
  }

 private:
  CefRefPtr<KestrelClient> client_;
  std::string input_;
  bool active_;
  CefRefPtr<CefMessageRouterBrowserSide::Callback> callback_;

  IMPLEMENT_REFCOUNTING(UserBrowserCreateTask);
};

class CoreRelayTerminationTask final : public CefTask {
 public:
  explicit CoreRelayTerminationTask(CefRefPtr<KestrelClient> client)
      : client_(std::move(client)) {}

  void Execute() override {
    if (client_) client_->OnCoreRelayTerminated();
  }

 private:
  CefRefPtr<KestrelClient> client_;

  IMPLEMENT_REFCOUNTING(CoreRelayTerminationTask);
};

class BridgeTeardownTask final : public CefTask {
 public:
  explicit BridgeTeardownTask(CefRefPtr<KestrelClient> client)
      : client_(std::move(client)) {}

  void Execute() override {
    if (client_) client_->FinalizeBridgeTeardown();
  }

 private:
  CefRefPtr<KestrelClient> client_;

  IMPLEMENT_REFCOUNTING(BridgeTeardownTask);
};

class BridgeRouterReleaseTask final : public CefTask {
 public:
  explicit BridgeRouterReleaseTask(CefRefPtr<KestrelClient> client)
      : client_(std::move(client)) {}

  void Execute() override {
    if (client_) client_->FinalizeBridgeRouterRelease();
  }

 private:
  CefRefPtr<KestrelClient> client_;

  IMPLEMENT_REFCOUNTING(BridgeRouterReleaseTask);
};

// CEF owns the client while BrowserViews are being destructed. Retain the
// application-level client through the native message loop as well, then
// release it after OnBeforeClose has returned and before CEF shutdown. That
// keeps the bridge router from being released re-entrantly by the BrowserView
// graph during window teardown.
CefRefPtr<KestrelClient> main_client_owner;

void post_bridge_teardown(CefRefPtr<KestrelClient> client) {
  CefPostTask(TID_UI, new BridgeTeardownTask(std::move(client)));
}

void post_bridge_router_release(CefRefPtr<KestrelClient> client) {
  CefPostTask(TID_UI, new BridgeRouterReleaseTask(std::move(client)));
}

void post_core_relay_line(CefRefPtr<KestrelClient> client, std::string line) {
  if (CefCurrentlyOn(TID_UI)) {
    client->OnCoreRelayLine(line);
    return;
  }
  CefPostTask(TID_UI, new CoreRelayLineTask(std::move(client), std::move(line)));
}

void post_user_browser_close_cleanup(CefRefPtr<KestrelClient> client) {
  CefPostTask(TID_UI,
              new UserBrowserCloseCleanupTask(std::move(client)));
}

void post_user_browser_creation(
    CefRefPtr<KestrelClient> client,
    std::string input,
    bool active,
    CefRefPtr<CefMessageRouterBrowserSide::Callback> callback) {
  CefPostTask(TID_UI,
              new UserBrowserCreateTask(std::move(client), std::move(input),
                                        active, std::move(callback)));
}

void post_core_relay_termination(CefRefPtr<KestrelClient> client) {
  if (CefCurrentlyOn(TID_UI)) {
    client->OnCoreRelayTerminated();
    return;
  }
  CefPostTask(TID_UI, new CoreRelayTerminationTask(std::move(client)));
}

class CloseWhenReadyTask : public CefTask {
 public:
  explicit CloseWhenReadyTask(int remaining_grace_ms = 60'000)
      : remaining_grace_ms_(remaining_grace_ms) {}

  void Execute() override {
    if (!client_instance || client_instance->IsClosing()) return;
    // Isolated automation smoke can still be mid create→navigate→snapshot→close
    // when the ready timer fires. Keep waiting until the relay reports done.
    if (smoke_isolated_automation && !smoke_isolated_automation_done) {
      if (remaining_grace_ms_ <= 0) {
        std::cerr << "KESTREL_NATIVE_CHROMIUM_ISOLATED_AUTOMATION_FAILED error="
                     "Timed out waiting for isolated automation smoke."
                  << std::endl;
        client_instance->CloseBrowser();
        return;
      }
      const int slice = 1'000;
      CefPostDelayedTask(TID_UI,
                         new CloseWhenReadyTask(remaining_grace_ms_ - slice),
                         slice);
      return;
    }
    client_instance->CloseBrowser();
  }

 private:
  int remaining_grace_ms_ = 60'000;
  IMPLEMENT_REFCOUNTING(CloseWhenReadyTask);
};

void schedule_close_after_ready() {
  if (exit_after_ready_ms > 0) {
    CefPostDelayedTask(TID_UI, new CloseWhenReadyTask(), exit_after_ready_ms);
  }
}

class KestrelWindowDelegate : public CefWindowDelegate {
 public:
  KestrelWindowDelegate(CefRefPtr<CefBrowserView> browser_view,
                        CefRefPtr<CefBrowserView> chrome_extension_view,
                        bool chrome_extension_window)
      : browser_view_(browser_view),
        chrome_extension_view_(chrome_extension_view),
        chrome_extension_window_(chrome_extension_window) {}

  // The default Kestrel window stays Alloy to avoid unnecessary Chrome profile
  // services. The bounded extension probe opts into Chrome window ownership
  // while its privileged React shell remains a separate Alloy BrowserView.
  cef_runtime_style_t GetWindowRuntimeStyle() override {
    return chrome_extension_window_ ? CEF_RUNTIME_STYLE_CHROME
                                    : CEF_RUNTIME_STYLE_ALLOY;
  }

  void OnWindowCreated(CefRefPtr<CefWindow> window) override {
    kestrel_window = window;
    const cef_runtime_style_t expected_style =
        chrome_extension_window_ ? CEF_RUNTIME_STYLE_CHROME
                                 : CEF_RUNTIME_STYLE_ALLOY;
    if (window->GetRuntimeStyle() != expected_style) {
      std::cerr << "KESTREL_NATIVE_CHROMIUM_EXTENSION_WINDOW_STYLE_FAILED"
                << std::endl;
      window->Close();
      return;
    }
    if (chrome_extension_view_) {
      window->AddChildView(chrome_extension_view_);
    }
    window->AddChildView(browser_view_);
    if (chrome_extension_view_) {
      // Chrome ownership requires attachment first; painting requires the user
      // surface above the full-window shell, within React's content bounds.
      window->ReorderChildView(chrome_extension_view_, -1);
    }
    window->SetTitle("Kestrel");
    if (chrome_extension_window_) {
      if (browser_view_->GetRuntimeStyle() != CEF_RUNTIME_STYLE_ALLOY ||
          !chrome_extension_view_ ||
          !chrome_extension_view_->GetWindow() ||
          !browser_view_->GetWindow() ||
          !chrome_extension_view_->GetWindow()->IsSame(
              browser_view_->GetWindow())) {
        std::cerr << "KESTREL_NATIVE_CHROMIUM_EXTENSION_SAME_WINDOW_FAILED"
                  << std::endl;
        window->Close();
        return;
      }
      std::cout << "KESTREL_NATIVE_CHROMIUM_EXTENSION_WINDOW_STYLE chrome"
                << std::endl;
      std::cout << "KESTREL_NATIVE_CHROMIUM_EXTENSION_SAME_WINDOW_OK"
                << std::endl;
    }
    window->Show();
    if (chrome_extension_window_) {
      for (NSWindow* native_window in NSApp.windows) {
        if (native_window.visible && [native_window.title isEqualToString:@"Kestrel"]) {
          std::cout << "KESTREL_NATIVE_CHROMIUM_EXTENSION_OS_WINDOW "
                    << native_window.windowNumber << std::endl;
          break;
        }
      }
    }
  }

  void OnWindowDestroyed(CefRefPtr<CefWindow> window) override {
    kestrel_window = nullptr;
  }

  void OnLayoutChanged(CefRefPtr<CefView> view,
                       const CefRect& new_bounds) override {
    // CefWindow's FillLayout expands every direct child. Restore React's
    // bounded user surface after each layout so it cannot cover Kestrel chrome.
    if (chrome_extension_window_ && client_instance) {
      client_instance->RestoreChromeExtensionViewBounds();
    }
  }

  bool CanClose(CefRefPtr<CefWindow> window) override {
    CefRefPtr<CefBrowser> browser = browser_view_->GetBrowser();
    return !browser || browser->GetHost()->TryCloseBrowser();
  }

  CefSize GetPreferredSize(CefRefPtr<CefView> view) override {
    return CefSize(1180, 780);
  }

 private:
  CefRefPtr<CefBrowserView> browser_view_;
  CefRefPtr<CefBrowserView> chrome_extension_view_;
  const bool chrome_extension_window_;

  IMPLEMENT_REFCOUNTING(KestrelWindowDelegate);
};

}  // namespace

@interface KestrelApplication : NSApplication <CefAppProtocol> {
 @private
  BOOL handling_send_event_;
}
@end

@implementation KestrelApplication
- (BOOL)isHandlingSendEvent {
  return handling_send_event_;
}

- (void)setHandlingSendEvent:(BOOL)handling_send_event {
  handling_send_event_ = handling_send_event;
}

- (void)sendEvent:(NSEvent*)event {
  CefScopedSendingEvent sending_event;
  [super sendEvent:event];
}

- (void)terminate:(id)sender {
  if (CloseKestrelChromiumDesktop()) return;
  if (native_default_shell_enabled && native_profile_transfer) {
    [native_profile_transfer shutdown];
    if (![native_profile_transfer waitForShutdown:15]) {
      std::cerr << "KESTREL_NATIVE_PROFILE_TRANSFER_SHUTDOWN_UNCONFIRMED" << std::endl;
      return;
    }
  }
  if (extension_workbench_client) {
    extension_workbench_client->CloseAll();
    return;
  }
  if (client_instance && !client_instance->IsClosing()) {
    client_instance->CloseBrowser();
  }
}
@end

@interface KestrelAppDelegate : NSObject <NSApplicationDelegate>
@property(nonatomic) BOOL acceptsExternalURLs;
@end

@implementation KestrelAppDelegate
- (void)application:(NSApplication*)application openURLs:(NSArray<NSURL*>*)urls {
  (void)application;
  if (!self.acceptsExternalURLs) return;
  for (NSURL* url in urls) if (!EnqueueKestrelExternalURL(url))
    std::cerr << "Kestrel could not accept an external URL." << std::endl;
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender {
  (void)sender;
  return NO;
}
- (BOOL)applicationShouldHandleReopen:(NSApplication*)sender hasVisibleWindows:(BOOL)has_visible_windows {
  (void)sender;
  if (!has_visible_windows && ReopenKestrelChromiumDesktop()) return YES;
  if (!has_visible_windows && native_default_shell_enabled && main_client_owner) {
    main_client_owner->PresentMainWindow();
    return YES;
  }
  return YES;
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication*)sender {
  // Keep AppKit-initiated termination behind Kestrel's tracked CEF, Core, and
  // profile-transfer shutdown before a native bundle can be replaced.
  if (CloseKestrelChromiumDesktop()) return NSTerminateCancel;
  if (native_default_shell_enabled && native_profile_transfer) {
    [native_profile_transfer shutdown];
    if (![native_profile_transfer waitForShutdown:15]) {
      std::cerr << "KESTREL_NATIVE_PROFILE_TRANSFER_SHUTDOWN_UNCONFIRMED" << std::endl;
      return NSTerminateCancel;
    }
  }
  if (extension_workbench_client) {
    extension_workbench_client->CloseAll();
    return NSTerminateCancel;
  }
  if (client_instance && !client_instance->IsClosing()) {
    client_instance->CloseBrowser();
    return NSTerminateCancel;
  }
  return NSTerminateNow;
}
@end

@interface KestrelNativeProfileMenuTarget : NSObject <NSMenuItemValidation>
- (void)transferCore:(id)sender;
- (void)recoverCore:(id)sender;
- (void)previousCore:(id)sender;
@end

@implementation KestrelNativeProfileMenuTarget
- (void)transferCore:(id)sender { [native_profile_transfer beginTransfer]; }
- (void)recoverCore:(id)sender { [native_profile_transfer reviewInterruptedTransfers]; }
- (void)previousCore:(id)sender { [native_profile_transfer restorePrevious]; }
- (BOOL)validateMenuItem:(NSMenuItem*)item {
  if (item.action == @selector(transferCore:) || item.action == @selector(recoverCore:) ||
      item.action == @selector(previousCore:)) return [native_profile_transfer canBegin];
  return YES;
}
@end

static void InstallNativeProfileMenu() {
  static KestrelNativeProfileMenuTarget* target;
  target = [[KestrelNativeProfileMenuTarget alloc] init];
  native_update_controller = CreateNativeUpdateControllerIfConfigured();
  NSMenu* main = [[NSMenu alloc] init];
  NSMenuItem* appItem = [[NSMenuItem alloc] initWithTitle:@"Kestrel" action:nil keyEquivalent:@""];
  NSMenu* appMenu = [[NSMenu alloc] initWithTitle:@"Kestrel"];
  appItem.submenu = appMenu;
  [main addItem:appItem];
  [appMenu addItemWithTitle:@"About Kestrel" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
  if (native_update_controller) {
    NSMenuItem* updates = [appMenu addItemWithTitle:@"Check for Updates…"
                                               action:@selector(checkForUpdates:)
                                        keyEquivalent:@""];
    updates.target = native_update_controller;
    [appMenu addItem:NSMenuItem.separatorItem];
  }
  NSMenuItem* transfer = [appMenu addItemWithTitle:@"Transfer Conversations & Memory…" action:@selector(transferCore:) keyEquivalent:@""];
  transfer.target = target;
  NSMenuItem* recovery = [appMenu addItemWithTitle:@"Review Interrupted Transfers…" action:@selector(recoverCore:) keyEquivalent:@""];
  recovery.target = target;
  NSMenuItem* previous = [appMenu addItemWithTitle:@"Use Previous Data Profile…" action:@selector(previousCore:) keyEquivalent:@""];
  previous.target = target;
  [appMenu addItem:NSMenuItem.separatorItem];
  [appMenu addItemWithTitle:@"Hide Kestrel" action:@selector(hide:) keyEquivalent:@"h"];
  [appMenu addItemWithTitle:@"Quit Kestrel" action:@selector(terminate:) keyEquivalent:@"q"];
  NSApp.mainMenu = main;
}

std::string bundled_shell_url() {
  NSString* resource_path = [[NSBundle mainBundle] resourcePath];
  if (full_renderer_enabled) {
    NSString* renderer_path =
        [resource_path stringByAppendingPathComponent:@"kestrel-renderer"];
    renderer_resource_root =
        std::string([renderer_path fileSystemRepresentation]);
    return "kestrel://app/index.html";
  }
  NSString* renderer_path = @"kestrel-shell/index.html";
  NSString* shell_path =
      [resource_path stringByAppendingPathComponent:renderer_path];
  NSURL* url = [NSURL fileURLWithPath:shell_path];
  return std::string([[url absoluteString] UTF8String]);
}

int main(int argc, char* argv[]) {
  argc = kestrel::EnforceNativeSandboxArguments(argc, argv);
  bool legacy_selector = false;
  for (int i = 1; i < argc; ++i) {
    if (std::string(argv[i]).rfind("--kestrel-", 0) == 0) legacy_selector = true;
  }
  const bool explicit_desktop = has_argument(argc, argv, "--kestrel-chromium-desktop");
  const bool native_default_shell = !explicit_desktop && !legacy_selector;
  if (has_argument(argc, argv, "--kestrel-live-extensions")) {
    if (!has_argument(argc, argv, "--kestrel-user-extensions") ||
        !has_argument(argc, argv, "--kestrel-chrome-tab-model") ||
        has_argument(argc, argv, "--remote-debugging-pipe")) {
      std::cerr << "Live extensions require Kestrel's private Chromium tab model." << std::endl;
      return 1;
    }
    std::string error;
    private_chrome_pipe = KestrelPrivateChromePipe::Create(&error);
    if (!private_chrome_pipe) {
      std::cerr << "Kestrel could not reserve its private extension transport: " << error << std::endl;
      return 1;
    }
  }
  for (int i = 1; i < argc; ++i) {
    const std::string option(argv[i]);
    if (option == "--type" || option.rfind("--type=", 0) == 0 ||
        option == "--kestrel-real-keychain") {
      std::cerr << "This browser entrypoint requires local-vault storage and cannot run helper or Keychain modes." << std::endl;
      return 1;
    }
  }
  CefScopedLibraryLoader library_loader;
  if (!library_loader.LoadInMain()) {
    std::cerr << "Kestrel could not load the bundled Chromium framework." << std::endl;
    return 1;
  }

  CefMainArgs main_args(argc, argv);
  @autoreleasepool {
    [KestrelApplication sharedApplication];
    if (explicit_desktop || native_default_shell) {
      KestrelAppDelegate* desktop_delegate = [[KestrelAppDelegate alloc] init];
      desktop_delegate.acceptsExternalURLs = YES;
      [NSApp setDelegate:desktop_delegate];
      return RunKestrelChromiumDesktop(argc, argv, native_default_shell);
    }
    NSString* default_profile_root = nil;
    if (native_default_shell) {
      native_default_shell_enabled = true;
      default_profile_root = KestrelNativeDefaultProfile();
      if (!default_profile_root) {
        std::cerr << "Native default profile is unavailable or setup was cancelled; existing data was preserved." << std::endl;
        return 1;
      }
      user_extensions_enabled = true;
      chrome_tab_model_enabled = true;
      durable_profile_enabled = true;
      ephemeral_core_enabled = true;
      full_renderer_enabled = true;
      if (NSApp.activationPolicy != NSApplicationActivationPolicyRegular &&
          ![NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]) {
        std::cerr << "Kestrel could not enable its normal macOS app activation policy." << std::endl;
      }
    }
    const bool extension_workbench =
        has_argument(argc, argv, "--kestrel-extension-workbench");
    if (!native_default_shell) {
      user_extensions_enabled = has_argument(argc, argv, "--kestrel-user-extensions");
      chrome_extension_view_enabled = has_argument(argc, argv, "--kestrel-chrome-extension-view");
      chrome_tab_model_enabled = has_argument(argc, argv, "--kestrel-chrome-tab-model");
      durable_profile_enabled = has_argument(argc, argv, "--kestrel-durable-profile");
    }
    disposable_test_profile_key_enabled =
        has_argument(argc, argv, "--kestrel-test-profile-key");
    if (disposable_test_profile_key_enabled && !durable_profile_enabled) {
      std::cerr << "Disposable native test keys require --kestrel-durable-profile."
                << std::endl;
      return 1;
    }
    real_keychain_enabled =
        has_argument(argc, argv, "--kestrel-real-keychain") ||
        (std::getenv("KESTREL_USE_REAL_KEYCHAIN") != nullptr &&
         std::string(std::getenv("KESTREL_USE_REAL_KEYCHAIN")) == "1");
    if (real_keychain_enabled) {
      std::cerr << "Keychain credential storage is disabled; existing credentials were preserved." << std::endl;
      return 1;
    }
    if (std::getenv("KESTREL_USE_MOCK_KEYCHAIN") != nullptr &&
        std::string(std::getenv("KESTREL_USE_MOCK_KEYCHAIN")) == "1") {
      real_keychain_enabled = false;
    }
    smoke_credentials =
        has_argument(argc, argv, "--kestrel-smoke-credentials");
    if (smoke_credentials && real_keychain_enabled) {
      std::cerr << "Credential smoke requires profile-sealed storage "
                   "(omit --kestrel-real-keychain)."
                << std::endl;
      return 1;
    }
    smoke_durable_library_seed =
        has_argument(argc, argv, "--kestrel-smoke-durable-library");
    smoke_durable_library_verify =
        has_argument(argc, argv, "--kestrel-smoke-durable-library-verify");
    if ((smoke_durable_library_seed || smoke_durable_library_verify) &&
        !durable_profile_enabled) {
      std::cerr << "Durable library smoke requires --kestrel-durable-profile."
                << std::endl;
      return 1;
    }
    if (smoke_durable_library_seed && smoke_durable_library_verify) {
      std::cerr << "Durable library smoke seed and verify cannot run together."
                << std::endl;
      return 1;
    }
    if (extension_workbench && user_extensions_enabled) {
      std::cerr << "Extension workbench and user-browser extensions cannot run "
                   "together."
                << std::endl;
      return 1;
    }
    if (chrome_tab_model_enabled &&
        (!user_extensions_enabled || chrome_extension_view_enabled)) {
      std::cerr << "The normal Chrome tab model requires --kestrel-user-extensions "
                   "and cannot run with --kestrel-chrome-extension-view." << std::endl;
      return 1;
    }
    if (chrome_extension_view_enabled && !user_extensions_enabled) {
      std::cerr << "The same-window Chrome extension view requires "
                   "--kestrel-user-extensions."
                << std::endl;
      return 1;
    }
    if (extension_workbench &&
        (has_argument(argc, argv, "--kestrel-renderer") ||
         has_argument(argc, argv, "--kestrel-ephemeral-core"))) {
      std::cerr << "Extension workbench cannot run the privileged shell or Core." << std::endl;
      return 1;
    }
    if (!native_default_shell)
      full_renderer_enabled = has_argument(argc, argv, "--kestrel-renderer");
    shell_url = bundled_shell_url();
    if (shell_url.empty()) {
      std::cerr << "Kestrel native Chromium shell resource is missing." << std::endl;
      return 1;
    }
    if (const auto exit_after_ready =
            argument_value(argc, argv, "--kestrel-exit-after-ready-ms")) {
      try {
        exit_after_ready_ms = std::stoi(*exit_after_ready);
      } catch (...) {
        std::cerr << "Kestrel received an invalid native-host exit delay."
                  << std::endl;
        return 1;
      }
      if (exit_after_ready_ms < 1) {
        std::cerr << "Kestrel native-host exit delay must be positive."
                  << std::endl;
        return 1;
      }
    }
    if (const auto smoke_url =
            argument_value(argc, argv, "--kestrel-smoke-user-browser-url")) {
      const std::optional<std::string> normalized =
          safe_user_browser_url(*smoke_url);
      if (!normalized) {
        std::cerr << "Kestrel received an invalid native user-browser smoke URL."
                  << std::endl;
        return 1;
      }
      smoke_user_browser_url = *normalized;
    }
    if (const auto smoke_bridge_url = argument_value(
            argc, argv, "--kestrel-smoke-bridge-user-browser-url")) {
      if (smoke_user_browser_url) {
        std::cerr << "Kestrel accepts only one native user-browser smoke mode."
                  << std::endl;
        return 1;
      }
      const std::optional<std::string> normalized =
          safe_user_browser_url(*smoke_bridge_url);
      if (!normalized || full_renderer_enabled) {
        std::cerr << "Kestrel bridge user-browser smoke requires a valid URL "
                     "and the bundled static shell."
                  << std::endl;
        return 1;
      }
      smoke_user_browser_url = *normalized;
      smoke_user_browser_via_bridge = true;
      shell_url += "?native-browser-smoke=" +
                   CefURIEncode(*smoke_user_browser_url, false).ToString();
    }
    if (const auto download_url =
            argument_value(argc, argv, "--kestrel-smoke-download-url")) {
      const std::optional<std::string> normalized =
          safe_user_browser_url(*download_url);
      if (!normalized) {
        std::cerr << "Kestrel received an invalid native download smoke URL."
                  << std::endl;
        return 1;
      }
      if (!durable_profile_enabled) {
        std::cerr << "Download smoke requires --kestrel-durable-profile."
                  << std::endl;
        return 1;
      }
      smoke_download_url = *normalized;
    }
    smoke_browser_backend =
        has_argument(argc, argv, "--kestrel-smoke-browser-backend");
    if (const auto backend_url =
            argument_value(argc, argv, "--kestrel-smoke-browser-backend-url")) {
      const std::optional<std::string> normalized =
          safe_user_browser_url(*backend_url);
      if (!normalized) {
        std::cerr
            << "Kestrel received an invalid native browser-backend smoke URL."
            << std::endl;
        return 1;
      }
      smoke_browser_backend_url = *normalized;
      smoke_browser_backend = true;
    }
    smoke_isolated_automation =
        has_argument(argc, argv, "--kestrel-smoke-isolated-automation");
    if (const auto isolated_url = argument_value(
            argc, argv, "--kestrel-smoke-isolated-automation-url")) {
      const std::optional<std::string> normalized =
          safe_user_browser_url(*isolated_url);
      if (!normalized) {
        std::cerr << "Kestrel received an invalid isolated automation smoke URL."
                  << std::endl;
        return 1;
      }
      smoke_isolated_automation_url = *normalized;
      smoke_isolated_automation = true;
    }
    if (const auto upload_path =
            argument_value(argc, argv, "--kestrel-smoke-upload-path")) {
      NSString* path = [NSString stringWithUTF8String:upload_path->c_str()];
      BOOL is_directory = NO;
      if (!path || ![path isAbsolutePath] ||
          ![[NSFileManager defaultManager] fileExistsAtPath:path
                                               isDirectory:&is_directory] ||
          is_directory) {
        std::cerr
            << "Kestrel received an invalid isolated automation upload path."
            << std::endl;
        return 1;
      }
      smoke_isolated_upload_path = *upload_path;
    }

    CefSettings settings;
    // The production path is sandboxed. This switch exists only to make a
    // failed local signing diagnosis explicit; it is never a shipping fallback.
    settings.no_sandbox =
        kestrel::NativeSandboxDisabledRequested(argc, argv);
    settings.persist_session_cookies = true;
    const auto cache_path = native_default_shell
        ? std::optional<std::string>(std::string(default_profile_root.fileSystemRepresentation))
        : argument_value(argc, argv, "--kestrel-cache-path");
    if (!cache_path) {
      std::cerr << "Kestrel native Chromium host requires an explicit isolated "
                   "profile path."
                << std::endl;
      return 1;
    }
    NSString* requested_profile =
        [NSString stringWithUTF8String:cache_path->c_str()];
    if (!requested_profile || ![requested_profile isAbsolutePath]) {
      std::cerr << "Kestrel native Chromium host requires an absolute isolated "
                   "profile path."
                << std::endl;
      return 1;
    }
    requested_profile = [requested_profile stringByStandardizingPath];
    struct stat requested_profile_info {};
    if (lstat(requested_profile.fileSystemRepresentation,
              &requested_profile_info) == 0 &&
        !S_ISDIR(requested_profile_info.st_mode)) {
      std::cerr << "Kestrel native Chromium profile must be a real directory."
                << std::endl;
      return 1;
    }
    NSError* profile_error = nil;
    if (![[NSFileManager defaultManager]
            createDirectoryAtPath:requested_profile
       withIntermediateDirectories:YES
                        attributes:@{NSFilePosixPermissions : @0700}
                             error:&profile_error]) {
      std::cerr << "Kestrel could not create its explicit isolated profile path."
                << std::endl;
      return 1;
    }
    if (lstat(requested_profile.fileSystemRepresentation,
              &requested_profile_info) != 0 ||
        !S_ISDIR(requested_profile_info.st_mode) ||
        requested_profile_info.st_uid != getuid() ||
        (requested_profile_info.st_mode & 0077) != 0) {
      std::cerr << "Kestrel native Chromium profile must be an owned private directory."
                << std::endl;
      return 1;
    }
    char resolved_profile[PATH_MAX]{};
    if (!realpath([requested_profile fileSystemRepresentation], resolved_profile)) {
      std::cerr << "Kestrel could not resolve its explicit isolated profile path."
                << std::endl;
      return 1;
    }
    isolated_profile_path = resolved_profile;
    requested_profile = [NSString stringWithUTF8String:resolved_profile];
    isolated_core_profile_path = isolated_profile_path;
    NSString* isolated_core_profile_root = requested_profile;
    if (native_default_shell) {
      NSError* selection_error = nil;
      NSDictionary* selection = KestrelResolveNativeCoreProfileSelection(
          requested_profile, &selection_error);
      isolated_core_profile_root = selection[@"profilePath"];
      if (![isolated_core_profile_root isKindOfClass:NSString.class]) {
        std::cerr << (selection_error.localizedDescription.UTF8String ?: "Kestrel's data profile selection is unavailable; existing files were preserved.") << std::endl;
        return 1;
      }
      char resolved_core[PATH_MAX]{};
      if (!realpath(isolated_core_profile_root.fileSystemRepresentation, resolved_core)) {
        std::cerr << "Kestrel could not resolve its selected data profile." << std::endl;
        return 1;
      }
      isolated_core_profile_root = [NSString stringWithUTF8String:resolved_core];
      isolated_core_profile_path = resolved_core;

      kestrel::ProfileReservationError reservation_error;
      native_default_profile_reservation = kestrel::ProfileReservation::Acquire(
          isolated_profile_path, &reservation_error);
      if (!native_default_profile_reservation) {
        std::cerr << "This native Kestrel profile is already in use or unavailable." << std::endl;
        return 1;
      }
      if (isolated_core_profile_path != isolated_profile_path) {
        native_default_core_profile_reservation = kestrel::ProfileReservation::Acquire(
            isolated_core_profile_path, &reservation_error);
        if (!native_default_core_profile_reservation) {
          std::cerr << "Kestrel's selected data profile is already in use or unavailable." << std::endl;
          return 1;
        }
      }
      const std::string lock_path = isolated_profile_path + "/.kestrel-desktop.lock";
      native_default_profile_lock_fd = open(
          lock_path.c_str(), O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600);
      struct stat lock_info{};
      if (native_default_profile_lock_fd < 0 ||
          fstat(native_default_profile_lock_fd, &lock_info) ||
          !S_ISREG(lock_info.st_mode) || lock_info.st_uid != getuid() ||
          lock_info.st_nlink != 1 || (lock_info.st_mode & 07777) != 0600 ||
          flock(native_default_profile_lock_fd, LOCK_EX | LOCK_NB)) {
        std::cerr << "This native Kestrel profile is already in use or unavailable." << std::endl;
        return 1;
      }
      native_profile_transfer = [[KestrelNativeProfileTransferController alloc]
          initWithBrowserProfile:requested_profile
              currentCoreProfile:isolated_core_profile_root
                        testKeys:NO];
    }
    std::string vault_error;
    if (!ConfigureNativeBrowserLocalVault(isolated_profile_path,
          disposable_test_profile_key_enabled && durable_profile_enabled,
          &vault_error)) {
      std::cerr << vault_error << std::endl;
      return 1;
    }
    if (private_chrome_pipe) live_extension_control =
        std::make_shared<KestrelLiveExtensionControl>(private_chrome_pipe, isolated_profile_path, [] {
          if (main_client_owner) main_client_owner->CloseBrowser();
        });
    CefString(&settings.root_cache_path) = isolated_profile_path;
    CefString(&settings.cache_path) = isolated_profile_path;
    if (!native_default_shell)
      ephemeral_core_enabled = has_argument(argc, argv, "--kestrel-ephemeral-core");
    if ((smoke_browser_backend || smoke_isolated_automation) &&
        !ephemeral_core_enabled) {
      std::cerr << "Browser backend smoke requires --kestrel-ephemeral-core."
                << std::endl;
      return 1;
    }
    if (smoke_isolated_automation && !smoke_isolated_automation_url) {
      std::cerr << "Isolated automation smoke requires "
                   "--kestrel-smoke-isolated-automation-url."
                << std::endl;
      return 1;
    }

    CefRefPtr<KestrelChromiumApp> app(new KestrelChromiumApp(
        [extension_workbench] {
      if (extension_workbench) {
        StartExtensionWorkbench();
        return;
      }
      if (!register_renderer_scheme()) {
        std::cerr << "Kestrel could not register its bundled renderer scheme."
                  << std::endl;
        kestrel_cef_quit_message_loop();
        return;
      }
      CefBrowserSettings browser_settings;
      NSString* isolated_profile =
          [NSString stringWithUTF8String:isolated_profile_path.c_str()];
      NSString* isolated_core_profile =
          [NSString stringWithUTF8String:isolated_core_profile_path.c_str()];
      CefRefPtr<KestrelClient> client(new KestrelClient(
          shell_url,
          isolated_profile,
          isolated_core_profile,
          ephemeral_core_enabled,
          user_extensions_enabled,
          chrome_extension_view_enabled));
      main_client_owner = client;
      const auto open_shell =
          [client, browser_settings](
              CefRefPtr<CefRequestContext> shell_context) {
            // Global scheme registration applies only to the global context.
            // The extension-free privileged context must serve the same real
            // renderer without registering app resources on user web contexts.
            if (full_renderer_enabled && shell_context &&
                !shell_context->RegisterSchemeHandlerFactory(
                    "kestrel", "app", renderer_scheme_factory)) {
              std::cerr << "Kestrel could not register its privileged renderer resources."
                        << std::endl;
              kestrel_cef_quit_message_loop();
              return;
            }
            if (chrome_tab_model_enabled) {
              std::string error;
              auto window = KestrelChromeWindowContainer::Create(
                  client->ChromeTabModelOwner(),
                  [owner = client.get()] { owner->ChromeWindowClosing(); },
                  &error);
              if (!window) {
                std::cerr << "Kestrel could not attach its native Chrome window: "
                          << error << std::endl;
                client->CloseBrowser();
                return;
              }
              CefWindowInfo window_info;
              window_info.SetAsChild(window->ShellParentHandle(), window->ShellBounds());
              window_info.runtime_style = CEF_RUNTIME_STYLE_ALLOY;
              client->SetChromeWindow(std::move(window));
              if (!CefBrowserHost::CreateBrowserSync(
                      window_info, client, shell_url, browser_settings,
                      nullptr, shell_context)) {
                std::cerr << "Kestrel could not create its isolated native shell." << std::endl;
                client->CloseBrowser();
              }
              return;
            }
            CefRefPtr<CefBrowserView> browser_view =
                CefBrowserView::CreateBrowserView(
                    client, shell_url, browser_settings, nullptr, shell_context,
                    new KestrelAlloyBrowserViewDelegate());
            if (!browser_view) {
              std::cerr << "Kestrel could not create its privileged shell view."
                        << std::endl;
              kestrel_cef_quit_message_loop();
              return;
            }
            CefWindow::CreateTopLevelWindow(
                new KestrelWindowDelegate(browser_view,
                                          client->chrome_extension_view(),
                                          chrome_extension_view_enabled));
          };
      if (!user_extensions_enabled) {
        open_shell(nullptr);
        return;
      }
      // Privileged shell storage stays extension-free. User tabs and
      // --load-extension share the default profile instead. CEF returns the
      // context object before it can host a BrowserView, so wait for init.
      CefRequestContextSettings shell_settings;
      const std::string shell_cache =
          isolated_profile_path + "/shell-privileged";
      CefString(&shell_settings.cache_path) = shell_cache;
      shell_settings.persist_session_cookies = false;
      CefRefPtr<KestrelUserBrowserContextHandler> shell_handler =
          new KestrelUserBrowserContextHandler(open_shell);
      CefRefPtr<CefRequestContext> shell_context =
          CefRequestContext::CreateContext(shell_settings, shell_handler);
      if (!shell_context) {
        std::cerr << "Kestrel could not create its privileged shell profile."
                  << std::endl;
        kestrel_cef_quit_message_loop();
      }
        },
        extension_workbench, user_extensions_enabled, isolated_profile_path,
        []() -> CefRefPtr<CefClient> {
          return chrome_tab_model_enabled && main_client_owner
              ? main_client_owner->ChromeDefaultClient() : nullptr;
        }, "", "", native_default_shell, shell_url));
    if (!kestrel_cef_initialize(&main_args, &settings,
                                KestrelCefAppToCapi(app.get()), nullptr)) {
      std::cerr << "Kestrel could not initialize Chromium." << std::endl;
      return kestrel_cef_get_exit_code();
    }

    KestrelAppDelegate* delegate = [[KestrelAppDelegate alloc] init];
    delegate.acceptsExternalURLs = native_default_shell;
    NSApp.delegate = delegate;
    if (native_default_shell) {
      if (NSApp.activationPolicy != NSApplicationActivationPolicyRegular &&
          ![NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]) {
        std::cerr << "Kestrel could not enable its normal macOS app activation policy." << std::endl;
      }
      InstallNativeProfileMenu();
    }
    if (extension_workbench) {
      // CEF supplies the browser toolbar, but the embedding app owns its
      // application menu and Cmd-Q. Route Quit through our tracked browsers.
      NSMenu* menu = [[NSMenu alloc] init];
      NSMenuItem* application_item = [[NSMenuItem alloc] init];
      NSMenu* application_menu = [[NSMenu alloc] initWithTitle:@"Kestrel"];
      [application_menu addItemWithTitle:@"Quit Kestrel Extension Workbench"
                                 action:@selector(terminate:)
                          keyEquivalent:@"q"];
      application_item.submenu = application_menu;
      [menu addItem:application_item];
      NSApp.mainMenu = menu;
    }
    const auto previous_sigterm = signal(SIGTERM, SIG_IGN);
    const auto termination_active = std::make_shared<std::atomic_bool>(true);
    const auto termination_requested = std::make_shared<std::atomic_bool>(false);
    dispatch_queue_t termination_queue =
        dispatch_queue_create("com.kestrel.native-host-termination", DISPATCH_QUEUE_SERIAL);
    dispatch_source_t termination = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, termination_queue);
    dispatch_source_set_event_handler(termination, ^{
      if (!termination_active->load(std::memory_order_acquire) ||
          termination_requested->exchange(true, std::memory_order_acq_rel)) return;
      KestrelDispatchToMainRunLoop(^{
        if (termination_active->load(std::memory_order_acquire)) [NSApp terminate:nil];
      });
    });
    dispatch_resume(termination);
    kestrel_cef_run_message_loop();
    termination_active->store(false, std::memory_order_release);
    dispatch_source_cancel(termination);
    signal(SIGTERM, previous_sigterm);
    if (live_extension_control) live_extension_control->Shutdown();
    if (private_chrome_pipe) private_chrome_pipe->Quiesce();
    if (main_client_owner) {
      main_client_owner->FinalizeUserBrowserShutdown();
    }
    if (native_default_shell && native_profile_transfer) {
      [native_profile_transfer shutdown];
      BOOL transfer_shutdown_confirmed =
          [native_profile_transfer waitForShutdown:15];
      if (!transfer_shutdown_confirmed) {
        std::cerr << "KESTREL_NATIVE_PROFILE_TRANSFER_SHUTDOWN_UNCONFIRMED" << std::endl;
        NSAlert* alert = [[NSAlert alloc] init];
        alert.messageText = @"Kestrel is finishing a profile operation";
        alert.informativeText = @"Kestrel will keep this profile locked until its background transfer worker is confirmed stopped. Choose Keep Waiting to continue.";
        [alert addButtonWithTitle:@"Keep Waiting"];
        [alert runModal];
        while (!transfer_shutdown_confirmed) {
          [[NSRunLoop currentRunLoop]
              runMode:NSDefaultRunLoopMode
          beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];
          transfer_shutdown_confirmed =
              [native_profile_transfer waitForShutdown:15];
        }
      }
      native_profile_transfer = nil;
    }
    // The bridge router was removed by a trailing UI task before the message
    // loop quit. Release every application-owned CEF reference before calling
    // CefShutdown; CEF rejects ref-count operations after an object destructor
    // has started, which is easy to trigger when deferred router callbacks are
    // still owned by the client.
    main_client_owner = nullptr;
    extension_workbench_client = nullptr;
    if (full_renderer_enabled) {
      CefClearSchemeHandlerFactories();
      renderer_scheme_factory = nullptr;
    }
    app = nullptr;
    kestrel_cef_shutdown();
    live_extension_control.reset();
    if (private_chrome_pipe) private_chrome_pipe->Shutdown();
    private_chrome_pipe.reset();
    if (native_default_profile_lock_fd >= 0) {
      close(native_default_profile_lock_fd);
      native_default_profile_lock_fd = -1;
    }
    native_default_core_profile_reservation.reset();
    native_default_profile_reservation.reset();
    delegate = nil;
  }
  return extension_workbench_exit_code;
}
