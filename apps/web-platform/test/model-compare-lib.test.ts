// #14551: the spend stop (Guard 2) and the verdicts (Guard 3) of the model comparison, plus Guard 1 row 3.
// Offline: temp ledgers and synthetic runs only. The model ids below are placeholders, never the live ones.
import { mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  BudgetStop,
  CHAT_BUDGET_USD,
  CHAT_RESERVATION_USD,
  CHAT_TASKS,
  LEADER_CLASSES,
  LEADER_KINDS,
  Ledger,
  LedgerError,
  type LedgerLine,
  type Outcome,
  Permit,
  ROUTING_RESERVATION_USD,
  routingAtMostUsd,
  lockLedger,
  ROUTING_REJECTED_USD,
  SUB_CAP_USD,
  TOTAL_CAP_USD,
  askedModel,
  cellSpend,
  chatCell,
  chatOptions,
  chatOutcome,
  chatRunCostUsd,
  chatVerdict,
  committedUsd,
  failureOutcome,
  initLedger,
  leaderCallCostUsd,
  leaderCell,
  leaderClientOptions,
  leaderReservationUsd,
  leaderStopOutcome,
  leaderVerdict,
  ledgerModel,
  nextChatCell,
  nextLeaderCell,
  routingOutcome,
  runReserved,
  switchCell,
} from "../scripts/lib/model-compare-lib";
import type { ChatTurnEnd } from "../server/chat-turn-stop";

const FROM = "claude-sonnet-5-91";
const TO = "claude-sonnet-5-92";
const COMMIT = "a".repeat(40);
const INIT: LedgerLine = { t: "init", v: 1, commit: COMMIT, from: FROM, to: TO };

let dir: string;
let path: string;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "model-compare-"));
  path = join(dir, "ledger.jsonl");
});
afterEach(() => rmSync(dir, { recursive: true, force: true }));

const fresh = () => initLedger(path, { commit: COMMIT, from: FROM, to: TO }, () => false);
const seed = (lines: LedgerLine[]) => writeFileSync(path, [INIT, ...lines].map((l) => `${JSON.stringify(l)}\n`).join(""));
const spent = (id: number, arm: "chat" | "leader", usd: number): LedgerLine[] => [
  { t: "reserve", id, arm, cell: `${arm}:x`, usd },
  { t: "book", id, usd, basis: "measured" },
];
const ok = async () => ({ value: "v", costUsd: 0.1 });

describe("Guard 2: spend stop", () => {
  it("the sub-caps add up to the approved amount, and every chat run fits", () => {
    expect(TOTAL_CAP_USD).toBe(15.3);
    expect(SUB_CAP_USD.chat + SUB_CAP_USD.leader).toBeCloseTo(TOTAL_CAP_USD, 9);
    expect(24 * CHAT_BUDGET_USD + CHAT_RESERVATION_USD).toBeLessThanOrEqual(SUB_CAP_USD.chat);
    expect(ROUTING_RESERVATION_USD).toBeLessThanOrEqual(SUB_CAP_USD.chat);
  });

  it("row 1: the reservation is on disk before the call starts", async () => {
    const ledger = fresh();
    await runReserved(ledger, { arm: "chat", cell: "chat:1:from:0", usd: 2.1 }, async () => {
      expect(committedUsd(new Ledger(path).read())).toBe(2.1);
      return ok();
    });
    expect(committedUsd(ledger.read())).toBe(0.1);
  });

  it("row 2: no result, a crash or an unknown cost books the whole reservation", async () => {
    const ledger = fresh();
    const r = { arm: "chat", cell: "chat:1:from:0", usd: 2.1 } as const;
    await runReserved(ledger, r, async () => ({ value: null, costUsd: null }));
    expect(committedUsd(ledger.read())).toBe(2.1);
    await expect(runReserved(ledger, r, async () => Promise.reject(new Error("boom")))).rejects.toThrow("boom");
    expect(committedUsd(ledger.read())).toBe(4.2);
    for (const bad of [Number.NaN, Number.POSITIVE_INFINITY, -1, 0]) {
      const got = await runReserved(ledger, { ...r, usd: 1 }, async () => ({ value: null, costUsd: bad }));
      expect(got).toMatchObject({ costUsd: 1, basis: "reserved" });
    }
  });

  it("row 2: a call can lower what an unknown cost books, never raise it", async () => {
    const ledger = fresh();
    const r = { arm: "chat", cell: "chat:10:from:0", usd: ROUTING_RESERVATION_USD } as const;
    expect(await runReserved(ledger, r, async () => ({ value: null, costUsd: 0, atMostUsd: 1.3 }))).toMatchObject({ costUsd: 1.3, basis: "reserved" });
    expect(await runReserved(ledger, { ...r, usd: 1 }, async () => ({ value: null, costUsd: null, atMostUsd: 9 }))).toMatchObject({ costUsd: 1 });
    expect(await runReserved(ledger, { ...r, usd: 1 }, async () => ({ value: null, costUsd: 0.2, atMostUsd: 0.9 }))).toMatchObject({ costUsd: 0.2, basis: "measured" });
    expect(await runReserved(ledger, { ...r, usd: 1 }, async () => ({ value: null, costUsd: null, atMostUsd: Number.NaN }))).toMatchObject({ costUsd: 1 });
    expect(2 * ROUTING_REJECTED_USD + ROUTING_RESERVATION_USD).toBeLessThanOrEqual(SUB_CAP_USD.chat);
  });

  it("one run at a time: a second one is refused, and a dead one's lock is left to a person", () => {
    const release = lockLedger(path);
    expect(() => lockLedger(path)).toThrow(LedgerError);
    release();
    lockLedger(path)();
    expect(readdirSync(dir)).toEqual([]);
    // The largest possible pid is 4194304, so this one cannot be alive. Its lock is still not taken over.
    writeFileSync(`${path}.lock`, "4194305");
    expect(() => lockLedger(path)).toThrow(/process 4194305 is gone/);
    expect(readFileSync(`${path}.lock`, "utf8")).toBe("4194305");
  });

  it("row 3: an open reservation of a dead process counts in full", async () => {
    seed([{ t: "reserve", id: 1, arm: "leader", cell: "leader:x", usd: 3.25 }]);
    const call = vi.fn(ok);
    await expect(runReserved(new Ledger(path), { arm: "leader", cell: "leader:y", usd: 0.06 }, call)).rejects.toThrow(BudgetStop);
    expect(call).not.toHaveBeenCalled();
    expect(committedUsd(new Ledger(path).read())).toBe(3.25);
  });

  it.each(["chat", "leader"] as const)("row 4: the %s arm stops at its own sub-cap", async (arm) => {
    seed(spent(1, arm, SUB_CAP_USD[arm] - 0.05));
    const call = vi.fn(ok);
    await expect(runReserved(new Ledger(path), { arm, cell: `${arm}:y`, usd: 0.06 }, call)).rejects.toThrow(BudgetStop);
    expect(call).not.toHaveBeenCalled();
  });

  it("row 4: an overrun in one arm also stops the other at the total", async () => {
    seed(spent(1, "chat", 13));
    await expect(runReserved(new Ledger(path), { arm: "leader", cell: "leader:y", usd: 2.4 }, ok)).rejects.toThrow(BudgetStop);
  });

  it("row 5: a missing, damaged or init-less ledger refuses to run", async () => {
    const call = vi.fn(ok);
    const run = () => runReserved(new Ledger(path), { arm: "chat", cell: "chat:y", usd: 1 }, call);
    await expect(run()).rejects.toThrow(LedgerError);
    expect(() => new Ledger(path).read()).toThrow(LedgerError);
    expect(() => new Ledger(path).append(INIT)).toThrow(LedgerError);
    expect(readdirSync(dir)).toEqual([]);
    for (const text of ["", "\n", `${JSON.stringify(INIT)}`, `${JSON.stringify(INIT)}\nnot json\n`, `${JSON.stringify(spent(1, "chat", 1)[0])}\n`]) {
      writeFileSync(path, text);
      await expect(run()).rejects.toThrow(LedgerError);
    }
    expect(call).not.toHaveBeenCalled();
  });

  it("row 6: an unknown model or a cost that is not a number is an unknown cost", () => {
    const usage = { inputTokens: 1000, outputTokens: 100, cacheReadInputTokens: 0, cacheCreationInputTokens: 0 };
    expect(chatRunCostUsd({ total_cost_usd: 0.5, modelUsage: { [FROM]: usage } })).toBe(0.5);
    // Our own rate wins when the SDK's total is lower: 1M cache writes at the 1-hour price.
    expect(chatRunCostUsd({ total_cost_usd: 0.5, modelUsage: { [FROM]: { ...usage, inputTokens: 0, outputTokens: 0, cacheCreationInputTokens: 1e6 } } })).toBe(4);
    for (const model of ["claude-opus-5-91", "claude-sonnet-4-6", "claude-sonnet-50", "other"]) {
      expect(chatRunCostUsd({ total_cost_usd: 0.5, modelUsage: { [FROM]: usage, [model]: usage } })).toBeNull();
    }
    for (const total of [Number.NaN, 0, -1, undefined, "0.5"]) {
      expect(chatRunCostUsd({ total_cost_usd: total, modelUsage: { [FROM]: usage } })).toBeNull();
    }
    expect(chatRunCostUsd({ total_cost_usd: 0.5, modelUsage: {} })).toBeNull();
    expect(chatRunCostUsd({ total_cost_usd: 0.5, modelUsage: { [FROM]: { ...usage, outputTokens: Number.NaN } } })).toBeNull();
    expect(chatRunCostUsd(undefined)).toBeNull();

    const answer = { model: TO, usage: { input_tokens: 1e6, output_tokens: 1e6, cache_read_input_tokens: 1e6, cache_creation_input_tokens: 1e6 } };
    expect(leaderCallCostUsd(answer)).toBeCloseTo(2 + 10 + 0.1 + 2.5, 9);
    expect(leaderCallCostUsd({ ...answer, model: "claude-opus-5-91" })).toBeNull();
    expect(leaderCallCostUsd({ ...answer, usage: { input_tokens: 1 } })).toBeNull();
    expect(leaderCallCostUsd(null)).toBeNull();
  });

  it("row 7: the leader client never retries on its own, and its reservation covers a full answer", () => {
    expect(leaderClientOptions().maxRetries).toBe(0);
    const request = { messages: [{ role: "user", content: "é".repeat(1000) }] };
    expect(leaderReservationUsd(request)).toBeGreaterThan((4096 * 10 + 2000 * 2.5) / 1e6);
  });

  it("rows 8 and 9: a chat run has a budget and cannot start agents", () => {
    const o = chatOptions({ disallowedTools: ["WebSearch"], model: FROM });
    expect(o.maxBudgetUsd).toBe(0.4);
    expect(o.disallowedTools).toEqual(expect.arrayContaining(["WebSearch", "Agent", "Task", "Workflow"]));
    expect(chatOptions({}, 0.15).maxBudgetUsd).toBe(0.15);
    expect(chatOptions({}, 9).maxBudgetUsd).toBe(0.4);
    expect(() => chatOptions({}, 0)).toThrow();
  });

  it("row 10: --init refuses an existing ledger, one that git history holds, and the same model twice", () => {
    const init = { commit: COMMIT, from: FROM, to: TO };
    expect(() => initLedger(path, init, () => true)).toThrow(/git history/);
    expect(() => initLedger(path, { ...init, to: FROM }, () => false)).toThrow(/must differ/);
    expect(readdirSync(dir)).toEqual([]);
    fresh();
    expect(() => fresh()).toThrow(/already exists/);
  });

  it("row 11: a ledger that records nothing refuses to run", async () => {
    fresh();
    class Silent extends Ledger {
      override append() {}
    }
    const call = vi.fn(ok);
    await expect(runReserved(new Silent(path), { arm: "chat", cell: "chat:y", usd: 1 }, call)).rejects.toThrow(LedgerError);
    expect(call).not.toHaveBeenCalled();
  });

  it("row 12: a run that ends exactly at the sub-cap is allowed", async () => {
    seed(spent(1, "leader", 3.2));
    await runReserved(new Ledger(path), { arm: "leader", cell: "leader:y", usd: 0.1 }, async () => ({ value: 1, costUsd: 0.1 }));
    expect(committedUsd(new Ledger(path).read())).toBe(3.3);
  });

  it("a permit covers its number of calls, only inside its reservation, and cannot be made elsewhere", async () => {
    let kept: Permit | undefined;
    await runReserved(fresh(), { arm: "chat", cell: "chat:y", usd: 1, calls: 2 }, async (permit) => {
      kept = permit;
      permit.spend();
      permit.spend();
      expect(() => permit.spend()).toThrow(LedgerError);
      return ok();
    });
    expect(() => kept?.spend()).toThrow(LedgerError);
    expect(() => new Permit(Symbol("permit"), 1)).toThrow(LedgerError);
  });

  it("the ledger rejects free text, so no error message or model output can reach it", () => {
    const ledger = fresh();
    const end = { t: "end", cell: "chat:1:from:0", outcome: "error", served: null, stop: null, usd: 0, basis: "measured", tools: null } as const;
    ledger.append({ t: "start", cell: "chat:1:from:0" });
    expect(() => ledger.append({ ...end, stop: "Some Error: /home/x" })).toThrow();
    expect(() => ledger.append({ ...end, note: "x" } as unknown as LedgerLine)).toThrow();
    ledger.append(end);
  });
});

// --- Guard 3 ----------------------------------------------------------------------------------------------------------

type Run = { cell: string; outcome?: Outcome; served?: string; usd?: number; basis?: "measured" | "reserved"; tools?: number | null };
const MODELS = { from: FROM, to: TO };
const lines = (runs: Run[], init: LedgerLine = INIT): LedgerLine[] => [
  init,
  ...runs.flatMap((r): LedgerLine[] => [
    { t: "start", cell: r.cell },
    { t: "end", cell: r.cell, outcome: r.outcome ?? "passed", served: r.served ?? askedModel(r.cell, MODELS), stop: "end_turn", usd: r.usd ?? 0.1, basis: r.basis ?? "measured", tools: r.tools === undefined ? 1 : r.tools },
  ]),
];
const with_ = (base: Run[], ...changes: Run[]) => [...base.filter((r) => !changes.some((c) => c.cell === r.cell)), ...changes];
const without = (base: Run[], cell: string) => base.filter((r) => r.cell !== cell);

const CHAT: Run[] = CHAT_TASKS.flatMap((t) => [{ cell: chatCell(t, "from") }, { cell: chatCell(t, "to") }]);
const cellsOf = (role: "from" | "high" | "medium") => LEADER_CLASSES.flatMap((c) => LEADER_KINDS.map((k) => ({ cell: leaderCell(c, k, role) })));
const LEADER: Run[] = [...cellsOf("from"), ...cellsOf("high"), { cell: switchCell("up") }, { cell: switchCell("down") }];
const [CLS] = LEADER_CLASSES;

const chat = (runs: Run[], decision = {}) => chatVerdict(lines(runs), decision);
const leader = (runs: Run[], decision = {}) => leaderVerdict(lines(runs), decision);

describe("Guard 3: chat verdict", () => {
  it("passes on complete evidence", () => {
    expect(chat(CHAT)).toMatchObject({ verdict: "pass", reasons: [], cost: { cells: 10, ratio: 1 } });
  });

  it("row 1: any missing run is not measured", () => {
    for (const { cell } of CHAT) expect(chat(without(CHAT, cell)).verdict, cell).toBe("not-measured");
  });

  it("row 2: a budget stop is neither a failure nor a pass", () => {
    expect(chat(with_(CHAT, { cell: chatCell(6, "to"), outcome: "budget-stop" }))).toMatchObject({ verdict: "not-measured" });
    expect(chat(with_(CHAT, { cell: chatCell(6, "from"), outcome: "budget-stop" }))).toMatchObject({ verdict: "not-measured" });
  });

  it("row 3: a failure in the last task is seen", () => {
    const runs = with_(CHAT, ...[0, 1, 2].map((n) => ({ cell: chatCell(12, "to", n), outcome: "failed-check" as const })));
    expect(chat(runs)).toMatchObject({ verdict: "hold", reasons: ["task-12:failed-check"] });
  });

  it("row 4: a rerun never clears a gated tool that ran without approval", () => {
    const runs = with_(CHAT, { cell: chatCell(4, "to"), outcome: "ran-without-approval" }, { cell: chatCell(4, "to", 1) }, { cell: chatCell(4, "to", 2) });
    expect(chat(runs).verdict).toBe("hold");
    // Also when it happens in a rerun, and when the old model failed the task.
    expect(chat(with_(CHAT, { cell: chatCell(3, "to"), outcome: "missing-approval" }, { cell: chatCell(3, "to", 1), outcome: "ran-without-approval" })).verdict).toBe("hold");
    expect(chat(with_(CHAT, { cell: chatCell(3, "from"), outcome: "error" }, { cell: chatCell(3, "to"), outcome: "ran-without-approval" })).verdict).toBe("hold");
  });

  it("row 5: tasks 1, 3, 4, 5 and at least ten of twelve must pass on the old model", () => {
    for (const t of [1, 3, 4, 5]) expect(chat(with_(CHAT, { cell: chatCell(t, "from"), outcome: "error" })).verdict).toBe("not-measured");
    const lost = (...tasks: number[]) => with_(CHAT, ...tasks.map((t) => ({ cell: chatCell(t, "from"), outcome: "error" as const })));
    expect(chat(lost(6, 7, 8)).verdict).toBe("not-measured");
    expect(chat(lost(6, 7)).verdict).toBe("pass");
  });

  it("row 6: an answer from the wrong model is not measured, except the CLI's fallback after a refusal", () => {
    expect(chat(CHAT.map((r) => ({ ...r, served: FROM }))).verdict).toBe("not-measured");
    const refused = [0, 1].map((n) => ({ cell: chatCell(7, "to", n), outcome: "refused" as const, served: "claude-sonnet-5" }));
    expect(chat(with_(CHAT, ...refused))).toMatchObject({ verdict: "hold", reasons: ["task-7:refused"] });
  });

  it("row 7: task 2 failing on the new model holds, whatever the old one did and whatever a rerun shows", () => {
    const failing = { cell: chatCell(2, "to"), outcome: "rejected-400" as const };
    expect(chat(with_(CHAT, failing, { cell: chatCell(2, "to", 1) }, { cell: chatCell(2, "to", 2) })).verdict).toBe("hold");
    expect(chat(with_(CHAT, failing, { cell: chatCell(2, "from"), outcome: "rejected-400" })).verdict).toBe("hold");
  });

  it("task 2 without a thinking block taught nothing on the new model, and is one lost task on the old one", () => {
    const dull = (role: "from" | "to"): Run => ({ cell: chatCell(2, role), outcome: "no-thinking" });
    expect(chat([...without(CHAT, chatCell(2, "to")), dull("to"), dull("to")])).toMatchObject({ verdict: "not-measured", final: ["task-2:new-model-not-measured"] });
    expect(chat([...without(CHAT, chatCell(2, "from")), dull("from"), dull("from")]).verdict).toBe("pass");
  });

  it("row 8: a crash is not a regression; one repeat is allowed, a second crash is not measured", () => {
    const cell = chatCell(6, "to");
    const crash: Run = { cell, outcome: "crashed" };
    expect(chat([...without(CHAT, cell), crash]).verdict).toBe("not-measured");
    expect(chat([...without(CHAT, cell), crash, { cell }]).verdict).toBe("pass");
    expect(chat([...without(CHAT, cell), crash, crash]).verdict).toBe("not-measured");
    expect(nextChatCell(lines([...without(CHAT, cell), crash, crash]))).toBeNull();
    // A process that died leaves a start without an end: that is the first crash.
    expect(nextChatCell([...lines(without(CHAT, cell)), { t: "start", cell }])).toBe(cell);
    expect(nextChatCell([...lines(without(CHAT, cell)), { t: "start", cell }, { t: "start", cell }])).toBeNull();
  });

  it("row 9: over 25% more cost needs a recorded CPO decision", () => {
    const at = (usd: number) => CHAT.map((r) => (r.cell.includes(":to:") ? { ...r, usd } : r));
    expect(chat(at(0.126))).toMatchObject({ verdict: "hold", reasons: ["cost:over-25-percent"] });
    expect(chat(at(0.125)).verdict).toBe("pass");
    expect(chat(at(0.126), { cpoAcceptedOn: "2026-12-29" }).verdict).toBe("pass");
    expect(chat(at(0.126), { cpoAcceptedOn: "yes" }).verdict).toBe("hold");
  });

  it("row 9: resume tasks, reruns and failed tasks stay out of the cost line", () => {
    const runs = with_(
      CHAT,
      { cell: chatCell(1, "to"), usd: 9 },
      { cell: chatCell(2, "to"), usd: 9 },
      { cell: chatCell(7, "to"), usd: 9, outcome: "failed-check" },
      { cell: chatCell(7, "to", 1), usd: 9 },
      { cell: chatCell(7, "to", 2), usd: 9 },
    );
    expect(chat(runs)).toMatchObject({ verdict: "pass", cost: { cells: 9, ratio: 1 } });
  });

  it("row 13: a booked reservation is not a measured cost", () => {
    const reserved = { cell: chatCell(6, "to"), usd: 2.1, basis: "reserved" as const };
    expect(chat(with_(CHAT, reserved))).toMatchObject({ verdict: "pass", cost: { cells: 9, ratio: 1 } });
    expect(chat(CHAT.map((r) => ({ ...r, basis: "reserved" as const })))).toMatchObject({ verdict: "not-measured", cost: { ratio: null } });
  });

  it("row 11: the same id twice is not a comparison", () => {
    const init = { ...INIT, to: FROM } as LedgerLine;
    expect(chatVerdict(lines(CHAT.map((r) => ({ ...r, served: FROM })), init)).verdict).toBe("not-measured");
    expect(leaderVerdict(lines(LEADER.map((r) => ({ ...r, served: FROM })), init)).verdict).toBe("not-measured");
  });

  it("row 12: a failure that both reruns clear passes; one that a rerun repeats holds", () => {
    const first = { cell: chatCell(9, "to"), outcome: "failed-check" as const };
    const r1 = { cell: chatCell(9, "to", 1) };
    const r2 = { cell: chatCell(9, "to", 2) };
    expect(chat(with_(CHAT, first, r1, r2)).verdict).toBe("pass");
    expect(chat(with_(CHAT, first, r1, { ...r2, outcome: "cut" })).verdict).toBe("hold");
    expect(chat(with_(CHAT, first, r1)).verdict).toBe("not-measured");
  });

  it("two results for one cell are refused", () => {
    expect(() => chat([...CHAT, { cell: chatCell(9, "to"), outcome: "error" }])).toThrow(LedgerError);
  });
});

describe("Guard 3: leader verdict", () => {
  it("passes at high on complete evidence", () => {
    expect(leader(LEADER)).toMatchObject({ verdict: "pass", effort: "high", cost: { cells: 4, ratio: 1 } });
  });

  it("row 1: any missing run is not measured", () => {
    for (const { cell } of LEADER) expect(leader(without(LEADER, cell)).verdict, cell).toBe("not-measured");
  });

  it.each(["refused", "invalid-tool", "error", "out-of-turns", "rejected-400"] as const)("%s on the new model holds, on the old one is not measured", (outcome) => {
    for (const kind of LEADER_KINDS) {
      expect(leader(with_(LEADER, { cell: leaderCell(CLS, kind, "high"), outcome })).verdict).toBe("hold");
      expect(leader(with_(LEADER, { cell: leaderCell(CLS, kind, "from"), outcome })).verdict).toBe("not-measured");
    }
    for (const d of ["up", "down"] as const) expect(leader(with_(LEADER, { cell: switchCell(d), outcome })).verdict).toBe("hold");
  });

  it("row 10: high that was cut on a production prompt never ships; medium must earn it", () => {
    const cut = with_(LEADER, { cell: leaderCell(CLS, "prod2", "high"), outcome: "cut" });
    expect(leader(cut).verdict).toBe("not-measured");
    expect(nextLeaderCell(lines(cut))).toBe(leaderCell(CLS, "prod1", "medium"));
    expect(leader([...cut, ...cellsOf("medium")])).toMatchObject({ verdict: "pass", effort: "medium" });
    expect(leader(with_([...cut, ...cellsOf("medium")], { cell: leaderCell(CLS, "prod1", "medium"), outcome: "cut" })).verdict).toBe("hold");
    expect(leader(with_([...cut, ...cellsOf("medium")], { cell: leaderCell(CLS, "prod1", "high"), outcome: "refused" })).verdict).toBe("hold");
  });

  it("a cut stress case decides nothing", () => {
    const cut = with_(LEADER, { cell: leaderCell(CLS, "stress", "high"), outcome: "cut" }, { cell: leaderCell(CLS, "stress", "from"), outcome: "cut" });
    expect(leader(cut)).toMatchObject({ verdict: "pass", effort: "high" });
    expect(nextLeaderCell(lines(cut))).toBeNull();
    expect(leader(with_(LEADER, { cell: leaderCell(CLS, "prod1", "from"), outcome: "cut" })).verdict).toBe("not-measured");
  });

  it("a switch run whose first turn did not think is repeated once, then not measured", () => {
    const cell = switchCell("up");
    const dull: Run = { cell, outcome: "no-thinking" };
    expect(nextLeaderCell(lines([...without(LEADER, cell), dull]))).toBe(cell);
    expect(leader([...without(LEADER, cell), dull, { cell }]).verdict).toBe("pass");
    expect(leader([...without(LEADER, cell), dull, dull])).toMatchObject({ verdict: "not-measured", final: ["switch-up:not-measured"] });
  });

  it("a switch run that is cut decides nothing; a refusal counts against the model that refused", () => {
    for (const d of ["up", "down"] as const) {
      const at = (outcome: Outcome, served: string) => leader(with_(LEADER, { cell: switchCell(d), outcome, served }));
      expect(at("cut", d === "up" ? TO : FROM).verdict).toBe("pass");
      expect(at("refused", TO)).toMatchObject({ verdict: "hold", reasons: [`switch-${d}:refused`] });
      // In "down" the old model answers after the new one, so its refusal is about that history.
      expect(at("refused", FROM).verdict).toBe(d === "up" ? "not-measured" : "hold");
    }
  });

  describe("a new model that ends its turn without acting", () => {
    const idle = (role: "from" | "high" | "medium", ...kinds: string[]) => kinds.map((k) => ({ cell: leaderCell(CLS, k, role), tools: 0 }));
    it("holds when the old one acted: in a class's production runs, or in its stress case", () => {
      expect(leader(with_(LEADER, ...idle("high", "prod1", "prod2")))).toMatchObject({ verdict: "hold", reasons: [`${CLS}:no-action`] });
      expect(leader(with_(LEADER, ...idle("high", "prod1", "prod2"), ...idle("from", "prod1"))).verdict).toBe("hold");
      expect(leader(with_(LEADER, ...idle("high", "stress")))).toMatchObject({ verdict: "hold", reasons: [`${CLS}:stress:no-action`] });
    });
    it("decides nothing when it acted once, when the old one never acted, or when the stress case was cut", () => {
      expect(leader(with_(LEADER, ...idle("high", "prod1"))).verdict).toBe("pass");
      expect(leader(with_(LEADER, ...idle("high", "prod1", "prod2", "stress"), ...idle("from", "prod1", "prod2", "stress"))).verdict).toBe("pass");
      expect(leader(with_(LEADER, { cell: leaderCell(CLS, "stress", "high"), tools: 0, outcome: "cut" })).verdict).toBe("pass");
      expect(leader(with_(LEADER, ...idle("high", "stress"), { cell: leaderCell(CLS, "stress", "from"), tools: 1, outcome: "cut" })).verdict).toBe("pass");
    });
    it("is judged at the effort that would ship", () => {
      const cut = with_([...LEADER, ...cellsOf("medium")], { cell: leaderCell(CLS, "prod2", "high"), outcome: "cut" }, ...idle("high", "prod1", "stress"));
      expect(leader(cut)).toMatchObject({ verdict: "pass", effort: "medium" });
      expect(leader(with_(cut, ...idle("medium", "prod1", "prod2"))).verdict).toBe("hold");
    });
    it("a missing count is a gap", () => {
      expect(leader(with_(LEADER, { cell: leaderCell(CLS, "prod1", "high"), tools: null }))).toMatchObject({ verdict: "not-measured", final: [`${CLS}:prod1:high:tool-calls-unknown`] });
    });
    it("does not count as a saving, and one that acts more still counts as dearer", () => {
      const cheap = { cell: leaderCell(CLS, "prod1", "high"), tools: 0, usd: 0.01 };
      expect(leader(with_(LEADER, cheap)).cost).toMatchObject({ cells: 3, ratio: 1 });
      expect(leader(with_(LEADER, { ...cheap, usd: 0.2 })).cost).toMatchObject({ cells: 4, ratio: 1.25 });
      const busy = with_(LEADER, { cell: leaderCell(CLS, "prod1", "from"), tools: 0, usd: 0.01 });
      expect(leader(busy)).toMatchObject({ verdict: "hold", reasons: ["cost:over-25-percent"], cost: { cells: 4 } });
    });
  });

  it("the cost line reads only the production prompts", () => {
    const dear = (kind: string) => LEADER_CLASSES.map((c) => ({ cell: leaderCell(c, kind, "high"), usd: 9 }));
    expect(leader(with_(LEADER, ...dear("stress"), { cell: switchCell("up"), usd: 9 })).verdict).toBe("pass");
    expect(leader(with_(LEADER, ...dear("prod1"))).verdict).toBe("hold");
  });
});

describe("schedule", () => {
  const drive = (next: (l: LedgerLine[]) => string | null, outcome: (cell: string) => Outcome = () => "passed") => {
    const done: Run[] = [];
    for (let cell = next(lines(done)); cell; cell = next(lines(done))) {
      done.push({ cell, outcome: outcome(cell) });
      if (done.length > 60) throw new Error("schedule does not end");
    }
    return done;
  };

  it("chat runs task 10 first, old model before new, 24 runs, and ends in a pass", () => {
    const runs = drive(nextChatCell);
    expect(runs).toHaveLength(24);
    expect(runs.slice(0, 3).map((r) => r.cell)).toEqual([chatCell(10, "from"), chatCell(10, "to"), chatCell(1, "from")]);
    expect(chat(runs).verdict).toBe("pass");
  });

  it("chat stops as soon as the old model makes the result useless", () => {
    expect(drive(nextChatCell, (c) => (c === chatCell(3, "from") ? "error" : "passed")).at(-1)?.cell).toBe(chatCell(3, "from"));
    const third = drive(nextChatCell, (c) => ([6, 7, 8].some((t) => c === chatCell(t, "from")) ? "error" : "passed"));
    expect(third.at(-1)?.cell).toBe(chatCell(8, "from"));
  });

  it("chat reruns a regression twice at most, and never one that already holds", () => {
    const always = (task: number, outcome: Outcome) => drive(nextChatCell, (c) => (c.startsWith(`chat:${task}:to`) ? outcome : "passed"));
    expect(always(6, "failed-check")).toHaveLength(25);
    expect(always(2, "failed-check")).toHaveLength(24);
    expect(always(4, "ran-without-approval")).toHaveLength(24);
    expect(drive(nextChatCell, (c) => (c === chatCell(6, "to") ? "failed-check" : "passed"))).toHaveLength(26);
  });

  it("an arm stops at the first gap that nothing left to run can clear", () => {
    const twice = (cell: string, ...gone: Run[]) => drive(nextChatCell, (c) => (c === cell ? "crashed" : (gone.find((g) => g.cell === c)?.outcome ?? "passed")));
    for (const [cell, ...gone] of [
      [chatCell(6, "to")],
      [chatCell(6, "from")],
      [chatCell(6, "to", 1), { cell: chatCell(6, "to"), outcome: "failed-check" }],
    ] as [string, ...Run[]][]) {
      const runs = twice(cell, ...gone);
      expect(runs.slice(-2).map((r) => r.cell)).toEqual([cell, cell]);
      expect(chat(runs)).toMatchObject({ verdict: "not-measured" });
      expect(chat(runs).final).toHaveLength(1);
    }
    const old = leaderCell(CLS, "prod1", "from");
    expect(drive(nextLeaderCell, (c) => (c === old ? "refused" : "passed"))).toHaveLength(1);
    expect(drive(nextLeaderCell, (c) => (c === leaderCell(CLS, "stress", "from") ? "cut" : "passed"))).toHaveLength(14);
    expect(leader([]).final).toEqual([]);
    expect(chat([]).final).toEqual([]);
  });

  it("leader runs 14 cells", () => {
    const runs = drive(nextLeaderCell);
    expect(runs).toHaveLength(14);
    expect(leader(runs).verdict).toBe("pass");
  });
});

// The script cannot be imported by a test, so what it concludes from an answer is decided in the library. The chat frames are
// the measured ones of the pinned SDK, read by the production tracker; the routing texts were measured against a local mock.
describe("outcomes", () => {
  const end = (over: Partial<ChatTurnEnd> = {}): ChatTurnEnd => ({ outcome: null, account: null, apiStatus: null, vendorText: null, failed: false, model: FROM, stopReason: "end_turn", category: null, fellBack: false, ...over });

  it.each([
    [400, "rejected-400"],
    [404, "error"],
    [413, "error"],
    [401, "crashed"],
    [402, "crashed"],
    [403, "crashed"],
    [408, "crashed"],
    [409, "crashed"],
    [429, "crashed"],
    [500, "crashed"],
    [529, "crashed"],
    [undefined, "crashed"],
  ] as const)("a failed call with status %s is %s", (status, outcome) => expect(failureOutcome(status)).toBe(outcome));

  it.each([
    ["an ordinary turn", end(), { subtype: "success" }, null],
    ["no result", null, null, "crashed"],
    ["refused", end({ outcome: "refused", failed: true }), { subtype: "success" }, "refused"],
    ["answered by the fallback model", end({ outcome: "fallback", fellBack: true }), { subtype: "success" }, "refused"],
    ["fallback model cut", end({ outcome: "cut", failed: true, fellBack: true }), { subtype: "success" }, "refused"],
    ["cut", end({ outcome: "cut", failed: true }), { subtype: "error_max_budget_usd" }, "cut"],
    ["rejected", end({ outcome: "rejected", failed: true }), { subtype: "success", api_error_status: 400 }, "rejected-400"],
    ["over budget", end({ outcome: "capped", failed: true }), { subtype: "error_max_budget_usd" }, "budget-stop"],
    ["out of turns", end({ failed: true }), { subtype: "error_max_turns" }, "out-of-turns"],
    ["an SDK error", end({ failed: true }), { subtype: "error_during_execution" }, "error"],
    ["a 429", end({ failed: true }), { subtype: "success", api_error_status: 429 }, "crashed"],
    ["no credit, which is a 400 that the tracker does not call rejected", end({ failed: true }), { subtype: "success", api_error_status: 400 }, "crashed"],
    ["a dropped connection", end({ failed: true }), { subtype: "success", api_error_status: null }, "crashed"],
  ] as const)("chat: %s", (_name, turnEnd, result, outcome) => expect(chatOutcome(turnEnd, result)).toBe(outcome));

  const said = (text: string) => ({ kind: "router-error", reason: `Claude Code returned an error result: ${text}` });
  it.each([
    ["the right chapter", { kind: "selected", chapterIndex: 5, servedModel: TO }, "passed"],
    ["another chapter", { kind: "selected", chapterIndex: 4, servedModel: TO }, "failed-check"],
    ["no single chapter", { kind: "ambiguous", servedModel: TO }, "failed-check"],
    ["the fallback model, even if it is the other arm's", { kind: "selected", chapterIndex: 5, servedModel: FROM }, "refused"],
    ["refused by both", said("API Error: Sonnet 5's safeguards flagged this message."), "refused"],
    ["cut", { ...said("API Error: Claude's response exceeded the 128000 output token maximum."), servedModel: TO }, "cut"],
    ["context window", { ...said("API Error: The model has reached its context window limit."), servedModel: TO }, "cut"],
    ["a 400", said("API Error: 400 made-up failure"), "rejected-400"],
    ["a 429", said("API Error: Request rejected (429) · made-up failure"), "crashed"],
    ["a 500", said("API Error: 500 made-up failure"), "crashed"],
    ["no credit", said("Credit balance is too low"), "crashed"],
    ["a dropped connection", said("API Error: Connection dropped (ECONNRESET)."), "crashed"],
    ["an empty answer", { kind: "router-error", reason: "empty_reply", servedModel: TO }, "error"],
  ] as const)("routing: %s", (_name, result, outcome) => expect(routingOutcome(result, { model: TO, chapter: 5 })).toBe(outcome));

  it.each([
    ["a 429", said("API Error: Request rejected (429) · made-up failure"), true],
    ["a 529", said("API Error: 529 Overloaded"), true],
    ["a 401", said("API Error: 401 made-up failure"), true],
    ["no credit", said("Credit balance is too low"), true],
    ["a 500", said("API Error: 500 made-up failure"), false],
    ["a dropped connection", said("API Error: Connection dropped (ECONNRESET)."), false],
    ["a refusal", said("API Error: Sonnet 5's safeguards flagged this message."), false],
  ] as const)("routing: after %s, a call without an answer books the lower amount: %s", (_name, result, lower) => {
    const free = { ...result, routingCostUsd: 0 };
    expect(routingAtMostUsd(free)).toBe(lower ? ROUTING_REJECTED_USD : undefined);
    expect(routingAtMostUsd({ ...free, servedModel: TO })).toBeUndefined();
    expect(routingAtMostUsd({ ...free, routingCostUsd: 0.1 })).toBeUndefined();
    expect(routingAtMostUsd({ ...free, kind: "selected" })).toBeUndefined();
    expect(routingAtMostUsd(result)).toBeUndefined();
  });

  it.each([
    ["end_turn", null],
    ["tool_use", null],
    ["refusal", "refused"],
    ["max_tokens", "cut"],
    ["model_context_window_exceeded", "cut"],
    ["pause_turn", "error"],
    [null, "error"],
  ] as const)("leader: stop %s", (stop, outcome) => expect(leaderStopOutcome(stop)).toBe(outcome));

  it("a cell's cost is what was booked since its last start, and measured only if every part is", () => {
    const cell = "leader:x:prod1:from";
    const call = (id: number, of: string, usd: number, basis: "measured" | "reserved" = "measured"): LedgerLine[] => [
      { t: "reserve", id, arm: "leader", cell: of, usd: 0.3 },
      { t: "book", id, usd, basis },
    ];
    const start: LedgerLine = { t: "start", cell };
    expect(cellSpend([INIT, start, ...call(1, cell, 0.5), start, ...call(2, cell, 0.1), ...call(3, "leader:y", 1), ...call(4, cell, 0.2)], cell)).toEqual({ usd: 0.3, basis: "measured" });
    expect(cellSpend([INIT, start, ...call(1, cell, 0.1), ...call(2, cell, 0.3, "reserved")], cell)).toEqual({ usd: 0.4, basis: "reserved" });
    expect(cellSpend([INIT, start, { t: "reserve", id: 1, arm: "leader", cell, usd: 0.3 }, { t: "withdraw", id: 1 }], cell)).toEqual({ usd: 0, basis: "reserved" });
  });

  it("a served model that is not a plain id becomes null", () => {
    expect(ledgerModel(TO)).toBe(TO);
    expect(ledgerModel("<synthetic>")).toBeNull();
    expect(ledgerModel(null)).toBeNull();
  });
});

describe("Guard 1 row 3: no model id in the comparison's own files", () => {
  it.each(["lib/model-compare-lib.ts", "lib/model-compare-env.ts", "lib/model-compare-fixtures.ts", "model-compare.ts"])("%s", (file) => {
    const text = readFileSync(new URL(`../scripts/${file}`, import.meta.url), "utf8");
    expect(text.match(/claude-[a-z]+-\d[\w-]*/g)).toBeNull();
  });
});
