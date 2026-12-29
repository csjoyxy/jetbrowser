// JetBrowserBridge.m — Low-level POSIX / ObjC-runtime / WebKit SPI / Security bridge for JetBrowser.

#import "JetBrowserBridge.h"
#import <CoreFoundation/CoreFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <sqlite3.h>
#include <dlfcn.h>
#include <spawn.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <time.h>
#include <sys/wait.h>
#include <sys/stat.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <errno.h>
#include <stdatomic.h>
#include <malloc/malloc.h>
#include <mach/mach.h>

#define POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE 1
extern int posix_spawnattr_set_persona_np(const posix_spawnattr_t *, uid_t, uint32_t);
extern int posix_spawnattr_set_persona_uid_np(const posix_spawnattr_t *, uid_t);
extern int posix_spawnattr_set_persona_gid_np(const posix_spawnattr_t *, uid_t);
extern char **environ;

typedef void (^JBLSCompletionBlock)(BOOL success, NSError * _Nullable error);

// Pointer-only interface for ARC-safe dynamic SPI dispatch (never instantiated directly)
@interface JBPrivateDynamicObject : NSObject
- (nullable instancetype)initWithURL:(NSURL *)url error:(NSError * _Nullable * _Nullable)error;
- (nullable id)bundleRecord;
- (nullable NSString *)bundleIdentifier;
- (BOOL)isWebBrowser;
- (BOOL)isEligibleWebBrowser;
- (nullable instancetype)initWithBundleIdentifier:(NSString *)bundleIdentifier
                                 allowPlaceholder:(BOOL)allowPlaceholder
                                            error:(NSError * _Nullable * _Nullable)error;
- (nullable id)applicationForOpeningResource:(NSURL *)url;
- (void)_LSClearSchemaCaches;
- (nullable NSURL *)securePeferencesFileURL;
- (void)setDefaultWebBrowserToApplicationRecord:(id)record
                              completionHandler:(nullable JBLSCompletionBlock)completion;
- (BOOL)registerApplicationDictionary:(NSDictionary *)dict;
- (nullable instancetype)initWithConfiguration:(id)configuration checkIntegrity:(BOOL)checkIntegrity;
- (nullable id)listWithID:(int)folderID;
- (nullable NSArray *)bookmarkArray;
- (int)identifier;
- (int)parentID;
- (BOOL)isFolder;
- (nullable NSString *)title;
- (nullable NSString *)address;
@end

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

static BOOL JBIsLockdownScanCancelled(uint64_t expectedCancelGen);

static NSString *JBRunJetBrowserCtlInternal(
    NSArray<NSString *> *args,
    int *exitCodeOut,
    BOOL watchLockdownCancel,
    uint64_t expectedCancelGen,
    BOOL *cancelledOut
) {
    if (exitCodeOut) *exitCodeOut = -1;
    if (cancelledOut) *cancelledOut = NO;
    if (watchLockdownCancel && JBIsLockdownScanCancelled(expectedCancelGen)) {
        if (cancelledOut) *cancelledOut = YES;
        return @"";
    }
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
            if (watchLockdownCancel && JBIsLockdownScanCancelled(expectedCancelGen)) {
                if (cancelledOut) *cancelledOut = YES;
                break;
            }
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

NSString *JBBridgeRunJetBrowserCtl(NSArray<NSString *> *args, int *exitCodeOut) {
    return JBRunJetBrowserCtlInternal(args, exitCodeOut, NO, 0, NULL);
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

WKWebsiteDataStore *JBBridgeCreateIsolatedDataStore(NSString *uuidString,
                                                    NSString *fallbackRootDir,
                                                    NSInteger * _Nullable outTier) {
    if (outTier) *outTier = 0;
    NSUUID *uuid = (uuidString.length > 0) ? [[NSUUID alloc] initWithUUIDString:uuidString] : nil;
    if (!uuid) return [WKWebsiteDataStore defaultDataStore];

    // Tier 1: iOS 17.0+ public API
    SEL pubSel = NSSelectorFromString(@"dataStoreForIdentifier:");
    if ([WKWebsiteDataStore respondsToSelector:pubSel]) {
        WKWebsiteDataStore *ds = ((WKWebsiteDataStore *(*)(id, SEL, NSUUID *))objc_msgSend)([WKWebsiteDataStore class], pubSel, uuid);
        if (ds) {
            if (outTier) *outTier = 1;
            return ds;
        }
    }

    // Tier 2: iOS 16.4+ _WKWebsiteDataStoreConfiguration initWithIdentifier: + _initWithConfiguration:
    Class cfgCls = NSClassFromString(@"_WKWebsiteDataStoreConfiguration");
    SEL initIdSel = NSSelectorFromString(@"initWithIdentifier:");
    SEL initCfgSel = NSSelectorFromString(@"_initWithConfiguration:");
    if (cfgCls && [cfgCls instancesRespondToSelector:initIdSel] &&
        [WKWebsiteDataStore instancesRespondToSelector:initCfgSel]) {
        @try {
            id dsCfg = ((id (*)(id, SEL, NSUUID *))objc_msgSend)([cfgCls alloc], initIdSel, uuid);
            if (dsCfg) {
                WKWebsiteDataStore *ds = ((WKWebsiteDataStore *(*)(id, SEL, id))objc_msgSend)([WKWebsiteDataStore alloc], initCfgSel, dsCfg);
                if (ds) {
                    if (outTier) *outTier = 2;
                    return ds;
                }
            }
        } @catch (__unused NSException *ex) {}
    }

    // Tier 3: iOS 15.0 - 16.3 persistent custom directory fallback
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
                if (ds) {
                    if (outTier) *outTier = 3;
                    return ds;
                }
            }
        } @catch (__unused NSException *ex) {}
    }

    return [WKWebsiteDataStore nonPersistentDataStore];
}

static void JBDispatchPurgeCompletion(void (^ _Nullable completion)(BOOL succeeded, NSString * _Nullable detail),
                                      BOOL succeeded,
                                      NSString * _Nullable detail) {
    if (!completion) return;
    if ([NSThread isMainThread]) {
        completion(succeeded, detail);
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(succeeded, detail);
        });
    }
}

void JBBridgePurgeIsolatedDataStore(NSString *uuidString,
                                    NSString *fallbackRootDir,
                                    void (^ _Nullable completion)(BOOL succeeded, NSString * _Nullable detail)) {
    NSUUID *uuid = (uuidString.length > 0) ? [[NSUUID alloc] initWithUUIDString:uuidString] : nil;
    if (!uuid) {
        JBDispatchPurgeCompletion(completion, NO, @"invalid_uuid");
        return;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        // Only touch App-owned Tier 3 fallback dir; never delete system WebKit directories directly
        BOOL tier3Existed = NO;
        BOOL tier3Removed = NO;
        NSError *tier3Err = nil;
        if (fallbackRootDir.length > 0) {
            NSString *customDir = [fallbackRootDir stringByAppendingPathComponent:uuid.UUIDString.uppercaseString];
            NSFileManager *fm = [NSFileManager defaultManager];
            if ([fm fileExistsAtPath:customDir]) {
                tier3Existed = YES;
                tier3Removed = [fm removeItemAtPath:customDir error:&tier3Err];
            }
        }

        NSString *tier3Note = @"";
        if (tier3Existed) {
            tier3Note = tier3Removed
                ? @" tier3=removed"
                : [NSString stringWithFormat:@" tier3_err=%@", tier3Err.localizedDescription ?: @"remove_failed"];
        }

        SEL pubRm = NSSelectorFromString(@"removeDataStoreForIdentifier:completionHandler:");
        SEL privRm = NSSelectorFromString(@"_removeDataStoreWithIdentifier:completionHandler:");

        if ([WKWebsiteDataStore respondsToSelector:pubRm]) {
            @try {
                void (^cb)(NSError *) = ^(NSError *err) {
                    BOOL ok = (err == nil) && (!tier3Existed || tier3Removed);
                    NSString *detail = (err == nil)
                        ? [NSString stringWithFormat:@"tier=1 ok%@", tier3Note]
                        : [NSString stringWithFormat:@"tier=1 err=%@:%ld(%@)%@",
                           err.domain ?: @"unknown",
                           (long)err.code,
                           err.localizedDescription ?: @"-",
                           tier3Note];
                    JBDispatchPurgeCompletion(completion, ok, detail);
                };
                ((void (*)(id, SEL, NSUUID *, void (^)(NSError *)))objc_msgSend)([WKWebsiteDataStore class], pubRm, uuid, cb);
            } @catch (NSException *ex) {
                NSString *detail = [NSString stringWithFormat:@"tier=1 exception=%@%@", ex.reason ?: ex.name ?: @"unknown", tier3Note];
                JBDispatchPurgeCompletion(completion, NO, detail);
            }
            return;
        }

        if ([WKWebsiteDataStore respondsToSelector:privRm]) {
            @try {
                void (^cb)(NSError *) = ^(NSError *err) {
                    BOOL ok = (err == nil) && (!tier3Existed || tier3Removed);
                    NSString *detail = (err == nil)
                        ? [NSString stringWithFormat:@"tier=2 spi=_removeDataStoreWithIdentifier ok%@", tier3Note]
                        : [NSString stringWithFormat:@"tier=2 spi=_removeDataStoreWithIdentifier err=%@:%ld(%@)%@",
                           err.domain ?: @"unknown",
                           (long)err.code,
                           err.localizedDescription ?: @"-",
                           tier3Note];
                    JBDispatchPurgeCompletion(completion, ok, detail);
                };
                ((void (*)(id, SEL, NSUUID *, void (^)(NSError *)))objc_msgSend)([WKWebsiteDataStore class], privRm, uuid, cb);
            } @catch (NSException *ex) {
                NSString *detail = [NSString stringWithFormat:@"tier=2 spi=_removeDataStoreWithIdentifier exception=%@%@", ex.reason ?: ex.name ?: @"unknown", tier3Note];
                JBDispatchPurgeCompletion(completion, NO, detail);
            }
            return;
        }

        if (tier3Existed) {
            BOOL ok = tier3Removed;
            NSString *detail = ok
                ? @"tier=3 ok"
                : [NSString stringWithFormat:@"tier=3 err=%@", tier3Err.localizedDescription ?: @"remove_failed"];
            JBDispatchPurgeCompletion(completion, ok, detail);
            return;
        }

        if (@available(iOS 16.4, *)) {
            JBDispatchPurgeCompletion(completion, NO, @"tier=2 spi_unavailable");
        } else {
            JBDispatchPurgeCompletion(completion, YES, @"tier=3 ok");
        }
    });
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

static BOOL sSPISupportsClearBFCache = NO;
static BOOL sSPISupportsFlushCookiesComp = NO;
static BOOL sSPISupportsFlushCookiesAlt = NO;
static BOOL sSPISupportsClearWebProcessCache = NO;

static void JBInitPrivateWebKitSPICapabilitiesOnce(void) {
    static dispatch_once_t spiOnce;
    dispatch_once(&spiOnce, ^{
        sSPISupportsClearBFCache = [WKWebView instancesRespondToSelector:NSSelectorFromString(@"_clearBackForwardCache")];
        sSPISupportsFlushCookiesComp = [WKHTTPCookieStore instancesRespondToSelector:NSSelectorFromString(@"_flushCookiesWithCompletionHandler:")];
        sSPISupportsFlushCookiesAlt = [WKHTTPCookieStore instancesRespondToSelector:NSSelectorFromString(@"_flushCookies")];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        sSPISupportsClearWebProcessCache = [WKProcessPool instancesRespondToSelector:NSSelectorFromString(@"_clearWebProcessCache")];
#pragma clang diagnostic pop
    });
}

BOOL JBBridgeSupportsClearBFCache(void) {
    JBInitPrivateWebKitSPICapabilitiesOnce();
    return sSPISupportsClearBFCache;
}

void JBBridgeTrimWebViewMemory(WKWebView *webView, BOOL clearBFCache, BOOL suspendMedia) {
    if (!webView) return;
    if (clearBFCache && JBBridgeSupportsClearBFCache()) {
        JBInvokeVoidSelectorSafely(webView, @"_clearBackForwardCache");
    }
    if (suspendMedia) {
        JBInvokeVoidSelectorSafely(webView, @"_suspendAllMediaPlayback");
    }
}

NSDictionary<NSString *, NSNumber *> *JBBridgeProbePrivateWebKitSPIs(void) {
    JBInitPrivateWebKitSPICapabilitiesOnce();
    return @{
        @"clearBFCache": @(sSPISupportsClearBFCache),
        @"flushCookiesComp": @(sSPISupportsFlushCookiesComp),
        @"flushCookiesAlt": @(sSPISupportsFlushCookiesAlt),
        @"clearWebProcessCache": @(sSPISupportsClearWebProcessCache)
    };
}

void JBBridgeReapWebContentPIDsAsync(NSArray<NSNumber *> *victimPIDs,
                                     NSArray<NSNumber *> *protectedPIDs) {
    if (victimPIDs.count == 0) return;
    NSSet<NSNumber *> *protectedSet = [NSSet setWithArray:(protectedPIDs ?: @[])];
    NSMutableOrderedSet<NSString *> *victimArgs = [NSMutableOrderedSet orderedSet];
    for (NSNumber *num in victimPIDs) {
        pid_t p = (pid_t)[num intValue];
        if (p > 1 && ![protectedSet containsObject:@(p)]) {
            [victimArgs addObject:[NSString stringWithFormat:@"%d", (int)p]];
        }
    }
    if (victimArgs.count == 0) return;

    NSArray<NSString *> *victimsCopy = [victimArgs.array copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<NSString *> *args = [NSMutableArray arrayWithObject:@"--reap-webcontent"];
        [args addObjectsFromArray:victimsCopy];
        int rc = -1;
        (void)JBBridgeRunJetBrowserCtl(args, &rc);
        // Fallback direct POSIX signal if helper was unavailable
        if (rc != 0) {
            for (NSString *pStr in victimsCopy) {
                pid_t p = (pid_t)[pStr intValue];
                if (p > 1) (void)kill(p, SIGKILL);
            }
        }
    });
}

NSArray<NSNumber *> *JBBridgeForceCloseWebViewReturningVictimPIDs(WKWebView *webView,
                                                                  BOOL flushSharedPool) {
    if (!webView) return @[];

    pid_t cpid = JBBridgeWebViewContentPID(webView);
    pid_t ppid = JBBridgeWebViewProvisionalPID(webView);

    JBInvokeVoidSelectorSafely(webView, @"_suspendAllMediaPlayback");
    if (JBBridgeSupportsClearBFCache()) {
        JBInvokeVoidSelectorSafely(webView, @"_clearBackForwardCache");
    }

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    id pool = webView.configuration.processPool;
#pragma clang diagnostic pop

    // Synchronously tear down WebPageProxy so WebContent does not wait for autorelease drain
    JBInvokeVoidSelectorSafely(webView, @"_close");

    if (flushSharedPool && pool) {
        JBInvokeVoidSelectorSafely(pool, @"_clearWebProcessCache");
        JBInvokeVoidSelectorSafely(pool, @"_garbageCollectJavaScriptObjectsForTesting");
    }

    NSMutableArray<NSNumber *> *victims = [NSMutableArray arrayWithCapacity:2];
    if (cpid > 1) {
        [victims addObject:@(cpid)];
    }
    if (ppid > 1 && ppid != cpid) {
        [victims addObject:@(ppid)];
    }

    (void)malloc_zone_pressure_relief(NULL, 0);
    return victims;
}

NSInteger JBBridgeForceCloseAndReapWebView(WKWebView *webView,
                                           NSArray<NSNumber *> *protectedPIDs,
                                           BOOL flushSharedPool) {
    if (!webView) return 0;

    NSArray<NSNumber *> *victims = JBBridgeForceCloseWebViewReturningVictimPIDs(webView, flushSharedPool);
    NSSet<NSNumber *> *protectedSet = [NSSet setWithArray:(protectedPIDs ?: @[])];
    NSInteger estimatedMB = 0;
    for (NSNumber *num in victims) {
        pid_t p = (pid_t)[num intValue];
        if (p > 1 && ![protectedSet containsObject:@(p)]) {
            NSInteger mb = JBBridgeProcessFootprintMB(p);
            if (mb > 0) estimatedMB += mb;
        }
    }

    JBBridgeReapWebContentPIDsAsync(victims, protectedPIDs);
    return estimatedMB;
}

void JBBridgeReleaseMallocPressure(void) {
    (void)malloc_zone_pressure_relief(NULL, 0);
}

void JBBridgeReleaseHostMemory(void) {
    [[NSURLCache sharedURLCache] removeAllCachedResponses];
    (void)malloc_zone_pressure_relief(NULL, 0);
}

struct jb_rusage_info_v4 {
    uint8_t  ri_uuid[16];
    uint64_t ri_user_time;
    uint64_t ri_system_time;
    uint64_t ri_pkg_idle_wkups;
    uint64_t ri_interrupt_wkups;
    uint64_t ri_pageins;
    uint64_t ri_wired_size;
    uint64_t ri_resident_size;
    uint64_t ri_phys_footprint;
    uint64_t ri_reserved[28];
};

NSInteger JBBridgeCurrentProcessFootprintMB(void) {
    task_vm_info_data_t vmInfo;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t kr = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vmInfo, &count);
    if (kr == KERN_SUCCESS) {
        return (NSInteger)(vmInfo.phys_footprint / (1024ULL * 1024ULL));
    }
    return -1;
}

NSInteger JBBridgeProcessFootprintMB(pid_t pid) {
    if (pid <= 0) {
        return -1;
    }
    if (pid == getpid()) {
        return JBBridgeCurrentProcessFootprintMB();
    }
    typedef int (*JBProcPidRusageFn)(int pid, int flavor, void *buffer);
    static JBProcPidRusageFn sProcPidRusage = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sProcPidRusage = (JBProcPidRusageFn)dlsym(RTLD_DEFAULT, "proc_pid_rusage");
    });
    if (!sProcPidRusage) {
        return -1;
    }
    struct jb_rusage_info_v4 ri;
    memset(&ri, 0, sizeof(ri));
    // RUSAGE_INFO_V4 == 4 on Darwin/XNU
    if (sProcPidRusage((int)pid, 4, (void *)&ri) == 0) {
        return (NSInteger)(ri.ri_phys_footprint / (1024ULL * 1024ULL));
    }
    return -1;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
@interface WKProcessPool (JBPrivateInit)
- (instancetype)_initWithConfiguration:(id)configuration;
@end

static WKProcessPool *JBSharedBFCacheProcessPool(void) {
    static WKProcessPool *sPool = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cfgCls = NSClassFromString(@"_WKProcessPoolConfiguration");
        SEL initCfgSel = NSSelectorFromString(@"_initWithConfiguration:");
        if (cfgCls && [WKProcessPool instancesRespondToSelector:initCfgSel]) {
            @try {
                id poolCfg = [[cfgCls alloc] init];
                if (poolCfg) {
                    for (NSString *selStr in @[@"setPageCacheEnabled:", @"setUsesBackForwardCache:"]) {
                        SEL s = NSSelectorFromString(selStr);
                        if ([poolCfg respondsToSelector:s]) {
                            ((void (*)(id, SEL, BOOL))objc_msgSend)(poolCfg, s, YES);
                        }
                    }
                    sPool = [[WKProcessPool alloc] _initWithConfiguration:poolCfg];
                }
            } @catch (__unused NSException *ex) {}
        }
        if (!sPool) {
            sPool = [[WKProcessPool alloc] init];
        }
    });
    return sPool;
}

void JBBridgeAttachSharedBFCacheProcessPool(WKWebViewConfiguration *config) {
    if (!config) return;
    config.processPool = JBSharedBFCacheProcessPool();
}

void JBBridgeTrimSharedProcessPool(WKWebView *anchorWebView) {
    id pool = anchorWebView ? anchorWebView.configuration.processPool : JBSharedBFCacheProcessPool();
    if (pool) {
        JBInvokeVoidSelectorSafely(pool, @"_clearWebProcessCache");
        JBInvokeVoidSelectorSafely(pool, @"_garbageCollectJavaScriptObjectsForTesting");
    }
}
#pragma clang diagnostic pop

void JBBridgeConfigureBFCachePreferences(WKPreferences *prefs) {
    if (!prefs) return;
    for (NSString *selStr in @[@"_setUsesPageCache:", @"_setPageCacheSupportsPlugins:"]) {
        SEL s = NSSelectorFromString(selStr);
        if ([prefs respondsToSelector:s]) {
            @try {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(prefs, s, YES);
            } @catch (__unused NSException *ex) {}
        }
    }
}

// MARK: - Unlock Hidden Stable WebKit Experimental & Internal Features

static NSArray<NSString *> *sLastUnlockedFeatureKeys = nil;

NSArray<NSString *> *JBBridgeLastUnlockedExperimentalFeatureKeys(void) {
    @synchronized([WKPreferences class]) {
        return sLastUnlockedFeatureKeys ?: @[];
    }
}

NSInteger JBBridgeUnlockExperimentalWebKitFeatures(WKPreferences *prefs) {
    if (!prefs) return 0;

    static NSSet<NSString *> *sTargetKeys = nil;
    static dispatch_once_t onceKeys;
    dispatch_once(&onceKeys, ^{
        // Keep production-stable or beneficial WebKit features while excluding unfinished iOS 16.4
        // flags that conflict with WebCompatEngine or break Angular/Gemini async hydration.
        sTargetKeys = [NSSet setWithArray:@[
            @"OffscreenCanvas",
            @"OffscreenCanvasInWorkers",
            @"CSSSubgrid",
            @"CSSGridSubgrid",
            @"FetchPriority",
            @"WebCodecs",
            @"ImportMaps",
            @"ConstructableStylesheets",
            @"LazyImageLoading",
            @"StorageAccessAPI",
            @"UserActivationAPI"
        ]];
    });

    NSInteger unlockedCount = 0;

    // Enable HTML5 Element Fullscreen API safely if available on WKPreferences
    SEL fsSel = NSSelectorFromString(@"_setFullScreenEnabled:");
    if ([prefs respondsToSelector:fsSel]) {
        @try {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(prefs, fsSel, YES);
        } @catch (__unused NSException *ex) {}
    }

    Class prefCls = [WKPreferences class];
    SEL keySel = NSSelectorFromString(@"key");
    NSArray<NSString *> *listSelectors = @[@"_experimentalFeatures", @"_features", @"_internalFeatures"];
    NSArray<NSString *> *setterSelectors = @[
        @"_setEnabled:forExperimentalFeature:",
        @"_setEnabled:forFeature:",
        @"_setEnabled:forInternalDebugFeature:"
    ];

    NSMutableSet<NSString *> *alreadyEnabled = [NSMutableSet set];

    for (NSString *listSelName in listSelectors) {
        SEL listSel = NSSelectorFromString(listSelName);
        if (![prefCls respondsToSelector:listSel]) continue;

        NSArray *features = nil;
        @try {
            features = ((NSArray *(*)(id, SEL))objc_msgSend)(prefCls, listSel);
        } @catch (__unused NSException *ex) {
            features = nil;
        }
        if (![features isKindOfClass:[NSArray class]]) continue;

        for (id feat in features) {
            if (![feat respondsToSelector:keySel]) continue;
            NSString *featKey = nil;
            @try {
                featKey = ((NSString *(*)(id, SEL))objc_msgSend)(feat, keySel);
            } @catch (__unused NSException *ex) {
                featKey = nil;
            }
            if (![featKey isKindOfClass:[NSString class]] || featKey.length == 0) continue;
            // UnifiedWebPreferences.yaml keys usually carry an "Enabled" suffix (e.g. CSSNestingEnabled)
            NSString *baseKey = ([featKey hasSuffix:@"Enabled"] && featKey.length > 7)
                ? [featKey substringToIndex:(featKey.length - 7)]
                : featKey;
            BOOL matchesTarget = [sTargetKeys containsObject:featKey] || [sTargetKeys containsObject:baseKey];
            if (!matchesTarget || [alreadyEnabled containsObject:featKey]) continue;

            for (NSString *setSelName in setterSelectors) {
                SEL setSel = NSSelectorFromString(setSelName);
                if ([prefs respondsToSelector:setSel]) {
                    @try {
                        ((void (*)(id, SEL, BOOL, id))objc_msgSend)(prefs, setSel, YES, feat);
                        [alreadyEnabled addObject:featKey];
                        unlockedCount++;
                        break;
                    } @catch (__unused NSException *ex) {}
                }
            }
        }
    }

    NSArray<NSString *> *sortedKeys = [[alreadyEnabled allObjects] sortedArrayUsingSelector:@selector(compare:)];
    @synchronized([WKPreferences class]) {
        sLastUnlockedFeatureKeys = sortedKeys;
    }

    return unlockedCount;
}

void JBBridgeConfigureWebViewModernExtras(WKWebView *webView, BOOL inspectable) {
    if (!webView) return;
    // Enable Web Inspector on demand only (e.g. verbose logging) to avoid persistent debug overhead
    SEL inspSel = NSSelectorFromString(@"setInspectable:");
    if ([webView respondsToSelector:inspSel]) {
        @try {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(webView, inspSel, inspectable);
        } @catch (__unused NSException *ex) {}
    }
}

// MARK: - iOS Lockdown Mode (CaptivePortal) Container Whitelist & Per-Webpage Bridge

static NSString *sCachedDataContainerPath = nil;
static void (^sLockdownConfigChangedBlock)(void) = nil;
static int sLockdownDarwinObserverToken = 0;
static _Atomic uint64_t sLockdownSelfDarwinPostMs = 0;

static void JBPostLockdownConfigChangedDarwinNotification(void) {
    CFNotificationCenterRef darwin = CFNotificationCenterGetDarwinNotifyCenter();
    if (!darwin) return;
    atomic_store_explicit(&sLockdownSelfDarwinPostMs, JBMonotonicMillis(), memory_order_release);
    CFNotificationCenterPostNotification(
        darwin,
        CFSTR("WKCaptivePortalModeContainerConfigurationChanged"),
        NULL,
        NULL,
        YES
    );
}

NSString *JBBridgeResolveDataContainerPath(void) {
    @synchronized([NSBundle mainBundle]) {
        NSFileManager *fm = [NSFileManager defaultManager];
        BOOL isDir = NO;
        if (sCachedDataContainerPath.length > 0 &&
            [fm fileExistsAtPath:sCachedDataContainerPath isDirectory:&isDir] && isDir) {
            return sCachedDataContainerPath;
        }

        NSString *resolved = nil;

        // 1. Primary: MobileCoreServices -> LSApplicationProxy.dataContainerURL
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

        // 2. Fallback: scan /var/mobile/Containers/Data/Application/<UUID>/.com.apple.mobile_container_manager.metadata.plist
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

        // 3. Provision via MobileContainerManager if no-sandbox installation has not created a data container yet
        if (resolved.length == 0) {
            static dispatch_once_t mcmOnce;
            dispatch_once(&mcmOnce, ^{
                (void)dlopen("/System/Library/PrivateFrameworks/MobileContainerManager.framework/MobileContainerManager", RTLD_LAZY);
            });
            Class mcmDataCls = NSClassFromString(@"MCMAppDataContainer");
            SEL createSel = NSSelectorFromString(@"containerWithIdentifier:createIfNecessary:existed:error:");
            SEL mcmUrlSel = NSSelectorFromString(@"url");
            if (mcmDataCls && [mcmDataCls respondsToSelector:createSel]) {
                @try {
                    BOOL existed = NO;
                    NSError *mcmErr = nil;
                    id containerObj = ((id (*)(id, SEL, NSString *, BOOL, BOOL *, NSError **))objc_msgSend)(
                        mcmDataCls, createSel, @"com.lili.jetbrowser", YES, &existed, &mcmErr);
                    if (containerObj && [containerObj respondsToSelector:mcmUrlSel]) {
                        NSURL *u = ((NSURL *(*)(id, SEL))objc_msgSend)(containerObj, mcmUrlSel);
                        NSString *cand = u.path;
                        if (cand.length > 0 && [fm fileExistsAtPath:cand isDirectory:&isDir] && isDir) {
                            resolved = cand;
                        }
                    }
                } @catch (__unused NSException *ex) {}
            }
        }

        // 4. Secondary fallback if NSHomeDirectory() already points to an app container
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

    NSString *sysMarker = [containerPath stringByAppendingPathComponent:@"System/Preferences/com.apple.WebKit.cpmconfig_ignore"];
    const char *csys = sysMarker.fileSystemRepresentation;
    if (csys && access(csys, F_OK) == 0) return YES;

    NSString *libMarker = [containerPath stringByAppendingPathComponent:@"Library/Preferences/com.apple.WebKit.cpmconfig_ignore"];
    const char *clib = libMarker.fileSystemRepresentation;
    if (clib && access(clib, F_OK) == 0) return YES;

    Class wkSys = NSClassFromString(@"_WKSystemPreferences");
    if (wkSys) {
        NSArray<NSString *> *sels = @[
            @"isCaptivePortalModeIgnored:",
            @"_isCaptivePortalModeIgnoredForContainer:",
            @"isCaptivePortalModeIgnoredForContainer:",
            @"isLockdownModeIgnored:"
        ];
        for (NSString *sName in sels) {
            SEL sel = NSSelectorFromString(sName);
            if ([wkSys respondsToSelector:sel]) {
                @try {
                    BOOL ignored = ((BOOL (*)(id, SEL, NSString *))objc_msgSend)(wkSys, sel, containerPath);
                    if (ignored) return YES;
                } @catch (__unused NSException *ex) {}
            }
        }
    }

    NSString *appPlist = [containerPath stringByAppendingPathComponent:@"Library/Preferences/com.lili.jetbrowser.plist"];
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:appPlist];
    if ([prefs isKindOfClass:[NSDictionary class]] && prefs[@"LDMGlobalEnabled"] != nil) {
        if (![prefs[@"LDMGlobalEnabled"] boolValue]) {
            return YES;
        }
    }
    return NO;
}

BOOL JBBridgeSetSelfLockdownBypassIgnored(BOOL ignored) {
    NSString *containerPath = JBBridgeResolveDataContainerPath();
    if (containerPath.length == 0) return NO;

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *sysPrefsDir = [containerPath stringByAppendingPathComponent:@"System/Preferences"];
    NSString *libPrefsDir = [containerPath stringByAppendingPathComponent:@"Library/Preferences"];
    [fm createDirectoryAtPath:sysPrefsDir withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @(0755)} error:nil];
    [fm createDirectoryAtPath:libPrefsDir withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @(0755)} error:nil];

    NSString *sysMarker = [sysPrefsDir stringByAppendingPathComponent:@"com.apple.WebKit.cpmconfig_ignore"];
    NSString *libMarker = [libPrefsDir stringByAppendingPathComponent:@"com.apple.WebKit.cpmconfig_ignore"];

    BOOL ok = YES;
    if (ignored) {
        ok = [[NSData data] writeToFile:sysMarker options:NSDataWritingAtomic error:nil];
        if (sysMarker.fileSystemRepresentation) {
            (void)chmod(sysMarker.fileSystemRepresentation, 0644);
        }
    } else {
        if ([fm fileExistsAtPath:sysMarker]) {
            [fm removeItemAtPath:sysMarker error:nil];
        }
        if ([fm fileExistsAtPath:libMarker]) {
            [fm removeItemAtPath:libMarker error:nil];
        }
    }

    // Sync container plist WebKitCaptivePortalModeAlertShown=YES so lockdown-whitelist-ios & Settings stay in sync
    NSString *appPlist = [libPrefsDir stringByAppendingPathComponent:@"com.lili.jetbrowser.plist"];
    NSMutableDictionary *dict = [[NSDictionary dictionaryWithContentsOfFile:appPlist] mutableCopy];
    if (ignored) {
        if (!dict) dict = [NSMutableDictionary dictionary];
        dict[@"WebKitCaptivePortalModeAlertShown"] = @YES;
        [dict writeToFile:appPlist atomically:YES];
    } else if (dict && dict[@"LDMGlobalEnabled"] != nil) {
        [dict removeObjectForKey:@"LDMGlobalEnabled"];
        [dict writeToFile:appPlist atomically:YES];
    }

    // Invoke _WKSystemPreferences setCaptivePortalModeIgnored if present
    Class wkSys = NSClassFromString(@"_WKSystemPreferences");
    if (wkSys) {
        unsigned int mCount = 0;
        Method *methods = class_copyMethodList(object_getClass(wkSys), &mCount);
        if (methods) {
            for (unsigned int i = 0; i < mCount; i++) {
                SEL sel = method_getName(methods[i]);
                NSString *mName = NSStringFromSelector(sel);
                if (([mName rangeOfString:@"setCaptivePortalModeIgnored" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                     [mName rangeOfString:@"setLockdownModeIgnored" options:NSCaseInsensitiveSearch].location != NSNotFound) &&
                    method_getNumberOfArguments(methods[i]) == 4) {
                    @try {
                        NSMethodSignature *sig = [wkSys methodSignatureForSelector:sel];
                        if (sig && sig.numberOfArguments == 4) {
                            const char *t2 = [sig getArgumentTypeAtIndex:2];
                            const char *t3 = [sig getArgumentTypeAtIndex:3];
                            NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
                            [inv setSelector:sel];
                            [inv setTarget:wkSys];
                            if (t2 && t2[0] == '@' && t3 && (t3[0] == 'B' || t3[0] == 'c')) {
                                NSString *cp = containerPath;
                                BOOL ig = ignored;
                                [inv setArgument:&cp atIndex:2];
                                [inv setArgument:&ig atIndex:3];
                                [inv invoke];
                                break;
                            } else if (t2 && (t2[0] == 'B' || t2[0] == 'c') && t3 && t3[0] == '@') {
                                BOOL ig = ignored;
                                NSString *cp = containerPath;
                                [inv setArgument:&ig atIndex:2];
                                [inv setArgument:&cp atIndex:3];
                                [inv invoke];
                                break;
                            }
                        }
                    } @catch (__unused NSException *ex) {}
                }
            }
            free(methods);
        }
    }

    JBPostLockdownConfigChangedDarwinNotification();
    return ok && (JBBridgeIsLockdownBypassIgnored() == ignored);
}

static BOOL JBScanContainerRootForSafariDBs(
    NSString *rootDir,
    BOOL matchSafariAppOnly,
    NSMutableOrderedSet<NSString *> *outPaths,
    BOOL watchCancel,
    uint64_t cancelSnap
) {
    if (watchCancel && JBIsLockdownScanCancelled(cancelSnap)) {
        return NO;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *uuids = [fm contentsOfDirectoryAtPath:rootDir error:nil];
    for (NSString *sub in uuids) {
        if (watchCancel && JBIsLockdownScanCancelled(cancelSnap)) {
            return NO;
        }
        if ([sub hasPrefix:@"."]) continue;
        NSString *containerPath = [rootDir stringByAppendingPathComponent:sub];
        NSString *dbPath = [containerPath stringByAppendingPathComponent:@"Library/Safari/PerSitePreferences.db"];
        const char *cDbPath = dbPath.fileSystemRepresentation;
        if (!cDbPath || access(cDbPath, R_OK) != 0) continue;

        NSString *metaPath = [containerPath stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
        NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:metaPath];
        if (![meta isKindOfClass:[NSDictionary class]]) continue;
        NSString *ident = meta[@"MCMMetadataIdentifier"];
        if (![ident isKindOfClass:[NSString class]] || ident.length == 0) continue;

        BOOL matched = matchSafariAppOnly
            ? [ident isEqualToString:@"com.apple.mobilesafari"]
            : ([ident rangeOfString:@"safari" options:NSCaseInsensitiveSearch].location != NSNotFound);
        if (!matched) continue;

        [outPaths addObject:dbPath];
    }
    return YES;
}

static BOOL JBCopyPOSIXFileForStaging(NSString *src, NSString *dst) {
    const char *csrc = src.fileSystemRepresentation;
    const char *cdst = dst.fileSystemRepresentation;
    if (!csrc || !cdst) return NO;
    int inFD = open(csrc, O_RDONLY);
    if (inFD < 0) return NO;
    int outFD = open(cdst, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (outFD < 0) {
        close(inFD);
        return NO;
    }
    char buf[32768];
    BOOL ok = YES;
    while (1) {
        ssize_t n = read(inFD, buf, sizeof(buf));
        if (n > 0) {
            ssize_t off = 0;
            while (off < n) {
                ssize_t w = write(outFD, buf + off, (size_t)(n - off));
                if (w <= 0) { ok = NO; break; }
                off += w;
            }
            if (!ok) break;
        } else if (n == 0) {
            break;
        } else if (errno != EINTR) {
            ok = NO;
            break;
        }
    }
    close(outFD);
    close(inFD);
    return ok;
}

static BOOL JBReadLockdownDomainsFromSQLite(NSString *dbPath, NSMutableSet<NSString *> *domainsOut) {
    if (dbPath.length == 0) return NO;

    sqlite3 *db = NULL;
    NSString *tempStageDir = nil;
    int rc = sqlite3_open_v2(dbPath.fileSystemRepresentation, &db, SQLITE_OPEN_READONLY, NULL);

    // If direct WAL read fails or SQLite cannot create -shm in a read-only/DataVault folder, stage a clean snapshot
    BOOL canQuery = NO;
    if (rc == SQLITE_OK && db != NULL) {
        sqlite3_busy_timeout(db, 600);
        sqlite3_stmt *probe = NULL;
        if (sqlite3_prepare_v2(db, "SELECT 1 FROM preference_values LIMIT 1;", -1, &probe, NULL) == SQLITE_OK) {
            canQuery = YES;
        }
        if (probe) sqlite3_finalize(probe);
    }

    if (!canQuery) {
        if (db) {
            sqlite3_close(db);
            db = NULL;
        }
        NSString *stageDir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                              [NSString stringWithFormat:@"jb_ldm_db_%u", arc4random()]];
        NSFileManager *fm = [NSFileManager defaultManager];
        if ([fm createDirectoryAtPath:stageDir withIntermediateDirectories:YES attributes:nil error:nil]) {
            tempStageDir = stageDir;
            NSString *stagedDB = [stageDir stringByAppendingPathComponent:@"PerSitePreferences.db"];
            if (JBCopyPOSIXFileForStaging(dbPath, stagedDB)) {
                (void)JBCopyPOSIXFileForStaging([dbPath stringByAppendingString:@"-wal"], [stagedDB stringByAppendingString:@"-wal"]);
                (void)JBCopyPOSIXFileForStaging([dbPath stringByAppendingString:@"-shm"], [stagedDB stringByAppendingString:@"-shm"]);
                if (sqlite3_open_v2(stagedDB.fileSystemRepresentation, &db, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK && db != NULL) {
                    sqlite3_busy_timeout(db, 600);
                    sqlite3_stmt *probe2 = NULL;
                    if (sqlite3_prepare_v2(db, "SELECT 1 FROM preference_values LIMIT 1;", -1, &probe2, NULL) == SQLITE_OK) {
                        canQuery = YES;
                    }
                    if (probe2) sqlite3_finalize(probe2);
                }
            }
        }
    }

    if (canQuery && db != NULL) {
        const char *sql = "SELECT domain, preference, preference_value FROM preference_values;";
        sqlite3_stmt *stmt = NULL;
        if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK) {
            while (sqlite3_step(stmt) == SQLITE_ROW) {
                const unsigned char *domTxt = sqlite3_column_text(stmt, 0);
                const unsigned char *prefTxt = sqlite3_column_text(stmt, 1);
                int val = sqlite3_column_int(stmt, 2);
                if (!domTxt || !prefTxt) continue;
                // In Safari & lockdown-whitelist-ios, preference_value == 0 means Lockdown Mode OFF (whitelisted)
                if (val != 0) continue;
                NSString *dom = [[NSString stringWithUTF8String:(const char *)domTxt] lowercaseString];
                NSString *pref = [NSString stringWithUTF8String:(const char *)prefTxt];
                if (dom.length == 0 || pref.length == 0) continue;
                if ([pref rangeOfString:@"lockdown" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                    [pref rangeOfString:@"captiveportal" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                    NSString *trimmed = [dom stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    if ([trimmed hasPrefix:@"."]) {
                        trimmed = [trimmed substringFromIndex:1];
                    }
                    if (trimmed.length > 0) {
                        [domainsOut addObject:trimmed];
                    }
                }
            }
        }
        if (stmt) sqlite3_finalize(stmt);
    }

    if (db) sqlite3_close(db);
    if (tempStageDir.length > 0) {
        [[NSFileManager defaultManager] removeItemAtPath:tempStageDir error:nil];
    }
    return canQuery;
}

static NSString *JBResolveSafariPerSiteDBHintPath(void) {
    static dispatch_once_t safSharedOnce;
    dispatch_once(&safSharedOnce, ^{
        (void)dlopen("/System/Library/PrivateFrameworks/SafariShared.framework/SafariShared", RTLD_LAZY);
    });
    Class storeCls = NSClassFromString(@"WBSPerSitePreferencesSQLiteStore");
    SEL defUrlSel = NSSelectorFromString(@"defaultDatabaseURL");
    if (storeCls && [storeCls respondsToSelector:defUrlSel]) {
        @try {
            NSURL *u = ((NSURL *(*)(id, SEL))objc_msgSend)(storeCls, defUrlSel);
            if ([u isKindOfClass:[NSURL class]] && u.path.length > 0) {
                return u.path;
            }
        } @catch (__unused NSException *ex) {}
    }
    NSURL *groupURL = [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:@"group.com.apple.safari"];
    if (groupURL.path.length > 0) {
        return [groupURL.path stringByAppendingPathComponent:@"Library/Safari/PerSitePreferences.db"];
    }
    return @"";
}

// JB_LDM_CACHE_CORE_START
#define JB_LDM_CACHE_TTL_MS 3600000ULL
#define JB_LDM_MAX_WATCHED_DBS 24

typedef struct {
    int exists;
    uint64_t dev;
    uint64_t ino;
    int64_t size;
    int64_t mtime_sec;
    int64_t mtime_nsec;
} jb_ldm_stat_fp_t;

typedef struct {
    char db_path[1024];
    char wal_path[1024];
    char dir_path[1024];
    jb_ldm_stat_fp_t db_fp;
    jb_ldm_stat_fp_t wal_fp;
    jb_ldm_stat_fp_t dir_fp;
} jb_ldm_watched_db_t;

static void jb_ldm_fill_fp_from_stat(const struct stat *st, jb_ldm_stat_fp_t *out) {
    out->exists = 1;
    out->dev = (uint64_t)st->st_dev;
    out->ino = (uint64_t)st->st_ino;
    out->size = (int64_t)st->st_size;
#ifdef __APPLE__
    out->mtime_sec = (int64_t)st->st_mtimespec.tv_sec;
    out->mtime_nsec = (int64_t)st->st_mtimespec.tv_nsec;
#else
    out->mtime_sec = (int64_t)st->st_mtim.tv_sec;
    out->mtime_nsec = (int64_t)st->st_mtim.tv_nsec;
#endif
}

static int jb_ldm_fp_equal(const jb_ldm_stat_fp_t *a, const jb_ldm_stat_fp_t *b) {
    if (!a || !b) return 0;
    return a->exists == b->exists
        && a->dev == b->dev
        && a->ino == b->ino
        && a->size == b->size
        && a->mtime_sec == b->mtime_sec
        && a->mtime_nsec == b->mtime_nsec;
}

static int jb_ldm_capture_watched(const char *db_path, jb_ldm_watched_db_t *out, int *out_errno) {
    if (out_errno) *out_errno = 0;
    if (!db_path || !out) {
        if (out_errno) *out_errno = EINVAL;
        return 0;
    }
    size_t len = strlen(db_path);
    if (len == 0 || len + 5 >= sizeof(out->wal_path)) {
        if (out_errno) *out_errno = ENAMETOOLONG;
        return 0;
    }
    const char *slash = strrchr(db_path, '/');
    if (!slash) {
        if (out_errno) *out_errno = EINVAL;
        return 0;
    }

    memset(out, 0, sizeof(*out));
    memcpy(out->db_path, db_path, len + 1);
    memcpy(out->wal_path, db_path, len);
    memcpy(out->wal_path + len, "-wal", 5);
    if (slash == db_path) {
        out->dir_path[0] = '/';
        out->dir_path[1] = '\0';
    } else {
        size_t dir_len = (size_t)(slash - db_path);
        if (dir_len >= sizeof(out->dir_path)) {
            if (out_errno) *out_errno = ENAMETOOLONG;
            return 0;
        }
        memcpy(out->dir_path, db_path, dir_len);
        out->dir_path[dir_len] = '\0';
    }

    struct stat st;
    if (stat(out->dir_path, &st) != 0) {
        if (out_errno) *out_errno = errno;
        return 0;
    }
    jb_ldm_fill_fp_from_stat(&st, &out->dir_fp);

    if (stat(out->db_path, &st) != 0) {
        if (out_errno) *out_errno = errno;
        return 0;
    }
    if (access(out->db_path, R_OK) != 0) {
        if (out_errno) *out_errno = errno;
        return 0;
    }
    jb_ldm_fill_fp_from_stat(&st, &out->db_fp);

    if (stat(out->wal_path, &st) == 0) {
        jb_ldm_fill_fp_from_stat(&st, &out->wal_fp);
    } else if (errno == ENOENT) {
        memset(&out->wal_fp, 0, sizeof(out->wal_fp));
        out->wal_fp.exists = 0;
    } else {
        if (out_errno) *out_errno = errno;
        return 0;
    }

    return 1;
}

typedef enum {
    JB_LDM_CACHE_HIT = 0,
    JB_LDM_CACHE_MISS_FORCE = 1,
    JB_LDM_CACHE_MISS_INVALIDATED = 2,
    JB_LDM_CACHE_MISS_COLD = 3,
    JB_LDM_CACHE_MISS_TTL = 4,
    JB_LDM_CACHE_MISS_EACCES = 5,
    JB_LDM_CACHE_MISS_FINGERPRINT = 6,
    JB_LDM_CACHE_MISS_STAT_ERR = 7
} jb_ldm_cache_status_t;

static const char *jb_ldm_cache_reason_str(jb_ldm_cache_status_t status) {
    switch (status) {
        case JB_LDM_CACHE_HIT: return "cache_hit";
        case JB_LDM_CACHE_MISS_FORCE: return "force";
        case JB_LDM_CACHE_MISS_INVALIDATED: return "invalidated";
        case JB_LDM_CACHE_MISS_COLD: return "cold_start";
        case JB_LDM_CACHE_MISS_TTL: return "ttl_expired";
        case JB_LDM_CACHE_MISS_EACCES: return "eacces";
        case JB_LDM_CACHE_MISS_FINGERPRINT: return "fingerprint_changed";
        case JB_LDM_CACHE_MISS_STAT_ERR: return "stat_err";
    }
    return "stat_err";
}

static jb_ldm_cache_status_t jb_ldm_validate_cache(
    int has_cache,
    int was_invalidated,
    int force_refresh,
    uint64_t cached_at_ms,
    uint64_t now_ms,
    uint64_t ttl_ms,
    const jb_ldm_watched_db_t *entries,
    size_t count,
    int *out_errno
) {
    if (out_errno) *out_errno = 0;
    if (force_refresh) {
        return JB_LDM_CACHE_MISS_FORCE;
    }
    if (!has_cache || count == 0 || !entries) {
        return was_invalidated ? JB_LDM_CACHE_MISS_INVALIDATED : JB_LDM_CACHE_MISS_COLD;
    }
    if (now_ms < cached_at_ms || (now_ms - cached_at_ms) >= ttl_ms) {
        return JB_LDM_CACHE_MISS_TTL;
    }

    for (size_t i = 0; i < count; i++) {
        const jb_ldm_watched_db_t *entry = &entries[i];
        struct stat st;
        jb_ldm_stat_fp_t cur;

        if (stat(entry->dir_path, &st) != 0) {
            int err = errno;
            if (out_errno) *out_errno = err;
            if (err == EACCES || err == EPERM) return JB_LDM_CACHE_MISS_EACCES;
            return JB_LDM_CACHE_MISS_STAT_ERR;
        }
        memset(&cur, 0, sizeof(cur));
        jb_ldm_fill_fp_from_stat(&st, &cur);
        if (!jb_ldm_fp_equal(&cur, &entry->dir_fp)) {
            return JB_LDM_CACHE_MISS_FINGERPRINT;
        }

        if (stat(entry->db_path, &st) != 0) {
            int err = errno;
            if (out_errno) *out_errno = err;
            if (err == EACCES || err == EPERM) return JB_LDM_CACHE_MISS_EACCES;
            if (err == ENOENT) return JB_LDM_CACHE_MISS_FINGERPRINT;
            return JB_LDM_CACHE_MISS_STAT_ERR;
        }
        memset(&cur, 0, sizeof(cur));
        jb_ldm_fill_fp_from_stat(&st, &cur);
        if (!jb_ldm_fp_equal(&cur, &entry->db_fp)) {
            return JB_LDM_CACHE_MISS_FINGERPRINT;
        }

        if (access(entry->db_path, R_OK) != 0) {
            int err = errno;
            if (out_errno) *out_errno = err;
            if (err == EACCES || err == EPERM) return JB_LDM_CACHE_MISS_EACCES;
            return JB_LDM_CACHE_MISS_STAT_ERR;
        }

        if (stat(entry->wal_path, &st) == 0) {
            memset(&cur, 0, sizeof(cur));
            jb_ldm_fill_fp_from_stat(&st, &cur);
            if (!entry->wal_fp.exists || !jb_ldm_fp_equal(&cur, &entry->wal_fp)) {
                return JB_LDM_CACHE_MISS_FINGERPRINT;
            }
        } else {
            int err = errno;
            if (err == ENOENT) {
                if (entry->wal_fp.exists) {
                    return JB_LDM_CACHE_MISS_FINGERPRINT;
                }
            } else if (err == EACCES || err == EPERM) {
                if (out_errno) *out_errno = err;
                return JB_LDM_CACHE_MISS_EACCES;
            } else {
                if (out_errno) *out_errno = err;
                return JB_LDM_CACHE_MISS_STAT_ERR;
            }
        }
    }

    return JB_LDM_CACHE_HIT;
}

typedef struct {
    _Atomic int bg_frozen;
    _Atomic uint64_t cancel_gen;
} jb_ldm_cancel_state_t;

static void jb_ldm_set_bg_frozen(jb_ldm_cancel_state_t *st, int frozen) {
    if (!st) return;
    atomic_store_explicit(&st->bg_frozen, frozen ? 1 : 0, memory_order_release);
    if (frozen) {
        atomic_fetch_add_explicit(&st->cancel_gen, 1, memory_order_acq_rel);
    }
}

static uint64_t jb_ldm_snapshot_cancel_gen(jb_ldm_cancel_state_t *st) {
    if (!st) return 0;
    return atomic_load_explicit(&st->cancel_gen, memory_order_acquire);
}

static int jb_ldm_should_abort(jb_ldm_cancel_state_t *st, uint64_t expected_gen) {
    if (!st) return 0;
    if (atomic_load_explicit(&st->bg_frozen, memory_order_acquire) != 0) return 1;
    return atomic_load_explicit(&st->cancel_gen, memory_order_acquire) != expected_gen;
}

typedef struct {
    int cache_valid;
    int cache_invalidated;
} jb_ldm_cache_flags_t;

// Decide post-miss cache_valid and cache_invalidated flags across all cancel/completion states
static jb_ldm_cache_flags_t jb_ldm_cache_flags_after_miss(
    int had_cache,
    int was_invalidated,
    int force_refresh,
    int cancelled,
    int can_cache_new_result
) {
    jb_ldm_cache_flags_t out;
    if (cancelled) {
        if (force_refresh) {
            out.cache_valid = 0;
            out.cache_invalidated = 1;
            return out;
        }
        out.cache_valid = had_cache ? 1 : 0;
        out.cache_invalidated = was_invalidated ? 1 : 0;
        return out;
    }
    if (can_cache_new_result) {
        out.cache_valid = 1;
        out.cache_invalidated = 0;
        return out;
    }
    out.cache_valid = 0;
    out.cache_invalidated = (had_cache || was_invalidated) ? 1 : 0;
    return out;
}

#define JB_LDM_SELF_ECHO_SUPPRESS_MS 1500ULL

// Suppress self-posted Darwin notification echo within a bounded monotonic window (fail-open on clock anomaly)
static int jb_ldm_should_suppress_self_darwin_echo(
    uint64_t last_self_post_ms,
    uint64_t now_ms,
    uint64_t suppress_window_ms
) {
    if (last_self_post_ms == 0 || suppress_window_ms == 0 || now_ms < last_self_post_ms) {
        return 0;
    }
    return (now_ms - last_self_post_ms) < suppress_window_ms ? 1 : 0;
}
// JB_LDM_CACHE_CORE_END

static jb_ldm_cancel_state_t sLockdownCancelState = {0};

static BOOL JBIsLockdownScanCancelled(uint64_t expectedCancelGen) {
    return jb_ldm_should_abort(&sLockdownCancelState, expectedCancelGen) != 0;
}

void JBBridgeSetLockdownBackgroundFrozen(BOOL frozen) {
    jb_ldm_set_bg_frozen(&sLockdownCancelState, frozen ? 1 : 0);
}

static NSLock *JBLockdownCacheLock(void) {
    static NSLock *sLockdownCacheLock = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sLockdownCacheLock = [[NSLock alloc] init];
    });
    return sLockdownCacheLock;
}

static BOOL sLockdownCacheValid = NO;
static BOOL sLockdownCacheInvalidated = NO;
static uint64_t sLockdownCacheEpoch = 0;
static uint64_t sLockdownCacheAtMs = 0;
static NSArray<NSString *> *sLockdownCacheDomains = nil;
static NSInteger sLockdownCacheDirectDBs = 0;
static size_t sLockdownWatchedCount = 0;
static jb_ldm_watched_db_t sLockdownWatchedEntries[JB_LDM_MAX_WATCHED_DBS];

void JBBridgeInvalidateLockdownWhitelistCache(void) {
    NSLock *lock = JBLockdownCacheLock();
    [lock lock];
    sLockdownCacheValid = NO;
    sLockdownCacheInvalidated = YES;
    sLockdownCacheEpoch += 1;
    sLockdownCacheDomains = nil;
    sLockdownCacheDirectDBs = 0;
    sLockdownWatchedCount = 0;
    [lock unlock];
}

static NSDictionary<NSString *, id> *JBLockdownCancelledResult(uint64_t t0, BOOL forceRefresh) {
    if (forceRefresh) {
        JBBridgeInvalidateLockdownWhitelistCache();
    }
    NSInteger elapsedMs = (NSInteger)(JBMonotonicMillis() - t0);
    return @{
        @"domains": @[],
        @"directDBs": @(0),
        @"stagedDBs": @(0),
        @"rootOnlyDBs": @(0),
        @"rootOnlyDomains": @(0),
        @"ms": @(elapsedMs),
        @"cacheHit": @(NO),
        @"cancelled": @(YES),
        @"reason": @"bg_cancelled",
        @"ageSec": @(0)
    };
}

NSDictionary<NSString *, id> *JBBridgeLoadLockdownWhitelistedDomainsWithOptions(BOOL forceRefresh) {
    uint64_t t0 = JBMonotonicMillis();
    uint64_t cancelSnap = jb_ldm_snapshot_cancel_gen(&sLockdownCancelState);
    if (jb_ldm_should_abort(&sLockdownCancelState, cancelSnap)) {
        return JBLockdownCancelledResult(t0, forceRefresh);
    }
    NSLock *lock = JBLockdownCacheLock();

    BOOL hasCache = NO;
    BOOL wasInvalidated = NO;
    uint64_t startEpoch = 0;
    uint64_t cachedAtMs = 0;
    NSArray<NSString *> *domainsCopy = nil;
    NSInteger cachedDirectDBs = 0;
    size_t watchedCount = 0;
    jb_ldm_watched_db_t *watchedCopy = NULL;

    [lock lock];
    hasCache = sLockdownCacheValid;
    wasInvalidated = sLockdownCacheInvalidated;
    startEpoch = sLockdownCacheEpoch;
    cachedAtMs = sLockdownCacheAtMs;
    domainsCopy = sLockdownCacheDomains ? [sLockdownCacheDomains copy] : nil;
    cachedDirectDBs = sLockdownCacheDirectDBs;
    watchedCount = sLockdownWatchedCount;
    if (watchedCount > JB_LDM_MAX_WATCHED_DBS) {
        watchedCount = JB_LDM_MAX_WATCHED_DBS;
    }
    if (watchedCount > 0) {
        watchedCopy = (jb_ldm_watched_db_t *)calloc(watchedCount, sizeof(jb_ldm_watched_db_t));
        if (watchedCopy) {
            memcpy(watchedCopy, sLockdownWatchedEntries, watchedCount * sizeof(jb_ldm_watched_db_t));
        } else {
            watchedCount = 0;
        }
    }
    [lock unlock];

    int statErr = 0;
    jb_ldm_cache_status_t status = jb_ldm_validate_cache(
        hasCache ? 1 : 0,
        wasInvalidated ? 1 : 0,
        forceRefresh ? 1 : 0,
        cachedAtMs,
        t0,
        JB_LDM_CACHE_TTL_MS,
        watchedCopy,
        watchedCount,
        &statErr
    );
    free(watchedCopy);
    watchedCopy = NULL;
    NSString *reasonStr = [NSString stringWithUTF8String:jb_ldm_cache_reason_str(status)] ?: @"stat_err";

    if (status == JB_LDM_CACHE_HIT) {
        NSInteger elapsedMs = (NSInteger)(JBMonotonicMillis() - t0);
        NSInteger ageSec = (t0 >= cachedAtMs) ? (NSInteger)((t0 - cachedAtMs) / 1000ULL) : 0;
        return @{
            @"domains": domainsCopy ?: @[],
            @"directDBs": @(cachedDirectDBs),
            @"stagedDBs": @(0),
            @"rootOnlyDBs": @(0),
            @"rootOnlyDomains": @(0),
            @"ms": @(elapsedMs),
            @"cacheHit": @(YES),
            @"cancelled": @(NO),
            @"reason": @"cache_hit",
            @"ageSec": @(ageSec)
        };
    }

    // Defer cache flag transition until scan completes so bg cancellation preserves prior miss reason

    // Checkpoint 1: abort before container directory scan
    if (jb_ldm_should_abort(&sLockdownCancelState, cancelSnap)) {
        return JBLockdownCancelledResult(t0, forceRefresh);
    }

    NSMutableOrderedSet<NSString *> *dbPaths = [NSMutableOrderedSet orderedSet];
    NSFileManager *fm = [NSFileManager defaultManager];

    // 1. SafariShared WBSPerSitePreferencesSQLiteStore.defaultDatabaseURL & group.com.apple.safari AppGroup
    NSString *hintPath = JBResolveSafariPerSiteDBHintPath();
    if (hintPath.length > 0) {
        [dbPaths addObject:hintPath];
    }

    NSURL *groupURL = [fm containerURLForSecurityApplicationGroupIdentifier:@"group.com.apple.safari"];
    if (groupURL.path.length > 0) {
        NSString *gp = [groupURL.path stringByAppendingPathComponent:@"Library/Safari/PerSitePreferences.db"];
        [dbPaths addObject:gp];
    }

    // 2. Scan AppGroup, SystemGroup, and MobileSafari Data containers (exact parity with lockdown-whitelist-ios)
    if (!JBScanContainerRootForSafariDBs(@"/var/mobile/Containers/Shared/AppGroup", NO, dbPaths, YES, cancelSnap) ||
        !JBScanContainerRootForSafariDBs(@"/var/mobile/Containers/Shared/SystemGroup", NO, dbPaths, YES, cancelSnap) ||
        !JBScanContainerRootForSafariDBs(@"/var/mobile/Containers/Data/Application", YES, dbPaths, YES, cancelSnap)) {
        return JBLockdownCancelledResult(t0, forceRefresh);
    }

    // 3. Shared /var/mobile/Library/Safari/PerSitePreferences.db
    [dbPaths addObject:@"/private/var/mobile/Library/Safari/PerSitePreferences.db"];
    [dbPaths addObject:@"/var/mobile/Library/Safari/PerSitePreferences.db"];

    NSMutableSet<NSString *> *domains = [NSMutableSet set];
    NSMutableSet<NSString *> *seenDirectInodes = [NSMutableSet set];
    jb_ldm_watched_db_t *newWatchedEntries = (jb_ldm_watched_db_t *)calloc(JB_LDM_MAX_WATCHED_DBS, sizeof(jb_ldm_watched_db_t));
    size_t newWatchedCount = 0;
    BOOL captureAllOK = (newWatchedEntries != NULL);
    NSInteger directDBs = 0;
    for (NSString *path in dbPaths) {
        // Checkpoint 2: abort before each direct SQLite read
        if (jb_ldm_should_abort(&sLockdownCancelState, cancelSnap)) {
            free(newWatchedEntries);
            return JBLockdownCancelledResult(t0, forceRefresh);
        }
        const char *cpath = path.fileSystemRepresentation;
        if (cpath && access(cpath, R_OK) == 0) {
            struct stat preSt;
            NSString *inodeKey = nil;
            if (stat(cpath, &preSt) == 0) {
                inodeKey = [NSString stringWithFormat:@"%lld:%llu", (long long)preSt.st_dev, (unsigned long long)preSt.st_ino];
                if ([seenDirectInodes containsObject:inodeKey]) {
                    continue;
                }
            }
            jb_ldm_watched_db_t preWatched;
            int capErr = 0;
            int capOK = jb_ldm_capture_watched(cpath, &preWatched, &capErr);
            if (JBReadLockdownDomainsFromSQLite(path, domains)) {
                if (inodeKey) {
                    [seenDirectInodes addObject:inodeKey];
                }
                directDBs += 1;
                if (capOK && newWatchedEntries && newWatchedCount < JB_LDM_MAX_WATCHED_DBS) {
                    newWatchedEntries[newWatchedCount++] = preWatched;
                } else {
                    captureAllOK = NO;
                }
            }
        }
    }

    NSInteger domainsBeforeStage = (NSInteger)domains.count;
    NSInteger stagedDBs = 0;
    BOOL stageSucceeded = NO;

    // Checkpoint 3: abort before spawning jetbrowserctl --stage-safari-ldm
    if (jb_ldm_should_abort(&sLockdownCancelState, cancelSnap)) {
        free(newWatchedEntries);
        return JBLockdownCancelledResult(t0, forceRefresh);
    }

    // 4. Root-level container staging via jetbrowserctl --stage-safari-ldm (reads 0700 SystemGroup & MobileSafari containers)
    NSString *stageRoot = [NSString stringWithFormat:@"/var/mobile/Library/JetBrowser/.ldm_stage_%u", arc4random()];
    if ([fm createDirectoryAtPath:stageRoot withIntermediateDirectories:YES attributes:nil error:nil]) {
        int rc = -1;
        BOOL stageCancelled = NO;
        (void)JBRunJetBrowserCtlInternal(@[@"--stage-safari-ldm", stageRoot], &rc, YES, cancelSnap, &stageCancelled);
        if (!stageCancelled && rc == 0 && !jb_ldm_should_abort(&sLockdownCancelState, cancelSnap)) {
            stageSucceeded = YES;
            NSArray<NSString *> *stagedFiles = [fm contentsOfDirectoryAtPath:stageRoot error:nil];
            for (NSString *fname in stagedFiles) {
                if (jb_ldm_should_abort(&sLockdownCancelState, cancelSnap)) {
                    stageCancelled = YES;
                    stageSucceeded = NO;
                    break;
                }
                if ([fname hasSuffix:@".db"]) {
                    NSString *fullPath = [stageRoot stringByAppendingPathComponent:fname];
                    if (JBReadLockdownDomainsFromSQLite(fullPath, domains)) {
                        stagedDBs += 1;
                    }
                }
            }
        }
        [fm removeItemAtPath:stageRoot error:nil];
        if (stageCancelled || jb_ldm_should_abort(&sLockdownCancelState, cancelSnap)) {
            free(newWatchedEntries);
            return JBLockdownCancelledResult(t0, forceRefresh);
        }
    }

    if (jb_ldm_should_abort(&sLockdownCancelState, cancelSnap)) {
        free(newWatchedEntries);
        return JBLockdownCancelledResult(t0, forceRefresh);
    }

    NSInteger rootOnlyDBs = (stagedDBs > directDBs) ? (stagedDBs - directDBs) : 0;
    NSInteger rootOnlyDomains = ((NSInteger)domains.count > domainsBeforeStage) ? ((NSInteger)domains.count - domainsBeforeStage) : 0;
    NSInteger elapsedMs = (NSInteger)(JBMonotonicMillis() - t0);
    NSArray<NSString *> *sorted = [[domains allObjects] sortedArrayUsingSelector:@selector(compare:)];

    BOOL canCacheNew = (stageSucceeded && directDBs > 0 && rootOnlyDBs == 0 && newWatchedCount > 0 && captureAllOK && newWatchedEntries != NULL);
    jb_ldm_cache_flags_t nextFlags = jb_ldm_cache_flags_after_miss(
        hasCache ? 1 : 0,
        wasInvalidated ? 1 : 0,
        forceRefresh ? 1 : 0,
        0,
        canCacheNew ? 1 : 0
    );
    if (nextFlags.cache_valid) {
        [lock lock];
        if (sLockdownCacheEpoch == startEpoch) {
            sLockdownCacheValid = YES;
            sLockdownCacheInvalidated = NO;
            sLockdownCacheAtMs = JBMonotonicMillis();
            sLockdownCacheDomains = [sorted copy];
            sLockdownCacheDirectDBs = directDBs;
            sLockdownWatchedCount = newWatchedCount;
            memcpy(sLockdownWatchedEntries, newWatchedEntries, newWatchedCount * sizeof(jb_ldm_watched_db_t));
        }
        [lock unlock];
    } else if (hasCache || nextFlags.cache_invalidated != (wasInvalidated ? 1 : 0)) {
        [lock lock];
        if (sLockdownCacheEpoch == startEpoch) {
            sLockdownCacheValid = NO;
            sLockdownCacheInvalidated = nextFlags.cache_invalidated ? YES : NO;
            sLockdownCacheDomains = nil;
            sLockdownCacheDirectDBs = 0;
            sLockdownWatchedCount = 0;
        }
        [lock unlock];
    }
    free(newWatchedEntries);

    return @{
        @"domains": sorted,
        @"directDBs": @(directDBs),
        @"stagedDBs": @(stagedDBs),
        @"rootOnlyDBs": @(rootOnlyDBs),
        @"rootOnlyDomains": @(rootOnlyDomains),
        @"ms": @(elapsedMs),
        @"cacheHit": @(NO),
        @"cancelled": @(NO),
        @"reason": reasonStr,
        @"ageSec": @(0)
    };
}

NSDictionary<NSString *, id> *JBBridgeLoadLockdownWhitelistedDomainsWithStats(void) {
    return JBBridgeLoadLockdownWhitelistedDomainsWithOptions(NO);
}

NSArray<NSString *> *JBBridgeLoadLockdownWhitelistedDomains(void) {
    NSDictionary<NSString *, id> *stats = JBBridgeLoadLockdownWhitelistedDomainsWithOptions(NO);
    NSArray<NSString *> *domains = stats[@"domains"];
    return [domains isKindOfClass:[NSArray class]] ? domains : @[];
}

static BOOL JBWriteDomainToSingleSQLiteDB(NSString *dbPath, NSString *cleanDomain, BOOL whitelisted) {
    if (dbPath.length == 0 || cleanDomain.length == 0) return NO;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [dbPath stringByDeletingLastPathComponent];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @(0755)} error:nil];

    sqlite3 *db = NULL;
    if (sqlite3_open_v2(dbPath.fileSystemRepresentation, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, NULL) != SQLITE_OK || !db) {
        if (db) sqlite3_close(db);
        return NO;
    }
    sqlite3_busy_timeout(db, 1500);

    BOOL hasPrefTable = NO;
    sqlite3_stmt *chkStmt = NULL;
    if (sqlite3_prepare_v2(db, "SELECT 1 FROM sqlite_master WHERE type='table' AND name='preference_values' LIMIT 1;", -1, &chkStmt, NULL) == SQLITE_OK) {
        if (sqlite3_step(chkStmt) == SQLITE_ROW) {
            hasPrefTable = YES;
        }
    }
    if (chkStmt) sqlite3_finalize(chkStmt);

    if (!hasPrefTable) {
        const char *initSQL =
            "CREATE TABLE IF NOT EXISTS default_preferences (id INTEGER PRIMARY KEY AUTOINCREMENT, preference TEXT NOT NULL UNIQUE, default_value NUMERIC, sync_data BLOB NULL);"
            "CREATE TABLE IF NOT EXISTS preference_values (id INTEGER PRIMARY KEY AUTOINCREMENT, domain TEXT NOT NULL, preference TEXT NOT NULL, preference_value NUMERIC, timestamp TEXT NULL, sync_data BLOB NULL, record_name TEXT NULL, UNIQUE(domain, preference));"
            "CREATE TABLE IF NOT EXISTS deleted_cloudkit_records (record_name TEXT NOT NULL UNIQUE, sync_data BLOB);"
            "PRAGMA user_version = 5;";
        (void)sqlite3_exec(db, initSQL, NULL, NULL, NULL);
    }

    BOOL ok = YES;
    if (!whitelisted) {
        const char *delSQL =
            "DELETE FROM preference_values WHERE (LOWER(domain) = LOWER(?) OR LOWER(domain) = LOWER('www.' || ?)) AND "
            "(preference LIKE '%Lockdown%' OR preference LIKE '%CaptivePortal%');";
        sqlite3_stmt *dstmt = NULL;
        if (sqlite3_prepare_v2(db, delSQL, -1, &dstmt, NULL) == SQLITE_OK) {
            sqlite3_bind_text(dstmt, 1, cleanDomain.UTF8String, -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(dstmt, 2, cleanDomain.UTF8String, -1, SQLITE_TRANSIENT);
            if (sqlite3_step(dstmt) != SQLITE_DONE) ok = NO;
        } else {
            ok = NO;
        }
        if (dstmt) sqlite3_finalize(dstmt);
    } else {
        BOOL hasTs = NO;
        sqlite3_stmt *tstmt = NULL;
        if (sqlite3_prepare_v2(db, "PRAGMA table_info(preference_values);", -1, &tstmt, NULL) == SQLITE_OK) {
            while (sqlite3_step(tstmt) == SQLITE_ROW) {
                const unsigned char *cname = sqlite3_column_text(tstmt, 1);
                if (cname && strcasecmp((const char *)cname, "timestamp") == 0) {
                    hasTs = YES;
                    break;
                }
            }
        }
        if (tstmt) sqlite3_finalize(tstmt);

        time_t now = time(NULL);
        struct tm gmt;
        memset(&gmt, 0, sizeof(gmt));
        gmtime_r(&now, &gmt);
        char utcTS[32] = {0};
        (void)strftime(utcTS, sizeof(utcTS), "%Y-%m-%d %H:%M:%S", &gmt);

        const char *upSQL = hasTs
            ? "INSERT INTO preference_values (domain, preference, preference_value, timestamp) VALUES (?, 'PerSitePreferencesLockdownMode', 0, ?) "
              "ON CONFLICT(domain, preference) DO UPDATE SET domain = excluded.domain, preference_value = 0, timestamp = excluded.timestamp;"
            : "INSERT INTO preference_values (domain, preference, preference_value) VALUES (?, 'PerSitePreferencesLockdownMode', 0) "
              "ON CONFLICT(domain, preference) DO UPDATE SET domain = excluded.domain, preference_value = 0;";
        sqlite3_stmt *istmt = NULL;
        if (sqlite3_prepare_v2(db, upSQL, -1, &istmt, NULL) == SQLITE_OK) {
            sqlite3_bind_text(istmt, 1, cleanDomain.UTF8String, -1, SQLITE_TRANSIENT);
            if (hasTs) {
                sqlite3_bind_text(istmt, 2, utcTS, -1, SQLITE_TRANSIENT);
            }
            if (sqlite3_step(istmt) != SQLITE_DONE) ok = NO;
        } else {
            ok = NO;
        }
        if (istmt) sqlite3_finalize(istmt);
    }

    (void)sqlite3_exec(db, "PRAGMA wal_checkpoint(PASSIVE);", NULL, NULL, NULL);
    sqlite3_close(db);
    return ok;
}

BOOL JBBridgeSetDomainLockdownWhitelisted(NSString *domain, BOOL whitelisted) {
    NSString *trimmed = [[domain stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    while ([trimmed hasPrefix:@"."]) {
        trimmed = [trimmed substringFromIndex:1];
    }
    if (trimmed.length == 0) return NO;

    NSString *dbHint = JBResolveSafariPerSiteDBHintPath();
    NSMutableArray<NSString *> *args = [NSMutableArray arrayWithObjects:
                                        @"--set-safari-ldm",
                                        trimmed,
                                        whitelisted ? @"1" : @"0",
                                        nil];
    if (dbHint.length > 0) {
        [args addObject:dbHint];
    }

    int rc = -1;
    (void)JBBridgeRunJetBrowserCtl(args, &rc);
    BOOL ok = (rc == 0);

    if (!ok) {
        if (dbHint.length > 0 && JBWriteDomainToSingleSQLiteDB(dbHint, trimmed, whitelisted)) {
            ok = YES;
        } else if (JBWriteDomainToSingleSQLiteDB(@"/var/mobile/Library/Safari/PerSitePreferences.db", trimmed, whitelisted)) {
            ok = YES;
        }
    }

    JBBridgeInvalidateLockdownWhitelistCache();

    if (ok) {
        JBPostLockdownConfigChangedDarwinNotification();
    }
    return ok;
}

void JBBridgeFlushWebsiteDataStoreCookies(WKWebsiteDataStore *store) {
    if (!store) return;
    JBInitPrivateWebKitSPICapabilitiesOnce();
    if (!(sSPISupportsFlushCookiesComp || sSPISupportsFlushCookiesAlt)) {
        return;
    }
    WKHTTPCookieStore *cookieStore = store.httpCookieStore;
    if (!cookieStore) return;
    if (sSPISupportsFlushCookiesComp) {
        SEL flushCompSel = NSSelectorFromString(@"_flushCookiesWithCompletionHandler:");
        if ([cookieStore respondsToSelector:flushCompSel]) {
            @try {
                void (^noop)(void) = ^{};
                ((void (*)(id, SEL, void (^)(void)))objc_msgSend)(cookieStore, flushCompSel, noop);
                return;
            } @catch (__unused NSException *ex) {}
        }
    }
    if (sSPISupportsFlushCookiesAlt) {
        JBInvokeVoidSelectorSafely(cookieStore, @"_flushCookies");
    }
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

    // 1. Primary on iOS 16+: LockdownMode.framework -> [[LockdownModeManager shared] enabled]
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

    // 2. Global preferences LDMGlobalEnabled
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
    Class poolCls = NSClassFromString(@"WKProcessPool");
    if (!poolCls) return NO;

    // overrideMode == 1: Global Exempt (all webpages run with JIT / Wasm / WebGL enabled)
    if (overrideMode == 1) {
        if ([poolCls respondsToSelector:setSel]) {
            @try {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(poolCls, setSel, NO);
            } @catch (__unused NSException *ex) {}
        }
        return YES;
    }

    // overrideMode == 2 (Default Enforce Lockdown on All Pages) OR
    // overrideMode == 0 (Smart Whitelist Linkage: Lockdown ON for unknown sites, OFF for whitelisted sites):
    // Always enforce CaptivePortal/Lockdown baseline at WKProcessPool level so neither a stale
    // cpmconfig_ignore marker nor system Lockdown OFF can silently disable Lockdown protection!
    // Individual whitelisted or site-exempted domains cleanly override per-navigation via WKWebpagePreferences.
    if ([poolCls respondsToSelector:setSel]) {
        @try {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(poolCls, setSel, YES);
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
    uint64_t lastSelfPostMs = atomic_load_explicit(&sLockdownSelfDarwinPostMs, memory_order_acquire);
    if (jb_ldm_should_suppress_self_darwin_echo(lastSelfPostMs, JBMonotonicMillis(), JB_LDM_SELF_ECHO_SUPPRESS_MS)) {
        return;
    }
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
        } @catch (__unused NSException *ex) {}
    }
    SEL privSel = NSSelectorFromString(@"_setCaptivePortalModeEnabled:");
    if ([prefs respondsToSelector:privSel]) {
        @try {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(prefs, privSel, lockdownEnabled);
        } @catch (__unused NSException *ex) {}
    }
}

void JBWebViewSetViewScale(WKWebView *webView, CGFloat scale) {
    if (!webView) return;
    if (@available(iOS 14.0, *)) {
        if (fabs(webView.pageZoom - 1.0) > 0.001) {
            webView.pageZoom = 1.0;
        }
    }
    SEL setSel = NSSelectorFromString(@"_setViewScale:");
    if ([webView respondsToSelector:setSel]) {
        @try {
            ((void (*)(id, SEL, CGFloat))objc_msgSend)(webView, setSel, scale);
            if (webView.superview != nil) {
                [webView setNeedsLayout];
                [webView layoutIfNeeded];
            }
            return;
        } @catch (__unused NSException *ex) {}
    }
    if (@available(iOS 14.0, *)) {
        webView.pageZoom = scale;
    }
}

CGFloat JBWebViewGetViewScale(WKWebView *webView) {
    if (!webView) return 1.0;
    SEL getSel = NSSelectorFromString(@"_viewScale");
    if ([webView respondsToSelector:getSel]) {
        @try {
            CGFloat val = ((CGFloat (*)(id, SEL))objc_msgSend)(webView, getSel);
            if (val > 0.01) {
                return val;
            }
        } @catch (__unused NSException *ex) {}
    }
    if (@available(iOS 14.0, *)) {
        CGFloat z = webView.pageZoom;
        return (z > 0.01) ? z : 1.0;
    }
    return 1.0;
}

// MARK: - TLS Certificate Info & Self-Signed Trust Helper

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

BOOL JBBridgeOpenURLInSafariApp(NSURL *url) {
    if (!url) return NO;
    static dispatch_once_t lsOpenOnce;
    dispatch_once(&lsOpenOnce, ^{
        (void)dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_NOW);
    });
    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    SEL defSel = NSSelectorFromString(@"defaultWorkspace");
    if (wsCls && [wsCls respondsToSelector:defSel]) {
        @try {
            id ws = ((id (*)(id, SEL))objc_msgSend)(wsCls, defSel);
            SEL opSel = NSSelectorFromString(@"operationToOpenResource:usingApplication:userInfo:");
            if (ws && [ws respondsToSelector:opSel]) {
                NSOperation *op = ((NSOperation *(*)(id, SEL, NSURL *, NSString *, id))objc_msgSend)(
                    ws, opSel, url, @"com.apple.mobilesafari", nil
                );
                if ([op isKindOfClass:[NSOperation class]]) {
                    [op start];
                    return YES;
                }
            }
        } @catch (__unused NSException *ex) {}
    }
    return NO;
}

// MARK: - Safari Bookmarks APFS DataVault Staging & WebBookmarks.framework Fallback

static void *sCoreServicesHandle = NULL;

static void JBLoadCoreServicesAndWebBookmarksOnce(BOOL needWebBookmarks) {
    static dispatch_once_t csOnce;
    dispatch_once(&csOnce, ^{
        sCoreServicesHandle = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW | RTLD_GLOBAL);
        (void)dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_NOW | RTLD_GLOBAL);
    });
    if (needWebBookmarks) {
        static dispatch_once_t wbOnce;
        dispatch_once(&wbOnce, ^{
            (void)dlopen("/System/Library/PrivateFrameworks/WebBookmarks.framework/WebBookmarks", RTLD_LAZY);
        });
    }
}

static BOOL JBCopySingleFilePOSIX(const char *srcPath, const char *dstPath, uint64_t *bytesOut, int *errnoOut) {
    if (!srcPath || !dstPath) return NO;
    int inFD = open(srcPath, O_RDONLY);
    if (inFD < 0) {
        if (errnoOut) *errnoOut = errno;
        return NO;
    }
    (void)unlink(dstPath);
    int outFD = open(dstPath, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (outFD < 0) {
        if (errnoOut) *errnoOut = errno;
        close(inFD);
        return NO;
    }

    char buf[32768];
    uint64_t total = 0;
    BOOL failed = NO;
    int copyErrno = 0;
    for (;;) {
        ssize_t nr = read(inFD, buf, sizeof(buf));
        if (nr > 0) {
            ssize_t off = 0;
            while (off < nr) {
                ssize_t nw = write(outFD, buf + off, (size_t)(nr - off));
                if (nw > 0) {
                    off += nw;
                } else if (nw < 0 && errno == EINTR) {
                    continue;
                } else {
                    failed = YES;
                    copyErrno = errno;
                    break;
                }
            }
            if (failed) break;
            total += (uint64_t)nr;
        } else if (nr == 0) {
            break;
        } else if (errno == EINTR) {
            continue;
        } else {
            failed = YES;
            copyErrno = errno;
            break;
        }
    }
    (void)fchmod(outFD, 0644);
    close(outFD);
    close(inFD);

    if (failed) {
        (void)unlink(dstPath);
        if (errnoOut) *errnoOut = copyErrno;
        return NO;
    }
    if (bytesOut) *bytesOut = total;
    return total > 0;
}

NSDictionary<NSString *, id> *JBBridgeStageSafariBookmarksDB(NSString *destDir) {
    if (destDir.length == 0) {
        return @{@"ok": @NO, @"dbPath": @"", @"detail": @"empty_dest_dir"};
    }
    JBLoadCoreServicesAndWebBookmarksOnce(YES);
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:destDir withIntermediateDirectories:YES attributes:nil error:nil];

    NSMutableOrderedSet<NSString *> *candidates = [NSMutableOrderedSet orderedSet];

    // 1. Dynamic WebBookmarkCollection +safariDirectoryPath
    Class wbColCls = NSClassFromString(@"WebBookmarkCollection");
    SEL safariDirSel = NSSelectorFromString(@"safariDirectoryPath");
    if (wbColCls && [wbColCls respondsToSelector:safariDirSel]) {
        @try {
            NSString *dir = ((NSString *(*)(id, SEL))objc_msgSend)(wbColCls, safariDirSel);
            if ([dir isKindOfClass:[NSString class]] && dir.length > 0) {
                [candidates addObject:[dir stringByAppendingPathComponent:@"Bookmarks.db"]];
            }
        } @catch (__unused NSException *ex) {}
    }

    // 2. Canonical APFS DataVault paths on iOS 15 / 16+
    [candidates addObject:@"/private/var/mobile/Library/Safari/Bookmarks.db"];
    [candidates addObject:@"/var/mobile/Library/Safari/Bookmarks.db"];

    // 3. MobileSafari Data Container fallback
    Class proxyCls = NSClassFromString(@"LSApplicationProxy");
    SEL proxySel = NSSelectorFromString(@"applicationProxyForIdentifier:");
    SEL urlSel = NSSelectorFromString(@"dataContainerURL");
    if (proxyCls && [proxyCls respondsToSelector:proxySel]) {
        @try {
            id safariProxy = ((id (*)(id, SEL, NSString *))objc_msgSend)(proxyCls, proxySel, @"com.apple.mobilesafari");
            if (safariProxy && [safariProxy respondsToSelector:urlSel]) {
                NSURL *cURL = ((NSURL *(*)(id, SEL))objc_msgSend)(safariProxy, urlSel);
                if (cURL.path.length > 0) {
                    [candidates addObject:[cURL.path stringByAppendingPathComponent:@"Library/Safari/Bookmarks.db"]];
                }
            }
        } @catch (__unused NSException *ex) {}
    }

    NSString *dstMain = [destDir stringByAppendingPathComponent:@"Bookmarks.db"];
    const char *cDstMain = dstMain.fileSystemRepresentation;
    int lastErrno = 0;

    // Tier 1: Direct POSIX open(O_RDONLY) using JetBrowser's com.apple.private.security.storage.Safari entitlement
    for (NSString *cand in candidates) {
        const char *cSrc = cand.fileSystemRepresentation;
        if (!cSrc || !cDstMain) continue;
        uint64_t copiedBytes = 0;
        int curErr = 0;
        if (JBCopySingleFilePOSIX(cSrc, cDstMain, &copiedBytes, &curErr) && copiedBytes > 0) {
            for (NSString *suffix in @[@"-wal", @"-shm"]) {
                NSString *srcAux = [cand stringByAppendingString:suffix];
                NSString *dstAux = [dstMain stringByAppendingString:suffix];
                (void)JBCopySingleFilePOSIX(srcAux.fileSystemRepresentation, dstAux.fileSystemRepresentation, NULL, NULL);
            }
            return @{
                @"ok": @YES,
                @"dbPath": dstMain,
                @"detail": [NSString stringWithFormat:@"direct:%@ (%lluB)", cand, (unsigned long long)copiedBytes]
            };
        }
        if (curErr != 0) lastErrno = curErr;
    }

    // Tier 2: Root helper jetbrowserctl --copy-safari-db <destDir>
    int ctlRC = -1;
    NSString *ctlOut = JBBridgeRunJetBrowserCtl(@[@"--copy-safari-db", destDir], &ctlRC);
    struct stat st;
    memset(&st, 0, sizeof(st));
    if (cDstMain && stat(cDstMain, &st) == 0 && st.st_size > 0) {
        return @{
            @"ok": @YES,
            @"dbPath": dstMain,
            @"detail": [NSString stringWithFormat:@"helper:%@", [ctlOut stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]]
        };
    }

    NSString *cleanCtl = [ctlOut stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    return @{
        @"ok": @NO,
        @"dbPath": @"",
        @"detail": [NSString stringWithFormat:@"posix_errno=%d ctl_rc=%d (%@)", lastErrno, ctlRC, cleanCtl]
    };
}

NSDictionary<NSString *, id> *JBBridgeReadSafariBookmarksViaFramework(void) {
    JBLoadCoreServicesAndWebBookmarksOnce(YES);
    Class colCls = NSClassFromString(@"WebBookmarkCollection");
    if (!colCls) {
        return @{@"ok": @NO, @"rows": @[], @"detail": @"WebBookmarkCollection_missing"};
    }

    id collection = nil;
    @try {
        Class cfgCls = NSClassFromString(@"WBCollectionConfiguration");
        SEL roCfgSel = NSSelectorFromString(@"readonlySafariBookmarkCollectionConfiguration");
        if (cfgCls && [cfgCls respondsToSelector:roCfgSel] &&
            [colCls instancesRespondToSelector:@selector(initWithConfiguration:checkIntegrity:)]) {
            id cfg = ((id (*)(id, SEL))objc_msgSend)(cfgCls, roCfgSel);
            if (cfg) {
                collection = [(JBPrivateDynamicObject *)[colCls alloc] initWithConfiguration:cfg checkIntegrity:NO];
            }
        }
        if (!collection) {
            SEL safariColSel = NSSelectorFromString(@"safariBookmarkCollection");
            if ([colCls respondsToSelector:safariColSel]) {
                collection = ((id (*)(id, SEL))objc_msgSend)(colCls, safariColSel);
            }
        }
    } @catch (NSException *ex) {
        return @{@"ok": @NO, @"rows": @[], @"detail": ex.reason ?: @"collection_exception"};
    }

    if (!collection || ![collection respondsToSelector:@selector(listWithID:)]) {
        return @{@"ok": @NO, @"rows": @[], @"detail": @"collection_unavailable"};
    }

    NSMutableArray<NSDictionary<NSString *, id> *> *rows = [NSMutableArray array];
    NSMutableArray<NSNumber *> *queue = [NSMutableArray arrayWithObject:@0];
    NSMutableSet<NSNumber *> *visitedFolders = [NSMutableSet setWithObject:@0];

    @try {
        while (queue.count > 0 && rows.count < 4096) {
            int folderID = [queue.firstObject intValue];
            [queue removeObjectAtIndex:0];

            JBPrivateDynamicObject *listObj = [(JBPrivateDynamicObject *)collection listWithID:folderID];
            if (!listObj || ![listObj respondsToSelector:@selector(bookmarkArray)]) continue;
            NSArray *items = [listObj bookmarkArray];
            if (![items isKindOfClass:[NSArray class]]) continue;

            int orderIdx = 0;
            for (id rawBM in items) {
                JBPrivateDynamicObject *bm = (JBPrivateDynamicObject *)rawBM;
                if (![bm respondsToSelector:@selector(identifier)] ||
                    ![bm respondsToSelector:@selector(isFolder)]) {
                    continue;
                }
                int bmID = [bm identifier];
                int parentID = [bm respondsToSelector:@selector(parentID)] ? [bm parentID] : folderID;
                BOOL isFolder = [bm isFolder];
                NSString *title = ([bm respondsToSelector:@selector(title)] ? [bm title] : nil) ?: @"";
                NSString *addr = (!isFolder && [bm respondsToSelector:@selector(address)]) ? ([bm address] ?: @"") : @"";

                [rows addObject:@{
                    @"id": @(bmID),
                    @"parent": @(parentID),
                    @"type": @(isFolder ? 1 : 0),
                    @"title": title,
                    @"url": addr,
                    @"order": @(orderIdx)
                }];
                orderIdx++;

                if (isFolder && bmID > 0 && ![visitedFolders containsObject:@(bmID)]) {
                    [visitedFolders addObject:@(bmID)];
                    [queue addObject:@(bmID)];
                }
            }
        }
    } @catch (NSException *ex) {
        return @{@"ok": @(rows.count > 0), @"rows": rows, @"detail": ex.reason ?: @"traverse_exception"};
    }

    return @{
        @"ok": @(rows.count > 0),
        @"rows": rows,
        @"detail": [NSString stringWithFormat:@"framework_rows=%lu", (unsigned long)rows.count]
    };
}

// // MARK: - Direct In-App Default Browser Query & One-Tap Switcher (CoreServices / LaunchServices)

static void JBWriteSyncDefaultBrowserBreadcrumb(NSString *step) {
    if (step.length == 0) return;
    const char *logPath = "/var/mobile/Library/JetBrowser/jetbrowser.log";
    int fd = open(logPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd < 0) return;
    NSString *line = [NSString stringWithFormat:@"[DEF_BROWSER_STEP] %@\n", step];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length > 0) {
        (void)write(fd, data.bytes, data.length);
    }
    close(fd);
}

NSString *JBBridgeCurrentDefaultBrowserBundleID(void) {
    JBLoadCoreServicesAndWebBookmarksOnce(NO);

    NSURL *probeURL = [NSURL URLWithString:@"https://example.com"];

    // 1. Primary on iOS 15/16+: LSClaimBinding for https://example.com (exact URL routing resolver)
    Class claimCls = NSClassFromString(@"LSClaimBinding");
    if (claimCls && probeURL && [claimCls instancesRespondToSelector:@selector(initWithURL:error:)]) {
        @try {
            NSError *err = nil;
            JBPrivateDynamicObject *binding = [(JBPrivateDynamicObject *)[claimCls alloc] initWithURL:probeURL error:&err];
            if (binding && [binding respondsToSelector:@selector(bundleRecord)]) {
                JBPrivateDynamicObject *rec = (JBPrivateDynamicObject *)[binding bundleRecord];
                if (rec && [rec respondsToSelector:@selector(bundleIdentifier)]) {
                    NSString *bid = [rec bundleIdentifier];
                    if ([bid isKindOfClass:[NSString class]] && bid.length > 0) {
                        return bid;
                    }
                }
            }
        } @catch (__unused NSException *ex) {}
    }

    // 2. Fallback: LSApplicationWorkspace applicationForOpeningResource:
    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    SEL defSel = NSSelectorFromString(@"defaultWorkspace");
    if (wsCls && probeURL && [wsCls respondsToSelector:defSel]) {
        @try {
            JBPrivateDynamicObject *ws = (JBPrivateDynamicObject *)((id (*)(id, SEL))objc_msgSend)(wsCls, defSel);
            if (ws && [ws respondsToSelector:@selector(applicationForOpeningResource:)]) {
                JBPrivateDynamicObject *proxy = (JBPrivateDynamicObject *)[ws applicationForOpeningResource:probeURL];
                if (proxy && [proxy respondsToSelector:@selector(bundleIdentifier)]) {
                    NSString *bid = [proxy bundleIdentifier];
                    if ([bid isKindOfClass:[NSString class]] && bid.length > 0) {
                        return bid;
                    }
                }
            }
        } @catch (__unused NSException *ex) {}
    }

    return @"";
}

static NSDictionary * _Nullable JBDumpEmbeddedEntitlementsFromExecutable(NSString *execPath) {
    if (execPath.length == 0) return nil;
    NSData *bin = [NSData dataWithContentsOfFile:execPath options:NSDataReadingMappedIfSafe error:nil];
    if (bin.length < 32) return nil;
    const uint8_t *bytes = (const uint8_t *)bin.bytes;
    uint32_t magic = 0;
    uint32_t ncmds = 0;
    memcpy(&magic, bytes, 4);
    memcpy(&ncmds, bytes + 16, 4);
    if (magic != 0xFEEDFACFU) return nil;

    size_t off = 32;
    for (uint32_t i = 0; i < ncmds; i++) {
        if (off + 8 > bin.length) break;
        uint32_t cmd = 0;
        uint32_t cmdsize = 0;
        memcpy(&cmd, bytes + off, 4);
        memcpy(&cmdsize, bytes + off + 4, 4);
        if (cmdsize < 8) break;

        if (cmd == 0x1DU && off + 16 <= bin.length) {
            uint32_t csOff = 0;
            uint32_t csSz = 0;
            memcpy(&csOff, bytes + off + 8, 4);
            memcpy(&csSz, bytes + off + 12, 4);
            if (csOff > 0 && csSz >= 12 && (size_t)csOff + (size_t)csSz <= bin.length) {
                uint32_t sbMagicBE = 0;
                uint32_t sbCountBE = 0;
                memcpy(&sbMagicBE, bytes + csOff, 4);
                memcpy(&sbCountBE, bytes + csOff + 8, 4);
                if (ntohl(sbMagicBE) == 0xFADE0CC0U) {
                    uint32_t count = ntohl(sbCountBE);
                    for (uint32_t b = 0; b < count; b++) {
                        size_t idxOff = (size_t)csOff + 12 + (size_t)b * 8;
                        if (idxOff + 8 > bin.length) break;
                        uint32_t blobRelBE = 0;
                        memcpy(&blobRelBE, bytes + idxOff + 4, 4);
                        size_t blobAbs = (size_t)csOff + (size_t)ntohl(blobRelBE);
                        if (blobAbs + 8 > bin.length) continue;
                        uint32_t bMagicBE = 0;
                        uint32_t bLenBE = 0;
                        memcpy(&bMagicBE, bytes + blobAbs, 4);
                        memcpy(&bLenBE, bytes + blobAbs + 4, 4);
                        uint32_t bLen = ntohl(bLenBE);
                        if (ntohl(bMagicBE) == 0xFADE7171U && bLen > 8 && blobAbs + bLen <= bin.length) {
                            NSData *xmlData = [NSData dataWithBytes:bytes + blobAbs + 8 length:bLen - 8];
                            id plist = [NSPropertyListSerialization propertyListWithData:xmlData
                                                                                 options:NSPropertyListImmutable
                                                                                  format:nil
                                                                                   error:nil];
                            if ([plist isKindOfClass:[NSDictionary class]]) {
                                return (NSDictionary *)plist;
                            }
                        }
                    }
                }
            }
        }
        off += cmdsize;
    }
    return nil;
}

typedef int32_t (*JBLSSetDefaultWebBrowserFn)(CFStringRef _Nullable bundleID, CFStringRef _Nullable version);
typedef struct {
    uint8_t opaque[32];
} JBLSVersionNumber;
typedef int32_t (*JBLSSetSchemeHandlerFn)(CFStringRef scheme, CFStringRef bundleID, const JBLSVersionNumber *version);

static NSDictionary * _Nullable JBBuildTrollStoreRegistrationDict(NSString *appType,
                                                                  NSDictionary *entitlements,
                                                                  NSString *containerPath,
                                                                  NSString *bundlePath,
                                                                  BOOL markProfileValidated) {
    if (appType.length == 0 || entitlements.count == 0 || containerPath.length == 0 || bundlePath.length == 0) {
        return nil;
    }
    NSString *tmpPath = [containerPath stringByAppendingPathComponent:@"tmp"];
    NSString *bundleContainerPath = [bundlePath stringByDeletingLastPathComponent] ?: @"";
    NSMutableDictionary *dict = [@{
        @"Entitlements": entitlements,
        @"ApplicationType": appType,
        @"CFBundleIdentifier": @"com.lili.jetbrowser",
        @"CodeInfoIdentifier": @"com.lili.jetbrowser",
        @"CompatibilityState": @0,
        @"IsContainerized": @YES,
        @"Container": containerPath,
        @"EnvironmentVariables": @{
            @"CFFIXED_USER_HOME": containerPath,
            @"HOME": containerPath,
            @"TMPDIR": tmpPath
        },
        @"IsDeletable": @YES,
        @"Path": bundlePath,
        @"SignerOrganization": @"Apple Inc.",
        @"SignatureVersion": @132352,
        @"SignerIdentity": @"Apple iPhone OS Application Signing",
        @"IsAdHocSigned": @(markProfileValidated ? NO : YES),
        @"LSInstallType": @1,
        @"HasMIDBasedSINF": @0,
        @"MissingSINF": @0,
        @"FamilyID": @0,
        @"IsOnDemandInstallCapable": @0
    } mutableCopy];
    if ([bundleContainerPath hasPrefix:@"/var/containers/Bundle/"]) {
        dict[@"BundleContainer"] = bundleContainerPath;
    }
    if (markProfileValidated) {
        dict[@"ProfileValidated"] = @YES;
    }
    return [dict copy];
}

static JBPrivateDynamicObject * _Nullable JBResolveDefaultWorkspace(void) {
    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    SEL defSel = NSSelectorFromString(@"defaultWorkspace");
    if (wsCls && [wsCls respondsToSelector:defSel]) {
        @try {
            return (JBPrivateDynamicObject *)((id (*)(id, SEL))objc_msgSend)(wsCls, defSel);
        } @catch (__unused NSException *ex) {}
    }
    return nil;
}

static void JBClearLocalLaunchServicesSchemaCaches(void) {
    JBPrivateDynamicObject *ws = JBResolveDefaultWorkspace();
    if (ws && [ws respondsToSelector:@selector(_LSClearSchemaCaches)]) {
        @try {
            [ws _LSClearSchemaCaches];
        } @catch (__unused NSException *ex) {}
    }
}

static NSString *JBReadSecurePrefsHTTPSHandler(void) {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    Class defCls = NSClassFromString(@"_LSDefaults");
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    if (defCls && [defCls respondsToSelector:sharedSel]) {
        @try {
            JBPrivateDynamicObject *defs = (JBPrivateDynamicObject *)((id (*)(id, SEL))objc_msgSend)(defCls, sharedSel);
            if (defs && [defs respondsToSelector:@selector(securePeferencesFileURL)]) {
                NSURL *u = [defs securePeferencesFileURL];
                if (u.path.length > 0) {
                    [paths addObject:u.path];
                }
            }
        } @catch (__unused NSException *ex) {}
    }
    [paths addObject:@"/var/mobile/Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist"];
    [paths addObject:@"/private/var/mobile/Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist"];

    for (NSString *p in paths) {
        NSDictionary *root = [NSDictionary dictionaryWithContentsOfFile:p];
        if (![root isKindOfClass:[NSDictionary class]]) continue;
        NSArray *handlers = root[@"LSHandlers"];
        if (![handlers isKindOfClass:[NSArray class]]) continue;
        for (NSDictionary *entry in handlers) {
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            NSString *scheme = entry[@"LSHandlerURLScheme"];
            if ([scheme isKindOfClass:[NSString class]] && [scheme.lowercaseString isEqualToString:@"https"]) {
                NSString *roleAll = entry[@"LSHandlerRoleAll"] ?: entry[@"LSHandlerRoleViewer"];
                if ([roleAll isKindOfClass:[NSString class]] && roleAll.length > 0) {
                    return roleAll;
                }
            }
        }
        return @"none";
    }
    return @"unreadable";
}

static JBPrivateDynamicObject * _Nullable JBResolveApplicationRecord(NSString *bundleIdentifier, NSMutableArray<NSString *> *notes) {
    Class recCls = NSClassFromString(@"LSApplicationRecord");
    if (!recCls || ![recCls instancesRespondToSelector:@selector(initWithBundleIdentifier:allowPlaceholder:error:)]) {
        return nil;
    }
    @try {
        NSError *recErr = nil;
        JBPrivateDynamicObject *rec = [(JBPrivateDynamicObject *)[recCls alloc] initWithBundleIdentifier:bundleIdentifier
                                                                                        allowPlaceholder:NO
                                                                                                   error:&recErr];
        if (!rec && recErr) {
            [notes addObject:[NSString stringWithFormat:@"recErr=%ld", (long)recErr.code]];
        }
        return rec;
    } @catch (__unused NSException *ex) {
        return nil;
    }
}

static void JBInvokeDefaultBrowserBindings(NSString *bundleIdentifier,
                                           NSMutableArray<NSString *> *notes) {
    JBLoadCoreServicesAndWebBookmarksOnce(NO);
    void *cs = sCoreServicesHandle ?: RTLD_DEFAULT;

    // 1. Direct CoreServices C SPI: _LSSetDefaultWebBrowserWithBundleIdentifierAndVersion
    //    (Bypasses LSApplicationWorkspace's NSParameterAssert([rec isWebBrowser]) UI check!)
    JBLSSetDefaultWebBrowserFn setWebFn = (JBLSSetDefaultWebBrowserFn)dlsym(cs, "_LSSetDefaultWebBrowserWithBundleIdentifierAndVersion");
    if (!setWebFn && cs != RTLD_DEFAULT) {
        setWebFn = (JBLSSetDefaultWebBrowserFn)dlsym(RTLD_DEFAULT, "_LSSetDefaultWebBrowserWithBundleIdentifierAndVersion");
    }
    if (setWebFn) {
        JBWriteSyncDefaultBrowserBreadcrumb(@"calling _LSSetDefaultWebBrowserWithBundleIdentifierAndVersion");
        if ([bundleIdentifier.lowercaseString isEqualToString:@"com.apple.mobilesafari"]) {
            int32_t clrSt = setWebFn(NULL, NULL);
            [notes addObject:[NSString stringWithFormat:@"cClr=%d", (int)clrSt]];
        }
        int32_t st = setWebFn((__bridge CFStringRef)bundleIdentifier, NULL);
        [notes addObject:[NSString stringWithFormat:@"cWeb=%d", (int)st]];
    } else {
        [notes addObject:@"cWeb=noSym"];
    }

    // 2. Direct CoreServices C SPI: _LSSetSchemeHandler("http"/"https", bundleID, &kLSVersionNumberNull)
    JBLSSetSchemeHandlerFn setSchemeFn = (JBLSSetSchemeHandlerFn)dlsym(cs, "_LSSetSchemeHandler");
    if (!setSchemeFn && cs != RTLD_DEFAULT) {
        setSchemeFn = (JBLSSetSchemeHandlerFn)dlsym(RTLD_DEFAULT, "_LSSetSchemeHandler");
    }
    const JBLSVersionNumber *nullVerSym = (const JBLSVersionNumber *)dlsym(cs, "kLSVersionNumberNull");
    if (!nullVerSym && cs != RTLD_DEFAULT) {
        nullVerSym = (const JBLSVersionNumber *)dlsym(RTLD_DEFAULT, "kLSVersionNumberNull");
    }
    JBLSVersionNumber zeroVer;
    memset(&zeroVer, 0, sizeof(zeroVer));
    const JBLSVersionNumber *verPtr = nullVerSym ?: &zeroVer;

    if (setSchemeFn) {
        JBWriteSyncDefaultBrowserBreadcrumb(@"calling _LSSetSchemeHandler http/https");
        int32_t stHttp = setSchemeFn(CFSTR("http"), (__bridge CFStringRef)bundleIdentifier, verPtr);
        int32_t stHttps = setSchemeFn(CFSTR("https"), (__bridge CFStringRef)bundleIdentifier, verPtr);
        [notes addObject:[NSString stringWithFormat:@"cHttp=%d", (int)stHttp]];
        [notes addObject:[NSString stringWithFormat:@"cHttps=%d", (int)stHttps]];
    } else {
        [notes addObject:@"cSch=noSym"];
    }

    JBClearLocalLaunchServicesSchemaCaches();

    // 3. Record flags inspection & optional high-level workspace call ONLY when isWeb == 1
    JBPrivateDynamicObject *rec = JBResolveApplicationRecord(bundleIdentifier, notes);
    if (!rec) {
        [notes addObject:@"noRec"];
        return;
    }
    BOOL isWeb = NO;
    if ([rec respondsToSelector:@selector(isWebBrowser)]) {
        @try {
            isWeb = [rec isWebBrowser];
            [notes addObject:[NSString stringWithFormat:@"isWeb=%d", isWeb ? 1 : 0]];
        } @catch (__unused NSException *ex) {}
    }
    if ([rec respondsToSelector:@selector(isEligibleWebBrowser)]) {
        @try {
            [notes addObject:[NSString stringWithFormat:@"elig=%d", [rec isEligibleWebBrowser] ? 1 : 0]];
        } @catch (__unused NSException *ex) {}
    }

    JBPrivateDynamicObject *ws = JBResolveDefaultWorkspace();
    if (isWeb && ws && [ws respondsToSelector:@selector(setDefaultWebBrowserToApplicationRecord:completionHandler:)]) {
        JBWriteSyncDefaultBrowserBreadcrumb(@"calling setDefaultWebBrowserToApplicationRecord");
        @try {
            NSCondition *cond = [[NSCondition alloc] init];
            __block BOOL done = NO;
            __block BOOL webOK = NO;
            __block NSInteger webErrCode = 0;
            __block NSString *webErrDom = nil;

            [ws setDefaultWebBrowserToApplicationRecord:rec
                                      completionHandler:^(BOOL success, NSError * _Nullable error) {
                [cond lock];
                webOK = success;
                if (error) {
                    webErrCode = error.code;
                    webErrDom = [error.domain copy];
                }
                done = YES;
                [cond signal];
                [cond unlock];
            }];

            [cond lock];
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2.5];
            while (!done && [cond waitUntilDate:deadline]) {}
            BOOL finished = done;
            BOOL okSnap = webOK;
            NSInteger codeSnap = webErrCode;
            NSString *domSnap = webErrDom;
            [cond unlock];

            if (!finished) {
                [notes addObject:@"setWeb=timeout"];
            } else if (okSnap) {
                [notes addObject:@"setWeb=OK"];
            } else if (domSnap.length > 0) {
                [notes addObject:[NSString stringWithFormat:@"setWeb=%@(%ld)", domSnap, (long)codeSnap]];
            } else {
                [notes addObject:@"setWeb=NO"];
            }
        } @catch (NSException *ex) {
            [notes addObject:[NSString stringWithFormat:@"setWeb=ex(%@)", ex.name ?: @"unknown"]];
        }
    }
}

void JBBridgeSetDefaultBrowser(
    NSString *bundleIdentifier,
    void (^completion)(BOOL success, NSString *activeBundleID, NSString *detail)
) {
    NSString *targetID = [bundleIdentifier copy] ?: @"com.lili.jetbrowser";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        JBLoadCoreServicesAndWebBookmarksOnce(NO);
        NSMutableArray<NSString *> *notes = [NSMutableArray array];
        JBWriteSyncDefaultBrowserBreadcrumb([NSString stringWithFormat:@"start target=%@", targetID]);

        // Pass 1: Direct CoreServices C SPI binding in standard TrollStore System state
        JBInvokeDefaultBrowserBindings(targetID, notes);
        usleep(90000);
        JBClearLocalLaunchServicesSchemaCaches();
        NSString *active = JBBridgeCurrentDefaultBrowserBundleID();
        JBWriteSyncDefaultBrowserBreadcrumb([NSString stringWithFormat:@"after Pass1 active=%@ notes=%@", active, [notes componentsJoinedByString:@","]]);

        // Pass 2: Fallback temporary User registration (with BundleContainer + ProfileValidated) ONLY if Pass 1 didn't take effect
        if (![active.lowercaseString isEqualToString:targetID.lowercaseString] &&
            [targetID.lowercaseString isEqualToString:@"com.lili.jetbrowser"]) {
            JBPrivateDynamicObject *ws = JBResolveDefaultWorkspace();
            NSString *execPath = [NSBundle.mainBundle executablePath] ?: @"";
            NSString *bundlePath = [[NSBundle.mainBundle bundlePath] stringByResolvingSymlinksInPath] ?: @"";
            NSString *containerPath = JBBridgeResolveDataContainerPath();
            NSDictionary *ents = JBDumpEmbeddedEntitlementsFromExecutable(execPath);

            if (ws && [ws respondsToSelector:@selector(registerApplicationDictionary:)] &&
                ents.count > 0 && containerPath.length > 0 && [bundlePath hasPrefix:@"/var/containers/"]) {
                NSDictionary *userDict = JBBuildTrollStoreRegistrationDict(@"User", ents, containerPath, bundlePath, YES);
                NSDictionary *sysDict = JBBuildTrollStoreRegistrationDict(@"System", ents, containerPath, bundlePath, NO);
                if (userDict && sysDict) {
                    @try {
                        JBWriteSyncDefaultBrowserBreadcrumb(@"Pass2 registering User");
                        if ([ws registerApplicationDictionary:userDict]) {
                            [notes addObject:@"uReg=OK"];
                            usleep(70000);
                            JBClearLocalLaunchServicesSchemaCaches();
                            JBInvokeDefaultBrowserBindings(targetID, notes);
                            usleep(90000);
                        }
                    } @catch (__unused NSException *ex) {
                    } @finally {
                        // Always restore System registration so TrollStore launch across resprings stays 100% intact!
                        @try {
                            JBWriteSyncDefaultBrowserBreadcrumb(@"Pass2 restoring System");
                            (void)[ws registerApplicationDictionary:sysDict];
                            [notes addObject:@"sReg=OK"];
                            usleep(60000);
                            JBClearLocalLaunchServicesSchemaCaches();
                            JBInvokeDefaultBrowserBindings(targetID, notes);
                        } @catch (__unused NSException *ex) {}
                    }
                    usleep(90000);
                    JBClearLocalLaunchServicesSchemaCaches();
                    active = JBBridgeCurrentDefaultBrowserBundleID();
                }
            }
        }

        BOOL matched = [active.lowercaseString isEqualToString:targetID.lowercaseString];
        if (!matched) {
            NSString *secHttps = JBReadSecurePrefsHTTPSHandler();
            [notes addObject:[NSString stringWithFormat:@"secHttps=%@", secHttps]];
        }
        NSString *joinedNotes = [notes componentsJoinedByString:@", "];
        JBWriteSyncDefaultBrowserBreadcrumb([NSString stringWithFormat:@"done matched=%d active=%@ notes=%@", matched ? 1 : 0, active, joinedNotes]);

        NSString *detailMsg;
        if (matched) {
            if ([targetID.lowercaseString isEqualToString:@"com.lili.jetbrowser"]) {
                detailMsg = @"已成功将 JetBrowser 设为 iOS 系统全局默认浏览器（http / https 已接管）";
            } else {
                detailMsg = [NSString stringWithFormat:@"已恢复 %@ 为系统默认浏览器", targetID];
            }
        } else {
            detailMsg = [NSString stringWithFormat:@"当前生效处理器：%@（诊断：%@）",
                         (active.length > 0 ? active : @"未知"),
                         (joinedNotes.length > 0 ? joinedNotes : @"无")];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) {
                completion(matched, active ?: @"", detailMsg);
            }
        });
    });
}

// MARK: - Auto Low Power Mode (_PMLowPowerMode iOS 16+ / _CDBatterySaver iOS 15 Runtime Bridge)

BOOL JBSetLowPowerModeEnabledWithDetail(BOOL enabled, NSString * _Nullable * _Nullable outDetail) {
    if (outDetail) {
        *outDetail = nil;
    }

    static NSString *sLpmDlErr = nil;
    static NSString *sCdDlErr = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *lpmHandle = dlopen("/System/Library/PrivateFrameworks/LowPowerMode.framework/LowPowerMode", RTLD_LAZY);
        if (!lpmHandle) {
            const char *e = dlerror();
            sLpmDlErr = e ? [NSString stringWithUTF8String:e] : @"dlopen_failed";
        } else {
            sLpmDlErr = @"loaded";
        }

        void *cdHandle = dlopen("/System/Library/PrivateFrameworks/CoreDuet.framework/CoreDuet", RTLD_LAZY);
        if (!cdHandle) {
            const char *e = dlerror();
            sCdDlErr = e ? [NSString stringWithUTF8String:e] : @"dlopen_failed";
        } else {
            sCdDlErr = @"loaded";
        }
    });

    NSInteger targetMode = enabled ? 1 : 0;

    // Primary path (iOS 16+): _PMLowPowerMode in LowPowerMode.framework
    Class pmCls = NSClassFromString(@"_PMLowPowerMode");
    if (pmCls) {
        SEL sharedSel = NSSelectorFromString(@"sharedInstance");
        if (![pmCls respondsToSelector:sharedSel]) {
            if (outDetail) {
                *outDetail = @"pm_selector_missing:sharedInstance";
            }
            return NO;
        }

        @try {
            id pm = ((id (*)(id, SEL))objc_msgSend)(pmCls, sharedSel);
            if (!pm) {
                if (outDetail) {
                    *outDetail = @"pm_sharedInstance_nil";
                }
                return NO;
            }

            SEL setSel = NSSelectorFromString(@"setPowerMode:fromSource:");
            if (![pm respondsToSelector:setSel]) {
                if (outDetail) {
                    *outDetail = @"pm_selector_missing:setPowerMode:fromSource:";
                }
                return NO;
            }

            BOOL ok = ((BOOL (*)(id, SEL, NSInteger, id))objc_msgSend)(pm, setSel, targetMode, @"SpringBoard");
            if (!ok) {
                ok = ((BOOL (*)(id, SEL, NSInteger, id))objc_msgSend)(pm, setSel, targetMode, @"Settings");
            }

            NSInteger actualMode = -1;
            SEL getSel = NSSelectorFromString(@"getPowerMode");
            if ([pm respondsToSelector:getSel]) {
                actualMode = ((NSInteger (*)(id, SEL))objc_msgSend)(pm, getSel);
            }

            if (ok || actualMode == targetMode) {
                if (outDetail) {
                    *outDetail = nil;
                }
                return YES;
            }

            if (outDetail) {
                *outDetail = [NSString stringWithFormat:@"pm_setPowerMode_failed(ret=%d,actualMode=%ld)",
                              ok ? 1 : 0,
                              (long)actualMode];
            }
            return NO;
        } @catch (NSException *ex) {
            if (outDetail) {
                *outDetail = [NSString stringWithFormat:@"pm_exception:%@", ex.name ?: @"unknown"];
            }
            return NO;
        }
    }

    // Fallback path (iOS 15): _CDBatterySaver in CoreDuet.framework
    Class cdCls = NSClassFromString(@"_CDBatterySaver");
    if (!cdCls) {
        if (outDetail) {
            *outDetail = [NSString stringWithFormat:@"class_missing(lpm=%@,cd=%@)",
                          sLpmDlErr ?: @"unknown",
                          sCdDlErr ?: @"unknown"];
        }
        return NO;
    }

    SEL singletonSel = NSSelectorFromString(@"batterySaver");
    if (![cdCls respondsToSelector:singletonSel]) {
        SEL altSel = NSSelectorFromString(@"sharedInstance");
        if ([cdCls respondsToSelector:altSel]) {
            singletonSel = altSel;
        } else {
            if (outDetail) {
                *outDetail = @"selector_missing:batterySaver";
            }
            return NO;
        }
    }

    @try {
        id saver = ((id (*)(id, SEL))objc_msgSend)(cdCls, singletonSel);
        if (!saver) {
            if (outDetail) {
                *outDetail = @"singleton_nil";
            }
            return NO;
        }

        SEL setWithErrSel = NSSelectorFromString(@"setPowerMode:error:");
        if ([saver respondsToSelector:setWithErrSel]) {
            NSError *err = nil;
            BOOL ok = ((BOOL (*)(id, SEL, NSInteger, NSError * __autoreleasing *))objc_msgSend)(
                saver,
                setWithErrSel,
                targetMode,
                &err
            );
            if (!ok && outDetail) {
                if (err) {
                    NSString *desc = err.localizedDescription ?: @"";
                    NSString *raw = [NSString stringWithFormat:@"%@:%ld %@",
                                     err.domain ?: @"unknown",
                                     (long)err.code,
                                     desc];
                    *outDetail = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                } else {
                    *outDetail = @"setPowerMode_returned_NO";
                }
            }
            return ok;
        }

        SEL fallbackSel = NSSelectorFromString(@"setMode:");
        if ([saver respondsToSelector:fallbackSel]) {
            NSInteger ret = ((NSInteger (*)(id, SEL, NSInteger))objc_msgSend)(
                saver,
                fallbackSel,
                targetMode
            );
            if (ret != 0 && outDetail) {
                *outDetail = [NSString stringWithFormat:@"setMode_ret=%ld", (long)ret];
            }
            return (ret == 0);
        }

        if (outDetail) {
            *outDetail = @"selector_missing:setPowerMode";
        }
    } @catch (NSException *ex) {
        if (outDetail) {
            *outDetail = [NSString stringWithFormat:@"exception:%@", ex.name ?: @"unknown"];
        }
        return NO;
    }
    return NO;
}

BOOL JBSetLowPowerModeEnabled(BOOL enabled) {
    return JBSetLowPowerModeEnabledWithDetail(enabled, NULL);
}

// MARK: - Universal Link Policy & LaunchServices AppLink Bridge

WKNavigationActionPolicy JBBridgePolicyAllowWithoutAppLink(void) {
    // Corresponds to WebKit private _WKNavigationActionPolicyAllowWithoutTryingAppLink (rawValue = 3)
    return (WKNavigationActionPolicy)(WKNavigationActionPolicyAllow + 2);
}

NSInteger JBBridgeNavigationActionShouldOpenAppLinks(WKNavigationAction *action) {
    if (!action) {
        return -1;
    }
    @try {
        SEL sel = NSSelectorFromString(@"_shouldOpenAppLinks");
        if ([action respondsToSelector:sel]) {
            BOOL shouldOpen = ((BOOL (*)(id, SEL))objc_msgSend)(action, sel);
            return shouldOpen ? 1 : 0;
        }
    } @catch (NSException *ex) {
        (void)ex;
    }
    return -1;
}

NSString * _Nullable JBBridgeNavigationActionSourceURLString(WKNavigationAction * _Nullable action) {
    if (!action) {
        return nil;
    }
    @try {
        id sourceFrameObj = [action sourceFrame];
        if (![sourceFrameObj isKindOfClass:[WKFrameInfo class]]) {
            return nil;
        }
        id reqObj = [(WKFrameInfo *)sourceFrameObj request];
        if (![reqObj isKindOfClass:[NSURLRequest class]]) {
            return nil;
        }
        NSURL * _Nullable url = [(NSURLRequest *)reqObj URL];
        if (![url isKindOfClass:[NSURL class]]) {
            return nil;
        }
        NSString * _Nullable abs = url.absoluteString;
        return ([abs isKindOfClass:[NSString class]] && abs.length > 0) ? abs : nil;
    } @catch (NSException *ex) {
        (void)ex;
        return nil;
    }
}

static BOOL JBExtractThirdPartyAppLinkCandidate(
    id appLink,
    NSString *selfBundleId,
    NSString **outAppName,
    NSString **outBundleId
) {
    if (!appLink) {
        return NO;
    }

    @try {
        SEL enabledSel = NSSelectorFromString(@"isEnabled");
        if ([appLink respondsToSelector:enabledSel]) {
            BOOL enabled = ((BOOL (*)(id, SEL))objc_msgSend)(appLink, enabledSel);
            if (!enabled) {
                return NO;
            }
        }

        id target = nil;
        SEL recordSel = NSSelectorFromString(@"targetApplicationRecord");
        if ([appLink respondsToSelector:recordSel]) {
            target = ((id (*)(id, SEL))objc_msgSend)(appLink, recordSel);
        }
        if (!target) {
            SEL proxySel = NSSelectorFromString(@"targetApplicationProxy");
            if ([appLink respondsToSelector:proxySel]) {
                target = ((id (*)(id, SEL))objc_msgSend)(appLink, proxySel);
            }
        }
        if (!target) {
            return NO;
        }

        NSString *bundleId = nil;
        SEL bundleIdSel = NSSelectorFromString(@"bundleIdentifier");
        if ([target respondsToSelector:bundleIdSel]) {
            id bidObj = ((id (*)(id, SEL))objc_msgSend)(target, bundleIdSel);
            if ([bidObj isKindOfClass:[NSString class]]) {
                bundleId = [(NSString *)bidObj stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            }
        }
        if (bundleId.length == 0) {
            return NO;
        }

        NSString *lowerBundleId = bundleId.lowercaseString;
        NSString *lowerSelf = (selfBundleId.length > 0) ? selfBundleId.lowercaseString : @"";
        if ((lowerSelf.length > 0 && [lowerBundleId isEqualToString:lowerSelf])
            || [lowerBundleId isEqualToString:@"com.apple.mobilesafari"]) {
            return NO;
        }

        SEL browserSel = NSSelectorFromString(@"isWebBrowser");
        if ([target respondsToSelector:browserSel]) {
            BOOL isBrowser = ((BOOL (*)(id, SEL))objc_msgSend)(target, browserSel);
            if (isBrowser) {
                return NO;
            }
        }

        NSString *appName = nil;
        SEL nameSel = NSSelectorFromString(@"localizedName");
        if ([target respondsToSelector:nameSel]) {
            id nameObj = ((id (*)(id, SEL))objc_msgSend)(target, nameSel);
            if ([nameObj isKindOfClass:[NSString class]]) {
                NSString *trimmed = [(NSString *)nameObj stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (trimmed.length > 0) {
                    appName = trimmed;
                }
            }
        }
        if (appName.length == 0) {
            SEL shortNameSel = NSSelectorFromString(@"localizedShortName");
            if ([target respondsToSelector:shortNameSel]) {
                id shortObj = ((id (*)(id, SEL))objc_msgSend)(target, shortNameSel);
                if ([shortObj isKindOfClass:[NSString class]]) {
                    NSString *trimmed = [(NSString *)shortObj stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    if (trimmed.length > 0) {
                        appName = trimmed;
                    }
                }
            }
        }
        if (appName.length == 0) {
            appName = bundleId;
        }

        if (outAppName) {
            *outAppName = appName;
        }
        if (outBundleId) {
            *outBundleId = bundleId;
        }
        return YES;
    } @catch (NSException *ex) {
        (void)ex;
        return NO;
    }
}

void JBBridgeProbeUniversalLinkApp(
    NSURL *url,
    NSInteger timeoutMs,
    void (^completion)(BOOL matched, NSString *appName, NSString *bundleId, NSString *detail)
) {
    if (!completion) {
        return;
    }
    if (!url) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(NO, @"", @"", @"invalid_url");
        });
        return;
    }

    JBLoadCoreServicesAndWebBookmarksOnce(NO);
    Class lsAppLinkClass = NSClassFromString(@"LSAppLink");
    SEL getSel = NSSelectorFromString(@"getAppLinksWithURL:completionHandler:");
    if (!lsAppLinkClass || ![lsAppLinkClass respondsToSelector:getSel]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(NO, @"", @"", @"unavailable");
        });
        return;
    }

    NSObject *lockObj = [NSObject new];
    __block BOOL completed = NO;
    void (^finish)(BOOL, NSString *, NSString *, NSString *) = ^(BOOL matched, NSString *appName, NSString *bundleId, NSString *detail) {
        BOOL shouldFire = NO;
        @synchronized (lockObj) {
            if (!completed) {
                completed = YES;
                shouldFire = YES;
            }
        }
        if (!shouldFire) {
            return;
        }
        NSString *safeName = appName ?: @"";
        NSString *safeBid = bundleId ?: @"";
        NSString *safeDetail = detail ?: @"";
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(matched, safeName, safeBid, safeDetail);
        });
    };

    NSInteger clampedMs = MAX(50, MIN(2000, timeoutMs));
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)clampedMs * NSEC_PER_MSEC),
        dispatch_get_main_queue(),
        ^{
            finish(NO, @"", @"", @"timeout");
        }
    );

    NSString *selfBundleId = [[NSBundle mainBundle] bundleIdentifier] ?: @"com.lili.jetbrowser";
    @try {
        ((void (*)(id, SEL, NSURL *, void (^)(NSArray *, NSError *)))objc_msgSend)(
            lsAppLinkClass,
            getSel,
            url,
            ^(NSArray *appLinks, NSError *error) {
                if ([appLinks isKindOfClass:[NSArray class]]) {
                    for (id link in appLinks) {
                        NSString *name = nil;
                        NSString *bid = nil;
                        if (JBExtractThirdPartyAppLinkCandidate(link, selfBundleId, &name, &bid)) {
                            finish(YES, name ?: @"", bid ?: @"", @"lsapplink");
                            return;
                        }
                    }
                }
                finish(NO, @"", @"", error ? @"ls_err" : @"no_match");
            }
        );
    } @catch (NSException *ex) {
        (void)ex;
        finish(NO, @"", @"", @"exception");
    }
}

void JBBridgeOpenUniversalLinkViaLSAppLink(
    NSURL *url,
    NSString *preferredBundleId,
    void (^completion)(BOOL opened)
) {
    if (!completion) {
        return;
    }
    if (!url) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(NO);
        });
        return;
    }

    JBLoadCoreServicesAndWebBookmarksOnce(NO);
    Class lsAppLinkClass = NSClassFromString(@"LSAppLink");
    SEL getSel = NSSelectorFromString(@"getAppLinksWithURL:completionHandler:");
    if (!lsAppLinkClass || ![lsAppLinkClass respondsToSelector:getSel]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(NO);
        });
        return;
    }

    NSObject *lockObj = [NSObject new];
    __block BOOL completed = NO;
    void (^finish)(BOOL) = ^(BOOL opened) {
        BOOL shouldFire = NO;
        @synchronized (lockObj) {
            if (!completed) {
                completed = YES;
                shouldFire = YES;
            }
        }
        if (!shouldFire) {
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(opened);
        });
    };

    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)1500 * NSEC_PER_MSEC),
        dispatch_get_main_queue(),
        ^{
            finish(NO);
        }
    );

    NSString *selfBundleId = [[NSBundle mainBundle] bundleIdentifier] ?: @"com.lili.jetbrowser";
    NSString *preferredLower = (preferredBundleId.length > 0) ? preferredBundleId.lowercaseString : @"";
    @try {
        ((void (*)(id, SEL, NSURL *, void (^)(NSArray *, NSError *)))objc_msgSend)(
            lsAppLinkClass,
            getSel,
            url,
            ^(NSArray *appLinks, NSError *error) {
                (void)error;
                id chosenLink = nil;
                id firstValidLink = nil;
                if ([appLinks isKindOfClass:[NSArray class]]) {
                    for (id link in appLinks) {
                        NSString *name = nil;
                        NSString *bid = nil;
                        if (JBExtractThirdPartyAppLinkCandidate(link, selfBundleId, &name, &bid)) {
                            if (!firstValidLink) {
                                firstValidLink = link;
                            }
                            if (preferredLower.length > 0 && [bid.lowercaseString isEqualToString:preferredLower]) {
                                chosenLink = link;
                                break;
                            }
                        }
                    }
                }
                if (!chosenLink) {
                    chosenLink = firstValidLink;
                }
                if (!chosenLink) {
                    finish(NO);
                    return;
                }
                SEL openSel = NSSelectorFromString(@"openWithCompletionHandler:");
                if (![chosenLink respondsToSelector:openSel]) {
                    finish(NO);
                    return;
                }
                @try {
                    ((void (*)(id, SEL, void (^)(BOOL, NSError *)))objc_msgSend)(
                        chosenLink,
                        openSel,
                        ^(BOOL opened, NSError *openErr) {
                            (void)openErr;
                            finish(opened);
                        }
                    );
                } @catch (NSException *ex) {
                    (void)ex;
                    finish(NO);
                }
            }
        );
    } @catch (NSException *ex) {
        (void)ex;
        finish(NO);
    }
}

