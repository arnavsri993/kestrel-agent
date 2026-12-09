import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const host = readFileSync(new URL("../src/kestrel_native_host.mm", import.meta.url), "utf8");
const desktop = readFileSync(new URL("../src/kestrel_chromium_desktop.mm", import.meta.url), "utf8");
const rustEntry = readFileSync(new URL("../rust/native-host-entry/src/lib.rs", import.meta.url), "utf8");

test("native CEF hosts use Rust to order loop exit, cleanup, and shutdown", () => {
  for (const source of [host, desktop]) {
    assert.match(source, /kestrel_cef_run_message_loop_with_cleanup\([\s\S]*?KestrelNativeHostPreShutdownCleanup/);
    assert.doesNotMatch(source, /kestrel_cef_run_message_loop\(\)/);
    assert.doesNotMatch(source, /kestrel_cef_shutdown\(\)/);
  }

  assert.match(
    rustEntry,
    /kestrel_native_host_cef_run_message_loop_with_cleanup[\s\S]*?cef_run_message_loop\(\)[\s\S]*?cleanup\(context\)[\s\S]*?cef_shutdown\(\)/,
  );
});
