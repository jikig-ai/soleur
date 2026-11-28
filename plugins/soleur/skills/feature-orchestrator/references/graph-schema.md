# Feature orchestrator graph schema v1

The graph is the machine-readable boundary between an approved design and child dispatch. `schema_version` is integer `1`; a missing or unknown version is invalid. The canonical representation is deterministic JSON with object keys sorted, arrays sorted where order is not semantic, nodes sorted by id, and one trailing newline. Approval binds SHA-256 of those canonical bytes and of the exact public-write bytes generated from them.

## Top-level shape

```json
{
  "schema_version": 1,
  "nodes": []
}
```

`nodes` must be non-empty. Unknown node fields are rejected so a typo cannot silently drop a safety constraint.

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

Defaults are max 5 features and concurrency 2. Hard stops are 10 features and concurrency 3. Cap failures are policy failures, not schema failures. Two nodes that overlap file hints or share a controlled resource are invalid policy unless one is explicitly ordered after the other through `depends_on`; the orchestrator must not synthesize hidden serialization edges.

## Node states

`pending` → `active` → `complete` is the happy path. `failed-permanent` recursively marks descendants `skipped-blocked`. `unaccounted`, `paused-budget-capped`, and `stalled` block descendants pending reconciliation. `ready` is a derived scheduling view, not proof of dispatch.

## Evidence classes

`classifyEvidence` distinguishes:

- `transport-failure`: the evidence fetch or child transport failed;
- `negative-state`: PR not merged or postmerge verification reports non-pass;
- `malformed-evidence`: JSON shape/key correlation is wrong;
- `missing-evidence`: required artifact or receipt is absent;
- `timeout`: deadline expired;
- `success`: PR merged, postmerge artifact passes, and receipt correlates exactly by run id, node id, branch, and PR.

Missing or malformed evidence is fail-closed. Child issue closure is informational only.

## Dispatch and status surfaces

A dispatch envelope is versioned JSON with `schema_version: 1`, `kind: "dispatch-envelope"`, run/node identity, graph hash, immutable issue/branch/receipt keys, `harness_invoke.skill: "soleur:one-shot"`, exact args, and a merge gate naming the three required evidence classes. The controller emits but never executes envelopes.

`status` prints a human tree whose first line is:

```text
feature-orchestrator-status schema_version=1 run=<run-id> classification=<class>
```

Each child line carries node id, state, branch, issue, PR, and evidence class. `status --json` returns the same versioned state as machine-readable JSON. `stop-scheduling` writes a stop marker and prints `active_children=`, residual-spend disclosure, and `cancellation_claimed=false`.
