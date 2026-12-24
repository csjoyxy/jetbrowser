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
    private let maxFileBytes: UInt64 = 256 * 1024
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

            if let attrs = try? fm.attributesOfItem(atPath: path),
               let size = (attrs[.size] as? NSNumber)?.uint64Value,
               size >= self.maxFileBytes {
                let prev = JBLogger.prevLogFilePath
                try? fm.removeItem(atPath: prev)
                try? fm.moveItem(atPath: path, toPath: prev)
                fm.createFile(atPath: path, contents: Data(), attributes: [.posixPermissions: 0o644])
            }

            let ts = self.formatter.string(from: now)
            let cleanMsg = resolvedMessage
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ⏎ ")
            let line = "\(ts) [\(tag)] \(cleanMsg)\n"
            guard let data = line.data(using: .utf8), !data.isEmpty else { return }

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
