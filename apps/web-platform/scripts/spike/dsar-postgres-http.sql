-- Installed only in the network-isolated ADR-028 fixture.
GRANT SELECT, UPDATE ON public.dsar_export_jobs TO service_role;

CREATE FUNCTION dsar_pointer_fixture.fence_legacy_updates() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.notice_snapshot_required AND current_user = 'service_role' THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'snapshot job requires the lifecycle boundary';
  END IF;
  RETURN NEW;
END
$$;

CREATE TRIGGER fence_legacy_updates
BEFORE UPDATE ON public.dsar_export_jobs
FOR EACH ROW EXECUTE FUNCTION dsar_pointer_fixture.fence_legacy_updates();
