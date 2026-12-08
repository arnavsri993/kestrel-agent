// Exact dependency floor policy for the retained desktop packaging toolchain.
export const MINIMATCH_SAFE_VERSION = "11.0.10";
export const CROSS_SPAWN_SAFE_VERSION = "7.1.2";
export const TAR_SAFE_VERSION = "8.0.4";
export const NODE_GYP_VERSION = "12.4.0";
export const NODE_GYP_PATCH = "e52d8804db1e9759e4f07af757e58e949175f296dd9eb19e76ed8f8da47979de";
export const NODE_GYP_SOURCE = "b3904a666876007099188090706bd9ae48ce33246c69cf19f33fab2d010407ec";
export const PICOMATCH_ADVISORY = "GHSA-fc5q-39xc-vjpf";
export const PICOMATCH_VERSION = "4.0.5";
// The authoritative GitHub advisory has no fixed-version event, but the live
// pnpm audit report says ">=4.0.8" even though npm has no 4.0.8 release.
// Pin that scanner metadata to require review if it changes; it is not evidence
// of remediation. The exact installed backport source and tests below are.
export const PICOMATCH_AUDIT_PATCHED_VERSIONS = Object.freeze([">=4.0.8"]);
export const PICOMATCH_PATCH = "10fa83fe269eaf7d53b39a29ddb989be11962f2da5f3728de19341f784d56976";
export const PICOMATCH_SOURCE = "45742d6ecac83d9dc0a85230c866260d846a1dc8ea462939414f9ab641333129";
export const GLOB_ADVISORY = "GHSA-c6wh-w8c3-cv3g";
export const GLOB_VERSION = "7.2.3";
export const GLOB_PATCH = "1a3a9d46b4d1d5a968765305e78f77e319b029586bf01f5a34a112a8fb636fdf";
export const GLOB_COMMON_SOURCE = "97fef991403a05e8b75e38714a80cf3a225ab5e4a0d89b878677f4f21430b0ed";
export const GLOB_ALLOWED_PATHS = Object.freeze([
  "apps__desktop>electron-builder>app-builder-lib>@electron/asar>glob",
  "apps__desktop>electron-builder>app-builder-lib>@electron/universal>@electron/asar>glob",
  "apps__desktop>electron-builder>app-builder-lib>electron-builder-squirrel-windows>electron-winstaller>@electron/asar>glob",
  "apps__desktop>electron-builder>app-builder-lib>electron-builder-squirrel-windows>electron-winstaller>temp>rimraf>glob",
  "apps__desktop>electron-builder>dmg-builder>app-builder-lib>@electron/asar>glob",
  "apps__desktop>electron-builder>dmg-builder>app-builder-lib>@electron/universal>@electron/asar>glob",
  "apps__desktop>electron-builder>dmg-builder>app-builder-lib>electron-builder-squirrel-windows>electron-winstaller>@electron/asar>glob",
  "apps__desktop>electron-builder>dmg-builder>app-builder-lib>electron-builder-squirrel-windows>electron-winstaller>temp>rimraf>glob",
]);
export const PATCHES = Object.freeze({
  "3.1.5": "705181d6ce27255ac9b9769d779e324711acf7c08b1514e9db7d03a986de7465",
  "5.1.9": "91207d50d68c402b0870e4bcf6e701c5ed32f7ce911083c5a474d2d9054b8d1d",
});
export const SOURCES = Object.freeze({
  "3.1.5": {
    "package.json": "eefa1c89527d52bbb2e8b053fe8ecf3e3ced399bdba82cf27e0e92edfd833938",
    "minimatch.js": "53a5a37ca8a8be0339b406570843c49a5ce9238c92d77b55247bad6a38cc458b",
  },
  "5.1.9": {
    "package.json": "dc1b9424c2ec4c845ba05e7402f7d22807f4ac85d31725892fd3dcafaa08f800",
    "minimatch.js": "1ecfc91de11294ef8c32afaa13cb1a0d0840cb36563ad033caeeb4fc781bfa50",
  },
});
export const BRACE = Object.freeze({
  "package.json": "8af7dc0916002266f3b01459ef691d9f834d8ecdb0e021263280a50b913d85fa",
  "dist/commonjs/index.js": "e0ede97c712339a70bae2c96c675b1ffd30052bdf57f37f5a97b5945c40a9ae6",
  "dist/esm/index.js": "eea9a18920e1cde68f0068c36c040541ad6e93b0bb89eaab38c8ab49925b90a8",
});
export const SAFE_OVERRIDES = Object.freeze({
  "cross-spawn": CROSS_SPAWN_SAFE_VERSION,
  "minimatch@9.0.9": MINIMATCH_SAFE_VERSION,
  "minimatch@10.2.5": MINIMATCH_SAFE_VERSION,
  "tar": TAR_SAFE_VERSION,
});
const desktop = "apps__desktop>electron-builder>";
const parents = ["app-builder-lib>", "dmg-builder>app-builder-lib>"];
const tails = {
  "3.1.5": [
    "@electron/asar>glob>",
    "@electron/asar>",
    "@electron/universal>@electron/asar>glob>",
    "@electron/universal>@electron/asar>",
    "@electron/universal>dir-compare>",
    "electron-builder-squirrel-windows>electron-winstaller>@electron/asar>glob>",
    "electron-builder-squirrel-windows>electron-winstaller>@electron/asar>",
    "electron-builder-squirrel-windows>electron-winstaller>temp>rimraf>glob>",
  ],
  "5.1.9": ["ejs>jake>filelist>"],
};
export const ALLOWED_PATHS = Object.freeze(
  Object.fromEntries([
    ...Object.entries(tails).flatMap(([version, paths]) =>
      parents.flatMap((parent) =>
        paths.map((path) => [`${desktop}${parent}${path}minimatch`, version]),
      ),
    ),
    ["apps__website>serve>serve-handler>minimatch", "3.1.5"],
  ]),
);

// Do not inherit npm/pnpm configuration, registry overrides, ignore lists or
// NODE_OPTIONS from the caller. Keep transport proxies and CA overrides so the
// isolated lockfile audit can use the caller's configured network path.
export function auditEnvironment(environment, temporary, corepackHome) {
  if (!environment.PATH || !temporary || !corepackHome)
    throw new Error("Cannot isolate audit environment.");
  const isolated = {
    PATH: environment.PATH,
    HOME: temporary,
    XDG_CONFIG_HOME: temporary,
    NPM_CONFIG_USERCONFIG: "/dev/null",
    NPM_CONFIG_GLOBALCONFIG: "/dev/null",
    COREPACK_HOME: corepackHome,
    COREPACK_ENABLE_NETWORK: "0",
  };
  for (const name of [
    "HTTP_PROXY",
    "HTTPS_PROXY",
    "ALL_PROXY",
    "NO_PROXY",
    "http_proxy",
    "https_proxy",
    "all_proxy",
    "no_proxy",
    "NODE_EXTRA_CA_CERTS",
    "SSL_CERT_FILE",
    "SSL_CERT_DIR",
  ]) {
    if (typeof environment[name] === "string") isolated[name] = environment[name];
  }
  return isolated;
}
function fail(message) {
  throw new Error(message);
}

// Findings are accepted only for reviewed backports. Minimatch, tar, and
// cross-spawn must resolve to upstream-fixed versions in the lock.
export function parseAuditResult(result) {
  if (result.error || ![0, 1].includes(result.status) || result.signal)
    fail(
      `pnpm audit could not complete: ${result.error?.message || `exit ${result.status}, signal ${result.signal}`} ${result.stderr || ""}`,
    );
  let report;
  try {
    report = JSON.parse(result.stdout);
  } catch {
    fail(
      `pnpm audit did not return valid JSON: ${result.stderr || String(result.stdout).slice(0, 500)}`,
    );
  }
  if (
    !report?.advisories ||
    typeof report.advisories !== "object" ||
    Array.isArray(report.advisories)
  )
    fail("Invalid audit report.");
  if (
    (result.status === 0) !==
    (Object.keys(report.advisories).length === 0)
  )
    fail("pnpm audit exit status is inconsistent with its report.");
  return report;
}

// Unknown or changed findings fail closed, including any minimatch advisory.
export function assessAudit(report, now) {
  if (!(now instanceof Date) || !Number.isFinite(now.getTime()))
    fail("Invalid audit time.");
  if (
    !report ||
    typeof report !== "object" ||
    !report.advisories ||
    typeof report.advisories !== "object" ||
    Array.isArray(report.advisories)
  )
    fail("Invalid audit report.");
  const counts = { info: 0, low: 0, moderate: 0, high: 0, critical: 0 };
  const accepted = [];
  for (const [key, advisory] of Object.entries(report.advisories)) {
    if (!advisory || !Object.hasOwn(counts, advisory.severity))
      fail("Audit severity is missing or unrecognized.");
    counts[advisory.severity]++;
    const picomatchFinding =
      key === "1247710" &&
      advisory.id === 1247710 &&
      advisory.github_advisory_id === PICOMATCH_ADVISORY &&
      advisory.module_name === "picomatch" &&
      advisory.severity === "high" &&
      advisory.vulnerable_versions === "<=4.0.7" &&
      PICOMATCH_AUDIT_PATCHED_VERSIONS.includes(advisory.patched_versions);
    const globFinding =
      key === "1251594" &&
      advisory.id === 1251594 &&
      advisory.github_advisory_id === GLOB_ADVISORY &&
      advisory.module_name === "glob" &&
      advisory.severity === "moderate" &&
      advisory.vulnerable_versions === "<=14.0.5" &&
      advisory.patched_versions === ">=14.0.6";
    if (!picomatchFinding && !globFinding)
      fail(`Unapproved audit finding: ${advisory.github_advisory_id || key}.`);
    if (!Array.isArray(advisory.findings) || !advisory.findings.length)
      fail("Advisory has no findings.");
    const seenPaths = new Set();
    for (const finding of advisory.findings) {
      if (
        !finding ||
        finding.version !== (globFinding ? GLOB_VERSION : PICOMATCH_VERSION) ||
        finding.dev !== true ||
        finding.optional !== false ||
        finding.bundled !== false ||
        !Array.isArray(finding.paths) ||
        !finding.paths.length
      )
        fail("Unapproved version or audit dependency flags.");
      for (const path of finding.paths) {
        if (typeof path !== "string")
          fail("Unapproved audit dependency path.");
        const workspace = path.split(">", 1)[0];
        const pathAllowed = globFinding
          ? GLOB_ALLOWED_PATHS.includes(path)
          : typeof path === "string" &&
            path.endsWith(">picomatch") &&
            new Set([
              ".",
              "apps__cli",
              "apps__desktop",
              "packages__agent-core",
              "packages__logger",
            ]).has(workspace);
        if (!pathAllowed || seenPaths.has(path))
          fail(`Unapproved or duplicate dependency path: ${path}.`);
        seenPaths.add(path);
        accepted.push({
          path,
          version: finding.version,
          module: globFinding ? "glob" : "picomatch",
        });
      }
    }
    if (globFinding && (
      seenPaths.size !== GLOB_ALLOWED_PATHS.length ||
      GLOB_ALLOWED_PATHS.some(path => !seenPaths.has(path))
    ))
      fail("Glob advisory paths changed; re-review the exact patched consumers.");
  }
  const actual = report.metadata?.vulnerabilities;
  if (
    !actual ||
    Object.keys(actual).length !== Object.keys(counts).length ||
    Object.entries(counts).some(([key, count]) => actual[key] !== count)
  )
    fail("Audit vulnerability counts are inconsistent.");
  return accepted;
}

// Evidence is mandatory even when the scanner returns no advisories.
export function applyAuditPolicy(report, now, verifyEvidence) {
  const accepted = assessAudit(report, now);
  verifyEvidence(accepted);
  return accepted;
}

export function verifyManifest(workspace, lock, patchHashes) {
  if (workspace?.overrides?.["brace-expansion"] !== "5.0.12")
    fail("Expected brace-expansion 5.0.12 override.");
  for (const [name, version] of Object.entries(SAFE_OVERRIDES)) {
    if (workspace?.overrides?.[name] !== version)
      fail(`Expected ${name} override to ${version}.`);
  }
  if (
    Object.keys(workspace?.overrides || {}).some(
      (key) =>
        key === "minimatch" ||
        (key.startsWith("minimatch@") && !Object.hasOwn(SAFE_OVERRIDES, key)),
    )
  )
    fail("Unexpected minimatch override.");
  const declared = workspace?.patchedDependencies;
  const locked = lock?.patchedDependencies;
  const legacyPatchCount = Object.keys(PATCHES).length;
  if (
    !declared ||
    !locked ||
    Object.keys(declared).filter((key) => key.startsWith("minimatch@")).length !==
      legacyPatchCount ||
    Object.keys(locked).filter((key) => key.startsWith("minimatch@")).length !==
      legacyPatchCount
  )
    fail("Legacy minimatch patch declaration or lock is incomplete.");
  const globPatch = `glob@${GLOB_VERSION}`;
  if (
    declared[globPatch] !== `patches/${globPatch}.patch` ||
    locked[globPatch] !== GLOB_PATCH ||
    patchHashes.glob !== GLOB_PATCH ||
    !lock.snapshots?.[`${globPatch}(patch_hash=${GLOB_PATCH})`] ||
    lock.snapshots?.[globPatch] ||
    Object.keys(declared).filter(key => key.startsWith("glob@")).length !== 1 ||
    Object.keys(locked).filter(key => key.startsWith("glob@")).length !== 1 ||
    Object.keys(lock.snapshots || {}).filter(key => key.startsWith("glob@7.")).length !== 1
  )
    fail("glob absolute-ignore backport declaration or lock mismatch.");
  const snapshots = Object.keys(lock.snapshots || {}).filter((key) =>
    key.startsWith("minimatch@"),
  );
  if (
    snapshots.length !== legacyPatchCount + 1 ||
    !lock.snapshots?.[`minimatch@${MINIMATCH_SAFE_VERSION}`] ||
    snapshots.some((key) => key.startsWith("minimatch@9.") || key.startsWith("minimatch@10."))
  )
    fail("Unexpected vulnerable minimatch version or snapshot in lock.");
  for (const name of [
    `cross-spawn@${CROSS_SPAWN_SAFE_VERSION}`,
    `minimatch@${MINIMATCH_SAFE_VERSION}`,
    `tar@${TAR_SAFE_VERSION}`,
  ]) {
    if (!lock.packages?.[name]) fail(`Patched package missing from lock: ${name}.`);
  }
  const nodeGyp = `node-gyp@${NODE_GYP_VERSION}`;
  if (
    declared[nodeGyp] !== `patches/${nodeGyp}.patch` ||
    locked[nodeGyp] !== NODE_GYP_PATCH ||
    patchHashes.nodeGyp !== NODE_GYP_PATCH ||
    !lock.snapshots?.[`${nodeGyp}(patch_hash=${NODE_GYP_PATCH})`] ||
    lock.snapshots?.[nodeGyp]
  )
    fail("node-gyp tar 8 compatibility patch or lock mismatch.");
  if (
    declared["picomatch@4.0.5"] !== "patches/picomatch@4.0.5.patch" ||
    locked["picomatch@4.0.5"] !== PICOMATCH_PATCH ||
    !lock.snapshots?.[`picomatch@4.0.5(patch_hash=${PICOMATCH_PATCH})`]
  )
    fail("Picomatch ReDoS backport declaration or lock mismatch.");
  if (
    Object.keys(lock.snapshots || {}).filter((key) =>
      key.startsWith("picomatch@4.0.5"),
    ).length !== 1
  )
    fail("Unexpected picomatch version or snapshot in lock.");
  if (patchHashes.picomatch !== PICOMATCH_PATCH)
    fail("Picomatch patch hash changed; re-review the ReDoS backport.");
  for (const [version, expected] of Object.entries(PATCHES)) {
    const name = `minimatch@${version}`;
    if (
      declared[name] !== `patches/${name}.patch` ||
      locked[name] !== expected ||
      patchHashes[version] !== expected ||
      !lock.snapshots?.[`${name}(patch_hash=${expected})`] ||
      lock.snapshots?.[name]
    )
      fail(`Patch, lock, or snapshot mismatch for ${name}.`);
  }
}

export function verifySourceHashes(version, sourceHashes, braceHashes, braceVersion) {
  const expected = SOURCES[version];
  if (
    !expected ||
    Object.keys(sourceHashes).length !== Object.keys(expected).length ||
    Object.entries(expected).some(([file, hash]) => sourceHashes[file] !== hash)
  )
    fail(`Installed minimatch ${version} source does not match reviewed backport.`);
  if (
    braceVersion !== "5.0.12" ||
    Object.keys(braceHashes).length !== Object.keys(BRACE).length ||
    Object.entries(BRACE).some(([file, hash]) => braceHashes[file] !== hash)
  )
    fail(`Installed brace-expansion for minimatch ${version} does not match 5.0.12.`);
}

export function verifyNodeGypSourceHash(sourceHash) {
  if (sourceHash !== NODE_GYP_SOURCE)
    fail("Installed node-gyp source does not match reviewed tar 8 compatibility patch.");
}

export function verifyGlobCommonSourceHash(sourceHash) {
  if (sourceHash !== GLOB_COMMON_SOURCE)
    fail("Installed glob source does not match the reviewed absolute-ignore backport.");
}
