import Foundation
import Darwin

enum JBStoragePaths {
    static let preferredTrollStoreDir = "/var/mobile/Library/JetBrowser"
    static let pilotDir = "/var/mobile/Library/JetPilot"
    static let safariBookmarksDB = "/var/mobile/Library/Safari/Bookmarks.db"

    private static var cachedEffectiveDir: String?
    private static let dirLock = NSLock()

    static func effectiveDir() -> String {
        dirLock.lock()
        defer { dirLock.unlock() }
        if let cached = cachedEffectiveDir {
            return cached
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: preferredTrollStoreDir, isDirectory:&isDir), isDir.boolValue,
           fm.isWritableFile(atPath: preferredTrollStoreDir) {
            cachedEffectiveDir = preferredTrollStoreDir
            return preferredTrollStoreDir
        }

        do {
            try fm.createDirectory(atPath: preferredTrollStoreDir, withIntermediateDirectories: true, attributes: nil)
            let probePath = (preferredTrollStoreDir as NSString).appendingPathComponent(".probe")
            let ok = fm.createFile(atPath: probePath, contents: Data(), attributes: nil)
            if ok {
                try? fm.removeItem(atPath: probePath)
                cachedEffectiveDir = preferredTrollStoreDir
                return preferredTrollStoreDir
            }
        } catch {}

        let base = NSSearchPathForDirectoriesInDomains(.applicationSupportDirectory, .userDomainMask, true).first
            ?? NSTemporaryDirectory()
        let fallback = (base as NSString).appendingPathComponent("JetBrowser")
        try? fm.createDirectory(atPath: fallback, withIntermediateDirectories: true, attributes: nil)
        cachedEffectiveDir = fallback
        return fallback
    }

    static var configPath: String {
        (effectiveDir() as NSString).appendingPathComponent("config.json")
    }

    static var preV019SpacesBackupPath: String {
        (effectiveDir() as NSString).appendingPathComponent("config.pre-v019-spaces.json")
    }

    static var bookmarksPath: String {
        (effectiveDir() as NSString).appendingPathComponent("bookmarks.json")
    }

    static var githubSyncSettingsPath: String {
        (effectiveDir() as NSString).appendingPathComponent("github_sync.json")
    }

    static var bookmarkSyncBasePath: String {
        (effectiveDir() as NSString).appendingPathComponent("bookmark_sync_base.json")
    }

    static var historyPath: String {
        (effectiveDir() as NSString).appendingPathComponent("history.json")
    }

    static var userscriptsPath: String {
        (effectiveDir() as NSString).appendingPathComponent("userscripts.json")
    }

    static var userscriptKVPath: String {
        (effectiveDir() as NSString).appendingPathComponent("userscript_kv.json")
    }

    static var isolatedStoresFallbackDir: String {
        let p = (effectiveDir() as NSString).appendingPathComponent("IsolatedDataStores")
        try? FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true, attributes: nil)
        return p
    }

    static var bgEpochPath: String {
        (effectiveDir() as NSString).appendingPathComponent("bg_epoch.txt")
    }

    static var lifecycleStatePath: String {
        (effectiveDir() as NSString).appendingPathComponent("lifecycle_state.json")
    }

    static var snapshotsDir: String {
        let p = (effectiveDir() as NSString).appendingPathComponent("Snapshots")
        try? FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true, attributes: nil)
        return p
    }

    static var downloadsDir: String {
        let docs = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true).first
            ?? effectiveDir()
        let dir = (docs as NSString).appendingPathComponent("Downloads")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
    }
}

enum JBLogLevel: String, CaseIterable {
    case off = "off"
    case standard = "standard"
    case verbose = "verbose"

    static func normalize(_ raw: String?) -> JBLogLevel {
        guard let raw = raw, let lv = JBLogLevel(rawValue: raw) else { return .standard }
        return lv
    }
}

final class JBLogger {
    static let shared = JBLogger()

    private let queue = DispatchQueue(label: "com.lili.jetbrowser.logger", qos: .utility)
    private let levelLock = NSLock()
    private let maxFileBytes: UInt64 = 512 * 1024
    private var levelFlag: JBLogLevel = .standard
    private var enabledFlag: Bool = true
    private let formatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "HH:mm:ss.SSS"
        return df
    }()

    private init() {
        ensureLogFileReadyOnQueue()
    }

    static var logFilePath: String {
        (JBStoragePaths.effectiveDir() as NSString).appendingPathComponent("jetbrowser.log")
    }

    static var prevLogFilePath: String {
        (JBStoragePaths.effectiveDir() as NSString).appendingPathComponent("jetbrowser.prev.log")
    }

    func currentLevel() -> JBLogLevel {
        levelLock.lock()
        let lv = levelFlag
        levelLock.unlock()
        return lv
    }

    func setLevel(_ level: JBLogLevel) {
        levelLock.lock()
        levelFlag = level
        enabledFlag = (level != .off)
        levelLock.unlock()
        queue.async {
            if level != .off {
                self.ensureLogFileReadyOnQueue()
            }
        }
    }

    private func ensureLogFileReadyOnQueue() {
        let path = JBLogger.logFilePath
        let fm = FileManager.default
        if !fm.fileExists(atPath: path) {
            fm.createFile(atPath: path, contents: Data(), attributes: [.posixPermissions: 0o644])
        }
    }

    private func rotateLogFileAtomicallyOnQueue(path: String, prevPath: String, fm: FileManager) {
        let tmpPath = "\(path).rot.\(UUID().uuidString)"
        let tmpFd = tmpPath.withCString { cTmp in
            Darwin.open(cTmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o644))
        }
        if tmpFd >= 0 {
            Darwin.close(tmpFd)
            _ = prevPath.withCString { cPrev in
                Darwin.unlink(cPrev)
            }
            let linkRC = path.withCString { cPath in
                prevPath.withCString { cPrev in
                    Darwin.link(cPath, cPrev)
                }
            }
            if linkRC == 0 {
                let renameRC = tmpPath.withCString { cTmp in
                    path.withCString { cPath in
                        Darwin.rename(cTmp, cPath)
                    }
                }
                if renameRC == 0 {
                    return
                }
            }
            _ = tmpPath.withCString { cTmp in
                Darwin.unlink(cTmp)
            }
        }
        try? fm.removeItem(atPath: prevPath)
        try? fm.moveItem(atPath: path, toPath: prevPath)
        fm.createFile(atPath: path, contents: Data(), attributes: [.posixPermissions: 0o644])
    }

    func log(_ tag: String, _ message: @autoclosure () -> String, verboseOnly: Bool = false) {
        let lv = currentLevel()
        if lv == .off || (verboseOnly && lv != .verbose) {
            return
        }
        let resolvedMessage = message()
        let now = Date()
        queue.async {
            let activeLv = self.currentLevel()
            if activeLv == .off || (verboseOnly && activeLv != .verbose) { return }
            self.ensureLogFileReadyOnQueue()
            let path = JBLogger.logFilePath
            let fm = FileManager.default

            let ts = self.formatter.string(from: now)
            let cleanMsg = resolvedMessage
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ⏎ ")
            let line = "\(ts) [\(tag)] \(cleanMsg)\n"
            guard let data = line.data(using: .utf8), !data.isEmpty else { return }

            if let attrs = try? fm.attributesOfItem(atPath: path),
               let size = (attrs[.size] as? NSNumber)?.uint64Value,
               JBLogRotationPolicy.shouldRotate(
                   currentFileBytes: size,
                   incomingBytes: UInt64(data.count),
                   tag: tag,
                   maxFileBytes: self.maxFileBytes
               ) {
                self.rotateLogFileAtomicallyOnQueue(path: path, prevPath: JBLogger.prevLogFilePath, fm: fm)
            }

            // Use POSIX O_APPEND so concurrent writes from detached jetbrowserctl --bg-guard never clobber lines
            let fd = path.withCString { cPath in
                Darwin.open(cPath, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, mode_t(0o644))
            }
            if fd >= 0 {
                defer { Darwin.close(fd) }
                data.withUnsafeBytes { rawBuf in
                    guard let base = rawBuf.baseAddress, rawBuf.count > 0 else { return }
                    var offset = 0
                    while offset < rawBuf.count {
                        let written = Darwin.write(fd, base.advanced(by: offset), rawBuf.count - offset)
                        if written > 0 {
                            offset += written
                        } else if written < 0 && errno == EINTR {
                            continue
                        } else {
                            break
                        }
                    }
                }
            }
        }
    }

    func readCombinedLogs(maxCharacters: Int = 48_000, completion: @escaping (String) -> Void) {
        queue.async {
            var combined = ""
            if let prevData = try? Data(contentsOf: URL(fileURLWithPath: JBLogger.prevLogFilePath)),
               let prevText = String(data: prevData, encoding: .utf8), !prevText.isEmpty {
                combined += prevText
            }
            if let curData = try? Data(contentsOf: URL(fileURLWithPath: JBLogger.logFilePath)),
               let curText = String(data: curData, encoding: .utf8), !curText.isEmpty {
                combined += curText
            }
            if combined.count > maxCharacters {
                combined = "...(已截断早期日志)...\n" + String(combined.suffix(maxCharacters))
            }
            DispatchQueue.main.async {
                completion(combined)
            }
        }
    }

    func clearLogs(completion: (() -> Void)? = nil) {
        queue.async {
            let fm = FileManager.default
            try? fm.removeItem(atPath: JBLogger.prevLogFilePath)
            try? fm.removeItem(atPath: JBLogger.logFilePath)
            self.ensureLogFileReadyOnQueue()
            if let completion = completion {
                DispatchQueue.main.async {
                    completion()
                }
            }
        }
    }

    func exportLogFile(completion: @escaping (URL?) -> Void) {
        queue.async {
            var combined = ""
            if let prevData = try? Data(contentsOf: URL(fileURLWithPath: JBLogger.prevLogFilePath)),
               let prevText = String(data: prevData, encoding: .utf8), !prevText.isEmpty {
                combined += prevText
            }
            if let curData = try? Data(contentsOf: URL(fileURLWithPath: JBLogger.logFilePath)),
               let curText = String(data: curData, encoding: .utf8), !curText.isEmpty {
                combined += curText
            }
            if combined.isEmpty {
                combined = "(暂无日志)\n"
            }

            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = "yyyyMMdd-HHmmss"
            let fileName = "JetBrowser-log-\(df.string(from: Date())).txt"
            let exportURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)

            do {
                try combined.write(to: exportURL, atomically: true, encoding: .utf8)
                DispatchQueue.main.async {
                    completion(exportURL)
                }
            } catch {
                DispatchQueue.main.async {
                    completion(nil)
                }
            }
        }
    }

    static func maskURL(_ url: URL?) -> String {
        guard let url = url else { return "(nil)" }
        let scheme = (url.scheme ?? "https").lowercased()
        let raw = url.absoluteString
        if scheme == "data" {
            if let commaIdx = raw.firstIndex(of: ",") {
                let header = String(raw[..<commaIdx].prefix(48))
                return "\(header),<redacted len=\(raw.count)>"
            }
            return "data:<redacted len=\(raw.count)>"
        }
        if scheme == "blob" {
            return "blob:<redacted len=\(raw.count)>"
        }
        let host = url.host ?? ""
        if host.isEmpty {
            if raw.count > 120 {
                return "\(scheme):<truncated len=\(raw.count)>"
            }
            return raw
        }
        let portPart: String
        if let port = url.port, port != 80 && port != 443 {
            portPart = ":\(port)"
        } else {
            portPart = ""
        }
        let path = url.path.isEmpty ? "/" : url.path
        return "\(scheme)://\(host)\(portPart)\(path)"
    }
}

func JBLog(_ tag: String, _ message: @autoclosure () -> String) {
    JBLogger.shared.log(tag, message())
}

func JBLogVerbose(_ tag: String, _ message: @autoclosure () -> String) {
    JBLogger.shared.log(tag, message(), verboseOnly: true)
}

// JB_BLACKBOX_CORE_START
struct JBLifecycleState: Codable, Equatable {
    var phase: String
    var build: String
    var pid: Int
    var ts: TimeInterval
    var bgTotalMB: Int
    var bgLockedCount: Int

    init(
        phase: String,
        build: String,
        pid: Int,
        ts: TimeInterval,
        bgTotalMB: Int = 0,
        bgLockedCount: Int = 0
    ) {
        self.phase = phase
        self.build = build
        self.pid = pid
        self.ts = ts
        self.bgTotalMB = bgTotalMB
        self.bgLockedCount = bgLockedCount
    }

    enum CodingKeys: String, CodingKey {
        case phase, build, pid, ts, bgTotalMB, bgLockedCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.phase = try c.decodeIfPresent(String.self, forKey: .phase) ?? ""
        self.build = try c.decodeIfPresent(String.self, forKey: .build) ?? "?"
        self.pid = try c.decodeIfPresent(Int.self, forKey: .pid) ?? 0
        self.ts = try c.decodeIfPresent(TimeInterval.self, forKey: .ts) ?? 0
        self.bgTotalMB = try c.decodeIfPresent(Int.self, forKey: .bgTotalMB) ?? 0
        self.bgLockedCount = try c.decodeIfPresent(Int.self, forKey: .bgLockedCount) ?? 0
    }
}

final class JBLifecycleTracker {
    private let statePath: String
    private let queue = DispatchQueue(label: "com.lili.jetbrowser.lifecycle", qos: .utility)
    private var currentBuild: String = "?"
    private var currentPid: Int = 0

    init(statePath: String) {
        self.statePath = statePath
    }

    private func writeStateLocked(_ state: JBLifecycleState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        let url = URL(fileURLWithPath: statePath)
        let dir = url.deletingLastPathComponent().path
        if !dir.isEmpty {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: nil)
        }
        do {
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: statePath)
        } catch {}
    }

    func evaluatePreviousSessionAndMarkBoot(
        currentBuild: String,
        currentPid: Int,
        now: TimeInterval = Date().timeIntervalSince1970
    ) -> String {
        return queue.sync {
            self.currentBuild = currentBuild
            self.currentPid = currentPid

            let fm = FileManager.default
            let result: String
            if !fm.fileExists(atPath: statePath) {
                result = "prevExit=first_launch curBuild=\(currentBuild)"
            } else if let data = try? Data(contentsOf: URL(fileURLWithPath: statePath)),
                      let prev = try? JSONDecoder().decode(JBLifecycleState.self, from: data) {
                let ageSec = max(0, Int(now - prev.ts))
                if prev.build != currentBuild {
                    result = "prevExit=upgrade_or_reinstall prevBuild=\(prev.build) curBuild=\(currentBuild) prevPhase=\(prev.phase)"
                } else if prev.phase == "terminated" {
                    result = "prevExit=clean_terminate prevBuild=\(prev.build) ageSec=\(ageSec)"
                } else if prev.phase == "background" {
                    result = "prevExit=bg_reaped_or_swiped prevBuild=\(prev.build) bgAgeSec=\(ageSec) bgTotalMB=\(prev.bgTotalMB) bgLocked=\(prev.bgLockedCount)"
                } else if prev.phase == "foreground" {
                    result = "prevExit=abnormal_fg prevBuild=\(prev.build) fgAgeSec=\(ageSec)"
                } else {
                    result = "prevExit=unknown_phase prevBuild=\(prev.build) prevPhase=\(prev.phase)"
                }
            } else {
                result = "prevExit=corrupt_state curBuild=\(currentBuild)"
            }

            let bootState = JBLifecycleState(
                phase: "foreground",
                build: currentBuild,
                pid: currentPid,
                ts: now,
                bgTotalMB: 0,
                bgLockedCount: 0
            )
            writeStateLocked(bootState)
            return result
        }
    }

    func markDidEnterBackground(
        totalMB: Int,
        lockedCount: Int,
        now: TimeInterval = Date().timeIntervalSince1970
    ) {
        queue.sync {
            let state = JBLifecycleState(
                phase: "background",
                build: self.currentBuild,
                pid: self.currentPid,
                ts: now,
                bgTotalMB: totalMB,
                bgLockedCount: lockedCount
            )
            self.writeStateLocked(state)
        }
    }

    func markWillEnterForeground(now: TimeInterval = Date().timeIntervalSince1970) {
        queue.async { [weak self] in
            guard let self = self else { return }
            let state = JBLifecycleState(
                phase: "foreground",
                build: self.currentBuild,
                pid: self.currentPid,
                ts: now,
                bgTotalMB: 0,
                bgLockedCount: 0
            )
            self.writeStateLocked(state)
        }
    }

    func markWillTerminate(now: TimeInterval = Date().timeIntervalSince1970) {
        queue.sync {
            let state = JBLifecycleState(
                phase: "terminated",
                build: self.currentBuild,
                pid: self.currentPid,
                ts: now,
                bgTotalMB: 0,
                bgLockedCount: 0
            )
            self.writeStateLocked(state)
        }
    }

    func waitUntilIdle() {
        queue.sync {}
    }
}

final class JBHealthMetrics {
    static let shared = JBHealthMetrics()

    private let lock = NSLock()
    private var wcCrash: Int = 0
    private var memWarn: Int = 0
    private var navFail: Int = 0
    private var webErr: Int = 0
    private var decodeSkip: Int = 0
    private var ulTimeout: Int = 0
    private var fgStartUptime: TimeInterval

    init(initialUptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.fgStartUptime = initialUptime
    }

    func recordWebContentCrash() {
        lock.lock()
        wcCrash += 1
        lock.unlock()
    }

    func recordMemoryWarning() {
        lock.lock()
        memWarn += 1
        lock.unlock()
    }

    func recordNavFail() {
        lock.lock()
        navFail += 1
        lock.unlock()
    }

    func recordWebError() {
        lock.lock()
        webErr += 1
        lock.unlock()
    }

    func recordDecodeSkip() {
        lock.lock()
        decodeSkip += 1
        lock.unlock()
    }

    func recordULTimeout() {
        lock.lock()
        ulTimeout += 1
        lock.unlock()
    }

    func markForegroundEntered(uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lock.lock()
        fgStartUptime = uptime
        lock.unlock()
    }

    func flushSummaryLine(
        hostMB: Int,
        webTotalMB: Int,
        liveWV: Int,
        lockedLive: Int,
        isRapidBounce: Bool,
        webErrEnabled: Bool = true,
        nowUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> String? {
        lock.lock()
        let snapWcCrash = wcCrash
        let snapMemWarn = memWarn
        let snapNavFail = navFail
        let snapWebErr = webErr
        let snapDecodeSkip = decodeSkip
        let snapUlTimeout = ulTimeout
        let startUptime = fgStartUptime
        wcCrash = 0
        memWarn = 0
        navFail = 0
        webErr = 0
        decodeSkip = 0
        ulTimeout = 0
        fgStartUptime = nowUptime
        lock.unlock()

        let effectiveWebErrEvents = webErrEnabled ? snapWebErr : 0
        let totalEvents = snapWcCrash + snapMemWarn + snapNavFail + effectiveWebErrEvents + snapDecodeSkip + snapUlTimeout
        if isRapidBounce && totalEvents == 0 {
            return nil
        }
        let fgSec = max(0, Int((nowUptime - startUptime).rounded()))
        let webErrText = webErrEnabled ? "\(snapWebErr)" : "n/a"
        return "fgSec=\(fgSec) wcCrash=\(snapWcCrash) memWarn=\(snapMemWarn) navFail=\(snapNavFail) webErr=\(webErrText) decodeSkip=\(snapDecodeSkip) ulTimeout=\(snapUlTimeout) hostMB=\(hostMB) webTotalMB=\(webTotalMB) liveWV=\(liveWV) lockedLive=\(lockedLive)"
    }
}

enum JBStorageAuditor {
    private static let maxScanEntries = 2000

    private static func regularFileBytes(at path: String, fm: FileManager) -> UInt64 {
        guard let attrs = try? fm.attributesOfItem(atPath: path),
              let ftype = attrs[.type] as? FileAttributeType,
              ftype == .typeRegular,
              let size = (attrs[.size] as? NSNumber)?.uint64Value else {
            return 0
        }
        return size
    }

    private static func bytesToKB(_ bytes: UInt64) -> UInt64 {
        return bytes == 0 ? 0 : (bytes + 1023) / 1024
    }

    private static func formatMB(_ bytes: UInt64) -> String {
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), Double(bytes) / (1024.0 * 1024.0))
    }

    static func buildSummaryLine(baseDir: String, logPath: String, prevLogPath: String) -> String {
        let fm = FileManager.default
        let baseNS = baseDir as NSString
        let cfgKB = bytesToKB(regularFileBytes(at: baseNS.appendingPathComponent("config.json"), fm: fm))
        let bmKB = bytesToKB(regularFileBytes(at: baseNS.appendingPathComponent("bookmarks.json"), fm: fm))
        let histKB = bytesToKB(regularFileBytes(at: baseNS.appendingPathComponent("history.json"), fm: fm))
        let usKB = bytesToKB(regularFileBytes(at: baseNS.appendingPathComponent("userscripts.json"), fm: fm))
        let kvKB = bytesToKB(regularFileBytes(at: baseNS.appendingPathComponent("userscript_kv.json"), fm: fm))
        let logBytes = regularFileBytes(at: logPath, fm: fm) + regularFileBytes(at: prevLogPath, fm: fm)
        let logKB = bytesToKB(logBytes)

        let snapDir = baseNS.appendingPathComponent("Snapshots")
        var snapN = 0
        var snapBytes: UInt64 = 0
        if let snapItems = try? fm.contentsOfDirectory(atPath: snapDir) {
            for (idx, name) in snapItems.enumerated() {
                if idx >= maxScanEntries { break }
                let full = (snapDir as NSString).appendingPathComponent(name)
                if let attrs = try? fm.attributesOfItem(atPath: full),
                   let ftype = attrs[.type] as? FileAttributeType,
                   ftype == .typeRegular {
                    snapN += 1
                    snapBytes += (attrs[.size] as? NSNumber)?.uint64Value ?? 0
                }
            }
        }

        let httpDir = baseNS.appendingPathComponent("HTTPCache")
        var httpBytes: UInt64 = 0
        var scannedEntries = 0
        var dirStack: [String] = [httpDir]
        while let dir = dirStack.popLast(), scannedEntries < maxScanEntries {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in items {
                if scannedEntries >= maxScanEntries { break }
                scannedEntries += 1
                let full = (dir as NSString).appendingPathComponent(name)
                if let attrs = try? fm.attributesOfItem(atPath: full),
                   let ftype = attrs[.type] as? FileAttributeType {
                    if ftype == .typeDirectory {
                        dirStack.append(full)
                    } else if ftype == .typeRegular {
                        httpBytes += (attrs[.size] as? NSNumber)?.uint64Value ?? 0
                    }
                }
            }
        }

        let snapMB = formatMB(snapBytes)
        let httpMB = formatMB(httpBytes)
        return "cfgKB=\(cfgKB) bmKB=\(bmKB) histKB=\(histKB) usKB=\(usKB) kvKB=\(kvKB) snapN=\(snapN) snapMB=\(snapMB) httpMB=\(httpMB) logKB=\(logKB)"
    }
}

final class JBErrorDedupGate {
    static let shared = JBErrorDedupGate()

    private struct Entry {
        var lastEmittedAt: TimeInterval
        var suppressed: Int
    }

    private let lock = NSLock()
    private let windowSec: TimeInterval
    private let maxKeys: Int
    private var table: [String: Entry] = [:]

    init(windowSec: TimeInterval = 60.0, maxKeys: Int = 128) {
        self.windowSec = windowSec
        self.maxKeys = max(1, maxKeys)
    }

    var entryCount: Int {
        lock.lock()
        let count = table.count
        lock.unlock()
        return count
    }

    func evaluate(key: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> (emit: Bool, suppressed: Int) {
        lock.lock()
        defer { lock.unlock() }

        if var existing = table[key] {
            if now >= existing.lastEmittedAt && (now - existing.lastEmittedAt) < windowSec {
                existing.suppressed += 1
                table[key] = existing
                return (false, 0)
            }
            let priorSuppressed = existing.suppressed
            table[key] = Entry(lastEmittedAt: now, suppressed: 0)
            return (true, priorSuppressed)
        }

        if table.count >= maxKeys,
           let oldestKey = table.min(by: { $0.value.lastEmittedAt < $1.value.lastEmittedAt })?.key {
            table.removeValue(forKey: oldestKey)
        }
        table[key] = Entry(lastEmittedAt: now, suppressed: 0)
        return (true, 0)
    }
}

enum JBLogRotationPolicy {
    static let bgGuardHeadroomBytes: UInt64 = 4096

    static func reserveBytes(forTag tag: String) -> UInt64 {
        return tag == "BG" ? bgGuardHeadroomBytes : 0
    }

    static func shouldRotate(
        currentFileBytes: UInt64,
        incomingBytes: UInt64,
        tag: String,
        maxFileBytes: UInt64
    ) -> Bool {
        guard maxFileBytes > 0, currentFileBytes > 0 else { return false }
        if currentFileBytes >= maxFileBytes {
            return true
        }
        let reserve = reserveBytes(forTag: tag)
        let (withIncoming, ov1) = currentFileBytes.addingReportingOverflow(incomingBytes)
        if ov1 { return true }
        let (projected, ov2) = withIncoming.addingReportingOverflow(reserve)
        if ov2 { return true }
        return projected >= maxFileBytes
    }
}
// JB_BLACKBOX_CORE_END

extension JBLifecycleTracker {
    static let shared = JBLifecycleTracker(statePath: JBStoragePaths.lifecycleStatePath)
}

extension JBStorageAuditor {
    static func logColdStartSummaryAsync() {
        guard JBLogger.shared.currentLevel() != .off else { return }
        DispatchQueue.global(qos: .utility).async {
            let line = JBStorageAuditor.buildSummaryLine(
                baseDir: JBStoragePaths.effectiveDir(),
                logPath: JBLogger.logFilePath,
                prevLogPath: JBLogger.prevLogFilePath
            )
            JBLog("STORAGE", line)
        }
    }
}
