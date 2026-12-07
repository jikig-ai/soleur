import { readFileSync, readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { describe, it, expect } from "vitest";

// Cross-artifact contract for keyward paging (#13620, ADR-341).
//
// keyward's Worker and Durable Object send their own Sentry events (apps/keyward/worker/src), and
// cron-keyward-deploy-watch raises deploy_mismatch / watch_blind / deploy_seen. Two rules in
// infra/sentry/issue-alerts.tf route them by `component=keyward` plus an `event in (...)` list, with an EMPTY trigger group so every event re-pages (#13559).
// The event vocabulary is DERIVED from the emitters, never restated: an event the code can send that neither rule
// routes is a silent page, and that is what this test refuses. alert-reference.json must mirror both rules.

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, "..");
const repo = join(root, "../..");
const read = (p: string): string => readFileSync(p, "utf8");
const stripJs = (t: string): string => t.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|[^:"'`])\/\/.*$/gm, "$1");
const stripHcl = (t: string): string =>
  t
    .split("\n")
    .filter((l) => !/^\s*#/.test(l))
    .join("\n");

const keywardSrcDir = join(repo, "apps/keyward/worker/src");
const keywardSrc = readdirSync(keywardSrcDir)
  .filter((f) => f.endsWith(".js"))
  .map((f) => stripJs(read(join(keywardSrcDir, f))))
  .join("\n");
const watcher = stripJs(read(join(root, "server/inngest/functions/cron-keyward-deploy-watch.ts")));
const tf = stripHcl(read(join(root, "infra/sentry/issue-alerts.tf")));
const reference = JSON.parse(read(join(root, "infra/sentry/alert-reference.json"))) as Record<string, any>;

const RULES = {
  keyward_release: { name: "keyward-release", freq: 6 },
  keyward_refusal_or_watch: { name: "keyward-refusal-or-watch", freq: 7 },
} as const;

/** Events the Worker can send: `event: "x"` literals plus refuse(status, reason, "event") in policy.js. */
export function workerEvents(src: string): Set<string> {
  const out = new Set<string>();
  for (const m of src.matchAll(/\bevent:\s*"([a-z_]+)"/g)) out.add(m[1]);
  for (const m of src.matchAll(/\brefuse\(\s*\d+\s*,\s*"[a-z_]+"\s*,\s*"([a-z_]+)"\s*\)/g)) out.add(m[1]);
  // decideRelease/decideEnroll default refusals carry event "refusal" through refuse()'s default argument.
  const dflt = /function refuse\([^)]*event\s*=\s*"([a-z_]+)"/.exec(src)?.[1];
  if (dflt) out.add(dflt);
  return out;
}

/** Events the watcher can raise: its `type Event = "a" | "b"` union. */
export function watcherEvents(src: string): Set<string> {
  const u = /^type Event = ([^;]+);$/m.exec(src)?.[1] ?? "";
  return new Set([...u.matchAll(/"([a-z_]+)"/g)].map((m) => m[1]));
}

function ruleBlock(src: string, label: string): string {
  const start = src.indexOf(`resource "sentry_alert" "${label}"`);
  if (start === -1) return "";
  const rest = src.slice(start);
  const end = rest.search(/\n\}\n/);
  return end === -1 ? rest : rest.slice(0, end + 2);
}

function routed(block: string): { component?: string; events: string[] } {
  const af = block.indexOf("action_filters = [");
  const conds = af === -1 ? [] : [...block.slice(af).matchAll(/tagged_event\s*=\s*\{([^}]*)\}/g)].map((m) => m[1]);
  const val = (key: string, match: string) =>
    conds
      .filter((c) => new RegExp(`key\\s*=\\s*"${key}"`).test(c) && new RegExp(`match\\s*=\\s*"${match}"`).test(c))
      .map((c) => /value\s*=\s*"([^"]+)"/.exec(c)?.[1] ?? "")[0];
  return { component: val("component", "eq"), events: (val("event", "in") ?? "").split(",").filter(Boolean) };
}

describe("keyward paging contract", () => {
  const worker = workerEvents(keywardSrc);
  const watch = watcherEvents(watcher);

  it("derives a non-trivial event vocabulary from both emitters", () => {
    expect([...worker].sort()).toEqual(["admin", "clone_evidence", "control_unreachable", "enroll", "refusal", "release"]);
    expect([...watch].sort()).toEqual(["deploy_mismatch", "deploy_seen", "watch_blind"]);
  });

  it("every emitted event is routed by exactly one keyward rule", () => {
    const routedBy = new Map<string, string[]>();
    for (const label of Object.keys(RULES)) {
      const r = routed(ruleBlock(tf, label));
      expect(r.component, label).toBe("keyward");
      for (const e of r.events) routedBy.set(e, [...(routedBy.get(e) ?? []), label]);
    }
    for (const e of [...worker, ...watch]) expect(routedBy.get(e), e).toHaveLength(1);
    // and nothing routed that nobody emits (a typo'd value is a dark page)
    for (const e of routedBy.keys()) expect(worker.has(e) || watch.has(e), e).toBe(true);
  });

  it("both rules re-page on every event and use their distinct frequency", () => {
    for (const [label, { freq }] of Object.entries(RULES)) {
      const b = ruleBlock(tf, label);
      expect(b, label).not.toBe("");
      expect(/^\s*trigger_conditions\s*=\s*\[\]\s*$/m.test(b), label).toBe(true);
      expect(new RegExp(`frequency_minutes\\s*=\\s*${freq}\\b`).test(b), label).toBe(true);
    }
  });

  it("the watcher tags every raise with component=keyward and its event", () => {
    expect(/tags:\s*\{\s*component:\s*"keyward",\s*event:\s*f\.event,\s*cause:\s*f\.cause\s*\}/.test(watcher)).toBe(true);
  });

  it("the Worker tags every event with component=keyward", () => {
    expect(/const tags = \{ component: "keyward" \}/.test(keywardSrc)).toBe(true);
  });

  it("alert-reference.json mirrors both rules", () => {
    for (const [label, { name, freq }] of Object.entries(RULES)) {
      const ref = reference[name];
      expect(ref, name).toBeDefined();
      expect(ref.frequency).toBe(freq);
      expect(ref.triggerConditions).toEqual([]);
      const conds = ref.actionFilters[0].conditions.map((c: any) => `${c.comparison.key}:${c.comparison.match}:${c.comparison.value}`);
      const r = routed(ruleBlock(tf, label));
      expect(conds).toEqual([`component:eq:keyward`, `event:in:${r.events.join(",")}`]);
    }
  });

  // Negative controls: each extractor fails on its mutation.
  it("negative controls", () => {
    expect(workerEvents('emit({ event: "new_thing" })').has("new_thing")).toBe(true);
    expect(watcherEvents('type Event = "a" | "b";\n')).toEqual(new Set(["a", "b"]));
    const full = "refusal,clone_evidence,control_unreachable,deploy_mismatch,watch_blind,deploy_seen";
    expect(tf).toContain(full);
    const mutated = tf.replace(full, "refusal,clone_evidence,deploy_mismatch,watch_blind");
    expect(routed(ruleBlock(mutated, "keyward_refusal_or_watch")).events).not.toContain("control_unreachable");
    expect(routed(ruleBlock(mutated, "keyward_refusal_or_watch")).events).not.toContain("deploy_seen");
    expect(ruleBlock(tf, "keyward_nope")).toBe("");
  });
});
