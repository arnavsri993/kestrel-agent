#include "kestrel_cef_window_delegates.h"

#include <iostream>
#include <utility>

namespace {

class KestrelAlloyBrowserViewDelegate final : public CefBrowserViewDelegate {
 public:
  cef_runtime_style_t GetBrowserRuntimeStyle() override {
    return CEF_RUNTIME_STYLE_ALLOY;
  }

 private:
  IMPLEMENT_REFCOUNTING(KestrelAlloyBrowserViewDelegate);
};

class KestrelChromeBrowserViewDelegate final : public CefBrowserViewDelegate {
 public:
  cef_runtime_style_t GetBrowserRuntimeStyle() override {
    return CEF_RUNTIME_STYLE_CHROME;
  }

  ChromeToolbarType GetChromeToolbarType(
      CefRefPtr<CefBrowserView>) override {
    return CEF_CTT_NONE;
  }

 private:
  IMPLEMENT_REFCOUNTING(KestrelChromeBrowserViewDelegate);
};

}  // namespace

CefRefPtr<CefBrowserViewDelegate> CreateKestrelAlloyBrowserViewDelegate() {
  return new KestrelAlloyBrowserViewDelegate();
}

CefRefPtr<CefBrowserViewDelegate> CreateKestrelChromeBrowserViewDelegate() {
  return new KestrelChromeBrowserViewDelegate();
}

KestrelWindowDelegate::KestrelWindowDelegate(
    CefRefPtr<CefBrowserView> browser_view,
    CefRefPtr<CefBrowserView> chrome_extension_view,
    bool chrome_extension_window,
    WindowCreated on_window_created,
    WindowDestroyed on_window_destroyed,
    WindowAction on_layout_changed,
    WindowAction on_extension_window_shown)
    : browser_view_(std::move(browser_view)),
      chrome_extension_view_(std::move(chrome_extension_view)),
      chrome_extension_window_(chrome_extension_window),
      on_window_created_(std::move(on_window_created)),
      on_window_destroyed_(std::move(on_window_destroyed)),
      on_layout_changed_(std::move(on_layout_changed)),
      on_extension_window_shown_(std::move(on_extension_window_shown)),
      window_lifecycle_(kestrel_native_host_window_lifecycle_create()) {}

KestrelWindowDelegate::~KestrelWindowDelegate() {
  if (window_lifecycle_) {
    kestrel_native_host_window_lifecycle_release(window_lifecycle_);
  }
}

cef_runtime_style_t KestrelWindowDelegate::GetWindowRuntimeStyle() {
  return chrome_extension_window_ ? CEF_RUNTIME_STYLE_CHROME
                                  : CEF_RUNTIME_STYLE_ALLOY;
}

void KestrelWindowDelegate::OnWindowCreated(CefRefPtr<CefWindow> window) {
  if (!kestrel_native_host_window_lifecycle_opened(window_lifecycle_)) {
    std::cerr << "KESTREL_NATIVE_CHROMIUM_WINDOW_LIFECYCLE_OPEN_FAILED"
              << std::endl;
    window->Close();
    return;
  }
  if (on_window_created_) on_window_created_(window);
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
  if (chrome_extension_window_ && on_extension_window_shown_) {
    on_extension_window_shown_();
  }
}

void KestrelWindowDelegate::OnWindowDestroyed(CefRefPtr<CefWindow>) {
  if (!kestrel_native_host_window_lifecycle_destroyed(window_lifecycle_)) {
    std::cerr << "KESTREL_NATIVE_CHROMIUM_WINDOW_LIFECYCLE_DESTROY_FAILED"
              << std::endl;
  }
  kestrel_native_host_window_lifecycle_release(window_lifecycle_);
  window_lifecycle_ = nullptr;
  if (on_window_destroyed_) on_window_destroyed_();
}

void KestrelWindowDelegate::OnLayoutChanged(CefRefPtr<CefView>,
                                            const CefRect&) {
  // CefWindow's FillLayout expands every direct child. Restore React's
  // bounded user surface after each layout so it cannot cover Kestrel chrome.
  if (chrome_extension_window_ && on_layout_changed_) on_layout_changed_();
}

bool KestrelWindowDelegate::CanClose(CefRefPtr<CefWindow>) {
  CefRefPtr<CefBrowser> browser = browser_view_->GetBrowser();
  if (browser && !browser->GetHost()->TryCloseBrowser()) return false;
  if (!kestrel_native_host_window_lifecycle_begin_close(window_lifecycle_)) {
    std::cerr << "KESTREL_NATIVE_CHROMIUM_WINDOW_LIFECYCLE_CLOSE_FAILED"
              << std::endl;
    return false;
  }
  return true;
}

CefSize KestrelWindowDelegate::GetPreferredSize(CefRefPtr<CefView>) {
  return CefSize(1180, 780);
}

void CreateKestrelTopLevelWindow(
    CefRefPtr<CefBrowserView> browser_view,
    CefRefPtr<CefBrowserView> chrome_extension_view,
    bool chrome_extension_window,
    KestrelWindowDelegate::WindowCreated on_window_created,
    KestrelWindowDelegate::WindowDestroyed on_window_destroyed,
    KestrelWindowDelegate::WindowAction on_layout_changed,
    KestrelWindowDelegate::WindowAction on_extension_window_shown) {
  CefWindow::CreateTopLevelWindow(new KestrelWindowDelegate(
      std::move(browser_view), std::move(chrome_extension_view),
      chrome_extension_window, std::move(on_window_created),
      std::move(on_window_destroyed), std::move(on_layout_changed),
      std::move(on_extension_window_shown)));
}
