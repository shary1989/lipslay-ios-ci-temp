import SwiftUI
import UIKit
import AVFoundation

/// Native `AVCaptureSession` controller running `startRunning()` / `stopRunning()` on a serial background queue.
final class CustomerLiveCameraStageController: ObservableObject {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.lipslay.customer.live.simulcast.camera")

    @Published var cameraPosition: AVCaptureDevice.Position = .front
    @Published var isMicMuted: Bool = false
    @Published var permissionStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published var isCameraUnavailable: Bool = false
    @Published var isRunning: Bool = false

    func start() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        DispatchQueue.main.async {
            self.permissionStatus = status
        }

        switch status {
        case .authorized:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                    guard let self else { return }
                    let pos = self.cameraPosition
                    self.sessionQueue.async {
                        self.configureAndStartSession(position: pos)
                    }
                }
            } else {
                let pos = cameraPosition
                sessionQueue.async { [weak self] in
                    self?.configureAndStartSession(position: pos)
                }
            }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                let updated = AVCaptureDevice.authorizationStatus(for: .video)
                DispatchQueue.main.async {
                    self.permissionStatus = updated
                }
                guard granted else { return }
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                    guard let self else { return }
                    let pos = self.cameraPosition
                    self.sessionQueue.async {
                        self.configureAndStartSession(position: pos)
                    }
                }
            }
        case .denied, .restricted:
            break
        @unknown default:
            break
        }
    }

    func flipCamera() {
        let next: AVCaptureDevice.Position = (cameraPosition == .front) ? .back : .front
        DispatchQueue.main.async {
            self.cameraPosition = next
        }
        guard permissionStatus == .authorized else { return }
        sessionQueue.async { [weak self] in
            self?.configureAndStartSession(position: next)
        }
    }

    func toggleMicMute() {
        let nextMuted = !isMicMuted
        DispatchQueue.main.async {
            self.isMicMuted = nextMuted
        }
        guard permissionStatus == .authorized else { return }
        sessionQueue.async { [weak self] in
            self?.applyAudioMuteState(muted: nextMuted)
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            DispatchQueue.main.async {
                self.isRunning = false
            }
        }
    }

    private func configureAndStartSession(position: AVCaptureDevice.Position) {
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
            ?? AVCaptureDevice.default(for: .video)

        guard let videoDevice = device else {
            DispatchQueue.main.async {
                self.isCameraUnavailable = true
                self.isRunning = false
            }
            return
        }

        session.beginConfiguration()
        if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }

        for input in session.inputs {
            session.removeInput(input)
        }

        do {
            let videoInput = try AVCaptureDeviceInput(device: videoDevice)
            if session.canAddInput(videoInput) {
                session.addInput(videoInput)
            }
        } catch {
            session.commitConfiguration()
            DispatchQueue.main.async {
                self.isCameraUnavailable = true
                self.isRunning = false
            }
            return
        }

        if !isMicMuted,
           AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let audioDevice = AVCaptureDevice.default(for: .audio),
           let audioInput = try? AVCaptureDeviceInput(device: audioDevice),
           session.canAddInput(audioInput) {
            session.addInput(audioInput)
        }

        session.commitConfiguration()

        if !session.isRunning {
            session.startRunning()
        }

        DispatchQueue.main.async {
            self.isCameraUnavailable = false
            self.isRunning = self.session.isRunning
        }
    }

    private func applyAudioMuteState(muted: Bool) {
        session.beginConfiguration()
        for input in session.inputs {
            if let deviceInput = input as? AVCaptureDeviceInput, deviceInput.device.hasMediaType(.audio) {
                session.removeInput(deviceInput)
            }
        }
        if !muted,
           AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let audioDevice = AVCaptureDevice.default(for: .audio),
           let audioInput = try? AVCaptureDeviceInput(device: audioDevice),
           session.canAddInput(audioInput) {
            session.addInput(audioInput)
        }
        session.commitConfiguration()
    }
}

/// `UIViewRepresentable` live stage preview using `AVCaptureVideoPreviewLayer`.
struct CustomerLiveCameraStagePreview: UIViewRepresentable {
    let session: AVCaptureSession
    var videoGravity: AVLayerVideoGravity = .resizeAspect

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass {
            AVCaptureVideoPreviewLayer.self
        }

        var previewLayer: AVCaptureVideoPreviewLayer {
            // Safe cast guaranteed by `layerClass`.
            layer as! AVCaptureVideoPreviewLayer
        }
    }

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = videoGravity
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
        uiView.previewLayer.videoGravity = videoGravity
    }
}

struct LiveSimulcastChatMessage: Identifiable, Equatable {
    let id: String
    let senderName: String
    let text: String
    let timeLabel: String
}

enum LiveStageMode: String, CaseIterable, Identifiable {
    case solo = "solo"
    case cohost = "cohost"
    case pk = "pk"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .solo: return "Solo Stage"
        case .cohost: return "4-Seat Grid"
        case .pk: return "Live Match"
        }
    }

    var icon: String {
        switch self {
        case .solo: return "person.crop.square.fill"
        case .cohost: return "square.grid.2x2.fill"
        case .pk: return "bolt.horizontal.circle.fill"
        }
    }
}

struct LiveCoHostSeat: Identifiable, Equatable {
    let id: Int
    var isHost: Bool
    var guestName: String
    var guestHandle: String
    var isOccupied: Bool
    var isMuted: Bool

    static let initialSeats: [LiveCoHostSeat] = [
        LiveCoHostSeat(id: 1, isHost: true, guestName: "You (Host)", guestHandle: "host", isOccupied: true, isMuted: false),
        LiveCoHostSeat(id: 2, isHost: false, guestName: "", guestHandle: "", isOccupied: false, isMuted: false),
        LiveCoHostSeat(id: 3, isHost: false, guestName: "", guestHandle: "", isOccupied: false, isMuted: false),
        LiveCoHostSeat(id: 4, isHost: false, guestName: "", guestHandle: "", isOccupied: false, isMuted: false)
    ]
}

/// Multi-Platform Live Simulcast Studio Sheet (1:1 parity with Android `LiveSimulcastHubSheet`).
/// Endpoints:
///  - `GET /v1/universal/partner-network/live-studio`
///  - `POST /v1/universal/partner-network/live-studio/destinations/batch-save`
///  - `POST /v1/universal/partner-network/live-studio/sessions`
///  - `POST /v1/universal/partner-network/live-studio/sessions/{id}/action`
///  - `GET /v1/universal/partner-network/live-studio/watch/{slug}`
///  - `POST /v1/universal/partner-network/live-studio/watch/{slug}/interact`
///  - `POST /v1/universal/partner-network/live-studio/watch/{slug}/pk-relay-token`
/// Supported destinations: `lipslay_live`, `tiktok_live`, `instagram_live`, `youtube_live`, `facebook_live`, `custom_rtmp`.
struct LiveSimulcastHubSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = SessionStore.shared

    struct SimulcastDestinationItem: Identifiable, Equatable {
        let id: String // platform slug
        let title: String
        let icon: String
        let accentHex: UInt32
        let requiresRtmpCredentials: Bool
        var isEnabled: Bool
        var rtmpUrl: String
        var streamKey: String
        var accountLabel: String = "Primary"
        var appScheme: String = ""
        var revealKey: Bool = false

        var isPlatformAppInstalled: Bool {
            guard !appScheme.isEmpty, let url = URL(string: appScheme) else { return false }
            return UIApplication.shared.canOpenURL(url)
        }

        static let defaults: [SimulcastDestinationItem] = [
            SimulcastDestinationItem(
                id: "lipslay_live",
                title: "✨ Lipslay Live (In-App HD)",
                icon: "sparkles.tv.fill",
                accentHex: 0xE11D48,
                requiresRtmpCredentials: false,
                isEnabled: true,
                rtmpUrl: "rtmps://live.lipslay.ae/app",
                streamKey: ""
            ),
            SimulcastDestinationItem(
                id: "tiktok_live",
                title: "🎵 TikTok Live",
                icon: "music.note.tv.fill",
                accentHex: 0x00F2EA,
                requiresRtmpCredentials: true,
                isEnabled: false,
                rtmpUrl: "rtmps://push.tiktok.com/live/",
                streamKey: "",
                appScheme: "snssdk1233://"
            ),
            SimulcastDestinationItem(
                id: "instagram_live",
                title: "📸 Instagram Live",
                icon: "camera.aperture",
                accentHex: 0xE1306C,
                requiresRtmpCredentials: true,
                isEnabled: false,
                rtmpUrl: "rtmps://live-upload.instagram.com:443/rtmp/",
                streamKey: "",
                appScheme: "instagram://"
            ),
            SimulcastDestinationItem(
                id: "youtube_live",
                title: "▶️ YouTube Live",
                icon: "play.rectangle.fill",
                accentHex: 0xFF0000,
                requiresRtmpCredentials: true,
                isEnabled: false,
                rtmpUrl: "rtmp://a.rtmp.youtube.com/live2",
                streamKey: "",
                appScheme: "youtube://"
            ),
            SimulcastDestinationItem(
                id: "facebook_live",
                title: "📘 Facebook Live",
                icon: "person.2.wave.2.fill",
                accentHex: 0x1877F2,
                requiresRtmpCredentials: true,
                isEnabled: false,
                rtmpUrl: "rtmps://live-api-s.facebook.com:443/rtmp/",
                streamKey: "",
                appScheme: "fb://"
            ),
            SimulcastDestinationItem(
                id: "twitch_live",
                title: "🎮 Twitch Live",
                icon: "gamecontroller.fill",
                accentHex: 0x9146FF,
                requiresRtmpCredentials: true,
                isEnabled: false,
                rtmpUrl: "rtmp://live.twitch.tv/app/",
                streamKey: "",
                appScheme: "twitch://"
            ),
            SimulcastDestinationItem(
                id: "kick_live",
                title: "⚡ Kick Live",
                icon: "bolt.fill",
                accentHex: 0x22C55E,
                requiresRtmpCredentials: true,
                isEnabled: false,
                rtmpUrl: "rtmps://fa723fc1b171.global-contribute.live-video.net/app/",
                streamKey: ""
            ),
            SimulcastDestinationItem(
                id: "custom_rtmp",
                title: "🔗 Custom RTMP Server",
                icon: "antenna.radiowaves.left.and.right",
                accentHex: 0x10B981,
                requiresRtmpCredentials: true,
                isEnabled: false,
                rtmpUrl: "",
                streamKey: ""
            )
        ]
    }

    @State private var destinations: [SimulcastDestinationItem] = SimulcastDestinationItem.defaults
    @State private var streamTitle: String = ""
    @State private var activeSessionId: String = ""
    @State private var activeSessionSlug: String = ""
    @State private var activeSessionStatus: String = ""
    @State private var activeIngestUrl: String = ""
    @State private var isSessionPaused: Bool = false
    @State private var isPerformingSessionAction: Bool = false
    @State private var isLoading = true
    @State private var isSavingDestinations = false
    @State private var isStartingSession = false
    @State private var statusBanner: String?
    @State private var errorBanner: String?

    @State private var stageMode: LiveStageMode = .solo
    @State private var coHostSeats: [LiveCoHostSeat] = LiveCoHostSeat.initialSeats
    @State private var inviteSeatTarget: LiveCoHostSeat?
    @State private var inviteGuestInput: String = ""

    @State private var pkOpponentName: String = ""
    @State private var pkHostScore: Int = 0
    @State private var pkOpponentScore: Int = 0
    @State private var pkRemainingSeconds: Int = 300
    @State private var pkDurationSeconds: Int = 300
    @State private var pkIsActive: Bool = false
    @State private var pkIs2v2Mode: Bool = false
    @State private var pkIntroBanner: String? = nil
    @State private var pkSpeedPrompt: String = ""
    @State private var pkSpeedRemainingSec: Int = 0
    @State private var pkStunRemainingSec: Int = 0
    @State private var pkGiftTargetSide: String = "host"
    @State private var pkActiveDareText: String = ""
    @State private var pkDoublePointsActive: Bool = false
    @State private var pkRelayToken: String = ""
    @State private var isStartingPkBattle: Bool = false
    @State private var pkTimerTask: Task<Void, Never>?
    @State private var cameraGravityMode: String = "Nat" // Fit | Nat | Fill

    @StateObject private var cameraController = CustomerLiveCameraStageController()
    @State private var liveChatMessages: [LiveSimulcastChatMessage] = []
    @State private var liveChatDraft: String = ""
    @State private var isSendingLiveChat = false
    @State private var liveChatError: String?
    @State private var liveChatPollTask: Task<Void, Never>?

    private let api = AppEnvironment.shared.api

    private var effectiveWatchSlug: String {
        let s = activeSessionSlug.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? activeSessionId : s
    }

    private var enabledDestinations: [SimulcastDestinationItem] {
        destinations.filter(\.isEnabled)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    heroHeaderCard

                    // Interactive Stage Mode Switcher (Solo / 4-Seat Co-Host / PK Battle)
                    stageModeSwitcher

                    // Native Interactive Live Stage (Solo Camera / 4-Seat Co-Host Grid / PK Battle Arena)
                    switch stageMode {
                    case .solo:
                        liveCameraStageCard
                    case .cohost:
                        coHostGridStageCard
                    case .pk:
                        pkBattleArenaStageCard
                    }

                    if let status = statusBanner {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundColor(LipslayPalette.emerald)
                            Text(status)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(LipslayPalette.ink)
                            Spacer()
                            Button { statusBanner = nil } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                                    .foregroundColor(LipslayPalette.mute)
                            }
                        }
                        .padding(12)
                        .background(LipslayPalette.emerald.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    }

                    if let err = errorBanner {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(LipslayPalette.danger)
                            Text(err)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(LipslayPalette.danger)
                            Spacer()
                        }
                        .padding(12)
                        .background(LipslayPalette.danger.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    }

                    if !activeSessionId.isEmpty {
                        activeBroadcastCard
                    }

                    // Stream Title Card
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Broadcast Title")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.ink)
                        TextField("e.g. Dubai Bridal Glow & 24-Shade Nail Live Demo ✨", text: $streamTitle)
                            .padding(12)
                            .background(LipslayPalette.pageBg)
                            .overlay(RoundedRectangle(cornerRadius: Radius.xs).stroke(LipslayPalette.border, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                    }
                    .padding(14)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                    // Simulcast Destinations List
                    HStack(spacing: 8) {
                        Text("Simulcast (\(destinations.count) Channels)")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(LipslayPalette.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 4)
                        Button {
                            let newIdx = destinations.filter { $0.id.hasPrefix("custom_rtmp") }.count + 1
                            destinations.append(
                                SimulcastDestinationItem(
                                    id: "custom_rtmp_\(newIdx)",
                                    title: "➕ Extra Channel #\(newIdx)",
                                    icon: "plus.circle.fill",
                                    accentHex: 0x0EA5E9,
                                    requiresRtmpCredentials: true,
                                    isEnabled: true,
                                    rtmpUrl: "",
                                    streamKey: "",
                                    accountLabel: "Account #\(newIdx)"
                                )
                            )
                        } label: {
                            Label("+ Account", systemImage: "plus.circle")
                                .font(.caption.weight(.bold))
                                .foregroundColor(LipslayPalette.coral)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.trailing, 4)
                        Button {
                            Task { await saveDestinationsBatch(showFeedback: true) }
                        } label: {
                            if isSavingDestinations {
                                ProgressView().scaleEffect(0.8)
                            } else {
                                Label("Save Keys", systemImage: "checkmark.icloud.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(LipslayPalette.navBlue)
                            }
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(isSavingDestinations)
                    }

                    if isLoading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading Live Simulcast Studio…")
                                .font(.bodySmall)
                                .foregroundColor(LipslayPalette.mute)
                        }
                        .padding(.vertical, 16)
                    } else {
                        ForEach($destinations) { $dest in
                            destinationCard(dest: $dest)
                        }
                    }

                    LipslayPrimaryButton(
                        title: activeSessionId.isEmpty
                            ? "📡 Start Live Simulcast (\(enabledDestinations.count) Channel\(enabledDestinations.count == 1 ? "" : "s"))"
                            : "🔄 Update Live Simulcast Session",
                        icon: "dot.radiowaves.left.and.right",
                        enabled: !enabledDestinations.isEmpty && !isStartingSession,
                        busy: isStartingSession
                    ) {
                        Task { await startSimulcastSession() }
                    }

                    // Live Session Chat Stream
                    liveSessionChatCard
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("📡 Live Simulcast Hub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                cameraController.start()
            }
            .onDisappear {
                cameraController.stop()
                liveChatPollTask?.cancel()
                liveChatPollTask = nil
                pkTimerTask?.cancel()
                pkTimerTask = nil
            }
            .alert("Invite Co-Host to Seat \(inviteSeatTarget?.id ?? 2)", isPresented: Binding(
                get: { inviteSeatTarget != nil },
                set: { if !$0 { inviteSeatTarget = nil; inviteGuestInput = "" } }
            )) {
                TextField("Guest name or @handle", text: $inviteGuestInput)
                Button("Invite") {
                    if let target = inviteSeatTarget {
                        let guest = inviteGuestInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        inviteSeatTarget = nil
                        inviteGuestInput = ""
                        if !guest.isEmpty {
                            Task { await inviteCoHost(to: target.id, guest: guest) }
                        }
                    }
                }
                Button("Cancel", role: .cancel) {
                    inviteSeatTarget = nil
                    inviteGuestInput = ""
                }
            } message: {
                Text("Enter the specialist or guest handle to join your 4-seat live room.")
            }
            .task {
                if streamTitle.isEmpty {
                    let host = session.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    streamTitle = host.isEmpty ? "Lipslay Beauty & Salon Live" : "\(host) • Live on Lipslay"
                }
                await loadStudioState()
                if !activeSessionId.isEmpty {
                    startLiveChatPolling()
                }
            }
        }
        .presentationDetents([.large])
    }

    private var heroHeaderCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("📡 MULTI-NETWORK LIVE STUDIO")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundColor(LipslayPalette.luxeGoldChampagne)
                    .kerning(0.7)
                Spacer()
                Text("\(enabledDestinations.count)/\(destinations.count) ACTIVE")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(LipslayPalette.coral)
                    .clipShape(Capsule())
            }
            Text("Stream Once, Broadcast Everywhere")
                .font(.titleMedium)
                .foregroundColor(.white)
            Text("Go live simultaneously on Lipslay Live, TikTok, Instagram, YouTube, Facebook, Twitch, Kick & Custom RTMP.")
                .font(.caption)
                .foregroundColor(.white.opacity(0.84))
        }
        .padding(16)
        .background(LipslayGradients.heroNavy)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private var stageModeSwitcher: some View {
        HStack(spacing: 8) {
            ForEach(LiveStageMode.allCases) { mode in
                let active = stageMode == mode
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        stageMode = mode
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode.icon)
                            .font(.system(size: 11, weight: .bold))
                        Text(mode.title)
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundColor(active ? .white : LipslayPalette.ink)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(active ? LipslayPalette.coral : LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                            .stroke(active ? LipslayPalette.coral : LipslayPalette.border, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var coHostGridStageCard: some View {
        let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Multi-Guest 4-Seat Co-Host Stage", systemImage: "person.3.sequence.fill")
                    .font(.caption.weight(.bold))
                    .foregroundColor(LipslayPalette.ink)
                Spacer()
                Text("\(coHostSeats.filter(\.isOccupied).count)/4 SEATS")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(LipslayPalette.coral)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(LipslayPalette.coral.opacity(0.12))
                    .clipShape(Capsule())
            }

            LazyVGrid(columns: cols, spacing: 8) {
                ForEach(coHostSeats) { seat in
                    coHostSeatCard(seat)
                }
            }
        }
        .padding(12)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(activeSessionId.isEmpty ? LipslayPalette.border : LipslayPalette.coral, lineWidth: 1.2)
        )
    }

    private func coHostSeatCard(_ seat: LiveCoHostSeat) -> some View {
        ZStack {
            if seat.isHost {
                if cameraController.permissionStatus == .authorized && !cameraController.isCameraUnavailable {
                    CustomerLiveCameraStagePreview(session: cameraController.session)
                } else {
                    Color(hex: 0x0F172A)
                }
                VStack {
                    HStack {
                        Text("SEAT 1 • HOST")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundColor(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(LipslayPalette.coral)
                            .clipShape(Capsule())
                        Spacer()
                    }
                    Spacer()
                    HStack {
                        Button {
                            cameraController.toggleMicMute()
                        } label: {
                            Image(systemName: cameraController.isMicMuted ? "mic.slash.fill" : "mic.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(.white)
                                .frame(width: 28, height: 28)
                                .background(cameraController.isMicMuted ? LipslayPalette.danger : Color.black.opacity(0.6))
                                .clipShape(Circle())
                        }
                        Spacer()
                        Button {
                            cameraController.flipCamera()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(.white)
                                .frame(width: 28, height: 28)
                                .background(Color.black.opacity(0.6))
                                .clipShape(Circle())
                        }
                    }
                }
                .padding(8)
            } else if seat.isOccupied {
                VStack(spacing: 6) {
                    HStack {
                        Text("SEAT \(seat.id)")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundColor(.white.opacity(0.85))
                        Spacer()
                        if seat.isMuted {
                            Image(systemName: "mic.slash.fill")
                                .font(.caption2)
                                .foregroundColor(LipslayPalette.danger)
                        }
                    }
                    Spacer()
                    Circle()
                        .fill(LipslayPalette.coral.opacity(0.24))
                        .frame(width: 38, height: 38)
                        .overlay(
                            Text(String(seat.guestName.prefix(2)).uppercased())
                                .font(.caption.weight(.heavy))
                                .foregroundColor(.white)
                        )
                    Text(seat.guestName)
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        Button {
                            Task { await toggleSeatMute(seat.id) }
                        } label: {
                            Image(systemName: seat.isMuted ? "mic.slash.fill" : "mic.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(.white)
                                .frame(width: 26, height: 26)
                                .background(seat.isMuted ? LipslayPalette.danger : Color.white.opacity(0.18))
                                .clipShape(Circle())
                        }
                        Button {
                            Task { await removeCoHost(seat.id) }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(.white)
                                .frame(width: 26, height: 26)
                                .background(Color.white.opacity(0.18))
                                .clipShape(Circle())
                        }
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(hex: 0x1E293B))
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "person.badge.plus")
                        .font(.title3)
                        .foregroundColor(LipslayPalette.luxeGoldChampagne)
                    Text("Seat \(seat.id)")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.white.opacity(0.8))
                    Button {
                        inviteGuestInput = ""
                        inviteSeatTarget = seat
                    } label: {
                        Text("Invite Co-Host")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(LipslayPalette.coral)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(hex: 0x0F172A))
            }
        }
        .frame(height: 136)
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }

    private var pkBattleArenaStageCard: some View {
        let totalPk = max(1, pkHostScore + pkOpponentScore)
        let hostRatio = pkHostScore == pkOpponentScore ? 0.5 : min(0.85, max(0.15, Double(pkHostScore) / Double(totalPk)))
        let isDouble = pkDoublePointsActive || (pkIsActive && pkRemainingSeconds <= 60)

        return VStack(spacing: 10) {
            // Lipslay Live Match Arena Scoreboard & Timer
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.horizontal.circle.fill")
                        .foregroundColor(LipslayPalette.luxeGoldChampagne)
                    Text("LIPSLAY LIVE MATCH ARENA")
                        .font(.system(size: 10.5, weight: .heavy))
                        .foregroundColor(.white)
                }
                Spacer()
                Button {
                    pkIs2v2Mode.toggle()
                } label: {
                    Text(pkIs2v2Mode ? "2v2 Quad" : "1v1 Split")
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.18))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                if isDouble {
                    Text("🔥 2X")
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundColor(Color(hex: 0x0F172A))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(LipslayPalette.luxeGoldChampagne)
                        .clipShape(Capsule())
                }
                Text(String(format: "%02d:%02d", pkRemainingSeconds / 60, pkRemainingSeconds % 60))
                    .font(.system(size: 12, weight: .heavy, design: .monospaced))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(pkIsActive ? Color.red : Color.white.opacity(0.16))
                    .clipShape(Capsule())
            }

            if let intro = pkIntroBanner, !intro.isEmpty {
                Text(intro)
                    .font(.system(size: 12, weight: .black))
                    .foregroundColor(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(LipslayPalette.luxeGoldChampagne)
                    .clipShape(Capsule())
            }

            if pkSpeedRemainingSec > 0 && !pkSpeedPrompt.isEmpty {
                Text("⚡ SPEED CHALLENGE (\(pkSpeedRemainingSec)s): \(pkSpeedPrompt)")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(LipslayPalette.coral)
                    .clipShape(Capsule())
            }

            if !pkActiveDareText.isEmpty {
                Text("🎯 DARE: \(pkActiveDareText)")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(LipslayPalette.luxeGoldChampagne)
            }

            // Dual Score Progress Bar
            VStack(spacing: 4) {
                HStack {
                    Text("YOU: \(pkHostScore) pts")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundColor(.white)
                    Spacer()
                    Text("VS")
                        .font(.system(size: 10, weight: .black))
                        .foregroundColor(LipslayPalette.luxeGoldChampagne)
                    Spacer()
                    Text("\(pkOpponentName.isEmpty ? "RIVAL" : pkOpponentName.uppercased()): \(pkOpponentScore) pts")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundColor(.white)
                }

                GeometryReader { geo in
                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(LipslayPalette.coral)
                            .frame(width: geo.size.width * hostRatio)
                        Rectangle()
                            .fill(Color(hex: 0x2563EB))
                    }
                }
                .frame(height: 10)
                .clipShape(Capsule())
            }

            // Split-Screen Dual Host Visuals
            HStack(spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    if cameraController.permissionStatus == .authorized && !cameraController.isCameraUnavailable {
                        CustomerLiveCameraStagePreview(session: cameraController.session)
                    } else {
                        Color(hex: 0x1E293B)
                    }
                    Text(session.name.isEmpty ? "You (Host)" : session.name)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.6))
                        .clipShape(Capsule())
                        .padding(6)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                ZStack {
                    Color(hex: 0x1E293B)
                    VStack(spacing: 6) {
                        Image(systemName: pkIsActive ? "sparkles.tv.fill" : "person.crop.circle.badge.questionmark")
                            .font(.title2)
                            .foregroundColor(LipslayPalette.luxeGoldChampagne)
                        Text(pkOpponentName.isEmpty ? "Challenger Host" : pkOpponentName)
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(pkIsActive ? "Connected via PK Relay" : "Enter handle below to battle")
                            .font(.system(size: 9.5))
                            .foregroundColor(.white.opacity(0.75))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 6)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
            }

            // Match Duration + Power-Ups (3m/5m/10m, Speed, Stun, Gift Target, Spin Dare)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach([180, 300, 600], id: \.self) { secs in
                        Button {
                            pkDurationSeconds = secs
                            if !pkIsActive { pkRemainingSeconds = secs }
                        } label: {
                            Text("\(secs / 60)m")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(pkDurationSeconds == secs ? .black : .white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(pkDurationSeconds == secs ? LipslayPalette.luxeGoldChampagne : Color.white.opacity(0.14))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        pkSpeedPrompt = "20 Roses in 30s!"
                        pkSpeedRemainingSec = 30
                    } label: {
                        Text("⚡ Speed")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Color.orange.opacity(0.85))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        pkStunRemainingSec = 15
                    } label: {
                        Text(pkStunRemainingSec > 0 ? "🛡 Stun \(pkStunRemainingSec)s" : "🔨 Stun")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Color.purple.opacity(0.85))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        pkGiftTargetSide = (pkGiftTargetSide == "host") ? "rival" : "host"
                    } label: {
                        Text(pkGiftTargetSide == "host" ? "🎁 Gift You" : "🎁 Gift Rival")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Color.blue.opacity(0.75))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        let dares = ["Glam Lip Sync 15s", "Sing 1 Line Live", "Apply Glitter Highlight", "Shoutout Top Gifter"]
                        pkActiveDareText = dares.randomElement() ?? "Glam Challenge!"
                    } label: {
                        Text("🎡 Spin Dare")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(LipslayPalette.luxeGoldChampagne)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Opponent Input + PK Relay Trigger
            HStack(spacing: 8) {
                TextField("Challenger @handle or room slug", text: $pkOpponentName)
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .background(Color.white.opacity(0.12))
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                Button {
                    pkDoublePointsActive.toggle()
                } label: {
                    Text("2X")
                        .font(.caption.weight(.heavy))
                        .foregroundColor(pkDoublePointsActive ? Color(hex: 0x0F172A) : .white)
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .background(pkDoublePointsActive ? LipslayPalette.luxeGoldChampagne : Color.white.opacity(0.16))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                Button {
                    Task { await startPkBattle() }
                } label: {
                    HStack(spacing: 4) {
                        if isStartingPkBattle {
                            ProgressView().scaleEffect(0.7).tint(.white)
                        } else {
                            Text(pkIsActive ? "Reset Match" : "Start Match")
                                .font(.caption.weight(.heavy))
                        }
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(LipslayPalette.coral)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(isStartingPkBattle)
            }
        }
        .padding(12)
        .background(LipslayGradients.heroNavy)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private var liveCameraStageCard: some View {
        ZStack {
            if cameraController.permissionStatus == .denied || cameraController.permissionStatus == .restricted {
                VStack(spacing: 10) {
                    Image(systemName: "video.slash.fill")
                        .font(.system(size: 36))
                        .foregroundColor(.white.opacity(0.8))
                    Text("Camera Access Required")
                        .font(.titleSmall)
                        .foregroundColor(.white)
                    Text("Enable Camera & Microphone permissions in iOS Settings to preview and broadcast your Live Simulcast stage.")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label("Open Settings", systemImage: "gear")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(LipslayPalette.coral)
                            .clipShape(Capsule())
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(hex: 0x0F172A))
            } else if cameraController.isCameraUnavailable {
                VStack(spacing: 10) {
                    Image(systemName: "camera.metering.unknown")
                        .font(.system(size: 36))
                        .foregroundColor(LipslayPalette.luxeGoldChampagne)
                    Text("Camera Preview Unavailable")
                        .font(.titleSmall)
                        .foregroundColor(.white)
                    Text("Live AVCaptureSession camera feed activates automatically on physical iPhone / iPad hardware.")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(hex: 0x0F172A))
            } else {
                CustomerLiveCameraStagePreview(
                    session: cameraController.session,
                    videoGravity: cameraGravityMode == "Fill" ? .resizeAspectFill : .resizeAspect
                )
            }

            // Stage Overlay Badges & Controls
            VStack {
                HStack {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(activeSessionId.isEmpty ? LipslayPalette.emerald : Color.red)
                            .frame(width: 8, height: 8)
                        Text(activeSessionId.isEmpty ? "STUDIO STAGE READY" : "ON AIR • LIVE")
                            .font(.system(size: 10.5, weight: .heavy))
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.58))
                    .clipShape(Capsule())

                    Spacer()

                    Button {
                        cameraGravityMode = cameraGravityMode == "Fit" ? "Nat" : (cameraGravityMode == "Nat" ? "Fill" : "Fit")
                    } label: {
                        Text(cameraGravityMode)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Text(cameraController.cameraPosition == .front ? "Front Cam" : "Back Cam")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white.opacity(0.9))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Capsule())
                }

                Spacer()

                HStack {
                    if cameraController.isMicMuted {
                        Label("Mic Muted", systemImage: "mic.slash.fill")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(LipslayPalette.danger.opacity(0.88))
                            .clipShape(Capsule())
                    }
                    Spacer()
                    HStack(spacing: 10) {
                        Button {
                            cameraController.toggleMicMute()
                        } label: {
                            Image(systemName: cameraController.isMicMuted ? "mic.slash.fill" : "mic.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 38, height: 38)
                                .background(cameraController.isMicMuted ? LipslayPalette.danger : Color.black.opacity(0.6))
                                .clipShape(Circle())
                        }
                        .accessibilityLabel(cameraController.isMicMuted ? "Unmute Microphone" : "Mute Microphone")

                        Button {
                            cameraController.flipCamera()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 38, height: 38)
                                .background(Color.black.opacity(0.6))
                                .clipShape(Circle())
                        }
                        .accessibilityLabel("Flip Camera")
                    }
                }
            }
            .padding(12)
        }
        .frame(height: 270)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(activeSessionId.isEmpty ? LipslayPalette.border : LipslayPalette.coral, lineWidth: 1.5)
        )
    }

    private var liveSessionChatCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Live Session Chat Stream", systemImage: "bubble.left.and.bubble.right.fill")
                    .font(.titleSmall)
                    .foregroundColor(LipslayPalette.ink)
                Spacer()
                if !activeSessionId.isEmpty {
                    Button {
                        Task { await loadLiveChatMessages() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.bold))
                            .foregroundColor(LipslayPalette.navBlue)
                    }
                }
            }

            if liveChatMessages.isEmpty {
                Text(activeSessionId.isEmpty
                     ? "Start your Live Simulcast above to receive and reply to live viewer chat."
                     : "No live viewer comments yet. Say hello to your viewers!")
                    .font(.caption)
                    .foregroundColor(LipslayPalette.mute)
                    .padding(.vertical, 8)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(liveChatMessages.suffix(12)) { msg in
                        HStack(alignment: .top, spacing: 6) {
                            Text(msg.senderName)
                                .font(.caption.weight(.bold))
                                .foregroundColor(LipslayPalette.coral)
                            Text(msg.text)
                                .font(.caption)
                                .foregroundColor(LipslayPalette.ink)
                            Spacer()
                            if !msg.timeLabel.isEmpty {
                                Text(msg.timeLabel)
                                    .font(.system(size: 9.5))
                                    .foregroundColor(LipslayPalette.mute)
                            }
                        }
                        .padding(8)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            if let chatErr = liveChatError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundColor(LipslayPalette.danger)
                    Text(chatErr)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(LipslayPalette.danger)
                }
                .padding(.vertical, 2)
            }

            HStack(spacing: 8) {
                TextField(activeSessionId.isEmpty ? "Start live session to chat…" : "Reply to live viewers…", text: $liveChatDraft)
                    .font(.caption)
                    .padding(10)
                    .background(LipslayPalette.pageBg)
                    .overlay(RoundedRectangle(cornerRadius: Radius.xs).stroke(LipslayPalette.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                    .disabled(activeSessionId.isEmpty)

                Button {
                    Task { await sendLiveChatMessage() }
                } label: {
                    if isSendingLiveChat {
                        ProgressView().scaleEffect(0.8)
                            .frame(width: 36, height: 36)
                    } else {
                        Image(systemName: "paperplane.fill")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .frame(width: 36, height: 36)
                            .background(activeSessionId.isEmpty ? LipslayPalette.subtle : LipslayPalette.coral)
                            .clipShape(Circle())
                    }
                }
                .disabled(activeSessionId.isEmpty || liveChatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSendingLiveChat)
            }
        }
        .padding(14)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private var activeBroadcastCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle()
                    .fill(isSessionPaused ? Color.orange : Color.red)
                    .frame(width: 9, height: 9)
                Text("LIVE SESSION #\(activeSessionId)")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundColor(LipslayPalette.coral)
                Spacer()
                StatusPill(status: isSessionPaused ? "paused" : (activeSessionStatus.isEmpty ? "live" : activeSessionStatus))
            }
            if !activeIngestUrl.isEmpty {
                HStack {
                    Text(activeIngestUrl)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(LipslayPalette.mute)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        UIPasteboard.general.string = activeIngestUrl
                        statusBanner = "Copied RTMP ingest URL to clipboard."
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(LipslayPalette.navBlue)
                    }
                }
            }
            HStack(spacing: 8) {
                Button {
                    Task {
                        await performSessionAction(isSessionPaused ? "resume" : "pause")
                    }
                } label: {
                    Label(isSessionPaused ? "Resume" : "Pause", systemImage: isSessionPaused ? "play.fill" : "pause.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(LipslayPalette.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(LipslayPalette.pageBg)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isPerformingSessionAction)

                Button {
                    Task { await performSessionAction("pin_offer") }
                } label: {
                    Label("Pin Offer", systemImage: "pin.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(LipslayPalette.navBlue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(LipslayPalette.pageBg)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isPerformingSessionAction)

                Spacer()

                Button(role: .destructive) {
                    Task { await performSessionAction("end") }
                } label: {
                    Label("End Live", systemImage: "stop.circle.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(LipslayPalette.danger)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isPerformingSessionAction)
            }
        }
        .padding(14)
        .background(LipslayPalette.surface2)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(LipslayPalette.coral.opacity(0.5), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func destinationCard(dest: Binding<SimulcastDestinationItem>) -> some View {
        let item = dest.wrappedValue
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: item.icon)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(Color(hex: item.accentHex))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.titleSmall)
                        .foregroundColor(LipslayPalette.ink)
                    Text(item.requiresRtmpCredentials ? "RTMP Server + Stream Key" : "Native zero-latency in-app stream")
                        .font(.caption2)
                        .foregroundColor(LipslayPalette.mute)
                }
                Spacer()
                Toggle("", isOn: dest.isEnabled)
                    .labelsHidden()
                    .tint(LipslayPalette.coral)
            }

            if item.isEnabled && item.requiresRtmpCredentials {
                VStack(spacing: 8) {
                    TextField("RTMP Server URL (rtmp:// or rtmps://)", text: dest.rtmpUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 12.5, design: .monospaced))
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background(LipslayPalette.pageBg)
                        .overlay(RoundedRectangle(cornerRadius: Radius.xs).stroke(LipslayPalette.border, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))

                    HStack(spacing: 8) {
                        Group {
                            if item.revealKey {
                                TextField("Stream Key", text: dest.streamKey)
                            } else {
                                SecureField("Stream Key", text: dest.streamKey)
                            }
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 12.5, design: .monospaced))

                        Button {
                            dest.revealKey.wrappedValue.toggle()
                        } label: {
                            Image(systemName: item.revealKey ? "eye.slash.fill" : "eye.fill")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                        }

                        Button {
                            if let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                                if clip.lowercased().hasPrefix("rtmp://") || clip.lowercased().hasPrefix("rtmps://") {
                                    if let lastSlash = clip.lastIndex(of: "/"), clip.distance(from: lastSlash, to: clip.endIndex) > 8 {
                                        let possibleKey = String(clip[clip.index(after: lastSlash)...])
                                        let base = String(clip[...lastSlash])
                                        if possibleKey.count >= 6 {
                                            dest.rtmpUrl.wrappedValue = base
                                            dest.streamKey.wrappedValue = possibleKey
                                            return
                                        }
                                    }
                                    dest.rtmpUrl.wrappedValue = clip
                                } else {
                                    dest.streamKey.wrappedValue = clip
                                }
                            }
                        } label: {
                            Text("Paste")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(LipslayPalette.coral)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(LipslayPalette.coral.opacity(0.12))
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(LipslayPalette.pageBg)
                    .overlay(RoundedRectangle(cornerRadius: Radius.xs).stroke(LipslayPalette.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                }
            }
        }
        .padding(14)
        .background(LipslayPalette.surface2)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(item.isEnabled ? LipslayPalette.coral.opacity(0.45) : LipslayPalette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    // MARK: - API Integration

    @MainActor
    private func loadStudioState() async {
        isLoading = true
        defer { isLoading = false }

        guard let res = try? await api.get("/v1/universal/partner-network/live-studio") else {
            return
        }
        let root = res.json("data").object != nil ? res.json("data") : res
        let serverList = !root.jsonArray("destinations").isEmpty
            ? root.jsonArray("destinations")
            : res.jsonArray("destinations")

        if !serverList.isEmpty {
            var updated = destinations
            for srv in serverList {
                let platform = srv.string("platform", default: srv.string("channel", default: srv.string("key"))).lowercased()
                guard let idx = updated.firstIndex(where: { $0.id == platform }) else { continue }
                updated[idx].isEnabled = srv.bool("is_enabled", default: srv.bool("enabled", default: updated[idx].isEnabled))
                let srvUrl = srv.string("rtmp_url", default: srv.string("server_url", default: srv.string("ingest_url")))
                if !srvUrl.isEmpty {
                    updated[idx].rtmpUrl = srvUrl
                }
                let srvKey = srv.string("stream_key", default: srv.string("key_value"))
                if !srvKey.isEmpty {
                    updated[idx].streamKey = srvKey
                }
            }
            destinations = updated
        }

        let activeObj = root.json("active_session").object != nil
            ? root.json("active_session")
            : root.json("session")
        if activeObj.object != nil {
            let sid = activeObj.string("id", default: activeObj.string("session_id"))
            if !sid.isEmpty && sid != "0" {
                activeSessionId = sid
                let slug = activeObj.string("slug", default: root.string("slug"))
                activeSessionSlug = slug.isEmpty ? sid : slug
                activeSessionStatus = activeObj.string("status", default: "live")
                isSessionPaused = activeSessionStatus.lowercased() == "paused"
                activeIngestUrl = activeObj.string("ingest_url", default: activeObj.string("rtmp_ingest_url", default: root.string("ingest_url")))
                let existingTitle = activeObj.string("title")
                if !existingTitle.isEmpty {
                    streamTitle = existingTitle
                }
            }
        }
    }

    @MainActor
    @discardableResult
    private func saveDestinationsBatch(showFeedback: Bool) async -> Bool {
        isSavingDestinations = true
        errorBanner = nil
        defer { isSavingDestinations = false }

        let batchPayload: [[String: Any]] = destinations.map { d in
            [
                "allow_multiple": true,
                "create_new": true,
                "account_label": d.accountLabel,
                "platform": d.id,
                "channel": d.id,
                "enabled": d.isEnabled,
                "is_enabled": d.isEnabled,
                "rtmp_url": d.rtmpUrl.trimmingCharacters(in: .whitespacesAndNewlines),
                "server_url": d.rtmpUrl.trimmingCharacters(in: .whitespacesAndNewlines),
                "stream_key": d.streamKey.trimmingCharacters(in: .whitespacesAndNewlines)
            ]
        }

        do {
            _ = try await api.post("/v1/universal/partner-network/live-studio/destinations/batch-save", [
                "destinations": batchPayload
            ])
            if showFeedback {
                statusBanner = "Simulcast RTMP destinations saved!"
            }
            return true
        } catch {
            errorBanner = (error as? ApiError)?.message ?? error.localizedDescription
            return false
        }
    }

    @MainActor
    private func startSimulcastSession() async {
        errorBanner = nil
        statusBanner = nil

        for d in enabledDestinations where d.requiresRtmpCredentials {
            if d.rtmpUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || d.streamKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errorBanner = "Please enter both RTMP URL and Stream Key for \(d.title), or toggle it off."
                return
            }
        }

        isStartingSession = true
        defer { isStartingSession = false }

        _ = await saveDestinationsBatch(showFeedback: false)

        let cleanTitle = streamTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Lipslay Beauty & Salon Live"
            : streamTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let activePlatforms = enabledDestinations.map(\.id)

        do {
            let res = try await api.post("/v1/universal/partner-network/live-studio/sessions", [
                "title": cleanTitle,
                "mode": stageMode.rawValue,
                "platforms": activePlatforms,
                "destinations": activePlatforms,
                "city": session.selectedCity
            ])
            let root = res.json("data").object != nil ? res.json("data") : res
            let sessObj = root.json("session").object != nil ? root.json("session") : root
            let sid = sessObj.string("id", default: sessObj.string("session_id"))
            activeSessionId = sid.isEmpty ? "LIVE" : sid
            let slug = sessObj.string("slug", default: root.string("slug"))
            activeSessionSlug = slug.isEmpty ? activeSessionId : slug
            activeSessionStatus = sessObj.string("status", default: "live")
            isSessionPaused = false
            activeIngestUrl = sessObj.string("ingest_url", default: sessObj.string("rtmp_ingest_url", default: root.string("ingest_url")))
            statusBanner = "Live Simulcast session started across \(activePlatforms.count) channel(s)!"
            startLiveChatPolling()
        } catch {
            errorBanner = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    @MainActor
    private func performSessionAction(_ action: String, extras: [String: Any] = [:]) async {
        guard !activeSessionId.isEmpty else {
            errorBanner = "Start a live session first to control the broadcast room."
            return
        }
        isPerformingSessionAction = true
        errorBanner = nil
        defer { isPerformingSessionAction = false }

        var body: [String: Any] = ["action": action]
        for (k, v) in extras { body[k] = v }

        do {
            let res = try await api.post("/v1/universal/partner-network/live-studio/sessions/\(activeSessionId)/action", body)
            if action == "end" || action == "stop" {
                liveChatPollTask?.cancel()
                liveChatPollTask = nil
                pkTimerTask?.cancel()
                pkTimerTask = nil
                activeSessionId = ""
                activeSessionSlug = ""
                activeSessionStatus = ""
                activeIngestUrl = ""
                pkIsActive = false
                statusBanner = res.string("message").isEmpty ? "Live session ended." : res.string("message")
            } else if action == "pause" {
                isSessionPaused = true
                activeSessionStatus = "paused"
                statusBanner = "Broadcast paused."
            } else if action == "resume" {
                isSessionPaused = false
                activeSessionStatus = "live"
                statusBanner = "Broadcast resumed."
            } else {
                statusBanner = res.string("message").isEmpty ? "Live room action '\(action)' applied." : res.string("message")
            }
        } catch {
            errorBanner = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    @MainActor
    private func inviteCoHost(to seatNumber: Int, guest: String) async {
        if !activeSessionId.isEmpty {
            await performSessionAction("invite_cohost", extras: ["seat": seatNumber, "guest": guest])
            guard errorBanner == nil else { return }
        }
        if let idx = coHostSeats.firstIndex(where: { $0.id == seatNumber }) {
            coHostSeats[idx].guestName = guest
            coHostSeats[idx].guestHandle = guest.replacingOccurrences(of: "@", with: "")
            coHostSeats[idx].isOccupied = true
            coHostSeats[idx].isMuted = false
            if activeSessionId.isEmpty {
                statusBanner = "\(guest) staged in Seat \(seatNumber)."
            }
        }
    }

    @MainActor
    private func toggleSeatMute(_ seatNumber: Int) async {
        guard let idx = coHostSeats.firstIndex(where: { $0.id == seatNumber }) else { return }
        let nextMuted = !coHostSeats[idx].isMuted
        if !activeSessionId.isEmpty {
            await performSessionAction("mute_seat", extras: ["seat": seatNumber, "muted": nextMuted])
            guard errorBanner == nil else { return }
        }
        coHostSeats[idx].isMuted = nextMuted
    }

    @MainActor
    private func removeCoHost(_ seatNumber: Int) async {
        guard let idx = coHostSeats.firstIndex(where: { $0.id == seatNumber }) else { return }
        if !activeSessionId.isEmpty {
            await performSessionAction("remove_seat", extras: ["seat": seatNumber])
            guard errorBanner == nil else { return }
        }
        coHostSeats[idx].guestName = ""
        coHostSeats[idx].guestHandle = ""
        coHostSeats[idx].isOccupied = false
        coHostSeats[idx].isMuted = false
    }

    @MainActor
    private func startPkBattle() async {
        guard session.isLoggedIn else {
            errorBanner = "Please sign in to start a PK Battle."
            return
        }
        guard !effectiveWatchSlug.isEmpty else {
            errorBanner = "Start your Live Session first before initiating a PK Battle."
            return
        }
        isStartingPkBattle = true
        errorBanner = nil
        defer { isStartingPkBattle = false }

        let opponent = pkOpponentName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Lipslay Challenger"
            : pkOpponentName.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let res = try await api.post("/v1/universal/partner-network/live-studio/watch/\(effectiveWatchSlug)/pk-relay-token", [
                "opponent": opponent,
                "duration_seconds": pkDurationSeconds,
                "double_points": pkDoublePointsActive,
                "mode": pkIs2v2Mode ? "2v2" : "1v1"
            ])
            let root = res.json("data").object != nil ? res.json("data") : res
            pkRelayToken = root.string("token", default: root.string("relay_token", default: root.string("pk_relay_token")))
            pkOpponentName = opponent
            pkRemainingSeconds = pkDurationSeconds
            pkHostScore = root.int("host_score", default: 0)
            pkOpponentScore = root.int("opponent_score", default: 0)
            pkIsActive = true
            pkIntroBanner = "3 · 2 · 1 · VS! MATCH LIVE"
            statusBanner = "Lipslay Live Match started with \(opponent) (\(pkDurationSeconds / 60)m timer active)!"

            pkTimerTask?.cancel()
            pkTimerTask = Task {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                await MainActor.run { pkIntroBanner = nil }
                while !Task.isCancelled && pkRemainingSeconds > 0 && pkIsActive {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { break }
                    await MainActor.run {
                        if pkSpeedRemainingSec > 0 { pkSpeedRemainingSec -= 1 }
                        if pkStunRemainingSec > 0 { pkStunRemainingSec -= 1 }
                        if pkRemainingSeconds > 0 {
                            pkRemainingSeconds -= 1
                            if pkRemainingSeconds <= 60 {
                                pkDoublePointsActive = true
                            }
                        } else {
                            pkIsActive = false
                        }
                    }
                }
            }
        } catch {
            errorBanner = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    @MainActor
    private func startLiveChatPolling() {
        liveChatPollTask?.cancel()
        guard !effectiveWatchSlug.isEmpty else { return }
        liveChatPollTask = Task {
            while !Task.isCancelled {
                await loadLiveChatMessages()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    @MainActor
    private func loadLiveChatMessages() async {
        let slug = effectiveWatchSlug
        guard !slug.isEmpty else { return }
        do {
            let res = try await api.get("/v1/universal/partner-network/live-studio/watch/\(slug)", ttlSeconds: 0)
            liveChatError = nil
            let root = res.json("data").object != nil ? res.json("data") : res
            let sessNode = root.json("session").object != nil ? root.json("session") : root
            let rows = !root.jsonArray("comments").isEmpty
                ? root.jsonArray("comments")
                : (!sessNode.jsonArray("comments").isEmpty
                    ? sessNode.jsonArray("comments")
                    : (!root.jsonArray("messages").isEmpty
                        ? root.jsonArray("messages")
                        : (!root.jsonArray("chat").isEmpty ? root.jsonArray("chat") : root.jsonArray("interactions"))))

            liveChatMessages = rows.enumerated().map { idx, row in
                let sender = row.json("user").string("name", default: row.string("sender_name", default: row.string("user_name", default: "Viewer")))
                let text = row.string("message", default: row.string("body", default: row.string("comment")))
                let time = row.string("created_at_human", default: row.string("time", default: ""))
                return LiveSimulcastChatMessage(
                    id: row.string("id", default: "live-msg-\(idx)"),
                    senderName: sender.isEmpty ? "Viewer" : sender,
                    text: text,
                    timeLabel: time
                )
            }.filter { !$0.text.isEmpty }

            let pkNode = root.json("pk").object != nil ? root.json("pk") : root.json("pk_battle")
            if pkNode.object != nil {
                let hs = pkNode.int("host_score")
                let os = pkNode.int("opponent_score")
                if hs > 0 || os > 0 {
                    pkHostScore = hs
                    pkOpponentScore = os
                }
            }
        } catch {
            liveChatError = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    @MainActor
    private func sendLiveChatMessage() async {
        let clean = liveChatDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = effectiveWatchSlug
        guard !clean.isEmpty, !slug.isEmpty else { return }
        guard session.isLoggedIn else {
            liveChatError = "Please sign in to send live chat messages."
            return
        }

        isSendingLiveChat = true
        liveChatError = nil
        defer { isSendingLiveChat = false }
        liveChatDraft = ""

        do {
            _ = try await api.post("/v1/universal/partner-network/live-studio/watch/\(slug)/interact", [
                "type": "comment",
                "message": clean
            ])
            let hostName = session.name.trimmingCharacters(in: .whitespacesAndNewlines)
            liveChatMessages.append(
                LiveSimulcastChatMessage(
                    id: "local-\(UUID().uuidString)",
                    senderName: hostName.isEmpty ? "Host" : hostName,
                    text: clean,
                    timeLabel: "Just now"
                )
            )
            await loadLiveChatMessages()
        } catch {
            liveChatDraft = clean
            let msg = (error as? ApiError)?.message ?? error.localizedDescription
            liveChatError = msg
            errorBanner = msg
        }
    }
}
