#ifndef KESTREL_BRIDGE_QUERY_HANDLER_H_
#define KESTREL_BRIDGE_QUERY_HANDLER_H_
#pragma once

#include <cstdint>
#include <functional>
#include <map>
#include <string>

#include "include/cef_browser.h"
#include "include/cef_frame.h"
#include "include/cef_values.h"
#include "include/wrapper/cef_message_router.h"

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
                            bool durable_profile_enabled,
                            bool user_extensions_enabled,
                            HostRequestDispatcher host_request_dispatcher,
                            CoreRequestDispatcher core_request_dispatcher);

  bool OnQuery(
      CefRefPtr<CefBrowser> browser,
      CefRefPtr<CefFrame> frame,
      int64_t query_id,
      const CefString& request,
      bool persistent,
      CefRefPtr<CefMessageRouterBrowserSide::Callback> callback) override;

  void OnQueryCanceled(CefRefPtr<CefBrowser> browser,
                       CefRefPtr<CefFrame> frame,
                       int64_t query_id) override;

  void Publish(const std::string& channel, const std::string& event);

 private:
  struct Subscription {
    std::string channel;
    CefRefPtr<CefMessageRouterBrowserSide::Callback> callback;
  };

  std::string allowed_shell_url_;
  bool durable_profile_enabled_;
  bool user_extensions_enabled_;
  HostRequestDispatcher host_request_dispatcher_;
  CoreRequestDispatcher core_request_dispatcher_;
  std::map<int64_t, Subscription> subscriptions_;
  bool bridge_ready_logged_ = false;
};

#endif  // KESTREL_BRIDGE_QUERY_HANDLER_H_
