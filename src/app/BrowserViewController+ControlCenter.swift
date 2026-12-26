import UIKit
import SwiftUI
import WebKit
import Security
import UniformTypeIdentifiers

// MARK: - BrowserViewController + Control Center & Site Policy

extension BrowserViewController {
    func presentMoreControlSheet(startAtSiteSettings: Bool = false) {
        dismissFloatingZoomPill(animated: false)
        let wv = currentWebView
        let liveURLStr = (currentTab?.isStartPage == true)
            ? ""
            : (wv?.url?.absoluteString ?? currentTab?.urlString ?? "")
        let host = JBURLHelper.hostKey(liveURLStr)
        let rawTitle = (wv?.title ?? currentTab?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = host.isEmpty ? "JetBrowser" : host

        let headerIcon: JBGlassSheetController.HeaderIcon = host.isEmpty
            ? .symbol(
                name: "sparkles",
                top: UIColor(red: 0.14, green: 0.45, blue: 0.96, alpha: 1),
                bottom: UIColor(red: 0.08, green: 0.30, blue: 0.78, alpha: 1)
            )
            : .siteTitle(rawTitle.isEmpty ? host : rawTitle, seedKey: host)

        let hasLivePage = !liveURLStr.isEmpty
        let pageURL = hasLivePage ? URL(string: liveURLStr) : nil
        let pageScheme = pageURL?.scheme?.lowercased() ?? ""
        let isHTTPPage = hasLivePage && (pageScheme == "http" || pageScheme == "https") && !host.isEmpty

        let existingBM = hasLivePage ? BookmarkSyncEngine.shared.findBookmark(byURL: liveURLStr) : nil
        let buildPrimaryChips: () -> [JBGlassChipItem] = { [weak self] in
            guard let self = self, isHTTPPage else { return [] }
            var result: [JBGlassChipItem] = []
            let curUA = WebCompatEngine.effectiveUAMode(
                forURL: liveURLStr,
                defaultMode: self.config.defaultUAMode,
                siteOverrides: self.config.siteOverrides
            )
            if curUA == .desktopMac {
                result.append(JBGlassChipItem(symbol: "desktopcomputer", text: "桌面", tint: .systemIndigo))
            } else if curUA == .nativeIOS16 {
                result.append(JBGlassChipItem(symbol: "iphone.radiowaves.left.and.right", text: "原生UA", tint: .systemTeal))
            }
            if !self.shouldEnforceLockdown(forURL: liveURLStr) {
                result.append(JBGlassChipItem(symbol: "bolt.shield.fill", text: "白名单", tint: .systemGreen))
            }
            let zoomPct = self.sitePageZoomPercent(for: pageURL)
            if zoomPct != 100 {
                result.append(JBGlassChipItem(symbol: "textformat.size", text: "\(zoomPct)%", tint: .systemBlue))
            }
            let isTempRevealed = self.currentTab.map { self.appModeTemporarilyRevealedTabIds.contains($0.id) } ?? false
            if self.isAppModeActive || isTempRevealed {
                result.append(JBGlassChipItem(symbol: "app.fill", text: "应用模式", tint: .systemPurple))
            }
            return result
        }

        let tiles: [JBGlassTileItem] = [
            JBGlassTileItem(
                symbol: existingBM != nil ? "star.fill" : "star",
                title: existingBM != nil ? "已收藏" : "收藏网页",
                tint: .systemOrange,
                isActive: existingBM != nil,
                isEnabled: hasLivePage
            ) { [weak self] in
                guard let self = self, hasLivePage else { return }
                if let bm = existingBM {
                    BookmarkSyncEngine.shared.deleteNode(id: bm.id)
                    JBToastBanner.show(in: self.view, message: "已移除书签", symbol: "bookmark.slash", tint: .systemOrange)
                } else {
                    if let saved = BookmarkSyncEngine.shared.addOrUpdateBookmark(
                        title: rawTitle.isEmpty ? host : rawTitle,
                        urlString: liveURLStr,
                        isFavorite: true
                    ) {
                        let folderPath = BookmarkSyncEngine.shared.folderDisplayPath(forParentId: saved.parentId)
                        let msg = (saved.parentId == nil) ? "已添加到书签" : "已保存到「\(folderPath)」"
                        JBToastBanner.show(
                            in: self.view,
                            message: msg,
                            symbol: "star.fill",
                            tint: .systemOrange,
                            duration: 3.8,
                            actionTitle: "修改文件夹"
                        ) { [weak self] in
                            self?.presentBookmarkFolderPicker(forBookmarkId: saved.id)
                        }
                    }
                }
            },
            JBGlassTileItem(
                symbol: "square.and.arrow.up",
                title: "分享/拷贝",
                tint: .systemBlue,
                isEnabled: pageURL != nil
            ) { [weak self] in
                if let url = pageURL {
                    self?.presentSystemShare(items: [url])
                }
            },
            JBGlassTileItem(
                symbol: "doc.text.magnifyingglass",
                title: "页内查找",
                tint: .systemTeal,
                isActive: !findBar.isHidden,
                isEnabled: hasLivePage
            ) { [weak self] in
                self?.findBar.activate()
            },
            JBGlassTileItem(
                symbol: "safari.fill",
                title: "外部接力",
                tint: .systemIndigo,
                isEnabled: pageURL != nil
            ) { [weak self] in
                if let url = pageURL {
                    self?.presentExternalBrowserPicker(for: url)
                }
            }
        ]

        let buildPrimarySections: () -> [[JBGlassRowItem]] = { [weak self] in
            guard let self = self else { return [] }
            let curZoom = isHTTPPage ? self.sitePageZoomPercent(for: pageURL) : 100
            let chipCount = buildPrimaryChips().count
            let siteStatus: String = {
                if !isHTTPPage { return "仅网页可用" }
                return chipCount > 0 ? "\(chipCount) 项已启用" : "默认"
            }()

            var sections: [[JBGlassRowItem]] = []
            if self.isAppModeActive {
                sections.append([
                    JBGlassRowItem(
                        symbol: "dock.rectangle",
                        tint: .systemPurple,
                        title: "临时显示地址栏",
                        dismissesSheet: true
                    ) { [weak self] in
                        guard let self = self, let tid = self.currentTab?.id else { return }
                        self.appModeTemporarilyRevealedTabIds.insert(tid)
                        self.reconcileAppModePresentation(animated: true)
                        JBToastBanner.show(
                            in: self.view,
                            message: "已临时显示地址栏（可在控制中心恢复）",
                            symbol: "dock.rectangle",
                            tint: .systemPurple
                        )
                    },
                    JBGlassRowItem(
                        symbol: "magnifyingglass",
                        tint: .systemBlue,
                        title: "输入网址 / 搜索",
                        dismissesSheet: true
                    ) { [weak self] in
                        self?.presentAddressOmnibar()
                    },
                    JBGlassRowItem(
                        symbol: "arrow.clockwise",
                        tint: .systemTeal,
                        title: "刷新页面",
                        isEnabled: hasLivePage,
                        dismissesSheet: true
                    ) { [weak self] in
                        guard let self = self, let wv = self.currentWebView else { return }
                        self.errorOverlay.isHidden = true
                        wv.reload()
                        self.refreshAddressBarState()
                    },
                    JBGlassRowItem(
                        symbol: "character.bubble",
                        tint: .systemIndigo,
                        title: "切换网页翻译",
                        isEnabled: isHTTPPage,
                        dismissesSheet: true
                    ) { [weak self] in
                        self?.togglePageTranslationOnCurrentTab()
                    },
                    JBGlassRowItem(
                        symbol: "square.on.square",
                        tint: .systemOrange,
                        title: "标签页总览与分身",
                        dismissesSheet: true
                    ) { [weak self] in
                        self?.presentTabSwitcher()
                    }
                ])
            } else if let tid = self.currentTab?.id,
                      self.appModeTemporarilyRevealedTabIds.contains(tid) {
                sections.append([
                    JBGlassRowItem(
                        symbol: "arrow.up.left.and.arrow.down.right",
                        tint: .systemPurple,
                        title: "回到应用模式（隐藏底栏）",
                        dismissesSheet: true
                    ) { [weak self] in
                        guard let self = self else { return }
                        self.appModeTemporarilyRevealedTabIds.remove(tid)
                        self.reconcileAppModePresentation(animated: true)
                    }
                ])
            }

            sections.append([
                JBGlassRowItem(
                    symbol: "textformat.size",
                    tint: .systemBlue,
                    title: "页面缩放",
                    trailingText: isHTTPPage ? "\(curZoom)%" : "—",
                    isSelected: isHTTPPage && curZoom != 100,
                    showsChevron: isHTTPPage && curZoom == 100,
                    isEnabled: isHTTPPage
                ) { [weak self] in
                    self?.presentFloatingZoomPill()
                },
                JBGlassRowItem(
                    symbol: "slider.horizontal.3",
                    tint: .systemIndigo,
                    title: "网站设置",
                    trailingText: siteStatus,
                    showsChevron: true,
                    isEnabled: isHTTPPage,
                    opensSecondaryPage: true
                ) {},
                JBGlassRowItem(
                    symbol: "leaf.fill",
                    tint: .systemGreen,
                    title: "一键无损内存瘦身",
                    trailingText: "不重载降内存",
                    dismissesSheet: true
                ) { [weak self] in
                    self?.performLosslessMemoryTrim(deep: true, reason: "manual_cc", showToast: true)
                }
            ])
            return sections
        }

        let quickTools: [JBGlassQuickToolItem] = [
            JBGlassQuickToolItem(
                symbol: "icloud.and.arrow.up",
                title: "书签",
                tint: .systemTeal
            ) { [weak self] in
                self?.presentBookmarkHub()
            },
            JBGlassQuickToolItem(
                symbol: "clock.arrow.circlepath",
                title: "历史与下载",
                tint: .systemBlue
            ) { [weak self] in
                self?.presentHistoryAndDownloads(initialTab: 0)
            },
            JBGlassQuickToolItem(
                symbol: "curlybraces.square.fill",
                title: "油猴脚本",
                tint: .systemOrange
            ) { [weak self] in
                self?.presentUserscriptsHub()
            },
            JBGlassQuickToolItem(
                symbol: "gearshape.fill",
                title: "全局设置",
                tint: .systemIndigo
            ) { [weak self] in
                self?.presentGlobalSettings()
            }
        ]

        let secondaryPage: JBGlassSecondaryPage? = isHTTPPage ? JBGlassSecondaryPage(
            title: "网站设置",
            subtitle: host
        ) { [weak self] in
            guard let self = self else { return [] }
            let curUA = WebCompatEngine.effectiveUAMode(
                forURL: liveURLStr,
                defaultMode: self.config.defaultUAMode,
                siteOverrides: self.config.siteOverrides
            )
            let isDesktop = (curUA == .desktopMac)
            let restoreMode: UAMode = (self.config.defaultUAMode == .nativeIOS16) ? .safari18Mobile : self.config.defaultUAMode
            let siteAutoOverride = self.config.siteOverrides[host]?.autoTranslate
            let siteAutoTrans = PageTranslationEngine.shouldAutoTranslate(forURL: liveURLStr, config: self.config)
            let siteAutoSubtitle: String = {
                if let ov = siteAutoOverride {
                    if ov { return "已为此域名单独开启" }
                    return self.config.isAutoTranslateEnabled ? "已为此域名单独关闭（覆盖全局）" : "已为此域名单独关闭"
                }
                return self.config.isAutoTranslateEnabled ? "跟随全局设置（已开启）" : ""
            }()
            let purifierOn = DOMPurifier.isPurifierActive(
                forURL: liveURLStr,
                globalEnabled: self.config.domPurifierEnabled,
                siteOverrides: self.config.siteOverrides
            )
            let siteAllowsPopups = (self.config.siteOverrides[host]?.allowPopups == true)
            let enforceLockdown = self.shouldEnforceLockdown(forURL: liveURLStr)
            let globalCompatOn = self.config.webCompatEnabled
            let compatEnabled = globalCompatOn && (self.config.siteOverrides[host]?.webCompatDisabled != true)
            let siteAutoLPM = (self.config.siteOverrides[host]?.autoLowPowerMode == true)
            let spaceAppOn = self.config.spaceAppModeEnabled(for: self.config.activeSpaceId)
            let siteAppOverride = self.config.siteOverrides[host]?.appMode
            let effectiveSiteApp = siteAppOverride ?? spaceAppOn
            let siteAppSubtitle: String = {
                if let ov = siteAppOverride {
                    if ov { return "已为此域名单独开启" }
                    return spaceAppOn ? "已为此域名单独关闭（覆盖当前空间）" : "已为此域名单独关闭"
                }
                return spaceAppOn ? "跟随当前空间（已开启）" : ""
            }()

            let displayAndPerfGroup: [JBGlassRowItem] = [
                JBGlassRowItem(
                    symbol: "arrow.up.left.and.arrow.down.right",
                    tint: .systemPurple,
                    title: "沉浸式应用模式（隐藏底栏）",
                    subtitle: siteAppSubtitle,
                    toggleState: effectiveSiteApp,
                    dismissesSheet: false
                ) { [weak self] in
                    self?.setSiteAppMode(host: host, enabled: !effectiveSiteApp)
                },
                JBGlassRowItem(
                    symbol: "desktopcomputer",
                    tint: .systemIndigo,
                    title: "桌面版网站",
                    toggleState: isDesktop,
                    dismissesSheet: false
                ) { [weak self] in
                    self?.setSiteUAMode(host: host, mode: isDesktop ? .safari18Mobile : .desktopMac)
                },
                JBGlassRowItem(
                    symbol: "battery.25",
                    tint: .systemYellow,
                    title: "自动低电量模式（防发烫）",
                    subtitle: "访问此站点时自动省电，切走后自动恢复",
                    toggleState: siteAutoLPM,
                    dismissesSheet: false
                ) { [weak self] in
                    self?.setSiteAutoLowPowerMode(host: host, enabled: !siteAutoLPM)
                }
            ]

            var contentAndTranslateGroup: [JBGlassRowItem] = [
                JBGlassRowItem(
                    symbol: "globe",
                    tint: .systemTeal,
                    title: "此域名自动翻译外文",
                    subtitle: siteAutoSubtitle,
                    toggleState: siteAutoTrans,
                    dismissesSheet: false
                ) { [weak self] in
                    self?.setSiteAutoTranslate(host: host, enabled: !siteAutoTrans)
                },
                JBGlassRowItem(
                    symbol: "sparkles",
                    tint: .systemGreen,
                    title: "DOM 空白框净化",
                    toggleState: purifierOn,
                    dismissesSheet: false
                ) { [weak self] in
                    self?.toggleSitePurifier(host: host)
                },
                JBGlassRowItem(
                    symbol: "uiwindow.split.2x1",
                    tint: .systemBlue,
                    title: "允许此站点新窗口弹窗",
                    toggleState: siteAllowsPopups,
                    dismissesSheet: false
                ) { [weak self] in
                    self?.setSiteAllowPopups(host: host, allow: !siteAllowsPopups)
                }
            ]

            let isIncog = (self.currentTab?.isIncognitoSpace == true)
            if !isIncog && isHTTPPage && !host.isEmpty {
                let siteOverride = self.config.siteOverrides[host]
                let siteULink = SiteUniversalLinkOverride.fromStorage(siteOverride?.universalLinkPolicy)
                contentAndTranslateGroup.append(
                    JBGlassRowItem(
                        symbol: "arrow.up.forward.app",
                        tint: .systemIndigo,
                        title: "此站点跳转 App 策略",
                        trailingText: siteULink.displayName,
                        dismissesSheet: false
                    ) { [weak self] in
                        guard let self = self else { return }
                        let current = SiteUniversalLinkOverride.fromStorage(self.config.siteOverrides[host]?.universalLinkPolicy)
                        self.setSiteUniversalLinkPolicy(host: host, overrideValue: current.nextCycled)
                    }
                )
            }

            let lowLevelGroup: [JBGlassRowItem] = [
                JBGlassRowItem(
                    symbol: enforceLockdown ? "lock.shield.fill" : "bolt.shield.fill",
                    tint: enforceLockdown ? .systemOrange : .systemGreen,
                    title: "Lockdown 例外白名单",
                    trailingText: enforceLockdown ? "锁定沙盒" : "满血放行",
                    toggleState: !enforceLockdown,
                    dismissesSheet: false
                ) { [weak self] in
                    self?.toggleDomainLockdownWhitelist(host: host, currentlyLocked: enforceLockdown)
                },
                JBGlassRowItem(
                    symbol: "iphone.radiowaves.left.and.right",
                    tint: .systemIndigo,
                    title: curUA == .nativeIOS16 ? "此域名恢复伪装 UA" : "此域名回退原生 UA",
                    trailingText: curUA == .nativeIOS16 ? "→ \(restoreMode.shortLabel)" : curUA.shortLabel,
                    dismissesSheet: false
                ) { [weak self] in
                    self?.setSiteUAMode(host: host, mode: curUA == .nativeIOS16 ? restoreMode : .nativeIOS16)
                },
                JBGlassRowItem(
                    symbol: "wrench.and.screwdriver.fill",
                    tint: .systemTeal,
                    title: "WebCompat 兼容补丁",
                    subtitle: globalCompatOn ? "" : "全局兼容层已关闭（请先在全局设置开启）",
                    toggleState: compatEnabled,
                    dismissesSheet: false
                ) { [weak self] in
                    self?.toggleSiteWebCompat(host: host)
                },
                JBGlassRowItem(
                    symbol: "bandage.fill",
                    tint: .systemGreen,
                    title: "修复白屏/卡死（清缓存保登录）",
                    trailingText: "仅清缓存与 SW",
                    dismissesSheet: true
                ) { [weak self] in
                    self?.repairCurrentSitePreservingLogin()
                },
                JBGlassRowItem(
                    symbol: "trash.fill",
                    tint: .systemRed,
                    title: "清除整个网站数据",
                    trailingText: "含登录态与存储",
                    isDestructive: true,
                    dismissesSheet: true
                ) { [weak self] in
                    self?.promptClearCurrentSiteAllData()
                },
                JBGlassRowItem(
                    symbol: "moon.zzz.fill",
                    tint: .systemOrange,
                    title: "立即强制脱水当前标签",
                    trailingText: "0 MB 挂起",
                    dismissesSheet: true
                ) { [weak self] in
                    self?.forceDehydrateCurrentTab()
                }
            ]

            var groups: [[JBGlassRowItem]] = [displayAndPerfGroup, contentAndTranslateGroup, lowLevelGroup]
            if startAtSiteSettings {
                let zoomURL = self.currentWebView?.url ?? URL(string: liveURLStr)
                let zoomPct = self.sitePageZoomPercent(for: zoomURL)
                let zoomQuickGroup: [JBGlassRowItem] = [
                    JBGlassRowItem(
                        symbol: "textformat.size",
                        tint: .systemBlue,
                        title: "页面缩放",
                        trailingText: "\(zoomPct)%",
                        isSelected: zoomPct != 100,
                        showsChevron: zoomPct == 100,
                        dismissesSheet: true
                    ) { [weak self] in
                        self?.presentFloatingZoomPill()
                    }
                ]
                groups.insert(zoomQuickGroup, at: 0)
            }
            return groups
        } : nil

        let sheet = JBGlassSheetController(
            icon: headerIcon,
            title: displayTitle,
            chips: buildPrimaryChips(),
            tiles: tiles,
            quickTools: quickTools,
            sections: buildPrimarySections(),
            primaryChipsProvider: buildPrimaryChips,
            primarySectionsProvider: buildPrimarySections,
            secondaryPage: secondaryPage,
            startAtSecondary: startAtSiteSettings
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
        if enabled == config.isAutoTranslateEnabled {
            ov.autoTranslate = nil
        } else {
            ov.autoTranslate = enabled
        }
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()
        refreshAddressBarState()
        if enabled {
            if let wv = currentWebView, !PageTranslationEngine.shared.isTranslated(webView: wv) {
                PageTranslationEngine.shared.activateTranslation(
                    on: wv,
                    mode: config.effectiveTranslateDisplayMode,
                    config: config
                ) { [weak self] _, _ in
                    self?.refreshAddressBarState()
                }
            }
        } else if let wv = currentWebView {
            if PageTranslationEngine.shared.isTranslated(webView: wv) {
                PageTranslationEngine.shared.restoreOriginal(on: wv) { [weak self] in
                    self?.refreshAddressBarState()
                }
            } else {
                // Cancel any in-flight 0.28s auto-translate probe on the current page
                PageTranslationEngine.shared.resetState(for: wv)
            }
        }
        let storedStr = ov.autoTranslate.map { $0 ? "true" : "false" } ?? "nil"
        let isIncog = (currentTab?.isIncognitoSpace == true) || (config.activeSpaceId == SpaceProfile.incognitoID)
        JBLogVerbose(
            "TRANSLATE",
            "Site override updated host=\(logSafeHostLiteral(host, isIncognito: isIncog, emptyFallback: "")) enabled=\(enabled) global=\(config.isAutoTranslateEnabled) stored=\(storedStr)"
        )
        let msg: String
        if enabled {
            msg = "已开启 \(host) 自动外文翻译"
        } else {
            msg = config.isAutoTranslateEnabled
                ? "已关闭 \(host) 自动翻译（覆盖全局）"
                : "\(host) 已恢复手动触发翻译"
        }
        JBToastBanner.show(
            in: view,
            message: msg,
            symbol: "globe",
            tint: enabled ? .systemTeal : .systemBlue
        )
    }

    private func setSiteAppMode(host: String, enabled: Bool) {
        guard !host.isEmpty else { return }
        let spaceAppOn = config.spaceAppModeEnabled(for: config.activeSpaceId)
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        if enabled == spaceAppOn {
            ov.appMode = nil
        } else {
            ov.appMode = enabled
        }
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()
        if let tid = currentTab?.id {
            appModeTemporarilyRevealedTabIds.remove(tid)
        }
        refreshAddressBarState()
        reconcileAppModePresentation(animated: true)
        let storedStr = ov.appMode.map { $0 ? "true" : "false" } ?? "nil"
        let isIncog = (currentTab?.isIncognitoSpace == true) || (config.activeSpaceId == SpaceProfile.incognitoID)
        JBLogVerbose(
            "APPMODE",
            "Site override updated host=\(logSafeHostLiteral(host, isIncognito: isIncog, emptyFallback: "")) enabled=\(enabled) space=\(spaceAppOn) stored=\(storedStr)"
        )
        let msg: String
        if enabled {
            msg = "已为 \(host) 开启沉浸式应用模式"
        } else {
            msg = spaceAppOn
                ? "已为 \(host) 关闭应用模式（覆盖当前空间）"
                : "已为 \(host) 关闭应用模式"
        }
        JBToastBanner.show(
            in: view,
            message: msg,
            symbol: "arrow.up.left.and.arrow.down.right",
            tint: enabled ? .systemPurple : .systemBlue
        )
    }

    private func setSiteUAMode(host: String, mode: UAMode) {
        guard !host.isEmpty else { return }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.uaMode = (mode == config.defaultUAMode) ? "inherit" : mode.rawValue
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()
        refreshAddressBarState()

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
        refreshAddressBarState()

        if let wv = currentWebView {
            injectConfiguredScriptsAndRules(into: wv.configuration.userContentController, forURL: wv.url?.absoluteString)
            wv.reload()
        }
    }

    private func toggleSiteWebCompat(host: String) {
        guard !host.isEmpty else { return }
        guard config.webCompatEnabled else {
            JBToastBanner.show(
                in: view,
                message: "请先在「全局设置」开启 WebCompat 兼容层",
                symbol: "wrench.and.screwdriver.fill",
                tint: .systemOrange
            )
            return
        }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.webCompatDisabled.toggle()
        let compatOn = !ov.webCompatDisabled
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()
        refreshAddressBarState()

        if let wv = currentWebView {
            injectConfiguredScriptsAndRules(into: wv.configuration.userContentController, forURL: wv.url?.absoluteString)
            wv.reload()
        }
        JBToastBanner.show(
            in: view,
            message: compatOn ? "已开启 \(host) WebCompat 兼容补丁" : "已关闭 \(host) WebCompat 兼容补丁",
            symbol: "wrench.and.screwdriver.fill",
            tint: compatOn ? .systemTeal : .secondaryLabel
        )
    }

    func setSiteAllowPopups(host: String, allow: Bool) {
        guard !host.isEmpty else { return }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.allowPopups = allow ? true : nil
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()
        refreshAddressBarState()
        JBToastBanner.show(
            in: view,
            message: allow ? "已始终允许 \(host) 打开新窗口" : "\(host) 已恢复默认弹窗策略",
            symbol: allow ? "checkmark.shield.fill" : "hand.raised.fill",
            tint: allow ? .systemGreen : .systemBlue
        )
    }

    private func setSiteAutoLowPowerMode(host: String, enabled: Bool) {
        guard !host.isEmpty else { return }
        var ov = config.siteOverrides[host] ?? SitePolicyOverride()
        ov.autoLowPowerMode = enabled ? true : nil
        config.siteOverrides[host] = ov.isDefault ? nil : ov
        config.save()
        refreshAddressBarState()
        reconcileAutoLowPowerMode(immediateRestore: !enabled)
        JBToastBanner.show(
            in: view,
            message: enabled ? "已为 \(host) 开启自动低电量模式" : "已关闭 \(host) 自动低电量模式",
            symbol: "battery.25",
            tint: enabled ? .systemYellow : .secondaryLabel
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
        guard abs(JBWebViewGetViewScale(webView) - target) > 0.001 else {
            return
        }
        if let container = webView.superview {
            view.layoutIfNeeded()
            container.layoutIfNeeded()
        }
        JBWebViewSetViewScale(webView, target)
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
        refreshAddressBarState()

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

    private static func rootDomain(forHost host: String) -> String {
        let lower = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty || lower == "localhost" || !lower.contains(".") {
            return lower
        }
        let parts = lower.split(separator: ".").map(String.init)
        if parts.count == 4 && parts.allSatisfy({ Int($0) != nil }) {
            return lower
        }
        if parts.count <= 2 {
            return lower
        }
        let secondLevelSuffixes: Set<String> = ["co", "com", "org", "net", "gov", "edu", "ac"]
        if parts.count >= 3,
           let last = parts.last, last.count == 2,
           secondLevelSuffixes.contains(parts[parts.count - 2]) {
            return parts.suffix(3).joined(separator: ".")
        }
        return parts.suffix(2).joined(separator: ".")
    }

    func repairCurrentSitePreservingLogin() {
        guard !isRepairingCurrentSite else {
            JBToastBanner.show(
                in: view,
                message: "正在修复当前站点，请稍候…",
                symbol: "hourglass",
                tint: .systemOrange
            )
            return
        }
        guard let tab = currentTab,
              !tab.isStartPage,
              let idx = config.tabs.firstIndex(where: { $0.id == tab.id }) else {
            return
        }
        let rawURL = currentWebView?.url?.absoluteString ?? tab.urlString
        let liveURLStr = JBURLHelper.sanitizePersistedURL(rawURL)
        let host = JBURLHelper.hostKey(liveURLStr)
        guard !liveURLStr.isEmpty, !host.isEmpty else {
            JBToastBanner.show(in: view, message: "仅支持修复已加载的网页站点", symbol: "bandage.fill", tint: .systemOrange)
            return
        }
        isRepairingCurrentSite = true
        let root = Self.rootDomain(forHost: host)
        let isIncog = tab.isIncognitoSpace || (config.activeSpaceId == SpaceProfile.incognitoID)

        config.tabs[idx].urlString = liveURLStr
        config.tabs[idx].isHibernated = false
        config.save()

        recentCrashByTabId.removeValue(forKey: tab.id)
        crashedReloadOnceSet.remove(tab.id)
        _ = destroyWebView(forTabId: tab.id, reapProcess: true, flushPool: false)

        let store = dataStore(for: tab.spaceId)
        let cacheTypes: Set<String> = [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeOfflineWebApplicationCache,
            WKWebsiteDataTypeFetchCache,
            WKWebsiteDataTypeServiceWorkerRegistrations
        ]

        let finishRepair: (Int) -> Void = { [weak self] clearedCount in
            guard let self = self else { return }
            self.isRepairingCurrentSite = false
            JBBridgeReleaseHostMemory()
            JBLog("REPAIR", "Cache-cleared login-preserving repair host=\(self.logSafeHostLiteral(host, isIncognito: isIncog, emptyFallback: "")) root=\(self.logSafeHostLiteral(root, isIncognito: isIncog, emptyFallback: "")) records=\(clearedCount)")
            self.renderActiveTab(keepHibernatedStandby: false)
            self.refreshAddressBarState()
            JBToastBanner.show(
                in: self.view,
                message: "已清理 \(host) 缓存与 SW（登录态已保留）",
                symbol: "checkmark.shield.fill",
                tint: .systemGreen
            )
        }

        store.fetchDataRecords(ofTypes: cacheTypes) { records in
            let matched = records.filter { rec in
                let dn = rec.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !dn.isEmpty else { return false }
                return dn == host || dn == root || dn.hasSuffix("." + root) || host.hasSuffix("." + dn)
            }
            let matchedCount = matched.count
            guard !matched.isEmpty else {
                DispatchQueue.main.async { finishRepair(0) }
                return
            }
            store.removeData(ofTypes: cacheTypes, for: matched) {
                DispatchQueue.main.async { finishRepair(matchedCount) }
            }
        }
    }

    // MARK: - Full Site Data Wipe (Cookies, Storage, Caches & Service Workers)

    struct SiteDataCleanupScope {
        let host: String
        let scopeDomain: String
        let affectsRootSubdomains: Bool

        private static let multiTenantPublicSuffixes: Set<String> = [
            "github.io",
            "gitlab.io",
            "bitbucket.io",
            "pages.dev",
            "workers.dev",
            "vercel.app",
            "netlify.app",
            "appspot.com",
            "herokuapp.com",
            "web.app",
            "firebaseapp.com",
            "blogspot.com",
            "cloudfront.net",
            "amazonaws.com",
            "onrender.com",
            "fly.dev",
            "railway.app",
            "deno.dev",
            "azurewebsites.net",
            "eu.org"
        ]

        private static func normalizeDomainToken(_ raw: String) -> String {
            var token = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            while token.hasPrefix(".") { token.removeFirst() }
            while token.hasSuffix(".") { token.removeLast() }
            return token
        }

        private static func isMultiTenantPublicSuffix(_ domain: String) -> Bool {
            multiTenantPublicSuffixes.contains(domain)
        }

        static func resolve(forHost rawHost: String) -> SiteDataCleanupScope? {
            let normalizedHost = normalizeDomainToken(rawHost)
            guard !normalizedHost.isEmpty else { return nil }

            // IPv6, localhost, or single-label intranet hosts stay exact-match
            if normalizedHost == "localhost" || normalizedHost.contains(":") || !normalizedHost.contains(".") {
                return SiteDataCleanupScope(host: normalizedHost, scopeDomain: normalizedHost, affectsRootSubdomains: false)
            }

            let parts = normalizedHost.split(separator: ".").map(String.init)
            if parts.count == 4 && parts.allSatisfy({ Int($0) != nil }) {
                return SiteDataCleanupScope(host: normalizedHost, scopeDomain: normalizedHost, affectsRootSubdomains: false)
            }

            if parts.count >= 3 {
                let lastTwo = parts.suffix(2).joined(separator: ".")
                if isMultiTenantPublicSuffix(lastTwo) {
                    let tenantDomain = parts.suffix(3).joined(separator: ".")
                    return SiteDataCleanupScope(
                        host: normalizedHost,
                        scopeDomain: tenantDomain,
                        affectsRootSubdomains: (tenantDomain != normalizedHost)
                    )
                }
            }

            let computedRoot = BrowserViewController.rootDomain(forHost: normalizedHost)
            let effectiveScope = (computedRoot.isEmpty || isMultiTenantPublicSuffix(computedRoot))
                ? normalizedHost
                : computedRoot
            return SiteDataCleanupScope(
                host: normalizedHost,
                scopeDomain: effectiveScope,
                affectsRootSubdomains: (effectiveScope != normalizedHost)
            )
        }

        func matchesWebsiteDataRecordDisplayName(_ rawDisplayName: String) -> Bool {
            let dn = Self.normalizeDomainToken(rawDisplayName)
            guard !dn.isEmpty else { return false }
            if dn == host || dn == scopeDomain {
                return true
            }
            if dn.hasSuffix("." + host) {
                return true
            }
            if affectsRootSubdomains && dn.hasSuffix("." + scopeDomain) {
                return true
            }
            if !Self.isMultiTenantPublicSuffix(dn) && (dn.contains(".") || dn == "localhost") && host.hasSuffix("." + dn) {
                return true
            }
            return false
        }

        func matchesCookieDomain(_ rawCookieDomain: String) -> Bool {
            let cd = Self.normalizeDomainToken(rawCookieDomain)
            guard !cd.isEmpty else { return false }
            if cd == host || cd == scopeDomain {
                return true
            }
            if cd.hasSuffix("." + host) {
                return true
            }
            if affectsRootSubdomains && cd.hasSuffix("." + scopeDomain) {
                return true
            }
            if !Self.isMultiTenantPublicSuffix(cd) && (cd.contains(".") || cd == "localhost") && host.hasSuffix("." + cd) {
                return true
            }
            return false
        }

        func matchesTabURL(_ urlString: String?) -> Bool {
            let tabHost = Self.normalizeDomainToken(JBURLHelper.hostKey(urlString))
            guard !tabHost.isEmpty else { return false }
            if tabHost == host || tabHost == scopeDomain {
                return true
            }
            return tabHost.hasSuffix("." + scopeDomain)
        }
    }

    struct SiteDataCleanupSummary {
        let host: String
        let scopeDomain: String
        let affectsRootSubdomains: Bool
        let affectedBackgroundLiveTabCount: Int
    }

    func clearableSiteDataSummary(
        forURL liveURLStr: String,
        in spaceId: String,
        excludingTabId activeTabId: String?
    ) -> SiteDataCleanupSummary? {
        let cleanURL = JBURLHelper.sanitizePersistedURL(liveURLStr)
        let scheme = URL(string: cleanURL)?.scheme?.lowercased() ?? ""
        let host = JBURLHelper.hostKey(cleanURL)
        guard !cleanURL.isEmpty,
              (scheme == "http" || scheme == "https"),
              let scope = SiteDataCleanupScope.resolve(forHost: host) else {
            return nil
        }
        var bgLiveCount = 0
        for tab in config.tabs where tab.spaceId == spaceId && tab.id != activeTabId && !tab.isStartPage {
            guard webViews[tab.id] != nil else { continue }
            let candidateURL = webViews[tab.id]?.url?.absoluteString ?? tab.urlString
            if scope.matchesTabURL(candidateURL) {
                bgLiveCount += 1
            }
        }
        return SiteDataCleanupSummary(
            host: scope.host,
            scopeDomain: scope.scopeDomain,
            affectsRootSubdomains: scope.affectsRootSubdomains,
            affectedBackgroundLiveTabCount: bgLiveCount
        )
    }

    func isClearingSiteData(forURL liveURLStr: String, in spaceId: String) -> Bool {
        let cleanURL = JBURLHelper.sanitizePersistedURL(liveURLStr)
        let scheme = URL(string: cleanURL)?.scheme?.lowercased() ?? ""
        let host = JBURLHelper.hostKey(cleanURL)
        guard (scheme == "http" || scheme == "https"),
              let scope = SiteDataCleanupScope.resolve(forHost: host) else {
            return false
        }
        let opKey = "\(spaceId)|\(scope.scopeDomain)"
        return inFlightSiteDataClearKeys.contains(opKey)
    }

    func executeClearCurrentSiteAllData(
        forTabId tabId: String,
        spaceId: String,
        liveURLStr: String
    ) {
        let cleanURL = JBURLHelper.sanitizePersistedURL(liveURLStr)
        let scheme = URL(string: cleanURL)?.scheme?.lowercased() ?? ""
        let host = JBURLHelper.hostKey(cleanURL)
        guard !cleanURL.isEmpty,
              (scheme == "http" || scheme == "https"),
              let scope = SiteDataCleanupScope.resolve(forHost: host) else {
            JBToastBanner.show(
                in: view,
                message: "仅支持清除已加载的网页站点数据",
                symbol: "trash.fill",
                tint: .systemOrange
            )
            return
        }

        let opKey = "\(spaceId)|\(scope.scopeDomain)"
        guard inFlightSiteDataClearKeys.insert(opKey).inserted else {
            JBToastBanner.show(
                in: view,
                message: "正在清除 \(scope.scopeDomain) 数据，请稍候…",
                symbol: "hourglass",
                tint: .systemOrange
            )
            return
        }

        let hadLivePrimaryWebView = (webViews[tabId] != nil)
        var victimPIDs: [NSNumber] = []
        var affectedBgLiveCount = 0

        for idx in config.tabs.indices {
            let tab = config.tabs[idx]
            guard tab.spaceId == spaceId else { continue }

            let isPrimary = (tab.id == tabId)
            if !isPrimary {
                if tab.isStartPage { continue }
                let candidateURL = webViews[tab.id]?.url?.absoluteString ?? tab.urlString
                guard scope.matchesTabURL(candidateURL) else { continue }
            }

            let tid = tab.id
            if isPrimary {
                if !downloadOnlyTabIds.contains(tid) {
                    config.tabs[idx].urlString = cleanURL
                }
            } else if let bgWV = webViews[tid], !downloadOnlyTabIds.contains(tid) {
                let bgURL = JBURLHelper.sanitizePersistedURL(bgWV.url?.absoluteString)
                if !bgURL.isEmpty {
                    config.tabs[idx].urlString = bgURL
                }
                if let bgTitle = bgWV.title?.trimmingCharacters(in: .whitespacesAndNewlines), !bgTitle.isEmpty {
                    config.tabs[idx].title = bgTitle
                }
            }

            config.tabs[idx].scrollYRatio = 0
            config.tabs[idx].isHibernated = true
            recentCrashByTabId.removeValue(forKey: tid)
            crashedReloadOnceSet.remove(tid)
            pendingColdCookieReplayByTabId.removeValue(forKey: tid)
            pendingScrollRestoreRatio.removeValue(forKey: tid)
            if bgTerminatedActiveTabId == tid {
                bgTerminatedActiveTabId = nil
            }
            TabSnapshotStore.shared.remove(forTabId: tid)

            if webViews[tid] != nil {
                if !isPrimary {
                    affectedBgLiveCount += 1
                }
                let victims = destroyWebViewCollectingVictims(forTabId: tid, flushPool: false)
                victimPIDs.append(contentsOf: victims)
            }
        }

        config.save()
        if !victimPIDs.isEmpty {
            reapVictimPIDsAsync(victimPIDs)
        }

        let affectedLiveTabCount = (hadLivePrimaryWebView ? 1 : 0) + affectedBgLiveCount
        let store = dataStore(for: spaceId)
        let allTypes = WKWebsiteDataStore.allWebsiteDataTypes()

        let finishCleanup: (Int, Int) -> Void = { [weak self] clearedRecords, clearedCookies in
            guard let self = self else { return }
            if store.isPersistent {
                JBBridgeFlushWebsiteDataStoreCookies(store)
            }
            WebCompatEngine.cssFetchCache.clearPartition("ds:\(ObjectIdentifier(store).hashValue)")
            JBBridgeReleaseHostMemory()
            self.inFlightSiteDataClearKeys.remove(opKey)
            let isIncog = (spaceId == SpaceProfile.incognitoID)
            JBLog(
                "SITE-DATA",
                "Cleared all site data host=\(self.logSafeHostLiteral(scope.host, isIncognito: isIncog, emptyFallback: "")) scope=\(self.logSafeHostLiteral(scope.scopeDomain, isIncognito: isIncog, emptyFallback: "")) space=\(spaceId) records=\(clearedRecords) extraCookies=\(clearedCookies) affectedLiveTabs=\(affectedLiveTabCount)"
            )

            if self.currentTab?.id == tabId && self.config.activeSpaceId == spaceId {
                if hadLivePrimaryWebView {
                    if let curIdx = self.config.tabs.firstIndex(where: { $0.id == tabId }) {
                        self.config.tabs[curIdx].isHibernated = false
                        self.config.save()
                    }
                    self.renderActiveTab(keepHibernatedStandby: false)
                } else {
                    self.renderActiveTab(keepHibernatedStandby: true)
                }
            }
            self.refreshAddressBarState()

            let toastMsg = affectedBgLiveCount > 0
                ? "已清除 \(scope.scopeDomain) 全部网站数据，并休眠 \(affectedBgLiveCount) 个同域后台标签"
                : "已清除 \(scope.scopeDomain) 全部网站数据（含登录态与存储）"
            JBToastBanner.show(
                in: self.view,
                message: toastMsg,
                symbol: "trash.fill",
                tint: .systemGreen
            )
        }

        let sweepResidualCookies: (Int) -> Void = { clearedRecords in
            DispatchQueue.main.async {
                store.httpCookieStore.getAllCookies { cookies in
                    DispatchQueue.main.async {
                        let matchedCookies = cookies.filter { scope.matchesCookieDomain($0.domain) }
                        guard !matchedCookies.isEmpty else {
                            finishCleanup(clearedRecords, 0)
                            return
                        }
                        let group = DispatchGroup()
                        for cookie in matchedCookies {
                            group.enter()
                            store.httpCookieStore.delete(cookie) {
                                group.leave()
                            }
                        }
                        group.notify(queue: .main) {
                            finishCleanup(clearedRecords, matchedCookies.count)
                        }
                    }
                }
            }
        }

        store.fetchDataRecords(ofTypes: allTypes) { records in
            let matched = records.filter { scope.matchesWebsiteDataRecordDisplayName($0.displayName) }
            let matchedCount = matched.count
            guard !matched.isEmpty else {
                sweepResidualCookies(0)
                return
            }
            store.removeData(ofTypes: allTypes, for: matched) {
                sweepResidualCookies(matchedCount)
            }
        }
    }

    func promptClearCurrentSiteAllData() {
        guard let tab = currentTab, !tab.isStartPage else { return }
        let rawURL = currentWebView?.url?.absoluteString ?? tab.urlString
        let liveURLStr = JBURLHelper.sanitizePersistedURL(rawURL)
        guard let summary = clearableSiteDataSummary(
            forURL: liveURLStr,
            in: tab.spaceId,
            excludingTabId: tab.id
        ) else {
            JBToastBanner.show(
                in: view,
                message: "仅支持清除已加载的网页站点数据",
                symbol: "trash.fill",
                tint: .systemOrange
            )
            return
        }

        if isClearingSiteData(forURL: liveURLStr, in: tab.spaceId) {
            JBToastBanner.show(
                in: view,
                message: "正在清除 \(summary.scopeDomain) 数据，请稍候…",
                symbol: "hourglass",
                tint: .systemOrange
            )
            return
        }

        guard presentedViewController == nil else { return }

        let spaceDisplayName = config.resolvedSpace(for: tab.spaceId).displayName
        var messageParts: [String] = []
        if summary.affectsRootSubdomains {
            messageParts.append(
                "将清除「\(summary.scopeDomain)」（含 \(summary.host) 及同主域子站）在「\(spaceDisplayName)」的全部网站数据，包括 Cookies、登录状态、LocalStorage、IndexedDB、缓存与 Service Worker。"
            )
        } else {
            messageParts.append(
                "将清除「\(summary.scopeDomain)」在「\(spaceDisplayName)」的全部网站数据，包括 Cookies、登录状态、LocalStorage、IndexedDB、缓存与 Service Worker。"
            )
        }
        if summary.affectedBackgroundLiveTabCount > 0 {
            messageParts.append(
                "同空间内另有 \(summary.affectedBackgroundLiveTabCount) 个同域后台标签将一并休眠以防止旧数据回写。"
            )
        }
        messageParts.append("不会重置此站点的浏览器偏好设置（缩放、UA、白名单等），也不影响其他分身空间。")

        let alert = UIAlertController(
            title: "清除整个网站数据？",
            message: messageParts.joined(separator: "\n\n"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "确认清除", style: .destructive) { [weak self] _ in
            self?.executeClearCurrentSiteAllData(forTabId: tab.id, spaceId: tab.spaceId, liveURLStr: liveURLStr)
        })
        present(alert, animated: true)
    }
}

extension BrowserViewController: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let target = addressBar.contextMenuTarget(for: interaction) else {
            return nil
        }

        let liveURLStr = (currentTab?.isStartPage == true)
            ? ""
            : (currentWebView?.url?.absoluteString ?? currentTab?.urlString ?? "")
        let host = JBURLHelper.hostKey(liveURLStr)

        switch target {
        case .translate:
            if DownloadManager.shared.hasActiveDownloads {
                let openDownloadsAction = UIAction(
                    title: "打开下载管理",
                    image: UIImage(systemName: "arrow.down.circle.fill")
                ) { [weak self] _ in
                    self?.presentHistoryAndDownloads(initialTab: 1)
                }
                return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                    UIMenu(title: "正在下载 (\(DownloadManager.shared.activeDownloads.count))", children: [openDownloadsAction])
                }
            }
            guard !liveURLStr.isEmpty else { return nil }
            let wv = currentWebView
            let isTranslated = PageTranslationEngine.shared.isTranslated(webView: wv)
            let activeMode = PageTranslationEngine.shared.activeMode(for: wv, fallback: config.effectiveTranslateDisplayMode)
            let siteAutoTrans = (!host.isEmpty && PageTranslationEngine.shouldAutoTranslate(forURL: liveURLStr, config: config))
            let actions: [UIAction] = [
                UIAction(
                    title: "仅显示译文",
                    image: UIImage(systemName: "doc.plaintext"),
                    state: (isTranslated && activeMode == .targetOnly) ? .on : .off
                ) { [weak self] _ in
                    self?.switchPageTranslationModeOnCurrentTab(to: .targetOnly)
                },
                UIAction(
                    title: "双语对照",
                    image: UIImage(systemName: "text.bubble"),
                    state: (isTranslated && activeMode == .bilingual) ? .on : .off
                ) { [weak self] _ in
                    self?.switchPageTranslationModeOnCurrentTab(to: .bilingual)
                },
                UIAction(
                    title: "恢复原文",
                    image: UIImage(systemName: "arrow.uturn.backward"),
                    attributes: isTranslated ? .destructive : .disabled
                ) { [weak self] _ in
                    self?.restorePageTranslationOnCurrentTab()
                },
                UIAction(
                    title: "此域名自动翻译",
                    image: UIImage(systemName: "globe"),
                    attributes: host.isEmpty ? .disabled : [],
                    state: siteAutoTrans ? .on : .off
                ) { [weak self] _ in
                    self?.setSiteAutoTranslate(host: host, enabled: !siteAutoTrans)
                }
            ]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                UIMenu(title: "网页翻译", children: actions)
            }

        case .reloadStop:
            guard !liveURLStr.isEmpty else { return nil }
            let curUA = WebCompatEngine.effectiveUAMode(
                forURL: liveURLStr,
                defaultMode: config.defaultUAMode,
                siteOverrides: config.siteOverrides
            )
            let toggleTarget: UAMode = (curUA == .desktopMac) ? .safari18Mobile : .desktopMac
            let actions: [UIAction] = [
                UIAction(
                    title: "切换桌面/移动版",
                    image: UIImage(systemName: curUA == .desktopMac ? "iphone" : "desktopcomputer"),
                    attributes: host.isEmpty ? .disabled : []
                ) { [weak self] _ in
                    self?.setSiteUAMode(host: host, mode: toggleTarget)
                },
                UIAction(
                    title: "忽略缓存强制刷新",
                    image: UIImage(systemName: "arrow.clockwise.circle")
                ) { [weak self] _ in
                    self?.errorOverlay.isHidden = true
                    self?.currentWebView?.reloadFromOrigin()
                },
                UIAction(
                    title: "立即脱水释放内存",
                    image: UIImage(systemName: "moon.zzz.fill")
                ) { [weak self] _ in
                    self?.forceDehydrateCurrentTab()
                }
            ]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                UIMenu(title: "", children: actions)
            }

        case .address:
            var actions: [UIAction] = []
            if !liveURLStr.isEmpty {
                actions.append(
                    UIAction(
                        title: "拷贝链接",
                        image: UIImage(systemName: "doc.on.doc")
                    ) { [weak self] _ in
                        UIPasteboard.general.string = liveURLStr
                        if let self = self {
                            JBToastBanner.show(in: self.view, message: "链接已复制到剪贴板", symbol: "doc.on.doc.fill", tint: .systemTeal)
                        }
                    }
                )
            }
            if let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
               !clip.isEmpty {
                actions.append(
                    UIAction(
                        title: "粘贴并前往",
                        image: UIImage(systemName: "doc.on.clipboard")
                    ) { [weak self] _ in
                        self?.navigateCurrentTab(userInput: clip)
                    }
                )
            }
            if config.addressBarPosition == .bottom && currentTab?.isStartPage == false && !isAddressBarMinimized {
                actions.append(
                    UIAction(
                        title: "收缩为极窄底栏",
                        image: UIImage(systemName: "chevron.down.circle")
                    ) { [weak self] _ in
                        self?.isAddressBarManuallyLockedMinimized = true
                        self?.setAddressBarMinimized(true, animated: true)
                    }
                )
            }
            guard !actions.isEmpty else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                UIMenu(title: "", children: actions)
            }

        case .tabs:
            var actions: [UIAction] = [
                UIAction(
                    title: "新建标签页",
                    image: UIImage(systemName: "plus")
                ) { [weak self] _ in
                    guard let self = self else { return }
                    self.createNewTab(in: self.config.activeSpaceId, urlString: "", selectImmediately: true)
                },
                UIAction(
                    title: "新建无痕标签页",
                    image: UIImage(systemName: "eye.slash")
                ) { [weak self] _ in
                    self?.openNewIncognitoTabFromUI(source: "bar_context_incognito")
                }
            ]
            if let cur = currentTab, !cur.isStartPage {
                actions.append(
                    UIAction(
                        title: "重命名当前标签",
                        image: UIImage(systemName: "pencil")
                    ) { [weak self] _ in
                        DispatchQueue.main.async {
                            guard let self = self, let active = self.currentTab, !active.isStartPage else { return }
                            self.presentRenameTabAlert(forTabId: active.id)
                        }
                    }
                )
            }
            actions.append(
                UIAction(
                    title: "关闭当前标签页",
                    image: UIImage(systemName: "xmark"),
                    attributes: .destructive
                ) { [weak self] _ in
                    guard let self = self, let cur = self.currentTab else { return }
                    self.closeTab(id: cur.id)
                }
            )
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                UIMenu(title: "", children: actions)
            }

        case .back:
            guard let wv = currentWebView else { return nil }
            let backItems = Array(wv.backForwardList.backList.reversed().prefix(8))
            guard !backItems.isEmpty else { return nil }
            let actions = backItems.map { item -> UIAction in
                let rawTitle = (item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let label = rawTitle.isEmpty ? JBURLHelper.displayDomain(item.url.absoluteString) : rawTitle
                let display = label.isEmpty ? item.url.absoluteString : label
                return UIAction(
                    title: display,
                    image: UIImage(systemName: "clock")
                ) { [weak wv] _ in
                    wv?.go(to: item)
                }
            }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                UIMenu(title: "历史后退", children: actions)
            }

        case .forward:
            guard let wv = currentWebView else { return nil }
            let forwardItems = Array(wv.backForwardList.forwardList.prefix(8))
            guard !forwardItems.isEmpty else { return nil }
            let actions = forwardItems.map { item -> UIAction in
                let rawTitle = (item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let label = rawTitle.isEmpty ? JBURLHelper.displayDomain(item.url.absoluteString) : rawTitle
                let display = label.isEmpty ? item.url.absoluteString : label
                return UIAction(
                    title: display,
                    image: UIImage(systemName: "arrow.forward")
                ) { [weak wv] _ in
                    wv?.go(to: item)
                }
            }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                UIMenu(title: "历史前进", children: actions)
            }
        }
    }
}
