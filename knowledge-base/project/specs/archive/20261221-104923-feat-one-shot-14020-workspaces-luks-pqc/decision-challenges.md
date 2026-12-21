# Decision Challenges — `feat-one-shot-14020-workspaces-luks-pqc`

No new technical, legal, taste, or operator scope decisions arose during planning for Issue `#14020` (Epic `#13780`). This PR is the mechanical post-merge discharge of previously settled rulings recorded in `knowledge-base/project/specs/archive/20261211-233005-feat-one-shot-13772-pqc-keyward-luks-byok/decision-challenges.md` (`T3` and `T3-legal`) and `ADR-343` (`status: accepted`, 2026-12-08) once live `workspaces-luks-verify.yml` runs `48904602323` (`2026-12-12`) and `50613085740` (`2026-12-20`) observed `cipher=aes-xts-plain64 keysize=512` on `web-1`.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T3 (carry-forward from `#13772`) Promote `hcloud_volume.workspaces_luks` to `symmetric_key_bits: 256` and `pqc_status: "symmetric-256-grover-safe"` after live `web-1` `workspaces-luks-verify.yml` observation | technical | Ruled by CTO agent, 2026-12-11: promote `hcloud_volume.workspaces_luks` only in a separate post-merge commit after live `workspaces-luks-verify.yml` observes `cipher=aes-xts-plain64 keysize=512` on `web-1`, keeping `web_host.container_writable_layer` and `hcloud_volume.workspaces` at `pqc_status: "unverified"` - enforces ADR-343 C1/§6 live-measurement honesty and weakest-row parity (discharged mechanically by runs `48904602323` and `50613085740`). |
| T3-legal (carry-forward from `#13772`) Keep `disclosed_as` unchanged and zero edits to `docs/legal/**` / `plugins/soleur/docs/pages/legal/**` | operator (legal-risk) | Ruled by CLO agent, 2026-12-11: keep `disclosed_as` unchanged, keep unmeasured LUKS rows (`hcloud_volume.workspaces`, `web_host.container_writable_layer`, `hcloud_volume.git_data_luks`) at `pqc_status: "unverified"` with `symmetric_key_bits` omitted, and make zero edits to `docs/legal/**` or `plugins/soleur/docs/pages/legal/**` - preserves ADR-343 C1–C6 and prevents premature Guard 1 weakening. |
