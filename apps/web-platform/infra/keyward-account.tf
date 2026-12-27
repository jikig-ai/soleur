# The dedicated keyward Cloudflare account id (#13799, ADR-341). Not a secret.
# keyward-admin deploy reads it from prd_terraform as a tripwire and refuses
# unless it equals CF_ACCOUNT_ID in apps/keyward/worker/src/config.js; the deploy
# itself uses the pinned constant. Written here because the keyward root cannot
# write its own input. A parity test holds this value to config.js.
resource "doppler_secret" "keyward_cf_account_id" {
  project = "soleur"
  config  = "prd_terraform"
  name    = "KEYWARD_CF_ACCOUNT_ID"
  value   = "ef4cdddb9aae42cb52055c99a4e8b912"
}
