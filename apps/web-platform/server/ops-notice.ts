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

export type OpsNoticeResult =
  | { ok: true }
  | { ok: false; code: string };

/**
 * Send a fixed-text alert telling the ops address that one new Beta Tester
 * application arrived in `public.beta_applications`. Never throws; returns
 * `{ ok: false, code }` on misconfiguration or Resend failure so callers can
 * mirror the error code without failing the applicant's 303 redirect.
 */
export async function sendBetaApplicationOpsNotice(): Promise<OpsNoticeResult> {
  if (!process.env.RESEND_API_KEY) {
    return { ok: false, code: "resend_unconfigured" };
  }

  const from = process.env.OPS_EMAIL_FROM ?? DEFAULT_OPS_FROM;
  const to = process.env.OPS_EMAIL_TO ?? DEFAULT_OPS_TO;

  try {
    const resend = getResend();
    const { error } = await resend.emails.send({
      from,
      to: [to],
      subject: "1 new Beta Tester application",
      text: "1 new Beta Tester application has been submitted. Review it in Supabase Studio (public.beta_applications).",
    });

    if (error) {
      const name =
        typeof (error as { name?: unknown }).name === "string"
          ? (error as { name: string }).name
          : "resend_error";
      return { ok: false, code: name };
    }

    return { ok: true };
  } catch (err) {
    const code =
      err && typeof err === "object" && "name" in err && typeof (err as { name?: unknown }).name === "string"
        ? (err as { name: string }).name
        : "resend_throw";
    return { ok: false, code };
  }
}
