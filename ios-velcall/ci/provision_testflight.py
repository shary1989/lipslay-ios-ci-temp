#!/usr/bin/env python3
"""Zero-dependency App Store Connect Provisioner for VelCall (com.velcall.app).
Uses Python 3 stdlib + openssl CLI (no pip/pyjwt/cryptography/requests needed).
"""
import base64
import json
import os
import plistlib
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def der_ecdsa_to_p1363(der: bytes, size: int = 32) -> bytes:
    if der[0] != 0x30:
        raise ValueError("Invalid DER sequence tag")
    idx = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    if der[idx] != 0x02:
        raise ValueError("Invalid DER integer tag for r")
    r_len = der[idx + 1]
    r = der[idx + 2 : idx + 2 + r_len].lstrip(b"\x00")
    idx = idx + 2 + r_len
    if der[idx] != 0x02:
        raise ValueError("Invalid DER integer tag for s")
    s_len = der[idx + 1]
    s = der[idx + 2 : idx + 2 + s_len].lstrip(b"\x00")
    return r.rjust(size, b"\x00") + s.rjust(size, b"\x00")


def make_asc_jwt(key_id: str, issuer_id: str, private_key_pem: str) -> str:
    now = int(time.time())
    header = b64url(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}, separators=(",", ":")).encode("utf-8"))
    payload = b64url(
        json.dumps(
            {"iss": issuer_id, "iat": now - 30, "exp": now + 1100, "aud": "appstoreconnect-v1"},
            separators=(",", ":"),
        ).encode("utf-8")
    )
    signing_input = f"{header}.{payload}".encode("ascii")
    with tempfile.NamedTemporaryFile("w", suffix=".p8", delete=False, encoding="utf-8") as kf:
        kf.write(private_key_pem.strip() + "\n")
        key_file = kf.name
    try:
        os.chmod(key_file, 0o600)
        proc = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", key_file],
            input=signing_input,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=True,
        )
        raw_sig = der_ecdsa_to_p1363(proc.stdout, 32)
    finally:
        if os.path.exists(key_file):
            os.remove(key_file)
    return f"{header}.{payload}.{b64url(raw_sig)}"


def asc_request(method: str, url: str, headers: dict, params: dict = None, body: dict = None):
    if params:
        url = f"{url}?{urllib.parse.urlencode(params)}"
    data = json.dumps(body).encode("utf-8") if body is not None else None
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=25) as resp:
            raw = resp.read().decode("utf-8")
            return resp.status, (json.loads(raw) if raw else {}), raw
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", errors="replace")
        try:
            parsed = json.loads(raw)
        except Exception:
            parsed = {}
        return e.code, parsed, raw


def ensure_bundle_id(base_url, headers, identifier, name):
    status, data, raw = asc_request("GET", f"{base_url}/bundleIds", headers, params={"filter[identifier]": identifier})
    if status != 200:
        sys.exit(f"App Store Connect API error ({status}): {raw}")
    for item in data.get("data", []):
        if item["attributes"]["identifier"] == identifier:
            print(f"Found existing Bundle ID {identifier} -> {item['id']}")
            return item["id"]

    print(f"Registering Bundle ID {identifier} ({name})...")
    st2, d2, raw2 = asc_request(
        "POST",
        f"{base_url}/bundleIds",
        headers,
        body={
            "data": {
                "type": "bundleIds",
                "attributes": {"identifier": identifier, "name": name, "platform": "IOS"},
            }
        },
    )
    if st2 not in (200, 201):
        sys.exit(f"Failed to register Bundle ID {identifier} ({st2}): {raw2}")
    bid = d2["data"]["id"]
    print(f"Registered Bundle ID {identifier} -> {bid}")
    return bid


def enable_push_capability(base_url, headers, bundle_res_id, bundle_identifier):
    st, _, raw = asc_request(
        "POST",
        f"{base_url}/bundleIdCapabilities",
        headers,
        body={
            "data": {
                "type": "bundleIdCapabilities",
                "attributes": {"capabilityType": "PUSH_NOTIFICATIONS"},
                "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle_res_id}}},
            }
        },
    )
    if st in (200, 201):
        print(f"Enabled PUSH_NOTIFICATIONS on {bundle_identifier}")
    elif st == 409:
        print(f"PUSH_NOTIFICATIONS already enabled on {bundle_identifier}")
    else:
        print(f"PUSH_NOTIFICATIONS response HTTP {st}: {raw[:200]}")


def main():
    key_id = os.environ["ASC_KEY_ID"].strip()
    issuer_id = os.environ["ASC_ISSUER_ID"].strip()
    key_path = os.path.expanduser(f"~/.appstoreconnect/private_keys/AuthKey_{key_id}.p8")
    if os.path.exists(key_path):
        with open(key_path, "r", encoding="utf-8") as f:
            private_key = f.read().strip()
    else:
        private_key = os.environ["ASC_PRIVATE_KEY"].strip()

    token = make_asc_jwt(key_id, issuer_id, private_key)
    headers = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}
    base_url = "https://api.appstoreconnect.apple.com/v1"

    bundle_identifier = "com.velcall.app"
    primary_res_id = ensure_bundle_id(base_url, headers, bundle_identifier, "VelCall")
    matched_app_id = ""

    st_app, d_app, _ = asc_request("GET", f"{base_url}/apps", headers, params={"filter[bundleId]": bundle_identifier})
    if st_app == 200:
        for a in d_app.get("data", []):
            attrs = a.get("attributes", {})
            if attrs.get("bundleId") == bundle_identifier:
                matched_app_id = a["id"]
                print(f"Matched App Store Connect VelCall App: {attrs.get('name')} ({bundle_identifier}, id={matched_app_id})")
                break

    enable_push_capability(base_url, headers, primary_res_id, bundle_identifier)

    os.makedirs("build/signing", exist_ok=True)
    with open("build/signing/bundle_id.txt", "w", encoding="utf-8") as f:
        f.write(bundle_identifier)
    if matched_app_id:
        with open("build/signing/app_id.txt", "w", encoding="utf-8") as f:
            f.write(matched_app_id)
    else:
        print("NOTE: No App Store Connect App record exists yet for com.velcall.app.")

    cert_id = None
    st_c, d_c, _ = asc_request("GET", f"{base_url}/certificates", headers)
    if st_c == 200:
        certs = d_c.get("data", [])
        for c in certs:
            if c["id"] == "NCS79AT6PL":
                cert_id = c["id"]
                if not os.path.exists("build/signing/dist.cer") or os.path.getsize("build/signing/dist.cer") == 0:
                    with open("build/signing/dist.cer", "wb") as f:
                        f.write(base64.b64decode(c["attributes"]["certificateContent"]))
                print(f"Reusing active Distribution Certificate: {cert_id}")
                break
        if not cert_id:
            for c in certs:
                ctype = c.get("attributes", {}).get("certificateType", "")
                if "DISTRIBUTION" in ctype:
                    cert_id = c["id"]
                    if not os.path.exists("build/signing/dist.cer") or os.path.getsize("build/signing/dist.cer") == 0:
                        with open("build/signing/dist.cer", "wb") as f:
                            f.write(base64.b64decode(c["attributes"]["certificateContent"]))
                    print(f"Reusing existing Distribution Certificate: {cert_id}")
                    break

    if not cert_id:
        sys.exit("No active Distribution Certificate found in App Store Connect.")

    _, d_p, _ = asc_request("GET", f"{base_url}/profiles", headers, params={"filter[name]": "VelCall CI AppStore"})
    for p in d_p.get("data", []):
        asc_request("DELETE", f"{base_url}/profiles/{p['id']}", headers)

    st_pr, d_pr, raw_pr = asc_request(
        "POST",
        f"{base_url}/profiles",
        headers,
        body={
            "data": {
                "type": "profiles",
                "attributes": {"name": "VelCall CI AppStore", "profileType": "IOS_APP_STORE"},
                "relationships": {
                    "bundleId": {"data": {"type": "bundleIds", "id": primary_res_id}},
                    "certificates": {"data": [{"type": "certificates", "id": cert_id}]},
                },
            }
        },
    )
    if st_pr not in (200, 201):
        sys.exit(f"Failed to create Provisioning Profile ({st_pr}): {raw_pr}")

    prof_attrs = d_pr["data"]["attributes"]
    prof_data = base64.b64decode(prof_attrs["profileContent"])
    with open("build/signing/VelCall.mobileprovision", "wb") as f:
        f.write(prof_data)

    s = prof_data.index(b"<?xml")
    e = prof_data.index(b"</plist>") + len(b"</plist>")
    pl = plistlib.loads(prof_data[s:e])
    meta = {
        "bundle_id": bundle_identifier,
        "team_id": (pl.get("TeamIdentifier") or [""])[0],
        "team_name": pl.get("TeamName", ""),
        "profile_name": pl.get("Name", ""),
        "profile_uuid": pl.get("UUID", ""),
        "expiration_date": str(pl.get("ExpirationDate", "")),
        "entitlements": pl.get("Entitlements", {}),
        "asc_app_id": matched_app_id,
    }
    with open("build/signing/signing_meta.json", "w", encoding="utf-8") as mf:
        json.dump(meta, mf, indent=2, default=str)
    print("=== VELCALL APPLE SIGNING PROVISIONED ===")
    print(json.dumps(meta, indent=2, default=str))


if __name__ == "__main__":
    main()
