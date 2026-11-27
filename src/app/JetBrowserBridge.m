/*
 * JetBrowserBridge.m — Low-level POSIX / ObjC-runtime / Security bridge for JetBrowser.
 */

#import "JetBrowserBridge.h"
#import <CoreFoundation/CoreFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <spawn.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <time.h>
#include <sys/wait.h>
#include <unistd.h>
#include <errno.h>
#include <malloc/malloc.h>

#define POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE 1
extern int posix_spawnattr_set_persona_np(const posix_spawnattr_t *, uid_t, uint32_t);
extern int posix_spawnattr_set_persona_uid_np(const posix_spawnattr_t *, uid_t);
extern int posix_spawnattr_set_persona_gid_np(const posix_spawnattr_t *, uid_t);
extern char **environ;

NSString *JBBridgeVersion(void) {
    return @JB_VERSION;
}

NSString *JBBridgeGitCommit(void) {
    return @JB_COMMIT;
}

static pid_t JBCallPIDSelector(id target, NSString *selName) {
    if (!target || selName.length == 0) return 0;
    SEL sel = NSSelectorFromString(selName);
    if ([target respondsToSelector:sel]) {
        pid_t pid = ((pid_t (*)(id, SEL))objc_msgSend)(target, sel);
        if (pid > 0) return pid;
    }
    return 0;
}

pid_t JBBridgeWebViewProvisionalPID(WKWebView *webView) {
    return JBCallPIDSelector(webView, @"_provisionalWebProcessIdentifier");
}

pid_t JBBridgeWebViewContentPID(WKWebView *webView) {
    pid_t pid = JBCallPIDSelector(webView, @"_webProcessIdentifier");
    if (pid > 0) return pid;
    return JBBridgeWebViewProvisionalPID(webView);
}

pid_t JBBridgeWebViewNetworkingPID(WKWebView *webView) {
    if (!webView) return 0;
    pid_t pid = JBCallPIDSelector(webView.configuration.websiteDataStore, @"_networkProcessIdentifier");
    if (pid > 0) return pid;
    return JBCallPIDSelector(webView, @"_networkProcessIdentifier");
}

pid_t JBBridgeWebViewGPUPID(WKWebView *webView) {
    return JBCallPIDSelector(webView, @"_gpuProcessIdentifier");
}

static uint64_t JBMonotonicMillis(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)(ts.tv_nsec / 1000000L);
}

static void JBDrainPipeFD(int fd, NSMutableData *outData) {
    char buf[512];
    for (;;) {
        ssize_t n = read(fd, buf, sizeof(buf));
        if (n > 0) {
            [outData appendBytes:buf length:(NSUInteger)n];
        } else if (n < 0 && errno == EINTR) {
            continue;
        } else {
            break;
        }
    }
}

NSString *JBBridgeRunJetBrowserCtl(NSArray<NSString *> *args, int *exitCodeOut) {
    if (exitCodeOut) *exitCodeOut = -1;
    NSString *binPath = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"jetbrowserctl"];
    const char *cbin = binPath.fileSystemRepresentation;
    if (!cbin || access(cbin, X_OK) != 0) {
        return @"ERR helper_missing";
    }

    int pipefd[2] = {-1, -1};
    if (pipe(pipefd) != 0) {
        return @"ERR pipe_failed";
    }

    NSUInteger argc = args.count + 1;
    char **argv = (char **)calloc(argc + 1, sizeof(char *));
    if (!argv) {
        close(pipefd[0]);
        close(pipefd[1]);
        return @"ERR nomem";
    }
    argv[0] = strdup(cbin);
    for (NSUInteger i = 0; i < args.count; i++) {
        argv[i + 1] = strdup([args[i] UTF8String] ?: "");
    }
    argv[argc] = NULL;

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    if (pipefd[0] > STDERR_FILENO) {
        posix_spawn_file_actions_addclose(&actions, pipefd[0]);
    }
    posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDERR_FILENO);
    if (pipefd[1] > STDERR_FILENO) {
        posix_spawn_file_actions_addclose(&actions, pipefd[1]);
    }

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSID);
    posix_spawnattr_set_persona_np(&attr, 99, POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE);
    posix_spawnattr_set_persona_uid_np(&attr, 0);
    posix_spawnattr_set_persona_gid_np(&attr, 0);

    pid_t child = 0;
    int rc = posix_spawn(&child, cbin, &actions, &attr, argv, environ);

    posix_spawnattr_destroy(&attr);
    posix_spawn_file_actions_destroy(&actions);
    for (NSUInteger i = 0; i < argc; i++) {
        free(argv[i]);
    }
    free(argv);
    close(pipefd[1]);

    NSMutableData *outData = [NSMutableData data];
    if (rc == 0 && child > 0) {
        fcntl(pipefd[0], F_SETFL, O_NONBLOCK);
        uint64_t deadline = JBMonotonicMillis() + 2200ULL;
        int status = 0;
        BOOL done = NO;

        while (JBMonotonicMillis() < deadline) {
            struct pollfd pfd;
            pfd.fd = pipefd[0];
            pfd.events = POLLIN | POLLHUP;
            pfd.revents = 0;
            (void)poll(&pfd, 1, 40);

            JBDrainPipeFD(pipefd[0], outData);

            pid_t w;
            do {
                w = waitpid(child, &status, WNOHANG);
            } while (w < 0 && errno == EINTR);

            if (w == child) {
                done = YES;
                if (WIFEXITED(status) && exitCodeOut) {
                    *exitCodeOut = WEXITSTATUS(status);
                }
                break;
            } else if (w < 0) {
                done = YES;
                break;
            }
        }
        JBDrainPipeFD(pipefd[0], outData);

        if (!done) {
            kill(child, SIGKILL);
            int status2 = 0;
            pid_t w2;
            do {
                w2 = waitpid(child, &status2, 0);
            } while (w2 < 0 && errno == EINTR);
        }
    }
    close(pipefd[0]);

    if (rc != 0) {
        return [NSString stringWithFormat:@"ERR spawn=%d", rc];
    }
    NSString *text = [[NSString alloc] initWithData:outData encoding:NSUTF8StringEncoding];
    return text ?: @"";
}

void JBBridgeSpawnDetachedBgGuard(NSInteger band,
                                  NSInteger maxMB,
                                  NSString *epochPath,
                                  NSUInteger epoch,
                                  NSString *logPathOrDash,
                                  NSArray<NSString *> *pidArgs) {
    if (pidArgs.count == 0 || epochPath.length == 0) return;
    NSString *binPath = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"jetbrowserctl"];
    const char *cbin = binPath.fileSystemRepresentation;
    if (!cbin || access(cbin, X_OK) != 0) return;

    NSString *safeLog = (logPathOrDash.length > 0) ? logPathOrDash : @"-";
    NSMutableArray<NSString *> *args = [NSMutableArray arrayWithObjects:
                                        @"--bg-guard",
                                        [NSString stringWithFormat:@"%ld", (long)band],
                                        [NSString stringWithFormat:@"%ld", (long)maxMB],
                                        epochPath,
                                        [NSString stringWithFormat:@"%lu", (unsigned long)epoch],
                                        [NSString stringWithFormat:@"%d", (int)getpid()],
                                        safeLog,
                                        nil];
    [args addObjectsFromArray:pidArgs];

    NSUInteger argc = args.count + 1;
    char **argv = (char **)calloc(argc + 1, sizeof(char *));
    if (!argv) return;
    argv[0] = strdup(cbin);
    for (NSUInteger i = 0; i < args.count; i++) {
        argv[i + 1] = strdup([args[i] UTF8String] ?: "");
    }
    argv[argc] = NULL;

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSID);
    posix_spawnattr_set_persona_np(&attr, 99, POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE);
    posix_spawnattr_set_persona_uid_np(&attr, 0);
    posix_spawnattr_set_persona_gid_np(&attr, 0);

    pid_t child = 0;
    int rc = posix_spawn(&child, cbin, &actions, &attr, argv, environ);

    posix_spawnattr_destroy(&attr);
    posix_spawn_file_actions_destroy(&actions);
    for (NSUInteger i = 0; i < argc; i++) {
        free(argv[i]);
    }
    free(argv);

    if (rc == 0 && child > 0) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            int status = 0;
            while (waitpid(child, &status, 0) < 0 && errno == EINTR) {}
        });
    }
}

WKWebsiteDataStore *JBBridgeCreateIsolatedDataStore(NSString *uuidString, NSString *fallbackRootDir) {
    NSUUID *uuid = (uuidString.length > 0) ? [[NSUUID alloc] initWithUUIDString:uuidString] : nil;
    if (!uuid) return [WKWebsiteDataStore defaultDataStore];

    SEL pubSel = NSSelectorFromString(@"dataStoreForIdentifier:");
    if ([WKWebsiteDataStore respondsToSelector:pubSel]) {
        WKWebsiteDataStore *ds = ((WKWebsiteDataStore *(*)(id, SEL, NSUUID *))objc_msgSend)([WKWebsiteDataStore class], pubSel, uuid);
        if (ds) return ds;
    }

    Class cfgCls = NSClassFromString(@"_WKWebsiteDataStoreConfiguration");
    SEL initIdSel = NSSelectorFromString(@"initWithIdentifier:");
    SEL initCfgSel = NSSelectorFromString(@"_initWithConfiguration:");
    if (cfgCls && [cfgCls instancesRespondToSelector:initIdSel] &&
        [WKWebsiteDataStore instancesRespondToSelector:initCfgSel]) {
        @try {
            id dsCfg = ((id (*)(id, SEL, NSUUID *))objc_msgSend)([cfgCls alloc], initIdSel, uuid);
            if (dsCfg) {
                WKWebsiteDataStore *ds = ((WKWebsiteDataStore *(*)(id, SEL, id))objc_msgSend)([WKWebsiteDataStore alloc], initCfgSel, dsCfg);
                if (ds) return ds;
            }
        } @catch (__unused NSException *ex) {}
    }

    if (cfgCls && [WKWebsiteDataStore instancesRespondToSelector:initCfgSel] && fallbackRootDir.length > 0) {
        @try {
            id dsCfg = [[cfgCls alloc] init];
            if (dsCfg) {
                NSString *root = [fallbackRootDir stringByAppendingPathComponent:uuid.UUIDString.uppercaseString];
                NSFileManager *fm = [NSFileManager defaultManager];
                NSString *cookiesDir = [root stringByAppendingPathComponent:@"Cookies"];
                [fm createDirectoryAtPath:cookiesDir withIntermediateDirectories:YES attributes:nil error:nil];

                NSDictionary<NSString *, NSString *> *dirProps = @{
                    @"_setWebStorageDirectory:": @"LocalStorage",
                    @"_setIndexedDBDatabaseDirectory:": @"IndexedDB",
                    @"_setWebSQLDatabaseDirectory:": @"WebSQL",
                    @"_setResourceLoadStatisticsDirectory:": @"ITP",
                    @"_setCacheStorageDirectory:": @"CacheStorage",
                    @"_setServiceWorkerRegistrationDirectory:": @"ServiceWorkers",
                    @"setNetworkCacheDirectory:": @"NetworkCache",
                    @"setApplicationCacheDirectory:": @"AppCache",
                    @"setMediaCacheDirectory:": @"MediaCache",
                    @"setHSTSStorageDirectory:": @"HSTS",
                    @"setAlternativeServicesStorageDirectory:": @"AltServices",
                    @"setGeneralStorageDirectory:": @"GeneralStorage"
                };
                for (NSString *selStr in dirProps) {
                    SEL s = NSSelectorFromString(selStr);
                    if ([dsCfg respondsToSelector:s]) {
                        NSString *sub = [root stringByAppendingPathComponent:dirProps[selStr]];
                        [fm createDirectoryAtPath:sub withIntermediateDirectories:YES attributes:nil error:nil];
                        NSURL *furl = [NSURL fileURLWithPath:sub isDirectory:YES];
                        ((void (*)(id, SEL, NSURL *))objc_msgSend)(dsCfg, s, furl);
                    }
                }
                SEL cookieSel = NSSelectorFromString(@"_setCookieStorageFile:");
                if ([dsCfg respondsToSelector:cookieSel]) {
                    NSString *cookieFile = [cookiesDir stringByAppendingPathComponent:@"Cookies.binarycookies"];
                    NSURL *curl = [NSURL fileURLWithPath:cookieFile isDirectory:NO];
                    ((void (*)(id, SEL, NSURL *))objc_msgSend)(dsCfg, cookieSel, curl);
                }
                WKWebsiteDataStore *ds = ((WKWebsiteDataStore *(*)(id, SEL, id))objc_msgSend)([WKWebsiteDataStore alloc], initCfgSel, dsCfg);
                if (ds) return ds;
            }
        } @catch (__unused NSException *ex) {}
    }

    return [WKWebsiteDataStore nonPersistentDataStore];
}

void JBBridgePurgeIsolatedDataStore(NSString *uuidString,
                                    NSString *fallbackRootDir,
                                    WKWebsiteDataStore *liveStore) {
    NSUUID *uuid = (uuidString.length > 0) ? [[NSUUID alloc] initWithUUIDString:uuidString] : nil;
    if (!uuid) return;
    NSSet *types = [WKWebsiteDataStore allWebsiteDataTypes];
    NSDate *since = [NSDate dateWithTimeIntervalSince1970:0];

    void (^removeDisk)(void) = ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SEL pubRm = NSSelectorFromString(@"removeDataStoreForIdentifier:completionHandler:");
            SEL privRm = NSSelectorFromString(@"_removeDataStoreWithIdentifier:completionHandler:");
            void (^noop)(NSError *) = ^(__unused NSError *err) {};
            if ([WKWebsiteDataStore respondsToSelector:pubRm]) {
                ((void (*)(id, SEL, NSUUID *, void (^)(NSError *)))objc_msgSend)([WKWebsiteDataStore class], pubRm, uuid, noop);
            } else if ([WKWebsiteDataStore respondsToSelector:privRm]) {
                ((void (*)(id, SEL, NSUUID *, void (^)(NSError *)))objc_msgSend)([WKWebsiteDataStore class], privRm, uuid, noop);
            }
            if (fallbackRootDir.length > 0) {
                NSString *customDir = [fallbackRootDir stringByAppendingPathComponent:uuid.UUIDString.uppercaseString];
                [[NSFileManager defaultManager] removeItemAtPath:customDir error:nil];
            }
        });
    };

    if (liveStore) {
        [liveStore removeDataOfTypes:types modifiedSince:since completionHandler:^{
            removeDisk();
        }];
    } else {
        removeDisk();
    }
}

NSDictionary<NSString *, NSString *> *JBBridgeExtractLeafCertInfo(SecTrustRef trust) {
    if (!trust) return @{@"fingerprint": @"", @"subject": @""};
    SecCertificateRef leaf = NULL;
    if (@available(iOS 15.0, *)) {
        CFArrayRef chain = SecTrustCopyCertificateChain(trust);
        if (chain) {
            if (CFArrayGetCount(chain) > 0) {
                leaf = (SecCertificateRef)CFArrayGetValueAtIndex(chain, 0);
                if (leaf) CFRetain(leaf);
            }
            CFRelease(chain);
        }
    }
    if (!leaf) return @{@"fingerprint": @"", @"subject": @""};

    NSString *fpHex = @"";
    CFDataRef der = SecCertificateCopyData(leaf);
    if (der) {
        uint8_t digest[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256(CFDataGetBytePtr(der), (CC_LONG)CFDataGetLength(der), digest);
        CFRelease(der);
        NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
        for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
            [hex appendFormat:@"%02X", digest[i]];
        }
        fpHex = [hex copy];
    }

    NSString *subj = @"";
    CFStringRef summary = SecCertificateCopySubjectSummary(leaf);
    if (summary) {
        subj = [(__bridge NSString *)summary copy];
        CFRelease(summary);
    }
    CFRelease(leaf);

    return @{
        @"fingerprint": fpHex ?: @"",
        @"subject": subj ?: @""
    };
}

NSURLCredential *JBBridgeCredentialForAcceptedTrust(SecTrustRef trust) {
    CFDataRef exceptions = SecTrustCopyExceptions(trust);
    if (exceptions) {
        SecTrustSetExceptions(trust, exceptions);
        CFRelease(exceptions);
    }
    return [NSURLCredential credentialForTrust:trust];
}

static void JBInvokeVoidSelectorSafely(id target, NSString *selName) {
    if (!target || selName.length == 0) return;
    SEL sel = NSSelectorFromString(selName);
    if ([target respondsToSelector:sel]) {
        @try {
            ((void (*)(id, SEL))objc_msgSend)(target, sel);
        } @catch (__unused NSException *ex) {}
    }
}

void JBBridgeTrimWebViewMemory(WKWebView *webView, BOOL clearBFCache, BOOL suspendMedia) {
    if (!webView) return;
    if (clearBFCache) {
        JBInvokeVoidSelectorSafely(webView, @"_clearBackForwardCache");
    }
    if (suspendMedia) {
        JBInvokeVoidSelectorSafely(webView, @"_suspendAllMediaPlayback");
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    WKProcessPool *pool = webView.configuration.processPool;
    if (pool) {
        JBInvokeVoidSelectorSafely(pool, @"_clearWebProcessCache");
        JBInvokeVoidSelectorSafely(pool, @"_garbageCollectJavaScriptObjectsForTesting");
    }
#pragma clang diagnostic pop
}

void JBBridgeReleaseHostMemory(void) {
    [[NSURLCache sharedURLCache] removeAllCachedResponses];
    (void)malloc_zone_pressure_relief(NULL, 0);
}

// MARK: - iOS Lockdown Mode (CaptivePortal) Container Whitelist & Per-Webpage Bridge

static NSString *sCachedDataContainerPath = nil;
static void (^sLockdownConfigChangedBlock)(void) = nil;
static int sLockdownDarwinObserverToken = 0;

NSString *JBBridgeResolveDataContainerPath(void) {
    @synchronized([NSBundle mainBundle]) {
        NSFileManager *fm = [NSFileManager defaultManager];
        BOOL isDir = NO;
        if (sCachedDataContainerPath.length > 0 &&
            [fm fileExistsAtPath:sCachedDataContainerPath isDirectory:&isDir] && isDir) {
            return sCachedDataContainerPath;
        }

        NSString *resolved = nil;

        static dispatch_once_t lsOnce;
        dispatch_once(&lsOnce, ^{
            (void)dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_NOW);
        });
        Class proxyCls = NSClassFromString(@"LSApplicationProxy");
        SEL proxySel = NSSelectorFromString(@"applicationProxyForIdentifier:");
        SEL urlSel = NSSelectorFromString(@"dataContainerURL");
        if (proxyCls && [proxyCls respondsToSelector:proxySel]) {
            @try {
                id proxy = ((id (*)(id, SEL, NSString *))objc_msgSend)(proxyCls, proxySel, @"com.lili.jetbrowser");
                if (proxy && [proxy respondsToSelector:urlSel]) {
                    NSURL *containerURL = ((NSURL *(*)(id, SEL))objc_msgSend)(proxy, urlSel);
                    NSString *cand = containerURL.path;
                    if (cand.length > 0 && [fm fileExistsAtPath:cand isDirectory:&isDir] && isDir) {
                        resolved = cand;
                    }
                }
            } @catch (__unused NSException *ex) {}
        }

        if (resolved.length == 0) {
            NSString *appsRoot = @"/var/mobile/Containers/Data/Application";
            NSArray<NSString *> *uuidDirs = [fm contentsOfDirectoryAtPath:appsRoot error:nil];
            for (NSString *uuidName in uuidDirs) {
                NSString *candDir = [appsRoot stringByAppendingPathComponent:uuidName];
                NSString *metaPath = [candDir stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
                NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:metaPath];
                NSString *ident = [meta isKindOfClass:[NSDictionary class]] ? meta[@"MCMMetadataIdentifier"] : nil;
                if ([ident isKindOfClass:[NSString class]] && [ident isEqualToString:@"com.lili.jetbrowser"]) {
                    resolved = candDir;
                    break;
                }
            }
        }

        if (resolved.length == 0) {
            NSString *home = NSHomeDirectory();
            if ([home hasPrefix:@"/var/mobile/Containers/Data/Application/"] &&
                [fm fileExistsAtPath:home isDirectory:&isDir] && isDir) {
                resolved = home;
            }
        }

        if (resolved.length > 0) {
            sCachedDataContainerPath = [resolved copy];
            return sCachedDataContainerPath;
        }
        return @"";
    }
}

BOOL JBBridgeIsLockdownBypassIgnored(void) {
    NSString *containerPath = JBBridgeResolveDataContainerPath();
    if (containerPath.length == 0) return NO;
    NSString *ignoreMarker = [containerPath stringByAppendingPathComponent:@"System/Preferences/com.apple.WebKit.cpmconfig_ignore"];
    const char *cpath = ignoreMarker.fileSystemRepresentation;
    return (cpath && access(cpath, F_OK) == 0) ? YES : NO;
}

static BOOL sInitialRawSystemCaptivePortalMode = NO;

static void JBCaptureInitialSystemCaptivePortalModeOnce(void) {
    static dispatch_once_t rawOnce;
    dispatch_once(&rawOnce, ^{
        Class sysPrefCls = NSClassFromString(@"_WKSystemPreferences");
        SEL cpmSel = NSSelectorFromString(@"isCaptivePortalModeEnabled");
        if (sysPrefCls && [sysPrefCls respondsToSelector:cpmSel]) {
            @try {
                sInitialRawSystemCaptivePortalMode = ((BOOL (*)(id, SEL))objc_msgSend)(sysPrefCls, cpmSel);
            } @catch (__unused NSException *ex) {}
        }
    });
}

BOOL JBBridgeIsSystemLockdownModeEnabled(void) {
    JBCaptureInitialSystemCaptivePortalModeOnce();

    static dispatch_once_t ldmOnce;
    dispatch_once(&ldmOnce, ^{
        (void)dlopen("/System/Library/PrivateFrameworks/LockdownMode.framework/LockdownMode", RTLD_LAZY);
    });
    Class ldmCls = NSClassFromString(@"LockdownModeManager");
    SEL sharedSel = NSSelectorFromString(@"shared");
    SEL enabledSel = NSSelectorFromString(@"enabled");
    if (ldmCls && [ldmCls respondsToSelector:sharedSel]) {
        @try {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(ldmCls, sharedSel);
            if (mgr && [mgr respondsToSelector:enabledSel]) {
                return ((BOOL (*)(id, SEL))objc_msgSend)(mgr, enabledSel);
            }
        } @catch (__unused NSException *ex) {}
    }

    Boolean hasKey = 0;
    Boolean cfEnabled = CFPreferencesGetAppBooleanValue(
        CFSTR("LDMGlobalEnabled"),
        kCFPreferencesAnyApplication,
        &hasKey
    );
    if (hasKey) {
        return cfEnabled ? YES : NO;
    }

    NSDictionary *globalPrefs = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/.GlobalPreferences.plist"];
    id ldmVal = [globalPrefs isKindOfClass:[NSDictionary class]] ? globalPrefs[@"LDMGlobalEnabled"] : nil;
    if ([ldmVal respondsToSelector:@selector(boolValue)]) {
        return [ldmVal boolValue];
    }

    return sInitialRawSystemCaptivePortalMode;
}

BOOL JBBridgeSyncProcessLockdownState(int overrideMode) {
    JBCaptureInitialSystemCaptivePortalModeOnce();

    SEL setSel = NSSelectorFromString(@"_setCaptivePortalModeEnabledGloballyForTesting:");
    SEL clearSel = NSSelectorFromString(@"_clearCaptivePortalModeEnabledGloballyForTesting");
    Class poolCls = NSClassFromString(@"WKProcessPool");
    if (!poolCls) return NO;

    if (overrideMode == 1) {
        if ([poolCls respondsToSelector:setSel]) {
            @try {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(poolCls, setSel, NO);
            } @catch (__unused NSException *ex) {}
        }
        return YES;
    }

    if (overrideMode == 2) {
        if ([poolCls respondsToSelector:setSel]) {
            @try {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(poolCls, setSel, YES);
            } @catch (__unused NSException *ex) {}
        }
        return NO;
    }

    BOOL hasBypassIgnore = JBBridgeIsLockdownBypassIgnored();
    if (hasBypassIgnore) {
        if ([poolCls respondsToSelector:setSel]) {
            @try {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(poolCls, setSel, NO);
            } @catch (__unused NSException *ex) {}
        }
        return YES;
    }

    if ([poolCls respondsToSelector:clearSel]) {
        @try {
            ((void (*)(id, SEL))objc_msgSend)(poolCls, clearSel);
        } @catch (__unused NSException *ex) {}
    }
    return NO;
}

static void JBDarwinLockdownConfigChangedCallback(
    __unused CFNotificationCenterRef center,
    __unused void *observer,
    __unused CFStringRef name,
    __unused const void *object,
    __unused CFDictionaryRef userInfo
) {
    dispatch_async(dispatch_get_main_queue(), ^{
        void (^cb)(void) = nil;
        @synchronized([NSBundle mainBundle]) {
            cb = sLockdownConfigChangedBlock;
        }
        if (cb) {
            cb();
        }
    });
}

void JBBridgeRegisterLockdownConfigChangedHandler(void (^handler)(void)) {
    @synchronized([NSBundle mainBundle]) {
        sLockdownConfigChangedBlock = [handler copy];
    }
    static dispatch_once_t regOnce;
    dispatch_once(&regOnce, ^{
        CFNotificationCenterRef darwin = CFNotificationCenterGetDarwinNotifyCenter();
        if (darwin) {
            CFNotificationCenterAddObserver(
                darwin,
                &sLockdownDarwinObserverToken,
                JBDarwinLockdownConfigChangedCallback,
                CFSTR("WKCaptivePortalModeContainerConfigurationChanged"),
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );
        }
    });
}

void JBBridgeApplyWebpageLockdownPreference(WKWebpagePreferences *prefs, BOOL lockdownEnabled) {
    if (!prefs) return;
    SEL pubSel = NSSelectorFromString(@"setLockdownModeEnabled:");
    if ([prefs respondsToSelector:pubSel]) {
        @try {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(prefs, pubSel, lockdownEnabled);
            return;
        } @catch (__unused NSException *ex) {}
    }
    SEL privSel = NSSelectorFromString(@"_setCaptivePortalModeEnabled:");
    if ([prefs respondsToSelector:privSel]) {
        @try {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(prefs, privSel, lockdownEnabled);
        } @catch (__unused NSException *ex) {}
    }
}

// MARK: - WebKit Hidden Modern Feature Unlocker & Direct MobileSafari Launcher

static BOOL JBFeatureMatchesModernAllowlist(NSString *ident) {
    if (ident.length == 0) return NO;
    static NSArray<NSString *> *patterns = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        patterns = @[
            @"requestidlecallback",
            @"offscreencanvas",
            @"fetchpriority",
            @"csssubgrid",
            @"subgrid",
            @"cssnesting",
            @"popoverattribute",
            @"haspseudoclass",
            @"csshas",
            @"broadcastchannel",
            @"compressionstream",
            @"declarativeshadowdom",
            @"dialogelement",
            @"lazyimageloading",
            @"lazyiframeloading",
            @"readablebytestream",
            @"modulepreload",
            @"scrolltotextfragment",
            @"inertattribute"
        ];
    });
    NSString *low = ident.lowercaseString;
    for (NSString *pat in patterns) {
        if ([low containsString:pat]) {
            return YES;
        }
    }
    return NO;
}

static NSString *JBExtractFeatureIdentifier(id feature) {
    if (!feature) return @"";
    SEL keySel = NSSelectorFromString(@"key");
    SEL nameSel = NSSelectorFromString(@"name");
    NSString *keyStr = nil;
    NSString *nameStr = nil;
    @try {
        if ([feature respondsToSelector:keySel]) {
            id v = ((id (*)(id, SEL))objc_msgSend)(feature, keySel);
            if ([v isKindOfClass:[NSString class]]) keyStr = v;
        }
        if ([feature respondsToSelector:nameSel]) {
            id v = ((id (*)(id, SEL))objc_msgSend)(feature, nameSel);
            if ([v isKindOfClass:[NSString class]]) nameStr = v;
        }
    } @catch (__unused NSException *ex) {}
    if (keyStr.length > 0) return keyStr;
    return nameStr ?: @"";
}

NSArray<NSString *> *JBBridgeUnlockWebKitExperimentalFeatures(WKPreferences *prefs, BOOL enableModernFeatures) {
    NSMutableArray<NSString *> *toggled = [NSMutableArray array];
    if (!prefs || !enableModernFeatures) return toggled;

    Class prefCls = [WKPreferences class];
    NSArray<NSDictionary<NSString *, NSString *> *> *families = @[
        @{@"list": @"_features", @"setter": @"_setEnabled:forFeature:"},
        @{@"list": @"_experimentalFeatures", @"setter": @"_setEnabled:forExperimentalFeature:"},
        @{@"list": @"_internalFeatures", @"setter": @"_setEnabled:forFeature:"}
    ];

    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSDictionary<NSString *, NSString *> *fam in families) {
        SEL listSel = NSSelectorFromString(fam[@"list"]);
        SEL setSel = NSSelectorFromString(fam[@"setter"]);
        if (![prefCls respondsToSelector:listSel] || ![prefs respondsToSelector:setSel]) {
            continue;
        }
        NSMethodSignature *sig = [prefs methodSignatureForSelector:setSel];
        if (!sig || sig.numberOfArguments != 4) {
            continue;
        }
        @try {
            id listObj = ((id (*)(id, SEL))objc_msgSend)(prefCls, listSel);
            if (![listObj isKindOfClass:[NSArray class]]) continue;
            for (id feat in (NSArray *)listObj) {
                NSString *ident = JBExtractFeatureIdentifier(feat);
                if (ident.length == 0 || [seen containsObject:ident]) continue;
                if (!JBFeatureMatchesModernAllowlist(ident)) continue;
                [seen addObject:ident];
                ((void (*)(id, SEL, BOOL, id))objc_msgSend)(prefs, setSel, YES, feat);
                [toggled addObject:ident];
            }
        } @catch (__unused NSException *ex) {}
    }

    return toggled;
}

BOOL JBBridgeOpenURLInSystemSafari(NSURL *url) {
    if (!url) return NO;
    NSString *scheme = url.scheme.lowercaseString;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) {
        return NO;
    }

    static dispatch_once_t lsOnce;
    dispatch_once(&lsOnce, ^{
        (void)dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY);
    });

    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    SEL defSel = NSSelectorFromString(@"defaultWorkspace");
    if (!wsCls || ![wsCls respondsToSelector:defSel]) return NO;

    @try {
        id ws = ((id (*)(id, SEL))objc_msgSend)(wsCls, defSel);
        if (!ws) return NO;

        SEL opSel = NSSelectorFromString(@"operationToOpenResource:usingApplication:uniqueDocumentIdentifier:isContentManaged:sourceAuditToken:userInfo:options:delegate:");
        if ([ws respondsToSelector:opSel]) {
            id op = ((id (*)(id, SEL, NSURL *, NSString *, NSString *, BOOL, const void *, NSDictionary *, NSDictionary *, id))objc_msgSend)(
                ws,
                opSel,
                url,
                @"com.apple.mobilesafari",
                nil,
                NO,
                NULL,
                nil,
                nil,
                nil
            );
            if ([op isKindOfClass:[NSOperation class]]) {
                [(NSOperation *)op start];
                return YES;
            }
        }
    } @catch (__unused NSException *ex) {}

    return NO;
}
