// Token-free runner for the LOCAL git verbs of the workspace self-heal (#12600, CTO ruling D6d).
//
// `selfHealNonFastForward` (server/workspace-sync.ts) used to run every verb, local ones included, through the legacy
// `gitWithInstallationAuth` arm: each call minted an installation token and handed it, in the child's environment, to a
// git process that reads the agent-writable workspace `.git/config` and `.git/info/attributes`. A planted
// `filter.<x>.clean` ran during `status` and a planted `smudge` during `reset --hard`, both with the token in their
// environment (measured by the security and structural review seats). The local verbs need no token at all.
//
// This runner is the shared host-git invocation with `GIT_ALLOW_PROTOCOL=none` and no auth variable, the pattern of
// `provisionWorkspace` (server/workspace.ts) and `assertNoUrlRewrite` (server/git-data-url-guard.ts). It does NOT stop a
// planted filter from running (host-git's header lists `filter.*` as not closed); it stops the filter from receiving a
// token. `runConnectedRepoGit` is not used: its `FORBIDDEN_GIT_FLAGS` refuses `--hard`, which the reset needs.
//
// The ONE local-git runner for agent-authored workspaces (#12600, CTO ruling D21): server/ensure-workspace-repo.ts's
// session-start overlay uses it too (its twin is merged here). A timed-out git is killed with SIGKILL, so a planted
// filter that traps SIGTERM cannot outlive the bound. The one exception is the fast-forward of store-catch-up.ts, which asks
// for SIGTERM first (`killAfterTermMs`) and refuses a copy with a filter.
//
// A leaf: `node:child_process`, `node:util` and host-git only.
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { ALLOW_PROTOCOL_NONE, hostGitInvocation } from "./host-git";

const execFileAsync = promisify(execFile);

export type WorkspaceLocalGitRunner = (
  args: string[],
  opts: {
    cwd: string;
    timeout: number;
    signal?: AbortSignal;
    /**
     * Only for a command that writes the user's files (#15006, C7): SIGTERM at the timeout, so git can remove its lock files, and
     * SIGKILL this many milliseconds later. Without it: SIGKILL at the timeout.
     */
    killAfterTermMs?: number;
  },
) => Promise<Buffer>;

/**
 * Run one local-only git verb in the workspace, token-free. Rejects with the `execFile` error on a non-zero exit (its
 * numeric `code` is git's exit status), or with a `HostGitRefusedError` when the workspace `.git` shape is refused. An answer that
 * the timeout cut off rejects like any other timeout; with `killAfterTermMs` it resolves, so that caller checks the result itself.
 */
export const runWorkspaceLocalGit: WorkspaceLocalGitRunner = async (args, { cwd, timeout, signal, killAfterTermMs }) => {
  const h = hostGitInvocation(args, { cwd, allowProtocol: ALLOW_PROTOCOL_NONE });
  const run = execFileAsync("git", h.args, {
    cwd,
    env: h.env,
    timeout,
    signal,
    killSignal: killAfterTermMs === undefined ? "SIGKILL" : "SIGTERM",
    encoding: "buffer",
    maxBuffer: 10 * 1024 * 1024,
  });
  if (killAfterTermMs === undefined) {
    const { stdout } = await run;
    // When the timeout finds a git that has just ended, Node drops its unread output and still reports exit 0. A caller would
    // read that as an answer: no branch, no deleted files. Exit 1 (a "no") needs no output, and it rejects already.
    if (run.child?.stdout?.readableEnded === false) {
      throw Object.assign(new Error("git did not answer in time"), { killed: true, signal: "SIGKILL" });
    }
    return stdout;
  }
  const kill = setTimeout(() => run.child.kill("SIGKILL"), timeout + killAfterTermMs);
  try {
    return (await run).stdout;
  } finally {
    clearTimeout(kill);
  }
};
