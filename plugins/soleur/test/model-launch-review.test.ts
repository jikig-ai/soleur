import { describe, test, expect } from "bun:test";
import {
  existsSync,
  readFileSync,
  mkdtempSync,
  writeFileSync,
  mkdirSync,
  rmSync,
} from "node:fs";
import { resolve, join } from "node:path";
import { tmpdir } from "node:os";
import { spawnSync } from "node:child_process";

import {
  MIN_AUTOFIX_PAIRS,
  assertPairFloors,
  parseAutofixPairs as parseAutofixPairsFrom,
  parseHeld,
} from "./lib/autofix-pairs";

const REPO_ROOT = resolve(import.meta.dir, "../../..");
const SKILL_DIR = resolve(REPO_ROOT, "plugins/soleur/skills/model-launch-review");
const SKILL_MD = resolve(SKILL_DIR, "SKILL.md");
const AUDIT_SH = resolve(SKILL_DIR, "scripts/audit-models.sh");

// Current model landscape (2026-12). The auditor flags anything NOT in this set
// that lives in a config-class path. Source of truth: claude-api skill table +
// https://platform.claude.com/docs/en/about-claude/models/overview.md.
// `claude-fable-5` moved OUT of this set at the Fable 5.1 launch and
// `claude-fable-5-1` at the Fable 5.2 launch (2026-11-09),
// `claude-opus-5` at the Opus 5.5 launch (2026-09-22), and `claude-sonnet-5`
// at the Sonnet 5.5 launch (2026-09-28), and both 5.5 ids at the 5.6 launch
// (#14551) — all are now source ids (still served, but superseded in-tier by
// `claude-fable-5-2` / `claude-opus-5-6` / `claude-sonnet-5-6`).
const CURRENT_IDS = [
  "claude-opus-5-6",
  "claude-sonnet-5-6",
  "claude-haiku-5-5",
  "claude-fable-5-2",
];

/** AUTOFIX_PAIRS read out of the script so tests are driven BY the table
 * rather than restating a hand-picked member of it. The parse rules live in
 * the shared ./lib/autofix-pairs.ts, which the web-platform bundle-id guard
 * (claude-cli-pin-knows-models.test.ts) imports too: one reading of the table. */
function parseAutofixPairs(): Array<[string, string]> {
  return parseAutofixPairsFrom(readFileSync(AUDIT_SH, "utf8")).map(
    ([from, to]) => [from, to] as [string, string],
  );
}

function run(args: string[], root: string) {
  return spawnSync("bash", [AUDIT_SH, "--root", root, ...args], {
    encoding: "utf8",
  });
}

// #12651: `audit-models.sh` forks bash/grep/sed pipelines and can inflate
// 40x-60x under CI contention (123ms -> 5007ms on `main-health-monitor`).
// Pass on every `test(...)` that spawns `audit-models.sh` (`run()` /
// `spawnSync()`; `#4096` shape in `skill-security-scan.test.ts`); pure
// in-process tests keep Bun's 5s default.
const SPAWN_TEST_TIMEOUT_MS = 30_000;

// `EVERY declared pair` writes one fixture per `AUTOFIX_PAIRS` entry and
// runs `--fix` (O(P^2) `sed -i -E` forks: ~510ms at P=11 -> ~21s-31s at
// 40x-60x contention). If uncontended runtime passes ~1s, batch `sed -e`
// in `audit-models.sh` rather than raising this further.
const ALL_PAIRS_FIX_TIMEOUT_MS = 60_000;

/** Build a synthesized mini-repo: one stale config file, one stale test
 * fixture, one stale archive note. Only the config file is an auto-fix target. */
function makeFixtureRoot(staleId = "claude-opus-4-7"): string {
  const root = mkdtempSync(join(tmpdir(), "mlr-fixture-"));
  // config class — auto-fixable
  mkdirSync(join(root, "apps/web-platform/server/inngest/functions"), {
    recursive: true,
  });
  writeFileSync(
    join(root, "apps/web-platform/server/inngest/functions/cron-fake-audit.ts"),
    `export const ANTHROPIC_MODEL = "${staleId}";\n`,
  );
  // test class — must be EXCLUDED
  mkdirSync(join(root, "apps/web-platform/test"), { recursive: true });
  writeFileSync(
    join(root, "apps/web-platform/test/fake.test.ts"),
    `const m = "${staleId}"; // fixture asserts the id\n`,
  );
  // archive class — must be EXCLUDED
  mkdirSync(join(root, "knowledge-base/project/plans/archive"), {
    recursive: true,
  });
  writeFileSync(
    join(root, "knowledge-base/project/plans/archive/old-plan.md"),
    `historical: used ${staleId}\n`,
  );
  return root;
}

describe("model-launch-review skill scaffold (AC9)", () => {
  test("SKILL.md exists with name + third-person description", () => {
    expect(existsSync(SKILL_MD)).toBe(true);
    const md = readFileSync(SKILL_MD, "utf8");
    expect(md).toMatch(/^name:\s*model-launch-review\s*$/m);
    expect(md).toMatch(/^description:\s*"This skill should be used when/m);
  });

  test("description is within the 1024-char SKILL limit", () => {
    const md = readFileSync(SKILL_MD, "utf8");
    const m = md.match(/^description:\s*"([^"]*)"/m);
    expect(m).not.toBeNull();
    expect(m![1].length).toBeLessThanOrEqual(1024);
  });

  test("audit-models.sh exists and is executable", () => {
    expect(existsSync(AUDIT_SH)).toBe(true);
  });

  test("SKILL.md inlines the checklist and the operator-gh-auth precondition", () => {
    const md = readFileSync(SKILL_MD, "utf8");
    expect(md.toLowerCase()).toContain("checklist");
    // auto-fix-vs-flag matrix must be present (model-ID auto-fix; others flag)
    expect(md.toLowerCase()).toMatch(/auto-?fix/);
    expect(md.toLowerCase()).toMatch(/flag-only/);
    // operator gh auth precondition (CI-gated PR property)
    expect(md.toLowerCase()).toMatch(/operator|gh auth|interactive/);
  });
});

describe("model-launch-review audit classification (AC1, AC2)", () => {
  test("reports a stale config model ID as auto-fixable", () => {
    const root = makeFixtureRoot();
    const r = run([], root);
    expect(r.stdout).toContain("claude-opus-4-7");
    expect(r.stdout).toContain(
      "apps/web-platform/server/inngest/functions/cron-fake-audit.ts",
    );
    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("excludes test fixtures and archive paths from auto-fix targets", () => {
    const root = makeFixtureRoot();
    const r = run([], root);
    // The fixture + archive files carry the same id but must NOT be auto-fix targets
    expect(r.stdout).not.toContain("apps/web-platform/test/fake.test.ts");
    expect(r.stdout).not.toContain(
      "knowledge-base/project/plans/archive/old-plan.md",
    );
    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);
});

describe("model-launch-review no-silent-green (AC3)", () => {
  test("all-clear run still enumerates every check", () => {
    const root = mkdtempSync(join(tmpdir(), "mlr-clean-"));
    mkdirSync(join(root, "apps/web-platform/server"), { recursive: true });
    writeFileSync(
      join(root, "apps/web-platform/server/ok.ts"),
      `const m = "${CURRENT_IDS[0]}";\n`,
    );
    const r = run([], root);
    // Every check group must be named even when clean
    expect(r.stdout.toLowerCase()).toContain("model-id");
    expect(r.stdout.toLowerCase()).toContain("pin");
    expect(r.stdout.toLowerCase()).toContain("pricing");
    expect(r.stdout.toLowerCase()).toContain("tier-map");
    // ...and it must actually REPORT clean. The four headings above print
    // unconditionally, so asserting only their presence passes identically on
    // a DIRTY root — this test's name was a claim its assertions did not back.
    // This line is what makes CURRENT_IDS[0] load-bearing.
    expect(r.stdout).toContain("none — config model IDs are current.");
    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);
});

describe("model-launch-review --detect mode (AC11 cron signal)", () => {
  test("exits non-zero with drift, zero when clean", () => {
    const dirty = makeFixtureRoot();
    const rDirty = run(["--detect"], dirty);
    expect(rDirty.status).toBe(10); // contract: exit 10 = drift (rule-audit.yml depends on it)
    rmSync(dirty, { recursive: true, force: true });

    const clean = mkdtempSync(join(tmpdir(), "mlr-clean2-"));
    mkdirSync(join(clean, "apps/web-platform/server"), { recursive: true });
    writeFileSync(
      join(clean, "apps/web-platform/server/ok.ts"),
      `const m = "${CURRENT_IDS[1]}";\n`,
    );
    const rClean = run(["--detect"], clean);
    expect(rClean.status).toBe(0);
    rmSync(clean, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);
});

describe("model-launch-review auto-fix safety (AC5, AC6)", () => {
  test("--fix swaps stale config IDs but never touches test/archive", () => {
    const root = makeFixtureRoot();
    const r = run(["--fix"], root);
    expect(r.status).toBe(0);
    const config = readFileSync(
      join(root, "apps/web-platform/server/inngest/functions/cron-fake-audit.ts"),
      "utf8",
    );
    // Quoted, so a longer id cannot pass by prefix.
    expect(config).toContain('"claude-opus-5-6"');
    expect(config).not.toContain("claude-opus-4-7");
    // excluded classes untouched
    const fixture = readFileSync(
      join(root, "apps/web-platform/test/fake.test.ts"),
      "utf8",
    );
    expect(fixture).toContain("claude-opus-4-7");
    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("--fix aborts when net deletions exceed the guard (no git add -A)", () => {
    // The script must never contain a `git add -A` / `git add .` invocation.
    const src = readFileSync(AUDIT_SH, "utf8");
    expect(src).not.toMatch(/git\s+add\s+(-A|\.)/);
    // deletion guard constant present
    expect(src.toLowerCase()).toMatch(/deletion|guard|max.*delet/);
    rmSync(makeFixtureRoot(), { recursive: true, force: true });
  });

  test("pin/pricing/tier-map are flag-only — --fix never edits them", () => {
    // A root whose only drift is a pricing/pin concern yields no file mutation.
    const root = mkdtempSync(join(tmpdir(), "mlr-flagonly-"));
    mkdirSync(join(root, "apps/web-platform/server"), { recursive: true });
    // current model id (no model-ID drift), but a "pricing" marker file
    const pricing = join(root, "apps/web-platform/server/pricing.ts");
    writeFileSync(pricing, `const MODEL_PRICING = { "${CURRENT_IDS[1]}": 3 };\n`);
    const before = readFileSync(pricing, "utf8");
    run(["--fix"], root);
    expect(readFileSync(pricing, "utf8")).toBe(before);
    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);
});

describe("model-launch-review multi-tier auto-fix (Sonnet 5 launch)", () => {
  test("--fix maps a stale Sonnet id to claude-sonnet-5-6", () => {
    const root = makeFixtureRoot("claude-sonnet-4-6");
    expect(run([], root).stdout).toContain("claude-sonnet-4-6");
    expect(run(["--fix"], root).status).toBe(0);
    const config = readFileSync(
      join(root, "apps/web-platform/server/inngest/functions/cron-fake-audit.ts"),
      "utf8",
    );
    expect(config).toContain("claude-sonnet-5-6");
    expect(config).not.toContain("claude-sonnet-4-6");
    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("EVERY declared pair maps its stale id to its own target", () => {
    // Population-of-one guard. The per-tier test below exercises ONE opus and
    // ONE sonnet id, so a pair can be deleted from AUTOFIX_PAIRS with the whole
    // suite green (proven: dropping the opus-4-8 pair — the one #6934 added —
    // changed nothing). Drive the table itself so adding a pair without
    // coverage is impossible.
    const pairs = parseAutofixPairs();
    expect(pairs.length).toBeGreaterThanOrEqual(5); // non-vacuity floor, not a pin

    const root = mkdtempSync(join(tmpdir(), "mlr-allpairs-"));
    const dir = join(root, "apps/web-platform/server/inngest/functions");
    mkdirSync(dir, { recursive: true });
    for (const [from] of pairs) {
      writeFileSync(join(dir, `cron-${from}.ts`), `export const M = "${from}";\n`);
    }
    expect(run(["--fix"], root).status).toBe(0);
    for (const [from, to] of pairs) {
      const got = readFileSync(join(dir, `cron-${from}.ts`), "utf8");
      expect(got).toContain(to);
      expect(got).not.toContain(`"${from}"`);
    }
    rmSync(root, { recursive: true, force: true });
  }, ALL_PAIRS_FIX_TIMEOUT_MS);

  test("every superseded id is still a source pair mapping to its OWN tier's current id", () => {
    // The table-driven tests quantify over the pairs that EXIST, so deleting a
    // pair leaves them green. Pin the superseded set explicitly (grow it at each
    // launch): a removed pair means real stale ids stop being auto-fixed.
    const SUPERSEDED: Record<string, string> = {
      "claude-opus-5-5": "claude-opus-5-6",
      "claude-sonnet-5-5": "claude-sonnet-5-6",
      "claude-opus-5": "claude-opus-5-6",
      "claude-opus-4-8": "claude-opus-5-6",
      "claude-opus-4-7": "claude-opus-5-6",
      "claude-opus-4-6": "claude-opus-5-6",
      "claude-sonnet-5": "claude-sonnet-5-6",
      "claude-sonnet-4-6": "claude-sonnet-5-6",
      "claude-sonnet-4-5": "claude-sonnet-5-6",
      "claude-fable-5": "claude-fable-5-2",
      "claude-fable-5-1": "claude-fable-5-2",
      // Haiku 5.5 (2026-10-08): BOTH spellings. The id boundary means the undated
      // pair does not match the dated id, so one pair alone leaves the other stale.
      "claude-haiku-4-5-20251001": "claude-haiku-5-5",
      "claude-haiku-4-5": "claude-haiku-5-5",
    };
    const table = new Map(parseAutofixPairs());
    for (const [from, to] of Object.entries(SUPERSEDED)) {
      expect(table.get(from), `superseded '${from}' must map to '${to}'`).toBe(to);
      expect(CURRENT_IDS).toContain(to);
    }
  });

  test("AUTOFIX_PAIRS is single-hop and every target is a current id", () => {
    const pairs = parseAutofixPairs();
    const sources = new Set(pairs.map(([from]) => from));
    for (const [from, to] of pairs) {
      // Chaining (4-7=4-8 alongside 4-8=5) makes --fix order-dependent: files
      // land on an intermediate id and --detect re-flags them forever.
      expect(
        sources.has(to),
        `pair ${from}=${to} chains: '${to}' is itself a source id`,
      ).toBe(false);
      // A target that is not a current id means someone added a pair without
      // retargeting the tier at launch time.
      expect(CURRENT_IDS, `target '${to}' is not a current id`).toContain(to);
    }
  });

  test("the script itself refuses to run on a non-convergent pair table", () => {
    // Pin the guard's behavior, not just its presence: mutate a SANDBOX copy
    // into a chained table and assert it exits 78 rather than silently
    // producing a one-hop rewrite.
    const sandbox = mkdtempSync(join(tmpdir(), "mlr-chain-"));
    const copy = join(sandbox, "audit-models.sh");
    const src = readFileSync(AUDIT_SH, "utf8").replace(
      '"claude-opus-4-7=claude-opus-5-6"',
      '"claude-opus-4-7=claude-opus-4-8"',
    );
    // Landing check: a replace() whose needle drifted (a retargeted pair) is a
    // silent no-op, and the unmutated table then exits 0 — not the guard failing.
    expect(src, "chained pair must have been injected").toContain(
      '"claude-opus-4-7=claude-opus-4-8"',
    );
    writeFileSync(copy, src);
    const r = spawnSync("bash", [copy, "--root", sandbox, "--detect"], {
      encoding: "utf8",
    });
    expect(r.status).toBe(78);
    expect(r.stderr).toContain("NON-CONVERGENT");
    rmSync(sandbox, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("a stale id that is a PREFIX of its successor does not self-flag forever", () => {
    // Fable 5.1 was the first launch where the stale id (`claude-fable-5`) is a
    // strict prefix of its target (now `claude-fable-5-2`). The --fix sed was
    // always boundary-anchored, but SELECTION was a bare alternation, so a file
    // already on the CURRENT id matched, --fix reported "fixed" while changing
    // nothing, and --detect re-flagged it on every run: a permanently-red drift
    // cron auto-filing issues it cannot fix. assert_single_hop does not catch
    // this ('claude-fable-5-2' is not itself a source id), so pin it here.
    //
    // Derived from the pair table, not hardcoded — this must keep holding at
    // the next launch that introduces a prefix-shadowed pair.
    const prefixPairs = parseAutofixPairs().filter(([from, to]) =>
      to.startsWith(from),
    );
    expect(
      prefixPairs.length,
      "expected at least one prefix-shadowed pair (claude-fable-5=claude-fable-5-2)",
    ).toBeGreaterThan(0);

    for (const [, to] of prefixPairs) {
      const root = mkdtempSync(join(tmpdir(), "mlr-prefix-"));
      const dir = join(root, "apps/web-platform/server/inngest/functions");
      mkdirSync(dir, { recursive: true });
      const file = join(dir, "cron-current.ts");
      // Already on the CURRENT id — nothing to do.
      writeFileSync(file, `export const M = "${to}";\n`);

      // POSITIVE CONTROL. Every other assertion here is an ABSENCE (status 0,
      // bytes unchanged) and is satisfied identically by the auditor never
      // running at all — a wrong AUDIT_SH path, a renamed script, a changed
      // --root arg. Require a side effect only the script can produce, or this
      // test cannot tell "the boundary works" from "nothing executed".
      const detected = run(["--detect"], root);
      expect(detected.stdout, "the auditor must actually have run").toContain(
        "model-drift: none",
      );
      expect(detected.status, `${to} must read as clean`).toBe(0);

      // And the rewriter must agree with the selector: no corruption into
      // `${to}-1`, and the file converges rather than oscillating.
      expect(run(["--fix"], root).status).toBe(0);
      expect(readFileSync(file, "utf8")).toBe(`export const M = "${to}";\n`);
      expect(run(["--detect"], root).status).toBe(0);

      rmSync(root, { recursive: true, force: true });
    }
  }, SPAWN_TEST_TIMEOUT_MS);

  test("the prefix invariant holds for a SYNTHESIZED pair, independent of today's table", () => {
    // The test above quantifies over the LIVE table, so it stops exercising the
    // prefix case the moment fable leaves the prefix family (`fable-5=fable-6`
    // and `fable-5-1=fable-6` share no prefix) — i.e. coverage would vanish at a
    // future launch, silently, while the `toBeGreaterThan(0)` floor turned that
    // correct table RED. Synthesize the case instead, the way the chained-table
    // test synthesizes its own, so the invariant is pinned unconditionally.
    const sandbox = mkdtempSync(join(tmpdir(), "mlr-synth-prefix-"));
    const script = join(sandbox, "audit-models.sh");
    const src = readFileSync(AUDIT_SH, "utf8").replace(
      '  "claude-fable-5=claude-fable-5-2"\n',
      '  "claude-fable-5=claude-fable-5-2"\n  "claude-zeta-1=claude-zeta-1-1"\n',
    );
    expect(src, "synthetic pair must have been injected").toContain(
      "claude-zeta-1=claude-zeta-1-1",
    );
    writeFileSync(script, src);

    const root = mkdtempSync(join(tmpdir(), "mlr-synth-root-"));
    const dir = join(root, "apps/web-platform/server/inngest/functions");
    mkdirSync(dir, { recursive: true });
    const onCurrent = join(dir, "cron-current.ts");
    const onStale = join(dir, "cron-stale.ts");
    writeFileSync(onCurrent, `export const M = "claude-zeta-1-1";\n`);
    writeFileSync(onStale, `export const M = "claude-zeta-1";\n`);

    const sh = (args: string[]) =>
      spawnSync("bash", [script, "--root", root, ...args], {
        encoding: "utf8",
      });

    // The stale one is drift; the current one must not be.
    expect(sh(["--detect"]).status).toBe(10);
    expect(sh(["--fix"]).status).toBe(0);
    expect(readFileSync(onStale, "utf8")).toBe(
      `export const M = "claude-zeta-1-1";\n`,
    );
    // Not corrupted into `claude-zeta-1-1-1`.
    expect(readFileSync(onCurrent, "utf8")).toBe(
      `export const M = "claude-zeta-1-1";\n`,
    );
    // Converges: a second pass finds nothing.
    expect(sh(["--detect"]).status).toBe(0);

    rmSync(sandbox, { recursive: true, force: true });
    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("an id at end-of-line with no trailing newline is still detected", () => {
    // ID_BOUNDARY's `|$` alternative had ZERO coverage: every fixture in this
    // file writes `... = "<id>";\n`, so the id is always followed by `"` and the
    // `|$` limb is never exercised. Measured: dropping it from ID_BOUNDARY left
    // the whole suite green while `--detect` reported `model-drift: none`,
    // exit 0, on real drift — a false-clean detector, the #5100 class.
    const root = mkdtempSync(join(tmpdir(), "mlr-eol-"));
    const dir = join(root, "apps/web-platform/server/inngest/functions");
    mkdirSync(dir, { recursive: true });
    // No trailing newline, id is the last byte of the file.
    writeFileSync(join(dir, "cron.env"), `MODEL=claude-opus-4-7`);

    expect(run(["--detect"], root).status, "EOL id must be seen").toBe(10);
    expect(run(["--fix"], root).status).toBe(0);
    expect(readFileSync(join(dir, "cron.env"), "utf8")).toBe(
      `MODEL=claude-opus-5-6`,
    );
    expect(run(["--detect"], root).status).toBe(0);

    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("--fix rewrites the stale id ONLY, leaving longer variants byte-identical", () => {
    // The `--fix` sed's anchoring was entirely untested: every fixture reaching
    // it held its stale id alone and quoted, so nothing after it needed
    // protecting. Three independent mutations of the sed — dropping the
    // boundary, dropping the backreference, and skewing the boundary charset
    // away from selection's — each left the suite 17/17 green while corrupting
    // real source (`claude-opus-4-7-20260101` -> `claude-opus-5-6-20260101`,
    // `claude-fable-5-2` -> `claude-fable-5-2-2`, and an eaten closing quote
    // that makes the file stop parsing). One fixture reds all three.
    const root = mkdtempSync(join(tmpdir(), "mlr-sed-anchor-"));
    const dir = join(root, "apps/web-platform/server/inngest/functions");
    mkdirSync(dir, { recursive: true });
    const file = join(dir, "cron-mixed.ts");
    const before =
      `export const STALE = "claude-opus-4-7";\n` +
      `export const DATED = "claude-opus-4-7-20260101";\n` +
      `export const CURRENT = "claude-fable-5-2";\n` +
      `export const STALE_FABLE = "claude-fable-5-1";\n`;
    writeFileSync(file, before);

    expect(run(["--fix"], root).status).toBe(0);

    // Byte-exact: only the bare stale id moves. The dated variant is a DIFFERENT
    // model and must not be silently re-pointed; the current fable id must not
    // grow a second suffix, a stale `-5-1` lands on exactly `-5-2`, and the quoting
    // must survive intact.
    expect(readFileSync(file, "utf8")).toBe(
      `export const STALE = "claude-opus-5-6";\n` +
        `export const DATED = "claude-opus-4-7-20260101";\n` +
        `export const CURRENT = "claude-fable-5-2";\n` +
        `export const STALE_FABLE = "claude-fable-5-2";\n`,
    );

    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("the [1] report names EVERY hit and renders ids without the boundary char", () => {
    // Two gaps in one fixture. (a) Every audit-mode fixture had exactly ONE
    // in-scope file, so truncating the report loop to `${hits[0]}` left the
    // suite green while the operator-facing inventory silently dropped every
    // hit but the first. (b) The display trim was unasserted: removing it
    // printed `[claude-opus-4-7" ]` and the only assertion was a substring
    // `toContain`, which the mangled form satisfies.
    const root = mkdtempSync(join(tmpdir(), "mlr-report-"));
    const dir = join(root, "apps/web-platform/server/inngest/functions");
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, "a.ts"), `export const M = "claude-opus-4-7";\n`);
    writeFileSync(join(dir, "b.ts"), `export const M = "claude-sonnet-4-6";\n`);

    const out = run([], root).stdout;
    // Both files named — not just the first.
    expect(out).toMatch(/a\.ts\s+\[claude-opus-4-7 \]/);
    expect(out).toMatch(/b\.ts\s+\[claude-sonnet-4-6 \]/);
    // And the boundary char the pattern had to capture is stripped.
    expect(out).not.toContain(`claude-opus-4-7"`);

    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("[2b] says it measures nothing and names the test that does, whatever is installed", () => {
    // It used to grep the installed bundle. The bundle is bytecode since 2.1.346, so that grep would call every id absent.
    const root = mkdtempSync(join(tmpdir(), "mlr-2b-"));
    const pkg = join(root, "apps/web-platform/node_modules/@anthropic-ai/claude-code-linux-x64");
    mkdirSync(pkg, { recursive: true });
    writeFileSync(join(pkg, "package.json"), JSON.stringify({ version: "9.9.9" }));
    writeFileSync(join(pkg, "claude"), "\0claude-opus-5-5\0");
    const out = run([], root).stdout;
    const block = out.slice(out.indexOf("[2b]"), out.indexOf("[3]"));
    expect(block).toContain("not measured here");
    const named = block.match(/test\/\S+\.test\.ts/)?.[0] ?? "";
    expect(existsSync(join(REPO_ROOT, "apps/web-platform", named)), `${named} does not exist`).toBe(true);
    expect(block).not.toMatch(/\bok\b|DRIFT|UNKNOWN|claude-opus-5-5/);
    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("a BINARY file carrying a stale id is never selected or rewritten", () => {
    // Selection used `grep -rEl` with no -I, so a compiled artifact under $ROOT
    // was a legitimate hit: measured, a blob holding `claude-opus-4-7` between
    // NULs was reported as a stale config file, the [1] re-scan could not read
    // it back (`grep -o` on binary yields no stdout and exits 0), and `--fix`
    // would `sed -i` the binary in place and print `fixed:`. This skill's own
    // SKILL.md makes that reachable by telling the operator to unpack
    // `claude-code-linux-x64` and grep it.
    const root = mkdtempSync(join(tmpdir(), "mlr-binary-"));
    const dir = join(root, "apps/web-platform/server/inngest/functions");
    mkdirSync(dir, { recursive: true });
    const blob = join(dir, "cli.blob");
    const bytes = Buffer.from(`junk\0claude-opus-4-7\0more\n`, "binary");
    writeFileSync(blob, bytes);
    // A real text hit alongside it, so this fixture cannot pass vacuously by
    // the auditor simply finding nothing anywhere.
    writeFileSync(join(dir, "real.ts"), `export const M = "claude-opus-4-7";\n`);

    const audit = run([], root);
    expect(audit.status, "the binary must not abort the audit").toBe(0);
    expect(audit.stdout).toContain("real.ts");
    expect(audit.stdout, "binaries are not config class").not.toContain(
      "cli.blob",
    );

    expect(run(["--fix"], root).status).toBe(0);
    expect(
      readFileSync(blob),
      "the binary must be byte-identical after --fix",
    ).toEqual(bytes);

    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("Opus and Sonnet stale ids each map to their OWN tier target in one run", () => {
    const root = mkdtempSync(join(tmpdir(), "mlr-multitier-"));
    const dir = join(root, "apps/web-platform/server/inngest/functions");
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, "cron-a.ts"), `export const M = "claude-opus-4-7";\n`);
    writeFileSync(join(dir, "cron-b.ts"), `export const M = "claude-sonnet-4-6";\n`);
    expect(run(["--fix"], root).status).toBe(0);
    // Per-tier map: opus → opus-5-6, sonnet → sonnet-5-6 (not a single global target).
    expect(readFileSync(join(dir, "cron-a.ts"), "utf8")).toBe(`export const M = "claude-opus-5-6";\n`);
    expect(readFileSync(join(dir, "cron-b.ts"), "utf8")).toBe(`export const M = "claude-sonnet-5-6";\n`);
    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);
});

// --- Haiku 5.5 launch (2026-10-08) ------------------------------------------------
// Guard 1 of the plan's Guard Contract: --detect exits 10 if and only if a config-class
// file carries a superseded Haiku id in either spelling, and --fix rewrites exactly the
// files --detect selected. The SDK-path carve-out that once exempted two scripts was retired
// with the claude-agent-sdk 0.3.311 bump (#12026): every config-class file is now in scope.
// Fixtures here are LITERAL ids (not read from the pair table) so deleting a pair cannot
// delete its own fixture and leave the row green.
describe("model-launch-review Haiku 5.5 launch", () => {
  function rootWith(files: Record<string, string>): string {
    const root = mkdtempSync(join(tmpdir(), "mlr-haiku55-"));
    for (const [rel, body] of Object.entries(files)) {
      mkdirSync(join(root, rel, ".."), { recursive: true });
      writeFileSync(join(root, rel), body);
    }
    return root;
  }

  test("the pair table has a literal floor (a table-driven test over zero pairs passes vacuously)", () => {
    // The floor is the shared MIN_AUTOFIX_PAIRS (its history lives on that constant), never a
    // restated literal here: two copies of one floor drift apart on the next launch.
    expect(parseAutofixPairs().length).toBeGreaterThanOrEqual(MIN_AUTOFIX_PAIRS);
    // The same floor plus the distinct-target floor, as the shared parser states them.
    assertPairFloors(parseAutofixPairs());
  });

  test("the DATED Haiku 4.5 id is detected and rewritten to claude-haiku-5-5", () => {
    const root = rootWith({
      "apps/web-platform/server/inngest/leader-prompts/constants.ts":
        'export const H = "claude-haiku-4-5-20251001" as const;\n',
    });
    const det = run(["--detect"], root);
    expect(det.status).toBe(10);
    expect(det.stdout).toContain("constants.ts");
    expect(run(["--fix"], root).status).toBe(0);
    expect(
      readFileSync(join(root, "apps/web-platform/server/inngest/leader-prompts/constants.ts"), "utf8"),
    ).toBe('export const H = "claude-haiku-5-5" as const;\n');
    expect(run(["--detect"], root).status).toBe(0);
    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("the UNDATED Haiku 4.5 id is detected and rewritten too (the id boundary keeps it a separate pair)", () => {
    const root = rootWith({
      "apps/web-platform/server/x/undated.ts": 'export const H = "claude-haiku-4-5";\n',
    });
    expect(run(["--detect"], root).status).toBe(10);
    expect(run(["--fix"], root).status).toBe(0);
    expect(readFileSync(join(root, "apps/web-platform/server/x/undated.ts"), "utf8")).toBe(
      'export const H = "claude-haiku-5-5";\n',
    );
    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("must-PASS: a config file on claude-haiku-5-5, or carrying only a longer lookalike token, is clean", () => {
    const root = rootWith({
      "apps/web-platform/server/x/current.ts": 'export const H = "claude-haiku-5-5";\n',
      // A longer token is NOT the stale id; the boundary must not match inside it.
      "apps/web-platform/server/x/lookalike.ts":
        'export const H = "claude-haiku-4-5-20251001-x";\nexport const J = "claude-haiku-5-5";\n',
    });
    const det = run(["--detect"], root);
    expect(det.status).toBe(0);
    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("a root containing a NEWLINE is refused (exit 64): it would split the file lists the scan builds", () => {
    const base = mkdtempSync(join(tmpdir(), "mlr-nl-"));
    const root = join(base, "a\nb");
    mkdirSync(join(root, "apps/web-platform/server/x"), { recursive: true });
    writeFileSync(join(root, "apps/web-platform/server/x/real.ts"), 'const M = "claude-haiku-4-5";\n');
    const r = run(["--detect"], root);
    expect(r.status).toBe(64);
    expect(r.stdout).not.toContain("model-drift: none");
    rmSync(base, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("anti-vacuity: an unreadable --root fails the scan, it never reports a clean 'none'", () => {
    const r = spawnSync("bash", [AUDIT_SH, "--root", "/nonexistent-mlr-root-xyz", "--detect"], {
      encoding: "utf8",
    });
    expect(r.status).not.toBe(0);
    expect(r.stdout).not.toContain("model-drift: none");
  }, SPAWN_TEST_TIMEOUT_MS);
});

// Fable 5.2 launch (2026-11-09): `claude-fable-5-1` becomes a source id and `claude-fable-5`
// is retargeted past it. Fixtures are LITERAL ids so deleting a pair cannot delete its fixture.
describe("model-launch-review Fable 5.2 launch", () => {
  test("fable 5 / 5.1 / 5.2 converge in one --fix run; a dated variant is untouched", () => {
    const root = mkdtempSync(join(tmpdir(), "mlr-fable52-"));
    const dir = join(root, "apps/web-platform/server/inngest/functions");
    mkdirSync(dir, { recursive: true });
    const file = join(dir, "cron-fable.ts");
    writeFileSync(
      file,
      `export const A = "claude-fable-5";\n` +
        `export const B = "claude-fable-5-1";\n` +
        `export const C = "claude-fable-5-2";\n` +
        `export const D = "claude-fable-5-1-20261101";\n`,
    );
    expect(run(["--detect"], root).status).toBe(10);
    expect(run(["--fix"], root).status).toBe(0);
    expect(readFileSync(file, "utf8")).toBe(
      `export const A = "claude-fable-5-2";\n` +
        `export const B = "claude-fable-5-2";\n` +
        `export const C = "claude-fable-5-2";\n` +
        `export const D = "claude-fable-5-1-20261101";\n`,
    );
    expect(run(["--detect"], root).status).toBe(0);
    rmSync(root, { recursive: true, force: true });
  }, SPAWN_TEST_TIMEOUT_MS);
});

// Guard 1 of the 5.6 plan (#14551): an id left behind on purpose is reported as HELD and nothing else is exempt.
// The table's own paths drive the fixtures; what the table must contain is pinned literally in the first test.
describe("model-launch-review held ids", () => {
  const HELD = parseHeld(readFileSync(AUDIT_SH, "utf8"));
  const HELD_12589 = [
    ".github/workflows/claude-code-review.yml",
    ".github/workflows/fix-constraints-stage-a.yml",
    ".github/workflows/scheduled-machinery-drain.yml",
    ".github/workflows/test-pretooluse-hooks.yml",
    "plugins/soleur/skills/constraint-scaffold/references/fix-constraints-stage-a.template",
    "plugins/soleur/skills/drain-labeled-backlog/SKILL.md",
    "plugins/soleur/skills/schedule/SKILL.md",
  ];
  const [REVIEW] = HELD_12589;
  const heldBody = (id: string): string => `          claude_args: '--model ${id}'\n`;
  const heldLine = (h: (typeof HELD)[number]): string => `HELD ${h.path} ${h.id} ${h.issue}\n`;

  function withRoot(files: Record<string, string | null>, body: (root: string) => void): void {
    const root = mkdtempSync(join(tmpdir(), "mlr-held-"));
    try {
      const all = { ...Object.fromEntries(HELD.map((h) => [h.path, heldBody(h.id)])), ...files };
      for (const [rel, text] of Object.entries(all)) {
        if (text === null) continue;
        mkdirSync(join(root, rel, ".."), { recursive: true });
        writeFileSync(join(root, rel), text);
      }
      body(root);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  }
  /** Without --root, as rule-audit.yml runs it: outside a git tree the scan root is the working directory. */
  const runWhole = (args: string[], cwd: string) => spawnSync("bash", [AUDIT_SH, ...args], { encoding: "utf8", cwd });

  test("the table holds exactly the seven #12589 files at claude-sonnet-5-5", () => {
    const rows = HELD.filter((h) => h.issue === "#12589");
    expect(rows.map((h) => h.path).sort()).toEqual(HELD_12589);
    expect([...new Set(rows.map((h) => h.id))]).toEqual(["claude-sonnet-5-5"]);
  });

  test("on the real tree every hold exists, still has its id, and hides no other stale id", () => {
    for (const h of HELD) expect(existsSync(join(REPO_ROOT, h.path)), h.path).toBe(true);
    const r = runWhole(["--detect"], REPO_ROOT);
    // Not the exit code: other files may carry drift, which rule-audit.yml reports.
    expect([0, 10]).toContain(r.status ?? -1);
    for (const h of HELD) expect(r.stdout).toContain(heldLine(h));
    expect(r.stdout).not.toMatch(/fix by hand|HOLD BROKEN/);
  }, SPAWN_TEST_TIMEOUT_MS);

  test("every mode reports the holds; none counts as drift or is written, wherever the line sits", () => {
    const moved = "name: x\n\n# moved\n" + heldBody("claude-sonnet-5-5");
    withRoot({ [REVIEW]: moved }, (root) => {
      const detect = runWhole(["--detect"], root);
      expect(detect.stdout).toContain("model-drift: none");
      expect(detect.status).toBe(0);
      const audit = run([], root);
      expect(audit.stdout).toContain("none — config model IDs are current.");
      const fix = run(["--fix"], root);
      expect(fix.status).toBe(0);
      expect(fix.stdout).not.toContain("fixed:");
      for (const r of [detect, audit, fix]) for (const h of HELD) expect(r.stdout).toContain(heldLine(h));
      expect(readFileSync(join(root, REVIEW), "utf8")).toBe(moved);
    });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("another stale id in a held file is drift to fix by hand, and --fix leaves the file alone", () => {
    const body = heldBody("claude-sonnet-5-5") + "          # then claude-opus-5-5, claude-sonnet-5\n";
    withRoot({ [REVIEW]: body }, (root) => {
      const detect = run(["--detect"], root);
      expect(detect.status).toBe(10);
      const audit = run([], root);
      expect(audit.stdout).not.toContain("none — config model IDs are current.");
      const fix = run(["--fix"], root);
      for (const r of [detect, audit, fix]) {
        expect(r.stdout).toContain(`fix by hand: ${REVIEW} [claude-opus-5-5 claude-sonnet-5]`);
      }
      expect(readFileSync(join(root, REVIEW), "utf8")).toBe(body);
    });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("a hold covers its exact path only: the same id anywhere else is drift and is rewritten", () => {
    const others = [`${REVIEW}.bak`, `copy/${REVIEW}`, "apps/web-platform/server/x/a.ts"];
    withRoot(Object.fromEntries(others.map((rel) => [rel, heldBody("claude-sonnet-5-5")])), (root) => {
      const detect = run(["--detect"], root);
      expect(detect.status).toBe(10);
      const fix = run(["--fix"], root);
      for (const rel of others) {
        expect(detect.stdout).toContain(`  - ${rel}\n`);
        expect(fix.stdout).toContain(`fixed: ${rel}\n`);
        expect(readFileSync(join(root, rel), "utf8")).toBe(heldBody("claude-sonnet-5-6"));
      }
      expect(readFileSync(join(root, REVIEW), "utf8")).toBe(heldBody("claude-sonnet-5-5"));
    });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("a held file that no longer has its id is drift, also under --root", () => {
    const [, second] = HELD_12589;
    withRoot({ [REVIEW]: heldBody("claude-sonnet-5-6"), [second]: heldBody("claude-sonnet-5-5-20260101") }, (root) => {
      const r = run(["--detect"], root);
      expect(r.status).toBe(10);
      for (const path of [REVIEW, second]) expect(r.stdout).toContain(`HOLD BROKEN ${path} claude-sonnet-5-5 #12589`);
      expect(r.stdout).not.toContain("model-drift: none");
    });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("a missing held file is drift for the whole repository, and only noted for a --root tree", () => {
    withRoot({ [REVIEW]: null }, (root) => {
      const whole = runWhole(["--detect"], root);
      expect(whole.status).toBe(10);
      expect(whole.stdout).toContain(`HOLD BROKEN ${REVIEW} claude-sonnet-5-5 #12589`);
      const part = run(["--detect"], root);
      expect(part.status).toBe(0);
      expect(part.stdout).toContain("1 held file(s) are not in this --root tree");
    });
  }, SPAWN_TEST_TIMEOUT_MS);

  test("a malformed entry stops the script and the shared parser", () => {
    const good = `"${REVIEW}=claude-sonnet-5-5=#12589"`;
    const src = readFileSync(AUDIT_SH, "utf8");
    expect(src.split(good)).toHaveLength(2);
    for (const bad of [`"${REVIEW}=claude-sonnet-5-5"`, `"${REVIEW}=#12589"`, `"${REVIEW}=claude-sonnet-5-5=soon"`]) {
      const mutated = src.replace(good, bad);
      expect(() => parseHeld(mutated)).toThrow(/HELD_PARSE/);
      withRoot({ "audit.sh": mutated }, (root) => {
        const r = spawnSync("bash", [join(root, "audit.sh"), "--root", root, "--detect"], { encoding: "utf8" });
        expect(r.status).toBe(78);
        expect(r.stderr).toContain("MALFORMED HELD ENTRY");
      });
    }
  }, SPAWN_TEST_TIMEOUT_MS);
});
