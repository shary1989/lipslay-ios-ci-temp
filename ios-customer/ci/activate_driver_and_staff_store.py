#!/usr/bin/env python3
"""
Inspects the live App Store Connect status of all 3 Lipslay iOS apps:
1. Lipslay Customer (6477719247)
2. Lipslay Driver Partner (6828650206)
3. Lipslay Staff (6828650664)

And activates App Availability (/v2/appAvailabilities + /v1/territoryAvailabilities) and Free Price Schedule
(/v1/appPriceSchedules) for Lipslay Driver Partner (6828650206) and Lipslay Staff (6828650664) so that
their approved versions transition from 'Removed from App Store' (REMOVED_FROM_SALE) to 'Ready for Distribution' (READY_FOR_SALE).
"""

import base64
import json
import os
import time
import jwt
import requests

BASE_URL = "https://api.appstoreconnect.apple.com/v1"
BASE_URL_V2 = "https://api.appstoreconnect.apple.com/v2"

APPS = [
    {
        "name": "Lipslay Customer",
        "app_id": "6477719247",
        "ver_id": "05d58ede-5bac-48e1-aa47-5af366ef747d",
    },
    {
        "name": "Lipslay Driver Partner",
        "app_id": "6828650206",
        "ver_id": "9f61ebaf-1abf-42ee-af13-ef964d54b1be",
    },
    {
        "name": "Lipslay Staff",
        "app_id": "6828650664",
        "ver_id": "b180c372-cbd4-433e-9156-64d7a2cfa614",
    },
]


def make_token(key_id: str, issuer_id: str, private_key: str) -> str:
    now = int(time.time())
    return jwt.encode(
        {"iss": issuer_id, "iat": now - 30, "exp": now + 1100, "aud": "appstoreconnect-v1"},
        private_key,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )


def inspect_apps(headers: dict) -> None:
    for app in APPS:
        app_id = app["app_id"]
        name = app["name"]
        print(f"\n==================== {name} ({app_id}) ====================")
        v_res = requests.get(
            f"{BASE_URL}/apps/{app_id}/appStoreVersions",
            headers=headers,
            params={"include": "build,appStoreVersionSubmission"},
            timeout=30,
        )
        if v_res.status_code == 200:
            for v in v_res.json().get("data", []):
                attrs = v.get("attributes", {})
                b_rel = v.get("relationships", {}).get("build", {}).get("data")
                print(
                    f"   Version {v['id']} ({attrs.get('versionString')}): "
                    f"appStoreState={attrs.get('appStoreState')} | "
                    f"appVersionState={attrs.get('appVersionState')} | "
                    f"releaseType={attrs.get('releaseType')} | "
                    f"build={b_rel}"
                )

        rs_res = requests.get(
            f"{BASE_URL}/reviewSubmissions",
            headers=headers,
            params={"filter[app]": app_id, "include": "items"},
            timeout=30,
        )
        if rs_res.status_code == 200:
            for rs in rs_res.json().get("data", []):
                rs_attrs = rs.get("attributes", {})
                print(
                    f"   ReviewSubmission {rs['id']}: state={rs_attrs.get('state')} | "
                    f"submittedDate={rs_attrs.get('submittedDate')}"
                )
            for inc in rs_res.json().get("included", []):
                if inc.get("type") == "reviewSubmissionItems":
                    print(f"      Item {inc['id']}: state={inc.get('attributes', {}).get('state')}")


def get_all_territories(headers: dict) -> list[str]:
    terr_ids = []
    next_url = f"{BASE_URL}/territories?limit=200"
    while next_url:
        r = requests.get(next_url, headers=headers, timeout=30)
        if r.status_code != 200:
            print(f"[!] GET territories returned {r.status_code}: {r.text[:300]}")
            break
        rj = r.json()
        for item in rj.get("data", []):
            terr_ids.append(item["id"])
        next_url = rj.get("links", {}).get("next")
    print(f"[*] Fetched {len(terr_ids)} territories from App Store Connect.")
    return terr_ids


def ensure_free_price_schedule(headers: dict, app_id: str, app_name: str) -> None:
    ps_get = requests.get(f"{BASE_URL}/apps/{app_id}/appPriceSchedule", headers=headers, timeout=30)
    print(f"[*] [{app_name}] GET /apps/{app_id}/appPriceSchedule -> HTTP {ps_get.status_code}: {ps_get.text[:300]}")

    pp_res = requests.get(
        f"{BASE_URL}/apps/{app_id}/appPricePoints",
        headers=headers,
        params={"filter[territory]": "USA", "limit": 200},
        timeout=30,
    )
    free_pp_id = None
    if pp_res.status_code == 200:
        for pp in pp_res.json().get("data", []):
            price_val = str(pp.get("attributes", {}).get("customerPrice", ""))
            if price_val in ("0", "0.0", "0.00"):
                free_pp_id = pp["id"]
                break

    if not free_pp_id:
        print(f"[!] [{app_name}] Could not find $0.00 pricePoint!")
        return

    sched_res = requests.post(
        f"{BASE_URL}/appPriceSchedules",
        headers=headers,
        json={
            "data": {
                "type": "appPriceSchedules",
                "relationships": {
                    "app": {"data": {"type": "apps", "id": app_id}},
                    "baseTerritory": {"data": {"type": "territories", "id": "USA"}},
                    "manualPrices": {"data": [{"type": "appPrices", "id": "${price1}"}]},
                },
            },
            "included": [
                {
                    "type": "appPrices",
                    "id": "${price1}",
                    "attributes": {"startDate": None},
                    "relationships": {
                        "appPricePoint": {"data": {"type": "appPricePoints", "id": free_pp_id}}
                    },
                }
            ],
        },
        timeout=30,
    )
    print(f"[+] [{app_name}] POST /appPriceSchedules ($0.00 Free) -> HTTP {sched_res.status_code}: {sched_res.text[:300]}")


def ensure_app_availability(headers: dict, app_id: str, app_name: str, territories: list[str]) -> None:
    print(f"\n[*] Configuring App Availability (Territories) for {app_name} ({app_id})...")
    # 1. Check /v2/appAvailabilities/{app_id}
    av2 = requests.get(f"{BASE_URL_V2}/appAvailabilities/{app_id}", headers=headers, timeout=30)
    print(f"    GET /v2/appAvailabilities/{app_id} -> HTTP {av2.status_code}: {av2.text[:300]}")

    # 2. If not found (404), create via POST /v2/appAvailabilities
    if av2.status_code == 404:
        ta_refs = []
        included = []
        for t_id in territories:
            local_id = f"${{ta_{t_id}}}"
            is_avail = t_id != "CHN"
            ta_refs.append({"type": "territoryAvailabilities", "id": local_id})
            included.append(
                {
                    "type": "territoryAvailabilities",
                    "id": local_id,
                    "attributes": {
                        "available": is_avail,
                    },
                    "relationships": {
                        "territory": {
                            "data": {"type": "territories", "id": t_id}
                        }
                    },
                }
            )

        post_res = requests.post(
            f"{BASE_URL_V2}/appAvailabilities",
            headers=headers,
            json={
                "data": {
                    "type": "appAvailabilities",
                    "attributes": {
                        "availableInNewTerritories": True,
                    },
                    "relationships": {
                        "app": {"data": {"type": "apps", "id": app_id}},
                        "territoryAvailabilities": {"data": ta_refs},
                    },
                },
                "included": included,
            },
            timeout=60,
        )
        print(f"    POST /v2/appAvailabilities -> HTTP {post_res.status_code}: {post_res.text[:600]}")

    # 3. Also check GET /v2/appAvailabilities/{app_id}/territoryAvailabilities
    ta_get = requests.get(
        f"{BASE_URL_V2}/appAvailabilities/{app_id}/territoryAvailabilities?include=territory&limit=200",
        headers=headers,
        timeout=30,
    )
    print(f"    GET /v2/appAvailabilities/{app_id}/territoryAvailabilities -> HTTP {ta_get.status_code}")
    if ta_get.status_code == 200:
        items = ta_get.json().get("data", [])
        avail_true = sum(1 for x in items if x.get("attributes", {}).get("available") is True)
        avail_false = sum(1 for x in items if x.get("attributes", {}).get("available") is False)
        print(f"    Territory summary for {app_name}: total={len(items)}, available=True: {avail_true}, available=False: {avail_false}")
        # If available_true == 0, patch ARE, USA, GBR, SAU, etc. (all except CHN) to available=True!
        if avail_true == 0:
            print(f"    [!] 0 territories are currently available=True for {app_name}! Activating territories now...")
            patched_ok = 0
            for x in items:
                ta_id = x["id"]
                t_id = x.get("relationships", {}).get("territory", {}).get("data", {}).get("id")
                if not t_id:
                    try:
                        padded = ta_id + "=" * (-len(ta_id) % 4)
                        dec = json.loads(base64.urlsafe_b64decode(padded).decode("utf-8"))
                        t_id = dec.get("t")
                    except Exception:
                        pass
                if t_id == "CHN":
                    continue
                pr = requests.patch(
                    f"{BASE_URL}/territoryAvailabilities/{ta_id}",
                    headers=headers,
                    json={
                        "data": {
                            "type": "territoryAvailabilities",
                            "id": ta_id,
                            "attributes": {
                                "available": True,
                                "releaseDate": "2026-11-01",
                                "preOrderEnabled": False,
                            },
                        }
                    },
                    timeout=30,
                )
                if pr.status_code in (200, 201):
                    patched_ok += 1
                elif patched_ok == 0:
                    print(f"    [!] Sample PATCH /v1/territoryAvailabilities/{ta_id} ({t_id}) failed ({pr.status_code}): {pr.text[:300]}")
            print(f"    [+] Patched {patched_ok} territories to available=True for {app_name}!")


def main():
    key_id = os.environ["ASC_KEY_ID"].strip()
    issuer_id = os.environ["ASC_ISSUER_ID"].strip()
    private_key = os.environ["ASC_PRIVATE_KEY"].strip()

    headers = {
        "Authorization": f"Bearer {make_token(key_id, issuer_id, private_key)}",
        "Content-Type": "application/json",
    }

    print("=== STEP 1: INITIAL STATE OF ALL 3 APPS ===")
    inspect_apps(headers)

    territories = get_all_territories(headers)

    print("\n=== STEP 2: CONFIGURE PRICING & TERRITORY AVAILABILITY FOR DRIVER & STAFF ===")
    for app in APPS[1:]:
        headers["Authorization"] = f"Bearer {make_token(key_id, issuer_id, private_key)}"
        ensure_free_price_schedule(headers, app["app_id"], app["name"])
        ensure_app_availability(headers, app["app_id"], app["name"], territories)

        # Also check if appStoreVersionReleaseRequests is needed
        rel_req = requests.post(
            f"{BASE_URL}/appStoreVersionReleaseRequests",
            headers=headers,
            json={
                "data": {
                    "type": "appStoreVersionReleaseRequests",
                    "relationships": {
                        "appStoreVersion": {
                            "data": {"type": "appStoreVersions", "id": app["ver_id"]}
                        }
                    },
                }
            },
            timeout=30,
        )
        print(f"[*] [{app['name']}] POST /appStoreVersionReleaseRequests -> HTTP {rel_req.status_code}: {rel_req.text[:300]}")

    time.sleep(5)
    print("\n=== STEP 3: FINAL STATE OF ALL 3 APPS ===")
    headers["Authorization"] = f"Bearer {make_token(key_id, issuer_id, private_key)}"
    inspect_apps(headers)


if __name__ == "__main__":
    main()
