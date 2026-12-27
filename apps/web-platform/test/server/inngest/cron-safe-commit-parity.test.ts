// #5091 — self-discovering parity guard for the bot-cron safe-commit invariants.
//
// Static per-file test lists rot (the next producer is never added), so this
// guard walks server/inngest/functions/ at run time (readdirSync pattern per
// learning 2026-06-07-self-discovering-parity-guard-for-cross-producer-drift)
// and enforces four mechanical invariants:
//
//   1. NO cron/event source (nor the containment hook) contains a blanket
//      git-add literal — comments included, so keep new code comments clear
//      of the literals.
//   2. The migrated crons import + call safeCommitAndPr AND carry the
//      platform-persistence prompt anchor (minimum-bound, not exact-count:
//      an exact count makes every future migration fail this test for no
//      signal).
//   3. Tier-2 restoration constraint: a migrated cron's CRON_BASH_ALLOWLISTS
//      entry (if present) must NOT re-arm prompt-side persistence verbs —
//      the handler owns persistence now. A restoration that re-adds
//      git add/commit/push or gh pr create/merge fails CI here instead of
//      relying on a PR-body memo (the #5026 sequencing hazard).
//   4. Exempt list (explicit, with rationale): permanently two entries since
//      #5111 emptied the migration backlog — roadmap-review (live Tier-1;
//      guarded by the hook's blanket-staging deny set) and bug-fixer (the
//      fix-issue skill owns its commit step). See ADR-054.

import { readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { describe, expect, it } from "vitest";
import { CRON_BASH_ALLOWLISTS } from "@/server/inngest/functions/_cron-claude-eval-substrate";
import { TIER2_DEFERRED_CRONS } from "@/server/inngest/functions/_cron-shared";

const FUNCTIONS_DIR = resolve(__dirname, "../../../server/inngest/functions");
const HOOK_PATH = resolve(__dirname, "../../../server/inngest/cron-bash-allowlist-hook.mjs");

// Claude-spawn crons migrated to handler-side persistence (#5091 + #5111).
// Full invariant-2 assertions apply: these have a prompt (PERSISTENCE anchor)
// and a spawn result (the heartbeatOk gate).
const MIGRATED_PROMPT = [
  "cron-seo-aeo-audit.ts",
  "cron-content-generator.ts",
  "cron-growth-execution.ts",
  "cron-campaign-calendar.ts",
  "cron-growth-audit.ts",
  "cron-community-monitor.ts",
  "cron-competitive-analysis.ts",
  "cron-architecture-diagram-sync.ts",
];

// Pure-TS data-refresh pipelines migrated by #5111. No claude spawn → no
// prompt and no heartbeatOk gate, so invariant 2's prompt-anchor/gate
// assertions are unsatisfiable by construction; this cohort asserts
// import + call + no private spawnGitChecked staging instead.
const MIGRATED_HANDLER = [
  "cron-weekly-analytics.ts",
  "cron-compound-promote.ts",
  "cron-content-publisher.ts",
  "cron-content-vendor-drift.ts",
  "cron-rule-prune.ts",
];

const MIGRATED_ALL = [...MIGRATED_PROMPT, ...MIGRATED_HANDLER];

// Permanent exemptions (ADR-054) — each with a rationale. This list must
// NOT grow without an ADR-054 amendment.
const EXEMPT: Record<string, string> = {
  // Live Tier-1: model improvises git within its bash allowlist; the hook's
  // blanket-staging deny set + the prompt STAGING RULE are its guard:
  "cron-roadmap-review.ts": "hook-guarded Tier-1 self-commit",
  // Skill-mediated: commit step lives in plugins/soleur/skills/fix-issue
  // (scoped add since #5091), not in the prompt:
  "cron-bug-fixer.ts": "fix-issue skill owns the commit step (scoped add)",
};

// Read-only probe crons (#5674) — a third class beyond MIGRATED/EXEMPT.
// `cron-anthropic-credit-probe.ts` does NO git and opens NO PR (it pages a
// Sentry heartbeat from a 1-token Anthropic canary call), so the safe-commit
// invariant does not apply: it is neither migrated (nothing to route through
// safeCommitAndPr) nor exempt (exemption is for crons that DO self-commit).
// `cron-anthropic-cost-report.ts` (ADR-107) is the same class — it reads the
// Anthropic Admin cost_report API and emits a `SOLEUR_CLAUDE_COST_DAILY` marker,
// holding no git and opening no PR. `cron-keyward-deploy-watch.ts` (#13620, ADR-341) is the
// same class: GETs against the Cloudflare API with a Read-only token and the keyward source
// at main, then Sentry. `cron-repo-binding-recheck.ts` (#14378, Ref #13980) is the same
// class: read-only Supabase and customer GitHub App checks emitting counts-only summaries and
// a Sentry heartbeat, holding no git and opening no PR. All four are covered by invariant 1's directory
// walk (carry no blanket git-add) and need no MIGRATED/EXEMPT entry. Documented
// here so the cron-tier2-parity sibling-set sweep sees this dependent
// acknowledged when EXPECTED_CRON_FUNCTIONS grows with a new read-only probe.
const READ_ONLY_PROBES = [
  "cron-anthropic-credit-probe.ts",
  "cron-anthropic-cost-report.ts",
  "cron-keyward-deploy-watch.ts",
  "cron-repo-binding-recheck.ts",
];

// Dispatch-hybrid crons (#5872 acknowledgment) — a fourth implicit class beyond
// MIGRATED/EXEMPT/READ_ONLY_PROBES. `cron-dev-migration-drift`, `cron-terraform-drift`,
// `cron-domain-model-drift`, `cron-inngest-config-drift` (#6780, event-only/dormant)
// and `cron-sentry-alert-drift` (#7650 Phase 2 — the §2.9 Sentry-alert drift
// detector, same shape as cron-terraform-drift)
// are SCHEDULERS ONLY: the dispatcher mints a
// short-lived installation token and POSTs a `workflow_dispatch`, holding no git
// and opening no PR (the git-touching / issue-filing work runs in the ephemeral
// GHA executor, not the Node dispatcher). Like READ_ONLY_PROBES the safe-commit
// invariant does not apply — they carry no persistence path — so they need no
// list entry and are covered by invariant 1's directory walk. Documented here so
// the cron-tier2-parity sibling-set sweep sees this dependent acknowledged when
// EXPECTED_CRON_FUNCTIONS grows with a new dispatch-hybrid cron. `cron-action-
// required-sla` (#6831) is the same class — it enumerates the action-required
// backlog and fans out `sla/issue.process` events to a worker that mutates issue
// labels/state via the GitHub API, holding no git and opening no PR; the
// safe-commit invariant does not apply and it needs no MIGRATED/EXEMPT entry
// (covered by invariant 1's directory walk).
//
// `cron-machinery-drain` (ADR-216) is the same dispatch-hybrid class: it mints
// a short-lived installation token (narrowed to actions:write +
// repositories:[soleur] — the production-proven sibling shape, #13096) and
// POSTs a `workflow_dispatch` to scheduled-machinery-drain.yml, so the weekly
// issue-flow measurement and the drain itself run in the ephemeral GHA executor
// while the Node dispatcher holds no git and opens no PR. The safe-commit
// invariant does not apply, it needs no MIGRATED/EXEMPT entry, and it is covered
// by invariant 1's directory walk. Acknowledged here so the cron-tier2-parity
// sibling-set sweep sees this dependent when EXPECTED_CRON_FUNCTIONS grows.
//
// `cron-supabase-watchdog-dispatch` (#9168) is the same dispatch-hybrid class:
// it mints a short-lived installation token (narrowed to actions:write +
// repositories:[soleur]) and POSTs a `workflow_dispatch` to
// scheduled-supabase-watchdog.yml. The Node dispatcher holds no git, opens no
// PR and carries NO Supabase credential — the restart's prod write runs in the
// ephemeral GHA executor. The safe-commit invariant does not apply, it needs no
// MIGRATED/EXEMPT entry, and it is covered by invariant 1's directory walk.
// Acknowledged here per the sibling-set convention.
//
// `cron-actions-queue-health-dispatch` (#9273) is the same dispatch-hybrid
// class: mints a token narrowed to `actions:write` + repositories:[soleur]
// and POSTs `workflow_dispatch` to scheduled-actions-queue-health.yml — no
// git, no PR, covered by invariant 1's directory walk.
// `cron-merge-queue-stall-dispatch` (#9482) is the same dispatch-hybrid
// class: a token narrowed to `actions:write` + repositories:[soleur], one
// `workflow_dispatch` POST to merge-queue-stall-check.yml plus a read-only
// runs-list GET for the executor-visibility check (#9513), no git, no PR,
// covered by invariant 1's directory walk.
// `cron-bot-pr-reaper` (#9274) is the `cron-action-required-sla` class: it
// mutates PR/issue state through the GitHub API (update-branch, dedup issue
// create/close) on a narrowed App token, holding no git and opening no PR —
// the safe-commit invariant does not apply. Both acknowledged here so the
// cron-tier2-parity sibling-set sweep sees this dependent when
// EXPECTED_CRON_FUNCTIONS grows.
// `cron-approval-expiry` (#4672, ADR-309) is the `cron-bot-pr-reaper` class: one `sweep_approvals()` RPC through the
// service client plus generic notifications, holding no git and opening no PR — the safe-commit invariant does not
// apply and it needs no MIGRATED/EXEMPT entry (covered by invariant 1's directory walk). Acknowledged here so the
// cron-tier2-parity sibling-set sweep sees this dependent when EXPECTED_CRON_FUNCTIONS grows.
// `cron-git-data-erasure-redrive` (#8211 PR-B2) is the `cron-approval-expiry` class: it claims rows from the pending-erasure
// ledger through service-role RPCs and calls the git-data host removal, holding no git and opening no PR — the safe-commit
// invariant does not apply and it needs no MIGRATED/EXEMPT entry (covered by invariant 1's directory walk). Acknowledged
// here so the cron-tier2-parity sibling-set sweep sees this dependent when EXPECTED_CRON_FUNCTIONS grows.

// #6657: cron-gh-pages-cert-reissue is a fifth class — an EVENT-TRIGGERED
// live-infra remediation. It flips CF DNS proxy state + re-orders the GitHub
// Pages cert via the App token, but it holds NO git and opens NO PR (no
// safeCommitAndPr path). Like the read-only
// probes + dispatch-hybrids, the safe-commit invariant does not apply — it needs
// no MIGRATED/EXEMPT entry and is covered by invariant 1's directory walk.
// Acknowledged here so the cron-tier2-parity sibling-set sweep sees this
// dependent when EXPECTED_CRON_FUNCTIONS grows with a new event-triggered cron.
// The daily poll cron that used to sit beside it (`cron-gh-pages-cert-state`) was
// deleted in #9303; that shrinks EXPECTED_CRON_FUNCTIONS and needs no list edit
// here, because it was never named in any of the lists above.

const cronFiles = readdirSync(FUNCTIONS_DIR).filter((f) =>
  /^(cron|event)-.*\.ts$/.test(f),
);

describe("safe-commit parity — read-only probe crons own no persistence path", () => {
  it.each(READ_ONLY_PROBES.map((f) => [f]))(
    "%s exists, does not import safeCommitAndPr, and is not EXEMPT-listed",
    (file) => {
      expect(cronFiles).toContain(file);
      const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
      expect(src).not.toMatch(/safeCommitAndPr\(\{/);
      expect(EXEMPT[file]).toBeUndefined();
    },
  );
});

describe("safe-commit parity — invariant 1: no blanket git-add literal anywhere", () => {
  it.each(cronFiles.map((f) => [f]))("%s carries no blanket-add literal", (file) => {
    const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
    expect(src).not.toContain("git add -A");
    expect(src).not.toContain("git add --all");
    expect(src).not.toContain("git add -u");
    expect(src).not.toContain("git add .");
  });

  it("the containment hook itself carries no blanket-add literal (comments included)", () => {
    const src = readFileSync(HOOK_PATH, "utf-8");
    expect(src).not.toContain("git add -A");
    expect(src).not.toContain("git add --all");
    expect(src).not.toContain("git add -u");
  });
});

describe("safe-commit parity — invariant 2: migrated crons route through safeCommitAndPr", () => {
  it("discovers the migrated crons and keeps MIGRATED/EXEMPT disjoint", () => {
    for (const f of MIGRATED_ALL) {
      expect(cronFiles).toContain(f);
      expect(EXEMPT[f]).toBeUndefined();
    }
    // The two cohorts must not overlap (a cron is prompt-gated XOR pure-TS).
    for (const f of MIGRATED_PROMPT) {
      expect(MIGRATED_HANDLER).not.toContain(f);
    }
    // EXEMPT files must not CALL safeCommitAndPr (importing the shared
    // enableAutoMergeSquash, as cron-bug-fixer does, is fine) — a migrated
    // cron left in EXEMPT silently skips invariants 2-3 (review P2).
    for (const f of Object.keys(EXEMPT)) {
      const src = readFileSync(join(FUNCTIONS_DIR, f), "utf-8");
      expect(src, `${f} calls safeCommitAndPr but sits in EXEMPT — move it to MIGRATED`).not.toMatch(
        /safeCommitAndPr\(\{/,
      );
    }
  });

  it.each(MIGRATED_PROMPT.map((f) => [f]))(
    "%s routes through safeCommitAndPr behind the issue-verified gate",
    (file) => {
      const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
      // Import may grow more named members (bug-fixer pattern) — assert
      // module + call, not exact formatting.
      expect(src).toContain('from "./_cron-safe-commit"');
      expect(src).toMatch(/safeCommitAndPr\(\{/);
      expect(src).toContain("PERSISTENCE: Do NOT run git add");
      // Plan AC5: the persistence step MUST be gated on issue-verified
      // output AND not-timed-out — a regression to `spawnResult.ok` (the
      // #4747 hazard) or a dropped timeout clause turns this red.
      expect(src).toMatch(
        /if \(heartbeatOk && !spawnResult\.abortedByTimeout\) \{[\s\S]{0,800}?safeCommitAndPr\(\{/,
      );
      // The prompt must not retain a prompt-side commit block.
      expect(src).not.toContain("MANDATORY FINAL STEP");
    },
  );

  it.each(MIGRATED_HANDLER.map((f) => [f]))(
    "%s (pure-TS pipeline) routes through safeCommitAndPr with no private staging copy",
    (file) => {
      const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
      expect(src).toContain('from "./_cron-safe-commit"');
      expect(src).toMatch(/safeCommitAndPr\(\{/);
      // The #5111 migration deleted each file's private spawnGitChecked
      // staging/commit/push/PR pipeline — its return is a regression.
      expect(src).not.toContain("spawnGitChecked");
    },
  );
});

describe("safe-commit parity — invariant 3: Tier-2 restoration must not re-arm prompt-side persistence", () => {
  const PERSISTENCE_PREFIXES = [
    "git add",
    "git commit",
    "git push",
    "gh pr create",
    "gh pr merge",
  ];

  it("canary: the allowlist key shape matches real CRON_BASH_ALLOWLISTS keys", () => {
    // If the cronName derivation below ever drifts from the map's key
    // format, invariant 3 would silently no-op forever (review P3) — this
    // canary pins the shape against the one key that exists today.
    expect(Object.keys(CRON_BASH_ALLOWLISTS)).toContain("cron-roadmap-review");
  });

  it.each(MIGRATED_ALL.map((f) => [f]))(
    "%s allowlist (if present) excludes persistence verbs",
    (file) => {
      const cronName = file.replace(/\.ts$/, "");
      const allowlist = CRON_BASH_ALLOWLISTS[cronName];
      if (!allowlist) return; // not restored yet — nothing to assert
      for (const prefix of PERSISTENCE_PREFIXES) {
        const offending = allowlist.filter((entry) => entry.startsWith(prefix));
        expect(
          offending,
          `${cronName} is migrated to handler-side persistence; its bash allowlist must not re-arm "${prefix}"`,
        ).toEqual([]);
      }
    },
  );
});

describe("safe-commit parity — invariant 4: every PR-persisting cron is migrated or exempt", () => {
  // A cron "persists" when its source stages files (prompt shell or
  // handler-side git add). Detection is the staging verb itself — scoped
  // forms included — so a NEW cron that adds any commit pathway must either
  // migrate to safeCommitAndPr or document an exemption here.
  const stagesFiles = (src: string): boolean =>
    /git add /.test(src) || /spawnGitChecked\(\s*\[\s*"add"/.test(src) || /\["add",/.test(src);

  it("classifies every cron with a staging pathway", () => {
    const unaccounted: string[] = [];
    for (const file of cronFiles) {
      const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
      if (!stagesFiles(src)) continue;
      if (MIGRATED_ALL.includes(file)) continue;
      if (EXEMPT[file]) continue;
      unaccounted.push(file);
    }
    expect(
      unaccounted,
      "new cron with a staging pathway: migrate it to safeCommitAndPr or add a rationale to EXEMPT",
    ).toEqual([]);
  });

  // Migration is a CONSTRAINT, not a terminal state: a migrated cron that
  // re-grows its own staging pathway alongside the helper call would slip
  // every other invariant (invariant 1 matches contiguous literals only;
  // invariant 2 HANDLER checks the spawnGitChecked identifier only). The
  // helper must be a migrated cron's ONLY staging pathway. The prompt
  // cohort's PERSISTENCE directive is comma-delimited ("git add,") so it
  // does not trip the /git add / trailing-space detector.
  it.each(MIGRATED_ALL.map((f) => [f]))(
    "%s has no staging pathway outside safeCommitAndPr",
    (file) => {
      const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
      expect(
        stagesFiles(src),
        `${file} is migrated but carries its own staging pathway — route it through safeCommitAndPr`,
      ).toBe(false);
    },
  );
});

// #5199 — restore the 7 mergeMode:"auto" Tier-2-deferred crons. Each is now a
// Tier-1, hook-contained PR-flow cron: a finite CRON_BASH_ALLOWLISTS entry,
// ABSENT from TIER2_DEFERRED_CRONS, minting the DEFAULT_CRON_TOKEN_PERMISSIONS
// (contents/issues/pull_requests:write — they push + open PRs via
// safeCommitAndPr) scoped to [REPO_NAME]. Only cron-bug-fixer stays deferred.
const RESTORED_AUTO_CRONS = [
  "cron-growth-audit",
  "cron-growth-execution",
  "cron-competitive-analysis",
  "cron-seo-aeo-audit",
  "cron-content-generator",
  "cron-campaign-calendar",
  "cron-community-monitor",
] as const;

describe("#5199 — restored auto-crons: parity (allowlisted AND not deferred)", () => {
  it.each(RESTORED_AUTO_CRONS.map((c) => [c]))(
    "%s IS a CRON_BASH_ALLOWLISTS key AND ABSENT from TIER2_DEFERRED_CRONS",
    (cronName) => {
      expect(Object.keys(CRON_BASH_ALLOWLISTS)).toContain(cronName);
      expect(TIER2_DEFERRED_CRONS.has(cronName)).toBe(false);
    },
  );

  it("TIER2_DEFERRED_CRONS is EMPTY — all Tier-2 crons restored (#5199)", () => {
    expect([...TIER2_DEFERRED_CRONS]).toEqual([]);
  });
});

// #5199 (final) — restore cron-bug-fixer, the LAST Tier-2-deferred cron. Unlike
// the 7 auto-crons above, bug-fixer's commit step lives in the fix-issue SKILL
// (NOT safeCommitAndPr), so it stays in EXEMPT and its CRON_BASH_ALLOWLISTS entry
// legitimately carries git/gh-pr persistence verbs. It mints
// DEFAULT_CRON_TOKEN_PERMISSIONS scoped to [REPO_NAME] (a write-capable token —
// ISSUE_CREATOR's contents:read would 403 the push).
describe("#5199 — restored cron-bug-fixer: parity (allowlisted AND not deferred)", () => {
  it("cron-bug-fixer IS a CRON_BASH_ALLOWLISTS key AND ABSENT from TIER2_DEFERRED_CRONS", () => {
    expect(Object.keys(CRON_BASH_ALLOWLISTS)).toContain("cron-bug-fixer");
    expect(TIER2_DEFERRED_CRONS.has("cron-bug-fixer")).toBe(false);
  });

  it("cron-bug-fixer.ts mints DEFAULT_CRON_TOKEN_PERMISSIONS scoped to [REPO_NAME] (not ISSUE_CREATOR)", () => {
    const src = readFileSync(join(FUNCTIONS_DIR, "cron-bug-fixer.ts"), "utf-8");
    expect(src).toContain("permissions: DEFAULT_CRON_TOKEN_PERMISSIONS");
    expect(src).toMatch(/repositories:\s*\[REPO_NAME\]/);
    // bug-fixer pushes + opens PRs via the SKILL — it must NOT use the
    // issue-creator preset (contents:read), which would 403 the push.
    expect(src).not.toContain("ISSUE_CREATOR_CRON_TOKEN_PERMISSIONS");
  });

  it("cron-bug-fixer.ts stays in EXEMPT (SKILL owns the commit, not safeCommitAndPr)", () => {
    expect(EXEMPT["cron-bug-fixer.ts"]).toBeDefined();
    expect(MIGRATED_ALL).not.toContain("cron-bug-fixer.ts");
  });

  it("cron-bug-fixer allowlist contains no entry beginning with 'gh api' (F4a)", () => {
    const allowlist = CRON_BASH_ALLOWLISTS["cron-bug-fixer"];
    expect(allowlist).toBeDefined();
    const offending = (allowlist ?? []).filter((entry) =>
      entry.startsWith("gh api"),
    );
    expect(
      offending,
      "cron-bug-fixer: arbitrary-method 'gh api' defeats the exfil defense (F4a)",
    ).toEqual([]);
  });
});

// #13096 — cron-machinery-drain joins the narrowed dispatch-hybrid shape its
// siblings already prove in production: the only call is the workflow_dispatch
// POST, which needs actions:write and nothing else. toContain on the exact
// object literal, not a looser match — a widened permission set is the defect
// this pins against.
describe("cron-machinery-drain: token mint narrowed to actions:write (dispatch-only)", () => {
  it("cron-machinery-drain.ts mints actions:write scoped to [REPO_NAME]", () => {
    const src = readFileSync(
      join(FUNCTIONS_DIR, "cron-machinery-drain.ts"),
      "utf-8",
    );
    // Anchored inside the mintInstallationToken call itself, fail-closed:
    // either literal satisfied from a comment or unrelated text fails red.
    const mintCall = src.match(/mintInstallationToken\(\{[\s\S]*?\n\s*\}\)/);
    expect(mintCall).not.toBeNull();
    expect(mintCall![0]).toContain('actions: "write"');
    expect(mintCall![0]).toMatch(/repositories:\s*\[REPO_NAME\]/);
  });
});

describe("#5199 — restored auto-crons: token mint narrowed to DEFAULT permissions", () => {
  it.each(RESTORED_AUTO_CRONS.map((c) => [c]))(
    "%s mints DEFAULT_CRON_TOKEN_PERMISSIONS scoped to [REPO_NAME] (not ISSUE_CREATOR)",
    (cronName) => {
      const src = readFileSync(join(FUNCTIONS_DIR, `${cronName}.ts`), "utf-8");
      expect(src).toContain("permissions: DEFAULT_CRON_TOKEN_PERMISSIONS");
      expect(src).toMatch(/repositories:\s*\[REPO_NAME\]/);
      // These 7 push + open PRs via safeCommitAndPr — they must NOT use the
      // issue-creator preset (contents:read), which would 403 the push/PR.
      expect(src).not.toContain("ISSUE_CREATOR_CRON_TOKEN_PERMISSIONS");
    },
  );
});

describe("#5199 — restored auto-crons: no gh-api allowlist entry (F4a)", () => {
  it.each(RESTORED_AUTO_CRONS.map((c) => [c]))(
    "%s allowlist contains no entry beginning with 'gh api'",
    (cronName) => {
      const allowlist = CRON_BASH_ALLOWLISTS[cronName];
      expect(allowlist).toBeDefined();
      const offending = (allowlist ?? []).filter((entry) =>
        entry.startsWith("gh api"),
      );
      expect(
        offending,
        `${cronName}: arbitrary-method 'gh api' defeats the exfil defense (F4a)`,
      ).toEqual([]);
    },
  );
});

describe("#6602 — cron-expenses-verify-by is a non-git dispatch-hybrid cron", () => {
  // The expenses verify_by scheduler mints an installation token and dispatches
  // scheduled-expenses-verify-by.yml; it does NO git operations, so it neither
  // calls safeCommitAndPr nor carries a CRON_BASH_ALLOWLISTS entry, and is not a
  // deferred Tier-2 cron. Acknowledged here so the sibling-set sweep sees this
  // dependent when EXPECTED_CRON_FUNCTIONS grows (cron-tier2-parity set).
  it("has no CRON_BASH_ALLOWLISTS entry and is not Tier-2 deferred", () => {
    expect(CRON_BASH_ALLOWLISTS["cron-expenses-verify-by"]).toBeUndefined();
    expect(TIER2_DEFERRED_CRONS.has("cron-expenses-verify-by")).toBe(false);
  });
});

describe("#8839 — cron-agent-spawn-stale-settle is a non-git DB-write cron", () => {
  // The stale-"Working" backstop sweep settles action_sends rows via the shared
  // agent-on-spawn-settle path and reports stale_working to spawn-dead-letter;
  // it does NO git operations, so it neither calls safeCommitAndPr nor carries
  // a CRON_BASH_ALLOWLISTS entry, and is not a deferred Tier-2 cron.
  // Acknowledged here so the sibling-set sweep sees this dependent when
  // EXPECTED_CRON_FUNCTIONS grows (cron-tier2-parity set).
  it("has no CRON_BASH_ALLOWLISTS entry, is not Tier-2 deferred, and holds no safeCommitAndPr", () => {
    expect(CRON_BASH_ALLOWLISTS["cron-agent-spawn-stale-settle"]).toBeUndefined();
    expect(TIER2_DEFERRED_CRONS.has("cron-agent-spawn-stale-settle")).toBe(false);
    const src = readFileSync(
      join(FUNCTIONS_DIR, "cron-agent-spawn-stale-settle.ts"),
      "utf-8",
    );
    expect(src).not.toMatch(/safeCommitAndPr\(\{/);
  });
});

// ---------------------------------------------------------------------------
// #6750 A1 pin 1 + pin 3 — the cohort pins that survive merge. ADD-ONLY:
// nothing above this line is modified.
// ---------------------------------------------------------------------------
// The roster is DERIVED FROM BEHAVIOUR, not from the MIGRATED_PROMPT literal
// above. MIGRATED_PROMPT is a hand-maintained array, so a 9th cron that calls
// finalizeOutputAwareHeartbeat without being added to it would silently escape
// this gate — and omission is the dangerous direction (see the ADR-126
// amendment: omitting `retryEligible: false` while consuming safeCommitAndPr's
// return value buys an Inngest replay that cannot succeed).
const FINALIZE_CALLERS = cronFiles.filter((f) =>
  /finalizeOutputAwareHeartbeat\(/.test(readFileSync(join(FUNCTIONS_DIR, f), "utf-8")),
);

describe("#6750 A1 pin 1 — every finalizeOutputAwareHeartbeat caller passes retryEligible: false", () => {
  it("discovers the cohort by behaviour and finds a non-trivial roster", () => {
    // Cardinality guard: a filter that silently matched nothing would make
    // every it.each below vacuous (zero cases is a passing suite).
    // EXACT, not a floor: a floor at 8 is already implied by the MIGRATED_PROMPT
    // loop below, so it could only ever mask the 9th member disappearing.
    expect(FINALIZE_CALLERS).toHaveLength(9);
    for (const f of MIGRATED_PROMPT) expect(FINALIZE_CALLERS).toContain(f);
    // The 9th is EXEMPT from liveness but shares the workspace lifecycle, so it
    // carries retryEligible too. Named explicitly so its removal is loud.
    expect(FINALIZE_CALLERS).toContain("cron-roadmap-review.ts");
  });

  it.each(FINALIZE_CALLERS.map((f) => [f]))(
    "%s passes retryEligible: false AT THE CALL SITE",
    (file) => {
      const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
      // ANCHORED, not a bare token. Measured against the reference
      // implementation at the time: the bare token `retryEligible: false`
      // returned 2 (the field AND the mirrored explanatory comment), so a
      // bare-token assertion stays GREEN after the FIELD is deleted — vacuous by
      // construction. (The exact count has since grown with the added comments;
      // the anchored form is what the mutation evidence rests on, not the count.)
      // The leading indent and the trailing comma are both load-bearing: only
      // an object-literal property can produce them, and a comment line cannot.
      // Bound to the call site, not the file. A whole-file match is satisfied by
      // the flag migrating into ANY object literal — including an indented line
      // inside one of the large backtick prompt templates — while the finalize
      // call silently loses it.
      const calls = [...src.matchAll(/finalizeOutputAwareHeartbeat\(\{([\s\S]*?)\n {4}\}\)/g)];
      expect(calls.length, `${file}: could not parse the finalize call — gate DISENGAGED`).toBeGreaterThan(0);
      for (const [, body] of calls) {
        expect(body, `${file}: a finalizeOutputAwareHeartbeat call omits retryEligible`).toMatch(
          /^\s+retryEligible: false,$/m,
        );
      }
    },
  );
});

// A1 pin 3 — the class table is single-sourced in scripts/cron-artifact-age.sh.
// Without this, the shell detector's `class` column and the handlers' compiled
// class arms are two independent rosters that drift silently — which is exactly
// how cron-content-generator came to be classified A in the detector while its
// prompt carries two no-artifact stop paths (ADR-126 amendment, R3).
describe("#6750 A1 pin 3 — the shell class table matches the handlers' class arms", () => {
  const AGE_SCRIPT = resolve(__dirname, "../../../../../scripts/cron-artifact-age.sh");

  /** name -> "A" | "B", parsed from the detector's pipe-delimited producer table. */
  const shellClasses = (): Map<string, string> => {
    const out = new Map<string, string>();
    for (const line of readFileSync(AGE_SCRIPT, "utf-8").split("\n")) {
      // name|cron_expr|interval_days|class|anchor_regex
      const m = /^(cron-[a-z-]+)\|[^|]*\|[^|]*\|([AB])\|/.exec(line);
      if (m) out.set(m[1], m[2]);
    }
    return out;
  };

  it("parses a non-empty table (guards against a silent regex/format drift)", () => {
    const t = shellClasses();
    expect(t.size).toBeGreaterThanOrEqual(9);
  });

  it("classifies cron-content-generator as B — it has two prompt-mandated no-artifact exits (R3)", () => {
    // A near-miss pin on the ONE row this PR corrects. Under the old value (A)
    // a legitimate no-topic / failed-citations run would false-RED the monitor.
    expect(shellClasses().get("cron-content-generator")).toBe("B");
  });

  // F6 — the `class` column was single-sourced; `anchor_regex` was not, and it
  // is the more load-bearing of the two: the freshness probe's soundness AND the
  // detector's staleness measurement both rest on it. A handler renaming its
  // COMMIT_MESSAGE updates its own probe automatically and silently desyncs the
  // detector, which then pages at 22d for a healthy producer.
  it("each handler's COMMIT_MESSAGE matches the detector's anchor_regex column", () => {
    const rows = new Map<string, string>();
    for (const line of readFileSync(AGE_SCRIPT, "utf-8").split("\n")) {
      const m = /^(cron-[a-z-]+)\|[^|]*\|[^|]*\|[AB]\|(.+)$/.exec(line);
      if (m) rows.set(m[1], m[2]);
    }
    let checked = 0;
    for (const file of MIGRATED_PROMPT) {
      const name = file.replace(/\.ts$/, "");
      const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
      const cm = /^const COMMIT_MESSAGE = "([^"]+)";$/m.exec(src);
      if (!cm) continue; // community-monitor predates the const; covered by its own suite
      const anchor = rows.get(name);
      expect(anchor, `${name} missing from cron-artifact-age.sh`).toBeDefined();
      // The shell column is an ERE anchored at ^; unescape it and require it to
      // be a prefix of what the handler actually commits.
      const unescaped = anchor!.replace(/^\^/, "").replace(/\\([().])/g, "$1");
      expect(
        cm[1].startsWith(unescaped),
        `${name}: handler commits "${cm[1]}" but the detector anchors on "${anchor}"`,
      ).toBe(true);
      checked += 1;
    }
    expect(checked).toBe(7);
  });

  // F5 — the constant alone pins NOTHING about behaviour. What actually differs
  // by class is the presence of the `no-changes` -> GREEN arm, and that arm is
  // hand-written and structurally unlinked to PRODUCER_CLASS: deleting it from a
  // Class B handler, or adding it to a Class A handler, left the constant, the
  // shell row and this whole describe untouched and green. This test closes that
  // by asserting the ARM SHAPE the class is supposed to produce.
  it("each handler's no-changes ARM matches its declared class", () => {
    let checked = 0;
    for (const file of MIGRATED_PROMPT) {
      const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
      const m = /^export const PRODUCER_CLASS = "([AB])";$/m.exec(src);
      if (!m) continue;
      // Class B is exactly the set that treats a no-diff run as healthy.
      const hasNoChangesGreenArm =
        /commitResult\.status === "no-changes"/.test(src) &&
        /reason: "no-changes-change-conditional"|livenessReason = "no-changes-change-conditional"/.test(src);
      expect(
        hasNoChangesGreenArm,
        `${file}: declares class ${m[1]} but ${hasNoChangesGreenArm ? "HAS" : "lacks"} the no-changes GREEN arm`,
      ).toBe(m[1] === "B");
      checked += 1;
    }
    expect(checked).toBe(8);
  });

  it("agrees with each handler's compiled class arm for every MIGRATED_PROMPT cron", () => {
    const table = shellClasses();
    let checked = 0;
    for (const file of MIGRATED_PROMPT) {
      const name = file.replace(/\.ts$/, "");
      const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
      const shellClass = table.get(name);
      expect(shellClass, `${name} missing from cron-artifact-age.sh`).toBeDefined();
      // The handler declares its own class as a single source-visible literal
      // so the two rosters are mechanically comparable.
      const m = /^export const PRODUCER_CLASS = "([AB])";$/m.exec(src);
      expect(m, `${name} declares no PRODUCER_CLASS`).not.toBeNull();
      expect(m![1], `${name}: shell says ${shellClass}, handler says ${m![1]}`).toBe(shellClass);
      checked += 1;
    }
    // Cardinality: the loop must actually have run for the whole cohort.
    expect(checked).toBe(MIGRATED_PROMPT.length);
  });
});

// #6750 AC6b — the ANTI-VACUITY gate on the dedup hardening itself.
//
// digestCommittedOnDefaultBranch is an EXISTENCE probe. Pointed at a DATE-NAMED
// path it proves "this run's artifact landed"; pointed at a directory or a
// permanent file it returns 200 forever and becomes a guard that can never fail
// — which would reproduce the always-green defect INSIDE its own fix. This test
// is the thing that stops a future handler from taking the easy wrong arm.
describe("#6750 AC6b — the existence probe is only used where it can actually fail", () => {
  const COHORT = MIGRATED_PROMPT.filter((f) => f !== "cron-community-monitor.ts");

  it("exactly ONE cohort handler uses the existence probe, and it is the date-named producer", () => {
    const users = COHORT.filter((f) =>
      /digestCommittedOnDefaultBranch\(/.test(readFileSync(join(FUNCTIONS_DIR, f), "utf-8")),
    );
    expect(users).toEqual(["cron-growth-audit.ts"]);
  });

  it("the other six use the FRESHNESS probe", () => {
    const users = COHORT.filter((f) =>
      /artifactCommittedSince\(/.test(readFileSync(join(FUNCTIONS_DIR, f), "utf-8")),
    );
    expect(users).toHaveLength(6);
    expect(users).not.toContain("cron-growth-audit.ts");
  });

  it("NEGATIVE: no existence probe is passed a directory or an undated path", () => {
    // FAIL-CLOSED. The previous form extracted `path:` with a regex that assumed
    // it was the FIRST key; reordering the object literal made it match zero
    // calls, the loop body never ran, and BOTH assertions silently skipped —
    // leaving growth-audit's only dedup guard unguarded. A gate on vacuity that
    // is itself vacuity-prone is the defect this PR exists to close, so the
    // per-file cardinality assertion below is the load-bearing line.
    let inspected = 0;
    for (const file of COHORT) {
      const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
      // Capture the whole call BODY, order-independently, then pull `path:` out.
      const calls = [...src.matchAll(/digestCommittedOnDefaultBranch\(\{([\s\S]*?)\}\)/g)];
      const declares = /digestCommittedOnDefaultBranch\(/.test(src);
      expect(
        calls.length > 0,
        `${file}: calls digestCommittedOnDefaultBranch but the gate could not parse it — the gate is DISENGAGED`,
      ).toBe(declares);
      for (const [, body] of calls) {
        const m = /(?:^|\n)\s*path:\s*([^\n]+?),\s*$/m.exec(body);
        expect(m, `${file}: no path: argument found in the call body`).not.toBeNull();
        const arg = m![1];
        // A directory argument can never 404 once the directory exists.
        expect(arg.trimEnd().replace(/[`"']/g, "")).not.toMatch(/\/$/);
        // Nor may it be a bare directory CONSTANT — the source-text check above
        // cannot see through an identifier.
        expect(arg).not.toMatch(/^\s*[A-Z_]+\s*$/);
        // The path MUST vary per run, or the probe is a constant-true guard. The
        // only sanctioned source of that variance is the run date.
        expect(arg).toMatch(/runStartedAt\.slice\(0, 10\)/);
        inspected += 1;
      }
    }
    // Cardinality: exactly one cohort handler uses the existence probe.
    expect(inspected).toBe(1);
  });

  // F1 — the SYMMETRIC gate for the freshness probe, which the original AC6b
  // omitted: the PR built an anti-vacuity gate for the 1 existence-probe
  // producer and none for the 6 freshness-probe producers, i.e. the majority
  // path. `sinceIso` is what makes it a FRESHNESS probe rather than an
  // existence probe; pinning it to 1970 made it match forever and survived the
  // whole suite.
  it("NEGATIVE: every freshness probe binds its window AND its anchor to the run date", () => {
    let inspected = 0;
    for (const file of COHORT) {
      const src = readFileSync(join(FUNCTIONS_DIR, file), "utf-8");
      const calls = [...src.matchAll(/artifactCommittedSince\(\{([\s\S]*?)\}\)/g)];
      const declares = /artifactCommittedSince\(/.test(src);
      expect(
        calls.length > 0,
        `${file}: calls artifactCommittedSince but the gate could not parse it — the gate is DISENGAGED`,
      ).toBe(declares);
      for (const [, body] of calls) {
        const since = /(?:^|\n)\s*sinceIso:\s*([^\n]+?),\s*$/m.exec(body);
        expect(since, `${file}: no sinceIso argument`).not.toBeNull();
        expect(since![1]).toMatch(/runStartedAt\.slice\(0, 10\)/);
        const prefix = /(?:^|\n)\s*anchorPrefix:\s*([^\n]+?),\s*$/m.exec(body);
        expect(prefix, `${file}: no anchorPrefix argument`).not.toBeNull();
        // Date-bound anchor: a message-only anchor matches a PREVIOUS day's
        // artifact that merged after midnight (safeCommitAndPr defaults to
        // auto-merge, so the commit lands on main hours after the run).
        expect(prefix![1]).toMatch(/runStartedAt\.slice\(0, 10\)/);
        inspected += 1;
      }
    }
    expect(inspected).toBe(6);
  });
});

// #7122 Guard 3 row 2 — the community monitor persists ONE handler-authored dated
// digest, so its safeCommitAndPr call must pass `exactPaths` and must NOT allow
// the digest DIRECTORY as a prefix (a dir-wide prefix lets an injected run edit or
// add any file under knowledge-base/support/community/, and the auto-merged PR
// publishes it). Source-text check, fail-closed on parse: a call the regex cannot
// find turns this RED instead of skipping.
describe("#7122 — cron-community-monitor persists by exactPaths, not the digest directory", () => {
  const src = readFileSync(join(FUNCTIONS_DIR, "cron-community-monitor.ts"), "utf-8");
  const calls = [...src.matchAll(/safeCommitAndPr\(\{([\s\S]*?)\n\s*\}\)/g)];

  it("stays in the migrated prompt cohort (the parity gates above still cover it)", () => {
    expect(MIGRATED_PROMPT).toContain("cron-community-monitor.ts");
    expect(MIGRATED_ALL).toContain("cron-community-monitor.ts");
  });

  it("has exactly one safeCommitAndPr call and the gate parsed it", () => {
    expect(calls, "could not parse the safeCommitAndPr call — gate DISENGAGED").toHaveLength(1);
  });

  it("the call passes exactPaths", () => {
    const [, body] = calls[0] ?? [];
    expect(body).toMatch(/^\s+exactPaths:\s*\S/m);
  });

  it("the call's allowedPaths is NOT the community directory (empty list only)", () => {
    const [, body] = calls[0] ?? [];
    const allowed = /^\s+allowedPaths:\s*([^\n]+?),?\s*$/m.exec(body ?? "");
    expect(allowed, "no allowedPaths argument found in the call body").not.toBeNull();
    expect(allowed![1].replace(/,\s*$/, "").trim()).toMatch(/^\[\s*\](?:\s+as\s+const)?$/);
    expect(body).not.toMatch(/COMMUNITY_DIGEST_DIR|COMMUNITY_MONITOR_ALLOWED_PATHS|knowledge-base\/support\/community/);
  });

  it("no module-level allowlist constant reintroduces the directory as a persistence prefix", () => {
    expect(src).not.toMatch(/COMMUNITY_MONITOR_ALLOWED_PATHS\s*=\s*\[\s*COMMUNITY_DIGEST_DIR/);
  });
});

// #10550 -- the gated create arm's commit call lives OUTSIDE `functions/` (in `server/compound-promote-create-arm.ts`),
// so invariant 1's directory walk cannot see it. This extends the SAME source-text guards to that file: no blanket
// git-add literal, and its one safeCommitAndPr call persists by `exactPaths` with an empty `allowedPaths` (the closed
// six-path set, byte-checked against `expectedContent`), exactly like the #7122 precedent above. Fail-closed on parse.
/**
 * The git subcommand of every `runGit(<root>, [...])` call in `src`: the first non-flag token of the argument list
 * (`-c` and `-C` take a value, any other `-x` is a bare flag). The clean-main restore passes a loop variable, whose literal
 * list is read from the `for (const args of [...])` line. Throws (fail closed) on a call it cannot read.
 */
function armGitSubcommands(src: string): Set<string> {
  const subs = new Set<string>();
  const firstNonFlag = (items: string[], where: string): string => {
    for (let i = 0; i < items.length; i++) {
      const t = items[i];
      if (t === "-c" || t === "-C") { i += 1; continue; }
      if (t.startsWith("-")) continue;
      return t;
    }
    throw new Error(`runGit call has no subcommand: ${where}`);
  };
  const literalItems = (list: string): string[] => [...list.matchAll(/"([^"]*)"/g)].map((m) => m[1]);
  for (const m of src.matchAll(/runGit\(\s*[A-Za-z.]+\s*,\s*([^\n]*)/g)) {
    const rest = m[1];
    if (rest.startsWith("[")) {
      // up to the closing bracket of the first argument list (the arm's lists hold no nested brackets)
      const close = rest.indexOf("]");
      subs.add(firstNonFlag(literalItems(close < 0 ? rest : rest.slice(0, close)), m[0]));
    } else if (/^args\b/.test(rest)) {
      const loop = /for \(const args of \[(.*?)\]\) \{/s.exec(src)?.[1];
      if (loop === undefined) throw new Error("runGit(args) call cannot be read: no literal loop list");
      for (const arr of loop.matchAll(/\[([^\]]*)\]/g)) subs.add(firstNonFlag(literalItems(arr[1]), arr[0]));
    } else {
      throw new Error(`runGit call cannot be read: ${m[0]}`);
    }
  }
  return subs;
}

describe("#10550 — the create arm's commit call (outside functions/) persists by exactPaths", () => {
  const ARM = resolve(__dirname, "../../../server/compound-promote-create-arm.ts");
  const src = readFileSync(ARM, "utf-8");
  const calls = [...src.matchAll(/await commit\(\{([\s\S]*?)\n\s*\}\);/g)];

  it("carries no blanket-add literal", () => {
    expect(src).not.toContain("git add -A");
    expect(src).not.toContain("git add --all");
    expect(src).not.toContain("git add -u");
    expect(src).not.toContain("git add .");
  });

  it("carries no ARRAY-FORM staging either (the literal strings above miss `[\"add\", \"-A\"]`), and its own git calls are a closed list of non-writing subcommands", () => {
    expect(src).not.toMatch(/\[\s*"add"/);
    expect(src).not.toMatch(/"add",\s*"(?:-A|--all|-u|\.)"/);
    const ALLOWED = new Set(["fetch", "reset", "clean", "checkout", "rev-parse", "remote", "ls-tree", "ls-remote"]);
    const subs = armGitSubcommands(src);
    expect(subs.size, "could not parse the arm's git calls — gate DISENGAGED").toBeGreaterThanOrEqual(7);
    expect([...subs].filter((x) => !ALLOWED.has(x))).toEqual([]);
    for (const verb of ["add", "commit", "push", "merge", "rebase", "apply", "am", "cherry-pick", "config", "stash"]) expect(subs.has(verb), verb).toBe(false);
  });

  it("reads the FIRST NON-FLAG token of each runGit call, so a leading `-c name=value` cannot hide the subcommand", () => {
    const hidden = 'await runGit(root, ["-c", "user.name=x", "commit", "-m", "m"], { timeoutMs: 1 });';
    expect([...armGitSubcommands(hidden)]).toEqual(["commit"]);
    const flagged = 'runGit(root, ["--no-pager", "-C", "/x", "push", "origin"], opts);\nrunGit(r, ["-c","a=b","-c","c=d","fetch"], o);';
    expect([...armGitSubcommands(flagged)].sort()).toEqual(["fetch", "push"]);
    // a call whose argument list is not a literal array (and is not the clean-main loop's `args`) cannot be read: fail closed
    expect(() => armGitSubcommands("runGit(root, someArgs, o);")).toThrow(/cannot be read/);
    expect(() => armGitSubcommands('runGit(root, ["-c", "x=y"], o);')).toThrow(/no subcommand/);
  });

  it("never spawns git (or anything) itself: no child_process import and no raw execFile/spawn/exec call in the arm", () => {
    const code = src.split("\n").filter((l) => !/^\s*(?:\/\/|\/\*|\*)/.test(l)).join("\n"); // comments may say "spawn" and "fork"
    expect(code.length).toBeGreaterThan(1000); // non-vacuity
    expect(code).not.toMatch(/from\s+["'](?:node:)?child_process["']/);
    expect(code).not.toMatch(/require\(\s*["'](?:node:)?child_process["']/);
    expect(code).not.toMatch(/(?<![.\w])(?:execFile|execFileSync|spawn|spawnSync|exec|execSync|fork)\s*\(/);
    // the harness can fail: the same patterns DO see a raw spawn of git
    expect('import { execFile } from "node:child_process";').toMatch(/from\s+["'](?:node:)?child_process["']/);
    expect('execFile("git", ["push"], cb)').toMatch(/(?<![.\w])(?:execFile|execFileSync|spawn|spawnSync|exec|execSync|fork)\s*\(/);
    expect("/x/.exec(y)").not.toMatch(/(?<![.\w])(?:execFile|execFileSync|spawn|spawnSync|exec|execSync|fork)\s*\(/);
  });

  it("has exactly one commit call (the safeCommitAndPr seam) and the gate parsed it", () => {
    expect(src).toMatch(/const commit = a\.safeCommit \?\? safeCommitAndPr;/);
    expect(calls, "could not parse the commit call — gate DISENGAGED").toHaveLength(1);
  });

  it("the call passes exactPaths and expectedContent, and its allowedPaths is the empty list only", () => {
    const [, body] = calls[0] ?? [];
    expect(body).toMatch(/^\s+exactPaths:\s*\S/m);
    expect(body).toMatch(/^\s+expectedContent:\s*\S/m);
    const allowed = /^\s+allowedPaths:\s*([^\n]+?),?\s*$/m.exec(body ?? "");
    expect(allowed, "no allowedPaths argument found in the call body").not.toBeNull();
    expect(allowed![1].replace(/,\s*$/, "").trim()).toMatch(/^\[\s*\](?:\s+as\s+const)?$/);
  });

  it("is a draft with mergeMode none (the arm never auto-merges)", () => {
    const [, body] = calls[0] ?? [];
    expect(body).toMatch(/^\s+prDraft:\s*true,/m);
    expect(body).toMatch(/^\s+mergeMode:\s*"none",/m);
  });

  it("mutation: a call that allows a directory prefix is RED", () => {
    const mutated = src.replace("allowedPaths: [],", 'allowedPaths: ["plugins/soleur/skills/"],');
    expect(mutated).not.toBe(src);
    const [, body] = [...mutated.matchAll(/await commit\(\{([\s\S]*?)\n\s*\}\);/g)][0] ?? [];
    const allowed = /^\s+allowedPaths:\s*([^\n]+?),?\s*$/m.exec(body ?? "");
    expect(allowed![1].replace(/,\s*$/, "").trim()).not.toMatch(/^\[\s*\](?:\s+as\s+const)?$/);
  });
});
