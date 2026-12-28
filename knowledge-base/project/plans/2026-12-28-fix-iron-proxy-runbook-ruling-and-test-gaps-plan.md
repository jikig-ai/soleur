---
title: "fix: iron-proxy runbook asks for the CLO ruling after a deleted package, plus the small review gaps"
type: fix
date: 2026-12-28
slug: fix-iron-proxy-runbook-ruling-and-test-gaps
branch: feat-one-shot-14828-iron-proxy-followups
issue: 14828
closes: 14828
lane: cross-domain
priority: p2
domain: engineering
brand_survival_threshold: none
---

# fix: iron-proxy runbook asks for the CLO ruling after a deleted package, plus the small review gaps

## Overview

The review of #14790 left ten small follow-ups in #14828. The iron-proxy rebuild runbook can lead a reader past the legal
ruling after a package was deleted for being public (items 1 and 2, required). Two test guards miss spellings of the defect they
are meant to catch (3, 10), one test passes our raw environment (5), one build output keeps a number where the watcher prints
`error` (4), and three texts no longer describe the code (7, 8, 9). Item 6 is about a commit message and changes nothing.

Every edit below was applied to a scratch clone of this branch, and every mutation was run there. The numbers are measured.

Spec lacks valid `lane:` (there is no spec file), so it defaulted to cross-domain (fail-closed).

## Research Insights

**Premise validation (2026-12-28).** #14828, #14436, #11637 and #13946 are open; #14790 is merged. The only open pull request that
names #14828 is this branch's own draft, #14859. All nine code or text claims of items 1 to 5 and 7 to 10 hold on this branch.

**Baselines on this branch.** `iron-proxy-image-pin.test.ts` 520 passed (72 s); `scheduled-egress-injector-watch.test.sh` 700 passed,
equal to its floor `MIN_TESTS=700` (52 s); `battery-tag-authorship.test.sh` 15 passed (15 s);
`battery-tag-authorship-mutations.test.sh` 20 passed (about 3 minutes).

**Item 7, measured on the guard's own `_suppresses` function.** "Site" means that the ledger entry is still needed; "hidden" means that
it would be an orphan and must be dropped in that row.

| Command | R4b | R15 | R14b (shell form) |
|---|---|---|---|
| `--no-tags` with a positive tag request (our build) | hidden | site | hidden |
| neither | site | hidden | hidden |
| a positive tag request without `--no-tags` | site | site | hidden |
| `--no-tags` alone | needs no entry | needs no entry | needs no entry |

So such an entry needs one or two more places, not always two. The new sentence says that. The array form keeps its own pattern
(`ARRAY_RE`), which R14b does not change, so the sentence is limited to shell form.

**Property list.** (a) No reader of the runbook can reach a write to GHCR after a deletion for being public, or for an unknown reason,
without meeting the CLO ruling. (b) A second image destination in the release turns a test red in any YAML spelling. (c) The build
script gives its own git no `GIT_*` variable of the caller. (d) The build's scan never prints a binary/userland split that it cannot
know. (e) Comments and ADR-207 say what the code does.

**Cut list.** No new test file, helper, workflow or lint: each property is served by extending a check that exists.

**Learnings applied.** Prefer the parsed file over its text for a guard (`2026-12-21-a-guard-over-terraform-text-lost-three-rounds-to-spellings-the-parser-already-resolved.md`);
exclude by prefix and never by a list of names (`plugins/soleur/test/lib/git-clean-env.ts`).

**Not run.** External research and the community and functional-overlap searches: every edit is to our own runbook, tests and comments.

## Changes

| # | File | Edit | Mutation that must turn red |
|---|---|---|---|
| 1 | `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md` | CLO wording in section 3 (before "Ask the owner") and in case 1 (three changes) | text; checked by AC1 |
| 2 | same file, "A lost copy of the pin" | CLO wording in the opening of step 4 and in step 5 | text; checked by AC1 |
| 3 | `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` | `releaseCopyProblems` refuses `with.outputs` on any step; callers' `docker_image` is read from the parsed `jobs.*.with` | 3a an unquoted second `docker_image:` in `web-platform-release.yml`; 3b `outputs: type=registry,...` on "Build and push Docker image" in `reusable-release.yml` |
| 4 | `scripts/iron-proxy-build.sh`, `plugins/soleur/test/scheduled-egress-injector-watch.test.sh` | both gating fields become `error` when the problem list has `unclassified_rows`; the `unclassified` row pins the whole ending, a `placement` row is new, `MIN_TESTS` 700 to 703 | 4a remove the new line; 4b turn only a 0 into `error`; 4c do it for every problem |
| 5 | `iron-proxy-image-pin.test.ts`, "Engine refuses xtrace" | `childEnv()` and `{ ...childEnv(), SHELLOPTS: "xtrace" }` | no result changes, so none tests the edit itself. The test must still red when the engine's `exit 78` is removed |
| 6 | none | the wording of a commit message on `main`; nothing to change. The pull request body says so | none |
| 7 | `knowledge-base/engineering/architecture/decisions/ADR-207-repo-write-boundary-harm-partition.md`, section 5 | the sentence moves after the fail-closed sentence and names R14b, R4b and R15 correctly | text; the table above is the evidence |
| 8 | `scripts/battery-tag-authorship.test.sh`, comment above the ledger entry | "no suite runs this line" becomes the issue's two sentences | comment |
| 9 | `scripts/battery-tag-authorship-mutations.test.sh`, comment above R4a/R4b | past tense, and it names `scripts/iron-proxy-build.sh` | comment |
| 10 | `iron-proxy-image-pin.test.ts`, "the build script's own git never works in the caller's repository" | the stub prints every `GIT_*` name left except the three the script exports; the test also presets `GIT_COMMON_DIR` and the made-up `GIT_PLANTED` | 10a the unset loop becomes a list of the three names; 10b a list of four with `GIT_COMMON_DIR`; 10c no unset |

Measured: 3a, 3b and 10a leave the **old** tests green and turn the **new** ones red. 4a, 4b, 4c, 5, 10b and 10c turn the new ones red.

### Exact edits

This patch applies cleanly to this branch (`git apply --check`). Save it from the plan or make the same edits by hand.

````diff
diff --git c/apps/web-platform/test/infra/iron-proxy-image-pin.test.ts w/apps/web-platform/test/infra/iron-proxy-image-pin.test.ts
index 1503bf5e06..5e058068dc 100644
--- c/apps/web-platform/test/infra/iron-proxy-image-pin.test.ts
+++ w/apps/web-platform/test/infra/iron-proxy-image-pin.test.ts
@@ -1551,4 +1551,4 @@ describe("Engine refuses xtrace before any statement that could touch a credenti
     const variants: [string, string[], NodeJS.ProcessEnv][] = [
-      ["bash -x", ["-x", ENGINE, "--mode", "print-pin"], process.env],
-      ["SHELLOPTS=xtrace", [ENGINE, "--mode", "print-pin"], { ...process.env, SHELLOPTS: "xtrace" }],
+      ["bash -x", ["-x", ENGINE, "--mode", "print-pin"], childEnv()],
+      ["SHELLOPTS=xtrace", [ENGINE, "--mode", "print-pin"], { ...childEnv(), SHELLOPTS: "xtrace" }],
     ];
@@ -3295,3 +3295,4 @@ describe("Guard B1 — a recipe is complete and names what it builds (#14436)",
   // A git hook exports GIT_DIR, and it beats `git -C`: the build's fetch would write upstream's tag into that repository. The stub
-  // git stops the script at its first `git init` and says which repository variables were still set there.
+  // git stops the script at its first `git init` and names every GIT_* variable still set there, except the three the script exports
+  // itself. GIT_PLANTED is no real git variable, so a script that unsets a list of names cannot pass.
   it("the build script's own git never works in the caller's repository", () => {
@@ -3306,3 +3307,3 @@ describe("Guard B1 — a recipe is complete and names what it builds (#14436)",
         path.join(bin, "git"),
-        `#!/usr/bin/env bash\n[[ "$1" == init ]] || exec "${realGit}" "$@"\necho "INIT dir=\${GIT_DIR-unset} work=\${GIT_WORK_TREE-unset} index=\${GIT_INDEX_FILE-unset}" >&2\nexit 1\n`,
+        `#!/usr/bin/env bash\n[[ "$1" == init ]] || exec "${realGit}" "$@"\necho "INIT left=\$(compgen -e | grep '^GIT_' | grep -vxE 'GIT_(CONFIG_GLOBAL|CONFIG_SYSTEM|TERMINAL_PROMPT)' | tr '\\n' ' ')" >&2\nexit 1\n`,
       );
@@ -3313,5 +3314,5 @@ describe("Guard B1 — a recipe is complete and names what it builds (#14436)",
         timeout: 15_000,
-        env: cleanEnv({ PATH: `${bin}:${process.env.PATH}`, GIT_DIR: caller, GIT_WORK_TREE: caller, GIT_INDEX_FILE: path.join(caller, "index") }),
+        env: cleanEnv({ PATH: `${bin}:${process.env.PATH}`, GIT_DIR: caller, GIT_WORK_TREE: caller, GIT_INDEX_FILE: path.join(caller, "index"), GIT_COMMON_DIR: caller, GIT_PLANTED: "x" }),
       });
-      expect(r.stderr).toMatch(/^INIT dir=unset work=unset index=unset$/m);
+      expect(r.stderr).toMatch(/^INIT left=$/m);
       expect(r.stderr).toMatch(/stage=source git init failed/);
@@ -3652,2 +3653,3 @@ function releaseCopyProblems(text: string): string[] {
     ...tags.filter((l) => !RELEASE_TAGS.includes(l)).map((l) => `${l}: not a reviewed tag`),
+    ...steps.filter((s) => s.with?.outputs !== undefined).map((s) => `${s.name}: sets its own outputs, a second destination`),
     ...named.filter((n) => !RELEASE_FETCH_STEPS.includes(n)).map((n) => `${n}: names the fetched binary`),
@@ -3736,4 +3738,13 @@ describe("Guard B3 — no public copy of the injector, and no other job that can
     expect(release({ name: "x", with: { tags: `${RELEASE_TAGS[1]}\nghcr.io/jikig-ai/other:v1` } })).toEqual(["ghcr.io/jikig-ai/other:v1: not a reviewed tag"]);
-    const callers = files.flatMap((f) => [...f.text.matchAll(/^ +docker_image: "(.*)"$/gm)].map((m) => `${f.path} ${m[1]}`));
-    expect(callers).toEqual(["web-platform-release.yml ghcr.io/jikig-ai/soleur-web-platform"]);
+    const build = withEdit("reusable-release.yml", (w) => void (w.jobs.release.steps!.find((s) => s.name === RELEASE_FETCH_STEPS[1])!.with!.outputs = "type=registry,name=ghcr.io/jikig-ai/other:v1"));
+    expect(releaseCopyProblems(build.find((f) => f.path === "reusable-release.yml")!.text)).toEqual([`${RELEASE_FETCH_STEPS[1]}: sets its own outputs, a second destination`]);
+    // Read from the parsed file, so every YAML spelling of the value counts.
+    const images = (all: typeof files) =>
+      all.flatMap((f) => Object.values((parseYaml(f.text) as Workflow | null)?.jobs ?? {}).flatMap((j) => { const v = (j as { with?: Record<string, unknown> }).with?.docker_image; return v === undefined ? [] : [`${f.path} ${v}`]; }));
+    const reviewed = ["web-platform-release.yml ghcr.io/jikig-ai/soleur-web-platform"];
+    expect(images(files)).toEqual(reviewed);
+    for (const v of ["ghcr.io/jikig-ai/other", "'ghcr.io/jikig-ai/other'", '"ghcr.io/jikig-ai/other" # x']) {
+      const text = `jobs:\n  a:\n    uses: ./.github/workflows/reusable-release.yml\n    with:\n      docker_image: ${v}\n`;
+      expect(images([...files, { path: "other.yml", text }]), v).toEqual([...reviewed, "other.yml ghcr.io/jikig-ai/other"]);
+    }
     expect(release({ name: RELEASE_FETCH_STEPS[1], run: 'cp -R "$RUNNER_TEMP/egress-injector" .' })).toEqual([`${RELEASE_FETCH_STEPS[1]}: not found exactly once`]);
diff --git c/knowledge-base/engineering/architecture/decisions/ADR-207-repo-write-boundary-harm-partition.md w/knowledge-base/engineering/architecture/decisions/ADR-207-repo-write-boundary-harm-partition.md
index d654501f3e..90fd63ff6f 100644
--- c/knowledge-base/engineering/architecture/decisions/ADR-207-repo-write-boundary-harm-partition.md
+++ w/knowledge-base/engineering/architecture/decisions/ADR-207-repo-write-boundary-harm-partition.md
@@ -246,4 +246,7 @@ Raising it is an edit to this ADR AND to the two `LEDGER_CEILING=<n>` sed patter
 `scripts/battery-tag-authorship-mutations.test.sh` (rows R7/R8), which would otherwise stop
-matching. An entry for a `fetch` or `pull` must also be dropped by rows R4b and R14b, where it would be an orphan (#14436). That second half is fail-CLOSED — a mutation that does not land is scored as a failed
+matching. That second half is fail-CLOSED — a mutation that does not land is scored as a failed
 row, never as a pass — but it is a four-place edit and calling it a one-place edit understates it.
+An entry for a `fetch` or `pull` in shell form must also be dropped in the mutation rows that hide its site, where it would be an
+orphan (#14436): always in R14b, in R4b when the command carries both `--no-tags` and a positive tag request, and in R15 when it
+carries neither. That is one or two more places.
 The point stands: a ceiling raised locally to make a run green is not a ceiling. A ceiling paired with the bijection can be loose; without the bijection
diff --git c/knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md w/knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md
index 3562e96ab9..0fe4a290fd 100644
--- c/knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md
+++ w/knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md
@@ -179,2 +179,5 @@ gh api --paginate "$E/deployment-branch-policies" --jq '[.branch_policies[].name
 
+If the GHCR package was deleted because it was public, or nobody knows why it was deleted, a CLO ruling (L6 (b), R-L8) comes before the
+go. Until then nothing is written to GHCR, by a run, a re-run or by hand.
+
 Ask the owner with a plain summary: what is published, what can go wrong, how to undo it, the digest, and the link to the green
@@ -254,5 +257,5 @@ Run `mode=verify` for the pin, or `mode=verify-candidate`, and read the lines of
 1. **A candidate that was never published:** only for `mode=verify-candidate`, and only if no `mode=mirror` run of that candidate was green and
-   no line says `identity_mismatch`, `not_verified` or another digest. Nothing is lost. If a line says `visibility is 'public'`, see the last
+   no line says `identity_mismatch`, `not_verified` or another digest and no line says `reads absent` (that is case 4). Nothing of this candidate is lost; this says nothing about the pin. If a line says `visibility is 'public'`, see the last
    section. Otherwise finish section 3; if `publish-ghcr` was green and GHCR reads `reason=absent`, a re-run cannot push the image
-   again: dispatch a new `mode=mirror` run, with a new go.
+   again: dispatch a new `mode=mirror` run, with a new go, after the deletion check at the start of section 3.
 2. **Possible tamper:** `reason=identity_mismatch` or `reason=not_verified` at either registry, another digest at a tag
@@ -301,4 +304,4 @@ GHCR, releases stop at `SOLEUR_IRON_PROXY_FETCH_FAILED stage=pull`; the running
    package gets.
-4. **Not restorable, or deleted because it was public:** copy it back from zot, on the owner's go. If it was public, the
-   CLO ruling of the last section comes first. Open the bridge on port 15000 as in
+4. **Not restorable, or deleted because it was public or for a reason nobody knows:** copy it back from zot, on the owner's go. If it was
+   public, or nobody knows why it was deleted, the CLO ruling of the last section comes first. Open the bridge on port 15000 as in
    [zot-registry-revert.md](zot-registry-revert.md), with a GHCR login that may write the package
@@ -318,3 +321,3 @@ GHCR, releases stop at `SOLEUR_IRON_PROXY_FETCH_FAILED stage=pull`; the running
    settings, "Manage Actions access", role Write). Without that, releases and `mode=verify` cannot read it.
-5. **Gone from both, and step 3 does not apply or fails:** publish the next `-soleur.N` and move the pin. If the package was public, the CLO ruling of the last section comes first. Rebuilding the same recipe gives the same digest, but its
+5. **Gone from both, and step 3 does not apply or fails:** publish the next `-soleur.N` and move the pin. If the package was public, or nobody knows why it was deleted, the CLO ruling of the last section comes first. Rebuilding the same recipe gives the same digest, but its
    tag may not be reused.
diff --git c/plugins/soleur/test/scheduled-egress-injector-watch.test.sh w/plugins/soleur/test/scheduled-egress-injector-watch.test.sh
index 8b87a90f97..faadf4ea89 100755
--- c/plugins/soleur/test/scheduled-egress-injector-watch.test.sh
+++ w/plugins/soleur/test/scheduled-egress-injector-watch.test.sh
@@ -1179,3 +1179,5 @@ build_scan_case gating 1 "${SCAN_FAIL}gating total=5 critical=2 high=3 medium=0
 build_scan_case deb 1 "${SCAN_FAIL}gating total=1 .* gating_binary=0 gating_userland=1 .*" grype.json "$(cat "${PLANTED}/scan-deb.json")"
-build_scan_case unclassified 1 "${SCAN_FAIL}unclassified_rows total=1 .*" grype.json "$(cat "${PLANTED}/scan-unclassified.json")"
+build_scan_case unclassified 1 "${SCAN_FAIL}unclassified_rows total=1 .* unclassified=1 gating_binary=error gating_userland=error go_modules=1 system_packages=1" grype.json "$(cat "${PLANTED}/scan-unclassified.json")"
+# A real count in the split is no better: the fixable critical stays in its own count, and the split still reads error.
+build_scan_case placement 1 "${SCAN_FAIL}unclassified_rows,gating total=5 critical=1 .* fixable_critical=1 fixable_high=0 fixable_unknown=0 unclassified=4 gating_binary=error gating_userland=error .*" grype.json "$(cat "${PLANTED}/scan-placement.json")"
 build_scan_case no-distro 1 "${SCAN_FAIL}refused distro_unknown" grype.json "$(cat "${PLANTED}/scan-distro-missing.json")"
@@ -1437,3 +1439,4 @@ fi
 # 642 -> 700: the scanner's own alert, Go's own library in the canary, a marked prerelease and more build refusals (#14436).
-MIN_TESTS=700
+# 700 -> 703: the build's scan with a fixable finding next to rows in no known place (#14828).
+MIN_TESTS=703
 print_results "$MIN_TESTS"
diff --git c/scripts/battery-tag-authorship-mutations.test.sh w/scripts/battery-tag-authorship-mutations.test.sh
index 5ccbe6a819..4ab57e3d27 100755
--- c/scripts/battery-tag-authorship-mutations.test.sh
+++ w/scripts/battery-tag-authorship-mutations.test.sh
@@ -188,3 +188,4 @@ row R3 "dispatch/ck" RED "helper self-test" \
 # inadequacy rather than an equivalent mutant: removing the conjunct changed no verdict because
-# NO SITE IN THE TREE carries a positive tag request alongside --no-tags. The conjunct is still
+# NO SITE IN THE TREE carried a positive tag request alongside --no-tags at that time. One does now:
+# scripts/iron-proxy-build.sh, declared in the subject's ledger (#14436). The conjunct is
 # load-bearing — `git fetch --no-tags` with an explicit refs/tags refspec fetches tags anyway,
diff --git c/scripts/battery-tag-authorship.test.sh w/scripts/battery-tag-authorship.test.sh
index 4ef02e0463..2717902355 100755
--- c/scripts/battery-tag-authorship.test.sh
+++ w/scripts/battery-tag-authorship.test.sh
@@ -217,3 +217,4 @@ LEDGER=(
   # under --out (#14436): Go stamps the module version from that tag, so --no-tags alone changes the binary.
-  # Not a test: no suite runs this line, but the closure walk reaches the file through the suites that name it.
+  # Not a test: the closure walk reaches the file through the suites that name it. The suites that run this line
+  # do so with a stub `git`; the real fetch runs only in the build workflow or by hand.
   # Re-review trigger: void if $SRC stops being that new repository, or the script stops unsetting every GIT_*
diff --git c/scripts/iron-proxy-build.sh w/scripts/iron-proxy-build.sh
index 56d16e1718..1656e7721e 100755
--- c/scripts/iron-proxy-build.sh
+++ w/scripts/iron-proxy-build.sh
@@ -143,2 +143,4 @@ if [[ "$MODE" == "scan" ]]; then
   read -r total critical high medium low negligible unknown fix_critical fix_high fix_unknown unclassified gate_binary gate_userland modules system <<<"${BASH_REMATCH[2]}"
+  # As in the watcher: with a row in no known place, how the findings split between binary and userland is not known.
+  [[ ",${problems}," != *,unclassified_rows,* ]] || gate_binary=error gate_userland=error
   counts="total=${total} critical=${critical} high=${high} medium=${medium} low=${low} negligible=${negligible} unknown=${unknown} fixable_critical=${fix_critical} fixable_high=${fix_high} fixable_unknown=${fix_unknown} unclassified=${unclassified} gating_binary=${gate_binary} gating_userland=${gate_userland}"
````

## Files to Edit

- `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`
- `knowledge-base/engineering/architecture/decisions/ADR-207-repo-write-boundary-harm-partition.md`
- `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts`
- `plugins/soleur/test/scheduled-egress-injector-watch.test.sh`
- `scripts/iron-proxy-build.sh`
- `scripts/battery-tag-authorship.test.sh`
- `scripts/battery-tag-authorship-mutations.test.sh`

## Files to Create

None outside `knowledge-base/project/`.

## Open Code-Review Overlap

None. Of 103 open code-review issues, only #14828 itself names one of these files.

## Guard Contract

### Guard 1 — the release has one image destination

**Property.** A second image destination given through a caller's `docker_image`, or through a step's `tags` or `outputs`, turns a test red.

**Threat model.** accidental drift. Accepted: an input name in another letter case, and a `run:` step that pushes an image by itself. Both need a
deliberate edit that a review of the workflow sees; #14828 asks for the two spellings above.

**Assembly.** Two chokepoints. Every `jobs.*.with.docker_image` in every file of `.github/workflows` (the name a caller hands to
`reusable-release.yml`), and every step of every job in `reusable-release.yml` (its `tags`, its `outputs`, its action).

**Mutation matrix.**

| Edit | Must |
|---|---|
| a second caller after the reviewed one, `docker_image:` unquoted (3a) | red |
| `outputs: type=registry,...` on the reviewed build step (3b) | red |
| the reader of callers returns nothing (own dispatch) | red: the reviewed caller is missing |
| harness: single quotes, and double quotes with a comment, name the same image | the caller is still found |
| the committed workflows, which have job-level `outputs:` | pass: only a step's `with.outputs` counts |

**Anchor.** The reviewed names are literals in the test; the workflows are other files. One pull request can edit both, so the
review of that pull request is what stops it.

### Guard 2 — the build's git sees nothing of the caller's repository

**Property.** At its first git command, the build script has no `GIT_*` variable except the three it exports itself.

**Threat model.** accidental drift: a git hook or a caller's shell exports a variable. Accepted: a `git` later on the path that sets its own.

**Assembly.** The one unset loop before `export GIT_CONFIG_GLOBAL=...` in `scripts/iron-proxy-build.sh`. The stub reads the environment by
prefix, so no list of names is involved.

**Mutation matrix.**

| Edit | Must |
|---|---|
| the loop becomes `unset` of the three names that the old test preset (10a) | red |
| the same with `GIT_COMMON_DIR` as a fourth name (10b) | red, on `GIT_PLANTED` |
| no unset at all (10c, own dispatch) | red |
| harness: the stub's exception list loses one of the three names | red |
| the committed script, which exports three `GIT_*` names | pass |

**Anchor.** The three excepted names are in the test; a fourth export in the script needs an edit of both.

### Guard 3 — the build's scan does not print a split it cannot know

**Property.** With `unclassified_rows` in the problem list, `gating_binary` and `gating_userland` read `error`, whatever their numbers.

**Threat model.** accidental drift between this script and the watcher. Accepted: nothing further; the scanner's report is not an adversary here.

**Assembly.** One place builds the counts line in the `--scan` branch of `scripts/iron-proxy-build.sh`; both fields are set just before it.

**Mutation matrix.**

| Edit | Must |
|---|---|
| the new line is removed (4a) | red in `unclassified` and in `placement` |
| only a 0 becomes `error` (4b) | red in `placement`, where the binary count is 1 |
| it happens for every problem (4c) | red in `deb`, which must keep `gating_userland=1` |
| harness: the `placement` row is deleted | red: 700 assertions, floor 703 |

**Anchor.** The watcher's own rule in `scripts/egress-injector-watch.sh`, tested by `scan_case placement`.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The candidate image is not published and the credential broker flag is off.
  The reader at risk is the person who follows the runbook.
- **If this leaks, the user's data is exposed via:** no path in this change. It adds no data, credential or network call.
- **Brand-survival threshold:** none
- threshold: none, reason: no sensitive path is touched, and the change is documentation, tests, comments and one printed status word.

## Observability

Not required: no file under `apps/*/server`, `apps/*/src`, `apps/*/infra` or `plugins/*/scripts`, and no new infrastructure. Item 4 makes one
existing log line more honest.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Items 1 and 2 (the runbook wording [...]) are required and must use the CLO wording given verbatim in the issue body" | Changes 1, 2; AC1 | mapped |
| 2 | "items 3 to 10 (issue body and its three comments) go in if they fit" | Changes 3 to 10 | mapped |
| 3 | "Item 6 is wording only with no code to change" | Change 6 | mapped |
| 4 | "This PR closes #14828" and "Use Ref, not Closes, for the open issues #14436, #11637 and #13946" | AC7 | mapped |
| 5 | "Do NOT dispatch .github/workflows/iron-proxy-image-mirror.yml with mode=mirror"; "Write nothing to the GHCR package" | AC6 | mapped |
| 6 | "FLAG_CREDENTIAL_BROKER stays off"; "Post nothing to the upstream iron-proxy project" | AC6 | mapped |
| 7 | "Do not touch the iron-proxy pin in this PR" | AC5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Changes 1 to 10 | asks 1 to 3 | asked |
| `placement` row and `MIN_TESTS` 703 | — | inferred — justification: the issue's own row covers only a 0; without this one, mutation 4b survives |
| `GIT_PLANTED` in the test | — | inferred — justification: without a name that no list can hold, a script that lists four names passes (10b) |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform/test`, `scripts`, `plugins/soleur/test`, `knowledge-base/engineering`
- Planned files: 7 | Estimated changed lines: about 60
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The four roots are one issue's follow-ups on one script, its tests and its texts; the pin move is already a separate pull request.

## Acceptance Criteria

- [ ] AC1. With line breaks collapsed to spaces, `iron-proxy-rebuild.md` holds each CLO sentence of the issue's "Wording" section, and no longer holds
      "Nothing is lost." or "If it was public, the CLO ruling". Check:

      ```bash
      tr -s '\n ' ' ' < knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md > "${TMPDIR:-/tmp}/rb.txt"
      while IFS= read -r l; do grep -qF -- "$l" "${TMPDIR:-/tmp}/rb.txt" || echo "MISSING: $l"; done <<'W'
      If the GHCR package was deleted because it was public, or nobody knows why it was deleted, a CLO ruling (L6 (b), R-L8) comes before the go. Until then nothing is written to GHCR, by a run, a re-run or by hand. Ask the owner
      or another digest and no line says `reads absent` (that is case 4). Nothing of this candidate is lost; this says nothing about the pin.
      dispatch a new `mode=mirror` run, with a new go, after the deletion check at the start of section 3.
      **Not restorable, or deleted because it was public or for a reason nobody knows:** copy it back from zot, on the owner's go. If it was public, or nobody knows why it was deleted, the CLO ruling of the last section comes first.
      If the package was public, or nobody knows why it was deleted, the CLO ruling of the last section comes first.
      W
      grep -cE 'Nothing is lost\.|If it was public, the CLO ruling' "${TMPDIR:-/tmp}/rb.txt"   # 0
      ```

- [ ] AC2. Mutations 3a, 3b, 10a and 10b each turn `iron-proxy-image-pin.test.ts` red, and the unmutated file passes 520 tests.
- [ ] AC3. A build scan with `unclassified_rows` prints `gating_binary=error gating_userland=error`, for a 0 and for a real count;
      `scheduled-egress-injector-watch.test.sh` passes 703. Mutations 4a, 4b and 4c turn it red.
- [ ] AC4. `battery-tag-authorship.test.sh` passes 15 and `battery-tag-authorship-mutations.test.sh` passes 20.
- [ ] AC5. `git diff --name-only origin/main...HEAD` lists the seven files above and `knowledge-base/project/` only. No pin, recipe or workflow file.
- [ ] AC6. No dispatch with `mode=mirror`, no write to GHCR, no flag change and no post to the upstream project happened in this work.
- [ ] AC7. The pull request body has `Closes #14828`, and `Ref` for #14436, #11637 and #13946. It says that item 6 needs no change.

## Domain Review

**Domains relevant:** legal, engineering

### Legal

**Status:** reviewed (carried forward from the issue)
**Assessment:** Ruled by CLO agent, 2026-12-27: an unknown reason counts as public. The issue gives the wording; this plan copies it and adds none.

### Engineering

**Status:** reviewed
**Assessment:** No architecture decision. ADR-207 gets one corrected sentence; its decision and its ceiling of 18 do not change. No C4 element, edge or count changes.

## Test Scenarios

Run the slow suites in parallel; the longest takes about 3 minutes.

```bash
(cd apps/web-platform && npx vitest run test/infra/iron-proxy-image-pin.test.ts 2>&1 | tail -8)
bash plugins/soleur/test/scheduled-egress-injector-watch.test.sh 2>&1 | tail -5
bash scripts/battery-tag-authorship.test.sh 2>&1 | tail -3
bash scripts/battery-tag-authorship-mutations.test.sh 2>&1 | tail -3
```

The affected gate runs at the end of the work phase; CI's required `test` check on the pushed head is the full run.

## Sharp Edges

- `scripts/battery-tag-authorship-mutations.test.sh` is itself scanned when rows R4a and R4b lift its exclusion. A new comment there must not spell
  a git command that creates a tag.
- In the item 10 stub, `\\n` in the TypeScript template gives `tr` its `\n`. One backslash writes a real line break into the stub.
- Run mutations in a scratch copy, never in this worktree. The tests read the working tree, so a mutant needs no commit.
- Items 1 and 2 must be on `main` before the owner is asked for the first `mode=mirror` run. This plan does not ask.
