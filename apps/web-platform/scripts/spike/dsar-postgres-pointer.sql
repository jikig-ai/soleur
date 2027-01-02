-- Disposable fixture only. The PostgreSQL owner reads files from its own
-- isolated data directory to verify the bytes at the publication boundary.
CREATE SCHEMA dsar_pointer_fixture;
REVOKE ALL ON SCHEMA dsar_pointer_fixture FROM PUBLIC, anon, authenticated, service_role;

CREATE TABLE dsar_pointer_fixture.attempts (
  id uuid PRIMARY KEY,
  job uuid NOT NULL,
  claim uuid NOT NULL,
  UNIQUE (job, claim)
);
CREATE TABLE dsar_pointer_fixture.pointers (
  job uuid PRIMARY KEY,
  attempt uuid NOT NULL UNIQUE REFERENCES dsar_pointer_fixture.attempts(id)
);

CREATE FUNCTION dsar_pointer_fixture.reserve(p_job uuid, p_claim uuid, p_attempt uuid)
RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE
  current_job public.dsar_export_jobs%ROWTYPE;
BEGIN
  SELECT j.* INTO current_job FROM public.dsar_export_jobs AS j WHERE j.id = p_job FOR UPDATE;
  IF NOT FOUND OR current_job.status <> 'running' OR current_job.user_id IS NULL
    OR current_job.claim_id IS DISTINCT FROM p_claim
    OR (current_job.claim_expires_at > clock_timestamp()) IS DISTINCT FROM true THEN
    RETURN false;
  END IF;
  INSERT INTO dsar_pointer_fixture.attempts(id, job, claim) VALUES (p_attempt, p_job, p_claim)
    ON CONFLICT (job, claim) DO NOTHING;
  RETURN EXISTS (
    SELECT FROM dsar_pointer_fixture.attempts AS a WHERE a.job = p_job AND a.claim = p_claim AND a.id = p_attempt
  );
END
$$;

CREATE FUNCTION dsar_pointer_fixture.publish_bytes(
  p_job uuid, p_claim uuid, p_attempt uuid, p_archive bytea
) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
  current_job public.dsar_export_jobs%ROWTYPE;
  archive_sha text := encode(sha256(p_archive), 'hex');
  archive_size bigint := octet_length(p_archive);
BEGIN
  SELECT j.* INTO current_job FROM public.dsar_export_jobs AS j WHERE j.id = p_job FOR UPDATE;
  IF NOT FOUND OR NOT current_job.notice_snapshot_required OR current_job.user_id IS NULL
    OR current_job.claim_id IS DISTINCT FROM p_claim OR (archive_size BETWEEN 1 AND 65536) IS DISTINCT FROM true
    OR NOT EXISTS (
      SELECT FROM dsar_pointer_fixture.attempts AS a
      WHERE a.id = p_attempt AND a.job = p_job AND a.claim = p_claim
    ) THEN
    RETURN NULL;
  END IF;
  IF current_job.status = 'completed'
    AND current_job.signed_url_expires_at > clock_timestamp()
    AND current_job.bundle_sha256 = archive_sha AND current_job.bundle_size_bytes = archive_size
    AND EXISTS (
      SELECT FROM dsar_pointer_fixture.pointers AS p WHERE p.job = p_job AND p.attempt = p_attempt
    ) THEN
    RETURN p_attempt;
  END IF;
  IF public.finish_dsar_export_claim(p_job, p_claim, NULL, archive_sha, archive_size) IS DISTINCT FROM true THEN
    RETURN NULL;
  END IF;
  INSERT INTO dsar_pointer_fixture.pointers(job, attempt) VALUES (p_job, p_attempt);
  RETURN p_attempt;
END
$$;

CREATE FUNCTION dsar_pointer_fixture.publish(
  p_job uuid, p_claim uuid, p_attempt uuid, p_sha text, p_bytes bigint
) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
  archive bytea := pg_read_binary_file('spool/' || p_attempt, 0, 65537, true);
BEGIN
  IF octet_length(archive) IS DISTINCT FROM p_bytes OR encode(sha256(archive), 'hex') IS DISTINCT FROM p_sha THEN
    RETURN NULL;
  END IF;
  RETURN dsar_pointer_fixture.publish_bytes(p_job, p_claim, p_attempt, archive);
END
$$;
