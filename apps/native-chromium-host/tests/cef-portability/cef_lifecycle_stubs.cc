// These functions replace the CEF C API in this link-only policy/lifecycle
// probe. The real browser runtime is exercised by the platform smoke suites.
extern int g_message_loop_calls;
extern int g_shutdown_calls;

extern "C" int kestrel_cef_api_hash_matches(void) { return 1; }

extern "C" int cef_execute_process(const void*, void*, void*) { return -1; }

extern "C" int cef_initialize(const void*, const void*, void*, void*) {
  return 1;
}

extern "C" int cef_get_exit_code(void) { return 0; }

extern "C" void cef_run_message_loop(void) { ++g_message_loop_calls; }

extern "C" void cef_quit_message_loop(void) {}

extern "C" void cef_shutdown(void) { ++g_shutdown_calls; }
