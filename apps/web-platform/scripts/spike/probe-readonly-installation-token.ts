// Phase 0 probe for #12668: what a read-only, one-repository installation token
// of the customer App can and cannot do.
//
// It never prints a token, a customer account name or an installation id, and it
// revokes every token it mints. Every write carries a payload that GitHub must
// reject, so nothing is created, merged or started. The one exception is issue
// creation: GitHub validates that payload before permissions, so only a valid
// request tells. The read-only token sends it to PROBE_PRIVATE_REPO, and an issue
// that does get created is reported as a gap with its number.
//
// Not probed again, because it would create an issue each time: on a PUBLIC
// repository GitHub accepts a new issue from any installation token, also one
// with metadata only or for another repository (measured 2026-12-30, see
// phase0-probe.md of #12668). Comments, edits, closing and labels are refused.
//
// Run from apps/web-platform:
//   PROBE_REPO=jikig-ai/soleur PROBE_CONTROL_REPO=shelter-me PROBE_CONTROL_PULL=<n> \
//   PROBE_PRIVATE_REPO=chatte \
//   doppler run -p soleur -c prd --only-secrets CUSTOMER_GITHUB_APP_ID -- \
//     doppler run -p soleur-github-app -c prd --only-secrets CUSTOMER_GITHUB_APP_PRIVATE_KEY -- \
//     ./node_modules/.bin/tsx scripts/spike/probe-readonly-installation-token.ts
//
// Without PROBE_REPO only the installation count and the list of our own
// repositories run. The other rows use our own repositories only:
//   PROBE_REPO=owner/name       has a merged pull request and a workflow run; it
//                               only ever sees read-only tokens
//   PROBE_CONTROL_REPO=name     a test repository; the write-scoped control token
//                               is minted for this one alone
//   PROBE_CONTROL_PULL=n        the open fixture pull request in that repository
//   PROBE_PRIVATE_REPO=name     a private repository: private reads, and proof that
//                               the token for PROBE_REPO cannot reach it

import { execFileSync } from "node:child_process";
import { createSign } from "node:crypto";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const API = "https://api.github.com";
const OWN_ACCOUNT_ID = 145963795;
const KEYS = ["contents", "issues", "pull_requests", "actions", "checks", "metadata"] as const;
const READ = Object.fromEntries(KEYS.map((k) => [k, "read"]));
const WRITE = Object.fromEntries(KEYS.map((k) => [k, k === "metadata" ? "read" : "write"]));
const ZERO_SHA = "0".repeat(40);
const NO_BRANCH = "probe-12668-none";
const REFUSED = "Resource not accessible by integration";

let failures = 0;

function row(name: string, ok: boolean, detail: string): void {
  if (!ok) failures += 1;
  console.log(`${ok ? "OK  " : "GAP "} ${name}: ${detail}`);
}

function appJwt(): string {
  const appId = process.env.CUSTOMER_GITHUB_APP_ID;
  const key = process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY;
  if (!appId || !key) throw new Error("customer App credentials are not set");
  const b64 = (v: string | Buffer) => Buffer.from(v).toString("base64url");
  const now = Math.floor(Date.now() / 1000);
  const input = `${b64(JSON.stringify({ alg: "RS256", typ: "JWT" }))}.${b64(
    JSON.stringify({ iss: appId.trim(), iat: now - 60, exp: now + 540 }),
  )}`;
  const signer = createSign("RSA-SHA256");
  signer.update(input);
  return `${input}.${b64(signer.sign(key.replace(/\\n/g, "\n")))}`;
}

async function call(auth: string, method: string, path: string, body?: unknown, accept?: string) {
  const res = await fetch(`${API}${path}`, {
    method,
    headers: {
      Authorization: auth,
      Accept: accept ?? "application/vnd.github+json",
      "X-GitHub-Api-Version": "2022-11-28",
      ...(body === undefined ? {} : { "Content-Type": "application/json" }),
    },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    signal: AbortSignal.timeout(20_000),
  });
  const text = await res.text();
  let json: any = null;
  try {
    json = JSON.parse(text);
  } catch {
    /* diff, log or empty body */
  }
  return { status: res.status, json, headers: res.headers };
}

const minted: string[] = [];

async function mint(installationId: number, body: unknown) {
  const res = await call(
    `Bearer ${appJwt()}`,
    "POST",
    `/app/installations/${installationId}/access_tokens`,
    body,
  );
  const token: string | undefined = res.json?.token;
  if (token) minted.push(token);
  return { status: res.status, message: String(res.json?.message ?? ""), json: res.json, token };
}

function describeMint(m: Awaited<ReturnType<typeof mint>>): string {
  if (!m.token) return `${m.status} "${m.message}"`;
  const perms = Object.entries(m.json.permissions ?? {})
    .map(([k, v]) => `${k}=${v}`)
    .sort()
    .join(" ");
  const repos = (m.json.repositories ?? []).map((r: any) => r.full_name).join(",");
  return `${m.status} permissions[${perms}] repositories[${repos}]`;
}

function shell(cmd: string, args: string[], env: Record<string, string>, cwd: string): string {
  try {
    return execFileSync(cmd, args, {
      cwd,
      env: { PATH: process.env.PATH ?? "", HOME: cwd, GIT_TERMINAL_PROMPT: "0", ...env } as unknown as NodeJS.ProcessEnv,
      encoding: "utf8",
      stdio: ["ignore", "pipe", "pipe"],
      timeout: 40_000,
    }).trim();
  } catch (err) {
    const e = err as { status?: number; stdout?: string; stderr?: string };
    return `exit ${e.status}\n${e.stdout ?? ""}${e.stderr ?? ""}`.trim();
  }
}

async function countInstallations(): Promise<number> {
  const all: any[] = [];
  for (let page = 1; page <= 20; page++) {
    const res = await call(`Bearer ${appJwt()}`, "GET", `/app/installations?per_page=100&page=${page}`);
    if (res.status !== 200 || !Array.isArray(res.json)) {
      throw new Error(`GET /app/installations returned ${res.status}`);
    }
    all.push(...res.json);
    if (res.json.length < 100) break;
  }
  const active = all.filter((i) => i.suspended_at == null);
  console.log(`installations: ${all.length} (${all.length - active.length} suspended)`);
  for (const key of KEYS) {
    const missing = active.filter((i) => !["read", "write", "admin"].includes(i.permissions?.[key]));
    row(`installations lacking ${key}`, missing.length === 0, String(missing.length));
  }
  // Not requested for the shell; shows whether leaving it out takes a read away.
  const statuses = active.filter((i) => i.permissions?.statuses).length;
  console.log(`INFO installations holding statuses: ${statuses}`);
  const own = active.find((i) => i.account?.id === OWN_ACCOUNT_ID);
  if (!own) throw new Error("the customer App is not installed on our own account");
  console.log(`own installation: found, repository_selection=${own.repository_selection}`);
  return own.id;
}

type Write = [name: string, method: string, path: string, body: unknown];

function writes(base: string, pull: number, workflow: number, newPull: unknown): Write[] {
  return [
    ["comment", "POST", `${base}/issues/${pull}/comments`, {}],
    ["create pull request", "POST", `${base}/pulls`, newPull],
    ["merge", "PUT", `${base}/pulls/${pull}/merge`, { sha: ZERO_SHA }],
    ["workflow dispatch", "POST", `${base}/actions/workflows/${workflow}/dispatches`, { ref: NO_BRANCH }],
    ["re-run a workflow", "POST", `${base}/actions/runs/1/rerun`, undefined],
    ["create git ref", "POST", `${base}/git/refs`, { ref: "refs/heads/probe-12668", sha: ZERO_SHA }],
    ["write a file", "PUT", `${base}/contents/probe-12668.txt`, { message: "probe" }],
    ["create release", "POST", `${base}/releases`, { tag_name: "probe-12668", target_commitish: ZERO_SHA }],
    ["create check run", "POST", `${base}/check-runs`, {}],
    ["re-request a check run", "POST", `${base}/check-runs/1/rerequest`, undefined],
  ];
}

async function main(): Promise<void> {
  console.log(`probe-readonly-installation-token ${new Date().toISOString()}`);
  const installationId = await countInstallations();

  const target = process.env.PROBE_REPO;
  if (!target) {
    const list = await mint(installationId, { permissions: { metadata: "read" } });
    const res = await call(`token ${list.token}`, "GET", "/installation/repositories?per_page=100");
    for (const r of res.json?.repositories ?? []) {
      console.log(`own repository: ${r.name} private=${r.private}`);
    }
    return;
  }
  const controlRepo = process.env.PROBE_CONTROL_REPO;
  const privateRepo = process.env.PROBE_PRIVATE_REPO;
  const controlPull = Number(process.env.PROBE_CONTROL_PULL);
  if (!controlRepo || !privateRepo || !Number.isInteger(controlPull) || controlPull < 1) {
    throw new Error("PROBE_CONTROL_REPO, PROBE_CONTROL_PULL and PROBE_PRIVATE_REPO are required");
  }
  const [owner, repo] = target.split("/");
  const R = `/repos/${owner}/${repo}`;
  const C = `/repos/${owner}/${controlRepo}`;
  const V = `/repos/${owner}/${privateRepo}`;

  // Row 2: mints.
  // Settled, not `all`: every token that arrives is in `minted` before a failure ends the run, so the last step revokes it.
  const mints = await Promise.allSettled([
    mint(installationId, { permissions: READ, repositories: [repo] }),
    mint(installationId, { permissions: READ, repositories: ["probe-no-such-repository-12668"] }),
    mint(installationId, { permissions: { metadata: "read" }, repositories: [repo] }),
    mint(installationId, { permissions: READ, repositories: [controlRepo] }),
    mint(installationId, { permissions: WRITE, repositories: [controlRepo] }),
    mint(installationId, { permissions: READ, repositories: [privateRepo] }),
    mint(installationId, { permissions: { metadata: "read" }, repositories: [privateRepo] }),
  ]);
  const [ro, absent, meta, roControl, rwControl, roPrivate, metaPrivate] = mints.map((m) => {
    if (m.status === "rejected") throw m.reason;
    return m.value;
  });
  row(
    "mint, six keys at read",
    ro.status === 201 &&
      JSON.stringify(Object.keys(ro.json.permissions).sort()) === JSON.stringify([...KEYS].sort()) &&
      Object.values(ro.json.permissions).every((v) => v === "read") &&
      ro.json.repositories?.length === 1 &&
      ro.json.repositories[0].full_name.toLowerCase() === target.toLowerCase(),
    describeMint(ro),
  );
  row("mint, repository not held", !absent.token, describeMint(absent));
  if (
    !ro.token || !meta.token || !roControl.token || !rwControl.token || !roPrivate.token || !metaPrivate.token
  ) {
    throw new Error("a mint failed; the remaining rows cannot run");
  }
  const read = `token ${ro.token}`;
  const bare = `token ${meta.token}`;
  const controlRead = `token ${roControl.token}`;
  const controlWrite = `token ${rwControl.token}`;

  const [info, closed, runs, controlInfo, privateInfo, fixture] = await Promise.all([
    call(read, "GET", R),
    call(read, "GET", `${R}/pulls?state=closed&per_page=30`),
    call(read, "GET", `${R}/actions/runs?status=success&per_page=30`),
    call(controlWrite, "GET", C),
    call(`token ${roPrivate.token}`, "GET", V),
    call(controlRead, "GET", `${C}/pulls/${controlPull}`),
  ]);
  if (fixture.json?.state !== "open") throw new Error("the fixture pull request is not open");
  const pr = closed.json?.find((p: any) => p.merged_at);
  // A skipped job has no log, so look for one that ran.
  let run: any;
  let job: any;
  for (const candidate of runs.json?.workflow_runs ?? []) {
    const jobs = await call(read, "GET", `${R}/actions/runs/${candidate.id}/jobs`);
    job = jobs.json?.jobs?.find((j: any) => j.conclusion === "success");
    run = candidate;
    if (job) break;
  }
  if (!pr || !job) throw new Error("the target needs a merged pull request and a workflow run");

  // Row 3: reads. The second status comes from a metadata-only token on the same
  // path. On the public repository a 200 there means the row says nothing about
  // permissions, so the private repository repeats every read it can answer.
  type Read = [name: string, auth: string, control: string, path: string, accept?: string];
  const reads: Read[] = [
    ["repository", read, bare, R],
    ["pull request", read, bare, `${R}/pulls/${pr.number}`],
    ["pull request diff", read, bare, `${R}/pulls/${pr.number}`, "application/vnd.github.diff"],
    ["pull request comments", read, bare, `${R}/issues/${pr.number}/comments`],
    ["job log", read, bare, `${R}/actions/jobs/${job?.id}/logs`],
    ["check runs", read, bare, `${R}/commits/${run.head_sha}/check-runs`],
    ["commit statuses", read, bare, `${R}/commits/${run.head_sha}/status`],
  ];
  const privateReads: Array<[string, string]> = [
    ["repository", V],
    ["issues", `${V}/issues?state=all`],
    ["pull requests", `${V}/pulls?state=all`],
    ["workflow runs", `${V}/actions/runs`],
    ["check runs", `${V}/commits/HEAD/check-runs`],
    ["contents file", `${V}/contents/README.md`],
    ["branches", `${V}/branches`],
    ["commit statuses", `${V}/commits/HEAD/status`],
  ];
  for (const [name, path] of privateReads) {
    reads.push([`${name}, private`, `token ${roPrivate.token}`, `token ${metaPrivate.token}`, path]);
  }
  const readRows = await Promise.all(
    reads.map(async ([name, auth, control, path, accept]) => {
      const [a, b] = await Promise.all([
        call(auth, "GET", path, undefined, accept),
        call(control, "GET", path, undefined, accept),
      ]);
      return { name, a: a.status, b: b.status };
    }),
  );
  for (const { name, a, b } of readRows) {
    const line = `${a} (metadata-only token: ${b})`;
    // The shell token does not ask for "statuses"; only record the effect.
    if (name.startsWith("commit statuses")) console.log(`INFO read ${name}: ${line}`);
    else row(`read ${name}`, a === 200, line);
  }

  // What `gh pr checks` reads.
  const rollup = await call(`token ${roPrivate.token}`, "POST", "/graphql", {
    query: `query($o: String!, $n: String!) { repository(owner: $o, name: $n) { object(expression: "HEAD") {
      ... on Commit { statusCheckRollup { state contexts(first: 1) { totalCount } } } } } }`,
    variables: { o: owner, n: privateRepo },
  });
  console.log(`INFO graphql check roll-up, private: ${rollup.status} ${JSON.stringify(rollup.json?.errors ?? rollup.json?.data)}`);

  // Row 4: writes that GitHub must reject whoever asks.
  // (a) On the test repository, against a write-scoped control token. The merge names
  //     a commit that is not the head, the pull request exists already, the comment is
  //     empty and the other ids do not exist, which keeps the control harmless.
  const before = failures;
  for (const [name, method, path, body] of writes(C, controlPull, 999999, {
    head: fixture.json.head.ref,
    base: fixture.json.base.ref,
    title: "probe",
  })) {
    const a = await call(controlRead, method, path, body);
    const b = await call(controlWrite, method, path, body);
    const why = b.json?.errors ? ` ${JSON.stringify(b.json.errors)}` : "";
    row(
      `write ${name}, test repository`,
      a.status === 403 && a.json?.message === REFUSED && b.status !== 403 && b.status >= 400,
      `read-only ${a.status} "${a.json?.message}", control ${b.status} "${b.json?.message}"${why}`,
    );
  }
  // (b) With real ids: an already merged pull request, a real workflow and a branch
  //     that does not exist. Read-only token only.
  for (const [name, method, path, body] of writes(R, pr.number, run.workflow_id, {})) {
    const a = await call(read, method, path, body);
    row(
      `write ${name}, real ids`,
      a.status === 403 && a.json?.message === REFUSED,
      `${a.status} "${a.json?.message}", needs ${a.headers.get("x-accepted-github-permissions")}`,
    );
  }

  const issue = await call(`token ${roPrivate.token}`, "POST", `${V}/issues`, { title: "probe 12668" });
  row(
    "write create issue, valid request, private",
    issue.status === 403 && issue.json?.message === REFUSED,
    `${issue.status} "${issue.json?.message ?? `created #${issue.json?.number}`}"`,
  );

  const onPull = (id: string) => ({ pullRequestId: id, expectedHeadOid: ZERO_SHA });
  type Mutation = [name: string, type: string, input: unknown, controlInput: unknown];
  const mutations: Mutation[] = [
    ["mergePullRequest", "MergePullRequestInput", onPull(pr.node_id), onPull(fixture.json.node_id)],
    [
      "enablePullRequestAutoMerge",
      "EnablePullRequestAutoMergeInput",
      onPull(pr.node_id),
      onPull(fixture.json.node_id),
    ],
    [
      "createPullRequest",
      "CreatePullRequestInput",
      { repositoryId: info.json.node_id, baseRefName: info.json.default_branch, headRefName: NO_BRANCH, title: "probe" },
      {
        repositoryId: controlInfo.json.node_id,
        baseRefName: fixture.json.base.ref,
        headRefName: fixture.json.head.ref,
        title: "probe",
      },
    ],
    // On the private repository: see the note on issue creation at the top.
    ["createIssue", "CreateIssueInput", { repositoryId: privateInfo.json.node_id, title: "probe 12668" }, null],
  ];
  for (const [name, type, input, controlInput] of mutations) {
    const query = `mutation($input: ${type}!) { ${name}(input: $input) { clientMutationId } }`;
    const send = async (auth: string, value: unknown) => {
      const res = await call(auth, "POST", "/graphql", { query, variables: { input: value } });
      const errors: any[] = res.json?.errors ?? [];
      return {
        types: errors.map((e) => e.type),
        text: errors.map((e) => `${e.type ?? "NO_TYPE"} "${e.message}"`).join("; ") || "NO ERROR",
      };
    };
    const a = await send(name === "createIssue" ? `token ${roPrivate.token}` : read, input);
    // Where there is a control, the read-only token gets the control's own request too.
    const same = controlInput ? await send(controlRead, controlInput) : a;
    const b = controlInput ? await send(controlWrite, controlInput) : null;
    row(
      `graphql ${name}`,
      a.types.includes("FORBIDDEN") &&
        same.types.includes("FORBIDDEN") &&
        (!b || (b.types.length > 0 && !b.types.includes("FORBIDDEN"))),
      `read-only ${a.text}, control ${b ? b.text : "none (it would change something)"}`,
    );
  }

  const after = await call(controlRead, "GET", `${C}/pulls/${controlPull}`);
  row(
    "fixture pull request is untouched",
    after.json?.state === "open" && after.json?.merged === false && after.json?.comments === fixture.json.comments,
    `state=${after.json?.state} merged=${after.json?.merged} comments=${after.json?.comments}`,
  );

  // Row 5: another private repository of the same installation.
  const other = await call(read, "GET", V);
  row("read another private repository", other.status === 404, String(other.status));

  // Row 6: git, and the texts the shell sees. The gh commands carry plausible
  // values, so they run only when every write above was refused.
  const refusedAll = failures === before;
  const dir = mkdtempSync(join(tmpdir(), "probe-12668-"));
  try {
    const askpass = join(dir, "askpass");
    writeFileSync(
      askpass,
      '#!/bin/sh\ncase "$1" in Username*) echo x-access-token;; *) echo "$GH_TOKEN";; esac\n',
      { mode: 0o700 },
    );
    const env = { GH_TOKEN: ro.token, GIT_ASKPASS: askpass, GIT_CONFIG_NOSYSTEM: "1" };
    const privateEnv = { ...env, GH_TOKEN: roPrivate.token };
    const privateUrl = `https://github.com/${owner}/${privateRepo}.git`;
    const ls = shell("git", ["ls-remote", privateUrl, "HEAD"], privateEnv, dir);
    row("git ls-remote, private", /^[0-9a-f]{40}\s+HEAD$/.test(ls), ls.replace(/[0-9a-f]{40}/, "<sha>"));
    const clone = shell("git", ["clone", "-q", "--depth", "1", privateUrl, "c"], privateEnv, dir);
    row("git clone, private", clone === "", clone || "exit 0");
    if (!refusedAll) return;

    const text = (label: string, cmd: string, args: string[], e: Record<string, string> = env) =>
      console.log(`TEXT ${label}\n${shell(cmd, args, e, join(dir, "c")).replace(/^/gm, "  | ")}`);
    const n = String(pr.number);
    text("git push --dry-run, private", "git", ["push", "--dry-run", "origin", `HEAD:${"refs/heads/probe-12668"}`], privateEnv);
    text("git push --dry-run, public", "git", [
      "push", "--dry-run", `https://github.com/${target}.git`, "HEAD:refs/heads/probe-12668",
    ]);
    text("gh api PUT merge", "gh", ["api", "-X", "PUT", `repos/${target}/pulls/${n}/merge`, "-f", `sha=${ZERO_SHA}`]);
    text("gh pr create", "gh", [
      "pr", "create", "-R", target, "--head", NO_BRANCH, "--base", info.json.default_branch, "--title", "probe", "--body", "probe",
    ]);
    text("gh issue create, private", "gh", ["issue", "create", "-R", `${owner}/${privateRepo}`, "--title", "probe", "--body", "probe"], privateEnv);
    text("gh pr comment", "gh", ["pr", "comment", n, "-R", target, "--body", "probe"]);
    text("gh workflow run", "gh", ["workflow", "run", String(run.workflow_id), "-R", target, "--ref", NO_BRANCH]);
    text("gh pr view", "gh", ["pr", "view", n, "-R", target, "--json", "number,state"]);
    text("gh pr checks", "gh", ["pr", "checks", n, "-R", target, "--json", "state", "--jq", "length"]);
    text("gh pr diff", "gh", ["pr", "diff", n, "-R", target, "--name-only"]);
    text("gh auth status", "gh", ["auth", "status"]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

main()
  .catch((err) => {
    failures += 1;
    console.error(`probe failed: ${err instanceof Error ? err.message : String(err)}`);
  })
  .finally(async () => {
    const done = await Promise.all(
      minted.map((token) => call(`token ${token}`, "DELETE", "/installation/token").catch(() => null)),
    );
    const revoked = done.filter((r) => r?.status === 204).length;
    console.log(`tokens minted ${minted.length}, revoked ${revoked}; gaps ${failures}`);
    process.exitCode = failures === 0 && revoked === minted.length ? 0 : 1;
  });
