"use client";

import { ReconnectNotice } from "@/components/repo/reconnect-notice";

interface KbReconnectBannerProps {
  /** Missing installation (`#4712`); takes precedence over `connectionNotEligible`. */
  needsReconnect: boolean;
  /** Unbound/not-eligible customer GitHub App installation (`#14429`). */
  connectionNotEligible: boolean;
  /** Client-side KB tree refresher invoked after missing-installation reconnect. */
  onReconnected: () => void;
}

/**
 * Shared KB reconnect banner wrapper enforcing `needsReconnect` precedence
 * across desktop, mobile, and full-width KB layouts (#4712, #14429).
 */
export function KbReconnectBanner({
  needsReconnect,
  connectionNotEligible,
  onReconnected,
}: KbReconnectBannerProps) {
  if (needsReconnect) {
    return (
      <div className="shrink-0 p-4">
        <ReconnectNotice variant="banner" onReconnected={onReconnected} />
      </div>
    );
  }
  if (connectionNotEligible) {
    return (
      <div className="shrink-0 p-4">
        <ReconnectNotice variant="banner" mode="not-eligible" />
      </div>
    );
  }
  return null;
}
