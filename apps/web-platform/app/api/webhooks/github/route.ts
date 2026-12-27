import { NextResponse } from "next/server";
import * as Sentry from "@sentry/nextjs";
import logger from "@/server/logger";
import {
  MAX_WEBHOOK_BODY_BYTES,
  readBoundedBody,
  verifyWebhookSignature,
} from "@/server/webhooks/verify-signature";

// The ops App no longer dispatches deliveries. Authenticate the exact bytes,
// then acknowledge and drop without requiring delivery/event headers, parsing
// payloads, or touching customer pipeline state. Customer ingress is separate.
export async function POST(request: Request) {
  const result = await readBoundedBody(request, MAX_WEBHOOK_BODY_BYTES);
  if (!result.ok) {
    if (result.reason === "too_large") {
      return NextResponse.json({ error: "Payload too large" }, { status: 413 });
    }
    return NextResponse.json(
      { error: "Unable to read request body" },
      { status: 400 },
    );
  }

  const secret = process.env.GITHUB_APP_WEBHOOK_SECRET;
  if (!secret) {
    logger.error(
      { feature: "github-webhook", appKind: "ops" },
      "GITHUB_APP_WEBHOOK_SECRET unset — fail-closed 500",
    );
    Sentry.captureMessage("GitHub webhook secret unset", {
      level: "error",
      tags: { feature: "github-webhook", appKind: "ops", op: "secret" },
    });
    return NextResponse.json({ error: "Server misconfigured" }, { status: 500 });
  }

  const signatureHeader = request.headers.get("x-hub-signature-256");
  if (!verifyWebhookSignature(result.body, signatureHeader, secret)) {
    logger.error(
      { feature: "github-webhook", appKind: "ops" },
      "GitHub webhook signature verification failed",
    );
    Sentry.captureMessage("GitHub webhook signature verification failed", {
      level: "error",
      tags: { feature: "github-webhook", appKind: "ops", op: "signature" },
      fingerprint: ["github-webhook", "signature"],
    });
    return NextResponse.json({ error: "Invalid signature" }, { status: 401 });
  }

  return NextResponse.json({ received: true });
}
