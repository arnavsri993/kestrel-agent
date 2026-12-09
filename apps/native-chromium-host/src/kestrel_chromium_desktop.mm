#import <Cocoa/Cocoa.h>
#import <AVFoundation/AVFoundation.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <ServiceManagement/ServiceManagement.h>
#import <Sparkle/Sparkle.h>
#include <algorithm>
#include <poll.h>
#include <pwd.h>
#include <cstring>
#include <functional>
#include <atomic>
#include <memory>
#include <mutex>
#include <strings.h>
#include <cerrno>
#include <limits.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <signal.h>
#include <unistd.h>
#include <iostream>
#include <map>
#include <set>
#include <string>
#include <vector>
#include "kestrel_profile_reservation.h"
#include "kestrel_native_run_loop_dispatch.h"
#include "include/cef_app.h"
#include "include/cef_browser.h"
#include "include/cef_client.h"
#include "include/cef_command_line.h"
#include "include/cef_life_span_handler.h"
#include "include/cef_focus_handler.h"
#include "include/cef_display_handler.h"
#include "include/cef_load_handler.h"
#include "include/cef_parser.h"
#include "include/cef_permission_handler.h"
#include "include/cef_task.h"
#include "include/cef_id_mappers.h"
#include "include/cef_path_util.h"
#include "kestrel_chromium_app.h"
#include "kestrel_cef_lifecycle.h"
#include "kestrel_chromium_desktop.h"
#include "native_external_url_queue.h"
#include "native_external_url_validation.h"
#include "native_dialog_paths.h"
#include "native_system_integration.h"
#include "native_isolated_automation.h"
#include "native_computer_use.h"
#include "native_microphone_policy.h"
#include "native_broker_environment.h"
#include "kestrel_native_core_keychain.h"
#include "kestrel_browser_local_vault.h"
#include "kestrel_native_browser_vault_bridge.h"
#include "kestrel_native_core_key_dispatch.h"
#include "kestrel_native_profile_transfer.h"

namespace {
#if defined(KESTREL_NATIVE_BROWSER_FRAME) && KESTREL_NATIVE_BROWSER_FRAME
constexpr bool kNativeBrowserFrameEnabled = true;
#else
constexpr bool kNativeBrowserFrameEnabled = false;
#endif

bool RequestNativeWindow(bool dock_activation);

void SendDesktopHostResponse(NSTask* broker, NSPipe* input, NSString* request_id,
							 NSDictionary* response) {
	if (!broker.running || !request_id.length || !response) return;
	NSData* bytes = [NSJSONSerialization dataWithJSONObject:@{@"kind": @"host-response",
		@"id": request_id, @"response": response} options:0 error:nil];
	if (!bytes) return;
	NSMutableData* line = [bytes mutableCopy];
	[line appendBytes:"\n" length:1];
	@try { [input.fileHandleForWriting writeData:line]; } @catch (NSException*) {}
}

bool IsNativeBrowserVaultRequestType(NSString* type) {
	static NSSet<NSString*>* supported = [NSSet setWithArray:@[
		@"autofill-profile-get", @"autofill-profile-save", @"password-list",
		@"password-add", @"password-remove", @"password-update-username",
		@"password-update", @"password-copy", @"password-reveal",
		@"native-password-fill-credential"]];
	return [supported containsObject:type];
}

class OpenKestrelNewTabTask final : public CefTask {
 public:
  OpenKestrelNewTabTask(CefRefPtr<CefBrowser> browser, std::string expected, std::string ui)
      : browser_(browser), expected_(std::move(expected)), ui_(std::move(ui)) {}
  void Execute() override {
    if (browser_->IsValid() && browser_->GetMainFrame()->GetURL() == expected_)
      browser_->GetMainFrame()->LoadURL(ui_);
  }
 private:
  CefRefPtr<CefBrowser> browser_;
  const std::string expected_, ui_;
  IMPLEMENT_REFCOUNTING(OpenKestrelNewTabTask);
};
class DesktopClient final : public CefClient, public CefLifeSpanHandler, public CefFocusHandler, public CefDisplayHandler, public CefLoadHandler, public CefPermissionHandler {
 public:
  using NativeComputerReply = std::function<void(const std::string&, bool, const std::string&, const std::string&)>;
  DesktopClient(std::string ui_url, NativeIsolatedAutomation::Reply automation_reply,
                NativeComputerReply native_computer_reply,
                bool browser_frame_enabled)
      : ui_url_(std::move(ui_url)), automation_reply_(std::move(automation_reply)),
        native_computer_reply_(std::move(native_computer_reply)),
        browser_frame_enabled_(browser_frame_enabled) {}
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefFocusHandler> GetFocusHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefPermissionHandler> GetPermissionHandler() override { return this; }
  bool OnRequestMediaAccessPermission(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame,
      const CefString& origin, uint32_t requested, CefRefPtr<CefMediaAccessCallback> callback) override {
    const auto decision = NativeMicrophonePolicy(ui_url_, origin.ToString(),
        frame ? frame->GetURL().ToString() : "", frame && frame->IsMain(), requested,
        CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE,
        [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized);
    if (decision == NativeMicrophoneDecision::kChromiumDefault) return false;
    if (decision == NativeMicrophoneDecision::kAllowAudio) callback->Continue(CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE);
    else callback->Cancel();
    return true;
  }
  void OnTitleChange(CefRefPtr<CefBrowser> browser, const CefString&) override {
    SetKestrelWindowTitle(browser);
  }
  void OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int http_status) override {
    if (frame->IsMain() && frame->GetURL() == ui_url_ && http_status >= 200 && http_status < 400)
      std::cout << "KESTREL_CHROMIUM_DESKTOP_DOCUMENT_LOADED" << std::endl;
    if (frame->IsMain() && first_browser_ && browser->IsSame(first_browser_) &&
        frame->GetURL() == "about:blank") {
      // The first document wakes a dormant MV3 worker through runtime.connect.
      // Core authentication must not be a prerequisite for opening that page.
      document_ready_ = true;
      OpenUiWhenReady();
    }
  }
  void OnLoadError(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                   ErrorCode code, const CefString& text, const CefString& failed_url) override {
    if (!frame->IsMain() || failed_url != ui_url_ || code == ERR_ABORTED || startup_retries_ >= 10) return;
    ++startup_retries_;
    // Chrome registers unpacked resources asynchronously on a fresh profile.
    // Retry only the owned first document, and only while its URL is unchanged.
    CefPostDelayedTask(TID_UI, new OpenKestrelNewTabTask(browser, frame->GetURL(), ui_url_), 200);
  }
  void OnAddressChange(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString& address) override {
    const std::string url = address;
    if (frame->IsMain() && (url == "chrome://newtab/" || url == "chrome://new-tab-page/"))
      CefPostTask(TID_UI, new OpenKestrelNewTabTask(browser, url, ui_url_));
  }
  void OnGotFocus(CefRefPtr<CefBrowser> browser) override {
    active_id_ = browser->GetIdentifier();
    SetKestrelWindowTitle(browser);
  }
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
    browsers_[browser->GetIdentifier()] = browser;
    browser->GetHost()->SetAccessibilityState(STATE_ENABLED);
    SetKestrelWindowTitle(browser);
    if (!first_browser_) first_browser_ = browser;
    PresentFirstWindow(browser);
    OpenUiWhenReady();
    if (closing_) browser->GetHost()->CloseBrowser(true);
    std::cout << "KESTREL_CHROMIUM_DESKTOP_TAB_READY pid=" << getpid() << std::endl;
  }
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    browsers_.erase(browser->GetIdentifier());
    if (first_browser_ && first_browser_->GetIdentifier() == browser->GetIdentifier())
      first_browser_ = browsers_.empty() ? nullptr : browsers_.begin()->second;
    std::cout << "KESTREL_CHROMIUM_DESKTOP_TAB_CLOSED remaining=" << browsers_.size() << std::endl;
    // Closing a macOS window must not terminate active Core work. Quit owns
    // the process lifetime; Dock activation and New Window can reopen Home.
    MaybeQuit();
  }
  void Close() {
    if (closing_) return;
    closing_ = true;
    if (automation_) {
      CefRefPtr<DesktopClient> self = this;
      automation_->Shutdown([self] { self->automation_closed_ = true; self->MaybeQuit(); });
    }
    if (browsers_.empty()) { MaybeQuit(); return; }
    const auto snapshot = browsers_;
    for (const auto& [id, browser] : snapshot) browser->GetHost()->CloseBrowser(true);
  }
  void AutomationRequest(const std::string& id, CefRefPtr<CefDictionaryValue> request) {
    if (closing_ || automation_resetting_) { automation_reply_(id, false, "", "The native browser is shutting down or resetting its isolated sessions."); return; }
    if (!automation_) {
      automation_closed_ = false;
      automation_ = std::make_unique<NativeIsolatedAutomation>(Active(), automation_reply_);
    }
    automation_->Request(id, request);
  }
  void AutomationCancel(const std::string& id) { if (automation_) automation_->Cancel(id); }
  void NativeComputerRequest(const std::string& id, CefRefPtr<CefDictionaryValue> request);
  bool PrepareNativeComputerRequest(const std::string& id);
  void NativeComputerCancel(const std::string& id);
  void CompleteNativeComputerCapture(const std::string& id, bool ok, const std::string& error, const std::string& result);
  void AutomationReset(std::function<void()> done) {
    if (automation_resetting_) return; // The private broker permits one barrier at a time.
    automation_resetting_ = true;
    if (!automation_) { automation_resetting_ = false; if (done) done(); return; }
    CefRefPtr<DesktopClient> self = this;
    automation_->Shutdown([self, done] {
      self->automation_closed_ = true;
      self->automation_.reset();
      self->automation_resetting_ = false;
      if (done) done();
      self->MaybeQuit();
    });
  }
  void UiReady() { ui_ready_ = true; OpenUiWhenReady(); }
  CefRefPtr<CefBrowser> Active() {
    const auto active = browsers_.find(active_id_);
    return active != browsers_.end() ? active->second : first_browser_;
  }
  void OpenWindow(const std::string& url = "") {
    if (closing_) return;
    CefWindowInfo window;
    window.runtime_style = CEF_RUNTIME_STYLE_CHROME;
    CefBrowserSettings settings;
    const std::string initial_url = url.empty()
        ? (browser_frame_enabled_ && !ui_ready_ ? "about:blank" : ui_url_)
        : url;
    CefBrowserHost::CreateBrowserSync(window, this, initial_url, settings, nullptr, nullptr);
  }
  void Reopen() {
    if (closing_) return;
    const auto browser = Active();
    if (!browser) { RequestNativeWindow(true); return; }
    NSView* view = (__bridge NSView*)browser->GetHost()->GetWindowHandle();
    NSWindow* window = view.window;
    if (window.miniaturized) [window deminiaturize:nil];
    [window makeKeyAndOrderFront:nil];
  }
  void OpenSettings() {
    const auto browser = Active();
    if (browser) browser->GetMainFrame()->LoadURL(ui_url_ + "?app=settings");
    else OpenWindow(ui_url_ + "?app=settings");
  }
 private:
  static void SetKestrelWindowTitle(CefRefPtr<CefBrowser> browser) {
    if (!browser || !browser->IsValid()) return;
    NSView* view = (__bridge NSView*)browser->GetHost()->GetWindowHandle();
    NSWindow* window = view.window;
    if (window && ![window.title isEqualToString:@"Kestrel"]) window.title = @"Kestrel";
  }
  void MaybeQuit() { if (closing_ && browsers_.empty() && automation_closed_) kestrel_cef_quit_message_loop(); }
  void PresentFirstWindow(CefRefPtr<CefBrowser> browser) {
    if (initial_window_presented_ || initial_window_presentation_pending_ || !browser) return;
    initial_window_presentation_pending_ = true;
    CefRefPtr<DesktopClient> self = this;
    KestrelDispatchToMainRunLoop(^{
      self->AttemptFirstWindowPresentation(browser, 0);
    });
  }
  void AttemptFirstWindowPresentation(CefRefPtr<CefBrowser> browser, int attempt) {
    if (initial_window_presented_ || !initial_window_presentation_pending_) return;
    if (!browser || !browser->IsValid() || !first_browser_ ||
        !browser->IsSame(first_browser_)) {
      initial_window_presentation_pending_ = false;
      initial_window_activation_requested_ = false;
      if (first_browser_ && first_browser_->IsValid()) PresentFirstWindow(first_browser_);
      return;
    }

    NSView* view = (__bridge NSView*)browser->GetHost()->GetWindowHandle();
    NSWindow* window = view.window;
    if (!window) {
      RetryFirstWindowPresentation(browser, attempt);
      return;
    }

    if (!initial_window_activation_requested_) {
      initial_window_activation_requested_ = true;
      if (window.miniaturized) [window deminiaturize:nil];
      // The first window is created for an explicit app launch. A direct
      // executable launch has no Launch Services activation handoff, so ask
      // AppKit to activate the app even when another app is foreground.
      [NSApp unhide:nil];
      const BOOL activation_requested =
          [[NSRunningApplication currentApplication] activateWithOptions:NSApplicationActivateIgnoringOtherApps];
      [window makeKeyAndOrderFront:nil];
      std::cout << "KESTREL_CHROMIUM_WINDOW_PRESENTATION_REQUESTED activation="
                << (activation_requested ? 1 : 0) << std::endl;
    }

    if (window.isVisible && NSApp.isActive && window.isKeyWindow) {
      initial_window_presentation_pending_ = false;
      initial_window_presented_ = true;
      std::cout << "KESTREL_CHROMIUM_WINDOW_PRESENTED visible=1 key=1 active=1"
                << std::endl;
      return;
    }
    RetryFirstWindowPresentation(browser, attempt);
  }
  void RetryFirstWindowPresentation(CefRefPtr<CefBrowser> browser, int attempt) {
    constexpr int kMaxPresentationAttempts = 30;
    if (attempt >= kMaxPresentationAttempts) {
      initial_window_presentation_pending_ = false;
      std::cerr << "Kestrel's first Chromium window did not become visible and active."
                << std::endl;
      return;
    }
    CefRefPtr<DesktopClient> self = this;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC),
        dispatch_get_main_queue(), ^{
          self->AttemptFirstWindowPresentation(browser, attempt + 1);
        });
  }
  void OpenUiWhenReady() {
    if (!document_ready_ || ui_opened_ || !first_browser_) return;
    // The first blank document wakes the bundled extension and native bridge.
    // In the custom-frame build, wait for that authenticated bridge handshake,
    // then load the real Kestrel Home in Chromium's content area beneath the
    // separate BrowserView frame. The frame itself only renders browser chrome.
    if (browser_frame_enabled_ && !ui_ready_) return;
    const std::string url = first_browser_->GetMainFrame()->GetURL();
    if (url.empty() || url == "about:blank") {
      ui_opened_ = true;
      first_browser_->GetMainFrame()->LoadURL(ui_url_);
    }
  }
  const std::string ui_url_;
  NativeIsolatedAutomation::Reply automation_reply_;
  NativeComputerReply native_computer_reply_;
  const bool browser_frame_enabled_;
  std::set<std::string> native_computer_cancelled_;
  std::set<std::string> native_computer_active_;
  std::mutex native_computer_mutex_;
  std::map<std::string, std::shared_ptr<std::atomic_bool>> native_computer_cancel_tokens_;
  std::unique_ptr<NativeIsolatedAutomation> automation_;
  bool automation_closed_ = true;
  bool automation_resetting_ = false;
  bool ui_ready_ = false;
  bool initial_window_presented_ = false;
  bool document_ready_ = false;
  int startup_retries_ = 0;
  bool ui_opened_ = false;
  CefRefPtr<CefBrowser> first_browser_;
  bool closing_ = false;
  bool initial_window_presentation_pending_ = false;
  bool initial_window_activation_requested_ = false;
  int active_id_ = -1;
  std::map<int, CefRefPtr<CefBrowser>> browsers_;
  IMPLEMENT_REFCOUNTING(DesktopClient);
};
class NativeComputerCaptureResultTask final : public CefTask {
 public:
  NativeComputerCaptureResultTask(CefRefPtr<DesktopClient> client, std::string id,
      bool ok, std::string error, std::string result)
      : client_(std::move(client)), id_(std::move(id)), ok_(ok),
        error_(std::move(error)), result_(std::move(result)) {}
  void Execute() override { if (client_) client_->CompleteNativeComputerCapture(id_, ok_, error_, result_); }
 private:
  CefRefPtr<DesktopClient> client_;
  std::string id_, error_, result_;
  bool ok_;
  IMPLEMENT_REFCOUNTING(NativeComputerCaptureResultTask);
};

void DesktopClient::NativeComputerRequest(const std::string& id, CefRefPtr<CefDictionaryValue> request) {
  if (closing_ || id.empty() || id.size() > 100 || !id.starts_with("native-computer-") || !request || request->GetType("operation") != VTYPE_STRING) {
    native_computer_reply_(id, false, "", "Native desktop request was invalid or unavailable."); return;
  }
  const std::string operation = request->GetString("operation").ToString();
  std::shared_ptr<std::atomic_bool> token;
  { std::lock_guard<std::mutex> lock(native_computer_mutex_); const auto found = native_computer_cancel_tokens_.find(id); if (found != native_computer_cancel_tokens_.end()) token = found->second; }
  if (!token) { native_computer_reply_(id, false, "", "Native desktop request was not registered."); return; }
  if (operation == "native-computer-permissions") {
    CompleteNativeComputerCapture(id, true, "", NativeComputerUseService::PermissionStatusJson()); return;
  }
  if (operation == "native-computer-context") {
    NativeComputerUseIdentity identity; std::string error;
    if (!NativeComputerUseService::CurrentIdentity(&identity, &error)) CompleteNativeComputerCapture(id, false, error, "");
    else CompleteNativeComputerCapture(id, true, "", NativeComputerUseService::IdentityJson(identity));
    return;
  }
  if (operation == "native-computer-capture") {
    CefRefPtr<DesktopClient> self(this);
    NativeComputerUseService::Capture([self, id](bool ok, const std::string& error, const std::string& result) {
      CefPostTask(TID_UI, new NativeComputerCaptureResultTask(self, id, ok, error, result));
    });
    return;
  }
  if (operation == "native-computer-act") {
    std::string error;
    if (NativeComputerUseService::Act(request, &error, [token] { return !token->load(); })) CompleteNativeComputerCapture(id, true, "", "{\"performed\":true}");
    else CompleteNativeComputerCapture(id, false, error, "");
    return;
  }
  if (operation == "native-computer-open-settings") {
    std::string error;
    if (request->GetType("surface") != VTYPE_STRING || !NativeComputerUseService::OpenSettings(request->GetString("surface").ToString(), &error)) CompleteNativeComputerCapture(id, false, error.empty() ? "Native privacy settings request was invalid." : error, "");
    else CompleteNativeComputerCapture(id, true, "", "null");
    return;
  }
  CompleteNativeComputerCapture(id, false, "Native desktop operation is unsupported.", "");
}
bool DesktopClient::PrepareNativeComputerRequest(const std::string& id) {
  if (id.empty() || id.size() > 100 || !id.starts_with("native-computer-")) return false;
  std::lock_guard<std::mutex> lock(native_computer_mutex_);
  if (native_computer_active_.size() >= 4 || native_computer_active_.count(id)) return false;
  native_computer_active_.insert(id);
  native_computer_cancel_tokens_[id] = std::make_shared<std::atomic_bool>(false);
  return true;
}
void DesktopClient::NativeComputerCancel(const std::string& id) {
  std::lock_guard<std::mutex> lock(native_computer_mutex_);
  const auto found = native_computer_cancel_tokens_.find(id);
  if (found != native_computer_cancel_tokens_.end()) found->second->store(true);
  if (native_computer_active_.count(id)) native_computer_cancelled_.insert(id);
}
void DesktopClient::CompleteNativeComputerCapture(const std::string& id, bool ok, const std::string& error, const std::string& result) {
  bool cancelled = false;
  { std::lock_guard<std::mutex> lock(native_computer_mutex_);
    native_computer_active_.erase(id); native_computer_cancel_tokens_.erase(id);
    cancelled = native_computer_cancelled_.erase(id) > 0;
  }
  if (cancelled) return;
  native_computer_reply_(id, ok, result, error);
}

CefRefPtr<DesktopClient> desktop_client;
NSFileHandle* desktop_broker_input;
bool desktop_bridge_ready = false;
bool desktop_window_closing = false;
unsigned long long native_window_sequence = 0;
std::set<std::string> native_window_pending;
std::set<std::string> native_window_dispatched;
std::vector<std::string> native_window_waiting;
std::string dock_window_pending;
const auto native_core_profile_key_store = std::make_shared<NativeCoreProfileKeyStore>();
NativeCoreKeyDispatcher native_core_key_dispatcher;
NativeCoreKeyDispatcher::OwnerToken native_core_key_owner;
bool native_core_key_failure_notified = false;
void ShowNativeDataUnlockFailure() {
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = @"Kestrel data couldn’t be unlocked";
  alert.informativeText = @"Chats, memory and saved connections are unavailable. Your existing data has been kept. Quit and reopen Kestrel on this Mac to retry. Keep the original profile and local vault; resetting them will not recover your data.";
  [alert addButtonWithTitle:@"OK"];
  [alert addButtonWithTitle:@"Quit Kestrel"];
  if ([alert runModal] == NSAlertSecondButtonReturn) [NSApp terminate:nil];
}
void DispatchNativeWindow(const std::string& id) {
  if (desktop_window_closing || !desktop_broker_input || !desktop_bridge_ready || !native_window_pending.count(id)) return;
  NSString* ns_id = [NSString stringWithUTF8String:id.c_str()];
  NSData* bytes = [NSJSONSerialization dataWithJSONObject:@{@"kind":@"open-native-window", @"id":ns_id} options:0 error:nil];
  if (!bytes) { native_window_pending.erase(id); if (dock_window_pending == id) dock_window_pending.clear(); return; }
  NSMutableData* line = [bytes mutableCopy]; [line appendBytes:"\n" length:1];
  native_window_dispatched.insert(id);
  @try { [desktop_broker_input writeData:line]; }
  @catch (NSException*) { std::cerr << "New window delivery was interrupted; check Kestrel before retrying." << std::endl; }
  const std::string request_id = id;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    if (native_window_pending.erase(request_id)) {
      native_window_dispatched.erase(request_id);
      if (dock_window_pending == request_id) dock_window_pending.clear();
      std::cerr << "New window delivery timed out; check Kestrel before retrying." << std::endl;
    }
  });
}
bool RequestNativeWindow(bool dock_activation) {
  if (desktop_window_closing) return false;
  if (dock_activation && !dock_window_pending.empty()) return true;
  if (native_window_pending.size() >= 8) { std::cerr << "Kestrel has too many pending new-window requests." << std::endl; return false; }
  const std::string id = "window-" + std::to_string(++native_window_sequence);
  native_window_pending.insert(id);
  if (dock_activation) dock_window_pending = id;
  if (desktop_bridge_ready) DispatchNativeWindow(id);
  else native_window_waiting.push_back(id);
  return true;
}
void CancelNativeWindowRequests() {
  desktop_window_closing = true;
  desktop_bridge_ready = false;
  native_window_pending.clear();
  native_window_dispatched.clear();
  native_window_waiting.clear();
  dock_window_pending.clear();
}
NativeExternalUrlQueue external_urls([](const std::string& id, const std::string& url) {
  if (!desktop_broker_input || !desktop_client || ![NSThread isMainThread]) return false;
  // The authenticated extension worker creates the Chrome-owned window when none exists.
  if (desktop_client->Active()) desktop_client->Reopen();
  NSString* ns_id = [NSString stringWithUTF8String:id.c_str()];
  NSString* ns_url = [NSString stringWithUTF8String:url.c_str()];
  if (!ns_id || !ns_url) return false;
  NSData* bytes = [NSJSONSerialization dataWithJSONObject:@{@"kind":@"external-open-url", @"id":ns_id, @"url":ns_url} options:0 error:nil];
  if (!bytes) return false;
  NSMutableData* line = [bytes mutableCopy]; [line appendBytes:"\n" length:1];
  @try { [desktop_broker_input writeData:line]; return true; }
  @catch (NSException*) {
    // A failed pipe write can be partial. Never replay an ambiguous dispatch.
    std::cerr << "External link delivery was interrupted; check the browser before retrying." << std::endl;
    return true;
  }
});
bool desktop_default_browser_pending = false;
NSSavePanel* desktop_workspace_panel;
NSString* desktop_workspace_panel_id;
NSString* Argument(int argc, char** argv, const char* name) {
  for (int i = 1; i + 1 < argc; ++i) if (std::string(argv[i]) == name) return [NSString stringWithUTF8String:argv[i + 1]];
  return nil;
}
bool HasArgument(int argc, char** argv, const char* name) {
  for (int i = 1; i < argc; ++i) if (std::string(argv[i]) == name) return true;
  return false;
}
}

bool EnqueueKestrelExternalURL(NSURL* url) {
  if (![NSThread isMainThread] || !IsAllowedKestrelExternalURL(url)) return false;
  NSString* text = url.absoluteString;
  const char* utf8 = text.UTF8String;
  return utf8 && external_urls.Enqueue(utf8);
}

@interface KestrelChromiumMenuTarget : NSObject <NSMenuItemValidation>
- (void)chromeCommand:(NSMenuItem*)item;
- (void)settings:(id)sender;
- (void)transferCore:(id)sender;
- (void)recoverCore:(id)sender;
- (void)previousCore:(id)sender;
@end
static KestrelNativeProfileTransferController* desktop_profile_transfer;
@implementation KestrelChromiumMenuTarget
- (void)chromeCommand:(NSMenuItem*)item {
  const auto browser = desktop_client ? desktop_client->Active() : nullptr;
  if (!browser && desktop_client && ([item.representedObject isEqualToString:@"IDC_NEW_WINDOW"] || [item.representedObject isEqualToString:@"IDC_NEW_TAB"])) {
    RequestNativeWindow(false); return;
  }
  const int command = cef_id_for_command_id_name([item.representedObject UTF8String]);
  if (browser && command >= 0) browser->GetHost()->ExecuteChromeCommand(command, CEF_WOD_CURRENT_TAB);
}
- (void)settings:(id)sender { if (desktop_client) desktop_client->OpenSettings(); }
- (void)transferCore:(id)sender { [desktop_profile_transfer beginTransfer]; }
- (void)recoverCore:(id)sender { [desktop_profile_transfer reviewInterruptedTransfers]; }
- (void)previousCore:(id)sender { [desktop_profile_transfer restorePrevious]; }
- (BOOL)validateMenuItem:(NSMenuItem*)item {
  if (item.action == @selector(transferCore:) || item.action == @selector(recoverCore:) || item.action == @selector(previousCore:)) return [desktop_profile_transfer canBegin];
  const auto browser = desktop_client ? desktop_client->Active() : nullptr;
  if (item.action != @selector(chromeCommand:)) return desktop_client != nullptr;
  if (!browser && desktop_client && ([item.representedObject isEqualToString:@"IDC_NEW_WINDOW"] || [item.representedObject isEqualToString:@"IDC_NEW_TAB"])) return YES;
  const int command = cef_id_for_command_id_name([item.representedObject UTF8String]);
  return browser && command >= 0 && browser->GetHost()->CanExecuteChromeCommand(command);
}
@end

static KestrelChromiumMenuTarget* desktop_menu_target;
static SPUStandardUpdaterController* native_update_controller;

SPUStandardUpdaterController* CreateNativeUpdateControllerIfConfigured() {
  NSBundle* bundle = [NSBundle mainBundle];
  id feed = [bundle objectForInfoDictionaryKey:@"SUFeedURL"];
  id key = [bundle objectForInfoDictionaryKey:@"SUPublicEDKey"];
  if (![feed isKindOfClass:[NSString class]] || [(NSString*)feed length] == 0 ||
      ![key isKindOfClass:[NSString class]] || [(NSString*)key length] == 0) {
    return nil;
  }

  // Native release builds insert only a reviewed HTTPS appcast and its
  // Ed25519 key. Automatic checks and installations remain disabled; only a
  // user-initiated menu action can start an update. A signed two-version
  // canary must prove Sparkle's quit, install, and relaunch behavior.
  SPUStandardUpdaterController* controller =
      [[SPUStandardUpdaterController alloc] initWithStartingUpdater:NO
                                                  updaterDelegate:nil
                                               userDriverDelegate:nil];
  [controller startUpdater];
  return controller;
}

static void InstallDesktopMenu() {
  desktop_menu_target = [[KestrelChromiumMenuTarget alloc] init];
  native_update_controller = CreateNativeUpdateControllerIfConfigured();
  NSMenu* main = [[NSMenu alloc] init];
  auto submenu = [main](NSString* title) {
    NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
    NSMenu* menu = [[NSMenu alloc] initWithTitle:title]; item.submenu = menu; [main addItem:item]; return menu;
  };
  auto command = [](NSMenu* menu, NSString* title, NSString* name, NSString* key, NSEventModifierFlags modifiers) {
    NSMenuItem* item = [menu addItemWithTitle:title action:@selector(chromeCommand:) keyEquivalent:key];
    item.target = desktop_menu_target; item.representedObject = name; item.keyEquivalentModifierMask = modifiers;
  };
  const auto cmd = NSEventModifierFlagCommand;
  NSMenu* app_menu = submenu(@"Kestrel");
  [app_menu addItemWithTitle:@"About Kestrel" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
  if (native_update_controller) {
    NSMenuItem* updates = [app_menu addItemWithTitle:@"Check for Updates…"
                                               action:@selector(checkForUpdates:)
                                        keyEquivalent:@""];
    updates.target = native_update_controller;
    [app_menu addItem:NSMenuItem.separatorItem];
  }
  NSMenuItem* settings = [app_menu addItemWithTitle:@"Settings…" action:@selector(settings:) keyEquivalent:@","]; settings.target = desktop_menu_target;
  NSMenuItem* transfer = [app_menu addItemWithTitle:@"Transfer Conversations & Memory…" action:@selector(transferCore:) keyEquivalent:@""]; transfer.target = desktop_menu_target;
  NSMenuItem* recovery = [app_menu addItemWithTitle:@"Review Interrupted Transfers…" action:@selector(recoverCore:) keyEquivalent:@""]; recovery.target = desktop_menu_target;
  NSMenuItem* previous = [app_menu addItemWithTitle:@"Use Previous Data Profile…" action:@selector(previousCore:) keyEquivalent:@""]; previous.target = desktop_menu_target;
  [app_menu addItem:NSMenuItem.separatorItem];
  [app_menu addItemWithTitle:@"Hide Kestrel" action:@selector(hide:) keyEquivalent:@"h"];
  [app_menu addItemWithTitle:@"Quit Kestrel" action:@selector(terminate:) keyEquivalent:@"q"];
  NSMenu* file = submenu(@"File");
  command(file,@"New Tab",@"IDC_NEW_TAB",@"t",cmd);
  command(file,@"New Window",@"IDC_NEW_WINDOW",@"n",cmd);
  command(file,@"Reopen Closed Tab",@"IDC_RESTORE_TAB",@"t",cmd|NSEventModifierFlagShift);
  command(file,@"Close Tab",@"IDC_CLOSE_TAB",@"w",cmd);
  [file addItem:NSMenuItem.separatorItem];
  command(file,@"Print…",@"IDC_PRINT",@"p",cmd);
  NSMenu* edit = submenu(@"Edit");
  [edit addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
  NSMenuItem* redo = [edit addItemWithTitle:@"Redo" action:@selector(redo:) keyEquivalent:@"z"]; redo.keyEquivalentModifierMask = cmd|NSEventModifierFlagShift;
  [edit addItem:NSMenuItem.separatorItem];
  [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
  [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
  [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
  [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
  command(edit,@"Find…",@"IDC_FIND",@"f",cmd);
  NSMenu* view = submenu(@"View");
  command(view,@"Open Location…",@"IDC_FOCUS_LOCATION",@"l",cmd);
  command(view,@"Reload",@"IDC_RELOAD",@"r",cmd);
  command(view,@"Zoom In",@"IDC_ZOOM_PLUS",@"=",cmd);
  command(view,@"Zoom Out",@"IDC_ZOOM_MINUS",@"-",cmd);
  command(view,@"Actual Size",@"IDC_ZOOM_NORMAL",@"0",cmd);
  NSMenu* history = submenu(@"History");
  command(history,@"Back",@"IDC_BACK",@"[",cmd);
  command(history,@"Forward",@"IDC_FORWARD",@"]",cmd);
  command(history,@"Show History",@"IDC_SHOW_HISTORY",@"y",cmd);
  NSMenu* bookmarks = submenu(@"Bookmarks");
  command(bookmarks,@"Bookmark This Tab",@"IDC_BOOKMARK_THIS_TAB",@"d",cmd);
  command(bookmarks,@"Bookmark Manager",@"IDC_SHOW_BOOKMARK_MANAGER",@"",cmd);
  NSMenu* window = submenu(@"Window");
  [window addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
  [window addItemWithTitle:@"Zoom" action:@selector(performZoom:) keyEquivalent:@""];
  NSApp.windowsMenu = window;
  NSApp.mainMenu = main;
}

bool CloseKestrelChromiumDesktop() {
  native_core_key_dispatcher.InvalidateOwner(native_core_key_owner);
  if (!desktop_client) return false;
  [desktop_profile_transfer shutdown];
  // A synchronous native alert may be running inside an earlier main-queue
  // callback. Unwind it before asking Chromium to close its owned browsers.
  if (NSApp.modalWindow) [NSApp abortModal];
  external_urls.SetReady(false);
  CancelNativeWindowRequests();
  if (desktop_workspace_panel) [desktop_workspace_panel cancel:nil];
  if (desktop_broker_input) {
    @try { [desktop_broker_input closeFile]; } @catch (NSException*) {}
    desktop_broker_input = nil;
  }
  desktop_client->Close();
  return true;
}

bool ReopenKestrelChromiumDesktop() {
  if (!desktop_client) return false;
  desktop_client->Reopen();
  return true;
}

// Only an owned, private, separately marked default profile may reopen without
// another choice. Never infer ownership from a pre-existing nonempty folder.
static NSString* DefaultNativeProfile() {
  NSFileManager* files = NSFileManager.defaultManager;
  struct passwd* user = getpwuid(getuid());
  if (!user || !user->pw_dir) return nil;
  NSString* home = [NSString stringWithUTF8String:user->pw_dir];
  NSString* support = [home stringByAppendingPathComponent:@"Library/Application Support"];
  NSString* legacy = [support stringByAppendingPathComponent:@"Kestrel"];
  NSString* root = [support stringByAppendingPathComponent:@"Kestrel Native"];
  NSString* profile = [root stringByAppendingPathComponent:@"Default"];
  const char* test_env = getenv("KESTREL_NATIVE_TEST_PROFILE_ROOT");
  const bool test = test_env && *test_env;
  if (test) {
    // A private, already-existing directory inside macOS's per-user temporary
    // directory permits a no-CLI canary without touching a real profile.
    char temporary[PATH_MAX]{};
    char resolved_temp[PATH_MAX]{};
    char resolved_test[PATH_MAX]{};
    if (!confstr(_CS_DARWIN_USER_TEMP_DIR, temporary, sizeof(temporary)) ||
        !realpath(temporary, resolved_temp) || !realpath(test_env, resolved_test)) return nil;
    const std::string base = std::string(resolved_temp) + "/";
    const std::string selected = resolved_test;
    struct stat supplied{};
    if (test_env[0] != '/' || lstat(test_env, &supplied) || !S_ISDIR(supplied.st_mode) ||
        supplied.st_uid != getuid() || (supplied.st_mode & 0077) ||
        selected.compare(0, base.size(), base) != 0) return nil;
    profile = [NSString stringWithUTF8String:resolved_test];
  }
  if (!test) {
    // Do not allow an ancestor alias to redirect the default into another
    // profile. The usual Application Support location must already exist.
    char resolved_home[PATH_MAX]{};
    char resolved_support[PATH_MAX]{};
    if (!realpath(home.fileSystemRepresentation, resolved_home) ||
        !realpath(support.fileSystemRepresentation, resolved_support) ||
        std::string(resolved_support) != std::string(resolved_home) + "/Library/Application Support") return nil;
    struct stat parent{};
    if (lstat(root.fileSystemRepresentation, &parent) == 0) {
      if (!S_ISDIR(parent.st_mode) || parent.st_uid != getuid() || (parent.st_mode & 0077)) return nil;
    } else if (errno != ENOENT) return nil;
  }
  const char* path = profile.fileSystemRepresentation;
  struct stat info{};
  bool exists = lstat(path, &info) == 0;
  if (!exists && errno != ENOENT) return nil;
  if (exists && (!S_ISDIR(info.st_mode) || info.st_uid != getuid() || (info.st_mode & 0077))) return nil;
  NSString* marker = [profile stringByAppendingPathComponent:@".kestrel-native-default-v1"];
  const char* marker_path = marker.fileSystemRepresentation;
  if (exists) {
    int fd = open(marker_path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd >= 0) {
      struct stat marker_info{};
      char data[32]{};
      const ssize_t count = read(fd, data, sizeof(data));
      const bool valid = !fstat(fd, &marker_info) && S_ISREG(marker_info.st_mode) &&
          marker_info.st_uid == getuid() && marker_info.st_nlink == 1 &&
          !(marker_info.st_mode & 0077) && count == 18 && !memcmp(data, "kestrel-native-v1\n", 18);
      close(fd);
      return valid ? profile : nil;
    }
    if (errno != ENOENT) return nil;
    NSArray* contents = [files contentsOfDirectoryAtPath:profile error:nil];
    if (!contents || contents.count != 0) {
      std::cerr << "Native default profile is not recognized; existing files were preserved." << std::endl;
      return nil;
    }
  }
  bool existing_data = false;
  if (!test) {
    // PRODUCT_IDENTITY uses "Kestrel" for Electron's Application Support
    // directory. Any other entry under Kestrel Native (including Development)
    // may be another profile; preserve it and ask before making Default.
    existing_data = [files fileExistsAtPath:legacy];
    struct stat parent{};
    if (!lstat(root.fileSystemRepresentation, &parent)) {
      NSError* inventory_error = nil;
      NSArray<NSString*>* entries = [files contentsOfDirectoryAtPath:root error:&inventory_error];
      if (!entries) return nil;
      for (NSString* entry in entries) if (![entry isEqualToString:@"Default"]) existing_data = true;
    } else if (errno != ENOENT) return nil;
  }
  if (existing_data) {
    NSAlert* choice = [[NSAlert alloc] init];
    choice.messageText = @"Use a separate Kestrel profile?";
    choice.informativeText = @"Existing Kestrel data was found. Continue with a separate native profile, or cancel. Your existing profile and credentials will remain untouched; they will not be transferred.";
    [choice addButtonWithTitle:@"Continue with Separate Profile"];
    [choice addButtonWithTitle:@"Cancel"];
    if ([choice runModal] != NSAlertFirstButtonReturn) return nil;
  }
  if (!test) {
    // The native parent must be an actual owned directory, never a link to the
    // legacy profile. Create no profile at all until after the choice above.
    struct stat parent{};
    if (lstat(root.fileSystemRepresentation, &parent)) {
      if (errno != ENOENT || mkdir(root.fileSystemRepresentation, 0700)) return nil;
      if (lstat(root.fileSystemRepresentation, &parent)) return nil;
    }
    if (!S_ISDIR(parent.st_mode) || parent.st_uid != getuid() || (parent.st_mode & 0077)) return nil;
    if (!exists && mkdir(path, 0700)) return nil;
    if (lstat(path, &info) || !S_ISDIR(info.st_mode) || info.st_uid != getuid() || (info.st_mode & 0077)) return nil;
  }
  const int fd = open(marker_path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
  if (fd < 0) return nil;
  const char marker_data[] = "kestrel-native-v1\n";
  const bool saved = write(fd, marker_data, sizeof(marker_data) - 1) == sizeof(marker_data) - 1 && fsync(fd) == 0;
  close(fd);
  if (!saved) return nil; // Preserve an incomplete marker for explicit recovery.
  return profile;
}

NSString* KestrelNativeDefaultProfile(void) { return DefaultNativeProfile(); }

int RunKestrelChromiumDesktop(int argc, char** argv, bool default_profile) {
  const char* test_key_env = getenv("KESTREL_NATIVE_TEST_PROFILE_KEY");
  const bool disposable_test_key = HasArgument(argc, argv, "--kestrel-test-profile-key") ||
      (test_key_env && std::string(test_key_env) == "1");
  if (disposable_test_key && !default_profile &&
      !HasArgument(argc, argv, "--kestrel-durable-profile")) {
    std::cerr << "Disposable native test keys require durable test mode." << std::endl;
    return 1;
  }
  // Finder normally delivers URLs through openURLs:. Direct invocations can
  // pass URLs as positional arguments; skip option values and legacy paths.
  bool skip_option_value = false;
  bool positional_only = false;
  std::vector<char*> cef_arguments;
  cef_arguments.push_back(argv[0]);
  for (int i = 1; i < argc; ++i) {
    const std::string arg(argv[i]);
    if (skip_option_value) { skip_option_value = false; if (arg.empty() || arg[0] != '-') { cef_arguments.push_back(argv[i]); continue; } }
    if (!positional_only && arg == "--") { positional_only = true; cef_arguments.push_back(argv[i]); continue; }
    if (!positional_only && !arg.empty() && arg[0] == '-') {
      cef_arguments.push_back(argv[i]);
      if (arg == "--kestrel-chromium-desktop" || arg == "--kestrel-durable-profile" ||
          arg == "--kestrel-test-profile-key" || arg == "--kestrel-native-toolbar" ||
          arg == "--ignore-certificate-errors" || arg == "--enable-automation" ||
          arg.rfind("-psn_", 0) == 0 || arg.find('=') != std::string::npos) continue;
      skip_option_value = true;
      continue;
    }
    if (strncasecmp(arg.c_str(), "http://", 7) != 0 && strncasecmp(arg.c_str(), "https://", 8) != 0) { cef_arguments.push_back(argv[i]); continue; }
    NSString* text = [NSString stringWithUTF8String:arg.c_str()];
    if (text) EnqueueKestrelExternalURL([NSURL URLWithString:text]);
  }
  NSString* requested = default_profile ? DefaultNativeProfile() : Argument(argc, argv, "--kestrel-cache-path");
  if (!requested || !requested.isAbsolutePath) {
    std::cerr << (default_profile ? "Native default profile is unavailable or setup was cancelled; existing data was preserved." : "Native Chromium requires an explicit isolated profile.") << std::endl;
    return 1;
  }
  NSError* error = nil;
  if (![[NSFileManager defaultManager] createDirectoryAtPath:requested withIntermediateDirectories:YES
        attributes:@{NSFilePosixPermissions:@0700} error:&error]) return 1;
  char resolved[PATH_MAX]{};
  if (!realpath(requested.fileSystemRepresentation, resolved)) return 1;
  NSString* profile = [NSString stringWithUTF8String:resolved];
  // Reserve the canonical path outside the profile tree before any Core,
  // Keychain or Chromium owner starts. Keep the existing in-tree lock too:
  // older native builds do not know about the external reservation.
  kestrel::ProfileReservationError reservation_error;
  auto profile_reservation = kestrel::ProfileReservation::Acquire(resolved, &reservation_error);
  if (!profile_reservation) {
    std::cerr << "This native Kestrel profile is already in use or unavailable." << std::endl;
    return 1;
  }
  const std::string lock_path = std::string(resolved) + "/.kestrel-desktop.lock";
  const int lock_fd = open(lock_path.c_str(), O_RDWR|O_CREAT|O_NOFOLLOW|O_CLOEXEC, 0600);
  struct stat lock_stat{};
  if (lock_fd < 0 || fstat(lock_fd, &lock_stat) || !S_ISREG(lock_stat.st_mode) || lock_stat.st_uid != getuid() || flock(lock_fd, LOCK_EX|LOCK_NB)) {
    if (lock_fd >= 0) close(lock_fd);
    std::cerr << "This native Kestrel profile is already in use or unavailable." << std::endl; return 1;
  }
  struct LockOwner { int fd; ~LockOwner() { close(fd); } } lock_owner{lock_fd};
  std::string vault_error;
  const bool browser_test = disposable_test_key &&
      HasArgument(argc, argv, "--kestrel-test-profile-key") &&
      HasArgument(argc, argv, "--kestrel-durable-profile");
  std::shared_ptr<NativeLocalVaultCrypto> disposable_test_vault_crypto;
  if (!ConfigureNativeBrowserLocalVault(resolved, browser_test, &vault_error,
                                        &disposable_test_vault_crypto)) {
    std::cerr << vault_error << std::endl;
    NSAlert* alert = [[NSAlert alloc] init];
    alert.messageText = @"Local vault unavailable";
    alert.informativeText = [NSString stringWithUTF8String:vault_error.c_str()];
    [alert runModal];
    return 1;
  }
  auto native_browser_vault = std::make_shared<NativeBrowserVault>(
      std::move(disposable_test_vault_crypto));
  if (!native_browser_vault->Open(resolved, &vault_error)) {
    native_browser_vault.reset();
    std::cerr << "Kestrel's protected browser password and autofill storage is unavailable." << std::endl;
  }
  NSDictionary* core_selection = KestrelResolveNativeCoreProfileSelection(profile,&error);
  NSString* core_profile = core_selection[@"profilePath"];
  if (!core_profile) { NSAlert* alert = [[NSAlert alloc] init]; alert.messageText = @"Core profile unavailable"; alert.informativeText = error.localizedDescription ?: @"Existing profiles were preserved."; [alert runModal]; return 1; }
  desktop_profile_transfer = [[KestrelNativeProfileTransferController alloc] initWithBrowserProfile:profile currentCoreProfile:core_profile testKeys:disposable_test_key];
  NSString* resources = NSBundle.mainBundle.resourcePath;
  NSTask* broker = [[NSTask alloc] init];
  broker.executableURL = [NSURL fileURLWithPath:[resources stringByAppendingPathComponent:@"agent-core/node/bin/node"]];
  NSMutableArray* arguments = [NSMutableArray arrayWithArray:@[
    [resources stringByAppendingPathComponent:@"native-ui-broker.mjs"], @"--profile-root", profile, @"--core-profile-root", core_profile,
    @"--browser-pid", [NSString stringWithFormat:@"%d", getpid()]]];
  id project_handoff = core_selection[@"handoffId"];
  if ([project_handoff isKindOfClass:NSString.class]) [arguments addObjectsFromArray:@[@"--project-handoff-id", project_handoff]];
  if (default_profile || HasArgument(argc, argv, "--kestrel-durable-profile") || [project_handoff isKindOfClass:NSString.class]) [arguments addObject:@"--durable-profile"];
  broker.arguments = arguments;
  broker.environment = KestrelNativeBrokerEnvironment(NSProcessInfo.processInfo.environment);
  NSPipe* output = [NSPipe pipe];
  NSPipe* input = [NSPipe pipe];
  broker.standardOutput = output;
  broker.standardInput = input;
  broker.standardError = NSFileHandle.fileHandleWithStandardError;
  if (![broker launchAndReturnError:&error]) {
    std::cerr << "Kestrel could not launch its native UI broker." << std::endl; return 1;
  }
  pollfd ready{output.fileHandleForReading.fileDescriptor, POLLIN, 0};
  if (poll(&ready, 1, 15000) <= 0) { std::cerr << "Kestrel native UI broker startup timed out." << std::endl; [broker terminate]; return 1; }
  NSData* line = output.fileHandleForReading.availableData;
  NSDictionary* setup = [NSJSONSerialization JSONObjectWithData:line options:0 error:&error];
  NSString* extension_root = setup[@"extensionRoot"];
  NSString* extension_id = setup[@"extensionId"];
  if (![extension_root isKindOfClass:NSString.class] || ![extension_id isKindOfClass:NSString.class] ||
      ![extension_root hasPrefix:[profile stringByAppendingString:@"/"]] || extension_id.length != 32) {
    std::cerr << "Kestrel native UI broker returned invalid startup information." << std::endl;
    [broker terminate]; return 1;
  }
  std::string ui_path(extension_root.UTF8String);
  std::string ui_url = "chrome-extension://" + std::string(extension_id.UTF8String) + "/index.html";
  desktop_client = new DesktopClient(ui_url, [broker, input](const std::string& request_key, bool ok,
      const std::string& result_json, const std::string& error) {
    if (!broker.running || request_key.empty() || request_key.size() > 100) return;
    NSString* request_id = [NSString stringWithUTF8String:request_key.c_str()];
    if (!request_id) return;
    NSMutableDictionary* response = [@{@"kind":@"automation-response", @"id":request_id, @"ok":@(ok)} mutableCopy];
    if (ok && result_json.size() <= 1'048'000) {
      NSData* result_data = [NSData dataWithBytes:result_json.data() length:result_json.size()];
      id result = [NSJSONSerialization JSONObjectWithData:result_data options:NSJSONReadingFragmentsAllowed error:nil];
      if (result) response[@"result"] = result;
      else { response[@"ok"] = @NO; response[@"error"] = @"The native automation response was invalid."; }
    } else {
      response[@"ok"] = @NO;
      response[@"error"] = !ok && error.size() <= 500 ? ([NSString stringWithUTF8String:error.c_str()] ?: @"Native automation failed.") : @"The native automation response exceeded its limit.";
    }
    NSData* bytes = [NSJSONSerialization dataWithJSONObject:response options:0 error:nil];
    if (!bytes || bytes.length > 1'048'576) return;
    NSMutableData* line = [bytes mutableCopy]; [line appendBytes:"\n" length:1];
    @try { [input.fileHandleForWriting writeData:line]; } @catch (NSException*) { /* Broker shutdown settles its pending requests. */ }
  }, [broker, input](const std::string& request_key, bool ok,
      const std::string& result_json, const std::string& error) {
    if (!broker.running || request_key.empty() || request_key.size() > 100) return;
    NSString* request_id = [NSString stringWithUTF8String:request_key.c_str()];
    if (!request_id) return;
    NSMutableDictionary* response = [@{ @"kind":@"native-computer-response", @"id":request_id, @"ok":@(ok) } mutableCopy];
    if (ok && result_json.size() <= 700'000) {
      NSData* result_data = [NSData dataWithBytes:result_json.data() length:result_json.size()];
      id result = [NSJSONSerialization JSONObjectWithData:result_data options:NSJSONReadingFragmentsAllowed error:nil];
      if (result) response[@"result"] = result;
      else { response[@"ok"] = @NO; response[@"error"] = @"The native desktop response was invalid."; }
    } else {
      response[@"ok"] = @NO;
      response[@"error"] = !ok && error.size() <= 500 ? ([NSString stringWithUTF8String:error.c_str()] ?: @"Native desktop request failed.") : @"The native desktop response exceeded its limit.";
    }
    NSData* bytes = [NSJSONSerialization dataWithJSONObject:response options:0 error:nil];
    if (!bytes || bytes.length > 1'048'576) return;
    NSMutableData* line = [bytes mutableCopy]; [line appendBytes:"\n" length:1];
    @try { [input.fileHandleForWriting writeData:line]; } @catch (NSException*) { /* Broker shutdown settles its pending requests. */ }
  }, kNativeBrowserFrameEnabled && !HasArgument(argc, argv, "--kestrel-native-toolbar"));
  desktop_broker_input = input.fileHandleForWriting;
  const std::string key_profile(core_profile.fileSystemRepresentation);
  const auto key_owner = native_core_key_dispatcher.BeginOwner(
      key_profile, reinterpret_cast<uintptr_t>((__bridge void*)input.fileHandleForWriting));
  native_core_key_owner = key_owner;
  native_core_key_failure_notified = false;
  NSData* parent_ready = [NSJSONSerialization
      dataWithJSONObject:@{@"kind" : @"native-desktop-parent-ready"}
                   options:0
                     error:nil];
  if (parent_ready) {
    NSMutableData* line = [parent_ready mutableCopy];
    [line appendBytes:"\n" length:1];
    @try { [input.fileHandleForWriting writeData:line]; }
    @catch (NSException*) { native_core_key_dispatcher.InvalidateOwner(key_owner); [broker terminate]; return 1; }
  } else {
    native_core_key_dispatcher.InvalidateOwner(key_owner);
    [broker terminate];
    return 1;
  }
  __block NSMutableDictionary<NSString*, LAContext*>* password_auth_contexts =
      [NSMutableDictionary dictionary];
  NSMutableData* event_buffer = [[NSMutableData alloc] init];
  output.fileHandleForReading.readabilityHandler = ^(NSFileHandle* handle) {
    NSData* data = handle.availableData;
    if (!data.length) {
      handle.readabilityHandler = nil;
      dispatch_async(dispatch_get_main_queue(), ^{ native_core_key_dispatcher.InvalidateOwner(key_owner); });
      return;
    }
    const uint8_t newline = '\n';
    // Bound each newline frame, not a coalesced read containing several valid
    // requests. Large type/upload requests must not disable future dispatch.
    NSUInteger offset = 0;
    while (offset < data.length) {
    const NSUInteger count = MIN(data.length - offset, 1'048'577 - event_buffer.length);
    [event_buffer appendBytes:static_cast<const uint8_t*>(data.bytes) + offset length:count];
    offset += count;
    NSRange range;
    while ((range = [event_buffer rangeOfData:[NSData dataWithBytes:&newline length:1] options:0 range:NSMakeRange(0, event_buffer.length)]).location != NSNotFound) {
      if (range.location > 1'048'576) {
        handle.readabilityHandler = nil;
        std::cerr << "Native desktop protocol frame exceeded its limit." << std::endl;
        dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; }); return;
      }
      NSData* message = [event_buffer subdataWithRange:NSMakeRange(0, range.location)];
      [event_buffer replaceBytesInRange:NSMakeRange(0, range.location + 1) withBytes:nullptr length:0];
      NSDictionary* value = [NSJSONSerialization JSONObjectWithData:message options:0 error:nil];
      if (![value isKindOfClass:NSDictionary.class]) continue;
      if ([value[@"kind"] isEqualToString:@"host-cancel"] &&
          [value[@"id"] isKindOfClass:NSString.class] &&
          [value[@"id"] hasPrefix:@"host-"] && [value[@"id"] length] <= 100) {
        dispatch_async(dispatch_get_main_queue(), ^{
          LAContext* context = password_auth_contexts[value[@"id"]];
          if (!context) return;
          [password_auth_contexts removeObjectForKey:value[@"id"]];
          [context invalidate];
        });
        continue;
      }
      if ([value[@"kind"] isEqualToString:@"native-core-profile-key-request"] &&
          [value[@"requestId"] isKindOfClass:NSString.class] &&
          [value[@"requestId"] isEqualToString:@"native-core-profile-key-v1"]) {
        // Capture the exact owner identity and trusted path. Keychain can wait
        // for macOS authorization; that work must never occupy AppKit's queue.
        const auto key_store = native_core_profile_key_store;
        const std::string bundle_id(NSBundle.mainBundle.bundleIdentifier.UTF8String ?: "");
        const std::string bundle_path(NSBundle.mainBundle.bundlePath.fileSystemRepresentation ?: "");
        const auto disposition = native_core_key_dispatcher.Request(key_owner, "native-core-profile-key-v1",
            [key_store, key_profile, bundle_id, bundle_path, disposable_test_key](std::string* key, std::string* failure) {
              return disposable_test_key
                  ? key_store->GetOrCreateDisposableTestKey(key_profile, bundle_id, bundle_path, key, failure)
                  : key_store->GetOrCreate(key_profile, key, failure);
            }, [broker, input, disposable_test_key](bool ok, const std::string& key_base64) {
          if (!broker.running || desktop_broker_input != input.fileHandleForWriting) return;
          std::string response = ok
              ? std::string("{\"kind\":\"native-core-profile-key-response\",\"requestId\":\"native-core-profile-key-v1\",\"ok\":true,\"keyBase64\":\"") + key_base64 + (disposable_test_key ? "\",\"testProfile\":true}" : "\"}")
              : "{\"kind\":\"native-core-profile-key-response\",\"requestId\":\"native-core-profile-key-v1\",\"ok\":false,\"error\":\"Protected native profile key is unavailable.\"}";
          NSMutableData* line = [NSMutableData dataWithBytes:response.data()
                                                      length:response.size()];
          [line appendBytes:"\n" length:1];
          std::fill(response.begin(), response.end(), '\0');
          @try { [input.fileHandleForWriting writeData:line]; } @catch (NSException*) {}
          if (line.length) std::memset(line.mutableBytes, 0, line.length);
          if (!ok && !disposable_test_key && !native_core_key_failure_notified) {
            native_core_key_failure_notified = true;
            // Settle the private request and clear its bytes before presenting
            // recovery guidance. Never replace the key, reset the profile or
            // leave the person to mistake unavailable data for an empty profile.
            ShowNativeDataUnlockFailure();
          }
        });
        // CapacityFailure already schedules this exact owner's negative reply.
        // A duplicate must not race or overwrite its first accepted response.
        if (disposition == NativeCoreKeyDispatcher::Disposition::Invalid)
          std::cerr << "Native Core profile key dispatch was invalid." << std::endl;
        continue;
      }
      if ([value[@"kind"] isEqualToString:@"dialog-cancel"] && [value[@"id"] isKindOfClass:NSString.class]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          if (desktop_workspace_panel && [desktop_workspace_panel_id isEqualToString:value[@"id"]]) [desktop_workspace_panel cancel:nil];
        });
      }
      if ([value[@"kind"] isEqualToString:@"automation-reset"] && [value[@"id"] isKindOfClass:NSString.class] &&
          [value[@"id"] length] <= 100 && [value[@"id"] hasPrefix:@"automation-"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          if (!desktop_client) return;
          desktop_client->AutomationReset([broker, input, value] {
            if (!broker.running) return;
            NSData* bytes = [NSJSONSerialization dataWithJSONObject:@{@"kind":@"automation-reset-response", @"id":value[@"id"], @"ok":@YES} options:0 error:nil];
            if (!bytes) return;
            NSMutableData* line = [bytes mutableCopy]; [line appendBytes:"\n" length:1];
            @try { [input.fileHandleForWriting writeData:line]; } @catch (NSException*) {}
          });
        });
      }
      if (([value[@"kind"] isEqualToString:@"automation-request"] || [value[@"kind"] isEqualToString:@"automation-cancel"]) &&
          [value[@"id"] isKindOfClass:NSString.class] && [value[@"id"] length] <= 100 && [value[@"id"] hasPrefix:@"automation-"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          if (!desktop_client) return;
          const std::string request_id([value[@"id"] UTF8String]);
          if ([value[@"kind"] isEqualToString:@"automation-cancel"]) { desktop_client->AutomationCancel(request_id); return; }
          if (![value[@"request"] isKindOfClass:NSDictionary.class]) return;
          NSData* data = [NSJSONSerialization dataWithJSONObject:value[@"request"] options:0 error:nil];
          if (!data || data.length > 1'048'576) return;
          const auto parsed = CefParseJSON(std::string(static_cast<const char*>(data.bytes), data.length), JSON_PARSER_RFC);
          if (parsed && parsed->GetType() == VTYPE_DICTIONARY) desktop_client->AutomationRequest(request_id, parsed->GetDictionary());
        });
      }
      if ([value[@"kind"] isEqualToString:@"native-computer-cancel"] &&
          [value[@"id"] isKindOfClass:NSString.class] && [value[@"id"] length] <= 100 && [value[@"id"] hasPrefix:@"native-computer-"]) {
        const std::string request_id([value[@"id"] UTF8String]);
        CefRefPtr<DesktopClient> owner = desktop_client;
        if (owner) owner->NativeComputerCancel(request_id);
      }
      if ([value[@"kind"] isEqualToString:@"native-computer-request"] &&
          [value[@"id"] isKindOfClass:NSString.class] && [value[@"id"] length] <= 100 && [value[@"id"] hasPrefix:@"native-computer-"]) {
        CefRefPtr<DesktopClient> owner = desktop_client;
        if (!owner) {
          NSData* failure = [NSJSONSerialization dataWithJSONObject:@{@"kind":@"native-computer-response", @"id":value[@"id"], @"ok":@NO, @"error":@"Native desktop owner is unavailable."} options:0 error:nil];
          if (failure) { NSMutableData* line = [failure mutableCopy]; [line appendBytes:"\n" length:1]; @try { [input.fileHandleForWriting writeData:line]; } @catch (NSException*) {} }
          continue;
        }
        owner->PrepareNativeComputerRequest(std::string([value[@"id"] UTF8String]));
        dispatch_async(dispatch_get_main_queue(), ^{
          if (!desktop_client) return;
          const std::string request_id([value[@"id"] UTF8String]);
          if (![value[@"request"] isKindOfClass:NSDictionary.class]) return;
          NSData* data = [NSJSONSerialization dataWithJSONObject:value[@"request"] options:0 error:nil];
          if (!data || data.length > 700'000) return;
          const auto parsed = CefParseJSON(std::string(static_cast<const char*>(data.bytes), data.length), JSON_PARSER_RFC);
          if (parsed && parsed->GetType() == VTYPE_DICTIONARY) desktop_client->NativeComputerRequest(request_id, parsed->GetDictionary());
        });
      }
      if ([value[@"kind"] isEqualToString:@"open-native-window-result"] && [value[@"id"] isKindOfClass:NSString.class]) dispatch_async(dispatch_get_main_queue(), ^{
        const char* raw_id = [value[@"id"] UTF8String]; if (!raw_id) return;
        const std::string id(raw_id);
        if (!native_window_pending.erase(id)) return;
        native_window_dispatched.erase(id);
        if (dock_window_pending == id) dock_window_pending.clear();
        if (![value[@"ok"] boolValue]) std::cerr << ([value[@"uncertain"] boolValue] ? "New window delivery was interrupted; check Kestrel before retrying." : "Kestrel could not open a new window.") << std::endl;
      });
      if ([value[@"kind"] isEqualToString:@"ui-ready"]) dispatch_async(dispatch_get_main_queue(), ^{
        if (desktop_client && !desktop_window_closing) {
          desktop_bridge_ready = true;
          const auto waiting = native_window_waiting; native_window_waiting.clear();
          for (const auto& id : waiting) DispatchNativeWindow(id);
          desktop_client->UiReady();
          external_urls.SetReady(true);
          // This comes only after Core is ready and the authenticated extension
          // worker has connected. It does not assert React has rendered.
          std::cout << "KESTREL_CHROMIUM_DESKTOP_BRIDGE_READY" << std::endl;
        }
      });
      if ([value[@"kind"] isEqualToString:@"ui-disconnected"]) dispatch_async(dispatch_get_main_queue(), ^{
        desktop_bridge_ready = false;
        if (!native_window_dispatched.empty()) std::cerr << "New window delivery was interrupted; check Kestrel before retrying." << std::endl;
        for (const auto& id : native_window_dispatched) {
          native_window_pending.erase(id);
          if (dock_window_pending == id) dock_window_pending.clear();
        }
        native_window_dispatched.clear();
        external_urls.SetReady(false);
        if (external_urls.uncertain()) std::cerr << "External link delivery was interrupted; check the browser before retrying." << std::endl;
      });
      if ([value[@"kind"] isEqualToString:@"external-open-url-result"] && [value[@"id"] isKindOfClass:NSString.class]) dispatch_async(dispatch_get_main_queue(), ^{
        if (external_urls.Complete([value[@"id"] UTF8String]) && ![value[@"ok"] boolValue])
          std::cerr << ([value[@"uncertain"] boolValue] ? "External link delivery timed out; check the browser before retrying." : "An external link could not be opened.") << std::endl;
      });
      if ([value[@"kind"] isEqualToString:@"host-request"] && [value[@"id"] isKindOfClass:NSString.class] && [value[@"request"] isKindOfClass:NSDictionary.class]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          id request_type = value[@"request"][@"type"];
          NSString* type = [request_type isKindOfClass:NSString.class] ? request_type : nil;
          NSDictionary* response = @{@"ok":@NO, @"error":@"Unsupported native desktop request."};
          if (IsNativeBrowserVaultRequestType(type)) {
            NSDictionary* request = value[@"request"];
            NSString* request_id = [value[@"id"] isKindOfClass:NSString.class] ? value[@"id"] : nil;
            const BOOL valid_host_request = request_id.length <= 100 &&
                [request_id hasPrefix:@"host-"] && native_browser_vault != nullptr;
            if (!valid_host_request) {
              response = @{@"ok": @NO, @"error": @"Kestrel's protected browser vault is unavailable."};
            } else if ([type isEqualToString:@"password-copy"] ||
                       [type isEqualToString:@"password-reveal"]) {
              if (request.count != 2 || ![request[@"passwordId"] isKindOfClass:NSString.class]) {
                response = @{@"ok": @NO, @"error": @"Saved password details are invalid."};
              } else {
                LAContext* context = [[LAContext alloc] init];
                NSError* availability_error = nil;
                NSString* reason = [type isEqualToString:@"password-copy"]
                    ? @"Copy a saved password" : @"Reveal a saved password";
                if (![context canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication
                                           error:&availability_error]) {
                  response = @{@"ok": @NO, @"error": @"Local device verification is unavailable. No password was exposed."};
                } else {
                  password_auth_contexts[request_id] = context;
                  [context evaluatePolicy:LAPolicyDeviceOwnerAuthentication
                          localizedReason:reason
                                    reply:^(BOOL success, NSError* authentication_error) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                      if (password_auth_contexts[request_id] != context) {
                        [context invalidate];
                        return;
                      }
                      [password_auth_contexts removeObjectForKey:request_id];
                      NSDictionary* action_response = nil;
                      if (!success) {
                        action_response = @{@"ok": @NO, @"error": @"Local device verification was not completed. No password was exposed."};
                      } else {
                        NSString* password_error = nil;
                        NSString* password = KestrelNativeBrowserVaultPassword(
                            native_browser_vault.get(), request[@"passwordId"], &password_error);
                        if (!password) {
                          action_response = @{@"ok": @NO, @"error": password_error ?: @"Kestrel could not read the saved password."};
                        } else if ([type isEqualToString:@"password-copy"]) {
                          NSPasteboard* pasteboard = [NSPasteboard generalPasteboard];
                          [pasteboard clearContents];
                          if (![pasteboard setString:password forType:NSPasteboardTypeString]) {
                            action_response = @{@"ok": @NO, @"error": @"Kestrel could not copy the saved password."};
                          } else {
                            const NSInteger copied_change_count = pasteboard.changeCount;
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC),
                                dispatch_get_main_queue(), ^{
                                  NSPasteboard* current = [NSPasteboard generalPasteboard];
                                  if (current.changeCount == copied_change_count) [current clearContents];
                                });
                            action_response = @{@"ok": @YES};
                          }
                        } else {
                          NSAlert* alert = [[NSAlert alloc] init];
                          alert.messageText = @"Saved password";
                          alert.informativeText = [NSString stringWithFormat:
                              @"%@\n\nAnyone who can see this window can read it.", password];
                          [alert addButtonWithTitle:@"Done"];
                          [alert runModal];
                          alert.informativeText = @"";
                          action_response = @{@"ok": @YES};
                        }
                        password = nil;
                      }
                      [context invalidate];
                      SendDesktopHostResponse(broker, input, request_id, action_response);
                    });
                  }];
                  return;
                }
              }
            } else {
              response = KestrelNativeBrowserVaultRequest(native_browser_vault.get(), request);
            }
          } else if ([type isEqualToString:@"reveal-local-backup-folder"]) {
            id raw_path = value[@"request"][@"backupPath"];
            NSString* path = CanonicalNativeDialogPath(raw_path);
            const bool valid_request = [value[@"id"] hasPrefix:@"dialog-"] && [value[@"id"] length] <= 100 &&
                [value[@"request"] count] == 2 && path != nil;
            if (valid_request) {
              NSURL* url = [NSURL fileURLWithPath:path];
              [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[url]];
              response = @{@"ok":@YES, @"revealed":@YES};
            } else response = @{@"ok":@NO, @"error":@"The backup location is invalid."};
          } else if ([type isEqualToString:@"get-system-state"]) {
            SMAppServiceStatus status = SMAppService.mainAppService.status;
            BOOL is_default = [KestrelDefaultBrowserReadback(KestrelSystemCurrentIdentityAllowed(), KestrelDefaultBrowserReader())[@"isDefault"] boolValue];
            response = @{@"ok":@YES, @"launchAtLogin":@(status == SMAppServiceStatusEnabled), @"launchStatus":KestrelLoginStatusLabel(status), @"isDefaultBrowser":@(is_default), @"userName":NSFullUserName()};
          } else if ([type isEqualToString:@"get-default-browser-status"]) {
            response = KestrelDefaultBrowserReadback(KestrelSystemCurrentIdentityAllowed(), KestrelDefaultBrowserReader());
          } else if ([type isEqualToString:@"set-launch-at-login"]) {
            id enabled = value[@"request"][@"enabled"];
            response = [value[@"request"] count] == 2 && enabled && CFGetTypeID((__bridge CFTypeRef)enabled) == CFBooleanGetTypeID()
                ? KestrelSetLaunchAtLogin([enabled boolValue]) : @{@"ok":@NO, @"error":@"Invalid launch-at-login request."};
          } else if ([type isEqualToString:@"request-microphone-access"] && [value[@"request"] count] == 1) {
            // The broker only accepts requests from the authenticated first-party UI.
            // Never prompt without the required usage description: macOS terminates
            // the process if it is missing.
            NSString* usage = NSBundle.mainBundle.infoDictionary[@"NSMicrophoneUsageDescription"];
            if (![usage isKindOfClass:NSString.class] || !usage.length) {
              response = @{@"ok":@NO, @"error":@"Microphone access is unavailable in this Kestrel build."};
            } else {
              [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
                dispatch_async(dispatch_get_main_queue(), ^{
                  const BOOL authorized = granted && [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized;
                  NSData* bytes = [NSJSONSerialization dataWithJSONObject:@{@"kind":@"host-response", @"id":value[@"id"], @"response":@{@"ok":@YES, @"microphoneAccess":@(authorized)}} options:0 error:nil];
                  if (!bytes || !broker.running) return;
                  NSMutableData* line = [bytes mutableCopy]; [line appendBytes:"\n" length:1];
                  @try { [input.fileHandleForWriting writeData:line]; } @catch (NSException*) {}
                });
              }];
              return;
            }
          } else if ([type isEqualToString:@"set-default-browser"] && [value[@"request"] count] == 1) {
            if (desktop_default_browser_pending) {
              response = @{@"ok":@NO, @"error":@"A default-browser request is still pending. Check System Settings before retrying."};
            } else {
              desktop_default_browser_pending = true;
              KestrelSetDefaultBrowser(^(NSDictionary* result) {
                dispatch_async(dispatch_get_main_queue(), ^{
                  desktop_default_browser_pending = false;
                  NSData* bytes = [NSJSONSerialization dataWithJSONObject:@{@"kind":@"host-response", @"id":value[@"id"], @"response":result} options:0 error:nil];
                  if (!bytes || !broker.running) return;
                  NSMutableData* line = [bytes mutableCopy]; [line appendBytes:"\n" length:1];
                  @try { [input.fileHandleForWriting writeData:line]; } @catch (NSException*) {}
                });
              });
              return;
            }
          } else if (([type isEqualToString:@"select-workspace-folder"] || [type isEqualToString:@"select-context-files"] || [type isEqualToString:@"select-plugin-bundle"] || [type isEqualToString:@"select-plugin-publisher"] || [type isEqualToString:@"select-local-backup-folder"] || [type isEqualToString:@"save-memory-recovery-file"] || [type isEqualToString:@"open-memory-recovery-file"] || [type isEqualToString:@"save-diagnostic-report"]) && [value[@"id"] hasPrefix:@"dialog-"] && [value[@"id"] length] <= 100) {
            const bool recovery_save = [type isEqualToString:@"save-memory-recovery-file"];
            const bool recovery_open = [type isEqualToString:@"open-memory-recovery-file"];
            const bool diagnostic_save = [type isEqualToString:@"save-diagnostic-report"];
            const bool backup_folder = [type isEqualToString:@"select-local-backup-folder"];
            const bool save_panel = recovery_save || diagnostic_save;
            const bool context_files = [type isEqualToString:@"select-context-files"];
            const bool plugin_publisher = [type isEqualToString:@"select-plugin-publisher"];
            const bool plugin_bundle = [type isEqualToString:@"select-plugin-bundle"];
            NSString* workspace_root = context_files ? value[@"request"][@"workspaceRoot"] : nil;
            BOOL root_directory = NO;
            const bool valid_request = context_files
                ? [value[@"request"] count] == 2 && ValidNativeDialogPath(workspace_root) &&
                    [workspace_root isEqualToString:CanonicalNativeDialogPath(workspace_root)] &&
                    [NSFileManager.defaultManager fileExistsAtPath:workspace_root isDirectory:&root_directory] && root_directory
                : [value[@"request"] count] == 1;
            if (!valid_request) response = @{@"ok":@NO, @"error":@"The native file picker request is invalid."};
            else if (desktop_workspace_panel) response = @{@"ok":@NO, @"error":@"A native file or folder picker is already open."};
            else {
              NSSavePanel* panel = save_panel ? NSSavePanel.savePanel : NSOpenPanel.openPanel;
              NSOpenPanel* open_panel = save_panel ? nil : (NSOpenPanel*)panel;
              panel.title = diagnostic_save ? @"Save a content-free diagnostic report" : recovery_save ? @"Save encrypted knowledge backup" : recovery_open ? @"Preview encrypted knowledge recovery" : plugin_publisher ? @"Trust a plugin publisher key" : plugin_bundle ? @"Select a signed plugin bundle" : context_files ? @"Add files from this task workspace" : backup_folder ? @"Choose a Kestrel backup folder" : @"Grant Kestrel a project folder";
              panel.prompt = diagnostic_save ? @"Save report" : recovery_save ? @"Save backup" : recovery_open ? @"Preview recovery" : plugin_publisher ? @"Trust publisher" : plugin_bundle ? @"Select plugin" : context_files ? @"Add context" : backup_folder ? @"Choose Folder" : @"Grant folder";
              open_panel.canChooseDirectories = !context_files && !plugin_publisher && !recovery_open; open_panel.canChooseFiles = context_files || plugin_publisher || recovery_open;
              open_panel.allowsMultipleSelection = context_files; panel.canCreateDirectories = save_panel || (!context_files && !plugin_publisher && !plugin_bundle && !recovery_open);
              open_panel.treatsFilePackagesAsDirectories = YES;
              if (backup_folder) panel.message = @"Choose a folder for a Kestrel app data backup. Conversations and credentials stay encrypted. It requires this Mac’s original profile and local vault. It cannot recover a lost vault or unlock your data on another Mac. Browser history, cookies, website logins, projects, and provider app logins are excluded.";
              if (recovery_save || recovery_open) {
                panel.allowedFileTypes = @[@"kestrel-memory"];
                panel.allowsOtherFileTypes = NO;
                if (recovery_save) panel.nameFieldStringValue = @"kestrel-knowledge.kestrel-memory";
              }
              if (diagnostic_save) {
                panel.allowedFileTypes = @[@"json"];
                panel.allowsOtherFileTypes = NO;
                panel.nameFieldStringValue = @"kestrel-diagnostic.json";
              }
              if (context_files) panel.directoryURL = [NSURL fileURLWithPath:workspace_root isDirectory:YES];
              desktop_workspace_panel = panel; desktop_workspace_panel_id = value[@"id"];
              [panel beginWithCompletionHandler:^(NSModalResponse result) {
                const bool owned = desktop_workspace_panel == panel && [desktop_workspace_panel_id isEqualToString:value[@"id"]];
                if (!owned) return;
                desktop_workspace_panel = nil; desktop_workspace_panel_id = nil;
                if (!broker.running) return;
                NSDictionary* selection = backup_folder
                    ? @{@"ok":@YES, @"selectedBackupPath":[NSNull null]}
                    : @{@"ok":@YES, @"cancelled":@YES};
                if (result == NSModalResponseOK && (save_panel || recovery_open)) {
                  NSURL* selected = panel.URL;
                  NSString* raw = selected.isFileURL ? selected.path : nil;
                  NSString* path = nil;
                  struct stat info{};
                  if (ValidNativeDialogPath(raw) && [raw.pathExtension.lowercaseString isEqualToString:(diagnostic_save ? @"json" : @"kestrel-memory")]) {
                    if (save_panel) {
                      NSString* name = raw.lastPathComponent;
                      NSString* parent = CanonicalNativeDialogPath(raw.stringByDeletingLastPathComponent);
                      if (parent && name.length && ![name isEqualToString:@"."] && ![name isEqualToString:@".."] &&
                          [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound) {
                        NSString* candidate = [parent isEqualToString:@"/"] ? [parent stringByAppendingString:name] : [[parent stringByAppendingString:@"/"] stringByAppendingString:name];
                        if (ValidNativeDialogPath(candidate) && lstat(candidate.fileSystemRepresentation, &info) != 0 && errno == ENOENT) path = candidate;
                      }
                    } else if (lstat(raw.fileSystemRepresentation, &info) == 0 && S_ISREG(info.st_mode) && info.st_size >= 0 && info.st_size <= 16000000) {
                      path = CanonicalNativeDialogPath(raw);
                    }
                  }
                  selection = diagnostic_save
                      ? (path ? @{@"ok":@YES, @"selectedDiagnosticPath":path} : @{@"ok":@NO, @"error":@"Choose a new JSON diagnostic report file."})
                      : (path ? @{@"ok":@YES, @"selectedRecoveryPath":path} : @{@"ok":@NO, @"error":@"Select a valid encrypted knowledge backup file."});
                } else if (result == NSModalResponseOK && plugin_publisher) {
                  NSURL* selected = open_panel.URLs.firstObject;
                  NSString* path = selected.isFileURL ? CanonicalNativeDialogPath(selected.path) : nil;
                  NSDictionary* attributes = ValidNativeDialogPath(path) ? [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] : nil;
                  selection = selected.isFileURL && [path.pathExtension.lowercaseString isEqualToString:@"json"] && [attributes[NSFileType] isEqualToString:NSFileTypeRegular] && [attributes[NSFileSize] unsignedLongLongValue] <= 64000
                      ? @{@"ok":@YES, @"selectedContextPaths":@[path]} : @{@"ok":@NO, @"error":@"Select one public publisher key JSON file."};
                } else if (result == NSModalResponseOK && context_files) {
                  NSMutableArray<NSString*>* paths = [NSMutableArray array];
                  bool valid = open_panel.URLs.count > 0 && open_panel.URLs.count <= 8;
                  for (NSURL* url in open_panel.URLs) {
                    NSString* path = url.isFileURL ? CanonicalNativeDialogPath(url.path) : nil;
                    NSDictionary* attributes = ValidNativeDialogPath(path)
                        ? [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] : nil;
                    if (!valid || !url.isFileURL || !ValidNativeDialogPath(path) ||
                        ![path hasPrefix:[workspace_root stringByAppendingString:@"/"]] || [paths containsObject:path] ||
                        ![attributes[NSFileType] isEqualToString:NSFileTypeRegular] || [attributes[NSFileSize] unsignedLongLongValue] > 10 * 1024 * 1024) {
                      valid = false; break;
                    }
                    [paths addObject:path];
                  }
                  selection = valid ? @{@"ok":@YES, @"selectedContextPaths":paths}
                      : @{@"ok":@NO, @"error":@"Select at most 8 regular files inside the task workspace, no larger than 10 MB each."};
                } else if (result == NSModalResponseOK && backup_folder) {
                  NSURL* selected = open_panel.URLs.firstObject;
                  NSString* path = selected.isFileURL ? CanonicalNativeDialogPath(selected.path) : nil;
                  BOOL is_directory = NO;
                  const bool valid = ValidNativeDialogPath(path) &&
                      [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&is_directory] && is_directory;
                  selection = valid
                      ? @{@"ok":@YES, @"selectedBackupPath":path}
                      : @{@"ok":@NO, @"error":@"Choose an existing backup folder."};
                } else if (result == NSModalResponseOK) {
                  NSURL* selected = open_panel.URLs.firstObject;
                  selection = selected.isFileURL && ValidNativeDialogPath(selected.path)
                      ? @{@"ok":@YES, @"selectedWorkspacePath":selected.path}
                      : @{@"ok":@NO, @"error":@"The native folder picker returned an invalid selection."};
                }
                NSData* bytes = [NSJSONSerialization dataWithJSONObject:@{@"kind":@"host-response", @"id":value[@"id"], @"response":selection} options:0 error:nil];
                if (!bytes || !broker.running) return;
                NSMutableData* line = [bytes mutableCopy]; [line appendBytes:"\n" length:1];
                @try { [input.fileHandleForWriting writeData:line]; } @catch (NSException*) {}
              }];
              return;
            }
          }
          NSData* bytes = [NSJSONSerialization dataWithJSONObject:@{@"kind":@"host-response", @"id":value[@"id"], @"response":response} options:0 error:nil];
          if (!bytes || !broker.running) return;
          NSMutableData* line = [bytes mutableCopy];
          [line appendBytes:"\n" length:1];
          @try { [input.fileHandleForWriting writeData:line]; } @catch (NSException*) { /* Owner shutdown cancels the pending request. */ }
        });
      }
    }
    if (event_buffer.length > 1'048'576) {
      handle.readabilityHandler = nil;
      std::cerr << "Native desktop protocol frame exceeded its limit." << std::endl;
      dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; }); return;
    }
    }
  };
  // Kestrel alone consumes positional web links. Passing them to Chromium as
  // well could create a second startup tab before the private queue drains.
  const int cef_argument_count = static_cast<int>(cef_arguments.size());
  cef_arguments.push_back(nullptr);
  CefMainArgs args(cef_argument_count, cef_arguments.data());
  CefSettings settings;
  settings.windowless_rendering_enabled = true;
  settings.persist_session_cookies = true;
  CefString(&settings.root_cache_path) = profile.UTF8String;
  CefString(&settings.cache_path) = profile.UTF8String;
  CefRefPtr<KestrelChromiumApp> app = new KestrelChromiumApp([resources, profile, extension_id, ui_url] {
    // CEF's root_cache_path owns Chromium's user-data directory. PK_USER_DATA
    // describes macOS Application Support and must never be used for this.
    NSString* directory = [profile stringByAppendingPathComponent:@"NativeMessagingHosts"];
    NSError* failure = nil;
    [[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&failure];
    NSDictionary* manifest = @{@"name":@"com.kestrel.desktop", @"description":@"Kestrel native workspace bridge",
      @"path":[resources stringByAppendingPathComponent:@"../MacOS/Kestrel Native Bridge"], @"type":@"stdio",
      @"allowed_origins":@[[NSString stringWithFormat:@"chrome-extension://%@/", extension_id]]};
    NSData* bytes = [NSJSONSerialization dataWithJSONObject:manifest options:0 error:&failure];
    if (!bytes || ![bytes writeToFile:[directory stringByAppendingPathComponent:@"com.kestrel.desktop.json"] options:NSDataWritingAtomic error:&failure]) {
      std::cerr << "Could not register Kestrel's native transport." << std::endl;
      kestrel_cef_quit_message_loop(); return;
    }
    CefWindowInfo window;
    window.runtime_style = CEF_RUNTIME_STYLE_CHROME;
    CefBrowserSettings browser_settings;
    if (!CefBrowserHost::CreateBrowserSync(window, desktop_client, "about:blank", browser_settings, nullptr, nullptr)) kestrel_cef_quit_message_loop();
  }, false, true, std::string(profile.UTF8String), [] { return desktop_client; },
      ui_path, std::string(extension_id.UTF8String));
  id<NSApplicationDelegate> owner_delegate = NSApp.delegate;
  if (!kestrel_cef_initialize(&args, &settings, KestrelCefAppToCapi(app.get()), nullptr)) { native_core_key_dispatcher.InvalidateOwner(key_owner); [broker terminate]; desktop_client = nullptr; desktop_broker_input = nil; return kestrel_cef_get_exit_code(); }
  // CEF initializes Chromium's app controller during startup. Install our
  // embedding delegate and native menus afterwards, just as the CEF sample
  // does, so Quit owns the Core and messaging lifetimes as well as the window.
  NSApp.delegate = owner_delegate;
  // CEF may adjust AppKit's activation policy while installing its controller.
  // The top-level LaunchServices app must remain an ordinary Dock app so a
  // user-initiated Finder or Dock launch can activate its first window.
  if (NSApp.activationPolicy != NSApplicationActivationPolicyRegular &&
      ![NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]) {
    std::cerr << "Kestrel could not enable its normal macOS app activation policy." << std::endl;
  }
  InstallDesktopMenu();
  // The documented dev launcher stops its owned process with SIGTERM. Route
  // that through the same clean Quit path as the menu, on AppKit's thread.
  // A main-queue signal handler cannot run while an earlier queued callback
  // owns a synchronous modal loop. Bridge from a separate queue to that loop.
  const auto previous_sigterm = signal(SIGTERM, SIG_IGN);
  const auto termination_active = std::make_shared<std::atomic_bool>(true);
  const auto termination_requested = std::make_shared<std::atomic_bool>(false);
  dispatch_queue_t termination_queue = dispatch_queue_create("com.kestrel.desktop-termination",DISPATCH_QUEUE_SERIAL);
  dispatch_source_t termination = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, termination_queue);
  dispatch_source_set_event_handler(termination, ^{
    if (!termination_active->load(std::memory_order_acquire) || termination_requested->exchange(true,std::memory_order_acq_rel)) return;
    KestrelDispatchToMainRunLoop(^{ if (termination_active->load(std::memory_order_acquire)) [NSApp terminate:nil]; });
  });
  dispatch_resume(termination);
  bool transfer_stopped = true;
  std::function<void()> pre_shutdown_cleanup = [&] {
    termination_active->store(false,std::memory_order_release);
    native_core_key_dispatcher.InvalidateOwner(key_owner);
    transfer_stopped = !desktop_profile_transfer || [desktop_profile_transfer waitForShutdown:15.0];
    if (!transfer_stopped) std::cerr << "Native transfer worker shutdown could not be confirmed; all profiles were preserved." << std::endl;
    dispatch_source_cancel(termination);
    signal(SIGTERM, previous_sigterm);
    // Native messaging keeps the extension worker alive. End the owned broker
    // before Chromium teardown, otherwise each can wait for the other's pipe.
    output.fileHandleForReading.readabilityHandler = nil;
    if (desktop_broker_input) {
      @try { [desktop_broker_input closeFile]; } @catch (NSException*) {}
      desktop_broker_input = nil;
    }
    for (int i = 0; broker.running && i < 150; ++i) usleep(100000);
    if (broker.running) [broker terminate];
    desktop_client = nullptr;
    app = nullptr;
  };
  kestrel_cef_run_message_loop_with_cleanup(
      KestrelNativeHostPreShutdownCleanup, &pre_shutdown_cleanup);
  desktop_menu_target = nil;
  desktop_profile_transfer = nil;
  return transfer_stopped ? 0 : 1;
}
