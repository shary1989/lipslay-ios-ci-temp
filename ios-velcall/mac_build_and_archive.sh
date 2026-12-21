#!/usr/bin/env bash
set -euo pipefail

# VelCall V4 Atelier Luxury — End-to-End Mac Setup, Simulator Compile & Release Archive Script
REPO_DIR="${1:-$HOME/velcall-ios}"
BRANCH="velcall-ios"

echo "=== PART 1 — Authorize Windows Dev PC SSH Key ==="
mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
WIN_KEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBNtUMmJj3jdLpBgFm1h9MO+B9q3cQbBhj/Hmpq3bpZT lipslay-hetzner-deploy"
touch "$HOME/.ssh/authorized_keys"
grep -qxF "$WIN_KEY" "$HOME/.ssh/authorized_keys" || echo "$WIN_KEY" >> "$HOME/.ssh/authorized_keys"
chmod 600 "$HOME/.ssh/authorized_keys"
echo "MAC_SSH=$(whoami)@$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || hostname)"

echo "=== PART 2 — Sync branch $BRANCH ==="
if [ ! -d "$REPO_DIR/.git" ]; then
  git clone -b "$BRANCH" --single-branch https://github.com/shary1989/lipslay.git "$REPO_DIR"
else
  cd "$REPO_DIR"
  git fetch origin "$BRANCH"
  git checkout "$BRANCH"
  git pull origin "$BRANCH"
fi

cd "$REPO_DIR/ios-velcall"

echo "=== PART 3 — Generate VelCall.xcodeproj & Verify iOS Simulator Compile ==="
if ! command -v xcodegen >/dev/null 2>&1; then
  brew install xcodegen
fi
xcodegen generate

SIM_DEST="generic/platform=iOS Simulator"
if xcrun simctl list devices available | grep -q "iPhone 16 ("; then
  SIM_DEST="platform=iOS Simulator,name=iPhone 16"
fi

xcodebuild \
  -project VelCall.xcodeproj \
  -scheme VelCall \
  -configuration Debug \
  -destination "$SIM_DEST" \
  CODE_SIGNING_ALLOWED=NO \
  build

echo "=== PART 4 — Signing Check & Release Archive ==="
security find-identity -v -p codesigning || true
mkdir -p "$REPO_DIR/build"
if xcodebuild \
  -project VelCall.xcodeproj \
  -scheme VelCall \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$REPO_DIR/build/VelCall.xcarchive" \
  -allowProvisioningUpdates \
  archive; then
  echo "=== ARCHIVE SUCCEEDED: $REPO_DIR/build/VelCall.xcarchive ==="
  open "$REPO_DIR/build/VelCall.xcarchive" || true
else
  echo "=== Simulator build SUCCEEDED. Open VelCall.xcodeproj in Xcode to sign in with your Apple ID (Team SP8QUJCL7L) and click Product -> Archive ==="
  open VelCall.xcodeproj || true
fi
