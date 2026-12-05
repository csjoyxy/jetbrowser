import UIKit
import SwiftUI
import WebKit
import Security
import UniformTypeIdentifiers

// MARK: - BrowserViewController + Control Center & Site Policy

extension BrowserViewController {
    func presentMoreControlSheet() {
        let wv = currentWebView
        let liveURLStr = (currentTab?.isStartPage == true)
            ? ""
            : (wv?.url?.absoluteString ?? currentTab?.urlString ?? "")
        let host = JBURLHelper.hostKey(liveURLStr)
        let rawTitle = (wv?.title ?? currentTab?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = host.isEmpty ? "JetBrowser 控制中心" : (rawTitle.isEmpty ? host : rawTitle)
        let subtitle = host.isEmpty ? "0 MB 原生起始页 · WebKit ES2026 软内核" : liveURLStr

        let headerIcon: JBGlassSheetController.HeaderIcon = host.isEmpty
            ? .symbol(
                name: "sparkles",
                top: UIColor(red: 0.14, green: 0.45, blue: 0.96, alpha: 1),
                bottom: UIColor(red: 0.08, green: 0.30, blue: 0.78, alpha: 1)
            )
            : .siteTitle(displayTitle, seedKey: host)

        let effectiveEnforceLockdown = shouldEnforceLockdown(forURL: liveURLStr)

        let chips: [JBGlassChipItem] = [
            JBGlassChipItem(
                symbol: config.activeSpace.symbolName,
                text: config.activeSpace.shortTitle,
                tint: config.activeSpace.isIncognito ? .systemPurple : .systemBlue
            ),
            JBGlassChipItem(
                symbol: "cpu",
                text: "ES2026",
                tint: .systemTeal
            ),
            JBGlassChipItem(
                symbol: effectiveEnforceLockdown ? "lock.shield.fill" : "bolt.shield.fill",
                text: effectiveEnforceLockdown ? "锁定沙盒" : "白名单满血",
                tint: effectiveEnforceLockdown ? .systemOrange : .systemGreen
            )
        ]

        let hasLivePage = !liveURLStr.isEmpty
        let existingBM = hasLivePage ? BookmarkSyncEngine.shared.findBookmark(byURL: liveURLStr) : nil
        let curUA = WebCompatEngine.effectiveUAMode(
            forURL: liveURLStr,
            defaultMode: config.defaultUAMode,
            siteOverrides: config.siteOverrides
        )
        let toggleUATarget: UAMode = (curUA == .desktopMac) ? .safari18Mobile : .desktopMac
        let isPageTranslated = hasLivePage && PageTranslationEngine.shared.isTranslated(webView: wv)
        let curTranslateMode = PageTranslationEngine.shared.activeMode(
            for: wv,
            fallback: config.effectiveTranslateDisplayMode
        )

        let tiles: [JBGlassTileItem] = [
            JBGlassTileItem(
                symbol: existingBM != nil ? "star.fill" : "star",
                title: existingBM != nil ? "已收藏" : "收藏网页",
                subtitle: existingBM != nil ? "点按移除" : "云端同步",
                tint: .systemOrange,
                isActive: existingBM != nil,
                isEnabled: hasLivePage
            ) { [weak self] in
                guard let self = self, hasLivePage else { return }
                if let bm = existingBM {
                    BookmarkSyncEngine.shared.deleteNode(id: bm.id)
                    JBToastBanner.show(in: self.view, message: "已移除书签", symbol: "bookmark.slash", tint: .systemOrange)
                } else {
                    BookmarkSyncEngine.shared.addOrUpdateBookmark(
                        title: rawTitle.isEmpty ? host : rawTitle,
                        urlString: liveURLStr,
                        isFavorite: true
                    )
                    JBToastBanner.show(in: self.view, message: "已加入收藏并排队同步", symbol: "star.fill", tint: .systemOrange)
                }
            },
            JBGlassTileItem(
                symbol: isPageTranslated ? "character.bubble.fill" : "character.bubble",
                title: isPageTranslated ? "还原原文" : "网页翻译",
                subtitle: isPageTranslated ? "当前\(curTranslateMode.shortTitle)" : curTranslateMode.shortTitle,
                tint: .systemBlue,
                isActive: isPageTranslated,
                isEnabled: hasLivePage
            ) { [weak self] in
                self?.togglePageTranslationOnCurrentTab()
            },
            JBGlassTileItem(
                symbol: curUA == .desktopMac ? "desktopcomputer" : "iphone",
                title: curUA == .desktopMac ? "桌面模式" : "移动模式",
                subtitle: curUA == .desktopMac ? "切回移动" : "切换桌面",
                tint: .systemIndigo,
                isActive: curUA == .desktopMac,
                isEnabled: hasLivePage
            ) { [weak self] in
                self?.setSiteUAMode(host: host, mode: toggleUATarget)
            },
            JBGlassTileItem(
                symbol: "doc.text.magnifyingglass",
                title: "页内查找",
                subtitle: "高亮定位",
                tint: .systemTeal,
                isActive: !findBar.isHidden,
                isEnabled: hasLivePage
            ) { [weak self] in
                self?.findBar.activate()
            }
        ]

        var sections: [[JBGlassRowItem]] = []

        if hasLivePage, let pageURL = URL(string: liveURLStr) {
            let purifierOn = DOMPurifier.isPurifierActive(
                forURL: liveURLStr,
                globalEnabled: config.domPurifierEnabled,
                siteOverrides: config.siteOverrides
            )
            let siteAllowsPopups = config.siteOverrides[host]?.allowPopups ?? false
            let siteAutoTrans = config.siteOverrides[host]?.autoTranslate ?? false
            let flippedTransMode: TranslateDisplayMode = (curTranslateMode == .bilingual) ? .targetOnly : .bilingual

            var pageRows: [JBGlassRowItem] = [
                JBGlassRowItem(
                    symbol: "arrow.clockwise",
                    tint: .systemBlue,
                    title: "刷新当前网页",
                    trailingText: host
                ) { [weak self] in
                    self?.currentWebView?.reload()
                },
                JBGlassRowItem(
                    symbol: "text.bubble.fill",
                    tint: .systemBlue,
                    title: "切换翻译显示样式",
                    trailingText: "\(curTranslateMode.shortTitle) → \(flippedTransMode.shortTitle)"
                ) { [weak self] in
                    self?.switchPageTranslationModeOnCurrentTab(to: flippedTransMode)
                },
                JBGlassRowItem(
                    symbol: "globe",
                    tint: .systemTeal,
                    title: "此域名自动翻译外文",
                    trailingText: siteAutoTrans ? "自动翻译" : "手动触发",
                    isSelected: siteAutoTrans
                ) { [weak self] in
                    self?.setSiteAutoTranslate(host: host, enabled: !siteAutoTrans)
                },
                JBGlassRowItem(
                    symbol: "square.and.arrow.up",
                    tint: .systemBlue,
                    title: "分享或拷贝链接"
                ) { [weak self] in
                    self?.presentSystemShare(items: [pageURL])
                },
                JBGlassRowItem(
                    symbol: "safari.fill",
                    tint: .systemTeal,
                    title: "用外部浏览器接力",
                    trailingText: "Reynard / Safari",
                    showsChevron: true
                ) { [weak self] in
                    self?.presentExternalBrowserPicker(for: pageURL)
                },
                JBGlassRowItem(
                    symbol: "uiwindow.split.2x1",
                    tint: .systemBlue,
                    title: "允许此站点新窗口弹窗",
                    trailingText: siteAllowsPopups ? "始终允许" : "跟随全局",
                    isSelected: siteAllowsPopups
                ) { [weak self] in
                    self?.setSiteAllowPopups(host: host, allow: !siteAllowsPopups)
                },
                JBGlassRowItem(
                    symbol: "sparkles",
                    tint: .systemGreen,
                    title: "DOM 空白框净化",
                    trailingText: purifierOn ? "已开启" : "已暂停",
                    isSelected: purifierOn
                ) { [weak self] in
                    self?.toggleSitePurifier(host: host)
                },
                JBGlassRowItem(
                    symbol: effectiveEnforceLockdown ? "lock.shield.fill" : "bolt.shield.fill",
                    tint: effectiveEnforceLockdown ? .systemOrange : .systemGreen,
                    title: effectiveEnforceLockdown ? "加入锁定模式例外白名单" : "移出例外白名单（恢复锁定）",
                    trailingText: effectiveEnforceLockdown ? "当前锁定沙盒" : "当前白名单满血",
                    isSelected: !effectiveEnforceLockdown
                ) { [weak self] in
                    self?.toggleDomainLockdownWhitelist(host: host, currentlyLocked: effectiveEnforceLockdown)
                },
                JBGlassRowItem(
                    symbol: "moon.zzz.fill",
                    tint: .systemOrange,
                    title: "立即强制脱水当前页（0 MB 挂起）",
                    trailingText: "释放 WebContent"
                ) { [weak self] in
                    self?.forceDehydrateCurrentTab()
                }
            ]

            if config.addressBarPosition == .bottom {
                pageRows.append(
                    JBGlassRowItem(
                        symbol: isAddressBarMinimized ? "rectangle.bottomthird.inset.filled" : "chevron.down.circle.fill",
                        tint: .systemTeal,
                        title: isAddressBarMinimized ? "展开底部完整地址栏" : "收缩底栏为极窄域名条"
                    ) { [weak self] in
                        guard let self = self else { return }
                        self.setAddressBarMinimized(!self.isAddressBarMinimized, animated: true)
                    }
                )
            }

            if curUA != .nativeIOS16 {
                pageRows.append(
                    JBGlassRowItem(
                        symbol: "iphone.radiowaves.left.and.right",
                        tint: .systemIndigo,
                        title: "此域名回退原生 iOS UA",
                        trailingText: curUA.shortLabel
                    ) { [weak self] in
                        self?.setSiteUAMode(host: host, mode: .nativeIOS16)
                    }
                )
            } else {
                let restoreMode: UAMode = (config.defaultUAMode == .nativeIOS16) ? .safari18Mobile : config.defaultUAMode
                pageRows.append(
                    JBGlassRowItem(
                        symbol: "iphone.radiowaves.left.and.right",
                        tint: .systemIndigo,
                        title: "此域名恢复伪装 UA",
                        trailingText: "→ \(restoreMode.shortLabel)"
                    ) { [weak self] in
                        self?.setSiteUAMode(host: host, mode: restoreMode)
                    }
                )
            }
            sections.append(pageRows)

            let menuCmds = UserscriptManager.shared.menuCommands(for: wv)
            if !menuCmds.isEmpty {
                let scriptRows = menuCmds.map { cmd in
                    JBGlassRowItem(
                        symbol: "bolt.fill",
                        tint: .systemOrange,
                        title: cmd.caption,
                        trailingText: "油猴命令"
                    ) { [weak wv] in
                        UserscriptManager.shared.invokeMenuCommand(cmd, on: wv)
                    }
                }
                sections.append(scriptRows)
            }
        }

        let enabledScriptsCount = UserscriptManager.shared.scripts.filter(\.isEnabled).count
        let hubRows: [JBGlassRowItem] = [
            JBGlassRowItem(
                symbol: "icloud.and.arrow.up",
                tint: .systemTeal,
                title: "书签与云端同步",
                trailingText: "GitHub / Safari",
                showsChevron: true
            ) { [weak self] in
                self?.presentBookmarkHub()
            },
            JBGlassRowItem(
                symbol: "clock.arrow.circlepath",
                tint: .systemBlue,
                title: "历史记录与文件下载",
                trailingText: "\(HistoryStore.shared.entries.count) 条",
                showsChevron: true
            ) { [weak self] in
                self?.presentHistoryAndDownloads(initialTab: 0)
            },
            JBGlassRowItem(
                symbol: "curlybraces.square.fill",
                tint: .systemOrange,
                title: "油猴脚本管理器 (.user.js)",
                trailingText: "\(enabledScriptsCount) 启用",
                showsChevron: true
            ) { [weak self] in
                self?.presentUserscriptsHub()
            },
            JBGlassRowItem(
                symbol: "gearshape.fill",
                tint: .systemIndigo,
                title: "设置与内存守护",
                trailingText: "v\(JB_VERSION)",
                showsChevron: true
            ) { [weak self] in
                self?.presentGlobalSettings()
            }
        ]
        sections.append(hubRows)

        let livePageURL = hasLivePage ? URL(string: liveURLStr) : nil
        let liveScheme = livePageURL?.scheme?.lowercased() ?? ""
        let isHTTPPage = hasLivePage && (liveScheme == "http" || liveScheme == "https") && !host.isEmpty
        let pageZoomItem: JBGlassPageZoomItem? = hasLivePage ? JBGlassPageZoomItem(
            initialPercent: isHTTPPage ? sitePageZoomPercent(for: livePageURL) : 100,
            isEnabled: isHTTPPage,
            onStep: { [weak self] delta in
                self?.stepCurrentSitePageZoom(delta: delta) ?? 100
            },
            onReset: { [weak self] in
                self?.resetCurrentSitePageZoom() ?? 100
            }
        ) : nil

        let sheet = JBGlassSheetController(
            icon: headerIcon,
            title: displayTitle,
            subtitle: subtitle,
            chips: chips,
            tiles: tiles,
            pageZoomItem: pageZoomItem,
            sections: sections
        )
        present(sheet, animated: false)
    }

    func togglePageTranslationOnCurrentTab() {
        guard currentTab?.isStartPage == false, let wv = currentWebView else { return }
        PageTranslationEngine.shared.toggleTranslation(on: wv, config: config) { [weak self] active, msg in
            guard let self = self else { return }
            self.refreshAddressBarState()
            if let msg = msg, !msg.isEmpty {
                JBToastBanner.show(
                    in: self.view,
                    message: msg,
                    symbol: active ? "character.bubble.fill" : "arrow.uturn.backward.circle.fill",
                    tint: active ? .systemBlue : .secondaryLabel
                )
            }
        }
    }

    func switchPageTranslationModeOnCurrentTab(to mode: TranslateDisplayMode) {
        config.effectiveTranslateDisplayMode = mode
        config.save()
        guard currentTab?.isStartPage == false, let wv = currentWebView else {
            refreshAddressBarState()
            return
        }
        PageTranslationEngine.shared.switchDisplayMode(on: wv, to: mode, config: config) { [weak self] active, msg in
            guard let self = self else { return }
            self.refreshAddressBarState()
            if let msg = msg, !msg.isEmpty {
                JBToastBanner.show(
                    in: self.view,
                    message: msg,
                    symbol: active ? "character.bubble.fill" : "exclamationmark.triangle.fill",
                    tint: active ? .systemBlue : .systemOrange
                )
            }
        }
    }

    func restorePageTranslationOnCurrentTab() {
        guard let wv = currentWebView else { return }
        PageTranslationEngine.shared.restoreOriginal(on: wv) { [weak self] in
            guard let self = self else { return }
            self.refreshAddressBarState()
            JBToastBanner.show(in: self.view, message: "已还原网页原文", symbol: "arrow.uturn.backward.circle.fill")
        }
    }

    func toggleTranslateProviderQuick() {
        let next: TranslateProvider = (config.effectiveTranslateProvider == .freeAggregator)
            ? .openAICompatible
            : .freeAggregator
        if next == .openAICompatible && config.effectiveOpenAIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            JBToastBanner.show(
                in: view,
                message: "请先在「设置 → 网页翻译引擎」填写 OpenAI API Key",
                symbol: "key.fill",
                tint: .systemOrange
            )
            presentGlobalSettings()
            return
        }
        config.effectiveTranslateProvider = next
        config.save()
        refreshAddressBarState()
        if let wv = currentWebView, PageTranslationEngine.shared.isTranslated(webView: wv) {
            let curMode = PageTranslationEngine.shared.activeMode(for: wv, fallback: config.effectiveTranslateDisplayMode)
            PageTranslationEngine.shared.restoreOriginal(on: wv) { [weak self, weak wv] in
                guard let self = self, let wv = wv else { return }
                PageTranslationEngine.shared.activateTranslation(on: wv, mode: curMode, config: self.config) { [weak self] _, _ in
                    self?.refreshAddressBarState()
                }
            }
        }
        JBToastBanner.show(
            in: view,
            message: "已切换为「\(next.shortTitle)」",
            symbol: "bolt.horizontal.circle.fill",
            tint: .systemBlue
        )
    }

    private func setSiteAutoTranslate(host: String, enabled: Bool) {
        guard !host.isEmpty else { return }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.autoTranslate = enabled ? true : nil
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()
        if enabled, let wv = currentWebView, !PageTranslationEngine.shared.isTranslated(webView: wv) {
            PageTranslationEngine.shared.activateTranslation(
                on: wv,
                mode: config.effectiveTranslateDisplayMode,
                config: config
            ) { [weak self] _, _ in
                self?.refreshAddressBarState()
            }
        }
        JBToastBanner.show(
            in: view,
            message: enabled ? "已开启 \(host) 自动外文翻译" : "\(host) 已恢复手动触发翻译",
            symbol: "globe",
            tint: enabled ? .systemTeal : .systemBlue
        )
    }

    private func setSiteUAMode(host: String, mode: UAMode) {
        guard !host.isEmpty else { return }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.uaMode = (mode == config.defaultUAMode) ? "inherit" : mode.rawValue
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()

        if let wv = currentWebView {
            wv.customUserAgent = WebCompatEngine.customUserAgentString(for: mode)
            wv.reload()
        }
        JBToastBanner.show(in: view, message: "\(host) 已切换为 \(mode.shortLabel)", symbol: "desktopcomputer", tint: .systemIndigo)
    }

    private func toggleSitePurifier(host: String) {
        guard !host.isEmpty else { return }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.domPurifierDisabled.toggle()
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()

        if let wv = currentWebView {
            injectConfiguredScriptsAndRules(into: wv.configuration.userContentController, forURL: wv.url?.absoluteString)
            wv.reload()
        }
    }

    private func setSiteLockdown(host: String, policy: String) {
        guard !host.isEmpty else { return }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.lockdownMode = policy
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()
        currentWebView?.reload()
        JBToastBanner.show(
            in: view,
            message: "\(host)：\(JBLockdownPolicy.siteTitle(for: policy))",
            symbol: "lock.shield.fill",
            tint: .systemOrange
        )
    }

    func setSiteAllowPopups(host: String, allow: Bool) {
        guard !host.isEmpty else { return }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.allowPopups = allow ? true : nil
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()
        JBToastBanner.show(
            in: view,
            message: allow ? "已始终允许 \(host) 打开新窗口" : "\(host) 已恢复默认弹窗策略",
            symbol: allow ? "checkmark.shield.fill" : "hand.raised.fill",
            tint: allow ? .systemGreen : .systemBlue
        )
    }

    // MARK: - Per-Site Page Zoom (WKWebView.pageZoom)

    private static let pageZoomPresets: [Int] = [50, 75, 85, 100, 115, 125, 150]

    func sitePageZoomPercent(for url: URL?) -> Int {
        guard let url = url,
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https") else {
            return 100
        }
        let host = JBURLHelper.hostKey(url.absoluteString)
        guard !host.isEmpty,
              let raw = config.siteOverrides[host]?.pageZoomPercent,
              Self.pageZoomPresets.contains(raw) else {
            return 100
        }
        return raw
    }

    func applyPageZoom(to webView: WKWebView, url: URL?) {
        let percent = sitePageZoomPercent(for: url)
        let target = CGFloat(percent) / 100.0
        if abs(webView.pageZoom - target) > 0.001 {
            webView.pageZoom = target
        }
    }

    @discardableResult
    func updateCurrentSitePageZoom(to percent: Int) -> Int {
        let clampedPercent = Self.pageZoomPresets.contains(percent) ? percent : 100
        let fallbackURL = (currentTab?.isStartPage == false) ? URL(string: currentTab?.urlString ?? "") : nil
        let targetURL = currentWebView?.url ?? fallbackURL
        guard let url = targetURL,
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https") else {
            return 100
        }
        let host = JBURLHelper.hostKey(url.absoluteString)
        guard !host.isEmpty else { return 100 }

        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.pageZoomPercent = (clampedPercent == 100) ? nil : clampedPercent
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()

        if let curWV = currentWebView {
            applyPageZoom(to: curWV, url: curWV.url ?? url)
        }
        for (tid, wv) in webViews {
            let tabURL = config.tabs.first(where: { $0.id == tid }).flatMap { URL(string: $0.urlString) }
            if let liveOrTabURL = wv.url ?? tabURL,
               JBURLHelper.hostKey(liveOrTabURL.absoluteString) == host {
                applyPageZoom(to: wv, url: liveOrTabURL)
            }
        }
        return clampedPercent
    }

    @discardableResult
    func stepCurrentSitePageZoom(delta: Int) -> Int {
        let fallbackURL = (currentTab?.isStartPage == false) ? URL(string: currentTab?.urlString ?? "") : nil
        let cur = sitePageZoomPercent(for: currentWebView?.url ?? fallbackURL)
        let curIdx = Self.pageZoomPresets.firstIndex(of: cur) ?? Self.pageZoomPresets.firstIndex(of: 100) ?? 3
        let nextIdx = max(0, min(Self.pageZoomPresets.count - 1, curIdx + delta))
        return updateCurrentSitePageZoom(to: Self.pageZoomPresets[nextIdx])
    }

    @discardableResult
    func resetCurrentSitePageZoom() -> Int {
        return updateCurrentSitePageZoom(to: 100)
    }
}
