# DeepSeek — docs check, not a letter (2026-12-14)

**Why no letter:** DeepSeek Harness is MIT-licensed and self-hostable, and the Open Platform Terms §1.1 already permit integrating DeepSeek models into downstream systems for external end users on the developer's own API key. Neither needs DeepSeek's permission. The single open item is data protection for EU customer code sent to DeepSeek's hosted API.

## Check (complete before any DeepSeek-API route carries EU tenant data)

- [ ] Locate an official DeepSeek DPA / data-processing terms page for the Open Platform API (trust center / legal pages). Record URL + access date + result here.
- [ ] Locate ZDR or retention terms for API inputs/outputs (Harness Terms II.3(3) covers de-identified improvement use in the harness's official-model mode; the Open Platform API training/retention posture was not found in the English terms fetched 2026-12-14).
- [ ] Record processing locations / international-transfer mechanism, if stated.

## Decision rule

- DPA + retention terms found → DeepSeek API route eligible for EU tenants under those terms (still preview-grade harness caveats apply).
- Not found → DeepSeek **API** route excluded for EU customer data. The harness itself remains usable self-hosted with any other provider's API — no DeepSeek involvement, no check needed.

## Separate, only if pursued: self-hosted open weights

Running DeepSeek open-weight models on Soleur infrastructure removes the API question entirely but substitutes the model weights license (commercial-use conditions, MAU thresholds). That license was **not** verified in this brainstorm; verify it from the official model repo before relying on this path.
