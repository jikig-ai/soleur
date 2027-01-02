// #11637 PR-3b2 Phase 6, Guard 12 (CTO R14, R22; CLO AC-B4, P14): the B-1 seam has no bypass. Production's seam refuses every
// session until PR-3c, there is no B-1 stub, and no tracked production file calls the chain spawn function except
// b1-seam.ts, once, behind the seam's admission. The posture resolver reads the flag once and records a refusal the notice
// hook can read; the per-session NO_PROXY drops exactly the entries an inject host matches (CTO Phase 6 fork 7).
import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

import ts from "typescript";
import { beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({
  flag: { on: false } as { on: boolean; subreason?: string },
  flagReads: 0,
  mirror: false,
  mirrorThrows: false,
  refusals: [] as Array<[string, string, unknown]>,
  spawns: 0,
  chainStage: "spawn-failed" as Extract<BrokerChainOutcome, { kind: "refused" }>["stage"],
  generation: 0,
  chainCap: false,
  flagThrows: false,
  configured: false,
  configuredThrows: false,
  notices: [] as Array<[string, string, unknown]>,
  errorReports: [] as unknown[][],
  warnReports: [] as unknown[][],
  b1Decision: { admit: false, condition: "store-absent" } as { admit: true } | { admit: false; condition: string },
  b1Reads: [] as Array<Record<string, unknown>>,
  b1Throws: false,
}));
vi.mock("@/server/credential-broker/b1-store", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/credential-broker/b1-store")>()),
  readB1Admission: vi.fn(async (q: Record<string, unknown>) => {
    h.b1Reads.push(q);
    if (h.b1Throws) throw new Error("synthetic b1-store fault");
    return h.b1Decision;
  }),
}));
vi.mock("@/server/credential-broker/flag", () => ({
  resolveCredentialBrokerFlag: vi.fn(async () => {
    h.flagReads += 1;
    if (h.flagThrows) throw new Error("synthetic flag reader fault");
    return h.flag;
  }),
  credentialBrokerMirrorOn: () => {
    if (h.mirrorThrows) throw new Error("synthetic mirror read fault");
    return h.mirror;
  },
}));
vi.mock("@/lib/feature-flags/server", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/lib/feature-flags/server")>()),
  flagsmithClientConfigured: () => {
    if (h.configuredThrows) throw new Error("synthetic flagsmithConfigured fault");
    return h.configured;
  },
}));
// CTO R2: the unreadable-flag report, debounced as the real mirrors are (one claim per key and class).
vi.mock("@/server/observability", async (importOriginal) => {
  const claimed = new Set<string>();
  const claim = (k: string, c: string) => (claimed.has(`${k}:${c}`) ? false : (claimed.add(`${k}:${c}`), true));
  return {
    ...(await importOriginal<typeof import("@/server/observability")>()),
    mirrorWithDebounce: (...a: unknown[]) => {
      if (claim(a[2] as string, a[3] as string)) h.errorReports.push(a);
    },
    mirrorWarnWithDebounce: (...a: unknown[]) => {
      if (claim(a[2] as string, a[3] as string)) h.warnReports.push(a);
    },
    __resetMirrorDebounceForTests: () => claimed.clear(),
  };
});
vi.mock("@/server/egress-chain", () => ({
  refuseEgressChain: (c: string, stage: string, extra?: unknown, notice?: unknown) => {
    h.generation += 1;
    h.refusals.push([c, stage, extra]);
    h.notices.push([c, stage, notice]);
  },
  egressChainStatus: () => ({ generation: h.generation, state: "ended", cause: "refused", stage: null, ...(h.chainCap ? { chainCap: true as const } : {}) }),
  spawnEgressChain: vi.fn(async () => {
    h.spawns += 1;
    return { ok: false, stage: h.chainStage };
  }),
}));

import type { BrokerChainOutcome } from "@/server/credential-broker/b1-seam";
import {
  B1_REFUSAL_CONDITIONS,
  b1Admit,
  BROKER_LIVE_PROMPT_ADDENDUM as SEAM_ADDENDUM,
  PRE_SPAWN_STEPS,
  brokerFlagReadsOff,
  brokerSessionNoProxy,
  brokerSpawnInput,
  readBrokerFlagForDispatch,
  resolveBrokerPosture,
  __sessionScopeOrRefuseForTests as sessionScopeOrRefuse,
  startBrokerChain,
  verifyBrokerMirrorBootPosture,
} from "@/server/credential-broker/b1-seam";
import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";
import { BROKER_TOKEN_PERMISSIONS } from "@/server/credential-broker/session-scope";
import { BROKER_LIVE_PROMPT_ADDENDUM } from "@/server/credential-broker/vend-agent-text";
import { __resetMirrorDebounceForTests } from "@/server/observability";
import { noProxyMatches, WEB_EGRESS_NO_PROXY } from "@/server/sandbox-network-access";
import { stripComments } from "../approval/source-scan";

const APP = join(__dirname, "..", "..");
const SEAM = "server/credential-broker/b1-seam.ts";
const CONV = "11111111-1111-4111-8111-111111111111";
const WS = "22222222-2222-4222-8222-222222222222";
const USER = "33333333-3333-4333-8333-333333333333";
const session = (over: Record<string, unknown> = {}) => ({
  conversationId: CONV,
  workspaceId: WS,
  requesterUserId: USER,
  repoUrl: "https://github.com/acme/widgets",
  installationId: 4242,
  repoNotConnected: false,
  ...over,
});

/** A default-branch reader for the rows that do not look at the branch (#14893). When it is read has its own row below. */
const noBranchRead = async (): Promise<string | null> => null;

beforeEach(() => {
  h.flag = { on: false, subreason: "off" };
  h.flagReads = 0;
  h.mirror = false;
  h.mirrorThrows = false;
  h.flagThrows = false;
  h.configured = false;
  h.configuredThrows = false;
  h.refusals.length = 0;
  h.notices.length = 0;
  h.errorReports.length = 0;
  h.warnReports.length = 0;
  h.spawns = 0;
  h.chainStage = "spawn-failed";
  h.chainCap = false;
  h.b1Decision = { admit: false, condition: "store-absent" };
  h.b1Reads.length = 0;
  h.b1Throws = false;
  __resetMirrorDebounceForTests();
});

describe("the production seam delegates to b1-store with closed refusal conditions (Guard 12 / AC-L10)", () => {
  it("exports the exact 7-member closed B1_REFUSAL_CONDITIONS and delegates to readB1Admission with B11_NOTICE_VERSION", async () => {
    expect(B1_REFUSAL_CONDITIONS).toEqual([
      "store-absent",
      "store-unreadable",
      "workspace-not-listed",
      "no-members",
      "non-personnel-member",
      "notice-missing",
      "repo-not-allowlisted",
    ]);
    for (const workspaceId of [WS, "", "00000000-0000-4000-8000-000000000000", ...Array.from({ length: 16 }, () => randomUUID())]) {
      await expect(b1Admit({ workspaceId, requesterUserId: USER, repositories: ["acme/widgets"] })).resolves.toEqual({
        admit: false,
        condition: "store-absent",
      });
    }
    expect(h.b1Reads[0]).toEqual({
      workspaceId: WS,
      requesterUserId: USER,
      repositories: ["acme/widgets"],
      expectedNoticeVersion: "b11-v4",
    });
  });

  it("the seam has no admitting literal, takes one parameter, and reads no environment, global or Supabase directly (Guard 1)", () => {
    const src = readFileSync(join(APP, SEAM), "utf8");
    const sf = ts.createSourceFile(SEAM, src, ts.ScriptTarget.Latest, true);
    const fn = sf.statements.find((s): s is ts.FunctionDeclaration => ts.isFunctionDeclaration(s) && s.name?.text === "b1Admit");
    expect(fn).toBeDefined();
    expect(fn!.parameters).toHaveLength(1);
    const body = fn!.body!.getText(sf);
    expect(body).not.toMatch(/admit\s*:\s*true/);
    expect(src).not.toMatch(/(?<!readonly )admit\s*:\s*true/);
    expect(src).not.toMatch(/process\.env|globalThis|process\.argv|readFileSync|createServiceClient|supabase/);
  });

  it("Guard 1 mutation row 1: a process.env or globalThis bypass returning { admit: true } in b1-seam.ts or b1-store.ts is caught", () => {
    const hasStub = (text: string) => /process\.env|globalThis|process\.argv/.test(text);
    const seamSrc = readFileSync(join(APP, SEAM), "utf8");
    const storeSrc = readFileSync(join(APP, "server/credential-broker/b1-store.ts"), "utf8");
    expect(hasStub(seamSrc)).toBe(false);
    expect(hasStub(storeSrc)).toBe(false);
    expect(hasStub(`${seamSrc}\nif (process.env.ALLOW_B1_STUB) return { admit: true };`)).toBe(true);
    expect(hasStub(`${storeSrc}\nif ((globalThis as any).__b1Stub) return { admit: true };`)).toBe(true);
  });
});

// CTO R1 (review D1) & Gate A-1: the dispatcher reads the flag once, in its cold-dispatch Promise.all, for every repo-lifecycle
// session; zero DB reads occur when the flag reads off, or reads on with web access off. An unreadable flag at mirror 1 asks the store (P-1).
describe("the cold-dispatch posture", () => {
  const ON = { on: true } as const;
  /** The default-branch read (#14893): every call recorded, answering `Trunk` unless a test says otherwise. */
  const readDefaultBranch = vi.fn(async (_installationId: number, _repository: string): Promise<string | null> => "Trunk");
  beforeEach(() => {
    readDefaultBranch.mockReset().mockResolvedValue("Trunk");
  });
  const reads = (flag: { on: boolean; subreason?: string }, webEntitled = true) => ({ flag: flag as never, webEntitled, readDefaultBranch });

  // #14893: the scope carries the default branch, read once at admission and nowhere else.
  it("admitted: the default branch is read once, for the session's installation and repository, and the scope carries it", async () => {
    h.b1Decision = { admit: true };
    const p = await resolveBrokerPosture(session(), reads(ON));
    expect(readDefaultBranch.mock.calls).toEqual([[4242, "acme/widgets"]]);
    if (p.kind !== "admitted") throw new Error("expected admitted");
    expect(p.admission.scope.defaultBranch).toBe("Trunk");
    expect(brokerSpawnInput(p.admission, {} as never).session.defaultBranch).toBe("Trunk");
  });

  it.each<[string, () => Promise<string | null>]>([
    ["answers null", async () => null],
    ["throws", async () => { throw new Error("synthetic github fault"); }],
    ["answers a name with a space", async () => "a b"],
  ])("admitted: a default-branch read that %s leaves it unknown, and the session keeps its reads", async (_n, read) => {
    h.b1Decision = { admit: true };
    readDefaultBranch.mockImplementation(read);
    const p = await resolveBrokerPosture(session(), reads(ON));
    if (p.kind !== "admitted") throw new Error("expected admitted");
    expect(p.admission.scope.defaultBranch).toBeNull();
    expect(brokerSpawnInput(p.admission, {} as never).session.defaultBranch).toBeNull();
    expect(h.refusals).toEqual([]);
  });

  it("no default-branch read without an admission: flag off, web off, B-1 refused, no scope", async () => {
    await resolveBrokerPosture(session(), reads({ on: false, subreason: "off" }));
    await resolveBrokerPosture(session(), reads(ON, false));
    await resolveBrokerPosture(session(), reads(ON));
    h.b1Decision = { admit: true };
    await resolveBrokerPosture(session({ repoUrl: null, installationId: null }), reads(ON));
    expect(h.refusals.map(([, stage]) => stage)).toEqual(["web-off", "b1-refused", "scope-empty"]);
    expect(readDefaultBranch).not.toHaveBeenCalled();
  });

  it("flag off: off, zero DB reads, nothing recorded (Gate A-1)", async () => {
    await expect(resolveBrokerPosture(session(), reads({ on: false, subreason: "off" }))).resolves.toEqual({ kind: "off" });
    expect(h.flagReads).toBe(0);
    expect(h.b1Reads).toHaveLength(0);
    expect(h.refusals).toEqual([]);
  });

  it.each(["read-failed", "fell-back", "no-workspace"])("flag unresolvable (%s), mirror 0: off, zero DB reads", async (subreason) => {
    await expect(resolveBrokerPosture(session(), reads({ on: false, subreason }))).resolves.toEqual({ kind: "off" });
    expect(h.b1Reads).toHaveLength(0);
    expect(h.refusals).toEqual([]);
  });

  // #13946 (P-1, P-2, Q8), Guard 2: an unreadable flag at mirror 1. Only the store's own "workspace-not-listed", for a well-formed
  // id, keeps today's session; every other answer refuses, and none admits. The refusals come from B1_REFUSAL_CONDITIONS, so a
  // condition added there gets a row here that expects a refusal.
  describe.each(["read-failed", "fell-back"] as const)("flag unreadable (%s)", (subreason) => {
    const unreadable = (over: Record<string, unknown> = {}, webEntitled = true) =>
      resolveBrokerPosture(session(over), reads({ on: false, subreason }, webEntitled));
    const expectRefused = (p: unknown, storeReads: number) => {
      expect(p).toEqual({ kind: "refused", stage: "flag-unreadable", generation: h.generation });
      // The store's condition is not recorded: the refusal carries the session and the stage only (CLO condition, r3).
      expect(h.refusals).toEqual([[CONV, "flag-unreadable", undefined]]);
      expect(h.errorReports).toHaveLength(1);
      expect(h.warnReports).toEqual([]);
      expect(h.b1Reads).toHaveLength(storeReads);
      expect(h.flagReads).toBe(0);
      expect(readDefaultBranch).not.toHaveBeenCalled();
      expect(h.spawns).toBe(0);
    };

    it.each([[true], [false]])("mirror 0 or unreadable (web access %s): off, and the store is never asked", async (web) => {
      h.b1Decision = { admit: true };
      await expect(unreadable({}, web)).resolves.toEqual({ kind: "off" });
      h.mirrorThrows = true;
      await expect(unreadable({}, web)).resolves.toEqual({ kind: "off" });
      expect(h.b1Reads).toEqual([]);
      expect(h.refusals).toEqual([]);
      expect(h.errorReports).toEqual([]);
    });

    it.each([["user-1"], [""], [`${WS}0`], [` ${WS}`]])("mirror 1, a malformed workspace id (%j): refused, and the store is not asked", async (workspaceId) => {
      h.mirror = true;
      h.b1Decision = { admit: false, condition: "workspace-not-listed" };
      expectRefused(await unreadable({ workspaceId }), 0);
    });

    it.each([[true], [false]])("mirror 1, not listed (web access %s): off, one store read, no error event", async (web) => {
      h.mirror = true;
      h.b1Decision = { admit: false, condition: "workspace-not-listed" };
      await expect(unreadable({}, web)).resolves.toEqual({ kind: "off" });
      expect(h.b1Reads).toEqual([
        { workspaceId: WS, requesterUserId: USER, repositories: ["acme/widgets"], expectedNoticeVersion: "b11-v4" },
      ]);
      expect(h.refusals).toEqual([]);
      expect(h.errorReports).toEqual([]);
      expect(h.warnReports).toEqual([]);
      expect(readDefaultBranch).not.toHaveBeenCalled();
    });

    it("mirror 1, not listed, no repository connected: off (the store is asked with an empty list)", async () => {
      h.mirror = true;
      h.b1Decision = { admit: false, condition: "workspace-not-listed" };
      await expect(unreadable({ repoUrl: null, installationId: null, repoNotConnected: true })).resolves.toEqual({ kind: "off" });
      expect(h.b1Reads).toMatchObject([{ repositories: [] }]);
    });

    it.each(B1_REFUSAL_CONDITIONS.filter((c) => c !== "workspace-not-listed"))("mirror 1, the store answers %s: refused", async (condition) => {
      h.mirror = true;
      h.b1Decision = { admit: false, condition };
      expectRefused(await unreadable(), 1);
    });

    it.each([[true], [false]])("mirror 1, the store admits (web access %s): refused, never admitted", async (web) => {
      h.mirror = true;
      h.b1Decision = { admit: true };
      expectRefused(await unreadable({}, web), 1);
    });

    it("mirror 1, the store throws: refused", async () => {
      h.mirror = true;
      h.b1Throws = true;
      expectRefused(await unreadable(), 1);
    });
  });

  it("flag off, mirror 1: off (the mirror alone never refuses a definite off, and never turns anything on)", async () => {
    h.mirror = true;
    await expect(resolveBrokerPosture(session(), reads({ on: false, subreason: "off" }))).resolves.toEqual({ kind: "off" });
    await expect(resolveBrokerPosture(session(), reads({ on: false, subreason: "no-workspace" }))).resolves.toEqual({ kind: "off" });
    expect(h.b1Reads).toHaveLength(0);
  });

  it("flag on, web access off (or its read blipped false): refused web-off before the seam, zero DB reads", async () => {
    const p = await resolveBrokerPosture(session(), reads(ON, false));
    expect(p).toEqual({ kind: "refused", stage: "web-off", generation: h.generation });
    expect(h.refusals).toEqual([[CONV, "web-off", undefined]]);
    expect(h.b1Reads).toHaveLength(0);
    expect(h.spawns).toBe(0);
  });

  it("flag on: B-1 refused, mirrored with only the workspace id and the condition name, with the tombstone's generation", async () => {
    const p = await resolveBrokerPosture(session(), reads(ON));
    expect(p).toEqual({ kind: "refused", stage: "b1-refused", generation: h.generation });
    expect(h.refusals).toEqual([[CONV, "b1-refused", { workspaceId: WS, condition: "store-absent" }]]);
    expect(h.flagReads).toBe(0);
    expect(h.b1Reads).toHaveLength(1);
    expect(h.spawns).toBe(0);
  });

  it("flag on: the seam is consulted before the scope (unlisted workspace with no repository still reads b1-refused)", async () => {
    const p = await resolveBrokerPosture(session({ repoUrl: null, installationId: null, repoNotConnected: true }), reads(ON));
    expect(p).toMatchObject({ kind: "refused", stage: "b1-refused" });
    expect(h.notices.at(-1)).toEqual([CONV, "b1-refused", undefined]);
  });

  it("flag on: listed eligible workspace with no repository connected preserves scope-empty and repoNotConnected marker", async () => {
    h.b1Decision = { admit: true };
    const p = await resolveBrokerPosture(session({ repoUrl: null, installationId: null, repoNotConnected: true }), reads(ON));
    expect(p).toMatchObject({ kind: "refused", stage: "scope-empty" });
    expect(h.notices.at(-1)).toEqual([CONV, "scope-empty", { repoNotConnected: true }]);
  });

  it("flag on: listed eligible workspace with valid scope issues single-use admission spendable once by startBrokerChain", async () => {
    h.b1Decision = { admit: true };
    const p = await resolveBrokerPosture(session(), reads(ON));
    expect(p.kind).toBe("admitted");
    if (p.kind !== "admitted") throw new Error("expected admitted");
    expect(p.admission.scope.repositories).toEqual(["acme/widgets"]);
    // First spend reaches no-channel-deps (passing admission check); second spend fails at admission check (single-use).
    const first = await startBrokerChain(p.admission, { spawnForwarder: vi.fn(), armForwarder: vi.fn() });
    expect(first).toMatchObject({ kind: "refused", stage: "spawn-failed" });
    expect(h.refusals.at(-1)).toEqual([CONV, "spawn-failed", { step: "no-channel-deps" }]);
    const second = await startBrokerChain(p.admission, { spawnForwarder: vi.fn(), armForwarder: vi.fn(), channelDepsFactory: vi.fn() });
    expect(second).toMatchObject({ kind: "refused", stage: "spawn-failed" });
    expect(h.refusals.at(-1)).toEqual([CONV, "spawn-failed", { step: "admission" }]);
  });

  // CPO P6-d (#13946): a conversation refused at flag-unreadable must not stay wedged once Flagsmith answers.
  // Drive the flag transition through readBrokerFlagForDispatch (covering both thrown reads and fell-back) and
  // test recovery to off and admitted independently, including spending the recovered admission via startBrokerChain.
  it.each(["read-failed", "fell-back"] as const)(
    "CPO P6-d: after flag-unreadable (%s) refusal at mirror 1, next cold dispatch resolves fresh off posture once Flagsmith answers",
    async (subreason) => {
      h.mirror = true;
      if (subreason === "read-failed") h.flagThrows = true;
      else h.flag = { on: false, subreason: "fell-back" };

      const failedFlag = await readBrokerFlagForDispatch(WS);
      const first = await resolveBrokerPosture(session(), { flag: failedFlag, webEntitled: true, readDefaultBranch: noBranchRead });
      expect(first).toEqual({ kind: "refused", stage: "flag-unreadable", generation: h.generation });
      expect(h.refusals).toHaveLength(1);

      // Flagsmith answers definite off -> fresh kind: "off", zero additional refusals.
      h.flagThrows = false;
      h.flag = { on: false, subreason: "off" };
      const recoveredFlag = await readBrokerFlagForDispatch(WS);
      const recoveredOff = await resolveBrokerPosture(session(), { flag: recoveredFlag, webEntitled: true, readDefaultBranch: noBranchRead });
      expect(recoveredOff).toEqual({ kind: "off" });
      expect(h.refusals).toHaveLength(1);
    },
  );

  it.each(["read-failed", "fell-back"] as const)(
    "CPO P6-d: after flag-unreadable (%s) refusal at mirror 1, next cold dispatch resolves fresh admitted posture and spends admission via startBrokerChain",
    async (subreason) => {
      h.mirror = true;
      if (subreason === "read-failed") h.flagThrows = true;
      else h.flag = { on: false, subreason: "fell-back" };

      const failedFlag = await readBrokerFlagForDispatch(WS);
      const first = await resolveBrokerPosture(session(), { flag: failedFlag, webEntitled: true, readDefaultBranch: noBranchRead });
      expect(first).toEqual({ kind: "refused", stage: "flag-unreadable", generation: h.generation });
      expect(h.refusals).toHaveLength(1);

      // Flagsmith answers on for a B-1-admitted workspace -> fresh kind: "admitted" spendable into spawnEgressChain.
      h.flagThrows = false;
      h.flag = { on: true };
      h.b1Decision = { admit: true };
      const recoveredFlag = await readBrokerFlagForDispatch(WS);
      const recovered = await resolveBrokerPosture(session(), { flag: recoveredFlag, webEntitled: true, readDefaultBranch: noBranchRead });
      expect(recovered.kind).toBe("admitted");
      expect(h.refusals).toHaveLength(1);
      if (recovered.kind !== "admitted") throw new Error("expected admitted");

      const prevPepper = process.env.SENTRY_USERID_PEPPER;
      process.env.SENTRY_USERID_PEPPER = "synthesized-test-pepper-value";
      try {
        await startBrokerChain(recovered.admission, {
          spawnForwarder: vi.fn(async () => ({ token: "tok", port: 41234 })),
          armForwarder: vi.fn(async () => {}),
          channelDepsFactory: vi.fn(() => ({}) as never),
        });
      } finally {
        if (prevPepper === undefined) delete process.env.SENTRY_USERID_PEPPER;
        else process.env.SENTRY_USERID_PEPPER = prevPepper;
      }
      expect(h.spawns).toBe(1);
    },
  );

  // #13946 item 4 (CTO T6): the dispatcher picks the prompt section from this stage, so the seam must not collapse it.
  it("the stage the chain refused with reaches the dispatcher unchanged, with the tombstone's generation", async () => {
    h.chainStage = "repository-fork-network";
    h.generation = 7;
    h.b1Decision = { admit: true };
    const p = await resolveBrokerPosture(session(), reads(ON));
    if (p.kind !== "admitted") throw new Error("expected admitted");
    vi.stubEnv("SENTRY_USERID_PEPPER", "synthesized-test-pepper-value");
    try {
      const out = await startBrokerChain(p.admission, {
        spawnForwarder: vi.fn(async () => ({ token: "tok", port: 41234 })),
        armForwarder: vi.fn(async () => {}),
        channelDepsFactory: vi.fn(() => ({}) as never),
      });
      expect(out).toEqual({ kind: "refused", stage: "repository-fork-network", generation: 7 });
      expect(h.spawns).toBe(1);
    } finally {
      vi.unstubAllEnvs();
    }
  });

  // #11637: the cap's marker is on the tombstone only; the outcome hands it to the dispatcher's prompt section.
  it.each([[true, { chainCap: true }], [false, {}]] as const)("a start refused with the chainCap marker %s: the outcome says so", async (chainCap, extra) => {
    h.b1Decision = { admit: true };
    const p = await resolveBrokerPosture(session(), reads(ON));
    if (p.kind !== "admitted") throw new Error("expected admitted");
    h.chainCap = chainCap;
    vi.stubEnv("SENTRY_USERID_PEPPER", "synthesized-test-pepper-value");
    let out: BrokerChainOutcome;
    try {
      out = await startBrokerChain(p.admission, {
        spawnForwarder: vi.fn(async () => ({ token: "tok", port: 41234 })),
        armForwarder: vi.fn(async () => {}),
        channelDepsFactory: vi.fn(() => ({}) as never),
      });
    } finally {
      vi.unstubAllEnvs();
    }
    expect(h.spawns).toBe(1);
    expect(out).toEqual({ kind: "refused", stage: "spawn-failed", generation: h.generation, ...extra });
  });
});

describe("the gated spawn (Guard 12 row 2)", () => {
  it("a forged admission spawns nothing and refuses spawn-failed", async () => {
    const forged = Object.freeze({ ...session(), scope: { repositories: ["acme/widgets"], tokenRepositoryNames: ["widgets"] } });
    const deps = { spawnForwarder: vi.fn(), armForwarder: vi.fn(), channelDepsFactory: vi.fn() };
    const out = await startBrokerChain(forged as never, deps as never);
    expect(out).toMatchObject({ kind: "refused", stage: "spawn-failed" });
    // The pre-spawn refusal names its step (a closed-set token, never error text; observability P3-1, CLO L28c).
    expect(h.refusals.at(-1)).toEqual([CONV, "spawn-failed", { step: "admission" }]);
    expect(h.spawns).toBe(0);
    expect(deps.spawnForwarder).not.toHaveBeenCalled();
    expect(deps.channelDepsFactory).not.toHaveBeenCalled();
  });
});

// Review TD P2-2: the scoped mint's arguments. `startBrokerChain` passes the builder's result, unchanged, as the one argument of
// the one spawn call; the builder takes the permissions by identity and the token repository names, never the full names.
describe("the chain's spawn input (TD P2-2)", () => {
  const admission = Object.freeze({
    ...session(),
    scope: Object.freeze({ repositories: Object.freeze(["acme/widgets", "acme/gadgets"]), tokenRepositoryNames: Object.freeze(["widgets", "gadgets"]), defaultBranch: "Trunk" }),
  });
  const parts = () => ({
    binding: { sessionId: "s-1", workspaceId: WS, conversationId: CONV, requesterUserId: USER },
    subkey: Buffer.alloc(32, 7),
    brokerPlaceholder: `soleur-stand-in-${"cd".repeat(16)}`,
    forwarderPort: 41000,
    armForwarder: vi.fn(),
    channel: {} as never,
  });

  it("permissions are BROKER_TOKEN_PERMISSIONS by identity (a widened copy is red)", () => {
    expect(brokerSpawnInput(admission as never, parts()).permissions).toBe(BROKER_TOKEN_PERMISSIONS);
  });

  it("the mint posts the token repository names; the full names are only the readback allowlist and the session's", () => {
    const p = parts();
    const input = brokerSpawnInput(admission as never, p);
    expect(input.tokenRepositoryNames).toBe(admission.scope.tokenRepositoryNames);
    expect(input.tokenRepositoryNames).toEqual(["widgets", "gadgets"]);
    expect(input.repositories).toBe(admission.scope.repositories);
    expect(input).toEqual({
      conversationId: CONV,
      installationId: 4242,
      repositories: ["acme/widgets", "acme/gadgets"],
      tokenRepositoryNames: ["widgets", "gadgets"],
      permissions: BROKER_TOKEN_PERMISSIONS,
      session: { binding: p.binding, repositories: ["acme/widgets", "acme/gadgets"], defaultBranch: "Trunk", credentialStandIn: p.brokerPlaceholder },
      subkey: p.subkey,
      forwarderPort: 41000,
      armForwarder: p.armForwarder,
      channel: p.channel,
    });
  });

  it("startBrokerChain's one spawn call passes the builder's result as its only argument", () => {
    const src = readFileSync(join(APP, SEAM), "utf8");
    const sf = ts.createSourceFile(SEAM, src, ts.ScriptTarget.Latest, true);
    const calls: ts.CallExpression[] = [];
    const visit = (n: ts.Node) => {
      if (ts.isCallExpression(n) && ts.isIdentifier(n.expression) && n.expression.text === "spawnEgressChain") calls.push(n);
      ts.forEachChild(n, visit);
    };
    visit(sf);
    expect(calls).toHaveLength(1);
    const args = calls[0]!.arguments;
    expect(args).toHaveLength(1);
    const arg = args[0]!;
    expect(ts.isCallExpression(arg) && ts.isIdentifier(arg.expression) && arg.expression.text === "brokerSpawnInput").toBe(true);
    expect((arg as ts.CallExpression).arguments[0]!.getText(sf)).toBe("admission");
  });
});

// CTO R8: the scope-empty tombstone carries the "repository not connected" marker only when the dispatcher read the repository as
// not connected on a clean read, so the notice and the prompt's GH_NO_NETWORK section cannot disagree. The marker rides the
// refusal's fourth argument (the notice), never the reported extra.
describe("the scope check after the seam (CTO R8)", () => {
  it("a connected repository with no installation: scope-empty, no marker", () => {
    expect(sessionScopeOrRefuse(session({ installationId: null }))).toMatchObject({ kind: "refused", stage: "scope-empty" });
    expect(h.refusals).toEqual([[CONV, "scope-empty", undefined]]);
    expect(h.notices).toEqual([[CONV, "scope-empty", { repoNotConnected: false }]]);
  });

  it("a URL that is not GitHub (repoNotConnected false): scope-empty, no marker", () => {
    expect(sessionScopeOrRefuse(session({ repoUrl: "https://gitlab.com/acme/widgets" }))).toMatchObject({ kind: "refused", stage: "scope-empty" });
    expect(h.notices).toEqual([[CONV, "scope-empty", { repoNotConnected: false }]]);
  });

  it("no repository on a clean read (repoNotConnected true): scope-empty with the marker", () => {
    expect(sessionScopeOrRefuse(session({ repoUrl: null, installationId: null, repoNotConnected: true }))).toMatchObject({ kind: "refused", stage: "scope-empty" });
    expect(h.refusals).toEqual([[CONV, "scope-empty", undefined]]);
    expect(h.notices).toEqual([[CONV, "scope-empty", { repoNotConnected: true }]]);
  });

  it("a scope: returned with the narrowed installation id, nothing recorded, and no admission (it is not a spawnable admission)", async () => {
    const r = sessionScopeOrRefuse(session());
    expect(r).toEqual({
      scope: { repositories: ["acme/widgets"], tokenRepositoryNames: ["widgets"], permissions: BROKER_TOKEN_PERMISSIONS, defaultBranch: null },
      installationId: 4242,
    });
    expect(h.refusals).toEqual([]);
    if ("kind" in r) throw new Error("expected a scope");
    const out = await startBrokerChain({ ...session(), scope: r.scope } as never, { spawnForwarder: vi.fn(), armForwarder: vi.fn(), channelDepsFactory: vi.fn() } as never);
    expect(out).toMatchObject({ kind: "refused", stage: "spawn-failed" });
    expect(h.spawns).toBe(0);
  });

  // Review fr2 TS2-1 / AR2-1 (CTO fr2 R6): the scope check can dispose a live chain as `superseded` (it records a refusal), so
  // it is not exported; the test seam is `__sessionScopeOrRefuseForTests`, and no other server file names it.
  it("no file under server/ other than b1-seam.ts names sessionScopeOrRefuse", () => {
    const named = trackedProductionSources()
      .filter((s) => s.file.startsWith("server/") && s.text.includes("sessionScopeOrRefuse"))
      .map((s) => s.file);
    expect(named).toEqual([SEAM]);
    const seam = readFileSync(join(APP, SEAM), "utf8");
    expect(seam).not.toMatch(/export (async )?function sessionScopeOrRefuse\b/);
    expect(seam).toContain("export const __sessionScopeOrRefuseForTests = sessionScopeOrRefuse;");
  });

  it("no other stage passes the marker", async () => {
    h.mirror = true;
    await resolveBrokerPosture(session({ repoNotConnected: true }), { flag: { on: false, subreason: "fell-back" } as never, webEntitled: true, readDefaultBranch: noBranchRead });
    await resolveBrokerPosture(session({ repoNotConnected: true }), { flag: { on: true }, webEntitled: false, readDefaultBranch: noBranchRead });
    await resolveBrokerPosture(session({ repoNotConnected: true }), { flag: { on: true }, webEntitled: true, readDefaultBranch: noBranchRead });
    expect(h.notices.map(([, st, n]) => [st, n])).toEqual([
      ["flag-unreadable", undefined],
      ["web-off", undefined],
      ["b1-refused", undefined],
    ]);
  });
});

// Review TD-N2: the dispatcher's flag leg maps a throw to read-failed, so with the mirror at 1 a throwing reader still refuses (unless the store says that the workspace is not listed, P-1).
describe("the cold-dispatch flag read (TD-N2)", () => {
  it("a throw from the flag reader is read-failed, never off", async () => {
    h.flagThrows = true;
    await expect(readBrokerFlagForDispatch(WS)).resolves.toEqual({ on: false, subreason: "read-failed" });
  });

  it("a throw with the mirror at 1: the posture of a workspace that may be listed is flag-unreadable, never off (no unscoped mint)", async () => {
    h.flagThrows = true;
    h.mirror = true;
    const flag = await readBrokerFlagForDispatch(WS);
    await expect(resolveBrokerPosture(session(), { flag, webEntitled: true, readDefaultBranch: noBranchRead })).resolves.toMatchObject({ kind: "refused", stage: "flag-unreadable" });
  });
});

// CTO R2 (amended by CTO fr2 R2): an unreadable flag read reports once per process per mirror value per subreason per debounce
// window (tags `mirror` and `subreason`), with no workspace or conversation
// id: error level for a session refused at mirror 1 (a workspace the store does not list reports nothing), a warn for a failed read at mirror 0 (a swallowed
// exception), nothing for a fell-back read at mirror 0 (the Flagsmith reader already warns, or no Flagsmith is configured).
describe("the unreadable-flag report (CTO R2)", () => {
  const unreadable = (subreason: string) => resolveBrokerPosture(session(), { flag: { on: false, subreason } as never, webEntitled: true, readDefaultBranch: noBranchRead });

  it("mirror 1 with no Flagsmith client: one error-level report naming the subreason and flagsmith_configured false, no id", async () => {
    h.mirror = true;
    await unreadable("fell-back");
    expect(h.warnReports).toEqual([]);
    expect(h.errorReports).toHaveLength(1);
    const [err, ctx, key, cls] = h.errorReports[0]!;
    expect(err).toBeNull();
    expect(ctx).toMatchObject({
      feature: "egress-chain",
      op: "flag-unreadable",
      fingerprint: ["egress-chain-flag-unreadable", "mirror-1", "fell-back"],
    });
    expect((ctx as { extra: object }).extra).toEqual({ flagsmith_configured: false });
    expect((ctx as { tags: object }).tags).toEqual({ mirror: "1", subreason: "fell-back" });
    expect(cls).toBe("egress-chain-flag-unreadable:mirror-1:fell-back");
    expect(typeof key).toBe("string");
    for (const id of [CONV, WS, USER]) expect(JSON.stringify(h.errorReports[0])).not.toContain(id);
  });

  it("mirror 1 with a Flagsmith client configured: flagsmith_configured true", async () => {
    h.mirror = true;
    h.configured = true;
    await unreadable("read-failed");
    expect((h.errorReports[0]![1] as { extra: object }).extra).toEqual({ flagsmith_configured: true });
    expect((h.errorReports[0]![1] as { tags: object }).tags).toEqual({ mirror: "1", subreason: "read-failed" });
  });

  it("100 unreadable dispatches: one report", async () => {
    h.mirror = true;
    for (let i = 0; i < 100; i += 1) await unreadable("fell-back");
    expect(h.errorReports).toHaveLength(1);
    expect(h.refusals).toHaveLength(100);
  });

  it("read-failed and fell-back report separately", async () => {
    h.mirror = true;
    await unreadable("read-failed");
    await unreadable("fell-back");
    await unreadable("read-failed");
    expect(h.errorReports.map((r) => (r[1] as { tags: { subreason: string } }).tags.subreason)).toEqual(["read-failed", "fell-back"]);
  });

  it("mirror 0, read-failed: one warn report and the posture stays off", async () => {
    await expect(unreadable("read-failed")).resolves.toEqual({ kind: "off" });
    expect(h.errorReports).toEqual([]);
    expect(h.warnReports).toHaveLength(1);
    expect(h.warnReports[0]![1]).toMatchObject({
      feature: "egress-chain",
      op: "flag-unreadable",
      tags: { mirror: "0", subreason: "read-failed" },
      extra: { flagsmith_configured: false },
      fingerprint: ["egress-chain-flag-unreadable", "mirror-0", "read-failed"],
    });
    expect(h.warnReports[0]![3]).toBe("egress-chain-flag-unreadable:mirror-0:read-failed");
  });

  // Review fr2 OB2-4 (CTO fr2 R2): the mirror value is part of the fingerprint, the debounce class and the tags, so a mirror-0
  // warning neither joins nor holds back the mirror-1 outage report, and an alert can filter on the `mirror` tag.
  it("mirror 0 read-failed, then mirror 1 read-failed in the same window: two reports, the second at error level, with different fingerprints", async () => {
    await unreadable("read-failed");
    h.mirror = true;
    await unreadable("read-failed");
    expect(h.warnReports).toHaveLength(1);
    expect(h.errorReports).toHaveLength(1);
    const warnFp = (h.warnReports[0]![1] as { fingerprint: string[] }).fingerprint;
    const errorFp = (h.errorReports[0]![1] as { fingerprint: string[] }).fingerprint;
    expect(warnFp).not.toEqual(errorFp);
    expect(errorFp).toEqual(["egress-chain-flag-unreadable", "mirror-1", "read-failed"]);
  });

  it("the tags are exactly { mirror, subreason } and carry no id", async () => {
    h.mirror = true;
    await unreadable("read-failed");
    const tags = (h.errorReports[0]![1] as { tags: Record<string, string> }).tags;
    expect(tags).toEqual({ mirror: "1", subreason: "read-failed" });
    for (const id of [CONV, WS, USER]) expect(JSON.stringify(tags)).not.toContain(id);
  });

  it("mirror 0, fell-back: no report", async () => {
    await expect(unreadable("fell-back")).resolves.toEqual({ kind: "off" });
    expect(h.errorReports).toEqual([]);
    expect(h.warnReports).toEqual([]);
  });

  it("a definite off or a missing workspace reports nothing", async () => {
    h.mirror = true;
    await unreadable("off");
    await unreadable("no-workspace");
    expect(h.errorReports).toEqual([]);
    expect(h.warnReports).toEqual([]);
  });
});

// CPO P6-a / CTO-2 limb (1) (#13946): boot-time mirror self-check fires reportBrokerFlagUnreadable("fell-back", true)
// iff mirror === true && !flagsmithClientConfigured(), never throws, and is wired non-blockingly at server.listen.
describe("CPO P6-a boot-time mirror posture self-check (CTO-2 limb 1)", () => {
  it.each([
    [false, false, 0],
    [false, true, 0],
    [true, true, 0],
    [true, false, 1],
  ] as const)("mirror=%s, flagsmithClientConfigured=%s -> errorReports=%d, warnReports=0", (mirror, configured, expectedErrors) => {
    h.mirror = mirror;
    h.configured = configured;
    expect(() => verifyBrokerMirrorBootPosture()).not.toThrow();
    expect(h.warnReports).toEqual([]);
    expect(h.errorReports).toHaveLength(expectedErrors);
    if (expectedErrors === 1) {
      expect(h.errorReports[0]![0]).toBeNull();
      expect(h.errorReports[0]![1]).toMatchObject({
        feature: "egress-chain",
        op: "flag-unreadable",
        tags: { mirror: "1", subreason: "fell-back" },
        extra: { flagsmith_configured: false },
        fingerprint: ["egress-chain-flag-unreadable", "mirror-1", "fell-back"],
      });
    }
  });

  it("never throws when flagsmithClientConfigured() throws, and fails closed by emitting mirror=1 fell-back report", () => {
    h.mirror = true;
    h.configuredThrows = true;
    expect(() => verifyBrokerMirrorBootPosture()).not.toThrow();
    expect(h.warnReports).toEqual([]);
    expect(h.errorReports).toHaveLength(1);
    expect(h.errorReports[0]![1]).toMatchObject({
      feature: "egress-chain",
      op: "flag-unreadable",
      tags: { mirror: "1", subreason: "fell-back" },
      extra: { flagsmith_configured: false },
    });
  });

  it("never throws when credentialBrokerMirrorOn() throws", () => {
    h.mirrorThrows = true;
    expect(() => verifyBrokerMirrorBootPosture()).not.toThrow();
    expect(h.errorReports).toEqual([]);
    expect(h.warnReports).toEqual([]);
  });

  it("server/index.ts invokes verifyBrokerMirrorBootPosture() non-blockingly inside server.listen", () => {
    const src = stripComments(readFileSync(join(APP, "server/index.ts"), "utf8"), "server/index.ts");
    const listenIdx = src.indexOf("server.listen(");
    expect(listenIdx).toBeGreaterThan(-1);
    const sigtermIdx = src.indexOf('process.on("SIGTERM"', listenIdx);
    expect(sigtermIdx).toBeGreaterThan(listenIdx);
    const listenBlock = src.slice(listenIdx, sigtermIdx);
    expect(listenBlock).toMatch(/\.then\(\s*verifyBrokerMirrorBootPosture\s*\)/);
    expect(listenBlock).not.toMatch(/await\s+verifyBrokerMirrorBootPosture\b/);
  });
});

// Review R-B: the live chain's prompt section lives with the other agent-facing broker copy; the seam re-exports it for the
// dispatcher (whose one broker specifier is the seam).
describe("BROKER_LIVE_PROMPT_ADDENDUM", () => {
  it("the seam re-exports the vend-agent-text constant itself", () => {
    expect(typeof BROKER_LIVE_PROMPT_ADDENDUM).toBe("string");
    expect(BROKER_LIVE_PROMPT_ADDENDUM).toMatch(/^## GitHub access in this session\n/);
    expect(SEAM_ADDENDUM).toBe(BROKER_LIVE_PROMPT_ADDENDUM);
    const src = readFileSync(join(APP, SEAM), "utf8");
    expect(src).not.toMatch(/BROKER_LIVE_PROMPT_ADDENDUM\s*=/);
  });
});

describe("pre-spawn refusal steps (observability P3-1)", () => {
  it("every pre-spawn spawn-failed refusal in the seam passes a step from the closed set", () => {
    const src = readFileSync(join(APP, SEAM), "utf8").replace(/\/\*[\s\S]*?\*\//g, "").replace(/^\s*\/\/.*$/gm, "");
    const calls = [...src.matchAll(/refused\(([^)]*?"spawn-failed"[^)]*)\)/g)].map((m) => m[1]);
    expect(calls.length).toBeGreaterThanOrEqual(3);
    for (const c of calls) expect(c, c).toMatch(/\{ step(: (step|"[a-z-]+"))? \}/);
    const steps = [...src.matchAll(/(?:step = |step: )"([a-z-]+)"/g)].map((m) => m[1]);
    for (const st of steps) expect(PRE_SPAWN_STEPS as readonly string[], st).toContain(st);
  });
});

describe("the per-session NO_PROXY (Guard 6 row 4; CTO Phase 6 fork 7)", () => {
  it("no inject host matches it", () => {
    for (const host of GITHUB_INJECT_HOSTS) expect(noProxyMatches(host, brokerSessionNoProxy())).toBeUndefined();
  });
  it("the remaining entries keep their order, and the dropped set is exactly the entries an inject host matched", () => {
    const base = WEB_EGRESS_NO_PROXY.split(",");
    const kept = brokerSessionNoProxy().split(",");
    const dropped = base.filter((e) => !kept.includes(e));
    expect(kept).toEqual(base.filter((e) => kept.includes(e)));
    expect(dropped.sort()).toEqual(base.filter((e) => GITHUB_INJECT_HOSTS.some((h) => noProxyMatches(h, e) !== undefined)).sort());
    expect(dropped.sort()).toEqual(["*.github.com", "github.com"]);
  });
  it("the flag-off value is untouched", () => {
    expect(WEB_EGRESS_NO_PROXY).toBe(
      "localhost,127.0.0.1,::1,api.anthropic.com,mcp-proxy.anthropic.com,statsig.anthropic.com,*.sentry.io,*.datadoghq.com,*.supabase.co,*.supabase.in,api.stripe.com,github.com,*.github.com",
    );
  });
});

describe("the F5 warm re-read", () => {
  it.each([
    [{ on: true }, false],
    [{ on: false, subreason: "off" }, true],
    [{ on: false, subreason: "read-failed" }, false],
    [{ on: false, subreason: "fell-back" }, false],
  ])("%j -> definitively off: %s", async (flag, off) => {
    h.flag = flag;
    await expect(brokerFlagReadsOff(WS)).resolves.toBe(off);
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// Guard 12: the caller scan over every tracked production file of the app (R22)
// ---------------------------------------------------------------------------------------------------------------------------

const SPAWN = "spawnEgressChain";
const TEST_PATH = /(^|\/)test\/|\.test\.|\.spec\.|__tests__/;

/** Every `spawnEgressChain(...)` call in production sources: [file, enclosing function name, admission-checked before it]. */
function spawnCallers(sources: ReadonlyArray<{ file: string; text: string }>): Array<{ file: string; fn: string; gated: boolean }> {
  const out: Array<{ file: string; fn: string; gated: boolean }> = [];
  for (const { file, text } of sources) {
    if (!text.includes(SPAWN)) continue;
    const sf = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, true, file.endsWith("x") ? ts.ScriptKind.TSX : ts.ScriptKind.TS);
    const visit = (n: ts.Node) => {
      if (ts.isCallExpression(n)) {
        const callee = n.expression;
        const name = ts.isIdentifier(callee) ? callee.text : ts.isPropertyAccessExpression(callee) ? callee.name.text : "";
        if (name === SPAWN) {
          let p: ts.Node | undefined = n.parent;
          while (p && !ts.isFunctionDeclaration(p) && !ts.isFunctionExpression(p) && !ts.isArrowFunction(p) && !ts.isMethodDeclaration(p)) p = p.parent;
          const fnName = p && (ts.isFunctionDeclaration(p) || ts.isMethodDeclaration(p)) && p.name ? p.name.getText(sf) : "<anonymous>";
          const before = p ? text.slice(p.getStart(sf), n.getStart(sf)) : "";
          out.push({ file, fn: fnName, gated: /if \(!admissions\.has\(admission\)\)/.test(before) && /admissions\.delete\(admission\)/.test(before) });
        }
      }
      ts.forEachChild(n, visit);
    };
    visit(sf);
  }
  return out;
}

function trackedProductionSources(): Array<{ file: string; text: string }> {
  const files = execFileSync("git", ["ls-files", "-z", "--cached", "--others", "--exclude-standard"], { cwd: APP, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 })
    .split("\0")
    .filter((f) => /\.(ts|tsx|mts|cts|js|jsx|mjs|cjs)$/.test(f) && !/\.d\.ts$/.test(f) && !TEST_PATH.test(f) && !f.includes("node_modules/") && existsSync(join(APP, f)));
  return files.map((file) => ({ file, text: readFileSync(join(APP, file), "utf8") }));
}

const violations = (callers: ReturnType<typeof spawnCallers>): string[] => {
  const out: string[] = [];
  if (callers.length === 0) out.push("the scan found zero call sites");
  for (const c of callers) {
    if (c.file !== SEAM) out.push(`${c.file} calls ${SPAWN}`);
    else if (c.fn !== "startBrokerChain" || !c.gated) out.push(`${SEAM}:${c.fn} calls ${SPAWN} outside the admission check`);
  }
  if (callers.filter((c) => c.file === SEAM).length > 1) out.push(`${SEAM} calls ${SPAWN} more than once`);
  return out;
};

describe("Guard 12: no production caller of the spawn bypasses the seam", () => {
  const sources = trackedProductionSources();

  it("the scan read the tracked production tree", () => {
    expect(sources.length).toBeGreaterThan(900);
    for (const f of ["server/cc-dispatcher.ts", SEAM, "server/egress-chain.ts", "infra/egress-forwarder.mjs"]) expect(sources.some((s) => s.file === f), f).toBe(true);
  });

  it("exactly one production call, in b1-seam.ts's startBrokerChain, behind the single-use admission", () => {
    expect(violations(spawnCallers(sources))).toEqual([]);
    expect(spawnCallers(sources)).toEqual([{ file: SEAM, fn: "startBrokerChain", gated: true }]);
  });

  it("must-pass: a call of the spawn function from test/** is not a production caller", () => {
    expect(TEST_PATH.test("test/infra/egress-chain/harness.ts")).toBe(true);
    expect(violations(spawnCallers([...sources, { file: "test/infra/egress-chain/harness.ts", text: `${SPAWN}(x);` }].filter((s) => !TEST_PATH.test(s.file))))).toEqual([]);
  });

  it("row 2: a second production call after the seam-guarded one is red", () => {
    const seam = sources.find((s) => s.file === SEAM)!;
    const extra = { file: SEAM, text: `${seam.text}\nexport async function bypass(i: never) { return ${SPAWN}(i); }\n` };
    expect(violations(spawnCallers([...sources.filter((s) => s.file !== SEAM), extra]))).not.toEqual([]);
    const dispatcher = { file: "server/cc-dispatcher.ts", text: `${SPAWN}(input);` };
    expect(violations(spawnCallers([...sources, dispatcher]))).toContain(`server/cc-dispatcher.ts calls ${SPAWN}`);
  });

  it("row 2b: the admission check removed from the one call is red", () => {
    const seam = sources.find((s) => s.file === SEAM)!;
    expect(seam.text.split("if (!admissions.has(admission))")).toHaveLength(2);
    const mutated = { file: SEAM, text: seam.text.replace("if (!admissions.has(admission))", "if (false)") };
    expect(violations(spawnCallers([...sources.filter((s) => s.file !== SEAM), mutated]))).not.toEqual([]);
  });

  it("row 4 and the harness row: a scan limited to cc-dispatcher.ts finds zero sites, which is red", () => {
    expect(violations(spawnCallers(sources.filter((s) => s.file === "server/cc-dispatcher.ts")))).toEqual(["the scan found zero call sites"]);
  });
});
