# Decision challenges — feat-credential-broker-pr3a0-11637

Technical forks for PR-3a0 of #11637 (mirror-workflow signing, CTO F22), ruled by the CTO agent (technical forks are not operator questions). They continue the F1-F35 numbering of `knowledge-base/project/specs/feat-credential-broker-pr3-11637/decision-challenges.md` on the PR-3 branch, where these rows are copied when that branch next rebases. `<proxy>` stands for the registry proxy image.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| F36 AC-L8 restore refusal in PR-3a0 | technical | Ruled by CTO agent, 2026-12-06: PR-3a0 covers the mirror-leg half. The engine gains `assert_signed`, a read-only `cosign verify` with the exact pinned identity, run at GHCR before any zot write and at zot after the copy (mirror) and on both targets (verify); a stubbed-cosign test proves unsigned and wrongly signed indexes refuse. The restore half is obligation 7 in PR-3b: when the image joins the restore pin set, `scripts/registry-restore-from-ghcr.sh` must run the same identity check for it, with its own refusal test. |
| F37 zot signature | technical | Ruled by CTO agent, 2026-12-06: sign once, at GHCR, and copy GHCR's signature tag `sha256-<hex>` to zot through the existing `copy()`; verify at both. AC-A15's "signs at GHCR and zot" reads "signs at GHCR, carries the signature to zot, verified at both". One Rekor entry, identical bytes at both registries, the same signature PR-3b's restore will copy. |
| F38 verify transport and permissions | technical | Ruled by CTO agent, 2026-12-06: verify offline in every mode with `--trusted-root=apps/web-platform/infra/cosign-trusted-root.json`, `--certificate-identity` the mirror workflow on main, the GitHub OIDC issuer, `--certificate-github-workflow-repository jikig-ai/soleur` and `--certificate-github-workflow-ref refs/heads/main`, on the digest; cosign-installer at the reusable-release SHA with cosign v3.1.1 in all three jobs. Only the mirror job gains `id-token: write`; verify keeps `{contents: read, packages: read}`. |
| F39 rehearse | technical | Ruled by CTO agent, 2026-12-06: rehearse runs the real cosign through the same verify code on both throwaway-zot copies and requires a refusal; only the measured unsigned answer counts (cosign v3.1.1: exit 10, `Error: no signatures found`, measured 2026-12-06), so a broken call fails the run. The workflow requires the completion line and two refusal markers. |
| F40 test home | technical | Ruled by CTO agent, 2026-12-06: both the static identity pin and the stubbed-cosign behaviour test live in the existing image-pin test (Guards 2, 2b and a new 2d); no new shell suite. |
| F41 where cosign runs | technical | Ruled by CTO agent, 2026-12-06: both `cosign sign` and `cosign verify` live in the engine. Guard 2b widens by exactly two exceptions: one pinned sign line inside a once-defined `sign()` called by one bare statement in the mirror arm, and one pinned verify line inside a once-defined `cosign_verify()` called only by `assert_signed` and `assert_unsigned_refused`. cosign stays refused everywhere else in the engine and its library. Mirror order: copy to GHCR, private, verify_target, sign, assert_signed GHCR, copy image and signature to zot, verify_target, assert_signed zot. |

## Measurements behind the rulings (2026-12-06, cosign v3.1.1, throwaway zot)

- Unsigned image: exit 10, `Error: no signatures found`.
- A copy signed with a throwaway key (another signer, no transparency-log entry): exit 1, `Error: no matching attestations: failed to verify log inclusion: not enough verified log entries from transparency log: 0 < 1`.
- Unknown flag, unreadable trusted root, unreachable registry: exit 1, each with its own text.
- Rehearse mode run end to end with the pinned crane and cosign binaries: both unsigned copies refused, completion line `targets=2 signed=0 unsigned_refused=2`.

## Operator holds (epic #9842)

No standing delegation is recorded on the epic. Each hold carries the owner's explicit go-ahead and stays the owner's:

| Item | Class | Ruling |
|---|---|---|
| Merge PR-3a (applies migration 198 to prd) | operator (production write) | Operator-authorizes; classified by CTO agent, 2026-12-06. |
| Mirror-mode dispatch after PR-3a0 merges, then a verify dispatch at least 3 h later, both run ids on #11637 | operator (production write) | Operator-authorizes; one go-ahead covers both, and the agent arms a watch after the mirror dispatch. |
| Optional verify dispatch of #13549 | operator (owner-reserved) | Operator-authorizes. |
| Create the Flagsmith flag credential-broker, off, FLAG_CREDENTIAL_BROKER=0 in Doppler | operator (third-party system) | Operator-authorizes; tracked by the open action-required issue #13160. |
