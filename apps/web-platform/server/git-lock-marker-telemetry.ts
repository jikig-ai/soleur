// Mirror the in-sandbox git-lock wedge markers to a QUERYABLE sink (#6184 follow-up).
//
// worktree-manager.sh (running INSIDE the agent sandbox) emits diagnostic markers to
// the Bash tool's stdout/stderr when worktree creation is wedged by a masked
// `.git/config.lock`:
//   - SOLEUR_GIT_LOCK_DIAG            — forensic (file type, owner, perms, mtime, rdev, mount)
//   - SOLEUR_GIT_LOCK_UNREMOVABLE     — a lock that could not be cleared (the wedge)
//   - SOLEUR_GIT_LOCK_TEMP_WEDGED     — the lockless-writer temp lock was ALSO masked (glob mask)
//   - SOLEUR_GIT_LOCK_IDENTITY_WEDGED — ensure_worktree_identity's set-from-global write could
//                                       not be applied (reason=native-eexist|common-dir-unresolved)
//   - SOLEUR_GIT_LOCK_IDENTITY_DIAG   — benign precondition: the set-from-global branch was taken
//                                       (local identity absent → drift), or the operand was
//                                       degenerate and the function refused BEFORE any read or
//                                       write (reason=degenerate-worktree-path); NOT a wedge
//   - SOLEUR_GIT_BARE_POISON          — ensure_bare_config's shared-config normalization ran
//                                       (branch=healed broke the worktree-wedging config pair;
//                                       branch=clean found nothing to do). Benign either way —
//                                       a failure exits via "worktree wedge: ..." below. #7394
//   - SOLEUR_GIT_BARE_SELFHEAL        — the detection-time recovery for a worktree git reports
//                                       as bare (branch=ok healed it; branch=skipped could not
//                                       measure; branch=failed could not write the worktree's
//                                       own config.worktree → a WEDGE, because the script then
//                                       refuses every mutating subcommand for that worktree)
//   - SOLEUR_GIT_BARE_SEED            — the create-time core.bare=false pin on a NEW worktree
//                                       (branch=seed-failed). Defense-in-depth and inert while
//                                       the extension is absent, so never paged.
//   - "worktree wedge: ..."           — ensure_bare_config gave up
//
// Before this hook those lines went ONLY to blind agent-sandbox stdout — not mirrored
// to any sink an operator can query (ADR-081's stated observability gap). Diagnosing the
// #6184 wedge therefore required asking the operator to paste `findmnt` from the live
// session. This PostToolUse(Bash) hook runs SERVER-SIDE (the Node dispatch process, where
// the pino logger ships to stdout → journald → vector → Better Stack, plus a Sentry
// breadcrumb), scans Bash output for the markers, and re-emits each as a structured log —
// so the next wedge is self-diagnosable without a human round-trip.
//
// Design invariants:
//   - Observe-only + fail-open: always returns `{}`, never throws into the SDK turn.
//   - Privacy: emits ONLY the matched marker lines (device/path/mount forensic — no user
//     content), never the surrounding Bash output. A bounded scan (line count + line
//     length caps) prevents log spam / a pathological-output DoS.
//   - The marker text is diagnostic constants + filesystem metadata the platform owns; it
//     carries no repo contents, so re-logging it verbatim is safe.

import type { HookCallback, PostToolUseHookInput } from "@anthropic-ai/claude-agent-sdk";
import { createChildLogger } from "./logger";
import { reportSilentFallback } from "./observability";

const log = createChildLogger("git-lock-marker-telemetry");

// Matches the marker sentinels emitted by two in-sandbox surfaces:
//   - worktree-manager.sh — the git-lock wedge markers (SOLEUR_GIT_LOCK_*, "worktree wedge:")
//     including the ensure_worktree_identity identity-authority markers
//     (SOLEUR_GIT_LOCK_IDENTITY_WEDGED = a failed set-from-global write;
//     SOLEUR_GIT_LOCK_IDENTITY_DIAG = the benign set-from-global precondition marker, #6184).
//   - git-repo-readiness-diag.sh — the readiness-gate forensic (SOLEUR_GIT_REPO_DIAG),
//     emitted by soleur:go Step 0.0 when git rejects the workspace repo (a layer ABOVE
//     worktree creation, previously uninstrumented — #6184 round 3).
// Kept in sync with those scripts; a drift test (git-lock-marker-telemetry.test.ts) pins
// the pattern set against the live scripts so a renamed sentinel fails CI instead of going
// silently unmirrored.
//   - SOLEUR_GIT_CONFIG_TARGET_MASKED — the #5934 LIVE wedge: the `.git/config` rename TARGET
//     itself is char-device/bind-mount masked, so atomic_git_config's lockless rename EBUSYs
//     (or a genuinely-bare repo cannot seed its config in-sandbox). A wedge.
//   - SOLEUR_GIT_CONFIG_MASK_SKIP     — benign: a masked config on a NON-bare clone where the
//     bare surgery was correctly skipped and native `git worktree add` proceeds. NOT a wedge.
//   - SOLEUR_FEATURE_PUSH_FAILED      — the -u push failed → local-only branch (was dropped at ingest).
//   - NO_GIT_REPOSITORY               — the repo-readiness gate: a repo-less workspace exits 3 (was dropped).
//   - SOLEUR_GIT_WORKTREE_VERIFY_FAILED — verify_worktree_created rejected the new worktree
//     (reason=path-mismatch|not-a-worktree|dir-not-created|unregistered|branch-missing). The
//     #5934 round-3 LIVE failure was reason=path-mismatch: a relative GIT_ROOT made the expected
//     path relative while git reported it absolute. This exit was SILENT to every sink before
//     round-3 (the round-2 wedge could only be seen via an operator paste). A wedge.
// The optional leading `(?:\[[a-z]+\] )?` prefix tolerates the `[error] ` / `[warn] ` prefix that
// headless_or_stderr stamps onto a marker when it reaches stderr instead of a bare stdout echo
// (D1c) — so the existing `[error] worktree wedge:` give-up finally matches.
//   - SOLEUR_ORPHAN_UNREMOVABLE       — benign-but-persistent (#7102): cleanup_orphan_worktree_dirs
//     could not `rm -rf` an orphan directory (root-owned Supabase bind-mount residue is the
//     recurring cause, errno=EACCES). reason=rm-partial means the survivor is a
//     partially-deleted hollow shell, not the intact worktree it looks like.
//     NOT paged (absent from WEDGE_RE): the reaper still returns 0 and the rest of cleanup
//     proceeds, so nothing is wedged — and it recurs on EVERY run until the residue is
//     cleared, which would make paging pure noise.
//     SURFACE SCOPE — mirrored on the platform surface, unmirrored from the local CLI.
//     `cleanup_orphan_worktree_dirs` is reached only via `cleanup-merged`, which the
//     platform-deployed `plugins/soleur/commands/go.md` Step 0 runs verbatim as its
//     session-start preamble; that plugin is loaded by the SAME options object that
//     registers this hook (agent-runner-query-options.ts — `plugins: [{type:"local"}]`
//     alongside `PostToolUse` matcher "Bash"), so the sentinel CAN reach this extractor
//     there. Note `safe-bash.ts`'s "write verbs … never here" is about the exact-literal
//     AUTO-APPROVE carve-out, not about session reachability — `cleanup-merged` simply
//     takes the normal permission path rather than being auto-approved.
//     What is NOT established is that a session has in FACT executed it (go.md's preamble
//     is allowed to "skip silently on first error"), so treat this as reachable-not-proven.
//     From the LOCAL CLI it is unmirrored — .claude/settings.json registers no PostToolUse
//     "Bash" hook — but that is a property of the CLI surface shared by every marker in
//     this list, not something specific to this one. On that surface the operative consumer
//     is the agent reading the tool result (stdout), plus the unconditional failure summary
//     on stderr — see git-worktree/SKILL.md §Sharp Edges.
//   - SOLEUR_WORKTREE_SLUG_COLLISION — `create` found the target directory already holding a
//     DIFFERENT branch (#7408). Worktree directory names are the slug of the branch name, and
//     that transform is many-to-one (`ci/foo` and `ci-foo` share a directory), so without this
//     the run silently entered the wrong branch's worktree and never created the requested ref.
//     NOT paged — the refusal is the safe outcome and it is already loud on stderr with a
//     specific remedy; a correctly-refused collision is operator-actionable, not a wedge. It is
//     mirrored so the frequency of the collision class is measurable rather than anecdotal.
//   - SOLEUR_ORPHAN_SKIP_DESCENDANT — the orphan reaper declined to reap an unregistered
//     directory because a REGISTERED worktree lives beneath it (#7408): the legacy nested
//     layout a pre-fix version produced for slash-bearing branches. Same surface scope as
//     the two markers around it. NOT paged — the skip is the SAFE outcome (it spares a
//     directory that would otherwise be `rm -rf`'d); what it reports is disk state needing
//     the migration runbook in git-worktree/SKILL.md §Sharp Edges, not a wedge.
//   - SOLEUR_ORPHAN_REGISTRY_UNAVAILABLE — the orphan reaper's fail-closed refusal (#7102):
//     `git worktree list` failed, so the registered-worktree allowlist would be EMPTY and
//     every directory would read as unregistered. The reaper declines to run rather than
//     delete the whole tree. Same surface scope as the marker above. NOT paged — the
//     refusal is the safe outcome; genuine git breakage surfaces as a wedge via the
//     creation path's own SOLEUR_GIT_LOCK_*/SOLEUR_GIT_CONFIG_* markers.
//   - SOLEUR_TMP_SWEEP — the session-start scratch sweep's telemetry line (#7004,
//     ADR-250): reaped/quarantined/retained/deferred counts plus the `skipped
//     reason=` disarm lines (classifier-missing, lock-contended, flock-missing,
//     bases-empty). NOT paged — every skip reason is either the safe outcome
//     (lock contention, missing flock) or an intentional disarm (empty bases);
//     a sweep that does nothing is correct-by-design on a clean host.
//   - SOLEUR_CLEANUP_SPACE — cleanup-merged's effective-space line (#9677, ADR-250
//     Amendment 2): bytes the run logically drained beside the measured `df` delta, the
//     filesystem type, the Docker opt-in state and whether btrfs snapper snapshots may pin the
//     freed space. SOLEUR_TMP_SWEEP also gains `drained`, `drained_bytes` and `map_s`. Carries
//     no path. NOT paged — it is a report, not a failure.
//   - SOLEUR_DOCKER_PRUNE — the opt-in Docker build-cache prune's result or its named
//     `skipped reason=` (docker-missing, no-timeout, daemon-unreachable, timeout,
//     no-worktree-removed, invalid-value, remote-daemon, df-failed, prune-failed). NOT paged — every skip is the
//     safe outcome of an opt-in step.
// MIRRORED-NOT-PAGED (#9127, ADR-258): the SOLEUR_REAP_ARCHIVE_* family —
// COMMITTED / STAGED / DEFERRED — emitted by worktree-manager.sh's reap loop at
// the archive-persistence decision point. They report WHICH arm ran for a
// reap-produced KB archive move: committed via the checkout's own commit path,
// left staged when that commit failed (the session's own commits still carry
// it), or deferred without a move on a non-committable checkout (main/master,
// detached, bare). None is a wedge: every arm is the reaper completing a safe
// decision — the bug they exist to prevent was an INVISIBLE mutation, so the
// marker is the observability contract, not an error.
// MIRRORED-NOT-PAGED (#9597): SOLEUR_CREDENTIAL_REFUSED script=<name> reason=<token_shape|control_char>.
// Emitted by the six community skill scripts (discord-community.sh, discord-setup.sh,
// bsky-community.sh, bsky-setup.sh, x-setup.sh, linkedin-setup.sh) when a credential fails its
// shape guard BEFORE it reaches curl's stdin config stream (a quote/newline could append a
// `url =` directive). The setup scripts' write-env refusals carry the shape
// `var=<NAME> phase=write-env`. Two reason classes share the marker: `token_shape|control_char`
// (a malformed credential) and `env_*` with `var=ENV_FILE` (an operational write-env fault: lock
// timeout, unreadable, unresolvable, dangling or non-regular `.env`, unwritable directory, failed
// write). Consumers branch on the reason prefix; both are mirrored here and neither is paged.
// Every host-side emitter outside
// plugins/soleur/skills/community/scripts (the registry host scripts, luks-monitor,
// web-git-data-probe, the heartbeat probes, the inngest bootstrap, infra-config-verify) never
// reaches this extractor: it only runs on agent Bash output. The line is value-free by
// construction (script name and a fixed reason, never the credential). NOT paged: the refusal is
// the safe outcome and a user-visible one. It is mirrored when a refusal is printed inside an
// agent Bash call (the only place this extractor is wired: the PostToolUse hook in
// agent-runner-query-options.ts). A hosted `bsky-community.sh post` run from
// scripts/content-publisher.sh does NOT pass through it: that refusal reaches the operator
// through the content-publisher fallback issue body (head -c 1000 of stderr), not telemetry.
// MIRRORED-NOT-PAGED: SOLEUR_OVERLAP exit=<code> prs=<n,n|none> vehicle=<n|this|none>[ deadline=hit].
// Emitted once, as the last line, by plugins/soleur/skills/ship/scripts/pr-overlap-preflight.sh
// (the ship-time check for open PRs that touch the same files). The line carries only an exit
// code, PR numbers and a vehicle word, no path and no credential. Not a wedge: exit codes
// report an overlap decision, and the dominant non-zero cause is a real overlap the operator
// is told about on the terminal. The drift guard in test/git-lock-marker-telemetry.test.ts
// walks skills/*/scripts/*.sh and found it unmirrored.
// MIRRORED-NOT-PAGED (#12006): SOLEUR_CVE_HOST_STATE hosts=<n> fresh=<n> stale=<n> silent=<n> unknown=<n>
// (and the image-scan variant `mode=image-scan state=<s> match=<m>`). Emitted as the last line by
// plugins/soleur/skills/cve-exposure/scripts/host-state.sh, an operator-invoked read of Better Stack
// host telemetry. The line carries counts and fixed state words only: no hostname, version or kernel.
// It is the verdict line the skill requires before it believes a host answer; its absence makes
// every host unknown. Not a wedge, so not in WEDGE_RE.
// MIRRORED-NOT-PAGED (PR #11867): SOLEUR_LAUNCH_CHECK_REPORT_INVALID. Emitted by
// plugins/soleur/skills/launch-check/scripts/launch-check.sh `verify-report` when an existing
// readiness report fails its state-block grammar. The line carries `reason=` only (a fixed
// token), no path and no report content. launch-check is a local-CLI skill with no telemetry
// of its own (ADR-314 decision 6); this entry only matters if a platform-hosted agent runs
// the skill, and it is not a wedge, so it is not in WEDGE_RE. Its other markers (_RUN, _WRITE,
// _REPORT_OK) are success-path signals exempted in the drift guard; _ABORT lives under
// scripts/lib/ and can carry a repository path, so it is deliberately NOT mirrored.
// Same for the issue-filing markers (ADR-314 amendment 2026-11-03, #11910): _ISSUES, _ISSUES_PLAN
// and _PLAN_OK are emitted from plugins/soleur/skills/launch-check/scripts/lib/issues.sh, outside
// the skills/*/scripts/*.sh walk of the drift guard, and are deliberately NOT mirrored: they carry
// the customer's owner/name repository slug and counts, and their only sink is the customer's
// own tool result. A hosted run of `issues --create` is a non-goal and stays dark (it needs an
// executed Art. 28(3) instrument first), so no entry here, no WEDGE_RE change and no exempt-set
// change. The suite in launch-check/test/issues-guards.test.sh asserts no scripts/*.sh file emits them.
// MIRRORED-NOT-PAGED: SOLEUR_REVIEW_SCAN_GATE <ok|skip|refuse|probe> engine=<e> files=<n> rules=<n> findings=<n>
// [scanned=<n> unscannable=<n>].
// Emitted by plugins/soleur/skills/review/scripts/review-scan-gate.sh. The line carries a status
// token and counts. Later lines are file:line and a rule id, on refuse also
// file:0 unscannable-<reason> and static `next:` remedies. The only
// extractor is the agent PostToolUse hook (createGitLockMarkerHook on Bash in
// agent-runner-query-options.ts), not a hosted cron. ok and skip must not page. refuse shares
// the token, so the token stays out of WEDGE_RE.
//   - SOLEUR_WORKTREE_ROOT_UNRESOLVED (#14419, ADR-353): worktree-manager.sh could not
//     unambiguously resolve SHARED_ROOT (failed/malformed/CR-LF Git query, failed self-heal,
//     or unpinned/invalid `soleur.mainworktree` on a linked non-bare worktree). Path-free.
//     OUTCOME-DISCRIMINATED: `mode=refused` (mutating verb blocked before first write) is
//     PAGED in WEDGE_RE; `mode=degraded` (approved read-only verb continuing safely) is
//     MIRRORED-NOT-PAGED.
//   - SOLEUR_WORKTREE_CONTAINMENT_REFUSED (#14419, ADR-353): physical direct-child
//     containment refused a create, copy-env, verify-repair/cleanup, cleanup, orphan-reap,
//     merged-reap, ensure-gitignore, list, or switch operation (symlink, mountpoint,
//     out-of-root/prefix-sibling target, or traversal). Path-free. PAGED in WEDGE_RE.
//   - SOLEUR_WORKTREE_GITIGNORE_SKIPPED (#14419, ADR-353): ensure_gitignore skipped
//     creating `.gitignore` in a genuine bare admin dir (`reason=genuine-bare-admin-dir`).
//     Path-free. MIRRORED-NOT-PAGED.
//   - SOLEUR_WORKTREE_ENTER_REQUIRED (#14551, ADR-099 addendum): the sandbox keeps
//     `.git/worktrees` read-only, so the script prepared the branch and handed over to the
//     EnterWorktree tool. Carries the worktree's name or path. Expected: MIRRORED-NOT-PAGED.
//   - SOLEUR_WORKTREE_CLEANUP_SKIPPED (#14551): cleanup did nothing for the same reason.
//     Path-free. MIRRORED-NOT-PAGED.
const MARKER_RE =
  /^(?:\[[a-z]+\]\s)?(?:SOLEUR_GIT_LOCK_(?:DIAG|UNREMOVABLE|TEMP_WEDGED)\b.*|SOLEUR_GIT_LOCK_IDENTITY_(?:WEDGED|DIAG)\b.*|SOLEUR_GIT_CONFIG_(?:TARGET_MASKED|MASK_SKIP)\b.*|SOLEUR_GIT_BARE_(?:POISON|SELFHEAL|SEED)\b.*|SOLEUR_GIT_WORKTREE_VERIFY_FAILED\b.*|SOLEUR_GIT_REPO_DIAG\b.*|SOLEUR_ORPHAN_(?:UNREMOVABLE|REGISTRY_UNAVAILABLE|SKIP_DESCENDANT)\b.*|SOLEUR_FEATURE_PUSH_FAILED\b.*|SOLEUR_WORKTREE_LEASE_LIB_MISSING\b.*|SOLEUR_WORKTREE_LEASE_ACQUIRE_FAILED\b.*|SOLEUR_SESSION_STATE_UNAVAILABLE\b.*|SOLEUR_WORKTREE_REAPER_ARMED\b.*|SOLEUR_WORKTREE_REAPED\b.*|SOLEUR_WORKTREE_REAP_PARTIAL\b.*|SOLEUR_CLEANUP_GH_QUERY_FAILED\b.*|SOLEUR_WORKTREE_SLUG_COLLISION\b.*|SOLEUR_WORKTREE_INSTALL_(?:SKIPPED|UNBOUNDED)\b.*|SOLEUR_WORKTREE_ROOT_UNRESOLVED\b.*|SOLEUR_WORKTREE_CONTAINMENT_REFUSED\b.*|SOLEUR_WORKTREE_GITIGNORE_SKIPPED\b.*|SOLEUR_WORKTREE_(?:ENTER_REQUIRED|CLEANUP_SKIPPED)\b.*|SOLEUR_REAP_ARCHIVE_(?:COMMITTED|STAGED|DEFERRED)\b.*|SOLEUR_(?:FLAG_LIST|INCIDENT|LEGAL_GENERATE|LINEAR_FETCH|PRECOMMIT_GUARD|QUESTIONNAIRE|SHIP_PIR_GATE|SNAPSHOT|TRIGGER_CRON)_HALT\b.*|SOLEUR_TMP_SWEEP\b.*|SOLEUR_CLEANUP_SPACE\b.*|SOLEUR_DOCKER_PRUNE\b.*|SOLEUR_OVERLAP\b.*|SOLEUR_TRANSPORT_DIAG\b.*|SOLEUR_CREDENTIAL_REFUSED\b.*|SOLEUR_BOOTSTRAP_[A-Z_]+\b.*|SOLEUR_BARE_ROOT_CWD\b.*|SOLEUR_LAUNCH_CHECK_REPORT_INVALID\b.*|SOLEUR_INCIDENT_PULL\b.*|SOLEUR_CVE_HOST_STATE\b.*|SOLEUR_REVIEW_SCAN_GATE\b.*|NO_GIT_REPOSITORY\b.*|worktree wedge:.*)$/;

// MIRRORED-NOT-PAGED: SOLEUR_INCIDENT_PULL. The incident skill prints one stdout
// line per source. The only extractor is the agent PostToolUse(Bash) hook, not a
// hosted cron. Not in WEDGE_RE. The alternation is SOLEUR_INCIDENT_PULL\b and
// nothing narrower: the drift-guard sample carries no source= field.

// MIRRORED-NOT-PAGED (#10383): SOLEUR_BARE_ROOT_CWD. A session anchored at a bare
// repo root — detected by .claude/hooks/bare-root-cwd-guard.sh (source=session-start,
// context-only producer: .claude/hooks/ is outside the drift guard's scan set) and by
// git-repo-readiness-diag.sh (source=readiness-diag). The detected state is informational
// and already handled — a bare-root maintenance session is legitimate by design, so
// paging on this would page on the operator's own local sessions. The line carries
// `source=` only — no filesystem path (operator paths must not reach Better Stack).

// MIRRORED-NOT-PAGED (#9269): SOLEUR_WORKTREE_INSTALL_SKIPPED. Emitted by
// worktree-manager.sh's install_deps when a dependency-install arm is skipped
// — reason=opt-out (deliberate --no-install / SOLEUR_WORKTREE_SKIP_INSTALL=1),
// reason=registry-unreachable (the bounded preflight found the resolved
// registry host unreachable — the sandbox-egress-deny class that used to hang
// the pipeline on the package manager's own retries), or reason=timeout (the
// per-arm bound expired), reason=failed (ordinary nonzero install), plus
// reason=tool-missing / reason=no-lockfile on the preflight-free arms; the
// sibling SOLEUR_WORKTREE_INSTALL_UNBOUNDED marks arms that ran with no
// timeout binary at all. None is a wedge: worktree creation still completes
// and the worktree is usable — installs are re-runnable inside it. The marker
// exists because a hung install previously read as a stalled pipeline with no
// diagnostic naming the cause.
//
// MIRRORED-NOT-PAGED (#8287): the SOLEUR_BOOTSTRAP_* family.
//
// Emitted by plugins/soleur/scripts/lib/operator-script.sh (the shared library behind
// `soleur:operator-bootstrap`'s generated scripts and the provision-* consumers, starting with
// provision-hetzner.sh) — the header of that file is the contract listing every marker:
// LIB_MISSING / LIB_INCOMPATIBLE (the consumer could not source a compatible library),
// INPUT_REQUIRED (an unattended run reached a prompt with no non-interactive path — exit 64
// naming the variable, or naming NONE for a destructive-write acknowledgement, which has no
// skip variable by design), ENV_NOT_IGNORED (the credentials file would be committed),
// BAD_ARG, UNSAFE_VARIABLE (a secret-shaped name refused on argv), SECRET_WRITE_FAILED /
// SECRET_VERIFY_FAILED (the second means the write MAY have landed), LEDGER_WRITE_FAILED.
// Registered by PREFIX rather than by enumeration because the namespace is owned entirely by
// that one library and its header is the single source of truth; a per-marker list here is
// a second copy that drifts. The drift guard in test/git-lock-marker-telemetry.test.ts walks
// skills/*/scripts/*.sh and found the family unmirrored on provision-hetzner.sh.
//
// Same reasoning as SOLEUR_TRANSPORT_DIAG below: these scripts run on a customer's installed
// CLI (observability layer 7, ADR-171), where the marker is an in-session stdout string and
// the durable run ledger; this entry closes the HOSTED half, so a hosted agent that runs a
// provision script into LIB_MISSING or ENV_NOT_IGNORED is visible rather than silent. They
// carry no credential by construction: every field is a key NAME, a path, a variable name or
// a reason token (the library's ledger records names, never values).
//
// NOT in WEDGE_RE. The dominant causes are a customer's plugin layout (LIB_MISSING), a
// deliberate refusal working as designed (INPUT_REQUIRED on the class-2 acknowledgement is
// the property the library exists to guarantee), or a founder's .gitignore. Paging an
// operator for any of those is how a page becomes noise.

// MIRRORED-NOT-PAGED (#7898): SOLEUR_TRANSPORT_DIAG and SOLEUR_FLAG_LIST_HALT.
//
// SOLEUR_TRANSPORT_DIAG is emitted by the seven `community/` scripts when a credentialed
// curl fails. Those scripts run on a CUSTOMER's installed CLI (observability layer 7), so
// without an entry here the marker is an in-session stdout string and nothing more -- it
// reaches neither Better Stack nor a Sentry breadcrumb, and the confinement change that
// emits it would be unobservable in exactly the environment it was built for. It carries no
// credential by construction: `proxy_env` names WHICH proxy variables were non-empty, never
// their values, and `curlrc_present` is a boolean.
//
// It is NOT a wedge and must stay out of WEDGE_RE. `--noproxy '*'` cutting an enterprise
// proxy is a DELIBERATE bypass working as designed; the marker exists to tell that apart
// from a dropped curlrc, an xtrace refusal and an ordinary network failure -- four causes
// that are otherwise indistinguishable. Paging on it would page on every offline laptop.
//
// SOLEUR_FLAG_LIST_HALT is the same family as the five HALT markers below: `flag-list`
// publishes a --json array on stdout, so its xtrace refusal is emitted as a marker rather
// than as prose that a consumer would parse as a data row.

// MIRRORED-NOT-PAGED, deliberately: the nine SOLEUR_*_HALT families (#7450, #7898, #7947, #7941, #8289, #8402).
//
// SOLEUR_SHIP_PIR_GATE_HALT (#7941) is the /ship Phase 5.5 Incident-PIR gate refusing to give a
// verdict: `reason=signal-scan-unavailable` (the signal scan did not run) or `reason=unavailable`
// (the shape-check script did not run — absent from the plugin snapshot, or `origin/main`
// unresolvable). Same shape as the eight below: a refusal that must reach a sink, and a dominant
// cause (a customer's plugin layout) that is not an operator page.
//
// The eight below are the fail-closed refusals — `incident`, `legal-generate`,
// `linear-fetch`, `trigger-cron`, `flag-list` (#7898), `questionnaire-generate` (#8289: the
// redaction floor between an un-scanned questionnaire and the founder's mail client, whose
// `reason=` discriminates sentinel-matches / sentinel-cannot-evaluate / draft-empty /
// plugin-root-unverified — the cannot-evaluate arm exists because rc=0 and rc=2 were measured
// byte-identical on stdout, so an unscanned document read as a clean one), and `snapshot` (#7947: one shared sentinel for the six
// browser-driving skills that reach the accessibility-snapshot redactor, because the halt
// condition — plugin root unverified before a snapshot — is identical across all six and a
// per-skill name would buy six rows of noise and no extra signal). `precommit-guard` (#8402) is
// the odd one: it is not a SECRET gate but the commit-on-main backstop, and in a cloud session
// where hooks do not fire it is the only such protection there is — so an unresolved or refusing
// guard must reach a sink for exactly the reason the seven others must. They belong in MARKER_RE because a refusal that reaches no
// sink is indistinguishable from a run that never happened, and the gate's whole purpose is to
// refuse. They must NOT go in WEDGE_RE: the dominant cause is a customer whose plugin simply
// is not installed, and paging an operator for that is how a page becomes noise.
//
// They were added at round-2 review, where the honest measurement was that C10 shipped these
// markers into payload markdown while NO consumer matched them — so the ADR's claim that a mass
// halt would be "visible in telemetry on the first occurrence" was false on both surfaces. This
// closes the hosted half. On the CLI surface they remain session-scoped (ADR-171 layer 7), which
// is the same residual `SOLEUR_SYNC_ROOT_UNRESOLVED` already carries at #7452.

// A wedge (vs. a benign DIAG) is any marker that indicates git operations could not
// proceed: an unremovable/masked lock, a temp-wedge, a config-TARGET-masked give-up, an
// MIRRORED-NOT-PAGED, deliberately: SOLEUR_WORKTREE_LEASE_LIB_MISSING. It means
// cleanup-merged found no lease library and is therefore refusing to reap ANY
// worktree — the fail-CLOSED direction, so nothing is destroyed and no git
// operation is blocked. It belongs in MARKER_RE because "cleanup has silently
// stopped doing anything" is otherwise indistinguishable from "cleanup ran and
// found nothing to do" (#5454). It does not belong in WEDGE_RE because paging on
// a safe degradation that fires once per load in every legacy worktree is how a
// page becomes noise. Same category as SOLEUR_GIT_LOCK_IDENTITY_DIAG.
//
// ensure_bare_config give-up, a failed identity set-from-global write, a readiness-gate
// rejection (SOLEUR_GIT_REPO_DIAG, EXCEPT its source=probe-unreachable arms — see below), a repo-less
// workspace (NO_GIT_REPOSITORY), OR a failed feature push (SOLEUR_FEATURE_PUSH_FAILED →
// local-only branch), OR a rejected worktree (SOLEUR_GIT_WORKTREE_VERIFY_FAILED → creation
// aborted with exit 1). EXCLUDED (benign, mirrored-not-paged): SOLEUR_GIT_LOCK_IDENTITY_DIAG
// (precondition) and SOLEUR_GIT_CONFIG_MASK_SKIP (non-bare-skip-under-mask → creation proceeds).
// MIRRORED-NOT-PAGED (#8400): SOLEUR_WORKTREE_REAPED. It records the single
// IRREVERSIBLE event cleanup-merged performs — a local branch deleted, and often
// its remote ref with it, which also closes the PR. Before #8400 that event had no
// sentinel at all: the only line naming it was `Deleted remote branch:`, which is
// `verbose`-gated, i.e. `[[ -t 1 ]]`, i.e. invisible under `claude --bg` — the mode
// cleanup-merged actually runs in. So the one destructive action in the function was
// the one action with no record on any observability layer.
//
// Mirrored rather than paged because a reap is the NORMAL outcome: paging would fire
// on the happy path several times a session. What it buys is forensics — an operator
// asking "where did my branch go?" can answer it from Better Stack instead of from a
// reflog they have to know to look at. The fail-closed refusals that PREVENT a reap
// page through their own markers; this one records that a reap happened.
//
// MIRRORED-NOT-PAGED (#8490): SOLEUR_CLEANUP_GH_QUERY_FAILED. cleanup-merged could not ask
// GitHub whether a worktree branch's PR merged. GitHub is the ONLY merge evidence for a
// squash-merged, auto-deleted ([gone]) branch, so a gh outage makes cleanup reap nothing —
// the #8490 symptom — and without this marker that is indistinguishable from "nothing was
// merged". Fail-CLOSED (the branch is kept), so it is not a wedge and must not page.
//
// PAGED (#8400 review): SOLEUR_WORKTREE_REAP_PARTIAL. The local delete failed AFTER the remote
// ref was already deleted — the PR is closed and the branch is only half reaped. Unlike a normal
// reap this is an anomalous, actionable state, and it is the one the operator is least able to
// reconstruct from their own terminal.
//
//   - SOLEUR_WORKTREE_REAPER_ARMED (#7409) — the one-time dry pass taken the first
//     time cleanup-merged can reap on a given store. MIRRORED so the transition is
//     measurable across the installed base (it fires once per machine, ever), NOT
//     paged: it reports that a destructive capability became available and that
//     nothing was deleted, which is the safe direction.
//
// OUTCOME-DISCRIMINATED (#7409): SOLEUR_SESSION_STATE_UNAVAILABLE is emitted by the
// SKILL.md degrade-open arms when the session-state library (or flock) cannot be
// reached. It is mirrored for every reason, and PAGED only at
// reason=worktree-UNLEASED-and-reapable. The split is the destructiveness gradient:
// reason=running-unlocked and reason=lease-not-released describe an ADVISORY
// operation that proceeded (a merge queued without serialisation, a lease left to
// expire on its own window) — real, bounded, not worth waking anyone. The reapable
// reason describes a worktree running with no lease AFTER this change armed the
// reaper for that population, which is the same exposure
// SOLEUR_WORKTREE_LEASE_ACQUIRE_FAILED already pages for.
//
// PAGED (PR #7373): SOLEUR_WORKTREE_LEASE_ACQUIRE_FAILED. It is strictly more
// consequential than SOLEUR_FEATURE_PUSH_FAILED, which is already here — a failed
// push leaves a local-only branch that MAY be reaped later; a failed lease leaves
// a worktree that a sibling cleanup-merged can reap NOW, deleting the worktree,
// the local branch, the remote branch, and closing the PR. Unlike
// SOLEUR_WORKTREE_LEASE_LIB_MISSING (mirrored-not-paged: fires once per load in
// every legacy worktree AND makes the reaper fail closed), this one fires only on
// a genuine acquire failure and leaves the worktree exposed.
//
// OUTCOME-DISCRIMINATED (#7394): SOLEUR_GIT_BARE_SELFHEAL is paged ONLY at
// `branch=failed`. That branch means the recovery could not write the worktree's own
// config.worktree, so git keeps reporting a valid worktree as bare and the script refuses
// every mutating subcommand from it until a human fixes the permissions. (The refusal is
// the source-time guard in worktree-manager.sh, NOT `require_working_tree` — that has a
// single call site and was never the mechanism.) `branch=ok`, `branch=skipped` and every
// SOLEUR_GIT_BARE_POISON branch are informational: the run proceeded, so they are mirrored,
// not paged. The create-time pin is a SEPARATE marker name (SOLEUR_GIT_BARE_SEED) rather
// than a reserved branch value, so paging cannot be re-armed by a future author "tidying"
// its branch string — the name is what keeps it out, and the drift guard derives names
// from the script automatically.
// SOLEUR_GIT_REPO_DIAG carries TWO distinct classes and only one is a wedge.
//
//   ready=false …                      → the probe RAN and said the workspace is not usable. A wedge.
//   source=probe-unreachable reason=…  → the probe could NOT run, because go.md could not resolve or
//                                        could not find it. That says nothing about the repo, and
//                                        go.md falls back to inline `git rev-parse` probes which
//                                        decide readiness on their own.
//
// The second class must not page. Its `reason=absent-from-verified-root` arm (#7474) fires when the
// plugin root verified but does not carry the probe — i.e. a stale install on a perfectly healthy
// repo — and go.md runs at EVERY session start, so an unqualified match turns a torn install into a
// recurring platform-integrity error for every affected customer. Both arms stay in MARKER_RE, so
// they are still mirrored; they are simply not classified as blocked sessions.
//
// Discriminating with a lookahead rather than a separate marker name matches what this file already
// does for SOLEUR_GIT_BARE_SELFHEAL (branch=failed) and SOLEUR_SESSION_STATE_UNAVAILABLE.
const WEDGE_RE =
  /^(?:\[[a-z]+\]\s)?(?:SOLEUR_GIT_LOCK_(?:UNREMOVABLE|TEMP_WEDGED)\b|SOLEUR_GIT_LOCK_IDENTITY_WEDGED\b|SOLEUR_GIT_CONFIG_TARGET_MASKED\b|SOLEUR_GIT_BARE_SELFHEAL\b(?=[^\n]*\sbranch=failed\s*$)|SOLEUR_GIT_WORKTREE_VERIFY_FAILED\b|SOLEUR_GIT_REPO_DIAG\b(?![^\n]*\ssource=probe-unreachable\b)|SOLEUR_FEATURE_PUSH_FAILED\b|SOLEUR_WORKTREE_LEASE_ACQUIRE_FAILED\b|SOLEUR_WORKTREE_ROOT_UNRESOLVED\b(?=[^\n]*\smode=refused(?:\s|$))|SOLEUR_WORKTREE_CONTAINMENT_REFUSED\b|SOLEUR_SESSION_STATE_UNAVAILABLE\b(?=[^\n]*\sreason=worktree-UNLEASED-and-reapable\s*$)|NO_GIT_REPOSITORY\b|worktree wedge:)/;

// Bounds: scan at most this many lines, keep at most this many matched markers, and
// truncate any single marker line to this many chars. A wedged run emits a handful of
// markers; these caps only fire on pathological/hostile output.
const MAX_SCAN_LINES = 4000;
const MAX_MARKERS = 12;
const MAX_MARKER_LEN = 600;

/**
 * Coerce a PostToolUse `tool_response` (typed `unknown`) into scannable text. The Bash
 * tool's response is commonly a string, or an object with `stdout`/`stderr`, or an array
 * of `{ type: "text", text }` content blocks. Unknown shapes yield "" (no markers).
 */
export function toolResponseToText(resp: unknown): string {
  if (typeof resp === "string") return resp;
  if (Array.isArray(resp)) {
    return resp
      .map((b) =>
        b && typeof b === "object" && typeof (b as { text?: unknown }).text === "string"
          ? (b as { text: string }).text
          : "",
      )
      .join("\n");
  }
  if (resp && typeof resp === "object") {
    const o = resp as { stdout?: unknown; stderr?: unknown; content?: unknown };
    if (typeof o.content === "string") return o.content;
    if (Array.isArray(o.content)) return toolResponseToText(o.content);
    const parts: string[] = [];
    if (typeof o.stdout === "string") parts.push(o.stdout);
    if (typeof o.stderr === "string") parts.push(o.stderr);
    if (parts.length > 0) return parts.join("\n");
  }
  return "";
}

export interface GitLockMarker {
  /** The marker line, trimmed + length-bounded. */
  line: string;
  /** true when the marker indicates worktree creation is wedged (not a benign DIAG). */
  wedged: boolean;
}

/**
 * Extract the git-lock marker lines from arbitrary Bash output. Pure + bounded so it is
 * unit-testable and cannot be turned into a log-amplification vector by hostile output.
 */
export function extractGitLockMarkers(text: string): GitLockMarker[] {
  if (!text) return [];
  const out: GitLockMarker[] = [];
  let scanned = 0;
  for (const raw of text.split("\n")) {
    if (scanned++ >= MAX_SCAN_LINES || out.length >= MAX_MARKERS) break;
    const line = raw.trim();
    if (!MARKER_RE.test(line)) continue;
    out.push({
      line: line.length > MAX_MARKER_LEN ? `${line.slice(0, MAX_MARKER_LEN)}…` : line,
      wedged: WEDGE_RE.test(line),
    });
  }
  return out;
}

/**
 * Build the PostToolUse(Bash) hook that mirrors in-sandbox git-lock markers to the
 * server-side logger. Factory is side-effect-free so a builder-time call inside the
 * `options.hooks` literal can never throw into `query()` startup.
 *
 * @param workspacePath included in each structured log so a wedge is attributable to a
 *   workspace without correlating separate lines.
 */
export function createGitLockMarkerHook(workspacePath: string): HookCallback {
  return async (input) => {
    try {
      const i = input as PostToolUseHookInput;
      if (i.tool_name !== "Bash") return {};
      const markers = extractGitLockMarkers(toolResponseToText(i.tool_response));
      if (markers.length === 0) return {};
      const anyWedged = markers.some((m) => m.wedged);
      const payload = {
        // `sec: true` — this is a platform-integrity signal, not per-user noise.
        sec: true,
        workspacePath,
        wedged: anyWedged,
        markerCount: markers.length,
        markers: markers.map((m) => m.line),
      };
      // A wedge is an error (a blocked session — a git-lock wedge OR a readiness-gate
      // rejection); a benign DIAG is a warning. Both reach Better Stack (pino → stdout →
      // journald → vector) and a Sentry breadcrumb.
      if (anyWedged) {
        log.error(payload, "in-sandbox git wedge/rejection detected (worktree or readiness-gate blocked)");
      } else {
        log.warn(payload, "in-sandbox git diagnostic emitted (no wedge)");
      }
      return {};
    } catch (err) {
      // Fail-open: never throw into the SDK turn. The scanned text is model-adjacent, so
      // keep the error message STATIC and route the detail through the silent-fallback
      // mirror rather than interpolating tool output into the log line.
      log.warn({ err, workspacePath }, "git-lock marker hook failed (fail-open: no mirror)");
      reportSilentFallback(err, { feature: "git-lock-marker-telemetry", op: "scan" });
      return {};
    }
  };
}
