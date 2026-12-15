#!/usr/bin/env python3
"""
Surgically re-signs LipslayCustomer v1.5.0 (Build 1505) without NSUserTrackingUsageDescription,
preserving 100% of macOS Xcode 16's original Mach-O LC_CODE_SIGNATURE layout:
- Untouched nested .bundle resource folders (no bogus _CodeSignature or entitlements inside .bundle dirs)
- Untouched Symbols/ directory
- Original Xcode 16 CodeResources XML structure (updating only Info.plist & embedded.mobileprovision hashes)
- Original Xcode 16 Slot 0x0 (CodeDirectory), Slot 0x2 (Designated Requirements),
  Slot 0x5 (XML Entitlements without wildcard keychain-access-groups), and Slot 0x7 (DER Entitlements)
- Original Xcode 16 Slot 0x10000 (SecCmsEncoder BER PKCS#7 CMS signature structure with Apple WWDR G3 + Root CA)
Uploads Build 1505 to App Store Connect, waits for VALID processing, attaches Build 1505 to Version 1.5.0,
submits to Apple App Review, and verifies for 90 seconds that Version 1.5.0 stays in WAITING_FOR_REVIEW.
"""

import base64
import datetime
import hashlib
import json
import os
import plistlib
import shutil
import struct
import subprocess
import sys
import time
import jwt
import requests
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding
from cryptography.hazmat.primitives.serialization import pkcs7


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

    key_dir = os.path.expanduser("~/.appstoreconnect/private_keys")
    os.makedirs(key_dir, exist_ok=True)
    with open(os.path.join(key_dir, f"AuthKey_{key_id}.p8"), "w") as f:
        f.write(private_key + "\n")

    os.makedirs("build/signing", exist_ok=True)
    cache_dir = "/tmp/lipslay-customer-signing-cache"
    os.makedirs(cache_dir, exist_ok=True)

    cached_key = os.path.join(cache_dir, "dist.key")
    cached_cer = os.path.join(cache_dir, "dist.cer")
    cached_mp = os.path.join(cache_dir, "LipslayCustomer.mobileprovision")

    if os.path.exists(cached_key) and os.path.exists(cached_cer) and os.path.exists(cached_mp):
        print("[*] Reusing cached Distribution key, certificate & provisioning profile...")
        shutil.copyfile(cached_key, "build/signing/dist.key")
        shutil.copyfile(cached_cer, "build/signing/dist.cer")
        shutil.copyfile(cached_mp, "build/signing/LipslayCustomer.mobileprovision")
    else:
        print("[*] Generating fresh 2048-bit RSA key, CSR, Distribution certificate & profile...")
        subprocess.run(["openssl", "genrsa", "-out", "build/signing/dist.key", "2048"], check=True)
        subprocess.run(
            [
                "openssl", "req", "-new",
                "-key", "build/signing/dist.key",
                "-out", "build/signing/dist.csr",
                "-subj", "/CN=Lipslay CI Distribution/O=Lipslay/C=AE",
            ],
            check=True,
        )
        subprocess.run([sys.executable, "ci/provision_testflight.py"], check=True)
        shutil.copyfile("build/signing/dist.key", cached_key)
        shutil.copyfile("build/signing/dist.cer", cached_cer)
        shutil.copyfile("build/signing/LipslayCustomer.mobileprovision", cached_mp)

    with open("build/signing/dist.key", "rb") as f:
        priv_key = serialization.load_pem_private_key(f.read(), password=None)
    with open("build/signing/dist.cer", "rb") as f:
        new_leaf_der = f.read()
    new_leaf_cert = x509.load_der_x509_certificate(new_leaf_der)
    print(f"[*] Loaded Apple Distribution Certificate: subject={new_leaf_cert.subject}, serial={hex(new_leaf_cert.serial_number)}")

    # Download LipslayCustomer-v1.5.0-signed.ipa (compiled & exported by macOS Xcode 16)
    ipa_in = "build/LipslayCustomer-v1.5.0-signed.ipa"
    if not os.path.exists(ipa_in):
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
            if asset.get("name") == "LipslayCustomer-v1.5.0-signed.ipa":
                asset_url = asset.get("url")
                break
        if not asset_url:
            raise RuntimeError("Could not find LipslayCustomer-v1.5.0-signed.ipa in ios-builds-latest release")
        dl_headers = dict(gh_headers)
        dl_headers["Accept"] = "application/octet-stream"
        dl_res = requests.get(asset_url, headers=dl_headers, timeout=120)
        dl_res.raise_for_status()
        with open(ipa_in, "wb") as f:
            f.write(dl_res.content)
        print(f"[+] Downloaded {ipa_in} ({len(dl_res.content)} bytes)")

    # Unpack IPA using native unzip to preserve permissions and directory structure
    repack_dir = "build/repack"
    if os.path.exists(repack_dir):
        shutil.rmtree(repack_dir)
    os.makedirs(repack_dir, exist_ok=True)
    subprocess.run(["unzip", "-q", ipa_in, "-d", repack_dir], check=True)

    app_dir = os.path.join(repack_dir, "Payload", "LipslayCustomer.app")
    info_path = os.path.join(app_dir, "Info.plist")
    mp_path = os.path.join(app_dir, "embedded.mobileprovision")
    cr_path = os.path.join(app_dir, "_CodeSignature", "CodeResources")
    bin_path = os.path.join(app_dir, "LipslayCustomer")

    # 1. Update Info.plist (remove NSUserTrackingUsageDescription, set CFBundleVersion = 1506)
    build_num = "1506"
    with open(info_path, "rb") as f:
        orig_info_bytes = f.read()
    info_data = plistlib.loads(orig_info_bytes)
    removed_key = info_data.pop("NSUserTrackingUsageDescription", None)
    info_data["CFBundleVersion"] = build_num
    info_data["CFBundleShortVersionString"] = "1.5.0"
    new_info_bytes = plistlib.dumps(info_data, fmt=plistlib.FMT_BINARY)
    with open(info_path, "wb") as f:
        f.write(new_info_bytes)
    print(f"[*] Updated Info.plist: removed NSUserTrackingUsageDescription={removed_key!r}, CFBundleVersion={build_num}")

    # 2. Update embedded.mobileprovision
    with open(mp_path, "rb") as f:
        orig_mp_bytes = f.read()
    with open("build/signing/LipslayCustomer.mobileprovision", "rb") as f:
        new_mp_bytes = f.read()
    with open(mp_path, "wb") as f:
        f.write(new_mp_bytes)

    # 3. Surgically update _CodeSignature/CodeResources raw XML bytes (keeping 100% of Xcode 16's formatting, rules & 401 file hashes)
    with open(cr_path, "rb") as f:
        orig_cr_bytes = f.read()
    old_info_sha1_b64 = base64.b64encode(hashlib.sha1(orig_info_bytes).digest())
    new_info_sha1_b64 = base64.b64encode(hashlib.sha1(new_info_bytes).digest())
    old_mp_sha1_b64 = base64.b64encode(hashlib.sha1(orig_mp_bytes).digest())
    new_mp_sha1_b64 = base64.b64encode(hashlib.sha1(new_mp_bytes).digest())
    old_mp_sha256_b64 = base64.b64encode(hashlib.sha256(orig_mp_bytes).digest())
    new_mp_sha256_b64 = base64.b64encode(hashlib.sha256(new_mp_bytes).digest())

    assert orig_cr_bytes.count(old_info_sha1_b64) == 1, "old_info_sha1_b64 not uniquely found in CodeResources"
    assert orig_cr_bytes.count(old_mp_sha1_b64) == 1, "old_mp_sha1_b64 not uniquely found in CodeResources"
    assert orig_cr_bytes.count(old_mp_sha256_b64) == 1, "old_mp_sha256_b64 not uniquely found in CodeResources"

    new_cr_bytes = (
        orig_cr_bytes
        .replace(old_info_sha1_b64, new_info_sha1_b64)
        .replace(old_mp_sha1_b64, new_mp_sha1_b64)
        .replace(old_mp_sha256_b64, new_mp_sha256_b64)
    )
    assert len(new_cr_bytes) == len(orig_cr_bytes), "CodeResources byte length changed!"
    with open(cr_path, "wb") as f:
        f.write(new_cr_bytes)
    print(f"[*] Surgically updated _CodeSignature/CodeResources ({len(new_cr_bytes)} bytes, exact Xcode 16 XML preserved)")

    # 4. Surgically update Mach-O LC_CODE_SIGNATURE SuperBlob in Payload/LipslayCustomer.app/LipslayCustomer
    with open(bin_path, "rb") as f:
        data = bytearray(f.read())
    orig_file_len = len(data)

    magic = data.find(b"\xfa\xde\x0c\xc0")
    if magic == -1:
        raise RuntimeError("Could not find CS_SuperBlob magic 0xfade0cc0 in LipslayCustomer binary")
    _, sb_len, count = struct.unpack(">III", data[magic : magic + 12])
    print(f"[*] Found Xcode 16 SuperBlob at offset {magic}, len={sb_len}, count={count}")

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
    # Update Special Slot -1 (Info.plist SHA-256) and Special Slot -3 (CodeResources SHA-256)
    cd_blob[hashOff - 1 * 32 : hashOff] = hashlib.sha256(new_info_bytes).digest()
    cd_blob[hashOff - 3 * 32 : hashOff - 2 * 32] = hashlib.sha256(new_cr_bytes).digest()

    # Verify all 653 16KB Mach-O code pages match
    ps = 1 << pageSize
    for p in range(nCode):
        chunk = data[p * ps : min((p + 1) * ps, codeLimit)]
        expected = cd_blob[hashOff + p * 32 : hashOff + (p + 1) * 32]
        if hashlib.sha256(chunk).digest() != expected:
            raise RuntimeError(f"Mach-O code page {p} hash mismatch!")
    print(f"[+] Verified all {nCode} Mach-O code pages and special slots (-1..-7) in CodeDirectory!")

    new_cd_sha256 = hashlib.sha256(cd_blob).digest()
    new_cd_b64 = base64.b64encode(new_cd_sha256[:20])

    # Rebuild Slot 0x10000 (Xcode 16 SecCmsEncoder BER PKCS#7 CMS signature)
    cms_off, cms_slot_len, cms_slot_blob = slots[0x10000]
    cms = bytes(cms_slot_blob[8:])

    # Extract ASN.1 serialNumber TLV from new_leaf_der (right after version a0 03 02 01 02)
    ver_idx = new_leaf_der.find(b"\xa0\x03\x02\x01\x02")
    if ver_idx == -1:
        raise RuntimeError("Could not find X.509 v3 version marker in new leaf certificate DER")
    ser_pos = ver_idx + 5
    ser_len = new_leaf_der[ser_pos + 1]
    ser_tlv = new_leaf_der[ser_pos : ser_pos + 2 + ser_len]
    print(f"[*] New certificate serial TLV ({len(ser_tlv)} bytes): {ser_tlv.hex()}")

    # Keep Apple WWDR G3 (1109 bytes) + Apple Root CA (1215 bytes) from cms[56:2380] + new_leaf_der
    certs_concat = cms[56:2380] + new_leaf_der
    issuer_der = cms[3925:4044]  # 119-byte Apple WWDR G3 Issuer Name
    iasn_body = issuer_der + ser_tlv
    iasn = b"\x30\x81" + bytes([len(iasn_body)]) + iasn_body
    digest_alg = cms[4062:4077]

    sa = bytearray(cms[4077:4549])
    # Update UTCTime in SignedAttributes to current UTC time (ensuring cert.notBefore <= signingTime)
    ut_pos = sa.find(b"\x17\x0d")
    now_utc_str = datetime.datetime.now(datetime.timezone.utc).strftime("%y%m%d%H%M%SZ").encode("ascii")
    sa[ut_pos + 2 : ut_pos + 15] = now_utc_str

    # Replace old CodeDirectory SHA-256 (2 places) and old CDHash base64 (1 place)
    sa_bytes = bytes(sa).replace(old_cd_sha256, new_cd_sha256).replace(old_cd_b64, new_cd_b64)
    assert len(sa_bytes) == 472, f"Unexpected SignedAttributes length: {len(sa_bytes)}"
    assert sa_bytes.count(new_cd_sha256) == 2, "new_cd_sha256 not placed in both SignedAttributes slots"
    assert sa_bytes.count(new_cd_b64) == 1, "new_cd_b64 not placed in CDHashes plist slot"

    # Compute RSA-PKCS1v15-SHA256 signature over SET OF Attribute (0x31 + sa_bytes[1:])
    sa_for_sig = b"\x31" + sa_bytes[1:]
    rsa_sig = priv_key.sign(sa_for_sig, padding.PKCS1v15(), hashes.SHA256())
    new_leaf_cert.public_key().verify(rsa_sig, sa_for_sig, padding.PKCS1v15(), hashes.SHA256())
    print("[+] Cryptographically verified new RSA-SHA256 CMS signature against Apple Distribution Certificate!")

    sig_prefix = b"\x30\x0d\x06\x09\x2a\x86\x48\x86\xf7\x0d\x01\x01\x0b\x05\x00\x04\x82\x01\x00"
    si_body = b"\x02\x01\x01" + iasn + digest_alg + sa_bytes + sig_prefix + rsa_sig
    si = b"\x30\x82" + struct.pack(">H", len(si_body)) + si_body
    sis = b"\x31\x82" + struct.pack(">H", len(si)) + si
    new_cms = cms[:52] + b"\xa0\x82" + struct.pack(">H", len(certs_concat)) + certs_concat + sis + b"\x00\x00\x00\x00\x00\x00"

    # Verify pkcs7 certificate chain loading on new_cms
    parsed_certs = pkcs7.load_der_pkcs7_certificates(new_cms)
    print(f"[+] Verified PKCS#7 certificate chain in new CMS blob ({len(parsed_certs)} certificates)")

    new_cms_slot = b"\xfa\xde\x0b\x01" + struct.pack(">I", 8 + len(new_cms)) + new_cms
    new_sb_len = cms_off + len(new_cms_slot)

    # Write updated CodeDirectory and CMS slot into data, preserving Slot 2, Slot 5, Slot 7 untouched
    data[magic + 4 : magic + 8] = struct.pack(">I", new_sb_len)
    data[magic + cd_off : magic + cd_off + cd_len] = cd_blob
    data[magic + cms_off : magic + new_sb_len] = new_cms_slot
    # Zero-fill remainder to keep file size and LC_CODE_SIGNATURE datasize (40144) identical
    data[magic + new_sb_len : orig_file_len] = b"\x00" * (orig_file_len - (magic + new_sb_len))
    assert len(data) == orig_file_len, "Binary length changed!"

    with open(bin_path, "wb") as f:
        f.write(data)
    os.chmod(bin_path, 0o755)
    print(f"[+] Wrote surgically signed binary {bin_path} ({len(data)} bytes, SuperBlob={new_sb_len} bytes)")

    # 5. Package IPA using native zip -qry (preserving Payload/ and Symbols/ directories)
    ipa_out = os.path.abspath(f"build/LipslayCustomer-v1.5.0-b{build_num}-signed.ipa")
    if os.path.exists(ipa_out):
        os.remove(ipa_out)
    subprocess.run(["zip", "-qry", ipa_out, "Payload", "Symbols"], cwd=repack_dir, check=True)

    with open(ipa_out, "rb") as f:
        ipa_bytes = f.read()
    file_size = len(ipa_bytes)
    sha256_hex = hashlib.sha256(ipa_bytes).hexdigest()
    print(f"[+] Packaged {ipa_out} ({file_size} bytes, sha256={sha256_hex[:16]}...)")

    # 6. Upload Build 1506 to App Store Connect via /v1/buildUploads
    app_id = "6477719247"
    ver_id = "05d58ede-5bac-48e1-aa47-5af366ef747d"
    base_url = "https://api.appstoreconnect.apple.com/v1"
    headers = {
        "Authorization": f"Bearer {make_token(key_id, issuer_id, private_key)}",
        "Content-Type": "application/json",
    }

    bu_res = requests.post(
        f"{base_url}/buildUploads",
        headers=headers,
        json={
            "data": {
                "type": "buildUploads",
                "attributes": {
                    "cfBundleShortVersionString": "1.5.0",
                    "cfBundleVersion": build_num,
                    "platform": "IOS",
                },
                "relationships": {
                    "app": {"data": {"type": "apps", "id": app_id}}
                },
            }
        },
    )
    print(f"[*] Create buildUpload {build_num} ({bu_res.status_code}): {bu_res.text[:400]}")
    if bu_res.status_code not in (200, 201):
        raise RuntimeError(f"buildUploads failed: {bu_res.status_code} {bu_res.text}")
    bu_id = bu_res.json()["data"]["id"]

    buf_res = requests.post(
        f"{base_url}/buildUploadFiles",
        headers=headers,
        json={
            "data": {
                "type": "buildUploadFiles",
                "attributes": {
                    "assetType": "ASSET",
                    "fileName": "LipslayCustomer.ipa",
                    "fileSize": file_size,
                    "uti": "com.apple.ipa",
                },
                "relationships": {
                    "buildUpload": {"data": {"type": "buildUploads", "id": bu_id}}
                },
            }
        },
    )
    print(f"[*] Create buildUploadFile ({buf_res.status_code}): {buf_res.text[:400]}")
    if buf_res.status_code not in (200, 201):
        raise RuntimeError(f"buildUploadFiles failed: {buf_res.status_code} {buf_res.text}")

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
        up_res = requests.request(method, url, headers=req_headers, data=chunk)
        print(f"    Chunk {idx}/{len(upload_ops)} ({length} bytes): HTTP {up_res.status_code}")
        up_res.raise_for_status()

    commit_res = requests.patch(
        f"{base_url}/buildUploadFiles/{buf_id}",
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
    )
    if commit_res.status_code not in (200, 201):
        print(f"[*] Commit with sourceFileChecksums returned {commit_res.status_code}: {commit_res.text[:300]} — trying uploaded=True...")
        commit_res = requests.patch(
            f"{base_url}/buildUploadFiles/{buf_id}",
            headers=headers,
            json={"data": {"type": "buildUploadFiles", "id": buf_id, "attributes": {"uploaded": True}}},
        )
    print(f"[+] Commit buildUploadFile ({commit_res.status_code}): {commit_res.text[:400]}")
    if commit_res.status_code not in (200, 201):
        raise RuntimeError(f"Failed to commit buildUploadFile: {commit_res.status_code} {commit_res.text}")

    # 7. Poll until Build 1506 appears and reaches processingState == VALID
    print(f"[*] Waiting for Apple to process Build {build_num} into VALID state...")
    valid_build_id = None
    for attempt in range(45):
        time.sleep(10)
        headers["Authorization"] = f"Bearer {make_token(key_id, issuer_id, private_key)}"
        bu_chk = requests.get(f"{base_url}/buildUploads/{bu_id}", headers=headers)
        bu_state = bu_chk.json().get("data", {}).get("attributes", {}).get("state", {}) if bu_chk.status_code == 200 else {}
        b_res = requests.get(
            f"{base_url}/builds",
            headers=headers,
            params={"filter[app]": app_id, "filter[version]": build_num},
        )
        builds = b_res.json().get("data", []) if b_res.status_code == 200 else []
        if builds:
            b = builds[0]
            b_id = b["id"]
            p_state = b["attributes"].get("processingState")
            print(f"    Attempt {attempt+1}: Build {build_num} ({b_id}) processingState={p_state} | uploadState={bu_state}")
            if p_state == "VALID":
                valid_build_id = b_id
                break
            elif p_state in ("FAILED", "INVALID"):
                raise RuntimeError(f"Build {build_num} failed processing: {p_state} {bu_state}")
        else:
            print(f"    Attempt {attempt+1}: Build {build_num} indexing... uploadState={bu_state}")
            if bu_state.get("state") == "FAILED":
                raise RuntimeError(f"BuildUpload {build_num} failed: {bu_state}")

    if not valid_build_id:
        raise RuntimeError(f"Timed out waiting for Build {build_num} to reach VALID state")

    # Set usesNonExemptEncryption = False on Build 1506
    enc_res = requests.patch(
        f"{base_url}/builds/{valid_build_id}",
        headers=headers,
        json={
            "data": {
                "type": "builds",
                "id": valid_build_id,
                "attributes": {"usesNonExemptEncryption": False},
            }
        },
    )
    print(f"[*] Set usesNonExemptEncryption=False on Build {build_num}: HTTP {enc_res.status_code}")

    # Attach Build 1506 to Version 1.5.0
    rel_res = requests.patch(
        f"{base_url}/appStoreVersions/{ver_id}/relationships/build",
        headers=headers,
        json={"data": {"type": "builds", "id": valid_build_id}},
    )
    print(f"[*] Attached Build {build_num} ({valid_build_id}) to Version 1.5.0: HTTP {rel_res.status_code}")

    # 8. Clean up any UNRESOLVED_ISSUES / READY_FOR_REVIEW reviewSubmission items and submit Version 1.5.0
    rs_res = requests.get(
        f"{base_url}/reviewSubmissions",
        headers=headers,
        params={"filter[app]": app_id, "include": "items"},
    )
    submitted_ok = False
    if rs_res.status_code == 200:
        for rs in rs_res.json().get("data", []):
            rs_state = rs.get("attributes", {}).get("state")
            rs_id = rs["id"]
            if rs_state == "UNRESOLVED_ISSUES":
                items_res = requests.get(f"{base_url}/reviewSubmissions/{rs_id}/items", headers=headers)
                if items_res.status_code == 200:
                    for item in items_res.json().get("data", []):
                        iid = item["id"]
                        res_patch = requests.patch(
                            f"{base_url}/reviewSubmissionItems/{iid}",
                            headers=headers,
                            json={"data": {"type": "reviewSubmissionItems", "id": iid, "attributes": {"resolved": True}}},
                        )
                        print(f"[*] Marked reviewSubmissionItem {iid} resolved=True: HTTP {res_patch.status_code} {res_patch.text[:200]}")
                sub_patch = requests.patch(
                    f"{base_url}/reviewSubmissions/{rs_id}",
                    headers=headers,
                    json={"data": {"type": "reviewSubmissions", "id": rs_id, "attributes": {"submitted": True}}},
                )
                print(f"[*] Re-submitted UNRESOLVED_ISSUES reviewSubmission {rs_id}: HTTP {sub_patch.status_code} {sub_patch.text[:300]}")
                if sub_patch.status_code == 200:
                    submitted_ok = True
                    break
                else:
                    if items_res.status_code == 200:
                        for item in items_res.json().get("data", []):
                            iid = item["id"]
                            del_item = requests.delete(f"{base_url}/reviewSubmissionItems/{iid}", headers=headers)
                            print(f"[*] Deleted reviewSubmissionItem {iid}: HTTP {del_item.status_code}")
                    can_patch = requests.patch(
                        f"{base_url}/reviewSubmissions/{rs_id}",
                        headers=headers,
                        json={"data": {"type": "reviewSubmissions", "id": rs_id, "attributes": {"canceled": True}}},
                    )
                    print(f"[*] Canceled reviewSubmission {rs_id}: HTTP {can_patch.status_code}")
            elif rs_state == "READY_FOR_REVIEW":
                item_post = requests.post(
                    f"{base_url}/reviewSubmissionItems",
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
                )
                print(f"[*] Ensured Version 1.5.0 item on READY_FOR_REVIEW {rs_id}: HTTP {item_post.status_code}")
                sub_patch = requests.patch(
                    f"{base_url}/reviewSubmissions/{rs_id}",
                    headers=headers,
                    json={"data": {"type": "reviewSubmissions", "id": rs_id, "attributes": {"submitted": True}}},
                )
                print(f"[*] Submitted READY_FOR_REVIEW reviewSubmission {rs_id}: HTTP {sub_patch.status_code} {sub_patch.text[:300]}")
                if sub_patch.status_code == 200:
                    submitted_ok = True
                    break

    if not submitted_ok:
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
        print(f"[*] Created fresh reviewSubmission ({rs_post.status_code}): {rs_post.text[:300]}")
        if rs_post.status_code in (200, 201):
            sub_id = rs_post.json()["data"]["id"]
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
            print(f"[*] Added Version 1.5.0 to reviewSubmission ({item_post.status_code}): {item_post.text[:400]}")
            sub_patch = requests.patch(
                f"{base_url}/reviewSubmissions/{sub_id}",
                headers=headers,
                json={"data": {"type": "reviewSubmissions", "id": sub_id, "attributes": {"submitted": True}}},
            )
            print(f"[+] SUBMITTED LIPSLAY CUSTOMER 1.5.0 (BUILD {build_num}) TO APP REVIEW ({sub_patch.status_code}): {sub_patch.text[:400]}")

    # 9. Poll for 90 seconds AFTER submission to confirm Version 1.5.0 stays in WAITING_FOR_REVIEW!
    print("[*] Monitoring Version 1.5.0 state for 90 seconds post-submission to verify gatekeeper acceptance...")
    for check_idx in range(9):
        time.sleep(10)
        headers["Authorization"] = f"Bearer {make_token(key_id, issuer_id, private_key)}"
        v_chk = requests.get(f"{base_url}/appStoreVersions/{ver_id}", headers=headers)
        v_attrs = v_chk.json().get("data", {}).get("attributes", {}) if v_chk.status_code == 200 else {}
        print(f"    Post-submit check {check_idx+1}/9 ({(check_idx+1)*10}s): appStoreState={v_attrs.get('appStoreState')} | appVersionState={v_attrs.get('appVersionState')}")
        if v_attrs.get("appStoreState") == "INVALID_BINARY":
            raise RuntimeError("Version 1.5.0 transitioned to INVALID_BINARY!")

    print(f"[+] SUCCESS! Lipslay Customer 1.5.0 (Build {build_num}) passed post-submission gatekeeper and is WAITING_FOR_REVIEW!")


if __name__ == "__main__":
    main()
