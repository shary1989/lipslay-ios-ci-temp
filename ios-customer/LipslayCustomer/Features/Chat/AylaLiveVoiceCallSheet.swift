import SwiftUI
import AVFoundation

/// Android `v1.5.17` (`LOCK-254`) Parity: Ayla Live AI Voice Concierge Sheet (`AylaLiveVoiceCallSheet.kt`).
/// Speaks real Lipslay AI Concierge replies using native `AVSpeechSynthesizer` (English / Urdu / Arabic)
/// and lets customers ask or tap quick beauty/package/GIFT50 prompts hands-free.
struct AylaLiveVoiceCallSheet: View {
    let city: String
    let area: String
    let onSendToChat: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var speaker = AylaVoiceSpeaker()

    @State private var langCode: String = "en-US"
    @State private var statusText: String = "Ayla is ready — tap a topic or ask anything"
    @State private var transcript: String = "Marhaba! I am Ayla, your Lipslay luxury home beauty concierge in Dubai, Sharjah & Ajman. Ask me about our 220 AED 17-service package, O3+ facials, or GIFT50 savings!"
    @State private var customPrompt: String = ""
    @State private var isThinking: Bool = false
    @State private var pulseScale: CGFloat = 1.0

    private let api = AppEnvironment.shared.api

    private let quickPrompts: [(label: String, query: String)] = [
        ("👑 220 AED Mega Pack", "Tell me about the 220 AED 17-services ladies home salon package and how to book"),
        ("🎁 GIFT50 12.5% Off", "How does the GIFT50 50 AED gift wallet work on my booking?"),
        ("✨ O3+ Facial 150", "Tell me about the 150 AED Original O3+ Facial home service"),
        ("💆‍♀️ Home Spa 99", "What is included in the 99 AED 60-minute home spa massage?")
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                HStack(spacing: 8) {
                    voiceLangChip("en-US", "English")
                    voiceLangChip("ur-PK", "اردو")
                    voiceLangChip("ar-AE", "العربية")
                }
                .padding(.top, 8)

                Spacer(minLength: 4)

                // Animated Ayla Voice Orb
                ZStack {
                    Circle()
                        .fill(LipslayPalette.coral.opacity(speaker.isSpeaking ? 0.22 : 0.10))
                        .frame(width: 148, height: 148)
                        .scaleEffect(speaker.isSpeaking ? pulseScale : 1.0)
                        .animation(
                            speaker.isSpeaking
                                ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true)
                                : .default,
                            value: speaker.isSpeaking
                        )

                    Circle()
                        .fill(LipslayGradients.coralCta)
                        .frame(width: 96, height: 96)
                        .overlay(
                            Image(systemName: isThinking ? "sparkles" : (speaker.isSpeaking ? "waveform" : "mic.fill"))
                                .font(.system(size: 34, weight: .bold))
                                .foregroundColor(.white)
                        )
                }
                .onAppear {
                    pulseScale = 1.14
                    speaker.speak(transcript, language: langCode)
                }
                .onDisappear {
                    speaker.stop()
                }

                Text(statusText)
                    .font(.caption.weight(.bold))
                    .foregroundColor(LipslayPalette.coral)

                ScrollView {
                    Text(transcript)
                        .font(.bodyMedium)
                        .foregroundColor(LipslayPalette.ink)
                        .multilineTextAlignment(.center)
                        .padding(16)
                        .frame(maxWidth: .infinity)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }
                .frame(maxHeight: 150)

                // Quick Voice Chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quickPrompts, id: \.label) { item in
                            Button {
                                Task { await askAyla(item.query) }
                            } label: {
                                Text(item.label)
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(LipslayPalette.ink)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(LipslayPalette.surface2)
                                    .overlay(
                                        Capsule().stroke(LipslayPalette.border, lineWidth: 1)
                                    )
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(isThinking)
                        }
                    }
                }

                // Direct question input
                HStack(spacing: 8) {
                    TextField("Ask Ayla anything about services or booking…", text: $customPrompt)
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))

                    Button {
                        let q = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !q.isEmpty else { return }
                        customPrompt = ""
                        Task { await askAyla(q) }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 34))
                            .foregroundColor(LipslayPalette.coral)
                    }
                    .disabled(isThinking)
                }

                // Call Controls
                HStack(spacing: 20) {
                    Button {
                        if speaker.isSpeaking {
                            speaker.stop()
                        } else {
                            speaker.speak(transcript, language: langCode)
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: speaker.isSpeaking ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.title3)
                                .foregroundColor(LipslayPalette.ink)
                                .frame(width: 52, height: 52)
                                .background(LipslayPalette.surface2)
                                .clipShape(Circle())
                            Text(speaker.isSpeaking ? "Mute" : "Replay")
                                .font(.caption2)
                                .foregroundColor(LipslayPalette.mute)
                        }
                    }
                    .buttonStyle(.plain)

                    Button {
                        speaker.stop()
                        onSendToChat("Show 220 AED 17 Services Mega Home Salon Package")
                        dismiss()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "calendar.badge.plus")
                                .font(.title3)
                                .foregroundColor(.white)
                                .frame(width: 52, height: 52)
                                .background(LipslayPalette.emerald)
                                .clipShape(Circle())
                            Text("Book Now")
                                .font(.caption2)
                                .foregroundColor(LipslayPalette.mute)
                        }
                    }
                    .buttonStyle(.plain)

                    Button {
                        speaker.stop()
                        dismiss()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "phone.down.fill")
                                .font(.title3)
                                .foregroundColor(.white)
                                .frame(width: 52, height: 52)
                                .background(LipslayPalette.danger)
                                .clipShape(Circle())
                            Text("End")
                                .font(.caption2)
                                .foregroundColor(LipslayPalette.mute)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 8)
            }
            .padding(.horizontal, 20)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Ayla Live Voice AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        speaker.stop()
                        dismiss()
                    }
                }
            }
        }
    }

    private func voiceLangChip(_ code: String, _ label: String) -> some View {
        let selected = langCode == code
        return Button {
            langCode = code
        } label: {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundColor(selected ? .white : LipslayPalette.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selected ? LipslayPalette.coral : LipslayPalette.surface2)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @MainActor
    private func askAyla(_ query: String) async {
        speaker.stop()
        isThinking = true
        statusText = "Ayla is thinking…"
        defer { isThinking = false }

        let body: [String: Any] = [
            "message": query,
            "prompt": query,
            "city": city,
            "area": area,
            "language": langCode.prefix(2).lowercased()
        ]

        if let res = try? await api.post("/v1/ai-concierge/message", body) {
            let data = res.json("data").object != nil ? res.json("data") : res
            let reply = [
                data.string("reply"),
                data.string("message"),
                data.string("text"),
                res.string("reply"),
                res.string("message")
            ].first(where: { !$0.isEmpty }) ?? "Our verified UAE specialists are available today in \(city) with GIFT50 12.5% Gift Wallet savings!"
            transcript = reply
            statusText = "Ayla is speaking…"
            speaker.speak(reply, language: langCode)
        } else {
            let fallback = "Our verified female specialists in \(city) are ready for doorstep salon & spa service today. Tap Book Now to pick your time slot and apply GIFT50!"
            transcript = fallback
            statusText = "Ayla is speaking…"
            speaker.speak(fallback, language: langCode)
        }
    }
}

@MainActor
final class AylaVoiceSpeaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var isSpeaking: Bool = false
    private let synth = AVSpeechSynthesizer()

    override init() {
        super.init()
        synth.delegate = self
    }

    func speak(_ text: String, language: String) {
        stop()
        let cleaned = text
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let utterance = AVSpeechUtterance(string: cleaned)
        utterance.voice = AVSpeechSynthesisVoice(language: language) ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.98
        isSpeaking = true
        synth.speak(utterance)
    }

    func stop() {
        if synth.isSpeaking {
            synth.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
        }
    }
}
