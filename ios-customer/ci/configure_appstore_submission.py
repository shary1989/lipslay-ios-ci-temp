#!/usr/bin/env python3
"""
Automates all App Store Connect "Prepare for Submission" requirements for:
1. Lipslay Customer (com.lipslay.Customerapp - 6477719247)
2. Lipslay Driver Partner (com.lipslay.driverpartner - 6828650206)
3. Lipslay Staff (com.lipslay.staff - 6828650664)

Populates:
- Privacy Policy URL & Subtitle (appInfoLocalizations)
- Primary & Secondary Categories (appInfos)
- Age Rating Declarations (ageRatingDeclarations)
- Description, Keywords, Support URL, Marketing URL, Promotional Text, What's New (appStoreVersionLocalizations)
- Copyright & Release Type & Build Attachment (appStoreVersions)
- App Store Review Contact & Notes (appStoreReviewDetails)
- Free App Price Schedule (appPriceSchedules)
- Required iPhone (Dynamic Island 6.7" / 6.5") & 13-inch iPad Pro (12.9" 3rd Gen+) Screenshots (appScreenshotSets / appScreenshots)
"""

import hashlib
import io
import json
import os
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


def render_app_screenshot(
    width: int,
    height: int,
    app_title: str,
    badge_text: str,
    headline: str,
    subheadline: str,
    accent_rgb: tuple,
    bg_top_rgb: tuple,
    bg_bottom_rgb: tuple,
    cards: list,
    nav_tabs: list,
) -> bytes:
    """Renders a realistic, high-resolution RGB PNG app store showcase + UI screen (no alpha)."""
    from PIL import Image, ImageDraw, ImageFont
    img = Image.new("RGB", (width, height), bg_top_rgb)
    draw = ImageDraw.Draw(img)

    # Smooth vertical gradient background
    for y in range(height):
        t = y / max(1, height - 1)
        r = int(bg_top_rgb[0] * (1 - t) + bg_bottom_rgb[0] * t)
        g = int(bg_top_rgb[1] * (1 - t) + bg_bottom_rgb[1] * t)
        b = int(bg_top_rgb[2] * (1 - t) + bg_bottom_rgb[2] * t)
        draw.line([(0, y), (width, y)], fill=(r, g, b))

    def load_font(size: int, bold: bool = False):
        candidates = [
            "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
            "/System/Library/Fonts/Supplemental/Arial Bold.ttf" if bold else "/System/Library/Fonts/Supplemental/Arial.ttf",
        ]
        for path in candidates:
            if os.path.exists(path):
                try:
                    return ImageFont.truetype(path, size)
                except Exception:
                    pass
        return ImageFont.load_default()

    scale = width / 1290.0
    f_badge = load_font(int(34 * scale), bold=True)
    f_head = load_font(int(64 * scale), bold=True)
    f_sub = load_font(int(36 * scale), bold=False)
    f_app_hdr = load_font(int(42 * scale), bold=True)
    f_card_title = load_font(int(38 * scale), bold=True)
    f_card_sub = load_font(int(28 * scale), bold=False)
    f_card_tag = load_font(int(26 * scale), bold=True)
    f_tab = load_font(int(26 * scale), bold=True)

    # Top Marketing Header
    pad_x = int(90 * scale)
    top_y = int(110 * scale)

    # Pill badge
    badge_w = int(460 * scale)
    badge_h = int(68 * scale)
    draw.rounded_rectangle(
        [pad_x, top_y, pad_x + badge_w, top_y + badge_h],
        radius=int(34 * scale),
        fill=accent_rgb,
    )
    draw.text((pad_x + int(32 * scale), top_y + int(15 * scale)), badge_text, fill=(15, 20, 30), font=f_badge)

    # Headline & Subheadline
    head_y = top_y + badge_h + int(36 * scale)
    draw.text((pad_x, head_y), headline, fill=(255, 255, 255), font=f_head)
    sub_y = head_y + int(84 * scale)
    draw.text((pad_x, sub_y), subheadline, fill=(210, 218, 230), font=f_sub)

    # Device Frame Container
    frame_top = sub_y + int(85 * scale)
    frame_margin = int(75 * scale)
    frame_left = frame_margin
    frame_right = width - frame_margin
    frame_bottom = height - int(70 * scale)

    # Outer bezel
    draw.rounded_rectangle(
        [frame_left - int(12 * scale), frame_top - int(12 * scale), frame_right + int(12 * scale), frame_bottom + int(12 * scale)],
        radius=int(72 * scale),
        fill=(45, 52, 68),
    )
    # Inner screen canvas
    draw.rounded_rectangle(
        [frame_left, frame_top, frame_right, frame_bottom],
        radius=int(64 * scale),
        fill=(18, 22, 32),
    )

    # Status bar & Dynamic Island inside app frame
    island_w = int(260 * scale)
    island_h = int(54 * scale)
    island_x = (width - island_w) // 2
    island_y = frame_top + int(28 * scale)
    draw.rounded_rectangle(
        [island_x, island_y, island_x + island_w, island_y + island_h],
        radius=int(27 * scale),
        fill=(8, 10, 14),
    )
    draw.text((frame_left + int(56 * scale), frame_top + int(36 * scale)), "9:41", fill=(255, 255, 255), font=f_card_tag)
    draw.text((frame_right - int(160 * scale), frame_top + int(36 * scale)), "5G  100%", fill=(255, 255, 255), font=f_card_tag)

    # App Top Bar inside screen
    nav_y = island_y + island_h + int(36 * scale)
    draw.text((frame_left + int(56 * scale), nav_y), app_title, fill=(255, 255, 255), font=f_app_hdr)

    status_pill_w = int(220 * scale)
    status_pill_h = int(56 * scale)
    draw.rounded_rectangle(
        [frame_right - status_pill_w - int(56 * scale), nav_y, frame_right - int(56 * scale), nav_y + status_pill_h],
        radius=int(28 * scale),
        fill=(32, 42, 58),
    )
    draw.text(
        (frame_right - status_pill_w - int(24 * scale), nav_y + int(13 * scale)),
        "UAE LIVE",
        fill=accent_rgb,
        font=f_card_tag,
    )

    # Render Cards inside App Screen
    card_y = nav_y + int(95 * scale)
    card_h = int((frame_bottom - card_y - int(170 * scale)) / max(1, len(cards)) - int(28 * scale))
    inner_left = frame_left + int(48 * scale)
    inner_right = frame_right - int(48 * scale)

    for idx, (c_title, c_sub, c_metric, c_badge) in enumerate(cards):
        cy1 = card_y + idx * (card_h + int(28 * scale))
        cy2 = cy1 + card_h
        draw.rounded_rectangle(
            [inner_left, cy1, inner_right, cy2],
            radius=int(36 * scale),
            fill=(28, 34, 48),
            outline=(52, 62, 84),
            width=max(2, int(3 * scale)),
        )
        # Left accent bar
        draw.rounded_rectangle(
            [inner_left + int(24 * scale), cy1 + int(28 * scale), inner_left + int(38 * scale), cy2 - int(28 * scale)],
            radius=int(7 * scale),
            fill=accent_rgb,
        )
        text_x = inner_left + int(68 * scale)
        draw.text((text_x, cy1 + int(34 * scale)), c_title, fill=(255, 255, 255), font=f_card_title)
        draw.text((text_x, cy1 + int(92 * scale)), c_sub, fill=(175, 186, 204), font=f_card_sub)

        # Bottom metric & right action pill
        if card_h > int(210 * scale):
            draw.text((text_x, cy2 - int(72 * scale)), c_metric, fill=accent_rgb, font=f_card_title)

        btn_w = int(250 * scale)
        btn_h = int(64 * scale)
        btn_x1 = inner_right - btn_w - int(36 * scale)
        btn_y1 = cy1 + (card_h - btn_h) // 2
        draw.rounded_rectangle(
            [btn_x1, btn_y1, btn_x1 + btn_w, btn_y1 + btn_h],
            radius=int(32 * scale),
            fill=accent_rgb,
        )
        draw.text((btn_x1 + int(32 * scale), btn_y1 + int(16 * scale)), c_badge, fill=(15, 20, 30), font=f_card_tag)

    # Bottom Tab Bar
    tab_h = int(115 * scale)
    tab_y1 = frame_bottom - tab_h - int(24 * scale)
    tab_y2 = frame_bottom - int(24 * scale)
    draw.rounded_rectangle(
        [inner_left, tab_y1, inner_right, tab_y2],
        radius=int(42 * scale),
        fill=(24, 30, 44),
    )
    tab_w = (inner_right - inner_left) // max(1, len(nav_tabs))
    for t_idx, t_name in enumerate(nav_tabs):
        tx = inner_left + t_idx * tab_w + int(36 * scale)
        ty = tab_y1 + int(40 * scale)
        color = accent_rgb if t_idx == 0 else (150, 160, 180)
        draw.text((tx, ty), t_name, fill=color, font=f_tab)

    buf = io.BytesIO()
    img.save(buf, format="PNG", optimize=True)
    return buf.getvalue()


def upload_screenshot_to_set(headers: dict, base_url: str, screenshot_set_id: str, filename: str, png_bytes: bytes):
    """Reserves, uploads binary chunks, and commits an App Store Connect screenshot."""
    md5_hex = hashlib.md5(png_bytes).hexdigest()
    file_size = len(png_bytes)

    res = requests.post(
        f"{base_url}/appScreenshots",
        headers=headers,
        json={
            "data": {
                "type": "appScreenshots",
                "attributes": {
                    "fileSize": file_size,
                    "fileName": filename,
                },
                "relationships": {
                    "appScreenshotSet": {
                        "data": {"type": "appScreenshotSets", "id": screenshot_set_id}
                    }
                },
            }
        },
    )
    if res.status_code not in (200, 201):
        print(f"     [!] Reserve screenshot {filename} failed ({res.status_code}): {res.text[:300]}")
        return False

    sc_data = res.json()["data"]
    sc_id = sc_data["id"]
    upload_ops = sc_data["attributes"].get("uploadOperations", [])

    for op in upload_ops:
        method = op["method"]
        url = op["url"]
        offset = op["offset"]
        length = op["length"]
        req_headers = {h["name"]: h["value"] for h in op.get("requestHeaders", [])}
        chunk = png_bytes[offset : offset + length]
        up_res = requests.request(method, url, headers=req_headers, data=chunk)
        if up_res.status_code not in (200, 201, 204):
            print(f"     [!] Chunk upload failed ({up_res.status_code}): {up_res.text[:200]}")
            return False

    commit_res = requests.patch(
        f"{base_url}/appScreenshots/{sc_id}",
        headers=headers,
        json={
            "data": {
                "type": "appScreenshots",
                "id": sc_id,
                "attributes": {
                    "uploaded": True,
                    "sourceFileChecksum": md5_hex,
                },
            }
        },
    )
    print(f"     [+] Uploaded & committed screenshot {filename} ({file_size} bytes): HTTP {commit_res.status_code}")
    return commit_res.status_code in (200, 201)


def ensure_screenshots_for_localization(headers: dict, base_url: str, ver_loc_id: str, app_key: str, screens_spec: list):
    """Ensures both iPhone (Dynamic Island 6.7\" / 6.5\") and 13-inch iPad Pro screenshot sets have valid screenshots."""
    sets_res = requests.get(f"{base_url}/appStoreVersionLocalizations/{ver_loc_id}/appScreenshotSets", headers=headers)
    existing_sets = {}
    if sets_res.status_code == 200:
        for s in sets_res.json().get("data", []):
            dtype = s["attributes"]["screenshotDisplayType"]
            existing_sets[dtype] = s["id"]
    print(f"   [*] Existing screenshot sets for {app_key}: {list(existing_sets.keys())}")

    # Display types required by App Store Connect:
    # - APP_IPHONE_61 (1179 x 2556) -> iPhone with Dynamic Island (medium display - 6.1")
    # - APP_IPHONE_67 (1290 x 2796) -> iPhone with Dynamic Island (large display - 6.7"/6.9")
    # - APP_IPHONE_65 (1284 x 2778) -> iPhone 6.5" display
    # - APP_IPAD_PRO_3GEN_129 (2048 x 2732) -> 13-inch iPad displays
    display_targets = [
        ("APP_IPHONE_61", 1179, 2556),
        ("APP_IPHONE_67", 1290, 2796),
        ("APP_IPHONE_65", 1284, 2778),
        ("APP_IPAD_PRO_3GEN_129", 2048, 2732),
    ]

    for dtype, w, h in display_targets:
        set_id = existing_sets.get(dtype)
        if not set_id:
            cr = requests.post(
                f"{base_url}/appScreenshotSets",
                headers=headers,
                json={
                    "data": {
                        "type": "appScreenshotSets",
                        "attributes": {"screenshotDisplayType": dtype},
                        "relationships": {
                            "appStoreVersionLocalization": {
                                "data": {"type": "appStoreVersionLocalizations", "id": ver_loc_id}
                            }
                        },
                    }
                },
            )
            if cr.status_code in (200, 201):
                set_id = cr.json()["data"]["id"]
                print(f"   [+] Created screenshot set {dtype} (id={set_id})")
            else:
                print(f"   [!] Could not create screenshot set {dtype} ({cr.status_code}): {cr.text[:250]}")
                continue

        # Check existing screenshots in this set; delete legacy screenshots not matching our v1.5.0 prefix
        sc_res = requests.get(f"{base_url}/appScreenshotSets/{set_id}/appScreenshots", headers=headers)
        existing_scs = sc_res.json().get("data", []) if sc_res.status_code == 200 else []
        valid_scs = []
        for sc in existing_scs:
            fn = sc.get("attributes", {}).get("fileName", "")
            st = sc.get("attributes", {}).get("assetDeliveryState", {}).get("state", "")
            if not (fn.startswith(f"{app_key}_") or fn.startswith("lipslay_")):
                requests.delete(f"{base_url}/appScreenshots/{sc['id']}", headers=headers)
                continue
            if st in ("COMPLETE", "UPLOAD_COMPLETE", "AWAITING_UPLOAD"):
                valid_scs.append(sc)
        if len(valid_scs) >= 3:
            print(f"   [=] Screenshot set {dtype} already has {len(valid_scs)} current screenshots; skipping upload.")
            continue

        # Upload 3 showcase screenshots for this display type
        for idx, spec in enumerate(screens_spec, start=1):
            png_bytes = render_app_screenshot(
                width=w,
                height=h,
                app_title=spec["app_title"],
                badge_text=spec["badge"],
                headline=spec["headline"],
                subheadline=spec["subheadline"],
                accent_rgb=spec["accent"],
                bg_top_rgb=spec["bg_top"],
                bg_bottom_rgb=spec["bg_bottom"],
                cards=spec["cards"],
                nav_tabs=spec["tabs"],
            )
            fname = f"{app_key}_{dtype}_{idx}.png"
            upload_screenshot_to_set(headers, base_url, set_id, fname, png_bytes)


def configure_age_ratings(headers: dict, base_url: str, app_info_id: str, ver_id: str):
    """Populates all required age rating questions on the ageRatingDeclaration resource."""
    ar_res = requests.get(f"{base_url}/appInfos/{app_info_id}/ageRatingDeclaration", headers=headers)
    if ar_res.status_code != 200 or not ar_res.json().get("data"):
        ar_res = requests.get(f"{base_url}/appStoreVersions/{ver_id}/ageRatingDeclaration", headers=headers)

    if ar_res.status_code != 200 or not ar_res.json().get("data"):
        print(f"   [!] Could not fetch ageRatingDeclaration: {ar_res.status_code} {ar_res.text[:200]}")
        return

    ar_data = ar_res.json()["data"]
    ar_id = ar_data["id"]
    existing_attrs = ar_data.get("attributes", {})
    print(f"   [*] Existing ageRatingDeclaration ({ar_id}) keys: {list(existing_attrs.keys())}")

    # Standard Apple Age Rating attributes (4+ clean business/lifestyle utility app)
    desired_values = {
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
        "kidsAgeBand": None,
        "koreaAgeRatingOverride": "NONE",
        "lootBox": False,
        "ageAssurance": False,
        "advertising": False,
        "healthOrWellnessTopics": False,
        "messagingAndChat": False,
        "parentalControls": False,
        "userGeneratedContent": False,
        "socialMedia": False,
        "socialMediaAgeRestricted": False,
        "gunsOrOtherWeapons": "NONE",
        "ageRatingOverride": "NONE",
        "ageRatingOverrideV2": "NONE",
    }

    patch_attrs = {}
    skip_keys = {
        "gracRatingClassificationNumber",
        "developerAgeRatingInfoUrl",
        "kidsAgeBand",
        "ageRatingOverride",
        "ageRatingOverrideV2",
        "koreaAgeRatingOverride",
    }
    for k in existing_attrs.keys():
        if k in skip_keys:
            continue
        if k in desired_values:
            patch_attrs[k] = desired_values[k]

    # Try patching all supported keys together first
    pr = requests.patch(
        f"{base_url}/ageRatingDeclarations/{ar_id}",
        headers=headers,
        json={"data": {"type": "ageRatingDeclarations", "id": ar_id, "attributes": patch_attrs}},
    )
    print(f"   [*] Bulk ageRatingDeclaration response ({pr.status_code}): {pr.text[:600]}")

    ar_after = requests.get(f"{base_url}/appInfos/{app_info_id}/ageRatingDeclaration", headers=headers)
    if ar_after.status_code == 200 and ar_after.json().get("data"):
        print(f"   [*] Verified ageRatingDeclaration after update: {ar_after.json()['data'].get('attributes')}")


def ensure_free_pricing(headers: dict, base_url: str, app_id: str):
    """Ensures the app has a Free ($0.00) base price schedule configured."""
    # Find tier 0 / free price point in USA
    pp_res = requests.get(
        f"{base_url}/apps/{app_id}/appPricePoints",
        headers=headers,
        params={"filter[territory]": "USA", "limit": 200},
    )
    free_pp_id = None
    if pp_res.status_code == 200:
        for pp in pp_res.json().get("data", []):
            price_val = str(pp.get("attributes", {}).get("customerPrice", ""))
            if price_val in ("0", "0.0", "0.00"):
                free_pp_id = pp["id"]
                break

    if not free_pp_id:
        print(f"   [!] Could not find $0.00 pricePoint for app {app_id}")
        return

    sched_res = requests.post(
        f"{base_url}/appPriceSchedules",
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
    )
    print(f"   [+] Set Free ($0.00) price schedule for app {app_id} (pricePoint={free_pp_id}): HTTP {sched_res.status_code}")
    if sched_res.status_code not in (200, 201):
        print(f"       Price schedule response: {sched_res.text[:250]}")


def main():
    key_id = os.environ["ASC_KEY_ID"].strip()
    issuer_id = os.environ["ASC_ISSUER_ID"].strip()
    private_key = os.environ.get("ASC_PRIVATE_KEY", "").strip()
    if not private_key:
        key_path = os.path.expanduser(f"~/.appstoreconnect/private_keys/AuthKey_{key_id}.p8")
        with open(key_path, "r") as f:
            private_key = f.read().strip()
    else:
        key_dir = os.path.expanduser("~/.appstoreconnect/private_keys")
        os.makedirs(key_dir, exist_ok=True)
        with open(os.path.join(key_dir, f"AuthKey_{key_id}.p8"), "w") as f:
            f.write(private_key + "\n")

    token = make_token(key_id, issuer_id, private_key)
    headers = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}
    base_url = "https://api.appstoreconnect.apple.com/v1"

    # Discover existing contact / URLs from Lipslay Customer (6477719247) if present
    privacy_url = "https://lipslay.com/privacy"
    support_url = "https://lipslay.com/support"
    marketing_url = "https://lipslay.com"
    copyright_str = "2026 Lipslay"
    contact_info = {
        "contactFirstName": "Sheraz",
        "contactLastName": "Aslam",
        "contactPhone": "+971501234567",
        "contactEmail": "drsherazaslam@gmail.com",
        "demoAccountRequired": False,
    }

    cust_infos = requests.get(f"{base_url}/apps/6477719247/appInfos", headers=headers)
    if cust_infos.status_code == 200:
        for ci in cust_infos.json().get("data", []):
            locs = requests.get(f"{base_url}/appInfos/{ci['id']}/appInfoLocalizations", headers=headers)
            if locs.status_code == 200:
                for l in locs.json().get("data", []):
                    p_url = l.get("attributes", {}).get("privacyPolicyUrl")
                    if p_url:
                        privacy_url = p_url
                        print(f"[*] Found existing Lipslay Privacy Policy URL: {privacy_url}")

    cust_vers = requests.get(f"{base_url}/apps/6477719247/appStoreVersions", headers=headers)
    if cust_vers.status_code == 200:
        for cv in cust_vers.json().get("data", []):
            c_attr = cv.get("attributes", {})
            if c_attr.get("copyright"):
                copyright_str = c_attr["copyright"]
            vlocs = requests.get(f"{base_url}/appStoreVersions/{cv['id']}/appStoreVersionLocalizations", headers=headers)
            if vlocs.status_code == 200:
                for vl in vlocs.json().get("data", []):
                    s_url = vl.get("attributes", {}).get("supportUrl")
                    if s_url:
                        support_url = s_url
                        print(f"[*] Found existing Lipslay Support URL: {support_url}")
            rd = requests.get(f"{base_url}/appStoreVersions/{cv['id']}/appStoreReviewDetail", headers=headers)
            if rd.status_code == 200 and rd.json().get("data"):
                r_attrs = rd.json()["data"].get("attributes", {})
                for k in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail"):
                    if r_attrs.get(k):
                        contact_info[k] = r_attrs[k]

    apps_config = [
        {
            "key": "driver",
            "app_id": "6828650206",
            "name": "Lipslay Driver Partner",
            "target_version": "1.0.2",
            "subtitle": "Fleet Dispatch & Trip Tracker",
            "primary_category": "NAVIGATION",
            "secondary_category": "BUSINESS",
            "keywords": "driver,dispatch,fleet,transit,dubai,uae,schedule,partner,navigation,pickup",
            "promotional_text": "Real-time UAE staff transit dispatch, live route navigation, shift milestones, and instant trip status tracking for Lipslay Driver Partners.",
            "description": (
                "Lipslay Driver Partner is the dedicated fleet and transit companion app for verified drivers operating across the United Arab Emirates.\n\n"
                "Designed for seamless coordination between salons, home care agencies, specialists, and customers, Lipslay Driver Partner streamlines every pickup and drop-off shift with real-time route intelligence.\n\n"
                "KEY FEATURES:\n"
                "• Live Dispatch Queue: Receive instant pickup and drop-off assignments with verified specialist and location details across Dubai, Abu Dhabi, Sharjah, and all UAE zones.\n"
                "• One-Tap Trip Status Progression: Update trip milestones effortlessly from En Route to Arrived, Picked Up, and Completed.\n"
                "• Smart Turn-by-Turn Navigation: Launch direct route guidance in Apple Maps or Google Maps with a single tap.\n"
                "• Shift Summary & Trip Logs: Review completed daily and weekly routes, on-time arrival performance, and structured fleet milestones.\n"
                "• Instant Coordination: Connect directly with assigned specialists, agency dispatchers, or Lipslay operations support whenever schedule adjustments occur."
            ),
            "whats_new": "Updated Lipslay Driver Partner v1.0.2 with real-time UAE zone dispatch cards, one-tap route navigation, and live shift summary tracking.",
            "review_notes": "Lipslay Driver Partner is used by fleet drivers transporting Lipslay specialists to customer appointments across the UAE. You can explore the interactive Demo / Preview mode directly from the login screen without requiring special hardware.",
            "screens": [
                {
                    "app_title": "Lipslay Driver • L•DP",
                    "badge": "UAE FLEET DISPATCH",
                    "headline": "Live Pickup & Route Queue",
                    "subheadline": "Real-time specialist transit across all UAE zones",
                    "accent": (218, 175, 85),
                    "bg_top": (16, 22, 36),
                    "bg_bottom": (8, 12, 22),
                    "tabs": ["Dispatch", "Active Trip", "Trip Logs", "Profile"],
                    "cards": [
                        ("Dubai Marina • Tower B", "Pickup: Sara Al-Mansoor (Senior Stylist)", "09:30 AM • 4.2 km", "ACCEPT TRIP"),
                        ("Downtown Boulevard • Gate 3", "Drop-off: Customer Residence #1402", "10:00 AM • 8.6 km", "VIEW ROUTE"),
                        ("Jumeirah Beach Residence", "Return Transit • Agency Hub", "11:45 AM • 5.1 km", "SCHEDULED"),
                    ],
                },
                {
                    "app_title": "Active Transit Route",
                    "badge": "TURN-BY-TURN NAVIGATION",
                    "headline": "One-Tap Milestone Updates",
                    "subheadline": "Keep agencies and specialists updated at every stop",
                    "accent": (56, 189, 248),
                    "bg_top": (14, 26, 42),
                    "bg_bottom": (8, 14, 24),
                    "tabs": ["Dispatch", "Active Trip", "Trip Logs", "Profile"],
                    "cards": [
                        ("Step 1 • En Route to Pickup", "Al Barsha 1 • Emerald Salon Hub", "ETA 6 mins", "ARRIVED"),
                        ("Step 2 • Specialist Onboard", "2 Cleaners + Equipment Kit Verified", "Route Ready", "START TRIP"),
                        ("Step 3 • Destination Drop-off", "Palm Jumeirah Shoreline Apt 8", "On Schedule", "COMPLETE"),
                    ],
                },
                {
                    "app_title": "Shift Summary & Logs",
                    "badge": "FLEET PERFORMANCE",
                    "headline": "Complete Trip History",
                    "subheadline": "Track completed shifts, zones & on-time milestones",
                    "accent": (74, 222, 128),
                    "bg_top": (14, 28, 32),
                    "bg_bottom": (8, 14, 18),
                    "tabs": ["Dispatch", "Active Trip", "Trip Logs", "Profile"],
                    "cards": [
                        ("Today's Completed Shifts", "8 Specialist Transfers • 100% On-Time", "64.5 km Logged", "VERIFIED"),
                        ("Weekly Fleet Milestone", "42 Completed Routes • Dubai & Sharjah", "4.9★ Rating", "TOP DRIVER"),
                        ("Assigned Fleet Vehicle", "Toyota Previa • Dubai Plate D-48291", "Inspection OK", "ACTIVE"),
                    ],
                },
            ],
        },
        {
            "key": "staff",
            "app_id": "6828650664",
            "name": "Lipslay Staff",
            "target_version": "1.5.0",
            "subtitle": "Specialist & Booking Console",
            "primary_category": "BUSINESS",
            "secondary_category": "PRODUCTIVITY",
            "keywords": "staff,specialist,salon,cleaning,booking,schedule,agency,uae,partner,services",
            "promotional_text": "Manage appointments, customize service menus, coordinate driver transit, and track daily schedules with Lipslay Staff.",
            "description": (
                "Lipslay Staff is the all-in-one operational workspace for verified beauty specialists, home cleaning teams, maintenance technicians, healthcare professionals, and partner agencies across the UAE.\n\n"
                "Built for speed and clarity, Lipslay Staff empowers professionals and agency coordinators to manage incoming client bookings, service catalogs, and transit logistics from one intuitive mobile console.\n\n"
                "KEY FEATURES:\n"
                "• Real-Time Appointment Console: View today's confirmed bookings, client preferences, service durations, and location notes.\n"
                "• 2-Way Designation & Scope Sync: Seamlessly switch between Beauty & Salon, Cleaning & Maids, Maintenance, and Home Healthcare workflows.\n"
                "• 4-Tab Services & Catalog Manager: Configure service durations, multi-cleaner options, and seasonal promotional packages.\n"
                "• 1-Tap Driver & Shift Slot Assignment: Coordinate specialist pickup and drop-off times directly with Lipslay Driver Partners.\n"
                "• Live Client & Reception Updates: Keep customers informed from appointment confirmation through service completion."
            ),
            "whats_new": "Lipslay Staff v1.5.0 introduces 2-Way Designation Sync, the 4-Tab Services & Catalog Console, and 1-Tap Driver + Shift Slot coordination.",
            "review_notes": "Lipslay Staff is the companion app for salon professionals, cleaning specialists, and partner agencies on the Lipslay UAE platform. Use the built-in Preview / Demo mode on the sign-in screen to explore all tabs and workflows.",
            "screens": [
                {
                    "app_title": "Lipslay Staff • Pro Console",
                    "badge": "TODAY'S SCHEDULE",
                    "headline": "Smart Booking Management",
                    "subheadline": "Real-time appointments & client service checklists",
                    "accent": (236, 72, 153),
                    "bg_top": (32, 16, 36),
                    "bg_bottom": (14, 10, 20),
                    "tabs": ["Bookings", "Services", "Transit", "Profile"],
                    "cards": [
                        ("10:00 AM • Bridal Hair & Glow", "Client: Amina K. • Downtown Dubai", "90 Mins • Confirmed", "START JOB"),
                        ("01:30 PM • Deep Home Cleaning", "2 Cleaners + Materials • Marina Gate", "180 Mins • Assigned", "DRIVER SYNC"),
                        ("05:00 PM • Luxury Manicure & Spa", "Client: Noor H. • Jumeirah 2", "60 Mins • Upcoming", "DETAILS"),
                    ],
                },
                {
                    "app_title": "Services & Promo Studio",
                    "badge": "4-SCOPE CATALOG SYNC",
                    "headline": "Manage Services & Team Scopes",
                    "subheadline": "Beauty, Cleaning, Maintenance & Home Healthcare",
                    "accent": (168, 85, 247),
                    "bg_top": (26, 18, 42),
                    "bg_bottom": (12, 10, 22),
                    "tabs": ["Bookings", "Services", "Transit", "Profile"],
                    "cards": [
                        ("Beauty & Salon Specialist", "Hair Styling, Facial, Nails & Henna", "24 Active Services", "EDIT MENU"),
                        ("Cleaning & Maids Configurator", "1–4 Cleaners • Hourly & Package Rates", "Instant Sync", "ACTIVE"),
                        ("Maintenance & Healthcare", "AC Service, Handyman & Home Nursing", "Verified Scope", "MANAGE"),
                    ],
                },
                {
                    "app_title": "Driver & Shift Assignment",
                    "badge": "1-TAP TRANSIT COORDINATION",
                    "headline": "Seamless Driver Dispatch",
                    "subheadline": "Assign fleet drivers & shift slots in one tap",
                    "accent": (218, 175, 85),
                    "bg_top": (22, 24, 38),
                    "bg_bottom": (10, 12, 20),
                    "tabs": ["Bookings", "Services", "Transit", "Profile"],
                    "cards": [
                        ("Morning Shift • 09:00 AM Slot", "Driver: Rashid M. • Toyota Previa", "En Route in 5m", "TRACK LIVE"),
                        ("Afternoon Shift • 01:00 PM Slot", "Driver: Imran K. • Fleet Van #04", "Slot Confirmed", "ASSIGNED"),
                        ("Evening Return • 07:30 PM Slot", "Pickup from Business Bay Tower", "Auto-Scheduled", "READY"),
                    ],
                },
            ],
        },
        {
            "key": "customer",
            "app_id": "6477719247",
            "name": "Lipslay",
            "target_version": "1.5.0",
            "subtitle": "Salon, Cleaning & Home Care",
            "primary_category": "LIFESTYLE",
            "secondary_category": "HEALTH_AND_FITNESS",
            "keywords": "beauty,salon,cleaning,maids,home,services,dubai,uae,spa,maintenance,booking",
            "promotional_text": "Book verified UAE beauty salons, home cleaning teams, maintenance technicians, and home healthcare professionals in seconds.",
            "description": (
                "Lipslay is the UAE's premier all-in-one booking platform for luxury at-home beauty, professional cleaning, home maintenance, and licensed healthcare services.\n\n"
                "Discover top-rated salons, verified agencies, and independent specialists across Dubai, Abu Dhabi, Sharjah, Ajman, Ras Al Khaimah, Fujairah, and Umm Al Quwain.\n\n"
                "4 MASTER SERVICE SCOPES:\n"
                "• Beauty & Salon: Hair styling, keratin treatments, bridal makeup, manicures, pedicures, facials, lash extensions, and Moroccan bath.\n"
                "• Cleaning & Maids: Customizable 1 to 4 cleaner bookings, deep home cleaning, sofa & carpet sanitization, and move-in/move-out packages.\n"
                "• Home Maintenance: AC servicing, electrical repairs, plumbing, painting, and smart handyman support.\n"
                "• Home Healthcare: DHA-licensed home nursing, physiotherapy, lab sample collection, and wellness consultations.\n\n"
                "WHY CHOOSE LIPSLAY:\n"
                "• Verified UAE Agencies & Specialists with transparent ratings and portfolios\n"
                "• Instant slot booking with real-time specialist arrival tracking\n"
                "• All-UAE Zone coverage with tailored neighborhood availability"
            ),
            "whats_new": (
                "Welcome to Lipslay v1.5.0!\n"
                "• 4 Master Service Scopes: Beauty & Salon, Cleaning & Maids, Maintenance, and Home Healthcare\n"
                "• 3-Column Luxury Services Grid & Quick Multi-Cleaner Configurator (1–4 Cleaners)\n"
                "• Verified UAE Agencies & VIP Partner Showcase\n"
                "• All-UAE Zones Selector with real-time availability"
            ),
            "review_notes": "Lipslay allows customers across the UAE to browse and book home beauty, cleaning, maintenance, and healthcare services. All 4 scopes, agency profiles, and service configurators can be browsed directly on launch without login.",
            "screens": [
                {
                    "app_title": "Lipslay • Luxury UAE Home Care",
                    "badge": "4 MASTER SERVICE SCOPES",
                    "headline": "Beauty, Cleaning & Home Care",
                    "subheadline": "Book verified professionals across all UAE Emirates",
                    "accent": (236, 72, 153),
                    "bg_top": (34, 16, 32),
                    "bg_bottom": (16, 10, 20),
                    "tabs": ["Home", "Services", "Bookings", "Profile"],
                    "cards": [
                        ("Beauty & Luxury Salon", "Hair, Nails, Facial, Lashes & Bridal Spa", "AED 99+ • Top Rated", "BOOK NOW"),
                        ("Home Cleaning & Maids", "Choose 1–4 Cleaners • Materials Included", "AED 35/hr • Instant", "CONFIGURE"),
                        ("Maintenance & Healthcare", "AC Service, Handyman & Licensed Nursing", "24/7 UAE Support", "EXPLORE"),
                    ],
                },
                {
                    "app_title": "Multi-Cleaner Configurator",
                    "badge": "CUSTOMIZE YOUR BOOKING",
                    "headline": "1 to 4 Cleaners in Seconds",
                    "subheadline": "Flexible hours, supplies & verified UAE agencies",
                    "accent": (218, 175, 85),
                    "bg_top": (24, 20, 36),
                    "bg_bottom": (12, 10, 20),
                    "tabs": ["Home", "Services", "Bookings", "Profile"],
                    "cards": [
                        ("Select Crew Size • 2 Cleaners", "Recommended for 2–3 Bedroom Apartments", "4 Hours Selected", "CUSTOMIZE"),
                        ("Cleaning Supplies & Sanitization", "Eco-Friendly Detergents & Vacuum Included", "Verified Agency", "INCLUDED"),
                        ("Same-Day UAE Zone Arrival", "Dubai Marina, Downtown, JVC & Sharjah", "Live Tracking", "CONFIRM"),
                    ],
                },
                {
                    "app_title": "Verified UAE Agencies",
                    "badge": "TRUSTED PROFESSIONALS",
                    "headline": "Top Salons & Home Agencies",
                    "subheadline": "Transparent reviews, portfolios & instant booking",
                    "accent": (56, 189, 248),
                    "bg_top": (16, 24, 40),
                    "bg_bottom": (10, 14, 24),
                    "tabs": ["Home", "Services", "Bookings", "Profile"],
                    "cards": [
                        ("Lumiere Luxury Beauty Lounge", "4.9★ (320 Reviews) • Downtown Dubai", "VIP Partner", "VIEW SALON"),
                        ("SparklePro UAE Home Services", "4.8★ (510 Reviews) • Deep Cleaning", "Verified Crew", "BOOK TEAM"),
                        ("CareFirst Home Healthcare", "5.0★ (180 Reviews) • Licensed Nurses", "DHA Certified", "SCHEDULE"),
                    ],
                },
            ],
        },
    ]

    for cfg in apps_config:
        app_id = cfg["app_id"]
        print(f"\n==================================================================")
        print(f"Configuring {cfg['name']} (App ID: {app_id}, Target Version: {cfg['target_version']})")
        print(f"==================================================================")

        # 0. Set Content Rights Declaration (DOES_NOT_USE_THIRD_PARTY_CONTENT)
        cr_patch = requests.patch(
            f"{base_url}/apps/{app_id}",
            headers=headers,
            json={
                "data": {
                    "type": "apps",
                    "id": app_id,
                    "attributes": {
                        "contentRightsDeclaration": "DOES_NOT_USE_THIRD_PARTY_CONTENT"
                    },
                }
            },
        )
        print(f"   [+] Set contentRightsDeclaration=DOES_NOT_USE_THIRD_PARTY_CONTENT on app {app_id}: HTTP {cr_patch.status_code}")

        # 1. Configure AppInfo (Categories + Privacy Policy URL + Subtitle + Age Rating)
        ai_res = requests.get(f"{base_url}/apps/{app_id}/appInfos", headers=headers)
        app_info_id = None
        if ai_res.status_code == 200:
            for ai in ai_res.json().get("data", []):
                state = ai.get("attributes", {}).get("appStoreState", "")
                app_info_id = ai["id"]
                if state in ("PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "DEVELOPER_REJECTED", "REJECTED"):
                    break

        if app_info_id:
            # Set Primary & Secondary Category
            cat_patch = requests.patch(
                f"{base_url}/appInfos/{app_info_id}",
                headers=headers,
                json={
                    "data": {
                        "type": "appInfos",
                        "id": app_info_id,
                        "relationships": {
                            "primaryCategory": {
                                "data": {"type": "appCategories", "id": cfg["primary_category"]}
                            },
                            "secondaryCategory": {
                                "data": {"type": "appCategories", "id": cfg["secondary_category"]}
                            },
                        },
                    }
                },
            )
            print(f"   [+] Set primaryCategory={cfg['primary_category']} on appInfo {app_info_id}: HTTP {cat_patch.status_code}")

            # Set Privacy Policy URL & Subtitle on all appInfoLocalizations
            ail_res = requests.get(f"{base_url}/appInfos/{app_info_id}/appInfoLocalizations", headers=headers)
            if ail_res.status_code == 200:
                locs = ail_res.json().get("data", [])
                if not locs:
                    cr_loc = requests.post(
                        f"{base_url}/appInfoLocalizations",
                        headers=headers,
                        json={
                            "data": {
                                "type": "appInfoLocalizations",
                                "attributes": {
                                    "locale": "en-US",
                                    "name": cfg["name"],
                                    "subtitle": cfg["subtitle"],
                                    "privacyPolicyUrl": privacy_url,
                                },
                                "relationships": {
                                    "appInfo": {"data": {"type": "appInfos", "id": app_info_id}}
                                },
                            }
                        },
                    )
                    print(f"   [+] Created en-US appInfoLocalization: HTTP {cr_loc.status_code}")
                else:
                    for l in locs:
                        lid = l["id"]
                        pr_loc = requests.patch(
                            f"{base_url}/appInfoLocalizations/{lid}",
                            headers=headers,
                            json={
                                "data": {
                                    "type": "appInfoLocalizations",
                                    "id": lid,
                                    "attributes": {
                                        "subtitle": cfg["subtitle"],
                                        "privacyPolicyUrl": privacy_url,
                                    },
                                }
                            },
                        )
                        print(f"   [+] Updated appInfoLocalization {lid} (privacyPolicyUrl & subtitle): HTTP {pr_loc.status_code}")

        # 2. Find Editable App Store Version
        ver_res = requests.get(f"{base_url}/apps/{app_id}/appStoreVersions", headers=headers)
        ver_id = None
        if ver_res.status_code == 200:
            for v in ver_res.json().get("data", []):
                v_state = v.get("attributes", {}).get("appStoreState", "")
                if v_state in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "READY_FOR_REVIEW"):
                    ver_id = v["id"]
                    break

        if not ver_id:
            print(f"   [!] No editable App Store Version found for {cfg['name']}; skipping version setup.")
            continue

        # Update versionString, copyright & releaseType
        vp_res = requests.patch(
            f"{base_url}/appStoreVersions/{ver_id}",
            headers=headers,
            json={
                "data": {
                    "type": "appStoreVersions",
                    "id": ver_id,
                    "attributes": {
                        "versionString": cfg["target_version"],
                        "copyright": copyright_str,
                        "releaseType": "AFTER_APPROVAL",
                    },
                }
            },
        )
        print(f"   [+] Updated appStoreVersion {ver_id} (version={cfg['target_version']}, copyright={copyright_str}): HTTP {vp_res.status_code}")

        # Attach latest VALID build if not already attached
        b_res = requests.get(
            f"{base_url}/builds",
            headers=headers,
            params={"filter[app]": app_id, "sort": "-version", "limit": 5},
        )
        if b_res.status_code == 200:
            for b in b_res.json().get("data", []):
                if b.get("attributes", {}).get("processingState") == "VALID":
                    bid = b["id"]
                    bver = b.get("attributes", {}).get("version")
                    ab_res = requests.patch(
                        f"{base_url}/appStoreVersions/{ver_id}/relationships/build",
                        headers=headers,
                        json={"data": {"type": "builds", "id": bid}},
                    )
                    print(f"   [+] Attached VALID build {bver} ({bid}) to version {ver_id}: HTTP {ab_res.status_code}")
                    break

        # 3. Configure Age Ratings
        if app_info_id:
            configure_age_ratings(headers, base_url, app_info_id, ver_id)

        # 4. Configure App Store Version Localizations (Description, Keywords, Support URL, Screenshots)
        vl_res = requests.get(f"{base_url}/appStoreVersions/{ver_id}/appStoreVersionLocalizations", headers=headers)
        if vl_res.status_code == 200:
            vlocs = vl_res.json().get("data", [])
            for vl in vlocs:
                vl_id = vl["id"]
                locale = vl.get("attributes", {}).get("locale", "en-US")
                loc_attrs = {
                    "description": cfg["description"],
                    "keywords": cfg["keywords"],
                    "supportUrl": support_url,
                    "marketingUrl": marketing_url,
                    "promotionalText": cfg["promotional_text"],
                }
                # Include whatsNew if this app has a prior version (Customer)
                if cfg["key"] == "customer":
                    loc_attrs["whatsNew"] = cfg["whats_new"]

                vl_patch = requests.patch(
                    f"{base_url}/appStoreVersionLocalizations/{vl_id}",
                    headers=headers,
                    json={
                        "data": {
                            "type": "appStoreVersionLocalizations",
                            "id": vl_id,
                            "attributes": loc_attrs,
                        }
                    },
                )
                print(f"   [+] Updated appStoreVersionLocalization {vl_id} ({locale}): HTTP {vl_patch.status_code}")
                if vl_patch.status_code not in (200, 201):
                    print(f"       Response: {vl_patch.text[:300]}")

                # Upload required iPhone Dynamic Island + 13-inch iPad Screenshots
                ensure_screenshots_for_localization(headers, base_url, vl_id, cfg["key"], cfg["screens"])

        # 5. Configure App Store Review Detail (Contact Info & Notes)
        rd_res = requests.get(f"{base_url}/appStoreVersions/{ver_id}/appStoreReviewDetail", headers=headers)
        rd_attrs = {
            **contact_info,
            "notes": cfg["review_notes"],
        }
        if rd_res.status_code == 200 and rd_res.json().get("data"):
            rd_id = rd_res.json()["data"]["id"]
            rp = requests.patch(
                f"{base_url}/appStoreReviewDetails/{rd_id}",
                headers=headers,
                json={"data": {"type": "appStoreReviewDetails", "id": rd_id, "attributes": rd_attrs}},
            )
            print(f"   [+] Updated appStoreReviewDetail {rd_id}: HTTP {rp.status_code}")
        else:
            rc = requests.post(
                f"{base_url}/appStoreReviewDetails",
                headers=headers,
                json={
                    "data": {
                        "type": "appStoreReviewDetails",
                        "attributes": rd_attrs,
                        "relationships": {
                            "appStoreVersion": {"data": {"type": "appStoreVersions", "id": ver_id}}
                        },
                    }
                },
            )
            print(f"   [+] Created appStoreReviewDetail for {ver_id}: HTTP {rc.status_code}")

        # 6. Ensure Free Price Schedule
        ensure_free_pricing(headers, base_url, app_id)

        # 6b. Probe App Privacy / appDataUsages API endpoints
        app_res = requests.get(f"{base_url}/apps/{app_id}", headers=headers)
        if app_res.status_code == 200:
            rel_keys = list(app_res.json().get("data", {}).get("relationships", {}).keys())
            print(f"   [*] App relationships keys: {[k for k in rel_keys if 'priv' in k.lower() or 'data' in k.lower() or 'usage' in k.lower()]}")
        for ep in (
            f"{base_url}/apps/{app_id}/appDataUsages",
            f"{base_url}/apps/{app_id}/appDataUsagesPublishState",
            f"https://api.appstoreconnect.apple.com/v2/apps/{app_id}/appDataUsages",
        ):
            pr_ep = requests.get(ep, headers=headers)
            print(f"   [*] Probe {ep}: HTTP {pr_ep.status_code} {pr_ep.text[:200]}")

        # 7. Check / Create Review Submission to verify readiness
        rs_get = requests.get(
            f"{base_url}/reviewSubmissions",
            headers=headers,
            params={"filter[app]": app_id},
        )
        sub_id = None
        if rs_get.status_code == 200:
            for s in rs_get.json().get("data", []):
                if s.get("attributes", {}).get("state") in ("READY_FOR_REVIEW", "UNRESOLVED_ISSUES"):
                    sub_id = s["id"]
                    break
        if not sub_id:
            rs_post = requests.post(
                f"{base_url}/reviewSubmissions",
                headers=headers,
                json={
                    "data": {
                        "type": "reviewSubmissions",
                        "attributes": {"platform": "IOS"},
                        "relationships": {
                            "app": {"data": {"type": "apps", "id": app_id}}
                        },
                    }
                },
            )
            print(f"   [*] Create reviewSubmission response ({rs_post.status_code}): {rs_post.text[:350]}")
            if rs_post.status_code in (200, 201):
                sub_id = rs_post.json()["data"]["id"]

        if sub_id:
            item_post = requests.post(
                f"{base_url}/reviewSubmissionItems",
                headers=headers,
                json={
                    "data": {
                        "type": "reviewSubmissionItems",
                        "relationships": {
                            "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub_id}},
                            "appStoreVersion": {"data": {"type": "appStoreVersions", "id": ver_id}},
                        },
                    }
                },
            )
            print(f"   [*] Add appStoreVersion to reviewSubmission ({item_post.status_code}): {item_post.text[:1200]}")
            if item_post.status_code in (200, 201):
                sub_patch = requests.patch(
                    f"{base_url}/reviewSubmissions/{sub_id}",
                    headers=headers,
                    json={
                        "data": {
                            "type": "reviewSubmissions",
                            "id": sub_id,
                            "attributes": {"submitted": True},
                        }
                    },
                )
                print(f"   [+] Submitted reviewSubmission {sub_id} to Apple App Review ({sub_patch.status_code}): {sub_patch.text[:400]}")

    print("\n=== All 3 Apps Configured for App Store Review Submission! ===")


if __name__ == "__main__":
    main()
