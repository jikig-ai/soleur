-- Ref #11170. Slice A prerequisite only: restore the DSAR worker's non-secret
-- metadata projection after explicit Data API grants replace platform defaults.
-- Frozen migrations 165/175 remain unchanged. This grants neither native
-- checkpoint/attempt-key access nor direct nonce-issuance access. The request-time
-- rights snapshot and bounded nonce retention remain separate corrections.

DO $$
DECLARE
  relation_name text;
  column_names text;
BEGIN
  FOREACH relation_name IN ARRAY ARRAY[
    'agent_engine_attempts',
    'agent_engine_recovery_checkpoints',
    'codex_history_transfer_notice_issuances'
  ] LOOP
    IF to_regclass(format('public.%I', relation_name)) IS NULL THEN
      RAISE EXCEPTION 'Codex DSAR grant prerequisite missing: public.%', relation_name;
    END IF;
    SELECT string_agg(format('%I', a.attname), ', ' ORDER BY a.attnum)
      INTO column_names
      FROM pg_attribute AS a
      WHERE a.attrelid = to_regclass(format('public.%I', relation_name))
        AND a.attnum > 0 AND NOT a.attisdropped;
    IF column_names IS NULL THEN
      RAISE EXCEPTION 'Codex DSAR grant prerequisite has no columns: public.%', relation_name;
    END IF;
    EXECUTE format(
      'REVOKE ALL ON TABLE public.%I FROM PUBLIC, anon, authenticated, service_role',
      relation_name
    );
    -- Table-level REVOKE does not clear attacl. Remove every direct column
    -- privilege before adding the exact projection, including future columns.
    EXECUTE format(
      'REVOKE SELECT (%1$s), INSERT (%1$s), UPDATE (%1$s), REFERENCES (%1$s) ON TABLE public.%2$I FROM PUBLIC, anon, authenticated, service_role',
      column_names, relation_name
    );
  END LOOP;
END
$$;

GRANT SELECT (id, run_id, status, created_at, updated_at, terminal_at, accepted_at)
  ON TABLE public.agent_engine_attempts TO service_role;
GRANT SELECT (run_id, updated_at)
  ON TABLE public.agent_engine_recovery_checkpoints TO service_role;
