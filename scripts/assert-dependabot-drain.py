#!/usr/bin/env python3
"""Assert the Phase 3 alert drain from the committed lockfiles (ADR-191, #7084).

Deterministic and available at merge time -- the Dependabot alert count is a LAGGING
mirror of this same fact, so this is the assertion and the API re-query is corroboration.

Thresholds are keyed per MAJOR LINE, not per package. js-yaml and brace-expansion each
ship two supported majors with SEPARATE advisories (js-yaml 3.15.2 and 4.3.2;
brace-expansion 1.1.22, 2.1.8 and 5.0.13), so a single per-package minimum would compare a
correctly-patched 3.x copy against a 4.x threshold and report a false vulnerability.

BOUNDARY -- surfaces this guard does NOT see, by construction (read before trusting a
clean run; enumerated by the structural-enumeration review seat, #11823):
  * tracked package.json files whose declared dependencies carry no lockfile (e.g.
    packages/opencode-plugin): declared ranges are never parsed.
  * ad-hoc installs outside any lockfile: Dockerfile/CI `npm install -g`,
    `npm install --no-save`, and `npx pkg@ver` invocations (incl. .mcp.json), which
    resolve their own trees per run.
  * advisories on packages not in WATCHED_PACKAGES: the completeness sweep is closed
    over the table -- a new Dependabot alert on an unwatched package is invisible
    until a row is added (the manual batch-drain loop).
  * opaque out-of-registry payloads: a file:/git:/mirror URL whose path does not
    advertise a watched tarball can still serve one, and repackaged code carries no
    package identity a lockfile-only census can recognize.
"""
import json, posixpath, re, sys
from urllib.parse import unquote, urlsplit

LOCKS = {
    "web-platform": "apps/web-platform/package-lock.json",
    "root": "package-lock.json",
    "pencil-setup": "plugins/soleur/skills/pencil-setup/scripts/package-lock.json",
    # The pinned headless engine (@pen.dev/cli, #11156): its own lockfile pair, installed by
    # check_deps.sh with `npm ci --ignore-scripts`. A SEPARATE directory from pencil-setup (the
    # adapter's dependencies), so Dependabot PRs titled "in /plugins/.../scripts/pen-cli" map here.
    "pen-cli": "plugins/soleur/skills/pencil-setup/scripts/pen-cli/package-lock.json",
    # The isolated Stage-1 local KB semantic retrieval engine (#4206 / #12525): keeps
    # @huggingface/transformers + onnxruntime-node out of root package.json across CI sites.
    "kb-semantic": "plugins/soleur/lib/kb-semantic/package-lock.json",
    # The tracked lockfile that was once omitted. Its omission made this script disagree with
    # lint-dual-lockfile.sh, whose MIN_PACKAGE_LOCK_DIRS floor names spike explicitly --
    # so one guard asserted its directories exist while this one asserted fewer were clean,
    # and a vulnerable copy here was asserted clear by nobody.
    "spike": "spike/package-lock.json",
    # Local DSH plugin adapter bundle (ADR-357, zero runtime dependencies):
    "dsh-plugin": "packages/dsh-plugin/package-lock.json",
}

# Deleting an entry from LOCKS exits 0. `packages[manifest]` is only reached for rows
# that NAME the manifest, so dropping "spike" -- which no row names, because its tree is
# covered by the completeness sweep rather than by the table -- removed a whole lockfile
# from the scan in silence. That is the precise regression the comment above says was
# fixed; repointing a path IS caught, deletion was not. Mirrors lint-dual-lockfile.sh's
# MIN_PACKAGE_LOCK_DIRS=6 floor (plus packages/dsh-plugin/package-lock.json).
MIN_LOCKS = 7

# Every package this table is responsible for. Declared, not derived: substituting one
# row's package name for another REAL package left len(REQUIRED) at 19 and both count
# floors satisfied while silently dropping the original from the watched set. A mistyped
# name deflates `resolved` and IS caught; a substitution was not.
WATCHED_PACKAGES = {
    "@hono/node-server",
    "@opentelemetry/instrumentation-http",
    "@opentelemetry/propagator-jaeger",
    "@babel/generator",
    "@sentry/nextjs",
    "@vitest/mocker",
    "body-parser",
    "brace-expansion",
    "browserslist",
    "cross-spawn",
    "fast-uri",
    "glob",
    "hono",
    "ip-address",
    "js-yaml",
    "liquidjs",
    "minimatch",
    "nanoid",
    "next",
    "postcss",
    "postcss-selector-parser",
    "qs",
    "sharp",
    "terser",
    "undici",
    "ws",
    "zod",
}

# (manifest, package, major-line, minimum patched) -- the Phase 3 reconciliation table.
REQUIRED = [
    ("web-platform", "nanoid", 3, "3.3.18"),
    ("web-platform", "js-yaml", 3, "3.15.2"),
    ("web-platform", "js-yaml", 4, "4.3.2"),
    ("web-platform", "hono", 4, "4.13.23"),
    # @hono/node-server was retargeted from major line 1 to major line 2 in the
    # 2026-11-01 medium/low batch: GHSA-rmxm-3fg6-px4f (serveStatic double-decode)
    # initially patched only 2.1.3+, so the line was EVACUATED rather than patched.
    # Later 1.x backports do not reintroduce a row here: the MCP SDK's own range
    # (`^1.19.9 || ^2.0.5`) admits the crossing, Dependabot's PR #11468 made the
    # same move, and no 1.x copies remain. The completeness sweep covers any
    # reintroduction; until then a 1.x row would be an intentionally absent row.
    ("web-platform", "@hono/node-server", 2, "2.1.11"),
    ("web-platform", "ip-address", 10, "10.7.4"),
    ("web-platform", "fast-uri", 3, "3.1.9"),
    ("web-platform", "undici", 7, "7.30.2"),
    # Three rows, not one: #1327 removed the blanket `brace-expansion` override, so
    # web-platform legitimately resolves this package on major lines 1, 2 and 5 again
    # (minimatch@3 needs ^1, rimraf's minimatch@9 needs ^2, minimatch@10 needs ^5).
    # 2026-11-01: the minimatch@11 consolidation EVACUATED major lines 1 and 2 here
    # -- every minimatch is 11.x now and needs ^5, so the 1.x/2.x rows read
    # '(absent)' and stand as reintroduction ratchets, not resolved rows.
    # Floors are the UNION of the maintainer advisory set mirrored in
    # apps/web-platform/test/eslint-config.test.ts. GHSA-6jwq-xf8q-xcwh
    # (HIGH, unbounded parsing/expansion CPU DoS) is the strictest 2026-11 advisory:
    # it is fixed in
    # 1.1.22, 2.1.8, 3.0.10 and 5.0.13, but the older GHSA-3jxr range still swallows every
    # 3.x/4.x release, so neither line is encodable here. The mirror of this table in
    # apps/web-platform/test/eslint-config.test.ts carries the historical advisories;
    # they must move together.
    ("web-platform", "brace-expansion", 1, "1.1.22"),
    ("web-platform", "brace-expansion", 2, "2.1.8"),
    ("web-platform", "brace-expansion", 5, "5.0.13"),
    ("web-platform", "@opentelemetry/propagator-jaeger", 2, "2.9.0"),
    ("root", "js-yaml", 3, "3.15.2"),
    ("root", "js-yaml", 4, "4.3.2"),
    # markdownlint-cli@0.50.1 declares js-yaml ~5.5.0. The v5 row is both a
    # completeness/support floor for that consumer and a security floor: js-yaml v5
    # has its own advisories, so FLOOR_ANCHORS pins the row at 5.5.0 as well.
    ("root", "js-yaml", 5, "5.5.0"),
    # liquidjs sits only in the ROOT lockfile, reached via @11ty/eleventy@3.1.5
    # ("liquidjs": "^10.25.0"). Three HIGH advisories: GHSA-g357 (pop filter,
    # <=10.27.0), GHSA-m7fp (strip_html infinite loop, >=10.26.0 <=10.27.0), GHSA-4r6h
    # (join filter, <=10.27.1) -- the strictest first_patched is 10.27.2.
    ("root", "liquidjs", 10, "10.27.2"),
    ("root", "brace-expansion", 1, "1.1.22"),  # union floor incl. GHSA-6jwq-xf8q-xcwh (<1.1.22)
    # Major 5 reached the ROOT lockfile in #7927: markdownlint-cli will not run
    # against brace-expansion 1.x, so package.json carries a SCOPED override giving that
    # subtree ^5.0.13 while the root kept the ^1.1.16 Dependabot pin. 2026-11-01: the
    # ^1.1.16 pin was REMOVED -- once every minimatch consolidated on 11.x no consumer
    # in the root tree declared a 1.x-compatible range, so the pin had no edge left to
    # govern and actively broke minimatch@11's `brace-expansion: ^5.0.12` dep (it forced
    # that edge down to 1.1.21). The major-1 row now reads '(absent)' and stands with
    # this one as the re-admission ratchet the pin used to provide. Only major 5
    # resolves under this manifest today; a per-package minimum would
    # compare across lines -- exactly the case the module docstring exists for. Floor
    # matches the web-platform major-5 row: GHSA-6jwq-xf8q-xcwh makes every 5.x below
    # 5.0.13 vulnerable, so the floor is the first patched 5.x release rather than a
    # bare 5.0.0 the structural check would not catch.
    ("root", "brace-expansion", 5, "5.0.13"),
    ("pencil-setup", "hono", 4, "4.13.23"),
    ("pencil-setup", "@hono/node-server", 2, "2.1.11"),
    ("pencil-setup", "ip-address", 10, "10.7.4"),
    ("pencil-setup", "fast-uri", 3, "3.1.9"),
    # pen-cli resolves a DIFFERENT major line of several watched packages than the adapter does,
    # so the completeness sweep demands a row per line (re-derived 2026-10-26 from
    # `gh api "/advisories?ecosystem=npm&affects=<pkg>"`). Floors are the strictest first_patched
    # of the published advisories on that line. undici 8 now floors at 8.12.4 (the 8.x arm of CVE-2026-116592 /
    # GHSA-mqg3-3v4r-cm32, after the earlier 8.12.2 fixes): the engine's own dependency
    # (@earendil-works/pi-coding-agent) pins undici 8.10.2 EXACTLY, so `npm update` cannot move it and
    # pen-cli/package.json carries `"overrides": {"undici": "8.12.4"}`. Drop the override when the
    # engine's dependency range itself reaches 8.12.4; bump it only after a green engine-contract-probe.sh.
    ("pen-cli", "hono", 4, "4.13.23"),
    ("pen-cli", "@hono/node-server", 2, "2.1.11"),
    ("pen-cli", "ip-address", 10, "10.7.4"),
    ("pen-cli", "fast-uri", 3, "3.1.9"),
    ("pen-cli", "brace-expansion", 5, "5.0.13"),
    ("pen-cli", "undici", 8, "8.12.4"),
    # 2026-10-31 critical/high batch (#11646 shape). The next 16.4.x bump
    # (GHSA-2464-fhr4-w9xw + GHSA-673q-mjm6-r5xr CRITICAL + GHSA-p3m5-59mp-jv5r
    # HIGH) was SPLIT OUT after e2e showed a deterministic dev-server crash on
    # the bumped tree; the crash was the benign inbound-abort signature hitting
    # the ADR-062 fatal contract — classified non-fatal in
    # apps/web-platform/server/crash-handlers.ts › isBenignClientAbort and the
    # bump re-applied here in the same PR.
    # GHSA-fvxq-xq4h-rqgm (moderate): first-party cookies forwarded through the
    # Next.js tunnelRoute; <=10.77.0 is vulnerable, so 10.77.1 is the floor.
    ("web-platform", "@sentry/nextjs", 10, "10.77.1"),
    ("web-platform", "next", 16, "16.4.5"),
    # GHSA-27r3-jxmh-p828 (HIGH): DoS via trailing bytes after compressed body.
    # Three manifests carry body-parser on the same major-2 floor.
    ("web-platform", "body-parser", 2, "2.4.0"),
    ("pencil-setup", "body-parser", 2, "2.4.0"),
    ("pen-cli", "body-parser", 2, "2.4.0"),
    # GHSA-mrhx-c7xc-m3w5 (HIGH; CVE-2023-54404): memory exhaustion, range <4.6.6
    # with NO lower bound -- zod 3.x copies count too, which is why the nested
    # zod@3.25.76 under inngest/@likec4/core needed scoped overrides, not a pin.
    # Two residual conditions, tracked rather than hidden: (1) the override
    # satisfies the advisory's package-version predicate, but inngest@4.26.x
    # imports the vendored `zod/v3` inside zod@4.6.6, whose code path carries the
    # same class the GHSA patches on the v4 path -- no fixed inngest exists yet
    # (4.26.2 still imports zod/v3); (2) the "@likec4/core" override is outside
    # likec4's declared ^3.25.76 range and is LOAD-BEARING: deleting it
    # re-vendors the nested zod@3.25.76 (runtime-inert but lockfile-visible --
    # @likec4/core@1.50.0 itself imports no zod). Drop it only when the likec4
    # 1.60 pin-train (#11696) lands native zod-4.
    ("web-platform", "zod", 4, "4.6.6"),
    # likec4@1.60.0 vendors the @pandacss/* tree, which declares EXACT pins on
    # vulnerable versions (browserslist 4.28.1, postcss 8.5.14,
    # postcss-selector-parser 7.1.1). Scoped overrides in
    # apps/web-platform/package.json lift each edge to the patched floor;
    # these rows ratchet them so a lockfile regen cannot silently re-admit.
    # browserslist: GHSA-c83g-rgw3-j3cx + GHSA-73wf-gq98-2v4g (HIGH x2, <=4.28.6).
    ("web-platform", "browserslist", 4, "4.28.7"),
    # postcss: GHSA-fxqj-rqcc-2cmp (HIGH, <=8.5.22) is stricter than
    # GHSA-r28c-9q8g-f849 (<8.5.18) -- floor is the union's max.
    ("web-platform", "postcss", 8, "8.5.23"),
    # postcss-selector-parser: GHSA-rj75-hqrm-r3gf is fixed in 7.1.6 and
    # GHSA-67xj-gfww-g738 in 7.1.8. @babel/generator: maintainer advisory
    # GHSA-3fx7-qvcv-cffr covers 7.0.0-7.29.14 and is fixed in 7.29.15.
    ("web-platform", "postcss-selector-parser", 7, "7.1.8"),
    ("web-platform", "@babel/generator", 7, "7.29.15"),
    ("pencil-setup", "zod", 4, "4.6.6"),
    ("pen-cli", "zod", 4, "4.6.6"),
    ("spike", "zod", 4, "4.6.6"),
    # 2026-11-01 medium/low batch (the #11646 grouped-bump shape). Five new rows --
    # each is the only major line of its package present after the batch, so the
    # completeness sweep admits no smaller set:
    # minimatch's 11.0.10 floor clears the strict 2026-11 Dependabot advisories
    # (GHSA-cf2h-pxjq-68xw, GHSA-hqmv-qgp3-jx75, GHSA-c859-jr93-m5j4) and the
    # later low-severity GHSA-3924-r96c-gp9w cache-key advisory. No
    # legitimately-vulnerable-free old line exists, which
    # is why web-platform carries a BLANKET override rather than the zod scoped
    # idiom; root + pen-cli stay scoped/exact per their file's own idiom.
    ("web-platform", "minimatch", 11, "11.0.10"),
    ("root", "minimatch", 11, "11.0.10"),
    ("pen-cli", "minimatch", 11, "11.0.10"),
    # glob's 14.0.6 floor is GHSA-qxr8-q827-836c (the 2026-12 advisory covering
    # 13.0.5 through 14.0.5), stricter than the earlier GHSA-3g3m-2fjr-6pw4 floor;
    # scoped overrides sit under rimraf + @sentry/bundler-plugins.
    ("web-platform", "glob", 14, "14.0.6"),
    # @vitest/mocker GHSA-xp26-3454-mjgp (Windows traversal) + GHSA-qxg6-89mg-rqv8
    # (unauthenticated manual-mock code injection); vitest@4.1.12 pins it exactly.
    ("web-platform", "@vitest/mocker", 4, "4.1.12"),
    # sharp 0.35.5+ clears GHSA-wq5f-xc86-pv6w across web-platform, pen-cli, and kb-semantic.
    ("web-platform", "sharp", 0, "0.35.5"),
    ("pen-cli", "sharp", 0, "0.35.5"),
    ("kb-semantic", "sharp", 0, "0.35.5"),
    # 2026-12-02 consolidated Dependabot/security drain. cross-spawn 7.1.0 fixed
    # GHSA-ghv9-86vm-4v8m and GHSA-m6qr-m48x-3xhh, but GHSA-w3gc-668g-rf8f was
    # first fixed in 7.1.1; ws's 8.23.0 floor is GHSA-37g9-w4hg-h9qr (high);
    # terser 5.51.3, @opentelemetry/instrumentation-http 0.222.0, and qs 6.16.2 are the
    # first patched versions for their respectively published npm advisories. Rows are
    # per manifest because the completeness sweep requires coverage wherever each major
    # line is installed.
    ("web-platform", "cross-spawn", 7, "7.1.1"),
    ("pencil-setup", "cross-spawn", 7, "7.1.1"),
    ("pen-cli", "cross-spawn", 7, "7.1.1"),
    ("web-platform", "ws", 8, "8.23.0"),
    ("root", "ws", 8, "8.23.0"),
    ("pen-cli", "ws", 8, "8.23.0"),
    ("web-platform", "terser", 5, "5.51.3"),
    ("web-platform", "@opentelemetry/instrumentation-http", 0, "0.222.0"),
    ("web-platform", "qs", 6, "6.16.2"),
    ("pencil-setup", "qs", 6, "6.16.2"),
    ("pen-cli", "qs", 6, "6.16.2"),
]

# THE FLOOR UNDER THE FLOOR. The structural check in main() asserts a row's minimum sits
# on the major line it declares and is above the bare X.0.0 -- which kills "0.0.0" and
# "7.0.0", and nothing else. It does NOT kill "X.0.1", nor a revert to a REAL but stale
# first_patched_version, and those are the drifts that actually happen: rewriting every
# threshold to <major>.0.1 exited 0 with a clean summary, and reverting the two
# brace-expansion rows to 1.1.16 -- the value #1327 itself replaced, so the highest-
# probability drift on this file -- silently re-admitted 1.1.17, which GHSA-rgw5-rvv9-x895
# (HIGH) covers.
#
# So the security-critical lines carry an explicit anchor. This is a mirror and it is
# supposed to be: lowering a floor now requires editing two places that disagree loudly,
# and scripts/assert-dependabot-drain.test.sh source-greps these values so lowering BOTH
# is a three-file edit. Add an anchor whenever an advisory forces a floor up.
FLOOR_ANCHORS = {
    ("brace-expansion", 1): "1.1.22",   # union floor incl. GHSA-6jwq-xf8q-xcwh (HIGH)
    ("brace-expansion", 2): "2.1.8",    # union floor incl. GHSA-6jwq-xf8q-xcwh (HIGH)
    ("brace-expansion", 5): "5.0.13",   # GHSA-6jwq-xf8q-xcwh (HIGH)
    ("js-yaml", 3): "3.15.2",     # GHSA-2883-xcg3-v3hh (HIGH; #7970/#8065)
    ("js-yaml", 4): "4.3.2",      # GHSA-2883-xcg3-v3hh (HIGH; #7970/#8065)
    ("js-yaml", 5): "5.5.0",      # v5 advisory union/support floor
    ("liquidjs", 10): "10.27.2",  # GHSA-4r6h (HIGH) strictest of three #8065 advisories
    ("undici", 7): "7.30.2",          # CVE-2026-116592 / GHSA-mqg3-3v4r-cm32
    ("nanoid", 3): "3.3.18",
    ("next", 16): "16.4.5",      # union floor incl. the seven 2026-12 <=16.4.4 advisories
    ("ip-address", 10): "10.7.4",   # GHSA-rxp7-6hxx-x8q5 (medium; Address6 zone-id ReDoS)
    ("fast-uri", 3): "3.1.9",       # GHSA-333x-w4r6-6crp + GHSA-wjr9-j795-jxcr + GHSA-xhq7-xmqj-769h + GHSA-w74x-v6f9-j3xg
    ("hono", 4): "4.13.23",         # union floor incl. GHSA-586x/656w/mhwf (fixed in 4.13.23)
    ("@hono/node-server", 2): "2.1.11",  # union floor incl. GHSA-8wcc-wqxr-28qp + GHSA-qhm2-7mpr-ghjp
    ("minimatch", 11): "11.0.10",   # union incl. GHSA-3924-r96c-gp9w (<=11.0.9)
    ("glob", 14): "14.0.6",         # GHSA-qxr8-q827-836c (medium; <=14.0.5)
    ("@vitest/mocker", 4): "4.1.12",  # GHSA-xp26-3454-mjgp + GHSA-qxg6-89mg-rqv8 (medium)
    ("undici", 8): "8.12.4",          # CVE-2026-116592 / GHSA-mqg3-3v4r-cm32; pen-cli override
    ("@opentelemetry/propagator-jaeger", 2): "2.9.0",
    ("@sentry/nextjs", 10): "10.77.1",  # GHSA-fvxq-xq4h-rqgm (moderate; <=10.77.0)
    ("body-parser", 2): "2.4.0",      # GHSA-27r3-jxmh-p828 (HIGH)
    ("zod", 4): "4.6.6",              # GHSA-mrhx-c7xc-m3w5 (HIGH; CVE-2023-54404)
    ("browserslist", 4): "4.28.7",    # GHSA-c83g-rgw3-j3cx + GHSA-73wf-gq98-2v4g (HIGH x2; likec4-1.60 @pandacss tree)
    ("postcss", 8): "8.5.23",         # GHSA-fxqj-rqcc-2cmp (HIGH) + GHSA-r28c-9q8g-f849 (HIGH; likec4-1.60 @pandacss tree)
    ("postcss-selector-parser", 7): "7.1.8",  # GHSA-rj75-hqrm-r3gf + GHSA-67xj-gfww-g738 (moderate)
    ("@babel/generator", 7): "7.29.15",  # GHSA-3fx7-qvcv-cffr (high; 7.0.0-7.29.14)
    ("sharp", 0): "0.35.5",           # GHSA-wq5f-xc86-pv6w (web-platform, pen-cli, kb-semantic)
    ("cross-spawn", 7): "7.1.1",        # GHSA-w3gc-668g-rf8f first fixed in 7.1.1
    ("ws", 8): "8.23.0",                # GHSA-37g9-w4hg-h9qr (high)
    ("terser", 5): "5.51.3",            # GHSA-6jpm-p5cq-9q44 (medium)
    ("@opentelemetry/instrumentation-http", 0): "0.222.0",  # GHSA-3v2p-hm54-8qcq (medium)
    ("qs", 6): "6.16.2",                # CVE-2026-110910 / GHSA-w4cr-vjpx-p82q
}

# DISCHARGED 2026-09-02 (#7591) -- the next 15.x -> 16.x major this list was waiting for.
# next 16 stopped vendoring these nested copies, so the advisories are RESOLVED rather
# than moved: the vulnerable `next/node_modules/postcss@8.4.31` and
# `next/node_modules/sharp@0.34.5` are gone outright, no nested copy of either package
# exists anywhere in the tree, and the top-level copies were already patched
# (postcss 8.5.23, sharp 0.35.3) and remain so.
#
# The rows are kept, inverted, rather than deleted. Deleting them would drop the only
# assertion about these paths and let a future next re-vendor a vulnerable nested copy
# silently -- the deferral would have to be rediscovered from an advisory feed instead of
# from a red gate. Inverted, the same two lines now ratchet the discharge: they RED if the
# path comes back.
MUST_STAY_ABSENT = [("web-platform", "postcss", "node_modules/next/node_modules/postcss"),
                    ("web-platform", "sharp", "node_modules/next/node_modules/sharp")]

# Floor, for the same reason MIN_ROWS and MIN_RESOLVED exist. An absence assertion over an
# EMPTY list is vacuous and prints a confident clean summary, so emptying this list -- or
# dropping just the sharp row, which no arm exercised -- exited 0 with the discharge
# unguarded. Measured before this floor existed.
MIN_ABSENT = 2

# The prefix each absent path hangs off. An absence assertion cannot detect a TYPO in its
# own literal: `node_modules/next/node_modules/postcssX` is absent forever and green
# forever, ratcheting nothing. Asserting the parent is PRESENT keeps the literals live --
# if `next` is renamed or unvendored, this REDs instead of going quietly vacuous.
ABSENT_PATH_ANCHOR = ("web-platform", "node_modules/next")


def ver(s):
    r"""Comparable version key. A prerelease sorts BELOW its release.

    `re.findall(r"\d+", "4.13.0-beta.1")[:3]` yields (4,13,0) -- identical to the release --
    so a prerelease below a patched floor would compare equal and read OK. The trailing
    flag makes the release sort strictly higher.
    """
    nums = tuple(int(x) for x in re.findall(r"\d+", s)[:3])
    nums = nums + (0,) * (3 - len(nums))
    is_release = 0 if re.search(r"[-+]", s) else 1
    return nums + (is_release,)


def entry_name(key, meta):
    """The package a lock entry actually installs.

    An npm alias installs the target package at the alias's path: the entry at
    node_modules/@openai/codex-darwin-arm64, for example, carries `name`:
    `@openai/codex` because that is the package tarball npm installed. The metadata
    name is therefore the package identity for version-floor purposes; the path leaf
    is only the install location. A path/metadata mismatch is not inherently invalid --
    it is exactly the lockfile shape of `npm:` aliases -- and the completeness sweep
    validates the mismatch against the dependency edges before treating it as a
    hand-edit.
    """
    return meta.get("name") or key.split("node_modules/")[-1]


def resolved_url_packages(url):
    """Package identities a tarball-like resolved URL advertises.

    This parser is for census, not acceptance: the exact provenance check below
    still requires the canonical registry.npmjs.org URL. It deliberately
    over-censuses rather than reproducing one URL parser: npm uses WHATWG/Node
    semantics, Python uses urllib, mirrors can decode differently, and a miss is
    a supply-chain bypass while an extra candidate only makes a noncanonical
    watched tarball fail closed. Scan the raw and percent-decoded forms of both
    the whole URL and urllib's path, before and after dot-segment normalization.
    """
    if not isinstance(url, str) or not url:
        return set()
    # WHATWG URL parsing treats ASCII tabs/newlines as absent and backslashes in
    # special-scheme URLs as slashes. Normalize those before every census surface.
    text = re.sub(r"[\t\n\r]", "", url).strip().replace("\\", "/").lower()
    surfaces = {text, unquote(text)}
    try:
        raw_path = urlsplit(text).path
    except ValueError:
        raw_path = ""
    if raw_path:
        surfaces.add(raw_path)
        surfaces.add(unquote(raw_path))

    def dot_normalized(path):
        # posixpath.normpath is not WHATWG path normalization: it collapses
        # empty segments before resolving `..`, while URL parsing keeps those
        # empty segments available to be popped. Preserve them here; empty
        # segments are filtered only when the census reads package-shaped parts.
        out_segments = []
        for segment in path.split("/"):
            if segment in (".", "%2e"):
                continue
            if segment in ("..", ".%2e", "%2e.", "%2e%2e"):
                if out_segments:
                    out_segments.pop()
                continue
            out_segments.append(segment)
        return "/".join(out_segments)

    out = set()
    for surface in surfaces:
        for variant in {surface, posixpath.normpath(surface), dot_normalized(surface)}:
            raw_parts = variant.split("/")
            parts = [part for part in raw_parts if part]
            # Do not depend on perfectly reproducing every URL parser's dot-segment
            # semantics. A canonical registry tarball path never contains a dot
            # segment; when one appears in a tarball-like URL (raw or encoded),
            # treat every watched identity as censused. The exact-provenance check
            # then rejects that noncanonical URL, regardless of which parser-pop
            # edge case an attacker chose.
            dot_segments = {".", "..", "%2e", ".%2e", "%2e.", "%2e%2e"}
            if "-" in parts and any(part in dot_segments for part in raw_parts):
                out.update(WATCHED_PACKAGES)
            for marker, part in enumerate(parts):
                if part != "-" or marker == 0:
                    continue
                # Use the package-shaped suffix adjacent to every marker, so path
                # padding or a repeated marker cannot launder the advertised identity
                # either. Scoped tarballs carry the scope as the penultimate segment.
                if marker >= 2 and parts[marker - 2].startswith("@"):
                    out.add(parts[marker - 2] + "/" + parts[marker - 1])
                else:
                    out.add(parts[marker - 1])
    return out


def npm_alias_target(spec):
    """Return (package, exact-version-or-None) for an npm: alias spec.

    The dependency KEY is the alias/install path leaf; the target after `npm:` is
    the real package identity. Examples: `npm:string-width@4.2.3` ->
    `("string-width", "4.2.3")`, `npm:@openai/codex@0.159.3-linux-x64` ->
    `("@openai/codex", "0.159.3-linux-x64")`.
    """
    if not isinstance(spec, str) or not spec.startswith("npm:"):
        return None
    body = spec[len("npm:"):]
    if not body:
        return None
    if body.startswith("@"):
        cut = body.rfind("@")
        return (body[:cut], body[cut + 1:] or None) if cut > 0 else (body, None)
    cut = body.find("@")
    return (body[:cut], body[cut + 1:] or None) if cut >= 0 else (body, None)


def npm_aliases(pkgs):
    """Map alias keys to the npm: edges that can install them.

    Values are (target, exact-version-or-None, declaring-entry-key). Peer edges
    are deliberately absent: peerDependencies are host-environment declarations rather than
    dependable install provenance for this entry, so treating one as provenance would let a hand-edit launder a mismatched entry through a
    declaration that cannot produce it.
    """
    aliases = {}
    for declaring_key, meta in pkgs.items():
        if not isinstance(meta, dict):
            continue
        for section in ("dependencies", "devDependencies", "optionalDependencies"):
            for alias, spec in (meta.get(section) or {}).items():
                parsed = npm_alias_target(spec)
                if parsed:
                    aliases.setdefault(alias, []).append((*parsed, declaring_key))
    return aliases


def possible_install_containers(declaring_key):
    """Containers where an edge declared at declaring_key may install.

    npm first tries the declaring package's own node_modules directory, then
    walks upward through package boundaries when hoisting. A root edge can only
    install at the root container; it can never produce a nested copy under an
    unrelated package. This is the reachability check that prevents any stray
    npm: edge elsewhere in the lockfile from laundering a path/meta mismatch.
    """
    if declaring_key == "":
        return {""}
    out = []
    cur = declaring_key
    while cur:
        out.append(cur)
        cur = cur.rsplit("/node_modules/", 1)[0] if "/node_modules/" in cur else ""
    out.append("")
    return set(out)


def alias_edge_can_install(declaring_key, install_key, alias):
    """Whether an edge declared at declaring_key can produce install_key."""
    suffix = "/node_modules/" + alias
    if install_key == "node_modules/" + alias:
        container = ""
    elif install_key.endswith(suffix):
        container = install_key[:-len(suffix)]
    else:
        return False
    return container in possible_install_containers(declaring_key)


def tracked_lockfiles():
    """Every package-lock.json under CWD, minus generated subtrees.

    LOCKS is hardcoded and MIN_LOCKS is a floor, not an equivalence: a sixth
    package-lock.json committed anywhere used to be asserted clean by nobody.
    Filesystem walk (not `git ls-files`) so the suite's fixture trees -- plain
    directories, not git repos -- exercise the same census. node_modules and the
    worktree/.claude dirs are skipped: vendored trees and sibling worktrees are not
    this manifest's business. Two known residuals, accepted for the docstring's
    "committed anywhere" contract: the walk also sees UNTRACKED lockfiles in a
    developer tree (local noise, never a CI false-positive), and the skip set prunes
    by basename at any depth, so a committed e.g. `test/dist/package-lock.json`
    would be invisible -- a deliberately narrow blind spot disclosed here.
    """
    import os
    skip = {".git", ".claude", ".worktrees", "node_modules", ".next", "dist",
            "build", "out", "coverage", ".turbo", ".vercel"}
    found = set()
    for dirpath, dirnames, filenames in os.walk("."):
        dirnames[:] = [d for d in dirnames if d not in skip]
        if "package-lock.json" in filenames:
            found.add(os.path.relpath(os.path.join(dirpath, "package-lock.json")))
    # Union with the TRACKED set when CWD is a repo: the basename skip-set prunes
    # `dist/`/`out/` at any depth, which a committed lockfile could otherwise hide
    # behind (git ignores nothing the suite fixture plants). In the fixture trees --
    # plain dirs -- this arm is absent and the walk carries the census alone.
    import subprocess
    if os.path.exists(".git"):
        out = subprocess.run(["git", "ls-files", "--", "*package-lock.json"],
                             capture_output=True, text=True)
        if out.returncode == 0:
            found |= {l for l in out.stdout.splitlines() if l}
    return found


def read_lockfile(path):
    # Context-managed rather than `json.load(open(path))`: the bare form leaves four
    # lockfile handles open until the interpreter's refcount happens to drop them, which
    # is CPython-specific behaviour rather than a guarantee. Flagged by github-code-quality
    # on this PR.
    with open(path) as fh:
        return json.load(fh)


def main():
    lockfiles = {name: read_lockfile(path) for name, path in LOCKS.items()}
    packages = {name: data["packages"] for name, data in lockfiles.items()}
    failures = []
    checked = 0
    resolved = 0
    print(f"{'manifest':14s} {'package':34s} {'line':>5s} {'required':>10s}  found")
    for manifest, pkg, major, minimum in REQUIRED:
        if manifest not in packages:
            # A row naming a manifest not in LOCKS is an absence assertion over
            # nothing: on a resolved row MIN_RESOLVED catches the mass absence, but on
            # an '(absent)' row nothing backstops the typo. Mirror of the
            # MUST_STAY_ABSENT membership check below.
            failures.append(
                f"{manifest}: REQUIRED row names a manifest not in LOCKS, so its "
                f"floor assertion checks nothing.")
            continue
        found = sorted({
            v["version"] for k, v in packages.get(manifest, {}).items()
            if "node_modules/" in k and entry_name(k, v) == pkg and v.get("version")
            and ver(v["version"])[0] == major
        }, key=ver)
        checked += 1
        if not found:
            # Absent is fine on its own: the major line simply is not installed here.
            # But it must not count toward the floor -- a mistyped package name produces
            # exactly this output, so a floor on `checked` is satisfied by rows that
            # resolved to nothing. Renaming all 17 rows to nonexistent packages exited 0
            # reporting "17 rows clear" before `resolved` existed.
            print(f"{manifest:14s} {pkg:34s} {major:5d} {'>=' + minimum:>10s}  (absent)")
            continue
        resolved += 1
        worst = found[0]
        ok = ver(worst) >= ver(minimum)
        if not ok:
            failures.append(f"{manifest}: {pkg}@{worst} < {minimum}")
        print(f"{manifest:14s} {pkg:34s} {major:5d} {'>=' + minimum:>10s}  {found} "
              f"{'OK' if ok else '*** VULNERABLE ***'}")

    # Anti-vacuity. The floor is an ABSOLUTE constant, not len(REQUIRED): comparing the
    # evaluated count against the table's own length is a tautology that cannot fail, so
    # deleting the table would report "0 rows clear" and exit 0. (Measured -- that mutation
    # survived the first version of this check.)
    MIN_ROWS = 60  # prior 47 + thirteen rows for the 2026-12-02 dependency-security drain
    if len(REQUIRED) < MIN_ROWS:
        failures.append(
            f"the reconciliation table has {len(REQUIRED)} rows, below the TABLE-SIZE floor of {MIN_ROWS}. "
            f"Rows were deleted -- a clean result from this run means nothing.")
    # The floor that matters sits on rows that RESOLVED to a real installed version --
    # the only set that is non-empty in the passing state. `checked` and `len(REQUIRED)`
    # are both populated by construction and cannot detect a row that matches nothing.
    MIN_RESOLVED = 57  # prior 44 + thirteen 2026-12-02 rows (all resolved)
    if resolved < MIN_RESOLVED:
        failures.append(
            f"only {resolved} of {len(REQUIRED)} rows resolved to an installed version, "
            f"below the RESOLVED-ROW floor of {MIN_RESOLVED}. A row that matches nothing prints "
            f"'(absent)' and would otherwise pass -- check for a renamed or mistyped package.")
    # `checked != len(REQUIRED)` used to sit here. It was the exact tautology the MIN_ROWS
    # comment fourteen lines above mocks: `checked` feeds only the success-path summary,
    # which is unreachable once any failure is appended, so it could not fail.
    # MIN_ROWS and MIN_RESOLVED carry the real load.
    for pkg_major, anchor in sorted(FLOOR_ANCHORS.items()):
        pkg, major = pkg_major
        rows = [m for m in REQUIRED if m[1] == pkg and m[2] == major]
        if not rows:
            failures.append(
                f"FLOOR_ANCHORS pins {pkg} line {major} at >={anchor}, but no row covers it. "
                f"The row was deleted or retargeted -- restore it, or drop the anchor "
                f"deliberately and say why.")
            continue
        for manifest, _, _, minimum in rows:
            if ver(minimum) < ver(anchor):
                failures.append(
                    f"{manifest}: the {pkg} line-{major} floor was LOWERED to {minimum!r}, "
                    f"below the anchored {anchor!r}. A floor moves DOWN only when an advisory "
                    f"is withdrawn -- re-derive from the advisory feed and move the anchor in "
                    f"the same commit, or this is a silent re-admission of a patched CVE.")
    uncensused = sorted(tracked_lockfiles() - set(LOCKS.values()))
    if uncensused:
        failures.append(
            f"{len(uncensused)} package-lock.json file(s) exist that LOCKS does not "
            f"read: {uncensused}. MIN_LOCKS is a floor, not an equivalence -- add the "
            f"manifest to LOCKS before its tree can be asserted clean.")
    if len(LOCKS) < MIN_LOCKS:
        failures.append(
            f"only {len(LOCKS)} lockfiles are read, below the MANIFEST floor of {MIN_LOCKS}. A manifest "
            f"was dropped from LOCKS -- its tree is now asserted clear by nobody, which is the "
            f"regression the 'spike' entry was added to close.")

    # THE THRESHOLD, not the count. MIN_ROWS and MIN_RESOLVED both floor how MANY rows
    # exist and resolve; nothing floored the fourth tuple element, which is the only
    # thing the table exists to enforce. Setting all 19 thresholds to "0.0.0" printed a
    # confident clean summary and exited 0. This check is structural rather than a second
    # copy of the table: a row's minimum must sit ON the major line the row declares, so
    # "0.0.0" fails every row whose major is not 0, and a correct table cannot false-fail.
    # It must also be a real patch level -- "7.0.0" on the undici row would clear the
    # major check while admitting every vulnerable 7.x. If a package's true
    # first_patched_version is ever exactly X.0.0, relax this deliberately and say why.
    for manifest, pkg, major, minimum in REQUIRED:
        m = ver(minimum)
        if m[0] != major:
            failures.append(
                f"{manifest}: the {pkg} row declares major line {major} but its minimum "
                f"{minimum!r} is on line {m[0]}. A threshold was zeroed or retargeted -- "
                f"a clean result from this run means nothing.")
        elif m[:3] <= (major, 0, 0):
            failures.append(
                f"{manifest}: the {pkg} row's minimum {minimum!r} is the bare {major}.0.0 "
                f"floor, which admits every vulnerable {major}.x. Encode the advisory's "
                f"first_patched_version.")

    declared = {pkg for _, pkg, _, _ in REQUIRED}
    if declared != WATCHED_PACKAGES:
        failures.append(
            f"the table's package set drifted from WATCHED_PACKAGES: "
            f"missing {sorted(WATCHED_PACKAGES - declared)}, "
            f"unexpected {sorted(declared - WATCHED_PACKAGES)}. A row's package name was "
            f"substituted -- the count floors cannot see that, because a substitution keeps "
            f"the count.")

    # COMPLETENESS. Per-major keying is what lets a watched package carry an unwatched
    # major: a `brace-expansion@1.1.11` nested under a new dependency in web-platform sits
    # below the 1.x floor this table already declares for root, yet no row covers it. So
    # every major of every watched package that is PRESENT must have a row -- otherwise the
    # table's completeness is a coincidence of today's tree rather than an asserted property.
    # WATCHED_PACKAGES rather than a second derivation of the same set: the two were
    # identical by construction, so the recomputation asserted nothing, and the equality
    # check above now pins them together.
    watched = WATCHED_PACKAGES
    covered = {(m, pkg, major) for m, pkg, major, _ in REQUIRED}
    for manifest, data in lockfiles.items():
        lock_version = data.get("lockfileVersion")
        if not isinstance(lock_version, int) or isinstance(lock_version, bool) or lock_version < 2:
            failures.append(
                f"{manifest}: lockfileVersion {lock_version!r} is missing, non-integer, or below 2. "
                f"npm v1 lock semantics can infer bundle membership from sibling inBundle flags, "
                f"so dependency resolved+integrity fields cannot be trusted as fetch provenance.")
    for manifest, pkgs in packages.items():
        # Arborist resolves lock keys as paths; raw-string lookup is not enough.
        # Reject noncanonical spellings and collisions rather than emulating path
        # resolution ambiguously. Skip the root key, whose empty spelling is normal.
        normalized_keys = {}
        malformed_keys = []
        for lock_key in pkgs:
            if lock_key == "":
                continue
            normalized = posixpath.normpath(lock_key)
            segments = lock_key.split("/")
            if lock_key != normalized or any(part in {"", ".", ".."} for part in segments):
                malformed_keys.append(lock_key)
                continue
            prior = normalized_keys.setdefault(normalized, lock_key)
            if prior != lock_key:
                malformed_keys.append(f"{lock_key} (collides with {prior})")
        if malformed_keys:
            failures.append(
                f"{manifest}: noncanonical or colliding lockfile key(s) {malformed_keys}. "
                f"npm/arborist resolves these as paths, so raw-key provenance checks can "
                f"disconnect a child from the parent metadata that governs how it installs.")
            continue
        aliases = npm_aliases(pkgs)
        for key, meta in pkgs.items():
            if "node_modules/" not in key:
                # A file:/link: spec's vendor TARGET sits at a bare path key. Even when
                # it carries a plausible name+version, that version is only the local
                # directory's own package.json claim: there is no registry/integrity
                # provenance a CVE floor can trust. Fail closed for watched packages
                # rather than letting a same-major below-floor copy bypass the version
                # comparison (which intentionally scans resolved node_modules entries).
                if meta.get("name") not in watched or key == "":
                    continue
                failures.append(
                    f"{manifest}: {key} is a file/link vendor target for watched package "
                    f"{meta.get('name')}@{meta.get('version', '<unknown version>')}. Out-of-registry "
                    f"code has no trustworthy semver provenance; vendor through normal lockfile "
                    f"resolution.")
                continue
            path_name = key.split("node_modules/")[-1]
            meta_name = meta.get("name")
            legitimate_alias = False
            if meta_name and meta_name != path_name:
                for target, spec_version, declaring_key in aliases.get(path_name, []):
                    if target != meta_name:
                        continue
                    if spec_version and meta.get("version") != spec_version:
                        continue
                    if alias_edge_can_install(declaring_key, key, path_name):
                        legitimate_alias = True
                        break
            if legitimate_alias:
                # npm's alias shape: the path leaf is the dependency key chosen by the
                # importer, while metadata `name` is the target package tarball. Only the
                # target identity is relevant here. In particular, a reverse alias such as
                # `"minimatch": "npm:unrelated@x"` is not a minimatch installation merely
                # because its install path is named minimatch.
                all_names = {meta_name}
            else:
                all_names = {path_name}
                if meta_name:
                    all_names.add(meta_name)
            resolved_spec_value = meta.get("resolved")
            # `resolved` is not merely a cache hint: npm composes install specs
            # from it. A non-URL spec such as npm:minimatch@x parses as an
            # alias and can fetch a watched registry tarball while carrying no
            # tarball path for the census. Only the spec families npm lockfiles
            # use for transportable code are interpretable here; anything else
            # fails closed for every entry because its fetch semantics are unknown.
            if isinstance(resolved_spec_value, str) and resolved_spec_value:
                spec = re.sub(r"[\t\n\r]", "", resolved_spec_value).strip().lower()
                if spec.startswith("npm:"):
                    alias = npm_alias_target(spec)
                    if alias:
                        all_names.add(alias[0])
                scheme = spec.split(":", 1)[0] if ":" in spec else ""
                schemeless_link = not scheme and meta.get("link") is True
                if not schemeless_link and scheme not in {"http", "https", "file", "link", "workspace", "ssh", "git"} and not scheme.startswith("git+"):
                    failures.append(
                        f"{manifest}: {key} carries unrecognized resolved spec "
                        f"{resolved_spec_value!r}. npm can interpret non-URL resolved values as "
                        f"install specs, so this guard cannot establish what package "
                        f"would be fetched; use registry, file/link/workspace, or git provenance.")
                    continue
            all_names.update(resolved_url_packages(resolved_spec_value))
            hit = all_names & watched
            if hit:
                # npm's bundle test is transitive through both parent nodes and
                # dependency edges, matches aliases by folder name, treats
                # shrinkwrap flags by JavaScript truthiness, and also honors
                # `_hasShrinkwrap`. Reproducing that graph here would invite a
                # parser-semantics arms race, so any watched entry below a
                # container-shaped ancestor fails closed. This is intentionally
                # conservative: the child fields are decorative whenever npm can
                # source the tree from the parent instead.
                def ancestors_of(entry_key):
                    yield ""
                    pieces = entry_key.split("/node_modules/")
                    current = pieces[0]
                    if current != entry_key:
                        yield current
                        for piece in pieces[1:-1]:
                            current += "/node_modules/" + piece
                            yield current

                def js_truthy(value):
                    # JavaScript truthiness differs from Python for empty arrays
                    # and objects: both are truthy in JS. npm uses JS semantics here.
                    return bool(value) or isinstance(value, (list, dict))

                def truthy_container_flags(container_meta):
                    bundled = js_truthy(container_meta.get("inBundle"))
                    shrinkwrapped = (js_truthy(container_meta.get("hasShrinkwrap")) or
                                     js_truthy(container_meta.get("_hasShrinkwrap")))
                    for field in ("bundleDependencies", "bundledDependencies"):
                        value = container_meta.get(field)
                        if value is True or (isinstance(value, list) and value):
                            bundled = True
                    return bundled, shrinkwrapped

                # The entry's own inBundle flag means npm may source it from a
                # parent. Its own bundleDependencies/hasShrinkwrap do NOT make
                # that entry itself decorative: they affect only descendants.
                bundled = js_truthy(meta.get("inBundle"))
                shrinkwrapped = False
                for candidate_key in ancestors_of(key):
                    # Root bundle/shrinkwrap flags do not make root dependencies
                    # inDepBundle; npm still fetches those entries normally.
                    if not candidate_key:
                        continue
                    container_meta = pkgs.get(candidate_key)
                    if not isinstance(container_meta, dict):
                        continue
                    is_bundled, is_shrinkwrapped = truthy_container_flags(container_meta)
                    bundled = bundled or is_bundled
                    shrinkwrapped = shrinkwrapped or is_shrinkwrapped
                if bundled or shrinkwrapped:
                    reason = "a bundleDependencies/inBundle" if bundled else "a hasShrinkwrap"
                    failures.append(
                        f"{manifest}: {key} is watched package(s) {sorted(hit)} inside {reason} "
                        f"tree. npm installs bundled/shrinkwrapped code from the parent tarball, "
                        f"not from this entry's resolved+integrity claims, so version and registry "
                        f"provenance here are unverified; vendor through normal lockfile resolution.")
                    continue
            version_for_provenance = meta.get("version")
            if (hit or legitimate_alias) and version_for_provenance:
                identity = meta_name if legitimate_alias else entry_name(key, meta)
                leaf = identity.split("/")[-1]
                expected = (f"https://registry.npmjs.org/{identity}/-/"
                            f"{leaf}-{version_for_provenance}.tgz")
                if meta.get("resolved") != expected or not meta.get("integrity"):
                    failures.append(
                        f"{manifest}: {key} (name {identity})@{version_for_provenance} lacks "
                        f"exact registry.npmjs.org tarball plus integrity provenance for that "
                        f"name and version. file:, git:, mirrors, and URL/metadata mismatches "
                        f"carry only their own version claim; vendor through normal lockfile "
                        f"resolution.")
                    continue
            if not hit:
                continue
            if len(all_names) > 1:
                # A mismatch that no npm: edge explains is not alias semantics. npm's
                # lockfile format carries the real package in metadata `name`, so this
                # shape means a malformed or hand-edited entry; it can hide a watched
                # package behind either a foreign or another watched name.
                failures.append(
                    f"{manifest}: {key} has path/meta name disagreement "
                    f"{sorted(all_names)} with no matching npm: alias edge -- a hand-edit "
                    f"can hide a watched package from the census.")
                continue
            # At this point the entry has exactly one candidate identity. A legitimate
            # npm: alias was reduced to its metadata target above; every other
            # path/meta disagreement already failed closed, so there is no separate
            # path-vs-entry-name branch left to reach.
            name = entry_name(key, meta)
            version = meta.get("version")
            if not version:
                failures.append(
                    f"{manifest}: {key} (name {name}) carries no 'version' -- a "
                    f"file:/link:/workspace: spec installs code no floor or sweep can "
                    f"see; vendor through normal lockfile resolution.")
                continue
            major = ver(version)[0]
            if (manifest, name, major) not in covered:
                failures.append(
                    f"{manifest}: {name}@{version} is present on major line {major}, which no "
                    f"row covers. Add ({manifest!r}, {name!r}, {major}, '<patched>') to the "
                    f"table or confirm the major is not affected.")
    if len(MUST_STAY_ABSENT) < MIN_ABSENT:
        failures.append(
            f"MUST_STAY_ABSENT has {len(MUST_STAY_ABSENT)} row(s), below the floor of "
            f"{MIN_ABSENT}. A discharged advisory's ratchet was deleted; an absence "
            f"assertion over an empty list passes while checking nothing.")
    anchor_manifest, anchor_path = ABSENT_PATH_ANCHOR
    if anchor_manifest not in packages or anchor_path not in packages[anchor_manifest]:
        failures.append(
            f"{anchor_manifest}: {anchor_path} is not installed, so every MUST_STAY_ABSENT "
            f"row below it is trivially absent and asserts nothing. Re-derive the paths "
            f"against the current tree before trusting this gate.")
    for manifest, pkg, path in MUST_STAY_ABSENT:
        if manifest not in packages:
            # A row naming a manifest not in LOCKS is an absence assertion over
            # nothing -- fail loudly, the same reason MIN_ABSENT exists and the
            # REQUIRED loop now carries the same membership check (on its absent
            # rows a mistyped manifest was previously green forever).
            failures.append(
                f"{manifest}: MUST_STAY_ABSENT row names a manifest not in LOCKS, "
                f"so its absence assertion checks nothing.")
            continue
        if path in packages[manifest]:
            failures.append(
                f"{manifest}: {path} is back at "
                f"{packages[manifest][path].get('version', '<unknown version>')}. The {pkg} advisory was "
                f"discharged (#7591) on the grounds that next 16 no longer vendors this nested copy. "
                f"A re-vendored copy is NOT covered by the top-level row: re-derive the advisory "
                f"against this path before removing this line.")

    print()
    if failures:
        print("DRAIN ASSERTION FAILED:")
        for f in failures:
            print("  -", f)
        return 1
    print(f"drain assertion: {checked} rows evaluated, {resolved} resolved to an installed "
          f"version (floor {MIN_RESOLVED}), across {len(LOCKS)} manifests; "
          f"{len(MUST_STAY_ABSENT)} discharged advisories confirmed absent as nested copies.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
