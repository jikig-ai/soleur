import { describe, it, expect } from "vitest";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import path from "node:path";
import { parse as parseYaml } from "yaml";
import { gitCleanEnv } from "../../../../plugins/soleur/test/lib/git-clean-env";
import { gitFixtureEnv } from "../../../../plugins/soleur/test/lib/git-fixture-env";
import { stripComments } from "../approval/source-scan";
import { rowsLine } from "./egress-chain/verdicts.mjs";

// Guards for the iron-proxy image pin and its mirror workflow (gate A-5 of the
// 2026-11-18 DPIA re-screen, PR-2 of #11637). Plan:
// knowledge-base/project/plans/archive/20261202-001709-2026-12-01-feat-iron-proxy-image-mirror-digest-pin-plan.md
// section "Guard Contract".
//
// Guard 1: pin shape and retention fit. Guard 2: workflow shape. Guard 2b: each engine mode's
// statements, in order (GHCR visibility read before the push, after it, and before zot; CLO R-L8).
// Guard 2c: what each packages-API answer does, run against the engine's own functions.
// Guard 2d: what each cosign answer does (signing, verification, the unsigned refusal, the signature-tag
// check), run against the engine's own functions; plus the engine's per-mode completion line and its
// tool-integrity refusals (PR-3a0 of #11637).
// Guard 3: A-5 scope (only reviewed files name the image or its digest before PR-3). The plan's
// root-list design for Guard 3 is superseded by the closed allowlist below; see
// knowledge-base/project/learnings/2026-12-01-a-no-reference-guard-must-be-a-closed-allowlist-not-a-root-list.md.
// Guard 4: the digest the probe and session rows last ran on equals the production pin (drift between two literals).
// Guards B1 to B4 (#14436, our own build; plan 2026-12-27-feat-iron-proxy-self-build-and-repin-plan.md, section
// "Guard Contract"): B1 recipes, B2 credentials and builds in the mirror workflow, B3 no public copy, B4 a tag
// never changes its bytes. They are at the end of this file; B5 is in scheduled-egress-injector-watch.test.sh.
// Guard 3 shells out to `git grep` over the tracked tree; nothing touches the network.

/** Escape every RegExp metacharacter (backslash included) so a fixture value matches only itself. */
const reEscape = (v: string): string => v.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
/** Whether a text names Docker Hub, compared word by word. */
const namesDockerHub = (v: string): boolean => v.split(/[^\w.]+/).some((w) => w === "docker.io" || w.endsWith(".docker.io"));
/** The environment for a child process that needs no other: ours without `GIT_*`, so a git hook's repository never leaks in. */
const childEnv = (): NodeJS.ProcessEnv => gitCleanEnv() as unknown as NodeJS.ProcessEnv;
const REPO_ROOT = path.resolve(__dirname, "..", "..", "..", "..");
const SIDECAR = path.join(REPO_ROOT, "apps/web-platform/infra/iron-proxy-image.provenance.md");
const ENGINE = path.join(REPO_ROOT, "scripts/iron-proxy-image-mirror.sh");
const WORKFLOW = path.join(REPO_ROOT, ".github/workflows/iron-proxy-image-mirror.yml");
const ZOT_CLOUD_INIT = path.join(REPO_ROOT, "apps/web-platform/infra/cloud-init-registry.yml");

const PIN_FIELDS = ["digest", "mirror_repo", "mirror_tag", "candidate"] as const;
type Pin = Record<(typeof PIN_FIELDS)[number], string>;

function read(file: string): string {
  if (!existsSync(file)) throw new Error(`missing guarded file: ${path.relative(REPO_ROOT, file)}`);
  return readFileSync(file, "utf8");
}

// The test's OWN parser. It is deliberately not shared with the engine: the
// engine's parse is compared against this one via `--mode print-pin`.
function parsePin(text: string): Pin {
  const found: Partial<Record<string, string[]>> = {};
  for (const line of text.split("\n")) {
    const m = /^\|\s*([a-z_]+)\s*\|\s*`?([^`|]*?)`?\s*\|/.exec(line);
    if (!m || !(PIN_FIELDS as readonly string[]).includes(m[1])) continue;
    (found[m[1]] ??= []).push(m[2].trim());
  }
  const pin = {} as Pin;
  for (const f of PIN_FIELDS) {
    const vals = found[f] ?? [];
    if (vals.length !== 1) throw new Error(`pin field ${f}: expected exactly 1 row, found ${vals.length}`);
    pin[f] = vals[0];
  }
  return pin;
}

function enginePrintPin(): Partial<Pin> {
  const r = spawnSync("bash", [ENGINE, "--mode", "print-pin"], { encoding: "utf8", cwd: REPO_ROOT, env: childEnv() });
  if (r.status !== 0) throw new Error(`engine print-pin exited ${r.status}: ${r.stderr}`);
  const out: Partial<Pin> = {};
  for (const line of r.stdout.split("\n")) {
    const m = /^([a-z_]+)=(.*)$/.exec(line);
    if (m && (PIN_FIELDS as readonly string[]).includes(m[1])) out[m[1] as keyof Pin] = m[2];
  }
  return out;
}

// The zot config JSON, read from the registry cloud-init's /etc/zot/config.json block (template
// placeholders replaced) and parsed, so the retention check reads the policy zot reads.
function zotConfig(): any {
  const lines = read(ZOT_CLOUD_INIT).split("\n");
  const at = lines.findIndex((l) => /^\s*- path: \/etc\/zot\/config\.json\s*$/.test(l));
  if (at < 0 || !/^\s*content: \|\s*$/.test(lines[at + 1] ?? "")) throw new Error("zot config.json block not found");
  const body: string[] = [];
  for (const l of lines.slice(at + 2)) {
    if (l.trim() !== "" && !/^ {6}/.test(l)) break;
    body.push(l);
  }
  return JSON.parse(body.join("\n").replace(/\$\{[a-z_]+\}/g, "x"));
}

// zot's repository globs: `**` crosses `/`, `*` does not, and every other character is literal.
// zot's `?` and `[...]` are not modelled (no repository glob in the zot config uses them).
function globMatches(glob: string, repo: string): boolean {
  const esc = (part: string) => part.replace(/[.+?^${}()|[\]\\]/g, "\\$&").replace(/\*/g, "[^/]*");
  const re = glob.split("**").map(esc).join(".*");
  return new RegExp(`^${re}$`).test(repo);
}

// zot v2.1.22 applies the FIRST retention policy whose repositories match, then the FIRST keepTags
// entry with a matching pattern; patterns are Go regexp MatchString, UNANCHORED (measured,
// pkg/retention). The JS RegExp below is used unanchored the same way (RE2-compatible subset).
function keepTagsEntryFor(repo: string, tag: string): Record<string, unknown> | undefined {
  const policies = zotConfig().storage?.retention?.policies ?? [];
  const policy = policies.find((p: { repositories?: string[] }) => (p.repositories ?? []).some((g) => globMatches(g, repo)));
  if (!policy) return undefined;
  return (policy.keepTags ?? []).find((k: { patterns?: string[] }) => (k.patterns ?? []).some((p) => new RegExp(p).test(tag)));
}

describe("Guard 1 helper — globMatches follows zot's repository globs", () => {
  it("`**` crosses `/`, `*` does not, and regex metacharacters are literal", () => {
    const rows: [string, string, boolean][] = [
      ["**", "a/b", true],
      ["**", "jikig-ai/iron-proxy", true],
      ["jikig-ai/*", "jikig-ai/x", true],
      ["jikig-ai/*", "jikig-ai/x/y", false],
      ["jikig-ai/**", "jikig-ai/x/y", true],
      ["***", "a/b", true],
      ["a.b", "axb", false],
      ["a.b", "a.b", true],
      ["a+b", "aab", false],
      ["x/**/y", "x/a/b/y", true],
      ["x/*/y", "x/a/b/y", false],
      ["a?b", "b", false],
      ["a?b", "a?b", true],
      ["a{2}", "aa", false],
      ["iron-proxy", "jikig-ai/iron-proxy", false],
      ["*/x", "a/b/x", false],
    ];
    for (const [glob, repo, want] of rows) expect(globMatches(glob, repo), `${glob} ~ ${repo}`).toBe(want);
  });
});

describe("Guard 1 — iron-proxy pin shape and retention fit", () => {
  const pin = parsePin(read(SIDECAR));

  it("digest is sha256 plus 64 lowercase hex", () => {
    expect(pin.digest).toMatch(/^sha256:[0-9a-f]{64}$/);
  });

  it("the mirror repository is well formed", () => {
    expect(pin.mirror_repo).toMatch(/^jikig-ai\/[a-z0-9._-]+$/);
  });

  it.each(["mirror_tag", "candidate"] as const)("%s is a v-semver tag, ours or upstream's, that zot's retention keeps while it is among the newest pushes", (field) => {
    if (field === "candidate" && pin.candidate === "none") return;
    expect(pin[field]).toMatch(/^v[0-9]+\.[0-9]+\.[0-9]+(-soleur\.[1-9][0-9]*)?$/);
    const entry = keepTagsEntryFor(pin.mirror_repo, pin[field]);
    expect(entry, "first matching keepTags entry").toBeDefined();
    for (const k of ["pulledWithin", "pushedWithin", "mostRecentlyPulledCount"]) expect(entry![k], k).toBeUndefined();
    const count = entry!.mostRecentlyPushedCount;
    expect(count === undefined || (Number.isInteger(count) && (count as number) >= 1), "mostRecentlyPushedCount").toBe(true);
  });

  it("the engine parses the same pin as this test", () => {
    expect(enginePrintPin()).toEqual(pin);
  });

  it("the engine refuses any argument shape other than --mode <known> with its usage exit", () => {
    const shapes = [[], ["--mode"], ["--mode", "bogus"], ["--mode", "print-pin", "--extra"], ["--digest", "x"], ["--digest", "print-pin"],
      ["--mode", ""], ["--mode", "verify|x"], ["--mode", "publish-ghcr|sign-ghcr"], ["--mode", "mirror"], ["--mode", "mirror-ghcr"]];
    for (const args of shapes) {
      const r = spawnSync("bash", [ENGINE, ...args], { encoding: "utf8", cwd: REPO_ROOT, env: childEnv() });
      const label = `args ${JSON.stringify(args)}`;
      expect(r.status, label).toBe(64);
      expect(r.stderr, label).toMatch(/^usage: iron-proxy-image-mirror\.sh/);
      expect(r.stdout, label).not.toMatch(/IRON_PROXY_/);
    }
  });
});

type Step = { id?: string; name?: string; run?: string; if?: string; "continue-on-error"?: unknown; uses?: string; with?: Record<string, unknown>; shell?: string; env?: Record<string, string> };
type Job = { if?: string; needs?: unknown; permissions?: unknown; steps?: Step[]; with?: Record<string, unknown>; "continue-on-error"?: unknown; environment?: unknown };

const MIRROR_IF = "github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main' && inputs.mode == 'mirror'";
const JOBS = {
  rehearse: {
    if: "github.event_name == 'pull_request'",
    needs: undefined,
    permissions: { contents: "read" },
    environment: undefined,
  },
  // Waits for the owner's click; the first job of every publishing run.
  approve: { if: MIRROR_IF, needs: undefined, permissions: { contents: "read" }, environment: "iron-proxy-publish-approval" },
  // Runs upstream build code, so it holds no id-token and names no environment.
  "publish-ghcr": { if: MIRROR_IF, needs: "approve", permissions: { contents: "read", packages: "write" }, environment: undefined },
  // The only job holding the OIDC token `cosign sign` exchanges with Fulcio (CTO F44): its step list is
  // pinned below, so no registry bridge or Doppler install can run beside the token.
  "sign-ghcr": {
    if: MIRROR_IF,
    needs: "publish-ghcr",
    permissions: { contents: "read", packages: "write", "id-token": "write" },
    environment: "infra-privileged",
  },
  // The zot leg: runs the bridge, so it holds no id-token and only reads GHCR.
  "mirror-zot": {
    if: MIRROR_IF,
    needs: "sign-ghcr",
    permissions: { contents: "read", packages: "read" },
    environment: "infra-privileged",
  },
  // Both read-only modes: the pin or the candidate.
  verify: {
    if: "github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main' && (inputs.mode == 'verify' || inputs.mode == 'verify-candidate')",
    needs: undefined,
    permissions: { contents: "read", packages: "read" },
    environment: undefined,
  },
} as const;
type JobName = keyof typeof JOBS;
// Every job but approve runs the engine in the mode of its own name; verify runs it in the dispatched mode, which its
// condition limits to the two in VERIFY_MODES.
const VERIFY_MODES = ["verify", "verify-candidate"];
type EngineJob = Exclude<JobName, "approve">;
const ENGINE_JOBS = (Object.keys(JOBS) as JobName[]).filter((j): j is EngineJob => j !== "approve");

// Signing (PR-3a0 of #11637, obligation 8; CTO rulings F22 and F36-F50 of 2026-12-06, recorded in
// knowledge-base/project/specs/archive/20261206-184125-feat-credential-broker-pr3a0-11637/decision-challenges.md). The sign-ghcr
// job signs the index once, at GHCR; mirror-zot copies the signature tag and then the image to zot; every
// mode verifies OFFLINE with exactly one of two identity pairs (this workflow on main, under either org
// during the ADR-340 transfer), the way ci-deploy.sh verifies the app image on the host. Not the app
// image's COSIGN_IDENTITY_REGEXP (defined in ci-deploy.sh): a signature by the release workflow must not
// verify here, and does not (measured below).
//
// PR-3b2 of #11637 (CTO R17, CLO L13): the identities, issuer and trusted root are read from the shared
// constants file `apps/web-platform/infra/iron-proxy-cosign.env` (read by this test, by the release fetch
// `apps/web-platform/infra/fetch-iron-proxy-binary.sh` and, under the CTO's 2026-12-10 AC-L8 ruling, the
// injector's restore path, which is that fetch). The engine's pinned lines below are compared against them.
const COSIGN_ENV = path.join(REPO_ROOT, "apps/web-platform/infra/iron-proxy-cosign.env");
const COSIGN_ENV_KEYS = ["IRON_PROXY_COSIGN_IDENTITIES", "IRON_PROXY_COSIGN_ISSUER", "IRON_PROXY_TRUSTED_ROOT"] as const;
// The test's OWN parser of the plain KEY=value file: comments and blank lines skipped; every other line is one
// known key, exactly once, with a non-empty value and no quoting or expansion; anything else throws.
function parseCosignEnv(text: string): Record<(typeof COSIGN_ENV_KEYS)[number], string> {
  const out: Partial<Record<string, string>> = {};
  for (const line of text.split("\n")) {
    if (line.trim() === "" || /^\s*#/.test(line)) continue;
    const m = /^([A-Z][A-Z0-9_]*)=([^\s"'`$\\][^"'`$\\]*[^\s"'`$\\]|[^\s"'`$\\])$/.exec(line);
    if (!m) throw new Error(`cosign env: malformed line: ${line}`);
    if (!(COSIGN_ENV_KEYS as readonly string[]).includes(m[1])) throw new Error(`cosign env: unknown key ${m[1]}`);
    if (out[m[1]] !== undefined) throw new Error(`cosign env: duplicate key ${m[1]}`);
    out[m[1]] = m[2];
  }
  for (const k of COSIGN_ENV_KEYS) if (out[k] === undefined) throw new Error(`cosign env: missing key ${k}`);
  return out as Record<(typeof COSIGN_ENV_KEYS)[number], string>;
}
const COSIGN_ENV_VALUES = parseCosignEnv(read(COSIGN_ENV));
const COSIGN_IDENTITIES = COSIGN_ENV_VALUES.IRON_PROXY_COSIGN_IDENTITIES.split(" ");
// Each identity names its workflow repository and ref; the engine passes both as exact flags.
const IDENTITY_SHAPE = /^https:\/\/github\.com\/([a-z0-9-]+\/[a-z0-9._-]+)\/\.github\/workflows\/iron-proxy-image-mirror\.yml@(refs\/heads\/main)$/;
const COSIGN_WF_REPOS = COSIGN_IDENTITIES.map((i) => IDENTITY_SHAPE.exec(i)?.[1] ?? "unparseable");
const COSIGN_ISSUER = COSIGN_ENV_VALUES.IRON_PROXY_COSIGN_ISSUER;
const COSIGN_WF_REF = "refs/heads/main";
const TRUSTED_ROOT = COSIGN_ENV_VALUES.IRON_PROXY_TRUSTED_ROOT;
const WORKFLOW_FILE = path.basename(WORKFLOW);
// The same installer SHA and cosign version as reusable-release.yml (asserted below against that file).
const COSIGN_INSTALLER = "sigstore/cosign-installer@6f9f17788090df1f26f669e9d70d6ae9567deba6";
const COSIGN_RELEASE = "v3.1.1";
// The identity pins: one whole engine line each, written exactly once and never anywhere else.
const IDENTITY_PIN_LINES = [
  `COSIGN_IDENTITIES=(${COSIGN_IDENTITIES.map((i) => `"${i}"`).join(" ")})`,
  `COSIGN_WF_REPOS=(${COSIGN_WF_REPOS.map((r) => `"${r}"`).join(" ")})`,
  `COSIGN_ISSUER="${COSIGN_ISSUER}"`,
  `COSIGN_WF_REF="${COSIGN_WF_REF}"`,
  `TRUSTED_ROOT="$ROOT/${TRUSTED_ROOT}"`,
];
// The target pins: what every copy, sign and verify addresses. A repointed GHCR_REPO or ZOT_REPO would let
// both signature checks read one registry (structural review, 2026-12-06).
const TARGET_PIN_LINES = [
  'ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1',
  'ZOT="127.0.0.1:5000"',
  // What push() publishes: the build step's output, never a caller's path.
  'LAYOUT="${RUNNER_TEMP:-/nonexistent}/iron-proxy/layout"',
  'GHCR_REPO="ghcr.io/${MIRROR_REPO}"',
  'ZOT_REPO="${ZOT}/${MIRROR_REPO}"',
  'GHCR_REF="${GHCR_REPO}:${MIRROR_TAG}"',
  'ZOT_REF="${ZOT_REPO}:${MIRROR_TAG}"',
  'GHCR_SIG="${GHCR_REPO}:sha256-${DIGEST#sha256:}"',
  'ZOT_SIG="${ZOT_REPO}:sha256-${DIGEST#sha256:}"',
];
// Measured 2026-12-06 with cosign v3.1.1 against a throwaway zot and GHCR:
// - an unsigned image exits 10 and prints exactly COSIGN_UNSIGNED_LINE (a missing repository answers the same,
//   which is why the engine probes only after verify_target has read the repository);
// - a keyless signature by another workflow (the app image's release workflow on main) exits 1 with
//   COSIGN_WRONG_IDENTITY_PREFIX, for both identity pairs;
// - a copy signed with a throwaway key (no certificate, no log entry) exits 1 with COSIGN_OTHER_SIGNER_LINE;
// - a flag typo, an unreadable trusted root and an unreachable registry each exit 1 with other text.
const COSIGN_UNSIGNED_RC = 10;
const COSIGN_UNSIGNED_LINE = "Error: no signatures found";
const COSIGN_WRONG_IDENTITY_PREFIX =
  "Error: no matching attestations: failed to verify certificate identity: no matching CertificateIdentity found, last error: expected SAN value";
const COSIGN_OTHER_SIGNER_LINE =
  "Error: no matching attestations: failed to verify log inclusion: not enough verified log entries from transparency log: 0 < 1";
// Each job's completion step, pinned whole: its completion line, the count of its marker, and one marker per
// expected target (so both signature checks cannot read one registry). Generated from one spec so a dropped
// `exit 1` or a `true ||` cannot keep a substring match.
const DONE_SPEC: Record<EngineJob, { done: string; mark: string; n: number; targets: [string, string][]; label: string }> = {
  rehearse: {
    done: "IRON_PROXY_MIRROR_DONE mode=rehearse targets=2 signed=0 unsigned_refused=2",
    mark: "IRON_PROXY_MIRROR_UNSIGNED_REFUSED", n: 2,
    targets: [["127\\.0\\.0\\.1:5000/rehearse/a@", "rehearse/a"], ["127\\.0\\.0\\.1:5000/rehearse/b@", "rehearse/b"]],
    label: "rehearsal",
  },
  // Nothing is signed yet, so its marker is the checked target itself.
  "publish-ghcr": {
    done: "IRON_PROXY_MIRROR_DONE mode=publish-ghcr targets=1 signed=0 unsigned_refused=0",
    mark: "IRON_PROXY_MIRROR", n: 1, targets: [["ghcr\\.io/", "GHCR"]], label: "publish (GHCR)",
  },
  "sign-ghcr": {
    done: "IRON_PROXY_MIRROR_DONE mode=sign-ghcr targets=1 signed=1 unsigned_refused=0",
    mark: "IRON_PROXY_MIRROR_SIGNED", n: 1, targets: [["ghcr\\.io/", "GHCR"]], label: "signature (GHCR)",
  },
  "mirror-zot": {
    done: "IRON_PROXY_MIRROR_DONE mode=mirror-zot targets=2 signed=2 unsigned_refused=0",
    mark: "IRON_PROXY_MIRROR_SIGNED", n: 2, targets: [["ghcr\\.io/", "GHCR"], ["127\\.0\\.0\\.1:5000/", "zot"]], label: "mirror (zot)",
  },
  verify: {
    done: "IRON_PROXY_MIRROR_DONE mode=${VERIFY_MODE} targets=2 signed=2 unsigned_refused=0",
    mark: "IRON_PROXY_MIRROR_SIGNED", n: 2, targets: [["ghcr\\.io/", "GHCR"], ["127\\.0\\.0\\.1:5000/", "zot"]], label: "${VERIFY_MODE}",
  },
};
const LOG = '"$RUNNER_TEMP/engine.log"';
function doneBody(job: EngineJob): string[] {
  const { done, mark, n, targets, label } = DONE_SPEC[job];
  const quoted = (v: string) => (v.includes("${") ? `"${v}"` : `'${v}'`);
  const out = [
    "set -euo pipefail",
    `grep -qx ${quoted(done)} ${LOG} \\`,
    '  || { echo "::error::engine did not print its completion line"; exit 1; }',
    `[[ "$(grep -c '^${mark} ' ${LOG})" == "${n}" ]] \\`,
    `  || { echo "::error::engine did not print ${n} ${mark} line(s)"; exit 1; }`,
  ];
  for (const [pat, name] of targets) {
    out.push(`[[ "$(grep -c '^${mark} target=${pat}' ${LOG})" == "1" ]] \\`);
    out.push(`  || { echo "::error::engine did not print exactly one ${mark} line for ${name}"; exit 1; }`);
  }
  out.push(`{ echo ${quoted(`### iron-proxy image ${label}`)}; echo '\`\`\`'; grep -E '^IRON_PROXY_(MIRROR|VISIBILITY)' ${LOG}; echo '\`\`\`'; } >> "$GITHUB_STEP_SUMMARY"`);
  return out;
}
// The completion line of each mode the engine runs in, and the job whose step requires it.
const DONE_LINES: [string, EngineJob, string][] = (Object.keys(DONE_SPEC) as EngineJob[]).flatMap((j) =>
  (j === "verify" ? VERIFY_MODES : [j]).map((m): [string, EngineJob, string] => [m, j, DONE_SPEC[j].done.replace("${VERIFY_MODE}", m)]));

// The engine's calls that only read files or main: they need no token and print no completion line.
const PURE_MODES = ["check-candidate", "print-candidate", "print-rehearsal"];
const engineModes = (s: Step): string[] =>
  [...`${s.run ?? ""} ${s.uses ?? ""}`.matchAll(/iron-proxy-image-mirror\.sh(?:\s+--mode\s+([^\s)"]+))?/g)].map((m) => m[1] ?? "none");
// A job's engine step: the one call that is not a pure mode.
const isEngineStep = (s: Step) => engineModes(s).some((m) => !PURE_MODES.includes(m));
const runLines = (run: string | undefined) => (run ?? "").split("\n").map((l) => l.trimEnd()).filter((l) => l.trim() !== "");
const stepKey = (s: Step) => s.uses ?? s.name ?? "?";
// Each job's whole key set: a job-level `env:`, `defaults:`, `container:` or `services:` would change what
// every step runs with, so none may appear unreviewed (security and test-design review, 2026-12-06).
const JOB_KEYS: Record<JobName, string[]> = {
  rehearse: ["if", "permissions", "runs-on", "steps", "timeout-minutes"],
  approve: ["environment", "if", "permissions", "runs-on", "steps", "timeout-minutes"],
  "publish-ghcr": ["if", "needs", "permissions", "runs-on", "steps", "timeout-minutes"],
  "sign-ghcr": ["environment", "if", "needs", "permissions", "runs-on", "steps", "timeout-minutes"],
  "mirror-zot": ["environment", "if", "needs", "permissions", "runs-on", "steps", "timeout-minutes"],
  verify: ["if", "permissions", "runs-on", "steps", "timeout-minutes"],
};
const STEP_KEYS = new Set(["id", "name", "uses", "with", "run", "if", "shell", "env"]);
const isVerify = (j: JobName) => j === "verify";
const MODE_ENV = { VERIFY_MODE: "${{ inputs.mode }}" };
// The --mode a job's engine step passes.
const modeArg = (j: EngineJob) => (isVerify(j) ? '"$VERIFY_MODE"' : j);
// The rehearsal holds no token at all; the approval and the pure engine modes need none.
const ENGINE_STEP_ENV = (j: EngineJob): Record<string, string> | undefined =>
  j === "rehearse"
    ? undefined
    : { GITHUB_TOKEN: "${{ secrets.GITHUB_TOKEN }}", ...(isVerify(j) ? { DOPPLER_TOKEN: "${{ secrets.DOPPLER_TOKEN_PRD }}", ...MODE_ENV } : {}) };
// The crane install, the same body in every job: the only INLINE step allowed to write $GITHUB_PATH
// (cosign-installer and the bridge action write it or $GITHUB_ENV from their own pinned code).
const CRANE_STEP = "Install crane (pinned, sha256-checked)";
const CRANE_INSTALL = [
  "set -euo pipefail",
  'url="https://github.com/google/go-containerregistry/releases/download/${CRANE_VERSION}/go-containerregistry_Linux_x86_64.tar.gz"',
  `curl --proto '=https' -fsSL --retry 3 --retry-all-errors -m 120 -o "$RUNNER_TEMP/crane.tgz" "$url"`,
  'echo "${CRANE_SHA256}  $RUNNER_TEMP/crane.tgz" | sha256sum -c -',
  'mkdir -p "$RUNNER_TEMP/bin"',
  'tar -xzf "$RUNNER_TEMP/crane.tgz" -C "$RUNNER_TEMP/bin" crane',
  'echo "$RUNNER_TEMP/bin" >> "$GITHUB_PATH"',
];
// The engine step's whole body per job: the engine, its mode, the log the completion step reads.
const ENGINE_STEP_BODY = (j: EngineJob): string[] => [
  "set -euo pipefail",
  (isVerify(j) ? "doppler run --only-secrets ZOT_PULL_USER --only-secrets ZOT_PULL_TOKEN -- env -u DOPPLER_TOKEN " : "") +
    `bash scripts/iron-proxy-image-mirror.sh --mode ${modeArg(j)} 2>&1 | tee ${LOG}`,
];
const GRYPE_INSTALL = [
  "set -euo pipefail",
  'url="https://github.com/anchore/grype/releases/download/v${GRYPE_VERSION}/grype_${GRYPE_VERSION}_linux_amd64.tar.gz"',
  `curl --proto '=https' -fsSL --retry 3 --retry-all-errors -m 300 -o "$RUNNER_TEMP/grype.tgz" "$url"`,
  'echo "${GRYPE_SHA256}  $RUNNER_TEMP/grype.tgz" | sha256sum -c -',
  'tar -xzf "$RUNNER_TEMP/grype.tgz" -C "$RUNNER_TEMP/bin" grype',
  'timeout -k 5 900 "$RUNNER_TEMP/bin/grype" db update >/dev/null',
];
const APPROVAL_ENV = "iron-proxy-publish-approval";
const refuse = (why: string) => `  || { echo "::error::IRON_PROXY_MIRROR_FAIL stage=approval ${why}"; exit 1; }`;
const APPROVAL_BODY = [
  "set -euo pipefail",
  `out="$(gh api "repos/\${GITHUB_REPOSITORY}/environments/${APPROVAL_ENV}")" \\`,
  refuse("the approval environment could not be read"),
  `jq -e '[.protection_rules[]? | .type] | index("required_reviewers") and index("branch_policy")' <<<"$out" >/dev/null \\`,
  refuse("the approval environment has no required reviewers or no branch policy"),
  `jq -e '[.protection_rules[]? | select(.type == "required_reviewers") | .reviewers[]?] | length > 0' <<<"$out" >/dev/null \\`,
  refuse("the approval environment lists no reviewer"),
  `jq -e '.can_admins_bypass == false' <<<"$out" >/dev/null \\`,
  refuse("can_admins_bypass is not false: an administrator can bypass, or GitHub did not return the field"),
  `pol="$(gh api --paginate "repos/\${GITHUB_REPOSITORY}/environments/${APPROVAL_ENV}/deployment-branch-policies")" \\`,
  refuse("the approval environment's branch policies could not be read"),
  "# --paginate prints one document per page: -s reads them all, so a rule on a later page counts too.",
  `jq -es 'map(.branch_policies[]) as $p | ($p | length) > 0 and all($p[]; .type == "branch" and .name == "main")' <<<"$pol" >/dev/null \\`,
  refuse("the approval environment admits more than main"),
  'echo "IRON_PROXY_MIRROR_APPROVAL environment=protected"',
];
// Every step of every job, in order. A step without `run` here has its body pinned elsewhere or, for the
// throwaway zot and the bridge teardown, not at all.
type StepSpec = { key: string; id?: string; run?: string[]; if?: string; env?: Record<string, string>; with?: Record<string, unknown> };
const CHECKOUT = "actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5";
const BUILDX_ACTION = "docker/setup-buildx-action@8d2750c68a42422c14e847fe6c8ac0403b4cbd6f";
const BRIDGE = "./.github/actions/cf-tunnel-registry-bridge";
const one = (cmd: string): string[] => ["set -euo pipefail", ...cmd.split("\n")];
const TAG_ENV = { RECIPE_TAG: "${{ steps.recipe.outputs.tag }}" };
const HAS_TAG = "steps.recipe.outputs.tag != ''";
const tools: StepSpec[] = [
  { key: CHECKOUT, with: { "persist-credentials": false } },
  { key: CRANE_STEP, run: CRANE_INSTALL },
  { key: COSIGN_INSTALLER, with: { "cosign-release": COSIGN_RELEASE } },
];
const checkCandidate: StepSpec = {
  key: "Check that main still names this candidate",
  env: { APPROVED_INDEX_DIGEST: "${{ inputs.index_digest }}" },
  run: one("bash scripts/iron-proxy-image-mirror.sh --mode check-candidate"),
};
const nameTag = (key: string, mode: string): StepSpec => ({
  key,
  id: "recipe",
  run: one(`tag="$(bash scripts/iron-proxy-image-mirror.sh --mode ${mode})"\necho "tag=\${tag}" >> "$GITHUB_OUTPUT"`),
});
const engineSteps = (j: EngineJob, key: string): StepSpec[] => [
  { key, run: ENGINE_STEP_BODY(j), env: ENGINE_STEP_ENV(j) },
  { key: "Require the engine's completion line", run: doneBody(j), env: isVerify(j) ? MODE_ENV : undefined },
];
const upstreamCheck: StepSpec = {
  key: "Check that the source commit is on upstream's main",
  env: TAG_ENV,
  run: one('bash scripts/iron-proxy-build.sh --check-upstream "$RECIPE_TAG"'),
};
const scan: StepSpec = { key: "Scan the built image", env: TAG_ENV, run: one('bash scripts/iron-proxy-build.sh --scan "$RECIPE_TAG" --out "$RUNNER_TEMP/iron-proxy"') };
const grype: StepSpec = { key: "Install Grype and its database (pinned, sha256-checked)", run: GRYPE_INSTALL };
const bridge = (extra: Record<string, unknown> = {}): StepSpec => ({
  key: BRIDGE,
  with: {
    "doppler-token": "${{ secrets.DOPPLER_TOKEN_PRD }}",
    "cloudflared-version": "2026.12.2",
    "cloudflared-sha256": "758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2",
    ...extra,
  },
});
const teardown: StepSpec = { key: "Tear down cloudflared registry bridge", if: "always()" };
const verifySteps = (j: EngineJob, key: string): StepSpec[] => [
  ...tools,
  { key: "DopplerHQ/cli-action@5351693ec144fc7f7a2d30025061acfc3c53c47c" },
  // Never the push login: a read-only job must not hold the write credential.
  bridge({ "skip-docker-login": "true" }),
  ...engineSteps(j, key),
  teardown,
];
const STEPS = (buildkit: string): Record<JobName, StepSpec[]> => ({
  rehearse: [
    ...tools,
    nameTag("Name the recipe to rehearse", "print-rehearsal"),
    ...[
      upstreamCheck,
      { key: BUILDX_ACTION, id: "buildx", with: { "driver-opts": `image=${buildkit}` } },
      { key: "Build the recipe and run the binary once", env: TAG_ENV, run: one('bash scripts/iron-proxy-build.sh --recipe "$RECIPE_TAG" --out "$RUNNER_TEMP/iron-proxy" --rehearse') },
      grype,
      scan,
      { key: "Start a throwaway zot (the production zot image pin)" },
      ...engineSteps("rehearse", "Rehearse the push, the copy and the checks"),
    ].map((s: StepSpec) => ({ ...s, if: HAS_TAG })),
  ],
  approve: [
    { key: "Verify the approval environment is protected", env: { GH_TOKEN: "${{ github.token }}" }, run: APPROVAL_BODY },
    tools[0],
    checkCandidate,
  ],
  // No cosign: this job neither signs nor checks a signature.
  "publish-ghcr": [
    ...tools.filter((s) => s.key !== COSIGN_INSTALLER),
    checkCandidate,
    nameTag("Name the candidate", "print-candidate"),
    upstreamCheck,
    { key: BUILDX_ACTION, id: "buildx", with: { cleanup: false, "driver-opts": `image=${buildkit}` } },
    { key: "Build the candidate", env: TAG_ENV, run: one('bash scripts/iron-proxy-build.sh --recipe "$RECIPE_TAG" --out "$RUNNER_TEMP/iron-proxy"') },
    grype,
    scan,
    { key: "Remove the builder", env: { BUILDER: "${{ steps.buildx.outputs.name }}" }, run: one('docker buildx rm --force "$BUILDER"') },
    checkCandidate,
    ...engineSteps("publish-ghcr", "Push to GHCR"),
  ],
  "sign-ghcr": [...tools, checkCandidate, ...engineSteps("sign-ghcr", "Sign at GHCR")],
  "mirror-zot": [...tools, bridge(), ...engineSteps("mirror-zot", "Copy the signature and the image to zot and verify"), teardown],
  verify: verifySteps("verify", "Verify both copies"),
});
type Workflow = { "run-name"?: string; on: Record<string, unknown>; permissions?: unknown; defaults?: unknown; concurrency?: unknown; env?: Record<string, unknown>; jobs: Record<string, Job> };
// The one BuildKit image the workflow's builders use, or a message.
function workflowBuildkit(text: string): string {
  const all = [...text.matchAll(/^\s*driver-opts:\s*image=(\S+)\s*$/gm)].map((m) => m[1]);
  return new Set(all).size === 1 ? all[0] : `expected one BuildKit image, found ${JSON.stringify([...new Set(all)])}`;
}

// Paths that change the built image: a pull request touching one runs the rehearsal and the measurement.
const BUILD_PATHS = ["apps/web-platform/infra/iron-proxy-build/**", "scripts/iron-proxy-build.sh", "scripts/lib/injector-image-cve.jq", "scripts/lib/injector-scan/**"];

// One job's steps against STEPS: count, order, and each reviewed field.
function stepProblems(wf: Workflow, text: string, j: JobName): string[] {
  const want = STEPS(workflowBuildkit(text))[j];
  const got = wf.jobs?.[j]?.steps ?? [];
  const problems: string[] = [];
  if (JSON.stringify(got.map(stepKey)) !== JSON.stringify(want.map((s) => s.key))) problems.push(`${j}: steps are ${JSON.stringify(got.map(stepKey))}`);
  want.forEach((w, i) => {
    // The nth step of a key is compared with the nth one wanted: publish-ghcr reads main twice.
    const nth = want.slice(0, i).filter((s) => s.key === w.key).length;
    const g = got.filter((s) => stepKey(s) === w.key)[nth] ?? got[i];
    const at = `${j}/${w.key}`;
    const same = (field: string, a: unknown, b: unknown) => {
      const sorted = (v: unknown) => JSON.stringify(v && typeof v === "object" && !Array.isArray(v) ? Object.entries(v).sort() : v ?? null);
      if (sorted(a) !== sorted(b)) problems.push(`${at}: ${field} is ${sorted(a)}`);
    };
    same("id", g?.id, w.id);
    same("if", g?.if, w.if);
    same("env", g?.env, w.env);
    same("with", g?.with, w.with);
    same("continue-on-error", g?.["continue-on-error"], undefined);
    if (w.run) same("run", runLines(g?.run), w.run);
  });
  return problems;
}

describe("Guard 2 — mirror workflow shape", () => {
  const text = read(WORKFLOW);
  const wf = parseYaml(text) as Workflow;
  const pin = parsePin(read(SIDECAR));

  it("triggers are exactly pull_request and workflow_dispatch; the mode defaults to read-only verify", () => {
    expect(Object.keys(wf.on).sort()).toEqual(["pull_request", "workflow_dispatch"]);
    // Rehearse is advisory (CTO ruling R-T11) and runs only on PRs touching these paths: a path
    // dropped here would silently stop the rehearsal on the PRs that most need it.
    expect((wf.on.pull_request as { paths?: string[] }).paths).toEqual([
      ".github/workflows/iron-proxy-image-mirror.yml",
      "scripts/iron-proxy-image-mirror.sh",
      "apps/web-platform/infra/iron-proxy-image.provenance.md",
      "apps/web-platform/infra/zot-image.provenance.md",
      "apps/web-platform/test/infra/iron-proxy-image-pin.test.ts",
      // The engine sends its GitHub read through this library (ADR-280): a library-only change can break rehearse.
      "scripts/lib/bearer-curl.sh",
      // Every mode verifies offline against this root; rehearse reads it on every PR.
      TRUSTED_ROOT,
      ...BUILD_PATHS,
    ]);
    const dispatch = wf.on.workflow_dispatch as { inputs?: Record<string, { default?: string; options?: string[]; type?: string; required?: boolean }> };
    expect(Object.keys(dispatch.inputs ?? {})).toEqual(["mode", "index_digest"]);
    expect(dispatch.inputs!.mode.default).toBe("verify");
    expect(dispatch.inputs!.mode.options).toEqual(["verify", "verify-candidate", "mirror"]);
    expect(dispatch.inputs!.index_digest).toMatchObject({ type: "string", required: false, default: "" });
    // The owner clicks on a run whose title says what it publishes.
    expect(wf["run-name"]).toBe("${{ github.event_name == 'workflow_dispatch' && format('iron-proxy image {0} {1}', inputs.mode, inputs.index_digest) || '' }}");
    expect(Object.keys(wf).sort(), "workflow keys").toEqual(["concurrency", "defaults", "env", "jobs", "name", "on", "permissions", "run-name"]);
  });

  it("carries no copy of the pin", () => {
    expect(text).not.toContain(pin.digest.slice("sha256:".length));
    expect(text).not.toContain("ironsh/");
    if (pin.candidate !== "none") expect(text).not.toContain(pin.candidate);
  });

  it("has exactly the six reviewed jobs, each with its exact gate, needs, permissions and environment", () => {
    expect(wf.permissions).toEqual({});
    // A default shell of `true {0}` would turn every run step into a no-op (test-design review, 2026-12-06;
    // the same spellings .github/scripts/test/test-infra-suite-registration-mutations.sh refuses).
    expect(wf.defaults, "workflow defaults").toEqual({ run: { shell: "bash" } });
    expect(Object.keys(wf.env ?? {}).sort(), "workflow env").toEqual(["CRANE_SHA256", "CRANE_VERSION", "GRYPE_SHA256", "GRYPE_VERSION"]);
    expect(wf.concurrency, "concurrency").toEqual({ group: "iron-proxy-image-mirror-${{ github.event_name }}-${{ github.ref }}-${{ inputs.mode }}", "cancel-in-progress": false });
    expect(Object.keys(wf.jobs).sort()).toEqual(Object.keys(JOBS).sort());
    for (const [j, want] of Object.entries(JOBS)) {
      const job = wf.jobs[j];
      expect((job.if ?? "").replace(/\s+/g, " ").trim(), `${j} if`).toBe(want.if);
      expect(job.needs, `${j} needs`).toEqual(want.needs);
      expect(job.permissions, `${j} permissions`).toEqual(want.permissions);
      expect(job.environment, `${j} environment`).toBe(want.environment);
      expect(job["continue-on-error"], `${j} continue-on-error`).toBeUndefined();
      expect(Object.keys(job).sort(), `${j} keys`).toEqual(JOB_KEYS[j as JobName]);
      for (const s of job.steps ?? []) {
        expect(s.shell ?? "bash", `${j}/${stepKey(s)} shell`).toBe("bash");
        // A step-level env (BASH_ENV, PATH) or working-directory changes what that step runs.
        expect(Object.keys(s).filter((k) => !STEP_KEYS.has(k)), `${j}/${stepKey(s)} keys`).toEqual([]);
      }
    }
  });

  it.each(Object.keys(JOBS) as JobName[])("%s runs exactly its reviewed steps, in order, each with its own body, condition, env and inputs", (j) => {
    expect(stepProblems(wf, text, j)).toEqual([]);
  });

  it.each([["rehearse", "recipe"], ["publish-ghcr", "recipe"], ["publish-ghcr", "buildx"]] as [JobName, string][])(
    "%s: another id on the step whose output later steps read (%s) is reported, because GitHub reads an unknown id as empty", (j, id) => {
      const bad = structuredClone(wf);
      const s = bad.jobs[j].steps!.find((x) => (x as { id?: string }).id === id) as { id?: string };
      s.id = `${id}_2`;
      expect(stepProblems(bad, text, j)).toEqual([expect.stringMatching(new RegExp(`: id is "${id}_2"$`))]);
    });
  it("the second read of main in publish-ghcr is compared on its own, not with the first", () => {
    const bad = structuredClone(wf);
    const s = bad.jobs["publish-ghcr"].steps!.filter((x) => x.name === checkCandidate.key)[1];
    s.env = {};
    expect(stepProblems(bad, text, "publish-ghcr")).toEqual([expect.stringMatching(/still names this candidate: env is /)]);
  });

  // The approval step's own body, on the answers GitHub gives. gh is a stub; jq is the real one.
  describe("the approval environment's live check", () => {
    const body = wf.jobs.approve.steps![0].run!;
    const env = (over: object = {}) => ({
      protection_rules: [{ type: "required_reviewers", reviewers: [{ type: "User", reviewer: { id: 1 } }] }, { type: "branch_policy" }],
      can_admins_bypass: false, ...over,
    });
    const main = { branch_policies: [{ name: "main", type: "branch" }] };
    const page = (name: string, type = "branch") => ({ branch_policies: [{ name, type }] });
    const run = (e: object, pages: object[]) =>
      spawnSync("bash", ["-c", `gh() { case "$*" in *deployment-branch-policies*) printf '%s' "$POLICIES" ;; *) printf '%s' "$ENVIRONMENT" ;; esac; }\n${body}\necho PASSED\n`],
        { encoding: "utf8", timeout: 15_000, env: gitCleanEnv({ GITHUB_REPOSITORY: "o/r", ENVIRONMENT: JSON.stringify(e), POLICIES: pages.map((p) => JSON.stringify(p)).join("") }) as unknown as NodeJS.ProcessEnv });
    it("passes on a reviewer, no admin bypass and main only", () => expect(run(env(), [main])).toMatchObject({ status: 0, stdout: expect.stringMatching(/PASSED\n$/) }));
    it.each([
      ["another branch on the first of two pages", env(), [page("evil/*"), main], /admits more than main/],
      ["another branch on the second page", env(), [main, page("release")], /admits more than main/],
      ["a tag named main", env(), [page("main", "tag")], /admits more than main/],
      ["no policy at all", env(), [{ branch_policies: [] }], /admits more than main/],
      ["an administrator may bypass", env({ can_admins_bypass: true }), [main], /can_admins_bypass is not false/],
      ["the bypass field is missing", env({ can_admins_bypass: undefined }), [main], /can_admins_bypass is not false.*did not return the field/],
      ["no reviewer is listed", env({ protection_rules: [{ type: "required_reviewers", reviewers: [] }, { type: "branch_policy" }] }), [main], /lists no reviewer/],
      ["no protection rules", env({ protection_rules: [] }), [main], /no required reviewers or no branch policy/],
    ] as [string, object, object[], RegExp][])("refuses: %s", (_label, e, pages, says) => {
      const r = run(e, pages);
      expect(r.status).toBe(1);
      expect(r.stdout).toMatch(says);
      expect(r.stdout).not.toContain("PASSED");
    });
  });

  it("every job installs crane with the one pinned body, and no other inline step writes $GITHUB_PATH or $GITHUB_ENV", () => {
    for (const j of ENGINE_JOBS) {
      const steps = wf.jobs[j].steps ?? [];
      const crane = steps.filter((s) => s.name === CRANE_STEP);
      expect(crane.length, `${j}: crane install steps`).toBe(1);
      expect(runLines(crane[0].run), `${j}: crane install body`).toEqual(CRANE_INSTALL);
      for (const s of steps.filter((x) => x.name !== CRANE_STEP)) {
        expect(`${s.run ?? ""} ${JSON.stringify(s.with ?? {})}`, `${j}/${stepKey(s)}`).not.toMatch(/GITHUB_PATH|GITHUB_ENV/);
      }
    }
  });

  it("each job runs the engine once, fail-closed, in its own mode, then its whole pinned completion step", () => {
    expect((wf.jobs.approve.steps ?? []).filter(isEngineStep), "approve writes and verifies nothing").toEqual([]);
    for (const j of ENGINE_JOBS) {
      const steps = wf.jobs[j].steps ?? [];
      const when = j === "rehearse" ? HAS_TAG : undefined;
      for (const s of steps) {
        if (s.uses) expect(s["continue-on-error"], `${j}/${s.name ?? s.uses}`).toBeUndefined();
      }
      const engine = steps.map((s, i) => [s, i] as const).filter(([s]) => isEngineStep(s));
      expect(engine.length, `${j}: engine steps`).toBe(1);
      const [step, at] = engine[0];
      const run = step.run ?? "";
      expect(step.uses, `${j}: engine runs inline`).toBeUndefined();
      expect(step["continue-on-error"], `${j}/${step.name}`).toBeUndefined();
      expect(step.if, `${j}/${step.name}`).toBe(when);
      expect(run.trimStart().startsWith("set -euo pipefail\n"), `${j}: pipefail first`).toBe(true);
      expect(run, `${j}: no escape hatch`).not.toMatch(/\|\||set\s+[+]e|exit\s+0|\\\s*\n/);
      const modes = [...run.matchAll(/--mode\s+(\S+)/g)].map((m) => m[1]);
      expect(modes, `${j}: --mode`).toEqual([modeArg(j)]);
      expect(runLines(run), `${j}: engine step body`).toEqual(ENGINE_STEP_BODY(j));
      expect(run, `${j}: the engine's output goes to the log the completion step reads`).toContain(`2>&1 | tee ${LOG}`);
      const done = steps[at + 1];
      expect(done?.name, `${j}: the completion step follows the engine`).toBe("Require the engine's completion line");
      expect(runLines(done?.run), `${j}: completion step body`).toEqual(doneBody(j));
      expect(done?.if, `${j}: completion step if`).toBe(when);
      expect(done?.["continue-on-error"], `${j}: completion step continue-on-error`).toBeUndefined();
    }
  });

  it("each job that signs or checks a signature installs the pinned cosign once, before the engine; publish-ghcr installs none; and reusable-release.yml pins the same installer and version", () => {
    for (const j of ENGINE_JOBS) {
      const steps = wf.jobs[j].steps ?? [];
      const installs = steps.map((s, i) => [s, i] as const).filter(([s]) => (s.uses ?? "").startsWith("sigstore/cosign-installer@"));
      expect(installs.length, `${j}: cosign installer steps`).toBe(j === "publish-ghcr" ? 0 : 1);
      if (installs.length === 0) continue;
      const [s, i] = installs[0];
      expect(s.uses, `${j}: installer SHA`).toBe(COSIGN_INSTALLER);
      expect(s.with?.["cosign-release"], `${j}: cosign version`).toBe(COSIGN_RELEASE);
      expect(s.if, `${j}: installer if`).toBeUndefined();
      expect(i, `${j}: installer before the engine`).toBeLessThan(steps.findIndex(isEngineStep));
    }
    const release = read(path.join(REPO_ROOT, ".github/workflows/reusable-release.yml"));
    const uses = [...release.matchAll(/^\s*uses:\s*(sigstore\/cosign-installer@[0-9a-f]{40})\b/gm)].map((m) => m[1]);
    const versions = [...release.matchAll(/^\s*cosign-release:\s*(v\d+\.\d+\.\d+)\s*$/gm)].map((m) => m[1]);
    expect(uses.length, "reusable-release.yml installs cosign").toBeGreaterThanOrEqual(1);
    expect(new Set(uses), "reusable-release.yml installer SHA").toEqual(new Set([COSIGN_INSTALLER]));
    expect(new Set(versions), "reusable-release.yml cosign version").toEqual(new Set([COSIGN_RELEASE]));
  });

  // The completion body run as bash against synthesized logs, so a check line dropped from both the
  // generator and the workflow still reds here.
  it.each(DONE_LINES)("%s: the completion step passes only on a log with its line, its count and one marker per target", (mode, job, done) => {
    const { mark, targets } = DONE_SPEC[job];
    const markers = targets.map(([pat]) => `${mark} target=${pat.replace(/\\/g, "")}x@sha256:00`);
    const runDone = (log: string[]) => {
      const dir = mkdtempSync(path.join(tmpdir(), "mirror-done-"));
      try {
        writeFileSync(path.join(dir, "engine.log"), log.join("\n") + "\n");
        return spawnSync("bash", ["-c", doneBody(job).join("\n")], {
          encoding: "utf8",
          timeout: 15_000,
          env: { PATH: process.env.PATH, RUNNER_TEMP: dir, GITHUB_STEP_SUMMARY: path.join(dir, "summary"), VERIFY_MODE: mode } as unknown as NodeJS.ProcessEnv,
        }).status;
      } finally {
        rmSync(dir, { recursive: true, force: true });
      }
    };
    expect(runDone([...markers, done]), "good log").toBe(0);
    expect(runDone(markers), "no completion line").toBe(1);
    expect(runDone([...markers, done.replace(/mode=\S+/, "mode=other")]), "another mode's completion line").toBe(1);
    expect(runDone([done]), "no marker").toBe(1);
    if (markers.length > 1) expect(runDone([markers[0], done]), "a target's marker missing").toBe(1);
    expect(runDone([...markers, markers[0], done]), "a duplicated marker").toBe(1);
    expect(runDone([...markers.slice(1), `${mark} target=elsewhere/x@sha256:00`, done]), "a marker on a target outside the pins").toBe(1);
    if (markers.length > 1) expect(runDone([markers[0], markers[0], done]), "both markers on one target").toBe(1);
  });

  it("only the zot jobs run a bridge, the read-only ones without the push login, and no job near a build or the signing token names Doppler", () => {
    const bridges = (j: string) => (wf.jobs[j].steps ?? []).filter((s) => (s.uses ?? "") === BRIDGE);
    expect(bridges("verify").length).toBe(1);
    expect(bridges("verify")[0].with?.["skip-docker-login"]).toBe("true");
    expect(bridges("mirror-zot").length).toBe(1);
    for (const j of ["rehearse", "approve", "publish-ghcr", "sign-ghcr"]) {
      expect(bridges(j), j).toEqual([]);
      expect(JSON.stringify(wf.jobs[j]), j).not.toMatch(/DOPPLER|doppler/);
    }
  });
});

// Names whose value decides what is signed, verified or copied, and the writes that could change them.
// A writer is any line that could assign the name: `NAME=`, `NAME+=`, `NAME[...]=`, `printf -v NAME`
// (the name quoted or not), `read ... NAME`, `for NAME in`, `mapfile`/`readarray ... NAME`, `declare`/
// `local`/`export`/`readonly`/`typeset ... NAME`, and `${NAME:=...}`. The declaration forms are judged
// with quoted strings and `${...}` expansions removed, so `local ref="${1:?}@${DIGEST}"` reads `DIGEST`
// and does not write it. Each name must have exactly one writer: its pin line. `unset`, namerefs and a
// name passed to a writer at runtime are refused outright (CLOSED_WRITE_FORMS below).
const unexpanded = (l: string): string => l.replace(/"(?:[^"\\]|\\.)*"|'[^']*'|\$\{[^}]*\}/g, " ");
function writersOf(engine: string, name: string): string[] {
  const n = name;
  const raw = [
    new RegExp(`(?:^|[\\s;&|({])${n}(?:\\[[^\\]]*\\])?\\+?=`),
    new RegExp(`\\bprintf\\b[^;|&]*\\s-v\\s*${n}\\b`),
    new RegExp(`\\bfor\\s+${n}\\b`),
    new RegExp(`\\$\\{${n}:?=`),
  ];
  const bare = [
    new RegExp(`\\bread\\b[^;|&]*(?:^|\\s)${n}(?![\\w])`),
    new RegExp(`\\b(?:mapfile|readarray)\\b[^;|&]*(?:^|\\s)${n}(?![\\w])`),
    new RegExp(`\\b(?:declare|typeset|local|export|readonly)\\b[^;|&]*(?:^|\\s)${n}(?![\\w])`),
  ];
  return shellCode(engine)
    .split("\n")
    .map((l) => stripComment(l).trim())
    .filter((l) => l && (raw.some((re) => re.test(l) || re.test(dequote(l))) ||
      bare.some((re) => re.test(unexpanded(l)) || re.test(dequote(l.replace(/\$\{[^}]*\}/g, " "))))));
}
// Write forms the engine never uses, refused anywhere in its code (quoted strings removed): they can
// change a pinned name without spelling it, or drop an array element.
const CLOSED_WRITE_FORMS = /\b(?:unset|declare|typeset|mapfile|readarray|eval)\b|\bprintf\s+-v\b|\blocal\s+(?:-\w+\s+)*-[A-Za-z]*n|\bread\s+(?:-\w+\s+)*-[A-Za-z]*a[A-Za-z]*\b/;
// `read` into a name chosen at runtime (`read -r "$1"`): `read` in command position (after an optional VAR=
// prefix), judged on the normalised view (comments dropped, fail messages blanked) so prose such as
// `fail verify "could not read ${x}"` is not a read.
const READ_RUNTIME_NAME = /(?:^|[;&|({`!]|\b(?:then|do|else|elif|while|until|if)\b)\s*(?:[A-Za-z_]\w*=\S*\s+)*(?:(?:command|builtin)\s+)?read\b[^;|&<]*\$/;
// The pin inputs, read once from the pin file.
const PIN_INPUT_LINES = [
  'PIN_DIGEST="$(pin_field digest)"',
  'PIN_TAG="$(pin_field mirror_tag)"',
  'CANDIDATE="$(pin_field candidate)"',
  'MIRROR_REPO="$(pin_field mirror_repo)"',
];
// The one block that turns a mode into an image: the only writer of DIGEST and MIRROR_TAG.
const SELECTION = [
  'case "${MODE}:${CANDIDATE}" in',
  'verify:*) DIGEST="$PIN_DIGEST" MIRROR_TAG="$PIN_TAG" ;;',
  // A rehearsal without a candidate checks what was built: another BuildKit writes other index bytes.
  'rehearse:none) DIGEST="$(layout_digest)" MIRROR_TAG="$PIN_TAG" || exit 1 ;;',
  "*:none) fail STAGE MSG ;;",
  '*) DIGEST="$(recipe_digest "$CANDIDATE")" MIRROR_TAG="$CANDIDATE" || exit 1 ;;',
  "esac",
];
const SELECTION_WRITERS = [SELECTION[1], SELECTION[2], SELECTION[4]];

describe("Guard 2 — the signing identity and every target are pinned in the engine, written once each (PR-3a0)", () => {
  const text = read(ENGINE);
  const lines = text.split("\n").map((l) => l.trim());

  it.each([...IDENTITY_PIN_LINES, ...TARGET_PIN_LINES, ...PIN_INPUT_LINES])("pin %s is one whole engine line and the only writer of its name", (want) => {
    const name = want.slice(0, want.indexOf("="));
    expect(lines.filter((l) => l === want).length, `${name} pinned line`).toBe(1);
    expect(writersOf(text, name), `${name} writers`).toEqual([want]);
  });

  it.each(["DIGEST", "MIRROR_TAG"])("%s is written only by the three arms of the selection block", (name) => {
    expect(writersOf(text, name)).toEqual(SELECTION_WRITERS);
  });

  it.each([
    ["printf -v", (n: string) => `printf -v ${n} '%s' x`],
    ["read", (n: string) => `read -r ${n} <<<"x"`],
    ["a for loop", (n: string) => `for ${n} in x; do :; done`],
    ["an append", (n: string) => `${n}+=x`],
    ["after a semicolon", (n: string) => `: ; ${n}="x"`],
    ["a default assignment", (n: string) => `: "\${${n}:=x}"`],
    ["declare", (n: string) => `declare -g ${n}=x`],
    ["an array element", (n: string) => `${n}[1]="x"`],
    ["printf -v with a double-quoted name", (n: string) => `printf -v "${n}" '%s' x`],
    ["printf -v with a single-quoted name", (n: string) => `printf -v '${n}' '%s' x`],
    ["local after an expansion", (n: string) => `local a="\${x}" ${n}=y`],
    ["read into a quoted name", (n: string) => `IFS= read -r "${n}" <<<"x"`],
    ["local of a quoted name", (n: string) => `local "${n}"`],
  ])("writersOf sees a write by %s", (_label, write) => {
    for (const name of ["COSIGN_IDENTITIES", "GHCR_REPO", "ZOT", "ROOT", "DIGEST", "MIRROR_REPO"]) {
      expect(writersOf(`${text}\n${write(name)}\n`, name).length, name).toBe(writersOf(text, name).length + 1);
    }
  });

  it("SIG_DIGEST, the source of the zot signature copy, has exactly one writer: the shape-checked read in assert_sig_tag_at_ghcr", () => {
    expect(writersOf(text, "SIG_DIGEST")).toEqual([`SIG_DIGEST="\${out##*$'\\n'}"`]);
  });

  it("the engine uses none of the closed write forms (unset, declare, typeset, namerefs, printf -v, read -a, mapfile, eval)", () => {
    const lines = shellCode(text).split("\n").map((l) => stripComment(l));
    expect(lines.filter((l) => CLOSED_WRITE_FORMS.test(unexpanded(l)))).toEqual([]);
    expect(normaliseEngine(text).filter((l) => READ_RUNTIME_NAME.test(l.trim()))).toEqual([]);
    for (const add of ["unset 'COSIGN_IDENTITIES[1]'", 'set_pin() { printf -v "$1" "%s" "$2"; }', "local -n p=GHCR_REPO", "local -rn p=GHCR_REPO", "declare -x COSIGN_REPOSITORY=x", "read -ra COSIGN_WF_REPOS <<<x"]) {
      expect(unexpanded(add), add).toMatch(CLOSED_WRITE_FORMS);
    }
    expect('set_pin() { read -r "$1" <<<"$2"; }').toMatch(READ_RUNTIME_NAME);
    expect("while IFS= read -r blob; do").not.toMatch(READ_RUNTIME_NAME);
    expect('IFS= read -r "${1:?}" <<<x').toMatch(READ_RUNTIME_NAME);
    expect('fail verify "could not read the index at ${repo}"').not.toMatch(READ_RUNTIME_NAME);
    for (const add of ['elif read -r "$1"; then :; fi', 'if ! read -r "$1"; then :; fi', 'command read -r "$1"', 'builtin read -r "$1"', 'x=`read -r "$1"`']) {
      expect(add, add).toMatch(READ_RUNTIME_NAME);
    }
  });

  it("the identities are this workflow on main under both orgs, in ci-deploy.sh's repository order, with no regexp flag anywhere", () => {
    for (const id of COSIGN_IDENTITIES) {
      expect(id).toMatch(/^https:\/\/github\.com\/(jikig-ai|soleur-ai)\/soleur\/\.github\/workflows\/[a-z0-9-]+-image-mirror\.yml@refs\/heads\/main$/);
    }
    const deploy = read(path.join(REPO_ROOT, "apps/web-platform/infra/ci-deploy.sh"));
    expect(deploy).toContain(`COSIGN_WORKFLOW_REPOSITORIES=(${COSIGN_WF_REPOS.map((r) => `"${r}"`).join(" ")})`);
    expect(read(path.join(REPO_ROOT, TRUSTED_ROOT)).length, "the trusted root the engine reads exists").toBeGreaterThan(100);
    expect(shellCode(text)).not.toMatch(/certificate-identity-regexp|certificate-oidc-issuer-regexp/);
  });

  it("the engine exports nothing and writes no COSIGN_*, SIGSTORE_* or TUF_* name beyond its pins (cosign reads them from its environment)", () => {
    // The normalised view: comments dropped and fail messages blanked, so prose naming "export" is not a write.
    const code = normaliseEngine(text).map((l) => l.trim()).filter(Boolean);
    expect(code.filter((l) => /\bexport\b/.test(l))).toEqual([]);
    const ENV_NAME = "(?:COSIGN|SIGSTORE|TUF)_[A-Z0-9_]*";
    expect(writersOf(text, ENV_NAME)).toEqual(IDENTITY_PIN_LINES.filter((l) => l.startsWith("COSIGN_")));
    for (const add of [': "${COSIGN_REPOSITORY:=ghcr.io/x}"', "SIGSTORE_ID_TOKEN=x", 'printf -v "TUF_ROOT" x']) {
      expect(writersOf(`${text}\n${add}\n`, ENV_NAME).length, add).toBe(IDENTITY_PIN_LINES.filter((l) => l.startsWith("COSIGN_")).length + 1);
    }
  });

  it("the tool presence checks and the integrity block run exactly once, after every function definition and before the dispatch", () => {
    const raw = shellCode(text).split("\n").map((l) => stripComment(l).trimEnd());
    const code = raw.map((l) => l.trim());
    const at = (l: string) => {
      const hits = code.flatMap((c, i) => (c === l ? [i] : []));
      expect(hits.length, l).toBe(1);
      return hits[0];
    };
    // The dispatch is the column-0 `case "$MODE" in` whose first arm is `rehearse)`; the print modes, the
    // visibility branch and the final count check spell the same words.
    const dispatch = raw.findIndex((l, i) => l === 'case "$MODE" in' && raw[i + 1] === "  rehearse)");
    expect(dispatch, "dispatch found").toBeGreaterThan(0);
    // Every definition spelling definitionCount knows: `NAME()`, `NAME ()`, `function NAME`.
    const lastDef = Math.max(...code.flatMap((c, i) => (/(?:^|[;&|{(]|\b(?:then|do|else|elif)\b)\s*(?:function\s+[A-Za-z_][\w-]*|[A-Za-z_][\w-]*\s*\(\s*\))/.test(c) ? [i] : [])));
    // No engine function may carry a tool's name, wherever it is defined (the runtime check runs once).
    for (const tool of ["cosign", "crane", "timeout", "jq", "sleep", "grep", "sed", "tee"]) {
      expect(definitionCount(shellCode(text), tool), `${tool} defined in the engine`).toBe(0);
      expect(definitionCount(shellCode(`${text}\nfunction ${tool} { :; }\n`), tool), `${tool} keyword form seen`).toBe(1);
      expect(definitionCount(shellCode(`${text}\n${tool} () { :; }\n`), tool), `${tool} spaced form seen`).toBe(1);
    }
    for (const l of PRESENCE_LINES) expect(at(l), l).toBeLessThan(dispatch);
    for (const l of INTEGRITY_LINES) {
      const i = at(l);
      expect(i, l).toBeGreaterThan(lastDef);
      expect(i, l).toBeLessThan(dispatch);
    }
  });
});

// Guard 2b's registry-write guard (#13327, CTO ruling R1). It guards against ACCIDENTAL DRIFT, not an
// adversary. The engine is read through one normalised view: line continuations removed as bash
// removes them, `#` comments dropped (a `#` after whitespace, outside quotes; stricter than bash, so it
// strips less and hides less; a trailing comment naming crane, copy, curl, `$(`, a backtick, eval or
// anything WRITERS refuses is kept and judged), and every `fail <stage> "<message>"` message blanked
// unless it holds a command substitution (`$((` arithmetic stays blankable). What is checked, in that view:
// - every `crane` substring is `command -v crane`, an allowed read/auth subcommand, the one `crane copy`
//   inside copy(), or the one `crane push` inside push(); crane or copy spelled through quotes or backslashes is refused;
// - copy() and retry() are each defined exactly once (definitionCount: `NAME()`, `NAME ()`, `function
//   NAME`), their bodies are pinned, copy() is called exactly by the three reviewed arm lines, and every
//   retry call has the pinned shape;
// - push(), the one write of locally built bytes, is defined once with a pinned body around the one `crane push`
//   and called by exactly two arm lines; assert_tag_free() is pinned whole, and every mode's arm is pinned
//   statement by statement, so the tag is read before the push (Guard B4);
// - cosign is named on exactly five lines (CTO F41 as amended by F45 and F47): the one `cosign sign` inside
//   sign(), the one `cosign verify` inside cosign_verify(), the `command -v cosign` presence check, and the
//   tool-integrity loop that names it as data and skips it for publish-ghcr. sign(), cosign_verify() and probe_signature() are each
//   defined once with pinned bodies or callers: sign is called by one bare statement in the sign-ghcr arm,
//   cosign_verify only from probe_signature, and probe_signature only from assert_signed,
//   assert_unsigned_refused and sign;
// - each WRITERS entry is refused on the raw line and on its quote- and backslash-stripped form: the
//   registry tools in REGISTRY_TOOLS as a whole word anywhere (whatever subcommand or global flag
//   follows), `--push`, `gh api`, eval and `sh -c`; a backtick substitution is refused on the raw line;
// - the engine's own curl calls are exactly the pinned curl and bc_curl lines (cosign and crane reach the
//   registries, Fulcio and Rekor through the pinned lines above).
// The library it sources is scanned for crane, REGISTRY_TOOLS, gh api and eval (raw and dequoted).
// Residuals (not caught): a name built at runtime from pieces (`a=cr; "$a"ane`, `"$tool" push`), ANSI-C
// or hex escapes (`$'\x63rane'`), dispatch through a runner not on the denylist (xargs, find -exec, env,
// exec, a here-doc fed to a shell), a registry-writing tool not in REGISTRY_TOOLS (kubectl, gcloud, aws
// ecr, az acr, ko, jib), a PATH change that points crane at another binary, string literals spanning a
// newline, a definition made by alias or by sourcing another file, anything inside an external binary.
// An author with write access can edit this guard: review is the control.
const CRANE_READ_SUBCOMMANDS = new Set(["auth", "digest", "manifest", "blob", "validate"]);
// The third carries the GHCR signature to zot (CTO F37: sign once, copy the signature). Both zot copies
// read GHCR by the digest just checked, never by a tag that could have moved since.
const COPY_CALLS = ['copy "$A" "$B"', 'copy "${GHCR_REPO}@${DIGEST}" "$ZOT_REF"', 'copy "${GHCR_REPO}@${SIG_DIGEST}" "$ZOT_SIG"'];
const PUSH_CALLS = ['push "$A"', 'push "$GHCR_REF"'];
const PUSH_BODY = [
  'local dst="$1"',
  'echo "IRON_PROXY_MIRROR_PUSH src=layout dst=${dst}"',
  'retry timeout -k 5 300 crane push --index "$LAYOUT" "$dst" </dev/null >/dev/null || fail STAGE MSG',
];
// A published tag never changes its bytes: only "absent" and "the same digest" let the push go on.
const TAG_FREE_BODY = [
  'local ref="$1" out rc=0 last',
  'out="$(retry timeout -k 5 60 crane digest "$ref" 2>&1 </dev/null)" || rc=$?',
  `last="\${out##*$'\\n'}"`,
  'if [[ "$rc" -ne 0 ]]; then',
  'case "$last" in',
  '*MANIFEST_UNKNOWN* | *NAME_UNKNOWN* | *"404 Not Found"*)',
  'echo "IRON_PROXY_MIRROR_TAG target=${ref} state=absent"',
  "return 0",
  ";;",
  "esac",
  "fail STAGE MSG",
  "fi",
  '[[ "$last" == "$DIGEST" ]] || fail STAGE MSG',
  'echo "IRON_PROXY_MIRROR_TAG target=${ref} state=same"',
];
// Each mode's statements, in order.
const VERIFY_ARM = [
  "ghcr_login",
  '[[ -n "${ZOT_PULL_USER:-}" && -n "${ZOT_PULL_TOKEN:-}" ]] || fail setup "ZOT_PULL_USER and ZOT_PULL_TOKEN are required"',
  `printf '%s' "$ZOT_PULL_TOKEN" | crane auth login "$ZOT" -u "$ZOT_PULL_USER" --password-stdin >/dev/null \\`,
  '|| fail setup "crane could not log in to zot through the bridge"',
  "assert_zot_reachable",
  "bad=0",
  '( assert_ghcr_private "$PACKAGE" ) || bad=1',
  'check_copy "$GHCR_REF" "$GHCR_REPO" || bad=1',
  'check_copy "$ZOT_REF" "$ZOT_REPO" || bad=1',
  '[[ "$bad" -eq 0 ]] || exit 1',
];
// The read-only modes' two checks of one copy.
const CHECK_COPY_BODY = [
  '( VERIFIED=0 SIGNED=0; verify_target "$1"; assert_signed "$2"; [[ "${VERIFIED} ${SIGNED}" == "1 1" ]] ) || return 1',
  "VERIFIED=$((VERIFIED + 1)) SIGNED=$((SIGNED + 1))",
];
const ARMS: Record<string, string[]> = {
  rehearse: [
    'A_REPO="${ZOT}/rehearse/a"',
    'B_REPO="${ZOT}/rehearse/b"',
    'A="${A_REPO}:${MIRROR_TAG}"',
    'B="${B_REPO}:${MIRROR_TAG}"',
    "assert_layout",
    'push "$A"',
    'verify_target "$A"',
    'assert_release_index "$A_REPO"',
    'assert_unsigned_refused "$A_REPO"',
    'copy "$A" "$B"',
    'verify_target "$B"',
    'assert_release_index "$B_REPO"',
    'assert_unsigned_refused "$B_REPO"',
  ],
  "publish-ghcr": [
    "assert_layout",
    "ghcr_login",
    'assert_ghcr_absent_or_private "$PACKAGE"',
    'assert_tag_free "$GHCR_REF"',
    'push "$GHCR_REF"',
    'assert_ghcr_private "$PACKAGE"',
    'verify_target "$GHCR_REF"',
  ],
  "sign-ghcr": [
    "ghcr_login",
    'assert_ghcr_private "$PACKAGE"',
    'verify_target "$GHCR_REF"',
    "sign",
    'assert_signed "$GHCR_REPO"',
    "assert_sig_tag_at_ghcr",
  ],
  "mirror-zot": [
    "ghcr_login",
    "assert_zot_reachable",
    'assert_ghcr_private "$PACKAGE"',
    'verify_target "$GHCR_REF"',
    'assert_signed "$GHCR_REPO"',
    "assert_sig_tag_at_ghcr",
    'assert_tag_free "$ZOT_REF"',
    'copy "${GHCR_REPO}@${SIG_DIGEST}" "$ZOT_SIG"',
    'copy "${GHCR_REPO}@${DIGEST}" "$ZOT_REF"',
    'verify_target "$ZOT_REF"',
    'assert_signed "$ZOT_REPO"',
  ],
  "verify | verify-candidate": VERIFY_ARM,
};
function armOf(text: string, head: string): string[] {
  const m = new RegExp(`\\n  ${reEscape(head)}\\)\\n([\\s\\S]*?)\\n    ;;`).exec(text);
  return m ? m[1].split("\n").map((l) => stripComment(l).trim()).filter(Boolean) : [];
}
// The one cosign write, inside sign(), whose whole body is pinned (it signs only while no identity pair
// verifies; CTO F45).
const SIGN_LINE = 'err="$(timeout -k 5 180 cosign sign --yes "${GHCR_REPO}@${DIGEST}" 2>&1 </dev/null)" || rc=$?';
const SIGN_BODY = [
  "local verdict rc=0 err last",
  'verdict="$(probe_signature "$GHCR_REPO")"',
  'case "$verdict" in',
  '"signed pair="*)',
  'echo "IRON_PROXY_MIRROR_SIGN target=${GHCR_REPO}@${DIGEST} skipped=already-signed ${verdict#signed }"',
  "return 0",
  ";;",
  "unsigned) ;;",
  '"refused reason=identity_mismatch "* | "refused reason=not_verified "*) fail STAGE MSG ;;',
  "*) fail STAGE MSG ;;",
  "esac",
  'echo "IRON_PROXY_MIRROR_SIGN target=${GHCR_REPO}@${DIGEST}"',
  SIGN_LINE,
  `printf '%s\\n' "$err" >&2`,
  `last="\${err##*$'\\n'}"`,
  '[[ "$rc" -eq 0 ]] || fail STAGE MSG',
];
// The one cosign read, inside cosign_verify(): identity pair <index> = $2, the digest ref = $1.
const COSIGN_VERIFY_BODY = [
  'timeout -k 5 120 cosign verify --offline --trusted-root="$TRUSTED_ROOT" --certificate-identity "${COSIGN_IDENTITIES[$2]:?}" ' +
    '--certificate-oidc-issuer "$COSIGN_ISSUER" --certificate-github-workflow-repository "${COSIGN_WF_REPOS[$2]:?}" ' +
    '--certificate-github-workflow-ref "$COSIGN_WF_REF" "${1:?}" </dev/null',
];
const COSIGN_PRESENCE_LINE = "command -v cosign >/dev/null || fail STAGE MSG";
// The tool-integrity loop names cosign and crane as data (CTO F47).
const TOOLS_LINE = "for tool in cosign crane timeout; do";
const TOOLS_SKIP_LINE = '[[ "${MODE}:${tool}" != "publish-ghcr:cosign" ]] || continue';
// cosign_verify is called by exactly this line, inside probe_signature().
const COSIGN_VERIFY_CALL = 'err="$(cosign_verify "$ref" "$i" 2>&1 >/dev/null)" || rc=$?';
// probe_signature is called by exactly these lines, one in each function.
const PROBE_CALLS: [string, string][] = [
  ["assert_signed() {", 'verdict="$(probe_signature "$repo")"'],
  ["assert_unsigned_refused() {", 'verdict="$(probe_signature "$repo")"'],
  ["sign() {", 'verdict="$(probe_signature "$GHCR_REPO")"'],
];
// The presence checks and the integrity block, as raw (comment-stripped) lines; Guard 2 pins their place.
const PRESENCE_LINES = [
  'command -v crane >/dev/null || fail setup "crane is not installed"',
  'command -v jq >/dev/null || fail setup "jq is not installed"',
  'command -v cosign >/dev/null || fail setup "cosign is not installed"',
  '[[ -r "$TRUSTED_ROOT" ]] || fail setup "the cosign trusted root is not readable: ${TRUSTED_ROOT}"',
];
const INTEGRITY_LINES = [
  `cosign_env="$(compgen -e | grep -E '^(COSIGN|SIGSTORE|TUF)_' || true)"`,
  `[[ -z "$cosign_env" ]] || fail setup "a COSIGN_*, SIGSTORE_* or TUF_* environment variable is set (\${cosign_env//$'\\n'/ }); cosign reads it to change where it signs, verifies or fetches its trust. Unset it in the calling step"`,
  TOOLS_LINE,
  TOOLS_SKIP_LINE,
  '[[ "$(type -t "$tool")" == "file" ]] || fail setup "${tool} must resolve to a binary on PATH, not a function, alias or builtin"',
];
// Measured on the engine: 12 crane calls, `command -v crane` and the tool-integrity loop. A normalised
// view that loses them (an empty or truncated view) reads below this floor instead of passing with
// nothing to judge.
const CRANE_TOKEN_FLOOR = 14;
const COPY_BODY = [
  'local src="$1" dst="$2"',
  'echo "IRON_PROXY_MIRROR_COPY src=${src} dst=${dst}"',
  'retry timeout -k 5 180 crane copy "$src" "$dst" </dev/null || fail STAGE MSG',
];
const RETRY_BODY = [
  "local n=0 rc=0",
  'until "$@"; do',
  "rc=$?; n=$((n + 1))",
  '[[ $n -ge 3 ]] && return "$rc"',
  'echo "IRON_PROXY_MIRROR_RETRY attempt=${n} rc=${rc} cmd=${5:-$1}:${6:-}" >&2',
  "sleep $((n * 5))",
  "done",
];
const CURL_LINES = new Set([
  `code="$(curl --disable --noproxy '*' -m 15 -s -o /dev/null -w '%{http_code}' "http://\${ZOT}/v2/")" || code="000"`,
  // Not a curl call: `\bcurl\b` matches inside the library's file name, bearer-curl.sh.
  'source "$ROOT/scripts/lib/bearer-curl.sh" || fail STAGE MSG',
]);
const BC_CURL_LINE =
  `out="$(bc_curl iron-proxy-image-mirror 'Authorization:Bearer :GITHUB_TOKEN' -- --proto '=https' -m 30 -sS -w '\\n%{http_code}' ` +
  `-H 'Accept: application/vnd.github+json' "https://api.github.com/orgs/\${org}/packages/container/\${package}")" || fail STAGE MSG`;
const RISKY_TAIL = /crane|\bcopy\b|\bcurl\b|\$\(|`|\beval\b/;
// Registry tools the engine and the library must not run, refused as a whole word anywhere, so a global
// flag before the subcommand (`docker --context x push`) or any subcommand (`cosign attach`) is refused
// too; cosign's five pinned lines above are the only exceptions. A neighbouring `.`, `-`, `$` or word character, or a following `=` or `\`, makes it a different
// word: `docker.io`, the engine's `^docker\.io/` pattern, `vnd.docker.`, `skip-docker-login` and `$ctr`
// stay green. A leading `/` or `\` does not (`/usr/bin/docker`, `\docker`).
const REGISTRY_TOOLS = /(?<![\w.$-])(?:oras|skopeo|gcrane|regctl|docker|podman|buildah|nerdctl|ctr|cosign|helm)(?![\w.=\\-])/;
// Judged on the raw line and on its quote- and backslash-stripped form (`"docker" push`, `g"h" api`).
const WRITERS: [RegExp, string][] = [
  [REGISTRY_TOOLS, "another registry-writing tool"],
  [/--push\b/, "another registry-writing tool"],
  [/\bgh\s+api\b/, "gh api"],
  [/\beval\b/, "eval"],
  [/\b(?:ba|da|z)?sh\s+-c\b/, "a shell -c dispatch"],
];
// Raw line only: stripping backslashes would turn the engine's escaped `\`` in a sed pattern into one.
const BACKTICK = /(^|[^\\])`/;
const dequote = (s: string): string => s.replace(/[\\"']/g, "");
const writerHits = (s: string): string[] => WRITERS.filter(([re]) => re.test(s) || re.test(dequote(s))).map(([, what]) => what);

// Shell text for counting definitions: continuations joined and whole-line comments dropped. Trailing
// text after a `#` is KEPT, so a quoted `#` inside `$(` cannot hide a definition (a trailing comment
// that names one reds, which fails closed).
const shellCode = (text: string): string =>
  text.replace(/\\\n/g, "").split("\n").filter((l) => !/^\s*#/.test(l)).join("\n");
// How many times shell text defines function NAME: `NAME()`, `NAME ()`, `function NAME` and `function
// NAME()`, at line start or after ; & | { ( or then/do/else/elif. Counted on the raw and the dequoted
// text, taking the larger, so a quoted name is counted too.
function definitionCount(code: string, name: string): number {
  const re = new RegExp(`(?:^|[;&|{(]|\\b(?:then|do|else|elif)\\b)\\s*(?:function\\s+${name}(?![\\w-])|${name}\\s*\\(\\s*\\))`, "gm");
  return Math.max((code.match(re) ?? []).length, (dequote(code).match(re) ?? []).length);
}

// Index of the comment-starting `#` (after whitespace or at column 0, outside quotes), or -1.
function commentAt(line: string): number {
  let q: "" | "'" | '"' = "";
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (q === '"' && c === "\\") { i++; continue; }
    if (q) { if (c === q) q = ""; continue; }
    if (c === "\\") { i++; continue; }
    if (c === "'" || c === '"') { q = c; continue; }
    if (c === "#" && (i === 0 || /\s/.test(line[i - 1]))) return i;
  }
  return -1;
}
const stripComment = (line: string): string => { const at = commentAt(line); return at < 0 ? line : line.slice(0, at); };

function normaliseEngine(text: string): string[] {
  return text
    .replace(/\\\n/g, "")
    .split("\n")
    .flatMap((l) => {
      if (/^\s*#/.test(l)) return [""];
      const at = commentAt(l);
      const tail = at < 0 ? "" : l.slice(at);
      return [at < 0 || RISKY_TAIL.test(tail) || writerHits(tail).length > 0 ? l : l.slice(0, at)];
    })
    .map((l) =>
      l.replace(/\bfail\s+[\w-]+\s+"(?:[^"\\]|\\.)*"/g, (m) => (/\$\((?!\()|(^|[^\\])`/.test(m) ? m : "fail STAGE MSG")),
    );
}

const collapse = (l: string) => l.trim().replace(/\s+/g, " ");

function bodyOf(lines: string[], head: string): { start: number; end: number; body: string[] } {
  const start = lines.findIndex((l) => l === head);
  const end = start < 0 ? -1 : lines.findIndex((l, i) => i > start && l === "}");
  const body = start < 0 || end < 0 ? [] : lines.slice(start + 1, end).map(collapse).filter(Boolean);
  return { start, end, body };
}

function engineProblems(text: string): string[] {
  const lines = normaliseEngine(text);
  const problems: string[] = [];
  // bodyOf pins the FIRST definition; bash runs the LAST, so a second one must red.
  const code = shellCode(text);
  for (const f of ["copy", "retry", "sign", "cosign_verify", "probe_signature", "is_unsigned_answer", "assert_signed", "assert_unsigned_refused", "assert_sig_tag_at_ghcr", "push", "assert_tag_free", "assert_layout", "layout_digest", "check_copy", "recipe_digest", "pin_field", "verify_target"]) {
    const n = definitionCount(code, f);
    if (n !== 1) problems.push(`${f}() defined ${n} times (want exactly 1)`);
  }
  const cp = bodyOf(lines, "copy() {");
  const rt = bodyOf(lines, "retry() {");
  const sg = bodyOf(lines, "sign() {");
  const cv = bodyOf(lines, "cosign_verify() {");
  const pr = bodyOf(lines, "probe_signature() {");
  const within = (b: { start: number; end: number }, i: number) => b.start >= 0 && b.end >= 0 && i > b.start && i < b.end;
  if (sg.start < 0 || sg.end < 0) problems.push("sign() body not found");
  else if (JSON.stringify(sg.body) !== JSON.stringify(SIGN_BODY)) problems.push(`sign() body changed: ${JSON.stringify(sg.body)}`);
  if (cv.start < 0 || cv.end < 0) problems.push("cosign_verify() body not found");
  else if (JSON.stringify(cv.body) !== JSON.stringify(COSIGN_VERIFY_BODY)) problems.push(`cosign_verify() body changed: ${JSON.stringify(cv.body)}`);
  const ps = bodyOf(lines, "push() {");
  const tf = bodyOf(lines, "assert_tag_free() {");
  if (JSON.stringify(ps.body) !== JSON.stringify(PUSH_BODY)) problems.push(`push() body changed: ${JSON.stringify(ps.body)}`);
  if (JSON.stringify(tf.body) !== JSON.stringify(TAG_FREE_BODY)) problems.push(`assert_tag_free() body changed: ${JSON.stringify(tf.body)}`);
  const cc = bodyOf(lines, "check_copy() {");
  if (JSON.stringify(cc.body) !== JSON.stringify(CHECK_COPY_BODY)) problems.push(`check_copy() body changed: ${JSON.stringify(cc.body)}`);
  for (const [mode, want] of Object.entries(ARMS)) {
    const got = armOf(text, mode);
    if (JSON.stringify(got) !== JSON.stringify(want)) problems.push(`the ${mode} arm is not its reviewed statements: ${JSON.stringify(got)}`);
  }
  // The lines on which cosign may be named; judged with that one word removed.
  const cosignAllowed = (l: string, i: number): boolean =>
    (within(sg, i) && collapse(l) === SIGN_LINE) ||
    (within(cv, i) && collapse(l) === COSIGN_VERIFY_BODY[0]) ||
    collapse(l) === COSIGN_PRESENCE_LINE ||
    collapse(l) === TOOLS_LINE ||
    collapse(l) === TOOLS_SKIP_LINE;
  // sign is called by one bare statement, in the sign-ghcr arm.
  const mirrorArm = { start: lines.findIndex((l) => l === "  sign-ghcr)"), end: -1 };
  mirrorArm.end = mirrorArm.start < 0 ? -1 : lines.findIndex((l, i) => i > mirrorArm.start && l.trim() === ";;");
  const signCalls = lines.flatMap((l, i) => (!within(sg, i) && i !== sg.start && /(?<![\w.$-])sign(?![\w.=\\-])/.test(l) ? [[collapse(l), i] as const] : []));
  if (signCalls.length !== 1 || signCalls[0][0] !== "sign" || !within(mirrorArm, signCalls[0][1])) {
    problems.push(`sign calls ${JSON.stringify(signCalls.map(([l]) => l))} are not exactly one bare sign statement in the sign-ghcr arm`);
  }
  // cosign_verify is called only from probe_signature, by the one pinned line.
  const verifyCalls = lines.flatMap((l, i) => (!within(cv, i) && i !== cv.start && /\bcosign_verify\b/.test(l) ? [[collapse(l), i] as const] : []));
  if (verifyCalls.length !== 1 || verifyCalls[0][0] !== COSIGN_VERIFY_CALL || !within(pr, verifyCalls[0][1])) {
    problems.push(`cosign_verify calls ${JSON.stringify(verifyCalls.map(([l]) => l))} are not exactly the one pinned call in probe_signature`);
  }
  // probe_signature is called by exactly the three pinned lines, one in each pinned function.
  const probeCalls = lines.flatMap((l, i) => (!within(pr, i) && i !== pr.start && /\bprobe_signature\b/.test(l) ? [[collapse(l), i] as const] : []));
  const probeOk =
    probeCalls.length === PROBE_CALLS.length &&
    PROBE_CALLS.every(([head, call]) => {
      const b = bodyOf(lines, head);
      return probeCalls.filter(([l, i]) => l === call && within(b, i)).length === 1;
    });
  if (!probeOk) problems.push(`probe_signature calls ${JSON.stringify(probeCalls.map(([l]) => l))} are not exactly the three pinned callers`);
  if (cp.start < 0 || cp.end < 0) problems.push("copy() body not found");
  else if (JSON.stringify(cp.body) !== JSON.stringify(COPY_BODY)) problems.push(`copy() body changed: ${JSON.stringify(cp.body)}`);
  if (rt.start < 0 || rt.end < 0) problems.push("retry() body not found");
  else if (JSON.stringify(rt.body) !== JSON.stringify(RETRY_BODY)) problems.push(`retry() body changed: ${JSON.stringify(rt.body)}`);
  const inCopy = (i: number) => cp.start >= 0 && cp.end >= 0 && i > cp.start && i < cp.end;
  let tokens = 0;
  let craneCopies = 0;
  let cranePushes = 0;
  let bcCurl = 0;
  lines.forEach((l, i) => {
    const at = `line ${i + 1}`;
    for (const m of l.matchAll(/crane/g)) {
      tokens++;
      if (/\bcommand\s+-v\s+$/.test(l.slice(0, m.index))) continue;
      if (collapse(l) === TOOLS_LINE) continue;
      const sub = /^\s+(\S+)/.exec(l.slice(m.index! + 5))?.[1] ?? "";
      if (sub === "copy" && inCopy(i)) craneCopies++;
      else if (sub === "push" && within(ps, i)) cranePushes++;
      else if (!CRANE_READ_SUBCOMMANDS.has(sub)) problems.push(`${at}: crane ${sub || "<none>"} is not an allowed subcommand here`);
    }
    const d = dequote(l);
    for (const re of [/crane/g, /\bcopy\b/g]) {
      if ((d.match(re) ?? []).length > (l.match(re) ?? []).length) problems.push(`${at}: crane or copy spelled through quotes or escapes`);
    }
    for (const what of writerHits(cosignAllowed(l, i) ? l.replace(/\bcosign\b/, "") : l)) problems.push(`${at}: ${what}`);
    if (BACKTICK.test(l)) problems.push(`${at}: a backtick command substitution`);
    if (/\bretry\b/.test(l) && l !== "retry() {" && !/\bretry\s+timeout -k 5 \d+ crane\s/.test(l)) problems.push(`${at}: retry call shape`);
    if (/\bcurl\b/.test(l) && !CURL_LINES.has(collapse(l))) problems.push(`${at}: a curl call that is not the pinned zot reachability read`);
    if (/\bbc_curl\b/.test(l)) {
      bcCurl++;
      if (collapse(l) !== BC_CURL_LINE) problems.push(`${at}: the bc_curl call is not the pinned visibility read`);
    }
  });
  if (tokens < CRANE_TOKEN_FLOOR) {
    problems.push(`only ${tokens} crane tokens seen (floor ${CRANE_TOKEN_FLOOR}; it is the measured count, so lower it in the same diff if a crane read was removed on purpose)`);
  }
  if (craneCopies !== 1) problems.push(`${craneCopies} crane copy calls inside copy() (want 1)`);
  if (cranePushes !== 1) problems.push(`${cranePushes} crane push calls inside push() (want 1)`);
  if (bcCurl !== 1) problems.push(`${bcCurl} bc_curl lines (want exactly 1)`);
  const calls = lines
    .flatMap((l, i) => (i >= cp.start && i <= cp.end && cp.start >= 0 ? [] : /\bcopy\b/.test(l) ? [l.trim()] : []))
    .sort();
  if (JSON.stringify(calls) !== JSON.stringify([...COPY_CALLS].sort())) {
    problems.push(`copy calls ${JSON.stringify(calls)} are not exactly the three reviewed arm lines`);
  }
  // `push` as a word of its own, outside push(); phase=before-push and crane push are other words.
  const pushes = lines
    .flatMap((l, i) => (i >= ps.start && i <= ps.end && ps.start >= 0 ? [] : /(?<![\w.$-])push(?![\w.=\\-])/.test(l) ? [l.trim()] : []))
    .sort();
  if (JSON.stringify(pushes) !== JSON.stringify([...PUSH_CALLS].sort())) problems.push(`push calls ${JSON.stringify(pushes)} are not exactly the two reviewed arm lines`);
  return problems;
}

function insertAfter(text: string, anchor: RegExp, add: string): string {
  const m = anchor.exec(text);
  if (!m) throw new Error(`mutant anchor ${anchor} not found in the engine`);
  const at = m.index + m[0].length;
  return `${text.slice(0, at)}\n${add}${text.slice(at)}`;
}

describe("Guard 2b self-test — the registry-write guard reds on each reviewed mutant, for its reason", () => {
  const text = read(ENGINE);
  const VT = /^verify_target\(\) \{$/m;
  const LOGIN = /^ghcr_login\(\) \{$/m;
  const ARM_A_TO_B = '    copy "$A" "$B"\n';
  const BC_URL = '"https://api.github.com/orgs/${org}/packages/container/${package}")" \\';
  const NOT_ALLOWED = /is not an allowed subcommand here/;
  const QUOTED = /spelled through quotes or escapes/;
  const ARM_SET = /are not exactly the three reviewed arm lines/;
  const BC = /the bc_curl call is not the pinned visibility read/;
  const SIGN = /^sign\(\) \{$/m;
  const SIGN_CALLS = /are not exactly one bare sign statement in the sign-ghcr arm/;
  const VERIFY_CALLS = /are not exactly the one pinned call in probe_signature/;
  const PROBE_CALLERS = /are not exactly the three pinned callers/;
  const mutants: [string, () => string, RegExp][] = [
    ["1 a non-allowed subcommand", () => insertAfter(text, VT, "  crane index append a b"), /crane index is not an allowed/],
    ["2 a flag before the subcommand", () => insertAfter(text, LOGIN, "  crane --insecure copy a b"), /crane --insecure is not an allowed/],
    ["3 a continuation-split call", () => insertAfter(text, VT, "  retry timeout -k 5 60 crane \\\n    mutate x"), /crane mutate is not an allowed/],
    ["4 a quoted # hiding a call", () => `${text}\necho "#"; crane push x y\n`, /crane push is not an allowed/],
    ["4b a spaced quoted # inside $( hiding a call", () => insertAfter(text, VT, '  out="$(echo " #"; crane push x y)"'), /crane push is not an allowed/],
    ["5 a path-invoked crane", () => insertAfter(text, VT, "  /usr/local/bin/crane tag x y"), /crane tag is not an allowed/],
    ["6a skopeo", () => insertAfter(text, VT, "  skopeo copy a b"), /another registry-writing tool/],
    ["6b oras", () => insertAfter(text, VT, "  oras push x"), /another registry-writing tool/],
    ["6c docker push", () => insertAfter(text, VT, "  docker push x"), /another registry-writing tool/],
    ["6d docker manifest push", () => insertAfter(text, VT, "  docker manifest push x"), /another registry-writing tool/],
    ["6e docker buildx imagetools create", () => insertAfter(text, VT, "  docker buildx imagetools create -t x y"), /another registry-writing tool/],
    ["6f docker image push", () => insertAfter(text, VT, "  docker image push x"), /another registry-writing tool/],
    ["6g nerdctl push", () => insertAfter(text, VT, "  nerdctl push x"), /another registry-writing tool/],
    ["6h gh api -X DELETE", () => insertAfter(text, VT, "  gh api -X DELETE /orgs/x/packages/container/y"), /gh api/],
    ["6i a global flag before docker's subcommand", () => insertAfter(text, VT, "  docker --context ci push x"), /another registry-writing tool/],
    ["6j a quoted docker", () => insertAfter(text, VT, '  "docker" push x'), /another registry-writing tool/],
    ["6k cosign sign", () => insertAfter(text, VT, "  cosign sign x"), /another registry-writing tool/],
    ["6l a quote-split gh api", () => insertAfter(text, VT, '  g"h" api -X DELETE /orgs/x/packages/container/y'), /gh api/],
    ["4c a spaced quoted # inside $( hiding another writer", () => insertAfter(text, VT, '  out="$(echo " #"; oras push x)"'), /another registry-writing tool/],
    ["7 a bad call after a compliant one", () => insertAfter(text, VT, '  crane digest "$1"\n  crane edit manifest y'), /crane edit is not an allowed/],
    ["8a a double-quoted name", () => insertAfter(text, VT, '  "crane" push x y'), NOT_ALLOWED],
    ["8b a single-quoted name", () => insertAfter(text, VT, "  'crane' tag x y"), NOT_ALLOWED],
    ["8c a backslash-prefixed name", () => insertAfter(text, VT, "  \\crane delete x"), /crane delete is not an allowed/],
    ["8d a backslash inside the name", () => insertAfter(text, VT, "  cr\\ane delete x"), QUOTED],
    ["8e an empty-quote split name", () => insertAfter(text, VT, '  cr""ane delete x'), QUOTED],
    ["8f a defaulted variable", () => insertAfter(text, VT, '  "${CRANE_BIN:-crane}" push x y'), NOT_ALLOWED],
    ["8g a variable holding the name", () => insertAfter(text, VT, "  c=crane; $c push x y"), NOT_ALLOWED],
    ["8h a backtick substitution", () => insertAfter(text, VT, "  x=`crane delete x`"), /a backtick command substitution/],
    ["8i eval", () => insertAfter(text, VT, '  eval "crane delete x"'), /eval/],
    ["8j a continuation inside the name", () => insertAfter(text, VT, "  cra\\\nne delete x"), /crane delete is not an allowed/],
    ["8k sh -c", () => insertAfter(text, VT, '  sh -c "crane push x y"'), /a shell -c dispatch/],
    ["8l a substitution inside a fail message", () => insertAfter(text, VT, '  : fail x "$(crane delete "$ref")"'), /crane delete is not an allowed/],
    ["9 retry() rewritten to turn a read into a delete", () => text.replace('  until "$@"; do', '  until "${@/#digest/delete}"; do'), /retry\(\) body changed/],
    ["9b a retry call of another shape", () => insertAfter(text, VT, '  retry rm -rf "$1"'), /retry call shape/],
    ["9c a second retry() definition turning a read into a delete", () => text.replace(/^ghcr_visibility\(\) \{$/m, 'retry() {\n  "${@/#digest/delete}"\n}\nghcr_visibility() {'), /retry\(\) defined 2 times/],
    ["10c a second copy() definition in the keyword form", () => text.replace(/^ghcr_visibility\(\) \{$/m, "function copy { :; }\nghcr_visibility() {"), /copy\(\) defined 2 times/],
    ["10a a recursive copy inside copy()", () => text.replace('  echo "IRON_PROXY_MIRROR_COPY', '  copy "$dst" "127.0.0.1:5000/x:y"\n  echo "IRON_PROXY_MIRROR_COPY'), /copy\(\) body changed/],
    ["10b a quote-split copy call", () => insertAfter(text, VT, '  "co"py "$GHCR_REF" x'), QUOTED],
    ["copy 1 an unquoted copy call", () => insertAfter(text, VT, "  copy $GHCR_REF $ZOT_REF"), ARM_SET],
    ["copy 2 a looped copy call", () => insertAfter(text, VT, '  for r in a b; do copy "$r" x; done'), ARM_SET],
    ["copy 3 a deleted arm call", () => text.replace(ARM_A_TO_B, ""), ARM_SET],
    ["copy 4 a duplicated arm call", () => text.replace(ARM_A_TO_B, ARM_A_TO_B + ARM_A_TO_B), ARM_SET],
    ["copy 5 copy() bounds missing", () => text.replace(/^copy\(\) \{$/m, "copy () {"), /copy\(\) body not found/],
    ["copy 2+3 net count two", () => insertAfter(text.replace(ARM_A_TO_B, ""), VT, '  for r in a b; do copy "$r" x; done'), ARM_SET],
    ["11a bc_curl with -X DELETE", () => text.replace("--proto '=https' -m 30", "-X DELETE --proto '=https' -m 30"), BC],
    ["11b bc_curl with a second URL", () => text.replace(BC_URL, `https://x.example/y ${BC_URL}`), BC],
    ["11c bc_curl with a longer timeout", () => text.replace("--proto '=https' -m 30", "--proto '=https' -m 60"), BC],
    ["11d a second bc_curl", () => insertAfter(text, VT, "  bc_curl iron-proxy-image-mirror 'Authorization:Bearer :GITHUB_TOKEN' -- https://x.example"), /2 bc_curl lines/],
    ["12a a second plain curl", () => insertAfter(text, VT, '  curl -s "http://${ZOT}/v2/"'), /not the pinned zot reachability read/],
    ["12b curl -X PUT", () => insertAfter(text, VT, '  curl -X PUT "http://${ZOT}/v2/x/manifests/y"'), /not the pinned zot reachability read/],
    // The one push of built bytes, and the read that guards its tag (Guard B4 rows 1 to 4).
    ["14a the read of the existing tag removed", () => text.replace('    assert_tag_free "$GHCR_REF"\n', ""), /the publish-ghcr arm is not its reviewed statements/],
    ["14b an unreadable answer treated as absent", () => text.replace('*MANIFEST_UNKNOWN* | *NAME_UNKNOWN* | *"404 Not Found"*)\n        echo "IRON_PROXY_MIRROR_TAG', '*)\n        echo "IRON_PROXY_MIRROR_TAG'), /assert_tag_free\(\) body changed/],
    ["14c the read moved after the push", () => text.replace('    assert_tag_free "$GHCR_REF"\n    push "$GHCR_REF"\n', '    push "$GHCR_REF"\n    assert_tag_free "$GHCR_REF"\n'), /the publish-ghcr arm is not its reviewed statements/],
    ["14j the read of the tag at zot removed", () => text.replace('    assert_tag_free "$ZOT_REF"\n', ""), /the mirror-zot arm is not its reviewed statements/],
    ["14d a second push after the guarded one", () => text.replace('    push "$GHCR_REF"\n', '    push "$GHCR_REF"\n    push "${GHCR_REPO}:latest"\n'), /push calls .* are not exactly the two reviewed arm lines/],
    ["14e a push from another function", () => insertAfter(text, VT, '  push "$GHCR_REF"'), /push calls .* are not exactly the two reviewed arm lines/],
    ["14f crane push outside push()", () => insertAfter(text, VT, '  crane push --index "$LAYOUT" "$1"'), /crane push is not an allowed/],
    ["14g push() publishing another layout", () => text.replace('crane push --index "$LAYOUT"', 'crane push --index "$2"'), /push\(\) body changed/],
    ["14h a second push() definition", () => `${text}\nfunction push { :; }\n`, /push\(\) defined 2 times/],
    ["14i the layout check dropped from publish", () => text.replace("    assert_layout\n    ghcr_login\n", "    ghcr_login\n"), /the publish-ghcr arm is not its reviewed statements/],
    ["14j the layout check dropped from the rehearsal", () => text.replace('    assert_layout\n    push "$A"\n', '    push "$A"\n'), /the rehearse arm is not its reviewed statements/],
    // The pinned cosign lines (CTO F41 as amended by F45/F47) and nothing wider.
    ["13a a second cosign sign line inside sign()", () => insertAfter(text, SIGN, '  timeout -k 5 180 cosign sign --yes "${ZOT_REPO}@${DIGEST}" </dev/null || fail sign "x"'), /sign\(\) body changed/],
    ["13b cosign sign outside sign()", () => insertAfter(text, VT, '  cosign sign --yes "${ZOT_REPO}@${DIGEST}"'), /another registry-writing tool/],
    ["13c cosign verify outside cosign_verify()", () => insertAfter(text, VT, '  cosign verify "$1" >/dev/null'), /another registry-writing tool/],
    ["13d a cosign verify flag that differs from the pin", () => text.replace('--certificate-oidc-issuer "$COSIGN_ISSUER"', '--certificate-oidc-issuer-regexp ".*"'), /cosign_verify\(\) body changed/],
    ["13e cosign copy", () => insertAfter(text, VT, '  cosign copy "$1" "$2"'), /another registry-writing tool/],
    ["13f cosign attach", () => insertAfter(text, VT, '  cosign attach signature "$1"'), /another registry-writing tool/],
    ["13g the pinned sign line moved out of sign()", () => insertAfter(text, VT, '  err="$(timeout -k 5 180 cosign sign --yes "${GHCR_REPO}@${DIGEST}" 2>&1 </dev/null)" || rc=$?'), /another registry-writing tool/],
    ["13h sign called from the verify arm", () => text.replace("\n    bad=0\n", "\n    sign\n    bad=0\n"), SIGN_CALLS],
    ["15a the read-only modes stop caring about a bad zot copy", () => text.replace('check_copy "$ZOT_REF" "$ZOT_REPO" || bad=1', 'check_copy "$ZOT_REF" "$ZOT_REPO" || true'), /the verify \| verify-candidate arm is not its reviewed statements/],
    ["15b check_copy() without the signature", () => text.replace('verify_target "$1"; assert_signed "$2"; ', 'verify_target "$1"; '), /check_copy\(\) body changed/],
    ["13i sign called from the rehearse arm", () => text.replace('    assert_unsigned_refused "$B_REPO"\n', '    assert_unsigned_refused "$B_REPO"\n    sign\n'), SIGN_CALLS],
    ["13i2 sign called from the mirror-zot arm", () => text.replace('    copy "${GHCR_REPO}@${SIG_DIGEST}" "$ZOT_SIG"\n', '    sign\n    copy "${GHCR_REPO}@${SIG_DIGEST}" "$ZOT_SIG"\n'), SIGN_CALLS],
    ["copy 6 the zot image copy reading GHCR by tag", () => text.replace('copy "${GHCR_REPO}@${DIGEST}" "$ZOT_REF"', 'copy "$GHCR_REF" "$ZOT_REF"'), ARM_SET],
    ["13j a second sign() definition", () => `${text}\nfunction sign { :; }\n`, /sign\(\) defined 2 times/],
    ["13k cosign_verify called from another function", () => insertAfter(text, VT, '  err="$(cosign_verify "$ref" "$i" 2>&1 >/dev/null)" || rc=$?'), VERIFY_CALLS],
    ["13l cosign_verify called with a tag, not the digest", () => text.replace('err="$(cosign_verify "$ref" "$i"', 'err="$(cosign_verify "${1:?}:${MIRROR_TAG}" "$i"'), VERIFY_CALLS],
    ["13m a quoted cosign", () => insertAfter(text, VT, '  "cosign" sign x'), /another registry-writing tool/],
    ["13n probe_signature called from another function", () => insertAfter(text, VT, '  verdict="$(probe_signature "$ZOT_REPO")"'), PROBE_CALLERS],
    ["13o sign() no longer probes before signing", () => text.replace('  verdict="$(probe_signature "$GHCR_REPO")"\n', ''), /sign\(\) body changed/],
    ["13p a second probe_signature() definition", () => `${text}\nprobe_signature() { echo "signed pair=x"; }\n`, /probe_signature\(\) defined 2 times/],
    ["13q a tool dropped from the integrity loop, naming crane as data elsewhere", () => insertAfter(text, VT, "  for t in cosign crane; do :; done"), /another registry-writing tool/],
  ];

  it.each(mutants)("mutant %s is refused for its reason", (_label, make, reason) => {
    const mutated = make();
    expect(mutated, "the mutant changed the engine").not.toBe(text);
    expect(engineProblems(mutated)).toEqual(expect.arrayContaining([expect.stringMatching(reason)]));
  });

  it("an empty engine is refused, not passed with nothing to judge", () => {
    expect(engineProblems("")).toEqual(expect.arrayContaining([expect.stringMatching(/^only 0 crane tokens seen/)]));
  });

  it("the real engine passes, and so does a new crane read, a comment naming copy, an arithmetic fail message, or a docker.io string", () => {
    expect(engineProblems(text)).toEqual([]);
    expect(engineProblems(insertAfter(text, VT, '  : "docker.io/library/x vnd.docker.y skip-docker-login" && [[ x =~ ^docker\\.io/ ]]'))).toEqual([]);
    expect(engineProblems(insertAfter(text, VT, '  retry timeout -k 5 60 crane manifest "$1" >/dev/null'))).toEqual([]);
    expect(engineProblems(`${text}\n# copy later\n`)).toEqual([]);
    expect(engineProblems(insertAfter(text, VT, '  : fail x "checked $((1 + 2)) crane copies"'))).toEqual([]);
  });
});

describe("Guard 2b — the bearer library the engine sources runs no registry tool", () => {
  // The same tool list as the engine's (REGISTRY_TOOLS), on the raw and the dequoted text.
  const libraryProblems = (lib: string): string[] =>
    [/crane/, REGISTRY_TOOLS, /\bgh\s+api\b/, /\beval\b/].filter((re) => re.test(lib) || re.test(dequote(lib))).map(String);

  it("scripts/lib/bearer-curl.sh holds no registry tool, gh api or eval outside comments", () => {
    const lib = shellCode(read(path.join(REPO_ROOT, "scripts/lib/bearer-curl.sh")));
    expect(lib.length, "the library was read").toBeGreaterThan(1000);
    expect(libraryProblems(lib)).toEqual([]);
  });

  it.each([
    ["docker with a global flag", "docker -H tcp://h push x"],
    ["a quoted docker", '"docker" push x'],
    ["cosign", "cosign sign x"],
    ["helm", "helm push c.tgz oci://x"],
    ["ctr", "ctr images push x"],
    ["a quote-split crane", 'cr""ane delete x'],
  ])("the library scan refuses %s", (_label, add) => {
    expect(libraryProblems(`${add}\n`)).not.toEqual([]);
  });
});

describe("Guard 2b — the engine reads GHCR visibility before the push, after it, and before zot", () => {
  const text = read(ENGINE);
  const arm = (mode: string): string[] => {
    const got = armOf(text, mode);
    if (got.length === 0) throw new Error(`engine has no ${mode}) arm`);
    return got;
  };
  const idx = (lines: string[], stmt: string) => {
    const hits = lines.flatMap((l, i) => (l === stmt ? [i] : []));
    expect(hits.length, stmt).toBe(1);
    return hits[0];
  };

  it("each mode runs exactly its reviewed statements (ARMS), in order; crane writes a registry only in copy() and push()", () => {
    expect(engineProblems(text), "arms, crane allowlist, copy and push call sets").toEqual([]);
  });

  it("publish-ghcr: the layout is hashed first; absent-or-private and the tag read come before the push, and private right after it", () => {
    const a = arm("publish-ghcr");
    const push = idx(a, 'push "$GHCR_REF"');
    expect(idx(a, "assert_layout"), "the built bytes are checked before the login").toBeLessThan(idx(a, "ghcr_login"));
    expect(idx(a, 'assert_ghcr_absent_or_private "$PACKAGE"'), "pre-push visibility read").toBeLessThan(push);
    expect(idx(a, 'assert_tag_free "$GHCR_REF"'), "the tag is read on the line right before the push").toBe(push - 1);
    expect(idx(a, 'assert_ghcr_private "$PACKAGE"'), "post-push read on the line right after the push").toBe(push + 1);
  });

  it("sign-ghcr: private, checked, signed only after the check, verified, signature tag present", () => {
    const a = arm("sign-ghcr");
    const sign = idx(a, "sign");
    expect(idx(a, 'assert_ghcr_private "$PACKAGE"'), "a public package is never signed").toBeLessThan(sign);
    expect(sign, "sign after the GHCR digest and children check").toBeGreaterThan(idx(a, 'verify_target "$GHCR_REF"'));
    expect(idx(a, 'assert_signed "$GHCR_REPO"'), "GHCR signature verified right after signing").toBe(sign + 1);
    expect(idx(a, "assert_sig_tag_at_ghcr"), "the signature tag is confirmed last").toBe(a.length - 1);
  });

  it("mirror-zot: the GHCR signature and its tag are re-checked before any zot write; the signature tag reaches zot before the image", () => {
    const a = arm("mirror-zot");
    const sigCopy = idx(a, 'copy "${GHCR_REPO}@${SIG_DIGEST}" "$ZOT_SIG"');
    const imgCopy = idx(a, 'copy "${GHCR_REPO}@${DIGEST}" "$ZOT_REF"');
    expect(idx(a, "assert_zot_reachable"), "a dead bridge fails before any write").toBeLessThan(sigCopy);
    expect(idx(a, 'assert_signed "$GHCR_REPO"'), "GHCR signature verified before any zot write").toBeLessThan(sigCopy);
    expect(idx(a, "assert_sig_tag_at_ghcr"), "signature tag confirmed before the first zot write").toBe(sigCopy - 2);
    expect(idx(a, 'assert_tag_free "$ZOT_REF"'), "the tag at zot is read right before the first zot write").toBe(sigCopy - 1);
    expect(imgCopy, "this run writes the image tag at zot only after its signature tag").toBe(sigCopy + 1);
    expect(idx(a, 'assert_signed "$ZOT_REPO"'), "zot signature verified last").toBe(a.length - 1);
  });

  it("verify: private before any digest verdict, and one bad copy neither hides the other nor passes", () => {
    const a = arm("verify | verify-candidate");
    const first = idx(a, "bad=0");
    expect(idx(a, '( assert_ghcr_private "$PACKAGE" ) || bad=1'), "before the GHCR verdict").toBeLessThan(idx(a, 'check_copy "$GHCR_REF" "$GHCR_REPO" || bad=1'));
    const def = /^check_copy\(\) \{\n[\s\S]*?\n\}$/m.exec(text)?.[0];
    expect(def).toBeTruthy();
    // The engine's own check_copy and arm lines, with the two checks answering per registry: ok, bad, or a check that
    // returns without counting.
    const tail = a.slice(first).join("\n");
    const run = (ghcr: string, zot: string, vis = "private") =>
      spawnSync("bash", ["-c", `set -euo pipefail\nVERIFIED=0 SIGNED=0 GHCR_REF=g GHCR_REPO=g ZOT_REF=z ZOT_REPO=z\n` +
        `answer() { local v="$G"; [[ "$1" == g ]] || v="$Z"; echo "read $1"; [[ "$v" != bad ]] || exit 1; [[ "$v" == ok ]]; }\n` +
        `verify_target() { if answer "$1"; then VERIFIED=$((VERIFIED + 1)); fi; }\nassert_signed() { SIGNED=$((SIGNED + 1)); }\n` +
        `PACKAGE=p\nassert_ghcr_private() { [[ "$V" == private ]] || exit 1; }\n` +
        `${def}\n${tail}\necho "counts $VERIFIED $SIGNED"\n`], { encoding: "utf8", timeout: 15_000, env: gitCleanEnv({ G: ghcr, Z: zot, V: vis }) as unknown as NodeJS.ProcessEnv });
    expect(run("ok", "ok")).toMatchObject({ status: 0, stdout: "read g\nread z\ncounts 2 2\n" });
    for (const [g, z] of [["bad", "ok"], ["ok", "bad"], ["bad", "bad"], ["uncounted", "ok"], ["ok", "uncounted"]]) {
      expect(run(g, z), `${g}/${z}`).toMatchObject({ status: 1, stdout: "read g\nread z\n" });
    }
    // A public or deleted package fails the run, and the zot copy is still read.
    expect(run("ok", "ok", "public")).toMatchObject({ status: 1, stdout: "read g\nread z\n" });
  });

  it("rehearse: the built bytes are checked before the push, and each copy is checked, asked the release fetch's question and refused by the real cosign", () => {
    const a = arm("rehearse");
    expect(idx(a, "assert_layout")).toBeLessThan(idx(a, 'push "$A"'));
    for (const t of ["A", "B"]) {
      expect(idx(a, `assert_release_index "$${t}_REPO"`)).toBe(idx(a, `verify_target "$${t}"`) + 1);
      expect(idx(a, `assert_unsigned_refused "$${t}_REPO"`)).toBe(idx(a, `verify_target "$${t}"`) + 2);
    }
  });
});

describe("Engine without the bearer library fails at setup with its own annotation", () => {
  it("a copy of the engine with no scripts/lib/bearer-curl.sh exits 1 with stage=setup (fail() is defined before the source line)", () => {
    const dir = mkdtempSync(path.join(tmpdir(), "engine-nolib-"));
    try {
      mkdirSync(path.join(dir, "scripts"));
      const copy = path.join(dir, "scripts", "engine.sh");
      writeFileSync(copy, read(ENGINE));
      const r = spawnSync("bash", [copy, "--mode", "print-pin"], { encoding: "utf8", cwd: dir, env: childEnv() });
      expect(r.status).toBe(1);
      expect(r.stderr).toContain("::error::IRON_PROXY_MIRROR_FAIL stage=setup could not load scripts/lib/bearer-curl.sh");
      expect(r.stdout).toBe("");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("Engine refuses xtrace before any statement that could touch a credential (#7797)", () => {
  it("exits 78 under -x and under an inherited SHELLOPTS=xtrace, printing nothing on stdout", () => {
    const variants: [string, string[], NodeJS.ProcessEnv][] = [
      ["bash -x", ["-x", ENGINE, "--mode", "print-pin"], cleanEnv()],
      ["SHELLOPTS=xtrace", [ENGINE, "--mode", "print-pin"], cleanEnv({ SHELLOPTS: "xtrace" })],
    ];
    for (const [label, args, env] of variants) {
      const r = spawnSync("bash", args, { encoding: "utf8", cwd: REPO_ROOT, env });
      expect(r.status, label).toBe(78);
      expect(r.stdout, label).toBe("");
      expect(r.stderr, label).toContain("refusing to run under xtrace");
      expect(r.stderr, label).toContain("Re-run without -x");
    }
  });
});

// Guard 2c drives the engine's own visibility functions (extracted from the engine, run with the
// engine's own `fail` and its own `source` line for scripts/lib/bearer-curl.sh) against a fake
// packages API on PATH. Guard 2b pins where the calls sit;
// this pins what each answer does. A later redefinition would shadow the extracted copy at run
// time, so each function must be defined exactly once, and the engine may define no library function
// (the harness lifts only the engine's source line and FUNCS, so a shadow would run in production and
// never here).
describe("Guard 2c — each GHCR visibility answer leads where ruling R-L8 says", () => {
  const text = read(ENGINE);
  const stripped = text.split("\n").map(stripComment).join("\n");
  const LIB = path.join(REPO_ROOT, "scripts/lib/bearer-curl.sh");
  const FUNCS = ["fail", "ghcr_visibility", "refuse_visibility", "assert_ghcr_private", "assert_ghcr_absent_or_private"];
  // The variables bc_curl strips from the credentialed curl's environment (scripts/lib/bearer-curl.sh).
  const UNSET_VARS = ["SSLKEYLOGFILE", "CURL_CA_BUNDLE", "SSL_CERT_FILE", "SSL_CERT_DIR", "CURL_HOME", "OPENSSL_CONF", "OPENSSL_MODULES",
    "LD_PRELOAD", "LD_AUDIT", "LD_LIBRARY_PATH", "HOSTALIASES", "LOCALDOMAIN", "RES_OPTIONS"];
  // A variable the library does not unset: the leak probe must see it, so an empty result is an observation.
  const CANARY = "MIRROR_CANARY";
  // Functions the library defines, read from the library so a new one is covered without an edit here.
  const libCode = shellCode(read(LIB));
  const LIB_FUNCS = [...new Set([
    ...[...libCode.matchAll(/^\s*(?:function\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*\(\s*\)/gm)].map((m) => m[1]),
    ...[...libCode.matchAll(/^\s*function\s+([A-Za-z_][A-Za-z0-9_]*)/gm)].map((m) => m[1]),
  ])];
  // Measured: the library defines 12 functions. Fewer means the derivation broke, not that it shrank.
  const LIB_FUNCS_FLOOR = 12;
  // _bc_send runs these by bare name, so an engine function of the same name would replace the binary.
  const BARE_NAMES = ["curl", "env", "printf"];
  const definitionProblems = (engine: string): string[] => {
    const code = shellCode(engine);
    const problems: string[] = [];
    for (const f of FUNCS) {
      const n = definitionCount(code, f);
      if (n !== 1) problems.push(`${f} defined ${n} times (want exactly 1)`);
    }
    if ((code.match(/^\s*REMEDY=/gm) ?? []).length !== 1) problems.push("REMEDY is not assigned exactly once");
    for (const f of [...LIB_FUNCS, ...BARE_NAMES]) if (definitionCount(code, f) > 0) problems.push(`${f} redefined in the engine`);
    if ((code.match(/^\s*(source|\.)\s/gm) ?? []).length !== 1) problems.push("not exactly one source line");
    return problems;
  };

  it("each visibility function and the remedy are defined exactly once, and no library function or bare name is redefined", () => {
    expect(LIB_FUNCS.length, `library functions derived: ${LIB_FUNCS.join(" ")}`).toBeGreaterThanOrEqual(LIB_FUNCS_FLOOR);
    expect(LIB_FUNCS).toEqual(expect.arrayContaining(["bc_ok", "bc_curl", "_bc_send", "_bc_val_ok"]));
    expect(definitionProblems(text)).toEqual([]);
  });

  it.each([
    ["function NAME {", "function bc_ok { :; }", 1],
    ["function NAME() {", "function bc_ok() { :; }", 1],
    ["NAME () {", "bc_ok () { :; }", 1],
    ["after ;", ": ; bc_ok() { :; }", 1],
    ["after then", "if :; then bc_ok() { :; }; fi", 1],
    ["two on one line", "bc_ok() { :; }; bc_ok() { :; }", 2],
    ["a quoted name", '"bc_ok"() { :; }', 1],
    ["a longer name", "bc_ok_var() { :; }", 0],
    ["a call", 'bc_ok "$x" && y=$(bc_ok)', 0],
    ["a whole-line comment", "  # bc_ok() { :; }", 0],
  ])("definitionCount: %s", (_label, code, want) => {
    expect(definitionCount(shellCode(code), "bc_ok")).toBe(want);
  });

  const SOURCE_LINE = /^source "\$ROOT\/scripts\/lib\/bearer-curl\.sh" .*$/m;
  it.each([
    ["a keyword-form library shadow", "function bc_ok { return 0; }", /^bc_ok redefined in the engine$/],
    ["a library helper not in the old hand list", "_bc_val_ok() { :; }", /^_bc_val_ok redefined in the engine$/],
    ["a shadow after ;", ": ; bc_ok() { return 0; }", /^bc_ok redefined in the engine$/],
    ["a bare-name binary shadow", "function curl { :; }", /^curl redefined in the engine$/],
    ["a second fail in the keyword form", "function fail { :; }", /^fail defined 2 times/],
  ])("Guard 2c refuses %s, for its reason", (_label, add, reason) => {
    const mutated = insertAfter(text, SOURCE_LINE, add);
    expect(definitionProblems(mutated)).toEqual(expect.arrayContaining([expect.stringMatching(reason)]));
  });

  const extract = (): string => {
    // The engine's own source line, so deleting it from the engine reds this harness (ADR-280 decision 4).
    const source = /^source "\$ROOT\/scripts\/lib\/bearer-curl\.sh" .*$/m.exec(text)?.[0];
    const parts = [/^fail\(\) \{.*\}$/m.exec(text)?.[0], source && `ROOT="$TEST_ROOT"\n${source}`, /^REMEDY=.*$/m.exec(text)?.[0]];
    for (const f of FUNCS.slice(1)) parts.push(new RegExp(`^${f}\\(\\) \\{\\n[\\s\\S]*?\\n\\}$`, "m").exec(text)?.[0]);
    if (parts.some((p) => !p)) throw new Error("could not extract the engine's visibility functions");
    return parts.join("\n");
  };

  type Run = { rc: number | null; stdout: string; stderr: string; calls: number; sleeps: string; argv: string; stdin: string; leaked: string };
  type RunOpts = { pkg?: string; token?: string; env?: Record<string, string> };
  const run = (mode: string, fn: string, answers: string[], { pkg = "iron-proxy", token = "fake_token", env: extraEnv = {} }: RunOpts = {}): Run => {
    const dir = mkdtempSync(path.join(tmpdir(), "iron-vis-"));
    try {
      const bin = path.join(dir, "bin");
      mkdirSync(bin);
      writeFileSync(path.join(dir, "answers"), answers.join("\n") + "\n");
      writeFileSync(path.join(dir, "calls"), "0");
      // The fake answers in order: `404`, `500`, `unreachable` (curl exits 7), or a JSON body served
      // with HTTP 200. It records its argv and stdin so the token's channel can be asserted, and
      // which of the variables the library unsets for the transfer reached it anyway.
      writeFileSync(
        path.join(bin, "curl"),
        `#!/usr/bin/env bash\ncat >> "${dir}/stdin"\nprintf '%s\\n' "$*" >> "${dir}/argv"\n` +
          `for v in ${[...UNSET_VARS, CANARY].join(" ")}; do [[ -n "\${!v+x}" ]] && printf '%s\\n' "$v" >> "${dir}/leaked"; done\n` +
          `n=$(cat "${dir}/calls"); echo $((n + 1)) > "${dir}/calls"\n` +
          `a=$(sed -n "$((n + 1))p" "${dir}/answers")\n` +
          `case "$a" in unreachable) exit 7 ;; [0-9][0-9][0-9]) printf '{}\\n%s' "$a" ;; *) printf '%s\\n200' "$a" ;; esac\n`,
      );
      writeFileSync(path.join(bin, "sleep"), `#!/usr/bin/env bash\nprintf '%s ' "$1" >> "${dir}/sleeps"\n`);
      chmodSync(path.join(bin, "curl"), 0o755);
      chmodSync(path.join(bin, "sleep"), 0o755);
      const script = `set -euo pipefail\nMIRROR_REPO=jikig-ai/iron-proxy\nMODE=${mode}\n${extract()}\n${fn} ${pkg}\necho REACHED-NEXT-STEP\n`;
      const r = spawnSync("bash", ["-c", script], {
        encoding: "utf8",
        env: { PATH: `${bin}:${process.env.PATH}`, GITHUB_TOKEN: token, HOME: dir, TEST_ROOT: REPO_ROOT, ...extraEnv } as unknown as NodeJS.ProcessEnv,
      });
      const opt = (f: string) => (existsSync(path.join(dir, f)) ? readFileSync(path.join(dir, f), "utf8") : "");
      return {
        rc: r.status,
        stdout: r.stdout,
        stderr: r.stderr,
        calls: Number(readFileSync(path.join(dir, "calls"), "utf8")),
        sleeps: opt("sleeps").trim(),
        argv: opt("argv"),
        stdin: opt("stdin"),
        leaked: opt("leaked"),
      };
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  };
  const PRIVATE = '{"visibility":"private"}';
  const PUBLIC = '{"visibility":"public"}';

  it("after the push: a 200 private on the first read proceeds; the token rides stdin, never argv", () => {
    const r = run("publish-ghcr", "assert_ghcr_private", [PRIVATE]);
    expect([r.rc, r.calls, r.sleeps]).toEqual([0, 1, ""]);
    expect(r.stdout).toContain("REACHED-NEXT-STEP");
    expect(r.argv).toContain("--config -");
    // bc_curl confines the transfer first and appends its stdin config after the caller's arguments.
    expect(r.argv.trim().split("\n"), "one read, of the mirror package's own URL").toEqual([
      expect.stringMatching(/^--disable --noproxy \* .* https:\/\/api\.github\.com\/orgs\/jikig-ai\/packages\/container\/iron-proxy --config -$/),
    ]);
    expect(r.argv, "no method, upload or body flag reaches the credentialed read").not.toMatch(/(^|\s)(-X|--request|-T|--upload-file|-d|--data\S*|-F|--form)(\s|$)/);
    expect(r.argv.match(/https?:\/\//g), "exactly one URL, so the stdin header reaches one host").toHaveLength(1);
    expect(r.argv).not.toContain("fake_token");
    expect(r.stdin).toContain("Authorization: Bearer fake_token");
  });

  it("a token in any GitHub format is sent (the Actions token is not [A-Za-z0-9_] only)", () => {
    const tok = "ghs_A1.b-2~c+3/d=";
    const r = run("publish-ghcr", "assert_ghcr_private", [PRIVATE], { token: tok });
    expect([r.rc, r.calls]).toEqual([0, 1]);
    expect(r.stdin).toContain(`Authorization: Bearer ${tok}`);
    expect(r.argv).not.toContain(tok);
  });

  it("a token outside the bearer class is refused before any request, with the library's marker", () => {
    // quote, backslash and line breaks could end the config value or start a directive; `$` and é
    // cannot, and pin that the class is a closed allowlist. é pins that bc_ok's class is matched in
    // the C locale. The marker's reason is control_char for CR/LF, token_shape otherwise (ADR-280).
    const rows: [string, string][] = [
      ['zq9"\nurl = "https://x.example', "control_char"],
      ["zq9 en", "token_shape"],
      ["zq9\nheader = x", "control_char"],
      ["zq9\rx", "control_char"],
      ['zq9"x', "token_shape"],
      ["zq9'x", "token_shape"],
      ["zq9\\x", "token_shape"],
      ["zq9$x", "token_shape"],
      ["zq9\u00e9x", "token_shape"],
    ];
    for (const [bad, reason] of rows) {
      const r = run("publish-ghcr", "assert_ghcr_private", [PRIVATE], { token: bad });
      expect([r.rc, r.calls], JSON.stringify(bad)).toEqual([1, 0]);
      expect(r.stderr, JSON.stringify(bad)).toContain(`SOLEUR_CREDENTIAL_REFUSED script=iron-proxy-image-mirror reason=${reason}\n`);
      expect(r.stderr).toContain("IRON_PROXY_MIRROR_FAIL stage=visibility GITHUB_TOKEN has an unexpected shape; not sent.");
      expect(r.stderr).toContain("gh auth token");
      expect(r.stderr, "the refused token never reaches the log").not.toContain("zq9");
      expect(r.stdin).toBe("");
    }
  });

  it("a token with a trailing line break is sent trimmed (bc_ok's trim), not refused", () => {
    const r = run("publish-ghcr", "assert_ghcr_private", [PRIVATE], { token: "ghs_trailing\n" });
    expect([r.rc, r.calls]).toEqual([0, 1]);
    expect(r.stdin).toContain('Authorization: Bearer ghs_trailing"\n');
  });

  // Stripped from curl's environment only: a loader variable set by an earlier step has already loaded
  // into the token-holding bash and into env itself, so this row is not a control against that.
  it("SSLKEYLOGFILE and the other TLS, loader and resolver variables set by an earlier step are stripped from curl's environment", () => {
    const lib = read(LIB).replace(/\\\n/g, "");
    const envLine = lib.split("\n").find((l) => /^\s*env -u /.test(l)) ?? "";
    expect([...envLine.matchAll(/(?:^|\s)-u\s+([A-Z_]+)/g)].map((m) => m[1]).sort(), "the library's env -u list").toEqual([...UNSET_VARS].sort());
    const env = Object.fromEntries(UNSET_VARS.map((v) => [v, v.startsWith("LD_") ? "" : "/var/tmp/x"]));
    const r = run("publish-ghcr", "assert_ghcr_private", [PRIVATE], { env: { ...env, [CANARY]: "1" } });
    expect([r.rc, r.calls]).toEqual([0, 1]);
    // Exactly the canary: the probe saw a variable it should see, and none of the 13 it should not.
    expect(r.leaked.trim()).toBe(CANARY);
  });

  it("every byte 0x01-0x7f is sent or refused exactly as the bearer alphabet says", () => {
    // Independent oracle, the bc_ok sweep's alphabet (scripts/lib/bearer-curl.test.sh). NUL cannot
    // ride an environment variable, so the sweep starts at 0x01.
    const oracle = /^[A-Za-z0-9._~+/=-]$/;
    const wrong: string[] = [];
    for (let b = 1; b < 0x80; b++) {
      const ch = String.fromCharCode(b);
      const r = run("publish-ghcr", "assert_ghcr_private", [PRIVATE], { token: `zq9${ch}x` });
      const want = oracle.test(ch) ? [0, 1] : [1, 0];
      if (r.rc !== want[0] || r.calls !== want[1]) wrong.push(`0x${b.toString(16)} rc=${r.rc} calls=${r.calls}`);
    }
    expect(wrong).toEqual([]);
    // Measured near the 16 s default under heavy machine load (git grep over the tree / 127 spawns).
  }, 60_000);

  it("an unreachable packages API fails at once with no verdict and no delete remedy", () => {
    const r = run("publish-ghcr", "assert_ghcr_private", ["unreachable", PRIVATE]);
    expect([r.rc, r.calls]).toEqual([1, 1]);
    expect(r.stderr).toContain("could not reach");
    expect(r.stderr).toContain("re-run the job");
    expect(r.stderr).not.toMatch(/delet(?:e|ing) the package/);
  });

  it("a 200 body reading `absent` is a visibility, not a missing package: both checks refuse it", () => {
    const post = run("publish-ghcr", "assert_ghcr_private", ['{"visibility":"absent"}', PRIVATE]);
    expect([post.rc, post.calls]).toEqual([1, 1]);
    expect(post.stderr).toContain("visibility reads 'absent' (no verdict");
    const pre = run("publish-ghcr", "assert_ghcr_absent_or_private", ['{"visibility":"absent"}']);
    expect(pre.rc).toBe(1);
    expect(pre.stderr).toContain("visibility reads 'absent' (no verdict");
  });

  it("after the push: a lagging 404 is re-read and proceeds on a later 200 private", () => {
    const r = run("publish-ghcr", "assert_ghcr_private", ["404", "404", "404", PRIVATE]);
    expect([r.rc, r.calls, r.sleeps]).toEqual([0, 4, "5 10 15"]);
    expect(r.stdout).toContain("REACHED-NEXT-STEP");
  });

  it("after the push: a lasting 404 fails after exactly three re-reads, with no delete remedy", () => {
    const r = run("publish-ghcr", "assert_ghcr_private", ["404", "404", "404", "404", PRIVATE]);
    expect([r.rc, r.calls, r.sleeps]).toEqual([1, 4, "5 10 15"]);
    expect(r.stdout).not.toContain("REACHED-NEXT-STEP");
    expect(r.stderr).toContain("stage=visibility");
    expect(r.stderr).toContain("still reads absent");
    expect(r.stderr).not.toMatch(/delet(?:e|ing) the package/);
  });

  it("the read targets the package passed in, not one derived from MIRROR_REPO", () => {
    const r = run("verify", "assert_ghcr_private", [PRIVATE], { pkg: "selftest-pkg" });
    expect(r.rc).toBe(0);
    expect(r.argv.trim().split("\n")).toEqual([expect.stringMatching(/\/orgs\/jikig-ai\/packages\/container\/selftest-pkg --config -$/)]);
    expect(r.stdout).toContain("package=jikig-ai/selftest-pkg visibility=private");
  });

  // The deletion also removes the pin's copy, so the line sends the reader to the runbook's section, never straight to it.
  const PUBLIC_STEPS = "visibility is 'public', not private: follow \"The GHCR package reads public\" in knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md";
  it("verify: a public mirror package fails at once and names the runbook's section", () => {
    const r = run("verify", "assert_ghcr_private", [PUBLIC]);
    expect([r.rc, r.calls]).toEqual([1, 1]);
    expect(r.stderr).toContain(PUBLIC_STEPS);
  });

  it.each(["verify", "verify-candidate", "sign-ghcr", "mirror-zot"])("%s: a 404 fails on the first read and names the lost-copy rule, never a new push over the pin", (mode) => {
    const r = run(mode, "assert_ghcr_private", ["404", PRIVATE]);
    expect([r.rc, r.calls, r.sleeps]).toEqual([1, 1, ""]);
    expect(r.stderr).toContain('follow "Lost copy or tamper?" in knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md');
    expect(r.stderr).not.toContain("after the push");
    expect(r.stderr).not.toMatch(/delet(?:e|ing) the package/);
  });

  for (const [label, answers, calls] of [
    ["public", [PUBLIC], 1],
    ["public after a 404", ["404", PUBLIC], 2],
  ] as const) {
    it(`after the push: a 200 reading ${label} fails at once and names the runbook's section`, () => {
      const r = run("publish-ghcr", "assert_ghcr_private", [...answers]);
      expect([r.rc, r.calls]).toEqual([1, calls]);
      expect(r.stdout).not.toContain("REACHED-NEXT-STEP");
      expect(r.stderr).toContain(PUBLIC_STEPS);
      expect(r.stderr).toContain("L6 (b)");
    });
  }

  it.each([["internal", '{"visibility":"internal"}'], ["unknown", "{}"]])("a 200 reading %s is no verdict: it stops, and nothing may be deleted on it", (value, answer) => {
    for (const fn of ["assert_ghcr_private", "assert_ghcr_absent_or_private"]) {
      const r = run("publish-ghcr", fn, [answer]);
      expect([r.rc, r.calls], fn).toEqual([1, 1]);
      expect(r.stdout, fn).not.toContain("REACHED-NEXT-STEP");
      expect(r.stderr, fn).toContain(`visibility reads '${value}' (no verdict; treat as not private). Delete nothing`);
      expect(r.stderr, fn).not.toContain("reads public");
    }
  });

  for (const [code, next] of [
    ["500", "re-run the job"],
    ["403", "packages permission"],
    ["401", "packages permission"],
    ["422", "re-run the job"],
  ] as const) {
    it(`an HTTP ${code} answer fails at once with no verdict, no delete remedy, and names the next step`, () => {
      const r = run("publish-ghcr", "assert_ghcr_private", [code, PRIVATE]);
      expect([r.rc, r.calls]).toEqual([1, 1]);
      expect(r.stderr).toContain("no verdict");
      expect(r.stderr).toContain(next);
      expect(r.stderr).not.toMatch(/delet(?:e|ing) the package/);
    });
  }

  it("the attestation blob list names config and every layer, and refuses a missing digest", () => {
    const defs = stripped.match(/^ATTESTATION_BLOBS_JQ='([^']*)'$/gm) ?? [];
    expect(defs.length, "ATTESTATION_BLOBS_JQ assignments").toBe(1);
    const uses = stripped.split("\n").filter((l) => l.includes("$ATTESTATION_BLOBS_JQ"));
    expect(uses.map((l) => l.trim()), "the one jq call that reads it").toEqual([
      'blobs="$(jq -re "$ATTESTATION_BLOBS_JQ" <<<"$child_manifest")" \\',
    ]);
    const filter = /^ATTESTATION_BLOBS_JQ='([^']*)'$/m.exec(stripped)![1];
    const jq = (doc: object) => spawnSync("jq", ["-re", filter], { input: JSON.stringify(doc), encoding: "utf8", env: childEnv() });
    const ok = jq({ config: { digest: "sha256:c" }, layers: [{ digest: "sha256:l1" }, { digest: "sha256:l2" }] });
    expect([ok.status, ok.stdout.trim().split("\n")]).toEqual([0, ["sha256:c", "sha256:l1", "sha256:l2"]]);
    for (const bad of [
      { config: { digest: "sha256:c" }, layers: [{ digest: "sha256:l1" }, { mediaType: "x" }] },
      { config: { digest: "sha256:c" }, layers: [{ digest: null }] },
      { layers: [{ digest: "sha256:l1" }] },
      { config: { digest: "sha256:c" }, layers: [] },
      { config: { digest: "sha256:c" } },
    ]) {
      expect(jq(bad).status, JSON.stringify(bad)).not.toBe(0);
    }
  });

  it("before the push: absent or private proceeds, anything else fails with the remedy", () => {
    const absent = run("publish-ghcr", "assert_ghcr_absent_or_private", ["404", PUBLIC]);
    expect([absent.rc, absent.calls, absent.sleeps]).toEqual([0, 1, ""]);
    expect(absent.stdout).toContain("visibility=absent phase=before-push");
    expect(absent.stdout).not.toContain("HTTP404");
    const priv = run("publish-ghcr", "assert_ghcr_absent_or_private", [PRIVATE]);
    expect([priv.rc, priv.calls]).toEqual([0, 1]);
    expect(priv.stdout).toContain("visibility=private phase=before-push");
    for (const [answer, says] of [["unreachable", "could not reach"], ["500", "no verdict"], ["403", "no verdict"]] as const) {
      const r = run("publish-ghcr", "assert_ghcr_absent_or_private", [answer, PRIVATE]);
      expect([r.rc, r.calls], answer).toEqual([1, 1]);
      expect(r.stdout, answer).not.toContain("REACHED-NEXT-STEP");
      expect(r.stderr, answer).toContain(says);
      expect(r.stderr, answer).not.toMatch(/delet(?:e|ing) the package/);
    }
    const pub = run("publish-ghcr", "assert_ghcr_absent_or_private", [PUBLIC]);
    expect(pub.rc).toBe(1);
    expect(pub.stdout).not.toContain("REACHED-NEXT-STEP");
    expect(pub.stderr).toContain(PUBLIC_STEPS);
  });
});

// Guard 2d drives the engine's own signing functions (extracted from the engine, run with the engine's
// own `fail`, identity pins, retry and probe) against a fake cosign and a fake crane on PATH. It covers
// AC-A15's "verify fails on an unsigned index" and the mirror-leg half of AC-L8 (CTO F36; the restore-engine
// half lands with obligation 7 in PR-3b). The fake's answers are the measured cosign v3.1.1 answers listed
// with the constants above; `ok`, `timeout`, `unsigned-rc1` and `rc10-other` are synthetic edge cases.
// Every spawn is bounded, so a hung fake cannot stall the worker past vitest's timeout.
describe("Guard 2d — each cosign answer leads where CTO F36, F39, F42, F43 and F45 say", () => {
  const text = read(ENGINE);
  const FUNCS = ["is_unsigned_answer", "cosign_verify", "probe_signature", "assert_signed", "assert_unsigned_refused", "sign", "retry", "assert_sig_tag_at_ghcr"];
  const HEX = "ab".repeat(32);
  const DIGEST = `sha256:${HEX}`;
  const GHCR_REPO = "ghcr.io/jikig-ai/mirror-under-test";
  const ZOT_REPO = "127.0.0.1:5000/jikig-ai/mirror-under-test";
  const GHCR_SIG = `${GHCR_REPO}:sha256-${HEX}`;
  const extract = (): string => {
    const parts = [/^fail\(\) \{.*\}$/m.exec(text)?.[0], 'ROOT="$TEST_ROOT"'];
    for (const want of IDENTITY_PIN_LINES) parts.push(text.split("\n").find((l) => l === want));
    for (const f of FUNCS) parts.push(new RegExp(`^${f}\\(\\) \\{(?:[^\\n]*\\}$|\\n[\\s\\S]*?\\n\\}$)`, "m").exec(text)?.[0]);
    if (parts.some((p) => !p)) throw new Error("could not extract the engine's signing functions");
    return parts.join("\n");
  };
  const ANSWERS: Record<string, [number, string]> = {
    ok: [0, ""],
    unsigned: [COSIGN_UNSIGNED_RC, `${COSIGN_UNSIGNED_LINE}\nerror during command execution: no signatures found`],
    // The measured prefix; the `got` value is the release workflow's identity, as on the app image.
    wrongid: [1, `${COSIGN_WRONG_IDENTITY_PREFIX} "${COSIGN_IDENTITIES[0]}", got "https://github.com/jikig-ai/soleur/.github/workflows/reusable-release.yml@refs/heads/main"`],
    othersigner: [1, COSIGN_OTHER_SIGNER_LINE],
    typo: [1, "Error: unknown flag: --certificate-identityy\nerror during command execution: unknown flag: --certificate-identityy"],
    timeout: [124, ""],
    // timeout(1)'s -k escalation: the probe was killed, which is the same transient class.
    killed: [137, ""],
    // A successful sign prints its transparency-log entry; the engine must keep that line in the log.
    "signed-ok": [0, "tlog entry created with index: 4242"],
    "unsigned-rc1": [1, COSIGN_UNSIGNED_LINE],
    "rc10-other": [COSIGN_UNSIGNED_RC, "Error: something else"],
  };
  type Run = { rc: number | null; stdout: string; stderr: string; argv: string[][]; crane: string[][] };
  const records = (file: string): string[][] =>
    (existsSync(file) ? readFileSync(file, "utf8") : "").split("---\n").filter(Boolean).map((rec) => rec.replace(/\n$/, "").split("\n"));
  const run = (call: string, answers: string[], craneAnswers: string[] = [], mode = "verify"): Run => {
    const dir = mkdtempSync(path.join(tmpdir(), "mirror-cosign-"));
    try {
      const bin = path.join(dir, "bin");
      mkdirSync(bin);
      mkdirSync(path.join(dir, "ans"));
      for (const [k, [rc, err]] of Object.entries(ANSWERS)) {
        writeFileSync(path.join(dir, "ans", `${k}.rc`), String(rc));
        writeFileSync(path.join(dir, "ans", `${k}.err`), err ? `${err}\n` : "");
      }
      writeFileSync(path.join(dir, "answers"), answers.join("\n") + "\n");
      writeFileSync(path.join(dir, "crane-answers"), craneAnswers.join("\n") + "\n");
      writeFileSync(path.join(dir, "calls"), "0");
      writeFileSync(path.join(dir, "crane-calls"), "0");
      // One record per call: each argument on its own line, then a separator line. An unexpected call
      // (answers exhausted) exits 99 so it can never pass as an answer.
      writeFileSync(
        path.join(bin, "cosign"),
        `#!/usr/bin/env bash\nfor a in "$@"; do printf '%s\\n' "$a" >> "${dir}/argv"; done\necho --- >> "${dir}/argv"\n` +
          `n=$(cat "${dir}/calls"); echo $((n + 1)) > "${dir}/calls"\nk=$(sed -n "$((n + 1))p" "${dir}/answers")\n` +
          `[[ -t 0 ]] || cat >/dev/null\n[[ -n "$k" && -f "${dir}/ans/$k.rc" ]] || { echo "FAKE: unexpected cosign call $((n + 1))" >&2; exit 99; }\n` +
          `printf '[{"critical":{}}]\\n'\ncat "${dir}/ans/$k.err" >&2\nexit "$(cat "${dir}/ans/$k.rc")"\n`,
      );
      writeFileSync(
        path.join(bin, "crane"),
        `#!/usr/bin/env bash\nfor a in "$@"; do printf '%s\\n' "$a" >> "${dir}/crane-argv"; done\necho --- >> "${dir}/crane-argv"\n` +
          `n=$(cat "${dir}/crane-calls"); echo $((n + 1)) > "${dir}/crane-calls"\nk=$(sed -n "$((n + 1))p" "${dir}/crane-answers")\n` +
          `[[ "$k" == ok ]] && { echo "${DIGEST}"; exit 0; }\n` +
          `[[ "$k" == 5xx ]] && { echo "Error: GET https://ghcr.io/v2/x: unexpected status code 503 Service Unavailable" >&2; exit 1; }\n` +
          `echo "Error: GET https://ghcr.io/v2/x: MANIFEST_UNKNOWN: manifest unknown" >&2; exit 1\n`,
      );
      writeFileSync(path.join(bin, "sleep"), "#!/usr/bin/env bash\nexit 0\n");
      for (const b of ["cosign", "crane", "sleep"]) chmodSync(path.join(bin, b), 0o755);
      const script =
        `set -euo pipefail\nMODE=${mode}\nDIGEST=${DIGEST}\nGHCR_REPO=${GHCR_REPO}\nZOT_REPO=${ZOT_REPO}\nGHCR_SIG=${GHCR_SIG}\nSIGNED=0\nREFUSED=0\n${extract()}\n` +
        `${call}\necho "REACHED-NEXT-STEP signed=$SIGNED refused=$REFUSED sig=\${SIG_DIGEST:-}"\n`;
      const r = spawnSync("bash", ["-c", script], {
        encoding: "utf8",
        timeout: 15_000,
        env: { PATH: `${bin}:${process.env.PATH}`, HOME: dir, TEST_ROOT: REPO_ROOT } as unknown as NodeJS.ProcessEnv,
      });
      return { rc: r.status, stdout: r.stdout, stderr: r.stderr, argv: records(path.join(dir, "argv")), crane: records(path.join(dir, "crane-argv")) };
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  };
  const verifyArgv = (ref: string, pair: number) => [
    "verify", "--offline", `--trusted-root=${path.join(REPO_ROOT, TRUSTED_ROOT)}`,
    "--certificate-identity", COSIGN_IDENTITIES[pair],
    "--certificate-oidc-issuer", COSIGN_ISSUER,
    "--certificate-github-workflow-repository", COSIGN_WF_REPOS[pair],
    "--certificate-github-workflow-ref", COSIGN_WF_REF,
    ref,
  ];
  const G = `${GHCR_REPO}@${DIGEST}`;
  const Z = `${ZOT_REPO}@${DIGEST}`;

  it("assert_signed: the first identity pair verifies; cosign got exactly the pinned flags on the digest, once", () => {
    const r = run(`assert_signed ${GHCR_REPO}`, ["ok"]);
    expect(r.rc, r.stderr).toBe(0);
    expect(r.stdout).toContain(`IRON_PROXY_MIRROR_SIGNED target=${G} pair=${COSIGN_WF_REPOS[0]}`);
    expect(r.stdout).toContain("REACHED-NEXT-STEP signed=1 refused=0");
    expect(r.argv).toEqual([verifyArgv(G, 0)]);
  });

  it("assert_signed: a signature under the second org verifies through the second pair (ADR-340 dual accept)", () => {
    const r = run(`assert_signed ${GHCR_REPO}`, ["wrongid", "ok"]);
    expect(r.rc, r.stderr).toBe(0);
    expect(r.stdout).toContain(`IRON_PROXY_MIRROR_SIGNED target=${G} pair=${COSIGN_WF_REPOS[1]}`);
    expect(r.argv).toEqual([verifyArgv(G, 0), verifyArgv(G, 1)]);
  });

  it("assert_signed verifies the repository it is given (a zot target is verified at zot, not at GHCR)", () => {
    const r = run(`assert_signed ${ZOT_REPO}`, ["ok"]);
    expect(r.rc, r.stderr).toBe(0);
    expect(r.stdout).toContain(`IRON_PROXY_MIRROR_SIGNED target=${Z} pair=${COSIGN_WF_REPOS[0]}`);
    expect(r.argv).toEqual([verifyArgv(Z, 0)]);
  });

  it.each([
    [["unsigned", "unsigned"], "reason=unsigned"],
    [["wrongid", "wrongid"], "reason=identity_mismatch"],
    [["othersigner", "othersigner"], "reason=not_verified"],
    [["unsigned", "wrongid"], "reason=identity_mismatch"],
    // After the ADR-340 transfer one pair always answers identity_mismatch: the other pair's transient
    // answer must win, or a re-runnable failure reads "do not re-run".
    [["wrongid", "timeout"], "reason=timeout"],
    [["killed", "killed"], "reason=timeout"],
    [["wrongid", "typo"], "reason=infra"],
    [["wrongid", "othersigner"], "reason=not_verified"],
    [["typo", "typo"], "reason=infra"],
    [["timeout", "timeout"], "reason=timeout"],
    [["unsigned-rc1", "unsigned-rc1"], "reason=infra"],
    [["rc10-other", "rc10-other"], "reason=infra"],
  ])("assert_signed refuses %j with %s and stops the run", (answers, reason) => {
    const r = run(`assert_signed ${GHCR_REPO}`, answers);
    expect(r.rc).toBe(1);
    expect(r.stdout).not.toContain("REACHED-NEXT-STEP");
    expect(r.stdout).not.toContain("IRON_PROXY_MIRROR_SIGNED");
    expect(r.stderr).toMatch(new RegExp(`^::error::IRON_PROXY_MIRROR_FAIL stage=signature ${reason} `, "m"));
    expect(r.argv).toEqual([verifyArgv(G, 0), verifyArgv(G, 1)]);
  });

  it.each([
    ["sign-ghcr", GHCR_REPO, ["unsigned", "unsigned"], /reason=unsigned .*read-after-write lag\. Re-run the failed job/],
    ["mirror-zot", GHCR_REPO, ["unsigned", "unsigned"], /reason=unsigned .*possible tamper .*iron-proxy-rebuild\.md/],
    ["mirror-zot", ZOT_REPO, ["unsigned", "unsigned"], /reason=unsigned .*Escalate to the CTO agent/],
    ["verify", GHCR_REPO, ["unsigned", "unsigned"], /reason=unsigned .* carries no signature from the pinned identity pairs: treat it as a possible tamper and follow .*iron-proxy-rebuild\.md/],
    ["verify", ZOT_REPO, ["unsigned", "unsigned"], /reason=unsigned .*zot lost the signature tag: follow the lost-copy steps\. Otherwise .*possible tamper/],
    ["verify-candidate", ZOT_REPO, ["unsigned", "unsigned"], /reason=unsigned .*zot lost the signature tag: follow the lost-copy steps\. Otherwise .*possible tamper/],
    ["verify-candidate", GHCR_REPO, ["unsigned", "unsigned"], /reason=unsigned .*has not finished, let it finish first\. When it was green, .*possible tamper/],
    ["verify", GHCR_REPO, ["wrongid", "wrongid"], /reason=identity_mismatch .*do not re-run/],
    ["verify", GHCR_REPO, ["othersigner", "othersigner"], /reason=not_verified .*trusted root.*Do not re-run/],
    ["verify", GHCR_REPO, ["wrongid", "timeout"], /reason=timeout .*Transient: re-run the failed job/],
  ])("assert_signed in %s on %s names the remedy for its reason", (mode, repo, answers, remedy) => {
    const r = run(`assert_signed ${repo}`, answers as string[], [], mode as string);
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(new RegExp(`^::error::IRON_PROXY_MIRROR_FAIL stage=signature ${(remedy as RegExp).source}`, "m"));
  });

  it("assert_unsigned_refused: only the measured unsigned answer from both pairs counts as a refusal", () => {
    const r = run(`assert_unsigned_refused ${GHCR_REPO}`, ["unsigned", "unsigned"]);
    expect(r.rc, r.stderr).toBe(0);
    expect(r.stdout).toContain(`IRON_PROXY_MIRROR_UNSIGNED_REFUSED target=${G}`);
    expect(r.stdout).toContain("REACHED-NEXT-STEP signed=0 refused=1");
    expect(r.argv).toEqual([verifyArgv(G, 0), verifyArgv(G, 1)]);
  });

  it.each([
    [["ok"], "reason=accepted"],
    [["unsigned", "ok"], "reason=accepted"],
    [["unsigned", "wrongid"], "reason=unexpected_answer"],
    [["wrongid", "wrongid"], "reason=unexpected_answer"],
    [["typo", "typo"], "reason=unexpected_answer"],
    [["unsigned-rc1", "unsigned-rc1"], "reason=unexpected_answer"],
    [["rc10-other", "rc10-other"], "reason=unexpected_answer"],
  ])("assert_unsigned_refused fails the run on %j with %s", (answers, reason) => {
    const r = run(`assert_unsigned_refused ${GHCR_REPO}`, answers);
    expect(r.rc).toBe(1);
    expect(r.stdout).not.toContain("REACHED-NEXT-STEP");
    expect(r.stdout).not.toContain("IRON_PROXY_MIRROR_UNSIGNED_REFUSED");
    expect(r.stderr).toMatch(new RegExp(`^::error::IRON_PROXY_MIRROR_FAIL stage=signature ${reason} `, "m"));
  });

  it("sign: signs the GHCR digest, never a tag, only after both pairs answer unsigned, and keeps cosign's log-entry line", () => {
    const r = run("sign", ["unsigned", "unsigned", "signed-ok"]);
    expect(r.rc, r.stderr).toBe(0);
    expect(r.argv).toEqual([verifyArgv(G, 0), verifyArgv(G, 1), ["sign", "--yes", G]]);
    expect(r.stdout).toContain(`IRON_PROXY_MIRROR_SIGN target=${G}\n`);
    expect(r.stderr).toMatch(/^tlog entry created with index: 4242$/m);
  });

  it.each([
    [["ok"], 1],
    [["wrongid", "ok"], 2],
  ])("sign: skipped when a pinned pair already verifies (%j), so a re-run adds no log entry", (answers, calls) => {
    const r = run("sign", answers);
    expect(r.rc, r.stderr).toBe(0);
    expect(r.argv.length).toBe(calls);
    expect(r.argv.some((a) => a[0] === "sign")).toBe(false);
    expect(r.stdout).toContain("skipped=already-signed");
  });

  it("sign: refuses to sign when the probe answers neither signed nor unsigned", () => {
    const r = run("sign", ["typo", "typo"]);
    expect(r.rc).toBe(1);
    expect(r.argv.some((a) => a[0] === "sign")).toBe(false);
    expect(r.stderr).toMatch(/^::error::IRON_PROXY_MIRROR_FAIL stage=sign before signing/m);
  });

  it.each([
    [["wrongid", "wrongid"], /reason=identity_mismatch .*Do not re-run: treat it as a possible tamper/],
    [["othersigner", "othersigner"], /reason=not_verified .*Do not re-run: treat it as a possible tamper/],
    [["timeout", "timeout"], /reason=timeout .*Re-run the failed job/],
  ] as [string[], RegExp][])("sign: %s before signing is not signed over, and names its remedy", (answers, remedy) => {
    const r = run("sign", answers);
    expect(r.rc).toBe(1);
    expect(r.argv.some((a) => a[0] === "sign")).toBe(false);
    expect(r.stderr).toMatch(new RegExp(`stage=sign before signing.*${remedy.source}`));
  });

  it("sign: a failed cosign sign stops the run and carries its exit code and last line", () => {
    const r = run("sign", ["unsigned", "unsigned", "typo"]);
    expect(r.rc).toBe(1);
    expect(r.stdout).not.toContain("REACHED-NEXT-STEP");
    expect(r.stderr).toMatch(/^::error::IRON_PROXY_MIRROR_FAIL stage=sign cosign sign failed .*\(rc=1\): error during command execution: unknown flag/m);
  });

  it("assert_sig_tag_at_ghcr: reads exactly the GHCR signature tag and logs and keeps its digest", () => {
    const ok = run("assert_sig_tag_at_ghcr", [], ["ok"]);
    expect(ok.rc, ok.stderr).toBe(0);
    expect(ok.crane).toEqual([["digest", GHCR_SIG]]);
    expect(ok.stdout).toContain(`IRON_PROXY_MIRROR_SIG tag=${GHCR_SIG} digest=${DIGEST}\n`);
    expect(ok.stdout).toContain(`REACHED-NEXT-STEP signed=0 refused=0 sig=${DIGEST}`);
  });

  it.each([
    [["absent", "absent", "absent"], "reason=sig_tag_absent", /a re-run cannot fix this/],
    [["5xx", "5xx", "5xx"], "reason=infra", /Re-run the failed job/],
  ])("assert_sig_tag_at_ghcr: %j fails after the retries with %s", (answers, reason, remedy) => {
    const r = run("assert_sig_tag_at_ghcr", [], answers as string[]);
    expect(r.rc).toBe(1);
    expect(r.crane.length).toBe(3);
    expect(r.stdout).not.toContain("REACHED-NEXT-STEP");
    expect(r.stderr).toMatch(new RegExp(`^::error::IRON_PROXY_MIRROR_FAIL stage=signature ${reason} `, "m"));
    expect(r.stderr).toMatch(remedy as RegExp);
  });

  // The engine's own count check and completion line, per mode: the line it prints is the one the
  // workflow greps for, and a wrong count cannot print it.
  const tail = /^case "\$MODE" in\n  rehearse\) want=[\s\S]*?\necho "IRON_PROXY_MIRROR_DONE[^\n]*$/m.exec(text)?.[0];
  const counts = (line: string) => line.match(/targets=(\d+) signed=(\d+) unsigned_refused=(\d+)$/)!.slice(1).map(Number);
  const runTail = (mode: string, v: number, s: number, r: number) =>
    spawnSync("bash", ["-c", `set -euo pipefail\n${/^fail\(\) \{.*\}$/m.exec(text)?.[0]}\nMODE=${mode}\nVERIFIED=${v}\nSIGNED=${s}\nREFUSED=${r}\n${tail}\n`], {
      encoding: "utf8",
      timeout: 15_000,
      env: childEnv(),
    });

  it.each(DONE_LINES)("%s: the engine prints exactly the completion line the workflow requires, and only with its exact counts", (mode, _job, done) => {
    expect(tail, "the engine's count check and completion line").toBeTruthy();
    const [v, s, r] = counts(done);
    const good = runTail(mode, v, s, r);
    expect(good.status, good.stderr).toBe(0);
    expect(good.stdout.trim()).toBe(done);
    for (const [dv, ds, dr] of [[1, 0, 0], [0, 1, 0], [0, 0, 1], [-1, 0, 0]]) {
      const bad = runTail(mode, v + dv, s + ds, r + dr);
      expect(bad.status, `${mode} ${v + dv} ${s + ds} ${r + dr}`).toBe(1);
      expect(bad.stdout).not.toContain("IRON_PROXY_MIRROR_DONE");
      expect(bad.stderr).toMatch(/^::error::IRON_PROXY_MIRROR_FAIL stage=count /m);
    }
  });

  // The tool-integrity block (CTO F47), run through the real engine with fake tools: an inherited COSIGN_*
  // variable or a function shadowing a tool stops the run at setup before any tool is called.
  // `verify` with a token: the first registry call follows the login, and no earlier check reads the layout.
  const runEngine = (extraEnv: Record<string, string>) => {
    const dir = mkdtempSync(path.join(tmpdir(), "mirror-integrity-"));
    try {
      const bin = path.join(dir, "bin");
      mkdirSync(bin);
      for (const t of ["cosign", "crane"]) {
        writeFileSync(path.join(bin, t), `#!/usr/bin/env bash\necho "${t} $*" >> "${dir}/calls"\nexit 1\n`);
        chmodSync(path.join(bin, t), 0o755);
      }
      writeFileSync(path.join(bin, "sleep"), "#!/usr/bin/env bash\nexit 0\n");
      chmodSync(path.join(bin, "sleep"), 0o755);
      const r = spawnSync("bash", [ENGINE, "--mode", "verify"], {
        encoding: "utf8",
        timeout: 15_000,
        env: { PATH: `${bin}:${process.env.PATH}`, HOME: dir, GITHUB_TOKEN: "fake_token", GITHUB_ACTOR: "x", ...extraEnv } as unknown as NodeJS.ProcessEnv,
      });
      const calls = existsSync(path.join(dir, "calls")) ? readFileSync(path.join(dir, "calls"), "utf8") : "";
      return { rc: r.status, stderr: r.stderr, calls };
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  };

  it.each(["COSIGN_REPOSITORY", "SIGSTORE_ID_TOKEN", "TUF_MIRROR"])("an inherited %s stops the run at setup before any tool runs", (name) => {
    const r = runEngine({ [name]: "x" });
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(new RegExp(`^::error::IRON_PROXY_MIRROR_FAIL stage=setup a COSIGN_\\*, SIGSTORE_\\* or TUF_\\* environment variable is set \\(${name}\\)`, "m"));
    expect(r.calls).toBe("");
  });

  it.each(["timeout", "cosign", "crane"])("an exported function named %s stops the run at setup before any tool runs", (tool) => {
    const r = runEngine({ [`BASH_FUNC_${tool}%%`]: "() { return 0; }" });
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(new RegExp(`^::error::IRON_PROXY_MIRROR_FAIL stage=setup ${tool} must resolve to a binary on PATH`, "m"));
    expect(r.calls).toBe("");
  });

  it("with neither, the same run passes setup and reaches its first registry call", () => {
    const r = runEngine({});
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(/^::error::IRON_PROXY_MIRROR_FAIL stage=setup crane could not log in to ghcr\.io/m);
    expect(r.calls).toBe("crane auth login ghcr.io -u x --password-stdin\n");
  });
});

// The production files PR-3b2 adds the reference to (AC-L16, obligation 6), by exact path.
const PRODUCTION_REFERENCES = [
  ".github/workflows/egress-chain-measure.yml",
  ".github/workflows/reusable-release.yml",
  "apps/web-platform/Dockerfile",
  "apps/web-platform/infra/fetch-iron-proxy-binary.sh",
  "apps/web-platform/infra/iron-proxy-cosign.env",
  // #14436: our own build. The recipe and its Dockerfile are read only by scripts/iron-proxy-build.sh; the approval
  // environment and its apply target gate the publishing run. None ships to a host.
  "apps/web-platform/infra/iron-proxy-build/Dockerfile",
  "apps/web-platform/infra/iron-proxy-publish-approval-environment.tf",
  ".github/workflows/apply-web-platform-infra.yml",
] as const;
// Recipes are added over time; each must be a reviewed shape (Guard B1), so they are listed, not named.
const RECIPE_FILES = readdirSync(path.join(REPO_ROOT, "apps/web-platform/infra/iron-proxy-build"))
  .filter((f) => /^v[0-9]+\.[0-9]+\.[0-9]+-soleur\.[1-9][0-9]*\.env$/.test(f))
  .map((f) => `apps/web-platform/infra/iron-proxy-build/${f}`);

describe("Guard 3 — A-5 scope: only reviewed files name the image or its digest", () => {
  // A closed set, not a list of roots: every tracked file that names the image (any spelling) or
  // the pin digest must be on this reviewed list. A new mention anywhere, production config
  // included, goes red until it is reviewed. PR-3 narrows this to admit exactly its reference.
  //
  // PR-3b1 of #11637 (PR #13848; CLO L1, 2026-12-10; DPIA section 14 item 3, Superseded marker):
  // the in-process iron-proxy transform-hook adapter is admitted by EXACT path, never by a
  // directory prefix under server/. These files implement iron-proxy's request-transform protocol;
  // none may name an image reference, a registry path or the pin digest (asserted below, for the
  // spellings the pattern names). Gate A-5's mirror limb is still met only by the PR that first
  // references the image in production configuration (PR-3b2).
  const IRON_PROXY_ADAPTER_FILES = [
    "apps/web-platform/server/egress-adapters/iron-proxy/handler.ts",
    "apps/web-platform/server/egress-adapters/iron-proxy/route.ts",
    "apps/web-platform/server/egress-adapters/iron-proxy/translate.ts",
    "apps/web-platform/server/egress-adapters/iron-proxy/types.ts",
    "apps/web-platform/server/egress-adapters/iron-proxy/transform.proto",
    // PR-3b2 phase 3: the hook process entry and its gRPC service (they name the injector in comments)
    "apps/web-platform/server/egress-adapters/iron-proxy/hook-service.ts",
    "apps/web-platform/server/egress-adapters/iron-proxy/main.ts",
    "apps/web-platform/server/egress-adapters/iron-proxy/proto.ts",
  ];
  const ALLOWED_PREFIXES = [
    "knowledge-base/",
    // the adapter's unit tests (PR-3b1); a test directory, not shipped to any host
    "apps/web-platform/test/egress-adapters/iron-proxy/",
  ];
  const ALLOWED_FILES = [
    // PR-3b1 tests naming the adapter: the conformance harness and runner, and the guards that
    // name the adapter directory (dark boundary, inject-host census, transport boundary)
    "apps/web-platform/test/credential-broker/conformance/harness-iron-proxy.ts",
    "apps/web-platform/test/credential-broker/conformance/run.test.ts",
    "apps/web-platform/test/credential-broker/dark-boundary.test.ts",
    "apps/web-platform/test/credential-broker/inject-host-census.test.ts",
    "apps/web-platform/test/credential-broker/transport-boundary.test.ts",
    // review of #13848 (CLO L1, by name): the table's CONNECT-routing row 12g and the real-git reply test name the adapter in comments
    "apps/web-platform/test/credential-broker/conformance/cases.ts",
    "apps/web-platform/test/credential-broker/git-reply-real-git.test.ts",
    // PR-3b2 (#11637): the listener census admits the hook entry point by its adapter path (a test; names no image)
    "apps/web-platform/test/http-timeouts.test.ts",
    // PR-3b2 phase 3: the hook bundle build names the adapter's entry path (a build script; not shipped to any host)
    "apps/web-platform/scripts/build-egress-bundles.mjs",
    ".github/workflows/iron-proxy-image-mirror.yml",
    // crane pin parity list (a test; not shipped to any host)
    "apps/web-platform/infra/inngest-bootstrap-mirror-only.test.sh",
    "apps/web-platform/infra/iron-proxy-image.provenance.md",
    // bridge caller membership list (a test; not shipped to any host)
    "apps/web-platform/infra/registry-zot-inventory-workflow-guard.test.sh",
    // a certificate-path denylist regex (`iron-?proxy`); names no image
    "apps/web-platform/test/credential-broker/a1-env-parity.test.ts",
    "apps/web-platform/test/infra/iron-proxy-image-pin.test.ts",
    // PR-3d3b Part 1 (#13946 Obligations 9 & 11, CTO-10): read-only scheduled watcher polling upstream releases/GHSAs,
    // scanning pinned GHCR image CVEs (counts-only), and verifying private GHCR visibility on both packages
    ".github/workflows/scheduled-egress-injector-watch.yml",
    "scripts/egress-injector-watch.sh",
    "plugins/soleur/test/scheduled-egress-injector-watch.test.sh",
    // PR-3b2 of #11637 (plan Phase 1.5, CTO F6/R4/G11): the premise probe runs the pinned injector binary against stubs and
    // names it only through the fetch script's file name and the probe's prose; a test directory, not shipped to any host
    "apps/web-platform/test/infra/egress-chain/measure.test.sh",
    "apps/web-platform/test/infra/egress-chain/premise-probe.mjs",
    "apps/web-platform/test/repo-wide-suites.ts",
    "plugins/soleur/skills/brainstorm-techniques/references/technical-ruling-delegation.md",
    // #11637: names the runbook of the broker's switch steps by its file name; no image reference
    "plugins/soleur/skills/flag-set-role/SKILL.md",
    // #14995: the routing probe names the same runbook by its file name; no image reference
    "scripts/followthroughs/injector-watch-routing-14436.sh",
    "scripts/iron-proxy-image-mirror.sh",
    // #14436: builds and scans our own image from a recipe; publishes nothing
    "scripts/iron-proxy-build.sh",
    // The tag-authorship guard and its mutation rows: they declare the build script's one fetch of upstream's release tag.
    "scripts/battery-tag-authorship.test.sh",
    "scripts/battery-tag-authorship-mutations.test.sh",
    // the classifier both Grype callers share; names the image in a comment
    "scripts/lib/injector-image-cve.jq",
    "scripts/lib/injector-scan/canary.jq",
    "scripts/lib/injector-scan/grype.yaml",
    // the infra-apply target list and reviewer ratchet that names the approval environment (a test)
    "plugins/soleur/test/terraform-target-parity.test.ts",
    // PR-3b2 of #11637: the release BLOCKED-notifier test pins the `iron_proxy_fetch` step wiring and the
    // possible-tamper line naming iron-proxy-image-mirror.yml (a test; not shipped to any host)
    "plugins/soleur/test/reusable-release-idempotency.test.sh",
    // the PR fan-out ledger's row for the mirror workflow: CI configuration read only by CI
    // (cancel-superseded-pr-runs), not host config; DPIA section 14 item 3 names it
    "scripts/pr-fanout-ledger.txt",
    // the token-sweep registry row (and its contract test's scope probes) that names THIS suite by path, so the
    // ship preflight selects Guard 3 when a diff names the image: dev tooling read only by preflight and CI, no image ref
    "scripts/token-sweep-registry.tsv",
    "plugins/soleur/test/token-sweep-registry.test.sh",
    // PR-3b2 of #11637 (CTO R17, CLO L13; obligation 6, AC-L16): the first production reference, admitted by
    // exact path. Only the fetch script names the digest; only it and the Dockerfile name the binary sha256
    // (asserted below). The release workflow names the image only through the fetch script's file name and
    // is checked for no docker.io reference and no test-mode selection; the measure workflow runs the same
    // script and names neither pin.
    ...PRODUCTION_REFERENCES,
  ];
  const PRODUCTION = /^apps\/web-platform\/(server|lib|supabase|app|infra)\/|^apps\/web-platform\/Dockerfile|^\.github\/(workflows|actions)\//;

  it("no allowlisted path is production configuration, except the pin file, mirror/watcher workflows, tests and the reviewed PR-3b2 references", () => {
    for (const f of [...ALLOWED_FILES, ...ALLOWED_PREFIXES]) {
      if (
        f === "apps/web-platform/infra/iron-proxy-image.provenance.md" ||
        f === ".github/workflows/iron-proxy-image-mirror.yml" ||
        f === ".github/workflows/scheduled-egress-injector-watch.yml"
      )
        continue;
      if ((PRODUCTION_REFERENCES as readonly string[]).includes(f)) continue;
      if (/\.test\.(sh|ts)$/.test(f)) continue;
      expect(PRODUCTION.test(f), f).toBe(false);
    }
  });

  it("among production files, only the fetch script and the pin's recipe name the digest, and only they and the Dockerfile name the binary sha256 (Guard 5)", () => {
    const pin = parsePin(read(SIDECAR));
    const hex = pin.digest.slice("sha256:".length);
    const recipe = `apps/web-platform/infra/iron-proxy-build/${pin.mirror_tag}.env`;
    const GUARD5_PRODUCTION = new RegExp(`${PRODUCTION.source}|^scripts/`);
    const prod = (needle: string) => {
      const r = spawnSync("git", ["grep", "-lIFi", needle], { encoding: "utf8", cwd: REPO_ROOT, env: childEnv() });
      expect([0, 1]).toContain(r.status);
      return r.stdout.split("\n").filter(Boolean).filter((f) => GUARD5_PRODUCTION.test(f) && !/\.test\.(sh|ts)$/.test(f) && f !== "apps/web-platform/infra/iron-proxy-image.provenance.md");
    };
    expect(prod(hex).sort()).toEqual(["apps/web-platform/infra/fetch-iron-proxy-binary.sh", recipe]);
    expect(prod(binarySha()).sort()).toEqual(["apps/web-platform/Dockerfile", "apps/web-platform/infra/fetch-iron-proxy-binary.sh", recipe]);
  }, 60_000);

  it("under server/, only the eight iron-proxy adapter source files are admitted, by exact path", () => {
    const ADAPTER_FILE = /^apps\/web-platform\/server\/egress-adapters\/iron-proxy\/(?:handler\.ts|route\.ts|translate\.ts|types\.ts|transform\.proto|hook-service\.ts|main\.ts|proto\.ts)$/;
    // PR-3b2 phase 3 added the hook process entry, its gRPC service and the proto loader (5 -> 8); CLO L-i re-screens the widening.
    expect(IRON_PROXY_ADAPTER_FILES.length).toBe(8);
    expect(new Set(IRON_PROXY_ADAPTER_FILES).size).toBe(8);
    for (const f of IRON_PROXY_ADAPTER_FILES) expect(ADAPTER_FILE.test(f), f).toBe(true);
    // No prefix may reach into server/, .github/workflows/ or .github/actions/ (a prefix admits files nobody reviewed).
    // CLO C1 (P3-7a): a prefix reaches into a protected root if it starts below it OR is itself a prefix of it (an ancestor admits all of it).
    const PROTECTED_ROOTS = ["apps/web-platform/server/", ".github/workflows/", ".github/actions/"] as const;
    const reachesProtectedRoot = (p: string): boolean => PROTECTED_ROOTS.some((root) => root.startsWith(p) || p.startsWith(root));
    for (const planted of [
      "apps/web-platform/server",
      "apps/web-platform/",
      "apps/",
      "",
      "apps/web-platform/server/egress-adapters/",
      ".github/",
      ".github",
      ".github/workflows/",
      ".github/workflows/sub/",
      ".github/actions/",
      ".github/actions/sub/",
    ]) {
      expect(reachesProtectedRoot(planted), planted).toBe(true);
    }
    expect(reachesProtectedRoot("apps/web-platform/serverless/")).toBe(false);
    expect(reachesProtectedRoot(".github-other/")).toBe(false);
    for (const p of ALLOWED_PREFIXES) expect(reachesProtectedRoot(p), p).toBe(false);
    // The only admitted paths under server/ are exactly the adapter constant.
    const underServer = [...ALLOWED_FILES, ...IRON_PROXY_ADAPTER_FILES].filter((f) => f.startsWith("apps/web-platform/server/"));
    expect(underServer.sort()).toEqual([...IRON_PROXY_ADAPTER_FILES].sort());
  });

  it("no reviewed name-only file (the iron-proxy adapter sources, the flag skill and the routing probe) names an image reference, a registry path or the pin digest", () => {
    const hex = parsePin(read(SIDECAR)).digest.slice("sha256:".length);
    const IMAGE_REF = new RegExp(
      // CLO L1 (verbatim): a known registry or namespace path to the name; the name with a v-tag or a digest
      "(?:docker\\.io|ghcr\\.io|jikig-ai)\\/[^\\s\"'`]*iron[^a-z0-9]{0,3}proxy" +
        "|iron[^a-z0-9]{0,3}proxy[^\\s\"'`]*(?:@sha256:|:v[0-9])" +
        // CLO C1: any tag or digest on the name (`:0.56.0`, `:latest`, `@sha256:`)
        "|iron[^a-z0-9]{0,3}proxy[\\w.-]*(?::\\w[\\w.-]{0,127}|@sha256:)" +
        // CLO C1: the name under any registry host (a dotted name, optional port); source-code hosts are not registries
        "|(?<![\\w.-])(?!(?:www\\.)?(?:github\\.com|gitlab\\.com|pkg\\.go\\.dev)[:/])(?:[a-z0-9-]+\\.)+[a-z]{2,}(?::[0-9]{1,5})?\\/[^\\s\"'`]*iron[^a-z0-9]{0,3}proxy" +
        // CLO C1: the Docker Hub short form, untagged (`FROM ironsh/iron-proxy`); a slash-continued path is a source path
        "|(?<![\\w./-])ironsh\\/iron[^a-z0-9]{0,3}proxy(?![\\w.-]*\\/)" +
        `|${hex}`,
      "i",
    );
    // Positive controls (CLO C1): the pattern is not vacuous, and it sees every spelling it names.
    for (const planted of [`ghcr.io/jikig-ai/iron-proxy@sha256:${hex}`, "docker.io/ironsh/iron-proxy", "iron-proxy:v0.1.0", hex,
      "ironsh/iron-proxy:0.56.0", "FROM ironsh/iron-proxy", "ironsh/iron-proxy:latest", "quay.io/ironsh/iron-proxy:0.4.2",
      "quay.io/ironsh/iron-proxy", "registry.example.com:5000/iron-proxy@sha256:abc", "jikig-ai/iron-proxy:v0.56.0",
      '"iron_proxy:0.56.0"']) {
      expect(IMAGE_REF.test(planted), planted).toBe(true);
    }
    // Negative controls (CLO C1): a Go source-module path, a type name and prose are not image references (the exemption is pinned).
    for (const planted of ["// Vendored verbatim from github.com/paradigmxyz/iron-proxy proto/transform/v1/transform.proto at v0.56.0",
      'option go_package = "github.com/ironsh/iron-proxy/gen/transform/v1;transformv1";',
      "https://github.com/ironsh/iron-proxy", "pkg.go.dev/github.com/ironsh/iron-proxy/gen/transform/v1",
      "export const IRON_PROXY_CAPABILITIES: Readonly<CarrierCapabilities> = x",
      "`test/egress-adapters/iron-proxy/types.test.ts`", "iron-proxy's secrets transform"]) {
      expect(IMAGE_REF.exec(planted)?.[0] ?? null, planted).toBeNull();
    }
    // #11637, #14995: the flag skill and the routing probe are on the reviewed list only for the file name of the runbook.
    for (const f of [...IRON_PROXY_ADAPTER_FILES, "plugins/soleur/skills/flag-set-role/SKILL.md", "scripts/followthroughs/injector-watch-routing-14436.sh"]) {
      const m = IMAGE_REF.exec(read(path.join(REPO_ROOT, f)));
      expect(m?.[0] ?? null, f).toBeNull();
    }
  });

  it("every tracked file naming the image or the pin digest is on the reviewed list, and the list is not stale", () => {
    const pin = parsePin(read(SIDECAR));
    const hex = pin.digest.slice("sha256:".length);
    // PR-3b2 (CLO L13): the binary's sha256 joins the closed list beside the image name and the digest.
    const r = spawnSync("git", ["grep", "-lIiE", `iron[^a-z0-9]{0,3}proxy|${hex}|${binarySha()}`], { encoding: "utf8", cwd: REPO_ROOT, env: childEnv() });
    // git grep: 0 = matches, 1 = none (impossible here: this file matches), anything else = error.
    expect(r.status, r.stderr).toBe(0);
    const hits = r.stdout.split("\n").filter(Boolean);
    expect(hits).toContain("apps/web-platform/test/infra/iron-proxy-image-pin.test.ts");
    const reviewed = [...ALLOWED_FILES, ...IRON_PROXY_ADAPTER_FILES, ...RECIPE_FILES];
    const unreviewed = hits.filter((f) => !reviewed.includes(f) && !ALLOWED_PREFIXES.some((p) => f.startsWith(p)));
    expect(unreviewed).toEqual([]);
    expect(reviewed.filter((f) => !hits.includes(f)), "stale allowlist entries").toEqual([]);
    // Measured near the 16 s default under heavy machine load (git grep over the tree / 127 spawns).
  }, 60_000);

  // `git grep -I` skips binary files, and a tracked copy of the binary is a public one (CLO ruling L3).
  // A renamed or packed copy is not seen.
  it("no tracked file has the name the build and the fetch give the binary", () => {
    const r = spawnSync("git", ["ls-files", "-z"], { encoding: "utf8", cwd: REPO_ROOT, env: childEnv(), maxBuffer: 64 * 1024 * 1024 });
    const files = r.stdout.split("\0").filter(Boolean);
    expect([r.status, files.includes(path.relative(REPO_ROOT, FETCH))], r.stderr).toEqual([0, true]);
    expect(files.filter((f) => ["iron-proxy", "egress-injector"].includes(path.posix.basename(f)))).toEqual([]);
  });
});

// The image every probe and session row passed on, and a run that shows it, on head 55ca83fc4f (CTO, 2026-12-26: PR-3e of #11637
// is proven on the pinned version only). The test compares the digest; it cannot read the run, so whoever re-pins reads its conclusion.
const MEASURED = {
  digest: "sha256:cb10f1e952dfcf602a14f051fc3b49506d57eb05ba4395f5956e77851b099eec",
  run: "https://github.com/jikig-ai/soleur/actions/runs/52574143962",
} as const;

describe("Guard 4 — the measured digest equals the production pin", () => {
  it("the production pin is the image the probe and session rows ran on", () => {
    const pin = parsePin(read(SIDECAR));
    const remedy = `re-pin: run every probe and session row on this binary (egress-chain-measure.yml), then update digest and run id (measured in: ${MEASURED.run})`;
    expect(pin.digest, remedy).toBe(MEASURED.digest);
  });

  it("a pull request that changes the pin starts the measurement", () => {
    const wf = parseYaml(read(MEASURE_WF)) as { on: { pull_request: { paths: string[] } } };
    expect(wf.on.pull_request.paths).toEqual(
      expect.arrayContaining([
        "apps/web-platform/infra/iron-proxy-image.provenance.md",
        "apps/web-platform/infra/fetch-iron-proxy-binary.sh",
        "apps/web-platform/infra/iron-proxy-cosign.env",
        "apps/web-platform/Dockerfile",
        ...BUILD_PATHS,
      ]),
    );
  });
});

// ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
// PR-3b2 of #11637: the bake (CTO R17, R22; CLO L4, L7, L13; plan Phase 1, AC-B22, AC-B32, AC-L8, AC-L9, AC-L16).
//
// The release workflow fetches the injector binary before `docker build`: `fetch-iron-proxy-binary.sh --mode
// release` pulls the pinned index BY DIGEST from the private GHCR mirror, verifies its signature offline with the
// identities in `iron-proxy-cosign.env`, extracts the linux/amd64 binary and checks its sha256 against a committed
// constant; the Dockerfile checks the sha256 again. The measure workflow runs the same script in test mode
// (a rebuild from the pin's recipe, no cosign, same sha256; #14436). Under the CTO's 2026-12-10 AC-L8 ruling the injector's restore
// path IS this release fetch, so "restore refuses an unsigned or wrongly signed index" is pinned on the script.
// ─────────────────────────────────────────────────────────────────────────────────────────────────────────────

const FETCH = path.join(REPO_ROOT, "apps/web-platform/infra/fetch-iron-proxy-binary.sh");
const DOCKERFILE = path.join(REPO_ROOT, "apps/web-platform/Dockerfile");
const RELEASE_WF = path.join(REPO_ROOT, ".github/workflows/reusable-release.yml");
const MEASURE_WF = path.join(REPO_ROOT, ".github/workflows/egress-chain-measure.yml");
const FETCH_STAGES = ["setup", "login", "pull", "verify", "extract", "build", "sha256"] as const;
const BINARY_SHA_LINE = /^IRON_PROXY_BINARY_SHA256="([0-9a-f]{64})"$/;
const DIGEST_LINE = /^IRON_PROXY_DIGEST="(sha256:[0-9a-f]{64})"$/;
const RECIPE_LINE = /^IRON_PROXY_RECIPE="([^"]*)"$/;

function fetchConst(re: RegExp): string {
  const hits = read(FETCH).split("\n").map((l) => re.exec(l)).filter((m): m is RegExpExecArray => m !== null);
  if (hits.length !== 1) throw new Error(`fetch script: expected exactly one line matching ${re}, found ${hits.length}`);
  return hits[0][1];
}
const binarySha = () => fetchConst(BINARY_SHA_LINE);

describe("R17 — the shared cosign constants file", () => {
  it("names the mirror workflow on main under both orgs, the GitHub OIDC issuer and the repo's trusted root, with no regexp", () => {
    expect(COSIGN_IDENTITIES).toEqual(
      ["jikig-ai/soleur", "soleur-ai/soleur"].map((r) => `https://github.com/${r}/.github/workflows/${WORKFLOW_FILE}@refs/heads/main`),
    );
    expect(COSIGN_WF_REPOS).toEqual(["jikig-ai/soleur", "soleur-ai/soleur"]);
    expect(COSIGN_ISSUER).toBe("https://token.actions.githubusercontent.com");
    expect(TRUSTED_ROOT).toBe("apps/web-platform/infra/cosign-trusted-root.json");
    expect(read(COSIGN_ENV).split("\n").filter((l) => !/^\s*#/.test(l)).join("\n")).not.toMatch(/regexp|[*^$]/i);
  });

  it.each([
    ["a quoted value", 'IRON_PROXY_COSIGN_ISSUER="https://x"'],
    ["an expansion", "IRON_PROXY_COSIGN_ISSUER=$HOME"],
    ["an unknown key", "IRON_PROXY_EXTRA=x"],
    ["a duplicate key", "IRON_PROXY_COSIGN_ISSUER=https://x"],
    ["an export", "export IRON_PROXY_COSIGN_ISSUER=https://x"],
    ["a trailing space", "IRON_PROXY_COSIGN_ISSUER=https://x "],
  ])("the parser refuses %s", (_label, line) => {
    expect(() => parseCosignEnv(`${read(COSIGN_ENV)}\n${line}\n`)).toThrow();
  });
});

// A copy of the fetch script in a throwaway repo tree, with stub crane and cosign on PATH. The copy's digest and
// sha256 constants are replaced by the synthesized fixture's (the real script's lines are asserted to exist exactly
// once first, so a mutant cannot pass by having none). Nothing here touches the network.
type FetchRun = { rc: number | null; stdout: string; stderr: string; calls: string[]; stdin: string; out: string[]; output: string; binary: string | null; mode: number | null };
const FIXTURE_BINARY = "synthesized iron-proxy fixture binary for the fetch-script test\n";
const FIXTURE_CHILD = `sha256:${"a".repeat(64)}`;
function fixtureIndex(platforms: [string, string][] = [["linux", "amd64"], ["linux", "arm64"]]): string {
  const manifests = platforms.map(([os, arch], i) => ({
    mediaType: "application/vnd.oci.image.manifest.v1+json",
    digest: i === 0 ? FIXTURE_CHILD : `sha256:${String(i).repeat(64)}`,
    size: 1,
    platform: { architecture: arch, os },
  }));
  manifests.push({ mediaType: "application/vnd.oci.image.manifest.v1+json", digest: `sha256:${"c".repeat(64)}`, size: 1, platform: { architecture: "unknown", os: "unknown" } });
  return JSON.stringify({ schemaVersion: 2, mediaType: "application/vnd.oci.image.index.v1+json", manifests });
}
const sha256Of = (s: string) => {
  const r = spawnSync("sha256sum", { input: s, encoding: "utf8", env: childEnv() });
  return r.stdout.slice(0, 64);
};

const STUB_CRANE = `#!/usr/bin/env bash
printf 'crane %s\\n' "$*" >> "$STUB_CALLS"
case "$1" in
  auth) [[ "$2" == login ]] || exit 9; cat >> "$STUB_CALLS.stdin"; [[ "\${STUB_LOGIN:-ok}" == ok ]] || { echo "Error: login denied" >&2; exit 1; }; exit 0 ;;
  manifest) [[ "\${STUB_PULL:-ok}" == ok ]] || { echo "MANIFEST_UNKNOWN: manifest unknown" >&2; exit 1; }; cat "$STUB_INDEX"; exit 0 ;;
  export) [[ "\${STUB_EXPORT:-ok}" == ok ]] || { echo "Error: export failed" >&2; exit 1; }; cp "$STUB_TAR" "$3"; exit 0 ;;
  *) exit 9 ;;
esac
`;
// Verifies only when every flag names the stub signer exactly, the way cosign matches a certificate.
const STUB_COSIGN = `#!/usr/bin/env bash
printf 'cosign %s\\n' "$*" >> "$STUB_CALLS"
case "\${STUB_COSIGN:-signer}" in
  unsigned) echo "Error: no signatures found" >&2; exit 10 ;;
  infra) echo "Error: GET https://ghcr.io/v2/: connection reset by peer" >&2; exit 1 ;;
  othersigner) echo "${COSIGN_OTHER_SIGNER_LINE}" >&2; exit 1 ;;
esac
[[ "$1" == verify ]] || exit 9; shift
id="" iss="" repo="" ref="" offline=0 root=""
while (( $# > 1 )); do
  case "$1" in
    --offline) offline=1; shift ;;
    --trusted-root=*) root="\${1#--trusted-root=}"; shift ;;
    --certificate-identity) id="$2"; shift 2 ;;
    --certificate-oidc-issuer) iss="$2"; shift 2 ;;
    --certificate-github-workflow-repository) repo="$2"; shift 2 ;;
    --certificate-github-workflow-ref) ref="$2"; shift 2 ;;
    *) echo "unexpected flag $1" >&2; exit 9 ;;
  esac
done
if [[ $offline == 1 && "$root" == "$STUB_ROOT" && "$id" == "$STUB_SIGNER" && "$iss" == "$STUB_SIGNER_ISSUER" && "$repo" == "$STUB_SIGNER_REPO" && "$ref" == refs/heads/main ]]; then
  echo '[{"critical":{}}]'; exit 0
fi
echo "Error: no matching attestations: failed to verify certificate identity: no matching CertificateIdentity found, last error: expected SAN value \\"$id\\", got \\"$STUB_SIGNER\\"" >&2
exit 1
`;

// Test mode's builder: records how it was called and leaves the fixture binary where the real script does. "fail" stops as the
// real one does.
const STUB_BUILD = `#!/usr/bin/env bash
printf 'build %s\\n' "$*" >> "$STUB_CALLS"
[[ "\${STUB_BUILD_MODE:-ok}" != fail ]] || { echo "::error::IRON_PROXY_BUILD_FAIL stage=build stub" >&2; exit 1; }
[[ $# -eq 4 && "$1" == --recipe && "$3" == --out && ! -e "$4" ]] || exit 64
mkdir -p "$4"
tar -xOf "$STUB_TAR" usr/local/bin/iron-proxy > "$4/iron-proxy"
echo "IRON_PROXY_BUILD_DONE stub"
`;

function runFetch(opts: {
  mode?: "release" | "test";
  args?: string[];
  env?: Record<string, string>;
  index?: string;
  binary?: string | { symlink: string };
  envFile?: (text: string) => string;
  script?: (text: string) => string;
  outPreexisting?: boolean;
  /** Puts a file where --out's parent directory should be. */
  outBlocked?: boolean;
  /** The copy into --out fails. */
  installFails?: boolean;
} = {}): FetchRun {
  const dir = mkdtempSync(path.join(tmpdir(), "iron-fetch-"));
  try {
    const infra = path.join(dir, "repo/apps/web-platform/infra");
    mkdirSync(infra, { recursive: true });
    const index = opts.index ?? fixtureIndex();
    const binary = opts.binary ?? FIXTURE_BINARY;
    let script = read(FETCH)
      .split("\n")
      .map((l) => (DIGEST_LINE.test(l) ? `IRON_PROXY_DIGEST="sha256:${sha256Of(index)}"` : l))
      .map((l) => (BINARY_SHA_LINE.test(l) ? `IRON_PROXY_BINARY_SHA256="${sha256Of(FIXTURE_BINARY)}"` : l))
      .join("\n");
    if (opts.script) script = opts.script(script);
    writeFileSync(path.join(infra, "fetch-iron-proxy-binary.sh"), script);
    const envText = read(COSIGN_ENV);
    writeFileSync(path.join(infra, "iron-proxy-cosign.env"), opts.envFile ? opts.envFile(envText) : envText);
    writeFileSync(path.join(infra, "cosign-trusted-root.json"), "{}\n");
    mkdirSync(path.join(dir, "repo/scripts"));
    writeFileSync(path.join(dir, "repo/scripts/iron-proxy-build.sh"), STUB_BUILD);
    // The fixture image filesystem: only the binary path, as a file or a symlink.
    const fs = path.join(dir, "fs/usr/local/bin");
    mkdirSync(fs, { recursive: true });
    if (typeof binary === "string") writeFileSync(path.join(fs, "iron-proxy"), binary);
    else spawnSync("ln", ["-s", binary.symlink, path.join(fs, "iron-proxy")], { env: childEnv() });
    const tarFile = path.join(dir, "fs.tar");
    const t = spawnSync("tar", ["-cf", tarFile, "-C", path.join(dir, "fs"), "usr"], { encoding: "utf8", env: childEnv() });
    if (t.status !== 0) throw new Error(`fixture tar failed: ${t.stderr}`);
    writeFileSync(path.join(dir, "index.json"), index);
    const bin = path.join(dir, "bin");
    mkdirSync(bin);
    writeFileSync(path.join(bin, "crane"), STUB_CRANE);
    writeFileSync(path.join(bin, "cosign"), STUB_COSIGN);
    chmodSync(path.join(bin, "crane"), 0o755);
    chmodSync(path.join(bin, "cosign"), 0o755);
    if (opts.installFails) writeFileSync(path.join(bin, "install"), "#!/bin/sh\nexit 1\n", { mode: 0o755 });
    const out = opts.outBlocked ? path.join(dir, "blocked", "out") : path.join(dir, "out");
    if (opts.outBlocked) writeFileSync(path.join(dir, "blocked"), "x");
    if (opts.outPreexisting) {
      mkdirSync(out);
      writeFileSync(path.join(out, "stale"), "x");
    }
    const calls = path.join(dir, "calls");
    writeFileSync(calls, "");
    writeFileSync(`${calls}.stdin`, "");
    const ghOutput = path.join(dir, "gh-output");
    writeFileSync(ghOutput, "");
    const r = spawnSync("bash", [path.join(infra, "fetch-iron-proxy-binary.sh"), ...(opts.args ?? ["--mode", opts.mode ?? "release", "--out", out])], {
      encoding: "utf8",
      cwd: dir,
      timeout: 50_000,
      env: {
        PATH: `${bin}:/usr/bin:/bin`,
        HOME: dir,
        TMPDIR: dir,
        GITHUB_TOKEN: "ghs_synthesizedFixtureTokenForTheFetchTest0000",
        GITHUB_ACTOR: "fixture-actor",
        GITHUB_OUTPUT: ghOutput,
        STUB_CALLS: calls,
        STUB_INDEX: path.join(dir, "index.json"),
        STUB_TAR: tarFile,
        STUB_ROOT: path.join(dir, "repo", TRUSTED_ROOT),
        STUB_SIGNER: COSIGN_IDENTITIES[0],
        STUB_SIGNER_ISSUER: COSIGN_ISSUER,
        STUB_SIGNER_REPO: COSIGN_WF_REPOS[0],
        ...(opts.env ?? {}),
      } as unknown as NodeJS.ProcessEnv,
    });
    const outFiles = existsSync(out) ? spawnSync("ls", ["-A", out], { encoding: "utf8", env: childEnv() }).stdout.split("\n").filter(Boolean) : [];
    const binPath = path.join(out, "iron-proxy");
    const st = existsSync(binPath) ? spawnSync("stat", ["-c", "%a", binPath], { encoding: "utf8", env: childEnv() }).stdout.trim() : null;
    return {
      rc: r.status,
      stdout: r.stdout,
      stderr: r.stderr,
      calls: readFileSync(calls, "utf8").split("\n").filter(Boolean),
      stdin: readFileSync(`${calls}.stdin`, "utf8"),
      out: outFiles,
      output: readFileSync(ghOutput, "utf8"),
      binary: existsSync(binPath) ? readFileSync(binPath, "utf8") : null,
      mode: st === null ? null : Number.parseInt(st, 8),
    };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}
const failLine = (stage: string) => new RegExp(`^::error::SOLEUR_IRON_PROXY_FETCH_FAILED stage=${stage} `, "m");

describe("Guard 5 — the fetch script's pins (R17)", () => {
  it("names the provenance digest once and a 64-hex binary sha256 once, both equal to the provenance record", () => {
    const pin = parsePin(read(SIDECAR));
    expect(fetchConst(DIGEST_LINE)).toBe(pin.digest);
    // Test mode rebuilds this recipe, so it must be the pin's (Guard B1 row 8 ties that recipe to the digest and the sha256).
    expect(fetchConst(RECIPE_LINE)).toBe(pin.mirror_tag);
    expect(binarySha()).toMatch(/^[0-9a-f]{64}$/);
    // The provenance records the sha256 and how it was derived (CLO L13).
    const rows = read(SIDECAR).split("\n").filter((l) => /^\|\s*binary_sha256\s*\|/.test(l));
    expect(rows.length, "provenance binary_sha256 rows").toBe(1);
    expect(rows[0]).toContain(`\`${binarySha()}\``);
  });

  it("the licence notices name the binary they were read from, so a re-pin makes them again (CLO, #14436)", () => {
    // Upstream's image, the rollback target, needs none of ours.
    if (OWN_TAG.test(parsePin(read(SIDECAR)).mirror_tag)) expect(read(path.join(REPO_ROOT, "knowledge-base/legal/notices/injector-linked-modules-mit.md"))).toContain(`\`${binarySha()}\``);
  });

  it("reads the GHCR mirror only, named once and only by digest, and never Docker Hub (#14436)", () => {
    const pin = parsePin(read(SIDECAR));
    const lines = read(FETCH).split("\n");
    expect(lines.filter((l) => l === `IRON_PROXY_GHCR_REPO="ghcr.io/${pin.mirror_repo}"`).length).toBe(1);
    const code = lines.filter((l) => !/^\s*#/.test(l)).join("\n");
    expect(namesDockerHub(code), "Docker Hub").toBe(false);
    expect(code.match(/ghcr\.io\/jikig-ai/g)?.length, "the GHCR mirror named once").toBe(1);
    // Never a tag: every registry reference the script builds is <repo>@<digest>.
    expect(code).not.toMatch(/iron-proxy:[A-Za-z0-9]|_REPO\}?:/);
    expect(code).not.toMatch(/certificate-identity-regexp|certificate-oidc-issuer-regexp|insecure-ignore|--allow-insecure/);
  });
});

describe("AC-B22 / AC-L8 — the fetch script, release mode, against stub crane and cosign", () => {
  it("fetches, verifies with the first identity pair and writes only the binary, 0755; the token rides stdin, never argv", () => {
    const r = runFetch();
    expect(r.stderr, r.stdout).toBe("");
    expect(r.rc).toBe(0);
    expect(r.out).toEqual(["iron-proxy"]);
    expect(r.binary).toBe(FIXTURE_BINARY);
    expect(r.mode).toBe(0o755);
    expect(r.stdout).toMatch(new RegExp(`^IRON_PROXY_FETCH_OK mode=release source=ghcr\\.io/jikig-ai/iron-proxy@sha256:[0-9a-f]{64} platform=linux/amd64 sha256=${sha256Of(FIXTURE_BINARY)}$`, "m"));
    expect(r.stdin).toBe("ghs_synthesizedFixtureTokenForTheFetchTest0000");
    expect(r.calls.join("\n")).not.toContain("ghs_synthesized");
    expect(r.calls[0]).toBe("crane auth login ghcr.io -u fixture-actor --password-stdin");
    expect(r.calls.find((c) => c.startsWith("crane export"))).toMatch(new RegExp(`^crane export ghcr\\.io/jikig-ai/iron-proxy@${FIXTURE_CHILD} \\S+$`));
    const verify = r.calls.filter((c) => c.startsWith("cosign "));
    expect(verify.length).toBe(1);
    expect(verify[0]).toMatch(new RegExp(`^cosign verify --offline --trusted-root=\\S+/apps/web-platform/infra/cosign-trusted-root\\.json --certificate-identity ${reEscape(COSIGN_IDENTITIES[0])} --certificate-oidc-issuer ${reEscape(COSIGN_ISSUER)} --certificate-github-workflow-repository ${COSIGN_WF_REPOS[0]} --certificate-github-workflow-ref refs/heads/main ghcr\\.io/jikig-ai/iron-proxy@sha256:[0-9a-f]{64}$`));
    // Order: login, pull, verify, extract.
    const order = r.calls.map((c) => c.split(" ").slice(0, 2).join(" "));
    expect(order).toEqual(["crane auth", "crane manifest", "cosign verify", "crane export"]);
    for (const c of r.calls) expect(c, "no Docker Hub, no tag").not.toMatch(/docker\.io|iron-proxy:/);
    expect(r.output).toBe("");
  });

  it("a signature by the second org's identity verifies through the second pair (ADR-340 dual accept)", () => {
    const r = runFetch({ env: { STUB_SIGNER: COSIGN_IDENTITIES[1], STUB_SIGNER_REPO: COSIGN_WF_REPOS[1] } });
    expect(r.rc, r.stderr).toBe(0);
    expect(r.calls.filter((c) => c.startsWith("cosign ")).length).toBe(2);
  });

  it("an unsigned index is refused at verify as a possible tamper, before any extraction, with no binary written", () => {
    const r = runFetch({ env: { STUB_COSIGN: "unsigned" } });
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(failLine("verify"));
    expect(r.stderr).toMatch(/possible tamper/);
    expect(r.stderr).toMatch(/reason=unsigned/);
    expect(r.calls.some((c) => c.startsWith("crane export"))).toBe(false);
    expect(r.out).toEqual([]);
    expect(r.output).toBe("fetch_failed_stage=verify\n");
  });

  it("a signature by any other workflow (the app image's release workflow) is refused", () => {
    const other = "https://github.com/jikig-ai/soleur/.github/workflows/reusable-release.yml@refs/heads/main";
    const r = runFetch({ env: { STUB_SIGNER: other } });
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(failLine("verify"));
    expect(r.stderr).toMatch(/reason=identity_mismatch/);
    expect(r.out).toEqual([]);
  });

  it("a signature that exists but does not verify is named as such, and is not retried as a transient answer", () => {
    const r = runFetch({ env: { STUB_COSIGN: "othersigner" } });
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(failLine("verify"));
    expect(r.stderr).toMatch(/possible tamper.*reason=not_verified/);
    expect(r.calls.filter((c) => c.startsWith("cosign ")).length).toBe(2);
    expect(r.out).toEqual([]);
  });

  it("the identities come from iron-proxy-cosign.env: a changed identity there refuses the real signer", () => {
    const r = runFetch({ envFile: (t) => t.replaceAll("iron-proxy-image-mirror.yml@refs/heads/main", "iron-proxy-image-mirror.yml@refs/heads/other") });
    expect(r.rc).toBe(1);
    // The env file's identity no longer has the mirror workflow on main, so the script refuses it before cosign runs.
    expect(r.stderr).toMatch(failLine("setup"));
    const swapped = runFetch({ envFile: (t) => t.replace("jikig-ai/soleur/.github", "jikig-aj/soleur/.github").replace("soleur-ai/soleur/.github", "soleur-aj/soleur/.github") });
    expect(swapped.rc).toBe(1);
    expect(swapped.stderr).toMatch(failLine("verify"));
    expect(swapped.calls.filter((c) => c.startsWith("cosign ")).every((c) => c.includes("jikig-aj/soleur") || c.includes("soleur-aj/soleur"))).toBe(true);
  });

  it("a transient cosign answer is retried, then refused at verify with reason=infra and no fallback", () => {
    const r = runFetch({ env: { STUB_COSIGN: "infra" } });
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(failLine("verify"));
    expect(r.stderr).toMatch(/reason=infra/);
    expect(r.calls.filter((c) => c.startsWith("cosign ")).length).toBe(6);
  }, 60_000);

  it("a binary whose sha256 differs from the committed constant is refused at sha256 with nothing written", () => {
    const r = runFetch({ binary: "a different synthesized binary\n" });
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(failLine("sha256"));
    expect(r.out).toEqual([]);
    expect(r.output).toBe("fetch_failed_stage=sha256\n");
  });

  it("an index whose bytes do not hash to the pinned digest is refused at pull", () => {
    const r = runFetch({ script: (s) => s.replace(/^IRON_PROXY_DIGEST=.*$/m, `IRON_PROXY_DIGEST="sha256:${"d".repeat(64)}"`) });
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(failLine("pull"));
    expect(r.calls.some((c) => c.startsWith("cosign "))).toBe(false);
  });

  it("an index with no linux/amd64 child, or two, is refused at pull", () => {
    for (const idx of [fixtureIndex([["linux", "arm64"]]), fixtureIndex([["linux", "amd64"], ["linux", "amd64"]])]) {
      const r = runFetch({ index: idx });
      expect(r.rc).toBe(1);
      expect(r.stderr).toMatch(failLine("pull"));
    }
  });

  it("a binary member that is a symlink is refused at extract", () => {
    const r = runFetch({ binary: { symlink: "/etc/passwd" } });
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(failLine("extract"));
    expect(r.out).toEqual([]);
  });

  it("a failed GHCR pull fails at pull after its retries and never reaches Docker Hub (no fallback)", () => {
    const r = runFetch({ env: { STUB_PULL: "fail" } });
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(failLine("pull"));
    expect(r.calls.filter((c) => c.startsWith("crane manifest")).length).toBe(3);
    for (const c of r.calls) expect(namesDockerHub(c), c).toBe(false);
  }, 60_000);

  it("a failed login, or no token, fails at login before any registry read", () => {
    const r = runFetch({ env: { STUB_LOGIN: "fail" } });
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(failLine("login"));
    expect(r.calls.some((c) => c.startsWith("crane manifest"))).toBe(false);
    const n = runFetch({ env: { GITHUB_TOKEN: "" } });
    expect(n.rc).toBe(1);
    expect(n.stderr).toMatch(failLine("login"));
    expect(n.calls).toEqual([]);
  });

  it("a non-empty --out directory is refused at setup", () => {
    const r = runFetch({ outPreexisting: true });
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(failLine("setup"));
    expect(r.calls).toEqual([]);
  });

  it.each(["COSIGN_REPOSITORY", "SIGSTORE_ID_TOKEN", "TUF_MIRROR"])("an inherited %s stops the run at setup", (name) => {
    const r = runFetch({ env: { [name]: "x" } });
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(failLine("setup"));
    expect(r.calls).toEqual([]);
  });

  it.each(["crane", "cosign", "tar", "sha256sum", "timeout"])("an exported function named %s stops the run at setup", (tool) => {
    const r = runFetch({ env: { [`BASH_FUNC_${tool}%%`]: "() { return 0; }" } });
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(failLine("setup"));
    expect(r.calls).toEqual([]);
  });

  it("refuses any argument shape other than --mode <release|test> --out <dir> with its usage exit, and refuses xtrace", () => {
    for (const args of [[], ["--mode", "release"], ["--mode", "prod", "--out", "x"], ["--out", "x", "--mode", "release"], ["--mode", "release", "--out", "x", "extra"]]) {
      expect(runFetch({ args }).rc, args.join(" ")).toBe(64);
    }
    const x = spawnSync("bash", ["-x", FETCH, "--mode", "release", "--out", "/nonexistent"], { encoding: "utf8", env: childEnv() });
    expect(x.status).toBe(78);
  });

  it("every failure line names one of the closed stages, and each stage is written to $GITHUB_OUTPUT", () => {
    const code = read(FETCH).split("\n").filter((l) => !/^\s*#/.test(l)).join("\n");
    const stages = [...code.matchAll(/\bfail (\w+) /g)].map((m) => m[1]);
    expect(new Set(stages)).toEqual(new Set(FETCH_STAGES));
  });
});

describe("AC-B22 — the fetch script, test mode (the measure workflow's rebuild from the recipe, #14436)", () => {
  const test = (opts: Parameters<typeof runFetch>[0] = {}) => runFetch({ mode: "test", ...opts, env: { GITHUB_TOKEN: "", ...opts?.env } });
  const tag = fetchConst(RECIPE_LINE);

  it("builds the pin's recipe once, reads no registry, runs no cosign and writes only the binary, 0755", () => {
    const r = test();
    expect(r.rc, r.stderr).toBe(0);
    expect(r.calls).toEqual([expect.stringMatching(new RegExp(`^build --recipe ${reEscape(tag)} --out /\\S+$`))]);
    expect([r.out, r.binary, r.mode, r.output]).toEqual([["iron-proxy"], FIXTURE_BINARY, 0o755, ""]);
    // The builder's own lines go to stderr: stdout holds the one contract line.
    expect(r.stdout).toBe(`IRON_PROXY_FETCH_OK mode=test source=recipe:${tag} platform=linux/amd64 sha256=${sha256Of(FIXTURE_BINARY)}\n`);
  });

  it.each<[string, Parameters<typeof runFetch>[0], string]>([
    ["other bytes than the committed constant", { binary: "another synthesized binary\n" }, "sha256"],
    ["a build that fails", { env: { STUB_BUILD_MODE: "fail" } }, "build"],
    ["an --out that cannot be created", { outBlocked: true }, "setup"],
    ["an --out that cannot be written", { installFails: true }, "setup"],
  ])("refuses %s, writes nothing and falls back to no registry", (_label, opts, stage) => {
    const r = test(opts);
    expect(r.rc).toBe(1);
    expect(r.stderr).toMatch(new RegExp(`^::error::SOLEUR_IRON_PROXY_FETCH_FAILED stage=${stage} mode=test `, "m"));
    expect([r.out, r.output]).toEqual([[], `fetch_failed_stage=${stage}\n`]);
    expect(r.calls.filter((c) => !c.startsWith("build "))).toEqual([]);
  });
});

// The Dockerfile's bake: a placeholder stage the named context replaces, a verify stage that re-checks the sha256,
// and one COPY into the runner at the constant spawn path. Each problem the checker reports is a named mutant below.
function dockerfileBakeProblems(text: string, sha: string): string[] {
  const lines = text.split("\n").map((l) => l.trim());
  const problems: string[] = [];
  // The deps base must be the mirror-pinned node image, never bare Docker Hub (#14288).
  const depsLine = lines.find((l) => / AS deps$/.test(l)) ?? "";
  const nodeFrom = /^FROM (mirror\.gcr\.io\/library\/node:24-trixie-slim@sha256:[0-9a-f]{64}) AS deps$/.exec(depsLine)?.[1];
  if (nodeFrom === undefined) {
    // Name the part that mismatched, so the Fix fits the fault (a tag or digest fault is not a prefix fault).
    const ref = /^FROM (\S+) AS deps$/.exec(depsLine)?.[1] ?? "";
    const m = /^(.*?)(?::([^/@:]+))?(?:@(.*))?$/.exec(ref)!;
    const parts: string[] = [];
    if (m[1] !== "mirror.gcr.io/library/node") parts.push(`registry prefix mismatch ('${m[1] || "(no deps FROM)"}'; fix: restore the mirror.gcr.io/library/ prefix)`);
    if (m[2] !== "24-trixie-slim") parts.push(`tag mismatch ('${m[2] ?? "(none)"}'; fix: restore 24-trixie-slim, or on an intentional Node major bump change every node pin reader together)`);
    if (!/^sha256:[0-9a-f]{64}$/.test(m[3] ?? "")) parts.push(`digest mismatch ('${m[3] ?? "(none)"}'; fix: pin @sha256:<64hex>)`);
    problems.push(`deps is not FROM the mirror-pinned node base (expected FROM mirror.gcr.io/library/node:24-trixie-slim@sha256:<64hex> AS deps): ${parts.join("; ")}. Do not loosen this test. Rotation: knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md`);
  }
  const want = [
    "FROM scratch AS egress-injector",
    `FROM ${nodeFrom} AS egress-injector-verified`,
    "COPY --from=egress-injector /iron-proxy /out/egress-injector",
    `RUN echo "${sha}  /out/egress-injector" | sha256sum -c - && chmod 0755 /out/egress-injector`,
    "COPY --from=egress-injector-verified --chown=0:0 --chmod=0755 /out/egress-injector /app/bin/egress-injector",
  ];
  for (const w of want) if (lines.filter((l) => l === w).length !== 1) problems.push(`missing or repeated: ${w}`);
  const at = want.map((w) => lines.indexOf(w));
  const runnerAt = lines.findIndex((l) => /^FROM cli-tools AS runner$/.test(l));
  if (!(at[0] < at[1] && at[1] < at[2] && at[2] < at[3] && at[3] < runnerAt && runnerAt < at[4])) problems.push("bake stages out of order");
  // Any other line that names the binary, its stages or its directory could copy it elsewhere or write over it. After the bake
  // no one-line COPY or ADD may write to /app or /app/bin as a folder either. Not seen: a wildcard, a variable, a folder a RUN
  // writes, and a COPY split over lines. The measure workflow's runner-build compares the baked bytes.
  for (const l of lines.slice(lines.indexOf(want[4]) + 1)) if (/^(COPY|ADD)\b.*\s(\.\/?|(\.\/)?bin\/?|\/app\/?)$/.test(l)) problems.push(`a later copy into the injector's folder or its parent: ${l}`);
  if (lines.filter((l) => /^FROM\b/i.test(l)).at(-1) !== "FROM cli-tools AS runner") problems.push("runner is not the last stage, the one the release builds");
  for (const l of lines) if (!l.startsWith("#") && /egress-injector|\/app\/bin\b/.test(l) && !want.includes(l)) problems.push(`another line names the injector: ${l}`);
  if (lines.some((l) => /^(ARG|ENV)\b.*(egress[-_]injector|iron[-_]?proxy|\/app\/bin)/i.test(l))) problems.push("an ARG or ENV names the injector");
  if (lines.some((l) => /docker\.io|ghcr\.io\/jikig-ai\/iron|iron-proxy@sha256/.test(l))) problems.push("the Dockerfile names an iron-proxy registry reference");
  return problems;
}

describe("Guard 5 / AC-L9 — the Dockerfile bake and the constant spawn path", () => {
  it("the real Dockerfile has the bake exactly, with the fetch script's sha256", () => {
    expect(dockerfileBakeProblems(read(DOCKERFILE), binarySha())).toEqual([]);
  });

  it.each([
    ["drop the sha256 re-check", (t: string) => t.replace(/^RUN echo ".*" \| sha256sum -c - && chmod 0755 \/out\/egress-injector\n/m, "")],
    ["a second sha256", (t: string) => t.replace(/[0-9a-f]{64} {2}\/out\/egress-injector/, `${"0".repeat(64)}  /out/egress-injector`)],
    ["copy the binary to a PATH directory", (t: string) => t.replace("/out/egress-injector /app/bin/egress-injector", "/out/egress-injector /usr/local/bin/egress-injector")],
    ["an ENV override of the spawn path", (t: string) => t.replace(/^FROM cli-tools AS runner$/m, "FROM cli-tools AS runner\nENV EGRESS_INJECTOR_PATH=/tmp/x")],
    ["a writable binary", (t: string) => t.replace("--chown=0:0 --chmod=0755 /out/egress-injector", "--chown=1001:1001 --chmod=0755 /out/egress-injector")],
    ["the rest of the image copied", (t: string) => t.replace(/^FROM cli-tools AS runner$/m, "FROM cli-tools AS runner\nCOPY --from=egress-injector / /opt/iron")],
    ["a later COPY over the baked binary", (t: string) => `${t}\nCOPY --from=builder /app/other /app/bin/egress-injector\n`],
    ["a later RUN over the baked binary", (t: string) => `${t}\nRUN cp /tmp/x /app/bin/egress-injector\n`],
    ["a later COPY of a folder over the baked binary's", (t: string) => `${t}\nCOPY --from=builder /app/tools/ ./bin/\n`],
    ["a later COPY over the whole app folder", (t: string) => `${t}\nCOPY --from=builder /app/other ./\n`],
    ["a stage after runner", (t: string) => `${t}\nFROM cli-tools AS other\n`],
    ["a write after the sha256 check", (t: string) => t.replace(/^(RUN echo ".*" \| sha256sum -c - && chmod 0755 \/out\/egress-injector)$/m, "$1\nRUN cp /tmp/x /out/egress-injector")],
    ["a registry fallback for the context", (t: string) => t.replace(/^FROM scratch AS egress-injector$/m, "FROM docker.io/ironsh/iron-proxy@sha256:x AS egress-injector")],
    ["the deps base reverts to Docker Hub", (t: string) => t.replace(/^FROM mirror\.gcr\.io\/library\/(node:\S+) AS deps$/m, "FROM $1 AS deps")],
  ])("reds when the Dockerfile mutant does: %s", (_label, mutate) => {
    const text = read(DOCKERFILE);
    const mutant = mutate(text);
    expect(mutant, "the mutation applied").not.toBe(text);
    expect(dockerfileBakeProblems(mutant, binarySha()).length).toBeGreaterThan(0);
  });

  // T1: the rows above only count problems, and a reverted deps also trips "missing or repeated", so pin the deps branch itself.
  it.each<[string, (t: string) => string, string[]]>([
    ["the deps base reverts to Docker Hub", (t) => t.replace(/^FROM mirror\.gcr\.io\/library\/(node:\S+) AS deps$/m, "FROM $1 AS deps"), ["registry prefix"]],
    ["the deps tag moves to node:26-trixie-slim", (t) => t.replace(/^(FROM mirror\.gcr\.io\/library\/node):24-trixie-slim(@\S+ AS deps)$/m, "$1:26-trixie-slim$2"), ["tag"]],
    ["the deps digest is dropped", (t) => t.replace(/^(FROM mirror\.gcr\.io\/library\/node:24-trixie-slim)@sha256:[0-9a-f]{64}( AS deps)$/m, "$1$2"), ["digest"]],
  ])("the deps-base problem names only the mismatched part: %s", (_label, mutate, parts) => {
    const text = read(DOCKERFILE);
    const mutant = mutate(text);
    expect(mutant, "the mutation applied").not.toBe(text);
    const deps = dockerfileBakeProblems(mutant, binarySha()).filter((p) => /^deps is not FROM the mirror-pinned node base /.test(p));
    expect(deps).toHaveLength(1);
    expect([...deps[0].matchAll(/(registry prefix|tag|digest) mismatch /g)].map((m) => m[1]), deps[0]).toEqual(parts);
    if (!parts.includes("registry prefix")) expect(deps[0]).not.toMatch(/restore the mirror\.gcr\.io\/library\/ prefix/);
  });

  it("the checker parses something: an empty Dockerfile reds", () => {
    expect(dockerfileBakeProblems("", binarySha()).length).toBeGreaterThan(0);
  });

  it("no tracked production configuration sets IMAGE_VERIFY_MODE to warn, and ci-deploy.sh defaults to enforce (CLO L7)", () => {
    // A setting is a line that STARTS with the name (optionally exported or as a YAML key), not prose naming it.
    const SETS_WARN = "^[[:space:]]*(export[[:space:]]+)?[\"']?IMAGE_VERIFY_MODE[\"']?[[:space:]]*[:=][[:space:]]*[\"']?warn";
    for (const planted of ["IMAGE_VERIFY_MODE=warn", "export IMAGE_VERIFY_MODE=warn", '  IMAGE_VERIFY_MODE: "warn"', "IMAGE_VERIFY_MODE='warn'"]) {
      expect(spawnSync("grep", ["-qE", SETS_WARN], { input: `${planted}\n`, env: childEnv() }).status, planted).toBe(0);
    }
    expect(spawnSync("grep", ["-qE", SETS_WARN], { input: "# under IMAGE_VERIFY_MODE=warn the deploy proceeds\n", env: childEnv() }).status).toBe(1);
    const r = spawnSync("git", ["grep", "-nIE", SETS_WARN, "--", "apps/web-platform/infra", "apps/web-platform/server", ".github", "scripts"], { encoding: "utf8", cwd: REPO_ROOT, env: childEnv() });
    expect([0, 1]).toContain(r.status);
    // Tests drive the warn arm on purpose; nothing else may.
    const prod = r.stdout.split("\n").filter(Boolean).filter((l) => !/^[^:]*(\.test\.(sh|ts)|ci-deploy-test-[0-9]+-[a-z0-9-]+\.sh):/.test(l));
    expect(prod).toEqual([]);
    const deploy = read(path.join(REPO_ROOT, "apps/web-platform/infra/ci-deploy.sh")).split("\n");
    expect(deploy.filter((l) => l.startsWith('IMAGE_VERIFY_MODE="${IMAGE_VERIFY_MODE:-enforce}"')).length).toBe(1);
    expect(deploy).toContain('case "$IMAGE_VERIFY_MODE" in enforce|warn) ;; *) IMAGE_VERIFY_MODE=enforce ;; esac');
  });
});

type WfStep = Step & { id?: string; "timeout-minutes"?: number };
function releaseProblems(text: string): string[] {
  const problems: string[] = [];
  const steps = (parseYaml(text) as { jobs: { release: { steps: WfStep[] } } }).jobs.release.steps;
  const gate = "steps.version.outputs.next != '' && inputs.docker_image != ''";
  const fetch = steps.map((s, i) => [s, i] as const).filter(([s]) => /fetch-iron-proxy-binary\.sh/.test(s.run ?? ""));
  if (fetch.length !== 1) return [`expected one fetch step, found ${fetch.length}`];
  const [f, fi] = fetch[0];
  const idx = (pred: (s: WfStep) => boolean) => steps.findIndex(pred);
  const login = idx((s) => s.id === "docker_login");
  const build = idx((s) => s.id === "docker_build");
  const installers = steps.map((s, i) => [s, i] as const).filter(([s]) => (s.uses ?? "").startsWith("sigstore/cosign-installer@"));
  if (f.id !== "iron_proxy_fetch") problems.push("fetch step id");
  if (f.if !== gate) problems.push("fetch step gate");
  if (!(login < fi && fi < build)) problems.push("fetch step not between the GHCR login and the build");
  if (installers.length !== 1 || installers[0][0].if !== gate || installers[0][1] > fi) problems.push("cosign installer not once, before the fetch, on the build gate");
  const runs = (f.run ?? "").split("\n").filter((l) => /fetch-iron-proxy-binary\.sh/.test(l));
  if (runs.length !== 1 || !/fetch-iron-proxy-binary\.sh --mode release --out "\$RUNNER_TEMP\/egress-injector"/.test(runs[0])) problems.push("the fetch must run once, in release mode");
  if (!/echo "\$\{CRANE_SHA256\} {2}[^"]*" \| sha256sum -c -/.test(f.run ?? "")) problems.push("crane is not installed sha256-checked in the step");
  if (f.env?.CRANE_VERSION !== "v0.20.2" || f.env?.CRANE_SHA256 !== "c14340087103ba9dadf61d45acd20675490fd0ccbd56ac7901fc1b502137f44b") problems.push("crane pin differs from the mirror workflow's");
  const ctx = (steps[build]?.with as Record<string, unknown> | undefined)?.["build-contexts"];
  if (typeof ctx !== "string" || ctx.trim() !== "egress-injector=${{ steps.iron_proxy_fetch.outputs.dir }}") problems.push("the build does not take the fetched directory as the egress-injector context");
  // The guard above reads apps/web-platform/Dockerfile and requires runner to be its last stage. Actions reads input names in any case.
  const inputs = Object.fromEntries(Object.entries(steps[build]?.with ?? {}).map(([k, v]) => [k.toLowerCase(), v]));
  for (const key of ["file", "target"]) if (inputs[key] !== undefined) problems.push(`the release build sets ${key}`);
  if (inputs.context !== "${{ inputs.docker_context }}") problems.push("the release build reads another folder");
  const code = text.split("\n").filter((l) => !/^\s*#/.test(l)).join("\n");
  if (namesDockerHub(code)) problems.push("the release workflow names docker.io");
  if (/--mode[ =]+test\b|mode test\b/.test(code)) problems.push("the release workflow can select test mode");
  const email = (steps.find((s) => s.name === "Email notification (release FAILED)")?.with as Record<string, string> | undefined)?.body ?? "";
  if (!email.includes("SOLEUR_IRON_PROXY_FETCH_FAILED") || !email.includes("steps.iron_proxy_fetch.outputs.fetch_failed_stage") || !/possible tamper/.test(email)) problems.push("the failure email does not name the fetch stage and the tamper label");
  const slack = steps.find((s) => s.name === "Post to Slack (release BLOCKED)");
  if (!/steps\.iron_proxy_fetch\.outputs\.fetch_failed_stage/.test(slack?.env?.FETCH_STAGE ?? "") || !/SOLEUR_IRON_PROXY_FETCH_FAILED/.test(slack?.run ?? "") || !/possible tamper/.test(slack?.run ?? "")) problems.push("the Slack BLOCKED message does not name the fetch stage and the tamper label");
  return problems;
}

describe("AC-B22 / AC-B32 / Guard 5 — the release workflow fetch step (R17, R22)", () => {
  it("runs the fetch once, in release mode, between the GHCR login and the build, and names no Docker Hub reference", () => {
    expect(releaseProblems(read(RELEASE_WF))).toEqual([]);
    const caller = parseYaml(read(path.join(REPO_ROOT, ".github/workflows/web-platform-release.yml"))) as Workflow;
    expect(Object.values(caller.jobs).flatMap((j) => (j.with?.docker_context === undefined ? [] : [j.with.docker_context]))).toEqual([path.posix.dirname(path.relative(REPO_ROOT, DOCKERFILE))]);
  });

  it.each([
    ["select the test mode", (t: string) => t.replace("--mode release --out", "--mode test --out")],
    ["name docker.io", (t: string) => t.replace("--mode release --out", "--mode release --source docker.io --out")],
    ["drop the build context", (t: string) => t.replace(/^ *build-contexts: \|\n *egress-injector=.*\n/m, "")],
    ["build another Dockerfile", (t: string) => t.replace("          context: ${{ inputs.docker_context }}\n", "$&          file: apps/web-platform/Other.Dockerfile\n")],
    ["build another Dockerfile, in another letter case", (t: string) => t.replace("          context: ${{ inputs.docker_context }}\n", "$&          File: apps/web-platform/Other.Dockerfile\n")],
    ["build another folder", (t: string) => t.replace("          context: ${{ inputs.docker_context }}\n", "          context: apps/other\n")],
    ["build another target", (t: string) => t.replace("          context: ${{ inputs.docker_context }}\n", "$&          target: builder\n")],
    ["leave the cosign installer after the build", (t: string) => t.replace("uses: sigstore/cosign-installer@", "uses: sigstore/cosign-installer-moved@")],
  ])("reds when the release workflow mutant does: %s", (_label, mutate) => {
    const text = read(RELEASE_WF);
    const mutant = mutate(text);
    expect(mutant, "the mutation applied").not.toBe(text);
    expect(releaseProblems(mutant).length).toBeGreaterThan(0);
  });
});

describe("R17 / AC-R17-preflight — the measure workflow's first slice", () => {
  const wf = () => parseYaml(read(MEASURE_WF)) as { on: Record<string, unknown>; permissions: Record<string, string>; jobs: Record<string, { if?: string; permissions?: Record<string, string>; "timeout-minutes"?: number; steps: WfStep[] }> };

  it("triggers on pull_request (never pull_request_target) and dispatch, with read-only contents", () => {
    const w = wf();
    expect(Object.keys(w.on).sort()).toEqual(["pull_request", "workflow_dispatch"]);
    expect(w.permissions).toEqual({ contents: "read" });
    expect(read(MEASURE_WF).split("\n").filter((l) => !/^\s*#/.test(l)).join("\n")).not.toMatch(/pull_request_target/);
  });

  it("builds the runner stage from the test-mode fetch with no push, and checks the baked binary against the fetched bytes", () => {
    const steps = wf().jobs["runner-build"].steps;
    const fetch = steps.filter((s) => /fetch-iron-proxy-binary\.sh/.test(s.run ?? ""));
    expect(fetch.length).toBe(1);
    expect(fetch[0].run).toMatch(/fetch-iron-proxy-binary\.sh --mode test --out "\$RUNNER_TEMP\/egress-injector"/);
    const build = steps.filter((s) => (s.uses ?? "").startsWith("docker/build-push-action@"));
    expect(build.length).toBe(1);
    const w = build[0].with as Record<string, unknown>;
    expect(w.target).toBe("runner");
    expect(w.push).toBe(false);
    expect(String(w["build-contexts"]).trim()).toBe("egress-injector=${{ steps.iron_proxy_fetch.outputs.dir }}");
    expect(steps.some((s) => /\/app\/bin\/egress-injector/.test(s.run ?? ""))).toBe(true);
  });

  // The rebuild needs a builder. Its BuildKit is the mirror workflow's, not the pin recipe's: a published recipe is never edited,
  // so a BuildKit rotation must stay green here. The build then compares the binary's sha256 only, not the index digest.
  // The build stops itself after about 30 minutes; each job must outlive it and its own steps.
  it.each([["runner-build", 75], ["premise-probe", 60], ["session-rows", 60]] as const)("%s sets up the shared BuildKit before its one test-mode fetch, with no credential in that step, and has at least %i minutes", (name, minutes) => {
    const job = wf().jobs[name];
    const at = (re: RegExp) => job.steps.flatMap((s, i) => (re.test(`${s.uses ?? ""}\n${s.run ?? ""}`) ? [i] : []));
    const [fetch, buildx] = [at(/fetch-iron-proxy-binary\.sh/), at(/docker\/setup-buildx-action@/)];
    expect([fetch.length, buildx.length]).toEqual([1, 1]);
    expect(buildx[0]).toBeLessThan(fetch[0]);
    expect(job.steps[buildx[0]].with?.["driver-opts"]).toBe(`image=${workflowBuildkit(read(WORKFLOW))}`);
    expect(job.steps[fetch[0]].env).toBeUndefined();
    expect(job["timeout-minutes"]).toBeGreaterThanOrEqual(minutes);
  });

  it("names neither Docker Hub nor upstream's image, which has no registry host in its short form (#14436)", () => {
    // The raw text: in JSON a name at the start of a line is glued to the `n` of its line break.
    const code = read(MEASURE_WF).split("\n").filter((l) => !/^\s*#/.test(l)).join("\n");
    expect(code).toContain("fetch-iron-proxy-binary.sh");
    expect(namesDockerHub(code)).toBe(false);
    expect(code).not.toMatch(/ironsh\/|docker:\/\//);
  });

  it("runs the release-mode fetch in a same-repo pull_request job with packages: read (AC-R17-preflight)", () => {
    const job = wf().jobs["release-fetch-preflight"];
    expect(job.permissions).toEqual({ contents: "read", packages: "read" });
    expect(job.if).toBe("github.event_name == 'workflow_dispatch' || github.event.pull_request.head.repo.full_name == github.repository");
    const runs = job.steps.filter((s) => /fetch-iron-proxy-binary\.sh/.test(s.run ?? ""));
    expect(runs.length).toBe(1);
    expect(runs[0].run).toMatch(/fetch-iron-proxy-binary\.sh --mode release --out "\$RUNNER_TEMP\/egress-injector"/);
    expect(job.steps.filter((s) => (s.uses ?? "").startsWith("sigstore/cosign-installer@")).map((s) => [s.uses, s.with?.["cosign-release"]])).toEqual([[COSIGN_INSTALLER, COSIGN_RELEASE]]);
  });

  it("runs the Phase 1.5 premise probe on the test-mode fetch, read-only, on every push that touches the probe (CTO F6, R4)", () => {
    const w = wf();
    const job = w.jobs["premise-probe"];
    expect(job, "premise-probe job").toBeDefined();
    expect(job.permissions ?? w.permissions).toEqual({ contents: "read" });
    const fetch = job.steps.filter((s) => /fetch-iron-proxy-binary\.sh/.test(s.run ?? ""));
    expect(fetch.length).toBe(1);
    expect(fetch[0].run).toMatch(/fetch-iron-proxy-binary\.sh --mode test --out "\$RUNNER_TEMP\/egress-injector"/);
    const probe = job.steps.filter((s) => /apps\/web-platform\/test\/infra\/egress-chain\/measure\.test\.sh/.test(s.run ?? ""));
    expect(probe.length).toBe(1);
    expect(probe[0].env?.IRON_PROXY_BIN).toBe("${{ runner.temp }}/egress-injector/iron-proxy");
    const paths = ((w.on.pull_request as { paths?: string[] } | null)?.paths ?? []);
    expect(paths).toContain("apps/web-platform/test/infra/egress-chain/**");
    expect(paths).toContain("plugins/soleur/test/lib/git-fixture-env.sh");
    // CTO chain-root R9 ruling: an SDK bump rewrites the sandbox argv, and AC-L6 must re-run on it.
    expect(paths).toContain("apps/web-platform/infra/sandbox-canary-argv.json");
    // The launchers every chain starts through (#14436).
    expect(paths).toContain("apps/web-platform/server/prlimit-bin.ts");
    expect(paths).toContain("apps/web-platform/server/logger.ts");
  });

  const unquoted = (line: string) => line.replace(/"(?:[^"\\]|\\.)*"/g, '""');
  /** A line that sets the kept exit code or ends the shell, anywhere outside a quoted text. */
  const setsCode = (line: string) => /\brc=|\bexit\b/.test(unquoted(line));

  // Every job, so that a new measurement is covered as well. A new entry in a list below needs a reason in the review.
  it("no step hides a command that failed (#14436)", () => {
    const jobs = Object.entries(wf().jobs);
    const steps = jobs.flatMap(([, job]) => job.steps);
    for (const part of [...jobs.map(([, job]) => job), ...steps]) expect(part).not.toHaveProperty("continue-on-error");
    for (const step of steps) expect(step).not.toHaveProperty("shell");
    // GitHub skips a job whose `needs` was skipped, and a skipped job is not red.
    for (const [, job] of jobs) expect(job).not.toHaveProperty("needs");
    expect(jobs.filter(([, job]) => "if" in job).map(([name]) => name)).toEqual(["release-fetch-preflight"]);
    expect(steps.filter((s) => "if" in s).map((s) => s.name)).toEqual(["Annotate premise probe failure"]);
    const runs = steps.flatMap((s) => (s.run ? [{ name: s.name ?? "", lines: s.run.trim().split("\n").map((l) => l.trim()) }] : []));
    // One command alone needs no option: its own code is the step's.
    for (const { name, lines } of runs) if (lines.length > 1 || /[|;&]/.test(unquoted(lines[0]))) expect([name, lines.find((l) => l !== "set +x")]).toEqual([name, "set -euo pipefail"]);
    expect(runs.flatMap(({ lines }) => lines.filter((l) => /\bset \+(?!x$)|\btrap\b|\bexit 0\b/.test(l)))).toEqual([]);
    expect(runs.flatMap(({ name, lines }) => lines.flatMap((l) => l.split("||").slice(1).map((after) => `${name.split(" ").slice(0, 3).join(" ")}: ${after.trim()}`)))).toEqual([
      'Vendor plugin into: true)"',
      'Vendor plugin into: [[ "$target" != "$DEST_ABS"* ]]; then',
      "git-lfs in the: echo off-path",
      "git-lfs in the: echo no-filter",
      "git-lfs in the: true",
      'Measure container cgroup: true)"',
      "Every premise row: {",
      "Session rows (the: rc=$?",
      "Session rows (the: true",
      "Every session row: {",
    ]);
  });

  it("an error line is followed by a failure (#14436)", () => {
    const after = Object.values(wf().jobs).flatMap((job) => job.steps.flatMap((s) => {
      const lines = (s.run ?? "").trim().split("\n").map((l) => l.trim());
      return lines.flatMap((l, i) => (l.startsWith('echo "::error::') ? [[lines[i + 1] ?? "", s.name ?? ""]] : []));
    }));
    expect(after.filter(([next]) => next === "exit 1").length).toBeGreaterThan(5);
    // The first runs only after a failure; the second ends with the suite's own code: "%s runs every row" holds that.
    expect(after.filter(([next]) => next !== "exit 1").map(([, name]) => name.split(" (")[0])).toEqual(["Annotate premise probe failure", "Session rows"]);
  });

  it("the container row's own exit code ends its step (#14436)", () => {
    const steps = wf().jobs["runner-build"].steps.filter((s) => /memory-peak-container\.mjs/.test(s.run ?? ""));
    expect(steps).toHaveLength(1);
    // `pipefail` carries it through the pipe, and nothing follows on the line.
    expect(steps[0].run).toMatch(/^ *--entrypoint node egress-chain-measure:runner \/tmp\/egress-chain\/memory-peak-container\.mjs \| tee "\$out_file"$/m);
    // And whatever the script ends with, its own line has to say `pass`.
    expect(steps[0].run).toMatch(/^ *if \[\[ "\$summary_line" != \*" verdict=pass "\* \]\]; then\n.*\n *exit 1\n *fi$/m);
  });

  // The one check at run time: it sees a row that was left out, skipped or not reached, wherever on the way that happened.
  it.each([["premise-probe", "premise"], ["session-rows", "session"]] as const)("%s is green only when the suite's own last line says that every row passed (#14436)", (name, suite) => {
    const steps = wf().jobs[name].steps;
    const [from, to] = [/egress-chain\/measure\.test\.sh/, new RegExp(`EGRESS_ROWS suite=${suite} `)].map((text) => steps.findIndex((s) => text.test(s.run ?? "")));
    expect(from).toBeGreaterThan(0);
    expect(to).toBeGreaterThan(from);
    const out = `"$RUNNER_TEMP/${name}.out"`;
    expect(steps[from].run).toContain(`| tee ${out}`);
    const lines = (steps[to].run ?? "").trim().split("\n").map((l) => l.trim());
    expect(lines).toHaveLength(5);
    const pattern = /^grep -E '(.+)' (\S+) \|\| \{$/.exec(lines[1]);
    expect(pattern?.[2]).toBe(out);
    expect(lines.slice(3)).toEqual(["exit 1", "}"]);
    const accepts = (rows: Parameters<typeof rowsLine>[1], all: string[], of: "premise" | "session" = suite) => new RegExp(pattern?.[1] ?? "$^").test(rowsLine(of, rows, all));
    const pass = { verdict: "pass" };
    expect(accepts({ a: pass, b: pass }, ["a", "b"])).toBe(true);
    expect(accepts({ a: pass, b: pass }, ["a", "b"], suite === "premise" ? "session" : "premise")).toBe(false);
    for (const verdict of ["fail", "error", "skipped", "inconclusive", undefined]) expect(accepts({ a: pass, b: { verdict } }, ["a", "b"])).toBe(false);
    expect(accepts({ a: pass }, ["a", "b"])).toBe(false);
    expect(accepts({}, [])).toBe(false);
    const file = suite === "premise" ? "premise-probe.mjs" : "session-rows.ts";
    const source = stripComments(read(path.join(REPO_ROOT, "apps/web-platform/test/infra/egress-chain", file)), file);
    expect(source.match(/\browsLine\(.*$/gm)).toEqual([`rowsLine("${suite}", results.rows, PINNED_ROWS));`]);
    // Without the wait, `process.exit` can drop that line.
    expect(source.match(/^.*process\.exit\(rc\).*$/gm)?.map((l) => /process\.stdout\.write\("", \(\) => process\.exit\(rc\)\);/.test(l))).toEqual([true]);
    // A second row under an old id would replace the first, and the count would not show it.
    const ids = [...source.matchAll(/^ *ROWS\["([^"]+)"\] =/gm)].map((m) => m[1]);
    expect(ids.length).toBeGreaterThan(20);
    expect(ids).toEqual([...new Set(ids)]);
  });

  it.each(["premise-probe", "session-rows"])("%s runs every row, requires each one to measure, and fails the job when one does not (#14436)", (name) => {
    const steps = wf().jobs[name].steps.filter((s) => /egress-chain\/measure\.test\.sh/.test(s.run ?? ""));
    expect(steps).toHaveLength(1);
    expect(steps[0].run).not.toMatch(/--rows/);
    expect(steps[0].env?.EGRESS_MEASURE_REQUIRE_REAL).toBe("1");
    for (const part of [steps[0], wf().jobs[name]]) {
      expect(part).not.toHaveProperty("continue-on-error");
      expect(part).not.toHaveProperty("if");
    }
    // The suite's exit code has to be the step's: as the last command of an `-e` shell, or caught and passed on by the last line.
    const lines = (steps[0].run ?? "").trim().split("\n").map((l) => l.trim());
    const call = lines.findIndex((l) => l.startsWith("bash apps/web-platform/test/infra/egress-chain/measure.test.sh"));
    expect(lines.slice(0, call)).toContain("set -euo pipefail");
    if (name === "session-rows") {
      expect(lines[call]).toMatch(/ \| tee "\$RUNNER_TEMP\/session-rows\.out" \|\| rc=\$\?$/);
      expect(lines.slice(call + 1).filter(setsCode)).toEqual(['exit "$rc"']);
      expect(lines.at(-1)).toBe('exit "$rc"');
    } else {
      expect(lines.slice(call)).toEqual(['bash apps/web-platform/test/infra/egress-chain/measure.test.sh | tee "$RUNNER_TEMP/premise-probe.out"']);
    }
  });

  it("measure.test.sh keeps each suite's exit code up to its own exit (#14436)", () => {
    const lines = read(path.join(REPO_ROOT, "apps/web-platform/test/infra/egress-chain/measure.test.sh")).trim().split("\n").map((l) => l.trim());
    const calls = lines.flatMap((l, i) => (/\|\| rc=\$\?$/.test(l) ? [i] : []));
    expect(calls.map((i) => /session-rows\.ts|premise-probe\.mjs/.exec(lines[i])?.[0])).toEqual(["session-rows.ts", "premise-probe.mjs"]);
    for (const i of calls) expect([lines[i].split("||").length, lines[i].includes(";")]).toEqual([2, false]);
    const ends = lines.flatMap((l, i) => (l === 'exit "$rc"' ? [i] : []));
    expect(ends).toHaveLength(2);
    expect(calls[0] < ends[0] && ends[0] < calls[1] && calls[1] < ends[1]).toBe(true);
    expect(lines[ends[0] + 1]).toBe("fi");
    expect(ends[1]).toBe(lines.length - 1);
    // Between a call and its exit nothing sets the code again.
    calls.forEach((from, i) => expect(lines.slice(from + 1, ends[i]).filter(setsCode)).toEqual([]));
  });

  // The AC-L6 rows (session-rows.ts `bwrap-chain-dir`, premise-probe.mjs) do not read the captured argv: they run a fixed
  // worst case, `--bind /dev/shm /dev/shm` BEFORE `--dev /dev`. That stands in for the SDK's sandbox only while the captured
  // argv cannot do worse: `--dev /dev` once, and no bind after it that lands on `/`, `/dev` or below (which would put the
  // host /dev/shm back). Without this, an SDK bump re-captures the JSON, re-triggers the workflow, and the rows stay green
  // on an argv that no longer matches the SDK (test-design + git-history review, escalated round).
  it("the captured SDK argv keeps --dev /dev with no bind after it onto /, /dev or below (what the AC-L6 worst case assumes)", () => {
    const BIND_OPS = new Set(["--bind", "--ro-bind", "--dev-bind", "--bind-try", "--ro-bind-try", "--dev-bind-try"]);
    const violations = (argv: string[]): string[] => {
      const out: string[] = [];
      const devAt = argv.flatMap((t, i) => (t === "--dev" && argv[i + 1] === "/dev" ? [i] : []));
      if (devAt.length !== 1) out.push(`--dev /dev appears ${devAt.length} times`);
      argv.forEach((t, i) => {
        if (!BIND_OPS.has(t)) return;
        const src = argv[i + 1] ?? "";
        const dest = argv[i + 2] ?? "";
        if (src === "/dev/shm" || dest === "/dev/shm") out.push(`${t} ${src} ${dest} binds /dev/shm`);
        if (devAt.length === 1 && i > devAt[0] && (dest === "/" || dest === "/dev" || dest.startsWith("/dev/"))) {
          out.push(`${t} ${src} ${dest} after --dev /dev`);
        }
      });
      return out;
    };
    const argv = (JSON.parse(read(path.join(REPO_ROOT, "apps/web-platform/infra/sandbox-canary-argv.json"))) as {
      bwrapSetupArgv: string[];
    }).bwrapSetupArgv;
    expect(argv.length).toBeGreaterThan(0);
    expect(violations(argv)).toEqual([]);
    // Positive controls: each shape an SDK bump could bring must red the predicate.
    const devIdx = argv.indexOf("--dev");
    const withAfter = (...ins: string[]) => [...argv.slice(0, devIdx + 2), ...ins, ...argv.slice(devIdx + 2)];
    expect(violations(withAfter("--bind", "/dev/shm", "/dev/shm")).length).toBeGreaterThan(0);
    expect(violations(withAfter("--dev-bind", "/", "/")).length).toBeGreaterThan(0);
    expect(violations(withAfter("--ro-bind", "/tmp/x", "/dev/x")).length).toBeGreaterThan(0);
    expect(violations(argv.filter((_, i) => i !== devIdx && i !== devIdx + 1)).length).toBeGreaterThan(0);
    expect(violations([...argv, "--dev", "/dev"]).length).toBeGreaterThan(0);
  });

  it("names neither the digest nor the binary sha256: the measure workflow cannot drift from the fetch script's pins", () => {
    const text = read(MEASURE_WF);
    expect(text).not.toContain(parsePin(read(SIDECAR)).digest.slice("sha256:".length));
    expect(text).not.toContain(binarySha());
  });
});

describe("AC-L8 (CTO ruling 2026-12-10) — the injector's restore path is the release fetch", () => {
  it("the binary is restored inside soleur-web-platform, which is in the restore pin set; the iron-proxy image is not, and no host pulls it", () => {
    const health = read(path.join(REPO_ROOT, "scripts/registry-pull-path-health.sh"));
    const pins = /readonly REQUIRED_PINS=\(\n([\s\S]*?)\n\)/.exec(health)?.[1] ?? "";
    expect(pins).toMatch(/"jikig-ai\/soleur-web-platform\|latest"/);
    expect(pins).not.toMatch(/iron/);
    // Premise guard: if a host ever pulls the iron-proxy image itself, obligation 7 reopens as option (a) (the image
    // joins REQUIRED_PINS and the restore engine checks its signature).
    const r = spawnSync("git", ["ls-files", "apps/web-platform/infra"], { encoding: "utf8", cwd: REPO_ROOT, env: childEnv() });
    const hostFiles = r.stdout.split("\n").filter((f) => /(^|\/)(ci-deploy\.sh|cloud-init[^/]*\.yml)$/.test(f));
    expect(hostFiles.length).toBeGreaterThan(1);
    for (const f of hostFiles) expect(read(path.join(REPO_ROOT, f)), `${f} names the iron-proxy image (obligation 7 option (a) reopens)`).not.toMatch(/iron[^a-z0-9]{0,3}proxy/i);
  });
});

// ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
// #14436: our own build (plan 2026-12-27-feat-iron-proxy-self-build-and-repin-plan.md, "Guard Contract"). Each guard is
// a pure function that returns the problems it sees, reports one on empty input, and is fed the plan's mutants. All four
// guard against accidental drift, not against an editor with merge rights: review and the owner's click cover that.
// ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
const BUILD_SCRIPT = path.join(REPO_ROOT, "scripts/iron-proxy-build.sh");
const RECIPE_DIR = path.join(REPO_ROOT, "apps/web-platform/infra/iron-proxy-build");
// Swap one piece of text for another; a mutant that changes nothing is an error, not a pass.
function mutate(text: string, from: string | RegExp, to: string): string {
  const out = text.replace(from, () => to);
  if (out === text) throw new Error(`mutant anchor not found: ${from}`);
  return out;
}
// Git settings of a hook that runs this suite must not reach the fixtures' repositories.
const cleanEnv = (extra: Record<string, string> = {}): NodeJS.ProcessEnv =>
  ({ ...Object.fromEntries(Object.entries(gitCleanEnv()).filter(([k]) => !/TOKEN|SECRET|PASSWORD|PASSWD|CREDENTIAL|API_KEY|PRIVATE_KEY/.test(k))), ...extra }) as unknown as NodeJS.ProcessEnv;

type Recipe = { name: string; text: string };
type PinTable = Pick<Pin, "digest" | "mirror_tag" | "candidate"> & { binary_sha256: string };
const IMAGE = /^[a-z0-9.-]+(?:\/[a-z0-9._-]+)+:[A-Za-z0-9._-]+@sha256:[0-9a-f]{64}$/;
const RECIPE_KEYS: Record<string, RegExp> = {
  // Literal: the ancestry check clones whatever the recipe names, so another owner here would vouch for itself.
  SOURCE_REPO: /^https:\/\/github\.com\/paradigmxyz\/iron-proxy$/,
  SOURCE_COMMIT: /^[0-9a-f]{40}$/,
  SOURCE_EPOCH: /^[1-9][0-9]{9}$/,
  BASE_TAG: /^v[0-9]+\.[0-9]+\.[0-9]+$/,
  BASE_TAG_COMMIT: /^[0-9a-f]{40}$/,
  GO_IMAGE: IMAGE,
  BASE_IMAGE: IMAGE,
  BUILDKIT_IMAGE: IMAGE,
  BINARY_SHA256: /^[0-9a-f]{64}$/,
  INDEX_DIGEST: /^sha256:[0-9a-f]{64}$/,
};
const OWN_TAG = /^(v[0-9]+\.[0-9]+\.[0-9]+)-soleur\.([1-9][0-9]*)$/;
// The one pin that is not our build and so needs no recipe, by its literal digest (also the rollback target).
const UPSTREAM_PIN = { mirror_tag: "v0.56.0", digest: "sha256:727da0cc35a6d73ed2913a38d56c4b9b4476c075149492e4fbf75552e83361ff" } as const;
const tagOrder = (tag: string): number[] => {
  const m = /^v(\d+)\.(\d+)\.(\d+)(?:-soleur\.(\d+))?$/.exec(tag);
  return m ? [Number(m[1]), Number(m[2]), Number(m[3]), Number(m[4] ?? 0)] : [-1, 0, 0, 0];
};
const newer = (a: string, b: string): boolean => {
  const [x, y] = [tagOrder(a), tagOrder(b)];
  const i = x.findIndex((v, k) => v !== y[k]);
  return i >= 0 && x[i] > y[i];
};
// The test's own recipe parser, compared with the script's below.
function parseRecipe({ name, text }: Recipe): { values: Record<string, string>; problems: string[] } {
  const values: Record<string, string> = {};
  const problems: string[] = [];
  const base = OWN_TAG.exec(name.replace(/\.env$/, ""))?.[1];
  if (!name.endsWith(".env") || !base) problems.push(`${name}: not a vX.Y.Z-soleur.N.env name`);
  for (const line of text.split("\n")) {
    if (line === "" || line.startsWith("#")) continue;
    const m = /^([A-Z][A-Z0-9_]*)=(\S+)$/.exec(line);
    if (!m) problems.push(`${name}: a line is not KEY=value`);
    else if (!(m[1] in RECIPE_KEYS)) problems.push(`${name}: unknown key ${m[1]}`);
    else if (m[1] in values) problems.push(`${name}: ${m[1]} is set twice`);
    else values[m[1]] = m[2];
  }
  for (const [k, shape] of Object.entries(RECIPE_KEYS)) {
    if (!(k in values)) problems.push(`${name}: ${k} is missing`);
    else if (!shape.test(values[k])) problems.push(`${name}: ${k} has the wrong shape`);
  }
  if (base && values.BASE_TAG && values.BASE_TAG !== base) problems.push(`${name}: BASE_TAG is ${values.BASE_TAG}, the file name says ${base}`);
  return { values, problems };
}
function recipeProblems(entries: Recipe[], pin: PinTable, buildkit: string): string[] {
  if (entries.length === 0) return ["no recipe found: the directory listing is empty"];
  const parsed = new Map(entries.map((e) => [e.name.replace(/\.env$/, ""), parseRecipe(e)]));
  const problems = [...parsed.values()].flatMap((p) => p.problems);
  if (pin.candidate !== "none") {
    const c = parsed.get(pin.candidate);
    if (!OWN_TAG.test(pin.candidate)) problems.push(`candidate '${pin.candidate}' is neither one vX.Y.Z-soleur.N tag nor none`);
    else if (!c) problems.push(`candidate ${pin.candidate} has no recipe`);
    else if (c.values.BUILDKIT_IMAGE !== buildkit) problems.push(`candidate ${pin.candidate} names a BuildKit image other than the workflow's`);
    // Equal is fine: after the pin moves, the candidate is the pin until the row is cleared.
    if (pin.candidate !== pin.mirror_tag && !newer(pin.candidate, pin.mirror_tag)) problems.push(`candidate ${pin.candidate} is not newer than the pin ${pin.mirror_tag}`);
  }
  if (OWN_TAG.test(pin.mirror_tag)) {
    const p = parsed.get(pin.mirror_tag);
    if (!p) problems.push(`the pin ${pin.mirror_tag} has no recipe`);
    else {
      if (p.values.INDEX_DIGEST !== pin.digest) problems.push("the pin's digest is not its recipe's");
      if (p.values.BINARY_SHA256 !== pin.binary_sha256) problems.push("the pin's binary_sha256 is not its recipe's");
    }
  } else if (pin.mirror_tag !== UPSTREAM_PIN.mirror_tag || pin.digest !== UPSTREAM_PIN.digest) {
    problems.push(`the pin ${pin.mirror_tag} is neither our own build nor the reviewed ${UPSTREAM_PIN.mirror_tag}`);
  }
  return problems;
}
// The shared Dockerfile's reviewed lines. Any other line is a problem; the patterns below only name the reason.
const DOCKERFILE_LINES = [
  "ARG GO_IMAGE",
  "ARG BASE_IMAGE",
  "FROM ${GO_IMAGE} AS build",
  "ARG VERSION",
  "ARG SOURCE_DATE_EPOCH",
  "ENV CGO_ENABLED=0 GOOS=linux GOARCH=amd64 GOAMD64=v1 GOTOOLCHAIN=local GOFLAGS=-mod=readonly GOPROXY=https://proxy.golang.org GOSUMDB=sum.golang.org",
  "WORKDIR /src",
  "COPY --from=src . .",
  "RUN git config --global --add safe.directory /src && go mod download && go mod verify",
  'RUN go build -trimpath -buildvcs=true -ldflags "-s -w -X github.com/ironsh/iron-proxy/internal/version.Version=${VERSION}" -o /out/usr/local/bin/iron-proxy ./cmd/iron-proxy \\',
  " && install -D -m 0644 LICENSE /out/usr/share/licenses/iron-proxy/LICENSE \\",
  " && find /out -type d -exec chmod 0755 {} + && chmod 0755 /out/usr/local/bin/iron-proxy \\",
  ' && find /out -exec touch -h -d "@${SOURCE_DATE_EPOCH}" {} +',
  "FROM ${BASE_IMAGE}",
  "COPY --from=build --chown=0:0 /out/ /",
  'ENTRYPOINT ["/usr/local/bin/iron-proxy"]',
];
// The shared Dockerfile only compiles: no upstream code is generated, run or tested, and nothing is mounted.
function dockerfileProblems(text: string): string[] {
  const code = text.split("\n").filter((l) => !/^\s*#(?!\s*(?:syntax|escape|check)\s*=)/i.test(l)).join("\n").replace(/\\\n/g, " ");
  const problems: string[] = [];
  const lines = text.split("\n").filter((l) => l.trim() !== "" && !/^\s*#(?!\s*(?:syntax|escape|check)\s*=)/i.test(l));
  if (JSON.stringify(lines) !== JSON.stringify(DOCKERFILE_LINES)) {
    problems.push(`not the reviewed lines: ${JSON.stringify(lines.find((l, i) => l !== DOCKERFILE_LINES[i]) ?? "a line is missing")}`);
  }
  const froms = [...code.matchAll(/^\s*FROM\s+(.*)$/gim)].map((m) => m[1].trim());
  if (JSON.stringify(froms) !== JSON.stringify(["${GO_IMAGE} AS build", "${BASE_IMAGE}"])) problems.push(`stages are ${JSON.stringify(froms)}`);
  for (const [re, what] of [
    [/\bgo\s+(?:generate|run|test|install|tool|vet)\b/, "runs upstream code or installs a tool"],
    [/-toolexec|-exec\b(?=\s*[="'])/, "hands the compiler another program"],
    [/--(?:mount|network|security)\b/, "mounts something or loosens the build sandbox"],
    [/^\s*#\s*(?:syntax|escape|check)\s*=/im, "names another Dockerfile frontend"],
    [/^\s*ADD\b/im, "adds a remote file"],
  ] as const) {
    if (re.test(code)) problems.push(what);
  }
  for (const want of ["CGO_ENABLED=0", "GOTOOLCHAIN=local", "GOFLAGS=-mod=readonly", "GOSUMDB=sum.golang.org", "GOPROXY=https://proxy.golang.org"]) {
    if (!new RegExp(`^ENV\\s(?:.*\\s)?${reEscape(want)}(?:\\s|$)`, "m").test(code)) problems.push(`${want} is not set`);
  }
  if ((code.match(/\bgo build\b/g) ?? []).length !== 1) problems.push("not exactly one go build");
  if (!/\bgo mod verify\b/.test(code)) problems.push("the modules are not verified");
  return problems;
}

describe("Guard B1 — a recipe is complete and names what it builds (#14436)", () => {
  const entries: Recipe[] = readdirSync(RECIPE_DIR).filter((f) => f.endsWith(".env")).map((name) => ({ name, text: read(path.join(RECIPE_DIR, name)) }));
  const pinned = parsePin(read(SIDECAR));
  const pin: PinTable = { digest: pinned.digest, mirror_tag: pinned.mirror_tag, candidate: pinned.candidate, binary_sha256: binarySha() };
  const buildkit = workflowBuildkit(read(WORKFLOW));
  // Synthesized, so the rows do not depend on which recipe is the candidate today.
  const hex = (c: string, n = 64) => c.repeat(n);
  const BK = `mirror.example/buildkit:v1@sha256:${hex("4")}`;
  const recipe = (tag: string, over: Record<string, string | undefined> = {}, tail = ""): Recipe => ({
    name: `${tag}.env`,
    text: `# a comment\n\n${Object.entries({
      SOURCE_REPO: "https://github.com/paradigmxyz/iron-proxy", SOURCE_COMMIT: hex("a", 40), SOURCE_EPOCH: "1797652321", BASE_TAG: tag.replace(/-soleur\..*$/, ""),
      BASE_TAG_COMMIT: hex("b", 40), GO_IMAGE: `r.example/go:1@sha256:${hex("1")}`, BASE_IMAGE: `r.example/base:x@sha256:${hex("2")}`,
      BUILDKIT_IMAGE: BK, BINARY_SHA256: hex("c"), INDEX_DIGEST: `sha256:${hex("d")}`, ...over,
    }).flatMap(([k, v]) => (v === undefined ? [] : [`${k}=${v}`])).join("\n")}\n${tail}`,
  });
  const T = "v0.65.0-soleur.1";
  const P: PinTable = { ...UPSTREAM_PIN, candidate: T, binary_sha256: hex("e") };
  const OWN: PinTable = { mirror_tag: T, digest: `sha256:${hex("d")}`, candidate: "none", binary_sha256: hex("c") };

  it("the committed recipes, pin table and workflow agree", () => {
    expect(recipeProblems(entries, pin, buildkit)).toEqual([]);
  });

  it("the recipes' repository is the one the daily watcher reads releases and advisories of", () => {
    const watched = /^readonly UPSTREAM_GH_REPO="([^"]+)"$/m.exec(read(path.join(REPO_ROOT, "scripts/egress-injector-watch.sh")))?.[1];
    expect(entries.map((e) => parseRecipe(e).values.SOURCE_REPO)).toEqual(entries.map(() => `https://github.com/${watched}`));
  });

  // A git hook exports GIT_DIR, and it beats `git -C`: the build's fetch would write upstream's tag into that repository. The stub
  // git prints every GIT_* variable that reaches a call, with its value, and stops the script at its checkout: only the three the
  // script exports itself may be left. GIT_PLANTED is no real git variable, so a script that unsets a list of names cannot pass.
  it("the build script's own git never works in the caller's repository", () => {
    const dir = mkdtempSync(path.join(tmpdir(), "gitdir-"));
    try {
      const bin = path.join(dir, "bin");
      mkdirSync(bin);
      writeFileSync(path.join(bin, "docker"), `#!/usr/bin/env bash\necho 'Driver Options: image="${BK}"'\n`);
      writeFileSync(
        path.join(bin, "git"),
        `#!/usr/bin/env bash\necho "GITENV $(env | grep '^GIT_' | LC_ALL=C sort | paste -sd' ' -)" >&2\n[[ " $* " != *" checkout "* ]]\n`,
      );
      for (const t of ["docker", "git"]) chmodSync(path.join(bin, t), 0o755);
      const caller = path.join(dir, "caller");
      const env = cleanEnv({ PATH: `${bin}:${process.env.PATH}`, GIT_DIR: caller, GIT_WORK_TREE: caller, GIT_INDEX_FILE: path.join(caller, "index"), GIT_COMMON_DIR: caller, GIT_CONFIG_GLOBAL: path.join(caller, "gitconfig"), GIT_PLANTED: "x" });
      const tag = entries[0].name.replace(/\.env$/, "");
      const r = spawnSync("bash", [BUILD_SCRIPT, "--recipe", tag, "--out", path.join(dir, "out")], { encoding: "utf8", timeout: 15_000, env });
      const ours = "GITENV GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_TERMINAL_PROMPT=0";
      expect(r.stderr.split("\n").filter((l) => l.startsWith("GITENV")), "init, fetch and checkout").toEqual([ours, ours, ours]);
      expect(r.stderr).toMatch(/stage=source could not check out/);
      // The merge-base calls send stderr to /dev/null, so only the clone is seen.
      const up = spawnSync("bash", [BUILD_SCRIPT, "--check-upstream", tag], { encoding: "utf8", timeout: 15_000, env });
      expect(up.stderr.split("\n").filter((l) => l.startsWith("GITENV")), "the clone of --check-upstream").toEqual([ours]);
      expect(up.stdout).toContain("IRON_PROXY_UPSTREAM_OK");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it("the build script's parser reads every committed recipe the way this test does", () => {
    for (const e of entries) {
      const r = spawnSync("bash", [BUILD_SCRIPT, "--print-recipe", e.name.replace(/\.env$/, "")], { encoding: "utf8", timeout: 15_000, env: childEnv() });
      expect(r.status, r.stderr).toBe(0);
      expect(Object.fromEntries(r.stdout.trim().split("\n").map((l) => [l.slice(0, l.indexOf("=")), l.slice(l.indexOf("=") + 1)]))).toEqual(parseRecipe(e).values);
    }
  });

  it.each([
    ["the candidate row", [recipe(T)], P],
    ["no candidate", [recipe(T)], { ...P, candidate: "none" }],
    ["a second build of one version, and a history recipe on an older BuildKit", [recipe(T, { BUILDKIT_IMAGE: `r.example/bk:v0@sha256:${hex("9")}` }), recipe("v0.65.0-soleur.2")], { ...P, candidate: "v0.65.0-soleur.2" }],
    ["the pin is our own build", [recipe(T)], OWN],
    ["the pin is our own build and still the candidate", [recipe(T)], { ...OWN, candidate: T }],
    ["a two-digit part is a number, not text", [recipe("v0.100.0-soleur.10"), recipe("v0.100.0-soleur.9")], { ...P, candidate: "v0.100.0-soleur.10" }],
  ] as [string, Recipe[], PinTable][])("passes: %s", (_label, list, table) => {
    expect(recipeProblems(list, table, BK)).toEqual([]);
  });

  // [label, recipes, pin table, reason, whether the build script's parser must refuse the first recipe too]
  const rows: [string, Recipe[], PinTable, RegExp, boolean][] = [
    ...Object.keys(RECIPE_KEYS).map((k) => [`1 ${k} dropped`, [recipe(T, { [k]: undefined })], P, new RegExp(`${k} is missing`), true] as [string, Recipe[], PinTable, RegExp, boolean]),
    ["1 an unknown key", [recipe(T, {}, "EXTRA=1\n")], P, /unknown key EXTRA/, true],
    ["1 a key set twice", [recipe(T, {}, `SOURCE_EPOCH=1797652321\n`)], P, /SOURCE_EPOCH is set twice/, true],
    ["1 a line that is not KEY=value", [recipe(T, {}, "export X=1\n")], P, /not KEY=value/, true],
    ["1 an image without a digest", [recipe(T, { GO_IMAGE: "r.example/go:1" })], P, /GO_IMAGE has the wrong shape/, true],
    ["1 another repository than upstream's", [recipe(T, { SOURCE_REPO: "https://github.com/other/iron-proxy" })], P, /SOURCE_REPO has the wrong shape/, false],
    ["2 BASE_TAG differs from the file name", [recipe(T, { BASE_TAG: "v0.64.0" })], P, /BASE_TAG is v0\.64\.0/, true],
    ["3 the candidate names a missing recipe", [recipe("v0.66.0-soleur.1")], P, /has no recipe/, false],
    ["3 the candidate row is empty", [recipe(T)], { ...P, candidate: "" }, /neither one .* tag nor none/, false],
    ["3 the candidate row holds two tags", [recipe(T)], { ...P, candidate: `${T} v0.65.0-soleur.2` }, /neither one .* tag nor none/, false],
    ["4 the candidate is older than the pin", [recipe(T), recipe("v0.65.0-soleur.2", { INDEX_DIGEST: OWN.digest })], { ...OWN, mirror_tag: "v0.65.0-soleur.2", candidate: T }, /is not newer than the pin/, false],
    ["4 another BuildKit image than the workflow's", [recipe(T, { BUILDKIT_IMAGE: `r.example/bk:v0@sha256:${hex("9")}` })], P, /names a BuildKit image other/, false],
    ["5 a broken history recipe next to a valid one", [recipe("v0.64.0-soleur.1", { BINARY_SHA256: "x" }), recipe(T)], P, /v0\.64\.0-soleur\.1\.env: BINARY_SHA256 has the wrong shape/, true],
    ["5 a recipe under another name", [{ ...recipe(T), name: "latest.env" }, recipe(T)], P, /latest\.env: not a/, true],
    ["6 an empty listing", [], P, /no recipe found/, false],
    ["8 the pin's digest differs from its recipe", [recipe(T)], { ...OWN, digest: `sha256:${hex("0")}` }, /digest is not its recipe's/, false],
    ["8 the pin's binary sha256 differs from its recipe", [recipe(T)], { ...OWN, binary_sha256: hex("0") }, /binary_sha256 is not its recipe's/, false],
    ["8 the pin has no recipe", [recipe("v0.66.0-soleur.1")], OWN, /has no recipe/, false],
    ["8 an upstream pin other than the reviewed one", [recipe(T)], { ...P, mirror_tag: "v0.65.0", candidate: "none" }, /neither our own build nor the reviewed/, false],
  ];
  it("no row is lost", () => expect(rows.length).toBeGreaterThanOrEqual(28));
  it.each(rows)("row %s", (_label, list, table, reason, scriptToo) => {
    expect(recipeProblems(list, table, BK)).toEqual(expect.arrayContaining([expect.stringMatching(reason)]));
    if (!scriptToo) return;
    const dir = mkdtempSync(path.join(tmpdir(), "recipe-"));
    try {
      mkdirSync(path.join(dir, "scripts"));
      mkdirSync(path.join(dir, "apps/web-platform/infra/iron-proxy-build"), { recursive: true });
      writeFileSync(path.join(dir, "scripts/b.sh"), read(BUILD_SCRIPT));
      const [bad] = list;
      writeFileSync(path.join(dir, "apps/web-platform/infra/iron-proxy-build", bad.name), bad.text);
      const r = spawnSync("bash", [path.join(dir, "scripts/b.sh"), "--print-recipe", bad.name.replace(/\.env$/, "")], { encoding: "utf8", timeout: 15_000, env: childEnv() });
      expect(r.status).toBe(1);
      expect(r.stdout).toBe("");
      expect(r.stderr).toMatch(/^::error::IRON_PROXY_BUILD_FAIL stage=recipe /);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  const dockerfile = read(path.join(RECIPE_DIR, "Dockerfile"));
  it("the shared Dockerfile only compiles", () => {
    expect(dockerfileProblems(dockerfile)).toEqual([]);
    expect(dockerfileProblems(`# go test and --mount are only words here\n${dockerfile}`)).toEqual([]);
    expect(dockerfileProblems("")).not.toEqual([]);
  });
  it.each([
    ["CGO_ENABLED=0 lost", () => mutate(dockerfile, "CGO_ENABLED=0 ", ""), /CGO_ENABLED=0 is not set/],
    ["cgo switched on", () => mutate(dockerfile, "CGO_ENABLED=0", "CGO_ENABLED=1"), /CGO_ENABLED=0 is not set/],
    ["go generate", () => mutate(dockerfile, "RUN go build", "RUN go generate ./... && go build"), /runs upstream code/],
    ["go run", () => mutate(dockerfile, "RUN go build", "RUN go run ./tools && go build"), /runs upstream code/],
    ["go test", () => mutate(dockerfile, "RUN go build", "RUN go \\\n  test ./... && go build"), /runs upstream code/],
    ["-toolexec", () => mutate(dockerfile, "go build -trimpath", "go build -toolexec=/src/x -trimpath"), /another program/],
    ["a secret mount", () => mutate(dockerfile, "RUN go build", "RUN --mount=type=secret,id=x go build"), /mounts something/],
    ["an ssh mount", () => mutate(dockerfile, "RUN go build", "RUN --mount=type=ssh go build"), /mounts something/],
    ["a syntax line", () => `# syntax=docker/dockerfile:1\n${dockerfile}`, /another Dockerfile frontend/],
    ["a third stage", () => `${dockerfile}\nFROM alpine:latest\n`, /stages are/],
    ["the checksum database switched off", () => mutate(dockerfile, "GOSUMDB=sum.golang.org", "GOSUMDB=off"), /GOSUMDB=sum\.golang\.org is not set/],
    ["a later ENV line that overrides the first", () => mutate(dockerfile, "WORKDIR /src", "ENV GOSUMDB=off CGO_ENABLED=1\nWORKDIR /src"), /not the reviewed lines: "ENV GOSUMDB=off/],
    ["modules left out of the checksum database", () => mutate(dockerfile, "GOSUMDB=sum.golang.org", "GOSUMDB=sum.golang.org GONOSUMDB=*"), /not the reviewed lines: "ENV /],
    ["the checksum database off for one command", () => mutate(dockerfile, "go mod download", "GOSUMDB=off go mod download"), /not the reviewed lines: "RUN git config/],
    ["go generate behind a flag", () => mutate(dockerfile, "RUN go build", "RUN go -C /src generate ./... && go build"), /not the reviewed lines: "RUN go -C/],
    ["a file from another image", () => mutate(dockerfile, "ENTRYPOINT", "COPY --from=docker.io/x/y:latest /a /b\nENTRYPOINT"), /not the reviewed lines: "COPY --from=docker\.io/],
    ["the last line lost", () => mutate(dockerfile, 'ENTRYPOINT ["/usr/local/bin/iron-proxy"]\n', ""), /a line is missing/],
  ] as [string, () => string, RegExp][])("row 7: %s", (_label, make, reason) => {
    expect(dockerfileProblems(make())).toEqual(expect.arrayContaining([expect.stringMatching(reason)]));
  });
});

// Guard B2. Guard 2 pins every step of every job; this names the properties those steps exist for, so a mutant is
// refused for its reason and not only for being different.
const BUILDS = /iron-proxy-build\.sh|docker\/(?:setup-buildx|build-push)-action|\bdocker\s+(?:buildx|build)\b|grype/;
const CREDENTIAL = /\bsecrets\.|github\.token|GITHUB_TOKEN|GH_TOKEN|DOPPLER|\blogin\b/;
const PUBLISH_CHAIN: [string, string | undefined][] = [["approve", undefined], ["publish-ghcr", "approve"], ["sign-ghcr", "publish-ghcr"], ["mirror-zot", "sign-ghcr"]];
function mirrorWorkflowProblems(text: string): string[] {
  const wf = parseYaml(text) as Workflow | null;
  const jobs = Object.entries(wf?.jobs ?? {});
  if (jobs.length === 0) return ["no jobs to judge"];
  const problems: string[] = [];
  const stepsOf = (j: string): Step[] => wf!.jobs[j]?.steps ?? [];
  const find = (j: string, re: RegExp): number => stepsOf(j).findIndex((s) => re.test(`${s.run ?? ""}\n${s.uses ?? ""}`));
  const body = (s: Step | undefined, want: string[], what: string) => {
    if (!s) return void problems.push(`${what} is missing`);
    if (JSON.stringify(runLines(s.run)) !== JSON.stringify(want)) problems.push(`${what} is changed`);
    if (s.if !== undefined || s["continue-on-error"] !== undefined) problems.push(`${what} can be skipped or ignored`);
  };
  const CHECK = /--mode check-candidate/;
  const checks = (j: string): number[] => stepsOf(j).flatMap((s, i) => (CHECK.test(s.run ?? "") ? [i] : []));
  const candidateCheck = (j: string, i: number | undefined, what = "the still-candidate check") => {
    const s = i === undefined ? undefined : stepsOf(j)[i];
    body(s, checkCandidate.run!, `${j}: ${what}`);
    if (s && s.env?.APPROVED_INDEX_DIGEST !== "${{ inputs.index_digest }}") problems.push(`${j}: ${what} does not get the approved digest`);
  };
  if (CREDENTIAL.test(JSON.stringify(wf!.env ?? {}))) problems.push("the workflow env holds a credential");
  for (const [j, job] of jobs) {
    const steps = job.steps ?? [];
    const perms = JSON.stringify(job.permissions ?? "default");
    const mints = /"id-token":"write"|write-all|default/.test(perms);
    const builds = steps.flatMap((s, i) => (BUILDS.test(`${s.run ?? ""}\n${s.uses ?? ""}`) ? [i] : []));
    if (mints && j !== "sign-ghcr") problems.push(`${j} can mint the signing token`);
    if (mints && builds.length > 0) problems.push(`${j} builds next to the signing token`);
    if (builds.length > 0) {
      const last = Math.max(...builds);
      if (steps.some((s, i) => i <= last && CREDENTIAL.test(JSON.stringify(s)))) problems.push(`${j}: a credential reaches a step before the build and its checks end`);
      if (job.environment !== undefined) problems.push(`${j} builds inside an environment`);
      if (/write/.test(perms) && steps.some((s) => /--rehearse\b|\bdocker\s+(?:run|start|create|exec)\b|iron-proxy\/iron-proxy\b/.test(s.run ?? ""))) problems.push(`${j} can execute the built binary`);
    }
  }
  if (JSON.stringify(wf!.jobs.rehearse?.permissions) !== '{"contents":"read"}' || CREDENTIAL.test(JSON.stringify(stepsOf("rehearse")))) {
    problems.push("rehearse, which also runs for forks, holds a token or another scope");
  }
  for (const [j, needs] of PUBLISH_CHAIN) {
    if (wf!.jobs[j]?.needs !== needs) problems.push(`${j} does not wait for ${needs ?? "nothing"}`);
    if (wf!.jobs[j]?.if !== MIRROR_IF) problems.push(`${j} runs under another condition`);
  }
  for (const [j, job] of jobs) {
    if (/"packages":"write"/.test(JSON.stringify(job.permissions ?? {})) && !PUBLISH_CHAIN.some(([c]) => c === j)) problems.push(`${j} can publish without the approval`);
  }
  if (wf!.jobs.approve?.environment !== APPROVAL_ENV) problems.push("approve does not wait in the approval environment");
  body(stepsOf("approve")[0], APPROVAL_BODY, "approve: the live check of the environment");
  for (const j of ["approve", "sign-ghcr"]) candidateCheck(j, checks(j)[0]);
  if (find("sign-ghcr", CHECK) > find("sign-ghcr", /--mode sign-ghcr/)) problems.push("sign-ghcr reads main only after the signature");
  const push = find("publish-ghcr", /--mode publish-ghcr/);
  // Twice: a withdrawn candidate is not built, and one withdrawn during the build and the scan is not pushed.
  candidateCheck("publish-ghcr", checks("publish-ghcr").find((i) => i < find("publish-ghcr", BUILDS)), "the still-candidate check before the build");
  candidateCheck("publish-ghcr", checks("publish-ghcr").find((i) => i === push - 1), "the still-candidate check right before the push");
  const order: [string, RegExp][] = [["the build", /iron-proxy-build\.sh --recipe/], ["the scan", /iron-proxy-build\.sh --scan/], ["the builder's removal", /docker buildx rm/]];
  let prev = -1;
  for (const [what, re] of order) {
    const at = find("publish-ghcr", re);
    if (at < 0 || at <= prev || at >= push) problems.push(`publish-ghcr: ${what} is missing or out of order`);
    prev = at;
  }
  for (const j of ["rehearse", "publish-ghcr"]) {
    const up = find(j, /iron-proxy-build\.sh --check-upstream/);
    if (up < 0 || up > find(j, /iron-proxy-build\.sh --recipe/)) problems.push(`${j} does not check upstream's history before the build`);
  }
  return problems;
}
// The ancestry check reads its own clone, never fetches a missing commit on demand, and fails on either answer.
function upstreamCheckProblems(script: string): string[] {
  const m = /^if \[\[ "\$MODE" == "upstream" \]\]; then\n([\s\S]*?)\n^fi$/m.exec(script);
  if (!m) return ["no upstream check found"];
  const block = m[1].replace(/\\\n\s*/g, "");
  const problems: string[] = [];
  if (/\$\{?(?:OUT|SRC)\b/.test(block)) problems.push("it reads the build's own clone");
  if (!/git clone [^\n]*--single-branch --branch main "\$\{R\[SOURCE_REPO\]\}" "\$scratch\/up\.git"/.test(block)) problems.push("it does not clone upstream's main on its own");
  const lazy = block.indexOf("export GIT_NO_LAZY_FETCH=1");
  const ask = (a: string, b: string) => block.indexOf(`git -C "$scratch/up.git" merge-base --is-ancestor "\${R[${a}]}" ${b} 2>/dev/null || fail upstream `);
  const [onMain, afterTag] = [ask("SOURCE_COMMIT", "refs/heads/main"), ask("BASE_TAG_COMMIT", '"${R[SOURCE_COMMIT]}"')];
  if (onMain < 0) problems.push("a commit that is not on upstream's main passes");
  if (afterTag < 0) problems.push("a commit that is not after the tag passes");
  if (lazy < 0 || lazy > onMain) problems.push("a missing commit is fetched on demand, from a fork too");
  return problems;
}
const missingPaths = (text: string): string[] => {
  const paths = (parseYaml(text) as { on?: { pull_request?: { paths?: string[] } } } | null)?.on?.pull_request?.paths ?? [];
  return BUILD_PATHS.filter((p) => !paths.includes(p));
};

describe("Guard B2 — no credential near a foreign build, no build near the signing token (#14436)", () => {
  const text = read(WORKFLOW);
  const script = read(BUILD_SCRIPT);
  // Edit the parsed workflow, so a row is a change of structure and not of spelling.
  type Edit = (wf: Workflow) => void;
  const edited = (edit: Edit): string => {
    const wf = parseYaml(text) as Workflow;
    const before = JSON.stringify(wf);
    edit(wf);
    if (JSON.stringify(wf) === before) throw new Error("the mutant changed nothing");
    return JSON.stringify(wf);
  };
  const at = (wf: Workflow, j: string, re: RegExp): number => {
    const i = wf.jobs[j].steps!.findIndex((s) => re.test(`${s.name ?? ""} ${s.run ?? ""}`));
    if (i < 0) throw new Error(`no step ${re} in ${j}`);
    return i;
  };
  const step = (wf: Workflow, j: string, re: RegExp): Step => wf.jobs[j].steps![at(wf, j, re)];
  const move = (wf: Workflow, j: string, re: RegExp, before: RegExp | null) => {
    const [s] = wf.jobs[j].steps!.splice(at(wf, j, re), 1);
    wf.jobs[j].steps!.splice(before ? at(wf, j, before) : wf.jobs[j].steps!.length, 0, s);
  };
  const drop = (wf: Workflow, j: string, re: RegExp) => void wf.jobs[j].steps!.splice(at(wf, j, re), 1);
  const grant = (wf: Workflow, j: string, scope: Record<string, string>) => void (wf.jobs[j].permissions = { ...(wf.jobs[j].permissions as object), ...scope });

  it("the committed workflow has every property; a longer limit and a comment change nothing", () => {
    expect(mirrorWorkflowProblems(text)).toEqual([]);
    expect(mirrorWorkflowProblems(`# a comment\n${mutate(text, "timeout-minutes: 90", "timeout-minutes: 120")}`)).toEqual([]);
    expect(upstreamCheckProblems(script)).toEqual([]);
  });

  const CHECK = /--mode check-candidate/;
  const BUILD = /iron-proxy-build\.sh --recipe/;
  const rows: [string, Edit, RegExp][] = [
    ["1 publish-ghcr gets id-token", (w) => grant(w, "publish-ghcr", { "id-token": "write" }), /publish-ghcr can mint the signing token/],
    ["1 verify gets id-token", (w) => grant(w, "verify", { "id-token": "write" }), /verify can mint the signing token/],
    ["1 mirror-zot gets every scope", (w) => void (w.jobs["mirror-zot"].permissions = "write-all"), /mirror-zot can mint the signing token/],
    ["2 the push moved above the build", (w) => move(w, "publish-ghcr", /--mode publish-ghcr/, BUILD), /publish-ghcr: a credential reaches a step before/],
    ["2 a token env on the build step", (w) => void (step(w, "publish-ghcr", BUILD).env!.GITHUB_TOKEN = "${{ secrets.GITHUB_TOKEN }}"), /publish-ghcr: a credential reaches a step before/],
    ["2 a registry login before the build", (w) => void w.jobs["publish-ghcr"].steps!.unshift({ name: "x", run: "docker login ghcr.io" }), /publish-ghcr: a credential reaches a step before/],
    ["2 a token for the whole workflow", (w) => void (w.env!.GITHUB_TOKEN = "${{ github.token }}"), /the workflow env holds a credential/],
    ["2 rehearse gets a token", (w) => void (step(w, "rehearse", /--mode rehearse/).env = { GITHUB_TOKEN: "${{ github.token }}" }), /rehearse, which also runs for forks/],
    ["2 rehearse gets packages", (w) => grant(w, "rehearse", { packages: "read" }), /rehearse, which also runs for forks/],
    ["3 a build in sign-ghcr", (w) => void w.jobs["sign-ghcr"].steps!.push({ name: "x", run: "docker build ." }), /sign-ghcr builds next to the signing token/],
    ["3 the build script in sign-ghcr", (w) => void w.jobs["sign-ghcr"].steps!.push({ name: "x", run: "bash scripts/iron-proxy-build.sh --recipe a --out b" }), /sign-ghcr builds next to the signing token/],
    ...(["publish-ghcr", "sign-ghcr", "mirror-zot"] as const).flatMap((j): [string, Edit, RegExp][] => [
      [`4 ${j} without needs`, (w) => void delete w.jobs[j].needs, new RegExp(`${j} does not wait for`)],
      ...["always()", "!cancelled()", "failure()"].map((f): [string, Edit, RegExp] => [`4 ${j} under ${f}`, (w) => void (w.jobs[j].if = `${f} && ${MIRROR_IF}`), new RegExp(`${j} runs under another condition`)]),
    ]),
    ["4 a job outside the chain that can write packages", (w) => grant(w, "verify", { packages: "write" }), /verify can publish without the approval/],
    ["5 the reviewer check removed", (w) => { const s = step(w, "approve", /gh api/); s.run = mutate(s.run!, /jq -e '\[\.protection_rules\[\]\? \| select[\s\S]*?exit 1; \}\n/, ""); }, /the live check of the environment is changed/],
    ["5 the branch check removed", (w) => { const s = step(w, "approve", /gh api/); s.run = mutate(s.run!, /jq -es 'map\(\.branch_policies[\s\S]*?exit 1; \}\n/, ""); }, /the live check of the environment is changed/],
    ["5 a check softened with || true", (w) => { const s = step(w, "approve", /gh api/); s.run = mutate(s.run!, "exit 1; }", "true; }"); }, /the live check of the environment is changed/],
    ["5 the check under a step condition", (w) => void (step(w, "approve", /gh api/).if = "false"), /the live check of the environment can be skipped/],
    ["5 the check with continue-on-error", (w) => void (step(w, "approve", /gh api/)["continue-on-error"] = true), /the live check of the environment can be skipped/],
    ["5 the digest not passed", (w) => void delete step(w, "approve", CHECK).env, /approve: the still-candidate check does not get the approved digest/],
    ["5 another environment", (w) => void (w.jobs.approve.environment = "infra-privileged"), /approve does not wait in the approval environment/],
    ["6 the scan removed", (w) => drop(w, "publish-ghcr", /--scan/), /publish-ghcr: the scan is missing or out of order/],
    ["6 the scan after the push", (w) => move(w, "publish-ghcr", /--scan/, null), /publish-ghcr: the scan is missing or out of order/],
    ["6 the build, with its sha256 check, after the push", (w) => move(w, "publish-ghcr", BUILD, null), /publish-ghcr: the build is missing or out of order/],
    ["6 the builder still running at the push", (w) => drop(w, "publish-ghcr", /docker buildx rm/), /publish-ghcr: the builder's removal is missing/],
    ["7 publish-ghcr in an environment with secrets", (w) => void (w.jobs["publish-ghcr"].environment = "infra-privileged"), /publish-ghcr builds inside an environment/],
    ...(["approve", "sign-ghcr"] as const).map((j): [string, Edit, RegExp] => [`9 the still-candidate check removed from ${j}`, (w) => drop(w, j, CHECK), new RegExp(`${j}: the still-candidate check is missing`)]),
    ["9 publish-ghcr without the check before the build", (w) => drop(w, "publish-ghcr", CHECK), /publish-ghcr: the still-candidate check before the build is missing/],
    ["9 publish-ghcr without the check right before the push", (w) => { const s = w.jobs["publish-ghcr"].steps!; s.splice(s.findLastIndex((x) => CHECK.test(x.run ?? "")), 1); }, /publish-ghcr: the still-candidate check right before the push is missing/],
    ["9 the second check without the digest", (w) => void delete w.jobs["publish-ghcr"].steps!.findLast((x) => CHECK.test(x.run ?? ""))!.env, /right before the push does not get the approved digest/],
    ["9 the check after the signature", (w) => move(w, "sign-ghcr", CHECK, null), /sign-ghcr reads main only after the signature/],
    ["10 publish-ghcr runs the binary through the script", (w) => { const s = step(w, "publish-ghcr", BUILD); s.run = mutate(s.run!, '/iron-proxy"', '/iron-proxy" --rehearse'); }, /publish-ghcr can execute the built binary/],
    ["10 publish-ghcr runs the binary itself", (w) => void w.jobs["publish-ghcr"].steps!.push({ name: "x", run: '"$RUNNER_TEMP/iron-proxy/iron-proxy" --version' }), /publish-ghcr can execute the built binary/],
    ...(["rehearse", "publish-ghcr"] as const).map((j): [string, Edit, RegExp] => [`11 the ancestry check removed from ${j}`, (w) => drop(w, j, /--check-upstream/), new RegExp(`${j} does not check upstream's history`)]),
    ["12 no jobs", (w) => void (w.jobs = {}), /no jobs to judge/],
  ];
  it("no row is lost", () => expect(rows.length).toBeGreaterThanOrEqual(47));
  it.each(rows)("row %s", (_label, edit, reason) => {
    expect(mirrorWorkflowProblems(edited(edit))).toEqual(expect.arrayContaining([expect.stringMatching(reason)]));
  });
  it("the workflow, its checks and Terraform name one approval environment", () => {
    const tf = read(path.join(REPO_ROOT, "apps/web-platform/infra/iron-proxy-publish-approval-environment.tf"));
    expect([...tf.matchAll(/^ {2}environment\s*=\s*"([^"]*)"$/gm)].map((m) => m[1])).toEqual([APPROVAL_ENV]);
  });
  it("row 12: empty text", () => expect(mirrorWorkflowProblems("")).toEqual(["no jobs to judge"]));

  it.each(BUILD_PATHS)("row 8: %s starts both the rehearsal and the measurement", (p) => {
    for (const f of [WORKFLOW, MEASURE_WF]) {
      const t = read(f);
      expect(missingPaths(t), path.basename(f)).toEqual([]);
      expect(missingPaths(mutate(t, new RegExp(`^\\s*- ["']${reEscape(p)}["']\\n`, "m"), "")), path.basename(f)).toEqual([p]);
    }
  });

  it.each([
    ["in the build's own clone", () => mutate(script, 'git -C "$scratch/up.git" merge-base', 'git -C "$OUT/src" merge-base'), /the build's own clone/],
    ["with lazy fetching left on", () => mutate(script, "  export GIT_NO_LAZY_FETCH=1\n", ""), /fetched on demand/],
    ["without the main check", () => mutate(script, "refs/heads/main 2>/dev/null \\\n    || fail upstream", "refs/heads/main 2>/dev/null \\\n    || echo"), /not on upstream's main passes/],
    ["without the tag check", () => mutate(script, '"${R[SOURCE_COMMIT]}" 2>/dev/null \\\n    || fail upstream', '"${R[SOURCE_COMMIT]}" 2>/dev/null \\\n    || echo'), /not after the tag passes/],
    ["gone", () => "", /no upstream check found/],
  ] as [string, () => string, RegExp][])("row 11: the ancestry check %s", (_label, make, reason) => {
    expect(upstreamCheckProblems(make())).toEqual(expect.arrayContaining([expect.stringMatching(reason)]));
  });
});

// Guard B3. Closed sets, so a new way in is a change of a list and not a gap in a pattern: the jobs that may write
// packages, the actions of each workflow that builds the image or fetches the binary for a test, and the steps of the
// release that touch the fetched binary. Stated limit: a `run` line in a reviewed file (`gh release upload`, `base64`, `curl`) is caught by review.
const PACKAGE_WRITERS = [
  "build-inngest-bootstrap-image.yml build",
  "build-inngest-config-bundle.yml build-sign-publish",
  "iron-proxy-image-mirror.yml publish-ghcr",
  "iron-proxy-image-mirror.yml sign-ghcr",
  "reusable-release.yml release",
  "version-bump-and-release.yml release",
  "web-platform-release.yml deploy",
  "web-platform-release.yml migrate",
  "web-platform-release.yml notify-gated",
  "web-platform-release.yml release",
  "web-platform-release.yml verify-doppler-secrets",
  "web-platform-release.yml verify-peer-deploy",
];
// A grant at the top of the file counts for every job without a block of its own.
function packageWriters(files: { path: string; text: string }[]): string[] {
  const writes = (p: unknown) => p === "write-all" || (typeof p === "object" && p !== null && (p as Record<string, string>).packages === "write");
  return files.flatMap((f) => {
    const wf = parseYaml(f.text) as Workflow | null;
    // Without a block at either level a job gets the repository's default token, whose scopes are a setting outside this tree.
    const may = (p: unknown) => writes(p) || (p === undefined && (wf?.permissions === undefined || writes(wf.permissions)));
    return Object.entries(wf?.jobs ?? {}).flatMap(([j, job]) => (may(job.permissions) ? [`${f.path} ${j}`] : []));
  }).sort();
}
// In lower case, as GitHub compares them. No upload action is here, and setup-node caches npm only.
// Only the mirror workflow may open the bridge to zot; any other file gets the measurement's list.
const MIRROR_ACTIONS = ["./.github/actions/cf-tunnel-registry-bridge", "actions/checkout", "docker/setup-buildx-action", "dopplerhq/cli-action", "sigstore/cosign-installer"];
const MEASURE_ACTIONS = ["actions/checkout", "actions/setup-node", "docker/build-push-action", "docker/setup-buildx-action", "sigstore/cosign-installer"];
const injectorActions = (file: string) => (file === path.basename(WORKFLOW) ? MIRROR_ACTIONS : MEASURE_ACTIONS);
// The release job reads the published, private image. No step but the fetch, the build and the two failure notices may
// name the folder or the fetch step, no step may use another action, and the one upload holds only the release-outputs file.
const RELEASE_ACTIONS = ["./.github/actions/cf-tunnel-registry-bridge", "./.github/actions/notify-ops-email", "actions/checkout", "actions/upload-artifact", "docker/build-push-action", "docker/login-action", "docker/setup-buildx-action", "dopplerhq/cli-action", "sigstore/cosign-installer"];
// The build puts the binary into the application image, so its tags are read too, and no step may have a `with.outputs`.
// Not read here: a `run` line that pushes an image by itself, an input name in another letter case, a job that calls another
// workflow, job outputs, and the default of the docker_image input.
const RELEASE_TAGS = ["${{ inputs.docker_image }}:v${{ steps.version.outputs.next }}", "${{ inputs.docker_image }}:${{ github.sha }}", "${{ github.ref == 'refs/heads/main' && format('{0}:latest', inputs.docker_image) || '' }}"];
const RELEASE_FETCH_STEPS = ["Fetch and verify the egress injector binary", "Build and push Docker image", "Email notification (release FAILED)", "Post to Slack (release BLOCKED)"];
// Each of these scripts leaves a copy of the binary in the job that runs it.
const INJECTOR_SCRIPTS = /iron-proxy-build\.sh|fetch-iron-proxy-binary\.sh|egress-chain\/measure\.test\.sh/;
function releaseCopyProblems(text: string): string[] {
  const steps = Object.values((parseYaml(text) as Workflow).jobs).flatMap((j) => j.steps ?? []);
  const named = steps.filter((s) => INJECTOR_SCRIPTS.test(JSON.stringify(s)) || /egress-injector|iron_proxy_fetch/.test(JSON.stringify(s))).map((s) => s.name ?? "a step without a name");
  const used = steps.flatMap((s) => (s.uses ? [{ name: s.name, action: s.uses.replace(/@.*$/, "").toLowerCase(), path: String(s.with?.path) }] : []));
  const tags = steps.flatMap((s) => String(s.with?.tags ?? "").split("\n").map((l) => l.trim()).filter((l) => l !== ""));
  const stored = used.filter((u) => u.action === "actions/upload-artifact").map((u) => `${u.name}: ${u.path}`);
  return [
    ...used.filter((u) => !RELEASE_ACTIONS.includes(u.action)).map((u) => `${u.name}: ${u.action} is not a reviewed action`),
    ...tags.filter((l) => !RELEASE_TAGS.includes(l)).map((l) => `${l}: not a reviewed tag`),
    ...steps.filter((s) => s.with?.outputs !== undefined).map((s) => `${s.name ?? "a step without a name"}: sets its own outputs, a second destination`),
    ...steps.filter((s) => ![undefined, "type=inline"].includes(s.with?.["cache-to"] as string | undefined)).map((s) => `${s.name ?? "a step without a name"}: writes a build cache`),
    ...named.filter((n) => !RELEASE_FETCH_STEPS.includes(n)).map((n) => `${n}: names the binary or a script that gets it`),
    ...RELEASE_FETCH_STEPS.filter((n) => named.filter((m) => m === n).length !== 1).map((n) => `${n}: not found exactly once`),
    ...stored.filter((s) => s !== "Upload release outputs artifact: ${{ runner.temp }}/release-outputs/release-outputs.json").map((s) => `${s}: stored outside the job`),
  ];
}
function publicCopyProblems(files: { path: string; text: string }[]): string[] {
  const problems: string[] = [];
  let judged = 0;
  for (const f of files) {
    const jobs = Object.values((parseYaml(f.text) as Workflow | null)?.jobs ?? {});
    // The release has its own checker (releaseCopyProblems, same scripts); every other workflow that builds or fetches the binary is judged here.
    if (f.path === "reusable-release.yml") continue;
    const code = JSON.stringify(jobs);
    if (!INJECTOR_SCRIPTS.test(code)) continue;
    judged++;
    for (const job of jobs) {
      const called = (job as { uses?: string }).uses;
      if (called !== undefined) problems.push(`${f.path}: calls the workflow ${called}`);
      for (const s of job.steps ?? []) {
        const name = (s.uses ?? "").replace(/@.*$/, "").toLowerCase();
        const all = JSON.stringify(s);
        if (s.uses !== undefined && !injectorActions(f.path).includes(name)) problems.push(`${f.path}: ${name} is not a reviewed action`);
        if (/cache-to|type=gha\b/i.test(all)) problems.push(`${f.path}: a build cache is written`);
        if (!["undefined", "false"].includes(String(s.with?.push)) || /type=registry|--push\b/.test(all) || s.with?.outputs !== undefined) problems.push(`${f.path}: a build is pushed`);
        if (name === "docker/build-push-action" && s.env?.DOCKER_BUILD_RECORD_UPLOAD !== "false") problems.push(`${f.path}: the build record is uploaded`);
      }
    }
  }
  if (judged === 0) problems.push("no workflow that builds or fetches the injector was found");
  return problems;
}

describe("Guard B3 — no public copy of the injector, and no other job that can publish it (#14436)", () => {
  const dir = path.join(REPO_ROOT, ".github/workflows");
  const files = readdirSync(dir).filter((f) => /\.ya?ml$/.test(f)).map((f) => ({ path: f, text: read(path.join(dir, f)) }));
  const measure = path.basename(MEASURE_WF);
  // Edit one parsed workflow; an edit that changes nothing is an error.
  const withEdit = (name: string, edit: (wf: Workflow) => void) =>
    files.map((f) => {
      if (f.path !== name) return f;
      const wf = parseYaml(f.text) as Workflow;
      const before = JSON.stringify(wf);
      edit(wf);
      if (JSON.stringify(wf) === before) throw new Error(`the edit of ${name} changed nothing`);
      return { ...f, text: JSON.stringify(wf) };
    });
  const withStep = (name: string, job: string, step: Step) => withEdit(name, (wf) => void wf.jobs[job].steps!.push(step));
  const other = (wf: object) => [...files, { path: "other.yml", text: JSON.stringify(wf) }];

  it("the jobs that can write packages are the reviewed ones", () => {
    expect(files.length).toBeGreaterThan(20);
    expect(packageWriters(files)).toEqual(PACKAGE_WRITERS);
  });
  it.each([
    ["a new job in the measurement workflow", () => withEdit(measure, (w) => void (w.jobs.x = { permissions: { packages: "write" }, steps: [] } as never)), `${measure} x`],
    ["a new job in a file that already has one", () => withEdit("reusable-release.yml", (w) => void (w.jobs.x = { permissions: { packages: "write" }, steps: [] } as never)), "reusable-release.yml x"],
    ["every scope", () => other({ jobs: { a: { permissions: "write-all" } } }), "other.yml a"],
    ["a job with the repository's default token", () => other({ jobs: { a: { steps: [] } } }), "other.yml a"],
    ["a grant for a whole file", () => other({ permissions: { packages: "write" }, jobs: { a: {}, b: { permissions: {} } } }), "other.yml a"],
    ["a new job that inherits the grant of its file", () => withEdit("web-platform-release.yml", (w) => void (w.jobs.x = { steps: [] } as never)), "web-platform-release.yml x"],
  ] as [string, () => typeof files, string][])("reports %s", (_label, make, who) => {
    expect(packageWriters(make()).filter((w) => !PACKAGE_WRITERS.includes(w))).toEqual([who]);
  });

  it("no workflow that builds or fetches it for tests can cache, upload or push it; reusable-release.yml is not one of them", () => {
    expect(files.map((f) => f.path)).toEqual(expect.arrayContaining([WORKFLOW_FILE, measure, "reusable-release.yml"]));
    expect(publicCopyProblems(files)).toEqual([]);
    // It judges both workflows, each on its own.
    for (const name of [WORKFLOW_FILE, measure]) expect(publicCopyProblems(files.filter((f) => f.path === name)), name).toEqual([]);
    expect(publicCopyProblems(files.filter((f) => f.path === "reusable-release.yml"))).toEqual(["no workflow that builds or fetches the injector was found"]);
    // Every action on the list is used, so a dropped one leaves the list too.
    for (const [name, actions] of [[WORKFLOW_FILE, MIRROR_ACTIONS], [measure, MEASURE_ACTIONS]] as [string, string[]][]) {
      const jobs = Object.values((parseYaml(files.find((f) => f.path === name)!.text) as Workflow).jobs);
      const used = jobs.flatMap((j) => (j.steps ?? []).flatMap((s) => (s.uses ? [s.uses.replace(/@.*$/, "").toLowerCase()] : [])));
      expect([...new Set(used)].sort(), name).toEqual(actions);
    }
  });
  it("the release stores nothing of the binary it fetched", () => {
    const release = (step?: Step) => releaseCopyProblems((step ? withStep("reusable-release.yml", "release", step) : files).find((f) => f.path === "reusable-release.yml")!.text);
    expect(release()).toEqual([]);
    expect(release({ name: "x", uses: "actions/cache@x", with: { path: "${{ runner.temp }}/egress-injector", key: "k" } })).toEqual([
      "x: actions/cache is not a reviewed action", "x: names the binary or a script that gets it",
    ]);
    expect(release({ name: "x", uses: "softprops/action-gh-release@x", with: { files: "${{ runner.temp }}/**" } })).toEqual(["x: softprops/action-gh-release is not a reviewed action"]);
    expect(release({ name: "x", with: { tags: `${RELEASE_TAGS[1]}\nghcr.io/jikig-ai/other:v1` } })).toEqual(["ghcr.io/jikig-ai/other:v1: not a reviewed tag"]);
    expect(release({ name: "x", with: { outputs: "type=registry,name=ghcr.io/jikig-ai/other:v1" } })).toEqual(["x: sets its own outputs, a second destination"]);
    // Read from the parsed file, so every YAML spelling of the value counts.
    const images = (all: typeof files) =>
      all.flatMap((f) => {
        const jobs = Object.values((parseYaml(f.text) as Workflow | null)?.jobs ?? {});
        return jobs.map((j) => j.with?.docker_image).filter((v) => v !== undefined).map((v) => `${f.path} ${v}`);
      });
    const reviewed = "web-platform-release.yml ghcr.io/jikig-ai/soleur-web-platform";
    expect(images(files)).toEqual([reviewed]);
    expect(images(other({ jobs: { a: { with: { docker_image: "ghcr.io/jikig-ai/other" } } } }))).toEqual([reviewed, "other.yml ghcr.io/jikig-ai/other"]);
    expect(release({ name: RELEASE_FETCH_STEPS[1], run: 'cp -R "$RUNNER_TEMP/egress-injector" .' })).toEqual([`${RELEASE_FETCH_STEPS[1]}: not found exactly once`]);
    expect(release({ name: "x", uses: "actions/upload-artifact@x", with: { path: "${{ runner.temp }}" } })).toEqual(["x: ${{ runner.temp }}: stored outside the job"]);
    expect(release({ name: "x", run: 'cat "$RUNNER_TEMP/egress-injector/iron-proxy" | base64' })).toEqual(["x: names the binary or a script that gets it"]);
    for (const run of ["bash scripts/iron-proxy-build.sh --recipe a --out b && docker buildx build --push b", "bash apps/web-platform/infra/fetch-iron-proxy-binary.sh --mode release --out b"]) {
      expect(release({ name: "x", run }), run).toEqual(["x: names the binary or a script that gets it"]);
    }
    expect(release({ name: "x", with: { "cache-to": "type=registry,ref=ghcr.io/jikig-ai/other" } })).toEqual(["x: writes a build cache"]);
    expect(releaseCopyProblems("jobs: {}")).toHaveLength(RELEASE_FETCH_STEPS.length);
  });
  it("the local actions of these jobs run no action but the Doppler CLI", () => {
    const nested = (action: string) =>
      (parseYaml(read(path.join(REPO_ROOT, action, "action.yml"))) as { runs: { steps: Step[] } }).runs.steps.flatMap((s) => (s.uses ? [s.uses.replace(/@.*$/, "").toLowerCase()] : []));
    expect(RELEASE_ACTIONS.filter((a) => a.startsWith("./")).map(nested)).toEqual([["dopplerhq/cli-action"], []]);
  });
  it("Docker Hub's name is found as a default value and as a mirror host, and not inside another word", () => {
    for (const v of ["docker.io/x", 'REG="${X:-docker.io}"', 'REG="${X-docker.io}"', "https://registry-1.docker.io/v2/"]) expect(namesDockerHub(v), v).toBe(true);
    for (const v of ["vnd.docker.image", "mydocker.io", "docker.iox"]) expect(namesDockerHub(v), v).toBe(false);
  });
  it("a release-mode fetch in another workflow is judged too", () => {
    const steps = [{ run: 'bash apps/web-platform/infra/fetch-iron-proxy-binary.sh --mode release --out "$RUNNER_TEMP/x"' }, { uses: "actions/cache@x", with: { path: "x", key: "k" } }];
    expect(publicCopyProblems(other({ jobs: { a: { steps } } }))).toEqual(["other.yml: actions/cache is not a reviewed action"]);
  });
  it("setup-node's npm cache passes", () => {
    expect(publicCopyProblems(withStep(measure, "runner-build", { uses: "actions/setup-node@x", with: { cache: "npm" } }))).toEqual([]);
  });
  it.each([
    ["1 actions/cache", measure, "runner-build", { uses: "actions/cache@x", with: { path: "x", key: "k" } }, /actions\/cache is not a reviewed action/],
    ["1 actions/cache/save", WORKFLOW_FILE, "publish-ghcr", { uses: "actions/cache/save@x", with: { path: "x", key: "k" } }, /actions\/cache\/save is not/],
    ["1 another publisher's cache", measure, "runner-build", { uses: "buildjet/cache@v4" }, /buildjet\/cache is not/],
    ["1 a cache in capitals", measure, "runner-build", { uses: "Actions/Cache@x" }, /actions\/cache is not/],
    ["2 an upload", measure, "premise-probe", { uses: "actions/upload-artifact@x", with: { path: "a.json" } }, /actions\/upload-artifact is not/],
    ["2 an upload to Pages", measure, "premise-probe", { uses: "actions/upload-pages-artifact@x", with: { path: "x" } }, /upload-pages-artifact is not/],
    ["2 a local action", measure, "premise-probe", { uses: "./.github/actions/x" }, /\.\/\.github\/actions\/x is not/],
    ["3 setup-go", WORKFLOW_FILE, "rehearse", { uses: "actions/setup-go@x" }, /actions\/setup-go is not/],
    ["3 a cache-to option", measure, "runner-build", { uses: "docker/build-push-action@x", env: { DOCKER_BUILD_RECORD_UPLOAD: "false" }, with: { "cache-to": "type=local,dest=x" } }, /a build cache is written/],
    ["3 a type=gha flag in a run step", WORKFLOW_FILE, "rehearse", { run: "docker buildx build --cache-from type=gha ." }, /a build cache is written/],
    ["3 a pushed build", measure, "runner-build", { uses: "docker/build-push-action@x", env: { DOCKER_BUILD_RECORD_UPLOAD: "false" }, with: { push: true } }, /a build is pushed/],
    ["3 a build pushed through outputs", measure, "runner-build", { uses: "docker/build-push-action@x", env: { DOCKER_BUILD_RECORD_UPLOAD: "false" }, with: { push: false, outputs: "type=image,name=ttl.sh/x/y,push=true" } }, /a build is pushed/],
    ["3 the bridge to zot in the measurement", measure, "runner-build", { uses: "./.github/actions/cf-tunnel-registry-bridge" }, /cf-tunnel-registry-bridge is not/],
    ["3 an uploaded build record", measure, "runner-build", { uses: "docker/build-push-action@x" }, /the build record is uploaded/],
  ] as [string, string, string, Step, RegExp][])("row %s", (_label, name, job, step, reason) => {
    expect(publicCopyProblems(withStep(name, job, step))).toEqual([expect.stringMatching(reason)]);
  });
  it.each([
    ["the build script", "bash scripts/iron-proxy-build.sh --recipe x --out y"],
    ["a quoted test fetch", 'bash apps/web-platform/infra/fetch-iron-proxy-binary.sh --mode "test" --out x'],
    ["a test fetch through a variable", 'bash apps/web-platform/infra/fetch-iron-proxy-binary.sh --mode "$MODE" --out x'],
    ["the measurement script, which fetches", "bash apps/web-platform/test/infra/egress-chain/measure.test.sh"],
    ["a release fetch next to a test fetch", "fetch-iron-proxy-binary.sh --mode release --out x\nfetch-iron-proxy-binary.sh --mode test --out x"],
  ])("row 4: a second workflow with %s and a cache", (_label, run) => {
    expect(publicCopyProblems(other({ jobs: { a: { steps: [{ run }, { uses: "actions/cache@x" }] } } }))).toEqual(["other.yml: actions/cache is not a reviewed action"]);
  });
  it("row 4: a workflow that hands the build to another workflow", () => {
    expect(publicCopyProblems(other({ jobs: { a: { steps: [{ run: "scripts/iron-proxy-build.sh" }] }, b: { uses: "./.github/workflows/x.yml" } } }))).toEqual(["other.yml: calls the workflow ./.github/workflows/x.yml"]);
  });
  it("row 5: a search that matches no file", () => expect(publicCopyProblems([])).toEqual([expect.stringMatching(/was found$/)]));
});

// Guard B4. Guard 2b pins the statements; this runs the engine's own blocks on every answer.
describe("Guard B4 — a tag never changes its bytes, and verify means the pin (#14436)", () => {
  const text = read(ENGINE);
  const failLine = /^fail\(\) \{.*\}$/m.exec(text)![0];
  const fn = (t: string, name: string): string => {
    const m = new RegExp(`^${name}\\(\\) \\{\\n[\\s\\S]*?\\n\\}$`, "m").exec(t);
    if (!m) throw new Error(`${name}() not found in the engine`);
    return m[0];
  };
  const bash = (script: string, env: Record<string, string> = {}) => spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 15_000, env: cleanEnv(env) });
  const PIN = { digest: `sha256:${"1".repeat(64)}`, tag: "v0.56.0" };
  const CAND = { digest: `sha256:${"2".repeat(64)}`, tag: "v0.65.0-soleur.1" };
  // A rehearsal without a candidate: the pin's tag, and the digest of the layout that was built.
  const BUILT = { digest: `sha256:${"3".repeat(64)}`, tag: PIN.tag };

  // What the selection block picks for each mode, with and without a candidate.
  const selectionProblems = (engine: string): string[] => {
    const block = /^# --- selection:[\s\S]*?^# --- end of selection$/m.exec(engine)?.[0];
    if (!block) return ["no selection block found"];
    const code = normaliseEngine(block).map(collapse).filter(Boolean);
    const problems = JSON.stringify(code) === JSON.stringify(SELECTION) ? [] : ["the selection block is not its reviewed lines"];
    const want: [string, typeof PIN | null, typeof PIN | null][] = [
      // mode, with a candidate, with candidate = none
      ["verify", PIN, PIN], ["rehearse", CAND, BUILT], ["check-candidate", CAND, null], ["publish-ghcr", CAND, null],
      ["sign-ghcr", CAND, null], ["mirror-zot", CAND, null], ["verify-candidate", CAND, null], ["print-candidate", CAND, null],
    ];
    const script = want.flatMap(([mode]) => [CAND.tag, "none"].map((c) =>
      `( MODE=${mode} CANDIDATE=${c}\n${block}\nprintf '%s %s %s %s\\n' ${mode} ${c} "$DIGEST" "$MIRROR_TAG" ) 2>/dev/null || printf '%s %s refused\\n' ${mode} ${c}`)).join("\n");
    const out = bash(`set -euo pipefail\n${failLine}\nPIN_DIGEST=${PIN.digest} PIN_TAG=${PIN.tag}\nrecipe_digest() { [[ "$1" == ${CAND.tag} ]] && printf '%s' ${CAND.digest}; }\nlayout_digest() { printf '%s' ${BUILT.digest}; }\n${script}\n`).stdout;
    for (const [mode, withOne, without] of want) {
      for (const [c, w] of [[CAND.tag, withOne], ["none", without]] as const) {
        const line = `${mode} ${c} ${w ? `${w.digest} ${w.tag}` : "refused"}`;
        if (!out.split("\n").includes(line)) problems.push(`${mode} with candidate ${c} does not select ${w === BUILT ? "the built digest" : w ? w.tag : "nothing"}`);
      }
    }
    // No layout: the rehearsal stops, it does not go on with an empty digest.
    const none = bash(`set -euo pipefail\n${failLine}\nPIN_DIGEST=${PIN.digest} PIN_TAG=${PIN.tag} MODE=rehearse CANDIDATE=none\nlayout_digest() { fail layout x; }\n${block}\necho WENT-ON`);
    if (none.status !== 1 || none.stdout.includes("WENT-ON")) problems.push("a rehearsal without a layout goes on");
    return problems;
  };
  it("verify selects the pin; every publishing mode selects the candidate and refuses when there is none; a rehearsal without one takes the pin's tag and the built digest", () => {
    expect(selectionProblems(text)).toEqual([]);
  });
  it.each([
    ["5 verify resolves the candidate", () => mutate(text, "  verify:*) DIGEST", "  verify:none) DIGEST"), /^verify with candidate v0\.65\.0-soleur\.1 does not select v0\.56\.0$/],
    ["5 verify-candidate resolves the pin", () => mutate(text, "  verify:*) DIGEST", "  verify*:*) DIGEST"), /^verify-candidate with candidate v0\.65\.0-soleur\.1 does not select v0\.65\.0-soleur\.1$/],
    ["6 a publishing mode falls back to the pin", () => mutate(text, "  verify:*) DIGEST", "  verify:* | *:none) DIGEST"), /^publish-ghcr with candidate none does not select nothing$/],
    ["6 verify-candidate falls back to the pin", () => mutate(text, "  verify:*) DIGEST", "  verify:* | verify-candidate:none) DIGEST"), /^verify-candidate with candidate none does not select nothing$/],
    ["7 a rehearsal without a candidate expects the pin's digest, which a newer BuildKit does not give", () => mutate(text, 'rehearse:none) DIGEST="$(layout_digest)"', 'rehearse:none) DIGEST="$PIN_DIGEST"'), /^rehearse with candidate none does not select the built digest$/],
    ["7 a rehearsal without a layout goes on", () => mutate(text, 'MIRROR_TAG="$PIN_TAG" || exit 1 ;;', 'MIRROR_TAG="$PIN_TAG" || true ;;'), /^a rehearsal without a layout goes on$/],
    ["no block", () => "", /no selection block/],
  ] as [string, () => string, RegExp][])("row %s", (_label, make, reason) => {
    expect(selectionProblems(make())).toEqual(expect.arrayContaining([expect.stringMatching(reason)]));
  });

  const REF = "ghcr.io/jikig-ai/x:v1";
  const tagFree = (engine: string, craneScript: string) =>
    bash(`set -euo pipefail\n${failLine}\nretry() { "$@"; }\ntimeout() { shift 3; "$@"; }\ncrane() { ${craneScript}; }\nDIGEST=${CAND.digest}\n${fn(engine, "assert_tag_free")}\nassert_tag_free ${REF}\necho PUSHED\n`);
  const ANSWERS: [string, string, boolean, RegExp][] = [
    ["absent (MANIFEST_UNKNOWN)", 'echo "Error: GET x: MANIFEST_UNKNOWN: manifest unknown" >&2; return 1', true, /state=absent/],
    ["absent (NAME_UNKNOWN)", 'echo "Error: GET x: NAME_UNKNOWN: repository name not known" >&2; return 1', true, /state=absent/],
    ["the same digest", `echo ${CAND.digest}`, true, /state=same/],
    ["another digest", `echo ${PIN.digest}`, false, /stage=tag .* already holds .*possible tamper.*next -soleur\.N recipe/],
    ["a server error", 'echo "Error: GET x: unexpected status code 503 Service Unavailable" >&2; return 1', false, /stage=tag could not read .*Nothing was written/],
    ["no permission", 'echo "Error: GET x: DENIED: requested access to the resource is denied" >&2; return 1', false, /stage=tag could not read/],
    ["nothing at all", "return 1", false, /stage=tag could not read/],
    ["an empty success", ":", false, /stage=tag .* already holds/],
  ];
  it.each(ANSWERS)("the tag read answers %s", (_label, crane, goes, says) => {
    const r = tagFree(text, crane);
    expect(r.stdout.includes("PUSHED"), r.stderr).toBe(goes);
    expect(`${r.stdout}${r.stderr}`).toMatch(says);
  });
  it("row 2: an engine that reads every failure as absent lets a server error through, so the row above can fail", () => {
    const bad = mutate(text, '*MANIFEST_UNKNOWN* | *NAME_UNKNOWN* | *"404 Not Found"*)\n        echo "IRON_PROXY_MIRROR_TAG', '*)\n        echo "IRON_PROXY_MIRROR_TAG');
    expect(tagFree(bad, ANSWERS[4][1]).stdout).toContain("PUSHED");
  });

  // One platform child and one attestation. A call that starts with `broken` fails.
  const LAYER = `sha256:${"7".repeat(64)}`;
  const readCopy = (answer: string, broken = "none") => {
    const index = JSON.stringify({ mediaType: "application/vnd.oci.image.index.v1+json", manifests: [
      { platform: { os: "linux", architecture: "amd64" }, digest: CAND.digest },
      { platform: { os: "unknown", architecture: "unknown" }, digest: PIN.digest, annotations: { "vnd.docker.reference.type": "attestation-manifest" } },
    ] });
    const attestation = JSON.stringify({ config: { digest: CAND.digest }, layers: [{ digest: LAYER }] });
    return bash(`set -euo pipefail\n${failLine}\nretry() { "$@"; }\ntimeout() { shift 3; "$@"; }\n` +
      `crane() {\n  if [[ "$*" == "${broken}"* ]]; then return 1; fi\n  case "$1 $2" in\n    digest*) ${answer} ;;\n    "manifest "*@${PIN.digest}) printf '%s' '${attestation}' ;;\n    manifest*) printf '%s' '${index}' ;;\n  esac\n}\n` +
      `DIGEST=${CAND.digest} VERIFIED=0\n${["INDEX_TYPES", "INCOMPLETE", "ATTESTATION_BLOBS_JQ"].map((v) => new RegExp(`^${v}=.*$`, "m").exec(text)![0]).join("\n")}\n${fn(text, "verify_target")}\nverify_target ghcr.io/jikig-ai/x:v1\n`);
  };
  // The read of a published copy: absent and unreadable have different remedies.
  it.each([
    ["the right digest", `echo ${CAND.digest}`, 0, /^IRON_PROXY_MIRROR target=\S+ digest=sha256:2+ children=ok platforms=1 attestations=1$/m],
    ["another digest", `echo ${PIN.digest}`, 1, new RegExp(`stage=verify digest at \\S+ is ${PIN.digest}, expected ${CAND.digest}`)],
    ["absent", 'echo "Error: GET x: MANIFEST_UNKNOWN: manifest unknown" >&2; return 1', 1, /stage=verify reason=absent .*re-run the failed job once.*Lost copy or tamper\?/],
    ["a server error", 'echo "Error: GET x: unexpected status code 503 Service Unavailable" >&2; return 1', 1, /stage=verify reason=infra .*503.*Re-run the failed job/],
    ["absent once, then a timeout", 'echo "Error: MANIFEST_UNKNOWN" >&2; echo "Error: context deadline exceeded" >&2; return 1', 1, /stage=verify reason=infra /],
    ["an empty success", ":", 1, /stage=verify .*unexpected shape/],
  ] as [string, string, number, RegExp][])("a published copy reads %s", (_label, answer, rc, says) => {
    const r = readCopy(answer);
    expect(r.status, r.stderr).toBe(rc);
    expect(`${r.stdout}${r.stderr}`).toMatch(says);
  });
  // The runbook tells a retry from a possible tamper by this word, so each read of a part of the image is driven to it.
  it.each([
    ["the platform child", `validate --remote ghcr.io/jikig-ai/x@${CAND.digest}`, /stage=verify reason=incomplete platform child sha256:\S+ failed crane validate at \S+\. Re-run the failed job once\. If it repeats, treat it as a possible tamper/],
    ["the last attestation blob", `blob ghcr.io/jikig-ai/x@${LAYER}`, /stage=verify reason=incomplete attestation blob sha256:\S+ .*Re-run the failed job once\. If it repeats/],
    ["an attestation manifest", `manifest ghcr.io/jikig-ai/x@${PIN.digest}`, /stage=verify reason=incomplete could not read attestation manifest .*Re-run the failed job once\. If it repeats/],
    ["the index", `manifest ghcr.io/jikig-ai/x@${CAND.digest}`, /stage=verify reason=infra could not read the index at .*Re-run the failed job/],
  ] as [string, string, RegExp][])("a copy whose %s cannot be read says what to do", (_label, broken, says) => {
    const r = readCopy(`echo ${CAND.digest}`, broken);
    expect(r.status, r.stderr).toBe(1);
    expect(r.stderr).toMatch(says);
  });

  it("the layout check passes only on the recipe's index and on blobs that hash to their names", () => {
    const dir = mkdtempSync(path.join(tmpdir(), "layout-"));
    const sha = (v: string) => createHash("sha256").update(v).digest("hex");
    try {
      const blobs = path.join(dir, "blobs/sha256");
      const run = (digest: string) => bash(`set -euo pipefail\n${failLine}\nLAYOUT=${dir} DIGEST=${digest}\n${fn(text, "layout_digest")}\n${fn(text, "assert_layout")}\nassert_layout\n`);
      const good = `sha256:${sha("index")}`;
      expect(run(good).stderr, "no layout").toMatch(/stage=layout no built layout/);
      mkdirSync(blobs, { recursive: true });
      writeFileSync(path.join(dir, "index.json"), "index");
      expect(run(good).stderr, "no blob").toMatch(/stage=layout the layout holds no blob/);
      writeFileSync(path.join(blobs, sha("a")), "a");
      expect(run(good)).toMatchObject({ status: 0, stdout: `IRON_PROXY_MIRROR_LAYOUT digest=${good} blobs=1\n` });
      expect(run(PIN.digest).stderr, "another index").toMatch(/stage=layout the built index hashes to/);
      writeFileSync(path.join(blobs, sha("b")), "changed");
      expect(run(good).stderr, "a changed blob").toMatch(/stage=layout blob [0-9a-f]{64} does not hash to its name/);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  // The still-candidate check (Guard B2 rows 5 and 9), run by the real engine in a repository that is its own origin.
  it("check-candidate compares the approved digest, then main's row and main's recipe as they are now", () => {
    const dir = mkdtempSync(path.join(tmpdir(), "candidate-"));
    try {
      const git = (...args: string[]) => {
        const r = spawnSync("git", ["-C", dir, ...args], { encoding: "utf8", timeout: 15_000, env: gitFixtureEnv(dir) });
        if (r.status !== 0) throw new Error(`git ${args[0]}: ${r.stderr}`);
        return r.stdout.trim();
      };
      const infra = path.join(dir, "apps/web-platform/infra");
      const [T, D] = ["v9.9.9-soleur.1", `sha256:${"d".repeat(64)}`];
      const recipe = path.join(infra, "iron-proxy-build", `${T}.env`);
      const sidecar = path.join(infra, "iron-proxy-image.provenance.md");
      const row = (c: string) => `| digest | \`${PIN.digest}\` |\n| mirror_repo | \`jikig-ai/x\` |\n| mirror_tag | \`v0.56.0\` |\n| candidate | \`${c}\` |\n`;
      const img = (c: string) => `r.example/i:1@sha256:${c.repeat(64)}`;
      const recipeText = `SOURCE_REPO=https://github.com/a/b\nSOURCE_COMMIT=${"a".repeat(40)}\nSOURCE_EPOCH=1797652321\nBASE_TAG=v9.9.9\nBASE_TAG_COMMIT=${"b".repeat(40)}\nGO_IMAGE=${img("1")}\nBASE_IMAGE=${img("2")}\nBUILDKIT_IMAGE=${img("3")}\nBINARY_SHA256=${"c".repeat(64)}\nINDEX_DIGEST=${D}\n`;
      mkdirSync(path.join(dir, "scripts/lib"), { recursive: true });
      mkdirSync(path.dirname(recipe), { recursive: true });
      for (const f of ["scripts/iron-proxy-image-mirror.sh", "scripts/iron-proxy-build.sh", "scripts/lib/bearer-curl.sh"]) writeFileSync(path.join(dir, f), read(path.join(REPO_ROOT, f)));
      writeFileSync(sidecar, row(T));
      writeFileSync(recipe, recipeText);
      git("init", "-q", "-b", "main");
      git("add", ".");
      git("commit", "-qm", "x");
      git("remote", "add", "origin", dir);
      const first = git("rev-parse", "HEAD");
      const check = (approved?: string) =>
        spawnSync("bash", [path.join(dir, "scripts/iron-proxy-image-mirror.sh"), "--mode", "check-candidate"], { encoding: "utf8", timeout: 30_000, env: cleanEnv({ GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", ...(approved === undefined ? {} : { APPROVED_INDEX_DIGEST: approved }) }) });
      expect(check(D)).toMatchObject({ status: 0, stdout: `IRON_PROXY_MIRROR_CANDIDATE tag=${T} digest=${D} main=${first} still=yes\n` });
      for (const wrong of [undefined, "", PIN.digest]) expect(check(wrong).stderr, String(wrong)).toMatch(/stage=candidate the run's index_digest is not the digest/);
      // main moves on while this run's checkout stays at the first commit.
      const onMain = (file: string, content: string, says: RegExp) => {
        writeFileSync(file, content);
        git("commit", "-qam", "y");
        const tip = git("rev-parse", "HEAD");
        git("checkout", "-q", "--detach", first);
        const r = check(D);
        expect(r.status).toBe(1);
        expect(r.stderr).toMatch(says);
        git("checkout", "-q", "main");
        expect(git("rev-parse", "HEAD")).toBe(tip);
        git("reset", "-q", "--hard", first);
      };
      onMain(sidecar, row("none"), /stage=candidate main now names candidate 'none'.*Do not re-run/);
      onMain(sidecar, row("v9.9.9-soleur.2"), /stage=candidate main now names candidate 'v9\.9\.9-soleur\.2'/);
      onMain(recipe, `# corrected\n${recipeText}`, /stage=candidate the recipe of .* on main differs from this run's/);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  }, 60_000);
});
