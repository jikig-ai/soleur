// Picks the chapter of a long PDF for one Concierge message, on the founder's key (#14980).
//
// The pick has its own lease because the lease of the answer covers only the start of the answer's session, and a pick runs
// for each message. The runner (`soleur-go-runner.ts`) gets this function as a dependency and never sees the key.
//
// Every way out gives a result: the caller sends the message on without a part of the document when there is no pick.

import { CC_ROUTER_LEADER_ID } from "@/lib/cc-router-id";

import { ConversationAuthModeError } from "./auth-mode-error";
import { ByokLeaseError } from "./byok-lease";
import { ByokDelegationError, resolveKeyOwnerThenLease } from "./byok-resolver";
import { persistTurnCost } from "./cost-writer";
import { makeConversationAuthModeResolver } from "./engine-binding-auth-mode";
import { reportSilentFallback } from "./observability";
import { selectChapter, type SelectChapterArgs, type SelectChapterResult } from "./pdf-chapter-router";

export interface PickChapterArgs extends Omit<SelectChapterArgs, "credential" | "tenantKey" | "timeoutMs" | "reportExtra"> {
  userId: string;
  conversationId: string;
  /** Asked once, when the key is there: when the conversation was closed by then, nothing is paid for. */
  isOpen: () => boolean;
  /** For the opening of the lease and the pick together. */
  timeoutMs: number;
}

/** The runner's dependency, see `SoleurGoRunnerDeps`. */
export type PickChapter = (args: PickChapterArgs) => Promise<SelectChapterResult>;

/** A stopped pick ends by itself in 2 to 7 s. If it does not, the message goes on without it, because later messages wait
 * for this one. A cost that comes later is still booked. */
const STOP_GRACE_MS = 8_000;

const notPicked = (reason: string): SelectChapterResult => ({ kind: "router-error", reason, routingCostUsd: 0 });

/** Class name and closed values only: a lease error can carry a user id, so neither the error nor its message is passed on. */
function leaseFailure(err: unknown): string {
  const parts = [err instanceof Error ? err.name : "unknown"];
  if (err instanceof ByokLeaseError) {
    parts.push(err.cause);
    if (err.reason !== undefined) parts.push(err.reason);
  } else if (err instanceof ByokDelegationError || err instanceof ConversationAuthModeError) {
    parts.push(err.reason);
  }
  return `no key for the pick: ${parts.join(" ")}`;
}

export const pickChapterOnFounderKey: PickChapter = async ({ userId, conversationId, isOpen, timeoutMs, ...args }) => {
  const startedAt = Date.now();
  let tooLate = false;
  let picking = false;

  const pick = resolveKeyOwnerThenLease(
    userId,
    userId,
    async (lease) => {
      const credential = await lease.getAgentCredential();
      if (tooLate || !isOpen()) return notPicked("the conversation was closed or the time was up before the pick");
      picking = true;
      const result = await selectChapter({
        ...args,
        credential,
        tenantKey: userId,
        reportExtra: { userId, conversationId },
        timeoutMs: Math.max(1, timeoutMs - (Date.now() - startedAt)),
      });
      if (result.used !== undefined) {
        const { totalCostUsd, usage, model } = result.used;
        try {
          persistTurnCost(
            userId,
            conversationId,
            CC_ROUTER_LEADER_ID,
            userId,
            { totalCostUsd, usage },
            { source: "chapter-pick", model },
            lease.delegationId === undefined
              ? undefined
              : { delegationId: lease.delegationId, callerUserId: lease.workspaceContextUserId },
          );
        } catch (err) {
          reportSilentFallback(err, { feature: "chapter-pick", op: "persistTurnCost", extra: { conversationId } });
        }
      }
      return result;
    },
    { resolveAuthMode: makeConversationAuthModeResolver(userId, conversationId) },
  ).catch((err: unknown) => notPicked(leaseFailure(err)));

  // `selectChapter` keeps its own time and gets a while to stop.
  let timer: ReturnType<typeof setTimeout> | undefined;
  const limit = new Promise<SelectChapterResult>((resolve) => {
    timer = setTimeout(() => {
      if (picking) {
        timer = setTimeout(() => resolve(notPicked("the pick did not stop")), STOP_GRACE_MS);
        return;
      }
      tooLate = true;
      resolve(notPicked("opening the key took too long"));
    }, timeoutMs);
  });
  try {
    return await Promise.race([pick, limit]);
  } finally {
    clearTimeout(timer);
  }
};
