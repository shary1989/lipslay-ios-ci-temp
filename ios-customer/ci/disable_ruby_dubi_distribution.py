#!/usr/bin/env python3
"""
1. Finds the 'Ruby Dubi' app in App Store Connect (v1.0.47 Ready for Distribution)
   and turns OFF its distribution (sets all territoryAvailabilities to available=False
   with retry logic so 100% of territories are disabled and status becomes
   'Removed from App Store' / REMOVED_FROM_SALE).
2. Also inspects buildUploads and builds for Lipslay Customer (6477719247),
   Lipslay Staff (6828650664), and Lipslay Driver Partner (6828650206).
"""

from concurrent.futures import ThreadPoolExecutor, as_completed
import os
import time
import jwt
import requests

BASE_URL = "https://api.appstoreconnect.apple.com/v1"
BASE_URL_V2 = "https://api.appstoreconnect.apple.com/v2"


def make_token(key_id: str, issuer_id: str, private_key: str) -> str:
    now = int(time.time())
    return jwt.encode(
        {"iss": issuer_id, "iat": now - 30, "exp": now + 1100, "aud": "appstoreconnect-v1"},
        private_key,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )


def disable_app_distribution(headers: dict, app_id: str, app_name: str) -> None:
    print(f"\n==================== DISABLING DISTRIBUTION FOR {app_name} ({app_id}) ====================")
    # 1. Inspect current versions
    v_res = requests.get(f"{BASE_URL}/apps/{app_id}/appStoreVersions", headers=headers, timeout=30)
    if v_res.status_code == 200:
        for v in v_res.json().get("data", []):
            attrs = v.get("attributes", {})
            print(
                f"   [Before] Version {attrs.get('versionString')} ({v['id']}): "
                f"appStoreState={attrs.get('appStoreState')} | appVersionState={attrs.get('appVersionState')}"
            )

    # 2. Fetch all territoryAvailabilities for this app
    ta_items = []
    next_url = f"{BASE_URL_V2}/appAvailabilities/{app_id}/territoryAvailabilities?include=territory&limit=200"
    while next_url:
        r = requests.get(next_url, headers=headers, timeout=30)
        if r.status_code != 200:
            print(f"   [!] GET territoryAvailabilities returned {r.status_code}: {r.text[:300]}")
            break
        rj = r.json()
        ta_items.extend(rj.get("data", []))
        next_url = rj.get("links", {}).get("next")

    avail_true = [x for x in ta_items if x.get("attributes", {}).get("available") is True]
    print(f"   Found {len(ta_items)} total territories; {len(avail_true)} currently have available=True.")

    def patch_territory_off(item: dict) -> tuple[str, int, str]:
        ta_id = item["id"]
        last_code = 0
        last_txt = ""
        for attempt in range(5):
            pr = requests.patch(
                f"{BASE_URL}/territoryAvailabilities/{ta_id}",
                headers=headers,
                json={
                    "data": {
                        "type": "territoryAvailabilities",
                        "id": ta_id,
                        "attributes": {
                            "available": False,
                        },
                    }
                },
                timeout=30,
            )
            last_code = pr.status_code
            last_txt = pr.text[:200]
            if last_code in (200, 201):
                return ta_id, last_code, last_txt
            time.sleep(1.5 * (attempt + 1))
        return ta_id, last_code, last_txt

    if avail_true:
        ok_count = 0
        fail_sample = None
        with ThreadPoolExecutor(max_workers=6) as pool:
            futures = [pool.submit(patch_territory_off, item) for item in avail_true]
            for fut in as_completed(futures):
                ta_id, code, txt = fut.result()
                if code in (200, 201):
                    ok_count += 1
                elif not fail_sample:
                    fail_sample = (ta_id, code, txt)
        print(f"   [+] Patched {ok_count}/{len(avail_true)} territories to available=False!")
        if fail_sample:
            print(f"   [!] Sample failure: {fail_sample}")

    time.sleep(4)
    # Double check territory count after patch
    r_check = requests.get(
        f"{BASE_URL_V2}/appAvailabilities/{app_id}/territoryAvailabilities?limit=200",
        headers=headers,
        timeout=30,
    )
    if r_check.status_code == 200:
        still_true = [x["id"] for x in r_check.json().get("data", []) if x.get("attributes", {}).get("available") is True]
        print(f"   [Check] Territories still available=True: {len(still_true)} ({still_true[:5]})")

    # 3. Verify updated appStoreVersions state
    v_after = requests.get(f"{BASE_URL}/apps/{app_id}/appStoreVersions", headers=headers, timeout=30)
    if v_after.status_code == 200:
        for v in v_after.json().get("data", []):
            attrs = v.get("attributes", {})
            print(
                f"   [After]  Version {attrs.get('versionString')} ({v['id']}): "
                f"appStoreState={attrs.get('appStoreState')} | appVersionState={attrs.get('appVersionState')}"
            )


def ensure_lipslay_latest_builds_submitted(headers: dict) -> None:
    targets = [
        ("Lipslay Customer", "6477719247", "1.5.1", "1511"),
        ("Lipslay Staff", "6828650664", "1.5.2", "1507"),
        ("Lipslay Driver Partner", "6828650206", "1.0.4", "10"),
    ]
    for name, app_id, ver_str, build_num in targets:
        print(f"\n==================== CHECKING {name} ({app_id}) v{ver_str} Build {build_num} ====================")
        bu_res = requests.get(
            f"{BASE_URL}/apps/{app_id}/buildUploads",
            headers=headers,
            params={"limit": 5},
            timeout=30,
        )
        if bu_res.status_code == 200:
            for bu in bu_res.json().get("data", []):
                bu_attrs = bu.get("attributes", {})
                print(
                    f"   - BuildUpload cfBundleShortVersionString={bu_attrs.get('cfBundleShortVersionString')} "
                    f"cfBundleVersion={bu_attrs.get('cfBundleVersion')} state={bu_attrs.get('state')}"
                )
        else:
            print(f"   - GET buildUploads HTTP {bu_res.status_code}: {bu_res.text[:250]}")

        b_res = requests.get(
            f"{BASE_URL}/builds",
            headers=headers,
            params={"filter[app]": app_id, "sort": "-uploadedDate", "limit": 5},
            timeout=30,
        )
        valid_build_id = None
        if b_res.status_code == 200:
            for b in b_res.json().get("data", []):
                bid = b["id"]
                bver = b["attributes"].get("version", "")
                bstate = b["attributes"].get("processingState", "")
                enc = b["attributes"].get("usesNonExemptEncryption")
                print(f"   - Build {bver} (id={bid}, state={bstate}, enc={enc})")
                if enc is not False:
                    requests.patch(
                        f"{BASE_URL}/builds/{bid}",
                        headers=headers,
                        json={"data": {"type": "builds", "id": bid, "attributes": {"usesNonExemptEncryption": False}}},
                        timeout=20,
                    )
                if bver == build_num and bstate == "VALID":
                    valid_build_id = bid

        v_res = requests.get(f"{BASE_URL}/apps/{app_id}/appStoreVersions", headers=headers, timeout=30)
        editable_ver_id = None
        if v_res.status_code == 200:
            for v in v_res.json().get("data", []):
                attrs = v.get("attributes", {})
                v_s = attrs.get("versionString", "")
                v_state = attrs.get("appStoreState", "")
                print(f"   - AppStoreVersion {v_s} (id={v['id']}, state={v_state})")
                if v_state in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED"):
                    editable_ver_id = v["id"]

        if editable_ver_id and valid_build_id:
            ab = requests.patch(
                f"{BASE_URL}/appStoreVersions/{editable_ver_id}/relationships/build",
                headers=headers,
                json={"data": {"type": "builds", "id": valid_build_id}},
                timeout=30,
            )
            print(f"   [+] Attached Build {build_num} to {name} {ver_str}: HTTP {ab.status_code}")
            sub = requests.post(
                f"{BASE_URL}/reviewSubmissions",
                headers=headers,
                json={
                    "data": {
                        "type": "reviewSubmissions",
                        "attributes": {"platform": "IOS"},
                        "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
                    }
                },
                timeout=30,
            )
            if sub.status_code in (200, 201):
                sub_id = sub.json()["data"]["id"]
                requests.post(
                    f"{BASE_URL}/reviewSubmissionItems",
                    headers=headers,
                    json={
                        "data": {
                            "type": "reviewSubmissionItems",
                            "relationships": {
                                "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub_id}},
                                "appStoreVersion": {"data": {"type": "appStoreVersions", "id": editable_ver_id}},
                            },
                        }
                    },
                    timeout=30,
                )
                fin = requests.patch(
                    f"{BASE_URL}/reviewSubmissions/{sub_id}",
                    headers=headers,
                    json={"data": {"type": "reviewSubmissions", "id": sub_id, "attributes": {"submitted": True}}},
                    timeout=30,
                )
                print(f"   [+] Submitted {name} {ver_str} (Build {build_num}) to App Review: HTTP {fin.status_code}")


def main():
    key_id = os.environ["ASC_KEY_ID"].strip()
    issuer_id = os.environ["ASC_ISSUER_ID"].strip()
    private_key = os.environ["ASC_PRIVATE_KEY"].strip()

    headers = {
        "Authorization": f"Bearer {make_token(key_id, issuer_id, private_key)}",
        "Content-Type": "application/json",
    }

    print("=== LISTING ALL APPS IN APP STORE CONNECT ===")
    apps_res = requests.get(f"{BASE_URL}/apps?limit=50", headers=headers, timeout=30)
    ruby_apps = []
    if apps_res.status_code == 200:
        for app in apps_res.json().get("data", []):
            aid = app["id"]
            attrs = app.get("attributes", {})
            aname = attrs.get("name", "")
            bundle = attrs.get("bundleId", "")
            sku = attrs.get("sku", "")
            print(f" - App: '{aname}' | id={aid} | bundleId={bundle} | sku={sku}")
            if "ruby" in aname.lower() or "dubi" in aname.lower() or "ruby" in bundle.lower():
                ruby_apps.append((aid, aname))

    for aid, aname in ruby_apps:
        disable_app_distribution(headers, aid, aname)

    headers["Authorization"] = f"Bearer {make_token(key_id, issuer_id, private_key)}"
    ensure_lipslay_latest_builds_submitted(headers)


if __name__ == "__main__":
    main()
