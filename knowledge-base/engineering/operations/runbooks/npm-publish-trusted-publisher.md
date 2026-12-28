# Runbook: npm Publish is red - the trusted-publisher binding

**TL;DR:** a red `npm Publish` run on main prints an `NPM_OIDC_VERDICT=` line from its
"Diagnose npm OIDC trusted-publisher binding" step. That step exits 0, so `gh run view <id>
--log-failed` does NOT show it; read the full log (command below). While the verdict is
`trusted-publisher-missing-or-mismatched`, the owner of the `@soleur` npm scope runs the
`npm trust github` command for the failing job (`jobs.publish` -> `@soleur/opencode` under
`## The owner step`; `jobs.publish-dsh` -> `@soleur/dsh` under `## @soleur/dsh Trusted-Publisher
Bootstrap (Post-1.0, OP-1)`). Nothing else in this repository can create that entry. Context:
ADR-310 (accepted for `@soleur/opencode` via `#11763` / closed `#11633`; `gated-pre-1.0` for
`@soleur/dsh`).

## Reading the verdict

`npm-publish.yml` runs three jobs: `publish` (`@soleur/opencode`), `gate-dsh` (upstream `@deepseek-ai/dsh >= 1.0.0` gate), and `publish-dsh` (`@soleur/dsh`, runs only when `gate-dsh` emits `ready=true`). Inspect per-job status and logs directly via `--job`:

```bash
id=$(gh run list --workflow npm-publish.yml --branch main --limit 1 --json databaseId -q '.[0].databaseId')
gh run view "$id" --json jobs -q '.jobs[] | "\(.databaseId)\t\(.name)\t\(.conclusion)"'
gh run view "$id" --log | /usr/bin/grep -aE '(^|[0-9]Z )(NPM_OIDC_VERDICT|DSH_NPM_PUBLISH_GATE|status|message|body_bytes|curl_rc|repository|workflow|environment|fix|detail)='
# Or scope to a single job (publish, gate-dsh, or publish-dsh):
# gh run view --job <job-id> --log | /usr/bin/grep -aE '(^|[0-9]Z )(NPM_OIDC_VERDICT|DSH_NPM_PUBLISH_GATE|status|message|body_bytes|curl_rc|repository|workflow|environment|fix|detail)='
# And inspect deploy-docs.yml for the DSH Format 1 plugin-market index status:
# docs_id=$(gh run list --workflow deploy-docs.yml --branch main --limit 1 --json databaseId -q '.[0].databaseId')
# gh run view "$docs_id" --log | /usr/bin/grep -aE '(^|[0-9]Z )DSH_MARKET_INDEX='
```

The run page also carries one `npm trusted publisher` error annotation naming this runbook.

## Symptom table

| Run log shows | Meaning | Action |
|---|---|---|
| `npm error code E404` on `PUT`, in a run of the workflow from before the OIDC switch | Cause not established from the logs: an expired long-lived token and a scope not claimed for the token's account are both hypotheses | Superseded by the OIDC switch; no action on old runs |
| `npm error code E404` or `ENEEDAUTH` in a run of the current workflow | npm attempted the OIDC exchange, swallowed its failure at verbose log level, and found no other credential | Read `NPM_OIDC_VERDICT` as above |
| `NPM_OIDC_VERDICT=trusted-publisher-missing-or-mismatched` | The exchange was rejected (401/403/404); most likely no trusted-publisher entry matches repository, workflow and environment | `jobs.publish` (`@soleur/opencode`) -> `## The owner step`; `jobs.publish-dsh` (`@soleur/dsh`) -> `## @soleur/dsh Trusted-Publisher Bootstrap (Post-1.0, OP-1)` |
| `NPM_OIDC_VERDICT=exchange-ok` | The exchange works; the failure is elsewhere (version conflict, provenance, registry) | Read the npm error above the diagnose step |
| `NPM_OIDC_VERDICT=id-token-missing` | The job has no `id-token: write` | Restore `jobs.publish.permissions.id-token: write` or `jobs.publish-dsh.permissions.id-token: write` (also pinned by `npm-publish-oidc.test.sh`) |
| `NPM_OIDC_VERDICT=id-token-fetch-failed` | The runner could not mint the Actions id-token, or the response had an unusable shape | Re-run; if it persists, check GitHub status |
| `NPM_OIDC_VERDICT=registry-error` | 429/5xx/timeout from the registry, or the diagnostic could not run (no `jq`, or unlisted package arg); `curl_rc=` says which curl failure | Re-run |
| `NPM_OIDC_VERDICT=not-exercised` | A green run that exited early because the version is already on npm; OIDC was **not** tested | Not proof; use the first-green-run checklist |
| `DSH_NPM_PUBLISH_GATE=hold-pre-1.0` | `jobs.gate-dsh` observed `@deepseek-ai/dsh` `dist-tags.latest` `< 1.0.0` or prerelease (`ready=false`, exit 0) | Expected pre-1.0 holding state; `jobs.publish-dsh` is skipped cleanly |
| `DSH_NPM_PUBLISH_GATE=ready` | `jobs.gate-dsh` observed stable `@deepseek-ai/dsh >= 1.0.0` (`ready=true`, exit 0) | Unlocks `jobs.publish-dsh`; see `@soleur/dsh` bootstrap below |
| `DSH_NPM_PUBLISH_GATE=error` | `jobs.gate-dsh` failed closed after 3 retries (HTTP 5xx/429/timeout/redirect/parse error) | Re-run `npm-publish.yml`; sibling `jobs.publish` (`@soleur/opencode`) is unaffected |
| `DSH_MARKET_INDEX=skipped-unpublished` | `deploy-docs.yml` saw HTTP 404 for `@soleur/dsh` on npm (pre-1.0) | Expected pre-1.0 state; zero `_site/dsh/` files written |
| `DSH_MARKET_INDEX=skipped-no-eligible-versions` | `deploy-docs.yml` saw only prerelease/bootstrap versions (e.g. `0.0.0-bootstrap`) | Expected during `OP-1` Branch B bootstrap; zero `_site/dsh/` files written |
| `DSH_MARKET_INDEX=written versions=<N>` | `deploy-docs.yml` wrote validated Format 1 `_site/dsh/index.json` | Expected post-1.0 state once stable `@soleur/dsh` versions exist on npm |
| `DSH_MARKET_INDEX=error reason=<...>` | `deploy-docs.yml` failed closed after 3 retries on non-200/404 or schema error | Re-run `deploy-docs.yml`; previous live Cloudflare Pages deployment stays active |

A bad bearer also yields 401, so the verdict is worded "most likely". The values the
entry must carry are printed in the run (`repository=`, `workflow=`, `environment=`) and are:

- repository: `jikig-ai/soleur`
- workflow: `npm-publish.yml`
- environment: none (the job sets no `environment:`; a job `environment:` changes the OIDC claims)

The diagnostic replays the exchange against the registry's `/-/npm/v1/oidc/token/exchange/package/`
endpoint, which is an npm CLI internal (npm 11.x). If a future npm moves it, a 404 with an empty
body (`body_bytes=0`) can look like a missing entry; check `npm trust list` before acting.

## For an autonomous session

On `trusted-publisher-missing-or-mismatched` in **`jobs.publish` (`@soleur/opencode`)**: note that `#11633` closed when `ADR-310` flipped to `accepted` (`#11763`); file or update a current `domain/engineering` incident issue with the verdict, run id, and `fix=` line, then stop. Do **not** comment `@soleur/dsh` (`jobs.publish-dsh`) failures onto closed `#11633` — report `@soleur/dsh` OIDC readiness under the post-1.0 bootstrap checklist below instead. Do not re-dispatch the workflow in a loop, do not read `NPM_TOKEN` or `NPM_RECOVERY_CODES`, and do not try to create the entry: that needs the owner's explicit authorization (decision rows T-OP1 / OP-1) and an interactive login with 2FA.

## The owner step

Creating the entry widens who can publish a public package, and `npm trust` needs npm >= 11.15.0
and an interactive login with 2FA on an account that maintains `@soleur/opencode`; granular
tokens with the bypass-2FA option are rejected by `npm trust`. Run once, as the maintainer:

```bash
npm trust github @soleur/opencode --file npm-publish.yml --repo jikig-ai/soleur --allow-publish
```

Verify it took (owner-only, needs the same login):

```bash
npm trust list @soleur/opencode
```

Trust scope, stated so it is a decision rather than a surprise: the entry carries no environment
(ADR-310 and the `no-environment` guard), so ANY run of `npm-publish.yml` in this repository can
mint a publish credential, and the workflow's own `if:` lives in that same file. The mitigation
today is who can push to this repository and to its branches. A protected GitHub `environment:`
with required reviewers (and `--environment <name>` on the command above) would narrow it; that
changes the OIDC claims and the guard, so it is an ADR-310 change, not a runbook edit.

## First-green-run checklist

1. `npm trust list @soleur/opencode` shows the entry above (owner). An agent cannot run it; the
   agent-side proof is steps 2 and 3.
2. Nothing retriggers the leg by itself after the entry is created: run
   `gh workflow run npm-publish.yml --ref main` and watch the run.
3. The run is green, or its verdict is `exchange-ok`, and `npm view @soleur/opencode
   dist-tags.latest` equals the newest `v*` tag:
   `git tag --list 'v[0-9]*.[0-9]*.[0-9]*' --sort=-version:refname | sed -n '1p'`.
4. Only the highest `v*` tag is published; versions released while the leg was red are
   not backfilled (ADR-310).
5. A green run that printed `NPM_OIDC_VERDICT=not-exercised` proves nothing about OIDC;
   only a run that actually published does.
6. The first live run is also the first real-curl run of the diagnostic (its tests use a stub): the
   exchange is an empty-body POST, and if a registry front end ever answers 411 it will read as
   `registry-error`, not as a trust verdict.

Completed for `@soleur/opencode` in `#11763` (`ADR-310` flipped from `adopting` to `accepted`).

## `@soleur/dsh` Trusted-Publisher Bootstrap (Post-1.0, OP-1)

`jobs.gate-dsh` holds `jobs.publish-dsh` skipped (exit 0, `DSH_NPM_PUBLISH_GATE=hold-pre-1.0`) while upstream `@deepseek-ai/dsh` remains `< 1.0.0` or prerelease. When `@deepseek-ai/dsh@1.0.0` lands, `jobs.gate-dsh` flips to `ready=true`, and `jobs.publish-dsh` fails loudly with `NPM_OIDC_VERDICT=trusted-publisher-missing-or-mismatched` until the maintainer completes the graduation checklist and binds OIDC trust (`OP-1`).

**Expected post-1.0 holding window:** Between upstream `1.0.0` (the 1st stable release) and `ADR-357` Criterion #2 (`>= 2` consecutive stable releases passing canary), `jobs.publish-dsh` is intentionally red on main while sibling `jobs.publish` (`@soleur/opencode`) stays green and `Version Bump and Release` continues driving `deploy-docs.yml`.

### ADR-357 Criteria #2–#4 Pre-Flight Graduation Checklist

Complete all four checks before binding OIDC trust for `@soleur/dsh`:

1. Confirm `npm view @deepseek-ai/dsh dist-tags.latest` is stable `>= 1.0.0` (`ADR-357` Criterion #1).
2. Run `plugins/soleur/scripts/dsh-live-canary.sh` **and** a local non-egressing smoke check of the staged `packages/dsh-plugin/dist/` bundle (`node plugins/soleur/scripts/sync-dsh-package.ts && node packages/dsh-plugin/dist/scripts/dsh-check.ts && ( tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT; DSH_HOME="$tmp" env -u DEEPSEEK_API_KEY -u OPENAI_API_KEY -u ANTHROPIC_API_KEY dsh headless --patch ./packages/dsh-plugin/dist/cordis.patch.yml "noop" >/dev/null ) && node plugins/soleur/scripts/sync-dsh-package.ts --clean`) against at least two consecutive stable upstream `@deepseek-ai/dsh` releases with zero `dsh/cordis-host.ts` breaks (`ADR-357` Criterion #2).
3. Confirm upstream `@deepseek-ai/dsh` provides a documented non-private session-log opt-out or defaults session-log upload OFF (`ADR-357` Criterion #3).
4. Record explicit operator + CPO sign-off to lift the `#13980` off-ICP distribution hold (`ADR-357` Criterion #4).

### Maintainer OIDC Binding & Two-Branch First-Publish Sequence

Requires npm `>= 11.15.0` and an interactive login with 2FA on an account that maintains the `@soleur` scope (granular bypass-2FA tokens are rejected by `npm trust`).

1. **Branch A (direct trust bind — try first):**

   ```bash
   npm trust github @soleur/dsh --file npm-publish.yml --repo jikig-ai/soleur --allow-publish
   npm trust list @soleur/dsh
   ```

   Immediately dispatch `gh workflow run npm-publish.yml --ref main` (within npm's 2-day initial trust window) and verify `jobs.publish-dsh` succeeds.
2. **Branch B (ONLY IF `npm trust github` rejects with package-not-found on an unpublished name):**
   Never manually publish the current `vX.Y.Z` tag from a workstation (doing so would make `jobs.publish-dsh` exit early with `NPM_OIDC_VERDICT=not-exercised` without proving OIDC). Seed a throwaway `0.0.0-bootstrap` version instead:

   ```bash
   node plugins/soleur/scripts/sync-dsh-package.ts
   (cd packages/dsh-plugin/dist && npm version --no-git-tag-version -- 0.0.0-bootstrap && npm publish --access public --tag bootstrap --ignore-scripts)
   npm trust github @soleur/dsh --file npm-publish.yml --repo jikig-ai/soleur --allow-publish
   npm trust list @soleur/dsh
   gh workflow run npm-publish.yml --ref main
   # Once jobs.publish-dsh publishes the real vX.Y.Z version and deploy-docs.yml finishes:
   npm deprecate @soleur/dsh@0.0.0-bootstrap "Bootstrap placeholder; install latest stable version"
   node plugins/soleur/scripts/sync-dsh-package.ts --clean
   ```

3. **Post-publish verification:**
   - `npm view @soleur/dsh dist-tags.latest` matches the newest `v*` tag.
   - `curl -fsSI https://soleur.ai/dsh/index.json` returns HTTP `200` with zero redirects (`DSH_MARKET_INDEX=written` in `deploy-docs.yml`).

## Residual risk

The diagnose step replays the exchange. If the entry exists, the registry answers 2xx and
has by then minted a short-lived publish credential. The script writes that response to a
temp file it never reads or prints and removes on exit (a SIGKILL would leave it on the
ephemeral runner). The id-token itself is masked before first use, both bearers travel only on
curl's stdin config channel (never on a command line), and a registry message that echoes a
bearer back is dropped rather than printed.

## References

- ADR-310 (OIDC trusted publishing), tracking issue #11633.
- `.github/scripts/npm-oidc-diagnose.sh`, `plugins/soleur/test/npm-publish-oidc.test.sh`.
