#!/usr/bin/env python3
"""Zero-dependency App Store Connect Live Publisher for VelCall iOS (com.velcall.app).
Uploads signed IPA via /v1/buildUploads, activates TestFlight Internal Group, populates
all App Store metadata, screenshots, age ratings, free pricing, review details, and submits to App Review.
"""
import base64
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request


BASE_URL = "https://api.appstoreconnect.apple.com/v1"


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def der_ecdsa_to_p1363(der: bytes, size: int = 32) -> bytes:
    if der[0] != 0x30:
        raise ValueError("Invalid DER sequence tag")
    idx = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    r_len = der[idx + 1]
    r = der[idx + 2 : idx + 2 + r_len].lstrip(b"\x00")
    idx = idx + 2 + r_len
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


def http_req(method: str, url: str, headers: dict, params: dict = None, body=None, raw_bytes: bytes = None):
    if params:
        url = f"{url}?{urllib.parse.urlencode(params)}"
    if raw_bytes is not None:
        data = raw_bytes
    elif body is not None:
        data = json.dumps(body).encode("utf-8")
    else:
        data = None
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            raw = resp.read()
            txt = raw.decode("utf-8", errors="replace")
            try:
                parsed = json.loads(txt) if txt else {}
            except Exception:
                parsed = {}
            return resp.status, parsed, txt, raw
    except urllib.error.HTTPError as e:
        raw = e.read()
        txt = raw.decode("utf-8", errors="replace")
        try:
            parsed = json.loads(txt) if txt else {}
        except Exception:
            parsed = {}
        return e.code, parsed, txt, raw


def download_release_ipa(gh_token: str, asset_name: str, out_path: str) -> bool:
    gh_headers = {"Accept": "application/vnd.github+json", "User-Agent": "velcall-publisher"}
    if gh_token:
        gh_headers["Authorization"] = f"Bearer {gh_token}"
    st, rel, txt, _ = http_req(
        "GET",
        "https://api.github.com/repos/shary1989/lipslay/releases/tags/velcall-ios-v1.0.0",
        gh_headers,
    )
    if st != 200:
        print(f"[!] GitHub release lookup returned {st}: {txt[:240]}")
        return False
    asset_url = None
    for a in rel.get("assets", []):
        if a.get("name") == asset_name:
            asset_url = a.get("url")
            break
    if not asset_url:
        print(f"[!] Asset {asset_name} not yet uploaded to velcall-ios-v1.0.0 release.")
        return False
    dl_headers = dict(gh_headers)
    dl_headers["Accept"] = "application/octet-stream"
    st2, _, txt2, raw_ipa = http_req("GET", asset_url, dl_headers)
    if st2 != 200:
        print(f"[!] Failed downloading {asset_name} ({st2}): {txt2[:200]}")
        return False
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "wb") as f:
        f.write(raw_ipa)
    print(f"[+] Downloaded {asset_name} ({len(raw_ipa)} bytes)")
    return True


def upload_ipa_and_wait_valid(key_id, issuer_id, private_key, app_id: str, short_ver: str, build_num: str, ipa_path: str):
    def fresh_headers():
        return {"Authorization": f"Bearer {make_asc_jwt(key_id, issuer_id, private_key)}", "Content-Type": "application/json"}

    headers = fresh_headers()
    # Check if build already exists
    st_b, d_b, _, _ = http_req("GET", f"{BASE_URL}/builds", headers, params={"filter[app]": app_id, "filter[version]": build_num})
    if st_b == 200:
        for b in d_b.get("data", []):
            p_st = b.get("attributes", {}).get("processingState")
            if p_st == "VALID":
                print(f"[=] Build {build_num} ({b['id']}) is already VALID in App Store Connect!")
                return b["id"]

    with open(ipa_path, "rb") as f:
        ipa_bytes = f.read()
    file_size = len(ipa_bytes)
    sha256_hex = hashlib.sha256(ipa_bytes).hexdigest()

    st_bu, d_bu, txt_bu, _ = http_req(
        "POST",
        f"{BASE_URL}/buildUploads",
        headers,
        body={
            "data": {
                "type": "buildUploads",
                "attributes": {
                    "cfBundleShortVersionString": short_ver,
                    "cfBundleVersion": build_num,
                    "platform": "IOS",
                },
                "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
            }
        },
    )
    print(f"[*] Create buildUpload {build_num} ({st_bu}): {txt_bu[:300]}")
    if st_bu not in (200, 201):
        raise RuntimeError(f"buildUploads failed ({st_bu}): {txt_bu}")
    bu_id = d_bu["data"]["id"]

    st_bf, d_bf, txt_bf, _ = http_req(
        "POST",
        f"{BASE_URL}/buildUploadFiles",
        headers,
        body={
            "data": {
                "type": "buildUploadFiles",
                "attributes": {
                    "assetType": "ASSET",
                    "fileName": f"VelCall-{short_ver}-b{build_num}.ipa",
                    "fileSize": file_size,
                    "uti": "com.apple.ipa",
                },
                "relationships": {"buildUpload": {"data": {"type": "buildUploads", "id": bu_id}}},
            }
        },
    )
    if st_bf not in (200, 201):
        raise RuntimeError(f"buildUploadFiles failed ({st_bf}): {txt_bf}")
    buf_id = d_bf["data"]["id"]
    ops = d_bf["data"]["attributes"].get("uploadOperations", [])
    for idx, op in enumerate(ops, start=1):
        op_hdrs = {h["name"]: h["value"] for h in op.get("requestHeaders", [])}
        chunk = ipa_bytes[op["offset"] : op["offset"] + op["length"]]
        st_u, _, txt_u, _ = http_req(op["method"], op["url"], op_hdrs, raw_bytes=chunk)
        print(f"    Chunk {idx}/{len(ops)} ({len(chunk)} bytes): HTTP {st_u}")
        if st_u not in (200, 201, 204):
            raise RuntimeError(f"Chunk upload failed ({st_u}): {txt_u[:200]}")

    st_cm, _, txt_cm, _ = http_req(
        "PATCH",
        f"{BASE_URL}/buildUploadFiles/{buf_id}",
        headers,
        body={
            "data": {
                "type": "buildUploadFiles",
                "id": buf_id,
                "attributes": {
                    "uploaded": True,
                    "sourceFileChecksums": {"file": {"hash": sha256_hex, "algorithm": "SHA_256"}},
                },
            }
        },
    )
    if st_cm not in (200, 201):
        st_cm, _, txt_cm, _ = http_req(
            "PATCH",
            f"{BASE_URL}/buildUploadFiles/{buf_id}",
            headers,
            body={"data": {"type": "buildUploadFiles", "id": buf_id, "attributes": {"uploaded": True}}},
        )
    print(f"[+] Commit buildUploadFile ({st_cm}): {txt_cm[:250]}")

    print(f"[*] Waiting for Apple to process VelCall Build {build_num} into VALID state...")
    for attempt in range(45):
        time.sleep(10)
        headers = fresh_headers()
        _, d_uchk, _, _ = http_req("GET", f"{BASE_URL}/buildUploads/{bu_id}", headers)
        u_state = d_uchk.get("data", {}).get("attributes", {}).get("state", {})
        st_b, d_b, _, _ = http_req("GET", f"{BASE_URL}/builds", headers, params={"filter[app]": app_id, "filter[version]": build_num})
        builds = d_b.get("data", []) if st_b == 200 else []
        if builds:
            b = builds[0]
            b_id = b["id"]
            p_st = b["attributes"].get("processingState")
            print(f"    Attempt {attempt + 1}: Build {build_num} ({b_id}) processingState={p_st} | uploadState={u_state}")
            if p_st == "VALID":
                http_req(
                    "PATCH",
                    f"{BASE_URL}/builds/{b_id}",
                    headers,
                    body={"data": {"type": "builds", "id": b_id, "attributes": {"usesNonExemptEncryption": False}}},
                )
                return b_id
            if p_st in ("FAILED", "INVALID"):
                raise RuntimeError(f"Build {build_num} processing failed: {p_st} | {u_state}")
        else:
            print(f"    Attempt {attempt + 1}: Build {build_num} indexing... uploadState={u_state}")
            if isinstance(u_state, dict) and u_state.get("state") == "FAILED":
                raise RuntimeError(f"BuildUpload {build_num} failed: {u_state}")
    raise RuntimeError(f"Timed out waiting for Build {build_num} to reach VALID")


def upload_screenshots(headers: dict, ver_loc_id: str, shot_dir: str):
    st_s, d_s, _, _ = http_req("GET", f"{BASE_URL}/appStoreVersionLocalizations/{ver_loc_id}/appScreenshotSets", headers)
    existing_sets = {s["attributes"]["screenshotDisplayType"]: s["id"] for s in d_s.get("data", [])} if st_s == 200 else {}

    for dtype in ("APP_IPHONE_67", "APP_IPHONE_65", "APP_IPHONE_61", "APP_IPAD_PRO_3GEN_129"):
        set_id = existing_sets.get(dtype)
        if not set_id:
            st_c, d_c, txt_c, _ = http_req(
                "POST",
                f"{BASE_URL}/appScreenshotSets",
                headers,
                body={
                    "data": {
                        "type": "appScreenshotSets",
                        "attributes": {"screenshotDisplayType": dtype},
                        "relationships": {
                            "appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations", "id": ver_loc_id}}
                        },
                    }
                },
            )
            if st_c not in (200, 201):
                print(f"   [!] Skip screenshot set {dtype} ({st_c}): {txt_c[:180]}")
                continue
            set_id = d_c["data"]["id"]

        st_l, d_l, _, _ = http_req("GET", f"{BASE_URL}/appScreenshotSets/{set_id}/appScreenshots", headers)
        cur = [x for x in d_l.get("data", []) if x.get("attributes", {}).get("assetDeliveryState", {}).get("state") in ("COMPLETE", "UPLOAD_COMPLETE")] if st_l == 200 else []
        if len(cur) >= 3:
            print(f"   [=] Screenshot set {dtype} already has {len(cur)} screenshots.")
            continue

        for idx in (1, 2, 3):
            fn = f"velcall_{dtype}_{idx}.png"
            fp = os.path.join(shot_dir, fn)
            if not os.path.exists(fp):
                continue
            with open(fp, "rb") as f:
                png_bytes = f.read()
            md5_hex = hashlib.md5(png_bytes).hexdigest()
            st_r, d_r, txt_r, _ = http_req(
                "POST",
                f"{BASE_URL}/appScreenshots",
                headers,
                body={
                    "data": {
                        "type": "appScreenshots",
                        "attributes": {"fileSize": len(png_bytes), "fileName": fn},
                        "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}},
                    }
                },
            )
            if st_r not in (200, 201):
                print(f"   [!] Reserve screenshot {fn} failed ({st_r}): {txt_r[:180]}")
                continue
            sc_id = d_r["data"]["id"]
            for op in d_r["data"]["attributes"].get("uploadOperations", []):
                op_hdrs = {h["name"]: h["value"] for h in op.get("requestHeaders", [])}
                chunk = png_bytes[op["offset"] : op["offset"] + op["length"]]
                http_req(op["method"], op["url"], op_hdrs, raw_bytes=chunk)
            st_cm, _, _, _ = http_req(
                "PATCH",
                f"{BASE_URL}/appScreenshots/{sc_id}",
                headers,
                body={
                    "data": {
                        "type": "appScreenshots",
                        "id": sc_id,
                        "attributes": {"uploaded": True, "sourceFileChecksum": md5_hex},
                    }
                },
            )
            print(f"   [+] Uploaded screenshot {fn}: HTTP {st_cm}")


def main():
    key_id = os.environ["ASC_KEY_ID"].strip()
    issuer_id = os.environ["ASC_ISSUER_ID"].strip()
    private_key = os.environ["ASC_PRIVATE_KEY"].strip()
    gh_token = os.environ.get("GITHUB_TOKEN", "").strip()

    headers = {"Authorization": f"Bearer {make_asc_jwt(key_id, issuer_id, private_key)}", "Content-Type": "application/json"}
    os.makedirs("build/signing", exist_ok=True)

    st_apps, d_apps, txt_apps, _ = http_req("GET", f"{BASE_URL}/apps", headers, params={"limit": 50})
    if st_apps != 200:
        sys.exit(f"Failed listing App Store Connect apps ({st_apps}): {txt_apps}")

    all_apps = []
    velcall_app_id = ""
    for a in d_apps.get("data", []):
        attrs = a.get("attributes", {})
        bid = attrs.get("bundleId", "")
        nm = attrs.get("name", "")
        all_apps.append({"id": a["id"], "name": nm, "bundleId": bid})
        if bid == "com.velcall.app" or "velcall" in bid.lower() or "velcall" in nm.lower():
            velcall_app_id = a["id"]

    print("[*] Existing App Store Connect Apps:", json.dumps(all_apps, indent=2))
    if not velcall_app_id:
        status_payload = {
            "status": "NEED_NEW_APP_RECORD",
            "bundle_id": "com.velcall.app",
            "existing_apps": all_apps,
            "message": "App record for com.velcall.app does not exist in App Store Connect yet.",
        }
        with open("build/signing/live_status.json", "w", encoding="utf-8") as f:
            json.dump(status_payload, f, indent=2)
        print("=== VELCALL_ASC_APP_MISSING ===")
        print(json.dumps(status_payload, indent=2))
        return

    print(f"[+] Found VelCall App Store Connect App ID: {velcall_app_id}")

    # 1. Download & upload signed Build 2 IPA (fallback to Build 1 if Build 2 not yet attached)
    ipa_local = "build/VelCall-live-signed.ipa"
    build_num = "2"
    if not download_release_ipa(gh_token, "VelCall-v1.0.0-b2-signed.ipa", ipa_local):
        if download_release_ipa(gh_token, "VelCall-v1.0.0-signed.ipa", ipa_local):
            build_num = "1"
        else:
            sys.exit("Could not find signed VelCall IPA in velcall-ios-v1.0.0 release.")

    valid_build_id = upload_ipa_and_wait_valid(key_id, issuer_id, private_key, velcall_app_id, "1.0.0", build_num, ipa_local)
    headers = {"Authorization": f"Bearer {make_asc_jwt(key_id, issuer_id, private_key)}", "Content-Type": "application/json"}

    # 2. Activate TestFlight Internal Testers Group
    st_bg, d_bg, _, _ = http_req("GET", f"{BASE_URL}/apps/{velcall_app_id}/betaGroups", headers)
    internal_gid = None
    if st_bg == 200:
        for g in d_bg.get("data", []):
            if g.get("attributes", {}).get("isInternalGroup"):
                internal_gid = g["id"]
                break
    if not internal_gid:
        st_cg, d_cg, _, _ = http_req(
            "POST",
            f"{BASE_URL}/betaGroups",
            headers,
            body={
                "data": {
                    "type": "betaGroups",
                    "attributes": {"name": "VelCall Internal Testers", "isInternalGroup": True, "hasAccessToAllBuilds": True},
                    "relationships": {"app": {"data": {"type": "apps", "id": velcall_app_id}}},
                }
            },
        )
        if st_cg in (200, 201):
            internal_gid = d_cg["data"]["id"]
    if internal_gid:
        st_ab, _, _, _ = http_req(
            "POST",
            f"{BASE_URL}/betaGroups/{internal_gid}/relationships/builds",
            headers,
            body={"data": [{"type": "builds", "id": valid_build_id}]},
        )
        print(f"[+] Attached Build {build_num} to TestFlight Internal Group: HTTP {st_ab}")

    # 3. Configure AppInfo (Categories, Subtitle, Privacy Policy URL) & Age Ratings
    st_ai, d_ai, _, _ = http_req("GET", f"{BASE_URL}/apps/{velcall_app_id}/appInfos", headers)
    app_info_id = None
    if st_ai == 200:
        for ai in d_ai.get("data", []):
            if ai.get("attributes", {}).get("appStoreState") != "READY_FOR_SALE":
                app_info_id = ai["id"]
                break
        if not app_info_id and d_ai.get("data"):
            app_info_id = d_ai["data"][0]["id"]

    if app_info_id:
        http_req(
            "PATCH",
            f"{BASE_URL}/appInfos/{app_info_id}",
            headers,
            body={
                "data": {
                    "type": "appInfos",
                    "id": app_info_id,
                    "relationships": {
                        "primaryCategory": {"data": {"type": "appCategories", "id": "SOCIAL_NETWORKING"}},
                        "secondaryCategory": {"data": {"type": "appCategories", "id": "UTILITIES"}},
                    },
                }
            },
        )
        st_il, d_il, _, _ = http_req("GET", f"{BASE_URL}/appInfos/{app_info_id}/appInfoLocalizations", headers)
        if st_il == 200:
            for loc in d_il.get("data", []):
                http_req(
                    "PATCH",
                    f"{BASE_URL}/appInfoLocalizations/{loc['id']}",
                    headers,
                    body={
                        "data": {
                            "type": "appInfoLocalizations",
                            "id": loc["id"],
                            "attributes": {
                                "subtitle": "Private Encrypted Messenger",
                                "privacyPolicyUrl": "https://velcall.com/privacy",
                            },
                        }
                    },
                )

    # 4. Find or create editable App Store Version 1.0.0
    st_vr, d_vr, _, _ = http_req("GET", f"{BASE_URL}/apps/{velcall_app_id}/appStoreVersions", headers)
    ver_id = None
    if st_vr == 200:
        for v in d_vr.get("data", []):
            if v.get("attributes", {}).get("appStoreState") not in ("READY_FOR_SALE", "REMOVED_FROM_SALE"):
                ver_id = v["id"]
                break
    if not ver_id:
        st_cv, d_cv, _, _ = http_req(
            "POST",
            f"{BASE_URL}/appStoreVersions",
            headers,
            body={
                "data": {
                    "type": "appStoreVersions",
                    "attributes": {"platform": "IOS", "versionString": "1.0.0", "copyright": "2026 VelCall", "releaseType": "AFTER_APPROVAL"},
                    "relationships": {"app": {"data": {"type": "apps", "id": velcall_app_id}}},
                }
            },
        )
        if st_cv in (200, 201):
            ver_id = d_cv["data"]["id"]
    else:
        http_req(
            "PATCH",
            f"{BASE_URL}/appStoreVersions/{ver_id}",
            headers,
            body={
                "data": {
                    "type": "appStoreVersions",
                    "id": ver_id,
                    "attributes": {"versionString": "1.0.0", "copyright": "2026 VelCall", "releaseType": "AFTER_APPROVAL"},
                }
            },
        )

    # Age Ratings
    if app_info_id:
        st_ar, d_ar, _, _ = http_req("GET", f"{BASE_URL}/appInfos/{app_info_id}/ageRatingDeclaration", headers)
        if st_ar != 200 or not d_ar.get("data"):
            st_ar, d_ar, _, _ = http_req("GET", f"{BASE_URL}/appStoreVersions/{ver_id}/ageRatingDeclaration", headers)
        if st_ar == 200 and d_ar.get("data"):
            ar_id = d_ar["data"]["id"]
            existing_ar = d_ar["data"].get("attributes", {})
            desired_ar = {
                "alcoholTobaccoOrDrugUseOrReferences": "NONE",
                "contests": "NONE",
                "gambling": False,
                "gamblingSimulated": "NONE",
                "horrorOrFearThemes": "NONE",
                "matureOrSuggestiveThemes": "NONE",
                "medicalOrTreatmentInformation": "NONE",
                "profanityOrCrudeHumor": "NONE",
                "sexualContentGraphicAndNudity": "NONE",
                "sexualContentOrNudity": "NONE",
                "violenceCartoonOrFantasy": "NONE",
                "violenceRealistic": "NONE",
                "violenceRealisticProlongedGraphicOrSadistic": "NONE",
                "unrestrictedWebAccess": False,
                "lootBox": False,
                "ageAssurance": False,
                "advertising": False,
                "healthOrWellnessTopics": False,
                "messagingAndChat": True,
                "parentalControls": False,
                "userGeneratedContent": True,
                "gunsOrOtherWeapons": "NONE",
            }
            patch_ar = {k: desired_ar[k] for k in existing_ar.keys() if k in desired_ar}
            http_req("PATCH", f"{BASE_URL}/ageRatingDeclarations/{ar_id}", headers, body={"data": {"type": "ageRatingDeclarations", "id": ar_id, "attributes": patch_ar}})

    # Free Price Schedule ($0.00)
    st_pp, d_pp, _, _ = http_req("GET", f"{BASE_URL}/apps/{velcall_app_id}/appPricePoints", headers, params={"filter[territory]": "USA", "limit": 200})
    free_pp = next((p["id"] for p in d_pp.get("data", []) if str(p.get("attributes", {}).get("customerPrice", "")) in ("0", "0.0", "0.00")), None) if st_pp == 200 else None
    if free_pp:
        http_req(
            "POST",
            f"{BASE_URL}/appPriceSchedules",
            headers,
            body={
                "data": {
                    "type": "appPriceSchedules",
                    "relationships": {
                        "app": {"data": {"type": "apps", "id": velcall_app_id}},
                        "baseTerritory": {"data": {"type": "territories", "id": "USA"}},
                        "manualPrices": {"data": [{"type": "appPrices", "id": "${price1}"}]},
                    },
                },
                "included": [{"type": "appPrices", "id": "${price1}", "attributes": {"startDate": None}, "relationships": {"appPricePoint": {"data": {"type": "appPricePoints", "id": free_pp}}}}],
            },
        )

    # Version Localizations + Screenshots + Review Details + Build Attachment
    if ver_id:
        http_req(
            "PATCH",
            f"{BASE_URL}/appStoreVersions/{ver_id}/relationships/build",
            headers,
            body={"data": {"type": "builds", "id": valid_build_id}},
        )
        desc = (
            "VelCall is a whisper-fast private encrypted messenger and studio-grade HD voice and video calling app.\n\n"
            "Crafted in Glacier Pearl and Noir Titanium themes, VelCall delivers instant 0ms cached inbox loading, "
            "native CryptoKit ECDH P-256 and AES-256-GCM end-to-end encryption with 60-digit safety numbers, "
            "and crystal-clear audio and video calls.\n\n"
            "KEY FEATURES:\n"
            "- End-to-End Encrypted Messaging: Native P-256 ECDH key agreement, HKDF-SHA256, and AES-256-GCM message protection.\n"
            "- Studio-Grade Voice & HD Video Calls: One-tap encrypted audio and video calls with instant incoming call alerts.\n"
            "- Private Contact Discovery: Match phone contacts privately with E.164 normalization.\n"
            "- Stealth & Presence Controls: Manage read receipts, online visibility, typing indicators, report/block moderation, and in-app account deletion."
        )
        st_vl, d_vl, _, _ = http_req("GET", f"{BASE_URL}/appStoreVersions/{ver_id}/appStoreVersionLocalizations", headers)
        if st_vl == 200:
            for vl in d_vl.get("data", []):
                vl_id = vl["id"]
                http_req(
                    "PATCH",
                    f"{BASE_URL}/appStoreVersionLocalizations/{vl_id}",
                    headers,
                    body={
                        "data": {
                            "type": "appStoreVersionLocalizations",
                            "id": vl_id,
                            "attributes": {
                                "description": desc,
                                "keywords": "messenger,encrypted,chat,voice,video,call,private,secure,contacts,hd",
                                "promotionalText": "Whisper-fast private ECDH P-256 encrypted messaging and studio-grade HD voice and video calls.",
                                "supportUrl": "https://velcall.com/support",
                                "marketingUrl": "https://velcall.com",
                            },
                        }
                    },
                )
                upload_screenshots(headers, vl_id, "ci/store_screenshots")

        rd_attrs = {
            "contactFirstName": "Sheraz",
            "contactLastName": "Aslam",
            "contactPhone": "+971542211770",
            "contactEmail": "drsherazaslam@gmail.com",
            "demoAccountRequired": True,
            "demoAccountName": "+971500000101",
            "demoAccountPassword": "123456",
            "notes": (
                "VelCall v1.0.0 — Private Encrypted Messenger & HD Voice/Video Calling\n\n"
                "DEMO REVIEW CREDENTIALS:\n"
                "- Country Code: +971\n"
                "- Phone Number: 500000101\n"
                "- 6-Digit Verification Code: 123456\n\n"
                "COMPLIANCE NOTES:\n"
                "1. Free utility & communication app with zero external payment links.\n"
                "2. UGC Moderation: Report Message, Report Conversation, and Block User are built into every chat thread.\n"
                "3. Account Deletion: Available directly inside Profile -> Delete Account."
            ),
        }
        st_rd, d_rd, _, _ = http_req("GET", f"{BASE_URL}/appStoreVersions/{ver_id}/appStoreReviewDetail", headers)
        if st_rd == 200 and d_rd.get("data"):
            http_req("PATCH", f"{BASE_URL}/appStoreReviewDetails/{d_rd['data']['id']}", headers, body={"data": {"type": "appStoreReviewDetails", "id": d_rd["data"]["id"], "attributes": rd_attrs}})
        else:
            http_req(
                "POST",
                f"{BASE_URL}/appStoreReviewDetails",
                headers,
                body={"data": {"type": "appStoreReviewDetails", "attributes": rd_attrs, "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": ver_id}}}}},
            )

        # Submit to App Review
        st_rs, d_rs, txt_rs, _ = http_req(
            "POST",
            f"{BASE_URL}/reviewSubmissions",
            headers,
            body={"data": {"type": "reviewSubmissions", "attributes": {"platform": "IOS"}, "relationships": {"app": {"data": {"type": "apps", "id": velcall_app_id}}}}},
        )
        sub_id = d_rs["data"]["id"] if st_rs in (200, 201) else None
        if not sub_id:
            _, d_rs2, _, _ = http_req("GET", f"{BASE_URL}/reviewSubmissions", headers, params={"filter[app]": velcall_app_id})
            for s in d_rs2.get("data", []):
                if s.get("attributes", {}).get("state") in ("READY_FOR_REVIEW", "UNRESOLVED_ISSUES"):
                    sub_id = s["id"]
                    break
        sub_status = ""
        sub_detail = ""
        if sub_id:
            http_req(
                "POST",
                f"{BASE_URL}/reviewSubmissionItems",
                headers,
                body={
                    "data": {
                        "type": "reviewSubmissionItems",
                        "relationships": {
                            "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub_id}},
                            "appStoreVersion": {"data": {"type": "appStoreVersions", "id": ver_id}},
                        },
                    }
                },
            )
            st_sub, _, txt_sub, _ = http_req(
                "PATCH",
                f"{BASE_URL}/reviewSubmissions/{sub_id}",
                headers,
                body={"data": {"type": "reviewSubmissions", "id": sub_id, "attributes": {"submitted": True}}},
            )
            sub_status = str(st_sub)
            sub_detail = txt_sub[:600]
            print(f"[+] Submit reviewSubmission ({st_sub}): {sub_detail}")

        _, d_vf, _, _ = http_req("GET", f"{BASE_URL}/appStoreVersions/{ver_id}", headers)
        final_state = d_vf.get("data", {}).get("attributes", {}).get("appStoreState", "")
        status_payload = {
            "status": "LIVE_SUBMITTED" if final_state in ("WAITING_FOR_REVIEW", "IN_REVIEW") else "TESTFLIGHT_LIVE_METADATA_READY",
            "asc_app_id": velcall_app_id,
            "build_id": valid_build_id,
            "build_number": build_num,
            "app_store_state": final_state,
            "submit_http": sub_status,
            "submit_detail": sub_detail,
        }
        with open("build/signing/live_status.json", "w", encoding="utf-8") as f:
            json.dump(status_payload, f, indent=2)
        print("=== VELCALL_LIVE_RESULT ===")
        print(json.dumps(status_payload, indent=2))


if __name__ == "__main__":
    main()
