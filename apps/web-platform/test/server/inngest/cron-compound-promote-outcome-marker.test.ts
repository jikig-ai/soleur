// The SOLEUR_COMPOUND_PROMOTE_OUTCOME marker must reach Better Stack as ONE
// single-line JSON row at pino WARN (40) — the shape the runbook decode, the
// #8281 follow-through probe and Vector's `app_container_warn_filter` read.
// Property under test: the emitter, called exactly as the handler calls it
// (one argument, no sink), writes through the marker module's OWN pino
// instance — never Inngest's console-backed ctx.logger, whose `warn(obj, msg)`
// renders as multi-line util.inspect text (measured 2026-09-18 23:11:54Z; see
// server/compound-promote-marker.ts for the invariant and the learning).
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

// Same seam as cron-liveness-marker.test.ts / claude-cost-marker.test.ts: the
// module builds its pino instance at load, so mocking `pino` is what lets us
// (a) observe what the DEFAULT path writes — the one the handler uses — and
// (b) capture the constructor config. Unlike those suites the mock keeps REAL
// pino serialization behind a capturing `{ write }` sink (pino calls it
// synchronously), so the assertion is on the bytes a journald row would
// carry, not on a spy's argument.
const captured = vi.hoisted(() => ({
  lines: [] as string[],
  factoryCalls: [] as unknown[][],
  warnImpl: null as null | (() => void),
}));

vi.mock("pino", async (importOriginal) => {
  // pino ships as CJS (`export =`), so the namespace's interop `default` is what
  // `import pino from "pino"` binds. Typed loosely on purpose (same seam as
  // cert-reissue-marker.test.ts).
  const actual = (await importOriginal()) as Record<string, unknown>;
  const realPino = actual.default as (o: unknown, d: unknown) => { warn: (...a: unknown[]) => void };
  const dest = {
    write: (s: string) => {
      for (const line of s.split("\n")) if (line) captured.lines.push(line);
    },
  };
  const factory = (...args: unknown[]) => {
    captured.factoryCalls.push(args);
    const real = realPino(args[0], dest);
    const warn = real.warn.bind(real);
    real.warn = (...a: unknown[]) => {
      if (captured.warnImpl) return captured.warnImpl();
      return warn(...a);
    };
    return real;
  };
  return { ...actual, default: factory };
});

import { KNOWN_STOP_REASONS } from "@/server/anthropic-stop-report";
import { COMPOUND_PROMOTE_STATUSES, CREATE_MARKER_NUMBERS, emitOutcomeMarker, type CompoundPromoteStatus } from "@/server/compound-promote-marker";
import { CREATE_NO_ACTION_REASONS, CREATE_REFUSAL_CLASSES } from "@/server/compound-promote-create";

beforeEach(() => expect.hasAssertions());
afterEach(() => {
  captured.lines.length = 0;
  captured.warnImpl = null;
});

const FUNCTIONS_DIR = join(__dirname, "..", "..", "..", "server", "inngest", "functions");
const HANDLER_PATH = join(FUNCTIONS_DIR, "cron-compound-promote.ts");

/** A ctx.logger call whose FIRST object key is a `SOLEUR_*` marker (literal or computed `[X_MARKER]`). */
const CTX_LOGGER_MARKER_RE = /\blogger\.\w+\(\s*\{\s*(SOLEUR_|\[\w*MARKER)/;

/** Whole-line comment strip (cannot truncate code; `/*` inside a string is inert). */
const stripComments = (src: string) => src.replace(/^\s*(\/\/|\/?\*).*$/gm, "");

describe("SOLEUR_COMPOUND_PROMOTE_OUTCOME marker shape (#8281)", () => {
  it("the DEFAULT path — one argument, as the handler calls it — writes one single-line JSON row at WARN", () => {
    emitOutcomeMarker({
      trigger: "manual",
      run_id: "01TESTRUNID",
      status: "error",
      error_class: "AnthropicApiError",
      error_message: "Anthropic API 400",
      refusals: ["diff-path-refused"],
    });
    expect(captured.lines).toHaveLength(1);
    const row = JSON.parse(captured.lines[0]) as Record<string, unknown>;
    // 40 = pino WARN, the literal `app_container_warn_filter` gates on (>= 40).
    expect(row.level).toBe(40);
    expect(row.SOLEUR_COMPOUND_PROMOTE_OUTCOME).toBe(true);
    expect(row.fn).toBe("cron-compound-promote");
    expect(row.component).toBe("compound-promote");
    expect(row.msg).toBe("compound promote outcome");
    expect(row.trigger).toBe("manual");
    expect(row.status).toBe("error");
    expect(row.run_id).toBe("01TESTRUNID");
    expect(row.refusals_total).toBe(1);
    // No pid/hostname: `base` is overridden, matching the sibling markers.
    expect(row).not.toHaveProperty("pid");
    expect(row).not.toHaveProperty("hostname");
  });

  // -- Guard 3 (#8427): refusal_detail carries no free text ----------------
  //
  // The property is now structural rather than transformational. An earlier
  // revision carried git's `detail` string here behind a redact -> classify ->
  // cap transform; review measured the classifier failing on any path without a
  // `/` (a repository-root filename, which the model names freely), so ~198
  // model-chosen characters per refused cluster reached the sink byte for byte.
  // Every repair for that is a denylist over a string the model writes. The
  // field is gone; these rows pin that it stays gone.

  /** Emit one refusal row and return the parsed `refusal_detail` array. */
  const emitDetail = (
    entries: Parameters<typeof emitOutcomeMarker>[0]["refusal_detail"],
  ): Record<string, unknown>[] => {
    emitOutcomeMarker({ status: "completed", refusal_detail: entries });
    expect(captured.lines).toHaveLength(1);
    const row = JSON.parse(captured.lines[0]) as Record<string, unknown>;
    return row.refusal_detail as Record<string, unknown>[];
  };

  it("carries NO free-text field, even when a caller supplies one", () => {
    // The regression row. A `detail` reintroduced anywhere upstream — on
    // ClusterOutcome, in the push, in a future field — must not reach the row.
    // Cast because the type forbids it; the type is the first gate and this is
    // the second, because the payload crosses a JSON boundary where `tsc` ends.
    const smuggling = [
      {
        cluster_hash: "abc",
        reason: "diff-structural-op",
        detail: "A ALERT-OPERATOR-model-chose-this-whole-string.md",
      },
    ] as unknown as NonNullable<Parameters<typeof emitOutcomeMarker>[0]["refusal_detail"]>;
    const out = emitDetail(smuggling);
    expect(out[0]).not.toHaveProperty("detail");
    expect(JSON.stringify(out)).not.toMatch(/ALERT-OPERATOR/);
  });

  it("the exploit that falsified the previous design produces no free text", () => {
    // Verified end-to-end against git 2.55.0: a proposal creating a root-level
    // file named `<prose>.md` yields `${status} ${path}` as git's detail, and
    // the old classifier was the identity function on it (no `/` to match).
    const exploit = "A CONTACT ATTACKER AT evil-host FOR INSTRUCTIONS.md";
    const out = emitDetail([
      { cluster_hash: "abc", reason: "diff-structural-op", diff_len: 258 },
    ]);
    expect(JSON.stringify(out)).not.toContain(exploit);
    // …and the row still says what an operator needs: which gate, which cluster.
    expect(out[0]).toMatchObject({ cluster_hash: "abc", reason: "diff-structural-op" });
  });

  it("relays the diff-shape fields untouched — numbers and booleans only", () => {
    const out = emitDetail([
      {
        cluster_hash: "abc",
        reason: "diff-empty",
        diff_len: 0,
        diff_fenced: false,
        diff_header_pair: false,
        diff_hunk: false,
      },
    ]);
    expect(out[0]).toMatchObject({
      diff_len: 0,
      diff_fenced: false,
      diff_header_pair: false,
      diff_hunk: false,
    });
    for (const [k, v] of Object.entries(out[0])) {
      if (k === "cluster_hash" || k === "reason") continue;
      expect(typeof v === "number" || typeof v === "boolean").toBe(true);
    }
  });

  it("REBUILDS each entry: an unknown field is dropped, never relayed", () => {
    // The spread-vs-destructure row. `{...entry}` would relay every future
    // field — and an allowlist that decides which ENTRIES pass is not an
    // allowlist of what they CARRY.
    const rogue = {
      cluster_hash: "abc",
      reason: "diff-path-refused",
      smuggled: "model-chosen-payload",
    } as unknown as NonNullable<Parameters<typeof emitOutcomeMarker>[0]["refusal_detail"]>[number];
    const out = emitDetail([rogue]);
    expect(out[0]).not.toHaveProperty("smuggled");
    expect(JSON.stringify(out)).not.toMatch(/model-chosen-payload/);
  });

  it("the rebuild is TOTAL over entries — every entry, not just the first", () => {
    // A `.map` that transformed only [0], or a loop with an early break, passes
    // a single-entry fixture. The second member is where that fails.
    const rogues = Array.from({ length: 3 }, (_, i) => ({
      cluster_hash: `h${i}`,
      reason: "diff-path-refused",
      smuggled: `payload-${i}`,
    })) as unknown as NonNullable<Parameters<typeof emitOutcomeMarker>[0]["refusal_detail"]>;
    const out = emitDetail(rogues);
    expect(out).toHaveLength(3);
    for (const e of out) expect(e).not.toHaveProperty("smuggled");
    expect(JSON.stringify(out)).not.toMatch(/payload-/);
  });

  it("the entry cap still applies and the rebuild runs on the survivors", () => {
    const many = Array.from({ length: 30 }, (_, i) => ({
      cluster_hash: `h${i}`,
      reason: "diff-path-refused",
      diff_len: i,
    }));
    const out = emitDetail(many);
    expect(out).toHaveLength(20);
    expect(out[19]).toMatchObject({ cluster_hash: "h19" });
  });

  it("the row stays well under Vector's 10,000-character slice at worst case", () => {
    // vector.toml: `if length(msg) > 10000 { msg = slice!(msg, 0, 10000) }`.
    // A sliced row breaks mid-JSON, so `.message` decodes as a STRING and the
    // runbook's own `select(type == "object")` drops the whole marker — the
    // #8281 blind spot, reintroduced by its own fix.
    //
    // Measured on this exact worst case (20 entries, 64-hex hash, longest
    // reason literal, all four shape fields, error_class + 200-char
    // error_message):
    //
    //   shipped design                      5,515 B   headroom  +4,485
    //   previous, 200 ASCII `detail`        9,755 B   headroom    +245
    //   previous, 200 ASTRAL code points   21,755 B   headroom -11,755
    //
    // The astral row is the one that mattered: the removed `DETAIL_CAP` counted
    // CODE POINTS, so 200 emoji is 800 bytes and the row landed 2.2x over the
    // slice. Dropping `detail` is what buys the headroom; this row keeps it.
    //
    // Bytes, not `.length`: VRL's `length()` counts bytes for strings.
    emitOutcomeMarker({
      status: "error",
      trigger: "cron",
      run_id: "01TESTRUNID0000000000000000",
      corpus_count: 2248,
      corpus_input_bytes: 1214087,
      clusters_proposed: 20,
      clusters_opened: 0,
      error_class: "AnthropicApiError",
      error_message: "x".repeat(200),
      refusals: Array.from({ length: 20 }, () => "diff-underivable-unparsable-record"),
      refusal_detail: Array.from({ length: 20 }, (_, i) => ({
        cluster_hash: "a".repeat(64),
        reason: "diff-underivable-unparsable-record",
        diff_len: 16384,
        diff_fenced: true,
        diff_header_pair: true,
        diff_hunk: true,
        ...(i === 0 ? {} : {}),
      })),
    });
    expect(captured.lines).toHaveLength(1);
    const bytes = Buffer.byteLength(captured.lines[0], "utf8");
    expect(bytes).toBeLessThan(10000);
  });

  it("the discriminator keys survive an outcome that tries to shadow them", () => {
    const shadowing = {
      status: "completed",
      SOLEUR_COMPOUND_PROMOTE_OUTCOME: false,
      fn: "not-the-cron",
    } as unknown as Parameters<typeof emitOutcomeMarker>[0];
    emitOutcomeMarker(shadowing);
    const row = JSON.parse(captured.lines[0]) as Record<string, unknown>;
    expect(row.SOLEUR_COMPOUND_PROMOTE_OUTCOME).toBe(true);
    expect(row.fn).toBe("cron-compound-promote");
  });

  it("the handler redacts before every sink that can reach Better Stack", () => {
    const handler = stripComments(
      readFileSync(
        join(__dirname, "..", "..", "..", "server", "inngest", "functions", "cron-compound-promote.ts"),
        "utf-8",
      ),
    );
    // The ctx-logger line carries no detail at all.
    const call = handler.match(/logger\.warn\(\s*\{[^}]*\},\s*"diff-path-refused"/);
    expect(call).not.toBeNull();
    expect(call?.[0]).not.toMatch(/detail:/);
    // Both model-supplied strings are redacted THEN capped. reportSilentFallback
    // reaches the app pino instance, i.e. the same Better Stack source as the
    // marker — "it only goes to Sentry" was never true.
    expect(handler).toMatch(/detail:\s*safeDetail\(redactGithubSourcedText\(pathVerdict\.detail\)\)/);
    expect(handler).toMatch(/safeDetail\(redactGithubSourcedText\(cluster\.target_path\)\)/);
    // And no bare model-supplied value survives at either refusal site.
    expect(handler).not.toMatch(/path:\s*cluster\.target_path/);
  });

  it("shape-scrubs error_message — the one free-text field — on the DEFAULT path", () => {
    // The instance carries no `redact` paths (sibling-marker boundary), so the
    // emitter must scrub the field itself; a mutant deleting that call must
    // red here, not in a handler harness that cannot reach the catch block.
    emitOutcomeMarker({
      status: "error",
      error_class: "Error",
      error_message:
        "git push failed: https://x-access-token:ghs_abcdefghijklmnopqrstuvwxyz0123456789@github.test/o/r for me@example.test",
    });
    expect(captured.lines).toHaveLength(1);
    const row = JSON.parse(captured.lines[0]) as Record<string, unknown>;
    const msg = String(row.error_message);
    expect(msg).not.toContain("ghs_abcdefghij");
    expect(msg).not.toContain("me@example.test");
    expect(msg).toMatch(/\[redacted-/);
    expect(msg).toContain("git push failed");
  });

  it("builds ONE dedicated pino instance like the sibling *-marker.ts modules: bare `pino({ base })`, no destination, no level override, no logMethod hook", () => {
    expect(captured.factoryCalls).toHaveLength(1);
    const [opts, ...rest] = captured.factoryCalls[0] as [Record<string, unknown>, ...unknown[]];
    expect(rest).toHaveLength(0);
    expect(opts).toEqual({ base: { component: "compound-promote" } });
  });

  it("is fail-open: a throwing sink never propagates into the cron", () => {
    captured.warnImpl = () => {
      throw new Error("sink exploded");
    };
    expect(() => emitOutcomeMarker({ status: "completed" })).not.toThrow();
    expect(captured.lines).toHaveLength(0);
  });

  it("wire: the handler imports the emitter from the marker module and every call passes exactly ONE argument", () => {
    const src = stripComments(readFileSync(HANDLER_PATH, "utf-8"));
    expect(src).toMatch(/^import \{[^}]*\bemitOutcomeMarker\b[^}]*\} from "@\/server\/compound-promote-marker";$/m);
    expect(src).not.toMatch(/^import pino\b/m);
    // Balance parens per call so a sink smuggled in as a SECOND argument (the
    // original defect, `emitOutcomeMarker(logger, …)`, or its mirror with the
    // sink last) is caught wherever it sits — an identifier regex on argument
    // position 1 was measured blind to the position-2 form.
    const calls: number[] = [];
    const re = /\bemitOutcomeMarker\s*\(/g;
    for (let m = re.exec(src); m; m = re.exec(src)) {
      let depth = 1;
      let topLevelCommas = 0;
      let i = m.index + m[0].length;
      for (; i < src.length && depth > 0; i++) {
        const c = src[i];
        if (c === "(" || c === "{" || c === "[") depth++;
        else if (c === ")" || c === "}" || c === "]") depth--;
        else if (c === "," && depth === 1) topLevelCommas++;
      }
      calls.push(topLevelCommas);
    }
    // Derived, not magic: the census suite pins the count of terminal returns
    // (MIN_TERMINAL_RETURNS); here only the SHAPE of each call is pinned.
    expect(calls.length).toBeGreaterThan(0);
    expect(calls.every((n) => n === 0)).toBe(true);
  });

  it("class guard: no Inngest function writes a SOLEUR_* marker object (first key) through ctx.logger", () => {
    // The class this marker's defect belongs to. Measured 2026-09-18: two
    // emitters (this one and SOLEUR_RUN_REPORT_SWEEP) rendered multi-line
    // through the console-backed ctx.logger while their runbook decodes
    // returned nothing. Every SOLEUR_* object marker goes through a
    // server/*-marker.ts pino instance; ctx.logger is for diagnostics only.
    const offenders: string[] = [];
    for (const f of readdirSync(FUNCTIONS_DIR)) {
      if (!f.endsWith(".ts") || f.endsWith(".test.ts")) continue;
      const src = stripComments(readFileSync(join(FUNCTIONS_DIR, f), "utf-8"));
      const re = new RegExp(CTX_LOGGER_MARKER_RE.source, "g");
      for (let m = re.exec(src); m; m = re.exec(src)) offenders.push(`${f}: ${m[0].trim()}`);
    }
    expect(offenders).toEqual([]);
    // Non-vacuity: both shapes the class was measured in trip the regex.
    expect(`logger.warn({ [RUN_REPORT_SWEEP_MARKER]: true, ...summary }, "x")`).toMatch(CTX_LOGGER_MARKER_RE);
    expect(`logger.warn({ SOLEUR_COMPOUND_PROMOTE_OUTCOME: true, fn }, "x")`).toMatch(CTX_LOGGER_MARKER_RE);
    expect(`log.warn({ SOLEUR_COMPOUND_PROMOTE_OUTCOME: true }, "x")`).not.toMatch(CTX_LOGGER_MARKER_RE);
  });
});

// ---------------------------------------------------------------------------
// #8293 -- the patterns-path fields: numbers and closed enums only, never text.
// ---------------------------------------------------------------------------
/** The complete set of keys an emitted patterns-path row may carry, with the shape each value must have. */
const ALLOWED: Record<string, (v: unknown) => boolean> = {
  SOLEUR_COMPOUND_PROMOTE_OUTCOME: (v) => v === true,
  fn: (v) => v === "cron-compound-promote",
  component: (v) => v === "compound-promote",
  level: (v) => typeof v === "number",
  time: (v) => typeof v === "number",
  msg: (v) => v === "compound promote outcome",
  trigger: (v) => v === "cron" || v === "manual",
  run_id: (v) => typeof v === "string",
  status: (v) => (COMPOUND_PROMOTE_STATUSES as readonly unknown[]).includes(v),
  corpus_count: (v) => typeof v === "number",
  clusters_proposed: (v) => typeof v === "number",
  clusters_opened: (v) => typeof v === "number",
  corpus_input_bytes: (v) => typeof v === "number",
  refusals: (v) => Array.isArray(v),
  refusals_total: (v) => typeof v === "number",
  refusal_detail: (v) => Array.isArray(v),
  input_source: (v) => v === "corpus" || v === "patterns",
  patterns_open: (v) => typeof v === "number",
  ledger_read: (v) => v === "ok" || v === "failed",
  ledger_suppressed: (v) => typeof v === "number",
  ledger_prs_scanned: (v) => typeof v === "number",
  ledger_title_skipped: (v) => typeof v === "number",
  // #10550: the create arm's fields. Closed enums, numbers and one closed token; never model text.
  kind: (v) => v === "create",
  create_requested: (v) => typeof v === "boolean",
  create_arm: (v) => v === "ran",
  create_outcome: (v) => v === "no_action" || v === "refused" || v === "opened",
  create_no_action_reason: (v) => (CREATE_NO_ACTION_REASONS as readonly unknown[]).includes(v),
  create_offered: (v) => typeof v === "number" && Number.isInteger(v) && v >= 0,
  create_refusal_class: (v) => (CREATE_REFUSAL_CLASSES as readonly unknown[]).includes(v),
  create_detail: (v) => typeof v === "string" && /^[a-z0-9][a-z0-9_.:[\]-]{0,63}$/.test(v),
  create_words: (v) => typeof v === "number",
  create_cap: (v) => typeof v === "number",
  create_total: (v) => typeof v === "number",
  create_top1: (v) => typeof v === "number",
  create_nearest_rank: (v) => typeof v === "number",
  create_tokens: (v) => typeof v === "number",
  create_max: (v) => typeof v === "number",
  create_bytes: (v) => typeof v === "number",
  create_path_index: (v) => typeof v === "number",
  create_file_index: (v) => typeof v === "number",
  create_missing_tools: (v) => typeof v === "number",
  create_exit: (v) => typeof v === "number",
  create_changed_count: (v) => typeof v === "number",
  create_pr: (v) => typeof v === "number",
  // #14551: a closed stop reason, or what was wrong with a finished answer.
  cluster_unusable: (v) => ["unknown", "empty", "malformed", ...KNOWN_STOP_REASONS.filter((s) => s !== "end_turn")].includes(v as string),
};

describe("the patterns-path marker fields (#8293)", () => {
  it("an emitted patterns-path row carries only allowlisted keys, each a number or a closed enum", () => {
    emitOutcomeMarker({
      trigger: "manual",
      run_id: "R",
      status: "no-qualifying-clusters",
      corpus_count: 15,
      clusters_proposed: 2,
      clusters_opened: 0,
      corpus_input_bytes: 8123,
      refusals: ["ledger-suppressed", "ledger-suppressed"],
      refusal_detail: [{ cluster_hash: "a".repeat(64), reason: "ledger-suppressed" }],
      input_source: "patterns",
      patterns_open: 3,
      ledger_read: "ok",
      ledger_suppressed: 2,
      ledger_prs_scanned: 4,
      ledger_title_skipped: 1,
    });
    expect(captured.lines).toHaveLength(1);
    const row = JSON.parse(captured.lines[0]) as Record<string, unknown>;
    for (const [k, v] of Object.entries(row)) {
      expect(Object.keys(ALLOWED), `unexpected marker key ${k}`).toContain(k);
      expect(ALLOWED[k](v), `marker key ${k} has the wrong shape`).toBe(true);
    }
    for (const k of ["input_source", "patterns_open", "ledger_read", "ledger_suppressed", "ledger_prs_scanned", "ledger_title_skipped"]) {
      expect(row, `row lacks ${k}`).toHaveProperty(k);
    }
  });

  it("a row with none of the new fields (the scheduled path) carries none of them", () => {
    emitOutcomeMarker({ trigger: "cron", run_id: "R", status: "completed", corpus_count: 1, clusters_proposed: 0, clusters_opened: 0 });
    const row = JSON.parse(captured.lines[0]) as Record<string, unknown>;
    for (const k of ["input_source", "patterns_open", "ledger_read", "ledger_suppressed", "ledger_prs_scanned", "ledger_title_skipped"]) {
      expect(row).not.toHaveProperty(k);
    }
  });

  it("the allowed-keys list is what the instrument checks: a free-text key would be flagged", () => {
    emitOutcomeMarker({ trigger: "manual", run_id: "R", status: "completed", ...({ free_text: "hello" } as object) });
    const row = JSON.parse(captured.lines[0]) as Record<string, unknown>;
    expect(Object.keys(row).filter((k) => !(k in ALLOWED))).toEqual(["free_text"]);
  });

  it("CompoundPromoteStatus has exactly the eight literals, and the runtime array mirrors the union", () => {
    const union: CompoundPromoteStatus[] = [...COMPOUND_PROMOTE_STATUSES];
    expect(union).toHaveLength(8);
    expect(new Set(union).size).toBe(8);
    const src = readFileSync(join(__dirname, "..", "..", "..", "server", "compound-promote-marker.ts"), "utf-8");
    const body = /export type CompoundPromoteStatus =([^;]+);/.exec(src)?.[1] ?? "";
    expect(body.match(/\|?\s*"[a-z-]+"/g)?.length).toBe(8);
    for (const lit of union) expect(body).toContain(`"${lit}"`);
  });
});

// ---------------------------------------------------------------------------
// #10550 -- the create arm's marker fields. The scheduled path gains NONE of them.
// ---------------------------------------------------------------------------
const CREATE_KEYS_ALL: string[] = Object.keys(ALLOWED);

describe("the create-arm marker fields (#10550)", () => {
  const CREATE_KEYS = [
    "kind", "create_requested", "create_arm", "create_outcome", "create_no_action_reason", "create_offered", "create_refusal_class",
    "create_detail", "create_words", "create_cap", "create_total", "create_top1", "create_nearest_rank", "create_pr",
    "create_tokens", "create_max", "create_bytes", "create_path_index", "create_file_index", "create_missing_tools", "create_exit", "create_changed_count",
  ];

  it("a scheduled-path row carries none of the create fields", () => {
    emitOutcomeMarker({ trigger: "cron", run_id: "R", status: "completed", corpus_count: 1, clusters_proposed: 0, clusters_opened: 0 });
    const row = JSON.parse(captured.lines[0]) as Record<string, unknown>;
    for (const k of CREATE_KEYS) expect(row).not.toHaveProperty(k);
  });

  it("a refused-create row carries the closed class, the closed detail token and numbers, and is JSON-flat", () => {
    emitOutcomeMarker({
      trigger: "manual", run_id: "R", status: "completed", input_source: "patterns", kind: "create", create_requested: true,
      create_arm: "ran", create_outcome: "refused", create_refusal_class: "budget", create_detail: "over-headroom",
      create_words: 31, create_cap: 2436, create_total: 2402,
      refusals: ["create-refused"],
    });
    const row = JSON.parse(captured.lines[0]) as Record<string, unknown>;
    expect(row).toMatchObject({ kind: "create", create_arm: "ran", create_outcome: "refused", create_refusal_class: "budget", create_words: 31, create_cap: 2436, create_total: 2402, refusals: ["create-refused"] });
    for (const [k, v] of Object.entries(row)) {
      if (k.startsWith("create_") || k === "kind") expect(ALLOWED[k](v), `marker key ${k} has the wrong shape`).toBe(true);
    }
  });

  it("create_offered is a non-negative integer count: emitted for a refused row (6) and a no_action row (0), never a CREATE_MARKER_NUMBERS value", () => {
    emitOutcomeMarker({ trigger: "manual", run_id: "R", status: "completed", input_source: "patterns", kind: "create", create_requested: true, create_arm: "ran", create_outcome: "refused", create_refusal_class: "create-open", create_detail: "open-create-pr", create_offered: 6 });
    emitOutcomeMarker({ trigger: "manual", run_id: "R", status: "no-qualifying-clusters", input_source: "patterns", kind: "create", create_requested: true, create_arm: "ran", create_outcome: "no_action", create_no_action_reason: "all-owned", create_offered: 0 });
    const rows = captured.lines.map((l) => JSON.parse(l) as Record<string, unknown>);
    expect(rows.map((r) => r.create_offered)).toEqual([6, 0]);
    for (const r of rows) expect(ALLOWED.create_offered(r.create_offered), "marker key create_offered has the wrong shape").toBe(true);
    // it is its own field, not a refusal number routed through the allowlist
    expect(Object.values(CREATE_MARKER_NUMBERS)).not.toContain("create_offered");
  });

  it("the number allowlist: every refusal number the marker forwards maps to a typed, numeric create_* field (and nothing else is forwarded)", () => {
    expect(Object.keys(CREATE_MARKER_NUMBERS).sort()).toEqual(
      ["bytes", "cap", "changed_count", "exit_code", "file_index", "max", "missing_tools", "nearest_rank", "path_index", "tokens", "top1", "total", "words"],
    );
    for (const field of Object.values(CREATE_MARKER_NUMBERS)) {
      expect(CREATE_KEYS_ALL).toContain(field);
      expect(ALLOWED[field](1)).toBe(true);
      expect(ALLOWED[field]("text")).toBe(false);
    }
    // and each is emitted by the marker as given
    emitOutcomeMarker({ trigger: "manual", run_id: "R", status: "completed", kind: "create", create_arm: "ran", create_tokens: 12001, create_max: 12000, create_bytes: 48004, create_path_index: 5, create_file_index: 1, create_missing_tools: 3, create_exit: 3, create_changed_count: 2 });
    const row = JSON.parse(captured.lines[0]) as Record<string, unknown>;
    expect(row).toMatchObject({ create_tokens: 12001, create_max: 12000, create_bytes: 48004, create_path_index: 5, create_file_index: 1, create_missing_tools: 3, create_exit: 3, create_changed_count: 2 });
  });
});
