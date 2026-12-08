import SwiftUI
import AVFoundation
import AVKit
import PhotosUI
import CryptoKit
import UIKit
import Combine

// MARK: - POD & Media Image Compression (EXIF Orientation Normalization + Max 1280px JPEG)
enum DriverImageCompressor {
    static func compressJPEG(_ image: UIImage, maxDimension: CGFloat = 1280, quality: CGFloat = 0.82) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else {
            return image.jpegData(compressionQuality: quality)
        }
        let maxSide = max(size.width, size.height)
        let scaleFactor: CGFloat = maxSide > maxDimension ? (maxDimension / maxSide) : 1.0
        let targetSize = CGSize(
            width: max(1, floor(size.width * scaleFactor)),
            height: max(1, floor(size.height * scaleFactor))
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let normalized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return normalized.jpegData(compressionQuality: quality)
    }
}

// MARK: - Phase 2 Disk Video Cache Manager (`Caches/DriverReelsCache`)
final class DriverVideoCacheManager: @unchecked Sendable {
    static let shared = DriverVideoCacheManager()

    private let cacheDirectory: URL
    private let fileManager = FileManager.default
    private let lock = NSLock()
    private var inFlightUrls: Set<String> = []
    private let maxCacheBytes: Int64 = 350 * 1024 * 1024 // 350 MB cap

    init() {
        let baseCaches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let dir = baseCaches.appendingPathComponent("DriverReelsCache", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        self.cacheDirectory = dir
    }

    func localFileURL(for remoteURL: URL) -> URL {
        let digest = SHA256.hash(data: Data(remoteURL.absoluteString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        let rawExt = remoteURL.pathExtension.lowercased()
        let ext = ["mp4", "mov", "m4v"].contains(rawExt) ? rawExt : "mp4"
        return cacheDirectory.appendingPathComponent("\(hex).\(ext)")
    }

    /// Returns cached disk file URL if available; otherwise starts background caching and returns remote URL for instant streaming.
    func cachedOrRemoteURL(for remoteURL: URL) -> URL {
        // HLS manifests (.m3u8) stream natively via AVPlayer
        if remoteURL.pathExtension.lowercased() == "m3u8" {
            return remoteURL
        }
        let targetFile = localFileURL(for: remoteURL)
        if let attrs = try? fileManager.attributesOfItem(atPath: targetFile.path),
           let size = attrs[.size] as? NSNumber,
           size.int64Value > 1024 {
            return targetFile
        }
        cacheInBackground(remoteURL: remoteURL)
        return remoteURL
    }

    func preload(urls: [URL]) {
        for u in urls.prefix(3) {
            if u.pathExtension.lowercased() != "m3u8" {
                cacheInBackground(remoteURL: u)
            }
        }
    }

    private func beginInFlight(_ key: String) -> Bool {
        lock.withLock {
            if inFlightUrls.contains(key) {
                return false
            }
            inFlightUrls.insert(key)
            return true
        }
    }

    private func endInFlight(_ key: String) {
        lock.withLock {
            inFlightUrls.remove(key)
        }
    }

    private func cacheInBackground(remoteURL: URL) {
        let key = remoteURL.absoluteString
        let targetFile = localFileURL(for: remoteURL)
        if fileManager.fileExists(atPath: targetFile.path) { return }
        guard beginInFlight(key) else { return }

        Task.detached(priority: .utility) { [weak self] in
            defer {
                self?.endInFlight(key)
            }
            guard let self else { return }
            do {
                let (tempURL, response) = try await URLSession.shared.download(from: remoteURL)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 200
                guard (200...299).contains(code) else { return }
                if self.fileManager.fileExists(atPath: targetFile.path) {
                    try? self.fileManager.removeItem(at: targetFile)
                }
                try self.fileManager.moveItem(at: tempURL, to: targetFile)
                self.pruneIfNeeded()
            } catch {
                // Keep streaming remotely on transient error
            }
        }
    }

    private func pruneIfNeeded() {
        guard let files = try? fileManager.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var totalBytes: Int64 = 0
        var entries: [(url: URL, size: Int64, date: Date)] = []

        for file in files {
            if let vals = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) {
                let sz = Int64(vals.fileSize ?? 0)
                let dt = vals.contentModificationDate ?? .distantPast
                totalBytes += sz
                entries.append((file, sz, dt))
            }
        }

        guard totalBytes > maxCacheBytes else { return }
        let sortedOldest = entries.sorted { $0.date < $1.date }
        for item in sortedOldest {
            try? fileManager.removeItem(at: item.url)
            totalBytes -= item.size
            if totalBytes <= (maxCacheBytes * 3 / 4) {
                break
            }
        }
    }
}

// MARK: - Synthesized Incoming Call Ringtone (`AVAudioEngine`, Zero External Assets)
final class DriverSynthesizedRingtone: @unchecked Sendable {
    static let shared = DriverSynthesizedRingtone()

    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var isPlaying = false
    private var sampleIndex: UInt64 = 0
    private let stateLock = NSLock()

    func startRinging() {
        stateLock.lock()
        if isPlaying {
            stateLock.unlock()
            return
        }
        isPlaying = true
        sampleIndex = 0
        stateLock.unlock()

        do {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? session.setActive(true)

            let audioEngine = AVAudioEngine()
            let outputFormat = audioEngine.outputNode.inputFormat(forBus: 0)
            let sampleRate = outputFormat.sampleRate > 0 ? outputFormat.sampleRate : 44100.0
            guard let monoFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
                stopRinging()
                return
            }

            let node = AVAudioSourceNode(format: monoFormat) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
                guard let self else { return noErr }
                let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
                let twoPi = 2.0 * Double.pi

                for frame in 0..<Int(frameCount) {
                    let idx = self.sampleIndex
                    self.sampleIndex &+= 1
                    let t = Double(idx) / sampleRate
                    // Classic dual-tone phone cadence: two 0.4s pulses followed by 2.0s pause (2.8s cycle)
                    let cycle = t.truncatingRemainder(dividingBy: 2.8)
                    let activePulse = (cycle >= 0.0 && cycle < 0.42) || (cycle >= 0.58 && cycle < 1.02)
                    let sampleVal: Float
                    if activePulse {
                        let s1 = sin(twoPi * 440.0 * t)
                        let s2 = sin(twoPi * 480.0 * t)
                        sampleVal = Float((s1 + s2) * 0.14)
                    } else {
                        sampleVal = 0.0
                    }
                    for buffer in ablPointer {
                        let ptr = buffer.mData?.assumingMemoryBound(to: Float.self)
                        ptr?[frame] = sampleVal
                    }
                }
                return noErr
            }

            audioEngine.attach(node)
            audioEngine.connect(node, to: audioEngine.mainMixerNode, format: monoFormat)
            try audioEngine.start()

            stateLock.lock()
            self.engine = audioEngine
            self.sourceNode = node
            stateLock.unlock()
        } catch {
            stopRinging()
        }
    }

    func stopRinging() {
        stateLock.lock()
        isPlaying = false
        let currentEngine = engine
        engine = nil
        sourceNode = nil
        stateLock.unlock()

        currentEngine?.stop()
    }
}

// MARK: - Camera Studio Capture Models (`0.5x–3x` Optical/Hardware Zoom)
enum DriverCameraMode {
    case photoOnly
    case videoOnly
    case photoAndVideo
}

enum DriverCapturedMedia {
    case photo(Data)
    case video(URL, Data)
}

private final class DriverExportSessionBox: @unchecked Sendable {
    let exporter: AVAssetExportSession
    init(_ exporter: AVAssetExportSession) {
        self.exporter = exporter
    }
}

private final class DriverCameraHardwareBox: NSObject, @unchecked Sendable, AVCapturePhotoCaptureDelegate, AVCaptureFileOutputRecordingDelegate {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.lipslay.driver.camera.session")
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private var videoDeviceInput: AVCaptureDeviceInput?
    private var audioDeviceInput: AVCaptureDeviceInput?
    private var baseOneXFactor: CGFloat = 1.0
    private var isFrontCamera: Bool = false
    private var isTorchOn: Bool = false

    var onSessionConfigured: (@Sendable (Bool, Bool) -> Void)?
    var onPinchZoomChanged: (@Sendable (Double) -> Void)?
    var onPhotoCaptured: (@Sendable (Data) -> Void)?
    var onVideoCaptured: (@Sendable (URL, Data) -> Void)?
    var onVideoFailed: (@Sendable () -> Void)?

    func configureAndStart(isFront: Bool) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.isFrontCamera = isFront
            self.isTorchOn = false
            self.session.beginConfiguration()
            self.session.sessionPreset = .high

            for input in self.session.inputs {
                self.session.removeInput(input)
            }

            let targetPos: AVCaptureDevice.Position = isFront ? .front : .back
            let discovered = self.discoverCamera(position: targetPos)

            guard let camera = discovered.device,
                  let vInput = try? AVCaptureDeviceInput(device: camera),
                  self.session.canAddInput(vInput) else {
                self.session.commitConfiguration()
                self.onSessionConfigured?(false, false)
                return
            }

            self.session.addInput(vInput)
            self.videoDeviceInput = vInput
            self.baseOneXFactor = discovered.baseFactor

            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
               let mic = AVCaptureDevice.default(for: .audio),
               let aInput = try? AVCaptureDeviceInput(device: mic),
               self.session.canAddInput(aInput) {
                self.session.addInput(aInput)
                self.audioDeviceInput = aInput
            }

            if self.session.outputs.isEmpty {
                if self.session.canAddOutput(self.photoOutput) {
                    self.session.addOutput(self.photoOutput)
                }
                if self.session.canAddOutput(self.movieOutput) {
                    self.session.addOutput(self.movieOutput)
                }
            }

            self.session.commitConfiguration()

            if (try? camera.lockForConfiguration()) != nil {
                let clamped = min(max(camera.minAvailableVideoZoomFactor, discovered.baseFactor), camera.maxAvailableVideoZoomFactor)
                camera.videoZoomFactor = clamped
                camera.unlockForConfiguration()
            }

            if !self.session.isRunning {
                self.session.startRunning()
            }

            self.onSessionConfigured?(true, discovered.hasUltraWide)
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.movieOutput.isRecording {
                self.movieOutput.stopRecording()
            }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    func setZoomPill(_ pill: Double) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoDeviceInput?.device else { return }
            let rawFactor: CGFloat
            if pill <= 0.5 {
                if self.baseOneXFactor > 1.0 {
                    rawFactor = 1.0 // True 0.5x Ultra-Wide on Triple / DualWide virtual cameras
                } else {
                    if !self.isFrontCamera,
                       let ultra = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back),
                       ultra.uniqueID != device.uniqueID {
                        self.switchExplicitCameraDevice(ultra, baseFactor: 1.0)
                        return
                    }
                    rawFactor = device.minAvailableVideoZoomFactor
                }
            } else {
                if !self.isFrontCamera && device.deviceType == .builtInUltraWideCamera {
                    let main = self.discoverCamera(position: .back)
                    if let mainDev = main.device {
                        self.switchExplicitCameraDevice(mainDev, baseFactor: main.baseFactor, targetZoomPill: pill)
                        return
                    }
                }
                rawFactor = self.baseOneXFactor * CGFloat(pill)
            }

            let clamped = min(min(device.maxAvailableVideoZoomFactor, 12.0), max(device.minAvailableVideoZoomFactor, rawFactor))
            do {
                try device.lockForConfiguration()
                device.ramp(toVideoZoomFactor: clamped, withRate: 10.0)
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func applyPinchScale(_ delta: CGFloat) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoDeviceInput?.device else { return }
            let next = min(min(device.maxAvailableVideoZoomFactor, 10.0), max(device.minAvailableVideoZoomFactor, device.videoZoomFactor * delta))
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = next
                device.unlockForConfiguration()
                let displayZoom = Double(next / max(1.0, self.baseOneXFactor))
                self.onPinchZoomChanged?(displayZoom)
            } catch {}
        }
    }

    func setTorch(_ enabled: Bool) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.isTorchOn = enabled
            guard let device = self.videoDeviceInput?.device, device.hasTorch, !self.isFrontCamera else { return }
            do {
                try device.lockForConfiguration()
                device.torchMode = enabled ? .on : .off
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func capturePhoto() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let settings = AVCapturePhotoSettings()
            if let dev = self.videoDeviceInput?.device, dev.hasFlash && !self.isFrontCamera {
                settings.flashMode = self.isTorchOn ? .on : .off
            }
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    func startVideoRecording(to outURL: URL) {
        sessionQueue.async { [weak self] in
            guard let self, !self.movieOutput.isRecording else { return }
            self.movieOutput.startRecording(to: outURL, recordingDelegate: self)
        }
    }

    func stopVideoRecording() {
        sessionQueue.async { [weak self] in
            self?.movieOutput.stopRecording()
        }
    }

    private func discoverCamera(position: AVCaptureDevice.Position) -> (device: AVCaptureDevice?, baseFactor: CGFloat, hasUltraWide: Bool) {
        if position == .back {
            let discovery = AVCaptureDevice.DiscoverySession(
                deviceTypes: [
                    .builtInTripleCamera,
                    .builtInDualWideCamera,
                    .builtInDualCamera,
                    .builtInWideAngleCamera
                ],
                mediaType: .video,
                position: .back
            )
            if let dev = discovery.devices.first {
                let isVirtualUltraWide = (dev.deviceType == .builtInTripleCamera || dev.deviceType == .builtInDualWideCamera)
                let switchOver = dev.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue ?? 2.0
                let base: CGFloat = isVirtualUltraWide ? CGFloat(switchOver) : 1.0
                return (dev, base, isVirtualUltraWide)
            }
        } else {
            if let front = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) {
                return (front, 1.0, false)
            }
        }
        return (AVCaptureDevice.default(for: .video), 1.0, false)
    }

    private func switchExplicitCameraDevice(_ newDevice: AVCaptureDevice, baseFactor: CGFloat, targetZoomPill: Double? = nil) {
        guard let newInput = try? AVCaptureDeviceInput(device: newDevice) else { return }
        session.beginConfiguration()
        if let old = videoDeviceInput {
            session.removeInput(old)
        }
        if session.canAddInput(newInput) {
            session.addInput(newInput)
            videoDeviceInput = newInput
            baseOneXFactor = baseFactor
        }
        session.commitConfiguration()
        if let pill = targetZoomPill {
            let target = min(min(newDevice.maxAvailableVideoZoomFactor, 12.0), max(newDevice.minAvailableVideoZoomFactor, baseFactor * CGFloat(pill)))
            if (try? newDevice.lockForConfiguration()) != nil {
                newDevice.videoZoomFactor = target
                newDevice.unlockForConfiguration()
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else { return }
        let compressed: Data
        if let img = UIImage(data: data), let jpg = DriverImageCompressor.compressJPEG(img) {
            compressed = jpg
        } else {
            compressed = data
        }
        onPhotoCaptured?(compressed)
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        guard error == nil else {
            onVideoFailed?()
            return
        }
        let mp4URL = FileManager.default.temporaryDirectory
            .appendingPathComponent("driver_reel_\(Int(Date().timeIntervalSince1970)).mp4")
        try? FileManager.default.removeItem(at: mp4URL)

        let asset = AVURLAsset(url: outputFileURL)
        if let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetMediumQuality),
           exporter.supportedFileTypes.contains(.mp4) {
            exporter.outputURL = mp4URL
            exporter.outputFileType = .mp4
            exporter.shouldOptimizeForNetworkUse = true
            let exportBox = DriverExportSessionBox(exporter)
            exporter.exportAsynchronously { [weak self] in
                let finalURL = (exportBox.exporter.status == .completed) ? mp4URL : outputFileURL
                if let data = try? Data(contentsOf: finalURL) {
                    self?.onVideoCaptured?(finalURL, data)
                } else {
                    self?.onVideoFailed?()
                }
            }
        } else if let data = try? Data(contentsOf: outputFileURL) {
            onVideoCaptured?(outputFileURL, data)
        } else {
            onVideoFailed?()
        }
    }
}

@MainActor
final class DriverCameraController: ObservableObject {
    private let hardware = DriverCameraHardwareBox()
    var session: AVCaptureSession { hardware.session }

    @Published var isAuthorized: Bool = false
    @Published var isHardwareAvailable: Bool = false
    @Published var isFrontCamera: Bool = false
    @Published var isTorchOrRingLightOn: Bool = false
    @Published var selectedZoomPill: Double = 1.0
    @Published var supportsUltraWideHalfX: Bool = false
    @Published var isRecordingVideo: Bool = false
    @Published var recordingSeconds: Int = 0
    @Published var capturedMedia: DriverCapturedMedia?
    @Published var statusError: String?

    private var timerTask: Task<Void, Never>?

    var availableZoomPills: [Double] {
        [0.5, 1.0, 2.0, 3.0]
    }

    init() {
        hardware.onSessionConfigured = { [weak self] available, hasUltraWide in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isHardwareAvailable = available
                self.supportsUltraWideHalfX = hasUltraWide
                if available {
                    self.selectedZoomPill = 1.0
                }
            }
        }
        hardware.onPinchZoomChanged = { [weak self] displayZoom in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if abs(displayZoom - 0.5) < 0.2 { self.selectedZoomPill = 0.5 }
                else if abs(displayZoom - 1.0) < 0.25 { self.selectedZoomPill = 1.0 }
                else if abs(displayZoom - 2.0) < 0.35 { self.selectedZoomPill = 2.0 }
                else if abs(displayZoom - 3.0) < 0.45 { self.selectedZoomPill = 3.0 }
            }
        }
        hardware.onPhotoCaptured = { [weak self] compressed in
            Task { @MainActor [weak self] in
                self?.capturedMedia = .photo(compressed)
            }
        }
        hardware.onVideoCaptured = { [weak self] url, data in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isRecordingVideo = false
                self.capturedMedia = .video(url, data)
            }
        }
        hardware.onVideoFailed = { [weak self] in
            Task { @MainActor [weak self] in
                self?.isRecordingVideo = false
            }
        }
    }

    func start() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            self.isAuthorized = true
            hardware.configureAndStart(isFront: isFrontCamera)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isAuthorized = granted
                    if granted {
                        self.hardware.configureAndStart(isFront: self.isFrontCamera)
                    }
                }
            }
        default:
            self.isAuthorized = false
            self.statusError = "Camera access disabled in Settings. You can still pick from Library below."
        }
    }

    func stop() {
        timerTask?.cancel()
        hardware.stop()
    }

    func setZoomPill(_ pill: Double) {
        selectedZoomPill = pill
        hardware.setZoomPill(pill)
    }

    func applyPinchScale(_ delta: CGFloat) {
        hardware.applyPinchScale(delta)
    }

    func flipCamera() {
        isFrontCamera.toggle()
        isTorchOrRingLightOn = false
        hardware.configureAndStart(isFront: isFrontCamera)
    }

    func toggleTorchOrRingLight() {
        let next = !isTorchOrRingLightOn
        isTorchOrRingLightOn = next
        hardware.setTorch(next)
    }

    func capturePhoto() {
        hardware.capturePhoto()
    }

    func toggleVideoRecording() {
        if isRecordingVideo {
            timerTask?.cancel()
            hardware.stopVideoRecording()
            isRecordingVideo = false
        } else {
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            }
            let outURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("driver_studio_\(Int(Date().timeIntervalSince1970)).mov")
            try? FileManager.default.removeItem(at: outURL)

            isRecordingVideo = true
            recordingSeconds = 0
            timerTask?.cancel()
            timerTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard let self, self.isRecordingVideo else { break }
                    self.recordingSeconds += 1
                    if self.recordingSeconds >= 60 {
                        self.toggleVideoRecording()
                        break
                    }
                }
            }

            hardware.startVideoRecording(to: outURL)
        }
    }
}

struct DriverCameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    final class VideoPreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var videoPreviewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> VideoPreviewUIView {
        let view = VideoPreviewUIView()
        view.backgroundColor = .black
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: VideoPreviewUIView, context: Context) {
        if uiView.videoPreviewLayer.session !== session {
            uiView.videoPreviewLayer.session = session
        }
    }
}

// MARK: - Universal `0.5x–3x` Camera Studio Sheet (POD, Reels, Stories, Chat & KYC)
struct DriverCameraStudioSheet: View {
    @Environment(\.dismiss) private var dismiss
    var title: String = "Camera Studio"
    var mode: DriverCameraMode = .photoAndVideo
    let onCapture: (DriverCapturedMedia) -> Void

    @StateObject private var controller = DriverCameraController()
    @State private var captureVideoSubMode: Bool = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var lastPinchValue: CGFloat = 1.0
    @State private var reviewPlayer: AVPlayer?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let captured = controller.capturedMedia {
                capturedReviewOverlay(captured)
            } else {
                liveCameraBody
            }
        }
        .onAppear {
            captureVideoSubMode = (mode == .videoOnly)
            controller.start()
        }
        .onDisappear {
            reviewPlayer?.pause()
            reviewPlayer = nil
            controller.stop()
        }
    }

    private var liveCameraBody: some View {
        ZStack {
            if controller.isHardwareAvailable {
                DriverCameraPreviewView(session: controller.session)
                    .ignoresSafeArea()
                    .gesture(
                        MagnificationGesture()
                            .onChanged { val in
                                let delta = val / lastPinchValue
                                lastPinchValue = val
                                controller.applyPinchScale(delta)
                            }
                            .onEnded { _ in
                                lastPinchValue = 1.0
                            }
                    )
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 54))
                        .foregroundStyle(DriverPalette.coral)
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(controller.statusError ?? "Camera preview unavailable on Simulator. Pick a photo or video from your Library below.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                }
            }

            // Front-facing Ring-Light glow when torch/ring-light is toggled on front camera
            if controller.isFrontCamera && controller.isTorchOrRingLightOn {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(Color.white.opacity(0.92), lineWidth: 26)
                    .blur(radius: 8)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            VStack {
                // Top Control Bar: Close, Title/Timer, Ring-Light/Torch, Flip
                HStack(spacing: 12) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.headline.bold())
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.5))
                            .clipShape(Circle())
                    }

                    Spacer()

                    if controller.isRecordingVideo {
                        HStack(spacing: 6) {
                            Circle().fill(Color.red).frame(width: 8, height: 8)
                            Text(String(format: "REC %02d:%02d", controller.recordingSeconds / 60, controller.recordingSeconds % 60))
                                .font(.caption.monospacedDigit().bold())
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.red.opacity(0.35))
                        .clipShape(Capsule())
                    } else {
                        Text(title)
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.45))
                            .clipShape(Capsule())
                    }

                    Spacer()

                    Button {
                        controller.toggleTorchOrRingLight()
                    } label: {
                        Image(systemName: controller.isTorchOrRingLightOn ? "bolt.fill" : "bolt.slash.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(controller.isTorchOrRingLightOn ? DriverPalette.amber : .white)
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.5))
                            .clipShape(Circle())
                    }

                    Button {
                        controller.flipCamera()
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.5))
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                Spacer()

                // `0.5x`, `1x`, `2x`, `3x` Optical/Digital Zoom Pill Selector
                HStack(spacing: 8) {
                    ForEach(controller.availableZoomPills, id: \.self) { z in
                        let isSelected = abs(controller.selectedZoomPill - z) < 0.05
                        let label = z == 0.5 ? "0.5x" : "\(Int(z))x"
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            controller.setZoomPill(z)
                        } label: {
                            Text(label)
                                .font(.system(size: 12, weight: .heavy, design: .rounded))
                                .foregroundStyle(isSelected ? Color.black : Color.white)
                                .frame(width: 42, height: 32)
                                .background(isSelected ? DriverPalette.gold : Color.black.opacity(0.55))
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule()
                                        .stroke(Color.white.opacity(isSelected ? 0.0 : 0.25), lineWidth: 1)
                                )
                        }
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .background(Color.black.opacity(0.42))
                .clipShape(Capsule())
                .padding(.bottom, 12)

                // Photo / Video Mode Switcher
                if mode == .photoAndVideo && !controller.isRecordingVideo {
                    HStack(spacing: 18) {
                        Button {
                            captureVideoSubMode = false
                        } label: {
                            Text("PHOTO")
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(!captureVideoSubMode ? DriverPalette.gold : .white.opacity(0.65))
                        }
                        Button {
                            captureVideoSubMode = true
                        } label: {
                            Text("VIDEO (.MP4)")
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(captureVideoSubMode ? DriverPalette.coral : .white.opacity(0.65))
                        }
                    }
                    .padding(.bottom, 10)
                }

                // Bottom Shutter & Gallery Row
                HStack {
                    PhotosPicker(
                        selection: $pickerItem,
                        matching: mode == .photoOnly ? .images : (mode == .videoOnly ? .videos : .any(of: [.images, .videos]))
                    ) {
                        VStack(spacing: 3) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                                .frame(width: 46, height: 46)
                                .background(Color.white.opacity(0.18))
                                .clipShape(Circle())
                            Text("Library")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .onChange(of: pickerItem) { _, newItem in
                        guard let newItem else { return }
                        Task {
                            await handlePickedItem(newItem)
                            pickerItem = nil
                        }
                    }

                    Spacer()

                    // Shutter Button
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        if captureVideoSubMode {
                            controller.toggleVideoRecording()
                        } else {
                            controller.capturePhoto()
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .stroke(Color.white, lineWidth: 4)
                                .frame(width: 76, height: 76)
                            if captureVideoSubMode {
                                RoundedRectangle(cornerRadius: controller.isRecordingVideo ? 8 : 32)
                                    .fill(Color.red)
                                    .frame(
                                        width: controller.isRecordingVideo ? 30 : 62,
                                        height: controller.isRecordingVideo ? 30 : 62
                                    )
                            } else {
                                Circle()
                                    .fill(Color.white)
                                    .frame(width: 62, height: 62)
                            }
                        }
                    }
                    .disabled(!controller.isHardwareAvailable)

                    Spacer()

                    Color.clear.frame(width: 46, height: 46)
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 26)
            }
        }
    }

    @ViewBuilder
    private func capturedReviewOverlay(_ media: DriverCapturedMedia) -> some View {
        VStack(spacing: 16) {
            Spacer()
            switch media {
            case .photo(let data):
                if let uiImage = UIImage(data: data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .padding(.horizontal, 16)
                }
            case .video(let url, _):
                VideoPlayer(player: reviewPlayer)
                    .frame(height: 440)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .padding(.horizontal, 16)
                    .onAppear {
                        reviewPlayer?.pause()
                        reviewPlayer = AVPlayer(url: url)
                    }
                    .onChange(of: url) { _, newUrl in
                        reviewPlayer?.pause()
                        reviewPlayer = AVPlayer(url: newUrl)
                    }
            }
            Spacer()

            HStack(spacing: 14) {
                Button {
                    reviewPlayer?.pause()
                    reviewPlayer = nil
                    controller.capturedMedia = nil
                } label: {
                    Label("Retake", systemImage: "arrow.counterclockwise")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Color.white.opacity(0.18))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }

                Button {
                    reviewPlayer?.pause()
                    reviewPlayer = nil
                    onCapture(media)
                    dismiss()
                } label: {
                    Label("Use Media", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(DriverPalette.emerald)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
        }
    }

    private func handlePickedItem(_ item: PhotosPickerItem) async {
        let isVid = item.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
        if isVid {
            if let data = try? await item.loadTransferable(type: Data.self) {
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("picked_video_\(Int(Date().timeIntervalSince1970)).mp4")
                try? data.write(to: tmp)
                await MainActor.run {
                    controller.capturedMedia = .video(tmp, data)
                }
            }
        } else if let data = try? await item.loadTransferable(type: Data.self) {
            let normalized: Data
            if let ui = UIImage(data: data), let jpg = DriverImageCompressor.compressJPEG(ui) {
                normalized = jpg
            } else {
                normalized = data
            }
            await MainActor.run {
                controller.capturedMedia = .photo(normalized)
            }
        }
    }
}
