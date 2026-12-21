import SwiftUI
import AVFoundation
import PhotosUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Captured media payload returned by `LipslayCameraStudioView`.
struct CapturedStudioMedia: Identifiable {
    enum Kind: String {
        case photo
        case video
    }

    let id = UUID()
    let kind: Kind
    let data: Data
    let fileURL: URL?
    let mimeType: String
}

// MARK: - Live AVCaptureVideoPreviewLayer Host

private final class StudioPreviewUIView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var videoPreviewLayer: AVCaptureVideoPreviewLayer {
        // Safe cast guaranteed by `layerClass` override above.
        layer as! AVCaptureVideoPreviewLayer
    }
}

private struct CameraPreviewContainer: UIViewRepresentable {
    let session: AVCaptureSession
    var framingMode: LipslayCameraStudioController.CameraFramingMode = .nat

    func makeUIView(context: Context) -> StudioPreviewUIView {
        let view = StudioPreviewUIView()
        view.backgroundColor = .black
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = framingMode == .fill ? .resizeAspectFill : .resizeAspect
        return view
    }

    func updateUIView(_ uiView: StudioPreviewUIView, context: Context) {
        if uiView.videoPreviewLayer.session !== session {
            uiView.videoPreviewLayer.session = session
        }
        uiView.videoPreviewLayer.videoGravity = framingMode == .fill ? .resizeAspectFill : .resizeAspect
    }
}

// MARK: - Hardware Camera Session Controller

@MainActor
final class LipslayCameraStudioController: NSObject, ObservableObject {
    enum Mode: String, CaseIterable {
        case photo = "Photo"
        case video = "Video"
    }

    enum CameraFramingMode: String, CaseIterable {
        case fit = "Fit"
        case nat = "Nat"
        case fill = "Fill"

        func next() -> CameraFramingMode {
            switch self {
            case .fit: return .nat
            case .nat: return .fill
            case .fill: return .fit
            }
        }
    }

    private final class SessionBox {
        let captureSession = AVCaptureSession()
        let photoOutput = AVCapturePhotoOutput()
        let movieOutput = AVCaptureMovieFileOutput()
        var currentVideoInput: AVCaptureDeviceInput?
        var currentAudioInput: AVCaptureDeviceInput?
        var baseOneXZoomFactor: CGFloat = 1.0
        var usingSeparateUltraWideDevice = false
    }

    private let box = SessionBox()
    var captureSession: AVCaptureSession { box.captureSession }
    private let sessionQueue = DispatchQueue(label: "com.lipslay.customer.camera.studio", qos: .userInitiated)

    @Published var mode: Mode = .photo
    @Published var framingMode: CameraFramingMode = .nat
    @Published var isFrontCamera = false
    @Published var isLightOn = false
    @Published var beautyGlowEnabled = false
    @Published var countdownSeconds: Int = 0 // 0 = Off, 3 = 3s, 10 = 10s
    @Published var activeCountdown: Int = 0
    @Published var maxVideoDurationSeconds: Int = 30 // 15, 30, 60
    @Published var isRecording = false
    @Published var recordingElapsed: Double = 0
    @Published var displayZoom: CGFloat = 1.0
    @Published var hasUltraWideSupport = false
    @Published var isCameraAuthorized = false
    @Published var isHardwareAvailable = false
    @Published var statusError: String?
    @Published var capturedPreview: CapturedStudioMedia?

    private var recordingTimer: Timer?
    private var countdownTask: Task<Void, Never>?
    private var pinchBaseDisplayZoom: CGFloat = 1.0
    private var applyGlowOnNextPhoto = false

    let zoomPresets: [CGFloat] = [0.5, 1.0, 2.0, 3.0]
    let countdownOptions: [Int] = [0, 3, 10]
    let durationOptions: [Int] = [15, 30, 60]

    func start(initialMode: Mode) {
        self.mode = initialMode
        Task {
            let camStatus = AVCaptureDevice.authorizationStatus(for: .video)
            let granted: Bool
            if camStatus == .authorized {
                granted = true
            } else if camStatus == .notDetermined {
                granted = await AVCaptureDevice.requestAccess(for: .video)
            } else {
                granted = false
            }

            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            }

            self.isCameraAuthorized = granted
            guard granted else {
                self.statusError = "Camera access is disabled. Enable Camera in Settings or pick from Photos."
                return
            }

            configureSession(position: isFrontCamera ? .front : .back, preferSeparateUltraWide: false)
        }
    }

    func stop() {
        countdownTask?.cancel()
        stopRecordingTimer()
        if isFrontCamera && isLightOn {
            isLightOn = false
        }
        let box = self.box
        sessionQueue.async {
            if box.movieOutput.isRecording {
                box.movieOutput.stopRecording()
            }
            if box.captureSession.isRunning {
                box.captureSession.stopRunning()
            }
        }
    }

    func flipCamera() {
        guard !isRecording else { return }
        let nextFront = !isFrontCamera
        isFrontCamera = nextFront
        displayZoom = 1.0
        pinchBaseDisplayZoom = 1.0
        if nextFront {
            setHardwareTorch(false)
        }
        configureSession(position: nextFront ? .front : .back, preferSeparateUltraWide: false)
    }

    func toggleLight() {
        isLightOn.toggle()
        if !isFrontCamera {
            setHardwareTorch(isLightOn)
        }
    }

    func selectZoomPreset(_ targetZoom: CGFloat) {
        guard !isFrontCamera else {
            displayZoom = 1.0
            applyZoomFactor(1.0, animated: true)
            return
        }

        if targetZoom < 1.0 {
            if box.baseOneXZoomFactor > 1.1 {
                displayZoom = 0.5
                pinchBaseDisplayZoom = 0.5
                applyZoomFactor(1.0, animated: true)
            } else if Self.hasSeparateUltraWideBackCamera() {
                displayZoom = 0.5
                pinchBaseDisplayZoom = 0.5
                if !box.usingSeparateUltraWideDevice {
                    configureSession(position: .back, preferSeparateUltraWide: true)
                } else {
                    applyZoomFactor(1.0, animated: true)
                }
            } else {
                displayZoom = 1.0
                pinchBaseDisplayZoom = 1.0
                applyZoomFactor(1.0, animated: true)
            }
        } else {
            displayZoom = targetZoom
            pinchBaseDisplayZoom = targetZoom
            if box.usingSeparateUltraWideDevice {
                configureSession(position: .back, preferSeparateUltraWide: false, initialDisplayZoom: targetZoom)
            } else {
                let rawFactor = targetZoom * box.baseOneXZoomFactor
                applyZoomFactor(rawFactor, animated: true)
            }
        }
    }

    func handlePinchChanged(_ scale: CGFloat) {
        let minDisplay: CGFloat = (!isFrontCamera && hasUltraWideSupport) ? 0.5 : 1.0
        let maxDisplay: CGFloat = isFrontCamera ? 3.0 : 6.0
        let proposed = min(max(pinchBaseDisplayZoom * scale, minDisplay), maxDisplay)

        if !isFrontCamera && box.baseOneXZoomFactor <= 1.1 && Self.hasSeparateUltraWideBackCamera() {
            if proposed < 0.8 && !box.usingSeparateUltraWideDevice && !isRecording {
                displayZoom = 0.5
                configureSession(position: .back, preferSeparateUltraWide: true)
                return
            } else if proposed >= 0.95 && box.usingSeparateUltraWideDevice && !isRecording {
                displayZoom = max(1.0, proposed)
                configureSession(position: .back, preferSeparateUltraWide: false, initialDisplayZoom: displayZoom)
                return
            }
        }

        displayZoom = (proposed * 10).rounded() / 10
        let rawFactor: CGFloat
        if box.usingSeparateUltraWideDevice {
            rawFactor = max(1.0, proposed * 2.0)
        } else {
            rawFactor = proposed * box.baseOneXZoomFactor
        }
        applyZoomFactor(rawFactor, animated: false)
    }

    func handlePinchEnded() {
        pinchBaseDisplayZoom = displayZoom
    }

    func triggerShutter() {
        if isRecording {
            stopVideoRecording()
            return
        }
        if activeCountdown > 0 {
            countdownTask?.cancel()
            activeCountdown = 0
            return
        }
        if countdownSeconds > 0 {
            activeCountdown = countdownSeconds
            countdownTask = Task { [weak self] in
                guard let self else { return }
                while self.activeCountdown > 0 && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { return }
                    self.activeCountdown -= 1
                }
                if !Task.isCancelled {
                    self.performImmediateCapture()
                }
            }
        } else {
            performImmediateCapture()
        }
    }

    func retake() {
        if let url = capturedPreview?.fileURL {
            try? FileManager.default.removeItem(at: url)
        }
        capturedPreview = nil
    }

    private func performImmediateCapture() {
        guard isHardwareAvailable else {
            statusError = "Live camera lens unavailable on Simulator — pick from Photos."
            return
        }
        switch mode {
        case .photo:
            capturePhotoNow()
        case .video:
            startVideoRecording()
        }
    }

    private func capturePhotoNow() {
        applyGlowOnNextPhoto = beautyGlowEnabled
        let shouldFlash = !isFrontCamera && isLightOn
        let box = self.box
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let settings = AVCapturePhotoSettings()
            if let device = box.currentVideoInput?.device, device.isFlashAvailable {
                settings.flashMode = shouldFlash ? .on : .off
            }
            box.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    private func startVideoRecording() {
        let maxDur = Double(maxVideoDurationSeconds)
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lipslay_studio_\(UUID().uuidString).mov")
        try? FileManager.default.removeItem(at: outURL)

        isRecording = true
        recordingElapsed = 0
        startRecordingTimer(maxSeconds: maxDur)

        if !isFrontCamera && isLightOn {
            setHardwareTorch(true)
        }

        let box = self.box
        let mirror = isFrontCamera
        sessionQueue.async { [weak self] in
            guard let self else { return }
            box.movieOutput.maxRecordedDuration = CMTime(seconds: maxDur, preferredTimescale: 600)
            if let conn = box.movieOutput.connection(with: .video), conn.isVideoMirroringSupported {
                conn.isVideoMirrored = mirror
            }
            box.movieOutput.startRecording(to: outURL, recordingDelegate: self)
        }
    }

    func stopVideoRecording() {
        stopRecordingTimer()
        let box = self.box
        sessionQueue.async {
            if box.movieOutput.isRecording {
                box.movieOutput.stopRecording()
            }
        }
    }

    private func startRecordingTimer(maxSeconds: Double) {
        stopRecordingTimer()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording else { return }
                self.recordingElapsed += 0.1
                if self.recordingElapsed >= maxSeconds {
                    self.stopVideoRecording()
                }
            }
        }
    }

    private func stopRecordingTimer() {
        recordingTimer?.invalidate()
        recordingTimer = nil
    }

    // MARK: - Device & Multi-Lens Configuration

    nonisolated private static func selectBackCamera(preferSeparateUltraWide: Bool) -> (device: AVCaptureDevice?, baseOneX: CGFloat, isSeparateUW: Bool, supportsUW: Bool) {
        if !preferSeparateUltraWide {
            let virtualSession = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera],
                mediaType: .video,
                position: .back
            )
            if let virtualCam = virtualSession.devices.first {
                let switchOver = virtualCam.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue ?? 2.0
                return (virtualCam, CGFloat(switchOver), false, true)
            }
        }

        let hasUW = hasSeparateUltraWideBackCamera()
        if preferSeparateUltraWide,
           let uw = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) {
            return (uw, 1.0, true, true)
        }

        let fallbackSession = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInDualCamera, .builtInWideAngleCamera],
            mediaType: .video,
            position: .back
        )
        let wide = fallbackSession.devices.first ?? AVCaptureDevice.default(for: .video)
        return (wide, 1.0, false, hasUW)
    }

    nonisolated private static func hasSeparateUltraWideBackCamera() -> Bool {
        AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil
    }

    private func configureSession(position: AVCaptureDevice.Position, preferSeparateUltraWide: Bool, initialDisplayZoom: CGFloat = 1.0) {
        let box = self.box
        sessionQueue.async { [weak self] in
            let device: AVCaptureDevice?
            let oneX: CGFloat
            let separateUW: Bool
            let supportsUW: Bool

            if position == .front {
                let frontDiscovery = AVCaptureDevice.DiscoverySession(
                    deviceTypes: [.builtInTrueDepthCamera, .builtInWideAngleCamera],
                    mediaType: .video,
                    position: .front
                )
                device = frontDiscovery.devices.first
                oneX = 1.0
                separateUW = false
                supportsUW = false
            } else {
                let selected = Self.selectBackCamera(preferSeparateUltraWide: preferSeparateUltraWide)
                device = selected.device
                oneX = selected.baseOneX
                separateUW = selected.isSeparateUW
                supportsUW = selected.supportsUW
            }

            guard let cameraDevice = device,
                  let newVideoInput = try? AVCaptureDeviceInput(device: cameraDevice) else {
                Task { @MainActor [weak self] in
                    self?.isHardwareAvailable = false
                }
                return
            }

            box.captureSession.beginConfiguration()
            if box.captureSession.canSetSessionPreset(.hd1280x720) {
                box.captureSession.sessionPreset = .hd1280x720
            } else if box.captureSession.canSetSessionPreset(.high) {
                box.captureSession.sessionPreset = .high
            }

            if let oldInput = box.currentVideoInput {
                box.captureSession.removeInput(oldInput)
            }
            if box.captureSession.canAddInput(newVideoInput) {
                box.captureSession.addInput(newVideoInput)
                box.currentVideoInput = newVideoInput
            }

            if box.currentAudioInput == nil,
               AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
               let mic = AVCaptureDevice.default(for: .audio),
               let micInput = try? AVCaptureDeviceInput(device: mic),
               box.captureSession.canAddInput(micInput) {
                box.captureSession.addInput(micInput)
                box.currentAudioInput = micInput
            }

            if !box.captureSession.outputs.contains(box.photoOutput),
               box.captureSession.canAddOutput(box.photoOutput) {
                box.captureSession.addOutput(box.photoOutput)
            }

            if !box.captureSession.outputs.contains(box.movieOutput),
               box.captureSession.canAddOutput(box.movieOutput) {
                box.captureSession.addOutput(box.movieOutput)
            }

            box.baseOneXZoomFactor = oneX
            box.usingSeparateUltraWideDevice = separateUW

            let desiredRawZoom = separateUW ? 1.0 : (initialDisplayZoom * oneX)
            let clamped = min(max(desiredRawZoom, cameraDevice.minAvailableVideoZoomFactor), cameraDevice.maxAvailableVideoZoomFactor)
            if (try? cameraDevice.lockForConfiguration()) != nil {
                cameraDevice.videoZoomFactor = clamped
                cameraDevice.unlockForConfiguration()
            }

            box.captureSession.commitConfiguration()

            if !box.captureSession.isRunning {
                box.captureSession.startRunning()
            }

            let finalDisplayZoom: CGFloat = separateUW ? 0.5 : initialDisplayZoom
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isHardwareAvailable = true
                self.hasUltraWideSupport = supportsUW
                self.displayZoom = finalDisplayZoom
                self.pinchBaseDisplayZoom = finalDisplayZoom
                self.statusError = nil
            }
        }
    }

    private func applyZoomFactor(_ rawFactor: CGFloat, animated: Bool) {
        let box = self.box
        sessionQueue.async {
            guard let device = box.currentVideoInput?.device else { return }
            let clamped = min(max(rawFactor, device.minAvailableVideoZoomFactor), min(device.maxAvailableVideoZoomFactor, 12.0))
            do {
                try device.lockForConfiguration()
                if animated {
                    device.ramp(toVideoZoomFactor: clamped, withRate: 8.0)
                } else {
                    device.cancelVideoZoomRamp()
                    device.videoZoomFactor = clamped
                }
                device.unlockForConfiguration()
            } catch {
                // Non-fatal zoom lock contention
            }
        }
    }

    private func setHardwareTorch(_ on: Bool) {
        let box = self.box
        sessionQueue.async {
            guard let device = box.currentVideoInput?.device,
                  device.hasTorch else { return }
            do {
                try device.lockForConfiguration()
                device.torchMode = on ? .on : .off
                device.unlockForConfiguration()
            } catch {
                // Torch unsupported in active thermal state
            }
        }
    }

    enum StudioColorFilter: String, CaseIterable, Identifiable {
        case original = "Original"
        case warm = "Warm"
        case noir = "Noir"
        case vivid = "Vivid"
        case rose = "Rose"
        var id: String { rawValue }
    }

    @Published var selectedFilter: StudioColorFilter = .original
    @Published var focusIndicatorPoint: CGPoint? = nil

    func focus(at devicePoint: CGPoint, viewPoint: CGPoint) {
        focusIndicatorPoint = viewPoint
        let box = self.box
        sessionQueue.async {
            guard let device = box.currentVideoInput?.device else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = devicePoint
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = devicePoint
                    device.exposureMode = .autoExpose
                }
                device.unlockForConfiguration()
            } catch {
                // Ignore unsupported focus point
            }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if self?.focusIndicatorPoint == viewPoint {
                self?.focusIndicatorPoint = nil
            }
        }
    }

    nonisolated private static func applyBeautyGlowFilter(to data: Data) -> Data {
        guard let ciImage = CIImage(data: data) else { return data }
        let context = CIContext(options: nil)
        let controls = CIFilter.colorControls()
        controls.inputImage = ciImage
        controls.brightness = 0.04
        controls.saturation = 1.08
        controls.contrast = 1.03

        let bloom = CIFilter.bloom()
        bloom.inputImage = controls.outputImage ?? ciImage
        bloom.intensity = 0.22
        bloom.radius = 8.0

        guard let output = bloom.outputImage ?? controls.outputImage,
              let cgImage = context.createCGImage(output, from: ciImage.extent) else {
            return data
        }
        let uiImage = UIImage(cgImage: cgImage, scale: 1.0, orientation: UIImage(data: data)?.imageOrientation ?? .up)
        return uiImage.jpegData(compressionQuality: 0.92) ?? data
    }
}

extension LipslayCameraStudioController: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let rawData = photo.fileDataRepresentation() else {
            Task { @MainActor [weak self] in
                self?.statusError = error?.localizedDescription ?? "Could not capture photo."
            }
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let useGlow = self.applyGlowOnNextPhoto
            let isMirroredFront = self.isFrontCamera

            let processedData = await Task.detached(priority: .userInitiated) { () -> Data in
                var baseData = rawData
                if isMirroredFront, let img = UIImage(data: rawData), let cg = img.cgImage {
                    let flipped = UIImage(cgImage: cg, scale: img.scale, orientation: .leftMirrored)
                    if let d = flipped.jpegData(compressionQuality: 0.92) {
                        baseData = d
                    }
                }
                return useGlow ? Self.applyBeautyGlowFilter(to: baseData) : baseData
            }.value

            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("lipslay_photo_\(UUID().uuidString).jpg")
            try? processedData.write(to: tempURL, options: .atomic)

            self.capturedPreview = CapturedStudioMedia(
                kind: .photo,
                data: processedData,
                fileURL: tempURL,
                mimeType: "image/jpeg"
            )
        }
    }
}

extension LipslayCameraStudioController: AVCaptureFileOutputRecordingDelegate {
    nonisolated func fileOutput(_ output: AVCaptureFileOutput,
                                didFinishRecordingTo outputFileURL: URL,
                                from connections: [AVCaptureConnection],
                                error: Error?) {
        let data = try? Data(contentsOf: outputFileURL)
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isRecording = false
            self.stopRecordingTimer()
            if !self.isFrontCamera && self.isLightOn {
                self.setHardwareTorch(false)
                self.isLightOn = false
            }

            if let data, !data.isEmpty {
                self.capturedPreview = CapturedStudioMedia(
                    kind: .video,
                    data: data,
                    fileURL: outputFileURL,
                    mimeType: "video/quicktime"
                )
            } else if let error {
                self.statusError = error.localizedDescription
            }
        }
    }
}

// MARK: - Full-Screen Lipslay Camera Studio View

struct LipslayCameraStudioView: View {
    var initialMode: LipslayCameraStudioController.Mode = .photo
    var allowVideo: Bool = true
    let onCapture: (CapturedStudioMedia) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = LipslayCameraStudioController()
    @State private var pickerItem: PhotosPickerItem?
    @State private var previousBrightness: CGFloat?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Live Camera Viewfinder or Simulator Studio Backdrop
            if controller.isHardwareAvailable {
                GeometryReader { camGeo in
                    ZStack {
                        CameraPreviewContainer(session: controller.captureSession, framingMode: controller.framingMode)
                            .scaleEffect(controller.framingMode == .nat ? 1.06 : 1.0)
                            .colorMultiply(filterTint(for: controller.selectedFilter))
                            .saturation(controller.selectedFilter == .noir ? 0.0 : (controller.selectedFilter == .vivid ? 1.35 : 1.0))
                        if let pt = controller.focusIndicatorPoint {
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color(hex: 0xFACC15), lineWidth: 2)
                                .frame(width: 64, height: 64)
                                .position(pt)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        let nx = max(0, min(1, location.x / max(1, camGeo.size.width)))
                        let ny = max(0, min(1, location.y / max(1, camGeo.size.height)))
                        controller.focus(at: CGPoint(x: nx, y: ny), viewPoint: location)
                    }
                }
                .ignoresSafeArea()
                .gesture(
                    MagnificationGesture()
                        .onChanged { val in
                            controller.handlePinchChanged(val)
                        }
                        .onEnded { _ in
                            controller.handlePinchEnded()
                        }
                )
            } else {
                LinearGradient(
                    colors: [Color(hex: 0x1E1B4B), Color(hex: 0x4C0519), Color(hex: 0x090D16)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()
                VStack(spacing: 12) {
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 56, weight: .light))
                        .foregroundColor(.white.opacity(0.75))
                    Text(controller.statusError ?? "Lipslay Camera Studio")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                    PhotosPicker(
                        selection: $pickerItem,
                        matching: allowVideo ? .any(of: [.images, .videos]) : .images
                    ) {
                        Label("Select from Photo Library", systemImage: "photo.on.rectangle.angled")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(Color(hex: 0xFDE047))
                            .clipShape(Capsule())
                    }
                }
            }

            // Beauty Glow Soft Diffusion Overlay
            if controller.beautyGlowEnabled {
                RadialGradient(
                    colors: [
                        Color(hex: 0xFFE4E6, alpha: 0.16),
                        Color(hex: 0xFDE68A, alpha: 0.10),
                        Color(hex: 0xFB7185, alpha: 0.12)
                    ],
                    center: .center,
                    startRadius: 30,
                    endRadius: 460
                )
                .blendMode(.screen)
                .allowsHitTesting(false)
                .ignoresSafeArea()
            }

            // Warm Front-Screen Ring-Light Border (`0xFFF7ED` -> `0xFFEDD5`, 28pt)
            if controller.isFrontCamera && controller.isLightOn {
                RoundedRectangle(cornerRadius: 38, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color(hex: 0xFFF7ED), Color(hex: 0xFFEDD5)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 28
                    )
                    .shadow(color: Color(hex: 0xFFEDD5).opacity(0.85), radius: 22)
                    .allowsHitTesting(false)
                    .ignoresSafeArea()
            }

            // Active Countdown Overlay (3s / 10s)
            if controller.activeCountdown > 0 {
                Text("\(controller.activeCountdown)")
                    .font(.system(size: 96, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.55), radius: 12)
                    .transition(.scale.combined(with: .opacity))
            }

            // Controls Overlay vs Captured Preview Overlay
            if let captured = controller.capturedPreview {
                capturedReviewOverlay(captured)
            } else {
                liveStudioControlsOverlay
            }
        }
        .onAppear {
            controller.start(initialMode: allowVideo ? initialMode : .photo)
        }
        .onDisappear {
            restoreBrightnessIfNeeded()
            controller.stop()
        }
        .onChange(of: controller.isLightOn) { _, on in
            updateFrontRingLightBrightness(isFront: controller.isFrontCamera, lightOn: on)
        }
        .onChange(of: controller.isFrontCamera) { _, isFront in
            updateFrontRingLightBrightness(isFront: isFront, lightOn: controller.isLightOn)
        }
        .onChange(of: pickerItem) { _, newItem in
            guard let newItem else { return }
            Task {
                await loadFromLibraryItem(newItem)
                pickerItem = nil
            }
        }
    }

    // MARK: - Live Controls Overlay

    private func filterTint(for filter: LipslayCameraStudioController.StudioColorFilter) -> Color {
        switch filter {
        case .original: return .white
        case .warm: return Color(red: 1.0, green: 0.90, blue: 0.78)
        case .noir: return Color(white: 0.95)
        case .vivid: return Color(red: 1.0, green: 0.96, blue: 0.98)
        case .rose: return Color(red: 1.0, green: 0.84, blue: 0.88)
        }
    }

    private var liveStudioControlsOverlay: some View {
        VStack(spacing: 14) {
            // Top Studio Action Bar
            HStack(spacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 40, height: 40)
                        .background(Color.black.opacity(0.50))
                        .clipShape(Circle())
                }

                Spacer()

                // Torch (back) / Warm Ring Light (front)
                Button {
                    controller.toggleLight()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: controller.isFrontCamera
                              ? (controller.isLightOn ? "circle.dashed.inset.filled" : "circle.dashed")
                              : (controller.isLightOn ? "bolt.fill" : "bolt.slash.fill"))
                            .font(.system(size: 13, weight: .bold))
                        if controller.isFrontCamera {
                            Text("Ring")
                                .font(.system(size: 11, weight: .bold))
                        }
                    }
                    .foregroundColor(controller.isLightOn ? .black : .white)
                    .padding(.horizontal, 11)
                    .frame(height: 36)
                    .background(controller.isLightOn ? Color(hex: 0xFFEDD5) : Color.black.opacity(0.50))
                    .clipShape(Capsule())
                }

                // Countdown Timer Selector (Off / 3s / 10s)
                Button {
                    let idx = controller.countdownOptions.firstIndex(of: controller.countdownSeconds) ?? 0
                    controller.countdownSeconds = controller.countdownOptions[(idx + 1) % controller.countdownOptions.count]
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "timer")
                            .font(.system(size: 13, weight: .bold))
                        Text(controller.countdownSeconds == 0 ? "Off" : "\(controller.countdownSeconds)s")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundColor(controller.countdownSeconds > 0 ? .black : .white)
                    .padding(.horizontal, 11)
                    .frame(height: 36)
                    .background(controller.countdownSeconds > 0 ? Color(hex: 0xFDE047) : Color.black.opacity(0.50))
                    .clipShape(Capsule())
                }

                // Framing Mode (`Fit | Nat | Fill`)
                Button {
                    controller.framingMode = controller.framingMode.next()
                } label: {
                    Text(controller.framingMode.rawValue)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .background(Color.black.opacity(0.50))
                        .clipShape(Capsule())
                }

                // Beauty Glow Toggle
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        controller.beautyGlowEnabled.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 13, weight: .bold))
                        Text("Glow")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundColor(controller.beautyGlowEnabled ? .white : .white.opacity(0.9))
                    .padding(.horizontal, 11)
                    .frame(height: 36)
                    .background(controller.beautyGlowEnabled ? LipslayPalette.coral : Color.black.opacity(0.50))
                    .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)

            // Recording Duration Banner or Video Duration Selector (15s / 30s / 60s)
            if controller.mode == .video {
                if controller.isRecording {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 9, height: 9)
                        Text(String(format: "%02d:%02d / 00:%02d",
                                    Int(controller.recordingElapsed) / 60,
                                    Int(controller.recordingElapsed) % 60,
                                    controller.maxVideoDurationSeconds))
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color.red.opacity(0.75))
                    .clipShape(Capsule())
                } else {
                    HStack(spacing: 6) {
                        ForEach(controller.durationOptions, id: \.self) { sec in
                            let selected = controller.maxVideoDurationSeconds == sec
                            Button {
                                controller.maxVideoDurationSeconds = sec
                            } label: {
                                Text("\(sec)s")
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundColor(selected ? .black : .white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(selected ? Color.white : Color.black.opacity(0.45))
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }
            }

            Spacer()

            // Optical / Multi-Lens Zoom Pills (`0.5x`, `1x`, `2x`, `3x`)
            if !controller.isFrontCamera {
                HStack(spacing: 8) {
                    ForEach(controller.zoomPresets, id: \.self) { preset in
                        let isDisabledUW = (preset < 1.0 && !controller.hasUltraWideSupport)
                        let isSelected = abs(controller.displayZoom - preset) < 0.18
                        if !isDisabledUW {
                            Button {
                                controller.selectZoomPreset(preset)
                            } label: {
                                Text(preset == 0.5 ? (isSelected ? "0.5x" : ".5") : "\(Int(preset))\(isSelected ? "x" : "")")
                                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                                    .foregroundColor(isSelected ? Color(hex: 0xFDE047) : .white)
                                    .frame(width: isSelected ? 42 : 34, height: 34)
                                    .background(Color.black.opacity(isSelected ? 0.72 : 0.45))
                                    .overlay(
                                        Capsule().stroke(
                                            isSelected ? Color(hex: 0xFDE047) : Color.white.opacity(0.22),
                                            lineWidth: 1
                                        )
                                    )
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }
            }

            // Live Filter LUT Strip (Original | Warm | Noir | Vivid | Rose)
            if !controller.isRecording {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(LipslayCameraStudioController.StudioColorFilter.allCases) { f in
                            let active = controller.selectedFilter == f
                            Button {
                                controller.selectedFilter = f
                            } label: {
                                Text(f.rawValue)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(active ? .black : .white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(active ? Color(hex: 0xFDE047) : Color.black.opacity(0.45))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                }
            }

            // Photo / Video Mode Switcher
            if allowVideo && !controller.isRecording {
                HStack(spacing: 22) {
                    ForEach(LipslayCameraStudioController.Mode.allCases, id: \.rawValue) { m in
                        let active = controller.mode == m
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                controller.mode = m
                            }
                        } label: {
                            Text(m.rawValue.uppercased())
                                .font(.system(size: 12.5, weight: .heavy))
                                .kerning(1.0)
                                .foregroundColor(active ? Color(hex: 0xFDE047) : .white.opacity(0.68))
                        }
                    }
                }
            }

            // Bottom Gallery + Shutter + Flip Row
            HStack {
                PhotosPicker(
                    selection: $pickerItem,
                    matching: allowVideo ? .any(of: [.images, .videos]) : .images
                ) {
                    Image(systemName: "photo.stack.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 48, height: 48)
                        .background(Color.black.opacity(0.50))
                        .clipShape(Circle())
                }
                .disabled(controller.isRecording)
                .opacity(controller.isRecording ? 0.35 : 1)

                Spacer()

                // Shutter / Record Button
                Button {
                    controller.triggerShutter()
                } label: {
                    ZStack {
                        Circle()
                            .stroke(Color.white, lineWidth: 4)
                            .frame(width: 78, height: 78)

                        if controller.mode == .video && controller.isRecording {
                            Circle()
                                .trim(from: 0, to: min(1.0, controller.recordingElapsed / Double(controller.maxVideoDurationSeconds)))
                                .stroke(LipslayPalette.coral, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .frame(width: 78, height: 78)

                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.red)
                                .frame(width: 30, height: 30)
                        } else if controller.mode == .video {
                            Circle()
                                .fill(LipslayPalette.coral)
                                .frame(width: 62, height: 62)
                        } else {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 64, height: 64)
                        }
                    }
                }

                Spacer()

                Button {
                    controller.flipCamera()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 48, height: 48)
                        .background(Color.black.opacity(0.50))
                        .clipShape(Circle())
                }
                .disabled(controller.isRecording)
                .opacity(controller.isRecording ? 0.35 : 1)
            }
            .padding(.horizontal, 34)
            .padding(.bottom, 26)
        }
    }

    // MARK: - Captured Media Review Overlay

    private func capturedReviewOverlay(_ media: CapturedStudioMedia) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if media.kind == .photo, let uiImage = UIImage(data: media.data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if media.kind == .video, let url = media.fileURL {
                StudioLoopingVideoPreview(url: url)
                    .ignoresSafeArea()
            }

            VStack {
                HStack {
                    Button {
                        controller.retake()
                    } label: {
                        Label("Retake", systemImage: "arrow.counterclockwise")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Color.black.opacity(0.60))
                            .clipShape(Capsule())
                    }
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)

                Spacer()

                Button {
                    onCapture(media)
                    dismiss()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                        Text(media.kind == .video ? "Use Video" : "Use Photo")
                    }
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(LipslayPalette.coral)
                    .clipShape(Capsule())
                    .padding(.horizontal, 28)
                    .padding(.bottom, 30)
                }
            }
        }
    }

    // MARK: - Helpers

    private var activeScreen: UIScreen? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first)?.screen
    }

    private func updateFrontRingLightBrightness(isFront: Bool, lightOn: Bool) {
        if isFront && lightOn {
            if previousBrightness == nil {
                previousBrightness = activeScreen?.brightness
            }
            activeScreen?.brightness = 1.0
        } else {
            restoreBrightnessIfNeeded()
        }
    }

    private func restoreBrightnessIfNeeded() {
        if let prev = previousBrightness {
            activeScreen?.brightness = prev
            previousBrightness = nil
        }
    }

    private func loadFromLibraryItem(_ item: PhotosPickerItem) async {
        let isVid = item.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
        guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty else { return }
        let ext = isVid ? "mp4" : "jpg"
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lipslay_picked_\(UUID().uuidString).\(ext)")
        try? data.write(to: tempURL, options: .atomic)
        let captured = CapturedStudioMedia(
            kind: isVid ? .video : .photo,
            data: data,
            fileURL: tempURL,
            mimeType: isVid ? "video/mp4" : "image/jpeg"
        )
        controller.capturedPreview = captured
    }
}

// MARK: - Lightweight Looping Video Preview for Captured Clip

private final class LoopingPlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    var endObserver: NSObjectProtocol?

    deinit {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        playerLayer.player?.pause()
    }
}

private struct StudioLoopingVideoPreview: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> LoopingPlayerUIView {
        let view = LoopingPlayerUIView()
        view.backgroundColor = .black
        let player = AVPlayer(url: url)
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        view.endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { [weak player] _ in
            player?.seek(to: .zero)
            player?.play()
        }
        player.play()
        return view
    }

    func updateUIView(_ uiView: LoopingPlayerUIView, context: Context) {}
}
