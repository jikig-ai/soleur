// Unit tests for the git-lock marker telemetry hook (#6184 observability follow-up):
// the pure extractor, tool_response coercion, and the PostToolUse hook's fail-open
// classification (wedge → error, diag-only → warn, non-Bash → no-op).
import { describe, test, expect } from "vitest";
import { readFileSync, readdirSync, existsSync } from "fs";
import { join } from "path";
import {
  extractGitLockMarkers,
  toolResponseToText,
  createGitLockMarkerHook,
} from "../server/git-lock-marker-telemetry";

const DIAG =
  "SOLEUR_GIT_LOCK_DIAG file=.git/config.lock type=chardevice owner=nobody perms=666 mtime=1 age=1140 mount=tmpfs rdev=1:3 whiteout=no";
const UNREMOVABLE =
  'SOLEUR_GIT_LOCK_UNREMOVABLE file=.git/config.lock type=chardevice rdev=1:3 errno=none reason=non-regular-lock hint="observed non-regular config lock"';
const WEDGE =
  "worktree wedge: could not apply shared-config prerequisites in .git (see errors above).";
const TEMP_WEDGED =
  'SOLEUR_GIT_LOCK_TEMP_WEDGED file=config.soleur-tmp type=temp-write-failed reason=lockless-temp-unwritable hint="glob mask"';
// #5934 config-target-masked wedge (this PR): the LIVE root cause + the two adjacent
// telemetry-blind markers (NO_GIT_REPOSITORY gate, SOLEUR_FEATURE_PUSH_FAILED) + the
// [error]-prefixed "worktree wedge:" line emitted through headless_or_stderr.
const CONFIG_TARGET_MASKED =
  "SOLEUR_GIT_CONFIG_TARGET_MASKED file=config reason=target-bind-mount";
const CONFIG_TARGET_MASKED_REMEDY =
  "SOLEUR_GIT_CONFIG_TARGET_MASKED file=config reason=bare-under-mask remedy=host-pre-seed-.git/config-before-bwrap-mask see=#6191,#5934";
const FEATURE_PUSH_FAILED = "SOLEUR_FEATURE_PUSH_FAILED branch=feat-x";
const NO_GIT_REPO =
  "NO_GIT_REPOSITORY: cannot run a worktree operation — the workspace has no git checkout.";
const WEDGE_PREFIXED =
  "[error] worktree wedge: could not apply shared-config prerequisites in .git";
// A benign non-bare-skip-under-mask diagnostic (D3): a masked config on a non-bare clone
// where the bare surgery is correctly skipped — mirrored, but NOT a wedge (creation proceeds).
const MASK_SKIP =
  'SOLEUR_GIT_CONFIG_MASK_SKIP file=config reason=non-bare-skip hint="masked config on a non-bare clone; bare surgery skipped"';
// #5934 round-3: verify_worktree_created's path-mismatch exit — the LIVE round-2 failure
// (a relative GIT_ROOT made the expected path relative while git reported it absolute). Was
// silent to every sink; now a mirrored WEDGE.
const WORKTREE_VERIFY_FAILED =
  "SOLEUR_GIT_WORKTREE_VERIFY_FAILED reason=path-mismatch branch=feat-x expected=.git/.worktrees/feat-x actual=/workspaces/abc/.git/.worktrees/feat-x";

describe("extractGitLockMarkers", () => {
  test("pulls each marker sentinel out of surrounding bash noise", () => {
    const text = ["Preparing worktree", DIAG, "  updating files", UNREMOVABLE, "done"].join("\n");
    const markers = extractGitLockMarkers(text);
    expect(markers.map((m) => m.line)).toEqual([DIAG, UNREMOVABLE]);
  });

  test("classifies UNREMOVABLE / TEMP_WEDGED / 'worktree wedge' as wedged; DIAG as not", () => {
    expect(extractGitLockMarkers(DIAG)[0]?.wedged).toBe(false);
    expect(extractGitLockMarkers(UNREMOVABLE)[0]?.wedged).toBe(true);
    expect(extractGitLockMarkers(WEDGE)[0]?.wedged).toBe(true);
    expect(extractGitLockMarkers(TEMP_WEDGED)[0]?.wedged).toBe(true);
  });

  test("classifies IDENTITY_WEDGED as wedged; IDENTITY_DIAG as a benign (mirrored) marker", () => {
    const identityWedged =
      "SOLEUR_GIT_LOCK_IDENTITY_WEDGED source=ensure_worktree_identity reason=native-eexist file=config";
    const identityCommonDir =
      "SOLEUR_GIT_LOCK_IDENTITY_WEDGED source=ensure_worktree_identity reason=common-dir-unresolved file=config";
    const identityDiag =
      "SOLEUR_GIT_LOCK_IDENTITY_DIAG source=ensure_worktree_identity reason=identity-drift-set-from-global";
    expect(extractGitLockMarkers(identityWedged)[0]?.wedged).toBe(true);
    expect(extractGitLockMarkers(identityCommonDir)[0]?.wedged).toBe(true);
    // Benign precondition marker: mirrored (MARKER_RE) but NOT a wedge (excluded from WEDGE_RE),
    // so a successful drift-set never pages as wedged=true / log.error.
    expect(extractGitLockMarkers(identityDiag).length).toBe(1);
    expect(extractGitLockMarkers(identityDiag)[0]?.wedged).toBe(false);
  });

  test("matches the SOLEUR_BOOTSTRAP_* family (#8287), none classified as a wedge", () => {
    // Membership by PREFIX: the family is owned by one library whose header is the contract.
    // Three representative arms — the consumer-side refusals the drift guard actually
    // collects from provision-hetzner.sh, plus one library-emitted marker — and the
    // destructive-write acknowledgement, whose INPUT_REQUIRED line names NO variable by
    // design. None is a wedge: each is a refusal working as designed or a customer-layout
    // cause, and paging on it is noise.
    const rows = [
      "SOLEUR_BOOTSTRAP_LIB_MISSING path=/nonexistent/scripts/lib/operator-script.sh",
      "SOLEUR_BOOTSTRAP_LIB_INCOMPATIBLE need=1 got=0",
      "SOLEUR_BOOTSTRAP_BAD_ARG var=SOLEUR_OP_LIB reason=must-be-absolute value=oplib.sh",
      "SOLEUR_BOOTSTRAP_INPUT_REQUIRED class=2 prompt=Create the billable probe server now?",
      "SOLEUR_BOOTSTRAP_ENV_NOT_IGNORED path=knowledge-base/project/specs/feat-x/.env",
      "SOLEUR_BOOTSTRAP_SECRET_VERIFY_FAILED name=HCLOUD_TOKEN repo=org/repo",
    ];
    for (const line of rows) {
      const got = extractGitLockMarkers(line);
      expect(got.length, `${line} not mirrored`).toBe(1);
      expect(got[0]?.wedged, `${line} must not page`).toBe(false);
    }
    // The prefix must not over-reach onto a bare namespace token or a different family.
    expect(extractGitLockMarkers("SOLEUR_BOOTSTRAP_").length).toBe(0);
    expect(extractGitLockMarkers("SOLEUR_BOOTSTRAPPED_SOMETHING x=1").length).toBe(0);
  });

  test("matches both #7102 orphan-reaper sentinels, neither classified as a wedge", () => {
    // Scope note: this asserts REGEX MEMBERSHIP — that a marker reaching this
    // extractor is matched and correctly classified. It does not assert that
    // any particular surface delivers one. `cleanup-merged` reaches this hook
    // on the platform surface (go.md Step 0 runs it, and that plugin loads via
    // the same options object that registers this hook); from the local CLI it
    // does not, because settings.json registers no PostToolUse "Bash" hook.
    // See the SURFACE SCOPE note in git-lock-marker-telemetry.ts.
    const orphan =
      'SOLEUR_ORPHAN_UNREMOVABLE count=2 cleaned=1 errno=EACCES names=feat-a,feat-b reason=rm-partial hint="partially-deleted orphans survive; see git-worktree SKILL.md §Sharp Edges"';
    expect(extractGitLockMarkers(orphan).length).toBe(1);
    // NOT paged: the reaper returns 0 and the rest of cleanup proceeds, so
    // nothing is wedged — and the condition recurs on every run until the
    // root-owned residue is cleared, so paging it would be pure noise.
    expect(extractGitLockMarkers(orphan)[0]?.wedged).toBe(false);

    const registry =
      'SOLEUR_ORPHAN_REGISTRY_UNAVAILABLE reason=git-worktree-list-failed errno=OTHER hint="refusing to reap; every dir would read as unregistered — see git-worktree SKILL.md §Sharp Edges"';
    expect(extractGitLockMarkers(registry).length).toBe(1);
    expect(extractGitLockMarkers(registry)[0]?.wedged).toBe(false);
  });

  test("mirrors SOLEUR_CLEANUP_GH_QUERY_FAILED without paging (#8490: fail-closed, branch kept)", () => {
    const ghDown = "SOLEUR_CLEANUP_GH_QUERY_FAILED branch=feat-x rc=1";
    expect(extractGitLockMarkers(ghDown).length).toBe(1);
    expect(extractGitLockMarkers(ghDown)[0]?.wedged).toBe(false);
  });

  test("matches the #5934 config-target-masked family and classifies it as wedged", () => {
    expect(extractGitLockMarkers(CONFIG_TARGET_MASKED)[0]?.wedged).toBe(true);
    expect(extractGitLockMarkers(CONFIG_TARGET_MASKED_REMEDY)[0]?.wedged).toBe(true);
    // The remedy marker must survive verbatim (it names the host-seed fix for the operator).
    expect(extractGitLockMarkers(CONFIG_TARGET_MASKED_REMEDY)[0]?.line).toBe(
      CONFIG_TARGET_MASKED_REMEDY,
    );
  });

  test("mirrors the benign SOLEUR_GIT_CONFIG_MASK_SKIP non-bare-skip diagnostic but does NOT page it (D3)", () => {
    expect(extractGitLockMarkers(MASK_SKIP).length).toBe(1);
    expect(extractGitLockMarkers(MASK_SKIP)[0]?.wedged).toBe(false);
  });

  // #9269 — install_deps skip marker. Warn-and-continue by contract: creation
  // completes and the worktree is usable in every arm, so it must never page.
  test("mirrors SOLEUR_WORKTREE_INSTALL_SKIPPED arms without paging", () => {
    const lines = [
      "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=registry-unreachable host=registry.npmjs.org endpoint=https___registry.npmjs.org arm=root-npm",
      "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=timeout arm=app-web-platform secs=300",
      "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=opt-out",
      "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=failed arm=app-demo rc=3",
      "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=tool-missing runtime=bun arm=app-demo",
      "SOLEUR_WORKTREE_INSTALL_SKIPPED reason=no-lockfile arm=root",
      "SOLEUR_WORKTREE_INSTALL_UNBOUNDED arm=root-npm",
    ];
    for (const line of lines) {
      expect(extractGitLockMarkers(line).length, `${line} must be mirrored`).toBe(1);
      expect(extractGitLockMarkers(line)[0]?.wedged, `${line} must not page`).toBe(false);
    }
  });

  // #9677 — cleanup-merged's effective-space line and the opt-in Docker prune. Reports, never pages,
  // and a lookalike name must not be mirrored (the alternation is word-bounded).
  test("mirrors SOLEUR_CLEANUP_SPACE and SOLEUR_DOCKER_PRUNE without paging", () => {
    const lines = [
      "SOLEUR_CLEANUP_SPACE logical_bytes=4096 df_delta_bytes=512000 fstype=btrfs docker_prune=off snapshots=snapper",
      "SOLEUR_CLEANUP_SPACE note: freed space can stay pinned by snapper snapshots until they rotate out; Soleur never deletes snapshots.",
      'SOLEUR_DOCKER_PRUNE mode=apply builder="Total:  1.2GB" images="Total reclaimed space: 300MB"',
      "SOLEUR_DOCKER_PRUNE skipped reason=remote-daemon",
      "SOLEUR_DOCKER_PRUNE skipped reason=prune-failed rc=1",
    ];
    for (const line of lines) {
      expect(extractGitLockMarkers(line).length, `${line} must be mirrored`).toBe(1);
      expect(extractGitLockMarkers(line)[0]?.wedged, `${line} must not page`).toBe(false);
    }
    expect(extractGitLockMarkers("SOLEUR_CLEANUP_SPACE_EXTRA x=1").length).toBe(0);
    expect(extractGitLockMarkers("SOLEUR_DOCKER_PRUNED x=1").length).toBe(0);
  });

  // PR-B (launch-check issues): the writer's own markers are deliberately NOT mirrored (ADR-314 amendment; the comment block in
  // server/git-lock-marker-telemetry.ts). Pin that the extractor stays blind to all three, so adding a family prefix to
  // MARKER_RE by accident (or on purpose, without revisiting the decision) turns this red.
  test("does not mirror the launch-check issue writer's summary, plan-ok and abort markers", () => {
    for (const line of [
      "SOLEUR_LAUNCH_CHECK_ISSUES created=1 phase=complete",
      "SOLEUR_LAUNCH_CHECK_PLAN_OK repo=acme/demo host=github.com create=3 items=3",
      "SOLEUR_LAUNCH_CHECK_ABORT reason=issues-incomplete phase=link detail=http-502 plan=-",
      "SOLEUR_LAUNCH_CHECK_ISSUES_PLAN repo=acme/demo host=github.com visibility=PRIVATE fork=false create=3 exists=0 closed=0 accepted=0 excluded=0 capped=0 plan=/p",
    ]) {
      expect(extractGitLockMarkers(line).length, `${line} must not be mirrored`).toBe(0);
    }
    // ...while the one launch-check marker that IS mirrored still is (the negative rows are not a dead extractor).
    expect(extractGitLockMarkers("SOLEUR_LAUNCH_CHECK_REPORT_INVALID reason=x").length).toBe(1);
  });

  // #10383 — the bare-root CWD marker. Informational, never paged; both
  // producer variants must mirror and a mid-sentence mention must not.
  test("mirrors SOLEUR_BARE_ROOT_CWD without paging", () => {
    for (const line of [
      "SOLEUR_BARE_ROOT_CWD source=session-start",
      "SOLEUR_BARE_ROOT_CWD source=readiness-diag",
    ]) {
      expect(extractGitLockMarkers(line).length, `${line} must be mirrored`).toBe(1);
      expect(extractGitLockMarkers(line)[0]?.wedged, `${line} must not page`).toBe(false);
    }
    expect(
      extractGitLockMarkers("note: SOLEUR_BARE_ROOT_CWD was discussed").length,
    ).toBe(0);
    expect(extractGitLockMarkers("SOLEUR_BARE_ROOT_CWDED x=1").length).toBe(0);
  });

  // #7394 — the bare-config polarity markers. Classification is by `branch=`, not by
  // marker name, because one name covers both a recoverable and an unrecoverable outcome.
  test("mirrors both SOLEUR_GIT_BARE_POISON branches without paging (the run proceeded)", () => {
    for (const branch of ["healed", "clean"]) {
      const line = `SOLEUR_GIT_BARE_POISON git_dir=/w/.git extension=present shared_bare=true wt_override=absent git_version=2.53.0 branch=${branch}`;
      expect(extractGitLockMarkers(line).length, `branch=${branch} must be mirrored`).toBe(1);
      expect(
        extractGitLockMarkers(line)[0]?.wedged,
        `branch=${branch} is informational — normalization ran and the run continued`,
      ).toBe(false);
    }
  });

  test("pages SOLEUR_GIT_BARE_SELFHEAL only at branch=failed", () => {
    const ok =
      "SOLEUR_GIT_BARE_SELFHEAL worktree=feat-a git_dir=/w/.git/worktrees/feat-a git_version=2.53.0 branch=ok";
    const failed =
      "SOLEUR_GIT_BARE_SELFHEAL worktree=feat-a git_dir=/w/.git/worktrees/feat-a git_version=2.53.0 branch=failed";
    // Recovered: the worktree is usable again, so this is a mirrored diagnostic.
    expect(extractGitLockMarkers(ok).length).toBe(1);
    expect(extractGitLockMarkers(ok)[0]?.wedged).toBe(false);
    // Not recovered: git keeps reporting a valid worktree as bare, so every
    // require_working_tree-gated subcommand refuses until a human fixes permissions.
    expect(extractGitLockMarkers(failed).length).toBe(1);
    expect(extractGitLockMarkers(failed)[0]?.wedged).toBe(true);
  });

  test("does NOT page the create-time seed failure (branch=seed-failed)", () => {
    // The seed is defense-in-depth and inert while extensions.worktreeConfig is absent,
    // so it is deliberately reported under a DISTINCT branch value. Were it to reuse
    // `failed`, a non-fatal pin would page — the "safe degradation becomes noise" class.
    const seed =
      "SOLEUR_GIT_BARE_SELFHEAL worktree=feat-a reason=seed-write-failed git_version=2.53.0 branch=seed-failed";
    expect(extractGitLockMarkers(seed).length).toBe(1);
    expect(extractGitLockMarkers(seed)[0]?.wedged).toBe(false);
  });

  test("adds SOLEUR_FEATURE_PUSH_FAILED + NO_GIT_REPOSITORY to the ingest allowlist (D1b) as wedges", () => {
    expect(extractGitLockMarkers(FEATURE_PUSH_FAILED)[0]?.wedged).toBe(true);
    expect(extractGitLockMarkers(NO_GIT_REPO)[0]?.wedged).toBe(true);
  });

  test("matches SOLEUR_GIT_WORKTREE_VERIFY_FAILED (#5934 round-3) and classifies it as a wedge", () => {
    const [m] = extractGitLockMarkers(WORKTREE_VERIFY_FAILED);
    // The full marker (incl. the relative expected= and absolute actual= paths that name the
    // round-2 root cause) survives verbatim for diagnosis.
    expect(m?.line).toBe(WORKTREE_VERIFY_FAILED);
    expect(m?.wedged).toBe(true);
  });

  test("tolerates a leading [error] prefix on the worktree wedge line (D1c, headless_or_stderr sink)", () => {
    const [m] = extractGitLockMarkers(WEDGE_PREFIXED);
    expect(m?.line).toBe(WEDGE_PREFIXED);
    expect(m?.wedged).toBe(true);
  });

  test("matches the readiness-gate SOLEUR_GIT_REPO_DIAG forensic and treats it as wedged", () => {
    const repoDiag =
      'SOLEUR_GIT_REPO_DIAG ready=false git_dir=dir config_worktree=chardevice config_lock=chardevice rev_parse_rc=128 config_parse_rc=128 err="fatal: bad config line 1 in file .git/config"';
    const [m] = extractGitLockMarkers(repoDiag);
    expect(m?.line).toBe(repoDiag);
    // The probe RAN and reported not-ready → a genuinely blocked session.
    expect(m?.wedged).toBe(true);
  });

  test("SOLEUR_GIT_REPO_DIAG source=probe-unreachable is mirrored but NOT wedged", () => {
    // #7474. go.md emits this when the probe could not RUN — either the plugin root
    // did not verify, or it verified and does not carry the probe (a stale install).
    // Neither says anything about the repo: go.md falls back to inline `git rev-parse`
    // probes that decide readiness themselves. Classifying these as wedges turns a torn
    // install on a HEALTHY repo into a platform-integrity error at every session start.
    for (const reason of ["plugin-root-unverified", "absent-from-verified-root"]) {
      const line = `SOLEUR_GIT_REPO_DIAG source=probe-unreachable reason=${reason}`;
      const [m] = extractGitLockMarkers(line);
      // Still mirrored — the operator can see it.
      expect(m?.line).toBe(line);
      // But not paged.
      expect(m?.wedged).toBe(false);
    }
  });

  test("SOLEUR_WORKTREE_ROOT_UNRESOLVED is outcome-discriminated: mode=refused is wedged, mode=degraded is mirrored-not-paged (#14419)", () => {
    const refused =
      "SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=mainworktree-unpinned verb=create mode=refused";
    const [mRefused] = extractGitLockMarkers(refused);
    expect(mRefused?.line).toBe(refused);
    expect(mRefused?.wedged).toBe(true);

    const refusedPrefixed = `[error] ${refused}`;
    const [mRefusedPrefixed] = extractGitLockMarkers(refusedPrefixed);
    expect(mRefusedPrefixed?.line).toBe(refusedPrefixed);
    expect(mRefusedPrefixed?.wedged).toBe(true);

    const degraded =
      "SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=mainworktree-unpinned verb=list mode=degraded";
    const [mDegraded] = extractGitLockMarkers(degraded);
    expect(mDegraded?.line).toBe(degraded);
    expect(mDegraded?.wedged).toBe(false);

    const degradedPrefixed = `[warn] ${degraded}`;
    const [mDegradedPrefixed] = extractGitLockMarkers(degradedPrefixed);
    expect(mDegradedPrefixed?.line).toBe(degradedPrefixed);
    expect(mDegradedPrefixed?.wedged).toBe(false);

    // WEDGE_RE lookahead boundaries: trailing field matches, suffix/non-key tokens do not.
    const refusedTrailing = `${refused} extra=1`;
    expect(extractGitLockMarkers(refusedTrailing)[0]?.wedged).toBe(true);
    const refusedSuffix =
      "SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=mainworktree-unpinned verb=create mode=refused_extra";
    expect(extractGitLockMarkers(refusedSuffix)[0]?.wedged).toBe(false);
    const refusedInVerb =
      "SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=mainworktree-unpinned verb=mode=refused mode=degraded";
    expect(extractGitLockMarkers(refusedInVerb)[0]?.wedged).toBe(false);
  });

  test.each([
    "SOLEUR_WORKTREE_ENTER_REQUIRED name=feat-a branch=feat-a",
    "SOLEUR_WORKTREE_ENTER_REQUIRED path=/workspaces/x/.worktrees/feat-a branch=feat-a",
    "SOLEUR_WORKTREE_CLEANUP_SKIPPED reason=admin-readonly",
  ])("mirrored, not paged (#14551): %s", (line) => {
    expect(extractGitLockMarkers(line)).toEqual([expect.objectContaining({ line, wedged: false })]);
  });

  test("SOLEUR_WORKTREE_CONTAINMENT_REFUSED is wedged (including prefixed forms) and SOLEUR_WORKTREE_GITIGNORE_SKIPPED is mirrored-not-paged (#14419)", () => {
    const containment =
      "SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=candidate-symlink op=orphan-reap";
    const [mContainment] = extractGitLockMarkers(containment);
    expect(mContainment?.line).toBe(containment);
    expect(mContainment?.wedged).toBe(true);

    const containmentPrefixed = `[error] ${containment}`;
    const [mContainmentPrefixed] = extractGitLockMarkers(containmentPrefixed);
    expect(mContainmentPrefixed?.line).toBe(containmentPrefixed);
    expect(mContainmentPrefixed?.wedged).toBe(true);

    const gitignoreSkipped =
      "SOLEUR_WORKTREE_GITIGNORE_SKIPPED reason=genuine-bare-admin-dir";
    const [mSkipped] = extractGitLockMarkers(gitignoreSkipped);
    expect(mSkipped?.line).toBe(gitignoreSkipped);
    expect(mSkipped?.wedged).toBe(false);

    const gitignoreSkippedPrefixed = `[warn] ${gitignoreSkipped}`;
    const [mSkippedPrefixed] = extractGitLockMarkers(gitignoreSkippedPrefixed);
    expect(mSkippedPrefixed?.line).toBe(gitignoreSkippedPrefixed);
    expect(mSkippedPrefixed?.wedged).toBe(false);
  });

  test("returns [] for output with no markers, and for empty input", () => {
    expect(extractGitLockMarkers("just some normal git output\nProsuming worktree")).toEqual([]);
    expect(extractGitLockMarkers("")).toEqual([]);
  });

  test("does not match a marker token embedded mid-line (anchored to line start)", () => {
    expect(extractGitLockMarkers("echo SOLEUR_GIT_LOCK_DIAG is the sentinel name")).toEqual([]);
  });

  test("bounds output: caps the number of markers even on a flood", () => {
    const flood = Array.from({ length: 500 }, () => UNREMOVABLE).join("\n");
    expect(extractGitLockMarkers(flood).length).toBeLessThanOrEqual(12);
  });

  test("truncates an over-long marker line", () => {
    const long = `${UNREMOVABLE} ${"x".repeat(2000)}`;
    const [m] = extractGitLockMarkers(long);
    expect(m.line.length).toBeLessThanOrEqual(601);
    expect(m.line.endsWith("…")).toBe(true);
  });
});

describe("toolResponseToText", () => {
  test("passes a string through", () => {
    expect(toolResponseToText(DIAG)).toBe(DIAG);
  });
  test("joins stdout + stderr on an object response", () => {
    expect(toolResponseToText({ stdout: "out", stderr: "err" })).toBe("out\nerr");
  });
  test("flattens an array of text content blocks", () => {
    expect(toolResponseToText([{ type: "text", text: DIAG }, { type: "text", text: "x" }])).toBe(
      `${DIAG}\nx`,
    );
  });
  test("unknown shapes yield empty string (no markers)", () => {
    expect(toolResponseToText(42)).toBe("");
    expect(toolResponseToText(null)).toBe("");
    expect(toolResponseToText({ foo: 1 })).toBe("");
  });
});

describe("drift guard: every sentinel the shell script emits is mirrored", () => {
  // The extractor's MARKER_RE is a hand-maintained copy of the sentinel names in
  // worktree-manager.sh. If the script gains/renames a SOLEUR_GIT_LOCK_* sentinel and
  // this copy is not updated, the new wedge signal would go silently unmirrored — the
  // exact blindness this feature closes. Pin the two in sync: every `echo "SOLEUR_GIT_LOCK_*`
  // literal in the script must be matched by extractGitLockMarkers.
  test("extractor matches every SOLEUR_* sentinel emitted by any plugin skill script or SKILL.md", () => {
    // DERIVED, not listed (#7898). The two git-worktree paths were the entire
    // .sh scan set, so a sentinel authored in ANY other skill's scripts/ dir was
    // invisible here — which is what happened: this PR's SOLEUR_TRANSPORT_DIAG
    // (7 community scripts) and SOLEUR_FLAG_LIST_HALT (flag-list) were both added
    // to MARKER_RE and matched by NOTHING in this guard. Measured before the fix:
    // 33 sentinels collected, both new markers absent. Walking every
    // skills/*/scripts/*.sh means a new emitter joins the guarded set by existing,
    // rather than by someone remembering to extend an array.
    const skillScriptsRoot = join(__dirname, "../../../plugins/soleur/skills");
    const scripts = readdirSync(skillScriptsRoot, { withFileTypes: true })
      .filter((e) => e.isDirectory())
      .flatMap((e) => {
        const dir = join(skillScriptsRoot, e.name, "scripts");
        if (!existsSync(dir)) return [];
        return readdirSync(dir)
          .filter((f) => f.endsWith(".sh"))
          .map((f) => join(dir, f));
      })
      .map((p) => readFileSync(p, "utf8"));
    // SKILL.md files are scanned too (#7409). The two .sh paths above were the
    // entire scan set, so a `SOLEUR_*` sentinel authored in agent-executed
    // SKILL.md prose was invisible to this guard FOREVER — which is exactly what
    // happened: #7409's degrade-open arms minted a new failure marker across five
    // skills and it reached no telemetry layer, while the guard stayed green.
    // Derived from the directory rather than listed, so a new skill cannot add an
    // unmirrored sentinel by being absent from a hand-maintained array.
    const skillsDir = join(__dirname, "../../../plugins/soleur/skills");
    const skillDocs = readdirSync(skillsDir, { withFileTypes: true })
      .filter((e) => e.isDirectory())
      .map((e) => join(skillsDir, e.name, "SKILL.md"))
      .filter((p) => existsSync(p))
      .map((p) => readFileSync(p, "utf8"));
    // Both scripts emit `echo "SOLEUR_..."` sentinels; also collect the non-SOLEUR_-prefixed
    // fatal markers now in the allowlist (D1b): `NO_GIT_REPOSITORY` (the repo-readiness gate),
    // the `SOLEUR_FEATURE_*` push-failure, and the `worktree wedge:` give-up phrase (this PR
    // adds five new bare-echo copies of it — pin the literal so a future rename fails CI here
    // rather than silently un-mirroring). A renamed/added sentinel unmatched by MARKER_RE
    // must fail CI here rather than go silently unmirrored — the exact blindness this closes.
    // `printf '` as well as `echo "` (#7898). The regex matched only the echo
    // form, so every marker this repo emits via single-quoted printf — including
    // both markers added to MARKER_RE by the same PR — was structurally invisible.
    // A guard that can only see one of the two ways the repo emits a sentinel is
    // narrower than the property it names.
    const SENTINEL_RE = /(?:echo "|printf ')(SOLEUR_[A-Z_]+|NO_GIT_REPOSITORY|worktree wedge:)/g;
    const collect = (s: string) => [...s.matchAll(SENTINEL_RE)].map((m) => m[1]);

    // The two .sh files are a bounded surface: every sentinel they echo belongs to
    // this telemetry's domain, so collect them wholesale.
    const scriptSentinels = scripts.flatMap(collect);

    // SKILL.md is NOT bounded that way — a skill file is agent-executed prose for
    // whatever that skill does, so it carries sentinels from unrelated domains.
    // Requiring MARKER_RE to mirror all of them makes this guard fail on other
    // people's work and pressures the fix in the wrong direction: registering a
    // foreign marker for telemetry nobody asked for. Measured: the unscoped form
    // demanded `SOLEUR_PREFLIGHT_CHECK10_NOSANDBOX` (preflight's sandbox
    // diagnostic, landed on main by a sibling PR) be mirrored as a git-lock marker.
    // Scope the SKILL.md half to the domains extractGitLockMarkers actually covers.
    // `_HALT` is in-domain (#7450). The four secret gates' fail-closed refusals are exactly
    // the "sentinel authored in prose, mirrored nowhere" class this guard exists to catch —
    // and the guard did NOT catch them, because this prefix filter dropped every one before
    // the mirror assertion ran. It stayed green while the thing it names happened, which is
    // the #7409 gap reopened one filter layer down. The comment above is right that an
    // UNSCOPED filter over-reaches; the fix is to widen the domain deliberately, not to leave
    // a family the extractor now mirrors sitting outside the check that proves it does.
    const DOMAIN_RE = /^(SOLEUR_GIT_|SOLEUR_WORKTREE_|SOLEUR_SESSION_STATE_|SOLEUR_[A-Z_]+_HALT$)/;
    const skillSentinels = skillDocs.flatMap(collect).filter((n) => DOMAIN_RE.test(n));

    const unique = [...new Set([...scriptSentinels, ...skillSentinels])];
    expect(unique.length).toBeGreaterThan(0); // non-vacuous: the scripts DO emit sentinels
    // The SKILL.md scan is the whole point of the #7409 widening, and a prefix
    // filter is exactly the thing that can silently reduce it to a no-op — which
    // would reopen the blindness (a sentinel authored in prose, mirrored nowhere)
    // while leaving this test green. Assert the scan still contributes.
    expect(
      new Set(skillSentinels).size,
      "the SKILL.md scan matched no in-domain sentinel — DOMAIN_RE has drifted from the names skills actually echo, and the #7409 gap is open again",
    ).toBeGreaterThan(0);
    // Every emitted sentinel must be mirrored — except SUCCESS-PATH control signals,
    // which are read locally and are not forensics to log:
    //   - SOLEUR_GIT_REPO_READY — go.md's readiness gate reads it on the ready path.
    //   - SOLEUR_WORKTREE_LEASE_LIB_OK (#7409) — the positive counterpart of
    //     SOLEUR_WORKTREE_LEASE_LIB_MISSING, emitted once per worktree-manager.sh
    //     load whenever the lease library resolves, i.e. on EVERY invocation in a
    //     healthy tree (`list` included). It exists so that silence is not ambiguous
    //     at the operator's terminal — the only observability layer a marketplace
    //     install has. Mirroring the healthy path of the highest-frequency script in
    //     the system would be pure volume, and paging on it is meaningless: it
    //     reports that nothing is wrong. The FAILURE direction stays mirrored via
    //     ..._LIB_MISSING, so the signal this telemetry exists for is unaffected.
    //   - SOLEUR_WORKTREE_REAP_CAPABILITY (#8400/#8401) — exactly parallel to
    //     ..._LEASE_LIB_OK: emitted once per worktree-manager.sh load, i.e. on EVERY
    //     invocation including `list`, and READ LOCALLY — /soleur:go's session-start
    //     fence greps the shipped file for this literal before it dispatches
    //     cleanup-merged. It is a capability declaration, not an observation about
    //     the machine, so there is no failure direction for it to report. The exemption
    //     rests on VOLUME alone, and that is stated plainly because an earlier revision
    //     justified it by claiming the absence "is mirrored by the consumer as
    //     SOLEUR_SESSION_START_SKIPPED reason=reaper-capability-unverified" — measured
    //     FALSE twice over: that marker is not in MARKER_RE, and commands/*.md is outside
    //     this guard's scan set entirely, so the consumer mirrors to nothing. The refusal
    //     is visible on the operator's terminal (layer 7) and nowhere else, which is the
    //     honest scope.
    const SUCCESS_PATH_CONTROL_SIGNALS = new Set([
      "SOLEUR_GIT_REPO_READY",
      "SOLEUR_WORKTREE_LEASE_LIB_OK",
      "SOLEUR_WORKTREE_REAP_CAPABILITY",
      // launch-check (PR #11867): once-per-run summaries read locally by the agent that ran the
      // scan/render/verify (counts, a repo-relative report path, a finding count). No failure
      // direction: a failed run prints SOLEUR_LAUNCH_CHECK_ABORT or _REPORT_INVALID instead.
      "SOLEUR_LAUNCH_CHECK_RUN",
      "SOLEUR_LAUNCH_CHECK_WRITE",
      "SOLEUR_LAUNCH_CHECK_REPORT_OK",
      // cleanup-merged (#13384): one line per run-health ledger moved to the shared root before a
      // worktree is removed. Success path, read by the operator's terminal; it carries from= and
      // to= filesystem paths, which must not reach Better Stack, so it is not mirrored. A ledger
      // that cannot be moved keeps its worktree and prints a plain refusal instead.
      "SOLEUR_RUN_LEDGER_RELOCATED",
    ]);
    for (const name of unique) {
      if (SUCCESS_PATH_CONTROL_SIGNALS.has(name)) continue;
      const sample = `${name} file=.git/config.lock type=chardevice rdev=1:3`;
      expect(
        extractGitLockMarkers(sample).length,
        `sentinel ${name} emitted by a plugin skill (scripts/*.sh or SKILL.md) is not matched by the telemetry extractor — update MARKER_RE`,
      ).toBe(1);
    }
  });
});

describe("createGitLockMarkerHook", () => {
  const call = (input: unknown) =>
    createGitLockMarkerHook("/ws/abc")(input as never, undefined, {} as never);

  test("is a no-op for non-Bash tools", async () => {
    const out = await call({ tool_name: "Read", tool_response: UNREMOVABLE });
    expect(out).toEqual({});
  });

  test("is a no-op for Bash output with no markers", async () => {
    const out = await call({ tool_name: "Bash", tool_response: "Preparing worktree\ndone" });
    expect(out).toEqual({});
  });

  test("returns {} (observe-only) when markers ARE present", async () => {
    const out = await call({ tool_name: "Bash", tool_response: `${DIAG}\n${UNREMOVABLE}` });
    expect(out).toEqual({});
  });

  test("never throws — fail-open on a malformed input", async () => {
    const weird = { get tool_name() { throw new Error("boom"); } };
    await expect(call(weird)).resolves.toEqual({});
  });
});
