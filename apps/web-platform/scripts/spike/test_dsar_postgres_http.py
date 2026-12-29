"""Disposable ADR-028 HTTP and PostgreSQL lifecycle acceptance test."""

from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from shutil import copytree
from signal import SIGTERM, getsignal, raise_signal
import tempfile
import unittest
from urllib.error import HTTPError
from urllib.request import ProxyHandler, Request, build_opener
from unittest.mock import patch
from uuid import uuid4
from zipfile import ZipFile

from dsar_attempt_store import AttemptStore, Refused
from dsar_postgres_http import Lifecycle, SUBJECT, WORKSPACE, OTHER, TEAM, uid

NOTICE_PATH = "tables/codex_history_transfer_notice_issuances.json"


class PostgresHttpTest(unittest.TestCase):
    def request(self, method, path, token="original"):
        headers = {"Authorization": f"Bearer {token}"}
        try:
            with build_opener(ProxyHandler({})).open(Request(self.url + path, method=method, headers=headers), timeout=10) as response:
                return response.status, response.read()
        except HTTPError as error:
            with error:
                return error.code, error.read()

    def admit(self, token="original"):
        code, body = self.request("POST", "/requests", token)
        self.assertEqual(code, 202, body)
        return json.loads(body)["id"]

    def test_legacy_and_snapshot_claims_are_separate(self):
        with tempfile.TemporaryDirectory(prefix="dsar-rollout-claim-") as scratch:
            with Lifecycle(Path(scratch)) as app:
                legacy = app.seed_legacy()
                self.assertIsNone(app.new_claim(str(uuid4())))
                self.assertEqual(app.legacy_claim(), legacy)

    def test_later_web_admission_cannot_reconstruct_the_mailbox_projection(self):
        with tempfile.TemporaryDirectory(prefix="dsar-mailbox-gap-") as scratch:
            with Lifecycle(Path(scratch)) as app:
                self.url = app.url
                retained_at_receipt = app.query(f"""
                    SELECT conversation_id FROM public.codex_history_transfer_notice_issuances
                    WHERE member_user_id = {uid(SUBJECT)};
                """)
                self.assertIsNotNone(retained_at_receipt)
                mailbox_receipt = app.query("SELECT clock_timestamp();")

                new_notice = str(uuid4())
                app.query(f"""
                    DELETE FROM public.codex_history_transfer_notice_issuances
                    WHERE conversation_id = {uid(retained_at_receipt)};
                    INSERT INTO public.codex_history_transfer_notice_issuances VALUES (
                        {uid(new_notice)}, {uid(TEAM)}, {uid(SUBJECT)}, 2,
                        now(), repeat('c', 64), NULL, clock_timestamp()
                    );
                """)

                job = self.admit()
                claim = str(uuid4())
                self.assertEqual(app.new_claim(claim), job)
                snapshot = json.loads(app.query(f"""
                    SELECT public.read_dsar_notice_snapshot(
                        {uid(job)}, {uid(SUBJECT)}, {uid(WORKSPACE)}, {uid(claim)}
                    );
                """, role="service_role"))
                self.assertEqual([row["conversation_id"] for row in snapshot], [new_notice])
                self.assertEqual(app.query(f"""
                    SELECT j.requested_at > '{mailbox_receipt}'::timestamptz
                       AND (s.notice_rows->0->>'issued_at')::timestamptz > '{mailbox_receipt}'::timestamptz
                    FROM public.dsar_export_jobs AS j
                    JOIN public.dsar_notice_snapshots AS s ON s.job_id = j.id
                    WHERE j.id = {uid(job)};
                """), "t")

    def test_legacy_updates_cannot_cross_rollout_fence(self):
        with tempfile.TemporaryDirectory(prefix="dsar-rollout-sweep-") as scratch:
            with Lifecycle(Path(scratch)) as app:
                self.url = app.url
                legacy = app.seed_legacy()
                snapshot = self.admit()
                self.assertEqual(app.legacy_claim(), legacy)
                self.assertEqual(app.new_claim(str(uuid4())), snapshot)
                self.assertTrue(app.legacy_reset_denied(snapshot))
                self.assertEqual(app.job(snapshot)["status"], "running")
                reset = app.query("""
                    UPDATE public.dsar_export_jobs SET status = 'pending', started_at = NULL
                    WHERE status = 'running' AND NOT notice_snapshot_required RETURNING id;
                """, role="service_role")
                self.assertEqual(reset, legacy)
                self.assertEqual(app.job(snapshot)["status"], "running")
                self.assertEqual(app.query("""
                    SELECT has_table_privilege('service_role', 'public.dsar_export_jobs', 'TRUNCATE');
                """), "f")
                app.query("UPDATE public.dsar_export_jobs SET status = 'completed', signed_url_expires_at = now() - interval '1 second';")
                self.assertTrue(app.legacy_delete_denied(snapshot))
                app.legacy_sweep()
                self.assertEqual(app.job(legacy)["status"], "expired")
                self.assertEqual(app.job(snapshot)["status"], "completed")

    def test_worker_sigterm_finishes_active_claim_and_restart_takes_pending_job(self):
        with tempfile.TemporaryDirectory(prefix="dsar-worker-stop-") as scratch:
            with Lifecycle(Path(scratch)) as app:
                self.url = app.url
                first = self.admit()
                app.elapse_admission_limit()
                second = self.admit()
                previous_handler = getsignal(SIGTERM)
                write_claimed = app.write_claimed

                def stop_during_first_claim(job, claim):
                    self.assertEqual(job, first)
                    self.assertEqual(app.job(first)["status"], "running")
                    self.assertEqual(app.job(second)["status"], "pending")
                    self.assertIsNot(getsignal(SIGTERM), previous_handler)
                    raise_signal(SIGTERM)
                    return write_claimed(job, claim)

                with patch.object(app, "write_claimed", side_effect=stop_during_first_claim):
                    app.run_worker_until_sigterm()
                self.assertIs(getsignal(SIGTERM), previous_handler)
                self.assertEqual(app.job(first)["status"], "completed")
                self.assertFalse(app.has_snapshot(first))
                self.assertEqual(app.job(second)["status"], "pending")
                self.assertIsNone(app.job(second)["claim_id"])
                self.assertTrue(app.has_snapshot(second))

                def stop_on_restarted_claim(job, claim):
                    self.assertEqual(job, second)
                    self.assertIsNot(getsignal(SIGTERM), previous_handler)
                    raise_signal(SIGTERM)
                    return write_claimed(job, claim)

                with patch.object(app, "write_claimed", side_effect=stop_on_restarted_claim):
                    app.run_worker_until_sigterm()
                self.assertIs(getsignal(SIGTERM), previous_handler)
                self.assertEqual(self.request("GET", f"/jobs/{first}/download")[0], 200)
                self.assertEqual(self.request("GET", f"/jobs/{second}/download")[0], 200)

    def test_worker_missing_snapshot_creates_no_attempt(self):
        with tempfile.TemporaryDirectory(prefix="dsar-worker-missing-snapshot-") as scratch:
            with Lifecycle(Path(scratch)) as app:
                self.url = app.url
                job = self.admit()
                app.query(f"DELETE FROM public.dsar_notice_snapshots WHERE job_id = {uid(job)};")
                previous_handler = getsignal(SIGTERM)

                with self.assertRaisesRegex(Refused, "DSAR notice snapshot unavailable"):
                    app.run_worker_until_sigterm()

                self.assertIs(getsignal(SIGTERM), previous_handler)
                self.assertEqual(app.job(job)["status"], "running")
                self.assertIsNotNone(app.job(job)["claim_expires_at"])
                self.assertEqual(app.query(f"""
                    SELECT count(*) FROM dsar_pointer_fixture.attempts WHERE job = {uid(job)};
                """), "0")
                self.assertEqual(list(app.volume.iterdir()), [])
                self.assertEqual(self.request("GET", f"/jobs/{job}/download")[0], 410)

    def test_erasure_before_publication_refuses_sealed_archive(self):
        with tempfile.TemporaryDirectory(prefix="dsar-worker-erasure-") as scratch:
            with Lifecycle(Path(scratch)) as app:
                self.url = app.url
                job = self.admit()
                claim, attempt, content = app.write_one()
                self.assertTrue(app.has_snapshot(job))
                self.assertEqual(app.store.state(attempt), "sealed")

                self.assertEqual(self.request("DELETE", "/account")[0], 204)
                self.assertIsNone(app.publish(job, claim, attempt, content))
                self.assertFalse(app.has_snapshot(job))
                self.assertIsNone(app.job(job)["user_id"])
                self.assertEqual(app.store.state(attempt), "cleaned")
                self.assertFalse((app.volume / attempt).exists())
                self.assertIsNone(app.query(f"""
                    SELECT attempt FROM dsar_pointer_fixture.pointers WHERE job = {uid(job)};
                """))
                self.assertEqual(self.request("GET", f"/jobs/{job}/download")[0], 410)
                self.assertTrue(app.account_exists(OTHER))

    def test_publication_recovers_lost_commit_response_and_superseded_attempt(self):
        with tempfile.TemporaryDirectory(prefix="dsar-publication-response-") as scratch:
            with Lifecycle(Path(scratch)) as app:
                self.url = app.url
                job = self.admit()
                claim, attempt, content = app.write_one()
                query = app.query

                def lose_response(sql, **kwargs):
                    result = query(sql, **kwargs)
                    if "dsar_pointer_fixture.publish_bytes(" in sql:
                        raise TimeoutError("commit response lost")
                    return result

                with patch.object(app, "query", side_effect=lose_response):
                    with self.assertRaises(TimeoutError):
                        app.publish(job, claim, attempt, content)
                app.store = AttemptStore(app.store.ledger, app.volume)
                self.assertEqual(app.reconcile_publication(job, claim, attempt), "published")
                self.assertFalse(app.has_snapshot(job))
                self.assertEqual(self.request("GET", f"/jobs/{job}/download"), (200, content))

                app.elapse_admission_limit()
                job = self.admit()
                claim, attempt, content = app.write_one()

                def fail_before_commit(sql, **kwargs):
                    if "dsar_pointer_fixture.publish_bytes(" in sql:
                        raise TimeoutError("publication did not reach PostgreSQL")
                    return query(sql, **kwargs)

                with patch.object(app, "query", side_effect=fail_before_commit):
                    with self.assertRaises(TimeoutError):
                        app.publish(job, claim, attempt, content)
                app.store = AttemptStore(app.store.ledger, app.volume)
                with patch.object(app, "query", side_effect=TimeoutError("database unavailable")):
                    with self.assertRaises(TimeoutError):
                        app.reconcile_publication(job, claim, attempt)
                self.assertTrue((app.volume / attempt).exists())
                self.assertEqual(app.reconcile_publication(job, claim, attempt), "retry")
                self.assertEqual(self.request("GET", f"/jobs/{job}/download")[0], 410)
                self.assertTrue(app.has_snapshot(job))
                app.query(f"""
                    UPDATE public.dsar_export_jobs SET claim_expires_at = clock_timestamp()
                    WHERE id = {uid(job)};
                """)
                new_claim, new_attempt, new_content = app.write_one()
                self.assertEqual(app.store.state(attempt), "cleaned")
                self.assertFalse((app.volume / attempt).exists())
                self.assertNotEqual(new_claim, claim)
                self.assertNotEqual(new_attempt, attempt)
                self.assertEqual(app.publish(job, new_claim, new_attempt, new_content), new_attempt)
                self.assertEqual(self.request("GET", f"/jobs/{job}/download"), (200, new_content))

    def test_admission_claim_publication_retirement_and_restore(self):
        with tempfile.TemporaryDirectory(prefix="dsar-http-fixture-") as scratch:
            with Lifecycle(Path(scratch)) as app:
                self.url = app.url
                self.assertEqual(self.request("POST", "/requests", "invalid")[0], 401)
                legacy = app.seed_legacy()
                first = self.admit()
                self.assertEqual(app.legacy_claim(), legacy)
                self.assertIsNone(app.legacy_claim())
                self.assertTrue(app.legacy_insert_denied())
                app.delete_source_notices()

                claim, attempt, content = app.write_one()
                self.assertEqual(app.job(first)["claim_id"], claim)
                self.assertTrue(app.legacy_reset_denied(first))
                self.assertEqual(self.request("GET", f"/jobs/{first}/download")[0], 410)
                self.assertIsNone(app.publish(first, str(uuid4()), attempt, content))
                self.assertIsNone(app.publish(first, claim, attempt, content + b"stale"))
                self.assertEqual(app.store.state(attempt), "sealed")
                self.assertEqual(app.publish(first, claim, attempt, content), attempt)
                app.store = AttemptStore(app.store.ledger, app.volume)
                self.assertEqual(app.publish(first, claim, attempt, content), attempt)
                before = app.job(first)
                self.assertEqual(before["bundle_sha256"], sha256(content).hexdigest())
                self.assertFalse(app.has_snapshot(first))
                self.assertTrue(app.legacy_reissue_denied(first))
                self.assertTrue(app.legacy_download_denied(first))
                self.assertEqual(self.request("GET", f"/jobs/{first}/download", "other")[0], 410)
                wrong_attempt = str(uuid4())
                app.insert_unrelated_attempt(first, wrong_attempt)
                app.replace_pointer(first, wrong_attempt)
                self.assertEqual(self.request("GET", f"/jobs/{first}/download")[0], 410)
                self.assertEqual(app.store.state(attempt), "published")
                app.replace_pointer(first, attempt)
                self.assertEqual(self.request("POST", f"/jobs/{first}/reissue", "replacement")[0], 200)
                self.assertEqual(app.job(first)["signed_url_expires_at"], before["signed_url_expires_at"])
                self.assertEqual(self.request("GET", f"/jobs/{first}/download")[0], 409)

                backup = Path(scratch) / "byte-snapshot"
                copytree(app.volume, backup)
                with ThreadPoolExecutor(2) as readers:
                    results = list(readers.map(
                        lambda _: self.request("GET", f"/jobs/{first}/download", "replacement"),
                        range(2),
                    ))
                self.assertCountEqual([code for code, _ in results], [200, 410])
                bundle = next(body for code, body in results if code == 200)
                with ZipFile(BytesIO(bundle)) as archive:
                    self.assertEqual(archive.namelist(), [NOTICE_PATH, "README.txt", "manifest.json"])
                    projection = json.loads(archive.read(NOTICE_PATH))
                    manifest = json.loads(archive.read("manifest.json"))
                    self.assertEqual(manifest["workspace_source"], "none")
                    self.assertEqual(manifest["files"][1]["path"], "README.txt")
                    self.assertEqual(manifest["files"][1]["sha256"], sha256(archive.read("README.txt")).hexdigest())
                    self.assertEqual(manifest["job_id"], first)
                    self.assertEqual(manifest["user_id"], SUBJECT)
                    self.assertEqual(manifest["files"][0]["article"], "15")
                    self.assertEqual(manifest["files"][0]["sha256"], sha256(archive.read(NOTICE_PATH)).hexdigest())
                    self.assertEqual(manifest["files"][0]["row_count"], 1)
                    self.assertEqual(set(projection["field_context"]), {
                        "auth_mode_generation", "workspace_member_created_at",
                    })
                    rows = projection["rows"]
                self.assertEqual(len(rows), 1)
                self.assertEqual(rows[0]["member_user_id"], SUBJECT)
                self.assertNotEqual(rows[0]["workspace_id"], WORKSPACE)
                self.assertEqual(rows[0]["auth_mode_generation"], 2)
                self.assertEqual(set(rows[0]), {
                    "conversation_id", "workspace_id", "member_user_id", "auth_mode_generation",
                    "workspace_member_created_at", "issued_at", "delivered_at", "expires_at",
                })
                self.assertEqual(app.job(first)["status"], "delivered")
                self.assertEqual(app.store.state(attempt), "cleaned")
                self.assertFalse((app.volume / attempt).exists())

                copytree(backup, app.volume, dirs_exist_ok=True)
                app.restore_completed_status(first)
                self.assertEqual(self.request("GET", f"/jobs/{first}/download", "replacement")[0], 410)
                self.assertTrue((app.volume / attempt).exists())
                app.restore()
                self.assertEqual(list(app.volume.iterdir()), [])
                self.assertEqual(self.request("POST", "/requests")[0], 429)
                app.elapse_admission_limit()
                second = self.admit()
                self.assertNotEqual(first, second)
                claim, expiring, content = app.write_one()
                with ZipFile(BytesIO(content)) as archive:
                    self.assertEqual(json.loads(archive.read(NOTICE_PATH))["rows"], [])
                    self.assertEqual(json.loads(archive.read("manifest.json"))["files"][0]["row_count"], 0)
                self.assertEqual(app.publish(second, claim, expiring, content), expiring)
                app.elapse(second)
                self.assertEqual(self.request("POST", f"/jobs/{second}/reissue", "replacement")[0], 410)
                self.assertEqual(self.request("GET", f"/jobs/{second}/download")[0], 410)
                app.sweep()
                self.assertEqual(app.job(second)["status"], "expired")
                self.assertEqual(app.store.state(expiring), "cleaned")
                self.assertFalse((app.volume / expiring).exists())

                app.elapse_admission_limit()
                app.query(f"""
                    INSERT INTO public.codex_history_transfer_notice_issuances VALUES (
                        gen_random_uuid(), '{WORKSPACE}', '{SUBJECT}', 9223372036854775807,
                        now(), repeat('c', 64), NULL, now()
                    );
                """)
                third = self.admit()
                claim, erasing, content = app.write_one()
                with ZipFile(BytesIO(content)) as archive:
                    row, = json.loads(archive.read(NOTICE_PATH))["rows"]
                    self.assertEqual(row["auth_mode_generation"], "9223372036854775807")
                self.assertEqual(app.publish(third, claim, erasing, content), erasing)
                copytree(app.volume, backup, dirs_exist_ok=True)
                self.assertEqual(self.request("DELETE", "/account")[0], 204)
                self.assertIsNone(app.job(third)["user_id"])
                self.assertEqual(app.store.state(erasing), "cleaned")
                self.assertFalse((app.volume / erasing).exists())
                self.assertEqual(self.request("POST", "/requests")[0], 410)
                self.assertEqual(self.request("GET", f"/jobs/{third}/download")[0], 410)

                copytree(backup, app.volume, dirs_exist_ok=True)
                self.assertEqual({path.name for path in app.volume.iterdir()}, {attempt, erasing})
                app.restore_completed_status(third)
                self.assertEqual(app.job(third)["status"], "completed")
                self.assertEqual(app.job(third)["user_id"], SUBJECT)
                self.assertEqual(self.request("POST", "/requests")[0], 410)
                self.assertEqual(self.request("GET", f"/jobs/{third}/download")[0], 410)
                self.assertTrue((app.volume / erasing).exists())
                app.restore()
                self.assertEqual(list(app.volume.iterdir()), [])
                self.assertEqual(self.request("GET", f"/jobs/{first}/download", "replacement")[0], 410)
                self.assertEqual(self.request("GET", f"/jobs/{third}/download")[0], 410)
                self.assertTrue(app.account_exists(OTHER))


if __name__ == "__main__":
    unittest.main()
