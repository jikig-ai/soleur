// The module hash of the keyward deploy watcher (ADR-341, Guard 2). Its only
// importer is functions/cron-keyward-deploy-watch.ts, which runs both of its
// inputs through this one function: the modules Cloudflare serves for the
// deployed script, and the files in apps/keyward/worker/src/*.js at main HEAD.
// Every module counts, sorted by name, so altering any one of them, or adding
// or dropping one, changes it.
import { createHash } from "node:crypto";

export interface KeywardModule {
  name: string;
  bytes: Uint8Array;
}

export class KeywardHashInputError extends Error {}

const sha256Hex = (b: Uint8Array | string) => createHash("sha256").update(b).digest("hex");

export function keywardModuleHash(modules: readonly KeywardModule[]): string {
  // Zero modules is a blind read, never a match (Guard 2 row 2).
  if (modules.length === 0) throw new KeywardHashInputError("no modules");
  const names = modules.map((m) => m.name);
  if (new Set(names).size !== names.length) throw new KeywardHashInputError("duplicate module name");
  for (const n of names) {
    if (!/^[A-Za-z0-9._-]+$/.test(n)) throw new KeywardHashInputError(`bad module name: ${n.slice(0, 80)}`);
  }
  const lines = [...modules]
    .sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))
    .map((m) => `${m.name}\t${sha256Hex(m.bytes)}\n`)
    .join("");
  return sha256Hex(lines);
}
