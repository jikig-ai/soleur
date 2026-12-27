import type { AttachmentRef } from "@/lib/types";
import { reportSilentFallback } from "@/lib/client-observability";

// Client module: report through the client shim, never `@/server/*` (pino would
// enter the browser bundle and trip the client/server boundary gate).

const FEATURE = "kb-chat";
const DEFAULT_DEADLINE_MS = 45_000;

export interface FirstRunLive {
  conversationId: string | null;
  connected: boolean;
  sessionConfirmed: boolean;
}

export interface FirstRunUploadOpts {
  signal?: AbortSignal;
  onUploaded?: (ref: AttachmentRef) => void;
  onSignedOut?: () => void;
}

export interface FirstRunSendDeps {
  msgParam: string | null;
  files: File[];
  /** The id the files are uploaded under (the pending/real conversation id). */
  conversationId: string | null;
  /** Read AFTER the upload: the socket may have dropped or re-minted its id. */
  getLive: () => FirstRunLive;
  upload: (
    files: File[],
    conversationId: string,
    opts?: FirstRunUploadOpts,
  ) => Promise<AttachmentRef[]>;
  /** `false` means the send was REFUSED (credential-blocked chat / socket not
   *  open) and nothing left the client. A refused send must not consume the
   *  `?msg=` message. Every caller (`sendMessage`, the test doubles) returns a
   *  boolean, so only an explicit `false` is a refusal. */
  send: (content: string, attachments?: AttachmentRef[]) => boolean;
  /** Called when the FINAL attempt is refused / dropped: the `?msg=` param is
   *  already stripped, so the caller must put `text` back where the user can see
   *  and resend it (the composer draft) and tell the user when attachments were
   *  dropped (`droppedAttachments` > 0; attachments cannot be restored).
   *  `text` is null for an attachments-only send. */
  onFinalRefusal?: (text: string | null, droppedAttachments: number) => void;
  /** True on the last allowed attempt: if the session still changed, fall back
   *  to sending the text alone on a live, confirmed socket instead of dropping
   *  the user's message (the URL param that carried it is already stripped). */
  final?: boolean;
  /** Upload deadline; neither the presign fetch nor the storage PUT has a timeout. */
  deadlineMs?: number;
}

/** The send was refused: keep the message for one re-arm. On `final` there is
 *  no re-arm and the `?msg=` param is already stripped, so mirror the loss and
 *  hand the text back to the caller instead of dropping it silently. */
function refused(d: FirstRunSendDeps, text: string | null): { sent: boolean; retry: boolean } {
  if (d.final !== true) return { sent: false, retry: true };
  reportSilentFallback(new Error("[kb-chat] first-run send refused on the final attempt"), {
    feature: FEATURE,
    op: "refused-final",
    extra: { hasText: Boolean(text), attempted: d.files.length },
  });
  if (text || d.files.length > 0) d.onFinalRefusal?.(text, d.files.length);
  return { sent: false, retry: false };
}

const TIMED_OUT = Symbol("first-run-upload-timeout");

/** Re-wrap with a sanitized message: upload errors can embed signed-URL tokens. */
function sanitized(stage: string, err: unknown): Error {
  const original = err instanceof Error ? err.message : String(err);
  return new Error(`[kb-chat] ${stage} (original message length ${original.length})`);
}

/**
 * First-run (Command Center) send: upload staged files FIRST, then send ONE
 * message carrying the text and the attachment refs. Never rejects. Returns
 * `retry: true` when the session went away during the upload so the caller can
 * re-arm once under the new session (never on a `final` attempt).
 *
 * On the upload deadline the batch is aborted and the files that already
 * finished are still sent with the text.
 */
export async function runFirstRunSend(
  d: FirstRunSendDeps,
): Promise<{ sent: boolean; retry: boolean }> {
  const { msgParam, files } = d;
  try {
    if (files.length === 0) {
      if (msgParam) {
        if (d.send(msgParam) === false) return refused(d, msgParam);
        return { sent: true, retry: false };
      }
      return { sent: false, retry: false };
    }

    const attempted = files.length;
    let uploaded: AttachmentRef[] = [];

    if (!d.conversationId) {
      // Caller waits for an id before passing files; defensive only.
      reportSilentFallback(new Error("[kb-chat] first-run send dropped (no conversation id)"), {
        feature: FEATURE,
        op: "first-run-send-dropped",
        extra: { attempted },
      });
      return { sent: false, retry: true };
    }

    const deadlineMs = d.deadlineMs ?? DEFAULT_DEADLINE_MS;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const convId = d.conversationId;
    const controller = new AbortController();
    // Refs are collected as each file finishes so a deadline or a mid-batch
    // throw does not discard the files that already made it to storage.
    const salvaged: AttachmentRef[] = [];
    let signedOut = false; // expected, so a file that is missing for that reason is not reported
    // async wrapper: a synchronous throw from `upload` becomes a rejection and
    // takes the all-failed path (text still sent) instead of the batch catch.
    const uploadPromise = (async () =>
      d.upload(files, convId, {
        signal: controller.signal,
        onUploaded: (ref) => {
          salvaged.push(ref);
        },
        onSignedOut: () => {
          signedOut = true;
        },
      }))();
    // A late rejection after the deadline must not surface as unhandled.
    uploadPromise.catch(() => {});
    const deadline = new Promise<typeof TIMED_OUT>((resolve) => {
      timer = setTimeout(() => resolve(TIMED_OUT), deadlineMs);
    });

    try {
      const raced = await Promise.race([uploadPromise, deadline]);
      if (raced === TIMED_OUT) {
        controller.abort();
        uploaded = [...salvaged];
        reportSilentFallback(new Error("[kb-chat] first-run upload timed out"), {
          feature: FEATURE,
          op: "first-run-upload-timeout",
          extra: { attempted, uploaded: uploaded.length, deadlineMs },
        });
      } else {
        uploaded = raced;
        if (signedOut) {
          // Nothing to report.
        } else if (uploaded.length === 0) {
          reportSilentFallback(new Error("[kb-chat] first-run upload failed (no file uploaded)"), {
            feature: FEATURE,
            op: "first-run-batch-failed",
            extra: { attempted, uploaded: 0 },
          });
        } else if (uploaded.length < attempted) {
          reportSilentFallback(new Error("[kb-chat] first-run upload partially failed"), {
            feature: FEATURE,
            op: "first-run-upload-partial",
            extra: { attempted, uploaded: uploaded.length },
          });
        }
      }
    } catch (err) {
      uploaded = [...salvaged];
      reportSilentFallback(sanitized("first-run upload failed", err), {
        feature: FEATURE,
        op: uploaded.length > 0 ? "first-run-upload-partial" : "first-run-batch-failed",
        extra: { attempted, uploaded: uploaded.length },
      });
    } finally {
      if (timer) clearTimeout(timer);
    }

    // Nothing to deliver: failure already captured, do not re-arm.
    if (uploaded.length === 0 && !msgParam) return { sent: false, retry: false };

    // Re-read live state AFTER the upload. `connected` + unchanged id alone is
    // not enough: a reconnect resets `sessionConfirmed` but leaves the old id
    // until the next session_started, and the refs carry the old id prefix.
    const live = d.getLive();
    const ready =
      live.connected && live.sessionConfirmed && live.conversationId === d.conversationId;
    if (!ready) {
      reportSilentFallback(new Error("[kb-chat] first-run send dropped (session changed)"), {
        feature: FEATURE,
        op: "first-run-send-dropped",
        extra: {
          attempted,
          uploaded: uploaded.length,
          connected: live.connected,
          sessionConfirmed: live.sessionConfirmed,
          idChanged: live.conversationId !== d.conversationId,
          final: d.final === true,
        },
      });
      if (!d.final) return { sent: false, retry: true };
      // Retry budget exhausted: the refs are bound to a dead session id and are
      // dropped (captured above), but the typed text is not. Only ever into a
      // live, confirmed socket; never into a dead one.
      if (msgParam && live.connected && live.sessionConfirmed) {
        if (d.send(msgParam) === false) return refused(d, msgParam);
        return { sent: true, retry: false };
      }
      // No live socket to send into (or nothing but attachments): the message and
      // the attachments are lost, so hand them back like any other final refusal.
      return refused(d, msgParam);
    }

    let accepted = true;
    if (uploaded.length > 0) {
      accepted = d.send(msgParam ?? "", uploaded);
    } else if (msgParam) {
      accepted = d.send(msgParam);
    }
    if (accepted === false) return refused(d, msgParam);
    return { sent: true, retry: false };
  } catch (err) {
    reportSilentFallback(sanitized("first-run batch failed", err), {
      feature: FEATURE,
      op: "first-run-batch-failed",
      extra: { attempted: files.length, stage: "batch" },
    });
    return { sent: false, retry: false };
  }
}
