import SwiftUI
import AVFoundation
import UIKit

// MARK: - Camera Preview Wrapper (AVCaptureVideoPreviewLayer via UIViewRepresentable)
private struct CameraPreviewView: UIViewRepresentable {
    let isFrontCamera: Bool
    @Binding var isAuthorized: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> CameraPreviewUIView {
        let view = CameraPreviewUIView()
        view.isFrontCamera = isFrontCamera
        view.authorizationChanged = { authorized in
            DispatchQueue.main.async { isAuthorized = authorized }
        }
        view.beginAuthorization()
        return view
    }

    func updateUIView(_ uiView: CameraPreviewUIView, context: Context) {
        if uiView.isFrontCamera != isFrontCamera {
            uiView.isFrontCamera = isFrontCamera
        }
    }

    final class Coordinator {}
}

private final class CameraPreviewUIView: UIView {
    var isFrontCamera: Bool = false {
        didSet {
            if isFrontCamera != oldValue { restartSession() }
        }
    }
    var authorizationChanged: ((Bool) -> Void)?
    private let captureSession = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var isConfigured = false
    private var cameraAuthorized = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        layer.cornerRadius = 16
        clipsToBounds = true
        contentMode = .scaleAspectFill
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        captureSession.stopRunning()
    }

    func beginAuthorization() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraAuthorized = true
            authorizationChanged?(true)
            setupSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.cameraAuthorized = granted
                    self?.authorizationChanged?(granted)
                    if granted { self?.setupSession() }
                }
            }
        default:
            cameraAuthorized = false
            authorizationChanged?(false)
        }
    }

    private func setupSession() {
        guard !isConfigured, cameraAuthorized else { return }
        captureSession.beginConfiguration()
        defer { captureSession.commitConfiguration() }

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: isFrontCamera ? .front : .back),
              let input = try? AVCaptureDeviceInput(device: device),
              captureSession.canAddInput(input) else {
            return
        }
        captureSession.addInput(input)

        let layer = AVCaptureVideoPreviewLayer(session: captureSession)
        layer.videoGravity = .resizeAspectFill
        layer.frame = bounds
        self.layer.addSublayer(layer)
        self.previewLayer = layer
        isConfigured = true

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.captureSession.startRunning()
        }
    }

    private func restartSession() {
        isConfigured = false
        captureSession.stopRunning()
        captureSession.beginConfiguration()
        captureSession.inputs.forEach { captureSession.removeInput($0) }
        captureSession.commitConfiguration()
        previewLayer?.removeFromSuperlayer()
        previewLayer = nil
        setupSession()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer?.frame = bounds
    }
}

// MARK: - Camera Fallback (Simulator / Denied)
private struct CameraFallbackView: View {
    let palette: VelCallPalette

    var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 6) {
                Image(systemName: "video.slash.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundColor(palette.gold)
                Text("Camera Unavailable")
                    .font(.caption2)
                    .foregroundColor(palette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Pulsing Avatar Ring (Audio Mode)
private struct PulsingAvatarView: View {
    let name: String
    let palette: VelCallPalette
    let userId: Int?
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(palette.gold.opacity(0.2), lineWidth: 2)
                .frame(width: 160, height: 160)
                .scaleEffect(pulse ? 1.2 : 0.9)
                .opacity(pulse ? 0.0 : 0.6)
                .animation(.easeInOut(duration: 1.6).repeatForever(autoreverses: false), value: pulse)

            Circle()
                .stroke(palette.gold.opacity(0.3), lineWidth: 2)
                .frame(width: 130, height: 130)
                .scaleEffect(pulse ? 1.2 : 0.9)
                .opacity(pulse ? 0.0 : 0.6)
                .animation(.easeInOut(duration: 1.6).repeatForever(autoreverses: false).delay(0.4), value: pulse)

            LuxuryAvatarView(
                name: name,
                size: 104,
                isOnline: false,
                palette: palette,
                userId: userId ?? 0,
                avatarUrl: nil,
                hasRing: true,
                ringSeen: false
            )
        }
        .onAppear { pulse = true }
    }
}

// MARK: - E2EE Badge
private struct E2EEBadge: View {
    let isVideo: Bool
    let palette: VelCallPalette

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "lock.fill")
                .font(.system(size: 9, weight: .bold))
            Text(isVideo ? "ENCRYPTED HD VIDEO" : "ENCRYPTED HD VOICE")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
        }
        .foregroundColor(palette.gold)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(palette.glass))
        .overlay(Capsule().stroke(palette.gold.opacity(0.3), lineWidth: 0.5))
    }
}

// MARK: - Screen Share Active Banner
private struct ScreenShareBanner: View {
    let palette: VelCallPalette

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "rectangle.on.rectangle.angled.fill")
                .font(.system(size: 12, weight: .semibold))
            Text("Screen Sharing Active")
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundColor(palette.goldInk)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(palette.gold))
    }
}

// MARK: - Call Control Button
private struct CallControlButton: View {
    let icon: String
    let label: String?
    let tint: Color
    let action: () -> Void

    init(icon: String, tint: Color, label: String? = nil, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.tint = tint
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(tint)
                if let label = label {
                    Text(label)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(tint)
                        .lineLimit(1)
                }
            }
            .frame(width: 44, height: 44)
            .background(Circle().fill(.ultraThinMaterial))
            .overlay(Circle().stroke(tint.opacity(0.25), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Incoming Call Buttons
private struct IncomingCallButtons: View {
    let palette: VelCallPalette
    let acceptAction: () -> Void
    let declineAction: () -> Void

    var body: some View {
        HStack(spacing: 32) {
            VStack(spacing: 6) {
                Button(action: declineAction) {
                    Image(systemName: "phone.down.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 72, height: 72)
                        .background(Circle().fill(palette.danger))
                        .shadow(color: palette.danger.opacity(0.4), radius: 10, y: 4)
                }
                .buttonStyle(.plain)
                Text("Decline")
                    .font(.caption)
                    .foregroundColor(palette.textSecondary)
            }

            VStack(spacing: 6) {
                Button(action: acceptAction) {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundColor(palette.onGold)
                        .frame(width: 72, height: 72)
                        .background(Circle().fill(palette.gold))
                        .shadow(color: palette.gold.opacity(0.4), radius: 10, y: 4)
                }
                .buttonStyle(.plain)
                Text("Answer")
                    .font(.caption)
                    .foregroundColor(palette.textSecondary)
            }
        }
    }
}

// MARK: - Active Call Dock
private struct ActiveCallDock: View {
    let palette: VelCallPalette
    let session: VCCallSession
    @Binding var isMuted: Bool
    @Binding var isSpeakerOn: Bool
    let onMuteChanged: (Bool) -> Void
    let toggleVideo: () -> Void
    let flipCamera: () -> Void
    let toggleScreenShare: () -> Void
    let endCall: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            CallControlButton(icon: isMuted ? "mic.slash.fill" : "mic.fill", tint: isMuted ? palette.gold : palette.textPrimary) {
                VelCallHaptics.light()
                isMuted.toggle()
                onMuteChanged(isMuted)
            }
            CallControlButton(icon: isSpeakerOn ? "speaker.wave.3.fill" : "speaker.wave.2.fill", tint: isSpeakerOn ? palette.gold : palette.textPrimary) {
                VelCallHaptics.light()
                isSpeakerOn.toggle()
                VelCallAudioSession.setSpeaker(isSpeakerOn)
            }
            CallControlButton(icon: session.isVideo ? "video.fill" : "video.slash.fill", tint: session.isVideo ? palette.gold : palette.textPrimary) {
                VelCallHaptics.light()
                toggleVideo()
            }
            CallControlButton(icon: "arrow.triangle.2.circlepath.camera.fill", tint: palette.textPrimary) {
                VelCallHaptics.light()
                flipCamera()
            }
            CallControlButton(icon: "rectangle.on.rectangle.angled", tint: session.isScreenSharing ? palette.gold : palette.textPrimary) {
                VelCallHaptics.medium()
                toggleScreenShare()
            }
            Button(action: {
                VelCallHaptics.warning()
                endCall()
            }) {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(palette.danger))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .background(Capsule().fill(.ultraThinMaterial))
        .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.5))
    }
}

// MARK: - CallOverlayView
public struct CallOverlayView: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var store: VelCallStore
    @State private var connectedDate: Date?
    @State private var pipOffset: CGSize = .zero
    @State private var savedPipOffset: CGSize = .zero
    @State private var isCameraAuthorized = false
    @State private var isMuted = false
    @State private var isSpeakerOn = true
    @State private var isTorchOn = false
    @State private var showCallReactions = false
    @State private var floatingReaction: String? = nil
    @StateObject private var rtc = VelCallWebRtcController()
    public let session: VCCallSession

    public init(session: VCCallSession) {
        self.session = session
    }

    private var palette: VelCallPalette {
        colorScheme == .dark ? .noirTitanium : .glacierPearl
    }

    private var isIncoming: Bool {
        session.isIncoming && session.phase != "connected" && session.phase != "active"
    }

    private var isActive: Bool {
        session.phase == "connected" || session.phase == "active"
    }

    private var isVideo: Bool {
        session.isVideo
    }

    private var cameraAvailableHardware: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
    }

    public var body: some View {
        ZStack {
            palette.bg.ignoresSafeArea()

            // Live WebKit Hardware WebRTC Audio/Video & CoTURN PeerEngine (runs in both audio & video modes; renders localVideo PiP too)
            if !isIncoming && store.uitestInitialRoute == nil {
                VelCallWebRtcStageView(controller: rtc, isGroup: false)
                    .ignoresSafeArea()
                    .opacity(isVideo ? 1 : 0.001)
            }

            if isVideo {
                if !rtc.hasRemoteVideo {
                    remoteVideoStage
                        .allowsHitTesting(false)
                }
            } else {
                audioStage
            }

            VStack(spacing: 10) {
                topBar
                Spacer()
                if let emoji = floatingReaction {
                    Text(emoji)
                        .font(.system(size: 54))
                        .padding(14)
                        .background(Circle().fill(.ultraThinMaterial))
                        .transition(.scale.combined(with: .opacity))
                }
                if !isIncoming && showCallReactions {
                    HStack(spacing: 12) {
                        ForEach(["❤️", "👍", "😂", "😮", "👏", "✋"], id: \.self) { emoji in
                            Button {
                                triggerCallReaction(emoji)
                            } label: {
                                Text(emoji)
                                    .font(.system(size: 24))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(.ultraThinMaterial))
                    .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.5))
                }
                if isIncoming {
                    IncomingCallButtons(
                        palette: palette,
                        acceptAction: { Task { await store.acceptIncomingCall(session) } },
                        declineAction: { Task { await store.declineIncomingCall(session) } }
                    )
                } else {
                    ActiveCallDock(
                        palette: palette,
                        session: session,
                        isMuted: $store.isActiveCallMuted,
                        isSpeakerOn: $isSpeakerOn,
                        onMuteChanged: { muted in
                            store.setActiveCallMuted(muted)
                            rtc.setMuted(muted)
                        },
                        toggleVideo: {
                            store.toggleCallVideo()
                            rtc.setVideoEnabled(store.activeCall?.isVideo ?? false)
                        },
                        flipCamera: {
                            store.flipCallCamera()
                            if store.activeCall?.isFrontCamera == true {
                                isTorchOn = VelCallTorchController.setTorch(enabled: false)
                            }
                            rtc.flipCamera()
                        },
                        toggleScreenShare: {
                            store.toggleCallScreenShare()
                            rtc.setScreenSharing(store.activeCall?.isScreenSharing ?? false)
                        },
                        endCall: {
                            rtc.teardown()
                            Task { await store.endActiveCall() }
                        }
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)

            // Only mount AVCaptureSession CameraPreviewView in Simulator/UITest mode when WebRTC stage isn't holding the camera
            if isVideo && !isIncoming && store.uitestInitialRoute != nil {
                localPip
            }
        }
        .onAppear {
            VelCallAudioSession.activateCallAudio(isVideo: session.isVideo, speakerOn: isSpeakerOn)
            if session.phase == "connected" || session.phase == "active" {
                connectedDate = session.connectedAt ?? Date()
            }
            rtc.onRemoteHangup = {
                Task { await store.endActiveCall() }
            }
            if !isIncoming && store.uitestInitialRoute == nil {
                rtc.start1to1(
                    callId: session.id,
                    isCaller: !session.isIncoming,
                    isVideo: session.isVideo,
                    protectIpRelayOnly: store.prefs.protectIpInCalls ?? false
                )
            }
        }
        .onDisappear {
            if store.activeCall == nil && store.activeGroupCall == nil {
                rtc.teardown()
                VelCallAudioSession.deactivateCallAudio()
            }
        }
        .onChange(of: session.phase) { newPhase in
            if (newPhase == "connected" || newPhase == "active") {
                if connectedDate == nil {
                    connectedDate = session.connectedAt ?? Date()
                }
                if session.isIncoming && store.uitestInitialRoute == nil {
                    rtc.start1to1(
                        callId: session.id,
                        isCaller: false,
                        isVideo: session.isVideo,
                        protectIpRelayOnly: store.prefs.protectIpInCalls ?? false
                    )
                }
            }
        }
        .onChange(of: session.isFrontCamera) { isFront in
            if isFront && isTorchOn {
                isTorchOn = VelCallTorchController.setTorch(enabled: false)
            }
        }
    }

    private var remoteVideoStage: some View {
        ZStack {
            Color.black
            VStack(spacing: 12) {
                LuxuryAvatarView(
                    name: session.peerName,
                    size: 110,
                    isOnline: false,
                    palette: palette,
                    userId: session.peerId ?? 0,
                    avatarUrl: nil,
                    hasRing: true,
                    ringSeen: false
                )
                Text("Waiting for remote video...")
                    .font(.subheadline)
                    .foregroundColor(palette.textSecondary)
            }
        }
        .ignoresSafeArea()
    }

    private var audioStage: some View {
        ZStack {
            PulsingAvatarView(
                name: session.peerName,
                palette: palette,
                userId: session.peerId
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func triggerCallReaction(_ emoji: String) {
        VelCallHaptics.light()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            floatingReaction = emoji
            showCallReactions = false
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            withAnimation {
                if floatingReaction == emoji {
                    floatingReaction = nil
                }
            }
        }
    }

    private var topBar: some View {
        VStack(spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Button {
                    VelCallHaptics.selection()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                        store.isCallMinimized = true
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(palette.textPrimary)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(.ultraThinMaterial))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Minimize call")

                VStack(alignment: .leading, spacing: 3) {
                    Text(session.peerName)
                        .font(.headline.bold())
                        .foregroundColor(palette.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            if isActive {
                                if let start = connectedDate {
                                    let interval = max(0, Int(context.date.timeIntervalSince(start)))
                                    Text(String(format: "%02d:%02d", interval / 60, interval % 60))
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundColor(palette.textPrimary)
                                } else {
                                    Text("Connected")
                                        .font(.caption)
                                        .foregroundColor(palette.textSecondary)
                                }
                            } else {
                                Text(statusText)
                                    .font(.caption)
                                    .foregroundColor(palette.textSecondary)
                            }
                        }
                        HStack(spacing: 2) {
                            Image(systemName: "cellularbars")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(palette.gold)
                            Text(store.prefs.lowDataCallMode == true ? "Low Data" : "HD")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(palette.gold)
                        }
                    }
                }

                Spacer(minLength: 4)

                HStack(spacing: 8) {
                    if !isIncoming {
                        Button {
                            VelCallHaptics.selection()
                            showCallReactions.toggle()
                        } label: {
                            Image(systemName: "face.smiling")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(showCallReactions ? palette.gold : palette.textPrimary)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(.ultraThinMaterial))
                        }
                        .buttonStyle(.plain)

                        Button {
                            VelCallHaptics.selection()
                            store.isCallMinimized = true
                            if let cid = session.conversationId,
                               let conv = store.conversations.first(where: { $0.id == cid }) {
                                store.activeThreadJumpConversation = conv
                            }
                        } label: {
                            Image(systemName: "bubble.left.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(palette.textPrimary)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(.ultraThinMaterial))
                        }
                        .buttonStyle(.plain)

                        if isVideo && !session.isFrontCamera {
                            Button {
                                VelCallHaptics.light()
                                isTorchOn = VelCallTorchController.setTorch(enabled: !isTorchOn)
                            } label: {
                                Image(systemName: isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(isTorchOn ? palette.gold : palette.textPrimary)
                                    .frame(width: 34, height: 34)
                                    .background(Circle().fill(.ultraThinMaterial))
                            }
                            .buttonStyle(.plain)
                        }

                        VelCallAudioRoutePickerButton(tint: palette.gold)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(.ultraThinMaterial))
                    }
                }
            }
            .padding(.top, 8)

            HStack {
                E2EEBadge(isVideo: isVideo, palette: palette)
                if session.isScreenSharing {
                    ScreenShareBanner(palette: palette)
                }
                Spacer()
                if !isIncoming {
                    Button {
                        VelCallHaptics.selection()
                        Task {
                            await store.startOrJoinGroupCall(code: nil, title: "\(session.peerName) Room", isVideo: session.isVideo)
                        }
                    } label: {
                        Label("Add", systemImage: "person.badge.plus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(palette.gold)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(palette.glass))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var statusText: String {
        switch session.phase {
        case "incoming", "ringing": return "Ringing..."
        case "connecting": return "Connecting..."
        case "calling", "outgoing": return "Calling..."
        default: return session.phase.isEmpty ? "Calling..." : session.phase.capitalized
        }
    }

    private var localPip: some View {
        GeometryReader { geo in
            ZStack {
                if cameraAvailableHardware {
                    CameraPreviewView(
                        isFrontCamera: session.isFrontCamera,
                        isAuthorized: $isCameraAuthorized
                    )
                }
                if !cameraAvailableHardware || !isCameraAuthorized {
                    CameraFallbackView(palette: palette)
                }
            }
            .frame(width: 104, height: 148)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(palette.hairline, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.35), radius: 10, y: 4)
            .position(
                x: max(68, min(geo.size.width - 68, geo.size.width - 68 + pipOffset.width)),
                y: max(120, min(geo.size.height - 180, geo.size.height - 180 + pipOffset.height))
            )
            .gesture(
                DragGesture()
                    .onChanged { value in
                        pipOffset = CGSize(
                            width: savedPipOffset.width + value.translation.width,
                            height: savedPipOffset.height + value.translation.height
                        )
                    }
                    .onEnded { _ in
                        savedPipOffset = pipOffset
                    }
            )
            .onTapGesture {
                store.flipCallCamera()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Group Call Participant Tile
private struct GroupCallParticipantTile: View {
    let participant: VCGroupCallParticipant
    let palette: VelCallPalette
    var fillHeight: Bool = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(palette.card)
            if participant.isSpeaking {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.gold, lineWidth: 2)
                    .shadow(color: palette.gold.opacity(0.5), radius: 4)
            } else {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.gold.opacity(0.25), lineWidth: 1)
            }
            VStack(spacing: 8) {
                LuxuryAvatarView(
                    name: participant.name,
                    size: fillHeight ? 76 : 64,
                    isOnline: true,
                    palette: palette,
                    userId: participant.id,
                    avatarUrl: nil,
                    hasRing: participant.isSpeaking,
                    ringSeen: false
                )
                Text(participant.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .foregroundColor(palette.textPrimary)
                HStack(spacing: 6) {
                    if participant.isMuted {
                        Image(systemName: "mic.slash.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(palette.danger)
                    }
                    if participant.isScreenSharing {
                        Image(systemName: "rectangle.on.rectangle.angled.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(palette.gold)
                    }
                }
            }
            .padding(10)
        }
        .frame(maxWidth: .infinity, minHeight: 140, maxHeight: fillHeight ? .infinity : 165)
    }
}

// MARK: - GroupCallOverlayView
public struct GroupCallOverlayView: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var store: VelCallStore
    @State private var isGroupMuted = false
    @State private var isGroupVideoOn = true
    @State private var isHandRaised = false
    @State private var isGroupScreenSharing = false
    @State private var dynamicParticipants: [VCGroupCallParticipant] = []
    @StateObject private var groupRtc = VelCallWebRtcController()
    public let room: VCGroupCallRoom

    public init(room: VCGroupCallRoom) {
        self.room = room
    }

    private var palette: VelCallPalette {
        colorScheme == .dark ? .noirTitanium : .glacierPearl
    }

    public var body: some View {
        ZStack {
            palette.bg.ignoresSafeArea()

            VStack(spacing: 10) {
                header
                grid
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                dock
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            HStack {
                Button {
                    VelCallHaptics.selection()
                    store.isCallMinimized = true
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(palette.textPrimary)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(palette.surface2))
                }
                .buttonStyle(.plain)

                Spacer()
                Text(room.title)
                    .font(.title3.bold())
                    .foregroundColor(palette.textPrimary)
                    .lineLimit(1)
                Spacer()

                VelCallAudioRoutePickerButton(tint: palette.gold)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(palette.surface2))
            }

            HStack(spacing: 8) {
                Text(room.code)
                    .font(.caption.bold().monospaced())
                    .foregroundColor(palette.goldInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(palette.goldSoft))

                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let interval = max(0, Int(context.date.timeIntervalSince(room.startedAt)))
                    Text(String(format: "%02d:%02d", interval / 60, interval % 60))
                        .font(.caption.bold().monospaced())
                        .foregroundColor(palette.textPrimary)
                }
            }

            HStack(spacing: 12) {
                if let shareURL = URL(string: room.shareUrl) {
                    ShareLink(item: shareURL) {
                        Label("Invite", systemImage: "square.and.arrow.up")
                            .font(.callout)
                            .foregroundColor(palette.textPrimary)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    UIPasteboard.general.string = room.shareUrl
                    store.showToast("Invite link copied")
                } label: {
                    Label("Copy Link", systemImage: "doc.on.doc")
                        .font(.callout)
                        .foregroundColor(palette.textPrimary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var grid: some View {
        ZStack {
            if store.uitestInitialRoute == nil {
                VelCallWebRtcStageView(controller: groupRtc, isGroup: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .opacity(groupRtc.hasRemoteVideo ? 1 : 0.001)
            }
            if !groupRtc.hasRemoteVideo {
                let list = dynamicParticipants.isEmpty ? room.participants : dynamicParticipants
                if list.count == 1, let first = list.first {
                    GroupCallParticipantTile(participant: first, palette: palette, fillHeight: true)
                } else if list.count == 2 {
                    VStack(spacing: 10) {
                        GroupCallParticipantTile(participant: list[0], palette: palette, fillHeight: true)
                        GroupCallParticipantTile(participant: list[1], palette: palette, fillHeight: true)
                    }
                } else {
                    ScrollView {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 140), spacing: 10)],
                            spacing: 10
                        ) {
                            ForEach(list) { participant in
                                GroupCallParticipantTile(participant: participant, palette: palette, fillHeight: false)
                            }
                        }
                    }
                }
            }
        }
    }

    private var dock: some View {
        HStack(spacing: 16) {
            CallControlButton(
                icon: isGroupMuted ? "mic.slash.fill" : "mic.fill",
                tint: isGroupMuted ? palette.gold : palette.textPrimary
            ) {
                VelCallHaptics.light()
                isGroupMuted.toggle()
                groupRtc.setMuted(isGroupMuted)
            }
            CallControlButton(
                icon: isGroupVideoOn ? "video.fill" : "video.slash.fill",
                tint: isGroupVideoOn ? palette.gold : palette.textPrimary
            ) {
                VelCallHaptics.light()
                isGroupVideoOn.toggle()
                groupRtc.setVideoEnabled(isGroupVideoOn)
            }
            CallControlButton(
                icon: isHandRaised ? "hand.raised.fill" : "hand.raised",
                tint: isHandRaised ? palette.gold : palette.textPrimary
            ) {
                VelCallHaptics.selection()
                isHandRaised.toggle()
                store.showToast(isHandRaised ? "✋ Hand raised" : "Hand lowered")
            }
            CallControlButton(
                icon: "rectangle.on.rectangle.angled",
                tint: isGroupScreenSharing ? palette.gold : palette.textPrimary
            ) {
                VelCallHaptics.medium()
                isGroupScreenSharing.toggle()
                groupRtc.setScreenSharing(isGroupScreenSharing)
            }
            CallControlButton(icon: "doc.on.doc.fill", tint: palette.textPrimary) {
                VelCallHaptics.selection()
                UIPasteboard.general.string = room.shareUrl
                store.showToast("Invite link copied")
            }
            CallControlButton(icon: "phone.down.fill", tint: palette.danger) {
                VelCallHaptics.warning()
                groupRtc.teardown()
                Task { await store.leaveActiveGroupCall() }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .background(Capsule().fill(.ultraThinMaterial))
        .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.5))
        .onAppear {
            VelCallAudioSession.activateCallAudio(isVideo: isGroupVideoOn, speakerOn: true)
            groupRtc.onGroupParticipantsUpdated = { updated in
                dynamicParticipants = updated
            }
            if store.uitestInitialRoute == nil {
                groupRtc.startGroupMesh(
                    roomCode: room.code,
                    myUserId: store.currentUser?.id ?? 1,
                    isVideo: room.isVideo,
                    protectIpRelayOnly: store.prefs.protectIpInCalls ?? false
                )
            }
        }
        .onDisappear {
            if store.activeCall == nil && store.activeGroupCall == nil {
                groupRtc.teardown()
                VelCallAudioSession.deactivateCallAudio()
            }
        }
    }
}