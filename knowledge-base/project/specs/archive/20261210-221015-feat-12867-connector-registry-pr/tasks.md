# Tasks: connector and registry PR (#12867)

Plan: `knowledge-base/project/plans/2026-12-07-feat-bastion-tunnel-connector-registry-dialer-pr-plan.md`.
Implementation is gated on J-a (the jump PR's role map and gate library) reaching `main`.

## Phase 0 (read-only, after J-a merges)

- [x] 0.1 Read J-a on `main`: gate-library function names, the map, DR-1, `jump-dial-probe.yml`; adjust plan names.
  Done 2026-12-09 against J-a's merge `5071817a34` (merged into this branch). The holder is `local.jump_holder`, a
  local with no tftest override (D2), so F15 was re-ruled (Ruled by CTO agent, 2026-12-09): the rule is a precondition
  on the tunnel config and the bastion, the bastion's origins are holder-free, a sandboxed holder-swap suite proves
  it, and `required_version` stays `>= 1.7`. Names and the ruling are written into the plan.
- [x] 0.2 Read the pinned cloudflared tag's `/diag/tunnel` id field and the connections API `.id` docs (F5).
  Done 2026-12-07. At tag 2026.10.4, `diagnostic/consts.go` maps `/diag/tunnel` to `TunnelState`, whose
  `connectorID` field is `ClientConfig.ConnectorID` (`client/config.go`: `uuid.NewRandom()` on each start, sent to the
  edge as `ConnectionOptions.ClientID`). The API docs call `conns[].client_id` the "UUID of the Cloudflare Tunnel
  connector" and label `result[].id` only as a connection UUID (their example shows the two equal). Ruling: C-a
  matches the sent id against `conns[].client_id`, the documented connector key and the one the census remediation
  already DELETEs by. The after-read row "bastion id live" stays the proof.
- [x] 0.3 Confirm `SENTRY_ACTIONS_RO_TOKEN` reaches both replace routes (control read).
  Done 2026-12-07. Both routes bind the repo secret (`bastion-host-replace.yml` readiness and boot-verify steps, passed
  from `apply-web-platform-infra.yml` `bastion_host_replace`; the `web_host_replace` breadcrumb step). Control reads:
  bastion run 47843776211 (2026-12-07) read the boot trail through `fresh_boot_ready`; web run 46203954064
  (2026-11-29, the latest web-host replace) did the same for web-2.

## C-a (no-op PR)

- [x] 1.1 RED: Guard 1 (off render == stripped template), narrowed `no_directive`, `tpl_inputs`/`WANT` pins.
- [x] 1.2 RED: Guard 2 census rows (`[expected]` argument; existing rows unchanged).
- [x] 1.3 RED: Guard 3 lint rows (origins lock set-equality, 7844 rule).
- [x] 1.4 RED: Guard 4 replace-guard fixtures and the route sweep.
- [x] 1.5 RED: tftest rows (F11 holders validation and preconditions, origins-lock row for the committed holder,
  holders-lock row); `bastion-origins-holder-swap.test.sh` (holder rewritten to `bastion` and `web-2`); the holder-free
  static row in `bastion.test.sh`.
- [x] 1.6 RED: `.deb` parity row in `cloudflared-pin-staleness.test.sh`; rehearsal row C1; the connector-on BUDGET
  row and the prose-block `no_directive` mutants (CTO rulings 2026-12-10).
- [x] 2.1 GREEN: `variables.tf`, `server.tf`, `tunnel.tf` (with the F11/F15 preconditions), `bastion.tf`.
- [x] 2.2 GREEN: `bastion-cloud-init.yml` connector blocks; `bastion-connector.sh` (+ test); both locks.
- [x] 2.3 GREEN: `bastion-lint.py`; census script, workflow count, title and remediation texts; verifier arm.
- [x] 2.4 GREEN: gate-library guard and both route calls. (No `target` input: the `deploy.` dial is `canary-status.yml`,
  Ruled by CTO agent, 2026-12-10.)
- [x] 3.1 Sweep single-holder consumers to the set shape.
- [ ] 4.1 `run-registered-suites.sh` detached, exit-code file read; measure connector-on stored bytes; one-time
  off-render diff into the PR body.
- [x] 5.1 Docs: ADR-327 addendum, ADR-114, `bastion-host.md`, `web-host-replace.md`, `cloudflared.provenance.md`;
  comment on #12871.
- [ ] 6.1 Draft PR (`Ref #12867`), first body line naming the four workflows a merge fires; review; owner's typed go
  to merge.

## Review of #13894 (PANEL_SHA 20ded488c8; CTO rulings 2026-12-10)

Panel: 2 design seats + 9 seats + structural map. CI reds fixed in `308b758ce6`. Two CTO rulings bind the rows below
(ruling 1: F8 reads the census first, n != 1 passes with no Hetzner/Sentry read; ruling 2: dispositions A-H).

- [x] R0 CI reds: trap-ownership annotations, ADR-114 MD004, parity-test keys, size model evaluates the blocks.
- [x] R1 Gate lib: `$(set +o)` save/restore turns errexit OFF in every caller (code-quality P2); save `$-`/pipefail
  without a subshell; row: source under `set -euo pipefail`, assert `$-` and pipefail unchanged.
- [x] R2 (G) Remove `shutdown_before_deletion = true` from `hcloud_server.bastion`; C-b carries it (drift alarm).
- [x] R3 (D) `RestartSteps=5`, `RestartMaxDelaySec=10min` on `soleur-cloudflared.service`; pinned by a row.
- [x] R4 (H) Precondition on the tunnel config and `hcloud_server.bastion`: holders has bastion => deploy and registry
  origins are in `local.bastion_connector_origins`; tftest row with a moved origin RED.
- [x] R5 F8 restructure: ruling 1 table + (B) `expected` from the holders lock (inert only at lock 1; lock >= 2, one
  live, no id: web target refuses IDENTITY UNKNOWN) + (C) sent id carries its time, census `run_at`; IDENTITY STALE;
  and (A) a full page reads `unread`. Rows per the two rulings (F8-13/15/18/23 flips, F8-26..30, L7/L9/L10, mutants).
- [x] R6 (A) Identity over an infra-only Sentry project: `sentry_project` + `sentry_key` in `infra/sentry/`, the DSN
  into Doppler `prd_terraform` only, `var.bastion_identity_dsn` rendered only in the connector block, `send()` to it,
  the guard queries that project; precondition: while holders has bastion the DSN parses and its project differs.
  CTO plumbing sub-ruling (b), superseding "Doppler": the Sentry root outputs the key's DSN `sensitive = true`; the
  main root reads it with `data "terraform_remote_state"` (same R2 bucket, key web-platform/sentry/terraform.tfstate)
  under `count = contains(var.tunnel_connector_holders, "bastion") ? 1 : 0`, as
  `try(data.terraform_remote_state.sentry[0].outputs.bastion_identity_dsn, "")`; never nonsensitive(); only inside
  the connector block; an empty value fails the precondition while bastion is a holder. The guard's project slug is a
  committed literal (`bastion-identity`) pinned by a test against the Sentry root's project. Project + key ship in
  C-a (applied by apply-sentry-infra.yml at merge). Rejected: Doppler write (DOPPLER_TOKEN_TF to a new workflow), the
  sentry provider in the main root (SENTRY_AUTH_TOKEN in every per-merge apply).
- [x] R7 (E) Web route's F8 step executed under stubs (args pinned, refusal exits, `|| true` refused); plan-based
  guard: every CI route applying a saved web-platform plan runs the guard once per deleted bastion/web server.
  CTO sub-ruling (option 1, wire ALL web-platform-root saved-plan applies in C-a; ~18 in apply-web-platform-infra.yml
  plus bastion-host-create/replace, deploy-pipeline-fix, git-data-root-key; cf-lb-overlay if it is this root):
  `bash tests/scripts/lib/bastion-host-replace-gate.sh connector-guard-plan <planfile>` runs `terraform show -json`.
  1 any failure (show fails, no resource_changes array) refuses; 2 the exact plan file the apply uses, guard first,
  same job; 3 a delete is any actions containing "delete" on hcloud_server.bastion / hcloud_server.web["web-<n>"]
  (module-prefixed too), another web key refuses; 4 bastion pin = change.before.id, never `none` for a delete;
  5 census read once, every host judged, any refusal refuses; 6 sweep refuses an apply in this root without the guard
  before it, an apply without a saved plan file, `|| true`, continue-on-error, `if: always()` on the guard step;
  7 composite actions scanned, other roots excluded by working-directory via an explicit list (unknown root fails);
  8 executed row for the per-merge job: no delete passes with zero reads and no CF_API_TOKEN; a stubbed web-2
  delete with a refusing guard exits non-zero before the apply. `[ack-destroy]` does not bypass it.
- [x] R8 Census suite: instrument self-test + `MIN_CASES` outside `assert_eq` (test-design P2).
- [x] R9 P3 batch (plan/ADR/runbook text, census alert dedupe + close-all + restored text, `dport 7844`; the test-hardening rest is #13918, for C-b): runbook/issue-body remedies (agent-native F1-F7), title dedupe + close-all (history F2, DI P3),
  restored create-vs-replace text, ADR-327 citations/amendments (arch 3-6, history F1), R10 step 0, id-unit rows,
  sender/reader parity, port 20241 parity, tftest lock regex, unit hardening, `dport 7844` anchor, guard 3 text.
- [x] R10 File (#13913 egress lint; #13914 operator-local apply; #13915 boot-verify poweroff): (F) egress lint refuses unparsed statement forms; (E) the operator-local apply and boot-verify
  poweroff routes the guard cannot cover.
- [x] R11 CI reds on 994e0eba41 (`29e52814ef`): repo-global censuses the new constructs entered (encryption ledger, trap
  high-water, Sentry destroy-filter scope, bastion push-filter shape, root-key remote-state, web-1 ratchet, cutover D5,
  credential-guard association map, workflow byte budget, R2 shrink list). Learning:
  `knowledge-base/project/learnings/2026-12-10-every-new-kind-of-construct-i-added-entered-a-census-i-never-ran.md`;
  filed #13927 (context-reviewed-gate merge exemption); luks-monitor-install bound timeouts are #13796, not this PR.

- [x] R12 Incident-PIR gate (scan fired on design nouns only): Ruled by CTO agent, 2026-12-10: reword the
  failure-mode and measurement nouns in the plan and PR body (F9 "shared-origin failure"; the ADR-327 "archive
  episode" criterion) and author no PIR. No live event took place; the 2026-12-06 archive episode was a third-party
  package archive refusing a CI rehearsal build (ADR-188 SKIP). Gate defect context added to #7800.
- [x] R13 KB archive (done 2026-12-10 at ship Phase 6.45, with 4.1 running on the merge head; guards-ruleset's
  unarchived-artifact step was the trigger): Ruled by CTO agent, 2026-12-10: after 4.1, archive this plan and this spec dir at ship Phase
  6.45 inside #13894, repoint ADR-327's plan link to the archive path in the same commit, and update the PR body's plan
  link. C-b's branch creates its own plan (`governing_plan:` the archived C-a plan) with C-b's holds copied verbatim
  and its own tasks.md carrying 7.1-7.3 and ruling G.

## C-b (flip, after C-a merges)

- [ ] 7.1 Flip, lock line, ledger rows, C4 edges, ADR status, model bracket.
- [ ] 7.2 `## Measurement` re-read at merge; owner's typed go to merge.
- [ ] 7.3 Activation: J-c merge if needed, `plan_only` then real bastion replace, after-read; record on #12867.
