import SwiftUI
import AVFoundation

/// Strict allowlist parser for WhatsApp-style `web.lipslay.ae` QR payloads (`QrWebLoginParser` parity).
struct ParsedWebQrLogin: Equatable {
    let token: String
    let host: String

    static func parse(_ raw: String?) -> ParsedWebQrLogin? {
        guard let str = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty else {
            return nil
        }
        guard let comps = URLComponents(string: str) else { return nil }
        let scheme = (comps.scheme ?? "").lowercased()
        let allowedHosts: Set<String> = ["web.lipslay.ae", "lipslay.ae", "www.lipslay.ae"]
        let queryItems = comps.queryItems ?? []
        let token = queryItems.first(where: { $0.name == "t" || $0.name == "token" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard token.count >= 8 else { return nil }

        if scheme == "lipslay-web" {
            let h = queryItems.first(where: { $0.name == "h" || $0.name == "host" })?.value?.lowercased() ?? "web.lipslay.ae"
            guard allowedHosts.contains(h) else { return nil }
            return ParsedWebQrLogin(token: token, host: h)
        }
        if scheme == "https" {
            let h = (comps.host ?? "").lowercased()
            guard allowedHosts.contains(h) else { return nil }
            return ParsedWebQrLogin(token: token, host: h)
        }
        return nil
    }
}

/// Android `v1.5.17` (`LOCK-254`) Parity: WhatsApp-Style Live `web.lipslay.ae` Desktop Messenger
/// QR Scanner & 8-Character Pairing Code (`LinkedDevicesScreen.kt`).
struct LinkedDevicesView: View {
    struct LinkedDeviceItem: Identifiable {
        let id: Int
        let name: String
        let platform: String
        let lastActive: String
    }

    @ObservedObject private var session = SessionStore.shared
    private let api = AppEnvironment.shared.api

    @State private var devices: [LinkedDeviceItem] = []
    @State private var isLoading = false
    @State private var showQrScanner = false
    @State private var showPairingSheet = false
    @State private var pairingCodeInput = ""
    @State private var statusMessage: String? = nil
    @State private var errorMessage: String? = nil
    @State private var isApproving = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Hero Card
                VStack(spacing: 12) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundColor(LipslayPalette.coral)
                    Text("Use Lipslay on Desktop")
                        .font(.titleMedium)
                        .foregroundColor(LipslayPalette.ink)
                    Text("Open https://web.lipslay.ae on your computer and scan the QR code or enter the 8-character pairing code.")
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)
                        .multilineTextAlignment(.center)

                    HStack(spacing: 10) {
                        LipslayPrimaryButton(title: "Scan Web QR", icon: "qrcode.viewfinder") {
                            errorMessage = nil
                            showQrScanner = true
                        }
                        Button {
                            errorMessage = nil
                            showPairingSheet = true
                        } label: {
                            Text("8-Char Code")
                                .font(.labelLarge)
                                .foregroundColor(LipslayPalette.ink)
                                .frame(height: 50)
                                .padding(.horizontal, 14)
                                .background(LipslayPalette.surface2)
                                .overlay(
                                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                        .stroke(LipslayPalette.border, lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                if let msg = statusMessage {
                    Text(msg)
                        .font(.bodySmall.weight(.semibold))
                        .foregroundColor(LipslayPalette.emerald)
                }
                if let err = errorMessage {
                    Text(err)
                        .font(.bodySmall.weight(.semibold))
                        .foregroundColor(LipslayPalette.danger)
                }

                // Active Linked Devices
                HStack {
                    Text("Active Desktop Sessions (\(devices.count))")
                        .font(.titleSmall)
                        .foregroundColor(LipslayPalette.ink)
                    Spacer()
                    if !devices.isEmpty {
                        Button("Log Out All") {
                            Task { await revokeAll() }
                        }
                        .font(.caption.weight(.bold))
                        .foregroundColor(LipslayPalette.danger)
                    }
                }

                if isLoading {
                    ProgressView("Loading linked devices…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                } else if devices.isEmpty {
                    Text("No desktop browsers linked yet. Scan the QR code at web.lipslay.ae to connect.")
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                } else {
                    VStack(spacing: 10) {
                        ForEach(devices) { dev in
                            HStack(spacing: 12) {
                                Image(systemName: "desktopcomputer")
                                    .font(.title3)
                                    .foregroundColor(LipslayPalette.navBlue)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(dev.name)
                                        .font(.titleSmall)
                                        .foregroundColor(LipslayPalette.ink)
                                    Text("\(dev.platform) · \(dev.lastActive)")
                                        .font(.caption)
                                        .foregroundColor(LipslayPalette.mute)
                                }
                                Spacer()
                                Button {
                                    Task { await revokeSingle(dev.id) }
                                } label: {
                                    Text("Unlink")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(LipslayPalette.danger)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(LipslayPalette.danger.opacity(0.12))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(12)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle("Linked Devices (Web QR)")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadDevices()
        }
        .sheet(isPresented: $showQrScanner) {
            NavigationStack {
                WebQrCameraScannerView { rawCode in
                    showQrScanner = false
                    if let parsed = ParsedWebQrLogin.parse(rawCode) {
                        Task { await approveLinking(token: parsed.token, code: nil) }
                    } else {
                        errorMessage = "Invalid QR code. Please scan the official QR shown on web.lipslay.ae."
                    }
                }
                .navigationTitle("Scan web.lipslay.ae QR")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showQrScanner = false }
                    }
                }
            }
        }
        .sheet(isPresented: $showPairingSheet) {
            NavigationStack {
                VStack(spacing: 16) {
                    Text("Enter 8-Character Pairing Code")
                        .font(.titleMedium)
                        .foregroundColor(LipslayPalette.ink)
                    Text("Click \"Link with code\" on https://web.lipslay.ae and enter the 8-character code shown.")
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)
                        .multilineTextAlignment(.center)
                    TextField("e.g. ABCD-1234", text: $pairingCodeInput)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.title3.monospaced().bold())
                        .multilineTextAlignment(.center)
                        .padding(14)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))

                    LipslayPrimaryButton(
                        title: "Link Desktop Browser",
                        icon: "checkmark.shield.fill",
                        enabled: !isApproving && pairingCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).count >= 6,
                        busy: isApproving
                    ) {
                        let code = pairingCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                        Task { await approveLinking(token: nil, code: code) }
                    }
                    Spacer()
                }
                .padding(22)
                .background(LipslayPalette.pageBg.ignoresSafeArea())
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { showPairingSheet = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }

    @MainActor
    private func loadDevices() async {
        guard session.isLoggedIn else { return }
        isLoading = true
        defer { isLoading = false }
        guard let res = try? await api.get("/v1/web-qr/devices") else { return }
        let arr = !res.jsonArray("devices").isEmpty ? res.jsonArray("devices") : res.jsonArray("data")
        devices = arr.map { row in
            LinkedDeviceItem(
                id: row.int("id"),
                name: row.string("device_name", default: row.string("browser", default: "Lipslay Web Desktop")),
                platform: row.string("platform", default: "web.lipslay.ae"),
                lastActive: row.string("last_active_at", default: row.string("updated_at", default: "Active now"))
            )
        }
    }

    @MainActor
    private func approveLinking(token: String?, code: String?) async {
        isApproving = true
        errorMessage = nil
        statusMessage = nil
        defer { isApproving = false }

        var payload: [String: Any] = ["platform": "ios", "device_name": UIDevice.current.name]
        if let token { payload["token"] = token }
        if let code { payload["code"] = code; payload["pairing_code"] = code }

        do {
            _ = try await api.post("/v1/web-qr/approve", payload)
            showPairingSheet = false
            pairingCodeInput = ""
            statusMessage = "✅ Desktop browser linked to web.lipslay.ae!"
            await loadDevices()
        } catch {
            errorMessage = (error as? ApiError)?.message ?? "Could not link device. Please reload QR on web.lipslay.ae."
        }
    }

    @MainActor
    private func revokeSingle(_ id: Int) async {
        _ = try? await api.delete("/v1/web-qr/devices/\(id)")
        await loadDevices()
    }

    @MainActor
    private func revokeAll() async {
        _ = try? await api.delete("/v1/web-qr/devices")
        await loadDevices()
    }
}

private struct WebQrCameraScannerView: UIViewControllerRepresentable {
    let onCodeScanned: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCodeScanned: onCodeScanned) }

    func makeUIViewController(context: Context) -> UIViewController {
        let vc = UIViewController()
        vc.view.backgroundColor = .black
        let session = AVCaptureSession()
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            return vc
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(context.coordinator, queue: .main)
            output.metadataObjectTypes = [.qr]
        }
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.frame = UIScreen.main.bounds
        preview.videoGravity = .resizeAspectFill
        vc.view.layer.addSublayer(preview)
        context.coordinator.session = session
        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: UIViewController, coordinator: Coordinator) {
        coordinator.session?.stopRunning()
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let onCodeScanned: (String) -> Void
        var session: AVCaptureSession?
        private var didEmit = false

        init(onCodeScanned: @escaping (String) -> Void) {
            self.onCodeScanned = onCodeScanned
        }

        func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard !didEmit,
                  let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  let str = obj.stringValue, !str.isEmpty else { return }
            didEmit = true
            session?.stopRunning()
            onCodeScanned(str)
        }
    }
}
