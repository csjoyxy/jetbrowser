/*
 * JetBrowserBridge.h — Low-level C/ObjC bridge for TrollStore persona spawning,
 * WebKit private PID / persistent isolated WKWebsiteDataStore / Lockdown Mode /
 * hidden experimental feature unlocking, Safari launcher, and TLS SHA-256 helpers.
 */

#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>
#import <Security/Security.h>

#define JB_VERSION "0.1.0"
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

FOUNDATION_EXPORT WKWebsiteDataStore *JBBridgeCreateIsolatedDataStore(NSString *uuidString, NSString *fallbackRootDir);
FOUNDATION_EXPORT void JBBridgePurgeIsolatedDataStore(NSString *uuidString,
                                                      NSString *fallbackRootDir,
                                                      WKWebsiteDataStore * _Nullable liveStore);

FOUNDATION_EXPORT void JBBridgeTrimWebViewMemory(WKWebView * _Nullable webView,
                                                 BOOL clearBFCache,
                                                 BOOL suspendMedia);
FOUNDATION_EXPORT void JBBridgeReleaseHostMemory(void);

FOUNDATION_EXPORT NSString *JBBridgeResolveDataContainerPath(void);
FOUNDATION_EXPORT BOOL JBBridgeIsLockdownBypassIgnored(void);
FOUNDATION_EXPORT BOOL JBBridgeIsSystemLockdownModeEnabled(void);
/// overrideMode: 0 = auto (follow system + LockdownBypass cpmconfig_ignore), 1 = force exempt, 2 = force lockdown.
/// Returns YES when process-level Lockdown Mode exemption is active (_setCaptivePortalModeEnabledGloballyForTesting:NO).
FOUNDATION_EXPORT BOOL JBBridgeSyncProcessLockdownState(int overrideMode);
FOUNDATION_EXPORT void JBBridgeRegisterLockdownConfigChangedHandler(void (^handler)(void));
FOUNDATION_EXPORT void JBBridgeApplyWebpageLockdownPreference(WKWebpagePreferences * _Nullable prefs,
                                                              BOOL lockdownEnabled);

/// Safely reflects WKPreferences _features / _experimentalFeatures and enables curated modern WebKit flags.
FOUNDATION_EXPORT NSArray<NSString *> *JBBridgeUnlockWebKitExperimentalFeatures(WKPreferences * _Nullable prefs,
                                                                               BOOL enableModernFeatures);

/// Attempts to open an HTTP(S) URL directly in MobileSafari using LSApplicationWorkspace.
FOUNDATION_EXPORT BOOL JBBridgeOpenURLInSystemSafari(NSURL * _Nullable url);

FOUNDATION_EXPORT NSDictionary<NSString *, NSString *> *JBBridgeExtractLeafCertInfo(SecTrustRef trust);
FOUNDATION_EXPORT NSURLCredential *JBBridgeCredentialForAcceptedTrust(SecTrustRef trust);

NS_ASSUME_NONNULL_END
