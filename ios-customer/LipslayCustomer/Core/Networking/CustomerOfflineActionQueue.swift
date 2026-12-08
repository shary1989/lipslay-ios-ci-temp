import Foundation
import Network
import Combine

struct OfflineQueuedAction: Codable, Sendable, Identifiable {
    let id: UUID
    let method: String
    let path: String
    let bodyJson: String
    let createdAt: TimeInterval

    init(
        id: UUID = UUID(),
        method: String,
        path: String,
        bodyJson: String,
        createdAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.method = method
        self.path = path
        self.bodyJson = bodyJson
        self.createdAt = createdAt
    }
}

enum OfflineQueueError: Error {
    case invalidUrl
    case invalidResponse
    case httpStatus(Int)
}

@MainActor
final class CustomerOfflineActionQueue: ObservableObject {

    static let shared = CustomerOfflineActionQueue()

    @Published private(set) var isOnline: Bool = true
    @Published private(set) var pendingCount: Int = 0
    @Published private(set) var lastStatusNote: String? = nil

    private static let storageKey = "lipslay.customer.offline_queue.v1"
    private static let defaults = UserDefaults.standard

    private let monitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "lipslay.customer.offline.monitor")
    private var actions: [OfflineQueuedAction] = []
    private var isFlushing = false
    private var isMonitoring = false

    private init() {
        actions = Self.loadStoredActions()
        pendingCount = actions.count
    }

    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let cameBackOnline = online && !self.isOnline
                self.isOnline = online
                if online {
                    if cameBackOnline {
                        self.lastStatusNote = "Back online — retrying queued actions."
                    }
                    await self.flushPending()
                } else {
                    self.lastStatusNote = "Offline — actions are queued and sent later."
                }
            }
        }
        monitor.start(queue: monitorQueue)
    }

    func enqueue(method: String, path: String, body: [String: Any]) {
        let normalized = method.uppercased()
        guard normalized == "POST" || normalized == "DELETE" else {
            lastStatusNote = "Only POST and DELETE requests can be queued."
            return
        }
        let action = OfflineQueuedAction(
            method: normalized,
            path: path,
            bodyJson: Self.encodeBody(body)
        )
        actions.append(action)
        persist()
        pendingCount = actions.count
        lastStatusNote = "Queued for upload. \(pendingCount) action(s) waiting to retry."
        guard isOnline else { return }
        Task { await flushPending() }
    }

    func flushPending() async {
        guard isOnline, !isFlushing, !actions.isEmpty else {
            pendingCount = actions.count
            return
        }
        isFlushing = true
        defer { isFlushing = false }

        var retained: [OfflineQueuedAction] = []
        var uploaded = 0
        var failureNote: String?

        for (index, action) in actions.enumerated() {
            guard isOnline else {
                retained.append(contentsOf: actions[index...])
                break
            }
            do {
                try await send(action)
                uploaded += 1
            } catch OfflineQueueError.httpStatus(let code) where (400..<500).contains(code) && code != 401 && code != 408 && code != 429 {
                failureNote = "Dropped invalid queued action (\(code)) for \(action.path)."
            } catch {
                retained.append(action)
                failureNote = "Could not upload \(action.method) \(action.path). Will retry."
            }
        }

        actions = retained
        persist()
        pendingCount = actions.count

        if let failureNote {
            lastStatusNote = failureNote
        } else if uploaded > 0 {
            lastStatusNote = pendingCount == 0
                ? "Uploaded \(uploaded) pending action(s)."
                : "Uploaded \(uploaded) action(s); \(pendingCount) still pending."
        }
    }

    private func send(_ action: OfflineQueuedAction) async throws {
        let url = AppEnvironment.shared.api.url(action.path)
        guard !url.isFileURL else {
            throw OfflineQueueError.invalidUrl
        }

        var request = URLRequest(url: url)
        request.httpMethod = action.method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ios", forHTTPHeaderField: "X-App-Platform")
        request.setValue("customer", forHTTPHeaderField: "X-Lipslay-App")
        request.setValue(ApiClient.isAppInForeground ? "1" : "0", forHTTPHeaderField: "X-App-Foreground")
        if let token = SessionStore.shared.token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if !action.bodyJson.isEmpty, action.bodyJson != "{}" || action.method == "POST" {
            request.httpBody = action.bodyJson.data(using: .utf8)
        }

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OfflineQueueError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw OfflineQueueError.httpStatus(http.statusCode)
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(actions) else { return }
        Self.defaults.set(data, forKey: Self.storageKey)
    }

    private static func loadStoredActions() -> [OfflineQueuedAction] {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([OfflineQueuedAction].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.createdAt < $1.createdAt }
    }

    private static func encodeBody(_ body: [String: Any]) -> String {
        guard !body.isEmpty,
              JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }
}
