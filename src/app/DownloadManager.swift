import Combine
import Foundation
import WebKit

struct ActiveDownloadItem: Identifiable {
    let id: UUID
    let filename: String
    let sourceDomain: String
    let destinationURL: URL
    var receivedBytes: Int64
    var expectedBytes: Int64
    var progress: Double?
    var bytesPerSecond: Double = 0
    let download: WKDownload
    let isIncognito: Bool
}

final class DownloadManager: NSObject, ObservableObject {
    static let shared = DownloadManager()

    @Published private(set) var activeDownloads: [ActiveDownloadItem] = []
    @Published private(set) var hasActiveDownloads: Bool = false
    @Published var completionToastMessage: String? = nil
    @Published private(set) var downloadsListVersion: Int = 0

    private struct Entry {
        var item: ActiveDownloadItem
        var observations: [NSKeyValueObservation]
    }

    private var backingDownloads: [ActiveDownloadItem] = []
    private var entries: [ObjectIdentifier: Entry] = [:]
    private var speedSamples: [ObjectIdentifier: (timestamp: CFTimeInterval, bytes: Int64)] = [:]
    private var cancelledKeys: [ObjectIdentifier: UInt64] = [:]
    private var cancelTokenSeq: UInt64 = 0
    private var cancellingPaths: [String: UInt64] = [:]
    private var lastPublishUptime: TimeInterval = 0
    private var pendingThrottleWorkItem: DispatchWorkItem?
    private var toastToken: UInt64 = 0
    private let throttleInterval: TimeInterval = 0.28

    private override init() {
        super.init()
    }

    func isDestinationPathReserved(_ candidatePath: String) -> Bool {
        let stdCandidate = URL(fileURLWithPath: candidatePath).standardizedFileURL.path
        if cancellingPaths[stdCandidate] != nil {
            return true
        }
        return backingDownloads.contains {
            $0.destinationURL.standardizedFileURL.path == stdCandidate
        }
    }

    func startDownload(
        _ download: WKDownload,
        filename: String,
        sourceDomain: String,
        destinationURL: URL,
        expectedBytes: Int64,
        isIncognito: Bool = false
    ) {
        assertMain { [self] in
            let key = ObjectIdentifier(download)
            cancelledKeys.removeValue(forKey: key)
            if let existing = entries.removeValue(forKey: key) {
                existing.observations.forEach { $0.invalidate() }
                backingDownloads.removeAll { $0.id == existing.item.id }
            }

            let normalizedExpected: Int64 = expectedBytes > 0 ? expectedBytes : -1
            let initialProgress: Double? = normalizedExpected > 0 ? 0.0 : nil
            let item = ActiveDownloadItem(
                id: UUID(),
                filename: filename,
                sourceDomain: sourceDomain,
                destinationURL: destinationURL,
                receivedBytes: 0,
                expectedBytes: normalizedExpected,
                progress: initialProgress,
                bytesPerSecond: 0,
                download: download,
                isIncognito: isIncognito
            )

            let wkProgress = download.progress
            let obsCompleted = wkProgress.observe(\.completedUnitCount, options: [.new]) { [weak self, weak wkProgress] _, _ in
                guard let self = self, let wkProgress = wkProgress else { return }
                self.scheduleProgressSync(forKey: key, wkProgress: wkProgress)
            }
            let obsTotal = wkProgress.observe(\.totalUnitCount, options: [.new]) { [weak self, weak wkProgress] _, _ in
                guard let self = self, let wkProgress = wkProgress else { return }
                self.scheduleProgressSync(forKey: key, wkProgress: wkProgress)
            }

            entries[key] = Entry(item: item, observations: [obsCompleted, obsTotal])
            speedSamples[key] = (timestamp: ProcessInfo.processInfo.systemUptime, bytes: 0)
            backingDownloads.insert(item, at: 0)
            publishImmediateState()
        }
    }

    func cancelDownload(id: UUID) {
        assertMain { [self] in
            guard let idx = backingDownloads.firstIndex(where: { $0.id == id }) else { return }
            let item = backingDownloads.remove(at: idx)
            let key = ObjectIdentifier(item.download)
            speedSamples.removeValue(forKey: key)
            if let entry = entries.removeValue(forKey: key) {
                entry.observations.forEach { $0.invalidate() }
            }
            if cancelledKeys.count >= 64 {
                cancelledKeys.removeAll()
            }
            cancelTokenSeq &+= 1
            let token = cancelTokenSeq
            cancelledKeys[key] = token
            DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) { [weak self] in
                guard let self = self, self.cancelledKeys[key] == token else { return }
                self.cancelledKeys.removeValue(forKey: key)
            }
            let destURL = item.destinationURL
            let stdPath = destURL.standardizedFileURL.path
            cancellingPaths[stdPath] = token
            publishImmediateState()

            let releaseCancelledPath: () -> Void = { [weak self] in
                guard let self = self, self.cancellingPaths[stdPath] == token else { return }
                let stillActive = self.backingDownloads.contains {
                    $0.destinationURL.standardizedFileURL.path == stdPath
                }
                if !stillActive {
                    try? FileManager.default.removeItem(at: destURL)
                }
                self.cancellingPaths.removeValue(forKey: stdPath)
            }

            try? FileManager.default.removeItem(at: destURL)
            item.download.cancel { _ in
                DispatchQueue.main.async {
                    releaseCancelledPath()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
                releaseCancelledPath()
            }
            JBLog("DOWNLOAD", "Cancelled \(item.isIncognito ? "<incognito>" : item.filename)")
        }
    }

    @discardableResult
    func completeDownload(_ download: WKDownload) -> ActiveDownloadItem? {
        assertMainSync {
            let key = ObjectIdentifier(download)
            cancelledKeys.removeValue(forKey: key)
            guard let removed = removeEntry(forKey: key) else { return nil }
            downloadsListVersion &+= 1
            publishImmediateState()
            triggerCompletionToast("下载完成：\(removed.filename)")
            return removed
        }
    }

    /// Returns the removed item only for genuine failures (returns nil if already cancelled by user).
    @discardableResult
    func failDownload(_ download: WKDownload) -> (item: ActiveDownloadItem?, wasUserCancelled: Bool) {
        assertMainSync {
            let key = ObjectIdentifier(download)
            if cancelledKeys.removeValue(forKey: key) != nil {
                _ = removeEntry(forKey: key)
                return (nil, true)
            }
            guard let removed = removeEntry(forKey: key) else {
                return (nil, false)
            }
            publishImmediateState()
            return (removed, false)
        }
    }

    func clearCompletionToast() {
        assertMain { [self] in
            toastToken &+= 1
            completionToastMessage = nil
        }
    }

    private func removeEntry(forKey key: ObjectIdentifier) -> ActiveDownloadItem? {
        speedSamples.removeValue(forKey: key)
        guard let entry = entries.removeValue(forKey: key) else { return nil }
        entry.observations.forEach { $0.invalidate() }
        backingDownloads.removeAll { $0.id == entry.item.id }
        return entry.item
    }

    private func scheduleProgressSync(forKey key: ObjectIdentifier, wkProgress: Progress) {
        if Thread.isMainThread {
            applyProgressUpdate(forKey: key, wkProgress: wkProgress)
        } else {
            DispatchQueue.main.async { [weak self, weak wkProgress] in
                guard let self = self, let wkProgress = wkProgress else { return }
                self.applyProgressUpdate(forKey: key, wkProgress: wkProgress)
            }
        }
    }

    private func applyProgressUpdate(forKey key: ObjectIdentifier, wkProgress: Progress) {
        guard var entry = entries[key],
              let idx = backingDownloads.firstIndex(where: { $0.id == entry.item.id }) else {
            return
        }

        let unitTotal = wkProgress.totalUnitCount
        let effectiveExpected = unitTotal > 0 ? unitTotal : entry.item.expectedBytes
        let completed = max(0, wkProgress.completedUnitCount)

        entry.item.receivedBytes = completed
        if effectiveExpected > 0 {
            entry.item.expectedBytes = effectiveExpected
            entry.item.progress = min(1.0, max(0.0, Double(completed) / Double(effectiveExpected)))
        } else {
            entry.item.expectedBytes = -1
            entry.item.progress = nil
        }

        entries[key] = entry
        backingDownloads[idx] = entry.item

        let now = ProcessInfo.processInfo.systemUptime
        let isComplete = (effectiveExpected > 0 && completed >= effectiveExpected)
        let elapsed = now - lastPublishUptime

        if isComplete || elapsed >= throttleInterval {
            publishImmediateState()
        } else if pendingThrottleWorkItem == nil {
            let delay = max(0.02, throttleInterval - elapsed)
            let work = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                self.pendingThrottleWorkItem = nil
                self.publishImmediateState()
            }
            pendingThrottleWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func updateSmoothedSpeeds(at now: CFTimeInterval) {
        for idx in backingDownloads.indices {
            let item = backingDownloads[idx]
            let key = ObjectIdentifier(item.download)
            guard let prevSample = speedSamples[key] else {
                speedSamples[key] = (timestamp: now, bytes: item.receivedBytes)
                continue
            }
            let dt = now - prevSample.timestamp
            guard dt >= 0.25 else { continue }
            let deltaBytes = item.receivedBytes - prevSample.bytes
            if deltaBytes >= 0 {
                let instant = Double(deltaBytes) / dt
                let prevSpeed = item.bytesPerSecond
                let smoothed = prevSpeed > 0 ? (prevSpeed * 0.7 + instant * 0.3) : instant
                backingDownloads[idx].bytesPerSecond = smoothed
                if var entry = entries[key] {
                    entry.item.bytesPerSecond = smoothed
                    entries[key] = entry
                }
            }
            speedSamples[key] = (timestamp: now, bytes: item.receivedBytes)
        }
    }

    private func publishImmediateState() {
        pendingThrottleWorkItem?.cancel()
        pendingThrottleWorkItem = nil
        let now = ProcessInfo.processInfo.systemUptime
        updateSmoothedSpeeds(at: now)
        lastPublishUptime = now
        activeDownloads = backingDownloads
        let nextHas = !backingDownloads.isEmpty
        if hasActiveDownloads != nextHas {
            hasActiveDownloads = nextHas
        }
    }

    private func triggerCompletionToast(_ message: String) {
        toastToken &+= 1
        let token = toastToken
        completionToastMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self, self.toastToken == token else { return }
            self.completionToastMessage = nil
        }
    }

    private func assertMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    private func assertMainSync<T>(_ work: () -> T) -> T {
        if Thread.isMainThread {
            return work()
        }
        return DispatchQueue.main.sync(execute: work)
    }
}
