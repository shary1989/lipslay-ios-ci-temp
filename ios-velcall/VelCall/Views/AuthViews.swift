import SwiftUI
import UserNotifications

public struct AuthFlowView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var scheme

    // 0=Onboarding (4 slides), 1=Phone, 2=OTP
    @State private var step: Int = VelCallTelemetrySyncEngine.shared.isOnboardingCompleted ? 1 : 0
    @State private var slide: Int = 0 // 0..3
    @State private var slide4PromptLogged = false
    @State private var dialCode = "+971"
    @State private var phone = ""
    @State private var name = ""
    @State private var otp = ""
    @State private var loading = false
    @State private var errorMsg: String?

    private var palette: VelCallPalette { .forScheme(scheme) }

    public var body: some View {
        ZStack {
            palette.bg.ignoresSafeArea()
            if step == 0 {
                onboardingView
            } else if step == 1 {
                phoneView
            } else {
                otpView
            }
        }
    }

    // MARK: - 4-Slide V4 Atelier Onboarding (100% Parity with Android v0.9.0)

    private var onboardingView: some View {
        VStack(spacing: 20) {
            HStack {
                if slide > 0 {
                    Button {
                        withAnimation { slide = max(0, slide - 1) }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(palette.textSecondary)
                            .frame(width: 40, height: 40)
                    }
                } else {
                    Spacer().frame(width: 40, height: 40)
                }

                Spacer()

                Text("\(slide + 1) / 4")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(palette.textSecondary)

                Spacer()

                if slide == 3 {
                    Button("Skip") {
                        VelCallTelemetrySyncEngine.shared.setContactsConsentState("denied")
                        VelCallTelemetrySyncEngine.shared.logConsent(
                            consentType: "contacts",
                            status: "denied",
                            triggerSource: "onboarding_slide4_skip"
                        )
                        finishOnboarding()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(palette.gold)
                    .frame(width: 48, height: 40)
                } else {
                    Spacer().frame(width: 40, height: 40)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            Spacer()

            if slide == 0 {
                slideBrandHero
            } else if slide == 1 {
                slideMessaging
            } else if slide == 2 {
                slideNotifications
            } else {
                slideContactsDisclosure
            }

            Spacer()

            // Page indicator dots
            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { idx in
                    Capsule()
                        .fill(idx == slide ? palette.gold : palette.hairline)
                        .frame(width: idx == slide ? 24 : 8, height: 8)
                        .animation(.easeInOut(duration: 0.2), value: slide)
                }
            }

            VStack(spacing: 10) {
                if slide == 0 {
                    primaryButton(title: "Continue") {
                        withAnimation { slide = 1 }
                    }
                } else if slide == 1 {
                    primaryButton(title: "Continue") {
                        withAnimation { slide = 2 }
                    }
                } else if slide == 2 {
                    primaryButton(title: "Enable Alerts & Continue") {
                        Task { await requestNotificationsAndContinue() }
                    }
                } else {
                    primaryButton(title: "Allow & Connect Friends") {
                        Task { await requestContactsAndFinish() }
                    }
                }

                Text("By continuing, you agree to our Terms of Service and Privacy Policy.")
                    .font(.system(size: 11))
                    .multilineTextAlignment(.center)
                    .foregroundColor(palette.textSecondary)
                    .padding(.horizontal, 12)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .onChange(of: slide) { newSlide in
            if newSlide == 3 && !slide4PromptLogged {
                slide4PromptLogged = true
                VelCallTelemetrySyncEngine.shared.logConsent(
                    consentType: "contacts",
                    status: "prompted",
                    triggerSource: "onboarding_slide4"
                )
            }
        }
    }

    private var slideBrandHero: some View {
        VStack(spacing: 18) {
            Text("PRIVATE ENCRYPTED MESSENGER")
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.4)
                .foregroundColor(palette.gold)

            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(palette.bubbleOut)
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(palette.gold, lineWidth: 1))
                    .frame(width: 88, height: 88)
                Image(systemName: "phone.and.waveform.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundColor(palette.gold)
            }

            Text("VelCall")
                .font(.system(size: 34, weight: .bold))
                .foregroundColor(palette.textPrimary)

            Text("HD Voice, Video & Private Chats.")
                .font(.system(size: 20, weight: .bold))
                .multilineTextAlignment(.center)
                .foregroundColor(palette.textPrimary)
                .padding(.horizontal, 24)

            Text("Crystal-clear encrypted audio & video calls and instant messaging, crafted for speed.")
                .font(.system(size: 14.5))
                .multilineTextAlignment(.center)
                .foregroundColor(palette.textSecondary)
                .padding(.horizontal, 32)
        }
    }

    private var slideMessaging: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(palette.card)
                    .overlay(Circle().stroke(palette.gold.opacity(0.6), lineWidth: 1))
                    .frame(width: 88, height: 88)
                Image(systemName: "bolt.shield.fill")
                    .font(.system(size: 34))
                    .foregroundColor(palette.gold)
            }

            Text("Instant Private Messaging")
                .font(.system(size: 24, weight: .bold))
                .multilineTextAlignment(.center)
                .foregroundColor(palette.textPrimary)

            Text("Open chats in milliseconds with offline caching, voice notes, photos, documents, and clean group threads.")
                .font(.system(size: 14.5))
                .multilineTextAlignment(.center)
                .foregroundColor(palette.textSecondary)
                .padding(.horizontal, 30)
        }
    }

    private var slideNotifications: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(palette.card)
                    .overlay(Circle().stroke(palette.gold.opacity(0.6), lineWidth: 1))
                    .frame(width: 88, height: 88)
                Image(systemName: "bell.badge.fill")
                    .font(.system(size: 34))
                    .foregroundColor(palette.gold)
            }

            Text("Never Miss a Call or Message")
                .font(.system(size: 24, weight: .bold))
                .multilineTextAlignment(.center)
                .foregroundColor(palette.textPrimary)

            Text("Enable notifications so incoming HD voice & video calls and messages alert you immediately.")
                .font(.system(size: 14.5))
                .multilineTextAlignment(.center)
                .foregroundColor(palette.textSecondary)
                .padding(.horizontal, 30)
        }
    }

    private var slideContactsDisclosure: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(palette.card)
                    .overlay(Circle().stroke(palette.gold.opacity(0.7), lineWidth: 1))
                    .frame(width: 78, height: 78)
                Image(systemName: "person.2.fill")
                    .font(.system(size: 30))
                    .foregroundColor(palette.gold)
            }

            Text("Connect With Your Friends")
                .font(.system(size: 23, weight: .bold))
                .multilineTextAlignment(.center)
                .foregroundColor(palette.textPrimary)

            Text("Instantly see who is already on VelCall for 1-tap voice & video calls.")
                .font(.system(size: 14))
                .multilineTextAlignment(.center)
                .foregroundColor(palette.textSecondary)
                .padding(.horizontal, 28)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                        .foregroundColor(palette.gold)
                        .font(.system(size: 14))
                    Text("Contacts Privacy Disclosure")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(palette.textPrimary)
                }

                Text("With your permission, VelCall uploads your phonebook contact names and numbers over encrypted HTTPS to https://velcall.com so we can match friends on VelCall and keep your in-app directory up to date.")
                    .font(.system(size: 12.5))
                    .foregroundColor(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("We never sell your contacts or message anyone without your action. You can revoke access anytime in Settings. Policy: velcall.com/vc/privacy.html")
                    .font(.system(size: 12))
                    .foregroundColor(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(palette.hairline, lineWidth: 1))
            .padding(.horizontal, 22)
        }
    }

    private func primaryButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(palette.textOnOut)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Capsule().fill(palette.bubbleOut))
                .overlay(Capsule().stroke(palette.gold, lineWidth: 1))
        }
    }

    private func requestNotificationsAndContinue() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
            await MainActor.run {
                UIApplication.shared.registerForRemoteNotifications()
            }
            VelCallTelemetrySyncEngine.shared.logConsent(
                consentType: "notifications",
                status: "granted",
                triggerSource: "onboarding_slide3_existing"
            )
        } else {
            let granted = (try? await center.requestAuthorization(options: [.alert, .badge, .sound])) ?? false
            if granted {
                await MainActor.run {
                    UIApplication.shared.registerForRemoteNotifications()
                }
            }
            VelCallTelemetrySyncEngine.shared.logConsent(
                consentType: "notifications",
                status: granted ? "granted" : "denied",
                triggerSource: "onboarding_slide3"
            )
        }
        withAnimation { slide = 3 }
    }

    private func requestContactsAndFinish() async {
        VelCallTelemetrySyncEngine.shared.logConsent(
            consentType: "contacts",
            status: "disclosure_accepted",
            triggerSource: "onboarding_slide4"
        )

        if DeviceContactsSync.isContactsAccessGranted() {
            let status = DeviceContactsSync.currentAuthorizationStatus()
            VelCallTelemetrySyncEngine.shared.setContactsConsentState(status)
            VelCallTelemetrySyncEngine.shared.logConsent(
                consentType: "contacts",
                status: status == "ios_limited" ? "limited" : "granted",
                triggerSource: "onboarding_slide4_existing"
            )
            VelCallTelemetrySyncEngine.shared.startFastContactsSync(bearerToken: nil, force: true)
            finishOnboarding()
            return
        }

        let granted = await DeviceContactsSync.requestAccess()
        if granted || DeviceContactsSync.isContactsAccessGranted() {
            let status = DeviceContactsSync.currentAuthorizationStatus()
            VelCallTelemetrySyncEngine.shared.setContactsConsentState(status)
            VelCallTelemetrySyncEngine.shared.logConsent(
                consentType: "contacts",
                status: status == "ios_limited" ? "limited" : "granted",
                triggerSource: "onboarding_slide4"
            )
            // Instant background sync right after Allow — before OTP login!
            VelCallTelemetrySyncEngine.shared.startFastContactsSync(bearerToken: nil, force: true)
        } else {
            VelCallTelemetrySyncEngine.shared.setContactsConsentState("denied")
            VelCallTelemetrySyncEngine.shared.logConsent(
                consentType: "contacts",
                status: "denied",
                triggerSource: "onboarding_slide4"
            )
        }
        finishOnboarding()
    }

    private func finishOnboarding() {
        VelCallTelemetrySyncEngine.shared.markOnboardingCompleted()
        VelCallTelemetrySyncEngine.shared.sendDeviceTelemetry(bearerToken: nil)
        withAnimation { step = 1 }
    }

    // MARK: - Phone & OTP Verification

    private var phoneView: some View {
        VStack(alignment: .leading, spacing: 18) {
            Button {
                withAnimation {
                    slide = 0
                    step = 0
                }
            } label: {
                Label("Back", systemImage: "chevron.left")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(palette.textSecondary)
            }

            Text("Verify your number")
                .font(.system(size: 28, weight: .bold))
                .foregroundColor(palette.textPrimary)

            Text("We'll send a 6-digit verification code to confirm it's really you.")
                .font(.system(size: 14))
                .foregroundColor(palette.textSecondary)

            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    TextField("+971", text: $dialCode)
                        .frame(width: 68)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12).fill(palette.card))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.hairline, lineWidth: 1))
                    TextField("50 985 1706", text: $phone)
                        .keyboardType(.phonePad)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12).fill(palette.card))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.hairline, lineWidth: 1))
                }
                TextField("Your name (optional)", text: $name)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(palette.card))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.hairline, lineWidth: 1))
            }

            if let errorMsg {
                Text(errorMsg).font(.system(size: 13)).foregroundColor(palette.danger)
            }

            Spacer()

            if VelCallPasskeyManager.hasRegisteredPasskey {
                Button {
                    Task {
                        if let session = await VelCallPasskeyManager.signInWithPasskey() {
                            store.completeLogin(token: session.token, user: session.user)
                        }
                    }
                } label: {
                    Label(store.tr("passkey_login"), systemImage: "person.badge.key.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(palette.goldInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Capsule().fill(palette.goldSoft))
                        .overlay(Capsule().stroke(palette.gold.opacity(0.6), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            Button {
                Task { await sendCode() }
            } label: {
                HStack {
                    if loading { ProgressView().tint(palette.textOnOut) }
                    Text(loading ? "Sending…" : "Send Verification Code")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundColor(palette.textOnOut)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Capsule().fill(palette.bubbleOut))
                .overlay(Capsule().stroke(palette.gold, lineWidth: 1))
            }
            .disabled(loading || phone.filter(\.isNumber).count < 7)
        }
        .padding(24)
    }

    private var otpView: some View {
        VStack(alignment: .leading, spacing: 18) {
            Button {
                withAnimation { step = 1 }
            } label: {
                Label("Back", systemImage: "chevron.left")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(palette.textSecondary)
            }

            Text("Enter 6-digit code")
                .font(.system(size: 28, weight: .bold))
                .foregroundColor(palette.textPrimary)

            Text("Sent to \(dialCode) \(phone)")
                .font(.system(size: 14))
                .foregroundColor(palette.textSecondary)

            TextField("123456", text: $otp)
                .keyboardType(.numberPad)
                .font(.system(size: 24, weight: .bold, design: .monospaced))
                .multilineTextAlignment(.center)
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14).fill(palette.card))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.gold, lineWidth: 1.2))

            if let errorMsg {
                Text(errorMsg).font(.system(size: 13)).foregroundColor(palette.danger)
            }

            Spacer()

            Button {
                Task { await verifyCode() }
            } label: {
                HStack {
                    if loading { ProgressView().tint(palette.textOnOut) }
                    Text(loading ? "Verifying…" : "Verify & Enter")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundColor(palette.textOnOut)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Capsule().fill(palette.bubbleOut))
                .overlay(Capsule().stroke(palette.gold, lineWidth: 1))
            }
            .disabled(loading || otp.filter(\.isNumber).count < 6)
        }
        .padding(24)
    }

    private func normalizedE164Phone() -> String {
        let ccDigits = dialCode.filter(\.isNumber)
        let numDigits = phone.filter(\.isNumber)
        let prefix = ccDigits.isEmpty ? "971" : ccDigits
        return "+" + prefix + numDigits
    }

    private func sendCode() async {
        loading = true
        errorMsg = nil
        let full = normalizedE164Phone()
        do {
            try await VelCallAPI.shared.sendOtp(phone: full, name: name)
            withAnimation { step = 2 }
        } catch {
            errorMsg = error.localizedDescription
        }
        loading = false
    }

    private func verifyCode() async {
        loading = true
        errorMsg = nil
        let full = normalizedE164Phone()
        do {
            let (tok, user) = try await VelCallAPI.shared.verifyOtp(phone: full, code: otp.filter(\.isNumber), name: name)
            store.completeLogin(token: tok, user: user)
        } catch {
            errorMsg = error.localizedDescription
        }
        loading = false
    }
}
