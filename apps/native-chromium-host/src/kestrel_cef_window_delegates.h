#ifndef KESTREL_CEF_WINDOW_DELEGATES_H_
#define KESTREL_CEF_WINDOW_DELEGATES_H_
#pragma once

#include <functional>

#include "include/views/cef_browser_view.h"
#include "include/views/cef_window.h"
#include "kestrel_native_window_lifecycle.h"

CefRefPtr<CefBrowserViewDelegate> CreateKestrelAlloyBrowserViewDelegate();
CefRefPtr<CefBrowserViewDelegate> CreateKestrelChromeBrowserViewDelegate();

class KestrelWindowDelegate final : public CefWindowDelegate {
 public:
  using WindowCreated = std::function<void(CefRefPtr<CefWindow>)>;
  using WindowDestroyed = std::function<void()>;
  using WindowAction = std::function<void()>;

  KestrelWindowDelegate(
      CefRefPtr<CefBrowserView> browser_view,
      CefRefPtr<CefBrowserView> chrome_extension_view,
      bool chrome_extension_window,
      WindowCreated on_window_created,
      WindowDestroyed on_window_destroyed,
      WindowAction on_layout_changed,
      WindowAction on_extension_window_shown);
  ~KestrelWindowDelegate() override;

  cef_runtime_style_t GetWindowRuntimeStyle() override;
  void OnWindowCreated(CefRefPtr<CefWindow> window) override;
  void OnWindowDestroyed(CefRefPtr<CefWindow> window) override;
  void OnLayoutChanged(CefRefPtr<CefView> view,
                       const CefRect& new_bounds) override;
  bool CanClose(CefRefPtr<CefWindow> window) override;
  CefSize GetPreferredSize(CefRefPtr<CefView> view) override;

 private:
  CefRefPtr<CefBrowserView> browser_view_;
  CefRefPtr<CefBrowserView> chrome_extension_view_;
  const bool chrome_extension_window_;
  WindowCreated on_window_created_;
  WindowDestroyed on_window_destroyed_;
  WindowAction on_layout_changed_;
  WindowAction on_extension_window_shown_;
  KestrelNativeWindowLifecycle* window_lifecycle_;

  IMPLEMENT_REFCOUNTING(KestrelWindowDelegate);
};

// Create the same CEF-owned top-level window on every desktop target. Platform
// hosts supply only the small callbacks that touch their native window system.
void CreateKestrelTopLevelWindow(
    CefRefPtr<CefBrowserView> browser_view,
    CefRefPtr<CefBrowserView> chrome_extension_view,
    bool chrome_extension_window,
    KestrelWindowDelegate::WindowCreated on_window_created,
    KestrelWindowDelegate::WindowDestroyed on_window_destroyed,
    KestrelWindowDelegate::WindowAction on_layout_changed,
    KestrelWindowDelegate::WindowAction on_extension_window_shown);

#endif  // KESTREL_CEF_WINDOW_DELEGATES_H_
