# factory-runner (ADR-352) committed non-secret inputs (CTO rulings F11, F24). Exactly these eight
# names; main.test.sh (tests/runner-closed-sets.sh) refuses any other name and any secret.
# Every stage transition, rollback step and pin bump lands here through a reviewed PR before its
# attended apply; scripts/runner-apply.sh asserts all eight equal origin/main before it plans.
runner_stage                   = "access"
runner_enabled                 = true
runner_commit_sha              = null
runner_betterstack_ingest_host = null
runner_secret_generation       = 1
runner_server_type             = "cpx12"
runner_location                = "hel1"
runner_base_image_digest       = "sha256:83079001d4ca6bf276035aa1c7b819b9542fc87a858a4fdc52ccc014bbf92143"
