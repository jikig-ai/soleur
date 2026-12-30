// #4689/#4686/#4684 — output-aware Sentry heartbeat.
//
// `verifyScheduledIssueCreated` is the read-only probe that closes the
// silent-no-op gap: a scheduled producer can exit 0 without ever creating
// its `scheduled-<task>` issue, and the old `ok: spawnResult.ok` heartbeat
// then stayed GREEN. These tests pin the helper's contract:
//   1. returns true when a labeled issue exists at/after the run-window start
//   2. returns false when the only matching issue predates the window
//      (the regression that must turn the monitor RED)
//   3. returns false when the repo has no matching issue at all
//   4. read-only: issues a GET, never a create/POST
//   5. throws on an invalid sinceIso rather than silently red-flagging
//      a healthy producer with a NaN lower bound
//
// The octokit is injected (the `octokit?` param) so the test drives the
// GitHub read shape directly without standing up the App-JWT mint path.

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const reportSilentFallbackSpy = vi.fn();
const warnSilentFallbackSpy = vi.fn();
// #4861 — postSentryHeartbeat routes its unset/malformed-env skip through the
// debounced warn wrapper. The wrapper's own 5-min TTL bounding is unit-tested
// in observability's TtlDedupMap suite; here it forwards to the warn spy so the
// op/key/errorClass contract can be asserted.
const mirrorWarnWithDebounceSpy = vi.fn(
  (err: unknown, ctx: unknown, _key: string, _errorClass: string) =>
    warnSilentFallbackSpy(err, ctx),
);
vi.mock("@/server/observability", () => ({
  reportSilentFallback: (...a: unknown[]) => reportSilentFallbackSpy(...a),
  warnSilentFallback: (...a: unknown[]) => warnSilentFallbackSpy(...a),
  mirrorWarnWithDebounce: (...a: unknown[]) =>
    (mirrorWarnWithDebounceSpy as (...x: unknown[]) => void)(...a),
}));

// #cost-attribution (plan Phase 2, AC4c) — spy the marker helper that
// postAnthropicMessage emits into when a `markerSource` is threaded.
const { emitClaudeCostMarkerSpy } = vi.hoisted(() => ({
  emitClaudeCostMarkerSpy: vi.fn(),
}));
vi.mock("@/server/claude-cost-marker", () => ({
  emitClaudeCostMarker: emitClaudeCostMarkerSpy,
}));

// mintInstallationToken (#5046) mints via the App-JWT probe path, NOT any
// ambient GH_TOKEN, and threads the least-privilege scope to
// generateInstallationToken. Mock both dependencies so the scope-threading
// contract can be asserted without the live GitHub mint.
const { generateInstallationTokenSpy, probeRequestSpy } = vi.hoisted(() => ({
  generateInstallationTokenSpy: vi.fn(),
  probeRequestSpy: vi.fn(),
}));
vi.mock("@/server/github-app", () => ({
  generateInstallationToken: (...a: unknown[]) => generateInstallationTokenSpy(...a),
}));
vi.mock("@/server/github/probe-octokit", () => ({
  createProbeOctokit: () => Promise.resolve({ request: probeRequestSpy }),
}));

import {
  AnthropicApiError,
  classifyEvalFatal,
  deferDeployOnFinalAttempt,
  deferIfTier2Cron,
  DeployInProgressError,
  isFinalAttempt,
  unwrapSetupVerdict,
  DEFAULT_CRON_TOKEN_PERMISSIONS,
  digestIssueExistsForDate,
  ensureDedupIssue,
  artifactCommittedSince,
  ensureScheduledAuditIssue,
  finalizeOutputAwareHeartbeat,
  formatTailForIssue,
  formatTailForSentry,
  getAnthropicAdminReport,
  isRealScheduledDigest,
  mintInstallationToken,
  postAnthropicMessage,
  postSentryHeartbeat,
  REPO_NAME,
  resolveBestEffortEvalOk,
  resolveOutputAwareOk,
  ISSUE_CREATOR_CRON_TOKEN_PERMISSIONS,
  COMMUNITY_SPAWN_TOKEN_PERMISSIONS,
  TIER2_DEFERRED_CRONS,
  verifyScheduledIssueCreated,
} from "@/server/inngest/functions/_cron-shared";
import { EXPECTED_CRON_FUNCTIONS } from "@/server/inngest/cron-manifest";
import type { Octokit } from "@octokit/core";
import {
  ANTHROPIC_CREDIT_EXHAUSTED_FEATURE,
  ANTHROPIC_CREDIT_EXHAUSTED_OP,
} from "@/server/anthropic-credit";

function octokitReturning(issues: Array<{ updated_at: string; created_at?: string; state?: string }>) {
  const request = vi.fn().mockResolvedValue({ data: issues });
  // The helper only ever calls `.request`; cast through unknown so the
  // stub satisfies the structural param type without the full Octokit API.
  return { request } as unknown as Parameters<
    typeof verifyScheduledIssueCreated
  >[0]["octokit"] & { request: typeof request };
}

const RUN_START = "2026-05-31T09:00:00.000Z";

afterEach(() => {
  reportSilentFallbackSpy.mockClear();
  warnSilentFallbackSpy.mockClear();
});

// D6 (#5018) — Tier-2 deferral guard. Sentry env is unset in this suite, so
// postSentryHeartbeat is a no-op; we assert the guard's control-flow contract.
describe("deferIfTier2Cron (Tier-2 deferral guard)", () => {
  const makeStep = () => ({
    run: vi.fn(async (_id: string, fn: () => Promise<unknown>) => fn()),
  });
  const makeLogger = () =>
    ({ warn: vi.fn(), info: vi.fn(), error: vi.fn() }) as unknown as Parameters<
      typeof deferIfTier2Cron
    >[0]["logger"];

  it("does NOT defer cron-bug-fixer — RESTORED (#5199): returns false, no heartbeat, spawns normally", async () => {
    // #5199 emptied TIER2_DEFERRED_CRONS (bug-fixer was the last member; the
    // stale-bot-PR watchdog was extended to bot-fix/* so it could be restored).
    // deferIfTier2Cron is now a defensive no-op for EVERY cron — an empty set
    // short-circuits has() to false, so no positive (defer) path is reachable.
    const step = makeStep();
    const logger = makeLogger();
    const deferred = await deferIfTier2Cron({
      cronName: "cron-bug-fixer",
      sentryMonitorSlug: "scheduled-bug-fixer",
      step: step as unknown as Parameters<typeof deferIfTier2Cron>[0]["step"],
      logger,
    });
    expect(deferred).toBe(false);
    expect(step.run).not.toHaveBeenCalled();
    expect(logger.warn).not.toHaveBeenCalled();
  });

  it("does NOT defer the Tier-1 roadmap-review cron: returns false, no heartbeat", async () => {
    const step = makeStep();
    const logger = makeLogger();
    const deferred = await deferIfTier2Cron({
      cronName: "cron-roadmap-review",
      sentryMonitorSlug: "scheduled-roadmap-review",
      step: step as unknown as Parameters<typeof deferIfTier2Cron>[0]["step"],
      logger,
    });
    expect(deferred).toBe(false);
    expect(step.run).not.toHaveBeenCalled();
  });

  it("roadmap-review (#5004, Tier-1) is NOT in the deferred set; bug-fixer is now RESTORED too (#5199)", () => {
    expect(TIER2_DEFERRED_CRONS.has("cron-roadmap-review")).toBe(false);
    // #5199 restored the 7 mergeMode:"auto" crons — growth-audit included —
    // and finally cron-bug-fixer (the watchdog was extended to bot-fix/*).
    expect(TIER2_DEFERRED_CRONS.has("cron-growth-audit")).toBe(false);
    expect(TIER2_DEFERRED_CRONS.has("cron-bug-fixer")).toBe(false);
  });

  // #6602: the expenses verify_by scheduler is a dispatch-hybrid (mint token +
  // workflow_dispatch), never Tier-2 deferred. Asserted here so the sibling-set
  // sweep sees this dependent when EXPECTED_CRON_FUNCTIONS grows.
  it("expenses-verify-by (#6602, dispatch-hybrid) is NOT in the deferred set", () => {
    expect(TIER2_DEFERRED_CRONS.has("cron-expenses-verify-by")).toBe(false);
  });

  // #9482: cron-merge-queue-stall-dispatch is a dispatch-hybrid (mint token +
  // workflow_dispatch to the stall-check workflow); the probe runs in the GHA
  // executor, so the Node side holds no git and opens no PR. Never Tier-2
  // deferred: a deferred tick is a missed stall check. Asserted here so the
  // sibling-set sweep sees this dependent when EXPECTED_CRON_FUNCTIONS grows.
  it("merge-queue-stall-dispatch (#9482, dispatch-hybrid) is NOT in the deferred set", () => {
    expect(TIER2_DEFERRED_CRONS.has("cron-merge-queue-stall-dispatch")).toBe(false);
  });

  // #4672 (ADR-309): cron-approval-expiry is a flag-independent 5-minute sweep of durable approval requests (one RPC,
  // generic notifications, no git, no PR). Never Tier-2 deferred: a deferred tick is a missed expiry, and the dark-deploy
  // lifecycle marker proves the cron is alive. Asserted here so the sibling-set sweep sees this dependent when
  // EXPECTED_CRON_FUNCTIONS grows.
  it("approval-expiry (#4672, flag-independent sweep) is NOT in the deferred set", () => {
    expect(TIER2_DEFERRED_CRONS.has("cron-approval-expiry")).toBe(false);
  });

  // #8211 PR-B2: cron-git-data-erasure-redrive re-drives the durable pending-erasure ledger every 15 minutes (service-role
  // RPCs plus the git-data host removal call, no git, no PR). Never Tier-2 deferred: a deferred tick is a missed Art. 17
  // erasure retry. Asserted here so the sibling-set sweep sees this dependent when EXPECTED_CRON_FUNCTIONS grows.
  it("git-data-erasure-redrive (#8211, ledger re-drive) is NOT in the deferred set", () => {
    expect(TIER2_DEFERRED_CRONS.has("cron-git-data-erasure-redrive")).toBe(false);
  });

  // #13620 (ADR-341): cron-keyward-deploy-watch is the hourly drift watcher for the keyward Worker (read-only Cloudflare
  // GETs, no git, no PR). Never Tier-2 deferred: a deferred tick is an unwatched hour on the service holding the KEKs.
  // Asserted here so the sibling-set sweep sees this dependent when EXPECTED_CRON_FUNCTIONS grows.
  it("keyward-deploy-watch (#13620, drift watcher) is NOT in the deferred set", () => {
    // The membership check is what this row adds over the size-0 pin below: a renamed or misspelt id reds here.
    expect(EXPECTED_CRON_FUNCTIONS).toContain("cron-keyward-deploy-watch");
    expect(TIER2_DEFERRED_CRONS.has("cron-keyward-deploy-watch")).toBe(false);
  });

  // #14378 (Ref #13980): cron-repo-binding-recheck is the daily read-only re-verification of stored repository bindings
  // (no git, no PR, counts-only summary + Sentry check-in). Never Tier-2 deferred.
  it("repo-binding-recheck (#14378, read-only recheck) is NOT in the deferred set", () => {
    expect(EXPECTED_CRON_FUNCTIONS).toContain("cron-repo-binding-recheck");
    expect(TIER2_DEFERRED_CRONS.has("cron-repo-binding-recheck")).toBe(false);
  });

  // #6657: cron-gh-pages-cert-reissue is an event-triggered live-infra
  // remediation (no schedule, no git, no PR) — never Tier-2 deferred. Asserted
  // here so the sibling-set sweep sees this dependent when EXPECTED_CRON_FUNCTIONS
  // grows with a new event-triggered cron. The poll cron that used to sit beside
  // it (`cron-gh-pages-cert-state`) was deleted in #9303; it never had an entry in
  // this file, so the EXPECTED_CRON_FUNCTIONS shrink needs no assertion change.
  it("gh-pages-cert-reissue (#6657, event-triggered) is NOT in the deferred set", () => {
    expect(TIER2_DEFERRED_CRONS.has("cron-gh-pages-cert-reissue")).toBe(false);
  });

  // cron-machinery-drain is a dispatch-hybrid (mint token + workflow_dispatch to
  // scheduled-machinery-drain.yml); the measurement and drain run in the
  // ephemeral GHA executor, so the Node side holds no git and opens no PR. Never
  // Tier-2 deferred: a deferred week is a week with no issue-flow measurement,
  // and that measurement is the only thing that can tell the operator whether
  // the filing rate actually fell. Asserted here so the sibling-set sweep sees
  // this dependent when EXPECTED_CRON_FUNCTIONS grows. See ADR-216.
  it("machinery-drain (dispatch-hybrid) is NOT in the deferred set", () => {
    expect(TIER2_DEFERRED_CRONS.has("cron-machinery-drain")).toBe(false);
  });

  // #9168: cron-supabase-watchdog-dispatch is a dispatch-hybrid (mint token +
  // workflow_dispatch to scheduled-supabase-watchdog.yml); the restart write
  // runs in the ephemeral GHA executor, the Node side holds no git, no PR, and
  // NO Supabase credential. Never Tier-2 deferred: a deferred tick is a missed
  // 5-min probe of the outage this cron exists to shorten. Asserted here so
  // the sibling-set sweep sees this dependent when EXPECTED_CRON_FUNCTIONS grows.
  it("supabase-watchdog-dispatch (#9168, dispatch-hybrid) is NOT in the deferred set", () => {
    expect(TIER2_DEFERRED_CRONS.has("cron-supabase-watchdog-dispatch")).toBe(
      false,
    );
  });

  // #5046 PR-2 Phase 2.C (AC-P2.12): the hook's relax-minimal (Task/Skill
  // allow) unblocks the two audit crons whose only denied construct was the
  // Task catch-all.
  it("agent-native-audit + legal-audit are RESTORED (out of the deferred set) — #5046 PR-2", () => {
    expect(TIER2_DEFERRED_CRONS.has("cron-agent-native-audit")).toBe(false);
    expect(TIER2_DEFERRED_CRONS.has("cron-legal-audit")).toBe(false);
  });

  it("ISSUE_CREATOR_CRON_TOKEN_PERMISSIONS is exactly contents:read + issues:write (#5046 PR-2)", () => {
    expect(ISSUE_CREATOR_CRON_TOKEN_PERMISSIONS).toEqual({
      contents: "read",
      issues: "write",
    });
    // Push/PR capability must stay denied at the token layer for the
    // issue-creator crons — defense-in-depth beneath the containment hook.
    expect(ISSUE_CREATOR_CRON_TOKEN_PERMISSIONS).not.toHaveProperty("pull_requests");
    expect(ISSUE_CREATOR_CRON_TOKEN_PERMISSIONS.contents).not.toBe("write");
  });

  it("COMMUNITY_SPAWN_TOKEN_PERMISSIONS is exactly contents/issues/pull_requests all read (#7122)", () => {
    expect(COMMUNITY_SPAWN_TOKEN_PERMISSIONS).toEqual({
      contents: "read",
      issues: "read",
      pull_requests: "read",
    });
    // The spawn credential carries NO write value at the token layer — the write
    // token is minted only after the child has exited.
    expect(Object.values(COMMUNITY_SPAWN_TOKEN_PERMISSIONS)).not.toContain("write");
    // Distinct scope from the issue-creator preset (which holds issues:write).
    expect(COMMUNITY_SPAWN_TOKEN_PERMISSIONS).not.toEqual(ISSUE_CREATOR_CRON_TOKEN_PERMISSIONS);
  });

  it("ALL Tier-2 crons restored — TIER2_DEFERRED_CRONS is EMPTY (#5199)", () => {
    // #5199 final: the PR-5200 stale-bot-PR watchdog was extended to bot-fix/*
    // (this PR), so cron-bug-fixer — the last deferred cron — is now restored.
    // The Tier-2 boundary is fully retired; the set is empty.
    for (const cron of [
      "cron-campaign-calendar",
      "cron-community-monitor",
      "cron-competitive-analysis",
      "cron-content-generator",
      "cron-growth-audit",
      "cron-growth-execution",
      "cron-seo-aeo-audit",
      "cron-bug-fixer",
    ]) {
      expect(TIER2_DEFERRED_CRONS.has(cron)).toBe(false);
    }
    expect(TIER2_DEFERRED_CRONS.size).toBe(0);
  });

  it("cron-ux-audit is RESTORED — no longer Tier-2 deferred (#5199)", () => {
    expect(TIER2_DEFERRED_CRONS.has("cron-ux-audit")).toBe(false);
  });

  it("cron-architecture-diagram-sync is live — not Tier-2 deferred (#5631)", () => {
    expect(TIER2_DEFERRED_CRONS.has("cron-architecture-diagram-sync")).toBe(false);
  });

  it("cron-domain-model-drift is live — not Tier-2 deferred (#5872)", () => {
    // New dispatch-hybrid drift cron added to EXPECTED_CRON_FUNCTIONS; it is not
    // a deferred Tier-2 cron (the set is retired/empty), so it participates in
    // the watchdog purview immediately.
    expect(TIER2_DEFERRED_CRONS.has("cron-domain-model-drift")).toBe(false);
  });

  it("cron-inngest-config-drift is live — not Tier-2 deferred (#6780)", () => {
    // New dispatch-hybrid drift cron (ADR-135, event-only/dormant) added to
    // EXPECTED_CRON_FUNCTIONS in #6839; it is not a deferred Tier-2 cron (the
    // set is retired/empty). Asserted here so the sibling-set sweep sees this
    // dependent was updated in lockstep with the cron-manifest change — the
    // assertion that landed on the branch as c67751de5 but missed the #6839
    // squash-merge (non-required sweep check).
    expect(TIER2_DEFERRED_CRONS.has("cron-inngest-config-drift")).toBe(false);
  });

  it("cron-sentry-alert-drift is live — not Tier-2 deferred (#7650)", () => {
    // The §2.9 Sentry-alert drift detector is a dispatch-hybrid of the same
    // shape as cron-terraform-drift: it mints a short-lived installation token
    // and POSTs a `workflow_dispatch`, holding no git and opening no PR — the
    // read and the issue-filing run in the ephemeral GHA executor, not in the
    // Node dispatcher. So it needs no CRON_BASH_ALLOWLISTS entry and is not a
    // deferred Tier-2 cron; it participates in the watchdog purview
    // immediately, which is load-bearing here because that watchdog is the ONLY
    // scheduler-liveness cover this detector has until #7834 restores its
    // Sentry cron monitor. Added to EXPECTED_CRON_FUNCTIONS in #7650 Phase 2;
    // asserted here so the sibling-set sweep sees this dependent updated in
    // lockstep with the cron-manifest change.
    expect(TIER2_DEFERRED_CRONS.has("cron-sentry-alert-drift")).toBe(false);
  });

  // #8839: cron-agent-spawn-stale-settle is the stale-"Working" spawn backstop
  // sweep — it settles action_sends rows whose current_turn_started_at exceeds
  // finish-timeout + margin and reports stale_working to spawn-dead-letter.
  // Never Tier-2 deferred: a deferred tick is a stale Working row left
  // visible to the operator past its settle bound. Asserted here so the
  // sibling-set sweep sees this dependent when EXPECTED_CRON_FUNCTIONS grows.
  it("agent-spawn-stale-settle (#8839, stale-Working sweep) is NOT in the deferred set", () => {
    expect(TIER2_DEFERRED_CRONS.has("cron-agent-spawn-stale-settle")).toBe(false);
  });

  it("cron-action-required-sla is live — not Tier-2 deferred (#6836)", () => {
    // The action-required SLA lifecycle cron is a dispatch-hybrid: it enumerates
    // the action-required backlog and fans out `sla/issue.process` events to a
    // worker (which mutates issue labels/state via the GitHub API), holding no
    // git and opening no PR — so it needs no CRON_BASH_ALLOWLISTS entry and is
    // not a deferred Tier-2 cron. Added to EXPECTED_CRON_FUNCTIONS in #6831;
    // asserted here so the sibling-set sweep sees this dependent updated in
    // lockstep with the cron-manifest change.
    expect(TIER2_DEFERRED_CRONS.has("cron-action-required-sla")).toBe(false);
  });
});

describe("verifyScheduledIssueCreated", () => {
  it("returns true when a labeled issue was created at/after the run window", async () => {
    const octokit = octokitReturning([
      { updated_at: "2026-05-31T09:30:08.000Z" },
    ]);
    const result = await verifyScheduledIssueCreated({
      label: "scheduled-roadmap-review",
      sinceIso: RUN_START,
      octokit,
    });
    expect(result).toBe(true);
  });

  it("returns FALSE when the newest matching issue predates the run window (the silent-no-op regression)", async () => {
    // The producer exited 0 but created nothing this run; the only labeled
    // issue is last week's. A pre-fix exit-code-only heartbeat would have
    // reported ok:true here — this assertion is what turns the monitor RED.
    const octokit = octokitReturning([
      { updated_at: "2026-05-18T12:29:30.000Z" },
    ]);
    const result = await verifyScheduledIssueCreated({
      label: "scheduled-roadmap-review",
      sinceIso: RUN_START,
      octokit,
      retryDelayMs: 0, // #9272 — keep the bounded-retry sleeps out of the test clock
    });
    expect(result).toBe(false);
  });

  it("credits a dedup-comment: issue created earlier but UPDATED this run window → true", async () => {
    // cron-campaign-calendar's comment-bump path (STEP 2(b): "Do NOT create a new
    // issue") comments a heartbeat note on the most-recent existing calendar issue
    // instead of creating a new one on a quiet day. That is a HEALTHY run with no
    // new issue — updated_at moved into the window, so it must NOT false-red.
    // Verifying on created_at would have failed here. (community-monitor's former
    // in-prompt dedup rule was another such consumer, removed in #6143 — see the
    // coupling-invariant assertion below.)
    const octokit = octokitReturning([
      { updated_at: "2026-05-31T09:31:00.000Z" }, // commented this run...
    ]);
    const result = await verifyScheduledIssueCreated({
      label: "scheduled-campaign-calendar",
      sinceIso: RUN_START, // ...even though the issue was created earlier
      octokit,
    });
    expect(result).toBe(true);
  });

  // #8076 — the run-report sweeper (cron-stale-deferred-scope-outs, 12:00Z)
  // CLOSES old SUCCESS run-reports, and a close bumps updated_at. Without a
  // state guard that close would be credited as producer output during a
  // verify-caller's retry window (seo-aeo-audit fires Mon 11:00Z). A CLOSED
  // issue updated in-window is not evidence the producer ran.
  it("#8076: does NOT credit a CLOSED issue whose updated_at moved into the window (sweeper close)", async () => {
    const octokit = octokitReturning([
      { updated_at: "2026-05-31T12:00:05.000Z", created_at: "2026-05-01T09:00:00.000Z", state: "closed" },
    ]);
    const result = await verifyScheduledIssueCreated({
      label: "scheduled-seo-aeo-audit",
      sinceIso: RUN_START,
      octokit,
      retryDelayMs: 0,
    });
    expect(result).toBe(false);
  });

  it("#8076: still credits an OPEN comment-bumped issue and a created-in-window issue (closed or not)", async () => {
    const bumped = octokitReturning([
      { updated_at: "2026-05-31T09:31:00.000Z", created_at: "2026-05-01T09:00:00.000Z", state: "open" },
    ]);
    expect(await verifyScheduledIssueCreated({ label: "scheduled-campaign-calendar", sinceIso: RUN_START, octokit: bumped })).toBe(true);
    const createdThenClosed = octokitReturning([
      { updated_at: "2026-05-31T09:40:00.000Z", created_at: "2026-05-31T09:30:08.000Z", state: "closed" },
    ]);
    expect(await verifyScheduledIssueCreated({ label: "scheduled-roadmap-review", sinceIso: RUN_START, octokit: createdThenClosed })).toBe(true);
  });

  it("#8076: both timestamp bounds are inclusive at exactly `since` (>=, not >)", async () => {
    const createdAtSince = octokitReturning([
      { updated_at: "2026-05-01T09:00:00.000Z", created_at: RUN_START, state: "closed" },
    ]);
    expect(await verifyScheduledIssueCreated({ label: "scheduled-roadmap-review", sinceIso: RUN_START, octokit: createdAtSince })).toBe(true);
    const bumpedAtSince = octokitReturning([
      { updated_at: RUN_START, created_at: "2026-05-01T09:00:00.000Z", state: "open" },
    ]);
    expect(await verifyScheduledIssueCreated({ label: "scheduled-campaign-calendar", sinceIso: RUN_START, octokit: bumpedAtSince })).toBe(true);
  });

  it("#8076: reads 30 per page — the 12:00Z sweeper bumps up to 25 same-label issues, all refused as closed, and the real one must still be on page 1", async () => {
    const closes = Array.from({ length: 25 }, (_, i) => ({
      updated_at: `2026-05-31T12:00:${String(i).padStart(2, "0")}.000Z`,
      created_at: "2026-04-01T09:00:00.000Z",
      state: "closed",
    }));
    const octokit = octokitReturning([
      ...closes,
      { updated_at: "2026-05-31T09:31:00.000Z", created_at: "2026-05-31T09:30:00.000Z", state: "open" },
    ]);
    expect(await verifyScheduledIssueCreated({ label: "scheduled-content-generator", sinceIso: RUN_START, octokit })).toBe(true);
    expect(octokit.request.mock.calls[0][1]).toMatchObject({ per_page: 30 });
  });

  it("passes the GitHub `since` param so the server filters by updated_at", async () => {
    const octokit = octokitReturning([
      { updated_at: "2026-05-31T10:00:00.000Z" },
    ]);
    await verifyScheduledIssueCreated({
      label: "scheduled-roadmap-review",
      sinceIso: RUN_START,
      octokit,
    });
    const [, params] = octokit.request.mock.calls[0];
    expect(params.since).toBe(RUN_START);
    expect(params.sort).toBe("updated");
  });

  it("returns false when no matching issue exists at all", async () => {
    const octokit = octokitReturning([]);
    const result = await verifyScheduledIssueCreated({
      label: "scheduled-competitive-analysis",
      sinceIso: RUN_START,
      octokit,
      retryDelayMs: 0,
    });
    expect(result).toBe(false);
  });

  it("is read-only — issues a GET against the issues list, never a create", async () => {
    const octokit = octokitReturning([
      { updated_at: "2026-05-31T10:00:00.000Z" },
    ]);
    await verifyScheduledIssueCreated({
      label: "scheduled-content-generator",
      sinceIso: RUN_START,
      octokit,
    });
    expect(octokit.request).toHaveBeenCalledTimes(1);
    const [route, params] = octokit.request.mock.calls[0];
    expect(route).toBe("GET /repos/{owner}/{repo}/issues");
    expect(params.labels).toBe("scheduled-content-generator");
    // Never a mutation route.
    for (const call of octokit.request.mock.calls) {
      expect(String(call[0])).not.toContain("POST");
      expect(String(call[0])).not.toContain("PATCH");
    }
  });

  it("throws on an invalid sinceIso rather than silently red-flagging a healthy run", async () => {
    const octokit = octokitReturning([
      { updated_at: "2026-05-31T10:00:00.000Z" },
    ]);
    await expect(
      verifyScheduledIssueCreated({
        label: "scheduled-strategy-review",
        sinceIso: "not-a-date",
        octokit,
      }),
    ).rejects.toThrow(/invalid sinceIso/);
  });

  // #9272 — the issues-list view can lag a just-created issue by a few
  // seconds (label-filtered index), so a single point-in-time read false-reds
  // a healthy producer AND the persistence gate then discards the run's real
  // artifacts. The helper retries the empty read on a bounded budget; a read
  // that recovers on attempt >1 emits a non-paging warn so the lag stays
  // measurable.
  it("#9272: an empty first read that resolves on retry returns true and emits scheduled-output-late-visible", async () => {
    const request = vi
      .fn()
      .mockResolvedValueOnce({ data: [] })
      .mockResolvedValueOnce({
        data: [{ updated_at: "2026-05-31T09:30:08.000Z" }],
      });
    const octokit = { request } as unknown as Parameters<
      typeof verifyScheduledIssueCreated
    >[0]["octokit"];
    const result = await verifyScheduledIssueCreated({
      label: "scheduled-community-monitor",
      sinceIso: RUN_START,
      octokit,
      retryDelayMs: 0,
      feature: "cron-community-monitor",
    });
    expect(result).toBe(true);
    expect(request).toHaveBeenCalledTimes(2);
    expect(warnSilentFallbackSpy).toHaveBeenCalledTimes(1);
    const [, ctx] = warnSilentFallbackSpy.mock.calls[0];
    expect(ctx).toMatchObject({
      feature: "cron-community-monitor",
      op: "scheduled-output-late-visible",
    });
  });

  it("#9272: all-empty reads return false after exactly maxAttempts requests with no warn (true-absence path unchanged)", async () => {
    const request = vi.fn().mockResolvedValue({ data: [] });
    const octokit = { request } as unknown as Parameters<
      typeof verifyScheduledIssueCreated
    >[0]["octokit"];
    const result = await verifyScheduledIssueCreated({
      label: "scheduled-community-monitor",
      sinceIso: RUN_START,
      octokit,
      retryDelayMs: 0,
      maxAttempts: 3,
      feature: "cron-community-monitor",
    });
    expect(result).toBe(false);
    expect(request).toHaveBeenCalledTimes(3);
    expect(warnSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("#9272: a populated first read makes exactly one request and emits no warn", async () => {
    const octokit = octokitReturning([
      { updated_at: "2026-05-31T10:00:00.000Z" },
    ]);
    const result = await verifyScheduledIssueCreated({
      label: "scheduled-community-monitor",
      sinceIso: RUN_START,
      octokit,
      retryDelayMs: 0,
    });
    expect(result).toBe(true);
    expect(octokit.request).toHaveBeenCalledTimes(1);
    expect(warnSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("#9272: a thrown request propagates immediately — the retry covers empty reads only, preserving verify-output-failed upstream", async () => {
    const request = vi.fn().mockRejectedValue(new Error("GitHub 503"));
    const octokit = { request } as unknown as Parameters<
      typeof verifyScheduledIssueCreated
    >[0]["octokit"];
    await expect(
      verifyScheduledIssueCreated({
        label: "scheduled-community-monitor",
        sinceIso: RUN_START,
        octokit,
        retryDelayMs: 0,
      }),
    ).rejects.toThrow("GitHub 503");
    expect(request).toHaveBeenCalledTimes(1);
    expect(warnSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("#9272: maxAttempts: 1 preserves the single-read contract for callers that opt out", async () => {
    const request = vi.fn().mockResolvedValue({ data: [] });
    const octokit = { request } as unknown as Parameters<
      typeof verifyScheduledIssueCreated
    >[0]["octokit"];
    const result = await verifyScheduledIssueCreated({
      label: "scheduled-community-monitor",
      sinceIso: RUN_START,
      octokit,
      retryDelayMs: 0,
      maxAttempts: 1,
    });
    expect(result).toBe(false);
    expect(request).toHaveBeenCalledTimes(1);
    expect(warnSilentFallbackSpy).not.toHaveBeenCalled();
  });
});

// #6143 — coupling-invariant: campaign-calendar is the SOLE remaining consumer
// of verifyScheduledIssueCreated's updated_at-credits-a-comment path (after
// community-monitor's in-prompt dedup rule was removed). The `since`/updated_at
// filter in verifyScheduledIssueCreated is load-bearing ONLY because of that
// path. This test reads the campaign-calendar source and asserts its comment-bump
// markers still exist — if that path is ever removed, this reddens and tells the
// next engineer the `updated_at` filter may now be tightened to created_at.
// (cq-test-fixtures-synthesized-only: reads the real SUT via readFileSync.)
describe("#6143 — campaign-calendar comment-bump coupling invariant", () => {
  it("cron-campaign-calendar.ts still carries the updated_at-crediting comment-bump path", async () => {
    const { readFileSync } = await import("node:fs");
    const { resolve } = await import("node:path");
    const campaignCalendarSource = readFileSync(
      resolve(
        __dirname,
        "../../../server/inngest/functions/cron-campaign-calendar.ts",
      ),
      "utf-8",
    );
    // Anchor on the BEHAVIOR-bearing prompt directive (STEP 2(b)'s "comment,
    // don't create" instruction) — NOT the volatile "STEP 2(b)" step number
    // and NOT an explanatory source comment (which a benign reword would
    // false-red). Removing this directive removes campaign-calendar's
    // comment-bump path → the updated_at filter becomes tightenable to
    // created_at, which is exactly what this tripwire signals.
    expect(campaignCalendarSource).toContain("Do NOT create a new issue");
  });
});

describe("resolveOutputAwareOk", () => {
  it("#12847 fix round: a mid-run plugin reseed is not-ok even with the issue present (no commit of a mixed tree)", async () => {
    const octokit = octokitReturning([{ updated_at: "2026-05-31T09:30:00.000Z" }]);
    const ok = await resolveOutputAwareOk({
      spawnOk: false,
      pluginReseeded: true,
      label: "scheduled-growth-audit",
      runStartedAt: RUN_START,
      cronName: "cron-growth-audit",
      octokit,
    });
    expect(ok).toBe(false);
  });

  it.each([false, true])("a refused or cut run is not-ok even with the issue present, and is reported (spawnOk %s)", async (spawnOk) => {
    const ok = await resolveOutputAwareOk({
      spawnOk,
      unfinishedStop: "refusal",
      label: "scheduled-growth-audit",
      runStartedAt: RUN_START,
      cronName: "cron-growth-audit",
      octokit: octokitReturning([{ updated_at: "2026-05-31T09:30:00.000Z" }]),
    });
    expect(ok).toBe(false);
    expect(warnSilentFallbackSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy.mock.calls).toEqual([
      [
        null,
        expect.objectContaining({
          feature: "cron-growth-audit",
          op: "scheduled-run-unfinished",
          tags: { stop_reason: "refusal" },
        }),
      ],
    ]);
  });

  it("issue present + spawn ok → ok:true, no event", async () => {
    const octokit = octokitReturning([
      { updated_at: "2026-05-31T09:30:00.000Z" },
    ]);
    const ok = await resolveOutputAwareOk({
      spawnOk: true,
      label: "scheduled-roadmap-review",
      runStartedAt: RUN_START,
      cronName: "cron-roadmap-review",
      octokit,
    });
    expect(ok).toBe(true);
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    expect(warnSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("issue present + spawn NON-ZERO → ok:true + non-paging WARN (output overrides exit code)", async () => {
    // The competitive-analysis #4747 false-red regression: claude created the
    // issue but exited non-zero on a trailing step. Output is the contract →
    // green, with a warning (not a red monitor).
    const octokit = octokitReturning([
      { updated_at: "2026-06-01T11:15:00.000Z" },
    ]);
    const ok = await resolveOutputAwareOk({
      spawnOk: false,
      label: "scheduled-competitive-analysis",
      runStartedAt: RUN_START,
      cronName: "cron-competitive-analysis",
      octokit,
    });
    expect(ok).toBe(true); // <-- the fix: was false before
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    expect(warnSilentFallbackSpy).toHaveBeenCalledTimes(1);
    expect(warnSilentFallbackSpy.mock.calls[0][1].op).toBe(
      "scheduled-output-nonzero-exit",
    );
  });

  it("NO issue + spawn ok → ok:false + scheduled-output-missing (silent no-op)", async () => {
    const octokit = octokitReturning([
      { updated_at: "2026-05-18T12:00:00.000Z" }, // before window
    ]);
    const ok = await resolveOutputAwareOk({
      spawnOk: true,
      label: "scheduled-roadmap-review",
      runStartedAt: RUN_START,
      cronName: "cron-roadmap-review",
      octokit,
      verifyRetryDelayMs: 0, // #9272
    });
    expect(ok).toBe(false);
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
    const opts = reportSilentFallbackSpy.mock.calls[0][1];
    expect(opts.op).toBe("scheduled-output-missing");
    expect(opts.extra.spawnOk).toBe(true);
  });

  it("NO issue + spawn NON-ZERO → ok:false + scheduled-output-missing (spawnOk:false in extra)", async () => {
    const octokit = octokitReturning([]);
    const ok = await resolveOutputAwareOk({
      spawnOk: false,
      label: "scheduled-roadmap-review",
      runStartedAt: RUN_START,
      cronName: "cron-roadmap-review",
      octokit,
      verifyRetryDelayMs: 0, // #9272
    });
    expect(ok).toBe(false);
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
    expect(reportSilentFallbackSpy.mock.calls[0][1].op).toBe(
      "scheduled-output-missing",
    );
    expect(reportSilentFallbackSpy.mock.calls[0][1].extra.spawnOk).toBe(false);
  });

  it("verify THREW → falls back to spawn exit code + verify-output-failed event", async () => {
    const request = vi.fn().mockRejectedValue(new Error("GitHub 502"));
    const octokit = { request } as unknown as Parameters<
      typeof resolveOutputAwareOk
    >[0]["octokit"];
    // spawnOk true → inconclusive verify falls back to true
    const okTrue = await resolveOutputAwareOk({
      spawnOk: true,
      label: "scheduled-content-generator",
      runStartedAt: RUN_START,
      cronName: "cron-content-generator",
      octokit,
    });
    expect(okTrue).toBe(true);
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
    expect(reportSilentFallbackSpy.mock.calls[0][1].op).toBe(
      "verify-output-failed",
    );
    reportSilentFallbackSpy.mockClear();
    // spawnOk false → inconclusive verify falls back to false
    const okFalse = await resolveOutputAwareOk({
      spawnOk: false,
      label: "scheduled-content-generator",
      runStartedAt: RUN_START,
      cronName: "cron-content-generator",
      octokit,
    });
    expect(okFalse).toBe(false);
  });
});

// ---------------------------------------------------------------------------
// ensureScheduledAuditIssue — the handler-level silence-hole fallback (#4960),
// extracted from cron-content-generator and parameterized for all 8 always-
// create producers (#4978). When the output-aware heartbeat finds NO labeled
// issue in the run window, the handler files a self-reporting FAILED audit
// issue so the run is never silent. The behavior under test (dedup, redaction,
// markdown-breakout neutralization, create) is identical to the proven
// content-generator helper — these tests pin it for the shared, parameterized
// form so a hardcoded-slug regression fails.
// ---------------------------------------------------------------------------

describe("ensureScheduledAuditIssue (shared fallback)", () => {
  const RUN_STARTED_AT = "2026-06-05T15:05:11.992Z";
  const DATE = "2026-06-05"; // runStartedAt.slice(0, 10)
  const SPAWN = {
    exitCode: 1,
    signal: null,
    abortedByTimeout: false,
    durationMs: 368727,
    stdoutTail: "API Error: 500 Internal server error.",
    stderrTail: "",
  };

  // ≥2 distinct {label, titlePrefix} pairs so a hardcoded-slug regression
  // (e.g. forgetting to thread args.label / args.titlePrefix) fails loudly.
  const PAIRS = [
    {
      label: "scheduled-growth-audit",
      titlePrefix: "[Scheduled] Growth Audit -",
      cronName: "cron-growth-audit",
    },
    {
      label: "scheduled-community-monitor",
      titlePrefix: "[Scheduled] Community Monitor -",
      cronName: "cron-community-monitor",
    },
  ] as const;

  function fakeOctokit(getData: Array<{ title: string }>) {
    const calls: Array<{ route: string; params: Record<string, unknown> }> = [];
    const octokit = {
      request: vi.fn(async (route: string, params: Record<string, unknown>) => {
        calls.push({ route, params });
        if (route.startsWith("GET")) return { data: getData };
        return { data: { number: 9999 } };
      }),
    } as unknown as Octokit;
    return { octokit, calls };
  }

  it.each(PAIRS)(
    "creates exactly one labeled audit issue for $label when none exists in the window",
    async ({ label, titlePrefix, cronName }) => {
      const { octokit, calls } = fakeOctokit([]);
      const res = await ensureScheduledAuditIssue({
        label,
        titlePrefix,
        cronName,
        runStartedAt: RUN_STARTED_AT,
        spawnResult: SPAWN,
        octokit,
      });
      expect(res.created).toBe(true);
      const posts = calls.filter((c) => c.route.startsWith("POST"));
      expect(posts).toHaveLength(1);
      // Title is `${titlePrefix} ${date}` with date = runStartedAt.slice(0,10).
      expect(posts[0].params.title).toBe(`${titlePrefix} ${DATE}`);
      expect(posts[0].params.labels).toEqual([label]);
      // Self-diagnosing body carries the cronName + failure evidence.
      expect(String(posts[0].params.body)).toContain(cronName);
      expect(String(posts[0].params.body)).toContain("API Error: 500");
      expect(String(posts[0].params.body)).toContain("exitCode");
    },
  );

  it("composes the content-generator title byte-identically (AC2)", async () => {
    const { octokit, calls } = fakeOctokit([]);
    await ensureScheduledAuditIssue({
      label: "scheduled-content-generator",
      titlePrefix: "[Scheduled] Content Generator -",
      cronName: "cron-content-generator",
      runStartedAt: RUN_STARTED_AT,
      spawnResult: SPAWN,
      octokit,
    });
    const post = calls.find((c) => c.route.startsWith("POST"));
    expect(post?.params.title).toBe(`[Scheduled] Content Generator - ${DATE}`);
  });

  it.each(PAIRS)(
    "does NOT double-file for $label when an EXACT same-day audit title already exists",
    async ({ label, titlePrefix, cronName }) => {
      const { octokit, calls } = fakeOctokit([
        { title: `${titlePrefix} ${DATE}` },
      ]);
      const res = await ensureScheduledAuditIssue({
        label,
        titlePrefix,
        cronName,
        runStartedAt: RUN_STARTED_AT,
        spawnResult: SPAWN,
        octokit,
      });
      expect(res.created).toBe(false);
      expect(calls.filter((c) => c.route.startsWith("POST"))).toHaveLength(0);
    },
  );

  it.each(PAIRS)(
    "dedup is title-PREFIX for $label — a suffixed prompt-success issue suppresses the fallback",
    async ({ label, titlePrefix, cronName }) => {
      const { octokit, calls } = fakeOctokit([
        { title: `${titlePrefix} ${DATE} (manual)` },
      ]);
      const res = await ensureScheduledAuditIssue({
        label,
        titlePrefix,
        cronName,
        runStartedAt: RUN_STARTED_AT,
        spawnResult: SPAWN,
        octokit,
      });
      expect(res.created).toBe(false);
      expect(calls.filter((c) => c.route.startsWith("POST"))).toHaveLength(0);
    },
  );

  it("dedup GET is label-scoped, state:all, sort:created/desc, per_page:10 (AC6)", async () => {
    const { octokit, calls } = fakeOctokit([]);
    await ensureScheduledAuditIssue({
      label: "scheduled-growth-audit",
      titlePrefix: "[Scheduled] Growth Audit -",
      cronName: "cron-growth-audit",
      runStartedAt: RUN_STARTED_AT,
      spawnResult: SPAWN,
      octokit,
    });
    const get = calls.find((c) => c.route.startsWith("GET"));
    expect(get?.route).toBe("GET /repos/{owner}/{repo}/issues");
    expect(get?.params.labels).toBe("scheduled-growth-audit");
    expect(get?.params.state).toBe("all");
    expect(get?.params.sort).toBe("created");
    expect(get?.params.direction).toBe("desc");
    expect(get?.params.per_page).toBe(10);
  });

  it("scrubs secrets and neutralizes markdown-breakout chars in the issue body (AC5)", async () => {
    const { octokit, calls } = fakeOctokit([]);
    await ensureScheduledAuditIssue({
      label: "scheduled-seo-aeo-audit",
      titlePrefix: "[Scheduled] SEO/AEO Audit -",
      cronName: "cron-seo-aeo-audit",
      runStartedAt: RUN_STARTED_AT,
      spawnResult: {
        ...SPAWN,
        // crash-path stderr spilling an Anthropic key + table-breaking chars
        // (incl. a literal backslash-pipe to exercise escape-order, js/incomplete-sanitization)
        stderrTail: "boom sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAAAA \\| pipe `tick`",
      },
      octokit,
    });
    const body = String(
      calls.find((c) => c.route.startsWith("POST"))!.params.body,
    );
    expect(body).not.toContain("sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAAAA");
    expect(body).toContain("[redacted-key]");
    // table-breaking chars neutralized inside the inline-code cell: backslash
    // escaped FIRST (js/incomplete-sanitization) so `\|` → `\\\|`, pipe → "\|"
    // (markdown literal, no row break), backtick → "ʼ" (no span break),
    // CR/LF → space.
    expect(body).toContain("\\\\\\| pipe");
    expect(body).toContain("ʼtickʼ");
    expect(body).not.toContain("`tick`");
  });

  it("collapses CR/LF in the tail to a single space (no markdown row-break)", async () => {
    const { octokit, calls } = fakeOctokit([]);
    await ensureScheduledAuditIssue({
      label: "scheduled-growth-audit",
      titlePrefix: "[Scheduled] Growth Audit -",
      cronName: "cron-growth-audit",
      runStartedAt: RUN_STARTED_AT,
      spawnResult: { ...SPAWN, stderrTail: "line1\r\nline2\nline3" },
      octokit,
    });
    const body = String(
      calls.find((c) => c.route.startsWith("POST"))!.params.body,
    );
    // CR/LF collapsed to a single space so the tail stays inside one table cell.
    expect(body).toContain("line1 line2 line3");
    expect(body).not.toContain("line1\nline2");
  });

  it("renders the (empty) sentinel for an empty tail", async () => {
    const { octokit, calls } = fakeOctokit([]);
    await ensureScheduledAuditIssue({
      label: "scheduled-growth-audit",
      titlePrefix: "[Scheduled] Growth Audit -",
      cronName: "cron-growth-audit",
      runStartedAt: RUN_STARTED_AT,
      spawnResult: { ...SPAWN, stdoutTail: "", stderrTail: "" },
      octokit,
    });
    const body = String(
      calls.find((c) => c.route.startsWith("POST"))!.params.body,
    );
    expect(body).toContain("(empty)");
  });

  // #7122 — withholdModelOutput: the community monitor's spawn tail is
  // attacker-influenced model output and the audit issue is PUBLIC, so BOTH tail
  // rows render a fixed sentinel (the redacted tail still reaches Sentry).
  describe("withholdModelOutput (#7122)", () => {
    const WITHHELD = "(withheld - model output is not published; see Sentry)";
    const HOSTILE = {
      ...SPAWN,
      stdoutTail: "visit www.evil.example-free-money now",
      stderrTail: "second-channel hostile-stderr-marker",
    };
    const ARGS = {
      label: "scheduled-community-monitor",
      titlePrefix: "[Scheduled] Community Monitor -",
      cronName: "cron-community-monitor",
      runStartedAt: RUN_STARTED_AT,
    } as const;

    async function bodyFor(extra: { withholdModelOutput?: boolean }, spawn = HOSTILE) {
      const { octokit, calls } = fakeOctokit([]);
      await ensureScheduledAuditIssue({ ...ARGS, spawnResult: spawn, octokit, ...extra });
      const post = calls.find((c) => c.route.startsWith("POST"));
      expect(post, "the audit issue POST never happened").toBeDefined();
      expect(post!.params.body).toBeTypeOf("string");
      return String(post!.params.body);
    }

    it("true: BOTH stdoutTail and stderrTail rows render the sentinel and no model bytes", async () => {
      const body = await bodyFor({ withholdModelOutput: true });
      expect(body).toContain(`| stdoutTail | \`${WITHHELD}\` |`);
      expect(body).toContain(`| stderrTail | \`${WITHHELD}\` |`);
      expect(body).not.toContain("www.evil.example-free-money");
      expect(body).not.toContain("hostile-stderr-marker");
      // The non-model signal rows are untouched (triage still works without the tails).
      expect(body).toContain("| exitCode | `1` |");
      expect(body).toContain("| durationMs | `368727` |");
    });

    it("true: an empty tail is also withheld (the sentinel replaces the (empty) form)", async () => {
      const body = await bodyFor(
        { withholdModelOutput: true },
        { ...SPAWN, stdoutTail: "", stderrTail: "" },
      );
      expect(body).toContain(`| stdoutTail | \`${WITHHELD}\` |`);
      expect(body).not.toContain("(empty)");
    });

    it("false and omitted: tails render exactly as before (same bytes as the pre-change body)", async () => {
      const omitted = await bodyFor({});
      const explicitFalse = await bodyFor({ withholdModelOutput: false });
      expect(explicitFalse).toBe(omitted);
      expect(omitted).toContain("| stdoutTail | `visit www.evil.example-free-money now` |");
      expect(omitted).toContain("| stderrTail | `second-channel hostile-stderr-marker` |");
      expect(omitted).not.toContain("withheld");
    });

    it("default body is byte-identical to the pre-#7122 template", async () => {
      const body = await bodyFor({}, SPAWN);
      expect(body).toBe(
        "Automated FAILED self-report from `cron-community-monitor`.\n\n" +
          "This run terminated WITHOUT producing a `scheduled-community-monitor` " +
          "audit issue via the prompt (mid-eval crash / upstream API error / " +
          "max-turns kill). The handler-level fallback (#4960) filed this issue so " +
          "the run is not silent and the `cron-cloud-task-heartbeat` watchdog " +
          "stays green.\n\n" +
          "| Signal | Value |\n| --- | --- |\n" +
          "| fn | `cron-community-monitor` |\n" +
          `| runStartedAt | \`${RUN_STARTED_AT}\` |\n` +
          "| exitCode | `1` |\n" +
          "| signal | `null` |\n" +
          "| abortedByTimeout | `false` |\n" +
          "| durationMs | `368727` |\n" +
          "| stdoutTail | `API Error: 500 Internal server error.` |\n" +
          "| stderrTail | `(empty)` |\n\n" +
          "Triage: `knowledge-base/engineering/operations/runbooks/cloud-scheduled-tasks.md` (H2).",
      );
    });
  });

  it("throws when neither octokit nor installationToken is provided", async () => {
    await expect(
      ensureScheduledAuditIssue({
        label: "scheduled-growth-audit",
        titlePrefix: "[Scheduled] Growth Audit -",
        cronName: "cron-growth-audit",
        runStartedAt: RUN_STARTED_AT,
        spawnResult: SPAWN,
        // no octokit, no installationToken
      }),
    ).rejects.toThrow(/need octokit or installationToken/);
  });

  it("propagates a create failure to the caller (POST throws → helper rejects)", async () => {
    const octokit = {
      request: vi.fn(async (route: string) => {
        if (route.startsWith("GET")) return { data: [] };
        throw new Error("GitHub 503");
      }),
    } as unknown as Octokit;
    await expect(
      ensureScheduledAuditIssue({
        label: "scheduled-roadmap-review",
        titlePrefix: "[Scheduled] Weekly Roadmap Review -",
        cronName: "cron-roadmap-review",
        runStartedAt: RUN_STARTED_AT,
        spawnResult: SPAWN,
        octokit,
      }),
    ).rejects.toThrow("GitHub 503");
  });
});

// ---------------------------------------------------------------------------
// mintInstallationToken — least-privilege cron token (#5046 PR-1 / AC3).
//
// The cron mint path threads an optional { permissions, repositories } scope to
// generateInstallationToken so a leaked cron GH_TOKEN is bounded to a
// single-user incident (repo-scoped, write-only on contents/issues/PRs — never
// actions/admin/checks). The mint resolves the installation via the App-JWT
// probe client, NOT any ambient GH_TOKEN, so a bogus ambient token cannot leak
// into the minted value.
// ---------------------------------------------------------------------------
describe("mintInstallationToken (least-privilege cron token)", () => {
  beforeEach(() => {
    generateInstallationTokenSpy.mockReset().mockResolvedValue("ghs_minted");
    probeRequestSpy.mockReset().mockResolvedValue({ data: { id: 424242 } });
  });

  it("DEFAULT_CRON_TOKEN_PERMISSIONS is exactly contents+issues+pull_requests:write (AC3)", () => {
    expect(DEFAULT_CRON_TOKEN_PERMISSIONS).toEqual({
      contents: "write",
      issues: "write",
      pull_requests: "write",
    });
    // NEVER actions/administration/checks — those would un-bound the blast radius.
    expect(DEFAULT_CRON_TOKEN_PERMISSIONS).not.toHaveProperty("actions");
    expect(DEFAULT_CRON_TOKEN_PERMISSIONS).not.toHaveProperty("administration");
  });

  it("threads the narrowed permissions + repositories scope to generateInstallationToken", async () => {
    const token = await mintInstallationToken({
      tokenMinLifetimeMs: 1000,
      permissions: DEFAULT_CRON_TOKEN_PERMISSIONS,
      repositories: [REPO_NAME],
    });
    expect(token).toBe("ghs_minted");
    expect(generateInstallationTokenSpy).toHaveBeenCalledTimes(1);
    const [kind, installationId, opts] = generateInstallationTokenSpy.mock.calls[0];
    expect(kind).toBe("ops");
    expect(installationId).toBe(424242);
    expect(opts).toMatchObject({
      minRemainingMs: 1000,
      permissions: {
        contents: "write",
        issues: "write",
        pull_requests: "write",
      },
      repositories: ["soleur"],
    });
  });

  it("an unscoped mint passes no permissions/repositories (full grant preserved for non-narrowed crons)", async () => {
    await mintInstallationToken({ tokenMinLifetimeMs: 2000 });
    const [kind, , opts] = generateInstallationTokenSpy.mock.calls[0];
    expect(kind).toBe("ops");
    expect(opts.minRemainingMs).toBe(2000);
    expect(opts.permissions).toBeUndefined();
    expect(opts.repositories).toBeUndefined();
  });

  it("mints via the App-JWT probe path, not an ambient GH_TOKEN", async () => {
    const prev = process.env.GH_TOKEN;
    process.env.GH_TOKEN = "ghs_bogus_ambient_should_be_ignored";
    try {
      const token = await mintInstallationToken({
        tokenMinLifetimeMs: 1000,
        permissions: DEFAULT_CRON_TOKEN_PERMISSIONS,
        repositories: [REPO_NAME],
      });
      // The returned token is the freshly minted one, never the ambient env var.
      expect(token).toBe("ghs_minted");
      expect(token).not.toContain("bogus_ambient");
      // Installation resolved via the probe octokit (App JWT), not GH_TOKEN.
      expect(probeRequestSpy).toHaveBeenCalledWith(
        "GET /repos/{owner}/{repo}/installation",
        { owner: "jikig-ai", repo: "soleur" },
      );
    } finally {
      if (prev === undefined) delete process.env.GH_TOKEN;
      else process.env.GH_TOKEN = prev;
    }
  });
});

// #5186 — postAnthropicMessage: transport-only Anthropic Messages helper.
// Extracted from the duplicated fetch shape in cron-weekly-release-digest and
// cron-compound-promote. The helper owns ONLY the request/response transport;
// every observability/fallback/shape decision stays at the call site. These
// tests pin the transport contract: request headers + body, return shape,
// non-ok throw, optional timeout wiring, optional output_config passthrough.
describe("postAnthropicMessage (shared Anthropic transport)", () => {
  const ANY_MODEL = "claude-sonnet-5-6";
  let fetchSpy: ReturnType<typeof vi.fn>;

  function okResponse(body: unknown) {
    // Use a real Response (not a duck-typed object) for fidelity + parity with
    // the domain-router classify-path tests; survives a future resp.text() refactor.
    return new Response(JSON.stringify(body), { status: 200 });
  }

  beforeEach(() => {
    fetchSpy = vi.fn();
    vi.stubGlobal("fetch", fetchSpy);
    emitClaudeCostMarkerSpy.mockClear();
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("AC4c — emits a cron:<name> SOLEUR_CLAUDE_COST marker from the response usage/model when markerSource is set", async () => {
    fetchSpy.mockResolvedValue(
      okResponse({
        content: [{ type: "text", text: "ok" }],
        stop_reason: "end_turn",
        model: "claude-sonnet-5-6",
        usage: {
          input_tokens: 12,
          output_tokens: 3,
          cache_read_input_tokens: 4,
          cache_creation_input_tokens: 1,
        },
      }),
    );

    await postAnthropicMessage({
      apiKey: "sk-ant-" + "synthetic-key",
      model: ANY_MODEL,
      maxTokens: 8,
      messages: [{ role: "user", content: "ping" }],
      markerSource: "cron-compound-promote",
    });

    expect(emitClaudeCostMarkerSpy).toHaveBeenCalledTimes(1);
    expect(emitClaudeCostMarkerSpy.mock.calls[0][0]).toMatchObject({
      source: "cron:cron-compound-promote",
      model: "claude-sonnet-5-6",
      input_tokens: 12,
      output_tokens: 3,
      cache_read_input_tokens: 4,
      cache_creation_input_tokens: 1,
      // /v1/messages does not return total_cost_usd → tokens-only.
      cost_usd: null,
      capture_status: "ok",
    });
  });

  it.each([
    ["end_turn", 2048, false],
    ["refusal", 2048, true],
    ["max_tokens", 2048, true],
    [undefined, 2048, true],
    // The credit probe asks for one token, so its healthy answer is always cut.
    ["max_tokens", 1, null],
  ])("the marker of an answer that ended on %s (max_tokens %i) has is_error %s", async (stop_reason, maxTokens, isError) => {
    fetchSpy.mockResolvedValue(okResponse({ content: [{ type: "text", text: "ok" }], stop_reason }));
    await postAnthropicMessage({
      apiKey: "sk-ant-" + "synthetic-key",
      model: ANY_MODEL,
      maxTokens,
      messages: [{ role: "user", content: "ping" }],
      markerSource: "cron-compound-promote",
    });
    expect(emitClaudeCostMarkerSpy.mock.calls[0][0]).toMatchObject({ is_error: isError, capture_status: "ok" });
  });

  it("emits NO marker when markerSource is omitted (the two legacy callers)", async () => {
    fetchSpy.mockResolvedValue(
      okResponse({ content: [{ type: "text", text: "ok" }], stop_reason: "end_turn" }),
    );
    await postAnthropicMessage({
      apiKey: "sk-ant-" + "synthetic-key",
      model: ANY_MODEL,
      maxTokens: 8,
      messages: [{ role: "user", content: "ping" }],
    });
    expect(emitClaudeCostMarkerSpy).not.toHaveBeenCalled();
  });

  it("POSTs to the messages endpoint with auth + version headers and returns {text, stopReason}", async () => {
    fetchSpy.mockResolvedValue(
      okResponse({ content: [{ type: "text", text: '{"highlights":[]}' }], stop_reason: "end_turn" }),
    );

    const result = await postAnthropicMessage({
      apiKey: "sk-ant-" + "synthetic-key",
      model: ANY_MODEL,
      maxTokens: 2048,
      messages: [{ role: "user", content: "hello" }],
    });

    expect(result).toEqual({ text: '{"highlights":[]}', stopReason: "end_turn" });
    expect(fetchSpy).toHaveBeenCalledTimes(1);
    const [url, init] = fetchSpy.mock.calls[0] as [string, RequestInit & { headers: Record<string, string> }];
    expect(url).toBe("https://api.anthropic.com/v1/messages");
    expect(init.method).toBe("POST");
    expect(init.headers["x-api-key"]).toBe("sk-ant-" + "synthetic-key");
    expect(init.headers["anthropic-version"]).toBe("2023-06-01");
    expect(init.headers["content-type"]).toBe("application/json");
    const sent = JSON.parse(init.body as string);
    expect(sent).toMatchObject({
      model: ANY_MODEL,
      max_tokens: 2048,
      messages: [{ role: "user", content: "hello" }],
    });
    // No timeout requested → no AbortSignal wired.
    expect(init.signal).toBeUndefined();
    // No outputConfig → request carries no output_config field.
    expect(sent).not.toHaveProperty("output_config");
  });

  // #8392 — EXECUTION_MODEL has been a Sonnet since #5849 (5.6 today), and Sonnet runs
  // adaptive thinking when `thinking` is omitted, so content[0] is a thinking block
  // (display "omitted" → `thinking: ""`) and the structured-output text follows it.
  it("#8392 — returns the TEXT block when a thinking block precedes it", async () => {
    fetchSpy.mockResolvedValue(
      okResponse({
        content: [
          { type: "thinking", thinking: "" },
          { type: "text", text: '{"clusters":[]}' },
        ],
        stop_reason: "end_turn",
      }),
    );

    const result = await postAnthropicMessage({
      apiKey: "sk-ant-" + "synthetic-key",
      model: ANY_MODEL,
      maxTokens: 2048,
      messages: [{ role: "user", content: "cluster these" }],
    });

    expect(result).toEqual({ text: '{"clusters":[]}', stopReason: "end_turn" });
  });

  // Selection is by TYPE, not by position. The `text` key on the thinking block is a
  // deliberate synthetic discriminator — the API never sends it — without which this
  // case returns "" under both the old and new readers and kills no mutant.
  it("#8392 — a thinking-only response yields \"\" even when the thinking block carries a text key", async () => {
    fetchSpy.mockResolvedValue(
      okResponse({
        content: [{ type: "thinking", thinking: "", text: "must-not-be-read" }],
        stop_reason: "end_turn",
      }),
    );

    const result = await postAnthropicMessage({
      apiKey: "sk-ant-" + "synthetic-key",
      model: ANY_MODEL,
      maxTokens: 2048,
      messages: [{ role: "user", content: "cluster these" }],
    });

    expect(result).toEqual({ text: "", stopReason: "end_turn" });
  });

  // Set cardinality: with one text block per fixture, `first` / `last` / join-all are
  // indistinguishable. Measured — a find from the other end and a filter().join() both survived
  // the suite until this case existed.
  it("#8392 — returns the LAST text block when several follow the thinking block: an earlier one can hold unfinished JSON", async () => {
    fetchSpy.mockResolvedValue(
      okResponse({
        content: [
          { type: "thinking", thinking: "" },
          { type: "text", text: "FIRST" },
          { type: "text", text: "SECOND" },
        ],
        stop_reason: "end_turn",
      }),
    );

    const result = await postAnthropicMessage({
      apiKey: "sk-ant-" + "synthetic-key",
      model: ANY_MODEL,
      maxTokens: 2048,
      messages: [{ role: "user", content: "cluster these" }],
    });

    expect(result.text).toBe("SECOND");
  });

  // Selection must be an ALLOWLIST of `text`, not a denylist of `thinking`. The API
  // also emits tool_use / server_tool_use / redacted_thinking / web_search_tool_result,
  // and a `!== "thinking"` reader returns undefined on all of them — reopening the
  // very silent-empty class #8392 exists for. Measured: that inversion survived until
  // this case existed.
  it("#8392 — skips a non-thinking, non-text block and still finds the text", async () => {
    fetchSpy.mockResolvedValue(
      okResponse({
        content: [
          { type: "redacted_thinking", data: "opaque" },
          { type: "text", text: '{"clusters":[]}' },
        ],
        stop_reason: "end_turn",
      }),
    );

    const result = await postAnthropicMessage({
      apiKey: "sk-ant-" + "synthetic-key",
      model: ANY_MODEL,
      maxTokens: 2048,
      messages: [{ role: "user", content: "cluster these" }],
    });

    expect(result.text).toBe('{"clusters":[]}');
  });

  it("throws `Anthropic API <status>` on a non-ok response (caller owns the fallback)", async () => {
    fetchSpy.mockResolvedValue(new Response("upstream error", { status: 503 }));

    await expect(
      postAnthropicMessage({
        apiKey: "sk-ant-" + "synthetic-key",
        model: ANY_MODEL,
        maxTokens: 2048,
        messages: [{ role: "user", content: "x" }],
      }),
    ).rejects.toThrow("Anthropic API 503");
  });

  // #8505 — the transport is the credit-marker chokepoint for every HTTP-transport
  // cron (credit-probe canary, compound-promote, weekly-release-digest).
  describe("#8505 credit-exhaustion marker", () => {
    const creditBody =
      '{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the Anthropic API."}}';
    const creditReports = () =>
      reportSilentFallbackSpy.mock.calls.filter(
        ([, ctx]) => (ctx as { op?: string }).op === ANTHROPIC_CREDIT_EXHAUSTED_OP,
      );

    beforeEach(() => reportSilentFallbackSpy.mockClear());

    it("reports once with source=cron:<markerSource> on a credit 400, and still throws AnthropicApiError", async () => {
      fetchSpy.mockResolvedValue(new Response(creditBody, { status: 400 }));
      const err = await postAnthropicMessage({
        apiKey: "sk-ant-" + "synthetic-key",
        model: ANY_MODEL,
        maxTokens: 1,
        messages: [{ role: "user", content: "ping" }],
        markerSource: "cron-anthropic-credit-probe",
      }).catch((e: unknown) => e);

      expect(err).toBeInstanceOf(AnthropicApiError);
      // Classified once, from the full body, for the probe to read.
      expect((err as AnthropicApiError).creditExhausted).toBe(true);
      const reports = creditReports();
      expect(reports).toHaveLength(1);
      const [errArg, ctx] = reports[0] as [
        unknown,
        { feature: string; tags: Record<string, string>; extra: Record<string, unknown> },
      ];
      // Message path (err = null) — the Error path loses its tags to the pino mirror.
      expect(errArg).toBeNull();
      expect(ctx.feature).toBe(ANTHROPIC_CREDIT_EXHAUSTED_FEATURE);
      expect(ctx.tags.source).toBe("cron:cron-anthropic-credit-probe");
      expect(ctx.extra.status).toBe(400);
      // Only the constant marker leaves the transport, never the vendor body.
      expect(JSON.stringify(reports[0])).not.toContain("credit balance is too low to access");
    });

    it("does NOT report a 2xx whose content happens to contain the credit text", async () => {
      fetchSpy.mockResolvedValue(
        okResponse({
          content: [{ type: "text", text: "PR: alert when your credit balance is too low" }],
          stop_reason: "end_turn",
        }),
      );
      await postAnthropicMessage({
        apiKey: "sk-ant-" + "synthetic-key",
        model: ANY_MODEL,
        maxTokens: 1,
        messages: [{ role: "user", content: "summarize" }],
        markerSource: "cron-weekly-release-digest",
      });
      expect(creditReports()).toHaveLength(0);
    });

    it("falls back to source=cron:unknown when no markerSource is threaded", async () => {
      fetchSpy.mockResolvedValue(new Response(creditBody, { status: 400 }));
      await postAnthropicMessage({
        apiKey: "sk-ant-" + "synthetic-key",
        model: ANY_MODEL,
        maxTokens: 1,
        messages: [{ role: "user", content: "ping" }],
      }).catch(() => undefined);
      const reports = creditReports();
      expect(reports).toHaveLength(1);
      expect((reports[0][1] as { tags: Record<string, string> }).tags.source).toBe("cron:unknown");
    });

    it.each([
      [429, '{"type":"error","error":{"type":"rate_limit_error","message":"rate limited"}}'],
      [500, "upstream error"],
      [529, '{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}'],
      [400, '{"type":"error","error":{"type":"invalid_request_error","message":"max_tokens: must be positive"}}'],
      [400, '{"type":"error","error":{"type":"invalid_request_error","message":"You have reached your specified API usage limits."}}'],
    ])("does NOT report on status %i with a non-credit body", async (status, body) => {
      fetchSpy.mockResolvedValue(new Response(body, { status }));
      const err = await postAnthropicMessage({
        apiKey: "sk-ant-" + "synthetic-key",
        model: ANY_MODEL,
        maxTokens: 1,
        messages: [{ role: "user", content: "ping" }],
        markerSource: "cron-compound-promote",
      }).catch((e: unknown) => e);
      expect(creditReports()).toHaveLength(0);
      expect((err as AnthropicApiError).creditExhausted).toBe(false);
    });

    it("does NOT report on a network failure (redacted rethrow path)", async () => {
      fetchSpy.mockRejectedValue(new TypeError("fetch failed"));
      await postAnthropicMessage({
        apiKey: "sk-ant-" + "synthetic-key",
        model: ANY_MODEL,
        maxTokens: 1,
        messages: [{ role: "user", content: "ping" }],
      }).catch(() => undefined);
      expect(creditReports()).toHaveLength(0);
    });
  });

  it("rethrows a redacted error on a fetch network failure (never leaks the api key)", async () => {
    const apiKey = "sk-ant-" + "synthetic-network-key";
    fetchSpy.mockRejectedValue(new TypeError("fetch failed"));

    const err = await postAnthropicMessage({
      apiKey,
      model: ANY_MODEL,
      maxTokens: 2048,
      messages: [{ role: "user", content: "x" }],
    }).catch((e: Error) => e);

    expect(err).toBeInstanceOf(Error);
    // Redacted shape: carries the error class, never the credential.
    expect((err as Error).message).toBe("Anthropic API request failed (TypeError)");
    expect((err as Error).message).not.toContain(apiKey);
  });

  it("wires AbortSignal.timeout when timeoutMs is provided", async () => {
    fetchSpy.mockResolvedValue(okResponse({ content: [{ type: "text", text: "{}" }], stop_reason: "end_turn" }));

    await postAnthropicMessage({
      apiKey: "sk-ant-" + "synthetic-key",
      model: ANY_MODEL,
      maxTokens: 2048,
      messages: [{ role: "user", content: "x" }],
      timeoutMs: 60_000,
    });

    const [, init] = fetchSpy.mock.calls[0] as [string, RequestInit];
    // AbortSignal.timeout(ms) returns an AbortSignal instance.
    expect(init.signal).toBeInstanceOf(AbortSignal);
  });

  it("sends an effort without a format", async () => {
    fetchSpy.mockResolvedValue(okResponse({ content: [{ type: "text", text: "{}" }], stop_reason: "end_turn" }));
    await postAnthropicMessage({
      apiKey: "sk-ant-" + "synthetic-key",
      model: ANY_MODEL,
      maxTokens: 2048,
      messages: [{ role: "user", content: "x" }],
      outputConfig: { effort: "medium" },
    });
    const sent = JSON.parse((fetchSpy.mock.calls[0] as [string, RequestInit])[1].body as string);
    expect(sent.output_config).toEqual({ effort: "medium" });
  });

  it("returns the refusal category from the closed list, never the explanation, and omits it otherwise", async () => {
    const call = async (body: Record<string, unknown>) => {
      fetchSpy.mockResolvedValue(okResponse({ content: [], ...body }));
      return postAnthropicMessage({
        apiKey: "sk-ant-" + "synthetic-key",
        model: ANY_MODEL,
        maxTokens: 2048,
        messages: [{ role: "user", content: "x" }],
      });
    };
    expect(
      await call({ stop_reason: "refusal", stop_details: { category: "cryptanalysis", explanation: "SENTINEL" } }),
    ).toEqual({ text: "", stopReason: "refusal", refusalCategory: "cryptanalysis" });
    expect(await call({ stop_reason: "refusal", stop_details: { category: "SENTINEL" } })).toEqual({
      text: "",
      stopReason: "refusal",
      refusalCategory: "unrecognized",
    });
    for (const body of [{ stop_reason: "refusal" }, { stop_reason: "end_turn", stop_details: null }]) {
      expect(await call(body)).not.toHaveProperty("refusalCategory");
    }
  });

  it("passes output_config through to the request body when provided", async () => {
    fetchSpy.mockResolvedValue(okResponse({ content: [{ type: "text", text: "{}" }], stop_reason: "end_turn" }));
    const schema = { type: "object", additionalProperties: false, properties: {} };

    await postAnthropicMessage({
      apiKey: "sk-ant-" + "synthetic-key",
      model: ANY_MODEL,
      maxTokens: 2048,
      messages: [{ role: "user", content: "x" }],
      outputConfig: { effort: "high", format: { type: "json_schema", schema } },
    });

    const [, init] = fetchSpy.mock.calls[0] as [string, RequestInit];
    const sent = JSON.parse(init.body as string);
    expect(sent.output_config).toEqual({ effort: "high", format: { type: "json_schema", schema } });
  });

  it("returns {text: ''} when content is empty — the caller decides that is an error", async () => {
    fetchSpy.mockResolvedValue(okResponse({ content: [], stop_reason: "end_turn" }));

    const result = await postAnthropicMessage({
      apiKey: "sk-ant-" + "synthetic-key",
      model: ANY_MODEL,
      maxTokens: 2048,
      messages: [{ role: "user", content: "x" }],
    });

    expect(result).toEqual({ text: "", stopReason: "end_turn" });
  });
});

// ---------------------------------------------------------------------------
// #5674 — formatTailForSentry + classify-fatal resolver + AnthropicApiError.
// ---------------------------------------------------------------------------

// Runtime-constructed token shapes that MATCH the redaction-allowlist regexes
// (sk-ant-[A-Za-z0-9_-]{20,}, ghs_[A-Za-z0-9._~+/=-]{20,}) WITHOUT a literal
// sk-ant-<alnum> string in the source (GitHub push-protection Sharp Edge — the
// secret only exists at runtime, assembled from non-secret fragments).
const SYNTH_SK_ANT = "sk-ant-" + "A".repeat(40);
const SYNTH_GHS = "ghs_" + "B".repeat(40);
// Standalone Supabase secret-grade tokens (sbp_ management token, sb_secret_
// key) — secret-shaped, regex-matching the allowlist, no literal token in
// source (push-protection Sharp Edge). review #5680 hardening.
const SYNTH_SBP = "sbp_" + "c".repeat(40);
const SYNTH_SB_SECRET = "sb_secret_" + "D".repeat(30);

describe("formatTailForSentry (multi-secret scrub + slice)", () => {
  it("strips an sk-ant key AND an installation-token-shaped string (AC2)", () => {
    const tail = `boot ok\nAPI Error: invalid x-api-key ${SYNTH_SK_ANT} and ${SYNTH_GHS} leaked`;
    const out = formatTailForSentry(tail);
    expect(out).toBeDefined();
    expect(out).not.toContain(SYNTH_SK_ANT);
    expect(out).not.toContain(SYNTH_GHS);
  });

  it("strips a token behind a colour code, in Sentry and in the issue (#14892)", () => {
    const tail = `\u001b[31m${SYNTH_GHS}\u001b[0m failed`;
    expect(formatTailForSentry(tail)).toBe("[redacted-key] failed");
    expect(formatTailForIssue(tail)).toBe("[redacted-key] failed");
  });

  it("strips bare standalone Supabase secret tokens (sbp_ / sb_secret_) (review #5680)", () => {
    const tail = `crash stack\nleaked ${SYNTH_SBP} and ${SYNTH_SB_SECRET} in trace`;
    const out = formatTailForSentry(tail);
    expect(out).toBeDefined();
    expect(out).not.toContain(SYNTH_SBP);
    expect(out).not.toContain(SYNTH_SB_SECRET);
    // public-grade publishable key is NOT secret — left intact
    const pub = "sb_publishable_" + "e".repeat(30);
    expect(formatTailForSentry(`url uses ${pub}`)).toContain(pub);
  });

  it("returns undefined for empty/absent input (caller omits the key)", () => {
    expect(formatTailForSentry(undefined)).toBeUndefined();
    expect(formatTailForSentry("")).toBeUndefined();
  });

  it("preserves the human-readable cause line (reason survives scrub, AC6)", () => {
    const tail = `Credit balance is too low. Visit billing. token ${SYNTH_SK_ANT} here`;
    const out = formatTailForSentry(tail);
    expect(out).toContain("Credit balance is too low");
    expect(out).not.toContain(SYNTH_SK_ANT);
  });
});

describe("classifyEvalFatal", () => {
  const base = { exitCode: 1, abortedByTimeout: false, stdoutTail: "", stderrTail: "" };

  it("credit-balance tail → fatal credit-exhausted", () => {
    const c = classifyEvalFatal({ ...base, stdoutTail: "Credit balance is too low" });
    expect(c.fatal).toBe(true);
    expect(c.fatalClass).toBe("credit-exhausted");
  });

  it("auth marker tail → fatal auth-failure", () => {
    const c = classifyEvalFatal({ ...base, stderrTail: "API Error: invalid x-api-key" });
    expect(c.fatal).toBe(true);
    expect(c.fatalClass).toBe("auth-failure");
  });

  it("abortedByTimeout → fatal timeout", () => {
    const c = classifyEvalFatal({ ...base, abortedByTimeout: true });
    expect(c.fatal).toBe(true);
    expect(c.fatalClass).toBe("timeout");
  });

  it("exitCode -1 (spawn never started) → fatal spawn-fault", () => {
    const c = classifyEvalFatal({ ...base, exitCode: -1 });
    expect(c.fatal).toBe(true);
    expect(c.fatalClass).toBe("spawn-fault");
  });

  it("#8611: a run stopped by --max-budget-usd → fatal budget-capped, from the result subtype (not the tail)", () => {
    const c = classifyEvalFatal({ ...base, subtype: "error_max_budget_usd" });
    expect(c.fatal).toBe(true);
    expect(c.fatalClass).toBe("budget-capped");
    expect(c.reason).toMatch(/max-budget-usd/);
  });

  it("plain non-zero with no marker → NOT fatal (benign)", () => {
    const c = classifyEvalFatal({ ...base, stdoutTail: "Reached max turns; no artifact." });
    expect(c.fatal).toBe(false);
  });
});

describe("resolveBestEffortEvalOk (classify-fatal heartbeat)", () => {
  const FATAL_TAIL = {
    ok: false,
    exitCode: 1,
    abortedByTimeout: false,
    durationMs: 1234,
    stdoutTail: `Credit balance is too low. token ${SYNTH_SK_ANT}`,
    stderrTail: "",
  };

  it("FATAL credit tail → ok:false + scrubbed reason in sentryExtra (AC1)", () => {
    const d = resolveBestEffortEvalOk(FATAL_TAIL);
    expect(d.ok).toBe(false);
    expect(d.errorSummary).toMatch(/credit balance is too low/i);
    // Scrubbed tail present, secret absent (AC1 + AC6).
    expect(d.sentryExtra.stdoutTail).toContain("Credit balance is too low");
    expect(JSON.stringify(d.sentryExtra)).not.toContain(SYNTH_SK_ANT);
    expect(d.sentryExtra.fatalClass).toBe("credit-exhausted");
  });

  it("BENIGN max-turns non-zero → ok:true (monitor stays GREEN) + reason recorded (the #4730 carve-out)", () => {
    const d = resolveBestEffortEvalOk({
      ok: false,
      exitCode: 1,
      abortedByTimeout: false,
      durationMs: 42,
      stdoutTail: "Reached max turns with no artifact this cycle.",
      stderrTail: "",
    });
    expect(d.ok).toBe(true); // <-- flip-all would have made this false (false page)
    expect(d.errorSummary).toMatch(/non-zero/i);
    expect(d.sentryExtra.fatalClass).toBe("benign");
  });

  it("#8611: a capped run that EXITED 0 is still ok:false (the clean-exit shortcut must not hide it)", () => {
    const d = resolveBestEffortEvalOk({
      ok: true,
      exitCode: 0,
      abortedByTimeout: false,
      durationMs: 42,
      stdoutTail: "",
      stderrTail: "",
      subtype: "error_max_budget_usd",
    });
    expect(d.ok).toBe(false);
    expect(d.sentryExtra.fatalClass).toBe("budget-capped");
    expect(d.errorSummary).toMatch(/max-budget-usd/);
  });

  it("clean exit (ok:true) → ok:true, no reason", () => {
    const d = resolveBestEffortEvalOk({
      ok: true,
      exitCode: 0,
      abortedByTimeout: false,
      durationMs: 10,
      stdoutTail: "done",
      stderrTail: "",
    });
    expect(d.ok).toBe(true);
    expect(d.errorSummary).toBeUndefined();
  });
});

describe("AnthropicApiError (widened transport, #5674)", () => {
  let fetchSpy: ReturnType<typeof vi.fn>;
  beforeEach(() => {
    fetchSpy = vi.fn();
    vi.stubGlobal("fetch", fetchSpy);
  });
  afterEach(() => vi.unstubAllGlobals());

  it("throws a typed AnthropicApiError carrying status + scrubbed bodyExcerpt on non-ok", async () => {
    fetchSpy.mockResolvedValue(
      new Response(
        JSON.stringify({ type: "error", error: { type: "invalid_request_error", message: "Credit balance is too low" } }),
        { status: 400 },
      ),
    );
    const err = await postAnthropicMessage({
      apiKey: "sk-ant-" + "synthetic",
      model: "claude-sonnet-5-6",
      maxTokens: 1,
      messages: [{ role: "user", content: "ping" }],
    }).catch((e: unknown) => e);
    expect(err).toBeInstanceOf(AnthropicApiError);
    expect((err as AnthropicApiError).status).toBe(400);
    expect((err as AnthropicApiError).bodyExcerpt).toMatch(/credit balance is too low/i);
    // Backward-compatible message prefix (existing callers/tests match it).
    expect((err as Error).message).toContain("Anthropic API 400");
  });

  it("backward-compat: `Anthropic API <status>` substring still matches (AC8)", async () => {
    fetchSpy.mockResolvedValue(new Response("upstream error", { status: 503 }));
    await expect(
      postAnthropicMessage({
        apiKey: "sk-ant-" + "synthetic",
        model: "claude-sonnet-5-6",
        maxTokens: 1,
        messages: [{ role: "user", content: "x" }],
      }),
    ).rejects.toThrow("Anthropic API 503");
  });
});

describe("resolveOutputAwareOk — F1 retrofit (scheduled-output-missing extra is scrubbed)", () => {
  it("routes the stdout/stderr tails through formatTailForSentry (no raw sk-ant in the extra, AC2)", async () => {
    const octokit = octokitReturning([]); // no issue → output-missing
    await resolveOutputAwareOk({
      spawnOk: true,
      label: "scheduled-roadmap-review",
      runStartedAt: RUN_START,
      cronName: "cron-roadmap-review",
      octokit,
      verifyRetryDelayMs: 0, // #9272
      stdoutTail: `max-turns. leaked ${SYNTH_SK_ANT} here`,
      stderrTail: `boom ${SYNTH_GHS}`,
      exitCode: 0,
    });
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
    const extra = reportSilentFallbackSpy.mock.calls[0][1].extra as Record<string, unknown>;
    const serialized = JSON.stringify(extra);
    expect(serialized).not.toContain(SYNTH_SK_ANT);
    expect(serialized).not.toContain(SYNTH_GHS);
  });
});

// #5728 — heartbeat POST delivery robustness. The pre-fix postSentryHeartbeat
// POSTed ONCE and never inspected resp.ok, so (a) a transient 5xx/timeout/network
// drop of the OK check-in left a silent `missed` (the 2026-06-13→06-21 H3 class),
// and (b) a resolved non-2xx was treated as success. These tests pin the new
// contract: inspect resp.ok, bounded-retry on 5xx/network/timeout ONLY (never a
// 4xx), then fall back to reportSilentFallback once retries are exhausted. The
// retry wall-clock is bounded by construction (SENTRY_HEARTBEAT_TOTAL_BUDGET_MS,
// well under the 60-min check-in margin) — asserted structurally via the
// at-most-MAX_ATTEMPTS fetch-call cap, not a flaky timing assertion.
describe("postSentryHeartbeat — delivery robustness (#5728)", () => {
  const VALID_DOMAIN = "o4509.ingest.sentry.io";
  const VALID_PROJECT = "4509999";
  const VALID_PUBLIC_KEY = "abcdef0123456789abcdef0123456789";
  let fetchSpy: ReturnType<typeof vi.fn>;
  const logger = { info: vi.fn(), warn: vi.fn(), error: vi.fn() };

  const call = (ok = true) =>
    postSentryHeartbeat({
      ok,
      sentryMonitorSlug: "scheduled-community-monitor",
      cronName: "cron-community-monitor",
      logger,
    });

  beforeEach(() => {
    fetchSpy = vi.fn();
    vi.stubGlobal("fetch", fetchSpy);
    vi.stubEnv("SENTRY_INGEST_DOMAIN", VALID_DOMAIN);
    vi.stubEnv("SENTRY_PROJECT_ID", VALID_PROJECT);
    vi.stubEnv("SENTRY_PUBLIC_KEY", VALID_PUBLIC_KEY);
  });
  afterEach(() => {
    vi.unstubAllGlobals();
    vi.unstubAllEnvs();
    logger.info.mockClear();
    logger.warn.mockClear();
    logger.error.mockClear();
  });

  it("posts exactly once and does NOT fall back when the first POST succeeds (200)", async () => {
    fetchSpy.mockResolvedValue(new Response(null, { status: 202 }));
    await call(false); // ok:false avoids the best-effort cron-fires file write
    expect(fetchSpy).toHaveBeenCalledTimes(1);
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    // posts the error status on the documented ?status= query shape
    const url = fetchSpy.mock.calls[0][0] as string;
    expect(url).toContain(`/cron/scheduled-community-monitor/${VALID_PUBLIC_KEY}/?status=error`);
  });

  it("retries a transient 5xx and succeeds on the 200 — one effective check-in, no fallback", async () => {
    fetchSpy
      .mockResolvedValueOnce(new Response("upstream", { status: 503 }))
      .mockResolvedValueOnce(new Response(null, { status: 202 }));
    await call(false);
    expect(fetchSpy).toHaveBeenCalledTimes(2);
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("retries a transient network failure and succeeds on the 200 — no fallback", async () => {
    fetchSpy
      .mockRejectedValueOnce(new TypeError("fetch failed"))
      .mockResolvedValueOnce(new Response(null, { status: 202 }));
    await call(false);
    expect(fetchSpy).toHaveBeenCalledTimes(2);
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("treats a resolved non-2xx (all 5xx) as failure → bounded retries then ONE reportSilentFallback (today's silently-swallowed gap)", async () => {
    fetchSpy.mockResolvedValue(new Response("upstream", { status: 500 }));
    await call(false);
    // bounded — never more than MAX_ATTEMPTS POSTs
    expect(fetchSpy.mock.calls.length).toBeGreaterThanOrEqual(2);
    expect(fetchSpy.mock.calls.length).toBeLessThanOrEqual(3);
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
    expect(reportSilentFallbackSpy.mock.calls[0][1].feature).toBe("cron-sentry-heartbeat");
  });

  it("does NOT retry a 4xx (permanent bad-slug/DSN) — posts once, falls back immediately", async () => {
    fetchSpy.mockResolvedValue(new Response("bad request", { status: 400 }));
    await call(false);
    expect(fetchSpy).toHaveBeenCalledTimes(1);
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
  });

  it("exhausts retries on repeated timeouts then falls back once (bounded)", async () => {
    fetchSpy.mockRejectedValue(
      Object.assign(new Error("The operation timed out."), { name: "TimeoutError" }),
    );
    await call(false);
    // Lower bound is load-bearing: a regression that STOPPED retrying timeouts
    // (post once → straight to fallback) yields exactly 1 call, which is <= 3 and
    // would pass without it. Assert the retry actually fired, bounded by the cap.
    expect(fetchSpy.mock.calls.length).toBeGreaterThanOrEqual(2);
    expect(fetchSpy.mock.calls.length).toBeLessThanOrEqual(3);
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
  });
});

// ---------------------------------------------------------------------------
// digestIssueExistsForDate / isRealScheduledDigest (#5751) — producer-side
// date-dedup. Distinct from ensureScheduledAuditIssue's title-dedup (which
// INTENTIONALLY counts FAILED/audit stubs to avoid double-auditing): this read
// must EXCLUDE those stubs so a same-day recovery still files the real digest.
// ---------------------------------------------------------------------------

const CM_LABEL = "scheduled-community-monitor";
const CM_PREFIX = "[Scheduled] Community Monitor -";
const CM_DATE = "2026-06-30";
// #5786 — campaign-calendar carries a trailing ` (heartbeat)` title suffix that
// the widened matcher must accept via the optional titleSuffix arg.
const CC_LABEL = "scheduled-campaign-calendar";
const CC_PREFIX = "[Scheduled] Campaign Calendar -";
const CC_SUFFIX = " (heartbeat)";
const CC_DATE = "2026-06-15";

function octokitReturningIssues(
  issues: Array<{ title?: string | null; body?: string | null }>,
) {
  const request = vi.fn().mockResolvedValue({ data: issues });
  return { request } as unknown as Parameters<
    typeof digestIssueExistsForDate
  >[0]["octokit"] & { request: typeof request };
}

describe("isRealScheduledDigest", () => {
  it("matches a real digest with today's dated title", () => {
    expect(
      isRealScheduledDigest(
        { title: `${CM_PREFIX} ${CM_DATE}`, body: "## Platform Status" },
        CM_DATE,
        CM_PREFIX,
      ),
    ).toBe(true);
  });

  it("EXCLUDES the audit FAILED self-report (byte-identical dated title, hardcoded body)", () => {
    expect(
      isRealScheduledDigest(
        {
          title: `${CM_PREFIX} ${CM_DATE}`,
          body: "Automated FAILED self-report from `cron-community-monitor`.",
        },
        CM_DATE,
        CM_PREFIX,
      ),
    ).toBe(false);
  });

  it("EXCLUDES the no-platform `- FAILED` title (no date suffix)", () => {
    expect(
      isRealScheduledDigest(
        { title: `${CM_PREFIX} FAILED`, body: "misconfig" },
        CM_DATE,
        CM_PREFIX,
      ),
    ).toBe(false);
  });

  it("EXCLUDES a real digest for a DIFFERENT date (replay-stable anchor)", () => {
    expect(
      isRealScheduledDigest(
        { title: `${CM_PREFIX} 2026-06-29`, body: "## Platform Status" },
        CM_DATE,
        CM_PREFIX,
      ),
    ).toBe(false);
  });

  it("EXCLUDES a coincidental-date issue whose title merely ENDS in the date (positive-anchor)", () => {
    // A human/triage issue like `Investigate community drop 2026-06-30` ends in
    // today's date but is NOT the canonical digest title. The old
    // endsWith(date) check misclassified it as a real digest → would suppress
    // the genuine digest. The positive title-shape anchor closes that gap.
    expect(
      isRealScheduledDigest(
        { title: `Investigate community drop ${CM_DATE}`, body: "looks low" },
        CM_DATE,
        CM_PREFIX,
      ),
    ).toBe(false);
  });

  it("EXCLUDES an LLM-drifted `- FAILED - <date>` title (positive-anchor)", () => {
    // A drifted title that both ends in the date AND carries `- FAILED` would
    // have slipped past endsWith(date) (the dead /-FAILED$/ belt only matched a
    // trailing FAILED). Only the exact canonical title counts now.
    expect(
      isRealScheduledDigest(
        { title: `${CM_PREFIX} FAILED - ${CM_DATE}`, body: "## Platform Status" },
        CM_DATE,
        CM_PREFIX,
      ),
    ).toBe(false);
  });

  // #5786 — campaign-calendar's producer digest carries a trailing
  // ` (heartbeat)` suffix (STEP 2.5). The widened matcher must accept it via
  // the optional titleSuffix arg (AC4).
  it("matches a suffixed campaign-calendar digest when titleSuffix is supplied (AC4)", () => {
    expect(
      isRealScheduledDigest(
        {
          title: `${CC_PREFIX} ${CC_DATE}${CC_SUFFIX}`,
          body: "## Campaign Calendar\nupcoming",
        },
        CC_DATE,
        CC_PREFIX,
        CC_SUFFIX,
      ),
    ).toBe(true);
  });

  it("REJECTS the bare campaign-calendar title (the FAILED-audit fallback shape) when titleSuffix is required (AC4)", () => {
    expect(
      isRealScheduledDigest(
        { title: `${CC_PREFIX} ${CC_DATE}`, body: "## Campaign Calendar" },
        CC_DATE,
        CC_PREFIX,
        CC_SUFFIX,
      ),
    ).toBe(false);
  });
});

describe("digestIssueExistsForDate", () => {
  it("returns true when a real digest exists for the date", async () => {
    const octokit = octokitReturningIssues([
      { title: `${CM_PREFIX} ${CM_DATE}`, body: "## Platform Status" },
    ]);
    const exists = await digestIssueExistsForDate({
      label: CM_LABEL,
      date: CM_DATE,
      cronName: "cron-community-monitor",
      titlePrefix: CM_PREFIX,
      octokit,
    });
    expect(exists).toBe(true);
  });

  it("returns false when only a FAILED audit stub exists (does NOT suppress a real digest)", async () => {
    const octokit = octokitReturningIssues([
      {
        title: `${CM_PREFIX} ${CM_DATE}`,
        body: "Automated FAILED self-report from `cron-community-monitor`.",
      },
    ]);
    const exists = await digestIssueExistsForDate({
      label: CM_LABEL,
      date: CM_DATE,
      cronName: "cron-community-monitor",
      titlePrefix: CM_PREFIX,
      octokit,
    });
    expect(exists).toBe(false);
  });

  it("reads the fresh LIST endpoint (sort=created desc, state=all, labels)", async () => {
    const octokit = octokitReturningIssues([]);
    await digestIssueExistsForDate({
      label: CM_LABEL,
      date: CM_DATE,
      cronName: "cron-community-monitor",
      titlePrefix: CM_PREFIX,
      octokit,
    });
    const [route, params] = octokit.request.mock.calls[0];
    expect(route).toBe("GET /repos/{owner}/{repo}/issues");
    expect(params).toMatchObject({
      labels: CM_LABEL,
      state: "all",
      sort: "created",
      direction: "desc",
    });
  });

  it("fails OPEN (returns false) and reports when the LIST read throws", async () => {
    const request = vi.fn().mockRejectedValue(new Error("GitHub 502"));
    const octokit = { request } as unknown as Parameters<
      typeof digestIssueExistsForDate
    >[0]["octokit"];
    const exists = await digestIssueExistsForDate({
      label: CM_LABEL,
      date: CM_DATE,
      cronName: "cron-community-monitor",
      titlePrefix: CM_PREFIX,
      octokit,
    });
    expect(exists).toBe(false);
    expect(reportSilentFallbackSpy).toHaveBeenCalled();
    expect(
      reportSilentFallbackSpy.mock.calls.some(
        (c) => c[1]?.op === "digest-dedup-read-failed",
      ),
    ).toBe(true);
  });

  // #5786 — campaign-calendar threads its ` (heartbeat)` suffix through (AC4).
  it("matches a suffixed campaign-calendar digest when titleSuffix is threaded through", async () => {
    const octokit = octokitReturningIssues([
      {
        title: `${CC_PREFIX} ${CC_DATE}${CC_SUFFIX}`,
        body: "## Campaign Calendar\nupcoming",
      },
    ]);
    const exists = await digestIssueExistsForDate({
      label: CC_LABEL,
      date: CC_DATE,
      cronName: "cron-campaign-calendar",
      titlePrefix: CC_PREFIX,
      titleSuffix: CC_SUFFIX,
      octokit,
    });
    expect(exists).toBe(true);
  });

  it("does NOT match the bare campaign-calendar title when titleSuffix is required", async () => {
    const octokit = octokitReturningIssues([
      { title: `${CC_PREFIX} ${CC_DATE}`, body: "## Campaign Calendar" },
    ]);
    const exists = await digestIssueExistsForDate({
      label: CC_LABEL,
      date: CC_DATE,
      cronName: "cron-campaign-calendar",
      titlePrefix: CC_PREFIX,
      titleSuffix: CC_SUFFIX,
      octokit,
    });
    expect(exists).toBe(false);
  });
});

// ---------------------------------------------------------------------------
// #4861 — postSentryHeartbeat silent-skip is now LOUD. The unset/malformed-env
// branches previously logged at info/warn and returned; a blank heartbeat env
// then paged nowhere. They now route through the DEBOUNCED warn wrapper
// (mirrorWarnWithDebounce → warnSilentFallback → @sentry/nextjs SDK via
// SENTRY_DSN, a DIFFERENT var from the three ingest vars), so the loud path
// lands even when the ingest vars are blank. The early return is preserved (the
// change is observability, not control flow) — the POST is never attempted.
// ---------------------------------------------------------------------------
describe("postSentryHeartbeat — loud silent-skip on unset/malformed env (#4861)", () => {
  const VALID_DOMAIN = "o4509.ingest.sentry.io";
  const VALID_PROJECT = "4509999";
  const VALID_PUBLIC_KEY = "abcdef0123456789abcdef0123456789";
  let fetchSpy: ReturnType<typeof vi.fn>;
  const logger = { info: vi.fn(), warn: vi.fn(), error: vi.fn() };

  const call = () =>
    postSentryHeartbeat({
      ok: false, // avoids the best-effort cron-fires file write
      sentryMonitorSlug: "scheduled-content-publisher",
      cronName: "cron-content-publisher",
      logger,
    });

  beforeEach(() => {
    fetchSpy = vi.fn();
    vi.stubGlobal("fetch", fetchSpy);
    mirrorWarnWithDebounceSpy.mockClear();
    warnSilentFallbackSpy.mockClear();
    logger.info.mockClear();
    logger.warn.mockClear();
  });
  afterEach(() => {
    vi.unstubAllGlobals();
    vi.unstubAllEnvs();
  });

  it("unset ingest var → mirrorWarnWithDebounce op=heartbeat-env-unset; POST NOT attempted", async () => {
    // Only two of three ingest vars set → unset branch.
    vi.stubEnv("SENTRY_INGEST_DOMAIN", VALID_DOMAIN);
    vi.stubEnv("SENTRY_PROJECT_ID", VALID_PROJECT);
    vi.stubEnv("SENTRY_PUBLIC_KEY", "");
    await call();
    expect(fetchSpy).not.toHaveBeenCalled();
    expect(mirrorWarnWithDebounceSpy).toHaveBeenCalledTimes(1);
    const [, ctx, key, errorClass] = mirrorWarnWithDebounceSpy.mock.calls[0];
    expect((ctx as { op: string }).op).toBe("heartbeat-env-unset");
    expect((ctx as { feature: string }).feature).toBe("cron-sentry-heartbeat");
    expect((ctx as { tags: { cron: string } }).tags.cron).toBe("cron-content-publisher");
    // Debounce keyed on (cronName, op) so ~45 crons sharing this env do not flood.
    expect(key).toBe("cron-content-publisher");
    expect(errorClass).toBe("heartbeat-env-unset");
  });

  it("malformed ingest var → mirrorWarnWithDebounce op=heartbeat-env-malformed; POST NOT attempted", async () => {
    vi.stubEnv("SENTRY_INGEST_DOMAIN", "not-a-sentry-domain");
    vi.stubEnv("SENTRY_PROJECT_ID", VALID_PROJECT);
    vi.stubEnv("SENTRY_PUBLIC_KEY", VALID_PUBLIC_KEY);
    await call();
    expect(fetchSpy).not.toHaveBeenCalled();
    expect(mirrorWarnWithDebounceSpy).toHaveBeenCalledTimes(1);
    const [, ctx, , errorClass] = mirrorWarnWithDebounceSpy.mock.calls[0];
    expect((ctx as { op: string }).op).toBe("heartbeat-env-malformed");
    expect(errorClass).toBe("heartbeat-env-malformed");
  });

  it("valid env still POSTs and does NOT emit a warn (no regression)", async () => {
    fetchSpy.mockResolvedValue(new Response(null, { status: 202 }));
    vi.stubEnv("SENTRY_INGEST_DOMAIN", VALID_DOMAIN);
    vi.stubEnv("SENTRY_PROJECT_ID", VALID_PROJECT);
    vi.stubEnv("SENTRY_PUBLIC_KEY", VALID_PUBLIC_KEY);
    await call();
    expect(fetchSpy).toHaveBeenCalledTimes(1);
    expect(mirrorWarnWithDebounceSpy).not.toHaveBeenCalled();
  });
});

// ---------------------------------------------------------------------------
// ensureDedupIssue (#2756 starvation backstop) — a stable-title, open-issue
// dedup sibling of ensureScheduledAuditIssue. Reuses the same read shape
// (labels, sort:created desc, per_page:30) but matches the EXACT title and
// scopes the dedup read to OPEN issues so an auto-closed prior alert never
// suppresses a fresh drought (the standing-condition contract).
// ---------------------------------------------------------------------------
describe("ensureDedupIssue (stable-title standing alert)", () => {
  function octokit(existing: Array<{ title: string; number: number }>) {
    const request = vi.fn(async (route: string) => {
      if (route === "GET /repos/{owner}/{repo}/issues") return { data: existing };
      return { data: { number: 4242 } };
    });
    return { request } as unknown as Parameters<typeof ensureDedupIssue>[0];
  }

  it("creates the issue when no open issue with the exact title exists", async () => {
    const client = octokit([{ title: "Some other alert", number: 7 }]);
    const res = await ensureDedupIssue(client, {
      title: "Content starvation: schedule empty",
      body: "drought",
      labels: ["action-required"],
      missRetryDelayMs: 0,
    });
    expect(res.created).toBe(true);
    const calls = (client.request as unknown as ReturnType<typeof vi.fn>).mock.calls;
    // GET, bounded re-read (the index-lag retry), then POST
    expect(calls[0][0]).toBe("GET /repos/{owner}/{repo}/issues");
    expect(calls[0][1].state).toBe("open");
    expect(calls[0][1].sort).toBe("created");
    expect(calls[0][1].direction).toBe("desc");
    expect(calls[0][1].per_page).toBe(30);
    expect(calls[1][0]).toBe("GET /repos/{owner}/{repo}/issues");
    expect(calls[2][0]).toBe("POST /repos/{owner}/{repo}/issues");
  });

  it("does NOT create a duplicate when an open issue with the exact title exists", async () => {
    const client = octokit([
      { title: "Content starvation: schedule empty", number: 99 },
    ]);
    const res = await ensureDedupIssue(client, {
      title: "Content starvation: schedule empty",
      body: "drought",
      labels: ["action-required"],
      missRetryDelayMs: 0,
    });
    expect(res.created).toBe(false);
    expect(res.issueNumber).toBe(99);
    const calls = (client.request as unknown as ReturnType<typeof vi.fn>).mock.calls;
    expect(calls.length).toBe(1); // GET only, no POST
  });

  it("does NOT create a duplicate when the issue appears on the re-read (index lag)", async () => {
    let n = 0;
    const request = vi.fn(async (route: string) => {
      if (route === "GET /repos/{owner}/{repo}/issues") {
        n++;
        return {
          data:
            n === 1
              ? []
              : [{ title: "Content starvation: schedule empty", number: 88 }],
        };
      }
      return { data: { number: 4242 } };
    });
    const client = {
      request,
    } as unknown as Parameters<typeof ensureDedupIssue>[0];
    const res = await ensureDedupIssue(client, {
      title: "Content starvation: schedule empty",
      body: "drought",
      labels: ["action-required"],
      missRetryDelayMs: 0,
    });
    expect(res.created).toBe(false);
    expect(res.issueNumber).toBe(88);
    expect(
      request.mock.calls.filter(
        ([r]) => r === "POST /repos/{owner}/{repo}/issues",
      ),
    ).toHaveLength(0);
  });
});

// #cost-attribution (plan Phase 3, AC6 security F1) — getAnthropicAdminReport
// MUST mirror postAnthropicMessage's two redaction properties: the network-catch
// rethrow carries neither the admin key nor request context, and the non-ok body
// excerpt routes through formatTailForSentry.
describe("getAnthropicAdminReport (Admin transport redaction, security F1)", () => {
  const ADMIN_KEY = "sk-ant-admin01-" + "synthetic";
  let fetchSpy: ReturnType<typeof vi.fn>;
  beforeEach(() => {
    fetchSpy = vi.fn();
    vi.stubGlobal("fetch", fetchSpy);
  });
  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("sends x-api-key + version headers and appends array query params (group_by[])", async () => {
    fetchSpy.mockResolvedValue(new Response(JSON.stringify({ data: [] }), { status: 200 }));
    await getAnthropicAdminReport({
      adminKey: ADMIN_KEY,
      path: "/v1/organizations/usage_report/messages",
      query: { starting_at: "2026-07-08", bucket_width: "1d", "group_by[]": ["model"] },
    });
    const [url, init] = fetchSpy.mock.calls[0] as [URL, RequestInit & { headers: Record<string, string> }];
    expect(url.toString()).toContain("group_by%5B%5D=model");
    expect(url.toString()).toContain("bucket_width=1d");
    expect(init.method).toBe("GET");
    expect(init.headers["x-api-key"]).toBe(ADMIN_KEY);
    expect(init.headers["anthropic-version"]).toBe("2023-06-01");
  });

  it("network-catch rethrow contains NEITHER the admin key NOR request context", async () => {
    fetchSpy.mockRejectedValue(
      new TypeError(`fetch failed to https://api.anthropic.com with x-api-key ${ADMIN_KEY}`),
    );
    const err = await getAnthropicAdminReport({
      adminKey: ADMIN_KEY,
      path: "/v1/organizations/cost_report",
      query: {},
    }).catch((e: Error) => e);
    expect(err).toBeInstanceOf(Error);
    expect((err as Error).message).not.toContain(ADMIN_KEY);
    expect((err as Error).message).toBe("Anthropic Admin API request failed (TypeError)");
  });

  it("non-ok throws a typed AnthropicApiError with the status (401/403 classifiable)", async () => {
    fetchSpy.mockResolvedValue(new Response("forbidden", { status: 403 }));
    const err = await getAnthropicAdminReport({
      adminKey: ADMIN_KEY,
      path: "/v1/organizations/cost_report",
      query: {},
    }).catch((e: Error) => e);
    expect(err).toBeInstanceOf(AnthropicApiError);
    expect((err as AnthropicApiError).status).toBe(403);
  });
});

// ---------------------------------------------------------------------------
// #6750 A1 pin 2 — `retryEligible` is an IDENTITY test, and OMISSION is the
// dangerous direction.
// ---------------------------------------------------------------------------
// `const failed = threw && !heartbeatOk && retryEligible !== false;`
//
// Both arms are pinned because only the PAIR proves the field is load-bearing:
// asserting the `false` arm alone passes against an implementation that ignores
// the field entirely and never retries. The omitted arm is what makes the
// `false` arm mean something.
//
// Why this matters for the cohort (ADR-126 amendment): consuming
// safeCommitAndPr's return value LOWERS heartbeatOk. On a run that also threw,
// that flips `failed` true → {retry:true} → Inngest replays and re-spawns the
// agent (real API spend, duplicate artifacts) against a workspace the handler's
// `finally` already deleted — a replay that was never capable of recovery.
// So `retryEligible: false` is a PREREQUISITE for return-value consumption,
// never a peer of it.
describe("finalizeOutputAwareHeartbeat — retryEligible identity (#6750 A1 pin 2)", () => {
  const VALID_DOMAIN = "o4509.ingest.sentry.io";
  const VALID_PROJECT = "4509999";
  const VALID_PUBLIC_KEY = "abcdef0123456789abcdef0123456789";
  let fetchSpy: ReturnType<typeof vi.fn>;

  // Described behaviourally rather than as a literal call: the helper also
  // requires `step`, `sentryMonitorSlug`, `cronName` and `logger`, so an
  // abbreviated literal would not typecheck.
  const finalize = async (opts: { retryEligible?: boolean }) => {
    const step = {
      run: vi.fn(async (_id: string, fn: () => Promise<unknown>) => fn()),
    };
    const logger = { warn: vi.fn(), info: vi.fn(), error: vi.fn() };
    const { retry } = await finalizeOutputAwareHeartbeat({
      // The failure shape the cohort actually hits: the body threw AND produced
      // no verified output, on a NON-final attempt (0 of 2).
      threw: true,
      heartbeatOk: false,
      attempt: 0,
      maxAttempts: 2,
      sentryMonitorSlug: "scheduled-growth-audit",
      cronName: "cron-growth-audit",
      step: step as unknown as Parameters<
        typeof finalizeOutputAwareHeartbeat
      >[0]["step"],
      logger: logger as unknown as Parameters<
        typeof finalizeOutputAwareHeartbeat
      >[0]["logger"],
      ...("retryEligible" in opts ? { retryEligible: opts.retryEligible } : {}),
    });
    return { retry, step, logger };
  };

  beforeEach(() => {
    fetchSpy = vi.fn().mockResolvedValue(new Response(null, { status: 202 }));
    vi.stubGlobal("fetch", fetchSpy);
    vi.stubEnv("SENTRY_INGEST_DOMAIN", VALID_DOMAIN);
    vi.stubEnv("SENTRY_PROJECT_ID", VALID_PROJECT);
    vi.stubEnv("SENTRY_PUBLIC_KEY", VALID_PUBLIC_KEY);
  });
  afterEach(() => {
    vi.unstubAllGlobals();
    vi.unstubAllEnvs();
  });

  it("retryEligible: false → terminal {retry:false} and exactly ONE ?status=error check-in", async () => {
    const { retry, step } = await finalize({ retryEligible: false });
    expect(retry).toBe(false);
    // The heartbeat step DID run — the run reports honestly instead of
    // silently retrying into a torn-down workspace.
    const ids = step.run.mock.calls.map((c) => c[0]);
    expect(ids).toContain("sentry-heartbeat");
    expect(fetchSpy).toHaveBeenCalledTimes(1);
    const url = fetchSpy.mock.calls[0][0] as string;
    expect(url).toContain(
      `/cron/scheduled-growth-audit/${VALID_PUBLIC_KEY}/?status=error`,
    );
    // Anchored: it must be the ERROR status, not merely "a check-in".
    expect(url).not.toContain("?status=ok");
  });

  it("retryEligible OMITTED → {retry:true} and the heartbeat step is NEVER run (byte-identical to pre-#6714 behaviour)", async () => {
    const { retry, step } = await finalize({});
    expect(retry).toBe(true);
    const ids = step.run.mock.calls.map((c) => c[0]);
    expect(ids).not.toContain("sentry-heartbeat");
    // No check-in of ANY colour is posted on a non-final retry — posting one
    // here is what the memoization-safety rule forbids.
    expect(fetchSpy).not.toHaveBeenCalled();
  });

  it("retryEligible: true is explicitly identical to omitting it (the field is a !== false identity test, not a truthiness test)", async () => {
    const omitted = await finalize({});
    const explicitTrue = await finalize({ retryEligible: true });
    expect(explicitTrue.retry).toBe(omitted.retry);
    expect(explicitTrue.retry).toBe(true);
  });
});

// ---------------------------------------------------------------------------
// #6750 — artifactCommittedSince: the FRESHNESS probe.
// ---------------------------------------------------------------------------
// digestCommittedOnDefaultBranch is an EXISTENCE probe on an exact path. It is
// sound evidence of "this run's artifact landed" only when the artifact is
// date-named (a new file per run). Six of the seven cohort producers overwrite
// a permanent file or directory, so the contents API returns 200 forever and an
// existence probe there is a guard that CAN NEVER FAIL — the same always-green
// defect this work exists to close, reproduced inside the fix.
//
// This probe asks a different question: did a commit matching THIS cron's own
// message anchor land on the default branch within the dedup window? That is
// the mechanism scripts/cron-artifact-age.sh already trusts.
describe("artifactCommittedSince (#6750 freshness probe)", () => {
  const SINCE = "2026-07-28T00:00:00.000Z";
  const ANCHOR = "docs: update competitive intelligence report";

  const octokitReturningCommits = (messages: string[]) => {
    const request = vi
      .fn()
      .mockResolvedValue({ data: messages.map((m) => ({ commit: { message: m } })) });
    return { request } as unknown as Parameters<
      typeof artifactCommittedSince
    >[0]["octokit"] & { request: typeof request };
  };

  it("returns TRUE when a commit matching the anchor landed in the window", async () => {
    const octokit = octokitReturningCommits([
      "chore: unrelated",
      "docs: update competitive intelligence report (#123)",
    ]);
    await expect(
      artifactCommittedSince({
        anchorPrefix: ANCHOR,
        sinceIso: SINCE,
        cronName: "cron-competitive-analysis",
        octokit,
      }),
    ).resolves.toBe(true);
  });

  it("queries the DEFAULT branch and passes `since` through (a probe on the wrong ref or window proves nothing)", async () => {
    const octokit = octokitReturningCommits(["docs: update competitive intelligence report"]);
    await artifactCommittedSince({
      anchorPrefix: ANCHOR,
      sinceIso: SINCE,
      cronName: "cron-competitive-analysis",
      octokit,
    });
    expect(octokit.request).toHaveBeenCalledTimes(1);
    const [route, params] = octokit.request.mock.calls[0];
    expect(route).toBe("GET /repos/{owner}/{repo}/commits");
    expect(params.sha).toBe("main");
    expect(params.since).toBe(SINCE);
  });

  it("returns FALSE when commits landed but NONE match the anchor (the near-miss)", async () => {
    // Near-miss fixture: a plausible sibling cron's message in the same window.
    // Without the anchor this would pass, which is the whole point.
    const octokit = octokitReturningCommits([
      "docs: weekly growth audit",
      "docs: update competitive intelligence REPORT",
      "fix: docs: update competitive intelligence report",
    ]);
    await expect(
      artifactCommittedSince({
        anchorPrefix: ANCHOR,
        sinceIso: SINCE,
        cronName: "cron-competitive-analysis",
        octokit,
      }),
    ).resolves.toBe(false);
  });

  it("returns FALSE on an empty window", async () => {
    await expect(
      artifactCommittedSince({
        anchorPrefix: ANCHOR,
        sinceIso: SINCE,
        cronName: "cron-competitive-analysis",
        octokit: octokitReturningCommits([]),
      }),
    ).resolves.toBe(false);
  });

  it("FAILS CLOSED toward spawning on a read error, and reports it", async () => {
    const request = vi.fn().mockRejectedValue(Object.assign(new Error("boom"), { status: 500 }));
    const octokit = { request } as unknown as Parameters<
      typeof artifactCommittedSince
    >[0]["octokit"];
    await expect(
      artifactCommittedSince({
        anchorPrefix: ANCHOR,
        sinceIso: SINCE,
        cronName: "cron-competitive-analysis",
        octokit,
      }),
    ).resolves.toBe(false);
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
  });

  // A degraded 200 must never read as a match. Pinned across every shape the
  // API can actually degrade into, not just `data: null` — "not evidence" is
  // the invariant, and one shape cannot establish it over a set.
  it.each([
    ["data: null", { data: null }],
    ["missing data key", {}],
    ["null response", null],
    ["array of empty objects", { data: [{}] }],
    ["array of non-objects", { data: ["docs: update competitive intelligence report"] }],
  ])("degraded 200 (%s) resolves FALSE without throwing", async (_label, payload) => {
    const request = vi.fn().mockResolvedValue(payload);
    const octokit = { request } as unknown as Parameters<
      typeof artifactCommittedSince
    >[0]["octokit"];
    await expect(
      artifactCommittedSince({
        anchorPrefix: ANCHOR,
        sinceIso: SINCE,
        cronName: "cron-competitive-analysis",
        octokit,
      }),
    ).resolves.toBe(false);
  });

  // #6750 review F1 — the defect the date-bound anchor closes.
  it("does NOT match a PREVIOUS day's artifact that merged after midnight", async () => {
    // safeCommitAndPr's PR title is `<commitMessage> <run date>`; the squash
    // merge carries it into the subject. This commit is YESTERDAY's artifact,
    // merged 00:20 today — so it sits inside today's `since` window.
    const octokit = octokitReturningCommits([
      "docs: update competitive intelligence report 2026-07-27 (#1234)",
    ]);
    await expect(
      artifactCommittedSince({
        anchorPrefix: "docs: update competitive intelligence report 2026-07-28",
        sinceIso: SINCE,
        cronName: "cron-competitive-analysis",
        octokit,
      }),
    ).resolves.toBe(false);
  });

  it("DOES match today's artifact by its dated PR-title subject", async () => {
    const octokit = octokitReturningCommits([
      "docs: update competitive intelligence report 2026-07-28 (#1235)",
    ]);
    await expect(
      artifactCommittedSince({
        anchorPrefix: "docs: update competitive intelligence report 2026-07-28",
        sinceIso: SINCE,
        cronName: "cron-competitive-analysis",
        octokit,
      }),
    ).resolves.toBe(true);
  });

  it("escapes regex metacharacters in the prefix (a conventional-commit scope is not a group)", async () => {
    // `fix(seo): ...` contains ( ) — unescaped these would be a capture group
    // and the anchor would match a DIFFERENT string than the literal.
    const octokit = octokitReturningCommits(["fixseo: weekly SEO/AEO audit fixes 2026-07-28"]);
    await expect(
      artifactCommittedSince({
        anchorPrefix: "fix(seo): weekly SEO/AEO audit fixes 2026-07-28",
        sinceIso: SINCE,
        cronName: "cron-seo-aeo-audit",
        octokit,
      }),
    ).resolves.toBe(false);
  });
});

// #8726 (plan S4) — the deferral helpers. The check runs INSIDE the step, where
// the DeployInProgressError is still live; the verdict is what crosses the step
// boundary, because the class does not.
describe("isFinalAttempt / deferDeployOnFinalAttempt / unwrapSetupVerdict (#8726)", () => {
  const ws = { ephemeralRoot: "/tmp/x", spawnCwd: "/tmp/x/repo" };

  it("isFinalAttempt matches the SDK's StepFailed choice when maxAttempts is present", () => {
    expect(isFinalAttempt({ attempt: 0, maxAttempts: 2 })).toBe(false);
    expect(isFinalAttempt({ attempt: 1, maxAttempts: 2 })).toBe(true);
    expect(isFinalAttempt({ attempt: 0, maxAttempts: 1 })).toBe(true);
  });

  it("isFinalAttempt reads 'final' when maxAttempts is absent (the documented divergence from the SDK)", () => {
    expect(isFinalAttempt({ attempt: 0, maxAttempts: undefined })).toBe(true);
    expect(isFinalAttempt({ attempt: 1, maxAttempts: undefined })).toBe(true);
    expect(isFinalAttempt({})).toBe(true);
  });

  it("a non-final attempt rethrows the SAME DeployInProgressError, so Inngest retries the step", async () => {
    const err = new DeployInProgressError("cron-x", 1234);
    await expect(
      deferDeployOnFinalAttempt(async () => { throw err; }, { attempt: 0, maxAttempts: 2 }),
    ).rejects.toBe(err);
  });

  it("the final attempt returns a JSON-plain deploy-deferred verdict", async () => {
    const v = await deferDeployOnFinalAttempt(
      async () => { throw new DeployInProgressError("cron-x", 1234); },
      { attempt: 1, maxAttempts: 2 },
    );
    expect(v).toEqual({ kind: "deploy-deferred", leaseAgeMs: 1234 });
    expect(JSON.parse(JSON.stringify(v))).toEqual(v);
  });

  it("with maxAttempts absent the deferral returns on attempt 0 (no retry)", async () => {
    const v = await deferDeployOnFinalAttempt(
      async () => { throw new DeployInProgressError("cron-x", 5); },
      { attempt: 0, maxAttempts: undefined },
    );
    expect(v.kind).toBe("deploy-deferred");
  });

  it("any other error is rethrown unchanged, even on the final attempt", async () => {
    const err = new Error("git clone failed");
    await expect(
      deferDeployOnFinalAttempt(async () => { throw err; }, { attempt: 1, maxAttempts: 2 }),
    ).rejects.toBe(err);
  });

  it("success returns the workspace as a ready verdict", async () => {
    await expect(
      deferDeployOnFinalAttempt(async () => ws, { attempt: 0, maxAttempts: 2 }),
    ).resolves.toEqual({ kind: "ready", workspace: ws });
  });

  it("unwrapSetupVerdict re-materializes the deferral with the cron name and lease age", () => {
    let thrown: unknown;
    try {
      unwrapSetupVerdict({ kind: "deploy-deferred", leaseAgeMs: 42 }, "cron-x");
    } catch (e) {
      thrown = e;
    }
    expect(thrown).toBeInstanceOf(DeployInProgressError);
    expect(thrown).toMatchObject({ cronName: "cron-x", leaseAgeMs: 42 });
    expect(unwrapSetupVerdict({ kind: "ready", workspace: ws }, "cron-x")).toEqual(ws);
  });

  it("unwrapSetupVerdict accepts the pre-#8726 memoized shape (a run resuming across the deploy)", () => {
    expect(unwrapSetupVerdict(ws, "cron-x")).toEqual(ws);
  });
});
