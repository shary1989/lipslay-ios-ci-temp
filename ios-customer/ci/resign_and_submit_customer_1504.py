#!/usr/bin/env python3
"""
Re-packs LipslayCustomer v1.5.0 without NSUserTrackingUsageDescription (Build 1504),
re-signs it on Linux using rcodesign with a fresh Apple Distribution certificate & profile,
uploads it to App Store Connect via the native /v1/buildUploads API, waits for VALID processing,
attaches Build 1504 to Version 1.5.0, and submits Lipslay Customer (6477719247) to Apple App Review!
"""

import hashlib
import json
import os
import plistlib
import shutil
import subprocess
import sys
import time
import zipfile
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

    key_dir = os.path.expanduser("~/.appstoreconnect/private_keys")
    os.makedirs(key_dir, exist_ok=True)
    with open(os.path.join(key_dir, f"AuthKey_{key_id}.p8"), "w") as f:
        f.write(private_key + "\n")

    os.makedirs("build/signing", exist_ok=True)
    os.makedirs("build/repack", exist_ok=True)

    # 1. Generate key + CSR and provision fresh Apple Distribution cert & profile for LipslayCustomer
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
    subprocess.run(
        ["openssl", "x509", "-inform", "DER", "-in", "build/signing/dist.cer", "-out", "build/signing/dist.pem"],
        check=True,
    )
    # Download Apple WWDR G3 intermediate certificate so the CMS signature chain is complete
    wwdr_res = requests.get("https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer", timeout=30)
    wwdr_res.raise_for_status()
    with open("build/signing/AppleWWDRCAG3.cer", "wb") as f:
        f.write(wwdr_res.content)
    subprocess.run(
        ["openssl", "x509", "-inform", "DER", "-in", "build/signing/AppleWWDRCAG3.cer", "-out", "build/signing/AppleWWDRCAG3.pem"],
        check=True,
    )

    p12_cmd = [
        "openssl", "pkcs12", "-export", "-legacy",
        "-out", "build/signing/dist.p12",
        "-inkey", "build/signing/dist.key",
        "-in", "build/signing/dist.pem",
        "-certfile", "build/signing/AppleWWDRCAG3.pem",
        "-passout", "pass:ci_password",
    ]
    if subprocess.run(p12_cmd).returncode != 0:
        subprocess.run(
            [
                "openssl", "pkcs12", "-export",
                "-out", "build/signing/dist.p12",
                "-inkey", "build/signing/dist.key",
                "-in", "build/signing/dist.pem",
                "-certfile", "build/signing/AppleWWDRCAG3.pem",
                "-passout", "pass:ci_password",
            ],
            check=True,
        )

    # 2. Extract Entitlements from the newly provisioned mobileprovision
    cms_out = subprocess.check_output(
        ["openssl", "smime", "-inform", "DER", "-verify", "-noverify", "-in", "build/signing/LipslayCustomer.mobileprovision"],
        stderr=subprocess.DEVNULL,
    )
    prof_plist = plistlib.loads(cms_out)
    entitlements = prof_plist.get("Entitlements", {})
    with open("build/signing/entitlements.plist", "wb") as f:
        plistlib.dump(entitlements, f, fmt=plistlib.FMT_XML)
    print(f"[*] Extracted Entitlements keys: {list(entitlements.keys())}")

    # 3. Download LipslayCustomer-v1.5.0-signed.ipa from GitHub Release if not present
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

    # Unpack LipslayCustomer-v1.5.0-signed.ipa, remove NSUserTrackingUsageDescription, bump CFBundleVersion -> 1504
    repack_dir = "build/repack"
    if os.path.exists(repack_dir):
        shutil.rmtree(repack_dir)
    os.makedirs(repack_dir, exist_ok=True)

    with zipfile.ZipFile(ipa_in, "r") as zf:
        zf.extractall(repack_dir)

    app_dir = os.path.join(repack_dir, "Payload", "LipslayCustomer.app")
    info_plist_path = os.path.join(app_dir, "Info.plist")
    with open(info_plist_path, "rb") as f:
        info_data = plistlib.load(f)

    removed_key = info_data.pop("NSUserTrackingUsageDescription", None)
    info_data["CFBundleVersion"] = "1504"
    info_data["CFBundleShortVersionString"] = "1.5.0"

    with open(info_plist_path, "wb") as f:
        plistlib.dump(info_data, f, fmt=plistlib.FMT_BINARY)
    print(f"[*] Updated Info.plist: removed NSUserTrackingUsageDescription={removed_key!r}, CFBundleVersion=1504")

    # Replace embedded.mobileprovision with the newly generated profile
    shutil.copyfile(
        "build/signing/LipslayCustomer.mobileprovision",
        os.path.join(app_dir, "embedded.mobileprovision"),
    )

    # Restore executable permissions on main binary and any framework binaries
    main_bin = os.path.join(app_dir, "LipslayCustomer")
    if os.path.exists(main_bin):
        os.chmod(main_bin, 0o755)
    fw_dir = os.path.join(app_dir, "Frameworks")
    if os.path.exists(fw_dir):
        for root, _, files in os.walk(fw_dir):
            for fn in files:
                fp = os.path.join(root, fn)
                if not fn.endswith((".plist", ".nib", ".car", ".png", ".strings", ".momd")):
                    try:
                        os.chmod(fp, 0o755)
                    except Exception:
                        pass

    # 4. Re-sign LipslayCustomer.app using rcodesign
    # Note: Do NOT set any RCODESIGN_* env vars because rcodesign's figment config loader treats RCODESIGN_* as config keys!
    os.environ.pop("RCODESIGN_BIN", None)
    rcodesign_bin = os.environ.get("CODESIGN_TOOL_PATH", "/tmp/rcodesign-bin/rcodesign")

    # Combine key + cert + WWDR intermediate into a single PEM bundle for rcodesign
    with open("build/signing/combined.pem", "wb") as out_pem:
        for p in ("build/signing/dist.key", "build/signing/dist.pem", "build/signing/AppleWWDRCAG3.pem"):
            with open(p, "rb") as in_f:
                out_pem.write(in_f.read() + b"\n")

    sign_res = subprocess.run(
        [
            rcodesign_bin, "sign",
            "--pem-file", "build/signing/combined.pem",
            "--entitlements-xml-path", "build/signing/entitlements.plist",
            app_dir,
        ],
        capture_output=True,
        text=True,
    )
    if sign_res.returncode != 0:
        print(f"[*] rcodesign --pem-file output: {sign_res.stdout}\n{sign_res.stderr}")
        # Fallback to --p12-file
        sign_res2 = subprocess.run(
            [
                rcodesign_bin, "sign",
                "--p12-file", "build/signing/dist.p12",
                "--p12-password", "ci_password",
                "--entitlements-xml-path", "build/signing/entitlements.plist",
                app_dir,
            ],
            capture_output=True,
            text=True,
        )
        if sign_res2.returncode != 0:
            print(f"[!] rcodesign --p12-file output: {sign_res2.stdout}\n{sign_res2.stderr}")
            help_res = subprocess.run([rcodesign_bin, "sign", "--help"], capture_output=True, text=True)
            print(help_res.stdout)
            raise RuntimeError("rcodesign sign failed")
    print("[+] Successfully re-signed Payload/LipslayCustomer.app with rcodesign!")

    # 5. Zip back into build/LipslayCustomer-v1.5.0-b1504-signed.ipa
    ipa_out = "build/LipslayCustomer-v1.5.0-b1504-signed.ipa"
    if os.path.exists(ipa_out):
        os.remove(ipa_out)
    with zipfile.ZipFile(ipa_out, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for root, dirs, files in os.walk(repack_dir):
            for file in files:
                full_path = os.path.join(root, file)
                rel_path = os.path.relpath(full_path, repack_dir)
                zf.write(full_path, rel_path)

    with open(ipa_out, "rb") as f:
        ipa_bytes = f.read()
    file_size = len(ipa_bytes)
    md5_hex = hashlib.md5(ipa_bytes).hexdigest()
    sha256_hex = hashlib.sha256(ipa_bytes).hexdigest()
    print(f"[+] Packaged {ipa_out} ({file_size} bytes, sha256={sha256_hex[:16]}...)")

    # 6. Upload IPA via App Store Connect API (/v1/buildUploads & /v1/buildUploadFiles)
    app_id = "6477719247"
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
                    "cfBundleVersion": "1504",
                    "platform": "IOS",
                },
                "relationships": {
                    "app": {"data": {"type": "apps", "id": app_id}}
                },
            }
        },
    )
    print(f"[*] Create buildUpload response ({bu_res.status_code}): {bu_res.text[:400]}")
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
    print(f"[*] Create buildUploadFile response ({buf_res.status_code}): {buf_res.text[:400]}")
    if buf_res.status_code not in (200, 201):
        raise RuntimeError(f"buildUploadFiles failed: {buf_res.status_code} {buf_res.text}")

    buf_data = buf_res.json()["data"]
    buf_id = buf_data["id"]
    upload_ops = buf_data["attributes"].get("uploadOperations", [])
    print(f"[*] Uploading {len(upload_ops)} chunk(s) to Apple S3/accelerated storage...")

    for idx, op in enumerate(upload_ops, start=1):
        method = op["method"]
        url = op["url"]
        offset = op["offset"]
        length = op["length"]
        req_headers = {h["name"]: h["value"] for h in op.get("requestHeaders", [])}
        chunk = ipa_bytes[offset : offset + length]
        up_res = requests.request(method, url, headers=req_headers, data=chunk)
        print(f"    Chunk {idx}/{len(upload_ops)} ({length} bytes): HTTP {up_res.status_code}")
        if up_res.status_code not in (200, 201, 204):
            raise RuntimeError(f"Chunk upload failed: {up_res.status_code} {up_res.text[:200]}")

    commit_payload = {
        "data": {
            "type": "buildUploadFiles",
            "id": buf_id,
            "attributes": {
                "uploaded": True,
                "sourceFileChecksums": {
                    "file": {
                        "hash": sha256_hex,
                        "algorithm": "SHA_256",
                    }
                },
            },
        }
    }
    commit_res = requests.patch(f"{base_url}/buildUploadFiles/{buf_id}", headers=headers, json=commit_payload)
    if commit_res.status_code not in (200, 201):
        print(f"[*] Commit with sourceFileChecksums returned {commit_res.status_code}: {commit_res.text[:300]} — trying simple uploaded=True...")
        commit_res = requests.patch(
            f"{base_url}/buildUploadFiles/{buf_id}",
            headers=headers,
            json={"data": {"type": "buildUploadFiles", "id": buf_id, "attributes": {"uploaded": True}}},
        )
    print(f"[+] Committed buildUploadFile {buf_id}: HTTP {commit_res.status_code}")

    # 7. Poll for Build 1504 to become VALID, clear export compliance, attach to Version 1.5.0, and Submit for Review!
    print("[*] Waiting for Apple to process Build 1504 into VALID state...")
    build_1504_id = None
    for attempt in range(24):
        headers["Authorization"] = f"Bearer {make_token(key_id, issuer_id, private_key)}"
        r = requests.get(
            f"{base_url}/builds",
            headers=headers,
            params={"filter[app]": app_id, "filter[version]": "1504", "limit": 5},
        )
        if r.status_code == 200:
            data = r.json().get("data", [])
            if data:
                b = data[0]
                bid = b["id"]
                state = b["attributes"].get("processingState", "")
                enc = b["attributes"].get("usesNonExemptEncryption")
                print(f"    Attempt {attempt+1}: Build 1504 id={bid}, state={state}, usesNonExemptEncryption={enc}")
                if enc is not False:
                    requests.patch(
                        f"{base_url}/builds/{bid}",
                        headers=headers,
                        json={"data": {"type": "builds", "id": bid, "attributes": {"usesNonExemptEncryption": False}}},
                    )
                if state == "VALID":
                    build_1504_id = bid
                    break
            else:
                # Also check buildUploads state
                bu_chk = requests.get(f"{base_url}/buildUploads/{bu_id}", headers=headers)
                print(f"    Attempt {attempt+1}: Build 1504 not listed in /builds yet (buildUpload state: {bu_chk.text[:250]})")
        time.sleep(15)

    if build_1504_id:
        ver_id = "05d58ede-5bac-48e1-aa47-5af366ef747d"
        ab_res = requests.patch(
            f"{base_url}/appStoreVersions/{ver_id}/relationships/build",
            headers=headers,
            json={"data": {"type": "builds", "id": build_1504_id}},
        )
        print(f"[+] Attached Build 1504 ({build_1504_id}) to App Store Version 1.5.0: HTTP {ab_res.status_code}")

        # Submit to App Review!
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
            print(f"[*] Add Lipslay Customer 1.5.0 to reviewSubmission ({item_post.status_code}): {item_post.text[:400]}")
            if item_post.status_code in (200, 201):
                sub_patch = requests.patch(
                    f"{base_url}/reviewSubmissions/{sub_id}",
                    headers=headers,
                    json={"data": {"type": "reviewSubmissions", "id": sub_id, "attributes": {"submitted": True}}},
                )
                print(f"[+] SUBMITTED LIPSLAY CUSTOMER 1.5.0 TO APPLE APP REVIEW ({sub_patch.status_code}): {sub_patch.text[:400]}")


if __name__ == "__main__":
    main()
