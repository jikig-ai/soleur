// #8603 / #8643 — both pinned Claude binaries (claude-code for the crons, claude-agent-sdk for hosted sessions) know every
// model id this repository uses. Measured by behaviour (#14551): each binary runs against a local stand-in for the API, and
// the test reads what its first model turn SENDS. From 2.1.346 the bundle is bytecode, so its model table cannot be read as
// text.
//
// Why: an id missing from the bundled table is treated as unknown. The CLI then sends 32000 tokens instead of 128000 (#6934)
// and guesses the effort, while tsc, the suite and CI stay green. A CLI bump can also move a model's default effort, or what
// `opus`, `sonnet`, `haiku` and `fable` resolve to, with no change in our arguments: that is how the Opus 5 -> 5.5 swap
// dropped the audit effort to medium. An unknown `--effort` VALUE is not an error either: the CLI prints
// `Unknown --effort value '<v>'` on stderr, uses the default and exits 0 (measured on 2.1.280).
//
// On the next CLI bump or model launch:
//   1. Bump both pins in apps/web-platform/package.json, regenerate package-lock.json and edit the Dockerfile
//      `npm install -g` line in ONE PR, before or together with any id swap (model-launch-review SKILL.md step 2b; honour
//      its release-age note).
//   2. Measure what the new pin resolves each alias to and add a REVIEWED_ALIASES entry; a pin without one fails.
//   3. If a default effort moved, decide first (AUDIT_EFFORT for the audit tier, acceptance for the execution tier, the
//      ADR-083 consult for fable), then edit REVIEWED_DEFAULT_EFFORT.
//   4. If the effort-value control fails, the CLI reworded its warning: update CLI_EFFORT_FALLBACK_NEEDLE in model-tiers.ts.
//      The substrate's Sentry mirror reads the same constant, so the two cannot diverge.
//
// Ids are harvested from model-tiers.ts, leader-prompts/constants.ts and agent-model-defaults.ts, plus the right-hand side of
// AUTOFIX_PAIRS and every reviewed alias target. That covers the cron CLI because model-tiers.test.ts G1-c and G1-f forbid
// every other way a model id can reach it from server/inngest/functions/. HAIKU_MODEL only reaches HTTP callers today; it is
// checked anyway. Not reached: the musl, arm64, darwin and win32 variants (lock version equality only) and the Dockerfile's
// global install (the pin agreement row). One diff can edit the id sources, the reviewed literals and the pins together, so
// this proves they agree, not that the review was right.

import { spawn, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import {
  createReadStream,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { query } from "@anthropic-ai/claude-agent-sdk";
import { afterAll, beforeAll, describe, expect, it } from "vitest";

import { AGENT_DEFAULT_MODEL, PDF_ROUTING_MODEL } from "@/server/agent-model-defaults";
import { RESUME_INSTRUCTION } from "@/server/chat-turn-stop";
import { HAIKU_MODEL } from "@/server/inngest/leader-prompts/constants";
import {
  AUDIT_CLI_ARGS,
  AUDIT_MODEL,
  CLI_EFFORT_FALLBACK_NEEDLE,
  EXECUTION_MODEL,
} from "@/server/inngest/model-tiers";
import {
  MIN_AUTOFIX_PAIRS,
  MIN_DISTINCT_TARGETS,
  assertPairFloors,
  distinctTargets,
  parseAutofixPairs,
} from "../../../../../plugins/soleur/test/lib/autofix-pairs";
import { startAnthropicStub, type RecordedRequest } from "../../helpers/anthropic-stub";
import { stripComments } from "../../helpers/strip-comments";
import {
  BUN_FLOOR,
  BUN_FLOOR_PACKAGES,
  assertEmbeddedBunFloor,
  bufferSource,
  compareSemver,
  resolveVendoredBinary,
  scanEmbeddedBunVersions,
  scanInstalledEmbeddedBun,
  shouldSkipRealBinaryRows,
  type EmbeddedBunRow,
} from "../../helpers/vendored-bwrap-tail";

const APP_ROOT = join(__dirname, "../../..");
const PKG = "@anthropic-ai/claude-code";
const AUDIT_SH = join(APP_ROOT, "../../plugins/soleur/skills/model-launch-review/scripts/audit-models.sh");

// The PLATFORM binary for this host only. Never resolve through the
// @anthropic-ai scope dir: the sibling claude-agent-sdk* packages carry sonnet
// ids too, and would vouch for an id the cron CLI does not know. On musl, npm
// installs the `-musl` variant, which this path deliberately does not name.
const IS_GLIBC = Boolean(
  (process.report?.getReport() as { header?: { glibcVersionRuntime?: string } })
    ?.header?.glibcVersionRuntime,
);
const PLATFORM_PKG = `claude-code-${process.platform}-${process.arch}`;
const PLATFORM_DIR = join(APP_ROOT, "node_modules/@anthropic-ai", PLATFORM_PKG);
const BIN = join(PLATFORM_DIR, "claude");

// Fail closed in CI and on glibc linux-x64 (the production image's platform,
// where `npm ci` must install BIN). Elsewhere a missing binary skips.
const MUST_RUN =
  Boolean(process.env.CI) ||
  (process.platform === "linux" && process.arch === "x64" && IS_GLIBC);
const HAVE_BIN = existsSync(BIN);

const PROBE_TIMEOUT_MS = 45_000;
/** What every current model gets, and what the CLI falls back to for an id its table does not know. */
const FULL_MAX_TOKENS = 128_000;
const UNKNOWN_MODEL = { maxTokens: 32_000, effort: "high" } as const;

/**
 * The default effort each model is sent with, as last reviewed. LITERALS, never derived from a binary or keyed from
 * AUTOFIX_PAIRS at run time: a derived key would carry "medium" to an id nobody reviewed. The audit tier overrides its default
 * with AUDIT_EFFORT; the execution tier deliberately runs on its default, which moved high -> medium at the Sonnet 5 -> 5.5 swap
 * (ADR-053 amendment #8603). The fable value belongs to the ADR-083 consult. Measured 2026-12-23: the 5.5 ids and fable on
 * 2.1.321 and 2.1.354, the 5.6 ids on 2.1.354 (2.1.321 does not know them).
 */
const REVIEWED_DEFAULT_EFFORT: Readonly<Record<string, string>> = {
  "claude-fable-5-2": "medium",
  "claude-haiku-5-5": "medium",
  "claude-opus-5-5": "medium",
  "claude-opus-5-6": "medium",
  "claude-sonnet-5-5": "medium",
  "claude-sonnet-5-6": "medium",
};

const ALIAS_FAMILIES = ["fable", "haiku", "opus", "sonnet"] as const;
/** What each alias resolves to, per claude-code pin, measured 2026-12-23. The Agent SDK pin of the same patch number agrees. */
const REVIEWED_ALIASES: Readonly<Record<string, Readonly<Record<(typeof ALIAS_FAMILIES)[number], string>>>> = {
  "2.1.321": { fable: "claude-fable-5-2", haiku: "claude-haiku-5-5", opus: "claude-opus-5-5", sonnet: "claude-sonnet-5-5" },
  "2.1.354": { fable: "claude-fable-5-2", haiku: "claude-haiku-5-5", opus: "claude-opus-5-6", sonnet: "claude-sonnet-5-6" },
};

/**
 * Checked-ids floor: opus, sonnet, haiku, fable (a loop over fewer ids is a collapsed id set, not a pass). An alias, not a second
 * literal: the current-id set is at least the distinct AUTOFIX_PAIRS targets, so both floors move together at a family launch.
 */
const MIN_CHECKED_IDS = MIN_DISTINCT_TARGETS;

function readPin(): string {
  const pkg = JSON.parse(readFileSync(join(APP_ROOT, "package.json"), "utf8"));
  return pkg.dependencies?.[PKG];
}

function readDockerfilePins(): string[] {
  const src = readFileSync(join(APP_ROOT, "Dockerfile"), "utf8")
    .split("\n")
    .filter((l) => !l.trimStart().startsWith("#"))
    .join("\n");
  return [...src.matchAll(/npm install -g @anthropic-ai\/claude-code@(\S+)/g)].map(
    (m) => m[1],
  );
}

// Every quoted Claude model id outside comments. A historical id quoted in a
// comment is not a required bundle id.
function rawTierLiterals(src: string): string[] {
  const ids = new Set<string>();
  for (const m of stripComments(src).matchAll(
    /["'`](claude-(?:opus|sonnet|haiku|fable)-[0-9a-z-]+)["'`]/g,
  )) {
    ids.add(m[1]);
  }
  return [...ids].sort();
}

// The SDK query() callers whose model must come from a named constant (row 5, real source). Any quoted claude-…
// token there, whatever its family or suffix, is a raw id the harvest below cannot see.
const RUNNER_FILES = ["server/agent-runner-query-options.ts", "server/pdf-chapter-router.ts"] as const;

/** Every quoted `claude-…` literal outside comments, family-agnostic (`claude-mythos-5-2`, `claude-sonnet-5-5[1m]`). */
function runnerModelLiterals(src: string): string[] {
  const ids = new Set<string>();
  for (const m of stripComments(src).matchAll(/["'`](claude-[0-9a-z.\-[\]]+)["'`]/g)) ids.add(m[1]);
  return [...ids].sort();
}

// Every quoted Claude model id on a NON-comment line of the tier files and the
// hosted SDK defaults, AGENT_DEFAULT_MODEL and PDF_ROUTING_MODEL.
function harvestIds(): string[] {
  const ids = new Set<string>();
  for (const rel of [
    "server/inngest/model-tiers.ts",
    "server/inngest/leader-prompts/constants.ts",
    "server/agent-model-defaults.ts",
  ]) {
    for (const id of rawTierLiterals(readFileSync(join(APP_ROOT, rel), "utf8"))) ids.add(id);
  }
  return [...ids].sort();
}

/** Every id both binaries must know: AUTOFIX_PAIRS targets, the tier harvest (with the SDK defaults) and the alias targets, sorted. */
function currentModelIds(aliases: Readonly<Record<string, string>>): string[] {
  const pairs = parseAutofixPairs(readFileSync(AUDIT_SH, "utf8"));
  assertPairFloors(pairs);
  return [...new Set([...distinctTargets(pairs), ...harvestIds(), ...Object.values(aliases)])].sort();
}

const scratch: string[] = [];
function tmp(prefix: string): string {
  const d = mkdtempSync(join(tmpdir(), prefix));
  scratch.push(d);
  return d;
}
afterAll(() => {
  for (const d of scratch) rmSync(d, { recursive: true, force: true });
});

/**
 * A hermetic CLI environment: temp HOME/CLAUDE_CONFIG_DIR (the CLI writes $HOME/.claude*) and a superset of the
 * traffic-off env the production spawn uses. Spawn with cwd = home: the checkout's .git/config holds the job token.
 */
function cliEnv(home: string): NodeJS.ProcessEnv {
  return {
    PATH: "/usr/bin:/bin",
    HOME: home,
    CLAUDE_CONFIG_DIR: join(home, ".claude"),
    CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1",
    DISABLE_AUTOUPDATER: "1",
    NODE_ENV: "test", // required by Next's ProcessEnv augmentation (tsc)
  };
}

/** For runs that exit before any request (`--version`). Synchronous, so it must never be pointed at the in-process stub. */
function runCli(binPath: string, args: string[]) {
  const home = tmp("claude-cli-home-");
  const r = spawnSync(binPath, args, { cwd: home, env: cliEnv(home), timeout: 20_000, encoding: "utf8" });
  // A timeout or exec failure must not read as "the warning was reworded".
  expect(
    r.error === undefined && r.signal === null,
    `claude spawn failed (error=${r.error?.message} signal=${r.signal}): ${r.stderr}`,
  ).toBe(true);
  return { status: r.status, stdout: r.stdout, stderr: r.stderr };
}

// ---------------------------------------------------------------------------------------------
// What a pinned binary SENDS for a model id (Guards 4 to 6). The comparison is a pure function over probe rows, so every
// mutation row is a standing synthetic test; the real rows feed it what the installed binaries sent to the stub.

/** The three fields the bundled model table decides, as sent. */
interface ModelTurn {
  model: unknown;
  maxTokens: unknown;
  effort: unknown;
}

/** One answer of one package. `sent` is null when no model turn reached the stub; `detail` then says how the run ended. */
interface ModelProbe {
  pkg: string;
  label: string;
  asked: string;
  sent: ModelTurn | null;
  detail?: string;
}

interface ReviewedModels {
  /** Every id both binaries must know. */
  ids: readonly string[];
  /** `opus` -> the id it resolves to. */
  aliases: Readonly<Record<string, string>>;
  /** id -> the default effort last reviewed. */
  efforts: Readonly<Record<string, string>>;
}

const CONTROL_ID = "claude-opus-9-9";
const AUDIT_ASK = "the audit crons' arguments";

/** Every question a binary is asked, with the CLI arguments that ask it. */
function modelAsks({ ids, aliases }: Pick<ReviewedModels, "ids" | "aliases">): { asked: string; args: readonly string[] }[] {
  return [
    ...[...ids, ...Object.keys(aliases), CONTROL_ID].map((asked) => ({ asked, args: ["--model", asked] })),
    { asked: AUDIT_ASK, args: AUDIT_CLI_ARGS },
  ];
}

/** The first request that is a model turn: `tools`, and a token budget above 1 (the CLI also sends 1-token probes). */
function firstModelTurn(recorded: readonly RecordedRequest[]): ModelTurn | null {
  const turn = recorded.find(
    ({ method, path, body }) =>
      method === "POST" &&
      path.split("?", 1)[0] === "/v1/messages" &&
      Array.isArray(body?.tools) &&
      body.tools.length > 0 &&
      (body.max_tokens ?? 0) > 1,
  )?.body;
  if (!turn) return null;
  return {
    model: turn.model,
    maxTokens: turn.max_tokens,
    effort: (turn.output_config as { effort?: unknown } | undefined)?.effort,
  };
}

/** Every way the probes differ from the review, one line each; empty when they agree. */
function modelProblems(
  probes: readonly ModelProbe[],
  { ids, aliases, efforts }: ReviewedModels,
  required: readonly string[] = BUN_FLOOR_PACKAGES,
): string[] {
  const problems: string[] = [];
  if (ids.length < MIN_CHECKED_IDS) problems.push(`MODEL_ID_FLOOR checked ${ids.length} ids, floor ${MIN_CHECKED_IDS} (the id set collapsed)`);
  for (const f of ALIAS_FAMILIES) if (!(f in aliases)) problems.push(`ALIAS_UNREVIEWED ${f} has no reviewed target`);
  const unreviewed = [...new Set([...ids, ...Object.values(aliases)])].filter((id) => !(id in efforts));
  for (const id of unreviewed) problems.push(`MODEL_UNREVIEWED ${id} has no reviewed default effort`);

  const want = (asked: string): ModelTurn => {
    if (asked === CONTROL_ID) return { model: CONTROL_ID, maxTokens: UNKNOWN_MODEL.maxTokens, effort: UNKNOWN_MODEL.effort };
    if (asked === AUDIT_ASK) return { model: AUDIT_MODEL, maxTokens: FULL_MAX_TOKENS, effort: "high" };
    const id = aliases[asked] ?? asked;
    return { model: id, maxTokens: FULL_MAX_TOKENS, effort: efforts[id] };
  };
  for (const pkg of required) {
    const own = probes.filter((p) => p.pkg === pkg);
    if (own.length === 0) {
      problems.push(`MODEL_COVERAGE ${pkg} was not probed`);
      continue;
    }
    for (const { asked } of modelAsks({ ids, aliases })) {
      const probe = own.find((p) => p.asked === asked);
      const at = `${own[0].label} ${asked}`;
      if (!probe) {
        problems.push(`MODEL_NOT_PROBED ${at}`);
        continue;
      }
      if (!probe.sent) {
        problems.push(`MODEL_NO_REQUEST ${at}: no model turn reached the stub${probe.detail ? ` (${probe.detail})` : ""}`);
        continue;
      }
      const expected = want(asked);
      const tag = asked === CONTROL_ID ? "MODEL_CONTROL" : "MODEL_SENT";
      for (const field of ["model", "maxTokens", "effort"] as const) {
        if (probe.sent[field] !== expected[field]) {
          problems.push(`${tag} ${at}: ${field} is ${JSON.stringify(probe.sent[field]) ?? "absent"}, reviewed ${JSON.stringify(expected[field]) ?? "none"}`);
        }
      }
    }
  }
  return problems;
}

function assertModels(...args: Parameters<typeof modelProblems>): void {
  const problems = modelProblems(...args);
  if (problems.length === 0) return;
  throw new Error(
    `${problems.join("; ")}. An id the bundled table does not know gets ${UNKNOWN_MODEL.maxTokens} tokens and a guessed effort, with ` +
      "tsc and CI green (#6934): move the @anthropic-ai/claude-code and @anthropic-ai/claude-agent-sdk pins together to a pair " +
      "that knows it (honour the model-launch-review release-age note), or keep the id out of this PR. A moved default effort or " +
      "alias target needs a decision first (AUDIT_EFFORT, ADR-053 amendment #8603; the fable consult, ADR-083), then the literal here.",
  );
}

interface InstalledBinary {
  pkg: string;
  label: string;
  path: string;
  sha256: string;
}

/** Runs one binary against its own stub and returns what its first model turn sent. */
async function probeModel(binPath: string, args: readonly string[]): Promise<Pick<ModelProbe, "sent" | "detail">> {
  const home = tmp("claude-cli-home-");
  const stub = await startAnthropicStub("true");
  try {
    const child = spawn(binPath, ["--print", "--max-turns", "1", ...args, "--", "hi"], {
      cwd: home,
      env: { ...cliEnv(home), ANTHROPIC_API_KEY: "dummy", ANTHROPIC_BASE_URL: `http://127.0.0.1:${stub.port}` },
      stdio: ["ignore", "ignore", "pipe"],
      timeout: PROBE_TIMEOUT_MS,
      killSignal: "SIGKILL",
    });
    let stderr = "";
    child.stderr.on("data", (c) => (stderr += c));
    const end = await new Promise<string>((resolve) => {
      child.on("error", (e) => resolve(`spawn failed: ${e.message}`));
      child.on("close", (code, signal) => resolve(signal ? `killed by ${signal}` : `exit ${code}`));
    });
    return { sent: firstModelTurn(stub.recorded()), detail: `${end}, ${stub.requests()} requests, stderr: ${stderr.trim().slice(0, 300)}` };
  } finally {
    await stub.close();
  }
}

/** Asks every distinct binary every question, at most four processes at a time, and answers for every package that ships it. */
async function probeBinaries(bins: readonly InstalledBinary[], reviewed: Pick<ReviewedModels, "ids" | "aliases">): Promise<ModelProbe[]> {
  const distinct = [...new Map(bins.map((b) => [b.sha256, b])).values()];
  const jobs = distinct.flatMap((bin) => modelAsks(reviewed).map((ask) => ({ bin, ...ask })));
  const out: ModelProbe[] = [];
  const worker = async () => {
    for (let job = jobs.shift(); job; job = jobs.shift()) {
      const { bin, asked, args } = job;
      const answer = await probeModel(bin.path, args);
      for (const { pkg, label, sha256 } of bins) if (sha256 === bin.sha256) out.push({ pkg, label, asked, ...answer });
    }
  };
  await Promise.all(Array.from({ length: 4 }, worker));
  return out;
}

function failureOf(fn: () => void): string {
  try {
    fn();
    return "";
  } catch (e) {
    return (e as Error).message;
  }
}

/** Every BUN_FLOOR_PACKAGES pin from package.json, keyed by package (`claude-code` -> its exact version). */
function readPackagePins(): Record<string, string | undefined> {
  const deps = JSON.parse(readFileSync(join(APP_ROOT, "package.json"), "utf8")).dependencies ?? {};
  return Object.fromEntries(BUN_FLOOR_PACKAGES.map((pkg) => [pkg, deps[`@anthropic-ai/${pkg}`]]));
}

/** One PIN_INSTALL_SKEW line per installed package whose version differs from its package.json pin. */
function pinSkewProblems(
  installed: readonly { pkg: string; version: string }[],
  pins: Readonly<Record<string, string | undefined>>,
): string[] {
  return installed
    .filter(({ pkg, version }) => version !== pins[pkg])
    .map(({ pkg, version }) => `PIN_INSTALL_SKEW ${pkg} installed ${version}, pinned ${pins[pkg]} — run: cd apps/web-platform && npm ci`);
}

/**
 * Both installed linux-x64 binaries (BINARY_MISSING, never a skip, on linux-x64 and under CI), checked against the
 * package.json pins and hashed. A stale install fails as PIN_INSTALL_SKEW rather than as a model-id finding.
 */
async function installedBinaries(
  nodeModules: string = join(APP_ROOT, "node_modules"),
  pins: Readonly<Record<string, string | undefined>> = readPackagePins(),
): Promise<InstalledBinary[]> {
  const bins = BUN_FLOOR_PACKAGES.map((pkg) => ({ pkg, ...resolveVendoredBinary(pkg, nodeModules) }));
  const skew = pinSkewProblems(bins, pins);
  if (skew.length > 0) throw new Error(skew.join("; "));
  return Promise.all(
    bins.map(async ({ pkg, version, path }) => {
      const hash = createHash("sha256");
      for await (const chunk of createReadStream(path)) hash.update(chunk);
      return { pkg, label: `${pkg}@${version}`, path, sha256: hash.digest("hex") };
    }),
  );
}

/** The alias targets reviewed for the installed CLI pin. A new pin has none until somebody measures it. */
function reviewedAliases(pin: string): Readonly<Record<string, string>> {
  const found = REVIEWED_ALIASES[pin];
  if (!found) throw new Error(`ALIAS_REVIEW_MISSING no reviewed alias targets for claude-code ${pin} — measure them and add a REVIEWED_ALIASES entry`);
  return found;
}

describe("pinned claude-code CLI — pin agreement + id set (every host)", () => {
  it("package.json pins an exact version and the Dockerfile agrees", () => {
    const pin = readPin();
    expect(pin, `${PKG} must be an exact semver pin in package.json`).toMatch(
      /^\d+\.\d+\.\d+$/,
    );
    const docker = readDockerfilePins();
    expect(
      docker,
      `Dockerfile \`npm install -g ${PKG}@…\` must appear exactly once (outside comments) and equal package.json (${pin}). ` +
        "Bump package.json, regenerate package-lock.json, and edit apps/web-platform/Dockerfile in one PR " +
        "(model-launch-review SKILL.md step 2b, incl. its release-age note).",
    ).toEqual([pin]);
  });

  it("harvests every tier model id (⊇ the imported constants)", () => {
    expect(harvestIds()).toEqual(
      expect.arrayContaining([AUDIT_MODEL, EXECUTION_MODEL, HAIKU_MODEL, AGENT_DEFAULT_MODEL]),
    );
  });

  it.runIf(Boolean(process.env.CI))("CI installs the platform binary the guards read", () => {
    expect(HAVE_BIN, `${BIN} is missing in CI — run: cd apps/web-platform && npm ci`).toBe(true);
  });
});

// ---------------------------------------------------------------------------
// Install-tree pin. The Dockerfile `cli-tools` stage installs this CLI globally with
// NO `--before` date: its tree is the package plus its exact-pinned platform packages and
// nothing floating, and a date would ETARGET at the current pin (a version published late on
// day D is invisible to `--before=D`). That is only true while the lock entry says so, so the
// premise is asserted here, offline, on every host. The lock is valid evidence for a global
// install because the Dockerfile pin equals the package.json pin (the first test above).
// Residual, accepted (ADR-191, 2026-10-04): the entry carries `hasInstallScript: true`; its postinstall
// places the native binary, so this install keeps lifecycle scripts (the likec4 install does not).
// ---------------------------------------------------------------------------
type LockEntry = {
  version?: string;
  dependencies?: unknown;
  peerDependencies?: unknown;
  bundleDependencies?: unknown;
  bundledDependencies?: unknown;
  optionalDependencies?: Record<string, string>;
};

// Every field through which an entry could pull in something not pinned by name in the lock.
const FLOATING_FIELDS = ["dependencies", "peerDependencies", "optionalDependencies", "bundleDependencies", "bundledDependencies"] as const;

function checkClaudeCodeLock(
  lock: { packages?: Record<string, LockEntry> },
  pin: string,
): string[] {
  const violations: string[] = [];
  const packages = lock.packages ?? {};
  const mainKey = `node_modules/${PKG}`;
  const entry = packages[mainKey];
  if (!entry) return [`lock has no ${mainKey} entry — examined 0 claude-code entries`];
  if (entry.version !== pin) {
    violations.push(`lock entry version ${entry.version} differs from the package.json pin ${pin} (stale lock after a pin bump)`);
  }
  if (entry.dependencies !== undefined) violations.push(`${mainKey} has a dependencies block (a floating tree)`);
  if (entry.peerDependencies !== undefined) violations.push(`${mainKey} has a peerDependencies block`);
  if (entry.bundleDependencies !== undefined || entry.bundledDependencies !== undefined) violations.push(`${mainKey} has a bundled dependencies block`);
  const optional = entry.optionalDependencies ?? {};
  // An entry with no platform packages at all would make every loop below vacuous.
  if (Object.keys(optional).length === 0) violations.push(`${mainKey} has no optionalDependencies — examined 0 platform packages`);
  for (const [name, range] of Object.entries(optional)) {
    if (!name.startsWith(`${PKG}-`)) violations.push(`optionalDependency ${name} is not a ${PKG}-<platform> package`);
    if (range !== entry.version) violations.push(`optionalDependency ${name} is "${range}", not exactly ${entry.version}`);
  }
  const expected = Object.keys(optional).map((n) => `node_modules/${n}`).sort();
  const actual = Object.keys(packages).filter((k) => k.startsWith(`${mainKey}-`)).sort();
  for (const k of expected.filter((k) => !actual.includes(k))) violations.push(`optionalDependency ${k} has no lock entry`);
  for (const k of actual.filter((k) => !expected.includes(k))) violations.push(`lock entry ${k} is not an optionalDependency of ${PKG}`);
  for (const k of actual) {
    // A platform package is a leaf at exactly the main version: nothing it declares can float.
    if (packages[k].version !== entry.version) violations.push(`${k} is ${packages[k].version}, not ${entry.version}`);
    for (const f of FLOATING_FIELDS) {
      if (packages[k][f] !== undefined) violations.push(`${k} has a ${f} block (a floating tree)`);
    }
  }
  return violations;
}

describe("pinned claude-code install tree — two exact-pinned packages, nothing floating (every host)", () => {
  it("the real lock entry has no floating dependencies and matches the pin", () => {
    const lock = JSON.parse(readFileSync(join(APP_ROOT, "package-lock.json"), "utf8"));
    expect(checkClaudeCodeLock(lock, readPin())).toEqual([]);
  });

  type FixtureLock = { packages: Record<string, LockEntry> };
  const lockOf = (version: string, platforms: string[]): FixtureLock => ({
    packages: {
      [`node_modules/${PKG}`]: {
        version,
        optionalDependencies: Object.fromEntries(platforms.map((p) => [`${PKG}-${p}`, version])),
      } as LockEntry,
      ...Object.fromEntries(platforms.map((p) => [`node_modules/${PKG}-${p}`, { version } as LockEntry])),
    },
  });
  const PLATS = ["linux-x64", "linux-arm64", "darwin-arm64"];
  const run = (lock: FixtureLock, pin = "2.1.284") => checkClaudeCodeLock(lock, pin).join("\n");

  it("control: a compliant fixture lock is clean", () => {
    expect(checkClaudeCodeLock(lockOf("2.1.284", PLATS), "2.1.284")).toEqual([]);
  });

  it("row 1: a dependencies block on the claude-code entry is caught", () => {
    const lock = lockOf("2.1.284", PLATS);
    lock.packages[`node_modules/${PKG}`].dependencies = { "left-pad": "^1.0.0" };
    expect(run(lock)).toMatch(/has a dependencies block/);
  });

  it("row 2: an optionalDependency that is a range rather than the exact version is caught", () => {
    const lock = lockOf("2.1.284", PLATS);
    lock.packages[`node_modules/${PKG}`].optionalDependencies![`${PKG}-linux-x64`] = "^2.1.284";
    expect(run(lock)).toMatch(/not exactly 2\.1\.284/);
  });

  it("row 3: a platform entry carrying dependencies, and one foreign to optionalDependencies, are caught", () => {
    const lock = lockOf("2.1.284", PLATS);
    lock.packages[`node_modules/${PKG}-linux-arm64`].dependencies = { x: "1" };
    expect(run(lock)).toMatch(/node_modules\/@anthropic-ai\/claude-code-linux-arm64 has a dependencies block/);
    const foreign = lockOf("2.1.284", PLATS);
    foreign.packages[`node_modules/${PKG}-win32-x64`] = { version: "2.1.284" };
    expect(run(foreign)).toMatch(/win32-x64 is not an optionalDependency/);
  });

  it("row 3b: every other field a platform entry could float through, a skewed platform version, and bundled deps are caught", () => {
    for (const f of ["peerDependencies", "optionalDependencies", "bundleDependencies", "bundledDependencies"] as const) {
      const lock = lockOf("2.1.284", PLATS);
      (lock.packages[`node_modules/${PKG}-linux-x64`] as Record<string, unknown>)[f] = f.startsWith("bundle") ? ["x"] : { x: "^1" };
      expect(run(lock), f).toMatch(new RegExp(`claude-code-linux-x64 has a ${f} block`));
    }
    const skew = lockOf("2.1.284", PLATS);
    skew.packages[`node_modules/${PKG}-linux-x64`].version = "2.1.283";
    expect(run(skew)).toMatch(/claude-code-linux-x64 is 2\.1\.283, not 2\.1\.284/);
    // Both spellings npm accepts, each on the MAIN entry, each with its own verdict line.
    for (const f of ["bundleDependencies", "bundledDependencies"] as const) {
      const bundled = lockOf("2.1.284", PLATS);
      bundled.packages[`node_modules/${PKG}`][f] = ["x"];
      expect(run(bundled), f).toMatch(/has a bundled dependencies block/);
    }
    const peer = lockOf("2.1.284", PLATS);
    peer.packages[`node_modules/${PKG}`].peerDependencies = { x: "^1" };
    expect(run(peer)).toMatch(/has a peerDependencies block/);
    const foreignName = lockOf("2.1.284", PLATS);
    foreignName.packages[`node_modules/${PKG}`].optionalDependencies!["left-pad"] = "2.1.284";
    expect(run(foreignName)).toMatch(/optionalDependency left-pad is not a @anthropic-ai\/claude-code-<platform> package/);
  });

  it("row 3c: an entry with no platform packages is not a clean tree, it is an unexamined one", () => {
    expect(run(lockOf("2.1.284", []))).toMatch(/examined 0 platform packages/);
  });

  it("row 4: a lock with no claude-code entry fails instead of passing vacuously", () => {
    expect(run({ packages: {} })).toMatch(/examined 0 claude-code entries/);
  });

  it("row 5: a stale lock (version differs from the pin) and a missing platform entry are caught", () => {
    expect(run(lockOf("2.1.283", PLATS))).toMatch(/differs from the package\.json pin 2\.1\.284/);
    const lock = lockOf("2.1.284", PLATS);
    delete lock.packages[`node_modules/${PKG}-darwin-arm64`];
    expect(run(lock)).toMatch(/claude-code-darwin-arm64 has no lock entry/);
  });

  it("must-PASS: a ninth compliant platform package, and a lock plus pin both moved to another version, are clean", () => {
    expect(checkClaudeCodeLock(lockOf("2.1.284", [...PLATS, "freebsd-x64"]), "2.1.284")).toEqual([]);
    expect(checkClaudeCodeLock(lockOf("2.1.290", PLATS), "2.1.290")).toEqual([]);
  });
});

if (!HAVE_BIN && !MUST_RUN) {
  process.stderr.write(
    `[skip] ${BIN} not installed on ${process.platform}-${process.arch}; ` +
      "the pinned-bundle checks run in CI and on glibc linux-x64.\n",
  );
}

describe.skipIf(!HAVE_BIN && !MUST_RUN)(
  "pinned claude-code CLI — build and effort value (#8603)",
  () => {
    it("the platform binary is installed", () => {
      expect(
        HAVE_BIN,
        `${BIN} is missing on ${process.platform}-${process.arch} — run: cd apps/web-platform && npm ci`,
      ).toBe(true);
    });

    it(
      "is the pinned build and accepts AUDIT_EFFORT without falling back",
      () => {
        const pin = readPin();
        // One spawn with the exact tuple the audit crons pass. `--version`
        // exits before any model lookup, so this checks the effort VALUE
        // against the CLI's accepted levels; Guards 4 to 6 check what is sent.
        const probe = runCli(BIN, ["--print", ...AUDIT_CLI_ARGS, "--version"]);
        expect(probe.status).toBe(0);
        expect(
          probe.stdout.trimStart().startsWith(`${pin} `),
          `installed CLI is not the pinned ${pin} (got: ${probe.stdout.trim()}) — run: cd apps/web-platform && npm ci`,
        ).toBe(true);
        expect(
          `${probe.stdout}\n${probe.stderr}`,
          "the pinned CLI printed an effort warning for AUDIT_EFFORT — it would silently fall back to the default effort",
        ).not.toMatch(/effort/i);

        // Positive control: the same tuple with only the effort value replaced
        // must put the fallback warning on STDERR (where the substrate's
        // Sentry mirror listens). Proves the probe above can see a rejection
        // at all, and pins the shared needle (checklist step 3).
        const args = [...AUDIT_CLI_ARGS] as string[];
        const at = args.indexOf("--effort");
        expect(at, "AUDIT_CLI_ARGS carries no --effort").toBeGreaterThanOrEqual(0);
        args[at + 1] = "not-a-level";
        const control = runCli(BIN, ["--print", ...args, "--version"]);
        expect(
          control.stderr,
          `the CLI no longer prints "${CLI_EFFORT_FALLBACK_NEEDLE}" on stderr for a bad value — update CLI_EFFORT_FALLBACK_NEEDLE`,
        ).toContain(CLI_EFFORT_FALLBACK_NEEDLE);
        expect(control.stdout).not.toContain(CLI_EFFORT_FALLBACK_NEEDLE);
      },
      60_000,
    );
  },
);

// ---------------------------------------------------------------------------------------------
// Guard 1 (#12026, CVE-2026-111497): the Bun runtime EMBEDDED in each installed `claude` binary is at least 1.4.4.
//
// Everything above proves the PACKAGE version, and a package version says nothing about the runtime inside the binary: the
// claude-code 2.1.293 / agent-sdk 0.3.284 binaries embed Bun 1.4.3, whose Brotli decoder is the CVE. The Dockerfile's
// global install tree is not reached here (its pin is asserted equal to package.json above and the shipped copy is read from
// the released image after merge). The same pin equality stands in for `bin/claude.exe` (a postinstall copy of the exact-pinned platform
// package this reads) and for the arm64 / musl variants, which are not shipped to the server (a deliberate scope limit, #12073 review); this reads the `npm ci` tree both runtime paths use. The floor is a constant in
// test/helpers/vendored-bwrap-tail.ts, so one diff could lower it and move the pins together: it proves consistency with the stated floor, not integrity
// of the floor, and the sdk-bump attestation plus this header are what a reviewer sees in that diff.
//
// The issue's own probe, `strings <bin> | grep -m1 '^Bun v'`, can NEVER report a version: its first hit is the bare string-pool
// fragment `Bun v` in both measured pairs (2.1.293 and 2.1.311). Only a `Bun v<x.y.z> (` banner counts here.

describe("embedded Bun floor — synthetic mutation rows (#12026 Guard 1)", () => {
  const banner = (v: string, tail = "(Linux x64)") => `Bun v${v} ${tail}`;
  const rowOf = (pkg: string, text: string): EmbeddedBunRow => ({
    pkg,
    label: `${pkg}@synthetic`,
    versions: scanEmbeddedBunVersions(bufferSource(Buffer.from(text, "latin1"))),
  });
  const ok = (pkg: string) => rowOf(pkg, `xx ${banner("1.4.4")} \0 yy ${banner("1.4.4", "(0ae49f8b6)")}`);

  it("the floor is 1.4.4 and both packages are required", () => {
    expect([...BUN_FLOOR]).toEqual([1, 4, 4]);
    expect([...BUN_FLOOR_PACKAGES]).toEqual(["claude-agent-sdk", "claude-code"]);
  });

  it("must-PASS control: both packages at 1.4.4, in both banner spellings", () => {
    expect(failureOf(() => assertEmbeddedBunFloor([ok("claude-agent-sdk"), ok("claude-code")]))).toBe("");
  });

  it("row 1: a binary whose only banner is Bun 1.4.3 reds BUN_BELOW_FLOOR naming the package and both versions", () => {
    const vuln = rowOf("claude-code", `xx ${banner("1.4.3")} \0 yy ${banner("1.4.3", "(eecfd55de)")}`);
    const msg = failureOf(() => assertEmbeddedBunFloor([ok("claude-agent-sdk"), vuln]));
    expect(msg).toMatch(/BUN_BELOW_FLOOR claude-code@synthetic embeds Bun 1\.4\.3/);
    expect(msg).toMatch(/1\.4\.4 floor/);
    expect(msg).not.toMatch(/claude-agent-sdk@synthetic embeds/);
  });

  it("row 2: only bare `Bun v` fragments (the issue's probe shape) reds BUN_VERSION_NOT_FOUND, never a pass or a skip", () => {
    const bare = rowOf("claude-code", "Bun v\0 more Bun v\0 and Bun vX Bun v 1.4.4 without the paren");
    expect(bare.versions).toEqual([]);
    const msg = failureOf(() => assertEmbeddedBunFloor([ok("claude-agent-sdk"), bare]));
    expect(msg).toMatch(/BUN_VERSION_NOT_FOUND claude-code@synthetic/);
    expect(msg).toMatch(/bare "Bun v"/);
  });

  it("row 3: a package list that resolves zero binaries, or only one of the two, reds BUN_COVERAGE (\"0 checked\" cannot pass)", () => {
    expect(failureOf(() => assertEmbeddedBunFloor([]))).toMatch(/BUN_COVERAGE claude-agent-sdk was not examined/);
    const one = failureOf(() => assertEmbeddedBunFloor([ok("claude-agent-sdk")]));
    expect(one).toMatch(/BUN_COVERAGE claude-code was not examined/);
    expect(one).not.toMatch(/BUN_COVERAGE claude-agent-sdk/);
  });

  it("row 4: a compliant first banner followed by a LOWER later one reds (minimum over all occurrences, not the first)", () => {
    const mixed = rowOf("claude-agent-sdk", `${banner("1.4.4")} \0\0 ${banner("1.4.3", "(eecfd55de)")}`);
    expect(mixed.versions).toEqual(["1.4.3", "1.4.4"]);
    expect(failureOf(() => assertEmbeddedBunFloor([mixed, ok("claude-code")]))).toMatch(/BUN_BELOW_FLOOR claude-agent-sdk@synthetic embeds Bun 1\.4\.3 \(all occurrences: 1\.4\.3, 1\.4\.4\)/);
  });

  it("row 5: one package compliant and the other swapped to a 1.4.3 buffer reds naming only the swapped one", () => {
    const msg = failureOf(() => assertEmbeddedBunFloor([ok("claude-agent-sdk"), rowOf("claude-code", banner("1.4.3"))]));
    expect(msg).toMatch(/BUN_BELOW_FLOOR claude-code@synthetic/);
    expect(msg).not.toMatch(/BUN_BELOW_FLOOR claude-agent-sdk/);
  });

  it("harness: numeric, not lexicographic, comparison — 1.4.10 and 1.5.0 pass (must-PASS non-canonical), 1.4.3 and 0.9.99 do not", () => {
    for (const v of ["1.4.10", "1.5.0", "2.0.0", "1.10.0"]) {
      expect(failureOf(() => assertEmbeddedBunFloor([rowOf("claude-agent-sdk", banner(v)), rowOf("claude-code", banner(v))])), v).toBe("");
    }
    for (const v of ["1.4.3", "0.9.99", "1.3.99"]) {
      expect(failureOf(() => assertEmbeddedBunFloor([rowOf("claude-agent-sdk", banner(v)), rowOf("claude-code", banner(v))])), v).toMatch(/BUN_BELOW_FLOOR/);
    }
    expect(compareSemver("1.4.10", "1.4.4")).toBeGreaterThan(0);
    expect(failureOf(() => compareSemver("1.4", "1.4.4"))).toMatch(/SEMVER_SHAPE/);
  });

  it("harness: a banner straddling a chunk boundary is still read once, and a pre-release suffix is not a clean version", () => {
    const text = `${"z".repeat(50)}${banner("1.4.4")}${"z".repeat(50)}`;
    const at = text.indexOf("Bun v");
    for (const chunkSize of [at + 2, at, at + 5, 7]) {
      expect(scanEmbeddedBunVersions(bufferSource(Buffer.from(text, "latin1")), { chunkSize, overlap: 64 }), `chunkSize=${chunkSize}`).toEqual(["1.4.4"]);
    }
    expect(scanEmbeddedBunVersions(bufferSource(Buffer.from("Bun v1.4.4-canary.1 (Linux x64)", "latin1")))).toEqual([]);
  });
});

describe.skipIf(shouldSkipRealBinaryRows(process.platform, process.arch, process.env.CI))(
  "embedded Bun floor — the installed claude binaries (#12026 Guard 1)",
  () => {
    it(
      "both the agent-sdk and the claude-code linux-x64 binaries embed Bun >= 1.4.4 (BINARY_MISSING, never a skip, on linux-x64 and under CI)",
      () => {
        const rows = scanInstalledEmbeddedBun(join(APP_ROOT, "node_modules"));
        // Suite-level count: resolving fewer packages cannot leave this row green.
        expect(rows.map((r) => r.pkg)).toEqual([...BUN_FLOOR_PACKAGES]);
        // The floor is also asserted here directly, independent of assertEmbeddedBunFloor below: deleting that call
        // (mutation survivor in the #12073 review) must still red a vulnerable binary.
        for (const r of rows) {
          expect(r.versions.length, `${r.label}: no embedded Bun banner read`).toBeGreaterThanOrEqual(1);
          for (const v of r.versions) {
            expect(compareSemver(v, BUN_FLOOR.join(".")), `${r.label} embeds Bun ${v}, below the floor`).toBeGreaterThanOrEqual(0);
          }
        }
        process.stdout.write(`embedded Bun: ${rows.map((r) => `${r.label}=${r.versions.join("/")}`).join(" ")}\n`);
        assertEmbeddedBunFloor(rows);
      },
      180_000,
    );
  },
);

// Every CI `oven-sh/setup-bun` step reads `.bun-version` (#12009). It is the same CVE floor for the toolchain Bun, and it was the one
// member of the set that no test bounded (review of #12073: `echo 1.4.3 > .bun-version` stayed green).
describe("CI toolchain Bun floor (#12026)", () => {
  it(".bun-version is a plain x.y.z at or above the embedded-runtime floor", () => {
    const v = readFileSync(join(APP_ROOT, "..", "..", ".bun-version"), "utf8").trim();
    expect(compareSemver(v, BUN_FLOOR.join(".")), `.bun-version ${v} is below ${BUN_FLOOR.join(".")}`).toBeGreaterThanOrEqual(0);
  });
});

// ---------------------------------------------------------------------------------------------
// The AUTOFIX_PAIRS parser: one reading of the table, shared with plugins/soleur/test/model-launch-review.test.ts.

describe("AUTOFIX_PAIRS shared parser — synthetic rows", () => {
  const table = (...lines: string[]) =>
    ["#!/usr/bin/env bash", "set -euo pipefail", "AUTOFIX_PAIRS=(", ...lines.map((l) => `  ${l}`), ")", "", 'echo "${AUTOFIX_PAIRS[@]}"', ""].join("\n");

  it("the real table parses above both floors, and every target has a reviewed default effort", () => {
    const pairs = parseAutofixPairs(readFileSync(AUDIT_SH, "utf8"));
    expect(failureOf(() => assertPairFloors(pairs))).toBe("");
    expect(pairs.length).toBeGreaterThanOrEqual(MIN_AUTOFIX_PAIRS);
    expect(distinctTargets(pairs).length).toBeGreaterThanOrEqual(MIN_DISTINCT_TARGETS);
    expect(distinctTargets(pairs).filter((id) => !(id in REVIEWED_DEFAULT_EFFORT))).toEqual([]);
  });

  it("must-PASS non-canonical: a commented-out pair is not counted, a live pair with an inline trailing comment is", () => {
    const pairs = parseAutofixPairs(
      table('"claude-a-1=claude-a-2"', '# "claude-b-1=claude-b-2"', '"claude-c-1=claude-c-2"   # a trailing note', "claude-d-1=claude-d-2"),
    );
    expect(pairs).toEqual([["claude-a-1", "claude-a-2"], ["claude-c-1", "claude-c-2"], ["claude-d-1", "claude-d-2"]]);
  });

  it('a trailing `# was "a=b"` comment after a live pair is NOT a pair', () => {
    expect(parseAutofixPairs(table('"claude-a-1=claude-a-2"  # was "claude-old-1=claude-old-2"'))).toEqual([["claude-a-1", "claude-a-2"]]);
  });

  it("a `)` inside a comment line does not end the block (the old non-greedy regex stopped there)", () => {
    const pairs = parseAutofixPairs(table('"claude-a-1=claude-a-2"', "# (a parenthetical note)", '"claude-c-1=claude-c-2"'));
    expect(pairs.map(([from]) => from)).toEqual(["claude-a-1", "claude-c-1"]);
  });

  it("no block, two blocks, no closing `)` line, or a malformed live token throws — never reads as zero pairs", () => {
    expect(failureOf(() => parseAutofixPairs("echo nothing here\n"))).toMatch(/AUTOFIX_PAIRS_PARSE: expected exactly one .* found 0/);
    expect(failureOf(() => parseAutofixPairs(`${table('"claude-a-1=claude-a-2"')}\n${table('"claude-b-1=claude-b-2"')}`))).toMatch(/found 2/);
    expect(failureOf(() => parseAutofixPairs('AUTOFIX_PAIRS=(\n  "claude-a-1=claude-a-2"\n  "claude-b-1=claude-b-2")\n'))).toMatch(/no closing line/);
    expect(failureOf(() => parseAutofixPairs(table('"claude-a-1"')))).toMatch(/is not claude-<id>=claude-<id>/);
    expect(failureOf(() => parseAutofixPairs(table('"claude-a-1=claude-a-2')))).toMatch(/token "claude-a-1=claude-a-2 on line 4 is not/);
  });

  it("a single-quoted pair, or a pair whose either side is not a claude- id, throws naming the token and its line", () => {
    // table(): line 1 shebang, 2 set, 3 `AUTOFIX_PAIRS=(`, so the first pair is on line 4.
    expect(failureOf(() => parseAutofixPairs(table("'claude-a-1=claude-a-2'")))).toMatch(/token 'claude-a-1=claude-a-2' on line 4 is not/);
    expect(failureOf(() => parseAutofixPairs(table('"claude-a-1=claude-a-2"', '"claude-b-1=gpt-5"')))).toMatch(/token "claude-b-1=gpt-5" on line 5 is not/);
    expect(failureOf(() => parseAutofixPairs(table('"opus-4=claude-a-2"')))).toMatch(/token "opus-4=claude-a-2" on line 4 is not/);
  });

  it("an emptied block, or every pair commented out, reds BOTH floors", () => {
    for (const src of [table(), table('# "claude-a-1=claude-a-2"', '# "claude-b-1=claude-b-2"')]) {
      const pairs = parseAutofixPairs(src);
      expect(pairs).toEqual([]);
      const msg = failureOf(() => assertPairFloors(pairs));
      expect(msg).toMatch(new RegExp(`AUTOFIX_PAIRS_FLOOR 0 pairs parsed, floor ${MIN_AUTOFIX_PAIRS}\\b`));
      expect(msg).toMatch(/AUTOFIX_PAIRS_TARGET_FLOOR 0 distinct claude- targets/);
    }
  });

  it("the distinct-target floor is separate from the pair floor: enough pairs onto 3 targets reds only the target floor", () => {
    const pairs = Array.from({ length: MIN_AUTOFIX_PAIRS }, (_, i) => [`claude-old-${i}`, `claude-new-${i % 3}`] as const);
    const msg = failureOf(() => assertPairFloors(pairs));
    expect(msg).toMatch(/AUTOFIX_PAIRS_TARGET_FLOOR 3 distinct/);
    expect(msg).not.toMatch(/AUTOFIX_PAIRS_FLOOR /);
  });
});

describe("Guards 4 to 6 — what each pinned binary sends: synthetic mutation rows", () => {
  const PKGS = ["claude-agent-sdk", "claude-code"] as const;
  const REVIEWED: ReviewedModels = {
    ids: ["claude-fable-5-2", "claude-haiku-5-5", "claude-opus-5-5", "claude-opus-5-6", "claude-sonnet-5-5"],
    aliases: { fable: "claude-fable-5-2", haiku: "claude-haiku-5-5", opus: "claude-opus-5-6", sonnet: "claude-sonnet-5-5" },
    efforts: REVIEWED_DEFAULT_EFFORT,
  };
  /** What a compliant binary sends for each question. Spelled out, so the rows do not borrow the comparison's own `want`. */
  const compliant = (reviewed: ReviewedModels = REVIEWED): ModelProbe[] =>
    PKGS.flatMap((pkg) => {
      const row = (asked: string, model: string, maxTokens: number, effort: string): ModelProbe => ({
        pkg,
        label: `${pkg}@synthetic`,
        asked,
        sent: { model, maxTokens, effort },
      });
      return [
        ...reviewed.ids.map((id) => row(id, id, 128_000, "medium")),
        ...Object.entries(reviewed.aliases).map(([alias, id]) => row(alias, id, 128_000, "medium")),
        row("claude-opus-9-9", "claude-opus-9-9", 32_000, "high"),
        row(AUDIT_ASK, AUDIT_MODEL, 128_000, "high"),
      ];
    });
  /** The compliant probes with one question changed, in one package or (by default) both. */
  const changed = (asked: string, change: Partial<ModelTurn> | null, pkg?: string): ModelProbe[] =>
    compliant().map((p) =>
      p.asked === asked && (pkg === undefined || p.pkg === pkg)
        ? { ...p, sent: change && p.sent ? { ...p.sent, ...change } : null, detail: "exit 1" }
        : p,
    );

  it("must-PASS: compliant probes, with the ids and the rows in any order", () => {
    expect(modelProblems(compliant(), REVIEWED)).toEqual([]);
    expect(modelProblems(compliant().reverse(), { ...REVIEWED, ids: [...REVIEWED.ids].reverse() })).toEqual([]);
  });

  it("row 1: an id the binaries do not know reds as unreviewed, and as 32000 tokens in BOTH packages once reviewed", () => {
    const ids = [...REVIEWED.ids, "claude-fable-9-9"];
    const probes = [
      ...compliant(),
      ...PKGS.map((pkg) => ({ pkg, label: `${pkg}@synthetic`, asked: "claude-fable-9-9", sent: { model: "claude-fable-9-9", maxTokens: 32_000, effort: "high" } })),
    ];
    expect(modelProblems(probes, { ...REVIEWED, ids }).join("\n")).toContain("MODEL_UNREVIEWED claude-fable-9-9");
    const reviewed = modelProblems(probes, { ...REVIEWED, ids, efforts: { ...REVIEWED.efforts, "claude-fable-9-9": "medium" } });
    for (const pkg of PKGS) {
      expect(reviewed).toContain(`MODEL_SENT ${pkg}@synthetic claude-fable-9-9: maxTokens is 32000, reviewed 128000`);
      expect(reviewed).toContain(`MODEL_SENT ${pkg}@synthetic claude-fable-9-9: effort is "high", reviewed "medium"`);
    }
  });

  it("row 2: an emptied id list reds the floor instead of passing over nothing", () => {
    expect(modelProblems(compliant({ ...REVIEWED, ids: [] }), { ...REVIEWED, ids: [] })).toEqual([
      `MODEL_ID_FLOOR checked 0 ids, floor ${MIN_CHECKED_IDS} (the id set collapsed)`,
    ]);
  });

  it("row 3: every id is compared, not only the first", () => {
    const last = REVIEWED.ids[REVIEWED.ids.length - 1];
    expect(modelProblems(changed(last, { maxTokens: 32_000 }, "claude-code"), REVIEWED)).toEqual([
      `MODEL_SENT claude-code@synthetic ${last}: maxTokens is 32000, reviewed 128000`,
    ]);
  });

  it("row 4: a moved alias target, an alias nobody asked about, and an alias with no reviewed target each red", () => {
    expect(modelProblems(changed("fable", { model: "claude-fable-5-1" }, "claude-agent-sdk"), REVIEWED)).toEqual([
      'MODEL_SENT claude-agent-sdk@synthetic fable: model is "claude-fable-5-1", reviewed "claude-fable-5-2"',
    ]);
    expect(modelProblems(compliant().filter((p) => p.asked !== "opus"), REVIEWED)).toEqual(PKGS.map((pkg) => `MODEL_NOT_PROBED ${pkg}@synthetic opus`));
    const { opus: _opus, ...noOpus } = REVIEWED.aliases;
    expect(modelProblems(compliant(), { ...REVIEWED, aliases: noOpus })).toEqual(["ALIAS_UNREVIEWED opus has no reviewed target"]);
  });

  it("row 5: a changed effort literal reds for the id and for the alias that resolves to it", () => {
    const efforts = { ...REVIEWED.efforts, "claude-fable-5-2": "high" };
    const got = modelProblems(compliant(), { ...REVIEWED, efforts });
    expect(got).toEqual(
      PKGS.flatMap((pkg) => ["claude-fable-5-2", "fable"].map((asked) => `MODEL_SENT ${pkg}@synthetic ${asked}: effort is "medium", reviewed "high"`)),
    );
  });

  it("row 6: a model turn without an effort field reds", () => {
    expect(modelProblems(changed("claude-opus-5-5", { effort: undefined }, "claude-code"), REVIEWED)).toEqual([
      'MODEL_SENT claude-code@synthetic claude-opus-5-5: effort is absent, reviewed "medium"',
    ]);
  });

  it("row 7: a package that was not probed reds, whatever the other one answered", () => {
    expect(modelProblems(compliant().filter((p) => p.pkg === "claude-code"), REVIEWED)).toEqual(["MODEL_COVERAGE claude-agent-sdk was not probed"]);
    expect(modelProblems([], REVIEWED)).toEqual(PKGS.map((pkg) => `MODEL_COVERAGE ${pkg} was not probed`));
  });

  it("row 8: a run that sent no model turn reds and says how it ended", () => {
    expect(modelProblems(changed("claude-haiku-5-5", null, "claude-code"), REVIEWED)).toEqual([
      "MODEL_NO_REQUEST claude-code@synthetic claude-haiku-5-5: no model turn reached the stub (exit 1)",
    ]);
  });

  it("row 9: a control id that gets a known model's budget reds: the probe could not have seen an unknown id", () => {
    expect(modelProblems(changed("claude-opus-9-9", { maxTokens: 128_000, effort: "medium" }, "claude-code"), REVIEWED)).toEqual([
      "MODEL_CONTROL claude-code@synthetic claude-opus-9-9: maxTokens is 128000, reviewed 32000",
      'MODEL_CONTROL claude-code@synthetic claude-opus-9-9: effort is "medium", reviewed "high"',
    ]);
  });

  it("row 10: audit crons that lost their effort argument red", () => {
    expect(modelProblems(changed(AUDIT_ASK, { effort: "medium" }), REVIEWED)).toEqual(
      PKGS.map((pkg) => `MODEL_SENT ${pkg}@synthetic ${AUDIT_ASK}: effort is "medium", reviewed "high"`),
    );
  });

  it("the first model turn is a POST to /v1/messages with tools and a budget above 1; anything else is skipped", () => {
    const turn = { model: "m", max_tokens: 128_000, tools: [{}], output_config: { effort: "medium" } };
    const at = (path: string, body: RecordedRequest["body"], method = "POST"): RecordedRequest => ({ method, path, body });
    const noise = [
      at("/v1/messages?beta=true", { ...turn, max_tokens: 1, model: "tiny" }),
      at("/v1/messages?beta=true", { ...turn, tools: [], model: "no-tools" }),
      at("/v1/messages/count_tokens?beta=true", { ...turn, model: "count" }),
      at("/v1/messages", undefined),
      at("/v1/messages", { ...turn, model: "get" }, "GET"),
    ];
    expect(firstModelTurn(noise)).toBeNull();
    expect(firstModelTurn([...noise, at("/v1/messages?beta=true", turn), at("/v1/messages", { ...turn, model: "second" })])).toEqual({
      model: "m",
      maxTokens: 128_000,
      effort: "medium",
    });
  });

  it("a pin nobody measured has no reviewed alias targets", () => {
    expect(failureOf(() => reviewedAliases("9.9.9"))).toMatch(/ALIAS_REVIEW_MISSING .* claude-code 9\.9\.9/);
    // Deliberately second literals: editing a map alone must red here, so the edit carries a new measurement.
    expect(REVIEWED_ALIASES["2.1.321"]).toEqual({ fable: "claude-fable-5-2", haiku: "claude-haiku-5-5", opus: "claude-opus-5-5", sonnet: "claude-sonnet-5-5" });
    expect(REVIEWED_ALIASES["2.1.354"]).toEqual({ fable: "claude-fable-5-2", haiku: "claude-haiku-5-5", opus: "claude-opus-5-6", sonnet: "claude-sonnet-5-6" });
  });
});

describe("model ids — where they come from", () => {
  it("row 5: a raw model-id literal in the runner reds even beside an AGENT_DEFAULT_MODEL import; a comment mention does not", () => {
    const reverted = [
      'import { AGENT_DEFAULT_MODEL } from "./agent-model-defaults";',
      "const opts = {",
      '  model: args.model ?? "claude-sonnet-5-5",',
      "};",
    ].join("\n");
    expect(rawTierLiterals(reverted)).toEqual(["claude-sonnet-5-5"]);
    expect(rawTierLiterals('/** Defaults to "claude-sonnet-5-5". */\nconst m = args.model ?? AGENT_DEFAULT_MODEL;\n')).toEqual([]);
  });

  it("row 5b: the runner literal check is family-agnostic — a new family or a `[1m]` suffix reds too", () => {
    expect(runnerModelLiterals('const m = args.model ?? "claude-mythos-5-2";\n')).toEqual(["claude-mythos-5-2"]);
    expect(runnerModelLiterals("const m = args.model ?? 'claude-sonnet-5-5[1m]';\n")).toEqual(["claude-sonnet-5-5[1m]"]);
    expect(runnerModelLiterals('// "claude-mythos-5-2" in a comment\nimport { query } from "@anthropic-ai/claude-agent-sdk";\n')).toEqual([]);
  });

  it("row 5 (real source): the SDK query() callers carry no raw model-id literal outside comments", () => {
    for (const rel of RUNNER_FILES) {
      expect(runnerModelLiterals(readFileSync(join(APP_ROOT, rel), "utf8")), rel).toEqual([]);
    }
  });

  it("the id union carries the AUTOFIX_PAIRS targets, the tier harvest, the SDK defaults and every reviewed alias target", () => {
    for (const aliases of Object.values(REVIEWED_ALIASES)) {
      const union = currentModelIds(aliases);
      expect(union).toEqual(
        expect.arrayContaining([
          AGENT_DEFAULT_MODEL,
          PDF_ROUTING_MODEL,
          AUDIT_MODEL,
          EXECUTION_MODEL,
          HAIKU_MODEL,
          ...distinctTargets(parseAutofixPairs(readFileSync(AUDIT_SH, "utf8"))),
          ...Object.values(aliases),
        ]),
      );
      expect(union.length).toBeGreaterThanOrEqual(MIN_CHECKED_IDS);
    }
    expect(harvestIds()).toEqual(expect.arrayContaining([AGENT_DEFAULT_MODEL, PDF_ROUTING_MODEL]));
  });
});

describe("installed binaries vs the package.json pins — stale-install messaging (synthetic)", () => {
  const PINS = { "claude-agent-sdk": "0.3.354", "claude-code": "2.1.354" };

  it("must-PASS control: both installed versions equal their pins", () => {
    expect(pinSkewProblems([{ pkg: "claude-agent-sdk", version: "0.3.354" }, { pkg: "claude-code", version: "2.1.354" }], PINS)).toEqual([]);
  });

  it("row 1: a stale install reds PIN_INSTALL_SKEW with the npm ci remedy, naming only the skewed package", () => {
    const got = pinSkewProblems([{ pkg: "claude-agent-sdk", version: "0.3.354" }, { pkg: "claude-code", version: "2.1.311" }], PINS);
    expect(got).toEqual(["PIN_INSTALL_SKEW claude-code installed 2.1.311, pinned 2.1.354 — run: cd apps/web-platform && npm ci"]);
  });

  it("row 2: both packages are resolved, named and hashed; a skewed or missing one fails even when the other has the same bytes", async () => {
    const nm = tmp("installed-nm-");
    const place = (pkg: string, version: string) => {
      const dir = join(nm, "@anthropic-ai", `${pkg}-linux-x64`);
      mkdirSync(dir, { recursive: true });
      writeFileSync(join(dir, "claude"), "same bytes");
      writeFileSync(join(dir, "package.json"), JSON.stringify({ version }));
    };
    place("claude-agent-sdk", "0.3.354");
    place("claude-code", "2.1.354");
    const both = await installedBinaries(nm, PINS);
    expect(both.map((b) => b.label)).toEqual(["claude-agent-sdk@0.3.354", "claude-code@2.1.354"]);
    expect(new Set(both.map((b) => b.sha256)).size).toBe(1);
    place("claude-code", "2.1.311");
    await expect(installedBinaries(nm, PINS)).rejects.toThrow(/PIN_INSTALL_SKEW claude-code installed 2\.1\.311, pinned 2\.1\.354/);
    rmSync(join(nm, "@anthropic-ai", "claude-code-linux-x64"), { recursive: true });
    await expect(installedBinaries(nm, PINS)).rejects.toThrow(/BINARY_MISSING: @anthropic-ai\/claude-code-linux-x64/);
  });
});

/** What server/chat-turn-stop.ts reads from the CLI's messages (#14551). The SDK's types do not name all of it. */
const CHAT_TURN_VOCABULARY = [
  RESUME_INSTRUCTION,
  "refusal_retry",
  "refused_message_id",
  "api_error_params",
  "supersedes",
  "retracted_message_uuids",
  "model_refusal_fallback",
];

/** The needles that a file does not hold, read in chunks that overlap. */
async function missingFrom(path: string, needles: readonly string[], highWaterMark = 1 << 20): Promise<string[]> {
  const missing = new Set(needles);
  const overlap = Math.max(...needles.map((n) => Buffer.byteLength(n))) - 1;
  let tail: Buffer = Buffer.alloc(0);
  for await (const chunk of createReadStream(path, { highWaterMark })) {
    const seen = Buffer.concat([tail, chunk as Buffer]);
    for (const needle of missing) if (seen.includes(needle)) missing.delete(needle);
    tail = seen.subarray(Math.max(0, seen.length - overlap));
  }
  return [...missing];
}

describe("what the chat runners read from the CLI (#14551)", () => {
  it("harness: a needle across two chunks is found, and an absent one is named", async () => {
    const file = join(tmp("vocabulary-"), "bin");
    writeFileSync(file, `xxxx${RESUME_INSTRUCTION}yy`);
    expect(await missingFrom(file, [RESUME_INSTRUCTION, "refusal_retry"], 10)).toEqual(["refusal_retry"]);
  });

  describe.skipIf(shouldSkipRealBinaryRows(process.platform, process.arch, process.env.CI))("the installed binaries", () => {
    it("still hold every field and sentence that the tracker relies on", async () => {
      for (const { label, path } of await installedBinaries()) {
        expect(await missingFrom(path, CHAT_TURN_VOCABULARY), `${label}: re-measure test/helpers/chat-turn-frames.ts`).toEqual([]);
      }
    }, 60_000);

    // The text of a capped turn tells the founder to send a new message, so a resumed session must not start over its limit.
    it("a session that spent its maxBudgetUsd runs the next message", async () => {
      const stub = await startAnthropicStub("true", {
        usage: (n) => ({ input_tokens: 10, output_tokens: n === 1 ? 100_000 : 10 }),
      });
      const home = tmp("budget-home-");
      const env = { ...cliEnv(home), ANTHROPIC_API_KEY: "dummy", ANTHROPIC_BASE_URL: `http://127.0.0.1:${stub.port}` };
      const send = async (prompt: string, resume?: string) => {
        let end = { subtype: "", cost: 0, session: "" };
        try {
          const options = { cwd: home, env, model: AGENT_DEFAULT_MODEL, tools: [], settingSources: [], maxBudgetUsd: 0.5, resume };
          for await (const m of query({ prompt, options })) {
            if (m.type === "result") end = { subtype: m.subtype, cost: m.total_cost_usd, session: m.session_id };
          }
        } catch (err) {
          if (end.subtype !== "error_max_budget_usd") throw err;
        }
        return end;
      };
      try {
        const first = await send("one");
        expect(first.subtype).toBe("error_max_budget_usd");
        const next = await send("two", first.session);
        expect(next).toMatchObject({ subtype: "success", session: first.session });
        // The total goes on from the first message, so it is over the limit; only this message's part counts.
        expect(next.cost).toBeGreaterThan(0.5);
      } finally {
        await stub.close();
      }
    }, 90_000);
  });
});

describe.skipIf(shouldSkipRealBinaryRows(process.platform, process.arch, process.env.CI))(
  "Guards 4 to 6 — the installed claude-agent-sdk and claude-code linux-x64 binaries (#8643)",
  () => {
    let probes: ModelProbe[] = [];
    let reviewed: ReviewedModels;

    beforeAll(async () => {
      const aliases = reviewedAliases(readPin());
      reviewed = { ids: currentModelIds(aliases), aliases, efforts: REVIEWED_DEFAULT_EFFORT };
      const bins = await installedBinaries();
      const started = Date.now();
      probes = await probeBinaries(bins, reviewed);
      process.stdout.write(
        `model probes: ${bins.map((b) => `${b.label} sha256:${b.sha256.slice(0, 12)}`).join(", ")}; ` +
          `${modelAsks(reviewed).length} questions per distinct binary in ${Math.round((Date.now() - started) / 1000)} s\n`,
      );
    }, 300_000);

    it("both binaries send every current id, alias and audit argument as reviewed, and an unknown id as unknown", () => {
      expect(failureOf(() => assertModels(probes, reviewed))).toBe("");
    });

    it("harness: with every reviewed effort flipped, each id reds in each package — the comparison reads the real answers", () => {
      const efforts = Object.fromEntries(Object.keys(REVIEWED_DEFAULT_EFFORT).map((id) => [id, "xhigh"]));
      const got = modelProblems(probes, { ...reviewed, efforts });
      expect(got).toHaveLength(BUN_FLOOR_PACKAGES.length * (reviewed.ids.length + ALIAS_FAMILIES.length));
      for (const line of got) expect(line).toMatch(/^MODEL_SENT .*: effort is "medium", reviewed "xhigh"$/);
    });
  },
);
