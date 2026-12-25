import SwiftUI
import AVFoundation
import PhotosUI
import UIKit

// MARK: - Local Link Preview Model
private struct ThreadLinkPreview: Identifiable {
    let id = UUID()
    let title: String
    let description: String
    let imageUrl: String?
    let urlString: String
}

// MARK: - Voice Note Recorder
private final class VoiceNoteRecorder: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var isPaused = false
    @Published var elapsed: TimeInterval = 0
    @Published var levels: [CGFloat] = []
    @Published var recordedData: Data?
    
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var meterTimer: Timer?
    private var recordingURL: URL?
    
    override init() {
        super.init()
    }
    
    func start() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        try? session.setActive(true)
        
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        recordingURL = url
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        
        recorder = try? AVAudioRecorder(url: url, settings: settings)
        recorder?.isMeteringEnabled = true
        recorder?.record()
        
        isRecording = true
        isPaused = false
        elapsed = 0
        levels = []
        recordedData = nil
        
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isRecording, !self.isPaused else { return }
                self.elapsed += 0.1
            }
        }
        
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self, self.isRecording, !self.isPaused else { return }
            self.recorder?.updateMeters()
            let power = self.recorder?.averagePower(forChannel: 0) ?? -160
            let normalized = max(0.0, min(1.0, (power + 50.0) / 50.0))
            DispatchQueue.main.async {
                self.levels.append(CGFloat(normalized))
                if self.levels.count > 32 { self.levels.removeFirst(self.levels.count - 32) }
            }
        }
    }
    
    func togglePause() {
        guard isRecording else { return }
        if isPaused {
            recorder?.record()
            isPaused = false
        } else {
            recorder?.pause()
            isPaused = true
        }
    }

    func stop(completion: @escaping (Data?) -> Void) {
        recorder?.stop()
        timer?.invalidate()
        meterTimer?.invalidate()
        timer = nil
        meterTimer = nil
        let url = recordingURL
        let data = url.flatMap { try? Data(contentsOf: $0) }
        if let url {
            try? FileManager.default.removeItem(at: url)
        }
        recordingURL = nil
        recordedData = data
        isRecording = false
        isPaused = false
        completion(data)
    }
    
    func cancel() {
        recorder?.stop()
        recorder?.deleteRecording()
        timer?.invalidate()
        meterTimer?.invalidate()
        timer = nil
        meterTimer = nil
        isRecording = false
        isPaused = false
        elapsed = 0
        levels = []
        recordedData = nil
        if let url = recordingURL { try? FileManager.default.removeItem(at: url) }
    }
    
    func durationString() -> String {
        let seconds = Int(elapsed)
        let hundredths = Int((elapsed - TimeInterval(seconds)) * 100)
        return String(format: "%02d:%02d.%02d", seconds / 60, seconds % 60, hundredths)
    }
}

// MARK: - Rich Message Content
private struct ThreadInlineRichContentView: View {
    let message: VCMessage
    let palette: VelCallPalette
    let searchHighlight: String
    let onOpenMedia: (String) -> Void

    @EnvironmentObject private var store: VelCallStore
    @ObservedObject private var globalVoice = VelCallGlobalVoicePlayer.shared
    @ObservedObject private var voiceTranscriber = VelCallVoiceTranscriber.shared
    @State private var showPollVotesSheet = false
    @State private var showInlineViewOnceModal = false
    @State private var isPlayingVoice = false
    @State private var voiceProgressBars: Int = 0
    @State private var voicePlaybackSpeed: Float = 1.0
    @State private var voiceTimer: Timer?
    @State private var voicePlayer: AVAudioPlayer?
    
    var body: some View {
        Group {
            if message.isViewOnce || message.kind == .viewOnce {
                inlineViewOnceBubble
            } else if let poll = message.poll {
                pollView(poll)
            } else if let event = message.event {
                eventView(event)
            } else if let location = message.location {
                locationView(location)
            } else if let contact = message.contactCard {
                contactView(contact)
            } else if message.kind == .videoNote || message.kind == .video,
                      let vidURL = message.attachmentUrl ?? message.mediaUrls.first,
                      !vidURL.isEmpty {
                InlineVideoBubblePlayerView(
                    urlString: vidURL,
                    isCircularNote: message.kind == .videoNote,
                    durationSec: message.voiceDurationSec,
                    palette: palette
                )
            } else if message.kind == .voice || message.voiceDurationSec > 0 || !message.waveform.isEmpty {
                voiceView()
            } else if message.fileName != nil {
                documentView()
            } else if let attachment = message.attachmentUrl, !attachment.isEmpty {
                mediaView(urlString: attachment)
            } else if !message.mediaUrls.isEmpty {
                mediaGrid()
            } else if !message.text.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if let lp = message.linkPreview, !lp.title.isEmpty {
                        inlineLinkPreviewCard(lp)
                    }
                    highlightedText(message.text)
                }
            } else {
                Text(" ")
            }
        }
        .foregroundColor(message.isMine ? palette.textOnOut : palette.textPrimary)
    }

    @ViewBuilder
    private func inlineLinkPreviewCard(_ lp: VCLinkPreview) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let img = lp.imageUrl, !img.isEmpty {
                TurboCachedImage(urlString: img) {
                    RoundedRectangle(cornerRadius: 8).fill(palette.surface2)
                }
                .frame(maxWidth: 220, maxHeight: 110)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            Text(lp.title)
                .font(.caption.bold())
                .lineLimit(2)
            if let desc = lp.description, !desc.isEmpty {
                Text(desc)
                    .font(.caption2)
                    .opacity(0.8)
                    .lineLimit(2)
            }
            if let host = lp.domain ?? lp.siteName, !host.isEmpty {
                Text(host)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(palette.gold)
            }
        }
        .padding(8)
        .frame(maxWidth: 228, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.14)))
        .onTapGesture {
            if let u = URL(string: lp.url) {
                UIApplication.shared.open(u)
            }
        }
    }
    
    @ViewBuilder
    private func highlightedText(_ text: String) -> some View {
        let fontSize = CGFloat(15.5 * max(0.85, min(1.3, store.prefs.fontSizeScale)))
        if searchHighlight.isEmpty {
            markdownStyledText(text)
                .font(.system(size: fontSize))
        } else {
            highlightParts(text: text, query: searchHighlight)
                .font(.system(size: fontSize))
        }
    }

    @ViewBuilder
    private var inlineViewOnceBubble: some View {
        let isVoiceOnce = (message.kind == .voice || message.voiceDurationSec > 0)
        Button {
            guard !message.isViewOnceOpened else { return }
            VelCallHaptics.selection()
            showInlineViewOnceModal = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: message.isViewOnceOpened ? "eye.slash" : "1.circle.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(palette.gold)
                Text(message.isViewOnceOpened ? "Opened" : (isVoiceOnce ? "Voice Note (1x)" : "Photo (1x)"))
                    .font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(palette.surface2))
        }
        .buttonStyle(.plain)
        .disabled(message.isViewOnceOpened)
        .sheet(isPresented: $showInlineViewOnceModal) {
            SecureScreenshotProtectedContainer {
                VStack(spacing: 18) {
                    if isVoiceOnce {
                        Image(systemName: "waveform.circle.fill")
                            .font(.system(size: 64))
                            .foregroundColor(palette.gold)
                        Text("1x View-Once Voice Note")
                            .font(.headline)
                            .foregroundColor(palette.textPrimary)
                        Button {
                            let title = store.conversations.first(where: { $0.id == message.conversationId })?.title ?? message.senderName
                            globalVoice.togglePlay(message: message, chatTitle: title)
                        } label: {
                            Label(globalVoice.isPlaying && globalVoice.activeMessageId == message.id ? "Pause" : "Play Voice Note", systemImage: "play.fill")
                                .font(.subheadline.bold())
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(Capsule().fill(palette.gold))
                                .foregroundColor(palette.onGold)
                        }
                    } else if let url = message.attachmentUrl ?? message.mediaUrls.first, !url.isEmpty {
                        TurboCachedImage(urlString: url) {
                            RoundedRectangle(cornerRadius: 14).fill(palette.surface2)
                        }
                        .frame(maxWidth: .infinity)
                        .aspectRatio(contentMode: .fit)
                    } else {
                        Text(message.text)
                            .font(.title3.weight(.semibold))
                            .foregroundColor(palette.textPrimary)
                    }
                    Label("Screenshot & Screen Recording Blocked", systemImage: "lock.shield.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(palette.gold)
                    Button("Close") {
                        showInlineViewOnceModal = false
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.gold)
                    .foregroundStyle(palette.onGold)
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.bg.ignoresSafeArea())
            }
            .onAppear {
                store.markViewOnceOpened(message)
            }
        }
    }

    private func markdownStyledText(_ raw: String) -> Text {
        // Support WhatsApp-style *bold*, _italic_, ~strike~, `inline code`, ```code block```, and > block quote
        var md = raw
        if let quoteRegex = try? NSRegularExpression(pattern: "(?m)^>\\s?(.*)$") {
            let range = NSRange(md.startIndex..<md.endIndex, in: md)
            md = quoteRegex.stringByReplacingMatches(in: md, options: [], range: range, withTemplate: "▎ _$1_")
        }
        if let tripleCodeRegex = try? NSRegularExpression(pattern: "```([\\s\\S]*?)```") {
            let range = NSRange(md.startIndex..<md.endIndex, in: md)
            md = tripleCodeRegex.stringByReplacingMatches(in: md, options: [], range: range, withTemplate: "`$1`")
        }
        if let boldRegex = try? NSRegularExpression(pattern: "(?<!\\*)\\*([^\\*\\n]+)\\*(?!\\*)") {
            let range = NSRange(md.startIndex..<md.endIndex, in: md)
            md = boldRegex.stringByReplacingMatches(in: md, options: [], range: range, withTemplate: "**$1**")
        }
        if let strikeRegex = try? NSRegularExpression(pattern: "~([^~\\n]+)~") {
            let range = NSRange(md.startIndex..<md.endIndex, in: md)
            md = strikeRegex.stringByReplacingMatches(in: md, options: [], range: range, withTemplate: "~~$1~~")
        }
        if let attr = try? AttributedString(markdown: md, options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(attr)
        }
        return Text(raw)
    }
    
    private func highlightParts(text: String, query: String) -> Text {
        var result = Text("")
        var searchRange = text.startIndex..<text.endIndex
        var currentIndex = text.startIndex
        
        while let range = text.range(of: query, options: [.caseInsensitive], range: searchRange) {
            let lowerBound = range.lowerBound
            let upperBound = range.upperBound
            if currentIndex < lowerBound {
                let prefix = Text(String(text[currentIndex..<lowerBound]))
                result = result + prefix
            }
            let highlight = Text(String(text[lowerBound..<upperBound]))
                .foregroundColor(palette.danger)
                .bold()
            result = result + highlight
            currentIndex = upperBound
            searchRange = upperBound..<text.endIndex
            if upperBound == text.endIndex { break }
        }
        if currentIndex < text.endIndex {
            let suffix = Text(String(text[currentIndex..<text.endIndex]))
            result = result + suffix
        }
        return result
    }
    
    @ViewBuilder
    private func pollView(_ poll: VCPollPayload) -> some View {
        let totalVotes = max(1, poll.options.reduce(0) { $0 + $1.votes })
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.fill")
                    .font(.caption.bold())
                    .foregroundColor(palette.gold)
                Text(poll.question)
                    .font(.subheadline.bold())
            }
            ForEach(poll.options) { option in
                let pct = Int(round((Double(option.votes) / Double(totalVotes)) * 100))
                Button {
                    VelCallHaptics.selection()
                    Task { await store.votePoll(message: message, optionId: option.id) }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Image(systemName: option.isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(option.isSelected ? palette.gold : palette.textSecondary)
                            Text(option.text)
                                .font(.footnote.weight(.medium))
                            Spacer(minLength: 8)
                            Text("\(option.votes) (\(pct)%)")
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(message.isMine ? palette.textOnOut.opacity(0.75) : palette.textSecondary)
                        }
                        ProgressView(value: Double(option.votes), total: Double(totalVotes))
                            .tint(palette.gold)
                    }
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(message.isMine ? Color.white.opacity(0.08) : palette.card)
                    )
                }
                .buttonStyle(.plain)
            }
            Button {
                showPollVotesSheet = true
            } label: {
                Text(store.tr("view_votes"))
                    .font(.caption.bold())
                    .foregroundColor(palette.gold)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
            }
            .buttonStyle(.plain)
        }
        .sheet(isPresented: $showPollVotesSheet) {
            PollVotesBreakdownSheet(poll: poll, palette: palette)
        }
    }
    
    @ViewBuilder
    private func eventView(_ event: VCEventPayload) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "calendar.badge.clock")
                    .foregroundColor(palette.gold)
                Text(event.title).font(.subheadline.bold())
            }
            Text(event.startsAt).font(.caption)
            if !event.location.isEmpty { Text(event.location).font(.caption) }
            HStack {
                Image(systemName: "person.2.fill")
                Text("\(event.goingCount) going")
                Spacer()
                Button {
                    VelCallHaptics.selection()
                    store.toggleEventRsvp(message: message)
                } label: {
                    Text(event.isGoing ? "Going ✓" : "RSVP Going")
                        .font(.caption2.bold())
                        .foregroundColor(event.isGoing ? palette.goldInk : palette.onGold)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(event.isGoing ? palette.goldSoft : palette.gold))
                }
                .buttonStyle(.plain)
            }
            .font(.caption)
        }
        .padding(10)
        .background(palette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
    
    @ViewBuilder
    private func locationView(_ location: VCLocationPayload) -> some View {
        InteractiveLocationMapCard(payload: location, palette: palette)
    }
    
    @ViewBuilder
    private func contactView(_ contact: VCContactPayload) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.title2)
                    .foregroundColor(palette.gold)
                VStack(alignment: .leading) {
                    Text(contact.name).font(.subheadline.bold())
                    Text(contact.phone).font(.caption)
                }
            }
            HStack(spacing: 6) {
                if !contact.phone.isEmpty {
                    Button {
                        VelCallHaptics.selection()
                        Task {
                            if let conv = await store.startChatWithPhone(name: contact.name, rawPhone: contact.phone) {
                                store.activeThreadJumpConversation = conv
                            }
                        }
                    } label: {
                        Text("Message")
                            .font(.caption.bold())
                            .foregroundColor(palette.goldInk)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 8).fill(palette.goldSoft))
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    VelCallHaptics.selection()
                    Task {
                        let ok = await VelCallContactVCardHelper.saveToSystemContacts(card: contact)
                        store.showToast(ok ? "Saved to iPhone Contacts" : "Contacts permission required")
                    }
                } label: {
                    Text(store.tr("save_to_contacts"))
                        .font(.caption.bold())
                        .foregroundColor(palette.onGold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8).fill(palette.gold))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(palette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
    
    @ViewBuilder
    private func voiceView() -> some View {
        let bars = message.waveform.isEmpty ? Array(repeating: Float(0.45), count: 20) : Array(message.waveform.prefix(20))
        let isGlobalActive = (globalVoice.activeMessageId == message.id)
        let activePlaying = isGlobalActive ? globalVoice.isPlaying : isPlayingVoice
        let activeBars = isGlobalActive
            ? Int(round(globalVoice.progress * Double(bars.count)))
            : (isPlayingVoice ? voiceProgressBars : 0)
        let activeSpeed = isGlobalActive ? globalVoice.playbackRate : voicePlaybackSpeed

        VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 10) {
            Button {
                VelCallHaptics.light()
                if let urlStr = message.attachmentUrl, !urlStr.isEmpty {
                    let chatTitle = store.conversations.first(where: { $0.id == message.conversationId })?.title ?? message.senderName
                    globalVoice.togglePlay(message: message, chatTitle: chatTitle)
                } else {
                    toggleVoicePlayback(barCount: max(1, bars.count))
                }
            } label: {
                Image(systemName: activePlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(palette.onGold)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(palette.gold))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 2.5) {
                    ForEach(bars.indices, id: \.self) { idx in
                        let value = bars[idx]
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(idx < activeBars ? palette.gold : (message.isMine ? palette.textOnOut.opacity(0.45) : palette.textSecondary.opacity(0.45)))
                            .frame(width: 3, height: max(5, CGFloat(value) * 20))
                    }
                }
                HStack(spacing: 8) {
                    Text(String(format: "0:%02d · HD Voice", max(1, message.voiceDurationSec)))
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(message.isMine ? palette.textOnOut.opacity(0.75) : palette.textSecondary)
                    Button {
                        VelCallHaptics.selection()
                        Task { await voiceTranscriber.transcribe(message: message, languageCode: store.prefs.language) }
                    } label: {
                        Text(voiceTranscriber.activeIds.contains(message.id) ? "Transcribing…" : "Transcribe")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(palette.gold)
                    }
                    .buttonStyle(.plain)
                }
            }

            Button {
                VelCallHaptics.selection()
                if isGlobalActive {
                    globalVoice.cycleSpeed()
                } else {
                    if voicePlaybackSpeed == 1.0 {
                        voicePlaybackSpeed = 1.5
                    } else if voicePlaybackSpeed == 1.5 {
                        voicePlaybackSpeed = 2.0
                    } else {
                        voicePlaybackSpeed = 1.0
                    }
                    voicePlayer?.enableRate = true
                    voicePlayer?.rate = voicePlaybackSpeed
                }
            } label: {
                Text(activeSpeed < 1.25 ? "1x" : (activeSpeed < 1.75 ? "1.5x" : "2x"))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundColor(palette.goldInk)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(palette.goldSoft))
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 2)
        if let transcript = voiceTranscriber.transcripts[message.id], !transcript.isEmpty {
            Text("“\(transcript)”")
                .font(.caption)
                .italic()
                .foregroundColor(message.isMine ? palette.textOnOut.opacity(0.88) : palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        }
    }

    private func toggleVoicePlayback(barCount: Int) {
        if isPlayingVoice {
            stopVoicePlayback()
            return
        }
        isPlayingVoice = true
        voiceProgressBars = 0
        let speed = max(1.0, Double(voicePlaybackSpeed))
        if let urlStr = message.attachmentUrl, let url = URL(string: urlStr) {
            Task {
                if let (data, _) = try? await URLSession.shared.data(from: url) {
                    await MainActor.run {
                        voicePlayer = try? AVAudioPlayer(data: data)
                        voicePlayer?.enableRate = true
                        voicePlayer?.rate = voicePlaybackSpeed
                        voicePlayer?.play()
                    }
                }
            }
        }
        let stepSec = max(0.08, (Double(max(2, message.voiceDurationSec)) / Double(barCount)) / speed)
        voiceTimer = Timer.scheduledTimer(withTimeInterval: stepSec, repeats: true) { _ in
            if voiceProgressBars < barCount {
                voiceProgressBars += 1
            } else {
                stopVoicePlayback()
            }
        }
    }

    private func stopVoicePlayback() {
        voiceTimer?.invalidate()
        voiceTimer = nil
        voicePlayer?.stop()
        voicePlayer = nil
        isPlayingVoice = false
        voiceProgressBars = 0
    }
    
    @ViewBuilder
    private func documentView() -> some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text.fill")
                .font(.title2)
            VStack(alignment: .leading) {
                Text(message.fileName ?? "Document").font(.subheadline)
                Text("\(message.fileSizeBytes) bytes").font(.caption)
            }
        }
        .padding(10)
        .background(palette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
    
    @ViewBuilder
    private func mediaView(urlString: String) -> some View {
        Button {
            VelCallHaptics.light()
            onOpenMedia(urlString)
        } label: {
            TurboCachedImage(urlString: urlString) {
                RoundedRectangle(cornerRadius: 12)
                    .fill(palette.surface2)
                    .overlay(ProgressView().tint(palette.gold))
            }
            .frame(maxWidth: 220, maxHeight: 220)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
    
    @ViewBuilder
    private func mediaGrid() -> some View {
        if message.mediaUrls.count == 1 {
            mediaView(urlString: message.mediaUrls[0])
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 4)], spacing: 4) {
                ForEach(message.mediaUrls, id: \.self) { urlString in
                    Button {
                        VelCallHaptics.light()
                        onOpenMedia(urlString)
                    } label: {
                        TurboCachedImage(urlString: urlString) {
                            RoundedRectangle(cornerRadius: 8).fill(palette.surface2)
                        }
                        .frame(width: 100, height: 100)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Message Row
private struct MessageRowView: View {
    let message: VCMessage
    let palette: VelCallPalette
    let position: VCGroupPos
    let conversation: VCConversation
    let searchQuery: String
    let isSelectionMode: Bool
    let isSelected: Bool
    let onToggleSelect: (VCMessage) -> Void
    let onMoreReactions: (VCMessage) -> Void
    let onReply: (VCMessage) -> Void
    let onEdit: (VCMessage) -> Void
    let onForward: (VCMessage) -> Void
    let onInfo: (VCMessage) -> Void
    let onOpenMedia: (String) -> Void
    @ObservedObject var store: VelCallStore
    @State private var swipeReplyOffset: CGFloat = 0
    @State private var firedSwipeHaptic = false
    
    private var bubbleFill: AnyShapeStyle {
        if message.isMine {
            let gradient = LinearGradient(
                colors: [palette.bubbleOutTop, palette.bubbleOutBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            return AnyShapeStyle(gradient)
        } else {
            return AnyShapeStyle(palette.bubbleIn)
        }
    }
    
    private var isEditable: Bool {
        message.isMine &&
        message.attachmentUrl == nil &&
        message.poll == nil &&
        message.event == nil &&
        message.location == nil &&
        message.contactCard == nil &&
        message.fileName == nil
    }
    
    var body: some View {
        VStack(alignment: message.isMine ? .trailing : .leading, spacing: 4) {
            if conversation.isGroup && !message.isMine {
                Text(message.senderName)
                    .font(.caption2)
                    .foregroundColor(palette.senderHue(for: message.senderId))
                    .padding(.leading, 4)
            }
            
            HStack(alignment: .bottom, spacing: 6) {
                if isSelectionMode {
                    Button {
                        VelCallHaptics.selection()
                        onToggleSelect(message)
                    } label: {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(isSelected ? palette.gold : palette.textTertiary)
                            .padding(.leading, 10)
                    }
                    .buttonStyle(.plain)
                }
                if message.isMine { Spacer(minLength: 44) }
                
                let bubbleShape = AtelierBubbleShape(isMine: message.isMine, position: position)
                VStack(alignment: .leading, spacing: 6) {
                    if let rSender = message.replyToSender, let rPrev = message.replyToPreview, !rPrev.isEmpty {
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(palette.gold)
                                .frame(width: 3, height: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(rSender)
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(palette.gold)
                                Text(rPrev)
                                    .font(.caption2)
                                    .foregroundColor(message.isMine ? palette.textOnOut.opacity(0.75) : palette.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(message.isMine ? Color.white.opacity(0.08) : palette.card.opacity(0.7))
                        )
                    }

                    ThreadInlineRichContentView(
                        message: message,
                        palette: palette,
                        searchHighlight: searchQuery,
                        onOpenMedia: onOpenMedia
                    )
                    
                    HStack(spacing: 5) {
                        if message.scheduledAt != nil {
                            Label("Scheduled", systemImage: "clock.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(palette.gold)
                        }
                        if message.isEdited {
                            Text("Edited")
                                .font(.caption2)
                                .foregroundColor(message.isMine ? palette.textOnOut.opacity(0.7) : palette.textSecondary)
                        }
                        if message.isStarred {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                                .foregroundColor(palette.gold)
                        }
                        Text(timeString(from: message.createdAt))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundColor(message.isMine ? palette.textOnOut.opacity(0.7) : palette.textSecondary)
                        if message.isMine {
                            if message.isFailed {
                                Button("Retry") {
                                    Task { await store.retryMessage(message) }
                                }
                                .font(.caption2.bold())
                                .foregroundColor(palette.danger)
                            } else if store.pendingOutbox.contains(where: { $0.id == message.clientUuid }) || message.scheduledAt != nil {
                                Image(systemName: "clock")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(palette.gold)
                            } else {
                                Image(systemName: message.isRead ? "checkmark.circle.fill" : "checkmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(message.isRead ? palette.gold : palette.textOnOut.opacity(0.7))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .frame(maxWidth: 292, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .background(bubbleShape.fill(bubbleFill))
                .overlay(
                    bubbleShape.strokeBorder(
                        message.isMine ? palette.bubbleOutBorder : palette.hairline,
                        lineWidth: 1
                    )
                )
                
                if !message.isMine { Spacer(minLength: 44) }
            }
            .frame(maxWidth: .infinity, alignment: message.isMine ? .trailing : .leading)
            .overlay(alignment: .leading) {
                if swipeReplyOffset > 12 {
                    Image(systemName: "arrowshape.turn.up.left.circle.fill")
                        .font(.system(size: 22))
                        .foregroundColor(palette.gold)
                        .opacity(min(1.0, Double(swipeReplyOffset / 48.0)))
                        .padding(.leading, 8)
                }
            }
            .offset(x: swipeReplyOffset)
            .onTapGesture(count: 2) {
                VelCallHaptics.light()
                Task { await store.reactToMessage(message, emoji: "❤️") }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 22, coordinateSpace: .local)
                    .onChanged { value in
                        guard value.translation.width > 0,
                              abs(value.translation.width) > abs(value.translation.height) * 1.4 else { return }
                        let clamped = min(64, value.translation.width * 0.72)
                        swipeReplyOffset = clamped
                        if clamped >= 46 && !firedSwipeHaptic {
                            firedSwipeHaptic = true
                            VelCallHaptics.selection()
                        }
                    }
                    .onEnded { _ in
                        let shouldReply = swipeReplyOffset >= 46
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.76)) {
                            swipeReplyOffset = 0
                        }
                        firedSwipeHaptic = false
                        if shouldReply {
                            onReply(message)
                        }
                    }
            )
            
            if !message.reactions.isEmpty {
                HStack(spacing: 4) {
                    ForEach(message.reactions) { reaction in
                        Button {
                            VelCallHaptics.selection()
                            Task { await store.reactToMessage(message, emoji: reaction.emoji) }
                        } label: {
                            HStack(spacing: 3) {
                                Text(reaction.emoji)
                                Text("\(reaction.count)")
                            }
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(reaction.reactedByMe ? palette.goldSoft : palette.surface2)
                            .clipShape(Capsule())
                        }
                    }
                    Button {
                        VelCallHaptics.selection()
                        onMoreReactions(message)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(palette.textSecondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .background(palette.surface2)
                            .clipShape(Capsule())
                    }
                }
                .padding(.leading, message.isMine ? 0 : 8)
                .padding(.trailing, message.isMine ? 8 : 0)
            }
        }
        .contextMenu {
            HStack {
                ForEach(["❤️", "😂", "😮", "😢", "🙏", "👍"], id: \.self) { emoji in
                    Button(emoji) {
                        Task { await store.reactToMessage(message, emoji: emoji) }
                    }
                }
            }
            Button {
                onMoreReactions(message)
            } label: {
                Label("More Reactions…", systemImage: "face.smiling")
            }
            Button { onReply(message) } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
            Button { onToggleSelect(message) } label: { Label("Select Messages", systemImage: "checkmark.circle") }
            if isEditable {
                Button { onEdit(message) } label: { Label("Edit", systemImage: "pencil") }
            }
            Button {
                Task { await store.toggleStarMessage(message) }
            } label: {
                Label(message.isStarred ? "Unstar" : "Star", systemImage: message.isStarred ? "star.slash" : "star")
            }
            Button {
                Task { await store.togglePinMessage(message, in: conversation.id) }
            } label: {
                Label("Pin/Unpin", systemImage: "pin")
            }
            Button { onForward(message) } label: { Label("Forward", systemImage: "arrowshape.turn.up.right") }
            Button { onInfo(message) } label: { Label("Message Info", systemImage: "info.circle") }
            Button {
                UIPasteboard.general.string = message.text
            } label: { Label("Copy", systemImage: "doc.on.doc") }
            Button(role: .destructive) {
                Task { await store.reportMessage(conversationId: conversation.id, messageId: message.id, reason: "Report") }
            } label: { Label("Report", systemImage: "flag") }
            Button(role: .destructive) {
                Task { await store.deleteMessage(message, forEveryone: false) }
            } label: { Label("Delete for me", systemImage: "trash") }
            if message.isMine {
                Button(role: .destructive) {
                    Task { await store.deleteMessage(message, forEveryone: true) }
                } label: { Label("Delete for everyone", systemImage: "trash.fill") }
            }
        }
    }
    
    private func timeString(from iso: String) -> String {
        let isoFormatter = ISO8601DateFormatter()
        if let date = isoFormatter.date(from: iso) {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            return formatter.string(from: date)
        }
        return String(iso.suffix(5))
    }
}

// MARK: - Forward Picker Sheet
private struct ForwardPickerSheet: View {
    let originalMessage: VCMessage
    @ObservedObject var store: VelCallStore
    @Environment(\.presentationMode) private var presentationMode
    
    var body: some View {
        NavigationStack {
            List(store.conversations.filter { $0.id != originalMessage.conversationId }) { conv in
                Button {
                    VelCallHaptics.light()
                    Task {
                        if let loc = originalMessage.location {
                            await store.sendLocation(conversationId: conv.id, latitude: loc.latitude, longitude: loc.longitude, label: loc.label)
                        } else if let c = originalMessage.contactCard {
                            await store.sendContactCard(conversationId: conv.id, name: c.name, phone: c.phone)
                        } else if let p = originalMessage.poll {
                            await store.sendPoll(conversationId: conv.id, question: p.question, options: p.options.map(\.text), allowMultiple: p.allowMultiple)
                        } else if let att = originalMessage.attachmentUrl, !att.isEmpty {
                            let body = originalMessage.text.isEmpty ? att : "\(originalMessage.text)\n\(att)"
                            await store.sendMessage(conversationId: conv.id, text: body)
                        } else if !originalMessage.mediaUrls.isEmpty {
                            let joined = originalMessage.mediaUrls.joined(separator: "\n")
                            let body = originalMessage.text.isEmpty ? joined : "\(originalMessage.text)\n\(joined)"
                            await store.sendMessage(conversationId: conv.id, text: body)
                        } else if !originalMessage.text.isEmpty {
                            await store.sendMessage(conversationId: conv.id, text: originalMessage.text)
                        }
                    }
                    presentationMode.wrappedValue.dismiss()
                } label: {
                    HStack {
                        Image(systemName: conv.isGroup ? "person.2.fill" : "person.fill")
                        VStack(alignment: .leading) {
                            Text(conv.title).font(.headline)
                            Text(conv.lastMessage).font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Forward to")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Cancel") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
    }
}

// MARK: - Message Info Sheet
private struct MessageInfoSheet: View {
    let message: VCMessage
    @ObservedObject var store: VelCallStore
    @Environment(\.presentationMode) private var presentationMode
    
    var body: some View {
        NavigationStack {
            List {
                Section("Message") {
                    LabeledContent("Sender", value: message.senderName)
                    LabeledContent("Time", value: message.createdAt)
                    LabeledContent("Status", value: message.isRead ? "Read" : "Sent")
                    if message.isEdited { Label("Edited", systemImage: "pencil") }
                }
                if !message.reactions.isEmpty {
                    Section("Reactions") {
                        ForEach(message.reactions) { reaction in
                            HStack {
                                Text(reaction.emoji)
                                Text("\(reaction.count)")
                                if reaction.reactedByMe { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Message Info")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
    }
}

// MARK: - Thread View
public struct ThreadView: View {
    public let conversation: VCConversation
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.presentationMode) private var presentationMode
    
    @State private var draft = ""
    @State private var searchQuery = ""
    @State private var isSearchVisible = false
    @State private var currentMatchIndex = 0
    @State private var scrollTarget: Int?
    @State private var replyTarget: VCMessage?
    @State private var editTarget: VCMessage?
    @State private var showAttachmentTray = false
    @State private var showStickerPicker = false
    @State private var showSafetySheet = false
    @State private var safetyNumber = ""
    @State private var exportText = ""
    @State private var showExportShare = false
    @State private var showForwardPicker = false
    @State private var selectedForwardMessage: VCMessage?
    @State private var showMessageInfo = false
    @State private var selectedInfoMessage: VCMessage?
    @State private var showDisappearingSheet = false
    @State private var showStarredInChatSheet = false
    @State private var showContactInfoSheet = false
    @State private var isComposerVideoNoteMode = false
    @State private var showVideoNotePicker = false
    @State private var videoNotePickerItem: PhotosPickerItem?
    @State private var isSelectingMessages = false
    @State private var selectedMessageIds: Set<Int> = []
    @State private var reactionPickerTarget: VCMessage?
    @State private var disappearingTimerOption: String = "Off"
    @State private var mediaViewerURL: String?
    @State private var linkPreview: ThreadLinkPreview?
    @State private var isViewOnceVoiceNote: Bool = false
    @State private var pinnedBannerIndex: Int = 0
    @State private var showVelCallAiSheet: Bool = false
    @StateObject private var voiceRecorder = VoiceNoteRecorder()
    
    public init(conversation: VCConversation) {
        self.conversation = conversation
    }
    
    private var palette: VelCallPalette { store.palette }
    
    private var messages: [VCMessage] {
        store.messagesByConversation[conversation.id] ?? []
    }
    
    private var matchedMessageIDs: [Int] {
        guard !searchQuery.isEmpty else { return [] }
        return messages.filter { $0.text.localizedCaseInsensitiveContains(searchQuery) }.map(\.id)
    }
    
    private var isURLText: Bool {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return detector?.firstMatch(in: text, options: [], range: nsRange)?.url != nil
    }
    
    public var body: some View {
        VStack(spacing: 0) {
            topBar
            if isSearchVisible { searchBar }
            if let pinned = pinnedMessage { pinnedBanner(pinned) }
            
            messagesScrollView
            
            if isSelectingMessages {
                multiSelectToolbar
            } else {
                if voiceRecorder.isRecording { voiceRecordingBar }
                if let replyTarget = replyTarget { replyEditBanner(message: replyTarget, isReply: true) }
                if let editTarget = editTarget { replyEditBanner(message: editTarget, isReply: false) }
                if let linkPreview = linkPreview { linkPreviewBanner(linkPreview) }
                
                composer
            }
        }
        .background(threadBackgroundColor)
        .onDisappear {
            if voiceRecorder.isRecording {
                voiceRecorder.cancel()
            }
        }
        .onChange(of: videoNotePickerItem) { newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await store.sendMediaAttachment(
                        conversationId: conversation.id,
                        data: data,
                        fileName: "video_note.mp4",
                        mimeType: "video/mp4",
                        kind: .videoNote,
                        durationSec: 0,
                        waveform: [],
                        isViewOnce: false,
                        caption: ""
                    )
                }
                await MainActor.run {
                    videoNotePickerItem = nil
                }
            }
        }
        .onAppear {
            disappearingTimerOption = UserDefaults.standard.string(forKey: "velcall.disappearing.\(conversation.id)") ?? "Off"
            if draft.isEmpty, let savedDraft = store.draftByConv[conversation.id] {
                draft = savedDraft
            }
            Task { await store.loadMessages(for: conversation.id) }
        }
        .onChange(of: draft) { newValue in
            store.setDraft(conversationId: conversation.id, text: newValue)
            notifyTyping()
            detectLinkPreview(in: newValue)
        }
        .onChange(of: searchQuery) { _ in currentMatchIndex = 0 }
        .onChange(of: messages.count) { _ in
            if let last = messages.last { scrollTarget = last.id }
        }
        .sheet(isPresented: $showAttachmentTray) {
            AttachmentTraySheet(conversationId: conversation.id)
                .environmentObject(store)
        }
        .sheet(isPresented: $showStickerPicker) {
            StickerAndGifPickerSheet { sticker in
                showStickerPicker = false
                VelCallHaptics.light()
                Task { await store.sendMessage(conversationId: conversation.id, text: sticker) }
            }
        }
        .sheet(isPresented: $showSafetySheet) {
            safetySheet
        }
        .sheet(isPresented: $showExportShare) {
            let mediaLinks = messages.compactMap { $0.attachmentUrl } + messages.flatMap { $0.mediaUrls }
            ExportChatFormatSheet(
                chatTitle: conversation.title,
                transcript: exportText,
                mediaURLs: mediaLinks,
                palette: palette
            )
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showForwardPicker) {
            if let msg = selectedForwardMessage {
                ForwardPickerSheet(originalMessage: msg, store: store)
            }
        }
        .sheet(isPresented: $showMessageInfo) {
            if let msg = selectedInfoMessage {
                MessageInfoReceiptSheet(message: msg, palette: palette)
                    .presentationDetents([.medium])
            }
        }
        .sheet(isPresented: $showDisappearingSheet) {
            disappearingMessagesSheet
        }
        .sheet(isPresented: $showStarredInChatSheet) {
            starredInChatSheet
        }
        .sheet(isPresented: $showVelCallAiSheet) {
            VelCallAiThreadAssistantSheet(
                conversationTitle: conversation.title,
                recentMessages: messages,
                palette: palette,
                onInsertDraft: { suggested in draft = suggested }
            )
        }
        .sheet(item: $reactionPickerTarget) { targetMsg in
            customEmojiReactionSheet(for: targetMsg)
        }
        .sheet(isPresented: $showContactInfoSheet) {
            ThreadContactInfoSheetView(
                conversation: conversation,
                palette: palette,
                onTriggerSearch: { isSearchVisible = true },
                onOpenMediaURL: { mediaViewerURL = $0 },
                onShowSafetyNumber: { generateSafetyNumber() },
                onShowDisappearing: { showDisappearingSheet = true },
                onShowStarred: { showStarredInChatSheet = true }
            )
            .environmentObject(store)
        }
        .fullScreenCover(isPresented: Binding(get: { mediaViewerURL != nil }, set: { if !$0 { mediaViewerURL = nil } })) {
            if let urlString = mediaViewerURL {
                MediaLightboxViewer(
                    urls: [urlString],
                    initialIndex: 0,
                    onReply: { url in
                        mediaViewerURL = nil
                        draft = "Re: \(url) "
                    },
                    onForward: { _ in
                        mediaViewerURL = nil
                    }
                )
            }
        }
    }
    
    // MARK: - Top Bar
    private var topBar: some View {
        AtelierGlassTopBar(palette: palette) {
            HStack(spacing: 12) {
                Button { presentationMode.wrappedValue.dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(palette.textPrimary)
                }
                
                Button {
                    VelCallHaptics.selection()
                    showContactInfoSheet = true
                } label: {
                    HStack(spacing: 10) {
                        LuxuryAvatarView(
                            name: conversation.title,
                            size: 38,
                            isOnline: conversation.isOnline,
                            palette: palette,
                            userId: conversation.peerId ?? 0,
                            avatarUrl: conversation.avatar,
                            hasRing: false,
                            ringSeen: false
                        )
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text(conversation.title)
                                .font(.headline)
                                .foregroundColor(palette.textPrimary)
                                .lineLimit(1)
                            Text(subtitle)
                                .font(.caption)
                                .foregroundColor(palette.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                
                Spacer()
                
                Button { isSearchVisible.toggle() } label: {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(palette.textPrimary)
                }
                Button {
                    Task { await store.startCall(conv: conversation, video: false) }
                } label: {
                    Image(systemName: "phone")
                        .foregroundColor(palette.textPrimary)
                }
                Button {
                    Task { await store.startCall(conv: conversation, video: true) }
                } label: {
                    Image(systemName: "video")
                        .foregroundColor(palette.textPrimary)
                }
                if conversation.isGroup {
                    Button {
                        Task { await store.startOrJoinGroupCall(code: nil, title: conversation.title, isVideo: true) }
                    } label: {
                        Image(systemName: "person.3.fill")
                            .foregroundColor(palette.textPrimary)
                    }
                }
                
                Menu {
                    Button {
                        VelCallHaptics.selection()
                        isSelectingMessages.toggle()
                        if !isSelectingMessages { selectedMessageIds.removeAll() }
                    } label: {
                        Label(isSelectingMessages ? "Done Selecting" : "Select messages", systemImage: "checkmark.circle")
                    }
                    Button {
                        showVelCallAiSheet = true
                    } label: {
                        Label("@VelCallAI Summary & Translate", systemImage: "sparkles")
                    }
                    Button {
                        showDisappearingSheet = true
                    } label: {
                        Label(store.tr("Disappearing messages"), systemImage: "timer")
                    }
                    Button {
                        showStarredInChatSheet = true
                    } label: {
                        Label(store.tr("Starred in chat"), systemImage: "star")
                    }
                    Button {
                        store.toggleMute(conversation)
                    } label: {
                        Label(store.tr(conversation.isMuted ? "Unmute" : "Mute"), systemImage: conversation.isMuted ? "bell.slash" : "bell")
                    }
                    Button {
                        generateSafetyNumber()
                    } label: {
                        Label(store.tr("Verify 60-Digit Safety Number"), systemImage: "lock.shield")
                    }
                    Button {
                        exportText = store.exportChatText(conversation: conversation)
                        showExportShare = true
                    } label: {
                        Label(store.tr("Export chat"), systemImage: "square.and.arrow.up")
                    }
                    Button {
                        store.toggleLockChat(conversation)
                    } label: {
                        Label(store.tr(conversation.isLocked ? "Unlock chat" : "Lock chat"), systemImage: conversation.isLocked ? "lock.open" : "lock")
                    }
                    Button(role: .destructive) {
                        store.clearChatLocal(conversationId: conversation.id)
                    } label: {
                        Label(store.tr("Clear chat"), systemImage: "trash")
                    }
                    Button(role: .destructive) {
                        Task { await store.reportMessage(conversationId: conversation.id, messageId: nil, reason: "Report") }
                    } label: {
                        Label(store.tr("Report"), systemImage: "flag")
                    }
                    Button(role: .destructive) {
                        Task { await store.blockConversation(conversation) }
                    } label: {
                        Label(store.tr("Block"), systemImage: "hand.raised")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundColor(palette.textPrimary)
                }
            }
            .padding(.horizontal, 12)
        }
    }
    
    private var subtitle: String {
        if conversation.isTyping { return store.tr("typing...") }
        if conversation.isGroup { return store.tr("Encrypted · ECDH P-256") }
        if conversation.isOnline { return store.tr("Online") }
        return store.tr("Encrypted · ECDH P-256")
    }
    
    // MARK: - Search Bar
    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(palette.textSecondary)
            TextField(store.tr("Search"), text: $searchQuery)
                .textFieldStyle(.plain)
                .foregroundColor(palette.textPrimary)
            if !matchedMessageIDs.isEmpty {
                Text("\(currentMatchIndex + 1)/\(matchedMessageIDs.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(palette.textSecondary)
            }
            Button {
                guard !matchedMessageIDs.isEmpty else { return }
                currentMatchIndex = (currentMatchIndex - 1 + matchedMessageIDs.count) % matchedMessageIDs.count
                if matchedMessageIDs.indices.contains(currentMatchIndex) {
                    scrollTarget = matchedMessageIDs[currentMatchIndex]
                }
            } label: {
                Image(systemName: "chevron.up")
                    .foregroundColor(palette.textPrimary)
            }
            Button {
                guard !matchedMessageIDs.isEmpty else { return }
                currentMatchIndex = (currentMatchIndex + 1) % matchedMessageIDs.count
                if matchedMessageIDs.indices.contains(currentMatchIndex) {
                    scrollTarget = matchedMessageIDs[currentMatchIndex]
                }
            } label: {
                Image(systemName: "chevron.down")
                    .foregroundColor(palette.textPrimary)
            }
            Button {
                isSearchVisible = false
                searchQuery = ""
                currentMatchIndex = 0
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(palette.textSecondary)
            }
        }
        .padding(10)
        .background(palette.card)
    }
    
    // MARK: - Pinned Banner (Supports Up to 3 Pinned Messages Per Chat)
    private var pinnedMessagesList: [VCMessage] {
        var pinned = Array(messages.filter(\.isPinned).suffix(3))
        if pinned.isEmpty {
            let livePinnedId = store.conversations.first(where: { $0.id == conversation.id })?.pinnedMessageId ?? conversation.pinnedMessageId
            if let pid = livePinnedId, let found = messages.first(where: { $0.id == pid }) {
                pinned.append(found)
            }
        }
        return pinned
    }

    private var pinnedMessage: VCMessage? {
        let list = pinnedMessagesList
        guard !list.isEmpty else { return nil }
        return list[pinnedBannerIndex % list.count]
    }
    
    private func pinnedBanner(_ pinned: VCMessage) -> some View {
        let list = pinnedMessagesList
        return HStack(spacing: 10) {
            Button {
                scrollTarget = pinned.id
                if list.count > 1 {
                    pinnedBannerIndex = (pinnedBannerIndex + 1) % list.count
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "pin.fill")
                        .font(.caption)
                    if list.count > 1 {
                        Text("\((pinnedBannerIndex % list.count) + 1)/\(list.count)")
                            .font(.caption2.bold().monospacedDigit())
                            .foregroundColor(palette.gold)
                    }
                    Text(pinned.text.isEmpty ? "📎 Media" : pinned.text)
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                Task { await store.togglePinMessage(pinned, in: conversation.id) }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundColor(palette.textSecondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette.surface2)
        .overlay(alignment: .bottom) {
            Divider().overlay(palette.hairline)
        }
    }
    
    private var threadBackgroundColor: Color {
        let customHex = store.chatWallpaperHex(for: conversation.id)
        if !customHex.isEmpty {
            return Color(hexString: customHex, fallback: palette.bg)
        }
        return palette.bg
    }

    private func daySeparatorLabel(for index: Int) -> String? {
        guard messages.indices.contains(index) else { return nil }
        let curDay = String(messages[index].createdAt.prefix(10))
        guard curDay.count == 10 else { return nil }
        if index > 0 {
            let prevDay = String(messages[index - 1].createdAt.prefix(10))
            if prevDay == curDay { return nil }
        }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        if let date = fmt.date(from: curDay) {
            if Calendar.current.isDateInToday(date) { return "Today" }
            if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
            let out = DateFormatter()
            out.dateFormat = "d MMM yyyy"
            return out.string(from: date)
        }
        return nil
    }

    // MARK: - Messages Scroll View
    private var messagesScrollView: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !messages.isEmpty {
                            Button {
                                Task { await store.loadMessages(for: conversation.id, beforeId: messages.first?.id) }
                            } label: {
                                Text(store.tr("Load older messages"))
                                    .font(.caption)
                                    .foregroundColor(palette.blue)
                                    .padding(.vertical, 8)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        
                        Button {
                            generateSafetyNumber()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "lock.shield")
                                Text(store.tr("ECDH P-256 Verified"))
                                Image(systemName: "chevron.right")
                            }
                            .font(.caption)
                            .foregroundColor(palette.textSecondary)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                        }
                        
                        ForEach(Array(messages.enumerated()), id: \.element.id) { index, msg in
                            if let dayText = daySeparatorLabel(for: index) {
                                Text(dayText)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(palette.textSecondary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(palette.card.opacity(0.9)))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                            }
                            let pos = groupPosition(for: index)
                            MessageRowView(
                                message: msg,
                                palette: palette,
                                position: pos,
                                conversation: conversation,
                                searchQuery: searchQuery,
                                isSelectionMode: isSelectingMessages,
                                isSelected: selectedMessageIds.contains(msg.id),
                                onToggleSelect: { tapped in
                                    if !isSelectingMessages { isSelectingMessages = true }
                                    if selectedMessageIds.contains(tapped.id) {
                                        selectedMessageIds.remove(tapped.id)
                                    } else {
                                        selectedMessageIds.insert(tapped.id)
                                    }
                                },
                                onMoreReactions: { reactionPickerTarget = $0 },
                                onReply: { replyTarget = $0 },
                                onEdit: { editTarget = $0; draft = $0.text },
                                onForward: { selectedForwardMessage = $0; showForwardPicker = true },
                                onInfo: { selectedInfoMessage = $0; showMessageInfo = true },
                                onOpenMedia: { mediaViewerURL = $0 },
                                store: store
                            )
                            .id(msg.id)
                            .padding(.top, pos == .first || pos == .single ? 8 : 2)
                            .padding(.bottom, pos == .last || pos == .single ? 4 : 0)
                        }
                    }
                    .padding(.vertical, 12)
                }
                .background(threadBackgroundColor)

                if messages.count > 6, let lastId = messages.last?.id {
                    Button {
                        VelCallHaptics.selection()
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(lastId, anchor: .bottom)
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(palette.textPrimary)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(palette.card))
                            .overlay(Circle().stroke(palette.hairline, lineWidth: 1))
                            .shadow(color: Color.black.opacity(0.18), radius: 6, y: 3)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 14)
                    .padding(.bottom, 10)
                }
            }
            .onChange(of: scrollTarget) { target in
                if let target = target {
                    withAnimation { proxy.scrollTo(target, anchor: .center) }
                }
            }
        }
    }
    
    private func groupPosition(for index: Int) -> VCGroupPos {
        guard index >= 0 && index < messages.count else { return .single }
        let current = messages[index]
        let previous = index > 0 ? messages[index - 1] : nil
        let next = index < messages.count - 1 ? messages[index + 1] : nil
        let samePrev = previous?.senderId == current.senderId
        let sameNext = next?.senderId == current.senderId
        if samePrev && sameNext { return .middle }
        if sameNext { return .first }
        if samePrev { return .last }
        return .single
    }
    
    // MARK: - Composer
    private var composer: some View {
        VStack(spacing: 0) {
            Divider().overlay(palette.hairline)
            HStack(alignment: .bottom, spacing: 8) {
                Button { showAttachmentTray = true } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(palette.gold)
                }
                Button { showStickerPicker = true } label: {
                    Image(systemName: "face.smiling")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(palette.gold)
                }
                
                TextField(store.tr("Message"), text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .submitLabel(store.prefs.enterIsSend ? .send : .return)
                    .onSubmit {
                        if store.prefs.enterIsSend {
                            Task { await sendDraft() }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(palette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .foregroundColor(palette.textPrimary)
                
                if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HStack(spacing: 8) {
                        Button {
                            VelCallHaptics.selection()
                            isComposerVideoNoteMode.toggle()
                            store.showToast(isComposerVideoNoteMode ? "📹 Video Note mode · Tap camera" : "🎤 Voice Note mode · Tap mic")
                        } label: {
                            Image(systemName: isComposerVideoNoteMode ? "mic" : "video.circle")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundColor(palette.textSecondary)
                        }
                        if isComposerVideoNoteMode {
                            PhotosPicker(selection: $videoNotePickerItem, matching: .videos) {
                                Image(systemName: "video.circle.fill")
                                    .font(.system(size: 24, weight: .semibold))
                                    .foregroundColor(palette.gold)
                            }
                        } else {
                            Button {
                                VelCallHaptics.medium()
                                voiceRecorder.start()
                            } label: {
                                Image(systemName: "mic.fill")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundColor(palette.gold)
                            }
                        }
                    }
                } else {
                    Button {
                        VelCallHaptics.light()
                        Task { await sendDraft(silent: false) }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundColor(palette.gold)
                    }
                    .contextMenu {
                        Button {
                            VelCallHaptics.selection()
                            Task { await sendDraft(silent: true) }
                        } label: {
                            Label("Send Silently (Without Sound)", systemImage: "bell.slash.fill")
                        }
                        Button {
                            showVelCallAiSheet = true
                        } label: {
                            Label("Ask @VelCallAI", systemImage: "sparkles")
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(palette.card)
        }
    }
    
    private var voiceRecordingBar: some View {
        HStack(spacing: 10) {
            Button { voiceRecorder.cancel() } label: {
                Image(systemName: "trash")
                    .foregroundColor(palette.danger)
            }
            Image(systemName: "lock.fill")
                .font(.caption)
                .foregroundColor(palette.gold)
            Text(voiceRecorder.durationString())
                .font(.system(.callout, design: .monospaced))
                .foregroundColor(palette.textPrimary)
            HStack(spacing: 2) {
                ForEach(Array(voiceRecorder.levels.enumerated()), id: \.offset) { _, level in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(palette.gold)
                        .frame(width: 3, height: max(6, level * 36))
                }
            }
            .animation(.easeOut(duration: 0.1), value: voiceRecorder.levels)
            Spacer(minLength: 4)
            Button {
                VelCallHaptics.selection()
                isViewOnceVoiceNote.toggle()
            } label: {
                Text("1x")
                    .font(.caption.bold())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(isViewOnceVoiceNote ? palette.gold : palette.surface2))
                    .foregroundColor(isViewOnceVoiceNote ? palette.onGold : palette.textSecondary)
            }
            Button {
                VelCallHaptics.selection()
                voiceRecorder.togglePause()
            } label: {
                Image(systemName: voiceRecorder.isPaused ? "mic.fill" : "pause.circle.fill")
                    .font(.title3)
                    .foregroundColor(palette.gold)
            }
            Button {
                let sendAsViewOnce = isViewOnceVoiceNote
                isViewOnceVoiceNote = false
                voiceRecorder.stop { data in
                    guard let data = data else { return }
                    Task {
                        await store.sendMediaAttachment(
                            conversationId: conversation.id,
                            data: data,
                            fileName: "voice-note.m4a",
                            mimeType: "audio/m4a",
                            kind: .voice,
                            durationSec: Int(voiceRecorder.elapsed),
                            waveform: voiceRecorder.levels.map { Float($0) },
                            isViewOnce: sendAsViewOnce,
                            caption: ""
                        )
                    }
                }
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundColor(palette.gold)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(palette.card)
    }
    
    private var multiSelectToolbar: some View {
        let chosen = messages.filter { selectedMessageIds.contains($0.id) }
        return HStack(spacing: 16) {
            Button("Cancel") {
                isSelectingMessages = false
                selectedMessageIds.removeAll()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(palette.textSecondary)

            Text("\(chosen.count) selected")
                .font(.subheadline.bold())
                .foregroundColor(palette.textPrimary)

            Spacer()

            Button {
                VelCallHaptics.selection()
                let combined = chosen.compactMap { VelCallStore.replyPreviewSummary(for: $0) }.joined(separator: "\n")
                UIPasteboard.general.string = combined
                store.showToast("Copied \(chosen.count) message\(chosen.count == 1 ? "" : "s")")
                isSelectingMessages = false
                selectedMessageIds.removeAll()
            } label: {
                Image(systemName: "doc.on.doc")
                    .foregroundColor(palette.gold)
            }
            .disabled(chosen.isEmpty)

            Button {
                VelCallHaptics.light()
                Task {
                    for m in chosen where !m.isStarred {
                        await store.toggleStarMessage(m)
                    }
                    isSelectingMessages = false
                    selectedMessageIds.removeAll()
                }
            } label: {
                Image(systemName: "star.fill")
                    .foregroundColor(palette.gold)
            }
            .disabled(chosen.isEmpty)

            Button {
                if let first = chosen.first {
                    selectedForwardMessage = first
                    showForwardPicker = true
                }
                isSelectingMessages = false
                selectedMessageIds.removeAll()
            } label: {
                Image(systemName: "arrowshape.turn.up.right")
                    .foregroundColor(palette.gold)
            }
            .disabled(chosen.isEmpty)

            Button(role: .destructive) {
                VelCallHaptics.warning()
                Task {
                    for m in chosen {
                        await store.deleteMessage(m, forEveryone: false)
                    }
                    isSelectingMessages = false
                    selectedMessageIds.removeAll()
                }
            } label: {
                Image(systemName: "trash")
                    .foregroundColor(palette.danger)
            }
            .disabled(chosen.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(palette.card)
    }

    private func customEmojiReactionSheet(for targetMsg: VCMessage) -> some View {
        let allEmojis = [
            "❤️","😂","😮","😢","🙏","👍","🔥","🎉","👏","💯","🥰","😍",
            "🤩","😎","🤝","🙌","💪","✨","💎","👑","🥳","🤔","😅","🫡",
            "🤯","😱","💔","😴","🤗","😜","👌","✅","🚀","⚡️","🌟","🌹",
            "☕️","🎯","🏆","🎶","💬","📌","🛡️","🕊️","🌙","☀️","🫶","🤍"
        ]
        return NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 12) {
                    ForEach(allEmojis, id: \.self) { emoji in
                        Button {
                            VelCallHaptics.light()
                            reactionPickerTarget = nil
                            Task { await store.reactToMessage(targetMsg, emoji: emoji) }
                        } label: {
                            Text(emoji)
                                .font(.system(size: 28))
                                .frame(width: 46, height: 46)
                                .background(RoundedRectangle(cornerRadius: 12).fill(palette.surface2))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
            .background(palette.bg.ignoresSafeArea())
            .navigationTitle("React")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Close") { reactionPickerTarget = nil }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func replyEditBanner(message: VCMessage, isReply: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isReply ? "arrowshape.turn.up.left" : "pencil")
                .font(.caption)
                .foregroundColor(palette.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(isReply ? message.senderName : "Edit")
                    .font(.caption.bold())
                Text(VelCallStore.replyPreviewSummary(for: message) ?? "Message")
                    .font(.caption)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                if isReply { replyTarget = nil } else { editTarget = nil; draft = "" }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(palette.textSecondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette.surface2)
    }
    
    private func linkPreviewBanner(_ preview: ThreadLinkPreview) -> some View {
        HStack(spacing: 10) {
            if let imageUrl = preview.imageUrl {
                AsyncImage(url: URL(string: imageUrl)) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        Color.gray
                    }
                }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(preview.title).font(.caption.bold()).lineLimit(1)
                Text(preview.description).font(.caption2).foregroundColor(palette.textSecondary).lineLimit(2)
            }
            Spacer()
            Button { linkPreview = nil } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(palette.textSecondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette.surface2)
    }
    
    private var safetySheet: some View {
        VStack(spacing: 20) {
            Text(store.tr("60-Digit Safety Number"))
                .font(.title2.bold())
                .foregroundColor(palette.textPrimary)
            Text(safetyNumber)
                .font(.system(.body, design: .monospaced))
                .foregroundColor(palette.textPrimary)
                .textSelection(.enabled)
                .padding()
                .background(palette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Button(store.tr("Done")) { showSafetySheet = false }
                .buttonStyle(.borderedProminent)
                .tint(palette.gold)
                .foregroundStyle(palette.onGold)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.bg)
    }

    private var disappearingMessagesSheet: some View {
        NavigationStack {
            List(["Off", "24 Hours", "7 Days", "90 Days"], id: \.self) { opt in
                Button {
                    VelCallHaptics.selection()
                    disappearingTimerOption = opt
                    UserDefaults.standard.set(opt, forKey: "velcall.disappearing.\(conversation.id)")
                    let secs: Int
                    switch opt {
                    case "24 Hours": secs = 86_400
                    case "7 Days": secs = 604_800
                    case "90 Days": secs = 7_776_000
                    default: secs = 0
                    }
                    store.setDisappearingTimer(conversationId: conversation.id, seconds: secs)
                    showDisappearingSheet = false
                    store.showToast("Disappearing messages: \(opt)")
                } label: {
                    HStack {
                        Text(opt)
                            .foregroundColor(palette.textPrimary)
                        Spacer()
                        if disappearingTimerOption == opt {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(palette.gold)
                        }
                    }
                }
            }
            .navigationTitle(store.tr("Disappearing messages"))
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(store.tr("Done")) { showDisappearingSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var starredInChatSheet: some View {
        let starred = messages.filter(\.isStarred)
        return NavigationStack {
            Group {
                if starred.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "star")
                            .font(.largeTitle)
                            .foregroundColor(palette.gold)
                        Text("No starred messages in this chat")
                            .font(.subheadline)
                            .foregroundColor(palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(starred) { msg in
                        Button {
                            showStarredInChatSheet = false
                            scrollTarget = msg.id
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(msg.senderName)
                                    .font(.caption.bold())
                                    .foregroundColor(palette.gold)
                                Text(msg.text.isEmpty ? (msg.attachmentUrl ?? "Media") : msg.text)
                                    .font(.subheadline)
                                    .foregroundColor(palette.textPrimary)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
            }
            .navigationTitle(store.tr("Starred in chat"))
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(store.tr("Done")) { showStarredInChatSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
    
    // MARK: - Helpers
    private func sendDraft(silent: Bool = false) async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let editTarget = editTarget {
            await store.editMessage(editTarget, newText: text)
            self.editTarget = nil
        } else {
            await store.sendMessage(conversationId: conversation.id, text: text, replyTo: replyTarget)
            if silent {
                store.showToast("🔕 Sent silently without notification sound")
            }
        }
        draft = ""
        replyTarget = nil
        linkPreview = nil
    }
    
    private func notifyTyping() {
        VelCallPusherSocket.shared.sendClientTyping(conversationId: conversation.id)
    }
    
    private func generateSafetyNumber() {
        let myPair = VelCallE2EE.loadOrCreateIdentityKeyPair()
        let peerId = conversation.peerId ?? 0
        Task {
            let remotePub = await VelCallAPI.shared.fetchPeerE2eePublicKey(peerId: peerId)
            let peerMaterial = (remotePub?.isEmpty == false) ? remotePub! : "\(peerId)|\(conversation.uuid)"
            await MainActor.run {
                safetyNumber = VelCallE2EE.safetyNumber(pubA: myPair.publicKeyDerBase64, pubB: peerMaterial)
                showSafetySheet = true
            }
        }
    }
    
    private func detectLinkPreview(in text: String) {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = detector?.firstMatch(in: text, options: [], range: nsRange),
              let url = match.url else {
            linkPreview = nil
            return
        }
        guard url.absoluteString != linkPreview?.urlString else { return }
        Task {
            guard let fetched = await VelCallAPI.shared.fetchLinkPreview(url: url.absoluteString) else { return }
            await MainActor.run {
                self.linkPreview = ThreadLinkPreview(
                    title: fetched.title,
                    description: fetched.description ?? (fetched.domain ?? ""),
                    imageUrl: fetched.imageUrl,
                    urlString: fetched.url
                )
            }
        }
    }
}