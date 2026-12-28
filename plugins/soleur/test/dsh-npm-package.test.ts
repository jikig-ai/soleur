import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import {
  chmodSync,
  cpSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  realpathSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { DSH_PRIVACY_WARNING, loadCanonicalAuthority, resolvePluginRoot } from "../dsh/plugin.ts";
import { verifyDshAdapter } from "../scripts/dsh-check.ts";
import {
  buildMarketIndex,
  runMarketIndexFromNpm,
  validateMarketIndex,
} from "../scripts/dsh-market-index.ts";
import {
  MAX_PACKUMENT_BYTES,
  STABLE_RELEASE_RE,
  evaluateUpstreamVersion,
  fetchUpstreamDshVersion,
  runLiveGate,
  sanitizeLogValue,
  type FetchLike,
  type FetchResponseLike,
} from "../scripts/dsh-release-gate.ts";
import {
  DSH_PAYLOAD_DIRS,
  DSH_PAYLOAD_FILES,
  cleanPackage,
  packageProblems,
  writePackage,
} from "../scripts/sync-dsh-package.ts";

const REPO_ROOT = resolve(dirname(import.meta.filename), "..", "..", "..");
const PLUGIN_ROOT = join(REPO_ROOT, "plugins", "soleur");

function makeJsonResponse(status: number, body: string, headers?: Record<string, string>): FetchResponseLike {
  const lowerHeaders = new Map<string, string>();
  for (const [k, v] of Object.entries(headers ?? {})) {
    lowerHeaders.set(k.toLowerCase(), v);
  }
  return {
    status,
    headers: {
      get(name: string): string | null {
        return lowerHeaders.get(name.toLowerCase()) ?? null;
      },
    },
    async text(): Promise<string> {
      return body;
    },
    body: {
      async cancel(): Promise<void> {
        return undefined;
      },
    },
  };
}

describe("Guard 1 — Upstream @deepseek-ai/dsh >= 1.0.0 release gate (dsh-release-gate.ts)", () => {
  test("T1: holds on < 1.0.0 and prerelease/build-metadata versions; unlocks only on stable >= 1.0.0", () => {
    for (const ver of ["0.4.0-rc.1", "0.9.9", "0.0.1", "1.0.0-rc.1", "1.0.0-alpha.3", "1.0.0+build.1", "2.0.0-beta.1"]) {
      const res = evaluateUpstreamVersion(ver);
      expect(res.kind, `expected hold-pre-1.0 for ${ver}`).toBe("hold-pre-1.0");
      expect(STABLE_RELEASE_RE.test(ver)).toBe(false);
    }

    for (const ver of ["1.0.0", "1.2.3", "2.4.1", "10.0.0"]) {
      const res = evaluateUpstreamVersion(ver);
      expect(res.kind, `expected ready for ${ver}`).toBe("ready");
      if (res.kind === "ready") expect(res.version).toBe(ver);
      expect(STABLE_RELEASE_RE.test(ver)).toBe(true);
    }

    for (const bad of ["", "latest", "v1.0.0", "1.0", "01.0.0", "1.0.0\nready=true", "1.0.0::error::x", "1".repeat(129), null, 123]) {
      const res = evaluateUpstreamVersion(bad);
      expect(res.kind, `expected invalid for ${String(bad)}`).toBe("invalid");
    }
  });

  test("T1/T2: minified packument reads dist-tags.latest only and handles retry exhaustion, redirects, >16MiB, and $GITHUB_OUTPUT safely", async () => {
    // Minified single-line JSON with latest=1.0.0-alpha.2 and stable=1.0.0 -> must read latest only (hold-pre-1.0)
    const minifiedHold = JSON.stringify({
      name: "@deepseek-ai/dsh",
      "dist-tags": { latest: "1.0.0-alpha.2", stable: "1.0.0" },
    });
    const holdTmp = mkdtempSync(join(tmpdir(), "dsh-gate-hold-"));
    try {
      const ghOut = join(holdTmp, "github-output.txt");
      writeFileSync(ghOut, "prior_key=keep_me\n");

      const holdRes = await runLiveGate({
        fetchImpl: async (_url, init) => {
          expect(init?.redirect).toBe("error");
          expect(init?.headers?.["Accept"]).toBe("application/json");
          expect(init?.headers?.["Cache-Control"]).toBe("no-cache");
          return makeJsonResponse(200, minifiedHold);
        },
        retryDelayMs: 0,
        githubOutputPath: ghOut,
      });
      expect(holdRes.exitCode).toBe(0);
      expect(holdRes.status).toBe("hold-pre-1.0");
      expect(holdRes.stdoutLine).toContain("DSH_NPM_PUBLISH_GATE=hold-pre-1.0");
      const outContent = readFileSync(ghOut, "utf8");
      expect(outContent).toContain("prior_key=keep_me\n");
      expect(outContent).toContain("ready=false\n");
      expect(outContent).not.toContain("ready=true");
    } finally {
      rmSync(holdTmp, { recursive: true, force: true });
    }

    // Must-PASS non-canonical: valid minified packument with latest=2.1.0 -> ready=true
    const readyTmp = mkdtempSync(join(tmpdir(), "dsh-gate-ready-"));
    try {
      const ghOut = join(readyTmp, "github-output.txt");
      writeFileSync(ghOut, "existing=1\n");
      const readyRes = await runLiveGate({
        fetchImpl: async () => makeJsonResponse(200, JSON.stringify({ "dist-tags": { latest: "2.1.0" } })),
        retryDelayMs: 0,
        githubOutputPath: ghOut,
      });
      expect(readyRes.exitCode).toBe(0);
      expect(readyRes.status).toBe("ready");
      expect(readyRes.stdoutLine).toBe("DSH_NPM_PUBLISH_GATE=ready upstream=@deepseek-ai/dsh@2.1.0 required=>=1.0.0-stable");
      const outContent = readFileSync(ghOut, "utf8");
      expect(outContent).toContain("existing=1\n");
      expect(outContent).toContain("ready=true\n");
      expect(outContent).toContain("upstream_version=2.1.0\n");
    } finally {
      rmSync(readyTmp, { recursive: true, force: true });
    }

    // HTTP 503 retry exhaustion -> 3 attempts, fail closed (exit 1, ready=false, DSH_NPM_PUBLISH_GATE=error)
    const errTmp = mkdtempSync(join(tmpdir(), "dsh-gate-err-"));
    try {
      const ghOut = join(errTmp, "github-output.txt");
      let attempts = 0;
      let cancelCount = 0;
      const failFetch: FetchLike = async () => {
        attempts += 1;
        return {
          status: 503,
          async text() {
            return "upstream error";
          },
          body: {
            async cancel() {
              cancelCount += 1;
            },
          },
        };
      };
      const errRes = await runLiveGate({
        fetchImpl: failFetch,
        maxAttempts: 3,
        retryDelayMs: 0,
        githubOutputPath: ghOut,
        githubActions: true,
      });
      expect(attempts).toBe(3);
      expect(cancelCount).toBe(3);
      expect(errRes.exitCode).toBe(1);
      expect(errRes.status).toBe("error");
      expect(errRes.stdoutLine).toMatch(/^DSH_NPM_PUBLISH_GATE=error reason=/);
      expect(errRes.annotation).toContain("::error title=DSH release gate::DSH_NPM_PUBLISH_GATE=error");
      expect(readFileSync(ghOut, "utf8")).toBe("ready=false\n");
    } finally {
      rmSync(errTmp, { recursive: true, force: true });
    }

    // Redirect rejection -> fail closed
    const redirectRes = await fetchUpstreamDshVersion({
      fetchImpl: async () => {
        throw new TypeError("redirect mode is set to error");
      },
      maxAttempts: 1,
      retryDelayMs: 0,
    });
    expect(redirectRes.kind).toBe("error");

    // > MAX_PACKUMENT_BYTES Content-Length cap -> fail closed without reading body
    const oversizeRes = await fetchUpstreamDshVersion({
      fetchImpl: async () =>
        makeJsonResponse(200, "{}", { "content-length": String(MAX_PACKUMENT_BYTES + 1) }),
      maxAttempts: 1,
      retryDelayMs: 0,
    });
    expect(oversizeRes.kind).toBe("error");

    // Malformed / invalid version -> maps to DSH_NPM_PUBLISH_GATE=error
    const badVerRes = await runLiveGate({
      fetchImpl: async () => makeJsonResponse(200, JSON.stringify({ "dist-tags": { latest: "v1.0.0\n::error::inject" } })),
      retryDelayMs: 0,
    });
    expect(badVerRes.exitCode).toBe(1);
    expect(badVerRes.status).toBe("error");
    expect(badVerRes.stdoutLine).toMatch(/^DSH_NPM_PUBLISH_GATE=error reason=/);
    expect(badVerRes.stdoutLine).not.toContain("\n");
    expect(badVerRes.stdoutLine).not.toContain("::");

    // Symlinked $GITHUB_OUTPUT is refused (O_NOFOLLOW)
    const symTmp = mkdtempSync(join(tmpdir(), "dsh-gate-sym-"));
    try {
      const realTarget = join(symTmp, "real.txt");
      const symOut = join(symTmp, "link.txt");
      writeFileSync(realTarget, "untouched\n");
      symlinkSync(realTarget, symOut);
      const symRes = await runLiveGate({
        fetchImpl: async () => makeJsonResponse(200, JSON.stringify({ "dist-tags": { latest: "0.4.0-rc.1" } })),
        retryDelayMs: 0,
        githubOutputPath: symOut,
      });
      expect(symRes.exitCode).toBe(1);
      expect(readFileSync(realTarget, "utf8")).toBe("untouched\n");
    } finally {
      rmSync(symTmp, { recursive: true, force: true });
    }
  });

  test("T8: offline CLI --check-version probe prints DSH_NPM_PUBLISH_GATE=hold-pre-1.0 and rejects invalid", () => {
    const cli = join(PLUGIN_ROOT, "scripts", "dsh-release-gate.ts");
    const holdRun = spawnSync("node", [cli, "--check-version", "0.4.0-rc.1"], { encoding: "utf8" });
    expect(holdRun.status).toBe(0);
    expect(holdRun.stdout.trim()).toContain("DSH_NPM_PUBLISH_GATE=hold-pre-1.0");

    const readyRun = spawnSync("node", [cli, "--check-version", "1.0.0"], { encoding: "utf8" });
    expect(readyRun.status).toBe(0);
    expect(readyRun.stdout.trim()).toContain("DSH_NPM_PUBLISH_GATE=ready");

    const badRun = spawnSync("node", [cli, "--check-version", "not-a-semver"], { encoding: "utf8" });
    expect(badRun.status).toBe(1);
    expect(badRun.stdout.trim()).toMatch(/^DSH_NPM_PUBLISH_GATE=error reason=/);

    // Log sanitization strips control chars, Unicode separators, and workflow :: commands
    const clean = sanitizeLogValue("bad\n\r\u2028\u2029::error::boom");
    expect(clean).not.toContain("\n");
    expect(clean).not.toContain("\r");
    expect(clean).not.toContain("\u2028");
    expect(clean).not.toContain("\u2029");
    expect(clean).not.toContain("::");
  });
});

describe("Guard 3 — Self-contained @soleur/dsh dist/ tarball staging (sync-dsh-package.ts)", () => {
  let tempRoot = "";
  let tempDist = "";

  beforeAll(() => {
    tempRoot = mkdtempSync(join(tmpdir(), "soleur-dsh-dist-"));
    tempDist = join(tempRoot, "dist");
    expect(writePackage(REPO_ROOT, tempDist)).toEqual([]);
  });

  afterAll(() => {
    if (tempRoot !== "") rmSync(tempRoot, { recursive: true, force: true });
  });

  test("T3: staged dist/ matches canonical payload, preserves +x/0644, carries LICENSE/NOTICE/licenses, resolves pnpm symlinks, and passes npm pack --dry-run", () => {
    expect(packageProblems(REPO_ROOT, tempDist)).toEqual([]);
    for (const dir of DSH_PAYLOAD_DIRS) {
      expect(existsSync(join(tempDist, dir)), `missing dir ${dir}`).toBe(true);
    }
    for (const file of DSH_PAYLOAD_FILES) {
      expect(existsSync(join(tempDist, file)), `missing file ${file}`).toBe(true);
    }

    // Staged index.ts has zero ../../ escapes and imports ./dsh/cordis-host.ts
    const stagedIndex = readFileSync(join(tempDist, "index.ts"), "utf8");
    expect(stagedIndex).toContain("./dsh/cordis-host.ts");
    expect(stagedIndex).not.toContain("../../");

    // Staged package.json omits private, sets engines.dsh >= 1.0.0, zero deps, zero lifecycle hooks
    const stagedPkg = JSON.parse(readFileSync(join(tempDist, "package.json"), "utf8")) as Record<string, unknown>;
    expect(stagedPkg["name"]).toBe("@soleur/dsh");
    expect("private" in stagedPkg).toBe(false);
    expect(stagedPkg["license"]).toBe("BUSL-1.1");
    expect(stagedPkg["author"]).toBe("Jikigai");
    expect((stagedPkg["engines"] as Record<string, unknown>)["dsh"]).toBe(">=1.0.0");
    expect(stagedPkg["dependencies"]).toBeUndefined();
    expect(stagedPkg["scripts"]).toBeUndefined();

    // Executable bit preserved on hooks/scripts; non-executable files stay 0644
    const hookMode = statSync(join(tempDist, "hooks", "destructive-command-guard.sh")).mode & 0o777;
    expect(hookMode & 0o111).toBeGreaterThan(0);
    const readmeMode = statSync(join(tempDist, "README.md")).mode & 0o777;
    expect(readmeMode & 0o111).toBe(0);

    // Privacy warning intact inside staged dsh/plugin.ts
    expect(readFileSync(join(tempDist, "dsh", "plugin.ts"), "utf8")).toContain("DSH_PRIVACY_WARNING");
    expect(DSH_PRIVACY_WARNING).toContain("Developer Preview");

    // resolvePluginRoot + loadCanonicalAuthority work directly and through pnpm symlink mount
    expect(resolvePluginRoot({}, join(tempDist, "dsh"))).toBe(realpathSync(tempDist));
    expect(loadCanonicalAuthority(tempDist).ok).toBe(true);

    const pnpmRoot = mkdtempSync(join(tmpdir(), "soleur-dsh-pnpm-"));
    try {
      const storePkg = join(pnpmRoot, "node_modules", ".pnpm", "@soleur+dsh@3.480.0", "node_modules", "@soleur", "dsh");
      mkdirSync(dirname(storePkg), { recursive: true });
      cpSync(tempDist, storePkg, { recursive: true });
      const linkedPkg = join(pnpmRoot, "node_modules", "@soleur", "dsh");
      mkdirSync(dirname(linkedPkg), { recursive: true });
      symlinkSync(storePkg, linkedPkg);

      expect(resolvePluginRoot({}, join(linkedPkg, "dsh"))).toBe(realpathSync(storePkg));
      expect(loadCanonicalAuthority(linkedPkg).ok).toBe(true);

      // Symlinked .claude-plugin/plugin.json inside staged package fails closed
      const tampered = join(pnpmRoot, "tampered");
      cpSync(tempDist, tampered, { recursive: true });
      const decoy = join(pnpmRoot, "decoy-plugin.json");
      writeFileSync(decoy, JSON.stringify({ name: "soleur" }));
      rmSync(join(tampered, ".claude-plugin", "plugin.json"));
      symlinkSync(decoy, join(tampered, ".claude-plugin", "plugin.json"));
      expect(loadCanonicalAuthority(tampered).ok).toBe(false);
    } finally {
      rmSync(pnpmRoot, { recursive: true, force: true });
    }

    // npm pack --dry-run --json works even under a parent .gitignore ignoring dist/
    const packParent = mkdtempSync(join(tmpdir(), "soleur-dsh-pack-"));
    try {
      writeFileSync(join(packParent, ".gitignore"), "dist/\n");
      const packDist = join(packParent, "dist");
      expect(writePackage(REPO_ROOT, packDist)).toEqual([]);
      const npmCache = join(packParent, "npm-cache");
      const pack = spawnSync("npm", ["pack", "--dry-run", "--json", "--loglevel=error"], {
        cwd: packDist,
        encoding: "utf8",
        env: {
          ...process.env,
          npm_config_cache: npmCache,
          npm_config_update_notifier: "false",
        },
      });
      expect(pack.status, `npm pack stderr: ${pack.stderr}`).toBe(0);
      const parsed = JSON.parse(pack.stdout) as Array<{ files?: Array<{ path: string }> }>;
      const packedPaths = new Set((parsed[0]?.files ?? []).map((f) => f.path));
      for (const required of [
        "index.ts",
        "cordis.patch.yml",
        "dsh/cordis-host.ts",
        "dsh/plugin.ts",
        "dsh/INSTRUCTIONS.md",
        ".claude-plugin/plugin.json",
        ".claude-plugin/agents.manifest.json",
        "LICENSE",
        "NOTICE",
        "licenses/Apache-2.0.txt",
        "licenses/MPL-2.0.txt",
        "hooks/destructive-command-guard.sh",
        "providers.lock.json",
      ]) {
        expect(packedPaths.has(required), `missing packed path ${required}`).toBe(true);
      }
    } finally {
      rmSync(packParent, { recursive: true, force: true });
    }
  }, 30_000);

  test("T4: mutations on staged dist/ (missing LICENSE, mode drift, stray .npmrc, ../../ escape, private:true, symlink) fail packageProblems", () => {
    const mutRoot = mkdtempSync(join(tmpdir(), "soleur-dsh-mut-"));
    try {
      const mutDist = join(mutRoot, "dist");
      expect(writePackage(REPO_ROOT, mutDist)).toEqual([]);

      // 1. Delete LICENSE -> MISSING
      rmSync(join(mutDist, "LICENSE"));
      expect(packageProblems(REPO_ROOT, mutDist).some((p) => p.includes("LICENSE"))).toBe(true);
      expect(writePackage(REPO_ROOT, mutDist)).toEqual([]);

      // 2. Strip +x from hook -> DRIFT
      chmodSync(join(mutDist, "hooks", "destructive-command-guard.sh"), 0o644);
      expect(packageProblems(REPO_ROOT, mutDist).some((p) => p.includes("destructive-command-guard.sh"))).toBe(true);
      expect(writePackage(REPO_ROOT, mutDist)).toEqual([]);

      // 3. Unexpected +x on non-executable README.md -> DRIFT (bidirectional mode check)
      chmodSync(join(mutDist, "README.md"), 0o755);
      expect(packageProblems(REPO_ROOT, mutDist).some((p) => p.includes("README.md"))).toBe(true);
      expect(writePackage(REPO_ROOT, mutDist)).toEqual([]);

      // 4. Stray root .npmrc and extra file in hooks/ -> EXTRA
      writeFileSync(join(mutDist, ".npmrc"), "//registry.npmjs.org/:_authToken=secret\n");
      writeFileSync(join(mutDist, "hooks", "stray.sh"), "#!/usr/bin/env bash\n");
      const extraProblems = packageProblems(REPO_ROOT, mutDist);
      expect(extraProblems.some((p) => p.includes("EXTRA: .npmrc"))).toBe(true);
      expect(extraProblems.some((p) => p.includes("EXTRA: hooks/stray.sh"))).toBe(true);
      expect(writePackage(REPO_ROOT, mutDist)).toEqual([]);
      expect(existsSync(join(mutDist, ".npmrc"))).toBe(false);

      // 5. Rewrite index.ts with ../../ escape -> DRIFT
      writeFileSync(join(mutDist, "index.ts"), 'export * from "../../plugins/soleur/dsh/cordis-host.ts";\n');
      expect(packageProblems(REPO_ROOT, mutDist).some((p) => p.includes("index.ts"))).toBe(true);
      expect(writePackage(REPO_ROOT, mutDist)).toEqual([]);

      // 6. Add private: true to staged package.json -> DRIFT
      const pkg = JSON.parse(readFileSync(join(mutDist, "package.json"), "utf8")) as Record<string, unknown>;
      pkg["private"] = true;
      writeFileSync(join(mutDist, "package.json"), JSON.stringify(pkg, null, 2));
      expect(packageProblems(REPO_ROOT, mutDist).some((p) => p.includes("package.json"))).toBe(true);
      expect(writePackage(REPO_ROOT, mutDist)).toEqual([]);

      // 7. Symlink inside dist/ -> detected
      const outside = join(mutRoot, "outside.txt");
      writeFileSync(outside, "nope");
      rmSync(join(mutDist, "NOTICE"));
      symlinkSync(outside, join(mutDist, "NOTICE"));
      expect(packageProblems(REPO_ROOT, mutDist).some((p) => p.includes("NOTICE"))).toBe(true);

      // 8. cleanPackage removes dist/ cleanly
      cleanPackage(REPO_ROOT, mutDist);
      expect(existsSync(mutDist)).toBe(false);
    } finally {
      rmSync(mutRoot, { recursive: true, force: true });
    }
  }, 30_000);
});

describe("Guard 4 — DSH Format 1 plugin-market index (dsh-market-index.ts)", () => {
  test("T5: HTTP 404 and prerelease-only skip with zero dir/file; HTTP 503 fails closed after 3 retries; valid packument writes verified Format 1 JSON", async () => {
    const tmp = mkdtempSync(join(tmpdir(), "dsh-market-test-"));
    try {
      // 1. HTTP 404 -> skipped-unpublished, parent dir NOT created
      const out404 = join(tmp, "case404", "dsh", "index.json");
      const res404 = await runMarketIndexFromNpm({
        outPath: out404,
        fetchImpl: async () => makeJsonResponse(404, '{"error":"Not found"}'),
        retryDelayMs: 0,
      });
      expect(res404.exitCode).toBe(0);
      expect(res404.status).toBe("skipped-unpublished");
      expect(res404.stdoutLine).toBe("DSH_MARKET_INDEX=skipped-unpublished");
      expect(existsSync(dirname(out404))).toBe(false);

      // 2. HTTP 200 with only 0.0.0-bootstrap -> skipped-no-eligible-versions, no file written
      const outBoot = join(tmp, "caseboot", "dsh", "index.json");
      const bootPackument = JSON.stringify({
        name: "@soleur/dsh",
        versions: {
          "0.0.0-bootstrap": {
            version: "0.0.0-bootstrap",
            dsh: { manifestVersion: 1, bundle: { patch: "./cordis.patch.yml" } },
          },
        },
        time: { "0.0.0-bootstrap": "2026-12-28T00:00:00.000Z" },
      });
      const resBoot = await runMarketIndexFromNpm({
        outPath: outBoot,
        fetchImpl: async () => makeJsonResponse(200, bootPackument),
        retryDelayMs: 0,
      });
      expect(resBoot.exitCode).toBe(0);
      expect(resBoot.status).toBe("skipped-no-eligible-versions");
      expect(resBoot.stdoutLine).toBe("DSH_MARKET_INDEX=skipped-no-eligible-versions");
      expect(existsSync(dirname(outBoot))).toBe(false);

      // 3. HTTP 503 across 3 retries -> fail closed (exit 1, zero dir/tmp residue)
      const out503 = join(tmp, "case503", "dsh", "index.json");
      let attempts = 0;
      const res503 = await runMarketIndexFromNpm({
        outPath: out503,
        fetchImpl: async () => {
          attempts += 1;
          return makeJsonResponse(503, "Service Unavailable");
        },
        maxAttempts: 3,
        retryDelayMs: 0,
        githubActions: true,
      });
      expect(attempts).toBe(3);
      expect(res503.exitCode).toBe(1);
      expect(res503.status).toBe("error");
      expect(res503.stdoutLine).toMatch(/^DSH_MARKET_INDEX=error reason=/);
      expect(existsSync(out503)).toBe(false);

      // 4. Valid minified multi-version packument (2 stable + 1 deprecated + 1 prerelease) -> writes 2 descending versions
      const outOk = join(tmp, "caseok", "dsh", "index.json");
      const summaryPath = join(tmp, "summary.md");
      const validPackument = JSON.stringify({
        name: "@soleur/dsh",
        versions: {
          "0.0.0-bootstrap": {
            version: "0.0.0-bootstrap",
            dsh: { manifestVersion: 1, bundle: { patch: "./cordis.patch.yml" } },
          },
          "3.480.0": {
            version: "3.480.0",
            engines: { dsh: ">=1.0.0" },
            dsh: { manifestVersion: 1, bundle: { patch: "./cordis.patch.yml" } },
          },
          "3.481.0": {
            version: "3.481.0",
            engines: { dsh: ">=1.0.0" },
            dsh: { manifestVersion: 1, bundle: { patch: "./cordis.patch.yml" } },
          },
          "3.479.0": {
            version: "3.479.0",
            deprecated: "superseded",
            engines: { dsh: ">=1.0.0" },
            dsh: { manifestVersion: 1, bundle: { patch: "./cordis.patch.yml" } },
          },
        },
        time: {
          "0.0.0-bootstrap": "2026-12-28T00:00:00.000Z",
          "3.479.0": "2026-12-28T01:00:00.000Z",
          "3.480.0": "2026-12-28T02:00:00.000Z",
          "3.481.0": "2026-12-28T03:00:00.000Z",
        },
      });
      const resOk = await runMarketIndexFromNpm({
        outPath: outOk,
        stepSummaryPath: summaryPath,
        fetchImpl: async (_url, init) => {
          expect(init?.headers?.["Accept"]).toBe("application/json");
          expect(init?.headers?.["Cache-Control"]).toBe("no-cache");
          expect(init?.redirect).toBe("error");
          return makeJsonResponse(200, validPackument);
        },
        retryDelayMs: 0,
      });
      expect(resOk.exitCode).toBe(0);
      expect(resOk.status).toBe("written");
      expect(resOk.stdoutLine).toBe("DSH_MARKET_INDEX=written versions=2");
      expect(lstatSync(outOk).isFile()).toBe(true);
      expect(statSync(outOk).mode & 0o777).toBe(0o644);
      const written = JSON.parse(readFileSync(outOk, "utf8")) as unknown;
      const validated = validateMarketIndex(written);
      expect(validated.ok).toBe(true);
      if (validated.ok) {
        expect(validated.index.format).toBe(1);
        expect(validated.index.plugins[0]?.versions.map((v) => v.version)).toEqual(["3.481.0", "3.480.0"]);
        expect(validated.index.plugins[0]?.versions[0]?.publishTimestamp).toBe(
          Math.floor(Date.parse("2026-12-28T03:00:00.000Z") / 1000),
        );
      }
      expect(readFileSync(summaryPath, "utf8")).toContain("DSH_MARKET_INDEX=written versions=2");

      // 5. Missing time[v] fails closed
      const outNoTime = join(tmp, "casenotime", "dsh", "index.json");
      const missingTimePackument = JSON.stringify({
        name: "@soleur/dsh",
        versions: {
          "3.480.0": {
            version: "3.480.0",
            dsh: { manifestVersion: 1, bundle: { patch: "./cordis.patch.yml" } },
          },
        },
        time: {},
      });
      const resNoTime = await runMarketIndexFromNpm({
        outPath: outNoTime,
        fetchImpl: async () => makeJsonResponse(200, missingTimePackument),
        retryDelayMs: 0,
      });
      expect(resNoTime.exitCode).toBe(1);
      expect(resNoTime.status).toBe("error");
      expect(existsSync(outNoTime)).toBe(false);
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("T5: validateMarketIndex rejects format != 1, empty versions, float/ms publishTimestamp, duplicate/prerelease version, invalid engines.dsh", () => {
    const good = buildMarketIndex(
      {
        name: "@soleur/dsh",
        title: "Soleur for DSH",
        description: "Soleur AI engineering workflows and safety guards for DSH (compatible with DeepSeek Harness).",
        author: "Jikigai",
        homepage: "https://soleur.ai",
        repository: { url: "https://github.com/jikig-ai/soleur", directory: "packages/dsh-plugin" },
      },
      [
        {
          version: "3.480.0",
          publishTimestamp: 1798416000,
          source: { type: "npm" },
          engines: { dsh: ">=1.0.0" },
        },
      ],
    );
    expect(validateMarketIndex(good).ok).toBe(true);

    // format: 2
    expect(validateMarketIndex({ ...good, format: 2 }).ok).toBe(false);
    // empty versions
    expect(
      validateMarketIndex({
        ...good,
        plugins: [{ ...good.plugins[0], versions: [] }],
      }).ok,
    ).toBe(false);
    // millisecond epoch timestamp
    expect(
      validateMarketIndex({
        ...good,
        plugins: [{ ...good.plugins[0], versions: [{ ...good.plugins[0]!.versions[0]!, publishTimestamp: 1798416000123 }] }],
      }).ok,
    ).toBe(false);
    // float timestamp
    expect(
      validateMarketIndex({
        ...good,
        plugins: [{ ...good.plugins[0], versions: [{ ...good.plugins[0]!.versions[0]!, publishTimestamp: 1798416000.5 }] }],
      }).ok,
    ).toBe(false);
    // duplicate version after valid first entry
    expect(
      validateMarketIndex({
        ...good,
        plugins: [
          {
            ...good.plugins[0],
            versions: [good.plugins[0]!.versions[0]!, { ...good.plugins[0]!.versions[0]! }],
          },
        ],
      }).ok,
    ).toBe(false);
    // prerelease version after valid first entry
    expect(
      validateMarketIndex({
        ...good,
        plugins: [
          {
            ...good.plugins[0],
            versions: [
              good.plugins[0]!.versions[0]!,
              { ...good.plugins[0]!.versions[0]!, version: "3.481.0-rc.1" },
            ],
          },
        ],
      }).ok,
    ).toBe(false);
    // invalid engines.dsh with control char
    expect(
      validateMarketIndex({
        ...good,
        plugins: [
          {
            ...good.plugins[0],
            versions: [{ ...good.plugins[0]!.versions[0]!, engines: { dsh: ">=1.0.0\nrm -rf /" } }],
          },
        ],
      }).ok,
    ).toBe(false);
  });
});

describe("Guard 4 / Check 4 — Committed packages/dsh-plugin/package.json metadata (dsh-check.ts)", () => {
  test("T7: verifyDshAdapter enforces publishConfig, repository, author, private:true, and trademark-safe name/keywords", () => {
    const tmp = mkdtempSync(join(tmpdir(), "dsh-check-meta-"));
    try {
      mkdirSync(join(tmp, "plugins/soleur"), { recursive: true });
      mkdirSync(join(tmp, "packages/dsh-plugin"), { recursive: true });
      mkdirSync(join(tmp, ".claude/hooks"), { recursive: true });
      for (const dir of ["dsh", "hooks", ".claude-plugin", "scripts"]) {
        cpSync(join(PLUGIN_ROOT, dir), join(tmp, "plugins/soleur", dir), { recursive: true });
      }
      cpSync(join(REPO_ROOT, "packages/dsh-plugin/package.json"), join(tmp, "packages/dsh-plugin/package.json"));
      cpSync(join(REPO_ROOT, ".claude/hooks/dsh-dispositions.tsv"), join(tmp, ".claude/hooks/dsh-dispositions.tsv"));

      const pkgPath = join(tmp, "packages/dsh-plugin/package.json");
      const baseRaw = readFileSync(pkgPath, "utf8");
      expect(verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") }).status).toBe("OK");

      // Missing publishConfig.access -> FAIL
      const noPub = JSON.parse(baseRaw) as Record<string, unknown>;
      delete noPub["publishConfig"];
      writeFileSync(pkgPath, JSON.stringify(noPub, null, 2));
      expect(verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") }).status).toBe("FAIL");

      // Wrong repository.url -> FAIL
      const badRepo = JSON.parse(baseRaw) as Record<string, unknown>;
      badRepo["repository"] = { type: "git", url: "https://evil.example/repo.git", directory: "packages/dsh-plugin" };
      writeFileSync(pkgPath, JSON.stringify(badRepo, null, 2));
      expect(verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") }).status).toBe("FAIL");

      // Removed private: true -> FAIL
      const notPrivate = JSON.parse(baseRaw) as Record<string, unknown>;
      delete notPrivate["private"];
      writeFileSync(pkgPath, JSON.stringify(notPrivate, null, 2));
      expect(verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") }).status).toBe("FAIL");

      // Trademark violation in keywords -> FAIL
      const badKw = JSON.parse(baseRaw) as Record<string, unknown>;
      badKw["keywords"] = ["dsh", "DeepSeek Harness"];
      writeFileSync(pkgPath, JSON.stringify(badKw, null, 2));
      expect(verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") }).status).toBe("FAIL");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });
});
