import SwiftUI
import PhotosUI
import AVKit
import UIKit

private let statusBackgrounds: [String] = [
    "#141720", "#8E6B32", "#1E3A4C", "#4A1E2C",
    "#1E3D2F", "#3B2F2F", "#262D3D", "#6B4423"
]

private extension Color {
    init(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if hexSanitized.hasPrefix("#") {
            hexSanitized.removeFirst()
        }
        var rgb: UInt64 = 0
        Scanner(string: hexSanitized).scanHexInt64(&rgb)
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

private struct StatusPhotoDraft: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct StatusViewersSheet: View {
    let viewers: [VCStatusViewerEntry]
    let palette: VelCallPalette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(viewers) { viewer in
                HStack(spacing: 12) {
                    Circle()
                        .fill(palette.gold.opacity(0.3))
                        .frame(width: 36, height: 36)
                        .overlay(Text(viewer.name.prefix(1)).foregroundColor(palette.goldInk))
                    VStack(alignment: .leading) {
                        Text(viewer.name)
                            .foregroundColor(palette.textPrimary)
                        Text(viewer.viewedAt)
                            .font(.caption)
                            .foregroundColor(palette.textSecondary)
                    }
                    Spacer()
                    if let reaction = viewer.reaction, !reaction.isEmpty {
                        Text(reaction)
                    }
                }
                .listRowBackground(palette.card)
            }
            .navigationTitle("Viewers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .background(palette.bg.ignoresSafeArea())
            .scrollContentBackground(.hidden)
        }
    }
}

public struct StatusHubSheetView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var photoDraft: StatusPhotoDraft?
    @State private var captionText = ""
    @State private var showOwnSlides = false
    @State private var mutedExpanded = false
    @State private var selectedRing: VCStatusRing?

    public init() {}

    private var ownRing: VCStatusRing? {
        store.statusRings.first(where: { $0.isMine })
    }

    private var recentRings: [VCStatusRing] {
        store.statusRings.filter { $0.hasUnseen && !$0.isMine && !$0.isMuted }
    }

    private var viewedRings: [VCStatusRing] {
        store.statusRings.filter { !$0.hasUnseen && !$0.isMine && !$0.isMuted }
    }

    private var mutedRings: [VCStatusRing] {
        store.statusRings.filter { $0.isMuted }
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                VStack(spacing: 20) {
                    myStatusCard
                    if !recentRings.isEmpty {
                        sectionHeader("Recent updates")
                        ForEach(recentRings) { ring in
                            statusRow(ring)
                        }
                    }
                    if !viewedRings.isEmpty {
                        sectionHeader("Viewed updates")
                        ForEach(viewedRings) { ring in
                            statusRow(ring)
                        }
                    }
                    if !mutedRings.isEmpty {
                        DisclosureGroup(isExpanded: $mutedExpanded) {
                            ForEach(mutedRings) { ring in
                                statusRow(ring)
                            }
                        } label: {
                            HStack {
                                Text("Muted updates")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(store.palette.textSecondary)
                                Spacer()
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 120)
            }
            VStack(spacing: 12) {
                Button {
                    store.showStatusTextComposer = true
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(store.palette.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(store.palette.surface2)
                        .clipShape(Circle())
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
                }
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(store.palette.onGold)
                        .frame(width: 56, height: 56)
                        .background(store.palette.gold)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
                }
            }
            .padding(.trailing, 20)
            .padding(.bottom, 20)
        }
        .background(store.palette.bg.ignoresSafeArea())
        .safeAreaInset(edge: .top) {
            AtelierGlassTopBar(palette: store.palette) {
                HStack {
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(store.palette.textPrimary)
                            .frame(width: 32, height: 32)
                            .background(store.palette.surface2)
                            .clipShape(Circle())
                    }
                    Spacer()
                    Text("Status")
                        .font(.headline.weight(.semibold))
                        .foregroundColor(store.palette.textPrimary)
                    Spacer()
                    Menu {
                        Button("My Contacts") {
                            store.prefs.statusPrivacyMode = "my_contacts"
                        }
                        Button("My Contacts Except...") {
                            store.prefs.statusPrivacyMode = "my_contacts_except"
                        }
                        Button("Only Share With...") {
                            store.prefs.statusPrivacyMode = "only_share_with"
                        }
                    } label: {
                        Image(systemName: "lock")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(store.palette.textPrimary)
                            .frame(width: 32, height: 32)
                            .background(store.palette.surface2)
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }
        }
        .sheet(isPresented: $showOwnSlides) {
            ownSlidesSheet
        }
        .sheet(item: $photoDraft) { draft in
            VStack(spacing: 16) {
                Image(uiImage: draft.image)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                TextField("Add a caption...", text: $captionText)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("Cancel") {
                        photoDraft = nil
                        captionText = ""
                    }
                    Spacer()
                    Button("Send") {
                        let image = draft.image
                        let caption = captionText
                        Task {
                            await store.postImageStatus(image: image, caption: caption)
                            await MainActor.run {
                                photoDraft = nil
                                captionText = ""
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(store.palette.gold)
                }
            }
            .padding()
            .background(store.palette.bg.ignoresSafeArea())
        }
        .fullScreenCover(item: $selectedRing) { ring in
            StatusFullscreenViewer(ring: ring)
                .environmentObject(store)
        }
        .onChange(of: selectedPhoto) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    await MainActor.run {
                        photoDraft = StatusPhotoDraft(image: image)
                        selectedPhoto = nil
                    }
                } else {
                    await MainActor.run {
                        selectedPhoto = nil
                    }
                }
            }
        }
    }

    private var myStatusCard: some View {
        HStack(spacing: 12) {
            if let user = store.currentUser {
                LuxuryAvatarView(
                    name: user.name,
                    size: 56,
                    isOnline: user.isOnline,
                    palette: store.palette,
                    userId: user.id,
                    avatarUrl: user.avatar,
                    hasRing: !(ownRing?.slides.isEmpty ?? true),
                    ringSeen: !(ownRing?.hasUnseen ?? false)
                )
            } else {
                Circle()
                    .fill(store.palette.surface2)
                    .frame(width: 56, height: 56)
                    .overlay(Image(systemName: "person.fill").foregroundColor(store.palette.textSecondary))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(store.currentUser?.name ?? "Me")
                    .font(.headline)
                    .foregroundColor(store.palette.textPrimary)
                if let ring = ownRing, !ring.slides.isEmpty {
                    Text("\(ring.slides.count) status update\(ring.slides.count == 1 ? "" : "s")")
                        .font(.subheadline)
                        .foregroundColor(store.palette.textSecondary)
                } else {
                    Text("Tap to add status update")
                        .font(.subheadline)
                        .foregroundColor(store.palette.textSecondary)
                }
            }
            Spacer()
            Button {
                store.showStatusTextComposer = true
            } label: {
                Text("+ Add")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(store.palette.onGold)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(store.palette.gold))
            }
            Button {
                showOwnSlides = true
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(store.palette.textPrimary)
                    .frame(width: 32, height: 32)
                    .background(store.palette.surface2)
                    .clipShape(Circle())
            }
        }
        .padding(12)
        .background(store.palette.card)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .onTapGesture {
            store.showStatusTextComposer = true
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        HStack {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(store.palette.textSecondary)
            Spacer()
        }
    }

    private func statusRow(_ ring: VCStatusRing) -> some View {
        Button {
            selectedRing = ring
        } label: {
            HStack(spacing: 12) {
                LuxuryAvatarView(
                    name: ring.userName,
                    size: 48,
                    isOnline: false,
                    palette: store.palette,
                    userId: ring.userId,
                    avatarUrl: ring.userAvatar,
                    hasRing: ring.hasUnseen,
                    ringSeen: false
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(ring.userName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(store.palette.textPrimary)
                    if let last = ring.slides.last {
                        Text(last.createdAt)
                            .font(.caption)
                            .foregroundColor(store.palette.textSecondary)
                    }
                }
                Spacer()
                if ring.hasUnseen {
                    AtelierUnreadBadge(count: ring.slides.count, palette: store.palette)
                }
            }
            .padding(12)
            .background(store.palette.card)
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private var ownSlidesSheet: some View {
        NavigationStack {
            List {
                if let ring = ownRing {
                    ForEach(ring.slides) { slide in
                        HStack {
                            if slide.kind == "text" {
                                Text(slide.text)
                                    .font(.subheadline)
                                    .foregroundColor(store.palette.textPrimary)
                                    .lineLimit(2)
                            } else {
                                Text(slide.kind)
                                    .font(.subheadline)
                                    .foregroundColor(store.palette.textPrimary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                Task { await store.deleteStatusSlide(slide) }
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundColor(store.palette.danger)
                            }
                        }
                        .listRowBackground(store.palette.card)
                    }
                } else {
                    Text("No status updates")
                        .foregroundColor(store.palette.textSecondary)
                        .listRowBackground(store.palette.card)
                }
            }
            .navigationTitle("My Status")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { showOwnSlides = false }
                }
            }
            .background(store.palette.bg.ignoresSafeArea())
            .scrollContentBackground(.hidden)
        }
    }
}

public struct StatusTextComposerView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    @State private var bgIndex = 0
    @State private var fontIndex = 0
    @State private var text = ""
    @State private var isVoiceMode = false
    @State private var isRecordingVoice = false
    @State private var voiceSeconds: Int = 0
    @State private var recordedVoiceData: Data? = nil
    @State private var voiceRecorder: AVAudioRecorder? = nil
    @State private var voiceTimer: Timer? = nil

    public init() {}

    public var body: some View {
        ZStack {
            Color(hex: statusBackgrounds[bgIndex])
                .ignoresSafeArea()
            VStack(spacing: 16) {
                HStack(spacing: 10) {
                    Button(action: {
                        stopVoiceStatusRecording(discard: true)
                        dismiss()
                    }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.2))
                            .clipShape(Circle())
                    }

                    HStack(spacing: 4) {
                        Button {
                            VelCallHaptics.selection()
                            isVoiceMode = false
                        } label: {
                            Text("Aa Text")
                                .font(.caption.bold())
                                .foregroundColor(!isVoiceMode ? Color(hex: 0x0E0F13) : .white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(!isVoiceMode ? Color(hex: 0xD4AF6A) : Color.clear))
                        }
                        Button {
                            VelCallHaptics.selection()
                            isVoiceMode = true
                        } label: {
                            Label("Voice", systemImage: "mic.fill")
                                .font(.caption.bold())
                                .foregroundColor(isVoiceMode ? Color(hex: 0x0E0F13) : .white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(isVoiceMode ? Color(hex: 0xD4AF6A) : Color.clear))
                        }
                    }
                    .padding(3)
                    .background(Capsule().fill(Color.white.opacity(0.18)))

                    if !store.conversations.isEmpty && !isVoiceMode {
                        Menu {
                            ForEach(store.conversations.filter { !$0.isGroup }.prefix(8)) { conv in
                                Button("@\(conv.title)") {
                                    text += (text.isEmpty ? "" : " ") + "@\(conv.title)"
                                }
                            }
                        } label: {
                            Text("@")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 32, height: 32)
                                .background(Color.white.opacity(0.2))
                                .clipShape(Circle())
                        }
                    }

                    Spacer()

                    Button {
                        let bgHex = statusBackgrounds[bgIndex]
                        let idx = fontIndex
                        let content = text
                        if isVoiceMode {
                            stopVoiceStatusRecording(discard: false)
                            guard let audio = recordedVoiceData, audio.count > 256 else {
                                store.showToast("Please record a voice status before posting.")
                                return
                            }
                            let dur = max(1, voiceSeconds)
                            Task {
                                await store.postVoiceStatus(audioData: audio, durationSec: dur, bgHex: bgHex, caption: content)
                                dismiss()
                            }
                        } else {
                            Task {
                                await store.postTextStatus(text: content, bgHex: bgHex, fontIndex: idx)
                                dismiss()
                            }
                        }
                    } label: {
                        Text("Post")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(Color(hex: 0x0E0F13))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Color(hex: 0xD4AF6A)))
                    }
                    .disabled(isVoiceMode ? (recordedVoiceData == nil && !isRecordingVoice) : text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Spacer()

                if isVoiceMode {
                    VStack(spacing: 18) {
                        HStack(spacing: 4) {
                            ForEach(0..<20, id: \.self) { bar in
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(Color(hex: 0xD4AF6A))
                                    .frame(width: 4, height: isRecordingVoice ? CGFloat(12 + ((bar * 7 + voiceSeconds * 11) % 28)) : 14)
                            }
                        }
                        .frame(height: 44)

                        Text(String(format: "0:%02d / 0:30", min(30, voiceSeconds)))
                            .font(.system(size: 22, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)

                        Button {
                            VelCallHaptics.medium()
                            if isRecordingVoice {
                                stopVoiceStatusRecording(discard: false)
                            } else {
                                startVoiceStatusRecording()
                            }
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(isRecordingVoice ? Color.red : Color(hex: 0xD4AF6A))
                                    .frame(width: 74, height: 74)
                                Image(systemName: isRecordingVoice ? "stop.fill" : "mic.fill")
                                    .font(.system(size: 28, weight: .bold))
                                    .foregroundColor(isRecordingVoice ? .white : Color(hex: 0x0E0F13))
                            }
                        }
                        .buttonStyle(.plain)

                        Text(isRecordingVoice ? "Recording 30s Voice Status… Tap to stop" : (recordedVoiceData != nil ? "Voice Status ready · Tap Post" : "Tap microphone to record a 30s Voice Status"))
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.8))
                    }
                    .padding(24)
                    .background(RoundedRectangle(cornerRadius: 24).fill(Color.black.opacity(0.28)))
                    .padding(.horizontal, 24)
                } else {
                    ZStack(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Type a status...")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundColor(.white.opacity(0.6))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 12)
                        }
                        TextEditor(text: $text)
                            .font(fontForIndex(fontIndex))
                            .foregroundColor(.white)
                            .scrollContentBackground(.hidden)
                            .background(Color.clear)
                            .padding(4)
                    }
                    .frame(maxHeight: 260)
                    .padding(.horizontal, 24)
                }

                Spacer()

                HStack(spacing: 12) {
                    ForEach(statusBackgrounds.indices, id: \.self) { idx in
                        Button {
                            bgIndex = idx
                        } label: {
                            Circle()
                                .fill(Color(hex: statusBackgrounds[idx]))
                                .frame(width: 32, height: 32)
                                .overlay(
                                    Circle().stroke(Color.white, lineWidth: bgIndex == idx ? 3 : 0)
                                )
                        }
                    }
                }
                .padding(.horizontal, 16)

                HStack(spacing: 24) {
                    ForEach(0..<3, id: \.self) { idx in
                        Button {
                            fontIndex = idx
                        } label: {
                            Text("Aa")
                                .font(fontForIndex(idx))
                                .foregroundColor(.white)
                                .frame(width: 44, height: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color.white.opacity(fontIndex == idx ? 0.3 : 0.1))
                                )
                        }
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .onDisappear {
            stopVoiceStatusRecording(discard: true)
        }
    }

    private func fontForIndex(_ idx: Int) -> Font {
        switch idx {
        case 1:
            return .system(size: 24, weight: .bold, design: .serif).italic()
        case 2:
            return .system(size: 24, weight: .bold, design: .monospaced)
        default:
            return .system(size: 24, weight: .bold, design: .default)
        }
    }

    private func startVoiceStatusRecording() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        try? session.setActive(true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vc_voice_status_\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        voiceRecorder = try? AVAudioRecorder(url: url, settings: settings)
        voiceRecorder?.record()
        voiceSeconds = 0
        recordedVoiceData = nil
        isRecordingVoice = true
        voiceTimer?.invalidate()
        voiceTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            if voiceSeconds < 30 {
                voiceSeconds += 1
            } else {
                stopVoiceStatusRecording(discard: false)
            }
        }
    }

    private func stopVoiceStatusRecording(discard: Bool) {
        let url = voiceRecorder?.url
        voiceRecorder?.stop()
        voiceRecorder = nil
        voiceTimer?.invalidate()
        voiceTimer = nil
        isRecordingVoice = false
        if discard {
            recordedVoiceData = nil
            if let url { try? FileManager.default.removeItem(at: url) }
        } else if let url, let data = try? Data(contentsOf: url), data.count > 256 {
            recordedVoiceData = data
        } else {
            recordedVoiceData = nil
        }
    }
}

public struct StatusFullscreenViewer: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    public let initialRing: VCStatusRing

    @State private var currentIndex = 0
    @State private var slideStartTime = Date()
    @State private var isPaused = false
    @State private var pauseStart: Date?
    @State private var pauseAccumulated: TimeInterval = 0
    @State private var videoURL: URL?
    @State private var statusAudioPlayer: AVAudioPlayer?
    @State private var viewers: [VCStatusViewerEntry] = []
    @State private var showViewers = false
    @State private var replyText = ""
    @State private var showDeleteConfirm = false

    private let slideDuration: TimeInterval = 5.0
    private let timer = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    public init(ring: VCStatusRing) {
        self.initialRing = ring
    }

    private var liveRing: VCStatusRing {
        store.statusRings.first(where: { $0.userId == initialRing.userId }) ?? initialRing
    }

    private var slides: [VCStatusSlide] {
        liveRing.slides
    }

    private var currentSlide: VCStatusSlide? {
        guard slides.indices.contains(currentIndex) else { return nil }
        return slides[currentIndex]
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let slide = currentSlide {
                slideBody(slide)
            }
            if let slide = currentSlide, !slide.caption.isEmpty {
                VStack {
                    Spacer()
                    Text(slide.caption)
                        .font(.subheadline)
                        .foregroundColor(.white)
                        .padding(12)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Capsule())
                        .padding(.bottom, 100)
                }
            }
            tapGestureOverlay
            VStack {
                progressBars
                Spacer()
            }
            VStack {
                header
                Spacer()
            }
            VStack {
                Spacer()
                bottomDock
            }
        }
        .onAppear { prepSlide() }
        .onDisappear {
            statusAudioPlayer?.stop()
            statusAudioPlayer = nil
        }
        .onChange(of: currentIndex) { _ in prepSlide() }
        .onReceive(timer) { _ in autoAdvanceIfNeeded() }
        .gesture(dismissDrag)
        .onLongPressGesture(
            minimumDuration: 0.5,
            pressing: { pressing in
                if pressing { pause() } else { resume() }
            },
            perform: {}
        )
        .fullScreenCover(isPresented: $showViewers) {
            StatusViewersSheet(viewers: viewers, palette: store.palette)
        }
        .alert("Delete status?", isPresented: $showDeleteConfirm) {
            Button("Delete", role: .destructive) {
                if let slide = currentSlide {
                    Task { await store.deleteStatusSlide(slide) }
                }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var progressBars: some View {
        TimelineView(.animation) { timeline in
            HStack(spacing: 4) {
                ForEach(slides.indices, id: \.self) { idx in
                    GeometryReader { geo in
                        let fraction = progressFraction(for: idx, at: timeline.date)
                        Capsule()
                            .fill(Color.white)
                            .frame(width: geo.size.width * fraction, height: 3)
                            .frame(width: geo.size.width, alignment: .leading)
                            .background(Capsule().fill(Color.white.opacity(0.25)))
                    }
                    .frame(height: 3)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            LuxuryAvatarView(
                name: initialRing.userName,
                size: 40,
                isOnline: false,
                palette: store.palette,
                userId: initialRing.userId,
                avatarUrl: initialRing.userAvatar,
                hasRing: false,
                ringSeen: false
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(initialRing.userName)
                    .foregroundColor(.white)
                    .font(.headline)
                if let slide = currentSlide {
                    Text(slide.createdAt)
                        .foregroundColor(.white.opacity(0.7))
                        .font(.caption)
                }
            }
            Spacer()
            if isPaused {
                Text("Paused")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.2)))
            }
            Menu {
                if initialRing.isMine {
                    Button("Delete status", role: .destructive) {
                        showDeleteConfirm = true
                    }
                } else {
                    Button(initialRing.isMuted ? "Unmute" : "Mute") {
                        store.toggleMuteStatusUser(initialRing.userId)
                    }
                }
                if let slide = currentSlide {
                    Button("Reshare to My Status") {
                        Task {
                            await store.postTextStatus(
                                text: slide.text.isEmpty ? (slide.caption.isEmpty ? "Shared from \(initialRing.userName)" : slide.caption) : slide.text,
                                bgHex: slide.bgHex.isEmpty ? "0E0F13" : slide.bgHex,
                                fontIndex: slide.fontIndex
                            )
                            store.showToast("Reshared to your status")
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundColor(.white)
                    .padding(8)
                    .background(Circle().fill(Color.white.opacity(0.2)))
            }
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .foregroundColor(.white)
                    .padding(8)
                    .background(Circle().fill(Color.white.opacity(0.2)))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    @ViewBuilder
    private func slideBody(_ slide: VCStatusSlide) -> some View {
        switch slide.kind {
        case "text":
            ZStack {
                Color(hex: slide.bgHex)
                    .ignoresSafeArea()
                Text(slide.text)
                    .font(.system(size: 36, weight: .bold, design: .default))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(40)
            }
        case "image":
            ZStack {
                Color.black.ignoresSafeArea()
                if let url = slide.mediaUrl {
                    TurboCachedImage(
                        urlString: url,
                        placeholder: { Image(systemName: "photo").foregroundColor(.white.opacity(0.5)) }
                    )
                    .scaledToFit()
                }
            }
        case "voice":
            ZStack {
                Color(hex: slide.bgHex.isEmpty ? "0E0F13" : slide.bgHex)
                    .ignoresSafeArea()
                VStack(spacing: 16) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 64))
                        .foregroundColor(Color(hex: 0xD4AF6A))
                    HStack(spacing: 4) {
                        ForEach(0..<18, id: \.self) { idx in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color(hex: 0xD4AF6A))
                                .frame(width: 4, height: CGFloat(12 + ((idx * 9) % 24)))
                        }
                    }
                    Text(slide.text.isEmpty ? "🎤 Voice Status" : slide.text)
                        .font(.headline)
                        .foregroundColor(.white)
                }
                .padding(28)
                .background(RoundedRectangle(cornerRadius: 24).fill(Color.black.opacity(0.32)))
            }
        case "video":
            ZStack {
                Color.black.ignoresSafeArea()
                if let url = videoURL {
                    VideoPlayer(player: AVPlayer(url: url))
                } else {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                }
            }
        default:
            Color.black.ignoresSafeArea()
        }
    }

    private var tapGestureOverlay: some View {
        GeometryReader { geo in
            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { goToPreviousSlide() }
                    .frame(width: geo.size.width * 0.3)
                    .frame(maxHeight: .infinity, alignment: .leading)
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { goToNextSlide() }
                    .frame(width: geo.size.width * 0.7)
                    .frame(maxHeight: .infinity, alignment: .trailing)
            }
        }
    }

    @ViewBuilder
    private var bottomDock: some View {
        VStack(spacing: 12) {
            if let slide = currentSlide {
                if initialRing.isMine {
                    HStack {
                        Button {
                            Task {
                                viewers = await VelCallAPI.shared.fetchStatusViewers(slideId: slide.id)
                                showViewers = true
                            }
                        } label: {
                            Label("\(slide.viewCount)", systemImage: "eye")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(Color.white.opacity(0.2)))
                        }
                        Spacer()
                        Button {
                            showDeleteConfirm = true
                        } label: {
                            Image(systemName: "trash")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white)
                                .padding(10)
                                .background(Circle().fill(Color.white.opacity(0.2)))
                        }
                    }
                } else {
                    HStack(spacing: 12) {
                        ForEach(["❤️", "😂", "😮", "😢", "🙏", "🔥"], id: \.self) { emoji in
                            Button {
                                Task { await store.reactToSlide(slide, emoji: emoji) }
                            } label: {
                                Text(emoji)
                                    .font(.title3)
                            }
                        }
                        Spacer()
                    }
                    HStack(spacing: 10) {
                        TextField(
                            "",
                            text: $replyText,
                            prompt: Text("Reply to \(initialRing.userName)…").foregroundColor(.white.opacity(0.72))
                        )
                        .font(.system(size: 14))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 42)
                        .background(Capsule().fill(Color.white.opacity(0.16)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 1))

                        Button {
                            VelCallHaptics.light()
                            Task { await store.reactToSlide(slide, emoji: "❤️") }
                        } label: {
                            Image(systemName: slide.myReaction == "❤️" ? "heart.fill" : "heart")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(slide.myReaction == "❤️" ? Color.red : .white)
                                .frame(width: 42, height: 42)
                                .background(Circle().fill(Color.white.opacity(0.18)))
                        }

                        Button {
                            let content = replyText
                            Task {
                                await store.replyToStatusSlide(slide, text: content)
                                replyText = ""
                            }
                        } label: {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(Color(hex: 0x0E0F13))
                                .frame(width: 42, height: 42)
                                .background(Circle().fill(Color(hex: 0xD4AF6A)))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 20)
    }

    private func elapsed(at date: Date) -> TimeInterval {
        var elapsed = date.timeIntervalSince(slideStartTime) - pauseAccumulated
        if let pauseStart = pauseStart {
            elapsed -= date.timeIntervalSince(pauseStart)
        }
        return max(0, elapsed)
    }

    private func progressFraction(for index: Int, at date: Date) -> CGFloat {
        if index < currentIndex { return 1.0 }
        if index > currentIndex { return 0.0 }
        let progress = elapsed(at: date) / slideDuration
        return CGFloat(min(max(progress, 0.0), 1.0))
    }

    private func autoAdvanceIfNeeded() {
        guard !isPaused else { return }
        let now = Date()
        if elapsed(at: now) >= slideDuration {
            advanceSlide()
        }
    }

    private func advanceSlide() {
        let next = currentIndex + 1
        if next < slides.count {
            currentIndex = next
        } else {
            dismiss()
        }
    }

    private func goToPreviousSlide() {
        guard currentIndex > 0 else { return }
        currentIndex -= 1
    }

    private func goToNextSlide() {
        if currentIndex + 1 < slides.count {
            currentIndex += 1
        } else {
            dismiss()
        }
    }

    private func pause() {
        guard !isPaused else { return }
        isPaused = true
        pauseStart = Date()
    }

    private func resume() {
        guard isPaused else { return }
        if let pauseStart = pauseStart {
            pauseAccumulated += Date().timeIntervalSince(pauseStart)
        }
        pauseStart = nil
        isPaused = false
    }

    private func prepSlide() {
        slideStartTime = Date()
        pauseAccumulated = 0
        pauseStart = nil
        isPaused = false
        videoURL = nil
        statusAudioPlayer?.stop()
        statusAudioPlayer = nil
        replyText = ""
        guard let slide = currentSlide else { return }
        if slide.kind == "video", let urlString = slide.mediaUrl {
            Task {
                if let url = await VelCallMediaCache.shared.cachedMediaFileURL(for: urlString) {
                    await MainActor.run {
                        videoURL = url
                    }
                }
            }
        } else if slide.kind == "voice", let urlString = slide.mediaUrl, let remoteURL = URL(string: urlString) {
            Task {
                if let (data, _) = try? await URLSession.shared.data(from: remoteURL) {
                    await MainActor.run {
                        statusAudioPlayer = try? AVAudioPlayer(data: data)
                        statusAudioPlayer?.play()
                    }
                }
            }
        }
        if initialRing.isMine {
            Task {
                viewers = await VelCallAPI.shared.fetchStatusViewers(slideId: slide.id)
            }
        } else {
            Task {
                await store.markSlideViewed(slide)
            }
        }
    }

    private var dismissDrag: some Gesture {
        DragGesture()
            .onEnded { value in
                if value.translation.height > 90 {
                    dismiss()
                }
            }
    }
}