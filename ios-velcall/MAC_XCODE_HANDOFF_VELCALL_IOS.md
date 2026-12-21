# VelCall iOS — Mac Xcode Build & App Store Live Handoff

## Repo & Branch
* **GitHub Repo:** `https://github.com/shary1989/lipslay.git`
* **Branch:** `velcall-ios`
* **Folder:** `ios-velcall/`
* **Bundle ID:** `com.velcall.app` (iOS 16.0+, Swift 5.10, SwiftUI)

## Included Features (100% Parity with VelCall V4 Web & Android)
* **VelCall V4 Atelier Luxury UI:** Glacier Pearl (Light) & Noir Titanium (Dark) — zero purple, zero WhatsApp green, zero-tail 20pt/6pt bubbles.
* **Single Shared S1 API (`https://velcall.com/api/`, `X-App-Brand: velcall`):**
  * Phone OTP Auth + `0ms` Instant Local Inbox Cache
  * Real-Time Chat, Reactions, Copy, Delete, & `131x` faster `v1/plus/fast-read`
  * Native `CryptoKit` E2EE Engine (P-256 ECDH + HKDF-SHA256 + AES-256-GCM + 60-digit Safety Number)
  * Native iOS `CNContactStore` Device Contacts Sync (`+971`/`00`/`05` normalization)
  * Audio/Video Call Initiation, Incoming Call Ringing, Accept/Decline & End
  * **VelCall Plus (50% Off · AED 9/mo)** Stripe Checkout + **Ghost & Stealth Privacy Toggles**

## One-Command Mac Setup & Build
Run on your MacBook:
```bash
git clone -b velcall-ios https://github.com/shary1989/lipslay.git ~/velcall-mac || (cd ~/velcall-mac && git fetch origin velcall-ios && git checkout velcall-ios && git pull origin velcall-ios)
cd ~/velcall-mac/ios-velcall
chmod +x mac_build_and_archive.sh
./mac_build_and_archive.sh ~/velcall-mac
```

## Go Live on TestFlight / App Store
1. Run `open ~/velcall-mac/ios-velcall/VelCall.xcodeproj`
2. In **Signing & Capabilities**: select your Apple Developer Team, confirm Bundle ID `com.velcall.app`, add **Push Notifications** capability.
3. Add a 1024×1024 PNG icon into `VelCall/Assets.xcassets/AppIcon.appiconset/`.
4. Click **Product → Archive → Distribute App → App Store Connect**!
