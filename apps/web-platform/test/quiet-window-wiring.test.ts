import { describe, it, expect } from "vitest";
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";

// #8211 / Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref #14081) —
// structural wiring pins ensuring:
//   - reporter & prod-gated lease census are wired at boot and cleared on shutdown
//   - zero bare `isNewAgentSessionsPaused` calls survive anywhere in apps/web-platform
//   - all 6 entry surfaces register `trackSessionStart()` before their gate with `finally`
//     (and `repo/setup` hands off release to its background clone + sync `.finally()`)
//   - all quiet-window refusal/skip breadcrumbs emit at `warn` (zero `info`), with hashed userId only
//   - ws-handler routes inbound placement through `applyInboundSessionRoute` with no fail-open `catch` fallback.
const root = join(__dirname, "..");
const read = (p: string) => readFileSync(join(root, p), "utf8");

// Comment-stripped so prose explaining a gate cannot satisfy the assertion that guards it.
const code = (p: string) =>
  read(p)
    .replace(/\/\*[\s\S]*?\*\//g, "")
    .replace(/^\s*\/\/.*$/gm, "")
    .replace(/(^|[^:"'`])\/\/.*$/gm, "$1");
const idx = (s: string, needle: string, from = 0) => s.indexOf(needle, from);

describe("quiet-window wiring", () => {
  it("server/index.ts starts the reporter with both count sources, prod-gated lease census, boot WARN line, and clears it on shutdown", () => {
    const src = code("server/index.ts");
    expect(src).toMatch(/log\.warn\(\s*\{\s*source:\s*boot\.source,\s*bootId:\s*boot\.bootId,\s*serverId:\s*boot\.numericServerId\s*\},\s*boot\.line/);
    expect(src).toMatch(/startQuietWindowReporter\(\{/);
    expect(src).toMatch(/ccQueries:\s*activeCcQueryCount\(\)/);
    expect(src).toMatch(/legacySessions:\s*activeLegacySessionCount\(\)/);
    expect(src).toMatch(/readLeaseCensus:\s*isProdHostRun\(\)\s*\?\s*\(\)\s*=>\s*readWorktreeLeaseCensus\(\)\s*:\s*undefined/);
    expect(src).toMatch(/formatLeaseCensusLine:\s*formatWorktreeLeaseCensusLine/);
    expect(src).toMatch(/hostBootReport:\s*boot/);
    const sigterm = idx(src, 'process.on("SIGTERM"');
    expect(sigterm).toBeGreaterThan(0);
    expect(idx(src, "clearInterval(quietWindowReporterTimer)")).toBeGreaterThan(sigterm);
  });

  it("the flag is registered with FLAG_NEW_SESSIONS_PAUSED mirror, default 0 in .env.example, bare isNewAgentSessionsPaused is gone, and readNewAgentSessionsPausedDetailed is exclusively owned", () => {
    expect(code("lib/feature-flags/server.ts")).toMatch(
      /"new-sessions-paused":\s*"FLAG_NEW_SESSIONS_PAUSED"/,
    );
    expect(read(".env.example")).toMatch(/^FLAG_NEW_SESSIONS_PAUSED=0$/m);
    const detailedCallers: Record<string, number> = {};
    for (const dir of ["server", "app", "lib", "components", "hooks"]) {
      for (const rel of readdirSync(join(root, dir), { recursive: true }) as string[]) {
        if (!/\.(ts|tsx)$/.test(rel) || rel.includes("node_modules")) continue;
        const relPath = join(dir, rel);
        const c = code(relPath);
        expect(c, relPath).not.toMatch(/\bisNewAgentSessionsPaused\b/);
        const n = (c.match(/\breadNewAgentSessionsPausedDetailed\(/g) ?? []).length;
        if (n > 0) detailedCallers[relPath] = n;
      }
    }
    expect(detailedCallers).toEqual({
      "lib/feature-flags/server.ts": 1,
      "server/quiet-window.ts": 2,
    });
  });

  it("the reporter half of quiet-window.ts never names userId or conversationId", () => {
    const src = read("server/quiet-window.ts");
    expect(src).toMatch(
      /agentSessionsLive:[\s\S]*ccQueries:[\s\S]*legacySessions:[\s\S]*newSessionsPaused:/,
    );
    const split = src.indexOf("export interface LiveAgentSessionCounts");
    expect(split).toBeGreaterThan(0);
    const reporter = src.slice(split);
    expect(reporter.length).toBeGreaterThan(0);
    expect(reporter).not.toMatch(/userId|conversationId/);
  });
});

describe("quiet-window gate ordering, tracking, WARN levels, and fail-closed wiring", () => {
  it("sendUserMessage refuses BEFORE its own conversation read, message INSERT and status flip", () => {
    const src = code("server/agent-runner.ts");
    const start = idx(src, "async function sendUserMessageInner(");
    expect(start).toBeGreaterThan(0);
    const gate = idx(src, "await newAgentSessionsRefused({ userId })", start);
    const convRead = idx(src, "getFreshTenantClient(userId)", start);
    const insert = idx(src, '.from("messages")', start);
    expect(gate).toBeGreaterThan(start);
    expect(gate).toBeLessThan(convRead);
    expect(gate).toBeLessThan(insert);
  });

  it("the three agent entry points are in-flight tracked with a finally release", () => {
    for (const [file, name] of [
      ["server/agent-runner.ts", "startAgentSessionInner"],
      ["server/agent-runner.ts", "sendUserMessageInner"],
      ["server/cc-dispatcher.ts", "dispatchSoleurGoInner"],
    ] as const) {
      const src = code(file);
      const call = idx(src, `await ${name}(`);
      expect(call, `${file} must call ${name}`).toBeGreaterThan(0);
      const before = src.slice(Math.max(0, call - 200), call);
      const after = src.slice(call, call + 200);
      expect(before).toMatch(/trackSessionStart\(\)/);
      expect(after).toMatch(/finally\s*\{\s*releaseStart\(\)/);
    }
  });

  it("repo/setup, repo/create, auto-sync-trigger, and ws-handler first-message register trackSessionStart BEFORE their gate with finally release", () => {
    const setup = code("app/api/repo/setup/route.ts");
    const setupTrack = idx(setup, "const releaseStart = trackSessionStart();");
    const setupGate = idx(setup, 'await quietWindowRefusal("repo-setup", user.id)');
    expect(setupTrack).toBeGreaterThan(0);
    expect(setupTrack).toBeLessThan(setupGate);
    // Both releases together (#14806): the start that is tracked, and the hold on the workspace's folder.
    expect(setup).toMatch(/\.finally\(\(\) => \{\s*releaseProvision\(\);\s*releaseStart\(\);\s*\}\);/);
    expect(setup).toMatch(/finally\s*\{\s*if \(!handedOffToBackground\) \{\s*releaseProvision\(\);\s*releaseStart\(\);\s*\}/);

    const create = code("app/api/repo/create/route.ts");
    const createTrack = idx(create, "const releaseStart = trackSessionStart();");
    const createGate = idx(create, 'await quietWindowRefusal("repo-create", userId)');
    expect(createTrack).toBeGreaterThan(0);
    expect(createTrack).toBeLessThan(createGate);
    expect(create).toMatch(/finally\s*\{\s*releaseStart\(\);/);

    const autoSync = code("server/auto-sync-trigger.ts");
    const autoTrack = idx(autoSync, "const releaseStart = (seams.trackSessionStart ?? quietWindow.trackSessionStart)();");
    const autoGate = idx(autoSync, "isRefused = await refused();");
    expect(autoTrack).toBeGreaterThan(0);
    expect(autoTrack).toBeLessThan(autoGate);
    expect(autoSync).toMatch(/finally\s*\{\s*releaseStart\(\);/);

    const ws = code("server/ws-handler.ts");
    const handleMsg = idx(ws, "export async function handleMessage(");
    expect(handleMsg).toBeGreaterThan(0);
    const wsTrack = idx(ws, "const releaseStart = trackSessionStart();", handleMsg);
    const wsGate = idx(ws, "await newAgentSessionsRefused({ userId })", handleMsg);
    const wsCreate = idx(ws, "await createConversation(", wsGate);
    const wsFinally = idx(ws, "releaseStart();", wsCreate);
    expect(wsTrack).toBeGreaterThan(handleMsg);
    expect(wsTrack).toBeLessThan(wsGate);
    expect(wsGate).toBeLessThan(wsCreate);
    expect(wsFinally).toBeGreaterThan(wsCreate);
  });

  it("ws-handler routes post-auth placement through applyInboundSessionRoute before auth_ok with zero fail-open fallback and exclusive lease/route callers", () => {
    const ws = code("server/ws-handler.ts");
    const setupWs = idx(ws, "export function setupWebSocket(");
    expect(setupWs).toBeGreaterThan(0);
    const callPlacement = idx(ws, "const placement = await applyInboundSessionRoute({", setupWs);
    const returnHandled = idx(ws, 'if (placement === "handled") return;', callPlacement);
    const sendAuthOk = idx(ws, 'ws.send(JSON.stringify({ type: "auth_ok" }));', setupWs);
    expect(callPlacement).toBeGreaterThan(setupWs);
    expect(returnHandled).toBeGreaterThan(callPlacement);
    expect(returnHandled).toBeLessThan(sendAuthOk);
    expect(ws).not.toMatch(/decision:\s*"local",\s*reason:\s*"cold"/);

    // Repo-wide exclusivity for resolveSessionRoute and readWorktreeLeaseHolder
    const routeCallers: Record<string, number> = {};
    const leaseHolderCallers: Record<string, number> = {};
    for (const dir of ["server", "app", "lib"]) {
      for (const rel of readdirSync(join(root, dir), { recursive: true }) as string[]) {
        if (!/\.(ts|tsx)$/.test(rel) || rel.includes("node_modules")) continue;
        const relPath = join(dir, rel);
        const c = code(relPath);
        const rc = (c.match(/\bresolveSessionRoute\(/g) ?? []).length;
        if (rc > 0) routeCallers[relPath] = rc;
        const lc = (c.match(/\breadWorktreeLeaseHolder\(/g) ?? []).length;
        if (lc > 0) leaseHolderCallers[relPath] = lc;
      }
    }
    expect(routeCallers).toEqual({
      "server/session-router.ts": 1,
      "server/ws-handler.ts": 1,
    });
    expect(leaseHolderCallers).toEqual({
      // #15006 (A1): pre-fetch lease check before bringCopyUpToSavedWork.
      "server/cc-dispatcher.ts": 1,
      "server/session-router.ts": 1,
      "server/worktree-write-lease.ts": 1,
    });
  });

  it("ws-handler never supersede-aborts a running session while paused: the bare abort is called only inside the helper", () => {
    const src = code("server/ws-handler.ts");
    const bare = src.match(/abortActiveSession\(userId, session\)/g) ?? [];
    const guarded = src.match(/await abortActiveSessionUnlessPaused\(userId, session\)/g) ?? [];
    expect(bare).toHaveLength(1);
    expect(guarded).toHaveLength(2);
  });

  it("every refusal gate passes the raw userId; auto-sync takes no argument; no refusal gate exists outside the pinned set", () => {
    const gates: Array<[string, RegExp, number]> = [
      ["server/cc-dispatcher.ts", /await newAgentSessionsRefused\(\{ userId \}\)/g, 1],
      ["server/agent-runner.ts", /await newAgentSessionsRefused\(\{ userId \}\)/g, 2],
      ["server/ws-handler.ts", /await newAgentSessionsRefused\(\{ userId \}\)/g, 1],
      ["server/ws-handler.ts", /await newAgentSessionsRefused\(\{ observe: true, userId \}\)/g, 1],
      ["server/cc-dispatcher.ts", /await newAgentSessionsRefused\(\{ observe: true, userId \}\)/g, 1],
      ["server/quiet-window-http.ts", /await newAgentSessionsRefused\(\{ userId \}\)/g, 1],
      // A warm turn whose leftover copy is replaced starts a new session (#14806).
      ["server/stale-workspace-copy.ts", /refuse: \(\) => newAgentSessionsRefused\(\{ userId \}\)/g, 1],
    ];
    for (const [f, re, n] of gates) {
      expect(code(f).match(re) ?? [], `${f} ${re}`).toHaveLength(n);
    }
    for (const f of [
      "server/cc-dispatcher.ts",
      "server/agent-runner.ts",
      "server/ws-handler.ts",
      "server/quiet-window-http.ts",
      "server/stale-workspace-copy.ts",
    ]) {
      expect(code(f), f).not.toMatch(/newAgentSessionsRefused\(\s*\)/);
    }
    expect(code("server/auto-sync-trigger.ts")).toMatch(/\.newAgentSessionsRefused\(\)/);
    expect(code("server/auto-sync-trigger.ts")).not.toMatch(/newAgentSessionsRefused\([^)]/);
    expect(code("app/api/repo/setup/route.ts")).toMatch(/quietWindowRefusal\("repo-setup", user\.id\)/);
    expect(code("app/api/repo/create/route.ts")).toMatch(/quietWindowRefusal\("repo-create", userId\)/);

    const expected: Record<string, number> = {
      "server/agent-runner.ts": 2,
      "server/auto-sync-trigger.ts": 1,
      "server/cc-dispatcher.ts": 2,
      "server/quiet-window-http.ts": 1,
      "server/quiet-window.ts": 1,
      "server/stale-workspace-copy.ts": 1,
      "server/ws-handler.ts": 2,
    };
    const found: Record<string, number> = {};
    for (const dir of ["server", "app", "lib", "components", "hooks"]) {
      for (const rel of readdirSync(join(root, dir), { recursive: true }) as string[]) {
        if (!/\.(ts|tsx)$/.test(rel) || rel.includes("node_modules")) continue;
        const n = (code(join(dir, rel)).match(/newAgentSessionsRefused\(/g) ?? []).length;
        if (n > 0) found[join(dir, rel)] = n;
      }
    }
    expect(found).toEqual(expected);
  });

  it("a first message is refused BEFORE createConversation (no empty active row, no held slot)", () => {
    const src = code("server/ws-handler.ts");
    const gate = idx(src, 'op: "refuse-first-message"');
    const create = idx(src, "await createConversation(");
    expect(gate).toBeGreaterThan(0);
    expect(gate).toBeLessThan(create);
  });

  it("repo/setup and repo/create refuse after auth and BEFORE any resolution, body read or clone", () => {
    const setup = code("app/api/repo/setup/route.ts");
    expect(idx(setup, "await quietWindowRefusal(")).toBeGreaterThan(0);
    expect(idx(setup, "await quietWindowRefusal(")).toBeLessThan(idx(setup, "resolveActiveWorkspace("));
    const create = code("app/api/repo/create/route.ts");
    expect(idx(create, "await quietWindowRefusal(")).toBeGreaterThan(0);
    expect(idx(create, "await quietWindowRefusal(")).toBeLessThan(idx(create, "request.json()"));
  });

  it("the connect-repo copy map carries the quiet-window code and the reconnect hook does not report it", () => {
    expect(read("components/connect-repo/failed-state.tsx")).toMatch(/\[QUIET_WINDOW_CODE\]:/);
    expect(code("components/repo/use-reconnect.ts")).toMatch(/refusal\?\.code === QUIET_WINDOW_CODE/);
  });

  it("every quiet-window breadcrumb logs at WARN (never info/debug/trace) with exact per-file counts and hashed user id only", () => {
    const expectedPerFile: Record<string, number> = {
      "server/agent-runner.ts": 2,
      "server/cc-dispatcher.ts": 2,
      "server/auto-sync-trigger.ts": 2,
      "server/quiet-window-http.ts": 2,
      "server/ws-handler.ts": 3,
    };
    const actualPerFile: Record<string, number> = {};
    for (const f of Object.keys(expectedPerFile)) {
      const src = code(f);
      // Zero info/debug/trace quiet-window logs anywhere (Vector app_container_warn_filter drops < 40).
      expect(src, `${f} must not log quiet-window below warn`).not.toMatch(
        /(?:log|logger)\.(?:info|debug|trace)\(\s*\{[\s\S]{0,160}?feature:\s*"quiet-window"/,
      );
      let fileCount = 0;
      for (const m of src.matchAll(/(?:log|logger)\.warn\(\s*\{[\s\S]{0,260}?feature:\s*"quiet-window"[\s\S]{0,260}?\}/g)) {
        fileCount += 1;
        const payload = m[0].replace(/hashUserId(?:Value)?\([^)]*\)/g, "");
        expect(payload, `${f}: ${payload}`).not.toMatch(/\buserId\b(?!Hash)/);
        expect(payload, `${f}: ${payload}`).not.toMatch(/\bconversationId\b/);
      }
      actualPerFile[f] = fileCount;
    }
    expect(actualPerFile).toEqual(expectedPerFile);

    // server/quiet-window.ts itself must never log below warn either.
    expect(code("server/quiet-window.ts")).not.toMatch(/\.(?:info|debug|trace)\(/);
  });
});
