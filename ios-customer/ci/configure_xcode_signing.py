#!/usr/bin/env python3
import sys

team_id = sys.argv[1]
profile_uuid = sys.argv[2]
bundle_id = sys.argv[3] if len(sys.argv) > 3 else "com.lipslay.Customerapp"

with open("project.yml", "r") as f:
    yml = f.read()

yml = yml.replace("PRODUCT_BUNDLE_IDENTIFIER: com.lipslay.Customerapp", f"PRODUCT_BUNDLE_IDENTIFIER: {bundle_id}")
yml = yml.replace("PRODUCT_BUNDLE_IDENTIFIER: com.lipslay.customerapp", f"PRODUCT_BUNDLE_IDENTIFIER: {bundle_id}")

signing_block = (
    "        GENERATE_INFOPLIST_FILE: NO\n"
    f'        DEVELOPMENT_TEAM: "{team_id}"\n'
    "        CODE_SIGN_STYLE: Manual\n"
    '        CODE_SIGN_IDENTITY: "Apple Distribution"\n'
    f'        PROVISIONING_PROFILE_SPECIFIER: "{profile_uuid}"\n'
)

if "PROVISIONING_PROFILE_SPECIFIER" not in yml:
    yml = yml.replace("        GENERATE_INFOPLIST_FILE: NO\n", signing_block)

with open("project.yml", "w") as f:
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

with open("build/signing/ExportOptions.plist", "w") as f:
    f.write(export_plist)

print(f"Configured project.yml and ExportOptions.plist for Bundle {bundle_id} / Team {team_id} / Profile {profile_uuid}")
