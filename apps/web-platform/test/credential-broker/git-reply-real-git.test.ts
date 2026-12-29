// #11637 PR-3b1, CTO R1: real git against the core's replies. A local smart-HTTP server answers git's GET legs with a real
// ref advertisement and hands each POST to the REAL `createInterceptor` (as an adapter would), then sends git the verdict's
// reply. Asserts what git prints, and that the test-side decoder the conformance rows use (`git-client-decode.ts`) reads the
// same bytes the same way. Local only: 127.0.0.1, temporary repositories, no network, no user git config. The agentnative
// seat measured the same shapes with git 2.56.1 (review of #13848, E1); PR-3b2 repeats this through iron-proxy.
import { execFile, execFileSync } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import http from "node:http";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";
import { afterAll, beforeAll, describe, expect, it } from "vitest";

import { classifyRequest } from "@/server/credential-broker/classify";
import { GITHUB_HOST } from "@/server/credential-broker/egress-policy";
import { createInterceptor, type BrokerReply, type InterceptDeps } from "@/server/credential-broker/intercept";
import { vendAgentText } from "@/server/credential-broker/vend-agent-text";
import type { VendCreateOutcome } from "@/server/credential-broker/vend-create";

import { gitFixtureEnv } from "../helpers/git-fixture-env";
import { gitShows, isGitResultType } from "./git-client-decode";

const run = promisify(execFile);
const ROOT = mkdtempSync(join(tmpdir(), "soleur-git-reply-"));
const BARE = join(ROOT, "widgets.git");
const WORK = join(ROOT, "work");
// gitFixtureEnv: the git-location sweep, a discovery ceiling, config hardening and a pinned identity (plugins/soleur/AGENTS.md).
const ENV = {
  ...gitFixtureEnv(ROOT),
  HOME: ROOT,
  LANG: "C",
  LC_ALL: "C",
};
const git = (args: string[], cwd = ROOT): string => execFileSync("git", args, { cwd, env: ENV, encoding: "utf8", input: "" }).trim();

type Flag = { on: true } | { on: false; subreason: "off" };
let flag: Flag = { on: true };
let lastReply: BrokerReply | null = null;
/** Every upload-pack POST real git sent, as the broker would read it (escalated review of #13848, verification P3-2). */
const uploadPackPosts: Array<{ url: string; headers: Array<readonly [string, string]>; body: Uint8Array }> = [];
let server: http.Server;
let base = "";

const pkt = (s: string): Buffer => Buffer.concat([Buffer.from((Buffer.byteLength(s) + 4).toString(16).padStart(4, "0")), Buffer.from(s)]);

function deps(): InterceptDeps {
  let n = 0;
  return {
    readFlag: async () => flag,
    readWebAccess: async () => true,
    listLive: async () => [],
    consume: async () => ({ consumed: false, reason: "not_found" }),
    audit: { vended: () => undefined, refused: () => undefined },
    randomId: () => `bbbbbbbb-0000-4000-8000-${String(++n).padStart(12, "0")}`,
    actionHashKey: () => Buffer.alloc(32, 7),
    createVend: async (): Promise<VendCreateOutcome> => ({
      ok: true,
      approvalId: "aaaaaaaa-0000-4000-8000-000000000001",
      created: true,
      notify: true,
      expiresAt: "2026-12-10T11:00:00Z",
      requestCount: 1,
      afterUsedApproval: false,
      status: "pending",
    }),
  };
}

const SESSION = {
  binding: {
    sessionId: "44444444-4444-4444-8444-444444444444",
    workspaceId: "11111111-1111-4111-8111-111111111111",
    conversationId: "22222222-2222-4222-8222-222222222222",
    requesterUserId: "33333333-3333-4333-8333-333333333333",
  },
  repositories: ["acme/widgets"],
  repositoryIds: [4242],
  defaultBranch: "trunk",
};

beforeAll(async () => {
  git(["init", "-q", "--bare", BARE]);
  git(["init", "-q", WORK]);
  const tree = git(["hash-object", "-t", "tree", "-w", "--stdin"], WORK);
  const c1 = git(["commit-tree", tree, "-m", "one"], WORK);
  const c2 = git(["commit-tree", tree, "-p", c1, "-m", "two"], WORK);
  git(["update-ref", "refs/heads/main", c2], WORK);
  git(["symbolic-ref", "HEAD", "refs/heads/main"], WORK);
  git(["push", "-q", BARE, `${c1}:refs/heads/main`], WORK);

  server = http.createServer((req, res) => {
    const chunks: Buffer[] = [];
    req.on("data", (c: Buffer) => chunks.push(c));
    req.on("end", () => {
      const url = req.url ?? "";
      if (req.method === "GET") {
        // The GET leg passed (as push discovery or a read would): a real advertisement of the bare repository.
        const service = url.includes("service=git-receive-pack") ? "git-receive-pack" : "git-upload-pack";
        const adv = execFileSync("git", [service.slice(4), "--stateless-rpc", "--advertise-refs", BARE], { env: ENV });
        res.writeHead(200, { "Content-Type": `application/x-${service}-advertisement` });
        res.end(Buffer.concat([pkt(`# service=${service}\n`), Buffer.from("0000"), adv]));
        return;
      }
      const headers: Array<readonly [string, string]> = [];
      for (let i = 0; i < req.rawHeaders.length; i += 2) {
        const name = req.rawHeaders[i];
        headers.push([name, name.toLowerCase() === "host" ? "github.com" : req.rawHeaders[i + 1]]);
      }
      const body = new Uint8Array(Buffer.concat(chunks));
      if (url.endsWith("/git-upload-pack")) uploadPackPosts.push({ url, headers, body });
      createInterceptor(deps(), SESSION, { connect: false, sni: false, duplicateHeaders: false })
        .decide({ method: "POST", host: "github.com", connectTarget: null, sni: null, requestTarget: url, headers, body: async () => ({ bytes: body, complete: true }) })
        .then((v) => {
          if (v.outcome !== "deny" && v.outcome !== "pending") {
            res.writeHead(500);
            res.end();
            return;
          }
          lastReply = v.reply;
          const bytes = typeof v.reply.body === "string" ? Buffer.from(v.reply.body) : Buffer.from(v.reply.body);
          res.writeHead(v.reply.status, { "Content-Type": v.reply.contentType, "Content-Length": bytes.length });
          res.end(bytes);
        });
    });
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}/acme/widgets.git`;
}, 30_000);

afterAll(async () => {
  await new Promise<void>((resolve) => server.close(() => resolve()));
  rmSync(ROOT, { recursive: true, force: true });
});

/** git's stderr: the lines the agent reads about the refusal, trimmed. */
async function gitOutput(args: string[], cwd: string): Promise<string[]> {
  let stderr = "";
  try {
    ({ stderr } = await run("git", args, { cwd, env: ENV, timeout: 20_000 }));
  } catch (e) {
    stderr = (e as { stderr?: string }).stderr ?? "";
  }
  return stderr
    .split("\n")
    .map((l) => l.trim())
    .filter((l) => /^(remote: |! \[remote rejected\]|fatal: )/.test(l));
}

/** The decoder's reading of the last reply, with the ref spelled as git spells a `HEAD:refs/heads/feature` push. */
function decodedLast(): string[] {
  const r = lastReply;
  if (r === null || !isGitResultType(r.contentType) || typeof r.body === "string") throw new Error(`not a git reply: ${JSON.stringify(r)}`);
  return gitShows(r.contentType, r.body).map((l) => l.replace("! [remote rejected] refs/heads/feature (", "! [remote rejected] HEAD -> feature ("));
}

describe("real git reads the core's git-protocol replies (CTO R1)", () => {
  it("a push that needs an approval: the pending text as `remote:` and the ref rejected with a short reason", async () => {
    flag = { on: true };
    lastReply = null;
    const shown = await gitOutput(["push", base, "HEAD:refs/heads/feature"], WORK);
    const text = vendAgentText("no-approval", { kind: "git-push" });
    expect(shown).toEqual([`remote: ${text}`, "! [remote rejected] HEAD -> feature (waiting for the workspace Owner's approval)"]);
    expect(lastReply).toMatchObject({ status: 200, contentType: "application/x-git-receive-pack-result" });
    expect(decodedLast()).toEqual(shown);
  }, 30_000);

  it("a push refused before its body is parsed (the flag is off): the text on side-band 3", async () => {
    flag = { on: false, subreason: "off" };
    lastReply = null;
    const shown = await gitOutput(["push", base, "HEAD:refs/heads/feature"], WORK);
    const text = vendAgentText("flag-off", { kind: "git-push", subreason: "off" });
    expect(shown[0]).toBe(`remote: ${text}`);
    expect(shown).toContain("fatal: the remote end hung up unexpectedly");
    expect(shown.slice(0, decodedLast().length)).toEqual(decodedLast());
  }, 30_000);

  it("a fetch refused on the upload-pack POST: `fatal: remote error: <text>`", async () => {
    flag = { on: false, subreason: "off" };
    lastReply = null;
    const shown = await gitOutput(["clone", "-q", base, join(ROOT, `clone-${Date.now()}`)], ROOT);
    const text = vendAgentText("flag-off", { kind: "rest", subreason: "off" });
    expect(shown[0]).toBe(`fatal: remote error: ${text}`);
    expect(lastReply).toMatchObject({ status: 200, contentType: "application/x-git-upload-pack-result" });
    expect(shown.slice(0, decodedLast().length)).toEqual(decodedLast());
    // The flag is off, so the gate refused before classification. The upload-pack POST real git sent must still classify as a
    // read: its own Content-Type is exactly the one the upload-pack route requires.
    expect(uploadPackPosts.length).toBeGreaterThan(0);
    for (const p of uploadPackPosts) {
      const ct = p.headers.filter(([n]) => n.toLowerCase() === "content-type").map(([, v]) => v);
      expect(ct).toEqual(["application/x-git-upload-pack-request"]);
      expect(classifyRequest({ method: "POST", host: GITHUB_HOST, requestTarget: p.url, headers: p.headers, body: p.body }, ["acme/widgets"], [4242], "trunk")).toMatchObject({
        outcome: "inject",
        class: "read",
      });
    }
  }, 30_000);
});
