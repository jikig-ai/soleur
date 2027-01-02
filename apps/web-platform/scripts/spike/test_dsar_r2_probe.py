"""Offline controls for the synthetic R2 probe."""

import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import MagicMock, patch

from dsar_r2_probe import (
    Journal, MissingObject, MissingUpload, Unresolved,
    exercise, race_abort, retire_attempt, validate_target,
)


ENDPOINT = "https://" + "a" * 32 + ".eu.r2.cloudflarestorage.com"
BUCKET = "soleur-dsar-fixture-synthetic"


class R2ProbeTest(unittest.TestCase):
    def setUp(self):
        root = self.enterContext(tempfile.TemporaryDirectory())
        self.journal = Journal(Path(root) / "external.jsonl")
        self.coordinator = MagicMock()
        self.retirement = MagicMock()
        self.observer = MagicMock()
        self.observer.list_parts.side_effect = MissingUpload
        self.observer.head_object.side_effect = MissingObject
        self.observer.list_objects_v2.return_value = {"IsTruncated": False}

    def test_lost_create_finds_and_aborts_unrecorded_upload_by_reserved_key(self):
        def create(**target):
            self.assertEqual(self.journal.read(ENDPOINT, BUCKET), (target["Key"], set()))
            active = {"IsTruncated": False, "Uploads": [{"Key": target["Key"], "UploadId": "orphan"}]}
            self.observer.list_multipart_uploads.side_effect = [active, {"IsTruncated": False}]
            return {"UploadId": "orphan"}

        self.coordinator.create_multipart_upload.side_effect = create
        result = exercise("lost-create", self.journal, ENDPOINT, BUCKET,
                          self.coordinator, self.retirement, self.observer)
        key, known = self.journal.read(ENDPOINT, BUCKET)
        self.assertEqual(known, set())
        self.assertEqual(result, {"discovered": 1})
        self.retirement.abort_multipart_upload.assert_called_once_with(
            Bucket=BUCKET, Key=key, UploadId="orphan",
        )
        self.coordinator.generate_presigned_url.assert_not_called()

    def test_part_authority_follows_durable_id_and_checks_reused_url(self):
        self.coordinator.create_multipart_upload.return_value = {"UploadId": "accepted"}
        self.observer.list_multipart_uploads.return_value = {"IsTruncated": False}
        self.observer.list_parts.side_effect = [
            {"IsTruncated": False, "Parts": [{"ETag": '"fixture"'}]}, MissingUpload(),
        ]

        def sign(operation, *, Params, ExpiresIn):
            self.assertEqual(operation, "upload_part")
            self.assertEqual(self.journal.read(ENDPOINT, BUCKET), (Params["Key"], {"accepted"}))
            self.assertGreater(ExpiresIn, 0)
            return f"fixture-part-{Params['PartNumber']}"

        self.coordinator.generate_presigned_url.side_effect = sign
        with patch("dsar_r2_probe.upload_part", side_effect=['"fixture"', MissingUpload()]) as upload:
            with patch("dsar_r2_probe.race_abort", return_value={"abort": "acknowledged"}) as race:
                result = exercise("race", self.journal, ENDPOINT, BUCKET,
                                  self.coordinator, self.retirement, self.observer)
                self.assertEqual(race.call_args.args[-1], "fixture-part-2")
        self.assertEqual([call.args for call in upload.call_args_list], [
            ("fixture-part-1",), ("fixture-part-2",),
        ])
        self.assertEqual(result["uploads_checked"], 1)
        self.observer.head_object.assert_called_once()

    def test_empty_part_list_cannot_close_an_open_upload(self):
        self.observer.list_multipart_uploads.return_value = {"IsTruncated": False}
        self.observer.list_parts.side_effect = None
        self.observer.list_parts.return_value = {"IsTruncated": False}
        with self.assertRaisesRegex(Unresolved, "still exists"):
            retire_attempt(self.retirement, self.observer, BUCKET, "test", {"open"})
        self.retirement.delete_object.assert_not_called()

    def test_race_distinguishes_acknowledged_and_terminal_operations(self):
        self.coordinator.complete_multipart_upload.side_effect = MissingUpload
        target = {"Bucket": BUCKET, "Key": "test"}
        with patch("dsar_r2_probe.upload_part", return_value='"late-part"') as upload:
            outcomes = race_abort(self.coordinator, self.retirement, target, "open", '"first-part"', "signed")
        self.assertEqual(outcomes, {
            "complete": "missing_upload", "abort": "acknowledged", "part": "acknowledged",
        })
        upload.assert_called_once_with("signed")
        self.coordinator.complete_multipart_upload.assert_called_once_with(
            **target, UploadId="open", IfNoneMatch="*",
            MultipartUpload={"Parts": [{"PartNumber": 1, "ETag": '"first-part"'}]},
        )

    def test_generic_provider_error_is_not_a_terminal_state(self):
        self.observer.list_multipart_uploads.return_value = {"IsTruncated": False}
        self.observer.list_parts.side_effect = OSError("synthetic observer unavailable")
        with self.assertRaises(OSError):
            retire_attempt(self.retirement, self.observer, BUCKET, "test", {"open"})
        self.retirement.delete_object.assert_not_called()

    def test_listing_must_show_no_object_after_head_reports_absence(self):
        self.observer.list_multipart_uploads.return_value = {"IsTruncated": False}
        self.observer.list_objects_v2.return_value = {
            "IsTruncated": False, "Contents": [{"Key": "test"}],
        }
        with self.assertRaisesRegex(Unresolved, "absence is unverified"):
            retire_attempt(self.retirement, self.observer, BUCKET, "test", {"closed"})

    def test_upload_appearing_during_cleanup_keeps_reconciliation_open(self):
        self.observer.list_multipart_uploads.side_effect = [
            {"IsTruncated": False},
            {"IsTruncated": False, "Uploads": [{"Key": "test", "UploadId": "late"}]},
        ]
        with self.assertRaisesRegex(Unresolved, "appeared during reconciliation"):
            retire_attempt(self.retirement, self.observer, BUCKET, "test", {"closed"})
        self.observer.head_object.assert_not_called()

    def test_journal_recovery_accepts_only_complete_records_for_the_exact_target(self):
        key = self.journal.create(ENDPOINT, BUCKET)
        self.journal.append({"upload_id": "known"})
        with self.journal.path.open("ab") as file:
            file.write(b'{"upload_id": "torn')
        self.assertEqual(Journal(self.journal.path).read(ENDPOINT, BUCKET), (key, {"known"}))
        with self.assertRaisesRegex(Unresolved, "target mismatch"):
            self.journal.read(ENDPOINT, BUCKET + "-different")
        self.journal.append({"observed": True})
        self.assertEqual(json.loads(self.journal.path.read_text().splitlines()[-1]), {"observed": True})
        with self.assertRaises(FileExistsError):
            self.journal.create(ENDPOINT, BUCKET)

    def test_only_dedicated_synthetic_bucket_and_exact_tls_endpoint_allowed(self):
        validate_target(ENDPOINT, BUCKET)
        for endpoint, bucket in [
            (ENDPOINT + "/redirect", BUCKET),
            ("http://127.0.0.1:9000", BUCKET),
            (ENDPOINT, "soleur-terraform-state"),
        ]:
            with self.subTest(endpoint=endpoint, bucket=bucket):
                with self.assertRaises(Unresolved):
                    validate_target(endpoint, bucket)


if __name__ == "__main__":
    unittest.main()
