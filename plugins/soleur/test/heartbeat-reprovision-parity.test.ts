// Heartbeat reprovision-parity guard (#6242, ADR-103).
//
// RECURRENCE PREVENTION for the PR #6238 class: a `betteruptime_heartbeat` whose ping is
// armed by a DEDICATED HETZNER HOST's boot-time provisioning (an on-host cloud-init cron OR a
// cloud-init-installed systemd timer) was shipped in the same PR as its cron, but
// `terraform apply` creating the heartbeat does NOT redeploy the host — and the host had no
// non-SSH reprovision path, so the cron was never installed and the orphaned heartbeat fired a
// false-positive absence alert.
//
// The invariant (worded per CTO — keyed on the MONITORED HOST'S REMEDIATION, not the cron's
// location, so it correctly covers inngest's systemd timer and does NOT misclassify git-data's
// web-host ping):
//
//   Every non-paused betteruptime_heartbeat whose arming/remediation depends on a dedicated
//   Hetzner host's boot-time provisioning MUST have that host's `<host>-host-replace` dispatch
//   path (a choice option in apply-web-platform-infra.yml + a `-replace='hcloud_server.<host>'`
//   line in its job, or in the local workflow that job calls).
//
// This is a STATIC-ANALYSIS test — zero live infra, no secrets. It parses every
// `betteruptime_heartbeat` block in apps/web-platform/infra/*.tf, reads each block's DECLARED
// `paused` value from source, and diffs against the MANIFEST below (which classifies each
// heartbeat by arming mechanism — the codified, ENFORCED version of the #6242 Audit Matrix,
// Deliverable A).
//
// Load-bearing properties (what makes it catch #6238):
//   1. discovered ⊆ manifest AND manifest ⊆ discovered — a NEW heartbeat with no manifest entry
//      FAILS, forcing the author to declare arming + reprovision (closes the silent-add hole).
//   2. the manifest's declared `paused` must match the SOURCE `paused` (drift guard) — unpausing
//      a dedicated-host-boot heartbeat in .tf without reconciling the manifest FAILS.
//   3. for arming == "dedicated-host-boot" — regardless of the declared `paused` value — the
//      declared replace_target MUST resolve to a real choice option + `-replace='hcloud_server.
//      <host>'` in the job that choice dispatches (inline, or in the one local workflow it calls;
//      `hasReplaceRoute`, #13113). The path requirement is deliberately paused-INDEPENDENT for this arming
//      class: 4 of 6 heartbeats carry `lifecycle { ignore_changes = [paused] }`, which decouples
//      the .tf `paused` value from the live Better Stack state (boot-armed heartbeats ship
//      paused=true and are UI-unpaused after first deploy; Terraform never reconciles it), so
//      source `paused` is only a lower bound on liveness. arming ∈ {web-host-cron, app-emit,
//      external-probe} are exempt (their remediation is a web-host/container ci-deploy or an
//      external probe, never a dedicated-host reprovision) — recorded with an exempt_reason.
//
// Residuals of `hasReplaceRoute`: an `echo` of the literal in a `run:` string still counts, and a step's
// or a callee job's `if:` or `needs:` is not inspected. Nor are a matrix, a step's `shell:`, a dead job, or an `exit 0`
// before the args array. For the bastion route only, tests/scripts/test-bastion-host-replace-workflow.sh and
// terraform-target-parity.test.ts pin those. This is a parity check, not a supply-chain control.
//
// Run today the guard PASSES: only registry_disk_prd is dedicated-host-boot + non-paused, and
// registry-host-replace exists. It is the mechanical gate that would have caught #6238 (a new
// non-paused dedicated-host-boot heartbeat with no path turns it RED — proven by the non-vacuity
// fixtures at the bottom).

import { describe, test, expect } from "bun:test";
import { join, resolve } from "path";
import { tmpdir } from "os";
import {
  readFileSync,
  readdirSync,
  existsSync,
  closeSync,
  constants,
  fstatSync,
  openSync,
  mkdirSync,
  mkdtempSync,
  realpathSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "fs";
import { execFileSync } from "child_process";
import { parse as parseYaml } from "yaml";
import {
  MANIFEST,
  feederDeliveryProbes,
  type ManifestEntry,
} from "../lib/heartbeat-manifest";

// plugins/soleur/test/ → ../../.. is the worktree (repo) root
const REPO_ROOT = resolve(import.meta.dir, "../../..");
const INFRA_DIR = resolve(REPO_ROOT, "apps/web-platform/infra");
const WEB_PLATFORM_WORKFLOW = resolve(
  REPO_ROOT,
  ".github/workflows/apply-web-platform-infra.yml",
);

/** Strip `#` and `//` line comments, quote-aware (a quote toggle; terraform-target-parity.test.ts now has its own, template-aware lexer). */
function stripLineComment(line: string): string {
  let inStr = false;
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (c === '"' && line[i - 1] !== "\\") {
      inStr = !inStr;
      continue;
    }
    if (!inStr && c === "#") return line.slice(0, i);
    if (!inStr && c === "/" && line[i + 1] === "/") return line.slice(0, i);
  }
  return line;
}

function stripComments(text: string): string {
  return text.split("\n").map(stripLineComment).join("\n");
}

interface DiscoveredHeartbeat {
  name: string;
  paused: boolean;
  file: string;
}

/** Extract every `betteruptime_heartbeat` block (brace-matched) with its declared `paused`. */
function parseHeartbeats(stripped: string, file: string): DiscoveredHeartbeat[] {
  // Labels may be quoted or bare, and may contain hyphens (mirrors heartbeat-live-reconcile.ts's
  // resourceBlocks) — a narrower header silently skips a real declaration.
  const header =
    /resource\s+(?:"betteruptime_heartbeat"|betteruptime_heartbeat(?![A-Za-z0-9_-]))\s+(?:"([A-Za-z_][A-Za-z0-9_-]*)"|([A-Za-z_][A-Za-z0-9_-]*))\s*\{/g;
  const out: DiscoveredHeartbeat[] = [];
  let m: RegExpExecArray | null;
  while ((m = header.exec(stripped)) !== null) {
    const name = m[1] ?? m[2];
    const openBrace = header.lastIndex - 1;
    let depth = 0;
    let end = -1;
    for (let i = openBrace; i < stripped.length; i++) {
      if (stripped[i] === "{") depth++;
      else if (stripped[i] === "}") {
        depth--;
        if (depth === 0) {
          end = i;
          break;
        }
      }
    }
    if (end === -1) {
      throw new Error(`Unbalanced braces for betteruptime_heartbeat.${name}`);
    }
    const body = stripped.slice(openBrace, end + 1);
    const pm = /\bpaused\s*=\s*(true|false)\b/.exec(body);
    // A heartbeat with no explicit `paused` defaults to active (paused=false) in the provider —
    // the conservative (stricter) reading, so an omission cannot silently exempt a live heartbeat.
    out.push({ name, paused: pm ? pm[1] === "true" : false, file });
  }
  return out;
}

function listInfraTfFiles(): string[] {
  return readdirSync(INFRA_DIR)
    .filter((f) => f.endsWith(".tf"))
    .map((f) => resolve(INFRA_DIR, f));
}

function collectHeartbeats(
  files: string[] = listInfraTfFiles(),
): DiscoveredHeartbeat[] {
  const out: DiscoveredHeartbeat[] = [];
  for (const file of files) {
    out.push(...parseHeartbeats(stripComments(readFileSync(file, "utf8")), file));
  }
  return out;
}

/** Does the workflow enum offer `<choice>` as an apply_target option? */
function hasChoiceOption(workflow: string, choice: string): boolean {
  return new RegExp(`^\\s*-\\s*${choice}\\s*$`, "m").test(workflow);
}

/**
 * Strip a YAML/shell `#` comment from one line, quote-aware (#12879, Guard 3). A `#` opens a comment only
 * outside single and double quotes AND at the line start or after whitespace, so `${#arr[@]}` (a `{`
 * before it) and `"a#b"` are code, while `foo # -replace=...` is a comment. `//` is NOT a comment here:
 * workflow text carries URLs. An apostrophe INSIDE a word (a letter or digit on its left, a letter on its
 * right: `bastion's`, `don't`) is prose, and never opens single-quote state, only on a YAML `key: value`
 * line whose key is not `run` (a step name, a description). On every other line (a shell line of a `run`
 * block) it opens a quote exactly as bash reads it, so `a'b #' -replace=...` keeps its live `-replace`.
 */
function stripShellComment(line: string): string {
  let sq = false;
  let dq = false;
  const yamlProse = /^\s*(?:-\s+)?(?!run:)[A-Za-z_][A-Za-z0-9_-]*:\s/.test(line);
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (c === "'" && !dq) {
      const inWord = yamlProse && !sq && /[A-Za-z0-9]/.test(line[i - 1] ?? "") && /[A-Za-z]/.test(line[i + 1] ?? "");
      if (!inWord) sq = !sq;
    }
    else if (c === '"' && !sq && line[i - 1] !== "\\") dq = !dq;
    else if (c === "#" && !sq && !dq && (i === 0 || /\s/.test(line[i - 1]))) return line.slice(0, i);
  }
  return line;
}

/**
 * Does the workflow carry a `-replace='<server>'` line? Only CODE counts: comments are stripped first, so
 * a commented-out literal, or one left in prose, cannot satisfy the parity guard with nothing behind it
 * (#12879, Guard 3). Pure over its input.
 */
function hasReplaceLine(workflow: string, server: string): boolean {
  const esc = server.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const code = workflow.split("\n").map(stripShellComment).join("\n");
  return new RegExp(`-replace=['"]${esc}['"]`).test(code);
}

/** Reads one repo-relative file under `root`; throws on a symlink anywhere in the path, or anything not a file. */
function localReader(root: string): (rel: string) => string {
  const base = realpathSync(root);
  return (rel) => {
    const abs = resolve(base, rel);
    if (realpathSync(abs) !== abs) throw new Error(`not a plain file: ${rel}`);
    // One descriptor for the check and the read; O_NOFOLLOW refuses a symlink swapped in after realpath.
    const fd = openSync(abs, constants.O_RDONLY | constants.O_NOFOLLOW);
    try {
      if (!fstatSync(fd).isFile()) throw new Error(`not a plain file: ${rel}`);
      return readFileSync(fd, "utf8");
    } finally {
      closeSync(fd);
    }
  };
}
const readRepoFile = localReader(REPO_ROOT);

type YamlMap = Record<string, unknown>;
const asMap = (v: unknown): YamlMap | null =>
  typeof v === "object" && v !== null && !Array.isArray(v) ? (v as YamlMap) : null;

/** Parsed workflow, or null when it does not parse to a mapping. */
function parseWorkflow(text: string): YamlMap | null {
  try {
    return asMap(parseYaml(text));
  } catch {
    return null;
  }
}

/** The `run:` strings of one job's own steps, as one shell text. */
function jobRunText(job: YamlMap): string {
  const steps = Array.isArray(job.steps) ? job.steps : [];
  return steps
    .map((s) => asMap(s)?.run)
    .filter((r): r is string => typeof r === "string")
    .join("\n");
}

// The only two job-level `if` forms a dispatch job uses: one choice, or a parenthesised OR of choices.
// Anchored over the whole expression, so `!=`, `!(...)`, `&& false`, an extra conjunct or a bare `<eq>`
// never matches (CTO R7).
const EQ_RE = "inputs\\.apply_target == '[A-Za-z0-9_-]+'";
const DISPATCH_IF_RE = new RegExp(
  `^github\\.event_name == 'workflow_dispatch' && (?:${EQ_RE}|\\(${EQ_RE}(?: \\|\\| ${EQ_RE})+\\))$`,
);

function dispatchesChoice(ifExpr: unknown, choice: string): boolean {
  if (typeof ifExpr !== "string") return false;
  const norm = ifExpr.replace(/\s+/g, " ").trim();
  return DISPATCH_IF_RE.test(norm) && norm.includes(`inputs.apply_target == '${choice}'`);
}

function declaresWorkflowCall(on: unknown): boolean {
  if (Array.isArray(on)) return on.includes("workflow_call");
  return on === "workflow_call" || (asMap(on) !== null && "workflow_call" in asMap(on)!);
}

/**
 * Does the job that `choice` dispatches, inline or in the one local workflow it calls, run a live
 * `-replace='<server>'` (#13113, Guard 1)? Only the `run:` strings of steps are read, so YAML comments,
 * `name:` and `description:` text never count. One hop: a callee job that itself `uses:` is not followed.
 */
function hasReplaceRoute(
  workflow: string,
  choice: string,
  server: string,
  readLocal: (rel: string) => string = readRepoFile,
): boolean {
  const jobs = asMap(parseWorkflow(workflow)?.jobs);
  if (!jobs) return false;
  return Object.values(jobs).some((j) => {
    const job = asMap(j);
    if (!job || !dispatchesChoice(job.if, choice)) return false;
    // A `needs:` on a job a dispatch skips (`apply`) skips this one too. No declared route has one.
    if ("needs" in job) return false;
    if (!("uses" in job)) return hasReplaceLine(jobRunText(job), server);
    if (typeof job.uses !== "string" || !/^\.\/\.github\/workflows\/[\w.-]+\.yml$/.test(job.uses)) return false;
    let text: string;
    try {
      text = readLocal(job.uses.slice(2));
    } catch {
      return false;
    }
    const callee = parseWorkflow(text);
    if (!callee || !declaresWorkflowCall(callee.on)) return false;
    return Object.values(asMap(callee.jobs) ?? {}).some((cj) => {
      const calleeJob = asMap(cj);
      return calleeJob !== null && hasReplaceLine(jobRunText(calleeJob), server);
    });
  });
}

/**
 * Count lines in the repo (excluding knowledge-base/ prose) matching `re`.
 *
 * `git grep` exits 1 on "no match" — a NORMAL result here, not an error — and >1 on real failure,
 * so the two must not be conflated: swallowing all non-zero exits would make a broken grep look
 * like "zero consumers", i.e. would report an unfed heartbeat as correctly unfed for the wrong
 * reason. That is the same false-green this whole module exists to prevent, so it fails loud.
 */
function gitGrepCount(re: RegExp): number {
  try {
    const out = execFileSync(
      "git",
      // -P: the bake probe uses a negative lookahead, which POSIX ERE cannot express.
      // Tracked files only — irrelevant in CI, where the tree is always committed.
      ["grep", "-IPc", re.source, "--", ":!knowledge-base"],
      { cwd: REPO_ROOT, encoding: "utf8" },
    );
    return out
      .split("\n")
      .filter(Boolean)
      .reduce((sum, line) => {
        const n = Number(line.slice(line.lastIndexOf(":") + 1));
        // A NaN here would sum to NaN, make `> 0` false, and report NO violation — a silent
        // false-green, the exact class this module exists to kill. Fail loud instead.
        if (!Number.isFinite(n)) {
          throw new Error(`git grep -c produced an unparseable count line: ${JSON.stringify(line)}`);
        }
        return sum + n;
      }, 0);
  } catch (err: unknown) {
    const status = (err as { status?: number }).status;
    if (status === 1) return 0; // no match — the expected "still unfed" outcome
    throw new Error(`git grep failed (exit ${status}) for /${re.source}/`);
  }
}

/**
 * Strip `#` comment lines. The evidence check runs against this view, not the raw file.
 *
 * Load-bearing, and found by review: `inngest-heartbeat.timer` appears THREE times in its
 * bootstrap script — a variable assignment, the real `systemctl enable` line, and a COMMENT. A
 * raw-file substring check therefore stays GREEN after the arming line is deleted, satisfied by
 * the comment alone. That is prose standing in for a feeder — the exact fiction this module
 * exists to kill — reproduced inside the module's own enforcement.
 */
function stripCommentLines(text: string): string {
  return text
    .split("\n")
    .filter((l) => !/^\s*#/.test(l))
    .join("\n");
}

/**
 * The FEEDER guard (#6537) — the executable half of the arming claim.
 *
 * Forward (kind ∈ {cron,timer}): the evidence file must exist and, on its COMMENT-STRIPPED view,
 * contain the ARMING CONSTRUCT — the line that actually causes the feeder to run. Delete or rename
 * the feeder and this turns RED. A comment cannot satisfy it.
 *
 * Inverse (kind === "none"): the heartbeat must have no feeder by EITHER delivery route this repo
 * uses (see `feederDeliveryProbes`) — a Doppler-secret dereference OR a templatefile bake. This is
 * the forcing function #6537 lacked: the day someone ships a feeder for a heartbeat still declared
 * unfed, CI reds and makes them reconcile the row, instead of the feeder landing while the monitor
 * stays paused for 9 days. Both routes are checked because a deref-only guard would be blind to the
 * bake — which is the route #6537 itself made canonical.
 */
function checkFeeders(
  manifest: ManifestEntry[],
  fileExists: (rel: string) => boolean,
  readFile: (rel: string) => string,
  probeHit: (re: RegExp) => boolean,
): string[] {
  const violations: string[] = [];

  for (const e of manifest) {
    const f = e.feeder;

    if (f.kind === "cron" || f.kind === "timer") {
      // Two DISTINCT messages: "the evidence file is gone" and "the file is there but the feeder
      // is not in it" are different failures with different fixes, and collapsing them sends the
      // next reader looking in the wrong place. (grep -F distinguishes them by exit code — 2 vs 1
      // — for the same reason.)
      if (!fileExists(f.evidence.file)) {
        violations.push(
          `heartbeat "${e.name}": feeder evidence file "${f.evidence.file}" does not exist — the declared ${f.kind} cannot be arming it.`,
        );
        continue;
      }
      // Fixed-string containment (grep -F semantics) over code only: the pattern is a literal
      // arming construct, so regex interpretation would only invent metacharacter bugs.
      const evidenceCode = stripCommentLines(readFile(f.evidence.file));
      if (!evidenceCode.includes(f.evidence.pattern)) {
        violations.push(
          `heartbeat "${e.name}": "${f.evidence.file}" exists but its CODE does NOT contain the arming construct "${f.evidence.pattern}" — the ${f.kind} was renamed, removed, or survives only in a comment, so nothing feeds this heartbeat.`,
        );
        continue;
      }
      // A WORKFLOW feeder (ADR-117 amendment 2026-10-11, #9703) is only "running" if something starts it
      // and the script it names exists: a workflow with neither a schedule trigger nor a
      // WATCHDOG_DISPATCH_TABLE row (ADR-248), or one naming a script that is gone, is evidence in code
      // that never ran.
      if (f.evidence.file.startsWith(".github/workflows/")) {
        const base = f.evidence.file.slice(".github/workflows/".length);
        const hasSchedule = /^\s*schedule:/m.test(evidenceCode);
        let inTable = false;
        try {
          // The table is TypeScript: strip whole-line `//` comments (stripCommentLines handles `#` only).
          const tableCode = readFile("apps/web-platform/server/watchdog-dispatch-table.ts")
            .split("\n")
            .filter((l) => !/^\s*\/\//.test(l))
            .join("\n");
          inTable = tableCode.includes(`workflowFile: "${base}"`);
        } catch {
          inTable = false;
        }
        if (!hasSchedule && !inTable) {
          violations.push(
            `heartbeat "${e.name}": workflow feeder "${f.evidence.file}" has no \`schedule:\` trigger and no WATCHDOG_DISPATCH_TABLE row — nothing starts it, so the heartbeat is declared fed by a workflow that never runs.`,
          );
        }
        const script = f.evidence.pattern.replace(/^bash /, "");
        if (!fileExists(script)) {
          violations.push(
            `heartbeat "${e.name}": workflow feeder runs "${script}" but that file does not exist.`,
          );
        }
      }
      continue;
    }

    // kind === "none" — an honest declaration, but it costs an owner.
    if (!Number.isInteger(f.tracking_issue) || f.tracking_issue <= 0) {
      violations.push(
        `heartbeat "${e.name}": feeder.kind="none" requires a positive tracking_issue (who owns building the feeder — or deleting the heartbeat). An unfed monitor with no owner is exactly the #6537 shape.`,
      );
    }
    for (const probe of feederDeliveryProbes(e.name, f.url_secret)) {
      if (probeHit(probe)) {
        violations.push(
          `heartbeat "${e.name}": declared UNFED (feeder.kind="none") but /${probe.source}/ now matches — a feeder shipped. Reconcile this row to {kind:"cron"|"timer"} with its arming construct, then arm the heartbeat (verify a real ping lands BEFORE unpausing — #6210).`,
        );
      }
    }
  }

  return violations;
}

/**
 * The core guard. Returns a list of violation strings (empty === PASS). Pure over its inputs so
 * synthetic fixtures can drive it without touching the real files.
 */
function checkHeartbeatParity(
  discovered: DiscoveredHeartbeat[],
  manifest: ManifestEntry[],
  workflow: string,
  readLocal: (rel: string) => string = readRepoFile,
): string[] {
  const violations: string[] = [];
  const manifestByName = new Map(manifest.map((e) => [e.name, e]));
  const discoveredByName = new Map(discovered.map((d) => [d.name, d]));

  // (1a) discovered ⊆ manifest — every real heartbeat must be classified.
  for (const d of discovered) {
    if (!manifestByName.has(d.name)) {
      violations.push(
        `heartbeat "${d.name}" (in ${d.file}) is NOT in the MANIFEST — declare its arming + reprovision-path classification (#6242 recurrence guard).`,
      );
    }
  }
  // (1b) manifest ⊆ discovered — no stale manifest row for a removed heartbeat.
  for (const e of manifest) {
    if (!discoveredByName.has(e.name)) {
      violations.push(
        `manifest row "${e.name}" has no matching betteruptime_heartbeat in the .tf files — remove the stale row.`,
      );
    }
  }

  for (const e of manifest) {
    const d = discoveredByName.get(e.name);
    if (!d) continue; // already reported as stale above

    // (2) manifest paused must match SOURCE paused (drift guard).
    if (e.paused !== d.paused) {
      violations.push(
        `heartbeat "${e.name}": manifest declares paused=${e.paused} but the .tf source declares paused=${d.paused} — reconcile (an unpause in source must be reflected in the manifest so the path requirement re-evaluates).`,
      );
    }

    // (3) arming == "dedicated-host-boot" → the replace path must exist, INDEPENDENT of the
    // declared `paused` value. This is deliberately stricter than "non-paused MUST have a path":
    // 4 of 6 heartbeats carry `lifecycle { ignore_changes = [paused] }` (git_data_prd,
    // inngest_prd, registry_prd, registry_disk_prd), which DECOUPLES the .tf `paused` value from
    // the live Better Stack state — the established pattern ships boot-armed heartbeats
    // `paused = true` and UI-unpauses them after first deploy, and Terraform never reconciles it.
    // So source `paused` is only a LOWER BOUND on liveness; keying the path requirement on it
    // would leave the exact #6238 hole open (a future paused=true + ignore_changes + UI-unpaused
    // boot-armed heartbeat with no path). Requiring the path for the whole boot-armed class closes
    // that hole and stays green today (inngest is paused but HAS a path; registry_disk is
    // non-paused and HAS a path). Corroborated by security-sentinel P3 + pattern-recognition F4.
    const requiresPath = e.arming === "dedicated-host-boot";

    if (requiresPath) {
      if (!e.replace_target) {
        violations.push(
          `heartbeat "${e.name}" is arming=dedicated-host-boot but declares no replace_target — a boot-armed heartbeat MUST have a <host>-host-replace path regardless of its source \`paused\` value (ignore_changes=[paused] decouples source from live state; the #6238 class).`,
        );
      } else {
        if (!hasChoiceOption(workflow, e.replace_target.choice)) {
          violations.push(
            `heartbeat "${e.name}": replace_target choice "${e.replace_target.choice}" is not an apply_target option in the workflow.`,
          );
        }
        if (!hasReplaceRoute(workflow, e.replace_target.choice, e.replace_target.server, readLocal)) {
          violations.push(
            `heartbeat "${e.name}": no live \`-replace='${e.replace_target.server}'\` in the job that choice "${e.replace_target.choice}" dispatches (inline, or in the local workflow it calls).`,
          );
        }
      }
    } else {
      // Every non-dedicated-host-boot entry (web-host-cron / app-emit / external-probe) is exempt
      // from the path requirement — its remediation is a web-host/container ci-deploy or an
      // external probe, never a dedicated-host reprovision — and must carry an exempt_reason.
      if (!e.exempt_reason) {
        violations.push(
          `heartbeat "${e.name}" is exempt from the path requirement (arming=${e.arming}) but records no exempt_reason.`,
        );
      }
    }
  }
  return violations;
}

describe("heartbeat reprovision-parity guard — current state (#6242, ADR-103)", () => {
  const workflow = readFileSync(WEB_PLATFORM_WORKFLOW, "utf8");

  test("every discovered heartbeat is classified and the invariant holds", () => {
    const discovered = collectHeartbeats();
    const violations = checkHeartbeatParity(discovered, MANIFEST, workflow);
    expect(violations).toEqual([]);
  });

  test("the manifest covers exactly the discovered heartbeats (no orphans either way)", () => {
    // Derived, never a hardcoded census. A literal `toBe(6)` was removed here (#6537 review): the
    // set assertions (1a)/(1b) above ALREADY red on an un-manifested 7th heartbeat, with a far
    // better message — while the literal ALSO reds on a sibling who does the work CORRECTLY
    // (adds the .tf AND the row), and turns main red behind them if this branch merges first.
    // That is the all-members-drift-guard-vs-concurrent-sibling trap; the literal bought nothing
    // the set assertions don't, and cost that.
    expect(MANIFEST.length).toBe(collectHeartbeats().length);
  });

  test("inngest_server_probe carries no arming_pending at runtime (armed 2026-10-12, #9703)", () => {
    // The runtime twin of apps/web-platform/infra/inngest-server-probe-heartbeat.test.sh section (h):
    // that one greps source text, which a spread, a computed key or a post-assignment evades, and its
    // CI path filter does not cover an edit to heartbeat-manifest.ts alone. heartbeat-live-reconcile.ts
    // reads `row.arming_pending` off this same array, so re-adding it here hides a re-pause of the
    // heartbeat from the nightly reconcile. Exactly one row, so a duplicate row cannot mask the check.
    const rows = MANIFEST.filter((e) => e.name === "inngest_server_probe");
    expect(rows.length).toBe(1);
    expect(rows[0].arming_pending).toBeUndefined();
  });

  test("registry_disk_prd is the only dedicated-host-boot heartbeat that is SOURCE-unpaused", () => {
    // Named for what it measures. `paused` here is parsed from .tf SOURCE, and this module's own
    // premise is that source != live: inngest_prd is source-paused and LIVE unpaused. Calling this
    // set "live" would be the same species of false claim the PR exists to correct.
    const discovered = collectHeartbeats();
    const sourceUnpaused = MANIFEST.filter(
      (e) =>
        e.arming === "dedicated-host-boot" &&
        !discovered.find((d) => d.name === e.name)!.paused,
    ).map((e) => e.name);
    expect(sourceUnpaused).toEqual(["registry_disk_prd"]);
  });
});

describe("feeder manifest — every arming claim is executable (#6537)", () => {
  const realExists = (rel: string) => existsSync(resolve(REPO_ROOT, rel));
  const realRead = (rel: string) => readFileSync(resolve(REPO_ROOT, rel), "utf8");
  const realProbe = (re: RegExp) => gitGrepCount(re) > 0;

  test("every declared feeder's evidence resolves, and every unfed row is honest", () => {
    expect(checkFeeders(MANIFEST, realExists, realRead, realProbe)).toEqual([]);
  });

  test("every heartbeat declares a feeder (no silent omission)", () => {
    for (const e of MANIFEST) {
      expect(e.feeder).toBeDefined();
      expect(["cron", "timer", "none"]).toContain(e.feeder.kind);
    }
  });

  test("registry_prd is FED by the on-host timer and is dedicated-host-boot (#6537's fix)", () => {
    // The row this PR inverts. Before: arming="web-host-cron" + an exempt_reason citing a probe
    // cron that was never written — which is where the bug hid for 9 days. After: armed by the
    // registry's own cloud-init, which makes the replace_target requirement fire (intended).
    const e = MANIFEST.find((m) => m.name === "registry_prd")!;
    expect(e.arming).toBe("dedicated-host-boot");
    expect(e.feeder.kind).toBe("timer");
    expect(e.replace_target).toEqual({
      choice: "registry-host-replace",
      server: "hcloud_server.registry",
    });
    // A dedicated-host-boot row must NOT carry an exempt_reason — it is not exempt.
    expect(e.exempt_reason).toBeUndefined();
  });

  // The bastion row (#13113). `arming_pending` may be absent (the record PR after arming deletes it); a present
  // one must be exactly this, so its expiry cannot be pushed out of reach.
  const bastionRowProblems = (e: ManifestEntry): string[] => {
    const v: string[] = [];
    if (e.arming !== "dedicated-host-boot") v.push("arming");
    if (JSON.stringify(e.feeder) !== '{"kind":"timer","evidence":{"file":"apps/web-platform/infra/bastion-cloud-init.yml","pattern":"systemctl enable --now bastion-heartbeat.timer"}}') v.push("feeder");
    if (e.replace_target?.choice !== "bastion-host-replace" || e.replace_target.server !== "hcloud_server.bastion") v.push("replace_target");
    if (e.exempt_reason !== undefined) v.push("exempt_reason");
    const p = e.arming_pending;
    if (p !== undefined && (p.tracking_issue !== 13113 || p.expires !== "2027-02-15")) v.push("arming_pending");
    return v;
  };

  test("bastion is FED by the on-host timer and is dedicated-host-boot, its pending window fixed (#13113)", () => {
    const rows = MANIFEST.filter((m) => m.name === "bastion");
    expect(rows.length).toBe(1);
    expect(bastionRowProblems(rows[0])).toEqual([]);
    // Controls, on a synthetic copy so they outlive the record PR: the pin accepts an absent pending window
    // and names each drift.
    const pending = { tracking_issue: 13113, expires: "2027-02-15" };
    const row: ManifestEntry = { ...rows[0], arming_pending: pending };
    expect(bastionRowProblems(row)).toEqual([]);
    expect(bastionRowProblems({ ...row, arming_pending: undefined })).toEqual([]);
    const bad: Array<[string, Partial<ManifestEntry>]> = [
      ["arming", { arming: "external-probe" }],
      ["feeder", { feeder: { kind: "none", url_secret: null, tracking_issue: 13113 } }],
      ["replace_target", { replace_target: { choice: "registry-host-replace", server: "hcloud_server.bastion" } }],
      ["replace_target", { replace_target: { choice: "bastion-host-replace", server: "hcloud_server.registry" } }],
      ["replace_target", { replace_target: undefined }],
      ["exempt_reason", { exempt_reason: "x" }],
      ["arming_pending", { arming_pending: { ...pending, expires: "2099-01-01" } }],
      ["arming_pending", { arming_pending: { tracking_issue: 13113 } }],
      ["arming_pending", { arming_pending: { ...pending, tracking_issue: 1 } }],
    ];
    expect(bad.length).toBe(9);
    for (const [want, edit] of bad) expect([edit, bastionRowProblems({ ...row, ...edit })]).toEqual([edit, [want]]);
  });

  test("git_data_prd is now FED by the web-host probe timer — the tripwire fired and was reconciled (#6548)", () => {
    // Was the "still unfed by BOTH routes" tripwire. #5274 PR C (#6548) shipped web-git-data-probe.sh,
    // which dereferences GIT_DATA_HEARTBEAT_URL — so the deref route now matches, EXACTLY the forcing
    // function #6537 designed firing. The row is reconciled from {kind:"none"} to a timer feeder;
    // assert the flip landed AND the deref route is genuinely live (the tripwire's inverse).
    const e = MANIFEST.find((m) => m.name === "git_data_prd")!;
    expect(e.feeder.kind).toBe("timer");
    if (e.feeder.kind === "timer") {
      expect(e.feeder.evidence.file).toBe("apps/web-platform/infra/server.tf");
      expect(e.feeder.evidence.pattern).toBe("systemctl enable --now web-git-data-probe.timer");
    }
    expect(gitGrepCount(/\$\{?GIT_DATA_HEARTBEAT_URL\}?/)).toBeGreaterThan(0);
  });

  test("the guard is DEREFERENCE- and BAKE-anchored, not name-anchored (the traps it replaces)", () => {
    // Trap 1 — name-anchored counting. A bare-name grep for GIT_DATA_HEARTBEAT_URL matches the
    // secret's own `name =` definition, the WEB_*_KEY indirection var names, and operator prose —
    // none of which is a feeder. The deref grep matches only the real read. #5274 PR C (#6548)
    // shipped the probe, so git_data is now FED: BOTH counts are > 0, but the bare-name count
    // STRICTLY EXCEEDS the deref count — the extra hits are definitions/prose, exactly the
    // over-counting a name-anchored guard would have mistaken for feeders.
    const gitDataBareName = gitGrepCount(/GIT_DATA_HEARTBEAT_URL/);
    const gitDataDeref = gitGrepCount(/\$\{?GIT_DATA_HEARTBEAT_URL\}?/);
    expect(gitDataDeref).toBeGreaterThan(0); // the probe now dereferences it for real (#6548)
    expect(gitDataBareName).toBeGreaterThan(gitDataDeref); // bare-name over-counts defs + prose
    // Positive control: inngest also dereferences its URL for real.
    expect(gitGrepCount(/\$\{?INNGEST_HEARTBEAT_URL\}?/)).toBeGreaterThan(0);

    // Trap 2 — deref-only blindness. registry_prd's feeder BAKES its URL via templatefile and
    // dereferences nothing, so a deref-only guard is blind to the very route #6537 canonized.
    // The bake probe sees it; and it must NOT fire on a `value =` secret/output definition.
    const [registryBake] = feederDeliveryProbes("registry_prd", null);
    expect(gitGrepCount(registryBake)).toBeGreaterThan(0);
    const [gitDataBake] = feederDeliveryProbes("git_data_prd", null);
    expect(gitGrepCount(gitDataBake)).toBe(0); // only `value = ...url` exists — a definition
  });
});

/**
 * Evidence SHAPE — a two-arm alternation, each arm bound on BOTH file and pattern (#9703):
 *  - on-host arm: a timer-enable line or a `cron.d` drop-in delivered by a file under
 *    apps/web-platform/infra/ (the original #6537 shapes);
 *  - repo-side arm: a clock-dispatched verifier workflow (`.github/workflows/<x>.yml`) whose
 *    arming construct is a `bash scripts/<x>.sh` invocation on a run line.
 * A free-form pattern, or a path outside these two homes, matches neither arm. The pairing is what
 * keeps the relaxation a shape rather than a hole: a workflow path with an infra-style pattern (or
 * the reverse) is rejected.
 */
const ON_HOST_EVIDENCE = {
  file: /^apps\/web-platform\/infra\//,
  pattern: /^(systemctl enable --now [\w.-]+\.timer|- path: \/etc\/cron\.d\/[\w.-]+)$/,
};
const REPO_WORKFLOW_EVIDENCE = {
  file: /^\.github\/workflows\/[\w.-]+\.yml$/,
  pattern: /^bash scripts\/[\w.-]+\.sh$/,
};
function evidenceShapeOk(file: string, pattern: string): boolean {
  return (
    (ON_HOST_EVIDENCE.file.test(file) && ON_HOST_EVIDENCE.pattern.test(pattern)) ||
    (REPO_WORKFLOW_EVIDENCE.file.test(file) && REPO_WORKFLOW_EVIDENCE.pattern.test(pattern))
  );
}

describe("feeder guard is load-bearing (non-vacuity, #6537)", () => {
  const exists = (rel: string) => existsSync(resolve(REPO_ROOT, rel));
  const read = (rel: string) => readFileSync(resolve(REPO_ROOT, rel), "utf8");
  const noFeeder = () => false;

  const base: ManifestEntry = {
    name: "synthetic_prd",
    arming: "dedicated-host-boot",
    paused: true,
    feeder: {
      kind: "timer",
      evidence: {
        file: "apps/web-platform/infra/cloud-init-registry.yml",
        pattern: "systemctl enable --now zot-liveness-heartbeat.timer",
      },
    },
    replace_target: { choice: "registry-host-replace", server: "hcloud_server.registry" },
  };

  test("a feeder whose evidence FILE is missing FAILS", () => {
    const m: ManifestEntry[] = [
      { ...base, feeder: { kind: "timer", evidence: { file: "apps/web-platform/infra/does-not-exist.yml", pattern: "x.timer" } } },
    ];
    const v = checkFeeders(m, exists, read, noFeeder);
    expect(v.some((x) => x.includes("does not exist"))).toBe(true);
  });

  test("a feeder whose ARMING CONSTRUCT is absent FAILS — with a DIFFERENT message than a missing file", () => {
    // The drift case that matters: the file survives a refactor, the unit is renamed, and the
    // heartbeat silently stops being fed. Distinct message => the reader looks IN the file, not
    // FOR the file.
    const m: ManifestEntry[] = [
      { ...base, feeder: { kind: "timer", evidence: { file: "apps/web-platform/infra/cloud-init-registry.yml", pattern: "systemctl enable --now renamed-away.timer" } } },
    ];
    const v = checkFeeders(m, exists, read, noFeeder);
    expect(v.some((x) => x.includes("does NOT contain"))).toBe(true);
    expect(v.some((x) => x.includes("does not exist"))).toBe(false);
  });

  test("a COMMENT mentioning the unit does NOT satisfy the evidence check", () => {
    // The class review caught: `inngest-heartbeat.timer` occurs 3x in its bootstrap script and one
    // is a comment, so a raw-file substring check stays green after the arming line is deleted —
    // prose standing in for a feeder, inside the guard built to kill prose. The comment-stripped
    // view is what closes it. `# Posted to Better Stack every 60s by inngest-heartbeat.timer.` is
    // a real comment in that file; a bare-name pattern would match it, the arming construct
    // cannot.
    const m: ManifestEntry[] = [
      { ...base, feeder: { kind: "timer", evidence: { file: "apps/web-platform/infra/inngest-bootstrap.sh", pattern: "Posted to Better Stack every 60s" } } },
    ];
    const v = checkFeeders(m, exists, read, noFeeder);
    expect(v.some((x) => x.includes("does NOT contain"))).toBe(true);
  });

  test("an unfed row with NO tracking issue FAILS (no owner => the #6537 shape)", () => {
    const m: ManifestEntry[] = [
      { name: "orphan_prd", arming: "app-emit", paused: true, exempt_reason: "x", feeder: { kind: "none", url_secret: null, tracking_issue: 0 } },
    ];
    const v = checkFeeders(m, exists, read, noFeeder);
    expect(v.some((x) => x.includes("positive tracking_issue"))).toBe(true);
  });

  test("an unfed row that GAINS a feeder FAILS — the forcing function, on either delivery route", () => {
    // Simulates #5274 PR C shipping the git-data probe while the row still claims "none". This is
    // the assertion whose ABSENCE let registry_prd sit paused for 9 days while its comment claimed
    // a feeder existed.
    const m: ManifestEntry[] = [
      { name: "unfed_prd", arming: "web-host-cron", paused: true, exempt_reason: "x", feeder: { kind: "none", url_secret: "SOME_HEARTBEAT_URL", tracking_issue: 1 } },
    ];
    const v = checkFeeders(m, exists, read, () => true);
    expect(v.some((x) => x.includes("a feeder shipped"))).toBe(true);
  });

  test("the real manifest's evidence patterns are ARMING CONSTRUCTS, not bare names or boilerplate", () => {
    // Replaces a `pattern.length > 8` proxy that certified LENGTH, not specificity: review showed
    // "permissions" (11 chars, 9 hits in the same file) satisfied it. A pattern must be the
    // construct that ARMS the feeder, and must occur a bounded number of times in its own file —
    // boilerplate like `root:root` occurs everywhere and would prove nothing.
    for (const e of MANIFEST) {
      if (e.feeder.kind === "none") continue;
      const { file, pattern } = e.feeder.evidence;
      expect(evidenceShapeOk(file, pattern), `${e.name}: evidence ${file} / ${pattern} matches neither the on-host arm nor the repo-workflow arm`).toBe(true);
      const hits = stripCommentLines(read(file)).split(pattern).length - 1;
      expect(hits).toBeGreaterThan(0);
      expect(hits).toBeLessThanOrEqual(2); // bounded: a pattern matching everywhere proves nothing
    }
  });

  test("the evidence-shape alternation is a SHAPE, not one literal, and stays bound on both file and pattern (#9703 G3)", () => {
    // Must-PASS non-canonical: a DIFFERENT workflow filename and script name of the allowed shapes.
    expect(evidenceShapeOk(".github/workflows/scheduled-other-feeder.yml", "bash scripts/other-feeder.sh")).toBe(true);
    // The original on-host arm is unchanged.
    expect(evidenceShapeOk("apps/web-platform/infra/server.tf", "systemctl enable --now web-git-data-probe.timer")).toBe(true);
    // A non-workflow, non-infra path is rejected even with a valid pattern.
    expect(evidenceShapeOk("scripts/x.yml", "bash scripts/x.sh")).toBe(false);
    // A free-form pattern is rejected even with a valid workflow path.
    expect(evidenceShapeOk(".github/workflows/scheduled-x.yml", "echo bash scripts/x.sh")).toBe(false);
    expect(evidenceShapeOk(".github/workflows/scheduled-x.yml", "bash scripts/x.sh --flag")).toBe(false);
    // The arms are PAIRED: an infra file with a workflow-style pattern, and the reverse, match neither.
    expect(evidenceShapeOk("apps/web-platform/infra/server.tf", "bash scripts/x.sh")).toBe(false);
    expect(evidenceShapeOk(".github/workflows/scheduled-x.yml", "systemctl enable --now x.timer")).toBe(false);
    // Nested path traversal / subdirectory is not a workflow file.
    expect(evidenceShapeOk(".github/workflows/sub/x.yml", "bash scripts/x.sh")).toBe(false);
  });

  test("a workflow feeder whose script invocation is ABSENT or only in a comment FAILS checkFeeders (#9703 Guard 2 suite mutation)", () => {
    const wfBase: ManifestEntry = {
      name: "synthetic_workflow_fed",
      arming: "external-probe",
      paused: true,
      exempt_reason: "x",
      feeder: {
        kind: "cron",
        evidence: { file: ".github/workflows/scheduled-x.yml", pattern: "bash scripts/x.sh" },
      },
    };
    const wfExists = () => true;
    const scheduled = (run: string) => `on:\n  schedule:\n    - cron: '*/15 * * * *'\njobs:\n  a:\n    steps:\n${run}`;
    // Absent entirely: the "survives only in a comment / absent" violation must fire.
    const absent = checkFeeders([wfBase], wfExists, () => scheduled("      - run: echo hi\n"), noFeeder);
    expect(absent.some((x) => x.includes("does NOT contain"))).toBe(true);
    // Only in a comment line: stripCommentLines must hide it.
    const commented = checkFeeders([wfBase], wfExists, () => scheduled("      # bash scripts/x.sh\n      - run: echo hi\n"), noFeeder);
    expect(commented.some((x) => x.includes("does NOT contain"))).toBe(true);
    // Present on a run line: passes (a regex-relaxed-to-match-everything check could not tell these apart).
    const present = checkFeeders([wfBase], wfExists, () => scheduled("      - run: bash scripts/x.sh\n"), noFeeder);
    expect(present).toEqual([]);
    // Nothing starts it: workflow_dispatch only, and no dispatch-table row => FAIL (the ADR-117 rule).
    const dispatchOnly = checkFeeders(
      [wfBase],
      wfExists,
      (rel) => (rel.endsWith("watchdog-dispatch-table.ts") ? "export const T = [];" : "on:\n  workflow_dispatch: {}\njobs:\n  a:\n    steps:\n      - run: bash scripts/x.sh\n"),
      noFeeder,
    );
    expect(dispatchOnly.some((x) => x.includes("nothing starts it"))).toBe(true);
    // A row that exists only in a COMMENT is not a row.
    const commentedRow = checkFeeders(
      [wfBase],
      wfExists,
      (rel) => (rel.endsWith("watchdog-dispatch-table.ts") ? '// workflowFile: "scheduled-x.yml",' : "on:\n  workflow_dispatch: {}\njobs:\n  a:\n    steps:\n      - run: bash scripts/x.sh\n"),
      noFeeder,
    );
    expect(commentedRow.some((x) => x.includes("nothing starts it"))).toBe(true);
    // The same workflow with a dispatch-table row is clocked, so it passes.
    const clocked = checkFeeders(
      [wfBase],
      wfExists,
      (rel) => (rel.endsWith("watchdog-dispatch-table.ts") ? 'workflowFile: "scheduled-x.yml",' : "on:\n  workflow_dispatch: {}\njobs:\n  a:\n    steps:\n      - run: bash scripts/x.sh\n"),
      noFeeder,
    );
    expect(clocked).toEqual([]);
    // The script it names is gone => FAIL.
    const noScript = checkFeeders(
      [wfBase],
      (rel) => rel !== "scripts/x.sh",
      () => scheduled("      - run: bash scripts/x.sh\n"),
      noFeeder,
    );
    expect(noScript.some((x) => x.includes("does not exist"))).toBe(true);
    // A DIFFERENT workflow filename and script name of the allowed shapes also passes end to end.
    const other: ManifestEntry = {
      ...wfBase,
      feeder: { kind: "cron", evidence: { file: ".github/workflows/scheduled-y.yml", pattern: "bash scripts/y-feeder.sh" } },
    };
    expect(checkFeeders([other], wfExists, () => scheduled("      - run: bash scripts/y-feeder.sh\n"), noFeeder)).toEqual([]);
  });
});

describe("hasReplaceLine reads code, never comments (Guard 3, #12879)", () => {
  const x = "hcloud_server.x";
  test("row 1: the literal on a real line counts", () => {
    expect(hasReplaceLine("          replace_args=(-replace='hcloud_server.x')\n", x)).toBe(true);
  });
  test("row 2: the literal only in a full-line # comment does not count", () => {
    expect(hasReplaceLine("          # replace_args=(-replace='hcloud_server.x')\n", x)).toBe(false);
  });
  test("a trailing comment carrying the literal does not count", () => {
    expect(hasReplaceLine("          foo # -replace='hcloud_server.x'\n", x)).toBe(false);
  });
  test("row 3: a # inside quotes before the literal is not a comment", () => {
    expect(hasReplaceLine(`          echo "a#b" -replace='hcloud_server.x'\n`, x)).toBe(true);
  });
  test("${# (an array length) is not a comment", () => {
    expect(hasReplaceLine("          [[ ${#a[@]} -gt 0 ]] && x=(-replace='hcloud_server.x')\n", x)).toBe(true);
  });
  test("a # inside single quotes is not a comment", () => {
    expect(hasReplaceLine("          echo 'a #b' -replace='hcloud_server.x'\n", x)).toBe(true);
  });
  test("an apostrophe inside a word does not open quote state, so the comment after it is still a comment", () => {
    expect(hasReplaceLine("      - name: Replace the bastion's host # -replace='hcloud_server.x'\n", x)).toBe(false);
  });
  test("control: a quote that opens after = still hides a # (so the apostrophe rule is not a blanket ignore)", () => {
    expect(hasReplaceLine("          y='it #s' -replace='hcloud_server.x'\n", x)).toBe(true);
  });
  test("control: a quote that opens inside a shell word still hides a # (the -replace after it is live)", () => {
    expect(hasReplaceLine("          terraform plan -target=a'b #' -replace='hcloud_server.x'\n", x)).toBe(true);
    expect(hasReplaceLine("      - run: terraform plan -target=a'b #' -replace='hcloud_server.x'\n", x)).toBe(true);
  });
  test("control: the same shell word with its quote closed leaves the # a comment", () => {
    expect(hasReplaceLine("          terraform plan -target=a'b' # -replace='hcloud_server.x'\n", x)).toBe(false);
  });
  test("an empty workflow text matches nothing", () => {
    expect(hasReplaceLine("", x)).toBe(false);
  });
  test("row 4: every declared dedicated-host row resolves to a live -replace in the job its choice dispatches", () => {
    const wf = readFileSync(WEB_PLATFORM_WORKFLOW, "utf8");
    const targets = MANIFEST.filter((e) => e.arming === "dedicated-host-boot" && e.replace_target).map((e) => e.replace_target!);
    expect(targets.length).toBeGreaterThan(0);
    for (const t of targets) expect([t, hasReplaceRoute(wf, t.choice, t.server)]).toEqual([t, true]);
  });
});

// Guard 1 (#13113): a heartbeat's replace route is read from the job its own choice dispatches. Every
// fixture goes through hasReplaceRoute AND checkHeartbeatParity, so a guard that stops calling the resolver
// reds here too (row 9).
describe("hasReplaceRoute resolves a choice to the job it dispatches (Guard 1, #13113)", () => {
  const CHOICE = "x-host-replace";
  const SERVER = "hcloud_server.x";
  const LIVE = "terraform plan -replace='hcloud_server.x' -out=tfplan";
  const CALLEE = ".github/workflows/x-host-replace.yml";
  const EQ = `inputs.apply_target == '${CHOICE}'`;
  const ON_EQ = `github.event_name == 'workflow_dispatch' && ${EQ}`;

  type Reader = (rel: string) => string;
  const unread: Reader = (rel) => {
    throw new Error(`unexpected read of ${rel}`);
  };
  const files = (m: Record<string, string>): Reader => (rel) => {
    if (!(rel in m)) throw new Error(`no such file: ${rel}`);
    return m[rel];
  };
  const step = (run: string) => `    steps:\n      - name: plan\n        run: |\n          set -e\n          ${run}\n`;
  const job = (id: string, ifExpr: string | null, body: string) =>
    `  ${id}:\n${ifExpr === null ? "" : `    if: ${JSON.stringify(ifExpr)}\n`}${body}`;
  const caller = (...jobs: string[]) =>
    `on:\n  workflow_dispatch:\n    inputs:\n      apply_target:\n        type: choice\n        options:\n          - ${CHOICE}\n          - y-host-replace\njobs:\n${jobs.join("")}`;
  const uses = (ref: string, note = "") => `    # caller note ${note}\n    uses: ${ref}\n`;
  const callee = (jobs: string, on = "on:\n  workflow_call:\n    inputs: {}\n") => `${on}jobs:\n${jobs}`;
  const LOCAL = `./${CALLEE}`;
  const calls = caller(job("x_replace", ON_EQ, uses(LOCAL)));
  const GOOD = callee(job("x_replace", null, step(LIVE)));

  const parity = (wf: string, read: Reader, server = SERVER) =>
    checkHeartbeatParity(
      [{ name: "x_prd", paused: true, file: "synthetic.tf" }],
      [
        {
          name: "x_prd",
          arming: "dedicated-host-boot",
          paused: true,
          feeder: { kind: "none", url_secret: null, tracking_issue: 13113 },
          replace_target: { choice: CHOICE, server },
        },
      ],
      wf,
      read,
    );
  const expectPass = (wf: string, read: Reader, label = "") => {
    expect([label, hasReplaceRoute(wf, CHOICE, SERVER, read)]).toEqual([label, true]);
    expect([label, parity(wf, read)]).toEqual([label, []]);
  };
  const expectRed = (wf: string, read: Reader, label = "") => {
    expect([label, hasReplaceRoute(wf, CHOICE, SERVER, read)]).toEqual([label, false]);
    const v = parity(wf, read);
    expect([label, v.length]).toEqual([label, 1]);
    expect(v[0]).toContain(`no live \`-replace='${SERVER}'\``);
  };

  test("row 1: the literal on a real callee run line passes", () => {
    expectPass(calls, files({ [CALLEE]: GOOD }));
  });

  test("row 2: the literal only in a caller comment is RED", () => {
    expectRed(
      caller(job("x_replace", ON_EQ, uses(LOCAL, LIVE))),
      files({ [CALLEE]: callee(job("x_replace", null, step("terraform plan"))) }),
    );
  });

  test("row 3: the literal only in a callee comment is RED, as YAML and as shell", () => {
    expectRed(calls, files({ [CALLEE]: `# ${LIVE}\n${callee(job("x_replace", null, `    # ${LIVE}\n${step("terraform plan")}`))}` }), "yaml");
    expectRed(calls, files({ [CALLEE]: callee(job("x_replace", null, step(`# ${LIVE}`))) }), "shell line");
    expectRed(calls, files({ [CALLEE]: callee(job("x_replace", null, step(`terraform plan # ${LIVE}`))) }), "shell trailing");
  });

  test("row 4: a remote callee is RED and is never read", () => {
    const refs = [
      `org/repo/${CALLEE}@0123456789abcdef0123456789abcdef01234567`,
      `${LOCAL}@main`,
      `./other/../${CALLEE}`,
      "./.github/workflows/sub/x-host-replace.yml",
      CALLEE,
    ];
    for (const ref of refs) {
      let reads = 0;
      const spy: Reader = () => {
        reads++;
        return GOOD;
      };
      expectRed(caller(job("x_replace", ON_EQ, uses(ref))), spy, ref);
      expect([ref, reads]).toEqual([ref, 0]);
    }
  });

  test("row 5: the literal only in a different choice's callee is RED", () => {
    const other = ".github/workflows/y-host-replace.yml";
    expectRed(
      caller(
        job("x_replace", ON_EQ, uses(LOCAL)),
        job("y_replace", ON_EQ.replace(CHOICE, "y-host-replace"), uses(`./${other}`)),
      ),
      files({ [CALLEE]: callee(job("x_replace", null, step("terraform plan"))), [other]: GOOD }),
    );
  });

  test("row 6: the literal only in a different choice's inline job is RED", () => {
    expectRed(
      caller(
        job("x_replace", ON_EQ, step("terraform plan")),
        job("y_replace", ON_EQ.replace(CHOICE, "y-host-replace"), step(LIVE)),
      ),
      unread,
    );
    // No job for the choice at all: zero candidates is RED.
    expectRed(caller(job("y_replace", ON_EQ.replace(CHOICE, "y-host-replace"), step(LIVE))), unread, "zero candidates");
  });

  const inline = (ifExpr: string | null) => caller(job("x_replace", ifExpr, step(LIVE)));
  test("row 7: an `if` outside the two dispatch forms is RED; only the `if` differs from the PASS twin", () => {
    expectPass(inline(ON_EQ), unread, "PASS twin");
    const bad: Array<string | null> = [
      ON_EQ.replace("inputs.apply_target ==", "inputs.apply_target !="),
      `github.event_name == 'workflow_dispatch' && !(${EQ})`,
      `!(${ON_EQ})`,
      EQ,
      `(${EQ})`,
      `github.event_name == 'workflow_dispatch' && (${EQ})`,
      `${ON_EQ} && false`,
      `false && ${ON_EQ}`,
      `${ON_EQ} && inputs.plan_only == false`,
      `${ON_EQ} || ${EQ}`,
      `github.event_name == 'workflow_dispatch' && (${EQ} || inputs.apply_target == 'y') && false`,
      `github.event_name == 'workflow_dispatch' && (${EQ} || true)`,
      `github.event_name == 'workflow_dispatch' && (${EQ} && inputs.apply_target == 'y')`,
      `github.event_name != 'workflow_dispatch' && ${EQ}`,
      `github.event_name == 'push' && ${EQ}`,
      `\${{ ${ON_EQ} }}`,
      ON_EQ.replace(CHOICE, `${CHOICE}-2`),
      ON_EQ.replace(CHOICE, `not-${CHOICE}`),
      null,
    ];
    for (const b of bad) expectRed(inline(b), unread, String(b));
  });

  test("row 12: a dispatch job that `needs:` a job the dispatch skips is RED, calling or inline", () => {
    const apply = job("apply", "github.event_name == 'push'", step("true"));
    for (const needs of ["    needs: [apply]\n", "    needs: apply\n"]) {
      expectRed(caller(apply, job("x_replace", ON_EQ, needs + uses(LOCAL))), files({ [CALLEE]: GOOD }), `calling ${needs}`);
      expectRed(caller(apply, job("x_replace", ON_EQ, needs + step(LIVE))), unread, `inline ${needs}`);
    }
    // The same two with the needs line gone pass.
    expectPass(caller(apply, job("x_replace", ON_EQ, uses(LOCAL))), files({ [CALLEE]: GOOD }), "calling");
    expectPass(caller(apply, job("x_replace", ON_EQ, step(LIVE))), unread, "inline");
  });

  test("row 8: a second manifest row with no route is RED by name after a compliant first", () => {
    const wf = caller(
      job("x_replace", ON_EQ, step(LIVE)),
      job("y_replace", ON_EQ.replace(CHOICE, "y-host-replace"), step("terraform plan")),
    );
    const row = (name: string, choice: string, server: string): ManifestEntry => ({
      name,
      arming: "dedicated-host-boot",
      paused: true,
      feeder: { kind: "none", url_secret: null, tracking_issue: 13113 },
      replace_target: { choice, server },
    });
    const v = checkHeartbeatParity(
      [
        { name: "x_prd", paused: true, file: "synthetic.tf" },
        { name: "y_prd", paused: true, file: "synthetic.tf" },
      ],
      [row("x_prd", CHOICE, SERVER), row("y_prd", "y-host-replace", "hcloud_server.y")],
      wf,
      unread,
    );
    expect(v.length).toBe(1);
    expect(v[0]).toContain('"y_prd"');
  });

  test("row 10: a callee that cannot be trusted or does not itself run the literal is RED", () => {
    expectRed(calls, files({}), "unreadable");
    expectRed(calls, files({ [CALLEE]: `${GOOD}\n  bad: [unclosed\n` }), "unparseable");
    expectRed(calls, files({ [CALLEE]: "" }), "empty");
    expectRed(calls, files({ [CALLEE]: callee(job("x_replace", null, step(LIVE)), "on:\n  workflow_dispatch: {}\n") }), "no workflow_call");
    expectRed(calls, files({ [CALLEE]: callee(job("x_replace", null, step(LIVE)), "") }), "no on");
    // Two hops: the callee's own callee holds the literal and must not be read.
    const hop = ".github/workflows/hop.yml";
    const seen: string[] = [];
    const read = files({ [CALLEE]: callee(job("x_replace", null, uses(`./${hop}`))), [hop]: GOOD });
    expectRed(calls, (rel) => {
      seen.push(rel);
      return read(rel);
    }, "two hops");
    expect(new Set(seen)).toEqual(new Set([CALLEE]));
    // Prose keys.
    const quoted = JSON.stringify(LIVE);
    expectRed(
      calls,
      files({ [CALLEE]: callee(`  x_replace:\n    name: ${quoted}\n    steps:\n      - name: ${quoted}\n        run: terraform plan\n`) }),
      "name",
    );
    expectRed(
      calls,
      files({ [CALLEE]: callee(job("x_replace", null, step("terraform plan")), `on:\n  workflow_call:\n    inputs:\n      a:\n        description: ${quoted}\n        type: string\n`) }),
      "description",
    );
    // An unparseable caller.
    expect(hasReplaceRoute(`${inline(ON_EQ)}\n  bad: [unclosed\n`, CHOICE, SERVER, unread)).toBe(false);
    expect(hasReplaceRoute("", CHOICE, SERVER, unread)).toBe(false);
  });

  test("row 10: the default reader refuses a symlink (file or directory) and reads the same bytes as a plain file", () => {
    const root = mkdtempSync(join(tmpdir(), "hb-route-"));
    try {
      const at = (rel: string) => join(root, rel);
      mkdirSync(at(".github/workflows"), { recursive: true });
      writeFileSync(at(CALLEE), GOOD);
      expectPass(calls, localReader(root), "plain file");
      writeFileSync(at("real.yml"), GOOD);
      rmSync(at(CALLEE));
      symlinkSync(at("real.yml"), at(CALLEE));
      expect(readFileSync(at(CALLEE), "utf8")).toBe(GOOD); // the link does resolve to live text
      expectRed(calls, localReader(root), "symlink");
      rmSync(at(".github"), { recursive: true });
      mkdirSync(at("elsewhere/workflows"), { recursive: true });
      writeFileSync(at("elsewhere/workflows/x-host-replace.yml"), GOOD);
      symlinkSync(at("elsewhere"), at(".github"));
      expect(readFileSync(at(CALLEE), "utf8")).toBe(GOOD);
      expectRed(calls, localReader(root), "symlinked directory");
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("row 11: a literal naming a server that the row's only prefixes is RED", () => {
    expectRed(caller(job("x_replace", ON_EQ, step(LIVE.replace(SERVER, `${SERVER}2`)))), unread, "inline");
    expectRed(calls, files({ [CALLEE]: callee(job("x_replace", null, step(LIVE.replace(SERVER, `${SERVER}2`)))) }), "callee");
  });

  test("must-PASS: the two-disjunct `if` (git-data's shape), choice first or second, folded or spaced", () => {
    const two = (a: string, b: string) =>
      `github.event_name == 'workflow_dispatch' && (inputs.apply_target == '${a}' || inputs.apply_target == '${b}')`;
    expectPass(inline(two(CHOICE, "x-rotate")), unread, "first");
    expectPass(inline(two("x-rotate", CHOICE)), unread, "second");
    expectPass(inline(`  ${ON_EQ.replace(" && ", "\n   &&  ")}\n`), unread, "whitespace");
    // A second job of the choice that holds no literal does not hide the one that does.
    expectPass(caller(job("x_pre", ON_EQ, step("true")), job("x_replace", ON_EQ, step(LIVE))), unread, "second candidate");
    for (const on of ["on: workflow_call\n", "on: [workflow_call]\n", "on:\n  workflow_call:\n"]) {
      expectPass(calls, files({ [CALLEE]: callee(job("x_replace", null, step(LIVE)), on) }), on);
    }
  });

  test("harness: a reader that hands back the caller's own text reds the row-1 fixture", () => {
    expectRed(calls, () => calls);
  });
});

describe("heartbeat reprovision-parity guard is load-bearing (non-vacuity, AC3)", () => {
  const workflow = readFileSync(WEB_PLATFORM_WORKFLOW, "utf8");

  test("an un-manifested heartbeat FAILS the guard", () => {
    const discovered: DiscoveredHeartbeat[] = [
      ...collectHeartbeats(),
      { name: "rogue", paused: false, file: "synthetic.tf" },
    ];
    const violations = checkHeartbeatParity(discovered, MANIFEST, workflow);
    expect(violations.some((v) => v.includes('"rogue"') && v.includes("MANIFEST"))).toBe(true);
  });

  test("a PAUSED dedicated-host-boot heartbeat with NO replace path ALSO FAILS (paused-independence — the #6238 ignore_changes hole)", () => {
    // The load-bearing regression guard for security-sentinel P3 / pattern-recognition F4: a
    // boot-armed heartbeat shipped `paused=true` (+ `ignore_changes=[paused]`, UI-unpaused later)
    // with no path is the exact #6238 shape. The path requirement MUST fire even though source
    // paused=true. Mutation check: reverting `requiresPath` to `... && !d.paused` flips this GREEN.
    const discovered: DiscoveredHeartbeat[] = [
      { name: "paused_boot_prd", paused: true, file: "synthetic.tf" },
    ];
    const manifest: ManifestEntry[] = [
      { name: "paused_boot_prd", arming: "dedicated-host-boot", paused: true, feeder: { kind: "none", url_secret: null, tracking_issue: 6537 } },
    ];
    const violations = checkHeartbeatParity(discovered, manifest, workflow);
    expect(
      violations.some(
        (v) => v.includes("paused_boot_prd") && v.includes("no replace_target"),
      ),
    ).toBe(true);
  });

  test("a non-paused dedicated-host-boot heartbeat with NO replace path FAILS the guard", () => {
    // Synthetic: a new heartbeat armed by a fictional host's boot cron, no path declared.
    const discovered: DiscoveredHeartbeat[] = [
      { name: "newhost_boot_prd", paused: false, file: "synthetic.tf" },
    ];
    const manifest: ManifestEntry[] = [
      { name: "newhost_boot_prd", arming: "dedicated-host-boot", paused: false, feeder: { kind: "none", url_secret: null, tracking_issue: 6537 } },
    ];
    const violations = checkHeartbeatParity(discovered, manifest, workflow);
    expect(
      violations.some(
        (v) => v.includes("newhost_boot_prd") && v.includes("no replace_target"),
      ),
    ).toBe(true);
  });

  test("a dedicated-host-boot heartbeat whose choice option is ABSENT FAILS the guard", () => {
    const discovered: DiscoveredHeartbeat[] = [
      { name: "phantom_prd", paused: false, file: "synthetic.tf" },
    ];
    const manifest: ManifestEntry[] = [
      {
        name: "phantom_prd",
        arming: "dedicated-host-boot",
        paused: false,
        feeder: { kind: "none", url_secret: null, tracking_issue: 6537 },
        replace_target: { choice: "phantom-host-replace", server: "hcloud_server.phantom" },
      },
    ];
    const violations = checkHeartbeatParity(discovered, manifest, workflow);
    expect(violations.some((v) => v.includes("phantom-host-replace"))).toBe(true);
    expect(violations.some((v) => v.includes("hcloud_server.phantom"))).toBe(true);
  });

  test("unpausing a dedicated-host-boot heartbeat in source without reconciling the manifest FAILS (drift)", () => {
    // Source says paused=false; manifest still says paused=true → drift violation.
    const discovered: DiscoveredHeartbeat[] = [
      { name: "inngest_prd", paused: false, file: "inngest.tf" },
    ];
    const manifest: ManifestEntry[] = [
      {
        name: "inngest_prd",
        arming: "dedicated-host-boot",
        paused: true,
        feeder: { kind: "none", url_secret: null, tracking_issue: 6537 },
        replace_target: { choice: "inngest-host-replace", server: "hcloud_server.inngest" },
        exempt_reason: "paused",
      },
    ];
    const violations = checkHeartbeatParity(discovered, manifest, workflow);
    expect(violations.some((v) => v.includes("inngest_prd") && v.includes("reconcile"))).toBe(true);
  });
});
