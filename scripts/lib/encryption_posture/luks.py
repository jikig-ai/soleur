"""R1 guest-side LUKS volume binding, apparatus, key-chain, and bind-mount checks."""

from __future__ import annotations

import re
from pathlib import Path, PurePosixPath

from .constants import KEY_CHAIN_FIELDS
from .infra import (
    _enforcement_view,
    _infra_view,
    _map_attr,
    _resolve_confined_path,
    _template_map,
    _top_attr,
    _unique_decl,
    attr_sites,
    decl_blocks,
    find_declarations,
    hcl_views,
    line_comment_view,
    parse_address,
    read_text,
)
from .luks_cipher import (
    _cached_luksformat,
    _extract_luksformat_invocations,
    _luksopen_positionals,
    check_luks_cipher_flags,
)

# --- R1: guest-side LUKS apparatus resolution --------------------------------


def attachment_binds_volume(attach_code: str, attach_skel: str, volume_addr: str) -> bool:
    """Structural check: does this attachment's ONE top-level `volume_id` argument literally reference
    the claimed volume resource? (Not name-similarity - a literal HCL ref; a string or a nested map
    key spelling `volume_id = <volume>.id` is not an argument.)"""
    parsed = parse_address(volume_addr)
    if not parsed:
        return False
    vtype, vname = parsed
    vid = [v for d, v in attr_sites(attach_code, attach_skel, "volume_id") if d == 1]
    return len(vid) == 1 and bool(re.fullmatch(rf"{re.escape(vtype)}\.{re.escape(vname)}\.id", vid[0]))


def file_has_secret_pair(text: str) -> bool:
    return bool(re.search(r'resource\s+"random_password"', text)) and bool(
        re.search(r'resource\s+"doppler_secret"', text)
    )


def resolve_mapper_operand(file_text: str, raw_token: str) -> str | None:
    """A literal token resolves to itself. A `$VAR` / `${VAR}` token resolves
    ONE level via a same-file `VAR="${OTHER:-default}"` or `VAR="literal"`
    assignment, taking the `:-` default literal (R1). Anything requiring a
    second level, or with no assignment found, is unresolved (None)."""
    tok = raw_token.strip()
    # Defensive: shlex.split (the caller's tokenizer) already strips a
    # balanced pair of surrounding double-quotes, but strip again here so this
    # function is correct even if a caller ever hands it a raw, un-tokenized
    # operand like `"$MAPPER_NAME"`.
    if len(tok) >= 2 and tok.startswith('"') and tok.endswith('"'):
        tok = tok[1:-1]
    if not tok.startswith("$"):
        return tok
    varname = tok[1:].strip("{}")
    m = re.search(
        rf'\b{re.escape(varname)}\s*=\s*"\$\{{[A-Za-z_][A-Za-z0-9_]*:-([^}}"]*)\}}"',
        file_text,
    )
    if m:
        return m.group(1)
    m2 = re.search(rf'\b{re.escape(varname)}\s*=\s*"([^"$]+)"', file_text)
    if m2:
        return m2.group(1)
    return None


def apparatus_mappers(
    text: str,
    resolve,
    raw_text: str | None = None,
    is_yaml: bool = False,
    invocations: list[list[str]] | None = None,
) -> set[str]:
    """Every mapper a `cryptsetup luksOpen ... <device> <mapper>` site in `text` resolves to, for a
    text that ALSO carries a `cryptsetup ... luksFormat` (parsed via the shared quote-aware
    `_extract_luksformat_invocations` extractor used by Guard 4). Scans EVERY luksOpen occurrence
    (re.finditer): a file may carry a second, mapper-less luksOpen (a `--test-passphrase` escrow
    probe) ahead of or behind the real one. `resolve(text, operand)` is the operand resolver."""
    mappers: set[str] = set()
    if invocations is None:
        invocations, _errs = _extract_luksformat_invocations(
            raw_text if raw_text is not None else text, is_yaml=is_yaml
        )
    if not invocations:
        return mappers
    for m in re.finditer(r"cryptsetup\s+luksOpen\b([^\n]*)", text):
        positionals = _luksopen_positionals(m.group(1))
        if len(positionals) < 2:
            continue  # no mapper operand at this site (e.g. --test-passphrase)
        mapper = resolve(text, positionals[-1])
        if mapper is not None:
            mappers.add(mapper)
    return mappers


def scan_apparatus(
    infra_files: list[Path], cache: dict
) -> dict[str, list[Path]]:
    """resolved_mapper -> [files] having BOTH a `cryptsetup ... luksFormat` AND a
    `cryptsetup luksOpen ... <device> <mapper>` site, keyed by the resolved mapper. Cached per
    `infra_files` tuple (mirroring `scan_mount_evidence`)."""
    key = ("apparatus", tuple(infra_files))
    if key not in cache:
        result: dict[str, list[Path]] = {}
        for f in infra_files:
            raw = cache.get(f)
            if raw is None:
                raw = read_text(f)
                cache[f] = raw
            invocations, _errs = _cached_luksformat(f, raw, cache)
            if not invocations:
                continue
            for mapper in apparatus_mappers(
                _infra_view(f, cache), resolve_mapper_operand, invocations=invocations
            ):
                result.setdefault(mapper, []).append(f)
        cache[key] = result
    return cache[key]


_MAPPER_PATH_RE = re.compile(r"/dev/mapper/([\w-]+)")
_MOUNT_LINE_RE = re.compile(r"[ \t]*MOUNT=")
_MAPPER_LINE_RE = re.compile(r"[ \t]*MAPPER=/dev/mapper/")


def mount_evidence(text: str, fstab_shaped: bool = False) -> list[tuple[str, str]]:
    """[(mapper name, 'fstab'|'gate')]: an fstab-context `/dev/mapper/<name>` line, OR a
    `MAPPER=/dev/mapper/<name>` line paired with a `MOUNT=` line in the same text. `fstab_shaped` adds
    the arm only a PINNED file is read with: an fstab-shaped line held in a variable assignment."""
    found: list[tuple[str, str]] = []
    lines = text.splitlines()
    has_mount_line = any(_MOUNT_LINE_RE.match(ln) for ln in lines)
    for ln in lines:
        fstab_ctx = "fstab" in ln
        for m in _MAPPER_PATH_RE.finditer(ln):
            if fstab_ctx:
                found.append((m.group(1), "fstab"))
            elif has_mount_line and _MAPPER_LINE_RE.match(ln):
                found.append((m.group(1), "gate"))
        # MUTATION-TARGET: MB-L2 start (fstab-shaped mount evidence in a variable assignment)
        if fstab_shaped:
            fm = _FSTAB_SHAPED.match(ln)
            if fm:
                found.append((fm.group(2), "fstab"))
        # MUTATION-TARGET: MB-L2 end
    return found


def scan_mount_evidence(
    infra_files: list[Path], cache: dict
) -> dict[str, list[tuple[Path, str]]]:
    """mapper_name -> [(file, 'fstab'|'gate')] over the comment-stripped infra files."""
    key = ("mount-evidence", tuple(infra_files))
    if key not in cache:
        result: dict[str, list[tuple[Path, str]]] = {}
        for f in infra_files:
            for name, kind in mount_evidence(_infra_view(f, cache)):
                result.setdefault(name, []).append((f, kind))
        cache[key] = result
    return cache[key]


def check_singleton_binding(
    store_addr: str,
    db: dict,
    attach_code: str,
    attach_skel: str,
    attach_file_text: str,
    fails: list[str],
) -> bool:
    vol_addr = db["volume"]
    attach_addr = db["attachment"]
    # MUTATION-TARGET: MB-8 start (R1 volume-identity binding — the false-PASS
    # blocker. Both sub-checks below are what stops a plaintext row from
    # citing a sibling volume's LUKS apparatus.)
    if not attachment_binds_volume(attach_code, attach_skel, vol_addr):
        fails.append(
            f"FAIL: {store_addr} device_binding.attachment {attach_addr} does "
            f"not attach device_binding.volume {vol_addr} -> fix device_binding "
            "to a real, matching volume/attachment pair"
        )
        return False
    if not file_has_secret_pair(attach_file_text):
        fails.append(
            f"FAIL: {store_addr} device_binding.attachment {attach_addr} has no "
            "co-located random_password+doppler_secret pair -> citation belongs "
            f"to a different volume; fix device_binding or provision the LUKS "
            f"apparatus for {vol_addr}"
        )
        return False
    # MUTATION-TARGET: MB-8 end
    return True


def check_global_apparatus(
    store_addr: str,
    mapper: str,
    infra_files: list[Path],
    cache: dict[Path, str],
    fails: list[str],
) -> bool:
    """The generic citation resolution: any file under apps/*/infra/ that opens the mapper, and any
    file that mounts it. Used for rows that pin no apparatus (every singleton row today)."""
    # MUTATION-TARGET: MB-2 start (citation resolution: apparatus + mount
    # evidence — accepting the row's word instead of resolving it.)
    apparatus = scan_apparatus(infra_files, cache)
    if mapper not in apparatus:
        fails.append(
            f"FAIL: {store_addr} device_binding.mapper '{mapper}' does not "
            "resolve to any cryptsetup luksFormat+luksOpen apparatus under "
            "apps/*/infra/ -> verify the luksOpen operand (after <=1 level of "
            "${VAR:-default} resolution) equals device_binding.mapper"
        )
        return False

    evidence = scan_mount_evidence(infra_files, cache)
    if mapper not in evidence:
        if evidence:
            found_mappers = sorted(evidence.keys())
            fails.append(
                f"FAIL: {store_addr} mapper mismatch: luksOpen resolves to "
                f"'{mapper}' but mount/fstab evidence names {found_mappers} -> "
                "make the mapper in the mount/fstab evidence match "
                "device_binding.mapper"
            )
        else:
            fails.append(
                f"FAIL: {store_addr} device_binding.mapper '{mapper}' has no "
                "/etc/fstab or MAPPER=/MOUNT= gate evidence under "
                "apps/*/infra/ -> add an fstab line or a "
                f"MAPPER=/dev/mapper/{mapper} + MOUNT=<path> gate pair"
            )
        return False
    # MUTATION-TARGET: MB-2 end
    return True


def check_luks_row(
    row: dict,
    tf_files: list[Path],
    infra_files: list[Path],
    cache: dict[Path, str],
    fails: list[str],
    repo_root: Path,
    checked_luks_cipher_files: set[Path] | None = None,
) -> None:
    store_addr = row["store"]
    db = row.get("device_binding")
    if not db:
        fails.append(
            f"FAIL: {store_addr} mechanism:luks requires device_binding"
            "{volume,attachment,mapper} -> add device_binding to the stores[] row"
        )
        return
    vol_addr = db["volume"]
    attach_addr = db["attachment"]
    mapper = db["mapper"]

    # The row's volume IS the store it ledgers: a row for one volume cannot cite a sibling volume's
    # binding (the #6588 shape, one level up). No mutation row: with the sibling's own luks row in the
    # ledger the password-claim guard (MB-L5) fires on the same input, so deleting this check is an
    # equivalent mutant on every fixture that can reach it; WC-25 pins the message.
    if vol_addr != store_addr:
        fails.append(
            f"FAIL: {store_addr} device_binding.volume {vol_addr} must equal the store "
            f"{store_addr} -> a luks row binds its own volume, never a sibling's"
        )
        return

    # Both addresses must resolve to ONE declaration on the comment-free code view: routing between the
    # indexed and singleton arms reads that declaration, so a decoy (a singleton-shaped copy in an
    # earlier-sorted root, a ghost block) must not be able to choose the arm.
    vol_decls = find_declarations(tf_files, vol_addr, cache)
    att_decls = find_declarations(tf_files, attach_addr, cache)
    if not vol_decls or not att_decls:
        fails.append(
            f"FAIL: {store_addr} device_binding volume/attachment "
            f"({vol_addr}/{attach_addr}) does not resolve to a real Terraform "
            "resource -> fix device_binding to reference real resources"
        )
        return
    # MUTATION-TARGET: MB-L11 start (routing reads ONE declaration; a decoy cannot choose the arm)
    if len(vol_decls) != 1 or len(att_decls) != 1:
        fails.append(
            f"FAIL: {store_addr} device_binding volume {vol_addr} ({len(vol_decls)} declaration(s)) "
            f"or attachment {attach_addr} ({len(att_decls)}) is declared more than once across the "
            "scan scope -> an address must resolve exactly once, or the binding is ambiguous"
        )
        return
    # MUTATION-TARGET: MB-L11 end
    attach_file, attach_code, attach_skel = att_decls[0]

    vparsed = parse_address(vol_addr) or ("", "")
    indexed = any(
        d == 1 and re.match(rf"{re.escape(vparsed[0])}\.{re.escape(vparsed[1])}\s*\[", v)
        for d, v in attr_sites(attach_code, attach_skel, "volume_id")
    )
    ctx: dict | None = None
    if indexed:
        ctx = check_indexed_binding(store_addr, db, tf_files, cache, fails)
        if ctx is None:
            return
        missing = False
        # MUTATION-TARGET: MB-L8a start (an indexed row names the apparatus it relies on)
        if not db.get("apparatus"):
            fails.append(
                f"FAIL: {store_addr} indexed binding (the attachment's volume_id is "
                f"{vol_addr}[...]) requires apparatus -> pin the file that holds this volume's "
                "cryptsetup luksFormat and luksOpen"
            )
            missing = True
        # MUTATION-TARGET: MB-L8a end
        # MUTATION-TARGET: MB-L8b start (an indexed row names its passphrase custody)
        if not db.get("key_chain"):
            fails.append(
                f"FAIL: {store_addr} indexed binding (the attachment's volume_id is "
                f"{vol_addr}[...]) requires key_chain -> name the consumer, token, secret and "
                "password the host reads the key through"
            )
            missing = True
        # MUTATION-TARGET: MB-L8b end
        if missing:
            return
    else:
        if db.get("apparatus") or db.get("key_chain"):
            fails.append(
                f"FAIL: {store_addr} device_binding.apparatus and key_chain apply to an indexed "
                f"binding only, and the attachment's volume_id is not {vol_addr}[...] (read from "
                f"the one declaration of {attach_addr}) -> remove them from a singleton row, or "
                "fix the attachment"
            )
            return
        # The binding is read from the CODE view: a commented-out `volume_id = <volume>.id` must not
        # satisfy it while the live line is something else (an indexed or wrapped form).
        if not check_singleton_binding(
            store_addr, db, attach_code, attach_skel, hcl_views(cache[attach_file])[0], fails
        ):
            return

    # An indexed row cannot reach here without both keys (MB-L8a/b refuse it above); the `.get`s keep
    # this block total, so removing a mandatory-key check degrades to the name join instead of crashing.
    kc_ctx: dict | None = None
    if ctx is not None and db.get("key_chain"):
        kc_ctx = check_key_chain(store_addr, db, ctx, tf_files, cache, fails)
        if kc_ctx is None:
            return
    if db.get("apparatus"):
        if not check_pinned_apparatus(
            store_addr, db, kc_ctx, infra_files, repo_root, cache, fails
        ):
            return
        apparatus_files = [repo_root / db["apparatus"]]
    else:
        if not check_global_apparatus(store_addr, mapper, infra_files, cache, fails):
            return
        apparatus_files = scan_apparatus(infra_files, cache).get(mapper, [])
    check_luks_cipher_flags(
        store_addr,
        apparatus_files,
        repo_root,
        cache,
        fails,
        require_non_empty=True,
        checked_files=checked_luks_cipher_files,
    )


def check_bind_mounted_luks_row(
    row: dict,
    stores_by_name: dict[str, list[dict]],
    ledger: dict,
    tf_inventory: dict[str, list[str]],
    infra_files: list[Path],
    cache: dict,
    fails: list[str],
    repo_root: Path,
) -> None:
    """R-PR3C-LEDGER-LUKS (#13365): verify a non-IaC mechanism:luks row backed
    by bind mounts onto one or more IaC device_binding LUKS volumes."""
    store_addr = row["store"]
    bmo = row["bind_mounted_onto"]
    mapper = bmo["mapper"]

    parsed = parse_address(store_addr)
    store_type = parsed[0] if parsed else ""
    tf_addrs = {addr for addrs in tf_inventory.values() for addr in addrs}
    # MUTATION-TARGET: MB-B1 start (hard IaC partition — no Terraform store_classes type or inventoried resource may use bind_mounted_onto)
    if store_type in ledger["store_classes"] or store_addr in tf_addrs:
        fails.append(
            f"FAIL: {store_addr} is an IaC-managed resource and cannot use "
            "bind_mounted_onto -> use device_binding for IaC store_classes / "
            "Terraform-inventoried resources"
        )
        return
    # MUTATION-TARGET: MB-B1 end

    # MUTATION-TARGET: MB-B2 start (direct LUKS backing-store and mapper join — rejects plaintext, missing/dup/self, transitive bind_mounted_onto, and mapper mismatch)
    for target_store in bmo["stores"]:
        if target_store == store_addr:
            fails.append(
                f"FAIL: {store_addr} bind_mounted_onto.stores cannot reference itself "
                f"({target_store}) -> reference the backing host device_binding luks store(s)"
            )
            return
        matches = stores_by_name.get(target_store, [])
        if len(matches) != 1:
            fails.append(
                f"FAIL: {store_addr} bind_mounted_onto.stores target '{target_store}' "
                f"resolved to {len(matches)} ledger row(s) (expected 1) -> reference an "
                "existing unique device_binding luks row"
            )
            return
        t_row = matches[0]
        t_mech = t_row["at_rest"]["mechanism"]
        t_db = t_row.get("device_binding")
        if t_mech != "luks" or not t_db:
            fails.append(
                f"FAIL: {store_addr} bind_mounted_onto.stores target '{target_store}' "
                f"is not a direct device_binding luks row (mechanism={t_mech!r}, "
                f"has_device_binding={bool(t_db)}) -> a bind-mounted row must be backed "
                "directly by mechanism:luks store(s) carrying device_binding"
            )
            return
        if t_db["mapper"] != mapper:
            fails.append(
                f"FAIL: {store_addr} bind_mounted_onto.mapper '{mapper}' does not match "
                f"backing store '{target_store}' device_binding.mapper '{t_db['mapper']}' "
                "-> make bind_mounted_onto.mapper match every backing store's device_binding.mapper"
            )
            return
    # MUTATION-TARGET: MB-B2 end

    infra_file_set = set(infra_files)
    for mp in bmo["mount_points"]:
        mp_path = mp["file"]
        target = _resolve_confined_path(
            mp_path, repo_root, infra_file_set=infra_file_set
        )
        if target is None:
            fails.append(
                f"FAIL: {store_addr} bind_mounted_onto.mount_points file '{mp_path}' "
                "must be a canonical relative path to a regular file under apps/*/infra/ "
                "(no '..', '.', '//' or symlink) -> fix the mount_points path"
            )
            continue
        view = _infra_view(target, cache)
        min_occ = mp["min_occurrences"]
        # MUTATION-TARGET: MB-B3 start (comment-stripped -v bind-mount verification)
        for cpath in mp["container_paths"]:
            pat = re.compile(
                rf"(?:^|[ \t])-v[ \t]+[\"']?(?=[/$])(?!(?:/|\$)[\"']?:)(?:\$\{{[^}}\s\"']+\}}|[^\s\"':$]|\$(?!\{{))+[\"']?:{re.escape(cpath)}(?::[^\s\"']+)?[\"']?(?=[ \t]|\\|$)",
                re.MULTILINE,
            )
            count = len(pat.findall(view))
            if count < min_occ:
                fails.append(
                    f"FAIL: {store_addr} bind_mounted_onto mount_points {mp_path} has "
                    f"{count} '-v ...:{cpath}' bind-mount(s) (expected >= {min_occ}) -> "
                    f"verify the container bind mount for {cpath} is present and uncommented"
                )
        # MUTATION-TARGET: MB-B3 end
        # MUTATION-TARGET: MB-B4 start (host-side LUKS mapper pin in every mount_points file)
        mapper_dev = f"/dev/mapper/{mapper}"
        if not re.search(rf"/dev/mapper/{re.escape(mapper)}(?![\w.-])", view):
            fails.append(
                f"FAIL: {store_addr} bind_mounted_onto mount_points {mp_path} does not "
                f"reference '{mapper_dev}' (comment-stripped) -> verify the host-side "
                f"LUKS mapper pin '{mapper_dev}' is present and uncommented in {mp_path}"
            )
        # MUTATION-TARGET: MB-B4 end

    for eb in bmo["enforced_by"]:
        eb_path = eb["file"]
        target = _resolve_confined_path(eb_path, repo_root, require_apps=True)
        if target is None:
            fails.append(
                f"FAIL: {store_addr} bind_mounted_onto.enforced_by file '{eb_path}' "
                "must be a canonical relative path to a regular file under apps/ "
                "(at least apps/<app>/<file>, no '..', '.', '//' or symlink) -> "
                "fix the enforced_by path"
            )
            continue
        view = _enforcement_view(target, cache)
        # MUTATION-TARGET: MB-B5 start (comment-stripped enforcement anchor verification)
        for anchor in eb["anchors"]:
            if anchor not in view:
                fails.append(
                    f"FAIL: {store_addr} bind_mounted_onto enforced_by {eb_path} is "
                    f"missing anchor '{anchor}' (comment-stripped) -> restore the "
                    f"enforcement anchor in {eb_path} or update the ledger"
                )
        # MUTATION-TARGET: MB-B5 end


def check_indexed_binding(
    store: str, db: dict, tf_files: list[Path], cache: dict, fails: list[str]
) -> dict | None:
    """The indexed arm of the volume binding: `volume_id = <vtype>.<vname>[each.key].id`, accepted
    only when the volume and the attachment each carry exactly one `for_each` and the two
    expressions are identical. Returns what later checks need, or None after appending a FAIL."""
    vol_addr, att_addr = db["volume"], db["attachment"]
    vtype, vname = parse_address(vol_addr) or ("", "")
    vol = _unique_decl(store, "indexed binding: volume", vol_addr, tf_files, cache, fails)
    att = _unique_decl(store, "indexed binding: attachment", att_addr, tf_files, cache, fails)
    if not vol or not att:
        return None
    (_vf, vcode, vskel), (_af, acode, askel) = vol, att
    exprs: dict[str, str] = {}
    for label, code, skel in (("volume", vcode, vskel), ("attachment", acode, askel)):
        sites = attr_sites(code, skel, "for_each")
        nested = any(d > 1 for d, _ in sites)
        if label == "attachment":
            nested = nested or any(d > 1 for d, _ in attr_sites(code, skel, "volume_id"))
        if nested:
            fails.append(
                f"FAIL: {store} indexed binding: for_each or volume_id inside a nested block of "
                f"the {label} -> the extractor cannot read it, so the row fails closed"
            )
            return None
        if len(sites) != 1:
            fails.append(
                f"FAIL: {store} indexed binding requires one identical for_each on the volume and "
                f"the attachment; the {label} carries {len(sites)} -> declare exactly one"
            )
            return None
        exprs[label] = sites[0][1]
    # MUTATION-TARGET: MB-L1 start (the two for_each expressions must be the same set)
    if exprs["volume"] != exprs["attachment"]:
        fails.append(
            f"FAIL: {store} indexed binding requires one identical for_each on the volume and the "
            f"attachment: {exprs['volume']!r} vs {exprs['attachment']!r} -> make them the same "
            "expression"
        )
        return None
    # MUTATION-TARGET: MB-L1 end
    vid = attr_sites(acode, askel, "volume_id")
    if len(vid) != 1 or not re.fullmatch(
        rf"{re.escape(vtype)}\.{re.escape(vname)}\[each\.key\]\.id", vid[0][1]
    ):
        fails.append(
            f"FAIL: {store} device_binding.attachment {att_addr} does not attach "
            f"device_binding.volume {vol_addr} -> the only indexed form accepted is "
            f"volume_id = {vol_addr}[each.key].id"
        )
        return None
    return {"attach_code": acode, "attach_skel": askel}


def check_key_chain(
    store: str, db: dict, ctx: dict, tf_files: list[Path], cache: dict, fails: list[str]
) -> dict | None:
    """Passphrase custody for an indexed row whose host reads the key through a fresh-boot token: the
    attachment binds the consumer host, the consumer's user_data carries the volume id and the token,
    the token and the secret sit on one Doppler config, and the secret's value is the named password.
    Each hop is a literal reference matched on the code view. Returns the consumer's declaration for
    the install hop."""
    kc = db["key_chain"]
    pw_addr = kc[KEY_CHAIN_FIELDS[3]]  # a random_password resource ADDRESS, never a credential value
    consumer = _unique_decl(store, "key_chain consumer", kc["consumer"], tf_files, cache, fails)
    token = _unique_decl(store, "key_chain token", kc["token"], tf_files, cache, fails)
    sec_decl = _unique_decl(store, "key_chain secret", kc[KEY_CHAIN_FIELDS[2]], tf_files, cache, fails)
    if not consumer or not token or not sec_decl:
        return None
    vtype, vname = parse_address(db["volume"]) or ("", "")
    # MUTATION-TARGET: MB-L10 start (the attachment binds the host whose user_data carries the key)
    sid = attr_sites(ctx["attach_code"], ctx["attach_skel"], "server_id")
    if len(sid) != 1 or not re.fullmatch(rf"{re.escape(kc['consumer'])}\[each\.key\]\.id", sid[0][1]):
        fails.append(
            f"FAIL: {store} key_chain consumer {kc['consumer']} is not the host the attachment binds "
            f"(server_id must be {kc['consumer']}[each.key].id) -> the host that reads the key must be "
            "the host the volume is attached to"
        )
        return None
    # MUTATION-TARGET: MB-L10 end
    # The volume id and the token reach the host through the consumer's `user_data` argument only; a
    # line elsewhere in the block (another attribute, a string) is not the host's input. The volume line
    # is matched on the skeleton, so a string literal cannot stand in for the reference, and the
    # reference must be the value or the true branch of a ternary (`cond ? <ref> : "retired"`).
    # Each template argument is read as ONE attribute of the templatefile map (top level of the map
    # only, value balanced across lines, a top-level comma ends it), on the skeleton so a string
    # literal can stand in for neither reference. The volume reference must be the whole value or
    # the true branch of a single ternary.
    ud_code = _top_attr(consumer[1], consumer[2], "user_data", collapse=False)
    ud_skel = _top_attr(consumer[2], consumer[2], "user_data", collapse=False)
    ud_map = _template_map(ud_code, ud_skel)
    ref = rf"{re.escape(vtype)}\.{re.escape(vname)}\[each\.key\]\.id"
    vol_val = _map_attr(ud_map, "workspaces_volume_id")
    tok_val = _map_attr(ud_map, "workspaces_luks_fresh_boot_token")
    if (
        ud_code is None
        or ud_map is None
        or vol_val is None
        or tok_val is None
        or not re.fullmatch(rf"(?:[^?]*\?\s*)?{ref}(?:\s*:[^?]*)?", vol_val)
        or tok_val != f"{kc['token']}.key"
    ):
        fails.append(
            f"FAIL: {store} key_chain consumer {kc['consumer']} user_data does not carry the volume id "
            f"line (workspaces_volume_id referencing {db['volume']}[each.key].id) and the token line "
            f"(workspaces_luks_fresh_boot_token = {kc['token']}.key) the row names -> the host that "
            "reads the key does not get this volume's id and token (both must sit inside the "
            "consumer's user_data argument)"
        )
        return None
    # MUTATION-TARGET: MB-L3 start (the token reads the config the secret is written to)
    tok_cfg = _top_attr(token[1], token[2], "config")
    sec_cfg = _top_attr(sec_decl[1], sec_decl[2], "config")
    if not tok_cfg or tok_cfg != sec_cfg:
        fails.append(
            f"FAIL: {store} key_chain token config {tok_cfg!r} differs from the secret config "
            f"{sec_cfg!r} -> the token must read the Doppler config the passphrase is written to"
        )
        return None
    # MUTATION-TARGET: MB-L3 end
    # MUTATION-TARGET: MB-L4 start (the secret's value is the named password)
    if _top_attr(sec_decl[1], sec_decl[2], "value") != f"{pw_addr}.result":
        fails.append(
            f"FAIL: {store} key_chain secret value is not {pw_addr}.result -> the secret "
            "must be written from the password the row claims"
        )
        return None
    # MUTATION-TARGET: MB-L4 end
    return {"consumer_file": consumer[0], "user_data": ud_code}


def check_password_claims(
    ledger: dict, tf_files: list[Path], cache: dict, fails: list[str]
) -> None:
    """No random_password may be claimed by two luks rows. A row's claim is its key_chain.password,
    or - for a row with no key_chain - every random_password declared in its attachment's own file.
    Keyed by (Terraform root, address): two roots may reuse a name."""
    claims: dict[tuple[Path, str], list[str]] = {}
    for row in ledger["stores"]:
        if row["at_rest"]["mechanism"] != "luks" or not row.get("device_binding"):
            continue
        db = row["device_binding"]
        att = find_declarations(tf_files, db["attachment"], cache)
        if not att:
            continue
        root = att[0][0].parent
        if db.get("key_chain"):
            addrs = [db["key_chain"][KEY_CHAIN_FIELDS[3]]]
        else:
            addrs = [
                f"random_password.{n}"
                for t, n, _c, _s in decl_blocks(att[0][0], cache)
                if t == "random_password"
            ]
        for a in addrs:
            claims.setdefault((root, a), []).append(row["store"])
    conflicts = {k: v for k, v in claims.items() if len(set(v)) > 1}
    # MUTATION-TARGET: MB-L5 start (one passphrase, one luks row)
    for (_root, addr), rows in conflicts.items():
        fails.append(
            f"FAIL: {addr} is claimed by more than one luks row ({', '.join(sorted(set(rows)))}) "
            "-> each luks row needs its own passphrase"
        )
    # MUTATION-TARGET: MB-L5 end


def check_apparatus_pins(ledger: dict, fails: list[str]) -> None:
    pins: dict[str, list[str]] = {}
    for row in ledger["stores"]:
        db = row.get("device_binding") or {}
        if row["at_rest"]["mechanism"] == "luks" and db.get("apparatus"):
            pins.setdefault(db["apparatus"], []).append(row["store"])
    for path, rows in sorted(pins.items()):
        if len(rows) > 1:
            fails.append(
                f"FAIL: apparatus {path} is pinned by more than one row ({', '.join(rows)}) -> a "
                "file with one luksOpen cannot serve two volumes"
            )


_UNQUOTED_ASSIGN = r"^[ \t]*(?:export[ \t]+)?{var}=([A-Za-z0-9_.-]+)[ \t]*$"
_FSTAB_SHAPED = re.compile(
    r"^\s*[A-Za-z_][A-Za-z0-9_]*=(['\"])/dev/mapper/([\w-]+)\s+/\S+\s+\S+\s+\S+(?:\s+\d+\s+\d+)?\1\s*$"
)


def _pinned_mapper(view: str, raw_token: str) -> str | None:
    """resolve_mapper_operand, then - for a PINNED file only - one unquoted `VAR=literal`
    assignment (exactly one of that name, no `:=`)."""
    got = resolve_mapper_operand(view, raw_token)
    tok = raw_token.strip().strip('"')
    if got is not None or not tok.startswith("$"):
        return got
    var = tok[1:].strip("{}")
    # MUTATION-TARGET: MB-L6 start (the provisioner's own unquoted MAPPER_NAME=literal)
    hits = re.findall(_UNQUOTED_ASSIGN.format(var=re.escape(var)), view, re.M)
    if len(hits) == 1:
        return hits[0]
    # MUTATION-TARGET: MB-L6 end
    return None


def scan_pinned_apparatus(
    view: str, raw_text: str | None = None, is_yaml: bool = False
) -> set[str]:
    return apparatus_mappers(view, _pinned_mapper, raw_text=raw_text, is_yaml=is_yaml)


def scan_pinned_mount_evidence(view: str) -> set[str]:
    return {name for name, _kind in mount_evidence(view, fstab_shaped=True)}


def check_pinned_apparatus(
    store: str,
    db: dict,
    kc_ctx: dict | None,
    infra_files: list[Path],
    repo_root: Path,
    cache: dict,
    fails: list[str],
) -> bool:
    path = db["apparatus"]
    mapper = db["mapper"]
    pp = PurePosixPath(path)
    target = repo_root / path
    # The path must be spelled canonically (so two spellings of one file cannot dodge the one-row-per-
    # file rule), stay relative with no '..', be a regular file under apps/*/infra/ (the infra_files
    # set), and not resolve through a symlink at any depth.
    if (
        pp.as_posix() != path
        or pp.is_absolute()
        or ".." in pp.parts
        or target not in set(infra_files)
        or target.resolve() != target
    ):
        fails.append(
            f"FAIL: {store} device_binding.apparatus '{path}' must be a canonical relative path to a "
            "regular file under apps/*/infra/ (no '..', '.', '//' or symlink) -> fix the pin"
        )
        return False
    base = pp.name
    # The install hop needs the consumer that only key_chain names; an indexed row always has it.
    if kc_ctx is not None:
        consumer_file: Path = kc_ctx["consumer_file"]
        # The pin must be the module-root script the host installs: the host-script list and the
        # cloud-init line name a BASENAME resolved against the consumer's own directory, so the same
        # basename in another directory is a different file the host never reads.
        same_dir = target.parent == consumer_file.parent
        ci = re.search(r'templatefile\(\s*"\$\{path\.module\}/([^"]+)"', kc_ctx["user_data"])
        list_ok = bool(
            re.search(
                rf'^[ \t]*"{re.escape(base)}",?[ \t]*$',
                hcl_views(cache.get(consumer_file) or read_text(consumer_file))[0],
                re.M,
            )
        )
        init_ok = False
        ci_path = consumer_file.parent / ci.group(1) if ci else None
        if ci_path is not None and ci_path.is_file():
            init_text = line_comment_view(read_text(ci_path))
            run_at = re.search(r"(?m)^runcmd:[ \t]*$", init_text)
            # The runcmd section ends at the next column-0 line that is not a list item (any other top-level key).
            section = init_text[run_at.end() :] if run_at else ""
            section = re.split(r"(?m)^[^\s\-].*$", section, maxsplit=1)[0]
            init_ok = bool(
                re.search(rf"(?m)^[ \t]*-[ \t]*/usr/local/bin/{re.escape(base)}[ \t]*$", section)
            )
        if not (same_dir and list_ok and init_ok):
            fails.append(
                f"FAIL: {store} apparatus {path} is not installed by the consumer "
                f"{db['key_chain']['consumer']} -> a file no host installs proves nothing about the "
                f"volume. Checked: pinned file in the consumer's directory "
                f"({consumer_file.parent.relative_to(repo_root).as_posix()}/): {same_dir}; "
                f'host-script list entry `"{base}",` in {consumer_file.name}: {list_ok}; '
                f"`- /usr/local/bin/{base}` under runcmd: in "
                f"{ci_path.name if ci_path else '(no templatefile in user_data)'}: {init_ok}"
            )
            return False
    view = _infra_view(target, cache)
    raw = cache.get(target)
    if raw is None:
        raw = read_text(target)
        cache[target] = raw
    opened = scan_pinned_apparatus(
        view, raw_text=raw, is_yaml=target.suffix.lower() in (".yml", ".yaml")
    )
    if mapper not in opened:
        fails.append(
            f"FAIL: {store} pinned apparatus {path} does not resolve a cryptsetup "
            f"luksFormat+luksOpen site for mapper '{mapper}' (mappers found: {sorted(opened) or 'none'}) "
            "-> the file the row pins must hold a `cryptsetup luksFormat` and a `cryptsetup luksOpen "
            "[flags] <device> <mapper>` whose mapper is a literal, a `$VAR` assigned once as `VAR=literal` "
            'or `VAR="${X:-literal}"`; comments and text after a command separator `#` do not count'
        )
        return False
    if mapper not in scan_pinned_mount_evidence(view):
        fails.append(
            f"FAIL: {store} has no mount evidence in the pinned apparatus {path} for mapper "
            f"'{mapper}' -> the pinned file must carry its own fstab line or MAPPER=/MOUNT= pair"
        )
        return False
    return True

