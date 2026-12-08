import SwiftUI
import UIKit
import Foundation
import Combine
import AVFoundation
import CoreMedia
import CryptoKit
import CallKit
import PushKit
#if canImport(WebRTC)
import WebRTC
#endif

// MARK: - Partner Hub VoIP ICE & Session Models (`LOCK-04` CoTURN 3479 / 8443 / 443 + LiveKit TCP/TLS 8443)

struct PartnerIceServer: Equatable, Sendable {
    let urls: String
    let username: String?
    let credential: String?

    static let canonicalTurnUrls: [String] = [
        "turns:turn.livekit.lipslay.ae:8443?transport=tcp",
        "turns:turn.livekit.lipslay.ae:8443?transport=udp",
        "turn:46.224.219.190:443?transport=udp",
        "turn:46.224.219.190:3479?transport=udp",
        "turn:46.224.219.190:3479?transport=tcp"
    ]

    static func defaultIceServers() -> [PartnerIceServer] {
        [
            PartnerIceServer(urls: "stun:stun.l.google.com:19302", username: nil, credential: nil),
            PartnerIceServer(urls: "stun:stun1.l.google.com:19302", username: nil, credential: nil),
            PartnerIceServer(urls: "stun:stun.cloudflare.com:3478", username: nil, credential: nil),
            PartnerIceServer(urls: "turns:turn.livekit.lipslay.ae:8443?transport=tcp", username: nil, credential: nil),
            PartnerIceServer(urls: "turns:turn.livekit.lipslay.ae:8443?transport=udp", username: nil, credential: nil),
            PartnerIceServer(urls: "turn:46.224.219.190:443?transport=udp", username: nil, credential: nil),
            PartnerIceServer(urls: "turn:46.224.219.190:3479?transport=udp", username: nil, credential: nil),
            PartnerIceServer(urls: "turn:46.224.219.190:3479?transport=tcp", username: nil, credential: nil)
        ]
    }

    static func extractIceHost(_ rawUri: String) -> String {
        var work = rawUri.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["turns://", "turn://", "stuns://", "stun://", "turns:", "turn:", "stuns:", "stun:"] {
            if work.hasPrefix(prefix) {
                work = String(work.dropFirst(prefix.count))
                break
            }
        }
        if let qIdx = work.firstIndex(of: "?") {
            work = String(work[..<qIdx])
        }
        if let slashIdx = work.firstIndex(of: "/") {
            work = String(work[..<slashIdx])
        }
        if let atIdx = work.lastIndex(of: "@") {
            work = String(work[work.index(after: atIdx)...])
        }
        if let colonIdx = work.firstIndex(of: ":") {
            work = String(work[..<colonIdx])
        }
        return work
    }

    /// Rejects Cloudflare-proxied apex/www `lipslay.ae` & `lipslay.com` TURN hosts while preserving `turn.livekit.lipslay.ae` and `46.224.219.190`.
    static func isBlockedIceServerUrl(_ rawUri: String) -> Bool {
        let lower = rawUri.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty || lower.contains("metered.ca") {
            return true
        }
        let host = extractIceHost(lower)
        if host == "lipslay.ae" || host == "www.lipslay.ae" || host == "lipslay.com" || host == "www.lipslay.com" {
            return true
        }
        return false
    }
}

struct PartnerVoipCallSession: Identifiable, Equatable, Sendable {
    var id: String { callId }
    let callId: String
    let chatUuid: String
    let numericConversationId: Int?
    let peerName: String
    let peerAvatar: String?
    var video: Bool
    let isCaller: Bool
}

// MARK: - Partner Hub CallKit + PushKit + AVAudioSession + LOCK-01/LOCK-02/LOCK-04/LOCK-125 WebRTC Manager

final class PartnerVoipCallManager: NSObject, ObservableObject, CXProviderDelegate, PKPushRegistryDelegate, @unchecked Sendable {
    static let shared = PartnerVoipCallManager()

    @Published var activeCall: PartnerVoipCallSession?
    @Published var incomingCall: PartnerVoipCallSession?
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
    @Published var isPeerOnHold: Bool = false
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
    @Published var isLowDataMode: Bool = false {
        didSet {
            guard oldValue != isLowDataMode else { return }
            applyBitrateProfile()
        }
    }
    @Published var selectedAudioRoute: String = "📱 Phone / Earpiece"
    @Published var connectionState: String = "idle"
    @Published var callDurationSeconds: Int = 0
    @Published var securityVerificationCode: String = ""
    @Published var callErrorMessage: String?

    static let audioRoutes: [(String, String)] = [
        ("🎧 Bluetooth", "Bluetooth"),
        ("🔌 Wired Headphones", "Wired Headphones"),
        ("🔊 Speaker", "Speaker"),
        ("📱 Phone / Earpiece", "Phone / Earpiece")
    ]

    private let provider: CXProvider
    private let callController = CXCallController()
    private let urlSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 18
        cfg.timeoutIntervalForResource = 35
        return URLSession(configuration: cfg)
    }()

    private var pushRegistry: PKPushRegistry?
    private(set) var voipToken: String?
    private var currentCallUUID: UUID?
    private var hasReportedCallKitConnected = false
    private var suppressCallKitSync = false

    private var incomingWatcherTask: Task<Void, Never>?
    private var signalPollTask: Task<Void, Never>?
    private var durationTimerTask: Task<Void, Never>?
    private var sessionRenewalTask: Task<Void, Never>?
    private var terminalDismissTask: Task<Void, Never>?
    private var iceDisconnectRestartTask: Task<Void, Never>?
    private var ringtonePlayer: AVAudioPlayer?
    private var bootstrappedCallId: String?
    private var sessionIceServers: [PartnerIceServer] = []
    private var recentlyHandledCallIds: [String: Date] = [:]
    private var signaledRingingIds: Set<String> = []
    private var processedSignalIds: Set<String> = []
    private var lastSignalCursor: String = "0"
    private var pendingRemoteCandidates: [[String: Any]] = []
    private var pendingLocalCandidates: [[String: Any]] = []
    private var hasRemoteDescriptionSet = false
    private var pendingOfferSdp: String?
    private var localNegotiatedSdp: String = ""
    private var remoteNegotiatedSdp: String = ""
    private var lastIceRestartAttemptAt: Date?
    private var routeObserver: NSObjectProtocol?
    private var soketiObserver: NSObjectProtocol?

    #if canImport(WebRTC)
    private static let rtcFactory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        let encoder = RTCDefaultVideoEncoderFactory()
        let decoder = RTCDefaultVideoDecoderFactory()
        return RTCPeerConnectionFactory(encoderFactory: encoder, decoderFactory: decoder)
    }()

    /// LOCK-02: Single active `RTCPeerConnection` per call session.
    private var peerConnection: RTCPeerConnection?
    private var peerDelegateProxy: PartnerWebRTCPeerDelegateProxy?
    private var localAudioTrack: RTCAudioTrack?
    @Published fileprivate(set) var localVideoTrack: RTCVideoTrack?
    @Published fileprivate(set) var remoteVideoTrack: RTCVideoTrack?
    @Published fileprivate(set) var isRemoteVideoEnabled: Bool = false
    private var videoCapturer: RTCCameraVideoCapturer?
    #endif

    private var isCallKitRestrictedRegion: Bool {
        let code = Locale.current.region?.identifier.uppercased() ?? ""
        return code == "CN" || code == "CHN"
    }

    var formattedDuration: String {
        let hrs = callDurationSeconds / 3600
        let mins = (callDurationSeconds % 3600) / 60
        let secs = callDurationSeconds % 60
        if hrs > 0 {
            return String(format: "%02d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }

    override init() {
        let config = CXProviderConfiguration()
        config.supportsVideo = true
        config.supportedHandleTypes = [.generic, .phoneNumber]
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.includesCallsInRecents = false
        provider = CXProvider(configuration: config)
        super.init()
        provider.setDelegate(self, queue: DispatchQueue.main)

        #if canImport(WebRTC)
        let rtcAudio = RTCAudioSession.sharedInstance()
        rtcAudio.lockForConfiguration()
        rtcAudio.useManualAudio = true
        rtcAudio.isAudioEnabled = false
        rtcAudio.unlockForConfiguration()
        #endif

        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            self?.refreshAudioRouteFromSystem()
        }

        soketiObserver = NotificationCenter.default.addObserver(
            forName: .partnerSoketiEventReceived,
            object: nil,
            queue: .main
        ) { [weak self] note in
            self?.handleSoketiNotification(note)
        }
    }

    deinit {
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
        }
        if let soketiObserver {
            NotificationCenter.default.removeObserver(soketiObserver)
        }
    }

    private func handleSoketiNotification(_ note: Notification) {
        let info = note.userInfo ?? [:]
        let eventName = ((info["event"] as? String) ?? "").lowercased()
        let channel = ((info["channel"] as? String) ?? "").lowercased()
        let looksLikeCallEvent = eventName.contains("call")
            || eventName.contains("signal")
            || eventName.contains("webrtc")
            || eventName.contains("rtc")
            || channel.contains("call")
            || info["call_id"] != nil
        guard looksLikeCallEvent else { return }

        Task { [weak self] in
            guard let self else { return }
            if let active = self.activeCall ?? self.incomingCall,
               !active.callId.isEmpty,
               !active.callId.hasPrefix("pending-") {
                await self.pollSignalsOnce(callId: active.callId, isOutgoing: active.isCaller)
            } else {
                await self.pollIncomingCallOnce()
            }
        }
    }

    // MARK: - PushKit & Foreground Incoming Watcher

    func registerPushKit() {
        guard pushRegistry == nil else {
            syncVoipTokenIfAuthenticated()
            return
        }
        let reg = PKPushRegistry(queue: DispatchQueue.main)
        reg.delegate = self
        reg.desiredPushTypes = [.voIP]
        pushRegistry = reg
    }

    func syncVoipTokenIfAuthenticated() {
        guard let token = voipToken, !token.isEmpty,
              let bearer = KeychainService.shared.readToken(), !bearer.isEmpty else {
            return
        }
        Task {
            _ = await self.requestJSON(method: "POST", path: "/api/device-token", body: [
                "device_token": token,
                "voip_token": token,
                "bundle_id": "com.lipslay.partnerhub.voip",
                "platform": "ios",
                "app_type": "Partner Hub VoIP",
                "device_type": "Partner Hub VoIP"
            ])
        }
    }

    func startIncomingCallWatcherIfNeeded() {
        registerPushKit()
        guard incomingWatcherTask == nil else { return }
        incomingWatcherTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let shouldContinue = await self.pollIncomingCallOnce()
                if !shouldContinue || Task.isCancelled {
                    break
                }
                try? await Task.sleep(nanoseconds: 3_500_000_000)
            }
        }
    }

    func stopIncomingCallWatcher() {
        incomingWatcherTask?.cancel()
        incomingWatcherTask = nil
    }

    @discardableResult
    private func pollIncomingCallOnce() async -> Bool {
        guard let token = KeychainService.shared.readToken(), !token.isEmpty else { return true }
        let isBusy = await MainActor.run {
            self.activeCall != nil || self.incomingCall != nil
        }
        guard !isBusy else { return true }

        let cutoff = Date().addingTimeInterval(-120)
        recentlyHandledCallIds = recentlyHandledCallIds.filter { $0.value > cutoff }

        let response = await requestJSONWithStatus(method: "GET", path: "/api/messenger/conversations/any/incoming-call")
        if response.statusCode == 401 {
            await MainActor.run {
                self.stopIncomingCallWatcher()
            }
            return false
        }
        guard let res = response.json else {
            return true
        }
        let dataObj = (res["data"] as? [String: Any]) ?? res
        let callObj = (dataObj["call"] as? [String: Any]) ?? (dataObj["incoming_call"] as? [String: Any]) ?? dataObj
        let callId = Self.dictString(callObj, keys: ["call_id", "id"])
        guard !callId.isEmpty else { return true }

        let status = Self.dictString(callObj, keys: ["status"]).lowercased()
        if ["ended", "declined", "rejected", "missed", "completed", "cancelled", "canceled"].contains(status) {
            return true
        }
        if recentlyHandledCallIds[callId] != nil {
            return true
        }

        let currentUserId = KeychainService.shared.readProfile()?.id ?? 0
        let callerObj = callObj["caller"] as? [String: Any]
        let callerId = Self.dictInt(callObj, keys: ["caller_id", "caller_user_id"]) != 0
            ? Self.dictInt(callObj, keys: ["caller_id", "caller_user_id"])
            : Self.dictInt(callerObj ?? [:], keys: ["id"])
        if currentUserId > 0 && callerId == currentUserId {
            return true
        }

        let parsedIce = Self.parseIceServers(from: res)
        if !parsedIce.isEmpty {
            sessionIceServers = Self.mergeIceServers(parsedIce, sessionIceServers)
        }

        let callerName = Self.dictString(
            callObj,
            keys: ["caller_name", "peer_name"],
            fallback: Self.dictString(callerObj ?? [:], keys: ["name"], fallback: "Lipslay Partner")
        )
        let rawAvatar = Self.dictString(
            callObj,
            keys: ["caller_avatar", "peer_avatar"],
            fallback: Self.dictString(callerObj ?? [:], keys: ["avatar", "avatar_url"])
        )
        let chatUuid = Self.dictString(callObj, keys: ["conversation_uuid", "chat_uuid", "conversation_id"], fallback: callId)
        let isVid = Self.dictBool(callObj, keys: ["video", "is_video"])
            || Self.dictString(callObj, keys: ["type", "call_type"]).lowercased() == "video"
        let offerSdp = Self.dictString(callObj, keys: ["sdp", "offer_sdp"])
        if !offerSdp.isEmpty {
            pendingOfferSdp = normalizeSdpCrlf(offerSdp)
        }

        if !signaledRingingIds.contains(callId) {
            signaledRingingIds.insert(callId)
            Task {
                await self.postSignal(callId: callId, type: "ringing")
            }
        }

        let session = PartnerVoipCallSession(
            callId: callId,
            chatUuid: chatUuid,
            numericConversationId: Int(chatUuid),
            peerName: callerName,
            peerAvatar: PartnerURLNormalizer.normalizeAssetURL(rawAvatar),
            video: isVid,
            isCaller: false
        )

        await MainActor.run {
            guard self.activeCall == nil, self.incomingCall?.callId != callId else { return }
            self.incomingCall = session
            self.connectionState = "ringing"
            self.startSignalPolling(callId: callId, isOutgoing: false)

            if !self.isCallKitRestrictedRegion && self.currentCallUUID == nil {
                let reportUUID = UUID()
                self.currentCallUUID = reportUUID
                self.hasReportedCallKitConnected = false
                let update = CXCallUpdate()
                update.remoteHandle = CXHandle(type: .generic, value: callerName)
                update.localizedCallerName = callerName
                update.hasVideo = isVid
                update.supportsHolding = true
                update.supportsGrouping = false
                update.supportsUngrouping = false
                update.supportsDTMF = false
                self.provider.reportNewIncomingCall(with: reportUUID, update: update) { [weak self] error in
                    guard let self else { return }
                    if error != nil {
                        self.currentCallUUID = nil
                        self.playSynthesizedTone(incoming: true)
                    }
                }
            } else if self.isCallKitRestrictedRegion || self.currentCallUUID == nil {
                self.playSynthesizedTone(incoming: true)
            }
        }
        return true
    }

    // MARK: - LOCK-01 Strict SDP CRLF Normalizer (`\r\n`) & Opus `useinbandfec=1;usedtx=1` Tuning

    static func normalizeSdpCrlf(_ sdp: String) -> String {
        let trimmed = sdp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let normalized = trimmed
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: "\r\n")
        let lines = normalized
            .components(separatedBy: "\r\n")
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return "" }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    func normalizeSdpCrlf(_ sdp: String) -> String {
        Self.normalizeSdpCrlf(sdp)
    }

    /// Tunes Opus audio fmtp parameters with `useinbandfec=1;usedtx=1` for resilient packet-loss concealment & bandwidth savings while strictly preserving `\r\n` CRLF (`LOCK-01`).
    static func tuneOpusSdp(_ rawSdp: String) -> String {
        let clean = normalizeSdpCrlf(rawSdp)
        guard !clean.isEmpty else { return "" }
        var lines = clean
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .filter { !$0.isEmpty }

        var opusPayloadTypes: [String] = []
        for line in lines {
            let lower = line.lowercased()
            if lower.hasPrefix("a=rtpmap:"), lower.contains("opus/48000") {
                let rest = line.dropFirst("a=rtpmap:".count)
                if let pt = rest.split(separator: " ").first.map(String.init), !pt.isEmpty, !opusPayloadTypes.contains(pt) {
                    opusPayloadTypes.append(pt)
                }
            }
        }

        for pt in opusPayloadTypes {
            let fmtpPrefix = "a=fmtp:\(pt) "
            if let existingIdx = lines.firstIndex(where: { $0.lowercased().hasPrefix(fmtpPrefix.lowercased()) }) {
                var line = lines[existingIdx]
                if line.lowercased().contains("useinbandfec=") {
                    line = line.replacingOccurrences(of: "useinbandfec=0", with: "useinbandfec=1", options: .caseInsensitive)
                } else {
                    line += ";useinbandfec=1"
                }
                if line.lowercased().contains("usedtx=") {
                    line = line.replacingOccurrences(of: "usedtx=0", with: "usedtx=1", options: .caseInsensitive)
                } else {
                    line += ";usedtx=1"
                }
                lines[existingIdx] = line
            } else if let rtpmapIdx = lines.firstIndex(where: { $0.lowercased().hasPrefix("a=rtpmap:\(pt) ".lowercased()) }) {
                lines.insert("a=fmtp:\(pt) minptime=10;useinbandfec=1;usedtx=1", at: rtpmapIdx + 1)
            }
        }

        return normalizeSdpCrlf(lines.joined(separator: "\r\n"))
    }

    // MARK: - Real DTLS-SRTP Fingerprint Verification (Zero Hardcoded Digits)

    private func refreshSecurityVerificationCode(callId: String) {
        let localFp = Self.extractDtlsFingerprint(from: localNegotiatedSdp)
        let remoteFp = Self.extractDtlsFingerprint(from: remoteNegotiatedSdp)
        guard !localFp.isEmpty, !remoteFp.isEmpty else {
            DispatchQueue.main.async {
                self.securityVerificationCode = ""
            }
            return
        }
        let ordered = [localFp, remoteFp].sorted()
        let material = "lipslay-dtls-v1|\(callId)|\(ordered[0])|\(ordered[1])"
        let digest = Array(SHA256.hash(data: Data(material.utf8)))
        var blocks: [String] = []
        for idx in 0..<4 {
            let offset = idx * 4
            let value = (UInt32(digest[offset]) << 24)
                | (UInt32(digest[offset + 1]) << 16)
                | (UInt32(digest[offset + 2]) << 8)
                | UInt32(digest[offset + 3])
            blocks.append(String(format: "%05d", value % 100_000))
        }
        let code = blocks.joined(separator: " • ")
        DispatchQueue.main.async {
            self.securityVerificationCode = code
        }
    }

    private static func extractDtlsFingerprint(from sdp: String) -> String {
        for rawLine in sdp.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.lowercased().hasPrefix("a=fingerprint:") {
                return String(line.dropFirst("a=fingerprint:".count)).uppercased()
            }
        }
        return ""
    }

    // MARK: - AVAudioSession & Audio Route Switching

    func configureAudioSession(isVideo: Bool, activateImmediately: Bool = true) {
        let session = AVAudioSession.sharedInstance()
        let mode: AVAudioSession.Mode = isVideo ? .videoChat : .voiceChat
        let options: AVAudioSession.CategoryOptions = isVideo
            ? [.allowBluetoothHFP, .defaultToSpeaker]
            : [.allowBluetoothHFP]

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
                let rtcAudio = RTCAudioSession.sharedInstance()
                rtcAudio.lockForConfiguration()
                rtcAudio.isAudioEnabled = true
                rtcAudio.unlockForConfiguration()
                #endif
            }
            if isVideo {
                try? session.overrideOutputAudioPort(.speaker)
                DispatchQueue.main.async {
                    self.isSpeaker = true
                    self.selectedAudioRoute = "🔊 Speaker"
                }
            } else {
                try? session.overrideOutputAudioPort(.none)
                refreshAudioRouteFromSystem()
            }
        } catch {
            // Non-fatal on Simulator
        }
    }

    func deactivateAudioSession() {
        #if canImport(WebRTC)
        let rtcAudio = RTCAudioSession.sharedInstance()
        rtcAudio.lockForConfiguration()
        rtcAudio.isAudioEnabled = false
        rtcAudio.unlockForConfiguration()
        #endif
        let session = AVAudioSession.sharedInstance()
        try? session.overrideOutputAudioPort(.none)
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    func selectAudioRoute(_ route: String) {
        let session = AVAudioSession.sharedInstance()
        if route.localizedCaseInsensitiveContains("speaker") {
            isSpeaker = true
            selectedAudioRoute = "🔊 Speaker"
            try? session.overrideOutputAudioPort(.speaker)
            return
        }
        isSpeaker = false
        try? session.overrideOutputAudioPort(.none)

        let inputs = session.availableInputs ?? []
        if route.localizedCaseInsensitiveContains("bluetooth") {
            selectedAudioRoute = "🎧 Bluetooth"
            if let bt = inputs.first(where: {
                $0.portType == .bluetoothHFP || $0.portType == .bluetoothLE || $0.portType == .bluetoothA2DP
            }) {
                try? session.setPreferredInput(bt)
            }
        } else if route.localizedCaseInsensitiveContains("wired") {
            selectedAudioRoute = "🔌 Wired Headphones"
            if let wired = inputs.first(where: { $0.portType == .headsetMic || $0.portType == .usbAudio }) {
                try? session.setPreferredInput(wired)
            }
        } else {
            selectedAudioRoute = "📱 Phone / Earpiece"
            if let mic = inputs.first(where: { $0.portType == .builtInMic }) {
                try? session.setPreferredInput(mic)
            }
        }
    }

    private func refreshAudioRouteFromSystem() {
        guard let output = AVAudioSession.sharedInstance().currentRoute.outputs.first else { return }
        DispatchQueue.main.async {
            switch output.portType {
            case .builtInSpeaker:
                self.isSpeaker = true
                self.selectedAudioRoute = "🔊 Speaker"
            case .bluetoothHFP, .bluetoothA2DP, .bluetoothLE:
                self.isSpeaker = false
                self.selectedAudioRoute = "🎧 Bluetooth"
            case .headphones, .usbAudio:
                self.isSpeaker = false
                self.selectedAudioRoute = "🔌 Wired Headphones"
            default:
                self.isSpeaker = false
                self.selectedAudioRoute = "📱 Phone / Earpiece"
            }
        }
    }

    // MARK: - Outgoing / Incoming / Accept / Reject / End Actions

    @MainActor
    @discardableResult
    func startOutgoingCall(conversation: MessengerConversation, video: Bool = false) async -> String? {
        terminalDismissTask?.cancel()
        terminalDismissTask = nil
        callErrorMessage = nil
        sessionIceServers = []
        pendingLocalCandidates.removeAll()
        hasReportedCallKitConnected = false

        let numId = PartnerURLNormalizer.extractNumericConversationId(
            explicitInt: conversation.numericId,
            stringCandidates: [conversation.id, conversation.uuid]
        )
        let cleanUuid = conversation.uuid.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetUuid = !cleanUuid.isEmpty ? cleanUuid : conversation.id
        let safePeer = conversation.peerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Lipslay Partner"
            : conversation.peerName

        // 0ms immediate UI transition to `"calling"` (`"Calling…"`)
        let provisionalId = "pending-\(UUID().uuidString)"
        let provisionalSession = PartnerVoipCallSession(
            callId: provisionalId,
            chatUuid: targetUuid,
            numericConversationId: numId,
            peerName: safePeer,
            peerAvatar: conversation.peerAvatar,
            video: video,
            isCaller: true
        )

        stopRingtone()
        isMinimized = false
        isPeerOnHold = false
        cameraOn = video
        isFrontCamera = true
        incomingCall = nil
        activeCall = provisionalSession
        connectionState = "calling"
        callDurationSeconds = 0
        securityVerificationCode = ""

        configureAudioSession(isVideo: video, activateImmediately: isCallKitRestrictedRegion)

        // Pre-generate CRLF-normalized `offer_sdp` on the single `RTCPeerConnection` (`LOCK-01` + `LOCK-02`)
        let pregeneratedOfferSdp = await prepareCallerPeerConnectionAndCreateOffer(
            video: video,
            provisionalCallId: provisionalId
        )

        // Ensure caller did not hang up while preparing local tracks/offer
        guard activeCall?.callId == provisionalId else {
            return nil
        }

        var startPayload: [String: Any] = [
            "uuid": targetUuid,
            "conversation_uuid": targetUuid,
            "type": video ? "video" : "audio",
            "video": video
        ]
        if let numId, numId > 0 {
            startPayload["conversation_id"] = numId
        }
        if let peerUid = conversation.peerUserId, peerUid > 0 {
            startPayload["peer_user_id"] = peerUid
            startPayload["recipient_id"] = peerUid
        }
        if !pregeneratedOfferSdp.isEmpty {
            startPayload["offer_sdp"] = pregeneratedOfferSdp
            startPayload["sdp"] = pregeneratedOfferSdp
        }

        var resolvedCallId = ""
        var initialCalleeRinging = false
        var usedFallbackStartRoute = false
        let primaryCallPath = video ? "/api/v1/messenger/video-calls" : "/api/v1/messenger/calls"

        if let resV1 = await requestJSON(method: "POST", path: primaryCallPath, body: startPayload) {
            resolvedCallId = Self.extractCallId(from: resV1)
            initialCalleeRinging = Self.extractCalleeRinging(from: resV1)
            let startIce = Self.parseIceServers(from: resV1)
            if !startIce.isEmpty {
                sessionIceServers = Self.mergeIceServers(startIce, sessionIceServers)
            }
        }
        if resolvedCallId.isEmpty,
           let resFallback = await requestJSON(method: "POST", path: "/api/messenger/calls/start", body: startPayload) {
            resolvedCallId = Self.extractCallId(from: resFallback)
            initialCalleeRinging = Self.extractCalleeRinging(from: resFallback)
            usedFallbackStartRoute = true
            let startIce = Self.parseIceServers(from: resFallback)
            if !startIce.isEmpty {
                sessionIceServers = Self.mergeIceServers(startIce, sessionIceServers)
            }
        }
        if resolvedCallId.isEmpty {
            let chatConvRef: String = {
                if let numId, numId > 0 { return "\(numId)" }
                return targetUuid
            }()
            if !chatConvRef.isEmpty,
               let res2 = await requestJSON(method: "POST", path: "/api/v1/chat/conversations/\(chatConvRef)/call", body: startPayload) {
                resolvedCallId = Self.extractCallId(from: res2)
                initialCalleeRinging = Self.extractCalleeRinging(from: res2)
                usedFallbackStartRoute = true
                let startIce = Self.parseIceServers(from: res2)
                if !startIce.isEmpty {
                    sessionIceServers = Self.mergeIceServers(startIce, sessionIceServers)
                }
            }
        }

        guard activeCall?.callId == provisionalId else {
            return nil
        }

        guard !resolvedCallId.isEmpty else {
            callErrorMessage = "Unable to start \(video ? "video" : "voice") call right now."
            tearDownSession()
            return nil
        }

        let session = PartnerVoipCallSession(
            callId: resolvedCallId,
            chatUuid: targetUuid,
            numericConversationId: numId,
            peerName: safePeer,
            peerAvatar: conversation.peerAvatar,
            video: video,
            isCaller: true
        )

        bootstrappedCallId = resolvedCallId
        #if canImport(WebRTC)
        peerDelegateProxy?.callId = resolvedCallId
        #endif
        refreshSecurityVerificationCode(callId: resolvedCallId)

        activeCall = session
        if initialCalleeRinging && connectionState == "calling" {
            connectionState = "ringing"
            if isCallKitRestrictedRegion {
                playSynthesizedTone(incoming: false)
            }
        }

        if !isCallKitRestrictedRegion {
            let uuid = UUID()
            currentCallUUID = uuid
            let handle = CXHandle(type: .generic, value: safePeer)
            let startAction = CXStartCallAction(call: uuid, handle: handle)
            startAction.isVideo = video
            let startTransaction = CXTransaction(action: startAction)
            Task { @MainActor [weak self] in
                do {
                    try await self?.callController.request(startTransaction)
                    self?.provider.reportOutgoingCall(with: uuid, startedConnectingAt: Date())
                } catch {
                    // CallKit transaction error handled silently; WebRTC signaling continues
                }
            }
        }

        if usedFallbackStartRoute && !pregeneratedOfferSdp.isEmpty {
            await postSignal(callId: resolvedCallId, type: "offer", sdp: pregeneratedOfferSdp)
        }
        await flushPendingLocalCandidates(callId: resolvedCallId)
        startSignalPolling(callId: resolvedCallId, isOutgoing: true)
        return resolvedCallId
    }

    func acceptIncomingCall() {
        performAccept(fromCallKit: false)
    }

    private func performAccept(fromCallKit: Bool) {
        guard let session = incomingCall else { return }
        terminalDismissTask?.cancel()
        terminalDismissTask = nil
        stopRingtone()
        recentlyHandledCallIds[session.callId] = Date()

        if !fromCallKit, let uuid = currentCallUUID {
            let answer = CXAnswerCallAction(call: uuid)
            callController.request(CXTransaction(action: answer)) { _ in }
            return
        }

        configureAudioSession(isVideo: session.video, activateImmediately: currentCallUUID == nil)
        Task {
            if let acceptRes = await self.requestJSON(method: "POST", path: "/api/messenger/calls/\(session.callId)/accept", body: [:]) {
                let acceptIce = Self.parseIceServers(from: acceptRes)
                if !acceptIce.isEmpty {
                    self.sessionIceServers = Self.mergeIceServers(acceptIce, self.sessionIceServers)
                }
                if (self.pendingOfferSdp ?? "").isEmpty {
                    let dataNode = (acceptRes["data"] as? [String: Any]) ?? acceptRes
                    let callNode = (dataNode["call"] as? [String: Any]) ?? dataNode
                    let serverOffer = Self.dictString(callNode, keys: ["offer_sdp", "sdp"], fallback: Self.dictString(dataNode, keys: ["offer_sdp", "sdp"]))
                    if !serverOffer.isEmpty {
                        self.pendingOfferSdp = self.normalizeSdpCrlf(serverOffer)
                    }
                }
            }
            await MainActor.run {
                self.isPeerOnHold = false
                self.cameraOn = session.video
                self.incomingCall = nil
                self.activeCall = session
                self.isMinimized = false
                self.connectionState = "connecting"
                self.callDurationSeconds = 0
            }
            await self.bootstrapWebRTC(for: session)
        }
    }

    func rejectIncomingCall() {
        stopRingtone()
        let session = incomingCall ?? activeCall
        if let cid = session?.callId, !cid.isEmpty, !cid.hasPrefix("pending-") {
            recentlyHandledCallIds[cid] = Date()
            Task {
                await self.postSignal(callId: cid, type: "declined")
                _ = await self.requestJSON(method: "POST", path: "/api/messenger/calls/\(cid)/end", body: [
                    "reason": "declined",
                    "status": "declined"
                ])
            }
        }
        if let uuid = currentCallUUID {
            currentCallUUID = nil
            let endAction = CXEndCallAction(call: uuid)
            callController.request(CXTransaction(action: endAction)) { _ in }
        }
        tearDownSession()
    }

    func toggleMute() {
        isMuted.toggle()
    }

    func toggleHold() {
        guard let session = activeCall else { return }
        isOnHold.toggle()
        let holdState = isOnHold
        if let uuid = currentCallUUID {
            let holdAction = CXSetHeldCallAction(call: uuid, onHold: holdState)
            callController.request(CXTransaction(action: holdAction)) { _ in }
        }
        if !session.callId.hasPrefix("pending-") {
            Task {
                await self.postSignal(
                    callId: session.callId,
                    type: "hold_state",
                    payload: ["held": holdState, "on_hold": holdState]
                )
            }
        }
    }

    func toggleVideo() {
        cameraOn.toggle()
        let enabledNow = cameraOn

        #if canImport(WebRTC)
        if enabledNow, localVideoTrack == nil, let pc = peerConnection {
            let videoSource = Self.rtcFactory.videoSource()
            let capturer = RTCCameraVideoCapturer(delegate: videoSource)
            let track = Self.rtcFactory.videoTrack(with: videoSource, trackId: "ARDAMSv0")
            track.isEnabled = !isOnHold
            videoCapturer = capturer
            localVideoTrack = track
            pc.add(track, streamIds: ["ARDAMS"])
            applyBitrateProfile()
            startCamera(capturer: capturer, front: isFrontCamera)
        } else if !enabledNow {
            videoCapturer?.stopCapture()
        } else if enabledNow, let capturer = videoCapturer {
            startCamera(capturer: capturer, front: isFrontCamera)
        }
        #endif

        if var current = activeCall, enabledNow && !current.video {
            current.video = true
            activeCall = current
        }

        if enabledNow {
            let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
            let hasExternalRoute = outputs.contains { out in
                switch out.portType {
                case .bluetoothHFP, .bluetoothA2DP, .bluetoothLE, .headphones, .usbAudio:
                    return true
                default:
                    return false
                }
            }
            if !hasExternalRoute {
                try? AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
                isSpeaker = true
                selectedAudioRoute = "🔊 Speaker"
            } else {
                refreshAudioRouteFromSystem()
            }
        }

        guard let call = activeCall, !call.callId.isEmpty, !call.callId.hasPrefix("pending-") else { return }
        let callId = call.callId
        Task {
            await self.postSignal(
                callId: callId,
                type: "video_state",
                payload: ["video_enabled": enabledNow, "enabled": enabledNow]
            )
            await self.renegotiateLocalOffer(callId: callId, iceRestart: false)
        }
    }

    func flipCamera() {
        isFrontCamera.toggle()
    }

    func toggleLowDataMode() {
        isLowDataMode.toggle()
    }

    func endActiveOrIncomingCall() {
        performEnd(fromCallKit: false)
    }

    private func performEnd(fromCallKit: Bool) {
        terminalDismissTask?.cancel()
        terminalDismissTask = nil
        stopRingtone()
        let session = activeCall ?? incomingCall
        if let cid = session?.callId, !cid.isEmpty, !cid.hasPrefix("pending-") {
            recentlyHandledCallIds[cid] = Date()
            Task {
                await self.postSignal(callId: cid, type: "hangup")
                _ = await self.requestJSON(method: "POST", path: "/api/messenger/calls/\(cid)/end", body: [:])
            }
        }
        if !fromCallKit, let uuid = currentCallUUID {
            currentCallUUID = nil
            let endAction = CXEndCallAction(call: uuid)
            callController.request(CXTransaction(action: endAction)) { _ in }
        } else {
            currentCallUUID = nil
        }
        tearDownSession()
    }

    private func startDurationTimerIfNeeded() {
        guard durationTimerTask == nil else { return }
        durationTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else { break }
                await MainActor.run {
                    if self.activeCall != nil && self.connectionState == "connected" && !self.isOnHold {
                        self.callDurationSeconds += 1
                    }
                }
            }
        }
    }

    private func startSessionRenewalTimerIfNeeded(callId: String) {
        guard !callId.isEmpty, !callId.hasPrefix("pending-") else { return }
        guard sessionRenewalTask == nil else { return }
        sessionRenewalTask = Task { [weak self] in
            while !Task.isCancelled {
                // Renew WebRTC call session & TURN credentials every 25 minutes (`1500s`)
                try? await Task.sleep(nanoseconds: 1_500_000_000_000)
                guard !Task.isCancelled, let self else { break }
                let stillActive = await MainActor.run {
                    self.activeCall?.callId == callId && self.connectionState == "connected"
                }
                guard stillActive else { break }
                if let res = await self.requestJSON(
                    method: "POST",
                    path: "/api/v1/calls/\(callId)/renew-session",
                    body: ["call_id": callId]
                ) {
                    let renewedIce = Self.parseIceServers(from: res)
                    if !renewedIce.isEmpty {
                        self.sessionIceServers = Self.mergeIceServers(renewedIce, self.sessionIceServers)
                    }
                }
            }
        }
    }

    private func presentTerminalStateAndTearDown(
        callId: String,
        terminalState: String,
        callKitReason: CXCallEndedReason
    ) async {
        stopRingtone()
        signalPollTask?.cancel()
        signalPollTask = nil
        durationTimerTask?.cancel()
        durationTimerTask = nil
        sessionRenewalTask?.cancel()
        sessionRenewalTask = nil
        iceDisconnectRestartTask?.cancel()
        iceDisconnectRestartTask = nil

        if !callId.isEmpty && !callId.hasPrefix("pending-") {
            recentlyHandledCallIds[callId] = Date()
        }
        if let uuid = currentCallUUID {
            currentCallUUID = nil
            provider.reportCall(with: uuid, endedAt: Date(), reason: callKitReason)
        }

        let hasVisibleSession = await MainActor.run { () -> Bool in
            if self.activeCall == nil, let inc = self.incomingCall {
                self.activeCall = inc
            }
            self.incomingCall = nil
            guard self.activeCall != nil else { return false }
            self.isMinimized = false
            self.connectionState = terminalState
            return true
        }

        guard hasVisibleSession else {
            tearDownSession()
            return
        }

        terminalDismissTask?.cancel()
        terminalDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            guard !Task.isCancelled, let self else { return }
            self.tearDownSession()
        }
    }

    private func tearDownSession() {
        terminalDismissTask?.cancel()
        terminalDismissTask = nil
        stopRingtone()
        signalPollTask?.cancel()
        signalPollTask = nil
        durationTimerTask?.cancel()
        durationTimerTask = nil
        sessionRenewalTask?.cancel()
        sessionRenewalTask = nil
        iceDisconnectRestartTask?.cancel()
        iceDisconnectRestartTask = nil
        bootstrappedCallId = nil
        hasReportedCallKitConnected = false
        sessionIceServers = []
        processedSignalIds.removeAll()
        lastSignalCursor = "0"
        pendingRemoteCandidates.removeAll()
        pendingLocalCandidates.removeAll()
        hasRemoteDescriptionSet = false
        pendingOfferSdp = nil
        localNegotiatedSdp = ""
        remoteNegotiatedSdp = ""
        lastIceRestartAttemptAt = nil

        #if canImport(WebRTC)
        videoCapturer?.stopCapture()
        videoCapturer = nil
        localAudioTrack = nil
        localVideoTrack = nil
        remoteVideoTrack = nil
        isRemoteVideoEnabled = false
        peerConnection?.delegate = nil
        peerConnection?.close()
        peerConnection = nil
        peerDelegateProxy = nil
        #endif

        deactivateAudioSession()

        DispatchQueue.main.async {
            self.activeCall = nil
            self.incomingCall = nil
            self.isMinimized = false
            self.suppressCallKitSync = true
            self.isMuted = false
            self.suppressCallKitSync = false
            self.isSpeaker = false
            self.isOnHold = false
            self.isPeerOnHold = false
            self.cameraOn = false
            self.isFrontCamera = true
            self.isLowDataMode = false
            self.selectedAudioRoute = "📱 Phone / Earpiece"
            self.connectionState = "idle"
            self.callDurationSeconds = 0
            self.securityVerificationCode = ""
        }
    }

    // MARK: - PKPushRegistryDelegate (iOS 13+ Zero-Crash CallKit Reporting Law)

    func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        let token = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        voipToken = token
        syncVoipTokenIfAuthenticated()
    }

    func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        if type == .voIP { voipToken = nil }
    }

    func pushRegistry(
        _ registry: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType,
        completion: @escaping () -> Void
    ) {
        guard type == .voIP else {
            completion()
            return
        }

        let info = payload.dictionaryPayload
        let callId = Self.anyDictString(info, keys: ["call_id", "incoming_call_id", "id"])
        let kind = Self.anyDictString(info, keys: ["kind", "type", "action"]).lowercased()
        let callerName = Self.anyDictString(info, keys: ["caller_name", "peer_name", "name"], fallback: "Lipslay Partner")
        let chatUuid = Self.anyDictString(info, keys: ["chat_uuid", "conversation_uuid", "uuid"])
        let rawAvatar = Self.anyDictString(info, keys: ["caller_avatar", "peer_avatar", "avatar"])
        let isVideo = Self.anyDictBool(info, keys: ["video", "is_video"])
            || Self.anyDictString(info, keys: ["call_type", "type"]).lowercased() == "video"
        let offerSdp = Self.anyDictString(info, keys: ["sdp", "offer_sdp"])

        let isEndSignal = [
            "call_ended", "call_cancelled", "call_declined", "call_rejected",
            "hangup", "end", "ended", "cancel", "cancelled"
        ].contains(kind)
        let shouldTerminateImmediately = isEndSignal || callId.isEmpty

        if !shouldTerminateImmediately {
            if !offerSdp.isEmpty {
                pendingOfferSdp = normalizeSdpCrlf(offerSdp)
            }
            if let stringKeyedInfo = info as? [String: Any] {
                let pushIce = Self.parseIceServers(from: stringKeyedInfo)
                if !pushIce.isEmpty {
                    sessionIceServers = Self.mergeIceServers(pushIce, sessionIceServers)
                }
            }
            configureAudioSession(isVideo: isVideo, activateImmediately: false)
        }

        let previousUUID = currentCallUUID
        let reportUUID = UUID()
        if !shouldTerminateImmediately {
            currentCallUUID = reportUUID
            hasReportedCallKitConnected = false
        }

        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: callerName)
        update.localizedCallerName = callerName
        update.hasVideo = shouldTerminateImmediately ? false : isVideo
        update.supportsHolding = true
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false

        // iOS 13+ MANDATORY LAW: ALWAYS call `provider.reportNewIncomingCall` synchronously before `completion()`
        // on EVERY PushKit `.voIP` push (including `call_ended`/`hangup`, empty `callId`, or restricted regions)
        // so the system never terminates the app or revokes the VoIP push token.
        provider.reportNewIncomingCall(with: reportUUID, update: update) { [weak self] error in
            guard let self else {
                completion()
                return
            }

            if shouldTerminateImmediately {
                if !callId.isEmpty {
                    self.recentlyHandledCallIds[callId] = Date()
                }
                if let existingUUID = previousUUID {
                    self.provider.reportCall(with: existingUUID, endedAt: Date(), reason: .remoteEnded)
                }
                self.provider.reportCall(with: reportUUID, endedAt: Date(), reason: .remoteEnded)
                self.currentCallUUID = nil
                self.tearDownSession()
                completion()
                return
            }

            let session = PartnerVoipCallSession(
                callId: callId,
                chatUuid: chatUuid.isEmpty ? callId : chatUuid,
                numericConversationId: Int(chatUuid),
                peerName: callerName,
                peerAvatar: PartnerURLNormalizer.normalizeAssetURL(rawAvatar),
                video: isVideo,
                isCaller: false
            )

            if !self.signaledRingingIds.contains(callId) {
                self.signaledRingingIds.insert(callId)
                Task {
                    await self.postSignal(callId: callId, type: "ringing")
                }
            }

            if error == nil {
                if self.isCallKitRestrictedRegion {
                    self.provider.reportCall(with: reportUUID, endedAt: Date(), reason: .answeredElsewhere)
                    self.currentCallUUID = nil
                    self.incomingCall = session
                    self.connectionState = "ringing"
                    self.playSynthesizedTone(incoming: true)
                    self.startSignalPolling(callId: callId, isOutgoing: false)
                } else {
                    self.incomingCall = session
                    self.connectionState = "ringing"
                    self.startSignalPolling(callId: callId, isOutgoing: false)
                }
            } else {
                self.currentCallUUID = nil
                if self.isCallKitRestrictedRegion {
                    self.incomingCall = session
                    self.connectionState = "ringing"
                    self.playSynthesizedTone(incoming: true)
                    self.startSignalPolling(callId: callId, isOutgoing: false)
                }
            }
            completion()
        }
    }

    // MARK: - CXProviderDelegate

    func providerDidReset(_ provider: CXProvider) {
        currentCallUUID = nil
        tearDownSession()
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        configureAudioSession(isVideo: action.isVideo, activateImmediately: false)
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        let isVideo = incomingCall?.video ?? activeCall?.video ?? false
        configureAudioSession(isVideo: isVideo, activateImmediately: false)
        performAccept(fromCallKit: true)
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        currentCallUUID = nil
        performEnd(fromCallKit: true)
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        suppressCallKitSync = true
        isMuted = action.isMuted
        suppressCallKitSync = false
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXSetHeldCallAction) {
        isOnHold = action.isOnHold
        let heldNow = action.isOnHold
        if let cid = activeCall?.callId, !cid.isEmpty, !cid.hasPrefix("pending-") {
            Task {
                await self.postSignal(
                    callId: cid,
                    type: "hold_state",
                    payload: ["held": heldNow, "on_hold": heldNow]
                )
            }
        }
        action.fulfill()
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        #if canImport(WebRTC)
        let rtcAudio = RTCAudioSession.sharedInstance()
        rtcAudio.lockForConfiguration()
        rtcAudio.useManualAudio = true
        rtcAudio.unlockForConfiguration()
        rtcAudio.audioSessionDidActivate(audioSession)
        rtcAudio.lockForConfiguration()
        rtcAudio.isAudioEnabled = true
        rtcAudio.unlockForConfiguration()
        #endif
        refreshAudioRouteFromSystem()
    }

    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        #if canImport(WebRTC)
        let rtcAudio = RTCAudioSession.sharedInstance()
        rtcAudio.lockForConfiguration()
        rtcAudio.isAudioEnabled = false
        rtcAudio.unlockForConfiguration()
        rtcAudio.audioSessionDidDeactivate(audioSession)
        #endif
    }

    // MARK: - CoTURN (`LOCK-04`) & Signal Transport (`LOCK-05`)

    static func parseIceServers(from dict: [String: Any]) -> [PartnerIceServer] {
        let dataNode = (dict["data"] as? [String: Any]) ?? dict
        let callNode = (dataNode["call"] as? [String: Any])
        let policyNode = (dataNode["rtc_policy"] as? [String: Any]) ?? (dict["rtc_policy"] as? [String: Any])

        let candidateLists: [[[String: Any]]?] = [
            dataNode["ice_servers"] as? [[String: Any]],
            dict["ice_servers"] as? [[String: Any]],
            callNode?["ice_servers"] as? [[String: Any]],
            policyNode?["ice_servers"] as? [[String: Any]],
            dataNode["servers"] as? [[String: Any]],
            dataNode["turn_servers"] as? [[String: Any]]
        ]

        let rawList = candidateLists.compactMap { $0 }.first(where: { !$0.isEmpty }) ?? []
        var parsed: [PartnerIceServer] = []

        for item in rawList {
            let userRaw = dictString(item, keys: ["username"])
            let user = userRaw.isEmpty ? nil : userRaw
            let credRaw = dictString(item, keys: ["credential", "password"])
            let cred = credRaw.isEmpty ? nil : credRaw

            if let urlsArr = (item["urls"] as? [Any]) ?? (item["uris"] as? [Any]) {
                for rawUrl in urlsArr {
                    if let s = rawUrl as? String {
                        let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !PartnerIceServer.isBlockedIceServerUrl(clean) {
                            parsed.append(PartnerIceServer(urls: clean, username: user, credential: cred))
                        }
                    }
                }
            } else {
                let singleUrl = dictString(item, keys: ["urls", "url"]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !PartnerIceServer.isBlockedIceServerUrl(singleUrl) {
                    parsed.append(PartnerIceServer(urls: singleUrl, username: user, credential: cred))
                }
            }
        }

        let topUser = dictString(dataNode, keys: ["username"], fallback: dictString(dict, keys: ["username"]))
        let topCred = dictString(
            dataNode,
            keys: ["credential", "password"],
            fallback: dictString(dict, keys: ["credential", "password"])
        )
        if parsed.isEmpty && !topUser.isEmpty && !topCred.isEmpty {
            for turnUrl in PartnerIceServer.canonicalTurnUrls {
                parsed.append(PartnerIceServer(urls: turnUrl, username: topUser, credential: topCred))
            }
        }

        // If TURN HMAC credentials exist on any server entry, enrich LiveKit & CoTURN 46.224.219.190 relay URLs with the same HMAC credentials
        if let credServer = parsed.first(where: { ($0.username ?? "").isEmpty == false && ($0.credential ?? "").isEmpty == false }),
           let hmacUser = credServer.username,
           let hmacCred = credServer.credential {
            for turnUrl in PartnerIceServer.canonicalTurnUrls {
                if !parsed.contains(where: { $0.urls.caseInsensitiveCompare(turnUrl) == .orderedSame }) {
                    parsed.append(PartnerIceServer(urls: turnUrl, username: hmacUser, credential: hmacCred))
                }
            }
        }

        return parsed
    }

    static func mergeIceServers(_ primary: [PartnerIceServer], _ secondary: [PartnerIceServer]) -> [PartnerIceServer] {
        var byUrl: [String: PartnerIceServer] = [:]
        var orderedKeys: [String] = []

        for entry in (primary + secondary) {
            let cleanUrl = entry.urls.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !PartnerIceServer.isBlockedIceServerUrl(cleanUrl) else {
                continue
            }
            let key = cleanUrl.lowercased()
            if let existing = byUrl[key] {
                let existingHasAuth = !(existing.username ?? "").isEmpty && !(existing.credential ?? "").isEmpty
                let incomingHasAuth = !(entry.username ?? "").isEmpty && !(entry.credential ?? "").isEmpty
                if !existingHasAuth && incomingHasAuth {
                    byUrl[key] = PartnerIceServer(urls: cleanUrl, username: entry.username, credential: entry.credential)
                }
            } else {
                byUrl[key] = PartnerIceServer(urls: cleanUrl, username: entry.username, credential: entry.credential)
                orderedKeys.append(key)
            }
        }

        return orderedKeys.compactMap { byUrl[$0] }
    }

    func fetchTurnCredentials() async -> [PartnerIceServer] {
        var fetched: [PartnerIceServer] = []

        if let res = await requestJSON(method: "GET", path: "/api/v1/rtc/calls/ice-servers") {
            fetched = Self.parseIceServers(from: res)
        }
        if fetched.isEmpty, let fallbackRes = await requestJSON(method: "GET", path: "/api/messenger/calls/live-policy") {
            fetched = Self.parseIceServers(from: fallbackRes)
        }
        if fetched.isEmpty, let v1FallbackRes = await requestJSON(method: "GET", path: "/api/v1/rtc/calls/live-policy") {
            fetched = Self.parseIceServers(from: v1FallbackRes)
        }

        let combined = Self.mergeIceServers(
            Self.mergeIceServers(sessionIceServers, fetched),
            PartnerIceServer.defaultIceServers()
        )
        return combined.isEmpty ? PartnerIceServer.defaultIceServers() : combined
    }

    func postSignal(
        callId: String,
        type: String,
        sdp: String? = nil,
        candidate: [String: Any]? = nil,
        payload: [String: Any]? = nil
    ) async {
        guard !callId.isEmpty, !callId.hasPrefix("pending-") else { return }
        var body: [String: Any] = ["type": type]
        if let payload {
            for (key, val) in payload where key != "type" {
                body[key] = val
            }
            body["payload"] = payload
        }
        if let sdp, !sdp.isEmpty {
            let normalized = normalizeSdpCrlf(sdp)
            body["sdp"] = normalized
            if var nested = body["payload"] as? [String: Any] {
                nested["sdp"] = normalized
                body["payload"] = nested
            }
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
        if await requestJSON(method: "POST", path: "/api/messenger/calls/\(callId)/signal", body: body) == nil {
            _ = await requestJSON(method: "POST", path: "/api/v1/calls/\(callId)/signal", body: body)
        }
    }

    private func startSignalPolling(callId: String, isOutgoing: Bool) {
        signalPollTask?.cancel()
        guard !callId.isEmpty, !callId.hasPrefix("pending-") else { return }
        signalPollTask = Task { [weak self] in
            let startedAt = Date()
            while !Task.isCancelled {
                guard let self else { break }
                let snapshot = await MainActor.run { () -> (matches: Bool, connected: Bool) in
                    let currentId = self.activeCall?.callId ?? self.incomingCall?.callId
                    return (currentId == callId, self.connectionState == "connected" || self.callDurationSeconds > 0)
                }
                guard snapshot.matches else { break }

                if !snapshot.connected && Date().timeIntervalSince(startedAt) >= 45 {
                    if isOutgoing {
                        _ = await self.requestJSON(method: "POST", path: "/api/messenger/calls/\(callId)/end", body: [
                            "reason": "timeout",
                            "status": "missed"
                        ])
                    }
                    await self.presentTerminalStateAndTearDown(
                        callId: callId,
                        terminalState: "no_answer",
                        callKitReason: .unanswered
                    )
                    break
                }

                await self.pollSignalsOnce(callId: callId, isOutgoing: isOutgoing)
                try? await Task.sleep(nanoseconds: 1_100_000_000)
            }
        }
    }

    private func pollSignalsOnce(callId: String, isOutgoing: Bool) async {
        let isCalleeAwaitingOffer = !isOutgoing && !hasRemoteDescriptionSet
        let effectiveSince = isCalleeAwaitingOffer ? "0" : lastSignalCursor
        let encoded = effectiveSince.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? effectiveSince
        let primaryPath = effectiveSince != "0"
            ? "/api/messenger/calls/\(callId)/signals?since=\(encoded)"
            : "/api/messenger/calls/\(callId)/signals"
        let fallbackPath = effectiveSince != "0"
            ? "/api/v1/calls/\(callId)/signals?after=\(encoded)"
            : "/api/v1/calls/\(callId)/signals"

        let res: [String: Any]?
        if let p = await requestJSON(method: "GET", path: primaryPath) {
            res = p
        } else {
            res = await requestJSON(method: "GET", path: fallbackPath)
        }
        guard let res else { return }

        let payload = (res["data"] as? [String: Any]) ?? res
        let callObj = payload["call"] as? [String: Any]
        let status = Self.dictString(
            payload,
            keys: ["call_status", "status"],
            fallback: Self.dictString(callObj ?? [:], keys: ["status"])
        ).lowercased()

        let calleeRinging = Self.dictBool(
            payload,
            keys: ["callee_ringing", "is_ringing"],
            fallback: Self.dictBool(callObj ?? [:], keys: ["callee_ringing", "is_ringing"])
        ) || status == "ringing"

        if isOutgoing && calleeRinging {
            await MainActor.run {
                if self.connectionState == "calling" {
                    self.connectionState = "ringing"
                    if self.isCallKitRestrictedRegion {
                        self.playSynthesizedTone(incoming: false)
                    }
                }
            }
        }

        if ["declined", "rejected"].contains(status) {
            await presentTerminalStateAndTearDown(
                callId: callId,
                terminalState: "declined",
                callKitReason: .remoteEnded
            )
            return
        }
        if ["missed", "timeout", "no_answer", "unanswered"].contains(status) {
            await presentTerminalStateAndTearDown(
                callId: callId,
                terminalState: "no_answer",
                callKitReason: .unanswered
            )
            return
        }
        if ["busy", "line_busy"].contains(status) {
            await presentTerminalStateAndTearDown(
                callId: callId,
                terminalState: "busy",
                callKitReason: .unanswered
            )
            return
        }
        if ["ended", "cancelled", "canceled", "completed"].contains(status) {
            recentlyHandledCallIds[callId] = Date()
            if let uuid = currentCallUUID {
                currentCallUUID = nil
                provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
            }
            tearDownSession()
            return
        }

        let topOfferSdp = Self.dictString(
            payload,
            keys: ["offer_sdp"],
            fallback: Self.dictString(callObj ?? [:], keys: ["offer_sdp", "sdp"], fallback: Self.dictString(res, keys: ["offer_sdp"]))
        )
        if !isOutgoing && !hasRemoteDescriptionSet && !topOfferSdp.isEmpty {
            let cleanTopOffer = normalizeSdpCrlf(topOfferSdp)
            if !cleanTopOffer.isEmpty {
                if cleanTopOffer.lowercased().contains("m=video") {
                    await MainActor.run {
                        if var current = self.activeCall, !current.video {
                            current.video = true
                            self.activeCall = current
                        }
                    }
                }
                let isActive = await MainActor.run { self.activeCall?.callId == callId }
                if isActive {
                    await applyRemoteOfferAndSendAnswer(cleanTopOffer, callId: callId)
                } else {
                    pendingOfferSdp = cleanTopOffer
                }
            }
        }

        let topAnswerSdp = Self.dictString(
            payload,
            keys: ["answer_sdp"],
            fallback: Self.dictString(callObj ?? [:], keys: ["answer_sdp"], fallback: Self.dictString(res, keys: ["answer_sdp"]))
        )
        if isOutgoing && !hasRemoteDescriptionSet && !topAnswerSdp.isEmpty {
            let cleanTopAnswer = normalizeSdpCrlf(topAnswerSdp)
            if !cleanTopAnswer.isEmpty {
                stopRingtone()
                await applyRemoteAnswer(cleanTopAnswer, callId: callId)
                await MainActor.run {
                    if self.connectionState == "calling" || self.connectionState == "ringing" {
                        self.connectionState = "connecting"
                    }
                }
            }
        }

        let nextCursor = Self.dictString(payload, keys: ["next_since", "last_id"])

        let signals: [[String: Any]] = {
            if let s = payload["signals"] as? [[String: Any]], !s.isEmpty { return s }
            if let i = payload["items"] as? [[String: Any]], !i.isEmpty { return i }
            if let d = res["data"] as? [[String: Any]], !d.isEmpty { return d }
            return []
        }()

        let myId = KeychainService.shared.readProfile()?.id ?? 0

        for sig in signals {
            let sid = Self.dictString(sig, keys: ["id", "seq"])

            let payloadObj = (sig["payload"] as? [String: Any]) ?? sig
            let sigType = Self.dictString(sig, keys: ["type", "event"], fallback: Self.dictString(payloadObj, keys: ["type"])).lowercased()
            let sdpHash = Self.dictString(payloadObj, keys: ["sdp"], fallback: Self.dictString(sig, keys: ["sdp"])).hashValue
            let batchCount = ((payloadObj["candidate"] as? [String: Any])?["batch"] as? [[String: Any]])?.count
                ?? ((payloadObj["candidate"] as? [String: Any])?["candidates"] as? [[String: Any]])?.count
                ?? (payloadObj["batch"] as? [[String: Any]])?.count
                ?? (payloadObj["candidates"] as? [[String: Any]])?.count
                ?? 0
            let candHash = "\(Self.dictString(payloadObj, keys: ["sdp_candidate"]))_\(batchCount)".hashValue
            let holdVal = Self.dictString(payloadObj, keys: ["held", "on_hold"], fallback: Self.dictString(sig, keys: ["on_hold", "held"]))
            let dedupeKey = !sid.isEmpty
                ? "\(sigType)_\(sid)"
                : "\(sigType)_\(Self.dictString(sig, keys: ["created_at"]))_\(sdpHash)_\(candHash)_\(holdVal)"
            if processedSignalIds.contains(dedupeKey) {
                if !sid.isEmpty && hasRemoteDescriptionSet { lastSignalCursor = sid }
                continue
            }
            processedSignalIds.insert(dedupeKey)

            let senderId = Self.dictInt(sig, keys: ["from_user_id", "sender_id", "user_id"])
            if myId > 0 && senderId == myId {
                if !sid.isEmpty && hasRemoteDescriptionSet { lastSignalCursor = sid }
                continue
            }

            switch sigType {
            case "offer", "renegotiate":
                let cleanOffer = normalizeSdpCrlf(Self.dictString(payloadObj, keys: ["sdp"], fallback: Self.dictString(sig, keys: ["sdp"])))
                if cleanOffer.isEmpty {
                    if sigType == "renegotiate", isOutgoing {
                        await performIceRestart(callId: callId)
                    }
                    if !sid.isEmpty && hasRemoteDescriptionSet { lastSignalCursor = sid }
                    continue
                }
                if sigType == "offer" && hasRemoteDescriptionSet && cleanOffer == remoteNegotiatedSdp {
                    if !sid.isEmpty { lastSignalCursor = sid }
                    continue
                }
                if cleanOffer.lowercased().contains("m=video") {
                    await MainActor.run {
                        if var current = self.activeCall, !current.video {
                            current.video = true
                            self.activeCall = current
                        }
                    }
                }
                let isActive = await MainActor.run { self.activeCall?.callId == callId }
                if isActive {
                    await applyRemoteOfferAndSendAnswer(cleanOffer, callId: callId)
                } else {
                    pendingOfferSdp = cleanOffer
                }

            case "ice_restart_request":
                await performIceRestart(callId: callId)

            case "answer":
                let cleanAnswer = normalizeSdpCrlf(Self.dictString(payloadObj, keys: ["sdp"], fallback: Self.dictString(sig, keys: ["sdp"])))
                guard !cleanAnswer.isEmpty else {
                    if !sid.isEmpty && hasRemoteDescriptionSet { lastSignalCursor = sid }
                    continue
                }
                stopRingtone()
                await applyRemoteAnswer(cleanAnswer, callId: callId)
                // LOCK-125 Rule 7: Wait strictly for `RTCIceConnectionState` `.connected` / `.completed`
                await MainActor.run {
                    if self.connectionState == "calling" || self.connectionState == "ringing" {
                        self.connectionState = "connecting"
                    }
                }

            case "ice", "candidate", "ice-candidate", "ice_candidate":
                let candDict = payloadObj["candidate"] as? [String: Any]
                let sigCandDict = sig["candidate"] as? [String: Any]
                let batchArray: [[String: Any]]? =
                    (candDict?["batch"] as? [[String: Any]])
                    ?? (candDict?["candidates"] as? [[String: Any]])
                    ?? (sigCandDict?["batch"] as? [[String: Any]])
                    ?? (sigCandDict?["candidates"] as? [[String: Any]])
                    ?? (payloadObj["batch"] as? [[String: Any]])
                    ?? (payloadObj["candidates"] as? [[String: Any]])
                    ?? (sig["batch"] as? [[String: Any]])
                    ?? (sig["candidates"] as? [[String: Any]])

                if let batchArray, !batchArray.isEmpty {
                    for item in batchArray {
                        let cSdp = Self.dictString(item, keys: ["candidate", "sdp_candidate", "sdp"])
                        guard !cSdp.isEmpty else { continue }
                        let cMid = Self.dictString(item, keys: ["sdpMid", "sdp_mid"], fallback: "0")
                        let cIdx = Self.dictInt(item, keys: ["sdpMLineIndex", "sdp_m_line_index"])
                        await applyRemoteCandidate([
                            "candidate": cSdp,
                            "sdpMid": cMid,
                            "sdpMLineIndex": cIdx
                        ])
                    }
                } else {
                    let cObj = candDict ?? sigCandDict ?? payloadObj
                    let cSdp = Self.dictString(cObj, keys: ["candidate", "sdp_candidate", "sdp"], fallback: Self.dictString(payloadObj, keys: ["sdp_candidate"]))
                    guard !cSdp.isEmpty else {
                        if !sid.isEmpty && hasRemoteDescriptionSet { lastSignalCursor = sid }
                        continue
                    }
                    let cMid = Self.dictString(cObj, keys: ["sdpMid", "sdp_mid"], fallback: Self.dictString(payloadObj, keys: ["sdpMid", "sdp_mid"], fallback: "0"))
                    let cIdx = Self.dictInt(cObj, keys: ["sdpMLineIndex", "sdp_m_line_index"], fallback: Self.dictInt(payloadObj, keys: ["sdpMLineIndex", "sdp_m_line_index"]))
                    await applyRemoteCandidate([
                        "candidate": cSdp,
                        "sdpMid": cMid,
                        "sdpMLineIndex": cIdx
                    ])
                }

            case "hold_state", "hold", "unhold":
                let remoteHeld: Bool
                if sigType == "hold" {
                    remoteHeld = true
                } else if sigType == "unhold" {
                    remoteHeld = false
                } else {
                    remoteHeld = Self.dictBool(
                        payloadObj,
                        keys: ["held", "on_hold"],
                        fallback: Self.dictBool(sig, keys: ["on_hold", "held"])
                    )
                }
                await MainActor.run {
                    self.isPeerOnHold = remoteHeld
                }

            case "video_state":
                let remoteVideoOn = Self.dictBool(
                    payloadObj,
                    keys: ["video_enabled", "enabled"],
                    fallback: Self.dictBool(sig, keys: ["video_enabled", "enabled"])
                )
                await MainActor.run {
                    self.isRemoteVideoEnabled = remoteVideoOn
                    #if canImport(WebRTC)
                    self.remoteVideoTrack?.isEnabled = remoteVideoOn
                    #endif
                    if var current = self.activeCall {
                        if remoteVideoOn {
                            current.video = true
                            self.activeCall = current
                        } else if !self.cameraOn {
                            current.video = false
                            self.activeCall = current
                        }
                    }
                }

            case "video_upgrade_request":
                await MainActor.run {
                    self.isRemoteVideoEnabled = true
                    if var current = self.activeCall, !current.video {
                        current.video = true
                        self.activeCall = current
                    }
                }
                let upgradeOffer = normalizeSdpCrlf(Self.dictString(payloadObj, keys: ["sdp"], fallback: Self.dictString(sig, keys: ["sdp"])))
                if !upgradeOffer.isEmpty {
                    let isActive = await MainActor.run { self.activeCall?.callId == callId }
                    if isActive {
                        await applyRemoteOfferAndSendAnswer(upgradeOffer, callId: callId)
                    } else {
                        pendingOfferSdp = upgradeOffer
                    }
                }
                let localCam = await MainActor.run { self.cameraOn }
                await postSignal(
                    callId: callId,
                    type: "video_upgrade_response",
                    payload: ["accepted": true, "video_enabled": localCam]
                )

            case "video_upgrade_response":
                let accepted = Self.dictBool(
                    payloadObj,
                    keys: ["accepted", "approved"],
                    fallback: Self.dictBool(sig, keys: ["accepted", "approved"], fallback: true)
                )
                let remoteVideoOn = Self.dictBool(
                    payloadObj,
                    keys: ["video_enabled", "enabled"],
                    fallback: Self.dictBool(sig, keys: ["video_enabled", "enabled"], fallback: accepted)
                )
                await MainActor.run {
                    self.isRemoteVideoEnabled = accepted && remoteVideoOn
                    if accepted, var current = self.activeCall, !current.video {
                        current.video = true
                        self.activeCall = current
                    }
                }
                let respAnswer = normalizeSdpCrlf(Self.dictString(payloadObj, keys: ["sdp"], fallback: Self.dictString(sig, keys: ["sdp"])))
                if !respAnswer.isEmpty {
                    await applyRemoteAnswer(respAnswer, callId: callId)
                }

            case "ringing":
                if isOutgoing {
                    await MainActor.run {
                        if self.connectionState == "calling" {
                            self.connectionState = "ringing"
                            if self.isCallKitRestrictedRegion {
                                self.playSynthesizedTone(incoming: false)
                            }
                        }
                    }
                }

            case "accepted", "answered":
                if isOutgoing {
                    stopRingtone()
                    await MainActor.run {
                        if self.connectionState == "calling" || self.connectionState == "ringing" {
                            self.connectionState = "connecting"
                        }
                    }
                }

            case "decline", "declined", "reject", "rejected":
                await presentTerminalStateAndTearDown(
                    callId: callId,
                    terminalState: "declined",
                    callKitReason: .remoteEnded
                )
                return

            case "missed", "timeout", "no_answer", "unanswered":
                await presentTerminalStateAndTearDown(
                    callId: callId,
                    terminalState: "no_answer",
                    callKitReason: .unanswered
                )
                return

            case "busy", "line_busy":
                await presentTerminalStateAndTearDown(
                    callId: callId,
                    terminalState: "busy",
                    callKitReason: .unanswered
                )
                return

            case "hangup", "end", "ended", "cancel", "cancelled":
                recentlyHandledCallIds[callId] = Date()
                if let uuid = currentCallUUID {
                    currentCallUUID = nil
                    provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
                }
                tearDownSession()
                return

            default:
                break
            }

            if !sid.isEmpty && hasRemoteDescriptionSet {
                lastSignalCursor = sid
            }
        }

        if !nextCursor.isEmpty && hasRemoteDescriptionSet {
            lastSignalCursor = nextCursor
        }
    }

    // MARK: - WebRTC PeerConnection (`LOCK-02` Single Instance + 1-Step Pre-Offer + Opus Tuning + `4.5s` ICE Auto-Restart)

    private func prepareCallerPeerConnectionAndCreateOffer(
        video: Bool,
        provisionalCallId: String
    ) async -> String {
        let iceServers = await fetchTurnCredentials()

        #if canImport(WebRTC)
        peerConnection?.delegate = nil
        peerConnection?.close()
        peerConnection = nil

        let rtcConfig = RTCConfiguration()
        rtcConfig.sdpSemantics = .unifiedPlan
        rtcConfig.continualGatheringPolicy = .gatherContinually
        rtcConfig.iceServers = iceServers.map {
            RTCIceServer(urlStrings: [$0.urls], username: $0.username, credential: $0.credential)
        }

        let constraints = RTCMediaConstraints(
            mandatoryConstraints: nil,
            optionalConstraints: ["DtlsSrtpKeyAgreement": "true"]
        )
        let proxy = PartnerWebRTCPeerDelegateProxy(owner: self, callId: provisionalCallId)
        guard let pc = Self.rtcFactory.peerConnection(with: rtcConfig, constraints: constraints, delegate: proxy) else {
            return ""
        }
        peerDelegateProxy = proxy
        peerConnection = pc
        bootstrappedCallId = provisionalCallId
        hasRemoteDescriptionSet = false

        let audioSource = Self.rtcFactory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
        let audioTrack = Self.rtcFactory.audioTrack(with: audioSource, trackId: "ARDAMSa0")
        let audioEnabled = await MainActor.run { !self.isMuted && !self.isOnHold }
        audioTrack.isEnabled = audioEnabled
        localAudioTrack = audioTrack
        pc.add(audioTrack, streamIds: ["ARDAMS"])

        if video {
            let videoSource = Self.rtcFactory.videoSource()
            let capturer = RTCCameraVideoCapturer(delegate: videoSource)
            let videoTrack = Self.rtcFactory.videoTrack(with: videoSource, trackId: "ARDAMSv0")
            let camState = await MainActor.run { () -> (enabled: Bool, front: Bool) in
                self.localVideoTrack = videoTrack
                return (self.cameraOn && !self.isOnHold, self.isFrontCamera)
            }
            videoTrack.isEnabled = camState.enabled
            videoCapturer = capturer
            pc.add(videoTrack, streamIds: ["ARDAMS"])
            startCamera(capturer: capturer, front: camState.front)
        }

        applyBitrateProfile()

        let mandatory = [
            "OfferToReceiveAudio": "true",
            "OfferToReceiveVideo": video ? "true" : "false"
        ]
        let offerConstraints = RTCMediaConstraints(mandatoryConstraints: mandatory, optionalConstraints: nil)
        guard let offer = await withCheckedContinuation({ (cont: CheckedContinuation<RTCSessionDescription?, Never>) in
            pc.offer(for: offerConstraints) { sdp, _ in cont.resume(returning: sdp) }
        }) else {
            return ""
        }

        let normalized = Self.tuneOpusSdp(offer.sdp)
        guard !normalized.isEmpty else { return "" }
        localNegotiatedSdp = normalized
        let desc = RTCSessionDescription(type: .offer, sdp: normalized)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.setLocalDescription(desc) { _ in cont.resume() }
        }
        return normalized
        #else
        _ = iceServers
        _ = video
        _ = provisionalCallId
        return ""
        #endif
    }

    private func bootstrapWebRTC(for session: PartnerVoipCallSession) async {
        #if canImport(WebRTC)
        if bootstrappedCallId == session.callId, peerConnection != nil {
            startSignalPolling(callId: session.callId, isOutgoing: session.isCaller)
            return
        }
        #endif
        bootstrappedCallId = session.callId
        startSignalPolling(callId: session.callId, isOutgoing: session.isCaller)
        let iceServers = await fetchTurnCredentials()

        #if canImport(WebRTC)
        peerConnection?.delegate = nil
        peerConnection?.close()
        peerConnection = nil

        let rtcConfig = RTCConfiguration()
        rtcConfig.sdpSemantics = .unifiedPlan
        rtcConfig.continualGatheringPolicy = .gatherContinually
        rtcConfig.iceServers = iceServers.map {
            RTCIceServer(urlStrings: [$0.urls], username: $0.username, credential: $0.credential)
        }

        let constraints = RTCMediaConstraints(
            mandatoryConstraints: nil,
            optionalConstraints: ["DtlsSrtpKeyAgreement": "true"]
        )
        let proxy = PartnerWebRTCPeerDelegateProxy(owner: self, callId: session.callId)
        guard let pc = Self.rtcFactory.peerConnection(with: rtcConfig, constraints: constraints, delegate: proxy) else {
            return
        }
        peerDelegateProxy = proxy
        peerConnection = pc
        hasRemoteDescriptionSet = false

        let audioSource = Self.rtcFactory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
        let audioTrack = Self.rtcFactory.audioTrack(with: audioSource, trackId: "ARDAMSa0")
        audioTrack.isEnabled = !isMuted && !isOnHold
        localAudioTrack = audioTrack
        pc.add(audioTrack, streamIds: ["ARDAMS"])

        if session.video {
            let videoSource = Self.rtcFactory.videoSource()
            let capturer = RTCCameraVideoCapturer(delegate: videoSource)
            let videoTrack = Self.rtcFactory.videoTrack(with: videoSource, trackId: "ARDAMSv0")
            videoTrack.isEnabled = cameraOn && !isOnHold
            videoCapturer = capturer
            await MainActor.run {
                self.localVideoTrack = videoTrack
            }
            pc.add(videoTrack, streamIds: ["ARDAMS"])
            startCamera(capturer: capturer, front: isFrontCamera)
        }

        applyBitrateProfile()

        if session.isCaller {
            let mandatory = [
                "OfferToReceiveAudio": "true",
                "OfferToReceiveVideo": session.video ? "true" : "false"
            ]
            let offerConstraints = RTCMediaConstraints(mandatoryConstraints: mandatory, optionalConstraints: nil)
            if let offer = await withCheckedContinuation({ (cont: CheckedContinuation<RTCSessionDescription?, Never>) in
                pc.offer(for: offerConstraints) { sdp, _ in cont.resume(returning: sdp) }
            }) {
                let normalized = Self.tuneOpusSdp(offer.sdp)
                localNegotiatedSdp = normalized
                refreshSecurityVerificationCode(callId: session.callId)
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

    private func renegotiateLocalOffer(callId: String, iceRestart: Bool) async {
        guard !callId.isEmpty, !callId.hasPrefix("pending-") else { return }
        #if canImport(WebRTC)
        guard let pc = peerConnection, pc.signalingState == .stable else { return }
        let wantsVideo = await MainActor.run {
            self.cameraOn
        }
        var mandatory: [String: String] = [
            "OfferToReceiveAudio": "true",
            "OfferToReceiveVideo": wantsVideo ? "true" : "false"
        ]
        if iceRestart {
            mandatory["IceRestart"] = "true"
        }
        let constraints = RTCMediaConstraints(mandatoryConstraints: mandatory, optionalConstraints: nil)
        guard let offer = await withCheckedContinuation({ (cont: CheckedContinuation<RTCSessionDescription?, Never>) in
            pc.offer(for: constraints) { sdp, _ in cont.resume(returning: sdp) }
        }) else {
            return
        }

        let normalized = Self.tuneOpusSdp(offer.sdp)
        guard !normalized.isEmpty else { return }
        localNegotiatedSdp = normalized
        refreshSecurityVerificationCode(callId: callId)
        let localDesc = RTCSessionDescription(type: .offer, sdp: normalized)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.setLocalDescription(localDesc) { _ in cont.resume() }
        }
        await postSignal(
            callId: callId,
            type: "renegotiate",
            sdp: normalized,
            payload: [
                "sdp": normalized,
                "renegotiation": true,
                "ice_restart": iceRestart
            ]
        )
        #else
        _ = iceRestart
        #endif
    }

    private func performIceRestart(callId: String) async {
        if let last = lastIceRestartAttemptAt, Date().timeIntervalSince(last) < 3.0 {
            return
        }
        lastIceRestartAttemptAt = Date()
        await renegotiateLocalOffer(callId: callId, iceRestart: true)
    }

    private func scheduleIceDisconnectAutoRestart(callId: String) {
        iceDisconnectRestartTask?.cancel()
        iceDisconnectRestartTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled, let self else { return }
            let shouldRestart = await MainActor.run { () -> Bool in
                guard self.activeCall?.callId == callId else { return false }
                #if canImport(WebRTC)
                guard let pc = self.peerConnection else { return false }
                return pc.iceConnectionState == .disconnected || pc.iceConnectionState == .failed
                #else
                return false
                #endif
            }
            if shouldRestart {
                await self.performIceRestart(callId: callId)
            }
        }
    }

    private func applyRemoteOfferAndSendAnswer(_ offerSdp: String, callId: String) async {
        let normalizedOffer = normalizeSdpCrlf(offerSdp)
        guard !normalizedOffer.isEmpty else { return }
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

        remoteNegotiatedSdp = normalizedOffer
        let remoteDesc = RTCSessionDescription(type: .offer, sdp: normalizedOffer)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.setRemoteDescription(remoteDesc) { _ in cont.resume() }
        }
        hasRemoteDescriptionSet = true
        await flushPendingCandidates()

        let offerHasVideo = normalizedOffer.lowercased().contains("m=video")
        let isVid = await MainActor.run { (self.activeCall?.video ?? false) || self.cameraOn || offerHasVideo }
        let mandatory = [
            "OfferToReceiveAudio": "true",
            "OfferToReceiveVideo": isVid ? "true" : "false"
        ]
        let constraints = RTCMediaConstraints(mandatoryConstraints: mandatory, optionalConstraints: nil)
        guard let answer = await withCheckedContinuation({ (cont: CheckedContinuation<RTCSessionDescription?, Never>) in
            pc.answer(for: constraints) { sdp, _ in cont.resume(returning: sdp) }
        }) else { return }

        let normalizedAnswer = Self.tuneOpusSdp(answer.sdp)
        localNegotiatedSdp = normalizedAnswer
        refreshSecurityVerificationCode(callId: callId)
        let localDesc = RTCSessionDescription(type: .answer, sdp: normalizedAnswer)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.setLocalDescription(localDesc) { _ in cont.resume() }
        }
        await postSignal(callId: callId, type: "answer", sdp: normalizedAnswer)
        stopRingtone()
        // LOCK-125 Rule 7: Wait strictly for `RTCIceConnectionState` `.connected` / `.completed`
        // before setting `connectionState = "connected"` or starting duration timer.
        await MainActor.run {
            if self.connectionState == "calling" || self.connectionState == "ringing" {
                self.connectionState = "connecting"
            }
        }
        #else
        _ = callId
        #endif
    }

    private func applyRemoteAnswer(_ answerSdp: String, callId: String) async {
        let normalizedAnswer = normalizeSdpCrlf(answerSdp)
        guard !normalizedAnswer.isEmpty else { return }
        #if canImport(WebRTC)
        guard let pc = peerConnection, pc.signalingState == .haveLocalOffer else { return }
        remoteNegotiatedSdp = normalizedAnswer
        refreshSecurityVerificationCode(callId: callId)
        let remoteDesc = RTCSessionDescription(type: .answer, sdp: normalizedAnswer)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.setRemoteDescription(remoteDesc) { _ in cont.resume() }
        }
        hasRemoteDescriptionSet = true
        await flushPendingCandidates()
        #else
        _ = callId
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
        guard !callId.isEmpty, !callId.hasPrefix("pending-") else { return }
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

    private func applyBitrateProfile() {
        #if canImport(WebRTC)
        guard let pc = peerConnection else { return }
        for sender in pc.senders {
            let params = sender.parameters
            for idx in params.encodings.indices {
                params.encodings[idx].maxBitrateBps = NSNumber(value: isLowDataMode ? 180_000 : 1_200_000)
            }
            sender.parameters = params
        }
        #endif
    }

    private func flipCamera(toFront: Bool) {
        #if canImport(WebRTC)
        guard let capturer = videoCapturer, cameraOn else { return }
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

    fileprivate func handleRemoteVideoTrack(_ track: RTCVideoTrack) {
        track.isEnabled = true
        DispatchQueue.main.async {
            self.remoteVideoTrack = track
            self.isRemoteVideoEnabled = true
            if var current = self.activeCall, !current.video {
                current.video = true
                self.activeCall = current
            }
        }
    }
    #endif

    fileprivate func handleLocalCandidate(callId: String, sdp: String, sdpMid: String?, sdpMLineIndex: Int32) {
        let cand: [String: Any] = [
            "candidate": sdp,
            "sdpMid": sdpMid ?? "0",
            "sdpMLineIndex": Int(sdpMLineIndex)
        ]
        let resolvedId = (callId.isEmpty || callId.hasPrefix("pending-"))
            ? (bootstrappedCallId ?? "")
            : callId
        if resolvedId.isEmpty || resolvedId.hasPrefix("pending-") {
            pendingLocalCandidates.append(cand)
            return
        }
        Task {
            await self.postSignal(callId: resolvedId, type: "ice", candidate: cand)
        }
    }

    #if canImport(WebRTC)
    fileprivate func handleIceConnectionStateChange(callId: String, state: RTCIceConnectionState) {
        DispatchQueue.main.async {
            let resolvedCallId = (callId.isEmpty || callId.hasPrefix("pending-"))
                ? (self.activeCall?.callId ?? self.bootstrappedCallId ?? callId)
                : callId

            switch state {
            case .checking, .new, .count:
                if self.connectionState != "connected"
                    && self.connectionState != "calling"
                    && self.connectionState != "ringing"
                    && !["declined", "no_answer", "busy"].contains(self.connectionState) {
                    self.connectionState = "connecting"
                }

            case .connected, .completed:
                self.iceDisconnectRestartTask?.cancel()
                self.iceDisconnectRestartTask = nil
                self.connectionState = "connected"
                self.stopRingtone()
                if !self.hasReportedCallKitConnected, let uuid = self.currentCallUUID, self.activeCall?.isCaller == true {
                    self.hasReportedCallKitConnected = true
                    self.provider.reportOutgoingCall(with: uuid, connectedAt: Date())
                }
                self.startDurationTimerIfNeeded()
                self.startSessionRenewalTimerIfNeeded(callId: resolvedCallId)

            case .disconnected:
                if !["declined", "no_answer", "busy"].contains(self.connectionState) {
                    self.connectionState = "reconnecting"
                    self.scheduleIceDisconnectAutoRestart(callId: resolvedCallId)
                }

            case .failed:
                let recentlyRestarted = self.lastIceRestartAttemptAt.map { Date().timeIntervalSince($0) < 10.0 } ?? false
                if !recentlyRestarted && self.activeCall?.callId == resolvedCallId {
                    self.connectionState = "reconnecting"
                    Task {
                        await self.performIceRestart(callId: resolvedCallId)
                    }
                } else if self.activeCall != nil && !["declined", "no_answer", "busy"].contains(self.connectionState) {
                    self.connectionState = "ended"
                    if let uuid = self.currentCallUUID {
                        self.currentCallUUID = nil
                        self.provider.reportCall(with: uuid, endedAt: Date(), reason: .failed)
                    }
                    self.tearDownSession()
                }

            case .closed:
                self.iceDisconnectRestartTask?.cancel()
                self.iceDisconnectRestartTask = nil
                if self.activeCall != nil && !["declined", "no_answer", "busy"].contains(self.connectionState) {
                    self.connectionState = "ended"
                    self.tearDownSession()
                }

            @unknown default:
                break
            }
        }
    }
    #endif

    // MARK: - Authenticated JSON Request Helper

    private func requestJSON(method: String, path: String, body: [String: Any]? = nil) async -> [String: Any]? {
        await requestJSONWithStatus(method: method, path: path, body: body).json
    }

    private func requestJSONWithStatus(method: String, path: String, body: [String: Any]? = nil) async -> (json: [String: Any]?, statusCode: Int) {
        let origin = PartnerURLNormalizer.defaultOrigin.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = URL(string: origin + cleanPath) else { return (nil, 0) }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ios", forHTTPHeaderField: "X-App-Platform")
        request.setValue("partner-hub", forHTTPHeaderField: "X-Lipslay-App")
        if let token = KeychainService.shared.readToken(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }

        guard let (data, response) = try? await urlSession.data(for: request),
              let http = response as? HTTPURLResponse else {
            return (nil, 0)
        }
        if http.statusCode == 401 {
            await MainActor.run {
                self.stopIncomingCallWatcher()
            }
            return (nil, 401)
        }
        guard (200..<300).contains(http.statusCode) else {
            return (nil, http.statusCode)
        }
        if data.isEmpty { return (["ok": true], http.statusCode) }
        if let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return (dict, http.statusCode)
        }
        return (nil, http.statusCode)
    }

    // MARK: - Synthesized Dual-Tone PCM WAV Ringtone

    private func playSynthesizedTone(incoming: Bool) {
        stopRingtone()
        let wavData = Self.makeDualToneWAV(
            freqA: incoming ? 400.0 : 425.0,
            freqB: incoming ? 450.0 : 440.0,
            totalDuration: incoming ? 3.0 : 4.0,
            activeBursts: incoming ? [(0.0, 0.4), (0.6, 1.0)] : [(0.0, 1.0)]
        )
        do {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.duckOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
            let player = try AVAudioPlayer(data: wavData, fileTypeHint: AVFileType.wav.rawValue)
            player.numberOfLoops = -1
            player.volume = incoming ? 0.70 : 0.34
            player.prepareToPlay()
            player.play()
            ringtonePlayer = player
        } catch {
            ringtonePlayer = nil
        }
    }

    func stopRingtone() {
        ringtonePlayer?.stop()
        ringtonePlayer = nil
    }

    private static func makeDualToneWAV(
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
        var header = Data()
        header.append(contentsOf: Array("RIFF".utf8))
        header.append(u32LE(riffChunkSize))
        header.append(contentsOf: Array("WAVEfmt ".utf8))
        header.append(u32LE(16))
        header.append(u16LE(1))
        header.append(u16LE(1))
        header.append(u32LE(UInt32(sampleRate)))
        header.append(u32LE(UInt32(sampleRate * 2)))
        header.append(u16LE(2))
        header.append(u16LE(16))
        header.append(contentsOf: Array("data".utf8))
        header.append(u32LE(dataSize))
        header.append(pcm)
        return header
    }

    private static func u32LE(_ v: UInt32) -> Data {
        var le = v.littleEndian
        return withUnsafeBytes(of: &le) { Data($0) }
    }

    private static func u16LE(_ v: UInt16) -> Data {
        var le = v.littleEndian
        return withUnsafeBytes(of: &le) { Data($0) }
    }

    // MARK: - Dictionary Parsing Helpers

    private static func extractCallId(from dict: [String: Any]) -> String {
        let top = dictString(dict, keys: ["call_id", "id"])
        if !top.isEmpty { return top }
        if let callObj = dict["call"] as? [String: Any] {
            let nested = dictString(callObj, keys: ["call_id", "id"])
            if !nested.isEmpty { return nested }
        }
        if let dataObj = dict["data"] as? [String: Any] {
            return extractCallId(from: dataObj)
        }
        return ""
    }

    private static func extractCalleeRinging(from dict: [String: Any]) -> Bool {
        if dictBool(dict, keys: ["callee_ringing", "is_ringing"]) {
            return true
        }
        if dictString(dict, keys: ["status", "call_status"]).lowercased() == "ringing" {
            return true
        }
        if let callObj = dict["call"] as? [String: Any], extractCalleeRinging(from: callObj) {
            return true
        }
        if let dataObj = dict["data"] as? [String: Any] {
            return extractCalleeRinging(from: dataObj)
        }
        return false
    }

    private static func dictString(_ dict: [String: Any], keys: [String], fallback: String = "") -> String {
        for k in keys {
            if let s = dict[k] as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty && t.lowercased() != "null" { return t }
            }
            if let n = dict[k] as? NSNumber { return n.stringValue }
        }
        return fallback
    }

    private static func dictInt(_ dict: [String: Any], keys: [String], fallback: Int = 0) -> Int {
        for k in keys {
            if let i = dict[k] as? Int { return i }
            if let n = dict[k] as? NSNumber { return n.intValue }
            if let s = dict[k] as? String, let i = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return i
            }
        }
        return fallback
    }

    private static func dictBool(_ dict: [String: Any], keys: [String], fallback: Bool = false) -> Bool {
        for k in keys {
            if let b = dict[k] as? Bool { return b }
            if let n = dict[k] as? NSNumber { return n.intValue != 0 }
            if let s = dict[k] as? String {
                let l = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                if ["1", "true", "yes", "video"].contains(l) { return true }
                if ["0", "false", "no", "audio"].contains(l) { return false }
            }
        }
        return fallback
    }

    private static func anyDictString(_ dict: [AnyHashable: Any], keys: [String], fallback: String = "") -> String {
        for k in keys {
            if let s = dict[k] as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty && t.lowercased() != "null" { return t }
            }
            if let n = dict[k] as? NSNumber { return n.stringValue }
        }
        if let nested = dict["data"] as? [AnyHashable: Any] {
            return anyDictString(nested, keys: keys, fallback: fallback)
        }
        return fallback
    }

    private static func anyDictBool(_ dict: [AnyHashable: Any], keys: [String]) -> Bool {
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
            return anyDictBool(nested, keys: keys)
        }
        return false
    }
}

#if canImport(WebRTC)
private final class PartnerWebRTCPeerDelegateProxy: NSObject, RTCPeerConnectionDelegate, @unchecked Sendable {
    private weak var owner: PartnerVoipCallManager?
    private let callIdLock = NSLock()
    private var _callId: String

    var callId: String {
        get {
            callIdLock.lock()
            defer { callIdLock.unlock() }
            return _callId
        }
        set {
            callIdLock.lock()
            _callId = newValue
            callIdLock.unlock()
        }
    }

    init(owner: PartnerVoipCallManager, callId: String) {
        self.owner = owner
        self._callId = callId
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        for track in stream.audioTracks {
            track.isEnabled = true
        }
        if let videoTrack = stream.videoTracks.first {
            Task { @MainActor [weak owner] in
                owner?.handleRemoteVideoTrack(videoTrack)
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        if let audioTrack = rtpReceiver.track as? RTCAudioTrack {
            audioTrack.isEnabled = true
        } else if let videoTrack = rtpReceiver.track as? RTCVideoTrack {
            Task { @MainActor [weak owner] in
                owner?.handleRemoteVideoTrack(videoTrack)
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) {
        if let audioTrack = transceiver.receiver.track as? RTCAudioTrack {
            audioTrack.isEnabled = true
        } else if let videoTrack = transceiver.receiver.track as? RTCVideoTrack {
            Task { @MainActor [weak owner] in
                owner?.handleRemoteVideoTrack(videoTrack)
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}

    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        let cid = callId
        Task { @MainActor [weak owner] in
            owner?.handleIceConnectionStateChange(callId: cid, state: newState)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let cid = callId
        let sdp = candidate.sdp
        let mid = candidate.sdpMid
        let idx = candidate.sdpMLineIndex
        Task { @MainActor [weak owner] in
            owner?.handleLocalCandidate(
                callId: cid,
                sdp: sdp,
                sdpMid: mid,
                sdpMLineIndex: idx
            )
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

struct PartnerWebRTCVideoView: UIViewRepresentable {
    let track: RTCVideoTrack?
    var mirror: Bool = false

    final class Coordinator {
        var attachedTrack: RTCVideoTrack?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = .scaleAspectFill
        view.clipsToBounds = true
        return view
    }

    func updateUIView(_ uiView: RTCMTLVideoView, context: Context) {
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
}
#endif

// MARK: - Partner Hub Active & Incoming Call Sheets (`LOCK-06`)

struct PartnerIncomingCallSheetView: View {
    let session: PartnerVoipCallSession
    @ObservedObject var manager = PartnerVoipCallManager.shared

    var body: some View {
        ZStack {
            PartnerHubTheme.obsidianDeep.ignoresSafeArea()
            VStack(spacing: 22) {
                Spacer()
                Text(session.video ? "INCOMING HD VIDEO CALL" : "INCOMING PARTNER VOICE CALL")
                    .font(.caption.weight(.heavy))
                    .tracking(1.2)
                    .foregroundStyle(PartnerHubTheme.champagneGold)

                PartnerPeerAvatarView(
                    name: session.peerName,
                    avatarPath: session.peerAvatar,
                    size: 98,
                    isSupport: false
                )

                Text(session.peerName)
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(.white)

                Text("Lipslay Encrypted Partner VoIP")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.72))

                Spacer()

                HStack(spacing: 52) {
                    Button {
                        manager.rejectIncomingCall()
                    } label: {
                        VStack(spacing: 8) {
                            Circle()
                                .fill(PartnerHubTheme.crimson)
                                .frame(width: 68, height: 68)
                                .overlay(
                                    Image(systemName: "phone.down.fill")
                                        .font(.title2.bold())
                                        .foregroundStyle(.white)
                                )
                            Text("Decline")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                        }
                    }

                    Button {
                        manager.acceptIncomingCall()
                    } label: {
                        VStack(spacing: 8) {
                            Circle()
                                .fill(PartnerHubTheme.emerald)
                                .frame(width: 68, height: 68)
                                .overlay(
                                    Image(systemName: session.video ? "video.fill" : "phone.fill")
                                        .font(.title2.bold())
                                        .foregroundStyle(.white)
                                )
                            Text("Accept")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .padding(.bottom, 44)
            }
            .padding(.horizontal, 24)
        }
    }
}

struct PartnerActiveCallSheetView: View {
    @ObservedObject var manager = PartnerVoipCallManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showRouteDialog = false
    @State private var showSecurityAlert = false

    private var peerName: String {
        manager.activeCall?.peerName ?? "Lipslay Partner"
    }

    private var statusText: String {
        if manager.isOnHold {
            return "Call On Hold"
        }
        if manager.isPeerOnHold {
            return "\(peerName) Placed Call On Hold"
        }
        switch manager.connectionState {
        case "connected":
            return "Connected • \(manager.formattedDuration)"
        case "calling":
            return "Calling…"
        case "ringing":
            return "Ringing…"
        case "reconnecting":
            return "Reconnecting…"
        case "declined":
            return "Call Declined"
        case "no_answer":
            return "No Answer"
        case "busy":
            return "Line Busy"
        case "ended":
            return "Call Ended"
        default:
            return "Connecting…"
        }
    }

    private var statusColor: Color {
        if manager.connectionState == "connected" {
            return PartnerHubTheme.emerald
        }
        if ["declined", "no_answer", "busy"].contains(manager.connectionState) {
            return PartnerHubTheme.crimson
        }
        return PartnerHubTheme.champagneGold
    }

    var body: some View {
        ZStack {
            PartnerHubTheme.obsidianDeep.ignoresSafeArea()

            #if canImport(WebRTC)
            if let remoteTrack = manager.remoteVideoTrack, manager.isRemoteVideoEnabled {
                PartnerWebRTCVideoView(track: remoteTrack, mirror: false)
                    .ignoresSafeArea()
                    .overlay(Color.black.opacity(0.28).ignoresSafeArea())
            }
            #endif

            VStack(spacing: 18) {
                HStack {
                    Button {
                        manager.isMinimized = true
                        dismiss()
                    } label: {
                        Label("Minimize", systemImage: "chevron.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.15))
                            .clipShape(Capsule())
                    }

                    Spacer()

                    Button {
                        showSecurityAlert = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "lock.shield.fill")
                            Text("DTLS-SRTP • Verify")
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(PartnerHubTheme.champagneLight)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.12))
                        .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)

                #if canImport(WebRTC)
                if manager.cameraOn, let localTrack = manager.localVideoTrack {
                    HStack {
                        Spacer()
                        PartnerWebRTCVideoView(track: localTrack, mirror: manager.isFrontCamera)
                            .frame(width: 108, height: 152)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.6), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.45), radius: 8, y: 4)
                    }
                    .padding(.horizontal, 16)
                }
                #endif

                Spacer()

                #if canImport(WebRTC)
                let showingRemoteVideo = (manager.remoteVideoTrack != nil && manager.isRemoteVideoEnabled)
                #else
                let showingRemoteVideo = false
                #endif

                if !showingRemoteVideo {
                    PartnerPeerAvatarView(
                        name: peerName,
                        avatarPath: manager.activeCall?.peerAvatar,
                        size: 96,
                        isSupport: false
                    )
                }

                Text(peerName)
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(.white)

                Text(statusText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(statusColor)

                Spacer()

                HStack(spacing: 18) {
                    callControlButton(
                        icon: manager.isMuted ? "mic.slash.fill" : "mic.fill",
                        label: manager.isMuted ? "Unmute" : "Mute",
                        active: manager.isMuted
                    ) {
                        manager.toggleMute()
                    }

                    callControlButton(
                        icon: manager.isSpeaker ? "speaker.wave.3.fill" : "speaker.wave.2.fill",
                        label: manager.selectedAudioRoute,
                        active: manager.isSpeaker
                    ) {
                        showRouteDialog = true
                    }

                    callControlButton(
                        icon: manager.cameraOn ? "video.fill" : "video.slash.fill",
                        label: manager.cameraOn ? "Video On" : "Video Off",
                        active: manager.cameraOn
                    ) {
                        manager.toggleVideo()
                    }

                    callControlButton(
                        icon: manager.isOnHold ? "play.fill" : "pause.fill",
                        label: manager.isOnHold ? "Resume" : "Hold",
                        active: manager.isOnHold
                    ) {
                        manager.toggleHold()
                    }
                }

                HStack(spacing: 22) {
                    if manager.cameraOn || (manager.activeCall?.video == true) {
                        callControlButton(
                            icon: "arrow.triangle.2.circlepath.camera.fill",
                            label: "Flip",
                            active: !manager.isFrontCamera
                        ) {
                            manager.flipCamera()
                        }
                    }

                    callControlButton(
                        icon: "network",
                        label: "Low Data",
                        active: manager.isLowDataMode
                    ) {
                        manager.toggleLowDataMode()
                    }

                    Button {
                        manager.endActiveOrIncomingCall()
                        dismiss()
                    } label: {
                        VStack(spacing: 5) {
                            Circle()
                                .fill(PartnerHubTheme.crimson)
                                .frame(width: 58, height: 58)
                                .overlay(
                                    Image(systemName: "phone.down.fill")
                                        .font(.title3.bold())
                                        .foregroundStyle(.white)
                                )
                            Text("End")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .padding(.bottom, 36)
            }
        }
        .onChange(of: manager.activeCall) { _, newValue in
            if newValue == nil {
                dismiss()
            }
        }
        .confirmationDialog("Select Audio Output", isPresented: $showRouteDialog, titleVisibility: .visible) {
            ForEach(PartnerVoipCallManager.audioRoutes, id: \.1) { title, route in
                Button(title) {
                    manager.selectAudioRoute(route)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("DTLS-SRTP Security Verification", isPresented: $showSecurityAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            if manager.securityVerificationCode.isEmpty {
                Text("Negotiating live DTLS-SRTP session fingerprint with \(peerName)…")
            } else {
                Text("Compare this live DTLS-SRTP session fingerprint with \(peerName):\n\n\(manager.securityVerificationCode)")
            }
        }
    }

    private func callControlButton(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Circle()
                    .fill(active ? PartnerHubTheme.roseCoralSolid : Color.white.opacity(0.15))
                    .frame(width: 52, height: 52)
                    .overlay(
                        Image(systemName: icon)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                    )
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
                    .frame(maxWidth: 68)
            }
        }
    }
}
