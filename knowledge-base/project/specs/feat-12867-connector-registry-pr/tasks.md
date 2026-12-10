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

## C-b (flip, after C-a merges)

- [ ] 7.1 Flip, lock line, ledger rows, C4 edges, ADR status, model bracket.
- [ ] 7.2 `## Measurement` re-read at merge; owner's typed go to merge.
- [ ] 7.3 Activation: J-c merge if needed, `plan_only` then real bastion replace, after-read; record on #12867.
