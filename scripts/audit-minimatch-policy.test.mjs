import { describe, expect, it } from "vitest";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { resolve } from "node:path";
import {
  ALLOWED_PATHS,
  BRACE,
  CROSS_SPAWN_SAFE_VERSION,
  GLOB_ADVISORY,
  GLOB_ALLOWED_PATHS,
  GLOB_COMMON_SOURCE,
  GLOB_PATCH,
  GLOB_VERSION,
  MINIMATCH_SAFE_VERSION,
  NODE_GYP_PATCH,
  NODE_GYP_SOURCE,
  NODE_GYP_VERSION,
  PATCHES,
  PICOMATCH_ADVISORY,
  PICOMATCH_AUDIT_PATCHED_VERSIONS,
  PICOMATCH_PATCH,
  PICOMATCH_VERSION,
  SAFE_OVERRIDES,
  SOURCES,
  TAR_SAFE_VERSION,
  applyAuditPolicy,
  assessAudit,
  auditEnvironment,
  parseAuditResult,
  verifyManifest,
  verifyGlobCommonSourceHash,
  verifyNodeGypSourceHash,
  verifySourceHashes,
} from "./audit-minimatch-policy.mjs";

const now = new Date("2026-12-04T18:00:00Z");
const emptyReport = () => ({
  advisories: {},
  metadata: {
    vulnerabilities: { info: 0, low: 0, moderate: 0, high: 0, critical: 0 },
  },
});
const picomatchReport = (patched = ">=4.0.8", paths = [".>vitest>picomatch"]) => ({
  advisories: {
    "1247710": {
      id: 1247710,
      github_advisory_id: PICOMATCH_ADVISORY,
      module_name: "picomatch",
      severity: "high",
      vulnerable_versions: "<=4.0.7",
      patched_versions: patched,
      findings: [
        {
          version: PICOMATCH_VERSION,
          paths,
          dev: true,
          optional: false,
          bundled: false,
        },
      ],
    },
  },
  metadata: {
    vulnerabilities: { info: 0, low: 0, moderate: 0, high: 1, critical: 0 },
  },
});
const globReport = (paths = GLOB_ALLOWED_PATHS) => ({
  advisories: {
    "1251594": {
      id: 1251594,
      github_advisory_id: GLOB_ADVISORY,
      module_name: "glob",
      severity: "moderate",
      vulnerable_versions: "<=14.0.5",
      patched_versions: ">=14.0.6",
      findings: [
        {
          version: GLOB_VERSION,
          paths,
          dev: true,
          optional: false,
          bundled: false,
        },
      ],
    },
  },
  metadata: {
    vulnerabilities: { info: 0, low: 0, moderate: 1, high: 0, critical: 0 },
  },
});

function manifest() {
  const patchedDependencies = Object.fromEntries(
    Object.keys(PATCHES).map((version) => [
      `minimatch@${version}`,
      `patches/minimatch@${version}.patch`,
    ]),
  );
  const locked = Object.fromEntries(
    Object.entries(PATCHES).map(([version, hash]) => [`minimatch@${version}`, hash]),
  );
  const snapshots = Object.fromEntries(
    Object.entries(PATCHES).map(([version, hash]) => [
      `minimatch@${version}(patch_hash=${hash})`,
      {},
    ]),
  );
  const nodeGyp = `node-gyp@${NODE_GYP_VERSION}`;
  patchedDependencies[nodeGyp] = `patches/${nodeGyp}.patch`;
  locked[nodeGyp] = NODE_GYP_PATCH;
  snapshots[`${nodeGyp}(patch_hash=${NODE_GYP_PATCH})`] = {};
  const glob = `glob@${GLOB_VERSION}`;
  patchedDependencies[glob] = `patches/${glob}.patch`;
  locked[glob] = GLOB_PATCH;
  snapshots[`${glob}(patch_hash=${GLOB_PATCH})`] = {};
  snapshots[`minimatch@${MINIMATCH_SAFE_VERSION}`] = {};
  snapshots[`picomatch@${PICOMATCH_VERSION}(patch_hash=${PICOMATCH_PATCH})`] = {};
  patchedDependencies[`picomatch@${PICOMATCH_VERSION}`] =
    `patches/picomatch@${PICOMATCH_VERSION}.patch`;
  locked[`picomatch@${PICOMATCH_VERSION}`] = PICOMATCH_PATCH;
  const packages = Object.fromEntries(
    [
      `cross-spawn@${CROSS_SPAWN_SAFE_VERSION}`,
      `minimatch@${MINIMATCH_SAFE_VERSION}`,
      `tar@${TAR_SAFE_VERSION}`,
    ].map((name) => [name, {}]),
  );
  return [
    {
      overrides: { "brace-expansion": "5.0.12", ...SAFE_OVERRIDES },
      patchedDependencies,
    },
    { patchedDependencies: locked, packages, snapshots },
    { ...PATCHES, nodeGyp: NODE_GYP_PATCH, picomatch: PICOMATCH_PATCH, glob: GLOB_PATCH },
  ];
}

describe("dependency audit policy", () => {
  it("accepts a clean report and requires installed evidence", () => {
    let called = false;
    expect(applyAuditPolicy(emptyReport(), now, () => (called = true))).toEqual([]);
    expect(called).toBe(true);
    expect(() =>
      applyAuditPolicy(emptyReport(), now, () => {
        throw new Error("missing installed evidence");
      }),
    ).toThrow(/missing installed evidence/);
  });

  it.each([
    ["minimatch", "GHSA-c859-jr93-m5j4"],
    ["tar", "GHSA-7c32-79xj-j3jp"],
    ["cross-spawn", "GHSA-ghv9-86vm-4v8m"],
    ["glob", GLOB_ADVISORY],
  ])("rejects unresolved %s findings", (module, advisory) => {
    const report = emptyReport();
    report.advisories["unexpected"] = {
      github_advisory_id: advisory,
      module_name: module,
      severity: "high",
    };
    report.metadata.vulnerabilities.high = 1;
    expect(() => assessAudit(report, now)).toThrow(/Unapproved audit finding/);
  });

  it("accepts only the exact development picomatch backport paths", () => {
    const report = picomatchReport();
    expect(assessAudit(report, now)).toContainEqual({
      path: ".>vitest>picomatch",
      version: PICOMATCH_VERSION,
      module: "picomatch",
    });
    expect(PICOMATCH_AUDIT_PATCHED_VERSIONS).toEqual([">=4.0.8"]);
    for (const patched of ["None", ">=4.0.9"]) {
      expect(() => assessAudit(picomatchReport(patched), now)).toThrow(
        /Unapproved audit finding/,
      );
    }
    expect(() =>
      assessAudit(picomatchReport(">=4.0.8", ["apps__website>runtime>picomatch"]), now),
    ).toThrow(/dependency path/);
  });

  it("accepts only the patched glob 7 paths with the reviewed absolute-ignore behavior", () => {
    const report = globReport();
    const accepted = assessAudit(report, now);
    expect(accepted).toHaveLength(GLOB_ALLOWED_PATHS.length);
    expect(accepted.every(item => item.module === "glob" && item.version === GLOB_VERSION)).toBe(true);
    expect(() => assessAudit(globReport(GLOB_ALLOWED_PATHS.slice(1)), now)).toThrow(/paths changed/);
    expect(() => assessAudit(globReport(["apps__desktop>unknown>glob", ...GLOB_ALLOWED_PATHS.slice(1)]), now)).toThrow(/dependency path/);
    const changedVersion = globReport();
    changedVersion.advisories["1251594"].findings[0].version = "14.0.5";
    expect(() => assessAudit(changedVersion, now)).toThrow(/version or audit dependency flags/);
    const changedSeverity = globReport();
    changedSeverity.advisories["1251594"].severity = "high";
    expect(() => assessAudit(changedSeverity, now)).toThrow(/Unapproved audit finding/);
  });

  it("fails closed on audit transport, malformed JSON and exit inconsistencies", () => {
    expect(
      parseAuditResult({ status: 1, stdout: JSON.stringify(picomatchReport()) }),
    ).toEqual(picomatchReport());
    expect(() =>
      parseAuditResult({ status: null, error: new Error("offline") }),
    ).toThrow(/offline/);
    expect(() =>
      parseAuditResult({ status: 1, stdout: "not json", stderr: "registry error" }),
    ).toThrow(/registry error/);
    expect(() =>
      parseAuditResult({ status: 0, stdout: JSON.stringify(picomatchReport()) }),
    ).toThrow(/inconsistent/);
    expect(() =>
      parseAuditResult({ status: 1, stdout: JSON.stringify(emptyReport()) }),
    ).toThrow(/inconsistent/);
  });

  it("removes inherited audit ignore, severity and config overrides", () => {
    const isolated = auditEnvironment(
      {
        PATH: "/bin",
        npm_config_ignore: "GHSA-unexpected",
        npm_config_audit_level: "critical",
        PNPM_AUDIT_CONFIG: "ignore",
        NODE_OPTIONS: "--require evil",
        HOME: "/untrusted",
        HTTP_PROXY: "http://proxy.invalid:8099",
        https_proxy: "http://proxy.invalid:8099",
        NO_PROXY: "localhost,127.0.0.1",
        NODE_EXTRA_CA_CERTS: "/trusted/ca.pem",
        npm_config_registry: "https://untrusted-registry.invalid",
      },
      "/private/temporary",
      "/trusted/corepack",
    );
    expect(isolated).toEqual({
      PATH: "/bin",
      HOME: "/private/temporary",
      XDG_CONFIG_HOME: "/private/temporary",
      NPM_CONFIG_USERCONFIG: "/dev/null",
      NPM_CONFIG_GLOBALCONFIG: "/dev/null",
      COREPACK_HOME: "/trusted/corepack",
      COREPACK_ENABLE_NETWORK: "0",
      HTTP_PROXY: "http://proxy.invalid:8099",
      https_proxy: "http://proxy.invalid:8099",
      NO_PROXY: "localhost,127.0.0.1",
      NODE_EXTRA_CA_CERTS: "/trusted/ca.pem",
    });
    expect(() => auditEnvironment({}, "/private/temporary", "/trusted/corepack")).toThrow();
  });

  it("requires exact safe overrides, locked packages, and retained legacy patches", () => {
    expect(() => verifyManifest(...manifest())).not.toThrow();
    for (const mutate of [
      ([workspace]) => {
        workspace.overrides["brace-expansion"] = "5.0.11";
      },
      ([workspace]) => {
        delete workspace.overrides["cross-spawn"];
      },
      ([workspace]) => {
        workspace.overrides["minimatch@10.2.5"] = "10.2.5";
      },
      ([workspace]) => {
        workspace.overrides["minimatch@>=7"] = MINIMATCH_SAFE_VERSION;
      },
      ([workspace]) => {
        workspace.overrides.minimatch = MINIMATCH_SAFE_VERSION;
      },
      ([workspace]) => {
        delete workspace.patchedDependencies[`node-gyp@${NODE_GYP_VERSION}`];
      },
      ([workspace]) => {
        delete workspace.patchedDependencies["minimatch@3.1.5"];
      },
      ([workspace]) => {
        delete workspace.patchedDependencies[`glob@${GLOB_VERSION}`];
      },
      ([, lock]) => {
        lock.patchedDependencies["minimatch@5.1.9"] = "bad";
      },
      ([, lock]) => {
        lock.patchedDependencies[`glob@${GLOB_VERSION}`] = "bad";
      },
      ([, lock]) => {
        lock.snapshots["minimatch@10.2.5"] = {};
      },
      ([, lock]) => {
        delete lock.packages[`tar@${TAR_SAFE_VERSION}`];
      },
      ([, lock]) => {
        lock.patchedDependencies[`node-gyp@${NODE_GYP_VERSION}`] = "bad";
      },
      ([, lock]) => {
        lock.snapshots["minimatch@3.1.5"] = {};
      },
      ([, lock]) => {
        delete lock.snapshots[`glob@${GLOB_VERSION}(patch_hash=${GLOB_PATCH})`];
      },
      ([, , hashes]) => {
        hashes.picomatch = "bad";
      },
      ([, , hashes]) => {
        hashes.glob = "bad";
      },
      ]) {
      const args = manifest();
      mutate(args);
      expect(() => verifyManifest(...args)).toThrow();
      }
    expect(Object.keys(ALLOWED_PATHS).length).toBeGreaterThan(0);
  });

  it("rejects changed installed legacy minimatch or brace source", () => {
    for (const version of Object.keys(PATCHES)) {
      expect(() =>
        verifySourceHashes(version, { ...SOURCES[version] }, { ...BRACE }, "5.0.12"),
      ).not.toThrow();
      expect(() =>
        verifySourceHashes(
          version,
          { ...SOURCES[version], "minimatch.js": "bad" },
          { ...BRACE },
          "5.0.12",
        ),
      ).toThrow(/minimatch/);
      expect(() =>
        verifySourceHashes(version, { ...SOURCES[version] }, { ...BRACE }, "5.0.11"),
      ).toThrow(/brace/);
    }
    expect(() => verifySourceHashes(MINIMATCH_SAFE_VERSION, {}, { ...BRACE }, "5.0.12")).toThrow(/minimatch/);
  });

  it("requires the exact installed node-gyp tar 8 compatibility source", () => {
    expect(() => verifyNodeGypSourceHash(NODE_GYP_SOURCE)).not.toThrow();
    expect(() => verifyNodeGypSourceHash("changed source")).toThrow(/node-gyp source/);
  });

  it("requires the exact reviewed glob source hash", () => {
    expect(() => verifyGlobCommonSourceHash(GLOB_COMMON_SOURCE)).not.toThrow();
    expect(() => verifyGlobCommonSourceHash("changed source")).toThrow(/glob source/);
  });

  it("rejects entrypoint redirection in each retained legacy minimatch manifest", () => {
    const desktop = createRequire(resolve("apps/desktop/package.json"));
    const dependency = (parent, name) => createRequire(parent.resolve(`${name}/package.json`));
    const builder = dependency(dependency(desktop, "electron-builder"), "app-builder-lib");
    const asar = dependency(builder, "@electron/asar");
    const consumers = {
      "3.1.5": dependency(asar, "glob"),
      "5.1.9": dependency(dependency(dependency(builder, "ejs"), "jake"), "filelist"),
    };
    for (const [version, consumer] of Object.entries(consumers)) {
      const bytes = readFileSync(consumer.resolve("minimatch/package.json"));
      const digest = (value) => createHash("sha256").update(value).digest("hex");
      expect(digest(bytes)).toBe(SOURCES[version]["package.json"]);
      const changed = bytes.toString("utf8").replace(
        '"main": "minimatch.js"',
        '"main": "redirect.cjs"',
      );
      expect(changed).not.toBe(bytes.toString("utf8"));
      const hashes = { ...SOURCES[version], "package.json": digest(changed) };
      expect(JSON.parse(changed).version).toBe(version);
      expect(() => verifySourceHashes(version, hashes, { ...BRACE }, "5.0.12")).toThrow(
        /minimatch/,
      );
    }
  });
});
