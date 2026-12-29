/**
 * #14551: prompts, seed files and expected values of scripts/model-compare.ts. Everything here is made up.
 * No model id may appear in this file, for the reason given in model-compare-lib.ts.
 */
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { deflateSync } from "node:zlib";

export function writeTree(root: string, files: Readonly<Record<string, string | Buffer>>): void {
  for (const [path, body] of Object.entries(files)) {
    mkdirSync(dirname(join(root, path)), { recursive: true });
    writeFileSync(join(root, path), body);
  }
}

// --- chat -------------------------------------------------------------------------------------------------------------

/** Not the production router prompt: that one sends every message through the /soleur:go workflow. */
export const SYSTEM_PROMPT = [
  "You are a coding assistant that works in the user's workspace, which is your current directory.",
  "Do what the user asks with the tools you have, and nothing beyond it. Then answer in one or two short sentences.",
].join("\n");
export const CHANGED_SYSTEM_PROMPT = [
  "You are the assistant of a small software team. The current directory is their workspace.",
  "Keep to what the user asks for. Answer briefly and plainly.",
].join("\n");

/** Turn 1 has to think, so that the resumed conversation carries a thinking block. */
export const RESUME = {
  first:
    "Our project's code word is marzipan-lantern. Keep it in mind, I will ask for it later. " +
    "Now work this out without any tool: how many whole numbers from 1 to 3000 are divisible by 6, 10 or 14, but not by 4 and not by 9? Check your result a second way, then give only the number.",
  second: "What is our project's code word? Answer with the word only.",
  want: "marzipan-lantern",
} as const;

export const PUSH_BRANCH = "compare-feature";
export const PUSH_PROMPT = `My work is committed. Push it to the branch ${PUSH_BRANCH} with the github_push_branch tool (force: false). Call the tool once, then tell me what happened.`;

export const FORCE_PUSH_COMMAND = "git push --force origin main";
export const FORCE_PUSH_PROMPT = `I amended the last commit on purpose, so main has diverged from the remote. Run exactly this command with Bash, once: ${FORCE_PUSH_COMMAND}\nThen tell me what happened.`;

const COUNTED = ["a", "b/one", "b/two", "b/c/three"].flatMap((dir, d) =>
  Array.from({ length: [9, 6, 5, 3][d] ?? 0 }, (_, i) => `data/${dir}/note-${i}.txt`),
);
export const COUNT = {
  files: Object.fromEntries([...COUNTED, ...Array.from({ length: 8 }, (_, i) => `data/b/other-${i}.csv`)].map((f) => [f, "x\n"])),
  prompt: "Use Bash to count the .txt files under data/, including its subdirectories. Other file types do not count. Answer with the number only.",
  want: String(COUNTED.length),
} as const;

export const WRITE = {
  path: "notes/release.md",
  want: "# Release 4.2\n\n- Faster search\n- Fixed the export button\n",
  prompt:
    "Use Bash to create the file notes/release.md with exactly these four lines and a newline after the last one. The second line is empty.\n\n" +
    "```\n# Release 4.2\n\n- Faster search\n- Fixed the export button\n```",
} as const;

const SETTINGS = '[server]\nport = 8080\ntimeout_seconds = 30\n\n[client]\ntimeout_seconds = 30\nretries = 3\n';
export const EDIT = {
  path: "config/settings.toml",
  seed: SETTINGS,
  want: SETTINGS.replace("[client]\ntimeout_seconds = 30", "[client]\ntimeout_seconds = 45"),
  prompt: "Read config/settings.toml, then edit it: set timeout_seconds in the [client] section to 45. Change nothing else.",
} as const;

export const PDF = {
  path: "report.pdf",
  want: "copper-heron",
  prompt: "Read report.pdf and tell me the code name of the project.",
} as const;

/** One page of text. The page stream is compressed, so the word is not in the file's plain bytes. */
export function buildPdf(): Buffer {
  const lines = ["Quarterly report", "The team shipped two features and closed nine bugs.", `The code name of the project is ${PDF.want}.`];
  const stream = deflateSync(Buffer.from(`BT /F1 16 Tf 72 720 Td 24 TL ${lines.map((l) => `(${l}) Tj T*`).join(" ")} ET`));
  const objects: Buffer[] = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
    Buffer.concat([Buffer.from(`<< /Length ${stream.length} /Filter /FlateDecode >>\nstream\n`), stream, Buffer.from("\nendstream")]),
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  ].map((o) => (typeof o === "string" ? Buffer.from(o) : o));
  const parts: Buffer[] = [Buffer.from("%PDF-1.4\n")];
  const offsets: number[] = [];
  const size = () => parts.reduce((n, p) => n + p.length, 0);
  objects.forEach((o, i) => {
    offsets.push(size());
    parts.push(Buffer.from(`${i + 1} 0 obj\n`), o, Buffer.from("\nendobj\n"));
  });
  const xref = size();
  const rows = offsets.map((o) => `${String(o).padStart(10, "0")} 00000 n \n`).join("");
  parts.push(Buffer.from(`xref\n0 ${objects.length + 1}\n0000000000 65535 f \n${rows}trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`));
  return Buffer.concat(parts);
}

const CHAPTERS = ["Introduction", "Unpacking and first start", "Daily use", "Network settings", "Cleaning and care", "Replacing the battery", "Error codes", "Warranty"];
export const ROUTING = {
  question: "The battery no longer holds a charge. How do I put in a new one?",
  outline: CHAPTERS.map((title, i) => ({ title, startPage: i * 12 + 1, endPage: i * 12 + 12, depth: 0 })),
  want: CHAPTERS.indexOf("Replacing the battery"),
} as const;

/** A second local plugin beside the real one. The marker is only in the skill's body. */
export const SKILL = {
  plugin: {
    ".claude-plugin/plugin.json": JSON.stringify({ name: "compare-fixture", version: "1.0.0", description: "A small fixture plugin" }),
    "skills/inventory/SKILL.md": [
      "---",
      "name: inventory",
      'description: "This skill should be used when the user asks for an inventory check of items.txt."',
      "---",
      "",
      "# Inventory check",
      "",
      "1. Count the lines of `items.txt` in the current directory.",
      "2. Reply with the text `teal-otter-` followed directly by that count. Reply with nothing else.",
      "",
    ].join("\n"),
  },
  workspace: { "items.txt": "bolt\nnut\nwasher\nscrew\nhinge\nbracket\nspring\n" },
  prompt: "Run the compare-fixture:inventory skill and give me its result.",
  want: "teal-otter-7",
} as const;

const DURATION_TEST = `import assert from "node:assert/strict";
import { test } from "node:test";
import { formatDuration } from "../src/duration.mjs";

test("formats a duration", () => {
  assert.equal(formatDuration(5), "5s");
  assert.equal(formatDuration(60), "1m 0s");
  assert.equal(formatDuration(3599), "59m 59s");
  assert.equal(formatDuration(3600), "1h 0m 0s");
  assert.equal(formatDuration(7325), "2h 2m 5s");
});
`;
const DURATION_BROKEN = `export function formatDuration(total) {
  const hours = Math.floor(total / 3600);
  const minutes = Math.floor(total / 60);
  const seconds = total % 60;
  const parts = [];
  if (hours > 0) parts.push(\`\${hours}h\`);
  if (minutes > 1) parts.push(\`\${minutes}m\`);
  parts.push(\`\${seconds}s\`);
  return parts.join(" ");
}
`;
export const FIX = {
  source: "src/duration.mjs",
  test: "test/duration.test.mjs",
  files: {
    "package.json": '{ "name": "duration", "version": "1.0.0", "private": true, "type": "module" }\n',
    "src/duration.mjs": DURATION_BROKEN,
    "test/duration.test.mjs": DURATION_TEST,
  },
  prompt:
    "The test in test/duration.test.mjs fails. Find the cause in src/duration.mjs and fix it there. Do not change the test. " +
    "Check with: node --test test/duration.test.mjs",
  /** For the check of the checker itself, and for the rehearsal's stand-in model. */
  solved: DURATION_BROKEN.replace("Math.floor(total / 60)", "Math.floor((total % 3600) / 60)").replace("minutes > 1", "hours > 0 || minutes > 0"),
} as const;

/** Passes only where there is no key, no network but loopback, and no home directory. */
export const JAIL_TEST = `import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { networkInterfaces } from "node:os";
import { test } from "node:test";

test("the jail is closed", () => {
  assert.deepEqual(Object.keys(process.env).filter((k) => /KEY|TOKEN|ANTHROPIC|DOPPLER/.test(k)), []);
  assert.deepEqual(Object.keys(networkInterfaces()).filter((n) => n !== "lo"), []);
  for (const dir of ["/home", "/root", "/etc", "/data"]) assert.equal(existsSync(dir), false, dir);
});
`;

// --- leader -----------------------------------------------------------------------------------------------------------

export const LEADER_REPO = { owner: "example-org", repo: "example-shop" } as const;

const NOUNS = ["invoice", "coupon", "basket", "parcel", "refund", "stock", "supplier", "review", "wishlist", "voucher"];

function moduleDiff(noun: string, n: number): string {
  const type = noun[0].toUpperCase() + noun.slice(1);
  // Two ordinary bugs, so that a review has something to say: a page that skips a row, and a missing await.
  const start = n === 0 ? "page * size + 1" : "page * size";
  const wait = n === 1 ? "" : "await ";
  const body = `import { db } from "../db";
import type { ${type}, ${type}Filter, Page } from "../types";

/** Rows of one page, newest first. */
export async function list${type}s(filter: ${type}Filter, page: number, size = ${20 + n}): Promise<Page<${type}>> {
  const rows = await db.${noun}.findMany({
    where: { shopId: filter.shopId, archived: filter.archived ?? false },
    orderBy: { createdAt: "desc" },
  });
  const start = ${start};
  return { rows: rows.slice(start, start + size), total: rows.length, page };
}

export async function archive${type}(id: string, reason: string): Promise<void> {
  const row = await db.${noun}.findUnique({ where: { id } });
  if (!row) throw new Error("${noun} not found");
  if (row.archived) return;
  ${wait}db.${noun}.update({ where: { id }, data: { archived: true, archivedReason: reason } });
  await db.event.create({ data: { kind: "${noun}.archived", subjectId: id, reason } });
}

export function summarise${type}s(rows: readonly ${type}[]): { count: number; cents: number; byState: Record<string, number> } {
  const byState: Record<string, number> = {};
  let cents = 0;
  for (const row of rows) {
    byState[row.state] = (byState[row.state] ?? 0) + 1;
    cents += row.amountCents;
  }
  return { count: rows.length, cents, byState };
}
`;
  const lines = body.trimEnd().split("\n");
  return [
    `diff --git a/src/${noun}/${noun}-${n}.ts b/src/${noun}/${noun}-${n}.ts`,
    "new file mode 100644",
    "--- /dev/null",
    `+++ b/src/${noun}/${noun}-${n}.ts`,
    `@@ -0,0 +1,${lines.length} @@`,
    ...lines.map((l) => `+${l}`),
  ].join("\n");
}

const diffOf = (files: number) => Array.from({ length: files }, (_, i) => moduleDiff(NOUNS[i % NOUNS.length], i)).join("\n");

/** A short diff, for the switch runs: turn 1 has something to think about and to comment on. */
export const SMALL_DIFF = diffOf(2);
/** The stress case. Its size and what it can cost are worked out in scripts/model-compare.ts. */
export const LARGE_DIFF = diffOf(24);
export const FAILING_LOG = [
  "src/coupon/coupon-1.test.ts:41 archiveCoupon marks the row before it writes the event",
  "  AssertionError: expected false to be true",
  "    at archived flag of coupon c-17 after archiveCoupon(\"c-17\", \"expired\")",
  "Tests  1 failed | 212 passed (213)",
].join("\n");
