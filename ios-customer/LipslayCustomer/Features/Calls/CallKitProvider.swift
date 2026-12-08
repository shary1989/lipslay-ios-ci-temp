import Foundation
import CallKit
import AVFoundation

/// CallKit provider (parity with Android full-screen `IncomingCallActivity` + `CallRingService`).
/// Presents native iOS lock-screen incoming-call UI with `"ringtone.wav"`, tracks outgoing CallKit sessions,
/// and syncs Answer / Mute / Hold / End actions with `@MainActor CallCenter.shared`.
final class CallKitProvider: NSObject, CXProviderDelegate {
    static let shared = CallKitProvider()

    private let provider: CXProvider
    private let callController = CXCallController()
    private(set) var currentUUID: UUID?
    private(set) var currentCallId: String = ""

    var isCallKitRestrictedRegion: Bool {
        let regionCode = Locale.current.region?.identifier.uppercased() ?? ""
        return regionCode == "CN" || regionCode == "CHN"
    }

    override init() {
        let config = CXProviderConfiguration()
        config.supportsVideo = true
        config.supportedHandleTypes = [.phoneNumber, .generic]
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.includesCallsInRecents = false
        config.ringtoneSound = "ringtone.wav"
        provider = CXProvider(configuration: config)
        super.init()
        provider.setDelegate(self, queue: DispatchQueue.main)
    }

    // MARK: - Strict iOS 13+ Synchronous VoIP Push Handler (Zero Early Returns)

    func reportIncomingFromVoipPush(
        payload info: [AnyHashable: Any],
        completion: @escaping () -> Void
    ) {
        let rawCallId = Self.extractString(info, keys: ["call_id", "incoming_call_id", "id"])
        let kind = Self.extractString(info, keys: ["kind", "type", "action", "status"]).lowercased()
        let isEndedPayload = [
            "call_ended", "call_cancelled", "call_canceled", "call_declined",
            "call_rejected", "hangup", "end", "ended", "cancel", "cancelled", "canceled", "missed"
        ].contains(kind)
        let shouldImmediatelyEnd = isEndedPayload || rawCallId.isEmpty

        let safeCallId = rawCallId.isEmpty ? UUID().uuidString : rawCallId
        let callerName = Self.extractString(info, keys: ["caller_name", "peer_name", "name"], fallback: "Lipslay Call")
        let chatUuid = Self.extractString(info, keys: ["chat_uuid", "conversation_uuid", "uuid"])
        let peerAvatar = Self.extractString(info, keys: ["caller_avatar", "peer_avatar", "avatar"])
        let video = Self.extractBool(info, keys: ["video", "is_video"])
        let offerSdp = Self.extractString(info, keys: ["offer_sdp", "sdp"])

        let existingUUID = currentUUID
        let existingCallId = currentCallId

        let uuid = UUID()
        if !shouldImmediatelyEnd {
            currentUUID = uuid
            currentCallId = safeCallId
        }

        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: callerName)
        update.hasVideo = video
        update.localizedCallerName = callerName
        update.supportsHolding = true
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false

        // MUST execute synchronously on PushKit wakeup — ZERO early returns above this line!
        provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
            if shouldImmediatelyEnd {
                self?.provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
                if let existingUUID, (rawCallId.isEmpty || existingCallId == rawCallId) {
                    self?.provider.reportCall(with: existingUUID, endedAt: Date(), reason: .remoteEnded)
                    if self?.currentUUID == existingUUID {
                        self?.currentUUID = nil
                        self?.currentCallId = ""
                    }
                }
                Task { @MainActor in
                    if rawCallId.isEmpty
                        || CallCenter.shared.incomingSession?.callId == rawCallId
                        || CallCenter.shared.activeSession?.callId == rawCallId {
                        CallCenter.shared.clear()
                    }
                }
                completion()
                return
            }

            if error == nil {
                let session = CallSession(
                    callId: safeCallId,
                    chatUuid: chatUuid,
                    video: video,
                    callerName: callerName,
                    peerAvatar: peerAvatar,
                    isCaller: false,
                    signaling: "http",
                    iceServers: CallSession.defaultIceServers(),
                    livekitToken: nil,
                    livekitUrl: nil,
                    offerSdp: offerSdp.isEmpty ? nil : offerSdp
                )
                DeepLinks.incomingCall.stash(
                    IncomingCallDeepLink(
                        callId: safeCallId,
                        chatUuid: chatUuid,
                        video: video,
                        callerName: callerName
                    )
                )
                Task {
                    _ = try? await AppEnvironment.shared.api.post(
                        "/messenger/calls/\(safeCallId)/signal",
                        ["type": "ringing"]
                    )
                }
                Task { @MainActor in
                    CallCenter.shared.configureAudioSession(isVideo: video, activateImmediately: false)
                    CallCenter.shared.presentIncoming(session, reportedViaCallKit: true)
                }
            } else {
                if self?.currentUUID == uuid {
                    self?.currentUUID = nil
                    self?.currentCallId = ""
                }
            }
            completion()
        }
    }

    // MARK: - Standard Incoming / Outgoing Call Reporting

    func reportIncoming(
        callId: String,
        chatUuid: String = "",
        callerName: String,
        video: Bool,
        peerAvatar: String = "",
        offerSdp: String? = nil,
        completion: (() -> Void)? = nil
    ) {
        let resolvedName = callerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Lipslay Call" : callerName
        let session = CallSession(
            callId: callId,
            chatUuid: chatUuid,
            video: video,
            callerName: resolvedName,
            peerAvatar: peerAvatar,
            isCaller: false,
            signaling: "http",
            iceServers: CallSession.defaultIceServers(),
            livekitToken: nil,
            livekitUrl: nil,
            offerSdp: offerSdp
        )

        if !callId.isEmpty && currentCallId == callId && currentUUID != nil {
            Task { @MainActor in
                CallCenter.shared.presentIncoming(session, reportedViaCallKit: true)
            }
            completion?()
            return
        }

        // Guideline 5 Legal (MIIT): Deactivate CallKit UI in mainland China (CN / CHN) for non-VoIP notifications
        if isCallKitRestrictedRegion {
            Task { @MainActor in
                CallCenter.shared.presentIncoming(session, reportedViaCallKit: false)
            }
            completion?()
            return
        }

        let uuid = UUID()
        currentUUID = uuid
        currentCallId = callId

        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: resolvedName)
        update.hasVideo = video
        update.localizedCallerName = resolvedName
        update.supportsHolding = true
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false

        provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
            if error == nil {
                if !callId.isEmpty {
                    Task {
                        _ = try? await AppEnvironment.shared.api.post(
                            "/messenger/calls/\(callId)/signal",
                            ["type": "ringing"]
                        )
                    }
                }
                Task { @MainActor in
                    CallCenter.shared.configureAudioSession(isVideo: video, activateImmediately: false)
                    CallCenter.shared.presentIncoming(session, reportedViaCallKit: true)
                }
            } else {
                if self?.currentUUID == uuid {
                    self?.currentUUID = nil
                    self?.currentCallId = ""
                }
                Task { @MainActor in
                    CallCenter.shared.presentIncoming(session, reportedViaCallKit: false)
                }
            }
            completion?()
        }
    }

    func startOutgoingCall(callId: String, calleeName: String, video: Bool) {
        guard !isCallKitRestrictedRegion else { return }
        if currentCallId == callId, currentUUID != nil { return }

        let safeCallee = calleeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Lipslay Specialist" : calleeName
        let uuid = UUID()
        currentUUID = uuid
        currentCallId = callId

        let handle = CXHandle(type: .generic, value: safeCallee)
        let startAction = CXStartCallAction(call: uuid, handle: handle)
        startAction.isVideo = video
        startAction.contactIdentifier = safeCallee

        callController.request(CXTransaction(action: startAction)) { [weak self] error in
            guard error == nil, let self else {
                if self?.currentUUID == uuid {
                    self?.currentUUID = nil
                    self?.currentCallId = ""
                }
                return
            }
            let update = CXCallUpdate()
            update.remoteHandle = handle
            update.localizedCallerName = safeCallee
            update.hasVideo = video
            update.supportsHolding = true
            self.provider.reportCall(with: uuid, updated: update)
            self.provider.reportOutgoingCall(with: uuid, startedConnectingAt: Date())
        }
    }

    func reportOutgoingCallConnected() {
        guard let uuid = currentUUID else { return }
        provider.reportOutgoingCall(with: uuid, connectedAt: Date())
    }

    func syncMute(_ muted: Bool) {
        guard let uuid = currentUUID else { return }
        let action = CXSetMutedCallAction(call: uuid, muted: muted)
        callController.request(CXTransaction(action: action)) { _ in }
    }

    func syncHold(_ onHold: Bool) {
        guard let uuid = currentUUID else { return }
        let action = CXSetHeldCallAction(call: uuid, onHold: onHold)
        callController.request(CXTransaction(action: action)) { _ in }
    }

    func answerCurrentCall() {
        guard let uuid = currentUUID else { return }
        let action = CXAnswerCallAction(call: uuid)
        callController.request(CXTransaction(action: action)) { _ in }
    }

    func endCurrentCall() {
        guard let uuid = currentUUID else { return }
        currentUUID = nil
        currentCallId = ""
        let end = CXEndCallAction(call: uuid)
        callController.request(CXTransaction(action: end)) { [weak self] error in
            if error != nil {
                self?.provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
            }
        }
    }

    func reportRemoteEnded() {
        guard let uuid = currentUUID else { return }
        currentUUID = nil
        currentCallId = ""
        provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
    }

    // MARK: - CXProviderDelegate

    func providerDidReset(_ provider: CXProvider) {
        currentUUID = nil
        currentCallId = ""
        Task { @MainActor in
            CallCenter.shared.handleCallKitReset()
        }
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        let isVideo = action.isVideo
        Task { @MainActor in
            CallCenter.shared.configureAudioSession(isVideo: isVideo, activateImmediately: false)
        }
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        Task { @MainActor in
            let isVideo = CallCenter.shared.incomingSession?.video ?? CallCenter.shared.activeSession?.video ?? false
            CallCenter.shared.configureAudioSession(isVideo: isVideo, activateImmediately: false)
            CallCenter.shared.handleCallKitAnswer()
        }
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        currentUUID = nil
        currentCallId = ""
        Task { @MainActor in
            CallCenter.shared.handleCallKitEnd()
        }
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        let muted = action.isMuted
        Task { @MainActor in
            CallCenter.shared.handleCallKitMute(muted)
        }
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXSetHeldCallAction) {
        let held = action.isOnHold
        Task { @MainActor in
            CallCenter.shared.handleCallKitHold(held)
        }
        action.fulfill()
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        Task { @MainActor in
            CallCenter.shared.handleCallKitAudioActivated(audioSession)
        }
    }

    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        Task { @MainActor in
            CallCenter.shared.handleCallKitAudioDeactivated(audioSession)
        }
    }

    // MARK: - Payload Extraction Helpers

    private static func extractString(_ dict: [AnyHashable: Any], keys: [String], fallback: String = "") -> String {
        for key in keys {
            if let s = dict[key] as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty && t.lowercased() != "null" { return t }
            }
            if let n = dict[key] as? NSNumber {
                return n.stringValue
            }
        }
        if let nested = dict["data"] as? [AnyHashable: Any] {
            return extractString(nested, keys: keys, fallback: fallback)
        }
        if let nestedCall = dict["call"] as? [AnyHashable: Any] {
            return extractString(nestedCall, keys: keys, fallback: fallback)
        }
        return fallback
    }

    private static func extractBool(_ dict: [AnyHashable: Any], keys: [String]) -> Bool {
        for key in keys {
            if let b = dict[key] as? Bool { return b }
            if let n = dict[key] as? NSNumber { return n.intValue != 0 }
            if let s = dict[key] as? String {
                let l = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                if ["1", "true", "yes", "video"].contains(l) { return true }
                if ["0", "false", "no", "audio"].contains(l) { return false }
            }
        }
        if let nested = dict["data"] as? [AnyHashable: Any] {
            return extractBool(nested, keys: keys)
        }
        if let nestedCall = dict["call"] as? [AnyHashable: Any] {
            return extractBool(nestedCall, keys: keys)
        }
        return false
    }
}
