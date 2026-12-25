import SwiftUI
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers
import UIKit

// MARK: - Environment Palette Key (assumes static light/dark exist on VelCallPalette)
private struct VelCallPaletteKey: EnvironmentKey {
    static let defaultValue: VelCallPalette = .light
}

private extension EnvironmentValues {
    var velCallPalette: VelCallPalette {
        get { self[VelCallPaletteKey.self] }
        set { self[VelCallPaletteKey.self] = newValue }
    }
}

// MARK: - RichMessageContentView

public struct RichMessageContentView: View {
    public let message: VCMessage
    public let palette: VelCallPalette
    public let searchHighlight: String
    public let onOpenMedia: ([String], Int) -> Void

    @EnvironmentObject private var store: VelCallStore
    @State private var audioPlayer: AVAudioPlayer?
    @State private var isPlaying = false
    @State private var currentTime: TimeInterval = 0
    @State private var duration: TimeInterval = 0
    @State private var playbackRate: Float = 1.0
    @State private var timer: Timer?
    @State private var showViewOnceSheet = false

    public init(message: VCMessage,
                palette: VelCallPalette,
                searchHighlight: String,
                onOpenMedia: @escaping ([String], Int) -> Void) {
        self.message = message
        self.palette = palette
        self.searchHighlight = searchHighlight
        self.onOpenMedia = onOpenMedia
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let replyToSender = message.replyToSender, let replyToPreview = message.replyToPreview {
                replyHeader(sender: replyToSender, preview: replyToPreview)
            }
            if let scheduledAt = message.scheduledAt {
                scheduledBadge(date: scheduledAt)
            }
            if message.isDeletedForEveryone {
                deletedTombstone
            } else {
                content
            }
        }
        .padding(10)
        .background(
            AtelierBubbleShape(isMine: message.isMine, isGrouped: false)
                .fill(message.isMine ? palette.bubbleOut : palette.bubbleIn)
        )
        .overlay(
            AtelierBubbleShape(isMine: message.isMine, isGrouped: false)
                .stroke(message.isMine ? palette.bubbleOutBorder : palette.hairline, lineWidth: 0.5)
        )
        .sheet(isPresented: $showViewOnceSheet) {
            viewOnceSheet
        }
        .onAppear {
            if message.kind == .voice {
                Task { await prepareAudioIfNeeded() }
            }
        }
        .onDisappear {
            timer?.invalidate()
            audioPlayer?.stop()
        }
    }

    // MARK: - Reply header
    private func replyHeader(sender: String, preview: String) -> some View {
        HStack(spacing: 6) {
            Rectangle()
                .fill(palette.gold)
                .frame(width: 2, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(sender)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(palette.goldInk)
                Text(preview)
                    .font(.caption2)
                    .foregroundColor(palette.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.bottom, 2)
    }

    private func scheduledBadge(date: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "clock")
                .font(.caption2)
            Text("Scheduled")
                .font(.caption2.weight(.medium))
        }
        .foregroundColor(palette.goldInk)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(palette.goldSoft))
    }

    private var deletedTombstone: some View {
        HStack(spacing: 6) {
            Image(systemName: "trash")
                .font(.footnote)
            Text("Message deleted")
                .font(.footnote.italic())
        }
        .foregroundColor(palette.textTertiary)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 4)
    }

    // MARK: - Content branches
    @ViewBuilder
    private var content: some View {
        switch message.kind {
        case .voice:
            voiceView
        case .videoNote:
            videoNoteView
        case .image, .video:
            mediaGrid
        case .document:
            documentView
        case .poll:
            pollView
        case .event:
            eventView
        case .location:
            locationView
        case .contact:
            contactView
        case .viewOnce:
            viewOnceView
        case .sticker:
            stickerLargeView
        case .callLog:
            callLogView
        default:
            textView
        }
    }

    // MARK: - Voice
    private var voiceView: some View {
        HStack(spacing: 12) {
            Button(action: togglePlayback) {
                Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 34))
                    .foregroundColor(palette.gold)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 6) {
                WaveformView(
                    waveform: message.waveform,
                    isPlaying: $isPlaying,
                    currentTime: $currentTime,
                    duration: duration,
                    palette: palette
                )
                .frame(height: 24)

                HStack {
                    Text(formattedTime(currentTime))
                        .font(.caption.monospacedDigit())
                        .foregroundColor(palette.textSecondary)
                    Spacer()
                    Button {
                        playbackRate = playbackRate == 1.0 ? 1.5 : (playbackRate == 1.5 ? 2.0 : 1.0)
                        audioPlayer?.rate = playbackRate
                    } label: {
                        Text("\(playbackRate, specifier: "%.1f")x")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(palette.goldInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(palette.goldSoft))
                    }
                    .buttonStyle(.plain)
                    Text(formattedTime(duration))
                        .font(.caption.monospacedDigit())
                        .foregroundColor(palette.textTertiary)
                }
            }
        }
    }

    private func togglePlayback() {
        if isPlaying {
            audioPlayer?.pause()
            timer?.invalidate()
            isPlaying = false
        } else {
            if audioPlayer != nil {
                audioPlayer?.rate = playbackRate
                audioPlayer?.play()
                isPlaying = true
                startTimer()
            } else {
                Task { await prepareAudioAndPlay() }
            }
        }
    }

    private func prepareAudioIfNeeded() async {
        guard audioPlayer == nil, let urlString = message.attachmentUrl else { return }
        if let url = await VelCallMediaCache.shared.cachedMediaFileURL(for: urlString) {
            await MainActor.run {
                do {
                    audioPlayer = try AVAudioPlayer(contentsOf: url)
                    audioPlayer?.prepareToPlay()
                    audioPlayer?.rate = playbackRate
                    duration = audioPlayer?.duration ?? Double(message.voiceDurationSec)
                } catch {
                    audioPlayer = nil
                    duration = Double(message.voiceDurationSec > 0 ? message.voiceDurationSec : 30)
                }
            }
        } else {
            await MainActor.run {
                duration = Double(message.voiceDurationSec > 0 ? message.voiceDurationSec : 30)
            }
        }
    }

    private func prepareAudioAndPlay() async {
        await prepareAudioIfNeeded()
        await MainActor.run {
            if audioPlayer != nil {
                audioPlayer?.play()
                isPlaying = true
                startTimer()
            } else {
                duration = Double(message.voiceDurationSec > 0 ? message.voiceDurationSec : 30)
                currentTime = 0
                isPlaying = true
                startTimer()
            }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            if let player = audioPlayer {
                currentTime = player.currentTime
                if !player.isPlaying {
                    isPlaying = false
                    timer?.invalidate()
                }
            } else {
                if currentTime < duration {
                    currentTime += 0.1
                } else {
                    isPlaying = false
                    timer?.invalidate()
                    currentTime = 0
                }
            }
        }
    }

    private func formattedTime(_ time: TimeInterval) -> String {
        let total = Int(time)
        let minutes = total / 60
        let seconds = total % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    // MARK: - Video Note
    private var videoNoteView: some View {
        Group {
            if let url = message.attachmentUrl ?? message.mediaUrls.first, !url.isEmpty {
                InlineVideoBubblePlayerView(
                    urlString: url,
                    isCircularNote: true,
                    durationSec: message.voiceDurationSec,
                    palette: palette
                )
            } else {
                ZStack {
                    Circle().fill(palette.surface2).frame(width: 200, height: 200)
                    Image(systemName: "video.fill")
                        .font(.system(size: 40))
                        .foregroundColor(palette.gold)
                    Circle().stroke(palette.gold, lineWidth: 2).frame(width: 200, height: 200)
                }
            }
        }
    }

    // MARK: - Media Grid
    private var mediaGrid: some View {
        let urls = message.mediaUrls.isEmpty ? (message.attachmentUrl.flatMap { [$0] } ?? []) : message.mediaUrls
        let columns: [GridItem] = urls.count == 1 ? [GridItem(.flexible())] : [GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2)]
        return LazyVGrid(columns: columns, spacing: 2) {
            ForEach(urls.prefix(4).indices, id: \.self) { idx in
                TurboCachedImage(urlString: urls[idx], placeholder: { Rectangle().fill(palette.surface2) })
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .aspectRatio(1, contentMode: .fill)
                    .clipped()
                    .onTapGesture { onOpenMedia(urls, idx) }
            }
            if urls.count > 4 {
                Text("+\(urls.count - 4)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(palette.textOnOut)
                    .padding(6)
                    .background(Circle().fill(palette.gold))
                    .onTapGesture { onOpenMedia(urls, 4) }
            }
        }
    }

    // MARK: - Document
    private var documentView: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.fill")
                .font(.title2)
                .foregroundColor(palette.gold)
            VStack(alignment: .leading, spacing: 2) {
                Text(message.fileName ?? "Document")
                    .font(.footnote.weight(.medium))
                    .foregroundColor(palette.textPrimary)
                    .lineLimit(2)
                Text(Self.byteCountFormatter.string(fromByteCount: Int64(message.fileSizeBytes)))
                    .font(.caption2)
                    .foregroundColor(palette.textTertiary)
            }
            Spacer()
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(palette.surface2.opacity(0.5)))
    }

    private static let byteCountFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    // MARK: - Poll
    @ViewBuilder
    private var pollView: some View {
        if let poll = message.poll {
            VStack(alignment: .leading, spacing: 8) {
                Text(poll.question)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(palette.textPrimary)
                ForEach(poll.options) { option in
                    Button(action: {
                        Task { await store.votePoll(message: message, optionId: option.id) }
                    }) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(option.text)
                                    .font(.footnote)
                                    .foregroundColor(palette.textPrimary)
                                Spacer()
                                if option.isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(palette.gold)
                                }
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(palette.surface2)
                                    Rectangle()
                                        .fill(palette.gold.opacity(0.6))
                                        .frame(width: geo.size.width * voteFraction(option: option, total: poll.options.reduce(0) { $0 + $1.votes }))
                                }
                                .frame(height: 8)
                                .clipShape(Capsule())
                                .animation(.easeOut, value: option.votes)
                            }
                            .frame(height: 8)
                            Text("\(option.votes) votes")
                                .font(.caption2)
                                .foregroundColor(palette.textTertiary)
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(palette.surface2.opacity(0.5)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func voteFraction(option: VCPollOption, total: Int) -> Double {
        guard total > 0 else { return 0 }
        return Double(option.votes) / Double(total)
    }

    // MARK: - Event
    private var eventView: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "calendar")
                .font(.title2)
                .foregroundColor(palette.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(message.event?.title ?? "Event")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(palette.textPrimary)
                if let startsAt = message.event?.startsAt {
                    Text(startsAt)
                        .font(.caption)
                        .foregroundColor(palette.textSecondary)
                }
                if let location = message.event?.location, !location.isEmpty {
                    Text(location)
                        .font(.caption)
                        .foregroundColor(palette.textSecondary)
                }
                if message.event?.isGoing == true {
                    Text("Going")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(palette.goldInk)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(palette.goldSoft))
                }
            }
            Spacer()
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(palette.surface2.opacity(0.5)))
    }

    // MARK: - Location
    @ViewBuilder
    private var locationView: some View {
        if let loc = message.location {
            InteractiveLocationMapCard(payload: loc, palette: palette)
        }
    }

    // MARK: - Contact
    private var contactView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                LuxuryAvatarView(
                    name: message.contactCard?.name ?? "Contact",
                    size: 44,
                    isOnline: false,
                    palette: palette,
                    userId: 0,
                    avatarUrl: nil,
                    hasRing: false,
                    ringSeen: false
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.contactCard?.name ?? "Contact")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(palette.textPrimary)
                    if let phone = message.contactCard?.phone {
                        Text(phone)
                            .font(.caption2)
                            .foregroundColor(palette.textSecondary)
                    }
                }
                Spacer()
                Button(action: {
                    if let phone = message.contactCard?.phone, let url = URL(string: "sms:\(phone)") {
                        UIApplication.shared.open(url)
                    }
                }) {
                    Image(systemName: "message.fill")
                        .foregroundColor(palette.gold)
                }
                .buttonStyle(.plain)
            }
            if let card = message.contactCard {
                Button {
                    Task {
                        let ok = await VelCallContactVCardHelper.saveToSystemContacts(card: card)
                        store.showToast(ok ? "Saved to iPhone Contacts" : "Contacts permission required")
                    }
                } label: {
                    Text(store.tr("save_to_contacts"))
                        .font(.caption.weight(.semibold))
                        .foregroundColor(palette.goldInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(palette.goldSoft))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(palette.surface2.opacity(0.5)))
    }

    // MARK: - View Once
    private var viewOnceView: some View {
        Button {
            if !message.isViewOnceOpened {
                showViewOnceSheet = true
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: message.isViewOnceOpened ? "eye.slash" : "eye")
                    .font(.footnote)
                Text(message.isViewOnceOpened ? "Opened" : "View Once (1x)")
                    .font(.footnote.weight(.medium))
            }
            .foregroundColor(palette.goldInk)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(palette.goldSoft))
        }
        .buttonStyle(.plain)
        .disabled(message.isViewOnceOpened)
    }

    private var viewOnceSheet: some View {
        SecureScreenshotProtectedContainer {
            VStack(spacing: 16) {
                if let url = message.attachmentUrl ?? message.mediaUrls.first {
                    TurboCachedImage(urlString: url, placeholder: { Rectangle().fill(palette.surface2) })
                        .frame(maxWidth: .infinity)
                        .aspectRatio(contentMode: .fit)
                } else {
                    Text(message.text)
                        .font(.largeTitle)
                }
                Label("Screenshot-Protected View Once Media", systemImage: "lock.shield.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(palette.gold)
                Text("This media is view once and will disappear when closed")
                    .font(.footnote)
                    .foregroundColor(palette.textTertiary)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.bg.ignoresSafeArea())
        }
        .onAppear {
            store.markViewOnceOpened(message)
        }
    }

    // MARK: - Sticker Large
    private var stickerLargeView: some View {
        Text(message.text)
            .font(.system(size: 88))
            .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: - Call Log
    private var callLogView: some View {
        HStack(spacing: 8) {
            Image(systemName: message.kind == .callLog && message.text.contains("video") ? "video.fill" : "phone.fill")
                .foregroundColor(message.kind == .callLog && message.text.contains("video") ? palette.blue : palette.gold)
            Text(message.text)
                .font(.footnote)
                .foregroundColor(palette.textPrimary)
        }
        .padding(.vertical, 4)
    }

    // MARK: - Text
    private var textView: some View {
        highlightedText(message.text, search: searchHighlight)
            .font(.body)
            .foregroundColor(palette.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func highlightedText(_ text: String, search: String) -> Text {
        guard !search.isEmpty else { return Text(text) }
        var result = Text("")
        var searchRange = text.startIndex..<text.endIndex
        while let range = text.range(of: search, options: [.caseInsensitive], range: searchRange) {
            result = result + Text(text[searchRange.lowerBound..<range.lowerBound])
            result = result + Text(text[range]).foregroundColor(palette.gold)
            searchRange = range.upperBound..<text.endIndex
        }
        result = result + Text(text[searchRange])
        return result
    }
}

// MARK: - WaveformView
private struct WaveformView: View {
    let waveform: [Float]
    @Binding var isPlaying: Bool
    @Binding var currentTime: TimeInterval
    let duration: TimeInterval
    let palette: VelCallPalette

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<24, id: \.self) { i in
                    let idx = waveform.isEmpty ? 0 : min(i, waveform.count - 1)
                    let progress = waveform.isEmpty ? 0.0 : Double(i) / Double(max(1, waveform.count - 1))
                    let amplitude = waveform.isEmpty ? 0.3 : CGFloat(0.2 + 0.8 * abs(waveform[idx]))
                    let played = duration > 0 && currentTime / duration >= progress
                    Capsule()
                        .fill(played ? palette.gold : palette.textTertiary.opacity(0.4))
                        .frame(width: 3, height: max(6, geo.size.height * amplitude))
                }
            }
            .frame(maxHeight: .infinity)
            .drawingGroup()
        }
    }
}

// MARK: - StickerAndGifPickerSheet (Live v1/plus/stickers-gifs API + Pack Chips + Offline Fallback)
public struct StickerAndGifPickerSheet: View {
    public let onSelectSticker: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab = 0
    @State private var searchQuery: String = ""
    @State private var selectedPack: String = "All"
    @State private var remoteItems: [VCStickerGifItem] = []
    private var palette: VelCallPalette { VelCallPalette.forScheme(colorScheme) }

    private let packFilters = ["All", "Atelier", "Arabic/Urdu", "Daily"]
    private let fallbackItems: [VCStickerGifItem] = [
        VCStickerGifItem(kind: "sticker", url: "emoji:❤️", label: "Love", pack: "Atelier"),
        VCStickerGifItem(kind: "sticker", url: "emoji:🔥", label: "Fire", pack: "Atelier"),
        VCStickerGifItem(kind: "sticker", url: "emoji:👑", label: "Crown", pack: "Atelier"),
        VCStickerGifItem(kind: "sticker", url: "emoji:💎", label: "Diamond", pack: "Atelier"),
        VCStickerGifItem(kind: "sticker", url: "emoji:🙏", label: "Salam", pack: "Arabic/Urdu"),
        VCStickerGifItem(kind: "sticker", url: "emoji:🙌", label: "Shukran", pack: "Arabic/Urdu"),
        VCStickerGifItem(kind: "sticker", url: "emoji:👋", label: "Marhaba", pack: "Arabic/Urdu"),
        VCStickerGifItem(kind: "sticker", url: "emoji:🎉", label: "Mabrook", pack: "Daily"),
        VCStickerGifItem(kind: "gif", url: "emoji:🥂", label: "Cheers", pack: "Atelier"),
        VCStickerGifItem(kind: "gif", url: "emoji:✨", label: "Sparkle", pack: "Daily"),
        VCStickerGifItem(kind: "gif", url: "emoji:🌊", label: "Wave", pack: "Daily"),
        VCStickerGifItem(kind: "gif", url: "emoji:🎯", label: "Bullseye", pack: "Daily")
    ]

    public init(onSelectSticker: @escaping (String) -> Void) {
        self.onSelectSticker = onSelectSticker
    }

    private var filteredItems: [VCStickerGifItem] {
        let wantKind = selectedTab == 0 ? "sticker" : "gif"
        let source = (remoteItems.isEmpty ? fallbackItems : remoteItems).filter { $0.kind == wantKind }
        return source.filter { item in
            let packOk = (selectedPack == "All") || (item.pack.caseInsensitiveCompare(selectedPack) == .orderedSame)
            let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let queryOk = q.isEmpty || item.label.localizedCaseInsensitiveContains(q) || item.pack.localizedCaseInsensitiveContains(q)
            return packOk && queryOk
        }
    }

    public var body: some View {
        VStack(spacing: 10) {
            Picker("", selection: $selectedTab) {
                Text("Stickers").tag(0)
                Text("GIFs").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 14)

            TextField("Search stickers & GIFs…", text: $searchQuery)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 12).fill(palette.surface2))
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(packFilters, id: \.self) { pack in
                        let active = selectedPack == pack
                        Button {
                            selectedPack = pack
                        } label: {
                            Text(pack)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(active ? palette.onGold : palette.textSecondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(active ? palette.gold : palette.surface2))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }

            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    ForEach(filteredItems) { item in
                        Button {
                            let value = item.url.hasPrefix("emoji:") ? String(item.url.dropFirst(6)) : item.url
                            onSelectSticker(value)
                        } label: {
                            VStack(spacing: 4) {
                                if item.url.hasPrefix("emoji:") {
                                    Text(String(item.url.dropFirst(6)))
                                        .font(.system(size: 36))
                                        .frame(width: 72, height: 72)
                                        .background(RoundedRectangle(cornerRadius: 12).fill(palette.surface2))
                                } else {
                                    TurboCachedImage(urlString: item.url, placeholder: { RoundedRectangle(cornerRadius: 12).fill(palette.surface2) })
                                        .frame(width: 72, height: 72)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                Text(item.label)
                                    .font(.caption2)
                                    .foregroundColor(palette.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 18)
            }
        }
        .background(palette.bg.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .task(id: "\(selectedTab)|\(searchQuery)") {
            let tab = selectedTab == 0 ? "stickers" : "gifs"
            remoteItems = await VelCallAPI.shared.fetchStickersAndGifs(tab: tab, query: searchQuery)
        }
    }
}

// MARK: - AttachmentTraySheet
public struct AttachmentTraySheet: View {
    public let conversationId: Int

    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    private var palette: VelCallPalette { VelCallPalette.forScheme(colorScheme) }

    @State private var activeMode: AttachmentTrayMode?
    @State private var showDocumentImporter = false
    @State private var showDocumentScanner = false
    @State private var studioPreviewImage: UIImage?
    @State private var photoItem: PhotosPickerItem?
    @State private var videoItem: PhotosPickerItem?
    @State private var pollQuestion = ""
    @State private var pollOptionsText = ""
    @State private var pollAllowMultiple = false
    @State private var eventTitle = ""
    @State private var eventDate = Date()
    @State private var eventLocation = ""
    @State private var locationLat = "25.2048"
    @State private var locationLon = "55.2708"
    @State private var locationLabel = ""
    @State private var contactName = ""
    @State private var contactPhone = ""
    @State private var scheduleText = ""
    @State private var scheduleDate = Date()

    public init(conversationId: Int) {
        self.conversationId = conversationId
    }

    private func closeSubSheetAndTray() {
        photoItem = nil
        videoItem = nil
        activeMode = nil
        DispatchQueue.main.async {
            dismiss()
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Attach")
                    .font(.headline)
                    .foregroundColor(palette.textPrimary)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(palette.textTertiary)
                }
            }
            .padding()

            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                    ForEach(AttachmentTrayMode.allCases) { mode in
                        Button {
                            VelCallHaptics.selection()
                            if mode == .document {
                                showDocumentImporter = true
                            } else {
                                activeMode = mode
                            }
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: mode.icon)
                                    .font(.title2)
                                    .foregroundColor(palette.gold)
                                Text(mode.title)
                                    .font(.caption2)
                                    .foregroundColor(palette.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(palette.surface2))
                        }
                        .buttonStyle(.plain)
                    }

                    if DocumentScannerSheet.isSupported {
                        Button {
                            VelCallHaptics.selection()
                            showDocumentScanner = true
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: "doc.viewfinder.fill")
                                    .font(.title2)
                                    .foregroundColor(palette.gold)
                                Text(store.tr("scan_document"))
                                    .font(.caption2)
                                    .foregroundColor(palette.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(palette.surface2))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
        }
        .background(palette.bg.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .fullScreenCover(isPresented: $showDocumentScanner) {
            DocumentScannerSheet { pdfData, pdfName in
                Task {
                    await store.sendMediaAttachment(
                        conversationId: conversationId,
                        data: pdfData,
                        fileName: pdfName,
                        mimeType: "application/pdf",
                        kind: .document,
                        durationSec: 0,
                        waveform: [],
                        isViewOnce: false,
                        caption: "Scanned PDF"
                    )
                    closeSubSheetAndTray()
                }
            }
        }
        .fullScreenCover(isPresented: Binding(get: { studioPreviewImage != nil }, set: { if !$0 { studioPreviewImage = nil } })) {
            if let img = studioPreviewImage {
                PreSendMediaStudioSheet(
                    initialImage: img,
                    palette: palette,
                    defaultHD: store.prefs.defaultHdMedia ?? false
                ) { jpegData, caption, isHD in
                    studioPreviewImage = nil
                    Task {
                        await store.sendMediaAttachment(
                            conversationId: conversationId,
                            data: jpegData,
                            fileName: isHD ? "photo_hd.jpg" : "photo.jpg",
                            mimeType: "image/jpeg",
                            kind: .image,
                            durationSec: 0,
                            waveform: [],
                            isViewOnce: false,
                            caption: caption
                        )
                        closeSubSheetAndTray()
                    }
                }
            }
        }
        .fileImporter(isPresented: $showDocumentImporter, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { return }
            let fileName = url.lastPathComponent.isEmpty ? "document.bin" : url.lastPathComponent
            Task {
                await store.sendMediaAttachment(
                    conversationId: conversationId,
                    data: data,
                    fileName: fileName,
                    mimeType: "application/octet-stream",
                    kind: .document,
                    durationSec: 0,
                    waveform: [],
                    isViewOnce: false,
                    caption: ""
                )
                closeSubSheetAndTray()
            }
        }
        .sheet(item: $activeMode) { mode in
            switch mode {
            case .photoLibrary:
                photoLibrarySheet
            case .viewOncePhoto:
                viewOncePhotoSheet
            case .videoNote:
                videoNoteSheet
            case .document:
                EmptyView()
            case .poll:
                pollSheet
            case .event:
                eventSheet
            case .location:
                locationSheet
            case .contact:
                contactSheet
            case .schedule:
                scheduleSheet
            }
        }
    }

    private var photoLibrarySheet: some View {
        VStack(spacing: 20) {
            Text("Send Photo or Video (HD Studio)")
                .font(.headline)
                .foregroundColor(palette.textPrimary)

            PhotosPicker(selection: $photoItem, matching: .images) {
                Label("Choose Photo (HD / Markup Studio)", systemImage: "photo.badge.checkmark")
                    .foregroundColor(palette.gold)
            }
            .buttonStyle(.plain)
            .onChange(of: photoItem) { newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let uiImg = UIImage(data: data) {
                        await MainActor.run {
                            activeMode = nil
                            studioPreviewImage = uiImg
                        }
                    }
                }
            }

            PhotosPicker(selection: $videoItem, matching: .videos) {
                Label("Choose Video (MP4 Hardware Compress)", systemImage: "film.stack")
                    .foregroundColor(palette.gold)
            }
            .buttonStyle(.plain)
            .onChange(of: videoItem) { newVid in
                guard let newVid else { return }
                Task {
                    if let rawData = try? await newVid.loadTransferable(type: Data.self) {
                        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pick_\(UUID().uuidString).mov")
                        try? rawData.write(to: tmp)
                        let useHD = store.prefs.defaultHdMedia ?? false
                        let transcoded = try? await VelCallMediaCompressor.transcodeVideoToMP4(sourceURL: tmp, isHD: useHD)
                        try? FileManager.default.removeItem(at: tmp)
                        let outBytes = transcoded?.mp4Data ?? rawData
                        let dur = transcoded?.durationSec ?? 0
                        await store.sendMediaAttachment(
                            conversationId: conversationId,
                            data: outBytes,
                            fileName: useHD ? "video_hd.mp4" : "video.mp4",
                            mimeType: "video/mp4",
                            kind: .video,
                            durationSec: dur,
                            waveform: [],
                            isViewOnce: false,
                            caption: ""
                        )
                        closeSubSheetAndTray()
                    }
                }
            }
        }
        .padding()
        .presentationDetents([.medium])
        .background(palette.bg.ignoresSafeArea())
    }

    private var viewOncePhotoSheet: some View {
        VStack(spacing: 20) {
            Text("View-Once Photo")
                .font(.headline)
                .foregroundColor(palette.textPrimary)
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label("Choose Photo", systemImage: "eye")
                    .foregroundColor(palette.gold)
            }
            .buttonStyle(.plain)
            .onChange(of: photoItem) { newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        await store.sendMediaAttachment(
                            conversationId: conversationId,
                            data: data,
                            fileName: "view_once.jpg",
                            mimeType: "image/jpeg",
                            kind: .image,
                            durationSec: 0,
                            waveform: [],
                            isViewOnce: true,
                            caption: ""
                        )
                        closeSubSheetAndTray()
                    }
                }
            }
        }
        .padding()
        .presentationDetents([.medium])
        .background(palette.bg.ignoresSafeArea())
    }

    private var videoNoteSheet: some View {
        VStack(spacing: 20) {
            Text("Video Note")
                .font(.headline)
                .foregroundColor(palette.textPrimary)
            PhotosPicker(selection: $videoItem, matching: .videos) {
                Label("Choose Video", systemImage: "video")
                    .foregroundColor(palette.gold)
            }
            .buttonStyle(.plain)
            .onChange(of: videoItem) { newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        await store.sendMediaAttachment(
                            conversationId: conversationId,
                            data: data,
                            fileName: "video_note.mp4",
                            mimeType: "video/mp4",
                            kind: .videoNote,
                            durationSec: 0,
                            waveform: [],
                            isViewOnce: false,
                            caption: ""
                        )
                        closeSubSheetAndTray()
                    }
                }
            }
        }
        .padding()
        .presentationDetents([.medium])
        .background(palette.bg.ignoresSafeArea())
    }

    private var pollSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Create Poll")
                .font(.headline)
                .foregroundColor(palette.textPrimary)
            TextField("Question", text: $pollQuestion)
                .textFieldStyle(.roundedBorder)
                .foregroundColor(palette.textPrimary)
            TextField("Options (comma separated)", text: $pollOptionsText)
                .textFieldStyle(.roundedBorder)
                .foregroundColor(palette.textPrimary)
            Toggle("Allow multiple selections", isOn: $pollAllowMultiple)
                .foregroundColor(palette.textPrimary)
            Button("Send Poll") {
                VelCallHaptics.light()
                let options = pollOptionsText.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                Task {
                    await store.sendPoll(
                        conversationId: conversationId,
                        question: pollQuestion,
                        options: options,
                        allowMultiple: pollAllowMultiple
                    )
                    closeSubSheetAndTray()
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(palette.gold)
            .foregroundStyle(palette.onGold)
            .disabled(pollQuestion.isEmpty || pollOptionsText.isEmpty)
        }
        .padding()
        .presentationDetents([.medium])
        .background(palette.bg.ignoresSafeArea())
    }

    private var eventSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Create Event")
                .font(.headline)
                .foregroundColor(palette.textPrimary)
            TextField("Title", text: $eventTitle)
                .textFieldStyle(.roundedBorder)
            DatePicker("Starts", selection: $eventDate, displayedComponents: [.date, .hourAndMinute])
                .foregroundColor(palette.textPrimary)
            TextField("Location", text: $eventLocation)
                .textFieldStyle(.roundedBorder)
            Button("Send Event") {
                VelCallHaptics.light()
                let iso = ISO8601DateFormatter().string(from: eventDate)
                Task {
                    await store.sendEvent(
                        conversationId: conversationId,
                        title: eventTitle,
                        startsAt: iso,
                        location: eventLocation
                    )
                    closeSubSheetAndTray()
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(palette.gold)
            .foregroundStyle(palette.onGold)
            .disabled(eventTitle.isEmpty)
        }
        .padding()
        .presentationDetents([.medium])
        .background(palette.bg.ignoresSafeArea())
    }

    private var locationSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Share Location")
                .font(.headline)
                .foregroundColor(palette.textPrimary)
            TextField("Latitude", text: $locationLat)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
            TextField("Longitude", text: $locationLon)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
            TextField("Label", text: $locationLabel)
                .textFieldStyle(.roundedBorder)
            Button("Send Location") {
                VelCallHaptics.light()
                if let lat = Double(locationLat), let lon = Double(locationLon) {
                    Task {
                        await store.sendLocation(
                            conversationId: conversationId,
                            latitude: lat,
                            longitude: lon,
                            label: locationLabel.isEmpty ? "Pinned Location" : locationLabel
                        )
                        closeSubSheetAndTray()
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(palette.gold)
            .foregroundStyle(palette.onGold)
            .disabled(locationLat.isEmpty || locationLon.isEmpty)
        }
        .padding()
        .presentationDetents([.medium])
        .background(palette.bg.ignoresSafeArea())
    }

    private var contactSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Share Contact")
                .font(.headline)
                .foregroundColor(palette.textPrimary)
            TextField("Name", text: $contactName)
                .textFieldStyle(.roundedBorder)
            TextField("Phone", text: $contactPhone)
                .keyboardType(.phonePad)
                .textFieldStyle(.roundedBorder)
            Button("Send Contact") {
                VelCallHaptics.light()
                Task {
                    await store.sendContactCard(
                        conversationId: conversationId,
                        name: contactName,
                        phone: contactPhone
                    )
                    closeSubSheetAndTray()
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(palette.gold)
            .foregroundStyle(palette.onGold)
            .disabled(contactName.isEmpty || contactPhone.isEmpty)
        }
        .padding()
        .presentationDetents([.medium])
        .background(palette.bg.ignoresSafeArea())
    }

    private var scheduleSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Schedule Message")
                .font(.headline)
                .foregroundColor(palette.textPrimary)
            TextField("Message", text: $scheduleText)
                .textFieldStyle(.roundedBorder)
            DatePicker("Send at", selection: $scheduleDate, displayedComponents: [.date, .hourAndMinute])
                .foregroundColor(palette.textPrimary)
            Button("Schedule") {
                VelCallHaptics.light()
                let iso = ISO8601DateFormatter().string(from: scheduleDate)
                Task {
                    await store.sendMessage(
                        conversationId: conversationId,
                        text: scheduleText,
                        replyTo: nil,
                        scheduledAt: iso
                    )
                    closeSubSheetAndTray()
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(palette.gold)
            .foregroundStyle(palette.onGold)
            .disabled(scheduleText.isEmpty)
        }
        .padding()
        .presentationDetents([.medium])
        .background(palette.bg.ignoresSafeArea())
    }
}

// MARK: - AttachmentTrayMode
private enum AttachmentTrayMode: String, CaseIterable, Identifiable {
    case photoLibrary
    case viewOncePhoto
    case videoNote
    case document
    case poll
    case event
    case location
    case contact
    case schedule

    var id: String { rawValue }

    var title: String {
        switch self {
        case .photoLibrary: return "Photo"
        case .viewOncePhoto: return "View Once"
        case .videoNote: return "Video Note"
        case .document: return "Document"
        case .poll: return "Poll"
        case .event: return "Event"
        case .location: return "Location"
        case .contact: return "Contact"
        case .schedule: return "Schedule"
        }
    }

    var icon: String {
        switch self {
        case .photoLibrary: return "photo"
        case .viewOncePhoto: return "eye"
        case .videoNote: return "video"
        case .document: return "doc.fill"
        case .poll: return "chart.bar"
        case .event: return "calendar"
        case .location: return "mappin.circle"
        case .contact: return "person.crop.circle"
        case .schedule: return "clock"
        }
    }
}

// MARK: - MediaLightboxViewer

public struct MediaLightboxViewer: View {
    public let urls: [String]
    public let initialIndex: Int
    public let onReply: (String) -> Void
    public let onForward: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var selectedIndex: Int

    private var palette: VelCallPalette { VelCallPalette.forScheme(colorScheme) }

    public init(urls: [String],
                initialIndex: Int,
                onReply: @escaping (String) -> Void,
                onForward: @escaping (String) -> Void) {
        self.urls = urls
        self.initialIndex = initialIndex
        self.onReply = onReply
        self.onForward = onForward
        _selectedIndex = State(initialValue: initialIndex)
    }

    public var body: some View {
        ZStack {
            palette.bg.ignoresSafeArea()
            TabView(selection: $selectedIndex) {
                ForEach(urls.indices, id: \.self) { idx in
                    ZoomableImage(urlString: urls[idx], palette: palette)
                        .tag(idx)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .overlay(alignment: .bottom) {
                controls
            }
            .overlay(alignment: .topTrailing) {
                Button {
                    VelCallHaptics.selection()
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundColor(palette.textSecondary)
                }
                .padding()
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 20) {
            Button {
                if let url = urls[safe: selectedIndex] { onReply(url) }
            } label: {
                Label("Reply", systemImage: "arrowshape.turn.up.left")
                    .font(.footnote)
                    .foregroundColor(palette.goldInk)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(palette.goldSoft))
            }
            .buttonStyle(.plain)

            Button {
                if let url = urls[safe: selectedIndex] { onForward(url) }
            } label: {
                Label("Forward", systemImage: "arrowshape.turn.up.right")
                    .font(.footnote)
                    .foregroundColor(palette.goldInk)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(palette.goldSoft))
            }
            .buttonStyle(.plain)

            if let url = urls[safe: selectedIndex] {
                ShareLink(item: url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .font(.footnote)
                        .foregroundColor(palette.goldInk)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(palette.goldSoft))
                }
            } else {
                EmptyView()
            }
        }
        .padding(.bottom, 30)
    }
}

private extension Array {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - ZoomableImage
private struct ZoomableImage: View {
    let urlString: String
    let palette: VelCallPalette

    @State private var lastScale: CGFloat = 1.0
    @GestureState private var magnifyBy: CGFloat = 1.0

    var body: some View {
        TurboCachedImage(urlString: urlString, placeholder: { Rectangle().fill(palette.surface2) })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .aspectRatio(contentMode: .fit)
            .scaleEffect(lastScale * magnifyBy)
            .gesture(
                MagnificationGesture()
                    .updating($magnifyBy) { value, state, _ in
                        state = value
                    }
                    .onEnded { value in
                        lastScale *= value
                        if lastScale < 1 { lastScale = 1 }
                    }
            )
            .clipped()
    }
}
