# Tasks: fix-census-g1e-secrets-star-filter (`#13832`)

**Plan:** `knowledge-base/project/plans/2026-12-11-fix-census-g1e-secrets-star-filter-plan.md`
**Branch:** `feat-one-shot-13832-g1e-secrets-star`
**Issue:** `#13832` (Ref `#13788`, `#13199`, `#13790`, epic `#13201`)

## Phase 1: Tier-B Census (`tests/scripts/test-infra-privileged-tier-census.sh`)

- [x] 1.1 **RED reproduction:** Verify against unmodified `ipt.py` that `ALL: ${{ join(secrets.*, ' ') }}` and `ALL: ${{ toJSON(secrets.*) }}` in `tierb-mapping.yml` step `env:` currently leave `G1e:` GREEN.
- [x] 1.2 **Hoist `_G8StrLoader` / `raw_doc`:** Move `_G8StrLoader`, `_g8_raw`, and `raw_doc(rel, text)` from above `raw_steps` to immediately after the `docs, parse_err` loading loop (above `G1e`).
  - [x] 1.2.1 Update `raw_doc(rel, text)` so any `yaml.load` exception appends `rel` to `parse_err` (deduped) instead of silently swallowing it.
  - [x] 1.2.2 Update `raw_doc`'s docstring to note it is shared by `G1e`, `raw_steps`, `G8e`, and `G8h`.
- [x] 1.3 **Implement expression-scoped non-static `secrets` allowlist for `G1e`:**
  - [x] 1.3.1 Replace `DYNAMIC` with `re.compile(r"(?<![A-Za-z0-9_.-])secrets(?![A-Za-z0-9_-])(?! *\. *[A-Za-z_][A-Za-z0-9_]*)", re.I)` (ASCII spaces only in lookahead to close the `jdump` `\n`/`\t` cross-guard bypass).
  - [x] 1.3.2 Add `extract_gha_exprs(s)` (tracking GHA `'...'` with `''` escapes only — never `\` escapes — and failing closed to end-of-string on unterminated `${{`) and `has_dynamic_secrets(node, key=None)` (walking both string dict keys and values, with `isinstance(k, str)` / `isinstance(key, str)` / `isinstance(node, str)` guards and `key.lower() == "if"` short-circuit).
  - [x] 1.3.3 Update `G1e` check to scan `raw_doc(rel, text)` via `has_dynamic_secrets`, require `len(docs) >= 1 and not parse_err and not dyn`, format detail with distinct labeled tags (`unparsed=...`, `dynamic=...`, `0 files scanned`, checking `parse_err` before `not docs`), and update the `G1e:` check description (keeping `CENSUS_ROWS=61`).
- [x] 1.4 **Update `G8e` and `G8h` claim texts (no line numbers in comments):**
  - [x] 1.4.1 Update `G8e` comment to cite `secrets.*` and standalone non-static `secrets` expressions as the `G1e` limb.
  - [x] 1.4.2 Update `G8h` comment to remove the stale "and the broad R2 copies" claim (noting R2-O4/#13623 deletion) and narrow `Any other site reds` to named reference sites (`dynamic/non-static secrets access is the G1e limb`).
  - [x] 1.4.3 Update `G8h:` check text to `G8h: named secrets.%s references are bound only as ... (dynamic access: G1e) [%s]`.
- [x] 1.5 **Hoist `g8_cause()`:** Move `g8_cause()` up to the shared helper section right after `H7b` (before the top-level `{` mutation block) so `g1-5b..m` can invoke it.
- [x] 1.6 **Add `G1e` mutation & control battery (`g1-5b`..`g1-5m`, 11 landings, 34 assertions) right after `g1-5-tojson-secrets`:**
  - [x] 1.6.1 `g1-5b-join-secrets-star`: `mutate` `tierb-mapping.yml` (`/^          DOPPLER_TOKEN:/a\`, diff=1) adding `ALL: ${{ join(secrets.*, ' ') }}` in step `env:` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/tierb-mapping.yml']"`.
  - [x] 1.6.2 `g1-5c-tojson-secrets-star`: `mutate` `tierb-mapping.yml` (`/^          DOPPLER_TOKEN:/a\`, diff=1) adding `ALL: ${{ toJSON(secrets.*) }}` in step `env:` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/tierb-mapping.yml']"`.
  - [x] 1.6.3 `g1-5d-secrets-star-spaced-upper`: `cat > ... <<'EOF'` + `fixture_written` `zz-g1e-star-spaced.yml` with `ALL: ${{ join( SECRETS . * , ' ' ) }}` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/zz-g1e-star-spaced.yml']"`.
  - [x] 1.6.4 `g1-5e-wrapped-tojson-secrets`: `mutate` `tierb-mapping.yml` (`/^          DOPPLER_TOKEN:/a\`, diff=1) adding `ALL: ${{ toJSON((secrets)) }}` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/tierb-mapping.yml']"`.
  - [x] 1.6.5 `g1-5f-braces-in-quoted-string`: `mutate` `tierb-mapping.yml` (`/^          DOPPLER_TOKEN:/a\`, diff=1) adding `ALL: ${{ format('{0} }} {1}', 'a', join(secrets.*, ' ')) }}` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/tierb-mapping.yml']"`.
  - [x] 1.6.6 `g1-5g-unterminated-expr`: `mutate` `tierb-mapping.yml` (`/^          DOPPLER_TOKEN:/a\`, diff=1) adding `ALL: ${{ join(secrets.*, ' ')` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/tierb-mapping.yml']"`.
  - [x] 1.6.7 `g1-5h-bare-if-secrets-star`: `cat > ... <<'EOF'` + `fixture_written` `zz-g1e-if.yml` with `IF: secrets.* != ''` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/zz-g1e-if.yml']"`.
  - [x] 1.6.8 `g1-5i-yaml-key-secrets-star`: `cat > ... <<'EOF'` + `fixture_written` `zz-g1e-key.yml` with mapping key `"${{ join(secrets.*, '_') }}": x` → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/zz-g1e-key.yml']"`.
  - [x] 1.6.9 `g1-5j-empty-scan`: `mutant_red g1-5j-empty-scan wf_row "$T/empty-gh.tsv" "G1e:"` + `g8_cause` `"0 files scanned"` (reuses `$T/empty-gh.tsv`; no `MUTANTS_RUN` bump).
  - [x] 1.6.10 `g1-5k-prose-secrets-star-must-pass`: `mutate` `tierb-mapping.yml` (`$a\          # unlike secrets.*\n          echo "secrets.* not exposed"`, 10-space indent inside `run: |`, diff=2) → assert `G1e:` stays `ok` via file-direct `awk` (zero pipes into `grep -q`).
  - [x] 1.6.11 `g1-5l-unparseable-yaml`: `cat > ... <<'EOF'` + `fixture_written` `zz-g1e-bad.yml` (`jobs: [`) → `mutant_red` `G1e:` + `g8_cause` `"unparsed=['workflows/zz-g1e-bad.yml']"`.
  - [x] 1.6.12 `g1-5m-multiline-newline-dot`: `cat > ... <<'EOF'` + `fixture_written` `zz-g1e-nl.yml` (multiline `${{ secrets\n.\nDOPPLER_TOKEN_WRITE }}`) → `mutant_red` `G1e:` + `g8_cause` `"dynamic=['workflows/zz-g1e-nl.yml']"`.
- [x] 1.7 **Update floors:** Raise `MUTANT_FLOOR=280` (`269 + 11`) and `FLOOR=697` (`663 + 34`) with accurate delta comments matching `git diff`.

## Phase 2: Sibling Git-Data Root-Token Census (`tests/scripts/test-git-data-root-token-census.sh`)

- [x] 2.1 Add `_G3StrLoader(yaml.SafeLoader)` (bool resolver dropped), ASCII-space-lookahead `DYNAMIC`, `extract_gha_exprs(s)`, and `has_dynamic_secrets(node, key=None)` to `g3.py`.
- [x] 2.2 Parse `.yml`/`.yaml` with `yaml.load(text, Loader=_G3StrLoader)`, scan YAML docs via `has_dynamic_secrets(doc)`, scan non-YAML files via `extract_gha_exprs(text)`, require `len(files) >= 1 and not parse_err and not dynamic` on `G3g` with labeled detail (`unparsed=...`, `dynamic=...`, `0 files scanned`), and update header + `G3g:` description.
- [x] 2.3 Add harness rows `H3d` (prose `secrets.*` inside `run: |` stays `ok` on `G3g:`) and `H3e` (same-line `grep -qP '^FAIL\tG3g:.*0 files scanned' "$T/g3e.tsv"`).
- [x] 2.4 Add 5 RED mutants (`cat > ... <<'EOF'` + `fixture_written`): `g3-dynamic-join-secrets-star`, `g3-dynamic-tojson-secrets-star`, `g3-dynamic-bare-if-secrets-star`, `g3-dynamic-unparseable-yaml` (with `unparsed=` cause check), and `g3-dynamic-newline-dot`.
- [x] 2.5 Update `MUTANT_FLOOR=14` (`9 + 5`) and `FLOOR=42` (`29 + 13`) with accurate delta comments.

## Phase 3: Claim Comment (`scripts/lib/doppler-read.sh`)

- [x] 3.1 Update only the `run)` arm comment in `scripts/lib/doppler-read.sh` to cite `G8h + G1e` and G8h's reviewed non-loader shapes (`mint broad shape, local workflow_call pass-through, presence boolean`).
- [x] 3.2 Verify `git diff -- scripts/lib/doppler-read.sh` modifies `#` comment lines only (zero executable lines touched; preserves CTO T4 ruling).

## Phase 4: Verification

- [x] 4.1 Run `bash tests/scripts/test-infra-privileged-tier-census.sh` (expect exit 0, 697 passed, 0 failed).
- [x] 4.2 Run `bash tests/scripts/test-git-data-root-token-census.sh` (expect exit 0, 42 passed, 0 failed).
- [x] 4.3 Run `bash scripts/lib/doppler-read.test.sh` (expect exit 0).
- [x] 4.4 Run `bash scripts/guard-vacuity-floor.test.sh` (expect exit 0).
- [x] 4.5 Run `bash plugins/soleur/test/fixture-relative-assert.test.sh` (expect exit 0).
- [x] 4.6 Run `bash .claude/hooks/grep-q-pipe-guard.test.sh` (expect exit 0).
- [x] 4.7 Run `bash scripts/test-all.sh --affected` (operator directive `rely on CI` recorded in `session-state.md`; 172/244 suites ran locally with 0 `#13832` failures before stopping to let CI run the full battery).
