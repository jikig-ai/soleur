# Tasks: #13771 — Hybrid Post-Quantum SSH KEX Preference (`sntrup761x25519`)

**Plan:** `knowledge-base/project/plans/2026-12-11-feat-hybrid-pq-ssh-kex-preference-plan.md`  
**Branch:** `feat-one-shot-13771-hybrid-pq-ssh-kex`  
**Epic:** `#13780` (Wave 1.4) | **ADR:** `ADR-343`

---

## Phase 1: Fleet Server `01-hardening.conf`, On-Host KEX Proofs, Rehearsals & Guard 1

- [ ] **1.1** Pin `KexAlgorithms sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521` in `/etc/ssh/sshd_config.d/01-hardening.conf` across:
  - [ ] **1.1.1** `apps/web-platform/infra/bastion-cloud-init.yml` (immediately BEFORE `PermitUserEnvironment no`, preserving `bastion.test.sh:1662,1981`)
  - [ ] **1.1.2** `apps/web-platform/infra/lib/bastion-lint.py` (update `HARDENING_TEXT` byte-identically)
  - [ ] **1.1.3** `apps/web-platform/infra/cloud-init-git-data.yml` (preserving `MaxStartups`/`MaxSessions`/`ClientAliveInterval 60`/`AuthorizedKeysFile`/`HostKey`/`permissions:`)
  - [ ] **1.1.4** `apps/web-platform/infra/cloud-init.yml` (zero extra comments; keep `- path:` first for M32; do NOT touch `--log-driver`/`--log-opt`/`--restart` per PA-8)
  - [ ] **1.1.5** Verify `cloud-init-registry.yml` and `cloud-init-inngest.yml` remain untouched (CTO T1b)
- [ ] **1.2** Add on-host KEX proof in `apps/web-platform/infra/bastion-hostkey-proof.sh` (Guard 2):
  - [ ] **1.2.1** Add `LC_ALL=C; export LC_ALL; unset GREP_OPTIONS` after `export PATH` (outside `bastion_hostkey_proof()`)
  - [ ] **1.2.2** Keep `bastion_hostkey_proof()` byte-identical to `git_data_hostkey_proof` (`bastion-hostkey-proof-parity.test.sh`)
  - [ ] **1.2.3** Add POSIX `dash` `bastion_kex_proof()` (single `LC_ALL=C awk` pass requiring count `== 1`, `NF == 2`, exact first token in `{sntrup761x25519-sha512, sntrup761x25519-sha512@openssh.com, mlkem768x25519-sha256}`, printing `ok` rc=0 else `kex_not_pq` rc=1)
  - [ ] **1.2.4** Update `bastion_proof()` to capture `bastion_hostkey_proof` first (preserving `rc=2` and suppressing duplicate `ok`), then invoke `bastion_kex_proof` (single-word stdout contract)
  - [ ] **1.2.5** Update `apps/web-platform/infra/bastion-hostkey-proof.test.sh` (`$W/dump-good`, `KEX`/`WRAP`/`GATE` rows including `kex_not_pq` verdict file write + stale verdict cleanup on pass, bump assertion floor)
- [ ] **1.3** Add warning-level `^kexalgorithms ` check against `$_sshd_T_dump` (SIGPIPE-safe `grep -cE ... >/dev/null`, Terraform `$$` escaping, zero new fatal emits) in `apps/web-platform/infra/cloud-init-git-data.yml` `STAGE=sshd_config` `_sshd_absent` block
- [ ] **1.4** Update container rehearsals & Guard 1:
  - [ ] **1.4.1** `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`: add `sshd -T` `kexalgorithms` assertion in `healthy_rk()`, add dedicated `ckex()` helper inside `jf.sh` (`-o LogLevel=DEBUG1`, NO `-W`, asserting hybrid-PQ + classical `curve25519-sha256` + `Authentication succeeded (publickey).`), update `ROW_CASES[B1]: 43 -> 46`, `ROW_CASES[B1-C]: 18 -> 19`, `MIN_CASES: 238 -> 242`
  - [ ] **1.4.2** `apps/web-platform/infra/git-data-runcmd-rehearsal.test.sh` Arm S1: assert `sshd -T` `^kexalgorithms ` on `cloud-init-git-data.yml` AND validate `cloud-init.yml`'s `01-hardening.conf` via `sshd -t`/`-T` inside the existing healthy `_s1_run` container (keeping `_r1p_spins -eq 6` and `_SKIP_CALL_SITES == 5`), updating coupled Arm S1 counts (`+2` across all 5 branches, `_S1_TOTAL: 17 -> 19`, `_S1_SKIPPED: 7 -> 9`, suite floor `92 -> 94`)
  - [ ] **1.4.3** `plugins/soleur/test/cloud-init-user-data-size.test.ts`: add Guard 1 (`extractHardeningKex()` + 6-row mutation matrix over `bastion-cloud-init.yml`, `cloud-init-git-data.yml`, `cloud-init.yml`); measure rendered sizes (re-baseline `WEB_GZIP_BUDGET` modestly ONLY if exceeded)

## Phase 2: Web-Platform SSH Client (`git-auth.ts` & `git-data-container-probe.sh`)

- [ ] **2.1** Update `apps/web-platform/server/git-auth.ts`:
  - [ ] **2.1.1** Import `execFileSync` from `"child_process"` (same specifier as `execFile`) and `reportSilentFallback` from `"./observability"`
  - [ ] **2.1.2** Implement lazy, module-cached `resolveSshKexAlgorithms()` invoked inside `gitDataHostKeyTrust()` AFTER `GIT_DATA_HOST_KEY_PIN_RE` rejection, normalizing `\r?\n` + `.trim()`, filtering `PREFERRED_SSH_KEX_ALGORITHMS` against `ssh -Q kex`, mirroring ALL 3 degraded paths (`probe_threw`, `empty_output`, `no_hybrid_pq`) once via `reportSilentFallback`, and caching fallback results
  - [ ] **2.1.3** Include `"-o", \`KexAlgorithms=\${resolveSshKexAlgorithms()}\`` in `gitDataHostKeyTrust()` `sshOpts` and update JSDoc
- [ ] **2.2** Update `apps/web-platform/test/git-auth.test.ts`:
  - [ ] **2.2.1** Add `vi.doUnmock("../server/observability")` in `afterEach` + `mockObservability()` helper
  - [ ] **2.2.2** Add `"KexAlgorithms"` to `TRUST_KEYS` and lowercase `get("kexalgorithms")` assertions to the real `ssh -G` test
  - [ ] **2.2.3** Add unit tests covering BOTH `gitWithPrivateKeyAuth` and `sshWithPrivateKeyAuth` for OpenSSH `10.0p2`, OpenSSH `9.6p1`, thrown error, classical-only, empty stdout, `reportSilentFallback` calls, and single-call module cache reuse
- [ ] **2.3** Update `apps/web-platform/test/git-data-ssh-connect-bound.test.ts`:
  - [ ] **2.3.1** Narrowly exempt literal `["-Q", "kex"]` inside `sshSites()` `"spawn of ssh"` loop (quote-backreference regex) before `sites.push(...)`
  - [ ] **2.3.2** Add negative planted tests (`["-Q", "kex", "host"]`, `["-Q", "cipher"]`, `["-Q", "kex", ...extra]`) and positive planted test (`["-Q", "kex"]` -> `[]`)
- [ ] **2.4** Update `apps/web-platform/infra/git-data-container-probe.sh` (1-line static `-o KexAlgorithms=sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org`) and `apps/web-platform/infra/git-data-cutover-access.test.sh` (`CPX1` anchored regex at line 3281)

## Phase 3: CI SSH Bridge & Anti-Spoof Live KEX Telemetry

- [ ] **3.1** Update `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.sh`:
  - [ ] **3.1.1** After CLI arg/path validation, filter `mlkem768x25519-sha256,sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org` against `"${WRITE_SSH_CONFIG_SSH:-ssh}" -Q kex`
  - [ ] **3.1.2** Fail closed (`die kex_pq_unavailable ...`) before writing `$out` / `$out.known_hosts` if zero hybrid-PQ algorithms exist
  - [ ] **3.1.3** Emit `KexAlgorithms <filtered>` in both `common()` and `Host *`
- [ ] **3.2** Update `scripts/lib/jump-dial.sh`:
  - [ ] **3.2.1** Reset `JUMP_DIAL_KEX=unknown` at function top
  - [ ] **3.2.2** Extract `kex` via single `LC_ALL=C awk` pass (`<<<"$text"`), resetting on jump-hop lines when `pj != ""`, stopping on FIRST exact `debug1: Host '<hka>' is known and matches the <ALG> host key.`, printing only if `found == 1`, and re-validating `^[A-Za-z0-9@._-]{1,64}$`
- [ ] **3.3** Update `.github/actions/cf-tunnel-ssh-bridge/action.yml` Step 7 (`kex=${JUMP_DIAL_KEX:-unknown}` BEFORE `jump_up_stderr=`) and `apps/web-platform/infra/scripts/jump-dial-probe.sh` (append `kex=<alg|unknown|skipped>` to per-host `SOLEUR_JUMP_DIAL` lines; summary line unchanged)
- [ ] **3.4** Update bridge & probe tests:
  - [ ] **3.4.1** `.github/actions/cf-tunnel-ssh-bridge/write-ssh-config.test.sh` (`ssh -G` on all hosts + `unlisted.example` `Host *`, `10.0p2`, `9.6p1`, classical-only `kex_pq_unavailable` refusal)
  - [ ] **3.4.2** `.github/actions/cf-tunnel-ssh-bridge/bridge-run-bodies.test.sh` (`-Q` pass-through before `$Q` pop in `$STUB/ssh`, distinct jump/target KEX, `B4`/`T7`/`U1` updates, banner-replay spoof & failed ProxyJump target `kex=unknown` rows)
  - [ ] **3.4.3** `apps/web-platform/infra/scripts/jump-dial-probe.test.sh` (distinct jump/target KEX attribution, exact-line updates, `kex=skipped`, `kex=unknown`, banner-replay spoof rows)

## Phase 4: Honest Ledger Update, Notify-Only Follow-Through & CI Registration

- [ ] **4.1** Update `scripts/encryption-posture-ledger.json` (`enforced_at` symbol anchors + `pqc_evidence` on the 5 `#13771` rows; keep `pqc_kex: "classical-exception"`, `disclosed_as: "not-publicly-claimed"`, `expires_on: "2027-03-06"`, `conn[10]` `vendor-blocked`, and zero new `ProxyJump`/`ProxyCommand`/`HostKeyAlias <host>` tokens)
- [ ] **4.2** Create `scripts/followthroughs/ssh-pq-kex-13771.sh` (`chmod 0755`, `#7797` xtrace `exit 78` first before `trap`, `never-0/never-1` trap preserving `2/3/5/78`, env scrub, AP-027 `SOLEUR_FT_EARLIEST`, `BUDGET=240`, client-side `head_branch`/`head_repository`/`event` + truncation checks, independent `web-platform-release.yml` & `bastion_host_replace` checks, anchored `replace applied: web-2\.`, `git_data_host_replace` apply+poll+`Load the rotated git-data pin`, `jump_probe.created_at > max(web2_completed_at, gitdata_completed_at)`, `SSH_PQ_KEX_REGRESSION` & `VERIFIED_READY_FOR_LEDGER_FLIP` `exit 5`)
- [ ] **4.3** Create `scripts/followthroughs/ssh-pq-kex-13771.test.sh` (Guard 4 — strict `gh` PATH-fake argv-selector refusal `exit 64` + empty refusal log, all 6 mutation matrix rows, ADR-193 self-test, literal floor, `PASS + FAIL == CASES` conservation)
- [ ] **4.4** Register & sync CI manifests:
  - [ ] **4.4.1** Add `run_suite "scripts/followthroughs/ssh-pq-kex-13771" ...` to `scripts/test-all.sh`
  - [ ] **4.4.2** Add `AFFECTED_SCRIPTS_FOLLOWTHROUGHS_SSH_PQ_KEX_13771_PATHS` to `scripts/lib/test-affected-paths.sh`
  - [ ] **4.4.3** Run `python3 scripts/regenerate-shard-manifest.py --incremental --write` (`scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv`)
  - [ ] **4.4.4** Bump `MIN_FIRING_SUITES` (`79 -> 80`) in `scripts/guard-vacuity-floor.test.sh`

## Phase 5: Verification & Post-Merge Tracking

- [ ] **5.1** Run all local non-Docker verification suites (`Deterministic Verification Commands` in plan), `lint-encryption-posture.py --repo-sweep`, `guard-vacuity-floor.test.sh`, `web-hosts-generic.test.sh`, `test-no-tofu-ssh.sh`, `grep-q-pipe-guard.test.sh`, `lint-followthrough-varq-ban.sh`, `lint-shell-trace-credential-refusal.py`, `vitest`, `next typegen`, `tsc --noEmit`, and `eslint`
- [ ] **5.2** Ensure review pass invokes `soleur:engineering:review:user-impact-reviewer` and `soleur:engineering:review:observability-coverage-reviewer` and passes `soleur:gdpr-gate` at `soleur:work` Phase 2 exit
- [ ] **5.3** At ship/post-merge: comment deferred `cloud-init-registry.yml` and `cloud-init-inngest.yml` templates on `#13777`, and file follow-through issue (`follow-through` label, `<!-- soleur:followthrough script=scripts/followthroughs/ssh-pq-kex-13771.sh earliest=<merge_ts_utc> secrets=GH_TOKEN -->`) tracking post-merge cattle replaces + `jump-dial-probe.yml` + follow-up `hybrid-sntrup` ledger flip PR (promoting only `conn[9]`/`conn[11]`/`conn[12]`; keeping `conn[14]`/`conn[15]` `classical-exception` and retargeting `tracking_issue` to `#12867` until J-b)
