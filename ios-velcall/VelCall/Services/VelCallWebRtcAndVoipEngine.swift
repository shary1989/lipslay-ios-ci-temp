import SwiftUI
import UIKit
import WebKit
import PushKit
import CallKit
import AVFoundation
import ReplayKit
import CoreImage

// MARK: - Apple PushKit VoIP Manager (Wakes Closed App Directly Into Full-Screen CallKit Lock-Screen Slider)

public final class VelCallVoipPushManager: NSObject, PKPushRegistryDelegate {
    public static let shared = VelCallVoipPushManager()

    public var onTokenUpdated: ((String) -> Void)?
    public var onIncomingVoipCall: ((String, String, Bool, Int?, Int?) -> Void)?

    private var registry: PKPushRegistry?
    private var started = false

    private override init() {
        super.init()
    }

    public func start() {
        guard !started else { return }
        started = true
        let reg = PKPushRegistry(queue: .main)
        reg.delegate = self
        reg.desiredPushTypes = [.voIP]
        self.registry = reg
    }

    public func pushRegistry(
        _ registry: PKPushRegistry,
        didUpdate pushCredentials: PKPushCredentials,
        for type: PKPushType
    ) {
        guard type == .voIP else { return }
        let hex = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        guard !hex.isEmpty else { return }
        VelCallKeychainVault.saveString(hex, forKey: "velcall.voip.token")
        onTokenUpdated?(hex)
    }

    public func pushRegistry(
        _ registry: PKPushRegistry,
        didInvalidatePushTokenFor type: PKPushType
    ) {
        guard type == .voIP else { return }
        VelCallKeychainVault.delete(forKey: "velcall.voip.token")
    }

    public func pushRegistry(
        _ registry: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType,
        completion: @escaping () -> Void
    ) {
        guard type == .voIP else {
            completion()
            return
        }
        let dict = payload.dictionaryPayload
        let dataObj = (dict["data"] as? [AnyHashable: Any]) ?? dict
        let callId = (dataObj["call_id"] as? String)
            ?? (dataObj["uuid"] as? String)
            ?? (dict["call_id"] as? String)
            ?? UUID().uuidString
        let callerName = (dataObj["caller_name"] as? String)
            ?? (dataObj["peer_name"] as? String)
            ?? (dict["caller_name"] as? String)
            ?? "Incoming VelCall"
        let callType = ((dataObj["call_type"] as? String) ?? (dict["call_type"] as? String) ?? "").lowercased()
        let isVideo = (dataObj["is_video"] as? Bool)
            ?? (dataObj["video"] as? Bool)
            ?? (callType == "video")
        let callerId = (dataObj["caller_id"] as? Int) ?? Int("\(dataObj["caller_id"] ?? "")")
        let convId = (dataObj["conversation_id"] as? Int) ?? Int("\(dataObj["conversation_id"] ?? "")")

        // Mandatory iOS PushKit rule: report to CallKit synchronously before invoking completion()
        VelCallCallKitManager.shared.reportIncomingCall(
            callId: callId,
            callerName: callerName,
            isVideo: isVideo
        )
        onIncomingVoipCall?(callId, callerName, isVideo, callerId, convId)
        completion()
    }
}

// MARK: - Weak Script Message Proxy (Eliminates WKUserContentController Retain Cycles)

private final class WeakRtcScriptHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(_ delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - Real Hardware-Accelerated WebRTC 1:1 & Multi-Peer Group Mesh Controller + ReplayKit Screen Share

private final class ScreenCaptureFrameState: @unchecked Sendable {
    var lastFrameTime: TimeInterval = 0
    let ciContext = CIContext(options: [.useSoftwareRenderer: false])
}

@MainActor
public final class VelCallWebRtcController: NSObject, ObservableObject {
    @Published public var connectionState: String = "connecting"
    @Published public var hasRemoteVideo: Bool = false
    @Published public var isScreenSharingActive: Bool = false
    @Published public var remoteParticipantIds: [Int] = []

    public var onRemoteHangup: (() -> Void)?
    public var onGroupParticipantsUpdated: (([VCGroupCallParticipant]) -> Void)?

    fileprivate weak var webView: WKWebView?
    fileprivate var pendingInitJS: String?
    private var pollTask: Task<Void, Never>?
    private var flushTask: Task<Void, Never>?
    private var queuedGroupSignals: [[String: Any]] = []
    private var activeCallId: String = ""
    private var activeRoomCode: String = ""
    private var signalSince: Int = 0
    private var groupSeq: Int = 0
    private let screenFrameState = ScreenCaptureFrameState()
    private var ended = false

    public override init() {
        super.init()
    }

    public func start1to1(callId: String, isCaller: Bool, isVideo: Bool, protectIpRelayOnly: Bool = false) {
        guard !callId.isEmpty else { return }
        ended = false
        activeCallId = callId
        signalSince = 0
        Task { @MainActor [weak self] in
            guard let self, !self.ended else { return }
            let iceJSON = await VelCallAPI.shared.fetchRtcIceServersJSON()
            let escapedCallId = Self.jsEscape(callId)
            let relayLit = protectIpRelayOnly ? "true" : "false"
            let js = "window.velcallStart1to1('\(escapedCallId)', \(isCaller ? "true" : "false"), \(isVideo ? "true" : "false"), \(iceJSON), \(relayLit));"
            self.evalOrQueue(js)
            self.start1to1PollingLoop(callId: callId)
        }
    }

    public func startGroupMesh(roomCode: String, myUserId: Int, isVideo: Bool, protectIpRelayOnly: Bool = false) {
        guard !roomCode.isEmpty else { return }
        ended = false
        activeRoomCode = roomCode
        groupSeq = 0
        Task { @MainActor [weak self] in
            guard let self, !self.ended else { return }
            let joinRes = await VelCallAPI.shared.joinGroupCallRtc(roomCode: roomCode, userId: myUserId, video: isVideo)
            var iceJSON = await VelCallAPI.shared.fetchRtcIceServersJSON()
            if let servers = joinRes?["ice_servers"],
               let d = try? JSONSerialization.data(withJSONObject: servers),
               let s = String(data: d, encoding: .utf8) {
                iceJSON = s
            }
            if let seq = joinRes?["latest_seq"] as? Int, seq > self.groupSeq {
                self.groupSeq = seq
            }
            let relayLit = protectIpRelayOnly ? "true" : "false"
            let initJS = "window.velcallInitGroup(\(myUserId), \(isVideo ? "true" : "false"), \(iceJSON), \(relayLit));"
            self.evalOrQueue(initJS)
            if let parts = joinRes?["participants"] as? [[String: Any]] {
                self.applyGroupParticipants(parts, myUserId: myUserId)
            }
            self.startGroupPollingAndFlushing(roomCode: roomCode, myUserId: myUserId)
        }
    }

    private func start1to1PollingLoop(callId: String) {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            var firstTick = true
            while !Task.isCancelled {
                let waitNs: UInt64 = firstTick ? 80_000_000 : 420_000_000
                firstTick = false
                try? await Task.sleep(nanoseconds: waitNs)
                guard let self, !self.ended, !Task.isCancelled else { break }
                guard let res = await VelCallAPI.shared.pollCallSignals(callId: callId, since: self.signalSince) else {
                    continue
                }
                let status = ((res["status"] as? String)
                    ?? (res["call_status"] as? String)
                    ?? ((res["call"] as? [String: Any])?["status"] as? String)
                    ?? "").lowercased()
                if ["ended", "declined", "rejected", "cancelled", "completed", "missed"].contains(status) {
                    self.onRemoteHangup?()
                    break
                }
                if let signals = res["signals"] as? [[String: Any]] {
                    for sig in signals {
                        let type = (sig["type"] as? String) ?? ""
                        if ["bye", "hangup", "end", "ended", "declined"].contains(type) {
                            self.onRemoteHangup?()
                            return
                        }
                        if let d = try? JSONSerialization.data(withJSONObject: sig),
                           let s = String(data: d, encoding: .utf8) {
                            self.evalJS("window.velcallApplySignal && window.velcallApplySignal(\(s));")
                        }
                    }
                }
                if let nextSeq = res["seq"] as? Int {
                    self.signalSince = max(self.signalSince, nextSeq)
                }
            }
        }
    }

    private func startGroupPollingAndFlushing(roomCode: String, myUserId: Int) {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 750_000_000)
                guard let self, !self.ended, !Task.isCancelled else { break }
                guard let res = await VelCallAPI.shared.pollGroupCallRtc(roomCode: roomCode, sinceSeq: self.groupSeq) else {
                    continue
                }
                if let parts = res["participants"] as? [[String: Any]] {
                    self.applyGroupParticipants(parts, myUserId: myUserId)
                }
                if let signals = res["signals"] as? [[String: Any]] {
                    for sig in signals {
                        let seqVal = (sig["id"] as? Int) ?? (sig["seq"] as? Int) ?? 0
                        if seqVal > self.groupSeq { self.groupSeq = seqVal }
                        if let d = try? JSONSerialization.data(withJSONObject: sig),
                           let s = String(data: d, encoding: .utf8) {
                            self.evalJS("window.velcallApplyGroupSignal && window.velcallApplyGroupSignal(\(s));")
                        }
                    }
                }
                if let latest = res["latest_seq"] as? Int, latest > self.groupSeq {
                    self.groupSeq = latest
                }
            }
        }

        flushTask?.cancel()
        flushTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, !self.ended, !Task.isCancelled else { break }
                guard !self.queuedGroupSignals.isEmpty else { continue }
                let batch = self.queuedGroupSignals
                self.queuedGroupSignals.removeAll()
                await VelCallAPI.shared.postGroupCallSignals(roomCode: roomCode, signals: batch)
            }
        }
    }

    private func applyGroupParticipants(_ raw: [[String: Any]], myUserId: Int) {
        var parsed: [VCGroupCallParticipant] = []
        var peerIds: [Int] = []
        for item in raw {
            let uid = (item["user_id"] as? Int) ?? Int("\(item["user_id"] ?? "0")") ?? 0
            guard uid > 0 else { continue }
            let name = (item["name"] as? String) ?? "Member \(uid)"
            let muted = (item["audio_muted"] as? Bool) ?? false
            let videoOn = (item["video_enabled"] as? Bool) ?? true
            let sharing = (item["screen_sharing"] as? Bool) ?? false
            parsed.append(VCGroupCallParticipant(
                id: uid,
                name: name,
                isMuted: muted,
                isVideoOn: videoOn,
                isSpeaking: !muted,
                isScreenSharing: sharing
            ))
            if uid != myUserId { peerIds.append(uid) }
        }
        remoteParticipantIds = peerIds
        if !parsed.isEmpty {
            onGroupParticipantsUpdated?(parsed)
        }
        if let d = try? JSONSerialization.data(withJSONObject: peerIds),
           let s = String(data: d, encoding: .utf8) {
            evalJS("window.velcallSyncGroupPeers && window.velcallSyncGroupPeers(\(s));")
        }
    }

    public func setMuted(_ muted: Bool) {
        evalJS("window.velcallSetMuted && window.velcallSetMuted(\(muted ? "true" : "false"));")
    }

    public func setVideoEnabled(_ enabled: Bool) {
        evalJS("window.velcallSetVideo && window.velcallSetVideo(\(enabled ? "true" : "false"));")
    }

    public func flipCamera() {
        evalJS("window.velcallFlipCamera && window.velcallFlipCamera();")
    }

    public func setScreenSharing(_ enabled: Bool) {
        let recorder = RPScreenRecorder.shared()
        if enabled {
            guard recorder.isAvailable, !recorder.isRecording else {
                isScreenSharingActive = false
                return
            }
            isScreenSharingActive = true
            let frameState = self.screenFrameState
            recorder.startCapture(handler: { [weak self] sampleBuffer, sampleType, _ in
                guard sampleType == .video else { return }
                let now = CACurrentMediaTime()
                guard now - frameState.lastFrameTime >= 0.12 else { return }
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
                let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
                let extent = ciImage.extent
                guard extent.width > 0, extent.height > 0 else { return }
                let scale = min(1.0, 480.0 / max(extent.width, extent.height))
                let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                guard let cgImg = frameState.ciContext.createCGImage(scaled, from: scaled.extent) else { return }
                guard let jpeg = UIImage(cgImage: cgImg).jpegData(compressionQuality: 0.55) else { return }
                frameState.lastFrameTime = now
                let b64 = jpeg.base64EncodedString()
                Task { @MainActor [weak self] in
                    guard let self, self.isScreenSharingActive else { return }
                    self.evalJS("window.velcallPushScreenFrame && window.velcallPushScreenFrame('\(b64)');")
                }
            }, completionHandler: { [weak self] error in
                if error != nil {
                    Task { @MainActor in
                        self?.isScreenSharingActive = false
                    }
                }
            })
        } else {
            if recorder.isRecording {
                recorder.stopCapture { _ in }
            }
            isScreenSharingActive = false
            evalJS("window.velcallStopScreenShare && window.velcallStopScreenShare();")
        }
    }

    public func teardown() {
        guard !ended else { return }
        ended = true
        pollTask?.cancel()
        pollTask = nil
        flushTask?.cancel()
        flushTask = nil
        if RPScreenRecorder.shared().isRecording {
            RPScreenRecorder.shared().stopCapture { _ in }
        }
        isScreenSharingActive = false
        hasRemoteVideo = false
        let cid = activeCallId
        if !cid.isEmpty {
            Task { await VelCallAPI.shared.postCallSignal(callId: cid, payload: ["type": "bye"]) }
        }
        evalJS("window.velcallCloseRtc && window.velcallCloseRtc();")
    }

    fileprivate func handleBridgeEvent(_ dict: [String: Any]) {
        let ev = (dict["event"] as? String) ?? ""
        switch ev {
        case "ready":
            if let pending = pendingInitJS {
                pendingInitJS = nil
                evalJS(pending)
            }
        case "signal":
            if let payload = dict["payload"] as? [String: Any], !activeCallId.isEmpty {
                let cid = activeCallId
                Task { await VelCallAPI.shared.postCallSignal(callId: cid, payload: payload) }
            }
        case "group_signal":
            if let payload = dict["payload"] as? [String: Any] {
                queuedGroupSignals.append(payload)
            }
        case "state":
            if let st = dict["value"] as? String {
                connectionState = st
            }
        case "remote_video":
            hasRemoteVideo = (dict["active"] as? Bool) ?? false
        default:
            break
        }
    }

    private func evalOrQueue(_ js: String) {
        if let wv = webView, !wv.isLoading {
            wv.evaluateJavaScript(js, completionHandler: nil)
        } else {
            pendingInitJS = js
        }
    }

    private func evalJS(_ js: String) {
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    private static func jsEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
         .replacingOccurrences(of: "'", with: "\\'")
    }
}

// MARK: - SwiftUI WebKit Hardware WebRTC Video Stage (1:1 & Multi-Peer Mesh)

public struct VelCallWebRtcStageView: UIViewRepresentable {
    @ObservedObject public var controller: VelCallWebRtcController
    public let isGroup: Bool

    public init(controller: VelCallWebRtcController, isGroup: Bool = false) {
        self.controller = controller
        self.isGroup = isGroup
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    public func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let contentController = WKUserContentController()
        contentController.add(WeakRtcScriptHandler(context.coordinator), name: "velcallRtc")
        config.userContentController = contentController

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        wv.scrollView.isScrollEnabled = false
        wv.uiDelegate = context.coordinator
        wv.navigationDelegate = context.coordinator
        controller.webView = wv
        wv.loadHTMLString(Self.rtcHTMLTemplate, baseURL: URL(string: "https://velcall.com"))
        return wv
    }

    public func updateUIView(_ uiView: WKWebView, context: Context) {
        controller.webView = uiView
    }

    public static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "velcallRtc")
        uiView.evaluateJavaScript("window.velcallCloseRtc && window.velcallCloseRtc();", completionHandler: nil)
    }

    public final class Coordinator: NSObject, WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandler {
        weak var controller: VelCallWebRtcController?

        init(controller: VelCallWebRtcController) {
            self.controller = controller
        }

        public func webView(
            _ webView: WKWebView,
            requestMediaCapturePermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo,
            type: WKMediaCaptureType,
            decisionHandler: @escaping (WKPermissionDecision) -> Void
        ) {
            decisionHandler(.grant)
        }

        public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                controller?.handleBridgeEvent(["event": "ready"])
            }
        }

        public func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard message.name == "velcallRtc", let dict = message.body as? [String: Any] else { return }
            Task { @MainActor in
                controller?.handleBridgeEvent(dict)
            }
        }
    }

    private static let rtcHTMLTemplate: String = """
    <!DOCTYPE html>
    <html>
    <head>
    <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
    <style>
      html,body{margin:0;padding:0;width:100%;height:100%;background:transparent;overflow:hidden;}
      #remoteVideo{width:100%;height:100%;object-fit:cover;display:none;}
      #localVideo{position:fixed;right:16px;bottom:130px;width:104px;height:148px;object-fit:cover;border-radius:16px;border:1px solid rgba(212,175,106,0.45);box-shadow:0 6px 16px rgba(0,0,0,0.45);background:#11131A;display:none;z-index:20;transform:scaleX(-1);}
      #grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:8px;width:100%;height:100%;padding:8px;box-sizing:border-box;display:none;}
      .tile{width:100%;height:100%;object-fit:cover;border-radius:16px;background:#11131A;}
    </style>
    </head>
    <body>
    <video id="remoteVideo" autoplay playsinline></video>
    <video id="localVideo" autoplay muted playsinline></video>
    <div id="grid"></div>
    <canvas id="screenCanvas" width="360" height="640" style="display:none;"></canvas>
    <script>
    (function(){
      function post(msg){try{window.webkit.messageHandlers.velcallRtc.postMessage(msg);}catch(e){}}
      let pc=null, localStream=null, facing='user', wantVideo=false, remoteSet=false, pendingIce=[], lastOffer='';
      let myUid=0, iceCfg=[{urls:['stun:stun.l.google.com:19302']}], protectRelay=false, groupPcs={}, groupRemoteSet={}, groupPending={};
      let screenTrack=null, cameraTrack=null;

      function hasTurnServer(servers){
        return (servers||[]).some(s => {
          const u = Array.isArray(s.urls) ? s.urls : [s.urls||''];
          return u.some(x => String(x).toLowerCase().startsWith('turn:') || String(x).toLowerCase().startsWith('turns:'));
        });
      }

      function buildRtcConfig(){
        const cfg = {iceServers: iceCfg};
        if(protectRelay && hasTurnServer(iceCfg)) cfg.iceTransportPolicy = 'relay';
        return cfg;
      }

      function syncLocalVideoPreview(){
        const lv = document.getElementById('localVideo');
        if(!lv) return;
        if(localStream && wantVideo){
          lv.srcObject = localStream;
          lv.style.transform = (facing === 'user') ? 'scaleX(-1)' : 'none';
          lv.style.display = 'block';
          lv.play().catch(()=>{});
        } else {
          lv.style.display = 'none';
        }
      }

      async function ensureLocal(video){
        wantVideo=!!video;
        if(localStream){ syncLocalVideoPreview(); return localStream; }
        try{
          localStream = await navigator.mediaDevices.getUserMedia({
            audio: true,
            video: video ? {facingMode: facing, width:{ideal:1280}, height:{ideal:720}} : false
          });
          cameraTrack = localStream.getVideoTracks()[0] || null;
        }catch(err){
          try{ localStream = await navigator.mediaDevices.getUserMedia({audio:true, video:false}); }catch(_){}
        }
        syncLocalVideoPreview();
        return localStream;
      }

      window.velcallStart1to1 = async function(callId, isCaller, isVideo, servers, relayOnly){
        iceCfg = (servers && servers.length) ? servers : iceCfg;
        protectRelay = !!relayOnly;
        await ensureLocal(isVideo);
        pc = new RTCPeerConnection(buildRtcConfig());
        if(localStream){ localStream.getTracks().forEach(t => pc.addTrack(t, localStream)); }
        pc.onicecandidate = e => {
          if(e.candidate){
            post({event:'signal', payload:{type:'ice', candidate:{
              sdpMid: e.candidate.sdpMid || '0',
              sdpMLineIndex: e.candidate.sdpMLineIndex || 0,
              candidate: e.candidate.candidate
            }}});
          }
        };
        pc.oniceconnectionstatechange = () => { post({event:'state', value: pc.iceConnectionState}); };
        pc.ontrack = e => {
          const rv = document.getElementById('remoteVideo');
          if(e.streams && e.streams[0]){ rv.srcObject = e.streams[0]; }
          else { let ms = rv.srcObject || new MediaStream(); ms.addTrack(e.track); rv.srcObject = ms; }
          if(e.track.kind === 'video'){
            rv.style.display = 'block';
            post({event:'remote_video', active:true});
          }
          rv.play().catch(()=>{});
        };
        if(isCaller){
          const offer = await pc.createOffer({offerToReceiveAudio:true, offerToReceiveVideo:!!isVideo});
          await pc.setLocalDescription(offer);
          post({event:'signal', payload:{type:'offer', sdp: offer.sdp}});
        }
      };

      window.velcallApplySignal = async function(sig){
        if(!pc || !sig) return;
        if(sig.type === 'offer' && sig.sdp && sig.sdp !== lastOffer){
          lastOffer = sig.sdp;
          await pc.setRemoteDescription({type:'offer', sdp:sig.sdp});
          remoteSet = true;
          while(pendingIce.length){ try{ await pc.addIceCandidate(pendingIce.shift()); }catch(_){} }
          const ans = await pc.createAnswer();
          await pc.setLocalDescription(ans);
          post({event:'signal', payload:{type:'answer', sdp:ans.sdp}});
        } else if(sig.type === 'answer' && sig.sdp){
          if(pc.signalingState === 'have-local-offer'){
            await pc.setRemoteDescription({type:'answer', sdp:sig.sdp});
            remoteSet = true;
            while(pendingIce.length){ try{ await pc.addIceCandidate(pendingIce.shift()); }catch(_){} }
          }
        } else if(sig.type === 'ice' && sig.candidate){
          if(remoteSet){ try{ await pc.addIceCandidate(sig.candidate); }catch(_){} }
          else { pendingIce.push(sig.candidate); }
        }
      };

      window.velcallInitGroup = async function(uid, isVideo, servers, relayOnly){
        myUid = uid;
        iceCfg = (servers && servers.length) ? servers : iceCfg;
        protectRelay = !!relayOnly;
        document.getElementById('grid').style.display = 'grid';
        await ensureLocal(isVideo);
      };

      function ensureGroupPeer(peerId){
        if(groupPcs[peerId]) return groupPcs[peerId];
        const gpc = new RTCPeerConnection(buildRtcConfig());
        groupPcs[peerId] = gpc;
        if(localStream){ localStream.getTracks().forEach(t => gpc.addTrack(t, localStream)); }
        gpc.onicecandidate = e => {
          if(e.candidate){
            post({event:'group_signal', payload:{
              to_user_id: peerId, to: peerId, from: myUid, type:'ice',
              payload:{sdpMid:e.candidate.sdpMid||'0', sdpMLineIndex:e.candidate.sdpMLineIndex||0, candidate:e.candidate.candidate}
            }});
          }
        };
        gpc.ontrack = e => {
          let el = document.getElementById('peer_'+peerId);
          if(!el){
            el = document.createElement('video');
            el.id = 'peer_'+peerId;
            el.className = 'tile';
            el.autoplay = true;
            el.playsInline = true;
            document.getElementById('grid').appendChild(el);
          }
          if(e.streams && e.streams[0]) el.srcObject = e.streams[0];
          el.play().catch(()=>{});
          post({event:'remote_video', active:true});
        };
        if(myUid < peerId){
          gpc.createOffer().then(o => gpc.setLocalDescription(o).then(() => {
            post({event:'group_signal', payload:{to_user_id:peerId, to:peerId, from:myUid, type:'offer', payload:{sdp:o.sdp}}});
          })).catch(()=>{});
        }
        return gpc;
      }

      window.velcallSyncGroupPeers = function(ids){
        (ids||[]).forEach(id => ensureGroupPeer(id));
      };

      window.velcallApplyGroupSignal = async function(s){
        const from = s.from_user_id || s.from;
        if(!from || from === myUid) return;
        const t = s.type || s.signal_type;
        const p = s.payload || {};
        const gpc = ensureGroupPeer(from);
        if(t === 'offer' && p.sdp){
          await gpc.setRemoteDescription({type:'offer', sdp:p.sdp});
          groupRemoteSet[from] = true;
          (groupPending[from]||[]).forEach(c => gpc.addIceCandidate(c).catch(()=>{}));
          groupPending[from] = [];
          const ans = await gpc.createAnswer();
          await gpc.setLocalDescription(ans);
          post({event:'group_signal', payload:{to_user_id:from, to:from, from:myUid, type:'answer', payload:{sdp:ans.sdp}}});
        } else if(t === 'answer' && p.sdp){
          await gpc.setRemoteDescription({type:'answer', sdp:p.sdp});
          groupRemoteSet[from] = true;
          (groupPending[from]||[]).forEach(c => gpc.addIceCandidate(c).catch(()=>{}));
          groupPending[from] = [];
        } else if((t === 'ice' || t === 'candidate') && p.candidate){
          if(groupRemoteSet[from]) gpc.addIceCandidate(p).catch(()=>{});
          else { groupPending[from] = groupPending[from] || []; groupPending[from].push(p); }
        }
      };

      window.velcallSetMuted = function(m){
        if(localStream) localStream.getAudioTracks().forEach(t => t.enabled = !m);
      };
      window.velcallSetVideo = function(on){
        wantVideo = !!on;
        if(localStream) localStream.getVideoTracks().forEach(t => t.enabled = !!on);
        syncLocalVideoPreview();
      };
      window.velcallFlipCamera = async function(){
        facing = (facing === 'user') ? 'environment' : 'user';
        if(!wantVideo) return;
        try{
          const ns = await navigator.mediaDevices.getUserMedia({video:{facingMode:facing}});
          const nt = ns.getVideoTracks()[0];
          if(nt){
            if(cameraTrack){ try{ cameraTrack.stop(); }catch(_){} if(localStream) localStream.removeTrack(cameraTrack); }
            cameraTrack = nt;
            if(localStream) localStream.addTrack(nt);
            const replace = c => { const s = c.getSenders().find(x => x.track && x.track.kind==='video'); if(s) s.replaceTrack(nt); };
            if(pc) replace(pc);
            Object.values(groupPcs).forEach(replace);
            syncLocalVideoPreview();
          }
        }catch(_){}
      };
      window.velcallPushScreenFrame = function(b64){
        const cv = document.getElementById('screenCanvas');
        const ctx = cv.getContext('2d');
        const img = new Image();
        img.onload = () => {
          cv.width = img.width; cv.height = img.height;
          ctx.drawImage(img, 0, 0);
          if(!screenTrack && cv.captureStream){
            screenTrack = cv.captureStream(10).getVideoTracks()[0];
            const replace = c => { const s = c.getSenders().find(x => x.track && x.track.kind==='video'); if(s && screenTrack) s.replaceTrack(screenTrack); };
            if(pc) replace(pc);
            Object.values(groupPcs).forEach(replace);
          }
        };
        img.src = 'data:image/jpeg;base64,' + b64;
      };
      window.velcallStopScreenShare = function(){
        if(screenTrack){ screenTrack.stop(); screenTrack = null; }
        if(cameraTrack){
          const replace = c => { const s = c.getSenders().find(x => x.track && x.track.kind==='video'); if(s) s.replaceTrack(cameraTrack); };
          if(pc) replace(pc);
          Object.values(groupPcs).forEach(replace);
        }
      };
      window.velcallCloseRtc = function(){
        if(pc){ try{pc.close();}catch(_){} pc=null; }
        Object.values(groupPcs).forEach(c => { try{c.close();}catch(_){} });
        groupPcs = {};
        if(localStream){ localStream.getTracks().forEach(t => t.stop()); localStream=null; }
      };
      post({event:'ready'});
    })();
    </script>
    </body>
    </html>
    """
}
