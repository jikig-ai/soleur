import { describe, it, expect } from "vitest";
import { existsSync, readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import { parse as parseYaml } from "yaml";

// Drift guard (#4964): the `likec4` CLI preinstalled in the Dockerfile MUST be
// pinned to the SAME version as the client renderer `@likec4/core` /
// `@likec4/diagram`. The CLI's `export json` schema must match what
// `LikeC4Model.create` consumes — a mismatched CLI silently emits a drifted
// schema and the rendered diagram breaks. The CLI is a Dockerfile global (not a
// package.json dep, to preserve lockfile parity), so tsc/lockfile checks cannot
// catch this coupling — only this source-read parity test can.
const ROOT = path.resolve(__dirname, "..");
// Repo root — the regen script + CI workflow that ALSO pin likec4 live here,
// outside apps/web-platform.
const REPO_ROOT = path.resolve(ROOT, "..", "..");

function read(rel: string): string {
  return readFileSync(path.join(ROOT, rel), "utf8");
}

function readRepo(rel: string): string {
  return readFileSync(path.join(REPO_ROOT, rel), "utf8");
}

// ---------------------------------------------------------------------------
// Dependency-tree pin (#9300). Pinning `likec4@<version>` pins ONE package; its
// ~190-node transitive tree resolves to the newest releases at run time, and
// npm's CDN can 404 a tarball published minutes earlier. Every place CI resolves
// that tree therefore carries `--before=<D>` too, and (version, D) is a pair.
// `checkLikec4Pins` is the single scanner: the real-file test asserts it returns
// [], and the string-fed self-test below asserts mutated input does not.
// ---------------------------------------------------------------------------
interface Likec4PinFiles {
  ci: string;
  monitor: string;
  renderSh: string;
  genTs: string;
  lib: string;
  // The release image resolves the same tree: the Dockerfile `cli-tools` stage.
  dockerfile: string;
}

// SCOPE. These guards catch honest drift: a bump that forgets a site, a flag dropped in an edit, an install added
// in a spelling nobody scans. They are text scanners over files an author can rewrite, so they are not a control
// against someone who writes a command to evade them (a quoted ` # `, an `echo` of the install); that boundary is
// review plus `pull_request` semantics (ADR-191, 2026-10-04 amendment).
// The one accepted spelling of the likec4 global install (without the Dockerfile's `RUN `). Anchored: an extra
// package, `|| true`, a later `--before=` (npm takes the LAST), `--ignore-scripts=false` or a decoy flag all fail.
const LIKEC4_CMD = "npm install -g likec4@\\d+\\.\\d+\\.\\d+ --before=\\d{4}-\\d{2}-\\d{2} --ignore-scripts";
const LIKEC4_CMD_RE = new RegExp(`^${LIKEC4_CMD}$`);
const MIN_DATE_AGE_DAYS = 3;
const DAY_MS = 86_400_000;
// A date-only `--before` is midnight UTC and EXCLUSIVE, so the date must be the day AFTER the
// version's publish day (a version published 2026-09-28T17:11Z needs 2026-09-29 or later).
const BUMP_HINT =
  "Bump procedure: see BUMPING LIKEC4 in plugins/soleur/scripts/render-c4-model.sh " +
  "(date = the day AFTER the version's publish day, and >= 3 days old: `npm view likec4@<version> time --json`).";

/**
 * Drop whole-line `#`, `//` and block-comment lines, then trailing comments, so prose quoting a
 * command (or a decoy flag after it) is not a site. A trailing `#` comment starts at any `#` that
 * follows whitespace, with or without a space after it (the shell treats `x #--flag` as a comment).
 * A line starting `*)` (a shell case arm) is code, not a block-comment continuation. Backslash
 * continuations are joined first, so a command split across physical lines is read as the one command
 * the shell runs.
 */
const WHOLE_LINE_COMMENT = /^\s*(#|\/\/|\/\*|\*(\s|$|\/))/;

/** Join backslash continuations line by line; a comment line never continues onto the next line. */
function joinContinuations(src: string): string {
  const lines = src.split("\n");
  const out: string[] = [];
  for (let i = 0; i < lines.length; i++) {
    let l = lines[i];
    while (!WHOLE_LINE_COMMENT.test(l) && /\\\s*$/.test(l) && i + 1 < lines.length) {
      l = `${l.replace(/[ \t]*\\\s*$/, "")} ${lines[++i].trim()}`;
    }
    out.push(l);
  }
  return out.join("\n");
}

function stripComments(src: string): string {
  return joinContinuations(src)
    .split("\n")
    .filter((l) => !WHOLE_LINE_COMMENT.test(l))
    .map((l) => l.replace(/(?<=\S)\s+#.*$/, "").replace(/(?<=\S)\s+\/\/\s.*$/, ""))
    .join("\n");
}

/** Every non-comment `npm install -g likec4@<digit…>` command line, derived — never a fixed count. */
function extractInstallLines(src: string): string[] {
  return stripComments(src)
    .split("\n")
    .filter((l) => /npm install -g likec4@[0-9]/.test(l));
}

function exportJsonLines(src: string, needle: RegExp): string[] {
  return stripComments(src)
    .split("\n")
    .filter((l) => needle.test(l));
}

function checkLikec4Pins(files: Likec4PinFiles, now: Date): string[] {
  if (Number.isNaN(now.getTime())) throw new Error("checkLikec4Pins: invalid `now`");
  const violations: string[] = [];
  const dates = new Set<string>();

  // Workflows and the Dockerfile: EVERY install line must carry the flag (a first-match read
  // misses the 2nd). The Dockerfile additionally must hold exactly one (checked below).
  let sites = 0;
  for (const [name, src] of [
    [".github/workflows/ci.yml", files.ci],
    [".github/workflows/main-health-monitor.yml", files.monitor],
    ["apps/web-platform/Dockerfile", files.dockerfile],
  ] as const) {
    const lines = extractInstallLines(src);
    sites += lines.length;
    // The image carries the tree once, in the `cli-tools` stage; a second (even compliant)
    // install is a second resolution site nobody asked for. Message kept distinct from the
    // "no --before" one so deleting this check cannot hide behind the missing-flag message.
    if (name === "apps/web-platform/Dockerfile" && lines.length > 1) {
      violations.push(`${name}: expected exactly one non-comment \`npm install -g likec4@\` line, found ${lines.length}`);
    }
    // Census: a resolution spelled any other way (`npm i -g`, `--global`, `npx`) is not
    // discovered by extractInstallLines, so it must not exist undetected.
    const census = stripComments(src)
      .split("\n")
      .filter((l) => /likec4@[0-9]/.test(l) && /\b(npm|npx|pnpm|bunx|yarn)\b/.test(l));
    for (const l of census) {
      if (!lines.includes(l)) violations.push(`${name}: unrecognised likec4 resolution (use the pinned \`npm install -g likec4@<v> --before=<date>\` form): ${l.trim()}`);
    }
    if (lines.length === 0) violations.push(`${name}: no non-comment \`npm install -g likec4@\` line found`);
    lines.forEach((l, i) => {
      const m = l.match(/--before=(\S+)/);
      if (!m) violations.push(`${name}: install line #${i + 1} has no --before=<date>: ${l.trim()}`);
      else dates.add(m[1]);
      // The tests run the binary a scripts-off install produces, so the shipped one must be the same.
      if (!/(^|\s)--ignore-scripts(\s|$)/.test(l)) violations.push(`${name}: install line #${i + 1} has no --ignore-scripts: ${l.trim()}`);
      if (!LIKEC4_CMD_RE.test(l.trim().replace(/^(?:RUN|-\s+run:|run:)\s+/, ""))) {
        violations.push(`${name}: install line #${i + 1} is not exactly \`npm install -g likec4@<x.y.z> --before=<date> --ignore-scripts\`: ${l.trim()}`);
      }
    });
  }

  // render-c4-model.sh: the single `export json` line must use the declared date.
  // `--ignore-scripts` distinguishes the real invocation from the human copy-paste hint echoes.
  const renderExport = exportJsonLines(files.renderSh, /--ignore-scripts.*export json/);
  sites += renderExport.length;
  if (renderExport.length !== 1) {
    violations.push(`render-c4-model.sh: expected exactly one non-comment \`export json\` line, found ${renderExport.length}`);
  } else if (!/--before="\$\{LIKEC4_BEFORE\}"(\s|$)/.test(renderExport[0])) {
    violations.push(`render-c4-model.sh: the \`export json\` line does not pass --before=LIKEC4_BEFORE: ${renderExport[0].trim()}`);
  }
  const shDecl = stripComments(files.renderSh).match(/^LIKEC4_BEFORE="([^"]*)"/m);
  if (!shDecl) violations.push('render-c4-model.sh: no LIKEC4_BEFORE="<date>" declaration');
  else dates.add(shDecl[1]);

  // generate-c4-from-components.ts: the `export json` argv line must pass the constant.
  const tsExport = exportJsonLines(files.genTs, /"export",\s*"json"/);
  sites += tsExport.length;
  if (tsExport.length !== 1) {
    violations.push(`generate-c4-from-components.ts: expected exactly one non-comment "export","json" argv line, found ${tsExport.length}`);
  } else if (!/--before=\$\{LIKEC4_BEFORE\}[`\s,\]]/.test(tsExport[0])) {
    violations.push(`generate-c4-from-components.ts: the export json argv line does not pass --before=\${LIKEC4_BEFORE}: ${tsExport[0].trim()}`);
  }
  if (tsExport.length === 1 && !/"--ignore-scripts"/.test(tsExport[0])) {
    violations.push(`generate-c4-from-components.ts: the export json argv line has no "--ignore-scripts": ${tsExport[0].trim()}`);
  }
  const libDecl = stripComments(files.lib).match(/export const LIKEC4_BEFORE = "([^"]*)"/);
  if (!libDecl) violations.push('c4-from-components.ts: no `export const LIKEC4_BEFORE = "<date>"`');
  else dates.add(libDecl[1]);

  if (sites === 0) violations.push("examined 0 likec4 resolution sites — the guard is not looking at anything");

  if (dates.size > 1) {
    violations.push(`--before dates differ across sites: ${[...dates].sort().join(", ")}. ${BUMP_HINT}`);
  }
  for (const d of dates) {
    const parsed = /^\d{4}-\d{2}-\d{2}$/.test(d) ? Date.parse(`${d}T00:00:00Z`) : NaN;
    // Round-trip: Date.parse rolls 2026-02-31 over to 03-03.
    const t = !Number.isNaN(parsed) && new Date(parsed).toISOString().slice(0, 10) === d ? parsed : NaN;
    if (Number.isNaN(t)) violations.push(`--before date "${d}" is not a valid YYYY-MM-DD date`);
    else if (now.getTime() - t < MIN_DATE_AGE_DAYS * DAY_MS) {
      violations.push(`--before date ${d} is younger than ${MIN_DATE_AGE_DAYS} days (UTC); a fresh cutoff re-admits CDN-lag tarballs. ${BUMP_HINT}`);
    }
  }
  return violations;
}

// ---------------------------------------------------------------------------
// Image structure. The release builds the default (last) Dockerfile target, `runner`.
// The three global CLI installs live in the `cli-tools` ancestor stage so that `web-platform-build`
// can build exactly them per pull request (about a minute, npm registry only) instead of a full
// runner build (apt, gh's release page and the Playwright CDN inside a required aggregate). That
// only stands in for "builds the runner stage" while these facts hold, so they are pinned here as
// a pure function over strings (the mutation rows below feed it fixtures, never live files).
// ---------------------------------------------------------------------------
interface Stage {
  name: string;
  from: string;
  body: string;
}

/**
 * Dockerfile LOGICAL lines: whole-line `#` comments dropped (a `#` mid-line is NOT a Dockerfile comment, it
 * reaches the shell), backslash continuations joined. What the builder parses, not the physical text.
 */
function dockerfileLines(src: string): string[] {
  const out: string[] = [];
  let cur = "";
  for (const raw of src.split("\n")) {
    if (/^\s*#/.test(raw)) continue; // Docker drops comment lines even inside a continuation
    if (cur && raw.trim() === "") continue; // ...and skips blank lines inside one
    const cont = /\\\s*$/.test(raw);
    cur = `${cur}${cur ? " " : ""}${raw.replace(/\\\s*$/, "").trim()}`;
    if (!cont) {
      if (cur) out.push(cur);
      cur = "";
    }
  }
  if (cur) out.push(cur);
  return out;
}

function splitStages(dockerfile: string): Stage[] {
  const stages: Stage[] = [];
  for (const line of dockerfileLines(dockerfile)) {
    const m = line.match(/^FROM\s+(\S+)(?:\s+AS\s+(\S+))?\s*$/i);
    if (m) stages.push({ name: m[2] ?? "", from: m[1], body: "" });
    else if (stages.length > 0) stages[stages.length - 1].body += `${line}\n`;
  }
  return stages;
}

// The node base comes from mirror.gcr.io, never bare Docker Hub (#14288). Rotation: knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md
const NODE_DIGEST_FROM = /^mirror\.gcr\.io\/library\/node:[^@\s]+@sha256:[0-9a-f]{64}$/;
// Each `cli-tools` line must be EXACTLY one of these: an extra package, `|| true`, an `ENV NPM_CONFIG_*`,
// a `COPY` or a backslash continuation would resolve (or change resolution) in a stage the PR-time
// build runs but nothing else inspects. claude-code keeps lifecycle scripts (its postinstall places the
// native binary) and takes no `--before` (its tree is exact-pinned); likec4 and vitest take both flags.
const CLAUDE_RUN = /^RUN npm install -g @anthropic-ai\/claude-code@\d+\.\d+\.\d+$/;
const LIKEC4_RUN = new RegExp(`^RUN ${LIKEC4_CMD}$`);
// vitest rides the same install convention for the report-only canary isolation probe (#2640);
// the pin-vs-lockfile parity is pinned separately by `dockerfile-vitest-version-pin.test.ts`.
const VITEST_RUN = /^RUN npm install -g vitest@\d+\.\d+\.\d+ --before=\d{4}-\d{2}-\d{2} --ignore-scripts$/;
// opencode rides a SHA256-verified GitHub release asset instead of an npm global install (no
// exact-pinned npm tarball exists for its 2.x line); the version/sha pins are ARG lines whose
// agreement with server/opencode-route-config.ts is pinned by opencode-binary-pin.test.ts.
const OPENCODE_VERSION_ARG = /^ARG OPENCODE_VERSION=\d+\.\d+\.\d+$/;
const OPENCODE_SHA256_ARG = /^ARG OPENCODE_SHA256=[0-9a-f]{64}$/;
const OPENCODE_RUN = /^RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates && curl -fsSL "https:\/\/github\.com\/anomalyco\/opencode\/releases\/download\/v\$\{OPENCODE_VERSION\}\/opencode-linux-x64\.tar\.gz" -o \/tmp\/opencode\.tar\.gz && echo "\$\{OPENCODE_SHA256\} {2}\/tmp\/opencode\.tar\.gz" \| sha256sum -c - && mkdir -p \/tmp\/opencode-extract && tar -xzf \/tmp\/opencode\.tar\.gz -C \/tmp\/opencode-extract && install -m 0755 \/tmp\/opencode-extract\/opencode \/usr\/local\/bin\/opencode && rm -rf \/tmp\/opencode\.tar\.gz \/tmp\/opencode-extract \/var\/lib\/apt\/lists\/\* && opencode --version \| grep -F "v\$\{OPENCODE_VERSION\}"$/;
// `runner` inherits all three installs. The only other registry resolutions it may run are these exact lines; a line
// naming a package manager (or NPM_CONFIG_*) that is not one of them is refused, because the spellings of a
// global install are unbounded and an allowlist over logical lines is not.
const PACKAGE_MANAGER = /\b(?:npm|npx|pnpm|yarn|bunx?|corepack)(?![a-z])/i;
// The ADR-276 S2 (#9512) condition every gated ci.yml job carries; scripts/ci-push-dedupe.test.sh pins the same string against ci.yml.
const PUSH_DEDUPE_IF = "${{ !cancelled() && (github.event_name == 'merge_group' || github.event_name != 'push' || needs.push-dedupe.outputs.elide != 'true') }}";
// ADR-276 S3 (#9728): the five heavy jobs (test-webplat, test-webplat-mutations and test-scripts carry the likec4 install) append
// the draft-light clause to that condition; scripts/ci-draft-light.test.sh pins the same string against ci.yml.
// web-platform-build does NOT take it.
const DRAFT_LIGHT_IF = PUSH_DEDUPE_IF.replace(" }}", " && needs.draft-light.outputs.light != 'true' }}");
// ADR-276 S4 (#9729, PR B) — RETIRED 2026-11-09 (the NO-GO ruling): the PR-affected skip term and its lever are
// gone. test-webplat's `if:` is the draft-light condition plus the oracle-lane conjunct below. The retired term's
// spelling is kept ONLY as a refusal fixture below — scripts/ci-push-dedupe.test.sh's zero-reference census pins
// that no `needs.pr-selection` read can reappear anywhere in ci.yml.
const RETIRED_PR_AFFECTED_WEBPLAT_IF = DRAFT_LIGHT_IF.replace(" }}", " && !(github.event_name == 'pull_request' && needs.pr-selection.outputs.active == 'true' && needs.pr-selection.outputs.head_sha != '' && needs.pr-selection.outputs.head_sha == github.event.pull_request.head.sha && contains(format(',{0},', needs.pr-selection.outputs.skip_legs), ',test-webplat,')) }}");
// ADR-276 oracle-only lane (#12156, amendment): the six lane-gated legs append ONE more `!(…)` conjunct after every
// earlier term — event disjunct covering pull_request AND merge_group, `active == 'true'`, head_sha non-empty, head
// bound to either event's sha, and membership in `oracle-selection`'s `skip_legs` list — and add `oracle-selection`
// to `needs:`. The term is inert while `CI_ORACLE_LANE` is unset and while `ORACLE_LANE_LOCKED=1` is set in the
// job's environment (the dark-mode revert path — unwired today; the committed lock literal was removed by the
// activation PR);
// scripts/ci-push-dedupe.test.sh pins the same conjunct via or_term() against ci.yml, so the sanctioned
// spelling lives in exactly one place per harness.
const ORACLE_LANE_TERM = (leg: string): string =>
  ` && !((github.event_name == 'pull_request' || github.event_name == 'merge_group') && needs.oracle-selection.outputs.active == 'true' && needs.oracle-selection.outputs.head_sha != '' && needs.oracle-selection.outputs.head_sha == (github.event.pull_request.head.sha || github.event.merge_group.head_sha) && contains(format(',{0},', needs.oracle-selection.outputs.skip_legs), ',${leg},'))`;
const ORACLE_WEBPLAT_IF = DRAFT_LIGHT_IF.replace(" }}", `${ORACLE_LANE_TERM("test-webplat")} }}`);
const ORACLE_SCRIPTS_IF = DRAFT_LIGHT_IF.replace(" }}", `${ORACLE_LANE_TERM("test-scripts")} }}`);
const ORACLE_MUT_IF = DRAFT_LIGHT_IF.replace(" }}", `${ORACLE_LANE_TERM("test-webplat-mutations")} }}`);
const ORACLE_BUILD_IF = PUSH_DEDUPE_IF.replace(" }}", `${ORACLE_LANE_TERM("web-platform-build")} }}`);
const RUNNER_PM_ALLOWED = [/^RUN npm ci --omit=dev$/, /^RUN npx playwright@\S+ install --with-deps chromium$/];
// PR-3b2 of #11637 (CTO R17): the injector bake adds two stages between `builder` and `cli-tools`: an empty
// `egress-injector` placeholder (FROM scratch; the release and measure builds replace it with a named build context
// holding only the fetched binary) and `egress-injector-verified` (the pinned node base, re-checking the sha256).
// `runner` takes exactly one line from them. The bake's own content is pinned by the image-pin test under test/infra/.
const STAGE_ORDER = "deps,builder,egress-injector,egress-injector-verified,cli-tools,runner";
const RUNNER_INJECTOR_COPY = "COPY --from=egress-injector-verified --chown=0:0 --chmod=0755 /out/egress-injector /app/bin/egress-injector";

function checkImageStructure(dockerfile: string, ci: string): string[] {
  const violations: string[] = [];
  // A parser directive swaps the frontend image or the escape character for every line below it.
  if (/^\s*#\s*(syntax|escape)\s*=/im.test(dockerfile)) {
    violations.push("Dockerfile: a `# syntax=` / `# escape=` parser directive is not allowed (it changes how every line parses)");
  }
  const stages = splitStages(dockerfile);
  const names = stages.map((s) => s.name);
  if (names.join(",") !== STAGE_ORDER) {
    violations.push(`Dockerfile: expected stages ${STAGE_ORDER} in that order, found [${names.join(",")}]`);
    return violations;
  }
  const [, , injector, verified, cliTools, runner] = stages;
  if (injector.from !== "scratch" || injector.body.trim() !== "") {
    violations.push(`Dockerfile: \`egress-injector\` must be an empty FROM scratch placeholder, found FROM ${injector.from}`);
  }
  if (verified.from !== stages[0].from) {
    violations.push(`Dockerfile: \`egress-injector-verified\` must use the same pinned base as \`deps\`, found FROM ${verified.from}`);
  }
  // `cli-tools` is built from the pinned base image, NOT from `builder`: the builder declares the
  // SENTRY_AUTH_TOKEN build ARGs, which a stage inheriting from it would carry.
  if (!NODE_DIGEST_FROM.test(cliTools.from)) {
    violations.push(
      `Dockerfile: \`cli-tools\` must be FROM the pinned node base digest (never builder), found FROM ${cliTools.from}. Expected: mirror.gcr.io/library/node:<tag>@sha256:<64hex>. Fix: make it a FROM of the mirror-pinned node base (the mirror.gcr.io/library/ prefix, a tag, and an @sha256 digest), the same reference as \`deps\`; do not loosen this test. Rotation: knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md`,
    );
  } else if (cliTools.from !== stages[0].from) {
    // runner inherits its node runtime from cli-tools, so a base bumped only in `deps` would ship unnoticed.
    violations.push(`Dockerfile: \`cli-tools\` must use the same pinned base as \`deps\`, found FROM ${cliTools.from} versus ${stages[0].from}`);
  }
  const bodyLines = cliTools.body.split("\n").map((l) => l.trim()).filter(Boolean);
  const claude = bodyLines.filter((l) => CLAUDE_RUN.test(l));
  const likec4 = bodyLines.filter((l) => LIKEC4_RUN.test(l));
  const vitest = bodyLines.filter((l) => VITEST_RUN.test(l));
  const opencode = bodyLines.filter((l) => OPENCODE_RUN.test(l));
  for (const l of bodyLines) {
    if (!CLAUDE_RUN.test(l) && !LIKEC4_RUN.test(l) && !VITEST_RUN.test(l) && !OPENCODE_RUN.test(l) && !OPENCODE_VERSION_ARG.test(l) && !OPENCODE_SHA256_ARG.test(l)) violations.push(`Dockerfile: \`cli-tools\` may hold only the pinned global installs, found: ${l}`);
  }
  if (likec4.length !== 1) violations.push(`Dockerfile: \`cli-tools\` must hold exactly one likec4 install, found ${likec4.length}`);
  if (claude.length !== 1) violations.push(`Dockerfile: \`cli-tools\` must hold exactly one claude-code install, found ${claude.length}`);
  if (vitest.length !== 1) violations.push(`Dockerfile: \`cli-tools\` must hold exactly one vitest install, found ${vitest.length}`);
  if (opencode.length !== 1) violations.push(`Dockerfile: \`cli-tools\` must hold exactly one opencode install, found ${opencode.length}`);
  for (const l of runner.body.split("\n").map((x) => x.trim()).filter(Boolean)) {
    if (PACKAGE_MANAGER.test(l) && !RUNNER_PM_ALLOWED.some((re) => re.test(l))) {
      violations.push(`Dockerfile: \`runner\` may use a package manager only in its two known lines (npm ci --omit=dev, the pinned playwright install), found: ${l}`);
    }
    if (/^(?:COPY|ADD)\b.*--from=(?!builder(?:\s|$))/i.test(l) && l !== RUNNER_INJECTOR_COPY) {
      violations.push(`Dockerfile: \`runner\` may COPY --from only the builder stage (plus the one exact injector line), found: ${l}`);
    }
  }
  // The stage-name check above fixes `runner` as the last stage, which is the release's default target.
  if (runner.from !== "cli-tools") violations.push(`Dockerfile: \`runner\` must be FROM cli-tools, found FROM ${runner.from}`);

  // ci.yml: exactly one step builds the stage, as one object (a commented-out or split step is not one).
  type Step = { uses?: string; if?: unknown; "continue-on-error"?: unknown; with?: Record<string, unknown> } & Record<string, unknown>;
  type Job = { steps?: Step[]; if?: unknown; needs?: unknown; "continue-on-error"?: unknown; "runs-on"?: unknown };
  let doc: { jobs?: Record<string, Job> };
  try {
    doc = parseYaml(ci) as typeof doc;
  } catch (e) {
    violations.push(`ci.yml: not parseable YAML: ${(e as Error).message}`);
    return violations;
  }
  const job = doc?.jobs?.["web-platform-build"];
  // A job-level `continue-on-error` or `if` silences BOTH build steps while the step-level checks stay green.
  // The sanctioned pairs are exactly two: ADR-276 S2 (#9512) `needs: [push-dedupe]` plus the exact PUSH_DEDUPE_IF
  // condition, and the ADR-276 oracle-lane pair (#12156) `needs: [push-dedupe, oracle-selection]` plus the exact
  // ORACLE_BUILD_IF condition — the oracle conjunct reads needs.oracle-selection.outputs.*, so the `if:` is only
  // valid WITH the extra need, and a need that skips its job unconditionally is itself a silent-skip. Anything
  // else (a different condition, a different `needs`, a crossed pair) is still refused.
  const needsJoin = Array.isArray(job?.needs) ? job.needs.join(",") : "";
  const buildPairOk =
    (needsJoin === "push-dedupe" && job?.if === PUSH_DEDUPE_IF) ||
    (needsJoin === "push-dedupe,oracle-selection" && job?.if === ORACLE_BUILD_IF);
  for (const k of Object.keys(job ?? {})) {
    if (k === "continue-on-error") violations.push("ci.yml: web-platform-build must not set job-level continue-on-error (the cli-tools gate would go green on failure)");
    else if (k === "if") {
      if (!buildPairOk) violations.push("ci.yml: web-platform-build must not be conditional at job level");
    } else if (k === "needs") {
      const needsShapeOk = needsJoin === "push-dedupe" || (needsJoin === "push-dedupe,oracle-selection" && job?.if === ORACLE_BUILD_IF);
      if (!needsShapeOk) violations.push(`ci.yml: web-platform-build sets unexpected job key needs (only timeout-minutes, runs-on, steps, and the ADR-276 S2 pair needs: [push-dedupe] with its exact if:, or the ADR-276 oracle-lane pair needs: [push-dedupe, oracle-selection] with the exact oracle-lane if:)`);
    } else if (!["timeout-minutes", "runs-on", "steps"].includes(k)) violations.push(`ci.yml: web-platform-build sets unexpected job key ${k} (only timeout-minutes, runs-on, steps)`);
  }
  if (job && "runs-on" in job && !(typeof job["runs-on"] === "string" && /^ubuntu-/.test(job["runs-on"]))) {
    violations.push(`ci.yml: web-platform-build must run on a GitHub-hosted ubuntu runner, found ${JSON.stringify(job["runs-on"])}`);
  }
  const steps = job?.steps ?? [];
  const built = steps.filter(
    (s) => typeof s.uses === "string" && s.uses.startsWith("docker/build-push-action@") && s.with?.target === "cli-tools",
  );
  if (built.length !== 1) {
    violations.push(`ci.yml: web-platform-build must carry exactly one docker/build-push-action step with target: cli-tools, found ${built.length}`);
    return violations;
  }
  const step = built[0];
  // The action runs in the runner process with the job's token: pin it to a commit, not a movable ref.
  if (!/^docker\/build-push-action@[0-9a-f]{40}$/.test(step.uses ?? "")) {
    violations.push(`ci.yml: the cli-tools step must use docker/build-push-action pinned to a full commit SHA, found ${String(step.uses)}`);
  }
  const w = step.with ?? {};
  if (w["no-cache"] !== true) violations.push("ci.yml: the cli-tools step must set no-cache: true (a cache hit would pass without resolving against the registry)");
  if (w.push !== false) violations.push("ci.yml: the cli-tools step must set push: false");
  if (w.load !== false) violations.push("ci.yml: the cli-tools step must set load: false");
  if ("if" in step) violations.push("ci.yml: the cli-tools step must not be conditional (`if:`)");
  if ("continue-on-error" in step) violations.push("ci.yml: the cli-tools step must not set continue-on-error");
  // Allowlists, not denylists: `ssh`, `secret-envs`, `github-token`, `build-contexts`, `file`, `platforms` and
  // whatever the action grows next are all refused by default.
  if (w.context !== "apps/web-platform") violations.push(`ci.yml: the cli-tools step must build the apps/web-platform context, found ${String(w.context)}`);
  for (const k of Object.keys(w)) {
    if (!["context", "target", "push", "load", "no-cache"].includes(k)) {
      violations.push(`ci.yml: the cli-tools step must be secret-free and cache-free; it sets with.${k}`);
    }
  }
  for (const k of Object.keys(step)) {
    if (!["name", "timeout-minutes", "uses", "with", "if", "continue-on-error"].includes(k)) {
      violations.push(`ci.yml: the cli-tools step sets unexpected key ${k} (only name, timeout-minutes, uses, with)`);
    }
  }
  return violations;
}

// The install steps themselves: exactly one in each job that has a PATH or npx-cache consumer of likec4, and
// none conditional or non-blocking. Parsed per job, so moving an install between jobs changes the answer
// (a file-wide count would not), and an `if: false` step is not mistaken for an install.
// test-webplat-mutations is on the list not because it renders or freshness-checks
// C4 but because #12626 deliberately mirrors the webplat legs' likec4/bwrap preamble —
// a preamble difference must never read as a battery defect.
const CI_LIKEC4_JOBS = ["test-scripts", "test-webplat", "test-webplat-mutations"];
// Post-#9410 the monitor is sharded into ci.yml's leg topology; its likec4
// hosts are the same three legs (the two C4 consumers plus the mutations leg).
const MONITOR_LIKEC4_JOBS = ["test-scripts", "test-webplat", "test-webplat-mutations"];
function checkLikec4InstallJobs(src: string, name: string, expected: string[]): string[] {
  type S = { run?: unknown; if?: unknown; "continue-on-error"?: unknown };
  let doc: { jobs?: Record<string, { steps?: S[]; if?: unknown; "continue-on-error"?: unknown }> };
  try {
    doc = parseYaml(src) as typeof doc;
  } catch (e) {
    return [`${name}: not parseable YAML: ${(e as Error).message}`];
  }
  const violations: string[] = [];
  const found: string[] = [];
  for (const [jobId, job] of Object.entries(doc?.jobs ?? {})) {
    for (const s of job?.steps ?? []) {
      if (typeof s.run !== "string" || extractInstallLines(s.run).length === 0) continue;
      found.push(jobId);
      // A job-level `if` or `continue-on-error` skips or masks every step in it, install included.
      // Exceptions, exact strings only: the ADR-276 S2 (#9512) condition and its S3 draft-light append (any job),
      // and the ADR-276 oracle-lane conjunct (#12156) on the three likec4-hosting legs it is spelled for —
      // ORACLE_WEBPLAT_IF on test-webplat, ORACLE_SCRIPTS_IF on test-scripts, ORACLE_MUT_IF on
      // test-webplat-mutations. An oracle-shaped condition on any other job is still refused; the retired
      // S4 PR-affected term is refused like any other conditional.
      if (
        ("if" in job &&
          job.if !== PUSH_DEDUPE_IF &&
          job.if !== DRAFT_LIGHT_IF &&
          !(jobId === "test-webplat" && job.if === ORACLE_WEBPLAT_IF) &&
          !(jobId === "test-scripts" && job.if === ORACLE_SCRIPTS_IF) &&
          !(jobId === "test-webplat-mutations" && job.if === ORACLE_MUT_IF)) ||
        "continue-on-error" in job
      )
        violations.push(`${name}: job ${jobId} carries the likec4 install and must not be conditional or non-blocking at job level`);
      const mutationApplicabilityIf = "steps.detect.outputs.run_battery != 'false'";
      if (
        ("if" in s && !(jobId === "test-webplat-mutations" && s.if === mutationApplicabilityIf)) ||
        "continue-on-error" in s
      )
        violations.push(`${name}: the likec4 install step in ${jobId} must not be conditional or non-blocking`);
    }
  }
  if ([...found].sort().join(",") !== [...expected].sort().join(",")) {
    violations.push(`${name}: expected exactly one likec4 install step in each of ${expected.join(", ")}, found [${[...found].sort().join(",")}]`);
  }
  return violations;
}

/** The versions every non-comment install line pins (a comment quoting another version is not a site). */
function installVersions(src: string): string[] {
  return extractInstallLines(src).map((l) => l.match(/npm install -g likec4@([0-9][^\s"'`]*)/)![1]);
}

function readPinFiles(): Likec4PinFiles {
  return {
    dockerfile: read("Dockerfile"),
    ci: readRepo(".github/workflows/ci.yml"),
    monitor: readRepo(".github/workflows/main-health-monitor.yml"),
    renderSh: readRepo("plugins/soleur/scripts/render-c4-model.sh"),
    genTs: readRepo("plugins/soleur/scripts/generate-c4-from-components.ts"),
    lib: readRepo("plugins/soleur/lib/c4-from-components.ts"),
  };
}

describe("likec4 CLI / client-renderer version parity", () => {
  it("Dockerfile `npm install -g likec4@X` matches @likec4/core and @likec4/diagram in package.json", () => {
    const dockerfile = read("Dockerfile");
    const pkg = JSON.parse(read("package.json")) as {
      dependencies: Record<string, string>;
    };

    const cliVersions = installVersions(dockerfile);
    expect(cliVersions, "Dockerfile must pin exactly one `npm install -g likec4@<version>`").toHaveLength(1);
    const cliVersion = cliVersions[0];

    const core = pkg.dependencies["@likec4/core"];
    const diagram = pkg.dependencies["@likec4/diagram"];
    expect(core, "@likec4/core must be an exact pin").toMatch(/^[0-9]/);
    expect(diagram, "@likec4/diagram must be an exact pin").toMatch(/^[0-9]/);

    expect(cliVersion).toBe(core);
    expect(cliVersion).toBe(diagram);
  });

  // The C4 auto-regen tooling adds two EXECUTABLE surfaces that render the model
  // with the pinned CLI: plugins/soleur/scripts/render-c4-model.sh (pre-commit hook via the
  // scripts/regenerate-c4-model.sh wrapper, the merge resolver, ad-hoc)
  // and the .github/workflows/ci.yml freshness-test install. If either drifts from
  // the Dockerfile/package.json pin, the committed model.likec4.json is rendered by
  // a skewed CLI and the runtime client renderer mismatches. tsc can't catch a bash
  // literal or a YAML step — only this source-read parity assertion can.
  it("render-c4-model.sh and ci.yml pin the same likec4 version as the Dockerfile", () => {
    const dockerfile = read("Dockerfile");
    const cliVersion = installVersions(dockerfile)[0];

    const script = readRepo("plugins/soleur/scripts/render-c4-model.sh");
    const scriptMatch = script.match(/LIKEC4_VERSION="([0-9][^\s"'`]*)"/);
    expect(
      scriptMatch,
      "render-c4-model.sh must pin LIKEC4_VERSION=\"<version>\"",
    ).toBeTruthy();
    expect(scriptMatch![1]).toBe(cliVersion);

    const ci = readRepo(".github/workflows/ci.yml");
    // Every non-comment install line, not the first: ci.yml carries one in each of test-webplat and
    // test-scripts, and a first-match read would never see the second copy drift.
    const ciVersions = installVersions(ci);
    expect(
      ciVersions.length,
      "ci.yml must install a pinned `likec4@<version>` for the freshness test",
    ).toBeGreaterThan(0);
    for (const v of ciVersions) {
      expect(v).toBe(cliVersion);
    }

    // 5th surface (#7307): main-health-monitor.yml installs likec4 so that
    // c4-model-freshness.test.sh actually RUNS there — without the CLI that suite
    // self-skips, and a self-skip prints as PASS. Unregistered, a bump to the four
    // sites above would regenerate model.likec4.json under a new schema while the
    // monitor still rendered with the old one, and the monitor would then file a
    // priority/p1-high issue every 6 hours against a perfectly healthy main.
    // NB it must write the LITERAL: this regex requires a digit after `likec4@`,
    // so a `"likec4@${LIKEC4_VERSION}"` form would be silently invisible here.
    const monitor = readRepo(".github/workflows/main-health-monitor.yml");
    // Post-#9410 the monitor carries one install per leg job that needs the
    // binary (test-webplat renders; test-scripts freshness-checks) — the same
    // multi-site shape ci.yml already has. The pin equality below is the real
    // invariant: every site must resolve the Dockerfile's version.
    const monitorVersions = installVersions(monitor);
    expect(
      monitorVersions.length,
      "main-health-monitor.yml must install a pinned `likec4@<version>`",
    ).toBeGreaterThan(0);
    for (const v of monitorVersions) {
      expect(v).toBe(cliVersion);
    }

    // No surface may regress to a floating tag.
    expect(script).not.toMatch(/likec4@latest/);
    expect(ci).not.toMatch(/likec4@latest/);
    expect(monitor).not.toMatch(/likec4@latest/);
  });

  // #8861 doc surfaces: the recipes agents copy VERBATIM pin literal
  // `likec4@<version>` — without a census they drift on the next bump and an
  // agent in a customer repo renders with a stale CLI (the same skew class
  // the executable surfaces above are pinned against).
  it("agent-facing likec4 recipes pin the same version and never float @latest", () => {
    const cliVersion = installVersions(read("Dockerfile"))[0];

    const DOC_SURFACES = [
      "plugins/soleur/skills/architecture/references/likec4-reference.md",
      "plugins/soleur/skills/architecture/SKILL.md",
    ];
    for (const path of DOC_SURFACES) {
      const doc = readRepo(path);
      const pins = [...doc.matchAll(/likec4@([0-9][^\s"'`]*)/g)];
      expect(
        pins.length,
        `${path} must pin a literal likec4@<version>`,
      ).toBeGreaterThan(0);
      for (const m of pins) {
        expect(m[1], `${path} pins a stale likec4 version`).toBe(cliVersion);
      }
      expect(doc, `${path} must not float @latest`).not.toMatch(/likec4@latest/);
    }
  });
});

describe("likec4 dependency-tree pin (--before) parity (#9300)", () => {
  it("every likec4 resolution site carries the same, old-enough --before date", () => {
    expect(checkLikec4Pins(readPinFiles(), new Date())).toEqual([]);
  });

  // Cardinality, per job: the scanner derives sites, so deleting a step leaves it green. test-webplat has a
  // PATH consumer of likec4 and test-scripts uses it as the npx download-cache warm-up; the heavy shard has
  // none, so a re-add there (or a move between jobs) must change this list deliberately.
  it("ci.yml carries exactly one pinned, unconditional install step in each likec4-testing job", () => {
    const f = readPinFiles();
    expect(checkLikec4InstallJobs(f.ci, "ci.yml", CI_LIKEC4_JOBS)).toEqual([]);
    expect(checkLikec4InstallJobs(f.monitor, "main-health-monitor.yml", MONITOR_LIKEC4_JOBS)).toEqual([]);
  });

  // The site list in checkLikec4Pins is hand-written, so a NEW workflow with its own install would
  // be invisible to every parity assertion above. Discover them instead.
  it("only ci.yml and main-health-monitor.yml resolve likec4 in a workflow or composite action", () => {
    const files: string[] = [];
    const walk = (dir: string): void => {
      for (const e of readdirSync(dir, { withFileTypes: true })) {
        const full = path.join(dir, e.name);
        if (e.isDirectory()) walk(full);
        else if (/\.ya?ml$/.test(e.name)) files.push(path.relative(REPO_ROOT, full));
      }
    };
    walk(path.join(REPO_ROOT, ".github", "workflows"));
    walk(path.join(REPO_ROOT, ".github", "actions"));
    const nested = path.join(REPO_ROOT, "apps", "web-platform", ".github", "workflows");
    if (existsSync(nested)) walk(nested);
    // Any non-comment line that names likec4 next to a package-manager verb, with or without a pinned version:
    // `@latest`, a bare `npm i -g likec4` and a continuation-split install are all resolutions.
    const sites = files
      .filter((f) =>
        stripComments(readFileSync(path.join(REPO_ROOT, f), "utf8"))
          .split("\n")
          .some((l) => /\blikec4\b/.test(l) && /\b(npm|npx|pnpm|bunx?|yarn)\b/.test(l)),
      )
      .sort();
    expect(sites, "a new workflow or action resolves likec4: register it in checkLikec4Pins and BUMPING LIKEC4").toEqual([
      ".github/workflows/ci.yml",
      ".github/workflows/main-health-monitor.yml",
    ]);
  });
});

describe("release image structure: the cli-tools stage stands in for the runner's installs", () => {
  it("the real Dockerfile and ci.yml satisfy the structure", () => {
    const f = readPinFiles();
    expect(checkImageStructure(f.dockerfile, f.ci)).toEqual([]);
  });
});

const DIGEST = `mirror.gcr.io/library/node:22-slim@sha256:${"a".repeat(64)}`;
const BARE = `node:22-slim@sha256:${"a".repeat(64)}`;

describe("checkLikec4Pins self-test (string-fed mutations)", () => {
  const NOW = new Date("2026-10-05T00:00:00Z");
  const D = "2026-09-28";
  const installBlock = (flags: string[]) =>
    flags.map((f, i) => `  - name: step ${i}\n    run: |\n      npm install -g likec4@1.50.0${f}\n      likec4 --version`).join("\n");
  // The Dockerfile fixture: the four stages, the two likec4-suite installs in `cli-tools` (this
  // fixture feeds only checkLikec4Pins, which does not assert the vitest install), `runner` FROM it.
  const dockerfileWith = (likec4Run: string, extra = ""): string =>
    [
      `# prose quoting npm install -g likec4@1.50.0 is a comment, not a site`,
      `FROM ${DIGEST} AS deps`,
      `RUN npm ci`,
      `FROM deps AS builder`,
      `ARG SENTRY_AUTH_TOKEN`,
      `RUN npm run build`,
      `FROM ${DIGEST} AS cli-tools`,
      `RUN npm install -g @anthropic-ai/claude-code@2.1.284`,
      likec4Run,
      `FROM cli-tools AS runner`,
      `RUN apt-get update`,
      extra,
    ].join("\n");
  const goodDockerfile = (): string => dockerfileWith(`RUN npm install -g likec4@1.50.0 --before=${D} --ignore-scripts`);
  const good = (): Likec4PinFiles => ({
    dockerfile: goodDockerfile(),
    ci:
      "# prose quoting npm install -g likec4@1.50.0 is a comment, not a site\n" +
      installBlock([` --before=${D} --ignore-scripts`, ` --before=${D} --ignore-scripts`]),
    monitor: `      npm install -g likec4@1.50.0 --before=${D} --ignore-scripts   # literal`,
    renderSh:
      `# header quotes: npx -y --ignore-scripts likec4@\${LIKEC4_VERSION} --before="\${LIKEC4_BEFORE}" export json\n` +
      `LIKEC4_VERSION="1.50.0"\nLIKEC4_BEFORE="${D}"\n` +
      `npx -y --ignore-scripts --before="\${LIKEC4_BEFORE}" "likec4@\${LIKEC4_VERSION}" export json --no-use-dot -o "$T" .\n` +
      `echo "hint: npx -y likec4@\${LIKEC4_VERSION} validate ."`,
    genTs:
      `    // ["-y", "--before=\${LIKEC4_BEFORE}", "export", "json"] in a comment\n` +
      `    ["-y", "--ignore-scripts", \`--before=\${LIKEC4_BEFORE}\`, \`likec4@\${LIKEC4_VERSION}\`, "export", "json", "--no-use-dot", "-o", out, "."],`,
    lib: `export const LIKEC4_VERSION = "1.50.0";\nexport const LIKEC4_BEFORE = "${D}";`,
  });

  // Moves EVERY site (every key of the fixture) to another date, so a future site cannot be
  // skipped by a hand-listed loop and read as "dates differ" on a correct tree.
  const moveDate = (f: Likec4PinFiles, to: string): Likec4PinFiles => {
    const out = { ...f };
    for (const k of Object.keys(out) as (keyof Likec4PinFiles)[]) out[k] = out[k].replaceAll(D, to);
    return out;
  };

  it("control: the canonical fixture is clean", () => {
    expect(checkLikec4Pins(good(), NOW)).toEqual([]);
  });

  it("row 1: flag missing from the SECOND of two install lines is caught; a first-match read would not catch it", () => {
    const f = good();
    f.ci = installBlock([` --before=${D} --ignore-scripts`, ""]);
    expect(checkLikec4Pins(f, NOW).join("\n")).toMatch(/install line #2 has no --before/);
    // Harness row (a): the scanner must read ALL lines — the first line alone is clean.
    const lines = extractInstallLines(f.ci);
    expect(lines).toHaveLength(2);
    expect(lines[0]).toContain("--before=");
    expect(lines[1]).not.toContain("--before=");
  });

  // Dockerfile rows (Guard 1).
  it("Dockerfile row 1: the flag removed from the install line, or only in a trailing comment, is caught", () => {
    const bare = good();
    bare.dockerfile = dockerfileWith("RUN npm install -g likec4@1.50.0");
    expect(checkLikec4Pins(bare, NOW).join("\n")).toMatch(/Dockerfile: install line #1 has no --before/);
    const commented = good();
    commented.dockerfile = dockerfileWith(`RUN npm install -g likec4@1.50.0 # --before=${D}`);
    expect(checkLikec4Pins(commented, NOW).join("\n")).toMatch(/Dockerfile: install line #1 has no --before/);
    // A `#` with no space after it still starts a shell comment: the flag after it is not a flag.
    const glued = good();
    glued.dockerfile = dockerfileWith(`RUN npm install -g likec4@1.50.0 #--before=${D}`);
    expect(checkLikec4Pins(glued, NOW).join("\n")).toMatch(/Dockerfile: install line #1 has no --before/);
  });

  it("Dockerfile row 6: --ignore-scripts missing from the likec4 install is caught, on any site", () => {
    const d = good();
    d.dockerfile = dockerfileWith(`RUN npm install -g likec4@1.50.0 --before=${D}`);
    expect(checkLikec4Pins(d, NOW).join("\n")).toMatch(/Dockerfile: install line #1 has no --ignore-scripts/);
    const m = good();
    m.monitor = m.monitor.replace(" --ignore-scripts", "");
    expect(checkLikec4Pins(m, NOW).join("\n")).toMatch(/main-health-monitor\.yml: install line #1 has no --ignore-scripts/);
  });

  it("Dockerfile row 2: a date one day off the other sites trips the single-date check", () => {
    const f = good();
    f.dockerfile = dockerfileWith("RUN npm install -g likec4@1.50.0 --before=2026-09-27");
    expect(checkLikec4Pins(f, NOW).join("\n")).toMatch(/dates differ across sites/);
  });

  it("Dockerfile row 3: a second COMPLIANT install line is refused on its own message", () => {
    const f = good();
    f.dockerfile = dockerfileWith(
      `RUN npm install -g likec4@1.50.0 --before=${D} --ignore-scripts\nRUN npm install -g likec4@1.50.0 --before=${D} --ignore-scripts`,
    );
    // The cardinality message specifically: deleting the check cannot hide behind a missing-flag message.
    expect(checkLikec4Pins(f, NOW).join("\n")).toMatch(/Dockerfile: expected exactly one non-comment `npm install -g likec4@` line, found 2/);
  });

  it("Dockerfile row 4: an empty Dockerfile string fails while the other four files are canonical", () => {
    const f = good();
    f.dockerfile = "";
    expect(checkLikec4Pins(f, NOW).join("\n")).toMatch(/Dockerfile: no non-comment `npm install -g likec4@` line found/);
  });

  it("Dockerfile row 5: an install spelled `npm i -g` is flagged, not silently undiscovered", () => {
    const f = good();
    f.dockerfile = dockerfileWith(`RUN npm install -g likec4@1.50.0 --before=${D} --ignore-scripts`, "RUN npm i -g likec4@1.50.0");
    expect(checkLikec4Pins(f, NOW).join("\n")).toMatch(/Dockerfile: unrecognised likec4 resolution/);
  });

  it("row 7: any install line that is not EXACTLY the pinned form is refused on every site", () => {
    const base = `npm install -g likec4@1.50.0 --before=${D} --ignore-scripts`;
    for (const bad of [
      `${base} typescript`, // another package on the same install
      `${base} || true`, // a failing install that does not fail the step
      `${base} --no-ignore-scripts`,
      `npm install -g likec4@1.50.0 --before=${D} --ignore-scripts=false`,
      `npm install -g likec4@1.50.0 --before=${D} --ignore-scripts --before=2026-12-01`, // npm takes the LAST --before
      `${base} --registry=https://example.invalid/`,
      `${base} && npm install -g typescript`,
    ]) {
      const ci = good();
      ci.ci = installBlock([` --before=${D} --ignore-scripts`]).replace(base, bad) + `\n${installBlock([` --before=${D} --ignore-scripts`])}`;
      expect(checkLikec4Pins(ci, NOW).join("\n"), bad).toMatch(/ci\.yml: install line #1 is not exactly/);
      const mon = good();
      mon.monitor = `      ${bad}   # literal`;
      expect(checkLikec4Pins(mon, NOW).join("\n"), bad).toMatch(/main-health-monitor\.yml: install line #1 is not exactly/);
    }
  });

  it("a backslash-continued install is read as one logical line, with or without the flags", () => {
    const ok = good();
    ok.ci = `      npm install -g likec4@1.50.0 \\\n        --before=${D} --ignore-scripts\n      npm install -g likec4@1.50.0 --before=${D} --ignore-scripts`;
    expect(checkLikec4Pins(ok, NOW)).toEqual([]);
    const bad = good();
    bad.ci = `      npm install -g likec4@1.50.0 \\\n        --foo\n      npm install -g likec4@1.50.0 --before=${D} --ignore-scripts`;
    expect(checkLikec4Pins(bad, NOW).join("\n")).toMatch(/install line #1 has no --before/);
  });

  it("a single-line YAML step `- run: <pinned install>` is the pinned command, not a violation", () => {
    const f = good();
    f.ci = `      - run: npm install -g likec4@1.50.0 --before=${D} --ignore-scripts\n${f.ci}`;
    expect(checkLikec4Pins(f, NOW).join("\n")).not.toMatch(/is not exactly/);
  });

  it("row 8: --ignore-scripts missing from the TS export argv is caught", () => {
    const f = good();
    f.genTs = f.genTs.replace(` "--ignore-scripts",`, "");
    expect(checkLikec4Pins(f, NOW).join("\n")).toMatch(/generate-c4-from-components\.ts: the export json argv line has no "--ignore-scripts"/);
  });

  it("row 2: a monitor date that differs by one day trips the single-date check", () => {
    const f = good();
    f.monitor = f.monitor.replace(D, "2026-09-27");
    expect(checkLikec4Pins(f, NOW).join("\n")).toMatch(/dates differ across sites/);
  });

  it("row 3: flag removed from the renderer's export json line while a comment still quotes it", () => {
    const f = good();
    f.renderSh = f.renderSh.replace(` --before="\${LIKEC4_BEFORE}" "likec4@`, ` "likec4@`);
    expect(checkLikec4Pins(f, NOW).join("\n")).toMatch(/render-c4-model\.sh: the `export json` line does not pass/);
  });

  it("row 4: flag removed from the TS export json argv line", () => {
    const f = good();
    f.genTs = f.genTs.replace(` \`--before=\${LIKEC4_BEFORE}\`,`, "");
    expect(checkLikec4Pins(f, NOW).join("\n")).toMatch(/generate-c4-from-components\.ts: the export json argv line does not pass/);
  });

  it("row 5: zero likec4 sites fails instead of passing vacuously", () => {
    const empty: Likec4PinFiles = { ci: "", monitor: "", renderSh: "", genTs: "", lib: "", dockerfile: "" };
    expect(checkLikec4Pins(empty, NOW).join("\n")).toMatch(/examined 0 likec4 resolution sites/);
  });

  it("row 6: a date younger than 3 days, and a non-date, are both caught", () => {
    expect(checkLikec4Pins(moveDate(good(), "2026-10-04"), NOW).join("\n")).toMatch(/younger than 3 days/);
    expect(checkLikec4Pins(moveDate(good(), "yesterday"), NOW).join("\n")).toMatch(/not a valid YYYY-MM-DD/);
  });

  // Escape rows: the guard is pristine and fed input it must refuse (review of #9338).
  it("a flag that only appears in a TRAILING comment does not satisfy a site", () => {
    const ci = good();
    ci.ci = installBlock([` --before=${D} --ignore-scripts`, `   # --before=${D}`, ` --before=${D} --ignore-scripts`]);
    expect(checkLikec4Pins(ci, NOW).join("\n")).toMatch(/install line #2 has no --before/);
    const sh = good();
    sh.renderSh = sh.renderSh.replace(` --before="\${LIKEC4_BEFORE}" "likec4@`, ` "likec4@`) + "";
    sh.renderSh = sh.renderSh.replace(`export json --no-use-dot -o "$T" .`, `export json --no-use-dot -o "$T" .  # --before="\${LIKEC4_BEFORE}"`);
    expect(checkLikec4Pins(sh, NOW).join("\n")).toMatch(/render-c4-model\.sh: the `export json` line does not pass/);
    const ts = good();
    ts.genTs = ts.genTs.replace(` \`--before=\${LIKEC4_BEFORE}\`,`, "").replace(`"."],`, `"."], // "--before=\${LIKEC4_BEFORE}"`);
    expect(checkLikec4Pins(ts, NOW).join("\n")).toMatch(/generate-c4-from-components\.ts: the export json argv line does not pass/);
  });

  it("an install spelled another way (npm i -g / --global) is flagged, not silently undiscovered", () => {
    for (const spelled of ["npm i -g likec4@1.50.0", "npm install --global likec4@1.50.0", "npx -y likec4@1.50.0 export json"]) {
      const f = good();
      f.ci += `\n      ${spelled}\n`;
      expect(checkLikec4Pins(f, NOW).join("\n")).toMatch(/unrecognised likec4 resolution/);
    }
  });

  it("a mangled variable name or suffix on the flag is not accepted", () => {
    const sh = good();
    // The header comment quotes the flag first, so anchor on the real line's `--ignore-scripts`.
    sh.renderSh = sh.renderSh.replace(`--ignore-scripts --before="\${LIKEC4_BEFORE}"`, `--ignore-scripts --before="\${NOT_LIKEC4_BEFORE}"`);
    expect(checkLikec4Pins(sh, NOW).join("\n")).toMatch(/does not pass/);
    const ts = good();
    ts.genTs = ts.genTs.replace("`--before=${LIKEC4_BEFORE}`", "`--before=${LIKEC4_BEFORE}x`");
    expect(checkLikec4Pins(ts, NOW).join("\n")).toMatch(/does not pass/);
  });

  it("a missing LIKEC4_BEFORE declaration, or a second export line, is caught", () => {
    const sh = good();
    sh.renderSh = sh.renderSh.replace(`LIKEC4_BEFORE="${D}"\n`, "");
    expect(checkLikec4Pins(sh, NOW).join("\n")).toMatch(/no LIKEC4_BEFORE="<date>" declaration/);
    const lib = good();
    lib.lib = lib.lib.replace(/export const LIKEC4_BEFORE.*\n?/, "");
    expect(checkLikec4Pins(lib, NOW).join("\n")).toMatch(/no `export const LIKEC4_BEFORE/);
    const two = good();
    two.renderSh += `npx -y --ignore-scripts "likec4@\${LIKEC4_VERSION}" export json .\n`;
    expect(checkLikec4Pins(two, NOW).join("\n")).toMatch(/exactly one non-comment `export json` line, found 2/);
  });

  it("the 3-day age floor is exact, an impossible date is refused, and an invalid `now` throws", () => {
    const at = (d: string, now: string) => checkLikec4Pins(moveDate(good(), d), new Date(now));
    expect(at("2026-10-02", "2026-10-05T00:00:00Z")).toEqual([]); // exactly 3 days: allowed
    expect(at("2026-10-03", "2026-10-05T00:00:00Z").join("\n")).toMatch(/younger than 3 days/); // 2 days
    expect(at("2026-02-31", "2026-10-05T00:00:00Z").join("\n")).toMatch(/not a valid YYYY-MM-DD/);
    expect(() => checkLikec4Pins(good(), new Date("nope"))).toThrow(/invalid `now`/);
  });

  it("a shell case arm starting with `*)` is code, not a block comment", () => {
    const f = good();
    f.ci += "\n      *) npm install -g likec4@1.50.0 ;;\n";
    expect(checkLikec4Pins(f, NOW).join("\n")).toMatch(/has no --before/);
  });

  it("must-PASS: every site moved together to another valid old date is clean (guard is not pinned to one literal)", () => {
    expect(checkLikec4Pins(moveDate(good(), "2026-09-29"), NOW)).toEqual([]);
  });
});

describe("checkImageStructure self-test (string-fed mutations)", () => {
  const ACTION = `docker/build-push-action@${"a".repeat(40)}`;
  const LIKEC4_LINE = "RUN npm install -g likec4@1.50.0 --before=2026-09-28 --ignore-scripts";
  const VITEST_LINE = "RUN npm install -g vitest@4.1.11 --before=2026-08-19 --ignore-scripts";
  const OPENCODE_LINES = `ARG OPENCODE_VERSION=2.5.1\nARG OPENCODE_SHA256=${"a".repeat(64)}\nRUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates && curl -fsSL "https://github.com/anomalyco/opencode/releases/download/v\${OPENCODE_VERSION}/opencode-linux-x64.tar.gz" -o /tmp/opencode.tar.gz && echo "\${OPENCODE_SHA256}  /tmp/opencode.tar.gz" | sha256sum -c - && mkdir -p /tmp/opencode-extract && tar -xzf /tmp/opencode.tar.gz -C /tmp/opencode-extract && install -m 0755 /tmp/opencode-extract/opencode /usr/local/bin/opencode && rm -rf /tmp/opencode.tar.gz /tmp/opencode-extract /var/lib/apt/lists/* && opencode --version | grep -F "v\${OPENCODE_VERSION}"`;
  const LIKEC4_AND_CLAUDE = `RUN npm install -g @anthropic-ai/claude-code@2.1.284\n${LIKEC4_LINE}`;
  const dockerfile = (o: { cliFrom?: string; runnerFrom?: string; cliBody?: string; runnerBody?: string; tail?: string } = {}): string =>
    [
      `FROM ${DIGEST} AS deps`,
      "RUN npm ci",
      "FROM deps AS builder",
      "ARG SENTRY_AUTH_TOKEN",
      "RUN npm run build",
      "FROM scratch AS egress-injector",
      `FROM ${DIGEST} AS egress-injector-verified`,
      "COPY --from=egress-injector /bin-in /out/egress-injector",
      `FROM ${o.cliFrom ?? DIGEST} AS cli-tools`,
      o.cliBody ?? `${LIKEC4_AND_CLAUDE}\n${VITEST_LINE}\n${OPENCODE_LINES}`,
      `FROM ${o.runnerFrom ?? "cli-tools"} AS runner`,
      "RUN apt-get update",
      o.runnerBody ?? "",
      o.tail ?? "",
    ].join("\n");
  const stepYaml = (extra = "", withExtra = "", prefix = "", jobExtra = ""): string =>
    [
      "jobs:",
      "  web-platform-build:",
      jobExtra && `    ${jobExtra}`,
      "    steps:",
      "      - uses: actions/checkout@abc",
      "      - name: builder",
      `        uses: ${ACTION}`,
      "        with:",
      "          target: builder",
      "          push: false",
      `${prefix}      - name: cli-tools`,
      `${prefix}        timeout-minutes: 5`,
      `${prefix}        uses: ${ACTION}`,
      extra && `${prefix}        ${extra}`,
      `${prefix}        with:`,
      `${prefix}          context: apps/web-platform`,
      `${prefix}          target: cli-tools`,
      `${prefix}          push: false`,
      `${prefix}          load: false`,
      `${prefix}          no-cache: true`,
      withExtra && `${prefix}          ${withExtra}`,
    ]
      .filter(Boolean)
      .join("\n");
  const run = (d = dockerfile(), c = stepYaml()): string => checkImageStructure(d, c).join("\n");

  it("control: the canonical fixtures are clean", () => {
    expect(checkImageStructure(dockerfile(), stepYaml())).toEqual([]);
  });

  it("the stage slicer examines four stages; a missing or reordered one is refused", () => {
    expect(splitStages(dockerfile()).map((s) => s.name)).toEqual(["deps", "builder", "egress-injector", "egress-injector-verified", "cli-tools", "runner"]);
    expect(run(dockerfile().replace("AS cli-tools", "AS tools"))).toMatch(/expected stages deps,builder,egress-injector,egress-injector-verified,cli-tools,runner/);
    // PR-3b2 bake rows: the placeholder must stay empty FROM scratch (no registry fallback), the verify stage on the
    // deps base, and runner may take only the one exact injector line.
    expect(run(dockerfile().replace("FROM scratch AS egress-injector", `FROM ${DIGEST} AS egress-injector`))).toMatch(/empty FROM scratch placeholder/);
    expect(run(dockerfile().replace(`FROM ${DIGEST} AS egress-injector-verified`, "FROM builder AS egress-injector-verified"))).toMatch(/`egress-injector-verified` must use the same pinned base/);
    expect(run(dockerfile({ runnerBody: "COPY --from=egress-injector-verified --chown=0:0 --chmod=0755 /out/egress-injector /app/bin/egress-injector" }))).toBe("");
    expect(run(dockerfile({ runnerBody: "COPY --from=egress-injector / /opt/iron" }))).toMatch(/COPY --from only the builder stage/);
    expect(run(dockerfile({ runnerBody: "COPY --from=egress-injector-verified /out/egress-injector /usr/local/bin/egress-injector" }))).toMatch(/COPY --from only the builder stage/);
  });

  it("image row 1: the likec4 install moved into runner is refused", () => {
    const d = dockerfile({
      cliBody: "RUN npm install -g @anthropic-ai/claude-code@2.1.284",
      runnerBody: LIKEC4_LINE,
    });
    const out = run(d);
    expect(out).toMatch(/`cli-tools` must hold exactly one likec4 install, found 0/);
    expect(out).toMatch(/`runner` may use a package manager only/);
  });

  it("image row 2: runner not FROM cli-tools, or not the last stage, is refused", () => {
    expect(run(dockerfile({ runnerFrom: DIGEST }))).toMatch(/`runner` must be FROM cli-tools/);
    expect(run(dockerfile({ tail: `FROM ${DIGEST} AS extra` }))).toMatch(/expected stages/);
  });

  it("image row 3b: every stage on the bare Docker Hub node base is refused (#14288)", () => {
    const bare = dockerfile().split(DIGEST).join(BARE);
    expect(bare).not.toBe(dockerfile());
    expect(run(bare)).toMatch(/`cli-tools` must be FROM the pinned node base digest/);
  });

  it("image row 3: cli-tools FROM builder (inheriting its build ARGs) is refused", () => {
    expect(run(dockerfile({ cliFrom: "builder" }))).toMatch(/`cli-tools` must be FROM the pinned node base digest/);
  });

  it("image row 4: a second likec4 install, or a missing claude-code install, in cli-tools is refused", () => {
    expect(
      run(dockerfile({ cliBody: `${LIKEC4_AND_CLAUDE}\n${LIKEC4_LINE}` })),
    ).toMatch(/exactly one likec4 install, found 2/);
    expect(run(dockerfile({ cliBody: LIKEC4_LINE }))).toMatch(/exactly one claude-code install, found 0/);
  });

  it("image row 5: anything in cli-tools beyond the three exact installs is refused, whatever its spelling", () => {
    const extras = [
      `${LIKEC4_LINE} typescript`, // a third package on the guarded line
      `${LIKEC4_LINE} || true`, // a failing install that does not fail the build
      "RUN npm install -g typescript", // a third global
      "RUN echo npm install -g @anthropic-ai/claude-code@2.1.284", // names the install, runs nothing
      "ENV NPM_CONFIG_REGISTRY=https://example.invalid/",
      "ARG EXTRA=1",
      "COPY --from=builder /app/x /x",
      "RUN npm i -g @anthropic-ai/claude-code@2.1.284 --foo",
    ];
    for (const e of extras) {
      expect(run(dockerfile({ cliBody: `${LIKEC4_AND_CLAUDE}\n${e}` })), e).toMatch(/may hold only the pinned global installs/);
    }
    // The likec4 line without its flags is not "the pinned install".
    expect(run(dockerfile({ cliBody: "RUN npm install -g @anthropic-ai/claude-code@2.1.284\nRUN npm install -g likec4@1.50.0 --before=2026-09-28" }))).toMatch(/exactly one likec4 install, found 0/);
    // claude-code takes no --before (the date-only value would ETARGET on a version published that day).
    expect(run(dockerfile({ cliBody: `RUN npm install -g @anthropic-ai/claude-code@2.1.284 --before=2026-09-28\n${LIKEC4_LINE}` }))).toMatch(/exactly one claude-code install, found 0/);
  });

  it("image row 6: runner may use a package manager only in its two known lines; any other spelling is refused", () => {
    const spellings = [
      "RUN npm i -g typescript",
      "RUN npm install --global typescript",
      "RUN npm install --location=global typescript",
      "RUN npm install \\\n  -g typescript", // continuation: joined before scanning
      "RUN npm add -g typescript",
      "RUN pnpm add -g typescript",
      "RUN yarn global add typescript",
      "RUN bun add -g typescript",
      "RUN corepack enable",
      "RUN npx typescript --version",
      "RUN npm exec typescript",
      "ENV NPM_CONFIG_GLOBAL=true",
      'RUN echo "a # b" && npm install -g typescript',
    ];
    for (const r of spellings) {
      expect(run(dockerfile({ runnerBody: r })), r).toMatch(/`runner` may use a package manager only/);
    }
    // Controls: the two real lines, and a COPY from the builder stage, are allowed.
    expect(run(dockerfile({ runnerBody: "RUN npm ci --omit=dev\nRUN npx playwright@1.61.0-alpha-1 install --with-deps chromium\nCOPY --from=builder /app/x ./x" }))).toBe("");
    // An unpinned or reshaped variant of an allowed line is not the allowed line.
    expect(run(dockerfile({ runnerBody: "RUN npm ci" }))).toMatch(/may use a package manager only/);
    expect(run(dockerfile({ runnerBody: "RUN npx playwright@1.61.0 install --with-deps chromium firefox" }))).toMatch(/may use a package manager only/);
  });

  it("image row 7: COPY --from anything but the builder stage, a different base digest, and a parser directive are refused", () => {
    expect(run(dockerfile({ runnerBody: "COPY --from=ghcr.io/x/tools:latest /usr/local/lib/node_modules /n" }))).toMatch(/COPY --from only the builder stage/);
    expect(run(dockerfile({ cliFrom: `mirror.gcr.io/library/node:22-slim@sha256:${"b".repeat(64)}` }))).toMatch(/same pinned base as `deps`/);
    expect(run(`# syntax=docker/dockerfile:1\n${dockerfile()}`)).toMatch(/parser directive/);
  });

  it("a comment ending in a backslash does not swallow the next real line; a blank line inside a continuation does not end it", () => {
    expect(extractInstallLines(`# note \\\nnpm install -g likec4@1.50.0 --before=2026-09-28 --ignore-scripts`)).toHaveLength(1);
    expect(run(dockerfile({ runnerBody: "RUN npm ci --omit=dev \\\n\n  -g typescript" }))).toMatch(/may use a package manager only/);
    expect(run(dockerfile({ runnerBody: "COPY --from=builder-evil /a /b" }))).toMatch(/COPY --from only the builder stage/);
  });

  it("a backslash-continued install is read as the one logical line the builder runs", () => {
    const split = "RUN npm install -g @anthropic-ai/claude-code@2.1.284\nRUN npm install -g likec4@1.50.0 \\\n  --before=2026-09-28 --ignore-scripts";
    expect(run(dockerfile({ cliBody: `${split}\n${VITEST_LINE}\n${OPENCODE_LINES}` }))).toBe("");
  });

  it("ci row 1: no-cache dropped, push/load not false, or the step absent is refused", () => {
    expect(run(dockerfile(), stepYaml().replace("no-cache: true", "no-cache: false"))).toMatch(/must set no-cache: true/);
    expect(run(dockerfile(), stepYaml().replace("load: false", "load: true"))).toMatch(/must set load: false/);
    expect(run(dockerfile(), stepYaml().replace("target: cli-tools\n          push: false", "target: cli-tools\n          push: true"))).toMatch(/must set push: false/);
    expect(run(dockerfile(), "jobs:\n  web-platform-build:\n    steps:\n      - uses: actions/checkout@abc\n")).toMatch(/exactly one docker\/build-push-action step with target: cli-tools, found 0/);
  });

  it("ci row 2: a commented-out step is not a step; a step made conditional or non-blocking is refused", () => {
    expect(run(dockerfile(), stepYaml("", "", "#"))).toMatch(/found 0/);
    expect(run(dockerfile(), stepYaml("if: false"))).toMatch(/must not be conditional/);
    expect(run(dockerfile(), stepYaml("continue-on-error: true"))).toMatch(/must not set continue-on-error/);
  });

  it("ci row 3: build-args, secrets or a cache export on the step are refused (secret-free by construction)", () => {
    expect(run(dockerfile(), stepYaml("", "build-args: X=1"))).toMatch(/sets with\.build-args/);
    expect(run(dockerfile(), stepYaml("", "secrets: x=y"))).toMatch(/sets with\.secrets/);
    expect(run(dockerfile(), stepYaml("", "cache-to: type=gha"))).toMatch(/sets with\.cache-to/);
  });

  it("ci row 5: the allowlist refuses what a denylist forgets (ssh, secret-envs, github-token, file, platforms, step env)", () => {
    for (const w of ["ssh: default", "secret-envs: X=Y", "github-token: abc", "file: other/Dockerfile", "platforms: linux/arm64", "build-contexts: a=b"]) {
      expect(run(dockerfile(), stepYaml("", w)), w).toMatch(/sets with\./);
    }
    expect(run(dockerfile(), stepYaml("env: {X: 1}"))).toMatch(/unexpected key env/);
    expect(run(dockerfile(), stepYaml().replace("context: apps/web-platform", "context: ."))).toMatch(/must build the apps\/web-platform context/);
  });

  it("ci row 6: a job-level continue-on-error or if silences the gate and is refused", () => {
    expect(run(dockerfile(), stepYaml("", "", "", "continue-on-error: true"))).toMatch(/job-level continue-on-error/);
    expect(run(dockerfile(), stepYaml("", "", "", "if: false"))).toMatch(/not be conditional at job level/);
    // The ADR-276 S2 exception is exactly one pair: the canonical condition and `needs: [push-dedupe]`; near-misses stay refused.
    expect(run(dockerfile(), stepYaml("", "", "", `needs: [push-dedupe]\n    if: ${PUSH_DEDUPE_IF}`))).toBe("");
    expect(run(dockerfile(), stepYaml("", "", "", `needs: [push-dedupe]\n    if: ${PUSH_DEDUPE_IF.replace("!cancelled()", "success()")}`))).toMatch(/not be conditional at job level/);
    expect(run(dockerfile(), stepYaml("", "", "", `needs: [push-dedupe, other]\n    if: ${PUSH_DEDUPE_IF}`))).toMatch(/unexpected job key needs/);
    // The ADR-276 oracle-lane pair (#12156) is the second sanctioned shape; crossed pairs and near-misses stay refused.
    expect(run(dockerfile(), stepYaml("", "", "", `needs: [push-dedupe, oracle-selection]\n    if: ${ORACLE_BUILD_IF}`))).toBe("");
    expect(run(dockerfile(), stepYaml("", "", "", `needs: [push-dedupe, oracle-selection]\n    if: ${PUSH_DEDUPE_IF}`))).toMatch(/unexpected job key needs/);
    expect(run(dockerfile(), stepYaml("", "", "", `needs: [push-dedupe]\n    if: ${ORACLE_BUILD_IF}`))).toMatch(/not be conditional at job level/);
    expect(run(dockerfile(), stepYaml("", "", "", `needs: [oracle-selection, push-dedupe]\n    if: ${ORACLE_BUILD_IF}`))).toMatch(/not be conditional at job level/);
    expect(run(dockerfile(), stepYaml("", "", "", `needs: [push-dedupe, oracle-selection]`))).toMatch(/unexpected job key needs/);
    expect(run(dockerfile(), stepYaml("", "", "", `needs: [push-dedupe, oracle-selection]\n    if: ${ORACLE_BUILD_IF.replace(",web-platform-build,", ",test-bun,")}`))).toMatch(/not be conditional at job level/);
  });

  it("ci row 7: an action ref that is not a full commit SHA, and any other job-level key, are refused", () => {
    for (const ref of ["v6", "main", "abc", "".padEnd(40, "z")]) {
      expect(run(dockerfile(), stepYaml().replaceAll(ACTION, `docker/build-push-action@${ref}`)), ref).toMatch(/pinned to a full commit SHA/);
    }
    for (const j of ["env: {X: 1}", "permissions: {contents: write}", "runs-on: self-hosted", "container: x", "needs: y"]) {
      const out = run(dockerfile(), stepYaml("", "", "", j));
      if (j.startsWith("runs-on")) expect(out, j).toMatch(/GitHub-hosted ubuntu runner/);
      else expect(out, j).toMatch(/unexpected job key/);
    }
    expect(checkImageStructure(dockerfile(), "jobs: [")[0]).toMatch(/not parseable YAML/);
  });

  it("ci row 4: a duplicated cli-tools step is refused rather than first-matched", () => {
    const two = `${stepYaml()}\n      - name: again\n        uses: ${ACTION}\n        with:\n          target: cli-tools\n`;
    expect(run(dockerfile(), two)).toMatch(/found 2/);
  });
});

describe("checkLikec4InstallJobs self-test (string-fed mutations)", () => {
  const checkCiLikec4Jobs = (src: string): string[] => checkLikec4InstallJobs(src, "ci.yml", CI_LIKEC4_JOBS);
  const job = (id: string, step: string): string => `  ${id}:\n    steps:\n${step}`;
  const install = (extra = ""): string =>
    `      - name: Install likec4\n${extra ? `        ${extra}\n` : ""}        run: |\n          npm install -g likec4@1.50.0 --before=2026-09-28 --ignore-scripts\n`;
  const other = "      - run: echo hi\n";
  const ci = (o: { webplat?: string; mut?: string; scripts?: string; heavy?: string } = {}): string =>
    ["jobs:", job("test-webplat", o.webplat ?? install()), job("test-webplat-mutations", o.mut ?? install()), job("test-scripts", o.scripts ?? install()), job("test-scripts-heavy", o.heavy ?? other)].join("\n");

  it("control: one unconditional install in each of the three jobs is clean", () => {
    expect(checkCiLikec4Jobs(ci())).toEqual([]);
  });

  it("an install re-added to the heavy job, or removed from a light one, or moved, is refused", () => {
    expect(checkCiLikec4Jobs(ci({ heavy: install() })).join("\n")).toMatch(/found \[test-scripts,test-scripts-heavy,test-webplat,test-webplat-mutations\]/);
    expect(checkCiLikec4Jobs(ci({ scripts: other })).join("\n")).toMatch(/found \[test-webplat,test-webplat-mutations\]/);
    expect(checkCiLikec4Jobs(ci({ scripts: other, heavy: install() })).join("\n")).toMatch(/found \[test-scripts-heavy,test-webplat,test-webplat-mutations\]/);
    expect(checkCiLikec4Jobs(ci({ mut: other })).join("\n")).toMatch(/found \[test-scripts,test-webplat\]/);
  });

  it("an install step made conditional or non-blocking is not an install", () => {
    expect(checkCiLikec4Jobs(ci({ scripts: install("if: false") })).join("\n")).toMatch(/test-scripts must not be conditional or non-blocking/);
    expect(checkCiLikec4Jobs(ci({ webplat: install("continue-on-error: true") })).join("\n")).toMatch(/test-webplat must not be conditional/);
  });

  it("job-level if / continue-on-error on a job that carries the install is refused", () => {
    const withJobKey = (key: string): string => ci().replace("  test-scripts:\n", `  test-scripts:\n    ${key}\n`);
    expect(checkCiLikec4Jobs(withJobKey("if: false")).join("\n")).toMatch(/job test-scripts carries the likec4 install and must not be conditional/);
    // The one sanctioned condition (ADR-276 S2) passes; a near-miss does not.
    expect(checkCiLikec4Jobs(withJobKey(`if: ${PUSH_DEDUPE_IF}`)).join("\n")).toBe("");
    expect(checkCiLikec4Jobs(withJobKey(`if: ${DRAFT_LIGHT_IF}`)).join("\n")).toBe("");
    expect(checkCiLikec4Jobs(withJobKey(`if: ${DRAFT_LIGHT_IF.replace("!= 'true' }}", "== 'true' }}")}`)).join("\n")).toMatch(/job test-scripts carries the likec4 install and must not be conditional/);
    expect(checkCiLikec4Jobs(withJobKey(`if: ${PUSH_DEDUPE_IF.replace("!cancelled()", "success()")}`)).join("\n")).toMatch(/job test-scripts carries the likec4 install and must not be conditional/);
    expect(checkCiLikec4Jobs(withJobKey("continue-on-error: true")).join("\n")).toMatch(/job test-scripts carries/);
  });

  it("the retired PR-affected condition is refused even on test-webplat (ADR-276 S4 retirement)", () => {
    const onWebplat = (cond: string): string => ci().replace("  test-webplat:\n", `  test-webplat:\n    if: ${cond}\n`);
    const onScripts = (cond: string): string => ci().replace("  test-scripts:\n", `  test-scripts:\n    if: ${cond}\n`);
    expect(checkCiLikec4Jobs(onWebplat(RETIRED_PR_AFFECTED_WEBPLAT_IF)).join("\n")).toMatch(/job test-webplat carries the likec4 install and must not be conditional/);
    expect(checkCiLikec4Jobs(onScripts(RETIRED_PR_AFFECTED_WEBPLAT_IF)).join("\n")).toMatch(/job test-scripts carries the likec4 install and must not be conditional/);
  });

  it("the exact oracle-lane conjunct is sanctioned on its own leg only; a near-miss or another job is refused (ADR-276 #12156)", () => {
    const onWebplat = (cond: string): string => ci().replace("  test-webplat:\n", `  test-webplat:\n    if: ${cond}\n`);
    const onMut = (cond: string): string => ci().replace("  test-webplat-mutations:\n", `  test-webplat-mutations:\n    if: ${cond}\n`);
    const onScripts = (cond: string): string => ci().replace("  test-scripts:\n", `  test-scripts:\n    if: ${cond}\n`);
    expect(checkCiLikec4Jobs(onWebplat(ORACLE_WEBPLAT_IF)).join("\n")).toBe("");
    expect(checkCiLikec4Jobs(onScripts(ORACLE_SCRIPTS_IF)).join("\n")).toBe("");
    expect(checkCiLikec4Jobs(onMut(ORACLE_MUT_IF)).join("\n")).toBe("");
    expect(checkCiLikec4Jobs(onWebplat(ORACLE_SCRIPTS_IF)).join("\n")).toMatch(/job test-webplat carries the likec4 install and must not be conditional/);
    expect(checkCiLikec4Jobs(onScripts(ORACLE_WEBPLAT_IF)).join("\n")).toMatch(/job test-scripts carries the likec4 install and must not be conditional/);
    expect(checkCiLikec4Jobs(onMut(ORACLE_WEBPLAT_IF)).join("\n")).toMatch(/job test-webplat-mutations carries the likec4 install and must not be conditional/);
    expect(checkCiLikec4Jobs(onWebplat(ORACLE_MUT_IF)).join("\n")).toMatch(/job test-webplat carries the likec4 install and must not be conditional/);
    expect(checkCiLikec4Jobs(onWebplat(ORACLE_WEBPLAT_IF.replace(",test-webplat,", ",test-bun,"))).join("\n")).toMatch(/job test-webplat carries the likec4 install and must not be conditional/);
    expect(checkCiLikec4Jobs(onScripts(ORACLE_SCRIPTS_IF.replace("active == 'true'", "active != 'false'"))).join("\n")).toMatch(/job test-scripts carries the likec4 install and must not be conditional/);
    expect(checkCiLikec4Jobs(onScripts(ORACLE_SCRIPTS_IF.replace("!cancelled()", "success()"))).join("\n")).toMatch(/job test-scripts carries the likec4 install and must not be conditional/);
  });

  it("a command that merely quotes the install in a comment is not a site", () => {
    expect(checkCiLikec4Jobs(ci({ heavy: "      - run: |\n          # npm install -g likec4@1.50.0 --before=2026-09-28\n          echo hi\n" }))).toEqual([]);
  });

  it("unparseable YAML is a violation, not a pass", () => {
    expect(checkCiLikec4Jobs("jobs: [")[0]).toMatch(/not parseable YAML/);
  });

  it("a continuation-split install in the wrong job is still an install; the monitor is checked the same way", () => {
    const split = "      - name: i\n        run: |\n          npm install -g likec4@1.50.0 \\\n            --before=2026-09-28 --ignore-scripts\n";
    expect(checkCiLikec4Jobs(ci({ heavy: split })).join("\n")).toMatch(/found \[test-scripts,test-scripts-heavy,test-webplat,test-webplat-mutations\]/);
    const mon = (extra = ""): string => `jobs:\n  test-scripts:\n    steps:\n      - name: i\n${extra ? `        ${extra}\n` : ""}        run: npm install -g likec4@1.50.0 --before=2026-09-28 --ignore-scripts\n  test-webplat:\n    steps:\n      - run: npm install -g likec4@1.50.0 --before=2026-09-28 --ignore-scripts\n  test-webplat-mutations:\n    steps:\n      - run: npm install -g likec4@1.50.0 --before=2026-09-28 --ignore-scripts\n`;
    expect(checkLikec4InstallJobs(mon(), "main-health-monitor.yml", MONITOR_LIKEC4_JOBS)).toEqual([]);
    expect(checkLikec4InstallJobs(mon("if: false"), "main-health-monitor.yml", MONITOR_LIKEC4_JOBS).join("\n")).toMatch(/main-health-monitor\.yml: the likec4 install step in test-scripts must not be conditional/);
    expect(checkLikec4InstallJobs("jobs:\n  test-scripts:\n    steps: []\n", "main-health-monitor.yml", MONITOR_LIKEC4_JOBS).join("\n")).toMatch(/found \[\]/);
  });
});
