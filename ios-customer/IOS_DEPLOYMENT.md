# Lipslay iOS Customer App — Deployment Guide

This guide takes the `ios-customer` SwiftUI project from a fresh clone on macOS to
a running, push-enabled, call-capable build on an iPhone.

> The project lives at `ios-customer/LipslayCustomer.xcodeproj`. All Swift sources
> live under `ios-customer/LipslayCustomer/` (a filesystem-synchronized group, so
> Xcode auto-discovers every `.swift` file — no manual target membership needed).

---

## 1. Prerequisites

- macOS 14+ with **Xcode 16.0** or newer (the project uses `objectVersion = 77` +
  filesystem-synchronized groups).
- An **Apple Developer Program** account (required for push/APNs/VoIP and device installs).
- Network access to GitHub (SPM resolves Firebase, Stripe and GoogleSignIn).

## 2. Dependencies — Swift Package Manager (no CocoaPods required)

Dependencies are declared as `XCRemoteSwiftPackageReference` entries inside the
`.xcodeproj`, so Xcode resolves them automatically on first open:

| Package | Repo | Minimum | Used for |
|---|---|---|---|
| Firebase iOS SDK | `firebase/firebase-ios-sdk` | 11.0.0 | `FirebaseMessaging`, `FirebaseCrashlytics` |
| Stripe iOS | `stripe/stripe-ios` | 23.0.0 | `PaymentSheet` live wallet top-up |
| GoogleSignIn iOS | `google/GoogleSignIn-iOS` | 7.1.0 | Google OAuth login |

1. Open `ios-customer/LipslayCustomer.xcodeproj`.
2. Wait for **“Resolving Package Graph”** to finish (first resolve downloads the SDKs).
3. If Xcode prompts to trust/open, accept.

> **CocoaPods (optional, not needed):** this project intentionally uses SPM so there
> is no `Podfile`. If your team standardizes on CocoaPods, add a `Podfile` with
> `Firebase/Messaging`, `Firebase/Crashlytics`, `Stripe` and `GoogleSignIn`, and
> remove the four `XCSwiftPackageProductDependency` entries from `project.pbxproj`.

## 3. Firebase — `GoogleService-Info.plist`

1. Go to the **Firebase Console** → your Lipslay project (`lipslay-a2d40`) → **Project settings**.
2. **Add app → iOS**, and enter the bundle ID `com.lipslay.customerapp`.
3. Download **`GoogleService-Info.plist`**.
4. Place it at exactly:
   ```
   ios-customer/LipslayCustomer/GoogleService-Info.plist
   ```
   (It must live **inside** the synchronized `LipslayCustomer/` folder so Xcode bundles
   it into the app. A template with the required keys is at `ios-customer/Support/GoogleService-Info.plist.example`.)

The file is git-ignored (`ios-customer/.gitignore`), so each developer/Mac fetches
their own copy.

## 4. Apple Developer Portal — App ID, Certificates, APNs & VoIP

### 4.1 App ID

1. **Certificates, Identifiers & Profiles → Identifiers → +**.
2. Select **App IDs**, type **App**, and use:
   - **Bundle ID:** `com.lipslay.customerapp` (must match `PRODUCT_BUNDLE_IDENTIFIER` in `project.pbxproj`).
3. Enable these capabilities:
   - **Push Notifications** (required for APNs/FCM).
   - **Background Modes** → tick **Voice over IP** and **Remote notifications**.

### 4.2 APNs Auth Key (`.p8`) — for Firebase + VoIP pushes

1. **Keys → + → Apple Push Notifications service (APNs)**.
2. Download the `.p8` key **once** and note the **Key ID** and your **Team ID**.
3. In the **Firebase Console → Project settings → Cloud Messaging**, upload this `.p8`
   key, set the Key ID and Team ID. This lets FCM talk to APNs.
4. Keep the same `.p8` (and Key ID) for the **VoIP certificate** used by PushKit.

### 4.3 VoIP push certificate (for native ringing when killed)

iOS rings for incoming calls in the background/killed state via **PushKit VoIP pushes**:

1. **Identifiers → your App ID → Push Notifications → Configure**.
2. Create **Development** and **Production** VoIP push certificates.
3. The backend must send VoIP pushes to topic **`com.lipslay.customerapp.voip`** with
   payload `{"call_id": ..., "caller_name": ..., "video": 0|1, "chat_uuid": ...}`.
   The iOS app maps this to CallKit via `PushKitRegistry`.

### 4.4 Signing

1. In Xcode, select the **LipslayCustomer** target → **Signing & Capabilities**.
2. Check **Automatically manage signing**, pick your **Team**.
3. Confirm the **aps-environment** entitlement is present (declared in
   `LipslayCustomer/LipslayCustomer.entitlements`; switch its value to `production`
   for App Store / TestFlight builds).

## 5. Google Sign-In — iOS OAuth Client ID

The Android app uses a **Web/Android** client ID. iOS **must** use a dedicated
**iOS** client ID:

1. **Google Cloud Console → APIs & Services → Credentials → Create credentials →
   OAuth client ID → Application type: iOS**.
2. Enter bundle ID `com.lipslay.customerapp`.
3. Copy the generated `….apps.googleusercontent.com` value and set it in:
   - `ios-customer/LipslayCustomer/Config/AppConfig.swift` → `googleIOSClientID`
   - `ios-customer/LipslayCustomer/Info.plist` → `GIDClientID` and the
     `com.googleusercontent.apps.<CLIENT_ID>` URL scheme.
4. Ensure the Lipslay **backend** accepts this iOS client ID as a valid Google
   `id_token` audience (alongside the existing Android/Web IDs).

## 6. Stripe (LIVE ONLY)

- The publishable key is returned **at runtime** by the backend (`pk` / `publishable_key`),
  so `StripeService` never hard-codes a key.
- Per Production Lock `LOCK-09`, **never** set `pk_test_` / `sk_test_` — Stripe is
  live-only unless the owner explicitly authorizes test mode.
- No additional iOS Stripe configuration is required beyond the SPM dependency.

## 7. Build & run

1. Plug in a physical iPhone (push/VoIP/CallKit do not work reliably on the simulator).
2. Select the **LipslayCustomer** scheme and your device.
3. Press **⌘R** to build and run.
4. On first launch, accept the notification permission so FCM registers the APNs token
   and POSTs `/device-token` (`device_type: "Customer App"`).

### Verification checklist

- [ ] `https://lipslay.ae/api/home` returns 200 and the Home screen renders categories.
- [ ] A legacy `http://…` media URL loads (the client upgrades it to `https://`).
- [ ] Google Sign-In returns an `id_token` and `POST /customerGoogleLogin` succeeds.
- [ ] Wallet top-up shows Stripe `PaymentSheet` and credits the balance.
- [ ] Categories with zero staff are hidden; out-of-area categories show “Coming Soon”.
- [ ] An incoming call rings natively (CallKit) even when the app is force-quit (VoIP push).
- [ ] A chat message push opens the correct thread.

---

## 8. Project layout (reference)

```
ios-customer/
├── IOS_DEPLOYMENT.md
├── .gitignore
├── LipslayCustomer.xcodeproj/
│   └── project.pbxproj
├── Support/
│   └── GoogleService-Info.plist.example
└── LipslayCustomer/
    ├── LipslayCustomerApp.swift        # @main + AppDelegate (Firebase/Google/Push/CallKit)
    ├── Info.plist / .entitlements
    ├── Assets.xcassets/                # AppIcon + AccentColor (coral #E11D48)
    ├── Config/AppConfig.swift          # API base, media origin, Pusher, Google iOS client ID
    ├── Core/
    │   ├── Theme/                      # DesignTokens (color/radius/type) + Theme
    │   ├── Networking/                 # ApiClient (http→https, bearer, retry), MediaURL, JSON
    │   ├── Storage/SessionStore.swift
    │   ├── Models/                     # Home/Wallet/Booking/AppConfig models
    │   └── Support/                    # Money, LocationService
    └── Features/
        ├── Root/                       # RootView + MainTabView + Onboarding
        ├── Auth/                       # LoginView + AuthViewModel + GoogleSignIn
        ├── Home/  Services/  Experts/  Chat/  Profile/
        ├── Wallet/                     # WalletView + StripeService + TopUpSheet
        ├── Booking/                    # BookingsView + ViewModel
        ├── Calls/                      # CallSession, CallCenter, CallKitProvider, PushKitRegistry
        └── Notifications/              # PushService (FCM) + DeepLinks
```

## 9. Production Lock notes carried over from Android

The iOS port preserves the same production-locked invariants:

- **Media**: absolute `http://` URLs are upgraded to `https://` (ATS parity with the
  Android OkHttp interceptor).
- **Calls**: single active call session, CoTURN ports `3479` / `8443` / `443` and the
  STUN/TURN defaults in `CallSession.swift`.
- **Stripe**: live-only (`LOCK-09`).
- **Google Sign-In**: iOS client ID only (`Phase 3.2`).
- **Push**: FCM registration posts `device_type = "Customer App"`; VoIP tokens post
  `device_type = "Customer App VoIP"`.

