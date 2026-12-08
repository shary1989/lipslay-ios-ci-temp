import SwiftUI
import UIKit
import Foundation
import Combine
import AVFoundation
import AVKit
import CoreMedia
import CallKit
import PushKit
#if canImport(WebRTC)
import WebRTC
#endif

// MARK: - Ringtone Player (Uses Bundled `LipslayStaff/ringtone.wav` + Tone Fallback)

private final class ToneStateBox: @unchecked Sendable {
    var phase1: Double = 0
    var phase2: Double = 0
    var sampleCounter: Int = 0
}

final class StaffCallRingtonePlayer {
    static let shared = StaffCallRingtonePlayer()

    private var wavPlayer: AVAudioPlayer?
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var toneBox = ToneStateBox()
    private(set) var isRinging: Bool = false

    private init() {}

    func startRinging(incoming: Bool) {
        stop()
        do {
            let audioSession = AVAudioSession.sharedInstance()
            if incoming && audioSession.category != .playAndRecord {
                try audioSession.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            } else if audioSession.category != .playAndRecord {
                try audioSession.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
            }
            if incoming || audioSession.category == .playAndRecord {
                try audioSession.setActive(true)
            }
        } catch {}

        if incoming, let wavURL = Bundle.main.url(forResource: "ringtone", withExtension: "wav") {
            if let player = try? AVAudioPlayer(contentsOf: wavURL) {
                player.numberOfLoops = -1
                player.volume = 0.9
                player.prepareToPlay()
                if player.play() {
                    wavPlayer = player
                    isRinging = true
                    return
                }
            }
        }

        let eng = AVAudioEngine()
        let format = eng.outputNode.inputFormat(forBus: 0)
        let sampleRate = format.sampleRate > 0 ? format.sampleRate : 44100.0
        let freqA: Double = incoming ? 523.25 : 440.0
        let freqB: Double = incoming ? 659.25 : 480.0

        let box = ToneStateBox()
        toneBox = box

        let node = AVAudioSourceNode { [box] _, _, frameCount, audioBufferList -> OSStatus in
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let cycleSamples = Int(sampleRate * 3.6)
            let onSamples = Int(sampleRate * 1.4)

            for frame in 0..<Int(frameCount) {
                let pos = box.sampleCounter % max(1, cycleSamples)
                box.sampleCounter += 1
                var sampleVal: Float = 0
                if pos < onSamples {
                    let s1 = sin(box.phase1)
                    let s2 = sin(box.phase2)
                    sampleVal = Float((s1 + s2) * 0.11)
                    box.phase1 += 2.0 * Double.pi * freqA / sampleRate
                    box.phase2 += 2.0 * Double.pi * freqB / sampleRate
                    if box.phase1 > 2.0 * Double.pi { box.phase1 -= 2.0 * Double.pi }
                    if box.phase2 > 2.0 * Double.pi { box.phase2 -= 2.0 * Double.pi }
                }
                for buffer in ablPointer {
                    let buf = buffer.mData?.assumingMemoryBound(to: Float.self)
                    buf?[frame] = sampleVal
                }
            }
            return noErr
        }

        eng.attach(node)
        eng.connect(node, to: eng.mainMixerNode, format: format)
        do {
            try eng.start()
            engine = eng
            sourceNode = node
            isRinging = true
        } catch {
            engine = nil
            sourceNode = nil
            isRinging = false
        }
    }

    func stop() {
        wavPlayer?.stop()
        wavPlayer = nil
        if let eng = engine {
            eng.stop()
            if let src = sourceNode {
                eng.detach(src)
            }
        }
        engine = nil
        sourceNode = nil
        isRinging = false
    }
}

// MARK: - Staff VoIP ICE & Session Models (`GET /v1/rtc/calls/ice-servers` + Direct CoTURN 3479 / 8443 / 443)

struct StaffIceServer: Equatable {
    let urls: [String]
    let username: String?
    let credential: String?

    static let canonicalTurnUrls: [String] = [
        "turns:turn.livekit.lipslay.ae:8443?transport=tcp",
        "turns:turn.livekit.lipslay.ae:8443?transport=udp",
        "turn:46.224.219.190:443?transport=udp",
        "turn:46.224.219.190:3479?transport=udp",
        "turn:46.224.219.190:3479?transport=tcp"
    ]

    private static let blockedCloudflareTurnHosts: Set<String> = [
        "lipslay.ae",
        "www.lipslay.ae",
        "lipslay.com",
        "www.lipslay.com"
    ]

    static func isCloudflareProxiedTurnUrl(_ rawUrl: String) -> Bool {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return true }
        guard let colonIdx = trimmed.firstIndex(of: ":") else { return false }
        let scheme = String(trimmed[..<colonIdx])
        var remainder = String(trimmed[trimmed.index(after: colonIdx)...])
        while remainder.hasPrefix("/") {
            remainder.removeFirst()
        }
        if let qIdx = remainder.firstIndex(of: "?") {
            remainder = String(remainder[..<qIdx])
        }
        if let atIdx = remainder.lastIndex(of: "@") {
            remainder = String(remainder[remainder.index(after: atIdx)...])
        }
        let host: String
        if let portColon = remainder.firstIndex(of: ":") {
            host = String(remainder[..<portColon])
        } else if let slashIdx = remainder.firstIndex(of: "/") {
            host = String(remainder[..<slashIdx])
        } else {
            host = remainder
        }
        if scheme.hasPrefix("turn") || scheme.hasPrefix("stun") {
            return blockedCloudflareTurnHosts.contains(host)
        }
        return false
    }

    static func sanitizeIceUrls(_ rawUrls: [String], hasTurnAuth: Bool) -> [String] {
        var cleaned = rawUrls
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !isCloudflareProxiedTurnUrl($0) }

        if hasTurnAuth {
            for canonical in canonicalTurnUrls where !cleaned.contains(canonical) {
                cleaned.append(canonical)
            }
        }
        return cleaned
    }

    static func defaultIceServers() -> [StaffIceServer] {
        [
            StaffIceServer(urls: canonicalTurnUrls, username: nil, credential: nil)
        ]
    }
}

struct StaffVoipCallSession: Identifiable, Equatable {
    var id: String { callId }
    let callId: String
    let chatUuid: String
    let conversationId: Int
    let peerName: String
    let peerAvatar: String
    var video: Bool
    let isCaller: Bool
}

// MARK: - Native `AVRoutePickerView` Bluetooth / Speaker / Earpiece Selector

struct StaffAudioRoutePickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.prioritizesVideoDevices = false
        picker.tintColor = .white
        picker.activeTintColor = UIColor(StaffTheme.gold)
        picker.backgroundColor = .clear
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - `RTCMTLVideoView` Representable (`#if canImport(WebRTC) && arch(arm64)` with `x86_64` Simulator Fallback)

struct StaffWebRTCVideoRepresentable: UIViewRepresentable {
    #if canImport(WebRTC)
    let track: RTCVideoTrack?
    #endif
    var mirror: Bool = false
    var contentMode: UIView.ContentMode = .scaleAspectFill

    #if canImport(WebRTC) && arch(arm64)
    final class Coordinator {
        weak var attachedTrack: RTCVideoTrack?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.backgroundColor = .black
        view.videoContentMode = contentMode
        view.clipsToBounds = true
        view.transform = mirror ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        if let track {
            track.add(view)
            context.coordinator.attachedTrack = track
        }
        return view
    }

    func updateUIView(_ uiView: RTCMTLVideoView, context: Context) {
        uiView.videoContentMode = contentMode
        uiView.transform = mirror ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        if context.coordinator.attachedTrack !== track {
            if let old = context.coordinator.attachedTrack {
                old.remove(uiView)
            }
            if let newTrack = track {
                newTrack.add(uiView)
            }
            context.coordinator.attachedTrack = track
        }
    }

    static func dismantleUIView(_ uiView: RTCMTLVideoView, coordinator: Coordinator) {
        if let old = coordinator.attachedTrack {
            old.remove(uiView)
            coordinator.attachedTrack = nil
        }
    }
    #else
    func makeUIView(context: Context) -> UIView {
        let fallback = UIView(frame: .zero)
        fallback.backgroundColor = .black
        return fallback
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
    #endif
}

// MARK: - `@MainActor` Thread-Safe WebRTC + CallKit + PushKit + Remote Push Manager

@MainActor
final class StaffVoipCallManager: NSObject, ObservableObject {
    static let shared = StaffVoipCallManager()

    @Published var activeCall: StaffVoipCallSession?
    @Published var incomingCall: StaffVoipCallSession?
    @Published var isMinimized: Bool = false
    @Published var isMuted: Bool = false {
        didSet {
            guard oldValue != isMuted else { return }
            syncLocalMediaTracks()
            if !suppressCallKitSync, let uuid = currentCallUUID {
                let action = CXSetMutedCallAction(call: uuid, muted: isMuted)
                callController.request(CXTransaction(action: action)) { _ in }
            }
        }
    }
    @Published var isSpeaker: Bool = false
    @Published var isOnHold: Bool = false {
        didSet {
            guard oldValue != isOnHold else { return }
            syncLocalMediaTracks()
        }
    }
    @Published var remoteOnHold: Bool = false
    @Published var remoteVideoEnabled: Bool = false
    @Published var cameraOn: Bool = false {
        didSet {
            guard oldValue != cameraOn else { return }
            syncLocalMediaTracks()
        }
    }
    @Published var isFrontCamera: Bool = true {
        didSet {
            guard oldValue != isFrontCamera else { return }
            flipCamera(toFront: isFrontCamera)
        }
    }
    @Published var selectedAudioRoute: String = "Phone / Earpiece"
    @Published var connectionState: String = "idle"
    @Published var callDurationSeconds: Int = 0

    #if canImport(WebRTC)
    @Published var localVideoTrack: RTCVideoTrack?
    @Published var remoteVideoTrack: RTCVideoTrack?
    #endif

    static let audioRoutes: [(String, String)] = [
        ("🎧 Bluetooth", "Bluetooth"),
        ("🔌 Wired Headphones", "Wired Headphones"),
        ("🔊 Speaker", "Speaker"),
        ("📱 Phone / Earpiece", "Phone / Earpiece")
    ]

    static let terminalReasonLabels: Set<String> = [
        "Call Declined",
        "No Answer",
        "Line Busy"
    ]

    var formattedDuration: String {
        let mins = callDurationSeconds / 60
        let secs = callDurationSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    nonisolated let provider: CXProvider
    private let callController = CXCallController()
    private var pushRegistry: PKPushRegistry?
    private(set) var voipToken: String = UserDefaults.standard.string(forKey: "staff_voip_push_token") ?? ""
    private(set) var apnsHexToken: String = UserDefaults.standard.string(forKey: "staff_apns_push_token") ?? ""
    private(set) var fcmToken: String = UserDefaults.standard.string(forKey: "staff_fcm_push_token") ?? ""

    private var currentCallUUID: UUID?
    private var suppressCallKitSync = false

    private var signalPollTask: Task<Void, Never>?
    private var durationTimerTask: Task<Void, Never>?
    private var iceWatchdogTask: Task<Void, Never>?
    private var sessionRenewTask: Task<Void, Never>?
    private var terminalDismissTask: Task<Void, Never>?
    private var foregroundWatcherTask: Task<Void, Never>?

    private var isShowingTerminalStatus: Bool = false
    private var processedSignalIds: Set<String> = []
    private var handledIncomingCallIds: Set<String> = []
    private var lastSeq: Int = 0
    private var pendingRemoteCandidates: [[String: Any]] = []
    private var pendingLocalCandidates: [[String: Any]] = []
    private var hasRemoteDescriptionSet = false
    private var pendingOfferSdp: String?
    private var iceRestartCount: Int = 0
    private var outgoingAttemptSeq: Int = 0
    private var routeObserver: NSObjectProtocol?
    private var loginObserver: NSObjectProtocol?
    private var logoutObserver: NSObjectProtocol?
    private var soketiObserver: NSObjectProtocol?

    #if canImport(WebRTC)
    private static let rtcFactory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        let encoder = RTCDefaultVideoEncoderFactory()
        let decoder = RTCDefaultVideoDecoderFactory()
        return RTCPeerConnectionFactory(encoderFactory: encoder, decoderFactory: decoder)
    }()

    private var peerConnection: RTCPeerConnection?
    private var peerDelegateProxy: StaffWebRTCPeerDelegateProxy?
    private var localAudioTrack: RTCAudioTrack?
    private var videoCapturer: RTCCameraVideoCapturer?
    #endif

    private var isCallKitRestrictedRegion: Bool {
        let code = Locale.current.region?.identifier.uppercased() ?? ""
        return code == "CN" || code == "CHN"
    }

    override init() {
        let config = CXProviderConfiguration()
        config.supportsVideo = true
        config.supportedHandleTypes = [.generic, .phoneNumber]
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.includesCallsInRecents = false
        config.ringtoneSound = "ringtone.wav"
        provider = CXProvider(configuration: config)
        super.init()
        provider.setDelegate(self, queue: DispatchQueue.main)

        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAudioRouteFromSystem()
            }
        }

        loginObserver = NotificationCenter.default.addObserver(
            forName: .staffSessionDidLogin,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.reuploadTokensAfterLogin()
            }
        }

        logoutObserver = NotificationCenter.default.addObserver(
            forName: .staffSessionWillLogout,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.endActiveOrIncomingCall()
            }
        }

        soketiObserver = NotificationCenter.default.addObserver(
            forName: .staffSoketiChatEventReceived,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let info = note.userInfo
            let eventName = (info?["event"] as? String ?? "").lowercased()
            let payload = info?["payload"] as? [String: Any]
            let callId = payload?.string("call_id") ?? ""
            let hasCallSignal = payload?.dict("call") != nil || payload?.dict("signal") != nil
            Task { @MainActor [weak self] in
                await self?.handleSoketiRealtimeEvent(
                    eventName: eventName,
                    callId: callId,
                    hasCallSignal: hasCallSignal
                )
            }
        }
    }

    // MARK: - PushKit & Standard APNs / FCM Token Management

    /// Called synchronously from `StaffAppDelegate.application(_:didFinishLaunchingWithOptions:)`.
    func registerPushKitOnLaunch() {
        guard pushRegistry == nil else { return }
        let reg = PKPushRegistry(queue: DispatchQueue.main)
        reg.delegate = self
        reg.desiredPushTypes = [.voIP]
        pushRegistry = reg

        if StaffSessionStore.shared.isLoggedIn {
            Task { await reuploadTokensAfterLogin() }
        }
    }

    func updateStandardPushTokens(apnsHex: String? = nil, fcm: String? = nil) {
        if let apnsHex, !apnsHex.isEmpty {
            apnsHexToken = apnsHex
            UserDefaults.standard.set(apnsHex, forKey: "staff_apns_push_token")
        }
        if let fcm, !fcm.isEmpty {
            fcmToken = fcm
            UserDefaults.standard.set(fcm, forKey: "staff_fcm_push_token")
        }
        guard StaffSessionStore.shared.isLoggedIn else { return }
        Task { await uploadStandardDeviceTokenIfNeeded() }
    }

    func reuploadTokensAfterLogin() async {
        guard StaffSessionStore.shared.isLoggedIn else { return }
        if !voipToken.isEmpty {
            await uploadVoipTokenToServer(voipToken)
        }
        await uploadStandardDeviceTokenIfNeeded()
    }

    /// Uploads VoIP token to `POST /device-token` with `voip_token` + `token`.
    private func uploadVoipTokenToServer(_ token: String) async {
        guard !token.isEmpty, StaffSessionStore.shared.isLoggedIn else { return }
        _ = try? await StaffApiClient.shared.post("/device-token", [
            "voip_token": token,
            "token": token,
            "platform": "ios",
            "device_type": "ios",
            "app": "staff"
        ])
    }

    private func uploadStandardDeviceTokenIfNeeded() async {
        guard StaffSessionStore.shared.isLoggedIn else { return }
        let primaryToken = !fcmToken.isEmpty ? fcmToken : apnsHexToken
        guard !primaryToken.isEmpty else { return }
        var body: [String: Any] = [
            "device_token": primaryToken,
            "platform": "ios",
            "app": "staff",
            "device_type": "iOS Staff App"
        ]
        if !apnsHexToken.isEmpty {
            body["apns_token"] = apnsHexToken
        }
        _ = try? await StaffApiClient.shared.post("/device-token", body)
    }

    // MARK: - Foreground Incoming-Call Watcher (`GET /messenger/conversations/any/incoming-call`)

    func startForegroundWatcherIfNeeded() {
        guard foregroundWatcherTask == nil else { return }
        foregroundWatcherTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                if StaffApiClient.isAppInForeground && StaffSessionStore.shared.isLoggedIn {
                    await self.pollForegroundIncomingOnce()
                }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    private func handleSoketiRealtimeEvent(eventName: String, callId: String, hasCallSignal: Bool) async {
        guard StaffSessionStore.shared.isLoggedIn, StaffApiClient.isAppInForeground else { return }
        let isCallEvent = eventName.contains("call")
            || eventName.contains("signal")
            || eventName.contains("rtc")
            || eventName.contains("webrtc")
            || !callId.isEmpty
            || hasCallSignal
        guard isCallEvent else { return }

        if let activeCid = activeCall?.callId ?? incomingCall?.callId,
           !activeCid.isEmpty,
           !activeCid.hasPrefix("pending_") {
            await pollSignalsOnce(callId: activeCid)
        } else if activeCall == nil && incomingCall == nil && !isShowingTerminalStatus {
            await pollForegroundIncomingOnce()
        }
    }

    private func pollForegroundIncomingOnce() async {
        guard activeCall == nil && incomingCall == nil && !isShowingTerminalStatus else { return }
        guard let res = try? await StaffAPIClient.shared.get("messenger/conversations/any/incoming-call") else { return }
        let callObj = res.dict("call") ?? res.dict("incoming_call") ?? res.dict("data") ?? res
        let callId = callObj.string("call_id", fallback: callObj.string("id"))
        let status = callObj.string("status", fallback: "ringing").lowercased()

        guard !callId.isEmpty,
              !handledIncomingCallIds.contains(callId),
              !["ended", "rejected", "missed", "completed", "cancelled", "declined", "busy", "timeout"].contains(status) else {
            return
        }

        let caller = callObj.dict("caller") ?? callObj.dict("peer") ?? [:]
        let rawName = callObj.string("caller_name", fallback: caller.string("name", fallback: "Lipslay Caller"))
        let cleanName = rawName.lowercased() == "google" ? "Lipslay Caller" : rawName
        let avatar = callObj.string("caller_avatar", fallback: caller.string("avatar"))
        let isVid = callObj.bool("video") || callObj.string("type").lowercased() == "video"
        let convUuid = callObj.string("conversation_uuid", fallback: callObj.string("uuid"))
        let convId = callObj.int("conversation_id")
        let offerSdp = callObj.string("offer_sdp", fallback: callObj.string("sdp"))

        if !offerSdp.isEmpty {
            pendingOfferSdp = Self.normalizeSdpCrlf(offerSdp)
        }

        let session = StaffVoipCallSession(
            callId: callId,
            chatUuid: convUuid,
            conversationId: convId,
            peerName: cleanName,
            peerAvatar: avatar,
            video: isVid,
            isCaller: false
        )

        incomingCall = session
        remoteVideoEnabled = isVid
        connectionState = "ringing"

        if !isCallKitRestrictedRegion && currentCallUUID == nil {
            let uuid = UUID()
            currentCallUUID = uuid
            let update = CXCallUpdate()
            update.remoteHandle = CXHandle(type: .generic, value: cleanName)
            update.localizedCallerName = cleanName
            update.hasVideo = isVid
            update.supportsHolding = true
            update.supportsGrouping = false
            update.supportsUngrouping = false
            update.supportsDTMF = false
            provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] err in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if err != nil {
                        if self.currentCallUUID == uuid {
                            self.currentCallUUID = nil
                        }
                        if self.incomingCall?.callId == callId {
                            StaffCallRingtonePlayer.shared.startRinging(incoming: true)
                        }
                    }
                }
            }
        } else if isCallKitRestrictedRegion {
            StaffCallRingtonePlayer.shared.startRinging(incoming: true)
        }

        startSignalPolling(callId: callId)
        await postSignal(callId: callId, type: "ringing")
    }

    // MARK: - Strict SDP CRLF Normalizer

    nonisolated static func normalizeSdpCrlf(_ sdp: String) -> String {
        let trimmed = sdp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let unified = sdp
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = unified
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { String($0) }
        guard !lines.isEmpty else { return "" }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    // MARK: - AVAudioSession & Audio Routing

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
                refreshAudioRouteFromSystem()
            }
        } catch {}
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
        let isVid = activeCall?.video ?? false
        var options: AVAudioSession.CategoryOptions = [.allowBluetoothHFP]
        if route == "Speaker" || route.localizedCaseInsensitiveContains("speaker") {
            options.insert(.defaultToSpeaker)
        }
        try? session.setCategory(.playAndRecord, mode: isVid ? .videoChat : .voiceChat, options: options)
        try? session.setActive(true)

        if route == "Speaker" || route.localizedCaseInsensitiveContains("speaker") {
            isSpeaker = true
            try? session.overrideOutputAudioPort(.speaker)
            return
        }
        isSpeaker = false
        try? session.overrideOutputAudioPort(.none)

        let inputs = session.availableInputs ?? []
        if route == "Bluetooth" || route.localizedCaseInsensitiveContains("bluetooth") {
            if let bt = inputs.first(where: {
                $0.portType == .bluetoothHFP || $0.portType == .bluetoothLE || $0.portType == .bluetoothA2DP
            }) {
                try? session.setPreferredInput(bt)
            }
        } else if route == "Wired Headphones" || route.localizedCaseInsensitiveContains("wired") {
            if let wired = inputs.first(where: { $0.portType == .headsetMic || $0.portType == .usbAudio }) {
                try? session.setPreferredInput(wired)
            }
        } else if let mic = inputs.first(where: { $0.portType == .builtInMic }) {
            try? session.setPreferredInput(mic)
        }
    }

    private func refreshAudioRouteFromSystem() {
        guard let output = AVAudioSession.sharedInstance().currentRoute.outputs.first else { return }
        switch output.portType {
        case .builtInSpeaker:
            isSpeaker = true
            selectedAudioRoute = "Speaker"
        case .bluetoothHFP, .bluetoothA2DP, .bluetoothLE:
            isSpeaker = false
            selectedAudioRoute = "Bluetooth"
        case .headphones, .usbAudio:
            isSpeaker = false
            selectedAudioRoute = "Wired Headphones"
        default:
            isSpeaker = false
            selectedAudioRoute = "Phone / Earpiece"
        }
    }

    // MARK: - `< 1.5s` 1-Step `offer_sdp` Outgoing & Incoming Call Lifecycle

    func startOutgoingCall(
        calleeId: Int = 0,
        conversationId: Int = 0,
        conversationUuid: String = "",
        peerName: String,
        peerAvatar: String = "",
        isVideo: Bool = false
    ) async {
        var cid = conversationId
        var cuuid = conversationUuid
        if cid <= 0 && cuuid.isEmpty && calleeId > 0 {
            if let res = try? await StaffAPIClient.shared.post("messenger/open-user", body: ["user_id": calleeId]) {
                let d = res.dict("data") ?? res.dict("conversation") ?? res
                cid = d.int("id") > 0 ? d.int("id") : d.int("conversation_id")
                cuuid = d.string("uuid", fallback: d.string("conversation_uuid"))
            }
        }
        await startOutgoingCall(
            chatUuid: cuuid,
            conversationId: cid,
            peerName: peerName,
            peerAvatar: peerAvatar,
            video: isVideo
        )
    }

    func startOutgoingCall(
        chatUuid: String,
        conversationId: Int = 0,
        peerName: String,
        peerAvatar: String = "",
        video: Bool = false
    ) async {
        guard !chatUuid.isEmpty || conversationId > 0 else { return }

        terminalDismissTask?.cancel()
        terminalDismissTask = nil
        isShowingTerminalStatus = false

        if activeCall != nil {
            tearDownSession()
        }

        outgoingAttemptSeq += 1
        let attemptId = outgoingAttemptSeq
        let numericConvId = conversationId > 0 ? conversationId : (Int(chatUuid) ?? 0)
        let safePeer = peerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Lipslay Caller" : peerName

        // 0ms Immediate UI State ("Calling…") BEFORE any network round-trip
        processedSignalIds.removeAll()
        lastSeq = 0
        iceRestartCount = 0
        pendingRemoteCandidates.removeAll()
        pendingLocalCandidates.removeAll()
        hasRemoteDescriptionSet = false
        pendingOfferSdp = nil

        let provisionalSession = StaffVoipCallSession(
            callId: "pending_\(attemptId)",
            chatUuid: chatUuid,
            conversationId: numericConvId,
            peerName: safePeer,
            peerAvatar: peerAvatar,
            video: video,
            isCaller: true
        )

        isMinimized = false
        cameraOn = video
        remoteVideoEnabled = video
        incomingCall = nil
        activeCall = provisionalSession
        callDurationSeconds = 0
        connectionState = "calling"

        configureAudioSession(isVideo: video, activateImmediately: isCallKitRestrictedRegion)
        StaffCallRingtonePlayer.shared.startRinging(incoming: false)

        // Pre-create single RTCPeerConnection + local tracks + CRLF-normalized offer_sdp
        let iceServers = await fetchTurnCredentialsFast()
        guard outgoingAttemptSeq == attemptId, activeCall != nil else { return }

        let generatedOfferSdp = await prepareCallerPeerConnectionAndOffer(video: video, iceServers: iceServers)
        guard outgoingAttemptSeq == attemptId, activeCall != nil else { return }

        var startPayload: [String: Any] = [
            "video": video,
            "type": video ? "video" : "audio"
        ]
        if !generatedOfferSdp.isEmpty {
            startPayload["offer_sdp"] = generatedOfferSdp
            startPayload["sdp"] = generatedOfferSdp
        }
        if !chatUuid.isEmpty {
            startPayload["uuid"] = chatUuid
            startPayload["conversation_uuid"] = chatUuid
        }
        if numericConvId > 0 {
            startPayload["conversation_id"] = numericConvId
        }

        var resolvedCallId = ""
        var resolvedUuid = chatUuid
        var usedFallbackEndpoint = false
        var offerAcceptedInOneStep = false
        var initialCalleeRinging = false

        // 1. Primary 1-Step Start: POST `v1/messenger/calls` (audio) or `v1/messenger/video-calls` (video) with `offer_sdp`
        let primaryEndpoint = video ? "v1/messenger/video-calls" : "v1/messenger/calls"
        if let res = try? await StaffAPIClient.shared.post(primaryEndpoint, body: startPayload) {
            let callObj = res.dict("call") ?? res.dict("data") ?? res
            resolvedCallId = callObj.string("call_id", fallback: callObj.string("id", fallback: res.string("call_id")))
            if resolvedUuid.isEmpty {
                resolvedUuid = callObj.string("conversation_uuid", fallback: res.string("conversation_uuid"))
            }
            if !resolvedCallId.isEmpty && !generatedOfferSdp.isEmpty {
                let explicitRejectedOffer = (res["offer_accepted"] as? Bool == false) || (callObj["offer_accepted"] as? Bool == false)
                let explicitNeedsSignal = res.bool("needs_offer_signal") || callObj.bool("needs_offer_signal")
                offerAcceptedInOneStep = !explicitRejectedOffer && !explicitNeedsSignal
            }
            initialCalleeRinging = res.bool("callee_ringing") || callObj.bool("callee_ringing")
        }

        // 2. Fallback 1: POST `messenger/calls/start`
        if resolvedCallId.isEmpty {
            usedFallbackEndpoint = true
            if let res = try? await StaffAPIClient.shared.post("messenger/calls/start", body: startPayload) {
                let callObj = res.dict("call") ?? res.dict("data") ?? res
                resolvedCallId = callObj.string("call_id", fallback: callObj.string("id", fallback: res.string("call_id")))
                if resolvedUuid.isEmpty {
                    resolvedUuid = callObj.string("conversation_uuid", fallback: res.string("conversation_uuid"))
                }
                initialCalleeRinging = res.bool("callee_ringing") || callObj.bool("callee_ringing")
            }
        }

        // 3. Fallback 2: POST `v1/chat/conversations/\(numericConvId)/call`
        if resolvedCallId.isEmpty && numericConvId > 0 {
            usedFallbackEndpoint = true
            if let res2 = try? await StaffAPIClient.shared.post("v1/chat/conversations/\(numericConvId)/call", body: startPayload) {
                let callObj = res2.dict("call") ?? res2.dict("data") ?? res2
                resolvedCallId = callObj.string("call_id", fallback: callObj.string("id", fallback: res2.string("call_id")))
                if resolvedUuid.isEmpty {
                    resolvedUuid = callObj.string("conversation_uuid", fallback: "\(numericConvId)")
                }
                initialCalleeRinging = res2.bool("callee_ringing") || callObj.bool("callee_ringing")
            }
        }

        // If specialist cancelled while start POST was in flight, clean up remote call if created
        guard outgoingAttemptSeq == attemptId, activeCall != nil else {
            if !resolvedCallId.isEmpty {
                let cid = resolvedCallId
                Task {
                    await self.postSignal(callId: cid, type: "hangup")
                    _ = try? await StaffApiClient.shared.post("/messenger/calls/\(cid)/end", [:])
                }
            }
            return
        }

        guard !resolvedCallId.isEmpty else {
            tearDownSession()
            return
        }

        let liveSession = StaffVoipCallSession(
            callId: resolvedCallId,
            chatUuid: resolvedUuid,
            conversationId: numericConvId,
            peerName: safePeer,
            peerAvatar: peerAvatar,
            video: video,
            isCaller: true
        )
        activeCall = liveSession
        if initialCalleeRinging && connectionState == "calling" {
            connectionState = "ringing"
        }

        #if canImport(WebRTC)
        peerDelegateProxy?.updateCallId(resolvedCallId)
        #endif

        if !isCallKitRestrictedRegion {
            let uuid = UUID()
            currentCallUUID = uuid
            let handle = CXHandle(type: .generic, value: safePeer)
            let startAction = CXStartCallAction(call: uuid, handle: handle)
            startAction.isVideo = video
            callController.request(CXTransaction(action: startAction)) { [weak self] err in
                if err == nil {
                    self?.provider.reportOutgoingCall(with: uuid, startedConnectingAt: Date())
                }
            }
        }

        startSignalPolling(callId: resolvedCallId)
        armIceRestartWatchdog()
        startSessionRenewalLoop(callId: resolvedCallId)

        // Only post separate `type: "offer"` signal if fallback was used or `offer_sdp` wasn't already accepted in 1-step start
        if (usedFallbackEndpoint || !offerAcceptedInOneStep) && !generatedOfferSdp.isEmpty {
            await postSignal(callId: resolvedCallId, type: "offer", sdp: generatedOfferSdp)
        }

        await flushPendingLocalCandidates(callId: resolvedCallId)
    }

    func acceptIncomingCall() {
        performAccept(fromCallKit: false)
    }

    private func performAccept(fromCallKit: Bool) {
        guard let session = incomingCall else { return }
        handledIncomingCallIds.insert(session.callId)
        StaffCallRingtonePlayer.shared.stop()

        if !fromCallKit, let uuid = currentCallUUID {
            let answer = CXAnswerCallAction(call: uuid)
            callController.request(CXTransaction(action: answer)) { _ in }
            return
        }

        configureAudioSession(isVideo: session.video, activateImmediately: currentCallUUID == nil)
        cameraOn = session.video
        remoteVideoEnabled = session.video
        incomingCall = nil
        activeCall = session
        isMinimized = false
        callDurationSeconds = 0
        connectionState = "connecting"

        startSessionRenewalLoop(callId: session.callId)

        Task {
            _ = try? await StaffApiClient.shared.post("/messenger/calls/\(session.callId)/accept", [:])
            await self.bootstrapWebRTC(for: session)
        }
    }

    func toggleHold() {
        guard let session = activeCall, !session.callId.hasPrefix("pending_") else { return }
        isOnHold.toggle()
        let holdState = isOnHold
        if let uuid = currentCallUUID {
            let holdAction = CXSetHeldCallAction(call: uuid, onHold: holdState)
            callController.request(CXTransaction(action: holdAction)) { _ in }
        }
        Task {
            await postSignal(callId: session.callId, type: "hold_state", extra: ["on_hold": holdState, "hold": holdState])
        }
    }

    func toggleCamera() {
        guard var session = activeCall else { return }
        cameraOn.toggle()
        let newCameraOn = cameraOn
        if newCameraOn {
            ensureLocalVideoTrackIfNeeded()
            if !session.video {
                session.video = true
                activeCall = session
            }
            configureAudioSession(isVideo: true, activateImmediately: true)
        }
        guard !session.callId.hasPrefix("pending_") else { return }
        let cid = session.callId
        Task {
            await postSignal(callId: cid, type: "video_state", extra: [
                "video": newCameraOn,
                "enabled": newCameraOn,
                "camera_on": newCameraOn
            ])
            if newCameraOn {
                #if canImport(WebRTC)
                if let pc = peerConnection, pc.signalingState == .stable {
                    await createAndSendOffer(for: session)
                }
                #endif
            }
        }
    }

    func switchFrontRearCamera() {
        isFrontCamera.toggle()
    }

    func endActiveOrIncomingCall() {
        performEnd(fromCallKit: false)
    }

    private func performEnd(fromCallKit: Bool) {
        outgoingAttemptSeq += 1
        terminalDismissTask?.cancel()
        terminalDismissTask = nil
        isShowingTerminalStatus = false

        let session = activeCall ?? incomingCall
        let wasIncomingOnly = (activeCall == nil && incomingCall != nil)
        StaffCallRingtonePlayer.shared.stop()

        if !fromCallKit, let uuid = currentCallUUID {
            currentCallUUID = nil
            let endAction = CXEndCallAction(call: uuid)
            callController.request(CXTransaction(action: endAction)) { _ in }
        } else {
            currentCallUUID = nil
        }

        if let session, !session.callId.isEmpty, !session.callId.hasPrefix("pending_") {
            handledIncomingCallIds.insert(session.callId)
            let cid = session.callId
            Task {
                if wasIncomingOnly {
                    _ = try? await StaffApiClient.shared.post("/messenger/calls/\(cid)/reject", [:])
                    await postSignal(callId: cid, type: "reject")
                } else {
                    await postSignal(callId: cid, type: "hangup")
                    _ = try? await StaffApiClient.shared.post("/messenger/calls/\(cid)/end", [:])
                }
            }
        }
        tearDownSession()
    }

    private static func mapTerminalCallReason(_ raw: String) -> String? {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch clean {
        case "declined", "rejected", "call_declined", "call_rejected":
            return "Call Declined"
        case "missed", "timeout", "no_answer", "unanswered", "expired", "ring_timeout":
            return "No Answer"
        case "busy", "line_busy", "user_busy", "callee_busy":
            return "Line Busy"
        default:
            return nil
        }
    }

    private func showTerminalCallReasonAndTearDown(_ label: String) {
        guard !isShowingTerminalStatus else { return }
        isShowingTerminalStatus = true

        StaffCallRingtonePlayer.shared.stop()
        signalPollTask?.cancel()
        signalPollTask = nil
        durationTimerTask?.cancel()
        durationTimerTask = nil
        iceWatchdogTask?.cancel()
        iceWatchdogTask = nil
        sessionRenewTask?.cancel()
        sessionRenewTask = nil

        if let uuid = currentCallUUID {
            currentCallUUID = nil
            provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
        }

        if activeCall != nil {
            isMinimized = false
            connectionState = label
            terminalDismissTask?.cancel()
            terminalDismissTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_300_000_000)
                guard !Task.isCancelled, let self else { return }
                self.isShowingTerminalStatus = false
                self.tearDownSession()
            }
        } else {
            isShowingTerminalStatus = false
            tearDownSession()
        }
    }

    fileprivate func tearDownSession() {
        StaffCallRingtonePlayer.shared.stop()
        signalPollTask?.cancel()
        signalPollTask = nil
        durationTimerTask?.cancel()
        durationTimerTask = nil
        iceWatchdogTask?.cancel()
        iceWatchdogTask = nil
        sessionRenewTask?.cancel()
        sessionRenewTask = nil
        terminalDismissTask?.cancel()
        terminalDismissTask = nil
        isShowingTerminalStatus = false

        processedSignalIds.removeAll()
        lastSeq = 0
        iceRestartCount = 0
        pendingRemoteCandidates.removeAll()
        pendingLocalCandidates.removeAll()
        hasRemoteDescriptionSet = false
        pendingOfferSdp = nil

        #if canImport(WebRTC)
        videoCapturer?.stopCapture()
        videoCapturer = nil
        localAudioTrack = nil
        localVideoTrack = nil
        remoteVideoTrack = nil
        peerConnection?.delegate = nil
        peerConnection?.close()
        peerConnection = nil
        peerDelegateProxy = nil
        #endif

        deactivateAudioSession()

        activeCall = nil
        incomingCall = nil
        isMinimized = false
        suppressCallKitSync = true
        isMuted = false
        suppressCallKitSync = false
        isSpeaker = false
        isOnHold = false
        remoteOnHold = false
        remoteVideoEnabled = false
        cameraOn = false
        isFrontCamera = true
        callDurationSeconds = 0
        selectedAudioRoute = "Phone / Earpiece"
        connectionState = "idle"
    }

    private func startCallDurationTimerIfNeeded() {
        guard durationTimerTask == nil else { return }
        durationTimerTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { break }
                if self.activeCall != nil && (self.connectionState == "connected" || self.connectionState == "reconnecting") && !self.isOnHold {
                    self.callDurationSeconds += 1
                }
            }
        }
    }

    // MARK: - 25-Minute Long-Call ICE Credential Refresh (`GET /v1/rtc/calls/ice-servers`)

    private func startSessionRenewalLoop(callId: String) {
        sessionRenewTask?.cancel()
        guard !callId.isEmpty, !callId.hasPrefix("pending_") else { return }
        sessionRenewTask = Task { [weak self] in
            let renewIntervalNs: UInt64 = 25 * 60 * 1_000_000_000
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: renewIntervalNs)
                guard !Task.isCancelled, let self, self.activeCall?.callId == callId else { break }
                let refreshed = await self.fetchTurnCredentials()
                if !refreshed.isEmpty {
                    self.updatePeerConnectionIceServers(refreshed)
                }
            }
        }
    }

    private func updatePeerConnectionIceServers(_ servers: [StaffIceServer]) {
        #if canImport(WebRTC)
        guard let pc = peerConnection, !servers.isEmpty else { return }
        let rtcConfig = RTCConfiguration()
        rtcConfig.sdpSemantics = .unifiedPlan
        rtcConfig.continualGatheringPolicy = .gatherContinually
        rtcConfig.iceServers = servers.map {
            RTCIceServer(urlStrings: $0.urls, username: $0.username, credential: $0.credential)
        }
        _ = pc.setConfiguration(rtcConfig)
        #else
        _ = servers
        #endif
    }

    // MARK: - 8.5s ICE Restart Watchdog

    private func armIceRestartWatchdog() {
        iceWatchdogTask?.cancel()
        iceWatchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_500_000_000)
            guard !Task.isCancelled, let self else { return }
            guard let session = self.activeCall,
                  !session.callId.hasPrefix("pending_"),
                  self.connectionState != "connected",
                  !Self.terminalReasonLabels.contains(self.connectionState),
                  self.iceRestartCount < 3 else {
                return
            }
            self.iceRestartCount += 1
            if session.isCaller {
                await self.triggerIceRestart(for: session)
            } else {
                await self.postSignal(callId: session.callId, type: "ice_restart_request")
            }
        }
    }

    private func createAndSendOffer(for session: StaffVoipCallSession, iceRestart: Bool = false) async {
        #if canImport(WebRTC)
        guard let pc = peerConnection else { return }
        var mandatory: [String: String] = [
            "OfferToReceiveAudio": "true",
            "OfferToReceiveVideo": (session.video || cameraOn || remoteVideoEnabled) ? "true" : "false"
        ]
        if iceRestart {
            mandatory["IceRestart"] = "true"
        }
        let constraints = RTCMediaConstraints(mandatoryConstraints: mandatory, optionalConstraints: nil)
        if let offer = await withCheckedContinuation({ (cont: CheckedContinuation<RTCSessionDescription?, Never>) in
            pc.offer(for: constraints) { sdp, _ in cont.resume(returning: sdp) }
        }) {
            let normalized = Self.normalizeSdpCrlf(offer.sdp)
            guard !normalized.isEmpty else { return }
            let desc = RTCSessionDescription(type: .offer, sdp: normalized)
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                pc.setLocalDescription(desc) { _ in cont.resume() }
            }
            let extra: [String: Any] = iceRestart ? ["ice_restart": true] : [:]
            await postSignal(callId: session.callId, type: "offer", sdp: normalized, extra: extra)
        }
        #else
        _ = session
        _ = iceRestart
        #endif
    }

    private func triggerIceRestart(for session: StaffVoipCallSession) async {
        await createAndSendOffer(for: session, iceRestart: true)
    }

    // MARK: - TURN Config (`GET /v1/rtc/calls/ice-servers`, Filtering Out Cloudflare `lipslay.ae` / `lipslay.com`)

    private static func parseTurnServersFromResponse(_ res: StaffJSON) -> [StaffIceServer] {
        let root = res.json("data").raw != nil ? res.json("data") : res
        var servers: [StaffIceServer] = []
        let rawList: [StaffJSON]
        if !root.jsonArray("iceServers").isEmpty {
            rawList = root.jsonArray("iceServers")
        } else if !root.jsonArray("ice_servers").isEmpty {
            rawList = root.jsonArray("ice_servers")
        } else if !root.jsonArray("servers").isEmpty {
            rawList = root.jsonArray("servers")
        } else {
            rawList = root.jsonArray("turn_servers")
        }

        for item in rawList {
            let user = item.string("username").isEmpty ? nil : item.string("username")
            let credRaw = item.string("credential", default: item.string("password"))
            let cred = credRaw.isEmpty ? nil : credRaw
            let hasTurnAuth = (user != nil && cred != nil)

            if let urlsArr = item.value("urls").array ?? item.value("uris").array {
                let rawStrings = urlsArr.compactMap { $0 as? String }
                let sanitized = StaffIceServer.sanitizeIceUrls(rawStrings, hasTurnAuth: hasTurnAuth)
                if !sanitized.isEmpty {
                    servers.append(StaffIceServer(urls: sanitized, username: user, credential: cred))
                }
            } else {
                let singleUrl = item.string("urls", default: item.string("url"))
                let sanitized = StaffIceServer.sanitizeIceUrls(singleUrl.isEmpty ? [] : [singleUrl], hasTurnAuth: hasTurnAuth)
                if !sanitized.isEmpty {
                    servers.append(StaffIceServer(urls: sanitized, username: user, credential: cred))
                }
            }
        }

        let topUser = root.string("username")
        let topCred = root.string("credential", default: root.string("password"))
        if servers.isEmpty && !topUser.isEmpty && !topCred.isEmpty {
            servers.append(StaffIceServer(urls: StaffIceServer.canonicalTurnUrls, username: topUser, credential: topCred))
        }
        return servers
    }

    func fetchTurnCredentials() async -> [StaffIceServer] {
        var resOpt = try? await StaffApiClient.shared.get("/v1/rtc/calls/ice-servers")
        if resOpt == nil {
            resOpt = try? await StaffApiClient.shared.get("/messenger/rtc-config")
        }
        guard let res = resOpt else {
            return StaffIceServer.defaultIceServers()
        }
        let servers = Self.parseTurnServersFromResponse(res)
        return servers.isEmpty ? StaffIceServer.defaultIceServers() : servers
    }

    /// Fast `< 850ms` TURN credential fetch for `< 1.5s` 1-step `offer_sdp`; updates PeerConnection in background if network takes longer.
    private func fetchTurnCredentialsFast() async -> [StaffIceServer] {
        let fetchTask = Task { @MainActor [weak self] () -> [StaffIceServer] in
            guard let self else { return StaffIceServer.defaultIceServers() }
            return await self.fetchTurnCredentials()
        }

        let raceResult = await withTaskGroup(of: [StaffIceServer]?.self) { group -> [StaffIceServer] in
            group.addTask {
                await fetchTask.value
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 850_000_000)
                return nil
            }
            if let first = await group.next(), let servers = first {
                group.cancelAll()
                return servers
            }
            group.cancelAll()
            Task { @MainActor [weak self] in
                let lateServers = await fetchTask.value
                self?.updatePeerConnectionIceServers(lateServers)
            }
            return StaffIceServer.defaultIceServers()
        }
        return raceResult
    }

    func postSignal(
        callId: String,
        type: String,
        sdp: String? = nil,
        candidate: [String: Any]? = nil,
        extra: [String: Any] = [:]
    ) async {
        guard !callId.isEmpty, !callId.hasPrefix("pending_") else { return }
        var body: [String: Any] = ["type": type]
        for (k, v) in extra {
            body[k] = v
        }
        if let sdp, !sdp.isEmpty {
            body["sdp"] = Self.normalizeSdpCrlf(sdp)
        }
        if let candidate {
            body["candidate"] = candidate
            if let cSdp = candidate["candidate"] as? String {
                body["sdp_candidate"] = cSdp
            }
            if let sdpMid = candidate["sdpMid"] as? String {
                body["sdpMid"] = sdpMid
            }
            if let lineIdx = candidate["sdpMLineIndex"] as? Int {
                body["sdpMLineIndex"] = lineIdx
            }
        }
        if (try? await StaffApiClient.shared.post("/messenger/calls/\(callId)/signal", body)) == nil {
            _ = try? await StaffApiClient.shared.post("/v1/calls/\(callId)/signal", body)
        }
    }

    fileprivate func startSignalPolling(callId: String) {
        signalPollTask?.cancel()
        signalPollTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await self.pollSignalsOnce(callId: callId)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func pollSignalsOnce(callId: String) async {
        guard !isShowingTerminalStatus else { return }
        let isCallee = (activeCall?.isCaller == false) || (incomingCall != nil && activeCall == nil)
        let isCalleeAwaitingOffer = isCallee && !hasRemoteDescriptionSet
        let effectiveSince = isCalleeAwaitingOffer ? 0 : lastSeq

        let primaryPath = "/messenger/calls/\(callId)/signals?since=\(effectiveSince)"
        var resOpt = try? await StaffApiClient.shared.get(primaryPath)
        if resOpt == nil {
            resOpt = try? await StaffApiClient.shared.get("/v1/calls/\(callId)/signals?since=\(effectiveSince)")
        }
        guard let res = resOpt, !isShowingTerminalStatus else { return }

        // Transition `"calling"` -> `"ringing"` ONLY when server confirms `callee_ringing` or `sigType == "ringing"`
        let callNode = res.json("call")
        let dataNode = res.json("data")
        let isCalleeRinging = res.bool("callee_ringing") || callNode.bool("callee_ringing") || dataNode.bool("callee_ringing")
        if isCalleeRinging && connectionState == "calling" {
            connectionState = "ringing"
        }

        let status = res.string("status", default: callNode.string("status")).lowercased()
        let endReason = res.string("end_reason", default: res.string("reason", default: callNode.string("end_reason", default: callNode.string("reason")))).lowercased()

        if let terminalLabel = Self.mapTerminalCallReason(endReason) ?? Self.mapTerminalCallReason(status) {
            showTerminalCallReasonAndTearDown(terminalLabel)
            return
        }

        if ["ended", "cancelled", "canceled", "completed"].contains(status) {
            if let uuid = currentCallUUID {
                currentCallUUID = nil
                provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
            }
            tearDownSession()
            return
        }

        // Top-level `offer_sdp` / `answer_sdp` fallback for >2.8 KB PushKit-stripped offers
        let topOfferSdp = Self.normalizeSdpCrlf(
            res.string("offer_sdp", default: callNode.string("offer_sdp", default: dataNode.string("offer_sdp")))
        )
        if isCallee && !hasRemoteDescriptionSet && !topOfferSdp.isEmpty {
            StaffCallRingtonePlayer.shared.stop()
            if activeCall != nil {
                await applyRemoteOfferAndSendAnswer(topOfferSdp, callId: callId)
            } else if pendingOfferSdp == nil || pendingOfferSdp?.isEmpty == true {
                pendingOfferSdp = topOfferSdp
            }
        }

        let topAnswerSdp = Self.normalizeSdpCrlf(
            res.string("answer_sdp", default: callNode.string("answer_sdp", default: dataNode.string("answer_sdp")))
        )
        if activeCall?.isCaller == true && !hasRemoteDescriptionSet && !topAnswerSdp.isEmpty {
            StaffCallRingtonePlayer.shared.stop()
            await applyRemoteAnswer(topAnswerSdp)
            #if canImport(WebRTC)
            if let pc = peerConnection, (pc.iceConnectionState == .connected || pc.iceConnectionState == .completed) {
                handleIceState("connected")
            } else if connectionState == "calling" || connectionState == "ringing" {
                connectionState = "connecting"
            }
            #else
            handleIceState("connected")
            #endif
        }

        let items = !res.jsonArray("signals").isEmpty
            ? res.jsonArray("signals")
            : (!res.jsonArray("data").isEmpty ? res.jsonArray("data") : res.jsonArray("items"))

        let myId = StaffSessionStore.shared.userId
        for sig in items {
            let seqVal = sig.int("seq", default: sig.int("id"))
            let sigKey = seqVal > 0 ? "seq_\(seqVal)" : "\(sig.string("type"))_\(sig.string("created_at"))_\(sig.string("sdp").hashValue)"
            if processedSignalIds.contains(sigKey) {
                if hasRemoteDescriptionSet && seqVal > lastSeq {
                    lastSeq = seqVal
                }
                continue
            }
            processedSignalIds.insert(sigKey)

            let fromUserId = sig.int("from_user_id", default: sig.int("sender_id", default: sig.int("user_id")))
            if myId > 0 && fromUserId == myId {
                if hasRemoteDescriptionSet && seqVal > lastSeq {
                    lastSeq = seqVal
                }
                continue
            }

            let payloadObj = sig.json("payload").raw != nil ? sig.json("payload") : sig
            let sigType = sig.string("type", default: payloadObj.string("type")).lowercased()
            let sigReason = payloadObj.string("reason", default: payloadObj.string("end_reason", default: sig.string("reason"))).lowercased()

            switch sigType {
            case "ringing":
                if connectionState == "calling" || connectionState == "connecting" {
                    connectionState = "ringing"
                }

            case "accept", "accepted":
                StaffCallRingtonePlayer.shared.stop()
                if connectionState == "calling" || connectionState == "ringing" {
                    connectionState = "connecting"
                }

            case "offer", "renegotiate":
                StaffCallRingtonePlayer.shared.stop()
                let cleanOffer = Self.normalizeSdpCrlf(
                    payloadObj.string("sdp", default: sig.string("sdp", default: payloadObj.string("offer_sdp", default: sig.string("offer_sdp"))))
                )
                guard !cleanOffer.isEmpty else { break }
                if activeCall != nil {
                    await applyRemoteOfferAndSendAnswer(cleanOffer, callId: callId)
                } else {
                    pendingOfferSdp = cleanOffer
                }

            case "answer":
                StaffCallRingtonePlayer.shared.stop()
                let cleanAnswer = Self.normalizeSdpCrlf(
                    payloadObj.string("sdp", default: sig.string("sdp", default: payloadObj.string("answer_sdp", default: sig.string("answer_sdp"))))
                )
                guard !cleanAnswer.isEmpty else { break }
                await applyRemoteAnswer(cleanAnswer)
                #if canImport(WebRTC)
                if let pc = peerConnection, (pc.iceConnectionState == .connected || pc.iceConnectionState == .completed) {
                    handleIceState("connected")
                } else if connectionState == "calling" || connectionState == "ringing" {
                    connectionState = "connecting"
                }
                #else
                handleIceState("connected")
                #endif

            case "video_state":
                let vidOn = payloadObj.bool("video", default: payloadObj.bool("enabled", default: payloadObj.bool("camera_on", default: sig.bool("video"))))
                remoteVideoEnabled = vidOn
                if vidOn {
                    if var current = activeCall, !current.video {
                        current.video = true
                        activeCall = current
                    }
                    configureAudioSession(isVideo: true, activateImmediately: true)
                }

            case "video_upgrade_request":
                remoteVideoEnabled = true
                if var current = activeCall, !current.video {
                    current.video = true
                    activeCall = current
                }
                configureAudioSession(isVideo: true, activateImmediately: true)
                let upgradeSdp = Self.normalizeSdpCrlf(
                    payloadObj.string("sdp", default: sig.string("sdp", default: payloadObj.string("offer_sdp", default: sig.string("offer_sdp"))))
                )
                if !upgradeSdp.isEmpty && activeCall != nil {
                    await applyRemoteOfferAndSendAnswer(upgradeSdp, callId: callId)
                } else {
                    await postSignal(callId: callId, type: "video_upgrade_response", extra: ["accepted": true, "video": true])
                }

            case "video_upgrade_response":
                let accepted = payloadObj.bool("accepted", default: payloadObj.bool("video", default: true))
                if accepted {
                    remoteVideoEnabled = true
                    if var current = activeCall, !current.video {
                        current.video = true
                        activeCall = current
                    }
                    configureAudioSession(isVideo: true, activateImmediately: true)
                    let respSdp = Self.normalizeSdpCrlf(payloadObj.string("sdp", default: sig.string("sdp")))
                    if !respSdp.isEmpty {
                        await applyRemoteAnswer(respSdp)
                    } else if cameraOn, let session = activeCall {
                        #if canImport(WebRTC)
                        if let pc = peerConnection, pc.signalingState == .stable {
                            await createAndSendOffer(for: session)
                        }
                        #endif
                    }
                }

            case "ice_restart_request":
                if let session = activeCall, session.isCaller {
                    await triggerIceRestart(for: session)
                }

            case "ice", "candidate", "ice-candidate", "ice_candidate":
                let cObj = payloadObj.json("candidate").object != nil ? payloadObj.json("candidate") : payloadObj
                let batchItems: [StaffJSON]
                if !cObj.jsonArray("batch").isEmpty {
                    batchItems = cObj.jsonArray("batch")
                } else if !cObj.jsonArray("candidates").isEmpty {
                    batchItems = cObj.jsonArray("candidates")
                } else if !payloadObj.jsonArray("batch").isEmpty {
                    batchItems = payloadObj.jsonArray("batch")
                } else if !payloadObj.jsonArray("candidates").isEmpty {
                    batchItems = payloadObj.jsonArray("candidates")
                } else if !sig.jsonArray("batch").isEmpty {
                    batchItems = sig.jsonArray("batch")
                } else {
                    batchItems = sig.jsonArray("candidates")
                }

                if !batchItems.isEmpty {
                    for item in batchItems {
                        let candSdp = item.string("candidate", default: item.string("sdp_candidate"))
                        guard !candSdp.isEmpty else { continue }
                        let mid = item.string("sdpMid", default: item.string("sdp_mid", default: "0"))
                        let lineIdx = item.int("sdpMLineIndex", default: item.int("sdp_m_line_index", default: 0))
                        await applyRemoteCandidate([
                            "candidate": candSdp,
                            "sdpMid": mid,
                            "sdpMLineIndex": lineIdx
                        ])
                    }
                } else {
                    let cSdp = cObj.string("candidate", default: payloadObj.string("sdp_candidate", default: sig.string("sdp_candidate")))
                    guard !cSdp.isEmpty else { break }
                    let mid = cObj.string("sdpMid", default: cObj.string("sdp_mid", default: payloadObj.string("sdpMid", default: payloadObj.string("sdp_mid", default: sig.string("sdpMid", default: sig.string("sdp_mid", default: "0"))))))
                    let lineIdx = cObj.int("sdpMLineIndex", default: cObj.int("sdp_m_line_index", default: payloadObj.int("sdpMLineIndex", default: payloadObj.int("sdp_m_line_index", default: sig.int("sdpMLineIndex", default: sig.int("sdp_m_line_index", default: 0))))))
                    await applyRemoteCandidate([
                        "candidate": cSdp,
                        "sdpMid": mid,
                        "sdpMLineIndex": lineIdx
                    ])
                }

            case "hold_state", "hold", "unhold":
                if sigType == "unhold" {
                    remoteOnHold = false
                } else if sigType == "hold" {
                    remoteOnHold = true
                } else {
                    remoteOnHold = payloadObj.bool("on_hold", default: payloadObj.bool("hold", default: sig.bool("on_hold")))
                }

            case "declined", "rejected", "missed", "timeout", "no_answer", "busy", "line_busy", "user_busy", "hangup", "end", "ended", "cancelled", "canceled":
                if let terminalLabel = Self.mapTerminalCallReason(sigReason) ?? Self.mapTerminalCallReason(sigType) {
                    showTerminalCallReasonAndTearDown(terminalLabel)
                    return
                }
                if let uuid = currentCallUUID {
                    currentCallUUID = nil
                    provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
                }
                tearDownSession()
                return

            default:
                break
            }

            if hasRemoteDescriptionSet && seqVal > lastSeq {
                lastSeq = seqVal
            }
        }
    }

    // MARK: - Unified Plan Single `RTCPeerConnection` (`LOCK-02`)

    private func createConfiguredPeerConnection(callId: String, video: Bool, iceServers: [StaffIceServer]) -> Bool {
        #if canImport(WebRTC)
        peerConnection?.delegate = nil
        peerConnection?.close()
        peerConnection = nil
        localAudioTrack = nil
        localVideoTrack = nil
        videoCapturer?.stopCapture()
        videoCapturer = nil

        let rtcConfig = RTCConfiguration()
        rtcConfig.sdpSemantics = .unifiedPlan
        rtcConfig.continualGatheringPolicy = .gatherContinually
        rtcConfig.iceServers = iceServers.map {
            RTCIceServer(urlStrings: $0.urls, username: $0.username, credential: $0.credential)
        }

        let constraints = RTCMediaConstraints(
            mandatoryConstraints: nil,
            optionalConstraints: ["DtlsSrtpKeyAgreement": "true"]
        )
        let proxy = StaffWebRTCPeerDelegateProxy(owner: self, callId: callId)
        guard let pc = Self.rtcFactory.peerConnection(with: rtcConfig, constraints: constraints, delegate: proxy) else {
            return false
        }
        peerDelegateProxy = proxy
        peerConnection = pc
        hasRemoteDescriptionSet = false

        let audioSource = Self.rtcFactory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
        let audioTrack = Self.rtcFactory.audioTrack(with: audioSource, trackId: "ARDAMSa0")
        audioTrack.isEnabled = !isMuted && !isOnHold
        localAudioTrack = audioTrack
        pc.add(audioTrack, streamIds: ["ARDAMS"])

        if video {
            ensureLocalVideoTrackIfNeeded()
        }
        return true
        #else
        _ = callId
        _ = video
        _ = iceServers
        return false
        #endif
    }

    private func prepareCallerPeerConnectionAndOffer(video: Bool, iceServers: [StaffIceServer]) async -> String {
        #if canImport(WebRTC)
        guard createConfiguredPeerConnection(callId: "", video: video, iceServers: iceServers),
              let pc = peerConnection else {
            return ""
        }
        let mandatory = ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": video ? "true" : "false"]
        let offerConstraints = RTCMediaConstraints(mandatoryConstraints: mandatory, optionalConstraints: nil)
        guard let offer = await withCheckedContinuation({ (cont: CheckedContinuation<RTCSessionDescription?, Never>) in
            pc.offer(for: offerConstraints) { sdp, _ in cont.resume(returning: sdp) }
        }) else {
            return ""
        }
        let normalized = Self.normalizeSdpCrlf(offer.sdp)
        guard !normalized.isEmpty else { return "" }
        let desc = RTCSessionDescription(type: .offer, sdp: normalized)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.setLocalDescription(desc) { _ in cont.resume() }
        }
        return normalized
        #else
        _ = video
        _ = iceServers
        return ""
        #endif
    }

    private func bootstrapWebRTC(for session: StaffVoipCallSession) async {
        startSignalPolling(callId: session.callId)
        armIceRestartWatchdog()
        let iceServers = await fetchTurnCredentialsFast()

        #if canImport(WebRTC)
        guard createConfiguredPeerConnection(callId: session.callId, video: session.video, iceServers: iceServers),
              let pc = peerConnection else {
            return
        }

        if session.isCaller {
            let mandatory = ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": session.video ? "true" : "false"]
            let offerConstraints = RTCMediaConstraints(mandatoryConstraints: mandatory, optionalConstraints: nil)
            if let offer = await withCheckedContinuation({ (cont: CheckedContinuation<RTCSessionDescription?, Never>) in
                pc.offer(for: offerConstraints) { sdp, _ in cont.resume(returning: sdp) }
            }) {
                let normalized = Self.normalizeSdpCrlf(offer.sdp)
                let desc = RTCSessionDescription(type: .offer, sdp: normalized)
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    pc.setLocalDescription(desc) { _ in cont.resume() }
                }
                await postSignal(callId: session.callId, type: "offer", sdp: normalized)
            }
        } else if let bufferedOffer = pendingOfferSdp, !bufferedOffer.isEmpty {
            pendingOfferSdp = nil
            await applyRemoteOfferAndSendAnswer(bufferedOffer, callId: session.callId)
        }
        #else
        _ = iceServers
        #endif
    }

    private func ensureLocalVideoTrackIfNeeded() {
        #if canImport(WebRTC)
        guard let pc = peerConnection else { return }
        if let existing = localVideoTrack {
            existing.isEnabled = cameraOn && !isOnHold
            return
        }
        let videoSource = Self.rtcFactory.videoSource()
        let capturer = RTCCameraVideoCapturer(delegate: videoSource)
        let videoTrack = Self.rtcFactory.videoTrack(with: videoSource, trackId: "ARDAMSv0")
        videoTrack.isEnabled = cameraOn && !isOnHold
        videoCapturer = capturer
        localVideoTrack = videoTrack
        pc.add(videoTrack, streamIds: ["ARDAMS"])
        startCamera(capturer: capturer, front: isFrontCamera)
        #endif
    }

    private func applyRemoteOfferAndSendAnswer(_ offerSdp: String, callId: String) async {
        let normalizedOffer = Self.normalizeSdpCrlf(offerSdp)
        #if canImport(WebRTC)
        guard let pc = peerConnection else {
            pendingOfferSdp = normalizedOffer
            return
        }
        if pc.signalingState == .haveLocalOffer {
            let rollbackDesc = RTCSessionDescription(type: .rollback, sdp: "")
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                pc.setLocalDescription(rollbackDesc) { _ in cont.resume() }
            }
        }
        let remoteDesc = RTCSessionDescription(type: .offer, sdp: normalizedOffer)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.setRemoteDescription(remoteDesc) { _ in cont.resume() }
        }
        hasRemoteDescriptionSet = true
        await flushPendingCandidates()

        let offerHasVideo = normalizedOffer.contains("m=video")
        if offerHasVideo {
            remoteVideoEnabled = true
            if var current = activeCall, !current.video {
                current.video = true
                activeCall = current
            }
            configureAudioSession(isVideo: true, activateImmediately: true)
        }
        let isVid = offerHasVideo || (activeCall?.video ?? false) || cameraOn
        let mandatory = ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": isVid ? "true" : "false"]
        let constraints = RTCMediaConstraints(mandatoryConstraints: mandatory, optionalConstraints: nil)
        guard let answer = await withCheckedContinuation({ (cont: CheckedContinuation<RTCSessionDescription?, Never>) in
            pc.answer(for: constraints) { sdp, _ in cont.resume(returning: sdp) }
        }) else { return }

        let normalizedAnswer = Self.normalizeSdpCrlf(answer.sdp)
        let localDesc = RTCSessionDescription(type: .answer, sdp: normalizedAnswer)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.setLocalDescription(localDesc) { _ in cont.resume() }
        }
        await postSignal(callId: callId, type: "answer", sdp: normalizedAnswer)
        if pc.iceConnectionState == .connected || pc.iceConnectionState == .completed {
            handleIceState("connected")
        }
        #else
        _ = callId
        handleIceState("connected")
        #endif
    }

    private func applyRemoteAnswer(_ answerSdp: String) async {
        let normalizedAnswer = Self.normalizeSdpCrlf(answerSdp)
        #if canImport(WebRTC)
        guard let pc = peerConnection, pc.signalingState == .haveLocalOffer else { return }
        let remoteDesc = RTCSessionDescription(type: .answer, sdp: normalizedAnswer)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.setRemoteDescription(remoteDesc) { _ in cont.resume() }
        }
        hasRemoteDescriptionSet = true
        await flushPendingCandidates()
        #else
        _ = normalizedAnswer
        #endif
    }

    private func applyRemoteCandidate(_ dict: [String: Any]) async {
        if !hasRemoteDescriptionSet {
            pendingRemoteCandidates.append(dict)
            return
        }
        #if canImport(WebRTC)
        guard let pc = peerConnection,
              let sdp = dict["candidate"] as? String,
              !sdp.isEmpty else { return }
        let mid = dict["sdpMid"] as? String
        let idx = (dict["sdpMLineIndex"] as? Int) ?? 0
        let cand = RTCIceCandidate(sdp: sdp, sdpMLineIndex: Int32(idx), sdpMid: mid)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.add(cand) { _ in cont.resume() }
        }
        #endif
    }

    private func flushPendingCandidates() async {
        let queued = pendingRemoteCandidates
        pendingRemoteCandidates.removeAll()
        for item in queued {
            await applyRemoteCandidate(item)
        }
    }

    private func flushPendingLocalCandidates(callId: String) async {
        guard !callId.isEmpty, !callId.hasPrefix("pending_") else { return }
        let queued = pendingLocalCandidates
        pendingLocalCandidates.removeAll()
        for cand in queued {
            await postSignal(callId: callId, type: "ice", candidate: cand)
        }
    }

    private func syncLocalMediaTracks() {
        #if canImport(WebRTC)
        localAudioTrack?.isEnabled = !isMuted && !isOnHold
        localVideoTrack?.isEnabled = cameraOn && !isOnHold
        #endif
    }

    private func flipCamera(toFront: Bool) {
        #if canImport(WebRTC)
        guard let capturer = videoCapturer else { return }
        startCamera(capturer: capturer, front: toFront)
        #endif
    }

    #if canImport(WebRTC)
    private func startCamera(capturer: RTCCameraVideoCapturer, front: Bool) {
        let pos: AVCaptureDevice.Position = front ? .front : .back
        let devices = RTCCameraVideoCapturer.captureDevices()
        guard let device = devices.first(where: { $0.position == pos }) ?? devices.first else { return }
        let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
        let format = formats.first(where: {
            let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            return d.width == 1280 && d.height == 720
        }) ?? formats.last
        guard let chosen = format else { return }
        let fps = chosen.videoSupportedFrameRateRanges.map { Int($0.maxFrameRate) }.max() ?? 30
        capturer.startCapture(with: device, format: chosen, fps: min(fps, 30))
    }

    fileprivate func attachRemoteTrack(_ track: RTCMediaStreamTrack?) {
        guard let track else { return }
        if let audio = track as? RTCAudioTrack {
            audio.isEnabled = true
        } else if let video = track as? RTCVideoTrack {
            video.isEnabled = true
            remoteVideoTrack = video
            remoteVideoEnabled = true
            if var current = activeCall, !current.video {
                current.video = true
                activeCall = current
            }
        }
    }
    #endif

    /// Posts ICE candidate strictly using `type: "ice"` (buffers early pre-start candidates until `callId` is assigned).
    fileprivate func handleLocalCandidate(callId: String, sdp: String, sdpMid: String?, sdpMLineIndex: Int32) {
        let cand: [String: Any] = [
            "candidate": sdp,
            "sdpMid": sdpMid ?? "0",
            "sdpMLineIndex": Int(sdpMLineIndex)
        ]
        let resolvedId = (!callId.isEmpty && !callId.hasPrefix("pending_"))
            ? callId
            : ((activeCall?.callId.hasPrefix("pending_") == false) ? (activeCall?.callId ?? "") : "")

        guard !resolvedId.isEmpty else {
            pendingLocalCandidates.append(cand)
            return
        }
        Task {
            await postSignal(callId: resolvedId, type: "ice", candidate: cand)
        }
    }

    fileprivate func handleIceState(_ state: String) {
        guard !isShowingTerminalStatus, activeCall != nil else { return }

        if state == "connecting",
           activeCall?.isCaller == true,
           (connectionState == "calling" || connectionState == "ringing") {
            // Preserve "Calling…" / "Ringing…" until callee answers or ICE reaches `.connected`/`.completed`
            return
        }

        connectionState = state
        if state == "connected" {
            StaffCallRingtonePlayer.shared.stop()
            iceWatchdogTask?.cancel()
            iceWatchdogTask = nil
            iceRestartCount = 0
            startCallDurationTimerIfNeeded()
            if let uuid = currentCallUUID {
                provider.reportOutgoingCall(with: uuid, connectedAt: Date())
            }
        } else if state == "reconnecting" {
            armIceRestartWatchdog()
        } else if state == "ended" && iceRestartCount >= 2 {
            endActiveOrIncomingCall()
        }
    }

    // MARK: - Payload Helpers

    nonisolated fileprivate static func readString(_ dict: [AnyHashable: Any], keys: [String], fallback: String = "") -> String {
        for k in keys {
            if let s = dict[k] as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty && t.lowercased() != "null" { return t }
            }
            if let n = dict[k] as? NSNumber { return n.stringValue }
        }
        if let nested = dict["data"] as? [AnyHashable: Any] {
            return readString(nested, keys: keys, fallback: fallback)
        }
        return fallback
    }

    nonisolated fileprivate static func readBool(_ dict: [AnyHashable: Any], keys: [String]) -> Bool {
        for k in keys {
            if let b = dict[k] as? Bool { return b }
            if let n = dict[k] as? NSNumber { return n.intValue != 0 }
            if let s = dict[k] as? String {
                let l = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                if ["1", "true", "yes", "video"].contains(l) { return true }
                if ["0", "false", "no", "audio"].contains(l) { return false }
            }
        }
        if let nested = dict["data"] as? [AnyHashable: Any] {
            return readBool(nested, keys: keys)
        }
        return false
    }
}

// MARK: - PKPushRegistryDelegate (iOS 13+ Zero Early-Return Synchronous `reportNewIncomingCall`)

extension StaffVoipCallManager: PKPushRegistryDelegate {
    nonisolated func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        let token = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor [weak self] in
            guard let self, !token.isEmpty else { return }
            self.voipToken = token
            UserDefaults.standard.set(token, forKey: "staff_voip_push_token")
            await self.uploadVoipTokenToServer(token)
        }
    }

    nonisolated func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        guard type == .voIP else { return }
        Task { @MainActor [weak self] in
            self?.voipToken = ""
            UserDefaults.standard.removeObject(forKey: "staff_voip_push_token")
        }
    }

    nonisolated func pushRegistry(
        _ registry: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType,
        completion: @escaping () -> Void
    ) {
        let info = payload.dictionaryPayload
        let callId = Self.readString(info, keys: ["call_id", "incoming_call_id", "id"])
        let kind = Self.readString(info, keys: ["kind", "type", "action", "status"]).lowercased()
        let rawCaller = Self.readString(info, keys: ["caller_name", "peer_name", "name"], fallback: "Lipslay Caller")
        let callerName = rawCaller.lowercased() == "google" ? "Lipslay Caller" : rawCaller
        let chatUuid = Self.readString(info, keys: ["chat_uuid", "conversation_uuid", "uuid"])
        let convId = Int(Self.readString(info, keys: ["conversation_id", "chat_id"])) ?? 0
        let peerAvatar = Self.readString(info, keys: ["caller_avatar", "peer_avatar", "avatar"])
        let isVideo = Self.readBool(info, keys: ["video", "is_video"])
            || Self.readString(info, keys: ["call_type", "media_type"]).lowercased() == "video"
        let offerSdp = Self.readString(info, keys: ["sdp", "offer_sdp"])

        let endKinds: Set<String> = [
            "call_ended", "call_cancelled", "call_declined", "call_rejected",
            "hangup", "end", "ended", "cancel", "cancelled", "missed"
        ]
        let isEndOrInvalid = (type != .voIP) || callId.isEmpty || endKinds.contains(kind)

        let reportedUUID = UUID()
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: callerName)
        update.localizedCallerName = callerName
        update.hasVideo = isVideo
        update.supportsHolding = true
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false

        // CRITICAL iOS 13+ PushKit Rule: ALWAYS invoke CXProvider.reportNewIncomingCall synchronously with ZERO early returns!
        provider.reportNewIncomingCall(with: reportedUUID, update: update) { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self else {
                    completion()
                    return
                }
                if isEndOrInvalid || error != nil {
                    self.provider.reportCall(with: reportedUUID, endedAt: Date(), reason: .remoteEnded)
                    let matchesCurrent = !callId.isEmpty && (self.activeCall?.callId == callId || self.incomingCall?.callId == callId)
                    if matchesCurrent {
                        if let existingUUID = self.currentCallUUID, existingUUID != reportedUUID {
                            self.provider.reportCall(with: existingUUID, endedAt: Date(), reason: .remoteEnded)
                        }
                        self.currentCallUUID = nil
                        self.tearDownSession()
                    }
                    completion()
                    return
                }

                self.configureAudioSession(isVideo: isVideo, activateImmediately: false)
                self.currentCallUUID = reportedUUID
                if !offerSdp.isEmpty {
                    self.pendingOfferSdp = Self.normalizeSdpCrlf(offerSdp)
                }
                let session = StaffVoipCallSession(
                    callId: callId,
                    chatUuid: chatUuid,
                    conversationId: convId,
                    peerName: callerName,
                    peerAvatar: peerAvatar,
                    video: isVideo,
                    isCaller: false
                )
                self.remoteVideoEnabled = isVideo
                self.incomingCall = session
                self.connectionState = "ringing"
                self.startSignalPolling(callId: callId)
                await self.postSignal(callId: callId, type: "ringing")
                completion()
            }
        }
    }
}

// MARK: - CXProviderDelegate

extension StaffVoipCallManager: CXProviderDelegate {
    nonisolated func providerDidReset(_ provider: CXProvider) {
        Task { @MainActor [weak self] in
            self?.currentCallUUID = nil
            self?.tearDownSession()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        Task { @MainActor [weak self] in
            self?.configureAudioSession(isVideo: action.isVideo, activateImmediately: false)
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        Task { @MainActor [weak self] in
            guard let self else {
                action.fulfill()
                return
            }
            let isVideo = self.incomingCall?.video ?? self.activeCall?.video ?? false
            self.configureAudioSession(isVideo: isVideo, activateImmediately: false)
            self.performAccept(fromCallKit: true)
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        Task { @MainActor [weak self] in
            self?.currentCallUUID = nil
            self?.performEnd(fromCallKit: true)
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        Task { @MainActor [weak self] in
            guard let self else {
                action.fulfill()
                return
            }
            self.suppressCallKitSync = true
            self.isMuted = action.isMuted
            self.suppressCallKitSync = false
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXSetHeldCallAction) {
        Task { @MainActor [weak self] in
            guard let self else {
                action.fulfill()
                return
            }
            self.isOnHold = action.isOnHold
            if let cid = self.activeCall?.callId, !cid.hasPrefix("pending_") {
                await self.postSignal(callId: cid, type: "hold_state", extra: ["on_hold": action.isOnHold, "hold": action.isOnHold])
            }
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        #if canImport(WebRTC)
        RTCAudioSession.sharedInstance().audioSessionDidActivate(audioSession)
        RTCAudioSession.sharedInstance().isAudioEnabled = true
        #endif
        Task { @MainActor [weak self] in
            guard let self else { return }
            let isVid = (self.activeCall?.video == true) || (self.incomingCall?.video == true) || self.cameraOn || self.remoteVideoEnabled
            if isVid {
                let outputs = audioSession.currentRoute.outputs
                let hasExternalHeadset = outputs.contains {
                    $0.portType == .bluetoothHFP || $0.portType == .bluetoothA2DP ||
                    $0.portType == .bluetoothLE || $0.portType == .headphones || $0.portType == .usbAudio
                }
                if !hasExternalHeadset {
                    try? audioSession.overrideOutputAudioPort(.speaker)
                }
            }
            self.refreshAudioRouteFromSystem()
        }
    }

    nonisolated func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        #if canImport(WebRTC)
        RTCAudioSession.sharedInstance().isAudioEnabled = false
        RTCAudioSession.sharedInstance().audioSessionDidDeactivate(audioSession)
        #endif
    }
}

// MARK: - Unified Plan RTCPeerConnectionDelegate (`peerConnection(_:didAdd rtpReceiver:streams:)`)

#if canImport(WebRTC)
private final class StaffWebRTCPeerDelegateProxy: NSObject, RTCPeerConnectionDelegate {
    private weak var owner: StaffVoipCallManager?
    private let lock = NSLock()
    private var currentCallId: String

    init(owner: StaffVoipCallManager, callId: String) {
        self.owner = owner
        self.currentCallId = callId
    }

    func updateCallId(_ newCallId: String) {
        lock.lock()
        currentCallId = newCallId
        lock.unlock()
    }

    private func resolvedCallId() -> String {
        lock.lock()
        defer { lock.unlock() }
        return currentCallId
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        let audioTracks = stream.audioTracks
        let videoTracks = stream.videoTracks
        Task { @MainActor [weak owner] in
            for t in audioTracks { owner?.attachRemoteTrack(t) }
            if let firstVideo = videoTracks.first { owner?.attachRemoteTrack(firstVideo) }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        let track = rtpReceiver.track
        Task { @MainActor [weak owner] in
            owner?.attachRemoteTrack(track)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) {
        let track = transceiver.receiver.track
        Task { @MainActor [weak owner] in
            owner?.attachRemoteTrack(track)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}

    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        let label: String
        switch newState {
        case .checking: label = "connecting"
        case .connected, .completed: label = "connected"
        case .disconnected: label = "reconnecting"
        case .failed: label = "reconnecting"
        case .closed: label = "ended"
        default: label = "connecting"
        }
        Task { @MainActor [weak owner] in
            owner?.handleIceState(label)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let sdp = candidate.sdp
        let mid = candidate.sdpMid
        let idx = candidate.sdpMLineIndex
        let cid = resolvedCallId()
        Task { @MainActor [weak owner] in
            owner?.handleLocalCandidate(callId: cid, sdp: sdp, sdpMid: mid, sdpMLineIndex: idx)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}
#endif

// MARK: - Full-Screen In-App VoIP Call Overlay (Video + Voice + `AVRoutePickerView` + Camera Flip/Toggle)

struct StaffVoipCallOverlayView: View {
    @ObservedObject var manager = StaffVoipCallManager.shared
    @State private var showRouteDialog = false

    var body: some View {
        if let incoming = manager.incomingCall {
            ZStack {
                LinearGradient(
                    colors: [Color(hex: 0x0B0F19), Color(hex: 0x31102F), Color.black],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                VStack(spacing: 22) {
                    Spacer()
                    Text(incoming.video ? "INCOMING LIPSLAY VIDEO CALL" : "INCOMING LIPSLAY VOICE CALL")
                        .font(.caption.weight(.heavy))
                        .tracking(1.2)
                        .foregroundStyle(StaffTheme.gold)

                    StaffAvatarView(url: incoming.peerAvatar, name: incoming.peerName, size: 104)
                        .overlay(Circle().stroke(StaffTheme.gold, lineWidth: 2.5))

                    Text(incoming.peerName)
                        .font(.title.weight(.heavy))
                        .foregroundStyle(.white)

                    Text("Encrypted VoIP Ringing…")
                        .font(.subheadline)
                        .foregroundStyle(StaffPalette.emerald)

                    Spacer()

                    HStack(spacing: 52) {
                        Button {
                            manager.endActiveOrIncomingCall()
                        } label: {
                            VStack(spacing: 8) {
                                Circle()
                                    .fill(StaffPalette.danger)
                                    .frame(width: 68, height: 68)
                                    .overlay(Image(systemName: "phone.down.fill").font(.title3.bold()).foregroundStyle(.white))
                                Text("Decline").font(.caption.weight(.bold)).foregroundStyle(.white)
                            }
                        }

                        Button {
                            manager.acceptIncomingCall()
                        } label: {
                            VStack(spacing: 8) {
                                Circle()
                                    .fill(StaffPalette.emerald)
                                    .frame(width: 68, height: 68)
                                    .overlay(
                                        Image(systemName: incoming.video ? "video.fill" : "phone.fill")
                                            .font(.title3.bold())
                                            .foregroundStyle(.white)
                                    )
                                Text("Accept").font(.caption.weight(.bold)).foregroundStyle(.white)
                            }
                        }
                    }
                    .padding(.bottom, 48)
                }
            }
        } else if let active = manager.activeCall, !manager.isMinimized {
            let isTerminalState = StaffVoipCallManager.terminalReasonLabels.contains(manager.connectionState)

            ZStack {
                Color(hex: 0x0B0F19).ignoresSafeArea()

                // Remote Video Full-Bleed Layer
                #if canImport(WebRTC)
                if (active.video || manager.remoteVideoEnabled), let remoteTrack = manager.remoteVideoTrack {
                    StaffWebRTCVideoRepresentable(track: remoteTrack, mirror: false, contentMode: .scaleAspectFill)
                        .ignoresSafeArea()
                }
                #endif

                LinearGradient(
                    colors: [Color.black.opacity(0.55), Color.clear, Color.black.opacity(0.72)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)

                VStack(spacing: 18) {
                    // Top Bar: Minimize + Encrypted Badge + AVRoutePickerView
                    HStack(spacing: 12) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                manager.isMinimized = true
                            }
                        } label: {
                            Label("Minimize", systemImage: "chevron.down")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color.white.opacity(0.16))
                                .clipShape(Capsule())
                        }

                        Spacer()

                        Label("E2E Encrypted", systemImage: "lock.shield.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(StaffPalette.emerald)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.45))
                            .clipShape(Capsule())

                        StaffAudioRoutePickerButton()
                            .frame(width: 36, height: 36)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Circle())
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)

                    Spacer()

                    #if canImport(WebRTC)
                    let showingRemoteVideo = (active.video || manager.remoteVideoEnabled) && manager.remoteVideoTrack != nil
                    #else
                    let showingRemoteVideo = false
                    #endif

                    if !showingRemoteVideo {
                        StaffAvatarView(url: active.peerAvatar, name: active.peerName, size: 96)
                            .overlay(Circle().stroke(isTerminalState ? StaffPalette.danger : StaffTheme.gold, lineWidth: 2))
                    }

                    VStack(spacing: 4) {
                        Text(active.peerName)
                            .font(.title2.weight(.heavy))
                            .foregroundStyle(.white)
                            .shadow(radius: 4)

                        let statusText: String = {
                            if isTerminalState {
                                return manager.connectionState
                            }
                            if manager.isOnHold { return "Call On Hold (Local)" }
                            if manager.remoteOnHold { return "Peer Placed Call On Hold" }
                            if manager.connectionState == "connected" {
                                return "Connected • \(manager.formattedDuration)"
                            }
                            if manager.connectionState == "calling" {
                                return "Calling…"
                            }
                            if manager.connectionState == "ringing" {
                                return "Ringing…"
                            }
                            return manager.connectionState.capitalized + "…"
                        }()

                        Text(statusText)
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(
                                isTerminalState
                                    ? StaffPalette.danger
                                    : (manager.connectionState == "connected" ? StaffPalette.emerald : StaffTheme.gold)
                            )
                            .shadow(radius: 3)
                    }

                    Spacer()

                    // Local Camera PiP Preview
                    #if canImport(WebRTC)
                    if manager.cameraOn, let localTrack = manager.localVideoTrack {
                        HStack {
                            Spacer()
                            StaffWebRTCVideoRepresentable(
                                track: localTrack,
                                mirror: manager.isFrontCamera,
                                contentMode: .scaleAspectFill
                            )
                            .frame(width: 108, height: 154)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(StaffTheme.gold, lineWidth: 1.5)
                            )
                            .shadow(radius: 8)
                            .onTapGesture {
                                manager.switchFrontRearCamera()
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                    #endif

                    // Video Camera Controls Row
                    HStack(spacing: 20) {
                        staffCallControl(
                            icon: manager.cameraOn ? "video.fill" : "video.slash.fill",
                            label: manager.cameraOn ? "Cam On" : "Cam Off",
                            active: manager.cameraOn
                        ) {
                            manager.toggleCamera()
                        }

                        if manager.cameraOn {
                            staffCallControl(
                                icon: "camera.rotate.fill",
                                label: manager.isFrontCamera ? "Front" : "Rear",
                                active: !manager.isFrontCamera
                            ) {
                                manager.switchFrontRearCamera()
                            }
                        }
                    }

                    // Primary Call Controls Row
                    HStack(spacing: 18) {
                        staffCallControl(
                            icon: manager.isMuted ? "mic.slash.fill" : "mic.fill",
                            label: manager.isMuted ? "Muted" : "Mute",
                            active: manager.isMuted
                        ) {
                            manager.isMuted.toggle()
                        }

                        staffCallControl(
                            icon: manager.isSpeaker ? "speaker.wave.3.fill" : "speaker.wave.2.fill",
                            label: manager.selectedAudioRoute,
                            active: manager.isSpeaker
                        ) {
                            showRouteDialog = true
                        }

                        staffCallControl(
                            icon: manager.isOnHold ? "play.fill" : "pause.fill",
                            label: manager.isOnHold ? "Resume" : "Hold",
                            active: manager.isOnHold
                        ) {
                            manager.toggleHold()
                        }

                        Button {
                            manager.endActiveOrIncomingCall()
                        } label: {
                            VStack(spacing: 5) {
                                Circle()
                                    .fill(StaffPalette.danger)
                                    .frame(width: 58, height: 58)
                                    .overlay(Image(systemName: "phone.down.fill").font(.title3.bold()).foregroundStyle(.white))
                                Text("End")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                    }
                    .padding(.bottom, 36)
                }
            }
            .confirmationDialog("Select Audio Output", isPresented: $showRouteDialog, titleVisibility: .visible) {
                ForEach(StaffVoipCallManager.audioRoutes, id: \.1) { title, route in
                    Button(title) {
                        manager.selectAudioRoute(route)
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func staffCallControl(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Circle()
                    .fill(active ? Color.white : Color.white.opacity(0.16))
                    .frame(width: 54, height: 54)
                    .overlay(Image(systemName: icon).font(.headline).foregroundStyle(active ? .black : .white))
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                    .frame(width: 66)
            }
        }
    }
}
