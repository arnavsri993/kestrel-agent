#include "kestrel_chromium_app.h"
#include "kestrel_native_chromium_startup_policy.h"
#include "kestrel_cef_lifecycle.h"
#include "kestrel_native_sandbox_policy.h"

#include <fstream>
#include <iostream>
#include <cstring>
#include <string>
#include <utility>
#include <vector>

#include "include/cef_command_line.h"
#include "include/cef_parser.h"
#include "include/cef_scheme.h"
#include "include/cef_v8.h"
#include "include/cef_api_hash.h"
#include "kestrel_keychain_policy.h"

#define WRAPPING_CEF_SHARED
#include "libcef_dll/cpptoc/app_cpptoc.h"
#undef WRAPPING_CEF_SHARED

namespace {

bool readable_manifest(const std::string& extension_path) {
  std::ifstream manifest(extension_path + "/manifest.json");
  return manifest.good();
}

// Controlled store written by ChromiumExtensionRuntime's file port. Keep this
// format versioned and bounded; extension paths can contain JSON escapes.
std::vector<std::string> persisted_user_extension_paths(
    const std::string& profile_root) {
  if (profile_root.empty()) return {};
  const std::string store_path =
      profile_root + "/browser-extensions/chromium-load-paths.json";
  std::ifstream input(store_path, std::ios::binary | std::ios::ate);
  if (!input) return {};
  if (input.tellg() < 0 || input.tellg() > 1024 * 1024) return {};
  input.seekg(0);
  std::string contents((std::istreambuf_iterator<char>(input)),
                       std::istreambuf_iterator<char>());
  const auto value = CefParseJSON(contents, JSON_PARSER_RFC);
  if (!value || value->GetType() != VTYPE_DICTIONARY) return {};
  const auto store = value->GetDictionary();
  if (store->GetType("version") != VTYPE_INT || store->GetInt("version") != 1 ||
      store->GetType("extensions") != VTYPE_LIST) return {};
  const auto extensions = store->GetList("extensions");
  if (extensions->GetSize() > 128) return {};
  std::vector<std::string> paths;
  for (size_t index = 0; index < extensions->GetSize(); ++index) {
    if (extensions->GetType(index) != VTYPE_DICTIONARY) continue;
    const auto extension = extensions->GetDictionary(index);
    if (extension->GetType("path") != VTYPE_STRING) continue;
    const std::string path = extension->GetString("path").ToString();
    // Chromium's startup switch is comma-separated. Never interpret a stored
    // path as an additional extension argument.
    if (path.empty() || path.front() != '/' ||
        path.find('\0') != std::string::npos ||
        path.find(',') != std::string::npos) continue;
    if (!readable_manifest(path)) continue;
    paths.push_back(path);
  }
  return paths;
}

}  // namespace

extern "C" int kestrel_cef_api_hash_matches(void) {
  const char* runtime_hash = cef_api_hash(CEF_API_VERSION, 0);
  return runtime_hash && std::strcmp(runtime_hash, CEF_API_HASH_PLATFORM) == 0;
}

cef_app_t* KestrelCefAppToCapi(CefApp* application) {
  if (!application) return nullptr;
  return CefAppCppToC_Wrap(CefRefPtr<CefApp>(application));
}

namespace {

// The native bridge is a privileged capability, not a general-purpose web
// preload. Keep it confined to Kestrel's bundled UI document. A user browser
// tab gets a distinct CEF request context and must never receive this object
// (or the message-router query functions it depends on).
bool is_trusted_kestrel_document(CefRefPtr<CefFrame> frame,
                                 const std::string& trusted_shell_url) {
  if (!frame || !frame->IsMain()) return false;
  const std::string url = frame->GetURL().ToString();
  return !trusted_shell_url.empty() && url == trusted_shell_url;
}

constexpr char kKestrelBridgeSource[] = R"JS(
(() => {
  const nativeQuery = globalThis.__kestrelNativeQuery;
  const nativeCancel = globalThis.__kestrelNativeCancel;
  if (typeof nativeQuery !== "function" || typeof nativeCancel !== "function") {
    throw new Error("Kestrel native Chromium bridge was unavailable.");
  }

  const request = (value) =>
    new Promise((resolve, reject) => {
      let settled = false;
      try {
        nativeQuery({
          request: JSON.stringify({ kind: "request", request: value }),
          persistent: false,
          onSuccess: (response) => {
            if (settled) return;
            settled = true;
            try {
              resolve(JSON.parse(response));
            } catch {
              reject(new Error("Kestrel native Chromium bridge returned invalid JSON."));
            }
          },
          onFailure: (_code, message) => {
            if (settled) return;
            settled = true;
            reject(new Error(message || "Kestrel native Chromium bridge failed."));
          },
        });
      } catch {
        reject(new Error("Kestrel native Chromium bridge could not send a request."));
      }
    });

  const subscribe = (channel, callback) => {
    let closed = false;
    let queryId;
    try {
      queryId = nativeQuery({
        request: JSON.stringify({ kind: "subscribe", channel }),
        persistent: true,
        onSuccess: (response) => {
          if (closed) return;
          try {
            callback(JSON.parse(response));
          } catch {
            // An invalid event is ignored at this narrow transport boundary.
          }
        },
        onFailure: () => {
          closed = true;
        },
      });
    } catch {
      closed = true;
    }
    return () => {
      if (closed || queryId === undefined) return;
      closed = true;
      nativeCancel(queryId);
    };
  };

  const bridge = Object.freeze({
    request,
    onBrowserEvent: (callback) => subscribe("browser-event", callback),
    onWindowFocus: (callback) => subscribe("window-focus", callback),
    onPasswordPrompt: (callback) => subscribe("password-prompt", callback),
    onPaymentPrompt: (callback) => subscribe("payment-prompt", callback),
    onBrowserCommand: (callback) => subscribe("browser-command", callback),
    onDeepLink: (callback) => subscribe("deep-link", callback),
    onExternalIntake: (callback) => subscribe("external-intake", callback),
    onSnapshot: (callback) => subscribe("snapshot", callback),
    onPetStatus: (callback) => subscribe("pet-status", callback),
    onPetActivity: (callback) => subscribe("pet-activity", callback),
    onRuntimeEvent: (callback) => subscribe("runtime-event", callback),
    onAgentStream: (callback) => subscribe("agent-stream", callback),
    onLocalRuntimeProgress: (callback) =>
      subscribe("local-runtime-progress", callback),
  });

  Object.defineProperty(globalThis, "kestrel", {
    configurable: false,
    enumerable: false,
    value: bridge,
    writable: false,
  });
  delete globalThis.__kestrelNativeQuery;
  delete globalThis.__kestrelNativeCancel;
})();
)JS";

}  // namespace

CefMessageRouterConfig KestrelBridgeRouterConfig() {
  CefMessageRouterConfig config;
  config.js_query_function = "__kestrelNativeQuery";
  config.js_cancel_function = "__kestrelNativeCancel";
  return config;
}

KestrelChromiumApp::KestrelChromiumApp(
    BrowserContextInitialized on_context_initialized,
    bool extension_workbench,
    bool user_extensions_enabled,
    std::string isolated_profile_root,
    DefaultClient default_client,
    std::string desktop_ui_path,
    std::string desktop_ui_extension_id,
    bool live_extensions_enabled,
    std::string trusted_shell_url)
    : on_context_initialized_(std::move(on_context_initialized)),
      default_client_(std::move(default_client)),
      extension_workbench_(extension_workbench),
      user_extensions_enabled_(user_extensions_enabled),
      isolated_profile_root_(std::move(isolated_profile_root)),
      desktop_ui_path_(std::move(desktop_ui_path)),
      desktop_ui_extension_id_(std::move(desktop_ui_extension_id)),
      live_extensions_enabled_(live_extensions_enabled),
      trusted_shell_url_(std::move(trusted_shell_url)) {}

void KestrelChromiumApp::OnBeforeCommandLineProcessing(
    const CefString& process_type,
    CefRefPtr<CefCommandLine> command_line) {
  kestrel::EnforceNativeSandboxPolicy(command_line);
  const uint32_t startup_policy = kestrel_native_chromium_startup_policy(
      process_type.empty(), extension_workbench_, user_extensions_enabled_,
      live_extensions_enabled_,
      command_line->HasSwitch("kestrel-live-extensions"),
      !desktop_ui_path_.empty());
  if (startup_policy == 0) return;

  // Chromium propagates browser-process switches to its helpers; limiting
  // Keychain policy selection to the browser process follows CEF's safety
  // guidance for child process command lines.
  {
    // Nonofficial Chromium builds include developer testing trials. Use the
    // shipped feature defaults, as Chromium recommends for other browsers;
    // testing trials can request helper bundle types Kestrel does not ship.
    if (startup_policy & kAppendDisableFieldTrialConfig)
      command_line->AppendSwitch("disable-field-trial-config");
    if (startup_policy & kAppendLiveExtensionsSwitch)
      command_line->AppendSwitch("kestrel-live-extensions");
    if (!desktop_ui_path_.empty()) {
#if defined(KESTREL_NATIVE_BROWSER_FRAME) && KESTREL_NATIVE_BROWSER_FRAME
      if (desktop_ui_extension_id_.size() != 32 ||
          desktop_ui_extension_id_.find_first_not_of("abcdefghijklmnop") !=
              std::string::npos) {
        std::cerr << "Kestrel's native browser frame has no valid UI extension identity."
                  << std::endl;
        return;
      }
#endif
      command_line->RemoveSwitch("disable-extensions");
      command_line->AppendSwitchWithValue("load-extension", desktop_ui_path_);
#if defined(KESTREL_NATIVE_BROWSER_FRAME) && KESTREL_NATIVE_BROWSER_FRAME
      if (!command_line->HasSwitch("kestrel-native-toolbar")) {
        command_line->AppendSwitch("kestrel-browser-frame");
        command_line->AppendSwitchWithValue("kestrel-shell-extension-id",
                                            desktop_ui_extension_id_);
        command_line->AppendSwitchWithValue("kestrel-shell-extension-path",
                                            desktop_ui_path_);
      }
#endif
    }
    const bool mock_keychain =
        kestrel::ConfigureKeychainPolicy(*command_line);
    const char* secret_storage_policy = mock_keychain ? "mock" : "system";
#if defined(KESTREL_NATIVE_BROWSER_FRAME) && KESTREL_NATIVE_BROWSER_FRAME
    // The reviewed custom CEF build has already accepted the profile-sealed
    // vault key before CEF initialization. `mock_keychain == false` alone does
    // not mean Chromium selected macOS Keychain in this lane.
    if (!mock_keychain) secret_storage_policy = "local-vault";
#endif
    std::cout << "KESTREL_NATIVE_SECRET_STORAGE selected="
              << secret_storage_policy << std::endl;
    // Kestrel starts local-first. The Chromium embed must not create a
    // background account, telemetry, component-updater, or reliability
    // network channel before a person explicitly chooses a provider route.
    if (startup_policy & kAppendDisableBackgroundNetworking)
      command_line->AppendSwitch("disable-background-networking");
    if (startup_policy & kAppendDisableComponentUpdate)
      command_line->AppendSwitch("disable-component-update");
    if (startup_policy & kAppendDisableComponentExtensionsWithBackgroundPages)
      command_line->AppendSwitch("disable-component-extensions-with-background-pages");
    // Extensions stay disabled unless the isolated Chrome-style workbench or
    // the opt-in user-browser extension lane is active. The privileged shell
    // still runs on a separate request context when user extensions are on.
    if (startup_policy & kAppendDisableExtensions)
      command_line->AppendSwitch("disable-extensions");
    if (user_extensions_enabled_) {
      if (startup_policy & kAppendRemoteDebuggingPipe)
        command_line->AppendSwitch("remote-debugging-pipe");
      // BrowserExtensionManager persists verified unpack paths through the
      // ChromiumExtensionRuntime file port. Apply them with Chromium's startup
      // --load-extension switch because CEF 152 has no LoadExtension API.
      // The host accepts --kestrel-cache-path <path>. Chromium only reads
      // --switch=value through GetSwitchValue, so use the already validated
      // profile root instead of reparsing that separate argument here.
      const std::vector<std::string> persisted = startup_policy & kLoadPersistedUserExtensions
          ? persisted_user_extension_paths(isolated_profile_root_)
          : std::vector<std::string>{};
      if (!persisted.empty()) {
        std::string joined = command_line->GetSwitchValue("load-extension").ToString();
        for (const auto& path : persisted) {
          if (!joined.empty()) joined.append(",");
          joined.append(path);
        }
        // AppendSwitchWithValue replaces the previous switch value; combine
        // explicit test paths with persisted registrations before setting it.
        command_line->AppendSwitchWithValue("load-extension", joined);
        std::cout << "KESTREL_NATIVE_CHROMIUM_USER_EXTENSION_PATHS count="
                  << persisted.size() << std::endl;
      }
    }
    if (startup_policy & kAppendDisableDefaultApps)
      command_line->AppendSwitch("disable-default-apps");
    if (startup_policy & kAppendDisableDomainReliability)
      command_line->AppendSwitch("disable-domain-reliability");
    if (startup_policy & kAppendDisableSync)
      command_line->AppendSwitch("disable-sync");
    if (startup_policy & kAppendMetricsRecordingOnly)
      command_line->AppendSwitch("metrics-recording-only");
    if (startup_policy & kAppendNoDefaultBrowserCheck)
      command_line->AppendSwitch("no-default-browser-check");
    if (startup_policy & kAppendNoFirstRun)
      command_line->AppendSwitch("no-first-run");
  }
}

void KestrelChromiumApp::OnRegisterCustomSchemes(
    CefRawPtr<CefSchemeRegistrar> registrar) {
  if (extension_workbench_ || !desktop_ui_path_.empty() || CefCommandLine::GetGlobalCommandLine()->HasSwitch("kestrel-chromium-desktop")) return;
  registrar->AddCustomScheme(
      "kestrel",
      CEF_SCHEME_OPTION_STANDARD | CEF_SCHEME_OPTION_SECURE |
          CEF_SCHEME_OPTION_DISPLAY_ISOLATED |
          CEF_SCHEME_OPTION_FETCH_ENABLED);
}

CefRefPtr<CefBrowserProcessHandler>
KestrelChromiumApp::GetBrowserProcessHandler() {
  return this;
}

CefRefPtr<CefRenderProcessHandler>
KestrelChromiumApp::GetRenderProcessHandler() {
  // The Chrome desktop uses ordinary extension documents and native messaging.
  // It has no CEF preload or privileged custom-scheme renderer in any tab.
  if (!desktop_ui_path_.empty() || CefCommandLine::GetGlobalCommandLine()->HasSwitch("kestrel-chromium-desktop")) return nullptr;
  return this;
}

void KestrelChromiumApp::OnContextInitialized() {
  if (on_context_initialized_) {
    on_context_initialized_();
  }
}

CefRefPtr<CefClient> KestrelChromiumApp::GetDefaultClient() {
  return default_client_ ? default_client_() : nullptr;
}

void KestrelChromiumApp::OnBeforeChildProcessLaunch(
    CefRefPtr<CefCommandLine> command_line) {
  if (!trusted_shell_url_.empty())
    command_line->AppendSwitchWithValue("kestrel-trusted-shell-url",
                                        trusted_shell_url_);
  if (!desktop_ui_path_.empty()) command_line->AppendSwitch("kestrel-chromium-desktop");
  if (extension_workbench_)
    command_line->AppendSwitch("kestrel-extension-workbench");
  if (user_extensions_enabled_)
    command_line->AppendSwitch("kestrel-user-extensions");
}

void KestrelChromiumApp::OnWebKitInitialized() {
  if (extension_workbench_) return;
  renderer_router_ = CefMessageRouterRendererSide::Create(
      KestrelBridgeRouterConfig());
}

void KestrelChromiumApp::OnContextCreated(
    CefRefPtr<CefBrowser> browser,
    CefRefPtr<CefFrame> frame,
    CefRefPtr<CefV8Context> context) {
  if (!is_trusted_kestrel_document(frame, trusted_shell_url_) ||
      !renderer_router_) {
    return;
  }
  renderer_router_->OnContextCreated(browser, frame, context);
  CefRefPtr<CefV8Value> result;
  CefRefPtr<CefV8Exception> exception;
  if (!context->Eval(
          kKestrelBridgeSource,
          "kestrel-native-chromium-bridge.js",
          1,
          result,
          exception)) {
    std::cerr << "Kestrel could not install its native Chromium renderer bridge."
              << std::endl;
  } else {
    std::cout << "KESTREL_NATIVE_CHROMIUM_RENDERER_BRIDGE_READY"
              << std::endl;
  }
}

void KestrelChromiumApp::OnContextReleased(
    CefRefPtr<CefBrowser> browser,
    CefRefPtr<CefFrame> frame,
    CefRefPtr<CefV8Context> context) {
  if (is_trusted_kestrel_document(frame, trusted_shell_url_) &&
      renderer_router_) {
    renderer_router_->OnContextReleased(browser, frame, context);
  }
}

bool KestrelChromiumApp::OnProcessMessageReceived(
    CefRefPtr<CefBrowser> browser,
    CefRefPtr<CefFrame> frame,
    CefProcessId source_process,
    CefRefPtr<CefProcessMessage> message) {
  return renderer_router_ &&
         renderer_router_->OnProcessMessageReceived(
             browser, frame, source_process, message);
}
