"""Minimal App Store Connect API client.

The API key comes from the login keychain item "AppStore Connect key": account = key ID,
comment = issuer ID, password = the .p8 file (plain or base64). Nothing is printed.
Needs PyJWT with cryptography (`pip install pyjwt cryptography`).

Usage: python3 asc.py GET '/v1/apps?filter[bundleId]=com.mowolf.AnimalGuide'
"""
import base64
import json
import re
import subprocess
import sys
import textwrap
import time
import urllib.error
import urllib.request

import jwt

LABEL = "AppStore Connect key"
_token = None


def _keychain():
    item = subprocess.run(["security", "find-generic-password", "-l", LABEL],
                          capture_output=True, text=True, check=True).stdout
    key_id = re.search(r'"acct"<blob>="([^"]+)"', item).group(1)
    issuer = re.search(r'"icmt"<blob>="([^"]+)"', item).group(1)
    key = subprocess.run(["security", "find-generic-password", "-l", LABEL, "-w"],
                         capture_output=True, text=True, check=True).stdout.strip()
    if re.fullmatch(r"[0-9a-fA-F]+", key):  # security -w prints multi-line data as hex
        key = bytes.fromhex(key).decode()
    if "BEGIN" not in key:
        decoded = base64.b64decode(key)
        if b"BEGIN" in decoded:  # the whole .p8 file, base64-encoded
            key = decoded.decode()
    body = re.sub(r"-----[A-Z ]+-----", "", key.replace("\\n", "\n"))
    der = base64.b64decode(re.sub(r"[^A-Za-z0-9+/=]", "", body))
    pem = "\n".join(textwrap.wrap(base64.b64encode(der).decode(), 64))
    return key_id, issuer, f"-----BEGIN PRIVATE KEY-----\n{pem}\n-----END PRIVATE KEY-----\n"


def token():
    global _token
    if _token and _token[1] > time.time() + 60:
        return _token[0]
    key_id, issuer, key = _keychain()
    now = int(time.time())
    encoded = jwt.encode({"iss": issuer, "iat": now, "exp": now + 1200, "aud": "appstoreconnect-v1"},
                         key, algorithm="ES256", headers={"kid": key_id, "typ": "JWT"})
    _token = (encoded, now + 1200)
    return encoded


def call(method, path, body=None):
    url = path if path.startswith("http") else "https://api.appstoreconnect.apple.com" + path
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method,
                                 headers={"Authorization": "Bearer " + token(),
                                          "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            raw = r.read()
            return r.status, json.loads(raw) if raw else None
    except urllib.error.HTTPError as e:
        raw = e.read()
        return e.code, json.loads(raw) if raw else None


if __name__ == "__main__":
    method, path = sys.argv[1], sys.argv[2]
    body = json.load(open(sys.argv[3])) if len(sys.argv) > 3 else None
    status, res = call(method, path, body)
    print(status)
    print(json.dumps(res, indent=1, ensure_ascii=False))
