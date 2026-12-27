// Positive control for classifyGitDataUnavailable (#13891, CTO V6; learning 2026-08-04 "my probe passed against the
// outage it was built to detect"): the classifier is fed the errors REAL tools throw, not hand-typed strings.
//
//  1. The REAL transport wrapper (infra/git-data-transport-wrapper.sh) refusing a real `git fetch` made through the
//     production `gitWithPrivateKeyAuth`: a fake `ssh` first on PATH runs the real script as the forced command, with
//     its mount root pointed at a plain directory (not mounted) or at `/` (mounted, wrong device).
//  2. The REAL provision script refusing the production `sshWithPrivateKeyAuth` dial, the same way.
//  3. A REAL ssh connect failure: `/usr/bin/ssh` (and real git over it) to a 127.0.0.1 port that was bound then
//     released, `-F /dev/null -o BatchMode=yes -o ConnectTimeout=2` (never a fixed port, never the user's config). A
//     fresh port is released right before EACH dial, and the dial is retried on a new port when another process took
//     the released one in between (the bind/close/dial TOCTOU under a loaded host), never asserted on a lost race.
//
// Hermetic: git runs with GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 in an mkdtemp dir removed in afterAll.

import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";
import { execFile, execFileSync } from "node:child_process";
import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { makeEd25519Pin } from "./helpers/ssh-host-key-fixture";
import { gitFixtureEnv } from "../../../plugins/soleur/test/lib/git-fixture-env";
import { gitWithPrivateKeyAuth, sshWithPrivateKeyAuth } from "@/server/git-auth";
import { classifyGitDataUnavailable } from "@/server/git-data-availability";

const WRAPPER = resolve(__dirname, "..", "infra", "git-data-transport-wrapper.sh");
const PROVISION = resolve(__dirname, "..", "infra", "git-data-provision.sh");
const WS_ID = "11111111-1111-4111-8111-111111111111";

let root = "";
let savedPath: string | undefined;

/** A fake `ssh` that runs `script` as the forced command with SSH_ORIGINAL_COMMAND = its last argument. */
function installFakeSsh(script: string, mountRoot: string): void {
  const bin = join(root, `bin-${Math.random().toString(36).slice(2)}`);
  mkdirSync(bin);
  writeFileSync(
    join(bin, "ssh"),
    [
      "#!/usr/bin/env bash",
      'for a in "$@"; do [ "$a" = "-G" ] && exit 0; last="$a"; done',
      `export SSH_ORIGINAL_COMMAND="$last" GIT_DATA_MOUNT_ROOT='${mountRoot}' GIT_DATA_REPO_ROOT='${mountRoot}/repositories'`,
      `exec bash '${script}'`,
      "",
    ].join("\n"),
  );
  chmodSync(join(bin, "ssh"), 0o755);
  process.env.PATH = `${bin}:${savedPath ?? ""}`;
}

beforeAll(() => {
  root = mkdtempSync(join(tmpdir(), "availability-real-"));
  savedPath = process.env.PATH;
});
afterAll(() => {
  process.env.PATH = savedPath;
  vi.unstubAllEnvs();
  rmSync(root, { recursive: true, force: true });
});

async function thrownBy(p: Promise<unknown>): Promise<unknown> {
  try {
    await p;
  } catch (err) {
    return err;
  }
  throw new Error("expected a refusal");
}

async function realFetch(): Promise<unknown> {
  const cwd = mkdtempSync(join(root, "clone-"));
  execFileSync("git", ["init", "-q", "-b", "main"], { cwd, env: gitFixtureEnv(cwd) });
  return thrownBy(
    gitWithPrivateKeyAuth(
      ["fetch", "--no-tags", `ssh://git@git-data/mnt/git-data/repositories/${WS_ID}.git`, "+refs/heads/*:refs/x/*"],
      "synthesized-test-key-material",
      makeEd25519Pin(),
      { cwd, timeout: 30_000 },
    ),
  );
}

describe("the real transport wrapper's refusals, through the production git transport", () => {
  it("not mounted → store_offline (via git, exit 128)", async () => {
    installFakeSsh(WRAPPER, mkdtempSync(join(root, "unmounted-")));
    const err = (await realFetch()) as { code?: unknown; stderr?: unknown };
    expect(err.code).toBe(128);
    expect(String(err.stderr)).toContain("remote: git-data transport: git-data store is not mounted at");
    expect(classifyGitDataUnavailable(err, "git")).toBe("store_offline");
    // the same real error, read as the wrong transport, is not classified
    expect(classifyGitDataUnavailable(err, "ssh")).toBeNull();
  });

  it("mounted on the wrong device → store_offline (`/` is a mountpoint served by anything but /dev/mapper/git-data)", async () => {
    installFakeSsh(WRAPPER, "/");
    const err = (await realFetch()) as { stderr?: unknown };
    expect(String(err.stderr)).toMatch(/remote: git-data transport: store at \/ is not served by /);
    expect(classifyGitDataUnavailable(err, "git")).toBe("store_offline");
  });
});

describe("the real provision script's refusal, through the production ssh dial", () => {
  it("not mounted → store_offline (via ssh, exit 1)", async () => {
    installFakeSsh(PROVISION, mkdtempSync(join(root, "unmounted-p-")));
    const err = (await thrownBy(
      sshWithPrivateKeyAuth("git-data", WS_ID, "synthesized-test-key-material", makeEd25519Pin(), { timeout: 30_000 }),
    )) as { code?: unknown; stderr?: unknown };
    expect(err.code).toBe(1);
    expect(String(err.stderr)).toContain("remote: git-data provision: git-data store is not mounted at");
    expect(classifyGitDataUnavailable(err, "ssh")).toBe("store_offline");
    expect(classifyGitDataUnavailable(err, "git")).toBeNull();
  });
});

/** A 127.0.0.1 port that was bound and released just now: nothing listens on it unless another process took it. */
async function releasedPort(): Promise<number> {
  const srv = createServer();
  await new Promise<void>((r) => srv.listen(0, "127.0.0.1", () => r()));
  const port = (srv.address() as { port: number }).port;
  await new Promise<void>((r) => srv.close(() => r()));
  return port;
}

type DialErr = { code?: unknown; stderr?: unknown };
const REFUSED_RE = /^ssh: connect to host 127\.0\.0\.1 port \d+: Connection refused/m;

/** Dial a freshly released port; on a lost race (the port got a listener first) retry on a new port, at most 5 times. */
async function dialRefused(dial: (port: number) => Promise<DialErr>): Promise<DialErr> {
  let last: DialErr = {};
  for (let attempt = 0; attempt < 5; attempt += 1) {
    last = await dial(await releasedPort());
    if (REFUSED_RE.test(String(last.stderr))) return last;
  }
  return last;
}

describe("a real ssh connect failure (a released port)", () => {
  beforeAll(() => {
    process.env.PATH = savedPath;
    vi.stubEnv("GIT_DATA_SSH_HOST", "127.0.0.1");
  });
  const SSH = ["-F", "/dev/null", "-o", "BatchMode=yes", "-o", "ConnectTimeout=2"];

  it("plain ssh: exit 255 → host_unreachable (via ssh)", async () => {
    const err = await dialRefused(
      (port) =>
        new Promise<DialErr>((res) => {
          execFile("/usr/bin/ssh", [...SSH, "-p", String(port), "git@127.0.0.1", WS_ID], { env: gitFixtureEnv(root) }, (e, _o, stderr) =>
            res(Object.assign(e ?? {}, { stderr })),
          );
        }),
    );
    expect(err.code).toBe(255);
    expect(String(err.stderr)).toMatch(REFUSED_RE);
    expect(classifyGitDataUnavailable(err, "ssh")).toBe("host_unreachable");
  });

  it("git over ssh: exit 128 → host_unreachable (via git)", async () => {
    const cwd = mkdtempSync(join(root, "unreach-"));
    const err = await dialRefused(
      (port) =>
        new Promise<DialErr>((res) => {
          execFile(
            "git",
            ["-c", `core.sshCommand=/usr/bin/ssh ${SSH.join(" ")}`, "ls-remote", `ssh://git@127.0.0.1:${port}/x.git`],
            { cwd, env: gitFixtureEnv(cwd) },
            (e, _o, stderr) => res(Object.assign(e ?? {}, { stderr })),
          );
        }),
    );
    expect(err.code).toBe(128);
    expect(String(err.stderr)).toMatch(REFUSED_RE);
    expect(classifyGitDataUnavailable(err, "git")).toBe("host_unreachable");
    // the same line for ANOTHER configured git-data host is not this store's outage
    vi.stubEnv("GIT_DATA_SSH_HOST", "10.0.1.20");
    expect(classifyGitDataUnavailable(err, "git")).toBeNull();
    vi.stubEnv("GIT_DATA_SSH_HOST", "127.0.0.1");
  });
});
