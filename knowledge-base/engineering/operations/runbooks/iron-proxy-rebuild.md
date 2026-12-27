---
category: infrastructure
tags: [iron-proxy, docker, digest, cve, signing, ghcr, zot, runbook]
date: 2026-12-27
---

# iron-proxy: rebuild, publish, restore

**Issue:** #14436 (our own build), #11637 and #13946 (the credential broker that uses it), #13322 (the old v0.56.0 copies)
**Decision:** ADR-325, amendment of 2026-12-27

We build the iron-proxy image ourselves from an unmodified upstream commit. Two rows of
`apps/web-platform/infra/iron-proxy-image.provenance.md` matter here:

| Row | Meaning |
|---|---|
| `digest`, `mirror_tag` | the **pin**: the image every web-platform release reads |
| `candidate` | a **recipe** that may be published, or `none`. Publishing never moves the pin |

A recipe is `apps/web-platform/infra/iron-proxy-build/<tag>.env`, with a tag like `v0.65.0-soleur.1`.

**Rules**

- A published recipe is never edited and a tag is never reused. New bytes get the next `-soleur.N`.
- `mode=mirror` writes to production registries. It needs the owner's typed go that names the digest, and the owner's own
  click on the waiting `approve` job. An agent never clicks it.
- If CI computes another digest than the recipe, find the cause. Never paste CI's value over the recipe's.
- This repository is public. Logs and pull requests carry counts, never advisory ids, for a finding that is still open in the pin.
- No Actions artifact, cache or release asset may hold the image or the binary: each is a public copy (CLO ruling L3).

## When to rebuild

The daily watcher (`.github/workflows/scheduled-egress-injector-watch.yml`) turns red. Read its log first:

```bash
gh run list --workflow scheduled-egress-injector-watch.yml -L 3
gh run view <run-id> --log | grep EGRESS_INJECTOR_WATCH
```

| The log says | Flag off (today) | Flag on |
|---|---|---|
| `cve_fixable_critical` above 0, or `ghsa_open_count` above 0 | rebuild pull request within 14 days | **flag off within 24 clock hours**, see below; new pin in 2 working days (target) |
| fixable high or unknown above 0 | rebuild pull request within 14 days | new pin live in 7 days |
| `upstream_review=overdue` | review upstream's releases, then raise `upstream_reviewed` in a pull request | the same |
| `status=canary_...`, `scan_error`, `jq_error`, `unclassified_rows` | the scan proves nothing: fix the scanner first | the same, and treat the image as unscanned |

An upstream release is reviewed within 30 days even when nothing is found. The check turns red when the oldest
unreviewed stable release is more than 21 days old. Reviewing means: read its notes and diff for a security fix or a
change in the transforms, tunnel or TLS code, note the result on the issue, then raise the row.

### Flag on: turning the broker off

The 24 hours start at the first red watcher run that shows the finding, weekends included. They end early only if the new
pin is live, or the CTO rules in writing within those hours that the vulnerable path cannot be reached. No ruling means off.
The flag stays off until a clean pin is live.

The 24 hours are reaction time, not exposure. The scan is daily and often starts hours late, so allow about two days from
disclosure. If a daily check-in is missing, start the watcher by hand the same day.

The script asks the owner to type `yes` in their own terminal. The agent prepares the commands and reads the result:

```bash
F=plugins/soleur/skills/flag-set-role/scripts/flip.sh
bash "$F" credential-broker prd off --dry-run          # shows the state, changes nothing
bash "$F" credential-broker prd off
bash "$F" credential-broker prd off --org <orgId>      # once for every workspace enabled by itself
```

`prd off` alone is not enough. It clears the role; a workspace listed in the `credential-broker-orgs` segment stays on, and the
script then keeps the Doppler mirror at `1` (read from `flip.sh`, `compute_role_prd_off_mirror_value`, 2026-12-27).
`soleur:flag-list --json` lists the members. Afterwards the agent runs it again: no member is left, the role reads off and both
Doppler configs read `0`.

If the script exits 4, Flagsmith and Doppler may disagree. Use the Flagsmith dashboard to turn the flag off, record that on the
issue, then reconcile Doppler. With the flag off, sessions get today's unscoped GitHub token again.

Two conditions must be met before the flag is ever turned on (recorded on #13946): critical findings and open advisories
have their own routed monitor, because one that stays red emails only once; and a person who can turn the flag off is
reachable at weekends.

## 1. Write a recipe

1. Choose the upstream commit. It must be on upstream's `main` and come after the release tag in `BASE_TAG`. Prefer a release tag;
   take a later commit only when the tag cannot reach zero findings. Read the diff since the current recipe's commit.
2. Copy the newest recipe to the next name and change what is needed:
   - `SOURCE_COMMIT`, `SOURCE_EPOCH` (the commit's time in seconds), `BASE_TAG`, `BASE_TAG_COMMIT`;
   - `GO_IMAGE`: the newest Go patch release, from `mirror.gcr.io/library/golang`. Resolve the digest as in
     [build-image-pin-rotation.md](build-image-pin-rotation.md);
   - `BASE_IMAGE`: `gcr.io/distroless/static-debian13:nonroot`, newest digest;
   - `BUILDKIT_IMAGE`: the BuildKit pin that the workflows use now. The publishing job refuses any other.
3. Build it twice on your machine. Neither command needs a credential, and both refuse to run with one in the environment.
   Put the output on a disk with room, not in `/tmp`; the scanner's database alone takes about 4 GB.

   ```bash
   W="$HOME/.cache/iron-proxy-build"; mkdir -p "$W/tmp" "$W/grype-db"
   docker buildx create --name ironproxy --driver docker-container \
     --driver-opt "image=$(sed -n 's/^BUILDKIT_IMAGE=//p' apps/web-platform/infra/iron-proxy-build/<tag>.env)"
   run() { env -i PATH="$PATH" HOME="$HOME" TMPDIR="$W/tmp" GRYPE_DB_CACHE_DIR="$W/grype-db" BUILDX_BUILDER=ironproxy \
     bash scripts/iron-proxy-build.sh "$@"; }
   run --check-upstream <tag>
   run --recipe <tag> --out "$W/out"
   run --recipe <tag> --out "$W/out2" --rehearse  # other permissions and file times: the values must be the same
   run --scan <tag> --out "$W/out"
   ```

   For the first build, `BINARY_SHA256` and `INDEX_DIGEST` hold placeholders of the right shape. The build stops at the first value that
   differs and names the measured one, so it takes one round for the sha256 and one for the digest. Delete the output folder before
   each round. With both values in, run the plain and the `--rehearse` build again: both must succeed. The scan must read 0 fixable critical, 0 fixable high and 0 fixable unknown. If it refuses, the
   findings are in `$W/out/scan/report.json`; change the recipe (usually a newer commit, Go patch or base digest).
4. Set `candidate` to the new tag and open the pull request. `rehearse` in `iron-proxy-image-mirror.yml` must be green: it
   is not a required check, so read it. Merge.

If a build image is gone from its registry, releases are not affected, because they read the finished image. Make the
next `-soleur.N` with images that exist.

## 2. Prepare the re-pin

Open a second pull request that moves the pin, as a **draft**, before asking the owner. Its jobs `runner-build`, `premise-probe`
and `session-rows` must be green with no skipped row. Never arm auto-merge on it: a merge before the image is
published breaks every web-platform release.

No BuildKit rotation may merge between the publishing run and this pull request. If one must, start the next `-soleur.N`.

## 3. Publish

Ask the owner with a plain summary: what is published, what can go wrong, how to undo it, and the digest. After the typed go:

```bash
gh workflow run iron-proxy-image-mirror.yml --ref main -f mode=mirror -f index_digest=sha256:<INDEX_DIGEST of the recipe>
```

The owner clicks the waiting `approve` job. Then `publish-ghcr`, `sign-ghcr` and `mirror-zot` run. If something fails:

| What happened | State at the registries | Do |
|---|---|---|
| Rejected, or no click in 48 hours | unchanged | cancel the run; a new dispatch needs a new go |
| The build differs from the recipe, or the scan refuses | unchanged | do not re-run; find the cause, correct the recipe under the next tag if this one was published, ask again |
| Network, registry or scanner-database error in `publish-ghcr` | unchanged, or an unsigned tag | `gh run rerun <run-id> --failed`; the same go covers it |
| `sign-ghcr` fails | GHCR holds an unsigned tag; releases refuse it | the same re-run |
| `mirror-zot` fails | GHCR is complete; zot may hold a signature without an image | the same re-run |
| The candidate was withdrawn or changed on main | unchanged, or an unsigned tag | a re-run refuses; a new dispatch needs a new go |
| A re-run now refuses on a new CVE | an unsigned tag stays | leave it; next `-soleur.N`, new go |

At least three hours after the run ends, check that zot kept both copies. This is read-only and needs no go:

```bash
gh workflow run iron-proxy-image-mirror.yml --ref main -f mode=verify-candidate
```

Green means `targets=2 signed=2`. On `stage=bridge`, `reason=infra` or `reason=timeout`, dispatch it again. If zot lost the image or
the signature, re-run `mirror-zot` and wait three hours again. On a digest or identity mismatch, stop and follow "Possible tamper".

**To withdraw a candidate**, set the row to `none` or to a newer tag in a pull request. A running publish that has not pushed yet
then refuses.

## 4. Move the pin

1. Rebase the re-pin pull request; every job green on the final head.
2. On the day of the merge, run the watcher on that branch: `gh workflow run scheduled-egress-injector-watch.yml --ref <branch>`.
   It must read 0 fixable critical, high and unknown. If a new CVE appeared, hold and start the next recipe the same day.
3. Merge by hand, watch the release, and check the injector sha256 line in its log. Then run the watcher on `main`; expect `status=ok`.

**Undo:** revert the re-pin pull request as a whole, with `candidate` set to `none`. This works only while the previous
image is still at GHCR.

## A lost copy of the pin

`mode=mirror` publishes the candidate, never the pin, so no workflow run restores a lost copy of the pin. While it is missing at
GHCR, releases stop at `SOLEUR_IRON_PROXY_FETCH_FAILED stage=pull`; the running application is not affected.

1. Find out what is missing: `gh workflow run iron-proxy-image-mirror.yml --ref main -f mode=verify`, then its log.
2. **Missing at zot only:** no release and no host reads this image from zot. If the pin is one of our builds and
   its publishing run can still be re-run, re-run `mirror-zot`. Otherwise copy it from GHCR through the bridge as in step 4, in the
   other direction, on the owner's go.
3. **Deleted at GHCR within the last 30 days:** GitHub can restore a deleted package or version (an organisation owner or package
   admin; `POST /orgs/jikig-ai/packages/container/iron-proxy/versions/<id>/restore`). The digest and signature come back unchanged.
4. **Not restorable:** copy it back from zot, on the owner's go. Open the bridge on port 15000 as in
   [zot-registry-revert.md](zot-registry-revert.md), with a GHCR login that may write the package. Copy the signature
   tag first, then the image, both by digest:

   ```bash
   crane copy 127.0.0.1:15000/jikig-ai/iron-proxy:sha256-<pin hex> ghcr.io/jikig-ai/iron-proxy:sha256-<pin hex>
   crane copy 127.0.0.1:15000/jikig-ai/iron-proxy@sha256:<pin hex> ghcr.io/jikig-ai/iron-proxy:<mirror_tag>
   ```

   Never sign by hand: only the mirror workflow's identity is accepted. If the package had to be created again, read its
   visibility before anything else; it must be `private`.
5. **Gone from both:** publish the next `-soleur.N` and move the pin. Rebuilding the same recipe gives the same digest, but its
   tag may not be reused.

After steps 2 to 4, `mode=verify` must be green. Steps 3 and 4 have not been tried on this package.

## Possible tamper

Signs: `mode=verify` reports `reason=unsigned` or `reason=identity_mismatch` for the pin, a digest at a tag differs from the pin, or a
release stops at `stage=verify` or `stage=sha256`.

1. Do not re-run the release or publish anything, and delete nothing: both copies are evidence.
2. Open a security issue with the run links. Say which registry, which tag and which digest.
3. Read the same digest at the other registry with `mode=verify`. Releases read by digest and check the signature and
   the sha256, so a moved tag alone does not change what we ship.
4. List who published: `gh api /orgs/jikig-ai/packages/container/iron-proxy/versions` gives times and digests; compare them with the
   workflow's runs.
5. The CTO agent decides how to continue. If a binary that is live is in doubt, turn the broker flag off first (above).

## The GHCR package reads public

The engine stops with `stage=visibility`. A public package cannot be made private again, so it has to be deleted, which is the
owner's decision and also removes the pin's copy: have the zot copy verified first and restore it afterwards (step 4 above). Record how
long the package was public, and get a CLO ruling under L6 (b) before any re-run (dependency review, ruling R-L8).
