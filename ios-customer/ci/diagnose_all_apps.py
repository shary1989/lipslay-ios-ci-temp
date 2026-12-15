#!/usr/bin/env python3
import json
import os
import subprocess
import time
import jwt
import requests


def make_token(key_id: str, issuer_id: str, private_key: str) -> str:
    now = int(time.time())
    return jwt.encode(
        {"iss": issuer_id, "iat": now - 30, "exp": now + 1100, "aud": "appstoreconnect-v1"},
        private_key,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )


def main():
    key_id = os.environ["ASC_KEY_ID"].strip()
    issuer_id = os.environ["ASC_ISSUER_ID"].strip()
    private_key = os.environ["ASC_PRIVATE_KEY"].strip()

    base_url = "https://api.appstoreconnect.apple.com/v1"
    headers = {
        "Authorization": f"Bearer {make_token(key_id, issuer_id, private_key)}",
        "Content-Type": "application/json",
    }

    apps = [
        ("Lipslay Customer", "6477719247"),
        ("Lipslay Driver Partner", "6828650206"),
        ("Lipslay Staff", "6828650664"),
    ]

    for name, app_id in apps:
        print(f"\n==================== {name} ({app_id}) ====================")
        v_res = requests.get(
            f"{base_url}/apps/{app_id}/appStoreVersions",
            headers=headers,
            params={"include": "build,appStoreVersionSubmission"},
        )
        print(f"[*] appStoreVersions ({v_res.status_code}):")
        if v_res.status_code == 200:
            for v in v_res.json().get("data", []):
                print("   Version:", v["id"], json.dumps(v.get("attributes", {})))
                b_rel = v.get("relationships", {}).get("build", {}).get("data")
                print("   Attached build rel:", b_rel)

        bu_res = requests.get(
            f"{base_url}/apps/{app_id}/buildUploads",
            headers=headers,
            params={"limit": 10},
        )
        print(f"[*] buildUploads ({bu_res.status_code}):")
        if bu_res.status_code == 200:
            for bu in bu_res.json().get("data", []):
                print("   BuildUpload:", bu["id"], json.dumps(bu.get("attributes", {})))
        else:
            print("   ", bu_res.text[:500])

        b_res = requests.get(
            f"{base_url}/builds",
            headers=headers,
            params={"filter[app]": app_id, "limit": 10, "include": "preReleaseVersion,buildBetaDetail"},
        )
        print(f"[*] builds ({b_res.status_code}):")
        if b_res.status_code == 200:
            for b in b_res.json().get("data", []):
                print("   Build:", b["id"], json.dumps(b.get("attributes", {})))

        rs_res = requests.get(
            f"{base_url}/reviewSubmissions",
            headers=headers,
            params={"filter[app]": app_id, "include": "items"},
        )
        print(f"[*] reviewSubmissions ({rs_res.status_code}):")
        if rs_res.status_code == 200:
            print(json.dumps(rs_res.json(), indent=2))

        # Check appStoreReviewDetail on latest version
        if v_res.status_code == 200 and v_res.json().get("data"):
            ver_obj = v_res.json()["data"][0]
            ver_id = ver_obj["id"]
            print(f"[*] Full latest appStoreVersion ({ver_id}) links/relationships:")
            print(json.dumps(ver_obj, indent=2))
            rd_res = requests.get(
                f"{base_url}/appStoreVersions/{ver_id}/appStoreReviewDetail",
                headers=headers,
                params={"include": "appStoreReviewAttachments"},
            )
            print(f"[*] appStoreReviewDetail ({rd_res.status_code}):")
            if rd_res.status_code == 200:
                print(json.dumps(rd_res.json(), indent=2))

            # Probe candidate endpoints for App Review issues/messages
            for ep in [
                f"{base_url}/apps/{app_id}/resolutionCenterThreads",
                f"{base_url}/appStoreVersions/{ver_id}/resolutionCenterThreads",
                f"https://api.appstoreconnect.apple.com/v2/apps/{app_id}/resolutionCenterThreads",
            ]:
                pr = requests.get(ep, headers=headers)
                print(f"[*] Probe {ep} -> {pr.status_code}: {pr.text[:500]}")

    rcodesign_bin = os.environ.get("CODESIGN_TOOL_PATH", "/tmp/rcodesign-bin/rcodesign")
    if os.path.exists(rcodesign_bin):
        help_res = subprocess.run([rcodesign_bin, "sign", "--help"], capture_output=True, text=True)
        print("\n==================== rcodesign sign --help ====================")
        print(help_res.stdout)


if __name__ == "__main__":
    main()
