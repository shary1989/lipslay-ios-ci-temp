import Foundation
import SwiftUI
import UIKit
import AVFoundation
import ImageIO

// MARK: - VelCallLocalCache

public actor VelCallLocalCache {
    public static let shared = VelCallLocalCache()

    private let directoryURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        self.directoryURL = caches.appendingPathComponent("VelCallSWR", isDirectory: true)
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
        try? FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )
    }

    private static func stableHash(_ string: String) -> String {
        var h1: UInt64 = 0xcbf29ce484222325
        var h2: UInt64 = 0x84222325cbf29ce4
        let bytes = Array(string.utf8)
        for byte in bytes {
            h1 ^= UInt64(byte)
            h1 &*= 0x100000001b3
        }
        for byte in bytes.reversed() {
            h2 ^= UInt64(byte)
            h2 &*= 0x100000001b3
        }
        return String(format: "%016llx%016llx", h1, h2)
    }

    private func snapshotURL(for key: String) -> URL {
        directoryURL
            .appendingPathComponent(Self.stableHash(key))
            .appendingPathExtension("json")
    }

    public func save<T: Encodable>(_ value: T, key: String) {
        do {
            let data = try encoder.encode(value)
            try data.write(to: snapshotURL(for: key), options: [.atomic])
        } catch {
            return
        }
    }

    public func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = try? Data(contentsOf: snapshotURL(for: key)) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    public func remove(key: String) {
        try? FileManager.default.removeItem(at: snapshotURL(for: key))
    }

    public func clearAll() {
        VelCallSQLiteDatabase.shared.wipeAll()
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil
        ) else { return }
        for url in items {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public func totalBytes() -> Int {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total = 0
        for url in items {
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                total += size
            }
        }
        return total
    }

    // MARK: - Typed Convenience Helpers (SQLite WAL Primary + Legacy JSON Migration)
    public func loadConversations() -> [VCConversation] {
        let sqliteRows = VelCallSQLiteDatabase.shared.loadConversations()
        if !sqliteRows.isEmpty { return sqliteRows }
        let legacy = load([VCConversation].self, key: "inbox_conversations") ?? []
        if !legacy.isEmpty {
            VelCallSQLiteDatabase.shared.saveConversations(legacy)
        }
        return legacy
    }
    public func saveConversations(_ list: [VCConversation]) {
        VelCallSQLiteDatabase.shared.saveConversations(list)
    }
    public func loadMessages(for conversationId: Int) -> [VCMessage] {
        let sqliteRows = VelCallSQLiteDatabase.shared.loadMessages(conversationId: conversationId)
        if !sqliteRows.isEmpty { return sqliteRows }
        let legacy = load([VCMessage].self, key: "messages_\(conversationId)") ?? []
        if !legacy.isEmpty {
            VelCallSQLiteDatabase.shared.saveMessages(conversationId: conversationId, messages: legacy)
        }
        return legacy
    }
    public func saveMessages(_ list: [VCMessage], for conversationId: Int) {
        VelCallSQLiteDatabase.shared.saveMessages(conversationId: conversationId, messages: list)
    }
    public func searchMessagesIndexed(query: String, limit: Int = 50) -> [VCMessage] {
        VelCallSQLiteDatabase.shared.searchMessagesFTS(query: query, limit: limit)
    }
    public func clearMessages(for conversationId: Int) {
        remove(key: "messages_\(conversationId)")
    }
    public func loadStatusRings() -> [VCStatusRing] {
        load([VCStatusRing].self, key: "status_rings") ?? []
    }
    public func saveStatusRings(_ list: [VCStatusRing]) {
        save(list, key: "status_rings")
    }
    public func loadCallLogs() -> [VCCallLogItem] {
        load([VCCallLogItem].self, key: "call_logs") ?? []
    }
    public func saveCallLogs(_ list: [VCCallLogItem]) {
        save(list, key: "call_logs")
    }
    public func loadChannels() -> [VCChannel] {
        load([VCChannel].self, key: "channels") ?? []
    }
    public func saveChannels(_ list: [VCChannel]) {
        save(list, key: "channels")
    }
    public func loadStarredMessages() -> [VCMessage] {
        load([VCMessage].self, key: "starred_messages") ?? []
    }
    public func saveStarredMessages(_ list: [VCMessage]) {
        save(list, key: "starred_messages")
    }
    public func loadPendingOutbox() -> [VCPendingOutboxItem] {
        load([VCPendingOutboxItem].self, key: "pending_outbox_v1") ?? []
    }
    public func savePendingOutbox(_ list: [VCPendingOutboxItem]) {
        save(list, key: "pending_outbox_v1")
    }
    public func loadScheduledCalls() -> [VCScheduledCallItem] {
        load([VCScheduledCallItem].self, key: "scheduled_calls_v1") ?? []
    }
    public func saveScheduledCalls(_ list: [VCScheduledCallItem]) {
        save(list, key: "scheduled_calls_v1")
    }
    public func loadBroadcastLists() -> [VCBroadcastList] {
        load([VCBroadcastList].self, key: "broadcast_lists_v1") ?? []
    }
    public func saveBroadcastLists(_ list: [VCBroadcastList]) {
        save(list, key: "broadcast_lists_v1")
    }
    public func loadDrafts() -> [Int: String] {
        load([Int: String].self, key: "chat_drafts_v1") ?? [:]
    }
    public func saveDrafts(_ map: [Int: String]) {
        save(map, key: "chat_drafts_v1")
    }
}

// MARK: - VelCallMediaCache

public final class VelCallMediaCache: @unchecked Sendable {
    public static let shared = VelCallMediaCache()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let diskDirectory: URL
    private let fileManager: FileManager
    private let maxDiskBytes: Int = 128 * 1024 * 1024

    private init() {
        self.fileManager = FileManager.default
        self.memoryCache.countLimit = 180
        self.memoryCache.totalCostLimit = 48 * 1024 * 1024

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        self.diskDirectory = caches.appendingPathComponent("VelCallMedia", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: diskDirectory,
            withIntermediateDirectories: true
        )
    }

    private static func stableHash(_ string: String) -> String {
        var h1: UInt64 = 0xcbf29ce484222325
        var h2: UInt64 = 0x84222325cbf29ce4
        let bytes = Array(string.utf8)
        for byte in bytes {
            h1 ^= UInt64(byte)
            h1 &*= 0x100000001b3
        }
        for byte in bytes.reversed() {
            h2 ^= UInt64(byte)
            h2 &*= 0x100000001b3
        }
        return String(format: "%016llx%016llx", h1, h2)
    }

    private func diskURL(for urlString: String, extension ext: String?) -> URL {
        let base = Self.stableHash(urlString)
        if let ext = ext?.lowercased(), !ext.isEmpty {
            return diskDirectory.appendingPathComponent(base).appendingPathExtension(ext)
        }
        return diskDirectory.appendingPathComponent(base)
    }

    private static func memoryCost(for image: UIImage) -> Int {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        return Int(pixelWidth * pixelHeight) * 4
    }

    // MARK: - Sync Memory Hit

    public func cachedImage(for urlString: String) -> UIImage? {
        memoryCache.object(forKey: urlString as NSString)
    }

    private static func decodeDownsampledImage(from data: Data, maxPixelSize: CGFloat = 1080) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return UIImage(data: data)
        }
        let downsampleOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, downsampleOptions as CFDictionary) {
            return UIImage(cgImage: cgImage)
        }
        return UIImage(data: data)
    }

    // MARK: - Fetch Image

    public func fetchImage(urlString: String) async -> UIImage? {
        if let memory = memoryCache.object(forKey: urlString as NSString) {
            return memory
        }

        let ext = URL(string: urlString)?.pathExtension
        let localURL = diskURL(for: urlString, extension: ext)

        if fileManager.fileExists(atPath: localURL.path),
           let data = try? Data(contentsOf: localURL),
           let image = Self.decodeDownsampledImage(from: data) {
            memoryCache.setObject(
                image,
                forKey: urlString as NSString,
                cost: Self.memoryCost(for: image)
            )
            return image
        }

        guard let url = URL(string: urlString) else { return nil }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let image = Self.decodeDownsampledImage(from: data) else {
                return nil
            }
            try? data.write(to: localURL, options: [.atomic])
            memoryCache.setObject(
                image,
                forKey: urlString as NSString,
                cost: Self.memoryCost(for: image)
            )
            trimIfNeeded()
            return image
        } catch {
            return nil
        }
    }

    // MARK: - Cached Media File URL

    public func cachedFileURL(for remoteURLString: String) -> URL? {
        if let url = URL(string: remoteURLString), url.isFileURL { return url }
        let ext = URL(string: remoteURLString)?.pathExtension
        let localURL = diskURL(for: remoteURLString, extension: ext)
        return fileManager.fileExists(atPath: localURL.path) ? localURL : nil
    }

    public func cachedMediaFileURL(for remoteURLString: String) async -> URL? {
        let ext = URL(string: remoteURLString)?.pathExtension
        let localURL = diskURL(for: remoteURLString, extension: ext)

        if fileManager.fileExists(atPath: localURL.path) {
            try? fileManager.setAttributes(
                [.modificationDate: Date()],
                ofItemAtPath: localURL.path
            )
            return localURL
        }

        guard let url = URL(string: remoteURLString) else { return nil }
        return await downloadMediaFile(from: url, destination: localURL)
    }

    private func downloadMediaFile(from url: URL, destination: URL) async -> URL? {
        await withCheckedContinuation { continuation in
            let task = URLSession.shared.downloadTask(with: url) { tempURL, response, error in
                guard error == nil,
                      let tempURL = tempURL,
                      let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode) else {
                    continuation.resume(returning: nil)
                    return
                }
                do {
                    if self.fileManager.fileExists(atPath: destination.path) {
                        try self.fileManager.removeItem(at: destination)
                    }
                    try self.fileManager.moveItem(at: tempURL, to: destination)
                    self.trimIfNeeded()
                    continuation.resume(returning: destination)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
            task.resume()
        }
    }

    // MARK: - Prefetch

    public func prefetchMedia(urls: [String]) {
        guard !urls.isEmpty else { return }
        let mediaExtensions: Set<String> = ["mp4", "mov", "m4v", "webm", "m4a", "mp3", "aac", "opus"]
        _ = Task.detached(priority: .utility) {
            for urlString in urls {
                let ext = URL(string: urlString)?.pathExtension.lowercased() ?? ""
                if mediaExtensions.contains(ext) {
                    _ = await self.cachedMediaFileURL(for: urlString)
                } else {
                    _ = await self.fetchImage(urlString: urlString)
                }
            }
        }
    }

    // MARK: - Compression

    public static func compressImageForUpload(
        _ image: UIImage,
        maxDimension: CGFloat = 1440,
        quality: CGFloat = 0.82
    ) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let sourcePixels = CGSize(
                    width: image.size.width * image.scale,
                    height: image.size.height * image.scale
                )
                let maxSource = max(sourcePixels.width, sourcePixels.height)

                let output: UIImage
                if maxSource > maxDimension {
                    let factor = maxDimension / maxSource
                    let targetPixels = CGSize(
                        width: sourcePixels.width * factor,
                        height: sourcePixels.height * factor
                    )
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = 1
                    format.opaque = true
                    let renderer = UIGraphicsImageRenderer(size: targetPixels, format: format)
                    output = renderer.image { _ in
                        image.draw(in: CGRect(origin: .zero, size: targetPixels))
                    }
                } else {
                    output = image
                }

                let data = output.jpegData(compressionQuality: quality)
                continuation.resume(returning: data)
            }
        }
    }

    // MARK: - Disk Management

    public func diskUsageBytes() -> Int {
        guard let items = try? fileManager.contentsOfDirectory(
            at: diskDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total = 0
        for url in items {
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                total += size
            }
        }
        return total
    }

    public func clearDiskCache() {
        guard let items = try? fileManager.contentsOfDirectory(
            at: diskDirectory,
            includingPropertiesForKeys: nil
        ) else { return }
        for url in items {
            try? fileManager.removeItem(at: url)
        }
        memoryCache.removeAllObjects()
    }

    private func trimIfNeeded() {
        guard let items = try? fileManager.contentsOfDirectory(
            at: diskDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else { return }

        var entries: [(url: URL, size: Int, modified: Date)] = []
        var total = 0
        for url in items {
            if let values = try? url.resourceValues(
                forKeys: [.fileSizeKey, .contentModificationDateKey]
            ),
               let size = values.fileSize,
               let modified = values.contentModificationDate {
                entries.append((url: url, size: size, modified: modified))
                total += size
            }
        }

        guard total > maxDiskBytes else { return }

        entries.sort { $0.modified < $1.modified }
        for entry in entries {
            if total <= maxDiskBytes { break }
            try? fileManager.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}

// MARK: - TurboCachedImage

public struct TurboCachedImage<Placeholder: View>: View {
    private let urlString: String
    private let contentMode: ContentMode
    private let placeholder: Placeholder

    @State private var image: UIImage?
    @State private var loadedURL: String?
    @State private var blockedByCellularGate: Bool = false
    @State private var manualDownloadOverride: Bool = false

    public init(
        urlString: String,
        contentMode: ContentMode = .fill,
        @ViewBuilder placeholder: () -> Placeholder
    ) {
        self.urlString = urlString
        self.contentMode = contentMode
        self.placeholder = placeholder()

        let initial = VelCallMediaCache.shared.cachedImage(for: urlString)
        self._image = State(initialValue: initial)
        self._loadedURL = State(initialValue: initial != nil ? urlString : nil)
    }

    public var body: some View {
        ZStack {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else if blockedByCellularGate {
                ZStack {
                    placeholder
                    Button {
                        manualDownloadOverride = true
                        blockedByCellularGate = false
                        Task { await loadImage() }
                    } label: {
                        Label("Tap to load", systemImage: "arrow.down.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.black.opacity(0.65)))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                placeholder
            }
        }
        .animation(.easeInOut(duration: 0.25), value: image != nil)
        .task(id: urlString) {
            await loadImage()
        }
    }

    private static func isAutoDownloadAllowedForCurrentNetwork() -> Bool {
        let net = VelCallConnectivityMonitor.shared
        guard let raw = UserDefaults.standard.data(forKey: "velcall.prefs.v2"),
              let prefs = try? JSONDecoder().decode(VCAppPreferences.self, from: raw) else {
            return true
        }
        if net.interfaceType == "Cellular" || net.isConstrainedOrExpensive {
            return prefs.autoDownloadCellular
        }
        return prefs.autoDownloadWifi
    }

    @MainActor
    private func loadImage() async {
        let requestedURL = urlString
        if loadedURL != requestedURL, image != nil {
            self.image = nil
            self.loadedURL = nil
        }

        if let cached = VelCallMediaCache.shared.cachedImage(for: requestedURL) {
            self.image = cached
            self.loadedURL = requestedURL
            self.blockedByCellularGate = false
            return
        }

        if !manualDownloadOverride && !Self.isAutoDownloadAllowedForCurrentNetwork() {
            self.blockedByCellularGate = true
            return
        }

        if let fetched = await VelCallMediaCache.shared.fetchImage(urlString: requestedURL),
           !Task.isCancelled,
           self.urlString == requestedURL {
            self.image = fetched
            self.loadedURL = requestedURL
            self.blockedByCellularGate = false
        }
    }
}