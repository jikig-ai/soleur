-- Reverts 195: drop the six RPCs, then the three tables. REFUSES while any request row is open:
-- dropping an open request discards the only durable record of owed Art. 17 erasures on a peer host.
DO $$
BEGIN
  IF to_regclass('public.workspace_tree_erasure_requests') IS NOT NULL
     AND EXISTS (SELECT 1 FROM public.workspace_tree_erasure_requests) THEN
    RAISE EXCEPTION 'Refusing to drop workspace_tree_erasure_requests: it holds open erasure requests. Finalize or export them first.';
  END IF;
END $$;

DROP FUNCTION IF EXISTS public.workspace_tree_erasure_open_ages(text[], int);
DROP FUNCTION IF EXISTS public.workspace_tree_erasure_owner_gone(uuid);
DROP FUNCTION IF EXISTS public.finalize_workspace_tree_erasure(text[]);
DROP FUNCTION IF EXISTS public.mark_workspace_tree_erasure_done(uuid, text);
DROP FUNCTION IF EXISTS public.list_workspace_tree_erasure_open(text, int);
DROP FUNCTION IF EXISTS public.record_workspace_tree_erasure_request(uuid);
DROP INDEX IF EXISTS public.workspace_tree_erasure_requests_requested_at_idx;
DROP TABLE IF EXISTS public.workspace_tree_erasure_counts;
DROP TABLE IF EXISTS public.workspace_tree_erasure_done;
DROP TABLE IF EXISTS public.workspace_tree_erasure_requests;
