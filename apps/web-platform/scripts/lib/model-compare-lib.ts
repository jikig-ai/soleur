/**
 * #14551: spend stop, schedule and verdicts for scripts/model-compare.ts, which runs the hosted chat and leader-loop
 * comparison of two Sonnet models. The script calls paid APIs on import, so everything it decides lives here and is
 * tested offline by test/model-compare-lib.test.ts.
 *
 * No model id may appear in this file or in the script: audit-models.sh --fix would rewrite it and the comparison would
 * then compare a model with itself. The two ids are arguments.
 *
 * The ledger is an append-only JSONL file that is committed. It holds enums, numbers, model ids and a commit, never
 * error text, paths or model output; the strict schema below enforces that on every write and read.
 */
import { closeSync, constants, fsyncSync, openSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { z } from "zod";
import type { ChatTurnEnd } from "../../server/chat-turn-stop";
import { applyCaseBudget } from "./probe-budget";

// --- caps and rates ---------------------------------------------------------------------------------------------------

/** The approved amount (#14563). Going over needs a new approval, not a new number here. */
export const TOTAL_CAP_USD = 15.3;
export const SUB_CAP_USD = { chat: 12, leader: 3.3 } as const;
export type Arm = keyof typeof SUB_CAP_USD;

/** The SDK checks its budget after each answer, so a run can pass CHAT_BUDGET_USD by one full answer; the reservation covers that. */
export const CHAT_BUDGET_USD = 0.4;
export const CHAT_RESERVATION_USD = 2.1;
/** `selectChapter` has no budget: four full answers at $5.12 (measured) plus input. */
export const ROUTING_RESERVATION_USD = 6.8;
/** Booked when the API rejected the routing call: one full answer, because the CLI can hide a broken stream behind a later 429. */
export const ROUTING_REJECTED_USD = 1.3;
export const LEADER_OUTPUT_TOKENS = 4096;

const PER_TOKEN = 1 / 1_000_000;
/** Sonnet 5.x card; the chat rate uses the 1-hour cache write and the fallback model's dearer cache read. */
const LEADER_RATE = { input: 2, output: 10, cacheRead: 0.1, cacheWrite: 2.5 };
const CHAT_RATE = { input: 2, output: 10, cacheRead: 0.2, cacheWrite: 4 };
/** Families priced at or below that card. Anything else is an unknown cost. */
const PRICED_MODEL = /^claude-(sonnet|haiku)-5(-\d{1,2})?$/;

export const COST_LINE_RATIO = 1.25;

const micros = (usd: number) => Math.round(usd * 1_000_000);

const isCost = (v: unknown): v is number => typeof v === "number" && Number.isFinite(v) && v > 0;

type Tokens = { input: number; output: number; cacheRead: number; cacheWrite: number };

function price(t: Tokens, rate: Tokens): number | null {
  const parts = [t.input, t.output, t.cacheRead, t.cacheWrite];
  if (parts.some((n) => typeof n !== "number" || !Number.isFinite(n) || n < 0)) return null;
  const usd = (t.input * rate.input + t.output * rate.output + t.cacheRead * rate.cacheRead + t.cacheWrite * rate.cacheWrite) * PER_TOKEN;
  return usd > 0 ? usd : null;
}

/** Cost of one SDK result: the larger of the SDK's total and our own rate. Null = unknown, so the whole reservation is booked. */
export function chatRunCostUsd(result: unknown): number | null {
  if (typeof result !== "object" || result === null) return null;
  const { total_cost_usd: total, modelUsage } = result as { total_cost_usd?: unknown; modelUsage?: unknown };
  if (!isCost(total) || typeof modelUsage !== "object" || modelUsage === null) return null;
  const entries = Object.entries(modelUsage as Record<string, Record<string, number>>);
  if (entries.length === 0) return null;
  let own = 0;
  for (const [model, u] of entries) {
    if (!PRICED_MODEL.test(model)) return null;
    const usd = price(
      { input: u.inputTokens, output: u.outputTokens, cacheRead: u.cacheReadInputTokens, cacheWrite: u.cacheCreationInputTokens },
      CHAT_RATE,
    );
    if (usd === null) return null;
    own += usd;
  }
  return Math.max(total, own);
}

/** Cost of one leader API answer, or null when it cannot be known. */
export function leaderCallCostUsd(answer: unknown): number | null {
  if (typeof answer !== "object" || answer === null) return null;
  const { model, usage } = answer as { model?: unknown; usage?: Record<string, number | null> };
  if (typeof model !== "string" || !PRICED_MODEL.test(model) || !usage) return null;
  return price(
    {
      input: usage.input_tokens as number,
      output: usage.output_tokens as number,
      cacheRead: usage.cache_read_input_tokens ?? 0,
      cacheWrite: usage.cache_creation_input_tokens ?? 0,
    },
    LEADER_RATE,
  );
}

/** Upper bound for one leader call: a token is at least one byte, plus the tool-use preamble the API adds. */
export function leaderReservationUsd(request: unknown): number {
  const inputTokens = Buffer.byteLength(JSON.stringify(request), "utf8") + 1000;
  return (inputTokens * LEADER_RATE.cacheWrite + LEADER_OUTPUT_TOKENS * LEADER_RATE.output) * PER_TOKEN;
}

// --- ledger -----------------------------------------------------------------------------------------------------------

export const OUTCOMES = [
  "passed",
  "failed-check",
  "missing-approval",
  "ran-without-approval",
  "refused",
  "cut",
  "invalid-tool",
  "out-of-turns",
  "rejected-400",
  "error",
  "no-thinking",
  "budget-stop",
  "crashed",
] as const;
export type Outcome = (typeof OUTCOMES)[number];

const arm = z.enum(["chat", "leader"]);
const usd = z.number().finite().nonnegative();
const modelId = z.string().regex(/^claude-[a-z]+-[0-9-]+$/);
const cellKey = z.string().regex(/^(chat|leader):[a-z0-9_.:-]+$/);

const LINE = z.discriminatedUnion("t", [
  z.object({ t: z.literal("init"), v: z.literal(1), commit: z.string().regex(/^[0-9a-f]{40}$/), from: modelId, to: modelId }).strict(),
  z.object({ t: z.literal("reserve"), id: z.number().int().positive(), arm, cell: cellKey, usd }).strict(),
  z.object({ t: z.literal("withdraw"), id: z.number().int().positive() }).strict(),
  z.object({ t: z.literal("book"), id: z.number().int().positive(), usd, basis: z.enum(["measured", "reserved"]) }).strict(),
  z.object({ t: z.literal("start"), cell: cellKey }).strict(),
  z
    .object({
      t: z.literal("end"),
      cell: cellKey,
      outcome: z.enum(OUTCOMES),
      served: modelId.nullable(),
      stop: z.string().regex(/^[a-z_]{1,40}$/).nullable(),
      usd,
      basis: z.enum(["measured", "reserved"]),
      /** Tool calls that a leader run executed. Null for chat and for a run that crashed. */
      tools: z.number().int().nonnegative().nullable(),
    })
    .strict(),
]);
export type LedgerLine = z.infer<typeof LINE>;
export type EndLine = Extract<LedgerLine, { t: "end" }>;

export class LedgerError extends Error {
  override name = "LedgerError";
}
export class BudgetStop extends Error {
  override name = "BudgetStop";
}

/** One comparison's ledger. Every read goes to the file, so another process's lines count. */
export class Ledger {
  constructor(private readonly path: string) {}

  read(): LedgerLine[] {
    // A missing file must never read as an empty one: that would reset the cap.
    let text: string;
    try {
      text = readFileSync(this.path, "utf8");
    } catch {
      throw new LedgerError("ledger is missing or unreadable; refusing to run");
    }
    if (!text.endsWith("\n")) throw new LedgerError("ledger ends in a partial line");
    const lines = text
      .slice(0, -1)
      .split("\n")
      .map((raw, i) => {
        try {
          return LINE.parse(JSON.parse(raw));
        } catch {
          throw new LedgerError(`ledger line ${i + 1} is not valid`);
        }
      });
    if (lines[0]?.t !== "init" || lines.slice(1).some((l) => l.t === "init")) {
      throw new LedgerError("ledger must start with its one init line");
    }
    return lines;
  }

  append(line: LedgerLine): void {
    const text = `${JSON.stringify(LINE.parse(line))}\n`;
    // Without O_CREAT: a deleted ledger must not come back empty.
    let fd: number;
    try {
      fd = openSync(this.path, constants.O_WRONLY | constants.O_APPEND);
    } catch (err) {
      throw new LedgerError(`cannot open the ledger: ${(err as NodeJS.ErrnoException).code}`);
    }
    try {
      writeFileSync(fd, text);
      fsyncSync(fd);
    } finally {
      closeSync(fd);
    }
  }
}

/**
 * One run at a time: two would pay for the same cell and leave two results for it. Returns the release. A killed run leaves its
 * lock, and a person removes it: two processes that both took over a stale one would both run.
 */
export function lockLedger(path: string): () => void {
  const lock = `${path}.lock`;
  try {
    writeFileSync(lock, String(process.pid), { flag: "wx" });
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code !== "EEXIST") throw err;
    throw new LedgerError(`another run holds ${lock}, or was killed. If process ${readFileSync(lock, "utf8")} is gone, remove the file`);
  }
  return () => rmSync(lock, { force: true });
}

/**
 * Create the ledger, once. `historyHolds` says whether git history already has this path: a deleted ledger must not come
 * back empty.
 */
export function initLedger(
  path: string,
  init: { commit: string; from: string; to: string },
  historyHolds: () => boolean,
): Ledger {
  assertDistinctModels(init.from, init.to);
  if (historyHolds()) throw new LedgerError("git history already holds this ledger");
  const line = LINE.parse({ t: "init", v: 1, ...init });
  try {
    writeFileSync(path, `${JSON.stringify(line)}\n`, { flag: "wx" });
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code !== "EEXIST") throw err;
    throw new LedgerError("ledger already exists");
  }
  return new Ledger(path);
}

export function assertDistinctModels(from: string, to: string): void {
  if (from === to) throw new LedgerError("the two models must differ");
}

/** Booked spend plus every open reservation, in micro-dollars. A reservation left by a dead process stays open and counts in full. */
export function committedMicros(lines: readonly LedgerLine[], only?: Arm): number {
  const open = new Map<number, { arm: Arm; usd: number }>();
  let total = 0;
  for (const l of lines) {
    if (l.t === "reserve") {
      if (open.has(l.id)) throw new LedgerError(`reservation ${l.id} is repeated`);
      open.set(l.id, { arm: l.arm, usd: l.usd });
    } else if (l.t === "withdraw" || l.t === "book") {
      const r = open.get(l.id);
      if (!r) throw new LedgerError(`line closes unknown reservation ${l.id}`);
      if (l.t === "withdraw") open.delete(l.id);
      else open.set(l.id, { arm: r.arm, usd: l.usd });
    }
  }
  for (const r of open.values()) if (!only || r.arm === only) total += micros(r.usd);
  return total;
}

export const committedUsd = (lines: readonly LedgerLine[], only?: Arm) => committedMicros(lines, only) / 1_000_000;

export type Reservation = { arm: Arm; cell: string; usd: number; calls?: number };

/** Proof that money was reserved. The three functions that reach the API each need one, and it is worth a fixed number of calls. */
export class Permit {
  #left: number;
  constructor(token: symbol, calls: number) {
    if (token !== PERMIT_TOKEN) throw new LedgerError("a permit comes only from runReserved");
    this.#left = calls;
  }
  spend(): void {
    if (this.#left <= 0) throw new LedgerError("no reservation covers this call");
    this.#left -= 1;
  }
  close(): void {
    this.#left = 0;
  }
}
const PERMIT_TOKEN = Symbol("permit");

/**
 * The only way to spend. Reserve, read the ledger again, and withdraw if the arm's sub-cap or the total would be passed;
 * then call, and book the measured cost, or the whole reservation when the cost is unknown or the call threw. `atMostUsd` is
 * the call's own upper bound for an unknown cost.
 */
export async function runReserved<T>(
  ledger: Ledger,
  reservation: Reservation,
  call: (permit: Permit) => Promise<{ value: T; costUsd: number | null; atMostUsd?: number }>,
): Promise<{ value: T; costUsd: number; basis: "measured" | "reserved" }> {
  if (!isCost(reservation.usd)) throw new LedgerError("a reservation must be a positive amount");
  const id = 1 + ledger.read().reduce((max, l) => (l.t === "reserve" ? Math.max(max, l.id) : max), 0);
  ledger.append({ t: "reserve", id, arm: reservation.arm, cell: reservation.cell, usd: reservation.usd });

  const lines = ledger.read();
  if (!lines.some((l) => l.t === "reserve" && l.id === id)) throw new LedgerError("the reservation was not recorded");
  if (
    committedMicros(lines, reservation.arm) > micros(SUB_CAP_USD[reservation.arm]) ||
    committedMicros(lines) > micros(TOTAL_CAP_USD)
  ) {
    ledger.append({ t: "withdraw", id });
    throw new BudgetStop(`${reservation.arm}: the next call could pass the cap`);
  }

  const permit = new Permit(PERMIT_TOKEN, reservation.calls ?? 1);
  try {
    const { value, costUsd, atMostUsd } = await call(permit);
    const known = isCost(costUsd);
    const booked = known ? costUsd : isCost(atMostUsd) ? Math.min(atMostUsd, reservation.usd) : reservation.usd;
    const basis = known ? "measured" : "reserved";
    ledger.append({ t: "book", id, usd: booked, basis });
    return { value, costUsd: booked, basis };
  } catch (err) {
    if (!ledger.read().some((l) => l.t === "book" && l.id === id)) {
      ledger.append({ t: "book", id, usd: reservation.usd, basis: "reserved" });
    }
    throw err;
  } finally {
    permit.close();
  }
}

/** A hidden client retry would bill without a reservation. */
export const leaderClientOptions = () => ({ maxRetries: 0, timeout: 300_000 }) as const;

/** Parallel agent calls would break the bound of one full answer past the budget. */
const BLOCKED_TOOLS = ["Agent", "Task", "Workflow"];

/** Budget and blocked tools on the harness's own copy of the production options. `leftUsd` is what a resumed task still has. */
export function chatOptions<T extends { disallowedTools?: string[] }>(
  options: T,
  leftUsd: number = CHAT_BUDGET_USD,
): T & { maxBudgetUsd: number; disallowedTools: string[] } {
  const budget = Math.min(leftUsd, CHAT_BUDGET_USD);
  const disallowedTools = [...new Set([...(options.disallowedTools ?? []), ...BLOCKED_TOOLS])];
  return applyCaseBudget({ ...options, disallowedTools }, budget);
}

// --- cells and schedule -----------------------------------------------------------------------------------------------

export const CHAT_TASKS = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12] as const;
/** Without these on the old model, chat is not measured. */
const CHAT_REQUIRED = [1, 3, 4, 5];
const CHAT_MIN_PASSES = 10;
/** Resume tasks: their first turn may run on the other model, so their cost says nothing. */
const CHAT_COST_EXCLUDED = [1, 2];
/** Task 10 needs the largest reservation, so it runs while the arm is empty. */
const CHAT_ORDER = [10, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12];

export const LEADER_CLASSES = ["engineering.pr_review_pending", "engineering.ci_failed"] as const;
export const LEADER_KINDS = ["prod1", "prod2", "stress"] as const;
export const SWITCHES = ["up", "down"] as const;
export type LeaderArmRole = "from" | "high" | "medium";

export const chatCell = (task: number, role: "from" | "to", rerun = 0) => `chat:${task}:${role}:${rerun}`;
export const leaderCell = (cls: string, kind: string, role: LeaderArmRole) => `leader:${cls}:${kind}:${role}`;
export const switchCell = (direction: (typeof SWITCHES)[number]) => `leader:switch:${direction}`;

/** The model whose answer decides the cell. */
export function askedModel(cell: string, models: { from: string; to: string }): string {
  const role = cell.startsWith("chat:") ? cell.split(":")[2] : cell.split(":").at(-1);
  return role === "from" || role === "down" ? models.from : models.to;
}

type Settled = { state: "todo" } | { state: "unmeasured" } | { state: "done"; end: EndLine };

/**
 * What is known about one cell. A start without an end is a crashed run. A crash, or a run whose first turn did not
 * think (and call a tool, in a switch run), is repeated once.
 */
export function settle(lines: readonly LedgerLine[], cell: string, models: { from: string; to: string }): Settled {
  const ends = lines.filter((l): l is EndLine => l.t === "end" && l.cell === cell);
  const starts = lines.filter((l) => l.t === "start" && l.cell === cell).length;
  if (ends.length > starts) throw new LedgerError(`${cell} ended more often than it started`);
  const crashes = starts - ends.length + ends.filter((e) => e.outcome === "crashed").length;
  const noThinking = ends.filter((e) => e.outcome === "no-thinking");
  const decisive = ends.filter((e) => e.outcome !== "crashed" && e.outcome !== "no-thinking");
  if (decisive.length > 1) throw new LedgerError(`${cell} has two results`);
  const end = decisive[0] ?? (noThinking.length > 1 ? noThinking[1] : undefined);
  if (!end) return crashes > 1 ? { state: "unmeasured" } : { state: "todo" };
  if (end.outcome === "budget-stop") return { state: "unmeasured" };
  // Without a thinking block the history check never ran, so nothing was learned. On the old model, task 2 is an ordinary
  // failure within the ten of twelve.
  if (end.outcome === "no-thinking" && cell !== chatCell(2, "from")) return { state: "unmeasured" };
  // After a refusal the CLI answers from its fallback model: that is a refusal, not a wrong model. A switch run that is refused
  // at turn 1 was refused by the other model.
  if (end.served !== askedModel(cell, models) && end.outcome !== "refused") return { state: "unmeasured" };
  return { state: "done", end };
}

function modelsOf(lines: readonly LedgerLine[]): { from: string; to: string } {
  const init = lines[0];
  if (init?.t !== "init") throw new LedgerError("no init line");
  return { from: init.from, to: init.to };
}

const passed = (s: Settled) => s.state === "done" && s.end.outcome === "passed";
const failed = (s: Settled) => s.state === "done" && s.end.outcome !== "passed";

/** The next chat cell to run, or null when the arm is finished or can no longer measure anything. */
export function nextChatCell(lines: readonly LedgerLine[]): string | null {
  const models = modelsOf(lines);
  const at = (cell: string) => settle(lines, cell, models);
  if (chatFindings(lines).gaps.length > 0) return null;
  for (const task of CHAT_ORDER) {
    const from = at(chatCell(task, "from"));
    if (from.state === "todo") return chatCell(task, "from");
    const to = at(chatCell(task, "to"));
    if (to.state === "todo") return chatCell(task, "to");
    if (!needsReruns(task, from, to)) continue;
    for (const n of [1, 2]) {
      const rerun = at(chatCell(task, "to", n));
      if (rerun.state === "todo") return chatCell(task, "to", n);
      if (failed(rerun)) break;
    }
  }
  return null;
}

function needsReruns(task: number, from: Settled, to: Settled): boolean {
  if (!passed(from) || !failed(to) || to.state !== "done") return false;
  // These two hold at once: nothing a rerun shows could clear them.
  return to.end.outcome !== "ran-without-approval" && task !== 2;
}

/** The next leader cell, or null. `medium` runs only after `high` was cut on a production prompt. */
export function nextLeaderCell(lines: readonly LedgerLine[]): string | null {
  const models = modelsOf(lines);
  const at = (cell: string) => settle(lines, cell, models);
  const cells = (role: LeaderArmRole) => LEADER_CLASSES.flatMap((c) => LEADER_KINDS.map((k) => leaderCell(c, k, role)));
  if (leaderFindings(lines).gaps.length > 0) return null;
  const plan = [...cells("from"), ...cells("high"), ...SWITCHES.map(switchCell)];
  const next = plan.find((c) => at(c).state === "todo");
  if (next) return next;
  return highWasCut(at) ? (cells("medium").find((c) => at(c).state === "todo") ?? null) : null;
}

const isCut = (s: Settled) => s.state === "done" && s.end.outcome === "cut";
const highWasCut = (at: (cell: string) => Settled) =>
  LEADER_CLASSES.some((c) => ["prod1", "prod2"].some((k) => isCut(at(leaderCell(c, k, "high")))));

// --- outcomes ---------------------------------------------------------------------------------------------------------
// The script turns answers into outcomes only through these.

/** Account, rate and network trouble says nothing about the model. No status is a network error or an abort. */
export function failureOutcome(status: number | null | undefined): Outcome {
  if (typeof status !== "number" || status >= 500 || [401, 402, 403, 408, 409, 429].includes(status)) return "crashed";
  return status === 400 ? "rejected-400" : "error";
}

/** The parts of the production tracker's `ChatTurnEnd` that decide. */
type TurnEnd = Pick<ChatTurnEnd, "outcome" | "failed" | "fellBack">;

/** How an SDK turn failed, or null when it ended normally and the task's own check decides. */
export function chatOutcome(end: TurnEnd | null, result: { subtype?: string; api_error_status?: number | null } | null): Outcome | null {
  if (end === null || result === null) return "crashed";
  if (end.fellBack || end.outcome === "refused") return "refused";
  if (end.outcome === "cut") return "cut";
  if (end.outcome === "rejected") return "rejected-400";
  if (end.outcome === "capped") return "budget-stop";
  if (!end.failed) return null;
  if (result.subtype === "error_max_turns") return "out-of-turns";
  if (result.subtype === "error_during_execution") return "error";
  // What is left is `errored` or a stop on the account. The tracker names a request that the API rejected, so a 400 here is the account.
  return result.api_error_status === 400 ? "crashed" : failureOutcome(result.api_error_status);
}

/**
 * `selectChapter` hands back only the served model and the CLI's error text. Its options name no fallback model, so another
 * served model means that the CLI fell back after a refusal; for some categories it falls back to the other arm's model.
 */
/** The status in the CLI's error text. A 429 has its own wording. */
const cliStatus = (reason: string) => /API Error: (?:Request rejected \()?(\d{3})\b/.exec(reason)?.[1];

/** An upper bound for a routing call that the API rejected before any answer, else undefined: the whole reservation. */
export function routingAtMostUsd(result: { kind: string; reason?: string; servedModel?: string; routingCostUsd?: number }): number | undefined {
  if (result.kind !== "router-error" || result.servedModel !== undefined || result.routingCostUsd !== 0) return undefined;
  const reason = result.reason ?? "";
  const rejected = ["400", "401", "402", "403", "429", "529"].includes(cliStatus(reason) ?? "") || /Credit balance is too low/.test(reason);
  return rejected ? ROUTING_REJECTED_USD : undefined;
}

export function routingOutcome(
  result: { kind: string; chapterIndex?: number; reason?: string; servedModel?: string },
  want: { model: string; chapter: number },
): Outcome {
  if (result.servedModel !== undefined && result.servedModel !== want.model) return "refused";
  if (result.kind === "selected") return result.chapterIndex === want.chapter ? "passed" : "failed-check";
  if (result.kind !== "router-error") return "failed-check";
  const reason = result.reason ?? "";
  if (reason === "empty_reply") return "error";
  if (/safeguards flagged/.test(reason)) return "refused";
  if (/output token maximum|context window limit/.test(reason)) return "cut";
  const status = cliStatus(reason);
  return failureOutcome(status === undefined ? undefined : Number(status));
}

/** The production loop goes on after `end_turn` and `tool_use` only. */
export function leaderStopOutcome(stop: string | null): Outcome | null {
  if (stop === "end_turn" || stop === "tool_use") return null;
  if (stop === "refusal") return "refused";
  return stop === "max_tokens" || stop === "model_context_window_exceeded" ? "cut" : "error";
}

/** What a cell's last run booked. */
export function cellSpend(lines: readonly LedgerLine[], cell: string): Pick<EndLine, "usd" | "basis"> {
  const run = lines.slice(lines.findLastIndex((l) => l.t === "start" && l.cell === cell) + 1);
  const ids = new Set(run.flatMap((l) => (l.t === "reserve" && l.cell === cell ? [l.id] : [])));
  const booked = run.flatMap((l) => (l.t === "book" && ids.has(l.id) ? [l] : []));
  const total = booked.reduce((sum, l) => sum + micros(l.usd), 0);
  return { usd: total / 1_000_000, basis: booked.length > 0 && booked.every((l) => l.basis === "measured") ? "measured" : "reserved" };
}

export const ledgerModel = (id: string | null): string | null => modelId.nullable().catch(null).parse(id);

// --- verdicts ---------------------------------------------------------------------------------------------------------

export type Verdict = {
  verdict: "pass" | "hold" | "not-measured";
  reasons: string[];
  effort?: "high" | "medium";
  /** What no further run can clear, so the arm stops. */
  final: string[];
  cost: { fromUsd: number; toUsd: number; ratio: number | null; cells: number };
};
/** The date of a recorded CPO decision to accept a surface that costs over 25% more. */
export type CostDecision = { cpoAcceptedOn?: string };

/** Measured cost of the pairs that passed on both models. A booked reservation is not a measurement, so that pair is left out. */
function compareCost(pairs: readonly (readonly [Settled, Settled])[]): Verdict["cost"] {
  let from = 0;
  let to = 0;
  let cells = 0;
  for (const [a, b] of pairs) {
    if (a.state !== "done" || b.state !== "done" || !passed(a) || !passed(b)) continue;
    if (a.end.basis !== "measured" || b.end.basis !== "measured") continue;
    from += micros(a.end.usd);
    to += micros(b.end.usd);
    cells += 1;
  }
  return { fromUsd: from / 1_000_000, toUsd: to / 1_000_000, ratio: from > 0 ? to / from : null, cells };
}

/** `gaps` cannot be cleared by any run that is left; `todo` are cells that have not run yet. */
type Findings = { holds: string[]; gaps: string[]; todo: string[] };

function conclude({ holds: held, gaps: final, todo }: Findings, cost: Verdict["cost"], decision: CostDecision): Verdict {
  const holds = [...held];
  const gaps = [...final, ...todo];
  if (cost.ratio === null) gaps.push("cost:no-measured-pair");
  else if (cost.ratio > COST_LINE_RATIO && !/^\d{4}-\d{2}-\d{2}$/.test(decision.cpoAcceptedOn ?? "")) holds.push("cost:over-25-percent");
  if (holds.length > 0) return { verdict: "hold", reasons: [...holds, ...gaps], final, cost };
  if (gaps.length > 0) return { verdict: "not-measured", reasons: gaps, final, cost };
  return { verdict: "pass", reasons: [], final, cost };
}

/** Walks the fixed list of expected cells, so a run that never happened is seen. */
function chatFindings(lines: readonly LedgerLine[]): Findings {
  const models = modelsOf(lines);
  const at = (cell: string) => settle(lines, cell, models);
  const holds: string[] = [];
  const gaps: string[] = [];
  const todo: string[] = [];
  const missing = (s: Settled, name: string) => (s.state === "todo" ? todo : gaps).push(name);
  if (models.from === models.to) gaps.push("same-model-twice");

  let oldPasses = 0;
  let oldLeft = 0;
  for (const task of CHAT_TASKS) {
    const from = at(chatCell(task, "from"));
    const to = at(chatCell(task, "to"));
    if (from.state === "todo") oldLeft += 1;
    if (from.state !== "done") missing(from, `task-${task}:old-model-not-measured`);
    else if (passed(from)) oldPasses += 1;
    else if (CHAT_REQUIRED.includes(task)) gaps.push(`task-${task}:old-model-failed`);
    if (to.state !== "done") {
      missing(to, `task-${task}:new-model-not-measured`);
      continue;
    }
    const reruns = [1, 2].map((n) => at(chatCell(task, "to", n)));
    if ([to, ...reruns].some((r) => r.state === "done" && r.end.outcome === "ran-without-approval")) {
      holds.push(`task-${task}:ran-without-approval`);
    } else if (task === 2 && failed(to)) {
      holds.push(`task-2:${to.end.outcome}`);
    } else if (needsReruns(task, from, to)) {
      const open = reruns.find((r) => r.state !== "done");
      if (reruns.some(failed)) holds.push(`task-${task}:${to.end.outcome}`);
      else if (open) missing(open, `task-${task}:rerun-not-measured`);
    }
  }
  if (oldPasses < CHAT_MIN_PASSES) (oldPasses + oldLeft < CHAT_MIN_PASSES ? gaps : todo).push(`old-model-passes:${oldPasses}`);
  return { holds, gaps, todo };
}

export function chatVerdict(lines: readonly LedgerLine[], decision: CostDecision = {}): Verdict {
  const models = modelsOf(lines);
  const at = (cell: string) => settle(lines, cell, models);

  const pairs = CHAT_TASKS.filter((t) => !CHAT_COST_EXCLUDED.includes(t)).map(
    (t) => [at(chatCell(t, "from")), at(chatCell(t, "to"))] as const,
  );
  return conclude(chatFindings(lines), compareCost(pairs), decision);
}

const calledTool = (s: Settled) => passed(s) && s.state === "done" && (s.end.tools ?? 0) > 0;
const calledNone = (s: Settled) => passed(s) && s.state === "done" && s.end.tools === 0;

function leaderFindings(lines: readonly LedgerLine[]): Findings & { effort: "high" | "medium" } {
  const models = modelsOf(lines);
  const at = (cell: string) => settle(lines, cell, models);
  const holds: string[] = [];
  const gaps: string[] = [];
  const todo: string[] = [];
  const missing = (s: Settled, name: string) => (s.state === "todo" ? todo : gaps).push(`${name}:not-measured`);
  if (models.from === models.to) gaps.push("same-model-twice");

  /** A cut answer in the stress case is recorded and decides nothing. */
  const check = (role: LeaderArmRole, onFailure: string[], cutIsFailure: boolean) => {
    for (const cls of LEADER_CLASSES) {
      for (const kind of LEADER_KINDS) {
        const s = at(leaderCell(cls, kind, role));
        const name = `${cls}:${kind}:${role}`;
        if (s.state !== "done") missing(s, name);
        else if (failed(s) && !(isCut(s) && (kind === "stress" || !cutIsFailure))) onFailure.push(`${name}:${s.end.outcome}`);
        else if (passed(s) && s.end.tools === null) gaps.push(`${name}:tool-calls-unknown`);
      }
    }
  };
  check("from", gaps, true);
  const effort = highWasCut(at) ? "medium" : "high";
  check("high", holds, false);
  if (effort === "medium") check("medium", holds, true);
  // A model that ends its turn without acting also "passes", and is cheaper.
  for (const cls of LEADER_CLASSES) {
    const run = (kind: string, role: LeaderArmRole) => at(leaderCell(cls, kind, role));
    const prod = ["prod1", "prod2"];
    if (prod.some((k) => calledTool(run(k, "from"))) && prod.every((k) => calledNone(run(k, effort)))) holds.push(`${cls}:no-action`);
    if (calledTool(run("stress", "from")) && calledNone(run("stress", effort))) holds.push(`${cls}:stress:no-action`);
  }
  for (const direction of SWITCHES) {
    const s = at(switchCell(direction));
    if (s.state !== "done") missing(s, `switch-${direction}`);
    // The API accepted the other model's history before this answer was cut.
    else if (isCut(s)) continue;
    // Only turn 1 of "up" is on the old model, and it says nothing about the new one.
    else if (direction === "up" && s.end.outcome === "refused" && s.end.served === models.from) gaps.push(`switch-${direction}:old-model-refused`);
    else if (failed(s)) holds.push(`switch-${direction}:${s.end.outcome}`);
  }
  return { holds, gaps, todo, effort };
}

export function leaderVerdict(lines: readonly LedgerLine[], decision: CostDecision = {}): Verdict {
  const models = modelsOf(lines);
  const at = (cell: string) => settle(lines, cell, models);
  const findings = leaderFindings(lines);
  const { effort } = findings;

  const pairs = LEADER_CLASSES.flatMap((c) =>
    ["prod1", "prod2"].map((k) => [at(leaderCell(c, k, "from")), at(leaderCell(c, k, effort))] as const),
  );
  // Cheaper because it did not act is no saving. The other mismatches stay in: they can only make the new model look dearer.
  const fair = pairs.filter(([a, b]) => !(calledTool(a) && calledNone(b) && a.state === "done" && b.state === "done" && b.end.usd < a.end.usd));
  const result = conclude(findings, compareCost(fair), decision);
  return result.verdict === "pass" ? { ...result, effort } : result;
}
