import SwiftUI
import UIKit
import Foundation
import AVFoundation
import AVKit
import PushKit
import CallKit
import UserNotifications
import Combine

#if canImport(WebRTC)
import WebRTC
#endif

#if canImport(FirebaseCore)
import FirebaseCore
#endif

#if canImport(FirebaseMessaging)
import FirebaseMessaging
#endif

#if canImport(GoogleMobileAds)
import GoogleMobileAds
#endif

// MARK: - Simulator & arm64 Safe WebRTC Video Renderer (`RTCMTLVideoView` wrapped in `#if canImport(WebRTC) && arch(arm64)`)
#if canImport(WebRTC)
struct DriverRTCVideoView: UIViewRepresentable {
    let track: RTCVideoTrack?
    var mirror: Bool = false

    final class Coordinator {
        var attachedTrack: RTCVideoTrack?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIView {
        #if canImport(WebRTC) && arch(arm64)
        let mtlView = RTCMTLVideoView(frame: .zero)
        mtlView.videoContentMode = .scaleAspectFill
        mtlView.clipsToBounds = true
        mtlView.transform = mirror ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        if let track {
            track.add(mtlView)
            context.coordinator.attachedTrack = track
        }
        return mtlView
        #else
        let fallbackView = UIView(frame: .zero)
        fallbackView.backgroundColor = UIColor(red: 0.05, green: 0.08, blue: 0.14, alpha: 1.0)
        return fallbackView
        #endif
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        #if canImport(WebRTC) && arch(arm64)
        guard let mtlView = uiView as? RTCMTLVideoView else { return }
        mtlView.transform = mirror ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        if context.coordinator.attachedTrack !== track {
            if let old = context.coordinator.attachedTrack {
                old.remove(mtlView)
            }
            if let track {
                track.add(mtlView)
            }
            context.coordinator.attachedTrack = track
        }
        #endif
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        #if canImport(WebRTC) && arch(arm64)
        if let mtlView = uiView as? RTCMTLVideoView, let old = coordinator.attachedTrack {
            old.remove(mtlView)
        }
        coordinator.attachedTrack = nil
        #endif
    }
}
#else
struct DriverRTCVideoView: UIViewRepresentable {
    let track: AnyObject?
    var mirror: Bool = false

    func makeUIView(context: Context) -> UIView {
        let v = UIView(frame: .zero)
        v.backgroundColor = UIColor(red: 0.05, green: 0.08, blue: 0.14, alpha: 1.0)
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
#endif

// MARK: - System Bluetooth / AirPods / Speaker / Earpiece Route Picker (`AVRoutePickerView`)
struct DriverSystemAudioRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.tintColor = .white
        picker.activeTintColor = UIColor(red: 0.204, green: 0.827, blue: 0.600, alpha: 1.0)
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - VoIP Call State Models
enum DriverVoipPhase: String, Equatable {
    case idle
    case incomingRinging
    case outgoingDialing
    case connecting
    case connected
    case ended
}

struct DriverActiveCallSession: Identifiable, Equatable {
    var id: String { callId.isEmpty ? callUUID.uuidString : callId }
    var callUUID: UUID
    var callId: String
    var conversationId: Int
    var conversationUuid: String
    var peerUserId: Int
    var peerName: String
    var peerAvatar: String
    var isVideo: Bool
    var isOutgoing: Bool
}

// MARK: - AppDelegate (PushKit + APNs + Guarded Firebase + Canonical AdMob Initialization)
final class DriverAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, PKPushRegistryDelegate {
    private var voipRegistry: PKPushRegistry?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        configureFirebaseIfValidPlistPresent()
        #if canImport(GoogleMobileAds)
        GADMobileAds.sharedInstance().start(completionHandler: nil)
        #endif
        registerStandardRemoteNotifications(application)
        registerPushKitVoIP()
        return true
    }

    private func configureFirebaseIfValidPlistPresent() {
        #if canImport(FirebaseCore)
        guard FirebaseApp.app() == nil else { return }
        guard let plistPath = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
              let dict = NSDictionary(contentsOfFile: plistPath) as? [String: Any],
              let googleAppId = dict["GOOGLE_APP_ID"] as? String,
              let gcmSenderId = dict["GCM_SENDER_ID"] as? String,
              googleAppId.hasPrefix("1:"),
              !googleAppId.uppercased().contains("PLACEHOLDER"),
              !googleAppId.uppercased().contains("DUMMY"),
              !gcmSenderId.isEmpty else {
            return
        }
        FirebaseApp.configure()
        #if canImport(FirebaseMessaging)
        Messaging.messaging().delegate = self
        #endif
        #endif
    }

    private func registerStandardRemoteNotifications(_ application: UIApplication) {
        #if DEBUG
        if CommandLine.arguments.contains("-uiTourScreen") { return }
        #endif
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in
            DispatchQueue.main.async {
                application.registerForRemoteNotifications()
            }
        }
    }

    private func registerPushKitVoIP() {
        let registry = PKPushRegistry(queue: .main)
        registry.delegate = self
        registry.desiredPushTypes = [.voIP]
        self.voipRegistry = registry
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(hex, forKey: "driver_apns_device_token")
        #if canImport(FirebaseMessaging) && canImport(FirebaseCore)
        if FirebaseApp.app() != nil {
            Messaging.messaging().apnsToken = deviceToken
        }
        #endif
        Task { @MainActor in
            await DriverVoipCallManager.shared.uploadStandardDeviceToken(hex)
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Non-fatal on Simulator or offline startup
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        let dict = Self.extractPushDictionary(userInfo)
        Task { @MainActor in
            if Self.isUrgentDispatchPayload(dict) {
                DriverBookingStore.shared.ingestIncomingDispatchPush(dict)
                NotificationCenter.default.post(name: .driverUrgentDispatchReceived, object: nil, userInfo: dict)
            }
            await DriverBookingStore.shared.refreshAll(refreshDuty: false)
            if !dict.string("call_id", fallback: dict.string("callId")).isEmpty {
                await DriverVoipCallManager.shared.pollIncomingCallOnce()
            }
            completionHandler(.newData)
        }
    }

    // MARK: UNUserNotificationCenterDelegate
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let dict = Self.extractPushDictionary(notification.request.content.userInfo)
        Task { @MainActor in
            if Self.isUrgentDispatchPayload(dict) {
                DriverBookingStore.shared.ingestIncomingDispatchPush(dict)
                NotificationCenter.default.post(name: .driverUrgentDispatchReceived, object: nil, userInfo: dict)
            }
            await DriverBookingStore.shared.refreshAll(refreshDuty: false)
            let callId = dict.string("call_id", fallback: dict.string("callId"))
            if !callId.isEmpty {
                await DriverVoipCallManager.shared.pollIncomingCallOnce()
            }
        }
        completionHandler([.banner, .sound, .badge])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let dict = Self.extractPushDictionary(response.notification.request.content.userInfo)
        Task { @MainActor in
            if Self.isUrgentDispatchPayload(dict) {
                DriverSessionStore.shared.requestedJobsSubTab = 0
                DriverBookingStore.shared.ingestIncomingDispatchPush(dict)
                NotificationCenter.default.post(name: .driverUrgentDispatchReceived, object: nil, userInfo: dict)
            }
            await DriverBookingStore.shared.refreshAll(refreshDuty: false)
        }
        completionHandler()
    }

    private static func extractPushDictionary(_ userInfo: [AnyHashable: Any]) -> [String: Any] {
        var dict: [String: Any] = [:]
        for (k, v) in userInfo {
            if let ks = k as? String {
                dict[ks] = v
            }
        }
        if let nested = dict["data"] as? [String: Any] {
            for (k, v) in nested where dict[k] == nil {
                dict[k] = v
            }
        } else if let nestedStr = dict["data"] as? String,
                  let data = nestedStr.data(using: .utf8),
                  let nested = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (k, v) in nested where dict[k] == nil {
                dict[k] = v
            }
        }
        return dict
    }

    private static func isUrgentDispatchPayload(_ dict: [String: Any]) -> Bool {
        let rawType = dict.string(
            "type",
            fallback: dict.string("event", fallback: dict.string("notification_type", fallback: dict.string("action")))
        ).lowercased()
        return [
            "driver_dispatch",
            "broadcast_job",
            "urgent_dispatch",
            "driver_broadcast",
            "open_broadcast",
            "order_assigned",
            "dispatch",
            "dispatch_assigned",
            "new_dispatch",
            "shop_dispatch",
            "b2b_dispatch"
        ].contains(rawType)
    }

    // MARK: PKPushRegistryDelegate (Apple Guideline 2.5.4 Strict Compliance)
    func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        let hex = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        guard !hex.isEmpty else { return }
        UserDefaults.standard.set(hex, forKey: "driver_pushkit_voip_token")
        Task { @MainActor in
            await DriverVoipCallManager.shared.uploadVoipToken(hex)
        }
    }

    func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        guard type == .voIP else { return }
        UserDefaults.standard.removeObject(forKey: "driver_pushkit_voip_token")
    }

    /// CRITICAL iOS 13+ PushKit Rule:
    /// ALWAYS call `CXProvider.reportNewIncomingCall` synchronously on the main runloop with ZERO early returns!
    func pushRegistry(
        _ registry: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType,
        completion: @escaping () -> Void
    ) {
        let dict = Self.extractPushDictionary(payload.dictionaryPayload)
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                DriverVoipCallManager.shared.handleIncomingVoipPushSynchronously(payload: dict, completion: completion)
            }
        } else {
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    DriverVoipCallManager.shared.handleIncomingVoipPushSynchronously(payload: dict, completion: completion)
                }
            }
        }
    }
}

#if canImport(FirebaseMessaging)
extension DriverAppDelegate: MessagingDelegate {
    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let fcmToken, !fcmToken.isEmpty else { return }
        UserDefaults.standard.set(fcmToken, forKey: "driver_fcm_device_token")
        Task { @MainActor in
            await DriverVoipCallManager.shared.uploadStandardDeviceToken(fcmToken)
        }
    }
}
#endif

// MARK: - Nonisolated Delegate Proxies for CallKit & WebRTC
private final class DriverCallKitProviderProxy: NSObject, CXProviderDelegate {
    func providerDidReset(_ provider: CXProvider) {
        Task { @MainActor in
            DriverVoipCallManager.shared.handleCallKitReset()
        }
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        Task { @MainActor in
            DriverVoipCallManager.shared.configureAudioSessionForCall()
            action.fulfill()
        }
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        let callUUID = action.callUUID
        action.fulfill()
        Task { @MainActor in
            await DriverVoipCallManager.shared.acceptIncomingCallFromCallKit(callUUID: callUUID)
        }
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        Task { @MainActor in
            await DriverVoipCallManager.shared.endCallFromCallKit(callUUID: action.callUUID)
            action.fulfill()
        }
    }

    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        Task { @MainActor in
            DriverVoipCallManager.shared.setMutedFromCallKit(action.isMuted)
            action.fulfill()
        }
    }

    func provider(_ provider: CXProvider, perform action: CXSetHeldCallAction) {
        Task { @MainActor in
            DriverVoipCallManager.shared.setOnHoldFromCallKit(action.isOnHold)
            action.fulfill()
        }
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        #if canImport(WebRTC)
        RTCAudioSession.sharedInstance().audioSessionDidActivate(audioSession)
        RTCAudioSession.sharedInstance().isAudioEnabled = true
        #endif
    }

    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        #if canImport(WebRTC)
        RTCAudioSession.sharedInstance().audioSessionDidDeactivate(audioSession)
        RTCAudioSession.sharedInstance().isAudioEnabled = false
        #endif
    }
}

#if canImport(WebRTC)
private final class DriverPeerConnectionProxy: NSObject, RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        for audioTrack in stream.audioTracks {
            audioTrack.isEnabled = true
        }
        let videoTrack = stream.videoTracks.first
        videoTrack?.isEnabled = true
        Task { @MainActor in
            if let videoTrack {
                DriverVoipCallManager.shared.attachRemoteVideoTrack(videoTrack)
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}

    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        Task { @MainActor in
            DriverVoipCallManager.shared.handleIceConnectionStateChange(newState)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let sdp = candidate.sdp
        let sdpMid = candidate.sdpMid ?? "0"
        let sdpMLineIndex = Int(candidate.sdpMLineIndex)
        Task { @MainActor in
            await DriverVoipCallManager.shared.sendLocalIceCandidate(sdp: sdp, sdpMid: sdpMid, sdpMLineIndex: sdpMLineIndex)
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        if let audioTrack = rtpReceiver.track as? RTCAudioTrack {
            audioTrack.isEnabled = true
        }
        if let videoTrack = rtpReceiver.track as? RTCVideoTrack {
            videoTrack.isEnabled = true
            Task { @MainActor in
                DriverVoipCallManager.shared.attachRemoteVideoTrack(videoTrack)
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) {
        let track = transceiver.receiver.track
        if let audioTrack = track as? RTCAudioTrack {
            audioTrack.isEnabled = true
        }
        if let videoTrack = track as? RTCVideoTrack {
            videoTrack.isEnabled = true
            Task { @MainActor in
                DriverVoipCallManager.shared.attachRemoteVideoTrack(videoTrack)
            }
        }
    }
}
#endif

// MARK: - Main-Actor Thread-Safe VoIP + WebRTC + CallKit Engine
@MainActor
final class DriverVoipCallManager: ObservableObject {
    static let shared = DriverVoipCallManager()

    private static let canonicalTurnUrls: [String] = [
        "turns:turn.livekit.lipslay.ae:8443?transport=tcp",
        "turns:turn.livekit.lipslay.ae:8443?transport=udp",
        "turn:46.224.219.190:443?transport=udp",
        "turn:46.224.219.190:3479?transport=udp",
        "turn:46.224.219.190:3479?transport=tcp"
    ]

    @Published var activeSession: DriverActiveCallSession?
    @Published var phase: DriverVoipPhase = .idle
    @Published var isMinimized: Bool = false
    @Published var isMuted: Bool = false
    @Published var isSpeakerOn: Bool = false
    @Published var isVideoEnabled: Bool = false
    @Published var isUsingFrontCamera: Bool = true
    @Published var isOnHold: Bool = false
    @Published var isRemoteOnHold: Bool = false
    @Published var isRemoteMuted: Bool = false
    @Published var isRemoteVideoEnabled: Bool = true
    @Published var callDurationSeconds: Int = 0
    @Published var statusSubtitle: String = ""

    #if canImport(WebRTC)
    @Published var localVideoTrack: RTCVideoTrack?
    @Published var remoteVideoTrack: RTCVideoTrack?
    private static var sslInitialized = false
    private var peerFactory: RTCPeerConnectionFactory?
    private var peerConnection: RTCPeerConnection?
    private var peerDelegateProxy = DriverPeerConnectionProxy()
    private var localAudioTrack: RTCAudioTrack?
    private var videoCapturer: RTCCameraVideoCapturer?
    private var videoSource: RTCVideoSource?
    private var queuedRemoteCandidates: [RTCIceCandidate] = []
    private var pendingLocalCandidates: [[String: Any]] = []
    #else
    @Published var localVideoTrack: AnyObject?
    @Published var remoteVideoTrack: AnyObject?
    #endif

    private let cxProvider: CXProvider
    private let cxController = CXCallController()
    private let cxDelegateProxy = DriverCallKitProviderProxy()

    private var ringtonePlayer: AVAudioPlayer?
    private var signalPollTask: Task<Void, Never>?
    private var durationTimerTask: Task<Void, Never>?
    private var iceWatchdogTask: Task<Void, Never>?
    private var outgoingTimeoutTask: Task<Void, Never>?
    private var sessionRenewTask: Task<Void, Never>?
    private var foregroundWatcherTask: Task<Void, Never>?

    private var lastSignalSeq: Int = 0
    private var hasSetRemoteDescription: Bool = false
    private var lastRemoteOfferSdp: String = ""
    private var handledCallIds: Set<String> = []
    private var callUUIDByCallId: [String: UUID] = [:]
    private var routeChangeObserver: NSObjectProtocol?

    var hasActiveCall: Bool {
        activeSession != nil && phase != .idle && phase != .ended
    }

    var shouldPresentFullScreenCall: Bool {
        activeSession != nil && phase != .idle && !isMinimized
    }

    var formattedDuration: String {
        let mins = callDurationSeconds / 60
        let secs = callDurationSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    private init() {
        let config = CXProviderConfiguration()
        config.supportsVideo = true
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.includesCallsInRecents = false
        config.supportedHandleTypes = [.generic, .phoneNumber]
        config.ringtoneSound = "ringtone.wav"

        let provider = CXProvider(configuration: config)
        provider.setDelegate(cxDelegateProxy, queue: .main)
        self.cxProvider = provider

        #if canImport(WebRTC)
        if !Self.sslInitialized {
            RTCInitializeSSL()
            Self.sslInitialized = true
        }
        RTCAudioSession.sharedInstance().useManualAudio = true
        RTCAudioSession.sharedInstance().isAudioEnabled = false
        let encoderFactory = RTCDefaultVideoEncoderFactory()
        let decoderFactory = RTCDefaultVideoDecoderFactory()
        self.peerFactory = RTCPeerConnectionFactory(encoderFactory: encoderFactory, decoderFactory: decoderFactory)
        #endif

        self.routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncSpeakerStateWithAudioRoute()
            }
        }
    }

    // MARK: - RFC 4566 SDP CRLF Normalization (`LOCK-01`)
    private func normalizeSdpCRLF(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lfNormalized = trimmed
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = lfNormalized.split(separator: "\n", omittingEmptySubsequences: true)
        guard !lines.isEmpty else { return "" }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    private static func extractServerCallId(from dict: [String: Any]) -> String {
        let callObj = dict.dict("call") ?? dict.dict("data") ?? dict
        return callObj.string(
            "call_id",
            fallback: callObj.string("id", fallback: dict.string("call_id", fallback: dict.string("id")))
        )
    }

    // MARK: - Token Sync (VoIP Token -> `/device-token`, Standard Push -> `/driver/device/register`)
    func syncPushTokensOnLogin() async {
        guard DriverSessionStore.shared.isLoggedIn else { return }
        if let voipHex = UserDefaults.standard.string(forKey: "driver_pushkit_voip_token"), !voipHex.isEmpty {
            await uploadVoipToken(voipHex)
        }
        let fcmOrApns = UserDefaults.standard.string(forKey: "driver_fcm_device_token")
            ?? UserDefaults.standard.string(forKey: "driver_apns_device_token")
            ?? ""
        if !fcmOrApns.isEmpty {
            await uploadStandardDeviceToken(fcmOrApns)
        }
    }

    /// Uploads PushKit VoIP token to `POST /device-token`
    func uploadVoipToken(_ hexToken: String) async {
        guard !hexToken.isEmpty,
              DriverSessionStore.shared.isLoggedIn else { return }
        let bundleId = Bundle.main.bundleIdentifier ?? "com.lipslay.driverpartner"
        let payload: [String: Any] = [
            "voip_token": hexToken,
            "token": hexToken,
            "platform": "ios",
            "device_type": "ios",
            "app": "driver",
            "app_type": "driver",
            "app_source": "driver_app",
            "bundle_id": bundleId,
            "environment": "production"
        ]
        _ = try? await DriverApiClient.shared.post("/device-token", body: payload)
    }

    func uploadStandardDeviceToken(_ token: String) async {
        guard !token.isEmpty,
              DriverSessionStore.shared.isLoggedIn else { return }
        let payload: [String: Any] = [
            "device_token": token,
            "fcm_token": token,
            "platform": "ios",
            "app_type": "driver"
        ]
        _ = try? await DriverApiClient.shared.post("/driver/device/register", body: payload)
    }

    // MARK: - Synchronous PushKit Incoming Handler (Zero Early Returns!)
    func handleIncomingVoipPushSynchronously(payload: [String: Any], completion: @escaping () -> Void) {
        let rawCallId = payload.string("call_id", fallback: payload.string("callId", fallback: payload.string("id")))
        let eventType = payload.string("type", fallback: payload.string("event", fallback: payload.string("status"))).lowercased()
        let rawCallerName = payload.string("caller_name", fallback: payload.string("callerName", fallback: payload.string("title", fallback: "Lipslay Dispatch")))
        let callerName = rawCallerName.lowercased() == "google" ? "Lipslay Dispatch" : rawCallerName
        let callerAvatar = payload.string("caller_avatar", fallback: payload.string("avatar"))
        let callerId = payload.int("caller_id", fallback: payload.int("from_user_id"))
        let callerRole = payload.string("caller_role", fallback: payload.string("peer_role", fallback: payload.string("role"))).lowercased()
        let convUuid = payload.string("conversation_uuid", fallback: payload.string("uuid"))
        let convId = payload.int("conversation_id")
        let isVid = payload.bool("is_video", fallback: payload.bool("video", fallback: eventType == "video" || payload.string("call_type").lowercased() == "video"))

        let isEndSignal = ["call_ended", "ended", "end", "hangup", "cancel", "cancelled", "missed", "timeout", "rejected", "reject", "declined", "busy"].contains(eventType)
        let isBlockedCustomer = ["customer", "client", "user", "buyer", "member", "vip_member", "guest"].contains(eventType == "customer" ? eventType : callerRole)
        let isSelfCaller = (callerId > 0 && callerId == DriverSessionStore.shared.userId)
        let shouldTerminateImmediately = rawCallId.isEmpty
            || isEndSignal
            || isBlockedCustomer
            || isSelfCaller
            || !DriverSessionStore.shared.isLoggedIn
            || handledCallIds.contains(rawCallId)

        let callUUID: UUID
        if !rawCallId.isEmpty, let existingUUID = callUUIDByCallId[rawCallId] {
            callUUID = existingUUID
        } else {
            let fresh = UUID()
            if !rawCallId.isEmpty {
                callUUIDByCallId[rawCallId] = fresh
            }
            callUUID = fresh
        }

        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: callerName)
        update.localizedCallerName = callerName
        update.hasVideo = isVid
        update.supportsHolding = true
        update.supportsDTMF = false
        update.supportsGrouping = false
        update.supportsUngrouping = false

        // ALWAYS report to CallKit synchronously with zero early returns
        cxProvider.reportNewIncomingCall(with: callUUID, update: update) { [weak self] error in
            completion()
            Task { @MainActor [weak self] in
                guard let self else { return }
                if shouldTerminateImmediately || error != nil {
                    self.cxProvider.reportCall(with: callUUID, endedAt: Date(), reason: .remoteEnded)
                    if isEndSignal, !rawCallId.isEmpty, self.activeSession?.callId == rawCallId {
                        await self.teardownCall(notifyBackend: false, reason: eventType)
                    }
                    return
                }

                // If another call is already active, report busy on the new one
                if let current = self.activeSession, current.callId != rawCallId, self.hasActiveCall {
                    self.cxProvider.reportCall(with: callUUID, endedAt: Date(), reason: .unanswered)
                    _ = try? await DriverAPIClient.shared.post("messenger/calls/\(rawCallId)/signal", body: ["type": "busy"])
                    return
                }

                self.lastSignalSeq = 0
                self.hasSetRemoteDescription = false
                self.isMuted = false
                self.isOnHold = false
                self.isRemoteOnHold = false
                self.isRemoteMuted = false
                self.isVideoEnabled = isVid
                self.isSpeakerOn = isVid
                self.isMinimized = false
                self.callDurationSeconds = 0
                self.statusSubtitle = isVid ? "Incoming HD Video Call…" : "Incoming Dispatch Voice Call…"
                self.phase = .incomingRinging
                self.activeSession = DriverActiveCallSession(
                    callUUID: callUUID,
                    callId: rawCallId,
                    conversationId: convId,
                    conversationUuid: convUuid,
                    peerUserId: callerId,
                    peerName: callerName,
                    peerAvatar: callerAvatar,
                    isVideo: isVid,
                    isOutgoing: false
                )

                let inlineOffer = payload.string("offer_sdp", fallback: payload.string("sdp"))
                _ = try? await DriverAPIClient.shared.post("messenger/calls/\(rawCallId)/signal", body: ["type": "ringing"])
                if !inlineOffer.isEmpty {
                    await self.handleRemoteOffer(callId: rawCallId, sdp: inlineOffer)
                }
                self.startSignalPollingLoop(callId: rawCallId)
            }
        }
    }

    // MARK: - Foreground Incoming-Call Watcher
    func startWatchingIfNeeded() {
        guard foregroundWatcherTask == nil else { return }
        foregroundWatcherTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                if DriverApiClient.isAppInForeground && DriverSessionStore.shared.isLoggedIn {
                    await self?.pollIncomingCallOnce()
                }
                try? await Task.sleep(nanoseconds: 3_500_000_000)
            }
        }
    }

    func stopWatchingAndEndAll() {
        foregroundWatcherTask?.cancel()
        foregroundWatcherTask = nil
        Task { @MainActor in
            await teardownCall(notifyBackend: true, reason: "Session ended")
        }
    }

    func handleRealtimeCallEvent(name: String, payload: [String: Any]) async {
        let lower = name.lowercased()
        let callId = payload.string("call_id", fallback: payload.string("id"))
        let statusOrType = payload.string("status", fallback: payload.string("reason", fallback: payload.string("type"))).lowercased()
        if lower.contains("end") || lower.contains("reject") || lower.contains("decline") || lower.contains("miss") || lower.contains("busy") || lower.contains("timeout") {
            if !callId.isEmpty && activeSession?.callId == callId {
                let effectiveReason = statusOrType.isEmpty ? lower : statusOrType
                await teardownCall(notifyBackend: false, reason: effectiveReason)
            }
            return
        }
        if !hasActiveCall {
            await pollIncomingCallOnce()
        } else if let currentId = activeSession?.callId, !currentId.isEmpty {
            await pollCallSignalsOnce(callId: currentId)
        }
    }

    func pollIncomingCallOnce() async {
        guard DriverSessionStore.shared.isLoggedIn,
              !hasActiveCall,
              phase == .idle else { return }

        var rawDict: [String: Any]?
        if let r1 = try? await DriverAPIClient.shared.get("v1/calls/incoming") {
            rawDict = r1
        } else if let r2 = try? await DriverAPIClient.shared.get("messenger/conversations/any/incoming-call") {
            rawDict = r2
        }
        guard let res = rawDict else { return }

        let callDict = res.dict("call") ?? res.dict("incoming_call") ?? res.dict("data") ?? res
        let callId = callDict.string("id", fallback: callDict.string("call_id"))
        let status = callDict.string("status", fallback: callDict.string("state")).lowercased()
        let activeStatuses: Set<String> = ["ringing", "initiated", "calling", "incoming", "pending"]
        guard !callId.isEmpty, activeStatuses.contains(status), !handledCallIds.contains(callId) else {
            return
        }

        let callerObj = callDict.dict("caller")
        let callerId = callDict.int("caller_id", fallback: callerObj?.int("id") ?? 0)
        if callerId > 0 && callerId == DriverSessionStore.shared.userId { return }

        // LOCK-140: Never allow customer calls to ring Driver
        let callerRole = callDict.string("caller_role", fallback: callerObj?.string("role", fallback: callDict.string("peer_role")) ?? "").lowercased()
        if ["customer", "client", "user", "buyer", "member", "vip_member", "guest"].contains(callerRole) {
            handledCallIds.insert(callId)
            return
        }

        let convUuid = callDict.string("conversation_uuid", fallback: callDict.string("uuid"))
        let convId = callDict.int("conversation_id")
        let rawName = callDict.string("caller_name", fallback: callerObj?.string("name", fallback: "Salon Dispatch") ?? "Salon Dispatch")
        let callerName = rawName.lowercased() == "google" ? "Salon Dispatch" : rawName
        let callerAvatar = callDict.string("caller_avatar", fallback: callerObj?.string("avatar") ?? "")
        let isVid = callDict.string("type").lowercased() == "video" || callDict.bool("is_video") || callDict.bool("video")

        let callUUID = callUUIDByCallId[callId] ?? UUID()
        callUUIDByCallId[callId] = callUUID

        lastSignalSeq = 0
        hasSetRemoteDescription = false
        isMuted = false
        isOnHold = false
        isRemoteOnHold = false
        isRemoteMuted = false
        isVideoEnabled = isVid
        isSpeakerOn = isVid
        isMinimized = false
        callDurationSeconds = 0
        statusSubtitle = isVid ? "Incoming HD Video Call…" : "Incoming Dispatch Voice Call…"
        phase = .incomingRinging
        activeSession = DriverActiveCallSession(
            callUUID: callUUID,
            callId: callId,
            conversationId: convId,
            conversationUuid: convUuid,
            peerUserId: callerId,
            peerName: callerName,
            peerAvatar: callerAvatar,
            isVideo: isVid,
            isOutgoing: false
        )

        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: callerName)
        update.localizedCallerName = callerName
        update.hasVideo = isVid
        update.supportsHolding = true
        cxProvider.reportNewIncomingCall(with: callUUID, update: update) { [weak self] err in
            if err != nil {
                Task { @MainActor [weak self] in
                    self?.startRingtonePlayback()
                }
            }
        }

        _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/signal", body: ["type": "ringing"])
        let inlineOffer = callDict.string("offer_sdp", fallback: callDict.string("sdp"))
        if !inlineOffer.isEmpty {
            await handleRemoteOffer(callId: callId, sdp: inlineOffer)
        }
        startSignalPollingLoop(callId: callId)
    }

    // MARK: - Outgoing Call Initiation (`< 1.5s` 1-Step `offer_sdp` via `POST messenger/calls` / `messenger/video-calls` + Status Progression)
    func startOutgoingCall(
        peerUserId: Int = 0,
        peerName: String,
        peerAvatar: String = "",
        conversationId: Int = 0,
        conversationUuid: String = "",
        orderId: Int = 0,
        isVideo: Bool = false
    ) async {
        if phase == .ended {
            activeSession = nil
            phase = .idle
        }
        guard !hasActiveCall else {
            isMinimized = false
            return
        }

        // Request mic (and camera if video) permissions up-front
        let micGranted = await requestMicrophonePermission()
        guard micGranted else { return }
        if isVideo {
            _ = await requestCameraPermission()
        }

        let callUUID = UUID()
        let initialCallId = ""
        let cleanPeerName = peerName.isEmpty ? "Salon Specialist" : peerName

        // 0ms Dial UI State: strictly "Calling…" until callee actually rings
        lastSignalSeq = 0
        hasSetRemoteDescription = false
        isMuted = false
        isOnHold = false
        isRemoteOnHold = false
        isRemoteMuted = false
        isVideoEnabled = isVideo
        isSpeakerOn = isVideo
        isUsingFrontCamera = true
        isMinimized = false
        callDurationSeconds = 0
        statusSubtitle = "Calling…"
        phase = .outgoingDialing
        #if canImport(WebRTC)
        pendingLocalCandidates.removeAll()
        #endif

        activeSession = DriverActiveCallSession(
            callUUID: callUUID,
            callId: initialCallId,
            conversationId: conversationId,
            conversationUuid: conversationUuid,
            peerUserId: peerUserId,
            peerName: cleanPeerName,
            peerAvatar: peerAvatar,
            isVideo: isVideo,
            isOutgoing: true
        )

        // Start CallKit outgoing call transaction (non-blocking fallback on Simulator)
        let handle = CXHandle(type: .generic, value: cleanPeerName)
        let startAction = CXStartCallAction(call: callUUID, handle: handle)
        startAction.isVideo = isVideo
        startAction.contactIdentifier = cleanPeerName
        cxController.request(CXTransaction(action: startAction)) { [weak self] err in
            if err != nil {
                Task { @MainActor [weak self] in
                    self?.configureAudioSessionForCall()
                }
            }
        }

        startRingtonePlayback()
        startOutgoingTimeoutWatchdog(callUUID: callUUID)

        var resolvedConvId = conversationId
        var resolvedUuid = conversationUuid
        var resolvedPeerId = peerUserId

        if resolvedUuid.isEmpty && resolvedConvId == 0 {
            if orderId > 0 {
                if let res = try? await DriverAPIClient.shared.post("messenger/open-job", body: [
                    "order_id": orderId,
                    "job_id": orderId,
                    "booking_id": orderId,
                    "target": "staff"
                ]) {
                    let d = res.dict("conversation") ?? res.dict("data") ?? res
                    resolvedConvId = d.int("id", fallback: d.int("conversation_id"))
                    resolvedUuid = d.string("uuid", fallback: d.string("conversation_uuid"))
                    if resolvedPeerId == 0 {
                        resolvedPeerId = d.dict("peer")?.int("id") ?? 0
                    }
                }
            }
            if resolvedUuid.isEmpty && resolvedPeerId > 0 {
                if let res = try? await DriverAPIClient.shared.post("messenger/open-user", body: [
                    "user_id": resolvedPeerId,
                    "participant_id": resolvedPeerId,
                    "recipient_id": resolvedPeerId
                ]) {
                    let d = res.dict("conversation") ?? res.dict("data") ?? res
                    resolvedConvId = d.int("id", fallback: d.int("conversation_id"))
                    resolvedUuid = d.string("uuid", fallback: d.string("conversation_uuid"))
                }
            }
        }

        guard phase == .outgoingDialing, activeSession?.callUUID == callUUID else { return }
        if var cur = activeSession {
            cur.conversationId = resolvedConvId
            cur.conversationUuid = resolvedUuid
            cur.peerUserId = resolvedPeerId
            activeSession = cur
        }

        // Pre-setup single RTCPeerConnection (`LOCK-02`) and generate CRLF-normalized `offer_sdp` (`LOCK-01`)
        await setupPeerConnection(isVideo: isVideo, inlineIcePayload: nil)
        let localOfferSdp = await generateAndSetLocalOfferSdp(iceRestart: false)

        guard phase == .outgoingDialing, activeSession?.callUUID == callUUID else { return }

        var startPayload: [String: Any] = [
            "type": isVideo ? "video" : "audio",
            "call_type": isVideo ? "video" : "audio",
            "is_video": isVideo,
            "video": isVideo,
            "start": true
        ]
        if !localOfferSdp.isEmpty {
            startPayload["offer_sdp"] = localOfferSdp
            startPayload["sdp"] = localOfferSdp
        }
        if !resolvedUuid.isEmpty {
            startPayload["uuid"] = resolvedUuid
            startPayload["conversation_uuid"] = resolvedUuid
        }
        if resolvedConvId > 0 {
            startPayload["conversation_id"] = resolvedConvId
        }
        if resolvedPeerId > 0 {
            startPayload["callee_id"] = resolvedPeerId
            startPayload["target_user_id"] = resolvedPeerId
            startPayload["recipient_id"] = resolvedPeerId
        }
        if orderId > 0 {
            startPayload["order_id"] = orderId
        }

        // 1-step `POST v1/messenger/calls` (audio) / `POST v1/messenger/video-calls` (video) with fallbacks
        let oneStepEndpoint = isVideo ? "v1/messenger/video-calls" : "v1/messenger/calls"
        var startRes: [String: Any]?
        var oneStepSucceeded = false

        if let r0 = try? await DriverAPIClient.shared.post(oneStepEndpoint, body: startPayload),
           !Self.extractServerCallId(from: r0).isEmpty {
            startRes = r0
            oneStepSucceeded = !localOfferSdp.isEmpty
        } else if let r1 = try? await DriverAPIClient.shared.post("messenger/calls/start", body: startPayload),
                  !Self.extractServerCallId(from: r1).isEmpty {
            startRes = r1
            let callNode = r1.dict("call") ?? r1.dict("data") ?? r1
            if !localOfferSdp.isEmpty && (!callNode.string("offer_sdp").isEmpty || r1.bool("offer_saved")) {
                oneStepSucceeded = true
            }
        } else if resolvedConvId > 0,
                  let r2 = try? await DriverAPIClient.shared.post("v1/chat/conversations/\(resolvedConvId)/call", body: startPayload),
                  !Self.extractServerCallId(from: r2).isEmpty {
            startRes = r2
        } else if let r3 = try? await DriverAPIClient.shared.post("v1/calls/start", body: startPayload),
                  !Self.extractServerCallId(from: r3).isEmpty {
            startRes = r3
        }

        guard phase == .outgoingDialing, activeSession?.callUUID == callUUID else { return }

        guard let startRes else {
            await teardownCall(notifyBackend: false, reason: "Unable to reach dispatch call server")
            return
        }

        let callObj = startRes.dict("call") ?? startRes.dict("data") ?? startRes
        let serverCallId = Self.extractServerCallId(from: startRes)
        guard !serverCallId.isEmpty else {
            await teardownCall(notifyBackend: false, reason: startRes.string("message", fallback: "Call could not be started"))
            return
        }

        callUUIDByCallId[serverCallId] = callUUID
        if var cur = activeSession {
            cur.callId = serverCallId
            let returnedUuid = callObj.string("conversation_uuid", fallback: startRes.string("conversation_uuid"))
            if !returnedUuid.isEmpty { cur.conversationUuid = returnedUuid }
            activeSession = cur
        }

        // Keep `statusSubtitle = "Calling…"` — only switch to "Ringing…" if backend explicitly confirmed callee ringing
        if startRes.bool("callee_ringing", fallback: callObj.bool("callee_ringing")) {
            markOutgoingCalleeRinging()
        }

        await flushPendingLocalIceCandidates(callId: serverCallId)

        // Skip duplicate `type: "offer"` signal when 1-step `offer_sdp` succeeded
        if !oneStepSucceeded {
            if !localOfferSdp.isEmpty {
                _ = try? await DriverAPIClient.shared.post("messenger/calls/\(serverCallId)/signal", body: [
                    "type": "offer",
                    "sdp": localOfferSdp,
                    "offer_sdp": localOfferSdp
                ])
            } else {
                await createAndSendLocalOffer(callId: serverCallId, iceRestart: false)
            }
        }

        startIceRestartWatchdog(callId: serverCallId)
        startSignalPollingLoop(callId: serverCallId)
    }

    private func markOutgoingCalleeRinging() {
        guard phase == .outgoingDialing else { return }
        if statusSubtitle != "Ringing…" {
            statusSubtitle = "Ringing…"
            if let sess = activeSession, sess.isOutgoing {
                cxProvider.reportOutgoingCall(with: sess.callUUID, startedConnectingAt: Date())
            }
        }
    }

    // MARK: - 45s Unanswered Outgoing Watchdog (`"No Answer"` for 1.3s)
    private func startOutgoingTimeoutWatchdog(callUUID: UUID) {
        outgoingTimeoutTask?.cancel()
        outgoingTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            guard let self, !Task.isCancelled else { return }
            guard let sess = self.activeSession,
                  sess.callUUID == callUUID,
                  sess.isOutgoing,
                  (self.phase == .outgoingDialing || self.phase == .connecting) else {
                return
            }
            if !sess.callId.isEmpty {
                _ = try? await DriverAPIClient.shared.post("messenger/calls/\(sess.callId)/signal", body: [
                    "type": "hangup",
                    "reason": "timeout"
                ])
                _ = try? await DriverAPIClient.shared.post("messenger/calls/\(sess.callId)/end", body: [
                    "reason": "timeout"
                ])
            }
            await self.teardownCall(notifyBackend: false, reason: "timeout")
        }
    }

    private func startSessionRenewalTimer(callId: String) {
        sessionRenewTask?.cancel()
        sessionRenewTask = nil
    }

    // MARK: - Accept / Decline / Hangup Actions
    func acceptIncomingCallUI() {
        guard let sess = activeSession else { return }
        let answerAction = CXAnswerCallAction(call: sess.callUUID)
        cxController.request(CXTransaction(action: answerAction)) { [weak self] err in
            if err != nil {
                Task { @MainActor [weak self] in
                    await self?.acceptIncomingCallFromCallKit(callUUID: sess.callUUID)
                }
            }
        }
    }

    func acceptIncomingCallFromCallKit(callUUID: UUID) async {
        guard let sess = activeSession, sess.callUUID == callUUID else { return }
        guard phase == .incomingRinging else { return }
        handledCallIds.insert(sess.callId)
        stopRingtonePlayback()
        configureAudioSessionForCall()
        phase = .connecting
        statusSubtitle = "Connecting…"

        _ = await requestMicrophonePermission()
        if sess.isVideo {
            _ = await requestCameraPermission()
        }

        #if canImport(WebRTC)
        if peerConnection == nil {
            await setupPeerConnection(isVideo: sess.isVideo, inlineIcePayload: nil)
        }
        #endif
        startIceRestartWatchdog(callId: sess.callId)

        // If remote offer was already pre-loaded during ringing, answer immediately; otherwise poll signals
        #if canImport(WebRTC)
        if hasSetRemoteDescription {
            await generateAndSendAnswer(callId: sess.callId)
        } else {
            await pollCallSignalsOnce(callId: sess.callId)
        }
        #else
        await pollCallSignalsOnce(callId: sess.callId)
        #endif
        _ = try? await DriverAPIClient.shared.post("messenger/calls/\(sess.callId)/accept")
    }

    func declineIncomingCallUI() {
        guard let sess = activeSession else { return }
        handledCallIds.insert(sess.callId)
        let endAction = CXEndCallAction(call: sess.callUUID)
        cxController.request(CXTransaction(action: endAction)) { [weak self] err in
            if err != nil {
                Task { @MainActor [weak self] in
                    await self?.endCallFromCallKit(callUUID: sess.callUUID)
                }
            }
        }
    }

    func hangupActiveCallUI() {
        guard let sess = activeSession else { return }
        let endAction = CXEndCallAction(call: sess.callUUID)
        cxController.request(CXTransaction(action: endAction)) { [weak self] err in
            if err != nil {
                Task { @MainActor [weak self] in
                    await self?.endCallFromCallKit(callUUID: sess.callUUID)
                }
            }
        }
    }

    func endCallFromCallKit(callUUID: UUID) async {
        guard let sess = activeSession, sess.callUUID == callUUID else { return }
        let wasIncomingUnanswered = (!sess.isOutgoing && phase == .incomingRinging)
        let callId = sess.callId
        handledCallIds.insert(callId)

        if !callId.isEmpty {
            if wasIncomingUnanswered {
                _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/signal", body: [
                    "type": "declined",
                    "reason": "declined"
                ])
                _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/reject", body: [
                    "type": "declined",
                    "reason": "declined"
                ])
            } else {
                _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/signal", body: [
                    "type": "hangup"
                ])
                _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/end")
            }
        }
        await teardownCall(notifyBackend: false, reason: "Call ended")
    }

    func handleCallKitReset() {
        Task { @MainActor in
            await teardownCall(notifyBackend: false, reason: "Reset")
        }
    }

    // MARK: - In-Call Media Controls (Mute, Speaker, Hold, Camera Toggle, Camera Flip)
    func toggleMute() {
        let next = !isMuted
        setMutedFromCallKit(next)
        if let sess = activeSession {
            let muteAction = CXSetMutedCallAction(call: sess.callUUID, muted: next)
            cxController.request(CXTransaction(action: muteAction)) { _ in }
        }
    }

    func setMutedFromCallKit(_ muted: Bool) {
        isMuted = muted
        #if canImport(WebRTC)
        localAudioTrack?.isEnabled = !muted
        #endif
        if let callId = activeSession?.callId, !callId.isEmpty {
            Task {
                _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/signal", body: [
                    "type": "mute_state",
                    "muted": muted
                ])
            }
        }
    }

    func toggleSpeaker() {
        let next = !isSpeakerOn
        isSpeakerOn = next
        let session = AVAudioSession.sharedInstance()
        try? session.overrideOutputAudioPort(next ? .speaker : .none)
    }

    func toggleHold() {
        let next = !isOnHold
        setOnHoldFromCallKit(next)
        if let sess = activeSession {
            let holdAction = CXSetHeldCallAction(call: sess.callUUID, onHold: next)
            cxController.request(CXTransaction(action: holdAction)) { _ in }
        }
    }

    func setOnHoldFromCallKit(_ held: Bool) {
        isOnHold = held
        #if canImport(WebRTC)
        localAudioTrack?.isEnabled = !held && !isMuted
        localVideoTrack?.isEnabled = !held && isVideoEnabled
        #endif
        if let callId = activeSession?.callId, !callId.isEmpty {
            Task {
                _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/signal", body: [
                    "type": "hold_state",
                    "on_hold": held,
                    "held": held
                ])
            }
        }
    }

    func toggleVideo() {
        let targetEnabled = !isVideoEnabled
        isVideoEnabled = targetEnabled
        Task { @MainActor [weak self] in
            guard let self else { return }
            if targetEnabled {
                let camGranted = await self.requestCameraPermission()
                guard camGranted else {
                    self.isVideoEnabled = false
                    return
                }
                guard self.hasActiveCall else { return }
                if var sess = self.activeSession, !sess.isVideo {
                    sess.isVideo = true
                    self.activeSession = sess
                }
                self.configureAudioSessionForCall()
                #if canImport(WebRTC)
                let addedTrack = self.ensureLocalVideoTrack()
                if let callId = self.activeSession?.callId,
                   !callId.isEmpty {
                    _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/signal", body: [
                        "type": "video_state",
                        "video_enabled": true,
                        "enabled": true
                    ])
                    if let pc = self.peerConnection, pc.signalingState == .stable, (addedTrack || self.phase == .connected) {
                        await self.createAndSendLocalOffer(callId: callId, iceRestart: false, signalTypeOverride: "renegotiate")
                    }
                }
                #else
                if let callId = self.activeSession?.callId,
                   !callId.isEmpty {
                    _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/signal", body: [
                        "type": "video_state",
                        "video_enabled": true,
                        "enabled": true
                    ])
                }
                #endif
            } else {
                #if canImport(WebRTC)
                self.localVideoTrack?.isEnabled = false
                await self.videoCapturer?.stopCapture()
                #endif
                if let callId = self.activeSession?.callId,
                   !callId.isEmpty {
                    _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/signal", body: [
                        "type": "video_state",
                        "video_enabled": false,
                        "enabled": false
                    ])
                }
            }
        }
    }

    func flipCamera() {
        isUsingFrontCamera.toggle()
        #if canImport(WebRTC)
        startCameraCapture(front: isUsingFrontCamera)
        #endif
    }

    // MARK: - WebRTC PeerConnection Setup (`.unifiedPlan` + Direct CoTURN/LiveKit Endpoints — Strips Proxied `lipslay.ae` / `lipslay.com`)
    private static func isBlockedCloudflareTurnUrl(_ rawUrl: String) -> Bool {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let remainder: Substring
        if trimmed.hasPrefix("turns:") {
            remainder = trimmed.dropFirst(6)
        } else if trimmed.hasPrefix("turn:") {
            remainder = trimmed.dropFirst(5)
        } else {
            return false
        }
        var hostPart = String(remainder)
        if hostPart.hasPrefix("//") {
            hostPart = String(hostPart.dropFirst(2))
        }
        if let atIdx = hostPart.lastIndex(of: "@") {
            hostPart = String(hostPart[hostPart.index(after: atIdx)...])
        }
        let host = hostPart
            .split(whereSeparator: { $0 == ":" || $0 == "?" || $0 == "/" })
            .first
            .map(String.init) ?? ""
        if host == "turn.livekit.lipslay.ae" {
            return false
        }
        if host == "lipslay.ae" || host.hasSuffix(".lipslay.ae") || host == "lipslay.com" || host.hasSuffix(".lipslay.com") {
            return true
        }
        return false
    }

    private static func sanitizeIceServerEntries(_ entries: [[String: Any]]) -> [[String: Any]] {
        var sanitized: [[String: Any]] = []
        for entry in entries {
            var rawUrls: [String] = []
            if let arr = entry["urls"] as? [String] {
                rawUrls.append(contentsOf: arr)
            } else if let anyArr = entry["urls"] as? [Any] {
                rawUrls.append(contentsOf: anyArr.compactMap { $0 as? String })
            } else if let single = entry["urls"] as? String, !single.isEmpty {
                rawUrls.append(single)
            } else if let legacyUrl = entry["url"] as? String, !legacyUrl.isEmpty {
                rawUrls.append(legacyUrl)
            }

            let username = entry.string("username")
            let credential = entry.string("credential")
            let hadTurnContext = !username.isEmpty || !credential.isEmpty || rawUrls.contains {
                let l = $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return l.hasPrefix("turn:") || l.hasPrefix("turns:")
            }

            var filteredUrls = rawUrls
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !isBlockedCloudflareTurnUrl($0) }

            if hadTurnContext {
                for canonicalUrl in canonicalTurnUrls where !filteredUrls.contains(canonicalUrl) {
                    filteredUrls.append(canonicalUrl)
                }
            }

            guard !filteredUrls.isEmpty else { continue }
            var nextEntry: [String: Any] = ["urls": filteredUrls]
            if !username.isEmpty { nextEntry["username"] = username }
            if !credential.isEmpty { nextEntry["credential"] = credential }
            sanitized.append(nextEntry)
        }
        return sanitized
    }

    private func fetchRtcIceServers(inlinePayload: [String: Any]?) async -> [[String: Any]] {
        if let inline = inlinePayload {
            let arr = inline.dictArray("ice_servers").isEmpty ? inline.dictArray("iceServers") : inline.dictArray("ice_servers")
            let clean = Self.sanitizeIceServerEntries(arr)
            if !clean.isEmpty { return clean }
        }
        for ep in ["v1/rtc/calls/ice-servers", "messenger/rtc-config"] {
            if let res = try? await DriverAPIClient.shared.get(ep) {
                let dataNode = res.dict("data") ?? res
                let arr = !dataNode.dictArray("ice_servers").isEmpty
                    ? dataNode.dictArray("ice_servers")
                    : (!dataNode.dictArray("iceServers").isEmpty ? dataNode.dictArray("iceServers") : res.dictArray("ice_servers"))
                let clean = Self.sanitizeIceServerEntries(arr)
                if !clean.isEmpty { return clean }
            }
        }
        return [
            ["urls": [
                "stun:stun.l.google.com:19302",
                "stun:stun1.l.google.com:19302",
                "turns:turn.livekit.lipslay.ae:8443?transport=tcp",
                "turns:turn.livekit.lipslay.ae:8443?transport=udp",
                "turn:46.224.219.190:443?transport=udp",
                "turn:46.224.219.190:3479?transport=udp",
                "turn:46.224.219.190:3479?transport=tcp"
            ]]
        ]
    }

    private func setupPeerConnection(isVideo: Bool, inlineIcePayload: [String: Any]?) async {
        #if canImport(WebRTC)
        guard let factory = peerFactory else { return }
        closePeerConnectionOnly()

        let rawServers = await fetchRtcIceServers(inlinePayload: inlineIcePayload)
        var rtcIceServers: [RTCIceServer] = []
        for entry in rawServers {
            var urlList: [String] = []
            if let arr = entry["urls"] as? [String] {
                urlList.append(contentsOf: arr.filter { !$0.isEmpty && !Self.isBlockedCloudflareTurnUrl($0) })
            } else if let anyArr = entry["urls"] as? [Any] {
                urlList.append(contentsOf: anyArr.compactMap { $0 as? String }.filter { !$0.isEmpty && !Self.isBlockedCloudflareTurnUrl($0) })
            } else if let single = entry["urls"] as? String, !single.isEmpty, !Self.isBlockedCloudflareTurnUrl(single) {
                urlList.append(single)
            } else if let legacyUrl = entry["url"] as? String, !legacyUrl.isEmpty, !Self.isBlockedCloudflareTurnUrl(legacyUrl) {
                urlList.append(legacyUrl)
            }
            guard !urlList.isEmpty else { continue }
            let username = entry.string("username")
            let credential = entry.string("credential")
            if !username.isEmpty || !credential.isEmpty {
                rtcIceServers.append(RTCIceServer(urlStrings: urlList, username: username, credential: credential))
            } else {
                rtcIceServers.append(RTCIceServer(urlStrings: urlList))
            }
        }
        if rtcIceServers.isEmpty {
            rtcIceServers.append(RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"] + Self.canonicalTurnUrls))
        }

        let rtcConfig = RTCConfiguration()
        rtcConfig.sdpSemantics = .unifiedPlan
        rtcConfig.continualGatheringPolicy = .gatherContinually
        rtcConfig.iceServers = rtcIceServers

        let constraints = RTCMediaConstraints(
            mandatoryConstraints: nil,
            optionalConstraints: ["DtlsSrtpKeyAgreement": "true"]
        )

        guard let pc = factory.peerConnection(with: rtcConfig, constraints: constraints, delegate: peerDelegateProxy) else {
            return
        }
        self.peerConnection = pc

        let audioConstraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let audioSource = factory.audioSource(with: audioConstraints)
        let audioTrack = factory.audioTrack(with: audioSource, trackId: "audio0")
        audioTrack.isEnabled = !isMuted
        pc.add(audioTrack, streamIds: ["stream0"])
        self.localAudioTrack = audioTrack

        if isVideo {
            _ = ensureLocalVideoTrack()
        }
        #endif
    }

    #if canImport(WebRTC)
    @discardableResult
    private func ensureLocalVideoTrack() -> Bool {
        guard let factory = peerFactory, let pc = peerConnection else { return false }
        if let existing = localVideoTrack {
            existing.isEnabled = !isOnHold
            if videoCapturer == nil, let vSource = videoSource {
                videoCapturer = RTCCameraVideoCapturer(delegate: vSource)
            }
            startCameraCapture(front: isUsingFrontCamera)
            return false
        }
        let vSource = factory.videoSource()
        let vCapturer = RTCCameraVideoCapturer(delegate: vSource)
        let vTrack = factory.videoTrack(with: vSource, trackId: "video0")
        vTrack.isEnabled = !isOnHold
        pc.add(vTrack, streamIds: ["stream0"])
        self.videoSource = vSource
        self.videoCapturer = vCapturer
        self.localVideoTrack = vTrack
        startCameraCapture(front: isUsingFrontCamera)
        return true
    }

    private func startCameraCapture(front: Bool) {
        guard let capturer = videoCapturer else { return }
        let targetPos: AVCaptureDevice.Position = front ? .front : .back
        let devices = RTCCameraVideoCapturer.captureDevices()
        guard let device = devices.first(where: { $0.position == targetPos }) ?? devices.first else { return }

        let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
        let chosenFormat = formats.min(by: { f1, f2 in
            let d1 = CMVideoFormatDescriptionGetDimensions(f1.formatDescription)
            let d2 = CMVideoFormatDescriptionGetDimensions(f2.formatDescription)
            let diff1 = abs(Int(d1.width) - 1280) + abs(Int(d1.height) - 720)
            let diff2 = abs(Int(d2.width) - 1280) + abs(Int(d2.height) - 720)
            return diff1 < diff2
        }) ?? formats.last

        guard let format = chosenFormat else { return }
        let maxFps = format.videoSupportedFrameRateRanges.map { Int($0.maxFrameRate) }.max() ?? 30
        let fps = min(30, max(15, maxFps))
        capturer.startCapture(with: device, format: format, fps: fps)
    }

    func attachRemoteVideoTrack(_ track: RTCVideoTrack) {
        self.remoteVideoTrack = track
        self.isRemoteVideoEnabled = true
    }

    func handleIceConnectionStateChange(_ state: RTCIceConnectionState) {
        switch state {
        case .connected, .completed:
            iceWatchdogTask?.cancel()
            iceWatchdogTask = nil
            outgoingTimeoutTask?.cancel()
            outgoingTimeoutTask = nil
            stopRingtonePlayback()
            if phase != .connected {
                phase = .connected
                statusSubtitle = "Connected"
                if let sess = activeSession {
                    if sess.isOutgoing {
                        cxProvider.reportOutgoingCall(with: sess.callUUID, connectedAt: Date())
                    }
                    startSessionRenewalTimer(callId: sess.callId)
                }
                startDurationTimer()
            }
        case .disconnected, .failed:
            if let callId = activeSession?.callId, !callId.isEmpty {
                startIceRestartWatchdog(callId: callId)
            }
        case .closed:
            break
        default:
            break
        }
    }
    #endif

    // MARK: - 8.5s ICE Restart Watchdog & Offer Generation
    private func startIceRestartWatchdog(callId: String) {
        iceWatchdogTask?.cancel()
        iceWatchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 8_500_000_000)
            guard let self, !Task.isCancelled else { return }
            guard self.hasActiveCall, self.phase != .connected, self.activeSession?.callId == callId else { return }
            if self.activeSession?.isOutgoing == false {
                _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/signal", body: [
                    "type": "ice_restart_request",
                    "reason": "ice_timeout"
                ])
            } else {
                await self.createAndSendLocalOffer(callId: callId, iceRestart: true)
            }
        }
    }

    private func generateAndSetLocalOfferSdp(iceRestart: Bool) async -> String {
        #if canImport(WebRTC)
        guard let pc = peerConnection else { return "" }
        let wantsVideo = (activeSession?.isVideo ?? false) || isVideoEnabled || localVideoTrack != nil
        var mandatory: [String: String] = [
            "OfferToReceiveAudio": "true",
            "OfferToReceiveVideo": wantsVideo ? "true" : "false"
        ]
        if iceRestart {
            mandatory["IceRestart"] = "true"
        }
        let constraints = RTCMediaConstraints(mandatoryConstraints: mandatory, optionalConstraints: nil)
        let rawDesc: RTCSessionDescription? = await withCheckedContinuation { cont in
            pc.offer(for: constraints) { desc, _ in
                cont.resume(returning: desc)
            }
        }
        guard let rawDesc else { return "" }
        let normalizedSdp = normalizeSdpCRLF(rawDesc.sdp)
        guard !normalizedSdp.isEmpty else { return "" }
        let normalizedDesc = RTCSessionDescription(type: .offer, sdp: normalizedSdp)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.setLocalDescription(normalizedDesc) { _ in
                cont.resume()
            }
        }
        return normalizedSdp
        #else
        return ""
        #endif
    }

    private func createAndSendLocalOffer(callId: String, iceRestart: Bool, signalTypeOverride: String? = nil) async {
        guard !callId.isEmpty else { return }
        let normalizedSdp = await generateAndSetLocalOfferSdp(iceRestart: iceRestart)
        guard !normalizedSdp.isEmpty else { return }
        let signalType = signalTypeOverride ?? (iceRestart ? "renegotiate" : "offer")
        _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/signal", body: [
            "type": signalType,
            "sdp": normalizedSdp,
            "offer_sdp": normalizedSdp
        ])
    }

    func sendLocalIceCandidate(sdp: String, sdpMid: String, sdpMLineIndex: Int) async {
        guard hasActiveCall else { return }
        let candidateObj: [String: Any] = [
            "candidate": sdp,
            "sdpMid": sdpMid,
            "sdpMLineIndex": sdpMLineIndex
        ]
        if let callId = activeSession?.callId, !callId.isEmpty {
            _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/signal", body: [
                "type": "ice",
                "candidate": candidateObj,
                "ice_candidate": candidateObj
            ])
        } else {
            #if canImport(WebRTC)
            pendingLocalCandidates.append(candidateObj)
            #endif
        }
    }

    private func flushPendingLocalIceCandidates(callId: String) async {
        #if canImport(WebRTC)
        guard !callId.isEmpty, !pendingLocalCandidates.isEmpty else { return }
        let buffered = pendingLocalCandidates
        pendingLocalCandidates.removeAll()
        for candidateObj in buffered {
            _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/signal", body: [
                "type": "ice",
                "candidate": candidateObj,
                "ice_candidate": candidateObj
            ])
        }
        #endif
    }

    // MARK: - Signal Polling (`?since=\(lastSeq)` + Strict `callee_ringing` Gate)
    private func startSignalPollingLoop(callId: String) {
        signalPollTask?.cancel()
        signalPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.hasActiveCall, self.activeSession?.callId == callId else { break }
                await self.pollCallSignalsOnce(callId: callId)
                let intervalNs: UInt64 = (self.phase == .connected) ? 1_200_000_000 : 850_000_000
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }
    }

    private func pollCallSignalsOnce(callId: String) async {
        guard !callId.isEmpty else { return }
        let isCalleeAwaitingOffer = (activeSession?.isOutgoing == false) && !hasSetRemoteDescription
        let effectiveSince = isCalleeAwaitingOffer ? 0 : lastSignalSeq
        guard let res = try? await DriverAPIClient.shared.get(
            "messenger/calls/\(callId)/signals",
            query: ["since": "\(effectiveSince)"]
        ) else {
            return
        }

        let topSeq = res.int("seq")

        let callNode = res.dict("call") ?? res.dict("data")
        let callState = res.string(
            "call_status",
            fallback: res.string("state", fallback: callNode?.string("status") ?? "")
        ).lowercased()

        if ["ended", "rejected", "reject", "declined", "missed", "timeout", "no_answer", "busy", "cancelled", "canceled"].contains(callState) {
            await teardownCall(notifyBackend: false, reason: callState)
            return
        }

        // Only switch from "Calling…" -> "Ringing…" when callee_ringing is confirmed!
        let calleeRinging = res.bool("callee_ringing", fallback: callNode?.bool("callee_ringing") ?? false)
        if phase == .outgoingDialing && (calleeRinging || (callState == "ringing" && calleeRinging)) {
            markOutgoingCalleeRinging()
        }

        // Apply inline offer_sdp (for >2.8 KB PushKit-stripped offers) or answer_sdp at call-level
        if !hasSetRemoteDescription {
            if activeSession?.isOutgoing == false {
                let inlineOffer = res.string("offer_sdp", fallback: callNode?.string("offer_sdp") ?? "")
                if !inlineOffer.isEmpty {
                    await handleRemoteOffer(callId: callId, sdp: inlineOffer)
                }
            } else {
                let inlineAnswer = res.string("answer_sdp", fallback: callNode?.string("answer_sdp") ?? "")
                if !inlineAnswer.isEmpty {
                    await handleRemoteAnswer(sdp: inlineAnswer)
                }
            }
        }

        let myUserId = DriverSessionStore.shared.userId
        let signals = res.dictArray("signals")

        for sig in signals {
            let sigSeq = sig.int("seq", fallback: sig.int("id"))
            let fromUserId = sig.int("from_user_id", fallback: sig.int("sender_id", fallback: sig.int("user_id")))
            if myUserId > 0 && fromUserId == myUserId {
                if hasSetRemoteDescription && sigSeq > lastSignalSeq {
                    lastSignalSeq = sigSeq
                }
                continue
            }

            let sigType = sig.string("type").lowercased()
            switch sigType {
            case "ringing":
                if phase == .outgoingDialing {
                    markOutgoingCalleeRinging()
                }
            case "offer", "renegotiate":
                let sdpStr = extractSdpString(from: sig, fallbackKey: "offer_sdp")
                if sigType == "renegotiate" && (sig.bool("is_video") || sig.bool("video_enabled") || sdpStr.contains("m=video")) {
                    if var sess = activeSession, !sess.isVideo {
                        sess.isVideo = true
                        activeSession = sess
                    }
                    isRemoteVideoEnabled = true
                }
                if !sdpStr.isEmpty {
                    await handleRemoteOffer(callId: callId, sdp: sdpStr)
                }
            case "video_upgrade_request":
                if var sess = activeSession, !sess.isVideo {
                    sess.isVideo = true
                    activeSession = sess
                }
                isRemoteVideoEnabled = true
                let sdpStr = extractSdpString(from: sig, fallbackKey: "offer_sdp")
                if !sdpStr.isEmpty {
                    await handleRemoteOffer(callId: callId, sdp: sdpStr)
                }
                _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/signal", body: [
                    "type": "video_upgrade_response",
                    "accepted": true,
                    "video_enabled": isVideoEnabled
                ])
            case "video_upgrade_response":
                let accepted = sig.bool("accepted", fallback: true)
                if sig["video_enabled"] != nil || sig["enabled"] != nil {
                    isRemoteVideoEnabled = sig.bool("video_enabled", fallback: sig.bool("enabled"))
                }
                let ansSdp = extractSdpString(from: sig, fallbackKey: "answer_sdp")
                if !ansSdp.isEmpty {
                    await handleRemoteAnswer(sdp: ansSdp)
                } else if accepted, isVideoEnabled {
                    #if canImport(WebRTC)
                    if let pc = peerConnection, pc.signalingState == .stable {
                        await createAndSendLocalOffer(callId: callId, iceRestart: false, signalTypeOverride: "renegotiate")
                    }
                    #endif
                }
            case "ice_restart_request":
                if activeSession?.isOutgoing == true {
                    await createAndSendLocalOffer(callId: callId, iceRestart: true)
                }
            case "answer":
                let sdpStr = extractSdpString(from: sig, fallbackKey: "answer_sdp")
                if !sdpStr.isEmpty {
                    await handleRemoteAnswer(sdp: sdpStr)
                }
            case "ice":
                await handleRemoteIceSignal(sig)
            case "hold_state":
                isRemoteOnHold = sig.bool("on_hold", fallback: sig.bool("held"))
            case "mute_state":
                isRemoteMuted = sig.bool("muted")
            case "video_state":
                isRemoteVideoEnabled = sig.bool("video_enabled", fallback: sig.bool("enabled"))
            case "hangup", "end", "ended", "reject", "rejected", "declined", "busy", "missed", "timeout", "no_answer", "cancelled", "canceled":
                let reasonHint = sig.string("reason").isEmpty ? sigType : sig.string("reason")
                let resolvedReason = ["declined", "rejected", "reject", "busy", "missed", "timeout", "no_answer"].contains(sigType) ? sigType : reasonHint
                await teardownCall(notifyBackend: false, reason: resolvedReason)
                return
            default:
                break
            }

            if hasSetRemoteDescription && sigSeq > lastSignalSeq {
                lastSignalSeq = sigSeq
            }
        }

        if hasSetRemoteDescription && topSeq > lastSignalSeq {
            lastSignalSeq = topSeq
        }
    }

    private func extractSdpString(from sig: [String: Any], fallbackKey: String) -> String {
        if let sdpDict = sig["sdp"] as? [String: Any] {
            return sdpDict.string("sdp")
        }
        let direct = sig.string("sdp")
        if !direct.isEmpty { return direct }
        return sig.string(fallbackKey)
    }

    private func handleRemoteOffer(callId: String, sdp: String) async {
        #if canImport(WebRTC)
        let normalizedOffer = normalizeSdpCRLF(sdp)
        guard !normalizedOffer.isEmpty else { return }
        if hasSetRemoteDescription && normalizedOffer == lastRemoteOfferSdp {
            return
        }
        if peerConnection == nil, let sess = activeSession {
            await setupPeerConnection(isVideo: sess.isVideo, inlineIcePayload: nil)
        }
        guard let pc = peerConnection else { return }
        if pc.signalingState == .haveLocalOffer {
            let rollbackDesc = RTCSessionDescription(type: .rollback, sdp: "")
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                pc.setLocalDescription(rollbackDesc) { _ in
                    cont.resume()
                }
            }
        }
        let remoteDesc = RTCSessionDescription(type: .offer, sdp: normalizedOffer)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.setRemoteDescription(remoteDesc) { _ in
                cont.resume()
            }
        }
        lastRemoteOfferSdp = normalizedOffer
        hasSetRemoteDescription = true
        await flushQueuedRemoteCandidates()

        // Only generate SDP answer once user has accepted (or if renegotiating mid-call)
        guard phase == .connecting || phase == .connected else { return }
        await generateAndSendAnswer(callId: callId, normalizedOffer: normalizedOffer)
        #endif
    }

    #if canImport(WebRTC)
    private func generateAndSendAnswer(callId: String, normalizedOffer: String? = nil) async {
        guard let pc = peerConnection, !callId.isEmpty else { return }
        let effectiveOffer = normalizedOffer ?? lastRemoteOfferSdp
        let wantsVideo = effectiveOffer.contains("m=video") || (activeSession?.isVideo ?? false) || isVideoEnabled
        let constraints = RTCMediaConstraints(
            mandatoryConstraints: [
                "OfferToReceiveAudio": "true",
                "OfferToReceiveVideo": wantsVideo ? "true" : "false"
            ],
            optionalConstraints: nil
        )
        let answerDesc: RTCSessionDescription? = await withCheckedContinuation { cont in
            pc.answer(for: constraints) { desc, _ in
                cont.resume(returning: desc)
            }
        }
        guard let answerDesc else { return }
        let normalizedAnswer = normalizeSdpCRLF(answerDesc.sdp)
        guard !normalizedAnswer.isEmpty else { return }
        let normalizedLocal = RTCSessionDescription(type: .answer, sdp: normalizedAnswer)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.setLocalDescription(normalizedLocal) { _ in
                cont.resume()
            }
        }
        if phase != .connected {
            _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/accept", body: [
                "answer_sdp": normalizedAnswer,
                "sdp": normalizedAnswer
            ])
        }
        _ = try? await DriverAPIClient.shared.post("messenger/calls/\(callId)/signal", body: [
            "type": "answer",
            "sdp": normalizedAnswer,
            "answer_sdp": normalizedAnswer
        ])
    }
    #endif

    private func handleRemoteAnswer(sdp: String) async {
        #if canImport(WebRTC)
        let normalizedAnswer = normalizeSdpCRLF(sdp)
        guard let pc = peerConnection, !normalizedAnswer.isEmpty else { return }
        stopRingtonePlayback()
        let remoteDesc = RTCSessionDescription(type: .answer, sdp: normalizedAnswer)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pc.setRemoteDescription(remoteDesc) { _ in
                cont.resume()
            }
        }
        hasSetRemoteDescription = true
        await flushQueuedRemoteCandidates()

        if pc.iceConnectionState == .connected || pc.iceConnectionState == .completed {
            handleIceConnectionStateChange(pc.iceConnectionState)
        } else if phase == .outgoingDialing {
            phase = .connecting
            statusSubtitle = "Connecting…"
        }
        #endif
    }

    private func handleRemoteIceSignal(_ sig: [String: Any]) async {
        #if canImport(WebRTC)
        var candidateEntries: [[String: Any]] = []

        let topBatch = sig.dictArray("batch")
        let topCandidates = sig.dictArray("candidates")
        if !topBatch.isEmpty { candidateEntries.append(contentsOf: topBatch) }
        if !topCandidates.isEmpty { candidateEntries.append(contentsOf: topCandidates) }

        if let candDict = sig.dict("candidate") ?? sig.dict("ice_candidate") {
            let nestedBatch = candDict.dictArray("batch")
            let nestedCandidates = candDict.dictArray("candidates")
            if !nestedBatch.isEmpty { candidateEntries.append(contentsOf: nestedBatch) }
            if !nestedCandidates.isEmpty { candidateEntries.append(contentsOf: nestedCandidates) }
            if nestedBatch.isEmpty && nestedCandidates.isEmpty {
                candidateEntries.append(candDict)
            }
        } else if candidateEntries.isEmpty {
            let arrCand = sig.dictArray("candidate")
            if !arrCand.isEmpty {
                candidateEntries.append(contentsOf: arrCand)
            } else {
                candidateEntries.append(sig)
            }
        }

        for entry in candidateEntries {
            let sdpStr = entry.string("candidate", fallback: entry.string("sdp"))
            guard !sdpStr.isEmpty else { continue }
            let sdpMid = entry.string("sdpMid", fallback: entry.string("sdp_mid", fallback: "0"))
            let mLineIdx = Int32(entry.int("sdpMLineIndex", fallback: entry.int("sdp_m_line_index", fallback: 0)))
            let rtcCand = RTCIceCandidate(sdp: sdpStr, sdpMLineIndex: mLineIdx, sdpMid: sdpMid)
            if hasSetRemoteDescription, let pc = peerConnection {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    pc.add(rtcCand) { _ in
                        cont.resume()
                    }
                }
            } else {
                queuedRemoteCandidates.append(rtcCand)
            }
        }
        #endif
    }

    #if canImport(WebRTC)
    private func flushQueuedRemoteCandidates() async {
        guard let pc = peerConnection, !queuedRemoteCandidates.isEmpty else { return }
        let pending = queuedRemoteCandidates
        queuedRemoteCandidates.removeAll()
        for cand in pending {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                pc.add(cand) { _ in
                    cont.resume()
                }
            }
        }
    }
    #endif

    // MARK: - Audio Session, Bundled `ringtone.wav`, Timer & Terminal Status Cleanup
    func configureAudioSessionForCall() {
        let session = AVAudioSession.sharedInstance()
        let isVid = (activeSession?.isVideo ?? false) || isVideoEnabled
        let mode: AVAudioSession.Mode = isVid ? .videoChat : .voiceChat
        var options: AVAudioSession.CategoryOptions = [.allowBluetoothHFP]
        if isVid {
            options.insert(.defaultToSpeaker)
        }
        try? session.setCategory(.playAndRecord, mode: mode, options: options)
        try? session.setActive(true)
        let hasExternalRoute = session.currentRoute.outputs.contains {
            [.bluetoothHFP, .bluetoothA2DP, .bluetoothLE, .headphones, .headsetMic, .carAudio].contains($0.portType)
        }
        if hasExternalRoute {
            isSpeakerOn = false
            try? session.overrideOutputAudioPort(.none)
        } else {
            try? session.overrideOutputAudioPort(isSpeakerOn ? .speaker : .none)
        }
        #if canImport(WebRTC)
        RTCAudioSession.sharedInstance().audioSessionDidActivate(session)
        RTCAudioSession.sharedInstance().isAudioEnabled = true
        #endif
    }

    private func syncSpeakerStateWithAudioRoute() {
        guard hasActiveCall else { return }
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let hasSpeaker = outputs.contains { $0.portType == .builtInSpeaker }
        let hasExternalRoute = outputs.contains {
            [.bluetoothHFP, .bluetoothA2DP, .bluetoothLE, .headphones, .headsetMic, .carAudio].contains($0.portType)
        }
        if hasExternalRoute {
            if isSpeakerOn { isSpeakerOn = false }
        } else if isSpeakerOn != hasSpeaker {
            isSpeakerOn = hasSpeaker
        }
    }

    private func startRingtonePlayback() {
        stopRingtonePlayback()
        if let wavURL = Bundle.main.url(forResource: "ringtone", withExtension: "wav") {
            do {
                if phase == .idle || phase == .incomingRinging {
                    let session = AVAudioSession.sharedInstance()
                    try? session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP, .defaultToSpeaker])
                    try? session.setActive(true)
                }
                let player = try AVAudioPlayer(contentsOf: wavURL)
                player.numberOfLoops = -1
                player.volume = 0.85
                player.prepareToPlay()
                player.play()
                self.ringtonePlayer = player
                return
            } catch {}
        }
        DriverSynthesizedRingtone.shared.startRinging()
    }

    private func stopRingtonePlayback() {
        ringtonePlayer?.stop()
        ringtonePlayer = nil
        DriverSynthesizedRingtone.shared.stopRinging()
    }

    private func startDurationTimer() {
        durationTimerTask?.cancel()
        durationTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled, self.phase == .connected else { break }
                self.callDurationSeconds += 1
            }
        }
    }

    private func closePeerConnectionOnly() {
        lastRemoteOfferSdp = ""
        #if canImport(WebRTC)
        videoCapturer?.stopCapture()
        videoCapturer = nil
        videoSource = nil
        localVideoTrack = nil
        remoteVideoTrack = nil
        localAudioTrack = nil
        queuedRemoteCandidates.removeAll()
        pendingLocalCandidates.removeAll()
        peerConnection?.close()
        peerConnection = nil
        #endif
    }

    private static func classifyTerminalReason(_ raw: String) -> (subtitle: String, holdForBriefDisplay: Bool, cxReason: CXCallEndedReason) {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["declined", "rejected", "reject", "call_declined", "call_rejected"].contains(lower) {
            return ("Call Declined", true, .declinedElsewhere)
        }
        if ["missed", "timeout", "no_answer", "no answer", "unanswered", "expired"].contains(lower) {
            return ("No Answer", true, .unanswered)
        }
        if ["busy", "line_busy", "user_busy"].contains(lower) {
            return ("Line Busy", true, .unanswered)
        }
        return (raw.isEmpty ? "Call ended" : raw, false, .remoteEnded)
    }

    private func teardownCall(notifyBackend: Bool, reason: String) async {
        signalPollTask?.cancel()
        signalPollTask = nil
        durationTimerTask?.cancel()
        durationTimerTask = nil
        iceWatchdogTask?.cancel()
        iceWatchdogTask = nil
        outgoingTimeoutTask?.cancel()
        outgoingTimeoutTask = nil
        sessionRenewTask?.cancel()
        sessionRenewTask = nil
        stopRingtonePlayback()

        let oldSession = activeSession
        isOnHold = false
        isRemoteOnHold = false
        isRemoteMuted = false

        closePeerConnectionOnly()

        let terminal = Self.classifyTerminalReason(reason)

        if let old = oldSession {
            if !old.callId.isEmpty {
                handledCallIds.insert(old.callId)
            }
            cxProvider.reportCall(with: old.callUUID, endedAt: Date(), reason: terminal.cxReason)
            if notifyBackend && !old.callId.isEmpty {
                _ = try? await DriverAPIClient.shared.post("messenger/calls/\(old.callId)/signal", body: ["type": "hangup"])
                _ = try? await DriverAPIClient.shared.post("messenger/calls/\(old.callId)/end")
            }
        }

        #if canImport(WebRTC)
        RTCAudioSession.sharedInstance().isAudioEnabled = false
        #endif
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        if terminal.holdForBriefDisplay, let old = oldSession {
            phase = .ended
            isMinimized = false
            statusSubtitle = terminal.subtitle
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            if activeSession?.callUUID == old.callUUID && phase == .ended {
                activeSession = nil
                phase = .idle
                callDurationSeconds = 0
            }
        } else {
            activeSession = nil
            phase = .idle
            isMinimized = false
            callDurationSeconds = 0
            statusSubtitle = terminal.subtitle
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted:
                return true
            case .undetermined:
                return await AVAudioApplication.requestRecordPermission()
            default:
                return false
            }
        } else {
            return true
        }
    }

    private func requestCameraPermission() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        default:
            return false
        }
    }
}

// MARK: - Root-Hoisted Green Minimize Return Bar (`LipslayDriverApp.swift`)
struct DriverMinimizedCallReturnBar: View {
    @ObservedObject var voip = DriverVoipCallManager.shared

    var body: some View {
        if let sess = voip.activeSession, voip.hasActiveCall && voip.isMinimized {
            HStack(spacing: 10) {
                Circle()
                    .fill(Color.white)
                    .frame(width: 8, height: 8)

                Image(systemName: sess.isVideo ? "video.fill" : "phone.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.white)

                VStack(alignment: .leading, spacing: 1) {
                    Text(sess.peerName)
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(voip.phase == .connected
                         ? (voip.isOnHold ? "On Hold · \(voip.formattedDuration)" : "Connected · \(voip.formattedDuration)")
                         : voip.statusSubtitle)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.92))
                }

                Spacer()

                Button {
                    voip.hangupActiveCallUI()
                } label: {
                    Image(systemName: "phone.down.fill")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(7)
                        .background(DriverPalette.danger)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.04, green: 0.60, blue: 0.42), DriverPalette.emerald],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .clipShape(Capsule())
            .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .contentShape(Capsule())
            .onTapGesture {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                    voip.isMinimized = false
                }
            }
        }
    }
}

// MARK: - Full-Screen WebRTC + CallKit Call Overlay View
struct DriverVoipCallFullScreenView: View {
    @ObservedObject var voip = DriverVoipCallManager.shared
    @State private var showSecurityAlert = false

    // Connected status Emerald `#34D399`
    private static let connectedEmerald = Color(red: 0.204, green: 0.827, blue: 0.600)

    var body: some View {
        ZStack {
            DriverTheme.background.ignoresSafeArea()

            if let sess = voip.activeSession {
                // Full-bleed Remote Video when video call is connected
                if (sess.isVideo || voip.remoteVideoTrack != nil) && voip.isRemoteVideoEnabled, voip.remoteVideoTrack != nil {
                    DriverRTCVideoView(track: voip.remoteVideoTrack, mirror: false)
                        .ignoresSafeArea()
                }

                // Subtle legibility gradient
                LinearGradient(
                    colors: [Color.black.opacity(0.65), Color.clear, Color.black.opacity(0.82)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)

                VStack(spacing: 16) {
                    // Top Bar: Minimize + Encrypted Badge
                    HStack {
                        if voip.phase != .ended {
                            Button {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                                    voip.isMinimized = true
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "chevron.down")
                                    Text("Minimize")
                                }
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color.white.opacity(0.16))
                                .clipShape(Capsule())
                            }
                        }

                        Spacer()

                        Button {
                            showSecurityAlert = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "lock.shield.fill")
                                Text("Encrypted")
                            }
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Self.connectedEmerald)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.4))
                            .clipShape(Capsule())
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)

                    Spacer()

                    // Center Caller / Peer Identity (shown when voice call or before remote video arrives)
                    if voip.remoteVideoTrack == nil || !voip.isRemoteVideoEnabled {
                        DriverAvatarView(url: sess.peerAvatar, name: sess.peerName, size: 102)
                            .overlay(Circle().stroke(voip.phase == .ended ? DriverPalette.coral : Self.connectedEmerald, lineWidth: 3))
                            .shadow(color: .black.opacity(0.4), radius: 12)
                    }

                    Text(sess.peerName)
                        .font(.title2.bold())
                        .foregroundStyle(.white)

                    Text(statusLineText)
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(statusLineColor)

                    if voip.isRemoteMuted && voip.phase == .connected {
                        Label("Peer microphone muted", systemImage: "mic.slash.fill")
                            .font(.caption2.bold())
                            .foregroundStyle(DriverPalette.amber)
                    }

                    Spacer()

                    // Local Camera PiP Preview
                    if voip.isVideoEnabled, voip.localVideoTrack != nil, voip.phase != .ended {
                        HStack {
                            Spacer()
                            DriverRTCVideoView(track: voip.localVideoTrack, mirror: voip.isUsingFrontCamera)
                                .frame(width: 108, height: 152)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(Color.white.opacity(0.5), lineWidth: 1.5)
                                )
                                .shadow(color: .black.opacity(0.45), radius: 10)
                                .padding(.trailing, 18)
                        }
                    }

                    // Bottom Action Bar: Ended Brief Status vs Incoming Accept/Decline vs Active WebRTC Controls
                    if voip.phase == .ended {
                        Text(voip.statusSubtitle)
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.white.opacity(0.75))
                            .padding(.bottom, 44)
                    } else if voip.phase == .incomingRinging && !sess.isOutgoing {
                        HStack(spacing: 56) {
                            Button {
                                voip.declineIncomingCallUI()
                            } label: {
                                VStack(spacing: 8) {
                                    Circle()
                                        .fill(DriverPalette.danger)
                                        .frame(width: 68, height: 68)
                                        .overlay(Image(systemName: "phone.down.fill").font(.title2.bold()).foregroundStyle(.white))
                                    Text("Decline")
                                        .font(.caption.bold())
                                        .foregroundStyle(.white)
                                }
                            }

                            Button {
                                voip.acceptIncomingCallUI()
                            } label: {
                                VStack(spacing: 8) {
                                    Circle()
                                        .fill(DriverPalette.emerald)
                                        .frame(width: 68, height: 68)
                                        .overlay(Image(systemName: sess.isVideo ? "video.fill" : "phone.fill").font(.title2.bold()).foregroundStyle(.white))
                                    Text("Accept")
                                        .font(.caption.bold())
                                        .foregroundStyle(.white)
                                }
                            }
                        }
                        .padding(.bottom, 40)
                    } else {
                        VStack(spacing: 16) {
                            HStack(spacing: 18) {
                                controlCircle(
                                    icon: voip.isMuted ? "mic.slash.fill" : "mic.fill",
                                    label: voip.isMuted ? "Unmute" : "Mute",
                                    active: voip.isMuted
                                ) {
                                    voip.toggleMute()
                                }

                                controlCircle(
                                    icon: voip.isSpeakerOn ? "speaker.wave.3.fill" : "speaker.wave.1.fill",
                                    label: voip.isSpeakerOn ? "Speaker" : "Earpiece",
                                    active: voip.isSpeakerOn
                                ) {
                                    voip.toggleSpeaker()
                                }

                                VStack(spacing: 4) {
                                    ZStack {
                                        Circle()
                                            .fill(DriverTheme.surfaceElevated)
                                            .frame(width: 50, height: 50)
                                        DriverSystemAudioRoutePicker()
                                            .frame(width: 40, height: 40)
                                    }
                                    Text("Audio")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.88))
                                }

                                controlCircle(
                                    icon: voip.isOnHold ? "play.fill" : "pause.fill",
                                    label: voip.isOnHold ? "Resume" : "Hold",
                                    active: voip.isOnHold
                                ) {
                                    voip.toggleHold()
                                }
                            }

                            HStack(spacing: 22) {
                                controlCircle(
                                    icon: voip.isVideoEnabled ? "video.fill" : "video.slash.fill",
                                    label: voip.isVideoEnabled ? "Cam On" : "Cam Off",
                                    active: voip.isVideoEnabled
                                ) {
                                    voip.toggleVideo()
                                }

                                if voip.isVideoEnabled {
                                    controlCircle(
                                        icon: "arrow.triangle.2.circlepath.camera.fill",
                                        label: "Flip",
                                        active: !voip.isUsingFrontCamera
                                    ) {
                                        voip.flipCamera()
                                    }
                                }

                                Button {
                                    voip.hangupActiveCallUI()
                                } label: {
                                    VStack(spacing: 4) {
                                        Circle()
                                            .fill(DriverPalette.danger)
                                            .frame(width: 58, height: 58)
                                            .overlay(
                                                Image(systemName: "phone.down.fill")
                                                    .font(.title3.bold())
                                                    .foregroundStyle(.white)
                                            )
                                        Text("End")
                                            .font(.system(size: 10.5, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                            }
                        }
                        .padding(.bottom, 32)
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .alert("End-to-End Encrypted Call", isPresented: $showSecurityAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Voice & video streams are DTLS-SRTP encrypted via Lipslay WebRTC.")
        }
    }

    private var statusLineText: String {
        if voip.phase == .ended { return voip.statusSubtitle }
        if voip.isOnHold { return "On Hold · \(voip.formattedDuration)" }
        if voip.isRemoteOnHold { return "Peer Placed Call On Hold · \(voip.formattedDuration)" }
        if voip.phase == .connected { return "\(voip.statusSubtitle.isEmpty ? "Connected" : voip.statusSubtitle) · \(voip.formattedDuration)" }
        return voip.statusSubtitle
    }

    private var statusLineColor: Color {
        if voip.phase == .ended {
            return DriverPalette.coral
        }
        if voip.phase == .connected {
            return Self.connectedEmerald
        }
        return .white.opacity(0.92)
    }

    private func controlCircle(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Circle()
                    .fill(active ? DriverPalette.navBlue : DriverTheme.surfaceElevated)
                    .frame(width: 50, height: 50)
                    .overlay(
                        Image(systemName: icon)
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                    )
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
            }
        }
    }
}
