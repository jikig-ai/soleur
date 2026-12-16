// The step-key and job-key contract shared by terraform-target-parity.test.ts (the two apply steps, the apply job and
// the workflow level) and web-host-escrow-preflight-census.test.ts (the coherence preflight step and the host-creating
// jobs around it), #13737. One copy, so the two suites hold their pinned steps to the same shape and the same messages.
//
// Every check here is a CLOSED set over YAML keys, never a deny-list of names: a key nobody pinned (a job `container:`,
// `services:` or `defaults:`, a step or job env name such as BASH_ENV, PATH or LD_PRELOAD) is RED by not being pinned.
// Values written at RUN TIME to $GITHUB_ENV / $GITHUB_PATH are not YAML keys and stay outside (#13829).

/** The workflow-level INFRA_DIR value, exactly. Every pinned step's working-directory is `${{ env.INFRA_DIR }}`, so a
 *  pin on the expression alone would let the value move. */
export const INFRA_DIR_VALUE = "apps/web-platform/infra";

const list = (xs: readonly string[]) => xs.join(",") || "(none)";

/** A node's key set against its pinned set; null when it matches. A non-mapping node is never a match. */
export function keySetViolation(node: unknown, want: readonly string[], what = "keys"): string | null {
  if (typeof node !== "object" || node === null || Array.isArray(node)) return `${what}: not a mapping (${JSON.stringify(node ?? null)})`;
  const keys = Object.keys(node).sort();
  const w = [...want].sort();
  return keys.join(",") === w.join(",") ? null : `${what} are ${list(keys)}, want exactly ${list(w)}`;
}

/** The env: key set of a workflow, job or step node against its pinned set; null when it matches. An absent env: is the
 *  empty set; a non-mapping env: (an expression string) is never a match. */
export function envKeySetViolation(node: Record<string, any> | undefined, want: readonly string[]): string | null {
  const env = node?.env ?? {};
  if (typeof env !== "object" || Array.isArray(env)) return `env: is not a mapping (${JSON.stringify(env)})`;
  return keySetViolation(env, want, "env keys");
}

/** THE step-key check for every pinned step: env: keys exactly `env`, no shell: key, working-directory exactly `wd`. */
export function pinnedStepViolations(st: Record<string, any>, env: readonly string[], wd: string): string[] {
  const v: string[] = [];
  const e = envKeySetViolation(st, env);
  if (e) v.push(e);
  if ("shell" in st) v.push(`a shell: key (${JSON.stringify(st.shell)})`);
  if (st["working-directory"] !== wd) v.push(`working-directory is ${JSON.stringify(st["working-directory"] ?? null)}, want ${wd}`);
  return v;
}

/** A guarded job's pinned shape: its top-level key set, its env: key set and its runner label, each exactly. */
export type JobContract = { keys: readonly string[]; env: readonly string[]; runsOn: string };

/** THE job-key check for every job whose steps a guard pins. The key set is closed, so `container:` (its image supplies
 *  the bash, git and terraform the step runs; its env and options reach every step), `services:` and `defaults:` (a
 *  default shell wraps every step) are RED with any key added later. */
export function jobContractViolations(job: unknown, want: JobContract): string[] {
  if (typeof job !== "object" || job === null || Array.isArray(job)) return [`not a mapping (${JSON.stringify(job ?? null)})`];
  const j = job as Record<string, any>;
  const v: string[] = [];
  const k = keySetViolation(j, want.keys);
  if (k) v.push(k);
  const e = envKeySetViolation(j, want.env);
  if (e) v.push(e);
  if (j["runs-on"] !== want.runsOn) v.push(`runs-on is ${JSON.stringify(j["runs-on"] ?? null)}, want ${want.runsOn}`);
  return v;
}
