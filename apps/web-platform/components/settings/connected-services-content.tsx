"use client";

import { useState } from "react";
import { Button } from "@/components/ui/button";
import { usePendingAction } from "@/hooks/use-pending-action";
import {
  PROVIDER_CONFIG,
  CONNECTED_SERVICES_UI_PROVIDERS,
} from "@/server/providers";
import type { Provider } from "@/lib/types";

interface ServiceRow {
  provider: string;
  is_valid: boolean;
  validated_at: string | null;
  updated_at: string | null;
}

interface Props {
  initialServices: ServiceRow[];
}

const CATEGORY_LABELS: Record<string, string> = {
  llm: "LLM Providers",
  infrastructure: "Infrastructure",
  social: "Social",
};

const CATEGORY_ORDER = ["llm", "infrastructure", "social"] as const;

function formatDate(iso: string | null): string {
  if (!iso) return "";
  return new Date(iso).toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    year: "numeric",
  });
}

function ProviderCard({
  provider,
  connected,
  validatedAt,
  onConnect,
  onRemove,
}: {
  provider: Provider;
  connected: boolean;
  validatedAt: string | null;
  onConnect: (provider: Provider, token: string) => Promise<{ valid: boolean; error?: string }>;
  onRemove: (provider: Provider) => Promise<void>;
}) {
  const config = PROVIDER_CONFIG[provider];
  const [expanded, setExpanded] = useState(false);
  const [token, setToken] = useState("");
  const [error, setError] = useState("");
  // New error surface (#9053): a failed remove was silently swallowed by the
  // parent — the row stayed connected-looking with no signal.
  const [removeError, setRemoveError] = useState("");

  // Independent controls → one hook each (connect + remove).
  // Both asyncFns never throw; failures land on their local error surfaces.
  const { run: runConnect, pending: loading } = usePendingAction(async () => {
    if (!token.trim()) return;
    setError("");
    try {
      const result = await onConnect(provider, token.trim());
      if (result.valid) {
        setExpanded(false);
        setToken("");
      } else {
        setError(result.error ?? "Token validation failed. Please check and try again.");
      }
    } catch {
      setError("Something went wrong. Please check your connection and try again.");
    }
  });

  const { run: handleRemove, pending: removing } = usePendingAction(async () => {
    setRemoveError("");
    try {
      await onRemove(provider);
    } catch {
      setRemoveError("Couldn't remove the token. Please try again.");
    }
  });

  const handleSubmit = () => runConnect();

  return (
    <div
      className={`rounded-lg border p-4 transition-colors ${
        expanded
          ? error
            ? "border-red-900/50"
            : "border-amber-600/50"
          : "border-soleur-border-default"
      }`}
    >
      <div className="flex items-center justify-between gap-3">
        <div className="flex min-w-0 items-center gap-3">
          <div
            className={`h-2 w-2 shrink-0 rounded-full ${
              connected ? "bg-green-400" : "bg-soleur-bg-surface-2"
            }`}
          />
          <div className="min-w-0">
            <span className="text-sm font-medium text-soleur-text-primary">{config.label}</span>
            {connected && validatedAt && (
              <span className="ml-2 text-xs text-soleur-text-muted">
                Connected {formatDate(validatedAt)}
              </span>
            )}
          </div>
        </div>
        <div className="flex shrink-0 items-center gap-2">
          {connected ? (
            <>
              <Button
                variant="outlined"
                onClick={() => setExpanded(!expanded)}
                className="text-xs text-soleur-text-secondary hover:text-soleur-text-primary"
              >
                Rotate
              </Button>
              <Button
                variant="danger"
                onClick={handleRemove}
                disabled={removing}
                loading={removing}
                loadingLabel="Removing"
                className="text-xs"
              >
                Remove
              </Button>
            </>
          ) : (
            <Button
              variant="gold"
              onClick={() => setExpanded(!expanded)}
              className="text-xs"
            >
              {expanded ? "Cancel" : "Connect"}
            </Button>
          )}
        </div>
      </div>

      {removeError && (
        <p className="mt-2 text-sm text-red-400" role="alert">
          {removeError}
        </p>
      )}

      {expanded && (
        <div className="mt-4 space-y-3">
          <div>
            <label
              htmlFor={`token-${provider}`}
              className="mb-1 block text-xs font-medium text-soleur-text-secondary"
            >
              API Token
            </label>
            <input
              id={`token-${provider}`}
              type="password"
              value={token}
              onChange={(e) => setToken(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === "Enter") handleSubmit();
              }}
              placeholder={`Paste your ${config.label} API token`}
              className={`w-full rounded-lg border bg-soleur-bg-surface-1 px-3 py-2 text-sm text-soleur-text-primary placeholder:text-soleur-text-muted focus:ring-1 ${
                error
                  ? "border-red-800 focus:border-red-600 focus:ring-red-600"
                  : "border-soleur-border-default focus:border-soleur-border-emphasized focus:ring-soleur-border-emphasized"
              }`}
            />
          </div>
          {error && (
            <p className="text-sm text-red-400" role="alert">
              {error}
            </p>
          )}
          <div className="flex items-center justify-between">
            <p className="text-xs text-soleur-text-muted">
              Token will be encrypted at rest and validated before saving.
            </p>
            <Button
              variant="gold"
              onClick={handleSubmit}
              disabled={loading || !token.trim()}
              loading={loading}
              loadingLabel="Validating"
            >
              Save
            </Button>
          </div>
        </div>
      )}
    </div>
  );
}

export function ConnectedServicesContent({ initialServices }: Props) {
  const [services, setServices] = useState<ServiceRow[]>(initialServices);

  const visibleProviders = new Set<Provider>(CONNECTED_SERVICES_UI_PROVIDERS);
  const connectedMap = new Map(
    services
      .filter((s) => visibleProviders.has(s.provider as Provider))
      .map((s) => [s.provider, s]),
  );

  const handleConnect = async (
    provider: Provider,
    token: string,
  ): Promise<{ valid: boolean; error?: string }> => {
    const res = await fetch("/api/services", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ provider, token }),
    });
    const data = await res.json();
    if (!res.ok) return { valid: false, error: data.error };
    if (!data.valid) return { valid: false, error: data.error };

    // Refresh service list
    const listRes = await fetch("/api/services");
    const listData = await listRes.json();
    if (listRes.ok) setServices(listData.services ?? []);
    return { valid: true };
  };

  const handleRemove = async (provider: Provider) => {
    const res = await fetch("/api/services", {
      method: "DELETE",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ provider }),
    });
    if (!res.ok) {
      // #9053: non-OK used to resolve silently — the row stayed connected-
      // looking with zero signal. Throw so the card's removeError surfaces it.
      throw new Error(`remove failed (${res.status})`);
    }
    setServices((prev) => prev.filter((s) => s.provider !== provider));
  };

  // Group providers by category
  const grouped = new Map<string, Provider[]>();
  for (const provider of CONNECTED_SERVICES_UI_PROVIDERS) {
    const config = PROVIDER_CONFIG[provider];
    const list = grouped.get(config.category) ?? [];
    list.push(provider);
    grouped.set(config.category, list);
  }

  return (
    <div className="space-y-10">
      <div>
        <h1 className="text-2xl font-bold text-soleur-text-primary">Connected Services</h1>
        <p className="mt-1 text-sm text-soleur-text-secondary">
          Manage API tokens for third-party services. Tokens are encrypted with
          AES-256-GCM. Your agent sessions can use them; while a session&apos;s
          Agent web access is running, the commands it runs can&apos;t. Web
          conversations don&apos;t use a GitHub token stored here. If you stored
          one, you can remove it here, and revoke it on GitHub to cancel it.
        </p>
        <p
          className="mt-3 max-w-3xl rounded-lg border border-amber-600/40 bg-amber-950/20 p-3 text-xs leading-5 text-amber-100"
          role="note"
          data-testid="user-provider-disclosure"
        >
          These are your provider credentials. Requests use your provider account and are subject
          to its retention, region, and account terms. Soleur-managed provider credentials are
          restricted. Only connect an account you are authorized to use for the workspace data
          you submit.
        </p>
      </div>

      {CATEGORY_ORDER.map((category) => {
        const providers = grouped.get(category);
        if (!providers?.length) return null;

        return (
          <section
            key={category}
            className="rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1/50 p-6"
          >
            <h2 className="mb-4 text-lg font-semibold text-soleur-text-primary">
              {CATEGORY_LABELS[category]}
            </h2>
            <div className="space-y-3">
              {providers.map((provider) => {
                const service = connectedMap.get(provider);
                return (
                  <ProviderCard
                    key={provider}
                    provider={provider}
                    connected={!!service?.is_valid}
                    validatedAt={service?.validated_at ?? null}
                    onConnect={handleConnect}
                    onRemove={handleRemove}
                  />
                );
              })}
            </div>
          </section>
        );
      })}
    </div>
  );
}
