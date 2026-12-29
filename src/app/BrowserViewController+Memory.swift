import UIKit
import SwiftUI
import WebKit
import Security
import UniformTypeIdentifiers

// MARK: - BrowserViewController + Memory & Lockdown Governance

// JB_HOTFIX18_GATE_CORE_START
enum LosslessTrimOutcome: Equatable {
    case skippedCooldown
    case noopLockedGuard
    case executed
}

enum JBQueueStaleGate {
    enum ForegroundApplyDecision: Equatable {
        case execute
        case skipBackground
        case skipStaleGeneration
    }

    enum LockdownRefreshDecision: Equatable {
        case execute
        case skipBackground
        case skipStaleGeneration
    }

    static func shouldExecuteLockdownRefresh(queuedGen: UInt64, currentGen: UInt64) -> Bool {
        queuedGen == currentGen
    }

    static func evaluateLockdownRefresh(
        queuedGen: UInt64,
        currentGen: UInt64,
        inBackground: Bool
    ) -> LockdownRefreshDecision {
        if inBackground {
            return .skipBackground
        }
        if queuedGen != currentGen {
            return .skipStaleGeneration
        }
        return .execute
    }

    static func shouldBlockDehydrateForPopupOpener(
        allowActive: Bool,
        reason: String,
        isPopupOpener: Bool
    ) -> Bool {
        guard !allowActive, isPopupOpener else { return false }
        if reason == "manual" || reason.contains("terminated") {
            return false
        }
        return true
    }

    static func evaluateForegroundJetsamApply(
        queuedApplyGen: UInt64,
        currentApplyGen: UInt64,
        queuedBgEpoch: UInt64,
        currentBgEpoch: UInt64,
        inBackground: Bool
    ) -> ForegroundApplyDecision {
        if inBackground || queuedBgEpoch != currentBgEpoch {
            return .skipBackground
        }
        if queuedApplyGen != currentApplyGen {
            return .skipStaleGeneration
        }
        return .execute
    }

    static func hasJetsamBandChange(in output: String) -> Bool {
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("OK ") || line.hasPrefix("OVER_MEM ") else { continue }
            var beforeVal: String? = nil
            var afterVal: String? = nil
            for part in line.split(separator: " ") {
                if part.hasPrefix("before=") {
                    beforeVal = String(part.dropFirst("before=".count))
                } else if part.hasPrefix("after=") {
                    afterVal = String(part.dropFirst("after=".count))
                }
            }
            if let b = beforeVal, let a = afterVal, b != a {
                return true
            }
        }
        return false
    }

    static func classifyLosslessTrimOutcome(
        deep: Bool,
        poolGCExecuted: Bool,
        hostCacheCleaned: Bool,
        kernelTrimScheduled: Bool
    ) -> LosslessTrimOutcome {
        if deep || poolGCExecuted || hostCacheCleaned || kernelTrimScheduled {
            return .executed
        }
        return .noopLockedGuard
    }
}
// JB_HOTFIX18_GATE_CORE_END

// JB_STEP3A_GATE_CORE_START
enum JBIdleJetsamCadenceGate {
    static let intervalSec: TimeInterval = 180.0
    static let timerToleranceLeewaySec: TimeInterval = 15.0

    static func shouldRunIdleTick(
        nowUptime: TimeInterval,
        lastIdleTickUptime: TimeInterval,
        intervalSec: TimeInterval = JBIdleJetsamCadenceGate.intervalSec,
        toleranceLeewaySec: TimeInterval = JBIdleJetsamCadenceGate.timerToleranceLeewaySec
    ) -> Bool {
        if lastIdleTickUptime <= 0 {
            return true
        }
        let elapsed = nowUptime - lastIdleTickUptime
        if elapsed < 0 {
            // 防御性兜底：单调时钟异常回绕/重置时放行一次，永不永久锁死
            return true
        }
        let minEffective = max(0, intervalSec - max(0, toleranceLeewaySec))
        return elapsed >= minEffective
    }
}

enum JBProbeLogPolicy {
    static let ldmSlowThresholdMs: Int = 500
    static let bmSlowMainThresholdMs: Int = 50
    static let bmSlowBgMergeThresholdMs: Int = 5000
    static let bmSlowBgSerThresholdMs: Int = 3000
    static let jetsamStandardBatchThreshold: Int = 60
    static let jetsamStandardIntervalSec: TimeInterval = 900.0
    static let jetsamStandardIdleRanFlushThreshold: Int = 2
    static let ulStandardBatchThreshold: Int = 20
    static let ulStandardIntervalSec: TimeInterval = 1800.0

    static func shouldLogLockdownProbeAtStandard(
        cacheHit: Bool,
        ms: Int,
        rootOnlyDBs: Int,
        dropGen: Int,
        dropBg: Int
    ) -> Bool {
        !cacheHit
            || ms >= ldmSlowThresholdMs
            || rootOnlyDBs > 0
            || dropGen > 0
            || dropBg > 0
    }

    static func shouldLogBookmarkProbeAtStandard(
        revConflict: Bool,
        totalMainMs: Int,
        bgMergeMs: Int,
        bgSerMs: Int
    ) -> Bool {
        revConflict
            || totalMainMs >= bmSlowMainThresholdMs
            || bgMergeMs >= bmSlowBgMergeThresholdMs
            || bgSerMs >= bmSlowBgSerThresholdMs
    }

    static func shouldFlushJetsamProbeAtStandard(
        totalSinceFlush: Int,
        idleHit: Int,
        idleRan: Int,
        dropGen: Int,
        dropBg: Int,
        isBackgroundFlush: Bool,
        elapsedSinceLastStandardFlushSec: TimeInterval
    ) -> Bool {
        guard totalSinceFlush > 0 else { return false }
        // dropGen 为良性代际覆盖，随批次（totalSinceFlush >= 60）、退后台窗口（idleRan >= 2 / >= 900s）或异常汇总带出，计数保留不清零
        _ = dropGen
        if idleHit > 0 || dropBg > 0 {
            return true
        }
        if totalSinceFlush >= jetsamStandardBatchThreshold {
            return true
        }
        if isBackgroundFlush {
            if idleRan >= jetsamStandardIdleRanFlushThreshold {
                return true
            }
            if elapsedSinceLastStandardFlushSec < 0 || elapsedSinceLastStandardFlushSec >= jetsamStandardIntervalSec {
                return true
            }
        }
        return false
    }

    static func shouldFlushUniversalLinkProbeAtStandard(
        probes: Int,
        timeouts: Int,
        spiFalseHit: Int,
        spiUnavailHit: Int,
        isBackgroundFlush: Bool,
        elapsedSinceLastStandardFlushSec: TimeInterval
    ) -> Bool {
        guard probes > 0 else { return false }
        if timeouts > 0 || spiFalseHit > 0 || spiUnavailHit > 0 {
            return true
        }
        if probes >= ulStandardBatchThreshold {
            return true
        }
        if isBackgroundFlush
            && (elapsedSinceLastStandardFlushSec < 0 || elapsedSinceLastStandardFlushSec >= ulStandardIntervalSec) {
            return true
        }
        return false
    }
}
// JB_STEP3A_GATE_CORE_END

extension BrowserViewController {
    private func storeLockdownRefreshGen(_ gen: UInt64) {
        lockdownGenLock.lock()
        mirroredLockdownRefreshGen = gen
        lockdownGenLock.unlock()
    }

    private func snapshotLockdownRefreshGen() -> UInt64 {
        lockdownGenLock.lock()
        let gen = mirroredLockdownRefreshGen
        lockdownGenLock.unlock()
        return gen
    }

    private func recordLockdownStaleDrop() {
        lockdownGenLock.lock()
        lockdownStaleDropCount += 1
        lockdownGenLock.unlock()
    }

    private func recordLockdownBgDrop() {
        lockdownGenLock.lock()
        lockdownBgDropCount += 1
        lockdownGenLock.unlock()
    }

    private func consumeLockdownProbeCounters(
        cacheHit: Bool,
        ms: Int,
        rootOnlyDBs: Int
    ) -> (emitStandard: Bool, gen: Int, bg: Int, supHits: Int) {
        lockdownGenLock.lock()
        let curGen = lockdownStaleDropCount
        let curBg = lockdownBgDropCount
        let emitStd = JBProbeLogPolicy.shouldLogLockdownProbeAtStandard(
            cacheHit: cacheHit,
            ms: ms,
            rootOnlyDBs: rootOnlyDBs,
            dropGen: curGen,
            dropBg: curBg
        )
        if emitStd {
            let sup = lockdownSuppressedCacheHits
            lockdownStaleDropCount = 0
            lockdownBgDropCount = 0
            lockdownSuppressedCacheHits = 0
            lockdownGenLock.unlock()
            return (true, curGen, curBg, sup)
        } else {
            lockdownSuppressedCacheHits += 1
            lockdownGenLock.unlock()
            return (false, 0, 0, 0)
        }
    }

    private func cancelPendingLockdownRefreshForBackground() {
        lockdownRefreshGeneration &+= 1
        storeLockdownRefreshGen(lockdownRefreshGeneration)
        JBBridgeSetLockdownBackgroundFrozen(true)
    }

    func bumpFgApplyDispatchGen() -> UInt64 {
        fgApplyGenLock.lock()
        mirroredFgApplyDispatchGen &+= 1
        let next = mirroredFgApplyDispatchGen
        fgApplyGenLock.unlock()
        return next
    }

    func snapshotFgApplyDispatchGen() -> UInt64 {
        fgApplyGenLock.lock()
        let cur = mirroredFgApplyDispatchGen
        fgApplyGenLock.unlock()
        return cur
    }

    private func recordFgJetsamProbeDrop(background: Bool) {
        var snapshotToFlush: FgJetsamProbeCounters? = nil
        let nowUptime = ProcessInfo.processInfo.systemUptime
        fgJetsamProbeLock.lock()
        if background {
            fgJetsamProbeCounters.dropBg += 1
        } else {
            fgJetsamProbeCounters.dropGen += 1
        }
        fgJetsamProbeCounters.totalSinceFlush += 1
        let elapsed = nowUptime - lastJetsamProbeStandardFlushUptime
        if JBProbeLogPolicy.shouldFlushJetsamProbeAtStandard(
            totalSinceFlush: fgJetsamProbeCounters.totalSinceFlush,
            idleHit: fgJetsamProbeCounters.idleHit,
            idleRan: fgJetsamProbeCounters.idleRan,
            dropGen: fgJetsamProbeCounters.dropGen,
            dropBg: fgJetsamProbeCounters.dropBg,
            isBackgroundFlush: false,
            elapsedSinceLastStandardFlushSec: elapsed
        ) {
            snapshotToFlush = fgJetsamProbeCounters
            fgJetsamProbeCounters = FgJetsamProbeCounters()
            lastJetsamProbeStandardFlushUptime = nowUptime
        }
        fgJetsamProbeLock.unlock()
        if let s = snapshotToFlush {
            logFgJetsamProbeSummary(s)
        }
    }

    private func recordFgJetsamProbeExecution(reason: String, bandChanged: Bool) {
        var snapshotToFlush: FgJetsamProbeCounters? = nil
        let nowUptime = ProcessInfo.processInfo.systemUptime
        fgJetsamProbeLock.lock()
        switch reason {
        case "wave_1of1":
            fgJetsamProbeCounters.w1of1Ran += 1
            if bandChanged { fgJetsamProbeCounters.w1of1Hit += 1 }
        case "wave_1of3":
            fgJetsamProbeCounters.w1Ran += 1
            if bandChanged { fgJetsamProbeCounters.w1Hit += 1 }
        case "wave_2of3":
            fgJetsamProbeCounters.w2Ran += 1
            if bandChanged { fgJetsamProbeCounters.w2Hit += 1 }
        case "wave_3of3":
            fgJetsamProbeCounters.w3Ran += 1
            if bandChanged { fgJetsamProbeCounters.w3Hit += 1 }
        case "idle_tick":
            fgJetsamProbeCounters.idleRan += 1
            if bandChanged { fgJetsamProbeCounters.idleHit += 1 }
        default:
            fgJetsamProbeCounters.otherRan += 1
            if bandChanged { fgJetsamProbeCounters.otherHit += 1 }
        }
        fgJetsamProbeCounters.totalSinceFlush += 1
        let elapsed = nowUptime - lastJetsamProbeStandardFlushUptime
        if JBProbeLogPolicy.shouldFlushJetsamProbeAtStandard(
            totalSinceFlush: fgJetsamProbeCounters.totalSinceFlush,
            idleHit: fgJetsamProbeCounters.idleHit,
            idleRan: fgJetsamProbeCounters.idleRan,
            dropGen: fgJetsamProbeCounters.dropGen,
            dropBg: fgJetsamProbeCounters.dropBg,
            isBackgroundFlush: false,
            elapsedSinceLastStandardFlushSec: elapsed
        ) {
            snapshotToFlush = fgJetsamProbeCounters
            fgJetsamProbeCounters = FgJetsamProbeCounters()
            lastJetsamProbeStandardFlushUptime = nowUptime
        }
        fgJetsamProbeLock.unlock()
        if let s = snapshotToFlush {
            logFgJetsamProbeSummary(s)
        }
    }

    func flushFgJetsamProbeSummaryIfNeeded(isBackground: Bool = false) {
        var standardSnapshot: FgJetsamProbeCounters? = nil
        var verboseAccSnapshot: FgJetsamProbeCounters? = nil
        let nowUptime = ProcessInfo.processInfo.systemUptime
        fgJetsamProbeLock.lock()
        if fgJetsamProbeCounters.totalSinceFlush > 0 {
            let elapsed = nowUptime - lastJetsamProbeStandardFlushUptime
            if JBProbeLogPolicy.shouldFlushJetsamProbeAtStandard(
                totalSinceFlush: fgJetsamProbeCounters.totalSinceFlush,
                idleHit: fgJetsamProbeCounters.idleHit,
                idleRan: fgJetsamProbeCounters.idleRan,
                dropGen: fgJetsamProbeCounters.dropGen,
                dropBg: fgJetsamProbeCounters.dropBg,
                isBackgroundFlush: isBackground,
                elapsedSinceLastStandardFlushSec: elapsed
            ) {
                standardSnapshot = fgJetsamProbeCounters
                fgJetsamProbeCounters = FgJetsamProbeCounters()
                lastJetsamProbeStandardFlushUptime = nowUptime
            } else if isBackground {
                verboseAccSnapshot = fgJetsamProbeCounters
            }
        }
        fgJetsamProbeLock.unlock()
        if let s = standardSnapshot {
            logFgJetsamProbeSummary(s, verboseAccumulated: false)
        } else if let s = verboseAccSnapshot {
            logFgJetsamProbeSummary(s, verboseAccumulated: true)
        }
    }

    private func logFgJetsamProbeSummary(_ s: FgJetsamProbeCounters, verboseAccumulated: Bool = false) {
        let line = "w1of1=\(s.w1of1Hit)/\(s.w1of1Ran) w1=\(s.w1Hit)/\(s.w1Ran) w2=\(s.w2Hit)/\(s.w2Ran) w3=\(s.w3Hit)/\(s.w3Ran) idle=\(s.idleHit)/\(s.idleRan) dropGen=\(s.dropGen) dropBg=\(s.dropBg)"
        if verboseAccumulated {
            JBLogVerbose("PROBE-JETSAM", "acc \(line)")
        } else {
            JBLog("PROBE-JETSAM", line)
        }
    }

    func flushUniversalLinkProbeSummaryIfNeeded(isBackground: Bool = false) {
        let c = ulProbeCounters
        guard c.probes > 0 else { return }
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let elapsed = nowUptime - lastULProbeStandardFlushUptime
        let shouldEmitStandard = JBProbeLogPolicy.shouldFlushUniversalLinkProbeAtStandard(
            probes: c.probes,
            timeouts: c.timeouts,
            spiFalseHit: c.spiFalseHit,
            spiUnavailHit: c.spiUnavailHit,
            isBackgroundFlush: isBackground,
            elapsedSinceLastStandardFlushSec: elapsed
        )
        let avgMs = c.probes > 0 ? (c.sumMs / c.probes) : 0
        let body = "probes=\(c.probes) hits=\(c.hits) misses=\(c.misses) timeouts=\(c.timeouts) spiFalseHit=\(c.spiFalseHit) spiUnavailHit=\(c.spiUnavailHit) avgMs=\(avgMs) maxMs=\(c.maxMs)"
        if shouldEmitStandard {
            ulProbeCounters = ULProbeCounters()
            lastULProbeStandardFlushUptime = nowUptime
            JBLog("PROBE-UL", body)
        } else if isBackground {
            JBLogVerbose("PROBE-UL", "acc \(body)")
        }
    }
    private func rebuildMergedLockdownDomains() {
        var merged = cachedSystemLockdownDomains
        for dom in config.effectiveCustomWhitelist {
            let norm = JBLockdownPolicy.normalizeDomainEntry(dom)
            if !norm.isEmpty {
                merged.insert(norm)
            }
        }
        lockdownWhitelistedDomains = merged
    }

    func syncGlobalLockdownPolicy(refreshSystemDomains: Bool = true, forceRefresh: Bool = false) {
        let mode = JBLockdownPolicy.bridgeOverrideMode(for: config.lockdownGlobalPolicy)
        let exempt = JBBridgeSyncProcessLockdownState(mode)
        rebuildMergedLockdownDomains()

        guard refreshSystemDomains else {
            let summary = "Global policy=\(config.lockdownGlobalPolicy) sys=\(systemLockdownEnabled) appBypass=\(lockdownAppBypassIgnored) syncedSites=\(lockdownWhitelistedDomains.count) processExempt=\(exempt)"
            if lastLoggedLockdownSignature != summary {
                lastLoggedLockdownSignature = summary
                JBLog("LOCKDOWN", summary)
            }
            return
        }

        if isInBackgroundFreeze {
            lockdownRefreshGeneration &+= 1
            storeLockdownRefreshGen(lockdownRefreshGeneration)
            if forceRefresh {
                JBBridgeInvalidateLockdownWhitelistCache()
            }
            recordLockdownBgDrop()
            return
        }

        lockdownRefreshGeneration &+= 1
        let gen = lockdownRefreshGeneration
        storeLockdownRefreshGen(gen)
        let policySnapshot = config.lockdownGlobalPolicy

        BrowserViewController.lockdownIOQueue.async { [weak self] in
            guard let self = self else { return }
            let preDecision = JBQueueStaleGate.evaluateLockdownRefresh(
                queuedGen: gen,
                currentGen: self.snapshotLockdownRefreshGen(),
                inBackground: self.snapshotBackgroundStateMirror().inBackground
            )
            switch preDecision {
            case .execute:
                break
            case .skipBackground:
                if forceRefresh {
                    JBBridgeInvalidateLockdownWhitelistCache()
                }
                self.recordLockdownBgDrop()
                return
            case .skipStaleGeneration:
                if forceRefresh {
                    JBBridgeInvalidateLockdownWhitelistCache()
                }
                self.recordLockdownStaleDrop()
                return
            }
            let sysEnabled = JBBridgeIsSystemLockdownModeEnabled()
            let bypassIgnored = JBBridgeIsLockdownBypassIgnored()
            let ldmStats = JBBridgeLoadLockdownWhitelistedDomainsWithOptions(forceRefresh)
            let cancelled = (ldmStats["cancelled"] as? NSNumber)?.boolValue ?? false
            let postBg = self.snapshotBackgroundStateMirror().inBackground
            let postGen = self.snapshotLockdownRefreshGen()
            if cancelled || postBg || postGen != gen {
                if forceRefresh && !cancelled {
                    JBBridgeInvalidateLockdownWhitelistCache()
                }
                if cancelled || postBg {
                    self.recordLockdownBgDrop()
                } else {
                    self.recordLockdownStaleDrop()
                }
                return
            }
            let syncedDomains = (ldmStats["domains"] as? [String]) ?? []
            let directDBs = (ldmStats["directDBs"] as? NSNumber)?.intValue ?? 0
            let stagedDBs = (ldmStats["stagedDBs"] as? NSNumber)?.intValue ?? 0
            let rootOnlyDBs = (ldmStats["rootOnlyDBs"] as? NSNumber)?.intValue ?? 0
            let rootOnlyDomains = (ldmStats["rootOnlyDomains"] as? NSNumber)?.intValue ?? 0
            let ldmMs = (ldmStats["ms"] as? NSNumber)?.intValue ?? 0
            let cacheHit = (ldmStats["cacheHit"] as? NSNumber)?.boolValue ?? false
            let reason = (ldmStats["reason"] as? String) ?? "unknown"
            let ageSec = (ldmStats["ageSec"] as? NSNumber)?.intValue ?? 0
            let cleanedSys = Set(syncedDomains.map { $0.lowercased() }.filter { !$0.isEmpty })
            if !cacheHit {
                UserDefaults.standard.set(cleanedSys.sorted(), forKey: BrowserViewController.cachedSystemLockdownDomainsKey)
            }
            let ldmRes = self.consumeLockdownProbeCounters(
                cacheHit: cacheHit,
                ms: ldmMs,
                rootOnlyDBs: rootOnlyDBs
            )
            if ldmRes.emitStandard {
                JBLog(
                    "PROBE-LDM",
                    "cache=\(cacheHit ? "hit" : "miss") reason=\(reason) ageSec=\(ageSec) directDBs=\(directDBs) stagedDBs=\(stagedDBs) rootOnlyDBs=\(rootOnlyDBs) rootOnlyDomains=\(rootOnlyDomains) total=\(cleanedSys.count) ms=\(ldmMs) dropGen=\(ldmRes.gen) dropBg=\(ldmRes.bg) supHits=\(ldmRes.supHits)"
                )
            } else {
                JBLogVerbose(
                    "PROBE-LDM",
                    "cache=\(cacheHit ? "hit" : "miss") reason=\(reason) ageSec=\(ageSec) directDBs=\(directDBs) stagedDBs=\(stagedDBs) rootOnlyDBs=\(rootOnlyDBs) rootOnlyDomains=\(rootOnlyDomains) total=\(cleanedSys.count) ms=\(ldmMs) dropGen=0 dropBg=0"
                )
            }

            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.lockdownRefreshGeneration == gen else { return }
                self.systemLockdownEnabled = sysEnabled
                self.lockdownAppBypassIgnored = bypassIgnored
                self.cachedSystemLockdownDomains = cleanedSys
                self.rebuildMergedLockdownDomains()
                let summary = "Global policy=\(policySnapshot) sys=\(sysEnabled) appBypass=\(bypassIgnored) syncedSites=\(self.lockdownWhitelistedDomains.count) processExempt=\(exempt)"
                if self.lastLoggedLockdownSignature != summary {
                    self.lastLoggedLockdownSignature = summary
                    JBLog("LOCKDOWN", summary)
                }
                self.refreshAddressBarState()
            }
        }
    }

    func shouldEnforceLockdown(forURL urlString: String?) -> Bool {
        let host = JBURLHelper.hostKey(urlString)
        let siteLockdown = config.siteOverrides[host]?.lockdownMode ?? JBLockdownPolicy.inherit
        if siteLockdown == JBLockdownPolicy.enforce {
            return true
        }
        if siteLockdown == JBLockdownPolicy.exempt {
            return false
        }

        let globalPolicy = JBLockdownPolicy.normalizeGlobal(config.lockdownGlobalPolicy)
        switch globalPolicy {
        case JBLockdownPolicy.enforce:
            return true
        case JBLockdownPolicy.exempt:
            return false
        default:
            // Default all sites to Lockdown Mode ON unless explicitly whitelisted (PerSitePreferences.db or JetBrowser custom whitelist)
            if JBLockdownPolicy.isHostWhitelisted(host, in: lockdownWhitelistedDomains) {
                return false
            }
            return true
        }
    }

    func toggleDomainLockdownWhitelist(host: String, currentlyLocked: Bool) {
        let clean = JBLockdownPolicy.normalizeDomainEntry(host)
        let rawHost = JBURLHelper.hostKey(host)
        let target = clean.isEmpty ? rawHost : clean
        guard !target.isEmpty else { return }

        let willWhitelist = currentlyLocked

        var custom = Set(config.effectiveCustomWhitelist.map { JBLockdownPolicy.normalizeDomainEntry($0) }.filter { !$0.isEmpty })
        if willWhitelist {
            custom.insert(target)
            cachedSystemLockdownDomains.insert(target)
        } else {
            custom.remove(target)
            cachedSystemLockdownDomains.remove(target)
            cachedSystemLockdownDomains.remove("www." + target)
            if !rawHost.isEmpty {
                custom.remove(rawHost)
                cachedSystemLockdownDomains.remove(rawHost)
                cachedSystemLockdownDomains.remove("www." + rawHost)
            }
        }
        config.customLockdownWhitelist = Array(custom).sorted()

        for key in Set([target, rawHost].filter { !$0.isEmpty }) {
            var ov = config.siteOverrides[key] ?? SitePolicyOverride()
            if willWhitelist {
                if ov.lockdownMode == JBLockdownPolicy.enforce {
                    ov.lockdownMode = JBLockdownPolicy.inherit
                }
            } else if ov.lockdownMode == JBLockdownPolicy.exempt {
                ov.lockdownMode = JBLockdownPolicy.inherit
            }
            config.siteOverrides[key] = ov.isDefault ? nil : ov
        }
        config.save()
        syncGlobalLockdownPolicy(refreshSystemDomains: false)

        if !willWhitelist {
            let checkHost = rawHost.isEmpty ? target : rawHost
            if JBLockdownPolicy.isHostWhitelisted(checkHost, in: lockdownWhitelistedDomains) || config.lockdownGlobalPolicy == JBLockdownPolicy.exempt {
                var ov = config.siteOverrides[checkHost] ?? SitePolicyOverride()
                ov.lockdownMode = JBLockdownPolicy.enforce
                config.siteOverrides[checkHost] = ov.isDefault ? nil : ov
                config.save()
            }
        }

        if let cur = currentTab, let wv = webViews[cur.id] {
            let nowLocked = shouldEnforceLockdown(forURL: cur.urlString)
            JBBridgeApplyWebpageLockdownPreference(wv.configuration.defaultWebpagePreferences, nowLocked)
            wv.reload()
        }
        refreshAddressBarState()

        let msg = willWhitelist
            ? "已将 \(target) 加入例外白名单（JIT 满血放行）"
            : "已将 \(target) 移出白名单（恢复默认锁定模式防护）"
        JBToastBanner.show(
            in: view,
            message: msg,
            symbol: willWhitelist ? "bolt.shield.fill" : "lock.shield.fill",
            tint: willWhitelist ? .systemGreen : .systemOrange
        )

        BrowserViewController.lockdownIOQueue.async { [weak self] in
            let dbOK = JBBridgeSetDomainLockdownWhitelisted(target, willWhitelist)
            if !willWhitelist && !rawHost.isEmpty && rawHost != target {
                _ = JBBridgeSetDomainLockdownWhitelisted(rawHost, false)
            }
            JBLogVerbose("LOCKDOWN", "Async PerSitePreferences sync domain=\(target) whitelisted=\(willWhitelist) ok=\(dbOK)")
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if !willWhitelist && !dbOK {
                    let checkHost = rawHost.isEmpty ? target : rawHost
                    var ov = self.config.siteOverrides[checkHost] ?? SitePolicyOverride()
                    ov.lockdownMode = JBLockdownPolicy.enforce
                    self.config.siteOverrides[checkHost] = ov.isDefault ? nil : ov
                    self.config.save()
                }
                self.syncGlobalLockdownPolicy(refreshSystemDomains: true, forceRefresh: true)
            }
        }
    }

    // MARK: - Module 6: Lossless Tab Dehydration, Memory Warning LRU & 0%-Power Jetsam Guard

    func captureSnapshotForTab(
        id: String,
        maxFreshAge: TimeInterval = 2.5,
        completion: (() -> Void)? = nil
    ) {
        guard let wv = webViews[id],
              let tab = config.tabs.first(where: { $0.id == id }),
              !tab.isStartPage,
              !(tab.isIncognitoSpace && config.isIncognitoThumbnailPrivacyEnabled),
              wv.bounds.width > 20,
              wv.bounds.height > 20 else {
            completion?()
            return
        }
        let isIncog = tab.isIncognitoSpace
        let contentKey = snapshotContentKey(forTabId: id, webView: wv)
        if TabSnapshotStore.shared.shouldSkipCapture(
            forTabId: id,
            isIncognito: isIncog,
            contentKey: contentKey,
            maxAge: maxFreshAge
        ) {
            completion?()
            return
        }
        guard let token = TabSnapshotStore.shared.beginCaptureToken(
            forTabId: id,
            isIncognito: isIncog,
            contentKey: contentKey
        ) else {
            completion?()
            return
        }
        let startLoadGen = tabLoadGeneration[id] ?? 0
        let snapCfg = WKSnapshotConfiguration()
        snapCfg.afterScreenUpdates = false
        snapCfg.snapshotWidth = NSNumber(
            value: JBSnapshotGeometry.wkSnapshotWidthPoints(
                viewWidthPoints: Double(wv.bounds.width),
                screenScale: Double(UIScreen.main.scale)
            )
        )
        wv.takeSnapshot(with: snapCfg) { [weak self, weak wv] image, _ in
            defer {
                TabSnapshotStore.shared.finishCaptureToken(token)
                completion?()
            }
            guard let self = self,
                  let wv = wv,
                  let img = image else {
                return
            }
            guard self.webViews[id] === wv,
                  (self.tabLoadGeneration[id] ?? 0) == startLoadGen else {
                return
            }
            guard !(isIncog && self.config.isIncognitoThumbnailPrivacyEnabled) else {
                return
            }
            if isIncog {
                guard self.config.tabs.contains(where: { $0.id == id && $0.isIncognitoSpace }) else {
                    return
                }
            }
            TabSnapshotStore.shared.store(
                image: img,
                forTabId: id,
                isIncognito: isIncog,
                contentKey: contentKey,
                expectedToken: token
            )
        }
    }

    func captureScrollRatio(for wv: WKWebView) -> Double {
        let sv = wv.scrollView
        let scrollable = sv.contentSize.height - sv.bounds.height
        guard scrollable > 20 else { return 0 }
        return min(1.0, max(0.0, Double(sv.contentOffset.y / scrollable)))
    }

    func captureCurrentTabScrollRatio() {
        guard let idx = currentTabIndex,
              let wv = webViews[config.tabs[idx].id] else { return }
        config.tabs[idx].scrollYRatio = captureScrollRatio(for: wv)
    }

    private func dehydrateTabInternal(
        id: String,
        reason: String,
        allowActive: Bool,
        deferSave: Bool,
        deferRenderActive: Bool,
        collectedVictimPIDs: inout [NSNumber]
    ) -> Bool {
        if !allowActive && id == currentTab?.id {
            return false
        }
        if JBQueueStaleGate.shouldBlockDehydrateForPopupOpener(
            allowActive: allowActive,
            reason: reason,
            isPopupOpener: popupOpenerTabIds.values.contains(id)
        ) {
            return false
        }
        guard let idx = config.tabs.firstIndex(where: { $0.id == id }),
              !config.tabs[idx].isStartPage,
              let wv = webViews[id] else {
            return false
        }
        if wv.window != nil
            && wv.bounds.width > 20
            && wv.bounds.height > 20
            && UIApplication.shared.applicationState == .active
            && !reason.contains("terminated")
            && !(config.tabs[idx].isIncognitoSpace && config.isIncognitoThumbnailPrivacyEnabled) {
            let contentKey = snapshotContentKey(forTabId: id, webView: wv)
            if !TabSnapshotStore.shared.hasFreshSnapshot(
                forTabId: id,
                isIncognito: config.tabs[idx].isIncognitoSpace,
                contentKey: contentKey,
                maxAge: 2.5
            ), let snap = TabSnapshotStore.captureDownsampledImage(from: wv) {
                TabSnapshotStore.shared.store(
                    image: snap,
                    forTabId: id,
                    isIncognito: config.tabs[idx].isIncognitoSpace,
                    contentKey: contentKey
                )
            }
        }
        if !downloadOnlyTabIds.contains(id) {
            let liveURL = JBURLHelper.sanitizePersistedURL(wv.url?.absoluteString)
            if !liveURL.isEmpty {
                config.tabs[idx].urlString = liveURL
            }
            if let liveTitle = wv.title?.trimmingCharacters(in: .whitespacesAndNewlines), !liveTitle.isEmpty {
                config.tabs[idx].title = liveTitle
            }
        }
        config.tabs[idx].scrollYRatio = captureScrollRatio(for: wv)
        config.tabs[idx].isHibernated = true
        let victims = destroyWebViewCollectingVictims(forTabId: id, flushPool: false)
        collectedVictimPIDs.append(contentsOf: victims)
        if !deferSave {
            config.save()
        }
        if !deferRenderActive && id == currentTab?.id {
            renderActiveTab(keepHibernatedStandby: true)
        }
        JBLog(
            "MEMORY",
            "Dehydrated tab '\(logSafeTitle(config.tabs[idx].title, isIncognito: config.tabs[idx].isIncognitoSpace))' reason=\(reason) victims=\(victims.count) yRatio=\(String(format: "%.2f", config.tabs[idx].scrollYRatio))"
        )
        return true
    }

    @discardableResult
    func dehydrateTab(id: String, reason: String, allowActive: Bool = false) -> Bool {
        var victimPIDs: [NSNumber] = []
        let ok = dehydrateTabInternal(
            id: id,
            reason: reason,
            allowActive: allowActive,
            deferSave: false,
            deferRenderActive: false,
            collectedVictimPIDs: &victimPIDs
        )
        if ok {
            reapVictimPIDsAsync(victimPIDs)
        }
        return ok
    }

    func forceDehydrateCurrentTab() {
        guard let cur = currentTab else { return }
        if cur.isStartPage {
            JBToastBanner.show(in: view, message: "当前为起始页，本就处于 0 MB 零内存状态", symbol: "moon.zzz")
            return
        }
        if webViews[cur.id] == nil && cur.isHibernated {
            JBToastBanner.show(in: view, message: "当前标签页已处于脱水待机（0 MB）", symbol: "moon.zzz.fill", tint: .systemOrange)
            return
        }
        let title = cur.displayTitle
        let ok = dehydrateTab(id: cur.id, reason: "manual_force_active", allowActive: true)
        JBBridgeReleaseHostMemory()
        if ok {
            JBToastBanner.show(
                in: view,
                message: "已强制脱水「\(title)」并回收 WebContent（0 MB 待机）",
                symbol: "moon.zzz.fill",
                tint: .systemOrange
            )
        }
    }

    @discardableResult
    func dehydrateAllBackgroundTabs(includePinned: Bool) -> Int {
        let activeId = currentTab?.id
        var count = 0
        var hasKeptLocked = false
        var victimPIDs: [NSNumber] = []
        let snapshotTabs = config.tabs
        for tab in snapshotTabs {
            if tab.id == activeId { continue }
            if tab.isPinned && !includePinned { continue }
            if tab.keepAliveLocked {
                if webViews[tab.id] != nil { hasKeptLocked = true }
                continue
            }
            if dehydrateTabInternal(
                id: tab.id,
                reason: "manual_or_batch",
                allowActive: false,
                deferSave: true,
                deferRenderActive: true,
                collectedVictimPIDs: &victimPIDs
            ) {
                count += 1
            }
        }
        if count > 0 {
            config.save()
        }
        reapVictimPIDsAsync(victimPIDs)
        JBBridgeReleaseHostMemory()
        if hasKeptLocked {
            JBBridgeReleaseMallocPressure()
        }
        return count
    }

    @discardableResult
    func dehydrateAllTabsIncludingActive() -> Int {
        var count = 0
        var hasKeptLocked = false
        var victimPIDs: [NSNumber] = []
        let snapshotTabs = config.tabs
        for tab in snapshotTabs {
            if tab.keepAliveLocked {
                if webViews[tab.id] != nil { hasKeptLocked = true }
                continue
            }
            if dehydrateTabInternal(
                id: tab.id,
                reason: "manual_force_all",
                allowActive: true,
                deferSave: true,
                deferRenderActive: true,
                collectedVictimPIDs: &victimPIDs
            ) {
                count += 1
            }
        }
        if count > 0 {
            config.save()
        }
        reapVictimPIDsAsync(victimPIDs)
        JBBridgeReleaseHostMemory()
        if hasKeptLocked {
            JBBridgeReleaseMallocPressure()
        }
        TabSnapshotStore.shared.purgeMemoryCache()
        renderActiveTab(keepHibernatedStandby: true)
        refreshAddressBarState()
        return count
    }

    func startForegroundIdleTimer() {
        idleDehydrateTimer?.invalidate()
        lastIdleJetsamTickUptime = ProcessInfo.processInfo.systemUptime
        let t = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            self?.checkIdleTabsForDehydration()
        }
        t.tolerance = 12.0
        idleDehydrateTimer = t
    }

    private func checkIdleTabsForDehydration() {
        let now = Date().timeIntervalSince1970
        let activeId = currentTab?.id
        var dehydratedAny = false
        var victimPIDs: [NSNumber] = []

        let mins = config.idleDehydrateMinutes
        if mins > 0 {
            let threshold = TimeInterval(mins * 60)
            let snapshotTabs = config.tabs
            for tab in snapshotTabs {
                if tab.id == activeId || tab.isPinned || tab.keepAliveLocked || tab.isStartPage { continue }
                if webViews[tab.id] != nil && (now - tab.lastActiveAt) >= threshold {
                    if dehydrateTabInternal(
                        id: tab.id,
                        reason: "idle_\(mins)m",
                        allowActive: false,
                        deferSave: true,
                        deferRenderActive: true,
                        collectedVictimPIDs: &victimPIDs
                    ) {
                        dehydratedAny = true
                    }
                }
            }
        }

        // Proactive 4GB RAM background-tab cap guard (reuses 60s timer; avoid trimming while active)
        if UIApplication.shared.applicationState == .active && !webViews.isEmpty {
            defer {
                if hasOffscreenLiveLockedTabs() {
                    let nowUptime = ProcessInfo.processInfo.systemUptime
                    if JBIdleJetsamCadenceGate.shouldRunIdleTick(
                        nowUptime: nowUptime,
                        lastIdleTickUptime: lastIdleJetsamTickUptime
                    ) {
                        if runForegroundJetsamApply(reason: "idle_tick") {
                            lastIdleJetsamTickUptime = nowUptime
                        }
                    }
                }
            }
            let softCap = max(450, config.maxWebContentMB)
            let bgOffenders: [(tab: TabItem, mb: Int)] = config.tabs
                .filter { $0.id != activeId && !$0.isPinned && !$0.keepAliveLocked && !$0.isStartPage && webViews[$0.id] != nil }
                .map { ($0, webContentFootprintMB(forTabId: $0.id)) }
                .filter { $0.mb > softCap }
                .sorted { $0.mb > $1.mb }

            for item in bgOffenders {
                if dehydrateTabInternal(
                    id: item.tab.id,
                    reason: "proactive_mem_\(item.mb)m",
                    allowActive: false,
                    deferSave: true,
                    deferRenderActive: true,
                    collectedVictimPIDs: &victimPIDs
                ) {
                    dehydratedAny = true
                }
            }

            if dehydratedAny {
                config.save()
                reapVictimPIDsAsync(victimPIDs)
                JBBridgeReleaseHostMemory()
            }

            // Route A Step 2: Total-pressure LRU & 7-minute idle single-tab BFCache trim (strictly excludes keepAliveLocked)
            runOffscreenBFCacheGovernanceIfNeeded(now: now, activeId: activeId)

            // Proactive foreground-idle high-water gentle trim (active state only; never wakes background processes)
            if activeId != nil,
               let activeWV = currentWebView {
                let activePID = JBBridgeWebViewContentPID(activeWV)
                let activeWebMB = activePID > 0 ? max(0, JBBridgeProcessFootprintMB(activePID)) : 0
                let highWaterMB = foregroundHighWaterThresholdMB()
                if activePID > 0,
                   activeWebMB >= highWaterMB,
                   !activeWV.isLoading,
                   (now - lastUserTouchTime) >= 20.0,
                   (now - lastAutoHighWaterTrimAt) >= autoHighWaterTrimCooldown {
                    triggerAutoGentleTrimWithVerify(reason: "fg_high_water", targetPID: activePID, beforeFP: activeWebMB)
                }
            }
            return
        }

        if dehydratedAny {
            config.save()
            reapVictimPIDsAsync(victimPIDs)
            JBBridgeReleaseHostMemory()
        }
    }

    private static let jetsamCtlQueue = DispatchQueue(label: "com.lili.jetbrowser.jetsam.ctl", qos: .utility)
    private static var foregroundJetsamWaveGen: UInt64 = 0

    func collectActivePIDSpecs(includeCurrentTab: Bool = true) -> [String] {
        var specs: [String] = ["\(getpid()):\(config.targetJetsamBand)"]
        var seen: Set<pid_t> = [getpid()]
        if includeCurrentTab, let wv = currentWebView {
            for p in [
                JBBridgeWebViewContentPID(wv),
                JBBridgeWebViewNetworkingPID(wv),
                JBBridgeWebViewGPUPID(wv)
            ] where p > 0 && seen.insert(p).inserted {
                specs.append("\(p):\(config.targetJetsamBand)")
            }
        }
        for tab in config.tabs where tab.keepAliveLocked {
            guard let wv = webViews[tab.id] else { continue }
            for p in [
                JBBridgeWebViewContentPID(wv),
                JBBridgeWebViewNetworkingPID(wv),
                JBBridgeWebViewGPUPID(wv)
            ] where p > 0 && seen.insert(p).inserted {
                specs.append("\(p):\(config.targetJetsamBand)")
            }
        }
        return specs
    }

    private func collectLockedProtectedPIDSet() -> Set<pid_t> {
        guard hasLiveBackgroundLockedTabs() else { return [] }
        var protected: Set<pid_t> = [getpid()]
        for tab in config.tabs where tab.keepAliveLocked {
            guard let wv = webViews[tab.id] else { continue }
            for p in [
                JBBridgeWebViewContentPID(wv),
                JBBridgeWebViewNetworkingPID(wv),
                JBBridgeWebViewGPUPID(wv)
            ] where p > 0 {
                protected.insert(p)
            }
        }
        return protected
    }

    func hasLiveBackgroundLockedTabs() -> Bool {
        return config.tabs.contains { $0.keepAliveLocked && webViews[$0.id] != nil }
    }

    func syncBackgroundStateMirror() {
        bgStateLock.lock()
        mirroredBgEpoch = UInt64(bgEpochCounter)
        mirroredInBackground = isInBackgroundFreeze
        bgStateLock.unlock()
    }

    func snapshotBackgroundStateMirror() -> (bgEpoch: UInt64, inBackground: Bool) {
        bgStateLock.lock()
        let snap = (bgEpoch: mirroredBgEpoch, inBackground: mirroredInBackground)
        bgStateLock.unlock()
        return snap
    }

    func hasOffscreenLiveLockedTabs() -> Bool {
        let activeId = currentTab?.id
        return config.tabs.contains { $0.id != activeId && $0.keepAliveLocked && webViews[$0.id] != nil }
    }

    func collectOffscreenLockedContentPIDs() -> Set<pid_t> {
        let activeId = currentTab?.id
        var lockedPIDs: Set<pid_t> = []
        for tab in config.tabs where tab.id != activeId && tab.keepAliveLocked {
            guard let wv = webViews[tab.id] else { continue }
            let pid = JBBridgeWebViewContentPID(wv)
            if pid > 0 {
                lockedPIDs.insert(pid)
            }
        }
        return lockedPIDs
    }

    func trimmableWebViewsExcludingOffscreenLocked() -> (targets: [WKWebView], skippedLockedCount: Int, hasOffscreenLocked: Bool) {
        let activeId = currentTab?.id
        let activeWV = currentWebView
        let offscreenLockedPIDs = collectOffscreenLockedContentPIDs()
        let hasOffscreenLocked = hasOffscreenLiveLockedTabs()

        var tabById: [String: TabItem] = [:]
        for tab in config.tabs {
            tabById[tab.id] = tab
        }

        var targets: [WKWebView] = []
        var skippedLockedCount = 0
        for (tid, wv) in webViews {
            if tid == activeId || wv === activeWV {
                targets.append(wv)
                continue
            }
            if tabById[tid]?.keepAliveLocked == true {
                skippedLockedCount += 1
                continue
            }
            let cpid = JBBridgeWebViewContentPID(wv)
            if cpid > 0 && offscreenLockedPIDs.contains(cpid) {
                skippedLockedCount += 1
                continue
            }
            targets.append(wv)
        }
        return (targets, skippedLockedCount, hasOffscreenLocked || skippedLockedCount > 0)
    }

    private static func hasInterestingJetsamChange(in output: String, rc: Int32) -> Bool {
        if rc != 0 { return true }
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("OVER_MEM") || line.hasPrefix("ERR") || line.hasPrefix("GONE") {
                return true
            }
            if line.hasPrefix("OK ") {
                let parts = line.split(separator: " ")
                var beforeVal: String? = nil
                var afterVal: String? = nil
                for p in parts {
                    if p.hasPrefix("before=") {
                        beforeVal = String(p.dropFirst("before=".count))
                    } else if p.hasPrefix("after=") {
                        afterVal = String(p.dropFirst("after=".count))
                    }
                }
                if let b = beforeVal, let a = afterVal, b != a {
                    return true
                }
            }
        }
        return false
    }

    @discardableResult
    private func runForegroundJetsamApply(reason: String) -> Bool {
        let globalGuard = config.jetsamBgGuardEnabled
        let hasLocked = hasLiveBackgroundLockedTabs()
        guard UIApplication.shared.applicationState != .background,
              globalGuard || hasLocked else {
            return false
        }
        let band = config.targetJetsamBand
        let maxMB = config.maxWebContentMB
        let specs = collectActivePIDSpecs(includeCurrentTab: globalGuard)
        guard !specs.isEmpty else { return false }

        let now = Date().timeIntervalSince1970
        if reason == "idle_tick" && (now - lastForegroundJetsamApplyAt) < 15.0 {
            return false
        }
        if specs == lastForegroundJetsamPIDSpecs && (now - lastForegroundJetsamApplyAt) < 1.2 {
            return false
        }
        lastForegroundJetsamApplyAt = now
        lastForegroundJetsamPIDSpecs = specs

        let modeLabel = globalGuard ? "global" : "locked_only"
        let myApplyGen = bumpFgApplyDispatchGen()
        let startBgSnap = snapshotBackgroundStateMirror()
        BrowserViewController.jetsamCtlQueue.async { [weak self] in
            guard let self = self else { return }
            let curBgSnap = self.snapshotBackgroundStateMirror()
            let decision = JBQueueStaleGate.evaluateForegroundJetsamApply(
                queuedApplyGen: myApplyGen,
                currentApplyGen: self.snapshotFgApplyDispatchGen(),
                queuedBgEpoch: startBgSnap.bgEpoch,
                currentBgEpoch: curBgSnap.bgEpoch,
                inBackground: curBgSnap.inBackground
            )
            switch decision {
            case .skipBackground:
                self.recordFgJetsamProbeDrop(background: true)
                return
            case .skipStaleGeneration:
                self.recordFgJetsamProbeDrop(background: false)
                return
            case .execute:
                break
            }
            var args = ["--apply", "\(band)", "\(maxMB)"]
            args.append(contentsOf: specs)
            var rc: Int32 = -1
            let out = JBBridgeRunJetBrowserCtl(args, &rc)
            let bandChanged = JBQueueStaleGate.hasJetsamBandChange(in: out)
            self.recordFgJetsamProbeExecution(reason: reason, bandChanged: bandChanged)
            let suppressUnchangedLog = (reason == "idle_tick" || reason == "wave_2of3" || reason == "wave_3of3")
            let shouldLog = !suppressUnchangedLog || BrowserViewController.hasInterestingJetsamChange(in: out, rc: rc)
            if shouldLog {
                let compact = out
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " | ")
                JBLogVerbose(
                    "JETSAM",
                    "fg --apply reason=\(reason) mode=\(modeLabel) band=\(band) maxMB=\(maxMB) rc=\(rc) \(compact.isEmpty ? "(empty)" : compact)"
                )
            }
        }
        return true
    }

    func applyForegroundJetsamProtectionSoon(singleWaveOnly: Bool = false) {
        let globalGuard = config.jetsamBgGuardEnabled
        let hasLocked = hasLiveBackgroundLockedTabs()
        guard globalGuard || hasLocked else { return }
        let fgEpoch = bgEpochCounter
        BrowserViewController.foregroundJetsamWaveGen &+= 1
        let waveGen = BrowserViewController.foregroundJetsamWaveGen
        // Use staggered waves when locked tabs live off-screen so delayed RunningBoard demotions after detach are caught
        let delays: [TimeInterval] = singleWaveOnly ? [0.6] : (hasOffscreenLiveLockedTabs() ? [0.6, 2.5, 6.0] : [0.6])
        let totalWaves = delays.count
        for (idx, delay) in delays.enumerated() {
            let waveNum = idx + 1
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self,
                      self.bgEpochCounter == fgEpoch,
                      BrowserViewController.foregroundJetsamWaveGen == waveGen else {
                    return
                }
                self.runForegroundJetsamApply(reason: "wave_\(waveNum)of\(totalWaves)")
            }
        }
    }

    func releaseJetsamFloorAsync(preserveLockedTabs: Bool = true) {
        BrowserViewController.foregroundJetsamWaveGen &+= 1
        _ = bumpFgApplyDispatchGen()
        let protected = preserveLockedTabs ? collectLockedProtectedPIDSet() : []
        var pids: [pid_t] = []
        var seen: Set<pid_t> = []
        let hostPID = getpid()
        if !protected.contains(hostPID) && seen.insert(hostPID).inserted {
            pids.append(hostPID)
        }
        for wv in webViews.values {
            for p in [
                JBBridgeWebViewContentPID(wv),
                JBBridgeWebViewNetworkingPID(wv),
                JBBridgeWebViewGPUPID(wv)
            ] where p > 0 && !protected.contains(p) && seen.insert(p).inserted {
                pids.append(p)
            }
        }
        guard !pids.isEmpty else { return }
        let pidArgs = pids.map { "\($0)" }
        BrowserViewController.jetsamCtlQueue.async {
            var args = ["--release"]
            args.append(contentsOf: pidArgs)
            var rc: Int32 = -1
            _ = JBBridgeRunJetBrowserCtl(args, &rc)
        }
    }

    private func writeBgEpoch(_ val: UInt) {
        let text = "\(val)\n"
        try? text.write(toFile: JBStoragePaths.bgEpochPath, atomically: true, encoding: .utf8)
    }

    func registerLifecycleNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(handleMemoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleWillTerminate),
            name: UIApplication.willTerminateNotification,
            object: nil
        )
    }

    private func trimJSRetainedMemory(on targetWebViews: [WKWebView]) {
        let js = "try{if(window.performance){if(performance.clearResourceTimings)performance.clearResourceTimings();if(performance.clearMarks)performance.clearMarks();if(performance.clearMeasures)performance.clearMeasures();}}catch(_){}"
        for wv in targetWebViews {
            wv.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil)
        }
    }

    private func collectAllLivePIDSpecs() -> [String] {
        var specs: [String] = ["\(getpid()):\(config.targetJetsamBand)"]
        var seen: Set<pid_t> = [getpid()]
        for wv in webViews.values {
            for p in [
                JBBridgeWebViewContentPID(wv),
                JBBridgeWebViewNetworkingPID(wv),
                JBBridgeWebViewGPUPID(wv)
            ] where p > 0 && seen.insert(p).inserted {
                specs.append("\(p):\(config.targetJetsamBand)")
            }
        }
        return specs
    }

    func webContentFootprintMB(forTabId tabId: String) -> Int {
        guard let wv = webViews[tabId] else { return 0 }
        let pid = JBBridgeWebViewContentPID(wv)
        guard pid > 0 else { return 0 }
        let mb = JBBridgeProcessFootprintMB(pid)
        return max(0, mb)
    }

    private func heaviestBackgroundTabInfo(excluding activeId: String?) -> (host: String, mb: Int)? {
        var best: (host: String, mb: Int)? = nil
        for tab in config.tabs where tab.id != activeId && webViews[tab.id] != nil {
            let mb = webContentFootprintMB(forTabId: tab.id)
            if best == nil || mb > best!.mb {
                let safeHost = logSafeHostFromURL(
                    webViews[tab.id]?.url?.absoluteString ?? tab.urlString,
                    isIncognito: tab.isIncognitoSpace
                )
                best = (safeHost, mb)
            }
        }
        return best
    }

    private static let backgroundHostCacheCleanupThresholdMB: Int = 90
    private static let backgroundHostCacheCleanupCooldown: TimeInterval = 300.0

    private static let offscreenBFCacheTotalPressureThresholdMB: Int = 950
    private static let offscreenBFCacheTotalPressureCooldown: TimeInterval = 120.0
    private static let offscreenBFCacheTotalPressureMinOffscreenSec: TimeInterval = 120.0
    private static let offscreenBFCacheTotalPressureMinTabMB: Int = 250
    private static let offscreenBFCacheIdleMinOffscreenSec: TimeInterval = 420.0
    private static let offscreenBFCacheIdleMinTabMB: Int = 400

    private struct OffscreenBFCacheCandidate {
        let tabId: String
        let webView: WKWebView
        let pid: pid_t
        let host: String
        let tabMB: Int
        let offscreenSince: TimeInterval
        let offscreenSec: TimeInterval
    }

    private func runOffscreenBFCacheGovernanceIfNeeded(now: TimeInterval, activeId: String?) {
        guard JBBridgeSupportsClearBFCache() else { return }
        guard UIApplication.shared.applicationState == .active, !webViews.isEmpty else { return }

        let offscreenLockedPIDs = collectOffscreenLockedContentPIDs()
        var candidates: [OffscreenBFCacheCandidate] = []

        for tab in config.tabs {
            if tab.id == activeId || tab.isStartPage || tab.keepAliveLocked { continue }
            if offscreenBFCacheTrimmedTabIds.contains(tab.id) { continue }
            guard let wv = webViews[tab.id] else { continue }
            let pid = JBBridgeWebViewContentPID(wv)
            guard pid > 0, !offscreenLockedPIDs.contains(pid) else { continue }

            let rawSince = tabOffscreenSinceByTabId[tab.id] ?? tab.lastActiveAt
            if rawSince > now + 60.0 {
                // Clock rollback safeguard: reset baseline and skip this tab for the current tick
                tabOffscreenSinceByTabId[tab.id] = now
                continue
            }
            let offscreenSec = max(0.0, now - rawSince)
            if offscreenSec < BrowserViewController.offscreenBFCacheTotalPressureMinOffscreenSec {
                continue
            }
            let tabMB = max(0, JBBridgeProcessFootprintMB(pid))
            if tabMB < BrowserViewController.offscreenBFCacheTotalPressureMinTabMB {
                continue
            }
            let rawURL = wv.url?.absoluteString ?? tab.urlString
            let safeHost = logSafeHostFromURL(rawURL, isIncognito: tab.isIncognitoSpace)
            candidates.append(OffscreenBFCacheCandidate(
                tabId: tab.id,
                webView: wv,
                pid: pid,
                host: safeHost,
                tabMB: tabMB,
                offscreenSince: rawSince,
                offscreenSec: offscreenSec
            ))
        }

        guard !candidates.isEmpty else { return }

        if lastTotalPressureLRUBFCacheTrimAt > now + 60.0 {
            lastTotalPressureLRUBFCacheTrimAt = 0
        }

        let snap = captureLiveMemoryPressureSnapshot(includeBgMax: false)
        let lruSort: (OffscreenBFCacheCandidate, OffscreenBFCacheCandidate) -> Bool = { a, b in
            if a.offscreenSince != b.offscreenSince {
                return a.offscreenSince < b.offscreenSince
            }
            return a.tabMB > b.tabMB
        }

        var chosen: OffscreenBFCacheCandidate? = nil
        var trigger: String = ""

        if snap.webContentTotalMB >= BrowserViewController.offscreenBFCacheTotalPressureThresholdMB,
           (now - lastTotalPressureLRUBFCacheTrimAt) >= BrowserViewController.offscreenBFCacheTotalPressureCooldown {
            chosen = candidates
                .filter {
                    $0.offscreenSec >= BrowserViewController.offscreenBFCacheTotalPressureMinOffscreenSec
                        && $0.tabMB >= BrowserViewController.offscreenBFCacheTotalPressureMinTabMB
                }
                .sorted(by: lruSort)
                .first
            if chosen != nil {
                trigger = "total_pressure_lru"
            }
        }

        if chosen == nil {
            chosen = candidates
                .filter {
                    $0.offscreenSec >= BrowserViewController.offscreenBFCacheIdleMinOffscreenSec
                        && $0.tabMB >= BrowserViewController.offscreenBFCacheIdleMinTabMB
                }
                .sorted(by: lruSort)
                .first
            if chosen != nil {
                trigger = "idle_7m"
            }
        }

        guard let target = chosen else { return }

        // Step 2 hard invariant: single-page _clearBackForwardCache ONLY (no JS eval, no shared ProcessPool GC, no jetbrowserctl --trim)
        JBBridgeTrimWebViewMemory(target.webView, true, false)
        offscreenBFCacheTrimmedTabIds.insert(target.tabId)
        if trigger == "total_pressure_lru" {
            lastTotalPressureLRUBFCacheTrimAt = now
        }

        JBLog(
            "MEMORY",
            "OffscreenBFCache action=trim trigger=\(trigger) host=\(target.host) tabMB=\(target.tabMB) offscreenSec=\(Int(target.offscreenSec)) webTotalMB=\(snap.webContentTotalMB) allTotalMB=\(snap.totalFootprintMB) liveWV=\(snap.liveWVCount) lockedLive=\(snap.lockedLiveCount)"
        )

        let verifyTabId = target.tabId
        let verifyPID = target.pid
        let verifyBeforeMB = target.tabMB
        let verifyHost = target.host
        let verifyTrigger = trigger
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            guard let self = self else { return }
            guard UIApplication.shared.applicationState == .active else { return }
            if self.currentTab?.id == verifyTabId {
                JBLog(
                    "MEMORY",
                    "OffscreenBFCache verify trigger=\(verifyTrigger) host=\(verifyHost) before=\(verifyBeforeMB) after=n/a saved=n/a state=tab_became_active"
                )
                return
            }
            guard let liveWV = self.webViews[verifyTabId],
                  JBBridgeWebViewContentPID(liveWV) == verifyPID else {
                JBLog(
                    "MEMORY",
                    "OffscreenBFCache verify trigger=\(verifyTrigger) host=\(verifyHost) before=\(verifyBeforeMB) after=0 saved=0 state=pid_gone"
                )
                return
            }
            let afterMB = JBBridgeProcessFootprintMB(verifyPID)
            if afterMB <= 0 {
                JBLog(
                    "MEMORY",
                    "OffscreenBFCache verify trigger=\(verifyTrigger) host=\(verifyHost) before=\(verifyBeforeMB) after=\(afterMB) saved=0 state=pid_gone"
                )
                return
            }
            let savedMB = verifyBeforeMB - afterMB
            let state: String
            if savedMB < 0 {
                state = "page_growing"
            } else if savedMB < 20 {
                state = "low_gain"
            } else {
                state = "effective"
            }
            JBLog(
                "MEMORY",
                "OffscreenBFCache verify trigger=\(verifyTrigger) host=\(verifyHost) before=\(verifyBeforeMB) after=\(afterMB) saved=\(savedMB) state=\(state)"
            )
        }
    }

    struct LiveMemoryPressureSnapshot {
        let hostMB: Int
        let webContentTotalMB: Int
        let totalFootprintMB: Int
        let liveWVCount: Int
        let lockedLiveCount: Int
        let activeWebMB: Int
        let bgMaxHost: String?
        let bgMaxMB: Int
    }

    func captureLiveMemoryPressureSnapshot(includeBgMax: Bool = true) -> LiveMemoryPressureSnapshot {
        // Pure out-of-process phys_footprint + in-memory metadata; never sends IPC/XPC or wakes frozen WebViews
        let hostMB = JBBridgeCurrentProcessFootprintMB()
        var total = hostMB > 0 ? hostMB : 0
        var webContentTotal = 0
        var seenWebPIDs: Set<pid_t> = []
        var seenAllPIDs: Set<pid_t> = [getpid()]

        for wv in webViews.values {
            let cpid = JBBridgeWebViewContentPID(wv)
            if cpid > 0 {
                if seenWebPIDs.insert(cpid).inserted {
                    let mb = JBBridgeProcessFootprintMB(cpid)
                    if mb > 0 {
                        webContentTotal += mb
                        if seenAllPIDs.insert(cpid).inserted {
                            total += mb
                        }
                    } else {
                        seenAllPIDs.insert(cpid)
                    }
                }
            }
            for p in [
                JBBridgeWebViewNetworkingPID(wv),
                JBBridgeWebViewGPUPID(wv)
            ] where p > 0 && seenAllPIDs.insert(p).inserted {
                let mb = JBBridgeProcessFootprintMB(p)
                if mb > 0 {
                    total += mb
                }
            }
        }

        let lockedLive = config.tabs.reduce(0) { acc, tab in
            acc + ((tab.keepAliveLocked && webViews[tab.id] != nil) ? 1 : 0)
        }
        let activeWebPID: pid_t = currentWebView.map { JBBridgeWebViewContentPID($0) } ?? 0
        let activeWebMB: Int = activeWebPID > 0 ? JBBridgeProcessFootprintMB(activeWebPID) : 0
        let bgMax = includeBgMax ? heaviestBackgroundTabInfo(excluding: currentTab?.id) : nil

        return LiveMemoryPressureSnapshot(
            hostMB: hostMB,
            webContentTotalMB: webContentTotal,
            totalFootprintMB: total,
            liveWVCount: webViews.count,
            lockedLiveCount: lockedLive,
            activeWebMB: activeWebMB,
            bgMaxHost: bgMax?.host,
            bgMaxMB: bgMax?.mb ?? 0
        )
    }

    @discardableResult
    func releaseHostCachesWithLog(
        reason: String,
        pressureSnapshot: LiveMemoryPressureSnapshot? = nil,
        thresholdMB: Int? = nil,
        bgMode: String? = nil
    ) -> (beforeMB: Int, afterMB: Int) {
        let snap = pressureSnapshot ?? captureLiveMemoryPressureSnapshot(includeBgMax: false)
        let beforeMB = JBBridgeCurrentProcessFootprintMB()
        // JBBridgeReleaseHostMemory() clears shared URLCache and invokes malloc_zone_pressure_relief(NULL, 0)
        TabSnapshotStore.shared.purgeMemoryCache()
        WebCompatEngine.cssFetchCache.clear()
        JBBridgeReleaseHostMemory()
        let afterMB = JBBridgeCurrentProcessFootprintMB()

        let beforeText = beforeMB > 0 ? "\(beforeMB)" : "n/a"
        let afterText = afterMB >= 0 ? "\(afterMB)" : "n/a"
        let deltaText = (beforeMB > 0 && afterMB >= 0) ? "\(afterMB - beforeMB)" : "n/a"
        let savedText = (beforeMB > 0 && afterMB >= 0) ? "\(beforeMB - afterMB)" : "n/a"
        let thresholdPart = thresholdMB.map { " thresholdMB=\($0)" } ?? ""
        let activeWebText = snap.activeWebMB >= 0 ? "\(snap.activeWebMB)" : "n/a"
        let bgMaxPart: String = {
            if let host = snap.bgMaxHost {
                return " bgMax=\(host):\(snap.bgMaxMB)M"
            }
            return ""
        }()
        let bgModePart = bgMode.map { " bgMode=\($0)" } ?? ""

        JBLog(
            "MEMORY",
            "HostCache action=clean reason=\(reason)\(thresholdPart) hostBeforeMB=\(beforeText) hostAfterMB=\(afterText) hostDeltaMB=\(deltaText) hostSavedMB=\(savedText) snapshots=purged urlCache=purged webTotalMB=\(snap.webContentTotalMB) allTotalMB=\(snap.totalFootprintMB) activeWebMB=\(activeWebText) liveWV=\(snap.liveWVCount) lockedLive=\(snap.lockedLiveCount)\(bgMaxPart)\(bgModePart)"
        )
        return (beforeMB, afterMB)
    }

    private func logHostCacheSkip(
        reason: String,
        pressureSnapshot snap: LiveMemoryPressureSnapshot,
        bgMode: String
    ) {
        let beforeText = snap.hostMB > 0 ? "\(snap.hostMB)" : "n/a"
        let activeWebText = snap.activeWebMB >= 0 ? "\(snap.activeWebMB)" : "n/a"
        let bgMaxPart: String = {
            if let host = snap.bgMaxHost {
                return " bgMax=\(host):\(snap.bgMaxMB)M"
            }
            return ""
        }()
        JBLog(
            "MEMORY",
            "HostCache action=skip reason=\(reason) thresholdMB=\(BrowserViewController.backgroundHostCacheCleanupThresholdMB) hostBeforeMB=\(beforeText) webTotalMB=\(snap.webContentTotalMB) allTotalMB=\(snap.totalFootprintMB) activeWebMB=\(activeWebText) liveWV=\(snap.liveWVCount) lockedLive=\(snap.lockedLiveCount)\(bgMaxPart) bgMode=\(bgMode)"
        )
    }

    func runManualSettingsKernelMemoryTrim(completion: @escaping (String) -> Void) {
        let beforeSnap = captureLiveMemoryPressureSnapshot(includeBgMax: false)
        let beforeMB = beforeSnap.totalFootprintMB
        let hostBeforeText = beforeSnap.hostMB > 0 ? "\(beforeSnap.hostMB)" : "n/a"
        _ = releaseHostCachesWithLog(reason: "manual_settings_trim", pressureSnapshot: beforeSnap)

        let trimPlan = trimmableWebViewsExcludingOffscreenLocked()
        if trimPlan.hasOffscreenLocked {
            let activeWV = currentWebView
            trimJSRetainedMemory(on: trimPlan.targets)
            for wv in trimPlan.targets {
                JBBridgeTrimWebViewMemory(wv, true, wv !== activeWV)
            }
            JBLog(
                "MEMORY",
                "Lossless trim mode=gentle reason=manual_settings_trim beforeMB=\(beforeMB) hostBeforeMB=\(hostBeforeText) webBeforeMB=\(beforeSnap.webContentTotalMB) liveWV=\(beforeSnap.liveWVCount) lockedLive=\(beforeSnap.lockedLiveCount) targets=\(trimPlan.targets.count) skippedLocked=\(trimPlan.skippedLockedCount) hostCache=cleaned poolGC=skipped_locked_guard kernelTrim=skipped_locked_guard"
            )
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self = self else {
                    completion("已清理宿主与非锁定页缓存（已跳过内核广播以保护锁定页免重载）")
                    return
                }
                let afterSnap = self.captureLiveMemoryPressureSnapshot(includeBgMax: false)
                let afterMB = afterSnap.totalFootprintMB
                let signedSaved = beforeMB - afterMB
                let deltaMB = afterMB - beforeMB
                let hostAfterText = afterSnap.hostMB >= 0 ? "\(afterSnap.hostMB)" : "n/a"
                JBLog(
                    "MEMORY",
                    "Lossless trim result reason=manual_settings_trim beforeMB=\(beforeMB) afterMB=\(afterMB) savedMB=\(signedSaved) deltaMB=\(deltaMB) hostBeforeMB=\(hostBeforeText) hostAfterMB=\(hostAfterText) webBeforeMB=\(beforeSnap.webContentTotalMB) webAfterMB=\(afterSnap.webContentTotalMB)"
                )
                let uiSaved = max(0, signedSaved)
                if uiSaved > 0 {
                    completion("已清理宿主与非锁定页缓存（释放 \(uiSaved) MB，已跳过内核广播以保护锁定页免重载）")
                } else {
                    completion("已清理宿主与非锁定页缓存（当前 \(afterMB) MB，已跳过内核广播以保护锁定页免重载）")
                }
            }
            return
        }

        let specs = collectActivePIDSpecs()
        let startBgSnap = snapshotBackgroundStateMirror()
        JBLog(
            "MEMORY",
            "Lossless trim mode=gentle reason=manual_settings_trim beforeMB=\(beforeMB) hostBeforeMB=\(hostBeforeText) webBeforeMB=\(beforeSnap.webContentTotalMB) liveWV=\(beforeSnap.liveWVCount) lockedLive=\(beforeSnap.lockedLiveCount) targets=\(trimPlan.targets.count) skippedLocked=0 hostCache=cleaned poolGC=not_used kernelTrim=scheduled"
        )
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let curBgSnap = self.snapshotBackgroundStateMirror()
            guard curBgSnap.bgEpoch == startBgSnap.bgEpoch && !curBgSnap.inBackground else {
                JBLog("MEMORY", "Kernel trim mode=gentle reason=manual_settings_trim skipped=bg_transition")
                DispatchQueue.main.async {
                    completion("宿主缓存已清理（检测到退后台过渡，已跳过内核广播）")
                }
                return
            }
            var args = ["--trim", "gentle"]
            args.append(contentsOf: specs)
            var rc: Int32 = -1
            let out = JBBridgeRunJetBrowserCtl(args, &rc)
            let lines = out
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            let summaryLines = lines.filter { $0.hasPrefix("TRIM_SUM ") || $0.hasPrefix("ERR_") }
            let compact = (summaryLines.isEmpty ? Array(lines.prefix(3)) : summaryLines)
                .joined(separator: " | ")
            JBLog("MEMORY", "Kernel trim mode=gentle reason=manual_settings_trim rc=\(rc) \(compact)")
            DispatchQueue.main.async {
                let afterSnap = self.captureLiveMemoryPressureSnapshot(includeBgMax: false)
                let afterMB = afterSnap.totalFootprintMB
                let signedSaved = beforeMB - afterMB
                let deltaMB = afterMB - beforeMB
                let hostAfterText = afterSnap.hostMB >= 0 ? "\(afterSnap.hostMB)" : "n/a"
                JBLog(
                    "MEMORY",
                    "Lossless trim result reason=manual_settings_trim beforeMB=\(beforeMB) afterMB=\(afterMB) savedMB=\(signedSaved) deltaMB=\(deltaMB) hostBeforeMB=\(hostBeforeText) hostAfterMB=\(hostAfterText) webBeforeMB=\(beforeSnap.webContentTotalMB) webAfterMB=\(afterSnap.webContentTotalMB)"
                )
                if rc == 0 {
                    let lastLine = out.components(separatedBy: .newlines).last { !$0.isEmpty } ?? "已完成无损内存压缩"
                    completion("内核回收成功：\(lastLine)")
                } else {
                    completion("宿主缓存已清理（root 助手未激活，返回码 \(rc)）")
                }
            }
        }
    }

    private func currentTotalFootprintMB() -> Int {
        var total = 0
        let appMB = JBBridgeCurrentProcessFootprintMB()
        if appMB > 0 { total += appMB }
        var seen: Set<pid_t> = [getpid()]
        for wv in webViews.values {
            for p in [
                JBBridgeWebViewContentPID(wv),
                JBBridgeWebViewNetworkingPID(wv),
                JBBridgeWebViewGPUPID(wv)
            ] where p > 0 && seen.insert(p).inserted {
                let mb = JBBridgeProcessFootprintMB(p)
                if mb > 0 { total += mb }
            }
        }
        return total
    }

    func foregroundHighWaterThresholdMB() -> Int {
        let scaled = Int(Double(config.maxWebContentMB) * 0.85)
        if config.maxWebContentMB >= 550 {
            return min(600, max(520, scaled))
        }
        return min(config.maxWebContentMB, max(200, scaled))
    }

    func cancelPendingPostLoadHeavyTrim() {
        postLoadHeavyTrimWorkItem?.cancel()
        postLoadHeavyTrimWorkItem = nil
    }

    func schedulePostLoadHeavyTrimCheck(
        forTabId tabId: String,
        delay: TimeInterval = 15.0,
        remainingDeferrals: Int = 1
    ) {
        cancelPendingPostLoadHeavyTrim()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.postLoadHeavyTrimWorkItem = nil
            guard UIApplication.shared.applicationState == .active,
                  let tab = self.currentTab,
                  tab.id == tabId,
                  !tab.isStartPage,
                  let activeWV = self.currentWebView,
                  !activeWV.isLoading else {
                return
            }

            let now = Date().timeIntervalSince1970
            let idleSec = now - self.lastUserTouchTime
            if idleSec < 5.0 {
                if remainingDeferrals > 0 {
                    self.schedulePostLoadHeavyTrimCheck(
                        forTabId: tabId,
                        delay: 5.0,
                        remainingDeferrals: remainingDeferrals - 1
                    )
                }
                return
            }

            guard (now - self.lastAutoHighWaterTrimAt) >= self.autoHighWaterTrimCooldown else {
                return
            }

            let activePID = JBBridgeWebViewContentPID(activeWV)
            guard activePID > 0 else { return }
            let fpMB = max(0, JBBridgeProcessFootprintMB(activePID))
            guard fpMB >= self.foregroundHighWaterThresholdMB() else { return }

            self.triggerAutoGentleTrimWithVerify(
                reason: "post_load_heavy",
                targetPID: activePID,
                beforeFP: fpMB
            )
        }
        postLoadHeavyTrimWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    func triggerAutoGentleTrimWithVerify(reason: String, targetPID: Int32, beforeFP: Int) {
        let outcome = performLosslessMemoryTrimWithOutcome(deep: false, reason: reason, showToast: false)
        switch outcome {
        case .skippedCooldown:
            JBLog("MEMORY", "Auto gentle trim verify skipped reason=inner_cooldown trigger=\(reason) pid=\(targetPID)")
            return
        case .noopLockedGuard:
            lastAutoHighWaterTrimAt = Date().timeIntervalSince1970
            autoHighWaterTrimCooldown = 180.0
            JBLog(
                "MEMORY",
                "Auto gentle trim verify skipped reason=noop_locked_guard trigger=\(reason) pid=\(targetPID) before=\(beforeFP)M saved=n/a nextCooldown=180s"
            )
            return
        case .executed:
            break
        }
        lastAutoHighWaterTrimAt = Date().timeIntervalSince1970

        autoTrimVerifyWorkItem?.cancel()
        let verifyItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.autoTrimVerifyWorkItem = nil
            let afterFP = JBBridgeProcessFootprintMB(targetPID)
            if afterFP <= 0 {
                self.autoHighWaterTrimCooldown = 180.0
                JBLog("MEMORY", "Auto gentle trim verify skipped reason=pid_gone trigger=\(reason) pid=\(targetPID) before=\(beforeFP)M nextCooldown=180s")
                return
            }
            let savedMB = beforeFP - afterFP
            let state: String
            if savedMB < 0 {
                state = "page_growing"
                self.autoHighWaterTrimCooldown = 180.0
            } else if savedMB < 40 {
                state = "low_gain"
                self.autoHighWaterTrimCooldown = 360.0
            } else {
                state = "effective"
                self.autoHighWaterTrimCooldown = 180.0
            }
            let afterSnap = self.captureLiveMemoryPressureSnapshot(includeBgMax: false)
            let afterHostText = afterSnap.hostMB >= 0 ? "\(afterSnap.hostMB)" : "n/a"
            JBLog(
                "MEMORY",
                "Auto gentle trim verify reason=\(reason) pid=\(targetPID) before=\(beforeFP)M after=\(afterFP)M saved=\(savedMB)M state=\(state) nextCooldown=\(Int(self.autoHighWaterTrimCooldown))s hostMB=\(afterHostText) webTotalMB=\(afterSnap.webContentTotalMB)"
            )
        }
        autoTrimVerifyWorkItem = verifyItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: verifyItem)
    }

    @discardableResult
    func performLosslessMemoryTrim(deep: Bool, reason: String, showToast: Bool) -> Bool {
        return performLosslessMemoryTrimWithOutcome(deep: deep, reason: reason, showToast: showToast) != .skippedCooldown
    }

    private func performLosslessMemoryTrimWithOutcome(deep: Bool, reason: String, showToast: Bool) -> LosslessTrimOutcome {
        let now = Date().timeIntervalSince1970
        let isManual = showToast || reason == "manual_cc"
        if !isManual && deep && (now - lastDeepTrimAt) < 30.0 {
            JBBridgeReleaseMallocPressure()
            JBLog("MEMORY", "Lossless trim skipped mode=deep reason=\(reason) cause=deep_cooldown_30s")
            return .skippedCooldown
        }

        let minAutoCooldown: TimeInterval = (reason == "fg_high_water" || reason == "post_load_heavy") ? 175.0 : 180.0
        let cooldownPassed = (now - lastAutoTrimAt) >= minAutoCooldown
        if !isManual && !deep && !cooldownPassed {
            return .skippedCooldown
        }

        let beforeSnap = captureLiveMemoryPressureSnapshot(includeBgMax: false)
        let beforeMB = beforeSnap.totalFootprintMB
        let hostBeforeText = beforeSnap.hostMB > 0 ? "\(beforeSnap.hostMB)" : "n/a"
        let trimPlan = trimmableWebViewsExcludingOffscreenLocked()
        let targets = trimPlan.targets
        let skippedLockedCount = trimPlan.skippedLockedCount
        let hasOffscreenLocked = trimPlan.hasOffscreenLocked
        let activeWV = currentWebView

        trimJSRetainedMemory(on: targets)
        for wv in targets {
            JBBridgeTrimWebViewMemory(wv, deep, deep && (wv !== activeWV))
        }
        let poolGCState: String
        if hasOffscreenLocked {
            poolGCState = "skipped_locked_guard"
        } else {
            JBBridgeTrimSharedProcessPool(targets.first)
            poolGCState = "executed"
        }

        let shouldCleanHostCaches = isManual || reason == "mem_warning"
        let hostCacheStatus: String
        if shouldCleanHostCaches {
            let hostReason = isManual ? reason : "mem_warning_fg"
            _ = releaseHostCachesWithLog(reason: hostReason, pressureSnapshot: beforeSnap)
            hostCacheStatus = "cleaned"
        } else {
            hostCacheStatus = "skipped"
        }

        let mode = deep ? "deep" : "gentle"
        let kernelTrimState: String

        if isManual || deep || cooldownPassed {
            if !isManual {
                lastAutoTrimAt = now
                if deep {
                    lastDeepTrimAt = now
                }
            }
            if hasOffscreenLocked {
                kernelTrimState = "skipped_locked_guard"
            } else {
                kernelTrimState = "scheduled"
                let specs = collectAllLivePIDSpecs()
                let modeStr = mode
                let trimReason = reason
                let startBgSnap = snapshotBackgroundStateMirror()
                DispatchQueue.global(qos: .utility).async { [weak self] in
                    guard let self = self else { return }
                    let curBgSnap = self.snapshotBackgroundStateMirror()
                    guard curBgSnap.bgEpoch == startBgSnap.bgEpoch && !curBgSnap.inBackground else {
                        JBLog("MEMORY", "Kernel trim mode=\(modeStr) reason=\(trimReason) skipped=bg_transition")
                        return
                    }
                    var args = ["--trim", modeStr]
                    args.append(contentsOf: specs)
                    var rc: Int32 = -1
                    let out = JBBridgeRunJetBrowserCtl(args, &rc)
                    let lines = out
                        .split(whereSeparator: \.isNewline)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    let summaryLines = lines.filter { $0.hasPrefix("TRIM_SUM ") || $0.hasPrefix("ERR_") }
                    let compact = (summaryLines.isEmpty ? Array(lines.prefix(3)) : summaryLines)
                        .joined(separator: " | ")
                    JBLog("MEMORY", "Kernel trim mode=\(modeStr) reason=\(trimReason) rc=\(rc) \(compact)")
                }
            }
        } else {
            kernelTrimState = "skipped_cooldown"
        }

        let trimOutcome = JBQueueStaleGate.classifyLosslessTrimOutcome(
            deep: deep,
            poolGCExecuted: !hasOffscreenLocked,
            hostCacheCleaned: shouldCleanHostCaches,
            kernelTrimScheduled: (isManual || deep || cooldownPassed) && !hasOffscreenLocked
        )
        let effectLabel = (trimOutcome == .noopLockedGuard) ? "noop_locked_guard" : "active"

        JBLog(
            "MEMORY",
            "Lossless trim mode=\(mode) reason=\(reason) beforeMB=\(beforeMB) hostBeforeMB=\(hostBeforeText) webBeforeMB=\(beforeSnap.webContentTotalMB) liveWV=\(beforeSnap.liveWVCount) lockedLive=\(beforeSnap.lockedLiveCount) targets=\(targets.count) skippedLocked=\(skippedLockedCount) hostCache=\(hostCacheStatus) poolGC=\(poolGCState) kernelTrim=\(kernelTrimState) effect=\(effectLabel)"
        )

        if UIApplication.shared.applicationState != .background && reason != "enter_bg" && hasOffscreenLiveLockedTabs() {
            applyForegroundJetsamProtectionSoon()
        }

        if showToast || reason == "mem_warning" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self = self else { return }
                let afterSnap = self.captureLiveMemoryPressureSnapshot(includeBgMax: false)
                let afterMB = afterSnap.totalFootprintMB
                let signedSaved = beforeMB - afterMB
                let deltaMB = afterMB - beforeMB
                let hostAfterText = afterSnap.hostMB >= 0 ? "\(afterSnap.hostMB)" : "n/a"
                JBLog(
                    "MEMORY",
                    "Lossless trim result reason=\(reason) beforeMB=\(beforeMB) afterMB=\(afterMB) savedMB=\(signedSaved) deltaMB=\(deltaMB) hostBeforeMB=\(hostBeforeText) hostAfterMB=\(hostAfterText) webBeforeMB=\(beforeSnap.webContentTotalMB) webAfterMB=\(afterSnap.webContentTotalMB)"
                )
                if showToast {
                    let uiSaved = max(0, signedSaved)
                    let msg = uiSaved > 0
                        ? "无损内存瘦身完成：释放 \(uiSaved) MB（当前 \(afterMB) MB · 网页零重载）"
                        : "内存已整理紧致 · 当前 \(afterMB) MB（网页零重载）"
                    JBToastBanner.show(
                        in: self.view,
                        message: msg,
                        symbol: "leaf.fill",
                        tint: .systemGreen
                    )
                }
            }
        }
        return trimOutcome
    }

    private static let memWarningRecentNormalGraceSeconds: TimeInterval = 120.0
    private static let memWarningRecentNormalMaxMB: Int = 250

    private struct MemoryWarningTier1Candidate {
        let tabId: String
        let host: String
        let rawSince: TimeInterval
        let offscreenSec: TimeInterval
        let tabMB: Int
        let isClockRollback: Bool
    }

    @objc private func handleMemoryWarning() {
        JBHealthMetrics.shared.recordMemoryWarning()
        let activeId = currentTab?.id
        let now = Date().timeIntervalSince1970
        let recentFallbackThresholdMB = max(900, config.maxWebContentMB + 400)

        // Tier 1: Collect offscreen normal live tabs (exclude active, pinned, keepAliveLocked, start pages)
        let tier1Candidates: [MemoryWarningTier1Candidate] = config.tabs.compactMap { tab in
            guard tab.id != activeId,
                  !tab.isPinned,
                  !tab.keepAliveLocked,
                  !tab.isStartPage,
                  let wv = webViews[tab.id] else {
                return nil
            }
            let rawSince = tabOffscreenSinceByTabId[tab.id] ?? tab.lastActiveAt
            let isClockRollback = (rawSince > now + 60.0)
            let offscreenSec = isClockRollback ? 0.0 : max(0.0, now - rawSince)
            let tabMB = webContentFootprintMB(forTabId: tab.id)
            let rawHost = JBURLHelper.hostKey(wv.url?.absoluteString ?? tab.urlString)
            return MemoryWarningTier1Candidate(
                tabId: tab.id,
                host: rawHost.isEmpty ? "-" : rawHost,
                rawSince: rawSince,
                offscreenSec: offscreenSec,
                tabMB: tabMB,
                isClockRollback: isClockRollback
            )
        }

        // MRU-1 grace selection: pick the single most-recently-left Tier 1 normal tab (rawSince desc, tabMB asc)
        let mruFirst = tier1Candidates.sorted { lhs, rhs in
            if lhs.rawSince != rhs.rawSince { return lhs.rawSince > rhs.rawSince }
            if lhs.tabMB != rhs.tabMB { return lhs.tabMB < rhs.tabMB }
            return lhs.tabId < rhs.tabId
        }.first

        let gracedRecentCandidate: MemoryWarningTier1Candidate? = {
            guard let top = mruFirst,
                  !top.isClockRollback,
                  top.offscreenSec < BrowserViewController.memWarningRecentNormalGraceSeconds,
                  top.tabMB > 0,
                  top.tabMB < BrowserViewController.memWarningRecentNormalMaxMB else {
                return nil
            }
            return top
        }()

        // Phase 1A: Evict all older normal tabs first (oldest rawSince first)
        let olderNormalCandidates = tier1Candidates
            .filter { $0.tabId != gracedRecentCandidate?.tabId }
            .sorted { lhs, rhs in
                if lhs.rawSince != rhs.rawSince { return lhs.rawSince < rhs.rawSince }
                return lhs.tabId < rhs.tabId
            }

        var count = 0
        var pinnedCount = 0
        var victimPIDs: [NSNumber] = []
        for c in olderNormalCandidates {
            if dehydrateTabInternal(
                id: c.tabId,
                reason: "memory_warning_lru",
                allowActive: false,
                deferSave: true,
                deferRenderActive: true,
                collectedVictimPIDs: &victimPIDs
            ) {
                count += 1
            }
        }

        // Phase 1B: Check remaining footprint after older tabs are destroyed; evict MRU-1 only if still above fallback line
        let recentNormalStatus: String
        if let graced = gracedRecentCandidate {
            let totalAfterOlder = currentTotalFootprintMB()
            if totalAfterOlder > recentFallbackThresholdMB {
                if dehydrateTabInternal(
                    id: graced.tabId,
                    reason: "memory_warning_recent_fallback",
                    allowActive: false,
                    deferSave: true,
                    deferRenderActive: true,
                    collectedVictimPIDs: &victimPIDs
                ) {
                    count += 1
                }
                recentNormalStatus = "evicted_fallback(\(graced.host),\(Int(graced.offscreenSec))s,\(graced.tabMB)M,total=\(totalAfterOlder)M>\(recentFallbackThresholdMB)M)"
            } else {
                recentNormalStatus = "kept(\(graced.host),\(Int(graced.offscreenSec))s,\(graced.tabMB)M,total=\(totalAfterOlder)M<=\(recentFallbackThresholdMB)M)"
            }
        } else {
            recentNormalStatus = "none"
        }

        // Tier 2: Fallback eviction for heavy pinned background tabs (still respecting explicit keepAliveLocked)
        // when total memory remains above 550 MB after Tier 1
        var totalAfterTier1 = currentTotalFootprintMB()
        if totalAfterTier1 > 550 {
            let pinnedHogs: [(tab: TabItem, mb: Int)] = config.tabs
                .filter { $0.id != activeId && $0.isPinned && !$0.keepAliveLocked && webViews[$0.id] != nil }
                .map { ($0, webContentFootprintMB(forTabId: $0.id)) }
                .filter { $0.mb >= 180 }
                .sorted { $0.mb > $1.mb }

            for hog in pinnedHogs {
                if totalAfterTier1 <= 550 { break }
                if dehydrateTabInternal(
                    id: hog.tab.id,
                    reason: "memory_warning_pinned_\(hog.mb)m",
                    allowActive: false,
                    deferSave: true,
                    deferRenderActive: true,
                    collectedVictimPIDs: &victimPIDs
                ) {
                    count += 1
                    pinnedCount += 1
                    totalAfterTier1 = max(0, totalAfterTier1 - hog.mb)
                }
            }
        }

        if count > 0 {
            config.save()
        }
        reapVictimPIDsAsync(victimPIDs)
        PageTranslationEngine.shared.clearCache()
        WebCompatEngine.cssFetchCache.clear()
        let appState = UIApplication.shared.applicationState
        let isForegroundActive = (appState == .active)
        var deepTrimExecuted = false
        if !isForegroundActive {
            // Avoid waking sleeping locked WebViews via IPC/notify_post while in background or inactive transition (prevents band 0 drops)
            let hostReason = (appState == .background) ? "mem_warning_bg" : "mem_warning_inactive"
            _ = releaseHostCachesWithLog(
                reason: hostReason,
                pressureSnapshot: captureLiveMemoryPressureSnapshot(includeBgMax: true)
            )
        } else {
            deepTrimExecuted = performLosslessMemoryTrim(deep: true, reason: "mem_warning", showToast: false)
            if !deepTrimExecuted {
                _ = releaseHostCachesWithLog(
                    reason: "mem_warning_fg_cooldown",
                    pressureSnapshot: captureLiveMemoryPressureSnapshot(includeBgMax: true)
                )
            }
        }
        let logActiveHost = logSafeHostFromURL(
            currentTab?.urlString,
            isIncognito: currentTab?.isIncognitoSpace == true
        )
        let postSnap = captureLiveMemoryPressureSnapshot(includeBgMax: true)
        let appMBText = postSnap.hostMB >= 0 ? "\(postSnap.hostMB)" : "n/a"
        let activeWebMBText = postSnap.activeWebMB >= 0 ? "\(postSnap.activeWebMB)" : "n/a"
        let bgMaxSuffix: String = {
            if let host = postSnap.bgMaxHost {
                return " bgMax=\(host):\(postSnap.bgMaxMB)M"
            }
            return ""
        }()
        let tier2Suffix = pinnedCount > 0 ? " pinnedFallback=\(pinnedCount)" : ""
        let trimSuffix: String = {
            if !isForegroundActive {
                return (appState == .background)
                    ? " + host relief (bg skipped deep trim)"
                    : " + host relief (inactive skipped deep trim)"
            }
            return deepTrimExecuted ? " + deep trim" : " + host relief (deep_trim_cooldown)"
        }()
        JBLog(
            "MEMORY",
            "System didReceiveMemoryWarning -> dehydrated \(count) background tabs\(tier2Suffix)\(trimSuffix) (active=\(logActiveHost) appMB=\(appMBText) activeWebMB=\(activeWebMBText) webTotalMB=\(postSnap.webContentTotalMB) allTotalMB=\(postSnap.totalFootprintMB) liveWV=\(postSnap.liveWVCount) lockedLive=\(postSnap.lockedLiveCount)\(bgMaxSuffix)) recentNormal=\(recentNormalStatus)"
        )
    }

    @objc private func handleWillResignActive() {
        JBToastBanner.dismissActive(in: view, animated: false)
        PrivacyLockManager.shared.handleWillResignActive()
    }

    @objc private func handleDidEnterBackground() {
        JBToastBanner.dismissActive(in: view, animated: false)
        cancelAllPendingAppLinkPrompts()
        PrivacyLockManager.shared.handleDidEnterBackground()
        guard !isInBackgroundFreeze else { return }
        isInBackgroundFreeze = true
        cancelPendingLockdownRefreshForBackground()
        _ = bumpFgApplyDispatchGen()
        let now = ProcessInfo.processInfo.systemUptime
        let isRapidBounce = (lastBgFreezeAt > 0 && (now - lastBgFreezeAt) < 0.8)
        lastBgFreezeAt = now

        idleDehydrateTimer?.invalidate()
        idleDehydrateTimer = nil
        cancelPendingPostLoadHeavyTrim()
        resetKeyboardZoomTracking()
        if let tab = currentTab,
           !tab.isStartPage,
           let wv = currentWebView,
           rotationSessionActive,
           preRotationWasAtMinZoom,
           ObjectIdentifier(wv) == preRotationWebViewId,
           !userManuallyZoomedWebViewIds.contains(ObjectIdentifier(wv)),
           abs(JBWebViewGetViewScale(wv) - preRotationViewScale) <= 0.001 {
            let sv = wv.scrollView
            if sv.minimumZoomScale > 0 && sv.zoomScale > sv.minimumZoomScale + 0.02 {
                sv.setZoomScale(sv.minimumZoomScale, animated: false)
            }
        }
        resetRotationZoomTracking()

        cancelAllPendingSnapshotCaptures()
        if !isRapidBounce {
            captureCurrentTabScrollRatio()
            if let cur = currentTab,
               !(cur.isIncognitoSpace && config.isIncognitoThumbnailPrivacyEnabled) {
                captureSnapshotForTab(id: cur.id)
            }
            config.save(immediate: true)
            HistoryStore.shared.flushPendingSave()
            flushPersistentDataStoreCookies()
        }

        reconcileAutoLowPowerMode(immediateRestore: true)

        // Detach off-screen webViews from window layer tree
        let activeId = currentTab?.id
        for (tid, wv) in webViews where tid != activeId {
            wv.removeFromSuperview()
        }

        let bgSnap = captureLiveMemoryPressureSnapshot(includeBgMax: true)
        JBLifecycleTracker.shared.markDidEnterBackground(
            totalMB: bgSnap.totalFootprintMB,
            lockedCount: bgSnap.lockedLiveCount
        )
        let globalGuard = config.jetsamBgGuardEnabled
        let hasLocked = hasLiveBackgroundLockedTabs()
        let bgMode = globalGuard ? "global" : (hasLocked ? "locked_only" : "off")
        let postBgHostMB: Int

        // v0.1.9 Step 1 calibrated: only clean host-side caches on background transition when Host footprint >= 90 MB
        // and 300s cooldown has elapsed; never wake sleeping/locked WebViews via trim IPC.
        if isRapidBounce {
            postBgHostMB = bgSnap.hostMB
            logHostCacheSkip(reason: "rapid_bounce", pressureSnapshot: bgSnap, bgMode: bgMode)
        } else if bgSnap.hostMB <= 0 {
            postBgHostMB = bgSnap.hostMB
            logHostCacheSkip(reason: "footprint_unavailable", pressureSnapshot: bgSnap, bgMode: bgMode)
        } else if bgSnap.hostMB < BrowserViewController.backgroundHostCacheCleanupThresholdMB {
            postBgHostMB = bgSnap.hostMB
            logHostCacheSkip(reason: "below_threshold", pressureSnapshot: bgSnap, bgMode: bgMode)
        } else if lastBgHostCacheCleanAt > 0
            && now >= lastBgHostCacheCleanAt
            && (now - lastBgHostCacheCleanAt) < BrowserViewController.backgroundHostCacheCleanupCooldown {
            postBgHostMB = bgSnap.hostMB
            logHostCacheSkip(reason: "cooldown", pressureSnapshot: bgSnap, bgMode: bgMode)
        } else {
            lastBgHostCacheCleanAt = now
            let res = releaseHostCachesWithLog(
                reason: "bg_host_high_water",
                pressureSnapshot: bgSnap,
                thresholdMB: BrowserViewController.backgroundHostCacheCleanupThresholdMB,
                bgMode: bgMode
            )
            postBgHostMB = res.afterMB
        }

        flushFgJetsamProbeSummaryIfNeeded(isBackground: true)
        flushUniversalLinkProbeSummaryIfNeeded(isBackground: true)
        if let healthLine = JBHealthMetrics.shared.flushSummaryLine(
            hostMB: bgSnap.hostMB,
            webTotalMB: bgSnap.webContentTotalMB,
            liveWV: bgSnap.liveWVCount,
            lockedLive: bgSnap.lockedLiveCount,
            isRapidBounce: isRapidBounce,
            webErrEnabled: config.effectiveLogLevel == .verbose
        ) {
            JBLog("HEALTH", healthLine)
        }

        guard globalGuard || hasLocked else {
            releaseJetsamFloorAsync(preserveLockedTabs: false)
            return
        }

        bgEpochCounter &+= 1
        BrowserViewController.foregroundJetsamWaveGen &+= 1
        _ = bumpFgApplyDispatchGen()
        writeBgEpoch(bgEpochCounter)
        let specs = collectActivePIDSpecs(includeCurrentTab: globalGuard)
        JBBridgeSpawnDetachedBgGuard(
            config.targetJetsamBand,
            config.maxWebContentMB,
            JBStoragePaths.bgEpochPath,
            bgEpochCounter,
            JBLogger.logFilePath,
            specs
        )
        let modeLabel = globalGuard ? "global" : "locked_only"
        let postBgHostText = postBgHostMB >= 0 ? "\(postBgHostMB)" : "n/a"
        JBLog(
            "BG",
            "Entered 0%-power freeze with detached jetbrowserctl --bg-guard mode=\(modeLabel) epoch=\(bgEpochCounter) targets=\(specs.count) hostMB=\(postBgHostText) webTotalMB=\(bgSnap.webContentTotalMB) liveWV=\(bgSnap.liveWVCount) lockedLive=\(bgSnap.lockedLiveCount)"
        )
    }

    @objc private func handleWillEnterForeground() {
        isInBackgroundFreeze = false
        JBBridgeSetLockdownBackgroundFrozen(false)
        lastForegroundTransitionUptime = ProcessInfo.processInfo.systemUptime
        JBLifecycleTracker.shared.markWillEnterForeground()
        JBHealthMetrics.shared.markForegroundEntered()
        // Cancel any in-flight --bg-guard waves within <= 1s
        bgEpochCounter &+= 1
        writeBgEpoch(bgEpochCounter)
        prewarmPersistentDataStoreCookies()
        syncGlobalLockdownPolicy()
        startForegroundIdleTimer()
        restoreBgTerminatedActiveTabIfNeeded()
        if !hasTriggeredLaunchSilentBookmarkSync {
            hasTriggeredLaunchSilentBookmarkSync = true
            BookmarkSyncEngine.shared.triggerLaunchSilentSyncIfNeeded(delay: 0.5)
        }
        if currentTab?.isStartPage == true {
            startPageView.refreshClipboardHint()
            startPageView.refreshDefaultBrowserBanner()
        }
        applyForegroundJetsamProtectionSoon()
    }

    @objc private func handleDidBecomeActive() {
        PrivacyLockManager.shared.handleDidBecomeActive()
        isInBackgroundFreeze = false
        JBBridgeSetLockdownBackgroundFrozen(false)
        restoreBgTerminatedActiveTabIfNeeded()
        reconcileAutoLowPowerMode()
        if hasOffscreenLiveLockedTabs(),
           (Date().timeIntervalSince1970 - lastForegroundJetsamApplyAt) >= 8.0 {
            applyForegroundJetsamProtectionSoon()
        }
    }

    @objc private func handleWillTerminate() {
        JBLifecycleTracker.shared.markWillTerminate()
        reconcileAutoLowPowerMode(immediateRestore: true, forceRestore: true)
        flushPersistentDataStoreCookies()
        BrowserConfig.flushPendingSave()
        HistoryStore.shared.flushPendingSave()
    }

    private func cancelPendingLowPowerRestore() {
        pendingLowPowerRestoreWorkItem?.cancel()
        pendingLowPowerRestoreWorkItem = nil
        if lowPowerRestoreBgTask != .invalid {
            UIApplication.shared.endBackgroundTask(lowPowerRestoreBgTask)
            lowPowerRestoreBgTask = .invalid
        }
    }

    private func shouldEnableAutoLowPowerModeNow() -> (needed: Bool, host: String, isIncognito: Bool) {
        guard UIApplication.shared.applicationState == .active,
              let tab = currentTab,
              !tab.isStartPage else {
            return (false, "", false)
        }
        if tab.isHibernated && webViews[tab.id] == nil {
            return (false, "", tab.isIncognitoSpace)
        }
        let liveURLStr = currentWebView?.url?.absoluteString ?? tab.urlString
        let host = JBURLHelper.hostKey(liveURLStr)
        guard !host.isEmpty else { return (false, "", tab.isIncognitoSpace) }
        let enabledForSite = (config.siteOverrides[host]?.autoLowPowerMode == true)
        return (enabledForSite, host, tab.isIncognitoSpace)
    }

    private func setLowPowerModeWithLog(_ enabled: Bool, context: String) -> Bool {
        var detail: NSString? = nil
        let ok = JBSetLowPowerModeEnabledWithDetail(enabled, &detail)
        let action = enabled ? "ON" : "OFF"
        if ok {
            JBLog("POWER", "Auto-LPM -> \(action) \(context) ok=true")
        } else {
            let errText = ((detail as String?) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            JBLog("POWER", "Auto-LPM -> \(action) \(context) ok=false err=\(errText.isEmpty ? "unknown" : errText)")
        }
        return ok
    }

    func reconcileAutoLowPowerMode(immediateRestore: Bool = false, forceRestore: Bool = false) {
        let check = shouldEnableAutoLowPowerModeNow()
        if !forceRestore && check.needed {
            cancelPendingLowPowerRestore()
            if !ProcessInfo.processInfo.isLowPowerModeEnabled {
                let ok = setLowPowerModeWithLog(true, context: "host=\(logSafeHostLiteral(check.host, isIncognito: check.isIncognito))")
                if ok {
                    didBrowserEnableLowPowerMode = true
                }
            }
            return
        }

        guard didBrowserEnableLowPowerMode else {
            cancelPendingLowPowerRestore()
            return
        }

        if immediateRestore {
            cancelPendingLowPowerRestore()
            _ = setLowPowerModeWithLog(false, context: "(immediate)")
            didBrowserEnableLowPowerMode = false
            return
        }

        // 8-second debounce before restoring LPM off (zero flicker when briefly switching tabs/apps)
        cancelPendingLowPowerRestore()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.pendingLowPowerRestoreWorkItem = nil
            defer {
                if self.lowPowerRestoreBgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(self.lowPowerRestoreBgTask)
                    self.lowPowerRestoreBgTask = .invalid
                }
            }
            guard self.didBrowserEnableLowPowerMode,
                  !self.shouldEnableAutoLowPowerModeNow().needed else {
                return
            }
            _ = self.setLowPowerModeWithLog(false, context: "(restored)")
            self.didBrowserEnableLowPowerMode = false
        }
        pendingLowPowerRestoreWorkItem = work

        if UIApplication.shared.applicationState != .active {
            lowPowerRestoreBgTask = UIApplication.shared.beginBackgroundTask(withName: "JBAutoLPMRestore") { [weak self] in
                guard let self = self else { return }
                self.pendingLowPowerRestoreWorkItem?.cancel()
                self.pendingLowPowerRestoreWorkItem = nil
                if self.didBrowserEnableLowPowerMode && !self.shouldEnableAutoLowPowerModeNow().needed {
                    _ = self.setLowPowerModeWithLog(false, context: "(bg_expire)")
                    self.didBrowserEnableLowPowerMode = false
                }
                if self.lowPowerRestoreBgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(self.lowPowerRestoreBgTask)
                    self.lowPowerRestoreBgTask = .invalid
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0, execute: work)
    }

    func restoreBgTerminatedActiveTabIfNeeded() {
        guard let tab = currentTab,
              !tab.isStartPage,
              webViews[tab.id] == nil else {
            if let curId = currentTab?.id, bgTerminatedActiveTabId == curId {
                bgTerminatedActiveTabId = nil
            }
            return
        }
        guard bgTerminatedActiveTabId == tab.id else {
            return
        }
        if tab.isIncognitoSpace && PrivacyLockManager.shared.isIncognitoAccessBlockedNow {
            return
        }
        bgTerminatedActiveTabId = nil
        crashedReloadOnceSet.remove(tab.id)
        let host = JBURLHelper.hostKey(tab.urlString)
        let logHost = tab.isIncognitoSpace ? "incognito" : (host.isEmpty ? "-" : host)
        JBLog("FG", "Restoring active tab host=\(logHost) reason=bg_terminated")
        renderActiveTab(keepHibernatedStandby: false)
        refreshAddressBarState()
    }
}
