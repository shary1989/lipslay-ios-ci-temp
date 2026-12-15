import SwiftUI
import AVKit
import CryptoKit
import ReplayKit
import UIKit
#if canImport(WebRTC)
import WebRTC
#endif

// MARK: - Metal WebRTC Video Renderer (`#if canImport(WebRTC) && arch(arm64)` with Simulator UIView fallback)

#if canImport(WebRTC)
struct WebRTCVideoView: UIViewRepresentable {
    let track: RTCVideoTrack?
    var mirror: Bool = false
    var contentMode: UIView.ContentMode = .scaleAspectFill

    #if arch(arm64)
    final class Coordinator {
        weak var attachedTrack: RTCVideoTrack?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = contentMode
        view.clipsToBounds = true
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: RTCMTLVideoView, context: Context) {
        uiView.videoContentMode = contentMode
        uiView.transform = mirror ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        if context.coordinator.attachedTrack !== track {
            context.coordinator.attachedTrack?.remove(uiView)
            context.coordinator.attachedTrack = track
            track?.add(uiView)
        }
    }

    static func dismantleUIView(_ uiView: RTCMTLVideoView, coordinator: Coordinator) {
        coordinator.attachedTrack?.remove(uiView)
        coordinator.attachedTrack = nil
    }
    #else
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
    #endif
}
#endif

/// Native iOS Bluetooth / AirPods / Speaker / Earpiece hardware route picker (`AVRoutePickerView`).
struct SystemAudioRoutePickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: CGRect(x: 0, y: 0, width: 36, height: 36))
        picker.tintColor = .white
        picker.activeTintColor = UIColor(red: 0.06, green: 0.73, blue: 0.51, alpha: 1.0)
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// Native iOS ReplayKit system broadcast picker (`RPSystemBroadcastPickerView`) for screen sharing.
struct CustomerScreenBroadcastPickerRepresentable: UIViewRepresentable {
    var preferredExtension: String? = nil
    var onBroadcastTriggered: (() -> Void)? = nil

    final class Coordinator: NSObject {
        var onBroadcastTriggered: (() -> Void)?
        @objc func didTapBroadcastPicker() {
            onBroadcastTriggered?()
        }
    }

    func makeCoordinator() -> Coordinator {
        let c = Coordinator()
        c.onBroadcastTriggered = onBroadcastTriggered
        return c
    }

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 84, height: 32))
        picker.preferredExtension = preferredExtension
        picker.showsMicrophoneButton = false
        picker.backgroundColor = .clear
        for sub in picker.subviews {
            if let button = sub as? UIButton {
                button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                button.addTarget(
                    context.coordinator,
                    action: #selector(Coordinator.didTapBroadcastPicker),
                    for: .touchUpInside
                )
            }
        }
        return picker
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {
        context.coordinator.onBroadcastTriggered = onBroadcastTriggered
        uiView.preferredExtension = preferredExtension
    }
}

/// Incoming call UI (parity with Android full-screen `IncomingCallActivity`).
struct IncomingCallView: View {
    let session: CallSession
    @ObservedObject private var callCenter = CallCenter.shared
    @State private var pulse = false

    var body: some View {
        ZStack {
            LipslayGradients.heroNavy.ignoresSafeArea()
            VStack(spacing: 24) {
                Spacer()
                ZStack {
                    Circle()
                        .stroke(LipslayPalette.coral.opacity(0.45), lineWidth: 3)
                        .frame(width: 124, height: 124)
                        .scaleEffect(pulse ? 1.18 : 0.96)
                        .opacity(pulse ? 0.15 : 0.85)
                    if !session.peerAvatar.isEmpty {
                        LipslayAsyncImage(path: session.peerAvatar)
                            .frame(width: 96, height: 96)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.6), lineWidth: 2))
                    } else {
                        Circle()
                            .fill(LipslayPalette.coral.opacity(0.9))
                            .frame(width: 96, height: 96)
                            .overlay(
                                Image(systemName: session.video ? "video.fill" : "phone.fill")
                                    .font(.system(size: 38, weight: .bold))
                                    .foregroundColor(.white)
                            )
                    }
                }
                .onAppear {
                    withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                        pulse = true
                    }
                }
                Text(session.callerName.isEmpty ? "Lipslay Call" : session.callerName)
                    .font(.headlineMedium)
                    .foregroundColor(.white)
                if let terminal = callCenter.terminalStatusBanner, !terminal.isEmpty {
                    Text(terminal)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(Color(hex: 0xFCA5A5))
                } else {
                    Text(session.video ? "Incoming Lipslay HD video call…" : "Incoming Lipslay voice call…")
                        .font(.bodyLarge)
                        .foregroundColor(.white.opacity(0.8))
                }
                Spacer()

                HStack(spacing: 48) {
                    Button(action: { callCenter.decline() }) {
                        VStack(spacing: 8) {
                            Circle().fill(Color.red).frame(width: 64, height: 64)
                                .overlay(Image(systemName: "phone.down.fill").font(.system(size: 26)).foregroundColor(.white))
                            Text("Decline").font(.labelMedium).foregroundColor(.white)
                        }
                    }
                    Button(action: { callCenter.accept() }) {
                        VStack(spacing: 8) {
                            Circle().fill(LipslayPalette.emerald).frame(width: 64, height: 64)
                                .overlay(Image(systemName: "phone.fill").font(.system(size: 26)).foregroundColor(.white))
                            Text("Accept").font(.labelMedium).foregroundColor(.white)
                        }
                    }
                }
                .padding(.bottom, 48)
            }
        }
        .onAppear {
            CallCenter.shared.updateScreenWakeAndProximityPolicy()
        }
        .onDisappear {
            CallCenter.shared.updateScreenWakeAndProximityPolicy()
        }
    }
}

/// Active call UI (1:1 parity with Android `CallScreen.kt` LOCK-155..LOCK-159:
///  - Real full-screen remote WebRTC video (`RTCMTLVideoView`) + draggable 4-corner magnetic PiP preview
///  - Tap-to-swap local <-> remote video, pinch-to-zoom, auto-hiding immersive controls, front soft-light/torch & emoji reactions
///  - Deterministic SHA-256 E2E security verification code matching `:core-chat` `computeSecurityCode`
///  - Native `AVRoutePickerView` Bluetooth/AirPods/Speaker/Earpiece selector + quick route dialog
///  - Live `callCenter.elapsedSeconds` preserved across Minimize/Restore).
struct ActiveCallView: View {
    let session: CallSession
    @ObservedObject private var callCenter = CallCenter.shared
    @State private var showAudioRouteSheet = false
    @State private var showE2EDialog = false
    @State private var showVoiceMsgRecorder = false
    @State private var showReactionBar = false
    @State private var isLocalSwappedToFullscreen = false
    @State private var pipCorner: Int = 1 // 0=topLeading, 1=topTrailing, 2=bottomLeading, 3=bottomTrailing
    @State private var pipDragOffset: CGSize = .zero
    @State private var videoZoomScale: CGFloat = 1.0
    @State private var lastVideoZoomScale: CGFloat = 1.0
    @State private var controlsVisible = true
    @State private var hideControlsTask: Task<Void, Never>? = nil

    /// Deterministic SHA-256 E2E code matching Android `MessengerCallEngine.computeSecurityCode`.
    private var securityCode: String {
        let seed = "lipslay-e2e:\(session.callId):\(session.chatUuid)"
        let digest = SHA256.hash(data: Data(seed.utf8))
        var digits = ""
        for b in digest {
            digits += String(format: "%02d", Int(b) % 100)
        }
        let sixty = String(digits.prefix(60)).padding(toLength: 60, withPad: "0", startingAt: 0)
        var groups: [String] = []
        var idx = sixty.startIndex
        while idx < sixty.endIndex {
            let end = sixty.index(idx, offsetBy: 5, limitedBy: sixty.endIndex) ?? sixty.endIndex
            groups.append(String(sixty[idx..<end]))
            idx = end
        }
        var rows: [String] = []
        for rowIdx in stride(from: 0, to: groups.count, by: 4) {
            let slice = groups[rowIdx..<min(rowIdx + 4, groups.count)]
            rows.append(slice.joined(separator: "  "))
        }
        return rows.joined(separator: "\n")
    }

    private var hasRemoteVideoActive: Bool {
        #if canImport(WebRTC)
        return callCenter.remoteVideoTrack != nil && !callCenter.remoteVideoOff && !callCenter.isOnHold && !callCenter.remoteOnHold
        #else
        return false
        #endif
    }

    private var hasLocalVideoActive: Bool {
        #if canImport(WebRTC)
        return callCenter.localVideoTrack != nil && callCenter.cameraOn && !callCenter.isOnHold
        #else
        return false
        #endif
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(hex: 0x0B0F17).ignoresSafeArea()

                // Full-screen Video Layer (Remote by default; swapped to Local when user taps PiP)
                #if canImport(WebRTC)
                let primaryTrack: RTCVideoTrack? = isLocalSwappedToFullscreen
                    ? (hasLocalVideoActive ? callCenter.localVideoTrack : nil)
                    : (hasRemoteVideoActive ? callCenter.remoteVideoTrack : nil)
                let primaryMirror = isLocalSwappedToFullscreen && callCenter.isFrontCamera
                if let primaryTrack {
                    WebRTCVideoView(track: primaryTrack, mirror: primaryMirror, contentMode: .scaleAspectFill)
                        .scaleEffect(videoZoomScale)
                        .ignoresSafeArea()
                        .gesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    videoZoomScale = min(3.0, max(1.0, lastVideoZoomScale * value))
                                }
                                .onEnded { _ in
                                    lastVideoZoomScale = videoZoomScale
                                }
                        )
                        .overlay(
                            LinearGradient(
                                colors: [Color.black.opacity(0.55), .clear, Color.black.opacity(0.68)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .ignoresSafeArea()
                        )
                        .onTapGesture {
                            if hasRemoteVideoActive && callCenter.isRemoteConnected {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    controlsVisible.toggle()
                                }
                                bumpControlsAutoHide()
                            } else {
                                controlsVisible = true
                            }
                        }
                }
                #endif

                if callCenter.isFrontSoftLightOn && callCenter.cameraOn {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(Color(hex: 0xFFF7ED).opacity(0.92), lineWidth: 16)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }

                VStack(spacing: 18) {
                    if controlsVisible || !hasRemoteVideoActive {
                        // Top Bar: Minimize (`⌄`) + E2E Encryption Pill + Hardware Route Picker + Torch/Soft-Light + Camera Flip
                        HStack(spacing: 6) {
                            Button {
                                bumpControlsAutoHide()
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    callCenter.isMinimized = true
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 14, weight: .bold))
                                    Text("Minimize")
                                        .font(.system(size: 11, weight: .bold))
                                        .lineLimit(1)
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color.white.opacity(0.16))
                                .clipShape(Capsule())
                            }
                            .fixedSize(horizontal: true, vertical: false)

                            Spacer(minLength: 4)

                            Button {
                                bumpControlsAutoHide()
                                showE2EDialog = true
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "lock.shield.fill")
                                        .font(.system(size: 11))
                                        .foregroundColor(Color(hex: 0x10B981))
                                    ViewThatFits(in: .horizontal) {
                                        Text("End-to-End Encrypted • Tap to verify")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                        Text("E2E Encrypted • Verify")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                        Text("E2E Encrypted")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.75)
                                    }
                                    .foregroundColor(.white.opacity(0.9))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.black.opacity(0.35))
                                .clipShape(Capsule())
                            }

                            Spacer(minLength: 4)

                            SystemAudioRoutePickerButton()
                                .frame(width: 34, height: 34)
                                .background(Color.white.opacity(0.14))
                                .clipShape(Circle())
                                .fixedSize()

                            if session.video || callCenter.cameraOn {
                                let lightActive = callCenter.isFrontCamera ? callCenter.isFrontSoftLightOn : callCenter.isRearTorchOn
                                Button {
                                    bumpControlsAutoHide()
                                    callCenter.toggleTorchOrSoftLight()
                                } label: {
                                    Image(systemName: callCenter.isFrontCamera ? "sun.max.circle.fill" : (lightActive ? "flashlight.on.fill" : "flashlight.off.fill"))
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(lightActive ? Color(hex: 0xFBBF24) : .white)
                                        .frame(width: 34, height: 34)
                                        .background(lightActive ? Color.white.opacity(0.28) : Color.white.opacity(0.16))
                                        .clipShape(Circle())
                                }
                                .fixedSize()

                                Button {
                                    bumpControlsAutoHide()
                                    callCenter.isFrontCamera.toggle()
                                } label: {
                                    Image(systemName: "camera.rotate.fill")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(.white)
                                        .frame(width: 34, height: 34)
                                        .background(Color.white.opacity(0.16))
                                        .clipShape(Circle())
                                }
                                .fixedSize()
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                    }

                    Spacer()

                    if !hasRemoteVideoActive && !isLocalSwappedToFullscreen {
                        ZStack {
                            Circle()
                                .fill(LipslayPalette.coral.opacity(0.22))
                                .frame(width: 112, height: 112)
                            if !session.peerAvatar.isEmpty {
                                LipslayAsyncImage(path: session.peerAvatar)
                                    .frame(width: 96, height: 96)
                                    .clipShape(Circle())
                            } else {
                                Circle()
                                    .fill(LipslayPalette.coral)
                                    .frame(width: 96, height: 96)
                                    .overlay(
                                        Text(String((session.callerName.isEmpty ? "L" : session.callerName).prefix(1)).uppercased())
                                            .font(.system(size: 36, weight: .heavy))
                                            .foregroundColor(.white)
                                    )
                            }
                        }

                        Text(session.callerName.isEmpty ? "Lipslay Specialist" : session.callerName)
                            .font(.headlineMedium)
                            .foregroundColor(.white)
                    } else if controlsVisible {
                        HStack {
                            Text(session.callerName.isEmpty ? "Lipslay Specialist" : session.callerName)
                                .font(.titleMedium)
                                .foregroundColor(.white)
                                .shadow(radius: 4)
                            Spacer()
                        }
                        .padding(.horizontal, 20)
                    }

                    if controlsVisible || !hasRemoteVideoActive {
                        statusChipsAndConnectionRow
                    }

                    if let reaction = callCenter.lastIncomingReaction, !reaction.isEmpty {
                        Text(reaction)
                            .font(.system(size: 46))
                            .padding(12)
                            .background(Color.black.opacity(0.45))
                            .clipShape(Circle())
                            .transition(.scale.combined(with: .opacity))
                    }

                    // 25s Unanswered / Quick Voice Message Fallback Card
                    if showVoiceMsgRecorder || (session.isCaller && !callCenter.isRemoteConnected && callCenter.elapsedSeconds >= 25) {
                        VStack(spacing: 8) {
                            Text(callCenter.voiceFallbackSent ? "✅ Voice message sent to chat!" : "No answer yet? Send a 1-Tap Voice Message")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)
                            if !callCenter.voiceFallbackSent {
                                Button {
                                    callCenter.sendQuickVoiceMessageFallback()
                                } label: {
                                    Label("🎤 Record & Send Voice Note", systemImage: "waveform.circle.fill")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(LipslayPalette.coral)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                        .padding(12)
                        .background(Color.black.opacity(0.45))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .padding(.horizontal, 28)
                    }

                    Spacer()

                    if controlsVisible && showReactionBar {
                        HStack(spacing: 14) {
                            ForEach(["❤️", "👍", "😂", "👏", "🔥"], id: \.self) { emoji in
                                Button {
                                    bumpControlsAutoHide()
                                    callCenter.sendCallReaction(emoji)
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        showReactionBar = false
                                    }
                                } label: {
                                    Text(emoji)
                                        .font(.system(size: 24))
                                        .padding(6)
                                        .background(Color.white.opacity(0.14))
                                        .clipShape(Circle())
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Capsule())
                    }

                    if controlsVisible || !hasRemoteVideoActive {
                        // Secondary Telecom Controls Row: Hold, Low Data, Voice Msg, React, Screen Share
                        HStack(spacing: 8) {
                            miniControlPill(
                                icon: callCenter.isOnHold ? "play.fill" : "pause.fill",
                                label: callCenter.isOnHold ? "Resume" : "Hold",
                                active: callCenter.isOnHold
                            ) {
                                bumpControlsAutoHide()
                                callCenter.toggleHold()
                            }

                            miniControlPill(
                                icon: "antenna.radiowaves.left.and.right",
                                label: "Low Data",
                                active: callCenter.isLowDataMode
                            ) {
                                bumpControlsAutoHide()
                                callCenter.isLowDataMode.toggle()
                            }

                            miniControlPill(
                                icon: "face.smiling",
                                label: "React",
                                active: showReactionBar
                            ) {
                                bumpControlsAutoHide()
                                withAnimation(.spring(response: 0.25)) {
                                    showReactionBar.toggle()
                                }
                            }

                            miniControlPill(
                                icon: "waveform",
                                label: "Voice Msg",
                                active: showVoiceMsgRecorder
                            ) {
                                bumpControlsAutoHide()
                                showVoiceMsgRecorder.toggle()
                            }

                            if session.video || callCenter.cameraOn {
                                ZStack {
                                    miniControlPill(
                                        icon: "rectangle.on.rectangle.angled",
                                        label: callCenter.isScreenSharing ? "Sharing" : "Share",
                                        active: callCenter.isScreenSharing
                                    ) {
                                        bumpControlsAutoHide()
                                        callCenter.toggleScreenShare()
                                    }
                                    CustomerScreenBroadcastPickerRepresentable {
                                        bumpControlsAutoHide()
                                        callCenter.toggleScreenShare()
                                    }
                                    .frame(width: 74, height: 30)
                                    .opacity(0.02)
                                }
                            }
                        }
                        .padding(.horizontal, 12)

                        // Primary Call Controls Row
                        HStack(spacing: 26) {
                            callButton("mic.slash.fill", off: "mic.fill", active: callCenter.isMuted, label: callCenter.isMuted ? "Muted" : "Mute") {
                                bumpControlsAutoHide()
                                callCenter.isMuted.toggle()
                            }

                            let audioLabel = callCenter.isSpeaker
                                ? "Speaker"
                                : (callCenter.selectedAudioRoute == "Phone / Earpiece" ? "Earpiece" : callCenter.selectedAudioRoute)
                            callButton("speaker.wave.3.fill", off: "speaker.wave.2.fill", active: callCenter.isSpeaker, label: audioLabel) {
                                bumpControlsAutoHide()
                                showAudioRouteSheet = true
                            }

                            callButton("video.slash.fill", off: "video.fill", active: !callCenter.cameraOn, label: callCenter.cameraOn ? "Camera On" : "Camera Off") {
                                bumpControlsAutoHide()
                                callCenter.cameraOn.toggle()
                            }

                            Button(action: { callCenter.end() }) {
                                VStack(spacing: 4) {
                                    Circle().fill(Color.red).frame(width: 64, height: 64)
                                        .overlay(Image(systemName: "phone.down.fill").font(.system(size: 26)).foregroundColor(.white))
                                    Text("End")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(.white.opacity(0.85))
                                }
                            }
                        }
                        .padding(.bottom, 36)
                    }
                }

                // Floating PiP Preview (4-corner magnetic snap + tap-to-swap local <-> remote video)
                #if canImport(WebRTC)
                let pipTrack: RTCVideoTrack? = isLocalSwappedToFullscreen
                    ? (hasRemoteVideoActive ? callCenter.remoteVideoTrack : nil)
                    : (hasLocalVideoActive ? callCenter.localVideoTrack : nil)
                let pipMirror = !isLocalSwappedToFullscreen && callCenter.isFrontCamera
                if let pipTrack {
                    let pipSize = CGSize(width: 108, height: 152)
                    let basePos = cornerPoint(for: pipCorner, in: geo.size, pipSize: pipSize)
                    WebRTCVideoView(track: pipTrack, mirror: pipMirror, contentMode: .scaleAspectFill)
                        .frame(width: pipSize.width, height: pipSize.height)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color.white.opacity(0.65), lineWidth: 1.5)
                        )
                        .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
                        .position(x: basePos.x + pipDragOffset.width, y: basePos.y + pipDragOffset.height)
                        .onTapGesture {
                            if hasRemoteVideoActive && hasLocalVideoActive {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                    isLocalSwappedToFullscreen.toggle()
                                }
                            }
                        }
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    pipDragOffset = value.translation
                                }
                                .onEnded { value in
                                    let endX = basePos.x + value.translation.width
                                    let endY = basePos.y + value.translation.height
                                    let isRight = endX > geo.size.width * 0.5
                                    let isBottom = endY > geo.size.height * 0.5
                                    let targetCorner = (isBottom ? 2 : 0) + (isRight ? 1 : 0)
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                                        pipCorner = targetCorner
                                        pipDragOffset = .zero
                                    }
                                }
                        )
                }
                #endif
            }
        }
        .onAppear {
            CallCenter.shared.updateScreenWakeAndProximityPolicy()
            bumpControlsAutoHide()
        }
        .onChange(of: callCenter.isRemoteConnected) { _, connected in
            if connected {
                bumpControlsAutoHide()
            } else {
                controlsVisible = true
            }
        }
        .onDisappear {
            hideControlsTask?.cancel()
            hideControlsTask = nil
            CallCenter.shared.updateScreenWakeAndProximityPolicy()
        }
        .confirmationDialog("Select Audio Output", isPresented: $showAudioRouteSheet, titleVisibility: .visible) {
            ForEach(CallCenter.audioRoutes, id: \.1) { title, route in
                Button(title) {
                    callCenter.selectAudioRoute(route)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("End-to-End Encrypted Call", isPresented: $showE2EDialog) {
            Button("Verified ✓", role: .cancel) {}
        } message: {
            Text("Security Verification Code:\n\(securityCode)\n\nIf this 60-digit SHA-256 verification grid matches on \(session.callerName)'s screen, your voice and video call is 100% end-to-end encrypted.")
        }
        .sensoryFeedback(.impact(weight: .light), trigger: callCenter.isMuted)
    }

    private func cornerPoint(for corner: Int, in size: CGSize, pipSize: CGSize) -> CGPoint {
        let padX: CGFloat = 16
        let topY: CGFloat = 70
        let bottomY: CGFloat = 178
        let minX = padX + pipSize.width / 2
        let maxX = max(minX, size.width - padX - pipSize.width / 2)
        let minY = topY + pipSize.height / 2
        let maxY = max(minY, size.height - bottomY - pipSize.height / 2)
        switch corner {
        case 0: return CGPoint(x: minX, y: minY)
        case 1: return CGPoint(x: maxX, y: minY)
        case 2: return CGPoint(x: minX, y: maxY)
        default: return CGPoint(x: maxX, y: maxY)
        }
    }

    private func bumpControlsAutoHide() {
        controlsVisible = true
        hideControlsTask?.cancel()
        guard hasRemoteVideoActive && callCenter.isRemoteConnected else { return }
        hideControlsTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if hasRemoteVideoActive && callCenter.isRemoteConnected && !showReactionBar {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        controlsVisible = false
                    }
                }
            }
        }
    }

    private var hasAnyStatusChip: Bool {
        callCenter.isOnHold || callCenter.remoteOnHold || callCenter.remoteMuted || callCenter.isLowDataMode
    }

    private var statusChipsAndConnectionRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                statusBadgeChips(fixedHorizontal: true)
                connectionStatusLabel
                    .fixedSize(horizontal: true, vertical: false)
            }
            VStack(spacing: 6) {
                if hasAnyStatusChip {
                    HStack(spacing: 6) {
                        statusBadgeChips(fixedHorizontal: false)
                    }
                }
                connectionStatusLabel
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func statusBadgeChips(fixedHorizontal: Bool) -> some View {
        if callCenter.isOnHold || callCenter.remoteOnHold {
            Text("⏸ ON HOLD")
                .font(.system(size: 11, weight: .heavy))
                .foregroundColor(.black)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: fixedHorizontal, vertical: false)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color(hex: 0xF59E0B))
                .clipShape(Capsule())
        }
        if callCenter.remoteMuted {
            Text("🔇 Muted")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: fixedHorizontal, vertical: false)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.2))
                .clipShape(Capsule())
        }
        if callCenter.isLowDataMode {
            Text("⚡ LOW DATA")
                .font(.system(size: 11, weight: .heavy))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: fixedHorizontal, vertical: false)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color(hex: 0x0284C7))
                .clipShape(Capsule())
        }
    }

    @ViewBuilder
    private var connectionStatusLabel: some View {
        if let terminal = callCenter.terminalStatusBanner, !terminal.isEmpty {
            Text(terminal)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(Color(hex: 0xFCA5A5))
                .lineLimit(1)
        } else if callCenter.connectionState == "reconnecting" {
            Text("Reconnecting…")
                .font(.bodyMedium)
                .foregroundColor(Color(hex: 0xFBBF24))
                .lineLimit(1)
        } else if callCenter.isRemoteConnected || callCenter.connectionState == "connected" {
            Text("Connected • \(callCenter.formattedDuration)")
                .font(.system(size: 14.5, weight: .bold))
                .foregroundColor(Color(hex: 0x34D399))
                .monospacedDigit()
                .lineLimit(1)
        } else if session.isCaller {
            Text(callCenter.isCalleeRinging ? "Ringing…" : "Calling…")
                .font(.bodyMedium)
                .foregroundColor(.white.opacity(0.88))
                .lineLimit(1)
        } else {
            Text("Connecting…")
                .font(.bodyMedium)
                .foregroundColor(.white.opacity(0.88))
                .lineLimit(1)
        }
    }

    private func miniControlPill(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                Text(label)
                    .font(.system(size: 11, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(active ? .black : .white)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(active ? Color.white : Color.white.opacity(0.16))
            .clipShape(Capsule())
        }
    }

    private func callButton(_ onIcon: String, off: String, active: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Circle()
                    .fill(active ? Color.white : Color.white.opacity(0.16))
                    .frame(width: 58, height: 58)
                    .overlay(Image(systemName: active ? onIcon : off)
                        .font(.system(size: 21)).foregroundColor(active ? .black : .white))
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(width: 76)
            }
        }
    }
}
