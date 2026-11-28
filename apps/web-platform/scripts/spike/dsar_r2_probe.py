"""Synthetic R2 multipart reconciliation probe. A pass is an observation."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import re
from threading import Barrier
from time import monotonic
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener
from uuid import UUID, uuid4


FIXTURE_BODY = b"synthetic DSAR multipart probe\n"
SIGNED_URL_SECONDS = 60
REQUEST_SECONDS = 8


class MissingUpload(Exception):
    pass


class MissingObject(Exception):
    pass


class Unresolved(Exception):
    pass


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class Journal:
    def __init__(self, path):
        self.path = Path(path)

    def create(self, endpoint, bucket):
        key = f"dsar-fixture/{uuid4()}"
        fd = os.open(self.path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as file:
            self.write(file, {"endpoint": endpoint, "bucket": bucket, "key": key})
        directory = os.open(self.path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
        return key

    @staticmethod
    def write(file, event):
        file.write(json.dumps(event) + "\n")
        file.flush()
        os.fsync(file.fileno())

    def append(self, event):
        with self.path.open("r+b") as file:
            complete_length = file.read().rfind(b"\n") + 1
            file.truncate(complete_length)
            file.seek(complete_length)
            file.write((json.dumps(event) + "\n").encode())
            file.flush()
            os.fsync(file.fileno())

    def read(self, endpoint, bucket):
        content = self.path.read_bytes()
        # A crash can leave the last append incomplete. Upload is authorized
        # only after a complete, synced ID record. Prefix discovery handles
        # an upload whose ID was never durably recorded.
        records = [json.loads(line) for line in content.split(b"\n")[:-1]]
        binding = records[0]
        key = binding["key"]
        if (
            binding["endpoint"] != endpoint or binding["bucket"] != bucket
            or f"dsar-fixture/{UUID(key.removeprefix('dsar-fixture/'))}" != key
        ):
            raise Unresolved("journal target mismatch")
        return key, {row["upload_id"] for row in records[1:] if "upload_id" in row}


def retire_attempt(retirement, observer, bucket, key, known_uploads):
    """Use independent observation after attempting to fence every upload ID."""
    target = {"Bucket": bucket, "Key": key}
    upload_ids = known_uploads | discover_uploads(observer, bucket, key)
    for upload_id in sorted(upload_ids):
        try:
            retirement.abort_multipart_upload(**target, UploadId=upload_id)
        except MissingUpload:
            pass
    for upload_id in sorted(upload_ids):
        try:
            observer.list_parts(**target, UploadId=upload_id, MaxParts=1)
        except MissingUpload:
            continue
        raise Unresolved("upload ID still exists after abort")

    retirement.delete_object(**target)
    if discover_uploads(observer, bucket, key):
        raise Unresolved("an upload appeared during reconciliation")
    try:
        observer.head_object(**target)
    except MissingObject:
        pass
    else:
        raise Unresolved("object still readable after deletion")
    observed = observer.list_objects_v2(Bucket=bucket, Prefix=key, MaxKeys=1)
    if observed["IsTruncated"] or observed.get("Contents"):
        raise Unresolved("object absence is unverified")
    return len(upload_ids)


def discover_uploads(observer, bucket, key):
    response = observer.list_multipart_uploads(Bucket=bucket, Prefix=key, MaxUploads=16)
    if response["IsTruncated"]:
        raise Unresolved("multipart discovery exceeded the fixture bound")
    uploads = response.get("Uploads", [])
    if any(row["Key"] != key for row in uploads):
        raise Unresolved("multipart discovery returned an unexpected key")
    return {row["UploadId"] for row in uploads}


def signed_part(coordinator, target, upload_id, part_number):
    return coordinator.generate_presigned_url(
        "upload_part",
        Params={**target, "UploadId": upload_id, "PartNumber": part_number},
        ExpiresIn=SIGNED_URL_SECONDS,
    )


def upload_part(url):
    try:
        with build_opener(ProxyHandler({}), NoRedirect()).open(
            Request(url, data=FIXTURE_BODY, method="PUT"), timeout=REQUEST_SECONDS
        ) as response:
            return response.headers["ETag"]
    except HTTPError as error:
        with error:
            if error.code == 404 and b"<Code>NoSuchUpload</Code>" in error.read(4096):
                raise MissingUpload() from None
        raise


def race_abort(coordinator, retirement, target, upload_id, etag, next_part):
    start = Barrier(3, timeout=REQUEST_SECONDS)

    def complete():
        start.wait()
        return coordinator.complete_multipart_upload(
            **target, UploadId=upload_id, IfNoneMatch="*",
            MultipartUpload={"Parts": [{"PartNumber": 1, "ETag": etag}]},
        )

    def abort():
        start.wait()
        return retirement.abort_multipart_upload(**target, UploadId=upload_id)

    def part():
        start.wait()
        return upload_part(next_part)

    with ThreadPoolExecutor(max_workers=3) as workers:
        futures = {operation.__name__: workers.submit(operation) for operation in (complete, abort, part)}
        outcomes = {}
        for name, future in futures.items():
            try:
                future.result()
                outcomes[name] = "acknowledged"
            except MissingUpload:
                outcomes[name] = "missing_upload"
    return outcomes


def exercise(mode, journal, endpoint, bucket, coordinator, retirement, observer):
    key = journal.create(endpoint, bucket)
    target = {"Bucket": bucket, "Key": key}
    upload_id = coordinator.create_multipart_upload(**target)["UploadId"]
    if mode == "lost-create":
        # The already-committed reservation is the sole durable locator.
        found = retire_attempt(retirement, observer, bucket, key, set())
        if found != 1:
            raise Unresolved("independent listing did not find the lost upload")
        return {"discovered": found}

    journal.append({"upload_id": upload_id})
    etag = upload_part(signed_part(coordinator, target, upload_id, 1))
    if not etag:
        raise Unresolved("successful part upload omitted its ETag")
    parts = observer.list_parts(**target, UploadId=upload_id, MaxParts=1)
    if parts["IsTruncated"] or [part["ETag"] for part in parts.get("Parts", [])] != [etag]:
        raise Unresolved("independent observer did not find the accepted part")

    started = monotonic()
    next_part = signed_part(coordinator, target, upload_id, 2)
    outcomes = race_abort(coordinator, retirement, target, upload_id, etag, next_part)
    removed = retire_attempt(retirement, observer, bucket, key, {upload_id})
    try:
        upload_part(next_part)
    except MissingUpload:
        pass
    else:
        raise Unresolved("stale write accepted after reconciliation")
    return {
        "race": outcomes,
        "uploads_checked": removed,
        "observed_seconds": round(monotonic() - started, 3),
    }


def clients(endpoint, roles):
    from boto3.session import Session
    from botocore.config import Config
    from botocore.exceptions import ClientError

    class Client:
        def __init__(self, access_key, secret_key):
            self.client = Session().client(
                "s3", endpoint_url=endpoint, region_name="auto",
                aws_access_key_id=access_key, aws_secret_access_key=secret_key,
                config=Config(
                    signature_version="s3v4", s3={"addressing_style": "path"},
                    retries={"total_max_attempts": 1}, proxies={},
                    connect_timeout=REQUEST_SECONDS, read_timeout=REQUEST_SECONDS,
                    request_checksum_calculation="when_required",
                    response_checksum_validation="when_required",
                ),
            )
            self.client.meta.events.register("before-send.s3", self.check_endpoint)

        @staticmethod
        def check_endpoint(request, **_):
            url = urlsplit(request.url)
            if f"{url.scheme}://{url.netloc}" != endpoint:
                raise Unresolved("SDK request left the exact endpoint")

        def __getattr__(self, name):
            def call(**request):
                try:
                    return getattr(self.client, name)(**request)
                except ClientError as error:
                    code = error.response["Error"]["Code"]
                    if code == "NoSuchUpload":
                        raise MissingUpload() from None
                    if name == "head_object" and code in ("404", "NoSuchKey", "NotFound"):
                        raise MissingObject() from None
                    raise
            return call

        def generate_presigned_url(self, *args, **kwargs):
            return self.client.generate_presigned_url(*args, **kwargs)

    keys = {
        role: (os.environ[f"DSAR_R2_{role}_ACCESS_KEY_ID"], os.environ[f"DSAR_R2_{role}_SECRET_ACCESS_KEY"])
        for role in roles
    }
    if len({key for key, _ in keys.values()}) != len(keys) or any(not all(pair) for pair in keys.values()):
        raise Unresolved("distinct explicit credential identities are required")
    return {role: Client(*pair) for role, pair in keys.items()}


def validate_target(endpoint, bucket):
    if not re.fullmatch(r"https://[a-f0-9]{32}(?:\.eu)?\.r2\.cloudflarestorage\.com", endpoint):
        raise Unresolved("expected exact R2 S3 endpoint")
    if not re.fullmatch(r"soleur-dsar-fixture-[a-z0-9-]{1,36}", bucket):
        raise Unresolved("expected a dedicated synthetic bucket")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("lost-create", "race", "reconcile"))
    parser.add_argument("--endpoint", required=True)
    parser.add_argument("--bucket", required=True)
    parser.add_argument("--journal", required=True)
    args = parser.parse_args()
    try:
        validate_target(args.endpoint, args.bucket)
        journal = Journal(args.journal)
        if args.mode == "reconcile":
            key, known = journal.read(args.endpoint, args.bucket)
            storage = clients(args.endpoint, ("RETIREMENT", "OBSERVER"))
            count = retire_attempt(storage["RETIREMENT"], storage["OBSERVER"], args.bucket, key, known)
            observation = {"uploads_checked": count}
        else:
            storage = clients(args.endpoint, ("COORDINATOR", "RETIREMENT", "OBSERVER"))
            observation = exercise(
                args.mode, journal, args.endpoint, args.bucket,
                storage["COORDINATOR"], storage["RETIREMENT"], storage["OBSERVER"],
            )
        journal.append({"observed": observation})
    except Unresolved as error:
        print(f"UNRESOLVED {error}")
        return 1
    except Exception as error:
        # Provider responses and signed URLs can contain credential or resource
        # identifiers. The journal remains available for scoped reconciliation.
        print(f"UNRESOLVED {type(error).__name__}")
        return 1
    print("OBSERVED " + json.dumps(observation, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
