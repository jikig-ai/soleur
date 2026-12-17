# Temporary #14141 dead legacy token retirement blocks (#13199 P6).
# Applied via `terraform apply -refresh=false -target=cloudflare_api_token.cla_evidence_object_write -target=cloudflare_api_token.cla_evidence_state_write`
# (avoiding hashicorp/terraform#35436 ReadResource calls against revoked legacy tokens), then deleted in P7.
removed {
  from = cloudflare_api_token.cla_evidence_object_write

  lifecycle {
    destroy = false
  }
}

removed {
  from = cloudflare_api_token.cla_evidence_state_write

  lifecycle {
    destroy = false
  }
}
