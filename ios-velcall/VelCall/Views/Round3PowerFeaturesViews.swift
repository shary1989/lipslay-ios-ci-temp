import SwiftUI
import UIKit
import AVKit
import VisionKit
import MapKit
import Contacts
import LocalAuthentication

// MARK: - 1. WhatsApp Pre-Send HD/SD + Freehand Markup + Text Overlay + Rotate Media Studio

public struct PreSendMediaStudioSheet: View {
    public let initialImage: UIImage
    public let palette: VelCallPalette
    public let defaultHD: Bool
    public let onSend: (Data, String, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isHD: Bool
    @State private var caption: String = ""
    @State private var isMarkupActive: Bool = false
    @State private var selectedInkHex: String = "#D4AF6A"
    @State private var strokes: [(colorHex: String, points: [CGPoint])] = []
    @State private var activePoints: [CGPoint] = []
    @State private var overlayText: String = ""
    @State private var showTextPrompt: Bool = false
    @State private var quarterTurns: Int = 0
    @State private var canvasSize: CGSize = .zero

    private let inkPalette = ["#D4AF6A", "#FF3B30", "#34C759", "#0A84FF", "#FFFFFF", "#141720"]

    public init(
        initialImage: UIImage,
        palette: VelCallPalette,
        defaultHD: Bool = false,
        onSend: @escaping (Data, String, Bool) -> Void
    ) {
        self.initialImage = initialImage
        self.palette = palette
        self.defaultHD = defaultHD
        self._isHD = State(initialValue: defaultHD)
        self.onSend = onSend
    }

    private var rotatedPreviewImage: UIImage {
        guard quarterTurns % 4 != 0 else { return initialImage }
        return Self.rotateImage(initialImage, quarterTurns: quarterTurns % 4)
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 12) {
                topStudioBar
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                if isMarkupActive {
                    inkColorPickerBar
                }

                GeometryReader { geo in
                    ZStack {
                        Image(uiImage: rotatedPreviewImage)
                            .resizable()
                            .scaledToFit()
                            .frame(width: geo.size.width, height: geo.size.height)

                        Canvas { ctx, _ in
                            for stroke in strokes {
                                drawStroke(stroke.points, hex: stroke.colorHex, in: &ctx)
                            }
                            drawStroke(activePoints, hex: selectedInkHex, in: &ctx)
                        }
                        .allowsHitTesting(isMarkupActive)
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { val in
                                    guard isMarkupActive else { return }
                                    activePoints.append(val.location)
                                }
                                .onEnded { _ in
                                    guard isMarkupActive, !activePoints.isEmpty else { return }
                                    strokes.append((selectedInkHex, activePoints))
                                    activePoints = []
                                }
                        )

                        if !overlayText.isEmpty {
                            Text(overlayText)
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(Color.black.opacity(0.65)))
                                .shadow(radius: 6)
                        }
                    }
                    .onAppear { canvasSize = geo.size }
                    .onChange(of: geo.size) { canvasSize = $0 }
                }

                captionAndSendBar
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
            }
        }
        .alert("Add Text Overlay", isPresented: $showTextPrompt) {
            TextField("Overlay caption…", text: $overlayText)
            Button("Done", role: .cancel) {}
            Button("Clear", role: .destructive) { overlayText = "" }
        }
    }

    private var topStudioBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Color.white.opacity(0.16)))
            }

            Spacer()

            Button {
                VelCallHaptics.selection()
                isHD.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text("HD")
                        .font(.system(size: 12, weight: .heavy))
                    if isHD {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                    }
                }
                .foregroundStyle(isHD ? palette.onGold : .white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Capsule().fill(isHD ? palette.gold : Color.white.opacity(0.16)))
            }

            Button {
                quarterTurns = (quarterTurns + 1) % 4
            } label: {
                Image(systemName: "rotate.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Color.white.opacity(0.16)))
            }

            Button {
                showTextPrompt = true
            } label: {
                Image(systemName: "textformat")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(!overlayText.isEmpty ? palette.onGold : .white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(!overlayText.isEmpty ? palette.gold : Color.white.opacity(0.16)))
            }

            Button {
                isMarkupActive.toggle()
            } label: {
                Image(systemName: "pencil.tip")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isMarkupActive ? palette.onGold : .white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(isMarkupActive ? palette.gold : Color.white.opacity(0.16)))
            }
        }
    }

    private var inkColorPickerBar: some View {
        HStack(spacing: 12) {
            ForEach(inkPalette, id: \.self) { hex in
                Button {
                    selectedInkHex = hex
                } label: {
                    Circle()
                        .fill(Color(hexString: hex))
                        .frame(width: 24, height: 24)
                        .overlay(
                            Circle().stroke(Color.white, lineWidth: selectedInkHex == hex ? 2.5 : 0.8)
                        )
                }
            }
            if !strokes.isEmpty {
                Button {
                    _ = strokes.popLast()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(7)
                        .background(Circle().fill(Color.white.opacity(0.2)))
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private var captionAndSendBar: some View {
        HStack(spacing: 10) {
            TextField("Add a caption…", text: $caption)
                .font(.system(size: 15))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Capsule().fill(Color.white.opacity(0.14)))

            Button {
                let finalImg = flattenEditedImage()
                if let data = VelCallMediaCompressor.compressImage(finalImg, isHD: isHD) {
                    onSend(data, caption.trimmingCharacters(in: .whitespacesAndNewlines), isHD)
                    dismiss()
                }
            } label: {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(palette.onGold)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(palette.gold))
            }
        }
    }

    private func drawStroke(_ pts: [CGPoint], hex: String, in ctx: inout GraphicsContext) {
        guard pts.count > 1 else { return }
        var path = Path()
        path.move(to: pts[0])
        for pt in pts.dropFirst() {
            path.addLine(to: pt)
        }
        ctx.stroke(path, with: .color(Color(hexString: hex)), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
    }

    private func flattenEditedImage() -> UIImage {
        let base = rotatedPreviewImage
        guard !strokes.isEmpty || !overlayText.isEmpty, canvasSize.width > 10, canvasSize.height > 10 else {
            return base
        }
        let imgSize = base.size
        let renderer = UIGraphicsImageRenderer(size: imgSize)
        return renderer.image { uiCtx in
            base.draw(in: CGRect(origin: .zero, size: imgSize))
            let fitScale = max(0.0001, min(canvasSize.width / max(1, imgSize.width), canvasSize.height / max(1, imgSize.height)))
            let padX = (canvasSize.width - imgSize.width * fitScale) / 2.0
            let padY = (canvasSize.height - imgSize.height * fitScale) / 2.0
            let invScale = 1.0 / fitScale
            let cg = uiCtx.cgContext
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.setLineWidth(4.0 * invScale)
            for stroke in strokes where stroke.points.count > 1 {
                cg.setStrokeColor(UIColor(Color(hexString: stroke.colorHex)).cgColor)
                cg.beginPath()
                let p0 = stroke.points[0]
                cg.move(to: CGPoint(x: max(0, min(imgSize.width, (p0.x - padX) * invScale)), y: max(0, min(imgSize.height, (p0.y - padY) * invScale))))
                for p in stroke.points.dropFirst() {
                    cg.addLine(to: CGPoint(x: max(0, min(imgSize.width, (p.x - padX) * invScale)), y: max(0, min(imgSize.height, (p.y - padY) * invScale))))
                }
                cg.strokePath()
            }
            if !overlayText.isEmpty {
                let fontSize = max(24, imgSize.width * 0.045)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.boldSystemFont(ofSize: fontSize),
                    .foregroundColor: UIColor.white,
                    .backgroundColor: UIColor.black.withAlphaComponent(0.6)
                ]
                let ns = overlayText as NSString
                let sz = ns.size(withAttributes: attrs)
                let pt = CGPoint(x: max(12, (imgSize.width - sz.width) / 2), y: max(12, (imgSize.height - sz.height) / 2))
                ns.draw(at: pt, withAttributes: attrs)
            }
        }
    }

    private static func rotateImage(_ img: UIImage, quarterTurns: Int) -> UIImage {
        let radians = CGFloat(quarterTurns) * (.pi / 2)
        let swapped = quarterTurns % 2 == 1
        let newSize = swapped ? CGSize(width: img.size.height, height: img.size.width) : img.size
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { ctx in
            ctx.cgContext.translateBy(x: newSize.width / 2, y: newSize.height / 2)
            ctx.cgContext.rotate(by: radians)
            img.draw(in: CGRect(x: -img.size.width / 2, y: -img.size.height / 2, width: img.size.width, height: img.size.height))
        }
    }
}

// MARK: - 2. Inline & Fullscreen AVPlayer Video + Circular Video Note Player

public struct InlineVideoBubblePlayerView: View {
    public let urlString: String
    public let isCircularNote: Bool
    public let durationSec: Int
    public let palette: VelCallPalette

    @State private var player: AVPlayer?
    @State private var isPlaying: Bool = false
    @State private var isMuted: Bool = false
    @State private var showFullscreen: Bool = false

    public init(urlString: String, isCircularNote: Bool, durationSec: Int, palette: VelCallPalette) {
        self.urlString = urlString
        self.isCircularNote = isCircularNote
        self.durationSec = durationSec
        self.palette = palette
    }

    public var body: some View {
        ZStack {
            if let player, isPlaying {
                VideoPlayer(player: player)
                    .disabled(isCircularNote)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [Color(hexString: "#151822"), Color(hexString: "#0B0D12")],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    VStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: isCircularNote ? 28 : 24, weight: .bold))
                            .foregroundStyle(palette.onGold)
                            .frame(width: 52, height: 52)
                            .background(Circle().fill(palette.gold))
                        if durationSec > 0 {
                            Text(String(format: "%d:%02d", durationSec / 60, durationSec % 60))
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.9))
                        }
                    }
                }
            }
        }
        .frame(width: isCircularNote ? 204 : 230, height: isCircularNote ? 204 : 156)
        .clipShape(isCircularNote ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))
        .overlay {
            if isCircularNote {
                Circle().stroke(palette.gold, lineWidth: 2.5)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isPlaying {
                HStack(spacing: 6) {
                    Button {
                        isMuted.toggle()
                        player?.isMuted = isMuted
                    } label: {
                        Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                    }
                    .buttonStyle(.plain)

                    if !isCircularNote {
                        Button {
                            showFullscreen = true
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(6)
                                .background(Circle().fill(Color.black.opacity(0.55)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            togglePlayback()
        }
        .onDisappear {
            player?.pause()
            isPlaying = false
        }
        .sheet(isPresented: $showFullscreen) {
            if let url = resolvedURL() {
                NavigationStack {
                    VideoPlayer(player: AVPlayer(url: url))
                        .ignoresSafeArea()
                        .toolbar {
                            ToolbarItem(placement: .navigationBarTrailing) {
                                Button("Done") { showFullscreen = false }
                            }
                        }
                }
            }
        }
    }

    private func resolvedURL() -> URL? {
        if let cached = VelCallMediaCache.shared.cachedFileURL(for: urlString) {
            return cached
        }
        return URL(string: urlString)
    }

    private func togglePlayback() {
        guard let url = resolvedURL() else { return }
        if let existing = player {
            if isPlaying {
                existing.pause()
                isPlaying = false
            } else {
                existing.seek(to: .zero)
                existing.play()
                isPlaying = true
            }
        } else {
            let av = AVPlayer(url: url)
            av.isMuted = isMuted
            player = av
            isPlaying = true
            av.play()
        }
    }
}

private struct AnyShape: Shape, @unchecked Sendable {
    private let builder: (CGRect) -> Path
    init<S: Shape>(_ shape: S) {
        self.builder = { rect in shape.path(in: rect) }
    }
    func path(in rect: CGRect) -> Path { builder(rect) }
}

// MARK: - 3. Built-In Apple VisionKit Multi-Page PDF Document Scanner

public struct DocumentScannerSheet: UIViewControllerRepresentable {
    public static var isSupported: Bool {
        VNDocumentCameraViewController.isSupported
    }

    public let onScannedPDF: (Data, String) -> Void
    @Environment(\.dismiss) private var dismiss

    public init(onScannedPDF: @escaping (Data, String) -> Void) {
        self.onScannedPDF = onScannedPDF
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }

    public func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    public final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentScannerSheet
        init(parent: DocumentScannerSheet) { self.parent = parent }

        public func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFinishWith scan: VNDocumentCameraScan
        ) {
            let pageRect = CGRect(x: 0, y: 0, width: 595, height: 842)
            let pdfRenderer = UIGraphicsPDFRenderer(bounds: pageRect)
            let pdfData = pdfRenderer.pdfData { ctx in
                for i in 0..<scan.pageCount {
                    ctx.beginPage()
                    let img = scan.imageOfPage(at: i)
                    img.draw(in: pageRect)
                }
            }
            let name = "VelCall_Scan_\(Int(Date().timeIntervalSince1970)).pdf"
            parent.onScannedPDF(pdfData, name)
            controller.dismiss(animated: true)
        }

        public func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            controller.dismiss(animated: true)
        }

        public func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            controller.dismiss(animated: true)
        }
    }
}

// MARK: - 4. Interactive MapKit Location Card & Live Location Badge

public struct InteractiveLocationMapCard: View {
    public let payload: VCLocationPayload
    public let palette: VelCallPalette

    private struct PinItem: Identifiable {
        let id = "pin"
        let coordinate: CLLocationCoordinate2D
    }

    public init(payload: VCLocationPayload, palette: VelCallPalette) {
        self.payload = payload
        self.palette = palette
    }

    public var body: some View {
        let coord = CLLocationCoordinate2D(latitude: payload.latitude, longitude: payload.longitude)
        let region = MKCoordinateRegion(
            center: coord,
            span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
        )
        VStack(alignment: .leading, spacing: 8) {
            Map(coordinateRegion: .constant(region), interactionModes: [], annotationItems: [PinItem(coordinate: coord)]) { pin in
                MapMarker(coordinate: pin.coordinate, tint: palette.gold)
            }
            .frame(width: 224, height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 6) {
                Image(systemName: payload.liveExpiresAt != nil ? "location.north.line.fill" : "mappin.and.ellipse")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.goldInk)
                Text(payload.label.isEmpty ? "Shared Location" : payload.label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
            }

            if let live = payload.liveExpiresAt, !live.isEmpty {
                Text("Live location · Active (\(live))")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.goldInk)
            }

            Button {
                let placemark = MKPlacemark(coordinate: coord)
                let item = MKMapItem(placemark: placemark)
                item.name = payload.label.isEmpty ? "VelCall Pin" : payload.label
                item.openInMaps()
            } label: {
                Text("Open in Apple Maps")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.onGold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(palette.gold))
            }
            .buttonStyle(.plain)
        }
        .frame(width: 224)
    }
}

// MARK: - 5. Message Info Receipt Sheet & Poll Voter Breakdown Sheet

public struct MessageInfoReceiptSheet: View {
    public let message: VCMessage
    public let palette: VelCallPalette
    @Environment(\.dismiss) private var dismiss

    public init(message: VCMessage, palette: VelCallPalette) {
        self.message = message
        self.palette = palette
    }

    public var body: some View {
        NavigationStack {
            List {
                Section("MESSAGE") {
                    Text(message.text.isEmpty ? "Media / Rich Attachment" : message.text)
                        .font(.system(size: 15))
                        .padding(.vertical, 4)
                }
                Section("RECEIPTS") {
                    HStack {
                        Label("Read", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(palette.goldInk)
                        Spacer()
                        Text(message.readAt ?? (message.isRead ? (message.createdAt.isEmpty ? "Read" : message.createdAt) : "Pending"))
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Label("Delivered", systemImage: "checkmark.circle")
                        Spacer()
                        Text(message.deliveredAt ?? (message.isDelivered ? (message.createdAt.isEmpty ? "Delivered" : message.createdAt) : "Queued"))
                            .foregroundStyle(.secondary)
                    }
                }
                Section("ENCRYPTION") {
                    Label("ECDH P-256 · AES-256-GCM End-to-End Sealed", systemImage: "lock.shield.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.goldInk)
                }
            }
            .navigationTitle("Message Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

public struct PollVotesBreakdownSheet: View {
    public let poll: VCPollPayload
    public let palette: VelCallPalette
    @Environment(\.dismiss) private var dismiss

    public init(poll: VCPollPayload, palette: VelCallPalette) {
        self.poll = poll
        self.palette = palette
    }

    public var body: some View {
        let total = max(1, poll.options.reduce(0) { $0 + $1.votes })
        NavigationStack {
            List {
                Section(poll.question) {
                    ForEach(poll.options) { opt in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(opt.text)
                                    .font(.system(size: 15, weight: .semibold))
                                Spacer()
                                Text("\(opt.votes) vote\(opt.votes == 1 ? "" : "s") (\(Int((Double(opt.votes) / Double(total)) * 100))%)")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            if opt.isSelected {
                                Label("Your vote", systemImage: "checkmark.seal.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(palette.goldInk)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Poll Votes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 6. Real .zip Chat Export Sheet (With / Without Media Summary)

public struct ExportChatFormatSheet: View {
    public let chatTitle: String
    public let transcript: String
    public let mediaURLs: [String]
    public let palette: VelCallPalette
    @Environment(\.dismiss) private var dismiss

    public init(chatTitle: String, transcript: String, mediaURLs: [String] = [], palette: VelCallPalette) {
        self.chatTitle = chatTitle
        self.transcript = transcript
        self.mediaURLs = mediaURLs
        self.palette = palette
    }

    private func makeZip(includeMedia: Bool) -> URL? {
        var attached: [(name: String, data: Data)] = []
        if includeMedia {
            for (idx, raw) in mediaURLs.prefix(25).enumerated() {
                if let cached = VelCallMediaCache.shared.cachedFileURL(for: raw),
                   let bytes = try? Data(contentsOf: cached) {
                    let ext = cached.pathExtension.isEmpty ? "dat" : cached.pathExtension
                    attached.append(("media_\(idx + 1).\(ext)", bytes))
                }
            }
            if attached.isEmpty && !mediaURLs.isEmpty {
                let manifest = mediaURLs.joined(separator: "\n")
                attached.append(("media_links.txt", Data(manifest.utf8)))
            }
        }
        return try? VelCallZipExporter.writeChatExportZip(
            chatTitle: chatTitle,
            transcriptText: transcript,
            includeMedia: includeMedia,
            mediaFiles: attached
        )
    }

    @State private var zipWithMediaURL: URL?
    @State private var zipTextOnlyURL: URL?

    public var body: some View {
        NavigationStack {
            List {
                Section("EXPORT FORMAT (PKZIP ARCHIVE)") {
                    if let zipWithMedia = zipWithMediaURL {
                        ShareLink(item: zipWithMedia) {
                            Label("Attach Media (.zip)", systemImage: "doc.zipper")
                                .font(.system(size: 15, weight: .semibold))
                        }
                    } else {
                        HStack {
                            ProgressView()
                            Text("Preparing media archive…")
                                .font(.footnote)
                                .foregroundColor(palette.textSecondary)
                        }
                    }
                    if let zipTextOnly = zipTextOnlyURL {
                        ShareLink(item: zipTextOnly) {
                            Label("Without Media (.zip)", systemImage: "doc.text")
                                .font(.system(size: 15, weight: .medium))
                        }
                    }
                }
            }
            .navigationTitle("Export Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                let withMedia = makeZip(includeMedia: true)
                let textOnly = makeZip(includeMedia: false)
                zipWithMediaURL = withMedia
                zipTextOnlyURL = textOnly
            }
        }
    }
}

// MARK: - 7. Contact .vcf Save Helper & Keychain/Biometric Passkey Helper

public enum VelCallContactVCardHelper {
    public static func saveToSystemContacts(card: VCContactPayload) async -> Bool {
        let store = CNContactStore()
        let granted = (try? await store.requestAccess(for: .contacts)) ?? false
        guard granted else { return false }
        let contact = CNMutableContact()
        let parts = card.name.split(separator: " ")
        contact.givenName = parts.first.map(String.init) ?? card.name
        if parts.count > 1 {
            contact.familyName = parts.dropFirst().joined(separator: " ")
        }
        if !card.phone.isEmpty {
            contact.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: card.phone))]
        }
        let req = CNSaveRequest()
        req.add(contact, toContainerWithIdentifier: nil)
        return (try? store.execute(req)) != nil
    }
}

public enum VelCallPasskeyManager {
    private static let passkeySlot = "velcall.passkey.bound_session"

    public static var hasRegisteredPasskey: Bool {
        VelCallKeychainVault.readData(forKey: passkeySlot) != nil
    }

    public static func registerCurrentAccountAsPasskey(user: VCUser, token: String) async -> Bool {
        guard !token.isEmpty else { return false }
        let ok = await authenticateBiometric(reason: "Register Face ID Passkey for instant VelCall sign-in")
        guard ok else { return false }
        let payload: [String: Any] = [
            "token": token,
            "id": user.id,
            "name": user.name,
            "phone": user.phone ?? ""
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload) {
            VelCallKeychainVault.saveData(data, forKey: passkeySlot)
            return true
        }
        return false
    }

    public static func signInWithPasskey() async -> (token: String, user: VCUser)? {
        guard let data = VelCallKeychainVault.readData(forKey: passkeySlot),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = dict["token"] as? String,
              !token.isEmpty else {
            return nil
        }
        let ok = await authenticateBiometric(reason: "Sign in to VelCall with your saved Passkey")
        guard ok else { return nil }
        let user = VCUser(
            id: (dict["id"] as? Int) ?? 0,
            name: (dict["name"] as? String) ?? "VelCall User",
            phone: dict["phone"] as? String,
            isOnline: true
        )
        return (token, user)
    }

    private static func authenticateBiometric(reason: String) async -> Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        let ctx = LAContext()
        var err: NSError?
        if ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) {
            return (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
        }
        return false
        #endif
    }
}
