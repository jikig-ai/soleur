// 2026-06-11 — self-discovering parity guard: every SENTRY_MONITOR_SLUG an
// Inngest cron heartbeats to MUST have a matching sentry_cron_monitor
// resource in infra/sentry/cron-monitors.tf.
//
// Why: Sentry's check-in API silently tolerates unknown monitor slugs, so a
// cron whose monitor was never added to IaC heartbeats into the void — a
// dead cron in that state pages nowhere (missed-check-in detection never
// arms). PR #5133's AC12 verification found 13 of 36 code slugs in exactly
// this state; this guard makes the gap structural-impossible for new crons
// (the same readdirSync pattern as cron-safe-commit-parity.test.ts, per
// learning 2026-06-07-self-discovering-parity-guard-for-cross-producer-drift).
//
// Direction is one-way (code → IaC): the tf file legitimately carries
// monitors with no Inngest slug (GHA-fired workflows like
// scheduled-terraform-drift, host-timer beacons like cron-egress-resolve).

import { execFileSync } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { describe, expect, it } from "vitest";
import { parse as parseYaml } from "yaml";
import { WATCHDOG_DISPATCH_TABLE } from "@/server/watchdog-dispatch-table";
import { PRUNED_MONITOR_SLUGS } from "./pruned-monitor-slugs";
import {
  JITTER_MAX_MS,
  MAX_ATTEMPTS_PER_SLOT,
  POLL_MS,
  RETRY_BACKOFF_MS,
  TICK_DEADLINE_MS,
} from "@/server/watchdog-dispatch-clock";

const FUNCTIONS_DIR = resolve(__dirname, "../../../server/inngest/functions");
const MONITORS_TF = resolve(
  __dirname,
  "../../../infra/sentry/cron-monitors.tf",
);
const WORKFLOWS_DIR = resolve(__dirname, "../../../../../.github/workflows");

// Per ADR-033's prefix table, oneshot-* functions must declare NO monitor
// slug (a crontab monitor pages MISSED forever after the single fire).
// The one historical deviation is grandfathered here; new entries require
// the same deliberate decision this list makes visible.
const ONESHOT_SLUG_EXEMPTIONS = new Set(["oneshot-gdpr-gate-50d-eval"]);

// Slugs assigned via SENTRY_MONITOR_SLUG consts in cron/event handlers.
// The literal-extraction regex is deliberately narrow (double-quoted
// kebab-case value on the declaration line) — a dynamically-computed slug
// would evade it, but no handler does that and the convention is enforced
// by this file's existence.
const SLUG_RE = /SENTRY_MONITOR_SLUG\s*=\s*"([a-z0-9-]+)"/g;

function nonOneshotFiles(): string[] {
  // Per ADR-033's prefix table, oneshot-* functions get NO Sentry cron
  // monitor — a crontab-scheduled monitor would page MISSED on every
  // period after the single fire. Their errors route via
  // reportSilentFallback instead.
  return readdirSync(FUNCTIONS_DIR).filter(
    (f) => f.endsWith(".ts") && !f.startsWith("oneshot-"),
  );
}

function codeSlugs(): string[] {
  const slugs = new Set<string>();
  for (const file of nonOneshotFiles()) {
    const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
    for (const m of src.matchAll(SLUG_RE)) {
      slugs.add(m[1]);
    }
  }
  return [...slugs].sort();
}

function iacMonitorNames(): Set<string> {
  const tf = readFileSync(MONITORS_TF, "utf-8");
  const names = new Set<string>();
  // cron-monitors.tf carries ONLY sentry_cron_monitor resources (uptime
  // monitors and issue alerts live in sibling files), so a top-level name
  // attr IS a monitor slug — the resource-count pin below enforces that
  // assumption mechanically.
  for (const m of tf.matchAll(/^\s*name\s*=\s*"([a-z0-9-]+)"/gm)) {
    names.add(m[1]);
  }
  return names;
}

function iacResourceCount(): number {
  const tf = readFileSync(MONITORS_TF, "utf-8");
  return [...tf.matchAll(/^resource "sentry_cron_monitor" /gm)].length;
}

// ---------------------------------------------------------------------------
// #6374 — GHA-workflow heartbeat-slug parity. The Inngest-cron guard above is
// one-way (code → IaC). GHA workflows (scheduled-inngest-health, realtime-probe,
// terraform-drift, …) heartbeat to Sentry via the `sentry-heartbeat` action with
// a `monitor-slug:` — and those slugs need a matching sentry_cron_monitor in
// cron-monitors.tf, or Sentry silently drops the check-ins to an unknown slug and
// the heartbeat pages nowhere (the #6374 root cause).
//
// This guard once had a second clause: that the monitor's resource also appear in
// apply-sentry-infra.yml's `-target=` allowlist, since a saved plan built against
// an explicit target set left un-targeted monitors declared-but-never-applied. The
// workflow now plans the sentry root FULL, so `declared ≡ applied` by construction
// and that clause could no longer fail. The slug → monitor clause below is NOT
// covered by that change — Sentry slug matching is exact and a workflow can still
// name a slug no resource declares.
// ---------------------------------------------------------------------------

// Every `monitor-slug: <slug>` used by a .github/workflows/*.yml sentry-heartbeat step.
function workflowHeartbeatSlugs(): string[] {
  const slugs = new Set<string>();
  for (const file of readdirSync(WORKFLOWS_DIR)) {
    if (!file.endsWith(".yml") && !file.endsWith(".yaml")) continue;
    const src = readFileSync(join(WORKFLOWS_DIR, file), "utf-8");
    // Tolerate an optionally-quoted slug + an optional trailing inline comment so a future
    // emitter written `monitor-slug: "foo"` or `monitor-slug: foo  # note` cannot silently
    // drop from the parity set (fail-open) — the exact class this guard exists to prevent.
    for (const m of src.matchAll(/^\s*monitor-slug:\s*"?([a-z0-9-]+)"?\s*(?:#.*)?$/gm)) {
      slugs.add(m[1]);
    }
  }
  return [...slugs].sort();
}

// The set of cron-monitor `name`s (the Sentry slugs) DECLARED in cron-monitors.tf.
// Parsed per-resource (not a whole-file slug grep) so a `name = "..."` appearing in
// a comment or a non-cron-monitor block cannot satisfy a workflow's slug. Only
// membership is ever queried, so this is a Set — it used to be a Map<name,id>
// whose value half was read only by the `-target=` parity check retired in #6589.
function tfDeclaredMonitorSlugs(tf: string): Set<string> {
  const slugs = new Set<string>();
  const re =
    /^resource\s+"sentry_cron_monitor"\s+"[a-z0-9_]+"\s*\{([\s\S]*?)^\}/gm;
  for (const m of tf.matchAll(re)) {
    const nameMatch = m[1].match(/\n\s*name\s*=\s*"([a-z0-9-]+)"/);
    if (nameMatch) slugs.add(nameMatch[1]);
  }
  return slugs;
}

// Pure gap detector. Extracted so the deliberately-broken-fixture test can
// exercise it without mutating the tree.
function workflowSlugGaps(
  slugs: string[],
  tf: string,
): { missingMonitor: string[] } {
  const declared = tfDeclaredMonitorSlugs(tf);
  const missingMonitor = slugs.filter((slug) => !declared.has(slug));
  return { missingMonitor };
}

describe("Sentry GHA-workflow heartbeat-slug parity (#6374)", () => {
  it("discovers the known workflow-heartbeat slug cohort (anti-vacuity)", () => {
    const slugs = workflowHeartbeatSlugs();
    expect(slugs.length).toBeGreaterThanOrEqual(4);
    expect(slugs).toContain("scheduled-inngest-health");
    expect(slugs).toContain("scheduled-realtime-probe");
  });

  it("every workflow heartbeat slug has a cron-monitor in cron-monitors.tf", () => {
    const tf = readFileSync(MONITORS_TF, "utf-8");
    const { missingMonitor } = workflowSlugGaps(workflowHeartbeatSlugs(), tf);
    // #6590 PR-B: pruned slugs keep their emitters (spec NG4) but lose the
    // resource — the deliberate void-post posture, exempt here.
    const gaps = missingMonitor.filter((s) => !PRUNED_MONITOR_SLUGS.has(s));
    expect(
      gaps,
      `workflow heartbeat slug(s) with NO sentry_cron_monitor in cron-monitors.tf ` +
        `(Sentry silently drops check-ins to unknown slugs — the error heartbeat ` +
        `pages nowhere): ${gaps.join(", ")}`,
    ).toEqual([]);
  });

  it("a broken fixture (slug missing from cron-monitors.tf) is caught", () => {
    const tf = 'resource "sentry_cron_monitor" "foo" {\n  name = "foo"\n}\n';
    const { missingMonitor } = workflowSlugGaps(["orphan-slug"], tf);
    expect(missingMonitor).toEqual(["orphan-slug"]);
  });

  it("a slug WITH a declared monitor is not reported as a gap (no false positives)", () => {
    const tf = 'resource "sentry_cron_monitor" "bar" {\n  name = "bar-slug"\n}\n';
    const { missingMonitor } = workflowSlugGaps(["bar-slug"], tf);
    expect(missingMonitor).toEqual([]);
  });
});

describe("Sentry cron-monitor IaC parity", () => {
  it("discovers a sane slug universe (anti-vacuity: the extractor must find the known cohort)", () => {
    const slugs = codeSlugs();
    // Floor, not exact count — new crons grow the set. If this fails LOW,
    // the extraction regex broke (a refactor of the const shape), which
    // would otherwise make the parity assertion below vacuously green.
    expect(slugs.length).toBeGreaterThanOrEqual(30);
    expect(slugs).toContain("scheduled-rule-prune");
    expect(slugs).toContain("scheduled-weekly-analytics");
  });

  it("per-producer anti-vacuity: every heartbeating handler yields an extracted slug", () => {
    // The global floor above has slack, so a SINGLE new cron whose slug
    // declaration evades SLUG_RE (typed annotation, template literal,
    // renamed const) would pass both it and the parity check while
    // heartbeating into the void. Pin extraction per producer: any file
    // that calls postSentryHeartbeat must yield >= 1 slug.
    const silent = nonOneshotFiles().filter((file) => {
      // _-prefixed files are shared helper modules (one of them DEFINES
      // postSentryHeartbeat), not heartbeat producers.
      if (file.startsWith("_")) return false;
      const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
      if (!src.includes("postSentryHeartbeat")) return false;
      return [...src.matchAll(SLUG_RE)].length === 0;
    });
    expect(
      silent,
      `handler(s) call postSentryHeartbeat but SLUG_RE extracted no slug — ` +
        `declare the canonical \`const SENTRY_MONITOR_SLUG = "<kebab>"\` shape ` +
        `(or fix SLUG_RE if the convention changed): ${silent.join(", ")}`,
    ).toEqual([]);
  });

  it("oneshot-* files declare no monitor slug (ADR-033 prefix table) outside the exempt list", () => {
    const offenders: string[] = [];
    for (const file of readdirSync(FUNCTIONS_DIR)) {
      if (!file.startsWith("oneshot-") || !file.endsWith(".ts")) continue;
      const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
      for (const m of src.matchAll(SLUG_RE)) {
        if (!ONESHOT_SLUG_EXEMPTIONS.has(m[1])) {
          offenders.push(`${file} -> ${m[1]}`);
        }
      }
    }
    expect(
      offenders,
      `oneshot functions must not declare SENTRY_MONITOR_SLUG (a crontab ` +
        `monitor false-alerts on a non-recurring fn; check-ins to an ` +
        `un-provisioned slug are void). Route errors via reportSilentFallback ` +
        `instead, or add a deliberate exemption: ${offenders.join(", ")}`,
    ).toEqual([]);
  });

  it("tf name-attr extraction is pinned to the resource count (no prose/foreign-resource leak)", () => {
    expect(iacMonitorNames().size).toBe(iacResourceCount());
  });

  it("every code slug has a sentry_cron_monitor resource in cron-monitors.tf", () => {
    const names = iacMonitorNames();
    // #6590 PR-B: pruned slugs keep their emitters (spec NG4) but lose the
    // resource — the deliberate void-post posture, exempt here.
    const missing = codeSlugs().filter(
      (s) => !names.has(s) && !PRUNED_MONITOR_SLUGS.has(s),
    );
    expect(
      missing,
      `Inngest handlers heartbeat to monitor slug(s) with no IaC resource — ` +
        `check-ins are silently dropped and a dead cron pages nowhere. Add a ` +
        `sentry_cron_monitor block to apps/web-platform/infra/sentry/` +
        `cron-monitors.tf for: ${missing.join(", ")}`,
    ).toEqual([]);
  });

  // #6590 PR-B stale-set assertions — the PRUNED_MONITOR_SLUGS exemption
  // cannot rot: an entry covering a LIVE monitor would silently exempt it
  // (allowlist-rot class, #8595); an entry naming no producer is a typo or
  // a re-added monitor that needs real work, not an exemption.
  it("PRUNED_MONITOR_SLUGS names no still-declared monitor (∩ declared = ∅)", () => {
    const names = iacMonitorNames();
    const overlap = [...PRUNED_MONITOR_SLUGS].filter((s) => names.has(s));
    expect(
      overlap,
      `pruned-set entries still declared in cron-monitors.tf — an exemption ` +
        `covering a LIVE monitor silently un-guards it: ${overlap.join(", ")}`,
    ).toEqual([]);
  });

  it("every PRUNED_MONITOR_SLUGS entry still has a live producer (⊆ producers)", () => {
    const producers = new Set([...codeSlugs(), ...workflowHeartbeatSlugs()]);
    const dead = [...PRUNED_MONITOR_SLUGS].filter((s) => !producers.has(s));
    expect(
      dead,
      `pruned-set entries with no live producer (typo, retired emitter, ` +
        `re-added monitor, or a third-universe emitter like a script beacon — ` +
        `extend \`producers\` if a pruned beacon is legitimate): ` +
        `${dead.join(", ")}`,
    ).toEqual([]);
  });

  it("PRUNED_MONITOR_SLUGS is cardinality-pinned at the PR-B cohort size (43)", () => {
    // A fresh never-declared slug slips past both stale-set assertions (∩
    // declared = ∅ trivially; ⊆ producers if it has an emitter) — the
    // "exempt a brand-new monitor" lane. The pin makes any change a
    // deliberate act: pruning MORE monitors grows the set with a diff.
    expect(PRUNED_MONITOR_SLUGS.size).toBe(43);
  });
});

// ---------------------------------------------------------------------------
// Heartbeat STEP SHAPE (#7834).
//
// The slug↔monitor parity above answers "does a declared slug have a resource".
// It cannot see the three other ways a heartbeat silently stops being a
// dead-man's switch, and nothing else asserted them for ANY workflow:
//
//   (1) the step is not the LAST step of its job, so an earlier `exit 1` on the
//       drift path leaves it unreached;
//   (2) its `if:` lost `always()`, so it inherits an implicit `success()` and
//       SKIPS on exactly the failing runs the monitor exists to observe;
//   (3) the step id its `status:` expression reads was renamed, so the
//       expression resolves to the fallback arm on every run — the monitor then
//       pages daily forever while (1) and (2) both still pass.
//
// SCOPES ARE MEASURED, NOT ASSUMED. A cohort audit of all 11 heartbeat steps
// across 10 workflows (2026-09-06) found `continue-on-error: true` and an `if:`
// CONTAINING `always()` universal, but terminality and the exact step name are
// NOT: `scheduled-terraform-drift.yml` documents a step deliberately placed
// after its heartbeat, and `workspaces-luks-verify.yml` names its step
// `Sentry Crons check-in`. Asserting `if:` EQUALS `always()` would red three
// siblings that legitimately carry `always() && <extra>`.
// ---------------------------------------------------------------------------

// Tolerant of an optional quote, mirroring the `monitor-slug` regex above whose
// own comment calls an intolerant version "the exact class this guard exists to
// prevent". Measured: quoting the path removed a whole workflow from the cohort
// with the suite still green.
//
// `[.$]` covers BOTH same-repo reference forms. GitHub resolves `./path` from the
// runner's workspace and `$/path` from the repository at the running commit; a
// checkout-free job must use the second (#8313). A `./`-only key silently dropped
// scheduled-marketplace-drift.yml from this cohort the moment it switched — the one
// workflow that switch exists to repair would have lost every shape assertion here,
// and the closure check below cannot see it because both populations derive from
// this same regex. The floor could not see it either: 13 >= 12.
const HEARTBEAT_USES_RE = /uses:\s*"?[.$]\/\.github\/actions\/sentry-heartbeat"?/;

type HeartbeatStep = {
  file: string;
  job: string;
  name: string | null;
  ifExpr: string | null;
  continueOnError: boolean;
  isLastInJob: boolean;
  statusStepIds: string[];
  idsBefore: Set<string>;
  // The DESTINATION and the raw expression. Without these the guard asserts the
  // step's shape while saying nothing about which monitor it feeds or what it
  // computes — measured: deleting `monitor-slug:`, re-pointing it at another
  // monitor, inverting the allowlist to a denylist, and typoing the output name
  // all left the suite 14/14 green.
  monitorSlug: string | null;
  statusExpr: string | null;
};

// Indentation-based walk. Keyed on the composite action PATH, never the bare
// string "sentry-heartbeat" — two workflows mention that string in prose only
// (apply-web-platform-infra.yml, and this workflow's own header), and a
// substring key would pull both in as phantom cohort members.
function heartbeatSteps(): HeartbeatStep[] {
  const out: HeartbeatStep[] = [];
  for (const file of readdirSync(WORKFLOWS_DIR)) {
    if (!file.endsWith(".yml") && !file.endsWith(".yaml")) continue;
    const src = readFileSync(join(WORKFLOWS_DIR, file), "utf-8");
    if (!HEARTBEAT_USES_RE.test(src)) continue;
    const lines = src.split("\n");

    let job = "<none>";
    let stepStart = -1;
    const stepStarts: { line: number; job: string }[] = [];
    const jobBoundaries: number[] = [];

    for (let i = 0; i < lines.length; i++) {
      const l = lines[i];
      if (/^ {2}[A-Za-z_][\w-]*:\s*$/.test(l)) {
        jobBoundaries.push(i);
        job = l.trim().replace(/:$/, "");
      }
      // Indent-tolerant, not hardcoded to six spaces: a 4-space step list is
      // ordinary YAML, and a `^ {6}- ` literal made such a file contribute ZERO
      // steps while still containing the action — total invisibility at green.
      // Anchored on the keys a step can legally open with so a `- ` inside a
      // `with:`/`env:` block cannot register as a step start.
      if (/^\s{2,}- (name|uses|id|if|with|env|run|continue-on-error|timeout-minutes|working-directory|shell):/.test(l))
        stepStarts.push({ line: i, job });
    }

    for (let s = 0; s < stepStarts.length; s++) {
      stepStart = stepStarts[s].line;
      const nextStep = s + 1 < stepStarts.length ? stepStarts[s + 1].line : lines.length;
      const nextJob = jobBoundaries.find((b) => b > stepStart) ?? lines.length;
      const end = Math.min(nextStep, nextJob);
      const block = lines.slice(stepStart, end).join("\n");
      if (!HEARTBEAT_USES_RE.test(block)) continue;

      // Last in its job iff no further step start precedes the next job boundary.
      const isLastInJob = nextStep >= nextJob;

      const nameM = block.match(/^ {6}- name:\s*(.+?)\s*$/m);
      const ifM = block.match(/^\s*if:\s*(.+?)\s*$/m);
      const statusM = block.match(/^\s*status:\s*(.+?)\s*$/m);
      const statusStepIds = statusM
        ? [...statusM[1].matchAll(/steps\.([A-Za-z_][\w-]*)\./g)].map((m) => m[1])
        : [];

      const idsBefore = new Set<string>();
      for (const prior of stepStarts) {
        if (prior.line >= stepStart || prior.job !== stepStarts[s].job) continue;
        const pEnd = stepStarts.find((x) => x.line > prior.line)?.line ?? lines.length;
        const pBlock = lines.slice(prior.line, pEnd).join("\n");
        // Both shapes: `- id: foo` on the step's own dash line, and `id: foo`
        // on a following line. scheduled-realtime-probe.yml uses the FIRST, and
        // a regex anchored only on the second reports its healthy heartbeat as
        // a dangling reference — a false positive that reads exactly like the
        // real defect this assertion hunts.
        const idM = pBlock.match(/^\s*(?:- )?id:\s*([A-Za-z_][\w-]*)\s*$/m);
        if (idM) idsBefore.add(idM[1]);
      }

      const slugM = block.match(/^\s*monitor-slug:\s*"?([a-z0-9-]+)"?\s*(?:#.*)?$/m);

      out.push({
        monitorSlug: slugM ? slugM[1] : null,
        statusExpr: statusM ? statusM[1] : null,
        file,
        job: stepStarts[s].job,
        name: nameM ? nameM[1] : null,
        ifExpr: ifM ? ifM[1] : null,
        continueOnError: /^\s*continue-on-error:\s*true\s*$/m.test(block),
        statusStepIds,
        isLastInJob,
        idsBefore,
      });
    }
  }
  return out;
}

describe("Sentry heartbeat step shape (#7834)", () => {
  it("the cohort is exactly the set of workflows carrying the action (no silent drop)", () => {
    // THE closure check. Every other assertion here quantifies over whatever the
    // walk returned, so a walk that stops seeing a member reports no offenders
    // for it forever. Derive the population a SECOND way — a plain file-level
    // regex — and require the two to agree. Measured before this existed:
    // dropping two files from the walk, and adding a 4-space-indented workflow
    // carrying three defects, both left the suite fully green.
    const withAction = readdirSync(WORKFLOWS_DIR)
      .filter((f) => /\.ya?ml$/.test(f))
      .filter((f) => HEARTBEAT_USES_RE.test(readFileSync(join(WORKFLOWS_DIR, f), "utf-8")))
      .sort();
    const inCohort = [...new Set(heartbeatSteps().map((s) => s.file))].sort();
    expect(inCohort).toEqual(withAction);
  });

  it("discovers the known heartbeat-step cohort (anti-vacuity)", () => {
    const steps = heartbeatSteps();
    // Measured 2026-09-18: 14 steps across 13 workflows — 13 `./` steps across 12
    // files (scheduled-terraform-drift.yml carries two) plus the one `$/` step in
    // scheduled-marketplace-drift.yml. An earlier revision said 12/11 against a
    // `./`-only key; the floor is an anti-vacuity counter, so an off-by-one in the
    // comment is an off-by-one in the guard.
    expect(steps.length).toBeGreaterThanOrEqual(14);
    expect(steps.map((s) => s.file)).toContain("scheduled-terraform-drift.yml");
  });

  it("cohort-wide: every heartbeat step names a monitor-slug", () => {
    const bad = heartbeatSteps()
      .filter((s) => !s.monitorSlug)
      .map((s) => `${s.file}:${s.job}`);
    expect(bad).toEqual([]);
  });

  it("scheduled-terraform-drift's drift-check heartbeat is NOT terminal (must-FAIL fixture)", () => {
    // The natural negative that makes `isLastInJob` unwritable as a constant.
    // Without it the field had a must-PASS fixture and no must-FAIL one, so
    // `const isLastInJob = true` passed the whole suite while terminality — the
    // property this block exists to pin — was unasserted.
    const s = heartbeatSteps().find(
      (x) => x.file === "scheduled-terraform-drift.yml" && x.job === "drift-check",
    );
    expect(s).toBeDefined();
    expect(s!.isLastInJob).toBe(false);
  });

  it("cohort-wide: every heartbeat step carries continue-on-error: true", () => {
    const bad = heartbeatSteps()
      .filter((s) => !s.continueOnError)
      .map((s) => `${s.file}:${s.job}`);
    expect(bad).toEqual([]);
  });

  it("cohort-wide: every heartbeat step's if: contains always()", () => {
    // CONTAINS, not equals — main-health-monitor, scheduled-supabase-advisor-scan
    // and workspaces-luks-verify all legitimately carry `always() && <extra>`.
    const bad = heartbeatSteps()
      .filter((s) => !s.ifExpr || !s.ifExpr.includes("always()"))
      .map((s) => `${s.file}:${s.job} if=${s.ifExpr ?? "<none>"}`);
    expect(bad).toEqual([]);
  });

  it("cohort-wide: every step id read by a status: expression exists earlier in the same job", () => {
    // Catches the rename that leaves position and always() both green while the
    // expression resolves to its fallback arm on every run.
    const dangling: string[] = [];
    for (const s of heartbeatSteps()) {
      for (const id of s.statusStepIds) {
        if (!s.idsBefore.has(id)) dangling.push(`${s.file}:${s.job} -> steps.${id}`);
      }
    }
    expect(dangling).toEqual([]);
  });

  it("scheduled-sentry-alert-drift: the heartbeat is present, terminal, and named", () => {
    // Scoped deliberately. Terminality is NOT a cohort invariant — see the
    // header — so it is asserted only for the workflow this PR adds.
    const steps = heartbeatSteps().filter(
      (s) => s.file === "scheduled-sentry-alert-drift.yml",
    );
    expect(steps.length).toBe(1);
    expect(steps[0].name).toBe("Sentry check-in (final)");
    expect(steps[0].isLastInJob).toBe(true);
    expect(steps[0].statusStepIds).toContain("probe");

    // WHERE it checks in. `statusStepIds` captures the step id and discards
    // everything else, so the assertion above is satisfied by any expression
    // that merely mentions the step. Measured: deleting `monitor-slug:` and
    // re-pointing it at `scheduled-terraform-drift` both left the suite green —
    // the second is worse than silence, because it keeps another workflow's
    // monitor alive after that workflow dies.
    expect(steps[0].monitorSlug).toBe("scheduled-sentry-alert-drift");

    // WHAT it computes. Three measured mutants passed `toContain("probe")`:
    // an `!= 'unavailable'` denylist (which this workflow's own comment says
    // must never be written, and which also deletes the backstop), a
    // `&& 'ok' || 'ok'` that can never report error, and a one-character typo
    // of the OUTPUT name (the id half was asserted, the name half was not).
    const expr = steps[0].statusExpr ?? "";
    expect(expr).toMatch(/steps\.probe\.outputs\.verdict\s*==\s*'clean'/);
    expect(expr).toMatch(/steps\.probe\.outputs\.verdict\s*==\s*'drift'/);
    expect(expr).toMatch(/steps\.file_drift\.outputs\.filed\s*==\s*'true'/);
    // Allowlist, never denylist — the mechanical form of the comment above the step.
    expect(expr).not.toMatch(/steps\.\w+\.outputs\.\w+\s*!=/);
    // It must be able to reach BOTH arms.
    expect(expr).toMatch(/&&\s*'ok'\s*\|\|\s*'error'/);
  });

  it("scheduled-terraform-drift: the sentry matrix leg does not check in to the shared slug (#8630, ADR-031 #6612 (b))", () => {
    // Selected by job AND step name: the file carries a second heartbeat step of the
    // same name in `heartbeat-live-reconcile`, which must not satisfy this row.
    // Parsed as YAML (not the indentation walk) so the matrix is read however it is
    // declared — inline list or `include:` rows.
    const SENTRY_LEG = "apps/web-platform/infra/sentry";
    const wf = parseYaml(
      readFileSync(join(WORKFLOWS_DIR, "scheduled-terraform-drift.yml"), "utf-8"),
    ) as {
      jobs: Record<
        string,
        {
          strategy?: { matrix?: { directory?: unknown; include?: { directory?: unknown }[] } };
          steps?: { name?: string; if?: unknown }[];
        }
      >;
    };
    const job = wf.jobs["drift-check"];
    expect(job).toBeDefined();
    const finals = (job.steps ?? []).filter((st) => st.name === "Sentry check-in (final)");
    expect(finals.length).toBe(1);
    // EQUALS, not contains: `always() || matrix.directory != …` contains the same text
    // and excludes nothing.
    expect(finals[0].if).toBe(`always() && matrix.directory != '${SENTRY_LEG}'`);

    // The quoted path must name a real leg, or a typo excludes nothing while the
    // equality above still passes against the typo'd literal.
    const matrix = job.strategy?.matrix ?? {};
    const dirs = [
      ...(Array.isArray(matrix.directory) ? matrix.directory : []),
      ...(matrix.include ?? []).map((r) => r.directory),
    ];
    expect(dirs).toContain(SENTRY_LEG);
    const quoted = String(finals[0].if).match(/matrix\.directory != '([^']+)'/)?.[1];
    expect(dirs).toContain(quoted);
  });
});

// ---------------------------------------------------------------------------
// GHA schedule cron ↔ monitor crontab parity (#8450).
// The slug↔resource and step-shape guards above pin THAT a heartbeat monitor
// exists — not that its expected cadence still matches the workflow's actual
// schedule. A cadence trim that updates the workflow and forgets the paired
// monitor leaves the monitor expecting the OLD cadence: check-ins arriving at
// the new slower rate page as missed, or an over-wide expectation delays a
// genuinely-dark alarm. For every workflow heartbeat slug whose monitor
// declares a crontab schedule AND whose workflow has a `schedule:` block, the
// monitor's crontab must be one of the workflow's own cron expressions.
// ---------------------------------------------------------------------------

function workflowCrons(file: string): string[] {
  const src = readFileSync(join(WORKFLOWS_DIR, file), "utf-8");
  return [...src.matchAll(/^\s*-?\s*cron:\s*['"]([^'"]+)['"]/gm)].map(
    (m) => m[1],
  );
}

function monitorCrontabBySlug(tf: string): Map<string, string> {
  const out = new Map<string, string>();
  const re =
    /^resource\s+"sentry_cron_monitor"\s+"[a-z0-9_]+"\s*\{([\s\S]*?)^\}/gm;
  for (const m of tf.matchAll(re)) {
    const name = m[1].match(/\n\s*name\s*=\s*"([a-z0-9-]+)"/);
    const crontab = m[1].match(/crontab\s*=\s*"([^"]+)"/);
    if (name && crontab) out.set(name[1], crontab[1]);
  }
  return out;
}

function heartbeatSlugFiles(): Map<string, string[]> {
  const out = new Map<string, string[]>();
  for (const s of heartbeatSteps()) {
    if (!s.monitorSlug) continue;
    const files = out.get(s.monitorSlug) ?? [];
    if (!files.includes(s.file)) files.push(s.file);
    out.set(s.monitorSlug, files);
  }
  return out;
}

describe("GHA schedule cron ↔ monitor crontab parity (#8450)", () => {
  it("every crontab-scheduled heartbeat monitor mirrors its workflow's cron", () => {
    const tf = readFileSync(MONITORS_TF, "utf-8");
    const crontabs = monitorCrontabBySlug(tf);
    const checked: string[] = [];
    const mismatched: string[] = [];
    for (const [slug, files] of heartbeatSlugFiles()) {
      const crontab = crontabs.get(slug);
      if (!crontab) continue; // interval-type or undeclared monitors are out of scope
      const crons = files.flatMap((f) => workflowCrons(f));
      if (crons.length === 0) continue; // not a scheduled workflow — nothing to mirror
      checked.push(slug);
      if (!crons.includes(crontab)) {
        mismatched.push(
          `${slug}: monitor expects "${crontab}", workflow crons are ${JSON.stringify(crons)}`,
        );
      }
    }
    // Anti-vacuity: the cohort this guard exists for must actually be seen.
    expect(checked.length).toBeGreaterThanOrEqual(3);
    for (const slug of [
      "scheduled-zot-restart-loop",
      "scheduled-inngest-health",
    ]) {
      expect(checked).toContain(slug);
    }
    expect(mismatched).toEqual([]);
  });
});

// ---------------------------------------------------------------------------
// Watchdog dispatch clock parity (#8495, ADR-248 Guard 1).
// The web server's dispatch clock (server/watchdog-dispatch-clock.ts) is now
// the PRIMARY trigger for the workflows in WATCHDOG_DISPATCH_TABLE; each
// workflow's own `schedule:` cron is the fallback. This block pins that the
// table, each workflow, and each Sentry monitor agree — one diff can edit all
// three consistently, so the #8495 cadence pin below is the anchor.
// ---------------------------------------------------------------------------

function workflowDoc(file: string): Record<string, unknown> {
  return parseYaml(readFileSync(join(WORKFLOWS_DIR, file), "utf-8")) as Record<
    string,
    unknown
  >;
}

function monitorFieldBySlug(
  tf: string,
  slug: string,
  field: string,
): number | undefined {
  const re =
    /^resource\s+"sentry_cron_monitor"\s+"[a-z0-9_]+"\s*\{([\s\S]*?)^\}/gm;
  for (const m of tf.matchAll(re)) {
    const name = m[1].match(/\n\s*name\s*=\s*"([a-z0-9-]+)"/);
    if (!name || name[1] !== slug) continue;
    const v = m[1].match(new RegExp(`^\\s*${field}\\s*=\\s*(\\d+)\\s*$`, "m"));
    return v ? Number(v[1]) : undefined;
  }
  return undefined;
}

function intervalCrontab(minutes: number): string {
  if (minutes === 60) return "0 * * * *";
  if (minutes > 0 && minutes < 60 && 60 % minutes === 0) {
    return `*/${minutes} * * * *`;
  }
  throw new Error(`no canonical crontab for a ${minutes}-min interval`);
}

// Margin budget for a clock-dispatched monitor. Floor = the clock's own
// WORST-CASE delay + runner QUEUE + the monitor's max runtime. The clock's worst
// case is the in-slot retry path, not one tick: JITTER_MAX_MS, then
// MAX_ATTEMPTS_PER_SLOT ticks each reached on the next poll (POLL_MS) and each
// spending up to TICK_DEADLINE_MS, separated by (MAX_ATTEMPTS_PER_SLOT - 1)
// RETRY_BACKOFF_MS waits = 12 min today. A budget that counts one tick (4 min)
// under-sizes the margin exactly when the GitHub API is failing (pre-ship advisor
// consult, #8495). The queue allowance is MEASURED, not assumed: job started_at −
// created_at on the last 40 runs of each watchdog (2026-09-24, #8495 review):
//   scheduled-inngest-health: median 32 s, p75 635 s, p90 1274 s, max 2272 s
//   scheduled-zot-restart-loop: median 17 s, p75 680 s, p90 1169 s, max 2438 s
// Re-measure with the command in cron-monitors.tf before changing it. Ceiling:
// a dead trigger must page within interval + MAX_MARGIN_MINUTES.
const CLOCK_DELAY_MINUTES =
  (JITTER_MAX_MS +
    MAX_ATTEMPTS_PER_SLOT * (POLL_MS + TICK_DEADLINE_MS) +
    (MAX_ATTEMPTS_PER_SLOT - 1) * RETRY_BACKOFF_MS) /
  60_000;
const QUEUE_ALLOWANCE_MINUTES = 30;
const MAX_MARGIN_MINUTES = 60;
function marginWithinBudget(
  margin: number,
  maxRuntimeMinutes: number,
): boolean {
  return (
    margin >= Math.ceil(CLOCK_DELAY_MINUTES + QUEUE_ALLOWANCE_MINUTES + maxRuntimeMinutes) &&
    margin <= MAX_MARGIN_MINUTES
  );
}

// Every job-level `concurrency` in a workflow doc (a job-scoped
// cancel-in-progress: true would cancel the queued duplicate run the clock's
// dedup relies on being harmless).
function jobConcurrencies(doc: Record<string, unknown>): Array<Record<string, unknown>> {
  const jobs = (doc.jobs ?? {}) as Record<string, { concurrency?: unknown }>;
  return Object.values(jobs)
    .map((j) => j?.concurrency)
    .filter((c): c is Record<string, unknown> => typeof c === "object" && c !== null);
}

// Files that could put SOLEUR_HOST_ID into a non-deployed environment. The only
// legitimate setter is apps/web-platform/infra/ci-deploy.sh (the deploy).
const REPO_ROOT = resolve(__dirname, "../../../../..");
function hostIdScanFiles(): string[] {
  const out = execFileSync(
    "git",
    [
      "ls-files",
      "-z",
      "--",
      ".github",
      "apps/web-platform/scripts",
      "apps/web-platform/e2e",
      ":(glob)apps/web-platform/test/setup*",
      ":(glob)apps/web-platform/Dockerfile*",
      ":(glob)apps/web-platform/.env*",
      ":(glob)apps/web-platform/*.config.*",
      "apps/web-platform/package.json",
      ":(glob)**/docker-compose*.y*ml",
    ],
    { cwd: REPO_ROOT, encoding: "utf-8", maxBuffer: 64 * 1024 * 1024 },
  )
    .split("\0")
    .filter(Boolean);
  return out.filter(
    (f) =>
      (f.startsWith(".github/") && /\.(ya?ml|sh|js|mjs|ts)$/.test(f)) ||
      /^apps\/web-platform\/(Dockerfile[^/]*|package\.json|\.env[^/]*|vitest\.config\.[cm]?[jt]s|playwright[^/]*\.config\.[cm]?[jt]s)$/.test(f) ||
      /^apps\/web-platform\/(scripts|e2e|test\/setup[^/]*)\//.test(f) ||
      /(^|\/)docker-compose[^/]*\.ya?ml$/.test(f),
  );
}
// Matches an assignment in YAML (`SOLEUR_HOST_ID:`, quoted keys), shell/env
// (`SOLEUR_HOST_ID=`), JS object keys, and a docker `-e SOLEUR_HOST_ID`
// passthrough — but not the distinct SOLEUR_HOST_ID_OVERRIDE test seam.
const HOST_ID_SET_RE =
  /(?:["']?\bSOLEUR_HOST_ID(?![A-Z0-9_])["']?\s*[:=])|(?:-e\s+["']?SOLEUR_HOST_ID(?![A-Z0-9_]))/;

describe("Watchdog dispatch clock parity (#8495)", () => {
  it("marginWithinBudget: boundary + permitted rows pass, over-wide / too-tight rows fail", () => {
    // floor = ceil(12 + 30 + runtime); ceiling = MAX_MARGIN_MINUTES.
    expect(CLOCK_DELAY_MINUTES).toBe(12); // retry path, not one tick
    expect(marginWithinBudget(50, 8)).toBe(true); // inclusive floor
    expect(marginWithinBudget(60, 10)).toBe(true); // inclusive ceiling
    expect(marginWithinBudget(49, 8)).toBe(false); // one under the floor
    expect(marginWithinBudget(45, 8)).toBe(false); // the one-tick budget (retry-blind)
    expect(marginWithinBudget(15, 8)).toBe(false); // the pre-review margin (queue-blind)
    expect(marginWithinBudget(120, 10)).toBe(false); // the #8450 jitter margin
  });

  it("HOST_ID_SET_RE matches every setter spelling and not the override seam", () => {
    for (const hit of [
      "      SOLEUR_HOST_ID: x",
      '      "SOLEUR_HOST_ID": x',
      "      'SOLEUR_HOST_ID': x",
      'echo "SOLEUR_HOST_ID=ci" >> "$GITHUB_ENV"',
      "export SOLEUR_HOST_ID=local",
      "ENV SOLEUR_HOST_ID=image",
      '"start:e2e": "NODE_ENV=production SOLEUR_HOST_ID=e2e node x"',
      "docker run -e SOLEUR_HOST_ID img",
      "env: { SOLEUR_HOST_ID: 'x' }",
    ]) {
      expect(HOST_ID_SET_RE.test(hit), hit).toBe(true);
    }
    for (const miss of [
      "SOLEUR_HOST_ID_OVERRIDE=123",
      "# the clock reads SOLEUR_HOST_ID from the environment",
    ]) {
      expect(HOST_ID_SET_RE.test(miss), miss).toBe(false);
    }
  });

  it("every table entry agrees with its workflow and its Sentry monitor", () => {
    const tf = readFileSync(MONITORS_TF, "utf-8");
    const crontabs = monitorCrontabBySlug(tf);
    const slugFiles = heartbeatSlugFiles();
    const problems: string[] = [];
    let checked = 0;

    for (const entry of WATCHDOG_DISPATCH_TABLE) {
      checked++;
      const tag = entry.monitorSlug;
      if (entry.eligibility.trim().length === 0) {
        problems.push(`${tag}: empty eligibility (ADR-248 requires an anti-circularity argument)`);
      }
      const doc = workflowDoc(entry.workflowFile);
      const on = (doc.on ?? {}) as Record<string, unknown>;
      const triggers = Object.keys(on).sort();
      if (JSON.stringify(triggers) !== JSON.stringify(["schedule", "workflow_dispatch"])) {
        problems.push(
          `${tag}: triggers must be exactly {schedule, workflow_dispatch} (another trigger's runs would suppress dispatch slots), got ${JSON.stringify(triggers)}`,
        );
      }
      const conc = doc.concurrency as
        | { group?: unknown; "cancel-in-progress"?: unknown }
        | undefined;
      if (
        !conc ||
        typeof conc.group !== "string" ||
        conc.group.length === 0 ||
        conc["cancel-in-progress"] !== false
      ) {
        problems.push(
          `${tag}: needs a top-level concurrency group with cancel-in-progress: false (duplicate dispatches must queue, not cancel)`,
        );
      }
      for (const jc of jobConcurrencies(doc)) {
        if (jc["cancel-in-progress"] === true) {
          problems.push(`${tag}: a job-level concurrency sets cancel-in-progress: true`);
        }
      }
      if (!(Number.isInteger(entry.intervalMinutes) && entry.intervalMinutes > 0)) {
        problems.push(`${tag}: intervalMinutes must be a positive integer`);
      }
      const expectedCron = intervalCrontab(entry.intervalMinutes);
      // Read the fallback from the PARSED on.schedule, not a raw-text grep (a
      // `cron:` string elsewhere in the file must not satisfy this).
      const schedule = (on.schedule ?? []) as Array<{ cron?: unknown }>;
      const parsedCrons = Array.isArray(schedule) ? schedule.map((x) => x?.cron) : [];
      if (!parsedCrons.includes(expectedCron)) {
        problems.push(`${tag}: fallback on.schedule must include "${expectedCron}" (parsed: ${JSON.stringify(parsedCrons)})`);
      }
      if (!(slugFiles.get(entry.monitorSlug) ?? []).includes(entry.workflowFile)) {
        problems.push(`${tag}: ${entry.workflowFile} has no sentry-heartbeat step with this monitor-slug`);
      }
      if (crontabs.get(entry.monitorSlug) !== expectedCron) {
        problems.push(
          `${tag}: monitor crontab ${JSON.stringify(crontabs.get(entry.monitorSlug))} != "${expectedCron}"`,
        );
      }
      const margin = monitorFieldBySlug(tf, entry.monitorSlug, "checkin_margin_minutes");
      const maxRuntime = monitorFieldBySlug(tf, entry.monitorSlug, "max_runtime_minutes");
      if (
        margin === undefined ||
        maxRuntime === undefined ||
        !marginWithinBudget(margin, maxRuntime)
      ) {
        problems.push(
          `${tag}: checkin_margin_minutes=${margin} outside [ceil(${CLOCK_DELAY_MINUTES} clock + ${QUEUE_ALLOWANCE_MINUTES} queue + max_runtime=${maxRuntime}), ${MAX_MARGIN_MINUTES}]`,
        );
      }
    }

    expect(new Set(WATCHDOG_DISPATCH_TABLE.map((e) => e.monitorSlug))).toEqual(
      new Set([
        "scheduled-inngest-health",
        "scheduled-zot-restart-loop",
        "scheduled-inngest-probe-heartbeat",
        "scheduled-betterstack-incident-mirror",
        "scheduled-deadman-heartbeat-feeder",
      ]),
    );
    expect(checked).toBe(WATCHDOG_DISPATCH_TABLE.length);
    expect(problems).toEqual([]);
  });

  it("#8495 pin: the external Inngest watchdog is dispatched at least every 15 minutes", () => {
    const entry = WATCHDOG_DISPATCH_TABLE.find(
      (e) => e.monitorSlug === "scheduled-inngest-health",
    );
    expect(entry, "#8495: scheduled-inngest-health must be in WATCHDOG_DISPATCH_TABLE").toBeDefined();
    expect(
      entry!.intervalMinutes,
      "#8495: an Inngest outage must be detected within ~15 min; do not relax the watchdog cadence",
    ).toBeLessThanOrEqual(15);
  });

  it("nothing outside the deploy sets SOLEUR_HOST_ID (it would arm the clock where it must not)", () => {
    const files = hostIdScanFiles();
    // Anti-vacuity: the scan must see the workflow set and the app's build/e2e config.
    expect(files.filter((f) => f.startsWith(".github/workflows/")).length).toBeGreaterThan(50);
    expect(files).toEqual(
      expect.arrayContaining([
        "apps/web-platform/Dockerfile",
        "apps/web-platform/package.json",
        "apps/web-platform/playwright.config.ts",
      ]),
    );
    expect(files.some((f) => f.startsWith(".github/actions/"))).toBe(true);
    const offenders = files.filter((f) =>
      readFileSync(join(REPO_ROOT, f), "utf-8")
        .split("\n")
        .some((line) => !/^\s*#/.test(line) && HOST_ID_SET_RE.test(line)),
    );
    expect(offenders).toEqual([]);
  });
});

// ---------------------------------------------------------------------------
// keyward slice B-2 (#13890, CTO ruling T9): scheduled-keyward-host-watch.yml.
// One Sentry cron monitor covers the watcher: a failed chain probe, a tool error
// or an unfinished run must check in `error` or miss. The generic guards above
// quantify over the cohort; this block pins the one monitor and workflow B-2
// adds, so the exact properties the ruling names cannot be satisfied by a
// sibling: the slug, the crontab equal to the workflow cron STRING (not merely
// one of several), a margin sized for the measured GHA schedule lateness, the
// heartbeat in its own `needs: [watch, chain-probe]` job, and the two-PR
// routing state (unrouted until the first apply, README "Adding or removing a
// cron monitor").
// ---------------------------------------------------------------------------
describe("scheduled-keyward-host-watch monitor (keyward B-2, #13890)", () => {
  const SLUG = "scheduled-keyward-host-watch";
  const FILE = `${SLUG}.yml`;
  const LABEL = "scheduled_keyward_host_watch";

  function monitorBlock(tf: string): string {
    const m = tf.match(
      new RegExp(`^resource\\s+"sentry_cron_monitor"\\s+"${LABEL}"\\s*\\{([\\s\\S]*?)^\\}`, "m"),
    );
    return m ? m[1] : "";
  }

  it("declares the monitor under its label with the workflow's slug", () => {
    const block = monitorBlock(readFileSync(MONITORS_TF, "utf-8"));
    expect(block, `sentry_cron_monitor.${LABEL} missing`).not.toBe("");
    expect(block).toMatch(new RegExp(`\\n\\s*name\\s*=\\s*"${SLUG}"\\s*\\n`));
    expect(block).toMatch(/\n\s*timezone\s*=\s*"UTC"\s*\n/);
    expect(block).toMatch(/\n\s*failure_issue_threshold\s*=\s*1\s*\n/);
  });

  it("the monitor crontab equals the workflow's single cron string exactly", () => {
    const crons = workflowCrons(FILE);
    expect(crons).toHaveLength(1);
    expect(monitorCrontabBySlug(readFileSync(MONITORS_TF, "utf-8")).get(SLUG)).toBe(crons[0]);
  });

  it("the margin absorbs the measured lateness (18.5 h max) and stays under the daily interval", () => {
    const tf = readFileSync(MONITORS_TF, "utf-8");
    const margin = monitorFieldBySlug(tf, SLUG, "checkin_margin_minutes");
    expect(margin).toBeDefined();
    expect(margin!).toBeGreaterThanOrEqual(1110 + 15);
    expect(margin!).toBeLessThan(1440);
  });

  it("the heartbeat is the terminal step of a `needs: [watch, chain-probe]` job and reads both results", () => {
    const steps = heartbeatSteps().filter((s) => s.file === FILE);
    expect(steps).toHaveLength(1);
    const [s] = steps;
    expect(s.job).toBe("heartbeat");
    expect(s.monitorSlug).toBe(SLUG);
    expect(s.isLastInJob).toBe(true);
    expect(s.continueOnError).toBe(true);
    expect(s.ifExpr ?? "").toContain("always()");
    const expr = s.statusExpr ?? "";
    expect(expr).toMatch(/needs\.watch\.result\s*==\s*'success'/);
    expect(expr).toMatch(/needs\.chain-probe\.result\s*==\s*'success'/);
    expect(expr).toMatch(/&&\s*'ok'\s*\|\|\s*'error'/);
    expect(expr).not.toMatch(/!=/);
    const job = (workflowDoc(FILE).jobs as Record<string, { needs?: string[]; if?: string }>).heartbeat;
    expect([...(job.needs ?? [])].sort()).toEqual(["chain-probe", "watch"]);
    expect(String(job.if)).toContain("always()");
  });

  it("is unrouted until its first apply (two-PR rule): an unrouted-map entry, not a monitor_ids element", () => {
    const alerts = readFileSync(
      resolve(__dirname, "../../../infra/sentry/cron-monitor-alerts.tf"),
      "utf-8",
    );
    expect(alerts).toMatch(new RegExp(`^\\s*${LABEL}\\s*=\\s*"route after first apply \\(#\\d+\\)"\\s*$`, "m"));
    expect(alerts).not.toMatch(new RegExp(`sentry_cron_monitor\\.${LABEL}\\.id`));
  });
});

// ---------------------------------------------------------------------------
// Credential Broker PR-3d3b Part 1 (#13946, #11637): scheduled-egress-injector-watch.yml.
// Pins the Obligations 9 & 11 read-only watcher's Sentry cron monitor: slug,
// exact crontab parity, measured daily lateness margin, schedule-only terminal
// heartbeat job reading `needs.watch.result`, and its routing into cron-monitor-failure
// after PR 1's first apply (PR-3d remainder PR 2).
// ---------------------------------------------------------------------------
describe("scheduled-egress-injector-watch monitor (PR-3d3b Part 1, #13946)", () => {
  const SLUG = "scheduled-egress-injector-watch";
  const FILE = `${SLUG}.yml`;
  const LABEL = "scheduled_egress_injector_watch";

  function monitorBlock(tf: string): string {
    const m = tf.match(
      new RegExp(`^resource\\s+"sentry_cron_monitor"\\s+"${LABEL}"\\s*\\{([\\s\\S]*?)^\\}`, "m"),
    );
    return m ? m[1] : "";
  }

  it("declares the monitor under its label with the workflow's slug", () => {
    const block = monitorBlock(readFileSync(MONITORS_TF, "utf-8"));
    expect(block, `sentry_cron_monitor.${LABEL} missing`).not.toBe("");
    expect(block).toMatch(new RegExp(`\\n\\s*name\\s*=\\s*"${SLUG}"\\s*\\n`));
    expect(block).toMatch(/\n\s*timezone\s*=\s*"UTC"\s*\n/);
    expect(block).toMatch(/\n\s*failure_issue_threshold\s*=\s*1\s*\n/);
  });

  it("the monitor crontab equals the workflow's single cron string exactly", () => {
    const crons = workflowCrons(FILE);
    expect(crons).toHaveLength(1);
    expect(monitorCrontabBySlug(readFileSync(MONITORS_TF, "utf-8")).get(SLUG)).toBe(crons[0]);
  });

  it("the margin absorbs the measured lateness (18.5 h max) and stays under the daily interval", () => {
    const tf = readFileSync(MONITORS_TF, "utf-8");
    const margin = monitorFieldBySlug(tf, SLUG, "checkin_margin_minutes");
    expect(margin).toBeDefined();
    expect(margin!).toBeGreaterThanOrEqual(1110 + 15);
    expect(margin!).toBeLessThan(1440);
  });

  it("the heartbeat is the terminal step of a schedule-only `needs: [watch]` job", () => {
    const steps = heartbeatSteps().filter((s) => s.file === FILE);
    expect(steps).toHaveLength(1);
    const [s] = steps;
    expect(s.job).toBe("heartbeat");
    expect(s.monitorSlug).toBe(SLUG);
    expect(s.isLastInJob).toBe(true);
    expect(s.continueOnError).toBe(true);
    expect(s.ifExpr ?? "").toContain("always()");
    const expr = s.statusExpr ?? "";
    expect(expr).toMatch(/needs\.watch\.result\s*==\s*'success'/);
    expect(expr).toMatch(/&&\s*'ok'\s*\|\|\s*'error'/);
    expect(expr).not.toMatch(/!=/);
    const job = (workflowDoc(FILE).jobs as Record<string, { needs?: string[]; if?: string }>).heartbeat;
    expect(job.needs).toEqual(["watch"]);
    expect(job.if).toBe("always() && github.event_name == 'schedule'");
  });

  /**
   * HCL text with `/* *\/` spans blanked (newlines kept) and `#` / `//` line comments dropped, outside
   * double-quoted strings. A quoted string never spans a newline, so a stray `"` in heredoc text ends at
   * its line. An unterminated block comment swallows the rest of the file (fails closed). The exported
   * terraform-hcl-blocks stripHclComments keeps string state across newlines, so it is not reused here.
   */
  function stripHclComments(src: string): string {
    let out = "";
    let i = 0;
    let inStr = false;
    while (i < src.length) {
      const c = src[i];
      if (inStr) {
        out += c;
        if (c === "\\" && i + 1 < src.length && src[i + 1] !== "\n") {
          out += src[i + 1];
          i += 2;
          continue;
        }
        if (c === '"' || c === "\n") inStr = false;
        i++;
        continue;
      }
      if (c === '"') {
        inStr = true;
        out += c;
        i++;
      } else if (c === "/" && src[i + 1] === "*") {
        const end = src.indexOf("*/", i + 2);
        const span = end < 0 ? src.slice(i) : src.slice(i, end + 2);
        out += span.replace(/[^\n]/g, " ");
        i += span.length;
      } else if (c === "#" || (c === "/" && src[i + 1] === "/")) {
        while (i < src.length && src[i] !== "\n") i++;
      } else {
        out += c;
        i++;
      }
    }
    return out;
  }

  /** The text between the bracket at `open` and its balanced close (single-line strings skipped), or null if unbalanced. */
  function balancedBody(src: string, open: number): string | null {
    let depth = 0;
    let inStr = false;
    for (let i = open; i < src.length; i++) {
      const c = src[i];
      if (inStr) {
        if (c === "\\" && src[i + 1] !== "\n") i++;
        else if (c === '"' || c === "\n") inStr = false;
        continue;
      }
      if (c === '"') inStr = true;
      else if (c === "{" || c === "[") depth++;
      else if (c === "}" || c === "]") {
        depth--;
        if (depth === 0) return src.slice(open + 1, i);
      }
    }
    return null;
  }

  /**
   * Routing state of `label` in cron-monitor-alerts.tf text, comments stripped first: `idsBody` is the
   * `monitor_ids` list of `sentry_alert.cron_monitor_failure` ONLY (another alert's list does not count),
   * `routed` counts exact `sentry_cron_monitor.<label>.id` elements in it, and `unroutedEntry` says whether
   * `local.cron_monitor_alert_unrouted` (brace-balanced, so an empty `{}` map reads as empty) keys the label.
   */
  function cronFailureRouting(tf: string, label: string) {
    const src = stripHclComments(tf);
    const res = /^resource\s+"sentry_alert"\s+"cron_monitor_failure"\s*\{/m.exec(src);
    const resBody = res ? balancedBody(src, res.index + res[0].length - 1) : null;
    const ids = resBody === null ? null : /\bmonitor_ids\s*=\s*\[/.exec(resBody);
    const idsBody = resBody === null || ids === null ? null : balancedBody(resBody, ids.index + ids[0].length - 1);
    const um = /\bcron_monitor_alert_unrouted\s*=\s*\{/.exec(src);
    const unroutedBody = um === null ? null : balancedBody(src, um.index + um[0].length - 1);
    return {
      idsBody,
      routed:
        idsBody === null
          ? 0
          : idsBody.split(/[\n,]/).filter((e) => e.trim() === `sentry_cron_monitor.${label}.id`).length,
      unroutedBody,
      unroutedEntry:
        unroutedBody !== null && new RegExp(`(?:^|[{,])\\s*"?${label}"?\\s*=`, "m").test(unroutedBody),
    };
  }

  const ALERTS_TF = resolve(__dirname, "../../../infra/sentry/cron-monitor-alerts.tf");
  const ROUTED_LINE = `    sentry_cron_monitor.${LABEL}.id,\n`;

  it("is routed after its first apply (two-PR rule, PR 2): one monitor_ids element, no unrouted-map entry", () => {
    const r = cronFailureRouting(readFileSync(ALERTS_TF, "utf-8"), LABEL);
    expect(r.idsBody, "sentry_alert.cron_monitor_failure monitor_ids block missing").not.toBeNull();
    // Non-null: the expect above throws first when idsBody is null.
    expect(r.idsBody!).toMatch(/sentry_cron_monitor\.\w+\.id\s*,/); // non-vacuity: the list has elements
    expect(r.routed).toBe(1);
    // The map must exist (it may be empty once every monitor is routed); it must not key this label.
    expect(r.unroutedBody, "local.cron_monitor_alert_unrouted block missing").not.toBeNull();
    expect(r.unroutedEntry).toBe(false);
  });

  it("the routing read ignores comments, other alerts' monitor_ids and an empty unrouted map", () => {
    const real = readFileSync(ALERTS_TF, "utf-8");
    expect(real.includes(ROUTED_LINE), "fixture anchor: the routed line moved").toBe(true);
    const comment = (repl: string) => real.replace(ROUTED_LINE, repl);
    // Block comment, one line and multi-line: unrouted.
    expect(cronFailureRouting(comment(`    /* sentry_cron_monitor.${LABEL}.id, */\n`), LABEL).routed).toBe(0);
    expect(cronFailureRouting(comment(`    /*\n    sentry_cron_monitor.${LABEL}.id,\n    */\n`), LABEL).routed).toBe(0);
    // `#` and `//` line comments: unrouted.
    expect(cronFailureRouting(comment(`    # sentry_cron_monitor.${LABEL}.id,\n`), LABEL).routed).toBe(0);
    expect(cronFailureRouting(comment(`    // sentry_cron_monitor.${LABEL}.id,\n`), LABEL).routed).toBe(0);
    // A duplicate element counts twice.
    expect(cronFailureRouting(comment(ROUTED_LINE + ROUTED_LINE), LABEL).routed).toBe(2);
    // Moved into a different sentry_alert placed before cron_monitor_failure: unrouted there.
    const decoy = `resource "sentry_alert" "decoy" {\n  monitor_ids = [\n${ROUTED_LINE}  ]\n}\n\n`;
    const moved = comment("").replace(/^resource "sentry_alert" "cron_monitor_failure"/m, `${decoy}$&`);
    expect(moved).toContain(decoy);
    expect(cronFailureRouting(moved, LABEL).routed).toBe(0);
    // The empty unrouted map (every monitor routed) reads as present and empty, not missing.
    const emptied = real.replace(/cron_monitor_alert_unrouted\s*=\s*\{[\s\S]*?\n {2}\}\n/, "cron_monitor_alert_unrouted = {}\n");
    expect(emptied).toContain("cron_monitor_alert_unrouted = {}\n");
    const e = cronFailureRouting(emptied, LABEL);
    expect(e.unroutedBody).toBe("");
    expect(e.unroutedEntry).toBe(false);
    expect(e.routed).toBe(1);
    // A live unrouted entry is seen; a commented-out one (`#` or `/* */`) is not.
    const withEntry = (line: string) => emptied.replace("cron_monitor_alert_unrouted = {}", `cron_monitor_alert_unrouted = {\n${line}\n  }`);
    expect(cronFailureRouting(withEntry(`    ${LABEL} = "route after first apply (#1)"`), LABEL).unroutedEntry).toBe(true);
    expect(cronFailureRouting(withEntry(`    # ${LABEL} = "route after first apply (#1)"`), LABEL).unroutedEntry).toBe(false);
    expect(cronFailureRouting(withEntry(`    /* ${LABEL} = "x" */`), LABEL).unroutedEntry).toBe(false);
    // A second key on one line is an entry.
    expect(cronFailureRouting(withEntry(`    foo = "x", ${LABEL} = "y (#1)"`), LABEL).unroutedEntry).toBe(true);
    // A heredoc line with an odd count of `"`, just before the resource, does not carry string state into a
    // block comment inside it; the same heredoc before the live routed line still reads routed.
    const withHeredoc = (tf: string) =>
      tf.replace(/^resource "sentry_alert" "cron_monitor_failure"/m, `locals {\n  note = <<-EOT\n    a 5" screen\n  EOT\n}\n\n$&`);
    const hidden = withHeredoc(comment(`    /*\n    sentry_cron_monitor.${LABEL}.id,\n    */\n`));
    expect(hidden).toContain('a 5" screen');
    expect(cronFailureRouting(hidden, LABEL).idsBody).not.toBeNull();
    expect(cronFailureRouting(hidden, LABEL).routed).toBe(0);
    expect(cronFailureRouting(withHeredoc(real), LABEL).routed).toBe(1);
    // Inside the resource body too: the bracket match does not stay in string state past the heredoc line.
    const inBody = real.replace(/^resource "sentry_alert" "cron_monitor_failure" \{\n/m, `$&  note = <<-EOT\n    a 5" screen\n  EOT\n`);
    expect(inBody).toContain('a 5" screen');
    expect(cronFailureRouting(inBody, LABEL).routed).toBe(1);
  });
});
