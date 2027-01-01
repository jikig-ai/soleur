// #13891 (keyward B-3, CTO V7/V8/U4) — server delivery of the workspace storage state frame and the agent directive.
//
// Behaviour runs against REAL marker files in an mkdtemp WORKTREE_ROOT (the resolver is not mocked); the call-site
// rows are source censuses over the two dispatch runners and ws-handler, in the style of the
// BASH_UNAVAILABLE_PROMPT_DIRECTIVE placement test (a runner too heavy to boot here; a source scan sees the order).

import { readRecoveredKbSyncTips } from "@/server/kb-sync-held";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, relative, resolve } from "node:path";
import type { WSMessage } from "@/lib/types";
import { WORKSPACE_STORAGE_NOTICE_COPY } from "@/components/chat/chat-copy";
import { RESCUE_BRANCH_PREFIX } from "@/server/git-data-rescue";
import { writeGitDataMarker, clearGitDataMarker } from "@/server/git-data-markers";
import { __resetCatchUpStateForTests, copyIdOf, memberState, type CatchUpResult } from "@/server/store-catch-up-state";
import { BUFFERED_FRAME_TYPES, isBufferedFrame } from "@/server/stream-replay-buffer";
import {
  resolveWorkspaceStorageNoticeVariant,
  sendWorkspaceStorageNotice,
  replicateWithWorkspaceStorageNotice,
  WORKSPACE_LOCAL_CHANGE_DIRECTIVE,
  WORKSPACE_RESCUE_BRANCH_DIRECTIVE,
  WORKSPACE_SET_ASIDE_BRIDGE,
  WORKSPACE_STORAGE_PROMPT_DIRECTIVES,
  workspaceStoragePromptDirective,
} from "@/server/workspace-storage-notice";

const USER = "754ee124-706a-4f21-a4f4-e828257b0380";
const OTHER_USER = "0d3c1f2e-1111-4a2b-8c3d-444455556666";
const WS = "6f1e2d3c-aaaa-4bbb-8ccc-ddddeeeeffff";
const CONV = "c0ffee00-0000-4000-8000-000000000001";

let sandbox: string;

beforeEach(() => {
  sandbox = mkdtempSync(join(tmpdir(), "ws-storage-notice-"));
  vi.stubEnv("WORKTREE_ROOT", join(sandbox, "wt"));
  vi.stubEnv("GIT_DATA_STORE_ENABLED", "true");
});

afterEach(() => {
  vi.unstubAllEnvs();
  rmSync(sandbox, { recursive: true, force: true });
});

type Sent = Array<[string, WSMessage]>;
function recorder(open = true): { send: (u: string, m: WSMessage) => boolean; sent: Sent } {
  const sent: Sent = [];
  return { sent, send: (u, m) => (sent.push([u, m]), open) };
}

describe("resolveWorkspaceStorageNoticeVariant — the strongest marker (V7)", () => {
  it("stale_workspace wins over backup_failed; neither marker → null", () => {
    expect(resolveWorkspaceStorageNoticeVariant(WS, USER)).toBeNull();
    writeGitDataMarker("backup-pending", WS, USER);
    expect(resolveWorkspaceStorageNoticeVariant(WS, USER)).toBe("backup_failed");
    writeGitDataMarker("overlay-pending", WS, USER);
    expect(resolveWorkspaceStorageNoticeVariant(WS, USER)).toBe("stale_workspace");
  });
});

describe("sendWorkspaceStorageNotice — state snapshot on session start / reattach", () => {
  it("sends null when no marker exists (the explicit no-card state)", () => {
    const r = recorder();
    sendWorkspaceStorageNotice(r.send, { userId: USER, conversationId: CONV, workspaceId: WS });
    expect(r.sent).toEqual([[USER, { type: "workspace_storage_notice", variant: null, conversationId: CONV }]]);
  });

  it("sends backup_failed for a backup-pending marker", () => {
    writeGitDataMarker("backup-pending", WS, USER);
    const r = recorder();
    sendWorkspaceStorageNotice(r.send, { userId: USER, conversationId: CONV, workspaceId: WS });
    expect(r.sent[0]?.[1]).toEqual({ type: "workspace_storage_notice", variant: "backup_failed", conversationId: CONV });
  });

  it("stale_workspace wins over backup_failed (strongest marker)", () => {
    writeGitDataMarker("backup-pending", WS, USER);
    writeGitDataMarker("overlay-pending", WS, USER);
    const r = recorder();
    sendWorkspaceStorageNotice(r.send, { userId: USER, conversationId: CONV, workspaceId: WS });
    expect(r.sent[0]?.[1]).toMatchObject({ variant: "stale_workspace" });
  });

  it("is per user: a teammate's marker never shows on this user's card", () => {
    writeGitDataMarker("overlay-pending", WS, OTHER_USER);
    const r = recorder();
    sendWorkspaceStorageNotice(r.send, { userId: USER, conversationId: CONV, workspaceId: WS });
    expect(r.sent[0]?.[1]).toMatchObject({ variant: null });
  });

  it("flag off: sends nothing, even with a leftover marker", () => {
    writeGitDataMarker("overlay-pending", WS, USER);
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "false");
    const r = recorder();
    sendWorkspaceStorageNotice(r.send, { userId: USER, conversationId: CONV, workspaceId: WS });
    expect(r.sent).toEqual([]);
  });
});

describe("replicateWithWorkspaceStorageNotice — live session-end frame", () => {
  const ids = { userId: USER, conversationId: CONV, workspaceId: WS };

  it("a failed save that writes backup-pending sends backup_failed once and rethrows", async () => {
    const r = recorder();
    const boom = new Error("replication failed");
    await expect(
      replicateWithWorkspaceStorageNotice(r.send, ids, async () => {
        writeGitDataMarker("backup-pending", WS, USER);
        throw boom;
      }),
    ).rejects.toBe(boom);
    expect(r.sent).toEqual([[USER, { type: "workspace_storage_notice", variant: "backup_failed", conversationId: CONV }]]);
  });

  it("a closed socket is not retried or queued (live-only frame)", async () => {
    const r = recorder(false);
    await replicateWithWorkspaceStorageNotice(r.send, ids, async () => {
      writeGitDataMarker("backup-pending", WS, USER);
      return "ok";
    });
    expect(r.sent).toHaveLength(1);
  });

  it("a save that clears the last marker sends null", async () => {
    writeGitDataMarker("backup-pending", WS, USER);
    const r = recorder();
    const out = await replicateWithWorkspaceStorageNotice(r.send, ids, async () => {
      clearGitDataMarker("backup-pending", WS, USER);
      return { status: "ok" as const };
    });
    expect(out).toEqual({ status: "ok" });
    expect(r.sent).toEqual([[USER, { type: "workspace_storage_notice", variant: null, conversationId: CONV }]]);
  });

  it("an unchanged state sends nothing (stale_workspace stays the strongest after a failed save)", async () => {
    writeGitDataMarker("overlay-pending", WS, USER);
    const r = recorder();
    await expect(
      replicateWithWorkspaceStorageNotice(r.send, ids, async () => {
        writeGitDataMarker("backup-pending", WS, USER);
        throw new Error("x");
      }),
    ).rejects.toThrow("x");
    expect(r.sent).toEqual([]);
  });

  it("a rescue that keeps the overlay marker while clearing backup-pending moves the card to stale_workspace", async () => {
    writeGitDataMarker("overlay-pending", WS, USER);
    writeGitDataMarker("backup-pending", WS, USER);
    const r = recorder();
    await replicateWithWorkspaceStorageNotice(r.send, ids, async () => {
      clearGitDataMarker("backup-pending", WS, USER);
    });
    expect(r.sent).toEqual([]); // stale_workspace before and after: the card already says so
  });

  it("a throwing send never replaces the save's result or its error", async () => {
    const throwingSend = () => {
      throw new Error("socket gone");
    };
    const out = await replicateWithWorkspaceStorageNotice(throwingSend, ids, async () => {
      writeGitDataMarker("backup-pending", WS, USER);
      return "saved-result";
    });
    expect(out).toBe("saved-result");
    clearGitDataMarker("backup-pending", WS, USER);
    const boom = new Error("replication failed");
    await expect(
      replicateWithWorkspaceStorageNotice(throwingSend, ids, async () => {
        writeGitDataMarker("backup-pending", WS, USER);
        throw boom;
      }),
    ).rejects.toBe(boom);
  });

  it("flag off: runs the save and sends nothing", async () => {
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "false");
    const r = recorder();
    const out = await replicateWithWorkspaceStorageNotice(r.send, ids, async () => {
      writeGitDataMarker("backup-pending", WS, USER);
      return 7;
    });
    expect(out).toBe(7);
    expect(r.sent).toEqual([]);
  });
});

// The directive's OWN section, matched by its heading. A whole-prompt `toContain("temporarily unavailable on our
// side")` would pass with this directive emptied, because BASH_UNAVAILABLE_PROMPT_DIRECTIVE carries that phrase (SE6).
function section(prompt: string, heading = "## Project history notice"): string | null {
  const at = prompt.indexOf(`${heading}\n`);
  if (at < 0) return null;
  const rest = prompt.slice(at + heading.length + 1);
  const next = rest.search(/\n## /);
  return next < 0 ? rest : rest.slice(0, next);
}

describe("workspaceStoragePromptDirective — the agent is told (U4, V5)", () => {
  /** A workspace path with no repository: no rescue branch, so only the marker decides. */
  const noRepo = () => join(sandbox, "no-repo");
  function build(): string {
    const d = workspaceStoragePromptDirective(USER, WS, noRepo());
    return `## Command execution unavailable\nSay it is temporarily unavailable on our side.${d ? `\n\n${d}` : ""}`;
  }

  it("is absent with no marker", () => {
    expect(workspaceStoragePromptDirective(USER, WS, noRepo())).toBeNull();
    expect(section(build())).toBeNull();
  });

  it("stale_workspace: says files may be missing and never recreate without asking", () => {
    writeGitDataMarker("overlay-pending", WS, USER);
    const s = section(build());
    expect(s).not.toBeNull();
    expect(s).toMatch(/may be missing/);
    expect(s).toMatch(/do not recreate or restore them without asking/i);
    expect(s).toMatch(/Do not tell the user that their work is saved or backed up/);
  });

  // CTO D3: the rescue sentence is keyed on a local `soleur-store-tip-*` branch, not on the marker.
  function workspaceWithRescueBranch(): string {
    const ws = join(sandbox, "repo");
    mkdirSync(join(ws, ".git", "refs", "heads"), { recursive: true });
    writeFileSync(join(ws, ".git", "refs", "heads", `${RESCUE_BRANCH_PREFIX}0123456789ab`), `${"a".repeat(40)}\n`);
    return ws;
  }

  function workspaceWithoutRescueBranch(): string {
    const ws = join(sandbox, "plain");
    mkdirSync(join(ws, ".git", "refs", "heads"), { recursive: true });
    writeFileSync(join(ws, ".git", "refs", "heads", "main"), `${"b".repeat(40)}\n`);
    return ws;
  }

  it("a local rescue branch with NO marker: the section carries only the rescue sentence", () => {
    const d = workspaceStoragePromptDirective(USER, WS, workspaceWithRescueBranch());
    expect(d).toBe(`## Project history notice\n${WORKSPACE_RESCUE_BRANCH_DIRECTIVE}`);
    expect(d).toContain(`\`${RESCUE_BRANCH_PREFIX}*\``);
    expect(d).toMatch(/merge only after the user agrees, and then delete that local branch/);
  });

  // Agent-native (CTO F4): on a shallow clone the sentence orders the checks: merge-base first (deepen once, then
  // "cannot compare", never --allow-unrelated-histories, a read-only `git log -n 20` only if asked), then merge-tree to spot already-merged work (squash and
  // rebase merges included), then git log / git diff and merge only on the user's say-so. A deleted branch can come
  // back after a re-clone, and it uses the held-files line's own "set aside" wording for these branches.
  it("the rescue sentence: merge-base, deepen, cannot compare, merge-tree, then git log / git diff, in that order", () => {
    const d = WORKSPACE_RESCUE_BRANCH_DIRECTIVE;
    expect(d).toMatch(/This workspace is a shallow clone\./);
    // Not every such branch holds work that is missing here: "may hold", never an unconditional claim.
    expect(d).toMatch(/^Local branches named `[^`]+` may hold work a workspace move set aside; /);
    const order = [
      "(1) Run `git merge-base HEAD <branch>`. If it prints nothing, run `git fetch --deepen=200 --no-tags origin` and " +
        "try again.",
      "If there is still no merge base, tell the user you cannot compare that branch with the current one: do not " +
        "merge it, never use `--allow-unrelated-histories`, and do not say its work is missing or set aside.",
      "If the user asks to see that branch, you may show `git log -n 20 <branch>` (read-only); still do not merge it.",
      "(2) If `git merge-tree --write-tree HEAD <branch>` exits 0 and its first line equals `git rev-parse HEAD^{tree}`, " +
        "the branch's work is already on the current branch (squash and rebase merges included): tell the user so.",
      "(3) Otherwise show the user `git log HEAD..<branch>`",
      "`git diff HEAD...<branch>`",
      "merge only after the user agrees, and then delete that local branch.",
    ];
    let at = -1;
    for (const part of order) {
      const next = d.indexOf(part);
      expect(next, part).toBeGreaterThan(at);
      at = next;
    }
    // --allow-unrelated-histories appears exactly once, and only inside a "never" instruction.
    expect(d.split("--allow-unrelated-histories")).toHaveLength(2);
    const sentence = d.split(/(?<=\.) /).find((s) => s.includes("--allow-unrelated-histories"));
    expect(sentence).toMatch(/never use `--allow-unrelated-histories`/);
    expect(d).not.toMatch(/If that log is empty/);
    // The no-merge-base case is not "yet" (a deeper fetch is not promised to help), and the fetch never pulls tags.
    expect(d).not.toMatch(/\byet\b/);
    expect(d).not.toMatch(/--deepen=200 origin/);
    expect(d).toMatch(/can reappear after the workspace is cloned again/);
    expect(d).toMatch(/set aside/);
    for (const banned of [/intact/i, /retr(y|ied)/i, /automatically/i, /backed up/i]) expect(d).not.toMatch(banned);
  });

  it("a marker and a local rescue branch: the variant's text, then the rescue sentence; the bridge only for a stale copy", () => {
    const ws = workspaceWithRescueBranch();
    writeGitDataMarker("backup-pending", WS, USER);
    expect(workspaceStoragePromptDirective(USER, WS, ws)).toBe(
      `${WORKSPACE_STORAGE_PROMPT_DIRECTIVES.backup_failed} ${WORKSPACE_RESCUE_BRANCH_DIRECTIVE}`,
    );
    writeGitDataMarker("overlay-pending", WS, USER);
    expect(workspaceStoragePromptDirective(USER, WS, ws)).toBe(
      `${WORKSPACE_STORAGE_PROMPT_DIRECTIVES.stale_workspace} ${WORKSPACE_SET_ASIDE_BRIDGE} ${WORKSPACE_RESCUE_BRANCH_DIRECTIVE}`,
    );
  });

  // #15006 (CPO conditions 1 to 3): the start of the session remembers why the copy is behind.
  describe("the reason why the copy is behind picks the text", () => {
    beforeEach(__resetCatchUpStateForTests);
    const found = (ws: string, result: CatchUpResult) => {
      memberState(WS, USER).last = { result, endedAt: 0, copyId: copyIdOf(ws)! };
      return workspaceStoragePromptDirective(USER, WS, ws);
    };
    const others = WORKSPACE_STORAGE_PROMPT_DIRECTIVES.stale_workspace;

    it("a local change of the user's, on every prompt while the card shows", () => {
      writeGitDataMarker("overlay-pending", WS, USER);
      const ws = workspaceWithoutRescueBranch();
      for (let i = 0; i < 2; i++) expect(found(ws, { outcome: "copy_behind", cause: "local_change" })).toBe(WORKSPACE_LOCAL_CHANGE_DIRECTIVE);
      expect(workspaceStoragePromptDirective(OTHER_USER, WS, ws)).toBeNull();
    });

    it("with a rescue branch, the bridge stands between the two", () => {
      writeGitDataMarker("overlay-pending", WS, USER);
      expect(found(workspaceWithRescueBranch(), { outcome: "copy_behind", cause: "local_change" })).toBe(
        `${WORKSPACE_LOCAL_CHANGE_DIRECTIVE} ${WORKSPACE_SET_ASIDE_BRIDGE} ${WORKSPACE_RESCUE_BRANCH_DIRECTIVE}`,
      );
    });

    it.each<CatchUpResult>([
      { outcome: "copy_behind", cause: "filter_config" },
      { outcome: "copy_behind", cause: "undo_unknown" },
      { outcome: "copy_diverged" },
      { outcome: "copy_update_failed" },
      { outcome: "store_unavailable" },
      { outcome: "not_compared" },
    ])("$outcome $cause: the text for the other causes", (result) => {
      writeGitDataMarker("overlay-pending", WS, USER);
      expect(found(workspaceWithoutRescueBranch(), result)).toBe(others);
    });

    it("nothing remembered (a restart), or a new clone at the same path: the text for the other causes", () => {
      writeGitDataMarker("overlay-pending", WS, USER);
      const ws = workspaceWithoutRescueBranch();
      expect(workspaceStoragePromptDirective(USER, WS, ws)).toBe(others);
      found(ws, { outcome: "copy_behind", cause: "local_change" });
      memberState(WS, USER).last = { ...memberState(WS, USER).last!, copyId: "1.1" };
      expect(workspaceStoragePromptDirective(USER, WS, ws)).toBe(others);
    });

    it("without the card there is no text, and next to `backup_failed` none about a local change", () => {
      const ws = workspaceWithoutRescueBranch();
      expect(found(ws, { outcome: "copy_behind", cause: "local_change" })).toBeNull();
      writeGitDataMarker("backup-pending", WS, USER);
      expect(workspaceStoragePromptDirective(USER, WS, ws)).toBe(WORKSPACE_STORAGE_PROMPT_DIRECTIVES.backup_failed);
    });

    // Approved word for word (CTO Q8 for the other causes; CPO 2026-12-31 and 2027-01-01 for the other two). A change goes back to them.
    it("the three texts are the approved ones", () => {
      const { title, body } = WORKSPACE_STORAGE_NOTICE_COPY.stale_workspace;
      const intro =
        "## Project history notice\nThis session started without the user's latest saved project history. " +
        `The user sees this notice in this chat: "${title}. ${body}" `;
      const local =
      "When this copy was last checked, something in it was in the way of newer saved work: an unsaved change, a folder " +
      "with a `.git` of its own, or an unfinished git operation. The saved work was not loaded and nothing was changed. " +
      "If the user asks, say so and name what is in the way. `git diff --raw --no-renames --ignore-submodules=none HEAD " +
      "refs/remotes/git-data/<current branch>` lists the paths that the saved work changes or deletes. In the way are: a " +
      "file or a link at such a path, or in the place of a folder above it, that is changed, deleted or not in `HEAD`, also if git ignores it (a " +
      "changed permission counts: `git -c core.fileMode=true status` shows it); where a folder stands at a path with the " +
      "new mode `100644`, `100755` or `120000`, or where only the new mode is `160000`, everything in it that is not in " +
      "`HEAD`, at any depth, also a `.git` (not at `160000` if that folder itself is a working git repository: its `.git` " +
      "is a real folder, and `git -C <folder> --git-dir=.git status` succeeds); anything staged at, below " +
      "or above such a path that the saved work does not have in the same form, also if it is gone from the disk; and an " +
      "unfinished merge, rebase, " +
      "cherry-pick, revert or patch series. If that ref is missing, or you find nothing of this kind, say that you cannot " +
      "tell what is in the way now, and that a new chat checks again if the copy is then on a branch that has saved work. " +
      "In a shared workspace the change may be a teammate's: say so, and ask the user to check with them before anything " +
      "is discarded. If nobody recognises a change, say that an update of ours that was cut short or failed can also leave " +
      "such files. Only look: do not commit, stash, reset, move or delete the files, and do not continue or abort an " +
      "unfinished operation, unless the user says so. Committing them does not load the saved work. If the user wants a " +
      "file out of the way, first copy it into a new folder directly in the workspace folder, outside every listed path " +
      "(never in a temp folder, and never in `knowledge-base/`, also not if the file comes from there), and also its staged version " +
      "(`git show :<path>`), which can differ or be the only one. Then unstage it, and put it back as it is in `HEAD`, " +
      "permission included, or delete it if `HEAD` does not have it. Say before that this cannot be undone. A folder with a " +
      "`.git` of its own is not copied: move the whole folder, not its contents piece by piece, into a new folder directly " +
      "in the workspace folder, outside every listed path (never in a temp folder, and never in `knowledge-base/`, also not if " +
      "it comes from there), make an empty folder in its old place, and unstage it if it is staged. If a move or a change " +
      "fails with `Device or resource busy` or `Read-only file system`, your sandbox does not allow it, for example for a " +
      "repository directly in the workspace folder: leave it whole, delete nothing in it, and tell the user to write to " +
      "hello@soleur.ai and to name that path. Tell the user the path of every new folder, because the next chat does not " +
      "know it. Say also that no automatic save takes what is in it, and that an update of our server can delete it. So, once " +
      "the new chat has the saved work, they should have what they want to keep put back and committed there. A file that git " +
      "ignores is not to be committed: they keep that one on their own computer. " +
      "Once the user has dealt with what is in the way, tell them to start a new chat, which tries the load again. Do " +
      "not load or merge the saved work yourself. Files the user saved recently may be missing; do not recreate or " +
      "restore them without asking the user first. Do not tell the user that their work is saved or backed up. " +
      "Apart from the path of a new folder that you made, do not say where their changes are kept.";
      const other =
      "If you mention it, say only what the notice says. If the user asks whether an unsaved change is in the way, " +
      "say that this start did not find one, but that it may not have been able to look, and that they should wait for us. " +
      "If an earlier answer named a file that is in the way, do not take it back: it can still be in the way, and the user " +
      "can deal with it and then start a new chat. Do not guess from edited files in the workspace. " +
      "Files the user saved recently may be missing; do not recreate or restore them without asking the user " +
      "first. Do not tell the user that their work is saved or backed up, and do not say where their changes are " +
      "kept. Do not speculate about the cause or suggest fixes.";
      const bridge =
      "One exception to the instructions above. Newer work may have been set aside on the branches that the next " +
      "instructions name, and a new chat does not load it. Mention this once in this chat without being asked, and " +
      "offer to check. If the user asks about it, about missing work, about an unsaved change in the way, or about " +
      "what they can do, do not only tell them to wait for us: check those branches as the next instructions say. " +
      "If both sides changed the same file, show both versions and ask which to keep. That is the only merge you " +
      "may do, and only after the user agrees.";
      expect(WORKSPACE_LOCAL_CHANGE_DIRECTIVE).toBe(intro + local);
      expect(others).toBe(intro + other);
      expect(WORKSPACE_SET_ASIDE_BRIDGE).toBe(bridge);
    });
  });

  it("a PACKED rescue branch counts too (git gc packs loose refs)", () => {
    const ws = workspaceWithoutRescueBranch();
    writeFileSync(
      join(ws, ".git", "packed-refs"),
      `# pack-refs with: peeled fully-peeled sorted\n${"c".repeat(40)} refs/heads/${RESCUE_BRANCH_PREFIX}0123456789ab\n`,
    );
    expect(workspaceStoragePromptDirective(USER, WS, ws)).toBe(`## Project history notice\n${WORKSPACE_RESCUE_BRANCH_DIRECTIVE}`);
  });

  // A rescue branch takes a LONGER name (16, 20, ... hex) when its 12-hex name is held by another commit
  // (createFreshRescueBranch); the agent must still be told about it.
  it.each(["loose", "packed"] as const)("a %s rescue branch with a 16-hex name counts too", (form) => {
    const ws = workspaceWithoutRescueBranch();
    const name = `${RESCUE_BRANCH_PREFIX}0123456789abcdef`;
    if (form === "loose") writeFileSync(join(ws, ".git", "refs", "heads", name), `${"d".repeat(40)}\n`);
    else writeFileSync(join(ws, ".git", "packed-refs"), `${"d".repeat(40)} refs/heads/${name}\n`);
    expect(workspaceStoragePromptDirective(USER, WS, ws)).toBe(`## Project history notice\n${WORKSPACE_RESCUE_BRANCH_DIRECTIVE}`);
  });

  // Structural refusals (a reftable repository, a symlinked refs/heads) stop the loose-leaf fallback of
  // hasLocalStoreTipBranch too, so they give no rescue sentence. Its other refusals are NOT those of the held count's
  // walk: a loose rescue leaf still counts there (next row; kb-sync-held.ts).
  it("refs the held count refuses (a reftable repository, a symlinked refs/heads) give no rescue sentence", () => {
    const reftable = workspaceWithRescueBranch();
    mkdirSync(join(reftable, ".git", "reftable"));
    expect(workspaceStoragePromptDirective(USER, WS, reftable)).toBeNull();
    const linked = join(sandbox, "linked");
    mkdirSync(join(linked, ".git", "refs"), { recursive: true });
    symlinkSync(join(workspaceWithRescueBranch(), ".git", "refs", "heads"), join(linked, ".git", "refs", "heads"));
    expect(workspaceStoragePromptDirective(USER, WS, linked)).toBeNull();
  });

  // Fix round 2 (code-quality, agent-native): the walk refusing for a reason that is not structural must not hide a loose
  // rescue branch: a user branch named exactly `soleur` (refs/heads/soleur is then a file) and an unreadable packed-refs.
  it("a branch named `soleur` or an oversized packed-refs still gives the rescue sentence for a loose rescue branch", () => {
    const named = workspaceWithRescueBranch();
    // The `soleur` branch's own sha differs from the rescue tip's, so the reader below cannot pass by reading this file.
    writeFileSync(join(named, ".git", "refs", "heads", "soleur"), `${"c".repeat(40)}\n`);
    expect(workspaceStoragePromptDirective(USER, WS, named)).toBe(`## Project history notice\n${WORKSPACE_RESCUE_BRANCH_DIRECTIVE}`);
    // The walk itself reads a plain-file refs/heads/soleur as "no recovered branches", not a refusal: the other reader of
    // the walk still sees the rescue tip (the sentence above would pass through the loose-leaf fallback alone).
    expect(readRecoveredKbSyncTips(named)).toEqual(["a".repeat(40)]);
    rmSync(join(named, ".git", "refs", "heads", "soleur"));
    const packed = workspaceWithRescueBranch(); // the same fixture dir, now without the `soleur` file
    writeFileSync(join(packed, ".git", "packed-refs"), `${"b".repeat(40)} refs/heads/soleur-store-tip-zz\n`.repeat(40_000));
    expect(workspaceStoragePromptDirective(USER, WS, packed)).toBe(`## Project history notice\n${WORKSPACE_RESCUE_BRANCH_DIRECTIVE}`);
  });

  // Fix round 2 (code-quality P3): the walker's loose filter is the writer's 12..64-hex rule, not 12 hex only. A 16-hex
  // rescue branch reaches both readers of the one walk.
  it("a loose 16-hex rescue branch gives the rescue sentence and is a recovered tip", () => {
    const ws = join(sandbox, "repo16");
    mkdirSync(join(ws, ".git", "refs", "heads"), { recursive: true });
    writeFileSync(join(ws, ".git", "refs", "heads", `${RESCUE_BRANCH_PREFIX}0123456789abcdef`), `${"c".repeat(40)}\n`);
    expect(workspaceStoragePromptDirective(USER, WS, ws)).toBe(`## Project history notice\n${WORKSPACE_RESCUE_BRANCH_DIRECTIVE}`);
    expect(readRecoveredKbSyncTips(ws)).toEqual(["c".repeat(40)]);
  });

  it("no rescue branch: no rescue sentence, with or without a marker", () => {
    const ws = workspaceWithoutRescueBranch();
    expect(workspaceStoragePromptDirective(USER, WS, ws)).toBeNull();
    writeGitDataMarker("overlay-pending", WS, USER);
    expect(workspaceStoragePromptDirective(USER, WS, ws)).toBe(WORKSPACE_STORAGE_PROMPT_DIRECTIVES.stale_workspace);
    expect(workspaceStoragePromptDirective(USER, WS, join(sandbox, "missing"))).toBe(
      WORKSPACE_STORAGE_PROMPT_DIRECTIVES.stale_workspace,
    );
  });

  it("flag off: no rescue sentence even with a local rescue branch", () => {
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "false");
    expect(workspaceStoragePromptDirective(USER, WS, workspaceWithRescueBranch())).toBeNull();
  });

  it("backup_failed: forbids claiming the work is saved, without the rescue sentence", () => {
    writeGitDataMarker("backup-pending", WS, USER);
    const s = section(build());
    expect(s).toMatch(/Do not tell the user that their work is saved or backed up/);
    expect(s).not.toContain(RESCUE_BRANCH_PREFIX);
  });

  // B2: the agent is told what the card in the chat says, so it never contradicts it.
  it.each(["stale_workspace", "backup_failed"] as const)("%s: states the card's own title and body verbatim", (variant) => {
    const { title, body } = WORKSPACE_STORAGE_NOTICE_COPY[variant];
    const d = WORKSPACE_STORAGE_PROMPT_DIRECTIVES[variant];
    expect(d).toContain(title);
    expect(d).toContain(body);
  });

  it("backup_failed: describes the changes only as not saved on our side yet", () => {
    expect(WORKSPACE_STORAGE_PROMPT_DIRECTIVES.backup_failed).toContain("not saved on our side yet");
  });

  // B1 (approved copy note 3, never-say list): the changes sit on one machine and can be discarded, so no directive
  // reassures about where they are or promises a retry.
  it.each(["stale_workspace", "backup_failed"] as const)("%s: never says the files are intact or will be retried, and forbids saying where they are", (variant) => {
    const d = WORKSPACE_STORAGE_PROMPT_DIRECTIVES[variant];
    for (const banned of [/intact/i, /retr(y|ied)/i, /on disk/i, /automatically/i]) expect(d).not.toMatch(banned);
    expect(d).toMatch(/do not say where their changes are kept/);
  });

  it("returns exactly the fixed constant (no dynamic text)", () => {
    writeGitDataMarker("backup-pending", WS, USER);
    expect(workspaceStoragePromptDirective(USER, WS, noRepo())).toBe(WORKSPACE_STORAGE_PROMPT_DIRECTIVES.backup_failed);
  });

  it("flag off: no directive even with a leftover marker", () => {
    writeGitDataMarker("overlay-pending", WS, USER);
    vi.stubEnv("GIT_DATA_STORE_ENABLED", "false");
    expect(workspaceStoragePromptDirective(USER, WS, noRepo())).toBeNull();
  });
});

// ---------------------------------------------------------------------------
// Census: who sends the frame, in which order, and which runners append the directive.
// ---------------------------------------------------------------------------

const SERVER = resolve(__dirname, "../server");
const read = (rel: string): string => readFileSync(join(SERVER, rel), "utf8");

function serverFiles(dir = SERVER): string[] {
  const out: string[] = [];
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) out.push(...serverFiles(p));
    else if (/\.tsx?$/.test(name) && !/\.test\.tsx?$/.test(name)) out.push(relative(SERVER, p));
  }
  return out;
}

/** Strips `//` line comments and block comments so a commented-out call never counts. */
function code(src: string): string {
  return src.replace(/\/\*[\s\S]*?\*\//g, "").replace(/^\s*\/\/.*$/gm, "").replace(/([^:"'`])\/\/[^\n]*/g, "$1");
}

describe("census — delivery and directive call sites", () => {
  // The dispatch runners that build an agent prompt and run the repo lifecycle. Every other importer of
  // ensureWorkspaceRepoCloned is a repo-lifecycle helper with no chat socket or prompt of its own.
  const DISPATCH_ALLOWLIST = ["agent-runner.ts", "cc-dispatcher.ts"];
  // (Files that only NAME it in a comment are not importers: comments are stripped before matching.)
  const EXCLUDED_ENSURE_IMPORTERS = [
    "cc-reprovision.ts", // per-dispatch re-provision helper, called from cc-dispatcher (which sends the state)
    "ensure-workspace-repo.ts", // the definer (writes the overlay marker)
    "inngest/functions/workspace-reconcile-on-push.ts", // background reconcile: no chat socket, no prompt
    "repo-readiness-self-heal.ts", // readiness heal, called from the dispatch runners
  ];

  it("every ensureWorkspaceRepoCloned importer is either a dispatch runner or explicitly excluded", () => {
    const importers = serverFiles().filter((f) => /\bensureWorkspaceRepoCloned\b/.test(code(read(f))));
    expect(importers.sort()).toEqual([...DISPATCH_ALLOWLIST, ...EXCLUDED_ENSURE_IMPORTERS].sort());
  });

  it("the helper is imported by exactly the two dispatch runners plus ws-handler (session start / reattach)", () => {
    const users = serverFiles().filter(
      (f) => f !== "workspace-storage-notice.ts" && /from "\.\/workspace-storage-notice"|from "@\/server\/workspace-storage-notice"/.test(code(read(f))),
    );
    expect(users.sort()).toEqual([...DISPATCH_ALLOWLIST, "ws-handler.ts"].sort());
  });

  it.each(DISPATCH_ALLOWLIST)("%s sends the state AFTER its ensureWorkspaceRepoCloned call (the fresh-graft marker)", (f) => {
    const src = code(read(f));
    const ensure = src.search(/await ensureWorkspaceRepoCloned\(/);
    const send = src.search(/sendWorkspaceStorageNotice\(/);
    expect(ensure).toBeGreaterThan(-1);
    expect(send).toBeGreaterThan(ensure);
  });

  // #15006: what the step finds decides the card and the agent text, and a copy that the clone step makes is already current.
  it.each(DISPATCH_ALLOWLIST)("%s brings an existing copy up to date once, before the clone step, the card and the agent text", (f) => {
    const src = code(read(f));
    expect(src.match(/bringCopyUpToSavedWork\(/g)).toHaveLength(1);
    const step = src.indexOf("await bringCopyUpToSavedWork(");
    expect(step).toBeGreaterThan(src.indexOf("touchLastSession(activeWorkspaceId"));
    for (const later of ["await ensureWorkspaceRepoCloned(", "sendWorkspaceStorageNotice(", "= workspaceStoragePromptDirective("]) {
      expect(src.indexOf(later), later).toBeGreaterThan(step);
    }
  });

  it.each(DISPATCH_ALLOWLIST)("%s wraps every replicateToGitData call in the session-end notice", (f) => {
    const src = code(read(f));
    const calls = src.match(/replicateToGitData\(/g) ?? [];
    expect(calls.length).toBeGreaterThan(0);
    const wrapped = src.match(/replicateWithWorkspaceStorageNotice\([\s\S]{0,400}?replicateToGitData\(/g) ?? [];
    expect(wrapped.length).toBe(calls.length);
  });

  it.each(DISPATCH_ALLOWLIST)("%s appends the directive to the system prompt", (f) => {
    expect(code(read(f))).toMatch(/[sS]ystemPrompt \+= `\\n\\n\$\{storageDirective\}`/);
    expect(code(read(f))).toMatch(/const storageDirective = workspaceStoragePromptDirective\([^)]*, workspacePath\)/);
  });

  it("ws-handler sends the state after EVERY session_started / session_resumed and on the resume_stream reattach", () => {
    const src = code(read("ws-handler.ts"));
    const starts = [...src.matchAll(/type: "session_(?:started|resumed)",/g)].map((m) => m.index ?? 0);
    expect(starts.length).toBeGreaterThanOrEqual(3);
    for (const at of starts) {
      const tail = src.slice(at);
      const nextBreak = tail.search(/\n\s*break;|\n\s*case "/);
      const block = nextBreak < 0 ? tail : tail.slice(0, nextBreak);
      expect(block, `no storage notice after the frame at offset ${at}`).toMatch(/reattachWorkspaceStorageNotice\(/);
    }
    // resume_stream (transient reconnect) re-sends too: the reattach site precedes the replay loop.
    const resume = src.slice(src.indexOf("async function handleResumeStream"));
    expect(resume.indexOf("reattachWorkspaceStorageNotice(")).toBeGreaterThan(-1);
    expect(resume.indexOf("reattachWorkspaceStorageNotice(")).toBeLessThan(resume.indexOf("streamReplayBuffer.replayFrom"));
  });

  it("the frame is never buffered for replay (the set the buffer actually uses at runtime)", () => {
    expect(BUFFERED_FRAME_TYPES.size).toBeGreaterThan(0);
    expect(BUFFERED_FRAME_TYPES.has("workspace_storage_notice")).toBe(false);
    expect(isBufferedFrame({ type: "workspace_storage_notice", variant: "backup_failed", conversationId: CONV })).toBe(false);
  });
});
