import SwiftUI

public struct CallOverlayView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var scheme
    public let session: VCCallSession
    @State private var muted = false
    @State private var speaker = false
    @State private var pulse = false

    private var palette: VelCallPalette { .forScheme(scheme) }

    public var body: some View {
        ZStack {
            palette.bg.opacity(0.97).ignoresSafeArea()
            VStack {
                VStack(spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "lock.fill").font(.system(size: 10))
                        Text(session.isVideo ? "ENCRYPTED HD VIDEO" : "ENCRYPTED HD AUDIO")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.1)
                    }
                    .foregroundColor(palette.gold)
                    Text(session.phase.capitalized)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(palette.textSecondary)
                }
                .padding(.top, 56)

                Spacer()

                ZStack {
                    Circle()
                        .stroke(palette.gold.opacity(pulse ? 0.12 : 0.4), lineWidth: 2)
                        .frame(width: pulse ? 148 : 116, height: pulse ? 148 : 116)
                        .animation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true), value: pulse)
                    LuxuryAvatarView(name: session.peerName, size: 96, isOnline: true, palette: palette)
                }
                .onAppear { pulse = true }

                Text(session.peerName)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(palette.textPrimary)
                    .padding(.top, 16)

                Spacer()

                HStack(spacing: 22) {
                    if session.isIncoming && session.phase == "incoming" {
                        Button {
                            Task { await store.acceptActiveCall() }
                        } label: {
                            Image(systemName: session.isVideo ? "video.fill" : "phone.fill")
                                .font(.system(size: 22))
                                .foregroundColor(Color(hex: 0x0E0F13))
                                .frame(width: 60, height: 60)
                                .background(Circle().fill(palette.gold))
                        }
                        Button {
                            Task { await store.endActiveCall() }
                        } label: {
                            Image(systemName: "phone.down.fill")
                                .font(.system(size: 22))
                                .foregroundColor(.white)
                                .frame(width: 60, height: 60)
                                .background(Circle().fill(palette.danger))
                        }
                    } else {
                        callPill(icon: muted ? "mic.slash.fill" : "mic.fill", active: muted) { muted.toggle() }
                        callPill(icon: speaker ? "speaker.wave.3.fill" : "speaker.wave.2", active: speaker) { speaker.toggle() }
                        Button {
                            Task { await store.endActiveCall() }
                        } label: {
                            Image(systemName: "phone.down.fill")
                                .font(.system(size: 22))
                                .foregroundColor(.white)
                                .frame(width: 58, height: 58)
                                .background(Circle().fill(palette.danger))
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
                .background(Capsule().fill(palette.card))
                .overlay(Capsule().stroke(palette.hairline, lineWidth: 1))
                .padding(.bottom, 42)
            }
        }
    }

    private func callPill(icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19))
                .foregroundColor(active ? palette.gold : palette.textPrimary)
                .frame(width: 50, height: 50)
                .background(Circle().fill(palette.bg))
                .overlay(Circle().stroke(active ? palette.gold : palette.hairline, lineWidth: 1))
        }
    }
}
