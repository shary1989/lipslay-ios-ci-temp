import Foundation
import UIKit
import AVFoundation
import CallKit

// MARK: - Tactile Apple Haptics

public enum VelCallHaptics {
    @MainActor
    public static func selection() {
        let gen = UISelectionFeedbackGenerator()
        gen.selectionChanged()
    }

    @MainActor
    public static func light() {
        let gen = UIImpactFeedbackGenerator(style: .light)
        gen.impactOccurred()
    }

    @MainActor
    public static func medium() {
        let gen = UIImpactFeedbackGenerator(style: .medium)
        gen.impactOccurred()
    }

    @MainActor
    public static func success() {
        let gen = UINotificationFeedbackGenerator()
        gen.notificationOccurred(.success)
    }

    @MainActor
    public static func warning() {
        let gen = UINotificationFeedbackGenerator()
        gen.notificationOccurred(.warning)
    }
}

// MARK: - Native AVAudioSession Voice & Speaker Routing

public enum VelCallAudioSession {
    public static func configureForCallKit(isVideo: Bool, speakerOn: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            let mode: AVAudioSession.Mode = isVideo ? .videoChat : .voiceChat
            var options: AVAudioSession.CategoryOptions = [.allowBluetooth]
            if speakerOn {
                options.insert(.defaultToSpeaker)
            }
            try session.setCategory(.playAndRecord, mode: mode, options: options)
            try session.overrideOutputAudioPort(speakerOn ? .speaker : .none)
        } catch {}
    }

    public static func activateCallAudio(isVideo: Bool, speakerOn: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            let mode: AVAudioSession.Mode = isVideo ? .videoChat : .voiceChat
            var options: AVAudioSession.CategoryOptions = [.allowBluetooth]
            if speakerOn {
                options.insert(.defaultToSpeaker)
            }
            try session.setCategory(.playAndRecord, mode: mode, options: options)
            try session.setActive(true, options: [])
            try session.overrideOutputAudioPort(speakerOn ? .speaker : .none)
        } catch {
            // Simulator or restricted audio hardware: fail gracefully without crashing
        }
    }

    public static func setSpeaker(_ enabled: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.overrideOutputAudioPort(enabled ? .speaker : .none)
        } catch {}
    }

    public static func deactivateCallAudio() {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: [.notifyOthersOnDeactivation])
    }
}

// MARK: - Native Apple CallKit Provider & Controller

public final class VelCallCallKitManager: NSObject, CXProviderDelegate, @unchecked Sendable {
    public static let shared = VelCallCallKitManager()

    private let provider: CXProvider
    private let callController = CXCallController()
    private let lock = NSLock()
    private var uuidByCallId: [String: UUID] = [:]
    private var callIdByUUID: [UUID: String] = [:]
    private var isVideoByUUID: [UUID: Bool] = [:]

    public var onAnswerCall: (@Sendable (String) -> Void)?
    public var onEndCall: (@Sendable (String) -> Void)?
    public var onMuteChanged: (@Sendable (String, Bool) -> Void)?

    private override init() {
        let config = CXProviderConfiguration(localizedName: "VelCall")
        config.supportsVideo = true
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.includesCallsInRecents = true
        config.supportedHandleTypes = [.phoneNumber, .generic]
        self.provider = CXProvider(configuration: config)
        super.init()
        self.provider.setDelegate(self, queue: nil)
    }

    private func uuid(for callId: String) -> UUID {
        lock.lock()
        defer { lock.unlock() }
        if let existing = uuidByCallId[callId] {
            return existing
        }
        let fresh = UUID(uuidString: callId) ?? UUID()
        uuidByCallId[callId] = fresh
        callIdByUUID[fresh] = callId
        return fresh
    }

    public func reportIncomingCall(callId: String, callerName: String, isVideo: Bool) {
        #if targetEnvironment(simulator)
        return
        #else
        let callUUID = uuid(for: callId)
        lock.lock()
        isVideoByUUID[callUUID] = isVideo
        lock.unlock()
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: callerName)
        update.localizedCallerName = callerName
        update.hasVideo = isVideo
        update.supportsHolding = false
        update.supportsDTMF = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        provider.reportNewIncomingCall(with: callUUID, update: update) { _ in }
        #endif
    }

    public func startOutgoingCall(callId: String, peerName: String, isVideo: Bool) {
        #if targetEnvironment(simulator)
        return
        #else
        let callUUID = uuid(for: callId)
        lock.lock()
        isVideoByUUID[callUUID] = isVideo
        lock.unlock()
        let handle = CXHandle(type: .generic, value: peerName)
        let action = CXStartCallAction(call: callUUID, handle: handle)
        action.isVideo = isVideo
        action.contactIdentifier = peerName
        let transaction = CXTransaction(action: action)
        callController.request(transaction) { _ in }
        #endif
    }

    public func reportConnected(callId: String) {
        #if targetEnvironment(simulator)
        return
        #else
        let callUUID = uuid(for: callId)
        provider.reportOutgoingCall(with: callUUID, connectedAt: Date())
        #endif
    }

    public func setMuted(callId: String, muted: Bool) {
        #if targetEnvironment(simulator)
        return
        #else
        lock.lock()
        guard let callUUID = uuidByCallId[callId] else {
            lock.unlock()
            return
        }
        lock.unlock()
        let action = CXSetMutedCallAction(call: callUUID, muted: muted)
        callController.request(CXTransaction(action: action)) { _ in }
        #endif
    }

    public func endCall(callId: String) {
        #if targetEnvironment(simulator)
        return
        #else
        lock.lock()
        guard let callUUID = uuidByCallId.removeValue(forKey: callId) else {
            lock.unlock()
            return
        }
        callIdByUUID.removeValue(forKey: callUUID)
        isVideoByUUID.removeValue(forKey: callUUID)
        lock.unlock()
        let action = CXEndCallAction(call: callUUID)
        callController.request(CXTransaction(action: action)) { _ in }
        #endif
    }

    // MARK: - CXProviderDelegate

    public func providerDidReset(_ provider: CXProvider) {
        lock.lock()
        uuidByCallId.removeAll()
        callIdByUUID.removeAll()
        isVideoByUUID.removeAll()
        lock.unlock()
        VelCallAudioSession.deactivateCallAudio()
    }

    public func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        lock.lock()
        let isVid = isVideoByUUID[action.callUUID] ?? action.isVideo
        lock.unlock()
        VelCallAudioSession.configureForCallKit(isVideo: isVid, speakerOn: isVid)
        provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: Date())
        action.fulfill()
    }

    public func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        lock.lock()
        let cid = callIdByUUID[action.callUUID]
        let isVid = isVideoByUUID[action.callUUID] ?? false
        lock.unlock()
        VelCallAudioSession.configureForCallKit(isVideo: isVid, speakerOn: isVid)
        if let cid {
            onAnswerCall?(cid)
        }
        action.fulfill()
    }

    public func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        lock.lock()
        let cid = callIdByUUID.removeValue(forKey: action.callUUID)
        isVideoByUUID.removeValue(forKey: action.callUUID)
        if let cid { uuidByCallId.removeValue(forKey: cid) }
        lock.unlock()
        VelCallAudioSession.deactivateCallAudio()
        if let cid {
            onEndCall?(cid)
        }
        action.fulfill()
    }

    public func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        try? audioSession.setActive(true, options: [])
    }

    public func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        try? audioSession.setActive(false, options: [.notifyOthersOnDeactivation])
    }

    public func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        lock.lock()
        let cid = callIdByUUID[action.callUUID]
        lock.unlock()
        if let cid {
            onMuteChanged?(cid, action.isMuted)
        }
        action.fulfill()
    }
}
