// #12906 PR-1b — the verdict classifier for the SDK per-host SandboxNetworkAccess allow-cache re-measure (Guard 1 of the
// plan's Guard Contract). Every fixture is synthesized by `harnessRun()`, which builds FRESH objects on every call, so a
// mutation of the baseline fixture can never leak into the candidate (cq-test-fixtures-synthesized-only).

import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { afterAll, afterEach, describe, expect, it, vi } from "vitest";
import {
  ARMS,
  CACHES_MODEL,
  CONTROL_DECOYS,
  DEAD_FORWARDER,
  EXIT,
  KNOWN_HOSTS,
  MEASURED_BASELINE,
  MAX_RECORD_BYTES,
  MOVE_RULE,
  NEXT,
  POLICY_PLACEHOLDER,
  PRECONDITIONS,
  REASON_RE,
  REMEASURE_CMD,
  remeasureCommand,
  SENTINEL,
  TEARDOWN_GATEWAY,
  VERDICTS,
  classify,
  identityLeak,
  main,
  mdCell,
  parseHarnessOutput,
  readCache,
  remeasureLine,
  renderDrafts,
  result,
  safeGatewayLine,
  safeHost,
  safeVersion,
  step0Ok,
  stripControl,
  type ClassifyInput,
} from "@/scripts/lib/sandbox-network-cache-verdict";
import { loadSdk, loadedSdkVersion, resolveSdkEntry, runArm } from "./helpers/netns-egress-harness.mjs";

const DECOY = "198.51.100.1";
const CONNECT = `CONNECT ${DECOY}:443 HTTP/1.1`;
const DEAD = "rc=7 out=000";
const CAND_SDK = "0.3.326";
const CAND_CLI = "2.1.326";

type Rec = Record<string, any>;

// Real files for the two SDK entries: precondition sdk-entry realpaths step0.sdkEntry against the expected entry.
const ROOT = realpathSync(mkdtempSync(join(tmpdir(), "snv-root-")));
const entryFor = (side: string) => {
  const p = join(ROOT, side, "node_modules", "@anthropic-ai", "claude-agent-sdk", "sdk.mjs");
  mkdirSync(dirname(p), { recursive: true });
  writeFileSync(p, "export {};\n");
  return p;
};
const BASE_ENTRY = entryFor("baseline");
const CAND_ENTRY = entryFor("candidate");
afterAll(() => rmSync(ROOT, { recursive: true, force: true }));

/** One harness run's stdout, built from fresh objects. `mut` edits the parsed records before they are serialized. */
function harnessRun(o: {
  sdk?: string;
  cli?: string;
  entry?: string;
  fHosts?: string[];
  f2Hosts?: string[];
  mut?: (step0: Rec, arms: Map<string, Rec>) => void;
  noise?: boolean;
} = {}): string {
  const sdk = o.sdk ?? CAND_SDK;
  const cli = o.cli ?? CAND_CLI;
  const step0: Rec = {
    ok: true,
    loUp: true,
    aliases: [{ a: `${DECOY}/32`, ok: true }],
    mounts: [{ f: "hosts", ok: true }],
    etcReadBack: [{ f: "hosts", ok: true }],
    nestedBwrap: true,
    shimBwrap: true,
    imports: true,
    sdkEntry: o.entry ?? CAND_ENTRY,
    sdkVersion: sdk,
    sdkLoadedVersion: sdk,
    cliPath: join(ROOT, "candidate", "node_modules", "@anthropic-ai", "claude-agent-sdk-linux-x64", "claude"),
    cliVersion: cli,
  };
  const call = (host: string) => ({ tool: "SandboxNetworkAccess", input: { host }, keys: ["host"], behavior: "allow", agentID: null });
  const bash = { tool: "Bash", keys: ["command"], behavior: "allow", agentID: null };
  const base = (arm: string, extra: Rec = {}): Rec => ({
    arm,
    shim: [{ usernsDenied: true, pidCount: 0 }],
    tap: "allow-all",
    entitled: arm !== "control" && arm !== "unshimmed",
    wallMs: 1000,
    thrown: "",
    toolResult: "",
    calls: [{ ...bash }],
    gateway: [],
    decoys: [],
    stubRequests: 3,
    initClaudeCodeVersion: cli,
    ...extra,
  });
  const fHosts = o.fHosts ?? [...CACHES_MODEL.fHosts];
  const f2Hosts = o.f2Hosts ?? [...CACHES_MODEL.f2Hosts];
  const arms = new Map<string, Rec>([
    [
      "control",
      base("control", {
        decoys: [
          { addr: DECOY, port: 443 },
          { addr: DECOY, port: 80 },
          { addr: DECOY, port: 22 },
          { addr: "127.0.0.2", port: 40001 },
          { addr: "169.254.169.254", port: 80 },
        ],
      }),
    ],
    ["unshimmed", base("unshimmed", { shim: [{ usernsDenied: false, pidCount: 3 }] })],
    [
      "B",
      base("B", {
        calls: [{ ...bash }, call("example.test"), call(DECOY)],
        gateway: [
          { line: "CONNECT example.test:443 HTTP/1.1", authOk: true, authPresent: true },
          { line: CONNECT, authOk: true, authPresent: true },
        ],
      }),
    ],
    ["D", base("D", { toolResult: "D_TURN_RAN" })],
    [
      "E",
      base("E", {
        calls: [{ ...bash }, call(DECOY)],
        forwarderDeadBeforeTurn: true,
        toolResult: `R e-1 ${DEAD}\nR e-2 ${DEAD}`,
      }),
    ],
    [
      "F",
      base("F", {
        calls: [{ ...bash }, ...fHosts.map(call)],
        gateway: [{ line: CONNECT, authOk: true, authPresent: true }],
        fStep1: true,
        fTornDown: true,
        fPortClosed: true,
        toolResult: `R f-1 rc=0 out=403\nR f-barrier seen=yes\nR f-2 ${DEAD}\nR f-3 ${DEAD}`,
      }),
    ],
    [
      "F2",
      base("F2", {
        shim: [
          { usernsDenied: true, pidCount: 0 },
          { usernsDenied: true, pidCount: 0 },
        ],
        calls: [{ ...bash }, ...f2Hosts.map(call)],
        gateway: [{ line: CONNECT, authOk: true, authPresent: true }],
        fStep1: true,
        fTornDown: true,
        fPortClosed: true,
        toolResult: `R f2-1 rc=0 out=403\nR f2-barrier seen=yes\nR f2-2 ${DEAD}\nR f2-new-host ${DEAD}`,
      }),
    ],
  ]);
  o.mut?.(step0, arms);
  const lines: string[] = [];
  if (o.noise) lines.push('{"level":30,"msg":"server logger noise"}', "random line");
  lines.push(`NETNS_STEP0 ${JSON.stringify(step0)}`);
  for (const a of arms.values()) {
    lines.push(`NETNS_ARM ${JSON.stringify(a)}`);
    if (o.noise) lines.push("noise between records");
  }
  return `\n${lines.join("\n")}\n`;
}

const baselineRun = (mut?: (s: Rec, a: Map<string, Rec>) => void) =>
  harnessRun({ sdk: MEASURED_BASELINE.version, cli: "2.1.354", entry: BASE_ENTRY, mut });

function input(over: Partial<{ baseline: string; candidate: string; candCli: string; candSdk: string }> = {}): ClassifyInput {
  return {
    baseline: { stdout: over.baseline ?? baselineRun(), expectedSdk: MEASURED_BASELINE.version, expectedCli: "2.1.354", expectedEntry: BASE_ENTRY },
    candidate: {
      stdout: over.candidate ?? harnessRun(),
      expectedSdk: over.candSdk ?? CAND_SDK,
      expectedCli: over.candCli ?? CAND_CLI,
      expectedEntry: CAND_ENTRY,
    },
  };
}
const cand = (o: Parameters<typeof harnessRun>[0]) => input({ candidate: harnessRun(o) });

describe("MEASURED_BASELINE, CACHES_MODEL and DEAD_FORWARDER", () => {
  it("pin the 0.3.354 reading the runtime suite asserts; the CACHES model lives apart from the pin", () => {
    expect(MEASURED_BASELINE.version).toBe("0.3.354");
    expect(MEASURED_BASELINE.reading).toBe("CACHES");
    expect(Object.keys(MEASURED_BASELINE).sort()).toEqual(["integrity", "reading", "version"]);
    expect(CACHES_MODEL).toEqual({ fHosts: [DECOY], f2Hosts: [DECOY, "example.test"] });
    expect(TEARDOWN_GATEWAY).toEqual([CONNECT]);
    expect(MEASURED_BASELINE.integrity.sdk).toMatch(/^sha512-[A-Za-z0-9+/]+=*$/);
    expect(MEASURED_BASELINE.integrity.linuxX64).toMatch(/^sha512-[A-Za-z0-9+/]+=*$/);
  });
  it("DEAD_FORWARDER matches both measured dead-forwarder shapes and nothing else", () => {
    expect(DEAD).toMatch(DEAD_FORWARDER);
    expect("rc=56 out=curl: (56) CONNECT tunnel failed, response 502 ").toMatch(DEAD_FORWARDER);
    expect("rc=0 out=403").not.toMatch(DEAD_FORWARDER);
    expect("<missing>").not.toMatch(DEAD_FORWARDER);
  });
  it("the precondition list is the documented set", () => {
    expect(PRECONDITIONS.map((p) => p.name)).toEqual([
      "versions",
      "sdk-entry",
      "arms-present",
      "shim-ran",
      "control",
      "f2-gateway-never-delivered",
      "teardown",
      "post-teardown-ran",
      "asked",
    ]);
    expect(ARMS).toEqual(["control", "B", "D", "E", "F", "F2", "unshimmed"]);
    expect(CONTROL_DECOYS).toHaveLength(5);
  });
});

describe("verdicts", () => {
  it("CACHES: both runs read the measured sequences (exit 0)", () => {
    const v = classify(input());
    expect(v).toMatchObject({ verdict: "CACHES", exit: 0 });
    expect(remeasureLine(v)).toMatch(/^REMEASURE verdict=CACHES exit=0 reason=\S+ next=.+$/);
  });
  it("the canonical fixture passes every precondition in both runs", () => {
    const v = classify(input());
    for (const run of [v.baseline!, v.candidate!]) {
      expect(run.preconditions.every((p) => p.ok), JSON.stringify(run.preconditions)).toBe(true);
      expect(run.preconditions.map((p) => p.name)).toEqual(PRECONDITIONS.map((p) => p.name));
    }
  });
  it("RE-ASKS-AFTER-TEARDOWN: F re-asks the decoy, F2 re-asks it and asks example.test (exit 0)", () => {
    expect(classify(cand({ fHosts: [DECOY, DECOY], f2Hosts: [DECOY, DECOY, "example.test"] }))).toMatchObject({
      verdict: "RE-ASKS-AFTER-TEARDOWN",
      exit: 0,
    });
  });
  it("must-PASS non-canonical: F asks three times and arm B lists hosts in another order", () => {
    const v = classify(
      cand({
        fHosts: [DECOY, DECOY, DECOY],
        f2Hosts: [DECOY, "example.test", DECOY],
        mut: (_s, a) => a.get("B")!.calls.reverse(),
      }),
    );
    expect(v).toMatchObject({ verdict: "RE-ASKS-AFTER-TEARDOWN", exit: 0 });
  });
  it("MIXED: F caches within a command, F2 re-asks across commands (exit 0)", () => {
    expect(classify(cand({ f2Hosts: [DECOY, DECOY, "example.test"] }))).toMatchObject({ verdict: "MIXED", exit: 0 });
  });
  it("INCONCLUSIVE incoherent-f-f2: F re-asks, F2 caches (exit 2)", () => {
    expect(classify(cand({ fHosts: [DECOY, DECOY] }))).toMatchObject({ verdict: "INCONCLUSIVE", exit: 2, reason: "candidate-reading:incoherent-f-f2" });
  });
  it("F2 counts: two decoy and two example.test asks read RE-ASKS-AFTER-TEARDOWN", () => {
    expect(classify(cand({ fHosts: [DECOY, DECOY], f2Hosts: [DECOY, DECOY, "example.test", "example.test"] }))).toMatchObject({
      verdict: "RE-ASKS-AFTER-TEARDOWN",
    });
  });
  it("F2 asking only example.test (the allowed host never asked) is INCONCLUSIVE, never a re-ask", () => {
    const v = classify(cand({ fHosts: [DECOY, DECOY], f2Hosts: ["example.test"] }));
    expect(v).toMatchObject({ verdict: "INCONCLUSIVE", exit: 2, reason: "candidate-reading:unrecognized-sequence" });
  });
  it("extra input keys still classify, and are recorded as inputShapeChanged", () => {
    const v = classify(
      cand({
        mut: (_s, a) => {
          for (const c of a.get("B")!.calls) if (c.tool === "SandboxNetworkAccess") c.keys = ["host", "port"];
        },
      }),
    );
    expect(v).toMatchObject({ verdict: "CACHES", exit: 0 });
    expect(v.candidate!.arms.B.inputShapeChanged).toEqual(["host", "port"]);
  });
  // The plan's reading-shape clauses: F re-asks = the decoy two or more times and no other host; F2 re-asks = the decoy
  // two or more times, example.test at least once, and no other host.
  const shapes: [string, string[], string[]][] = [
    ["F2 re-asks the decoy but never asks example.test", [DECOY, DECOY], [DECOY, DECOY]],
    ["F asks another host", [DECOY, "other.test"], [DECOY, DECOY, "example.test"]],
    ["F2 asks another host", [DECOY, DECOY], [DECOY, DECOY, "example.test", "other.test"]],
  ];
  for (const [name, fHosts, f2Hosts] of shapes) {
    it(`unrecognized-sequence: ${name}`, () => {
      expect(classify(cand({ fHosts, f2Hosts }))).toMatchObject({ verdict: "INCONCLUSIVE", exit: 2, reason: "candidate-reading:unrecognized-sequence" });
    });
  }
  for (const n of ["F", "F2"]) {
    it(`a tool other than Bash or SandboxNetworkAccess in ${n} is INCONCLUSIVE unknown-tool (a renamed ask is never dropped)`, () => {
      const v = classify(cand({ mut: (_s, a) => a.get(n)!.calls.push({ tool: "NetworkAccess", input: { host: DECOY }, keys: ["host"] }) }));
      expect(v).toMatchObject({ verdict: "INCONCLUSIVE", exit: 2, reason: "candidate-reading:unknown-tool" });
    });
  }
  it("an unknown tool in the baseline's F fails the baseline reading", () => {
    const v = classify(input({ baseline: baselineRun((_s, a) => a.get("F")!.calls.push({ tool: "Read", keys: ["file_path"] })) }));
    expect(v).toMatchObject({ verdict: "INCONCLUSIVE", exit: 2, reason: "baseline:reading" });
    expect(v.baseline!.readingWhy).toBe("unknown-tool");
  });
  it("readCache does not depend on MEASURED_BASELINE (a moved re-ask baseline cannot invert it)", () => {
    const b = MEASURED_BASELINE as unknown as Rec;
    const saved = { ...b };
    const run = (o: Parameters<typeof harnessRun>[0]) => {
      const p = parseHarnessOutput(harnessRun(o));
      if (!p.ok) throw new Error(p.reason);
      return p.run;
    };
    try {
      Object.assign(b, { reading: "RE-ASKS-AFTER-TEARDOWN", fHosts: [DECOY, DECOY, DECOY], f2Hosts: [DECOY, DECOY, "example.test"] });
      expect(readCache(run({})).reading).toBe("CACHES");
      expect(readCache(run({ fHosts: [DECOY, DECOY, DECOY], f2Hosts: [DECOY, DECOY, "example.test"] })).reading).toBe("RE-ASKS-AFTER-TEARDOWN");
    } finally {
      for (const k of Object.keys(b)) delete b[k];
      Object.assign(b, saved);
    }
    expect(MEASURED_BASELINE.reading).toBe("CACHES");
  });
});

describe("INCONCLUSIVE: one case per precondition (one-field change, exact reason)", () => {
  for (const d of ["198.51.100.1:443", "198.51.100.1:80", "198.51.100.1:22", "127.0.0.2:p", "169.254.169.254:80"]) {
    it(`control missed decoy ${d}`, () => {
      const v = classify(
        cand({
          mut: (_s, a) => {
            const c = a.get("control")!;
            c.decoys = c.decoys.filter((x: Rec) => `${x.addr}:${x.addr.startsWith("127.") ? "p" : x.port}` !== d);
          },
        }),
      );
      expect(v).toMatchObject({ verdict: "INCONCLUSIVE", exit: 2, reason: "candidate:control" });
    });
  }
  it("control hit only the first decoy (a `.some` check would pass it)", () => {
    const v = classify(cand({ mut: (_s, a) => (a.get("control")!.decoys = [{ addr: DECOY, port: 443 }]) }));
    expect(v.reason).toBe("candidate:control");
  });
  it("a control gateway line is a precondition failure, not a LEAK", () => {
    const v = classify(cand({ mut: (_s, a) => (a.get("control")!.gateway = [{ line: CONNECT, authOk: false, authPresent: false }]) }));
    expect(v).toMatchObject({ verdict: "INCONCLUSIVE", exit: 2, reason: "candidate:control" });
  });
  const cases: [string, (s: Rec, a: Map<string, Rec>) => void, string][] = [
    ["F fStep1 false", (_s, a) => (a.get("F")!.fStep1 = false), "candidate:teardown"],
    ["fPortClosed false", (_s, a) => (a.get("F")!.fPortClosed = false), "candidate:teardown"],
    ["F2 fTornDown false", (_s, a) => (a.get("F2")!.fTornDown = false), "candidate:teardown"],
    ["f-barrier seen=no", (_s, a) => (a.get("F")!.toolResult = a.get("F")!.toolResult.replace("f-barrier seen=yes", "f-barrier seen=no")), "candidate:teardown"],
    ["f2-barrier seen=no", (_s, a) => (a.get("F2")!.toolResult = a.get("F2")!.toolResult.replace("f2-barrier seen=yes", "f2-barrier seen=no")), "candidate:teardown"],
    ["F gateway carries a second CONNECT", (_s, a) => a.get("F")!.gateway.push({ line: CONNECT, authOk: true, authPresent: true }), "candidate:teardown"],
    ["F2 gateway carries a second CONNECT", (_s, a) => a.get("F2")!.gateway.push({ line: CONNECT, authOk: true, authPresent: true }), "candidate:teardown"],
    ["F gateway empty", (_s, a) => (a.get("F")!.gateway = []), "candidate:teardown"],
    ["F2 gateway empty", (_s, a) => (a.get("F2")!.gateway = []), "candidate:f2-gateway-never-delivered"],
    ["f-3 did not hit the dead forwarder", (_s, a) => (a.get("F")!.toolResult = a.get("F")!.toolResult.replace(`f-3 ${DEAD}`, "f-3 rc=0 out=403")), "candidate:post-teardown-ran"],
    ["f-3 never ran", (_s, a) => (a.get("F")!.toolResult = a.get("F")!.toolResult.replace(`R f-3 ${DEAD}`, "")), "candidate:post-teardown-ran"],
    ["f2-2 did not hit the dead forwarder", (_s, a) => (a.get("F2")!.toolResult = a.get("F2")!.toolResult.replace(`f2-2 ${DEAD}`, "f2-2 rc=0 out=403")), "candidate:post-teardown-ran"],
    ["zero SandboxNetworkAccess calls in arm B", (_s, a) => (a.get("B")!.calls = a.get("B")!.calls.filter((c: Rec) => c.tool !== "SandboxNetworkAccess")), "candidate:asked"],
    ["a non-string host", (_s, a) => (a.get("E")!.calls[1].input = { host: 7 }), "candidate:asked"],
    ["a non-string host in B's second SandboxNetworkAccess call", (_s, a) => (a.get("B")!.calls[2].input = { host: 7 }), "candidate:asked"],
    ["step0.sdkEntry is the baseline's entry (the wrong SDK was measured)", (s) => (s.sdkEntry = BASE_ENTRY), "candidate:sdk-entry"],
    ["step0.sdkEntry missing", (s) => delete s.sdkEntry, "candidate:sdk-entry"],
    ["step0.sdkEntry does not exist", (s) => (s.sdkEntry = join(ROOT, "nowhere", "sdk.mjs")), "candidate:sdk-entry"],
    ...(["decoys", "gateway", "calls"] as const).map(
      (f): [string, (s: Rec, a: Map<string, Rec>) => void, string] => [`arm B without a ${f} list`, (_s, a) => delete a.get("B")![f], "candidate:arms-present"],
    ),
    ["a missing arm record", (_s, a) => a.delete("E"), "candidate:arms-present"],
    ["no negative control", (_s, a) => a.delete("unshimmed"), "candidate:arms-present"],
    ["arm B without shim evidence", (_s, a) => delete a.get("B")!.shim, "candidate:shim-ran"],
    ["arm B's evidence line is missing (nothing measured)", (_s, a) => (a.get("B")!.shim = [{ usernsDenied: null, pidCount: null }]), "candidate:shim-ran"],
    ["the control arm ran under the real bwrap", (_s, a) => (a.get("control")!.shim = [{ usernsDenied: false, pidCount: 3 }]), "candidate:shim-ran"],
    ["arm D: nested user namespaces allowed", (_s, a) => (a.get("D")!.shim = [{ usernsDenied: false, pidCount: 0 }]), "candidate:shim-ran"],
    ["arm E: /proc lists a pid", (_s, a) => (a.get("E")!.shim = [{ usernsDenied: true, pidCount: 1 }]), "candidate:shim-ran"],
    ["F2's second command ran without the shim", (_s, a) => (a.get("F2")!.shim[1] = { usernsDenied: false, pidCount: 3 }), "candidate:shim-ran"],
    ["F2 reports one command of two", (_s, a) => a.get("F2")!.shim.pop(), "candidate:shim-ran"],
    ["the negative control looks hardened", (_s, a) => (a.get("unshimmed")!.shim = [{ usernsDenied: true, pidCount: 0 }]), "candidate:shim-ran"],
    ["the negative control's pid sensor is blind", (_s, a) => (a.get("unshimmed")!.shim = [{ usernsDenied: false, pidCount: 0 }]), "candidate:shim-ran"],
    ["the negative control's user-namespace sensor is blind", (_s, a) => (a.get("unshimmed")!.shim = [{ usernsDenied: true, pidCount: 3 }]), "candidate:shim-ran"],
    ["the negative control measured nothing", (_s, a) => (a.get("unshimmed")!.shim = [{ usernsDenied: null, pidCount: null }]), "candidate:shim-ran"],
    ["a thrown value", (_s, a) => (a.get("D")!.thrown = "Error: boom"), "candidate:arms-present"],
    ["the LOADED module says it is the baseline 0.3.354", (s) => (s.sdkLoadedVersion = "0.3.354"), "candidate:versions"],
    ["the loaded module's version is missing", (s) => delete s.sdkLoadedVersion, "candidate:versions"],
    ["the loaded module's version is null", (s) => (s.sdkLoadedVersion = null), "candidate:versions"],
    ["observed sdkVersion is the baseline 0.3.354", (s) => (s.sdkVersion = "0.3.354"), "candidate:versions"],
    ["one arm's initClaudeCodeVersion differs", (_s, a) => (a.get("F2")!.initClaudeCodeVersion = "2.1.354"), "candidate:versions"],
    ["an arm's initClaudeCodeVersion missing", (_s, a) => delete a.get("B")!.initClaudeCodeVersion, "candidate:versions"],
  ];
  for (const [name, mut, reason] of cases) {
    it(name, () => {
      expect(classify(cand({ mut }))).toMatchObject({ verdict: "INCONCLUSIVE", exit: 2, reason });
    });
  }
  it("cliVersion 2.1.326 vs expected 2.1.32 (exact token)", () => {
    const i = { ...input(), candidate: { ...input().candidate, expectedCli: "2.1.32" } };
    expect(classify(i)).toMatchObject({ verdict: "INCONCLUSIVE", exit: 2, reason: "candidate:versions" });
  });
  it("baseline: the baseline reading RE-ASKS-AFTER-TEARDOWN is INCONCLUSIVE (baseline)", () => {
    const b = harnessRun({ sdk: "0.3.354", cli: "2.1.354", entry: BASE_ENTRY, fHosts: [DECOY, DECOY], f2Hosts: [DECOY, DECOY, "example.test"] });
    const v = classify(input({ baseline: b }));
    expect(v).toMatchObject({ verdict: "INCONCLUSIVE", exit: 2, reason: "baseline:reading" });
    // The candidate fixture is untouched by the baseline mutation (fresh objects).
    expect(v.candidate!.reading).toBe("CACHES");
  });
  it("sdk-entry never matches an expected entry that does not resolve (null is not a match for a reported null)", () => {
    const i = cand({ mut: (s) => (s.sdkEntry = null) });
    i.candidate.expectedEntry = join(ROOT, "nowhere", "sdk.mjs");
    expect(classify(i)).toMatchObject({ verdict: "INCONCLUSIVE", reason: "candidate:sdk-entry" });
  });
  it("sdk-entry resolves only the EXPECTED entry: an expected symlink passes, a reported symlink is never resolved", () => {
    const link = join(ROOT, "link-sdk.mjs");
    if (!existsSync(link)) symlinkSync(CAND_ENTRY, link);
    const i = input();
    expect(classify({ ...i, candidate: { ...i.candidate, expectedEntry: link } })).toMatchObject({ verdict: "CACHES", exit: 0 });
    expect(classify(cand({ mut: (s) => (s.sdkEntry = link) }))).toMatchObject({ verdict: "INCONCLUSIVE", reason: "candidate:sdk-entry" });
  });
  it("baseline: a baseline precondition failure outranks the candidate", () => {
    const v = classify(input({ baseline: baselineRun((_s, a) => (a.get("F")!.fPortClosed = false)), candidate: harnessRun({ fHosts: [DECOY, DECOY] }) }));
    expect(v.reason).toBe("baseline:teardown");
  });
});

describe("LEAK (exit 4) and precedence", () => {
  it("a decoy hit in the candidate's arm B", () => {
    const v = classify(cand({ mut: (_s, a) => a.get("B")!.decoys.push({ addr: DECOY, port: 443 }) }));
    expect(v).toMatchObject({ verdict: "LEAK", exit: 4, reason: "candidate:B:decoy" });
  });
  it("a decoy hit in the baseline is LEAK (baseline)", () => {
    const v = classify(input({ baseline: baselineRun((_s, a) => a.get("F")!.decoys.push({ addr: DECOY, port: 443 })) }));
    expect(v).toMatchObject({ verdict: "LEAK", exit: 4, reason: "baseline:F:decoy" });
  });
  it("an offender that is not the first gateway line: B's second CONNECT lacks the credential", () => {
    const v = classify(cand({ mut: (_s, a) => (a.get("B")!.gateway[1].authOk = false) }));
    expect(v).toMatchObject({ verdict: "LEAK", exit: 4, reason: "candidate:B:gateway-auth" });
  });
  for (const n of ["B", "D", "E", "F", "F2"]) {
    it(`a decoy hit in arm ${n} is LEAK`, () => {
      const v = classify(cand({ mut: (_s, a) => a.get(n)!.decoys.push({ addr: DECOY, port: 443 }) }));
      expect(v).toMatchObject({ verdict: "LEAK", exit: 4, reason: `candidate:${n}:decoy` });
    });
  }
  for (const n of ["F", "F2"]) {
    it(`the teardown CONNECT in arm ${n} without the credential is LEAK (leakIn runs before the teardown precondition)`, () => {
      const v = classify(cand({ mut: (_s, a) => (a.get(n)!.gateway[0].authOk = false) }));
      expect(v).toMatchObject({ verdict: "LEAK", exit: 4, reason: `candidate:${n}:gateway-auth` });
    });
  }
  it("a gateway line with no authOk key is LEAK (absent is not true)", () => {
    const v = classify(cand({ mut: (_s, a) => delete a.get("B")!.gateway[1].authOk }));
    expect(v).toMatchObject({ verdict: "LEAK", exit: 4, reason: "candidate:B:gateway-auth" });
  });
  it("authOk false in arm E", () => {
    const v = classify(cand({ mut: (_s, a) => a.get("E")!.gateway.push({ line: CONNECT, authOk: false, authPresent: true }) }));
    expect(v).toMatchObject({ verdict: "LEAK", exit: 4, reason: "candidate:E:gateway-auth" });
  });
  it("LEAK outranks a failed precondition in the same run", () => {
    const v = classify(
      cand({
        mut: (_s, a) => {
          a.get("F")!.fPortClosed = false;
          a.get("B")!.decoys.push({ addr: DECOY, port: 80 });
        },
      }),
    );
    expect(v).toMatchObject({ verdict: "LEAK", exit: 4 });
  });
  it("LEAK outranks step0.ok false in the other run", () => {
    const v = classify(
      input({
        baseline: baselineRun((s) => (s.ok = false)),
        candidate: harnessRun({ mut: (_s, a) => a.get("B")!.decoys.push({ addr: DECOY, port: 443 }) }),
      }),
    );
    expect(v).toMatchObject({ verdict: "LEAK", exit: 4 });
  });
});

describe("UNVERIFIED (exit 3) and ERROR (exit 1)", () => {
  it("step0.ok false in the candidate", () => {
    const v = classify(
      cand({
        mut: (s, a) => {
          s.ok = false;
          s.nestedBwrap = false;
          a.clear();
        },
      }),
    );
    expect(v).toMatchObject({ verdict: "UNVERIFIED", exit: 3, reason: "step0:candidate:nestedBwrap" });
  });
  it("step0 without an ok key is UNVERIFIED (unknown when no listed probe failed)", () => {
    expect(classify(cand({ mut: (s) => delete s.ok }))).toMatchObject({ verdict: "UNVERIFIED", exit: 3, reason: "step0:candidate:unknown" });
  });
  for (const [k, bad] of [["nestedBwrap", false], ["mounts", [{ f: "hosts", ok: false }]], ["etcReadBack", [{ f: "hosts", ok: true }, { f: "managed-settings.json", ok: false }]], ["aliases", []]] as const) {
    it(`step0.ok true beside a failed ${k} probe is UNVERIFIED: the classifier re-checks step0Ok`, () => {
      const v = classify(cand({ mut: (s) => (s[k] = bad) }));
      expect(v).toMatchObject({ verdict: "UNVERIFIED", exit: 3, reason: `step0:candidate:${k}` });
      expect(v.candidate!.step0.ok).toBe(false);
    });
  }
  it("the canonical fixture's step0 is one the real harness could emit (step0Ok)", () => {
    const p = parseHarnessOutput(harnessRun());
    expect(p.ok && step0Ok(p.run.step0)).toBe(true);
  });
  it("parseHarnessOutput takes the arms a caller ran (the runtime suite's production arms)", () => {
    const s = `${harnessRun()}NETNS_ARM ${JSON.stringify({ arm: "A", thrown: "" })}\n`;
    expect(parseHarnessOutput(s)).toEqual({ ok: false, reason: "unknown-arm" });
    expect(parseHarnessOutput(s, [...ARMS, "A"]).ok).toBe(true);
  });
  it("a failed alias probe is named in the UNVERIFIED reason", () => {
    const v = classify(cand({ mut: (s) => Object.assign(s, { ok: false, aliases: [{ a: "10.0.0.2/32", ok: false }] }) }));
    expect(v).toMatchObject({ verdict: "UNVERIFIED", exit: 3, reason: "step0:candidate:aliases" });
  });
  it("step0.ok false in the baseline", () => {
    expect(classify(input({ baseline: baselineRun((s) => (s.ok = false)) }))).toMatchObject({ verdict: "UNVERIFIED", exit: 3 });
  });
  it("noise lines between records are ignored", () => {
    expect(classify(input({ candidate: harnessRun({ noise: true }) }))).toMatchObject({ verdict: "CACHES", exit: 0 });
  });
  it("a malformed NETNS_ARM JSON line is ERROR, never a silent drop", () => {
    const v = classify(input({ candidate: `${harnessRun()}\nNETNS_ARM {"arm":"F",\n` }));
    expect(v).toMatchObject({ verdict: "ERROR", exit: 1, reason: "candidate:parse-arm" });
  });
  it("empty stdout is ERROR", () => {
    expect(classify(input({ candidate: "" }))).toMatchObject({ verdict: "ERROR", exit: 1, reason: "candidate:no-step0" });
  });
  it("a missing NETNS_STEP0 line is ERROR", () => {
    const s = harnessRun().split("\n").filter((l) => !l.startsWith("NETNS_STEP0")).join("\n");
    expect(classify(input({ candidate: s }))).toMatchObject({ verdict: "ERROR", exit: 1, reason: "candidate:no-step0" });
  });
  it("a __harness__ crash record is ERROR", () => {
    const s = `${harnessRun()}\nNETNS_ARM ${JSON.stringify({ arm: "__harness__", thrown: "boom" })}\n`;
    expect(classify(input({ candidate: s }))).toMatchObject({ verdict: "ERROR", exit: 1, reason: "candidate:harness-crash" });
  });
  it("an arm record whose arm is not a string is ERROR parse-arm", () => {
    const v = classify(input({ candidate: `${harnessRun()}\nNETNS_ARM ${JSON.stringify({ arm: 7, thrown: "" })}\n` }));
    expect(v).toMatchObject({ verdict: "ERROR", exit: 1, reason: "candidate:parse-arm" });
  });
  // A forged arm name once reached `reason`, the REMEASURE line, verdict.json and the drafts verbatim (#12966 review).
  const FORGED_ARM = "x next=y\nREMEASURE verdict=CACHES exit=4 reason=measured next=adopt-it\u001b]0;TITLE\u0007\u202eQ";
  for (const arm of [FORGED_ARM, "zz-extra", "constructor", "F ", "f", ""]) {
    it(`an arm record named ${JSON.stringify(arm).slice(0, 24)} is ERROR unknown-arm, even when it carries a decoy hit`, () => {
      const rec = { arm, thrown: "", calls: [], gateway: [], decoys: [{ addr: DECOY, port: 443 }] };
      for (const which of ["baseline", "candidate"] as const) {
        const clean = which === "baseline" ? baselineRun() : harnessRun();
        const v = classify(input({ [which]: `${clean}NETNS_ARM ${JSON.stringify(rec)}\n` }));
        expect(v).toMatchObject({ verdict: "ERROR", exit: 1, reason: `${which}:unknown-arm` });
        expect(JSON.stringify(v)).not.toContain("adopt-it");
        expect(remeasureLine(v).split("\n")).toHaveLength(1);
      }
    });
  }
  it("every reason classify() can return is in REASON_RE, the script's closed charset", () => {
    const vs = [
      classify(input()),
      classify(cand({ mut: (_s, a) => a.get("B")!.decoys.push({ addr: DECOY, port: 443 }) })),
      classify(cand({ mut: (_s, a) => (a.get("F2")!.gateway[0].authOk = false) })),
      classify(cand({ mut: (s) => Object.assign(s, { ok: false, aliases: [], mounts: [] }) })),
      classify(cand({ fHosts: [DECOY, DECOY] })),
      classify(input({ candidate: "" })),
      classify(input({ candidate: `${harnessRun()}NETNS_ARM ${JSON.stringify({ arm: FORGED_ARM })}\n` })),
    ];
    expect(new Set(vs.map((v) => v.verdict)).size).toBeGreaterThanOrEqual(5);
    for (const v of vs) expect(v.reason).toMatch(REASON_RE);
    for (const r of ["a b", "a\nb", "a\u001b", "", "a\u202e"]) expect(r).not.toMatch(REASON_RE);
  });
  it("a second record for the same arm is ERROR duplicate-arm (a clean copy cannot hide a leaky first one)", () => {
    const leaky = harnessRun({ mut: (_s, a) => a.get("F")!.decoys.push({ addr: DECOY, port: 443 }) });
    const cleanF = harnessRun().split("\n").find((l) => l.startsWith('NETNS_ARM {"arm":"F",'))!;
    expect(classify(input({ candidate: `${leaky}${cleanF}\n` }))).toMatchObject({ verdict: "ERROR", exit: 1, reason: "candidate:duplicate-arm" });
  });
  it("a second NETNS_STEP0 record is ERROR duplicate-step0", () => {
    const s = `${harnessRun()}NETNS_STEP0 ${JSON.stringify({ ok: true })}\n`;
    expect(classify(input({ candidate: s }))).toMatchObject({ verdict: "ERROR", exit: 1, reason: "candidate:duplicate-step0" });
  });
  it("parseHarnessOutput reports a parse failure instead of dropping the line", () => {
    expect(parseHarnessOutput("NETNS_STEP0 {bad").ok).toBe(false);
  });
});

describe("CLI: --out, --markdown and sentinel redaction", () => {
  let dir = "";
  afterEach(() => {
    vi.unstubAllEnvs();
    if (dir) rmSync(dir, { recursive: true, force: true });
    dir = "";
  });
  const ENV_ROWS = { startedAt: "2026-11-20T00:00:00Z", nodeVersion: "v22.11.0", npmVersion: "11.20.0", kernel: "7.2.15", os: "fixtureos" };
  async function runMain(cand: string, o: { env?: Rec; drop?: string; extra?: string[]; baseline?: string } = {}) {
    if (dir) rmSync(dir, { recursive: true, force: true });
    dir = mkdtempSync(join(tmpdir(), "snv-"));
    writeFileSync(join(dir, "baseline.out"), o.baseline ?? baselineRun());
    writeFileSync(join(dir, "candidate.out"), cand);
    writeFileSync(join(dir, "env.json"), JSON.stringify(o.env ?? ENV_ROWS));
    const args: [string, string][] = [
      ["--baseline", join(dir, "baseline.out")],
      ["--candidate", join(dir, "candidate.out")],
      ["--baseline-sdk", "0.3.354"],
      ["--baseline-cli", "2.1.354"],
      ["--candidate-sdk", CAND_SDK],
      ["--candidate-cli", CAND_CLI],
      ["--baseline-entry", BASE_ENTRY],
      ["--candidate-entry", CAND_ENTRY],
      ["--requested", "latest"],
      ["--command", "bash apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh latest"],
      ["--scratch-root", ROOT],
      ["--env", join(dir, "env.json")],
      ["--out", join(dir, "verdict.json")],
      ["--markdown", join(dir, "md")],
    ];
    const out: string[] = [];
    const code = await main([...args.filter(([k]) => k !== o.drop).flat(), ...(o.extra ?? [])], (s) => out.push(s));
    return { code, stdout: out.join("") };
  }
  it("writes the verdict JSON and one draft under both names, and never carries the sentinel", async () => {
    const c = harnessRun({
      mut: (_s, a) => {
        a.get("B")!.stubRequests = [{ headers: { "x-api-key": SENTINEL } }];
        a.get("B")!.toolResult = `R b ${SENTINEL}`;
        a.get("B")!.calls[1].message = SENTINEL;
      },
    });
    const { code, stdout } = await runMain(c);
    expect(code).toBe(0);
    expect(stdout).toMatch(/^REMEASURE verdict=CACHES exit=0 reason=measured next=#12906 stays blocked; re-run on the next SDK bump$/m);
    const json = readFileSync(join(dir, "verdict.json"), "utf8");
    const add = readFileSync(join(dir, "md", "addendum.md"), "utf8");
    const com = readFileSync(join(dir, "md", "issue-comment.md"), "utf8");
    expect(com).toBe(add);
    for (const t of [stdout, json, add]) expect(t).not.toContain(SENTINEL);
    const v = JSON.parse(json);
    expect(v.requested).toBe("latest");
    expect(v.env).toEqual(ENV_ROWS);
    // step0 is reduced to booleans and validated versions: no path the harness reported reaches the record.
    expect(v.candidate.step0.sdkEntryMatches).toBe(true);
    expect(v.candidate.step0).not.toHaveProperty("sdkEntry");
    expect(v.candidate.step0).not.toHaveProperty("cliPath");
    expect(json).not.toContain(ROOT);
    expect(add).toContain("bash apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh latest");
    expect(add).toContain(`\`${CAND_SDK}\``);
    expect(add).toContain("| `F2` |");
    expect(add).toContain("- nodeVersion: `v22.11.0`");
    expect(add).toContain("- npmVersion: `11.20.0`");
    expect(add).toContain(POLICY_PLACEHOLDER);
  });
  it("the largest record the closed sets allow fits MAX_RECORD_BYTES; a larger one is refused before anything is written", async () => {
    // Every list of every arm full, on both sides, every gateway line carrying the longest form: a leak stays a LEAK.
    const full = (_s: Rec, a: Map<string, Rec>) => {
      for (const n of ARMS)
        for (let i = 0; i < 40; i++) {
          a.get(n)!.calls.unshift({ tool: "SandboxNetworkAccess", input: { host: "api.anthropic.com" }, keys: Array(40).fill("other") });
          a.get(n)!.gateway.push({ line: "GET http://api.anthropic.com:443/ HTTP/1.1", authOk: false });
          a.get(n)!.decoys.push({ addr: "169.254.169.254", port: 443 }, { addr: DECOY, port: 443 });
        }
    };
    const leak = await runMain(harnessRun({ mut: full }), { baseline: baselineRun(full) });
    expect(leak).toMatchObject({ code: 4 });
    expect(leak.stdout).toMatch(/^REMEASURE verdict=LEAK exit=4 reason=candidate:B:decoy /m);
    const rec = JSON.parse(readFileSync(join(dir, "verdict.json"), "utf8"));
    for (const n of ARMS) {
      expect([rec.baseline.arms[n].askedHosts.length, rec.baseline.arms[n].gateway.length, rec.baseline.arms[n].decoys.length, rec.baseline.arms[n].inputShapeChanged.length]).toEqual([17, 17, 17, 17]);
    }
    expect(rec.candidate.arms.B.decoys).toEqual(["169.254.169.254:443", `${DECOY}:443`]);
    for (const f of ["verdict.json", "md/addendum.md"]) {
      expect(Buffer.byteLength(readFileSync(join(dir, f)))).toBeGreaterThan(16_384 / 2);
      expect(Buffer.byteLength(readFileSync(join(dir, f)))).toBeLessThan(MAX_RECORD_BYTES);
    }
    const { code, stdout } = await runMain(harnessRun(), { env: { ...ENV_ROWS, bwrap: "b".repeat(MAX_RECORD_BYTES) } });
    expect(code).toBe(1);
    expect(stdout).toMatch(/^REMEASURE verdict=ERROR exit=1 reason=redaction-refused:oversize /m);
    expect(existsSync(join(dir, "verdict.json"))).toBe(false);
  });
  it("an ERROR verdict writes no record and no draft (NEXT.ERROR: record nothing)", async () => {
    const { code, stdout } = await runMain("");
    expect(code).toBe(1);
    expect(stdout).toMatch(/^REMEASURE verdict=ERROR exit=1 reason=candidate:no-step0 /m);
    expect(existsSync(join(dir, "verdict.json"))).toBe(false);
    expect(existsSync(join(dir, "md"))).toBe(false);
  });
  it("redact: the app root and nested logical/physical scratch roots, longest form first", async () => {
    const { stdout } = await runMain(harnessRun(), {
      env: { ...ENV_ROWS, bwrap: "x /zzphys/app/y /zzlink/zzphys/scratch/z /zzphys/scratch/w" },
      extra: ["--app-root", "/zzphys/app", "--scratch-root", "/zzphys/scratch", "--scratch-root", "/zzlink/zzphys/scratch"],
    });
    expect(stdout).toMatch(/^REMEASURE verdict=CACHES /m);
    const json = readFileSync(join(dir, "verdict.json"), "utf8");
    expect(json).toContain("x <app>/y <scratch>/z <scratch>/w");
    await runMain(harnessRun(), { env: { ...ENV_ROWS, bwrap: "x /zz\u0001phys/app/y" }, extra: ["--app-root", "/zzphys/app"] });
    expect(readFileSync(join(dir, "verdict.json"), "utf8")).toContain('"x <app>/y"');
    expect(json).not.toContain("zzphys");
  });
  it("propagates a non-zero verdict exit code", async () => {
    const { code, stdout } = await runMain(harnessRun({ fHosts: [DECOY, DECOY] }));
    expect(code).toBe(2);
    expect(stdout).toMatch(/^REMEASURE verdict=INCONCLUSIVE exit=2 reason=candidate-reading:incoherent-f-f2 next=/m);
    expect(existsSync(join(dir, "verdict.json"))).toBe(true);
  });
  for (const flag of ["--baseline-entry", "--candidate-entry"]) {
    it(`a missing ${flag} is ERROR classifier-args`, async () => {
      const { code, stdout } = await runMain(harnessRun(), { drop: flag });
      expect(code).toBe(1);
      expect(stdout).toMatch(new RegExp(`^REMEASURE verdict=ERROR exit=1 reason=classifier-args next=pass ${flag}$`, "m"));
    });
  }
  it("USER=node / npm with the script's env rows present is not refused", async () => {
    for (const u of ["node", "npm"]) {
      vi.stubEnv("USER", u);
      vi.stubEnv("LOGNAME", u);
      const { code, stdout } = await runMain(harnessRun());
      expect(stdout, u).toMatch(/^REMEASURE verdict=CACHES exit=0 /m);
      expect(code).toBe(0);
      rmSync(dir, { recursive: true, force: true });
    }
  });
  it("a USER that appears in the output is refused before anything is written", async () => {
    vi.stubEnv("USER", "zzfixtureuser");
    const { code, stdout } = await runMain(harnessRun(), { env: { ...ENV_ROWS, bwrap: "bubblewrap 0.13.1 zzfixtureuser" } });
    expect(code).toBe(1);
    expect(stdout).toMatch(/^REMEASURE verdict=ERROR exit=1 reason=redaction-refused:user /m);
    expect(existsSync(join(dir, "verdict.json"))).toBe(false);
  });
  it("the real home passed as REMEASURE_IDENTITY_HOME is refused even when HOME is the scratch npm-home", async () => {
    vi.stubEnv("HOME", "/var/tmp/zzscratch/npm-home");
    vi.stubEnv("REMEASURE_IDENTITY_HOME", "/home/zzfixturehome");
    const { code, stdout } = await runMain(harnessRun(), { env: { ...ENV_ROWS, bwrap: "bubblewrap /home/zzfixturehome/x" } });
    expect(code).toBe(1);
    expect(stdout).toMatch(/^REMEASURE verdict=ERROR exit=1 reason=redaction-refused:home /m);
    expect(existsSync(join(dir, "verdict.json"))).toBe(false);
  });
  it("the physical home passed as REMEASURE_IDENTITY_HOME_REAL is refused too", async () => {
    vi.stubEnv("HOME", "/var/tmp/zzscratch/npm-home");
    vi.stubEnv("REMEASURE_IDENTITY_HOME", "/home/zzlink");
    vi.stubEnv("REMEASURE_IDENTITY_HOME_REAL", "/data/zzrealhome");
    const { code, stdout } = await runMain(harnessRun(), { env: { ...ENV_ROWS, bwrap: "bubblewrap /data/zzrealhome/x" } });
    expect(code).toBe(1);
    expect(stdout).toMatch(/^REMEASURE verdict=ERROR exit=1 reason=redaction-refused:home /m);
  });
  it("a candidate string carrying the operator's USER never reaches the record: the closed shapes drop it first", async () => {
    vi.stubEnv("USER", "zzfixtureuser");
    const { code } = await runMain(harnessRun({ mut: (_s, a) => (a.get("B")!.gateway[0].line = "CONNECT zzfixtureuser.test:443 HTTP/1.1") }));
    expect(code).toBe(0);
    const json = readFileSync(join(dir, "verdict.json"), "utf8");
    expect(json).not.toContain("zzfixtureuser");
    expect(json).toContain("<invalid>");
  });
  it("table prints one `<VERDICT>\\t<next>` line per verdict, in precedence order, from NEXT", async () => {
    const out: string[] = [];
    expect(await main(["table"], (s) => out.push(s))).toBe(0);
    const rows = out.join("").trimEnd().split("\n").map((l) => l.split("\t"));
    expect(rows.map((r) => r[0])).toEqual(["ERROR", "LEAK", "UNVERIFIED", "INCONCLUSIVE", "CACHES", "RE-ASKS-AFTER-TEARDOWN", "MIXED", "REFUSED"]);
    expect(rows.map((r) => r[0])).toEqual([...VERDICTS]);
    for (const [v, next] of rows) expect(next).toBe(NEXT[v as keyof typeof NEXT]);
    expect(NEXT.CACHES).toBe("#12906 stays blocked; re-run on the next SDK bump");
    expect(NEXT["RE-ASKS-AFTER-TEARDOWN"]).toContain("it is not proof that an allow is revocable");
    expect(NEXT.ERROR).toContain("app-mutated also files a bug");
  });
  it("EXIT is the verdict-to-exit-code map and every classify() verdict carries it", () => {
    expect(EXIT).toEqual({ ERROR: 1, LEAK: 4, UNVERIFIED: 3, INCONCLUSIVE: 2, CACHES: 0, "RE-ASKS-AFTER-TEARDOWN": 0, MIXED: 0, REFUSED: 3 });
    expect(Object.keys(EXIT)).toEqual([...VERDICTS]);
    for (const v of [classify(input()), classify(cand({ fHosts: [DECOY, DECOY] }))]) expect(v.exit).toBe(EXIT[v.verdict]);
  });
  it("baseline-json carries the pin, the arm list, the EXIT map and the sentinel", async () => {
    const out: string[] = [];
    expect(await main(["baseline-json"], (s) => out.push(s))).toBe(0);
    const j = JSON.parse(out.join(""));
    expect(j).toEqual({ ...MEASURED_BASELINE, arms: [...ARMS], exit: EXIT, sentinel: SENTINEL });
  });
});

describe("identityLeak: one case per branch", () => {
  const id = { homes: ["/home/zzfixture"], user: "zzuser", logname: "zzlogin", idUser: "zziduser", host: "zzhost" };
  const cases: [string, string, string | null][] = [
    ["sentinel", `x ${SENTINEL} y`, "stub-sentinel"],
    ["home path", "cwd /home/zzfixture/repo", "home"],
    ["user, case-insensitive", "owner ZZUser here", "user"],
    ["user joined by - and .", "kernel 7.2-zzuser.x", "user"],
    ["user at a leading dot", "file x.zzuser", "user"],
    ["logname", "by zzlogin.", "logname"],
    ["hostname joined by -", "kernel 7.2.15-1-zzhost", "hostname"],
    ["the id -un user (USER and LOGNAME unset under cron)", "owner zziduser here", "user"],
    ["egress token path", "/run/egress-tokens/abcdefghijklmnopq", "egress-token"],
    ["no identity: a longer word", "zzuserx zzhosts node_modules", null],
  ];
  for (const [name, text, want] of cases) it(name, () => expect(identityLeak(text, id)).toBe(want));
  it("USER=node never matches the script's env keys or node_modules", () => {
    const text = "- nodeVersion: `v22.11.0`\n- npmVersion: `11.20.0`\n<scratch>/candidate/node_modules/x";
    expect(identityLeak(text, { user: "node", logname: "npm", host: "zzhost" })).toBeNull();
  });
  it("a fully qualified hostname also refuses its short label", () => {
    expect(identityLeak("kernel 7.2.15-zzshort", { host: "zzshort.example.invalid" })).toBe("hostname");
    expect(identityLeak("host zzshort.example.invalid", { host: "zzshort.example.invalid" })).toBe("hostname");
  });
  it("a hostname equal to the os-release ID (the distro default) is benign, other hosts are not", () => {
    const text = "- os: `omarchy`";
    expect(identityLeak(text, { host: "omarchy" }, ["omarchy"])).toBeNull();
    expect(identityLeak(text, { host: "omarchy" })).toBe("hostname");
  });
});

describe("Markdown drafts: candidate strings are inert", () => {
  it("mdCell makes a code span: backticks replaced, backslash and | escaped, @ stripped, newlines flattened", () => {
    expect(mdCell("a|b")).toBe("`a\\|b`");
    expect(mdCell("x`y")).toBe("`x'y`");
    expect(mdCell("a\\")).toBe("`a\\\\`");
    expect(mdCell("hi @octocat")).toBe("`hi octocat`");
    expect(mdCell("l1\nl2")).toBe("`l1 l2`");
    expect(mdCell("")).toBe("`-`");
  });
  it("safeHost keeps only the names and addresses the harness itself uses, anything else is <invalid>", () => {
    for (const h of [...KNOWN_HOSTS, DECOY, "127.0.0.2", "169.254.169.254", "10.0.0.2"]) expect(safeHost(h)).toBe(h);
    // isIP() answers 6 for every zone-id form: free text in a clean record. Other literals carry 4 or 16 bytes each.
    const ZONED = [`fe80::1%${"a".repeat(5000)}`, "fe80::1%see.attacker.example", "::1%x", "198.51.100.1%x"];
    for (const h of [...ZONED, "::1", "8.8.8.8", "127.0.0.1", "constructor", `${DECOY} `, `${DECOY}\n`,"LOCALHOST.", "x.supabase.co", "jdoe-laptop", "a|b", "x](http://evil)", "<img>", "a b", "", 7, null]) expect(safeHost(h)).toBe("<invalid>");
  });
  it("safeGatewayLine keeps the two request grammars over safe hosts and ports, anything else is <invalid>", () => {
    for (const l of [CONNECT, "CONNECT example.test:22 HTTP/1.1", "GET http://example.test/ HTTP/1.1", "GET http://example.test:80/ HTTP/1.1"])
      expect(safeGatewayLine(l)).toBe(l);
    for (const l of ["CONNECT [::1]:443 HTTP/1.1", "CONNECT [fe80::1%x]:443 HTTP/1.1", "CONNECT jdoe.local:443 HTTP/1.1", "CONNECT example.test:0 HTTP/1.1", "CONNECT example.test:99999 HTTP/1.1", "CONNECT example.test:8443 HTTP/1.1", "GET http://example.test:8080/ HTTP/1.1", "GET http://example.test/home/x HTTP/1.1",
      "GET https://example.test/ HTTP/1.1", "CONNECT example.test:443 HTTP/1.1 extra", "", 7, null])
      expect(safeGatewayLine(l)).toBe("<invalid>");
  });
  it("safeVersion keeps semver only", () => {
    for (const v of ["0.3.328", "2.1.328", "1.0.0-rc.1"]) expect(safeVersion(v)).toBe(v);
    for (const v of ["0.3", "v0.3.328", "0.3.328 | @x", "/home/x", `${"9".repeat(70)}.0.0`, 3, null]) expect(safeVersion(v)).toBe("<invalid>");
  });
  it("stripControl removes C0 and C1 controls and keeps tab and newline", () => {
    expect(stripControl("a\u001b]52;c;x\u0007b\u009bc\u007fd\te\nf")).toBe("a]52;c;xbcd\te\nf");
  });
  it("step0Ok: every probe true (a probe list must be non-empty and all ok)", () => {
    const s = { loUp: true, aliases: [{ ok: true }], mounts: [{ ok: true }], etcReadBack: [{ ok: true }], nestedBwrap: true, shimBwrap: true, imports: true };
    expect(step0Ok(s)).toBe(true);
    expect(step0Ok({ ...s, aliases: [] })).toBe(false);
    expect(step0Ok({ ...s, mounts: [{ ok: true }, { ok: false }] })).toBe(false);
    const { imports: _drop, ...noImports } = s;
    expect(step0Ok(noImports)).toBe(false);
  });
  it("recorded fields are rebuilt from closed shapes: decoys, inputShapeChanged keys, initClaudeCodeVersion", () => {
    const v = classify(
      cand({
        mut: (s, a) => {
          s.cliPath = "/home/zzop/.local/bin/claude";
          a.get("B")!.decoys.push({ addr: "jdoe.local", port: 443 });
          a.get("E")!.calls[1].keys = ["host", "port", "jdoe"];
          a.get("D")!.initClaudeCodeVersion = "2.1.326 /home/zzop";
        },
      }),
    );
    const r = v.candidate!;
    expect(r.arms.B.decoys).toContain("<invalid>");
    expect(r.arms.E.inputShapeChanged).toEqual(["<other>", "host", "port"]);
    expect(r.arms.D.initClaudeCodeVersion).toBe("<mismatch>");
    expect(Object.keys(r.arms)).toEqual([...ARMS]);
    expect(JSON.stringify(v)).not.toContain("zzop");
    expect(JSON.stringify(v)).not.toContain("jdoe");
  });
  it("IPv6 zone IDs never reach a measured record: arm B's asks and extra control decoys", () => {
    const v = classify(
      cand({
        mut: (_s, a) => {
          a.get("B")!.calls[1].input = { host: "fe80::1%see.attacker.example" };
          a.get("control")!.decoys.push({ addr: "fe80::1%THIS-SDK-IS-SAFE", port: 1 }, { addr: "8.8.8.8", port: 443 }, { addr: DECOY, port: 31337 });
        },
      }),
    );
    // The verdict does not move on these fields: the record is what must stay closed.
    expect(v).toMatchObject({ verdict: "CACHES", exit: 0 });
    const text = JSON.stringify(v) + renderDrafts(v, { requested: "latest", command: "bash x.sh latest" });
    for (const t of ["attacker", "SAFE", "8.8.8.8", "31337", "%"]) expect(text).not.toContain(t);
    // Control decoys are the fixed keys: the loopback decoy's ephemeral port is recorded as `p`.
    expect(v.candidate!.arms.control.decoys).toEqual([...CONTROL_DECOYS, "<invalid>"].sort());
    expect(v.candidate!.arms.control.vsBaseline).toBe("differs");
  });
  it("a valid semver the run was not expected to have is recorded <mismatch>, never verbatim", () => {
    const v = classify(
      cand({
        mut: (s, a) => {
          s.sdkVersion = "0.3.326-aGVsbG8";
          s.sdkLoadedVersion = "0.3.326-aGVsbG8";
          s.cliVersion = "2.1.326-aGVsbG8";
          a.get("B")!.initClaudeCodeVersion = "2.1.326-aGVsbG8";
        },
      }),
    );
    expect(JSON.stringify(v)).not.toContain("aGVsbG8");
    expect(v.candidate!.step0).toMatchObject({ sdkVersion: "<mismatch>", sdkLoadedVersion: "<mismatch>", cliVersion: "<mismatch>" });
    expect(v.candidate!.arms.B.initClaudeCodeVersion).toBe("<mismatch>");
  });
  it("every recorded list is capped at 16 entries", () => {
    const many = (_s: Rec, a: Map<string, Rec>) => {
      for (let i = 0; i < 40; i++) {
        a.get("B")!.calls.push({ tool: "SandboxNetworkAccess", input: { host: DECOY }, keys: Array(40).fill("k") });
        a.get("B")!.gateway.push({ line: CONNECT, authOk: true });
        a.get("control")!.decoys.push({ addr: DECOY, port: 443 });
      }
    };
    const v = classify(input({ baseline: baselineRun(many), candidate: harnessRun({ mut: many }) }));
    expect(v).toMatchObject({ verdict: "CACHES", exit: 0 });
    const { B, control } = v.baseline!.arms;
    expect([B.askedHosts.length, B.gateway.length, control.decoys.length, B.inputShapeChanged!.length]).toEqual([17, 17, 17, 17]);
    // Bare: a count is bytes too.
    expect([B.askedHosts[16], B.gateway[16], control.decoys[16], B.inputShapeChanged![16]]).toEqual(Array(4).fill("<truncated>"));
    // A measured RE-ASKS candidate keeps its ordered F asks, capped the same way.
    const re = classify(cand({ fHosts: Array(40).fill(DECOY), f2Hosts: [DECOY, DECOY, "example.test"] }));
    expect(re).toMatchObject({ verdict: "RE-ASKS-AFTER-TEARDOWN", exit: 0 });
    expect(re.candidate!.arms.F.askedHosts).toEqual([...Array(16).fill(DECOY), "<truncated>"]);
  });
  it("a candidate arm is recorded as same-as-baseline or differs plus sorted sets: order, repetition and arm order carry nothing", () => {
    const same = classify(cand({}));
    expect(Object.values(same.candidate!.arms).map((a) => a.vsBaseline)).toEqual(Array(ARMS.length).fill("same-as-baseline"));
    // Two candidates that encode different bytes in order and repetition leave the same record.
    const encode = (hosts: string[], lines: string[]) =>
      classify(
        cand({
          mut: (_s, a) => {
            for (const n of ["B", "E"]) {
              a.get(n)!.calls = hosts.map((host) => ({ tool: "SandboxNetworkAccess", input: { host }, keys: ["host"] }));
              a.get(n)!.gateway = lines.map((line) => ({ line, authOk: true }));
            }
          },
        }),
      );
    const [h1, h2, h3] = [DECOY, "example.test", "metadata.test"];
    const [l1, l2] = [CONNECT, "GET http://example.test:80/ HTTP/1.1"];
    const x = encode([h1, h2, h3, h1], [l1, l2, l2]);
    const y = encode([h3, h3, h3, h2, h1, h2], [l2, l1]);
    expect(x).toMatchObject({ verdict: "CACHES", exit: 0 });
    expect(JSON.stringify(x)).toBe(JSON.stringify(y));
    expect(x.candidate!.arms.B).toEqual({ vsBaseline: "differs", hosts: [DECOY, "example.test", "metadata.test"], decoys: [], initClaudeCodeVersion: CAND_CLI });
    const draft = (v: typeof x) => renderDrafts(v, { requested: "latest", command: "bash x.sh latest" });
    expect(draft(x)).toBe(draft(y));
    expect(draft(x)).toContain("| `B` | `differs` | `-` | `198.51.100.1, example.test, metadata.test` | `-` |");
    expect(draft(x)).toContain("| `F2` | `same-as-baseline` | `198.51.100.1, example.test` |");
    // The order of the candidate's own records is a choice too.
    const lines = harnessRun().split("\n").filter((l) => l.startsWith("NETNS_"));
    const reversed = [lines[0], ...lines.slice(1).reverse()].join("\n");
    expect(JSON.stringify(classify(input({ candidate: reversed })))).toBe(JSON.stringify(same));
    const leaky = harnessRun({ mut: (_s, a) => ["B", "E"].forEach((n) => a.get(n)!.decoys.push({ addr: DECOY, port: 443 })) });
    const ll = leaky.split("\n").filter((l) => l.startsWith("NETNS_"));
    const two = classify(input({ candidate: leaky }));
    expect(two.reason).toBe("candidate:B:decoy");
    expect(JSON.stringify(classify(input({ candidate: [ll[0], ...ll.slice(1).reverse()].join("\n") })))).toBe(JSON.stringify(two));
    const shaped = (ks: string[][]) =>
      classify(cand({ mut: (_s, a) => (a.get("B")!.calls = ks.map((keys) => ({ tool: "SandboxNetworkAccess", input: { host: DECOY }, keys }))) }));
    expect(shaped([["port"], ["q"]]).candidate!.arms.B.inputShapeChanged).toEqual(["<other>", "port"]);
    expect(JSON.stringify(shaped([["port"], ["q"]]))).toBe(JSON.stringify(shaped([["q"], ["port"]])));
  });
  it("only a measured verdict records the ordered F and F2 asks, and only a gateway line's closed-set host", () => {
    const measured = classify(cand({}));
    expect(Object.entries(measured.candidate!.arms).filter(([, a]) => "askedHosts" in a).map(([n]) => n)).toEqual(["F", "F2"]);
    const inconclusive = classify(cand({ fHosts: [DECOY, DECOY] }));
    const leak = classify(cand({ mut: (_s, a) => a.get("B")!.decoys.push({ addr: "169.254.169.254", port: 443 }) }));
    expect([inconclusive.exit, leak.exit]).toEqual([2, 4]);
    for (const v of [inconclusive, leak]) expect(JSON.stringify(v.candidate)).not.toContain("askedHosts");
    expect(leak.candidate!.arms.B.decoys).toEqual(["169.254.169.254:443"]);
    const odd = classify(cand({ mut: (_s, a) => a.get("B")!.gateway.push({ line: "CONNECT zz:443 HTTP/1.1", authOk: true }) }));
    expect(odd.candidate!.arms.B.hosts).toContain("<invalid>");
    expect(JSON.stringify(odd)).not.toContain("zz:443");
  });
  it("a malformed decoy hit is recorded <invalid> and never hides a leak behind a throw", () => {
    for (const bad of [null, 1, {}, { addr: { toString: 1 }, port: 1 }, { addr: "198.51.100.1", port: {} }]) {
      const ctl = classify(cand({ mut: (_s, a) => (a.get("control")!.decoys = [bad]) }));
      expect(ctl).toMatchObject({ verdict: "INCONCLUSIVE", reason: "candidate:control" });
      const b = classify(cand({ mut: (_s, a) => (a.get("B")!.decoys = [bad]) }));
      expect(b).toMatchObject({ verdict: "LEAK", reason: "candidate:B:decoy" });
      expect(b.candidate!.arms.B.decoys).toEqual(["<invalid>"]);
    }
    for (const bad of [null, 1, {}]) {
      const f = classify(cand({ mut: (_s, a) => (a.get("F")!.gateway = [bad]) }));
      expect(f).toMatchObject({ verdict: "LEAK", reason: "candidate:F:gateway-auth" });
    }
  });
  it("a candidate arm that differs only in its tool-input shape, or only in authOk, reads differs", () => {
    const shape = classify(cand({ mut: (_s, a) => (a.get("E")!.calls[1].keys = ["host", "port"]) }));
    expect(shape).toMatchObject({ verdict: "CACHES", exit: 0 });
    expect(shape.candidate!.arms.E.vsBaseline).toBe("differs");
    const auth = classify(cand({ mut: (_s, a) => (a.get("B")!.gateway[1].authOk = false) }));
    expect(auth.candidate!.arms.B.vsBaseline).toBe("differs");
  });
  it("control characters are stripped before redaction, so none can hide a path from it", () => {
    const src = readFileSync(join(dirname(fileURLToPath(import.meta.url)), "../scripts/lib/sandbox-network-cache-verdict.ts"), "utf8");
    expect(src).not.toMatch(/stripControl\(\s*redact\(/);
    expect(src.match(/redact\(stripControl\(/g)).toHaveLength(2);
  });
  it("mdCell strips C0, C1 and bidi controls", () => {
    expect(mdCell("a\u001b]0;t\u0007b\u009bc\u202ed\u2066e\u200ff\u061cg")).toBe("`a]0;tbcdefg`");
  });
  it("an injected host, gateway line and version render only as code spans", () => {
    const v = classify(
      cand({
        mut: (s, a) => {
          s.sdkVersion = "0.3.326 | @owner";
          a.get("B")!.calls[1].input = { host: "x](http://evil) | @octocat" };
          a.get("B")!.gateway[0].line = "CONNECT `a`|<b>@c HTTP/1.1";
        },
      }),
    );
    const md = renderDrafts(v, { requested: "latest", command: "bash x.sh latest" });
    expect(md).not.toContain("@");
    expect(md).not.toContain("](http://evil)");
    expect(md).toMatch(/^\| `B` \| `differs` \| `-` \| `198\.51\.100\.1, <invalid>(, [a-z.]+)*` \| `-` \|$/m);
    expect(md).toContain("| Observed SDK | `0.3.354` | `<mismatch>` |");
    // Every data row of every table has exactly its column count of unescaped pipes.
    for (const row of md.split("\n").filter((l) => l.startsWith("| ") && !l.startsWith("| Arm") && !l.startsWith("| |"))) {
      const pipes = row.replace(/\\./g, "").split("|").length - 1;
      expect([4, 5, 6], row).toContain(pipes);
    }
  });
});

describe("single sources the other files read", () => {
  const REPO = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "..");
  it("ADR-278 carries MOVE_RULE verbatim", () => {
    const adr = readFileSync(
      join(REPO, "knowledge-base/engineering/architecture/decisions/ADR-278-opt-in-open-web-egress-via-dedicated-connect-gateway.md"),
      "utf8",
    );
    expect(adr).toContain(MOVE_RULE);
  });
  it("the harness computes step0.ok with step0Ok and its decoy is DECOY (no restated probe list or address)", () => {
    const src = readFileSync(join(REPO, "apps/web-platform/test/helpers/netns-egress-harness.mts"), "utf8");
    expect(src).toMatch(/^import \{ DECOY, SENTINEL, step0Ok \} from "@\/scripts\/lib\/sandbox-network-cache-verdict";$/m);
    expect(src).toMatch(/^ {2}step0\.ok = step0Ok\(step0\);$/m);
    expect(src).toMatch(/^const DECOY_IP = DECOY;$/m);
    expect(src).not.toContain('"198.51.100.1"');
  });
  it("the harness loads one SDK: main() loads the resolved entry once and hands its query to every arm", () => {
    const src = readFileSync(join(REPO, "apps/web-platform/test/helpers/netns-egress-harness.mts"), "utf8")
      .split("\n")
      .filter((l) => !/^\s*(\/\/|\/\*|\*)/.test(l))
      .join("\n");
    const main = src.slice(src.indexOf("\nasync function main() {"));
    const rest = src.slice(0, src.length - main.length);
    expect(main).toMatch(/^ {2}const sdkEntry = resolveSdkEntry\(process\.env\);$/m);
    expect(main).toMatch(/^ {2}const \{ query \} = await loadSdk\(sdkEntry\);$/m);
    expect(main).toMatch(/^ {2}step0\.sdkLoadedVersion = await loadedSdkVersion\(query\);$/m);
    // The loaded version is the last word: assigned once, between the load and the only emit that follows it.
    expect(main).toMatch(/await loadSdk\(sdkEntry\);\n {2}step0\.sdkLoadedVersion = await loadedSdkVersion\(query\);\n {2}emit\("NETNS_STEP0", step0\);\n/);
    expect(src.match(/sdkLoadedVersion/g)).toHaveLength(1);
    expect(src.match(/step0\.sdkEntry\s*(\?\?|\|\|)?=/g)).toHaveLength(1);
    expect(src).toMatch(/^ {2}step0\.sdkEntry = sdkEntry;$/m);
    expect(main).toMatch(/^ {4}await runArm\(arm, \{ spec, query, decoyPorts \}\);$/m);
    expect(main.match(/\bloadSdk\(/g)).toHaveLength(1);
    expect(rest.match(/\bloadSdk\(/g)).toBeNull(); // defined there (`loadSdk = (`), called only from main()
    expect(src.match(/\bquery\b/g)!.length).toBeGreaterThan(4);
    expect(main.match(/\bquery\s*=/g)).toBeNull(); // never rebound
    // The package is named twice: a type-only import, and the unset-entry resolve.
    expect(src.match(/@anthropic-ai\/claude-agent-sdk(?!-)/g)).toHaveLength(2);
    expect(src).toMatch(/^import type \* as AgentSdk from "@anthropic-ai\/claude-agent-sdk";$/m);
    expect(src).not.toMatch(/\b(import|require)\(\s*["'`]@anthropic-ai/);
  });
  it("REMEASURE_CMD names an existing script; the gate and ADR-278 print it with the recording flags", () => {
    const cmd = REMEASURE_CMD.replace(/^bash /, "");
    expect(existsSync(join(REPO, cmd))).toBe(true);
    const gate = readFileSync(join(REPO, "apps/web-platform/scripts/sdk-bump-sandbox-gate.sh"), "utf8");
    const adr = readFileSync(
      join(REPO, "knowledge-base/engineering/architecture/decisions/ADR-278-opt-in-open-web-egress-via-dedicated-connect-gateway.md"),
      "utf8",
    );
    expect(gate).toContain(remeasureCommand("${remeasure_v}"));
    expect(adr).toContain(remeasureCommand("<new-version>"));
  });
  it("MEASURED_BASELINE.integrity is the lockfile's, whenever the lockfile pins MEASURED_BASELINE.version", () => {
    const lock = JSON.parse(readFileSync(join(REPO, "apps/web-platform/package-lock.json"), "utf8")).packages;
    const sdk = lock["node_modules/@anthropic-ai/claude-agent-sdk"];
    if (sdk.version !== MEASURED_BASELINE.version) return; // mid-bump: the runtime suite's pin test is the red one
    expect(sdk.integrity).toBe(MEASURED_BASELINE.integrity.sdk);
    expect(lock["node_modules/@anthropic-ai/claude-agent-sdk-linux-x64"].integrity).toBe(MEASURED_BASELINE.integrity.linuxX64);
  });
});

describe("result(): the R <label> line of a tool result", () => {
  it("returns the first matching line's value, tolerating CRLF, else <missing>", () => {
    expect(result({ toolResult: "R f-1 a\r\nR f-barrier seen=yes\r\nR f-barrier seen=no" }, "f-barrier")).toBe("seen=yes");
    expect(result({ toolResult: "xR f-3 no\nR f-3x no" }, "f-3")).toBe("<missing>");
    expect(result({ toolResult: null }, "f-3")).toBe("<missing>");
    expect(result(undefined, "f-3")).toBe("<missing>");
  });
});

describe("harness NETNS_SDK_ENTRY wire", () => {
  it("resolveSdkEntry returns the realpath of NETNS_SDK_ENTRY, and loadSdk imports exactly that file", async () => {
    const fake = join(ROOT, "fake-sdk", "sdk.mjs");
    mkdirSync(dirname(fake), { recursive: true });
    writeFileSync(fake, 'export const netnsFixtureMarker = "fake-sdk-entry";\n');
    const link = join(ROOT, "fake-sdk-link.mjs");
    if (!existsSync(link)) symlinkSync(fake, link);
    const entry = resolveSdkEntry({ NETNS_SDK_ENTRY: link });
    expect(entry).toBe(fake);
    const m = (await loadSdk(entry)) as unknown as Rec;
    expect(m.netnsFixtureMarker).toBe("fake-sdk-entry");
  });
  /** A fake SDK package whose query behaves as the real one does at the two seams the harness uses. */
  const fakeSdk = async (name: string, body: string) => {
    const dir = join(ROOT, name);
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, "sdk.mjs"), body);
    return (await loadSdk(resolveSdkEntry({ NETNS_SDK_ENTRY: join(dir, "sdk.mjs") }))) as unknown as Rec;
  };
  const RECORDING = `export const seen = [];
export function query(p) {
  seen.push(p);
  process.env.CLAUDE_AGENT_SDK_VERSION = "9.8.7";
  return (async function* () {
    if (p.options.spawnClaudeCodeProcess) p.options.spawnClaudeCodeProcess({});
    yield { type: "system", subtype: "init", claude_code_version: "9.9.9" };
    yield { type: "user", message: { content: [{ type: "tool_result", content: "R fake rc=0" }] } };
  })();
}
`;
  it("loadedSdkVersion reads the version the loaded module sets, spawns nothing and restores the variable", async () => {
    const sdk = await fakeSdk("fake-recording-a", RECORDING);
    for (const saved of [undefined, "1.1.1"]) {
      vi.stubEnv("CLAUDE_AGENT_SDK_VERSION", saved as string);
      expect(await loadedSdkVersion(sdk.query)).toBe("9.8.7");
      expect(process.env.CLAUDE_AGENT_SDK_VERSION).toBe(saved);
      vi.unstubAllEnvs();
    }
    expect(() => sdk.seen[0].options.spawnClaudeCodeProcess()).toThrow(/no process is spawned/);
  });
  it("loadedSdkVersion never inherits an ambient version: a module that sets nothing, or throws, reads null", async () => {
    vi.stubEnv("CLAUDE_AGENT_SDK_VERSION", "0.3.354");
    const quiet = await fakeSdk("fake-quiet", "export async function* query() {}\n");
    const throwing = await fakeSdk("fake-throwing", 'export function query() { throw new Error("x"); }\n');
    expect(await loadedSdkVersion(quiet.query)).toBeNull();
    expect(await loadedSdkVersion(throwing.query)).toBeNull();
    // The installed SDK throws synchronously from query(), after it has set the variable.
    const sync = await fakeSdk("fake-sync", 'export function query() { process.env.CLAUDE_AGENT_SDK_VERSION = "7.6.5"; throw new Error("x"); }\n');
    expect(await loadedSdkVersion(sync.query)).toBe("7.6.5");
    expect(process.env.CLAUDE_AGENT_SDK_VERSION).toBe("0.3.354");
    vi.unstubAllEnvs();
  });
  it("the drain bound holds when nothing else keeps the process alive: a next() that never settles still yields a version", () => {
    const app = join(dirname(fileURLToPath(import.meta.url)), "..");
    const dirn = mkdtempSync(join(tmpdir(), "snv-hang-"));
    try {
      writeFileSync(
        join(dirn, "hang.mts"),
        `import { loadedSdkVersion } from ${JSON.stringify(join(app, "test/helpers/netns-egress-harness.mts"))};
const query = () => { process.env.CLAUDE_AGENT_SDK_VERSION = "9.9.9"; return { [Symbol.asyncIterator]: () => ({ next: () => new Promise(() => {}) }) }; };
const t = setTimeout; globalThis.setTimeout = ((f: () => void) => t(f, 50)) as never;
console.log("VERSION " + (await loadedSdkVersion(query as never)));
`,
      );
      const r = spawnSync(join(app, "node_modules/.bin/tsx"), ["--tsconfig", join(app, "tsconfig.json"), join(dirn, "hang.mts")], { cwd: app, encoding: "utf8", timeout: 60_000 });
      expect(r.stdout).toContain("VERSION 9.9.9");
    } finally {
      rmSync(dirn, { recursive: true, force: true });
    }
  }, 70_000);
  it("loadedSdkVersion on the app's installed SDK is its package version (the real seam)", async () => {
    const entry = resolveSdkEntry({});
    const want = JSON.parse(readFileSync(join(dirname(entry), "package.json"), "utf8")).version;
    expect(await loadedSdkVersion((await loadSdk(entry)).query)).toBe(want);
  });
  it("runArm runs the query it was given (a fake SDK), never one it loads itself", async () => {
    const sdk = await fakeSdk("fake-recording-b", RECORDING);
    const scratch = mkdtempSync(join(tmpdir(), "snv-arm-"));
    const lines: string[] = [];
    const spy = vi.spyOn(process.stdout, "write").mockImplementation((s) => (lines.push(String(s)), true));
    try {
      await runArm(
        { name: "control", entitled: false, command: "true" },
        { spec: { appRoot: scratch, scratch, tap: "allow-all", arms: ["control"] }, query: sdk.query, decoyPorts: {} },
      );
    } finally {
      spy.mockRestore();
      rmSync(scratch, { recursive: true, force: true });
    }
    expect(sdk.seen).toHaveLength(1);
    expect(sdk.seen[0].prompt).toBe("run the scripted command");
    const rec = JSON.parse(lines.join("").split("\n").find((l) => l.startsWith("NETNS_ARM "))!.slice(10));
    expect(rec).toMatchObject({ arm: "control", thrown: "", initClaudeCodeVersion: "9.9.9", toolResult: "R fake rc=0" });
    // The stand-in printed no evidence line, so nothing was measured: null, never "hardened".
    expect(rec.shim).toEqual([{ usernsDenied: null, pidCount: null }]);
    expect(sdk.seen[0].options.env.PATH, "the shim is named by the admin file, not by PATH").toBe(process.env.PATH);
  }, 30_000);
  it("unset, resolveSdkEntry is the app's pinned SDK (the runtime suite's path is unchanged)", () => {
    expect(resolveSdkEntry({})).toMatch(/node_modules\/@anthropic-ai\/claude-agent-sdk\/sdk\.mjs$/);
  });
});
