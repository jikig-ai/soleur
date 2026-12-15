# DeepSeek — docs check, not a letter (2026-12-14)

**Why no letter:** DeepSeek Harness is MIT-licensed and self-hostable, and the Open Platform Terms §1.1 already permit integrating DeepSeek models into downstream systems for external end users on the developer's own API key. Neither needs DeepSeek's permission. The single open item is data protection for EU customer code sent to DeepSeek's hosted API.

## Check (complete before any DeepSeek-API route carries EU tenant data)

- [x] Locate an official DeepSeek DPA / data-processing terms page for the Open Platform API. **Result (2026-12-14): no GDPR Art. 28 DPA, no ZDR option, and no EU transfer mechanism (SCC/adequacy) found in any fetched text.** What exists: the Chinese-language Open Platform Privacy Policy (issued 2026-11-04, effective 2026-11-11, `cdn.deepseek.com/policies/zh-CN/deepseek-open-platform-privacy-policy.html`), whose §六 casts DeepSeek as processor （受托处理者） for customer business data — processor-*like* language, but under PRC law, not an EU DPA. The expected English counterpart (`en-US/deepseek-open-platform-privacy-policy.html`) returned 404 on 2026-12-14.
- [x] Locate ZDR or retention terms for API inputs/outputs. **Result: no API retention period and no ZDR stated in the fetched Open Platform terms/policy sections fetched 2026-12-14. Worse, §七.2 of the CN privacy policy reserves training use** (translation): "Unless otherwise agreed with you in writing, after security encryption and de-identification, we may use inputs and outputs submitted via the open platform to develop, train, evaluate and improve models, algorithms, security systems and related technologies." The English Open Platform Terms are silent on training; the CN policy is the operative text and it reserves the right for API traffic specifically.
- [x] Record processing locations / international-transfer mechanism, if stated. **Result: none stated for EU data.** Open Platform Terms §9: PRC (mainland) governing law, suit at DeepSeek's Hangzhou domicile court. No EEA processing region, SCCs, or transfer mechanism found.

## Decision rule — outcome (2026-12-14)

- **DeepSeek API route: excluded for EU tenant data on current public terms** (training reservation in CN §七.2; no EU DPA/ZDR/transfer mechanism). The harness itself remains usable self-hosted with any other provider's API — no DeepSeek involvement, no check needed.
- Reopen path, if ever wanted: §七.2's own carve-out ("unless otherwise agreed in writing") — an enterprise agreement via api-service@deepseek.com varying the training reservation and adding EU terms. Not pursued now; not a letter in the current pack.
- Self-hosted open weights remain the alternative that removes DeepSeek-the-company from the data path entirely (weights license still to verify — see below).

## Separate, only if pursued: self-hosted open weights

Running DeepSeek open-weight models on Soleur infrastructure removes the API question entirely but substitutes the model weights license (commercial-use conditions, MAU thresholds). That license was **not** verified in this brainstorm; verify it from the official model repo before relying on this path.
