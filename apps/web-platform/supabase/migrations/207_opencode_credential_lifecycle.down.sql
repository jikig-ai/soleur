-- 207_opencode_credential_lifecycle.down.sql
-- Reverts migration 207 (T44/T45/T47a). Refuses while any version, lease, or lifecycle event row exists.

BEGIN;

SET LOCAL lock_timeout = '5s';

DO $$
DECLARE
  v_versions bigint := 0;
  v_leases bigint := 0;
  v_events bigint := 0;
BEGIN
  IF to_regclass('public.api_key_versions') IS NOT NULL THEN
    SELECT count(*) INTO v_versions FROM public.api_key_versions;
  END IF;
  IF to_regclass('public.api_key_leases') IS NOT NULL THEN
    SELECT count(*) INTO v_leases FROM public.api_key_leases;
  END IF;
  IF to_regclass('public.api_key_lifecycle_events') IS NOT NULL THEN
    SELECT count(*) INTO v_events FROM public.api_key_lifecycle_events;
  END IF;

  IF v_versions > 0 OR v_leases > 0 OR v_events > 0 THEN
    RAISE EXCEPTION '207 down refused: non-empty credential lifecycle history (versions=%, leases=%, events=%); rollback is flag-off, not destructive drop',
      v_versions, v_leases, v_events;
  END IF;
END $$;

DO $$
DECLARE
  v_versions bigint := 0;
  v_leases bigint := 0;
  v_events bigint := 0;
BEGIN
  IF to_regclass('public.api_key_lifecycle_events') IS NOT NULL THEN
    LOCK TABLE public.api_key_lifecycle_events IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_events FROM public.api_key_lifecycle_events;
  END IF;
  IF to_regclass('public.api_key_leases') IS NOT NULL THEN
    LOCK TABLE public.api_key_leases IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_leases FROM public.api_key_leases;
  END IF;
  IF to_regclass('public.api_key_versions') IS NOT NULL THEN
    LOCK TABLE public.api_key_versions IN ACCESS EXCLUSIVE MODE;
    SELECT count(*) INTO v_versions FROM public.api_key_versions;
  END IF;

  IF v_versions > 0 OR v_leases > 0 OR v_events > 0 THEN
    RAISE EXCEPTION '207 down refused: non-empty credential lifecycle history after lock (versions=%, leases=%, events=%)',
      v_versions, v_leases, v_events;
  END IF;
END $$;

DO $$
BEGIN
  IF to_regclass('public.api_key_lifecycle_events') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS api_key_lifecycle_events_worm ON public.api_key_lifecycle_events;
  END IF;
END $$;
DROP FUNCTION IF EXISTS public.anonymise_opencode_credential_lifecycle(uuid);
DROP FUNCTION IF EXISTS public.expire_opencode_credential_candidates();
DROP FUNCTION IF EXISTS public.revoke_opencode_credential_version(uuid, uuid, text, text, text);
DROP FUNCTION IF EXISTS public.promote_opencode_credential_version(uuid, integer, uuid, text, text);
DROP FUNCTION IF EXISTS public.store_opencode_credential_candidate(uuid, uuid, text, text, text, text, text, text);
DROP FUNCTION IF EXISTS public.mint_opencode_credential_candidate(uuid, uuid, uuid, uuid, text, text, text, text);
DROP FUNCTION IF EXISTS public.guard_api_key_lifecycle_events_worm();

-- Hottest-table-last drop order (api_key_versions references users/workspaces/organizations last).
DROP TABLE IF EXISTS public.api_key_lifecycle_events;
DROP TABLE IF EXISTS public.api_key_leases;
DROP TABLE IF EXISTS public.api_key_versions;

COMMIT;
