#!/usr/bin/env python3
"""Validate the fixed Sentry organization-events curl argv contract.

Input is a curl spy capture: NUL-separated argv when available, otherwise one argv word per
line. This is a runtime-artifact oracle for the fixed test corpus, not a general curl parser:
unrecognized options fail closed rather than being treated as value-taking: boolean spellings
and operation separators such as --next must not desynchronize the positional-URL count.
Explicit method overrides, raw body/write channels, proxy/resolution/trust-override,
redirect-following, credential-channel, and verbose spellings, and opaque plus/bare/@file
data operand forms are outside the fixed contract even when curl -G would otherwise move
them into the query. The confined invocation must also carry exactly one first-option
--disable and exactly one --noproxy '*' operand.
"""

import re
import sys
from urllib.parse import parse_qsl, unquote_plus, urlsplit

VALUE_OPTIONS = {
    "--output", "-o", "--max-time", "--connect-timeout", "--retry", "--noproxy",
    "--config", "-K", "-H", "--header", "-w", "--write-out", "--data", "-d",
    "--data-binary", "--data-raw", "--data-ascii", "--data-urlencode", "--url-query",
    "--form", "-F", "--request", "-X", "--user-agent", "-A", "--referer", "-e",
    "--upload-file", "-T", "--retry-max-time", "--dump-header",
    "-D", "--proto", "--url", "-m",
}
FLAG_OPTIONS = {
    "--disable", "--fail", "-s", "-S", "-sS", "--silent", "--show-error",
    "--include", "-i",
    "--compressed", "--http1.1", "--http2", "--http3", "--ipv4", "-4", "--ipv6", "-6",
    "-g", "--globoff",
}
SHORT_ATTACHED_RE = re.compile(r"^-[oHwAeTdFDXK].+")
EVENTS_URL_RE = re.compile(r"/organizations/[^/]+/events/(?:[?#]|$)")


def fixed_writeout_format(value):
    """The fixed corpus uses curl write-out only to recover the HTTP status."""
    saw_status = False
    i = 0
    while i < len(value):
        if value[i] != "%":
            i += 1
            continue
        if value.startswith("%%", i):
            i += 2
            continue
        if value.startswith("%{http_code}", i):
            saw_status = True
            i += len("%{http_code}")
            continue
        return False
    return saw_status


def read_words(path):
    with open(path, "rb") as handle:
        data = handle.read()
    if b"\0" in data:
        return [part.decode("utf-8", "replace") for part in data.split(b"\0") if part]
    return data.decode("utf-8", "replace").splitlines()


def parse_argv(words):
    state = {
        "get_count": 0,
        "data_values": [],
        "url_query_values": [],
        "urls": [],
        "explicit_method_count": 0,
        "body_write_count": 0,
        "unknown_options": [],
        "config_values": [],
        "writeout_values": [],
        "noproxy_values": [],
        "disable_count": 0,
        "errors": [],
    }
    end_options = False
    i = 0
    long_value_prefixes = tuple(opt + "=" for opt in VALUE_OPTIONS if opt.startswith("--"))
    while i < len(words):
        token = words[i]
        if end_options:
            state["urls"].append(token)
            i += 1
            continue
        if token == "--":
            end_options = True
            i += 1
            continue
        if token in ("-G", "--get"):
            state["get_count"] += 1
            i += 1
            continue
        if token in ("-I", "--head"):
            state["explicit_method_count"] += 1
            i += 1
            continue
        if token in VALUE_OPTIONS:
            if i + 1 >= len(words):
                state["errors"].append("option %s has no operand" % token)
                return state
            value = words[i + 1]
            if token in ("--config", "-K"):
                state["config_values"].append(value)
            if token in ("-w", "--write-out"):
                state["writeout_values"].append(value)
            if token == "--noproxy":
                state["noproxy_values"].append(value)
            if token == "--data-urlencode":
                state["data_values"].append(value)
            elif token == "--url-query":
                state["url_query_values"].append(value)
            elif token == "--url":
                state["urls"].append(value)
            if token in ("--request", "-X"):
                state["explicit_method_count"] += 1
            elif token in ("--data", "-d", "--data-binary", "--data-raw", "--data-ascii", "--form", "-F", "--upload-file", "-T"):
                state["body_write_count"] += 1
            i += 2
            continue
        if token.startswith(long_value_prefixes):
            option, value = token.split("=", 1)
            if option == "--config":
                state["config_values"].append(value)
            if option == "--write-out":
                state["writeout_values"].append(value)
            if option == "--noproxy":
                state["noproxy_values"].append(value)
            if option == "--data-urlencode":
                state["data_values"].append(value)
            elif option == "--url-query":
                state["url_query_values"].append(value)
            elif option == "--url":
                state["urls"].append(value)
            if option == "--request":
                state["explicit_method_count"] += 1
            elif option in ("--data", "--data-binary", "--data-raw", "--data-ascii", "--form", "--upload-file"):
                state["body_write_count"] += 1
            i += 1
            continue
        if SHORT_ATTACHED_RE.match(token):
            if token.startswith("-K"):
                state["config_values"].append(token[2:])
            if token.startswith("-w"):
                state["writeout_values"].append(token[2:])
            if token.startswith("-X"):
                state["explicit_method_count"] += 1
            elif token.startswith(("-d", "-F", "-T")):
                state["body_write_count"] += 1
            i += 1
            continue
        if token in FLAG_OPTIONS:
            if token == "--disable":
                state["disable_count"] += 1
            i += 1
            continue
        if token.startswith("-"):
            state["unknown_options"].append(token)
            i += 1
            continue
        state["urls"].append(token)
        i += 1
    return state


def url_dataset_values(url):
    try:
        query = urlsplit(url).query
    except ValueError:
        return ["<unparseable>"]
    return [value for key, value in parse_qsl(query, keep_blank_values=True) if key == "dataset"]


def literal_operand_key_value(value):
    """Return the fixed-corpus literal key/value pair, or None for opaque operand forms.

    curl does not URL-encode the key before '=' in these operands, so a percent-encoded
    dataset key reaches Sentry decoded as a real duplicate key. Values are intentionally
    left undecoded: curl encodes value percent signs before sending, so an input value of
    sp%61ns is not the literal dataset value spans. Bare operands and @file indirection are
    outside the fixed contract because argv alone cannot prove what query they produce.
    """
    if not value or value.startswith(("+", "@")) or "=" not in value:
        return None
    key, operand_value = value.split("=", 1)
    return (unquote_plus(key), operand_value)


def operand_dataset_values(value):
    parts = literal_operand_key_value(value)
    if parts is None:
        return []
    key, operand_value = parts
    if key == "dataset":
        return [operand_value]
    return []


def contract_errors(words):
    state = parse_argv(words)
    errors = list(state["errors"])
    data_dataset = [
        value
        for operand in state["data_values"]
        for value in operand_dataset_values(operand)
    ]
    url_query_dataset = [
        value
        for operand in state["url_query_values"]
        for value in operand_dataset_values(operand)
    ]
    url_dataset = [value for url in state["urls"] for value in url_dataset_values(url)]
    all_dataset = data_dataset + url_query_dataset + url_dataset
    events_urls = [url for url in state["urls"] if EVENTS_URL_RE.search(url)]
    opaque_count = sum(
        1
        for operand in state["data_values"] + state["url_query_values"]
        if literal_operand_key_value(operand) is None
    )

    if state["disable_count"] != 1 or not words or words[0] != "--disable":
        errors.append("curl does not carry exactly one --disable as the first argv option, outside the fixed config-disable contract")
    if state["noproxy_values"] != ["*"]:
        errors.append("curl does not carry exactly one --noproxy '*' operand, outside the fixed proxy-disable contract")
    if state["unknown_options"]:
        errors.append(
            "curl carries unrecognized option(s) %s outside the fixed argv contract"
            % ", ".join(sorted(set(state["unknown_options"])))
        )
    if len(state["config_values"]) > 1:
        errors.append("curl carries %d config operands, wanted at most one stdin config" % len(state["config_values"]))
    if any(value != "-" for value in state["config_values"]):
        errors.append("curl carries a config operand outside the fixed stdin '-' contract")
    if any(not fixed_writeout_format(value) for value in state["writeout_values"]):
        errors.append("curl carries a write-out format outside the fixed HTTP-status-only contract")
    if state["explicit_method_count"]:
        errors.append("curl carries %d explicit method override(s), outside the fixed GET contract" % state["explicit_method_count"])
    if state["body_write_count"]:
        errors.append("curl carries %d raw body/write option(s), outside the fixed query contract" % state["body_write_count"])
    if opaque_count:
        errors.append("curl carries %d opaque plus/bare/@file data/url-query operand(s), outside the fixed literal query contract" % opaque_count)
    if state["get_count"] != 1:
        errors.append("curl carries effective -G/--get %d time(s), wanted exactly one" % state["get_count"])
    if len(state["urls"]) != 1:
        errors.append("curl carries %d request URL operand(s), wanted exactly one" % len(state["urls"]))
    if len(events_urls) != 1:
        errors.append("curl carries %d organization-events URL(s), wanted exactly one" % len(events_urls))
    if len(data_dataset) != 1 or data_dataset != ["errors"]:
        errors.append("--data-urlencode carries dataset values %r, wanted exactly ['errors']" % data_dataset)
    if len(all_dataset) != 1 or all_dataset != ["errors"]:
        errors.append("request carries dataset values %r across URL, --data-urlencode, and --url-query; wanted exactly ['errors']" % all_dataset)
    return errors


def main(argv):
    if len(argv) != 2:
        print("usage: sentry-curl-argv-contract.py <argv-capture>", file=sys.stderr)
        return 2
    try:
        words = read_words(argv[1])
    except OSError as exc:
        print("argv capture unreadable: %s" % exc, file=sys.stderr)
        return 2
    errors = contract_errors(words)
    if errors:
        for error in errors:
            print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
