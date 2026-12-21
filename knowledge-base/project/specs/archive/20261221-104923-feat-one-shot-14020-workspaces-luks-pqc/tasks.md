# Tasks: promote `hcloud_volume.workspaces_luks` to `symmetric_key_bits: 256` (`#14020`)

Plan: `knowledge-base/project/plans/2026-12-21-chore-promote-workspaces-luks-pqc-plan.md`

## Phase 1: Setup

- [x] 1.1 Verify branch `feat-one-shot-14020-workspaces-luks-pqc` is up to date with `origin/main` (`git fetch origin main && git log HEAD..origin/main --oneline`) and read `hcloud_volume.workspaces_luks` plus `web_host.container_writable_layer` in `scripts/encryption-posture-ledger.json`.
- [x] 1.2 Run baseline Layer A sweep (`python3 scripts/lint-encryption-posture.py --report`) to confirm clean starting state.

## Phase 2: Core Implementation

- [x] 2.1 Perform a surgical in-place edit on only the `hcloud_volume.workspaces_luks` entry in `scripts/encryption-posture-ledger.json` (preserving 1-space file indentation, 4-space `at_rest` indentation, raw UTF-8 punctuation on sibling rows, and zero edits to any other row):
  - [x] 2.1.1 Update `at_rest.evidence`: replace the pending parenthetical `(#13772; pqc_status stays unverified until live post-merge observation on web-1, promotion tracked #14020)` with the verified live observation citing `workspaces-luks-verify.yml` runs `48904602323` (`2026-12-12`, `main 1c9073ccb94efd77499c71df93a9c56e98bcb83a`) and `50613085740` (`2026-12-20`, `main 183f1f0736f2a0b190b16ce55812ca8174f90286`, zero-decay C2 anchor), `outcome_class=pass outcome_reason=verified`, backtick-quoted `[luks-monitor] OK: /mnt/data is LUKS-backed (device_type=crypto_LUKS mount_source=/dev/mapper/workspaces escrow=ok header=readable cipher=aes-xts-plain64 keysize=512 boot_id=8c86d413-5e03-46de-9c73-dabec64c096e)`, and unquoted `web-1` (no `\"web-1\"` or `10.0.1.10` literals so `web-hosts-generic.test.sh` ratchets stay unchanged). Preserve all existing `#13365` trail and content anchors (`workspaces-cutover.sh`, `workspaces-luks.tf`, `soleur-host-bootstrap.sh`).
  - [x] 2.1.2 Insert `    "symmetric_key_bits": 256,` immediately before `"pqc_status"` and change `"pqc_status": "unverified"` to `"pqc_status": "symmetric-256-grover-safe"`.
  - [x] 2.1.3 Confirm `disclosed_as` (`docs/legal/privacy-policy.md:Encrypted workspace storage`), `defends_against`, `does_not_defend`, `live_verification`, `device_binding`, `web_host.container_writable_layer` (`pqc_status: "unverified"`, no `symmetric_key_bits`), `hcloud_volume.workspaces` (`pqc_status: "unverified"`, no `symmetric_key_bits`), and all `docs/legal/**` + `plugins/soleur/docs/pages/legal/**` files remain untouched.

## Phase 3: Testing

- [x] 3.1 Run TS1 (`jq` contract check on `hcloud_volume.workspaces_luks`), TS2 (`jq` weakest-row parity on `web_host.container_writable_layer` and `hcloud_volume.workspaces` + `diff -u` non-target row invariance against merge-base), and TS5 (diff boundary check confirming empty legal diff and `scripts/encryption-posture-ledger.json` as the sole non-KB changed file).
- [x] 3.2 Run TS3: `python3 scripts/lint-encryption-posture.py --report` and merge-base `pqc_status` tally delta check (`+1 symmetric-256-grover-safe`, `-1 unverified`, `0` total stores delta, ending with `0 unledgered, 0 failing checks -> PASS`).
- [x] 3.3 Run TS4 directly affected suites (with last measured durations from `scripts/suite-durations.tsv`):
  - `bash scripts/lint-encryption-posture.test.sh` (last measured: 24.1s)
  - `bash plugins/soleur/test/pqc-provider-probe.test.sh` (last measured: 32.2s)
  - `bash scripts/lint-betterstack-emitter-read.sh` (last measured: 1.1s)
  - `bash scripts/lint-betterstack-emitter-read.test.sh` (last measured: 2.9s)
  - `bash apps/web-platform/infra/web-hosts-generic.test.sh`
- [x] 3.4a Run the affected-test exit gate (`bash "${CLAUDE_PLUGIN_ROOT}/scripts/gate-or-skip.sh"`) locally before review/ship (all 5 directly affected suites passed; `gate-or-skip.sh` hit `rc=6 budget-deferred` at 2400s with 0 `[FAIL]` lines, deferring full battery to CI).
- [ ] 3.4b Verify CI's required `test` check (including the merge-blocking `encryption-posture` job) passes on the pushed ready head.
