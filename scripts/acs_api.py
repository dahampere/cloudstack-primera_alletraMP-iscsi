#!/usr/bin/env python3
"""CloudStack API client. Credentials from environment (load-env.sh)."""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import ssl
import sys
import urllib.error
import urllib.parse
import urllib.request


def _sign(params: dict[str, str], secret: str) -> str:
    # Official CloudStack Python example: lowercase keys AND encoded values,
    # quote_plus, '+' -> '%20', HMAC-SHA1, Base64.
    pieces = []
    for name in sorted(params.keys()):
        encoded = urllib.parse.quote_plus(str(params[name])).lower().replace("+", "%20")
        pieces.append(f"{name.lower()}={encoded}")
    sign_str = "&".join(pieces)
    digest = hmac.new(secret.encode("utf-8"), sign_str.encode("utf-8"), hashlib.sha1).digest()
    return base64.b64encode(digest).decode("ascii").strip()


def request(command: str, extra: dict[str, str] | None = None) -> dict:
    base = os.environ["ACS_URL"].rstrip("/")
    path = os.environ.get("ACS_API_PATH", "/client/api")
    url = f"{base}{path}"
    api_key = os.environ.get("ACS_API_KEY") or os.environ.get("ACS_APIKEY")
    secret = os.environ.get("ACS_SECRET_KEY") or os.environ.get("ACS_SECRETKEY")
    if not api_key or not secret:
        raise SystemExit("ACS_API_KEY and ACS_SECRET_KEY must be set")

    params = {"command": command, "apikey": api_key, "response": "json"}
    if extra:
        params.update(extra)
    signature = _sign(params, secret)
    body = dict(params)
    body["signature"] = signature
    encoded = urllib.parse.urlencode(body).encode("utf-8")

    ctx = ssl.create_default_context()
    if os.environ.get("ACS_VERIFY_TLS", "true").lower() != "true":
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE

    # POST so passwords with @ ^ & are not parsed as URL userinfo/query.
    req = urllib.request.Request(
        url,
        data=encoded,
        method="POST",
        headers={"Content-Type": "application/x-www-form-urlencoded"},
    )
    try:
        with urllib.request.urlopen(req, context=ctx, timeout=60) as resp:
            raw = resp.read().decode("utf-8")
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", errors="replace")
        raise SystemExit(f"HTTP {e.code}: {raw}") from e
    return json.loads(raw)


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print("usage: acs_api.py <command> [param=value ...]", file=sys.stderr)
        return 2
    extra = {}
    for item in argv[2:]:
        if "=" not in item:
            raise SystemExit(f"expected param=value, got {item}")
        k, v = item.split("=", 1)
        extra[k] = v
    print(json.dumps(request(argv[1], extra), indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
