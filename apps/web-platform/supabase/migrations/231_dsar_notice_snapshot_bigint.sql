-- Ref #11170. Preserve the exact generation when the archive consumer
-- decodes a claim-bound projection through PostgREST.

CREATE OR REPLACE FUNCTION public.read_dsar_notice_snapshot(
  p_job_id uuid, p_user_id uuid, p_workspace_id uuid, p_claim_id uuid
) RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT (
    -- JSONB retains the exact bigint. Use decimal strings where a JSON
    -- number would lose precision in the archive consumer.
    SELECT coalesce(jsonb_agg(
      CASE WHEN (n.notice->>'auth_mode_generation')::bigint > 9007199254740991
        THEN jsonb_set(n.notice, '{auth_mode_generation}', to_jsonb(n.notice->>'auth_mode_generation'))
        ELSE n.notice
      END ORDER BY n.ordinality
    ), '[]'::jsonb)
    FROM jsonb_array_elements(s.notice_rows) WITH ORDINALITY AS n(notice, ordinality)
  )
  FROM public.dsar_notice_snapshots AS s
  JOIN public.dsar_export_jobs AS j
    ON j.id = s.job_id AND j.user_id = s.user_id AND j.workspace_id = s.workspace_id
  WHERE j.id = p_job_id AND j.user_id = p_user_id AND j.workspace_id = p_workspace_id
    AND j.notice_snapshot_required AND j.status = 'running' AND j.claim_id = p_claim_id
    AND j.claim_expires_at > clock_timestamp();
$$;

REVOKE ALL ON FUNCTION public.read_dsar_notice_snapshot(uuid, uuid, uuid, uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.read_dsar_notice_snapshot(uuid, uuid, uuid, uuid)
  TO service_role;
