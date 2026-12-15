#!/usr/bin/env python3
import base64
import os
import plistlib
import sys
import time
import jwt
import requests


def enable_bundle_capabilities(base_url, headers, bundle_res_id, bundle_identifier):
    cap_attempts = [
        ("PUSH_NOTIFICATIONS", [[], None]),
        ("ASSOCIATED_DOMAINS", [[], None]),
        (
            "APPLE_ID_AUTH",
            [
                [
                    {
                        "key": "APPLE_ID_AUTH_APP_CONSENT",
                        "options": [{"key": "PRIMARY_APP_CONSENT", "enabled": True}],
                    }
                ],
                [
                    {
                        "key": "APPLE_ID_AUTH_APP_CONSENT",
                        "options": [{"key": "PRIMARY_APP_CONSENT"}],
                    }
                ],
            ],
        ),
    ]
    for cap_type, variants in cap_attempts:
        for idx, settings_payload in enumerate(variants):
            attrs = {"capabilityType": cap_type}
            if settings_payload is not None:
                attrs["settings"] = settings_payload
            cap_res = requests.post(
                f"{base_url}/bundleIdCapabilities",
                headers=headers,
                json={
                    "data": {
                        "type": "bundleIdCapabilities",
                        "attributes": attrs,
                        "relationships": {
                            "bundleId": {"data": {"type": "bundleIds", "id": bundle_res_id}},
                        },
                    }
                },
            )
            if cap_res.status_code in (200, 201):
                print(f"Enabled {cap_type} on {bundle_identifier} (variant {idx})")
                break
            if cap_res.status_code == 409:
                print(f"{cap_type} already enabled on {bundle_identifier} (HTTP 409)")
                break
            print(f"{cap_type} variant {idx} HTTP {cap_res.status_code}: {cap_res.text[:240]}")


def reconcile_entitlements_with_profile(prof_data, ent_path):
    if not os.path.exists(ent_path):
        return
    try:
        xml_start = prof_data.index(b"<?xml")
        xml_end = prof_data.index(b"</plist>") + len(b"</plist>")
        prof_plist = plistlib.loads(prof_data[xml_start:xml_end])
        prof_entitlements = prof_plist.get("Entitlements", {})
        print(f"Provisioned Profile Entitlements keys: {list(prof_entitlements.keys())}")
        with open(ent_path, "rb") as ef:
            app_ent = plistlib.load(ef)
        changed = False
        for key in list(app_ent.keys()):
            if key not in prof_entitlements:
                print(f"Notice: Stripping unprovisioned entitlement '{key}' from {ent_path} for clean archive.")
                app_ent.pop(key, None)
                changed = True
        if changed:
            with open(ent_path, "wb") as ef:
                plistlib.dump(app_ent, ef)
    except Exception as exc:
        print(f"Warning: Could not inspect/reconcile mobileprovision plist: {exc}")


def main():
    key_id = os.environ["ASC_KEY_ID"].strip()
    issuer_id = os.environ["ASC_ISSUER_ID"].strip()
    key_path = os.path.expanduser(f"~/.appstoreconnect/private_keys/AuthKey_{key_id}.p8")

    with open(key_path, "r", encoding="utf-8") as f:
        private_key = f.read().strip()

    now = int(time.time())
    token = jwt.encode(
        {"iss": issuer_id, "iat": now - 30, "exp": now + 1100, "aud": "appstoreconnect-v1"},
        private_key,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )
    headers = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}
    base_url = "https://api.appstoreconnect.apple.com/v1"

    bundle_identifier = "com.lipslay.Customerapp"
    apps_res = requests.get(f"{base_url}/apps", headers=headers)
    if apps_res.status_code == 200:
        for a in apps_res.json().get("data", []):
            attrs = a.get("attributes", {})
            bid = attrs.get("bundleId", "")
            if bid and "customer" in bid.lower():
                bundle_identifier = bid
                break

    os.makedirs("build/signing", exist_ok=True)
    with open("build/signing/bundle_id.txt", "w", encoding="utf-8") as f:
        f.write(bundle_identifier)

    r = requests.get(f"{base_url}/bundleIds", headers=headers, params={"filter[identifier]": bundle_identifier})
    bundle_id_res_id = None
    for item in r.json().get("data", []):
        if item["attributes"]["identifier"] == bundle_identifier:
            bundle_id_res_id = item["id"]
            break

    if not bundle_id_res_id:
        sys.exit(f"Bundle ID {bundle_identifier} not found in App Store Connect.")

    cert_id = None
    certs_res = requests.get(f"{base_url}/certificates", headers=headers)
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

    enable_bundle_capabilities(base_url, headers, bundle_id_res_id, bundle_identifier)

    profs = (
        requests.get(
            f"{base_url}/profiles",
            headers=headers,
            params={"filter[name]": "LipslayCustomer CI AppStore"},
        )
        .json()
        .get("data", [])
    )
    for p in profs:
        requests.delete(f"{base_url}/profiles/{p['id']}", headers=headers)

    pr = requests.post(
        f"{base_url}/profiles",
        headers=headers,
        json={
            "data": {
                "type": "profiles",
                "attributes": {
                    "name": "LipslayCustomer CI AppStore",
                    "profileType": "IOS_APP_STORE",
                },
                "relationships": {
                    "bundleId": {"data": {"type": "bundleIds", "id": bundle_id_res_id}},
                    "certificates": {"data": [{"type": "certificates", "id": cert_id}]},
                },
            }
        },
    )
    if pr.status_code not in (200, 201):
        sys.exit(f"Failed to create Provisioning Profile: {pr.text}")

    prof_data = base64.b64decode(pr.json()["data"]["attributes"]["profileContent"])
    with open("build/signing/LipslayCustomer.mobileprovision", "wb") as f:
        f.write(prof_data)
    print("Created IOS_APP_STORE Provisioning Profile for LipslayCustomer!")

    reconcile_entitlements_with_profile(prof_data, "LipslayCustomer/LipslayCustomer.entitlements")


if __name__ == "__main__":
    main()
