"""Hand-rolled stdlib schema validation for scripts/encryption-posture-ledger.json."""

from __future__ import annotations

import re

from .constants import (
    ASYM_ALLOWED_KEYS,
    ASYM_CLASS_VALUES,
    ASYM_PQC_STATUS_VALUES,
    ASYM_REQUIRED_KEYS,
    AT_REST_ALLOWED_KEYS,
    AT_REST_PQC_STATUS_VALUES,
    CERT_VERIFICATION_VALUES,
    CONNECTION_ALLOWED_KEYS,
    EXCEPTION_ALLOWED_KEYS,
    IN_TRANSIT_ALLOWED_KEYS,
    KEY_CHAIN_FIELDS,
    LIVE_VERIFICATION_RE,
    MIN_ANCHOR_LEN,
    MIN_TLS_VERSION_VALUES,
    OPTIONAL_TOP,
    PQC_KEX_VALUES,
    PROVIDER_ALLOWED_KEYS,
    PROVIDER_AT_REST_PQC_VALUES,
    PROVIDER_DPA_STATUS_VALUES,
    PROVIDER_EXPECTED_KEX_VALUES,
    PROVIDER_PROCUREMENT_STATUS_VALUES,
    PROVIDER_REQUIRED_KEYS,
    PROVIDER_SIGNING_PQC_VALUES,
    PROVIDER_TIER_VALUES,
    REQUIRED_TOP,
    ROADMAP_URL_RE,
    SAFE_HOST_RE,
    SOLEUR_ENDPOINT_ALLOWED_KEYS,
    SOLEUR_ENDPOINT_KEX_VALUES,
    SOLEUR_ENDPOINT_PROBE_STATUS_VALUES,
    SOLEUR_ENDPOINT_PROTOCOL_VALUES,
    SOLEUR_ENDPOINT_REQUIRED_KEYS,
    SSH_ENDPOINT_ALLOWED_KEYS,
    SSH_ENDPOINT_KEX_VALUES,
    STORE_ALLOWED_KEYS,
    STORE_CLASS_ALLOWED_KEYS,
    STORE_CLASS_KIND_ENUM,
    STORE_KIND_ENUM,
    TARGET_DATE_RE,
    TLS_ENDPOINT_ALLOWED_KEYS,
    TLS_ENDPOINT_KEX_VALUES,
    TEMPLATE_KEYS_FIELDS,
    TRACKING_ISSUE_RE,
    WRAPPER_CUSTODY,
    WRAPPER_KEY_CHAIN_FIELDS,
    iso_date,
)

def _validate_exception(exc: dict, prefix: str, key: str = "exception") -> list[str]:
    # Deliberately shallow on required-ness: only object type and unexpected keys
    # (additionalProperties: false — e.g. blocking re-introduction of deleted
    # `accepted_by`) are schema concerns here. Required-ness and values
    # (justification/tracking_issue/reevaluate_when/expires_on) stay in
    # check_exception_block() so MB-4 remains independently killable.
    if not isinstance(exc, dict):
        return [f"{prefix}.{key} must be an object"]
    return [
        f"{prefix}.{key} has unexpected key '{f}'"
        for f in sorted(set(exc) - EXCEPTION_ALLOWED_KEYS)
    ]


def _validate_wrapper_key_chain(kc: dict, prefix: str) -> list[str]:
    """The second key_chain shape (CTO ruling F25): `{consumer, custody: "wrapper-minted",
    token_variable, template_keys: {volume, token}, secret, password, mint_script, wrapper}`, every
    key required and no other key allowed (the schema's oneOf branch, additionalProperties false)."""
    errs: list[str] = []
    for f in WRAPPER_KEY_CHAIN_FIELDS:
        if f == "template_keys":
            continue
        if not (isinstance(kc.get(f), str) and kc.get(f)):
            errs.append(f"{prefix}.{f} must be a non-empty string")
    if kc.get("custody") != WRAPPER_CUSTODY:
        errs.append(f"{prefix}.custody must be '{WRAPPER_CUSTODY}'")
    tv = kc.get("token_variable")
    if isinstance(tv, str) and not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", tv):
        errs.append(f"{prefix}.token_variable must be a Terraform variable name")
    pw_ref = kc.get("password")  # a resource address, never a credential value
    if isinstance(pw_ref, str) and not pw_ref.startswith("random_password."):
        errs.append(f"{prefix}.password must name a random_password")
    tk = kc.get("template_keys")
    if not isinstance(tk, dict):
        errs.append(f"{prefix}.template_keys must be an object")
    else:
        for f in TEMPLATE_KEYS_FIELDS:
            v = tk.get(f)
            if not (isinstance(v, str) and re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", v)):
                errs.append(f"{prefix}.template_keys.{f} must be a template variable name")
        for f in sorted(set(tk) - set(TEMPLATE_KEYS_FIELDS)):
            errs.append(f"{prefix}.template_keys has unexpected key '{f}'")
    for f in sorted(set(kc) - set(WRAPPER_KEY_CHAIN_FIELDS)):
        errs.append(f"{prefix} has unexpected key '{f}'")
    return errs


def _validate_store(s: dict, i: int) -> list[str]:
    errs = []
    prefix = f"stores[{i}]"
    if not isinstance(s, dict):
        return [f"{prefix} must be an object"]
    for f in ("store", "kind", "at_rest"):
        if f not in s:
            errs.append(f"{prefix} missing '{f}'")
    for f in sorted(set(s) - STORE_ALLOWED_KEYS):
        errs.append(f"{prefix} has unexpected key '{f}'")
    if "kind" in s and s["kind"] not in STORE_KIND_ENUM:
        errs.append(f"{prefix}.kind invalid: {s.get('kind')!r}")
    # #8624: `records` is the optional register-citation field the JSON schema
    # declares on the store object. The hand-rolled validator does not enforce
    # store-level additionalProperties, so without this arm a malformed
    # `records` would pass the sweep silently; a non-list or a placeholder
    # string fails here instead.
    if "records" in s:
        recs = s["records"]
        if not isinstance(recs, list) or any(
            not isinstance(r, str) or len(r) < 8 for r in recs
        ):
            errs.append(
                f"{prefix}.records must be a list of citation strings (>=8 chars each)"
            )
    if "at_rest" in s and isinstance(s["at_rest"], dict):
        ar = s["at_rest"]
        for f in ("mechanism", "defends_against", "does_not_defend", "disclosed_as", "live_verification"):
            if f not in ar:
                errs.append(f"{prefix}.at_rest missing '{f}'")
        for f in sorted(set(ar) - AT_REST_ALLOWED_KEYS):
            errs.append(f"{prefix}.at_rest has unexpected key '{f}'")
        if "live_verification" in ar and not LIVE_VERIFICATION_RE.fullmatch(
            ar.get("live_verification") or ""
        ):
            errs.append(
                f"{prefix}.at_rest.live_verification must match "
                "^(available|unavailable:.+)$"
            )
        if "retrieved_on" in ar and not iso_date(ar.get("retrieved_on")):
            errs.append(f"{prefix}.at_rest.retrieved_on must be YYYY-MM-DD")
        if "symmetric_key_bits" in ar:
            bits = ar["symmetric_key_bits"]
            if not isinstance(bits, int) or isinstance(bits, bool) or bits < 128:
                errs.append(f"{prefix}.at_rest.symmetric_key_bits must be an integer >= 128")
        if "pqc_status" in ar and ar["pqc_status"] not in AT_REST_PQC_STATUS_VALUES:
            errs.append(f"{prefix}.at_rest.pqc_status invalid: {ar.get('pqc_status')!r}")
        if "exception" in ar:
            errs.extend(_validate_exception(ar["exception"], f"{prefix}.at_rest"))
    elif "at_rest" in s:
        errs.append(f"{prefix}.at_rest must be an object")
    if "device_binding" in s:
        db = s["device_binding"]
        if not isinstance(db, dict):
            errs.append(f"{prefix}.device_binding must be an object")
        else:
            for f in ("volume", "attachment", "mapper"):
                if f not in db:
                    errs.append(f"{prefix}.device_binding missing '{f}'")
                elif not (isinstance(db[f], str) and db[f]):
                    errs.append(f"{prefix}.device_binding.{f} must be a non-empty string")
            for f in sorted(set(db) - {"volume", "attachment", "mapper", "apparatus", "key_chain"}):
                errs.append(f"{prefix}.device_binding has unexpected key '{f}'")
            mech = (s.get("at_rest") or {}).get("mechanism") if isinstance(s.get("at_rest"), dict) else None
            if mech != "luks" and ("apparatus" in db or "key_chain" in db):
                errs.append(
                    f"{prefix}.device_binding.apparatus and key_chain apply to a mechanism:luks row only"
                )
            if "apparatus" in db and not (
                isinstance(db["apparatus"], str) and db["apparatus"].strip()
            ):
                errs.append(f"{prefix}.device_binding.apparatus must be a non-empty string")
            if "key_chain" in db:
                kc = db["key_chain"]
                if not isinstance(kc, dict):
                    errs.append(f"{prefix}.device_binding.key_chain must be an object")
                elif "custody" in kc:
                    errs.extend(_validate_wrapper_key_chain(kc, f"{prefix}.device_binding.key_chain"))
                else:
                    for f in KEY_CHAIN_FIELDS:
                        if not (isinstance(kc.get(f), str) and kc.get(f)):
                            errs.append(
                                f"{prefix}.device_binding.key_chain.{f} must be a non-empty string"
                            )
                    pw_ref = kc.get(KEY_CHAIN_FIELDS[3])  # a resource address, never a credential value
                    if isinstance(pw_ref, str) and not pw_ref.startswith("random_password."):
                        errs.append(
                            f"{prefix}.device_binding.key_chain.password must name a random_password"
                        )
                    for f in sorted(set(kc) - set(KEY_CHAIN_FIELDS)):
                        errs.append(f"{prefix}.device_binding.key_chain has unexpected key '{f}'")
    if "device_binding" in s and "bind_mounted_onto" in s:
        errs.append(
            f"{prefix} cannot carry both 'device_binding' and 'bind_mounted_onto' (mutually exclusive)"
        )
    if "bind_mounted_onto" in s:
        mech = (s.get("at_rest") or {}).get("mechanism") if isinstance(s.get("at_rest"), dict) else None
        if mech != "luks":
            errs.append(f"{prefix}.bind_mounted_onto applies to a mechanism:luks row only")
        bmo = s["bind_mounted_onto"]
        if not isinstance(bmo, dict):
            errs.append(f"{prefix}.bind_mounted_onto must be an object")
        else:
            bmo_req = ("mapper", "stores", "mount_points", "enforced_by")
            for f in bmo_req:
                if f not in bmo:
                    errs.append(f"{prefix}.bind_mounted_onto missing '{f}'")
            for f in sorted(set(bmo) - set(bmo_req)):
                errs.append(f"{prefix}.bind_mounted_onto has unexpected key '{f}'")
            if "mapper" in bmo and not (isinstance(bmo["mapper"], str) and bmo["mapper"].strip()):
                errs.append(f"{prefix}.bind_mounted_onto.mapper must be a non-empty string")
            if "stores" in bmo:
                st = bmo["stores"]
                if not isinstance(st, list) or not st:
                    errs.append(f"{prefix}.bind_mounted_onto.stores must be a non-empty list")
                elif any(not (isinstance(x, str) and x) for x in st):
                    errs.append(f"{prefix}.bind_mounted_onto.stores entries must be non-empty strings")
                elif len(set(st)) != len(st):
                    errs.append(f"{prefix}.bind_mounted_onto.stores must not contain duplicates")
            if "mount_points" in bmo:
                mps = bmo["mount_points"]
                if not isinstance(mps, list) or not mps:
                    errs.append(f"{prefix}.bind_mounted_onto.mount_points must be a non-empty list")
                else:
                    mp_req = ("file", "container_paths", "min_occurrences")
                    for j, mp in enumerate(mps):
                        mp_pfx = f"{prefix}.bind_mounted_onto.mount_points[{j}]"
                        if not isinstance(mp, dict):
                            errs.append(f"{mp_pfx} must be an object")
                            continue
                        for f in mp_req:
                            if f not in mp:
                                errs.append(f"{mp_pfx} missing '{f}'")
                        for f in sorted(set(mp) - set(mp_req)):
                            errs.append(f"{mp_pfx} has unexpected key '{f}'")
                        if "file" in mp and not (isinstance(mp["file"], str) and mp["file"]):
                            errs.append(f"{mp_pfx}.file must be a non-empty string")
                        if "container_paths" in mp:
                            cps = mp["container_paths"]
                            if not isinstance(cps, list) or not cps:
                                errs.append(f"{mp_pfx}.container_paths must be a non-empty list")
                            elif any(
                                not isinstance(cp, str)
                                or not cp.startswith("/")
                                or len(cp) < 2
                                or "\n" in cp
                                for cp in cps
                            ):
                                errs.append(
                                    f"{mp_pfx}.container_paths entries must be absolute paths matching '^/.+'"
                                )
                            elif len(set(cps)) != len(cps):
                                errs.append(f"{mp_pfx}.container_paths must not contain duplicates")
                        if "min_occurrences" in mp:
                            mo = mp["min_occurrences"]
                            if not isinstance(mo, int) or isinstance(mo, bool) or mo < 1:
                                errs.append(f"{mp_pfx}.min_occurrences must be an integer >= 1")
            if "enforced_by" in bmo:
                ebs = bmo["enforced_by"]
                if not isinstance(ebs, list) or not ebs:
                    errs.append(f"{prefix}.bind_mounted_onto.enforced_by must be a non-empty list")
                else:
                    eb_req = ("file", "anchors")
                    for j, eb in enumerate(ebs):
                        eb_pfx = f"{prefix}.bind_mounted_onto.enforced_by[{j}]"
                        if not isinstance(eb, dict):
                            errs.append(f"{eb_pfx} must be an object")
                            continue
                        for f in eb_req:
                            if f not in eb:
                                errs.append(f"{eb_pfx} missing '{f}'")
                        for f in sorted(set(eb) - set(eb_req)):
                            errs.append(f"{eb_pfx} has unexpected key '{f}'")
                        if "file" in eb and not (isinstance(eb["file"], str) and eb["file"]):
                            errs.append(f"{eb_pfx}.file must be a non-empty string")
                        if "anchors" in eb:
                            ancs = eb["anchors"]
                            if not isinstance(ancs, list) or not ancs:
                                errs.append(f"{eb_pfx}.anchors must be a non-empty list")
                            elif any(
                                not isinstance(a, str)
                                or len(a.strip()) < MIN_ANCHOR_LEN
                                or "\n" in a
                                for a in ancs
                            ):
                                errs.append(
                                    f"{eb_pfx}.anchors entries must be single-line strings (>= {MIN_ANCHOR_LEN} chars)"
                                )
                            elif len(set(ancs)) != len(ancs):
                                errs.append(f"{eb_pfx}.anchors must not contain duplicates")
    return errs


def _validate_connection(c: dict, i: int) -> list[str]:
    errs = []
    prefix = f"connections[{i}]"
    if not isinstance(c, dict):
        return [f"{prefix} must be an object"]
    for f in ("connection", "enforced_at", "in_transit"):
        if f not in c:
            errs.append(f"{prefix} missing '{f}'")
    for f in sorted(set(c) - CONNECTION_ALLOWED_KEYS):
        errs.append(f"{prefix} has unexpected key '{f}'")
    if "enforced_at" in c and not isinstance(c["enforced_at"], str):
        errs.append(f"{prefix}.enforced_at must be a string")
    if "in_transit" in c and isinstance(c["in_transit"], dict):
        it = c["in_transit"]
        for f in ("tls", "cert_verification", "does_not_defend"):
            if f not in it:
                errs.append(f"{prefix}.in_transit missing '{f}'")
        for f in sorted(set(it) - IN_TRANSIT_ALLOWED_KEYS):
            errs.append(f"{prefix}.in_transit has unexpected key '{f}'")
        if "cert_verification" in it and it["cert_verification"] not in CERT_VERIFICATION_VALUES:
            errs.append(f"{prefix}.in_transit.cert_verification must be on|off")
        if "min_tls_version" in it and it["min_tls_version"] not in MIN_TLS_VERSION_VALUES:
            errs.append(
                f"{prefix}.in_transit.min_tls_version invalid: {it.get('min_tls_version')!r}"
            )
        if "pqc_kex" in it and it["pqc_kex"] not in PQC_KEX_VALUES:
            errs.append(f"{prefix}.in_transit.pqc_kex invalid: {it.get('pqc_kex')!r}")
        if "pqc_evidence" in it:
            pe = it["pqc_evidence"]
            if not isinstance(pe, str) or len(pe) < MIN_ANCHOR_LEN:
                errs.append(
                    f"{prefix}.in_transit.pqc_evidence must be a string (>= {MIN_ANCHOR_LEN} chars)"
                )
        if "exception" in it:
            errs.extend(_validate_exception(it["exception"], f"{prefix}.in_transit"))
        if "pqc_exception" in it:
            errs.extend(
                _validate_exception(it["pqc_exception"], f"{prefix}.in_transit", key="pqc_exception")
            )
    elif "in_transit" in c:
        errs.append(f"{prefix}.in_transit must be an object")
    return errs


def _validate_asymmetric_primitive(p: dict, i: int) -> list[str]:
    errs: list[str] = []
    prefix = f"asymmetric_primitives[{i}]"
    if not isinstance(p, dict):
        return [f"{prefix} must be an object"]
    for f in ASYM_REQUIRED_KEYS:
        if f not in p:
            errs.append(f"{prefix} missing '{f}'")
    for f in sorted(set(p) - ASYM_ALLOWED_KEYS):
        errs.append(f"{prefix} has unexpected key '{f}'")
    for f in ("primitive", "algorithm", "enforced_at", "disclosed_as"):
        if f in p and not (isinstance(p[f], str) and p[f].strip()):
            errs.append(f"{prefix}.{f} must be a non-empty string")
    if "class" in p and p["class"] not in ASYM_CLASS_VALUES:
        errs.append(f"{prefix}.class invalid: {p.get('class')!r}")
    if "pqc_status" in p and p["pqc_status"] not in ASYM_PQC_STATUS_VALUES:
        errs.append(f"{prefix}.pqc_status invalid: {p.get('pqc_status')!r}")
    if "does_not_defend" in p and not (
        isinstance(p["does_not_defend"], str) and len(p["does_not_defend"]) >= MIN_ANCHOR_LEN
    ):
        errs.append(f"{prefix}.does_not_defend must be a string (>= {MIN_ANCHOR_LEN} chars)")
    if "tracking_issue" in p and not (
        isinstance(p["tracking_issue"], str) and TRACKING_ISSUE_RE.fullmatch(p["tracking_issue"])
    ):
        errs.append(f"{prefix}.tracking_issue must match ^#[0-9]+$")
    if "notes" in p and not (isinstance(p["notes"], str) and p["notes"].strip()):
        errs.append(f"{prefix}.notes must be a non-empty string")
    return errs


def _validate_endpoint_item(
    item,
    prefix: str,
    allowed_keys: frozenset[str],
    kex_values: set[str],
) -> list[str]:
    errs: list[str] = []
    if not isinstance(item, dict):
        return [f"{prefix} must be an object"]
    for req in ("host", "expected_kex_group"):
        if req not in item:
            errs.append(f"{prefix} missing '{req}'")
    for extra in sorted(set(item) - allowed_keys):
        errs.append(f"{prefix} has unexpected key '{extra}'")
    if "host" in item:
        h = item["host"]
        if not isinstance(h, str) or not SAFE_HOST_RE.fullmatch(h):
            errs.append(f"{prefix}.host invalid: {h!r}")
    if "port" in item:
        port = item["port"]
        if not isinstance(port, int) or isinstance(port, bool) or not (1 <= port <= 65535):
            errs.append(f"{prefix}.port must be an integer 1..65535")
    if "expected_kex_group" in item and item["expected_kex_group"] not in kex_values:
        errs.append(f"{prefix}.expected_kex_group invalid: {item.get('expected_kex_group')!r}")
    return errs


def _validate_provider(p: dict, i: int) -> list[str]:
    errs: list[str] = []
    prefix = f"providers[{i}]"
    if not isinstance(p, dict):
        return [f"{prefix} must be an object"]
    for f in PROVIDER_REQUIRED_KEYS:
        if f not in p:
            errs.append(f"{prefix} missing '{f}'")
    for f in sorted(set(p) - PROVIDER_ALLOWED_KEYS):
        errs.append(f"{prefix} has unexpected key '{f}'")
    for f in ("provider", "compliance_posture_key"):
        if f in p and not (isinstance(p[f], str) and p[f].strip()):
            errs.append(f"{prefix}.{f} must be a non-empty string")
    if "tier" in p and p["tier"] not in PROVIDER_TIER_VALUES:
        errs.append(f"{prefix}.tier invalid: {p.get('tier')!r}")
    if "dpa_status" in p and p["dpa_status"] not in PROVIDER_DPA_STATUS_VALUES:
        errs.append(f"{prefix}.dpa_status invalid: {p.get('dpa_status')!r}")
    if "retrieved_on" in p and not iso_date(p.get("retrieved_on")):
        errs.append(f"{prefix}.retrieved_on must be a real YYYY-MM-DD date")
    if "expenses_provider" in p and not (
        isinstance(p["expenses_provider"], str) and p["expenses_provider"].strip()
    ):
        errs.append(f"{prefix}.expenses_provider must be a non-empty string")
    if "procurement_status" in p and p["procurement_status"] not in PROVIDER_PROCUREMENT_STATUS_VALUES:
        errs.append(f"{prefix}.procurement_status invalid: {p.get('procurement_status')!r}")
    if "tls_endpoints" in p:
        eps = p["tls_endpoints"]
        if not isinstance(eps, list) or not eps:
            errs.append(f"{prefix}.tls_endpoints must be a non-empty list")
        else:
            for j, ep in enumerate(eps):
                errs.extend(
                    _validate_endpoint_item(
                        ep, f"{prefix}.tls_endpoints[{j}]", TLS_ENDPOINT_ALLOWED_KEYS, TLS_ENDPOINT_KEX_VALUES
                    )
                )
    if "ssh_endpoints" in p:
        eps = p["ssh_endpoints"]
        if not isinstance(eps, list) or not eps:
            errs.append(f"{prefix}.ssh_endpoints must be a non-empty list")
        else:
            for j, ep in enumerate(eps):
                errs.extend(
                    _validate_endpoint_item(
                        ep, f"{prefix}.ssh_endpoints[{j}]", SSH_ENDPOINT_ALLOWED_KEYS, SSH_ENDPOINT_KEX_VALUES
                    )
                )
    if "expected_kex_group" in p and p["expected_kex_group"] not in PROVIDER_EXPECTED_KEX_VALUES:
        errs.append(f"{prefix}.expected_kex_group invalid: {p.get('expected_kex_group')!r}")
    if "at_rest_pqc_status" in p and p["at_rest_pqc_status"] not in PROVIDER_AT_REST_PQC_VALUES:
        errs.append(f"{prefix}.at_rest_pqc_status invalid: {p.get('at_rest_pqc_status')!r}")
    if "signing_pqc_status" in p and p["signing_pqc_status"] not in PROVIDER_SIGNING_PQC_VALUES:
        errs.append(f"{prefix}.signing_pqc_status invalid: {p.get('signing_pqc_status')!r}")
    if "roadmap_url" in p and not (
        isinstance(p["roadmap_url"], str) and ROADMAP_URL_RE.fullmatch(p["roadmap_url"])
    ):
        errs.append(f"{prefix}.roadmap_url must be https://... or 'none-published'")
    if "target_date" in p:
        td = p["target_date"]
        if not (isinstance(td, str) and TARGET_DATE_RE.fullmatch(td)) or (
            len(td) == 10 and td[4] == "-" and td[7] == "-" and iso_date(td) is None
        ):
            errs.append(f"{prefix}.target_date must be YYYY-MM-DD, YYYY-Q[1-4], YYYY, or 'unannounced'")
    if "verify_by" in p and not iso_date(p.get("verify_by")):
        errs.append(f"{prefix}.verify_by must be a real YYYY-MM-DD date")
    if "contract_renewal_date" in p and not iso_date(p.get("contract_renewal_date")):
        errs.append(f"{prefix}.contract_renewal_date must be a real YYYY-MM-DD date")
    if "tracking_issue" in p and not (
        isinstance(p["tracking_issue"], str) and TRACKING_ISSUE_RE.fullmatch(p["tracking_issue"])
    ):
        errs.append(f"{prefix}.tracking_issue must match ^#[0-9]+$")
    if "notes" in p and not (isinstance(p["notes"], str) and p["notes"].strip()):
        errs.append(f"{prefix}.notes must be a non-empty string")
    return errs


def _validate_soleur_endpoint(ep: dict, i: int) -> list[str]:
    errs: list[str] = []
    prefix = f"soleur_endpoints[{i}]"
    if not isinstance(ep, dict):
        return [f"{prefix} must be an object"]
    for f in SOLEUR_ENDPOINT_REQUIRED_KEYS:
        if f not in ep:
            errs.append(f"{prefix} missing '{f}'")
    for f in sorted(set(ep) - SOLEUR_ENDPOINT_ALLOWED_KEYS):
        errs.append(f"{prefix} has unexpected key '{f}'")
    if "host" in ep:
        h = ep["host"]
        if not isinstance(h, str) or not SAFE_HOST_RE.fullmatch(h):
            errs.append(f"{prefix}.host invalid: {h!r}")
    if "port" in ep:
        port = ep["port"]
        if not isinstance(port, int) or isinstance(port, bool) or not (1 <= port <= 65535):
            errs.append(f"{prefix}.port must be an integer 1..65535")
    if "protocol" in ep and ep["protocol"] not in SOLEUR_ENDPOINT_PROTOCOL_VALUES:
        errs.append(f"{prefix}.protocol invalid: {ep.get('protocol')!r}")
    if "expected_kex_group" in ep and ep["expected_kex_group"] not in SOLEUR_ENDPOINT_KEX_VALUES:
        errs.append(f"{prefix}.expected_kex_group invalid: {ep.get('expected_kex_group')!r}")
    if "probe_status" in ep and ep["probe_status"] not in SOLEUR_ENDPOINT_PROBE_STATUS_VALUES:
        errs.append(f"{prefix}.probe_status invalid: {ep.get('probe_status')!r}")
    if "tracking_issue" in ep and not (
        isinstance(ep["tracking_issue"], str) and TRACKING_ISSUE_RE.fullmatch(ep["tracking_issue"])
    ):
        errs.append(f"{prefix}.tracking_issue must match ^#[0-9]+$")
    if "notes" in ep and not (isinstance(ep["notes"], str) and ep["notes"].strip()):
        errs.append(f"{prefix}.notes must be a non-empty string")
    return errs


def validate_ledger(ledger) -> list[str]:
    if not isinstance(ledger, dict):
        return ["ledger root must be an object"]
    extra = set(ledger.keys()) - set(REQUIRED_TOP) - set(OPTIONAL_TOP)
    errs: list[str] = []
    if extra:
        errs.append(f"unexpected top-level keys: {sorted(extra)}")
    for k in REQUIRED_TOP:
        if k not in ledger:
            errs.append(f"missing required top-level key '{k}'")
    if errs:
        return errs  # can't safely walk further

    sv = ledger.get("schema_version")
    if isinstance(sv, bool) or sv != 1:
        errs.append("schema_version must be 1")

    if "live_coverage_floor" in ledger:
        lcf = ledger["live_coverage_floor"]
        # bool is an int subclass; reject it explicitly so `true` is not read as 1.
        if not isinstance(lcf, int) or isinstance(lcf, bool) or lcf < 0:
            errs.append("live_coverage_floor must be a non-negative integer")

    if not isinstance(ledger["store_classes"], dict):
        errs.append("store_classes must be an object")
    else:
        for t, v in ledger["store_classes"].items():
            if not isinstance(v, dict) or "kind" not in v or "mechanisms" not in v:
                errs.append(f"store_classes.{t} missing kind/mechanisms")
                continue
            for f in sorted(set(v) - STORE_CLASS_ALLOWED_KEYS):
                errs.append(f"store_classes.{t} has unexpected key '{f}'")
            if v["kind"] not in STORE_CLASS_KIND_ENUM:
                errs.append(f"store_classes.{t}.kind invalid: {v['kind']!r}")
            if (
                not isinstance(v["mechanisms"], list)
                or not v["mechanisms"]
                or any(not isinstance(m, str) or not m for m in v["mechanisms"])
            ):
                errs.append(
                    f"store_classes.{t}.mechanisms must be a non-empty list of strings"
                )

    if not isinstance(ledger["non_store_types"], list):
        errs.append("non_store_types must be a list")
    if not isinstance(ledger["non_iac_stores"], list):
        errs.append("non_iac_stores must be a list")

    if not isinstance(ledger["stores"], list):
        errs.append("stores must be a list")
    else:
        for i, s in enumerate(ledger["stores"]):
            errs.extend(_validate_store(s, i))

    if not isinstance(ledger["connections"], list):
        errs.append("connections must be a list")
    else:
        for i, c in enumerate(ledger["connections"]):
            errs.extend(_validate_connection(c, i))

    if "asymmetric_primitives" in ledger:
        if not isinstance(ledger["asymmetric_primitives"], list):
            errs.append("asymmetric_primitives must be a list")
        else:
            seen_prims: set[str] = set()
            for i, p in enumerate(ledger["asymmetric_primitives"]):
                errs.extend(_validate_asymmetric_primitive(p, i))
                if isinstance(p, dict) and isinstance(p.get("primitive"), str) and p["primitive"]:
                    if p["primitive"] in seen_prims:
                        errs.append(
                            f"asymmetric_primitives[{i}].primitive duplicate '{p['primitive']}'"
                        )
                    seen_prims.add(p["primitive"])

    if "providers" in ledger:
        if not isinstance(ledger["providers"], list):
            errs.append("providers must be a list")
        else:
            seen_provs: set[str] = set()
            for i, p in enumerate(ledger["providers"]):
                errs.extend(_validate_provider(p, i))
                if isinstance(p, dict) and isinstance(p.get("provider"), str) and p["provider"]:
                    if p["provider"] in seen_provs:
                        errs.append(f"providers[{i}].provider duplicate '{p['provider']}'")
                    seen_provs.add(p["provider"])

    if "soleur_endpoints" in ledger:
        if not isinstance(ledger["soleur_endpoints"], list):
            errs.append("soleur_endpoints must be a list")
        else:
            for i, ep in enumerate(ledger["soleur_endpoints"]):
                errs.extend(_validate_soleur_endpoint(ep, i))

    return errs

