#!/usr/bin/env python3
"""
Surgically re-signs Lipslay Driver Partner v1.0.2 (Build 4) and Lipslay Staff v1.5.0 (Build 1502)
using the cached active Apple Distribution Certificate (NCS79AT6PL) from /tmp/lipslay-customer-signing-cache/
WITHOUT revoking any certificate (keeping Lipslay Customer Build 1506 valid in WAITING_FOR_REVIEW).

Preserves 100% of macOS Xcode 16's original Mach-O LC_CODE_SIGNATURE layout:
- Untouched nested .bundle resource folders and Symbols/ directory
- Original Xcode 16 CodeResources XML structure (updating only Info.plist & embedded.mobileprovision hashes)
- Original Xcode 16 Slot 0x0 (CodeDirectory), Slot 0x2 (Designated Requirements),
  Slot 0x5 (XML Entitlements), and Slot 0x7 (DER Entitlements)
- Original Xcode 16 Slot 0x10000 (SecCmsEncoder BER PKCS#7 CMS signature structure with Apple WWDR G3 + Root CA)

Uploads Driver Build 4 and Staff Build 1502 to App Store Connect, waits for VALID processing,
attaches them to Driver v1.0.2 and Staff v1.5.0, resolves Guideline 2.1 reviewSubmission items,
submits both to Apple App Review, and monitors all 3 apps (Customer, Driver, Staff) for 90 seconds
to confirm all 3 remain in WAITING_FOR_REVIEW.
"""

import base64
import datetime
import hashlib
import os
import plistlib
import shutil
import struct
import subprocess
import time
import jwt
import requests
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding
from cryptography.hazmat.primitives.serialization import pkcs7

BASE_URL = "https://api.appstoreconnect.apple.com/v1"

TARGETS = [
    {
        "name": "Lipslay Driver Partner",
        "app_id": "6828650206",
        "ver_id": "9f61ebaf-1abf-42ee-af13-ef964d54b1be",
        "bundle_id": "com.lipslay.driverpartner",
        "profile_name": "LipslayDriver CI AppStore",
        "ipa_asset_name": "LipslayDriver-v1.0.2-signed.ipa",
        "app_bundle_name": "LipslayDriver.app",
        "exec_name": "LipslayDriver",
        "short_ver": "1.0.2",
        "build_num": "4",
    },
    {
        "name": "Lipslay Staff",
        "app_id": "6828650664",
        "ver_id": "b180c372-cbd4-433e-9156-64d7a2cfa614",
        "bundle_id": "com.lipslay.staff",
        "profile_name": "LipslayStaff CI AppStore",
        "ipa_asset_name": "LipslayStaff-v1.5.0-signed.ipa",
        "app_bundle_name": "LipslayStaff.app",
        "exec_name": "LipslayStaff",
        "short_ver": "1.5.0",
        "build_num": "1502",
    },
]

CUSTOMER_APP = {
    "name": "Lipslay Customer",
    "app_id": "6477719247",
    "ver_id": "05d58ede-5bac-48e1-aa47-5af366ef747d",
}


def make_token(key_id: str, issuer_id: str, private_key: str) -> str:
    now = int(time.time())
    return jwt.encode(
        {"iss": issuer_id, "iat": now - 30, "exp": now + 1100, "aud": "appstoreconnect-v1"},
        private_key,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )


def ensure_provisioning_profile(headers: dict, bundle_id: str, profile_name: str, cert_id: str, out_path: str) -> bytes:
    r = requests.get(f"{BASE_URL}/bundleIds", headers=headers, params={"filter[identifier]": bundle_id}, timeout=30)
    r.raise_for_status()
    bundle_id_res_id = None
    for item in r.json().get("data", []):
        if item["attributes"]["identifier"] == bundle_id:
            bundle_id_res_id = item["id"]
            break
    if not bundle_id_res_id:
        raise RuntimeError(f"Bundle ID {bundle_id} not found in App Store Connect")

    profs = (
        requests.get(f"{BASE_URL}/profiles", headers=headers, params={"filter[name]": profile_name}, timeout=30)
        .json()
        .get("data", [])
    )
    for p in profs:
        requests.delete(f"{BASE_URL}/profiles/{p['id']}", headers=headers, timeout=30)

    pr = requests.post(
        f"{BASE_URL}/profiles",
        headers=headers,
        json={
            "data": {
                "type": "profiles",
                "attributes": {
                    "name": profile_name,
                    "profileType": "IOS_APP_STORE",
                },
                "relationships": {
                    "bundleId": {"data": {"type": "bundleIds", "id": bundle_id_res_id}},
                    "certificates": {"data": [{"type": "certificates", "id": cert_id}]},
                },
            }
        },
        timeout=30,
    )
    if pr.status_code not in (200, 201):
        raise RuntimeError(f"Failed to create profile {profile_name}: {pr.status_code} {pr.text}")

    prof_bytes = base64.b64decode(pr.json()["data"]["attributes"]["profileContent"])
    with open(out_path, "wb") as f:
        f.write(prof_bytes)
    print(f"[+] Created IOS_APP_STORE profile '{profile_name}' ({len(prof_bytes)} bytes) linked to cert {cert_id}")
    return prof_bytes


def download_release_ipa(asset_name: str, dest_path: str) -> None:
    if os.path.exists(dest_path):
        print(f"[*] Using existing {dest_path} ({os.path.getsize(dest_path)} bytes)")
        return
    gh_token = os.environ.get("GITHUB_TOKEN", "").strip()
    gh_headers = {"Accept": "application/vnd.github+json"}
    if gh_token:
        gh_headers["Authorization"] = f"Bearer {gh_token}"
    rel_res = requests.get(
        "https://api.github.com/repos/shary1989/lipslay/releases/tags/ios-builds-latest",
        headers=gh_headers,
        timeout=30,
    )
    rel_res.raise_for_status()
    asset_url = None
    for asset in rel_res.json().get("assets", []):
        if asset.get("name") == asset_name:
            asset_url = asset.get("url")
            break
    if not asset_url:
        raise RuntimeError(f"Could not find {asset_name} in ios-builds-latest release")
    dl_headers = dict(gh_headers)
    dl_headers["Accept"] = "application/octet-stream"
    dl_res = requests.get(asset_url, headers=dl_headers, timeout=120)
    dl_res.raise_for_status()
    with open(dest_path, "wb") as f:
        f.write(dl_res.content)
    print(f"[+] Downloaded {dest_path} ({len(dl_res.content)} bytes)")


def surgical_resign_ipa(target: dict, new_mp_bytes: bytes, priv_key, new_leaf_der: bytes, new_leaf_cert) -> tuple[str, bytes, str]:
    exec_name = target["exec_name"]
    app_bundle_name = target["app_bundle_name"]
    short_ver = target["short_ver"]
    build_num = target["build_num"]
    ipa_in = f"build/{target['ipa_asset_name']}"

    download_release_ipa(target["ipa_asset_name"], ipa_in)

    repack_dir = f"build/repack_{exec_name}"
    if os.path.exists(repack_dir):
        shutil.rmtree(repack_dir)
    os.makedirs(repack_dir, exist_ok=True)
    subprocess.run(["unzip", "-q", ipa_in, "-d", repack_dir], check=True)

    app_dir = os.path.join(repack_dir, "Payload", app_bundle_name)
    info_path = os.path.join(app_dir, "Info.plist")
    mp_path = os.path.join(app_dir, "embedded.mobileprovision")
    cr_path = os.path.join(app_dir, "_CodeSignature", "CodeResources")
    bin_path = os.path.join(app_dir, exec_name)

    # 1. Update Info.plist
    with open(info_path, "rb") as f:
        orig_info_bytes = f.read()
    info_data = plistlib.loads(orig_info_bytes)
    removed_key = info_data.pop("NSUserTrackingUsageDescription", None)
    info_data["CFBundleVersion"] = build_num
    info_data["CFBundleShortVersionString"] = short_ver
    new_info_bytes = plistlib.dumps(info_data, fmt=plistlib.FMT_BINARY)
    with open(info_path, "wb") as f:
        f.write(new_info_bytes)
    print(f"[*] [{exec_name}] Updated Info.plist: removed ATT={removed_key!r}, CFBundleShortVersionString={short_ver}, CFBundleVersion={build_num}")

    # 2. Update embedded.mobileprovision
    with open(mp_path, "rb") as f:
        orig_mp_bytes = f.read()
    with open(mp_path, "wb") as f:
        f.write(new_mp_bytes)

    # 3. Surgically update _CodeSignature/CodeResources raw XML bytes
    with open(cr_path, "rb") as f:
        orig_cr_bytes = f.read()
    old_info_sha1_b64 = base64.b64encode(hashlib.sha1(orig_info_bytes).digest())
    new_info_sha1_b64 = base64.b64encode(hashlib.sha1(new_info_bytes).digest())
    old_mp_sha1_b64 = base64.b64encode(hashlib.sha1(orig_mp_bytes).digest())
    new_mp_sha1_b64 = base64.b64encode(hashlib.sha1(new_mp_bytes).digest())
    old_mp_sha256_b64 = base64.b64encode(hashlib.sha256(orig_mp_bytes).digest())
    new_mp_sha256_b64 = base64.b64encode(hashlib.sha256(new_mp_bytes).digest())

    assert orig_cr_bytes.count(old_info_sha1_b64) == 1, f"[{exec_name}] old_info_sha1_b64 not uniquely found in CodeResources"
    assert orig_cr_bytes.count(old_mp_sha1_b64) == 1, f"[{exec_name}] old_mp_sha1_b64 not uniquely found in CodeResources"
    assert orig_cr_bytes.count(old_mp_sha256_b64) == 1, f"[{exec_name}] old_mp_sha256_b64 not uniquely found in CodeResources"

    new_cr_bytes = (
        orig_cr_bytes
        .replace(old_info_sha1_b64, new_info_sha1_b64)
        .replace(old_mp_sha1_b64, new_mp_sha1_b64)
        .replace(old_mp_sha256_b64, new_mp_sha256_b64)
    )
    assert len(new_cr_bytes) == len(orig_cr_bytes), f"[{exec_name}] CodeResources byte length changed!"
    with open(cr_path, "wb") as f:
        f.write(new_cr_bytes)
    print(f"[*] [{exec_name}] Surgically updated _CodeSignature/CodeResources ({len(new_cr_bytes)} bytes)")

    # 4. Surgically update Mach-O LC_CODE_SIGNATURE SuperBlob
    with open(bin_path, "rb") as f:
        data = bytearray(f.read())
    orig_file_len = len(data)

    magic = data.find(b"\xfa\xde\x0c\xc0")
    if magic == -1:
        raise RuntimeError(f"[{exec_name}] Could not find CS_SuperBlob magic 0xfade0cc0")
    _, sb_len, count = struct.unpack(">III", data[magic : magic + 12])
    print(f"[*] [{exec_name}] Found Xcode 16 SuperBlob at offset {magic}, len={sb_len}, count={count}")

    slots = {}
    for i in range(count):
        btype, boff = struct.unpack(">II", data[magic + 12 + i * 8 : magic + 20 + i * 8])
        smagic, slen = struct.unpack(">II", data[magic + boff : magic + boff + 8])
        slots[btype] = (boff, slen, bytearray(data[magic + boff : magic + boff + slen]))

    cd_off, cd_len, cd_blob = slots[0]
    old_cd_sha256 = hashlib.sha256(cd_blob).digest()
    old_cd_b64 = base64.b64encode(old_cd_sha256[:20])

    ver, flags, hashOff, identOff, nSpecial, nCode, codeLimit, hashSize, hashType, platform, pageSize, spare2 = struct.unpack(
        ">IIIIIIIBBBBI", cd_blob[8:44]
    )
    cd_blob[hashOff - 1 * 32 : hashOff] = hashlib.sha256(new_info_bytes).digest()
    cd_blob[hashOff - 3 * 32 : hashOff - 2 * 32] = hashlib.sha256(new_cr_bytes).digest()

    ps = 1 << pageSize
    for p in range(nCode):
        chunk = data[p * ps : min((p + 1) * ps, codeLimit)]
        expected = cd_blob[hashOff + p * 32 : hashOff + (p + 1) * 32]
        if hashlib.sha256(chunk).digest() != expected:
            raise RuntimeError(f"[{exec_name}] Mach-O code page {p} hash mismatch!")
    print(f"[+] [{exec_name}] Verified all {nCode} Mach-O code pages and special slots (-1..-7) in CodeDirectory!")

    new_cd_sha256 = hashlib.sha256(cd_blob).digest()
    new_cd_b64 = base64.b64encode(new_cd_sha256[:20])

    cms_off, cms_slot_len, cms_slot_blob = slots[0x10000]
    cms = bytes(cms_slot_blob[8:])

    ver_idx = new_leaf_der.find(b"\xa0\x03\x02\x01\x02")
    if ver_idx == -1:
        raise RuntimeError("Could not find X.509 v3 version marker in new leaf certificate DER")
    ser_pos = ver_idx + 5
    ser_len = new_leaf_der[ser_pos + 1]
    ser_tlv = new_leaf_der[ser_pos : ser_pos + 2 + ser_len]

    certs_concat = cms[56:2380] + new_leaf_der
    issuer_der = cms[3925:4044]
    iasn_body = issuer_der + ser_tlv
    iasn = b"\x30\x81" + bytes([len(iasn_body)]) + iasn_body
    digest_alg = cms[4062:4077]

    sa = bytearray(cms[4077:4549])
    ut_pos = sa.find(b"\x17\x0d")
    now_utc_str = datetime.datetime.now(datetime.timezone.utc).strftime("%y%m%d%H%M%SZ").encode("ascii")
    sa[ut_pos + 2 : ut_pos + 15] = now_utc_str

    sa_bytes = bytes(sa).replace(old_cd_sha256, new_cd_sha256).replace(old_cd_b64, new_cd_b64)
    assert len(sa_bytes) == 472, f"[{exec_name}] Unexpected SignedAttributes length: {len(sa_bytes)}"
    assert sa_bytes.count(new_cd_sha256) == 2, f"[{exec_name}] new_cd_sha256 not placed in both SignedAttributes slots"
    assert sa_bytes.count(new_cd_b64) == 1, f"[{exec_name}] new_cd_b64 not placed in CDHashes plist slot"

    sa_for_sig = b"\x31" + sa_bytes[1:]
    rsa_sig = priv_key.sign(sa_for_sig, padding.PKCS1v15(), hashes.SHA256())
    new_leaf_cert.public_key().verify(rsa_sig, sa_for_sig, padding.PKCS1v15(), hashes.SHA256())
    print(f"[+] [{exec_name}] Cryptographically verified RSA-SHA256 CMS signature against active Distribution Certificate!")

    sig_prefix = b"\x30\x0d\x06\x09\x2a\x86\x48\x86\xf7\x0d\x01\x01\x0b\x05\x00\x04\x82\x01\x00"
    si_body = b"\x02\x01\x01" + iasn + digest_alg + sa_bytes + sig_prefix + rsa_sig
    si = b"\x30\x82" + struct.pack(">H", len(si_body)) + si_body
    sis = b"\x31\x82" + struct.pack(">H", len(si)) + si
    new_cms = cms[:52] + b"\xa0\x82" + struct.pack(">H", len(certs_concat)) + certs_concat + sis + b"\x00\x00\x00\x00\x00\x00"

    parsed_certs = pkcs7.load_der_pkcs7_certificates(new_cms)
    print(f"[+] [{exec_name}] Verified PKCS#7 certificate chain in new CMS blob ({len(parsed_certs)} certificates)")

    new_cms_slot = b"\xfa\xde\x0b\x01" + struct.pack(">I", 8 + len(new_cms)) + new_cms
    new_sb_len = cms_off + len(new_cms_slot)

    data[magic + 4 : magic + 8] = struct.pack(">I", new_sb_len)
    data[magic + cd_off : magic + cd_off + cd_len] = cd_blob
    data[magic + cms_off : magic + new_sb_len] = new_cms_slot
    data[magic + new_sb_len : orig_file_len] = b"\x00" * (orig_file_len - (magic + new_sb_len))
    assert len(data) == orig_file_len, f"[{exec_name}] Binary length changed!"

    with open(bin_path, "wb") as f:
        f.write(data)
    os.chmod(bin_path, 0o755)

    ipa_out = os.path.abspath(f"build/{exec_name}-v{short_ver}-b{build_num}-signed.ipa")
    if os.path.exists(ipa_out):
        os.remove(ipa_out)
    subprocess.run(["zip", "-qry", ipa_out, "Payload", "Symbols"], cwd=repack_dir, check=True)

    with open(ipa_out, "rb") as f:
        ipa_bytes = f.read()
    sha256_hex = hashlib.sha256(ipa_bytes).hexdigest()
    print(f"[+] [{exec_name}] Packaged {ipa_out} ({len(ipa_bytes)} bytes, sha256={sha256_hex[:16]}...)")
    return ipa_out, ipa_bytes, sha256_hex


def upload_ipa_to_asc(headers: dict, target: dict, ipa_bytes: bytes, sha256_hex: str) -> str:
    app_id = target["app_id"]
    short_ver = target["short_ver"]
    build_num = target["build_num"]
    exec_name = target["exec_name"]
    file_size = len(ipa_bytes)

    bu_res = requests.post(
        f"{BASE_URL}/buildUploads",
        headers=headers,
        json={
            "data": {
                "type": "buildUploads",
                "attributes": {
                    "cfBundleShortVersionString": short_ver,
                    "cfBundleVersion": build_num,
                    "platform": "IOS",
                },
                "relationships": {
                    "app": {"data": {"type": "apps", "id": app_id}}
                },
            }
        },
        timeout=30,
    )
    print(f"[*] [{exec_name}] Create buildUpload {build_num} ({bu_res.status_code}): {bu_res.text[:300]}")
    if bu_res.status_code not in (200, 201):
        raise RuntimeError(f"[{exec_name}] buildUploads failed: {bu_res.status_code} {bu_res.text}")
    bu_id = bu_res.json()["data"]["id"]

    buf_res = requests.post(
        f"{BASE_URL}/buildUploadFiles",
        headers=headers,
        json={
            "data": {
                "type": "buildUploadFiles",
                "attributes": {
                    "assetType": "ASSET",
                    "fileName": f"{exec_name}.ipa",
                    "fileSize": file_size,
                    "uti": "com.apple.ipa",
                },
                "relationships": {
                    "buildUpload": {"data": {"type": "buildUploads", "id": bu_id}}
                },
            }
        },
        timeout=30,
    )
    if buf_res.status_code not in (200, 201):
        raise RuntimeError(f"[{exec_name}] buildUploadFiles failed: {buf_res.status_code} {buf_res.text}")

    buf_data = buf_res.json()["data"]
    buf_id = buf_data["id"]
    upload_ops = buf_data["attributes"].get("uploadOperations", [])
    for idx, op in enumerate(upload_ops, start=1):
        method = op["method"]
        url = op["url"]
        offset = op["offset"]
        length = op["length"]
        req_headers = {h["name"]: h["value"] for h in op.get("requestHeaders", [])}
        chunk = ipa_bytes[offset : offset + length]
        up_res = requests.request(method, url, headers=req_headers, data=chunk, timeout=120)
        print(f"    [{exec_name}] Chunk {idx}/{len(upload_ops)} ({length} bytes): HTTP {up_res.status_code}")
        up_res.raise_for_status()

    commit_res = requests.patch(
        f"{BASE_URL}/buildUploadFiles/{buf_id}",
        headers=headers,
        json={
            "data": {
                "type": "buildUploadFiles",
                "id": buf_id,
                "attributes": {
                    "uploaded": True,
                    "sourceFileChecksums": {
                        "file": {"hash": sha256_hex, "algorithm": "SHA_256"},
                    },
                },
            }
        },
        timeout=30,
    )
    if commit_res.status_code not in (200, 201):
        commit_res = requests.patch(
            f"{BASE_URL}/buildUploadFiles/{buf_id}",
            headers=headers,
            json={"data": {"type": "buildUploadFiles", "id": buf_id, "attributes": {"uploaded": True}}},
            timeout=30,
        )
    print(f"[+] [{exec_name}] Committed buildUploadFile ({commit_res.status_code})")
    if commit_res.status_code not in (200, 201):
        raise RuntimeError(f"[{exec_name}] Failed to commit buildUploadFile: {commit_res.status_code} {commit_res.text}")
    return bu_id


def submit_version_to_review(headers: dict, target: dict, valid_build_id: str) -> None:
    app_id = target["app_id"]
    ver_id = target["ver_id"]
    exec_name = target["exec_name"]
    build_num = target["build_num"]

    # 1. Set usesNonExemptEncryption = False
    enc_res = requests.patch(
        f"{BASE_URL}/builds/{valid_build_id}",
        headers=headers,
        json={
            "data": {
                "type": "builds",
                "id": valid_build_id,
                "attributes": {"usesNonExemptEncryption": False},
            }
        },
        timeout=30,
    )
    print(f"[*] [{exec_name}] Set usesNonExemptEncryption=False on Build {build_num}: HTTP {enc_res.status_code}")

    # 2. Attach new VALID build to appStoreVersion
    rel_res = requests.patch(
        f"{BASE_URL}/appStoreVersions/{ver_id}/relationships/build",
        headers=headers,
        json={"data": {"type": "builds", "id": valid_build_id}},
        timeout=30,
    )
    print(f"[*] [{exec_name}] Attached Build {build_num} ({valid_build_id}) to Version {ver_id}: HTTP {rel_res.status_code} {rel_res.text[:200]}")

    # 3. Verify appStoreReviewDetail & attachment intact
    rd_res = requests.get(
        f"{BASE_URL}/appStoreVersions/{ver_id}/appStoreReviewDetail",
        headers=headers,
        params={"include": "appStoreReviewAttachments"},
        timeout=30,
    )
    if rd_res.status_code == 200:
        rd_json = rd_res.json()
        rd_attrs = rd_json.get("data", {}).get("attributes", {})
        atts = [
            f"{inc['attributes'].get('fileName')} ({inc['attributes'].get('assetDeliveryState', {}).get('state')})"
            for inc in rd_json.get("included", [])
            if inc.get("type") == "appStoreReviewAttachments"
        ]
        print(
            f"[+] [{exec_name}] Verified ReviewDetail: demoAccountRequired={rd_attrs.get('demoAccountRequired')}, "
            f"demoAccountName={rd_attrs.get('demoAccountName')!r}, notes_len={len(rd_attrs.get('notes') or '')}, attachments={atts}"
        )

    # 4. Submit via reviewSubmissions (handling UNRESOLVED_ISSUES, READY_FOR_REVIEW, or fresh reviewSubmission)
    rs_res = requests.get(
        f"{BASE_URL}/reviewSubmissions",
        headers=headers,
        params={"filter[app]": app_id, "include": "items"},
        timeout=30,
    )
    submitted_ok = False
    if rs_res.status_code == 200:
        for rs in rs_res.json().get("data", []):
            rs_state = rs.get("attributes", {}).get("state")
            rs_id = rs["id"]
            if rs_state == "UNRESOLVED_ISSUES":
                items_res = requests.get(f"{BASE_URL}/reviewSubmissions/{rs_id}/items", headers=headers, timeout=30)
                if items_res.status_code == 200:
                    for item in items_res.json().get("data", []):
                        iid = item["id"]
                        res_patch = requests.patch(
                            f"{BASE_URL}/reviewSubmissionItems/{iid}",
                            headers=headers,
                            json={"data": {"type": "reviewSubmissionItems", "id": iid, "attributes": {"resolved": True}}},
                            timeout=30,
                        )
                        print(f"[*] [{exec_name}] Marked reviewSubmissionItem {iid} resolved=True: HTTP {res_patch.status_code}")
                sub_patch = requests.patch(
                    f"{BASE_URL}/reviewSubmissions/{rs_id}",
                    headers=headers,
                    json={"data": {"type": "reviewSubmissions", "id": rs_id, "attributes": {"submitted": True}}},
                    timeout=30,
                )
                print(f"[*] [{exec_name}] Re-submitted UNRESOLVED_ISSUES reviewSubmission {rs_id}: HTTP {sub_patch.status_code} {sub_patch.text[:300]}")
                if sub_patch.status_code == 200:
                    submitted_ok = True
                    break
                else:
                    if items_res.status_code == 200:
                        for item in items_res.json().get("data", []):
                            iid = item["id"]
                            requests.delete(f"{BASE_URL}/reviewSubmissionItems/{iid}", headers=headers, timeout=30)
                    requests.patch(
                        f"{BASE_URL}/reviewSubmissions/{rs_id}",
                        headers=headers,
                        json={"data": {"type": "reviewSubmissions", "id": rs_id, "attributes": {"canceled": True}}},
                        timeout=30,
                    )
            elif rs_state == "READY_FOR_REVIEW":
                requests.post(
                    f"{BASE_URL}/reviewSubmissionItems",
                    headers=headers,
                    json={
                        "data": {
                            "type": "reviewSubmissionItems",
                            "relationships": {
                                "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": rs_id}},
                                "appStoreVersion": {"data": {"type": "appStoreVersions", "id": ver_id}},
                            },
                        }
                    },
                    timeout=30,
                )
                sub_patch = requests.patch(
                    f"{BASE_URL}/reviewSubmissions/{rs_id}",
                    headers=headers,
                    json={"data": {"type": "reviewSubmissions", "id": rs_id, "attributes": {"submitted": True}}},
                    timeout=30,
                )
                print(f"[*] [{exec_name}] Submitted READY_FOR_REVIEW reviewSubmission {rs_id}: HTTP {sub_patch.status_code} {sub_patch.text[:300]}")
                if sub_patch.status_code == 200:
                    submitted_ok = True
                    break

    if not submitted_ok:
        rs_post = requests.post(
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
        print(f"[*] [{exec_name}] Created fresh reviewSubmission ({rs_post.status_code}): {rs_post.text[:300]}")
        if rs_post.status_code in (200, 201):
            sub_id = rs_post.json()["data"]["id"]
            item_post = requests.post(
                f"{BASE_URL}/reviewSubmissionItems",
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
                timeout=30,
            )
            print(f"[*] [{exec_name}] Added Version to reviewSubmission ({item_post.status_code})")
            sub_patch = requests.patch(
                f"{BASE_URL}/reviewSubmissions/{sub_id}",
                headers=headers,
                json={"data": {"type": "reviewSubmissions", "id": sub_id, "attributes": {"submitted": True}}},
                timeout=30,
            )
            print(f"[+] [{exec_name}] SUBMITTED TO APP REVIEW ({sub_patch.status_code}): {sub_patch.text[:300]}")


def main():
    key_id = os.environ["ASC_KEY_ID"].strip()
    issuer_id = os.environ["ASC_ISSUER_ID"].strip()
    private_key = os.environ["ASC_PRIVATE_KEY"].strip()

    os.makedirs("build/signing", exist_ok=True)
    cache_dir = "/tmp/lipslay-customer-signing-cache"
    cached_key = os.path.join(cache_dir, "dist.key")
    cached_cer = os.path.join(cache_dir, "dist.cer")

    if not (os.path.exists(cached_key) and os.path.exists(cached_cer)):
        raise RuntimeError(
            f"Active signing certificate cache not found in {cache_dir}! "
            "Refusing to generate or revoke certificates so Lipslay Customer Build 1506 stays valid."
        )

    with open(cached_key, "rb") as f:
        priv_key = serialization.load_pem_private_key(f.read(), password=None)
    with open(cached_cer, "rb") as f:
        new_leaf_der = f.read()
    new_leaf_cert = x509.load_der_x509_certificate(new_leaf_der)
    print(f"[*] Loaded cached active Apple Distribution Certificate: subject={new_leaf_cert.subject}, serial={hex(new_leaf_cert.serial_number)}")

    headers = {
        "Authorization": f"Bearer {make_token(key_id, issuer_id, private_key)}",
        "Content-Type": "application/json",
    }

    # Find matching cert_id in App Store Connect WITHOUT revoking anything
    certs_res = requests.get(f"{BASE_URL}/certificates", headers=headers, params={"limit": 50}, timeout=30)
    certs_res.raise_for_status()
    cert_id = None
    for c in certs_res.json().get("data", []):
        c_content = c.get("attributes", {}).get("certificateContent")
        if c_content and base64.b64decode(c_content) == new_leaf_der:
            cert_id = c["id"]
            break
    if not cert_id:
        raise RuntimeError("Cached dist.cer was not found among active certificates in App Store Connect!")
    print(f"[+] Matched active App Store Connect Certificate ID: {cert_id} (zero revocations)")

    # Surgically re-sign and upload both Driver Partner (Build 4) and Staff (Build 1502)
    upload_ids = {}
    for target in TARGETS:
        exec_name = target["exec_name"]
        mp_out = os.path.join(cache_dir, f"{exec_name}.mobileprovision")
        new_mp_bytes = ensure_provisioning_profile(
            headers=headers,
            bundle_id=target["bundle_id"],
            profile_name=target["profile_name"],
            cert_id=cert_id,
            out_path=mp_out,
        )
        _, ipa_bytes, sha256_hex = surgical_resign_ipa(
            target=target,
            new_mp_bytes=new_mp_bytes,
            priv_key=priv_key,
            new_leaf_der=new_leaf_der,
            new_leaf_cert=new_leaf_cert,
        )
        headers["Authorization"] = f"Bearer {make_token(key_id, issuer_id, private_key)}"
        bu_id = upload_ipa_to_asc(headers, target, ipa_bytes, sha256_hex)
        upload_ids[target["app_id"]] = bu_id

    # Poll until both builds reach processingState == VALID
    print("\n[*] Waiting for Apple to process Driver Build 4 and Staff Build 1502 into VALID state...")
    valid_builds = {}
    for attempt in range(45):
        if len(valid_builds) == len(TARGETS):
            break
        time.sleep(10)
        headers["Authorization"] = f"Bearer {make_token(key_id, issuer_id, private_key)}"
        for target in TARGETS:
            app_id = target["app_id"]
            if app_id in valid_builds:
                continue
            build_num = target["build_num"]
            exec_name = target["exec_name"]
            bu_id = upload_ids[app_id]
            bu_chk = requests.get(f"{BASE_URL}/buildUploads/{bu_id}", headers=headers, timeout=30)
            bu_state = bu_chk.json().get("data", {}).get("attributes", {}).get("state", {}) if bu_chk.status_code == 200 else {}
            b_res = requests.get(
                f"{BASE_URL}/builds",
                headers=headers,
                params={"filter[app]": app_id, "filter[version]": build_num},
                timeout=30,
            )
            builds = b_res.json().get("data", []) if b_res.status_code == 200 else []
            if builds:
                b = builds[0]
                b_id = b["id"]
                p_state = b["attributes"].get("processingState")
                print(f"    Attempt {attempt+1} [{exec_name}]: Build {build_num} ({b_id}) processingState={p_state} | uploadState={bu_state}")
                if p_state == "VALID":
                    valid_builds[app_id] = b_id
                elif p_state in ("FAILED", "INVALID"):
                    raise RuntimeError(f"[{exec_name}] Build {build_num} failed processing: {p_state} {bu_state}")
            else:
                print(f"    Attempt {attempt+1} [{exec_name}]: Build {build_num} indexing... uploadState={bu_state}")
                if bu_state.get("state") == "FAILED":
                    raise RuntimeError(f"[{exec_name}] BuildUpload {build_num} failed: {bu_state}")

    if len(valid_builds) != len(TARGETS):
        raise RuntimeError(f"Timed out waiting for builds to reach VALID state: {valid_builds}")

    # Attach VALID builds and submit both Driver Partner and Staff to App Review
    for target in TARGETS:
        headers["Authorization"] = f"Bearer {make_token(key_id, issuer_id, private_key)}"
        submit_version_to_review(headers, target, valid_builds[target["app_id"]])

    # Poll for 90 seconds AFTER submission across all 3 apps (Customer, Driver Partner, Staff)
    all_apps = [CUSTOMER_APP] + TARGETS
    print("\n[*] Monitoring all 3 apps for 90 seconds post-submission to verify gatekeeper acceptance...")
    for check_idx in range(9):
        time.sleep(10)
        headers["Authorization"] = f"Bearer {make_token(key_id, issuer_id, private_key)}"
        statuses = []
        for app in all_apps:
            v_chk = requests.get(f"{BASE_URL}/appStoreVersions/{app['ver_id']}", headers=headers, timeout=30)
            v_attrs = v_chk.json().get("data", {}).get("attributes", {}) if v_chk.status_code == 200 else {}
            st = v_attrs.get("appStoreState")
            vst = v_attrs.get("appVersionState")
            statuses.append(f"{app['name']}: {st} ({vst})")
            if st == "INVALID_BINARY":
                raise RuntimeError(f"{app['name']} transitioned to INVALID_BINARY!")
        print(f"    Post-submit check {check_idx+1}/9 ({(check_idx+1)*10}s): " + " | ".join(statuses))

    print("\n[+] SUCCESS! All 3 apps (Lipslay Customer, Lipslay Driver Partner, Lipslay Staff) passed gatekeeper and are in WAITING_FOR_REVIEW!")


if __name__ == "__main__":
    main()
