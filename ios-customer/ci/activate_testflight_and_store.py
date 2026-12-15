#!/usr/bin/env python3
import os
import re
import sys
import time
import jwt
import requests


def resolve_version_from_project_yml(default_ver="1.5.8", default_build="1521"):
    candidates = [
        os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "project.yml"),
        "project.yml",
        "ios-customer/project.yml",
    ]
    for path in candidates:
        if os.path.isfile(path):
            try:
                with open(path, "r", encoding="utf-8") as f:
                    content = f.read()
                m_ver = re.search(r'MARKETING_VERSION:\s*"?([0-9]+\.[0-9]+\.[0-9]+)"?', content)
                m_bld = re.search(r'CURRENT_PROJECT_VERSION:\s*"?([0-9]+)"?', content)
                ver = m_ver.group(1) if m_ver else default_ver
                bld = m_bld.group(1) if m_bld else default_build
                return ver, bld
            except Exception:
                pass
    return default_ver, default_build


def make_headers(key_id, issuer_id, private_key):
    now = int(time.time())
    token = jwt.encode(
        {"iss": issuer_id, "iat": now - 30, "exp": now + 1100, "aud": "appstoreconnect-v1"},
        private_key,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )
    return {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}


def ensure_review_details(base_url, headers, ver_id, notes_text):
    attrs = {
        "contactFirstName": "Sheraz",
        "contactLastName": "Aslam",
        "contactPhone": "+971542211770",
        "contactEmail": "drsherazaslam@gmail.com",
        "demoAccountRequired": True,
        "demoAccountName": "driver.test@lipslay.com",
        "demoAccountPassword": "123456",
        "notes": notes_text,
    }
    rd_res = requests.get(f"{base_url}/appStoreVersions/{ver_id}/appStoreReviewDetail", headers=headers)
    if rd_res.status_code == 200 and rd_res.json().get("data"):
        rd_id = rd_res.json()["data"]["id"]
        pr = requests.patch(
            f"{base_url}/appStoreReviewDetails/{rd_id}",
            headers=headers,
            json={"data": {"type": "appStoreReviewDetails", "id": rd_id, "attributes": attrs}},
        )
        print(f"Updated appStoreReviewDetails ({rd_id}): HTTP {pr.status_code}")
    else:
        cr = requests.post(
            f"{base_url}/appStoreReviewDetails",
            headers=headers,
            json={
                "data": {
                    "type": "appStoreReviewDetails",
                    "attributes": attrs,
                    "relationships": {
                        "appStoreVersion": {"data": {"type": "appStoreVersions", "id": ver_id}}
                    },
                }
            },
        )
        print(f"Created appStoreReviewDetails: HTTP {cr.status_code}")


def submit_version_for_review(base_url, headers, app_id, editable_ver_id, app_label, target_version_str):
    subs_res = requests.get(
        f"{base_url}/reviewSubmissions",
        headers=headers,
        params={"filter[app]": app_id},
    )
    submissions = subs_res.json().get("data", []) if subs_res.status_code == 200 else []

    # Step A: Resolve & resubmit any existing UNRESOLVED_ISSUES submission (from a prior REJECTED version)
    for s in submissions:
        sid = s["id"]
        s_state = s.get("attributes", {}).get("state", "")
        if s_state == "UNRESOLVED_ISSUES":
            items_res = requests.get(f"{base_url}/reviewSubmissions/{sid}/items", headers=headers)
            items = items_res.json().get("data", []) if items_res.status_code == 200 else []
            for it in items:
                iid = it["id"]
                pr = requests.patch(
                    f"{base_url}/reviewSubmissionItems/{iid}",
                    headers=headers,
                    json={"data": {"type": "reviewSubmissionItems", "id": iid, "attributes": {"resolved": True}}},
                )
                print(f"Resolved reviewSubmissionItem {iid} on {sid}: HTTP {pr.status_code}")
            fin_u = requests.patch(
                f"{base_url}/reviewSubmissions/{sid}",
                headers=headers,
                json={"data": {"type": "reviewSubmissions", "id": sid, "attributes": {"submitted": True}}},
            )
            print(f"Resubmitted UNRESOLVED_ISSUES submission {sid}: HTTP {fin_u.status_code}")
            if fin_u.status_code in (200, 201):
                return
            for it in items:
                iid = it["id"]
                requests.patch(
                    f"{base_url}/reviewSubmissionItems/{iid}",
                    headers=headers,
                    json={"data": {"type": "reviewSubmissionItems", "id": iid, "attributes": {"removed": True}}},
                )
                requests.delete(f"{base_url}/reviewSubmissionItems/{iid}", headers=headers)
            requests.patch(
                f"{base_url}/reviewSubmissions/{sid}",
                headers=headers,
                json={"data": {"type": "reviewSubmissions", "id": sid, "attributes": {"canceled": True}}},
            )
            time.sleep(2)

    # Step B: Reuse READY_FOR_REVIEW or create new reviewSubmission
    sub_id = None
    subs_res2 = requests.get(f"{base_url}/reviewSubmissions", headers=headers, params={"filter[app]": app_id})
    if subs_res2.status_code == 200:
        for s in subs_res2.json().get("data", []):
            if s.get("attributes", {}).get("state") == "READY_FOR_REVIEW":
                sub_id = s["id"]
                print(f"Reusing existing READY_FOR_REVIEW submission: {sub_id}")
                break

    if not sub_id:
        sub = requests.post(
            f"{base_url}/reviewSubmissions",
            headers=headers,
            json={
                "data": {
                    "type": "reviewSubmissions",
                    "attributes": {"platform": "IOS"},
                    "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
                }
            },
        )
        print(f"Created reviewSubmission HTTP {sub.status_code}")
        if sub.status_code in (200, 201):
            sub_id = sub.json()["data"]["id"]
        else:
            print(f"reviewSubmissions error: {sub.text[:400]}")

    if sub_id:
        item_res = requests.post(
            f"{base_url}/reviewSubmissionItems",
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
        )
        print(f"Attached version item to reviewSubmission ({sub_id}): HTTP {item_res.status_code}")
        if item_res.status_code not in (200, 201):
            print(f"reviewSubmissionItems error detail: {item_res.text[:600]}")

        fin = requests.patch(
            f"{base_url}/reviewSubmissions/{sub_id}",
            headers=headers,
            json={"data": {"type": "reviewSubmissions", "id": sub_id, "attributes": {"submitted": True}}},
        )
        print(f"Submitted {app_label} {target_version_str} to App Review: HTTP {fin.status_code}")
        if fin.status_code not in (200, 201):
            print(f"Submission response detail: {fin.text[:500]}")

    # Step C: Verify final appStoreState and try legacy fallback if needed
    chk_v = requests.get(f"{base_url}/appStoreVersions/{editable_ver_id}", headers=headers)
    v_state = chk_v.json().get("data", {}).get("attributes", {}).get("appStoreState", "") if chk_v.status_code == 200 else ""
    print(f"Post-submit App Store Version state: {v_state}")
    if v_state not in ("WAITING_FOR_REVIEW", "IN_REVIEW", "PENDING_DEVELOPER_RELEASE", "READY_FOR_SALE"):
        leg = requests.post(
            f"{base_url}/appStoreVersionSubmissions",
            headers=headers,
            json={
                "data": {
                    "type": "appStoreVersionSubmissions",
                    "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": editable_ver_id}}},
                }
            },
        )
        print(f"Fallback appStoreVersionSubmissions HTTP {leg.status_code}: {leg.text[:300]}")


def main():
    key_id = os.environ["ASC_KEY_ID"].strip()
    issuer_id = os.environ["ASC_ISSUER_ID"].strip()
    key_path = os.path.expanduser(f"~/.appstoreconnect/private_keys/AuthKey_{key_id}.p8")

    with open(key_path, "r", encoding="utf-8") as f:
        private_key = f.read().strip()

    headers = make_headers(key_id, issuer_id, private_key)
    base_url = "https://api.appstoreconnect.apple.com/v1"
    app_id = "6477719247"

    target_version_str, target_build_num = resolve_version_from_project_yml("1.5.8", "1521")
    print(f"=== Activating TestFlight & App Store Version {target_version_str} (Build {target_build_num}) for Lipslay Customer (App ID: {app_id}) ===")

    wait_for_new = any(flag in sys.argv for flag in ("--wait", "--wait-for-1503", "--wait-for-build"))
    max_attempts = 28 if wait_for_new else 1

    target_build_id = None
    target_build_version = None
    for attempt in range(max_attempts):
        headers = make_headers(key_id, issuer_id, private_key)
        r = requests.get(
            f"{base_url}/builds",
            headers=headers,
            params={"filter[app]": app_id, "sort": "-uploadedDate", "limit": 10},
        )
        if r.status_code == 200:
            builds = r.json().get("data", [])
            for b in builds:
                bid = b["id"]
                bver = b["attributes"].get("version", "")
                state = b["attributes"].get("processingState", "")
                enc = b["attributes"].get("usesNonExemptEncryption")
                print(f" - Found build {bver} (id={bid}, state={state}, usesNonExemptEncryption={enc})")

                if enc is not False:
                    pr = requests.patch(
                        f"{base_url}/builds/{bid}",
                        headers=headers,
                        json={"data": {"type": "builds", "id": bid, "attributes": {"usesNonExemptEncryption": False}}},
                    )
                    print(f"   Cleared export compliance on build {bver}: HTTP {pr.status_code}")

                if state == "VALID" and bver == target_build_num and not target_build_id:
                    target_build_id = bid
                    target_build_version = bver
            if target_build_id or not wait_for_new:
                break
        if attempt < max_attempts - 1:
            print(f"Waiting 15s for newest build {target_build_num} processing ({attempt + 1}/{max_attempts})...")
            time.sleep(15)

    headers = make_headers(key_id, issuer_id, private_key)
    print(f"Selected active build: {target_build_version} (id={target_build_id})")

    bg_res = requests.get(f"{base_url}/apps/{app_id}/betaGroups", headers=headers)
    internal_group_id = None
    if bg_res.status_code == 200:
        for g in bg_res.json().get("data", []):
            if g.get("attributes", {}).get("isInternalGroup"):
                internal_group_id = g["id"]

    if not internal_group_id:
        cg = requests.post(
            f"{base_url}/betaGroups",
            headers=headers,
            json={
                "data": {
                    "type": "betaGroups",
                    "attributes": {
                        "name": "Lipslay Internal Testers",
                        "isInternalGroup": True,
                        "hasAccessToAllBuilds": True,
                    },
                    "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
                }
            },
        )
        if cg.status_code in (200, 201):
            internal_group_id = cg.json()["data"]["id"]

    if internal_group_id and target_build_id:
        ab = requests.post(
            f"{base_url}/betaGroups/{internal_group_id}/relationships/builds",
            headers=headers,
            json={"data": [{"type": "builds", "id": target_build_id}]},
        )
        print(f"Attached build {target_build_version} to Internal Beta Group: HTTP {ab.status_code}")

    subs_res = requests.get(f"{base_url}/reviewSubmissions", headers=headers, params={"filter[app]": app_id})
    if subs_res.status_code == 200:
        for s in subs_res.json().get("data", []):
            s_state = s.get("attributes", {}).get("state", "")
            if s_state == "WAITING_FOR_REVIEW":
                sid = s["id"]
                cr = requests.patch(
                    f"{base_url}/reviewSubmissions/{sid}",
                    headers=headers,
                    json={"data": {"type": "reviewSubmissions", "id": sid, "attributes": {"canceled": True}}},
                )
                print(f" - Canceled existing WAITING_FOR_REVIEW submission {sid}: HTTP {cr.status_code}")
                time.sleep(3)

    ver_res = requests.get(f"{base_url}/apps/{app_id}/appStoreVersions", headers=headers)
    editable_ver_id = None
    if ver_res.status_code == 200:
        for v in ver_res.json().get("data", []):
            v_attrs = v.get("attributes", {})
            v_str = v_attrs.get("versionString")
            v_state = v_attrs.get("appStoreState")
            print(f" - App Store Version: {v_str} | state: {v_state} | id: {v['id']}")
            if v_state not in ("READY_FOR_SALE", "REMOVED_FROM_SALE", "REPLACED_WITH_NEW_VERSION"):
                editable_ver_id = v["id"]
                if v_str != target_version_str:
                    up = requests.patch(
                        f"{base_url}/appStoreVersions/{editable_ver_id}",
                        headers=headers,
                        json={"data": {"type": "appStoreVersions", "id": editable_ver_id, "attributes": {"versionString": target_version_str}}},
                    )
                    print(f"Updated existing editable version {v_str} -> {target_version_str}: HTTP {up.status_code}")

    if not editable_ver_id:
        print(f"Creating new App Store Distribution Version {target_version_str}...")
        cv = requests.post(
            f"{base_url}/appStoreVersions",
            headers=headers,
            json={
                "data": {
                    "type": "appStoreVersions",
                    "attributes": {"platform": "IOS", "versionString": target_version_str, "releaseType": "AFTER_APPROVAL"},
                    "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
                }
            },
        )
        print(f"Create App Store Version {target_version_str} response ({cv.status_code}): {cv.text[:300]}")
        if cv.status_code in (200, 201):
            editable_ver_id = cv.json()["data"]["id"]

    if editable_ver_id:
        loc_res = requests.get(f"{base_url}/appStoreVersions/{editable_ver_id}/appStoreVersionLocalizations", headers=headers)
        if loc_res.status_code == 200:
            for loc in loc_res.json().get("data", []):
                lid = loc["id"]
                ul = requests.patch(
                    f"{base_url}/appStoreVersionLocalizations/{lid}",
                    headers=headers,
                    json={
                        "data": {
                            "type": "appStoreVersionLocalizations",
                            "id": lid,
                            "attributes": {
                                "whatsNew": (
                                    f"Lipslay UAE Super-App v{target_version_str}:\n"
                                    "• Lipslay AI Concierge + Jobs Hub with instant UAE city/area slot discovery & 1-tap booking\n"
                                    "• Home Salon & Spa Express Booking with reference photos, GIFT50 perks & Tax Invoice PDF export\n"
                                    "• Beauty & B2B Shop for authentic salon products across all 7 UAE Emirates\n"
                                    "• Universal Reels v2 + Search, Live Simulcast Studio & WebRTC HD Calling with CallKit"
                                )
                            },
                        }
                    },
                )
                print(f"Updated What's New on localization {lid}: HTTP {ul.status_code}")
                if ul.status_code not in (200, 201):
                    print(f"What's New error detail: {ul.text[:500]}")

        review_notes = (
            f"Lipslay Customer v{target_version_str} (Build {target_build_num}) — UAE Home Salon, Spa & Beauty Super-App\n\n"
            "DEMO ACCOUNT CREDENTIALS:\n"
            "- Email: driver.test@lipslay.com\n"
            "- Password: 123456\n"
            "- Guest Mode: Available immediately on launch across all 7 UAE Emirates.\n\n"
            "KEY FEATURES TO TEST:\n"
            "1. Lipslay AI Concierge + Jobs Hub, Home Salon & Spa Express Booking, and Tax Invoice PDF export across all 7 UAE Emirates.\n"
            "2. Beauty & B2B Shop, Universal Reels v2 + Search, Multi-Live Simulcast Studio, and WebRTC HD Calling.\n"
            "3. Physical service bookings & Beauty Shop orders use Stripe / Lipslay Wallet; digital membership & badge tiers are milestone/reader-only.\n"
            "4. UGC Moderation: Report & Block controls are built into Reels, Comments, Chat, Hamsafar, and Community profiles.\n"
            "5. Account Deletion: Available directly in-app under Profile -> Delete Account."
        )
        ensure_review_details(base_url, headers, editable_ver_id, review_notes)

        if target_build_id:
            ab_ver = requests.patch(
                f"{base_url}/appStoreVersions/{editable_ver_id}/relationships/build",
                headers=headers,
                json={"data": {"type": "builds", "id": target_build_id}},
            )
            print(f"Attached build {target_build_version} to App Store Version {target_version_str}: HTTP {ab_ver.status_code}")
            submit_version_for_review(base_url, headers, app_id, editable_ver_id, "Lipslay Customer", target_version_str)


if __name__ == "__main__":
    main()
