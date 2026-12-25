import SwiftUI
import AVFoundation
import UIKit

// MARK: - Global Voice Note Mini-Player (Persists Across Chats + Proximity Ear-Piece Routing)

@MainActor
public final class VelCallGlobalVoicePlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    public static let shared = VelCallGlobalVoicePlayer()

    @Published public var activeMessageId: Int? = nil
    @Published public var activeConversationId: Int? = nil
    @Published public var activeSenderName: String = ""
    @Published public var activeChatTitle: String = ""
    @Published public var isPlaying: Bool = false
    @Published public var playbackRate: Float = 1.0
    @Published public var progress: Double = 0.0
    @Published public var currentTimeSec: Int = 0
    @Published public var durationSec: Int = 0

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var proximityObserver: NSObjectProtocol?
    private var loadTask: Task<Void, Never>?

    private override init() {
        super.init()
    }

    public func togglePlay(message: VCMessage, chatTitle: String) {
        if activeMessageId == message.id, let existing = player {
            if existing.isPlaying {
                existing.pause()
                isPlaying = false
                UIDevice.current.isProximityMonitoringEnabled = false
            } else {
                configureAudioSession(useReceiverEarpiece: UIDevice.current.proximityState)
                existing.enableRate = true
                existing.rate = playbackRate
                existing.play()
                isPlaying = true
                UIDevice.current.isProximityMonitoringEnabled = true
                startTimer()
            }
            return
        }

        guard let rawURL = message.attachmentUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawURL.isEmpty else {
            return
        }

        stop()
        activeMessageId = message.id
        activeConversationId = message.conversationId
        activeSenderName = message.senderName.isEmpty ? chatTitle : message.senderName
        activeChatTitle = chatTitle
        durationSec = max(1, message.voiceDurationSec)

        let targetMsgId = message.id
        loadTask = Task { [weak self] in
            guard let self else { return }
            guard let localURL = await self.resolveLocalAudioFile(rawURL) else {
                if self.activeMessageId == targetMsgId { self.stop() }
                return
            }
            guard !Task.isCancelled, self.activeMessageId == targetMsgId else { return }
            self.beginPlayback(fileURL: localURL)
        }
    }

    private func resolveLocalAudioFile(_ urlString: String) async -> URL? {
        if let cached = VelCallMediaCache.shared.cachedFileURL(for: urlString) {
            return cached
        }
        guard let url = URL(string: urlString) else { return nil }
        if url.isFileURL { return url }
        do {
            let (data, resp) = try await URLSession.shared.data(from: url)
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return nil
            }
            guard !data.isEmpty else { return nil }
            let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("vc_voice_\(abs(urlString.hashValue)).\(ext)")
            try data.write(to: tempURL, options: [.atomic])
            return tempURL
        } catch {
            return nil
        }
    }

    private func beginPlayback(fileURL: URL) {
        do {
            configureAudioSession(useReceiverEarpiece: false)
            let audioPlayer = try AVAudioPlayer(contentsOf: fileURL)
            audioPlayer.delegate = self
            audioPlayer.enableRate = true
            audioPlayer.rate = playbackRate
            audioPlayer.prepareToPlay()
            audioPlayer.play()
            self.player = audioPlayer
            self.isPlaying = true
            if audioPlayer.duration > 0 {
                self.durationSec = max(1, Int(audioPlayer.duration.rounded()))
            }
            enableProximityRouting()
            startTimer()
        } catch {
            stop()
        }
    }

    private func configureAudioSession(useReceiverEarpiece: Bool) {
        let session = AVAudioSession.sharedInstance()
        let opts: AVAudioSession.CategoryOptions = useReceiverEarpiece
            ? [.allowBluetooth, .allowBluetoothA2DP]
            : [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP]
        try? session.setCategory(.playAndRecord, mode: .default, options: opts)
        try? session.setActive(true)
        try? session.overrideOutputAudioPort(useReceiverEarpiece ? .none : .speaker)
    }

    private func enableProximityRouting() {
        UIDevice.current.isProximityMonitoringEnabled = true
        if let obs = proximityObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        proximityObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.proximityStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.configureAudioSession(useReceiverEarpiece: UIDevice.current.proximityState)
            }
        }
    }

    public func cycleSpeed() {
        if playbackRate < 1.25 {
            playbackRate = 1.5
        } else if playbackRate < 1.75 {
            playbackRate = 2.0
        } else {
            playbackRate = 1.0
        }
        if let player {
            player.enableRate = true
            player.rate = playbackRate
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let p = self.player else { return }
                let total = max(0.1, p.duration)
                self.progress = min(1.0, max(0.0, p.currentTime / total))
                self.currentTimeSec = Int(p.currentTime)
                self.isPlaying = p.isPlaying
            }
        }
    }

    public func stop() {
        loadTask?.cancel()
        loadTask = nil
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
        isPlaying = false
        progress = 0
        currentTimeSec = 0
        activeMessageId = nil
        activeConversationId = nil
        UIDevice.current.isProximityMonitoringEnabled = false
        if let obs = proximityObserver {
            NotificationCenter.default.removeObserver(obs)
            proximityObserver = nil
        }
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.stop()
        }
    }
}

public struct GlobalVoiceMiniPlayerBar: View {
    @ObservedObject private var player = VelCallGlobalVoicePlayer.shared
    public let palette: VelCallPalette
    public var onOpenConversation: ((Int) -> Void)? = nil

    public init(palette: VelCallPalette, onOpenConversation: ((Int) -> Void)? = nil) {
        self.palette = palette
        self.onOpenConversation = onOpenConversation
    }

    private var speedLabel: String {
        if player.playbackRate >= 1.9 { return "2x" }
        if player.playbackRate >= 1.4 { return "1.5x" }
        return "1x"
    }

    public var body: some View {
        if player.activeMessageId != nil {
            HStack(spacing: 10) {
                Button {
                    if let p = player.activeConversationId {
                        onOpenConversation?(p)
                    }
                } label: {
                    Image(systemName: "waveform")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.goldInk)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(palette.goldSoft))
                }
                .buttonStyle(.plain)

                Button {
                    if let cid = player.activeConversationId, let mid = player.activeMessageId {
                        let dummy = VCMessage(id: mid, conversationId: cid, senderName: player.activeSenderName, kind: .voice)
                        player.togglePlay(message: dummy, chatTitle: player.activeChatTitle)
                    }
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.textPrimary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(player.activeSenderName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                        Text(String(format: "%d:%02d", player.currentTimeSec / 60, player.currentTimeSec % 60))
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(palette.textSecondary)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(palette.hairline)
                            Capsule()
                                .fill(palette.gold)
                                .frame(width: max(4, geo.size.width * player.progress))
                        }
                    }
                    .frame(height: 3)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if let cid = player.activeConversationId {
                        onOpenConversation?(cid)
                    }
                }

                Button {
                    player.cycleSpeed()
                } label: {
                    Text(speedLabel)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.onGold)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(palette.gold))
                }
                .buttonStyle(.plain)

                Button {
                    player.stop()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(palette.card)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.5)
                    )
            )
        }
    }
}

// MARK: - HD / Standard Image & H.264 MP4 Hardware Video Compressor

public enum VelCallMediaCompressor {
    public static func compressImage(_ image: UIImage, isHD: Bool) -> Data? {
        let maxSide: CGFloat = isHD ? 2560 : 1440
        let quality: CGFloat = isHD ? 0.88 : 0.80
        let size = image.size
        let longest = max(size.width, size.height)
        if longest <= maxSide {
            return image.jpegData(compressionQuality: quality)
        }
        let scale = maxSide / longest
        let targetSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        let rendered = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return rendered.jpegData(compressionQuality: quality)
    }

    public static func transcodeVideoToMP4(
        sourceURL: URL,
        isHD: Bool
    ) async throws -> (mp4Data: Data, posterJPEG: Data?, durationSec: Int) {
        let asset = AVURLAsset(url: sourceURL)
        let durationTime = try await asset.load(.duration)
        let seconds = durationTime.seconds.isFinite ? max(1, Int(durationTime.seconds.rounded())) : 1

        var posterData: Data? = nil
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: isHD ? 1280 : 720, height: isHD ? 1280 : 720)
        if let cgImg = try? generator.copyCGImage(at: CMTime(seconds: 0.1, preferredTimescale: 600), actualTime: nil) {
            posterData = UIImage(cgImage: cgImg).jpegData(compressionQuality: 0.78)
        }

        let preferredPreset = isHD ? AVAssetExportPreset1920x1080 : AVAssetExportPreset1280x720
        let session = AVAssetExportSession(asset: asset, presetName: preferredPreset)
            ?? AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetMediumQuality)
        guard let exportSession = session else {
            let raw = try Data(contentsOf: sourceURL)
            return (raw, posterData, seconds)
        }

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("velcall_vid_\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: outURL)
        defer { try? FileManager.default.removeItem(at: outURL) }

        exportSession.outputURL = outURL
        exportSession.outputFileType = exportSession.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
        exportSession.shouldOptimizeForNetworkUse = true

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            exportSession.exportAsynchronously {
                cont.resume()
            }
        }

        if exportSession.status == .completed, let exported = try? Data(contentsOf: outURL), !exported.isEmpty {
            return (exported, posterData, seconds)
        }
        let fallbackRaw = try Data(contentsOf: sourceURL)
        return (fallbackRaw, posterData, seconds)
    }
}
