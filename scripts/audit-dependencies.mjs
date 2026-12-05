#!/usr/bin/env node
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { copyFileSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { homedir, tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { ALLOWED_PATHS, BRACE, CROSS_SPAWN_SAFE_VERSION, GLOB_ALLOWED_PATHS, GLOB_PATCH, GLOB_VERSION, MINIMATCH_SAFE_VERSION, NODE_GYP_PATCH, NODE_GYP_SOURCE, NODE_GYP_VERSION, PATCHES, PICOMATCH_PATCH, PICOMATCH_SOURCE, PICOMATCH_VERSION, SOURCES, TAR_SAFE_VERSION, applyAuditPolicy, auditEnvironment, parseAuditResult, verifyGlobCommonSourceHash, verifyManifest, verifyNodeGypSourceHash, verifySourceHashes } from "./audit-minimatch-policy.mjs";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const hash = path => createHash("sha256").update(readFileSync(path)).digest("hex");
function pnpm(args, options = {}) {
  return spawnSync("corepack", ["pnpm", ...args], { cwd: root, encoding: "utf8", timeout: 120_000, maxBuffer: 16 * 1024 * 1024, ...options });
}
function rawAudit() {
  const temporary = mkdtempSync(join(tmpdir(), "kestrel-raw-audit-"));
  try {
    copyFileSync(join(root, "pnpm-lock.yaml"), join(temporary, "pnpm-lock.yaml"));
    // pnpm audits every importer in the lockfile; these minimal files prevent
    // local auditConfig and project-level ignore lists from hiding findings.
    writeFileSync(join(temporary, "pnpm-workspace.yaml"), "packages: []\n");
    writeFileSync(join(temporary, "package.json"), JSON.stringify({ name: "kestrel-raw-dependency-audit", private: true, packageManager: "pnpm@11.15.1" }));
    const corepackHome = process.env.COREPACK_HOME || join(homedir(), ".cache", "node", "corepack");
    return pnpm(["audit", "--json", "--audit-level", "info"], { cwd: temporary, env: auditEnvironment(process.env, temporary, corepackHome) });
  } finally {
    rmSync(temporary, { recursive: true, force: true });
  }
}
function resolveConsumer(path) {
  const [workspace, ...packages] = path.split(">");
  if (workspace !== "apps__desktop" && workspace !== "apps__website") throw new Error(`Unexpected workspace ${workspace}.`);
  let from = createRequire(join(root, workspace.replace("__", "/"), "package.json"));
  for (const name of packages.slice(0, -1)) from = createRequire(from.resolve(`${name}/package.json`));
  if (packages.at(-1) !== "minimatch") throw new Error(`Unexpected audit dependency: ${path}.`);
  const entrypoint = from.resolve("minimatch");
  const manifest = from.resolve("minimatch/package.json");
  return { consumer: createRequire(manifest), entrypoint, manifest };
}
function resolveGlobConsumer(path) {
  const [workspace, ...packages] = path.split(">");
  if (workspace !== "apps__desktop" || packages.at(-1) !== "glob")
    throw new Error(`Unexpected glob audit dependency: ${path}.`);
  let from = createRequire(join(root, "apps/desktop/package.json"));
  for (const name of packages.slice(0, -1))
    from = createRequire(from.resolve(`${name}/package.json`));
  return {
    entrypoint: from.resolve("glob"),
    manifest: from.resolve("glob/package.json"),
  };
}
function verifyConfiguration() {
  const desktop = createRequire(join(root, "apps/desktop/package.json"));
  const builder = createRequire(desktop.resolve("electron-builder/package.json"));
  const yaml = builder("js-yaml");
  const workspace = yaml.load(readFileSync(join(root, "pnpm-workspace.yaml"), "utf8"));
  const lock = yaml.load(readFileSync(join(root, "pnpm-lock.yaml"), "utf8"));
  verifyManifest(workspace, lock, {
    ...Object.fromEntries(Object.keys(PATCHES).map(version => [version, hash(join(root, "patches", `minimatch@${version}.patch`))])),
    nodeGyp: hash(join(root, "patches", `node-gyp@${NODE_GYP_VERSION}.patch`)),
    picomatch: hash(join(root, "patches", "picomatch@4.0.5.patch")),
    glob: hash(join(root, "patches", `glob@${GLOB_VERSION}.patch`)),
  });
}
function verifyPackageVersion(consumer, name, expected) {
  const packagePath = consumer.resolve(`${name}/package.json`);
  const actual = JSON.parse(readFileSync(packagePath, "utf8")).version;
  if (actual !== expected) throw new Error(`${name} resolved to ${actual}; expected ${expected}.`);
}
function verifyInstalled() {
  const verified = new Set();
  for (const [path, version] of Object.entries(ALLOWED_PATHS)) {
    const { consumer, entrypoint, manifest: packagePath } = resolveConsumer(path);
    const installedVersion = JSON.parse(readFileSync(packagePath, "utf8")).version;
    if (installedVersion !== version || !packagePath.includes(`minimatch@${version}_patch_hash=${PATCHES[version]}`)) throw new Error(`Resolved package identity does not match: ${path}.`);
    const entryFile = ["3.1.5", "5.1.9"].includes(version) ? "minimatch.js" : "dist/commonjs/index.js";
    if (entrypoint !== join(dirname(packagePath), entryFile)) throw new Error(`Resolved minimatch entrypoint changed: ${path}.`);
    const braceManifest = consumer.resolve("brace-expansion/package.json");
    const braceRoot = dirname(braceManifest);
    const braceVersion = JSON.parse(readFileSync(braceManifest, "utf8")).version;
    const sourceHashes = Object.fromEntries(Object.keys(SOURCES[version]).map(file => [file, hash(join(dirname(packagePath), file))]));
    const braceHashes = Object.fromEntries(Object.keys(BRACE).map(file => [file, hash(join(braceRoot, file))]));
    verifySourceHashes(version, sourceHashes, braceHashes, braceVersion);
    verified.add(version);
  }
  if (Object.keys(PATCHES).some(version => !verified.has(version))) throw new Error("Installed evidence does not cover every retained legacy minimatch backport.");
  const resolvedGlobPaths = new Set();
  for (const dependencyPath of GLOB_ALLOWED_PATHS) {
    const { entrypoint, manifest: packagePath } = resolveGlobConsumer(dependencyPath);
    const installedVersion = JSON.parse(readFileSync(packagePath, "utf8")).version;
    const expectedIdentity = `glob@${GLOB_VERSION}_patch_hash=${GLOB_PATCH}`;
    if (
      installedVersion !== GLOB_VERSION ||
      !packagePath.includes(expectedIdentity) ||
      !entrypoint.includes(expectedIdentity)
    )
      throw new Error(`Resolved glob package identity does not match: ${dependencyPath}.`);
    verifyGlobCommonSourceHash(hash(join(dirname(packagePath), "common.js")));
    resolvedGlobPaths.add(dependencyPath);
  }
  if (
    resolvedGlobPaths.size !== GLOB_ALLOWED_PATHS.length ||
    GLOB_ALLOWED_PATHS.some(dependencyPath => !resolvedGlobPaths.has(dependencyPath))
  )
    throw new Error("Installed glob evidence does not cover every reviewed audit path.");
  const desktop = createRequire(join(root, "apps/desktop/package.json"));
  const builder = createRequire(desktop.resolve("electron-builder/package.json"));
  const appBuilder = createRequire(builder.resolve("app-builder-lib/package.json"));
  const universal = createRequire(appBuilder.resolve("@electron/universal/package.json"));
  const builderUtil = createRequire(appBuilder.resolve("builder-util/package.json"));
  const electronRebuild = createRequire(appBuilder.resolve("@electron/rebuild"));
  const nodeGypPackage = electronRebuild.resolve("node-gyp/package.json");
  const nodeGyp = createRequire(nodeGypPackage);
  if (!nodeGypPackage.includes(`node-gyp@${NODE_GYP_VERSION}_patch_hash=${NODE_GYP_PATCH}`)) {
    throw new Error("Resolved node-gyp does not include the reviewed tar 8 compatibility patch.");
  }
  verifyNodeGypSourceHash(hash(join(dirname(nodeGypPackage), "lib/install.js")));
  const website = createRequire(join(root, "apps/website/package.json"));
  const serve = createRequire(website.resolve("serve/package.json"));
  const clipboardy = createRequire(serve.resolve("clipboardy"));
  const execa = createRequire(clipboardy.resolve("execa"));
  for (const consumer of [appBuilder, universal]) verifyPackageVersion(consumer, "minimatch", MINIMATCH_SAFE_VERSION);
  for (const consumer of [appBuilder, nodeGyp]) verifyPackageVersion(consumer, "tar", TAR_SAFE_VERSION);
  for (const consumer of [builderUtil, execa]) verifyPackageVersion(consumer, "cross-spawn", CROSS_SPAWN_SAFE_VERSION);
  const storeEntry = readdirSync(join(root, "node_modules/.pnpm")).find(entry => entry.startsWith(`picomatch@${PICOMATCH_VERSION}_patch_hash=${PICOMATCH_PATCH}`));
  if (!storeEntry) throw new Error("Patched picomatch store entry is missing.");
  const packagePath = join(root, "node_modules/.pnpm", storeEntry, "node_modules/picomatch/package.json");
  const sourcePath = join(dirname(packagePath), "lib/parse.js");
  if (JSON.parse(readFileSync(packagePath, "utf8")).version !== PICOMATCH_VERSION || !packagePath.includes(`picomatch@${PICOMATCH_VERSION}_patch_hash=${PICOMATCH_PATCH}`) || hash(sourcePath) !== PICOMATCH_SOURCE) throw new Error("Installed picomatch is not the exact reviewed ReDoS backport.");
  const check = pnpm(["exec", "vitest", "run", "scripts/minimatch-compat.test.mjs", "scripts/picomatch-backport.test.mjs", "scripts/glob-absolute-ignore.test.mjs"]);
  process.stdout.write(check.stdout || "");
  process.stderr.write(check.stderr || "");
  if (check.error || check.status !== 0) throw new Error(`Installed backport regression tests failed: ${check.error?.message || `exit ${check.status}`}.`);
}
try {
  const audit = rawAudit();
  // Preserve the scanner output even when it is malformed or inconsistent.
  if (audit.stdout) process.stdout.write(audit.stdout.endsWith("\n") ? audit.stdout : `${audit.stdout}\n`);
  if (audit.stderr) process.stderr.write(audit.stderr);
  const report = parseAuditResult(audit);
  const accepted = applyAuditPolicy(report, new Date(), () => {
    verifyConfiguration();
    verifyInstalled();
  });
  if (accepted.length) console.log(`Reviewed dependency backports and upstream dependency floors were verified for ${accepted.length} advisory paths.`);
  else console.log("pnpm audit reported no findings; all dependency backports and upstream floors were verified.");
} catch (error) {
  console.error(`Dependency audit failed: ${error instanceof Error ? error.message : String(error)}`);
  process.exitCode = 1;
}
