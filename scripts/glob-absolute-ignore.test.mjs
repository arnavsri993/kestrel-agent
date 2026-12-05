import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import { GLOB_COMMON_SOURCE, GLOB_PATCH, GLOB_VERSION } from "./audit-minimatch-policy.mjs";

const repository = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const desktop = createRequire(join(repository, "apps/desktop/package.json"));
const builder = createRequire(desktop.resolve("electron-builder/package.json"));
const appBuilder = createRequire(builder.resolve("app-builder-lib/package.json"));
const asar = createRequire(appBuilder.resolve("@electron/asar/package.json"));
const globPackage = asar.resolve("glob/package.json");
const glob = asar("glob");

async function fixture(run) {
  const temporary = mkdtempSync(join(tmpdir(), "kestrel-glob-absolute-ignore-"));
  const root = join(temporary, "project{7,8}");
  mkdirSync(join(root, "ignored", "nested"), { recursive: true });
  writeFileSync(join(root, "keep.txt"), "keep");
  writeFileSync(join(root, "skip.log"), "skip");
  writeFileSync(join(root, "ignored", "nested", "secret.txt"), "secret");
  try {
    return await run({ root, temporary });
  } finally {
    rmSync(temporary, { recursive: true, force: true });
  }
}

describe("glob 7 absolute ignore backport", () => {
  it("resolves the exact patched glob dependency used by Electron ASAR", () => {
    const packageJson = JSON.parse(readFileSync(globPackage, "utf8"));
    const source = createHash("sha256")
      .update(readFileSync(join(dirname(globPackage), "common.js")))
      .digest("hex");
    expect(packageJson.version).toBe(GLOB_VERSION);
    expect(globPackage).toContain(`glob@${GLOB_VERSION}_patch_hash=${GLOB_PATCH}`);
    expect(source).toBe(GLOB_COMMON_SOURCE);
  });

  it("anchors absolute file ignores at a brace-containing root", async () => {
    await fixture(({ root }) => {
      expect(glob.sync("*", { cwd: root, root, ignore: ["/skip.log"] }).sort()).toEqual([
        "ignored",
        "keep.txt",
      ]);
    });
  });

  it("keeps absolute glob patterns and relative result paths compatible", async () => {
    await fixture(({ root }) => {
      expect(glob.sync("/*", { cwd: root, root, ignore: ["/skip.log"] }).sort()).toEqual(
        [join(root, "ignored"), join(root, "keep.txt")].sort(),
      );
    });
  });

  it("prunes ignored absolute directory patterns before traversal", async () => {
    await fixture(({ root }) => {
      expect(glob.sync("**/*", { cwd: root, root, ignore: ["/ignored/**"] }).sort()).toEqual([
        "keep.txt",
        "skip.log",
      ]);
    });
  });

  it("preserves brace alternatives in the absolute ignore pattern", async () => {
    await fixture(({ root }) => {
      writeFileSync(join(root, "matched-one.log"), "one");
      writeFileSync(join(root, "matched-two.log"), "two");
      writeFileSync(join(root, "unmatched.log"), "unmatched");
      expect(
        glob.sync("*", {
          cwd: root,
          root,
          ignore: ["/{matched-one,matched-two}.log"],
        }).sort(),
      ).toEqual(["ignored", "keep.txt", "skip.log", "unmatched.log"]);
    });
  });

  it("preserves relative ignores and does not apply out-of-root absolute ignores", async () => {
    await fixture(({ root, temporary }) => {
      expect(glob.sync("*", { cwd: root, root, ignore: ["skip.log"] }).sort()).toEqual([
        "ignored",
        "keep.txt",
      ]);
      expect(
        glob.sync("*", {
          cwd: root,
          root,
          ignore: [join(temporary, "outside.log")],
        }).sort(),
      ).toEqual(["ignored", "keep.txt", "skip.log"]);
    });
  });

  it("retains the callback API used by the Electron ASAR 3 packer", async () => {
    await fixture(async ({ root }) => {
      const matches = await new Promise((resolveMatches, reject) => {
        glob("*", { cwd: root, root, ignore: ["/skip.log"] }, (error, files) => {
          if (error) reject(error);
          else resolveMatches(files);
        });
      });
      expect(matches.sort()).toEqual(["ignored", "keep.txt"]);
    });
  });
});
