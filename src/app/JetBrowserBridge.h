// JetBrowserBridge.h — Low-level POSIX persona spawning, WebKit private PID / isolated DataStore /
// Lockdown Mode container bypass / experimental feature unlock, and TLS certificate bridge.

#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>
#import <Security/Security.h>

#define JB_VERSION "0.2.2"
#ifndef JB_COMMIT
#define JB_COMMIT "dev"
#endif

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *JBBridgeVersion(void);
FOUNDATION_EXPORT NSString *JBBridgeGitCommit(void);

FOUNDATION_EXPORT pid_t JBBridgeWebViewContentPID(WKWebView * _Nullable webView);
FOUNDATION_EXPORT pid_t JBBridgeWebViewProvisionalPID(WKWebView * _Nullable webView);
FOUNDATION_EXPORT pid_t JBBridgeWebViewNetworkingPID(WKWebView * _Nullable webView);
FOUNDATION_EXPORT pid_t JBBridgeWebViewGPUPID(WKWebView * _Nullable webView);

FOUNDATION_EXPORT NSString *JBBridgeRunJetBrowserCtl(NSArray<NSString *> *args, int * _Nullable exitCodeOut);

FOUNDATION_EXPORT void JBBridgeSpawnDetachedBgGuard(NSInteger band,
                                                    NSInteger maxMB,
                                                    NSString *epochPath,
                                                    NSUInteger epoch,
                                                    NSString *logPathOrDash,
                                                    NSArray<NSString *> *pidArgs);

FOUNDATION_EXPORT WKWebsiteDataStore *JBBridgeCreateIsolatedDataStore(NSString *uuidString,
                                                                      NSString *fallbackRootDir,
                                                                      NSInteger * _Nullable outTier);
FOUNDATION_EXPORT void JBBridgePurgeIsolatedDataStore(NSString *uuidString,
                                                      NSString *fallbackRootDir,
                                                      void (^ _Nullable completion)(BOOL succeeded, NSString * _Nullable detail));

FOUNDATION_EXPORT void JBBridgeTrimWebViewMemory(WKWebView * _Nullable webView,
                                                 BOOL clearBFCache,
                                                 BOOL suspendMedia);
FOUNDATION_EXPORT NSDictionary<NSString *, NSNumber *> *JBBridgeProbePrivateWebKitSPIs(void);
FOUNDATION_EXPORT BOOL JBBridgeSupportsClearBFCache(void);
FOUNDATION_EXPORT void JBBridgeTrimSharedProcessPool(WKWebView * _Nullable anchorWebView);
FOUNDATION_EXPORT NSInteger JBBridgeForceCloseAndReapWebView(WKWebView * _Nullable webView,
                                                             NSArray<NSNumber *> *protectedPIDs,
                                                             BOOL flushSharedPool);
FOUNDATION_EXPORT NSArray<NSNumber *> *JBBridgeForceCloseWebViewReturningVictimPIDs(WKWebView * _Nullable webView,
                                                                                    BOOL flushSharedPool);
FOUNDATION_EXPORT void JBBridgeReapWebContentPIDsAsync(NSArray<NSNumber *> *victimPIDs,
                                                       NSArray<NSNumber *> *protectedPIDs);
FOUNDATION_EXPORT void JBBridgeReleaseMallocPressure(void);
FOUNDATION_EXPORT void JBBridgeReleaseHostMemory(void);
FOUNDATION_EXPORT NSInteger JBBridgeCurrentProcessFootprintMB(void);
FOUNDATION_EXPORT NSInteger JBBridgeProcessFootprintMB(pid_t pid);

FOUNDATION_EXPORT void JBBridgeAttachSharedBFCacheProcessPool(WKWebViewConfiguration * _Nullable config);
FOUNDATION_EXPORT void JBBridgeConfigureBFCachePreferences(WKPreferences * _Nullable prefs);
FOUNDATION_EXPORT NSInteger JBBridgeUnlockExperimentalWebKitFeatures(WKPreferences * _Nullable prefs);
FOUNDATION_EXPORT NSArray<NSString *> *JBBridgeLastUnlockedExperimentalFeatureKeys(void);
FOUNDATION_EXPORT void JBBridgeConfigureWebViewModernExtras(WKWebView * _Nullable webView, BOOL inspectable);
FOUNDATION_EXPORT void JBWebViewSetViewScale(WKWebView * _Nullable webView, CGFloat scale);
FOUNDATION_EXPORT CGFloat JBWebViewGetViewScale(WKWebView * _Nullable webView);

FOUNDATION_EXPORT NSString *JBBridgeResolveDataContainerPath(void);
FOUNDATION_EXPORT BOOL JBBridgeIsLockdownBypassIgnored(void);
FOUNDATION_EXPORT BOOL JBBridgeSetSelfLockdownBypassIgnored(BOOL ignored);
FOUNDATION_EXPORT NSArray<NSString *> *JBBridgeLoadLockdownWhitelistedDomains(void);
FOUNDATION_EXPORT NSDictionary<NSString *, id> *JBBridgeLoadLockdownWhitelistedDomainsWithStats(void);
FOUNDATION_EXPORT NSDictionary<NSString *, id> *JBBridgeLoadLockdownWhitelistedDomainsWithOptions(BOOL forceRefresh);
FOUNDATION_EXPORT void JBBridgeInvalidateLockdownWhitelistCache(void);
FOUNDATION_EXPORT void JBBridgeSetLockdownBackgroundFrozen(BOOL frozen);
FOUNDATION_EXPORT BOOL JBBridgeSetDomainLockdownWhitelisted(NSString *domain, BOOL whitelisted);
FOUNDATION_EXPORT void JBBridgeFlushWebsiteDataStoreCookies(WKWebsiteDataStore * _Nullable store);
FOUNDATION_EXPORT BOOL JBBridgeIsSystemLockdownModeEnabled(void);
// overrideMode: 0 = auto (follow system + LockdownBypass cpmconfig_ignore), 1 = force exempt, 2 = force lockdown.
// Returns YES when process-level Lockdown Mode exemption is active (_setCaptivePortalModeEnabledGloballyForTesting:NO).
FOUNDATION_EXPORT BOOL JBBridgeSyncProcessLockdownState(int overrideMode);
FOUNDATION_EXPORT void JBBridgeRegisterLockdownConfigChangedHandler(void (^handler)(void));
FOUNDATION_EXPORT void JBBridgeApplyWebpageLockdownPreference(WKWebpagePreferences * _Nullable prefs,
                                                              BOOL lockdownEnabled);

FOUNDATION_EXPORT NSDictionary<NSString *, NSString *> *JBBridgeExtractLeafCertInfo(SecTrustRef trust);
FOUNDATION_EXPORT NSURLCredential *JBBridgeCredentialForAcceptedTrust(SecTrustRef trust);
FOUNDATION_EXPORT BOOL JBBridgeOpenURLInSafariApp(NSURL * _Nullable url);

// Safari Bookmarks APFS DataVault Staging & WebBookmarks.framework Fallback
FOUNDATION_EXPORT NSDictionary<NSString *, id> *JBBridgeStageSafariBookmarksDB(NSString *destDir);
FOUNDATION_EXPORT NSDictionary<NSString *, id> *JBBridgeReadSafariBookmarksViaFramework(void);

// Direct In-App Default Browser Query & One-Tap Switcher (CoreServices / LaunchServices)
FOUNDATION_EXPORT NSString *JBBridgeCurrentDefaultBrowserBundleID(void);
FOUNDATION_EXPORT void JBBridgeSetDefaultBrowser(
    NSString *bundleIdentifier,
    void (^completion)(BOOL success, NSString *activeBundleID, NSString *detail)
);

// Auto Low Power Mode via private _CDBatterySaver (runtime dlopen, zero static link)
FOUNDATION_EXPORT BOOL JBSetLowPowerModeEnabled(BOOL enabled);
FOUNDATION_EXPORT BOOL JBSetLowPowerModeEnabledWithDetail(BOOL enabled, NSString * _Nullable * _Nullable outDetail);

// Universal Link Policy & LaunchServices AppLink Bridge
FOUNDATION_EXPORT WKNavigationActionPolicy JBBridgePolicyAllowWithoutAppLink(void);
// Returns 1 (YES), 0 (NO), or -1 (unavailable) for WKNavigationAction._shouldOpenAppLinks diagnostic check.
FOUNDATION_EXPORT NSInteger JBBridgeNavigationActionShouldOpenAppLinks(WKNavigationAction * _Nullable action);
// Nil-safe extraction of WKNavigationAction.sourceFrame.request.URL.absoluteString to avoid Swift nonnull-bridging traps on iOS 15-16 WebKit.
FOUNDATION_EXPORT NSString * _Nullable JBBridgeNavigationActionSourceURLString(WKNavigationAction * _Nullable action);
FOUNDATION_EXPORT void JBBridgeProbeUniversalLinkApp(
    NSURL *url,
    NSInteger timeoutMs,
    void (^completion)(BOOL matched, NSString *appName, NSString *bundleId, NSString *detail)
);
FOUNDATION_EXPORT void JBBridgeOpenUniversalLinkViaLSAppLink(
    NSURL *url,
    NSString * _Nullable preferredBundleId,
    void (^completion)(BOOL opened)
);

NS_ASSUME_NONNULL_END
