import Foundation
import SwiftUI
import Network
import AVFoundation
import AVKit
import LocalAuthentication
import UIKit

// MARK: - Offline Outbox, Scheduled Call & Broadcast List Models

public struct VCPendingOutboxItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var conversationId: Int
    public var text: String
    public var replyToId: Int?
    public var createdAt: String

    public init(
        id: String = UUID().uuidString,
        conversationId: Int,
        text: String,
        replyToId: Int? = nil,
        createdAt: String = ISO8601DateFormatter().string(from: Date())
    ) {
        self.id = id
        self.conversationId = conversationId
        self.text = text
        self.replyToId = replyToId
        self.createdAt = createdAt
    }
}

public struct VCScheduledCallItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var scheduledAt: String
    public var isVideo: Bool
    public var roomCode: String
    public var shareUrl: String

    public init(
        id: String = UUID().uuidString,
        title: String,
        scheduledAt: String,
        isVideo: Bool,
        roomCode: String,
        shareUrl: String
    ) {
        self.id = id
        self.title = title
        self.scheduledAt = scheduledAt
        self.isVideo = isVideo
        self.roomCode = roomCode
        self.shareUrl = shareUrl
    }
}

public struct VCBroadcastList: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var recipientIds: [Int]
    public var recipientNames: [String]
    public var lastBroadcastText: String
    public var updatedAt: String

    public init(
        id: String = UUID().uuidString,
        name: String,
        recipientIds: [Int],
        recipientNames: [String],
        lastBroadcastText: String = "",
        updatedAt: String = ISO8601DateFormatter().string(from: Date())
    ) {
        self.id = id
        self.name = name
        self.recipientIds = recipientIds
        self.recipientNames = recipientNames
        self.lastBroadcastText = lastBroadcastText
        self.updatedAt = updatedAt
    }
}

// MARK: - NWPathMonitor Instant Reconnect & Network Quality Monitor

@MainActor
public final class VelCallConnectivityMonitor: ObservableObject {
    public static let shared = VelCallConnectivityMonitor()

    @Published public private(set) var isOnline: Bool = true
    @Published public private(set) var interfaceType: String = "Wi-Fi"
    @Published public private(set) var isConstrainedOrExpensive: Bool = false

    public var onConnectivityRestoredOrSwitched: (() -> Void)?

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.velcall.app.nwpath", qos: .utility)
    private var previousOnline: Bool = true
    private var previousInterface: String = "Wi-Fi"

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = (path.status == .satisfied)
            let iface: String
            if path.usesInterfaceType(.wifi) {
                iface = "Wi-Fi"
            } else if path.usesInterfaceType(.cellular) {
                iface = "Cellular"
            } else if path.usesInterfaceType(.wiredEthernet) {
                iface = "Ethernet"
            } else {
                iface = online ? "Online" : "Offline"
            }
            let constrained = path.isConstrained || path.isExpensive

            Task { @MainActor [weak self] in
                guard let self else { return }
                let restored = (!self.previousOnline && online)
                let switched = (self.previousOnline && online && self.previousInterface != iface)
                self.previousOnline = online
                self.previousInterface = iface
                self.isOnline = online
                self.interfaceType = iface
                self.isConstrainedOrExpensive = constrained
                if restored || switched {
                    self.onConnectivityRestoredOrSwitched?()
                }
            }
        }
        monitor.start(queue: queue)
    }
}

// MARK: - Native Face ID / Touch ID / Passcode Biometric Evaluator

public enum VelCallBiometricAuth {
    public static func authenticate(reason: String = "Unlock private VelCall chats") async -> Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        let context = LAContext()
        var authError: NSError?
        let policy: LAPolicy = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &authError)
            ? .deviceOwnerAuthenticationWithBiometrics
            : .deviceOwnerAuthentication
        guard context.canEvaluatePolicy(policy, error: &authError) else {
            return false
        }
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(policy, localizedReason: reason) { success, _ in
                continuation.resume(returning: success)
            }
        }
        #endif
    }
}

// MARK: - Video Call Hardware Torch Boost

public enum VelCallTorchController {
    public static func setTorch(enabled: Bool) -> Bool {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              device.hasTorch else {
            return false
        }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if enabled {
                try device.setTorchModeOn(level: 0.85)
            } else {
                device.torchMode = .off
            }
            return enabled
        } catch {
            return false
        }
    }
}

// MARK: - Native Apple AirPods / Bluetooth / CarPlay Audio Route Picker

public struct VelCallAudioRoutePickerButton: UIViewRepresentable {
    public let tint: UIColor

    public init(tint: Color) {
        self.tint = UIColor(tint)
    }

    public func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = tint
        picker.activeTintColor = tint
        picker.prioritizesVideoDevices = false
        return picker
    }

    public func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tint
        uiView.activeTintColor = tint
    }
}
