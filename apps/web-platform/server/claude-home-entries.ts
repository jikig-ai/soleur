// One boot log line naming what the CLI keeps at the top of its config directory, with each entry's size. That directory outlives
// a deploy on production hosts (a bind mount) and is shared by the host's sessions, so what accumulates there should be visible.
// Names and sizes only: nothing is opened, nothing below the top level is listed, nothing is deleted.
import { lstat, readdir } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";

import { createChildLogger } from "./logger";

const log = createChildLogger("claude-home");
const MAX_ENTRIES = 50;

export async function logClaudeHomeEntries(dir: string = join(homedir(), ".claude")): Promise<void> {
  try {
    const names = (await readdir(dir)).sort();
    const entries = await Promise.all(
      names.slice(0, MAX_ENTRIES).map(async (name) => {
        const s = await lstat(join(dir, name));
        return { name: name.slice(0, 80), kind: s.isDirectory() ? "dir" : s.isFile() ? "file" : "other", bytes: s.size };
      }),
    );
    log.info({ entries, total: names.length }, "SOLEUR_CLAUDE_HOME_ENTRIES state=listed");
  } catch (err) {
    log.warn({ code: (err as NodeJS.ErrnoException).code }, "SOLEUR_CLAUDE_HOME_ENTRIES state=unreadable");
  }
}
