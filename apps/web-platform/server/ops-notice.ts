/**
 * Fixed-text operational notice emails routed through the shared Resend client
 * (`getResend()` in `@/server/notifications`) per AP-005 (email for ops, never
 * Discord). Kept separate from cron modules so importing this file pulls in
 * neither Inngest nor Octokit (ADR-345).
 *
 * SECURITY / GDPR: Notices carry ZERO applicant personal data. Resend is not a
 * recipient of applicant PII on this leg.
 */
import { getResend } from "@/server/notifications";

const DEFAULT_OPS_FROM = "Soleur Ops <ops@soleur.ai>";
const DEFAULT_OPS_TO = "ops@jikigai.com";
const OPS_NOTICE_TIMEOUT_MS = 5_000;

type OpsNoticeResult =
  | { ok: true }
  | { ok: false; code: string };

/**
 * Send a fixed-text alert telling the ops address that one new Beta Tester
 * application arrived in `public.beta_applications`. Bounded by
 * `OPS_NOTICE_TIMEOUT_MS` so a Resend stall never strands the applicant's 303
 * redirect. Never throws; returns `{ ok: false, code }` on misconfiguration,
 * timeout, or Resend failure.
 */
export async function sendBetaApplicationOpsNotice(
  timeoutMs: number = OPS_NOTICE_TIMEOUT_MS,
): Promise<OpsNoticeResult> {
  if (!process.env.RESEND_API_KEY?.trim()) {
    return { ok: false, code: "resend_unconfigured" };
  }

  const from = process.env.OPS_EMAIL_FROM?.trim() || DEFAULT_OPS_FROM;
  const to = process.env.OPS_EMAIL_TO?.trim() || DEFAULT_OPS_TO;

  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    const resend = getResend();
    const sendPromise = resend.emails
      .send({
        from,
        to: [to],
        subject: "1 new Beta Tester application",
        text: "1 new Beta Tester application has been submitted. Review it in Supabase Studio (public.beta_applications).",
      })
      .then((res): OpsNoticeResult => {
        if (res.error) {
          const code =
            typeof res.error.name === "string" && res.error.name.length > 0
              ? res.error.name
              : "resend_error";
          return { ok: false, code };
        }
        return { ok: true };
      })
      .catch((err: unknown): OpsNoticeResult => {
        const code =
          err !== null &&
          typeof err === "object" &&
          "name" in err &&
          typeof err.name === "string" &&
          err.name.length > 0
            ? err.name
            : "resend_throw";
        return { ok: false, code };
      });

    const timeoutPromise = new Promise<OpsNoticeResult>((resolve) => {
      timer = setTimeout(() => {
        resolve({ ok: false, code: "resend_timeout" });
      }, timeoutMs);
    });

    return await Promise.race([sendPromise, timeoutPromise]);
  } catch (err) {
    const code =
      err !== null &&
      typeof err === "object" &&
      "name" in err &&
      typeof err.name === "string" &&
      err.name.length > 0
        ? err.name
        : "resend_throw";
    return { ok: false, code };
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}
