import Foundation
import CryptoKit

/// Thread-safe `@unchecked Sendable` disk video cache in `Caches/LipslayReelsCache`
/// (parity with Android `VideoCacheManager.kt`).
///
/// Features:
///  - Resolves remote video URLs to local cached file URLs (`cachedFileURL(for:)`),
///    upgrading `http://` -> `https://` for ATS compliance.
///  - Deduplicates concurrent downloads for the same URL.
///  - Prefetches the next 2 reels in the background (`prefetch(_:)`).
///  - Automatically prunes least-recently-used (LRU) files when cache exceeds 250 MB.
final class VideoCacheManager: @unchecked Sendable {
    static let shared = VideoCacheManager()

    /// Maximum disk budget: 250 MB (parity with Android `VideoCacheManager.kt`).
    static let maxCacheBytes: Int64 = 250 * 1024 * 1024
    /// Target size after LRU eviction (85% of max budget to avoid thrashing).
    private static let targetAfterPruneBytes: Int64 = 212 * 1024 * 1024

    private let cacheDirectory: URL
    private let stateLock = NSLock()
    private var inFlightTasks: [String: Task<URL, Never>] = [:]
    private var isPruning = false
    private let session: URLSession

    private init() {
        let baseCaches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = baseCaches.appendingPathComponent("LipslayReelsCache", isDirectory: true)
        self.cacheDirectory = dir

        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 90
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)

        let dirCopy = dir
        Task.detached(priority: .utility) {
            Self.pruneDiskCacheIfNeeded(in: dirCopy, maxBytes: Self.maxCacheBytes, targetBytes: Self.targetAfterPruneBytes)
        }
    }

    // MARK: - Public API

    /// Non-blocking immediate playback resolver:
    ///  - Returns the local disk cached `URL` immediately if already downloaded (`> 1 KB`).
    ///  - Otherwise starts background disk caching asynchronously WITHOUT awaiting download completion,
    ///    returning the HTTPS-upgraded remote `URL` immediately so `AVPlayer` streams progressively!
    func immediatePlayableURL(for remoteURL: URL) -> URL {
        if remoteURL.isFileURL {
            return remoteURL
        }
        let upgraded = MediaURL.upgradedURL(remoteURL)
        let ext = upgraded.pathExtension.lowercased()
        if ext == "m3u8" {
            return upgraded
        }
        let key = Self.cacheKey(for: upgraded)
        let fileExt = ["mp4", "mov", "m4v", "webm"].contains(ext) ? ext : "mp4"
        let destination = cacheDirectory.appendingPathComponent("\(key).\(fileExt)")
        if Self.isValidCachedFile(at: destination) {
            Self.touchFile(at: destination)
            return destination
        }
        // Trigger non-blocking background disk caching for instant replay/rewatch
        if inFlightTask(for: key) == nil {
            Task(priority: .utility) { [weak self] in
                guard let self else { return }
                _ = await self.cachedFileURL(for: upgraded)
            }
        }
        return upgraded
    }

    /// Returns a local file `URL` if cached or successfully downloaded; falls back gracefully
    /// to the HTTPS-upgraded remote `URL` if streaming (`.m3u8`) or if download fails.
    func cachedFileURL(for remoteURL: URL) async -> URL {
        if remoteURL.isFileURL {
            return remoteURL
        }

        let upgraded = MediaURL.upgradedURL(remoteURL)
        let ext = upgraded.pathExtension.lowercased()

        // HLS adaptive streams (.m3u8) are streamed natively by AVPlayer.
        if ext == "m3u8" {
            return upgraded
        }

        let key = Self.cacheKey(for: upgraded)
        let fileExt = ["mp4", "mov", "m4v", "webm"].contains(ext) ? ext : "mp4"
        let destination = cacheDirectory.appendingPathComponent("\(key).\(fileExt)")

        if Self.isValidCachedFile(at: destination) {
            Self.touchFile(at: destination)
            return destination
        }

        if let existingTask = inFlightTask(for: key) {
            return await existingTask.value
        }

        let urlSession = self.session
        let cacheDir = self.cacheDirectory
        let downloadTask = Task<URL, Never>.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            do {
                var request = URLRequest(url: upgraded)
                request.httpMethod = "GET"
                request.setValue("ios", forHTTPHeaderField: "X-App-Platform")

                let (tempURL, response) = try await urlSession.download(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 200
                guard (200..<300).contains(status) else {
                    try? FileManager.default.removeItem(at: tempURL)
                    return upgraded
                }

                let attrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path)
                let byteCount = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                guard byteCount > 1024 else {
                    try? FileManager.default.removeItem(at: tempURL)
                    return upgraded
                }

                let stagingURL = cacheDir.appendingPathComponent("\(key)_\(UUID().uuidString).tmp")
                try? FileManager.default.removeItem(at: stagingURL)
                try FileManager.default.moveItem(at: tempURL, to: stagingURL)

                if FileManager.default.fileExists(atPath: destination.path) {
                    try? FileManager.default.removeItem(at: stagingURL)
                } else {
                    try FileManager.default.moveItem(at: stagingURL, to: destination)
                }

                Self.touchFile(at: destination)
                return destination
            } catch {
                return upgraded
            }
        }

        setInFlightTask(downloadTask, for: key)
        let resolvedURL = await downloadTask.value
        setInFlightTask(nil, for: key)

        scheduleLRUPruneIfNeeded()
        return resolvedURL
    }

    /// Background prefetch of up to the next 2 reels so vertical paging starts instantaneously.
    func prefetch(_ urls: [URL]) {
        let candidates = Array(urls.prefix(2))
        guard !candidates.isEmpty else { return }

        for rawURL in candidates where !rawURL.isFileURL {
            let upgraded = MediaURL.upgradedURL(rawURL)
            if upgraded.pathExtension.lowercased() == "m3u8" { continue }
            let key = Self.cacheKey(for: upgraded)
            if inFlightTask(for: key) != nil { continue }

            let ext = upgraded.pathExtension.lowercased()
            let fileExt = ["mp4", "mov", "m4v", "webm"].contains(ext) ? ext : "mp4"
            let destination = cacheDirectory.appendingPathComponent("\(key).\(fileExt)")
            if Self.isValidCachedFile(at: destination) { continue }

            Task(priority: .background) { [weak self] in
                guard let self else { return }
                _ = await self.cachedFileURL(for: upgraded)
            }
        }
    }

    /// Convenience helper accepting raw URL strings.
    func prefetch(_ urlStrings: [String]) {
        let urls: [URL] = urlStrings.compactMap { raw in
            let resolved = MediaURL.resolve(raw)
            guard !resolved.isEmpty else { return nil }
            return URL(string: resolved)
        }
        prefetch(urls)
    }

    /// Current disk usage in bytes inside `Caches/LipslayReelsCache`.
    func currentCacheSizeBytes() async -> Int64 {
        let dir = cacheDirectory
        return await Task.detached(priority: .utility) {
            Self.computeCacheSize(in: dir)
        }.value
    }

    /// Removes all cached reel files.
    func clearCache() {
        let tasksToCancel = drainInFlightTasks()
        for task in tasksToCancel {
            task.cancel()
        }
        let dir = cacheDirectory
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    // MARK: - Internal Helpers

    private func inFlightTask(for key: String) -> Task<URL, Never>? {
        stateLock.withLock { inFlightTasks[key] }
    }

    private func setInFlightTask(_ task: Task<URL, Never>?, for key: String) {
        stateLock.withLock {
            if let task {
                inFlightTasks[key] = task
            } else {
                inFlightTasks.removeValue(forKey: key)
            }
        }
    }

    private func drainInFlightTasks() -> [Task<URL, Never>] {
        stateLock.withLock {
            let tasks = Array(inFlightTasks.values)
            inFlightTasks.removeAll()
            return tasks
        }
    }

    private func tryBeginPruning() -> Bool {
        stateLock.withLock {
            guard !isPruning else { return false }
            isPruning = true
            return true
        }
    }

    private func endPruning() {
        stateLock.withLock {
            isPruning = false
        }
    }

    private func scheduleLRUPruneIfNeeded() {
        guard tryBeginPruning() else { return }
        let dir = cacheDirectory
        Task.detached(priority: .background) { [weak self] in
            Self.pruneDiskCacheIfNeeded(in: dir, maxBytes: Self.maxCacheBytes, targetBytes: Self.targetAfterPruneBytes)
            self?.endPruning()
        }
    }

    private static func cacheKey(for url: URL) -> String {
        let canonical = url.absoluteString
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func isValidCachedFile(at fileURL: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else {
            return false
        }
        return size > 1024
    }

    private static func touchFile(at fileURL: URL) {
        try? FileManager.default.setAttributes(
            [.modificationDate: Date()],
            ofItemAtPath: fileURL.path
        )
    }

    private static func computeCacheSize(in directory: URL) -> Int64 {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for fileURL in urls {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true {
                total += Int64(values.fileSize ?? 0)
            }
        }
        return total
    }

    private static func pruneDiskCacheIfNeeded(in directory: URL, maxBytes: Int64, targetBytes: Int64) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        struct CachedEntry {
            let url: URL
            let size: Int64
            let modifiedAt: Date
        }

        var entries: [CachedEntry] = []
        var totalBytes: Int64 = 0

        for fileURL in urls {
            // Clean up any stale temp files older than 5 minutes
            if fileURL.pathExtension == "tmp" {
                let mod = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if Date().timeIntervalSince(mod) > 300 {
                    try? fm.removeItem(at: fileURL)
                }
                continue
            }
            guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true else {
                continue
            }
            let size = Int64(values.fileSize ?? 0)
            let mod = values.contentModificationDate ?? .distantPast
            totalBytes += size
            entries.append(CachedEntry(url: fileURL, size: size, modifiedAt: mod))
        }

        guard totalBytes > maxBytes else { return }

        // Sort oldest-modified first (LRU eviction)
        entries.sort { $0.modifiedAt < $1.modifiedAt }

        for entry in entries {
            if totalBytes <= targetBytes { break }
            if (try? fm.removeItem(at: entry.url)) != nil {
                totalBytes -= entry.size
            }
        }
    }
}
