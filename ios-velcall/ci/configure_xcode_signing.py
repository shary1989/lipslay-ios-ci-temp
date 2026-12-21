#!/usr/bin/env python3
import re
import sys

team_id = sys.argv[1]
profile_uuid = sys.argv[2]
bundle_id = sys.argv[3] if len(sys.argv) > 3 else "com.velcall.app"

with open("project.yml", "r", encoding="utf-8") as f:
    yml = f.read()

yml = re.sub(r"PRODUCT_BUNDLE_IDENTIFIER:\s*\S+", f"PRODUCT_BUNDLE_IDENTIFIER: {bundle_id}", yml)
yml = re.sub(r'DEVELOPMENT_TEAM:\s*"?[^"\n]+"?', f'DEVELOPMENT_TEAM: "{team_id}"', yml)
yml = re.sub(r"CODE_SIGN_STYLE:\s*\S+", "CODE_SIGN_STYLE: Manual", yml)

if "PROVISIONING_PROFILE_SPECIFIER" not in yml:
    yml = yml.replace(
        "CODE_SIGN_STYLE: Manual\n",
        'CODE_SIGN_STYLE: Manual\n        CODE_SIGN_IDENTITY: "Apple Distribution"\n'
        f'        PROVISIONING_PROFILE_SPECIFIER: "{profile_uuid}"\n',
    )

with open("project.yml", "w", encoding="utf-8") as f:
    f.write(yml)

export_plist = f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>app-store-connect</string>
    <key>teamID</key>
    <string>{team_id}</string>
    <key>signingStyle</key>
    <string>manual</string>
    <key>provisioningProfiles</key>
    <dict>
        <key>{bundle_id}</key>
        <string>{profile_uuid}</string>
    </dict>
</dict>
</plist>
"""

with open("build/signing/ExportOptions.plist", "w", encoding="utf-8") as f:
    f.write(export_plist)

print(f"Configured project.yml and ExportOptions.plist for Bundle {bundle_id} / Team {team_id} / Profile {profile_uuid}")
