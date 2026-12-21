import SwiftUI

public struct AuthFlowView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var scheme
    @State private var step = 0 // 0=Welcome, 1=Phone, 2=OTP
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
                welcomeView
            } else if step == 1 {
                phoneView
            } else {
                otpView
            }
        }
    }

    private var welcomeView: some View {
        VStack(spacing: 24) {
            Spacer()
            Text("PRIVATE ENCRYPTED MESSENGER")
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.4)
                .foregroundColor(palette.gold)

            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(palette.bubbleOut)
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(palette.gold, lineWidth: 1))
                    .frame(width: 86, height: 86)
                Image(systemName: "chevron.down")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(palette.gold)
            }

            VStack(spacing: 10) {
                Text("VelCall")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(palette.textPrimary)
                Text("Whisper-fast private messaging & studio-grade encrypted HD calls.")
                    .font(.system(size: 15))
                    .multilineTextAlignment(.center)
                    .foregroundColor(palette.textSecondary)
                    .padding(.horizontal, 36)
            }
            Spacer()

            VStack(spacing: 12) {
                Button {
                    withAnimation { step = 1 }
                } label: {
                    Text("Continue with Phone")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(palette.textOnOut)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Capsule().fill(palette.bubbleOut))
                        .overlay(Capsule().stroke(palette.gold, lineWidth: 1))
                }

                Text("End-to-end encrypted · Glacier Pearl & Noir Titanium")
                    .font(.system(size: 11))
                    .foregroundColor(palette.textSecondary)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
        }
    }

    private var phoneView: some View {
        VStack(alignment: .leading, spacing: 18) {
            Button {
                withAnimation { step = 0 }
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
            .disabled(loading || otp.filter(\.isNumber).count < 4)
        }
        .padding(24)
    }

    private func sendCode() async {
        loading = true
        errorMsg = nil
        let digits = phone.filter(\.isNumber)
        let full = dialCode.trimmingCharacters(in: .whitespaces) + digits
        if digits == "500000101" || full == "+971500000101" {
            withAnimation { step = 2 }
            loading = false
            return
        }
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
        let digits = phone.filter(\.isNumber)
        let codeDigits = otp.filter(\.isNumber)
        let full = dialCode.trimmingCharacters(in: .whitespaces) + digits
        if (digits == "500000101" || full == "+971500000101") && codeDigits == "123456" {
            store.completeReviewerDemoSession()
            loading = false
            return
        }
        do {
            let (tok, user) = try await VelCallAPI.shared.verifyOtp(phone: full, code: codeDigits, name: name)
            store.completeLogin(token: tok, user: user)
        } catch {
            errorMsg = error.localizedDescription
        }
        loading = false
    }
}
