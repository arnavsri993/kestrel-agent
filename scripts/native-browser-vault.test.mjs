import { execFileSync, spawnSync } from "node:child_process";
import { chmodSync, mkdtempSync, realpathSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { afterAll, beforeAll, describe, it, expect } from "vitest";
import { compileNativeLocalVaultCrypto, nativeLocalVaultLinkFlags } from "./build-native-local-vault.mjs";

describe.skipIf(process.platform !== "darwin")("native browser personal-info vault", () => {
  let temporary;
  let executable;
  beforeAll(() => {
    const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
    const src = join(root, "apps/native-chromium-host/src");
    temporary = realpathSync(mkdtempSync(join(tmpdir(), "kestrel-native-browser-vault-test-")));
    const object = join(temporary, "vault-crypto.o");
    executable = join(temporary, "fixture");
    const sdk = execFileSync("/usr/bin/xcrun", ["--show-sdk-path"], { encoding: "utf8", timeout: 10000 }).trim();
    const target = `${process.arch === "arm64" ? "arm64" : "x86_64"}-apple-macosx13.0`;
    compileNativeLocalVaultCrypto(object, { target });
    execFileSync("/usr/bin/xcrun", ["clang++", "-std=c++20", "-fobjc-arc", "-Wall", "-Wextra", "-Werror", "-mmacosx-version-min=13.0", "-isysroot", sdk,
      join(src, "kestrel_local_vault.mm"), join(src, "kestrel_local_vault_crypto_process.mm"),
      join(src, "kestrel_native_browser_vault.mm"),
      join(root, "apps/native-chromium-host/tests/native_browser_vault_test.mm"), object,
      ...nativeLocalVaultLinkFlags(), "-framework", "Foundation", "-framework", "Security", "-o", executable],
    { timeout: 60000, stdio: "pipe" });
    chmodSync(executable, 0o700);
  }, 160000);
  afterAll(() => { if (temporary) rmSync(temporary, { recursive: true, force: true }); });
  it("round-trips authenticated profile data and preserves corrupt or unsafe files", () => {
    const result = spawnSync(executable, [temporary], { encoding: "utf8", timeout: 15000 });
    expect(result.error).toBeUndefined();
    expect(result.status, result.stderr).toBe(0);
    expect(result.stderr).toBe("");
  });
});
