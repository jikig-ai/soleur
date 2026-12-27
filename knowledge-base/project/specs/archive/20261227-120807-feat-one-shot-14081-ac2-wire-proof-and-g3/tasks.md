# Tasks — feat-one-shot-14081-ac2-wire-proof-and-g3

- [x] T1 (RED): Write failing hermetic test suite `tests/scripts/test-web1-ac2-wire-proof.sh` covering live pinned `v1.63.0` loopback wire capture, negative `automount=true` mutant, Phase F `destroy` detach-only proof, and fail-closed grader mutants.
- [x] T2 (GREEN): Implement `scripts/web1-ac2-hcloud-wire-proof.py` (stdlib-only loopback `HCLOUD_ENDPOINT` wire-capture harness + lockfile-readonly verifier + standalone report grader) and pass `tests/scripts/test-web1-ac2-wire-proof.sh`.
- [x] T3: Register `tests/scripts/web1-ac2-wire-proof` in `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, and `scripts/suite-shard-legs.tsv`.
- [x] T4: Update `knowledge-base/engineering/operations/runbooks/web1-replacement-dispatch-evidence-package.md` with G3 discharge (`#14797`), G1 two-layer AC2 CTO ruling + Layer 1 verification, and G4 PR-1/PR-2 split.
- [ ] T5: Run linters, affected test suites, multi-seat review + CLO compliance review, archive KB artifacts, and ship/merge PR-1 (`Ref #14081`).
