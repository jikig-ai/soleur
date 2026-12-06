import { describe, it, expect } from "vitest";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { spawnSync } from "node:child_process";
import path from "node:path";
import { parse as parseYaml } from "yaml";

// Guards for the iron-proxy image pin and its mirror workflow (gate A-5 of the
// 2026-11-18 DPIA re-screen, PR-2 of #11637). Plan:
// knowledge-base/project/plans/archive/20261202-001709-2026-12-01-feat-iron-proxy-image-mirror-digest-pin-plan.md
// section "Guard Contract".
//
// Guard 1: pin shape and retention fit. Guard 2: workflow shape. Guard 2b: each engine mode's
// statements, in order (GHCR visibility read before the push, after it, and before zot; CLO R-L8).
// Guard 2c: what each packages-API answer does, run against the engine's own functions.
// Guard 3: A-5 scope (only reviewed files name the image or its digest before PR-3). The plan's
// root-list design for Guard 3 is superseded by the closed allowlist below; see
// knowledge-base/project/learnings/2026-12-01-a-no-reference-guard-must-be-a-closed-allowlist-not-a-root-list.md.
// Guard 4: spike-measured digest equals the production pin (drift between two literals).
// Guard 3 shells out to `git grep` over the tracked tree; nothing touches the network.

const REPO_ROOT = path.resolve(__dirname, "..", "..", "..", "..");
const SIDECAR = path.join(REPO_ROOT, "apps/web-platform/infra/iron-proxy-image.provenance.md");
const SPIKE_SIDECAR = path.join(
  REPO_ROOT,
  "apps/web-platform/test/infra/egress-injector-spike/iron-proxy-image.provenance.md",
);
const ENGINE = path.join(REPO_ROOT, "scripts/iron-proxy-image-mirror.sh");
const WORKFLOW = path.join(REPO_ROOT, ".github/workflows/iron-proxy-image-mirror.yml");
const ZOT_CLOUD_INIT = path.join(REPO_ROOT, "apps/web-platform/infra/cloud-init-registry.yml");

const PIN_FIELDS = ["digest", "upstream_repo", "mirror_repo", "mirror_tag"] as const;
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

function enginePrintPin(): Pin {
  const r = spawnSync("bash", [ENGINE, "--mode", "print-pin"], { encoding: "utf8", cwd: REPO_ROOT });
  if (r.status !== 0) throw new Error(`engine print-pin exited ${r.status}: ${r.stderr}`);
  const out = {} as Pin;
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

  it("repos are well formed", () => {
    expect(pin.upstream_repo).toMatch(/^docker\.io\/[a-z0-9._-]+\/[a-z0-9._-]+$/);
    expect(pin.mirror_repo).toMatch(/^jikig-ai\/[a-z0-9._-]+$/);
  });

  it("mirror tag is a v-semver tag that zot's retention keeps while it is among the newest pushes", () => {
    expect(pin.mirror_tag).toMatch(/^v[0-9]+\.[0-9]+\.[0-9]+$/);
    const entry = keepTagsEntryFor(pin.mirror_repo, pin.mirror_tag);
    expect(entry, "first matching keepTags entry").toBeDefined();
    for (const k of ["pulledWithin", "pushedWithin", "mostRecentlyPulledCount"]) expect(entry![k], k).toBeUndefined();
    const count = entry!.mostRecentlyPushedCount;
    expect(count === undefined || (Number.isInteger(count) && (count as number) >= 1), "mostRecentlyPushedCount").toBe(true);
  });

  it("the engine parses the same pin as this test", () => {
    expect(enginePrintPin()).toEqual(pin);
  });

  it("the engine refuses any argument shape other than --mode <known> with its usage exit", () => {
    const shapes = [[], ["--mode"], ["--mode", "bogus"], ["--mode", "print-pin", "--extra"], ["--digest", "x"], ["--digest", "print-pin"]];
    for (const args of shapes) {
      const r = spawnSync("bash", [ENGINE, ...args], { encoding: "utf8", cwd: REPO_ROOT });
      const label = `args ${JSON.stringify(args)}`;
      expect(r.status, label).toBe(64);
      expect(r.stderr, label).toMatch(/^usage: iron-proxy-image-mirror\.sh/);
      expect(r.stdout, label).not.toMatch(/IRON_PROXY_/);
    }
  });
});

type Step = { name?: string; run?: string; if?: string; "continue-on-error"?: unknown; uses?: string };
type Job = { if?: string; permissions?: unknown; steps?: Step[]; "continue-on-error"?: unknown; environment?: unknown };

const JOBS = {
  rehearse: {
    if: "github.event_name == 'pull_request'",
    permissions: { contents: "read", packages: "read" },
    environment: undefined,
  },
  mirror: {
    if: "github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main' && inputs.mode == 'mirror'",
    // id-token: write is the OIDC token `cosign sign` exchanges with Fulcio (PR-3a0, CTO F22/F38).
    permissions: { contents: "read", packages: "write", "id-token": "write" },
    environment: "infra-privileged",
  },
  verify: {
    if: "github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main' && inputs.mode == 'verify'",
    permissions: { contents: "read", packages: "read" },
    environment: undefined,
  },
} as const;

// Signing (PR-3a0 of #11637, obligation 8; CTO rulings F22 and F36-F41 of 2026-12-06, recorded in
// knowledge-base/project/specs/feat-credential-broker-pr3a0-11637/decision-challenges.md). The mirror
// job signs the index once, at GHCR; the signature tag is copied to zot; every mode verifies OFFLINE
// with exactly this identity, the way ci-deploy.sh verifies the app image on the host. The identity is
// the mirror workflow on main and nothing else (not the app image's COSIGN_IDENTITY_REGEXP).
const COSIGN_IDENTITY = `https://github.com/jikig-ai/soleur/.github/workflows/${path.basename(WORKFLOW)}@refs/heads/main`;
const COSIGN_ISSUER = "https://token.actions.githubusercontent.com";
const COSIGN_WF_REPO = "jikig-ai/soleur";
const COSIGN_WF_REF = "refs/heads/main";
const TRUSTED_ROOT = "apps/web-platform/infra/cosign-trusted-root.json";
// The same installer SHA and cosign version as reusable-release.yml, and the same cosign version as
// ci-deploy.sh's verifier container (v3.1.1).
const COSIGN_INSTALLER = "sigstore/cosign-installer@6f9f17788090df1f26f669e9d70d6ae9567deba6";
const COSIGN_RELEASE = "v3.1.1";
// Each pin is one whole engine line, assigned exactly once.
const COSIGN_PIN_LINES = [
  `COSIGN_IDENTITY="${COSIGN_IDENTITY}"`,
  `COSIGN_ISSUER="${COSIGN_ISSUER}"`,
  `COSIGN_WF_REPO="${COSIGN_WF_REPO}"`,
  `COSIGN_WF_REF="${COSIGN_WF_REF}"`,
  `TRUSTED_ROOT="$ROOT/${TRUSTED_ROOT}"`,
  'GHCR_SIG="${GHCR_REPO}:sha256-${DIGEST#sha256:}"',
  'ZOT_SIG="${ZOT_REPO}:sha256-${DIGEST#sha256:}"',
];
// Measured 2026-12-06 with cosign v3.1.1 (the pinned verifier container, against a throwaway zot):
// an unsigned image exits 10 and prints exactly this line on stderr. A flag typo, an unreadable trusted
// root and an unreachable registry each exit 1 with other text, so none of them reads as a refusal.
const COSIGN_UNSIGNED_RC = 10;
const COSIGN_UNSIGNED_LINE = "Error: no signatures found";
// What each job's completion step requires: the whole completion line and the count of its marker.
const DONE_LINES = {
  rehearse: "IRON_PROXY_MIRROR_DONE mode=rehearse targets=2 signed=0 unsigned_refused=2",
  mirror: "IRON_PROXY_MIRROR_DONE mode=mirror targets=2 signed=2 unsigned_refused=0",
  verify: "IRON_PROXY_MIRROR_DONE mode=verify targets=2 signed=2 unsigned_refused=0",
} as const;
const DONE_MARKERS = { rehearse: "IRON_PROXY_MIRROR_UNSIGNED_REFUSED", mirror: "IRON_PROXY_MIRROR_SIGNED", verify: "IRON_PROXY_MIRROR_SIGNED" } as const;

const isEngineStep = (s: Step) => /scripts\/iron-proxy-image-mirror\.sh/.test(`${s.run ?? ""} ${s.uses ?? ""}`);

describe("Guard 2 — mirror workflow shape", () => {
  const text = read(WORKFLOW);
  const wf = parseYaml(text) as {
    on: Record<string, unknown>;
    permissions?: unknown;
    jobs: Record<string, Job>;
  };
  const pin = parsePin(read(SIDECAR));

  it("triggers are exactly pull_request and workflow_dispatch; the one input defaults to read-only verify", () => {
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
    ]);
    const dispatch = wf.on.workflow_dispatch as { inputs?: Record<string, { default?: string; options?: string[] }> };
    expect(Object.keys(dispatch.inputs ?? {})).toEqual(["mode"]);
    expect(dispatch.inputs!.mode.default).toBe("verify");
    expect(dispatch.inputs!.mode.options).toEqual(["verify", "mirror"]);
  });

  it("carries no copy of the pin", () => {
    expect(text).not.toContain(pin.digest.slice("sha256:".length));
    expect(text).not.toContain("ironsh/");
  });

  it("has exactly the rehearse, mirror and verify jobs, each with its exact gate, permissions and environment", () => {
    expect(wf.permissions).toEqual({});
    expect(Object.keys(wf.jobs).sort()).toEqual(Object.keys(JOBS).sort());
    for (const [j, want] of Object.entries(JOBS)) {
      const job = wf.jobs[j];
      expect((job.if ?? "").replace(/\s+/g, " ").trim(), `${j} if`).toBe(want.if);
      expect(job.permissions, `${j} permissions`).toEqual(want.permissions);
      expect(job.environment, `${j} environment`).toBe(want.environment);
      expect(job["continue-on-error"], `${j} continue-on-error`).toBeUndefined();
    }
  });

  it("each job runs the engine once, fail-closed, in its own mode, and then requires its completion line", () => {
    for (const j of Object.keys(JOBS)) {
      const steps = wf.jobs[j].steps ?? [];
      for (const s of steps) {
        if (s.uses) expect(s["continue-on-error"], `${j}/${s.name ?? s.uses}`).toBeUndefined();
      }
      const engine = steps.map((s, i) => [s, i] as const).filter(([s]) => isEngineStep(s));
      expect(engine.length, `${j}: engine steps`).toBe(1);
      const [step, at] = engine[0];
      const run = step.run ?? "";
      expect(step.uses, `${j}: engine runs inline`).toBeUndefined();
      expect(step["continue-on-error"], `${j}/${step.name}`).toBeUndefined();
      expect(step.if, `${j}/${step.name}`).toBeUndefined();
      expect(run.trimStart().startsWith("set -euo pipefail\n"), `${j}: pipefail first`).toBe(true);
      expect(run, `${j}: no escape hatch`).not.toMatch(/\|\||set\s+[+]e|exit\s+0|\\\s*\n/);
      const modes = [...run.matchAll(/--mode\s+(\S+)/g)].map((m) => m[1]);
      expect(modes, `${j}: --mode`).toEqual([j]);
      const want = DONE_LINES[j as keyof typeof DONE_LINES];
      const done = steps.slice(at + 1).filter((s) => (s.run ?? "").includes(`grep -qx '${want}' "$RUNNER_TEMP/engine.log"`));
      expect(done.length, `${j}: completion-line step after the engine`).toBe(1);
      const marker = DONE_MARKERS[j as keyof typeof DONE_MARKERS];
      expect(done[0].run, `${j}: the completion step counts the ${marker} lines`).toContain(
        `[[ "$(grep -c '^${marker} ' "$RUNNER_TEMP/engine.log")" == "2" ]]`,
      );
      expect(done[0].if, `${j}: completion step if`).toBeUndefined();
      expect(done[0]["continue-on-error"], `${j}: completion step continue-on-error`).toBeUndefined();
      expect((done[0].run ?? "").trimStart().startsWith("set -euo pipefail\n"), `${j}: completion pipefail`).toBe(true);
    }
  });

  it("each job installs the pinned cosign once, before the engine, with no escape hatch", () => {
    for (const j of Object.keys(JOBS)) {
      const steps = wf.jobs[j].steps ?? [];
      const installs = steps.map((s, i) => [s, i] as const).filter(([s]) => (s.uses ?? "").startsWith("sigstore/cosign-installer@"));
      expect(installs.length, `${j}: cosign installer steps`).toBe(1);
      const [s, i] = installs[0];
      expect(s.uses, `${j}: installer SHA`).toBe(COSIGN_INSTALLER);
      expect((s.with as Record<string, unknown> | undefined)?.["cosign-release"], `${j}: cosign version`).toBe(COSIGN_RELEASE);
      expect(s.if, `${j}: installer if`).toBeUndefined();
      expect(i, `${j}: installer before the engine`).toBeLessThan(steps.findIndex(isEngineStep));
    }
  });
});

describe("Guard 2 — the signing identity is pinned in the engine, once each (PR-3a0)", () => {
  const text = read(ENGINE);
  const lines = text.split("\n").map((l) => l.trim());

  it("each pin is one whole engine line, and no pin variable is assigned anywhere else", () => {
    for (const want of COSIGN_PIN_LINES) {
      const name = want.slice(0, want.indexOf("="));
      expect(lines.filter((l) => l === want).length, `${name} pinned line`).toBe(1);
      expect(lines.filter((l) => l.startsWith(`${name}=`)).length, `${name} assignments`).toBe(1);
      expect(text.match(new RegExp(`\\b(?:readonly|declare|local|export)\\b[^\\n]*\\b${name}=`, "g")) ?? [], `${name} re-declared`).toEqual([]);
    }
  });

  it("the identity is the mirror workflow on main, exactly, and the issuer is GitHub's", () => {
    expect(COSIGN_IDENTITY).toMatch(/^https:\/\/github\.com\/jikig-ai\/soleur\/\.github\/workflows\/[a-z0-9-]+-image-mirror\.yml@refs\/heads\/main$/);
    expect(read(path.join(REPO_ROOT, TRUSTED_ROOT)).length, "the trusted root the engine reads exists").toBeGreaterThan(100);
    expect(text).not.toMatch(/certificate-identity-regexp|certificate-oidc-issuer-regexp/);
  });
});

// Guard 2b's registry-write guard (#13327, CTO ruling R1). It guards against ACCIDENTAL DRIFT, not an
// adversary. The engine is read through one normalised view: line continuations removed as bash
// removes them, `#` comments dropped (a `#` after whitespace, outside quotes; stricter than bash, so it
// strips less and hides less; a trailing comment naming crane, copy, curl, `$(`, a backtick, eval or
// anything WRITERS refuses is kept and judged), and every `fail <stage> "<message>"` message blanked
// unless it holds a command substitution (`$((` arithmetic stays blankable). What is checked, in that view:
// - every `crane` substring is `command -v crane`, an allowed read/auth subcommand, or the one `crane
//   copy` inside copy(); crane or copy spelled through quotes or backslashes is refused;
// - copy() and retry() are each defined exactly once (definitionCount: `NAME()`, `NAME ()`, `function
//   NAME`), their bodies are pinned, copy() is called exactly by the four reviewed arm lines, and every
//   retry call has the pinned shape;
// - each WRITERS entry is refused on the raw line and on its quote- and backslash-stripped form: the
//   registry tools in REGISTRY_TOOLS as a whole word anywhere (whatever subcommand or global flag
//   follows), `--push`, `gh api`, eval and `sh -c`; a backtick substitution is refused on the raw line;
// - the engine's network calls are exactly the pinned curl and bc_curl lines.
// The library it sources is scanned for crane, REGISTRY_TOOLS, gh api and eval (raw and dequoted).
// Residuals (not caught): a name built at runtime from pieces (`a=cr; "$a"ane`, `"$tool" push`), ANSI-C
// or hex escapes (`$'\x63rane'`), dispatch through a runner not on the denylist (xargs, find -exec, env,
// exec, a here-doc fed to a shell), a registry-writing tool not in REGISTRY_TOOLS (kubectl, gcloud, aws
// ecr, az acr, ko, jib), a PATH change that points crane at another binary, string literals spanning a
// newline, a definition made by alias or by sourcing another file, anything inside an external binary.
// An author with write access can edit this guard: review is the control.
const CRANE_READ_SUBCOMMANDS = new Set(["auth", "digest", "manifest", "blob", "validate"]);
// The fifth carries the GHCR signature tag to zot (CTO F37: sign once, copy the signature).
const COPY_CALLS = ['copy "$SRC" "$A"', 'copy "$A" "$B"', 'copy "$SRC" "$GHCR_REF"', 'copy "$GHCR_REF" "$ZOT_REF"', 'copy "$GHCR_SIG" "$ZOT_SIG"'];
// The two cosign exceptions (CTO F41): cosign writes a registry only in sign(), and reads only in
// cosign_verify(). Each function is defined once with this exact body; `cosign` anywhere else in the
// engine stays refused, and so does any other cosign subcommand.
const SIGN_BODY = [
  'echo "IRON_PROXY_MIRROR_SIGN ref=${GHCR_REPO}@${DIGEST}"',
  'timeout -k 5 180 cosign sign --yes "${GHCR_REPO}@${DIGEST}" </dev/null || fail STAGE MSG',
];
const COSIGN_VERIFY_BODY = [
  'timeout -k 5 120 cosign verify --offline --trusted-root="$TRUSTED_ROOT" --certificate-identity "$COSIGN_IDENTITY" ' +
    '--certificate-oidc-issuer "$COSIGN_ISSUER" --certificate-github-workflow-repository "$COSIGN_WF_REPO" ' +
    '--certificate-github-workflow-ref "$COSIGN_WF_REF" "${1:?}" </dev/null',
];
const COSIGN_PRESENCE_LINE = "command -v cosign >/dev/null || fail STAGE MSG";
// cosign_verify is called by exactly these two lines, one in each of these functions.
const COSIGN_VERIFY_CALL = 'err="$(cosign_verify "${repo}@${DIGEST}" 2>&1 >/dev/null)" || rc=$?';
const COSIGN_VERIFY_CALLERS = ["assert_signed() {", "assert_unsigned_refused() {"];
// Measured on the engine: 8 crane calls plus `command -v crane`. A normalised view that loses them
// (an empty or truncated view) reads below this floor instead of passing with nothing to judge.
const CRANE_TOKEN_FLOOR = 9;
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
// Registry tools neither the engine nor the library runs, refused as a whole word anywhere, so a global
// flag before the subcommand (`docker --context x push`) or any subcommand (`cosign sign`) is refused
// too. A neighbouring `.`, `-`, `$` or word character, or a following `=` or `\`, makes it a different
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
  for (const f of ["copy", "retry", "sign", "cosign_verify", "assert_signed", "assert_unsigned_refused"]) {
    const n = definitionCount(code, f);
    if (n !== 1) problems.push(`${f}() defined ${n} times (want exactly 1)`);
  }
  const cp = bodyOf(lines, "copy() {");
  const rt = bodyOf(lines, "retry() {");
  const sg = bodyOf(lines, "sign() {");
  const cv = bodyOf(lines, "cosign_verify() {");
  const within = (b: { start: number; end: number }, i: number) => b.start >= 0 && b.end >= 0 && i > b.start && i < b.end;
  if (sg.start < 0 || sg.end < 0) problems.push("sign() body not found");
  else if (JSON.stringify(sg.body) !== JSON.stringify(SIGN_BODY)) problems.push(`sign() body changed: ${JSON.stringify(sg.body)}`);
  if (cv.start < 0 || cv.end < 0) problems.push("cosign_verify() body not found");
  else if (JSON.stringify(cv.body) !== JSON.stringify(COSIGN_VERIFY_BODY)) problems.push(`cosign_verify() body changed: ${JSON.stringify(cv.body)}`);
  // The one line on which each cosign exception may name cosign; judged with that one word removed.
  const cosignAllowed = (l: string, i: number): boolean =>
    (within(sg, i) && collapse(l) === SIGN_BODY[1]) || (within(cv, i) && collapse(l) === COSIGN_VERIFY_BODY[0]) || collapse(l) === COSIGN_PRESENCE_LINE;
  // sign is called by one bare statement, in the mirror arm; cosign_verify by the two pinned callers.
  const mirrorArm = { start: lines.findIndex((l) => l === "  mirror)"), end: -1 };
  mirrorArm.end = mirrorArm.start < 0 ? -1 : lines.findIndex((l, i) => i > mirrorArm.start && l.trim() === ";;");
  const signCalls = lines.flatMap((l, i) => (!within(sg, i) && i !== sg.start && /(?<![\w.$-])sign(?![\w.=\\-])/.test(l) ? [[collapse(l), i] as const] : []));
  if (signCalls.length !== 1 || signCalls[0][0] !== "sign" || !within(mirrorArm, signCalls[0][1])) {
    problems.push(`sign calls ${JSON.stringify(signCalls.map(([l]) => l))} are not exactly one bare sign statement in the mirror arm`);
  }
  const callerBodies = COSIGN_VERIFY_CALLERS.map((h) => bodyOf(lines, h));
  const verifyCalls = lines.flatMap((l, i) => (!within(cv, i) && i !== cv.start && /\bcosign_verify\b/.test(l) ? [[collapse(l), i] as const] : []));
  const callersOk =
    verifyCalls.length === 2 &&
    verifyCalls.every(([l]) => l === COSIGN_VERIFY_CALL) &&
    callerBodies.every((b) => verifyCalls.filter(([, i]) => within(b, i)).length === 1);
  if (!callersOk) problems.push(`cosign_verify calls ${JSON.stringify(verifyCalls.map(([l]) => l))} are not exactly the two pinned callers`);
  if (cp.start < 0 || cp.end < 0) problems.push("copy() body not found");
  else if (JSON.stringify(cp.body) !== JSON.stringify(COPY_BODY)) problems.push(`copy() body changed: ${JSON.stringify(cp.body)}`);
  if (rt.start < 0 || rt.end < 0) problems.push("retry() body not found");
  else if (JSON.stringify(rt.body) !== JSON.stringify(RETRY_BODY)) problems.push(`retry() body changed: ${JSON.stringify(rt.body)}`);
  const inCopy = (i: number) => cp.start >= 0 && cp.end >= 0 && i > cp.start && i < cp.end;
  let tokens = 0;
  let craneCopies = 0;
  let bcCurl = 0;
  lines.forEach((l, i) => {
    const at = `line ${i + 1}`;
    for (const m of l.matchAll(/crane/g)) {
      tokens++;
      if (/\bcommand\s+-v\s+$/.test(l.slice(0, m.index))) continue;
      const sub = /^\s+(\S+)/.exec(l.slice(m.index! + 5))?.[1] ?? "";
      if (sub === "copy" && inCopy(i)) craneCopies++;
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
  if (bcCurl !== 1) problems.push(`${bcCurl} bc_curl lines (want exactly 1)`);
  const calls = lines
    .flatMap((l, i) => (i >= cp.start && i <= cp.end && cp.start >= 0 ? [] : /\bcopy\b/.test(l) ? [l.trim()] : []))
    .sort();
  if (JSON.stringify(calls) !== JSON.stringify([...COPY_CALLS].sort())) {
    problems.push(`copy calls ${JSON.stringify(calls)} are not exactly the five reviewed arm lines`);
  }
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
  const ARM_SET = /are not exactly the five reviewed arm lines/;
  const BC = /the bc_curl call is not the pinned visibility read/;
  const SIGN = /^sign\(\) \{$/m;
  const SIGN_CALLS = /are not exactly one bare sign statement in the mirror arm/;
  const VERIFY_CALLS = /are not exactly the two pinned callers/;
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
    ["10b a quote-split copy call", () => insertAfter(text, VT, '  "co"py "$SRC" x'), QUOTED],
    ["copy 1 an unquoted copy call", () => insertAfter(text, VT, "  copy $GHCR_REF $ZOT_REF"), ARM_SET],
    ["copy 2 a looped copy call", () => insertAfter(text, VT, '  for r in a b; do copy "$r" x; done'), ARM_SET],
    ["copy 3 a deleted arm call", () => text.replace(ARM_A_TO_B, ""), ARM_SET],
    ["copy 4 a duplicated arm call", () => text.replace('    copy "$SRC" "$GHCR_REF"\n', '    copy "$SRC" "$GHCR_REF"\n    copy "$SRC" "$GHCR_REF"\n'), ARM_SET],
    ["copy 5 copy() bounds missing", () => text.replace(/^copy\(\) \{$/m, "copy () {"), /copy\(\) body not found/],
    ["copy 2+3 net count four", () => insertAfter(text.replace(ARM_A_TO_B, ""), VT, '  for r in a b; do copy "$r" x; done'), ARM_SET],
    ["11a bc_curl with -X DELETE", () => text.replace("--proto '=https' -m 30", "-X DELETE --proto '=https' -m 30"), BC],
    ["11b bc_curl with a second URL", () => text.replace(BC_URL, `https://x.example/y ${BC_URL}`), BC],
    ["11c bc_curl with a longer timeout", () => text.replace("--proto '=https' -m 30", "--proto '=https' -m 60"), BC],
    ["11d a second bc_curl", () => insertAfter(text, VT, "  bc_curl iron-proxy-image-mirror 'Authorization:Bearer :GITHUB_TOKEN' -- https://x.example"), /2 bc_curl lines/],
    ["12a a second plain curl", () => insertAfter(text, VT, '  curl -s "http://${ZOT}/v2/"'), /not the pinned zot reachability read/],
    ["12b curl -X PUT", () => insertAfter(text, VT, '  curl -X PUT "http://${ZOT}/v2/x/manifests/y"'), /not the pinned zot reachability read/],
    // The two cosign exceptions (CTO F41) and nothing wider.
    ["13a a second cosign sign line inside sign()", () => insertAfter(text, SIGN, '  timeout -k 5 180 cosign sign --yes "${ZOT_REPO}@${DIGEST}" </dev/null || fail sign "x"'), /sign\(\) body changed/],
    ["13b cosign sign outside sign()", () => insertAfter(text, VT, '  cosign sign --yes "${ZOT_REPO}@${DIGEST}"'), /another registry-writing tool/],
    ["13c cosign verify outside cosign_verify()", () => insertAfter(text, VT, '  cosign verify "$1" >/dev/null'), /another registry-writing tool/],
    ["13d a cosign verify flag that differs from the pin", () => text.replace('--certificate-oidc-issuer "$COSIGN_ISSUER"', '--certificate-oidc-issuer-regexp ".*"'), /cosign_verify\(\) body changed/],
    ["13e cosign copy", () => insertAfter(text, VT, '  cosign copy "$1" "$2"'), /another registry-writing tool/],
    ["13f cosign attach", () => insertAfter(text, VT, '  cosign attach signature "$1"'), /another registry-writing tool/],
    ["13g the pinned sign line moved out of sign()", () => insertAfter(text, VT, '  timeout -k 5 180 cosign sign --yes "${GHCR_REPO}@${DIGEST}" </dev/null || fail sign "x"'), /another registry-writing tool/],
    ["13h sign called from the verify arm", () => text.replace('\n    verify_target "$ZOT_REF"\n    assert_signed "$ZOT_REPO"\n    ;;\nesac', '\n    sign\n    verify_target "$ZOT_REF"\n    assert_signed "$ZOT_REPO"\n    ;;\nesac'), SIGN_CALLS],
    ["13i sign called from the rehearse arm", () => text.replace('    assert_unsigned_refused "$B_REPO"\n', '    assert_unsigned_refused "$B_REPO"\n    sign\n'), SIGN_CALLS],
    ["13j a second sign() definition", () => `${text}\nfunction sign { :; }\n`, /sign\(\) defined 2 times/],
    ["13k cosign_verify called from another function", () => insertAfter(text, VT, '  err="$(cosign_verify "${repo}@${DIGEST}" 2>&1 >/dev/null)" || rc=$?'), VERIFY_CALLS],
    ["13l cosign_verify called with a tag, not the digest", () => text.replace('err="$(cosign_verify "${repo}@${DIGEST}"', 'err="$(cosign_verify "${repo}:${MIRROR_TAG}"'), VERIFY_CALLS],
    ["13m a quoted cosign", () => insertAfter(text, VT, '  "cosign" sign x'), /another registry-writing tool/],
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
    const m = new RegExp(`\\n  ${mode}\\)\\n([\\s\\S]*?)\\n    ;;`).exec(text);
    if (!m) throw new Error(`engine has no ${mode}) arm`);
    return m[1].split("\n").map((l) => stripComment(l).trim()).filter(Boolean);
  };
  const idx = (lines: string[], stmt: string) => {
    const hits = lines.flatMap((l, i) => (l === stmt ? [i] : []));
    expect(hits.length, stmt).toBe(1);
    return hits[0];
  };

  it("each mode runs exactly these statements, in this order; crane writes a registry only in copy()", () => {
    expect(arm("rehearse")).toEqual([
      'A_REPO="${ZOT}/rehearse/a"',
      'B_REPO="${ZOT}/rehearse/b"',
      'A="${A_REPO}:${MIRROR_TAG}"',
      'B="${B_REPO}:${MIRROR_TAG}"',
      'copy "$SRC" "$A"',
      'verify_target "$A"',
      'assert_unsigned_refused "$A_REPO"',
      'assert_ghcr_private "$VISIBILITY_SELFTEST_PACKAGE"',
      'copy "$A" "$B"',
      'verify_target "$B"',
      'assert_unsigned_refused "$B_REPO"',
    ]);
    expect(arm("mirror")).toEqual([
      "ghcr_login",
      "assert_zot_reachable",
      'assert_ghcr_absent_or_private "$PACKAGE"',
      'copy "$SRC" "$GHCR_REF"',
      'assert_ghcr_private "$PACKAGE"',
      'verify_target "$GHCR_REF"',
      "sign",
      'assert_signed "$GHCR_REPO"',
      'copy "$GHCR_REF" "$ZOT_REF"',
      'copy "$GHCR_SIG" "$ZOT_SIG"',
      'verify_target "$ZOT_REF"',
      'assert_signed "$ZOT_REPO"',
    ]);
    expect(arm("verify")).toEqual([
      "ghcr_login",
      '[[ -n "${ZOT_PULL_USER:-}" && -n "${ZOT_PULL_TOKEN:-}" ]] || fail setup "ZOT_PULL_USER and ZOT_PULL_TOKEN are required"',
      `printf '%s' "$ZOT_PULL_TOKEN" | crane auth login "$ZOT" -u "$ZOT_PULL_USER" --password-stdin >/dev/null \\`,
      '|| fail setup "crane could not log in to zot through the bridge"',
      "assert_zot_reachable",
      'assert_ghcr_private "$PACKAGE"',
      'verify_target "$GHCR_REF"',
      'assert_signed "$GHCR_REPO"',
      'verify_target "$ZOT_REF"',
      'assert_signed "$ZOT_REPO"',
    ]);
    expect(engineProblems(text), "crane allowlist and copy call set").toEqual([]);
  });

  it("mirror: signed and verified at GHCR before any zot write; the signature reaches zot and is verified there", () => {
    const a = arm("mirror");
    const ghcrChecked = idx(a, 'verify_target "$GHCR_REF"');
    const sign = idx(a, "sign");
    const ghcrSigned = idx(a, 'assert_signed "$GHCR_REPO"');
    const zotCopy = idx(a, 'copy "$GHCR_REF" "$ZOT_REF"');
    const sigCopy = idx(a, 'copy "$GHCR_SIG" "$ZOT_SIG"');
    const zotSigned = idx(a, 'assert_signed "$ZOT_REPO"');
    expect(sign, "sign after the GHCR digest and children check").toBeGreaterThan(ghcrChecked);
    expect(ghcrSigned, "GHCR signature verified right after signing").toBe(sign + 1);
    expect(ghcrSigned, "GHCR signature verified before any zot write").toBeLessThan(zotCopy);
    expect(sigCopy, "signature copied after the image").toBeGreaterThan(zotCopy);
    expect(zotSigned, "zot signature verified last").toBe(a.length - 1);
  });

  it("verify: each target's signature is verified after its digest check", () => {
    const a = arm("verify");
    expect(idx(a, 'assert_signed "$GHCR_REPO"')).toBe(idx(a, 'verify_target "$GHCR_REF"') + 1);
    expect(idx(a, 'assert_signed "$ZOT_REPO"')).toBe(idx(a, 'verify_target "$ZOT_REF"') + 1);
  });

  it("rehearse: the real cosign must refuse each unsigned copy, right after that copy is checked", () => {
    const a = arm("rehearse");
    expect(idx(a, 'assert_unsigned_refused "$A_REPO"')).toBe(idx(a, 'verify_target "$A"') + 1);
    expect(idx(a, 'assert_unsigned_refused "$B_REPO"')).toBe(idx(a, 'verify_target "$B"') + 1);
  });

  it("mirror: absent-or-private, push, private, then zot", () => {
    const a = arm("mirror");
    const pre = idx(a, 'assert_ghcr_absent_or_private "$PACKAGE"');
    const push = idx(a, 'copy "$SRC" "$GHCR_REF"');
    const post = idx(a, 'assert_ghcr_private "$PACKAGE"');
    const zot = idx(a, 'copy "$GHCR_REF" "$ZOT_REF"');
    expect(pre, "pre-push read before the push").toBeLessThan(push);
    expect(post, "post-push read on the line right after the push").toBe(push + 1);
    expect(post, "post-push read before the zot copy").toBeLessThan(zot);
  });

  it("verify: private before any digest verdict", () => {
    const a = arm("verify");
    const priv = idx(a, 'assert_ghcr_private "$PACKAGE"');
    expect(priv, "before the GHCR verdict").toBeLessThan(idx(a, 'verify_target "$GHCR_REF"'));
    expect(priv, "before the zot verdict").toBeLessThan(idx(a, 'verify_target "$ZOT_REF"'));
  });

  it("rehearse: the live GHCR visibility self-test sits between the two copies", () => {
    const a = arm("rehearse");
    const first = idx(a, 'copy "$SRC" "$A"');
    const selftest = idx(a, 'assert_ghcr_private "$VISIBILITY_SELFTEST_PACKAGE"');
    const second = idx(a, 'copy "$A" "$B"');
    expect(first, "first copy before the self-test").toBeLessThan(selftest);
    expect(selftest, "self-test before the second copy").toBeLessThan(second);
  });
});

describe("Engine without the bearer library fails at setup with its own annotation", () => {
  it("a copy of the engine with no scripts/lib/bearer-curl.sh exits 1 with stage=setup (fail() is defined before the source line)", () => {
    const dir = mkdtempSync(path.join(tmpdir(), "engine-nolib-"));
    try {
      mkdirSync(path.join(dir, "scripts"));
      const copy = path.join(dir, "scripts", "engine.sh");
      writeFileSync(copy, read(ENGINE));
      const r = spawnSync("bash", [copy, "--mode", "print-pin"], { encoding: "utf8", cwd: dir });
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
      ["bash -x", ["-x", ENGINE, "--mode", "print-pin"], process.env],
      ["SHELLOPTS=xtrace", [ENGINE, "--mode", "print-pin"], { ...process.env, SHELLOPTS: "xtrace" }],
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
  const FUNCS = ["fail", "ghcr_visibility", "assert_ghcr_private", "assert_ghcr_absent_or_private"];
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
    const parts = [/^fail\(\) \{.*\}$/m.exec(text)?.[0], source && `ROOT=${JSON.stringify(REPO_ROOT)}\n${source}`, /^REMEDY=.*$/m.exec(text)?.[0]];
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
        env: { PATH: `${bin}:${process.env.PATH}`, GITHUB_TOKEN: token, HOME: dir, ...extraEnv } as unknown as NodeJS.ProcessEnv,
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
    const r = run("mirror", "assert_ghcr_private", [PRIVATE]);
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
    const r = run("mirror", "assert_ghcr_private", [PRIVATE], { token: tok });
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
      const r = run("mirror", "assert_ghcr_private", [PRIVATE], { token: bad });
      expect([r.rc, r.calls], JSON.stringify(bad)).toEqual([1, 0]);
      expect(r.stderr, JSON.stringify(bad)).toContain(`SOLEUR_CREDENTIAL_REFUSED script=iron-proxy-image-mirror reason=${reason}\n`);
      expect(r.stderr).toContain("IRON_PROXY_MIRROR_FAIL stage=visibility GITHUB_TOKEN has an unexpected shape; not sent.");
      expect(r.stderr).toContain("gh auth token");
      expect(r.stderr, "the refused token never reaches the log").not.toContain("zq9");
      expect(r.stdin).toBe("");
    }
  });

  it("a token with a trailing line break is sent trimmed (bc_ok's trim), not refused", () => {
    const r = run("mirror", "assert_ghcr_private", [PRIVATE], { token: "ghs_trailing\n" });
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
    const r = run("mirror", "assert_ghcr_private", [PRIVATE], { env: { ...env, [CANARY]: "1" } });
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
      const r = run("mirror", "assert_ghcr_private", [PRIVATE], { token: `zq9${ch}x` });
      const want = oracle.test(ch) ? [0, 1] : [1, 0];
      if (r.rc !== want[0] || r.calls !== want[1]) wrong.push(`0x${b.toString(16)} rc=${r.rc} calls=${r.calls}`);
    }
    expect(wrong).toEqual([]);
  });

  it("an unreachable packages API fails at once with no verdict and no delete remedy", () => {
    const r = run("mirror", "assert_ghcr_private", ["unreachable", PRIVATE]);
    expect([r.rc, r.calls]).toEqual([1, 1]);
    expect(r.stderr).toContain("could not reach");
    expect(r.stderr).toContain("re-run the job");
    expect(r.stderr).not.toContain("delete the package");
  });

  it("a 200 body reading `absent` is a visibility, not a missing package: both checks refuse it", () => {
    const post = run("mirror", "assert_ghcr_private", ['{"visibility":"absent"}', PRIVATE]);
    expect([post.rc, post.calls]).toEqual([1, 1]);
    expect(post.stderr).toContain("delete the package");
    const pre = run("mirror", "assert_ghcr_absent_or_private", ['{"visibility":"absent"}']);
    expect(pre.rc).toBe(1);
    expect(pre.stderr).toContain("delete the package");
  });

  it("after the push: a lagging 404 is re-read and proceeds on a later 200 private", () => {
    const r = run("mirror", "assert_ghcr_private", ["404", "404", "404", PRIVATE]);
    expect([r.rc, r.calls, r.sleeps]).toEqual([0, 4, "5 10 15"]);
    expect(r.stdout).toContain("REACHED-NEXT-STEP");
  });

  it("after the push: a lasting 404 fails after exactly three re-reads, with no delete remedy", () => {
    const r = run("mirror", "assert_ghcr_private", ["404", "404", "404", "404", PRIVATE]);
    expect([r.rc, r.calls, r.sleeps]).toEqual([1, 4, "5 10 15"]);
    expect(r.stdout).not.toContain("REACHED-NEXT-STEP");
    expect(r.stderr).toContain("stage=visibility");
    expect(r.stderr).toContain("still reads absent");
    expect(r.stderr).not.toContain("delete the package");
  });

  it("rehearse: a 404 on the self-test package fails on the first read and names the token, not a push", () => {
    const r = run("rehearse", "assert_ghcr_private", ["404", PRIVATE]);
    expect([r.rc, r.calls, r.sleeps]).toEqual([1, 1, ""]);
    expect(r.stderr).toContain("nothing was pushed to it");
    expect(r.stderr).toContain("rehearse is advisory");
    expect(r.stderr).not.toContain("after the push");
  });

  it("the read targets the package passed in, not one derived from MIRROR_REPO", () => {
    const r = run("rehearse", "assert_ghcr_private", [PRIVATE], { pkg: "selftest-pkg" });
    expect(r.rc).toBe(0);
    expect(r.argv.trim().split("\n")).toEqual([expect.stringMatching(/\/orgs\/jikig-ai\/packages\/container\/selftest-pkg --config -$/)]);
    expect(r.stdout).toContain("package=jikig-ai/selftest-pkg visibility=private");
  });

  it("verify: a public mirror package fails at once with the delete remedy", () => {
    const r = run("verify", "assert_ghcr_private", [PUBLIC]);
    expect([r.rc, r.calls]).toEqual([1, 1]);
    expect(r.stderr).toContain("not private: delete the package");
    expect(r.stderr).not.toContain("do not delete it");
  });

  it("rehearse: a non-private self-test package fails without the delete remedy", () => {
    const r = run("rehearse", "assert_ghcr_private", [PUBLIC]);
    expect([r.rc, r.calls]).toEqual([1, 1]);
    expect(r.stderr).toContain("do not delete it");
    expect(r.stderr).not.toContain("delete the package");
  });

  it("verify: a 404 fails on the first read and says to re-run mirror, not verify", () => {
    const r = run("verify", "assert_ghcr_private", ["404", PRIVATE]);
    expect([r.rc, r.calls, r.sleeps]).toEqual([1, 1, ""]);
    expect(r.stderr).toContain("re-run mirror mode, not verify");
    expect(r.stderr).not.toContain("delete the package");
  });

  for (const [label, answers, calls] of [
    ["public", [PUBLIC], 1],
    ["public after a 404", ["404", PUBLIC], 2],
    ["internal", ['{"visibility":"internal"}'], 1],
    ["no visibility field", ["{}"], 1],
  ] as const) {
    it(`after the push: a 200 reading ${label} fails at once with the delete remedy`, () => {
      const r = run("mirror", "assert_ghcr_private", [...answers]);
      expect([r.rc, r.calls]).toEqual([1, calls]);
      expect(r.stdout).not.toContain("REACHED-NEXT-STEP");
      expect(r.stderr).toContain("not private: delete the package");
      expect(r.stderr).toContain("L6 (b)");
    });
  }

  for (const [code, next] of [
    ["500", "re-run the job"],
    ["403", "packages permission"],
    ["401", "packages permission"],
    ["422", "re-run the job"],
  ] as const) {
    it(`an HTTP ${code} answer fails at once with no verdict, no delete remedy, and names the next step`, () => {
      const r = run("mirror", "assert_ghcr_private", [code, PRIVATE]);
      expect([r.rc, r.calls]).toEqual([1, 1]);
      expect(r.stderr).toContain("no verdict");
      expect(r.stderr).toContain(next);
      expect(r.stderr).not.toContain("delete the package");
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
    const jq = (doc: object) => spawnSync("jq", ["-re", filter], { input: JSON.stringify(doc), encoding: "utf8" });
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
    const absent = run("mirror", "assert_ghcr_absent_or_private", ["404", PUBLIC]);
    expect([absent.rc, absent.calls, absent.sleeps]).toEqual([0, 1, ""]);
    expect(absent.stdout).toContain("visibility=absent phase=before-push");
    expect(absent.stdout).not.toContain("HTTP404");
    const priv = run("mirror", "assert_ghcr_absent_or_private", [PRIVATE]);
    expect([priv.rc, priv.calls]).toEqual([0, 1]);
    expect(priv.stdout).toContain("visibility=private phase=before-push");
    for (const [answer, says] of [["unreachable", "could not reach"], ["500", "no verdict"], ["403", "no verdict"]] as const) {
      const r = run("mirror", "assert_ghcr_absent_or_private", [answer, PRIVATE]);
      expect([r.rc, r.calls], answer).toEqual([1, 1]);
      expect(r.stdout, answer).not.toContain("REACHED-NEXT-STEP");
      expect(r.stderr, answer).toContain(says);
      expect(r.stderr, answer).not.toContain("delete the package");
    }
    const pub = run("mirror", "assert_ghcr_absent_or_private", [PUBLIC]);
    expect(pub.rc).toBe(1);
    expect(pub.stdout).not.toContain("REACHED-NEXT-STEP");
    expect(pub.stderr).toContain("delete the package");
  });
});

// Guard 2d drives the engine's own signing functions (extracted from the engine, run with the engine's
// own `fail` and its own pin lines) against a fake cosign on PATH. It covers AC-A15's "verify fails on
// an unsigned index" and the mirror-leg half of AC-L8's "refuses an unsigned or wrongly signed index"
// (CTO F36; the restore-engine half lands with obligation 7 in PR-3b). Every fixture answer below was
// measured 2026-12-06 with cosign v3.1.1 against a throwaway zot; `wrongid` is a copy signed with a
// throwaway key (no certificate, no transparency-log entry), i.e. an index signed by anyone else.
describe("Guard 2d — each cosign answer leads where CTO F36 and F39 say", () => {
  const text = read(ENGINE);
  const FUNCS = ["cosign_verify", "assert_signed", "assert_unsigned_refused", "sign"];
  const DIGEST = `sha256:${"ab".repeat(32)}`;
  const GHCR_REPO = "ghcr.io/jikig-ai/mirror-under-test";
  const extract = (): string => {
    const parts = [/^fail\(\) \{.*\}$/m.exec(text)?.[0], `ROOT=${JSON.stringify(REPO_ROOT)}`];
    for (const want of COSIGN_PIN_LINES.slice(0, 5)) parts.push(text.split("\n").find((l) => l === want));
    for (const f of FUNCS) parts.push(new RegExp(`^${f}\\(\\) \\{\\n[\\s\\S]*?\\n\\}$`, "m").exec(text)?.[0]);
    if (parts.some((p) => !p)) throw new Error("could not extract the engine's signing functions");
    return parts.join("\n");
  };
  // Fake cosign answers: `ok` (exit 0, a JSON payload), `unsigned` (the measured v3.1.1 answer),
  // `wrongid` (the measured answer for a signature by another signer, exit 1), `typo` (the measured
  // unknown-flag answer, exit 1),
  // `unsigned-rc1` (the unsigned text under another exit code) and `rc10-other` (exit 10, other text).
  const ANSWERS: Record<string, [number, string]> = {
    ok: [0, ""],
    unsigned: [COSIGN_UNSIGNED_RC, `${COSIGN_UNSIGNED_LINE}\nerror during command execution: no signatures found`],
    wrongid: [1, "Error: no matching attestations: failed to verify log inclusion: not enough verified log entries from transparency log: 0 < 1"],
    typo: [1, "Error: unknown flag: --certificate-identityy\nerror during command execution: unknown flag: --certificate-identityy"],
    "unsigned-rc1": [1, COSIGN_UNSIGNED_LINE],
    "rc10-other": [COSIGN_UNSIGNED_RC, "Error: something else"],
  };
  type Run = { rc: number | null; stdout: string; stderr: string; argv: string[][] };
  const run = (call: string, answer: string): Run => {
    const dir = mkdtempSync(path.join(tmpdir(), "mirror-cosign-"));
    try {
      const bin = path.join(dir, "bin");
      mkdirSync(bin);
      const [rc, err] = ANSWERS[answer];
      writeFileSync(path.join(dir, "err"), err ? `${err}\n` : "");
      // One record per call: each argument on its own line, then a separator line.
      writeFileSync(
        path.join(bin, "cosign"),
        `#!/usr/bin/env bash\nfor a in "$@"; do printf '%s\\n' "$a" >> "${dir}/argv"; done\necho --- >> "${dir}/argv"\n` +
          `[[ -t 0 ]] || cat >/dev/null\nprintf '[{"critical":{}}]\\n'\ncat "${dir}/err" >&2\nexit ${rc}\n`,
      );
      chmodSync(path.join(bin, "cosign"), 0o755);
      const script =
        `set -euo pipefail\nDIGEST=${DIGEST}\nGHCR_REPO=${GHCR_REPO}\nSIGNED=0\nREFUSED=0\n${extract()}\n` +
        `${call}\necho "REACHED-NEXT-STEP signed=$SIGNED refused=$REFUSED"\n`;
      const r = spawnSync("bash", ["-c", script], { encoding: "utf8", env: { PATH: `${bin}:${process.env.PATH}`, HOME: dir } as unknown as NodeJS.ProcessEnv });
      const raw = existsSync(path.join(dir, "argv")) ? readFileSync(path.join(dir, "argv"), "utf8") : "";
      const argv = raw.split("---\n").filter(Boolean).map((rec) => rec.replace(/\n$/, "").split("\n"));
      return { rc: r.status, stdout: r.stdout, stderr: r.stderr, argv };
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  };
  const verifyArgv = (ref: string) => [
    "verify", "--offline", `--trusted-root=${path.join(REPO_ROOT, TRUSTED_ROOT)}`,
    "--certificate-identity", COSIGN_IDENTITY,
    "--certificate-oidc-issuer", COSIGN_ISSUER,
    "--certificate-github-workflow-repository", COSIGN_WF_REPO,
    "--certificate-github-workflow-ref", COSIGN_WF_REF,
    ref,
  ];

  it("assert_signed: a verified signature proceeds, counts, and cosign got exactly the pinned flags on the digest", () => {
    const r = run(`assert_signed ${GHCR_REPO}`, "ok");
    expect(r.rc, r.stderr).toBe(0);
    expect(r.stdout).toContain(`IRON_PROXY_MIRROR_SIGNED target=${GHCR_REPO}@${DIGEST}`);
    expect(r.stdout).toContain("REACHED-NEXT-STEP signed=1 refused=0");
    expect(r.argv).toEqual([verifyArgv(`${GHCR_REPO}@${DIGEST}`)]);
  });

  it.each(["unsigned", "wrongid", "typo", "unsigned-rc1", "rc10-other"])("assert_signed refuses the %s answer and stops the run", (answer) => {
    const r = run(`assert_signed ${GHCR_REPO}`, answer);
    expect(r.rc).toBe(1);
    expect(r.stdout).not.toContain("REACHED-NEXT-STEP");
    expect(r.stdout).not.toContain("IRON_PROXY_MIRROR_SIGNED");
    expect(r.stderr).toMatch(/^::error::IRON_PROXY_MIRROR_FAIL stage=signature /m);
    expect(r.argv).toEqual([verifyArgv(`${GHCR_REPO}@${DIGEST}`)]);
  });

  it("assert_unsigned_refused: only the measured unsigned answer counts as a refusal", () => {
    const r = run(`assert_unsigned_refused ${GHCR_REPO}`, "unsigned");
    expect(r.rc, r.stderr).toBe(0);
    expect(r.stdout).toContain(`IRON_PROXY_MIRROR_UNSIGNED_REFUSED target=${GHCR_REPO}@${DIGEST}`);
    expect(r.stdout).toContain("REACHED-NEXT-STEP signed=0 refused=1");
    expect(r.argv).toEqual([verifyArgv(`${GHCR_REPO}@${DIGEST}`)]);
  });

  it.each(["ok", "wrongid", "typo", "unsigned-rc1", "rc10-other"])("assert_unsigned_refused fails the run on the %s answer", (answer) => {
    const r = run(`assert_unsigned_refused ${GHCR_REPO}`, answer);
    expect(r.rc).toBe(1);
    expect(r.stdout).not.toContain("REACHED-NEXT-STEP");
    expect(r.stdout).not.toContain("IRON_PROXY_MIRROR_UNSIGNED_REFUSED");
    expect(r.stderr).toMatch(/^::error::IRON_PROXY_MIRROR_FAIL stage=rehearse-signature /m);
  });

  it("sign: signs the GHCR digest, never a tag, and a failed sign stops the run", () => {
    const ok = run("sign", "ok");
    expect(ok.rc, ok.stderr).toBe(0);
    expect(ok.argv).toEqual([["sign", "--yes", `${GHCR_REPO}@${DIGEST}`]]);
    const bad = run("sign", "typo");
    expect(bad.rc).toBe(1);
    expect(bad.stdout).not.toContain("REACHED-NEXT-STEP");
    expect(bad.stderr).toMatch(/^::error::IRON_PROXY_MIRROR_FAIL stage=sign /m);
  });
});

describe("Guard 3 — A-5 scope: only reviewed files name the image or its digest", () => {
  // A closed set, not a list of roots: every tracked file that names the image (any spelling) or
  // the pin digest must be on this reviewed list. A new mention anywhere, production config
  // included, goes red until it is reviewed. PR-3 narrows this to admit exactly its reference.
  const ALLOWED_PREFIXES = ["knowledge-base/", "apps/web-platform/test/infra/egress-injector-spike/"];
  const ALLOWED_FILES = [
    ".github/workflows/iron-proxy-image-mirror.yml",
    // crane pin parity list (a test; not shipped to any host)
    "apps/web-platform/infra/inngest-bootstrap-mirror-only.test.sh",
    "apps/web-platform/infra/iron-proxy-image.provenance.md",
    // bridge caller membership list (a test; not shipped to any host)
    "apps/web-platform/infra/registry-zot-inventory-workflow-guard.test.sh",
    // a certificate-path denylist regex (`iron-?proxy`); names no image
    "apps/web-platform/test/credential-broker/a1-env-parity.test.ts",
    "apps/web-platform/test/credential-broker/inject-hosts-consistency.test.ts",
    "apps/web-platform/test/egress-injector-policy.test.ts",
    "apps/web-platform/test/egress-injector-router.test.ts",
    "apps/web-platform/test/infra/iron-proxy-image-pin.test.ts",
    "apps/web-platform/test/repo-wide-suites.ts",
    "plugins/soleur/skills/brainstorm-techniques/references/technical-ruling-delegation.md",
    "scripts/iron-proxy-image-mirror.sh",
    // the PR fan-out ledger's row for the mirror workflow: CI configuration read only by CI
    // (cancel-superseded-pr-runs), not host config; DPIA section 14 item 3 names it
    "scripts/pr-fanout-ledger.txt",
  ];
  const PRODUCTION = /^apps\/web-platform\/(server|lib|supabase|app|infra)\/|^apps\/web-platform\/Dockerfile|^\.github\/(workflows|actions)\//;

  it("no allowlisted path is production configuration, except the pin file, this workflow and tests", () => {
    for (const f of [...ALLOWED_FILES, ...ALLOWED_PREFIXES]) {
      if (f === "apps/web-platform/infra/iron-proxy-image.provenance.md" || f === ".github/workflows/iron-proxy-image-mirror.yml") continue;
      if (/\.test\.(sh|ts)$/.test(f)) continue;
      expect(PRODUCTION.test(f), f).toBe(false);
    }
  });

  it("every tracked file naming the image or the pin digest is on the reviewed list, and the list is not stale", () => {
    const pin = parsePin(read(SIDECAR));
    const hex = pin.digest.slice("sha256:".length);
    const r = spawnSync("git", ["grep", "-lIiE", `iron[^a-z0-9]{0,3}proxy|${hex}`], { encoding: "utf8", cwd: REPO_ROOT });
    // git grep: 0 = matches, 1 = none (impossible here: this file matches), anything else = error.
    expect(r.status, r.stderr).toBe(0);
    const hits = r.stdout.split("\n").filter(Boolean);
    expect(hits).toContain("apps/web-platform/test/infra/iron-proxy-image-pin.test.ts");
    const unreviewed = hits.filter((f) => !ALLOWED_FILES.includes(f) && !ALLOWED_PREFIXES.some((p) => f.startsWith(p)));
    expect(unreviewed).toEqual([]);
    expect(ALLOWED_FILES.filter((f) => !hits.includes(f)), "stale allowlist entries").toEqual([]);
  });
});

describe("Guard 4 — spike-measured digest equals the production pin", () => {
  it("the spike sidecar holds exactly one image ref, in its Image row, equal to the pin", () => {
    const text = read(SPIKE_SIDECAR);
    const refs = [...text.matchAll(/`docker\.io\/ironsh\/iron-proxy@(sha256:[0-9a-f]{64})`/g)];
    expect(refs.length).toBe(1);
    const rows = text.split("\n").filter((l) => /^\|\s*Image\s*\|/.test(l));
    expect(rows.length, "spike Image rows").toBe(1);
    const row = rows[0];
    const m = /`(docker\.io\/[^@`]+)@(sha256:[0-9a-f]{64})`/.exec(row!);
    expect(m, "image ref in the Image row").not.toBeNull();
    const pin = parsePin(read(SIDECAR));
    expect(m![1]).toBe(pin.upstream_repo);
    expect(m![2]).toBe(pin.digest);
  });
});
