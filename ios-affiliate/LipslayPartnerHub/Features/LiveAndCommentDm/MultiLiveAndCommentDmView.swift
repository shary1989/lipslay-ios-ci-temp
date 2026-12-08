import SwiftUI
import UIKit
import AVFoundation

// MARK: - Native Live Camera Stage Preview (`AVCaptureSession` + `UIViewRepresentable`)

enum PartnerCameraStageAvailability: Equatable {
    case idle
    case starting
    case running
    case permissionDenied
    case hardwareUnavailable
}

private final class LiveCameraSessionHardware: @unchecked Sendable {
    let session = AVCaptureSession()
    var currentVideoInput: AVCaptureDeviceInput?
    var currentAudioInput: AVCaptureDeviceInput?
    var isConfigured = false
}

@MainActor
final class PartnerLiveCameraStageController: ObservableObject {
    @Published var isUsingFrontCamera: Bool = true
    @Published var isMicMuted: Bool = false
    @Published var availability: PartnerCameraStageAvailability = .idle

    private let hardware = LiveCameraSessionHardware()
    private let sessionQueue = DispatchQueue(label: "com.lipslay.partnerhub.multilive.camera")

    var captureSession: AVCaptureSession {
        hardware.session
    }

    func startIfNeeded() {
        let authStatus = AVCaptureDevice.authorizationStatus(for: .video)
        switch authStatus {
        case .authorized:
            configureAndRunSession(front: isUsingFrontCamera, micMuted: isMicMuted)
        case .notDetermined:
            availability = .starting
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if granted {
                        self.configureAndRunSession(front: self.isUsingFrontCamera, micMuted: self.isMicMuted)
                    } else {
                        self.availability = .permissionDenied
                    }
                }
            }
        case .denied, .restricted:
            availability = .permissionDenied
        @unknown default:
            availability = .hardwareUnavailable
        }
    }

    func flipCamera() {
        isUsingFrontCamera.toggle()
        let useFront = isUsingFrontCamera
        guard availability == .running else {
            startIfNeeded()
            return
        }
        let hw = hardware
        sessionQueue.async {
            let session = hw.session
            let targetPos: AVCaptureDevice.Position = useFront ? .front : .back
            guard let newDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: targetPos)
                ?? AVCaptureDevice.default(for: .video),
                  let newInput = try? AVCaptureDeviceInput(device: newDevice) else {
                return
            }
            session.beginConfiguration()
            if let existing = hw.currentVideoInput {
                session.removeInput(existing)
            }
            if session.canAddInput(newInput) {
                session.addInput(newInput)
                hw.currentVideoInput = newInput
            } else if let existing = hw.currentVideoInput, session.canAddInput(existing) {
                session.addInput(existing)
            }
            session.commitConfiguration()
        }
    }

    func toggleMicMute() {
        isMicMuted.toggle()
        let muted = isMicMuted
        let hw = hardware
        sessionQueue.async {
            let session = hw.session
            session.beginConfiguration()
            if muted {
                if let audioIn = hw.currentAudioInput {
                    session.removeInput(audioIn)
                    hw.currentAudioInput = nil
                }
            } else if hw.currentAudioInput == nil,
                      AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                      let mic = AVCaptureDevice.default(for: .audio),
                      let micInput = try? AVCaptureDeviceInput(device: mic),
                      session.canAddInput(micInput) {
                session.addInput(micInput)
                hw.currentAudioInput = micInput
            }
            session.commitConfiguration()
        }

        if !muted && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                guard granted else { return }
                Task { @MainActor [weak self] in
                    guard let self, !self.isMicMuted else { return }
                    let hw = self.hardware
                    self.sessionQueue.async {
                        let session = hw.session
                        guard hw.currentAudioInput == nil,
                              let mic = AVCaptureDevice.default(for: .audio),
                              let micInput = try? AVCaptureDeviceInput(device: mic) else { return }
                        session.beginConfiguration()
                        if session.canAddInput(micInput) {
                            session.addInput(micInput)
                            hw.currentAudioInput = micInput
                        }
                        session.commitConfiguration()
                    }
                }
            }
        }
    }

    func stopSession() {
        let hw = hardware
        sessionQueue.async {
            if hw.session.isRunning {
                hw.session.stopRunning()
            }
        }
        if availability == .running || availability == .starting {
            availability = .idle
        }
    }

    private func configureAndRunSession(front: Bool, micMuted: Bool) {
        if availability != .running {
            availability = .starting
        }
        let hw = hardware
        sessionQueue.async { [weak self] in
            let session = hw.session
            let targetPos: AVCaptureDevice.Position = front ? .front : .back
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: targetPos)
                ?? AVCaptureDevice.default(for: .video),
                  let videoInput = try? AVCaptureDeviceInput(device: camera) else {
                Task { @MainActor [weak self] in
                    self?.availability = .hardwareUnavailable
                }
                return
            }

            session.beginConfiguration()
            if session.canSetSessionPreset(.high) {
                session.sessionPreset = .high
            }
            if let oldVideo = hw.currentVideoInput {
                session.removeInput(oldVideo)
                hw.currentVideoInput = nil
            }
            if session.canAddInput(videoInput) {
                session.addInput(videoInput)
                hw.currentVideoInput = videoInput
            }

            if !micMuted,
               hw.currentAudioInput == nil,
               AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
               let mic = AVCaptureDevice.default(for: .audio),
               let audioInput = try? AVCaptureDeviceInput(device: mic),
               session.canAddInput(audioInput) {
                session.addInput(audioInput)
                hw.currentAudioInput = audioInput
            }

            session.commitConfiguration()
            hw.isConfigured = true

            if !session.isRunning {
                session.startRunning()
            }
            Task { @MainActor [weak self] in
                self?.availability = .running
            }
        }
    }
}

final class PartnerCameraPreviewContainerView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var videoPreviewLayer: AVCaptureVideoPreviewLayer {
        // Guaranteed by `layerClass` override above
        layer as! AVCaptureVideoPreviewLayer
    }
}

struct PartnerLiveCameraPreviewRepresentable: UIViewRepresentable {
    let session: AVCaptureSession
    var isFrontCamera: Bool

    func makeUIView(context: Context) -> PartnerCameraPreviewContainerView {
        let view = PartnerCameraPreviewContainerView()
        view.backgroundColor = .black
        view.clipsToBounds = true
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        view.videoPreviewLayer.session = session
        return view
    }

    func updateUIView(_ uiView: PartnerCameraPreviewContainerView, context: Context) {
        if uiView.videoPreviewLayer.session !== session {
            uiView.videoPreviewLayer.session = session
        }
        if let connection = uiView.videoPreviewLayer.connection {
            if #available(iOS 17.0, *) {
                if connection.isVideoRotationAngleSupported(90) {
                    connection.videoRotationAngle = 90
                }
            }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = isFrontCamera
            }
        }
    }
}

/// Combined container uniting `📡 Multi-Live Studio` and `💬 Viral Comment-to-DM` when presented together.
struct MultiLiveAndCommentDmView: View {
    @State private var activeSubTab: Int = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("Mode", selection: $activeSubTab) {
                Text("📡 Multi-Live Studio").tag(0)
                Text("💬 Comment-to-DM").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(PartnerHubTheme.cardBackground)

            if activeSubTab == 0 {
                MultiLiveStudioView()
            } else {
                ViralCommentDmView()
            }
        }
    }
}

// MARK: - 1. 📡 Multi-Live Restreaming & Live Shopping Studio (`Lipslay + FB + YT + TikTok + IG`)

struct MultiLiveStudioView: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @StateObject private var cameraController = PartnerLiveCameraStageController()

    @State private var streamTitle: String = ""
    @State private var selectedMode: LiveBroadcastMode = .cameraRtmp
    @State private var selectedOfferRef: String = "proj:lipslay-beauty-spa"
    @State private var promoBannerText: String = ""
    @State private var showIngestStreamKey: Bool = false
    @State private var hostChatInput: String = ""

    // Expandable custom RTMPS key editor state for all 4 external channels (FB, YT, TikTok & IG Live Producer)
    @State private var configuringPlatform: LiveDestinationPlatform?
    @State private var customRtmpServerInput: String = ""
    @State private var customStreamKeyInput: String = ""
    @State private var showBatchRtmpSheet: Bool = false
    @State private var batchRtmpServers: [LiveDestinationPlatform: String] = [:]
    @State private var batchStreamKeys: [LiveDestinationPlatform: String] = [:]
    @State private var batchEnabledFlags: [LiveDestinationPlatform: Bool] = [:]
    @State private var moderationTargetComment: LiveChatMessageItem?
    @State private var moderationBlockUser: Bool = false
    @State private var showCommentModerationAlert: Bool = false

    private var session: LiveShoppingSession {
        viewModel.activeLiveSession
    }

    private var visibleLiveComments: [LiveChatMessageItem] {
        session.chatMessages.filter { msg in
            let key = msg.senderName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !viewModel.blockedLiveSenderNames.contains(key)
        }
    }

    private var armedCount: Int {
        max(1, viewModel.liveDestinations.filter(\.isEnabled).count)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                liveStudioHeroCard

                liveTelemetryGrid

                liveControlAndShareCard

                fiveChannelDestinationsCard

                pinnedShoppingOfferCard

                rtmpIngestCredentialsCard

                unifiedMultiPlatformChatCard

                if !viewModel.liveActiveStreams.isEmpty {
                    trendingActiveLiveStreamsCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(PartnerHubTheme.pageBackground.ignoresSafeArea())
        .onAppear {
            syncLocalInputsFromSession()
            if selectedMode == .cameraRtmp {
                cameraController.startIfNeeded()
            }
        }
        .onDisappear {
            cameraController.stopSession()
        }
        .onChange(of: selectedMode) { _, mode in
            if mode == .cameraRtmp {
                cameraController.startIfNeeded()
            } else {
                cameraController.stopSession()
            }
        }
        .task {
            await viewModel.loadLiveStudio()
            syncLocalInputsFromSession()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { break }
                if !viewModel.isUpdatingLiveStudio && (session.isCurrentlyLive || !viewModel.liveActiveStreams.isEmpty) {
                    await viewModel.loadLiveStudio()
                }
            }
        }
        .refreshable {
            await viewModel.loadLiveStudio()
            syncLocalInputsFromSession()
        }
        .alert(
            moderationBlockUser
                ? "Block \(moderationTargetComment?.senderName ?? "Viewer")?"
                : "Report Live Comment?",
            isPresented: $showCommentModerationAlert
        ) {
            Button("Cancel", role: .cancel) {
                moderationTargetComment = nil
            }
            Button(moderationBlockUser ? "Block & Report" : "Report Comment", role: .destructive) {
                guard let target = moderationTargetComment else { return }
                let shouldBlock = moderationBlockUser
                moderationTargetComment = nil
                Task {
                    await viewModel.reportOrBlockLiveComment(
                        target,
                        sessionId: session.id,
                        reason: shouldBlock
                            ? "User blocked live commenter from Multi-Live Studio"
                            : "User reported live comment from Multi-Live Studio",
                        blockUser: shouldBlock
                    )
                }
            }
        } message: {
            Text(
                moderationBlockUser
                    ? "Blocking hides all comments from this viewer and reports them to Lipslay Trust & Safety."
                    : "Lipslay Trust & Safety reviews reported live comments within 24 hours under App Store Guideline 1.2."
            )
        }
    }

    private func syncLocalInputsFromSession() {
        if streamTitle.isEmpty {
            streamTitle = session.title
        }
        selectedMode = LiveBroadcastMode(rawValue: session.broadcastMode) ?? .cameraRtmp
        if !session.pinnedOfferRef.isEmpty {
            selectedOfferRef = session.pinnedOfferRef
        }
        if promoBannerText.isEmpty {
            promoBannerText = session.flashPromoBanner
        }
    }

    // MARK: - Dark Velvet Creator Broadcast & Auto-DM Preview Card

    private var liveStudioHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Top Row: LIVE Coral Pill + RTMPS Badge
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 7, height: 7)
                    Text(
                        session.isCurrentlyLive
                            ? "LIVE · \(AEDFormatter.compactCount(max(1, session.concurrentViewers))) Watching"
                            : (session.isPlaceholderSession
                                ? "STANDBY · \(armedCount)/5 Channels Armed"
                                : "READY · \(armedCount)/5 Channels Armed")
                    )
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(.white)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(PartnerHubTheme.roseCoralSolid)
                .clipShape(Capsule())
                .shadow(color: PartnerHubTheme.roseCoralSolid.opacity(0.45), radius: 8, y: 2)

                Spacer()

                Text("Zero-Transcode RTMPS")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(PartnerHubTheme.champagneLight)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.12))
                    .clipShape(Capsule())
            }

            // Platform Badges (`TikTok · IG · YouTube · Lipslay`)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    velvetPlatformPill(title: "✓ TikTok", tint: PartnerHubTheme.rosePink)
                    velvetPlatformPill(title: "✓ IG", tint: PartnerHubTheme.velvetOrchid)
                    velvetPlatformPill(title: "✓ YouTube", tint: PartnerHubTheme.roseCoralSolid)
                    velvetPlatformPill(title: "✓ Lipslay", tint: PartnerHubTheme.champagneGold)
                }
            }

            // Center Native Camera Stage (`selectedMode == .cameraRtmp`) or Scheduled Showcase Banner
            if selectedMode == .cameraRtmp {
                ZStack(alignment: .bottom) {
                    Group {
                        switch cameraController.availability {
                        case .running:
                            PartnerLiveCameraPreviewRepresentable(
                                session: cameraController.captureSession,
                                isFrontCamera: cameraController.isUsingFrontCamera
                            )
                        case .permissionDenied:
                            VStack(spacing: 8) {
                                Image(systemName: "video.slash.fill")
                                    .font(.system(size: 26, weight: .semibold))
                                    .foregroundStyle(PartnerHubTheme.champagneLight)
                                Text("Camera Permission Needed")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white)
                                Text("Enable Camera access in iOS Settings to preview your Multi-Live broadcast stage.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.78))
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 16)
                                Button {
                                    if let settingsUrl = URL(string: UIApplication.openSettingsURLString) {
                                        UIApplication.shared.open(settingsUrl)
                                    }
                                } label: {
                                    Text("Open Camera Settings")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(PartnerHubTheme.obsidianDeep)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(PartnerHubTheme.champagneGradient)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.black.opacity(0.45))

                        case .hardwareUnavailable:
                            VStack(spacing: 6) {
                                Image(systemName: "video.badge.waveform.fill")
                                    .font(.system(size: 28, weight: .semibold))
                                    .foregroundStyle(PartnerHubTheme.champagneLight)
                                Text(session.title)
                                    .font(PartnerHubTheme.editorialFont(size: 17, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 12)
                                Text("Camera hardware unavailable on Simulator — RTMPS encoder & Multi-Live Studio ready")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.76))
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 16)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.black.opacity(0.40))

                        case .idle, .starting:
                            VStack(spacing: 8) {
                                ProgressView()
                                    .tint(PartnerHubTheme.champagneLight)
                                Text("Initializing Live Camera Stage…")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.black.opacity(0.40))
                        }
                    }
                    .frame(height: 248)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                    )

                    // Floating Camera Flip & Mic Mute Controls
                    HStack(spacing: 10) {
                        Button {
                            PartnerHaptics.lightImpact()
                            cameraController.toggleMicMute()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: cameraController.isMicMuted ? "mic.slash.fill" : "mic.fill")
                                    .font(.system(size: 11, weight: .bold))
                                Text(cameraController.isMicMuted ? "Muted" : "Mic On")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(
                                cameraController.isMicMuted
                                    ? PartnerHubTheme.crimson.opacity(0.88)
                                    : Color.black.opacity(0.55)
                            )
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(cameraController.isMicMuted ? "Unmute Live Microphone" : "Mute Live Microphone")

                        Spacer()

                        Button {
                            PartnerHaptics.lightImpact()
                            cameraController.flipCamera()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                                    .font(.system(size: 11, weight: .bold))
                                Text(cameraController.isUsingFrontCamera ? "Front" : "Rear")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Flip Live Camera")
                    }
                    .padding(10)
                }
            } else {
                VStack(spacing: 5) {
                    Image(systemName: "video.badge.waveform.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(PartnerHubTheme.champagneLight)
                    Text(session.title)
                        .font(PartnerHubTheme.editorialFont(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    Text(session.flashPromoBanner)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.76))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            // Real Live Comment Stream (Zero Hardcoded Fake Comments)
            VStack(alignment: .leading, spacing: 7) {
                if visibleLiveComments.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(PartnerHubTheme.champagneLight)
                        Text("Live comments from connected platforms will appear here")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.82))
                        Spacer(minLength: 0)
                    }
                } else {
                    ForEach(visibleLiveComments.suffix(3)) { msg in
                        HStack(spacing: 6) {
                            Text("\(msg.senderName):")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                            Text(msg.body)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if msg.autoDmTriggered {
                                Text("✓ Auto-DM Sent")
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundStyle(Color(red: 110.0 / 255.0, green: 231.0 / 255.0, blue: 183.0 / 255.0))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color(red: 16.0 / 255.0, green: 185.0 / 255.0, blue: 129.0 / 255.0).opacity(0.24))
                                    .clipShape(Capsule())
                            }
                            if !msg.isHost {
                                Menu {
                                    Button(role: .destructive) {
                                        moderationTargetComment = msg
                                        moderationBlockUser = false
                                        showCommentModerationAlert = true
                                    } label: {
                                        Label("Report Comment", systemImage: "exclamationmark.bubble")
                                    }
                                    Button(role: .destructive) {
                                        moderationTargetComment = msg
                                        moderationBlockUser = true
                                        showCommentModerationAlert = true
                                    } label: {
                                        Label("Block \(msg.senderName)", systemImage: "hand.raised")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.78))
                                        .padding(6)
                                }
                                .accessibilityLabel("Report or Block \(msg.senderName)")
                            }
                        }
                        .contextMenu {
                            if !msg.isHost {
                                Button(role: .destructive) {
                                    moderationTargetComment = msg
                                    moderationBlockUser = false
                                    showCommentModerationAlert = true
                                } label: {
                                    Label("Report Comment", systemImage: "exclamationmark.bubble")
                                }
                                Button(role: .destructive) {
                                    moderationTargetComment = msg
                                    moderationBlockUser = true
                                    showCommentModerationAlert = true
                                } label: {
                                    Label("Block \(msg.senderName)", systemImage: "hand.raised")
                                }
                            }
                        }
                    }
                }
            }
            .padding(11)
            .background(Color.black.opacity(0.42))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
            )

            // Frosted Glassmorphic Pinned Live Offer Card
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("📌 PINNED LIVE OFFER")
                        .font(.system(size: 9, weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(PartnerHubTheme.champagneLight)
                    Text(session.pinnedOfferTitle)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("15% Commission • Code \(viewModel.resolvedPrimaryPromoCode)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.80))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if viewModel.isAuthenticated,
                   !session.isPlaceholderSession,
                   !session.shareLiveUrl.isEmpty,
                   let watchUrl = URL(string: session.shareLiveUrl) {
                    ShareLink(
                        item: watchUrl,
                        subject: Text(session.title),
                        message: Text("🔴 Join my Live Showcase on Lipslay & claim today's VIP booking perk: \(session.shareLiveUrl) #ad #LipslayPartner")
                    ) {
                        Text("Share Live")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(PartnerHubTheme.createPillGradient)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else if !viewModel.isAuthenticated {
                    Button {
                        _ = viewModel.requireAuthForCreatorShare("Sign in free to create & share a Multi-Live Showcase!")
                    } label: {
                        Text("Sign In")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(PartnerHubTheme.createPillGradient)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("Standby")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.72))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }
            .padding(12)
            .background(.ultraThinMaterial)
            .environment(\.colorScheme, .dark)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.32), lineWidth: 1)
            )
        }
        .padding(16)
        .background(PartnerHubTheme.liveBroadcastVelvetGradient)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.38), lineWidth: 1)
        )
        .shadow(color: PartnerHubTheme.obsidianDeep.opacity(0.24), radius: 12, y: 5)
    }

    private func velvetPlatformPill(title: String, tint: Color) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tint.opacity(0.28))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(tint.opacity(0.50), lineWidth: 0.9)
            )
    }

    // MARK: - Telemetry Strip

    private var liveTelemetryGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            PartnerStatTile(
                label: "Live Viewers",
                value: AEDFormatter.compactCount(session.concurrentViewers),
                subtitle: session.isCurrentlyLive ? "Streaming now" : "Standby",
                icon: "eye.fill",
                accent: session.isCurrentlyLive ? PartnerHubTheme.crimson : PartnerHubTheme.royalBlue
            )

            PartnerStatTile(
                label: "Pinned Offer Taps",
                value: AEDFormatter.compactCount(session.liveClicks),
                subtitle: "180-day attribution",
                icon: "hand.tap.fill",
                accent: PartnerHubTheme.royalBlue
            )

            PartnerStatTile(
                label: "Live Bookings",
                value: AEDFormatter.compactCount(session.liveOrders),
                subtitle: "48h verified",
                icon: "bag.fill.badge.plus",
                accent: PartnerHubTheme.emerald
            )

            PartnerStatTile(
                label: "Live Commission",
                value: viewModel.formattedWalletAmount(session.estimatedCommissionAed),
                subtitle: "80% creator net share",
                icon: "sparkles",
                accent: PartnerHubTheme.gold
            )
        }
    }

    // MARK: - Live Broadcast Control & Native ShareLink Card

    private var liveControlAndShareCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.title)
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                        Text("Pinned: \(session.pinnedOfferTitle)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    PartnerBadgePill(
                        title: session.isCurrentlyLive ? "ON AIR" : (session.isPlaceholderSession ? "STANDBY" : "READY"),
                        icon: session.isCurrentlyLive
                            ? "dot.radiowaves.left.and.right"
                            : (session.isPlaceholderSession ? "clock.fill" : "checkmark.circle.fill"),
                        tint: session.isCurrentlyLive
                            ? PartnerHubTheme.crimson
                            : (session.isPlaceholderSession ? PartnerHubTheme.amber : PartnerHubTheme.emerald)
                    )
                }

                if !viewModel.myLiveSessions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(viewModel.myLiveSessions) { savedSession in
                                let isSelected = (savedSession.id == session.id && !savedSession.id.isEmpty)
                                Button {
                                    PartnerHaptics.lightImpact()
                                    viewModel.activeLiveSession = savedSession
                                    syncLocalInputsFromSession()
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(savedSession.isCurrentlyLive ? PartnerHubTheme.crimson : PartnerHubTheme.emerald)
                                            .frame(width: 6, height: 6)
                                        Text(savedSession.title)
                                            .font(.caption2.weight(.semibold))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(isSelected ? .white : .primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(isSelected ? PartnerHubTheme.royalBlue : PartnerHubTheme.inputBackground)
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        Task {
                            if session.isCurrentlyLive {
                                await viewModel.performLiveAction(action: "end_live")
                            } else {
                                await viewModel.configureAndSaveLiveSession(
                                    title: streamTitle,
                                    broadcastMode: selectedMode,
                                    pinnedOfferRef: selectedOfferRef,
                                    flashPromoBanner: promoBannerText
                                )
                                await viewModel.performLiveAction(action: "go_live")
                            }
                        }
                    } label: {
                        HStack(spacing: 7) {
                            if viewModel.isUpdatingLiveStudio {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: session.isCurrentlyLive ? "stop.fill" : "dot.radiowaves.left.and.right")
                            }
                            Text(session.isCurrentlyLive ? "⏹ End Multi-Live" : "🔴 Go Multi-Live (\(armedCount))")
                                .font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(session.isCurrentlyLive ? PartnerHubTheme.navy : PartnerHubTheme.crimson)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isUpdatingLiveStudio)

                    if viewModel.isAuthenticated,
                       !session.isPlaceholderSession,
                       !session.shareLiveUrl.isEmpty,
                       let watchUrl = URL(string: session.shareLiveUrl) {
                        ShareLink(
                            item: watchUrl,
                            subject: Text(session.title),
                            message: Text("🔴 Join my Live Showcase on Lipslay & claim today's VIP booking perk: \(session.shareLiveUrl) #ad #LipslayPartner")
                        ) {
                            HStack(spacing: 5) {
                                Image(systemName: "square.and.arrow.up")
                                Text("Share")
                            }
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                            .padding(.horizontal, 14)
                            .frame(height: 48)
                            .background(PartnerHubTheme.royalBlue.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    } else if !viewModel.isAuthenticated {
                        Button {
                            _ = viewModel.requireAuthForCreatorShare("Sign in free to share your Live Showcase!")
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "person.badge.plus")
                                Text("Sign In")
                            }
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                            .padding(.horizontal, 14)
                            .frame(height: 48)
                            .background(PartnerHubTheme.royalBlue.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if let cameraStudioUrl = URL(string: "https://lipslay.ae/partner-hub/live-studio") {
                    Link(destination: cameraStudioUrl) {
                        HStack(spacing: 6) {
                            Image(systemName: "video.fill")
                            Text("📹 Open Mobile Camera Studio (WebRTC WHIP)")
                                .font(.caption.weight(.bold))
                        }
                        .foregroundStyle(PartnerHubTheme.royalBlue)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background(PartnerHubTheme.royalBlue.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
    }

    // MARK: - 5-Channel Restream Destinations Card (1-Click OAuth + 4-Channel Manual RTMPS & Batch Save)

    private func populateBatchRtmpInputsFromViewModel() {
        for platform in LiveDestinationPlatform.allCases where platform != .lipslayLive {
            let existing = viewModel.liveDestinations.first(where: { $0.platformEnum == platform })
            let currentServer = existing?.rtmpServerUrl ?? ""
            batchRtmpServers[platform] = currentServer.isEmpty ? platform.defaultRtmpServerPlaceholder : currentServer
            batchEnabledFlags[platform] = existing?.isEnabled ?? false
            if batchStreamKeys[platform] == nil {
                batchStreamKeys[platform] = ""
            }
        }
    }

    private var fiveChannelDestinationsCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Label("5 Restream Destinations", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.headline)
                    Spacer()
                    Button {
                        PartnerHaptics.lightImpact()
                        if !showBatchRtmpSheet {
                            populateBatchRtmpInputsFromViewModel()
                        }
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            showBatchRtmpSheet.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "key.radiowaves.forward.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text(showBatchRtmpSheet ? "Close Batch" : "Batch 4 RTMPS")
                                .font(.caption2.weight(.bold))
                        }
                        .foregroundStyle(PartnerHubTheme.royalBlue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(PartnerHubTheme.royalBlue.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if showBatchRtmpSheet {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("4-Channel Simultaneous Simulcast Manual RTMPS Setup")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.primary)
                        Text("Paste custom RTMPS Server URLs & Stream Keys for Facebook Live, YouTube Live, TikTok Live, and Instagram Live Producer in one batch.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        ForEach([
                            LiveDestinationPlatform.facebookLive,
                            LiveDestinationPlatform.youtubeLive,
                            LiveDestinationPlatform.tiktokLive,
                            LiveDestinationPlatform.instagramLive
                        ]) { extPlatform in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Label(extPlatform.label, systemImage: extPlatform.systemImage)
                                        .font(.caption.weight(.bold))
                                    Spacer()
                                    Toggle(
                                        "Arm",
                                        isOn: Binding(
                                            get: { batchEnabledFlags[extPlatform] ?? false },
                                            set: { batchEnabledFlags[extPlatform] = $0 }
                                        )
                                    )
                                    .font(.caption2.weight(.semibold))
                                    .tint(PartnerHubTheme.emerald)
                                    .fixedSize()
                                }

                                TextField(
                                    extPlatform.defaultRtmpServerPlaceholder,
                                    text: Binding(
                                        get: { batchRtmpServers[extPlatform] ?? extPlatform.defaultRtmpServerPlaceholder },
                                        set: { batchRtmpServers[extPlatform] = $0 }
                                    )
                                )
                                .font(.system(size: 11.5, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(.horizontal, 9)
                                .frame(height: 34)
                                .background(PartnerHubTheme.cardBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                SecureField(
                                    "Paste \(extPlatform.label) Stream Key (leave blank to keep saved)",
                                    text: Binding(
                                        get: { batchStreamKeys[extPlatform] ?? "" },
                                        set: { batchStreamKeys[extPlatform] = $0 }
                                    )
                                )
                                .font(.system(size: 11.5, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(.horizontal, 9)
                                .frame(height: 34)
                                .background(PartnerHubTheme.cardBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .padding(9)
                            .background(PartnerHubTheme.cardBackground.opacity(0.6))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        HStack {
                            Button("Cancel") {
                                showBatchRtmpSheet = false
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                            Spacer()

                            Button {
                                let drafts: [LiveDestinationBatchDraft] = [
                                    LiveDestinationPlatform.facebookLive,
                                    LiveDestinationPlatform.youtubeLive,
                                    LiveDestinationPlatform.tiktokLive,
                                    LiveDestinationPlatform.instagramLive
                                ].map { plat in
                                    let enteredKey = (batchStreamKeys[plat] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                    let shouldEnable = (batchEnabledFlags[plat] ?? false) || enteredKey.count >= 4
                                    return LiveDestinationBatchDraft(
                                        platform: plat,
                                        isEnabled: shouldEnable,
                                        rtmpServerUrl: batchRtmpServers[plat] ?? plat.defaultRtmpServerPlaceholder,
                                        streamKey: enteredKey
                                    )
                                }
                                Task {
                                    await viewModel.batchSaveExternalLiveDestinations(drafts)
                                    for plat in [LiveDestinationPlatform.facebookLive, .youtubeLive, .tiktokLive, .instagramLive] {
                                        batchStreamKeys[plat] = ""
                                    }
                                    showBatchRtmpSheet = false
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    if viewModel.isUpdatingLiveStudio {
                                        ProgressView()
                                            .tint(.white)
                                    }
                                    Text("Save All 4 Simulcast Channels")
                                        .font(.caption.weight(.bold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(PartnerHubTheme.emerald)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(viewModel.isUpdatingLiveStudio)
                        }
                    }
                    .padding(11)
                    .background(PartnerHubTheme.inputBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                ForEach(viewModel.liveDestinations) { dest in
                    let pEnum = dest.platformEnum
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: pEnum.systemImage)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(dest.isEnabled ? PartnerHubTheme.emerald : PartnerHubTheme.royalBlue)
                                .frame(width: 34, height: 34)
                                .background((dest.isEnabled ? PartnerHubTheme.emerald : PartnerHubTheme.royalBlue).opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(pEnum.label)
                                        .font(.subheadline.weight(.bold))
                                    PartnerBadgePill(
                                        title: pEnum.modeBadge,
                                        tint: pEnum == .lipslayLive ? PartnerHubTheme.emerald : PartnerHubTheme.royalBlue
                                    )
                                }
                                Text(dest.streamKeyMasked.isEmpty ? dest.statusLabel : "\(dest.statusLabel) • \(dest.streamKeyMasked)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if pEnum.requiresCustomRtmpInput {
                                Button {
                                    if configuringPlatform == pEnum {
                                        configuringPlatform = nil
                                    } else {
                                        configuringPlatform = pEnum
                                        customRtmpServerInput = dest.rtmpServerUrl.isEmpty ? pEnum.defaultRtmpServerPlaceholder : dest.rtmpServerUrl
                                        customStreamKeyInput = ""
                                    }
                                } label: {
                                    Text(dest.hasStreamKey ? "Edit RTMPS" : "RTMPS Key")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(PartnerHubTheme.royalBlue)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(PartnerHubTheme.royalBlue.opacity(0.10))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }

                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { dest.isEnabled },
                                    set: { newValue in
                                        if pEnum.requiresCustomRtmpInput && !pEnum.supportsOneClickOAuth && newValue && !dest.isConfigured {
                                            configuringPlatform = pEnum
                                            customRtmpServerInput = dest.rtmpServerUrl.isEmpty ? pEnum.defaultRtmpServerPlaceholder : dest.rtmpServerUrl
                                            customStreamKeyInput = ""
                                        } else {
                                            Task {
                                                await viewModel.saveLiveDestination(
                                                    platform: pEnum,
                                                    isEnabled: newValue,
                                                    rtmpServerUrl: dest.rtmpServerUrl,
                                                    streamKey: nil
                                                )
                                            }
                                        }
                                    }
                                )
                            )
                            .labelsHidden()
                            .tint(PartnerHubTheme.emerald)

                            if pEnum != .lipslayLive && dest.isConfigured {
                                Button {
                                    Task {
                                        await viewModel.deleteLiveDestination(dest)
                                    }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(PartnerHubTheme.crimson)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Disconnect \(pEnum.label)")
                            }
                        }

                        if configuringPlatform == pEnum {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Manual RTMPS Override (\(pEnum.label))")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if pEnum.supportsOneClickOAuth {
                                        Button {
                                            Task {
                                                await viewModel.saveLiveDestination(
                                                    platform: pEnum,
                                                    isEnabled: true,
                                                    rtmpServerUrl: pEnum.defaultRtmpServerPlaceholder,
                                                    streamKey: nil,
                                                    forceOAuth: true
                                                )
                                                configuringPlatform = nil
                                            }
                                        } label: {
                                            Label("1-Click OAuth", systemImage: "bolt.horizontal.circle.fill")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(PartnerHubTheme.royalBlue)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }

                                TextField(pEnum.defaultRtmpServerPlaceholder, text: $customRtmpServerInput)
                                    .font(.system(size: 12, design: .monospaced))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(.horizontal, 10)
                                    .frame(height: 38)
                                    .background(PartnerHubTheme.cardBackground)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                SecureField("Paste \(pEnum.label) Stream Key", text: $customStreamKeyInput)
                                    .font(.system(size: 12, design: .monospaced))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(.horizontal, 10)
                                    .frame(height: 38)
                                    .background(PartnerHubTheme.cardBackground)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                HStack {
                                    Button("Cancel") {
                                        configuringPlatform = nil
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)

                                    Spacer()

                                    Button {
                                        Task {
                                            await viewModel.saveLiveDestination(
                                                platform: pEnum,
                                                isEnabled: true,
                                                rtmpServerUrl: customRtmpServerInput,
                                                streamKey: customStreamKeyInput
                                            )
                                            configuringPlatform = nil
                                            customStreamKeyInput = ""
                                        }
                                    } label: {
                                        Text("Save & Arm \(pEnum.label)")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                            .background(PartnerHubTheme.emerald)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(10)
                            .background(PartnerHubTheme.inputBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        if pEnum != LiveDestinationPlatform.allCases.last {
                            Divider()
                        }
                    }
                }
            }
        }
    }

    // MARK: - Broadcast Mode & Pinned Offer Configuration Card

    private var pinnedShoppingOfferCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                Label("Broadcast Mode & Pinned Live Offer", systemImage: "pin.circle.fill")
                    .font(.headline)

                Picker("Broadcast Mode", selection: $selectedMode) {
                    ForEach(LiveBroadcastMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Live Stream Title")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("UAE Salon-at-Home & Bridal Glam Showcase", text: $streamTitle)
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if !viewModel.offers.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Pinned Marketplace Offer (Shown on Live Overlay)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Picker("Pinned Offer", selection: $selectedOfferRef) {
                            ForEach(viewModel.offers.prefix(30)) { offer in
                                Text("\(offer.title) • \(offer.commissionDisplayLabel)").tag(offer.offerRef)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .frame(height: 42)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Flash Promo Ticker Banner")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("⚡ LIVE PERK: Comment BOOK for instant VIP slot!", text: $promoBannerText)
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                Button {
                    Task {
                        await viewModel.configureAndSaveLiveSession(
                            title: streamTitle,
                            broadcastMode: selectedMode,
                            pinnedOfferRef: selectedOfferRef,
                            flashPromoBanner: promoBannerText
                        )
                        await viewModel.performLiveAction(
                            action: "pin_offer",
                            pinnedOfferRef: selectedOfferRef,
                            flashPromoBanner: promoBannerText
                        )
                    }
                } label: {
                    Label("📌 Pin Offer & Update Live Overlay", systemImage: "pin.fill")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(PartnerHubTheme.royalBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - RTMP Ingest Credentials Card (OBS / Larix / Mobile Camera Encoder)

    private var rtmpIngestCredentialsCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Unified Cloud RTMP Ingest", systemImage: "server.rack")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    Text("Larix / Prism / OBS Ready")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("RTMP Server")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(session.ingestRtmpServer)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        viewModel.copyTextToClipboard(
                            session.ingestRtmpServer,
                            confirmation: "Copied Lipslay Multi-Live RTMP Server URL!"
                        )
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(PartnerHubTheme.inputBackground)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                let hasFullIngestKey = !session.ingestStreamKey.isEmpty
                let streamKeyDisplay: String = {
                    if hasFullIngestKey {
                        if showIngestStreamKey {
                            return session.ingestStreamKey
                        }
                        return session.maskedStreamKey.isEmpty ? "••••••••••••••••••••" : session.maskedStreamKey
                    }
                    if session.hasStreamKey && !session.maskedStreamKey.isEmpty {
                        return session.maskedStreamKey
                    }
                    return "Start or save a Live Session above to generate your personal Stream Key"
                }()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Stream Key")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(streamKeyDisplay)
                            .font(.system(size: hasFullIngestKey || session.hasStreamKey ? 12 : 11, weight: .medium, design: hasFullIngestKey || session.hasStreamKey ? .monospaced : .default))
                            .foregroundStyle(hasFullIngestKey || session.hasStreamKey ? .primary : .secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    if hasFullIngestKey {
                        Button {
                            showIngestStreamKey.toggle()
                        } label: {
                            Image(systemName: showIngestStreamKey ? "eye.slash" : "eye")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 6)

                        Button {
                            guard viewModel.requireAuthForCreatorShare("Sign in free to copy your Multi-Live Stream Key!") else { return }
                            viewModel.copyTextToClipboard(
                                session.ingestStreamKey,
                                confirmation: "Copied Lipslay Multi-Live Stream Key!"
                            )
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
                .background(PartnerHubTheme.inputBackground)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
    }

    // MARK: - Unified Multi-Platform Live Chat

    private var unifiedMultiPlatformChatCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Unified Multi-Live Chat", systemImage: "bubble.left.and.bubble.right.fill")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(
                        title: "Auto-DM Linked",
                        icon: "bolt.fill",
                        tint: PartnerHubTheme.emerald
                    )
                }

                VStack(alignment: .leading, spacing: 8) {
                    if visibleLiveComments.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text("Live comments from connected platforms will appear here")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        ForEach(visibleLiveComments.suffix(12)) { msg in
                            HStack(alignment: .top, spacing: 8) {
                                Text(Self.platformShortTag(msg.sourcePlatform))
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(msg.isHost ? PartnerHubTheme.navy : PartnerHubTheme.royalBlue)
                                    .clipShape(Capsule())

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 5) {
                                        Text(msg.senderName)
                                            .font(.caption.weight(.bold))
                                        if msg.isHost {
                                            Text("HOST")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(PartnerHubTheme.atelierGoldAccent)
                                        }
                                        if msg.autoDmTriggered {
                                            Text("⚡ Auto-DM Sent")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(PartnerHubTheme.emerald)
                                        }
                                        Spacer()
                                        Text(msg.createdAt)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.tertiary)
                                        if !msg.isHost {
                                            Menu {
                                                Button(role: .destructive) {
                                                    moderationTargetComment = msg
                                                    moderationBlockUser = false
                                                    showCommentModerationAlert = true
                                                } label: {
                                                    Label("Report Comment", systemImage: "exclamationmark.bubble")
                                                }
                                                Button(role: .destructive) {
                                                    moderationTargetComment = msg
                                                    moderationBlockUser = true
                                                    showCommentModerationAlert = true
                                                } label: {
                                                    Label("Block \(msg.senderName)", systemImage: "hand.raised")
                                                }
                                            } label: {
                                                Image(systemName: "ellipsis.circle")
                                                    .font(.system(size: 13))
                                                    .foregroundStyle(.secondary)
                                            }
                                            .accessibilityLabel("Report or Block \(msg.senderName)")
                                        }
                                    }
                                    Text(msg.body)
                                        .font(.caption)
                                        .foregroundStyle(.primary)
                                }
                            }
                            .padding(9)
                            .background(PartnerHubTheme.inputBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contextMenu {
                                if !msg.isHost {
                                    Button(role: .destructive) {
                                        moderationTargetComment = msg
                                        moderationBlockUser = false
                                        showCommentModerationAlert = true
                                    } label: {
                                        Label("Report Comment", systemImage: "exclamationmark.bubble")
                                    }
                                    Button(role: .destructive) {
                                        moderationTargetComment = msg
                                        moderationBlockUser = true
                                        showCommentModerationAlert = true
                                    } label: {
                                        Label("Block \(msg.senderName)", systemImage: "hand.raised")
                                    }
                                }
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("Broadcast host message to all armed streams…", text: $hostChatInput)
                        .font(.footnote)
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Button {
                        let clean = hostChatInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        hostChatInput = ""
                        Task {
                            await viewModel.performLiveAction(action: "send_chat", chatMessage: clean)
                        }
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 42, height: 42)
                            .background(PartnerHubTheme.royalBlue)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Send Live Chat Message")
                }
            }
        }
    }

    // MARK: - Trending Active Public Live Streams

    private var trendingActiveLiveStreamsCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("🔥 Trending Now on Lipslay Live", systemImage: "flame.fill")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(
                        title: "\(viewModel.liveActiveStreams.count) LIVE",
                        icon: "dot.radiowaves.left.and.right",
                        tint: PartnerHubTheme.crimson
                    )
                }

                ForEach(viewModel.liveActiveStreams) { stream in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("🔴 \(stream.title)")
                                .font(.subheadline.weight(.bold))
                                .lineLimit(1)
                            Text("\(stream.concurrentViewers) watching • \(stream.pinnedOfferTitle)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if let watchUrl = URL(string: stream.shareLiveUrl) {
                            Link(destination: watchUrl) {
                                Text("Watch Live")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(PartnerHubTheme.crimson)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .padding(10)
                    .background(PartnerHubTheme.inputBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
    }

    private static func platformShortTag(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("you") || lower == "yt" { return "YT" }
        if lower.contains("face") || lower == "fb" { return "FB" }
        if lower.contains("tik") { return "TT" }
        if lower.contains("insta") || lower == "ig" { return "IG" }
        return "LIVE"
    }
}

// MARK: - 2. 💬 ManyChat-Style Viral Comment-to-DM & Live-Comment-to-DM Builder + Simulator

struct ViralCommentDmView: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel

    // 2-Tap Rule Builder State
    @State private var ruleName: String = ""
    @State private var selectedChannel: CommentDmChannel = .instagram
    @State private var keywordsInput: String = "BOOK, PRICE, LINK, GLAM"
    @State private var replyVariant1: String = "Just sent the verified booking link & VIP code to your DMs! ✨"
    @State private var replyVariant2: String = "Check your inbox — sent you the direct Lipslay specialist slot link! 💌"
    @State private var replyVariant3: String = "Sent! Tap the link in your DMs for 48h verified home booking ✨"
    @State private var dmMessageTemplate: String = "Hi! 👋 Here is the verified Lipslay home-salon booking link + VIP code: https://lipslay.ae/partner-hub/r/PARTNER — or reply with your WhatsApp number & preferred time for concierge booking! #ad #LipslayPartner"
    @State private var selectedOfferRef: String = "proj:lipslay-beauty-spa"
    @State private var followFirstGate: Bool = true
    @State private var followGatePrompt: String = "Tap Follow first to unlock your VIP promo code & instant booking link! ✨"
    @State private var autoCaptureQuickLead: Bool = true

    // Interactive Simulator State
    @State private var selectedSimulatorRuleId: String = ""
    @State private var testCommenterHandle: String = ""
    @State private var testCommentText: String = "PRICE please! My WhatsApp is 050 912 3488 in Dubai Marina"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                commentDmHeroCard

                commentDmStatsGrid

                interactiveSimulatorCard

                twoTapRuleBuilderCard

                activeRulesSection
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(PartnerHubTheme.pageBackground.ignoresSafeArea())
        .onAppear {
            syncPartnerCodeIntoTemplate()
        }
        .onChange(of: viewModel.currentUser?.partnerCode) { _, _ in
            syncPartnerCodeIntoTemplate()
        }
        .task {
            syncPartnerCodeIntoTemplate()
            await viewModel.loadCommentDm()
            if selectedSimulatorRuleId.isEmpty, let first = viewModel.commentDmRules.first {
                selectedSimulatorRuleId = first.id
            }
        }
        .refreshable {
            await viewModel.loadCommentDm()
        }
    }

    private func syncPartnerCodeIntoTemplate() {
        guard viewModel.isAuthenticated else { return }
        let rawCode = PartnerURLNormalizer.cleanNonNullString(viewModel.currentUser?.partnerCode)
            ?? viewModel.resolvedPrimaryPromoCode
        let cleanCode = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCode.isEmpty, cleanCode.uppercased() != "PARTNER" else { return }
        if dmMessageTemplate.contains("/partner-hub/r/PARTNER") {
            dmMessageTemplate = dmMessageTemplate.replacingOccurrences(
                of: "/partner-hub/r/PARTNER",
                with: "/partner-hub/r/\(cleanCode)"
            )
        }
    }

    // MARK: - Hero Banner

    private var commentDmHeroCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "bubble.left.and.exclamationmark.bubble.right.fill")
                        .foregroundStyle(PartnerHubTheme.gold)
                    Text("VIRAL COMMENT-TO-DM ENGINE")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(PartnerHubTheme.gold)
                }
                Spacer()
                Text("Reels + Live")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.16))
                    .clipShape(Capsule())
            }

            Text("Turn 'Comment GLOW' Into Instant Bookings")
                .font(PartnerHubTheme.editorialFont(size: 20, weight: .semibold))
                .foregroundStyle(.white)

            Text("Automatically reply with rotating human-style public comments, unlock Follow-First VIP links in DMs, and auto-capture any phone number straight into your 50% Quick Lead pipeline!")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.88))
        }
        .padding(18)
        .background(PartnerHubTheme.liveBroadcastVelvetGradient)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - Stats Grid

    private var commentDmStatsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            PartnerStatTile(
                label: "Active Rules",
                value: AEDFormatter.compactCount(viewModel.commentDmRules.filter(\.isActive).count),
                subtitle: "IG • FB • YT • TikTok",
                icon: "bolt.horizontal.circle.fill",
                accent: PartnerHubTheme.royalBlue
            )

            PartnerStatTile(
                label: "Matched Comments",
                value: AEDFormatter.compactCount(viewModel.commentDmMatchedTotal),
                subtitle: "Keyword triggers",
                icon: "text.bubble.fill",
                accent: PartnerHubTheme.navy
            )

            PartnerStatTile(
                label: "DMs Delivered",
                value: AEDFormatter.compactCount(viewModel.commentDmSentTotal),
                subtitle: "180-day link sent",
                icon: "paperplane.circle.fill",
                accent: PartnerHubTheme.emerald
            )

            PartnerStatTile(
                label: "Auto 50% Leads",
                value: AEDFormatter.compactCount(viewModel.commentDmAutoLeadsTotal),
                subtitle: "Phone -> Reception",
                icon: "bolt.heart.fill",
                accent: PartnerHubTheme.gold
            )
        }
    }

    // MARK: - 🧪 1-Tap Interactive Simulator Card

    private var interactiveSimulatorCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("🧪 1-Tap Comment-to-DM Simulator", systemImage: "play.circle.fill")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(title: "Safe Sandbox", tint: PartnerHubTheme.emerald)
                }

                Text("Test how your rule responds when a viewer comments on your Reel or Live stream:")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if !viewModel.commentDmRules.isEmpty {
                    Picker("Rule to Test", selection: $selectedSimulatorRuleId) {
                        ForEach(viewModel.commentDmRules) { rule in
                            Text("\(rule.channelEnum.shortName): \(rule.name)").tag(rule.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .frame(height: 40)
                    .background(PartnerHubTheme.inputBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // Quick Preset Scenario Chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        simulatorPresetChip("💬 'BOOK please!'") {
                            testCommentText = "BOOK please! Can I get a slot this Friday?"
                        }
                        simulatorPresetChip("📞 'PRICE + WhatsApp Phone'") {
                            testCommentText = "PRICE please! My WhatsApp is 050 912 3488 in Dubai Marina"
                        }
                        simulatorPresetChip("😍 Non-Keyword Comment") {
                            testCommentText = "Love this transformation! Amazing work ✨"
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("@viewer", text: $testCommenterHandle)
                        .font(.footnote)
                        .frame(width: 115)
                        .padding(.horizontal, 10)
                        .frame(height: 42)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    TextField("Sample viewer comment…", text: $testCommentText)
                        .font(.footnote)
                        .padding(.horizontal, 10)
                        .frame(height: 42)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                Button {
                    let chosenRule = viewModel.commentDmRules.first(where: { $0.id == selectedSimulatorRuleId })
                        ?? viewModel.commentDmRules.first
                    Task {
                        _ = await viewModel.simulateCommentDm(
                            rule: chosenRule,
                            commenterHandle: testCommenterHandle,
                            commentText: testCommentText
                        )
                    }
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isSimulatingCommentDm {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "sparkles")
                        }
                        Text("▶️ Run 1-Tap Live Simulation")
                            .font(.footnote.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(PartnerHubTheme.navy)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)

                if let sim = viewModel.latestCommentDmSimulation {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: sim.matched ? "checkmark.seal.fill" : "info.circle.fill")
                                .foregroundStyle(sim.matched ? PartnerHubTheme.emerald : PartnerHubTheme.amber)
                            Text(sim.matched ? "Matched Keyword: \(sim.matchedKeyword)" : "No Trigger Keyword Matched (Zero Spam Sent)")
                                .font(.caption.weight(.bold))
                        }

                        simulationStepRow(label: "1. Rotating Public Reply", value: sim.publicReplyPreview, tint: PartnerHubTheme.royalBlue)

                        if let followGate = sim.followGatePreview, !followGate.isEmpty {
                            simulationStepRow(label: "2. Follow-First Gate", value: followGate, tint: PartnerHubTheme.amber)
                        }

                        simulationStepRow(label: "3. Private Booking DM", value: sim.dmReplyPreview, tint: PartnerHubTheme.emerald)

                        if let quickLead = sim.autoQuickLeadPreview, !quickLead.isEmpty {
                            simulationStepRow(label: "4. Assisted Closing Bridge", value: quickLead, tint: PartnerHubTheme.gold)
                        }
                    }
                    .padding(12)
                    .background(PartnerHubTheme.inputBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
    }

    private func simulatorPresetChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(PartnerHubTheme.royalBlue)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(PartnerHubTheme.royalBlue.opacity(0.10))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func simulationStepRow(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tint)
            Text(value)
                .font(.caption)
                .foregroundStyle(.primary)
        }
    }

    // MARK: - 2-Tap Automation Rule Builder Card

    private var twoTapRuleBuilderCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 14) {
                Label("Create Comment-to-DM Automation", systemImage: "plus.bubble.fill")
                    .font(.headline)

                // Channel Selector Chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CommentDmChannel.allCases) { ch in
                            let active = (selectedChannel == ch)
                            Button {
                                PartnerHaptics.lightImpact()
                                selectedChannel = ch
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: ch.systemImage)
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(ch.label)
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundStyle(active ? .white : .primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(active ? PartnerHubTheme.royalBlue : PartnerHubTheme.inputBackground)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Automation Name (Optional)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("e.g. Weekend Bridal & Salon Reels Flow", text: $ruleName)
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Trigger Keywords (comma-separated)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("BOOK, PRICE, LINK, GLAM", text: $keywordsInput)
                        .textInputAutocapitalization(.characters)
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // Automated Comment Reply Variations (Anti-Bot Human Variation)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Automated Comment Reply Variations (3 Human Variants)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("Anti-Spam Safe")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(PartnerHubTheme.emerald)
                    }
                    TextField("Public Reply Variant #1", text: $replyVariant1)
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .frame(height: 38)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                    TextField("Public Reply Variant #2", text: $replyVariant2)
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .frame(height: 38)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                    TextField("Public Reply Variant #3", text: $replyVariant3)
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .frame(height: 38)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }

                // Private DM Template
                VStack(alignment: .leading, spacing: 4) {
                    Text("Private DM Message (Auto-inserts your Partner Code + #ad)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextEditor(text: $dmMessageTemplate)
                        .font(.caption)
                        .frame(minHeight: 74)
                        .padding(6)
                        .scrollContentBackground(.hidden)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // Linked Offer
                if !viewModel.offers.isEmpty {
                    Picker("Attributed Offer", selection: $selectedOfferRef) {
                        ForEach(viewModel.offers.prefix(25)) { offer in
                            Text(offer.title).tag(offer.offerRef)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .frame(height: 40)
                    .background(PartnerHubTheme.inputBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // Follow-First Gate Toggle
                Toggle(isOn: $followFirstGate) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Follow-First VIP Gate")
                            .font(.caption.weight(.bold))
                        Text("Prompts non-followers to tap Follow before unlocking the VIP promo code.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(PartnerHubTheme.royalBlue)

                // Auto-Capture DM Phone -> 50% Quick Lead Toggle
                Toggle(isOn: $autoCaptureQuickLead) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("⚡ Auto-Capture Phone -> 50% Quick Lead")
                            .font(.caption.weight(.bold))
                        Text("If a viewer replies with their WhatsApp number, automatically route to Lipslay Reception for 50% assisted Commission!")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(PartnerHubTheme.emerald)

                Button {
                    Task {
                        let ok = await viewModel.createCommentDmRule(
                            name: ruleName,
                            channel: selectedChannel,
                            keywordsCsv: keywordsInput,
                            publicReplies: [replyVariant1, replyVariant2, replyVariant3],
                            dmTemplate: dmMessageTemplate,
                            followFirstGate: followFirstGate,
                            followGatePrompt: followGatePrompt,
                            autoCaptureQuickLead: autoCaptureQuickLead,
                            offerRef: selectedOfferRef
                        )
                        if ok {
                            ruleName = ""
                            if let newest = viewModel.commentDmRules.first {
                                selectedSimulatorRuleId = newest.id
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if viewModel.isSavingCommentDmRule {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "bolt.badge.checkmark.fill")
                        }
                        Text("✨ Activate Comment-to-DM Rule")
                            .font(.subheadline.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(PartnerHubTheme.royalBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isSavingCommentDmRule)
            }
        }
    }

    // MARK: - Active Automation Rules List

    private var activeRulesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Configured Comment-to-DM Flows", systemImage: "list.bullet.rectangle.portrait.fill")
                    .font(.headline)
                Spacer()
                Text("\(viewModel.commentDmRules.count) Rules")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if viewModel.commentDmRules.isEmpty {
                PartnerSectionCard {
                    VStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.exclamationmark.bubble.right")
                            .font(.system(size: 26))
                            .foregroundStyle(.secondary)
                        Text("No Comment-to-DM Rules Configured Yet")
                            .font(.subheadline.weight(.bold))
                        Text("Create your first keyword trigger above (e.g. BOOK, PRICE, GLAM) to auto-reply on Reels & Live streams.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            } else {
                ForEach(viewModel.commentDmRules) { rule in
                PartnerSectionCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: rule.channelEnum.systemImage)
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                            Text(rule.name)
                                .font(.subheadline.weight(.bold))
                                .lineLimit(1)
                            Spacer()
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { rule.isActive },
                                    set: { _ in
                                        Task { await viewModel.toggleCommentDmRule(rule) }
                                    }
                                )
                            )
                            .labelsHidden()
                            .tint(PartnerHubTheme.emerald)

                            Button {
                                Task { await viewModel.deleteCommentDmRule(rule) }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(PartnerHubTheme.crimson)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Delete rule \(rule.name)")
                        }

                        // Keyword Pills
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                PartnerBadgePill(title: rule.channelEnum.label, tint: PartnerHubTheme.navy)
                                ForEach(rule.keywords, id: \.self) { kw in
                                    PartnerBadgePill(title: "\"\(kw)\"", tint: PartnerHubTheme.royalBlue)
                                }
                                if rule.followFirstGate {
                                    PartnerBadgePill(title: "Follow Gate", icon: "person.badge.plus", tint: PartnerHubTheme.amber)
                                }
                                if rule.autoCaptureQuickLead {
                                    PartnerBadgePill(title: "⚡ 50% Lead Capture", tint: PartnerHubTheme.emerald)
                                }
                            }
                        }

                        Text(rule.dmMessageTemplate)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)

                        HStack(spacing: 14) {
                            Label("\(rule.publicReplyVariants.count) Rotating Replies", systemImage: "arrow.triangle.2.circlepath")
                            Label("\(rule.dmsSentCount) DMs", systemImage: "paperplane.fill")
                            Label("\(rule.capturedLeadsCount) 50% Leads", systemImage: "bolt.heart.fill")
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }
                }
            }
        }
    }
}
