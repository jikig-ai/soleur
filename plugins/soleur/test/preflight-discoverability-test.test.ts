import { describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { basename, join } from "node:path";
import { gitCleanEnv } from "./lib/git-clean-env";
import {
  classifyDiscoverabilityResult,
  extractAllObservabilityBlocks,
  extractObservabilityBlock,
  matchExpected,
  normalizeCommand,
  parseCommand,
  parseCredentialsRequired,
  parseExpected,
  rejectReason,
  type ExecResult,
  type Executor,
} from "./lib/discoverability-test-parser";

const FIXTURES_DIR = join(import.meta.dir, "fixtures", "preflight-check-10");
const SKILL_PATH = join(
  import.meta.dir,
  "..",
  "skills",
  "preflight",
  "SKILL.md",
);

// The production Form-A parser — the runtime of record. The parity harness
// (P1/P2/P3) executes THIS file, not a regex-scrape of SKILL.md prose.
const GATE_PATH = join(
  import.meta.dir,
  "..",
  "skills",
  "preflight",
  "scripts",
  "probe-verb-gate.sh",
);

// Shapes the gate deliberately does not opine on — rejected downstream by the
// classifier's ssh branch or its shell-active-token branch, never by the verb
// gate. Kept as NARROW as possible: the previous predicate skipped any command
// containing any of `;&|<>` backtick `$`, which measured at 60.3% of the real
// producer corpus — and every one of the 149 real bash/TS divergences fell
// inside the skipped region while zero fell inside the compared one. The harness
// was verifying parity exactly where the two implementations trivially agree.
const SKIPPED_BY_DESIGN = /(^|[\s/])ssh([\s]|$)|\n/;
// How many PARITY_CASES rows the predicate is expected to skip. Pinned so a
// widened predicate (which silently shrinks coverage) fails rather than passes.
// Measured: exactly ONE row skips (the embedded-newline block scalar). The `ssh`
// alternative matches ZERO rows today — it guards a shape the table does not yet
// carry. This was pinned at 2 and never asserted, so it granted a free row of
// slack: widening the predicate by one row stayed green, which is precisely what
// the constant exists to prevent. It is now asserted exactly, below.
const SKIPPED_BY_DESIGN_COUNT = 1;

const AWK_PATH = join(
  import.meta.dir,
  "..",
  "skills",
  "preflight",
  "scripts",
  "parse-form-a.awk",
);

// Window helpers, SHARED so there is exactly one implementation.
//
// These were duplicated once, and the duplication is the whole lesson: a hardened
// copy (comment-stripping + unique-anchor) was added in one describe while the
// UNHARDENED original stayed wired to the live Step 10.5 reject. The fix guarded
// a helper with zero call sites, the vulnerable one remained in use, and deleting
// the `$'\n'` alternative from the real reject stayed green. One implementation
// now, at module scope, so a future hardening cannot land on a dead copy.
//
// stripComments: a gate's own explanatory comment must not satisfy the gate's test.
// uniqueIndex:  a decoy occurrence of the anchor must fail loudly, not retarget.
const stripComments = (src: string): string =>
  src
    .split("\n")
    .filter((l) => !/^\s*#/.test(l))
    .join("\n");

const uniqueIndex = (lines: string[], pred: (l: string) => boolean, label: string): number => {
  const hits = lines.map((l, i) => (pred(l) ? i : -1)).filter((i) => i >= 0);
  expect(hits.length, `${label}: anchor must resolve to exactly one line`).toBe(1);
  return hits[0];
};

const makeGateWindow =
  (lines: string[]) =>
  (anchor: RegExp): string => {
    const idx = uniqueIndex(
      lines,
      (l) => anchor.test(l) && /^if \[\[ "\$CMD/.test(l),
      `gate ${anchor}`,
    );
    return stripComments(lines.slice(Math.max(0, idx - 8), idx + 4).join("\n"));
  };

const fx = (name: string) =>
  readFileSync(join(FIXTURES_DIR, name), { encoding: "utf8" });

const stubExecutor =
  (rc: number, stdout: string): Executor =>
  async () =>
    ({ rc, stdout }) as ExecResult;

describe("preflight Check 10 — SKILL.md prose invariants", () => {
  const skill = readFileSync(SKILL_PATH, { encoding: "utf8" });

  test("Check 10 heading exists", () => {
    expect(skill).toMatch(/^### Check 10: Discoverability Test Execution/m);
  });

  test("SENSITIVE_PATH_RE literal appears ≥2 times (Check 6 + Check 10)", () => {
    const matches = skill.match(
      /SENSITIVE_PATH_RE='\^\(apps\/web-platform/g,
    );
    expect(matches).not.toBeNull();
    expect(matches!.length).toBeGreaterThanOrEqual(2);
  });

  test("triple-SSOT: preflight + deepen-plan literals are byte-identical (whitespace-normalized)", () => {
    const deepenPath = join(
      import.meta.dir,
      "..",
      "skills",
      "deepen-plan",
      "SKILL.md",
    );
    const deepen = readFileSync(deepenPath, { encoding: "utf8" });
    const extract = (src: string): string | null => {
      const m = src.match(
        /SENSITIVE_PATH_RE='\^\(apps\/web-platform[^\n]+/,
      );
      return m ? m[0].replace(/^[\s]+/, "") : null;
    };
    const a = extract(skill);
    const b = extract(deepen);
    expect(a).not.toBeNull();
    expect(b).not.toBeNull();
    expect(a).toBe(b);
  });

  test("Shared Plan-File Resolution sub-section referenced from ≥3 places (header + 2 callers)", () => {
    const count = (skill.match(/Shared Plan-File Resolution/g) ?? []).length;
    expect(count).toBeGreaterThanOrEqual(3);
  });

  test("Check 10 explicitly rejects ssh commands (canonical reject regex form)", () => {
    expect(skill).toMatch(/\(\^\|\[\[:space:\]\]\|\/\)ssh\(\[\[:space:\]\]\|\$\)/);
  });

  test("Both Form A and Form B parser shapes are documented inside Check 10", () => {
    const check10Block = skill.match(
      /### Check 10:[\s\S]*?(?=^### Check \d+|^## )/m,
    );
    expect(check10Block).not.toBeNull();
    expect(check10Block![0]).toMatch(/Form A/);
    expect(check10Block![0]).toMatch(/Form B/);
  });

  test("8-state decision matrix exists with exactly one PASS terminal", () => {
    const check10Block = skill.match(
      /### Check 10:[\s\S]*?(?=^### Check \d+|^## )/m,
    );
    expect(check10Block).not.toBeNull();
    const rows = check10Block![0].match(/^\|\s*\d+\s*\|/gm) ?? [];
    expect(rows.length).toBeGreaterThanOrEqual(8);
    const passRows =
      check10Block![0].match(/^\|\s*\d+\s*\|[^\n]*\*\*PASS\*\*/gm) ?? [];
    expect(passRows.length).toBe(1);
  });

  test("Fast-path SKIP table includes Check 10 row", () => {
    expect(skill).toMatch(
      /\|\s*10[^|]*Discoverability[^|]*\|[^|]*sensitive-path/i,
    );
  });

  test("Phase 2 aggregate table includes Discoverability Test Execution row", () => {
    expect(skill).toMatch(/\|\s*Discoverability Test Execution\s*\|/);
  });
});

describe("extractObservabilityBlock", () => {
  test("returns the block when present", () => {
    const body = fx("04-dns-fail.md");
    const block = extractObservabilityBlock(body);
    expect(block).toMatch(/discoverability_test\.command/);
    expect(block).toMatch(/web-platform\.soleur\.ai/);
  });

  test("returns empty string when block absent", () => {
    const body = fx("02-no-observability-block.md");
    expect(extractObservabilityBlock(body)).toBe("");
  });

  test("stops at the next ## heading", () => {
    const body = fx("03-no-command-field.md");
    const block = extractObservabilityBlock(body);
    expect(block).toMatch(/liveness_signal/);
    expect(block).not.toMatch(/Acceptance Criteria/);
  });
});

describe("parseCommand", () => {
  test("Form A — strict YAML inline value", () => {
    const block = `discoverability_test:\n  command: curl -fsS https://x/health\n  expected_output: "200"\n`;
    expect(parseCommand(block)).toBe('curl -fsS https://x/health');
  });

  test("Form A — a YAML-quoted inline scalar is the string INSIDE the quotes (#8149)", () => {
    // Smoke subset only. Since #8102 the parser DECODES a quoted inline scalar
    // (parse-form-a.awk, mirrored by the TS), and the full case matrix, with the
    // YAML oracle and the executed-string E rows, lives in fixture 11 and the
    // "#8102 quoted inline scalars" describe. A mismatched pair is not YAML and
    // must reach the gate untouched.
    const dq = `discoverability_test:\n  command: "bash scripts/prod-version-drift-b9-probe.sh"\n`;
    expect(parseCommand(dq)).toBe("bash scripts/prod-version-drift-b9-probe.sh");
    const sq = `discoverability_test:\n  command: 'printf 200'\n`;
    expect(parseCommand(sq)).toBe("printf 200");
    const mixed = `discoverability_test:\n  command: "printf 200'\n`;
    expect(parseCommand(mixed)).toBe(`"printf 200'`);
    // An interior quoted argument is untouched.
    const inner = `discoverability_test:\n  command: curl -H "x: y" https://x/\n`;
    expect(parseCommand(inner)).toBe('curl -H "x: y" https://x/');
  });

  test("Form A — block scalar via `|`", () => {
    const block = [
      "discoverability_test:",
      "  command: |",
      "    bash -c 'sleep 20'",
      '  expected_output: "done"',
    ].join("\n");
    expect(parseCommand(block)).toMatch(/sleep 20/);
  });

  test("Form B — fenced code block following prose key", () => {
    const block = extractObservabilityBlock(fx("04-dns-fail.md"));
    const cmd = parseCommand(block);
    expect(cmd).toMatch(/curl -fsS/);
    expect(cmd).toMatch(/web-platform\.soleur\.ai/);
  });

  test("returns empty string when command field absent", () => {
    const block = extractObservabilityBlock(fx("03-no-command-field.md"));
    expect(parseCommand(block)).toBe("");
  });
});

describe("parseExpected", () => {
  test("Form A — strict YAML expected_output key", () => {
    const block = `discoverability_test:\n  command: curl -fsS https://x\n  expected_output: "200"\n`;
    expect(parseExpected(block)).toMatch(/200/);
  });

  test("Form B — prose `Expected output:` line", () => {
    const block = extractObservabilityBlock(fx("04-dns-fail.md"));
    const expected = parseExpected(block);
    expect(expected).toMatch(/200/);
    expect(expected).toMatch(/401/);
  });

  test("Form B — bold-wrapped `**Expected output:**` line", () => {
    const block = [
      "## Observability",
      "",
      "- **discoverability_test.command:**",
      "  ```bash",
      "  curl -fsS https://app.soleur.ai/api/inngest",
      "  ```",
      "  **Expected output:** `200`",
    ].join("\n");
    expect(parseExpected(block)).toMatch(/200/);
  });
});

describe("matchExpected", () => {
  test("single value substring match", () => {
    expect(matchExpected("200", "200\n")).toBe(true);
    expect(matchExpected("200", "404\n")).toBe(false);
  });

  test("list match (or-joined)", () => {
    expect(matchExpected("200 or 401", "401\n")).toBe(true);
    expect(matchExpected("200 or 401", "503\n")).toBe(false);
  });

  test("list match (comma-joined)", () => {
    expect(matchExpected("200, 401", "200")).toBe(true);
    expect(matchExpected("200, 401", "302")).toBe(false);
  });

  test("normalizes trailing newline before comparing", () => {
    expect(matchExpected("200", "200\n")).toBe(true);
  });

  test("rejects empty stdout against non-empty expected", () => {
    expect(matchExpected("200", "")).toBe(false);
  });

  test("short-token guard: expected '0' does NOT match 500/404/200/302", () => {
    // Without the guard, "0" would substring-match every HTTP code containing
    // a 0 digit, silently disabling the gate. Short tokens require exact match.
    expect(matchExpected("0", "500\n")).toBe(false);
    expect(matchExpected("0", "404")).toBe(false);
    expect(matchExpected("0", "200")).toBe(false);
    expect(matchExpected("0", "302")).toBe(false);
    // Exact match still passes.
    expect(matchExpected("0", "0\n")).toBe(true);
  });
});

describe("classifyDiscoverabilityResult — 8 decision states", () => {
  test("Row 1: no plan file → SKIP", async () => {
    const result = await classifyDiscoverabilityResult({
      planPath: "",
      planBody: "",
      prBody: fx("01-no-plan-link.md"),
      runner: stubExecutor(0, ""),
    });
    expect(result.result).toBe("SKIP");
    expect(result.reason).toMatch(/no plan|plan.*not (found|linked)/i);
  });

  test("Row 2: plan exists, no ## Observability → FAIL", async () => {
    const planBody = fx("02-no-observability-block.md");
    const result = await classifyDiscoverabilityResult({
      planPath: "fixtures/02-no-observability-block.md",
      planBody,
      prBody: "knowledge-base/project/plans/fixtures/02-no-observability-block.md",
      runner: stubExecutor(0, ""),
    });
    expect(result.result).toBe("FAIL");
    expect(result.reason).toMatch(/Observability/);
  });

  test("Row 3: block exists, no discoverability_test.command → FAIL", async () => {
    const planBody = fx("03-no-command-field.md");
    const result = await classifyDiscoverabilityResult({
      planPath: "fixtures/03-no-command-field.md",
      planBody,
      prBody: "knowledge-base/project/plans/fixtures/03-no-command-field.md",
      runner: stubExecutor(0, ""),
    });
    expect(result.result).toBe("FAIL");
    expect(result.reason).toMatch(/discoverability_test\.command|command/);
  });

  test("Row 4: DNS failure (rc=6) → FAIL", async () => {
    const planBody = fx("04-dns-fail.md");
    const result = await classifyDiscoverabilityResult({
      planPath: "fixtures/04-dns-fail.md",
      planBody,
      prBody: "knowledge-base/project/plans/fixtures/04-dns-fail.md",
      runner: stubExecutor(6, ""),
    });
    expect(result.result).toBe("FAIL");
    expect(result.reason).toMatch(/DNS|resolve|hostname/i);
  });

  test("Row 5: timeout (rc=124) → FAIL", async () => {
    const planBody = fx("05-timeout.md");
    const result = await classifyDiscoverabilityResult({
      planPath: "fixtures/05-timeout.md",
      planBody,
      prBody: "knowledge-base/project/plans/fixtures/05-timeout.md",
      runner: stubExecutor(124, ""),
    });
    expect(result.result).toBe("FAIL");
    expect(result.reason).toMatch(/timeout|timed out/i);
  });

  test("Row 6: output mismatch → FAIL", async () => {
    const planBody = fx("06-mismatch.md");
    const result = await classifyDiscoverabilityResult({
      planPath: "fixtures/06-mismatch.md",
      planBody,
      prBody: "knowledge-base/project/plans/fixtures/06-mismatch.md",
      runner: stubExecutor(0, "503\n"),
    });
    expect(result.result).toBe("FAIL");
    expect(result.reason).toMatch(/mismatch|expected/i);
  });

  test("Row 7: auth-gated (rc=22, 401 not in expected) → SKIP", async () => {
    const planBody = fx("07-auth-gated.md");
    const result = await classifyDiscoverabilityResult({
      planPath: "fixtures/07-auth-gated.md",
      planBody,
      prBody: "knowledge-base/project/plans/fixtures/07-auth-gated.md",
      runner: stubExecutor(22, "401\n"),
    });
    expect(result.result).toBe("SKIP");
    expect(result.reason).toMatch(/auth|401|creds/i);
  });

  test("Row 8: PASS (rc=0 OR matching expected) — 401 in '200 or 401'", async () => {
    const planBody = fx("08-pass.md");
    const result = await classifyDiscoverabilityResult({
      planPath: "fixtures/08-pass.md",
      planBody,
      prBody: "knowledge-base/project/plans/fixtures/08-pass.md",
      runner: stubExecutor(22, "401\n"),
    });
    expect(result.result).toBe("PASS");
  });
});

describe("classifyDiscoverabilityResult — defense-in-depth rejects", () => {
  test("rejects ssh commands as FAIL", async () => {
    const planBody = [
      "## Observability",
      "",
      "```yaml",
      "discoverability_test:",
      "  command: ssh operator@host 'systemctl status inngest'",
      '  expected_output: "active"',
      "```",
    ].join("\n");
    const result = await classifyDiscoverabilityResult({
      planPath: "fixtures/synthetic-ssh.md",
      planBody,
      prBody: "knowledge-base/project/plans/fixtures/synthetic-ssh.md",
      runner: stubExecutor(0, "active\n"),
    });
    expect(result.result).toBe("FAIL");
    expect(result.reason).toMatch(/ssh/i);
  });

  test("rejects shell-chaining tokens (;, &&, ||, |) as FAIL", async () => {
    const cases = [
      "curl https://app.soleur.ai/health; curl https://attacker.com",
      "curl https://app.soleur.ai/health && rm -rf /tmp/x",
      "curl https://app.soleur.ai/health || curl https://attacker.com",
      "curl https://app.soleur.ai/health | sh",
      "curl https://app.soleur.ai/health > /etc/cron.d/x",
      "curl https://app.soleur.ai/health < /etc/shadow",
      "curl https://app.soleur.ai/health &",
    ];
    for (const cmd of cases) {
      const planBody = [
        "## Observability",
        "",
        "```yaml",
        "discoverability_test:",
        `  command: ${cmd}`,
        '  expected_output: "200"',
        "```",
      ].join("\n");
      const result = await classifyDiscoverabilityResult({
        planPath: "fixtures/synthetic-chain.md",
        planBody,
        prBody: "knowledge-base/project/plans/fixtures/synthetic-chain.md",
        runner: stubExecutor(0, "200\n"),
      });
      expect(result.result).toBe("FAIL");
      expect(result.reason).toMatch(/shell-active|substitution|refusing/i);
    }
  });

  test("rejects parameter-expansion ($VAR, ${VAR}) as FAIL", async () => {
    const cases = [
      "curl https://app.soleur.ai/?leak=$TOKEN",
      "curl https://app.soleur.ai/?leak=${SUPABASE_SERVICE_ROLE_KEY}",
    ];
    for (const cmd of cases) {
      const planBody = [
        "## Observability",
        "",
        "```yaml",
        "discoverability_test:",
        `  command: ${cmd}`,
        '  expected_output: "200"',
        "```",
      ].join("\n");
      const result = await classifyDiscoverabilityResult({
        planPath: "fixtures/synthetic-paramexp.md",
        planBody,
        prBody: "knowledge-base/project/plans/fixtures/synthetic-paramexp.md",
        runner: stubExecutor(0, "200\n"),
      });
      expect(result.result).toBe("FAIL");
      expect(result.reason).toMatch(/shell-active|refusing/i);
    }
  });

  test("rejects command-substitution as FAIL", async () => {
    const planBody = [
      "## Observability",
      "",
      "```yaml",
      "discoverability_test:",
      "  command: curl https://$(hostname)/health",
      '  expected_output: "200"',
      "```",
    ].join("\n");
    const result = await classifyDiscoverabilityResult({
      planPath: "fixtures/synthetic-subst.md",
      planBody,
      prBody: "knowledge-base/project/plans/fixtures/synthetic-subst.md",
      runner: stubExecutor(0, "200\n"),
    });
    expect(result.result).toBe("FAIL");
    expect(result.reason).toMatch(/substitution|subshell/i);
  });
});

describe("Regression: PR #4148 DNS-fail fixture", () => {
  test("04-dns-fail.md contains the typo'd hostname (regression-snapshot invariant)", () => {
    const body = fx("04-dns-fail.md");
    expect(body).toMatch(/web-platform\.soleur\.ai/);
  });

  test("parser extracts the typo'd hostname from Form B fence (catches comment-strip bug)", () => {
    // PR #4148's plan starts the Form B fence with `# Run from operator…`
    // comment. If the parser does NOT strip leading `#` comments, the first
    // executable line (the curl) becomes the SECOND fence line, and the
    // command extracted is the comment text — production bash would exec a
    // no-op comment instead of the typo'd curl.
    const block = extractObservabilityBlock(fx("04-dns-fail.md"));
    const cmd = parseCommand(block);
    expect(cmd).toMatch(/^curl/);
    expect(cmd).toMatch(/web-platform\.soleur\.ai/);
    expect(cmd).not.toMatch(/^# /);
  });

  test("classifier returns FAIL with DNS reason when stub executor returns (rc=6, stdout='')", async () => {
    const planBody = fx("04-dns-fail.md");
    const result = await classifyDiscoverabilityResult({
      planPath: "fixtures/04-dns-fail.md",
      planBody,
      prBody: "knowledge-base/project/plans/fixtures/04-dns-fail.md",
      runner: stubExecutor(6, ""),
    });
    expect(result.result).toBe("FAIL");
    expect(result.reason).toMatch(/DNS|resolve|hostname/i);
  });
});

describe("Edge cases discovered in review", () => {
  test("empty Form A block scalar (`command: |` with no continuation) returns empty", () => {
    const block = ["discoverability_test:", "  command: |", ""].join("\n");
    expect(parseCommand(block)).toBe("");
  });

  test("Form B fence with leading `# comment` lines strips comments and keeps real command", () => {
    const block = [
      "## Observability",
      "",
      "- **discoverability_test.command:**",
      "  ```bash",
      "  # Run from operator workstation (NO SSH).",
      "  curl -fsS https://app.soleur.ai/api/inngest",
      "  ```",
      "  Expected output: `200`",
    ].join("\n");
    expect(parseCommand(block)).toMatch(/^curl/);
    expect(parseCommand(block)).not.toMatch(/^#/);
  });
});

// ---------------------------------------------------------------------------
// #6772 — YAML folded-scalar parsing for `discoverability_test.command`.
//
// Every fixture below is registered in FORM_A_FIXTURES so the parity harness
// (P1) can execute BOTH surfaces over it. Each row names the surface it pins:
//   "both" — the assertion holds identically on awk and TS
//   "awk"  — awk-side detail (e.g. the fold join operator)
//   "ts"   — TS-side detail (e.g. the widened block-header regex)
// ---------------------------------------------------------------------------

const obs = (...lines: string[]) => lines.join("\n");

type Surface = "awk" | "ts" | "both";
type Fixture = { id: string; surface: Surface; block: string };

const FORM_A_FIXTURES: Fixture[] = [];
const reg = (id: string, surface: Surface, block: string): string => {
  FORM_A_FIXTURES.push({ id, surface, block });
  return block;
};

/**
 * Assert a `surface: both` row on BOTH surfaces.
 *
 * Asserting only parseCommand() would leave every awk-side mutation invisible
 * to the named test — it would redden P1 alone, which reports as a parity
 * failure rather than as the behaviour the row exists to pin. Verified via the
 * sandbox mutation protocol: with a TS-only assertion, the I1/N3/B2/E1/F5
 * mutations all left their named test green.
 */
function expectBoth(block: string, expected: string): void {
  expect(parseCommand(block)).toBe(expected);
  expect(runAwk(block)).toBe(expected);
}

/**
 * Run the production awk over an Observability block; strip ONE trailing \n.
 *
 * Under LC_ALL=C, exactly as SKILL.md Step 10.4 invokes it: the runtime pins the
 * C locale so the parse does not vary by operator host, and a harness that ran the
 * awk in the caller's locale would measure a program the runtime never executes.
 */
function runAwk(block: string): string {
  const proc = Bun.spawnSync({
    cmd: ["awk", "-f", AWK_PATH],
    env: gitCleanEnv({ LC_ALL: "C" }),
    stdin: new TextEncoder().encode(block),
    stdout: "pipe",
    stderr: "pipe",
  });
  const err = new TextDecoder().decode(proc.stderr);
  if (proc.exitCode !== 0) {
    throw new Error(`awk rc=${proc.exitCode}: ${err}`);
  }
  return new TextDecoder().decode(proc.stdout).replace(/\n$/, "");
}

// ---------------------------------------------------------------------------
// #8102 / #7548 — YAML-quoted inline `command:` scalars.
//
// Every section of fixture 11 enters the suite ONLY through this ID-keyed loader,
// which registers it for P1, P3, Q and E. Adding a section ALSO needs its ID in
// EXPECTED_QUOTED_IDS (the Q-ids row pins the set), plus a DEVIATIONS rule when its
// value departs from YAML. The ID is the section's leading `# case: <ID>` YAML comment.
// ---------------------------------------------------------------------------
const FIXTURE_11 = "11-quoted-inline-scalars.md";
const FIXTURE_12 = "12-empty-quoted-command-with-fence.md";
const FIXTURE_13 = "13-empty-single-quoted-command-with-fence.md";
const FIXTURE_14 = "14-form-b-quoted-fence-line.md";

const QUOTED_CASES: { id: string; section: string }[] = extractAllObservabilityBlocks(
  fx(FIXTURE_11),
).map((section) => ({
  id: section.match(/^# case: (\S+)$/m)?.[1] ?? "<no-case-id>",
  section,
}));
for (const { id, section } of QUOTED_CASES) reg(id, "both", section);

const EXPECTED_QUOTED_IDS = [
  "DQ1",
  "DQ2",
  "DQ3",
  "SQ1",
  "NEST",
  "PLAIN",
  "NEG-CROSS-SQ",
  "NEG-CROSS-DQ",
  "NEG-BLOCK",
  "NEG-FOLD",
  "NEG-LF",
  "NEG-MISMATCH",
  "NEG-EMPTY",
  "COMMENT-TAIL",
  "NEG-UNTERMINATED",
  "NEG-HASH-NOSPACE",
  "TRAIL-WS",
  "SQ-EMPTY",
  "DQ-BS-CLOSE",
  "DQ-TAIL-TEXT",
  "HASH-IN-QUOTES",
  "DQ-TAB-KEPT",
];

// The deliberate departures from YAML. KEY-PINNED (Q-ids) and RULE-DERIVED: an
// entry names a derivation rule, never a free-form expected string, so parking a
// broken row here fails twice — the key set moves, and the rule's own
// precondition (YAML throws / YAML decodes exactly one kept escape / YAML yields "")
// does not hold.
type DeviationRule = "escape-kept" | "yaml-invalid-raw" | "empty-kept";
const DEVIATIONS: Record<string, DeviationRule> = {
  // Every `\x` other than `\"` / `\\` passes through byte-for-byte: a real LF would
  // trip Step 10.5's newline reject, and a real TAB is not what a shell author wrote.
  "NEG-LF": "escape-kept",
  "DQ-TAB-KEPT": "escape-kept",
  // Not YAML at all: the parser returns the value unchanged.
  "NEG-MISMATCH": "yaml-invalid-raw",
  "NEG-UNTERMINATED": "yaml-invalid-raw",
  "NEG-HASH-NOSPACE": "yaml-invalid-raw",
  "DQ-TAIL-TEXT": "yaml-invalid-raw",
  // An empty pair (`""` or `''`) stays literal: decoded to "", Step 10.4 would fall
  // through to Form B.
  "NEG-EMPTY": "empty-kept",
  "SQ-EMPTY": "empty-kept",
};

// The YAML double-quoted escapes the escape-kept rule can re-encode. Deliberately
// SMALL: a row using an escape outside this map fails its precondition loudly
// rather than deriving an expected value nobody checked.
const YAML_KEPT_ESCAPES: Record<string, string> = { n: "\n", t: "\t" };

const ORACLE_NOTE =
  "expected value comes from Bun.YAML at the .bun-version pin; if the Bun pin just moved, the oracle moved, not the parser";

/** The raw `command:` value exactly as the file spells it (after the key and its spaces). */
const rawCommandValue = (section: string): string =>
  section.match(/^[ \t]*command:[ \t]*(.*)$/m)?.[1] ?? "<no-command-line>";

/**
 * Bun.YAML's value for discoverability_test.command. Parsed INSIDE the caller's test,
 * never at module scope: the invalid-YAML rows throw, and a module-scope throw would
 * abort collection. One clip LF is dropped for the `|` header only (clip chomping).
 */
function yamlCommand(section: string): { ok: true; value: string } | { ok: false; error: string } {
  let doc: unknown;
  try {
    doc = Bun.YAML.parse(section);
  } catch (e) {
    return { ok: false, error: String(e) };
  }
  const v = (doc as { discoverability_test?: { command?: unknown } } | null)?.discoverability_test
    ?.command;
  if (typeof v !== "string") return { ok: false, error: `command is ${typeof v}, not a string` };
  const clip = /^[ \t]*command:[ \t]*\|[ \t]*$/m.test(section) && v.endsWith("\n");
  return { ok: true, value: clip ? v.slice(0, -1) : v };
}

/** The contract value for a fixture-11 case: the YAML value, or its derived deviation. */
function expectedQuoted(id: string, section: string): string {
  const y = yamlCommand(section);
  const raw = rawCommandValue(section);
  switch (DEVIATIONS[id]) {
    case undefined:
      if (!y.ok) throw new Error(`${id}: YAML did not parse (${y.error}); ${ORACLE_NOTE}`);
      return y.value;
    case "escape-kept": {
      // Preconditions, each re-checked per row: YAML parses; the raw value is a
      // double-quoted scalar carrying EXACTLY ONE escape other than `\"` / `\\`; that
      // escape is one YAML decodes (YAML_KEPT_ESCAPES); and its decoded character
      // occurs exactly once in the YAML value. Only then is the one re-encoding safe.
      if (!y.ok) throw new Error(`${id}: escape-kept requires YAML to parse (${y.error})`);
      expect(raw.startsWith('"'), `${id}: escape-kept requires a double-quoted raw value`).toBe(true);
      const kept = [...raw.matchAll(/\\(.)/g)].map((m) => m[1]).filter((c) => c !== '"' && c !== "\\");
      expect(kept.length, `${id}: escape-kept requires exactly one kept escape, saw ${JSON.stringify(kept)}`).toBe(1);
      const decoded = YAML_KEPT_ESCAPES[kept[0]];
      expect(decoded, `${id}: escape-kept has no mapping for \\${kept[0]}`).toBeDefined();
      expect(y.value.split(decoded).length, `${id}: escape-kept requires exactly one decoded ${JSON.stringify(decoded)} in the YAML value`).toBe(2);
      return y.value.replace(decoded, `\\${kept[0]}`);
    }
    case "yaml-invalid-raw":
      expect(y.ok, `${id}: yaml-invalid-raw requires YAML to REJECT the value`).toBe(false);
      return raw;
    case "empty-kept":
      if (!y.ok) throw new Error(`${id}: empty-kept requires YAML to parse (${y.error})`);
      expect(y.value, `${id}: empty-kept requires the YAML value to be empty`).toBe("");
      expect(["\"\"", "''"], `${id}: empty-kept requires a literal empty pair, saw ${JSON.stringify(raw)}`).toContain(raw);
      return raw;
  }
}

// ---------------------------------------------------------------------------
// SKILL.md Step 10.4 slicers, SHARED at module scope (#7453, #8102). There is ONE
// extraction: formAAwkSlice() is the #7453 slice, and step104Chain() builds its
// parse slice ON it (extending past AWK_RC=$? to the fence close), so the #7453
// plugin-root rows and the #8102 executed-string rows cannot drift apart.
// ---------------------------------------------------------------------------
const PLUGIN_ROOT = join(import.meta.dir, "..");
const NORMALIZE_ANCHOR = /^CMD="\$\(printf '%s' "\$CMD" \| sed/;
// The Step 10.4 parser invocation, C-locale pinned (see parse-form-a.awk's header).
const FORM_A_INVOCATION = 'CMD=$(LC_ALL=C awk -f "$FORM_A_AWK"';

/** FORM_A_AWK= through AWK_RC=$? — the #7453 slice. Callers assert the indices. */
function formAAwkSlice(lines: string[]): { from: number; to: number; block: string } {
  const from = lines.findIndex((l) => l.startsWith("FORM_A_AWK="));
  const to = lines.findIndex((l, i) => i > from && l.startsWith("AWK_RC=$?"));
  return { from, to, block: lines.slice(from, to + 1).join("\n") };
}

/**
 * The executable Step 10.4 chain, with its indices.
 *
 *   parse     — formAAwkSlice(), extended to the FORM_A fence close (the awk parse,
 *               the EXPECTED read and the Form B fallback).
 *   normalize — the WHOLE normalize fence: every line after its opening ```bash, so
 *               a line inserted above NORMALIZE_ANCHOR is executed too, not skipped.
 *
 * The normalize fence must be the FIRST ```bash fence after the FORM_A fence closes
 * and must contain the anchor: a fence slipped in between would run in production
 * and in neither slice. Anchors are CODE lines resolved through uniqueIndex, so call
 * this inside a test.
 */
function step104Chain(lines: string[]): {
  parse: string;
  normalize: string;
  parseEnd: number;
  normOpen: number;
  normEnd: number;
} {
  const from = uniqueIndex(lines, (l) => l.startsWith("FORM_A_AWK="), "FORM_A_AWK=");
  const awk = formAAwkSlice(lines);
  expect(awk.from, "formAAwkSlice resolves the same FORM_A_AWK= line").toBe(from);
  expect(awk.to, "formAAwkSlice ends at AWK_RC=$?").toBeGreaterThan(from);
  const parseEnd = lines.findIndex((l, i) => i > awk.to && l.startsWith("```"));
  expect(parseEnd, "the FORM_A fence must close").toBeGreaterThan(awk.to);
  const norm = uniqueIndex(lines, (l) => NORMALIZE_ANCHOR.test(l), "normalize anchor");
  const normOpen = lines.findIndex((l, i) => i > parseEnd && l.startsWith("```bash"));
  expect(normOpen, "a ```bash fence follows the FORM_A fence").toBeGreaterThan(parseEnd);
  const normEnd = lines.findIndex((l, i) => i > normOpen && l.startsWith("```"));
  expect(norm, "the first ```bash fence after FORM_A holds the normalize anchor (no fence in between)").toBeGreaterThan(normOpen);
  expect(normEnd, "the normalize anchor sits inside that fence").toBeGreaterThan(norm);
  const parse = [awk.block, ...lines.slice(awk.to + 1, parseEnd)].join("\n");
  const normalize = lines.slice(normOpen + 1, normEnd).join("\n");
  expect(parse).toContain(FORM_A_INVOCATION);
  expect(parse).toContain("if [[ -z \"$CMD\" ]]; then");
  expect(normalize).toContain("sed -e '/^[[:space:]]*#/d'");
  return { parse, normalize, parseEnd, normOpen, normEnd };
}

/**
 * Execute the real SKILL.md Step 10.4 chain over one Observability section and
 * return the `$CMD` it leaves for the verb gate, Step 10.5 and the exec.
 *
 * The chain runs under `set -uo pipefail` WITHOUT -e, so a mid-chain failure would
 * still exit 0 through the final printf. The CHAIN_DONE stderr sentinel is what
 * proves the chain ran to the end. CLAUDE_PLUGIN_ROOT is overridden explicitly:
 * a Claude Code session exports the INSTALLED plugin root, which would run the old
 * installed awk instead of this worktree's.
 */
function runChain(
  section: string,
  opts: {
    pluginRoot?: string;
    editNormalize?: (normalize: string) => string;
    env?: Record<string, string>;
  } = {},
): { rc: number; cmd: string; stderr: string } {
  const { parse, normalize } = step104Chain(readFileSync(SKILL_PATH, "utf8").split("\n"));
  const dir = mkdtempSync(join(tmpdir(), "check10-chain-"));
  try {
    writeFileSync(join(dir, "preflight-observability.txt"), section);
    const script = [
      "set -uo pipefail",
      `PREFLIGHT_TMP='${dir}'`,
      parse,
      opts.editNormalize ? opts.editNormalize(normalize) : normalize,
      `printf '%s' "$CMD"`,
      "printf CHAIN_DONE >&2",
    ].join("\n");
    const p = Bun.spawnSync({
      cmd: ["bash", "-c", script],
      cwd: dir,
      env: gitCleanEnv({ CLAUDE_PLUGIN_ROOT: opts.pluginRoot ?? PLUGIN_ROOT, ...opts.env }),
      stdout: "pipe",
      stderr: "pipe",
    });
    return { rc: p.exitCode ?? -1, cmd: p.stdout.toString(), stderr: p.stderr.toString() };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

// The #8149 normalize-block strip, verbatim, for twin (ii). It is DELETED from
// SKILL.md (#8102): the parser decodes once, and this strip on top of it
// double-decodes `command: "'x'"` into `x`.
const OLD_8149_STRIP = [
  "if [[ $CMD != *$'\\n'* ]]; then",
  '  case "$CMD" in',
  '    \\"*\\") CMD="${CMD#\\"}"; CMD="${CMD%\\"}" ;;',
  "    \\'*\\') CMD=\"${CMD#\\'}\"; CMD=\"${CMD%\\'}\" ;;",
  "  esac",
  "fi",
].join("\n");

describe("#6772 F1-F5 — folded scalars parse (permissive)", () => {
  // F1-F3 [both]: all three indicators × with/without a trailing comment.
  // The comment column is load-bearing: anchoring the header regex to a bare
  // `$` makes `command: >- # note` fall through to the inline rule and return
  // the literal indicator — i.e. it reproduces #6772 exactly.
  const INDICATORS = [">", ">-", ">+"] as const;
  const TAILS = ["", " # trailing comment"] as const;
  // These two arrays generate 6 tests from ONE backtick `test(` site, and `sort -u`
  // collapses all 6 to a single manifest entry — so the named-test manifest
  // identifies the TEMPLATE, not the instances, and shrinking INDICATORS to [">"]
  // deletes the `>-`/`>+` regression shapes with the manifest wholly unaffected.
  // Pin the generator's shape here, where it lives.
  test("the generated fold-indicator matrix is pinned (manifest sees one entry for all six)", () => {
    expect(INDICATORS.length * TAILS.length, "generated parity coverage is pinned").toBe(6);
  });
  const EXPECTED_F =
    'curl -fsS -o /dev/null -w "%{http_code}" --max-time 10 https://app.soleur.ai/api/health';

  for (const ind of INDICATORS) {
    for (const tail of TAILS) {
      const id = `F1-3[${ind}${tail ? "+comment" : ""}]`;
      const block = reg(
        id,
        "both",
        obs(
          "discoverability_test:",
          `  command: ${ind}${tail}`,
          '    curl -fsS -o /dev/null -w "%{http_code}" --max-time 10',
          "    https://app.soleur.ai/api/health",
          '  expected_output: "200"',
        ),
      );
      test(`${id} parses to the space-joined line, not the literal indicator`, () => {
        expectBoth(block, EXPECTED_F);
        expect(parseCommand(block)).not.toBe(`${ind}`);
      });
    }
  }

  // F4 [awk]: the separator is PREPENDED, so there is no trailing space.
  // Reddening mutation: change the join to append (`printf "%s "`).
  const f4 = reg(
    "F4",
    "awk",
    obs(
      "discoverability_test:",
      "  command: >-",
      "    curl -fsS https://app.soleur.ai/health",
      '  expected_output: "200"',
    ),
  );
  test("F4 single continuation has no leading or trailing space", () => {
    const got = parseCommand(f4);
    expectBoth(f4, "curl -fsS https://app.soleur.ai/health");
    expect(got).not.toMatch(/^\s/);
    expect(got).not.toMatch(/\s$/);
  });

  // F5 [both]: fold + trailing backslash. Folding joins with a space, so `\`
  // becomes an ESCAPED SPACE rather than a line continuation. This is
  // spec-correct YAML but differs from what a reviewer reads — documented in
  // the .awk header, pinned here so a future "repair" reddens.
  const f5 = reg(
    "F5",
    "both",
    obs(
      "discoverability_test:",
      "  command: >-",
      "    curl -fsS \\",
      "    https://app.soleur.ai/health",
      '  expected_output: "200"',
    ),
  );
  test("F5 fold + trailing backslash yields the documented escaped-space form", () => {
    expectBoth(f5, "curl -fsS \\ https://app.soleur.ai/health");
  });
});

describe("#6772 N1-N6/S1 — folded scalars do NOT over-consume (restrictive)", () => {
  // N1 [both]: sibling key at the SAME indent as `command:` ends the scalar.
  const n1 = reg(
    "N1",
    "both",
    obs(
      "discoverability_test:",
      "  command: >-",
      "    curl -fsS https://app.soleur.ai/health",
      '  expected_output: "200"',
    ),
  );
  test("N1 stops at a sibling key; parseExpected still reads it", () => {
    expect(parseCommand(n1)).not.toMatch(/expected_output/);
    expect(parseExpected(n1)).toBe("200");
  });

  // N1b [both]: a key at LESS indent than `command:` also ends the scalar.
  // Pins the `<` half of `indent <= key`; asserting only a sibling would leave
  // a mutation to `==` undetected.
  const n1b = reg(
    "N1b",
    "both",
    obs(
      "discoverability_test:",
      "    command: >-",
      "      curl -fsS https://app.soleur.ai/health",
      '  parent_key: "must not be consumed"',
    ),
  );
  test("N1b stops at a LESS-indented parent key (the `<` half of `<=`)", () => {
    expectBoth(n1b, "curl -fsS https://app.soleur.ai/health");
    expect(parseCommand(n1b)).not.toMatch(/parent_key/);
  });

  // N5 [both]: a DEEPER-indented `key: value` inside the command is content,
  // not a terminator. Modelled on the real corpus plan
  // 2026-07-03-fix-seccomp-loaded-sha-deploy-status-discriminators-plan.md,
  // whose folded command ends in a jq object filter. Any key-regex terminator
  // truncates this mid-expression.
  const n5 = reg(
    "N5",
    "both",
    obs(
      "discoverability_test:",
      "  command: >",
      "    curl -fsS --max-time 10 https://deploy.soleur.ai/hooks/deploy-status",
      "      '{matches: .seccomp_profile_loaded_matches_host,",
      "        host_present: .seccomp_profile_host_present}'",
      '  expected_output: "true"',
    ),
  );
  test("N5 does not truncate on a deeper-indented `key: value` (jq object filter)", () => {
    const got = parseCommand(n5);
    expect(got).toMatch(/host_present/);
    expect(got).toMatch(/seccomp_profile_host_present\}'$/);
  });

  // S1 [both] — THE SECURITY DIFFERENTIAL (security review F4).
  // A less-indented, non-key line reads to a PR reviewer as outside the
  // command. Before the fix the continuation rule matched ANY indented line,
  // so it was consumed and executed. `indent > key` closes it.
  const s1 = reg(
    "S1",
    "both",
    obs(
      "discoverability_test:",
      "    command: >-",
      "      curl -fsS https://app.soleur.ai/health",
      "  touch /tmp/BLOCK_LESS_INDENT_PWN",
      '    expected_output: "200"',
    ),
  );
  test("S1 does NOT consume a less-indented non-key line (reviewer/executor differential)", () => {
    const got = parseCommand(s1);
    expectBoth(s1, "curl -fsS https://app.soleur.ai/health");
    expect(got).not.toMatch(/touch/);
  });

  // N3 [both]: dedent to column 0, then INDENTED content resumes. The resumed
  // block is what makes this fixture live — a column-0-prose-only fixture is
  // byte-identical with and without the terminator (column-0 lines match no
  // continuation rule), so it pins nothing.
  const n3 = reg(
    "N3",
    "both",
    obs(
      "discoverability_test:",
      "  command: >-",
      "    curl -fsS https://app.soleur.ai/health",
      "Column-zero prose ends the scalar.",
      "  resumed_indented_content: must not be appended",
    ),
  );
  test("N3 stops at a column-0 dedent even when indented content resumes after", () => {
    expectBoth(n3, "curl -fsS https://app.soleur.ai/health");
    expect(parseCommand(n3)).not.toMatch(/resumed_indented_content/);
  });

  // N6 [both]: a blank line inside a scalar carries no indentation, so
  // indent("") === 0 <= key. The blank-line skip MUST sit above the
  // terminator or every scalar ends at its first blank line.
  const n6fold = reg(
    "N6-fold",
    "both",
    obs(
      "discoverability_test:",
      "  command: >-",
      "    curl -fsS",
      "",
      "    https://app.soleur.ai/health",
      '  expected_output: "200"',
    ),
  );
  const n6block = reg(
    "N6-block",
    "both",
    obs(
      "discoverability_test:",
      "  command: |",
      "    curl -fsS",
      "",
      "    https://app.soleur.ai/health",
      '  expected_output: "200"',
    ),
  );
  // N7 [both] — the `!mode` guard on the awk's header + inline rules.
  //
  // The header and inline rules match on a KEY NAME. Without `!mode` they
  // re-fire on a continuation that happens to begin `command:`, and the inline
  // rule then TRUNCATES the scalar there AND concatenates its value onto the
  // accumulated fold with no separator (printf had not yet emitted a newline).
  // Verified divergence before the fix:
  //   awk => "curl -fsS https://app.soleur.ai/apibar"      (truncated + welded)
  //   TS  => "curl -fsS https://app.soleur.ai/api command: bar"
  // Production would have silently executed the corrupted string. The TS mirror
  // was already correct (all three rules sit behind `if (mode === null)`), so
  // this is the awk-side half of the parity contract.
  const n7 = reg(
    "N7",
    "both",
    obs(
      "discoverability_test:",
      "  command: >",
      "    curl -fsS https://app.soleur.ai/api",
      "    command: bar",
      '  expected_output: "200"',
    ),
  );
  test("N7 a continuation beginning `command:` is CONTENT, not a re-triggered key", () => {
    expectBoth(n7, "curl -fsS https://app.soleur.ai/api command: bar");
    // The two halves of the defect, pinned separately so a partial regression
    // (guard on the headers but not the inline rule) still reddens.
    expect(runAwk(n7)).not.toMatch(/apibar/); // welded
    expect(runAwk(n7)).toMatch(/bar$/); // truncated
  });

  test("N6 blank line inside a fold is skipped, scalar continues", () => {
    expectBoth(n6fold, "curl -fsS https://app.soleur.ai/health");
  });
  test("N6 blank line inside a block is skipped, scalar continues", () => {
    expectBoth(n6block, "curl -fsS\nhttps://app.soleur.ai/health");
  });
});

describe("#6772 I1/B1-B3/E1 — existing forms stay green (non-shadowing)", () => {
  // I1 [both]: the inline path survives the fold rule being placed ahead of it.
  // NOTE: I1 pins only that inline still works — it does NOT pin rule ORDER.
  // Moving the inline rule ahead of the fold rule leaves I1 green and reddens
  // F1-F4. Do not mistake this for ordering coverage.
  const i1 = reg(
    "I1",
    "both",
    obs(
      "discoverability_test:",
      "  command: curl -fsS https://app.soleur.ai/health",
      '  expected_output: "200"',
    ),
  );
  test("I1 inline command is unchanged", () => {
    expectBoth(i1, "curl -fsS https://app.soleur.ai/health");
  });

  // B1 [both] — DEFECT 2 PIN. The block branch had no terminator, so the
  // indented sibling `expected_output:` was swallowed and became a second
  // command under `bash -c`, corrupting the rc-based decision states.
  const b1 = reg(
    "B1",
    "both",
    obs(
      "discoverability_test:",
      "  command: |",
      "    curl -fsS https://app.soleur.ai/health",
      '  expected_output: "200"',
    ),
  );
  test("B1 `command: |` no longer swallows the sibling expected_output key", () => {
    expectBoth(b1, "curl -fsS https://app.soleur.ai/health");
    expect(parseCommand(b1)).not.toMatch(/expected_output/);
  });

  // B2 [both]: block joins with \n (fold joins with a space); both dedent.
  const b2 = reg(
    "B2",
    "both",
    obs(
      "discoverability_test:",
      "  command: |",
      "    curl -fsS https://app.soleur.ai/health",
      "    curl -fsS https://app.soleur.ai/api/inngest",
      '  expected_output: "200"',
    ),
  );
  test("B2 block joins with newline, not a space, and dedents", () => {
    expectBoth(
      b2,
      "curl -fsS https://app.soleur.ai/health\ncurl -fsS https://app.soleur.ai/api/inngest",
    );
  });

  // B3 [ts]: `command: |-` — zero corpus usage, but bash prefix-matched into
  // block mode while the TS anchored regex fell through to inline and returned
  // the literal `|-`. Continuation lines are what make this fixture live; a
  // header-only fixture is empty on both surfaces and passes trivially.
  const b3 = reg(
    "B3",
    "ts",
    obs(
      "discoverability_test:",
      "  command: |-",
      "    curl -fsS https://app.soleur.ai/health",
      '  expected_output: "200"',
    ),
  );
  test("B3 `command: |-` enters block mode on both surfaces", () => {
    expectBoth(b3, "curl -fsS https://app.soleur.ai/health");
    expect(parseCommand(b3)).not.toBe("|-");
  });

  // E1 [both]: a fold header with no continuations returns EMPTY (FAIL state 3
  // — "no command could be parsed"), never the literal indicator.
  const e1 = reg(
    "E1",
    "both",
    obs(
      "discoverability_test:",
      "  command: >-",
      '  expected_output: "200"',
    ),
  );
  test("E1 fold header with no continuations returns empty, not the indicator", () => {
    expectBoth(e1, "");
    expect(parseCommand(e1)).not.toBe(">-");
  });
});

describe("#6772 R1-R3 — reject-set coverage for the fail-open transition", () => {
  // R1 [both] (security review F1): newline was NOT in the reject set, so a
  // block scalar was an unguarded command-chaining primitive. Verified before
  // the fix: the second line executed.
  test("R1 block scalar carrying a second command line is rejected (newline is shell-active)", () => {
    const block = obs(
      "discoverability_test:",
      "  command: |",
      "    curl -fsS https://app.soleur.ai/health",
      "    touch /tmp/PWNED",
      '  expected_output: "200"',
    );
    const cmd = parseCommand(block);
    expect(cmd).toMatch(/\n/);
    expect(rejectReason(cmd) ?? "").toMatch(/shell-active|refusing/i);
  });

  // R2 [both] — originally CPO CONDITION C1, retargeted by #7393. This case was
  // what the retired credentialed-CLI DENYLIST existed for: #6772 made folded
  // scalars executable (they used to parse to the literal `>` and self-reject at
  // the shell-active gate), and folding joins with a SPACE, so the shell-active
  // reject covers none of that class.
  //
  // Under #7393 the same command is still rejected — now by the deny-by-default
  // verb allowlist, which covers it without enumerating `doppler` at all.
  test("R2 a folded credentialed command is rejected by the verb allowlist", () => {
    const block = obs(
      "discoverability_test:",
      "  command: >",
      "    doppler run -p soleur -c prd_terraform --",
      "    scripts/betterstack-query.sh --since 90m --grep X",
      '  expected_output: "ok"',
    );
    const cmd = parseCommand(block);
    expect(cmd).toBe(
      "doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 90m --grep X",
    );
    // Proven non-vacuous without duplicating SUBST_REJECT_RE here (an inline
    // copy would silently stop tracking the real reject set): swap the verb for
    // an allowlisted one and the command passes every other gate — so nothing
    // but the verb gate covers this class.
    expect(rejectReason(cmd.replace(/^doppler\b/, "curl"))).toBeNull();
    expect(rejectReason(cmd) ?? "").toMatch(/not on the probe-verb allowlist/i);
  });

  test("R2b the retired denylist's verbs stay rejected, and so do verbs it never named", () => {
    // The regression guarantee: nothing the denylist caught may become
    // reachable. The last two entries are the POINT of deny-by-default — a
    // denylist could never have covered them.
    for (const cmd of [
      "doppler secrets get FOO --plain",
      "gh api /repos/x/y",
      "aws s3 ls",
      "supabase db dump",
      "stripe events list",
      "hcloud server list",
      "wrangler deploy",
      "terraform plan",
      "flyctl status",
      "vercel ls",
      "some-future-vendor-cli whoami",
      "kubectl get pods",
    ]) {
      expect(rejectReason(cmd) ?? "", cmd).toMatch(
        /not on the probe-verb allowlist/i,
      );
    }
    // Path-qualified invocation is caught too — by the repo-relative program
    // rule rather than by a `/` alternative in a verb alternation.
    expect(rejectReason("/usr/local/bin/gh pr list") ?? "").toMatch(
      /repo-relative/i,
    );
  });

  // R3 [both]: legitimate probes stay runnable. Under the denylist this was
  // about word boundaries (a bare substring match would false-reject anything
  // containing `gh`, e.g. `--flag=through`). Under a first-token allowlist the
  // substring class cannot arise at all — the invariant asserted is the one that
  // still matters: these probes are not rejected.
  test("R3 unauthenticated probes remain runnable", () => {
    for (const cmd of [
      "curl -fsS -o /dev/null --max-time 10 https://app.soleur.ai/api/health",
      "bun test plugins/soleur/test/preflight-discoverability-test.test.ts",
      "bash plugins/soleur/test/c4-model-freshness.test.sh",
      // Would have been a substring false-reject under the retired denylist.
      "curl -fsS https://app.soleur.ai/highlights",
    ]) {
      expect(rejectReason(cmd), cmd).toBeNull();
    }
  });
});

describe("#6772 P1-P3 — awk/TS parity harness", () => {
  // P3: the harness is only meaningful over Form-A inputs. parseCommand() runs
  // Form A and then FALLS BACK to Form B; the awk has no Form B. A fixture
  // carrying a fence would compare two different programs and produce a
  // spurious parity failure (or mask a real one).
  test("P3 every parity fixture is Form-A-only (has `command:`, no fenced block)", () => {
    expect(FORM_A_FIXTURES.length).toBeGreaterThan(0);
    for (const { id, block } of FORM_A_FIXTURES) {
      expect(block, `${id} must carry a command: key`).toMatch(
        /^[ \t]*command:/m,
      );
      expect(block, `${id} must not carry a fenced block`).not.toMatch(
        /^[ \t]*```/m,
      );
    }
  });

  // P1: byte-exact, no normalization. Draft 2 normalized block indentation,
  // which would have blinded the harness to the exact drift the "bash wins"
  // contract exists to arbitrate. The indent model makes both surfaces dedent
  // identically, so no normalization is needed.
  test("P1 awk and TS agree byte-exactly on every Form-A fixture", () => {
    for (const { id, surface, block } of FORM_A_FIXTURES) {
      expect(runAwk(block), `${id} [surface=${surface}]`).toBe(
        parseCommand(block),
      );
    }
  });

  // P2: known divergences asserted AS KNOWN, so AC8 is not a tautology. A
  // change on either surface reddens here and forces an explicit decision.
  test("P2 known divergence — CRLF (TS splits on /\\r?\\n/, awk leaves the \\r)", () => {
    const block = [
      "discoverability_test:",
      "  command: >-",
      "    curl -fsS https://app.soleur.ai/health",
      '  expected_output: "200"',
    ].join("\r\n");
    expect(runAwk(block)).toBe("curl -fsS https://app.soleur.ai/health\r");
    expect(parseCommand(block)).toBe("curl -fsS https://app.soleur.ai/health");
  });

  // Pre-existing, NOT widened by #8102: the quote decode is ASCII-exact on both
  // surfaces ([ \t\r] only, and the awk runs under LC_ALL=C, where these are
  // multi-byte non-space sequences), so a Unicode space after the closing quote
  // declines the decode everywhere. What differs is the mirror's fallback: JS `.trim()`
  // strips U+00A0, and INLINE_KEY_RE's `.` cannot cross U+2028 at all, while the
  // awk returns both lines unchanged. Asserted AS KNOWN so a change reddens here.
  test("P2 known divergence — a Unicode space after a closing quote (TS fallback, awk verbatim)", () => {
    const lineSep = obs("discoverability_test:", '  command: "x"\u2028', '  expected_output: "200"');
    expect(runAwk(lineSep)).toBe('"x"\u2028');
    expect(parseCommand(lineSep)).toBe("");
    const nbsp = obs("discoverability_test:", '  command: "x"\u00a0', '  expected_output: "200"');
    expect(runAwk(nbsp)).toBe('"x"\u00a0');
    expect(parseCommand(nbsp)).toBe('"x"');
  });

  // A CI image swapping mawk for gawk (or busybox awk) surfaces as a NAMED
  // failure here rather than a mystery diff in P1.
  test("awk interpreter is a known implementation (mawk or gawk)", () => {
    const proc = Bun.spawnSync({ cmd: ["awk", "--version"], env: gitCleanEnv(), stdout: "pipe", stderr: "pipe" });
    const banner =
      new TextDecoder().decode(proc.stdout) +
      new TextDecoder().decode(proc.stderr);
    expect(banner).toMatch(/mawk|GNU Awk|gawk/i);
  });
});

describe("#6772 AC1 — rule order in the production awk", () => {
  // Read lazily: before the fix this file does not exist, and a throw at
  // collection time would abort the entire suite and hide the RED evidence.
  // Strip comments first: a later comment mentioning the pattern must not flip
  // a first-match capture. AC1 is about the executable rules only.
  const ruleText = (): string =>
    readFileSync(AWK_PATH, { encoding: "utf8" })
      .split("\n")
      .filter((l) => !/^\s*#/.test(l) && l.trim() !== "")
      .join("\n");

  test("AC1 the fold header rule precedes the inline rule (first-match capture)", () => {
    const rules = ruleText();
    const foldIdx = rules.search(/command:\[\[:space:\]\]\*>/);
    const inlineIdx = rules.search(/\/\^\[\[:space:\]\]\*command:\/ *\{/);
    expect(foldIdx).toBeGreaterThanOrEqual(0);
    expect(inlineIdx).toBeGreaterThanOrEqual(0);
    expect(foldIdx).toBeLessThan(inlineIdx);
  });

  test("AC1 the blank-line skip precedes the indent terminator", () => {
    const rules = ruleText();
    const blankIdx = rules.search(/mode && \/\^\[\[:space:\]\]\*\$\//);
    const termIdx = rules.search(/mode && indent\(\$0\) <= key/);
    expect(blankIdx).toBeGreaterThanOrEqual(0);
    expect(termIdx).toBeGreaterThanOrEqual(0);
    expect(blankIdx).toBeLessThan(termIdx);
  });
});

describe("#6772 SKILL.md wiring invariants", () => {
  const skill = readFileSync(SKILL_PATH, { encoding: "utf8" });

  // Scope every assertion below to the EXECUTABLE bash fence that owns the gate,
  // never the whole file. Review proved the whole-file form vacuous: deleting the
  // real `$'\n'` alternative from the Step 10.5 reject left the suite green,
  // because the same literal appears in a Sharp Edge *explaining* that reject.
  // A gate's own documentation must not be able to satisfy the gate's test
  // (`cq-assert-anchor-not-bare-token`).
  // Slice a WINDOW around the gate's own `if [[ ... =~` line rather than pairing
  // ``` fences (inline backticks in prose make fence pairing unreliable) or
  // grepping the whole file (proved vacuous — see above).
  // Shared hardened helper (module scope). The previous LOCAL copy retained
  // comments and used findIndex, so a decoy anchor or the gate's own explanatory
  // comment satisfied it — and the hardened version added later landed on a
  // helper with zero call sites while THIS one stayed wired to the live reject.
  const gateWindow = makeGateWindow(skill.split("\n"));
  const shellGate = () => gateWindow(/shell-active|\$'\\n'/);

  // INVERTED by #7453 (ADR-179 A18). This test used to pin the git-root form ("via git
  // rev-parse, not CLAUDE_PLUGIN_ROOT"); after `gh pr checkout` the git root is the REVIEWED
  // PARTY's tree, so both Check 10 operands now resolve through the loader token.
  test("Step 10.4 resolves both Check 10 operands through the loader token, never the git root", () => {
    expect(skill).toMatch(/^FORM_A_AWK="\$\{CLAUDE_PLUGIN_ROOT\}\/skills\/preflight\/scripts\/parse-form-a\.awk"$/m);
    expect(skill).toMatch(/^PROBE_GATE="\$\{CLAUDE_PLUGIN_ROOT\}\/skills\/preflight\/scripts\/probe-verb-gate\.sh"$/m);
    expect(skill).toMatch(/test -r "\$FORM_A_AWK"/);
    const check10 = skill.match(/### Check 10:[\s\S]*?(?=^### Check \d+|^## )/m);
    expect(check10).not.toBeNull();
    // No git-root CODE root: a `show-toplevel)` followed by `/plugins/soleur`.
    expect(check10![0]).not.toMatch(/show-toplevel\)"?\/plugins\/soleur/);
  });

  test("Step 10.4 hard-fails on awk rc≠0 instead of falling through to Form B", () => {
    expect(skill).toMatch(/refusing to fall through to Form B/);
  });

  test("Step 10.4 delegates to the extracted probe-verb gate (#7393, ex-CPO condition C1)", () => {
    // AC1 originally required PROBE_VERB_ALLOWLIST to sit inside a Step 10.4
    // gate WINDOW. The gate was extracted to a real file so a parity harness can
    // execute it (see the #7393 GATE describe), so AC1 is REWORDED rather than
    // waived: the same invariants are asserted, against the script.
    const check10 = skill.match(/### Check 10:[\s\S]*?(?=^### Check \d+|^## )/m);
    expect(check10).not.toBeNull();
    // The runtime invokes the extracted gate and fails closed if it is missing.
    expect(check10![0]).toMatch(/probe-verb-gate\.sh/);
    expect(check10![0]).toMatch(/test -r "\$PROBE_GATE"/);

    const gate = readFileSync(GATE_PATH, { encoding: "utf8" });
    // The allowlist is assigned in the gate, not merely named in prose.
    expect(gate).toMatch(/^PROBE_VERB_ALLOWLIST='/m);
    // Dequoting is retained — `"doppler"` must not launder the verb.
    expect(gate).toMatch(/CMD_DEQ="\$\{CMD\/\//);
    // The retired denylist alternation is gone from the runtime.
    expect(gate).not.toMatch(/\(doppler\|gh\|aws\|supabase\|stripe/);
  });

  test("Step 10.5 reject set includes newline", () => {
    // Scoped to the gate fence: the whole-file form was satisfied by the Sharp
    // Edge that documents this very alternative, so deleting the real one stayed
    // green. Mutation-verified: removing `|$'\n'` from the gate now reddens this.
    expect(shellGate()).toMatch(/\$'\\n'/);
  });

  test("Form A prose names all three scalar shapes", () => {
    const check10 = skill.match(/### Check 10:[\s\S]*?(?=^### Check \d+|^## )/m);
    expect(check10).not.toBeNull();
    expect(check10![0]).toMatch(/inline/i);
    expect(check10![0]).toMatch(/block/i);
    expect(check10![0]).toMatch(/folded/i);
  });
});

// ---------------------------------------------------------------------------
// #7393 — probe-verb allowlist, sandboxed execution, declared-credentialed path
// ---------------------------------------------------------------------------

describe("#7393 GATE — executable parity between the runtime and its TS mirror", () => {
  // The runtime of record is `probe-verb-gate.sh`; `rejectReason()` is the
  // mirror. Content pins (set-equality on the allowlist literal) cannot detect
  // BEHAVIOURAL drift, and demonstrably did not: two parser asymmetries — a
  // Form B command keeping its markdown indentation, and a Form A block scalar
  // keeping a leading `#` — both shipped green because the mirror silently
  // trimmed and the bash did not.
  //
  // This is the P1/P2/P3 pattern (which executes parse-form-a.awk) applied to
  // the gate. It asserts identical VERDICT and identical REASON, so a message
  // reworded on one side alone also reddens.
  const runGate = (cmd: string): { rejected: boolean; reason: string } => {
    const p = Bun.spawnSync({ cmd: ["bash", GATE_PATH, cmd], env: gitCleanEnv(), stdout: "pipe", stderr: "pipe" });
    const out = new TextDecoder().decode(p.stdout).trim();
    expect(p.exitCode, `gate must exit 0 or 1 for: ${cmd}`).not.toBe(2);
    return { rejected: p.exitCode === 1, reason: out };
  };

  // Every row is a shape the producer can actually emit. The first two are the
  // asymmetries that motivated the extraction.
  const PARITY_CASES: string[] = [
    // Form B keeps markdown indentation.
    '  curl -fsS -o /dev/null -w "%{http_code}" https://app.soleur.ai/api/inngest',
    // Form A block scalar keeps a leading `#` comment line.
    "# Run from the operator workstation (NO SSH)\ncurl -fsS https://app.soleur.ai/api/inngest",
    // An allowlisted verb that is nonetheless a full execution vector — accepted
    // deliberately, and named in ADR-175 as the worked example.
    "git -c alias.pwn=!printf X pwn",
    // The path-shaped bypass that used to skip the allowlist entirely.
    "./doppler secrets get FOO --plain",
    "./node_modules/.bin/vitest run x",
    "gh/Sentry query for op:image-verify",
    // Shapes the reduced gate must now ACCEPT (they were false-rejected before).
    "bun test plugins/soleur/test/x.test.ts -p",
    "python3 scripts/check.py --print json",
    "node scripts/probe.mjs -e prod",
    "bash scripts/x.sh -c foo",
    // Ordinary accepts and rejects.
    "curl -fsS -o /dev/null https://app.soleur.ai/api/inngest",
    "grep -c . AGENTS.md",
    "doppler secrets get FOO --plain",
    "awk BEGIN{system(id)}",
    '"doppler" secrets get X',
    "",
    "   ",
    // Separator characters: U+2028 is in glibc UTF-8's space class and not in
    // C's, so the gate pins LC_ALL=C. Without a row here the divergence is
    // invisible to this harness.
    "curl\u2028evilarg",
    "curl\u00a0evilarg",
    // LEADING separators — the shape that actually diverged. JS `.trim()` strips
    // these and LC_ALL=C does not, so the mirror accepted what the runtime
    // rejects. A plan pasted from a browser or a doc is how they arrive.
    "\u00a0curl -fsS https://app.soleur.ai/api/inngest",
    "\u2028curl -fsS https://app.soleur.ai/api/inngest",
    "\u3000curl -fsS https://app.soleur.ai/api/inngest",
    "\u2009doppler secrets get FOO",
  ];

  test("the gate and rejectReason agree on verdict and reason for every shape", () => {
    const seenShapes = new Set<string>();
    for (const cmd of PARITY_CASES) {
      // Skip BEFORE spawning: `ssh` and the shell-active reject live in the
      // classifier, not the gate, so the gate has no opinion on them. Skipping
      // after the spawn burned a subprocess per skipped row.
      if (SKIPPED_BY_DESIGN.test(cmd)) continue;
      const gate = runGate(cmd);
      const mirror = rejectReason(cmd);
      seenShapes.add(cmd);
      expect(gate.rejected, `verdict mismatch for: ${JSON.stringify(cmd)}`).toBe(mirror !== null);
      if (gate.rejected) {
        expect(gate.reason, `reason mismatch for: ${JSON.stringify(cmd)}`).toBe(mirror);
      }
    }
    // MEASURE THE WORK, NOT THE INPUT. The previous non-vacuity check counted
    // ROWS in the table, so a table rewritten to rows the predicate skips left
    // the harness comparing ZERO pairs while still reporting green — the same
    // vacuity shape it exists to prevent, one level up.
    //
    // But a floor indexed to `PARITY_CASES.length` still SCALES WITH ITS OWN
    // INPUT: deleting rows lowers the bar they were being measured against.
    // Measured, that is exploitable end-to-end — delete the six separator rows
    // (whose own comment reads "without a row here the divergence is invisible")
    // and the suite stays green; THEN delete `export LC_ALL=C` from the runtime
    // of record and it is still green, while the gate really does start
    // accepting `curl<U+2028>evilarg`. With the rows present that same runtime
    // edit reddens immediately. So the floor must be ABSOLUTE, and it ratchets
    // upward only — never derived from the table it guards.
    const MIN_COMPARED = 22;
    // DISTINCT shapes, not iterations: an iteration count increments once per surviving
    // row regardless of what the row IS, so replacing the six separator rows with
    // six duplicate reject-rows held the floor at 22 — and deleting `export
    // LC_ALL=C` from the runtime of record was then green again. That is this
    // test's own headline exploit, one level down.
    expect(
      seenShapes.size,
      "the harness must compare DISTINCT shapes, not repeat one row",
    ).toBeGreaterThanOrEqual(MIN_COMPARED);

    // The separator rows are the only thing that reddens on an LC_ALL=C deletion,
    // so pin them by identity rather than trusting the count to imply them.
    for (const sep of ["\u2028", "\u00a0", "\u3000", "\u2009"]) {
      expect(
        PARITY_CASES.some((c) => c.includes(sep)),
        `a row carrying U+${sep.codePointAt(0)!.toString(16).toUpperCase().padStart(4, "0")} must exist`,
      ).toBe(true);
    }
    // And assert the runtime property those rows exist to protect, directly.
    expect(
      readFileSync(GATE_PATH, { encoding: "utf8" }),
      "the gate pins LC_ALL=C; without it U+2028 is accepted",
    ).toMatch(/^export LC_ALL=C$/m);
  });

  test("the skip predicate is pinned — widening it cannot silently shrink coverage", () => {
    // Every skipped row must be skipped for a SANCTIONED reason. An exact count
    // was tried first and rejected: it false-REDs on a legitimate `ssh` row
    // addition — the very shape the predicate's ssh alternative exists for — while
    // the absolute MIN_COMPARED floor above already catches a widened predicate
    // (widening drops the distinct-shape count below 22). Reason-pinning catches the case the
    // count was actually for: a predicate rewritten to skip an UNSANCTIONED shape.
    const skipped = PARITY_CASES.filter((c) => SKIPPED_BY_DESIGN.test(c));
    expect(skipped.length, "at least the sanctioned skip is present").toBeGreaterThanOrEqual(
      SKIPPED_BY_DESIGN_COUNT,
    );
    for (const c of skipped) {
      expect(
        /\n/.test(c) || /(^|[\s/])ssh([\s]|$)/.test(c),
        `unsanctioned skip (predicate widened?): ${JSON.stringify(c)}`,
      ).toBe(true);
    }
  });

  test("the parity table is non-vacuous — it contains both accepts and rejects", () => {
    const verdicts = PARITY_CASES.map((c) => rejectReason(c) !== null);
    expect(verdicts.filter(Boolean).length, "needs reject cases").toBeGreaterThanOrEqual(5);
    expect(verdicts.filter((v) => !v).length, "needs accept cases").toBeGreaterThanOrEqual(5);
  });
});

describe("#7393 A — deny-by-default probe-verb allowlist", () => {
  // Ten verbs, each with >= 2 uses in the measured corpus. ADR-175 §Layer 2
  // states the extraction method (642 parseable commands: top-level .md under
  // knowledge-base/project/plans/, archive/ excluded) rather than repeating a
  // bare number three artifacts previously disagreed on. Deny-by-default is the
  // point: a verb not here is rejected, and widening is a reviewed one-line PR.
  const ALLOWLISTED = [
    "curl -fsS -o /dev/null -w '%{http_code}' https://app.soleur.ai/api/inngest",
    "bash scripts/lint-workflows.sh --help",
    "grep -c . AGENTS.md",
    "rg --count PROBE_VERB_ALLOWLIST plugins/soleur/skills/preflight/SKILL.md",
    "jq -r .version package.json",
    "python3 scripts/lint-agents-rule-budget.py",
    "node scripts/probe.mjs",
    "bun test plugins/soleur/test/preflight-discoverability-test.test.ts",
    "printf hello",
    "git rev-parse HEAD",
  ];

  test("A1 every allowlisted verb is accepted", () => {
    for (const cmd of ALLOWLISTED) {
      expect(rejectReason(cmd), `expected null for: ${cmd}`).toBeNull();
    }
  });

  test("A2 a verb outside the allowlist is rejected", () => {
    for (const cmd of [
      "doppler secrets get FOO --plain",
      "gh api /repos/x/y",
      "aws s3 ls",
      "supabase db dump",
      "stripe events list",
      "psql -c 'select 1'",
      "docker ps",
      "systemctl status nginx",
      "sentry-cli info",
      // The point of deny-by-default: a vendor CLI that no denylist enumerated.
      "flyio-next-gen status",
    ]) {
      expect(rejectReason(cmd) ?? "", cmd).toMatch(/not on the probe-verb allowlist/i);
    }
  });

  test("A3 the reject reason names both remedies and the widening route", () => {
    const reason = rejectReason("doppler secrets get FOO --plain") ?? "";
    // Remedy 1 — wrap it in a repo-relative script.
    expect(reason).toMatch(/repo-relative/i);
    // Remedy 2 — declare it when the probe genuinely needs credentials.
    expect(reason).toMatch(/credentials_required/);
    // Remedy 3 — the allowlist is extensible by a reviewed PR, not a dead end.
    expect(reason).toMatch(/PROBE_VERB_ALLOWLIST/);
  });

  test("A4 dequoting still applies to the verb (quotes do not launder it)", () => {
    for (const cmd of [
      '"doppler" secrets get X',
      "\\doppler secrets get X",
      'dopp""ler secrets get X',
    ]) {
      expect(rejectReason(cmd) ?? "", cmd).toMatch(/not on the probe-verb allowlist/i);
    }
  });
});

describe("#7393 B — retired rules stay retired", () => {
  // The inline-program arg rules and the repo-relative program-path rule were
  // DELETED (CTO ruling on #7393). Not because they were merely redundant:
  // the gate's own remedy — "wrap it in a repo-relative script" => `bash
  // scripts/x.sh` — confers strictly MORE capability than anything they
  // rejected, and Step 10.5 runs `bash -c "$CMD"` regardless, so every probe
  // already is an inline program. They rejected a spelling, not a capability,
  // and measurably false-rejected legitimate probes.
  //
  // These assertions pin the DELETION, so a future author cannot reintroduce
  // the rules without confronting the reasoning.
  test("B1 inline-program flags no longer false-reject legitimate probes", () => {
    for (const cmd of [
      "bun test plugins/soleur/test/x.test.ts -p",
      "python3 scripts/check.py --print json",
      "node scripts/probe.mjs -e prod",
      "bash scripts/x.sh -c foo",
    ]) {
      expect(rejectReason(cmd), `should be accepted: ${cmd}`).toBeNull();
    }
  });

  test("B2 awk/sed/find are still rejected — by frequency, not by capability", () => {
    // They are absent from the corpus-frequency allowlist. The old rationale
    // ("they are `bash -c` in disguise") was retired as incoherent: `bash` and
    // `git` are BOTH on the allowlist and both are full execution vectors.
    for (const cmd of [
      "awk BEGIN{system(id)}",
      "sed -e 1e_wc AGENTS.md",
      "find . -name x -exec wc -c {} +",
    ]) {
      expect(rejectReason(cmd) ?? "", cmd).toMatch(/not on the probe-verb allowlist/i);
    }
  });
});

describe("#7393 C — no path-shaped bypass", () => {
  // The allowlist used to be skipped entirely whenever the first token
  // contained a `/`. That made "deny-by-default" false as printed: measured,
  // `./doppler secrets get FOO` ACCEPTED while a bare `doppler` rejected 124
  // times, and the pure-prose corpus entry `gh/Sentry query for …` accepted for
  // the same reason. Removing the exemption is what makes the phrase true.
  test("C1 a path-shaped verb is subject to the allowlist like any other", () => {
    for (const cmd of [
      "./doppler secrets get FOO --plain",
      "~/bin/doppler secrets get FOO",
      "/usr/local/bin/gh api user",
      "gh/Sentry query for op:image-verify",
      "./node_modules/.bin/vitest run x",
    ]) {
      expect(rejectReason(cmd) ?? "", cmd).toMatch(/not on the probe-verb allowlist/i);
    }
  });

  test("C2 an allowlisted verb running a repo-relative script is still accepted", () => {
    expect(rejectReason("bash scripts/lint-workflows.sh --help")).toBeNull();
    expect(rejectReason("python3 scripts/lint-agents-rule-budget.py")).toBeNull();
  });

  test("C3 rejectReason stays a pure synchronous string -> string|null", () => {
    // No `git ls-files` oracle: it interrogates the PR-HEAD index (the
    // attacker's own branch) and preflight runs before merge, so "tracked" is
    // not "reviewed".
    const out = rejectReason("bash scripts/lint-workflows.sh --help");
    expect(out === null || typeof out === "string").toBe(true);
    expect(out).not.toBeInstanceOf(Promise);
  });

  test("C4 normalization is applied before the verb is read", () => {
    // Form B keeps markdown indentation; a Form A block scalar can keep a
    // leading `#`. Both used to yield a nonsense verb ("" / "#") and a FAIL
    // whose message named remedies that could not apply.
    expect(rejectReason("  curl -fsS https://app.soleur.ai/api/inngest")).toBeNull();
    expect(
      rejectReason("# a comment line\ncurl -fsS https://app.soleur.ai/api/inngest"),
    ).toBeNull();
  });
});

describe("#7393 D — credentials_required => SKIP-DECLARED", () => {
  const throwingExecutor: Executor = async () => {
    throw new Error("executor must not be called");
  };

  const declaredBlock = obs(
    "discoverability_test:",
    "  command: doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep SOLEUR_ZOT_INVENTORY --limit 20",
    '  expected_output: "≥1 row"',
    '  credentials_required: "doppler:soleur/prd_terraform — Better Stack\'s query API has no unauthenticated form."',
  );

  test("D1 parseCredentialsRequired reads the sub-field", () => {
    expect(parseCredentialsRequired(declaredBlock)).toMatch(
      /doppler:soleur\/prd_terraform/,
    );
    expect(
      parseCredentialsRequired(
        obs("discoverability_test:", "  command: curl https://x", '  expected_output: "200"'),
      ),
    ).toBe("");
  });

  test("D2 a declared probe classifies SKIP-DECLARED without executing", async () => {
    const out = await classifyDiscoverabilityResult({
      planPath: "plans/x.md",
      planBody: `## Observability\n\n${declaredBlock}\n`,
      prBody: "",
      runner: throwingExecutor,
    });
    expect(out.result).toBe("SKIP-DECLARED");
    // The declared scope is surfaced verbatim — it is the reviewable artifact.
    expect(out.reason ?? "").toMatch(/doppler:soleur\/prd_terraform/);
  });

  // Each of the three shapes below was measured to yield SKIP-DECLARED — i.e. to
  // silently waive the entire check — before the sub-block scoping landed.
  test("D2b a declaration outside the discoverability_test sub-block does NOT waive", async () => {
    const body = [
      "## Observability",
      "",
      "liveness_signal:",
      "  what: the thing",
      "  credentials_required: Grafana viewer role",
      "",
      "discoverability_test:",
      "  command: grep -c . AGENTS.md",
      '  expected_output: "110"',
      "",
    ].join("\n");
    expect(parseCredentialsRequired(body)).toBe("");
    const out = await classifyDiscoverabilityResult({
      planPath: "plans/x.md",
      planBody: body,
      prBody: "",
      runner: stubExecutor(0, "110\n"),
    });
    // The runnable unauthenticated probe must actually run.
    expect(out.result).toBe("PASS");
  });

  test("D2c copying the documented template does NOT waive the check", async () => {
    // plan-issue-templates.md ships this line verbatim. Before the fix it parsed
    // as a valid non-placeholder declaration whose "declared scope" was the
    // template's own explanatory comment.
    const body = [
      "## Observability",
      "",
      "discoverability_test:",
      "  command: doppler secrets get FOO --plain",
      '  expected_output: "x"',
      "  credentials_required: # OPTIONAL. Only when the property has no unauthenticated substitute.",
      "",
    ].join("\n");
    expect(parseCredentialsRequired(body)).toBe("");
    const out = await classifyDiscoverabilityResult({
      planPath: "plans/x.md",
      planBody: body,
      prBody: "",
      runner: throwingExecutor,
    });
    // Falls through to the verb gate — the correct outcome for a doppler probe.
    expect(out.result).toBe("FAIL");
    expect(out.reason ?? "").toMatch(/not on the probe-verb allowlist/i);
  });

  test("D2d a bare block/fold indicator does NOT waive the check", () => {
    // Includes the CHOMPED forms: #6772 made those first-class for `command:`,
    // so they are the likelier shape an author reaches for, and the original set
    // covered only the two least likely.
    for (const ind of [">", ">-", ">+", "|", "|-", "|+"]) {
      const body = [
        "## Observability",
        "",
        "discoverability_test:",
        "  command: doppler secrets get FOO",
        `  credentials_required: ${ind}`,
        "",
      ].join("\n");
      expect(parseCredentialsRequired(body), `indicator ${ind}`).toBe("");
    }
  });

  test("D3 a placeholder declaration FAILs (existing placeholder machinery)", async () => {
    for (const placeholder of [
      "TBD",
      "TODO",
      "N/A",
      "tbd",
      "<fill me in>",
      // The two markers the rest of the repo treats as canonical "this field
      // says nothing" — originally absent from preflight's set, so they GRANTED
      // the waiver instead of refusing it.
      "placeholder",
      "manual operator check",
      // Quoted and trailing-whitespace forms. These were the bash-ONLY bypass:
      // the runtime stripped `"` and never trimmed, so `'placeholder'` and
      // `TODO  ` reached SKIP-DECLARED while this mirror correctly FAILed them.
      // The suite could not see it because every fixture went through the mirror.
      "'placeholder'",
      '"TODO"',
      "TODO  ",
      "  TBD",
    ]) {
      const body = `## Observability\n\n${obs(
        "discoverability_test:",
        "  command: doppler secrets get FOO --plain",
        '  expected_output: "ok"',
        `  credentials_required: ${placeholder}`,
      )}\n`;
      const out = await classifyDiscoverabilityResult({
        planPath: "plans/x.md",
        planBody: body,
        prBody: "",
        runner: throwingExecutor,
      });
      expect(out.result, placeholder).toBe("FAIL");
      expect(out.reason ?? "", placeholder).toMatch(/placeholder/i);
    }
  });

  test("D4 ssh is NOT overridable by a declaration", async () => {
    const body = `## Observability\n\n${obs(
      "discoverability_test:",
      "  command: ssh web-1 systemctl status inngest",
      '  expected_output: "active"',
      '  credentials_required: "ssh:web-1 — needs host access"',
    )}\n`;
    const out = await classifyDiscoverabilityResult({
      planPath: "plans/x.md",
      planBody: body,
      prBody: "",
      runner: throwingExecutor,
    });
    expect(out.result).toBe("FAIL");
    expect(out.reason ?? "").toMatch(/ssh/i);
  });

  test("D5 the SKIP-DECLARED fixture classifies without executing", async () => {
    const out = await classifyDiscoverabilityResult({
      planPath: "plans/10.md",
      planBody: fx("10-credentials-required-skip.md"),
      prBody: "",
      runner: throwingExecutor,
    });
    expect(out.result).toBe("SKIP-DECLARED");
    expect(out.reason ?? "").toMatch(/prd_terraform/);
  });

  test("D5b the advisory fires only when the declared verb IS executable", async () => {
    // Applying the verb gate to declared probes as a REJECT would re-close the
    // door #7393 opened (`doppler` is deliberately off the allowlist). A plain
    // advisory would fire on ~100% of declarations. So it targets the actual
    // abuse gradient: a declared probe whose verb Check 10 could have run.
    const mk = (command: string) =>
      `## Observability\n\n${obs(
        "discoverability_test:",
        `  command: ${command}`,
        '  expected_output: "x"',
        '  credentials_required: "doppler:soleur/prd_terraform — no unauthenticated form"',
      )}\n`;

    const notExecutable = await classifyDiscoverabilityResult({
      planPath: "plans/x.md",
      planBody: mk("doppler run -p soleur -c prd_terraform -- scripts/q.sh"),
      prBody: "",
      runner: throwingExecutor,
    });
    expect(notExecutable.result).toBe("SKIP-DECLARED");
    expect(notExecutable.reason ?? "", "no advisory for a genuinely un-runnable verb").not.toMatch(
      /advisory/i,
    );

    const executable = await classifyDiscoverabilityResult({
      planPath: "plans/x.md",
      planBody: mk("curl -fsS -o /dev/null https://app.soleur.ai/api/inngest"),
      prBody: "",
      runner: throwingExecutor,
    });
    expect(executable.result).toBe("SKIP-DECLARED");
    expect(executable.reason ?? "", "advisory expected for an executable verb").toMatch(
      /advisory/i,
    );
    // Still does not execute — the advisory is a signal, not a downgrade.
    expect(executable.reason ?? "").toMatch(/did NOT execute/);
  });

  test("D6 the not-allowlisted fixture FAILs without executing", async () => {
    const out = await classifyDiscoverabilityResult({
      planPath: "plans/09.md",
      planBody: fx("09-verb-not-allowlisted.md"),
      prBody: "",
      runner: throwingExecutor,
    });
    expect(out.result).toBe("FAIL");
    expect(out.reason ?? "").toMatch(/not on the probe-verb allowlist/i);
  });
});

describe("#7393 E — fail-closed sandbox, no unsandboxed fallback", () => {
  const throwingExecutor: Executor = async () => {
    throw new Error("executor must not be called");
  };

  const passBody = `## Observability\n\n${obs(
    "discoverability_test:",
    "  command: grep -c . AGENTS.md",
    '  expected_output: "110"',
  )}\n`;

  test("E1 sandbox unavailable => SKIP naming the sandbox, executor never called", async () => {
    const out = await classifyDiscoverabilityResult({
      planPath: "plans/x.md",
      planBody: passBody,
      prBody: "",
      runner: throwingExecutor,
      sandboxAvailable: false,
    });
    // Its OWN terminal — folded into ordinary SKIP, "the gate verified nothing"
    // was indistinguishable from "the gate had nothing to do".
    expect(out.result).toBe("SKIP-NOSANDBOX");
    expect(out.reason ?? "").toMatch(/sandbox/i);
    // Fail-closed, stated: a degraded sandbox must never revert to the status quo.
    expect(out.reason ?? "").toMatch(/bwrap|bubblewrap/i);
    // bwrap is Linux-only, so on macOS this is permanent, not transient. The
    // message must say so rather than implying a retryable condition.
    expect(out.reason ?? "").toMatch(/Linux-only|macOS/i);
  });

  test("E2 sandbox available => the executor IS reached (E1 is not vacuous)", async () => {
    const out = await classifyDiscoverabilityResult({
      planPath: "plans/x.md",
      planBody: passBody,
      prBody: "",
      runner: stubExecutor(0, "110\n"),
      sandboxAvailable: true,
    });
    expect(out.result).toBe("PASS");
  });
});

describe("#7393 F — SKILL.md runtime wiring (gate windows, never whole-file)", () => {
  const skill = readFileSync(SKILL_PATH, { encoding: "utf8" });
  const lines = skill.split("\n");

  // Window helpers are shared at module scope (see makeGateWindow).

  // The sandbox flags live in ONE array so the establishment probe and the real
  // run cannot drift; anchor the window on that array rather than on the exec
  // line, which references it by name.
  //
  // window-assembly: sandboxWindow — this window spans ONLY the `BWRAP_ARGS=( … )`
  // literal, which is NARROWER than the mount set. The full assembly is
  // BWRAP_ARGS + GIT_BIND + BWRAP_PROC + the exec line, and three separate
  // one-line edits outside this window each re-opened the operator's credential
  // surface with the whole suite green. The sibling assertions at "1e" below pin
  // the assembly's remainder: gitBindAssigns and procAssigns are matched against
  // the WHOLE Check 10 body (not this window), and the `+=` checks at "2" bound
  // append sites for all three arrays. The FOURTH member — the exec line — is
  // pinned separately by the anchored full-invocation regex in test F2 above,
  // NOT by 1e or 2; loosening F2 would leave this declaration reading true while
  // that member went unpinned. Any new mount-injection site must be added to
  // those assertions, not here.
  const sandboxWindow = (): string => {
    const idx = uniqueIndex(lines, (l) => /^BWRAP_ARGS=\(/.test(l), "BWRAP_ARGS=(");
    const end = lines.findIndex((l, i) => i > idx && /^\)/.test(l));
    expect(end).toBeGreaterThan(idx);
    return stripComments(lines.slice(idx, end + 1).join("\n"));
  };

  test("F1 AC1 — Step 10.4 delegates to the extracted gate, not to inline bash", () => {
    const check10 = skill.match(/### Check 10:[\s\S]*?(?=^### Check \d+|^## )/m);
    expect(check10).not.toBeNull();
    // The gate is a real file so the parity harness below can EXECUTE it. An
    // inline copy plus a hand-maintained mirror is what let two parser
    // asymmetries ship green inside the PR that created the mirror.
    expect(check10![0]).toMatch(/probe-verb-gate\.sh/);
    // The retired denylist alternation must be gone from the runtime (it is
    // still legitimately named in the surrounding prose as history).
    expect(readFileSync(GATE_PATH, { encoding: "utf8" })).not.toMatch(
      /\(doppler\|gh\|aws\|supabase\|stripe/,
    );
  });

  test("F1c the runtime normalizes $CMD ONCE, before the gate, the reject and the exec", () => {
    // Gate/execute coherence. Normalizing inside the gate alone produced a real
    // laundering gap: the gate judged the NORMALIZED command while Step 10.5's
    // shell-active reject tested the RAW one, so a Form A block scalar with a
    // leading `#` comment was accepted by the gate and rejected by the runtime on
    // its embedded newline. The parity harness compares only the GATE, so it was
    // structurally blind to this — hence a positional assertion here.
    const norm = lines.findIndex((l) => /^CMD="\$\(printf '%s' "\$CMD" \| sed/.test(l));
    const gate = lines.findIndex((l) => /^PROBE_GATE=/.test(l));
    const reject = lines.findIndex((l) => /shell-active token; refusing to run/.test(l));
    const exec = lines.findIndex((l) => /^DT_OUT=\$\(/.test(l));
    expect(norm, "normalization line must exist").toBeGreaterThan(-1);
    expect(gate, "gate invocation must exist").toBeGreaterThan(-1);
    expect(reject, "shell-active reject must exist").toBeGreaterThan(-1);
    expect(exec, "exec line must exist").toBeGreaterThan(-1);
    // Every consumer must see the normalized string.
    expect(norm, "normalize before the verb gate").toBeLessThan(gate);
    expect(norm, "normalize before the shell-active reject").toBeLessThan(reject);
    expect(norm, "normalize before the sandboxed exec").toBeLessThan(exec);
  });

  test("F1d between the FORM_A fence and the exec, CMD is written only by the 3 normalize assignments (#8102)", () => {
    // The parser decodes a YAML-quoted inline scalar ONCE (parse-form-a.awk). Any
    // later rewrite of $CMD — the #8149 quote strip, or a decode moved downstream —
    // double-decodes `command: "'x'"` into `x`, or makes the gate and the exec see
    // different strings. The window starts at the FORM_A fence CLOSE, so a rewrite
    // slipped into the normalize fence above its anchor is inside it.
    //
    // A BARE-TOKEN count rather than assignment regexes: every spelling that can
    // write the variable — `CMD=`, `CMD+=`, `CMD[0]=`, `printf -v CMD`,
    // `printf -v "CMD"`, `read -r CMD`, `declare -n r=CMD` — names it as a bare
    // token, while every READ is `$CMD` / `${CMD…}`. Longer identifiers (`CMD_DEQ`)
    // are excluded on both sides. Counted over CODE lines only (inside ``` fences,
    // comments stripped), so prose naming the variable cannot move the pin.
    const { parseEnd } = step104Chain(lines);
    const exec = uniqueIndex(lines, (l) => /^DT_OUT=\$\(/.test(l), "DT_OUT=$(");
    expect(exec, "the exec follows the FORM_A fence").toBeGreaterThan(parseEnd);
    let inFence = false;
    const code: string[] = [];
    for (const l of lines.slice(parseEnd + 1, exec + 1)) {
      if (/^```/.test(l)) {
        inFence = !inFence;
        continue;
      }
      if (inFence) code.push(l);
    }
    const window = stripComments(code.join("\n"));
    const bare = window.match(/(?<![$\w{])CMD(?!\w)/g) ?? [];
    const lineHits = window.split("\n").filter((l) => /(?<![$\w{])CMD(?!\w)/.test(l));
    expect(bare.length, `bare CMD tokens after the FORM_A fence: ${JSON.stringify(lineHits)}`).toBe(3);
    expect(
      lineHits.every((l) => /^CMD="/.test(l)),
      `the 3 bare tokens are the normalize block's own \`CMD="…"\` lines: ${JSON.stringify(lineHits)}`,
    ).toBe(true);
  });

  test("F2 AC2 — the sandbox carries the load-bearing binds", () => {
    const w = sandboxWindow();
    expect(w).toMatch(/--ro-bind "\$REPO_ROOT" "\$REPO_ROOT"/);
    expect(w).toMatch(/--tmpfs \/home/);
    expect(w).toMatch(/--tmpfs \/run/);
    expect(w).toMatch(/--unshare-all/);
    // `/var` is not bound, so without this `/var/tmp` does not exist and every
    // probe using this repo's own scratch convention (TMPDIR=/var/tmp) dies on
    // `mktemp: No such file or directory`. Found by the execution replay.
    expect(w).toMatch(/--tmpfs \/var\/tmp/);
    // `--tmpfs /run` removes /run/systemd/resolve/stub-resolv.conf, which
    // /etc/resolv.conf symlinks to; without the rebind every curl probe returns
    // rc=6 — indistinguishable from the #4148 DNS-typo regression.
    expect(w).toMatch(/--ro-bind "\$RESOLV" "\$RESOLV"/);
    // In a worktree `.git` is a FILE pointing at the git common dir under the
    // bare repo root — outside $REPO_ROOT. Without this bind every `git` probe
    // fails `fatal: not a git repository`, and `git` is an allowlisted verb.
    // Soleur runs in worktrees by default, so this is the common case.
    expect(w).toMatch(/\$\{GIT_BIND\[@\]\}/);
    // The exec must consume that same array — one source of truth for the flags,
    // so the establishment probe and the real run cannot diverge.
    const execLine = lines.find((l) => /^DT_OUT=\$\(/.test(l)) ?? "";
    expect(execLine).toMatch(/bwrap/);
    expect(execLine).toMatch(/\$\{BWRAP_ARGS\[@\]\}/);
    // Without this the probe inherits preflight's stdin: a command that reads
    // stdin either eats input the caller was still using, or blocks the full
    // 15s and misreports as a timeout.
    expect(execLine).toMatch(/<\/dev\/null/);
    // ANCHORED PREFIX, not three independent presence checks. Presence alone
    // permits arbitrary EXTRA bwrap flags between the array expansion and the
    // interpreter — `… "${BWRAP_ARGS[@]}" --ro-bind /home /home /usr/bin/env …`
    // satisfied every assertion above while restoring the operator's $HOME.
    // The mount set being closed (F2b) is worth nothing if the exec line may
    // append to it, so pin the two as ADJACENT.
    //
    // `env -i` is load-bearing and is asserted HERE because it is the ONLY
    // control over environment-resident credentials. bwrap does not scrub the
    // environment: measured, a variable set in preflight's env survives into the
    // sandbox verbatim. DOPPLER_TOKEN, GH_TOKEN and ANTHROPIC_API_KEY live in
    // the environment ONLY — no on-disk store to unmount — so the surrounding
    // "the files are gone anyway" reasoning does not reach them. With `curl`
    // allowlisted and --share-net retaining egress, dropping `-i` is a one-token
    // edit that exfiltrates every credential in preflight's environment.
    expect(
      execLine,
      "nothing may sit between the mount array and env -i, and -i must survive",
    ).toMatch(
      /bwrap "\$\{BWRAP_PROC\[@\]\}" "\$\{BWRAP_ARGS\[@\]\}" \/usr\/bin\/env -i PATH=\/usr\/local\/bin:\/usr\/bin:\/bin HOME=\/tmp timeout 15s bash -c "\$CMD"/,
    );
  });

  test("F2b AC2 — the sandbox mount set is CLOSED, not merely populated", () => {
    // Presence assertions ask "are the good flags there?" and never "are ONLY
    // the good flags there?" — and on a mount-flag array ADDITION is the attack.
    // Measured, all three of these stayed 119/0 green against presence-only
    // assertions, and each restores the operator's real $HOME (Doppler token,
    // SSH keys, D-Bus keyring) inside the sandbox whose entire purpose is
    // removing them:
    //   BWRAP_ARGS+=(--bind /home /home)   appended after the array closes
    //   GIT_BIND+=(--bind /home /home)     appended after its assignment
    //   --bind /home /home                 added INSIDE the array
    const check10 = skill.match(/### Check 10:[\s\S]*?(?=^### Check \d+|^## )/m);
    expect(check10).not.toBeNull();
    const body = stripComments(check10![0]);

    // 1. Every bind in Check 10 is READ-ONLY. Enumerate what is there and
    //    set-compare, rather than grepping for the ones we hope to find.
    const binds = [...body.matchAll(/(^|\s)(--(?:ro-)?bind[a-z-]*)\b/g)].map((m) => m[2]);
    expect(binds.length, "expected some binds").toBeGreaterThan(0);
    expect(
      [...new Set(binds)].sort(),
      "only --ro-bind may appear; a writable --bind re-opens the credential surface",
    ).toEqual(["--ro-bind"]);

    // 1b. THE SOURCE SET IS CLOSED. The assertion above is a WRITABILITY
    //     predicate, not a closure one: `--ro-bind /home /home` satisfies it and
    //     restores the operator's real $HOME wholesale. Measured against live
    //     bwrap with that single line added, an absolute-path read of
    //     the Doppler config under ~/.doppler/ returned the 294-byte token and
    //     ~/.ssh listed private keys — inside the sandbox built to remove them,
    //     with this suite reporting 115/0 green and the integrity gate 7/7.
    //     Read-only is sufficient to EXFILTRATE: Check 10 prints probe stdout,
    //     `curl` is allowlisted, and --share-net retains egress. --ro-bind only
    //     closes write-back escalation, never the credential surface.
    //     So enumerate SOURCES over the array window and set-compare.
    const win = sandboxWindow();
    expect(
      [...new Set([...win.matchAll(/--ro-bind\s+(\S+)/g)].map((m) => m[1]))].sort(),
      "the --ro-bind SOURCE set is closed; a read-only /home re-bind restores the credential surface",
    ).toEqual(['"$REPO_ROOT"', '"$RESOLV"', "/etc", "/usr"]);

    // 1c. Closed in the DELETION direction too. Removing `--tmpfs /home` exposes
    //     the real home exactly as an added bind would, and presence-style
    //     assertions are all green when a tmpfs is deleted rather than added.
    expect(
      [...new Set([...win.matchAll(/--tmpfs\s+(\S+)/g)].map((m) => m[1]))].sort(),
      "the --tmpfs set is closed; deleting --tmpfs /home re-exposes the operator home",
    ).toEqual(["/home", "/root", "/run", "/tmp", "/var/tmp"]);

    // 1d. Only GIT_BIND may inject mounts by expansion — otherwise 1b is bypassed
    //     by `FOO_BIND=(--ro-bind /home /home)` declared outside the window and
    //     expanded inside it.
    expect(
      [...new Set([...win.matchAll(/\$\{(\w+)\[@\]\}/g)].map((m) => m[1]))].sort(),
      "only GIT_BIND may inject mounts by expansion",
    ).toEqual(["GIT_BIND"]);
    // Quotes are NOT part of the pattern above: requiring them made an UNQUOTED
    // `${FOO_BIND[@]}` inside the window invisible to this very assertion —
    // the exact case its comment describes, defeated by dropping two characters.
    // Unquoted expansion is also a word-splitting bug, so pin it separately.
    expect(
      [...win.matchAll(/(.?)\$\{\w+\[@\]\}(.?)/g)].map((m) => m[1] + m[2]),
      "every array expansion in the mount vector must be double-quoted",
    ).toEqual(Array((win.match(/\$\{\w+\[@\]\}/g) ?? []).length).fill('""'));

    // 1e. The arrays that reach the exec line must be ASSIGNED exactly where we
    //     think. 1d pins WHICH names may expand; it does not bound how many times
    //     each is ASSIGNED, and both arrays are assigned OUTSIDE sandboxWindow().
    //     Measured, all three of these left the suite green: a second
    //     `GIT_BIND=(--ro-bind /home /home)` after the `fi`; an `else` branch
    //     assigning the same; and `BWRAP_PROC=(--proc /proc --ro-bind /home /realhome)`.
    //     The destination matters — `--tmpfs /home` does not shadow /realhome, and a
    //     live bwrap replay reached the Doppler token, ~/.ssh and the gh token store.
    const gitBindAssigns = [...body.matchAll(/^\s*GIT_BIND=\((.*)\)\s*$/gm)].map((m) => m[1]);
    expect(
      gitBindAssigns,
      "GIT_BIND is assigned exactly twice: the empty init and the conditional ro-bind",
    ).toEqual(["", '--ro-bind "$GIT_COMMON_DIR" "$GIT_COMMON_DIR"']);
    const procAssigns = [...body.matchAll(/^\s*BWRAP_PROC=\((.*)\)\s*$/gm)].map((m) => m[1]);
    expect(
      procAssigns,
      "BWRAP_PROC carries --proc only; its degrade form is empty",
    ).toEqual(["--proc /proc", ""]);

    // 2. The arrays are ASSIGNED, never appended to. `uniqueIndex` pins the
    //    assignment; nothing stopped a later `+=`.
    expect((body.match(/BWRAP_ARGS\+=/g) ?? []).length, "BWRAP_ARGS must never be appended to").toBe(0);
    expect((body.match(/GIT_BIND\+=/g) ?? []).length, "GIT_BIND must never be appended to").toBe(0);
    expect((body.match(/BWRAP_PROC\+=/g) ?? []).length, "BWRAP_PROC must never be appended to").toBe(0);

    // 3. No --dev-bind / --bind-try smuggling a writable mount under another name.
    expect(body).not.toMatch(/--dev-bind\b/);
    expect(body).not.toMatch(/--bind-try\b/);
    // The overlay family matches NONE of the bind regexes above (it does not
    // contain the token `bind`), so it would re-expose /home past every
    // assertion in this test. Named explicitly rather than left to the
    // enumeration, because the enumeration cannot see it at all.
    expect(body).not.toMatch(/--(?:ro-|tmp-)?overlay(?:-src)?\b/);
  });

  test("F3 AC2 — mount order is load-bearing: --tmpfs /home precedes the repo bind", () => {
    const w = sandboxWindow();
    const tmpfsHome = w.indexOf("--tmpfs /home");
    const repoBind = w.indexOf('--ro-bind "$REPO_ROOT"');
    expect(tmpfsHome).toBeGreaterThanOrEqual(0);
    expect(repoBind).toBeGreaterThanOrEqual(0);
    // Reversed, the tmpfs silently clobbers the repo bind and every probe dies
    // with `Can't chdir` — a failure that reads as bwrap incompatibility.
    expect(tmpfsHome).toBeLessThan(repoBind);
  });

  test("F4 AC5b — --proc /proc degrades rather than failing the sandbox", () => {
    const check10 = skill.match(/### Check 10:[\s\S]*?(?=^### Check \d+|^## )/m);
    expect(check10).not.toBeNull();
    // /proc cannot be mounted in a nested user namespace (the repo already knows
    // this: `enableWeakerNestedSandbox`, #1557). A hard --proc would SKIP Check 10
    // in every containerized run — including the one-shot pipeline's own — while
    // looking exactly like the fail-closed design working correctly.
    //
    // Assert the DEGRADATION STRUCTURE, not the presence of the token. A bare
    // `toMatch(/BWRAP_PROC/)` survived renaming the assignment away, because the
    // name still occurred in the `"${BWRAP_PROC[@]}"` expansions further down —
    // the `cq-assert-anchor-not-bare-token` trap, caught by mutation.
    const body = check10![0];
    // 1. The strong form is attempted first.
    expect(body).toMatch(/^BWRAP_PROC=\(--proc \/proc\)$/m);
    // 2. On establishment failure it is emptied and retried ONCE.
    expect(body).toMatch(/^\s*BWRAP_PROC=\(\)$/m);
    // 3. The retry really is the sandbox minus --proc, not a second identical try.
    expect(body).toMatch(/if ! bwrap "\$\{BWRAP_ARGS\[@\]\}" true/);
    // 4. Only then does it give up — fail-closed, never unsandboxed.
    expect(body).toMatch(/SKIP-NOSANDBOX: Check 10 could not establish the bwrap sandbox/);
    // The give-up must state MEASURED causes, not a hypothesis (AP-021): the
    // earlier message named apparmor_restrict_unprivileged_userns without ever
    // reading it, while 2>/dev/null discarded bwrap's own stderr.
    expect(body).toMatch(/max_user_namespaces/);
    expect(body).toMatch(/SOLEUR_PREFLIGHT_CHECK10_NOSANDBOX/);
    expect(body).toMatch(/enableWeakerNestedSandbox|nested user namespace/i);
  });

  test("F4b the git common dir is bound read-only, and only when it is outside the repo", () => {
    const check10 = skill.match(/### Check 10:[\s\S]*?(?=^### Check \d+|^## )/m);
    const body = check10![0];
    // Resolve it the way git itself does — `.git/` string-concatenation is wrong
    // in a worktree, where `.git` is a file rather than a directory.
    expect(body).toMatch(/GIT_COMMON_DIR="\$\(git rev-parse --path-format=absolute --git-common-dir\)"/);
    // Conditional: in a NON-worktree checkout the common dir is already inside
    // $REPO_ROOT, and binding it again is redundant.
    expect(body).toMatch(/if \[\[ "\$GIT_COMMON_DIR" != "\$REPO_ROOT"\/\* \]\]/);
    // READ-ONLY — a writable bind would reopen the .git/hooks/pre-commit
    // write-back escalation that `/soleur:ship` would then execute with the
    // operator's real $HOME.
    expect(body).toMatch(/GIT_BIND=\(--ro-bind "\$GIT_COMMON_DIR" "\$GIT_COMMON_DIR"\)/);
    expect(body).not.toMatch(/GIT_BIND=\(--bind "\$GIT_COMMON_DIR"/);
  });

  test("F5 no unsandboxed fallback survives in Check 10", () => {
    const check10 = skill.match(/### Check 10:[\s\S]*?(?=^### Check \d+|^## )/m);
    expect(check10).not.toBeNull();
    // The pre-#7393 unsandboxed exec line must be gone: an `env -i ... timeout`
    // that is not wrapped by bwrap is exactly the fallback this design forbids.
    const execLines = check10![0]
      .split("\n")
      .filter((l) => /^DT_OUT=\$\(/.test(l));
    expect(execLines.length).toBe(1);
    expect(execLines[0]).toMatch(/bwrap|BWRAP/);
  });

  test("F6 AC16 — exactly one PASS terminal survives the matrix growth", () => {
    const check10 = skill.match(/### Check 10:[\s\S]*?(?=^### Check \d+|^## )/m);
    const rows = check10![0].match(/^\|\s*\d+\s*\|/gm) ?? [];
    expect(rows.length).toBeGreaterThanOrEqual(11);
    const passRows =
      check10![0].match(/^\|\s*\d+\s*\|[^\n]*\*\*PASS\*\*/gm) ?? [];
    expect(passRows.length).toBe(1);
    // SKIP-DECLARED is its own terminal, never folded into ordinary SKIP.
    expect(check10![0]).toMatch(/\*\*SKIP-DECLARED\*\*/);
  });

  test("F7 AC13 — SKIP-DECLARED is visible headless and in the Phase 2 aggregate", () => {
    // The global headless contract says "on PASS/SKIP continue silently"; a
    // terminal that exists only to be reviewable must not be silenced by it.
    const headless = skill.match(/On all PASS[^\n]*\n/);
    expect(headless).not.toBeNull();
    expect(headless![0]).toMatch(/SKIP-DECLARED/);
  });

  test("F8 the retired denylist is documented as retired, not silently deleted", () => {
    // Keeping the retired control named (and its limitation) is what stops a
    // future reader re-deriving it. The Sharp Edge must survive.
    expect(skill).toMatch(/PROBE_VERB_ALLOWLIST/);
    expect(skill).toMatch(/every allowlist entry is an authority grant/i);
  });
});

describe("#7393 G — credentials_required corpus baseline", () => {
  // AC14: every new adoption of the waiver must be a reviewable diff line rather
  // than invisible drift. The anchor is a PARSED declaration inside a plan's
  // `## Observability` block — never a bare `grep -c credentials_required:`,
  // which counts the prose in the plan that INTRODUCED the field (measured: 5
  // line-hits, 0 declarations) and would read as adoption that never happened.
  //
  // The numbered entries below are frozen history. The live list and its rules are at BASELINE_DECLARED_PROBES.
  //
  // 0 -> 1 on 2026-08-11 (#7440). THIS IS THE REVIEWABLE DIFF LINE THE COMMENT ABOVE
  // ASKS FOR — the first genuine adoption of the waiver.
  //
  // Declaring plan: `2026-08-11-fix-registry-zot-log-shipping-plan.md`. Confirmed
  // intentional against this gate's own instruction (delete a stray line, baseline only a
  // genuine one) on three counts:
  //   1. PLACEMENT — it is a correctly-indented child of the `discoverability_test:`
  //      sub-block, not a leftover template comment or a stray top-level line.
  //   2. TRUTH — the probe it describes
  //      (`scripts/followthroughs/zot-log-channel-7440.sh`) reads the Better Stack Logs
  //      ClickHouse warehouse, which needs BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}.
  //   3. NO SUBSTITUTE — the warehouse exposes no public read surface, and the property
  //      under test is "a row reached THIS specific source", which is unverifiable from
  //      outside it. So this is not a probe that could have been written credential-free.
  // Note the waiver is orthogonal to `hr-observability-as-plan-quality-gate`'s no-SSH
  // requirement, which that probe satisfies: it is a warehouse query, not a host login.
  //
  // 1 -> 2 on 2026-08-13 (#7455). SECOND REVIEWABLE DIFF LINE.
  //
  // Declaring plan: `2026-08-12-chore-adr-184-status-flip-accepted-plan.md` (archived).
  // This is the ADR-184 `adopting -> accepted` flip, and it declares the SAME probe as the
  // #7440 plan above — deliberately, because it is the same channel's readback. Confirmed
  // intentional on the same three counts:
  //   1. PLACEMENT — correctly-indented child of the `discoverability_test:` sub-block.
  //      Verified with the gate's own sub-block-scoped awk, not a whole-file grep.
  //   2. TRUTH — same probe, same three BETTERSTACK_QUERY_* secrets.
  //   3. NO SUBSTITUTE — unchanged from the #7440 reasoning. An unauthenticated variant
  //      could only prove the host is up, which is a different claim and is already
  //      covered by the SOLEUR_ZOT_DISK heartbeat.
  // Why a second plan declares the same probe at all: the flip PR began as docs-only and
  // needed no `## Observability` block. Review folded in a comment-only
  // `cloud-init-registry.yml` correction, which put an `apps/*/infra/` path in the diff and
  // armed preflight Check 10 — so the block was authored during ship, and the honest
  // discoverability test for "is that channel live?" is the probe that reads it back.

  // #7456 (2026-08-13) briefly declared the waiver for this same probe and WITHDREW it before
  // merge: that PR does not change the probe's PASS arm, so a credentialed run would have
  // verified a property it did not alter. Its discoverability_test points at the
  // credential-free fixture suite instead. The count is therefore unchanged by it.

  // 2 -> 3 on 2026-08-13 (#7462/#7516). THIRD reviewable diff line. Renumbered at merge:
  //
  // #7455 landed its own 1 -> 2 on main while this branch was open, so this entry is the
  // THIRD adoption, not the second — the all-members-baseline class that turns main RED when a
  // sibling PR adds a member to the guarded set. Caught at the ship-time sync, not by CI.
  //
  // Declaring plan: `2026-08-12-fix-inngest-zot-primary-bootstrap-pull-plan.md` (archived
  // by that PR's compound step; this walk is deliberately recursive, so `archive/` counts
  // — an archived plan's waiver is still an adopted waiver). Confirmed intentional on the
  // same three counts:
  //   1. PLACEMENT — a correctly-indented child of the `discoverability_test:` sub-block,
  //      verified by parsing rather than by grep (a bare grep also hits the plan that
  //      INTRODUCED the field, which declares nothing).
  //   2. TRUTH — the probe is
  //      `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 1h
  //      --grep inngest_zot --grep inngest_ghcr_fallback`, i.e. the SAME Better Stack
  //      ClickHouse warehouse as the entry above, needing the same
  //      BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}. The script is committed and +x, and
  //      the equivalent query was executed successfully during that PR's review.
  //   3. NO SUBSTITUTE — the dedicated inngest host (10.0.1.40) is deny-all-public and
  //      not SSH-inspectable by policy, and its ONLY off-box channel was (until #6500 added a
  //      boot-time Sentry emit) a direct-curl POST to that warehouse. The property under test is "this host's boot markers reached
  //      that source", which is unverifiable from outside it. Also a warehouse query, not
  //      a host login, so the no-SSH requirement is satisfied.
  //
  // WHY THIS SURFACED LATE, so the next reader does not misdiagnose it as archival drift:
  // the declaration landed with the plan at the branch's first commit, but every CI run on
  // that branch until the last was CANCELLED by the next push, so this gate never completed
  // until then. Measured both ways — this plan contributes exactly ONE declaration whether it
  // sits at its live path or under archive/; the move is not the cause. (The absolute count at
  // the time of that measurement was 2; it is 3 here only because #7455 merged in between.)
  // 3 -> 4 on 2026-08-16 (#7565). THE REVIEWABLE DIFF LINE, and the first adoption whose
  // requirement is NOT a credential — recorded as such rather than glossed, because the
  // field's NAME says credential and this one does not.
  //
  // Declaring plan: `archive/20260816-203735-2026-08-16-fix-t5-checksum-never-evaluated-plan.md`.
  //   1. PLACEMENT — a correctly-indented child of `discoverability_test:`, verified by
  //      running this file's own parser both ways. It is deliberately an INLINE scalar: the
  //      Check 10 reader is a flat awk over the key line, so a folded `>-` or block `|`
  //      value extracts as the bare indicator and is then treated as ABSENT, which would
  //      execute the probe rather than waive it. Measured — the folded form was written
  //      first and read back as `>-`.
  //   2. TRUTH — the probe is the git-data runcmd rehearsal, which starts 8 ubuntu:24.04
  //      containers that download the genuine Doppler tarball from the GitHub release CDN
  //      and assert a wrong DOPPLER_SHA256 aborts the chain before tar/chmod. Measured
  //      runtime ~3 min against Check 10's 15s cap; the bwrap sandbox binds no docker
  //      socket, so the probe cannot start there at all.
  //   3. NO SUBSTITUTE — the property under test IS the container-level abort ordering.
  //      Any sandbox-runnable stand-in degenerates to a source grep, which is precisely the
  //      vacuity #7565 exists to close (its predecessor asserted four markers all satisfied
  //      by the download failing). The job that does run it is `deploy-script-tests`.
  //
  // WHERE THIS DIFFERS FROM THE TWO ABOVE, stated so the next reader can judge whether the
  // field should be widened or renamed rather than inheriting a precedent silently: those
  // declare BETTERSTACK_QUERY_* against a warehouse with no public read surface — a genuine
  // credential. This declares a docker daemon plus wall clock. The field's semantics as
  // documented are "no unauthenticated substitute"; the honest reading here is "no
  // sandbox-runnable substitute". Both end at the same place — executing it in the sandbox
  // would fail for want of a precondition and prove nothing — which is why the field is
  // used rather than the probe being weakened to fit. If a third non-credential adoption
  // appears, that is the signal to rename the field, not to keep stretching it.
  //
  // 4 -> 5 on 2026-08-16 — A COLLISION, RESOLVED BY COUNTING, NOT BY PICKING A SIDE.
  // #7565 and #7555 each took this counter 3 -> 4 concurrently, for DIFFERENT plans, so
  // neither branch's `4` was ever right once both landed. The corpus was re-walked at
  // resolution and returns 5 declaring plans; both adoption records are kept below because
  // each is the reviewable diff line for its own probe, and deleting either would leave a
  // baseline whose justification is missing exactly one entry.
  //
  // This is the all-members-baseline hazard the first entry documents, arriving twice at
  // once. A counter that every branch increments needs re-derivation at merge, not a bump.
  //
  // 3 -> 4 on 2026-08-16 (#7555). FOURTH REVIEWABLE DIFF LINE.
  //
  // Renumbered on rebase: #7462/#7516 took 2 -> 3 on main while this branch was open. That is
  // the same all-members-baseline class the entry above documents, hitting the entry that
  // documents it — so the count is asserted here, not inherited from the branch.
  //
  // Declaring plan: `2026-08-13-fix-zot-mirror-large-layer-upload-timeout-plan.md`, for the
  // probe `scripts/followthroughs/zot-upload-ceiling-7556.sh`. Confirmed intentional against
  // this gate's own instruction (delete a stray line, baseline only a genuine one) on the
  // same three counts:
  //   1. PLACEMENT — a correctly-indented child of the `discoverability_test:` sub-block,
  //      not a leftover template comment and not a stray top-level line.
  //   2. TRUTH — the probe reads BOTH of its signals out of the Better Stack Logs ClickHouse
  //      warehouse (zot's boot `configuration settings` line for delivery, and the PATCH
  //      /blobs/uploads HTTP API rows plus the best-effort PatchBlobUpload error rows for
  //      absence), which needs
  //      BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}.
  //   3. NO SUBSTITUTE — the property is the ABSENCE of a server-side upload failure on a
  //      deny-all-public private host (10.0.1.30, no ingress). Nothing unauthenticated can
  //      observe that host's logs, and an unauthenticated variant could at most show the
  //      registry answering, which is a different claim already covered by the
  //      SOLEUR_ZOT_DISK heartbeat.
  // Distinct from the three probes above rather than another declaration of the same one:
  // those read a log CHANNEL's liveness (#7440) or a host's boot markers (#7462); this reads a
  // CONFIG VALUE the host reports about itself plus a failure class, and it is the closure
  // criterion for #7556.
  // Same orthogonality note applies — a warehouse query, not a host login, so
  // `hr-no-ssh-fallback-in-runbooks` is satisfied.
  // 5 -> 6 (#7674). The sixth is
  // `plans/archive/20260825-134550-2026-08-25-fix-inngest-host-not-serving-and-latch-gate-blindness-plan.md`,
  // and it was checked against this assertion's own instruction before the number moved rather
  // than after: the declaration sits INSIDE that plan's `discoverability_test:` sub-block, not
  // adrift in the observability block, and it is genuine — the probe it names
  // (`scripts/followthroughs/inngest-host-not-serving-7674.sh`) asserts a property of the live
  // host's Better Stack telemetry, for which no unauthenticated substitute reads that source. So
  // it is a real declaration to be baselined, not a template leftover to be deleted.
  // 6 -> 7 (#7695). The seventh is
  // `plans/2026-09-02-infra-inngest-volume-recut-luks-plan.md`. Its declaration was ALREADY in
  // that plan before this change — but written as a folded `>-` scalar, and Check 10 reads this
  // sub-field with a flat awk that takes only the key line. The runtime therefore saw the value
  // as the bare block indicator `>-`, which it correctly classifies as "declares nothing", so
  // the waiver silently did not apply and the corpus count did not include it. Inlining the
  // value is what made the existing declaration visible to both the runtime and this baseline.
  // Checked against this assertion's own instruction before the number moved: the declaration
  // sits INSIDE that plan's `discoverability_test:` sub-block, and it is genuine — Better Stack
  // is the only source for the marker rows the probe reads, and it has no unauthenticated read
  // surface, so no unauthenticated probe verifies the same property.
  // 7 -> 8 (#7772). Confirmed against this assertion's own instruction BEFORE the number moved:
  // the new declaration is in `2026-09-03-feat-git-data-pre-birth-hardening-plan.md`, it sits
  // INSIDE that plan's `discoverability_test:` sub-block, and it is genuine — the probe's two
  // halves are local (`git-data-userdata-budget.sh --json` plus a grep over the RENDER), and its
  // value says "none" for exactly that reason, while naming the one adjacent read that DOES need
  // `BETTERSTACK_QUERY_*` and has no unauthenticated substitute. Not a leftover template comment
  // and not a stray line outside the sub-block, which are the two cases this instruction says to
  // DELETE rather than baseline.
  // 8 -> 9 (#7873). Confirmed against this assertion's own instruction BEFORE the
  // number moved: the new declaration is in
  // `2026-09-07-fix-betterstack-roundtrip-credfwd-lefthook-plan.md`, it sits INSIDE
  // that plan's `discoverability_test:` sub-block, and it is genuine — the probe
  // reads the warehouse for a stored `SOLEUR_ZOT_INVENTORY` row to prove the
  // pinned-and-confined invocation still reaches its destination, and per #7855 an
  // ingest POST proves reachability and NOT storage, so there is no unauthenticated
  // substitute for `BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}`. Not a leftover
  // template comment and not a stray line outside the sub-block, which are the two
  // cases this instruction says to DELETE rather than baseline.
  // 9 -> 10 (#7829). RENUMBERED AT MERGE, not authored as 9 -> 10: this branch wrote
  // 8 -> 9 while #7873 landed its own 8 -> 9 on main, so ours is the TENTH adoption. This
  // is the all-members-baseline class the #7462/#7516 entry above already records — a
  // sibling adding a member to the guarded set turns main RED unless the later branch
  // renumbers. Caught at the ship-time sync as a merge conflict, which is the only place
  // it CAN be caught: both branches were green in isolation.
  //
  // Confirmed against this assertion's own instruction BEFORE the number moved — the two
  // cases it says to DELETE rather than baseline are a leftover template comment and a
  // stray line outside the sub-block, and this is neither:
  //   1. PLACEMENT — a correctly-indented child of `discoverability_test:` in
  //      `plans/archive/20260908-094935-fix-byok-cap-breach-audit-ledger-plan.md`, verified
  //      by running Check 10's own sub-block-scoped awk against it, not a whole-file grep.
  //      It is deliberately an INLINE scalar for the #7565 reason, and that mattered here:
  //      the value was first written wrapped across four lines, and the flat key-line reader
  //      extracted `"Doppler soleur/<env> DATABASE_URL_POOLER. This is the` — a truncated
  //      half-sentence with an unbalanced quote. It still COUNTED as a declaration, so the
  //      waiver applied while preflight printed that fragment to the operator as "the
  //      declared scope", which defeats the reviewability SKIP-DECLARED exists for. Inlining
  //      it is what makes the printed scope the whole scope.
  //   2. TRUTH — the probe is `psql "$DATABASE_URL_POOLER" -f
  //      apps/web-platform/supabase/verify/137_byok_cap_breach_audit_row.sql`, committed in
  //      the same PR and the SAME file the release pipeline's verify-migrations job runs
  //      post-apply, so the on-demand probe and the CI gate cannot drift apart.
  //   3. NO SUBSTITUTE — the property is a claim about the DEPLOYED catalogue (the RPC's
  //      return type, the absence of a cap RAISE, the widened CHECK, the corrected window
  //      arithmetic, the founder filter). A Supabase project exposes no unauthenticated read
  //      of function definitions or constraints, and the RPC itself is service_role-only —
  //      `authenticated` cannot execute it — so an anon probe cannot even call it, let alone
  //      assert its body. Also a database query, not a host login, so the no-SSH requirement
  //      in `hr-observability-as-plan-quality-gate` is satisfied.
  // 10 -> 11 -> 10 (#7909/#7910). The increment was WITHDRAWN in the same PR that
  // made it, and the reason is worth keeping: the declaration was accurate about
  // credentials and still the wrong field. `--print-epoch` reads only local git
  // history and needs nothing, so there was nothing to waive -- but declaring it
  // made Check 10 skip WITHOUT EXECUTING, and the plan it waived claimed the
  // probe "exits 0" for a command that exits 2. A person caught that; the gate
  // that exists to catch it had been told not to look. The probe now reaches
  // Check 10 through `scripts/ccla-icla-watch-discoverability.sh`, which asserts
  // the exit-2 invariant instead of waiving it.
  //
  // The general shape: a `credentials_required` value can be TRUE and still be
  // the wrong field, because the question it answers is not "does this need a
  // credential" but "is there no unauthenticated probe of the same property".
  //
  // The 10 that remains is #7873's and #7829's, untouched by this PR.
  //
  // 10 -> 11 on 2026-09-10 (#8017/#8015/#8013). ELEVENTH reviewable diff line.
  //
  // Declaring plan: `2026-09-10-fix-inngest-probe-schema-8-mount-devid-plan.md`.
  // Confirmed intentional on the gate's own three counts:
  //   1. PLACEMENT - a correctly-indented two-space child of the `discoverability_test:`
  //      sub-block, verified by reading the block rather than by grep (a bare grep also hits
  //      the prose in the plan that INTRODUCED the field, which declares nothing).
  //   2. TRUTH - the probe reads the Better Stack Logs ClickHouse warehouse via
  //      `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh`, needing
  //      BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}. Not asserted: the query was EXECUTED
  //      during this PR and returned the live row (it is what established that #8013's ULID
  //      is currently in the warehouse). A warehouse query, not a host login, so
  //      hr-no-ssh-fallback-in-runbooks is satisfied.
  //   3. NO SUBSTITUTE - the dedicated inngest host (10.0.1.40) is deny-all-public by policy,
  //      and the property under test is "THIS host emitted a row carrying probe_schema=8 with
  //      data_mount_devid and registry_fns". That is unverifiable from outside the warehouse;
  //      an unauthenticated probe could at most show the host is up, a different claim.
  //
  // AND THE WAIVER'S OWN HAZARD FIRED HERE, which is worth recording rather than just
  // baselining past. Declaring this field makes preflight Check 10 SKIP WITHOUT EXECUTING, so
  // the command is grimly unverified by construction - and the plan's first version grepped
  // `SOLEUR_INNGEST_SERVER_PROBE`, which returns ZERO rows against the live host, because that
  // host reports vector_active=inactive and its probe reaches the warehouse through the
  // phone-home fallback under a DIFFERENT marker. rc=0, empty stderr, indistinguishable from
  // "the host is dark". It was caught only by running it. The command was corrected to grep
  // the stage (`inngest-server-probe`) and re-measured. This is the #7873 shape the comment
  // above describes: a `credentials_required` that is TRUE and still lets a wrong command
  // through, because the waiver removes the only thing that would have executed it.
  //
  // 11 -> 12 (#8026, 2026-09-11): the archived plan
  // `plans/archive/20260910-160213-2026-09-10-fix-bwrap-probe-self-report-plan.md`.
  //   1. PLACEMENT - two-space child of `discoverability_test:`, read from the block.
  //   2. TRUTH - the probe is `doppler run -p soleur -c prd_terraform -- bash
  //      scripts/betterstack-query.sh --since 12h --grep '<the two ci-deploy markers>'`, needing
  //      BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}. EXECUTED during that PR: it is the read that
  //      returned the single 2026-09-09T22:31:56Z rollback row (message with no bwrap text) that
  //      the whole change exists to enrich. A warehouse query, not a host login.
  //   3. NO SUBSTITUTE - the property is "the DEPLOY_ROLLBACK / SANDBOX_PROBE_OK line reaches
  //      Better Stack from the deploy host"; the sink has no anonymous read, and a grep over the
  //      source file would verify the diff, not the delivery.
  // The plan's ORIGINAL command named `scripts/followthroughs/bwrap-probe-selfreport-check.sh
  // --dry-run`, a script that PR deliberately did not build - so Check 10 would have FAILed on a
  // missing file rather than on the property. It was replaced (old command kept in a dated
  // superseded note beneath the block), which is why the declaration is new although the plan
  // predates it.
  // 13th declaration (2026-09-17): knowledge-base/project/plans/
  // 2026-09-17-feat-upstream-devin-cloud-parity-asks-plan.md — the #8160
  // drift-watcher liveness probe runs `gh run list` on this repo's Actions,
  // which needs GH_TOKEN read access; unauthenticated reads cannot see run
  // state. Declaration is genuine (the probe executes post-merge), so the
  // baseline moves rather than the plan's line being deleted.
  // 14th declaration — #7960 (PR #8272) raised this 13 -> 14. PLACEMENT: two-space child of
  // `discoverability_test:` in the #7960 plan. TRUTH: the probe is
  // `bash scripts/followthroughs/zot-last-err-redact-7500.sh`, which reads
  // BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (read-only Logs SQL) and was EXECUTED during that
  // PR — the live run that returned `exit 3 … lacks err_redact_rev` on boot 78111e0e. NO
  // SUBSTITUTE: the property is the CONTENT of warehouse rows the registry host POSTs, and that
  // source has no unauthenticated read path; grepping the producer would verify the diff, not the
  // delivery.
  // 15th declaration — #8281 (PR #8276) raised this 14 -> 15. PLACEMENT: two-space child of
  // `discoverability_test:` in the archived WikiSkill Phase 1 plan, single-line quoted scalar
  // (preflight Check 10's flat reader treats a folded `>` scalar as absent). TRUTH: the probe is
  // `bash scripts/followthroughs/compound-promote-outcome-8281.sh`, which reads
  // BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (read-only Logs SQL) to decode the
  // SOLEUR_COMPOUND_PROMOTE_OUTCOME marker the cron emits. NO SUBSTITUTE: the property is that a
  // SCHEDULED fire's marker reached Better Stack, and that sink has no unauthenticated read path.
  // 16th declaration — #8392 (PR #8394) raised this 15 -> 16. PLACEMENT: two-space child of
  // `discoverability_test:` in the first-text-block plan, single-line quoted scalar. TRUTH: the
  // probe is the `scripts/betterstack-query.sh --grep SOLEUR_COMPOUND_PROMOTE_OUTCOME` pipeline in
  // that plan's `command:`, which reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (read-only Logs
  // SQL) to count decoded outcome rows. NO SUBSTITUTE: the property is the CONTENT of warehouse
  // rows the cron POSTs, and that sink has no unauthenticated read path — grepping the emitter
  // would verify the diff, not the delivery.
  // 17th declaration — #8427 (PR #8428) raised this 16 -> 17. PLACEMENT: two-space child of
  // `discoverability_test:` in the diff-underivable enum-split plan, single-line quoted scalar.
  // TRUTH: the probe is the `scripts/betterstack-query.sh --grep SOLEUR_COMPOUND_PROMOTE_OUTCOME`
  // pipeline in that plan's `command:`, projected one level deeper than #8392's — it reads
  // `refusal_detail[].reason`, which is the field this PR adds — and reads
  // BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (read-only Logs SQL). NO SUBSTITUTE: the property
  // is the CONTENT of warehouse rows the cron POSTs, and that sink has no unauthenticated read
  // path — a source grep verifies the diff, not the delivery. A source-invariant probe was
  // considered and declined TWICE, on DUPLICATION: the AST census in
  // cron-compound-promote-outcome-census.test.ts is the authority, and re-deriving its
  // comparison standalone is exactly what produced the vacuous compound-promote-reason-sites.sh
  // this PR deletes. Running the census ITSELF is separately impossible — it is a vitest suite
  // and bun/node/npx all resolve under /home/.../mise, which the bwrap sandbox tmpfs's. That
  // rc=127 point covers the TS runners ONLY: /usr/bin/{python3,jq,curl} DO resolve in the
  // sandbox, so a reimplementation would have run; it would also have been the duplicate.
  // #8450 (2026-09-21): +1 for the actions-queue-tail soak probe — the plan's
  // discoverability_test declares credentials_required for `gh` (Actions read);
  // live queue state has no unauthenticated substitute. Genuine declaration.
  // #8539 (2026-09-22): +1 for the inngest private-NIC boot event — the plan's
  // discoverability_test declares credentials_required for the Better Stack Logs warehouse
  // read. The marker is emitted by a deny-all, no-SSH host and exists only in that warehouse;
  // no unauthenticated endpoint exposes it. Genuine declaration.
  // #8211 (2026-09-23): +1 for the git-data boot_complete probe — the plan's
  // discoverability_test declares credentials_required for the Better Stack ClickHouse
  // read (Doppler soleur/prd_terraform). boot_complete is emitted by a host on the private
  // network and lands only in Better Stack Logs and Sentry, so there is no unauthenticated
  // substitute to read it from. Genuine declaration.
  // #8505 (2026-09-23): +1 (20 -> 21 after merging #8211's +1) for the CI/prd Anthropic key distinctness probe —
  // the plan's discoverability_test runs anthropic-key-distinctness.sh, which compares secret
  // VALUES across Doppler soleur/ci and every soleur/prd* config; no unauthenticated endpoint
  // exposes a secret or its hash. Genuine declaration.
  // #8611 (2026-09-23): +1 for `2026-09-23-fix-anthropic-spend-cron-524-double-run-plan.md` (archived under plans/archive/).
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block. TRUTH: the
  // probe (`scripts/probe-inngest-524-count.sh`) reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}.
  // NO SUBSTITUTE: the property is the count of inngest-server `invalid status code: 524`
  // journald rows in the Logs warehouse, which has no unauthenticated read path. Genuine.
  // #8651 (2026-09-23): +1 for `2026-09-23-fix-web-host-fresh-boot-zot-primary-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block. TRUTH: the
  // probe (`fresh-host-boot-trail.sh --image-origin`) reads SENTRY_ACTIONS_RO_TOKEN. NO SUBSTITUTE:
  // a fresh boot's image origin is recorded only in Sentry events, which have no unauthenticated
  // read path. Genuine.
  // #4781 (2026-09-24): +1 (23 -> 24, after #8651 took 22 -> 23) for `2026-09-23-fix-sentry-auth-alert-empty-filter-recurrence-guard-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block. TRUTH: the
  // probe (`scripts/sentry-alert-live-fidelity.sh`) reads the org's alert workflows with the
  // Doppler prd SENTRY_IAC_AUTH_TOKEN. NO SUBSTITUTE: the property is the LIVE content of those
  // workflows, which no unauthenticated Sentry endpoint exposes. Genuine declaration.
  // #5274 (2026-09-24): +1 (24 -> 25) for `2026-09-24-fix-git-data-plaintext-dirty-journal-dm-snapshot-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block. TRUTH: the
  // probe (`scripts/betterstack-query.sh --grep boot_complete`) reads the Better Stack ClickHouse
  // credentials from Doppler soleur/prd_terraform. NO SUBSTITUTE: `plaintext_journal` rides the
  // git-data host's boot_complete, which lands only in Better Stack Logs and Sentry; the host is
  // on the private network and no unauthenticated endpoint exposes its boot state. Genuine.
  // #8717 (2026-09-24): +1 (25 -> 26, after #5274 took 24 -> 25) for `2026-09-24-fix-leader-loop-prompt-caching-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block. TRUTH: the
  // probe (`scripts/betterstack-query.sh`) reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}
  // (Doppler soleur/prd_terraform). NO SUBSTITUTE: the leader-loop SOLEUR_CLAUDE_COST markers
  // exist only in the Better Stack Logs warehouse, which has no unauthenticated read path. Genuine.
  // #8630 (2026-09-24): +1 (26 -> 27, after #8717 took 25 -> 26) for `2026-09-24-feat-route-cron-monitor-failures-to-email-alert-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block. TRUTH: the
  // probe (`scripts/sentry-alert-live-fidelity.sh`) reads the org's alert workflows with the
  // Doppler prd SENTRY_IAC_AUTH_TOKEN. NO SUBSTITUTE: the property is the LIVE content of the
  // cron-monitor-failure workflow (its detectorIds binding and email action), which no
  // unauthenticated Sentry endpoint exposes. Genuine declaration.
  // #7761 (2026-09-24): +1 (27 -> 28, after #8630 took 26 -> 27) for `2026-09-24-fix-7761-flip-rollout-probe-post-cutover-answer-key-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block. TRUTH: the
  // probe (`scripts/followthroughs/inngest-cutover-flip-rollout-7761.sh`) reads
  // BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}. NO SUBSTITUTE: the evidence is the dedicated host's
  // journald rows in the Logs warehouse, which has no unauthenticated read path. Genuine.
  // #8705 (2026-09-24): +1 (28 -> 29, after #7761 took 27 -> 28) for `2026-09-24-security-rotate-web-probes-read-doppler-token-plan.md` (archived under plans/archive/).
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the probe (`apps/web-platform/infra/scripts/web-probes-token-rotation-verify.sh`) lists
  // soleur/prd service tokens with the Tier-B DOPPLER_TOKEN_TF. NO SUBSTITUTE: service-token
  // metadata (slug, created_at) has no unauthenticated endpoint, and a read service token gets HTTP
  // 403 on the listing (measured 2026-09-24). Genuine declaration.
  // #8737 (2026-09-25): +1 (29 -> 30, after #8705 took 28 -> 29) for `2026-09-25-security-rotate-ghcr-minter-write-doppler-token-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the declared probe is the same verifier (`web-probes-token-rotation-verify.sh`) run for
  // retired slug 61c939b5 with the Tier-B DOPPLER_TOKEN_TF (the plan also runs it for e8e5187f). NO SUBSTITUTE: identical to
  // #8705 — service-token metadata has no unauthenticated endpoint. Genuine declaration.
  // #8754 (2026-09-25): +1 (30 -> 31, after #8737 took 29 -> 30) for `2026-09-25-fix-web-platform-infra-drift-8754-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the probe (a curl GET of the Hetzner firewalls API filtered to `soleur-inngest`) reads
  // HCLOUD_TOKEN from Doppler soleur/prd_terraform. NO SUBSTITUTE: Hetzner exposes a firewall's
  // `applied_to` set only through the authenticated API, and the unauthenticated alternative (a TCP
  // connect to the host's port 22) needs a public IP that changes on every replace. Genuine.
  // #8706 (2026-09-27): +1 (31 -> 32, after #8754 took 30 -> 31) for `2026-09-27-fix-luks-monitor-host-timer-never-installed-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line
  // (it was a `>-` fold, which the reader treats as no declaration). TRUTH: the probe
  // (`scripts/followthroughs/luks-monitor-host-timer-8706.sh`) reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}.
  // NO SUBSTITUTE: the evidence is web-1's luks-monitor.service journald rows in the Logs warehouse,
  // which has no unauthenticated read path. Genuine.
  // #8714 5.4 (2026-09-27): +1 (32 -> 33, after #8706 took 31 -> 32) for `2026-09-27-chore-retire-ghcr-token-minter-and-host-credential-plumbing-plan.md` (archived under plans/archive/).
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the probe (`doppler secrets -p soleur -c prd --only-names`) reads Doppler names only.
  // NO SUBSTITUTE: the property is the ABSENCE of three secret names in Doppler after the merge
  // apply, and a Doppler config listing has no unauthenticated read path. Genuine declaration.
  // #9045 (2026-09-28): +1 (33 -> 34, after #8714 5.4 took 32 -> 33) for `2026-09-28-fix-luks-deadman-host-canary-disarm-and-snapshot-411798619-release-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line
  // (a double-quoted scalar). TRUTH: the probe (`scripts/betterstack-query.sh --grep 'OK: /mnt/data
  // is LUKS-backed'`) reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (Doppler soleur/prd_terraform).
  // NO SUBSTITUTE: the SOLEUR_WORKSPACES_LUKS_DEADMAN markers and the nightly OK row share web-1's
  // luks-monitor journald tag, which lands only in the Logs warehouse; it has no unauthenticated
  // read path. Genuine.
  // #7262/#7270 (2026-09-28): +1 (34 -> 35, after #9045 took 33 -> 34) for `2026-09-28-fix-zot-probe-self-diagnosis-plan.md` (archived under plans/archive/).
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line
  // (a double-quoted scalar). TRUTH: the probe (`scripts/betterstack-query.sh --grep SOLEUR_ZOT_DISK`)
  // reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (Doppler soleur/prd_terraform). NO SUBSTITUTE:
  // the liveness_* counters ride the registry host's direct POST into the Logs warehouse, which has
  // no unauthenticated read path, and the registry host is deny-all-public. Genuine.
  // #8562 (2026-09-28): +1 (35 -> 36, after #7262/#7270 took 34 -> 35) for `2026-09-28-fix-inngest-bootstrap-pull-retrying-unit-plan.md` (archived under plans/archive/).
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line
  // (a double-quoted scalar). TRUTH: the probe (`scripts/followthroughs/inngest-provision-unit-8562.sh`)
  // reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (Doppler soleur/prd_terraform). NO SUBSTITUTE:
  // the provision unit's phone-home rows (provision-unit-armed, bootstrap-done keyed on iid) land only
  // in the Logs warehouse, which has no unauthenticated read path. Genuine.
  // #9169 (2026-09-30): +1 (36 -> 37, after #8562 took 35 -> 36) for `2026-09-30-infra-deny-ghcr-on-web-hosts-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line
  // (a double-quoted scalar). TRUTH: the probe (`scripts/betterstack-query.sh --grep GHCR_DENY`)
  // reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (Doppler soleur/prd_terraform). NO SUBSTITUTE:
  // the per-host GHCR_DENY rows are ci-deploy journald lines that land only in the Logs warehouse,
  // which has no unauthenticated read path, and a host's /etc/hosts has no remote probe. Genuine.
  // #8609 (2026-09-30): +1 (37 -> 38, after #9169 took 36 -> 37) for `2026-09-30-security-evict-runtime-app-key-from-prd-reachability-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line
  // (a double-quoted scalar). TRUTH: the probe (`apps/web-platform/scripts/github-app-key-status.sh`)
  // signs a GET to the HMAC-gated `/hooks/deploy-status` with WEBHOOK_DEPLOY_SECRET plus the CF Access
  // pair (Doppler soleur/prd_terraform). NO SUBSTITUTE: which key source a production host runs must
  // not be disclosed by any unauthenticated endpoint, and deploy state has no other read path. Genuine.
  // #9304 (2026-10-01): +1 (38 -> 39) for `2026-10-01-chore-delete-scheduled-gh-pages-cert-state-sentry-monitor-plan.md`
  // (archived under plans/archive/). PLACEMENT: a correctly-indented child of its `discoverability_test:`
  // sub-block, value on one line (a double-quoted scalar). TRUTH: the probe GETs the Sentry detectors API
  // with SENTRY_IAC_AUTH_TOKEN (Doppler soleur/prd). NO SUBSTITUTE: the detectors API has no
  // unauthenticated read, and "this detector is gone" is unverifiable from outside the org. Genuine.
  // #8016 (2026-10-01): +1 (39 -> 40) for `2026-10-01-fix-deploy-bwrap-probe-sigkill-canary-rollback-plan.md`
  // (archived under plans/archive/). PLACEMENT: a correctly-indented child of its `discoverability_test:`
  // sub-block, value on one line. TRUTH: the probe reads the DEPLOY_ROLLBACK / SANDBOX_PROBE_OK journald
  // lines through `scripts/betterstack-query.sh` under `doppler run -c prd_terraform`
  // (BETTERSTACK_QUERY_*). NO SUBSTITUTE: those lines exist only in production logs, so no
  // unauthenticated read can verify the same property. Genuine.
  // #9342 (2026-10-01): +1 (40 -> 41) for `2026-10-01-chore-alert-on-deploy-rollback-bwrap-probe-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line
  // (a double-quoted scalar). TRUTH: the probe reads the SANDBOX_PROBE_OK journald line through
  // `scripts/betterstack-query.sh` under `doppler run -c prd_terraform` (BETTERSTACK_QUERY_*), which
  // checks the pipeline feeding the new alert. NO SUBSTITUTE: that line exists only in production
  // logs and Better Stack has no unauthenticated read path. Genuine.
  // #6931 (2026-10-01): +1 (41 -> 42, after #9342 took 40 -> 41) for `2026-10-01-feat-web-host-fresh-boot-luks-path-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the probe (`scripts/followthroughs/web2-luks-live-6931.sh`) reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}
  // (Doppler soleur/prd_terraform) alone: it grades from the probe and readiness rows and never reads the marker, so it
  // holds no other credential. NO SUBSTITUTE: web-2's probe and readiness rows land only in the Logs warehouse, which has
  // no unauthenticated read path. Genuine.
  // #9392 (2026-10-03): +1 (42 -> 43) for `2026-10-03-chore-zot-adr096-wrapup-delivery-resolver-alert-adr190-plan.md` (archived under plans/archive/ with a `20261004-124500-` prefix by #9391).
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the probe reads the `GHCR_DENY` journald rows through `scripts/betterstack-query.sh` under
  // `doppler run -c prd_terraform` (BETTERSTACK_QUERY_*), the pipeline that feeds the follow-up alert.
  // NO SUBSTITUTE: Better Stack has no unauthenticated read path. Genuine.
  // #9458 (2026-10-04): +1 (43 -> 44, after #9392 took 42 -> 43) for `2026-10-03-feat-inbox-provider-neutral-email-routing-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the probe (`apps/web-platform/scripts/email-route-status.sh`) reads `public.email_inbox_routes`
  // through DATABASE_URL_POOLER (Doppler soleur/prd). NO SUBSTITUTE: the table is service-role only (RLS on,
  // zero policies, every privilege revoked from anon/authenticated), so no unauthenticated probe can read it.
  // Genuine.
  // #9372 (2026-10-05): +1 (44 -> 45) for `2026-10-05-feat-web2-luks-rebirth-workflow-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the probe (`scripts/followthroughs/web2-luks-live-6931.sh`) reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}
  // (Doppler soleur/prd_terraform) alone and grades web-2's readiness and probe rows. NO SUBSTITUTE: those rows land only
  // in the Logs warehouse, which has no unauthenticated read path. Genuine.
  // #8278 (2026-10-06): +1 (45 -> 46) for `2026-10-06-fix-zot-log-channel-span-grading-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the probe (`scripts/followthroughs/zot-log-channel-7440.sh`) reads BETTERSTACK_QUERY_*
  // (Doppler soleur/prd_terraform) alone and grades verdicts against live warehouse rows on the newest
  // boot. NO SUBSTITUTE: those rows exist only in the Logs warehouse, which has no unauthenticated read
  // path; the fixture suite verifies the arms pre-merge but cannot finish inside the Check-10 cap. Genuine.
  // #9372 (2026-10-06): +1 (46 -> 47) for `2026-10-06-fix-web2-rebirth-emptiness-gate-field-paths-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the probe (`scripts/web2-rebirth-emptiness.sh`) reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}
  // (Doppler soleur/prd_terraform). NO SUBSTITUTE: the property is that the STORED host_metrics rows have
  // the shape the gate's SQL reads, which the fixture suite can model but not observe, and the warehouse
  // has no unauthenticated read path. Genuine. The waiver's own hazard applies: Check 10 skips this
  // command without executing it, so the live read was run by hand during the PR (PASS) instead.
  // #9372 (2026-10-07): +1 (47 -> 48) for `2026-10-07-feat-web-host-reboot-workflow-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line
  // (a double-quoted scalar). TRUTH: the probe (`scripts/web-host-reboot-evidence.sh snapshot`) reads
  // BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (Doppler soleur/prd_terraform) alone and prints web-2's newest
  // readiness, probe and journald boot rows as ids and ages. NO SUBSTITUTE: those rows land only in the Logs
  // warehouse, which has no unauthenticated read path. Genuine.
  // #9372 (2026-10-08): +1 (48 -> 49) for `2026-10-08-fix-web2-luks-evidence-immutability-not-reboot-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the probe (`scripts/followthroughs/web2-luks-live-6931.sh`) reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}
  // (Doppler soleur/prd_terraform) alone and grades web-2's readiness and probe rows. NO SUBSTITUTE: those rows land
  // only in the Logs warehouse, which has no unauthenticated read path. Genuine.
  // #9252/#9390 (2026-10-08): +1 (49 -> 50) for `2026-10-08-chore-zot-pin-v2-1-22-and-docker-pkg-github-deny-registry-replace-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`scripts/betterstack-query.sh --grep SOLEUR_ZOT_DISK`) reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}
  // (Doppler soleur/prd_terraform) and the post-replace registry host's own heartbeat rows are graded for
  // `zot_image_digest=<final D12>`. NO SUBSTITUTE: those rows land only in the Logs warehouse, which has no
  // unauthenticated read path. Genuine.
  // #1285/#2640 (2026-10-09): +1 (50 -> 51) for `2026-10-09-feat-sys-denyread-isolation-deploy-gate-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line
  // (a double-quoted scalar). TRUTH: the probe (`curl -fsS https://deploy.soleur.ai/hooks/deploy-status`)
  // signs the GET with a WEBHOOK_DEPLOY_SECRET HMAC over the empty body plus the
  // CF_ACCESS_CLIENT_ID / CF_ACCESS_CLIENT_SECRET service-token pair (Doppler soleur/prd_terraform) —
  // the same credential shape the retired workspace-isolation soak probe used (G1 PR-4a, #10937; history in git).
  // NO SUBSTITUTE: the endpoint answers 403 without them and the `.workspace_isolation` verdict lives
  // only in the deploy host's state file surfaced through that gate, so no unauthenticated read can
  // verify the live verdict. Genuine.
  // #9826 (2026-10-09): +1 (51 -> 52) for `2026-10-09-feat-runtime-image-cve-scan-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`scripts/betterstack-query.sh SOLEUR_IMAGE_CVE_SCAN`) reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}
  // (Doppler soleur/prd_terraform). NO SUBSTITUTE: the per-finding marker is private BY DESIGN (the repository is public, so
  // the job log carries counts only) and lands only in the Logs warehouse, which has no unauthenticated read path. Genuine.
  // #9871/#9860 (2026-10-09): +1 (52 -> 53) for `2026-10-09-fix-canary-sandbox-failure-self-diagnosis-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`scripts/betterstack-query.sh SOLEUR_CANARY_SANDBOX_DIAG`) reads
  // BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (Doppler soleur/prd_terraform). NO SUBSTITUTE: the bundle is
  // emitted only when a canary sandbox probe fails, and lands only in the Logs warehouse, which has no
  // unauthenticated read path; the deploy-status hook carries the verdict but not the cause. Genuine.
  // #9939 (2026-10-10): +1 (53 -> 54) for `2026-10-10-chore-inngest-luks-first-boot-envfile-ordering-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`scripts/betterstack-assert-absence.sh --host soleur-inngest-prd …`) reads
  // BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (Doppler soleur/prd_terraform). NO SUBSTITUTE: the journal
  // channel rows it asserts absent live only in the Logs warehouse, which has no unauthenticated read
  // path — the host itself is no-SSH. Genuine.
  // #9373 (2026-10-11): +1 (54 -> 55) for `2026-10-10-fix-zot-shipper-cap-exempt-patchblobupload-func-plan.md`
  // (archived under plans/archive/ at ship). PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the command
  // (`scripts/betterstack-query.sh --grep SOLEUR_ZOT_DISK`) reads BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}
  // (Doppler soleur/prd_terraform). NO SUBSTITUTE: the property is the post-replace registry host's own
  // heartbeat rows (new boot_id, zot_restarts, log_shipper_post_fail), which land only in the Logs
  // warehouse, which has no unauthenticated read path. Genuine.
  // #9438 (2026-10-10): +1 (55 -> 56) for `2026-10-10-feat-git-data-host-recurring-liveness-signal-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bun plugins/soleur/scripts/reconcile-live-heartbeats.ts`) reads the Better Stack uptime API with
  // BETTERSTACK_API_TOKEN, to confirm the new `soleur-git-data-host-prd` monitor exists live. NO SUBSTITUTE: a live monitor's
  // existence has no unauthenticated read path; the offline wiring is covered by heartbeat-reprovision-parity and
  // terraform-target-parity. Genuine.
  // #9776 (2026-10-11): +1 (56 -> 57) for `2026-10-10-feat-hosted-autonomous-ask-before-destroy-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the per-ask lines (`decision:"destroy-ask"`) are read by `scripts/betterstack-query.sh` through the soak probe, which
  // needs BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (Doppler soleur/prd_terraform). NO SUBSTITUTE: the per-rule ask counts live
  // only in the private Better Stack sink (the Sentry events are capped per context and carry no per-rule totals), so no
  // unauthenticated read verifies the runtime stream; the static `git grep` in the same block proves only that the emitter exists. Genuine.
  // #7258 Step A (2026-10-11): +1 (57 -> 58) for `2026-10-11-chore-zot-consumer-probe-covers-inngest-bootstrap-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`scripts/betterstack-query.sh --since 1h --grep SOLEUR_ZOT_PROBE_VERDICT`) reads
  // BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (Doppler soleur/prd_terraform). NO SUBSTITUTE: the property is
  // the per-repository marker rows web-1's probe emits (journald -> vector Source 4 -> the Logs warehouse),
  // which have no unauthenticated read path; the host itself is no-SSH. Genuine.
  // #9860 (2026-10-10): +1 (58 -> 59) for `2026-10-10-fix-canary-diag-kernel-denial-and-proc-mask-rows-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`scripts/betterstack-query.sh --grep SOLEUR_CANARY_SANDBOX_DIAG`) reads
  // BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (Doppler soleur/prd_terraform) and expects a `section=kdeny` row.
  // NO SUBSTITUTE: the bundle is emitted only when a canary sandbox probe fails, and lands only in the Logs
  // warehouse, which has no unauthenticated read path. Genuine.
  // #10032 (2026-10-11): +1 (59 -> 60) for `2026-10-11-fix-sandbox-shim-procfs-under-masked-proc-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the AC4 faithful-canary verdict is a deployed signal read from deploy-state +
  // `doppler run -c prd -- scripts/betterstack-query.sh` — the local stand-ins verify code, not
  // the deployed observability state. NO SUBSTITUTE: no unauthenticated path reaches either. Genuine.
  // #10004 (2026-10-11): +1 (60 -> 61) for `2026-10-11-chore-zot-consumer-probe-head-pinned-manifest-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`scripts/betterstack-query.sh --since 1h --grep pin_verdict=pinned`) reads
  // BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (Doppler soleur/prd_terraform). NO SUBSTITUTE: the property is
  // the per-repository marker row web-1's probe emits with the pin verdict (journald -> vector Source 4 -> the
  // Logs warehouse), which has no unauthenticated read path; the host itself is no-SSH. Genuine.
  // #9860 (2026-10-11): +1 (61 -> 62) for `2026-10-11-fix-agent-sandbox-proc-mask-systempaths-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the event is read with a Sentry API token (Doppler prd); the event store has no anonymous query
  // form. NO SUBSTITUTE: the tag and user shape is pinned offline by cc-dispatcher-bash-sandbox-sentry-path.test.ts,
  // but that verifies code, not the deployed event stream. Genuine.
  // #9995 (2026-10-11): +1 (62 -> 63) for `2026-10-11-fix-mu1-ac2-dev-scheduled-github-app-credential-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/probe-github-app-mint.sh`) reads GITHUB_APP_{ID,PRIVATE_KEY} via
  // `doppler run -p soleur -c dev_scheduled` and expects a `GITHUB_APP_MINT` line. NO SUBSTITUTE: a private
  // key's mint liveness has no unauthenticated read path — the JWT only exists signed. Genuine.
  // #10045 (2026-10-12): +1 (63 -> 64) for `2026-10-11-chore-kdeny-kernel-stream-read-grant-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/betterstack-query.sh --since 6h --limit 100 --grep 'section=kdeny'`)
  // reads the Better Stack Telemetry API under `doppler run -p soleur -c prd_terraform`; the emitted
  // kdeny bundle's live content has no unauthenticated read path. NO SUBSTITUTE: the grant's host-side
  // effectiveness (sudo policy accept) is asserted by the terraform_data execute probes at apply time,
  // not repo-readable — the warehouse query is the only observable of the post-apply src=journal arm. Genuine.
  // #10003 (2026-10-12): +1 (64 -> 65) for `2026-10-12-fix-egress-gw-tcp-open-bounded-retry-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`scripts/betterstack-query.sh --since 1h --grep egress_gw_probe`) reads
  // BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (Doppler soleur/prd_terraform). NO SUBSTITUTE: the property is the
  // per-host `egress_gw_probe result=ok` row (journald -> vector -> the Logs warehouse), which has no
  // unauthenticated read path; the host itself is no-SSH. Genuine.
  // #10054 (2026-10-12): +1 (65 -> 66) for `2026-10-12-feat-accept-hosted-must-ask-lane-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the soak probe reads stored Better Stack rows through the ClickHouse HTTP connection credential (Doppler
  // prd_terraform); the warehouse has no unauthenticated read path. NO SUBSTITUTE: the decode and isolation are pinned
  // offline by the probe's own fixture suite, but that verifies code, not the stored stream. Genuine.
  // #9545 (2026-10-15): +1 (67 -> 68, after #7530's 66 -> 67 below) for `2026-10-15-feat-workspace-egress-audit-log-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: `scripts/egress-audit-retention-check.sh` reads the rollup table through the Supabase PostgREST path with the
  // prd service-role key (Doppler soleur/prd): RLS is on with no member policy and every privilege is revoked from
  // anon/authenticated, so the table has no unauthenticated read path. NO SUBSTITUTE: the migration's verify SQL and the
  // live-database harness prove the schema, grants and sweep, but not that rows are fresh or that old rows are gone in
  // the stored data. Genuine.
  // #7530 (2026-10-15): +1 (66 -> 67) for `2026-10-14-fix-registry-phase2-batch-htpasswd-stdin-clientip-alert-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/followthroughs/registry-clientip-alert-7530.sh`) reads Better Stack through the
  // ClickHouse HTTP connection credential (BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}, Doppler soleur/prd_terraform) and
  // grades the stored registry log stream and the live alert predicate. NO SUBSTITUTE: the warehouse has no
  // unauthenticated read path and the registry host is no-SSH; the offline suites verify the code and the SQL text,
  // not the stored stream or the engine. Genuine.
  // #7521 (2026-10-16): +1 (68 -> 69) for `2026-10-16-feat-standing-registry-fill-rate-alarm-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`doppler run -p soleur -c prd_terraform -- bash scripts/followthroughs/zot-fill-rate-probe.sh`)
  // reads Better Stack through the ClickHouse HTTP connection credential (BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD},
  // Doppler soleur/prd_terraform) and grades the stored SOLEUR_ZOT_DISK fill series. NO SUBSTITUTE: the warehouse has no
  // unauthenticated read path and the registry host is no-SSH; the offline suites verify the code and the verdict
  // classification, not the stored stream. Genuine.
  // #10445 (2026-10-18): +1 (69 -> 70) for `2026-10-16-fix-hosted-agent-bash-apply-seccomp-userns-eperm-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/followthroughs/sandbox-readback-10445.sh`) reads the host's /hooks/deploy-status
  // through the deploy-webhook HMAC (Doppler soleur/prd_terraform) plus the Cloudflare Access service token, and `gh api`
  // compare with GH_TOKEN. NO SUBSTITUTE: the deploy-status hook has no unauthenticated read path and the host is no-SSH;
  // the offline suite drives the script against stubs and proves the verdict logic, not the live deployed state. Genuine.
  // #10552 (2026-10-19): +1 (70 -> 71) for `2026-10-19-fix-compound-promote-diff-underivable-apply-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/followthroughs/compound-promote-draft-edit-10552.sh`) reads Better Stack through the
  // ClickHouse HTTP connection credential (BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}, Doppler soleur/prd_terraform) and
  // grades the stored SOLEUR_COMPOUND_PROMOTE_OUTCOME rows of the weekly cron against an allowlist of refusals that can
  // only occur after a server-derived diff was accepted. NO SUBSTITUTE: the warehouse has no unauthenticated read path;
  // the offline suite drives the script against stubs and proves the verdict classification, not the stored stream or
  // that the model's anchors match real files in production. Genuine.
  // #10136 (2026-10-18): +1 (71 -> 72) for `2026-10-18-feat-inngest-tls-verification-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 15m --grep stage=tls-health --limit 1`)
  // reads the Inngest host's `tls-health` series through the ClickHouse HTTP connection credential
  // (BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}, Doppler soleur/prd_terraform). NO SUBSTITUTE: the row is emitted by the
  // host's own timer through the Better Stack ingest and has no unauthenticated read path; the Inngest host is no-SSH and
  // deny-all-public, and the offline suites verify the emitter's field list and the listener's behaviour against stubs,
  // not that the stored stream carries them. Genuine.
  // #10453 (2026-10-19): +1 (72 -> 73) for `2026-10-19-fix-sandbox-incident-followups-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/followthroughs/sdk-bash-smoke-verdict-10548.sh`) reads the host's /hooks/deploy-status
  // through the deploy-webhook HMAC (Doppler soleur/prd_terraform) plus the Cloudflare Access service token, and prints the
  // `.sdk_bash_smoke` ledger (verdict, coverage, soak counters). NO SUBSTITUTE: the deploy-status hook has no unauthenticated
  // read path and the host is no-SSH; the offline suite drives the script against stubs and proves the verdict logic, not
  // the live deployed state. Genuine.
  // #10455 (2026-10-22): +1 (73 -> 74) for `2026-10-20-feat-sandbox-runtime-synthetic-and-detection-gaps-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`scripts/betterstack-query.sh --since 1h --grep web-bash-synthetic`) reads the Better Stack log warehouse
  // through the Doppler soleur/prd_terraform BETTERSTACK_QUERY_* connection; the warehouse has no unauthenticated read path.
  // NO SUBSTITUTE: the offline suite drives the synthetic against a mock docker and proves the verdict logic, not that a live
  // host emitted the line. Genuine.
  // #10786 (2026-10-22): +1 (74 -> 75) for `2026-10-22-fix-rehearsal-skip-persistence-probe-marker-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/followthroughs/t5-skip-persistence-bound-7510.sh`) downloads the Actions run logs of the
  // last 20 successful main `infra-validation.yml` runs through `gh run view --log` and prints PASS, FAIL or TRANSIENT. NO
  // SUBSTITUTE: run logs are retrievable only through the authenticated GitHub API (GH_TOKEN with actions:read), so no
  // unauthenticated probe verifies the same property; the offline suite drives the probe against stubs and the real runner's
  // stdout, and proves the contract, not that the live logs carry the relayed lines. Genuine.
  // #10136 (2026-10-22): +1 (75 -> 76) for `2026-10-22-fix-inngest-canary-inspect-duplicate-env-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 7d --grep 'INNGEST_LINK: class=' --limit 1`)
  // reads the web hosts' `ci-deploy` journald rows through the ClickHouse HTTP connection credential
  // (BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}, Doppler soleur/prd_terraform). NO SUBSTITUTE: the rows are shipped by the host's own
  // Vector from journald and the warehouse has no unauthenticated read path; the ingest token is write-only and the hosts are no-SSH, and
  // the offline suites drive the canary check and the scrub against stubs and prove the event grammar, not that the stored stream carries it. Genuine.
  // #10934 (2026-10-23): +1 (76 -> 77) for `2026-10-23-fix-inngest-selfgate-name-failing-phase-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 7d --grep 'INNGEST_LINK: class=' --limit 1`)
  // reads the web hosts' `ci-deploy` journald rows through the ClickHouse HTTP connection credential
  // (BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}, Doppler soleur/prd_terraform). NO SUBSTITUTE: the rows are shipped by the host's own
  // Vector from journald and the warehouse has no unauthenticated read path; the ingest token is write-only and the hosts are no-SSH, and
  // the offline suites drive the self-gate against a shared curl profile table and real curl and prove the event grammar, not that the stored
  // stream carries the new phase fields. Genuine.
  // #8293 (2026-10-24): +1 (77 -> 78) for `2026-10-24-feat-wikiskill-pattern-layer-proposer-index-ledger-reader-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/betterstack-query.sh --since 14d --grep SOLEUR_COMPOUND_PROMOTE_OUTCOME --limit 1`) reads the weekly
  // marker row through the ClickHouse HTTP connection credential (BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}). NO SUBSTITUTE: the marker is
  // shipped by the web host's pino WARN path and the warehouse has no unauthenticated read path; the offline suites drive the handler and the
  // emitter against stubs and prove the field set, not that the stored stream carries it (same declaration as the #8281 probe). Genuine.
  // #11087/#10917 (2026-10-25): +1 (78 -> 79) for `2026-10-25-fix-release-cache-cap-and-skip-monitor-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command reads the repository's Actions cache usage (`gh api repos/jikig-ai/soleur/actions/cache/usage`) with a GH_TOKEN that
  // has actions:read. NO SUBSTITUTE: the endpoint has no unauthenticated form, and the property being verified is the repo's own cache bytes,
  // which only that endpoint reports; the offline suite proves the probe's exit-code table, not the live number. Genuine.
  // #10975 (2026-10-25): +1 (79 -> 80) for `2026-10-25-feat-ship-terminator-journald-to-better-stack-plan.md` (now under plans/archive/).
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash -c 'doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since 1h --grep soleur-inngest-tls.service --limit 3'`)
  // reads the Inngest host's terminator journal rows through the ClickHouse HTTP connection credential
  // (BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}, Doppler soleur/prd_terraform). NO SUBSTITUTE: the rows are shipped by the host's own
  // Vector from journald and the warehouse has no unauthenticated read path; the ingest token is write-only and the host is no-SSH, and
  // the offline suites drive the drop-list against `vector test` fixtures and prove the filter's behaviour, not that the stored stream
  // carries the unit's rows. Genuine.
  // #9927 (2026-10-25): +1 (80 -> 81) for `2026-10-24-feat-inngest-host-replace-window-prework-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the post-replace check reads the keeper's host-emitted row through the Better Stack ClickHouse read connection
  // (BETTERSTACK_QUERY_*, Doppler soleur/prd_terraform). NO SUBSTITUTE: the host is deny-all-public with no SSH and the ingest token is
  // write-only; the offline suites prove the row grammar, not that the stored stream carries it. Genuine.
  // #11139 (2026-10-26): +1 (81 -> 82) for `2026-10-26-chore-trim-inngest-user-data-before-host-replace-plan.md` (now under plans/archive/).
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash apps/web-platform/infra/inngest-userdata-budget.sh --json`) renders the template with Terraform's
  // `templatefile()` and `base64gzip()`; the `terraform` binary is not on Check 10's sandbox PATH and no allowlisted verb renders it.
  // The declaration says so and says it is a tool-absence waiver, not a credential. NO SUBSTITUTE: the real gate is the CI job
  // `inngest-userdata-budget` (it runs on every infra PR and every push to main) plus the same script run locally. Genuine, and the
  // narrowest reading of the field: Check 10 records SKIP-DECLARED instead of a FAIL on an `rc=127` that proves nothing.
  // #10552 (2026-10-26): +1 (82 -> 83) for `2026-10-26-fix-compound-promote-proposer-refusal-line-cap-and-skill-guard-plan.md` (now under plans/archive/).
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/followthroughs/compound-promote-draft-edit-10552.sh`) reads the proposer's outcome rows from the
  // Better Stack ClickHouse read connection (BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}, Doppler soleur/prd_scheduled). NO SUBSTITUTE: the
  // refusal rows exist only in Better Stack and the warehouse has no unauthenticated read path; the offline suites prove the marker
  // grammar and the probe's grading, not that the stored stream carries a run's rows. Genuine.
  // #11179 (2026-10-26): +1 (83 -> 84) for `2026-10-26-feat-git-data-plaintext-volume-terraform-destroy-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash apps/web-platform/infra/git-data-plaintext-volume-state.sh`) reads the Hetzner API (volumes and servers by
  // name) with HCLOUD_TOKEN_READONLY from Doppler soleur/prd_terraform. NO SUBSTITUTE: the provider API has no unauthenticated read of
  // volume state, the host is no-SSH, and the offline suite drives the probe against a curl shim, not against the provider. Genuine.
  // #11195 (2026-10-27): the probe command above is RETIRED (the script was deleted with the one-shot destroy workflow after run
  // 40478209838). The declaration stays in the archived plan as history, so the count stays 85 and the TRUTH note above no longer holds.
  // #10550 (2026-10-26): +1 (84 -> 85) for `2026-10-26-feat-wikiskill-phase-2-gated-new-skill-creation-plan.md` (now under plans/archive/).
  // #10550 (2026-10-27): +1 (85 -> 86) for `2026-10-27-fix-create-arm-reserve-week-cap-slot-plan.md` (now under plans/archive/): the same
  // marker-stream probe as the entry above, for the same reason (the marker exists only in production logs; no unauthenticated read path). Genuine.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/betterstack-query.sh --since 30d --grep SOLEUR_COMPOUND_PROMOTE_OUTCOME --limit 5`) reads the
  // proposer's outcome marker rows from the Better Stack ClickHouse read connection (Better Stack Logs read token, Doppler). NO SUBSTITUTE:
  // the marker exists only in production logs and the warehouse has no unauthenticated read path; the offline suites prove the marker
  // grammar, not that the stored stream carries a run's rows. Genuine.
  // #11303 (2026-10-27): +1 (86 -> 87) for `2026-10-27-fix-gated-tier-allowedtools-bypass-plan.md` (now under plans/archive/).
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/betterstack-assert-absence.sh --host soleur-web-platform ...`) reads production log rows from the
  // Better Stack ClickHouse read connection (BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}, Doppler soleur/prd_terraform). NO SUBSTITUTE: the
  // `CAN_USE_TOOL_SHADOWED` rows exist only in production logs and the warehouse has no unauthenticated read path; the offline suites prove
  // the probe's grading, not that the stored stream carries a session's rows. Genuine.
  // #4672 (2026-10-29): +1 (87 -> 88) for `2026-10-27-feat-durable-action-bound-approval-requests-plan.md` (now under plans/archive/).
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/betterstack-query.sh --since 1h --grep SOLEUR_APPROVAL_SWEEP`) reads the production marker stream from
  // the Better Stack read connection (read token, Doppler prd_terraform). NO SUBSTITUTE: the sweep marker is emitted by the production cron
  // and exists only in the stored stream; no unauthenticated probe proves the markers reach the aggregator. Genuine.
  // #11569 (2026-10-30): +1 (88 -> 89) for `2026-10-30-fix-messages-update-policy-and-harness-hygiene-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command runs the committed `verify/181` catalog queries (pg_policies, column privileges, ACLs of public.messages) against
  // the production database over the pooler. NO SUBSTITUTE: policy and grant state exist only in the live catalog, so no unauthenticated
  // probe verifies the same property; the plan's `credentials_required` line names the Doppler prd connection. Genuine.
  // #11704 / PR #11713 (2026-10-31): +1 (89 -> 90) for `2026-10-31-feat-git-data-flip-preconditions-overlay-classification-success-signal-plan.md` (now under plans/archive/).
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/followthroughs/git-data-replication-signal.sh --since 15m`) reads the reporter line and the
  // `git_data_replication_success` marker rows from Better Stack through the read connection (Doppler soleur/prd_terraform). NO SUBSTITUTE:
  // those rows exist only in the stored log stream and Better Stack has no unauthenticated reader, so no probe verifies the same
  // property without the credentials; the plan's `credentials_required` line names the three BETTERSTACK_QUERY_* secrets. Genuine.
  // flip-token split (2026-11-01, #9927 item 4): +1 (90 -> 91) for `2026-11-01-feat-inngest-flip-token-split-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/betterstack-query.sh --since 72h --grep provision-unit-armed --limit 1`) reads the boot
  // phone-home row the replaced host emits once per host life; it verifies BOOT ARMING (the flip write precedes the arming item and a
  // failed write aborts runcmd), NOT the flip-token property itself. It returns a row only after the owner-gated host replace, and a
  // healthy host older than 72 h returns nothing (the instance-id keyed recipe in runbooks/inngest-server.md is the precise read).
  // NO SUBSTITUTE: the row exists only in the stored log stream and Better Stack has no unauthenticated reader; the plan's
  // `credentials_required` line names the BETTERSTACK_QUERY_* secrets. Genuine.
  // #6027 (2026-11-01): +1 (91 -> 92) for `2026-11-01-feat-web2-pool-spread-ga-lb-plan.md` — the ga-lb-pool-soak follow-through probe.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the probe reads the live CF pool-health API + the Better Stack incidents stream; neither
  // has an unauthenticated substitute. Genuine.
  // #9826 slice 2a (2026-11-02): +1 (92 -> 93, rebased over #6027 at ship) for `2026-11-02-feat-image-cve-scan-2a-record-v2-report-only-gate-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/betterstack-query.sh --since 2d --raw-only --grep SOLEUR_IMAGE_CVE_VERDICT --limit 20 | jq -R ...`, a
  // structural decode that selects only decoded rows whose message IS the marker) reads
  // BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (Doppler soleur/prd_terraform) and verifies a per-run verdict row exists (one row per
  // completed non-push release-workflow run; a row does not imply a deploy). NO SUBSTITUTE:
  // the row is private BY DESIGN (public repository, so the job log carries counts only) and lands only in the Logs warehouse, which has
  // no unauthenticated read path; the plan's `credentials_required` line names the three BETTERSTACK_QUERY_* secrets. Genuine.
  // #6027 AC4 (2026-11-02): +1 (93 -> 94, rebased over #9826 slice 2a at merge) for `2026-11-02-fix-lb-health-alert-new-health-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the probe reads the Cloudflare `alerting/v3/policies` list via
  // CF_API_TOKEN/CF_ACCOUNT_ID (Doppler soleur/prd_terraform) to verify the web_lb_health policy
  // exists enabled. NO SUBSTITUTE: the CF alerting API has no unauthenticated read surface. Genuine.
  // #12180 (2026-11-05): +1 (94 -> 95) for `2026-11-05-fix-egress-gw-probe-silent-invert-metric-plan.md` — the egress-gw probe-silence soak probe.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the command (`bash scripts/followthroughs/egress-gw-probe-silent-12180.sh`) reads the Better Stack incidents API and the
  // Telemetry alert listing with BETTERSTACK_API_TOKEN plus the three BETTERSTACK_QUERY_* secrets (Doppler soleur/prd_terraform).
  // NO SUBSTITUTE: neither the incident list nor the alert listing has an unauthenticated read surface. Genuine.
  // 95 -> 96 on 2026-11-09 (#12289, PR #12462 signed relay hello): the plan's `## Observability` block declares the Better Stack read
  // credentials (Doppler prd_terraform) its relay_hello_window / peer-deny discoverability probe needs. PLACEMENT: a child of the
  // `discoverability_test:` sub-block. TRUTH: the probe is a Better Stack log query with no unauthenticated read surface. NO SUBSTITUTE:
  // a deployed host's log row is reachable only through that query. Genuine.
  // 96 -> 97 on 2026-11-10 (#8211, PR #12536 relay hello key slot): measured by this test before the bump (Received 97, the new
  // entry is `2026-11-09-feat-relay-hello-key-rotation-ghcr-push-diagnostics-plan.md`). PLACEMENT: a child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe (`bash scripts/betterstack-query.sh --since 30d --grep
  // relay_hello_key_fp`) is a Better Stack log query that needs BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} (Doppler prd_terraform).
  // NO SUBSTITUTE: a host container's warn line is reachable only through that query, which has no unauthenticated reader. Genuine.
  // 97 -> 98 on 2026-11-17 (#6606, PR #12844 Sentry uptime dedupe): the new entry is
  // `2026-11-17-feat-sentry-uptime-dedupe-observability-cost-cut-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe (`bash scripts/sentry-alert-live-fidelity.sh`,
  // expecting `uptime_verdict=clean`) reads the org's uptime detectors through the authenticated Sentry organization API with
  // SENTRY_IAC_AUTH_TOKEN (Doppler soleur/prd_terraform), host and org pinned to jikigai-eu.sentry.io / jikigai-eu.
  // NO SUBSTITUTE: the live uptime detector set (and each detector's mode) has no unauthenticated read surface. Genuine.
  // 98 -> 99 on 2026-11-19 (#12585, PR #12897 SandboxNetworkAccess arm; re-derived at the merge with main, where #12844 took 98): the new
  // entry is `archive/20261118-150540-2026-11-18-fix-sandbox-network-access-canusetool-arm-plan.md`). PLACEMENT: a child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe is a Sentry events count query for op:sandbox-network-denied
  // that needs SENTRY_ISSUE_RO_TOKEN (Doppler soleur/prd). NO SUBSTITUTE: Sentry event counts have no unauthenticated read path. Genuine.
  // 99 -> 100 on 2026-11-19 (#12849, merged with main where #12897 took 99; first measured 98 -> 99 on 2026-11-18, PR #12934 serve gate soak floor + per-instance grader): measured by this test before the
  // bump (Received 99, the new entry is `2026-11-18-fix-serve-gate-soak-floor-and-per-instance-grader-plan.md`). PLACEMENT: a
  // correctly-indented child of its `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash scripts/serve-soak-evidence-last.sh`, expecting `SOLEUR_SOAK_EVIDENCE`) reads cf-lb-overlay.yml run logs through
  // `gh run list` / `gh run view --log` with the operator's GitHub repository read (gh auth). NO SUBSTITUTE: Actions run logs
  // are served only to an authenticated reader; there is no unauthenticated endpoint for them. Genuine.
  // 101 -> 102 on 2026-11-28 (#13122, PR #13124 machinery-drain actor-gate verification): the new entry is
  // `2026-11-28-chore-machinery-drain-verification-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash scripts/followthroughs/machinery-drain-actor-gate-13122.sh`) reads GitHub Actions per-step logs through
  // `gh api` with GH_TOKEN actions:read. NO SUBSTITUTE: the step-log endpoint returned HTTP 403 unauthenticated in
  // live validation, so no unauthenticated probe verifies the same property. Genuine.
  // 102 -> 103 on 2026-12-01 (#12911 billing re-read follow-through): measured by this test before the bump
  // (Received 103, the new entry is `2026-12-01-chore-sentry-billing-reread-followthrough-12911-plan.md`). PLACEMENT: a
  // correctly-indented child of its `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash scripts/followthroughs/sentry-uptime-billing-12911.sh`) reads GET /api/0/customers/jikigai-eu/ with
  // SENTRY_ACTIONS_RO_TOKEN (Sentry org:read). NO SUBSTITUTE: Sentry serves billing usage only behind an authenticated
  // org-scoped token; no unauthenticated endpoint exposes it. Genuine.
  // 103 -> 104 on 2026-12-02 (#13113, PR #13154 bastion heartbeat; merged with main where #12911's re-read took 103): the new entry is
  // `2026-11-29-feat-bastion-better-stack-heartbeat-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe (`arm-heartbeats.sh --status
  // soleur-bastion-prd`) reads one monitor through the Better Stack API with BETTERSTACK_API_TOKEN_READONLY.
  // NO SUBSTITUTE: a heartbeat's live state has no unauthenticated read. Genuine.
  // 104 -> 105 on 2026-12-02 (#12742, op=archive-stale-apps; re-derived from origin/main, where #13154 took 104): the new entry is
  // `2026-12-02-feat-inngest-archive-stale-apps-op-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe (`bash scripts/betterstack-query.sh --since 24h
  // --grep SOLEUR_INNGEST_ARCHIVE_STALE_APPS`) reads the Better Stack warehouse with BETTERSTACK_QUERY_* (Doppler
  // soleur/prd_terraform, read-only). NO SUBSTITUTE: the marker is a journald row shipped off the web host by Vector; no
  // unauthenticated read reaches it. Genuine.
  // 105 -> 106 on 2026-12-03 (#13157, merged over #12742's 105, template PR A, the bastion kernel marker): the new entry is
  // `2026-12-02-feat-bastion-host-kernel-marker-own-logs-source-plan.md` (archived under plans/archive/20261203-110740-). PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe (`host-state.sh`) reads the bastion's own
  // Logs table through the Better Stack SQL API under the Doppler prd_terraform read credentials. NO SUBSTITUTE: the
  // marker rows sit in an authenticated Logs table and no unauthenticated endpoint exposes them. Genuine.
  // 106 -> 107 on 2026-12-04 (#13364, PR #13387 cross-host workspace-tree erasure; merged with main where #13157 took 106): measured
  // by this test before the bump (Received 107, the new entry is `2026-12-02-fix-web2-followups-erasure-export-ship-guards-plan.md`). PLACEMENT: a
  // correctly-indented child of its `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash apps/web-platform/scripts/workspace-tree-erasure-status.sh`) wraps `scripts/betterstack-query.sh`, which reads the
  // Better Stack ClickHouse warehouse with BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}. NO SUBSTITUTE: per-host reconciler
  // liveness exists only as container log lines in Better Stack, and an unauthenticated endpoint would publish erasure-ledger state. Genuine.
  // 107 -> 108 on 2026-12-04 (#12867, PR #13540 bastion heartbeat grace 480; merged with main at 8301f2a57f, where #13387 took 107):
  // the new entry is `2026-12-04-infra-bastion-heartbeat-grace-480-plan.md` (archived under plans/archive/20261204-133309-). PLACEMENT: a correctly-indented child of
  // its `discoverability_test:` sub-block, value on one line. TRUTH: the probe (`arm-heartbeats.sh --status
  // soleur-bastion-prd`) reads the live grace through the Better Stack API with BETTERSTACK_API_TOKEN_READONLY.
  // NO SUBSTITUTE: a heartbeat's live grace has no unauthenticated read. Genuine.
  // 108 -> 109 on 2026-12-05 (#12867, host-edit PR B; merged with main at 5caba973cf, where #13364 took 107 and PR #13540 took 108): the new entry is
  // `2026-12-02-feat-bastion-host-edit-pr-b-hostkey-proof-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe (`arm-heartbeats.sh --status
  // soleur-bastion-prd`) reads one monitor through the Better Stack API with BETTERSTACK_API_TOKEN_READONLY.
  // NO SUBSTITUTE: a heartbeat's live state has no unauthenticated read. Genuine.
  // 109 -> 110 on 2026-12-06 (#12990/#13587, PR #13619; rebased onto main after #13428 took 109): measured by the main-health-monitor
  // dry run 47674232826 before the bump (Expected 108, received 109 at that base; the new entry is `2026-12-06-fix-health-bun-kb-semantic-parity-and-deploy-channel-names-only-check-plan.md`).
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash scripts/check-deploy-channel-absent-prd-terraform.sh`) lists the soleur/prd_terraform config's secret NAMES with a
  // Doppler read token (DOPPLER_TOKEN). NO SUBSTITUTE: a Doppler config's name set has no unauthenticated read. Genuine.
  // 110 -> 111 on 2026-12-07 (#10462/#10463/#10464, PR #13658): the new entry is
  // `2026-12-07-chore-zot-registry-arc-10205-residuals-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe (`bash scripts/followthroughs/zot-fill-rate-probe.sh`)
  // reads the SOLEUR_ZOT_DISK stream through Better Stack's authenticated query API. NO SUBSTITUTE: the store's fill
  // level is emitted only into that telemetry, which has no unauthenticated read. Genuine.
  // 111 -> 112 on 2026-12-08 (#13706, PR #13738; measured at merge base 672a4fcef4: Expected 111, Received 112): the new
  // entry is `2026-12-08-fix-live-verify-runner-ubuntu-2604-playwright-plan.md`. PLACEMENT: a correctly-indented child of
  // its `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash scripts/followthroughs/live-verify-runner-pin-13706.sh`) reads the live-verify job's harness-step log through
  // the authenticated Actions job-log endpoint with GH_TOKEN. NO SUBSTITUTE: the `RESULT:` line exists only inside that
  // log, and the job-log endpoint requires authentication even on this public repository. Genuine.
  // 112 -> 113 on 2026-12-09 (#13388/#13351, PR #13821; measured at merge base 65d3caa867: Expected 112, Received 113):
  // the new entry is `2026-12-09-feat-web2-serve-prep-orphan-sweep-reap-predispatch-audit-plan.md` (archived). PLACEMENT:
  // a correctly-indented child of its `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash scripts/followthroughs/orphan-sweep-reap-13388.sh`) queries the Better Stack ClickHouse warehouse with
  // BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} for `workspace_tree_orphan_sweep` stdout rows from `soleur-web-platform`.
  // NO SUBSTITUTE: Better Stack Logs exposes no unauthenticated read surface, and per-host orphan-sweep reap telemetry is
  // emitted only to container stdout shipped there. Genuine.
  // 113 -> 114 on 2026-12-11 (#13981, PR #13984; measured at merge base c6f86f6397: Expected 113, Received 114):
  // the new entry is `2026-12-11-fix-content-generator-open-pr-dedupe-plan.md`. PLACEMENT: a correctly-indented child
  // of its `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash scripts/betterstack-query.sh --grep SOLEUR_CRON_OPEN_PR_SKIP --since 7d`) queries the Better Stack
  // ClickHouse warehouse with BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} for WARN-level `SOLEUR_CRON_OPEN_PR_SKIP`
  // markers emitted by `cron-content-generator`. NO SUBSTITUTE: Better Stack Logs exposes no unauthenticated read
  // surface, and `SOLEUR_CRON_OPEN_PR_SKIP` markers are emitted only to container stdout shipped there. Genuine.
  // 114 -> 115 on 2026-12-11 at the origin/main merge (#12867, PR #13763 J-b/J-c jump-flip plan, first declared 2026-12-09): the new entry is
  // `2026-12-08-feat-jump-holder-flip-j-b-and-drain-j-c-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe (`bash scripts/bastion-jump-log-read.sh`)
  // reads the bastion's J-log lines through `scripts/betterstack-query.sh` with BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}.
  // NO SUBSTITUTE: the jump log lives only in the bastion's Better Stack source, which has no unauthenticated read. Genuine.
  // 115 -> 116 on 2026-12-12 (#13782, PR #14027): the new entry is
  // `2026-12-12-feat-13782-webhook-tls-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 3`)
  // queries the Better Stack ClickHouse warehouse with BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}
  // from Doppler soleur/prd_terraform for `SOLEUR_WEBHOOK_TLS_HEALTH` emitted on private-network
  // web-1 via journald -> Vector -> Better Stack Logs source 2457081. NO SUBSTITUTE: Better Stack
  // Logs exposes no unauthenticated read surface, and no public endpoint exposes host-local TLS
  // terminator liveness or cert-expiry telemetry without SSH. Genuine.
  // 116 -> 117 on 2026-12-13 (#13347, #14085, PR #14088): the new entry is
  // `2026-12-13-fix-13347-14085-git-dir-shape-overlay-plan.md`. PLACEMENT: a correctly-indented
  // child of its `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep "git-dir-shape|git-data-overlay|git_data_replication_success"`)
  // queries the Better Stack ClickHouse warehouse with BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}
  // from Doppler soleur/prd_terraform for host-git refusal, overlay, and replication telemetry
  // shipped from web-1/web-2. NO SUBSTITUTE: Better Stack Logs exposes no unauthenticated read
  // surface, and no public endpoint exposes fleet host-git/overlay/replication logs without SSH. Genuine.
  // 117 -> 118 on 2026-12-14 (#13881, PR #14184): the new entry is
  // `archive/20261214-195049-2026-12-14-perf-reduce-no-tofu-ssh-mutation-runtime-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
  // TRUTH: the probe (`bash scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh`) enforces
  // `[[ -n "${GH_TOKEN:-}" ]]` and downloads post-merge `merge_group` ci.yml `suite-timings-scripts-*`
  // artifact zips via `gh api` (actions:read + pull-requests:read). NO SUBSTITUTE: GitHub Actions
  // artifact downloads require authentication even on public repositories, and no unauthenticated local
  // surface holds post-merge `merge_group` timing artifacts. Genuine.
  // 118 -> 119 on 2026-12-14 (#13782 PR 2, merged after PR #14184 took 118): the new entry is
  // `2026-12-13-feat-13782-webhook-tls-tunnel-cutover-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the same probe as the 115 -> 116 entry
  // (`bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 3`), now proving the
  // terminator that serves deploy. after the tunnel cutover, with BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} from
  // Doppler soleur/prd_terraform. NO SUBSTITUTE: deploy.soleur.ai is CF-Access-gated and the terminator lives on
  // private-network web-1, so no unauthenticated surface reports its health. Genuine.
  // 119 -> 120 on 2026-12-15 (#14165; renumbered at rebase onto main after #13782 PR2
  // took 118 -> 119): the new entry is
  // `plans/archive/20261214-182458-2026-12-14-feat-opencode-cloud-sandbox-plan.md`.
  // PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value
  // on one line. TRUTH: the probe is a Better Stack log search for per-dispatch
  // `opencode-harness` route-decision events (BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}
  // from Doppler soleur/prd_terraform); the credential-free grep proves only the emission
  // site exists. NO SUBSTITUTE: no unauthenticated live signal proves per-run routing
  // fired. Genuine.
  // 120 -> 121 on 2026-12-17 (#14081 PR 1, PR #14307): the new entry is
  // `2026-12-17-feat-14081-webhook-peer-tls-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe queries the Better Stack
  // ClickHouse warehouse (`BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}` from Doppler
  // soleur/prd_terraform) for `SOLEUR_WEBHOOK_TLS_HEALTH` emitted on private-network web-1 and
  // web-2 (`soleur-web-platform`, `soleur-web-2`) via journald -> Vector -> Better Stack Logs
  // source 2457081. NO SUBSTITUTE: Better Stack Logs exposes no unauthenticated read surface, and
  // no public endpoint exposes host-local TLS terminator liveness on private-network web-2 without
  // SSH. Genuine.
  // 121 -> 122 on 2026-12-17 (#14081 PR 2a): the new entry is
  // `2026-12-17-feat-14081-peer-tls-pr2a-client-cutover-plan.md`. PLACEMENT: a correctly-indented
  // child of its `discoverability_test:` sub-block, value on one line. TRUTH: the probe reads
  // `SOLEUR_WEBHOOK_TLS_HEALTH` from the Better Stack warehouse (`BETTERSTACK_QUERY_{HOST,USERNAME,
  // PASSWORD}` from Doppler soleur/prd_terraform), a timer-driven row every web host emits in every
  // 30-minute window. NO SUBSTITUTE: `FANOUT: peer` is deploy-driven, so a fixed-window read of it
  // would be flaky, and Better Stack Logs exposes no unauthenticated read surface. Genuine.
  // 122 -> 123 on 2026-12-20 (#14326, PR #14442; measured by this test before the bump: Expected 122, Received 123,
  // origin/main still at 122): the new entry is `2026-12-20-feat-factory-runner-build-adr-352-plan.md`. PLACEMENT: a
  // correctly-indented child of its `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash apps/factory-orchestrator/infra/scripts/runner-observability-probe.sh`, expecting `runner_heartbeat`) reads the
  // runner's dedicated Better Stack source through the ClickHouse query API with BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}
  // from Doppler soleur/prd_terraform. NO SUBSTITUTE: the runner is zero-inbound and Access-gated by design (ADR-352
  // D2/D14), so no unauthenticated request reaches any runner-emitted signal, and Better Stack Logs exposes no
  // unauthenticated read surface. Genuine.
  // 123 -> 124 on 2026-12-21 (#12867 PR 2, after #14442 landed its own 122 -> 123): the new entry is
  // `archive/20261221-163009-2026-12-21-feat-preflight-two-connector-census-plan.md`. PLACEMENT: a correctly-indented
  // child of its `discoverability_test:` sub-block, value on one line. TRUTH: the probe runs
  // `scripts/jump-flip-preflight.sh` under Doppler soleur/prd_terraform (CF_API_TOKEN_TUNNEL_READ,
  // SENTRY_ISSUE_RO_TOKEN, Better Stack query creds) to attribute live tunnel connectors to their
  // committed holders. NO SUBSTITUTE: no unauthenticated source lists a tunnel's connections or the
  // bastion's private identity events. Genuine.
  // 124 -> 125 on 2026-12-22 (#14504 part 1; measured by this test before the bump: Expected 124, Received 125,
  // origin/main still at 124): the new entry is
  // `archive/20261222-161604-2026-12-22-feat-factory-runner-stg-heartbeat-plan.md`. PLACEMENT: a
  // correctly-indented child of its `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash apps/web-platform/infra/arm-heartbeats.sh --status soleur-factory-runner-stg`) reads the heartbeat's
  // existence and paused state from the Better Stack Uptime API with BETTERSTACK_API_TOKEN_READONLY from Doppler
  // soleur/prd_terraform. NO SUBSTITUTE: a heartbeat's state lives only in Better Stack's API, which has no
  // unauthenticated read surface. Genuine.
  // 125 -> 126 on 2026-12-22 (Ref #14081, PR #14565; measured by this test before the bump: Expected 125, Received 126,
  // origin/main still at 125): the new entry is `2026-12-22-feat-web1-freeze-admission-prerequisite-plan.md`. PLACEMENT:
  // a correctly-indented child of its `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash scripts/betterstack-query.sh --since 16m --grep agent_sessions_live= --limit 5`) queries Better Stack Logs
  // via BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} from Doppler soleur/prd_terraform. NO SUBSTITUTE: Better Stack Logs
  // exposes no unauthenticated read surface, and no public endpoint proves host-local quiet-window reporter or
  // worktree_lease_census WARN lines without SSH; a source grep proves only that emitters exist. Genuine.
  // 126 -> 127 on 2026-12-24 (Ref #14596, PR #14613; CI on the branch: Expected 126, Received 127, origin/main still at
  // 126): the new entry is `2026-12-24-fix-approval-decide-boundary-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe reads the approval markers from Better Stack Logs
  // via BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}. NO SUBSTITUTE: the markers exist only there, and Better Stack Logs
  // exposes no unauthenticated read surface. Genuine.
  // 127 -> 128 on 2026-12-24 (Ref #14081, PR #14592, Vehicle 4 management failover prerequisite; origin/main at 127): the new
  // entry is `2026-12-23-feat-web1-mgmt-failover-prerequisite-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 5`) queries Better Stack
  // Logs via BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} from Doppler soleur/prd_terraform. NO SUBSTITUTE: Better Stack
  // Logs exposes no unauthenticated read surface, and no public endpoint proves live web-1/web-2 :9443 terminator
  // health without SSH; a source grep proves only that the emitter exists. Genuine.
  // 128 -> 129 on 2026-12-25 (Ref #14696, PR #14705; origin/main at 128): the new entry is
  // `2026-12-25-fix-session-end-otp-expired-unsaved-git-data-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash scripts/betterstack-query.sh --since 24h --grep git_data_replication_success=1 ...`) queries Better Stack Logs
  // via BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} from Doppler soleur/prd_terraform. NO SUBSTITUTE: the web process's
  // save and mint log lines exist only there, and Better Stack Logs exposes no unauthenticated read surface. Genuine.
  // 129 -> 130 on 2026-12-25 (Ref #14081, PR #14684, Vehicle 5 host-key automation & containment prerequisite; origin/main at 129):
  // the new entry is `2026-12-25-feat-web1-hostkey-prerequisite-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 5`) queries Better Stack
  // Logs via BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} from Doppler soleur/prd_terraform. NO SUBSTITUTE: Better Stack
  // Logs exposes no unauthenticated read surface, and no public endpoint proves live web-1/web-2 host-local private-network
  // TLS floor rows without SSH; a source grep proves only that the emitter exists. Genuine.
  // 130 -> 131 on 2026-12-26 (Ref #14081, PR #14743, Vehicle 2 quiescence & replacement/observability prerequisite; origin/main at 130):
  // the new entry is `2026-12-26-feat-web1-quiesce-replacement-gates-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash scripts/betterstack-query.sh --since 30m --grep SOLEUR_WEBHOOK_TLS_HEALTH --limit 5`) queries Better Stack
  // Logs via BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} from Doppler soleur/prd_terraform. NO SUBSTITUTE: Better Stack
  // Logs exposes no unauthenticated read surface, and no public endpoint proves live web-1/web-2 host-local private-network
  // TLS floor rows without SSH; a source grep proves only that the emitter exists. Genuine.
  // 131 -> 132 on 2026-12-28 (Ref #13778, PR #14890, Wave 3.2 Inngest stunnel4 TLS 1.3 X25519MLKEM768; origin/main at 131):
  // the new entry is `2026-12-28-feat-inngest-stunnel-pqc-cert-rotation-plan.md`. PLACEMENT: a correctly-indented child of
  // its `discoverability_test:` sub-block, value on one line. TRUTH: the probe (`bash scripts/followthroughs/inngest-stunnel-pqc-13778.sh`)
  // queries Better Stack Logs via BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} from Doppler soleur/prd_terraform for post-replace
  // `soleur-inngest` `tls-health` (`tls_proto=TLSv1.3 tls_kex=X25519MLKEM768`) and `ci-deploy` `pqc_inngest_kex_probe` rows.
  // NO SUBSTITUTE: Better Stack Logs exposes no unauthenticated read surface, and no public endpoint exposes private-network
  // `10.0.1.40:8443` TLS KEX negotiation without SSH. Genuine.
  // 132 -> 133 on 2026-12-29 (Ref #12870, PR #14870; origin/main at 132): the new entry is
  // `2026-12-27-feat-web1-worktree-flush-and-unflushed-count-plan.md`. PLACEMENT: a correctly-indented child of its
  // `discoverability_test:` sub-block, value on one line. TRUTH: the probe
  // (`bash scripts/worktree-flush-status.sh --self-test`) reads the deploy script's log lines from Better Stack Logs via
  // BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} from Doppler soleur/prd_terraform; run with them it prints FLUSH_STATUS_OK.
  // NO SUBSTITUTE: Better Stack Logs exposes no unauthenticated read surface, and no public endpoint shows those lines.
  // Genuine.
  // The entries above are frozen history from when this was a number (last value 135). They stay because they hold the reasons for
  // the declarations. One listed plan has no entry: `feat-declarative-required-artifacts-completion-floors-plan`, whose value is the
  // placeholder `none`. A new declaring plan adds one line to the list below, with its PLACEMENT, TRUTH and NO SUBSTITUTE in a
  // comment on that line or above it.
  // The key is the plan's file name without archive stamp, date and `.md`, so archiving a plan keeps its key and new plans do not
  // all land on the last line. The list is in byte order (`LC_ALL=C sort`); two declaring plans with one key need the line twice.
  const planKey = (file: string): string =>
    basename(file, ".md").replace(/^\d{8}-\d{6}-/, "").replace(/^\d{4}-\d{2}-\d{2}-/, "");
  const BASELINE_DECLARED_PROBES: string[] = [
    "chore-adr-184-status-flip-accepted-plan",
    "chore-alert-on-deploy-rollback-bwrap-probe-plan",
    "chore-delete-scheduled-gh-pages-cert-state-sentry-monitor-plan",
    "chore-inngest-luks-first-boot-envfile-ordering-plan",
    "chore-kdeny-kernel-stream-read-grant-plan",
    "chore-machinery-drain-verification-plan",
    "chore-retire-ghcr-token-minter-and-host-credential-plumbing-plan",
    "chore-sentry-billing-reread-followthrough-12911-plan",
    "chore-trim-inngest-user-data-before-host-replace-plan",
    "chore-zot-adr096-wrapup-delivery-resolver-alert-adr190-plan",
    "chore-zot-consumer-probe-covers-inngest-bootstrap-plan",
    "chore-zot-consumer-probe-head-pinned-manifest-plan",
    "chore-zot-pin-v2-1-22-and-docker-pkg-github-deny-registry-replace-plan",
    "chore-zot-registry-arc-10205-residuals-plan",
    "ci-actions-concurrency-ceiling-plan",
    "feat-13782-webhook-tls-plan",
    "feat-13782-webhook-tls-tunnel-cutover-plan",
    "feat-14081-peer-tls-pr2a-client-cutover-plan",
    "feat-14081-webhook-peer-tls-plan",
    "feat-accept-hosted-must-ask-lane-plan",
    // Ref #13946, PR #15032. PLACEMENT: a correctly-indented child of its `discoverability_test:` block, value on one line.
    // TRUTH: the probe (`bash apps/web-platform/scripts/run-verify.sh`) connects to production with DATABASE_URL_POOLER from
    // Doppler soleur/prd and only reads. NO SUBSTITUTE: which body of the admission function is live is known only to the
    // production catalog, and no public endpoint shows it. Genuine.
    "feat-b1-list-check-before-members-plan",
    "feat-bastion-better-stack-heartbeat-plan",
    "feat-bastion-host-edit-pr-b-hostkey-proof-plan",
    "feat-bastion-host-kernel-marker-own-logs-source-plan",
    // Ref #15006, PR #15091. PLACEMENT: a correctly-indented child of its `discoverability_test:` block, value on one line.
    // TRUTH: the probe (`bash scripts/betterstack-query.sh --since 24h --grep git-data-unavailable --limit 5`) queries Better Stack
    // Logs via BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} from Doppler soleur/prd_terraform. NO SUBSTITUTE: why a session start could
    // not bring a copy up to the saved work is only in those logs, which have no unauthenticated read surface. Genuine.
    "feat-bring-existing-copy-up-to-saved-work-plan",
    // Ref #13946, PR #14987. PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
    // TRUTH: the probe (`bash scripts/betterstack-query.sh --since 24h --grep 'container_memory_probe status=' --limit 4`)
    // queries Better Stack Logs via BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} from Doppler soleur/prd_terraform. NO
    // SUBSTITUTE: the line exists only in the web hosts' journals shipped there, and no unauthenticated endpoint carries it.
    // Genuine.
    "feat-broker-host-prep-core-pattern-memory-plan",
    "feat-declarative-required-artifacts-completion-floors-plan",
    "feat-durable-action-bound-approval-requests-plan",
    "feat-factory-runner-build-adr-352-plan",
    "feat-factory-runner-stg-heartbeat-plan",
    "feat-git-data-cutover-real-modes-plan",
    "feat-git-data-flip-preconditions-overlay-classification-success-signal-plan",
    "feat-git-data-host-recurring-liveness-signal-plan",
    "feat-git-data-plaintext-volume-terraform-destroy-plan",
    "feat-git-data-pre-birth-hardening-plan",
    "feat-hosted-autonomous-ask-before-destroy-plan",
    "feat-image-cve-scan-2a-record-v2-report-only-gate-plan",
    "feat-inbox-provider-neutral-email-routing-plan",
    "feat-inngest-archive-stale-apps-op-plan",
    "feat-inngest-flip-token-split-plan",
    "feat-inngest-host-replace-window-prework-plan",
    "feat-inngest-stunnel-pqc-cert-rotation-plan",
    "feat-inngest-tls-verification-plan",
    "feat-jump-holder-flip-j-b-and-drain-j-c-plan",
    "feat-opencode-cloud-sandbox-plan",
    "feat-preflight-two-connector-census-plan",
    "feat-relay-hello-key-rotation-ghcr-push-diagnostics-plan",
    "feat-route-cron-monitor-failures-to-email-alert-plan",
    "feat-runtime-image-cve-scan-plan",
    "feat-sandbox-runtime-synthetic-and-detection-gaps-plan",
    "feat-sentry-uptime-dedupe-observability-cost-cut-plan",
    "feat-ship-terminator-journald-to-better-stack-plan",
    "feat-signed-relay-hello-pre-tls-allowlist-plan",
    "feat-standing-registry-fill-rate-alarm-plan",
    "feat-sys-denyread-isolation-deploy-gate-plan",
    "feat-upstream-devin-cloud-parity-asks-plan",
    "feat-web-host-fresh-boot-luks-path-plan",
    "feat-web-host-reboot-workflow-plan",
    "feat-web1-freeze-admission-prerequisite-plan",
    "feat-web1-hostkey-prerequisite-plan",
    "feat-web1-mgmt-failover-prerequisite-plan",
    "feat-web1-quiesce-replacement-gates-plan",
    "feat-web1-worktree-flush-and-unflushed-count-plan",
    "feat-web2-luks-rebirth-workflow-plan",
    "feat-web2-pool-spread-ga-lb-plan",
    "feat-web2-serve-prep-orphan-sweep-reap-predispatch-audit-plan",
    "feat-wikiskill-pattern-layer-proposer-index-ledger-reader-plan",
    "feat-wikiskill-pattern-wiki-phase-1-plan",
    "feat-wikiskill-phase-2-gated-new-skill-creation-plan",
    "feat-workspace-egress-audit-log-plan",
    "fix-13347-14085-git-dir-shape-overlay-plan",
    "fix-7761-flip-rollout-probe-post-cutover-answer-key-plan",
    "fix-agent-sandbox-proc-mask-systempaths-plan",
    "fix-anthropic-spend-cron-524-double-run-plan",
    "fix-approval-decide-boundary-plan",
    "fix-betterstack-roundtrip-credfwd-lefthook-plan",
    "fix-bwrap-probe-self-report-plan",
    "fix-byok-cap-breach-audit-ledger-plan",
    "fix-canary-diag-kernel-denial-and-proc-mask-rows-plan",
    "fix-canary-sandbox-failure-self-diagnosis-plan",
    // Ref #12668, PR #14988. PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
    // TRUTH: the probe (`bash scripts/followthroughs/readonly-shell-token-12668.sh --self-test`) reads the Sentry events of the
    // shell's token with SENTRY_ACTIONS_RO_TOKEN; run with SENTRY_ISSUE_RO_TOKEN from Doppler soleur/prd bound to that name, it
    // prints READONLY_TOKEN_STATUS_OK. NO SUBSTITUTE: the refusal and mint events exist only in Sentry, which has no
    // unauthenticated read surface. Genuine.
    "fix-cc-sandbox-read-only-github-token-plan",
    "fix-compound-promote-diff-underivable-apply-plan",
    "fix-compound-promote-diff-underivable-enum-split-plan",
    "fix-compound-promote-proposer-refusal-line-cap-and-skill-guard-plan",
    "fix-content-generator-open-pr-dedupe-plan",
    "fix-create-arm-reserve-week-cap-slot-plan",
    "fix-cron-anthropic-first-text-block-plan",
    "fix-deploy-bwrap-probe-sigkill-canary-rollback-plan",
    "fix-egress-gw-probe-silent-invert-metric-plan",
    "fix-egress-gw-tcp-open-bounded-retry-plan",
    "fix-gated-tier-allowedtools-bypass-plan",
    "fix-git-data-plaintext-dirty-journal-dm-snapshot-plan",
    "fix-health-bun-kb-semantic-parity-and-deploy-channel-names-only-check-plan",
    "fix-hosted-agent-bash-apply-seccomp-userns-eperm-plan",
    "fix-inngest-bootstrap-pull-retrying-unit-plan",
    "fix-inngest-canary-inspect-duplicate-env-plan",
    "fix-inngest-host-not-serving-and-latch-gate-blindness-plan",
    "fix-inngest-private-nic-boot-race-plan",
    "fix-inngest-probe-schema-8-mount-devid-plan",
    "fix-inngest-selfgate-name-failing-phase-plan",
    "fix-inngest-zot-primary-bootstrap-pull-plan",
    "fix-lb-health-alert-new-health-plan",
    "fix-leader-loop-prompt-caching-plan",
    "fix-live-verify-runner-ubuntu-2604-playwright-plan",
    "fix-luks-deadman-host-canary-disarm-and-snapshot-411798619-release-plan",
    "fix-luks-monitor-host-timer-never-installed-plan",
    "fix-messages-update-policy-and-harness-hygiene-plan",
    "fix-mu1-ac2-dev-scheduled-github-app-credential-plan",
    "fix-registry-heartbeat-phase-b-delivery-field-plan",
    "fix-registry-phase2-batch-htpasswd-stdin-clientip-alert-plan",
    "fix-registry-zot-log-shipping-plan",
    "fix-rehearsal-skip-persistence-probe-marker-plan",
    "fix-release-cache-cap-and-skip-monitor-plan",
    "fix-sandbox-incident-followups-plan",
    "fix-sandbox-network-access-canusetool-arm-plan",
    "fix-sandbox-shim-procfs-under-masked-proc-plan",
    "fix-sentry-auth-alert-empty-filter-recurrence-guard-plan",
    "fix-serve-gate-soak-floor-and-per-instance-grader-plan",
    "fix-session-end-otp-expired-unsaved-git-data-plan",
    // Ref #15060, PR #15119. PLACEMENT: a correctly-indented child of its `discoverability_test:` sub-block, value on one line.
    // TRUTH: the probe (`bash scripts/followthroughs/git-data-refused-saves-recovered-15060.sh`) reads the Better Stack Logs
    // warehouse with BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}. NO SUBSTITUTE: the saves run on private hosts and only their
    // log rows show a refusal or a recovery; no public endpoint does. Genuine.
    "fix-store-save-refused-after-merging-older-branch-plan",
    "fix-t5-checksum-never-evaluated-plan",
    "fix-web-host-fresh-boot-zot-primary-plan",
    "fix-web-platform-infra-drift-8754-plan",
    "fix-web2-followups-erasure-export-ship-guards-plan",
    "fix-web2-luks-evidence-immutability-not-reboot-plan",
    "fix-web2-rebirth-emptiness-gate-field-paths-plan",
    "fix-zot-log-channel-span-grading-plan",
    "fix-zot-mirror-large-layer-upload-timeout-plan",
    "fix-zot-probe-self-diagnosis-plan",
    "fix-zot-shipper-cap-exempt-patchblobupload-func-plan",
    "infra-bastion-heartbeat-grace-480-plan",
    "infra-deny-ghcr-on-web-hosts-plan",
    "infra-inngest-volume-recut-luks-plan",
    "ops-separate-ci-eval-anthropic-key-credit-alert-plan",
    "perf-reduce-no-tofu-ssh-mutation-runtime-plan",
    "security-evict-runtime-app-key-from-prd-reachability-plan",
    "security-rotate-ghcr-minter-write-doppler-token-plan",
    "security-rotate-web-probes-read-doppler-token-plan",
  ];

  test("G1 the plans declaring credentials_required are exactly the listed ones", () => {
    const plansDir = join(import.meta.dir, "..", "..", "..", "knowledge-base", "project", "plans");
    // RECURSIVE. `readdirSync` alone is non-recursive, and per-feature
    // subdirectories are an established shape in this tree
    // (`plans/feat-one-shot-reconcile-no-workspace-match/`, plus `archive/`),
    // so a flat walk left the drift control with a live blind spot: a declaring
    // plan one directory down was simply invisible to the baseline.
    const walk = (dir: string): string[] =>
      readdirSync(dir, { withFileTypes: true }).flatMap((e) =>
        e.isDirectory()
          ? walk(join(dir, e.name))
          : e.name.endsWith(".md")
            ? [join(dir, e.name)]
            : [],
      );
    const declaring = walk(plansDir).filter((f) => {
      const body = readFileSync(f, { encoding: "utf8" });
      const block = extractObservabilityBlock(body);
      return block !== "" && parseCredentialsRequired(block) !== "";
    });
    const keys = declaring.map(planKey).sort();
    expect(
      keys,
      "the plans that declare credentials_required are not the ones in BASELINE_DECLARED_PROBES. In the diff below, + is a plan that declares and is not listed (or a second plan with a listed key), - is a line whose plan no longer declares: delete that line. The same key under + and - means the list is not in byte order (LC_ALL=C sort). For a + FIRST confirm the declaration is intentional: a leftover template comment or a stray line outside the discoverability_test sub-block must be DELETED, not listed. Only if the declaration is genuine add its line, with a PLACEMENT / TRUTH / NO SUBSTITUTE comment: that line is the reviewable diff the waiver's drift control depends on.",
    ).toEqual(BASELINE_DECLARED_PROBES);
  });
});

// #7453 — behavioural row for the Pattern-C migration (ADR-179 A18). Runs the SHIPPED Form A
// block with the plugin root UNSET, from a scratch repo whose own
// `plugins/soleur/skills/preflight/scripts/parse-form-a.awk` is a decoy that writes a ledger.
// The shipped block must fail closed and never execute the decoy. The twin runs the
// PRE-migration git-root form of the same block and MUST execute the decoy — that proves the
// decoy can run, so an empty ledger above means something.
describe("Check 10 Form A block — unset plugin root never executes the checked-out copy (#7453)", () => {
  const { gitFixtureEnv } = require("./lib/git-fixture-env") as typeof import("./lib/git-fixture-env");

  const skillText = readFileSync(SKILL_PATH, { encoding: "utf8" });
  const lines = skillText.split("\n");
  // Shared module-scope slicer (also executed by the #8102 chain rows).
  const { from, to, block } = formAAwkSlice(lines);
  const PRE_MIGRATION =
    'FORM_A_AWK="$(git rev-parse --show-toplevel)/plugins/soleur/skills/preflight/scripts/parse-form-a.awk"';

  function runBlock(src: string): { rc: number; out: string; ledger: string } {
    const dir = mkdtempSync(join(tmpdir(), "form-a-decoy-"));
    const env = gitFixtureEnv(dir);
    delete env.CLAUDE_PLUGIN_ROOT;
    delete env.GROK_PLUGIN_ROOT;
    Bun.spawnSync(["git", "init", "-q", dir], { env, stdout: "pipe", stderr: "pipe" });
    const ledger = join(dir, "decoy-ledger");
    writeFileSync(ledger, "");
    const decoyDir = join(dir, "plugins", "soleur", "skills", "preflight", "scripts");
    mkdirSync(decoyDir, { recursive: true });
    writeFileSync(join(decoyDir, "parse-form-a.awk"), `BEGIN { print "decoy-ran" > "${ledger}"; exit 0 }\n`);
    writeFileSync(join(dir, "preflight-observability.txt"), "");
    const script = `set -uo pipefail\nPREFLIGHT_TMP="${dir}"\n${src}\necho "BLOCK_DONE"\n`;
    const p = Bun.spawnSync({ cmd: ["bash", "-c", script], cwd: dir, env, stdout: "pipe", stderr: "pipe" });
    return {
      rc: p.exitCode ?? -1,
      out: p.stdout.toString() + p.stderr.toString(),
      ledger: existsSync(ledger) ? readFileSync(ledger, "utf8") : "<missing>",
    };
  }

  test("the extracted block is the real one (non-empty, carries the fail-closed test)", () => {
    expect(from).toBeGreaterThan(-1);
    expect(to).toBeGreaterThan(from);
    expect(block).toContain('test -r "$FORM_A_AWK"');
    expect(block).toContain(FORM_A_INVOCATION);
  });

  // Measured: Check 10 runs under `set -uo pipefail`, so an unset token aborts the block at
  // its FIRST line (`CLAUDE_PLUGIN_ROOT: unbound variable`, rc 127) — before the `test -r`
  // guard is reached. Both are fail-closed; the row pins the one that actually happens.
  test("shipped block, root unset: aborts before any parser runs, decoy ledger stays empty", () => {
    const r = runBlock(block);
    expect(r.rc).not.toBe(0);
    expect(r.out).toContain("CLAUDE_PLUGIN_ROOT: unbound variable");
    expect(r.out).not.toContain("BLOCK_DONE");
    expect(r.ledger).toBe("");
  });

  test("shipped block, root set but empty: the test -r guard fails closed at /skills/", () => {
    const r = runBlock(`CLAUDE_PLUGIN_ROOT=""\n${block}`);
    expect(r.rc).toBe(1);
    expect(r.out).toContain("FAIL: Check 10 parser missing at /skills/");
    expect(r.out).toContain("plugin root unresolved?");
    expect(r.ledger).toBe("");
  });

  test("twin control: the pre-migration git-root block DOES execute the decoy", () => {
    const pre = block.replace(lines[from], PRE_MIGRATION);
    expect(pre).not.toBe(block);
    const r = runBlock(pre);
    expect(r.ledger).toContain("decoy-ran");
  });
});

// ---------------------------------------------------------------------------
// #8102 / #7548 — quoted inline scalars decode ONCE, in the parser, and the
// string the real SKILL.md chain leaves in $CMD is the decoded one.
//
// Q  — both surfaces (awk runtime, TS mirror) emit the YAML value, per case.
// E  — the EXECUTED string: the real Step 10.4 fenced bash, extracted and run.
//      The parity harness used to compare only the gate verdict, which is how
//      the #8149 strip shipped with its escapes undecoded (#7548).
// Twins — permanent controls proving E can go red on the two failure modes it
//      exists for: a Form B fall-through and a double decode.
// ---------------------------------------------------------------------------
describe("#8102 quoted inline scalars", () => {
  test("Q-ids the fixture sections are exactly the expected cases and the deviation keys are pinned", () => {
    const ids = QUOTED_CASES.map((c) => c.id);
    expect(new Set(ids)).toEqual(new Set(EXPECTED_QUOTED_IDS));
    expect(ids.length, "no duplicated case section").toBe(EXPECTED_QUOTED_IDS.length);
    expect(Object.keys(DEVIATIONS).sort()).toEqual([
      "DQ-TAB-KEPT",
      "DQ-TAIL-TEXT",
      "NEG-EMPTY",
      "NEG-HASH-NOSPACE",
      "NEG-LF",
      "NEG-MISMATCH",
      "NEG-UNTERMINATED",
      "SQ-EMPTY",
    ]);
  });

  for (const { id, section } of QUOTED_CASES) {
    test(`Q ${id} awk and TS emit the YAML value`, () => {
      const want = expectedQuoted(id, section);
      expect(runAwk(section), `${id} awk runtime; ${ORACLE_NOTE}`).toBe(want);
      expect(parseCommand(section), `${id} TS mirror; ${ORACLE_NOTE}`).toBe(want);
    });
  }

  for (const { id, section } of QUOTED_CASES) {
    test(`E ${id} the Step 10.4 chain leaves the decoded command`, () => {
      const r = runChain(section);
      expect(r.rc, `${id} chain rc (stderr: ${r.stderr})`).toBe(0);
      expect(r.stderr, `${id} the chain must run to its end`).toBe("CHAIN_DONE");
      expect(r.cmd, `${id} executed string vs the contract value`).toBe(
        normalizeCommand(expectedQuoted(id, section)),
      );
      expect(r.cmd, `${id} executed string vs the TS mirror`).toBe(normalizeCommand(parseCommand(section)));
    });
  }

  test("E-fence an empty quoted command never falls through to the Form B fence", () => {
    const block = extractObservabilityBlock(fx(FIXTURE_12));
    expect(block, "the fixture carries the fence the row guards against").toContain("printf LAUNDERED");
    const r = runChain(block);
    expect(r.rc).toBe(0);
    expect(r.stderr).toBe("CHAIN_DONE");
    expect(r.cmd).toBe('""');
    expect(r.cmd).not.toContain("LAUNDERED");
    expect(r.cmd).toBe(normalizeCommand(parseCommand(block)));
    // The literal pair then fails the verb gate as empty, on the mirror as at runtime.
    expect(rejectReason(r.cmd) ?? "").toMatch(/empty after normalization/);
  });

  test("E-fence-SQ an empty single-quoted command never falls through to the Form B fence", () => {
    const block = extractObservabilityBlock(fx(FIXTURE_13));
    expect(block, "the fixture carries the fence the row guards against").toContain("printf LAUNDERED");
    expect(rawCommandValue(block), "the fixture's command is the single-quoted empty pair").toBe("''");
    const r = runChain(block);
    expect(r.rc).toBe(0);
    expect(r.stderr).toBe("CHAIN_DONE");
    expect(r.cmd).toBe("''");
    expect(r.cmd).not.toContain("LAUNDERED");
    expect(r.cmd).toBe(normalizeCommand(parseCommand(block)));
    expect(rejectReason(r.cmd) ?? "").toMatch(/empty after normalization/);
  });

  test("E-formB a single-line quoted Form B fence reaches CMD verbatim, quotes included", () => {
    // Form B is prose plus a fence, not YAML: nothing decodes it. The #8149 strip
    // used to remove this pair; #8102 deleted it, so the quotes now reach the gate
    // and the exec. The control proves the row can tell the two worlds apart.
    const block = extractObservabilityBlock(fx(FIXTURE_14));
    expect(block, "Form B only: no command: key").not.toMatch(/^[ \t]*command:/m);
    const r = runChain(block);
    expect(r.rc).toBe(0);
    expect(r.stderr).toBe("CHAIN_DONE");
    expect(r.cmd).toBe('"printf 200"');
    expect(r.cmd).toBe(normalizeCommand(parseCommand(block)));
    const old = runChain(block, { editNormalize: (n) => `${n}\n${OLD_8149_STRIP}` });
    expect(old.cmd, "control: the deleted #8149 strip would have removed the pair").toBe("printf 200");
  });

  test("CRLF awk-only a quoted inline value ending in CR still decodes (the TS mirror never sees the CR)", () => {
    // parseCommand splits on /\r?\n/, so only the awk and the chain can exercise the
    // `\r` in the trailing class. Asserted on both awk-backed surfaces.
    const crlf = ["discoverability_test:", `  command: "printf '%s' \\"a\\""`, '  expected_output: "a"', ""].join("\r\n");
    expect(crlf, "the command line really ends in CR LF").toContain('\\""\r\n');
    expect(runAwk(crlf)).toBe(`printf '%s' "a"`);
    const r = runChain(crlf);
    expect(r.stderr).toBe("CHAIN_DONE");
    expect(r.cmd).toBe(`printf '%s' "a"`);
  });

  test("TRAIL-WS the fixture's raw command line still ends in whitespace", () => {
    // An editor or formatter that strips trailing whitespace would silently turn
    // TRAIL-WS into a duplicate of a plain decode row.
    const t = QUOTED_CASES.find((c) => c.id === "TRAIL-WS");
    expect(t, "TRAIL-WS section present").toBeDefined();
    expect(rawCommandValue(t!.section)).toMatch(/"[ \t]+$/);
  });

  test("Locale the Step 10.4 parse is C-locale pinned, so a UTF-8 caller gets the same bytes", () => {
    // Under a UTF-8 gawk, [[:space:]] matches U+2028, so the key-prefix strip ate it
    // and the quote decode then fired; under C it is three non-space bytes and the
    // value is kept verbatim. The runtime pins LC_ALL=C so the parse cannot vary by
    // operator host. A byte-oriented awk (mawk) agrees in every locale, so on such a
    // host this row cannot go red; it is the gawk hosts it protects.
    const section = obs("discoverability_test:", '  command: \u2028"printf a"', '  expected_output: "a"');
    const c = runChain(section, { editNormalize: () => "", env: { LC_ALL: "C" } });
    const u = runChain(section, { editNormalize: () => "", env: { LC_ALL: "C.UTF-8" } });
    expect(c.stderr).toBe("CHAIN_DONE");
    expect(u.stderr).toBe("CHAIN_DONE");
    expect(c.cmd).toBe('\u2028"printf a"');
    expect(u.cmd, "a UTF-8 caller must not change the parse").toBe(c.cmd);
    expect(runAwk(section), "the harness measures the same C-locale parse").toBe(c.cmd);
  });

  test("E twin i a length-2 decoder twin DOES launder the fence, so E-fence can go red", () => {
    const block = extractObservabilityBlock(fx(FIXTURE_12));
    const root = mkdtempSync(join(tmpdir(), "check10-twin-root-"));
    try {
      const scripts = join(root, "skills", "preflight", "scripts");
      mkdirSync(scripts, { recursive: true });
      const real = readFileSync(AWK_PATH, "utf8");
      const twin = real.replace("if (cq < 3) return v", "if (cq < 2) return v");
      expect(twin !== real, "the twin edit must land on the real minimum-length guard").toBe(true);
      writeFileSync(join(scripts, "parse-form-a.awk"), twin);
      const r = runChain(block, { pluginRoot: root });
      expect(r.rc).toBe(0);
      expect(r.stderr).toBe("CHAIN_DONE");
      expect(r.cmd).toContain("LAUNDERED");
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("E twin ii re-adding the 8149 strip double-decodes NEST, so E NEST can go red", () => {
    const nest = QUOTED_CASES.find((c) => c.id === "NEST");
    expect(nest, "NEST section present").toBeDefined();
    const r = runChain(nest!.section, { editNormalize: (n) => `${n}\n${OLD_8149_STRIP}` });
    expect(r.rc).toBe(0);
    expect(r.stderr).toBe("CHAIN_DONE");
    expect(r.cmd).toBe("printf 200");
    expect(r.cmd).not.toBe(normalizeCommand(expectedQuoted("NEST", nest!.section)));
  });

  test("Scope parseExpected decodes nothing, the DQ2 expected value keeps both backslashes", () => {
    const dq2 = QUOTED_CASES.find((c) => c.id === "DQ2");
    expect(dq2, "DQ2 section present").toBeDefined();
    expect(parseExpected(dq2!.section)).toBe(String.raw`a\\b+`);
  });
});

// ---------------------------------------------------------------------------
// Step 10.4 hardening executed from SKILL.md itself (#8102 review): the ssh reject
// and the credentials_required read. Each row runs the REAL fence (sliced around
// its unique anchor) and the TS mirror, and asserts they agree.
// ---------------------------------------------------------------------------

/** The body of the ``` fence that contains the unique anchor line. Call inside a test. */
function fenceAround(lines: string[], pred: (l: string) => boolean, label: string): string {
  const idx = uniqueIndex(lines, pred, label);
  let open = -1;
  for (let i = idx - 1; i >= 0; i--) {
    if (lines[i].startsWith("```")) {
      open = i;
      break;
    }
  }
  const close = lines.findIndex((l, i) => i > idx && l.startsWith("```"));
  expect(lines[open], `${label}: the anchor sits inside a bash fence`).toBe("```bash");
  expect(close, `${label}: the fence closes`).toBeGreaterThan(idx);
  return lines.slice(open + 1, close).join("\n");
}

function runBash(script: string, env: Record<string, string> = {}, cwd?: string): { rc: number; out: string } {
  const p = Bun.spawnSync({ cmd: ["bash", "-c", script], cwd, env: gitCleanEnv(env), stdout: "pipe", stderr: "pipe" });
  return { rc: p.exitCode ?? -1, out: p.stdout.toString() + p.stderr.toString() };
}

const neverRun: Executor = async () => {
  throw new Error("the executor must not be reached");
};

describe("Check 10 Step 10.4 hardening — ssh reject and credentials_required, runtime vs mirror", () => {
  const skillLines = readFileSync(SKILL_PATH, "utf8").split("\n");

  // Bash resolves `\ssh`, `'s''sh'` and `"ssh"` to the same binary, so the reject
  // must match on a DEQUOTED COPY, as probe-verb-gate.sh does for the verb.
  const SSH_SPELLINGS = [String.raw`bash -c \ssh h`, `bash -c 's''sh' h`, `'bash -c "ssh h"'`];

  test("SSH the runtime reject and the mirror both refuse quoted and escaped ssh spellings", async () => {
    const fence = fenceAround(skillLines, (l) => /^if \[\[ "\$CMD\w*" =~ \(\^\|\[\[:space:\]\]\|\/\)ssh/.test(l), "ssh reject");
    for (const cmd of SSH_SPELLINGS) {
      const r = runBash(`set -uo pipefail\n${fence}\nprintf SSH_PASSED`, { CMD: cmd });
      expect(r.rc, `${cmd}: runtime rc (${r.out})`).toBe(1);
      expect(r.out, `${cmd}: runtime reason`).toContain("contains ssh");
      expect(rejectReason(cmd) ?? "", `${cmd}: mirror rejectReason`).toMatch(/contains ssh/);
      const planBody = obs("## Observability", "", "discoverability_test:", `  command: ${cmd}`, '  expected_output: "ok"');
      const c = await classifyDiscoverabilityResult({ planPath: "p.md", planBody, prBody: "", runner: neverRun });
      expect(c.result, `${cmd}: mirror classification`).toBe("FAIL");
      expect(c.reason ?? "", `${cmd}: mirror reason`).toMatch(/contains ssh/);
    }
    // Control: a token that only STARTS with ssh is not the ssh binary.
    const ok = runBash(`set -uo pipefail\n${fence}\nprintf SSH_PASSED`, { CMD: "printf 'ssh-keys'" });
    expect(ok.rc, ok.out).toBe(0);
    expect(ok.out).toBe("SSH_PASSED");
    expect(rejectReason("printf 'ssh-keys'")).toBeNull();
  });

  // [value as written after `credentials_required:`, verdict, the scope Check 10 reads]
  const CREDS_ROWS: [string, "FAIL" | "SKIP-DECLARED", string][] = [
    [`"TODO" # fill later`, "FAIL", "TODO"],
    [`TODO   # fill later`, "FAIL", "TODO"],
    [`'placeholder' # later`, "FAIL", "placeholder"],
    [`"prd read token #3" # why`, "SKIP-DECLARED", "prd read token #3"],
    [`prd read token # why`, "SKIP-DECLARED", "prd read token"],
  ];

  test("CREDS a YAML trailing comment is dropped before the placeholder test, on the runtime and the mirror", async () => {
    const fence = fenceAround(skillLines, (l) => l.startsWith("CREDS_REQ=$(awk '"), "CREDS_REQ read");
    for (const [value, verdict, scope] of CREDS_ROWS) {
      const section = obs(
        "discoverability_test:",
        "  command: doppler run -- curl https://x.example/",
        `  credentials_required: ${value}`,
        '  expected_output: "200"',
      );
      const dir = mkdtempSync(join(tmpdir(), "check10-creds-"));
      let r: { rc: number; out: string };
      try {
        writeFileSync(join(dir, "preflight-observability.txt"), section);
        r = runBash(`set -uo pipefail\nPREFLIGHT_TMP='${dir}'\n${fence}\nprintf CREDS_ABSENT`, {}, dir);
      } finally {
        rmSync(dir, { recursive: true, force: true });
      }
      expect(parseCredentialsRequired(section), `${value}: mirror scope`).toBe(scope);
      const c = await classifyDiscoverabilityResult({
        planPath: "p.md",
        planBody: obs("## Observability", "", section),
        prBody: "",
        runner: neverRun,
      });
      expect(c.result, `${value}: mirror verdict`).toBe(verdict);
      if (verdict === "FAIL") {
        expect(r.rc, `${value}: runtime rc (${r.out})`).toBe(1);
        expect(r.out, `${value}: runtime verdict`).toContain(`is a placeholder ("${scope}")`);
        expect(c.reason ?? "").toContain(`is a placeholder ("${scope}")`);
      } else {
        expect(r.rc, `${value}: runtime rc (${r.out})`).toBe(0);
        expect(r.out, `${value}: runtime scope`).toContain(`credentials_required — ${scope}. Check 10`);
        expect(c.reason ?? "").toContain(`credentials_required — ${scope}. Check 10`);
      }
    }
  });
});
