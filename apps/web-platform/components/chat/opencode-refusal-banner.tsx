"use client";

import { ErrorCard } from "@/components/ui/error-card";
import type { OpencodeRefusalErrorCode } from "@/lib/types";

interface OpencodeRefusalBannerProps {
  errorCode: OpencodeRefusalErrorCode;
  message: string;
  onDismiss?: () => void;
}

function getRefusalTitle(errorCode: OpencodeRefusalErrorCode): string {
  switch (errorCode) {
    case "opencode_unavailable":
      return "Execution currently unavailable";
    case "opencode_credential_rejected":
      return "OpenRouter key rejected";
    case "opencode_route_mismatch":
      return "Route or residency check blocked this run";
    case "opencode_lifecycle_incomplete":
      return "Credential update status could not be confirmed";
    case "opencode_safety_check_unavailable":
      return "Safety check unavailable";
    case "opencode_byok_cap_exceeded":
      return "Monthly spend limit or provider credit reached";
    case "opencode_unknown_exposure":
      return "New requests paused pending spend reconciliation";
    default: {
      const _exhaustive: never = errorCode;
      void _exhaustive;
      return "Request blocked";
    }
  }
}

export function OpencodeRefusalBanner({
  errorCode,
  message,
  onDismiss,
}: OpencodeRefusalBannerProps) {
  return (
    <div data-testid={`opencode-refusal-${errorCode}`} className="text-soleur-text-primary">
      <ErrorCard
        title={getRefusalTitle(errorCode)}
        message={message}
        action={{
          label: "View status",
          href: "/dashboard/settings/services",
        }}
        onDismiss={onDismiss}
      />
    </div>
  );
}
