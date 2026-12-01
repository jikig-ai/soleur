import { describe, it, expect } from "vitest";
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { spawnSync } from "node:child_process";
import path from "node:path";
import { parse as parseYaml } from "yaml";

// Guards for the iron-proxy image pin and its mirror workflow (gate A-5 of the
// 2026-11-18 DPIA re-screen, PR-2 of #11637). Plan:
// knowledge-base/project/plans/2026-12-01-feat-iron-proxy-image-mirror-digest-pin-plan.md
// section "Guard Contract". No network: every check reads files in this checkout.
//
// Guard 1: pin shape and retention fit. Guard 2: workflow shape.
// Guard 3: A-5 scope (no production config or restore path names the image before PR-3).
// Guard 4: spike-measured digest equals the production pin (drift between two literals).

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

// zot keepTags patterns, read from the retention block of the registry cloud-init.
// zot v2.1.22 matches them with Go regexp MatchString: UNANCHORED (measured,
// pkg/retention/matcher.go). The JS RegExp below is used unanchored to match.
function keepTagPatterns(): string[] {
  const text = read(ZOT_CLOUD_INIT);
  // The array closes on a line holding only `]`; each member's own `]` is inline.
  const block = /"keepTags"\s*:\s*\[([\s\S]*?)\n\s*\]/.exec(text);
  if (!block) throw new Error("keepTags block not found in cloud-init-registry.yml");
  const pats: string[] = [];
  for (const m of block[1].matchAll(/"patterns"\s*:\s*\[([^\]]*)\]/g)) {
    for (const s of m[1].matchAll(/"([^"]+)"/g)) pats.push(s[1]);
  }
  if (pats.length === 0) throw new Error("keepTags block has no patterns");
  return pats;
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

  it("mirror tag is a v-semver tag that a zot keepTags pattern keeps", () => {
    expect(pin.mirror_tag).toMatch(/^v[0-9]+\.[0-9]+\.[0-9]+$/);
    const pats = keepTagPatterns();
    expect(pats.some((p) => new RegExp(p).test(pin.mirror_tag))).toBe(true);
  });

  it("the engine parses the same pin as this test", () => {
    expect(enginePrintPin()).toEqual(pin);
  });

  it("the engine refuses any argument shape other than --mode <known>", () => {
    for (const args of [[], ["--mode"], ["--mode", "bogus"], ["--mode", "print-pin", "--extra"], ["--digest", "x"]]) {
      const r = spawnSync("bash", [ENGINE, ...args], { encoding: "utf8", cwd: REPO_ROOT });
      expect(r.status, `args ${JSON.stringify(args)}`).not.toBe(0);
    }
  });
});

type Step = { name?: string; run?: string; if?: string; "continue-on-error"?: unknown; uses?: string };
type Job = { if?: string; permissions?: Record<string, string>; steps?: Step[]; "continue-on-error"?: unknown; environment?: unknown };

describe("Guard 2 — mirror workflow shape", () => {
  const text = read(WORKFLOW);
  const wf = parseYaml(text) as { on: Record<string, unknown>; jobs: Record<string, Job> };
  const pin = parsePin(read(SIDECAR));

  it("triggers are exactly pull_request and workflow_dispatch, with one dispatch input: mode", () => {
    expect(Object.keys(wf.on).sort()).toEqual(["pull_request", "workflow_dispatch"]);
    const dispatch = wf.on.workflow_dispatch as { inputs?: Record<string, unknown> };
    expect(Object.keys(dispatch.inputs ?? {})).toEqual(["mode"]);
  });

  it("carries no copy of the pin", () => {
    expect(text).not.toContain(pin.digest.slice("sha256:".length));
    expect(text).not.toContain("ironsh/");
  });

  it("has the rehearse, mirror and verify jobs", () => {
    for (const j of ["rehearse", "mirror", "verify"]) expect(wf.jobs[j], j).toBeDefined();
  });

  it("write jobs run only on a dispatch from main for their own mode", () => {
    for (const [j, mode] of [["mirror", "mirror"], ["verify", "verify"]] as const) {
      const cond = (wf.jobs[j].if ?? "").replace(/\s+/g, " ");
      expect(cond, j).toContain("github.event_name == 'workflow_dispatch'");
      expect(cond, j).toContain("github.ref == 'refs/heads/main'");
      expect(cond, j).toContain(`inputs.mode == '${mode}'`);
    }
    expect(wf.jobs.verify.permissions?.packages).not.toBe("write");
    expect(wf.jobs.rehearse.permissions?.packages).not.toBe("write");
  });

  it("every engine step fails closed", () => {
    let engineSteps = 0;
    for (const [j, job] of Object.entries(wf.jobs)) {
      expect(job["continue-on-error"], j).toBeUndefined();
      for (const step of job.steps ?? []) {
        if (!(step.run ?? "").includes("scripts/iron-proxy-image-mirror.sh")) continue;
        engineSteps++;
        expect(step["continue-on-error"], `${j}/${step.name}`).toBeUndefined();
        expect(step.if, `${j}/${step.name}`).toBeUndefined();
        for (const line of (step.run ?? "").split("\n")) {
          if (line.includes("iron-proxy-image-mirror.sh")) expect(line, `${j}/${step.name}`).not.toMatch(/\|\|\s*(true|:)/);
        }
      }
    }
    expect(engineSteps).toBeGreaterThanOrEqual(3);
  });
});

describe("Guard 3 — A-5 scope: no production config or restore path names the image", () => {
  const ROOTS: { label: string; files: () => string[] }[] = [
    { label: "apps/web-platform/server", files: () => walk("apps/web-platform/server") },
    { label: "apps/web-platform/lib", files: () => walk("apps/web-platform/lib") },
    { label: "apps/web-platform/supabase", files: () => walk("apps/web-platform/supabase") },
    { label: "apps/web-platform/infra/*.tf", files: () => glob("apps/web-platform/infra", /\.tf$/) },
    { label: "apps/web-platform/infra/cloud-init-*.yml", files: () => glob("apps/web-platform/infra", /^cloud-init-.*\.ya?ml$/) },
    { label: "scripts/registry-pull-path-health.sh", files: () => one("scripts/registry-pull-path-health.sh") },
    { label: "scripts/registry-restore-from-ghcr.sh", files: () => one("scripts/registry-restore-from-ghcr.sh") },
  ];

  function walk(rel: string): string[] {
    const abs = path.join(REPO_ROOT, rel);
    if (!existsSync(abs)) throw new Error(`scanned root missing: ${rel}`);
    const out: string[] = [];
    const stack = [abs];
    while (stack.length) {
      const d = stack.pop()!;
      for (const e of readdirSync(d)) {
        const p = path.join(d, e);
        if (statSync(p).isDirectory()) stack.push(p);
        else out.push(p);
      }
    }
    return out;
  }
  function glob(rel: string, re: RegExp): string[] {
    const abs = path.join(REPO_ROOT, rel);
    if (!existsSync(abs)) throw new Error(`scanned root missing: ${rel}`);
    return readdirSync(abs).filter((f) => re.test(f)).map((f) => path.join(abs, f));
  }
  function one(rel: string): string[] {
    const abs = path.join(REPO_ROOT, rel);
    if (!existsSync(abs)) throw new Error(`scanned root missing: ${rel}`);
    return [abs];
  }

  it("scans every root and finds no reference", () => {
    expect(ROOTS.length).toBe(7);
    const hits: string[] = [];
    for (const root of ROOTS) {
      const files = root.files();
      expect(files.length, root.label).toBeGreaterThan(0);
      for (const f of files) {
        if (/iron-?proxy/i.test(readFileSync(f, "utf8"))) hits.push(path.relative(REPO_ROOT, f));
      }
    }
    expect(hits).toEqual([]);
  });
});

describe("Guard 4 — spike-measured digest equals the production pin", () => {
  it("the spike sidecar holds exactly one image ref, in its Image row, equal to the pin", () => {
    const text = read(SPIKE_SIDECAR);
    const refs = [...text.matchAll(/`docker\.io\/ironsh\/iron-proxy@(sha256:[0-9a-f]{64})`/g)];
    expect(refs.length).toBe(1);
    const row = text.split("\n").find((l) => /^\|\s*Image\s*\|/.test(l));
    expect(row, "spike Image row").toBeDefined();
    const m = /`(docker\.io\/[^@`]+)@(sha256:[0-9a-f]{64})`/.exec(row!);
    expect(m, "image ref in the Image row").not.toBeNull();
    const pin = parsePin(read(SIDECAR));
    expect(m![1]).toBe(pin.upstream_repo);
    expect(m![2]).toBe(pin.digest);
  });
});
