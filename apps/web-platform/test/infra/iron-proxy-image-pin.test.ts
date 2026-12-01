import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import path from "node:path";
import { parse as parseYaml } from "yaml";

// Guards for the iron-proxy image pin and its mirror workflow (gate A-5 of the
// 2026-11-18 DPIA re-screen, PR-2 of #11637). Plan:
// knowledge-base/project/plans/archive/20261202-001709-2026-12-01-feat-iron-proxy-image-mirror-digest-pin-plan.md
// section "Guard Contract".
//
// Guard 1: pin shape and retention fit. Guard 2: workflow shape. Guard 2b: the engine's GHCR
// visibility reads sit before the push, after it, and before zot (CLO ruling L3).
// Guard 3: A-5 scope (only reviewed files name the image or its digest before PR-3).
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

// zot's repository globs: `**` crosses `/`, `*` does not.
function globMatches(glob: string, repo: string): boolean {
  const re = glob.replace(/[.+^$()|[\]\\]/g, "\\$&").replace(/\*\*/g, "\u0000").replace(/\*/g, "[^/]*").replace(/\u0000/g, ".*");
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

describe("Guard 1 — iron-proxy pin shape and retention fit", () => {
  const pin = parsePin(read(SIDECAR));

  it("digest is sha256 plus 64 lowercase hex", () => {
    expect(pin.digest).toMatch(/^sha256:[0-9a-f]{64}$/);
  });

  it("repos are well formed", () => {
    expect(pin.upstream_repo).toMatch(/^docker\.io\/[a-z0-9._-]+\/[a-z0-9._-]+$/);
    expect(pin.mirror_repo).toMatch(/^jikig-ai\/[a-z0-9._-]+$/);
  });

  it("mirror tag is a v-semver tag that zot's retention keeps unconditionally", () => {
    expect(pin.mirror_tag).toMatch(/^v[0-9]+\.[0-9]+\.[0-9]+$/);
    const entry = keepTagsEntryFor(pin.mirror_repo, pin.mirror_tag);
    expect(entry, "first matching keepTags entry").toBeDefined();
    for (const k of ["pulledWithin", "pushedWithin", "mostRecentlyPulledCount"]) expect(entry![k], k).toBeUndefined();
    const count = entry!.mostRecentlyPushedCount;
    expect(count === undefined || (Number.isInteger(count) && (count as number) >= 0), "mostRecentlyPushedCount").toBe(true);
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
    permissions: { contents: "read", packages: "write" },
    environment: "infra-privileged",
  },
  verify: {
    if: "github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main' && inputs.mode == 'verify'",
    permissions: { contents: "read", packages: "read" },
    environment: undefined,
  },
} as const;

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
      const done = steps.slice(at + 1).filter((s) => (s.run ?? "").includes(`grep -qx 'IRON_PROXY_MIRROR_DONE mode=${j} targets=2'`));
      expect(done.length, `${j}: completion-line step after the engine`).toBe(1);
      expect(done[0].if, `${j}: completion step if`).toBeUndefined();
      expect(done[0]["continue-on-error"], `${j}: completion step continue-on-error`).toBeUndefined();
      expect((done[0].run ?? "").trimStart().startsWith("set -euo pipefail\n"), `${j}: completion pipefail`).toBe(true);
    }
  });
});

describe("Guard 2b — the engine reads GHCR visibility before the push, after it, and before zot", () => {
  const text = read(ENGINE);
  const arm = (mode: string): string[] => {
    const m = new RegExp(`\\n  ${mode}\\)\\n([\\s\\S]*?)\\n    ;;`).exec(text);
    if (!m) throw new Error(`engine has no ${mode}) arm`);
    return m[1].split("\n").map((l) => l.replace(/#.*$/, "").trim()).filter(Boolean);
  };
  const idx = (lines: string[], stmt: string) => {
    const hits = lines.flatMap((l, i) => (l === stmt ? [i] : []));
    expect(hits.length, stmt).toBe(1);
    return hits[0];
  };

  it("mirror: absent-or-private, push, private, then zot", () => {
    const a = arm("mirror");
    const pre = idx(a, 'assert_ghcr_absent_or_private "$PACKAGE"');
    const push = idx(a, 'copy "$SRC" "$GHCR_REF"');
    const post = idx(a, 'assert_ghcr_private "$PACKAGE"');
    const zot = idx(a, 'copy "$GHCR_REF" "$ZOT_REF"');
    expect(pre < push && push + 1 === post && post < zot).toBe(true);
  });

  it("verify: private before any digest verdict", () => {
    const a = arm("verify");
    expect(idx(a, 'assert_ghcr_private "$PACKAGE"')).toBeLessThan(idx(a, 'verify_target "$GHCR_REF"'));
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
    "apps/web-platform/test/credential-broker/inject-hosts-consistency.test.ts",
    "apps/web-platform/test/egress-injector-policy.test.ts",
    "apps/web-platform/test/egress-injector-router.test.ts",
    "apps/web-platform/test/infra/iron-proxy-image-pin.test.ts",
    "apps/web-platform/test/repo-wide-suites.ts",
    "plugins/soleur/skills/brainstorm-techniques/references/technical-ruling-delegation.md",
    "scripts/iron-proxy-image-mirror.sh",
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
    const r = spawnSync("git", ["grep", "-lIiE", `iron[-_. ]?proxy|${hex}`], { encoding: "utf8", cwd: REPO_ROOT });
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
