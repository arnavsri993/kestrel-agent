#include "kestrel_bridge_query_handler.h"

#include <iostream>
#include <utility>

#include "include/cef_parser.h"
#include "kestrel_native_bridge_policy.h"

KestrelBridgeQueryHandler::KestrelBridgeQueryHandler(
    std::string allowed_shell_url,
    bool durable_profile_enabled,
    bool user_extensions_enabled,
    HostRequestDispatcher host_request_dispatcher,
    CoreRequestDispatcher core_request_dispatcher)
    : allowed_shell_url_(std::move(allowed_shell_url)),
      durable_profile_enabled_(durable_profile_enabled),
      user_extensions_enabled_(user_extensions_enabled),
      host_request_dispatcher_(std::move(host_request_dispatcher)),
      core_request_dispatcher_(std::move(core_request_dispatcher)) {}

bool KestrelBridgeQueryHandler::OnQuery(
    CefRefPtr<CefBrowser>,
    CefRefPtr<CefFrame> frame,
    int64_t query_id,
    const CefString& request,
    bool persistent,
    CefRefPtr<CefMessageRouterBrowserSide::Callback> callback) {
  const std::string document_url =
      frame ? frame->GetURL().ToString() : std::string();
  if (kestrel_native_bridge_document_allowed(
          frame && frame->IsMain() ? 1 : 0,
          reinterpret_cast<const uint8_t*>(document_url.data()),
          document_url.size(),
          reinterpret_cast<const uint8_t*>(allowed_shell_url_.data()),
          allowed_shell_url_.size()) != 1) {
    callback->Failure(403, "Kestrel native bridge rejects this document.");
    return true;
  }
  if (request.length() > 256 * 1024) {
    callback->Failure(413, "Kestrel native bridge request was too large.");
    return true;
  }
  if (!bridge_ready_logged_) {
    bridge_ready_logged_ = true;
    std::cout << "KESTREL_NATIVE_CHROMIUM_RENDERER_BRIDGE_READY" << std::endl;
  }
  CefRefPtr<CefValue> envelope = CefParseJSON(request, JSON_PARSER_RFC);
  if (!envelope || envelope->GetType() != VTYPE_DICTIONARY) {
    callback->Failure(400, "Kestrel native bridge request was invalid.");
    return true;
  }
  CefRefPtr<CefDictionaryValue> value = envelope->GetDictionary();
  const std::string kind = value->GetString("kind").ToString();
  if (kind == "subscribe") {
    const std::string channel = value->GetString("channel").ToString();
    if (!persistent ||
        kestrel_native_bridge_channel_allowed(
            reinterpret_cast<const uint8_t*>(channel.data()),
            channel.size()) != 1) {
      callback->Failure(400, "Kestrel native bridge subscription was invalid.");
      return true;
    }
    subscriptions_.emplace(query_id, Subscription{channel, callback});
    return true;
  }
  if (kind != "request" || persistent) {
    callback->Failure(400, "Kestrel native bridge envelope was invalid.");
    return true;
  }
  CefRefPtr<CefDictionaryValue> bridge_request =
      value->GetDictionary("request");
  if (!bridge_request || bridge_request->GetType("type") != VTYPE_STRING) {
    callback->Failure(400, "Kestrel native bridge command was invalid.");
    return true;
  }
  if (bridge_request->GetString("type").ToString() == "native-host-status") {
    const std::string status =
        std::string("{\"ok\":true,\"host\":\"chromium-cef\",\"profile\":\"") +
        (durable_profile_enabled_ ? "durable-isolated" : "isolated") +
        "\",\"credentialStorage\":\"disabled\",\"core\":\"ephemeral-or-unavailable\",\"browser\":\"" +
        (durable_profile_enabled_ ? "native-cef-durable-library"
                                  : "native-cef-in-memory-tabs") +
        "\",\"userExtensions\":\"" +
        (user_extensions_enabled_ ? "enabled-on-user-profile" : "disabled") +
        "\",\"durableProfile\":" +
        (durable_profile_enabled_ ? "true" : "false") +
        ",\"durableBrowserLibrary\":" +
        (durable_profile_enabled_ ? "true" : "false") + "}";
    callback->Success(status);
    std::cout << "KESTREL_NATIVE_CHROMIUM_BRIDGE_REQUEST_OK" << std::endl;
    return true;
  }
  if (host_request_dispatcher_ &&
      host_request_dispatcher_(bridge_request->Copy(false), callback)) {
    return true;
  }
  CefRefPtr<CefValue> core_request = CefValue::Create();
  if (!core_request->SetDictionary(bridge_request->Copy(false))) {
    callback->Failure(500,
                      "Kestrel native bridge could not serialize the command.");
    return true;
  }
  const CefString serialized = CefWriteJSON(core_request, JSON_WRITER_DEFAULT);
  if (serialized.empty()) {
    callback->Failure(500,
                      "Kestrel native bridge could not encode the command.");
    return true;
  }
  core_request_dispatcher_(serialized.ToString(), callback);
  return true;
}

void KestrelBridgeQueryHandler::OnQueryCanceled(
    CefRefPtr<CefBrowser>,
    CefRefPtr<CefFrame>,
    int64_t query_id) {
  subscriptions_.erase(query_id);
}

void KestrelBridgeQueryHandler::Publish(const std::string& channel,
                                        const std::string& event) {
  for (const auto& [query_id, subscription] : subscriptions_) {
    if (subscription.channel == channel) {
      subscription.callback->Success(event);
    }
  }
}
