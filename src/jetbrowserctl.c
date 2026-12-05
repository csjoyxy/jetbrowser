// jetbrowserctl.c — JetBrowser short-lived root Jetsam & memory trim helper
// Zero resident daemon, exits immediately after task or background guard waves complete.
//
// Modes:
//   1. --probe
//      Verify TrollStore persona(99/uid=0) spawn & privilege availability.
//   2. --query <pid1> [pid2 ...]
//      Query XNU MEMORYSTATUS_CMD_GET_PRIORITY_LIST(1) for Jetsam band & phys_footprint (MB).
//   3. --trim <gentle|deep> [pid1 ...]
//      Post org.WebKit.memoryWarning / org.WebKit.lowMemory as uid=0 to trigger WebKit's
//      MemoryPressureHandler lossless GC & decoded image/font cache purge.
//   4. --apply <band> <max_mb> <pid1[:band]> [pid2[:band] ...]
//      Lock JetBrowser host + WebKit XPC processes into target Jetsam priority band [30, 95]
//      and align active/inactive memory limits as non-fatal soft high-water-marks.
//   5. --bg-guard <band> <max_mb> <epoch_file> <expected_epoch> <host_pid> <log_file|-> <pids...>
//      Detached short-lived multi-wave Jetsam guard on background transition (0% standby drain).

#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <fcntl.h>
#include <dirent.h>
#include <ctype.h>
#include <sqlite3.h>
#include <signal.h>
#include <time.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <sys/resource.h>
#ifdef __APPLE__
#include <notify.h>
#endif

#define PROC_PIDPATHINFO_MAXSIZE (4 * 1024)
extern int proc_pidpath(int pid, void *buffer, uint32_t buffersize);

#ifndef RUSAGE_INFO_V4
#define RUSAGE_INFO_V4 4
typedef void *rusage_info_t;
struct rusage_info_v4 {
    uint8_t  ri_uuid[16];
    uint64_t ri_user_time;
    uint64_t ri_system_time;
    uint64_t ri_pkg_idle_wkups;
    uint64_t ri_interrupt_wkups;
    uint64_t ri_pageins;
    uint64_t ri_wired_size;
    uint64_t ri_resident_size;
    uint64_t ri_phys_footprint;
    uint64_t ri_proc_start_abstime;
    uint64_t ri_proc_exit_abstime;
    uint64_t ri_child_user_time;
    uint64_t ri_child_system_time;
    uint64_t ri_child_pkg_idle_wkups;
    uint64_t ri_child_interrupt_wkups;
    uint64_t ri_child_pageins;
    uint64_t ri_child_elapsed_abstime;
    uint64_t ri_diskio_bytesread;
    uint64_t ri_diskio_byteswritten;
    uint64_t ri_cpu_time_qos_default;
    uint64_t ri_cpu_time_qos_maintenance;
    uint64_t ri_cpu_time_qos_background;
    uint64_t ri_cpu_time_qos_utility;
    uint64_t ri_cpu_time_qos_legacy;
    uint64_t ri_cpu_time_qos_user_initiated;
    uint64_t ri_cpu_time_qos_user_interactive;
    uint64_t ri_billed_system_time;
    uint64_t ri_serviced_system_time;
    uint64_t ri_logical_writes;
    uint64_t ri_lifetime_max_phys_footprint;
    uint64_t ri_instructions;
    uint64_t ri_cycles;
    uint64_t ri_billed_energy;
    uint64_t ri_serviced_energy;
    uint64_t ri_interval_max_phys_footprint;
    uint64_t ri_runnable_time;
};
#endif
extern int proc_pid_rusage(int pid, int flavor, rusage_info_t *buffer);

// Exact XNU bsd/sys/kern_memorystatus.h constants (verified on xnu-8796.101.5 / iOS 16.4.1)
#define MEMORYSTATUS_CMD_GET_PRIORITY_LIST                        1
#define MEMORYSTATUS_CMD_SET_PRIORITY_PROPERTIES                  2
#define MEMORYSTATUS_CMD_SET_MEMLIMIT_PROPERTIES                  7
#define MEMORYSTATUS_CMD_GET_MEMLIMIT_PROPERTIES                  8
#define MEMORYSTATUS_CMD_ELEVATED_INACTIVEJETSAMPRIORITY_ENABLE   14
#define MEMORYSTATUS_CMD_ELEVATED_INACTIVEJETSAMPRIORITY_DISABLE  15

#define MEMORYSTATUS_SET_PRIORITY_ASSERTION  0x1
#define MEMORYSTATUS_MEMLIMIT_ATTR_FATAL     0x1

#define JB_BAND_BACKGROUND   30
#define JB_BAND_MAX_PROTECT  95
#define JB_BAND_FOREGROUND   100
#define JB_BAND_MAX_WEBCONTENT 92
#define JB_BAND_MAX_WEBKIT_AUX 94

typedef struct memorystatus_priority_entry {
    pid_t    pid;
    int32_t  priority;
    uint64_t user_data;
    int32_t  limit;
    uint32_t state;
} memorystatus_priority_entry_t;

typedef struct memorystatus_priority_properties {
    int32_t  priority;
    uint64_t user_data;
} memorystatus_priority_properties_t;

typedef struct memorystatus_memlimit_properties {
    int32_t  memlimit_active;
    uint32_t memlimit_active_attr;
    int32_t  memlimit_inactive;
    uint32_t memlimit_inactive_attr;
} memorystatus_memlimit_properties_t;

_Static_assert(sizeof(memorystatus_priority_entry_t) == 24, "memorystatus_priority_entry_t ABI mismatch");
_Static_assert(sizeof(memorystatus_priority_properties_t) == 16, "memorystatus_priority_properties_t ABI mismatch");
_Static_assert(sizeof(memorystatus_memlimit_properties_t) == 16, "memorystatus_memlimit_properties_t ABI mismatch");

extern int memorystatus_control(uint32_t command, int32_t pid, uint32_t flags,
                                void *buffer, size_t buffersize);

#ifdef JB_TEST_BUILD
extern uid_t jb_test_geteuid(void);
extern uint32_t jb_test_notify_post(const char *name);
#define JB_GETEUID() jb_test_geteuid()
#define JB_NOTIFY_POST(name) jb_test_notify_post(name)
#else
#define JB_GETEUID() geteuid()
#define JB_NOTIFY_POST(name) notify_post(name)
#endif

typedef enum {
    JB_TARGET_INVALID = 0,
    JB_TARGET_HOST_APP = 1,
    JB_TARGET_WEBCONTENT = 2,
    JB_TARGET_WEBKIT_AUX = 3
} jb_target_kind_t;

static int has_prefix(const char *str, const char *prefix) {
    size_t plen = strlen(prefix);
    return strncmp(str, prefix, plen) == 0;
}

static int has_suffix(const char *str, const char *suffix) {
    size_t slen = strlen(str);
    size_t xlen = strlen(suffix);
    return (slen >= xlen) && (strcmp(str + slen - xlen, suffix) == 0);
}

static jb_target_kind_t classify_allowed_path(const char *path) {
    if (!path || path[0] == '\0') return JB_TARGET_INVALID;
    if ((has_prefix(path, "/var/containers/Bundle/Application/") ||
         has_prefix(path, "/private/var/containers/Bundle/Application/")) &&
        has_suffix(path, "/JetBrowser.app/JetBrowser")) {
        return JB_TARGET_HOST_APP;
    }
    if ((has_prefix(path, "/System/") || has_prefix(path, "/private/preboot/")) &&
        strstr(path, "/System/Library/Frameworks/WebKit.framework/") != NULL) {
        if (strstr(path, "com.apple.WebKit.WebContent") != NULL) {
            return JB_TARGET_WEBCONTENT;
        }
        if (strstr(path, "com.apple.WebKit.Networking") != NULL ||
            strstr(path, "com.apple.WebKit.GPU") != NULL) {
            return JB_TARGET_WEBKIT_AUX;
        }
    }
    return JB_TARGET_INVALID;
}

static uint64_t read_phys_footprint_mb(pid_t pid) {
    struct rusage_info_v4 ri;
    memset(&ri, 0, sizeof(ri));
    if (proc_pid_rusage((int)pid, RUSAGE_INFO_V4, (rusage_info_t *)&ri) == 0) {
        return ri.ri_phys_footprint / (1024ULL * 1024ULL);
    }
    return 0;
}

static int read_priority(pid_t pid, int32_t *out_prio) {
    if (pid <= 0 || !out_prio) {
        errno = EINVAL;
        return -1;
    }

    memorystatus_priority_entry_t single;
    memset(&single, 0, sizeof(single));
    single.pid = -1;
    int got_single = memorystatus_control(MEMORYSTATUS_CMD_GET_PRIORITY_LIST,
                                          (int32_t)pid, 0, &single, sizeof(single));
    if (got_single >= 0 && single.pid == pid) {
        *out_prio = single.priority;
        return 0;
    }

    int sz = memorystatus_control(MEMORYSTATUS_CMD_GET_PRIORITY_LIST, 0, 0, NULL, 0);
    if (sz <= 0) return -1;
    size_t alloc_sz = (size_t)sz + sizeof(memorystatus_priority_entry_t) * 16;
    memorystatus_priority_entry_t *list = (memorystatus_priority_entry_t *)malloc(alloc_sz);
    if (!list) return -1;
    int got = memorystatus_control(MEMORYSTATUS_CMD_GET_PRIORITY_LIST, 0, 0, list, alloc_sz);
    if (got <= 0) {
        int saved_err = errno;
        free(list);
        errno = saved_err ? saved_err : EIO;
        return -1;
    }
    int count = got / (int)sizeof(memorystatus_priority_entry_t);
    int found = 0;
    for (int i = 0; i < count; i++) {
        if (list[i].pid == pid) {
            *out_prio = list[i].priority;
            found = 1;
            break;
        }
    }
    free(list);
    if (!found) {
        errno = ESRCH;
        return -1;
    }
    return 0;
}

static void set_elevated_inactive_floor(pid_t pid, int enable) {
    uint32_t cmd = enable
        ? MEMORYSTATUS_CMD_ELEVATED_INACTIVEJETSAMPRIORITY_ENABLE
        : MEMORYSTATUS_CMD_ELEVATED_INACTIVEJETSAMPRIORITY_DISABLE;
    (void)memorystatus_control(cmd, (int32_t)pid, 1, NULL, 0);
}

static void ensure_memlimits(pid_t pid, jb_target_kind_t kind, int32_t max_mb, int over_mem, int is_foreground) {
    memorystatus_memlimit_properties_t mm;
    memset(&mm, 0, sizeof(mm));
    if (memorystatus_control(MEMORYSTATUS_CMD_GET_MEMLIMIT_PROPERTIES,
                             (int32_t)pid, 0, &mm, sizeof(mm)) != 0) {
        return;
    }

    uint32_t active_fatal = mm.memlimit_active_attr & MEMORYSTATUS_MEMLIMIT_ATTR_FATAL;
    uint32_t inactive_fatal = mm.memlimit_inactive_attr & MEMORYSTATUS_MEMLIMIT_ATTR_FATAL;

    int32_t target_active;
    if (kind == JB_TARGET_WEBCONTENT) {
        target_active = max_mb + 320;
        if (target_active < 800) target_active = 800;
        if (target_active > 1400) target_active = 1400;
    } else {
        target_active = (max_mb + 256 > 768) ? (max_mb + 256) : 768;
    }

    int32_t target_inactive;
    if (!is_foreground && over_mem) {
        target_inactive = max_mb;
    } else if (kind == JB_TARGET_WEBCONTENT) {
        target_inactive = max_mb + 160;
    } else {
        target_inactive = (max_mb > 512) ? max_mb : 512;
    }

    int need_active_raise = (mm.memlimit_active > 0 && mm.memlimit_active < target_active);
    int need_inactive_change;
    if (!is_foreground && over_mem) {
        need_inactive_change = (mm.memlimit_inactive != target_inactive);
    } else {
        need_inactive_change = (mm.memlimit_inactive > 0 && mm.memlimit_inactive < target_inactive);
    }

    if (!active_fatal && !inactive_fatal && !need_active_raise && !need_inactive_change) {
        return;
    }

    if (need_active_raise) {
        mm.memlimit_active = target_active;
    }
    if (need_inactive_change) {
        mm.memlimit_inactive = target_inactive;
    }
    if (mm.memlimit_active > 0 && mm.memlimit_inactive > 0 && mm.memlimit_active < mm.memlimit_inactive) {
        mm.memlimit_active = mm.memlimit_inactive;
    }

    mm.memlimit_active_attr = 0;
    mm.memlimit_inactive_attr = 0;

    (void)memorystatus_control(MEMORYSTATUS_CMD_SET_MEMLIMIT_PROPERTIES,
                               (int32_t)pid, 0, &mm, sizeof(mm));
}

static int set_priority_band(pid_t pid, int32_t band, int enable_floor) {
    if (band < 0) band = 0;
    if (band > JB_BAND_MAX_PROTECT) band = JB_BAND_MAX_PROTECT;

    set_elevated_inactive_floor(pid, enable_floor);

    memorystatus_priority_properties_t sp;
    memset(&sp, 0, sizeof(sp));
    sp.priority = band;

    int rc_req = memorystatus_control(MEMORYSTATUS_CMD_SET_PRIORITY_PROPERTIES,
                                      (int32_t)pid, 0, &sp, sizeof(sp));
    int rc_asr = memorystatus_control(MEMORYSTATUS_CMD_SET_PRIORITY_PROPERTIES,
                                      (int32_t)pid, MEMORYSTATUS_SET_PRIORITY_ASSERTION, &sp, sizeof(sp));
    return (rc_asr == 0 || rc_req == 0) ? 0 : -1;
}

static int parse_positive_int(const char *s, int *out_val) {
    if (!s || !*s || !out_val) return -1;
    char *endp = NULL;
    errno = 0;
    long v = strtol(s, &endp, 10);
    if (errno != 0 || !endp || *endp != '\0' || v <= 0 || v > 2147483647L) return -1;
    *out_val = (int)v;
    return 0;
}

static int parse_ulong_str(const char *s, unsigned long *out_val) {
    if (!s || !*s || !out_val) return -1;
    char *endp = NULL;
    errno = 0;
    unsigned long v = strtoul(s, &endp, 10);
    if (errno != 0 || !endp) return -1;
    while (*endp == ' ' || *endp == '\t' || *endp == '\r' || *endp == '\n') endp++;
    if (*endp != '\0') return -1;
    *out_val = v;
    return 0;
}

static int read_epoch_file(const char *path, unsigned long *out_epoch) {
    if (!path || !out_epoch) return -1;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return -1;
    char buf[64];
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0) return -1;
    buf[n] = '\0';
    return parse_ulong_str(buf, out_epoch);
}

static int is_allowed_log_path(const char *path) {
    if (!path || path[0] == '\0' || strcmp(path, "-") == 0) return 0;
    if (strstr(path, "..") != NULL) return 0;
    if (has_prefix(path, "/var/mobile/Library/JetBrowser/") ||
        has_prefix(path, "/private/var/mobile/Library/JetBrowser/") ||
        has_prefix(path, "/var/mobile/Containers/Data/Application/") ||
        has_prefix(path, "/private/var/mobile/Containers/Data/Application/")) {
        return 1;
    }
#ifdef JB_TEST_BUILD
    if (has_prefix(path, "/tmp/")) return 1;
#endif
    return 0;
}

static void append_guard_log_line(const char *log_path, const char *msg) {
    if (!is_allowed_log_path(log_path) || !msg || !*msg) return;
    int fd = open(log_path, O_WRONLY | O_APPEND | O_NOFOLLOW);
    if (fd < 0) return;
    struct stat st;
    if (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_size < (256 * 1024)) {
        time_t now = time(NULL);
        struct tm tm_now;
        memset(&tm_now, 0, sizeof(tm_now));
        localtime_r(&now, &tm_now);
        char line[640];
        int len = snprintf(line, sizeof(line), "%02d:%02d:%02d [BG-GUARD] %s\n",
                           tm_now.tm_hour, tm_now.tm_min, tm_now.tm_sec, msg);
        if (len > 0) {
            size_t to_write = (size_t)len < sizeof(line) ? (size_t)len : (sizeof(line) - 1);
            ssize_t wr = write(fd, line, to_write);
            (void)wr;
        }
    }
    close(fd);
}

static void append_summary_item(char *buf, size_t cap, size_t *off_io, const char *piece) {
    if (!buf || !off_io || !piece || *off_io + 2 >= cap) return;
    int n = snprintf(buf + *off_io, cap - *off_io, "%s%s", (*off_io > 0 ? " " : ""), piece);
    if (n > 0) {
        size_t adv = (size_t)n;
        *off_io = (*off_io + adv < cap) ? (*off_io + adv) : (cap - 1);
    }
}

static int parse_pid_spec(const char *s, int default_band, pid_t *out_pid, int *out_band) {
    if (!s || !*s || !out_pid || !out_band) return -1;
    const char *colon = strchr(s, ':');
    if (!colon) {
        int pid_i = 0;
        if (parse_positive_int(s, &pid_i) != 0) return -1;
        *out_pid = (pid_t)pid_i;
        *out_band = default_band;
        return 0;
    }
    size_t pid_len = (size_t)(colon - s);
    if (pid_len == 0 || pid_len >= 16) return -1;
    char pid_buf[16];
    memcpy(pid_buf, s, pid_len);
    pid_buf[pid_len] = '\0';
    int pid_i = 0;
    if (parse_positive_int(pid_buf, &pid_i) != 0) return -1;

    int b = default_band;
    if (*(colon + 1) != '\0') {
        if (parse_positive_int(colon + 1, &b) != 0) return -1;
    }
    if (b < JB_BAND_BACKGROUND) b = JB_BAND_BACKGROUND;
    if (b > JB_BAND_MAX_PROTECT) b = JB_BAND_MAX_PROTECT;
    *out_pid = (pid_t)pid_i;
    *out_band = b;
    return 0;
}

static int clamp_band_for_kind(int band, jb_target_kind_t kind) {
    if (band < JB_BAND_BACKGROUND) band = JB_BAND_BACKGROUND;
    if (kind == JB_TARGET_WEBCONTENT && band > JB_BAND_MAX_WEBCONTENT) {
        return JB_BAND_MAX_WEBCONTENT;
    }
    if (kind == JB_TARGET_WEBKIT_AUX && band > JB_BAND_MAX_WEBKIT_AUX) {
        return JB_BAND_MAX_WEBKIT_AUX;
    }
    if (band > JB_BAND_MAX_PROTECT) {
        return JB_BAND_MAX_PROTECT;
    }
    return band;
}

static void apply_protection_batch(int default_band, int max_mb, int pid_argc, char *pid_argv[],
                                   int quiet, char *summary_out, size_t summary_cap) {
    size_t sum_off = 0;
    if (summary_out && summary_cap > 0) summary_out[0] = '\0';

    for (int i = 0; i < pid_argc; i++) {
        pid_t pid = 0;
        int raw_target_band = default_band;
        if (parse_pid_spec(pid_argv[i], default_band, &pid, &raw_target_band) != 0) continue;
        int pid_i = (int)pid;
        char item[64];

        char path[PROC_PIDPATHINFO_MAXSIZE] = {0};
        if (proc_pidpath((int)pid, path, sizeof(path)) <= 0) {
            if (!quiet) printf("GONE pid=%d\n", pid_i);
            if (summary_out) {
                snprintf(item, sizeof(item), "%d:GONE", pid_i);
                append_summary_item(summary_out, summary_cap, &sum_off, item);
            }
            continue;
        }
        jb_target_kind_t kind = classify_allowed_path(path);
        if (kind == JB_TARGET_INVALID) {
            if (!quiet) printf("SKIP_PATH pid=%d\n", pid_i);
            continue;
        }

        int target_band = clamp_band_for_kind(raw_target_band, kind);

        int32_t cur = -1;
        if (read_priority(pid, &cur) != 0) {
            if (!quiet) printf("ERR_READ pid=%d errno=%d\n", pid_i, errno);
            if (summary_out) {
                snprintf(item, sizeof(item), "%d:ERR(%d)", pid_i, errno);
                append_summary_item(summary_out, summary_cap, &sum_off, item);
            }
            continue;
        }
        uint64_t fp = read_phys_footprint_mb(pid);
        int over_mem = (kind == JB_TARGET_WEBCONTENT && fp > (uint64_t)max_mb) ? 1 : 0;
        int is_fg = (cur >= JB_BAND_FOREGROUND) ? 1 : 0;

        ensure_memlimits(pid, kind, max_mb, over_mem, is_fg);

        if (is_fg) {
            set_elevated_inactive_floor(pid, 0);
            if (!quiet) printf("FG pid=%d cur=%d fp=%llu\n", pid_i, (int)cur, (unsigned long long)fp);
            if (summary_out) {
                snprintf(item, sizeof(item), "%d:FG(%d,%lluM)", pid_i, (int)cur, (unsigned long long)fp);
                append_summary_item(summary_out, summary_cap, &sum_off, item);
            }
            continue;
        }

        if (over_mem) {
            int32_t after = cur;
            if (set_priority_band(pid, JB_BAND_BACKGROUND, 0) == 0) {
                after = JB_BAND_BACKGROUND;
                (void)read_priority(pid, &after);
            }
            if (!quiet) {
                printf("OVER_MEM pid=%d before=%d after=%d fp=%llu max=%d\n",
                       pid_i, (int)cur, (int)after, (unsigned long long)fp, max_mb);
            }
            if (summary_out) {
                snprintf(item, sizeof(item), "%d:OVER(%d->%d,%lluM)", pid_i, (int)cur, (int)after, (unsigned long long)fp);
                append_summary_item(summary_out, summary_cap, &sum_off, item);
            }
            continue;
        }

        if (set_priority_band(pid, target_band, 0) == 0) {
            int32_t after = target_band;
            (void)read_priority(pid, &after);
            if (!quiet) {
                printf("OK pid=%d before=%d after=%d fp=%llu\n",
                       pid_i, (int)cur, (int)after, (unsigned long long)fp);
            }
            if (summary_out) {
                snprintf(item, sizeof(item), "%d:%d->%d(%lluM)", pid_i, (int)cur, (int)after, (unsigned long long)fp);
                append_summary_item(summary_out, summary_cap, &sum_off, item);
            }
        } else {
            if (!quiet) printf("ERR_SET pid=%d before=%d errno=%d\n", pid_i, (int)cur, errno);
            if (summary_out) {
                snprintf(item, sizeof(item), "%d:SET_ERR(%d)", pid_i, errno);
                append_summary_item(summary_out, summary_cap, &sum_off, item);
            }
        }
    }
}

static int bg_guard_should_continue(const char *epoch_file, unsigned long expected_epoch, pid_t host_pid) {
    if (host_pid > 0 && kill(host_pid, 0) != 0 && errno == ESRCH) {
        return 0;
    }
    unsigned long disk_epoch = 0;
    if (read_epoch_file(epoch_file, &disk_epoch) == 0 && disk_epoch != expected_epoch) {
        return 0;
    }
    return 1;
}

static int sleep_interruptible_seconds(int seconds, const char *epoch_file,
                                       unsigned long expected_epoch, pid_t host_pid) {
    for (int s = 0; s < seconds; s++) {
        if (!bg_guard_should_continue(epoch_file, expected_epoch, host_pid)) {
            return 0;
        }
        struct timespec req;
        req.tv_sec = 1;
        req.tv_nsec = 0;
        while (nanosleep(&req, &req) != 0 && errno == EINTR) {
            if (!bg_guard_should_continue(epoch_file, expected_epoch, host_pid)) {
                return 0;
            }
        }
    }
    return bg_guard_should_continue(epoch_file, expected_epoch, host_pid);
}

static void clamp_policy_params(int *band_io, int *max_mb_io) {
    if (*band_io < JB_BAND_BACKGROUND) *band_io = JB_BAND_BACKGROUND;
    if (*band_io > JB_BAND_MAX_PROTECT) *band_io = JB_BAND_MAX_PROTECT;
    if (*max_mb_io < 100) *max_mb_io = 100;
    if (*max_mb_io > 1500) *max_mb_io = 1500;
}

#define JB_MAX_TRIM_PIDS 32

typedef struct {
    pid_t            pid;
    jb_target_kind_t kind;
    uint64_t         before_mb;
} jb_trim_entry_t;

static int run_memory_trim(int is_deep, int pid_argc, char *pid_argv[]) {
    jb_trim_entry_t entries[JB_MAX_TRIM_PIDS];
    int entry_count = 0;

    for (int i = 0; i < pid_argc && entry_count < JB_MAX_TRIM_PIDS; i++) {
        pid_t pid = 0;
        int unused_band = 85;
        if (parse_pid_spec(pid_argv[i], 85, &pid, &unused_band) != 0) continue;

        int dup = 0;
        for (int k = 0; k < entry_count; k++) {
            if (entries[k].pid == pid) {
                dup = 1;
                break;
            }
        }
        if (dup) continue;

        char path[PROC_PIDPATHINFO_MAXSIZE] = {0};
        if (proc_pidpath((int)pid, path, sizeof(path)) <= 0) {
            printf("GONE pid=%d\n", (int)pid);
            continue;
        }
        jb_target_kind_t kind = classify_allowed_path(path);
        if (kind == JB_TARGET_INVALID) {
            printf("SKIP_PATH pid=%d\n", (int)pid);
            continue;
        }
        entries[entry_count].pid = pid;
        entries[entry_count].kind = kind;
        entries[entry_count].before_mb = read_phys_footprint_mb(pid);
        entry_count++;
    }

    const char *notif_name = is_deep ? "org.WebKit.lowMemory" : "org.WebKit.memoryWarning";
    uint32_t nrc = JB_NOTIFY_POST(notif_name);
    if (nrc != 0) {
        printf("ERR_NOTIFY code=%u\n", (unsigned)nrc);
        return 3;
    }

    if (entry_count > 0) {
        struct timespec req;
        req.tv_sec = 0;
#ifdef JB_TEST_BUILD
        req.tv_nsec = 10L * 1000L * 1000L;
#else
        req.tv_nsec = 300L * 1000L * 1000L;
#endif
        while (nanosleep(&req, &req) != 0 && errno == EINTR) {}
    }

    uint64_t total_before = 0;
    uint64_t total_after = 0;
    int alive_count = 0;

    for (int i = 0; i < entry_count; i++) {
        pid_t pid = entries[i].pid;
        int pid_i = (int)pid;
        char path[PROC_PIDPATHINFO_MAXSIZE] = {0};
        if (proc_pidpath(pid_i, path, sizeof(path)) <= 0) {
            printf("GONE pid=%d\n", pid_i);
            continue;
        }
        if (classify_allowed_path(path) == JB_TARGET_INVALID) {
            continue;
        }
        int32_t cur = -1;
        (void)read_priority(pid, &cur);
        uint64_t after_mb = read_phys_footprint_mb(pid);
        total_before += entries[i].before_mb;
        total_after += after_mb;
        alive_count++;
        printf("STAT pid=%d kind=%d cur=%d before=%llu fp=%llu\n",
               pid_i,
               (int)entries[i].kind,
               (int)cur,
               (unsigned long long)entries[i].before_mb,
               (unsigned long long)after_mb);
    }

    uint64_t saved = (total_before > total_after) ? (total_before - total_after) : 0;
    printf("TRIM_SUM mode=%s before=%llu after=%llu saved=%llu count=%d\n",
           is_deep ? "deep" : "gentle",
           (unsigned long long)total_before,
           (unsigned long long)total_after,
           (unsigned long long)saved,
           alive_count);
    return 0;
}

static int is_allowed_safari_stage_dir(const char *dir) {
    if (!dir || dir[0] == '\0' || strlen(dir) >= 768) return 0;
    if (strstr(dir, "..") != NULL) return 0;
    if (has_prefix(dir, "/var/mobile/Library/JetBrowser/") ||
        has_prefix(dir, "/private/var/mobile/Library/JetBrowser/") ||
        has_prefix(dir, "/var/mobile/Containers/Data/Application/") ||
        has_prefix(dir, "/private/var/mobile/Containers/Data/Application/") ||
        has_prefix(dir, "/private/var/tmp/") ||
        has_prefix(dir, "/var/tmp/")) {
        return 1;
    }
#ifdef JB_TEST_BUILD
    if (has_prefix(dir, "/tmp/")) return 1;
#endif
    return 0;
}

static int copy_single_file_readonly(const char *src_path, const char *dst_path,
                                     uid_t owner_uid, gid_t owner_gid, uint64_t *bytes_out) {
    int in_fd = open(src_path, O_RDONLY);
    if (in_fd < 0) return -1;

    (void)unlink(dst_path);
    int out_fd = open(dst_path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (out_fd < 0) {
        int saved = errno;
        close(in_fd);
        errno = saved;
        return -1;
    }

    char buf[32768];
    uint64_t total = 0;
    int copy_err = 0;
    for (;;) {
        ssize_t nr = read(in_fd, buf, sizeof(buf));
        if (nr > 0) {
            ssize_t off = 0;
            while (off < nr) {
                ssize_t nw = write(out_fd, buf + off, (size_t)(nr - off));
                if (nw > 0) {
                    off += nw;
                } else if (nw < 0 && errno == EINTR) {
                    continue;
                } else {
                    copy_err = errno ? errno : EIO;
                    break;
                }
            }
            if (copy_err != 0) break;
            total += (uint64_t)nr;
        } else if (nr == 0) {
            break;
        } else if (errno == EINTR) {
            continue;
        } else {
            copy_err = errno ? errno : EIO;
            break;
        }
    }

    (void)fchmod(out_fd, 0644);
    if (fchown(out_fd, owner_uid, owner_gid) != 0) {
        // Ignore chown error in non-root unit test environments
    }
    close(out_fd);
    close(in_fd);

    if (copy_err != 0) {
        (void)unlink(dst_path);
        errno = copy_err;
        return -1;
    }
    if (bytes_out) *bytes_out = total;
    return 0;
}

static int run_copy_safari_db(const char *dest_dir) {
    if (!is_allowed_safari_stage_dir(dest_dir)) {
        printf("ERR invalid_dest_dir\n");
        return 4;
    }
    struct stat dir_st;
    memset(&dir_st, 0, sizeof(dir_st));
    if (stat(dest_dir, &dir_st) != 0 || !S_ISDIR(dir_st.st_mode)) {
        printf("ERR missing_dest_dir errno=%d\n", errno);
        return 4;
    }

    const char *candidates[4];
    int cand_count = 0;
#ifdef JB_TEST_BUILD
    const char *test_override = getenv("JB_TEST_SAFARI_DB");
    if (test_override && test_override[0] != '\0') {
        candidates[cand_count++] = test_override;
    }
#endif
    candidates[cand_count++] = "/private/var/mobile/Library/Safari/Bookmarks.db";
    candidates[cand_count++] = "/var/mobile/Library/Safari/Bookmarks.db";

    char dst_main[1024];
    snprintf(dst_main, sizeof(dst_main), "%s/Bookmarks.db", dest_dir);

    int last_err = ENOENT;
    for (int i = 0; i < cand_count; i++) {
        uint64_t main_bytes = 0;
        if (copy_single_file_readonly(candidates[i], dst_main, dir_st.st_uid, dir_st.st_gid, &main_bytes) == 0 &&
            main_bytes > 0) {
            const char *suffixes[2] = { "-wal", "-shm" };
            for (int s = 0; s < 2; s++) {
                char src_aux[1024];
                char dst_aux[1024];
                snprintf(src_aux, sizeof(src_aux), "%s%s", candidates[i], suffixes[s]);
                snprintf(dst_aux, sizeof(dst_aux), "%s/Bookmarks.db%s", dest_dir, suffixes[s]);
                (void)copy_single_file_readonly(src_aux, dst_aux, dir_st.st_uid, dir_st.st_gid, NULL);
            }
            printf("OK src=%s bytes=%llu\n", candidates[i], (unsigned long long)main_bytes);
            return 0;
        }
        if (errno != 0) last_err = errno;
    }

    printf("ERR open_safari_db errno=%d\n", last_err);
    return 4;
}

static void stage_single_ldm_db(const char *src_db, const char *dest_dir,
                                uid_t uid, gid_t gid, int *idx_io) {
    struct stat st;
    if (!src_db || !dest_dir || !idx_io || *idx_io >= 24) return;
    if (stat(src_db, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0) return;

    int cur = *idx_io;
    char dst_main[1024];
    snprintf(dst_main, sizeof(dst_main), "%s/ldm_%d.db", dest_dir, cur);
    uint64_t copied = 0;
    if (copy_single_file_readonly(src_db, dst_main, uid, gid, &copied) == 0 && copied > 0) {
        const char *suffixes[2] = { "-wal", "-shm" };
        for (int s = 0; s < 2; s++) {
            char src_aux[1024];
            char dst_aux[1024];
            snprintf(src_aux, sizeof(src_aux), "%s%s", src_db, suffixes[s]);
            snprintf(dst_aux, sizeof(dst_aux), "%s/ldm_%d.db%s", dest_dir, cur, suffixes[s]);
            (void)copy_single_file_readonly(src_aux, dst_aux, uid, gid, NULL);
        }
        *idx_io = cur + 1;
    }
}

static int run_stage_safari_ldm(const char *dest_dir) {
    if (!is_allowed_safari_stage_dir(dest_dir)) {
        printf("ERR invalid_dest_dir\n");
        return 4;
    }
    struct stat dir_st;
    memset(&dir_st, 0, sizeof(dir_st));
    if (stat(dest_dir, &dir_st) != 0 || !S_ISDIR(dir_st.st_mode)) {
        printf("ERR missing_dest_dir errno=%d\n", errno);
        return 4;
    }

    int count = 0;
    const char *roots[3] = {
        "/var/mobile/Containers/Shared/AppGroup",
        "/var/mobile/Containers/Shared/SystemGroup",
        "/var/mobile/Containers/Data/Application"
    };
    for (int r = 0; r < 3 && count < 24; r++) {
        DIR *dp = opendir(roots[r]);
        if (!dp) continue;
        struct dirent *de;
        while ((de = readdir(dp)) != NULL && count < 24) {
            if (de->d_name[0] == '.') continue;
            char cand[1024];
            snprintf(cand, sizeof(cand), "%s/%s/Library/Safari/PerSitePreferences.db", roots[r], de->d_name);
            stage_single_ldm_db(cand, dest_dir, dir_st.st_uid, dir_st.st_gid, &count);
        }
        closedir(dp);
    }

    stage_single_ldm_db("/private/var/mobile/Library/Safari/PerSitePreferences.db",
                        dest_dir, dir_st.st_uid, dir_st.st_gid, &count);
    if (count == 0) {
        stage_single_ldm_db("/var/mobile/Library/Safari/PerSitePreferences.db",
                            dest_dir, dir_st.st_uid, dir_st.st_gid, &count);
    }

    printf("OK count=%d\n", count);
    return 0;
}

static int is_valid_ldm_db_hint(const char *p) {
    if (!p || p[0] == '\0' || strlen(p) >= 900) return 0;
    if (strstr(p, "..") != NULL) return 0;
    if (!has_prefix(p, "/var/mobile/") && !has_prefix(p, "/private/var/mobile/")) return 0;
    return has_suffix(p, "/Library/Safari/PerSitePreferences.db");
}

static void add_unique_db_path(char paths[][1024], int *count_io, const char *cand) {
    if (!paths || !count_io || !cand || cand[0] == '\0' || *count_io >= 24) return;
    if (strlen(cand) >= 1024) return;
    for (int i = 0; i < *count_io; i++) {
        if (strcmp(paths[i], cand) == 0) return;
    }
    snprintf(paths[*count_io], 1024, "%s", cand);
    (*count_io)++;
}

static void fix_mobile_owner(const char *path) {
    if (!path || path[0] == '\0') return;
    (void)chown(path, 501, 501);
    (void)chmod(path, 0644);
}

static void ensure_mobile_dir_recursive(const char *dir) {
    if (!dir || dir[0] != '/' || strlen(dir) >= 960) return;
    char buf[1024];
    snprintf(buf, sizeof(buf), "%s", dir);
    for (char *p = buf + 1; *p; p++) {
        if (*p == '/') {
            *p = '\0';
            if (mkdir(buf, 0755) == 0) {
                (void)chown(buf, 501, 501);
                (void)chmod(buf, 0755);
            }
            *p = '/';
        }
    }
    if (mkdir(buf, 0755) == 0) {
        (void)chown(buf, 501, 501);
        (void)chmod(buf, 0755);
    }
}

static int ldm_sqlite_table_exists(sqlite3 *db, const char *table_name) {
    const char *sql = "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1;";
    sqlite3_stmt *stmt = NULL;
    int exists = 0;
    if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK) {
        sqlite3_bind_text(stmt, 1, table_name, -1, SQLITE_STATIC);
        if (sqlite3_step(stmt) == SQLITE_ROW) {
            exists = 1;
        }
    }
    if (stmt) sqlite3_finalize(stmt);
    return exists;
}

static int ldm_table_has_column(sqlite3 *db, const char *table_name, const char *col_name) {
    char sql[256];
    snprintf(sql, sizeof(sql), "PRAGMA table_info(%s);", table_name);
    sqlite3_stmt *stmt = NULL;
    int found = 0;
    if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK) {
        while (sqlite3_step(stmt) == SQLITE_ROW) {
            const unsigned char *name = sqlite3_column_text(stmt, 1);
            if (name && strcasecmp((const char *)name, col_name) == 0) {
                found = 1;
                break;
            }
        }
    }
    if (stmt) sqlite3_finalize(stmt);
    return found;
}

static int apply_ldm_to_single_db(const char *db_path, const char *clean_domain,
                                  int whitelisted, const char *utc_ts) {
    char dir_buf[1024];
    snprintf(dir_buf, sizeof(dir_buf), "%s", db_path);
    char *slash = strrchr(dir_buf, '/');
    if (slash) {
        *slash = '\0';
        ensure_mobile_dir_recursive(dir_buf);
    }

    sqlite3 *db = NULL;
    int rc = sqlite3_open_v2(db_path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, NULL);
    if (rc != SQLITE_OK || !db) {
        if (db) sqlite3_close(db);
        return 0;
    }
    sqlite3_busy_timeout(db, 2000);

    if (!ldm_sqlite_table_exists(db, "preference_values")) {
        const char *init_sql =
            "CREATE TABLE IF NOT EXISTS default_preferences (id INTEGER PRIMARY KEY AUTOINCREMENT, preference TEXT NOT NULL UNIQUE, default_value NUMERIC, sync_data BLOB NULL);"
            "CREATE TABLE IF NOT EXISTS preference_values (id INTEGER PRIMARY KEY AUTOINCREMENT, domain TEXT NOT NULL, preference TEXT NOT NULL, preference_value NUMERIC, timestamp TEXT NULL, sync_data BLOB NULL, record_name TEXT NULL, UNIQUE(domain, preference));"
            "CREATE TABLE IF NOT EXISTS deleted_cloudkit_records (record_name TEXT NOT NULL UNIQUE, sync_data BLOB);"
            "PRAGMA user_version = 5;";
        (void)sqlite3_exec(db, init_sql, NULL, NULL, NULL);
    }

    int ok = 1;
    if (!whitelisted) {
        const char *del_sql =
            "DELETE FROM preference_values WHERE (LOWER(domain) = LOWER(?) OR LOWER(domain) = LOWER('www.' || ?)) AND "
            "(preference LIKE '%Lockdown%' OR preference LIKE '%CaptivePortal%');";
        sqlite3_stmt *dstmt = NULL;
        if (sqlite3_prepare_v2(db, del_sql, -1, &dstmt, NULL) == SQLITE_OK) {
            sqlite3_bind_text(dstmt, 1, clean_domain, -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(dstmt, 2, clean_domain, -1, SQLITE_TRANSIENT);
            if (sqlite3_step(dstmt) != SQLITE_DONE) {
                ok = 0;
            }
        } else {
            ok = 0;
        }
        if (dstmt) sqlite3_finalize(dstmt);
    } else {
        const char *clean_dup_sql =
            "DELETE FROM preference_values WHERE LOWER(domain) = LOWER(?) AND domain != ? AND "
            "(preference LIKE '%Lockdown%' OR preference LIKE '%CaptivePortal%');";
        sqlite3_stmt *cstmt = NULL;
        if (sqlite3_prepare_v2(db, clean_dup_sql, -1, &cstmt, NULL) == SQLITE_OK) {
            sqlite3_bind_text(cstmt, 1, clean_domain, -1, SQLITE_TRANSIENT);
            sqlite3_bind_text(cstmt, 2, clean_domain, -1, SQLITE_TRANSIENT);
            (void)sqlite3_step(cstmt);
        }
        if (cstmt) sqlite3_finalize(cstmt);

        int has_ts = ldm_table_has_column(db, "preference_values", "timestamp");
        const char *upsert_sql = has_ts
            ? "INSERT INTO preference_values (domain, preference, preference_value, timestamp) VALUES (?, 'PerSitePreferencesLockdownMode', 0, ?) "
              "ON CONFLICT(domain, preference) DO UPDATE SET domain = excluded.domain, preference_value = 0, timestamp = excluded.timestamp;"
            : "INSERT INTO preference_values (domain, preference, preference_value) VALUES (?, 'PerSitePreferencesLockdownMode', 0) "
              "ON CONFLICT(domain, preference) DO UPDATE SET domain = excluded.domain, preference_value = 0;";
        sqlite3_stmt *istmt = NULL;
        if (sqlite3_prepare_v2(db, upsert_sql, -1, &istmt, NULL) == SQLITE_OK) {
            sqlite3_bind_text(istmt, 1, clean_domain, -1, SQLITE_TRANSIENT);
            if (has_ts) {
                sqlite3_bind_text(istmt, 2, utc_ts, -1, SQLITE_TRANSIENT);
            }
            if (sqlite3_step(istmt) != SQLITE_DONE) {
                ok = 0;
            }
        } else {
            ok = 0;
        }
        if (istmt) sqlite3_finalize(istmt);
    }

    (void)sqlite3_exec(db, "PRAGMA wal_checkpoint(PASSIVE);", NULL, NULL, NULL);
    sqlite3_close(db);

    fix_mobile_owner(db_path);
    char aux[1040];
    snprintf(aux, sizeof(aux), "%s-wal", db_path);
    fix_mobile_owner(aux);
    snprintf(aux, sizeof(aux), "%s-shm", db_path);
    fix_mobile_owner(aux);
    return ok;
}

static int run_set_safari_ldm(const char *raw_domain, const char *mode_str, const char *db_hint) {
    if (!raw_domain || !mode_str) {
        printf("ERR invalid_args\n");
        return 1;
    }

    char clean[260];
    size_t out_len = 0;
    const char *src = raw_domain;
    while (*src == '.') src++;
    for (; *src != '\0' && out_len < 252; src++) {
        unsigned char ch = (unsigned char)*src;
        if (ch <= 0x20 || ch == '/' || ch == '\\') {
            printf("ERR invalid_domain\n");
            return 1;
        }
        clean[out_len++] = (char)tolower(ch);
    }
    clean[out_len] = '\0';
    if (out_len == 0 || *src != '\0' || strstr(clean, "..") != NULL || strchr(clean, '.') == NULL) {
        printf("ERR invalid_domain\n");
        return 1;
    }

    int whitelisted = (strcmp(mode_str, "1") == 0) ? 1 : 0;

    char db_paths[24][1024];
    int db_count = 0;

    const char *roots[3] = {
        "/var/mobile/Containers/Shared/AppGroup",
        "/var/mobile/Containers/Shared/SystemGroup",
        "/var/mobile/Containers/Data/Application"
    };
    for (int r = 0; r < 3 && db_count < 24; r++) {
        DIR *dp = opendir(roots[r]);
        if (!dp) continue;
        struct dirent *de;
        while ((de = readdir(dp)) != NULL && db_count < 24) {
            if (de->d_name[0] == '.') continue;
            char cand[1024];
            snprintf(cand, sizeof(cand), "%s/%s/Library/Safari/PerSitePreferences.db", roots[r], de->d_name);
            struct stat st;
            if (stat(cand, &st) == 0 && S_ISREG(st.st_mode)) {
                add_unique_db_path(db_paths, &db_count, cand);
            }
        }
        closedir(dp);
    }

    const char *shared_candidates[2] = {
        "/private/var/mobile/Library/Safari/PerSitePreferences.db",
        "/var/mobile/Library/Safari/PerSitePreferences.db"
    };
    for (int i = 0; i < 2; i++) {
        struct stat st;
        if (stat(shared_candidates[i], &st) == 0 && S_ISREG(st.st_mode)) {
            add_unique_db_path(db_paths, &db_count, shared_candidates[i]);
            break;
        }
    }

    if (db_hint && is_valid_ldm_db_hint(db_hint)) {
        struct stat st;
        if (stat(db_hint, &st) == 0 && S_ISREG(st.st_mode)) {
            add_unique_db_path(db_paths, &db_count, db_hint);
        }
    }

    if (db_count == 0 && whitelisted) {
        if (db_hint && is_valid_ldm_db_hint(db_hint)) {
            add_unique_db_path(db_paths, &db_count, db_hint);
        }
        add_unique_db_path(db_paths, &db_count, "/var/mobile/Library/Safari/PerSitePreferences.db");
    }

    time_t now = time(NULL);
    struct tm gmt;
    memset(&gmt, 0, sizeof(gmt));
    gmtime_r(&now, &gmt);
    char utc_ts[32] = {0};
    (void)strftime(utc_ts, sizeof(utc_ts), "%Y-%m-%d %H:%M:%S", &gmt);

    int updated = 0;
    for (int i = 0; i < db_count; i++) {
        if (apply_ldm_to_single_db(db_paths[i], clean, whitelisted, utc_ts)) {
            updated++;
        }
    }

    printf("OK updated=%d\n", updated);
    return (updated > 0 || !whitelisted) ? 0 : 1;
}

static int run_reap_webcontent(int count, char **specs) {
    int killed = 0;
    uint64_t freed_mb = 0;
    for (int i = 0; i < count; i++) {
        pid_t pid = 0;
        int unused_band = 85;
        if (parse_pid_spec(specs[i], 85, &pid, &unused_band) != 0 || pid <= 1) continue;
        char path[PROC_PIDPATHINFO_MAXSIZE] = {0};
        if (proc_pidpath((int)pid, path, sizeof(path)) <= 0) continue;
        if (classify_allowed_path(path) != JB_TARGET_WEBCONTENT) continue;
        uint64_t fp = read_phys_footprint_mb(pid);
        if (kill(pid, SIGKILL) == 0) {
            killed++;
            freed_mb += fp;
        }
    }
    printf("REAP_SUM killed=%d freed_mb=%llu\n", killed, (unsigned long long)freed_mb);
    return 0;
}

int main(int argc, char *argv[]) {
    if (argc >= 2 && strcmp(argv[1], "--probe") == 0) {
        return (JB_GETEUID() == 0) ? 0 : 2;
    }

    if (JB_GETEUID() != 0) {
        fprintf(stderr, "ERR not_root euid=%u\n", (unsigned)JB_GETEUID());
        return 2;
    }

    if (argc == 3 && strcmp(argv[1], "--copy-safari-db") == 0) {
        return run_copy_safari_db(argv[2]);
    }

    if (argc == 3 && strcmp(argv[1], "--stage-safari-ldm") == 0) {
        return run_stage_safari_ldm(argv[2]);
    }

    if ((argc == 4 || argc == 5) && strcmp(argv[1], "--set-safari-ldm") == 0) {
        return run_set_safari_ldm(argv[2], argv[3], (argc == 5) ? argv[4] : NULL);
    }

    if (argc >= 3 && strcmp(argv[1], "--reap-webcontent") == 0) {
        return run_reap_webcontent(argc - 2, &argv[2]);
    }

    if (argc >= 3 && strcmp(argv[1], "--query") == 0) {
        for (int i = 2; i < argc; i++) {
            pid_t pid = 0;
            int unused_band = 85;
            if (parse_pid_spec(argv[i], 85, &pid, &unused_band) != 0) continue;
            int pid_i = (int)pid;
            char path[PROC_PIDPATHINFO_MAXSIZE] = {0};
            if (proc_pidpath((int)pid, path, sizeof(path)) <= 0) {
                printf("GONE pid=%d\n", pid_i);
                continue;
            }
            jb_target_kind_t kind = classify_allowed_path(path);
            if (kind == JB_TARGET_INVALID) {
                printf("SKIP_PATH pid=%d\n", pid_i);
                continue;
            }
            int32_t cur = -1;
            (void)read_priority(pid, &cur);
            uint64_t fp = read_phys_footprint_mb(pid);
            printf("STAT pid=%d kind=%d cur=%d fp=%llu\n",
                   pid_i, (int)kind, (int)cur, (unsigned long long)fp);
        }
        return 0;
    }

    if (argc >= 3 && strcmp(argv[1], "--trim") == 0) {
        int is_deep = -1;
        if (strcmp(argv[2], "gentle") == 0) {
            is_deep = 0;
        } else if (strcmp(argv[2], "deep") == 0) {
            is_deep = 1;
        } else {
            fprintf(stderr, "ERR invalid_trim_mode mode=%s\n", argv[2]);
            return 1;
        }
        return run_memory_trim(is_deep, argc - 3, &argv[3]);
    }

    if (argc >= 5 && strcmp(argv[1], "--apply") == 0) {
        int band = 85;
        int max_mb = 450;
        if (parse_positive_int(argv[2], &band) != 0) band = 85;
        if (parse_positive_int(argv[3], &max_mb) != 0) max_mb = 450;
        clamp_policy_params(&band, &max_mb);

        apply_protection_batch(band, max_mb, argc - 4, &argv[4], 0, NULL, 0);
        return 0;
    }

    if (argc >= 9 && strcmp(argv[1], "--bg-guard") == 0) {
        int band = 85;
        int max_mb = 450;
        if (parse_positive_int(argv[2], &band) != 0) band = 85;
        if (parse_positive_int(argv[3], &max_mb) != 0) max_mb = 450;
        clamp_policy_params(&band, &max_mb);

        const char *epoch_file = argv[4];
        unsigned long expected_epoch = 0;
        if (parse_ulong_str(argv[5], &expected_epoch) != 0) return 1;

        int host_pid_i = 0;
        if (parse_positive_int(argv[6], &host_pid_i) != 0) return 1;
        pid_t host_pid = (pid_t)host_pid_i;
        const char *log_path = argv[7];

        // Keep this tiny ~400KB guard alive across the 55s transition waves without setting sticky 40 floor
        (void)set_priority_band(getpid(), band, 0);

#ifdef JB_TEST_BUILD
        const int wave_delays[] = { 0, 1, 1 };
#else
        const int wave_delays[] = { 0, 2, 4, 8, 12, 12, 17 };
#endif
        int num_waves = (int)(sizeof(wave_delays) / sizeof(wave_delays[0]));
        int completed_waves = 0;
        for (int w = 0; w < num_waves; w++) {
            if (wave_delays[w] > 0) {
                if (!sleep_interruptible_seconds(wave_delays[w], epoch_file, expected_epoch, host_pid)) {
                    break;
                }
            } else if (!bg_guard_should_continue(epoch_file, expected_epoch, host_pid)) {
                break;
            }
            char sum[420];
            apply_protection_batch(band, max_mb, argc - 8, &argv[8], 1, sum, sizeof(sum));
            completed_waves = w + 1;
            if (is_allowed_log_path(log_path)) {
                char msg[512];
                snprintf(msg, sizeof(msg), "wave=%d/%d ep=%lu [%s]", w + 1, num_waves, expected_epoch, sum);
                append_guard_log_line(log_path, msg);
            }
        }
        if (is_allowed_log_path(log_path)) {
            char end_msg[128];
            snprintf(end_msg, sizeof(end_msg), "exit waves=%d/%d ep=%lu (%s)",
                     completed_waves, num_waves, expected_epoch,
                     (completed_waves == num_waves ? "completed" : "cancelled_by_fg_or_exit"));
            append_guard_log_line(log_path, end_msg);
        }
        return 0;
    }

    if (argc >= 3 && strcmp(argv[1], "--release") == 0) {
        for (int i = 2; i < argc; i++) {
            pid_t pid = 0;
            int unused_band = 0;
            if (parse_pid_spec(argv[i], 0, &pid, &unused_band) != 0) continue;

            char path[PROC_PIDPATHINFO_MAXSIZE] = {0};
            if (proc_pidpath((int)pid, path, sizeof(path)) <= 0) {
                printf("GONE pid=%d\n", (int)pid);
                continue;
            }
            if (classify_allowed_path(path) == JB_TARGET_INVALID) {
                printf("SKIP_PATH pid=%d\n", (int)pid);
                continue;
            }

            set_elevated_inactive_floor(pid, 0);

            int32_t cur = -1;
            if (read_priority(pid, &cur) != 0) {
                printf("RELEASED_FLOOR_ONLY pid=%d errno=%d\n", (int)pid, errno);
                continue;
            }
            if (cur >= JB_BAND_FOREGROUND) {
                printf("RELEASED_FLOOR_FG pid=%d cur=%d\n", (int)pid, (int)cur);
                continue;
            }

            (void)set_priority_band(pid, 0, 0);
            int32_t after = -1;
            if (read_priority(pid, &after) == 0) {
                printf("RELEASED pid=%d before=%d after=%d\n", (int)pid, (int)cur, (int)after);
            } else {
                printf("RELEASED pid=%d before=%d\n", (int)pid, (int)cur);
            }
        }
        return 0;
    }

    fprintf(stderr,
            "Usage: jetbrowserctl --probe | --copy-safari-db <dest_dir> | "
            "--query <pids...> | --trim <gentle|deep> [pids...] | "
            "--apply <band> <max_mb> <pids...> | --release <pids...> | "
            "--bg-guard <band> <max_mb> <epoch_file> <epoch> <host_pid> <log_file|-> <pids...>\n");
    return 1;
}
