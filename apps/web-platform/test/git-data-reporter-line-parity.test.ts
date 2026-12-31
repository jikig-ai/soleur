// Parity between the read side and the emit side of the per-host quiet-window reporter line (#11704, PR 11713 fix round,
// hardened in Vehicle #3 `web1-freeze-admission-prerequisite`, Ref #14081).
//
// scripts/followthroughs/git-data-replication-signal.sh counts a Better Stack row as a "reporter row" when its raw text matches
// REPORTER_RE (the `match(raw, ...)` in its SQL), and reads the live-session count with `extract(raw, 'agent_sessions_live=([0-9]+)')`.
// The emitter is formatLiveSessionsLine (server/quiet-window.ts).
//
// Positive parity: valid integer counts + authoritative flag MUST match REPORTER_RE and liveExtractRe().
// Negative (fail-closed) parity (CTO Fork T2): invalid/NaN/negative/non-finite/non-integer counts, thrown readCounts (null),
// or unknown flag reads MUST emit literal `unknown` tokens and MUST FAIL REPORTER_RE so downstream readers classify the host
// as READ_UNCLEAN (exit 2) rather than false-0 NO_SESSIONS.
//
// LIVE_RE parity (#12867): every line with a numeric live count of 1 or more MUST match LIVE_RE, also when its pause flag or refusal
// count reads `unknown`, and no other line may.
//
// Reads a file outside the app (the signal script), so it is registered in test/repo-wide-suites.ts.
import { describe, it, expect, vi } from "vitest";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";

vi.mock("@/lib/feature-flags/server", () => ({
  readNewAgentSessionsPausedDetailed: vi.fn(),
}));
vi.mock("@/server/observability", () => ({
  warnSilentFallback: vi.fn(),
  infoSilentFallback: vi.fn(),
  reportSilentFallback: vi.fn(),
}));
vi.mock("@/server/logger", () => ({
  default: { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() },
  createChildLogger: () => ({ info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() }),
}));

import { formatLiveSessionsLine } from "@/server/quiet-window";
import type { NewAgentSessionsPausedRead } from "@/lib/feature-flags/server";

const SIGNAL_SCRIPT = resolve(__dirname, "../../../scripts/followthroughs/git-data-replication-signal.sh");
const SRC = readFileSync(SIGNAL_SCRIPT, "utf8");

function reporterRe(): RegExp {
  const m = /^REPORTER_RE='([^']+)'$/m.exec(SRC);
  expect(m, "REPORTER_RE assignment not found in the signal script").not.toBeNull();
  return new RegExp(m![1]);
}

function liveExtractRe(): RegExp {
  const m = /extract\(raw,'(agent_sessions_live=\(\[0-9\]\+\))'\)/.exec(SRC);
  expect(m, "the agent_sessions_live extract() not found in the signal script SQL").not.toBeNull();
  return new RegExp(m![1]);
}

function liveRe(): RegExp {
  const m = /^LIVE_RE='([^']+)'$/m.exec(SRC);
  expect(m, "LIVE_RE assignment not found in the signal script").not.toBeNull();
  return new RegExp(m![1]);
}

const VALID_CASES: Array<{
  name: string;
  counts: NonNullable<Parameters<typeof formatLiveSessionsLine>[0]>;
  flag: NewAgentSessionsPausedRead;
}> = [
  { name: "idle, not paused", counts: { ccQueries: 0, legacySessions: 0 }, flag: { status: "authoritative", paused: false } },
  { name: "idle, paused", counts: { ccQueries: 0, legacySessions: 0 }, flag: { status: "authoritative", paused: true } },
  { name: "live sessions of every kind", counts: { ccQueries: 2, legacySessions: 1, startingSessions: 3, refusedSinceLast: 4 }, flag: { status: "authoritative", paused: false } },
  { name: "paused with refusals", counts: { ccQueries: 0, legacySessions: 0, refusedSinceLast: 7 }, flag: { status: "authoritative", paused: true } },
  { name: "counts at the cap", counts: { ccQueries: 5e9, legacySessions: 1, startingSessions: 0, refusedSinceLast: 5e9 }, flag: { status: "authoritative", paused: false } },
];

const FAIL_CLOSED_CASES: Array<{
  name: string;
  counts: Parameters<typeof formatLiveSessionsLine>[0];
  flag: NewAgentSessionsPausedRead;
}> = [
  { name: "NaN/negative/Infinity counts emit unknown", counts: { ccQueries: Number.NaN, legacySessions: -3, startingSessions: Infinity }, flag: { status: "authoritative", paused: false } },
  { name: "non-integer count emits unknown", counts: { ccQueries: 1.5, legacySessions: 0 }, flag: { status: "authoritative", paused: true } },
  { name: "a live session beside an unreadable refusal count emits unknown", counts: { ccQueries: 1, legacySessions: 0, refusedSinceLast: Number.NaN }, flag: { status: "authoritative", paused: false } },
  { name: "null counts (thrown readCounts) emits unknown", counts: null, flag: { status: "authoritative", paused: true } },
  { name: "unknown/no-client flag emits unknown", counts: { ccQueries: 0, legacySessions: 0 }, flag: { status: "unknown", reason: "no-client" } },
  { name: "unknown/fallback flag emits unknown", counts: { ccQueries: 0, legacySessions: 0 }, flag: { status: "unknown", reason: "fallback" } },
  { name: "unknown/stale flag emits unknown", counts: { ccQueries: 0, legacySessions: 0 }, flag: { status: "unknown", reason: "stale" } },
  { name: "unknown/error flag emits unknown", counts: { ccQueries: 0, legacySessions: 0 }, flag: { status: "unknown", reason: "error" } },
];

describe("quiet-window reporter line: REPORTER_RE parity with formatLiveSessionsLine", () => {
  it.each(VALID_CASES)("REPORTER_RE (from the signal script) matches the line emitted for: $name", ({ counts, flag }) => {
    const line = formatLiveSessionsLine(counts, flag);
    expect(reporterRe().test(line)).toBe(true);
  });

  it.each(VALID_CASES)("the signal script's agent_sessions_live extract reads the emitted live count for: $name", ({ counts, flag }) => {
    const line = formatLiveSessionsLine(counts, flag);
    const m = liveExtractRe().exec(line);
    expect(m).not.toBeNull();
    expect(m![1]).toBe(/^agent_sessions_live=(\d+) /.exec(line)![1]);
  });

  it.each(FAIL_CLOSED_CASES)("fail-closed negative parity: REPORTER_RE REJECTS degraded line ($name) -> READ_UNCLEAN", ({ counts, flag }) => {
    const line = formatLiveSessionsLine(counts, flag);
    expect(line).toContain("unknown");
    expect(reporterRe().test(line)).toBe(false);
  });

  it.each([...VALID_CASES, ...FAIL_CLOSED_CASES])("LIVE_RE matches exactly the lines that show a live session: $name", ({ counts, flag }) => {
    const line = formatLiveSessionsLine(counts, flag);
    expect(liveRe().test(line)).toBe(/^agent_sessions_live=[1-9]/.test(line));
  });

  it.each(["no-client", "fallback", "stale", "error"] as const)("a live session beside an unknown pause flag (%s) counts as live, not as a clean row", (reason) => {
    const line = formatLiveSessionsLine({ ccQueries: 1, legacySessions: 0 }, { status: "unknown", reason });
    expect(line).toContain("new_sessions_paused=unknown");
    expect(liveRe().test(line)).toBe(true);
    expect(reporterRe().test(line)).toBe(false);
  });

  it("the regex is not vacuous: it rejects a changed grammar", () => {
    const re = reporterRe();
    const good = formatLiveSessionsLine({ ccQueries: 1, legacySessions: 0 }, { status: "authoritative", paused: false });
    expect(re.test(good)).toBe(true);
    expect(re.test(good.replace("refused_since_last", "refused_total"))).toBe(false);
    expect(re.test(good.replace("new_sessions_paused=0", "new_sessions_paused=2"))).toBe(false);
    expect(re.test(good.replace(/ starting=\d+/, ""))).toBe(false);
    expect(re.test("agent_sessions_live=1")).toBe(false);
  });
});
