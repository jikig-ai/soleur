import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import {
  chmodSync,
  closeSync,
  constants as fsConstants,
  cpSync,
  existsSync,
  fstatSync,
  mkdirSync,
  mkdtempSync,
  openSync,
  readFileSync,
  realpathSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import {
  DSH_PRIVACY_WARNING,
  evaluateToolCall,
  loadCanonicalAuthority,
  resolvePluginRoot,
} from "../dsh/plugin.ts";
import { verifyDshAdapter } from "../scripts/dsh-check.ts";
import {
  DEFAULT_PACKAGE_META,
  buildMarketIndex,
  runMarketIndexFromNpm,
  validateMarketIndex,
} from "../scripts/dsh-market-index.ts";
import {
  MAX_PACKUMENT_BYTES,
  STABLE_RELEASE_RE,
  evaluateUpstreamVersion,
  fetchNpmPackument,
  fetchUpstreamDshVersion,
  isPlainObject,
  runLiveGate,
  sanitizeLogValue,
  type FetchResponseLike,
} from "../scripts/dsh-release-gate.ts";
import {
  DSH_PAYLOAD_DIRS,
  DSH_PAYLOAD_FILES,
  cleanPackage,
  expectedPackage,
  packageProblems,
  writePackage,
} from "../scripts/sync-dsh-package.ts";

const REPO_ROOT = resolve(dirname(import.meta.filename), "..", "..", "..");
const PLUGIN_ROOT = join(REPO_ROOT, "plugins", "soleur");

function parseJsonObject(raw: string): Record<string, unknown> {
  const parsed: unknown = JSON.parse(raw);
  if (!isPlainObject(parsed)) {
    throw new Error("expected JSON object");
  }
  return parsed;
}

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
  test("T1a: holds on < 1.0.0 and prerelease/build-metadata versions; unlocks only on stable >= 1.0.0", () => {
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

  test("T1b/T2: minified packument reads dist-tags.latest only and preserves $GITHUB_OUTPUT on hold and ready", async () => {
    const tmp = mkdtempSync(join(tmpdir(), "dsh-gate-live-"));
    try {
      const holdOut = join(tmp, "hold-out.txt");
      writeFileSync(holdOut, "prior_key=keep_me\n");
      const holdRes = await runLiveGate({
        fetchImpl: async (_url, init) => {
          expect(init?.redirect).toBe("error");
          expect(init?.headers?.["Accept"]).toBe("application/json");
          expect(init?.headers?.["Cache-Control"]).toBe("no-cache");
          return makeJsonResponse(
            200,
            JSON.stringify({ name: "@deepseek-ai/dsh", "dist-tags": { latest: "1.0.0-alpha.2", stable: "1.0.0" } }),
          );
        },
        retryDelayMs: 0,
        githubOutputPath: holdOut,
        githubActions: false,
      });
      expect(holdRes.exitCode).toBe(0);
      expect(holdRes.status).toBe("hold-pre-1.0");
      expect(holdRes.stdoutLine).toContain("DSH_NPM_PUBLISH_GATE=hold-pre-1.0");
      const holdText = readFileSync(holdOut, "utf8");
      expect(holdText).toContain("prior_key=keep_me\n");
      expect(holdText).toContain("ready=false\n");
      expect(holdText).not.toContain("ready=true");

      const readyOut = join(tmp, "ready-out.txt");
      writeFileSync(readyOut, "existing=1\n");
      const readyRes = await runLiveGate({
        fetchImpl: async () => makeJsonResponse(200, JSON.stringify({ "dist-tags": { latest: "2.1.0" } })),
        retryDelayMs: 0,
        githubOutputPath: readyOut,
        githubActions: false,
      });
      expect(readyRes.exitCode).toBe(0);
      expect(readyRes.status).toBe("ready");
      expect(readyRes.stdoutLine).toBe("DSH_NPM_PUBLISH_GATE=ready upstream=@deepseek-ai/dsh@2.1.0 required=>=1.0.0-stable");
      const readyText = readFileSync(readyOut, "utf8");
      expect(readyText).toContain("existing=1\n");
      expect(readyText).toContain("ready=true\n");
      expect(readyText).toContain("upstream_version=2.1.0\n");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("T1c: retries 503/429 up to 3x, fails fast on 403/404/truncated JSON/missing latest, and appends ready=false", async () => {
    const tmp = mkdtempSync(join(tmpdir(), "dsh-gate-err-"));
    try {
      const ghOut = join(tmp, "out503.txt");
      let attempts503 = 0;
      let cancelCount = 0;
      const errRes = await runLiveGate({
        fetchImpl: async () => {
          attempts503 += 1;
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
        },
        maxAttempts: 3,
        retryDelayMs: 0,
        githubOutputPath: ghOut,
        githubActions: true,
      });
      expect(attempts503).toBe(3);
      expect(cancelCount).toBe(3);
      expect(errRes.exitCode).toBe(1);
      expect(errRes.status).toBe("error");
      expect(errRes.stdoutLine).toMatch(/^DSH_NPM_PUBLISH_GATE=error reason=HTTP 503/);
      expect(errRes.annotation).toContain("::error title=DSH release gate::DSH_NPM_PUBLISH_GATE=error");
      expect(readFileSync(ghOut, "utf8")).toBe("ready=false\n");

      // HTTP 429 retries 3x then succeeds on 3rd
      let attempts429 = 0;
      const okAfter429 = await fetchUpstreamDshVersion({
        fetchImpl: async () => {
          attempts429 += 1;
          if (attempts429 < 3) return makeJsonResponse(429, "rate limited");
          return makeJsonResponse(200, JSON.stringify({ "dist-tags": { latest: "1.0.0" } }));
        },
        maxAttempts: 3,
        retryDelayMs: 0,
      });
      expect(attempts429).toBe(3);
      expect(okAfter429).toEqual({ kind: "ok", version: "1.0.0" });

      // Non-retryable HTTP 403 fails on attempt 1
      let attempts403 = 0;
      const res403 = await fetchUpstreamDshVersion({
        fetchImpl: async () => {
          attempts403 += 1;
          return makeJsonResponse(403, "forbidden");
        },
        maxAttempts: 3,
        retryDelayMs: 0,
      });
      expect(attempts403).toBe(1);
      expect(res403.kind).toBe("error");
      if (res403.kind === "error") expect(res403.reason).toContain("HTTP 403");

      // Upstream HTTP 404, truncated JSON, and missing dist-tags.latest all fail closed
      const res404 = await fetchUpstreamDshVersion({
        fetchImpl: async () => makeJsonResponse(404, "{}"),
        maxAttempts: 3,
        retryDelayMs: 0,
      });
      expect(res404.kind).toBe("error");
      if (res404.kind === "error") expect(res404.reason).toContain("HTTP 404");

      const resTrunc = await fetchUpstreamDshVersion({
        fetchImpl: async () => makeJsonResponse(200, '{"dist-tags":{"latest":'),
        maxAttempts: 3,
        retryDelayMs: 0,
      });
      expect(resTrunc.kind).toBe("error");
      if (resTrunc.kind === "error") expect(resTrunc.reason).toContain("invalid JSON packument");

      const resNoLatest = await fetchUpstreamDshVersion({
        fetchImpl: async () => makeJsonResponse(200, JSON.stringify({ "dist-tags": { next: "1.0.0" } })),
        maxAttempts: 3,
        retryDelayMs: 0,
      });
      expect(resNoLatest.kind).toBe("error");
      if (resNoLatest.kind === "error") expect(resNoLatest.reason).toContain("dist-tags.latest");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("T1d: non-vacuous Content-Length cap, streaming getReader() overflow, redirect rejection, URL pinning, and symlinked $GITHUB_OUTPUT", async () => {
    // Non-vacuous Content-Length cap: valid packument body, text() must NOT be called, body.cancel() MUST be called, attempts === 1
    let clAttempts = 0;
    let textCalled = false;
    let bodyCanceled = false;
    const clRes = await fetchUpstreamDshVersion({
      fetchImpl: async () => {
        clAttempts += 1;
        return {
          status: 200,
          headers: {
            get(name: string) {
              return name.toLowerCase() === "content-length" ? String(MAX_PACKUMENT_BYTES + 1) : null;
            },
          },
          async text() {
            textCalled = true;
            return JSON.stringify({ "dist-tags": { latest: "1.0.0" } });
          },
          body: {
            async cancel() {
              bodyCanceled = true;
            },
          },
        };
      },
      maxAttempts: 3,
      retryDelayMs: 0,
    });
    expect(clAttempts).toBe(1);
    expect(textCalled).toBe(false);
    expect(bodyCanceled).toBe(true);
    expect(clRes.kind).toBe("error");
    if (clRes.kind === "error") expect(clRes.reason).toMatch(/Content-Length.*exceeds/i);

    // Streaming getReader() overflow with no Content-Length header
    let streamAttempts = 0;
    let readerCanceled = false;
    const streamRes = await fetchUpstreamDshVersion({
      fetchImpl: async () => {
        streamAttempts += 1;
        let step = 0;
        const chunk = new Uint8Array(40).fill(0x20);
        return {
          status: 200,
          async text() {
            throw new Error("text() must not be called when getReader() exists");
          },
          body: {
            async cancel() {
              return undefined;
            },
            getReader() {
              return {
                async read() {
                  step += 1;
                  if (step <= 3) return { done: false, value: chunk };
                  return { done: true };
                },
                async cancel() {
                  readerCanceled = true;
                },
              };
            },
          },
        };
      },
      maxBytes: 64,
      maxAttempts: 3,
      retryDelayMs: 0,
    });
    expect(streamAttempts).toBe(1);
    expect(readerCanceled).toBe(true);
    expect(streamRes.kind).toBe("error");
    if (streamRes.kind === "error") expect(streamRes.reason).toMatch(/stream exceeded/i);

    // Redirect rejection fails fast on attempt 1 (both direct message and Node/Undici err.cause shape)
    let directRedirAttempts = 0;
    const directRedirRes = await fetchUpstreamDshVersion({
      fetchImpl: async () => {
        directRedirAttempts += 1;
        throw new TypeError("redirect mode is set to error");
      },
      maxAttempts: 3,
      retryDelayMs: 0,
    });
    expect(directRedirAttempts).toBe(1);
    expect(directRedirRes.kind).toBe("error");
    if (directRedirRes.kind === "error") expect(directRedirRes.reason).toMatch(/redirect/i);

    let redirAttempts = 0;
    const redirRes = await fetchUpstreamDshVersion({
      fetchImpl: async () => {
        redirAttempts += 1;
        throw new TypeError("fetch failed", { cause: new Error("unexpected redirect") });
      },
      maxAttempts: 3,
      retryDelayMs: 0,
    });
    expect(redirAttempts).toBe(1);
    expect(redirRes.kind).toBe("error");
    if (redirRes.kind === "error") expect(redirRes.reason).toMatch(/redirect/i);

    // Non-npmjs.org URL and control-char URLs rejected before fetchImpl is invoked
    let evilFetchCalled = false;
    const urlPinRes = await fetchNpmPackument("https://evil.example/@deepseek-ai%2fdsh", {
      fetchImpl: async () => {
        evilFetchCalled = true;
        return makeJsonResponse(200, "{}");
      },
    });
    expect(evilFetchCalled).toBe(false);
    expect(urlPinRes.kind).toBe("error");
    if (urlPinRes.kind === "error") expect(urlPinRes.reason).toContain("registry.npmjs.org");

    const ctrlUrlRes = await fetchNpmPackument("https://registry.npmjs.org/@deepseek-ai%2fdsh\n", {
      fetchImpl: async () => {
        evilFetchCalled = true;
        return makeJsonResponse(200, "{}");
      },
    });
    expect(evilFetchCalled).toBe(false);
    expect(ctrlUrlRes.kind).toBe("error");
    if (ctrlUrlRes.kind === "error") expect(ctrlUrlRes.reason).toMatch(/whitespace|control/i);

    // Malformed / injected version maps to sanitized DSH_NPM_PUBLISH_GATE=error
    const badVerRes = await runLiveGate({
      fetchImpl: async () => makeJsonResponse(200, JSON.stringify({ "dist-tags": { latest: "v1.0.0\n::error::inject" } })),
      retryDelayMs: 0,
      githubActions: false,
    });
    expect(badVerRes.exitCode).toBe(1);
    expect(badVerRes.status).toBe("error");
    expect(badVerRes.stdoutLine).toMatch(/^DSH_NPM_PUBLISH_GATE=error reason=/);
    expect(badVerRes.stdoutLine).not.toContain("\n");
    expect(badVerRes.stdoutLine).not.toContain("::");

    // Symlinked $GITHUB_OUTPUT refused via O_NOFOLLOW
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
        githubActions: false,
      });
      expect(symRes.exitCode).toBe(1);
      expect(symRes.reason).toContain("failed writing github-output");
      expect(readFileSync(realTarget, "utf8")).toBe("untouched\n");
    } finally {
      rmSync(symTmp, { recursive: true, force: true });
    }
  });

  test("T8: offline CLI --check-version probe, conflicting flags exit 2, and sanitizeLogValue", () => {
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

    const conflictRun = spawnSync("node", [cli, "--check-version", "1.0.0", "--github-output", "/tmp/x"], {
      encoding: "utf8",
    });
    expect(conflictRun.status).toBe(2);
    expect(conflictRun.stdout.trim()).toContain("--github-output is only valid with --live");

    const missingVerFlag = spawnSync("node", [cli, "--check-version", "--live"], { encoding: "utf8" });
    expect(missingVerFlag.status).toBe(2);
    expect(missingVerFlag.stdout.trim()).toContain("missing value for --check-version");

    const emptyOutFlag = spawnSync("node", [cli, "--live", "--github-output", ""], { encoding: "utf8" });
    expect(emptyOutFlag.status).toBe(2);
    expect(emptyOutFlag.stdout.trim()).toContain("missing value for --github-output");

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
    writeFileSync(join(tempRoot, ".gitignore"), "dist/\n");
    tempDist = join(tempRoot, "dist");
    expect(writePackage(REPO_ROOT, tempDist)).toEqual([]);
  });

  afterAll(() => {
    if (tempRoot !== "") rmSync(tempRoot, { recursive: true, force: true });
  });

  test("T3a: staged dist/ matches canonical payload, preserves +x/0644, carries LICENSE/NOTICE/licenses, and imports/executes guards", async () => {
    expect(packageProblems(REPO_ROOT, tempDist)).toEqual([]);
    for (const dir of DSH_PAYLOAD_DIRS) {
      expect(existsSync(join(tempDist, dir)), `missing dir ${dir}`).toBe(true);
    }
    for (const file of DSH_PAYLOAD_FILES) {
      expect(existsSync(join(tempDist, file)), `missing file ${file}`).toBe(true);
    }

    const stagedIndex = readFileSync(join(tempDist, "index.ts"), "utf8");
    expect(stagedIndex).toContain("./dsh/cordis-host.ts");
    expect(stagedIndex).not.toContain("../../");

    // Dynamically import staged index.ts and prove exported Cordis host surface loads cleanly
    const mod: unknown = await import(pathToFileURL(join(tempDist, "index.ts")).href);
    expect(isPlainObject(mod)).toBe(true);
    if (isPlainObject(mod)) {
      expect(typeof mod["apply"]).toBe("function");
      expect(mod["name"]).toBe("soleur-dsh");
      expect(isPlainObject(mod["inject"])).toBe(true);
    }

    // Prove destructive Bash guard executes and denies (GUARD_DENIED, not hook crash) while benign bash allows
    const denyRes = evaluateToolCall({
      pluginRoot: tempDist,
      toolName: "bash",
      toolInput: { command: "rm -rf /" },
      sessionDir: tempDist,
      agentPreset: "standard",
      approvalPolicy: "never",
    });
    expect(denyRes.kind).toBe("deny");
    if (denyRes.kind === "deny") {
      expect(denyRes.code).toBe("GUARD_DENIED");
    }

    const allowRes = evaluateToolCall({
      pluginRoot: tempDist,
      toolName: "bash",
      toolInput: { command: "echo ok" },
      sessionDir: tempDist,
      agentPreset: "standard",
      approvalPolicy: "never",
    });
    expect(allowRes.kind).toBe("allow");

    // Standalone dsh-check.ts passes directly against staged dist/ even when repoRoot is the monorepo,
    // AND non-vacuously fails if standalone package.json is tampered with private:true despite healthy REPO_ROOT.
    const standaloneReport = verifyDshAdapter({ repoRoot: REPO_ROOT, pluginRoot: tempDist });
    expect(standaloneReport.status).toBe("OK");
    expect(standaloneReport.errors).toEqual([]);

    const badStandaloneDir = mkdtempSync(join(tmpdir(), "soleur-dsh-standalone-bad-"));
    try {
      cpSync(tempDist, badStandaloneDir, { recursive: true });
      const badPkg = parseJsonObject(readFileSync(join(badStandaloneDir, "package.json"), "utf8"));
      badPkg["private"] = true;
      writeFileSync(join(badStandaloneDir, "package.json"), JSON.stringify(badPkg, null, 2));
      const badStandaloneReport = verifyDshAdapter({ repoRoot: REPO_ROOT, pluginRoot: badStandaloneDir });
      expect(badStandaloneReport.status).toBe("FAIL");
      expect(badStandaloneReport.errors.join("; ")).toContain("must omit private");
    } finally {
      rmSync(badStandaloneDir, { recursive: true, force: true });
    }

    // Standalone CLI runs cleanly under Node outside node_modules/
    const nodeStandalone = spawnSync("node", [join(tempDist, "scripts", "dsh-check.ts")], { encoding: "utf8" });
    expect(nodeStandalone.status, `stderr: ${nodeStandalone.stderr}`).toBe(0);
    expect(nodeStandalone.stdout.trim()).toBe("dsh-adapter: ok");

    const stagedPkg = parseJsonObject(readFileSync(join(tempDist, "package.json"), "utf8"));
    expect(stagedPkg["name"]).toBe("@soleur/dsh");
    expect("private" in stagedPkg).toBe(false);
    expect(stagedPkg["license"]).toBe("BUSL-1.1");
    expect(stagedPkg["author"]).toBe("Jikigai");
    expect(stagedPkg["scripts"]).toBeUndefined();
    expect(stagedPkg["dependencies"]).toBeUndefined();
    const engines = stagedPkg["engines"];
    expect(isPlainObject(engines) ? engines["dsh"] : undefined).toBe(">=1.0.0");

    const hookMode = statSync(join(tempDist, "hooks", "destructive-command-guard.sh")).mode & 0o777;
    expect(hookMode & 0o111).toBeGreaterThan(0);
    const readmeMode = statSync(join(tempDist, "README.md")).mode & 0o777;
    expect(readmeMode & 0o111).toBe(0);

    expect(readFileSync(join(tempDist, "dsh", "plugin.ts"), "utf8")).toContain("DSH_PRIVACY_WARNING");
    expect(DSH_PRIVACY_WARNING).toContain("Developer Preview");
  }, 15_000);

  test("T3b: pnpm symlink mount resolves cleanly while symlinked plugin.json fails closed; npm pack --dry-run packs all required files", () => {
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

      // Spawning dsh-check.ts through pnpm's symlinked install path under node_modules/ must execute and exit 0 (realpathSync isMain; bun required inside node_modules/)
      const linkedCheck = spawnSync("bun", [join(linkedPkg, "scripts", "dsh-check.ts")], { encoding: "utf8" });
      expect(linkedCheck.status, `stderr: ${linkedCheck.stderr}`).toBe(0);
      expect(linkedCheck.stdout.trim()).toBe("dsh-adapter: ok");

      const badArgCheck = spawnSync("bun", [join(linkedPkg, "scripts", "dsh-check.ts"), "--unknown"], {
        encoding: "utf8",
      });
      expect(badArgCheck.status).toBe(2);
      expect(badArgCheck.stderr).toContain("unknown argument");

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

    // npm pack --dry-run --json runs inside tempDist whose parent tempRoot has `.gitignore` containing `dist/`
    const npmCache = join(tempRoot, "npm-cache");
    const pack = spawnSync("npm", ["pack", "--dry-run", "--json", "--loglevel=error"], {
      cwd: tempDist,
      encoding: "utf8",
      env: {
        ...process.env,
        npm_config_cache: npmCache,
        npm_config_update_notifier: "false",
      },
    });
    expect(pack.status, `npm pack stderr: ${pack.stderr}`).toBe(0);
    const parsed: unknown = JSON.parse(pack.stdout);
    expect(Array.isArray(parsed)).toBe(true);
    const firstEntry = Array.isArray(parsed) ? parsed[0] : undefined;
    const rawFiles = isPlainObject(firstEntry) && Array.isArray(firstEntry["files"]) ? firstEntry["files"] : [];
    const packedPaths = new Set<string>();
    for (const item of rawFiles) {
      if (isPlainObject(item) && typeof item["path"] === "string") {
        packedPaths.add(item["path"]);
      }
    }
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
      "hooks/review-seat-guard.sh",
      "hooks/browser-snapshot-credential-guard.sh",
      "hooks/lib/shell-argv.pl",
      "providers.lock.json",
    ]) {
      expect(packedPaths.has(required), `missing packed path ${required}`).toBe(true);
    }
  }, 20_000);

  test("T4a: mutations on staged dist/ (missing LICENSE, bidirectional mode drift, stray .npmrc, ../../ escape, private:true, symlink file & intermediate dir) fail packageProblems", () => {
    const mutRoot = mkdtempSync(join(tmpdir(), "soleur-dsh-mut-"));
    try {
      const mutDist = join(mutRoot, "dist");
      cpSync(tempDist, mutDist, { recursive: true });
      const origLicense = readFileSync(join(mutDist, "LICENSE"));
      const origNotice = readFileSync(join(mutDist, "NOTICE"));
      const origIndex = readFileSync(join(mutDist, "index.ts"));
      const origPkg = readFileSync(join(mutDist, "package.json"));

      // 1. Delete LICENSE -> MISSING
      rmSync(join(mutDist, "LICENSE"));
      expect(packageProblems(REPO_ROOT, mutDist)).toContain("MISSING: LICENSE");
      writeFileSync(join(mutDist, "LICENSE"), origLicense);

      // 2. Strip +x from hook -> DRIFT
      chmodSync(join(mutDist, "hooks", "destructive-command-guard.sh"), 0o644);
      expect(packageProblems(REPO_ROOT, mutDist)).toContain("DRIFT: hooks/destructive-command-guard.sh");
      chmodSync(join(mutDist, "hooks", "destructive-command-guard.sh"), 0o755);

      // 3. Unexpected +x on README.md -> DRIFT (bidirectional)
      chmodSync(join(mutDist, "README.md"), 0o755);
      expect(packageProblems(REPO_ROOT, mutDist)).toContain("DRIFT: README.md");
      chmodSync(join(mutDist, "README.md"), 0o644);

      // 4. Stray root .npmrc and extra file in hooks/ -> EXTRA (self-healed by one writePackage call)
      writeFileSync(join(mutDist, ".npmrc"), "//registry.npmjs.org/:_authToken=secret\n");
      writeFileSync(join(mutDist, "hooks", "stray.sh"), "#!/usr/bin/env bash\n");
      const extraProblems = packageProblems(REPO_ROOT, mutDist);
      expect(extraProblems).toContain("EXTRA: .npmrc");
      expect(extraProblems).toContain("EXTRA: hooks/stray.sh");

      // 5. Rewrite index.ts with ../../ escape -> DRIFT
      writeFileSync(join(mutDist, "index.ts"), 'export * from "../../plugins/soleur/dsh/cordis-host.ts";\n');
      expect(packageProblems(REPO_ROOT, mutDist)).toContain("DRIFT: index.ts");
      writeFileSync(join(mutDist, "index.ts"), origIndex);

      // 6. Add private: true to staged package.json -> DRIFT
      const pkg = parseJsonObject(origPkg.toString("utf8"));
      pkg["private"] = true;
      writeFileSync(join(mutDist, "package.json"), JSON.stringify(pkg, null, 2));
      expect(packageProblems(REPO_ROOT, mutDist)).toContain("DRIFT: package.json");
      writeFileSync(join(mutDist, "package.json"), origPkg);

      // 7. Symlinked file inside dist/ with IDENTICAL bytes & mode -> still detected via O_NOFOLLOW
      const outside = join(mutRoot, "outside.txt");
      writeFileSync(outside, origNotice);
      chmodSync(outside, 0o644);
      rmSync(join(mutDist, "NOTICE"));
      symlinkSync(outside, join(mutDist, "NOTICE"));
      expect(packageProblems(REPO_ROOT, mutDist).some((p) => p.includes("NOTICE"))).toBe(true);
      rmSync(join(mutDist, "NOTICE"));
      writeFileSync(join(mutDist, "NOTICE"), origNotice);

      // Single writePackage pass self-heals extra .npmrc + stray.sh back to zero drift
      expect(writePackage(REPO_ROOT, mutDist)).toEqual([]);
      expect(existsSync(join(mutDist, ".npmrc"))).toBe(false);

      // 8. Symlinked intermediate subdir dist/hooks -> outside dir is refused by writePackage and packageProblems
      const outsideDir = join(mutRoot, "outside-hooks");
      mkdirSync(outsideDir, { recursive: true });
      rmSync(join(mutDist, "hooks"), { recursive: true, force: true });
      symlinkSync(outsideDir, join(mutDist, "hooks"));
      expect(packageProblems(REPO_ROOT, mutDist).some((p) => p.includes("symlinked ancestor"))).toBe(true);
      expect(() => writePackage(REPO_ROOT, mutDist)).toThrow(/symlinked intermediate directory/);
      expect(existsSync(join(outsideDir, "destructive-command-guard.sh"))).toBe(false);

      // 9. cleanPackage removes dist/ cleanly and refuses unsafe roots
      cleanPackage(REPO_ROOT, mutDist);
      expect(existsSync(mutDist)).toBe(false);
      expect(() => cleanPackage(REPO_ROOT, REPO_ROOT)).toThrow(/refusing unsafe clean target/);
      expect(() => cleanPackage(REPO_ROOT, join(REPO_ROOT, "packages", "dsh-plugin"))).toThrow(
        /refusing unsafe clean target/,
      );
    } finally {
      rmSync(mutRoot, { recursive: true, force: true });
    }
  }, 20_000);

  test("T4b: source-side guards skip nested node_modules/ symlinks and reject lifecycle hooks, deps, and conflicting CLI flags", () => {
    const fakeRepo = mkdtempSync(join(tmpdir(), "soleur-dsh-src-"));
    try {
      for (const dir of DSH_PAYLOAD_DIRS) {
        mkdirSync(join(fakeRepo, "plugins", "soleur", dir), { recursive: true });
        writeFileSync(join(fakeRepo, "plugins", "soleur", dir, "ok.txt"), "ok\n");
      }
      for (const file of DSH_PAYLOAD_FILES) {
        writeFileSync(join(fakeRepo, "plugins", "soleur", file), "ok\n");
      }
      // Plant a nested node_modules/.bin symlink (mirroring CI kb-semantic hydration, PR #13281)
      const nmBin = join(fakeRepo, "plugins", "soleur", "lib", "kb-semantic", "node_modules", ".bin");
      mkdirSync(nmBin, { recursive: true });
      writeFileSync(join(fakeRepo, "plugins", "soleur", "lib", "kb-semantic", "node_modules", "real.js"), "x\n");
      symlinkSync("../real.js", join(nmBin, "tool"));

      mkdirSync(join(fakeRepo, "packages", "dsh-plugin"), { recursive: true });
      cpSync(join(REPO_ROOT, "packages", "dsh-plugin", "package.json"), join(fakeRepo, "packages", "dsh-plugin", "package.json"));
      cpSync(join(REPO_ROOT, "packages", "dsh-plugin", "README.md"), join(fakeRepo, "packages", "dsh-plugin", "README.md"));
      cpSync(join(REPO_ROOT, "packages", "dsh-plugin", "cordis.patch.yml"), join(fakeRepo, "packages", "dsh-plugin", "cordis.patch.yml"));

      // node_modules/ + .bin symlink skipped cleanly and excluded from expectedPackage
      const exp = expectedPackage(fakeRepo);
      expect([...exp.keys()].some((k) => k.includes("node_modules"))).toBe(false);

      // Lifecycle hook preversion rejected
      const pkgPath = join(fakeRepo, "packages", "dsh-plugin", "package.json");
      const basePkgRaw = readFileSync(pkgPath, "utf8");
      const withPreversion = parseJsonObject(basePkgRaw);
      withPreversion["scripts"] = { preversion: "echo pwn" };
      writeFileSync(pkgPath, JSON.stringify(withPreversion, null, 2));
      expect(() => expectedPackage(fakeRepo)).toThrow(/forbids npm lifecycle script 'preversion'/);

      // bundledDependencies rejected
      const withBundled = parseJsonObject(basePkgRaw);
      withBundled["bundledDependencies"] = ["left-pad"];
      writeFileSync(pkgPath, JSON.stringify(withBundled, null, 2));
      expect(() => expectedPackage(fakeRepo)).toThrow(/must have zero bundledDependencies/);

      // Conflicting --clean --check CLI flags exit 2
      const syncCli = join(PLUGIN_ROOT, "scripts", "sync-dsh-package.ts");
      const cliConflict = spawnSync("node", [syncCli, "--clean", "--check"], { encoding: "utf8" });
      expect(cliConflict.status).toBe(2);
      expect(cliConflict.stderr).toContain("--clean and --check cannot be combined");
    } finally {
      rmSync(fakeRepo, { recursive: true, force: true });
    }
  });
});

describe("Guard 4 — DSH Format 1 plugin-market index (dsh-market-index.ts)", () => {
  test("T5a: HTTP 404 and prerelease-only skip with zero dir/file; HTTP 503 fails closed with annotation", async () => {
    const tmp = mkdtempSync(join(tmpdir(), "dsh-market-skip-"));
    try {
      const out404 = join(tmp, "case404", "dsh", "index.json");
      const res404 = await runMarketIndexFromNpm({
        outPath: out404,
        stepSummaryPath: "",
        githubActions: false,
        fetchImpl: async () => makeJsonResponse(404, '{"error":"Not found"}'),
        retryDelayMs: 0,
      });
      expect(res404.exitCode).toBe(0);
      expect(res404.status).toBe("skipped-unpublished");
      expect(res404.stdoutLine).toBe("DSH_MARKET_INDEX=skipped-unpublished");
      expect(existsSync(dirname(out404))).toBe(false);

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
        stepSummaryPath: "",
        githubActions: false,
        fetchImpl: async () => makeJsonResponse(200, bootPackument),
        retryDelayMs: 0,
      });
      expect(resBoot.exitCode).toBe(0);
      expect(resBoot.status).toBe("skipped-no-eligible-versions");
      expect(resBoot.stdoutLine).toBe("DSH_MARKET_INDEX=skipped-no-eligible-versions");
      expect(existsSync(dirname(outBoot))).toBe(false);

      const out503 = join(tmp, "case503", "dsh", "index.json");
      let attempts = 0;
      const res503 = await runMarketIndexFromNpm({
        outPath: out503,
        stepSummaryPath: "",
        githubActions: true,
        fetchImpl: async () => {
          attempts += 1;
          return makeJsonResponse(503, "Service Unavailable");
        },
        maxAttempts: 3,
        retryDelayMs: 0,
      });
      expect(attempts).toBe(3);
      expect(res503.exitCode).toBe(1);
      expect(res503.status).toBe("error");
      expect(res503.stdoutLine).toMatch(/^DSH_MARKET_INDEX=error reason=HTTP 503/);
      expect(res503.annotation).toContain("::error title=DSH market index::DSH_MARKET_INDEX=error");
      expect(existsSync(out503)).toBe(false);
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("T5b: valid minified packument filters deprecated/prerelease, writes atomic 0644 Format 1 JSON, refuses missing time[v] & symlink targets", async () => {
    const tmp = mkdtempSync(join(tmpdir(), "dsh-market-write-"));
    try {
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
            engines: { dsh: "" },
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
          "3.478.0": {
            version: "3.478.0",
            deprecated: true,
            engines: { dsh: ">=1.0.0" },
            dsh: { manifestVersion: 1, bundle: { patch: "./cordis.patch.yml" } },
          },
        },
        time: {
          "0.0.0-bootstrap": "2026-12-28T00:00:00.000Z",
          "3.478.0": "2026-12-28T00:30:00.000Z",
          "3.479.0": "2026-12-28T01:00:00.000Z",
          "3.480.0": "2026-12-28T02:00:00.000Z",
          "3.481.0": "2026-12-28T03:00:00.000Z",
        },
      });
      const resOk = await runMarketIndexFromNpm({
        outPath: outOk,
        stepSummaryPath: summaryPath,
        githubActions: false,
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

      const outFd = openSync(outOk, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW);
      let written: unknown;
      try {
        const outStat = fstatSync(outFd);
        expect(outStat.isFile()).toBe(true);
        expect(outStat.mode & 0o777).toBe(0o644);
        written = JSON.parse(readFileSync(outFd, "utf8"));
      } finally {
        closeSync(outFd);
      }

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

      // Missing time[v] fails closed
      const outNoTime = join(tmp, "casenotime", "dsh", "index.json");
      const resNoTime = await runMarketIndexFromNpm({
        outPath: outNoTime,
        stepSummaryPath: "",
        githubActions: false,
        fetchImpl: async () =>
          makeJsonResponse(
            200,
            JSON.stringify({
              name: "@soleur/dsh",
              versions: {
                "3.480.0": {
                  version: "3.480.0",
                  dsh: { manifestVersion: 1, bundle: { patch: "./cordis.patch.yml" } },
                },
              },
              time: {},
            }),
          ),
        retryDelayMs: 0,
      });
      expect(resNoTime.exitCode).toBe(1);
      expect(resNoTime.status).toBe("error");
      expect(resNoTime.reason).toContain("missing publish timestamp");
      expect(existsSync(outNoTime)).toBe(false);

      // Symlink target refused without touching target
      const realTarget = join(tmp, "real-index.json");
      writeFileSync(realTarget, "untouched");
      const symTarget = join(tmp, "sym-index.json");
      symlinkSync(realTarget, symTarget);
      const resSym = await runMarketIndexFromNpm({
        outPath: symTarget,
        stepSummaryPath: "",
        githubActions: false,
        fetchImpl: async () => makeJsonResponse(200, validPackument),
        retryDelayMs: 0,
      });
      expect(resSym.exitCode).toBe(1);
      expect(resSym.reason).toContain("refusing symlink");
      expect(readFileSync(realTarget, "utf8")).toBe("untouched");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });

  test("T5c: validateMarketIndex rejects invalid format/versions/timestamps/source/engines/URLs with specific reasons; DEFAULT_PACKAGE_META matches package.json", () => {
    const committedPkg = parseJsonObject(readFileSync(join(REPO_ROOT, "packages/dsh-plugin/package.json"), "utf8"));
    expect(DEFAULT_PACKAGE_META.name).toBe(committedPkg["name"]);
    expect(DEFAULT_PACKAGE_META.description).toBe(committedPkg["description"]);
    expect(DEFAULT_PACKAGE_META.author).toBe(committedPkg["author"]);
    expect(DEFAULT_PACKAGE_META.homepage).toBe(committedPkg["homepage"]);
    const committedRepo = committedPkg["repository"];
    expect(isPlainObject(committedRepo) ? committedRepo["directory"] : undefined).toBe(
      DEFAULT_PACKAGE_META.repository.directory,
    );
    const rawRepoUrl = isPlainObject(committedRepo) && typeof committedRepo["url"] === "string" ? committedRepo["url"] : "";
    expect(rawRepoUrl.replace(/^git\+/, "").replace(/\.git$/, "")).toBe(DEFAULT_PACKAGE_META.repository.url);

    const good = buildMarketIndex(DEFAULT_PACKAGE_META, [
      {
        version: "3.480.0",
        publishTimestamp: 1798416000,
        source: { type: "npm" },
        engines: { dsh: ">=1.0.0" },
      },
    ]);
    expect(validateMarketIndex(good).ok).toBe(true);

    const basePlugin = good.plugins[0];
    const baseVersion = basePlugin?.versions[0];
    if (!basePlugin || !baseVersion) {
      throw new Error("expected buildMarketIndex fixture to contain a plugin and version");
    }

    const assertRejects = (doc: unknown, expectedSubstring: string) => {
      const r = validateMarketIndex(doc);
      expect(r.ok).toBe(false);
      if (!r.ok) {
        expect(r.errors.join("; ")).toContain(expectedSubstring);
      }
    };

    assertRejects({ ...good, format: 2 }, "format must equal 1");
    assertRejects({ ...good, plugins: [{ ...basePlugin, versions: [] }] }, "versions must be a non-empty array");
    assertRejects(
      { ...good, plugins: [{ ...basePlugin, versions: [{ ...baseVersion, publishTimestamp: 1798416000123 }] }] },
      "publishTimestamp",
    );
    assertRejects(
      { ...good, plugins: [{ ...basePlugin, versions: [{ ...baseVersion, publishTimestamp: 1798416000.5 }] }] },
      "publishTimestamp",
    );
    assertRejects(
      { ...good, plugins: [{ ...basePlugin, versions: [{ ...baseVersion, publishTimestamp: 999 }] }] },
      "publishTimestamp",
    );
    assertRejects(
      { ...good, plugins: [{ ...basePlugin, versions: [baseVersion, { ...baseVersion }] }] },
      "duplicate version",
    );
    assertRejects(
      { ...good, plugins: [{ ...basePlugin, versions: [baseVersion, { ...baseVersion, version: "3.481.0-rc.1" }] }] },
      "stable SemVer >= 1.0.0",
    );
    assertRejects(
      { ...good, plugins: [{ ...basePlugin, versions: [{ ...baseVersion, source: { type: "git" } }] }] },
      'source must be { type: "npm" }',
    );
    assertRejects(
      { ...good, plugins: [{ ...basePlugin, versions: [{ ...baseVersion, engines: { dsh: ">=1.0.0\nrm -rf /" } }] }] },
      "engines.dsh is invalid",
    );
    assertRejects(
      { ...good, plugins: [{ ...basePlugin, versions: [{ ...baseVersion, engines: { dsh: "   " } }] }] },
      "engines.dsh is invalid",
    );
    assertRejects(
      { ...good, plugins: [{ ...basePlugin, homepage: "https://" }] },
      "homepage must be an https:// URL",
    );
    assertRejects(
      { ...good, plugins: [{ ...basePlugin, homepage: "https://soleur.ai\n" }] },
      "homepage must be an https:// URL",
    );
    assertRejects(
      { ...good, plugins: [{ ...basePlugin, repository: { url: "https://user:pass@github.com/a/b", directory: "packages/dsh-plugin" } }] },
      "repository must provide https:// url",
    );
  });
});

describe("Guard 4 / Check 4 — Committed packages/dsh-plugin/package.json metadata (dsh-check.ts)", () => {
  test("T7: verifyDshAdapter enforces publishConfig, repository, author, private:true, and trademark-safe name/keywords with specific diagnostics", () => {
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

      const noPub = parseJsonObject(baseRaw);
      delete noPub["publishConfig"];
      writeFileSync(pkgPath, JSON.stringify(noPub, null, 2));
      const r1 = verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") });
      expect(r1.status).toBe("FAIL");
      expect(r1.errors.join("; ")).toContain("publishConfig.access");

      const badRepo = parseJsonObject(baseRaw);
      badRepo["repository"] = { type: "git", url: "https://evil.example/repo.git", directory: "packages/dsh-plugin" };
      writeFileSync(pkgPath, JSON.stringify(badRepo, null, 2));
      const r2 = verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") });
      expect(r2.status).toBe("FAIL");
      expect(r2.errors.join("; ")).toContain("repository must point to");

      const notPrivate = parseJsonObject(baseRaw);
      delete notPrivate["private"];
      writeFileSync(pkgPath, JSON.stringify(notPrivate, null, 2));
      const r3 = verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") });
      expect(r3.status).toBe("FAIL");
      expect(r3.errors.join("; ")).toContain("private=true");

      const badKw = parseJsonObject(baseRaw);
      badKw["keywords"] = ["dsh", "DeepSeek Harness"];
      writeFileSync(pkgPath, JSON.stringify(badKw, null, 2));
      const r4 = verifyDshAdapter({ repoRoot: tmp, pluginRoot: join(tmp, "plugins/soleur") });
      expect(r4.status).toBe("FAIL");
      expect(r4.errors.join("; ")).toContain("DeepSeek Harness");
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  });
});
