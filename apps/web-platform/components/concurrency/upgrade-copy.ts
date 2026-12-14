import type { PlanTier } from "@/lib/types";

/**
 * Segment B beta concurrency-capacity copy (supersedes the retired public-tier
 * copy in knowledge-base/marketing/copy/2026-04-19-concurrency-enforcement-
 * conversation-slot.md per #14089 / 2026-12-14 CMO ruling).
 *
 * `cap` is the active-conversation count substituted into {N} at render.
 */
export interface DefaultStateCopy {
  title: string;
  subhead: string;
  primaryCtaLabel: string;
  /** Destination tier for the Stripe checkout. null = no self-serve checkout during beta. */
  targetTier: PlanTier | null;
  secondaryLink: { label: string; href: string } | null;
}

function betaCapacityCopy(cap: number): DefaultStateCopy {
  return {
    title:
      cap === 1
        ? "Your conversation is working."
        : cap === 2
          ? "Both conversations are working."
          : `All ${cap} of your conversations are working.`,
    subhead: `Your beta workspace currently runs up to ${cap} ${
      cap === 1 ? "conversation" : "conversations"
    } in parallel. Existing work will finish normally — if you need more parallel capacity, email our team and we'll adjust your quota.`,
    primaryCtaLabel: "Email us for more capacity",
    targetTier: null,
    secondaryLink: null,
  };
}

export function defaultStateCopyFor(tier: PlanTier, cap: number): DefaultStateCopy {
  switch (tier) {
    case "free":
    case "solo":
    case "startup":
    case "scale":
    case "enterprise":
      return betaCapacityCopy(cap);
    default: {
      // Exhaustive check: if PlanTier widens with a new variant, the
      // assignment to `never` fails at build time and forces this switch to
      // cover it explicitly — preventing silent `undefined` returns.
      const _exhaustive: never = tier;
      return _exhaustive;
    }
  }
}

export interface LoadingStateCopy {
  title: string;
  body: string;
}

export const LOADING_COPY: LoadingStateCopy = {
  title: "Opening checkout",
  body: "Spinning up a secure Stripe session. One moment.",
};

export interface ErrorStateCopy {
  title: string;
  body: string;
  primaryCtaLabel: string;
  secondaryLink: { label: string; href: string };
}

export const ERROR_COPY: ErrorStateCopy = {
  title: "Checkout didn't open.",
  body: "Something on our end got in the way. Try again, or reach out and we'll finish the update with you.",
  primaryCtaLabel: "Try again",
  secondaryLink: { label: "Email support", href: "mailto:hello@soleur.ai" },
};

export interface AdminOverrideCopy {
  title: string;
  subhead: string;
  primaryCtaLabel: string;
  primaryCtaHref: string;
  secondaryLink: { label: string; href: string };
}

export function adminOverrideCopy(cap: number): AdminOverrideCopy {
  return {
    title: `All ${cap} of your conversations are working.`,
    subhead:
      "You're on a custom parallel set by our team. If you need more room, reply to your last support thread and we'll raise it.",
    primaryCtaLabel: "Email support",
    primaryCtaHref: "mailto:hello@soleur.ai",
    secondaryLink: { label: "Dismiss", href: "#dismiss" },
  };
}

export interface BannerCopy {
  message: string;
  cta: { label: string; href: string } | null;
}

export const AT_CAPACITY_BANNER: BannerCopy = {
  message: "Active conversations are running at your workspace's parallel capacity.",
  cta: { label: "Billing settings", href: "/dashboard/settings/billing" },
};

export function downgradeBannerCopy(_newTier: PlanTier): BannerCopy {
  return {
    message:
      "Your parallel conversation capacity has been updated. Running conversations will finish; new ones start as soon as there's room.",
    cta: { label: "Billing settings", href: "/dashboard/settings/billing" },
  };
}
