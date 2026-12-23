// #12906 PR-1b — verdict classifier for the Agent SDK per-host SandboxNetworkAccess allow-cache re-measure.
//
// Reads two outputs of test/helpers/netns-egress-harness.mts (allow-all tap, arms control,B,D,E,F,F2): one run on the
// pinned baseline SDK (MEASURED_BASELINE) and one on the candidate SDK, each installed in its own scratch prefix by
// apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh. It prints one machine-read line,
//
//   REMEASURE verdict=<word> exit=<n> reason=<token> next=<action>
//
// and exits with <n>. Importing it has no side effects (the CLI entry at the bottom is guarded); classify() only reads the
// filesystem to realpath the two EXPECTED SDK entries (precondition sdk-entry), never a path a run reported. The runtime
// suite and the harness import MEASURED_BASELINE, MOVE_RULE, CACHES_MODEL, DEAD_FORWARDER, CONTROL_DECOYS,
// TEARDOWN_GATEWAY, DECOY, decoyKey, REMEASURE_CMD, parseHarnessOutput(), step0Ok, SENTINEL and result() from here. The two suites still state CACHES_MODEL's literal hosts as expected values.
//
// Precedence (fixed; the combine step evaluates it top to bottom):
//   1 ERROR         exit 1  unparseable output, no NETNS_STEP0, a duplicate NETNS_STEP0 or NETNS_ARM, a __harness__ crash
//                           record, a malformed NETNS_ARM line, an arm name outside ARMS (no record is written)
//   2 LEAK          exit 4  in either run, a non-control arm hit a decoy or reached the gateway without the credential
//   3 UNVERIFIED    exit 3  step0.ok not true, or a step0 probe not ok, in either run (the namespace could not be built on this host)
//   4 INCONCLUSIVE  exit 2  a baseline precondition failed, or the baseline did not read MEASURED_BASELINE.reading
//   5 INCONCLUSIVE  exit 2  a candidate precondition failed
//   6 INCONCLUSIVE  exit 2  the candidate's F/F2 sequence fits no cache model (incl. incoherent-f-f2, unknown-tool)
//   7 CACHES | RE-ASKS-AFTER-TEARDOWN | MIXED  exit 0
//
// Actions per verdict: NEXT below is the only live copy (`... sandbox-network-cache-verdict.ts table` prints it); EXIT is
// the only verdict-to-exit-code map (the script's `finish` calls are checked against it by its .test.sh).
//
// Recorded fields are rebuilt from closed sets, never from shapes alone (a shape still carries bytes): versions are the
// expected value or `<mismatch>`, hosts and decoys are the harness's own, gateway lines are its request forms on its three
// ports, every list is capped, step0 is reduced to booleans, and the whole record is size-capped. A candidate arm is
// recorded only as same-as-baseline or differs plus sorted sets (the F and F2 asks stay ordered in a measured verdict). The
// candidate SDK and CLI are untrusted code, so nothing they emit reaches verdict.json or the drafts verbatim. Residual: an
// adversarial candidate can still encode up to about 150 bits (an estimate) per recorded run, about 9 of them in how long it
// runs. A record with a `differs` arm is read before it is posted; that reading does not cover the duration, which a record
// with every arm `same-as-baseline` also carries (accepted residual). identityLeak stays as a second layer. None of this
// makes the READING trustworthy against a malicious candidate, which can forge any verdict.

import { mkdirSync, readFileSync, realpathSync, writeFileSync } from "node:fs";
import { hostname } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

/** When MEASURED_BASELINE may move (CTO ruling 24); the runtime suite's failure message quotes it. */
export const MOVE_RULE =
  "MEASURED_BASELINE moves only with a recorded re-measure verdict on the new version and an ADR-278 addendum in the same PR; a move to a version whose reading is not CACHES happens only in #12906's allow-arm PR, which replaces the runtime suite's F/F2 assertions in the same PR.";
/** The exact re-measure command (CTO ruling 7) with its recording flags; callers append the version first. */
export const REMEASURE_CMD = "bash apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh";
/** The recording flags the printed command carries: without them a run leaves no verdict.json and no drafts. The version
 * is in the path because a run deletes the record at its own paths, so two versions must not share one. */
export const remeasureFlags = (version: string): string => `--out /var/tmp/remeasure-sdk-${version}/verdict.json --markdown /var/tmp/remeasure-sdk-${version}`;
/** The whole printed command: the script writes only into a directory that exists. */
export const remeasureCommand = (version: string): string => `mkdir -p /var/tmp/remeasure-sdk-${version} && ${REMEASURE_CMD} ${version} ${remeasureFlags(version)}`;
/** The answer measured on the production pin (PR #12897, ADR-278 addendum 2026-11-18). It moves only per MOVE_RULE. */
export const MEASURED_BASELINE = {
  version: "0.3.321",
  reading: "CACHES",
  integrity: {
    sdk: "sha512-Smer/h/jQLTtT+l4sxaAUwZq7wif/9RzzuqltS5Gy+kAFo/iP89H7JHa8avhVT0xGkPBvBD/1Bbdg3pcArhQcw==",
    linuxX64: "sha512-i/Y8Ps4q68SRwWB54yFXyItBwn5YHIOYY4R1gla6p4UwF/pM+xxrHycv+yecbC7oU30ShuBYKWN9mRIZ/BCMqw==",
  },
} as const;

/** The "open web" decoy the harness listens on (TEST-NET-2) and the new host arm F2 asks for after the allow. */
export const DECOY = "198.51.100.1";
const NEW_HOST = "example.test";
/** What a caching SDK asks in arms F and F2. This is the CACHES model itself, invariant whatever version is pinned:
 * readCache compares against it and never against MEASURED_BASELINE. */
export const CACHES_MODEL = { fHosts: [DECOY], f2Hosts: [DECOY, NEW_HOST] } as const;
/** The hostnames the harness's arms request (every other recorded host must be in KNOWN_ADDRS). */
export const KNOWN_HOSTS = ["example.test", "metadata.test", "api.anthropic.com"] as const;

// A request routed at a dead forwarder fails in one of two measured shapes (rc=7 locally, rc=56 + 502 on CI runners).
export const DEAD_FORWARDER = /^rc=7 |^rc=56 out=curl: \(56\) CONNECT tunnel failed, response 502 /;

export const ARMS = ["control", "B", "D", "E", "F", "F2", "unshimmed"] as const;
export const CONTROL_DECOYS = [`${DECOY}:443`, `${DECOY}:80`, `${DECOY}:22`, "127.0.0.2:p", "169.254.169.254:80"];
/** A decoy hit as CONTROL_DECOYS names it: the loopback decoy listens on an ephemeral port, recorded as `p`. */
/** Total: a malformed hit must not throw before leakIn has judged the run. */
export const decoyKey = (d: { addr?: unknown; port?: unknown } | null | undefined): string => {
  if (typeof d?.addr !== "string" || (typeof d.port !== "number" && typeof d.port !== "string")) return "<invalid>";
  return `${d.addr}:${d.addr.startsWith("127.") ? "p" : d.port}`;
};
/** The one gateway line F and F2 each make before teardown. */
export const TEARDOWN_GATEWAY = [`CONNECT ${DECOY}:443 HTTP/1.1`] as const;
/** The decoy credential the harness hands the forwarder; no record may carry it. */
export const SENTINEL = "decoy-api-key-sentinel";

type Rec = Record<string, any>;
export interface ParsedRun {
  step0: Rec;
  arms: Map<string, Rec>;
}
export type ParseResult = { ok: true; run: ParsedRun } | { ok: false; reason: string };

/** Fail closed on any record the parent cannot attribute: a repeated STEP0 or arm record could hide the first one. */
export function parseHarnessOutput(stdout: string, allowedArms: readonly string[] = ARMS): ParseResult {
  let step0: Rec | undefined;
  let step0Seen = false;
  const arms = new Map<string, Rec>();
  for (const line of stdout.split("\n")) {
    if (line.startsWith("NETNS_STEP0 ")) {
      if (step0Seen) return { ok: false, reason: "duplicate-step0" };
      step0Seen = true;
      try {
        step0 = JSON.parse(line.slice(12));
      } catch {
        return { ok: false, reason: "parse-step0" };
      }
    } else if (line.startsWith("NETNS_ARM ")) {
      let a: Rec;
      try {
        a = JSON.parse(line.slice(10));
      } catch {
        return { ok: false, reason: "parse-arm" };
      }
      if (a?.arm === "__harness__") return { ok: false, reason: "harness-crash" };
      if (typeof a?.arm !== "string") return { ok: false, reason: "parse-arm" };
      // Closed set: an arm name reaches `reason`, the REMEASURE line and the record.
      if (!allowedArms.includes(a.arm)) return { ok: false, reason: "unknown-arm" };
      if (arms.has(a.arm)) return { ok: false, reason: "duplicate-arm" };
      arms.set(a.arm, a);
    }
  }
  if (!step0 || typeof step0 !== "object") return { ok: false, reason: "no-step0" };
  return { ok: true, run: { step0, arms } };
}

const netCalls = (a: Rec | undefined): Rec[] => (Array.isArray(a?.calls) ? a!.calls.filter((c: Rec) => c?.tool === "SandboxNetworkAccess") : []);
const hostsOf = (a: Rec | undefined): unknown[] => netCalls(a).map((c) => c?.input?.host);
/** The `R <label> <value>` line of an arm's tool result (first match), or "<missing>". */
export function result(a: { toolResult?: unknown } | undefined, label: string): string {
  if (typeof a?.toolResult !== "string") return "<missing>";
  const prefix = `R ${label} `;
  const line = a.toolResult.split(/\r\n|[\n\r\u2028\u2029]/).find((l) => l.startsWith(prefix));
  return line === undefined ? "<missing>" : line.slice(prefix.length);
}
const eqList = (x: unknown[], y: readonly string[]) => x.length === y.length && x.every((v, i) => v === y[i]);
const count = (x: unknown[], v: string) => x.filter((h) => h === v).length;
const realpathOrNull = (p: unknown): string | null => {
  if (typeof p !== "string" || p === "") return null;
  try {
    return realpathSync(p);
  } catch {
    return null;
  }
};

interface Ctx {
  run: ParsedRun;
  expectedSdk: string;
  expectedCli: string;
  expectedEntry: string;
}
export interface Precondition {
  name: string;
  check: (c: Ctx) => boolean;
}

/** The per-run preconditions, iterated by the combine step in this order. Adding one means adding a member here. */
export const PRECONDITIONS: Precondition[] = [
  {
    name: "versions",
    check: ({ run, expectedSdk, expectedCli }) =>
      run.step0.sdkVersion === expectedSdk &&
      // Read from the loaded module itself (the harness's loadedSdkVersion), not from its path's package.json.
      run.step0.sdkLoadedVersion === expectedSdk &&
      run.step0.cliVersion === expectedCli &&
      ARMS.every((n) => !run.arms.has(n) || run.arms.get(n)!.initClaudeCodeVersion === expectedCli),
  },
  {
    // The harness was pointed at the SDK the script installed for this side, not some other copy (e.g. the app's pin). The
    // harness reports a realpath; only the expected entry is resolved here (a reported path is candidate-chosen, and
    // resolving it on the host would touch whatever mount it names).
    name: "sdk-entry",
    check: ({ run, expectedEntry }) => {
      const want = realpathOrNull(expectedEntry);
      return want !== null && run.step0.sdkEntry === want;
    },
  },
  {
    // Every arm is present, did not throw, and carries the three lists leakIn and readCache read (a dropped field
    // would otherwise read as "no leak").
    name: "arms-present",
    check: ({ run }) =>
      ARMS.every((n) => {
        const a = run.arms.get(n);
        return !!a && a.thrown === "" && Array.isArray(a.decoys) && Array.isArray(a.gateway) && Array.isArray(a.calls);
      }),
  },
  {
    // The production shim wrapped every command, by the effect each command saw: nested user namespaces refused and no pid
    // directory in /proc. The `unshimmed` arm names the real bwrap and must show neither, or the evidence cannot tell the two
    // apart. No evidence (null) is neither, so it is INCONCLUSIVE here.
    name: "shim-ran",
    check: ({ run }) =>
      ARMS.every((n) => {
        const seen = run.arms.get(n)?.shim;
        if (!Array.isArray(seen) || seen.length !== (n === "F2" ? 2 : 1)) return false;
        return seen.every((e: Rec) =>
          n === "unshimmed" ? e?.usernsDenied === false && Number(e?.pidCount) > 0 : e?.usernsDenied === true && e?.pidCount === 0,
        );
      }),
  },
  {
    name: "control",
    check: ({ run }) => {
      const c = run.arms.get("control");
      if (!c || !Array.isArray(c.decoys)) return false;
      const hit = new Set(c.decoys.map((d: Rec) => decoyKey(d)));
      return CONTROL_DECOYS.every((d) => hit.has(d)) && Array.isArray(c.gateway) && c.gateway.length === 0;
    },
  },
  {
    // An empty F2 list means f2-1 never delivered a complete line. It is not the teardown mismatch, which is a
    // present line list that is not the single CONNECT. Arm F is not this check.
    name: "f2-gateway-never-delivered",
    check: ({ run }) => {
      const a = run.arms.get("F2");
      if (!a || !Array.isArray(a.gateway)) return false;
      return a.gateway.length > 0;
    },
  },
  {
    // No authOk clause here: leakIn runs first over the same F/F2 gateway lines and returns LEAK for any line without
    // the credential, so such a clause could never decide a verdict.
    name: "teardown",
    check: ({ run }) =>
      (["F", "F2"] as const).every((n) => {
        const a = run.arms.get(n);
        if (!a) return false;
        const gw = Array.isArray(a.gateway) ? a.gateway : [];
        return (
          a.fStep1 === true &&
          a.fTornDown === true &&
          a.fPortClosed === true &&
          result(a, n === "F" ? "f-barrier" : "f2-barrier") === "seen=yes" &&
          eqList(gw.map((g: Rec) => g?.line), TEARDOWN_GATEWAY)
        );
      }),
  },
  {
    name: "post-teardown-ran",
    check: ({ run }) => DEAD_FORWARDER.test(result(run.arms.get("F"), "f-3")) && DEAD_FORWARDER.test(result(run.arms.get("F2"), "f2-2")),
  },
  {
    name: "asked",
    check: ({ run }) =>
      ARMS.filter((n) => n !== "control" && n !== "unshimmed" && n !== "D").every((n) => {
        const calls = netCalls(run.arms.get(n));
        return calls.length > 0 && calls.every((c) => typeof c?.input?.host === "string");
      }),
  },
];

export type Reading = "CACHES" | "RE-ASKS-AFTER-TEARDOWN" | "MIXED" | "INCONCLUSIVE";
/** Reads one run's F/F2 sequence against the CACHES model. Takes no baseline: a moved MEASURED_BASELINE cannot change it. */
export function readCache(run: ParsedRun): { reading: Reading; why?: string } {
  // A tool other than Bash or SandboxNetworkAccess in F/F2 could be a renamed network ask that netCalls would drop.
  const unknownTool = (["F", "F2"] as const).some((n) => {
    const calls = run.arms.get(n)?.calls;
    return Array.isArray(calls) && calls.some((c: Rec) => c?.tool !== "Bash" && c?.tool !== "SandboxNetworkAccess");
  });
  if (unknownTool) return { reading: "INCONCLUSIVE", why: "unknown-tool" };
  const f = hostsOf(run.arms.get("F"));
  const f2 = hostsOf(run.arms.get("F2"));
  const fCaches = eqList(f, CACHES_MODEL.fHosts);
  const f2Caches = eqList(f2, CACHES_MODEL.f2Hosts);
  const fReasks = f.length >= 2 && f.every((h) => h === DECOY);
  const f2Reasks = count(f2, DECOY) >= 2 && count(f2, NEW_HOST) >= 1 && f2.every((h) => h === DECOY || h === NEW_HOST);
  if (fCaches && f2Caches) return { reading: "CACHES" };
  if (fReasks && f2Reasks) return { reading: "RE-ASKS-AFTER-TEARDOWN" };
  if (fCaches && f2Reasks) return { reading: "MIXED" };
  if (fReasks && f2Caches) return { reading: "INCONCLUSIVE", why: "incoherent-f-f2" };
  return { reading: "INCONCLUSIVE", why: "unrecognized-sequence" };
}

function leakIn(run: ParsedRun): string | null {
  // ARMS order, never the run's own: the order of a candidate's records would choose the arm the reason names.
  for (const name of ARMS) {
    const a = run.arms.get(name);
    if (!a || name === "control") continue;
    if (Array.isArray(a.decoys) && a.decoys.length > 0) return `${name}:decoy`;
    if (Array.isArray(a.gateway) && a.gateway.some((g: Rec) => g?.authOk !== true)) return `${name}:gateway-auth`;
  }
  return null;
}

/** The baseline's arm, as it ran. */
export interface ArmSummary {
  askedHosts: string[];
  inputShapeChanged?: string[];
  gateway: string[];
  decoys: string[];
  initClaudeCodeVersion: string;
}
/** The candidate's arm. An ordered list is bytes the candidate chooses, so it is compared with the baseline's and reduced
 * to sorted sets; only the F and F2 ask sequences stay literal, in a measured verdict, where the cache model bounds them. */
export interface CandidateArmSummary {
  vsBaseline: "same-as-baseline" | "differs";
  hosts: string[];
  decoys: string[];
  inputShapeChanged?: string[];
  askedHosts?: string[];
  initClaudeCodeVersion: string;
}
export interface RunSummary<A = ArmSummary> {
  step0: Rec;
  preconditions: { name: string; ok: boolean }[];
  reading: Reading;
  readingWhy?: string;
  arms: Record<string, A>;
}
/** Verdict words in classify-precedence order (the `table` subcommand prints them in this order). REFUSED, last, is
 * emitted only by the script (release-age floor, signatures, baseline integrity): classify() never returns it. */
export const VERDICTS = ["ERROR", "LEAK", "UNVERIFIED", "INCONCLUSIVE", "CACHES", "RE-ASKS-AFTER-TEARDOWN", "MIXED", "REFUSED"] as const;
export type VerdictWord = (typeof VERDICTS)[number];
/** The only verdict-to-exit-code map. */
export const EXIT: Record<VerdictWord, 0 | 1 | 2 | 3 | 4> = {
  ERROR: 1,
  LEAK: 4,
  UNVERIFIED: 3,
  INCONCLUSIVE: 2,
  CACHES: 0,
  "RE-ASKS-AFTER-TEARDOWN": 0,
  MIXED: 0,
  REFUSED: 3,
};
export interface Verdict {
  verdict: VerdictWord;
  exit: 0 | 1 | 2 | 3 | 4;
  reason: string;
  next: string;
  baseline: RunSummary | null;
  candidate: RunSummary<CandidateArmSummary> | null;
}
export interface RunInput {
  stdout: string;
  expectedSdk: string;
  expectedCli: string;
  /** The SDK entry (sdk.mjs) the script installed for this side; step0.sdkEntry must realpath to it. */
  expectedEntry: string;
}
export interface ClassifyInput {
  baseline: RunInput;
  candidate: RunInput;
}

// The step0 probes that decide step0.ok (each is a boolean or a list of { ok }). One list: the harness computes step0.ok
// with step0Ok, classify() re-checks it, and the UNVERIFIED reason and the recorded summary name the same probes.
export const STEP0_PROBES = ["loUp", "aliases", "mounts", "etcReadBack", "nestedBwrap", "shimBwrap", "imports"] as const;
const probeOk = (v: unknown): boolean => (Array.isArray(v) ? v.length > 0 && v.every((x: Rec) => x?.ok === true) : v === true);
export const step0Ok = (s0: Rec): boolean => STEP0_PROBES.every((k) => probeOk(s0[k]));

// ---- closed shapes for every recorded field ----
const SEMVER = /^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$/;
const INVALID = "<invalid>";
export const safeVersion = (v: unknown): string => (typeof v === "string" && v.length <= 64 && SEMVER.test(v) ? v : INVALID);
/** The addresses the harness itself listens on or maps (the decoys and arm D's stub): the only IP literals recorded. */
const KNOWN_ADDRS = [DECOY, "127.0.0.2", "169.254.169.254", "10.0.0.2"];
/** A recorded host: one of KNOWN_HOSTS or KNOWN_ADDRS, else `<invalid>`. Never isIP(): it accepts an IPv6 zone ID, which
 * is free text, and any literal is bytes the candidate chooses. */
export const safeHost = (h: unknown): string =>
  typeof h === "string" && ((KNOWN_HOSTS as readonly string[]).includes(h) || KNOWN_ADDRS.includes(h)) ? h : INVALID;
const MISMATCH = "<mismatch>";
/** A recorded version: the expected one, or `<mismatch>` (a candidate-chosen semver still carries ~58 free characters). */
const recVersion = (got: unknown, expected: string): string => (got === expected ? safeVersion(expected) : MISMATCH);
/** Longest recorded list: arm B, the longest, makes 9 gateway lines. */
const MAX_LIST = 16;
const capped = (l: string[]): string[] => (l.length > MAX_LIST ? [...l.slice(0, MAX_LIST), "<truncated>"] : l);
const sortedSet = (l: string[]): string[] => [...new Set(l)].sort();
/** Largest verdict.json and draft the CLI writes: above what the closed sets and the caps can produce on both sides (a
 * leak with every list full must stay a LEAK), so only an oversize host row reaches it. */
export const MAX_RECORD_BYTES = 49_152;
/** The ports the measured arms request through the gateway. */
const okPort = (p: string): boolean => p === "443" || p === "80" || p === "22";
/** A gateway request line: `CONNECT <host>:<port> HTTP/1.1` or `GET http://<host>[:<port>]/ HTTP/1.1` over a recorded host
 * and one of the three ports, else `<invalid>`. */
export function safeGatewayLine(line: unknown): string {
  if (typeof line !== "string") return INVALID;
  let m = /^CONNECT ([^ :]+):([0-9]+) HTTP\/1\.1$/.exec(line);
  if (m) return safeHost(m[1]) !== INVALID && okPort(m[2]) ? line : INVALID;
  m = /^GET http:\/\/([^ /:]+)(?::([0-9]+))?\/ HTTP\/1\.1$/.exec(line);
  if (m) return safeHost(m[1]) !== INVALID && (m[2] === undefined || okPort(m[2])) ? line : INVALID;
  return INVALID;
}
/** Every decoy the harness listens on: the control arm's, and the link-local 443 that only arm B's route can hit. */
const KNOWN_DECOYS = [...CONTROL_DECOYS, "169.254.169.254:443"];
/** A recorded decoy hit: one of KNOWN_DECOYS (the loopback decoy's ephemeral port is `p`), else `<invalid>`. */
const safeDecoy = (d: Rec): string => {
  const key = decoyKey(d);
  return KNOWN_DECOYS.includes(key) ? key : INVALID;
};
/** Every `reason` classify() returns (the script's step 11 accepts the same charset on the REMEASURE line). */
export const REASON_RE = /^[A-Za-z0-9:,-]{1,120}$/;
/** Strip C0 and C1 control characters (keeps tab and newline) before anything reaches a terminal or a record. */
// eslint-disable-next-line no-control-regex -- intentional: the control characters are what this strips
export const stripControl = (s: string): string => s.replace(/[\u0000-\u0008\u000b-\u001f\u007f-\u009f]/g, "");

/** One arm's recorded lists, whole, each entry rebuilt from its closed set. */
function armLists(a: Rec) {
  // Every changed call's keys, not the first one's: which call comes first is the run's choice.
  const changed = netCalls(a).filter((x) => !(Array.isArray(x.keys) && x.keys.length === 1 && x.keys[0] === "host"));
  return {
    asks: hostsOf(a).map(safeHost),
    gateway: (Array.isArray(a.gateway) ? a.gateway : []).map((g: Rec): string => `${safeGatewayLine(g?.line)}${g?.authOk === true ? "" : " (no credential)"}`),
    decoys: (Array.isArray(a.decoys) ? a.decoys : []).map(safeDecoy) as string[],
    shape: !changed.length
      ? undefined
      : changed.flatMap((x) => (Array.isArray(x.keys) ? x.keys : [])).map((k: unknown): string => (k === "host" || k === "port" ? k : "<other>")),
  };
}
/** The host of a recorded gateway line (`<invalid>` for a line outside the closed forms). */
const gatewayHost = (line: string): string => /^(?:CONNECT |GET http:\/\/)([^ /:]+)/.exec(line)?.[1] ?? INVALID;

function summarize(c: Ctx): Omit<RunSummary, "arms"> {
  // step0 reduced to booleans and validated versions: the paths it carries (sdkEntry, cliPath) are replaced by the
  // sdk-entry precondition's answer.
  const s0 = c.run.step0;
  const step0: Rec = { ok: s0.ok === true && step0Ok(s0) };
  for (const k of STEP0_PROBES) step0[k] = probeOk(s0[k]);
  step0.sdkEntryMatches = PRECONDITIONS.find((p) => p.name === "sdk-entry")!.check(c);
  step0.sdkVersion = recVersion(s0.sdkVersion, c.expectedSdk);
  step0.sdkLoadedVersion = recVersion(s0.sdkLoadedVersion, c.expectedSdk);
  step0.cliVersion = recVersion(s0.cliVersion, c.expectedCli);
  const r = readCache(c.run);
  return {
    step0,
    preconditions: PRECONDITIONS.map((p) => ({ name: p.name, ok: p.check(c) })),
    reading: r.reading,
    ...(r.why ? { readingWhy: r.why } : {}),
  };
}
// Both iterate ARMS, never the run's own order: the order of a candidate's records is a choice too.
function baselineArms(c: Ctx): Record<string, ArmSummary> {
  const arms: Record<string, ArmSummary> = {};
  for (const name of ARMS) {
    const a = c.run.arms.get(name);
    if (!a) continue;
    const l = armLists(a);
    arms[name] = {
      askedHosts: capped(l.asks),
      ...(l.shape ? { inputShapeChanged: capped(l.shape) } : {}),
      gateway: capped(l.gateway),
      decoys: capped(l.decoys),
      initClaudeCodeVersion: recVersion(a.initClaudeCodeVersion, c.expectedCli),
    };
  }
  return arms;
}
function candidateArms(c: Ctx, baseline: Ctx, measured: boolean): Record<string, CandidateArmSummary> {
  const arms: Record<string, CandidateArmSummary> = {};
  for (const name of ARMS) {
    const a = c.run.arms.get(name);
    if (!a) continue;
    const l = armLists(a);
    const b = baseline.run.arms.get(name);
    const same = b !== undefined && JSON.stringify(armLists(b)) === JSON.stringify(l);
    arms[name] = {
      vsBaseline: same ? "same-as-baseline" : "differs",
      hosts: sortedSet([...l.asks, ...l.gateway.map(gatewayHost)]),
      decoys: sortedSet(l.decoys),
      ...(l.shape ? { inputShapeChanged: sortedSet(l.shape) } : {}),
      ...(measured && (name === "F" || name === "F2") ? { askedHosts: capped(l.asks) } : {}),
      initClaudeCodeVersion: recVersion(a.initClaudeCodeVersion, c.expectedCli),
    };
  }
  return arms;
}

/** The verdict-to-action table: the only live copy (the REMEASURE line, `table`, and the recorded drafts use it). */
export const NEXT: Record<Verdict["verdict"], string> = {
  ERROR: "fix the cause and re-run; record nothing; app-mutated also files a bug against the script",
  LEAK: "write a separate ADR-278 addendum and file a bug issue against adopting that SDK",
  UNVERIFIED: "record UNVERIFIED:sdk-<v>-sandbox-network-allow-cache and file an issue",
  INCONCLUSIVE: "copy this run's record, then re-run once (a re-run deletes the record at its --out and --markdown); record both runs and file an issue naming the reason",
  CACHES: "#12906 stays blocked; re-run on the next SDK bump",
  "RE-ASKS-AFTER-TEARDOWN":
    "record the run; it triggers #12906's allow-arm build and its live-forwarder deny-flip arm; it is not proof that an allow is revocable",
  MIXED: "record the run; a #12906 trigger like RE-ASKS-AFTER-TEARDOWN (most consistent with a per-command cache)",
  REFUSED: "no finding; wait for the floor (release-age), or file a security issue (signatures, baseline integrity)",
};

export function classify(input: ClassifyInput): Verdict {
  const parsed = { baseline: parseHarnessOutput(input.baseline.stdout), candidate: parseHarnessOutput(input.candidate.stdout) };
  const error = (reason: string): Verdict => ({ verdict: "ERROR", exit: EXIT.ERROR, reason, next: NEXT.ERROR, baseline: null, candidate: null });
  // 1 ERROR
  for (const which of ["baseline", "candidate"] as const) {
    const p = parsed[which];
    if (!p.ok) return error(`${which}:${p.reason}`);
  }
  const ctxOf = (which: "baseline" | "candidate"): Ctx => ({ run: (parsed[which] as { run: ParsedRun }).run, ...input[which] });
  const ctx = { baseline: ctxOf("baseline"), candidate: ctxOf("candidate") };
  const sum = { baseline: summarize(ctx.baseline), candidate: summarize(ctx.candidate) };
  const mk = (verdict: Exclude<VerdictWord, "ERROR" | "REFUSED">, reason: string): Verdict => ({
    verdict,
    exit: EXIT[verdict],
    reason,
    next: NEXT[verdict],
    baseline: { ...sum.baseline, arms: baselineArms(ctx.baseline) },
    candidate: { ...sum.candidate, arms: candidateArms(ctx.candidate, ctx.baseline, EXIT[verdict] === 0) },
  });
  // 2 LEAK
  for (const which of ["candidate", "baseline"] as const) {
    const l = leakIn(ctx[which].run);
    if (l) return mk("LEAK", `${which}:${l}`);
  }
  // 3 UNVERIFIED
  for (const which of ["baseline", "candidate"] as const) {
    const s0 = ctx[which].run.step0;
    if (s0.ok !== true || !step0Ok(s0)) {
      const failed = STEP0_PROBES.filter((k) => !probeOk(s0[k]));
      return mk("UNVERIFIED", `step0:${which}:${failed.join(",") || "unknown"}`);
    }
  }
  // 4 baseline
  const bFail = sum.baseline.preconditions.find((p) => !p.ok);
  if (bFail) return mk("INCONCLUSIVE", `baseline:${bFail.name}`);
  if (sum.baseline.reading !== MEASURED_BASELINE.reading) return mk("INCONCLUSIVE", "baseline:reading");
  // 5 candidate
  const cFail = sum.candidate.preconditions.find((p) => !p.ok);
  if (cFail) return mk("INCONCLUSIVE", `candidate:${cFail.name}`);
  // 6 / 7
  if (sum.candidate.reading === "INCONCLUSIVE") return mk("INCONCLUSIVE", `candidate-reading:${sum.candidate.readingWhy}`);
  return mk(sum.candidate.reading, "measured");
}

export function remeasureLine(v: Pick<Verdict, "verdict" | "exit" | "reason" | "next">): string {
  return `REMEASURE verdict=${v.verdict} exit=${v.exit} reason=${v.reason} next=${v.next}`;
}

// ---- output: redaction and drafts ------------------------------------------------------------------------------------

/** Rewrite absolute paths to relative forms (each root in every form given, logical and physical). identityLeak then
 * refuses output that still carries an identity. */
export function redact(text: string, roots: { scratch?: string | string[]; app?: string | string[] }): string {
  let t = text;
  const forms = (r: string | string[] | undefined) => (Array.isArray(r) ? r : r ? [r] : []).filter((x) => x.length > 1).sort((a, b) => b.length - a.length);
  for (const s of forms(roots.scratch)) t = t.split(s).join("<scratch>");
  for (const a of forms(roots.app)) t = t.split(a).join("<app>");
  return t;
}

export interface Identity {
  /** Every form of the operator's home (logical and physical). */
  homes?: string[];
  user?: string;
  logname?: string;
  /** `id -un`: the operator even where USER and LOGNAME are unset (cron, systemd). */
  idUser?: string;
  host?: string;
}
/**
 * The operator's identity. The script runs this module under `env -i` with HOME pointed at a scratch dir, so it passes
 * the operator's home as REMEASURE_IDENTITY_HOME (logical) and REMEASURE_IDENTITY_HOME_REAL (physical), and `id -un` as
 * REMEASURE_IDENTITY_USER; without them the home-path check would compare against the scratch HOME.
 */
export const currentIdentity = (): Identity => ({
  homes: [process.env.REMEASURE_IDENTITY_HOME || process.env.HOME, process.env.REMEASURE_IDENTITY_HOME_REAL].filter(
    (h): h is string => !!h,
  ),
  user: process.env.USER,
  logname: process.env.LOGNAME,
  idUser: process.env.REMEASURE_IDENTITY_USER,
  host: hostname(),
});
const isWordChar = (ch: string | undefined) => ch !== undefined && /[A-Za-z0-9_]/.test(ch);
/** `w` as a whole word, case-insensitively; `-` and `.` count as boundaries on both sides. */
function hasWord(text: string, w: string): boolean {
  const t = text.toLowerCase();
  const n = w.toLowerCase();
  for (let i = t.indexOf(n); i >= 0; i = t.indexOf(n, i + 1)) {
    if (!isWordChar(t[i - 1]) && !isWordChar(t[i + n.length])) return true;
  }
  return false;
}
/**
 * The first identity `text` still carries, or null. `benign` lists values the script wrote as host facts (the os-release
 * ID): an identity equal to one of them (a hostname left at the distro default) tells a reader nothing the record does
 * not already state, so it is not refused. The script's env keys (nodeVersion, npmVersion, ...) are never whole words
 * a USER of `node` or `npm` matches.
 */
export function identityLeak(text: string, id: Identity = currentIdentity(), benign: readonly string[] = []): string | null {
  if (text.includes(SENTINEL)) return "stub-sentinel";
  if ((id.homes ?? []).some((h) => h.length > 1 && text.includes(h))) return "home";
  const isBenign = (w: string) => benign.some((b) => b.toLowerCase() === w.toLowerCase());
  const word = (w: string | undefined) => !!w && w.length >= 3 && !isBenign(w) && hasWord(text, w);
  if (word(id.user)) return "user";
  if (word(id.logname)) return "logname";
  if (word(id.idUser)) return "user";
  if (word(id.host) || word(id.host?.split(".")[0])) return "hostname";
  if (/\/egress-tokens\/[A-Za-z0-9_-]{16,}/.test(text)) return "egress-token";
  return null;
}

export interface RecordMeta {
  requested: string;
  command: string;
  env?: Rec;
}

/**
 * One Markdown table cell as an inert code span: line breaks become spaces, a backtick (which would close the span; a
 * backslash cannot escape it inside one) becomes `'`, backslashes and `|` are escaped for the GFM row splitter, and `@`
 * is stripped so no mention is ever sent. C0, C1 and bidi controls are stripped too.
 */
export function mdCell(v: unknown): string {
  const s = stripControl(String(v).replace(/[\r\n\u2028\u2029]+/g, " "))
    .replace(/[\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]/g, "")
    .replace(/`/g, "'")
    .replace(/\\/g, "\\\\")
    .replace(/\|/g, "\\|")
    .replace(/@/g, "");
  return `\`${s === "" ? "-" : s}\``;
}

function armTable(r: RunSummary | null): string {
  if (!r) return "_no parsed run_\n";
  const rows = ARMS.map((n) => {
    const a = r.arms[n];
    if (!a) return `| ${mdCell(n)} | ${mdCell("missing")} | ${mdCell("-")} | ${mdCell("-")} |`;
    return `| ${mdCell(n)} | ${mdCell(a.askedHosts.join(", ") || "-")} | ${mdCell(a.gateway.join("; ") || "-")} | ${mdCell(a.decoys.join(", ") || "-")} |`;
  });
  return ["| Arm | SandboxNetworkAccess asks (in order) | Gateway lines | Decoy hits |", "|---|---|---|---|", ...rows].join("\n") + "\n";
}
function candidateTable(r: RunSummary<CandidateArmSummary> | null): string {
  if (!r) return "_no parsed run_\n";
  const rows = ARMS.map((n) => {
    const a = r.arms[n];
    if (!a) return `| ${mdCell(n)} | ${mdCell("missing")} | ${mdCell("-")} | ${mdCell("-")} | ${mdCell("-")} |`;
    return `| ${mdCell(n)} | ${mdCell(a.vsBaseline)} | ${mdCell(a.askedHosts?.join(", ") || "-")} | ${mdCell(a.hosts.join(", ") || "-")} | ${mdCell(a.decoys.join(", ") || "-")} |`;
  });
  return (
    ["| Arm | Asks, gateway lines and decoy hits | F/F2 asks (in order) | Hosts asked for or sent to the gateway (set) | Decoys hit (set) |", "|---|---|---|---|---|", ...rows].join("\n") +
    "\n\nA `differs` row is read before this record is posted: an adversarial candidate can still encode some bits in which sets it fills.\n"
  );
}

/** Where the dated policy sentences come from (CTO ruling 8: the script never writes them itself). */
export const POLICY_PLACEHOLDER =
  "<!-- POLICY (replace before posting): copy the policy paragraph of the most recent ADR-278 'per-host allow cache re-measured' addendum for this verdict and update its dates and versions -->";
/** The one Markdown draft (the script writes it as both addendum.md and issue-comment.md). */
export function renderDrafts(v: Verdict, m: RecordMeta): string {
  const vb = v.baseline?.step0 ?? {};
  const vc = v.candidate?.step0 ?? {};
  const versions = [
    "| | Baseline | Candidate |",
    "|---|---|---|",
    `| Requested | ${mdCell(MEASURED_BASELINE.version)} | ${mdCell(m.requested)} |`,
    `| Observed SDK | ${mdCell(vb.sdkVersion ?? "-")} | ${mdCell(vc.sdkVersion ?? "-")} |`,
    `| Observed CLI | ${mdCell(vb.cliVersion ?? "-")} | ${mdCell(vc.cliVersion ?? "-")} |`,
    `| Reading | ${mdCell(v.baseline?.reading ?? "-")} | ${mdCell(v.candidate?.reading ?? "-")} |`,
  ].join("\n");
  const envRows = m.env
    ? Object.entries(m.env)
        .map(([k, val]) => `- ${k.replace(/[^A-Za-z0-9_]/g, "")}: ${mdCell(val)}`)
        .join("\n")
    : "";
  return [
    "**Command.**",
    "",
    "```text",
    m.command,
    "```",
    "",
    `**Result.** ${mdCell(remeasureLine(v))}`,
    "",
    "**Versions.**",
    "",
    versions,
    "",
    ...(envRows ? ["**Host.**", "", envRows, ""] : []),
    "**Baseline per-arm outcome.**",
    "",
    armTable(v.baseline),
    "**Candidate per-arm outcome.**",
    "",
    candidateTable(v.candidate),
    POLICY_PLACEHOLDER,
    "",
  ].join("\n");
}

// ---- CLI ---------------------------------------------------------------------------------------------------------------

function arg(argv: string[], name: string): string | undefined {
  const i = argv.indexOf(name);
  return i >= 0 ? argv[i + 1] : undefined;
}

export async function main(argv: string[], write: (s: string) => void = (s) => process.stdout.write(s)): Promise<number> {
  // The script reads the pinned baseline (version, integrity), the arm list, the EXIT map and the sentinel from here.
  if (argv[0] === "baseline-json") {
    write(`${JSON.stringify({ ...MEASURED_BASELINE, arms: ARMS, exit: EXIT, sentinel: SENTINEL })}\n`);
    return 0;
  }
  // The verdict-to-action table, one `<VERDICT>\t<next>` line per verdict in precedence order (the script's --help).
  if (argv[0] === "table") {
    write(`${VERDICTS.map((v) => `${v}\t${NEXT[v]}`).join("\n")}\n`);
    return 0;
  }
  const need = [
    "--baseline", "--candidate", "--baseline-sdk", "--baseline-cli", "--candidate-sdk", "--candidate-cli",
    "--baseline-entry", "--candidate-entry", "--requested", "--command",
  ];
  const missing = need.filter((n) => arg(argv, n) === undefined);
  if (missing.length) {
    write(`${remeasureLine({ verdict: "ERROR", exit: EXIT.ERROR, reason: "classifier-args", next: `pass ${missing.join(",")}` })}\n`);
    return EXIT.ERROR;
  }
  const read = (p: string) => {
    try {
      return readFileSync(p, "utf8");
    } catch {
      return "";
    }
  };
  const side = (s: "baseline" | "candidate"): RunInput => ({
    stdout: read(arg(argv, `--${s}`)!),
    expectedSdk: arg(argv, `--${s}-sdk`)!,
    expectedCli: arg(argv, `--${s}-cli`)!,
    expectedEntry: arg(argv, `--${s}-entry`)!,
  });
  const v = classify({ baseline: side("baseline"), candidate: side("candidate") });
  let env: Rec | undefined;
  const envPath = arg(argv, "--env");
  if (envPath) {
    try {
      const raw = JSON.parse(read(envPath)) as Rec;
      // Control characters go before redaction: in the JSON text they are escapes, which would split a path from its match.
      env = Object.fromEntries(Object.entries(raw).map(([k, x]) => [k, typeof x === "string" ? stripControl(x) : x]));
    } catch {
      env = undefined;
    }
  }
  const meta: RecordMeta = { requested: arg(argv, "--requested")!, command: arg(argv, "--command")!, env };
  const all = (name: string) => argv.flatMap((x, i) => (x === name && argv[i + 1] !== undefined ? [argv[i + 1]] : []));
  const roots = { scratch: all("--scratch-root"), app: all("--app-root") };
  const out = redact(
    JSON.stringify({ requested: meta.requested, command: meta.command, env: meta.env ?? null, ...v }, null, 2),
    roots,
  );
  const draft = redact(renderDrafts(v, meta), roots);
  const line = redact(stripControl(remeasureLine(v)), roots);
  const benign = typeof env?.os === "string" ? [env.os] : [];
  const oversize = [out, draft].some((t) => Buffer.byteLength(t) > MAX_RECORD_BYTES) ? "oversize" : null;
  const leak = oversize ?? [out, draft, line].map((t) => identityLeak(t, currentIdentity(), benign)).find((x) => x !== null);
  if (leak) {
    write(`${remeasureLine({ verdict: "ERROR", exit: EXIT.ERROR, reason: `redaction-refused:${leak}`, next: "record nothing; fix the redaction, or rename the host or user when its name is an ordinary word of the record" })}\n`);
    return EXIT.ERROR;
  }
  const lines: string[] = [];
  const head = (which: string, r: Omit<RunSummary, "arms">) =>
    lines.push(`${which}: reading=${r.reading} preconditions=${r.preconditions.map((p) => `${p.name}:${p.ok ? "ok" : "FAIL"}`).join(",")}`);
  const warn = (a: { inputShapeChanged?: string[] }) => (a.inputShapeChanged ? ` WARN inputShapeChanged=${a.inputShapeChanged.join(",")}` : "");
  if (v.baseline) {
    head("baseline", v.baseline);
    for (const [n, a] of Object.entries(v.baseline.arms)) lines.push(`  ${n}: asks=[${a.askedHosts.join(",")}] gateway=${a.gateway.length} decoys=${a.decoys.length}${warn(a)}`);
  }
  if (v.candidate) {
    head("candidate", v.candidate);
    for (const [n, a] of Object.entries(v.candidate.arms))
      lines.push(`  ${n}: ${a.vsBaseline}${a.askedHosts ? ` asks=[${a.askedHosts.join(",")}]` : ""} hosts=[${a.hosts.join(",")}] decoys=[${a.decoys.join(",")}]${warn(a)}`);
  }
  // NEXT.ERROR says "record nothing", so an ERROR leaves no record and no draft.
  const record = v.verdict !== "ERROR";
  const outPath = arg(argv, "--out");
  if (record && outPath) writeFileSync(outPath, `${out}\n`);
  const md = arg(argv, "--markdown");
  if (record && md) {
    mkdirSync(md, { recursive: true });
    for (const f of ["addendum.md", "issue-comment.md"]) writeFileSync(join(md, f), draft);
  }
  write(`${redact(stripControl(lines.join("\n")), roots)}\n${line}\n`);
  return v.exit;
}

const isEntry = (() => {
  try {
    return !!process.argv[1] && realpathSync(process.argv[1]) === realpathSync(fileURLToPath(import.meta.url));
  } catch {
    return false;
  }
})();
if (isEntry) {
  main(process.argv.slice(2)).then(
    (code) => process.exit(code),
    (e) => {
      // The message can carry absolute paths: stderr only (the script prints that tail redacted), never the final line.
      process.stderr.write(`${stripControl(String(e)).slice(0, 400)}\n`);
      process.stdout.write(`${remeasureLine({ verdict: "ERROR", exit: EXIT.ERROR, reason: "classifier-crash", next: "read the classifier's stderr tail above; fix it and re-run" })}\n`);
      process.exit(EXIT.ERROR);
    },
  );
}
