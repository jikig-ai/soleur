mock_provider "cloudflare" {}
mock_provider "null" {}

variables {
  cf_account_id  = "66d4f93f7397f196544e9fe84c3557c2"
  cf_api_token   = "synthetic-test-api-token-value-01"
  cf_admin_token = "synthetic-test-admin-token-value-01"
}

run "valid_soleur_defaults" {
  command = plan

  assert {
    condition     = cloudflare_r2_bucket.cla_evidence.account_id == "66d4f93f7397f196544e9fe84c3557c2"
    error_message = "Expected bucket account_id to match Soleur account ID."
  }

  assert {
    condition     = output.bucket_endpoint == "https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com/soleur-cla-evidence"
    error_message = "Expected default r2_s3_endpoint to target Soleur account ID."
  }
}

run "valid_synthetic_non_legacy" {
  command = plan

  variables {
    cf_account_id  = "0123456789abcdef0123456789abcdef"
    r2_s3_endpoint = "https://0123456789abcdef0123456789abcdef.r2.cloudflarestorage.com"
  }

  assert {
    condition     = cloudflare_r2_bucket.cla_evidence.account_id == "0123456789abcdef0123456789abcdef"
    error_message = "Expected synthetic non-legacy 32-hex account ID to be accepted."
  }
}

run "reject_legacy_account_id" {
  command = plan

  variables {
    cf_account_id = "4d5ba6f096b2686fbdd404167dd4e125"
  }

  expect_failures = [var.cf_account_id]
}

run "reject_malformed_account_id" {
  command = plan

  variables {
    cf_account_id = "NOT-32-LOWERCASE-HEX"
  }

  expect_failures = [var.cf_account_id]
}

run "reject_legacy_r2_endpoint" {
  command = plan

  variables {
    r2_s3_endpoint = "https://4d5ba6f096b2686fbdd404167dd4e125.r2.cloudflarestorage.com"
  }

  expect_failures = [var.r2_s3_endpoint]
}

run "reject_non_canonical_r2_endpoint" {
  command = plan

  variables {
    r2_s3_endpoint = "https://evil.example.com"
  }

  expect_failures = [var.r2_s3_endpoint]
}

run "reject_empty_cf_admin_token" {
  command = plan

  variables {
    cf_admin_token = ""
  }

  expect_failures = [null_resource.cla_evidence_object_lock]
}

run "reject_whitespace_cf_admin_token" {
  command = plan

  variables {
    cf_admin_token = "   "
  }

  expect_failures = [null_resource.cla_evidence_object_lock]
}
