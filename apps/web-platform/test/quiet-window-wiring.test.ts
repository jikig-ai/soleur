import { describe, it, expect } from "vitest";
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";

// #8211 — the reporter must be started at boot and cleared at shutdown, and
// the flag must be wired with its env mirror. A wiring regression here would
// leave the owner with no per-host read and no mirror, silently.
const root = join(__dirname, "..");
const read = (p: string) => readFileSync(join(root, p), "utf8");

describe("quiet-window wiring", () => {
  it("server/index.ts starts the reporter with both count sources and clears it on shutdown", () => {
    const src = read("server/index.ts");
    expect(src).toMatch(/startQuietWindowReporter\(\{/);
    expect(src).toMatch(/activeCcQueryCount\(\)/);
    expect(src).toMatch(/activeLegacySessionCount\(\)/);
    expect(src).toMatch(/clearInterval\(quietWindowReporterTimer\)/);
  });

  it("the flag is registered with the FLAG_NEW_SESSIONS_PAUSED mirror, default 0 in .env.example", () => {
    expect(read("lib/feature-flags/server.ts")).toMatch(
      /"new-sessions-paused":\s*"FLAG_NEW_SESSIONS_PAUSED"/,
    );
    expect(read(".env.example")).toMatch(/^FLAG_NEW_SESSIONS_PAUSED=0$/m);
  });

  it("the reporter payload and the gate are the only quiet-window emitters (no user-id field is ever passed to the reporter log)", () => {
    const src = read("server/quiet-window.ts");
    // The structured payload keys are a closed set of four.
    expect(src).toMatch(
      /agentSessionsLive:[\s\S]*ccQueries:[\s\S]*legacySessions:[\s\S]*newSessionsPaused:/,
    );
    // Scoped to the reporter half: the gate half above it takes the caller's id (exempt-account match)
    // and never prints it. Nothing from the counts interface onward may name a user or conversation.
    const reporter = src.slice(src.indexOf("export interface LiveAgentSessionCounts"));
    expect(reporter.length).toBeGreaterThan(0);
    expect(reporter).not.toMatch(/userId|conversationId/);
  });
});

// Source-level pins for the wiring review found missing. Comment-stripped so the prose that explains a
// gate cannot satisfy the assertion that guards it; anchored on call forms, ordered by index.
const code = (p: string) =>
  read(p)
    .replace(/\/\*[\s\S]*?\*\//g, "")
    .replace(/^\s*\/\/.*$/gm, "")
    .replace(/(^|[^:"'`])\/\/.*$/gm, "$1");
const idx = (s: string, needle: string, from = 0) => s.indexOf(needle, from);

describe("quiet-window gate ordering and coverage (review P2)", () => {
  it("sendUserMessage refuses BEFORE its own conversation read, message INSERT and status flip", () => {
    const src = code("server/agent-runner.ts");
    const start = idx(src, "async function sendUserMessageInner(");
    expect(start).toBeGreaterThan(0);
    const gate = idx(src, "await newAgentSessionsRefused({ userId })", start);
    const convRead = idx(src, 'getFreshTenantClient(userId)', start);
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

  it("ws-handler never supersede-aborts a running session while paused: the bare abort is called only inside the helper", () => {
    const src = code("server/ws-handler.ts");
    const bare = src.match(/abortActiveSession\(userId, session\)/g) ?? [];
    const guarded = src.match(/await abortActiveSessionUnlessPaused\(userId, session\)/g) ?? [];
    expect(bare).toHaveLength(1); // inside abortActiveSessionUnlessPaused itself
    expect(guarded).toHaveLength(2); // start_session and resume_session
  });

  it("every refusal gate passes the raw userId (the exempt account is matched there); auto-sync and the reporter never do", () => {
    const gates: Array<[string, RegExp, number]> = [
      ["server/cc-dispatcher.ts", /await newAgentSessionsRefused\(\{ userId \}\)/g, 1],
      ["server/agent-runner.ts", /await newAgentSessionsRefused\(\{ userId \}\)/g, 2],
      ["server/ws-handler.ts", /await newAgentSessionsRefused\(\{ userId \}\)/g, 1],
      ["server/ws-handler.ts", /await newAgentSessionsRefused\(\{ observe: true, userId \}\)/g, 1],
      // (#13891) the warm re-clone cold start: an observe read before closing an idle warm Query; it refuses nothing.
      ["server/cc-dispatcher.ts", /await newAgentSessionsRefused\(\{ observe: true, userId \}\)/g, 1],
      ["server/quiet-window-http.ts", /await newAgentSessionsRefused\(\{ userId \}\)/g, 1],
    ];
    for (const [f, re, n] of gates) {
      expect(code(f).match(re) ?? [], `${f} ${re}`).toHaveLength(n);
    }
    // No bare call survives at any consumer, so a gate cannot silently lose the exemption or keep it
    // while passing the wrong argument.
    for (const f of [
      "server/cc-dispatcher.ts",
      "server/agent-runner.ts",
      "server/ws-handler.ts",
      "server/quiet-window-http.ts",
    ]) {
      expect(code(f), f).not.toMatch(/newAgentSessionsRefused\(\s*\)/);
    }
    // Auto-sync stays refused for everyone, the exempt account included (a sync agent would be a second
    // session): its call takes no argument, and the route-level helpers pass the raw id, not a hash.
    expect(code("server/auto-sync-trigger.ts")).toMatch(/\.newAgentSessionsRefused\(\)/);
    expect(code("server/auto-sync-trigger.ts")).not.toMatch(/newAgentSessionsRefused\([^)]/);
    expect(code("app/api/repo/setup/route.ts")).toMatch(/quietWindowRefusal\("repo-setup", user\.id\)/);
    expect(code("app/api/repo/create/route.ts")).toMatch(/quietWindowRefusal\("repo-create", userId\)/);
  });

  it("no refusal gate exists outside the pinned set: every newAgentSessionsRefused( call site in the app, per file", () => {
    // A new gate (or a moved one) shows up here as a changed count, whatever argument it passes, so it cannot
    // join the fleet without a reviewer deciding whether it passes the caller's id.
    const expected: Record<string, number> = {
      "server/agent-runner.ts": 2,
      "server/auto-sync-trigger.ts": 1,
      "server/cc-dispatcher.ts": 2, // the start gate and the warm re-clone observe read (#13891)
      "server/quiet-window-http.ts": 1,
      "server/quiet-window.ts": 2, // the definition and the reporter's own observe read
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

  it("the reporter is wired to the right count sources (property pairing) and cleared inside the SIGTERM handler", () => {
    const src = code("server/index.ts");
    // A swap of the two sources still matches an unpaired regex; pair each property with its source.
    expect(src).toMatch(/ccQueries:\s*activeCcQueryCount\(\)/);
    expect(src).toMatch(/legacySessions:\s*activeLegacySessionCount\(\)/);
    const sigterm = idx(src, 'process.on("SIGTERM"');
    expect(sigterm).toBeGreaterThan(0);
    expect(idx(src, "clearInterval(quietWindowReporterTimer)")).toBeGreaterThan(sigterm);
  });

  it("every quiet-window breadcrumb carries a hashed user id only: no raw user id, no conversation id", () => {
    const files = [
      "server/agent-runner.ts",
      "server/cc-dispatcher.ts",
      "server/auto-sync-trigger.ts",
      "server/quiet-window-http.ts",
      "server/ws-handler.ts",
    ];
    let seen = 0;
    for (const f of files) {
      const src = code(f);
      for (const m of src.matchAll(/feature:\s*"quiet-window"[\s\S]{0,260}?\}/g)) {
        seen += 1;
        const payload = m[0].replace(/hashUserId(?:Value)?\([^)]*\)/g, "");
        expect(payload, `${f}: ${payload}`).not.toMatch(/\buserId\b(?!Hash)/);
        expect(payload, `${f}: ${payload}`).not.toMatch(/\bconversationId\b/);
      }
    }
    expect(seen).toBeGreaterThanOrEqual(7); // runner x2, cc, auto-sync, http helper, ws x2 (floor, never equality)
  });
});

