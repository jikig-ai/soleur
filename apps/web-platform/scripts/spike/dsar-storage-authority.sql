-- Disposable Storage fixture only. Model one ledger row per scoped object;
-- a Storage metadata write spends the authority only while it remains open.
CREATE SCHEMA dsar_fixture;
CREATE TABLE dsar_fixture.upload_attempts (
  object_name text PRIMARY KEY,
  closes_at timestamptz NOT NULL,
  revoked boolean NOT NULL DEFAULT false
);

CREATE FUNCTION dsar_fixture.fence_metadata_write() RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  attempt dsar_fixture.upload_attempts%ROWTYPE;
BEGIN
  IF NEW.bucket_id <> 'dsar-attempt-fixture' THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION 'fixture attempt object is immutable' USING ERRCODE = '42501';
  END IF;

  SELECT a.* INTO attempt
  FROM dsar_fixture.upload_attempts AS a
  WHERE a.object_name = NEW.name
  FOR UPDATE;
  IF NOT FOUND OR attempt.revoked OR attempt.closes_at <= clock_timestamp() THEN
    RAISE EXCEPTION 'fixture upload authority is closed' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION dsar_fixture.fence_metadata_write()
  FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER dsar_fixture_fence_metadata_write
  BEFORE INSERT OR UPDATE ON storage.objects
  FOR EACH ROW EXECUTE FUNCTION dsar_fixture.fence_metadata_write();
