# Tasks: connector and registry PR (#12867)

Plan: `knowledge-base/project/plans/2026-12-07-feat-bastion-tunnel-connector-registry-dialer-pr-plan.md`.
Implementation is gated on J-a (the jump PR's role map and gate library) reaching `main`.

## Phase 0 (read-only, after J-a merges)

- [ ] 0.1 Read J-a on `main`: gate-library function names, the map, DR-1, `jump-dial-probe.yml`; adjust plan names.
  Open as of 2026-12-07: J-a is draft #13684 (J-log is draft #13671); neither is on `main`, and
  `jump-dial-probe.yml` is absent there.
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

- [ ] 1.1 RED: Guard 1 (off render == stripped template), narrowed `no_directive`, `tpl_inputs`/`WANT` pins.
- [ ] 1.2 RED: Guard 2 census rows (`[expected]` argument; existing rows unchanged).
- [ ] 1.3 RED: Guard 3 lint rows (origins lock set-equality, 7844 rule).
- [ ] 1.4 RED: Guard 4 replace-guard fixtures and the route sweep.
- [ ] 1.5 RED: tftest rows (F11 holders, F15 `jump_holder` validation and origins-lock rows, holders-lock row).
- [ ] 1.6 RED: `.deb` parity row in `cloudflared-pin-staleness.test.sh`; rehearsal connector-on rows.
- [ ] 2.1 GREEN: `variables.tf`, `main.tf`, `server.tf`, `tunnel.tf`, `bastion.tf`.
- [ ] 2.2 GREEN: `bastion-cloud-init.yml` connector blocks; `bastion-connector.sh` (+ test); both locks.
- [ ] 2.3 GREEN: `bastion-lint.py`; census script, workflow count, title and remediation texts; verifier arm.
- [ ] 2.4 GREEN: gate-library guard and both route calls; `target=deploy` on `jump-dial-probe.yml`.
- [ ] 3.1 Sweep single-holder consumers to the set shape.
- [ ] 4.1 `run-registered-suites.sh` detached, exit-code file read; measure connector-on stored bytes; one-time
  off-render diff into the PR body.
- [ ] 5.1 Docs: ADR-327 addendum, ADR-114, `bastion-host.md`, `web-host-replace.md`, `cloudflared.provenance.md`;
  comment on #12871.
- [ ] 6.1 Draft PR (`Ref #12867`), first body line naming the four workflows a merge fires; review; owner's typed go
  to merge.

## C-b (flip, after C-a merges)

- [ ] 7.1 Flip, lock line, ledger rows, C4 edges, ADR status, model bracket.
- [ ] 7.2 `## Measurement` re-read at merge; owner's typed go to merge.
- [ ] 7.3 Activation: J-c merge if needed, `plan_only` then real bastion replace, after-read; record on #12867.
