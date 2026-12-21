#!/usr/bin/env python3
import base64
import os
import sys
import time
import jwt
import requests


def ensure_bundle_id(base_url, headers, identifier, name):
    r = requests.get(f"{base_url}/bundleIds", headers=headers, params={"filter[identifier]": identifier}, timeout=20)
    if r.status_code != 200:
        sys.exit(f"App Store Connect API error ({r.status_code}): {r.text}")
    for item in r.json().get("data", []):
        if item["attributes"]["identifier"] == identifier:
            print(f"Found existing Bundle ID {identifier} -> {item['id']}")
            return item["id"]

    print(f"Registering Bundle ID {identifier} ({name})...")
    cr = requests.post(
        f"{base_url}/bundleIds",
        headers=headers,
        json={
            "data": {
                "type": "bundleIds",
                "attributes": {
                    "identifier": identifier,
                    "name": name,
                    "platform": "IOS",
                },
            }
        },
        timeout=20,
    )
    if cr.status_code not in (200, 201):
        sys.exit(f"Failed to register Bundle ID {identifier}: {cr.text}")
    bid = cr.json()["data"]["id"]
    print(f"Registered Bundle ID {identifier} -> {bid}")
    return bid


def enable_push_capability(base_url, headers, bundle_res_id, bundle_identifier):
    cap_res = requests.post(
        f"{base_url}/bundleIdCapabilities",
        headers=headers,
        json={
            "data": {
                "type": "bundleIdCapabilities",
                "attributes": {"capabilityType": "PUSH_NOTIFICATIONS"},
                "relationships": {
                    "bundleId": {"data": {"type": "bundleIds", "id": bundle_res_id}},
                },
            }
        },
        timeout=20,
    )
    if cap_res.status_code in (200, 201):
        print(f"Enabled PUSH_NOTIFICATIONS on {bundle_identifier}")
    elif cap_res.status_code == 409:
        print(f"PUSH_NOTIFICATIONS already enabled on {bundle_identifier}")
    else:
        print(f"PUSH_NOTIFICATIONS response HTTP {cap_res.status_code}: {cap_res.text[:200]}")


def main():
    key_id = os.environ["ASC_KEY_ID"].strip()
    issuer_id = os.environ["ASC_ISSUER_ID"].strip()
    key_path = os.path.expanduser(f"~/.appstoreconnect/private_keys/AuthKey_{key_id}.p8")

    if os.path.exists(key_path):
        with open(key_path, "r", encoding="utf-8") as f:
            private_key = f.read().strip()
    else:
        private_key = os.environ["ASC_PRIVATE_KEY"].strip()

    now = int(time.time())
    token = jwt.encode(
        {"iss": issuer_id, "iat": now - 30, "exp": now + 1100, "aud": "appstoreconnect-v1"},
        private_key,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )
    headers = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}
    base_url = "https://api.appstoreconnect.apple.com/v1"

    bundle_identifier = "com.velcall.app"
    primary_res_id = ensure_bundle_id(base_url, headers, bundle_identifier, "VelCall")
    matched_app_id = ""

    apps_res = requests.get(f"{base_url}/apps", headers=headers, params={"filter[bundleId]": bundle_identifier}, timeout=20)
    if apps_res.status_code == 200:
        for a in apps_res.json().get("data", []):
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
        print("NOTE: No App Store Connect App record exists yet for com.velcall.app (create 'VelCall' once in App Store Connect -> My Apps -> '+' with Bundle ID com.velcall.app).")

    cert_id = None
    certs_res = requests.get(f"{base_url}/certificates", headers=headers, timeout=20)
    if certs_res.status_code == 200:
        certs = certs_res.json().get("data", [])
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

    profs = (
        requests.get(
            f"{base_url}/profiles",
            headers=headers,
            params={"filter[name]": "VelCall CI AppStore"},
            timeout=20,
        )
        .json()
        .get("data", [])
    )
    for p in profs:
        requests.delete(f"{base_url}/profiles/{p['id']}", headers=headers, timeout=20)

    pr = requests.post(
        f"{base_url}/profiles",
        headers=headers,
        json={
            "data": {
                "type": "profiles",
                "attributes": {
                    "name": "VelCall CI AppStore",
                    "profileType": "IOS_APP_STORE",
                },
                "relationships": {
                    "bundleId": {"data": {"type": "bundleIds", "id": primary_res_id}},
                    "certificates": {"data": [{"type": "certificates", "id": cert_id}]},
                },
            }
        },
        timeout=20,
    )
    if pr.status_code not in (200, 201):
        sys.exit(f"Failed to create Provisioning Profile: {pr.text}")

    prof_attrs = pr.json()["data"]["attributes"]
    prof_data = base64.b64decode(prof_attrs["profileContent"])
    with open("build/signing/VelCall.mobileprovision", "wb") as f:
        f.write(prof_data)
    print(f"Created IOS_APP_STORE Provisioning Profile for VelCall (UUID={prof_attrs.get('uuid')})!")


if __name__ == "__main__":
    main()
