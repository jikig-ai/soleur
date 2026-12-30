# Feature orchestrator graph schema v1

The graph is the machine-readable boundary between an approved design and child dispatch. `schema_version` is integer `1`; a missing or unknown version is invalid. The canonical representation is deterministic JSON with object keys sorted, arrays sorted where order is not semantic, nodes sorted by id, and one trailing newline. Approval binds SHA-256 of those canonical bytes and of the exact public-write bytes generated from them.

## Top-level shape

```json
{
  "schema_version": 1,
  "origin": {
    "design_path": "knowledge-base/project/specs/example/spec.md",
    "design_sha256": "<64 lowercase hex chars>",
    "parent_issue": 12528
  },
  "nodes": []
}
```

`nodes` must be non-empty. Unknown top-level, origin, or node fields are rejected so a typo cannot silently drop a safety constraint. `origin` is required lineage, not optional metadata: `design_path` is the operator-supplied design locator, `design_sha256` is the exact design-input digest emitted by `intake`, and `parent_issue` is a positive integer or `null`. Approval, child issues, dispatch envelopes, and the run journal all carry this lineage so every child links back to the parent design/issue. Design paths are repository-relative display/linkage text, never shell fragments; absolute paths, whitespace, parent traversal, and shell metacharacters are rejected.

## Node fields

| field | required | meaning |
|---|---:|---|
| `id` | yes | lowercase safe id matching `^[a-z0-9][a-z0-9._-]{0,63}$` |
| `title` | yes | short child-issue title source |
| `scope` | yes | precise implementation scope |
| `exclusions` | yes | paths or behavior explicitly out of scope; may be empty |
| `depends_on` | yes | prerequisite node ids; may be empty |
| `file_hints` | yes | high-risk owned path prefixes/files; must be non-empty |
| `acceptance` | yes | machine-checkable or reviewable completion criteria |
| `shared_resources` | yes | closed controlled-resource keys; may be empty |

Unsafe ids are rejected, never normalized. Absolute paths, parent traversal, whitespace, and shell metacharacters in file hints are rejected. Controlled resources are exactly: `migration`, `deploy`, `ci-capacity`, `test-lock`, `terraform`, `package-publish`, `external-service`.

## Validation and policy exits

The controller CLI separates validation classes by exit code:

| exit | class | meaning |
|---:|---|---|
| 0 | valid | schema and policy passed |
| 2 | schema-validation | malformed JSON shape, unsafe id/path, duplicate id, unknown dependency/resource, or cycle |
| 3 | policy-validation | cap violation or unordered overlap/shared-resource conflict |
| 4 | secret-scan | exact public-write bytes contain a secret-shaped token |
| 5 | approval-hash-mismatch | graph/public bytes or journal hash no longer match approval |
| 6 | lock-busy | another live controller owns the run |
| 7 | missing-approval | run was never approved |

Defaults are max 5 features and concurrency 2. Hard stops are 10 features and concurrency 3. Cap failures are policy failures, not schema failures. Approval persists the approved concurrency/feature envelope in the journal; a later `run --max-concurrency` flag cannot widen it. Two nodes that overlap file hints or share a controlled resource are invalid policy unless one is explicitly ordered after the other through `depends_on`; the orchestrator must not synthesize hidden serialization edges.

## Node states

`pending` → `offered` → `active` → `complete` is the happy path. `offered` means the exact envelope is journaled but the harness has not acknowledged acceptance; `active` begins only after `record-dispatch-ack` binds the dispatch id, exact envelope SHA-256, and harness session identifier. `failed-permanent` recursively marks still-pending descendants `skipped-blocked`; it never silently rewrites an offered, active, paused, stalled, unaccounted, or terminal descendant. Such a contradictory journal state is corruption and fails closed for explicit operator reconciliation/reset. `unaccounted`, `paused-budget-capped`, and `stalled` block descendants pending reconciliation. `ready` is a derived scheduling view, not proof of dispatch.

## Evidence classes

`classifyEvidence` distinguishes:

- `transport-failure`: the evidence fetch or child transport failed (including when `gh pr view --json closingIssuesReferences` is refused in a brokered session or returns malformed JSON, leaving closing links unverified as `pr-closing-issues-unverified` — never retry `record-receipt` unchanged in that session; keep the node `unaccounted` for non-brokered or operator reconciliation, while `verifyScopeContainment` still escalates out-of-scope merged diffs to `failed-permanent`);
- `negative-state`: controller-corroborated negative evidence exists, such as the independently queried PR not being merged or a controller-verified scope containment violation;
- `uncorroborated-negative-testimony`: child-authored postmerge testimony is negative or non-passing, including `production_health`, `live_verification`, `ci_on_main`, `status`, or nonempty `blocking_failures`; this blocks success as unresolved evidence but is never terminal failure authority by itself;
- `malformed-evidence`: JSON shape/key correlation is wrong;
- `missing-evidence`: required artifact or receipt is absent;
- `timeout`: deadline expired;
- `success`: the controller independently verifies PR merge state, approved branch, merge commit containment in the repository default branch, required checks green on the PR head at merge time, successful default-branch `event=push` workflow execution for the merge commit, and final changed paths through GitHub; the postmerge artifact passes consistently; and receipt correlates exactly by run id, node id, branch, dispatch, and PR.

Missing or malformed evidence is fail-closed. The postmerge artifact schema is closed to its documented keys. It must carry the final merged diff in `changed_paths`; absent or non-string path entries, replacement `scope_paths`, invalid verification component states, non-string/empty `blocking_failures` entries, or `verified_at` earlier than the independently observed merge timestamp are malformed evidence. Nonempty valid `blocking_failures`, a non-passing `status`, or a negative/non-passing `ci_on_main`, `production_health`, or `live_verification` state is uncorroborated child testimony, not malformed evidence and never a vacuous scope pass. That testimony is not ignored into success and cannot contribute to immutable terminal failure by itself; the node remains fail-closed for reconciliation as `unaccounted` until independently corroborated evidence or an explicit operator reconciliation resolves the contradiction. Child issue closure is informational only. A merged diff outside the node file hints or inside exclusions is a scope-containment violation: the node is not complete even when PR/postmerge/receipt evidence otherwise passes.

## Dispatch and status surfaces

A dispatch envelope is versioned JSON with `schema_version: 1`, `kind: "dispatch-envelope"`, run/node identity, a unique dispatch id, graph hash, immutable issue/branch/receipt keys, structured `file_hints`/`exclusions`, approved sibling set, parent linkage (run, graph, design hash/path, and parent issue), allocated child caps, `harness_invoke.skill: "soleur:one-shot"`, exact args, and a merge gate naming the three required evidence classes. The controller emits but never executes envelopes. Production `run` reconciles live issue/PR/branch/worktree state before every scheduling decision, including resume; reconciliation transport failure emits no envelopes. A production dispatch without a journaled immutable child issue is refused as `missing-child-issue` rather than emitted with a synthetic identifier. `--offline-mock` is the explicit fixture-validation escape: it skips live reconciliation, permits synthetic `dry-run:` issue identifiers, and is forbidden with `--write-issues` or production use. Child caps default to seats 12, CI cycles 8, fix rounds 4, and agent rounds 8; the harness passes them through unchanged. Parent tally entries count only dispatch occupancy, while child counter output is read through `pipeline-tally.sh show --branch <child-branch>` and stored as a snapshot without double counting.

When a correlated child receipt reports `paused-budget-capped`, the journal records `budget_capped` plus a `budget_resume` artifact. Subsequent plain `run` invocations emit no further envelopes; only an explicit `--resume` permits independent scheduling to continue. The capped child is never redispatched by the parent: it resumes through its own child session artifact and later returns terminal evidence. `status` prints a human tree whose first line is:

```text
run=<run-id>
```

Each child line carries node id, state, branch, issue, PR, evidence class, blocker, next action, links, and the exact resume command. `status --json` returns the same versioned state as machine-readable JSON. `stop-scheduling` writes a stop marker and emits one versioned JSON document carrying `active_children`, residual-spend disclosure, and `cancellation_claimed: false`.

Internal operator surfaces are `intake`, `canonicalize`, `begin-dispatch-execution`, `record-dispatch-execution-failure`, `inspect-dispatch-execution`, `record-dispatch-ack`, `record-dispatch-child-exit`, `reset-dispatch`, `clear-issue-creation-uncertainty`, `release-design-claim`, `record-heartbeat`, `record-receipt`, `final-report`, and `cleanup-issues`. The locked subprocess verbs `run-initial-internal`, `run-apply-internal`, `run-finalize-issue-creation-internal`, `clear-issue-creation-uncertainty-internal`, `cleanup-issues-plan-internal`, and `cleanup-issues-finalize-internal` are implementation boundaries rather than operator entry points: their parent process never holds the run flock while performing network reads or writes. `claim-design-internal` and `release-design-claim-internal` execute only inside the design-claim flock critical section. `intake` hashes the design input and emits a decomposition brief; the harness, not the controller, performs judgment-based decomposition and writes the candidate graph. `canonicalize` validates and writes canonical graph bytes. Before spawn the adapter acquires an exact execution lease correlated by run/node/dispatch/envelope hash/session, adapter PID plus process-start token, and the hash of an adapter-held control secret. The raw control secret is never placed in the child prompt, child environment, or journal; ack, execution-failure, heartbeat, and child-exit mutations require it. The starting lease carries an acceptance deadline, so a live-but-nonprogressing adapter becomes `adapter-acceptance-timeout` rather than wedging an offered slot forever. Issue creation compare-and-set ownership is rechecked inside the apply lock critical section. A crashed creator, failed write, or malformed `gh issue create` result is treated as an ambiguous external write: confirmed creations are journaled, every uncertain node is blocked from replacement creation, and uncertainty clears only through exact-key adoption or explicit `clear-issue-creation-uncertainty --yes` after a fresh complete exact-key search plus live-author absence proof; a correlated but non-exact issue or ownership collision makes that proof inconclusive and keeps creation blocked. Nodes after the first failed write in a batch are recorded as unattempted rather than treated as uncertain writes. Crashed batch recovery uses durable per-attempt progress so only nodes whose writes were actually attempted remain uncertain; never-attempted nodes are not blocked as ambiguous external writes. Missing or malformed progress evidence fails closed by treating the whole batch as attempted. The first ambiguous write failure itself emits the closed `ambiguous-issue-creation` machine class instead of a generic internal error. Failure recording is compare-and-set: accepted dispatch evidence is immutable and ambiguous ack transport must be re-queried rather than overwritten. Child exit is journaled independently of terminal success and is first-write immutable. An `adapter-v1` acknowledgement additionally stores the supervision contract, child pid/pgid/start token, and durable child log/stderr/control/ingestion paths. If the adapter dies after ack, the controller owns re-adoption for observation and reconciliation, not autonomous process termination: while the exact child process identity is live it may consume fresh valid stream-json bytes as heartbeat evidence; if that exact process is absent and the original process group is empty it journals orphan exit evidence with `exit_code: null` and `exit_code_known: false`; otherwise the node requires explicit operator reconciliation. Deadline reconciliation surfaces the durable pid/pgid/start-token identity and exact inspect/terminate/verify commands as operator-only guidance rather than killing the process group itself. This never authorizes duplicate dispatch. Process-group emptiness is recorded only as `process_group_empty`; it is not termination proof for side-effecting descendants and does not authorize reset without explicit operator confirmation. `record-heartbeat` requires the exact accepted dispatch/session plus a monotonic nonnegative stream offset; exact replayed offsets are idempotent but apply no new liveness evidence, older offsets are rejected, and only fresh stream progress can revive a stalled child. Heartbeats older than the configured probe interval (default 30 minutes) mark an active child `stalled`; exceeding the evidence deadline (default 6 hours) marks it `unaccounted` with `timeout` evidence. At deadline the adapter requests child process-group termination; if the original process group cannot be proven empty it returns `termination-unverified` and does not sweep the liveness seat as exited. Late but exact externally verified success evidence remains reconcilable rather than being permanently barred solely because the deadline passed. A pre-ack adapter PID that no longer exists is `adapter-lost-before-acceptance`, never silent license to duplicate dispatch. `final-report` always writes `final-report.json`; `partial: true` means at least one node is incomplete, blocked, stalled, unaccounted, or backed by a missing/tampered controller-owned evidence copy. Status and final-report revalidate terminal receipt/postmerge copy hashes; legacy journals without hashes are backfilled with an explicit migration-only reconciliation event, while byte mismatches force `incomplete-evidence` rather than success. `cleanup-issues` comments and applies `orchestrator-terminal` or `orchestrator-blocked`; it closes only terminal successful/failed/skipped/stopped child issues and leaves unaccounted or budget-paused issues open. Cleanup reserves compare-and-set claims under the run lock, performs label/comment/close writes in the unlocked outer process, then finalizes those claims in a separate locked subprocess; a failed write is retained as a failed claim rather than narrated as cleanup success.
