import { NextResponse } from "next/server";
import * as Sentry from "@sentry/nextjs";
import logger from "@/server/logger";
import { createServiceClient } from "@/lib/supabase/server";
import {
  MAX_WEBHOOK_BODY_BYTES,
  readBoundedBody,
  verifyWebhookSignature,
} from "@/server/webhooks/verify-signature";
import {
  CUSTOMER_GITHUB_EVENT_TABLE,
  dispatchCustomerEvent,
  ownerIdForDelivery,
  type CustomerWebhookBody,
} from "@/server/webhooks/github-customer-pipeline";
import {
  assertCustomerInstallationBound,
  isAllowedCustomerInstallationAccount,
} from "@/server/github/customer-bindings";
import { isInstallationNotBoundError } from "@/server/github/installation-errors";

const BAD_SIGNATURE_FINGERPRINT = ["github-webhook", "signature"];

function secretMissingResponse(): NextResponse {
  logger.error(
    { feature: "github-webhook", appKind: "customer" },
    "CUSTOMER_GITHUB_APP_WEBHOOK_SECRET unset — fail-closed 500",
  );
  Sentry.captureMessage("Customer GitHub webhook secret unset", {
    level: "error",
    tags: { feature: "github-webhook", op: "secret", appKind: "customer" },
  });
  return NextResponse.json({ error: "Server misconfigured" }, { status: 500 });
}

export async function POST(request: Request) {
  const bounded = await readBoundedBody(request, MAX_WEBHOOK_BODY_BYTES);
  if (!bounded.ok) {
    return bounded.reason === "too_large"
      ? NextResponse.json({ error: "Payload too large" }, { status: 413 })
      : NextResponse.json({ error: "Malformed body" }, { status: 400 });
  }
  const rawBody = bounded.body;
  const signatureHeader = request.headers.get("x-hub-signature-256");
  const deliveryId = request.headers.get("x-github-delivery");
  const githubEvent = request.headers.get("x-github-event");

  const customerSecret = process.env.CUSTOMER_GITHUB_APP_WEBHOOK_SECRET;
  if (!customerSecret) return secretMissingResponse();

  const opsSecret = process.env.GITHUB_APP_WEBHOOK_SECRET;
  if (opsSecret && customerSecret === opsSecret) {
    logger.error(
      { feature: "github-webhook", appKind: "customer" },
      "Customer and ops webhook secrets are equal — fail-closed 500",
    );
    Sentry.captureMessage("Customer and ops webhook secrets are equal", {
      level: "error",
      tags: { feature: "github-webhook", op: "secret", appKind: "customer" },
    });
    return NextResponse.json({ error: "Server misconfigured" }, { status: 500 });
  }

  if (!verifyWebhookSignature(rawBody, signatureHeader, customerSecret)) {
    logger.error(
      { feature: "github-webhook", appKind: "customer", deliveryId },
      "Customer GitHub webhook signature verification failed",
    );
    Sentry.captureMessage("Customer GitHub webhook signature verification failed", {
      level: "error",
      tags: { feature: "github-webhook", op: "signature", appKind: "customer" },
      extra: { deliveryId },
      fingerprint: BAD_SIGNATURE_FINGERPRINT,
    });
    return NextResponse.json({ error: "Invalid signature" }, { status: 401 });
  }

  if (!deliveryId) {
    return NextResponse.json({ error: "Missing x-github-delivery" }, { status: 400 });
  }
  if (!githubEvent) {
    return NextResponse.json({ error: "Missing x-github-event" }, { status: 400 });
  }

  const rawBodyText = rawBody.toString("utf8");
  let body: CustomerWebhookBody;
  try {
    const parsed: unknown = JSON.parse(rawBodyText);
    if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) {
      return NextResponse.json({ error: "Malformed body" }, { status: 400 });
    }
    body = parsed as CustomerWebhookBody;
  } catch (err) {
    logger.error({ err, deliveryId }, "Customer GitHub webhook: body is not valid JSON");
    return NextResponse.json({ error: "Malformed body" }, { status: 400 });
  }

  // Event filtering precedes owner and binding lookups, and especially every
  // service-client/DB access. Unsupported ops-only events cost no GitHub call.
  if (!Object.prototype.hasOwnProperty.call(CUSTOMER_GITHUB_EVENT_TABLE, githubEvent)) {
    logger.info(
      { githubEvent, deliveryId },
      "Customer GitHub webhook: unsupported event — ignoring",
    );
    return NextResponse.json({ received: true });
  }

  const installationId = body.installation?.id;
  if (typeof installationId !== "number") {
    logger.warn(
      { deliveryId, githubEvent },
      "Customer GitHub webhook: no installation.id in payload — ignoring",
    );
    return NextResponse.json({ received: true });
  }

  const ownerId = ownerIdForDelivery(body);
  if (
    ownerId === null ||
    !isAllowedCustomerInstallationAccount(ownerId, installationId)
  ) {
    logger.info(
      { deliveryId, githubEvent, installationId, reason: "installation_not_bound" },
      "Customer GitHub webhook: owner pre-filter declined delivery",
    );
    return NextResponse.json({ received: true });
  }

  try {
    await assertCustomerInstallationBound(installationId);
  } catch (err) {
    if (!isInstallationNotBoundError(err)) throw err;
    // Deliberately no account login, repository name, owner payload, or body.
    logger.info(
      { deliveryId, githubEvent, installationId, reason: err.code },
      "Customer GitHub webhook: installation not bound — dropping",
    );
    return NextResponse.json({ received: true });
  }

  const supabase = createServiceClient();
  return dispatchCustomerEvent({
    supabase,
    rawBody: rawBodyText,
    deliveryId,
    githubEvent,
    installationId,
    body,
  });
}
