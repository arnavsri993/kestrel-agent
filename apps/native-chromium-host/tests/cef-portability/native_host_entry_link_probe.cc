#include "kestrel_cef_lifecycle.h"
#include "kestrel_native_bridge_policy.h"
#include "kestrel_native_chromium_startup_policy.h"
#include "kestrel_native_launch_policy.h"
#include "kestrel_native_sandbox_policy.h"
#include "kestrel_native_window_layout.h"
#include "kestrel_native_window_lifecycle.h"

#include <cstring>
#include <cstdlib>

extern "C" int kestrel_native_host_external_url_is_allowed(
    const uint8_t* bytes, size_t length);
extern "C" void* kestrel_native_host_profile_reservation_acquire(
    const uint8_t* path, size_t length, int* error);

int g_message_loop_calls = 0;
int g_shutdown_calls = 0;
bool g_cleanup_observed = false;

namespace {

void Check(bool passed) {
  if (!passed) std::abort();
}

void Cleanup(void*) {
  g_cleanup_observed = g_message_loop_calls == 1 && g_shutdown_calls == 0;
}

}  // namespace

int main(int argc, char* argv[]) {
  Check(kestrel_native_host_launch_mode(argc, argv) ==
        kKestrelNativeLaunchDefaultShell);
  Check(kestrel_native_host_window_coordinate_origin() ==
        KESTREL_NATIVE_WINDOW_ORIGIN_TOP_LEFT);

  auto* window_lifecycle = kestrel_native_host_window_lifecycle_create();
  Check(window_lifecycle != nullptr);
  Check(kestrel_native_host_window_lifecycle_opened(window_lifecycle) == 1);
  Check(kestrel_native_host_window_lifecycle_opened(window_lifecycle) == 0);
  Check(kestrel_native_host_window_lifecycle_begin_close(window_lifecycle) == 1);
  Check(kestrel_native_host_window_lifecycle_begin_close(window_lifecycle) == 1);
  Check(kestrel_native_host_window_lifecycle_destroyed(window_lifecycle) == 1);
  Check(kestrel_native_host_window_lifecycle_destroyed(window_lifecycle) == 0);
  kestrel_native_host_window_lifecycle_release(window_lifecycle);
  Check(kestrel_native_host_window_lifecycle_opened(nullptr) == 0);

  KestrelNativeBrowserViewport viewport{};
  Check(kestrel_native_host_browser_viewport_bounds(
            320, 200, 10, 20, 250, 160, 1,
            KESTREL_NATIVE_WINDOW_ORIGIN_TOP_LEFT, &viewport) == 1);
  Check(viewport.x == 10 && viewport.y == 20 && viewport.width == 250 &&
        viewport.height == 160 && viewport.visible == 1);

  constexpr char trusted_shell[] = "chrome-extension://kestrel-shell/index.html";
  Check(kestrel_native_bridge_document_allowed(
            1, reinterpret_cast<const uint8_t*>(trusted_shell),
            std::strlen(trusted_shell),
            reinterpret_cast<const uint8_t*>(trusted_shell),
            std::strlen(trusted_shell)) == 1);
  constexpr char ordinary_page[] = "https://example.test/";
  Check(kestrel_native_bridge_document_allowed(
            1, reinterpret_cast<const uint8_t*>(ordinary_page),
            std::strlen(ordinary_page),
            reinterpret_cast<const uint8_t*>(trusted_shell),
            std::strlen(trusted_shell)) == 0);
  constexpr char other_extension[] =
      "chrome-extension://another-extension/page.html";
  Check(kestrel_native_bridge_document_allowed(
            1, reinterpret_cast<const uint8_t*>(other_extension),
            std::strlen(other_extension),
            reinterpret_cast<const uint8_t*>(trusted_shell),
            std::strlen(trusted_shell)) == 0);
  Check(kestrel_native_bridge_document_allowed(
            0, reinterpret_cast<const uint8_t*>(trusted_shell),
            std::strlen(trusted_shell),
            reinterpret_cast<const uint8_t*>(trusted_shell),
            std::strlen(trusted_shell)) == 0);
  constexpr char allowed_channel[] = "browser-event";
  constexpr char denied_channel[] = "privileged-tool";
  Check(kestrel_native_bridge_channel_allowed(
            reinterpret_cast<const uint8_t*>(allowed_channel),
            std::strlen(allowed_channel)) == 1);
  Check(kestrel_native_bridge_channel_allowed(
            reinterpret_cast<const uint8_t*>(denied_channel),
            std::strlen(denied_channel)) == 0);

  constexpr char https_url[] = "https://example.test/";
  constexpr char javascript_url[] = "javascript:alert(1)";
  Check(kestrel_native_host_external_url_is_allowed(
            reinterpret_cast<const uint8_t*>(https_url),
            std::strlen(https_url)) == 1);
  Check(kestrel_native_host_external_url_is_allowed(
            reinterpret_cast<const uint8_t*>(javascript_url),
            std::strlen(javascript_url)) == 0);
  Check(kestrel_native_sandbox_override_allowed(1) == 0);
  Check((kestrel_native_chromium_startup_policy(1, 0, 0, 0, 0, 0) &
         kAppendDisableExtensions) != 0);
  int reservation_error = 0;
  Check(kestrel_native_host_profile_reservation_acquire(
            nullptr, 0, &reservation_error) == nullptr);

  Check(kestrel_cef_execute_process(nullptr, nullptr, nullptr) == -1);
  Check(kestrel_cef_initialize(nullptr, nullptr, nullptr, nullptr) == 1);
  kestrel_cef_run_message_loop_with_cleanup(Cleanup, nullptr);
  Check(g_cleanup_observed && g_shutdown_calls == 1);
}
