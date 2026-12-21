import Foundation
import Combine
import AVFoundation
import CoreMedia
import UIKit
#if canImport(WebRTC)
import WebRTC
#endif

extension Notification.Name {
    static let lipslayCallHistoryDidChange = Notification.Name("lipslayCallHistoryDidChange")
    static let lipslayStopVoiceNotePlayback = Notification.Name("lipslayStopVoiceNotePlayback")
}

/// `@MainActor` thread-safe WebRTC calling & signaling engine
/// (1:1 protocol parity with `:core-chat` `MessengerCallEngine.kt` + `CallNavState` LOCK-01..LOCK-164).
///
/// Key guarantees:
///  - `< 1.5s` 1-Step Outgoing Dial (`startOutgoingCall`): immediately opens `ActiveCallView` in `"Calling…"`,
///    pre-generates CRLF-normalized `offer_sdp` on the SINGLE `RTCPeerConnection`, and posts `offer_sdp`
///    directly in `POST /messenger/calls` (or `/messenger/video-calls`).
///  - Transitions `"Calling…"` -> `"Ringing…"` ONLY when `callee_ringing == true` or signal `type == "ringing"` arrives.
///  - Renders Emerald `#34D399` `"Connected • MM:SS"` when ICE connects.
///  - Sends `{"type": "declined"}` on decline and shows `"Call Declined"` / `"No Answer"` / `"Line Busy"`
///    in `#FCA5A5` for `1.25s` before `clear()`.
///  - `4.0s` ICE Restart Watchdog (caller `IceRestart: "true"`, callee `{"type": "ice_restart_request"}`).
///  - Renews long-running call sessions every `25 min` (`1500s`) via `POST /v1/calls/{id}/renew-session`
///    without mutating an already-connected `RTCPeerConnection`.
///  - Backs off incoming-call polling on HTTP `401` and throttles to `12s` when `RealtimeChatClient` WS is connected.
@MainActor
final class CallCenter: NSObject, ObservableObject {
    static let shared = CallCenter()

    @Published var activeSession: CallSession? {
        didSet {
            handleSessionTransition(oldActive: oldValue, newActive: activeSession)
            updateScreenWakeAndProximityPolicy()
        }
    }
    @Published var incomingSession: CallSession? {
        didSet {
            updateScreenWakeAndProximityPolicy()
        }
    }
    @Published var isRemoteConnected = false
    @Published var isCalleeRinging = false
    @Published var terminalStatusBanner: String? = nil
    @Published var elapsedSeconds: Int = 0
    @Published var isMinimized = false {
        didSet {
            guard oldValue != isMinimized else { return }
            updateScreenWakeAndProximityPolicy()
        }
    }
    @Published var isMuted = false {
        didSet {
            guard oldValue != isMuted else { return }
            applyLocalMediaTrackStates()
            if !isSuppressingCallKitSync {
                CallKitProvider.shared.syncMute(isMuted)
            }
            if let cid = activeSession?.callId, !cid.isEmpty, !cid.hasPrefix("dialing_") {
                let mutedNow = isMuted
                Task {
                    await self.postSignal(callId: cid, payload: ["type": "mute_state", "muted": mutedNow])
                }
            }
        }
    }
    @Published var isSpeaker = false
    @Published var cameraOn = false {
        didSet {
            guard oldValue != cameraOn else { return }
            applyLocalMediaTrackStates()
            if cameraOn {
                configureAudioSession(isVideo: true, activateImmediately: false)
                if selectedAudioRoute == "Phone / Earpiece" {
                    selectAudioRoute("Speaker")
                }
            } else {
                isFrontSoftLightOn = false
            }
            updateScreenWakeAndProximityPolicy()
            if let cid = activeSession?.callId, !cid.isEmpty, !cid.hasPrefix("dialing_") {
                let enabledNow = cameraOn
                Task {
                    await self.postSignal(callId: cid, payload: ["type": "video_state", "video_enabled": enabledNow])
                }
            }
        }
    }
    @Published var isFrontCamera = true {
        didSet {
            guard oldValue != isFrontCamera else { return }
            if isFrontCamera {
                setRearTorch(enabled: false)
            } else {
                isFrontSoftLightOn = false
            }
            switchCameraPosition(toFront: isFrontCamera)
        }
    }
    @Published var isFrontSoftLightOn = false {
        didSet {
            guard oldValue != isFrontSoftLightOn else { return }
            applyFrontSoftLightBrightness()
        }
    }
    @Published var isRearTorchOn = false
    @Published var lastIncomingReaction: String? = nil
    @Published var isOnHold = false {
        didSet {
            guard oldValue != isOnHold else { return }
            applyLocalMediaTrackStates()
        }
    }
    @Published var remoteOnHold = false
    @Published var remoteMuted = false
    @Published var remoteVideoOff = false {
        didSet {
            guard oldValue != remoteVideoOff else { return }
            updateScreenWakeAndProximityPolicy()
        }
    }
    @Published var isLowDataMode = false {
        didSet {
            guard oldValue != isLowDataMode else { return }
            applyBitrateProfile(lowData: isLowDataMode)
        }
    }
    @Published var isScreenSharing = false {
        didSet {
            guard oldValue != isScreenSharing else { return }
            if let cid = activeSession?.callId, !cid.isEmpty, !cid.hasPrefix("dialing_") {
                let sharingNow = isScreenSharing
                Task {
                    await self.postSignal(callId: cid, payload: ["type": "screen_share_state", "sharing": sharingNow])
                }
            }
        }
    }
    @Published var selectedAudioRoute = "Phone / Earpiece"
    @Published var voiceFallbackSent = false
    @Published var connectionState = "idle"

    #if canImport(WebRTC)
    @Published var localVideoTrack: RTCVideoTrack?
    @Published var remoteVideoTrack: RTCVideoTrack?
    #endif

    var formattedDuration: String {
        let m = elapsedSeconds / 60
        let s = elapsedSeconds % 60
        return String(format: "%02d:%02d", m, s)
    }

    var callStatusDisplayText: String {
        if let term = terminalStatusBanner, !term.isEmpty {
            return term
        }
        if connectionState == "reconnecting" {
            return "Reconnecting…"
        }
        if isRemoteConnected || connectionState == "connected" {
            return "Connected • \(formattedDuration)"
        }
        if activeSession?.isCaller == true {
            return isCalleeRinging ? "Ringing…" : "Calling…"
        }
        return "Connecting…"
    }

    static let audioRoutes = [
        ("🎧 Bluetooth", "Bluetooth"),
        ("🔌 Wired Headphones", "Wired Headphones"),
        ("🔊 Speaker", "Speaker"),
        ("📱 Phone / Earpiece", "Phone / Earpiece")
    ]

    private var api: ApiClient { AppEnvironment.shared.api }
    private var cancellables = Set<AnyCancellable>()
    private var incomingWatcherTask: Task<Void, Never>?
    private var callSignalTask: Task<Void, Never>?
    private var durationTimerTask: Task<Void, Never>?
    private var iceWatchdogTask: Task<Void, Never>?
    private var iceDisconnectRecoveryTask: Task<Void, Never>?
    private var sessionRenewalTask: Task<Void, Never>?
    private var terminalClearTask: Task<Void, Never>?
    private var incomingExpiryTask: Task<Void, Never>?
    private var outgoingDialTask: Task<Void, Never>?
    private var ringtonePlayer: AVAudioPlayer?
    private var routeObserver: NSObjectProtocol?
    private var screenCaptureObserver: NSObjectProtocol?
    private var appActiveObserver: NSObjectProtocol?
    private var reactionClearTask: Task<Void, Never>?
    private var savedUserScreenBrightness: CGFloat? = nil

    private var isSuppressingCallKitSync = false
    private var isDialingOutgoing = false
    private var bootstrappedCallId: String = ""
    private var lastSeq: Int = 0
    private var processedSignalKeys: Set<String> = []
    private var pendingRemoteCandidates: [[String: Any]] = []
    private var hasRemoteDescriptionSet = false
    private var hasLocalDescriptionPosted = false
    private var pendingOfferSdp: String?
    private var lastHandledOfferSdp: String?
    private var lastHandledAnswerSdp: String?
    private var isHandlingOffer = false
    private var isHandlingAnswer = false
    private var outgoingIceQueue: [[String: Any]] = []
    private var iceFlushTask: Task<Void, Never>?
    private var recentlyHandledCallIds: [String: Date] = [:]

    // Cached RTC ICE servers & 401 incoming-watcher backoff state
    private var cachedIceServers: [IceServer] = []
    private var cachedIceServersAt: Date? = nil
    private var incomingPollConsecutive401s: Int = 0
    private var incomingPollBackoffUntil: Date? = nil

    #if canImport(WebRTC)
    private static let rtcFactoryInitialized: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        let encoderFactory = RTCDefaultVideoEncoderFactory()
        let decoderFactory = RTCDefaultVideoDecoderFactory()
        return RTCPeerConnectionFactory(encoderFactory: encoderFactory, decoderFactory: decoderFactory)
    }()

    /// LOCK-02: Single active `RTCPeerConnection` instance per call lifecycle.
    private var peerConnection: RTCPeerConnection?
    private var peerDelegateProxy: WebRTCPeerDelegateProxy?
    private var localAudioTrack: RTCAudioTrack?
    private var videoSource: RTCVideoSource?
    private var videoCapturer: RTCCameraVideoCapturer?
    private var isCameraCapturing = false
    #endif

    override private init() {
        super.init()

        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshSelectedRouteFromSystem()
            }
        }

        screenCaptureObserver = NotificationCenter.default.addObserver(
            forName: UIScreen.capturedDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeSession != nil else { return }
                let isCaptured = UIScreen.screens.contains { $0.isCaptured }
                if self.isScreenSharing != isCaptured {
                    self.isScreenSharing = isCaptured
                }
                self.updateScreenWakeAndProximityPolicy()
            }
        }

        appActiveObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateScreenWakeAndProximityPolicy()
            }
        }

        SessionStore.shared.$token
            .receive(on: DispatchQueue.main)
            .sink { [weak self] token in
                guard let self else { return }
                let trimmed = (token ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                self.incomingPollConsecutive401s = 0
                self.incomingPollBackoffUntil = nil
                if !trimmed.isEmpty {
                    self.startIncomingCallWatcher()
                    Task { _ = await self.fetchRtcConfigIceServers() }
                } else {
                    self.stopIncomingCallWatcher()
                    self.clear()
                }
            }
            .store(in: &cancellables)

        // Soketi real-time call listeners (`messenger.call.ringing`, `messenger.call.signal`, `messenger.call.ended`)
        RealtimeChatClient.shared.callRingingSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] callObj in
                guard let self else { return }
                let cid = callObj.string("call_id", default: callObj.string("id"))
                if let active = self.activeSession, active.isCaller, (cid.isEmpty || cid == active.callId) {
                    self.markCalleeRinging()
                    return
                }
                self.handleIncomingCallObject(callObj)
            }
            .store(in: &cancellables)

        RealtimeChatClient.shared.callSignalSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] sigObj in
                guard let self else { return }
                let currentId = self.activeSession?.callId ?? self.incomingSession?.callId ?? ""
                guard !currentId.isEmpty, !currentId.hasPrefix("dialing_") else { return }
                Task { await self.processSignalObject(sigObj, callId: currentId) }
            }
            .store(in: &cancellables)

        RealtimeChatClient.shared.callEndedSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] callObj in
                guard let self else { return }
                let endedId = callObj.string("call_id", default: callObj.string("id"))
                let currentId = self.activeSession?.callId ?? self.incomingSession?.callId ?? ""
                guard !currentId.isEmpty, (endedId.isEmpty || endedId == currentId) else { return }
                let reason = callObj.string("reason", default: callObj.string("status")).lowercased()
                if !self.isRemoteConnected {
                    if reason.contains("busy") {
                        self.showTerminalStatusAndClear("Line Busy", callId: currentId)
                        return
                    }
                    if ["declined", "decline", "rejected", "reject"].contains(reason) {
                        self.showTerminalStatusAndClear("Call Declined", callId: currentId)
                        return
                    }
                    if ["missed", "timeout", "no_answer"].contains(reason) && self.activeSession?.isCaller == true {
                        self.showTerminalStatusAndClear("No Answer", callId: currentId)
                        return
                    }
                }
                self.markCallHandled(currentId)
                NotificationCenter.default.post(name: .lipslayCallHistoryDidChange, object: nil)
                CallKitProvider.shared.reportRemoteEnded()
                self.clear()
            }
            .store(in: &cancellables)

        if SessionStore.shared.isLoggedIn {
            startIncomingCallWatcher()
            Task { _ = await self.fetchRtcConfigIceServers() }
        }
    }

    deinit {
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
        }
        if let screenCaptureObserver {
            NotificationCenter.default.removeObserver(screenCaptureObserver)
        }
        if let appActiveObserver {
            NotificationCenter.default.removeObserver(appActiveObserver)
        }
    }

    // MARK: - Video Call Screen Wake, Proximity Lock & Soft-Light / Torch

    var isEffectiveVideoCall: Bool {
        #if canImport(WebRTC)
        let hasRemoteVid = (remoteVideoTrack != nil && !remoteVideoOff)
        #else
        let hasRemoteVid = false
        #endif
        return (activeSession?.video == true)
            || (incomingSession?.video == true)
            || cameraOn
            || hasRemoteVid
            || isScreenSharing
    }

    private var activeWindowScreen: UIScreen? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first)?.screen
    }

    func updateScreenWakeAndProximityPolicy() {
        let hasAnyCall = (activeSession != nil || incomingSession != nil || isDialingOutgoing)
        guard hasAnyCall else {
            UIDevice.current.isProximityMonitoringEnabled = false
            UIApplication.shared.isIdleTimerDisabled = false
            restoreSavedScreenBrightnessIfNeeded()
            return
        }

        // Prevent iOS auto-lock / screen dimming after a few seconds during video or active calls
        UIApplication.shared.isIdleTimerDisabled = true

        if isEffectiveVideoCall {
            // Never allow proximity sensor to black out screen during video calls
            UIDevice.current.isProximityMonitoringEnabled = false
        } else {
            let shouldUseProximity = (activeSession != nil)
                && !isMinimized
                && !isSpeaker
                && selectedAudioRoute == "Phone / Earpiece"
            UIDevice.current.isProximityMonitoringEnabled = shouldUseProximity
        }
    }

    func toggleTorchOrSoftLight() {
        if isFrontCamera {
            setRearTorch(enabled: false)
            isFrontSoftLightOn.toggle()
        } else {
            isFrontSoftLightOn = false
            setRearTorch(enabled: !isRearTorchOn)
        }
    }

    private func applyFrontSoftLightBrightness() {
        guard let screen = activeWindowScreen else { return }
        if isFrontSoftLightOn {
            if savedUserScreenBrightness == nil {
                savedUserScreenBrightness = screen.brightness
            }
            screen.brightness = 1.0
        } else {
            restoreSavedScreenBrightnessIfNeeded()
        }
    }

    private func restoreSavedScreenBrightnessIfNeeded() {
        if let saved = savedUserScreenBrightness, let screen = activeWindowScreen {
            screen.brightness = saved
        }
        savedUserScreenBrightness = nil
    }

    private func setRearTorch(enabled: Bool) {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              device.hasTorch else {
            isRearTorchOn = false
            return
        }
        do {
            try device.lockForConfiguration()
            if enabled && device.isTorchModeSupported(.on) {
                try device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
                isRearTorchOn = true
            } else {
                device.torchMode = .off
                isRearTorchOn = false
            }
            device.unlockForConfiguration()
        } catch {
            isRearTorchOn = false
        }
    }

    func sendCallReaction(_ emoji: String) {
        let clean = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        showReactionBanner(clean)
        if let cid = activeSession?.callId, !cid.isEmpty, !cid.hasPrefix("dialing_") {
            Task {
                await postSignal(callId: cid, payload: ["type": "reaction", "emoji": clean])
            }
        }
    }

    private func showReactionBanner(_ emoji: String) {
        lastIncomingReaction = emoji
        reactionClearTask?.cancel()
        reactionClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled, let self else { return }
            self.lastIncomingReaction = nil
        }
    }

    // MARK: - LOCK-01 & LOCK-55 Strict SDP CRLF + Opus FEC Normalizer

    nonisolated static func normalizeSdpCrlf(_ rawSdp: String) -> String {
        let trimmed = rawSdp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let opusParams = [
            "useinbandfec=1",
            "usedtx=0",
            "maxaveragebitrate=48000",
            "stereo=0",
            "sprop-stereo=0"
        ]
        let unified = trimmed
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = unified
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: " \t")) }
            .filter { !$0.isEmpty }

        var opusPts: Set<String> = []
        for line in rawLines where line.hasPrefix("a=rtpmap:") {
            if line.lowercased().contains("opus/48000") {
                let rest = line.dropFirst("a=rtpmap:".count)
                if let pt = rest.split(separator: " ", maxSplits: 1).first, !pt.isEmpty {
                    opusPts.insert(String(pt))
                }
            }
        }

        let lines = rawLines
            .map { rawLine -> String in
                var line = rawLine
                let isOpusFmtp = opusPts.contains { pt in
                    line.hasPrefix("a=fmtp:\(pt) ") || line == "a=fmtp:\(pt)"
                }
                if isOpusFmtp {
                    for param in opusParams {
                        let key = param.components(separatedBy: "=").first ?? param
                        if !line.contains("\(key)=") {
                            line = line.hasSuffix(" ") ? "\(line)\(param)" : "\(line);\(param)"
                        }
                    }
                }
                return line
            }
        guard !lines.isEmpty else { return "" }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    // MARK: - `< 1.5s` 1-Step Outgoing Dial (`offer_sdp` Pre-Generated on Single `RTCPeerConnection`)

    func startOutgoingCall(
        chatUuid: String,
        peerName: String,
        peerAvatar: String = "",
        video: Bool
    ) {
        let cleanUuid = chatUuid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUuid.isEmpty else { return }
        guard activeSession == nil && incomingSession == nil && !isDialingOutgoing else { return }

        terminalClearTask?.cancel()
        terminalClearTask = nil
        terminalStatusBanner = nil
        isDialingOutgoing = true
        NotificationCenter.default.post(name: .lipslayStopVoiceNotePlayback, object: nil)
        updateScreenWakeAndProximityPolicy()

        let resolvedPeer = peerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Lipslay Specialist"
            : peerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let provisionalId = "dialing_\(UUID().uuidString)"
        let seedServers = cachedIceServers.isEmpty ? CallSession.defaultIceServers() : cachedIceServers
        let provisional = CallSession(
            callId: provisionalId,
            chatUuid: cleanUuid,
            video: video,
            callerName: resolvedPeer,
            peerAvatar: peerAvatar,
            isCaller: true,
            signaling: "http",
            iceServers: seedServers,
            livekitToken: nil,
            livekitUrl: nil
        )

        // Lock bootstrappedCallId BEFORE setting activeSession so handleSessionTransition never creates a duplicate PC!
        bootstrappedCallId = provisionalId
        isMinimized = false
        isRemoteConnected = false
        isCalleeRinging = false
        elapsedSeconds = 0
        cameraOn = video
        connectionState = "calling"
        activeSession = provisional

        RealtimeChatClient.shared.subscribeConversation(uuid: cleanUuid)
        let restrictedRegion = CallKitProvider.shared.isCallKitRestrictedRegion
        configureAudioSession(isVideo: video, activateImmediately: restrictedRegion)
        if restrictedRegion {
            playRingtone(mode: .outgoingRingback)
        }
        startDurationTimer()

        outgoingDialTask?.cancel()
        outgoingDialTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isDialingOutgoing = false }

            let effectiveServers: [IceServer]
            if !self.cachedIceServers.isEmpty,
               let ts = self.cachedIceServersAt,
               Date().timeIntervalSince(ts) < 600 {
                effectiveServers = self.cachedIceServers
            } else {
                let fetched = await self.fetchRtcConfigIceServers()
                effectiveServers = fetched.isEmpty ? CallSession.defaultIceServers() : fetched
            }
            guard !Task.isCancelled, self.activeSession?.callId == provisionalId else { return }

            await self.setupPeerConnection(for: provisional, iceServers: effectiveServers)
            guard !Task.isCancelled, self.activeSession?.callId == provisionalId else { return }

            let preGeneratedOffer = await self.generateLocalOfferSdp(isVideo: video, iceRestart: false)
            guard !Task.isCancelled, self.activeSession?.callId == provisionalId else { return }

            var dialBody: [String: Any] = [
                "uuid": cleanUuid,
                "chat_uuid": cleanUuid,
                "video": video
            ]
            if !preGeneratedOffer.isEmpty {
                dialBody["offer_sdp"] = preGeneratedOffer
            }

            do {
                let dialRes: LipslayJSON
                if video {
                    if let vidRes = try? await self.api.post("/messenger/video-calls", dialBody) {
                        dialRes = vidRes
                    } else {
                        dialRes = try await self.api.post("/messenger/calls", dialBody)
                    }
                } else {
                    dialRes = try await self.api.post("/messenger/calls", dialBody)
                }

                guard !Task.isCancelled, self.activeSession?.callId == provisionalId else { return }

                let rootObj = dialRes.json("data").object != nil ? dialRes.json("data") : dialRes
                let callObj = rootObj.json("call").object != nil ? rootObj.json("call") : rootObj
                let statusLower = callObj.string("status", default: rootObj.string("status")).lowercased()
                if statusLower == "busy" {
                    self.showTerminalStatusAndClear("Line Busy", callId: provisionalId)
                    return
                }

                var realSession = CallSession.from(
                    dialRes,
                    fallbackChatUuid: cleanUuid,
                    fallbackPeerName: resolvedPeer
                )
                realSession.isCaller = true
                if realSession.peerAvatar.isEmpty && !peerAvatar.isEmpty {
                    realSession.peerAvatar = peerAvatar
                }
                guard !realSession.callId.isEmpty else {
                    self.showTerminalStatusAndClear("No Answer", callId: provisionalId)
                    return
                }

                #if canImport(WebRTC)
                self.peerDelegateProxy?.updateCallId(realSession.callId)
                #endif

                self.bootstrappedCallId = realSession.callId
                self.activeSession = realSession

                if realSession.calleeRinging
                    || callObj.bool("callee_ringing", default: rootObj.bool("callee_ringing"))
                    || statusLower == "ringing" {
                    self.markCalleeRinging()
                }

                CallKitProvider.shared.startOutgoingCall(
                    callId: realSession.callId,
                    calleeName: realSession.callerName,
                    video: video
                )

                self.hasLocalDescriptionPosted = true
                await self.flushOutgoingIceBatch(callId: realSession.callId)

                // Fast-path if callee already attached an immediate answer_sdp
                let immediateAnswer = callObj.string("answer_sdp", default: rootObj.string("answer_sdp"))
                if !immediateAnswer.isEmpty && immediateAnswer != "null" && immediateAnswer.contains("v=0") {
                    await self.applyRemoteAnswer(immediateAnswer)
                }

                self.startSignalWatcher(for: realSession.callId, isOutgoing: true)
                self.scheduleIceRestartWatchdog(callId: realSession.callId, isVideo: video)
                self.startSessionRenewalLoop(callId: realSession.callId)
            } catch let apiErr as ApiError {
                guard self.activeSession?.callId == provisionalId else { return }
                if apiErr.code == 409 || apiErr.message.lowercased().contains("busy") {
                    self.showTerminalStatusAndClear("Line Busy", callId: provisionalId)
                } else {
                    self.showTerminalStatusAndClear("No Answer", callId: provisionalId)
                }
            } catch {
                guard self.activeSession?.callId == provisionalId else { return }
                self.showTerminalStatusAndClear("No Answer", callId: provisionalId)
            }
        }
    }

    private func markCalleeRinging() {
        guard !isRemoteConnected, connectionState != "connected" else { return }
        isCalleeRinging = true
        if connectionState == "calling" || connectionState == "idle" {
            connectionState = "ringing"
        }
    }

    private func showTerminalStatusAndClear(_ banner: String, callId: String) {
        stopRingtone()
        if !callId.isEmpty && !callId.hasPrefix("dialing_") {
            markCallHandled(callId)
        }
        NotificationCenter.default.post(name: .lipslayCallHistoryDidChange, object: nil)
        CallKitProvider.shared.reportRemoteEnded()
        tearDownWebRTCAndTimers()
        terminalStatusBanner = banner
        connectionState = "ended"

        terminalClearTask?.cancel()
        terminalClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_250_000_000)
            guard !Task.isCancelled, let self else { return }
            if self.terminalStatusBanner == banner {
                self.clear()
            }
        }
    }

    // MARK: - Foreground Incoming Call Watcher (`GET /messenger/conversations/any/incoming-call`)
    // Throttled to 12s when Soketi WS is connected, with exponential backoff on HTTP 401.

    func startIncomingCallWatcher() {
        guard incomingWatcherTask == nil else { return }
        incomingWatcherTask = Task { [weak self] in
            while !Task.isCancelled {
                if let self {
                    await self.pollIncomingCallOnce()
                }
                let wsConnected = RealtimeChatClient.shared.isConnected
                let sleepNs: UInt64 = wsConnected ? 12_000_000_000 : 3_000_000_000
                try? await Task.sleep(nanoseconds: sleepNs)
            }
        }
    }

    func stopIncomingCallWatcher() {
        incomingWatcherTask?.cancel()
        incomingWatcherTask = nil
    }

    private func pollIncomingCallOnce() async {
        guard SessionStore.shared.isLoggedIn, ApiClient.isAppInForeground else { return }
        guard activeSession == nil && incomingSession == nil else { return }
        if let until = incomingPollBackoffUntil, Date() < until {
            return
        }

        pruneRecentCallIds()
        do {
            let root = try await api.get("/messenger/conversations/any/incoming-call")
            incomingPollConsecutive401s = 0
            incomingPollBackoffUntil = nil
            let dataObj = root.json("data").object != nil ? root.json("data") : root
            let callObj = dataObj.json("call").object != nil ? dataObj.json("call") : dataObj
            handleIncomingCallObject(callObj)
        } catch let err as ApiError where err.code == 401 {
            incomingPollConsecutive401s += 1
            let exp = min(5, max(0, incomingPollConsecutive401s - 1))
            let backoffSeconds = min(300.0, 15.0 * pow(2.0, Double(exp)))
            incomingPollBackoffUntil = Date().addingTimeInterval(backoffSeconds)
        } catch {
            // Non-fatal network jitter
        }
    }

    private func handleIncomingCallObject(_ callObj: LipslayJSON) {
        let callId = callObj.string("call_id").isEmpty ? callObj.string("id") : callObj.string("call_id")
        guard !callId.isEmpty else { return }

        let status = callObj.string("status").lowercased()
        let terminalStatuses: Set<String> = ["ended", "declined", "rejected", "missed", "completed", "cancelled", "canceled"]
        if terminalStatuses.contains(status) { return }

        let callerId = callObj.int("caller_id")
        if callerId > 0 && callerId == SessionStore.shared.userId { return }

        pruneRecentCallIds()
        if recentlyHandledCallIds[callId] != nil
            || incomingSession?.callId == callId
            || activeSession?.callId == callId {
            return
        }

        var parsed = CallSession.from(callObj, currentUserId: SessionStore.shared.userId)
        parsed.isCaller = false
        if let offer = parsed.offerSdp, !offer.isEmpty {
            pendingOfferSdp = Self.normalizeSdpCrlf(offer)
        }

        Task { [api] in
            _ = try? await api.post("/messenger/calls/\(callId)/signal", ["type": "ringing"])
        }

        presentIncoming(parsed, reportedViaCallKit: false)
    }

    private func pruneRecentCallIds() {
        let cutoff = Date().addingTimeInterval(-120)
        recentlyHandledCallIds = recentlyHandledCallIds.filter { $0.value > cutoff }
    }

    private func markCallHandled(_ callId: String) {
        guard !callId.isEmpty, !callId.hasPrefix("dialing_") else { return }
        recentlyHandledCallIds[callId] = Date()
    }

    // MARK: - Audio Session & Route Management

    func configureAudioSession(isVideo: Bool, activateImmediately: Bool = true) {
        let session = AVAudioSession.sharedInstance()
        let mode: AVAudioSession.Mode = isVideo ? .videoChat : .voiceChat
        var options: AVAudioSession.CategoryOptions = [.allowBluetoothHFP]
        if isVideo {
            options.insert(.defaultToSpeaker)
        }

        #if canImport(WebRTC)
        let rtcAudio = RTCAudioSession.sharedInstance()
        rtcAudio.lockForConfiguration()
        rtcAudio.useManualAudio = true
        rtcAudio.unlockForConfiguration()
        #endif

        do {
            try session.setCategory(.playAndRecord, mode: mode, options: options)
            try session.setPreferredSampleRate(48_000)
            try session.setPreferredIOBufferDuration(0.01)
            if activateImmediately {
                try session.setActive(true, options: .notifyOthersOnDeactivation)
                #if canImport(WebRTC)
                RTCAudioSession.sharedInstance().isAudioEnabled = true
                #endif
            }
            if isVideo {
                try? session.overrideOutputAudioPort(.speaker)
                isSpeaker = true
                selectedAudioRoute = "Speaker"
            } else {
                refreshSelectedRouteFromSystem()
            }
        } catch {
            // Non-fatal in Simulator if audio hardware is unavailable
        }
    }

    func deactivateAudioSession() {
        #if canImport(WebRTC)
        RTCAudioSession.sharedInstance().isAudioEnabled = false
        #endif
        let session = AVAudioSession.sharedInstance()
        try? session.overrideOutputAudioPort(.none)
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    func selectAudioRoute(_ route: String) {
        selectedAudioRoute = route
        let session = AVAudioSession.sharedInstance()
        let videoMode = isEffectiveVideoCall
        try? session.setCategory(
            .playAndRecord,
            mode: videoMode ? .videoChat : .voiceChat,
            options: videoMode ? [.allowBluetoothHFP, .defaultToSpeaker] : [.allowBluetoothHFP]
        )

        if route == "Speaker" || route.localizedCaseInsensitiveContains("speaker") {
            isSpeaker = true
            try? session.overrideOutputAudioPort(.speaker)
            updateScreenWakeAndProximityPolicy()
            return
        }

        isSpeaker = false
        try? session.overrideOutputAudioPort(.none)

        let inputs = session.availableInputs ?? []
        if route == "Bluetooth" || route.localizedCaseInsensitiveContains("bluetooth") {
            if let btInput = inputs.first(where: {
                $0.portType == .bluetoothHFP || $0.portType == .bluetoothLE || $0.portType == .bluetoothA2DP
            }) {
                try? session.setPreferredInput(btInput)
            }
        } else if route == "Wired Headphones" || route.localizedCaseInsensitiveContains("wired") {
            if let wiredInput = inputs.first(where: {
                $0.portType == .headsetMic || $0.portType == .usbAudio
            }) {
                try? session.setPreferredInput(wiredInput)
            }
        } else if let builtIn = inputs.first(where: { $0.portType == .builtInMic }) {
            try? session.setPreferredInput(builtIn)
        }
        updateScreenWakeAndProximityPolicy()
    }

    private func refreshSelectedRouteFromSystem() {
        let currentRoute = AVAudioSession.sharedInstance().currentRoute
        guard let output = currentRoute.outputs.first else {
            updateScreenWakeAndProximityPolicy()
            return
        }
        switch output.portType {
        case .builtInSpeaker:
            isSpeaker = true
            selectedAudioRoute = "Speaker"
        case .bluetoothHFP, .bluetoothA2DP, .bluetoothLE:
            isSpeaker = false
            selectedAudioRoute = output.portName.isEmpty ? "Bluetooth" : output.portName
        case .headphones, .usbAudio:
            isSpeaker = false
            selectedAudioRoute = "Wired Headphones"
        default:
            isSpeaker = false
            selectedAudioRoute = "Phone / Earpiece"
        }
        updateScreenWakeAndProximityPolicy()
    }

    // MARK: - CallKit Callbacks

    func handleCallKitAudioActivated(_ audioSession: AVAudioSession) {
        #if canImport(WebRTC)
        RTCAudioSession.sharedInstance().audioSessionDidActivate(audioSession)
        RTCAudioSession.sharedInstance().isAudioEnabled = true
        #endif
        let hasExternalRoute = audioSession.currentRoute.outputs.contains { output in
            [.bluetoothHFP, .bluetoothA2DP, .bluetoothLE, .headphones, .usbAudio].contains(output.portType)
        }
        if !hasExternalRoute && (activeSession?.video == true || incomingSession?.video == true || isSpeaker) {
            try? audioSession.overrideOutputAudioPort(.speaker)
            isSpeaker = true
            selectedAudioRoute = "Speaker"
        }
        refreshSelectedRouteFromSystem()
        if activeSession?.isCaller == true && !isRemoteConnected && terminalStatusBanner == nil && ringtonePlayer == nil {
            playRingtone(mode: .outgoingRingback)
        }
    }

    func handleCallKitAudioDeactivated(_ audioSession: AVAudioSession) {
        #if canImport(WebRTC)
        RTCAudioSession.sharedInstance().isAudioEnabled = false
        RTCAudioSession.sharedInstance().audioSessionDidDeactivate(audioSession)
        #endif
    }

    func handleCallKitAnswer() {
        performAccept(fromCallKit: true)
    }

    func handleCallKitEnd() {
        if incomingSession != nil && activeSession == nil {
            performDecline(notifyCallKit: false)
        } else {
            performEnd(notifyCallKit: false)
        }
    }

    func handleCallKitMute(_ muted: Bool) {
        isSuppressingCallKitSync = true
        isMuted = muted
        isSuppressingCallKitSync = false
    }

    func handleCallKitHold(_ hold: Bool) {
        guard isOnHold != hold else { return }
        isOnHold = hold
        if let session = activeSession, !session.callId.hasPrefix("dialing_") {
            Task {
                await postSignal(callId: session.callId, payload: ["type": "hold_state", "held": hold, "on_hold": hold])
            }
        }
    }

    func handleCallKitReset() {
        tearDownWebRTCAndTimers()
        deactivateAudioSession()
        resetPublishedState()
    }

    // MARK: - Call Lifecycle & State Transitions

    func presentIncoming(_ session: CallSession, reportedViaCallKit: Bool = false) {
        guard activeSession == nil else { return }
        if incomingSession?.callId == session.callId { return }
        NotificationCenter.default.post(name: .lipslayStopVoiceNotePlayback, object: nil)
        terminalClearTask?.cancel()
        terminalClearTask = nil
        terminalStatusBanner = nil
        if let offer = session.offerSdp, !offer.isEmpty {
            pendingOfferSdp = Self.normalizeSdpCrlf(offer)
        }
        isMinimized = false
        isRemoteConnected = false
        isCalleeRinging = true
        elapsedSeconds = 0
        connectionState = "ringing"
        incomingSession = session

        if !session.chatUuid.isEmpty {
            RealtimeChatClient.shared.subscribeConversation(uuid: session.chatUuid)
        }
        if !reportedViaCallKit && CallKitProvider.shared.currentUUID == nil {
            playRingtone(mode: .incomingRingtone)
        }
        startSignalWatcher(for: session.callId, isOutgoing: false)
        // v1.4.94 parity: auto-expire stale unanswered incoming calls after 45s
        incomingExpiryTask?.cancel()
        let expiringCallId = session.callId
        incomingExpiryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            guard !Task.isCancelled, let self else { return }
            if self.incomingSession?.callId == expiringCallId && self.activeSession == nil {
                self.stopRingtone()
                CallKitProvider.shared.endCurrentCall()
                self.clear()
                NotificationCenter.default.post(name: .lipslayCallHistoryDidChange, object: nil)
            }
        }
    }

    private func handleSessionTransition(oldActive: CallSession?, newActive: CallSession?) {
        guard let session = newActive else {
            if incomingSession == nil && terminalStatusBanner == nil {
                tearDownWebRTCAndTimers()
            }
            return
        }
        guard bootstrappedCallId != session.callId, !session.callId.isEmpty else { return }
        bootstrappedCallId = session.callId
        terminalStatusBanner = nil
        elapsedSeconds = 0
        cameraOn = session.video

        if !session.chatUuid.isEmpty {
            RealtimeChatClient.shared.subscribeConversation(uuid: session.chatUuid)
        }
        startDurationTimer()
        startSessionRenewalLoop(callId: session.callId)

        if session.isCaller {
            isRemoteConnected = false
            isCalleeRinging = session.calleeRinging
            connectionState = session.calleeRinging ? "ringing" : "calling"
            let restrictedRegion = CallKitProvider.shared.isCallKitRestrictedRegion
            configureAudioSession(isVideo: session.video, activateImmediately: restrictedRegion)
            if restrictedRegion {
                playRingtone(mode: .outgoingRingback)
            }
            CallKitProvider.shared.startOutgoingCall(
                callId: session.callId,
                calleeName: session.callerName,
                video: session.video
            )
            startSignalWatcher(for: session.callId, isOutgoing: true)
        } else {
            stopRingtone()
            connectionState = "connecting"
            configureAudioSession(isVideo: session.video, activateImmediately: CallKitProvider.shared.currentUUID == nil)
            startSignalWatcher(for: session.callId, isOutgoing: false)
        }

        Task { [weak self] in
            guard let self else { return }
            let rtcServers = await self.fetchRtcConfigIceServers()
            let effectiveServers = rtcServers.isEmpty ? session.iceServers : rtcServers
            guard self.activeSession?.callId == session.callId else { return }

            await self.setupPeerConnection(for: session, iceServers: effectiveServers)

            if session.isCaller {
                await self.createAndSendOffer(callId: session.callId, isVideo: session.video, iceRestart: false)
                self.scheduleIceRestartWatchdog(callId: session.callId, isVideo: session.video)
            } else {
                if let buffered = self.pendingOfferSdp, !buffered.isEmpty {
                    await self.applyRemoteOfferAndSendAnswer(buffered, callId: session.callId)
                } else {
                    await self.pollSignalsOnce(callId: session.callId)
                }
                self.scheduleIceRestartWatchdog(callId: session.callId, isVideo: session.video)
            }
        }
    }

    private func startDurationTimer() {
        durationTimerTask?.cancel()
        durationTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { break }
                guard let self, self.activeSession != nil else { break }
                if self.isRemoteConnected {
                    self.elapsedSeconds += 1
                }
            }
        }
    }

    /// Renews active call sessions every 25 minutes (`1500s`) without mutating an already-connected `RTCPeerConnection`.
    private func startSessionRenewalLoop(callId: String) {
        sessionRenewalTask?.cancel()
        guard !callId.isEmpty, !callId.hasPrefix("dialing_") else { return }
        sessionRenewalTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000_000)
                if Task.isCancelled { break }
                guard let self, self.activeSession?.callId == callId else { break }
                if let res = try? await self.api.post("/v1/calls/\(callId)/renew-session", [:]) {
                    let root = res.json("data").object != nil ? res.json("data") : res
                    let refreshed = CallSession.parseIceServers(root.jsonArray("ice_servers"))
                    if !refreshed.isEmpty {
                        // Cache refreshed credentials for future ICE restarts only — NEVER mutate an active connected PC!
                        self.cachedIceServers = refreshed
                        self.cachedIceServersAt = Date()
                    }
                }
            }
        }
    }

    // MARK: - User Actions

    func accept() {
        performAccept(fromCallKit: false)
    }

    private func performAccept(fromCallKit: Bool = false) {
        stopRingtone()
        guard let session = incomingSession else { return }
        if !fromCallKit && CallKitProvider.shared.currentUUID != nil {
            CallKitProvider.shared.answerCurrentCall()
        }
        markCallHandled(session.callId)
        var accepted = session
        if let buffered = pendingOfferSdp, accepted.offerSdp == nil {
            accepted.offerSdp = buffered
        }
        incomingSession = nil
        isMinimized = false
        isRemoteConnected = false
        activeSession = accepted

        Task {
            _ = try? await api.post("/messenger/calls/\(accepted.callId)/accept", [:])
        }
    }

    func toggleHold() {
        guard let session = activeSession, !session.callId.hasPrefix("dialing_") else { return }
        isOnHold.toggle()
        let holdState = isOnHold
        applyLocalMediaTrackStates()
        CallKitProvider.shared.syncHold(holdState)
        Task {
            await postSignal(callId: session.callId, payload: [
                "type": "hold_state",
                "held": holdState,
                "on_hold": holdState
            ])
        }
    }

    func toggleScreenShare() {
        isScreenSharing.toggle()
    }

    func sendQuickVoiceMessageFallback(note: String = "🎤 Missed Call Voice Note (0:08) — Please call me back when free.") {
        guard let session = activeSession ?? incomingSession else { return }
        voiceFallbackSent = true
        let uuid = session.chatUuid
        Task {
            if !uuid.isEmpty {
                _ = try? await api.post("/messenger/conversations/\(uuid)/messages", [
                    "message": note,
                    "body": note,
                    "type": "audio"
                ])
            }
        }
    }

    func decline() {
        performDecline(notifyCallKit: true)
    }

    private func performDecline(notifyCallKit: Bool) {
        // v1.4.94 parity: clear incoming UI & ringtone immediately before network signaling
        incomingExpiryTask?.cancel()
        incomingExpiryTask = nil
        let session = incomingSession ?? activeSession
        stopRingtone()
        if notifyCallKit {
            CallKitProvider.shared.endCurrentCall()
        }
        clear()
        updateScreenWakeAndProximityPolicy()
        if let session, !session.callId.isEmpty, !session.callId.hasPrefix("dialing_") {
            let cid = session.callId
            markCallHandled(cid)
            Task {
                await postSignal(callId: cid, payload: ["type": "declined"])
                if (try? await api.post("/messenger/calls/\(cid)/reject", [:])) == nil {
                    _ = try? await api.post("/messenger/calls/\(cid)/end", ["reason": "declined"])
                }
                await MainActor.run {
                    NotificationCenter.default.post(name: .lipslayCallHistoryDidChange, object: nil)
                }
            }
        }
    }

    func end() {
        performEnd(notifyCallKit: true)
    }

    private func performEnd(notifyCallKit: Bool) {
        stopRingtone()
        outgoingDialTask?.cancel()
        outgoingDialTask = nil
        isDialingOutgoing = false
        if notifyCallKit {
            CallKitProvider.shared.endCurrentCall()
        }
        let session = activeSession ?? incomingSession
        let connectedSeconds = isRemoteConnected ? max(1, elapsedSeconds) : 0
        let endReason = isRemoteConnected ? "completed" : ((session?.isCaller == true) ? "cancelled" : "declined")
        if let session, !session.callId.isEmpty, !session.callId.hasPrefix("dialing_") {
            let cid = session.callId
            markCallHandled(cid)
            Task {
                await postSignal(callId: cid, payload: ["type": "hangup"])
                _ = try? await api.post("/messenger/calls/\(cid)/end", [
                    "client_connected_seconds": connectedSeconds,
                    "connected_seconds": connectedSeconds,
                    "duration_seconds": connectedSeconds,
                    "reason": endReason
                ])
                await MainActor.run {
                    NotificationCenter.default.post(name: .lipslayCallHistoryDidChange, object: nil)
                }
            }
        } else {
            NotificationCenter.default.post(name: .lipslayCallHistoryDidChange, object: nil)
        }
        clear()
    }

    func clear() {
        stopRingtone()
        outgoingDialTask?.cancel()
        outgoingDialTask = nil
        terminalClearTask?.cancel()
        terminalClearTask = nil
        reactionClearTask?.cancel()
        reactionClearTask = nil
        isDialingOutgoing = false
        if let cid = activeSession?.callId ?? incomingSession?.callId {
            markCallHandled(cid)
        }
        setRearTorch(enabled: false)
        isFrontSoftLightOn = false
        restoreSavedScreenBrightnessIfNeeded()
        CallKitProvider.shared.endCurrentCall()
        tearDownWebRTCAndTimers()
        deactivateAudioSession()
        resetPublishedState()
        updateScreenWakeAndProximityPolicy()
    }

    private func resetPublishedState() {
        bootstrappedCallId = ""
        activeSession = nil
        incomingSession = nil
        isRemoteConnected = false
        isCalleeRinging = false
        terminalStatusBanner = nil
        elapsedSeconds = 0
        isMinimized = false
        isSuppressingCallKitSync = true
        isMuted = false
        isSuppressingCallKitSync = false
        isSpeaker = false
        cameraOn = false
        isFrontCamera = true
        isFrontSoftLightOn = false
        isRearTorchOn = false
        lastIncomingReaction = nil
        isOnHold = false
        remoteOnHold = false
        remoteMuted = false
        remoteVideoOff = false
        isLowDataMode = false
        isScreenSharing = false
        selectedAudioRoute = "Phone / Earpiece"
        voiceFallbackSent = false
        connectionState = "idle"
    }

    // MARK: - RTC Config (`GET /v1/rtc/calls/ice-servers` / `/messenger/rtc-config`) & Signaling (`?since=\(lastSeq)`)

    func fetchRtcConfigIceServers() async -> [IceServer] {
        var responseJson = try? await api.get("/v1/rtc/calls/ice-servers")
        if responseJson == nil {
            responseJson = try? await api.get("/messenger/calls/live-policy")
        }
        if responseJson == nil {
            responseJson = try? await api.get("/messenger/rtc-config")
        }
        guard let res = responseJson else {
            return CallSession.defaultIceServers()
        }
        let root = res.json("data").object != nil ? res.json("data") : res
        let rawList = !root.jsonArray("ice_servers").isEmpty
            ? root.jsonArray("ice_servers")
            : (!root.jsonArray("iceServers").isEmpty
                ? root.jsonArray("iceServers")
                : (!root.jsonArray("servers").isEmpty ? root.jsonArray("servers") : root.jsonArray("turn_servers")))
        var servers = CallSession.parseIceServers(rawList)

        let topUser = root.string("username")
        let topCred = root.string("credential", default: root.string("password"))
        if servers.isEmpty && !topUser.isEmpty && !topCred.isEmpty {
            let uris = (!root.stringArray("uris").isEmpty ? root.stringArray("uris") : root.stringArray("urls"))
                .filter { !IceServer.isBlockedCloudflareTurnUri($0) }
            if !uris.isEmpty {
                servers.append(IceServer(urlList: uris, username: topUser, credential: topCred))
            } else {
                servers.append(
                    IceServer(
                        urlList: [
                            "turns:turn.livekit.lipslay.ae:8443?transport=tcp",
                            "turns:turn.livekit.lipslay.ae:8443?transport=udp",
                            "turn:46.224.219.190:443?transport=udp",
                            "turn:46.224.219.190:3479?transport=udp",
                            "turn:46.224.219.190:3479?transport=tcp"
                        ],
                        username: topUser,
                        credential: topCred
                    )
                )
            }
        }

        let resolved = servers.isEmpty ? CallSession.defaultIceServers() : servers
        cachedIceServers = resolved
        cachedIceServersAt = Date()
        return resolved
    }

    func postSignal(callId: String, payload: [String: Any]) async {
        guard !callId.isEmpty, !callId.hasPrefix("dialing_") else { return }
        _ = try? await api.post("/messenger/calls/\(callId)/signal", payload)
    }

    private func startSignalWatcher(for callId: String, isOutgoing: Bool) {
        callSignalTask?.cancel()
        guard !callId.isEmpty, !callId.hasPrefix("dialing_") else { return }

        callSignalTask = Task { [weak self] in
            let startedAt = Date()
            while !Task.isCancelled {
                guard let self else { break }
                let currentId = self.activeSession?.callId ?? self.incomingSession?.callId ?? ""
                guard currentId == callId else { break }

                if !self.isRemoteConnected && Date().timeIntervalSince(startedAt) >= 45 {
                    if isOutgoing {
                        _ = try? await self.api.post("/messenger/calls/\(callId)/end", ["reason": "timeout"])
                        self.showTerminalStatusAndClear("No Answer", callId: callId)
                    } else {
                        self.markCallHandled(callId)
                        CallKitProvider.shared.endCurrentCall()
                        self.clear()
                    }
                    break
                }

                await self.pollSignalsOnce(callId: callId)

                let intervalNs: UInt64 = (self.connectionState == "connected" && self.hasRemoteDescriptionSet)
                    ? 1_500_000_000
                    : 500_000_000
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }
    }

    private func pollSignalsOnce(callId: String) async {
        let isCalleeAwaitingOffer = (activeSession?.isCaller == false || incomingSession != nil) && !hasRemoteDescriptionSet
        let effectiveSince = isCalleeAwaitingOffer ? 0 : lastSeq
        guard let sigRes = try? await api.get("/messenger/calls/\(callId)/signals?since=\(effectiveSince)") else {
            return
        }

        let payload = sigRes.json("data").object != nil ? sigRes.json("data") : sigRes
        let callStatus = payload.string("call_status", default: payload.string("status")).lowercased()

        if callStatus == "busy" {
            showTerminalStatusAndClear("Line Busy", callId: callId)
            return
        }
        if ["declined", "rejected"].contains(callStatus) && !isRemoteConnected {
            showTerminalStatusAndClear("Call Declined", callId: callId)
            return
        }
        if ["missed", "timeout", "no_answer"].contains(callStatus) && !isRemoteConnected && activeSession?.isCaller == true {
            showTerminalStatusAndClear("No Answer", callId: callId)
            return
        }
        if ["ended", "declined", "rejected", "cancelled", "canceled", "missed", "completed"].contains(callStatus) {
            markCallHandled(callId)
            NotificationCenter.default.post(name: .lipslayCallHistoryDidChange, object: nil)
            CallKitProvider.shared.reportRemoteEnded()
            clear()
            return
        }

        if payload.bool("callee_ringing") || callStatus == "ringing" {
            if activeSession?.isCaller == true {
                markCalleeRinging()
            }
        }

        if ["active", "connected", "accepted", "in_progress"].contains(callStatus) || payload.bool("accepted") {
            if activeSession?.isCaller == true && !isRemoteConnected {
                stopRingtone()
                if connectionState != "connected" {
                    connectionState = "connecting"
                }
            }
        }

        let serverLastSeq = payload.int("last_seq", default: payload.int("next_since"))
        if serverLastSeq > lastSeq && hasRemoteDescriptionSet {
            lastSeq = serverLastSeq
        }

        // Fast-path top-level `offer_sdp` / `answer_sdp`
        let topOffer = payload.string("offer_sdp")
        if !topOffer.isEmpty && topOffer != "null" && topOffer.contains("v=0") && activeSession?.isCaller != true && !hasRemoteDescriptionSet {
            let cleanOffer = Self.normalizeSdpCrlf(topOffer)
            pendingOfferSdp = cleanOffer
            if activeSession != nil {
                await applyRemoteOfferAndSendAnswer(cleanOffer, callId: callId)
            }
        }
        let topAnswer = payload.string("answer_sdp")
        if !topAnswer.isEmpty && topAnswer != "null" && topAnswer.contains("v=0") && activeSession?.isCaller == true {
            await applyRemoteAnswer(topAnswer)
        }

        let signals = !payload.jsonArray("signals").isEmpty ? payload.jsonArray("signals") : payload.jsonArray("items")
        for sig in signals {
            await processSignalObject(sig, callId: callId)
        }
    }

    private func processSignalObject(_ sig: LipslayJSON, callId: String) async {
        let fromUserId = sig.int("from_user_id", default: sig.int("sender_id", default: sig.int("user_id")))
        if fromUserId > 0 && fromUserId == SessionStore.shared.userId {
            let ownSeq = sig.int("seq", default: sig.int("id"))
            if ownSeq > lastSeq { lastSeq = ownSeq }
            return
        }

        let inner = sig.json("payload").object != nil ? sig.json("payload") : sig
        let sigType = inner.string("type", default: sig.string("type", default: sig.string("event"))).lowercased()
        let seq = sig.int("seq", default: sig.int("id"))

        if sigType == "offer" || sigType == "renegotiate" {
            let rawSdp = inner.string("sdp", default: sig.string("sdp"))
            if !rawSdp.isEmpty && rawSdp.contains("v=0") {
                pendingOfferSdp = Self.normalizeSdpCrlf(rawSdp)
            }
            if activeSession == nil {
                return
            }
        }

        let dedupKey = seq > 0
            ? "seq_\(seq)"
            : "\(sigType)_\(sig.string("created_at"))_\(inner.string("sdp").prefix(48))_\(inner.json("candidate").string("candidate").prefix(48))"
        if processedSignalKeys.contains(dedupKey) { return }
        processedSignalKeys.insert(dedupKey)
        if seq > lastSeq {
            lastSeq = seq
        }

        switch sigType {
        case "offer", "renegotiate":
            let rawSdp = inner.string("sdp", default: sig.string("sdp"))
            guard !rawSdp.isEmpty else { return }
            await applyRemoteOfferAndSendAnswer(rawSdp, callId: callId)

        case "answer":
            let rawSdp = inner.string("sdp", default: sig.string("sdp"))
            guard !rawSdp.isEmpty else { return }
            stopRingtone()
            if !isRemoteConnected && connectionState != "connected" {
                connectionState = "connecting"
            }
            await applyRemoteAnswer(rawSdp)
            #if !canImport(WebRTC)
            isRemoteConnected = true
            connectionState = "connected"
            CallKitProvider.shared.reportOutgoingCallConnected()
            #endif

        case "ice", "candidate", "ice-candidate", "ice_candidate":
            let candObj = inner.json("candidate").object != nil ? inner.json("candidate") : inner
            let batch = !candObj.jsonArray("batch").isEmpty ? candObj.jsonArray("batch") : inner.jsonArray("candidates")
            if !batch.isEmpty {
                for item in batch {
                    await enqueueOrAddRemoteIce(item)
                }
            } else {
                await enqueueOrAddRemoteIce(candObj)
            }

        case "ice_restart_request":
            if activeSession?.isCaller == true {
                await triggerIceRestartIfCaller()
            }

        case "accept", "accepted", "answered", "connected":
            if activeSession?.isCaller == true {
                stopRingtone()
                if !isRemoteConnected && connectionState != "connected" {
                    connectionState = "connecting"
                }
            }

        case "ringing":
            if activeSession?.isCaller == true {
                markCalleeRinging()
            }

        case "hold_state", "hold", "unhold":
            let held = sigType == "hold" ? true : (sigType == "unhold" ? false : inner.bool("on_hold", default: inner.bool("hold")))
            remoteOnHold = held

        case "mute_state":
            remoteMuted = inner.bool("muted")

        case "video_state":
            remoteVideoOff = !inner.bool("video_enabled", default: true)

        case "reaction", "emoji_reaction":
            let emoji = inner.string("emoji", default: inner.string("reaction"))
            if !emoji.isEmpty {
                showReactionBanner(emoji)
            }

        case "video_upgrade_request":
            remoteVideoOff = false
            await postSignal(callId: callId, payload: [
                "type": "video_upgrade_response",
                "accepted": true,
                "video_enabled": true
            ])
            let upgradeSdp = inner.string("sdp", default: sig.string("sdp"))
            if !upgradeSdp.isEmpty && upgradeSdp.contains("v=0") {
                await applyRemoteOfferAndSendAnswer(upgradeSdp, callId: callId)
            }

        case "video_upgrade_response":
            let accepted = inner.bool("accepted", default: inner.bool("video_enabled", default: true))
            if accepted {
                remoteVideoOff = false
                #if canImport(WebRTC)
                if cameraOn {
                    if localVideoTrack == nil {
                        ensureLocalVideoAttached()
                    }
                    if let pc = peerConnection, pc.signalingState == .stable {
                        await createAndSendOffer(callId: callId, isVideo: true, iceRestart: false)
                    }
                }
                #endif
            }

        case "busy":
            showTerminalStatusAndClear("Line Busy", callId: callId)

        case "decline", "declined", "reject", "rejected":
            if !isRemoteConnected {
                showTerminalStatusAndClear("Call Declined", callId: callId)
            } else {
                markCallHandled(callId)
                CallKitProvider.shared.reportRemoteEnded()
                clear()
            }

        case "no_answer", "missed", "timeout":
            if !isRemoteConnected && activeSession?.isCaller == true {
                showTerminalStatusAndClear("No Answer", callId: callId)
            } else {
                markCallHandled(callId)
                CallKitProvider.shared.reportRemoteEnded()
                clear()
            }

        case "hangup", "end", "ended", "cancel", "cancelled", "canceled":
            markCallHandled(callId)
            NotificationCenter.default.post(name: .lipslayCallHistoryDidChange, object: nil)
            CallKitProvider.shared.reportRemoteEnded()
            clear()

        default:
            break
        }
    }

    private func enqueueOrAddRemoteIce(_ candObj: LipslayJSON) async {
        let sdp = candObj.string("candidate", default: candObj.string("sdp", default: candObj.string("sdp_candidate")))
        guard !sdp.isEmpty else { return }
        let sdpMid = candObj.string("sdpMid", default: candObj.string("sdp_mid", default: "0"))
        let mLineIndex = candObj.int("sdpMLineIndex", default: candObj.int("sdp_m_line_index", default: 0))
        let dict: [String: Any] = [
            "candidate": sdp,
            "sdpMid": sdpMid.isEmpty ? "0" : sdpMid,
            "sdpMLineIndex": mLineIndex
        ]
        await handleRemoteIceCandidate(dict)
    }

    // MARK: - WebRTC PeerConnection & 4.0s ICE Restart Watchdog (with Callee `ice_restart_request`)

    private func tearDownWebRTCAndTimers() {
        callSignalTask?.cancel()
        callSignalTask = nil
        durationTimerTask?.cancel()
        durationTimerTask = nil
        iceWatchdogTask?.cancel()
        iceWatchdogTask = nil
        iceDisconnectRecoveryTask?.cancel()
        iceDisconnectRecoveryTask = nil
        sessionRenewalTask?.cancel()
        sessionRenewalTask = nil
        iceFlushTask?.cancel()
        iceFlushTask = nil

        lastSeq = 0
        processedSignalKeys.removeAll()
        pendingRemoteCandidates.removeAll()
        outgoingIceQueue.removeAll()
        hasRemoteDescriptionSet = false
        hasLocalDescriptionPosted = false
        pendingOfferSdp = nil
        lastHandledOfferSdp = nil
        lastHandledAnswerSdp = nil
        isHandlingOffer = false
        isHandlingAnswer = false

        #if canImport(WebRTC)
        if isCameraCapturing {
            videoCapturer?.stopCapture()
            isCameraCapturing = false
        }
        videoCapturer = nil
        videoSource = nil
        localAudioTrack = nil
        localVideoTrack = nil
        remoteVideoTrack = nil
        peerConnection?.delegate = nil
        peerConnection?.close()
        peerConnection = nil
        peerDelegateProxy = nil
        #endif
    }

    private func applyLocalMediaTrackStates() {
        #if canImport(WebRTC)
        localAudioTrack?.isEnabled = !isMuted && !isOnHold
        localVideoTrack?.isEnabled = cameraOn && !isOnHold
        if cameraOn && !isOnHold && localVideoTrack == nil, let pc = peerConnection {
            ensureLocalVideoAttached()
            if let cid = activeSession?.callId,
               !cid.isEmpty,
               !cid.hasPrefix("dialing_"),
               pc.signalingState == .stable,
               (hasLocalDescriptionPosted || hasRemoteDescriptionSet) {
                Task { [weak self] in
                    await self?.createAndSendOffer(callId: cid, isVideo: true, iceRestart: false)
                }
            }
        }
        #endif
    }

    private func switchCameraPosition(toFront: Bool) {
        #if canImport(WebRTC)
        guard let capturer = videoCapturer else { return }
        startCameraCapture(capturer: capturer, useFront: toFront)
        #endif
    }

    private func applyBitrateProfile(lowData: Bool) {
        #if canImport(WebRTC)
        guard let pc = peerConnection else { return }
        for sender in pc.senders {
            let params = sender.parameters
            guard !params.encodings.isEmpty else { continue }
            for encoding in params.encodings {
                encoding.minBitrateBps = NSNumber(value: 150_000)
                encoding.maxBitrateBps = NSNumber(value: lowData ? 250_000 : 950_000)
            }
            sender.parameters = params
        }
        #endif
    }

    private func scheduleIceRestartWatchdog(callId: String, isVideo: Bool) {
        iceWatchdogTask?.cancel()
        guard !callId.isEmpty, !callId.hasPrefix("dialing_") else { return }
        iceWatchdogTask = Task { [weak self] in
            // Lowered ICE restart watchdog from 8.5s to 4.0s
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, let self else { return }
            guard let active = self.activeSession, active.callId == callId else { return }
            guard self.connectionState != "connected" && !self.isRemoteConnected else { return }
            if active.isCaller {
                if self.hasRemoteDescriptionSet {
                    await self.triggerIceRestartIfCaller()
                }
            } else {
                await self.postSignal(callId: callId, payload: ["type": "ice_restart_request"])
            }
        }
    }

    private func triggerIceRestartIfCaller() async {
        guard let session = activeSession, session.isCaller, !session.callId.hasPrefix("dialing_") else { return }
        #if canImport(WebRTC)
        guard let pc = peerConnection else { return }
        let iceState = pc.iceConnectionState
        guard iceState != .connected && iceState != .completed else { return }
        if pc.signalingState == .stable {
            await createAndSendOffer(callId: session.callId, isVideo: session.video || cameraOn, iceRestart: true)
        }
        #endif
    }

    private func setupPeerConnection(for session: CallSession, iceServers: [IceServer]) async {
        #if canImport(WebRTC)
        peerConnection?.delegate = nil
        peerConnection?.close()
        peerConnection = nil

        let rtcConfig = RTCConfiguration()
        rtcConfig.sdpSemantics = .unifiedPlan
        rtcConfig.continualGatheringPolicy = .gatherContinually
        rtcConfig.tcpCandidatePolicy = .enabled
        rtcConfig.bundlePolicy = .maxBundle
        rtcConfig.rtcpMuxPolicy = .require
        rtcConfig.iceCandidatePoolSize = 4
        rtcConfig.iceServers = iceServers
            .filter { !$0.urlList.isEmpty }
            .map { RTCIceServer(urlStrings: $0.urlList, username: $0.username, credential: $0.credential) }

        let constraints = RTCMediaConstraints(
            mandatoryConstraints: nil,
            optionalConstraints: ["DtlsSrtpKeyAgreement": "true"]
        )
        let proxy = WebRTCPeerDelegateProxy(owner: self, callId: session.callId)
        guard let pc = Self.rtcFactoryInitialized.peerConnection(
            with: rtcConfig,
            constraints: constraints,
            delegate: proxy
        ) else {
            return
        }

        peerDelegateProxy = proxy
        peerConnection = pc
        hasRemoteDescriptionSet = false
        hasLocalDescriptionPosted = false

        let audioConstraints = RTCMediaConstraints(
            mandatoryConstraints: [
                "googEchoCancellation": "true",
                "googAutoGainControl": "true",
                "googHighpassFilter": "true",
                "googNoiseSuppression": "true"
            ],
            optionalConstraints: nil
        )
        let audioSource = Self.rtcFactoryInitialized.audioSource(with: audioConstraints)
        let audioTrack = Self.rtcFactoryInitialized.audioTrack(with: audioSource, trackId: "ARDAMSa0")
        audioTrack.isEnabled = !isMuted && !isOnHold
        localAudioTrack = audioTrack
        pc.add(audioTrack, streamIds: ["ARDAMS"])

        if session.video || cameraOn {
            ensureLocalVideoAttached()
        }
        #else
        _ = session
        _ = iceServers
        #endif
    }

    #if canImport(WebRTC)
    private func ensureLocalVideoAttached() {
        guard let pc = peerConnection, localVideoTrack == nil else { return }
        let vSource = Self.rtcFactoryInitialized.videoSource()
        let capturer = RTCCameraVideoCapturer(delegate: vSource)
        let vTrack = Self.rtcFactoryInitialized.videoTrack(with: vSource, trackId: "ARDAMSv0")
        vTrack.isEnabled = cameraOn && !isOnHold
        videoSource = vSource
        videoCapturer = capturer
        localVideoTrack = vTrack
        pc.add(vTrack, streamIds: ["ARDAMS"])
        startCameraCapture(capturer: capturer, useFront: isFrontCamera)
        applyBitrateProfile(lowData: isLowDataMode)
    }

    private func startCameraCapture(capturer: RTCCameraVideoCapturer, useFront: Bool) {
        let targetPos: AVCaptureDevice.Position = useFront ? .front : .back
        let devices = RTCCameraVideoCapturer.captureDevices()
        guard let device = devices.first(where: { $0.position == targetPos }) ?? devices.first else { return }
        let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
        let targetWidth: Int32 = isLowDataMode ? 640 : 1280
        let targetHeight: Int32 = isLowDataMode ? 360 : 720
        let chosenFormat = formats.first(where: { fmt in
            let dims = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
            return dims.width == targetWidth && dims.height == targetHeight
        }) ?? formats.first(where: { fmt in
            let dims = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
            return dims.width == 1280 && dims.height == 720
        }) ?? formats.last
        guard let format = chosenFormat else { return }
        let maxFps = format.videoSupportedFrameRateRanges.map { Int($0.maxFrameRate) }.max() ?? 30
        let desiredFps = isLowDataMode ? min(maxFps, 15) : min(maxFps, 30)
        capturer.startCapture(with: device, format: format, fps: max(15, desiredFps))
        isCameraCapturing = true
    }
    #endif

    /// Pre-generates and applies CRLF-normalized local Offer SDP on the single `RTCPeerConnection`.
    private func generateLocalOfferSdp(isVideo: Bool, iceRestart: Bool) async -> String {
        #if canImport(WebRTC)
        guard let pc = peerConnection else { return "" }
        hasLocalDescriptionPosted = false
        var mandatory: [String: String] = [
            "OfferToReceiveAudio": "true",
            "OfferToReceiveVideo": isVideo ? "true" : "false"
        ]
        if iceRestart {
            mandatory["IceRestart"] = "true"
        }
        let constraints = RTCMediaConstraints(mandatoryConstraints: mandatory, optionalConstraints: nil)
        guard let rawOffer = await withCheckedContinuation({ (cont: CheckedContinuation<RTCSessionDescription?, Never>) in
            pc.offer(for: constraints) { sdp, _ in
                cont.resume(returning: sdp)
            }
        }) else { return "" }

        let normalizedSdp = Self.normalizeSdpCrlf(rawOffer.sdp)
        guard !normalizedSdp.isEmpty else { return "" }
        lastHandledOfferSdp = normalizedSdp
        let normalizedDesc = RTCSessionDescription(type: .offer, sdp: normalizedSdp)
        let setOk = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            pc.setLocalDescription(normalizedDesc) { err in
                cont.resume(returning: err == nil)
            }
        }
        return setOk ? normalizedSdp : ""
        #else
        _ = isVideo
        _ = iceRestart
        return ""
        #endif
    }

    private func createAndSendOffer(callId: String, isVideo: Bool, iceRestart: Bool) async {
        let normalizedSdp = await generateLocalOfferSdp(isVideo: isVideo, iceRestart: iceRestart)
        guard !normalizedSdp.isEmpty else { return }
        await postSignal(callId: callId, payload: ["type": "offer", "sdp": normalizedSdp])
        hasLocalDescriptionPosted = true
        await flushOutgoingIceBatch(callId: callId)
    }

    private func applyRemoteOfferAndSendAnswer(_ offerSdp: String, callId: String) async {
        let normalizedOffer = Self.normalizeSdpCrlf(offerSdp)
        guard !normalizedOffer.isEmpty, normalizedOffer.contains("v=0") else { return }
        if normalizedOffer == lastHandledOfferSdp { return }

        #if canImport(WebRTC)
        guard let pc = peerConnection else {
            pendingOfferSdp = normalizedOffer
            return
        }
        guard !isHandlingOffer else { return }
        isHandlingOffer = true
        defer { isHandlingOffer = false }

        lastHandledOfferSdp = normalizedOffer
        hasLocalDescriptionPosted = false

        let remoteHasVideo = normalizedOffer.contains("m=video")
        if remoteHasVideo && cameraOn && localVideoTrack == nil {
            ensureLocalVideoAttached()
        }

        if pc.signalingState == .haveLocalOffer {
            let rollbackDesc = RTCSessionDescription(type: .rollback, sdp: "")
            _ = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                pc.setLocalDescription(rollbackDesc) { err in
                    cont.resume(returning: err == nil)
                }
            }
        }

        let remoteDesc = RTCSessionDescription(type: .offer, sdp: normalizedOffer)
        let remoteOk = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            pc.setRemoteDescription(remoteDesc) { err in
                cont.resume(returning: err == nil)
            }
        }
        guard remoteOk else { return }
        hasRemoteDescriptionSet = true
        await flushPendingRemoteIce()

        let wantVideo = (activeSession?.video ?? false) || cameraOn || remoteHasVideo
        let mandatory: [String: String] = [
            "OfferToReceiveAudio": "true",
            "OfferToReceiveVideo": wantVideo ? "true" : "false"
        ]
        let constraints = RTCMediaConstraints(mandatoryConstraints: mandatory, optionalConstraints: nil)
        guard let rawAnswer = await withCheckedContinuation({ (cont: CheckedContinuation<RTCSessionDescription?, Never>) in
            pc.answer(for: constraints) { sdp, _ in
                cont.resume(returning: sdp)
            }
        }) else { return }

        let normalizedAnswer = Self.normalizeSdpCrlf(rawAnswer.sdp)
        lastHandledAnswerSdp = normalizedAnswer
        let localDesc = RTCSessionDescription(type: .answer, sdp: normalizedAnswer)
        let localOk = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            pc.setLocalDescription(localDesc) { err in
                cont.resume(returning: err == nil)
            }
        }
        guard localOk else { return }

        await postSignal(callId: callId, payload: ["type": "answer", "sdp": normalizedAnswer])
        hasLocalDescriptionPosted = true
        await flushOutgoingIceBatch(callId: callId)
        #else
        _ = callId
        #endif
    }

    private func applyRemoteAnswer(_ answerSdp: String) async {
        let normalizedAnswer = Self.normalizeSdpCrlf(answerSdp)
        guard !normalizedAnswer.isEmpty, normalizedAnswer.contains("v=0") else { return }
        if normalizedAnswer == lastHandledAnswerSdp { return }

        #if canImport(WebRTC)
        guard let pc = peerConnection else { return }
        if pc.signalingState != .haveLocalOffer && hasRemoteDescriptionSet { return }
        guard !isHandlingAnswer else { return }
        isHandlingAnswer = true
        defer { isHandlingAnswer = false }

        lastHandledAnswerSdp = normalizedAnswer
        let remoteDesc = RTCSessionDescription(type: .answer, sdp: normalizedAnswer)
        let ok = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            pc.setRemoteDescription(remoteDesc) { err in
                cont.resume(returning: err == nil)
            }
        }
        guard ok else { return }
        hasRemoteDescriptionSet = true
        await flushPendingRemoteIce()
        if pc.iceConnectionState == .connected || pc.iceConnectionState == .completed {
            handleIceStateChanged(pc.iceConnectionState)
        } else if let s = activeSession {
            scheduleIceRestartWatchdog(callId: s.callId, isVideo: s.video || cameraOn)
        }
        #endif
    }

    private func handleRemoteIceCandidate(_ candDict: [String: Any]) async {
        if !hasRemoteDescriptionSet {
            pendingRemoteCandidates.append(candDict)
            return
        }
        #if canImport(WebRTC)
        guard let pc = peerConnection,
              let sdp = candDict["candidate"] as? String,
              !sdp.isEmpty else { return }
        let sdpMid = (candDict["sdpMid"] as? String) ?? "0"
        let lineIdx = (candDict["sdpMLineIndex"] as? Int) ?? 0
        let candidate = RTCIceCandidate(sdp: sdp, sdpMLineIndex: Int32(lineIdx), sdpMid: sdpMid)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.add(candidate) { _ in
                cont.resume()
            }
        }
        #endif
    }

    private func flushPendingRemoteIce() async {
        let queued = pendingRemoteCandidates
        pendingRemoteCandidates.removeAll()
        var seen = Set<String>()
        for cand in queued {
            if let sdp = cand["candidate"] as? String, seen.insert(sdp).inserted {
                await handleRemoteIceCandidate(cand)
            }
        }
    }

    // MARK: - Outgoing ICE Batching (`type: "ice"` — NEVER `"candidate"`)

    fileprivate func enqueueLocalIceCandidate(callId: String, sdp: String, sdpMid: String?, sdpMLineIndex: Int32) {
        guard !sdp.isEmpty else { return }
        let cand: [String: Any] = [
            "candidate": sdp,
            "sdpMid": sdpMid ?? "0",
            "sdpMLineIndex": Int(sdpMLineIndex)
        ]
        outgoingIceQueue.append(cand)
        let targetId = activeSession?.callId ?? callId
        guard hasLocalDescriptionPosted, !targetId.isEmpty, !targetId.hasPrefix("dialing_") else { return }
        scheduleOutgoingIceFlush(callId: targetId)
    }

    private func scheduleOutgoingIceFlush(callId: String) {
        guard iceFlushTask == nil else { return }
        iceFlushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard let self else { return }
            self.iceFlushTask = nil
            let effectiveId = self.activeSession?.callId ?? callId
            await self.flushOutgoingIceBatch(callId: effectiveId)
        }
    }

    private func flushOutgoingIceBatch(callId: String) async {
        guard !callId.isEmpty, !callId.hasPrefix("dialing_"), !outgoingIceQueue.isEmpty else { return }
        let batch = outgoingIceQueue
        outgoingIceQueue.removeAll()
        guard var candidatePayload = batch.first else { return }
        candidatePayload["batch"] = batch
        await postSignal(callId: callId, payload: [
            "type": "ice",
            "candidate": candidatePayload
        ])
    }

    #if canImport(WebRTC)
    fileprivate func handleRemoteVideoTrackAdded(_ track: RTCVideoTrack) {
        track.isEnabled = true
        remoteVideoTrack = track
        remoteVideoOff = false
        configureAudioSession(isVideo: true, activateImmediately: false)
        if selectedAudioRoute == "Phone / Earpiece" {
            selectAudioRoute("Speaker")
        }
        updateScreenWakeAndProximityPolicy()
    }

    fileprivate func handleIceStateChanged(_ newState: RTCIceConnectionState) {
        switch newState {
        case .connected, .completed:
            iceWatchdogTask?.cancel()
            iceDisconnectRecoveryTask?.cancel()
            isRemoteConnected = true
            stopRingtone()
            connectionState = "connected"
            applyLocalMediaTrackStates()
            CallKitProvider.shared.reportOutgoingCallConnected()

        case .disconnected:
            connectionState = "reconnecting"
            iceDisconnectRecoveryTask?.cancel()
            iceDisconnectRecoveryTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                guard !Task.isCancelled, let self else { return }
                if self.peerConnection?.iceConnectionState == .disconnected {
                    if self.activeSession?.isCaller == true {
                        await self.triggerIceRestartIfCaller()
                    } else if let cid = self.activeSession?.callId, !cid.isEmpty {
                        await self.postSignal(callId: cid, payload: ["type": "ice_restart_request"])
                    }
                }
            }

        case .failed:
            connectionState = "reconnecting"
            Task { [weak self] in
                guard let self else { return }
                if self.activeSession?.isCaller == true {
                    await self.triggerIceRestartIfCaller()
                } else if let cid = self.activeSession?.callId, !cid.isEmpty {
                    await self.postSignal(callId: cid, payload: ["type": "ice_restart_request"])
                }
            }

        case .closed:
            if terminalStatusBanner == nil {
                connectionState = "ended"
            }

        default:
            if connectionState != "connected" && connectionState != "calling" && connectionState != "ringing" {
                connectionState = "connecting"
            }
        }
    }
    #endif

    // MARK: - Bundled `"ringtone.wav"` + Outgoing Ringback

    private enum ToneMode {
        case incomingRingtone
        case outgoingRingback
    }

    private func playRingtone(mode: ToneMode) {
        stopRingtone()
        switch mode {
        case .incomingRingtone:
            let ringMode: AVAudioSession.Mode = isEffectiveVideoCall ? .videoChat : .voiceChat
            var ringOpts: AVAudioSession.CategoryOptions = [.allowBluetoothHFP]
            if isEffectiveVideoCall {
                ringOpts.insert(.defaultToSpeaker)
            }
            try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: ringMode, options: ringOpts)
            try? AVAudioSession.sharedInstance().setActive(true)
            if let url = Bundle.main.url(forResource: "ringtone", withExtension: "wav"),
               let player = try? AVAudioPlayer(contentsOf: url) {
                player.numberOfLoops = -1
                player.volume = 0.85
                player.prepareToPlay()
                player.play()
                ringtonePlayer = player
                return
            }
            let fallbackWav = Self.makeDualToneWAV(freqA: 400.0, freqB: 450.0, totalDuration: 3.0, activeBursts: [(0.0, 0.4), (0.6, 1.0)])
            if let player = try? AVAudioPlayer(data: fallbackWav, fileTypeHint: AVFileType.wav.rawValue) {
                player.numberOfLoops = -1
                player.volume = 0.72
                player.prepareToPlay()
                player.play()
                ringtonePlayer = player
            }

        case .outgoingRingback:
            let ringbackWav = Self.makeDualToneWAV(freqA: 425.0, freqB: 440.0, totalDuration: 4.0, activeBursts: [(0.0, 1.0)])
            if let player = try? AVAudioPlayer(data: ringbackWav, fileTypeHint: AVFileType.wav.rawValue) {
                player.numberOfLoops = -1
                player.volume = 0.34
                player.prepareToPlay()
                player.play()
                ringtonePlayer = player
            }
        }
    }

    func stopRingtone() {
        ringtonePlayer?.stop()
        ringtonePlayer = nil
    }

    private nonisolated static func makeDualToneWAV(
        freqA: Double,
        freqB: Double,
        totalDuration: Double,
        activeBursts: [(start: Double, end: Double)]
    ) -> Data {
        let sampleRate = 22_050
        let sampleCount = max(1, Int(Double(sampleRate) * totalDuration))
        let fadeSeconds = 0.015

        var pcm = Data(capacity: sampleCount * 2)
        for i in 0..<sampleCount {
            let t = Double(i) / Double(sampleRate)
            var envelope = 0.0
            for burst in activeBursts where t >= burst.start && t <= burst.end {
                let into = t - burst.start
                let remaining = burst.end - t
                if into < fadeSeconds {
                    envelope = 0.5 * (1.0 - cos(.pi * into / fadeSeconds))
                } else if remaining < fadeSeconds {
                    envelope = 0.5 * (1.0 - cos(.pi * remaining / fadeSeconds))
                } else {
                    envelope = 1.0
                }
                break
            }

            let sampleVal: Int16
            if envelope > 0 {
                let wave = 0.5 * (sin(2.0 * .pi * freqA * t) + sin(2.0 * .pi * freqB * t))
                let scaled = max(-1.0, min(1.0, wave * envelope * 0.45))
                sampleVal = Int16(scaled * Double(Int16.max))
            } else {
                sampleVal = 0
            }
            var le = sampleVal.littleEndian
            withUnsafeBytes(of: &le) { pcm.append(contentsOf: $0) }
        }

        let dataSize = UInt32(pcm.count)
        let riffChunkSize = UInt32(36) + dataSize
        let byteRate = UInt32(sampleRate * 2)
        var header = Data()
        header.append(contentsOf: Array("RIFF".utf8))
        header.append(Self.u32LE(riffChunkSize))
        header.append(contentsOf: Array("WAVEfmt ".utf8))
        header.append(Self.u32LE(16))
        header.append(Self.u16LE(1))
        header.append(Self.u16LE(1))
        header.append(Self.u32LE(UInt32(sampleRate)))
        header.append(Self.u32LE(byteRate))
        header.append(Self.u16LE(2))
        header.append(Self.u16LE(16))
        header.append(contentsOf: Array("data".utf8))
        header.append(Self.u32LE(dataSize))
        header.append(pcm)
        return header
    }

    private nonisolated static func u32LE(_ v: UInt32) -> Data {
        var le = v.littleEndian
        return withUnsafeBytes(of: &le) { Data($0) }
    }

    private nonisolated static func u16LE(_ v: UInt16) -> Data {
        var le = v.littleEndian
        return withUnsafeBytes(of: &le) { Data($0) }
    }
}

#if canImport(WebRTC)
private final class WebRTCPeerDelegateProxy: NSObject, RTCPeerConnectionDelegate {
    private weak var owner: CallCenter?
    private var callId: String

    init(owner: CallCenter, callId: String) {
        self.owner = owner
        self.callId = callId
    }

    func updateCallId(_ newId: String) {
        callId = newId
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        for track in stream.audioTracks {
            track.isEnabled = true
        }
        if let vTrack = stream.videoTracks.first {
            Task { @MainActor [weak owner] in
                owner?.handleRemoteVideoTrackAdded(vTrack)
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}

    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        Task { @MainActor [weak owner] in
            owner?.handleIceStateChanged(newState)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let sdp = candidate.sdp
        let mid = candidate.sdpMid
        let lineIdx = candidate.sdpMLineIndex
        let cid = callId
        Task { @MainActor [weak owner] in
            owner?.enqueueLocalIceCandidate(callId: cid, sdp: sdp, sdpMid: mid, sdpMLineIndex: lineIdx)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        if let audioTrack = rtpReceiver.track as? RTCAudioTrack {
            audioTrack.isEnabled = true
        } else if let videoTrack = rtpReceiver.track as? RTCVideoTrack {
            Task { @MainActor [weak owner] in
                owner?.handleRemoteVideoTrackAdded(videoTrack)
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) {
        if let audioTrack = transceiver.receiver.track as? RTCAudioTrack {
            audioTrack.isEnabled = true
        } else if let videoTrack = transceiver.receiver.track as? RTCVideoTrack {
            Task { @MainActor [weak owner] in
                owner?.handleRemoteVideoTrackAdded(videoTrack)
            }
        }
    }
}
#endif
