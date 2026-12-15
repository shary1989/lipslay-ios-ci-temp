#!/usr/bin/env python3
"""
Replaces all legacy v1.3 screenshots on Lipslay Customer (6477719247) Version 1.5.0
with the new v1.5.0 showcase screenshots (featuring the new Lipslay v1.5.0 App Icon badge),
verifies Build 1504's App Store icon on App Store Connect, and ensures Version 1.5.0
is submitted and in WAITING_FOR_REVIEW state!
"""

import hashlib
import io
import os
import time
import jwt
import requests
from PIL import Image, ImageDraw, ImageFont


def make_token(key_id: str, issuer_id: str, private_key: str) -> str:
    now = int(time.time())
    return jwt.encode(
        {"iss": issuer_id, "iat": now - 30, "exp": now + 1100, "aud": "appstoreconnect-v1"},
        private_key,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )


def render_app_screenshot_with_logo(
    width: int,
    height: int,
    icon_path: str,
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
    """Renders a high-resolution RGB PNG App Store showcase screenshot with the official App Icon badge (no alpha)."""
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
    f_badge = load_font(int(32 * scale), bold=True)
    f_head = load_font(int(62 * scale), bold=True)
    f_sub = load_font(int(35 * scale), bold=False)
    f_app_hdr = load_font(int(40 * scale), bold=True)
    f_card_title = load_font(int(38 * scale), bold=True)
    f_card_sub = load_font(int(28 * scale), bold=False)
    f_card_tag = load_font(int(26 * scale), bold=True)
    f_tab = load_font(int(26 * scale), bold=True)

    pad_x = int(90 * scale)
    top_y = int(96 * scale)

    # Load and paste rounded App Icon in the top marketing header + app nav bar
    icon_img = None
    if icon_path and os.path.exists(icon_path):
        try:
            icon_img = Image.open(icon_path).convert("RGB")
        except Exception:
            icon_img = None

    if icon_img is not None:
        hdr_icon_size = int(116 * scale)
        hdr_icon = icon_img.resize((hdr_icon_size, hdr_icon_size), Image.Resampling.LANCZOS)
        mask = Image.new("L", (hdr_icon_size, hdr_icon_size), 0)
        m_draw = ImageDraw.Draw(mask)
        m_draw.rounded_rectangle([0, 0, hdr_icon_size - 1, hdr_icon_size - 1], radius=int(26 * scale), fill=255)
        # Draw subtle gold/accent border behind icon
        border_pad = max(2, int(4 * scale))
        draw.rounded_rectangle(
            [
                pad_x - border_pad,
                top_y - border_pad,
                pad_x + hdr_icon_size + border_pad,
                top_y + hdr_icon_size + border_pad,
            ],
            radius=int(28 * scale),
            fill=accent_rgb,
        )
        img.paste(hdr_icon, (pad_x, top_y), mask)
        badge_x = pad_x + hdr_icon_size + int(28 * scale)
        badge_y = top_y + int(24 * scale)
    else:
        badge_x = pad_x
        badge_y = top_y

    # Pill badge
    badge_w = int(480 * scale)
    badge_h = int(68 * scale)
    draw.rounded_rectangle(
        [badge_x, badge_y, badge_x + badge_w, badge_y + badge_h],
        radius=int(34 * scale),
        fill=accent_rgb,
    )
    draw.text((badge_x + int(32 * scale), badge_y + int(16 * scale)), badge_text, fill=(15, 20, 30), font=f_badge)

    # Headline & Subheadline
    head_y = top_y + int(140 * scale)
    draw.text((pad_x, head_y), headline, fill=(255, 255, 255), font=f_head)
    sub_y = head_y + int(82 * scale)
    draw.text((pad_x, sub_y), subheadline, fill=(210, 218, 230), font=f_sub)

    # Device Frame Container
    frame_top = sub_y + int(78 * scale)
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

    # App Top Bar inside screen (with mini App Icon)
    nav_y = island_y + island_h + int(34 * scale)
    title_x = frame_left + int(56 * scale)
    if icon_img is not None:
        nav_icon_size = int(58 * scale)
        nav_icon = icon_img.resize((nav_icon_size, nav_icon_size), Image.Resampling.LANCZOS)
        n_mask = Image.new("L", (nav_icon_size, nav_icon_size), 0)
        ImageDraw.Draw(n_mask).rounded_rectangle([0, 0, nav_icon_size - 1, nav_icon_size - 1], radius=int(14 * scale), fill=255)
        img.paste(nav_icon, (title_x, nav_y - int(4 * scale)), n_mask)
        title_x += nav_icon_size + int(18 * scale)

    draw.text((title_x, nav_y), app_title, fill=(255, 255, 255), font=f_app_hdr)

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
        draw.rounded_rectangle(
            [inner_left + int(24 * scale), cy1 + int(28 * scale), inner_left + int(38 * scale), cy2 - int(28 * scale)],
            radius=int(7 * scale),
            fill=accent_rgb,
        )
        text_x = inner_left + int(68 * scale)
        draw.text((text_x, cy1 + int(34 * scale)), c_title, fill=(255, 255, 255), font=f_card_title)
        draw.text((text_x, cy1 + int(92 * scale)), c_sub, fill=(175, 186, 204), font=f_card_sub)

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


def upload_screenshot_to_set(headers: dict, base_url: str, screenshot_set_id: str, filename: str, png_bytes: bytes) -> bool:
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


def main():
    key_id = os.environ["ASC_KEY_ID"].strip()
    issuer_id = os.environ["ASC_ISSUER_ID"].strip()
    private_key = os.environ["ASC_PRIVATE_KEY"].strip()

    base_url = "https://api.appstoreconnect.apple.com/v1"
    headers = {
        "Authorization": f"Bearer {make_token(key_id, issuer_id, private_key)}",
        "Content-Type": "application/json",
    }

    app_id = "6477719247"
    ver_id = "05d58ede-5bac-48e1-aa47-5af366ef747d"
    ver_loc_id = "2c5d7720-eed8-4fd0-9ff2-db039c932980"
    icon_path = "LipslayCustomer/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"

    # 1. Inspect Build 1504 Icon on App Store Connect
    b_res = requests.get(
        f"{base_url}/builds",
        headers=headers,
        params={"filter[app]": app_id, "filter[version]": "1504", "include": "icons"},
    )
    if b_res.status_code == 200:
        b_data = b_res.json().get("data", [])
        inc = b_res.json().get("included", [])
        print(f"[*] Build 1504 count: {len(b_data)}, included icons count: {len(inc)}")
        for ic in inc:
            if ic.get("type") == "buildIcons":
                print(f"    Build 1504 Icon ({ic['id']}): {ic.get('attributes')}")

    # 2. Check current appStoreVersion state & active reviewSubmissions
    v_res = requests.get(f"{base_url}/appStoreVersions/{ver_id}", headers=headers)
    v_state = v_res.json().get("data", {}).get("attributes", {}).get("appStoreState", "") if v_res.status_code == 200 else ""
    print(f"[*] Current appStoreVersion ({ver_id}) state: {v_state}")

    rs_res = requests.get(
        f"{base_url}/reviewSubmissions",
        headers=headers,
        params={"filter[app]": app_id, "include": "items"},
    )
    if rs_res.status_code == 200:
        rs_json = rs_res.json()
        for inc in rs_json.get("included", []):
            if inc.get("type") == "reviewSubmissionItems":
                iid = inc["id"]
                ist = inc.get("attributes", {}).get("state", "")
                print(f"[*] Found reviewSubmissionItem {iid} in state={ist}")
                if v_state == "WAITING_FOR_REVIEW":
                    r_patch = requests.patch(
                        f"{base_url}/reviewSubmissionItems/{iid}",
                        headers=headers,
                        json={"data": {"type": "reviewSubmissionItems", "id": iid, "attributes": {"removed": True}}},
                    )
                    print(f"    [*] PATCH reviewSubmissionItem removed=True: HTTP {r_patch.status_code} {r_patch.text[:200]}")
                    r_del = requests.delete(f"{base_url}/reviewSubmissionItems/{iid}", headers=headers)
                    print(f"    [*] DELETE reviewSubmissionItem: HTTP {r_del.status_code} {r_del.text[:200]}")

        for s in rs_json.get("data", []):
            sid = s["id"]
            st = s.get("attributes", {}).get("state", "")
            print(f"[*] Found reviewSubmission {sid} in state={st}")
            if v_state == "WAITING_FOR_REVIEW" and st in ("WAITING_FOR_REVIEW", "IN_REVIEW"):
                c_res = requests.patch(
                    f"{base_url}/reviewSubmissions/{sid}",
                    headers=headers,
                    json={
                        "data": {
                            "type": "reviewSubmissions",
                            "id": sid,
                            "attributes": {"canceled": True},
                        }
                    },
                )
                print(f"[*] Canceled reviewSubmission {sid}: HTTP {c_res.status_code} {c_res.text[:250]}")

    # Also try legacy appStoreVersionSubmission delete if still WAITING_FOR_REVIEW
    vs_get = requests.get(f"{base_url}/appStoreVersions/{ver_id}/appStoreVersionSubmission", headers=headers)
    if vs_get.status_code == 200 and vs_get.json().get("data"):
        vsid = vs_get.json()["data"]["id"]
        vs_del = requests.delete(f"{base_url}/appStoreVersionSubmissions/{vsid}", headers=headers)
        print(f"[*] Deleted appStoreVersionSubmission {vsid}: HTTP {vs_del.status_code}")

    # Poll until appStoreVersion state is no longer WAITING_FOR_REVIEW
    for attempt in range(12):
        v_chk = requests.get(f"{base_url}/appStoreVersions/{ver_id}", headers=headers)
        v_state = v_chk.json().get("data", {}).get("attributes", {}).get("appStoreState", "") if v_chk.status_code == 200 else ""
        print(f"    Poll {attempt+1}: appStoreVersion state = {v_state}")
        if v_state != "WAITING_FOR_REVIEW":
            break
        time.sleep(5)

    # 3. Fetch all screenshot sets for Lipslay Customer 1.5.0; delete only non-v150 screenshots
    sets_res = requests.get(f"{base_url}/appStoreVersionLocalizations/{ver_loc_id}/appScreenshotSets", headers=headers)
    existing_sets = {}
    sets_already_complete = set()
    if sets_res.status_code == 200:
        for s in sets_res.json().get("data", []):
            dtype = s["attributes"]["screenshotDisplayType"]
            set_id = s["id"]
            existing_sets[dtype] = set_id
            sc_res = requests.get(f"{base_url}/appScreenshotSets/{set_id}/appScreenshots", headers=headers)
            if sc_res.status_code == 200:
                scs = sc_res.json().get("data", [])
                fnames = [x["attributes"].get("fileName", "") for x in scs]
                states = [x["attributes"].get("assetDeliveryState", {}).get("state", "") for x in scs]
                print(f"[*] Screenshot set {dtype} ({set_id}) has {len(scs)} screenshot(s): {list(zip(fnames, states))}")
                if len(scs) == 3 and all(fn.startswith("lipslay_customer_v150_") for fn in fnames) and all(st in ("COMPLETE", "UPLOAD_COMPLETE") for st in states):
                    sets_already_complete.add(dtype)
                    continue
                for sc in scs:
                    del_res = requests.delete(f"{base_url}/appScreenshots/{sc['id']}", headers=headers)
                    print(f"    [-] Deleted screenshot {sc['id']} ({sc['attributes'].get('fileName')}): HTTP {del_res.status_code}")

    # Also remove legacy 5.5" / 2nd-gen 12.9" screenshot sets if present
    for legacy_dtype in ("APP_IPHONE_55", "APP_IPAD_PRO_129"):
        if legacy_dtype in existing_sets:
            del_set = requests.delete(f"{base_url}/appScreenshotSets/{existing_sets[legacy_dtype]}", headers=headers)
            print(f"    [-] Deleted legacy screenshot set {legacy_dtype}: HTTP {del_set.status_code}")

    # 4. Render & Upload fresh v1.5.0 Customer App Screenshots (with official Lipslay v1.5.0 App Icon badge)
    customer_screens = [
        {
            "app_title": "Lipslay • UAE Home Care",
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
    ]

    display_targets = [
        ("APP_IPHONE_67", 1290, 2796),
        ("APP_IPHONE_65", 1284, 2778),
        ("APP_IPHONE_61", 1179, 2556),
        ("APP_IPAD_PRO_3GEN_129", 2048, 2732),
    ]

    for dtype, w, h in display_targets:
        if dtype in sets_already_complete:
            print(f"[=] {dtype} already has all 3 v1.5.0 screenshots in COMPLETE state; skipping upload.")
            continue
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
                existing_sets[dtype] = set_id
                print(f"[+] Created screenshot set {dtype} ({set_id})")
            else:
                print(f"[!] Failed to create screenshot set {dtype} ({cr.status_code}): {cr.text[:250]}")
                continue

        for idx, spec in enumerate(customer_screens, start=1):
            png_bytes = render_app_screenshot_with_logo(
                width=w,
                height=h,
                icon_path=icon_path,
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
            fname = f"lipslay_customer_v150_{dtype}_{idx}.png"
            upload_screenshot_to_set(headers, base_url, set_id, fname, png_bytes)

    # Poll until all screenshots across all 4 display targets reach COMPLETE state
    for poll_idx in range(36):
        all_ready = True
        for dtype, _, _ in display_targets:
            sid = existing_sets.get(dtype)
            if not sid:
                continue
            sc_chk = requests.get(f"{base_url}/appScreenshotSets/{sid}/appScreenshots", headers=headers)
            if sc_chk.status_code == 200:
                states = [x["attributes"].get("assetDeliveryState", {}).get("state", "") for x in sc_chk.json().get("data", [])]
                if len(states) < 3 or any(st != "COMPLETE" for st in states):
                    all_ready = False
                    print(f"    Screenshot poll {poll_idx+1}: {dtype} states = {states}")
        if all_ready:
            print("[+] All 12 v1.5.0 Customer App screenshots are COMPLETE!")
            break
        time.sleep(5)

    # 5. Re-submit Lipslay Customer Version 1.5.0 (Build 1504) to Apple App Review!
    headers["Authorization"] = f"Bearer {make_token(key_id, issuer_id, private_key)}"
    rs_get = requests.get(f"{base_url}/reviewSubmissions", headers=headers, params={"filter[app]": app_id})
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
                    "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
                }
            },
        )
        print(f"[*] Create reviewSubmission ({rs_post.status_code}): {rs_post.text[:300]}")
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
        print(f"[*] Add Lipslay Customer 1.5.0 to reviewSubmission ({item_post.status_code}): {item_post.text[:1500]}")
        sub_patch = requests.patch(
            f"{base_url}/reviewSubmissions/{sub_id}",
            headers=headers,
            json={"data": {"type": "reviewSubmissions", "id": sub_id, "attributes": {"submitted": True}}},
        )
        print(f"[+] RE-SUBMITTED LIPSLAY CUSTOMER 1.5.0 TO APPLE APP REVIEW ({sub_patch.status_code}): {sub_patch.text[:600]}")


if __name__ == "__main__":
    main()
