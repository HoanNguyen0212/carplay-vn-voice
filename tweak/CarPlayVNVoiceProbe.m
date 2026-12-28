#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <notify.h>
#import <pthread.h>
#import <substrate.h>
#import <sys/stat.h>
#import <time.h>
#import <unistd.h>
#import <stdlib.h>
#import <string.h>

#include <math.h>
#include "../core/cpvn_ytm_ipc.h"

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

#define CPVN_VERSION "0.5.2"
#define CPVN_CARPLAY_BTN_STEERING 5
#define CPVN_CARPLAY_BTN_LONGPRESS 6

#define CPVN_PROBE_MAX_LOG_BYTES (128u * 1024u)
#define CPVN_PROBE_LOG_JB "/var/jb/tmp/carplay-vn-voice-probe.log"
#define CPVN_PROBE_LOG_TMP "/tmp/carplay-vn-voice-probe.log"

#define CPVN_PREFS_PATH "/var/jb/var/mobile/Library/Preferences/com.hoan.carplayvnvoice.plist"
#define CPVN_OPENURL_PATH "/var/jb/tmp/carplay-vn-voice-openurl.txt"
#define CPVN_CARPLAY_OPENURL_PATH "/var/jb/tmp/carplay-vn-voice-carplay-openurl.txt"
#define CPVN_HUD_PATH "/var/jb/tmp/carplay-vn-voice-hud.json"
#define CPVN_CARPLAY_FOCUS_PATH "/var/jb/tmp/carplay-vn-voice-carplay-focus.txt"
#define CPVN_CARPLAY_OPENAPP_PATH "/var/jb/tmp/carplay-vn-voice-carplay-openapp.txt"
#define CPVN_CARPLAY_GOHOME_PATH "/var/jb/tmp/carplay-vn-voice-carplay-gohome.txt"
#define CPVN_CARPLAY_GODASHBOARD_PATH "/var/jb/tmp/carplay-vn-voice-carplay-godashboard.txt"
#define CPVN_CARPLAY_APPS_DUMP_PATH "/var/jb/tmp/carplay-vn-voice-carplay-apps.json"
#define CPVN_BUBBLE_POS_PREFS_PATH "/var/jb/var/mobile/Library/Preferences/com.hoan.carplayvnvoice.bubble.json"
#define CPVN_BUBBLE_POS_TMP_PATH "/var/jb/tmp/carplay-vn-voice-bubble-pos.json"
#define CPVN_OPENURL_MAX_BYTES 2048u
#define CPVN_HUD_MAX_BYTES 4096u
#define CPVN_FOCUS_MAX_BYTES 512u
#define CPVN_OPENAPP_MAX_BYTES 512u
#define CPVN_GOHOME_MAX_BYTES 128u
#define CPVN_GODASHBOARD_MAX_BYTES 128u
#define CPVN_BUBBLE_POS_MAX_BYTES 256u

#define CPVN_NOTIFY_TRIGGER "com.hoan.carplayvnvoice.trigger"
#define CPVN_NOTIFY_CANCEL "com.hoan.carplayvnvoice.cancel"
#define CPVN_NOTIFY_TRIGGER_TS "com.hoan.carplayvnvoice.trigger.ts"
#define CPVN_NOTIFY_CARPLAY_INIT_TS "com.hoan.carplayvnvoice.carplay_init_ts"
#define CPVN_NOTIFY_OPENURL "com.hoan.carplayvnvoice.openurl"
#define CPVN_NOTIFY_CARPLAY_OPENURL "com.hoan.carplayvnvoice.carplay_openurl"
#define CPVN_NOTIFY_CARPLAY_OPENURL_ACK "com.hoan.carplayvnvoice.carplay_openurl.ack"
#define CPVN_NOTIFY_HUD "com.hoan.carplayvnvoice.hud"
#define CPVN_NOTIFY_CARPLAY_FOCUS "com.hoan.carplayvnvoice.carplay_focus"
#define CPVN_NOTIFY_CARPLAY_FOCUS_ACK "com.hoan.carplayvnvoice.carplay_focus.ack"
#define CPVN_NOTIFY_CARPLAY_OPENAPP "com.hoan.carplayvnvoice.carplay_openapp"
#define CPVN_NOTIFY_CARPLAY_OPENAPP_ACK "com.hoan.carplayvnvoice.carplay_openapp.ack"
#define CPVN_NOTIFY_CARPLAY_GOHOME "com.hoan.carplayvnvoice.carplay_gohome"
#define CPVN_NOTIFY_CARPLAY_GOHOME_ACK "com.hoan.carplayvnvoice.carplay_gohome.ack"
#define CPVN_NOTIFY_CARPLAY_GODASHBOARD "com.hoan.carplayvnvoice.carplay_godashboard"
#define CPVN_NOTIFY_CARPLAY_GODASHBOARD_ACK "com.hoan.carplayvnvoice.carplay_godashboard.ack"
#define CPVN_NOTIFY_CARPLAY_DUMP "com.hoan.carplayvnvoice.carplay_dump"
#define CPVN_NOTIFY_CARPLAY_DUMP_ACK "com.hoan.carplayvnvoice.carplay_dump.ack"

typedef struct {
    BOOL enabled;
    BOOL interceptShortPress;
    BOOL interceptLongPress;
    BOOL interceptCarPlayBtn5;
    BOOL interceptCarPlayBtn6;
    double debounceSec;
    double carPlayStartupGraceSec;
    BOOL hudEnabled;
    BOOL floatingBubbleEnabled;
    char ytmRouteMode[24];
    char ytmCarBridgeBundleID[128];
    char carBridgePortalBundleID[128];
    BOOL ytmOpenCarBridgePortal;
} cpvn_prefs_t;

static pthread_mutex_t gLogMutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t gPrefsMutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t gTriggerMutex = PTHREAD_MUTEX_INITIALIZER;

static char gLogPath[128] = CPVN_PROBE_LOG_TMP;
static NSString *gProcessName = @"unknown";
static BOOL gIsSpringBoard = NO;
static BOOL gIsCarPlayApp = NO;
static BOOL gIsYouTubeMusic = NO;
static int gOpenURLNotifyToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayOpenURLNotifyToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayOpenURLAckToken = NOTIFY_TOKEN_INVALID;
static int gHudNotifyToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayFocusNotifyToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayFocusAckToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayOpenAppNotifyToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayOpenAppAckToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayGoHomeNotifyToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayGoHomeAckToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayGoDashboardNotifyToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayGoDashboardAckToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayDumpNotifyToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayDumpAckToken = NOTIFY_TOKEN_INVALID;
static int gTriggerTsToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayInitTsToken = NOTIFY_TOKEN_INVALID;
static uint64_t gCarPlayInitUptimeMs = 0;

static BOOL gPrefsLoaded = NO;
static struct timespec gPrefsMtime = { 0, 0 };
static off_t gPrefsSize = -1;
static cpvn_prefs_t gCachedPrefs = {
    .enabled = YES,
    .interceptShortPress = NO,
    .interceptLongPress = YES,
    .interceptCarPlayBtn5 = NO,
    .interceptCarPlayBtn6 = YES,
    .debounceSec = 1.5,
    .carPlayStartupGraceSec = 5.0,
    .hudEnabled = YES,
    .floatingBubbleEnabled = YES,
    .ytmRouteMode = "carbridge",
    .ytmCarBridgeBundleID = "",
    .carBridgePortalBundleID = "",
    .ytmOpenCarBridgePortal = YES
};

static BOOL gHasTriggered = NO;
static double gLastTriggerSec = 0.0;

typedef CFStringRef (*cpvn_req_src_name_fn)(NSInteger);
static cpvn_req_src_name_fn gSASRequestSourceGetName = NULL;

static void cpvn_resolve_log_path(void) {
    if (access("/var/jb/tmp", W_OK) == 0) {
        strlcpy(gLogPath, CPVN_PROBE_LOG_JB, sizeof(gLogPath));
    } else {
        strlcpy(gLogPath, CPVN_PROBE_LOG_TMP, sizeof(gLogPath));
    }
}

static void cpvn_log(NSString *message) {
    if (!message) {
        return;
    }
    time_t now = time(NULL);
    struct tm tmBuf;
    char ts[32];
    gmtime_r(&now, &tmBuf);
    strftime(ts, sizeof(ts), "%Y-%m-%dT%H:%M:%SZ", &tmBuf);

    NSString *line = [NSString stringWithFormat:@"%s [%@] %@\n", ts, gProcessName ?: @"unknown", message];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    if (!data || data.length == 0) {
        return;
    }

    pthread_mutex_lock(&gLogMutex);
    struct stat st;
    BOOL truncate = NO;
    if (stat(gLogPath, &st) == 0 && (uint64_t)st.st_size + (uint64_t)data.length > CPVN_PROBE_MAX_LOG_BYTES) {
        truncate = YES;
    }
    int flags = O_WRONLY | O_CREAT | (truncate ? O_TRUNC : O_APPEND);
    int fd = open(gLogPath, flags, 0644);
    if (fd >= 0) {
        if (truncate) {
            const char *marker = "[carplay-vn-voice-probe] log truncated at 128KB cap\n";
            (void)write(fd, marker, strlen(marker));
        }
        (void)write(fd, data.bytes, data.length);
        close(fd);
    }
    pthread_mutex_unlock(&gLogMutex);
}

static void cpvn_copy_trimmed_cstr(id raw, char *dst, size_t dstSize) {
    if (!dst || dstSize == 0) {
        return;
    }
    dst[0] = '\0';
    if (![raw isKindOfClass:[NSString class]]) {
        return;
    }
    NSString *trimmed = [(NSString *)raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        return;
    }
    const char *utf8 = trimmed.UTF8String;
    if (utf8) {
        strlcpy(dst, utf8, dstSize);
    }
}

static cpvn_prefs_t cpvn_default_prefs(void) {
    cpvn_prefs_t p;
    memset(&p, 0, sizeof(p));
    p.enabled = YES;
    p.interceptShortPress = NO;
    p.interceptLongPress = YES;
    p.interceptCarPlayBtn5 = NO;
    p.interceptCarPlayBtn6 = YES;
    p.debounceSec = 1.5;
    p.carPlayStartupGraceSec = 5.0;
    p.hudEnabled = YES;
    p.floatingBubbleEnabled = YES;
    strlcpy(p.ytmRouteMode, "carbridge", sizeof(p.ytmRouteMode));
    p.ytmCarBridgeBundleID[0] = '\0';
    p.carBridgePortalBundleID[0] = '\0';
    p.ytmOpenCarBridgePortal = YES;
    return p;
}

static cpvn_prefs_t cpvn_load_prefs(void) {
    pthread_mutex_lock(&gPrefsMutex);
    struct stat st;
    if (stat(CPVN_PREFS_PATH, &st) != 0) {
        gCachedPrefs = cpvn_default_prefs();
        gPrefsLoaded = NO;
        gPrefsMtime.tv_sec = 0;
        gPrefsMtime.tv_nsec = 0;
        gPrefsSize = -1;
        cpvn_prefs_t out = gCachedPrefs;
        pthread_mutex_unlock(&gPrefsMutex);
        return out;
    }

    BOOL unchanged = gPrefsLoaded &&
                     gPrefsMtime.tv_sec == st.st_mtimespec.tv_sec &&
                     gPrefsMtime.tv_nsec == st.st_mtimespec.tv_nsec &&
                     gPrefsSize == st.st_size;
    if (!unchanged) {
        cpvn_prefs_t p = cpvn_default_prefs();
        NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:@CPVN_PREFS_PATH];
        if ([dict isKindOfClass:[NSDictionary class]]) {
            id vEnabled = dict[@"enabled"];
            if ([vEnabled respondsToSelector:@selector(boolValue)]) {
                p.enabled = [vEnabled boolValue];
            }
            id vShort = dict[@"intercept_short_press"];
            if ([vShort respondsToSelector:@selector(boolValue)]) {
                p.interceptShortPress = [vShort boolValue];
            }
            id vLong = dict[@"intercept_long_press"];
            if ([vLong respondsToSelector:@selector(boolValue)]) {
                p.interceptLongPress = [vLong boolValue];
            }
            id vBtn5 = dict[@"intercept_carplay_btn5"];
            if ([vBtn5 respondsToSelector:@selector(boolValue)]) {
                p.interceptCarPlayBtn5 = [vBtn5 boolValue];
            }
            id vBtn6 = dict[@"intercept_carplay_btn6"];
            if ([vBtn6 respondsToSelector:@selector(boolValue)]) {
                p.interceptCarPlayBtn6 = [vBtn6 boolValue];
            }
            id vDebounce = dict[@"debounce_sec"];
            if ([vDebounce respondsToSelector:@selector(doubleValue)]) {
                double d = [vDebounce doubleValue];
                if (d >= 0.1 && d <= 10.0) {
                    p.debounceSec = d;
                }
            }
            id vGrace = dict[@"carplay_startup_grace_sec"];
            if ([vGrace respondsToSelector:@selector(doubleValue)]) {
                double d = [vGrace doubleValue];
                if (d >= 0.0 && d <= 60.0) {
                    p.carPlayStartupGraceSec = d;
                }
            }
            id vHud = dict[@"hud_enabled"];
            if ([vHud respondsToSelector:@selector(boolValue)]) {
                p.hudEnabled = [vHud boolValue];
            }
            id vBubble = dict[@"floating_bubble_enabled"];
            if ([vBubble respondsToSelector:@selector(boolValue)]) {
                p.floatingBubbleEnabled = [vBubble boolValue];
            }
            id vRoute = dict[@"ytm_route_mode"];
            if ([vRoute isKindOfClass:[NSString class]]) {
                NSString *m = [[(NSString *)vRoute stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
                if ([m isEqualToString:@"carbridge"] || [m isEqualToString:@"phone_only"] || [m isEqualToString:@"carplay_native"]) {
                    strlcpy(p.ytmRouteMode, m.UTF8String, sizeof(p.ytmRouteMode));
                }
            }
            cpvn_copy_trimmed_cstr(dict[@"ytm_carbridge_bundle_id"], p.ytmCarBridgeBundleID, sizeof(p.ytmCarBridgeBundleID));
            cpvn_copy_trimmed_cstr(dict[@"carbridge_portal_bundle_id"], p.carBridgePortalBundleID, sizeof(p.carBridgePortalBundleID));
            id vOpenPortal = dict[@"ytm_open_carbridge_portal"];
            if ([vOpenPortal respondsToSelector:@selector(boolValue)]) {
                p.ytmOpenCarBridgePortal = [vOpenPortal boolValue];
            }
        }
        gCachedPrefs = p;
        gPrefsLoaded = YES;
        gPrefsMtime = st.st_mtimespec;
        gPrefsSize = st.st_size;
    }

    cpvn_prefs_t out = gCachedPrefs;
    pthread_mutex_unlock(&gPrefsMutex);
    return out;
}

static double cpvn_monotonic_sec(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
        return 0.0;
    }
    return (double)ts.tv_sec + ((double)ts.tv_nsec / 1e9);
}

static uint64_t cpvn_uptime_ms(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_UPTIME_RAW, &ts) != 0) {
        return 0;
    }
    return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)(ts.tv_nsec / 1000000L);
}

static void cpvn_record_carplay_init_ts(void) {
    uint64_t nowMs = cpvn_uptime_ms();
    pthread_mutex_lock(&gTriggerMutex);
    if (nowMs > 0) {
        gCarPlayInitUptimeMs = nowMs;
    }
    if (gCarPlayInitTsToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_CARPLAY_INIT_TS, &tok) == NOTIFY_STATUS_OK) {
            gCarPlayInitTsToken = tok;
        }
    }
    if (gCarPlayInitTsToken != NOTIFY_TOKEN_INVALID && nowMs > 0) {
        (void)notify_set_state(gCarPlayInitTsToken, nowMs);
    }
    pthread_mutex_unlock(&gTriggerMutex);
    cpvn_log([NSString stringWithFormat:@"CARPLAY_INIT_TS uptime_ms=%llu", (unsigned long long)nowMs]);
}

static BOOL cpvn_in_carplay_startup_grace(double graceSec) {
    if (graceSec <= 0.0) {
        return NO;
    }
    uint64_t nowMs = cpvn_uptime_ms();
    if (nowMs == 0) {
        return NO;
    }
    uint64_t graceMs = (uint64_t)(graceSec * 1000.0);
    uint64_t initMs = 0;
    pthread_mutex_lock(&gTriggerMutex);
    if (gIsCarPlayApp) {
        initMs = gCarPlayInitUptimeMs;
    }
    if (gCarPlayInitTsToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_CARPLAY_INIT_TS, &tok) == NOTIFY_STATUS_OK) {
            gCarPlayInitTsToken = tok;
        }
    }
    if (gCarPlayInitTsToken != NOTIFY_TOKEN_INVALID) {
        uint64_t stMs = 0;
        if (notify_get_state(gCarPlayInitTsToken, &stMs) == NOTIFY_STATUS_OK && stMs > 0) {
            if (initMs == 0 || stMs > initMs) {
                initMs = stMs;
            }
        }
    }
    pthread_mutex_unlock(&gTriggerMutex);
    if (initMs == 0 || nowMs < initMs) {
        return NO;
    }
    return (nowMs - initMs) < graceMs;
}

static BOOL cpvn_post_trigger_debounced(double debounceSec) {
    double now = cpvn_monotonic_sec();
    uint64_t nowMs = cpvn_uptime_ms();
    uint64_t debounceMs = (debounceSec > 0.0) ? (uint64_t)(debounceSec * 1000.0) : 0ULL;
    BOOL shouldPost = YES;
    BOOL crossProcChecked = NO;
    pthread_mutex_lock(&gTriggerMutex);
    if (gTriggerTsToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_TRIGGER_TS, &tok) == NOTIFY_STATUS_OK) {
            gTriggerTsToken = tok;
        }
    }
    if (gTriggerTsToken != NOTIFY_TOKEN_INVALID && nowMs > 0) {
        uint64_t prevMs = 0;
        if (notify_get_state(gTriggerTsToken, &prevMs) == NOTIFY_STATUS_OK) {
            crossProcChecked = YES;
            if (prevMs > 0 && nowMs >= prevMs && (nowMs - prevMs) < debounceMs) {
                shouldPost = NO;
            }
        }
    }
    if (shouldPost && gHasTriggered && now >= gLastTriggerSec && (now - gLastTriggerSec) < debounceSec) {
        shouldPost = NO;
    }
    (void)crossProcChecked;
    if (shouldPost) {
        gHasTriggered = YES;
        gLastTriggerSec = now;
        if (gTriggerTsToken != NOTIFY_TOKEN_INVALID && nowMs > 0) {
            (void)notify_set_state(gTriggerTsToken, nowMs);
        }
    }
    pthread_mutex_unlock(&gTriggerMutex);
    if (shouldPost) {
        notify_post(CPVN_NOTIFY_TRIGGER);
    }
    return shouldPost;
}

static NSString *cpvn_source_name(NSInteger src) {
    if (!gSASRequestSourceGetName) {
        return @"n/a";
    }
    @try {
        CFStringRef ref = gSASRequestSourceGetName(src);
        if (ref) {
            return (__bridge NSString *)ref;
        }
    } @catch (NSException *ex) {
        (void)ex;
    }
    return @"err";
}

static BOOL cpvn_query_bool_getter(id target, NSString *selName, BOOL *outVal) {
    if (!target || !selName) {
        return NO;
    }
    SEL sel = NSSelectorFromString(selName);
    if (!sel || ![target respondsToSelector:sel]) {
        return NO;
    }
    Method m = class_getInstanceMethod(object_getClass(target), sel);
    if (!m) {
        return NO;
    }
    char *ret = method_copyReturnType(m);
    if (!ret) {
        return NO;
    }
    char code = ret[0];
    free(ret);
    if (code != 'B' && code != 'c') {
        return NO;
    }
    @try {
        BOOL val = ((BOOL (*)(id, SEL))objc_msgSend)(target, sel);
        if (outVal) {
            *outVal = val;
        }
        return YES;
    } @catch (NSException *ex) {
        (void)ex;
        return NO;
    }
}

static BOOL cpvn_query_int_getter(id target, NSString *selName, long *outVal) {
    if (!target || !selName) {
        return NO;
    }
    SEL sel = NSSelectorFromString(selName);
    if (!sel || ![target respondsToSelector:sel]) {
        return NO;
    }
    Method m = class_getInstanceMethod(object_getClass(target), sel);
    if (!m) {
        return NO;
    }
    char *ret = method_copyReturnType(m);
    if (!ret) {
        return NO;
    }
    char code = ret[0];
    free(ret);
    @try {
        long val = 0;
        if (code == 'q' || code == 'l') {
            val = ((long (*)(id, SEL))objc_msgSend)(target, sel);
        } else if (code == 'Q' || code == 'L') {
            val = (long)((unsigned long (*)(id, SEL))objc_msgSend)(target, sel);
        } else if (code == 'i') {
            val = (long)((int (*)(id, SEL))objc_msgSend)(target, sel);
        } else if (code == 'I') {
            val = (long)((unsigned int (*)(id, SEL))objc_msgSend)(target, sel);
        } else {
            return NO;
        }
        if (outVal) {
            *outVal = val;
        }
        return YES;
    } @catch (NSException *ex) {
        (void)ex;
        return NO;
    }
}

static BOOL cpvn_query_int_ivar(id target, const char *ivarName, long *outVal) {
    if (!target || !ivarName) {
        return NO;
    }
    Ivar ivar = class_getInstanceVariable(object_getClass(target), ivarName);
    if (!ivar) {
        return NO;
    }
    const char *t = ivar_getTypeEncoding(ivar);
    if (!t || (t[0] != 'q' && t[0] != 'Q' && t[0] != 'l' && t[0] != 'L' && t[0] != 'i' && t[0] != 'I')) {
        return NO;
    }
    ptrdiff_t off = ivar_getOffset(ivar);
    const unsigned char *base = (const unsigned char *)(__bridge const void *)target;
    long val = 0;
    if (t[0] == 'q' || t[0] == 'l') {
        memcpy(&val, base + off, sizeof(long));
    } else if (t[0] == 'Q' || t[0] == 'L') {
        unsigned long u = 0;
        memcpy(&u, base + off, sizeof(unsigned long));
        val = (long)u;
    } else if (t[0] == 'i') {
        int iv = 0;
        memcpy(&iv, base + off, sizeof(int));
        val = (long)iv;
    } else {
        unsigned int uv = 0;
        memcpy(&uv, base + off, sizeof(unsigned int));
        val = (long)uv;
    }
    if (outVal) {
        *outVal = val;
    }
    return YES;
}

static BOOL cpvn_request_button_identifier(id request, long *outBtnId) {
    if (!request) {
        return NO;
    }
    if (cpvn_query_int_getter(request, @"buttonIdentifier", outBtnId)) {
        return YES;
    }
    if (cpvn_query_int_ivar(request, "_buttonIdentifier", outBtnId)) {
        return YES;
    }
    return NO;
}

static id cpvn_shared_instance(NSString *className, NSString *selName) {
    Class cls = NSClassFromString(className);
    if (!cls) {
        return nil;
    }
    SEL sel = NSSelectorFromString(selName);
    if (!sel || ![cls respondsToSelector:sel]) {
        return nil;
    }
    @try {
        return ((id (*)(Class, SEL))objc_msgSend)(cls, sel);
    } @catch (NSException *ex) {
        (void)ex;
        return nil;
    }
}

static int cpvn_carplay_connected_state(void) {
    BOOL connected = NO;
    /* 1. Try SASSystemState */
    id sysState = cpvn_shared_instance(@"SASSystemState", @"sharedSystemState");
    if (!sysState) {
        sysState = cpvn_shared_instance(@"SASSystemState", @"sharedInstance");
    }
    if (sysState) {
        if (cpvn_query_bool_getter(sysState, @"isConnectedToCarPlay", &connected) ||
            cpvn_query_bool_getter(sysState, @"carDNDActive", &connected) ||
            cpvn_query_bool_getter(sysState, @"isCarPlayConnected", &connected)) {
            return connected ? 1 : 0;
        }
    }
    /* 2. Try CARSessionStatus */
    static id sCarStatus = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class carCls = NSClassFromString(@"CARSessionStatus");
        if (carCls) {
            @try {
                sCarStatus = [[carCls alloc] init];
            } @catch (NSException *ex) {
                (void)ex;
                sCarStatus = nil;
            }
        }
    });
    if (sCarStatus) {
        SEL curSel = NSSelectorFromString(@"currentSession");
        if (curSel && [sCarStatus respondsToSelector:curSel]) {
            @try {
                id sess = ((id (*)(id, SEL))objc_msgSend)(sCarStatus, curSel);
                return sess ? 1 : 0;
            } @catch (NSException *ex) {
                (void)ex;
            }
        }
    }
    return -1;
}

static BOOL cpvn_is_carplay_connected(void) {
    return cpvn_carplay_connected_state() == 1;
}

static BOOL cpvn_is_carplay_active_here(void) {
    if (gIsCarPlayApp) {
        return YES;
    }
    return cpvn_is_carplay_connected();
}

static NSString *cpvn_carplay_connected_str(void) {
    if (gIsCarPlayApp) return @"1(app)";
    int st = cpvn_carplay_connected_state();
    if (st == 1) return @"1";
    if (st == 0) return @"0";
    return @"?";
}

static BOOL cpvn_is_carplay_btn_id(long btnId) {
    return btnId == CPVN_CARPLAY_BTN_STEERING || btnId == CPVN_CARPLAY_BTN_LONGPRESS;
}

static BOOL cpvn_matches_carplay_button(long btnId, cpvn_prefs_t prefs, BOOL isLongPress) {
    if (!prefs.enabled) {
        return NO;
    }
    if (btnId == CPVN_CARPLAY_BTN_STEERING) {
        return prefs.interceptCarPlayBtn5 &&
               (isLongPress ? prefs.interceptLongPress : prefs.interceptShortPress);
    }
    if (btnId == CPVN_CARPLAY_BTN_LONGPRESS) {
        return prefs.interceptCarPlayBtn6 &&
               (prefs.interceptLongPress || prefs.interceptShortPress);
    }
    return NO;
}

static BOOL cpvn_matches_carplay_button_any(long btnId, cpvn_prefs_t prefs) {
    return cpvn_matches_carplay_button(btnId, prefs, NO) ||
           cpvn_matches_carplay_button(btnId, prefs, YES);
}

static BOOL cpvn_enc_is_void(const char *t) { return t && t[0] == 'v'; }
static BOOL cpvn_enc_is_obj(const char *t) { return t && t[0] == '@'; }
static BOOL cpvn_enc_is_bool(const char *t) { return t && (t[0] == 'B' || t[0] == 'c'); }
static BOOL cpvn_enc_is_int64(const char *t) { return t && (t[0] == 'q' || t[0] == 'Q' || t[0] == 'l' || t[0] == 'L'); }
static BOOL cpvn_enc_is_double(const char *t) { return t && t[0] == 'd'; }

static Method cpvn_find_method(Class cls, NSString *selName, unsigned int *argCountOut) {
    if (!cls || !selName) {
        return NULL;
    }
    SEL sel = NSSelectorFromString(selName);
    if (!sel) {
        return NULL;
    }
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) {
        return NULL;
    }
    if (argCountOut) {
        *argCountOut = method_getNumberOfArguments(m);
    }
    return m;
}

static BOOL cpvn_arg_matches(Method m, unsigned int idx, BOOL (*pred)(const char *)) {
    char *t = method_copyArgumentType(m, idx);
    BOOL ok = (t != NULL) && pred(t);
    if (t) {
        free(t);
    }
    return ok;
}

static BOOL cpvn_ret_matches(Method m, BOOL (*pred)(const char *)) {
    char *t = method_copyReturnType(m);
    BOOL ok = (t != NULL) && pred(t);
    if (t) {
        free(t);
    }
    return ok;
}

static void cpvn_log_skip_encoding(NSString *clsName, NSString *selName, Method m) {
    const char *enc = method_getTypeEncoding(m);
    cpvn_log([NSString stringWithFormat:@"HOOK_SKIP %@ -%@ enc=%s", clsName, selName, enc ? enc : "?"]);
}

/* ---- Original IMP storage ---- */
typedef void (*fn_void)(id, SEL);
typedef void (*fn_void_d)(id, SEL, double);
typedef id (*fn_id_d)(id, SEL, double);
typedef void (*fn_void_q)(id, SEL, NSInteger);
typedef void (*fn_void_q_d)(id, SEL, NSInteger, double);
typedef void (*fn_void_q_id)(id, SEL, NSInteger, id);
typedef BOOL (*fn_bool_q_id)(id, SEL, NSInteger, id);
typedef BOOL (*fn_bool_id)(id, SEL, id);
typedef BOOL (*fn_bool_id_id)(id, SEL, id, id);
typedef void (*fn_void_q_d_id)(id, SEL, NSInteger, double, id);
typedef void (*fn_void_q_id_d_id)(id, SEL, NSInteger, id, double, id);

static fn_void gOrig_SLPBS_didLongPress = NULL;
static fn_void gOrig_SLPBS_didSingleUp = NULL;
static fn_void_d gOrig_SLPBS_prep_v = NULL;
static fn_id_d gOrig_SLPBS_prep_id = NULL;
static fn_void_d gOrig_SLPBS_speech_v = NULL;
static fn_id_d gOrig_SLPBS_speech_id = NULL;

static fn_bool_q_id gOrig_SAS_shouldReject = NULL;
static fn_void_q_d gOrig_SAS_prewarm = NULL;
static fn_void_q gOrig_SAS_cancelPrewarm = NULL;
static fn_void_q_d_id gOrig_SAS_btnDown = NULL;
static fn_void_q_id_d_id gOrig_SAS_btnUp = NULL;
static fn_void_q_id gOrig_SAS_btnLongPress = NULL;
static fn_void_q gOrig_SAS_btnTap = NULL;
static fn_void_q_id gOrig_SAS_actFromBtn = NULL;
static fn_bool_id gOrig_SAS_handleActReq = NULL;
static fn_bool_id_id gOrig_SAS_handleActReqState = NULL;

/* ---- SiriLongPressButtonSource hooks (CarPlay active intercept + passive log) ---- */
static void hk_SLPBS_didLongPress(id self, SEL _cmd) {
    BOOL suppress = NO;
    @try {
        long btnId = -1;
        BOOL hasBtn = cpvn_query_int_getter(self, @"buttonIdentifier", &btnId);
        BOOL carPlay = cpvn_is_carplay_active_here();
        cpvn_prefs_t prefs = cpvn_load_prefs();
        if (carPlay && hasBtn && cpvn_matches_carplay_button(btnId, prefs, YES)) {
            BOOL inGrace = cpvn_in_carplay_startup_grace(prefs.carPlayStartupGraceSec);
            BOOL posted = inGrace ? NO : cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriLongPressButtonSource.didRecognizeLongPress carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d grace_skip=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0, inGrace ? 1 : 0]);
        } else {
            cpvn_log([NSString stringWithFormat:@"HIT SiriLongPressButtonSource.didRecognizeLongPress carPlay=%@ buttonIdentifier=%@ suppressed=0",
                      cpvn_carplay_connected_str(), hasBtn ? [NSString stringWithFormat:@"%ld", btnId] : @"?"]);
        }
    } @catch (NSException *ex) { (void)ex; }
    if (!suppress && gOrig_SLPBS_didLongPress) {
        gOrig_SLPBS_didLongPress(self, _cmd);
    }
}

static void hk_SLPBS_didSingleUp(id self, SEL _cmd) {
    BOOL suppress = NO;
    @try {
        long btnId = -1;
        BOOL hasBtn = cpvn_query_int_getter(self, @"buttonIdentifier", &btnId);
        BOOL carPlay = cpvn_is_carplay_active_here();
        cpvn_prefs_t prefs = cpvn_load_prefs();
        if (carPlay && hasBtn && cpvn_matches_carplay_button(btnId, prefs, NO)) {
            BOOL inGrace = cpvn_in_carplay_startup_grace(prefs.carPlayStartupGraceSec);
            BOOL posted = inGrace ? NO : cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriLongPressButtonSource.didRecognizeButtonSinglePressUp carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d grace_skip=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0, inGrace ? 1 : 0]);
        } else {
            cpvn_log([NSString stringWithFormat:@"HIT SiriLongPressButtonSource.didRecognizeButtonSinglePressUp carPlay=%@ buttonIdentifier=%@ suppressed=0",
                      cpvn_carplay_connected_str(), hasBtn ? [NSString stringWithFormat:@"%ld", btnId] : @"?"]);
        }
    } @catch (NSException *ex) { (void)ex; }
    if (!suppress && gOrig_SLPBS_didSingleUp) {
        gOrig_SLPBS_didSingleUp(self, _cmd);
    }
}

static void hk_SLPBS_prep_v(id self, SEL _cmd, double timestamp) {
    @try {
        long btnId = -1;
        BOOL hasBtn = cpvn_query_int_getter(self, @"buttonIdentifier", &btnId);
        cpvn_log([NSString stringWithFormat:@"HIT SiriLongPressButtonSource.prepareForActivationWithTimestamp: carPlay=%@ buttonIdentifier=%@",
                  cpvn_carplay_connected_str(), hasBtn ? [NSString stringWithFormat:@"%ld", btnId] : @"?"]);
    } @catch (NSException *ex) { (void)ex; }
    if (gOrig_SLPBS_prep_v) {
        gOrig_SLPBS_prep_v(self, _cmd, timestamp);
    }
}

static id hk_SLPBS_prep_id(id self, SEL _cmd, double timestamp) {
    @try {
        long btnId = -1;
        BOOL hasBtn = cpvn_query_int_getter(self, @"buttonIdentifier", &btnId);
        cpvn_log([NSString stringWithFormat:@"HIT SiriLongPressButtonSource.prepareForActivationWithTimestamp: carPlay=%@ buttonIdentifier=%@",
                  cpvn_carplay_connected_str(), hasBtn ? [NSString stringWithFormat:@"%ld", btnId] : @"?"]);
    } @catch (NSException *ex) { (void)ex; }
    return gOrig_SLPBS_prep_id ? gOrig_SLPBS_prep_id(self, _cmd, timestamp) : nil;
}

static void hk_SLPBS_speech_v(id self, SEL _cmd, double timestamp) {
    @try {
        long btnId = -1;
        BOOL hasBtn = cpvn_query_int_getter(self, @"buttonIdentifier", &btnId);
        cpvn_log([NSString stringWithFormat:@"HIT SiriLongPressButtonSource.speechInteractionActivityWithTimestamp: carPlay=%@ buttonIdentifier=%@",
                  cpvn_carplay_connected_str(), hasBtn ? [NSString stringWithFormat:@"%ld", btnId] : @"?"]);
    } @catch (NSException *ex) { (void)ex; }
    if (gOrig_SLPBS_speech_v) {
        gOrig_SLPBS_speech_v(self, _cmd, timestamp);
    }
}

static id hk_SLPBS_speech_id(id self, SEL _cmd, double timestamp) {
    @try {
        long btnId = -1;
        BOOL hasBtn = cpvn_query_int_getter(self, @"buttonIdentifier", &btnId);
        cpvn_log([NSString stringWithFormat:@"HIT SiriLongPressButtonSource.speechInteractionActivityWithTimestamp: carPlay=%@ buttonIdentifier=%@",
                  cpvn_carplay_connected_str(), hasBtn ? [NSString stringWithFormat:@"%ld", btnId] : @"?"]);
    } @catch (NSException *ex) { (void)ex; }
    return gOrig_SLPBS_speech_id ? gOrig_SLPBS_speech_id(self, _cmd, timestamp) : nil;
}

/* ---- SiriActivationService hooks (SpringBoard full active intercept for btn 5 & 6) ---- */
static BOOL hk_SAS_shouldReject(id self, SEL _cmd, NSInteger identifier, id assertions) {
    BOOL reject = NO;
    @try {
        long btnId = (long)identifier;
        BOOL carPlay = cpvn_is_carplay_active_here();
        cpvn_prefs_t prefs = cpvn_load_prefs();
        if (carPlay && cpvn_matches_carplay_button_any(btnId, prefs)) {
            reject = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService._shouldRejectActivationWithButtonIdentifier:activationAssertions: carPlay=%@ buttonIdentifier=%ld reject=1",
                      cpvn_carplay_connected_str(), btnId]);
        } else if (cpvn_is_carplay_btn_id(btnId)) {
            cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService._shouldRejectActivationWithButtonIdentifier:activationAssertions: carPlay=%@ buttonIdentifier=%ld reject=0",
                      cpvn_carplay_connected_str(), btnId]);
        }
    } @catch (NSException *ex) { (void)ex; }
    if (reject) {
        return YES;
    }
    return gOrig_SAS_shouldReject ? gOrig_SAS_shouldReject(self, _cmd, identifier, assertions) : NO;
}

static void hk_SAS_prewarm(id self, SEL _cmd, NSInteger identifier, double interval) {
    BOOL suppress = NO;
    @try {
        long btnId = (long)identifier;
        BOOL carPlay = cpvn_is_carplay_active_here();
        cpvn_prefs_t prefs = cpvn_load_prefs();
        if (carPlay && cpvn_matches_carplay_button_any(btnId, prefs)) {
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.prewarmFromButtonIdentifier:longPressInterval: carPlay=%@ buttonIdentifier=%ld suppressed=1",
                      cpvn_carplay_connected_str(), btnId]);
        } else if (cpvn_is_carplay_btn_id(btnId)) {
            cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService.prewarmFromButtonIdentifier:longPressInterval: carPlay=%@ buttonIdentifier=%ld suppressed=0",
                      cpvn_carplay_connected_str(), btnId]);
        }
    } @catch (NSException *ex) { (void)ex; }
    if (!suppress && gOrig_SAS_prewarm) {
        gOrig_SAS_prewarm(self, _cmd, identifier, interval);
    }
}

static void hk_SAS_cancelPrewarm(id self, SEL _cmd, NSInteger identifier) {
    BOOL suppress = NO;
    @try {
        long btnId = (long)identifier;
        BOOL carPlay = cpvn_is_carplay_active_here();
        cpvn_prefs_t prefs = cpvn_load_prefs();
        if (carPlay && cpvn_matches_carplay_button_any(btnId, prefs)) {
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.cancelPrewarmFromButtonIdentifier: carPlay=%@ buttonIdentifier=%ld suppressed=1",
                      cpvn_carplay_connected_str(), btnId]);
        } else if (cpvn_is_carplay_btn_id(btnId)) {
            cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService.cancelPrewarmFromButtonIdentifier: carPlay=%@ buttonIdentifier=%ld suppressed=0",
                      cpvn_carplay_connected_str(), btnId]);
        }
    } @catch (NSException *ex) { (void)ex; }
    if (!suppress && gOrig_SAS_cancelPrewarm) {
        gOrig_SAS_cancelPrewarm(self, _cmd, identifier);
    }
}

static void hk_SAS_btnDown(id self, SEL _cmd, NSInteger identifier, double timestamp, id context) {
    BOOL suppress = NO;
    @try {
        long btnId = (long)identifier;
        BOOL carPlay = cpvn_is_carplay_active_here();
        cpvn_prefs_t prefs = cpvn_load_prefs();
        if (carPlay && cpvn_matches_carplay_button_any(btnId, prefs)) {
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.buttonDownFromButtonIdentifier:timestamp:context: carPlay=%@ buttonIdentifier=%ld suppressed=1",
                      cpvn_carplay_connected_str(), btnId]);
        } else if (cpvn_is_carplay_btn_id(btnId)) {
            cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService.buttonDownFromButtonIdentifier:timestamp:context: carPlay=%@ buttonIdentifier=%ld suppressed=0",
                      cpvn_carplay_connected_str(), btnId]);
        }
    } @catch (NSException *ex) { (void)ex; }
    if (!suppress && gOrig_SAS_btnDown) {
        gOrig_SAS_btnDown(self, _cmd, identifier, timestamp, context);
    }
}

static void hk_SAS_btnUp(id self, SEL _cmd, NSInteger identifier, id deviceIdentifier, double timestamp, id context) {
    BOOL suppress = NO;
    @try {
        long btnId = (long)identifier;
        BOOL carPlay = cpvn_is_carplay_active_here();
        cpvn_prefs_t prefs = cpvn_load_prefs();
        BOOL matched = (btnId == CPVN_CARPLAY_BTN_STEERING)
            ? cpvn_matches_carplay_button(btnId, prefs, NO)
            : cpvn_matches_carplay_button_any(btnId, prefs);
        if (carPlay && matched) {
            BOOL inGrace = cpvn_in_carplay_startup_grace(prefs.carPlayStartupGraceSec);
            BOOL posted = inGrace ? NO : cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.buttonUpFromButtonIdentifier:deviceIdentifier:timestamp:context: carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d grace_skip=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0, inGrace ? 1 : 0]);
        } else if (cpvn_is_carplay_btn_id(btnId)) {
            cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService.buttonUpFromButtonIdentifier:deviceIdentifier:timestamp:context: carPlay=%@ buttonIdentifier=%ld suppressed=0",
                      cpvn_carplay_connected_str(), btnId]);
        }
    } @catch (NSException *ex) { (void)ex; }
    if (!suppress && gOrig_SAS_btnUp) {
        gOrig_SAS_btnUp(self, _cmd, identifier, deviceIdentifier, timestamp, context);
    }
}

static void hk_SAS_btnLongPress(id self, SEL _cmd, NSInteger identifier, id context) {
    BOOL suppress = NO;
    @try {
        long btnId = (long)identifier;
        BOOL carPlay = cpvn_is_carplay_active_here();
        cpvn_prefs_t prefs = cpvn_load_prefs();
        if (carPlay && cpvn_matches_carplay_button(btnId, prefs, YES)) {
            BOOL inGrace = cpvn_in_carplay_startup_grace(prefs.carPlayStartupGraceSec);
            BOOL posted = inGrace ? NO : cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.buttonLongPressFromButtonIdentifier:context: carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d grace_skip=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0, inGrace ? 1 : 0]);
        } else if (cpvn_is_carplay_btn_id(btnId)) {
            cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService.buttonLongPressFromButtonIdentifier:context: carPlay=%@ buttonIdentifier=%ld suppressed=0",
                      cpvn_carplay_connected_str(), btnId]);
        }
    } @catch (NSException *ex) { (void)ex; }
    if (!suppress && gOrig_SAS_btnLongPress) {
        gOrig_SAS_btnLongPress(self, _cmd, identifier, context);
    }
}

static void hk_SAS_btnTap(id self, SEL _cmd, NSInteger identifier) {
    BOOL suppress = NO;
    @try {
        long btnId = (long)identifier;
        BOOL carPlay = cpvn_is_carplay_active_here();
        cpvn_prefs_t prefs = cpvn_load_prefs();
        if (carPlay && cpvn_matches_carplay_button(btnId, prefs, NO)) {
            BOOL inGrace = cpvn_in_carplay_startup_grace(prefs.carPlayStartupGraceSec);
            BOOL posted = inGrace ? NO : cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.buttonTapFromButtonIdentifier: carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d grace_skip=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0, inGrace ? 1 : 0]);
        } else if (cpvn_is_carplay_btn_id(btnId)) {
            cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService.buttonTapFromButtonIdentifier: carPlay=%@ buttonIdentifier=%ld suppressed=0",
                      cpvn_carplay_connected_str(), btnId]);
        }
    } @catch (NSException *ex) { (void)ex; }
    if (!suppress && gOrig_SAS_btnTap) {
        gOrig_SAS_btnTap(self, _cmd, identifier);
    }
}

static void hk_SAS_actFromBtn(id self, SEL _cmd, NSInteger identifier, id context) {
    BOOL suppress = NO;
    @try {
        long btnId = (long)identifier;
        BOOL carPlay = cpvn_is_carplay_active_here();
        cpvn_prefs_t prefs = cpvn_load_prefs();
        if (carPlay && cpvn_matches_carplay_button_any(btnId, prefs)) {
            BOOL inGrace = cpvn_in_carplay_startup_grace(prefs.carPlayStartupGraceSec);
            BOOL posted = inGrace ? NO : cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.activationRequestFromButtonIdentifier:context: carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d grace_skip=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0, inGrace ? 1 : 0]);
        } else if (cpvn_is_carplay_btn_id(btnId)) {
            cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService.activationRequestFromButtonIdentifier:context: carPlay=%@ buttonIdentifier=%ld suppressed=0",
                      cpvn_carplay_connected_str(), btnId]);
        }
    } @catch (NSException *ex) { (void)ex; }
    if (!suppress && gOrig_SAS_actFromBtn) {
        gOrig_SAS_actFromBtn(self, _cmd, identifier, context);
    }
}

static BOOL hk_SAS_handleActReq(id self, SEL _cmd, id request) {
    BOOL suppress = NO;
    @try {
        long btnId = -1;
        BOOL hasBtn = cpvn_request_button_identifier(request, &btnId);
        BOOL carPlay = cpvn_is_carplay_active_here();
        cpvn_prefs_t prefs = cpvn_load_prefs();
        if (carPlay && hasBtn && cpvn_matches_carplay_button_any(btnId, prefs)) {
            BOOL inGrace = cpvn_in_carplay_startup_grace(prefs.carPlayStartupGraceSec);
            BOOL posted = inGrace ? NO : cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.handleActivationRequest: carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d grace_skip=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0, inGrace ? 1 : 0]);
        } else if (hasBtn && cpvn_is_carplay_btn_id(btnId)) {
            long reqSrc = -1;
            BOOL hasSrc = cpvn_query_int_getter(request, @"requestSource", &reqSrc);
            cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService.handleActivationRequest: carPlay=%@ buttonIdentifier=%ld requestSource=%@ suppressed=0",
                      cpvn_carplay_connected_str(), btnId,
                      hasSrc ? [NSString stringWithFormat:@"%ld(%@)", reqSrc, cpvn_source_name((NSInteger)reqSrc)] : @"?"]);
        }
    } @catch (NSException *ex) { (void)ex; }
    if (suppress) {
        return NO;
    }
    return gOrig_SAS_handleActReq ? gOrig_SAS_handleActReq(self, _cmd, request) : NO;
}

static BOOL hk_SAS_handleActReqState(id self, SEL _cmd, id request, id systemState) {
    BOOL suppress = NO;
    @try {
        long btnId = -1;
        BOOL hasBtn = cpvn_request_button_identifier(request, &btnId);
        BOOL carPlay = cpvn_is_carplay_active_here();
        cpvn_prefs_t prefs = cpvn_load_prefs();
        if (carPlay && hasBtn && cpvn_matches_carplay_button_any(btnId, prefs)) {
            BOOL inGrace = cpvn_in_carplay_startup_grace(prefs.carPlayStartupGraceSec);
            BOOL posted = inGrace ? NO : cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.handleActivationRequest:systemState: carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d grace_skip=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0, inGrace ? 1 : 0]);
        } else if (hasBtn && cpvn_is_carplay_btn_id(btnId)) {
            long reqSrc = -1;
            BOOL hasSrc = cpvn_query_int_getter(request, @"requestSource", &reqSrc);
            cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService.handleActivationRequest:systemState: carPlay=%@ buttonIdentifier=%ld requestSource=%@ suppressed=0",
                      cpvn_carplay_connected_str(), btnId,
                      hasSrc ? [NSString stringWithFormat:@"%ld(%@)", reqSrc, cpvn_source_name((NSInteger)reqSrc)] : @"?"]);
        }
    } @catch (NSException *ex) { (void)ex; }
    if (suppress) {
        return NO;
    }
    return gOrig_SAS_handleActReqState ? gOrig_SAS_handleActReqState(self, _cmd, request, systemState) : NO;
}

/* ---- Hook installers (ABI-checked) ---- */
static void cpvn_hook_void0(Class cls, NSString *clsName, NSString *selName, IMP hook, fn_void *origOut) {
    unsigned int argc = 0;
    Method m = cpvn_find_method(cls, selName, &argc);
    if (!m) return;
    if (argc == 2 && cpvn_ret_matches(m, cpvn_enc_is_void)) {
        MSHookMessageEx(cls, NSSelectorFromString(selName), hook, (IMP *)origOut);
        cpvn_log([NSString stringWithFormat:@"HOOK_OK %@ -%@ enc=%s", clsName, selName, method_getTypeEncoding(m) ?: "?"]);
    } else {
        cpvn_log_skip_encoding(clsName, selName, m);
    }
}

static void cpvn_hook_ts(Class cls, NSString *clsName, NSString *selName,
                         IMP hookVoid, fn_void_d *origVoid,
                         IMP hookId, fn_id_d *origId) {
    unsigned int argc = 0;
    Method m = cpvn_find_method(cls, selName, &argc);
    if (!m) return;
    if (argc == 3 && cpvn_arg_matches(m, 2, cpvn_enc_is_double)) {
        if (cpvn_ret_matches(m, cpvn_enc_is_void)) {
            MSHookMessageEx(cls, NSSelectorFromString(selName), hookVoid, (IMP *)origVoid);
            cpvn_log([NSString stringWithFormat:@"HOOK_OK %@ -%@ enc=%s", clsName, selName, method_getTypeEncoding(m) ?: "?"]);
            return;
        }
        if (cpvn_ret_matches(m, cpvn_enc_is_obj)) {
            MSHookMessageEx(cls, NSSelectorFromString(selName), hookId, (IMP *)origId);
            cpvn_log([NSString stringWithFormat:@"HOOK_OK %@ -%@ enc=%s", clsName, selName, method_getTypeEncoding(m) ?: "?"]);
            return;
        }
    }
    cpvn_log_skip_encoding(clsName, selName, m);
}

static void cpvn_hook_sas_void_q(Class cls, NSString *selName, IMP hook, fn_void_q *origOut) {
    unsigned int argc = 0;
    Method m = cpvn_find_method(cls, selName, &argc);
    if (!m) return;
    if (argc == 3 && cpvn_ret_matches(m, cpvn_enc_is_void) && cpvn_arg_matches(m, 2, cpvn_enc_is_int64)) {
        MSHookMessageEx(cls, NSSelectorFromString(selName), hook, (IMP *)origOut);
        cpvn_log([NSString stringWithFormat:@"HOOK_OK SiriActivationService -%@ enc=%s", selName, method_getTypeEncoding(m) ?: "?"]);
    } else {
        cpvn_log_skip_encoding(@"SiriActivationService", selName, m);
    }
}

static void cpvn_hook_sas_void_q_d(Class cls, NSString *selName, IMP hook, fn_void_q_d *origOut) {
    unsigned int argc = 0;
    Method m = cpvn_find_method(cls, selName, &argc);
    if (!m) return;
    if (argc == 4 && cpvn_ret_matches(m, cpvn_enc_is_void) &&
        cpvn_arg_matches(m, 2, cpvn_enc_is_int64) && cpvn_arg_matches(m, 3, cpvn_enc_is_double)) {
        MSHookMessageEx(cls, NSSelectorFromString(selName), hook, (IMP *)origOut);
        cpvn_log([NSString stringWithFormat:@"HOOK_OK SiriActivationService -%@ enc=%s", selName, method_getTypeEncoding(m) ?: "?"]);
    } else {
        cpvn_log_skip_encoding(@"SiriActivationService", selName, m);
    }
}

static void cpvn_hook_sas_void_q_id(Class cls, NSString *selName, IMP hook, fn_void_q_id *origOut) {
    unsigned int argc = 0;
    Method m = cpvn_find_method(cls, selName, &argc);
    if (!m) return;
    if (argc == 4 && cpvn_ret_matches(m, cpvn_enc_is_void) &&
        cpvn_arg_matches(m, 2, cpvn_enc_is_int64) && cpvn_arg_matches(m, 3, cpvn_enc_is_obj)) {
        MSHookMessageEx(cls, NSSelectorFromString(selName), hook, (IMP *)origOut);
        cpvn_log([NSString stringWithFormat:@"HOOK_OK SiriActivationService -%@ enc=%s", selName, method_getTypeEncoding(m) ?: "?"]);
    } else {
        cpvn_log_skip_encoding(@"SiriActivationService", selName, m);
    }
}

static void cpvn_hook_sas_bool_q_id(Class cls, NSString *selName, IMP hook, fn_bool_q_id *origOut) {
    unsigned int argc = 0;
    Method m = cpvn_find_method(cls, selName, &argc);
    if (!m) return;
    if (argc == 4 && cpvn_ret_matches(m, cpvn_enc_is_bool) &&
        cpvn_arg_matches(m, 2, cpvn_enc_is_int64) && cpvn_arg_matches(m, 3, cpvn_enc_is_obj)) {
        MSHookMessageEx(cls, NSSelectorFromString(selName), hook, (IMP *)origOut);
        cpvn_log([NSString stringWithFormat:@"HOOK_OK SiriActivationService -%@ enc=%s", selName, method_getTypeEncoding(m) ?: "?"]);
    } else {
        cpvn_log_skip_encoding(@"SiriActivationService", selName, m);
    }
}

static void cpvn_hook_sas_handle_act_req(Class cls) {
    NSString *selName = @"handleActivationRequest:";
    unsigned int argc = 0;
    Method m = cpvn_find_method(cls, selName, &argc);
    if (!m) return;
    if (argc == 3 && cpvn_ret_matches(m, cpvn_enc_is_bool) && cpvn_arg_matches(m, 2, cpvn_enc_is_obj)) {
        MSHookMessageEx(cls, NSSelectorFromString(selName), (IMP)hk_SAS_handleActReq, (IMP *)&gOrig_SAS_handleActReq);
        cpvn_log([NSString stringWithFormat:@"HOOK_OK SiriActivationService -%@ enc=%s", selName, method_getTypeEncoding(m) ?: "?"]);
    } else {
        cpvn_log_skip_encoding(@"SiriActivationService", selName, m);
    }
}

static void cpvn_hook_sas_handle_act_req_state(Class cls) {
    NSString *selName = @"handleActivationRequest:systemState:";
    unsigned int argc = 0;
    Method m = cpvn_find_method(cls, selName, &argc);
    if (!m) return;
    if (argc == 4 && cpvn_ret_matches(m, cpvn_enc_is_bool) &&
        cpvn_arg_matches(m, 2, cpvn_enc_is_obj) && cpvn_arg_matches(m, 3, cpvn_enc_is_obj)) {
        MSHookMessageEx(cls, NSSelectorFromString(selName), (IMP)hk_SAS_handleActReqState, (IMP *)&gOrig_SAS_handleActReqState);
        cpvn_log([NSString stringWithFormat:@"HOOK_OK SiriActivationService -%@ enc=%s", selName, method_getTypeEncoding(m) ?: "?"]);
    } else {
        cpvn_log_skip_encoding(@"SiriActivationService", selName, m);
    }
}

static void cpvn_hook_sas_btn_down(Class cls) {
    NSString *selName = @"buttonDownFromButtonIdentifier:timestamp:context:";
    unsigned int argc = 0;
    Method m = cpvn_find_method(cls, selName, &argc);
    if (!m) return;
    if (argc == 5 && cpvn_ret_matches(m, cpvn_enc_is_void) &&
        cpvn_arg_matches(m, 2, cpvn_enc_is_int64) && cpvn_arg_matches(m, 3, cpvn_enc_is_double) &&
        cpvn_arg_matches(m, 4, cpvn_enc_is_obj)) {
        MSHookMessageEx(cls, NSSelectorFromString(selName), (IMP)hk_SAS_btnDown, (IMP *)&gOrig_SAS_btnDown);
        cpvn_log([NSString stringWithFormat:@"HOOK_OK SiriActivationService -%@ enc=%s", selName, method_getTypeEncoding(m) ?: "?"]);
    } else {
        cpvn_log_skip_encoding(@"SiriActivationService", selName, m);
    }
}

static void cpvn_hook_sas_btn_up(Class cls) {
    NSString *selName = @"buttonUpFromButtonIdentifier:deviceIdentifier:timestamp:context:";
    unsigned int argc = 0;
    Method m = cpvn_find_method(cls, selName, &argc);
    if (!m) return;
    if (argc == 6 && cpvn_ret_matches(m, cpvn_enc_is_void) &&
        cpvn_arg_matches(m, 2, cpvn_enc_is_int64) && cpvn_arg_matches(m, 3, cpvn_enc_is_obj) &&
        cpvn_arg_matches(m, 4, cpvn_enc_is_double) && cpvn_arg_matches(m, 5, cpvn_enc_is_obj)) {
        MSHookMessageEx(cls, NSSelectorFromString(selName), (IMP)hk_SAS_btnUp, (IMP *)&gOrig_SAS_btnUp);
        cpvn_log([NSString stringWithFormat:@"HOOK_OK SiriActivationService -%@ enc=%s", selName, method_getTypeEncoding(m) ?: "?"]);
    } else {
        cpvn_log_skip_encoding(@"SiriActivationService", selName, m);
    }
}

/* ---- SpringBoard URL dispatch bridge (privacy-safe: logs scheme + ok/fail ONLY) ---- */
static NSString *cpvn_allowed_scheme_for_url_string(NSString *raw) {
    if (!raw || raw.length == 0 || raw.length > CPVN_OPENURL_MAX_BYTES) {
        return nil;
    }
    for (NSUInteger i = 0; i < raw.length; i++) {
        unichar c = [raw characterAtIndex:i];
        if (c < 0x20u || c == 0x7Fu) {
            return nil;
        }
    }
    NSString *lower = [raw lowercaseString];
    if ([lower hasPrefix:@"comgooglemaps://"]) {
        return @"comgooglemaps";
    }
    if ([lower hasPrefix:@"maps://"]) {
        return @"maps";
    }
    if ([lower hasPrefix:@"vnd.youtube.music://"]) {
        return @"vnd.youtube.music";
    }
    if ([lower hasPrefix:@"youtubemusic://"]) {
        return @"youtubemusic";
    }
    if ([lower hasPrefix:@"vnd.youtube://"]) {
        return @"vnd.youtube";
    }
    if ([lower hasPrefix:@"youtube://"]) {
        return @"youtube";
    }
    return nil;
}

static NSDictionary *cpvn_open_sensitive_options(void) {
    void *fbs = dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices", RTLD_LAZY | RTLD_NOLOAD);
    NSString *unlockKey = @"__UnlockDevice";
    NSString *promptKey = @"__PromptUnlockDevice";
    if (fbs) {
        CFStringRef *symUnlock = (CFStringRef *)dlsym(fbs, "FBSOpenApplicationOptionKeyUnlockDevice");
        if (symUnlock && *symUnlock) {
            unlockKey = (__bridge NSString *)(*symUnlock);
        }
        CFStringRef *symPrompt = (CFStringRef *)dlsym(fbs, "FBSOpenApplicationOptionKeyPromptUnlockDevice");
        if (symPrompt && *symPrompt) {
            promptKey = (__bridge NSString *)(*symPrompt);
        }
    }
    return @{
        unlockKey: @NO,
        promptKey: @NO
    };
}

static void cpvn_handle_openurl_notify(void) {
    int fd = open(CPVN_OPENURL_PATH, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) {
        cpvn_log(@"OPENURL scheme=none ok=0 reason=open_failed");
        return;
    }
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 || (uint64_t)st.st_size > CPVN_OPENURL_MAX_BYTES) {
        close(fd);
        (void)unlink(CPVN_OPENURL_PATH);
        cpvn_log(@"OPENURL scheme=none ok=0 reason=bad_size_or_type");
        return;
    }
    char buf[CPVN_OPENURL_MAX_BYTES + 1];
    size_t total = 0;
    while (total < CPVN_OPENURL_MAX_BYTES) {
        ssize_t n = read(fd, buf + total, CPVN_OPENURL_MAX_BYTES - total);
        if (n <= 0) {
            break;
        }
        total += (size_t)n;
    }
    close(fd);
    (void)unlink(CPVN_OPENURL_PATH);
    buf[total] = '\0';

    if (total == 0) {
        cpvn_log(@"OPENURL scheme=none ok=0 reason=empty");
        return;
    }

    NSString *raw = [[NSString alloc] initWithBytes:buf length:total encoding:NSUTF8StringEncoding];
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *allowedScheme = cpvn_allowed_scheme_for_url_string(trimmed);
    if (!allowedScheme) {
        cpvn_log(@"OPENURL scheme=rejected ok=0 reason=scheme_not_allowed");
        return;
    }

    NSURL *url = [NSURL URLWithString:trimmed];
    NSString *parsedScheme = [url.scheme lowercaseString];
    if (!url || !parsedScheme || ![parsedScheme isEqualToString:allowedScheme]) {
        cpvn_log([NSString stringWithFormat:@"OPENURL scheme=%@ ok=0 reason=invalid_url", allowedScheme]);
        return;
    }

    BOOL opened = NO;
    @try {
        id workspace = cpvn_shared_instance(@"LSApplicationWorkspace", @"defaultWorkspace");
        SEL openSel = NSSelectorFromString(@"openSensitiveURL:withOptions:");
        if (workspace && openSel && [workspace respondsToSelector:openSel]) {
            NSDictionary *opts = cpvn_open_sensitive_options();
            opened = ((BOOL (*)(id, SEL, id, id))objc_msgSend)(workspace, openSel, url, opts);
            cpvn_log([NSString stringWithFormat:@"OPENURL scheme=%@ method=workspace ok=%d", allowedScheme, opened ? 1 : 0]);
        }
    } @catch (NSException *ex) {
        cpvn_log([NSString stringWithFormat:@"OPENURL scheme=%@ method=workspace ok=0 ex=%@", allowedScheme, ex.name ?: @"?"]);
    }

    if (!opened) {
        @try {
            UIApplication *app = [UIApplication sharedApplication];
            if (app) {
                [app openURL:url options:@{} completionHandler:^(BOOL success) {
                    cpvn_log([NSString stringWithFormat:@"OPENURL scheme=%@ method=uiapp ok=%d", allowedScheme, success ? 1 : 0]);
                }];
            } else {
                cpvn_log([NSString stringWithFormat:@"OPENURL scheme=%@ method=uiapp ok=0 reason=no_app", allowedScheme]);
            }
        } @catch (NSException *ex) {
            cpvn_log([NSString stringWithFormat:@"OPENURL scheme=%@ method=uiapp ok=0 ex=%@", allowedScheme, ex.name ?: @"?"]);
        }
    }
}

static void cpvn_register_openurl_bridge(void) {
    if (!gIsSpringBoard || gOpenURLNotifyToken != NOTIFY_TOKEN_INVALID) {
        return;
    }
    uint32_t rc = notify_register_dispatch(CPVN_NOTIFY_OPENURL,
                                           &gOpenURLNotifyToken,
                                           dispatch_get_main_queue(),
                                           ^(int token) {
                                               (void)token;
                                               @autoreleasepool {
                                                   cpvn_handle_openurl_notify();
                                               }
                                           });
    cpvn_log([NSString stringWithFormat:@"OPENURL_BRIDGE registered=%d rc=%u", rc == NOTIFY_STATUS_OK ? 1 : 0, rc]);
}

/* ---- CarPlay.app native CARDashboard URL delivery bridge ---- */
static void cpvn_carplay_openurl_ack(uint64_t seq, uint64_t code) {
    if (gCarPlayOpenURLAckToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_CARPLAY_OPENURL_ACK, &tok) == NOTIFY_STATUS_OK) {
            gCarPlayOpenURLAckToken = tok;
        }
    }
    if (gCarPlayOpenURLAckToken != NOTIFY_TOKEN_INVALID) {
        uint64_t packed = (seq << 2) | (code & 0x3ULL);
        (void)notify_set_state(gCarPlayOpenURLAckToken, packed);
    }
}

static id cpvn_carplay_dashboard_instance(void) {
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) {
        return nil;
    }
    SEL curDashSel = NSSelectorFromString(@"_currentDashboard");
    if (curDashSel && [app respondsToSelector:curDashSel]) {
        @try {
            id dash = ((id (*)(id, SEL))objc_msgSend)(app, curDashSel);
            if (dash) {
                return dash;
            }
        } @catch (NSException *ex) {
            (void)ex;
        }
    }
    SEL dmSel = NSSelectorFromString(@"displayManager");
    if (dmSel && [app respondsToSelector:dmSel]) {
        @try {
            id dm = ((id (*)(id, SEL))objc_msgSend)(app, dmSel);
            SEL enumSel = NSSelectorFromString(@"enumerateEnvironmentsUsingBlock:");
            Class dashCls = NSClassFromString(@"CARDashboard");
            if (dm && dashCls && enumSel && [dm respondsToSelector:enumSel]) {
                __block id found = nil;
                void (^blk)(id) = ^(id env) {
                    if (!found && env && [env isKindOfClass:dashCls]) {
                        found = env;
                    }
                };
                ((void (*)(id, SEL, id))objc_msgSend)(dm, enumSel, blk);
                if (found) {
                    return found;
                }
            }
        } @catch (NSException *ex) {
            (void)ex;
        }
    }
    return nil;
}

static id cpvn_carplay_application_library(void) {
    UIApplication *app = [UIApplication sharedApplication];
    SEL libSel = NSSelectorFromString(@"sharedApplicationLibrary");
    if (app && libSel && [app respondsToSelector:libSel]) {
        @try {
            id lib = ((id (*)(id, SEL))objc_msgSend)(app, libSel);
            if (lib) {
                return lib;
            }
        } @catch (NSException *ex) {
            (void)ex;
        }
    }
    return cpvn_shared_instance(@"CARApplicationLibrary", @"sharedApplicationLibrary");
}

static id cpvn_carplay_app_info_if_allowed(id appLib, SEL appInfoSel, id idMap, id envCfg, SEL policySel, NSString *bundleId, const char **outSrc) {
    if (!bundleId || bundleId.length == 0) {
        return nil;
    }
    id info = nil;
    const char *src = NULL;
    if (appLib && appInfoSel && [appLib respondsToSelector:appInfoSel]) {
        @try {
            info = ((id (*)(id, SEL, id))objc_msgSend)(appLib, appInfoSel, bundleId);
        } @catch (NSException *ex) {
            (void)ex;
            info = nil;
        }
        if (info) {
            src = "app";
        }
    }
    if (!info && idMap && [idMap isKindOfClass:[NSDictionary class]]) {
        @try {
            info = [(NSDictionary *)idMap objectForKey:bundleId];
        } @catch (NSException *ex) {
            (void)ex;
            info = nil;
        }
        if (info) {
            src = "map";
        }
    }
    if (!info) {
        return nil;
    }
    if (!envCfg || !policySel || ![envCfg respondsToSelector:policySel]) {
        return nil;
    }
    @try {
        id policy = ((id (*)(id, SEL, id))objc_msgSend)(envCfg, policySel, info);
        BOOL canDisplay = NO;
        if (policy && cpvn_query_bool_getter(policy, @"canDisplayOnCarScreen", &canDisplay) && canDisplay) {
            if (outSrc) {
                *outSrc = src;
            }
            return info;
        }
    } @catch (NSException *ex) {
        (void)ex;
    }
    return nil;
}

static id cpvn_resolve_carbridge_target(NSString *rawScheme,
                                        id appLib,
                                        SEL appInfoSel,
                                        BOOL hasAppLib,
                                        NSDictionary *idMap,
                                        id envCfg,
                                        SEL policySel,
                                        NSString **outBundle,
                                        const char **outReasonTag);

static void cpvn_handle_carplay_openurl_notify(void) {
    int fd = open(CPVN_CARPLAY_OPENURL_PATH, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) {
        cpvn_log(@"CARPLAY_OPENURL seq=0 scheme=none bundle=none ok=0 reason=open_failed");
        return;
    }
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 || (uint64_t)st.st_size > CPVN_OPENURL_MAX_BYTES) {
        close(fd);
        (void)unlink(CPVN_CARPLAY_OPENURL_PATH);
        cpvn_log(@"CARPLAY_OPENURL seq=0 scheme=none bundle=none ok=0 reason=bad_size_or_type");
        return;
    }
    char buf[CPVN_OPENURL_MAX_BYTES + 1];
    size_t total = 0;
    while (total < CPVN_OPENURL_MAX_BYTES) {
        ssize_t n = read(fd, buf + total, CPVN_OPENURL_MAX_BYTES - total);
        if (n <= 0) {
            break;
        }
        total += (size_t)n;
    }
    close(fd);
    (void)unlink(CPVN_CARPLAY_OPENURL_PATH);
    buf[total] = '\0';

    if (total == 0) {
        cpvn_log(@"CARPLAY_OPENURL seq=0 scheme=none bundle=none ok=0 reason=empty");
        return;
    }

    char *nl = memchr(buf, '\n', total);
    if (!nl || nl == buf) {
        cpvn_log(@"CARPLAY_OPENURL seq=0 scheme=none bundle=none ok=0 reason=bad_format");
        return;
    }
    *nl = '\0';
    for (char *p = buf; *p != '\0'; p++) {
        if (*p < '0' || *p > '9') {
            cpvn_log(@"CARPLAY_OPENURL seq=0 scheme=none bundle=none ok=0 reason=bad_seq");
            return;
        }
    }
    char *endPtr = NULL;
    unsigned long long seqULL = strtoull(buf, &endPtr, 10);
    if (!endPtr || *endPtr != '\0' || seqULL == 0ULL || seqULL > 0x3FFFFFFFFFFFFFFFULL) {
        cpvn_log(@"CARPLAY_OPENURL seq=0 scheme=none bundle=none ok=0 reason=bad_seq_range");
        return;
    }
    uint64_t seq = (uint64_t)seqULL;

    const char *urlStart = nl + 1;
    size_t remBytes = total - (size_t)(urlStart - buf);
    NSString *rest = [[NSString alloc] initWithBytes:urlStart length:remBytes encoding:NSUTF8StringEncoding] ?: @"";
    NSArray<NSString *> *lines = [rest componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSString *trimmed = (lines.count > 0 ? lines[0] : rest);
    trimmed = [trimmed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *preferredBundleOverride = nil;
    if (lines.count > 1) {
        NSString *b = [lines[1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (b.length > 0 && b.length < 160) {
            preferredBundleOverride = b;
        }
    }
    NSString *allowedScheme = cpvn_allowed_scheme_for_url_string(trimmed);
    if (!allowedScheme) {
        cpvn_carplay_openurl_ack(seq, 3ULL);
        cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENURL seq=%llu scheme=rejected bundle=none ok=0 reason=scheme_not_allowed", (unsigned long long)seq]);
        return;
    }
    NSURL *url = [NSURL URLWithString:trimmed];
    NSString *parsedScheme = [url.scheme lowercaseString];
    if (!url || !parsedScheme || ![parsedScheme isEqualToString:allowedScheme]) {
        cpvn_carplay_openurl_ack(seq, 3ULL);
        cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENURL seq=%llu scheme=%@ bundle=none ok=0 reason=invalid_url", (unsigned long long)seq, allowedScheme]);
        return;
    }

    @try {
        id dashboard = cpvn_carplay_dashboard_instance();
        if (!dashboard) {
            cpvn_carplay_openurl_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENURL seq=%llu scheme=%@ bundle=none ok=0 reason=no_dashboard", (unsigned long long)seq, allowedScheme]);
            return;
        }
        id appLib = cpvn_carplay_application_library();
        SEL appInfoSel = NSSelectorFromString(@"applicationInfoForBundleIdentifier:");
        BOOL hasAppLib = (appLib && appInfoSel && [appLib respondsToSelector:appInfoSel]);
        id idMap = nil;
        SEL idMapSel = NSSelectorFromString(@"identifierToAppInfoMap");
        if (idMapSel && [dashboard respondsToSelector:idMapSel]) {
            @try {
                id candidateMap = ((id (*)(id, SEL))objc_msgSend)(dashboard, idMapSel);
                if ([candidateMap isKindOfClass:[NSDictionary class]]) {
                    idMap = candidateMap;
                }
            } @catch (NSException *ex) {
                (void)ex;
            }
        }
        if (!hasAppLib && !idMap) {
            cpvn_carplay_openurl_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENURL seq=%llu scheme=%@ bundle=none ok=0 reason=no_app_library", (unsigned long long)seq, allowedScheme]);
            return;
        }
        SEL envCfgSel = NSSelectorFromString(@"environmentConfiguration");
        id envCfg = (envCfgSel && [dashboard respondsToSelector:envCfgSel]) ? ((id (*)(id, SEL))objc_msgSend)(dashboard, envCfgSel) : nil;
        SEL policySel = NSSelectorFromString(@"policyForApplicationInfo:");
        if (!envCfg || !policySel || ![envCfg respondsToSelector:policySel]) {
            cpvn_carplay_openurl_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENURL seq=%llu scheme=%@ bundle=none ok=0 reason=no_policy", (unsigned long long)seq, allowedScheme]);
            return;
        }

        BOOL requireCarBridge = (preferredBundleOverride && [preferredBundleOverride isEqualToString:@"__carbridge__"]);
        NSString *preferredBundle = requireCarBridge ? nil : preferredBundleOverride;
        if (!requireCarBridge && (!preferredBundle || preferredBundle.length == 0)) {
            if ([allowedScheme isEqualToString:@"comgooglemaps"]) {
                preferredBundle = @"com.google.Maps";
            } else if ([allowedScheme isEqualToString:@"maps"]) {
                preferredBundle = @"com.apple.Maps";
            } else if ([allowedScheme isEqualToString:@"youtubemusic"] ||
                       [allowedScheme isEqualToString:@"vnd.youtube.music"]) {
                preferredBundle = @"com.google.ios.youtubemusic";
            } else if ([allowedScheme isEqualToString:@"youtube"] ||
                       [allowedScheme isEqualToString:@"vnd.youtube"]) {
                preferredBundle = @"com.google.ios.youtube";
            }
        }

        NSString *resolvedBundle = nil;
        id resolvedAppInfo = nil;
        const char *resolvedSrc = "none";
        if (requireCarBridge) {
            /* Strictly resolve a CarBridge-bridged target; NEVER fall back to stock native CarPlay template */
            resolvedAppInfo = cpvn_resolve_carbridge_target(allowedScheme,
                                                            appLib,
                                                            appInfoSel,
                                                            hasAppLib,
                                                            idMap,
                                                            envCfg,
                                                            policySel,
                                                            &resolvedBundle,
                                                            &resolvedSrc);
            if (!resolvedAppInfo) {
                cpvn_carplay_openurl_ack(seq, 2ULL);
                cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENURL seq=%llu scheme=%@ bundle=__carbridge__ ok=0 reason=no_carbridge_target",
                          (unsigned long long)seq, allowedScheme]);
                return;
            }
        } else {
            if (preferredBundle) {
                const char *src = NULL;
                id info = cpvn_carplay_app_info_if_allowed(hasAppLib ? appLib : nil, appInfoSel, idMap, envCfg, policySel, preferredBundle, &src);
                if (info) {
                    resolvedAppInfo = info;
                    resolvedBundle = preferredBundle;
                    resolvedSrc = src ?: "none";
                }
            }
            if (!resolvedAppInfo) {
                id workspace = cpvn_shared_instance(@"LSApplicationWorkspace", @"defaultWorkspace");
                SEL availSel = NSSelectorFromString(@"applicationsAvailableForOpeningURL:");
                if (workspace && availSel && [workspace respondsToSelector:availSel]) {
                    NSArray *candidates = ((NSArray *(*)(id, SEL, id))objc_msgSend)(workspace, availSel, url);
                    if ([candidates isKindOfClass:[NSArray class]]) {
                        SEL bidSel = NSSelectorFromString(@"bundleIdentifier");
                        for (id proxy in candidates) {
                            if (!proxy || !bidSel || ![proxy respondsToSelector:bidSel]) {
                                continue;
                            }
                            id bidObj = ((id (*)(id, SEL))objc_msgSend)(proxy, bidSel);
                            if (![bidObj isKindOfClass:[NSString class]]) {
                                continue;
                            }
                            NSString *bid = (NSString *)bidObj;
                            const char *src = NULL;
                            id info = cpvn_carplay_app_info_if_allowed(hasAppLib ? appLib : nil, appInfoSel, idMap, envCfg, policySel, bid, &src);
                            if (info) {
                                resolvedAppInfo = info;
                                resolvedBundle = bid;
                                resolvedSrc = src ?: "none";
                                break;
                            }
                        }
                    }
                }
            }
            if (!resolvedAppInfo) {
                cpvn_carplay_openurl_ack(seq, 2ULL);
                cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENURL seq=%llu scheme=%@ bundle=%@ ok=0 reason=not_carplay_app",
                          (unsigned long long)seq, allowedScheme, preferredBundle ?: @"none"]);
                return;
            }
        }

        NSDictionary *settings = @{
            @"CARActivationSettingURL": url,
            @"CARActivationSettingAnimate": @1,
            @"CARActivationSettingWaitForCommit": @YES
        };
        Class launchInfoCls = NSClassFromString(@"CARApplicationLaunchInfo");
        SEL launchSel = NSSelectorFromString(@"launchInfoForApplication:withActivationSettings:");
        if (!launchInfoCls || !launchSel || ![launchInfoCls respondsToSelector:launchSel]) {
            cpvn_carplay_openurl_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENURL seq=%llu scheme=%@ bundle=%@ ok=0 reason=no_launch_info_cls",
                      (unsigned long long)seq, allowedScheme, resolvedBundle ?: @"none"]);
            return;
        }
        id launchInfo = ((id (*)(Class, SEL, id, id))objc_msgSend)(launchInfoCls, launchSel, resolvedAppInfo, settings);
        if (!launchInfo) {
            cpvn_carplay_openurl_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENURL seq=%llu scheme=%@ bundle=%@ ok=0 reason=launch_info_nil",
                      (unsigned long long)seq, allowedScheme, resolvedBundle ?: @"none"]);
            return;
        }

        Class eventCls = NSClassFromString(@"CAREvent");
        SEL eventSel = NSSelectorFromString(@"eventWithType:context:");
        SEL handleSel = NSSelectorFromString(@"handleEvent:");
        if (!eventCls || !eventSel || ![eventCls respondsToSelector:eventSel] || !handleSel || ![dashboard respondsToSelector:handleSel]) {
            cpvn_carplay_openurl_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENURL seq=%llu scheme=%@ bundle=%@ ok=0 reason=no_event_api",
                      (unsigned long long)seq, allowedScheme, resolvedBundle ?: @"none"]);
            return;
        }

        SEL sessSel = NSSelectorFromString(@"session");
        if (sessSel && [envCfg respondsToSelector:sessSel]) {
            @try {
                id session = ((id (*)(id, SEL))objc_msgSend)(envCfg, sessSel);
                SEL takeSel = NSSelectorFromString(@"takeScreenForClient:reason:");
                if (session && takeSel && [session respondsToSelector:takeSel]) {
                    ((void (*)(id, SEL, id, id))objc_msgSend)(session, takeSel, @"com.apple.CarPlayApp", @"iOS UI requested");
                }
            } @catch (NSException *ex) {
                (void)ex;
            }
        }

        id event = ((id (*)(Class, SEL, NSInteger, id))objc_msgSend)(eventCls, eventSel, (NSInteger)4, launchInfo);
        if (!event) {
            cpvn_carplay_openurl_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENURL seq=%llu scheme=%@ bundle=%@ ok=0 reason=event_nil",
                      (unsigned long long)seq, allowedScheme, resolvedBundle ?: @"none"]);
            return;
        }
        ((void (*)(id, SEL, id))objc_msgSend)(dashboard, handleSel, event);
        cpvn_carplay_openurl_ack(seq, 1ULL);
        cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENURL seq=%llu scheme=%@ bundle=%@ ok=1 reason=dispatched app_lib_src=%s",
                  (unsigned long long)seq, allowedScheme, resolvedBundle ?: @"none", resolvedSrc]);
    } @catch (NSException *ex) {
        cpvn_carplay_openurl_ack(seq, 3ULL);
        cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENURL seq=%llu scheme=%@ bundle=none ok=0 reason=exception ex=%@",
                  (unsigned long long)seq, allowedScheme, ex.name ?: @"?"]);
    }
}

static void cpvn_register_carplay_openurl_bridge(void) {
    if (!gIsCarPlayApp || gCarPlayOpenURLNotifyToken != NOTIFY_TOKEN_INVALID) {
        return;
    }
    if (gCarPlayOpenURLAckToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_CARPLAY_OPENURL_ACK, &tok) == NOTIFY_STATUS_OK) {
            gCarPlayOpenURLAckToken = tok;
        }
    }
    uint32_t rc = notify_register_dispatch(CPVN_NOTIFY_CARPLAY_OPENURL,
                                           &gCarPlayOpenURLNotifyToken,
                                           dispatch_get_main_queue(),
                                           ^(int token) {
                                               (void)token;
                                               @autoreleasepool {
                                                   cpvn_handle_carplay_openurl_notify();
                                               }
                                           });
    cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENURL_BRIDGE registered=%d rc=%u ack_ok=%d",
              rc == NOTIFY_STATUS_OK ? 1 : 0, rc, gCarPlayOpenURLAckToken != NOTIFY_TOKEN_INVALID ? 1 : 0]);
}

/* ---- CarPlay.app dashboard geometry & CarBridge helpers ---- */
static UIWindowScene *cpvn_carplay_window_scene(id dashboard) {
    if (dashboard) {
        SEL wsSel = NSSelectorFromString(@"windowScene");
        if (wsSel && [dashboard respondsToSelector:wsSel]) {
            @try {
                id ws = ((id (*)(id, SEL))objc_msgSend)(dashboard, wsSel);
                if ([ws isKindOfClass:[UIWindowScene class]]) {
                    return (UIWindowScene *)ws;
                }
            } @catch (NSException *ex) { (void)ex; }
        }
        SEL mwSel = NSSelectorFromString(@"mainWindow");
        if (mwSel && [dashboard respondsToSelector:mwSel]) {
            @try {
                id mw = ((id (*)(id, SEL))objc_msgSend)(dashboard, mwSel);
                if ([mw isKindOfClass:[UIWindow class]] && ((UIWindow *)mw).windowScene) {
                    return ((UIWindow *)mw).windowScene;
                }
            } @catch (NSException *ex) { (void)ex; }
        }
    }
    UIApplication *app = [UIApplication sharedApplication];
    UIWindowScene *fallback = nil;
    if (app) {
        for (UIScene *scene in app.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) {
                continue;
            }
            UIWindowScene *ws = (UIWindowScene *)scene;
            NSString *role = ws.session.role ?: @"";
            if ([[role lowercaseString] containsString:@"carplay"]) {
                return ws;
            }
            if (!fallback) {
                fallback = ws;
            }
        }
    }
    return fallback;
}

static UIEdgeInsets cpvn_dashboard_status_bar_insets(id dashboard) {
    UIEdgeInsets zero = UIEdgeInsetsZero;
    if (!dashboard) {
        return zero;
    }
    SEL sel = NSSelectorFromString(@"statusBarInsets");
    if (!sel || ![dashboard respondsToSelector:sel]) {
        return zero;
    }
    Method m = class_getInstanceMethod(object_getClass(dashboard), sel);
    if (!m) {
        return zero;
    }
    char *ret = method_copyReturnType(m);
    if (!ret) {
        return zero;
    }
    BOOL isInsets = (strncmp(ret, "{UIEdgeInsets", 13) == 0);
    free(ret);
    if (!isInsets) {
        return zero;
    }
    @try {
        return ((UIEdgeInsets (*)(id, SEL))objc_msgSend)(dashboard, sel);
    } @catch (NSException *ex) {
        (void)ex;
        return zero;
    }
}

static CGFloat cpvn_dashboard_window_level(id dashboard, NSString *selName, BOOL *outFound) {
    if (outFound) *outFound = NO;
    if (!dashboard || !selName) {
        return 0.0;
    }
    SEL sel = NSSelectorFromString(selName);
    if (!sel || ![dashboard respondsToSelector:sel]) {
        return 0.0;
    }
    @try {
        id win = ((id (*)(id, SEL))objc_msgSend)(dashboard, sel);
        if ([win isKindOfClass:[UIWindow class]]) {
            if (outFound) *outFound = YES;
            return ((UIWindow *)win).windowLevel;
        }
    } @catch (NSException *ex) {
        (void)ex;
    }
    return 0.0;
}

static CGFloat cpvn_compute_hud_window_level(id dashboard, CGFloat *outStatusLvl, CGFloat *outNotifLvl) {
    BOOL hasStatus = NO;
    BOOL hasNotif = NO;
    CGFloat statusLvl = cpvn_dashboard_window_level(dashboard, @"statusBarWindow", &hasStatus);
    CGFloat notifLvl = cpvn_dashboard_window_level(dashboard, @"notificationWindow", &hasNotif);
    if (outStatusLvl) *outStatusLvl = hasStatus ? statusLvl : -1.0;
    if (outNotifLvl) *outNotifLvl = hasNotif ? notifLvl : -1.0;
    CGFloat base = UIWindowLevelStatusBar + 100.0;
    CGFloat ref = MAX(hasStatus ? statusLvl : 0.0, hasNotif ? notifLvl : 0.0);
    CGFloat target = MAX(base, ref + 20.0);
    if (target > 2500.0) {
        target = 2500.0;
    }
    return target;
}

static BOOL cpvn_app_info_has_carplay_declaration(id info) {
    if (!info) {
        return NO;
    }
    SEL declSel = NSSelectorFromString(@"carPlayDeclaration");
    if (declSel && [info respondsToSelector:declSel]) {
        @try {
            id decl = ((id (*)(id, SEL))objc_msgSend)(info, declSel);
            return decl != nil;
        } @catch (NSException *ex) {
            (void)ex;
        }
    }
    return NO;
}

static BOOL cpvn_app_info_can_display(id envCfg, SEL policySel, id info) {
    if (!envCfg || !policySel || !info || ![envCfg respondsToSelector:policySel]) {
        return NO;
    }
    @try {
        id policy = ((id (*)(id, SEL, id))objc_msgSend)(envCfg, policySel, info);
        BOOL canDisplay = NO;
        return (policy && cpvn_query_bool_getter(policy, @"canDisplayOnCarScreen", &canDisplay) && canDisplay);
    } @catch (NSException *ex) {
        (void)ex;
        return NO;
    }
}

static BOOL cpvn_app_info_is_cb_bridged(id info) {
    BOOL val = NO;
    if (info && cpvn_query_bool_getter(info, @"CBBridged", &val)) {
        return val;
    }
    return NO;
}

static NSString *cpvn_app_info_bundle_id(id info) {
    if (!info) {
        return nil;
    }
    SEL bidSel = NSSelectorFromString(@"bundleIdentifier");
    if (bidSel && [info respondsToSelector:bidSel]) {
        @try {
            id bid = ((id (*)(id, SEL))objc_msgSend)(info, bidSel);
            if ([bid isKindOfClass:[NSString class]]) {
                NSString *s = (NSString *)bid;
                if (s.length > 0) {
                    return s;
                }
            }
        } @catch (NSException *ex) {
            (void)ex;
        }
    }
    return nil;
}

static NSString *cpvn_app_info_display_name(id info) {
    if (!info) {
        return @"";
    }
    SEL dnSel = NSSelectorFromString(@"displayName");
    if (dnSel && [info respondsToSelector:dnSel]) {
        @try {
            id dn = ((id (*)(id, SEL))objc_msgSend)(info, dnSel);
            if ([dn isKindOfClass:[NSString class]]) {
                return (NSString *)dn;
            }
        } @catch (NSException *ex) {
            (void)ex;
        }
    }
    return @"";
}

static NSArray *cpvn_all_installed_carplay_apps(id appLib) {
    if (!appLib) {
        return nil;
    }
    SEL allSel = NSSelectorFromString(@"allInstalledApplications");
    if (!allSel || ![appLib respondsToSelector:allSel]) {
        return nil;
    }
    @try {
        id res = ((id (*)(id, SEL))objc_msgSend)(appLib, allSel);
        if ([res isKindOfClass:[NSArray class]]) {
            return (NSArray *)res;
        }
        if ([res isKindOfClass:[NSSet class]]) {
            return [(NSSet *)res allObjects];
        }
    } @catch (NSException *ex) {
        (void)ex;
    }
    return nil;
}

static void cpvn_collect_bundle_keys(id obj, NSMutableSet<NSString *> *outSet, int depth) {
    if (!obj || depth > 3) {
        return;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)obj;
        for (id k in d) {
            if ([k isKindOfClass:[NSString class]]) {
                NSString *ks = (NSString *)k;
                if ([ks rangeOfString:@"."].location != NSNotFound && ks.length >= 6 && ks.length <= 128) {
                    [outSet addObject:ks];
                }
            }
            id v = d[k];
            if ([v isKindOfClass:[NSDictionary class]] || [v isKindOfClass:[NSArray class]]) {
                cpvn_collect_bundle_keys(v, outSet, depth + 1);
            }
        }
    } else if ([obj isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)obj) {
            if ([item isKindOfClass:[NSString class]]) {
                NSString *s = (NSString *)item;
                if ([s rangeOfString:@"."].location != NSNotFound && s.length >= 6 && s.length <= 128 && [s rangeOfString:@" "].location == NSNotFound) {
                    [outSet addObject:s];
                }
            } else if ([item isKindOfClass:[NSDictionary class]]) {
                cpvn_collect_bundle_keys(item, outSet, depth + 1);
            }
        }
    }
}

static NSDictionary<NSString *, id> *cpvn_scan_carbridge_plists(NSMutableSet<NSString *> *outBridgedBundles) {
    NSMutableDictionary<NSString *, id> *result = [NSMutableDictionary dictionary];
    NSArray<NSString *> *prefsDirs = @[
        @"/var/mobile/Library/Preferences",
        @"/var/jb/var/mobile/Library/Preferences"
    ];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *prefsDir in prefsDirs) {
        NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:prefsDir error:nil];
        if (!items) {
            continue;
        }
        for (NSString *name in items) {
            NSString *lower = [name lowercaseString];
            if (![lower hasSuffix:@".plist"]) {
                continue;
            }
            if (![lower hasPrefix:@"com.leftyfl1p.carbridge"] && ![lower hasPrefix:@"com.bvn.carbridge"]) {
                continue;
            }
            NSString *full = [prefsDir stringByAppendingPathComponent:name];
            NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:full];
            if (![dict isKindOfClass:[NSDictionary class]]) {
                continue;
            }
            NSMutableSet<NSString *> *foundBundles = [NSMutableSet set];
            cpvn_collect_bundle_keys(dict, foundBundles, 0);
            if (outBridgedBundles) {
                [outBridgedBundles unionSet:foundBundles];
            }
            NSArray<NSString *> *topKeys = [[dict allKeys] sortedArrayUsingSelector:@selector(compare:)];
            NSArray<NSString *> *bundleKeys = [[foundBundles allObjects] sortedArrayUsingSelector:@selector(compare:)];
            NSMutableArray<NSString *> *safeTop = [NSMutableArray array];
            for (id tk in topKeys) {
                if ([tk isKindOfClass:[NSString class]]) {
                    [safeTop addObject:(NSString *)tk];
                }
            }
            result[full] = @{
                @"top_level_keys": safeTop,
                @"bridged_keys": bundleKeys
            };
        }
    }
    return result;
}

static NSArray<NSString *> *cpvn_url_handler_bundle_ids(NSString *scheme) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSURL *probeURL = [NSURL URLWithString:[NSString stringWithFormat:@"%@://", scheme]];
    if (!probeURL) {
        return out;
    }
    id workspace = cpvn_shared_instance(@"LSApplicationWorkspace", @"defaultWorkspace");
    SEL availSel = NSSelectorFromString(@"applicationsAvailableForOpeningURL:");
    if (!workspace || !availSel || ![workspace respondsToSelector:availSel]) {
        return out;
    }
    @try {
        NSArray *candidates = ((NSArray *(*)(id, SEL, id))objc_msgSend)(workspace, availSel, probeURL);
        SEL bidSel = NSSelectorFromString(@"bundleIdentifier");
        if ([candidates isKindOfClass:[NSArray class]] && bidSel) {
            for (id proxy in candidates) {
                if (proxy && [proxy respondsToSelector:bidSel]) {
                    id bidObj = ((id (*)(id, SEL))objc_msgSend)(proxy, bidSel);
                    if ([bidObj isKindOfClass:[NSString class]]) {
                        [out addObject:(NSString *)bidObj];
                    }
                }
            }
        }
    } @catch (NSException *ex) { (void)ex; }
    return out;
}

/* ---- CarPlay Voice HUD Overlay (passive non-key floating pill) ---- */
@interface CPVNHudWindow : UIWindow
@end

@implementation CPVNHudWindow
- (BOOL)_canBecomeKeyWindow {
    return NO;
}
- (BOOL)canBecomeFocused {
    return NO;
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    (void)point;
    (void)event;
    return nil;
}
@end

@interface CPVNHudController : NSObject
@property (nonatomic, strong, nullable) CPVNHudWindow *window;
@property (nonatomic, weak, nullable) UIWindowScene *attachedScene;
@property (nonatomic, strong, nullable) UIView *pillView;
@property (nonatomic, strong, nullable) UIVisualEffectView *blurView;
@property (nonatomic, strong, nullable) UIView *barsContainer;
@property (nonatomic, strong, nullable) NSArray<UIView *> *waveBars;
@property (nonatomic, strong, nullable) UIImageView *statusIconView;
@property (nonatomic, strong, nullable) UIView *statusDotView;
@property (nonatomic, strong, nullable) UILabel *titleLabel;
@property (nonatomic, strong, nullable) UILabel *subtitleLabel;
@property (nonatomic, assign) uint64_t lastSeq;
@property (nonatomic, assign) uint64_t timerGen;
@property (nonatomic, assign) BOOL visible;
+ (instancetype)shared;
- (void)applyPayload:(NSDictionary *)payload;
- (void)hideAnimated;
@end

static UIColor *cpvn_hud_accent_color(NSString *phase) {
    if ([phase isEqualToString:@"listening"]) {
        return [UIColor colorWithRed:0.0/255.0 green:212.0/255.0 blue:255.0/255.0 alpha:1.0];
    }
    if ([phase isEqualToString:@"processing"]) {
        return [UIColor colorWithRed:255.0/255.0 green:176.0/255.0 blue:32.0/255.0 alpha:1.0];
    }
    if ([phase isEqualToString:@"result"]) {
        return [UIColor colorWithRed:34.0/255.0 green:197.0/255.0 blue:94.0/255.0 alpha:1.0];
    }
    if ([phase isEqualToString:@"error"]) {
        return [UIColor colorWithRed:249.0/255.0 green:115.0/255.0 blue:22.0/255.0 alpha:1.0];
    }
    return [UIColor colorWithRed:0.0/255.0 green:212.0/255.0 blue:255.0/255.0 alpha:1.0];
}

static NSString *cpvn_hud_symbol_name(NSString *phase) {
    if ([phase isEqualToString:@"processing"]) return @"ellipsis";
    if ([phase isEqualToString:@"result"]) return @"checkmark.circle.fill";
    if ([phase isEqualToString:@"error"]) return @"exclamationmark.triangle.fill";
    return nil;
}

@implementation CPVNHudController

+ (instancetype)shared {
    static CPVNHudController *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[CPVNHudController alloc] init];
    });
    return inst;
}

- (void)teardownWindow {
    if (self.window) {
        self.window.hidden = YES;
        self.window.rootViewController = nil;
        self.window = nil;
    }
    self.attachedScene = nil;
    self.pillView = nil;
    self.blurView = nil;
    self.barsContainer = nil;
    self.waveBars = nil;
    self.statusIconView = nil;
    self.statusDotView = nil;
    self.titleLabel = nil;
    self.subtitleLabel = nil;
    self.visible = NO;
}

- (BOOL)ensureWindowForDashboard:(id)dashboard {
    UIWindowScene *scene = cpvn_carplay_window_scene(dashboard);
    if (!scene) {
        return NO;
    }
    if (self.window && self.attachedScene != scene) {
        cpvn_log(@"HUD scene changed; rebuilding window");
        [self teardownWindow];
    }
    CGFloat targetLevel = cpvn_compute_hud_window_level(dashboard, NULL, NULL);
    if (!self.window) {
        CGRect bounds = scene.coordinateSpace.bounds;
        if (CGRectIsEmpty(bounds) && scene.screen) {
            bounds = scene.screen.bounds;
        }
        if (CGRectIsEmpty(bounds)) {
            return NO;
        }
        CPVNHudWindow *win = [[CPVNHudWindow alloc] initWithWindowScene:scene];
        win.frame = bounds;
        win.backgroundColor = [UIColor clearColor];
        win.opaque = NO;
        win.userInteractionEnabled = NO;
        win.windowLevel = targetLevel;
        win.hidden = YES;

        UIViewController *vc = [[UIViewController alloc] init];
        vc.view.backgroundColor = [UIColor clearColor];
        vc.view.userInteractionEnabled = NO;
        win.rootViewController = vc;

        UIView *pill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 60)];
        pill.backgroundColor = [UIColor clearColor];
        pill.layer.cornerRadius = 18.0;
        pill.layer.borderWidth = 1.5;
        pill.layer.borderColor = cpvn_hud_accent_color(@"listening").CGColor;
        pill.layer.shadowColor = [UIColor blackColor].CGColor;
        pill.layer.shadowOpacity = 0.40f;
        pill.layer.shadowRadius = 12.0;
        pill.layer.shadowOffset = CGSizeMake(0.0, 4.0);
        pill.userInteractionEnabled = NO;
        pill.alpha = 0.0;

        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark];
        UIVisualEffectView *blurView = [[UIVisualEffectView alloc] initWithEffect:blur];
        blurView.frame = pill.bounds;
        blurView.layer.cornerRadius = 18.0;
        blurView.clipsToBounds = YES;
        blurView.userInteractionEnabled = NO;
        [pill addSubview:blurView];

        UIView *barsContainer = [[UIView alloc] initWithFrame:CGRectMake(14.0, 17.0, 26.0, 26.0)];
        barsContainer.userInteractionEnabled = NO;
        NSMutableArray<UIView *> *bars = [NSMutableArray arrayWithCapacity:4];
        for (NSInteger i = 0; i < 4; i++) {
            UIView *bar = [[UIView alloc] initWithFrame:CGRectMake((CGFloat)i * 6.5, 10.0, 4.0, 6.0)];
            bar.backgroundColor = cpvn_hud_accent_color(@"listening");
            bar.layer.cornerRadius = 2.0;
            [barsContainer addSubview:bar];
            [bars addObject:bar];
        }
        [blurView.contentView addSubview:barsContainer];

        UIImageView *iconView = [[UIImageView alloc] initWithFrame:CGRectMake(14.0, 17.0, 26.0, 26.0)];
        iconView.contentMode = UIViewContentModeScaleAspectFit;
        iconView.hidden = YES;
        [blurView.contentView addSubview:iconView];

        UIView *dotView = [[UIView alloc] initWithFrame:CGRectMake(21.0, 24.0, 12.0, 12.0)];
        dotView.layer.cornerRadius = 6.0;
        dotView.hidden = YES;
        [blurView.contentView addSubview:dotView];

        UILabel *titleLbl = [[UILabel alloc] initWithFrame:CGRectZero];
        titleLbl.font = [UIFont boldSystemFontOfSize:15.0];
        titleLbl.textColor = [UIColor whiteColor];
        titleLbl.numberOfLines = 1;
        titleLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [blurView.contentView addSubview:titleLbl];

        UILabel *subLbl = [[UILabel alloc] initWithFrame:CGRectZero];
        subLbl.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular];
        subLbl.textColor = [UIColor colorWithWhite:0.86 alpha:1.0];
        subLbl.numberOfLines = 2;
        subLbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [blurView.contentView addSubview:subLbl];

        [vc.view addSubview:pill];

        self.window = win;
        self.attachedScene = scene;
        self.pillView = pill;
        self.blurView = blurView;
        self.barsContainer = barsContainer;
        self.waveBars = bars;
        self.statusIconView = iconView;
        self.statusDotView = dotView;
        self.titleLabel = titleLbl;
        self.subtitleLabel = subLbl;
    } else {
        self.window.windowLevel = targetLevel;
        CGRect bounds = scene.coordinateSpace.bounds;
        if (!CGRectIsEmpty(bounds) && !CGRectEqualToRect(self.window.frame, bounds)) {
            self.window.frame = bounds;
        }
    }
    return YES;
}

- (void)layoutForDashboard:(id)dashboard title:(NSString *)title subtitle:(NSString *)subtitle {
    if (!self.window || !self.pillView || !self.blurView) {
        return;
    }
    CGRect bounds = self.window.bounds;
    UIEdgeInsets insets = cpvn_dashboard_status_bar_insets(dashboard);
    if (insets.left < 0 || insets.left > bounds.size.width * 0.4) insets.left = 0;
    if (insets.right < 0 || insets.right > bounds.size.width * 0.4) insets.right = 0;
    if (insets.top < 0 || insets.top > bounds.size.height * 0.4) insets.top = 0;
    if (insets.bottom < 0 || insets.bottom > bounds.size.height * 0.4) insets.bottom = 0;
    CGRect usable = UIEdgeInsetsInsetRect(bounds, insets);
    if (usable.size.width < 160.0 || usable.size.height < 100.0) {
        usable = bounds;
    }

    CGFloat pillWidth = MIN(MAX(usable.size.width - 28.0, 200.0), 460.0);
    CGFloat textLeft = 50.0;
    CGFloat textWidth = MAX(pillWidth - textLeft - 14.0, 120.0);

    self.titleLabel.text = title ?: @"";
    self.subtitleLabel.text = subtitle ?: @"";

    CGSize titleFit = [self.titleLabel sizeThatFits:CGSizeMake(textWidth, 24.0)];
    CGFloat titleH = MIN(MAX(ceil(titleFit.height), 19.0), 22.0);
    CGFloat subH = 0.0;
    if (subtitle.length > 0) {
        CGSize subFit = [self.subtitleLabel sizeThatFits:CGSizeMake(textWidth, 40.0)];
        subH = MIN(MAX(ceil(subFit.height), 16.0), 34.0);
    }

    CGFloat contentH = titleH + (subH > 0.0 ? (2.0 + subH) : 0.0);
    CGFloat pillHeight = MIN(MAX(contentH + 18.0, 56.0), 78.0);
    CGFloat pillX = usable.origin.x + floor((usable.size.width - pillWidth) * 0.5);
    CGFloat pillY = usable.origin.y + 12.0;

    CGRect targetFrame = CGRectMake(pillX, pillY, pillWidth, pillHeight);
    self.pillView.transform = CGAffineTransformIdentity;
    self.pillView.frame = targetFrame;
    self.blurView.frame = self.pillView.bounds;

    CGFloat midY = floor(pillHeight * 0.5);
    self.barsContainer.frame = CGRectMake(14.0, midY - 13.0, 26.0, 26.0);
    self.statusIconView.frame = CGRectMake(14.0, midY - 13.0, 26.0, 26.0);
    self.statusDotView.frame = CGRectMake(21.0, midY - 6.0, 12.0, 12.0);

    CGFloat textTop = floor((pillHeight - contentH) * 0.5);
    self.titleLabel.frame = CGRectMake(textLeft, textTop, textWidth, titleH);
    self.subtitleLabel.frame = CGRectMake(textLeft, textTop + titleH + 2.0, textWidth, subH);
    self.subtitleLabel.hidden = (subH <= 0.0);
}

- (void)updateWaveBarsForLevel:(double)level accent:(UIColor *)accent {
    if (self.waveBars.count != 4) {
        return;
    }
    static const CGFloat kWeights[4] = { 0.65, 1.00, 0.82, 0.55 };
    double clamped = level;
    if (!isfinite(clamped) || clamped < 0.0) clamped = 0.0;
    if (clamped > 1.0) clamped = 1.0;
    CGFloat jitter = (CGFloat)((arc4random_uniform(20)) / 100.0);
    [UIView animateWithDuration:0.10
                          delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                     animations:^{
                         for (NSUInteger i = 0; i < 4; i++) {
                             CGFloat frac = (CGFloat)clamped * kWeights[i];
                             if (i % 2 == 0) frac += jitter * 0.4;
                             if (frac > 1.0) frac = 1.0;
                             CGFloat barH = 5.0 + frac * 19.0;
                             UIView *bar = self.waveBars[i];
                             bar.backgroundColor = accent;
                             bar.frame = CGRectMake((CGFloat)i * 6.5, (26.0 - barH) * 0.5, 4.0, barH);
                         }
                     }
                     completion:nil];
}

- (void)hideAnimated {
    if (!self.window || !self.pillView || !self.visible) {
        if (self.window) {
            self.window.hidden = YES;
        }
        self.visible = NO;
        return;
    }
    uint64_t hideGen = self.timerGen;
    self.visible = NO;
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.22
                          delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                     animations:^{
                         __strong typeof(weakSelf) s = weakSelf;
                         if (!s || s.timerGen != hideGen) return;
                         s.pillView.alpha = 0.0;
                         s.pillView.transform = CGAffineTransformMakeTranslation(0.0, -8.0);
                     }
                     completion:^(BOOL finished) {
                         (void)finished;
                         __strong typeof(weakSelf) s = weakSelf;
                         if (!s || s.timerGen != hideGen) return;
                         if (!s.visible) {
                             s.window.hidden = YES;
                             s.pillView.transform = CGAffineTransformIdentity;
                         }
                     }];
}

- (void)scheduleAutoHideAfterMs:(int)ms forGen:(uint64_t)gen {
    if (ms <= 0) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * (int64_t)NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{
                       __strong typeof(weakSelf) s = weakSelf;
                       if (!s || s.timerGen != gen) return;
                       [s hideAnimated];
                   });
}

- (void)applyPayload:(NSDictionary *)payload {
    if (![payload isKindOfClass:[NSDictionary class]]) {
        return;
    }
    id seqObj = payload[@"seq"];
    uint64_t incomingSeq = [seqObj respondsToSelector:@selector(unsignedLongLongValue)] ? [seqObj unsignedLongLongValue] : 0ULL;
    if (incomingSeq == 0ULL) {
        return;
    }
    /* Drop minor out-of-order updates while allowing daemon restarts (large seq jump) */
    if (self.lastSeq != 0ULL && incomingSeq < self.lastSeq && (self.lastSeq - incomingSeq) < 64ULL) {
        return;
    }
    self.lastSeq = incomingSeq;
    self.timerGen += 1ULL;
    uint64_t gen = self.timerGen;

    NSString *phase = [payload[@"phase"] isKindOfClass:[NSString class]] ? [(NSString *)payload[@"phase"] lowercaseString] : @"hide";
    if ([phase isEqualToString:@"hide"]) {
        [self hideAnimated];
        return;
    }

    cpvn_prefs_t prefs = cpvn_load_prefs();
    if (!prefs.hudEnabled) {
        [self hideAnimated];
        return;
    }

    id dashboard = cpvn_carplay_dashboard_instance();
    if (![self ensureWindowForDashboard:dashboard]) {
        return;
    }

    NSString *title = [payload[@"title"] isKindOfClass:[NSString class]] ? (NSString *)payload[@"title"] : @"";
    NSString *subtitle = [payload[@"subtitle"] isKindOfClass:[NSString class]] ? (NSString *)payload[@"subtitle"] : @"";
    double level = [payload[@"level"] respondsToSelector:@selector(doubleValue)] ? [payload[@"level"] doubleValue] : 0.0;
    int autoHideMs = [payload[@"auto_hide_ms"] respondsToSelector:@selector(intValue)] ? [payload[@"auto_hide_ms"] intValue] : 0;
    if (autoHideMs < 0) autoHideMs = 0;
    if (autoHideMs > 15000) autoHideMs = 15000;

    UIColor *accent = cpvn_hud_accent_color(phase);
    self.pillView.layer.borderColor = accent.CGColor;

    BOOL isListening = [phase isEqualToString:@"listening"];
    self.barsContainer.hidden = !isListening;
    if (isListening) {
        self.statusIconView.hidden = YES;
        self.statusDotView.hidden = YES;
        [self updateWaveBarsForLevel:level accent:accent];
    } else {
        NSString *symName = cpvn_hud_symbol_name(phase);
        UIImage *img = symName ? [UIImage systemImageNamed:symName] : nil;
        if (img) {
            self.statusIconView.image = img;
            self.statusIconView.tintColor = accent;
            self.statusIconView.hidden = NO;
            self.statusDotView.hidden = YES;
        } else {
            self.statusIconView.hidden = YES;
            self.statusDotView.backgroundColor = accent;
            self.statusDotView.hidden = NO;
        }
    }

    BOOL wasVisible = self.visible;
    [self layoutForDashboard:dashboard title:title subtitle:subtitle];
    self.window.hidden = NO;
    self.visible = YES;

    if (!wasVisible) {
        self.pillView.alpha = 0.0;
        self.pillView.transform = CGAffineTransformMakeTranslation(0.0, -10.0);
        __weak typeof(self) weakSelf = self;
        [UIView animateWithDuration:0.18
                              delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                         animations:^{
                             __strong typeof(weakSelf) s = weakSelf;
                             if (!s || s.timerGen != gen) return;
                             s.pillView.alpha = 1.0;
                             s.pillView.transform = CGAffineTransformIdentity;
                         }
                         completion:nil];
    } else {
        self.pillView.alpha = 1.0;
        self.pillView.transform = CGAffineTransformIdentity;
    }

    if (autoHideMs > 0) {
        [self scheduleAutoHideAfterMs:autoHideMs forGen:gen];
    } else {
        /* Hard 15-second safety auto-hide so HUD never sticks if daemon exits */
        [self scheduleAutoHideAfterMs:15000 forGen:gen];
    }
}

@end

static uint64_t cpvn_execute_go_dashboard(uint64_t seq, const char *sourceTag);

/* ---- CarPlay Aero Mic Glass Floating Bubble (v0.5.1, compact 2/3 diameter) ---- */
static const CGFloat kCPVNBubbleWinSize = 44.0;
static const CGFloat kCPVNBubbleSize = 34.0;
static const CGFloat kCPVNBubbleInset = 5.0;
static const CGFloat kCPVNBubbleEdgeInset = 4.0;
static const CGFloat kCPVNBubbleDockPad = 6.0;
static const CGFloat kCPVNBubbleDefaultYRatio = 0.42;
static const CGFloat kCPVNBubbleIdleAlpha = 0.50;
static const NSTimeInterval kCPVNBubbleIdleDimDelaySec = 4.0;
static const NSTimeInterval kCPVNBubbleOptimisticListenSec = 3.5;
static const NSTimeInterval kCPVNBubbleLongPressSec = 0.65;

static UIColor *cpvn_kodo_soul_red(void) {
    return [UIColor colorWithRed:217.0/255.0 green:30.0/255.0 blue:54.0/255.0 alpha:1.0];
}

static UIColor *cpvn_bubble_silver_rim(void) {
    return [UIColor colorWithRed:218.0/255.0 green:224.0/255.0 blue:234.0/255.0 alpha:0.45];
}

static UIColor *cpvn_bubble_emerald(void) {
    return [UIColor colorWithRed:34.0/255.0 green:197.0/255.0 blue:94.0/255.0 alpha:1.0];
}

static UIColor *cpvn_bubble_orange(void) {
    return [UIColor colorWithRed:249.0/255.0 green:115.0/255.0 blue:22.0/255.0 alpha:1.0];
}

static UIColor *cpvn_bubble_amber(void) {
    return [UIColor colorWithRed:255.0/255.0 green:176.0/255.0 blue:32.0/255.0 alpha:1.0];
}

static UIColor *cpvn_bubble_cyan(void) {
    return [UIColor colorWithRed:0.0/255.0 green:212.0/255.0 blue:255.0/255.0 alpha:1.0];
}

static CGRect cpvn_safe_usable_rect(CGRect bounds, id dashboard) {
    UIEdgeInsets insets = cpvn_dashboard_status_bar_insets(dashboard);
    if (insets.left < 0.0 || insets.left > bounds.size.width * 0.4) insets.left = 0.0;
    if (insets.right < 0.0 || insets.right > bounds.size.width * 0.4) insets.right = 0.0;
    if (insets.top < 0.0 || insets.top > bounds.size.height * 0.4) insets.top = 0.0;
    if (insets.bottom < 0.0 || insets.bottom > bounds.size.height * 0.4) insets.bottom = 0.0;
    CGRect usable = UIEdgeInsetsInsetRect(bounds, insets);
    if (usable.size.width < 160.0 || usable.size.height < 100.0) {
        return bounds;
    }
    return usable;
}

static BOOL cpvn_bubble_write_pos_file(const char *dstPath, NSData *json) {
    if (!dstPath || !json || json.length == 0) {
        return NO;
    }
    char tmpPath[256];
    int n = snprintf(tmpPath, sizeof(tmpPath), "%s.%d.tmp", dstPath, (int)getpid());
    if (n <= 0 || (size_t)n >= sizeof(tmpPath)) {
        return NO;
    }
    int fd = open(tmpPath, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (fd < 0) {
        return NO;
    }
    ssize_t written = write(fd, json.bytes, json.length);
    close(fd);
    if (written != (ssize_t)json.length) {
        (void)unlink(tmpPath);
        return NO;
    }
    (void)chmod(tmpPath, 0644);
    if (rename(tmpPath, dstPath) != 0) {
        (void)unlink(tmpPath);
        return NO;
    }
    return YES;
}

static BOOL cpvn_bubble_save_pos(BOOL isRightEdge, CGFloat yRatio) {
    if (!isfinite(yRatio)) yRatio = kCPVNBubbleDefaultYRatio;
    if (yRatio < 0.0) yRatio = 0.0;
    if (yRatio > 1.0) yRatio = 1.0;
    NSDictionary *dict = @{
        @"edge": isRightEdge ? @"right" : @"left",
        @"y_ratio": @((double)yRatio)
    };
    NSData *json = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
    if (!json || json.length == 0 || json.length > CPVN_BUBBLE_POS_MAX_BYTES) {
        return NO;
    }
    if (cpvn_bubble_write_pos_file(CPVN_BUBBLE_POS_PREFS_PATH, json)) {
        return YES;
    }
    return cpvn_bubble_write_pos_file(CPVN_BUBBLE_POS_TMP_PATH, json);
}

static void cpvn_bubble_load_pos(BOOL *outRightEdge, CGFloat *outYRatio) {
    BOOL isRight = YES;
    CGFloat yRatio = kCPVNBubbleDefaultYRatio;
    const char *candidates[2] = { CPVN_BUBBLE_POS_PREFS_PATH, CPVN_BUBBLE_POS_TMP_PATH };
    for (int i = 0; i < 2; i++) {
        int fd = open(candidates[i], O_RDONLY | O_NOFOLLOW);
        if (fd < 0) {
            continue;
        }
        struct stat st;
        if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 || (uint64_t)st.st_size > CPVN_BUBBLE_POS_MAX_BYTES) {
            close(fd);
            continue;
        }
        char buf[CPVN_BUBBLE_POS_MAX_BYTES + 1];
        size_t total = 0;
        while (total < CPVN_BUBBLE_POS_MAX_BYTES) {
            ssize_t r = read(fd, buf + total, CPVN_BUBBLE_POS_MAX_BYTES - total);
            if (r <= 0) break;
            total += (size_t)r;
        }
        close(fd);
        if (total == 0) {
            continue;
        }
        NSData *data = [NSData dataWithBytes:buf length:total];
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([obj isKindOfClass:[NSDictionary class]]) {
            NSDictionary *dict = (NSDictionary *)obj;
            id edgeObj = dict[@"edge"];
            if ([edgeObj isKindOfClass:[NSString class]]) {
                NSString *edgeStr = [(NSString *)edgeObj lowercaseString];
                if ([edgeStr isEqualToString:@"left"]) {
                    isRight = NO;
                } else if ([edgeStr isEqualToString:@"right"]) {
                    isRight = YES;
                }
            }
            id yObj = dict[@"y_ratio"] ?: dict[@"y_frac"];
            if ([yObj respondsToSelector:@selector(doubleValue)]) {
                double v = [yObj doubleValue];
                if (isfinite(v)) {
                    if (v < 0.0) v = 0.0;
                    if (v > 1.0) v = 1.0;
                    yRatio = (CGFloat)v;
                }
            }
            break;
        }
    }
    if (outRightEdge) *outRightEdge = isRight;
    if (outYRatio) *outYRatio = yRatio;
}

@interface CPVNBubbleWindow : UIWindow
@property (nonatomic, weak, nullable) UIView *bubbleView;
@end

@implementation CPVNBubbleWindow
- (BOOL)_canBecomeKeyWindow {
    return NO;
}
- (BOOL)canBecomeFocused {
    return NO;
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || !self.bubbleView || self.bubbleView.hidden || self.bubbleView.alpha < 0.05) {
        return nil;
    }
    CGPoint localPt = [self convertPoint:point toView:self.bubbleView];
    if ([self.bubbleView pointInside:localPt withEvent:event]) {
        return self.bubbleView;
    }
    return nil;
}
@end

@interface CPVNBubbleController : NSObject
@property (nonatomic, strong, nullable) CPVNBubbleWindow *window;
@property (nonatomic, weak, nullable) UIWindowScene *attachedScene;
@property (nonatomic, strong, nullable) UIView *bubbleView;
@property (nonatomic, strong, nullable) UIVisualEffectView *blurView;
@property (nonatomic, strong, nullable) CAShapeLayer *rimLayer;
@property (nonatomic, strong, nullable) CAShapeLayer *haloRingLayer;
@property (nonatomic, strong, nullable) CAGradientLayer *glowRingLayer;
@property (nonatomic, strong, nullable) UIView *spinnerHostView;
@property (nonatomic, strong, nullable) CAShapeLayer *spinnerAmberLayer;
@property (nonatomic, strong, nullable) CAShapeLayer *spinnerSilverLayer;
@property (nonatomic, strong, nullable) NSArray<CAShapeLayer *> *waveArcLayers;
@property (nonatomic, strong, nullable) CAShapeLayer *micCapsuleLayer;
@property (nonatomic, strong, nullable) CAShapeLayer *micCradleLayer;
@property (nonatomic, strong, nullable) UIView *statusDotView;
@property (nonatomic, assign) BOOL posLoaded;
@property (nonatomic, assign) BOOL isRightEdge;
@property (nonatomic, assign) CGFloat yFrac;
@property (nonatomic, assign) CGPoint dragStartCenter;
@property (nonatomic, assign) CGPoint dragStartScenePt;
@property (nonatomic, assign) BOOL isDragging;
@property (nonatomic, assign) uint64_t lastHudSeq;
@property (nonatomic, assign) uint64_t stateGen;
@property (nonatomic, copy) NSString *phase;
@property (nonatomic, assign) double listeningEnteredSec;
@property (nonatomic, assign) BOOL observersRegistered;
+ (instancetype)shared;
- (void)stopSpinnerAnimation;
- (void)stopHaloPulseAnimation;
- (void)applySavedPositionAnimated:(BOOL)animated dashboard:(nullable id)dashboard;
- (void)ensureVisibleIfEnabled;
- (void)applyHudPayload:(NSDictionary *)payload;
- (void)registerSceneObservers;
@end

@implementation CPVNBubbleController

+ (instancetype)shared {
    static CPVNBubbleController *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[CPVNBubbleController alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _phase = @"idle";
        _isRightEdge = YES;
        _yFrac = kCPVNBubbleDefaultYRatio;
        _listeningEnteredSec = 0.0;
    }
    return self;
}

- (void)teardownWindow {
    [self stopSpinnerAnimation];
    [self stopHaloPulseAnimation];
    if (self.window) {
        self.window.hidden = YES;
        self.window.bubbleView = nil;
        self.window.rootViewController = nil;
        self.window = nil;
    }
    self.attachedScene = nil;
    self.bubbleView = nil;
    self.blurView = nil;
    self.rimLayer = nil;
    self.haloRingLayer = nil;
    self.glowRingLayer = nil;
    self.spinnerHostView = nil;
    self.spinnerAmberLayer = nil;
    self.spinnerSilverLayer = nil;
    self.waveArcLayers = nil;
    self.micCapsuleLayer = nil;
    self.micCradleLayer = nil;
    self.statusDotView = nil;
}

- (void)buildVectorMicLayersInView:(UIView *)host {
    UIColor *micWhite = [UIColor colorWithRed:245.0/255.0 green:247.0/255.0 blue:250.0/255.0 alpha:1.0];
    const CGFloat s = kCPVNBubbleSize / 50.0;
    const CGFloat cx = kCPVNBubbleSize * 0.5;

    CAShapeLayer *capsule = [CAShapeLayer layer];
    capsule.frame = host.bounds;
    UIBezierPath *capPath = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(21.25 * s, 11.5 * s, 7.5 * s, 13.0 * s) cornerRadius:3.75 * s];
    capsule.path = capPath.CGPath;
    capsule.fillColor = micWhite.CGColor;
    capsule.strokeColor = [UIColor clearColor].CGColor;
    [host.layer addSublayer:capsule];
    self.micCapsuleLayer = capsule;

    CAShapeLayer *cradle = [CAShapeLayer layer];
    cradle.frame = host.bounds;
    UIBezierPath *cPath = [UIBezierPath bezierPath];
    [cPath moveToPoint:CGPointMake(17.25 * s, 21.5 * s)];
    [cPath addArcWithCenter:CGPointMake(cx, 21.5 * s) radius:7.75 * s startAngle:(CGFloat)M_PI endAngle:0.0 clockwise:NO];
    [cPath moveToPoint:CGPointMake(cx, 29.25 * s)];
    [cPath addLineToPoint:CGPointMake(cx, 33.75 * s)];
    [cPath moveToPoint:CGPointMake(20.0 * s, 33.75 * s)];
    [cPath addLineToPoint:CGPointMake(30.0 * s, 33.75 * s)];
    cradle.path = cPath.CGPath;
    cradle.fillColor = [UIColor clearColor].CGColor;
    cradle.strokeColor = micWhite.CGColor;
    cradle.lineWidth = 1.45;
    cradle.lineCap = kCALineCapRound;
    cradle.lineJoin = kCALineJoinRound;
    [host.layer addSublayer:cradle];
    self.micCradleLayer = cradle;
}

- (CAShapeLayer *)makeWaveArcWithRadius:(CGFloat)radius
                             startAngle:(CGFloat)startAngle
                               endAngle:(CGFloat)endAngle
                                  color:(UIColor *)color
                              lineWidth:(CGFloat)lineWidth {
    CAShapeLayer *arc = [CAShapeLayer layer];
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(kCPVNBubbleSize * 0.5, kCPVNBubbleSize * 0.5 - 1.0)
                                                        radius:radius
                                                    startAngle:startAngle
                                                      endAngle:endAngle
                                                     clockwise:YES];
    arc.path = path.CGPath;
    arc.fillColor = [UIColor clearColor].CGColor;
    arc.strokeColor = color.CGColor;
    arc.lineWidth = lineWidth;
    arc.lineCap = kCALineCapRound;
    arc.opacity = 0.0f;
    return arc;
}

- (BOOL)ensureWindowForDashboard:(id)dashboard {
    UIWindowScene *scene = cpvn_carplay_window_scene(dashboard);
    if (!scene) {
        return NO;
    }
    if (self.window && self.attachedScene != scene) {
        cpvn_log(@"BUBBLE scene changed; rebuilding window");
        [self teardownWindow];
    }
    CGFloat targetLevel = cpvn_compute_hud_window_level(dashboard, NULL, NULL) - 2.0;
    if (!self.window) {
        CGRect bounds = scene.coordinateSpace.bounds;
        if (CGRectIsEmpty(bounds) && scene.screen) {
            bounds = scene.screen.bounds;
        }
        if (CGRectIsEmpty(bounds)) {
            return NO;
        }
        if (!self.posLoaded) {
            BOOL right = YES;
            CGFloat yf = kCPVNBubbleDefaultYRatio;
            cpvn_bubble_load_pos(&right, &yf);
            self.isRightEdge = right;
            self.yFrac = yf;
            self.posLoaded = YES;
        }

        /* Strictly compact 44x44 pt window: touches outside pass natively to CarPlay */
        CPVNBubbleWindow *win = [[CPVNBubbleWindow alloc] initWithWindowScene:scene];
        win.frame = CGRectMake(0.0, 0.0, kCPVNBubbleWinSize, kCPVNBubbleWinSize);
        win.backgroundColor = [UIColor clearColor];
        win.opaque = NO;
        win.userInteractionEnabled = YES;
        win.clipsToBounds = NO;
        win.windowLevel = targetLevel;
        win.hidden = YES;

        UIViewController *vc = [[UIViewController alloc] init];
        vc.view.frame = win.bounds;
        vc.view.backgroundColor = [UIColor clearColor];
        vc.view.userInteractionEnabled = YES;
        vc.view.clipsToBounds = NO;
        win.rootViewController = vc;

        /* Aero Mic Glass (34x34 pt circular smoked-glass disc centered at (5,5)) */
        UIView *bubble = [[UIView alloc] initWithFrame:CGRectMake(kCPVNBubbleInset, kCPVNBubbleInset, kCPVNBubbleSize, kCPVNBubbleSize)];
        bubble.backgroundColor = [UIColor clearColor];
        bubble.userInteractionEnabled = YES;
        bubble.exclusiveTouch = YES;
        bubble.alpha = kCPVNBubbleIdleAlpha;
        bubble.layer.shadowColor = [UIColor blackColor].CGColor;
        bubble.layer.shadowOpacity = 0.45f;
        bubble.layer.shadowRadius = 4.5;
        bubble.layer.shadowOffset = CGSizeMake(0.0, 1.5);
        bubble.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:bubble.bounds].CGPath;

        /* Pulsing Soul Red outer halo ring (fits inside 44x44 window with 5pt margin) */
        UIBezierPath *haloPath = [UIBezierPath bezierPathWithArcCenter:CGPointMake(kCPVNBubbleSize * 0.5, kCPVNBubbleSize * 0.5)
                                                                radius:(kCPVNBubbleSize * 0.5) + 1.8
                                                            startAngle:0.0
                                                              endAngle:(CGFloat)(2.0 * M_PI)
                                                             clockwise:YES];
        CAShapeLayer *haloRing = [CAShapeLayer layer];
        haloRing.frame = bubble.bounds;
        haloRing.path = haloPath.CGPath;
        haloRing.fillColor = [UIColor clearColor].CGColor;
        haloRing.strokeColor = cpvn_kodo_soul_red().CGColor;
        haloRing.lineWidth = 1.6;
        haloRing.opacity = 0.0f;
        [bubble.layer addSublayer:haloRing];

        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
        UIVisualEffectView *blurView = [[UIVisualEffectView alloc] initWithEffect:blur];
        blurView.frame = bubble.bounds;
        blurView.layer.cornerRadius = kCPVNBubbleSize * 0.5;
        blurView.clipsToBounds = YES;
        blurView.userInteractionEnabled = NO;
        [bubble addSubview:blurView];

        /* Dark smoked tint rgba(18,22,30,0.68) + subtle inner top highlight arc */
        UIView *tintView = [[UIView alloc] initWithFrame:bubble.bounds];
        tintView.backgroundColor = [UIColor colorWithRed:18.0/255.0 green:22.0/255.0 blue:30.0/255.0 alpha:0.68];
        tintView.userInteractionEnabled = NO;
        [blurView.contentView addSubview:tintView];

        CAShapeLayer *topHighlight = [CAShapeLayer layer];
        topHighlight.frame = bubble.bounds;
        UIBezierPath *hlPath = [UIBezierPath bezierPathWithArcCenter:CGPointMake(kCPVNBubbleSize * 0.5, kCPVNBubbleSize * 0.5)
                                                              radius:(kCPVNBubbleSize * 0.5) - 1.6
                                                          startAngle:(CGFloat)(M_PI * 1.18)
                                                            endAngle:(CGFloat)(M_PI * 1.82)
                                                           clockwise:YES];
        topHighlight.path = hlPath.CGPath;
        topHighlight.fillColor = [UIColor clearColor].CGColor;
        topHighlight.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.26].CGColor;
        topHighlight.lineWidth = 0.85;
        topHighlight.lineCap = kCALineCapRound;
        [tintView.layer addSublayer:topHighlight];

        /* Outer translucent satin silver rim rgba(218,224,234,0.45) 1.05pt */
        UIBezierPath *ringPath = [UIBezierPath bezierPathWithArcCenter:CGPointMake(kCPVNBubbleSize * 0.5, kCPVNBubbleSize * 0.5)
                                                                radius:(kCPVNBubbleSize * 0.5) - 0.55
                                                            startAngle:0.0
                                                              endAngle:(CGFloat)(2.0 * M_PI)
                                                             clockwise:YES];
        CAShapeLayer *rim = [CAShapeLayer layer];
        rim.frame = bubble.bounds;
        rim.path = ringPath.CGPath;
        rim.fillColor = [UIColor clearColor].CGColor;
        rim.strokeColor = cpvn_bubble_silver_rim().CGColor;
        rim.lineWidth = 1.05;
        [bubble.layer addSublayer:rim];

        /* Listening dual-color glow ring: Cyan (#00D4FF) -> Soul Red (#D91E36) */
        CAGradientLayer *glowRing = [CAGradientLayer layer];
        glowRing.frame = bubble.bounds;
        glowRing.colors = @[
            (id)cpvn_bubble_cyan().CGColor,
            (id)[UIColor colorWithRed:110.0/255.0 green:125.0/255.0 blue:185.0/255.0 alpha:0.95].CGColor,
            (id)cpvn_kodo_soul_red().CGColor
        ];
        glowRing.startPoint = CGPointMake(0.0, 0.35);
        glowRing.endPoint = CGPointMake(1.0, 0.65);
        CAShapeLayer *glowMask = [CAShapeLayer layer];
        glowMask.frame = bubble.bounds;
        glowMask.path = ringPath.CGPath;
        glowMask.fillColor = [UIColor clearColor].CGColor;
        glowMask.strokeColor = [UIColor whiteColor].CGColor;
        glowMask.lineWidth = 1.8;
        glowRing.mask = glowMask;
        glowRing.opacity = 0.0f;
        [bubble.layer addSublayer:glowRing];

        /* Processing rotating amber/silver (#FFB020) arc ring */
        UIView *spinnerHost = [[UIView alloc] initWithFrame:bubble.bounds];
        spinnerHost.userInteractionEnabled = NO;
        spinnerHost.alpha = 0.0;
        CAShapeLayer *amberArc = [CAShapeLayer layer];
        amberArc.frame = bubble.bounds;
        amberArc.path = ringPath.CGPath;
        amberArc.fillColor = [UIColor clearColor].CGColor;
        amberArc.strokeColor = cpvn_bubble_amber().CGColor;
        amberArc.lineWidth = 1.9;
        amberArc.lineCap = kCALineCapRound;
        amberArc.strokeStart = 0.0;
        amberArc.strokeEnd = 0.34;
        [spinnerHost.layer addSublayer:amberArc];

        CAShapeLayer *silverArc = [CAShapeLayer layer];
        silverArc.frame = bubble.bounds;
        silverArc.path = ringPath.CGPath;
        silverArc.fillColor = [UIColor clearColor].CGColor;
        silverArc.strokeColor = [UIColor colorWithRed:226.0/255.0 green:232.0/255.0 blue:240.0/255.0 alpha:0.85].CGColor;
        silverArc.lineWidth = 1.3;
        silverArc.lineCap = kCALineCapRound;
        silverArc.strokeStart = 0.52;
        silverArc.strokeEnd = 0.74;
        [spinnerHost.layer addSublayer:silverArc];
        [bubble addSubview:spinnerHost];

        /* Side soundwave brackets for listening state (Cyan left, Soul Red right) */
        UIColor *cyanCol = cpvn_bubble_cyan();
        UIColor *redCol = cpvn_kodo_soul_red();
        CAShapeLayer *lInner = [self makeWaveArcWithRadius:9.2 startAngle:(CGFloat)(M_PI - 0.52) endAngle:(CGFloat)(M_PI + 0.52) color:cyanCol lineWidth:1.35];
        CAShapeLayer *lOuter = [self makeWaveArcWithRadius:12.4 startAngle:(CGFloat)(M_PI - 0.42) endAngle:(CGFloat)(M_PI + 0.42) color:cyanCol lineWidth:1.05];
        CAShapeLayer *rInner = [self makeWaveArcWithRadius:9.2 startAngle:-0.52f endAngle:0.52f color:redCol lineWidth:1.35];
        CAShapeLayer *rOuter = [self makeWaveArcWithRadius:12.4 startAngle:-0.42f endAngle:0.42f color:redCol lineWidth:1.05];
        [bubble.layer addSublayer:lInner];
        [bubble.layer addSublayer:lOuter];
        [bubble.layer addSublayer:rInner];
        [bubble.layer addSublayer:rOuter];

        /* Pure CAShapeLayer Aero Mic vector (zero PNG assets) + glowing red capsule pip */
        [self buildVectorMicLayersInView:bubble];

        UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(15.1, 26.2, 3.8, 3.8)];
        dot.layer.cornerRadius = 1.9;
        dot.backgroundColor = redCol;
        dot.alpha = 0.0;
        dot.userInteractionEnabled = NO;
        [bubble addSubview:dot];

        /* Gestures: Tap (voice/cancel), Pan (drag + snap edge), Long-press (0.65s -> Split Dashboard) */
        UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
        longPress.minimumPressDuration = kCPVNBubbleLongPressSec;
        longPress.allowableMovement = 12.0;
        [bubble addGestureRecognizer:longPress];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        pan.maximumNumberOfTouches = 1;
        [bubble addGestureRecognizer:pan];
        [longPress requireGestureRecognizerToFail:pan];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        [tap requireGestureRecognizerToFail:longPress];
        [tap requireGestureRecognizerToFail:pan];
        [bubble addGestureRecognizer:tap];

        [vc.view addSubview:bubble];
        win.bubbleView = bubble;

        self.window = win;
        self.attachedScene = scene;
        self.bubbleView = bubble;
        self.blurView = blurView;
        self.rimLayer = rim;
        self.haloRingLayer = haloRing;
        self.glowRingLayer = glowRing;
        self.spinnerHostView = spinnerHost;
        self.spinnerAmberLayer = amberArc;
        self.spinnerSilverLayer = silverArc;
        self.waveArcLayers = @[ lInner, lOuter, rInner, rOuter ];
        self.statusDotView = dot;

        [self applySavedPositionAnimated:NO dashboard:dashboard];
        cpvn_log([NSString stringWithFormat:@"BUBBLE_ATTACH style=aero_mic_glass win=%.0fx%.0f disc=%.0f level=%.1f edge=%@ y_ratio=%.3f bounds=%.0fx%.0f",
                  kCPVNBubbleWinSize, kCPVNBubbleWinSize, kCPVNBubbleSize, (double)targetLevel,
                  self.isRightEdge ? @"right" : @"left", (double)self.yFrac,
                  bounds.size.width, bounds.size.height]);
    } else {
        self.window.windowLevel = targetLevel;
        [self applySavedPositionAnimated:NO dashboard:dashboard];
    }
    return YES;
}

- (CGRect)sceneBoundsForDashboard:(id)dashboard {
    (void)dashboard;
    CGRect bounds = CGRectZero;
    if (self.attachedScene) {
        bounds = self.attachedScene.coordinateSpace.bounds;
        if (CGRectIsEmpty(bounds) && self.attachedScene.screen) {
            bounds = self.attachedScene.screen.bounds;
        }
    }
    if (CGRectIsEmpty(bounds)) {
        bounds = CGRectMake(0.0, 0.0, 800.0, 480.0);
    }
    return bounds;
}

- (void)applySavedPositionAnimated:(BOOL)animated dashboard:(id)dashboard {
    if (!self.window || !self.bubbleView) {
        return;
    }
    CGRect sceneBounds = [self sceneBoundsForDashboard:dashboard];
    CGRect usable = cpvn_safe_usable_rect(sceneBounds, dashboard);
    CGFloat halfWin = kCPVNBubbleWinSize * 0.5;
    CGFloat minY = usable.origin.y + kCPVNBubbleDockPad + halfWin;
    CGFloat maxY = MAX(minY, CGRectGetMaxY(usable) - kCPVNBubbleDockPad - halfWin);
    CGFloat clampedRatio = self.yFrac;
    if (!isfinite(clampedRatio)) clampedRatio = kCPVNBubbleDefaultYRatio;
    if (clampedRatio < 0.0) clampedRatio = 0.0;
    if (clampedRatio > 1.0) clampedRatio = 1.0;
    CGFloat cx = self.isRightEdge
        ? (CGRectGetMaxX(usable) - kCPVNBubbleEdgeInset - halfWin)
        : (usable.origin.x + kCPVNBubbleDockPad + halfWin);
    CGFloat cy = minY + clampedRatio * (maxY - minY);
    CGRect targetFrame = CGRectMake(round(cx - halfWin), round(cy - halfWin), kCPVNBubbleWinSize, kCPVNBubbleWinSize);
    if (animated) {
        [UIView animateWithDuration:0.28
                              delay:0.0
             usingSpringWithDamping:0.78
              initialSpringVelocity:0.35
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
                             self.window.frame = targetFrame;
                         }
                         completion:nil];
    } else {
        self.window.frame = targetFrame;
    }
}

- (void)startHaloPulseAnimation {
    if (!self.haloRingLayer) {
        return;
    }
    if ([self.haloRingLayer animationForKey:@"cpvn_halo_pulse"] != nil) {
        return;
    }
    CABasicAnimation *pulseOp = [CABasicAnimation animationWithKeyPath:@"opacity"];
    pulseOp.fromValue = @0.90;
    pulseOp.toValue = @0.22;
    pulseOp.duration = 0.85;
    pulseOp.autoreverses = YES;
    pulseOp.repeatCount = HUGE_VALF;
    pulseOp.removedOnCompletion = NO;
    [self.haloRingLayer addAnimation:pulseOp forKey:@"cpvn_halo_pulse"];
}

- (void)stopHaloPulseAnimation {
    if (self.haloRingLayer) {
        [self.haloRingLayer removeAnimationForKey:@"cpvn_halo_pulse"];
        self.haloRingLayer.opacity = 0.0f;
    }
}

- (void)startSpinnerAnimation {
    if (!self.spinnerHostView) {
        return;
    }
    if ([self.spinnerHostView.layer animationForKey:@"cpvn_spin"] != nil) {
        return;
    }
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    spin.fromValue = @0.0;
    spin.toValue = @(2.0 * M_PI);
    spin.duration = 0.95;
    spin.repeatCount = HUGE_VALF;
    spin.removedOnCompletion = NO;
    [self.spinnerHostView.layer addAnimation:spin forKey:@"cpvn_spin"];
}

- (void)stopSpinnerAnimation {
    if (self.spinnerHostView) {
        [self.spinnerHostView.layer removeAnimationForKey:@"cpvn_spin"];
    }
}

- (void)updateWaveArcsForLevel:(double)level active:(BOOL)active {
    if (self.waveArcLayers.count != 4) {
        return;
    }
    double clamped = level;
    if (!isfinite(clamped) || clamped < 0.0) clamped = 0.0;
    if (clamped > 1.0) clamped = 1.0;
    if (!active) {
        for (CAShapeLayer *arc in self.waveArcLayers) {
            arc.opacity = 0.0f;
        }
        return;
    }
    float innerOp = (float)(0.58 + clamped * 0.42);
    float outerOp = (float)(0.26 + clamped * 0.62);
    self.waveArcLayers[0].opacity = innerOp;
    self.waveArcLayers[1].opacity = outerOp;
    self.waveArcLayers[2].opacity = innerOp;
    self.waveArcLayers[3].opacity = outerOp;
    self.waveArcLayers[0].lineWidth = (CGFloat)(1.15 + clamped * 0.65);
    self.waveArcLayers[2].lineWidth = (CGFloat)(1.15 + clamped * 0.65);
}

- (void)scheduleIdleDimForGen:(uint64_t)gen delay:(NSTimeInterval)delaySec {
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delaySec * (double)NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       __strong typeof(weakSelf) s = weakSelf;
                       if (!s || s.stateGen != gen || s.isDragging) return;
                       if (![s.phase isEqualToString:@"idle"]) return;
                       [UIView animateWithDuration:0.45
                                             delay:0.0
                                           options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                                        animations:^{
                                            s.bubbleView.alpha = kCPVNBubbleIdleAlpha;
                                        }
                                        completion:nil];
                   });
}

- (void)setPhase:(NSString *)phase level:(double)level autoResetMs:(int)autoResetMs {
    NSString *safePhase = (phase && phase.length > 0) ? [phase lowercaseString] : @"idle";
    if ([safePhase isEqualToString:@"hide"]) {
        safePhase = @"idle";
    }
    BOOL wasListening = [self.phase isEqualToString:@"listening"];
    self.phase = safePhase;
    self.stateGen += 1ULL;
    uint64_t gen = self.stateGen;

    if (!self.bubbleView) {
        return;
    }
    BOOL isListening = [safePhase isEqualToString:@"listening"];
    BOOL isProcessing = [safePhase isEqualToString:@"processing"];
    BOOL isResult = [safePhase isEqualToString:@"result"];
    BOOL isError = [safePhase isEqualToString:@"error"];

    if (isListening && !wasListening) {
        self.listeningEnteredSec = cpvn_monotonic_sec();
    }

    UIColor *silverRim = cpvn_bubble_silver_rim();
    if (isListening) {
        self.rimLayer.strokeColor = [UIColor colorWithRed:218.0/255.0 green:224.0/255.0 blue:234.0/255.0 alpha:0.20].CGColor;
        self.haloRingLayer.opacity = 0.85f;
        [self startHaloPulseAnimation];
        self.glowRingLayer.opacity = 1.0f;
        self.spinnerHostView.alpha = 0.0;
        [self stopSpinnerAnimation];
        [self updateWaveArcsForLevel:level active:YES];
        self.statusDotView.backgroundColor = cpvn_kodo_soul_red();
        self.statusDotView.alpha = 1.0;
        self.bubbleView.layer.shadowColor = cpvn_kodo_soul_red().CGColor;
        self.bubbleView.layer.shadowOpacity = 0.72f;
        self.bubbleView.layer.shadowRadius = 7.0;
        [UIView animateWithDuration:0.16 animations:^{
            self.bubbleView.alpha = 1.0;
        }];
    } else if (isProcessing) {
        self.rimLayer.strokeColor = silverRim.CGColor;
        [self stopHaloPulseAnimation];
        self.glowRingLayer.opacity = 0.0f;
        [self updateWaveArcsForLevel:0.0 active:NO];
        self.spinnerHostView.alpha = 1.0;
        [self startSpinnerAnimation];
        self.statusDotView.backgroundColor = cpvn_bubble_amber();
        self.statusDotView.alpha = 1.0;
        self.bubbleView.layer.shadowColor = cpvn_bubble_amber().CGColor;
        self.bubbleView.layer.shadowOpacity = 0.55f;
        self.bubbleView.layer.shadowRadius = 6.5;
        [UIView animateWithDuration:0.16 animations:^{
            self.bubbleView.alpha = 1.0;
        }];
    } else if (isResult || isError) {
        UIColor *accent = isResult ? cpvn_bubble_emerald() : cpvn_bubble_orange();
        self.rimLayer.strokeColor = accent.CGColor;
        [self stopHaloPulseAnimation];
        self.glowRingLayer.opacity = 0.0f;
        [self updateWaveArcsForLevel:0.0 active:NO];
        self.spinnerHostView.alpha = 0.0;
        [self stopSpinnerAnimation];
        self.statusDotView.backgroundColor = accent;
        self.statusDotView.alpha = 1.0;
        self.bubbleView.layer.shadowColor = accent.CGColor;
        self.bubbleView.layer.shadowOpacity = 0.60f;
        self.bubbleView.layer.shadowRadius = 6.5;
        [UIView animateWithDuration:0.16 animations:^{
            self.bubbleView.alpha = 1.0;
        }];
    } else {
        self.rimLayer.strokeColor = silverRim.CGColor;
        [self stopHaloPulseAnimation];
        self.glowRingLayer.opacity = 0.0f;
        [self updateWaveArcsForLevel:0.0 active:NO];
        self.spinnerHostView.alpha = 0.0;
        [self stopSpinnerAnimation];
        self.statusDotView.alpha = 0.0;
        self.bubbleView.layer.shadowColor = [UIColor blackColor].CGColor;
        self.bubbleView.layer.shadowOpacity = 0.45f;
        self.bubbleView.layer.shadowRadius = 6.0;
        [self scheduleIdleDimForGen:gen delay:kCPVNBubbleIdleDimDelaySec];
    }

    if (isListening || isProcessing || isResult || isError) {
        int ms = autoResetMs;
        if (ms <= 0) {
            ms = isListening ? 15000 : (isProcessing ? 12000 : 1200);
        }
        if (isResult || isError) {
            ms = 1200;
        }
        if (ms > 15000) ms = 15000;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * (int64_t)NSEC_PER_MSEC),
                       dispatch_get_main_queue(), ^{
                           __strong typeof(weakSelf) s = weakSelf;
                           if (!s || s.stateGen != gen) return;
                           [s setPhase:@"idle" level:0.0 autoResetMs:0];
                       });
    }
}

- (void)ensureVisibleIfEnabled {
    if (!gIsCarPlayApp) {
        return;
    }
    cpvn_prefs_t prefs = cpvn_load_prefs();
    if (!prefs.enabled || !prefs.floatingBubbleEnabled) {
        if (self.window) {
            [self teardownWindow];
        }
        return;
    }
    id dashboard = cpvn_carplay_dashboard_instance();
    if (![self ensureWindowForDashboard:dashboard]) {
        return;
    }
    self.window.hidden = NO;
    if ([self.phase isEqualToString:@"idle"]) {
        [self scheduleIdleDimForGen:self.stateGen delay:kCPVNBubbleIdleDimDelaySec];
    }
}

- (void)applyHudPayload:(NSDictionary *)payload {
    if (!gIsCarPlayApp || ![payload isKindOfClass:[NSDictionary class]]) {
        return;
    }
    cpvn_prefs_t prefs = cpvn_load_prefs();
    if (!prefs.enabled || !prefs.floatingBubbleEnabled) {
        if (self.window) {
            [self teardownWindow];
        }
        return;
    }
    id seqObj = payload[@"seq"];
    uint64_t incomingSeq = [seqObj respondsToSelector:@selector(unsignedLongLongValue)] ? [seqObj unsignedLongLongValue] : 0ULL;
    if (incomingSeq == 0ULL) {
        return;
    }
    if (self.lastHudSeq != 0ULL && incomingSeq < self.lastHudSeq && (self.lastHudSeq - incomingSeq) < 64ULL) {
        return;
    }
    self.lastHudSeq = incomingSeq;
    id dashboard = cpvn_carplay_dashboard_instance();
    if (![self ensureWindowForDashboard:dashboard]) {
        return;
    }
    self.window.hidden = NO;
    NSString *phase = [payload[@"phase"] isKindOfClass:[NSString class]] ? [(NSString *)payload[@"phase"] lowercaseString] : @"idle";
    double level = [payload[@"level"] respondsToSelector:@selector(doubleValue)] ? [payload[@"level"] doubleValue] : 0.0;
    int autoHideMs = [payload[@"auto_hide_ms"] respondsToSelector:@selector(intValue)] ? [payload[@"auto_hide_ms"] intValue] : 0;
    [self setPhase:phase level:level autoResetMs:autoHideMs];
}

- (void)pulseScale {
    if (!self.bubbleView) {
        return;
    }
    self.bubbleView.alpha = 1.0;
    [UIView animateWithDuration:0.09
                          delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
                         self.bubbleView.transform = CGAffineTransformMakeScale(0.88, 0.88);
                     }
                     completion:^(BOOL finished) {
                         (void)finished;
                         [UIView animateWithDuration:0.20
                                               delay:0.0
                              usingSpringWithDamping:0.65
                               initialSpringVelocity:0.5
                                             options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                                          animations:^{
                                              self.bubbleView.transform = CGAffineTransformIdentity;
                                          }
                                          completion:nil];
                     }];
}

- (void)handleTap:(UITapGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateEnded) {
        return;
    }
    [self pulseScale];
    cpvn_prefs_t prefs = cpvn_load_prefs();
    if (!prefs.enabled) {
        return;
    }
    if ([self.phase isEqualToString:@"listening"] || [self.phase isEqualToString:@"processing"]) {
        double now = cpvn_monotonic_sec();
        if ([self.phase isEqualToString:@"listening"] && self.listeningEnteredSec > 0.0 && now >= self.listeningEnteredSec && (now - self.listeningEnteredSec) < 0.25) {
            return;
        }
        uint32_t rc = notify_post(CPVN_NOTIFY_CANCEL);
        cpvn_log([NSString stringWithFormat:@"BUBBLE_TAP action=cancel prev=%@ rc=%u", self.phase ?: @"?", rc]);
        [self setPhase:@"idle" level:0.0 autoResetMs:0];
        return;
    }
    BOOL inGrace = cpvn_in_carplay_startup_grace(prefs.carPlayStartupGraceSec);
    BOOL posted = inGrace ? NO : cpvn_post_trigger_debounced(prefs.debounceSec);
    cpvn_log([NSString stringWithFormat:@"BUBBLE_TAP action=trigger posted=%d grace_skip=%d", posted ? 1 : 0, inGrace ? 1 : 0]);
    if (posted) {
        /* Optimistic listening visual; reverts to idle after 3.5s if no HUD update arrives */
        [self setPhase:@"listening" level:0.35 autoResetMs:(int)(kCPVNBubbleOptimisticListenSec * 1000.0)];
    } else if ([self.phase isEqualToString:@"idle"]) {
        [self scheduleIdleDimForGen:self.stateGen delay:kCPVNBubbleIdleDimDelaySec];
    }
}

- (CGPoint)scenePointForGesture:(UIGestureRecognizer *)gr {
    CGPoint localPt = [gr locationInView:self.window];
    if (self.attachedScene) {
        return [self.window convertPoint:localPt toCoordinateSpace:self.attachedScene.coordinateSpace];
    }
    return CGPointMake(self.window.frame.origin.x + localPt.x, self.window.frame.origin.y + localPt.y);
}

- (void)handlePan:(UIPanGestureRecognizer *)gr {
    if (!self.window || !self.bubbleView) {
        return;
    }
    id dashboard = cpvn_carplay_dashboard_instance();
    CGRect sceneBounds = [self sceneBoundsForDashboard:dashboard];
    CGRect usable = cpvn_safe_usable_rect(sceneBounds, dashboard);
    CGFloat halfWin = kCPVNBubbleWinSize * 0.5;
    CGFloat minX = usable.origin.x + kCPVNBubbleDockPad + halfWin;
    CGFloat maxX = MAX(minX, CGRectGetMaxX(usable) - kCPVNBubbleDockPad - halfWin);
    CGFloat minY = usable.origin.y + kCPVNBubbleDockPad + halfWin;
    CGFloat maxY = MAX(minY, CGRectGetMaxY(usable) - kCPVNBubbleDockPad - halfWin);

    if (gr.state == UIGestureRecognizerStateBegan) {
        self.isDragging = YES;
        self.dragStartCenter = self.window.center;
        self.dragStartScenePt = [self scenePointForGesture:gr];
        self.stateGen += 1ULL;
        [UIView animateWithDuration:0.12 animations:^{
            self.bubbleView.alpha = 1.0;
        }];
    } else if (gr.state == UIGestureRecognizerStateChanged) {
        CGPoint curScenePt = [self scenePointForGesture:gr];
        CGFloat nx = self.dragStartCenter.x + (curScenePt.x - self.dragStartScenePt.x);
        CGFloat ny = self.dragStartCenter.y + (curScenePt.y - self.dragStartScenePt.y);
        if (nx < minX) nx = minX;
        if (nx > maxX) nx = maxX;
        if (ny < minY) ny = minY;
        if (ny > maxY) ny = maxY;
        self.window.frame = CGRectMake(round(nx - halfWin), round(ny - halfWin), kCPVNBubbleWinSize, kCPVNBubbleWinSize);
    } else if (gr.state == UIGestureRecognizerStateEnded || gr.state == UIGestureRecognizerStateCancelled || gr.state == UIGestureRecognizerStateFailed) {
        self.isDragging = NO;
        CGFloat midX = CGRectGetMidX(usable);
        BOOL snapRight = (self.window.center.x >= midX);
        CGFloat spanY = MAX(maxY - minY, 1.0);
        CGFloat ratio = (self.window.center.y - minY) / spanY;
        if (ratio < 0.0) ratio = 0.0;
        if (ratio > 1.0) ratio = 1.0;
        self.isRightEdge = snapRight;
        self.yFrac = ratio;
        BOOL saved = cpvn_bubble_save_pos(snapRight, ratio);
        [self applySavedPositionAnimated:YES dashboard:dashboard];
        cpvn_log([NSString stringWithFormat:@"BUBBLE_MOVE edge=%@ y_ratio=%.3f saved=%d",
                  snapRight ? @"right" : @"left", (double)ratio, saved ? 1 : 0]);
        if ([self.phase isEqualToString:@"idle"]) {
            [self scheduleIdleDimForGen:self.stateGen delay:kCPVNBubbleIdleDimDelaySec];
        }
    }
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateBegan) {
        return;
    }
    [self pulseScale];
    self.rimLayer.strokeColor = [UIColor whiteColor].CGColor;
    uint64_t code = cpvn_execute_go_dashboard(0ULL, "bubble_longpress");
    cpvn_log([NSString stringWithFormat:@"BUBBLE_LONGPRESS action=godashboard code=%llu", (unsigned long long)code]);
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       __strong typeof(weakSelf) s = weakSelf;
                       if (!s) return;
                       if ([s.phase isEqualToString:@"idle"]) {
                           s.rimLayer.strokeColor = cpvn_bubble_silver_rim().CGColor;
                           [s scheduleIdleDimForGen:s.stateGen delay:kCPVNBubbleIdleDimDelaySec];
                       }
                   });
}

- (void)registerSceneObservers {
    if (!gIsCarPlayApp || self.observersRegistered) {
        return;
    }
    self.observersRegistered = YES;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    __weak typeof(self) weakSelf = self;
    [nc addObserverForName:UISceneDidActivateNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
                    (void)note;
                    __strong typeof(weakSelf) s = weakSelf;
                    if (!s) return;
                    [s ensureVisibleIfEnabled];
                }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
                    (void)note;
                    __strong typeof(weakSelf) s = weakSelf;
                    if (!s) return;
                    [s ensureVisibleIfEnabled];
                }];
    [nc addObserverForName:UISceneDidDisconnectNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
                    __strong typeof(weakSelf) s = weakSelf;
                    if (!s) return;
                    if (s.attachedScene && note.object == s.attachedScene) {
                        cpvn_log(@"BUBBLE scene disconnected; tearing down window");
                        [s teardownWindow];
                    }
                }];
}

@end

static void cpvn_handle_hud_notify(void) {
    int fd = open(CPVN_HUD_PATH, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) {
        return;
    }
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 || (uint64_t)st.st_size > CPVN_HUD_MAX_BYTES) {
        close(fd);
        return;
    }
    char buf[CPVN_HUD_MAX_BYTES + 1];
    size_t total = 0;
    while (total < CPVN_HUD_MAX_BYTES) {
        ssize_t n = read(fd, buf + total, CPVN_HUD_MAX_BYTES - total);
        if (n <= 0) {
            break;
        }
        total += (size_t)n;
    }
    close(fd);
    buf[total] = '\0';
    if (total == 0) {
        return;
    }
    NSData *data = [NSData dataWithBytes:buf length:total];
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if ([obj isKindOfClass:[NSDictionary class]]) {
        [[CPVNHudController shared] applyPayload:(NSDictionary *)obj];
        [[CPVNBubbleController shared] applyHudPayload:(NSDictionary *)obj];
    }
}

static void cpvn_register_hud_bridge(void) {
    if (!gIsCarPlayApp || gHudNotifyToken != NOTIFY_TOKEN_INVALID) {
        return;
    }
    uint32_t rc = notify_register_dispatch(CPVN_NOTIFY_HUD,
                                           &gHudNotifyToken,
                                           dispatch_get_main_queue(),
                                           ^(int token) {
                                               (void)token;
                                               @autoreleasepool {
                                                   cpvn_handle_hud_notify();
                                               }
                                           });
    cpvn_log([NSString stringWithFormat:@"HUD_BRIDGE registered=%d rc=%u", rc == NOTIFY_STATUS_OK ? 1 : 0, rc]);
}

/* ---- CarPlay.app CarBridge focus bridge (no URL override) ---- */
static void cpvn_carplay_focus_ack(uint64_t seq, uint64_t code) {
    if (gCarPlayFocusAckToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_CARPLAY_FOCUS_ACK, &tok) == NOTIFY_STATUS_OK) {
            gCarPlayFocusAckToken = tok;
        }
    }
    if (gCarPlayFocusAckToken != NOTIFY_TOKEN_INVALID) {
        uint64_t packed = (seq << 2) | (code & 0x3ULL);
        (void)notify_set_state(gCarPlayFocusAckToken, packed);
    }
}

static id cpvn_resolve_carbridge_target(NSString *rawScheme,
                                        id appLib,
                                        SEL appInfoSel,
                                        BOOL hasAppLib,
                                        NSDictionary *idMap,
                                        id envCfg,
                                        SEL policySel,
                                        NSString **outBundle,
                                        const char **outReasonTag) {
    NSString *lowerScheme = [rawScheme lowercaseString] ?: @"youtubemusic";
    BOOL isYT = ([lowerScheme isEqualToString:@"youtube"] || [lowerScheme isEqualToString:@"vnd.youtube"]);
    NSString *baseScheme = isYT ? @"youtube" : @"youtubemusic";
    NSString *stockId = isYT ? @"com.google.ios.youtube" : @"com.google.ios.youtubemusic";
    cpvn_prefs_t prefs = cpvn_load_prefs();
    NSSet<NSString *> *stockBundles = [NSSet setWithObjects:@"com.google.ios.youtubemusic", @"com.google.ios.youtube", nil];
    NSString *linkBundleId = [@"com.leftyfl1p.carbridge13.link." stringByAppendingString:stockId];
    NSString *stockSuffix = [[@"" stringByAppendingFormat:@".%@", stockId] lowercaseString];
    NSArray *installedApps = cpvn_all_installed_carplay_apps(appLib);
    id resolvedInfo = nil;
    NSString *resolvedBundle = nil;
    const char *reasonTag = "none";

    /* 1. Explicit ytm_carbridge_bundle_id */
    if (prefs.ytmCarBridgeBundleID[0] != '\0') {
        NSString *b = [NSString stringWithUTF8String:prefs.ytmCarBridgeBundleID];
        id info = cpvn_carplay_app_info_if_allowed(hasAppLib ? appLib : nil, appInfoSel, idMap, envCfg, policySel, b, NULL);
        if (info) {
            resolvedInfo = info;
            resolvedBundle = b;
            reasonTag = "explicit_ytm_carbridge";
        }
    }

    /* 2. CarBridge link bundle ID com.leftyfl1p.carbridge13.link.<stockId> */
    if (!resolvedInfo) {
        id info = cpvn_carplay_app_info_if_allowed(hasAppLib ? appLib : nil, appInfoSel, idMap, envCfg, policySel, linkBundleId, NULL);
        if (info) {
            resolvedInfo = info;
            resolvedBundle = linkBundleId;
            reasonTag = "carbridge_link_bundle";
        }
    }

    /* 3. Any app in allInstalledApplications matching carbridge+.<stockId> or CBBridged stock app */
    if (!resolvedInfo && installedApps) {
        id cbBridgedStockInfo = nil;
        NSString *cbBridgedStockBundle = nil;
        for (id info in installedApps) {
            NSString *bid = cpvn_app_info_bundle_id(info);
            if (!bid) continue;
            if (!cpvn_app_info_can_display(envCfg, policySel, info)) continue;
            NSString *lower = [bid lowercaseString];
            if ([lower containsString:@"carbridge"] && [lower hasSuffix:stockSuffix]) {
                resolvedInfo = info;
                resolvedBundle = bid;
                reasonTag = "carbridge_installed_match";
                break;
            }
            if (!cbBridgedStockInfo && [bid isEqualToString:stockId] && cpvn_app_info_is_cb_bridged(info)) {
                cbBridgedStockInfo = info;
                cbBridgedStockBundle = bid;
            }
        }
        if (!resolvedInfo && cbBridgedStockInfo) {
            resolvedInfo = cbBridgedStockInfo;
            resolvedBundle = cbBridgedStockBundle;
            reasonTag = "carbridge_installed_match";
        }
    }
    if (!resolvedInfo) {
        id directStock = cpvn_carplay_app_info_if_allowed(hasAppLib ? appLib : nil, appInfoSel, idMap, envCfg, policySel, stockId, NULL);
        if (directStock && cpvn_app_info_is_cb_bridged(directStock)) {
            resolvedInfo = directStock;
            resolvedBundle = stockId;
            reasonTag = "carbridge_direct_cb_bridged";
        }
    }

    /* 4. Any non-stock URL handler for scheme:// (and baseScheme://) via appLib/idMap */
    if (!resolvedInfo) {
        NSMutableArray<NSString *> *handlers = [cpvn_url_handler_bundle_ids(lowerScheme) mutableCopy];
        if (![lowerScheme isEqualToString:baseScheme]) {
            [handlers addObjectsFromArray:cpvn_url_handler_bundle_ids(baseScheme)];
        }
        for (NSString *bid in handlers) {
            if ([stockBundles containsObject:bid]) {
                continue;
            }
            id info = cpvn_carplay_app_info_if_allowed(hasAppLib ? appLib : nil, appInfoSel, idMap, envCfg, policySel, bid, NULL);
            if (info) {
                resolvedInfo = info;
                resolvedBundle = bid;
                reasonTag = "non_stock_handler";
                break;
            }
        }
    }

    /* 5. Explicit carbridge_portal_bundle_id */
    if (!resolvedInfo && prefs.carBridgePortalBundleID[0] != '\0') {
        NSString *b = [NSString stringWithUTF8String:prefs.carBridgePortalBundleID];
        id info = cpvn_carplay_app_info_if_allowed(hasAppLib ? appLib : nil, appInfoSel, idMap, envCfg, policySel, b, NULL);
        if (info) {
            resolvedInfo = info;
            resolvedBundle = b;
            reasonTag = "explicit_portal";
        }
    }

    /* 6. Auto-detected CarBridge Portal (direct ID first, then appLib/idMap excluding .link.) */
    if (!resolvedInfo) {
        NSString *directPortal = @"com.leftyfl1p.carbridge13";
        id info = cpvn_carplay_app_info_if_allowed(hasAppLib ? appLib : nil, appInfoSel, idMap, envCfg, policySel, directPortal, NULL);
        if (info) {
            resolvedInfo = info;
            resolvedBundle = directPortal;
            reasonTag = "auto_portal";
        }
    }
    if (!resolvedInfo && installedApps) {
        NSString *bestBid = nil;
        id bestInfo = nil;
        for (id info in installedApps) {
            NSString *bid = cpvn_app_info_bundle_id(info);
            if (!bid) continue;
            NSString *lower = [bid lowercaseString];
            if ([lower containsString:@".link."]) continue;
            if (![lower containsString:@"carbridge"] && ![lower containsString:@"portal"]) continue;
            if (!cpvn_app_info_can_display(envCfg, policySel, info)) continue;
            if (!bestBid || [bid compare:bestBid] == NSOrderedAscending) {
                bestBid = bid;
                bestInfo = info;
            }
        }
        if (bestInfo) {
            resolvedInfo = bestInfo;
            resolvedBundle = bestBid;
            reasonTag = "auto_portal";
        }
    }
    if (!resolvedInfo && idMap) {
        NSArray<NSString *> *allKeys = [[idMap allKeys] sortedArrayUsingSelector:@selector(compare:)];
        for (NSString *bid in allKeys) {
            if (![bid isKindOfClass:[NSString class]]) continue;
            NSString *lower = [bid lowercaseString];
            if ([lower containsString:@".link."]) continue;
            if (![lower containsString:@"carbridge"] && ![lower containsString:@"portal"]) continue;
            id info = idMap[bid];
            if (info && cpvn_app_info_can_display(envCfg, policySel, info)) {
                resolvedInfo = info;
                resolvedBundle = bid;
                reasonTag = "auto_portal";
                break;
            }
        }
    }

    /* 7. Stock bundle ONLY if !hasDecl && inPlist (never launch stock native CarPlay template when hasDecl && !CBBridged) */
    if (!resolvedInfo) {
        NSMutableSet<NSString *> *bridgedBundles = [NSMutableSet set];
        (void)cpvn_scan_carbridge_plists(bridgedBundles);
        id stockInfo = cpvn_carplay_app_info_if_allowed(hasAppLib ? appLib : nil, appInfoSel, idMap, envCfg, policySel, stockId, NULL);
        if (stockInfo) {
            BOOL hasDecl = cpvn_app_info_has_carplay_declaration(stockInfo);
            BOOL inPlist = [bridgedBundles containsObject:stockId];
            if (!hasDecl && inPlist) {
                resolvedInfo = stockInfo;
                resolvedBundle = stockId;
                reasonTag = "stock_bridged_plist";
            }
        }
    }

    if (outBundle) *outBundle = resolvedBundle;
    if (outReasonTag) *outReasonTag = reasonTag;
    return resolvedInfo;
}

static void cpvn_handle_carplay_focus_notify(void) {
    int fd = open(CPVN_CARPLAY_FOCUS_PATH, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) {
        return;
    }
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 || (uint64_t)st.st_size > CPVN_FOCUS_MAX_BYTES) {
        close(fd);
        (void)unlink(CPVN_CARPLAY_FOCUS_PATH);
        return;
    }
    char buf[CPVN_FOCUS_MAX_BYTES + 1];
    size_t total = 0;
    while (total < CPVN_FOCUS_MAX_BYTES) {
        ssize_t n = read(fd, buf + total, CPVN_FOCUS_MAX_BYTES - total);
        if (n <= 0) break;
        total += (size_t)n;
    }
    close(fd);
    (void)unlink(CPVN_CARPLAY_FOCUS_PATH);
    buf[total] = '\0';

    char *nl = memchr(buf, '\n', total);
    if (!nl || nl == buf) {
        return;
    }
    *nl = '\0';
    char *endPtr = NULL;
    unsigned long long seqULL = strtoull(buf, &endPtr, 10);
    if (!endPtr || *endPtr != '\0' || seqULL == 0ULL || seqULL > 0x3FFFFFFFFFFFFFFFULL) {
        return;
    }
    uint64_t seq = (uint64_t)seqULL;
    NSString *scheme = [[NSString alloc] initWithBytes:(nl + 1) length:(total - (size_t)((nl + 1) - buf)) encoding:NSUTF8StringEncoding] ?: @"youtubemusic";
    scheme = [[scheme stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    if (![scheme isEqualToString:@"youtubemusic"] &&
        ![scheme isEqualToString:@"vnd.youtube.music"] &&
        ![scheme isEqualToString:@"youtube"] &&
        ![scheme isEqualToString:@"vnd.youtube"]) {
        cpvn_carplay_focus_ack(seq, 3ULL);
        return;
    }

    @try {
        id dashboard = cpvn_carplay_dashboard_instance();
        if (!dashboard) {
            cpvn_carplay_focus_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_FOCUS seq=%llu scheme=%@ ok=0 reason=no_dashboard", (unsigned long long)seq, scheme]);
            return;
        }
        id appLib = cpvn_carplay_application_library();
        SEL appInfoSel = NSSelectorFromString(@"applicationInfoForBundleIdentifier:");
        BOOL hasAppLib = (appLib && appInfoSel && [appLib respondsToSelector:appInfoSel]);
        NSDictionary *idMap = nil;
        SEL idMapSel = NSSelectorFromString(@"identifierToAppInfoMap");
        if (idMapSel && [dashboard respondsToSelector:idMapSel]) {
            id candidate = ((id (*)(id, SEL))objc_msgSend)(dashboard, idMapSel);
            if ([candidate isKindOfClass:[NSDictionary class]]) {
                idMap = (NSDictionary *)candidate;
            }
        }
        SEL envCfgSel = NSSelectorFromString(@"environmentConfiguration");
        id envCfg = (envCfgSel && [dashboard respondsToSelector:envCfgSel]) ? ((id (*)(id, SEL))objc_msgSend)(dashboard, envCfgSel) : nil;
        SEL policySel = NSSelectorFromString(@"policyForApplicationInfo:");
        if (!envCfg || !policySel || ![envCfg respondsToSelector:policySel]) {
            cpvn_carplay_focus_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_FOCUS seq=%llu scheme=%@ ok=0 reason=no_policy", (unsigned long long)seq, scheme]);
            return;
        }

        NSString *resolvedBundle = nil;
        const char *reasonTag = "none";
        id resolvedInfo = cpvn_resolve_carbridge_target(scheme,
                                                        appLib,
                                                        appInfoSel,
                                                        hasAppLib,
                                                        idMap,
                                                        envCfg,
                                                        policySel,
                                                        &resolvedBundle,
                                                        &reasonTag);

        if (!resolvedInfo) {
            cpvn_carplay_focus_ack(seq, 2ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_FOCUS seq=%llu scheme=%@ ok=0 reason=no_carbridge_target_phone_playing", (unsigned long long)seq, scheme]);
            return;
        }

        NSDictionary *settings = @{
            @"CARActivationSettingAnimate": @1,
            @"CARActivationSettingWaitForCommit": @YES
        };
        Class launchInfoCls = NSClassFromString(@"CARApplicationLaunchInfo");
        SEL launchSel = NSSelectorFromString(@"launchInfoForApplication:withActivationSettings:");
        Class eventCls = NSClassFromString(@"CAREvent");
        SEL eventSel = NSSelectorFromString(@"eventWithType:context:");
        SEL handleSel = NSSelectorFromString(@"handleEvent:");
        if (!launchInfoCls || !launchSel || ![launchInfoCls respondsToSelector:launchSel] ||
            !eventCls || !eventSel || ![eventCls respondsToSelector:eventSel] ||
            !handleSel || ![dashboard respondsToSelector:handleSel]) {
            cpvn_carplay_focus_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_FOCUS seq=%llu scheme=%@ bundle=%@ ok=0 reason=no_event_api", (unsigned long long)seq, scheme, resolvedBundle ?: @"none"]);
            return;
        }
        id launchInfo = ((id (*)(Class, SEL, id, id))objc_msgSend)(launchInfoCls, launchSel, resolvedInfo, settings);
        id event = launchInfo ? ((id (*)(Class, SEL, NSInteger, id))objc_msgSend)(eventCls, eventSel, (NSInteger)4, launchInfo) : nil;
        if (!event) {
            cpvn_carplay_focus_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_FOCUS seq=%llu scheme=%@ bundle=%@ ok=0 reason=event_nil", (unsigned long long)seq, scheme, resolvedBundle ?: @"none"]);
            return;
        }
        SEL sessSel = NSSelectorFromString(@"session");
        if (sessSel && [envCfg respondsToSelector:sessSel]) {
            @try {
                id session = ((id (*)(id, SEL))objc_msgSend)(envCfg, sessSel);
                SEL takeSel = NSSelectorFromString(@"takeScreenForClient:reason:");
                if (session && takeSel && [session respondsToSelector:takeSel]) {
                    ((void (*)(id, SEL, id, id))objc_msgSend)(session, takeSel, @"com.apple.CarPlayApp", @"iOS UI requested");
                }
            } @catch (NSException *ex) { (void)ex; }
        }
        ((void (*)(id, SEL, id))objc_msgSend)(dashboard, handleSel, event);
        cpvn_carplay_focus_ack(seq, 1ULL);
        cpvn_log([NSString stringWithFormat:@"CARPLAY_FOCUS seq=%llu scheme=%@ bundle=%@ ok=1 reason=%s",
                  (unsigned long long)seq, scheme, resolvedBundle ?: @"none", reasonTag]);
    } @catch (NSException *ex) {
        cpvn_carplay_focus_ack(seq, 3ULL);
        cpvn_log([NSString stringWithFormat:@"CARPLAY_FOCUS seq=%llu scheme=%@ ok=0 reason=exception ex=%@",
                  (unsigned long long)seq, scheme, ex.name ?: @"?"]);
    }
}

static void cpvn_register_carplay_focus_bridge(void) {
    if (!gIsCarPlayApp || gCarPlayFocusNotifyToken != NOTIFY_TOKEN_INVALID) {
        return;
    }
    if (gCarPlayFocusAckToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_CARPLAY_FOCUS_ACK, &tok) == NOTIFY_STATUS_OK) {
            gCarPlayFocusAckToken = tok;
        }
    }
    uint32_t rc = notify_register_dispatch(CPVN_NOTIFY_CARPLAY_FOCUS,
                                           &gCarPlayFocusNotifyToken,
                                           dispatch_get_main_queue(),
                                           ^(int token) {
                                               (void)token;
                                               @autoreleasepool {
                                                   cpvn_handle_carplay_focus_notify();
                                               }
                                           });
    cpvn_log([NSString stringWithFormat:@"CARPLAY_FOCUS_BRIDGE registered=%d rc=%u ack_ok=%d",
              rc == NOTIFY_STATUS_OK ? 1 : 0, rc, gCarPlayFocusAckToken != NOTIFY_TOKEN_INVALID ? 1 : 0]);
}

/* ---- CarPlay.app OPEN_APP & GO_HOME bridges (v0.4.0) ---- */
static void cpvn_carplay_openapp_ack(uint64_t seq, uint64_t code) {
    if (gCarPlayOpenAppAckToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_CARPLAY_OPENAPP_ACK, &tok) == NOTIFY_STATUS_OK) {
            gCarPlayOpenAppAckToken = tok;
        }
    }
    if (gCarPlayOpenAppAckToken != NOTIFY_TOKEN_INVALID) {
        uint64_t packed = (seq << 2) | (code & 0x3ULL);
        (void)notify_set_state(gCarPlayOpenAppAckToken, packed);
    }
}

static void cpvn_carplay_gohome_ack(uint64_t seq, uint64_t code) {
    if (gCarPlayGoHomeAckToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_CARPLAY_GOHOME_ACK, &tok) == NOTIFY_STATUS_OK) {
            gCarPlayGoHomeAckToken = tok;
        }
    }
    if (gCarPlayGoHomeAckToken != NOTIFY_TOKEN_INVALID) {
        uint64_t packed = (seq << 2) | (code & 0x3ULL);
        (void)notify_set_state(gCarPlayGoHomeAckToken, packed);
    }
}

static NSString *cpvn_fold_lower(NSString *input) {
    if (!input || input.length == 0) {
        return @"";
    }
    NSString *folded = [input stringByFoldingWithOptions:(NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch)
                                                  locale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]];
    folded = [folded stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
    folded = [folded stringByReplacingOccurrencesOfString:@"Đ" withString:@"d"];
    return [folded lowercaseString] ?: @"";
}

static BOOL cpvn_is_valid_bundle_id(NSString *s) {
    if (!s || s.length < 3 || s.length > 128) {
        return NO;
    }
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        BOOL ok = ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                   (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_');
        if (!ok) {
            return NO;
        }
    }
    return YES;
}

static id cpvn_lookup_app_info(NSString *bid,
                               id appLib,
                               SEL appInfoSel,
                               BOOL hasAppLib,
                               NSDictionary *idMap,
                               NSArray *installedApps) {
    if (!bid || bid.length == 0) {
        return nil;
    }
    if (hasAppLib) {
        @try {
            id info = ((id (*)(id, SEL, id))objc_msgSend)(appLib, appInfoSel, bid);
            if (info) return info;
        } @catch (NSException *ex) { (void)ex; }
    }
    if (idMap) {
        id info = idMap[bid];
        if (info) return info;
    }
    if (installedApps) {
        for (id info in installedApps) {
            NSString *cand = cpvn_app_info_bundle_id(info);
            if (cand && [cand caseInsensitiveCompare:bid] == NSOrderedSame) {
                return info;
            }
        }
    }
    return nil;
}

static void cpvn_handle_carplay_openapp_notify(void) {
    int fd = open(CPVN_CARPLAY_OPENAPP_PATH, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) {
        return;
    }
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 || (uint64_t)st.st_size > CPVN_OPENAPP_MAX_BYTES) {
        close(fd);
        (void)unlink(CPVN_CARPLAY_OPENAPP_PATH);
        return;
    }
    char buf[CPVN_OPENAPP_MAX_BYTES + 1];
    size_t total = 0;
    while (total < CPVN_OPENAPP_MAX_BYTES) {
        ssize_t n = read(fd, buf + total, CPVN_OPENAPP_MAX_BYTES - total);
        if (n <= 0) break;
        total += (size_t)n;
    }
    close(fd);
    (void)unlink(CPVN_CARPLAY_OPENAPP_PATH);
    buf[total] = '\0';

    char *nl = memchr(buf, '\n', total);
    if (!nl || nl == buf) {
        return;
    }
    *nl = '\0';
    char *endPtr = NULL;
    unsigned long long seqULL = strtoull(buf, &endPtr, 10);
    if (!endPtr || *endPtr != '\0' || seqULL == 0ULL || seqULL > 0x3FFFFFFFFFFFFFFFULL) {
        return;
    }
    uint64_t seq = (uint64_t)seqULL;
    NSString *target = [[NSString alloc] initWithBytes:(nl + 1) length:(total - (size_t)((nl + 1) - buf)) encoding:NSUTF8StringEncoding] ?: @"";
    target = [target stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (target.length == 0 || !cpvn_is_valid_bundle_id(target)) {
        cpvn_carplay_openapp_ack(seq, 3ULL);
        cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENAPP seq=%llu ok=0 reason=invalid_target", (unsigned long long)seq]);
        return;
    }

    @try {
        id dashboard = cpvn_carplay_dashboard_instance();
        if (!dashboard) {
            cpvn_carplay_openapp_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENAPP seq=%llu target=%@ ok=0 reason=no_dashboard", (unsigned long long)seq, target]);
            return;
        }
        id appLib = cpvn_carplay_application_library();
        SEL appInfoSel = NSSelectorFromString(@"applicationInfoForBundleIdentifier:");
        BOOL hasAppLib = (appLib && appInfoSel && [appLib respondsToSelector:appInfoSel]);
        NSDictionary *idMap = nil;
        SEL idMapSel = NSSelectorFromString(@"identifierToAppInfoMap");
        if (idMapSel && [dashboard respondsToSelector:idMapSel]) {
            id candidate = ((id (*)(id, SEL))objc_msgSend)(dashboard, idMapSel);
            if ([candidate isKindOfClass:[NSDictionary class]]) {
                idMap = (NSDictionary *)candidate;
            }
        }
        SEL envCfgSel = NSSelectorFromString(@"environmentConfiguration");
        id envCfg = (envCfgSel && [dashboard respondsToSelector:envCfgSel]) ? ((id (*)(id, SEL))objc_msgSend)(dashboard, envCfgSel) : nil;
        SEL policySel = NSSelectorFromString(@"policyForApplicationInfo:");
        BOOL hasPolicy = (envCfg && policySel && [envCfg respondsToSelector:policySel]);
        NSArray *installedApps = cpvn_all_installed_carplay_apps(appLib);

        id resolvedInfo = nil;
        NSString *resolvedBundle = nil;
        const char *reasonTag = "none";

        if ([target isEqualToString:@"__carbridge_ytm__"] || [target isEqualToString:@"__carbridge_yt__"]) {
            if (!hasPolicy) {
                cpvn_carplay_openapp_ack(seq, 3ULL);
                cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENAPP seq=%llu target=%@ ok=0 reason=no_policy", (unsigned long long)seq, target]);
                return;
            }
            NSString *scheme = [target isEqualToString:@"__carbridge_yt__"] ? @"youtube" : @"youtubemusic";
            resolvedInfo = cpvn_resolve_carbridge_target(scheme, appLib, appInfoSel, hasAppLib, idMap, envCfg, policySel, &resolvedBundle, &reasonTag);
        } else if ([target isEqualToString:@"__auto_tpms__"]) {
            id fallbackMatch = nil;
            NSString *fallbackBundle = nil;
            if (installedApps) {
                for (id info in installedApps) {
                    NSString *bid = cpvn_app_info_bundle_id(info);
                    if (!bid) continue;
                    NSString *disp = cpvn_fold_lower(cpvn_app_info_display_name(info));
                    NSString *bidLow = [bid lowercaseString];
                    BOOL match = ([bidLow rangeOfString:@"tpms"].location != NSNotFound ||
                                  [bidLow rangeOfString:@"tire"].location != NSNotFound ||
                                  [bidLow rangeOfString:@"apsuat"].location != NSNotFound ||
                                  [disp rangeOfString:@"tpms"].location != NSNotFound ||
                                  [disp rangeOfString:@"tire"].location != NSNotFound ||
                                  [disp rangeOfString:@"ap suat"].location != NSNotFound ||
                                  [disp rangeOfString:@"lop xe"].location != NSNotFound ||
                                  [disp rangeOfString:@"cam bien lop"].location != NSNotFound);
                    if (!match) continue;
                    if (hasPolicy && cpvn_app_info_can_display(envCfg, policySel, info)) {
                        resolvedInfo = info;
                        resolvedBundle = bid;
                        reasonTag = "auto_tpms_displayable";
                        break;
                    }
                    if (!fallbackMatch) {
                        fallbackMatch = info;
                        fallbackBundle = bid;
                    }
                }
            }
            if (!resolvedInfo && fallbackMatch) {
                resolvedInfo = fallbackMatch;
                resolvedBundle = fallbackBundle;
                reasonTag = "auto_tpms_fallback";
            }
        } else {
            id directInfo = cpvn_lookup_app_info(target, appLib, appInfoSel, hasAppLib, idMap, installedApps);
            if (directInfo && (!hasPolicy || cpvn_app_info_can_display(envCfg, policySel, directInfo))) {
                resolvedInfo = directInfo;
                resolvedBundle = cpvn_app_info_bundle_id(directInfo) ?: target;
                reasonTag = "direct_bundle";
            } else {
                NSString *linkId = [@"com.leftyfl1p.carbridge13.link." stringByAppendingString:target];
                id linkInfo = cpvn_lookup_app_info(linkId, appLib, appInfoSel, hasAppLib, idMap, installedApps);
                if (linkInfo && (!hasPolicy || cpvn_app_info_can_display(envCfg, policySel, linkInfo))) {
                    resolvedInfo = linkInfo;
                    resolvedBundle = cpvn_app_info_bundle_id(linkInfo) ?: linkId;
                    reasonTag = "carbridge_link";
                } else if (directInfo) {
                    resolvedInfo = directInfo;
                    resolvedBundle = cpvn_app_info_bundle_id(directInfo) ?: target;
                    reasonTag = "direct_unverified";
                }
            }
        }

        if (!resolvedInfo) {
            cpvn_carplay_openapp_ack(seq, 2ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENAPP seq=%llu target=%@ ok=0 reason=app_not_found", (unsigned long long)seq, target]);
            return;
        }

        NSDictionary *settings = @{
            @"CARActivationSettingAnimate": @1,
            @"CARActivationSettingWaitForCommit": @YES
        };
        Class launchInfoCls = NSClassFromString(@"CARApplicationLaunchInfo");
        SEL launchSel = NSSelectorFromString(@"launchInfoForApplication:withActivationSettings:");
        Class eventCls = NSClassFromString(@"CAREvent");
        SEL eventSel = NSSelectorFromString(@"eventWithType:context:");
        SEL handleSel = NSSelectorFromString(@"handleEvent:");
        if (!launchInfoCls || !launchSel || ![launchInfoCls respondsToSelector:launchSel] ||
            !eventCls || !eventSel || ![eventCls respondsToSelector:eventSel] ||
            !handleSel || ![dashboard respondsToSelector:handleSel]) {
            cpvn_carplay_openapp_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENAPP seq=%llu target=%@ bundle=%@ ok=0 reason=no_event_api", (unsigned long long)seq, target, resolvedBundle ?: @"none"]);
            return;
        }
        id launchInfo = ((id (*)(Class, SEL, id, id))objc_msgSend)(launchInfoCls, launchSel, resolvedInfo, settings);
        id event = launchInfo ? ((id (*)(Class, SEL, NSInteger, id))objc_msgSend)(eventCls, eventSel, (NSInteger)4, launchInfo) : nil;
        if (!event) {
            cpvn_carplay_openapp_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENAPP seq=%llu target=%@ bundle=%@ ok=0 reason=event_nil", (unsigned long long)seq, target, resolvedBundle ?: @"none"]);
            return;
        }
        if (envCfg) {
            SEL sessSel = NSSelectorFromString(@"session");
            if (sessSel && [envCfg respondsToSelector:sessSel]) {
                @try {
                    id session = ((id (*)(id, SEL))objc_msgSend)(envCfg, sessSel);
                    SEL takeSel = NSSelectorFromString(@"takeScreenForClient:reason:");
                    if (session && takeSel && [session respondsToSelector:takeSel]) {
                        ((void (*)(id, SEL, id, id))objc_msgSend)(session, takeSel, @"com.apple.CarPlayApp", @"iOS UI requested");
                    }
                } @catch (NSException *ex) { (void)ex; }
            }
        }
        ((void (*)(id, SEL, id))objc_msgSend)(dashboard, handleSel, event);
        cpvn_carplay_openapp_ack(seq, 1ULL);
        cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENAPP seq=%llu target=%@ bundle=%@ ok=1 reason=%s",
                  (unsigned long long)seq, target, resolvedBundle ?: @"none", reasonTag]);
    } @catch (NSException *ex) {
        cpvn_carplay_openapp_ack(seq, 3ULL);
        cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENAPP seq=%llu target=%@ ok=0 reason=exception ex=%@",
                  (unsigned long long)seq, target, ex.name ?: @"?"]);
    }
}

static void cpvn_handle_carplay_gohome_notify(void) {
    int fd = open(CPVN_CARPLAY_GOHOME_PATH, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) {
        return;
    }
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 || (uint64_t)st.st_size > CPVN_GOHOME_MAX_BYTES) {
        close(fd);
        (void)unlink(CPVN_CARPLAY_GOHOME_PATH);
        return;
    }
    char buf[CPVN_GOHOME_MAX_BYTES + 1];
    size_t total = 0;
    while (total < CPVN_GOHOME_MAX_BYTES) {
        ssize_t n = read(fd, buf + total, CPVN_GOHOME_MAX_BYTES - total);
        if (n <= 0) break;
        total += (size_t)n;
    }
    close(fd);
    (void)unlink(CPVN_CARPLAY_GOHOME_PATH);
    buf[total] = '\0';

    while (total > 0 && (buf[total - 1] == '\n' || buf[total - 1] == '\r' || buf[total - 1] == ' ')) {
        buf[--total] = '\0';
    }
    char *endPtr = NULL;
    unsigned long long seqULL = strtoull(buf, &endPtr, 10);
    if (!endPtr || *endPtr != '\0' || seqULL == 0ULL || seqULL > 0x3FFFFFFFFFFFFFFFULL) {
        return;
    }
    uint64_t seq = (uint64_t)seqULL;

    @try {
        id dashboard = cpvn_carplay_dashboard_instance();
        if (!dashboard) {
            cpvn_carplay_gohome_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_GOHOME seq=%llu ok=0 reason=no_dashboard", (unsigned long long)seq]);
            return;
        }
        SEL envCfgSel = NSSelectorFromString(@"environmentConfiguration");
        id envCfg = (envCfgSel && [dashboard respondsToSelector:envCfgSel]) ? ((id (*)(id, SEL))objc_msgSend)(dashboard, envCfgSel) : nil;
        if (envCfg) {
            SEL sessSel = NSSelectorFromString(@"session");
            if (sessSel && [envCfg respondsToSelector:sessSel]) {
                @try {
                    id session = ((id (*)(id, SEL))objc_msgSend)(envCfg, sessSel);
                    SEL takeSel = NSSelectorFromString(@"takeScreenForClient:reason:");
                    if (session && takeSel && [session respondsToSelector:takeSel]) {
                        ((void (*)(id, SEL, id, id))objc_msgSend)(session, takeSel, @"com.apple.CarPlayApp", @"iOS UI requested");
                    }
                } @catch (NSException *ex) { (void)ex; }
            }
        }
        Class eventCls = NSClassFromString(@"CAREvent");
        SEL eventSel = NSSelectorFromString(@"eventWithType:context:");
        SEL handleSel = NSSelectorFromString(@"handleEvent:");
        if (!eventCls || !eventSel || ![eventCls respondsToSelector:eventSel] ||
            !handleSel || ![dashboard respondsToSelector:handleSel]) {
            cpvn_carplay_gohome_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_GOHOME seq=%llu ok=0 reason=no_event_api", (unsigned long long)seq]);
            return;
        }
        id event = ((id (*)(Class, SEL, NSInteger, id))objc_msgSend)(eventCls, eventSel, (NSInteger)1, @"CPVNGoHome");
        if (!event) {
            cpvn_carplay_gohome_ack(seq, 3ULL);
            cpvn_log([NSString stringWithFormat:@"CARPLAY_GOHOME seq=%llu ok=0 reason=event_nil", (unsigned long long)seq]);
            return;
        }
        ((void (*)(id, SEL, id))objc_msgSend)(dashboard, handleSel, event);
        cpvn_carplay_gohome_ack(seq, 1ULL);
        cpvn_log([NSString stringWithFormat:@"CARPLAY_GOHOME seq=%llu ok=1 reason=ok", (unsigned long long)seq]);
    } @catch (NSException *ex) {
        cpvn_carplay_gohome_ack(seq, 3ULL);
        cpvn_log([NSString stringWithFormat:@"CARPLAY_GOHOME seq=%llu ok=0 reason=exception ex=%@",
                  (unsigned long long)seq, ex.name ?: @"?"]);
    }
}

static void cpvn_register_carplay_openapp_bridge(void) {
    if (!gIsCarPlayApp || gCarPlayOpenAppNotifyToken != NOTIFY_TOKEN_INVALID) {
        return;
    }
    if (gCarPlayOpenAppAckToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_CARPLAY_OPENAPP_ACK, &tok) == NOTIFY_STATUS_OK) {
            gCarPlayOpenAppAckToken = tok;
        }
    }
    uint32_t rc = notify_register_dispatch(CPVN_NOTIFY_CARPLAY_OPENAPP,
                                           &gCarPlayOpenAppNotifyToken,
                                           dispatch_get_main_queue(),
                                           ^(int token) {
                                               (void)token;
                                               @autoreleasepool {
                                                   cpvn_handle_carplay_openapp_notify();
                                               }
                                           });
    cpvn_log([NSString stringWithFormat:@"CARPLAY_OPENAPP_BRIDGE registered=%d rc=%u ack_ok=%d",
              rc == NOTIFY_STATUS_OK ? 1 : 0, rc, gCarPlayOpenAppAckToken != NOTIFY_TOKEN_INVALID ? 1 : 0]);
}

static void cpvn_carplay_godashboard_ack(uint64_t seq, uint64_t code) {
    if (seq == 0ULL) {
        return;
    }
    if (gCarPlayGoDashboardAckToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_CARPLAY_GODASHBOARD_ACK, &tok) == NOTIFY_STATUS_OK) {
            gCarPlayGoDashboardAckToken = tok;
        }
    }
    if (gCarPlayGoDashboardAckToken != NOTIFY_TOKEN_INVALID) {
        uint64_t packed = (seq << 2) | (code & 0x3ULL);
        (void)notify_set_state(gCarPlayGoDashboardAckToken, packed);
    }
}

static BOOL cpvn_query_integer_getter(id obj, NSString *selName, NSInteger *outVal) {
    if (outVal) *outVal = 0;
    if (!obj || !selName) {
        return NO;
    }
    SEL sel = NSSelectorFromString(selName);
    if (!sel || ![obj respondsToSelector:sel]) {
        return NO;
    }
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m || method_getNumberOfArguments(m) != 2u) {
        return NO;
    }
    char *ret = method_copyReturnType(m);
    if (!ret) {
        return NO;
    }
    BOOL ok = (strcmp(ret, "q") == 0 || strcmp(ret, "Q") == 0 || strcmp(ret, "l") == 0 || strcmp(ret, "i") == 0);
    free(ret);
    if (!ok) {
        return NO;
    }
    @try {
        NSInteger v = ((NSInteger (*)(id, SEL))objc_msgSend)(obj, sel);
        if (outVal) *outVal = v;
        return YES;
    } @catch (NSException *ex) {
        (void)ex;
        return NO;
    }
}

static BOOL cpvn_call_void_no_arg(id obj, NSString *selName) {
    if (!obj || !selName) {
        return NO;
    }
    SEL sel = NSSelectorFromString(selName);
    if (!sel || ![obj respondsToSelector:sel]) {
        return NO;
    }
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m || method_getNumberOfArguments(m) != 2u) {
        return NO;
    }
    char *ret = method_copyReturnType(m);
    BOOL isVoid = (ret && strcmp(ret, "v") == 0);
    if (ret) free(ret);
    if (!isVoid) {
        return NO;
    }
    @try {
        ((void (*)(id, SEL))objc_msgSend)(obj, sel);
        return YES;
    } @catch (NSException *ex) {
        (void)ex;
        return NO;
    }
}

static BOOL cpvn_call_void_bool_arg(id obj, NSString *selName, BOOL val) {
    if (!obj || !selName) {
        return NO;
    }
    SEL sel = NSSelectorFromString(selName);
    if (!sel || ![obj respondsToSelector:sel]) {
        return NO;
    }
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m || method_getNumberOfArguments(m) != 3u) {
        return NO;
    }
    char *ret = method_copyReturnType(m);
    char *arg = method_copyArgumentType(m, 2u);
    BOOL ok = (ret && strcmp(ret, "v") == 0 && arg && (strcmp(arg, "B") == 0 || strcmp(arg, "c") == 0));
    if (ret) free(ret);
    if (arg) free(arg);
    if (!ok) {
        return NO;
    }
    @try {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(obj, sel, val);
        return YES;
    } @catch (NSException *ex) {
        (void)ex;
        return NO;
    }
}

static BOOL cpvn_call_void_nsinteger_arg(id obj, NSString *selName, NSInteger val) {
    if (!obj || !selName) {
        return NO;
    }
    SEL sel = NSSelectorFromString(selName);
    if (!sel || ![obj respondsToSelector:sel]) {
        return NO;
    }
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m || method_getNumberOfArguments(m) != 3u) {
        return NO;
    }
    char *ret = method_copyReturnType(m);
    char *arg = method_copyArgumentType(m, 2u);
    BOOL ok = (ret && strcmp(ret, "v") == 0 && arg && (strcmp(arg, "q") == 0 || strcmp(arg, "Q") == 0 || strcmp(arg, "l") == 0 || strcmp(arg, "i") == 0));
    if (ret) free(ret);
    if (arg) free(arg);
    if (!ok) {
        return NO;
    }
    @try {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(obj, sel, val);
        return YES;
    } @catch (NSException *ex) {
        (void)ex;
        return NO;
    }
}

static id cpvn_query_id_getter(id obj, NSString *selName) {
    if (!obj || !selName) {
        return nil;
    }
    SEL sel = NSSelectorFromString(selName);
    if (!sel || ![obj respondsToSelector:sel]) {
        return nil;
    }
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m || method_getNumberOfArguments(m) != 2u) {
        return nil;
    }
    char *ret = method_copyReturnType(m);
    BOOL isObj = (ret && ret[0] == '@');
    if (ret) free(ret);
    if (!isObj) {
        return nil;
    }
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
    } @catch (NSException *ex) {
        (void)ex;
        return nil;
    }
}

static uint64_t cpvn_execute_go_dashboard(uint64_t seq, const char *sourceTag) {
    const char *src = sourceTag ? sourceTag : "ipc";
    @try {
        id dashboard = cpvn_carplay_dashboard_instance();
        if (!dashboard) {
            cpvn_log([NSString stringWithFormat:@"CARPLAY_GODASHBOARD seq=%llu src=%s ok=0 reason=no_dashboard",
                      (unsigned long long)seq, src]);
            return 3ULL;
        }

        /* Detect active/foreground app & home/root VC safely (read-only) */
        id stateProv = cpvn_query_id_getter(dashboard, @"dashboardStateProvider");
        id activeBundleObj = cpvn_query_id_getter(stateProv, @"activeBundleIdentifier");
        NSString *activeBundle = [activeBundleObj isKindOfClass:[NSString class]] ? (NSString *)activeBundleObj : nil;
        NSInteger pageType = -1;
        BOOL hasPageType = cpvn_query_integer_getter(stateProv, @"pageType", &pageType);

        id activeApp = cpvn_query_id_getter(dashboard, @"activeApplication")
                    ?: cpvn_query_id_getter(dashboard, @"foregroundApplication")
                    ?: cpvn_query_id_getter(dashboard, @"currentApplication");
        BOOL isDashboardBundle = (activeBundle != nil && [activeBundle isEqualToString:@"com.apple.CarPlay.dashboard"]);
        BOOL hasActiveApp = (activeApp != nil) || (activeBundle != nil && activeBundle.length > 0 && !isDashboardBundle);

        id rootVC = cpvn_query_id_getter(dashboard, @"rootViewController")
                 ?: cpvn_query_id_getter(dashboard, @"currentBaseViewController")
                 ?: cpvn_query_id_getter(dashboard, @"baseViewController");
        id homeVC = cpvn_query_id_getter(dashboard, @"homeViewController")
                 ?: cpvn_query_id_getter(rootVC, @"homeViewController")
                 ?: cpvn_query_id_getter(rootVC, @"currentBaseViewController")
                 ?: cpvn_query_id_getter(rootVC, @"todayViewController");

        BOOL isDashFlag = NO;
        BOOL hasDashFlag = cpvn_query_bool_getter(dashboard, @"isShowingDashboard", &isDashFlag)
                        || cpvn_query_bool_getter(dashboard, @"isDashboardVisible", &isDashFlag)
                        || cpvn_query_bool_getter(dashboard, @"showingDashboard", &isDashFlag)
                        || cpvn_query_bool_getter(rootVC, @"isShowingDashboard", &isDashFlag)
                        || cpvn_query_bool_getter(homeVC, @"_onDashboardPage", &isDashFlag)
                        || cpvn_query_bool_getter(homeVC, @"isShowingDashboard", &isDashFlag)
                        || cpvn_query_bool_getter(homeVC, @"isShowingTodayView", &isDashFlag);

        NSInteger pageIdx = -1;
        BOOL hasPageIdx = cpvn_query_integer_getter(homeVC, @"currentPageIndex", &pageIdx)
                       || cpvn_query_integer_getter(rootVC, @"currentPageIndex", &pageIdx)
                       || cpvn_query_integer_getter(dashboard, @"currentPageIndex", &pageIdx);

        /* Already showing Split-Screen Dashboard? Never toggle blindly! (iOS 15.8.8 reports com.apple.CarPlay.dashboard with page=100 pageType=1; Icon Grid is page=101) */
        if (!hasActiveApp && ((isDashboardBundle && (pageIdx == 100 || pageType == 1)) || (hasDashFlag && isDashFlag) || (hasPageIdx && pageIdx == 0))) {
            cpvn_log([NSString stringWithFormat:@"CARPLAY_GODASH seq=%llu src=%s ok=1 code=2 reason=already_dashboard bundle=%@ page=%ld pageType=%ld hasDashFlag=%d dashFlag=%d",
                      (unsigned long long)seq, src, activeBundle ?: @"-", (long)pageIdx, (long)pageType, hasDashFlag ? 1 : 0, isDashFlag ? 1 : 0]);
            return 2ULL;
        }

        /* Step 1: Prefer explicit non-toggling Dashboard / Today view selectors */
        static NSString *const kDashBoolSelectors[] = {
            @"setTodayViewActive:",
            @"showDashboardWithAnimation:",
            @"setDashboardVisible:",
            @"showTodayViewController:"
        };
        static NSString *const kDashVoidSelectors[] = {
            @"presentDashboard",
            @"switchToDashboard",
            @"activateDashboard",
            @"showDashboard"
        };
        id targets[3] = { dashboard, rootVC, homeVC };
        if (!hasActiveApp) {
            for (int ti = 0; ti < 3; ti++) {
                id tgt = targets[ti];
                if (!tgt) continue;
                for (size_t si = 0; si < sizeof(kDashBoolSelectors) / sizeof(kDashBoolSelectors[0]); si++) {
                    if (cpvn_call_void_bool_arg(tgt, kDashBoolSelectors[si], YES)) {
                        cpvn_log([NSString stringWithFormat:@"CARPLAY_GODASH seq=%llu src=%s ok=1 code=1 via=%@ prev_page=%ld",
                                  (unsigned long long)seq, src, kDashBoolSelectors[si], (long)pageIdx]);
                        return 1ULL;
                    }
                }
                for (size_t si = 0; si < sizeof(kDashVoidSelectors) / sizeof(kDashVoidSelectors[0]); si++) {
                    if (cpvn_call_void_no_arg(tgt, kDashVoidSelectors[si])) {
                        cpvn_log([NSString stringWithFormat:@"CARPLAY_GODASH seq=%llu src=%s ok=1 code=1 via=%@ prev_page=%ld",
                                  (unsigned long long)seq, src, kDashVoidSelectors[si], (long)pageIdx]);
                        return 1ULL;
                    }
                }
            }
        }

        /* Step 2: If positively on icon grid (no active app & pageIdx > 0 or _onDashboardPage==NO), snap to page 0 explicitly */
        if (!hasActiveApp && ((hasPageIdx && pageIdx > 0) || (hasDashFlag && !isDashFlag))) {
            for (int ti = 0; ti < 3; ti++) {
                if (cpvn_call_void_nsinteger_arg(targets[ti], @"setCurrentPageIndex:", 0) ||
                    cpvn_call_void_nsinteger_arg(targets[ti], @"scrollToPage:", 0)) {
                    cpvn_log([NSString stringWithFormat:@"CARPLAY_GODASH seq=%llu src=%s ok=1 code=1 via=page0 prev_page=%ld pageType=%ld",
                              (unsigned long long)seq, src, (long)pageIdx, (long)pageType]);
                    return 1ULL;
                }
            }
            if (hasPageIdx && pageIdx > 0) {
                cpvn_log([NSString stringWithFormat:@"CARPLAY_GODASH seq=%llu src=%s ok=0 code=3 reason=icon_grid_no_direct_api page=%ld hasPageType=%d",
                          (unsigned long long)seq, src, (long)pageIdx, hasPageType ? 1 : 0]);
                return 3ULL;
            }
        }

        /* Step 3: Safe CAREvent(type=1) return when an app (e.g. Google Maps) is active or state unknown */
        id envCfg = cpvn_query_id_getter(dashboard, @"environmentConfiguration");
        if (envCfg) {
            id session = cpvn_query_id_getter(envCfg, @"session");
            SEL takeSel = NSSelectorFromString(@"takeScreenForClient:reason:");
            if (session && takeSel && [session respondsToSelector:takeSel]) {
                @try {
                    ((void (*)(id, SEL, id, id))objc_msgSend)(session, takeSel, @"com.apple.CarPlayApp", @"iOS UI requested");
                } @catch (NSException *ex) { (void)ex; }
            }
        }
        Class eventCls = NSClassFromString(@"CAREvent");
        SEL eventSel = NSSelectorFromString(@"eventWithType:context:");
        SEL handleSel = NSSelectorFromString(@"handleEvent:");
        if (!eventCls || !eventSel || ![eventCls respondsToSelector:eventSel] ||
            !handleSel || ![dashboard respondsToSelector:handleSel]) {
            cpvn_log([NSString stringWithFormat:@"CARPLAY_GODASH seq=%llu src=%s ok=0 code=3 reason=no_event_api",
                      (unsigned long long)seq, src]);
            return 3ULL;
        }
        id event = ((id (*)(Class, SEL, NSInteger, id))objc_msgSend)(eventCls, eventSel, (NSInteger)1, @"CPVNGoDashboard");
        if (!event) {
            cpvn_log([NSString stringWithFormat:@"CARPLAY_GODASH seq=%llu src=%s ok=0 code=3 reason=event_nil",
                      (unsigned long long)seq, src]);
            return 3ULL;
        }
        ((void (*)(id, SEL, id))objc_msgSend)(dashboard, handleSel, event);
        cpvn_log([NSString stringWithFormat:@"CARPLAY_GODASH seq=%llu src=%s ok=1 code=1 via=car_event_1 active=%d bundle=%@ page=%ld pageType=%ld",
                  (unsigned long long)seq, src, hasActiveApp ? 1 : 0, activeBundle ?: @"-", (long)pageIdx, (long)pageType]);

        /* Single 0.35s follow-up check: if landed on icon grid (page > 0 or _onDashboardPage == NO), switch once to Dashboard */
        if (hasActiveApp) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * (double)NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                               @autoreleasepool {
                                   id d2 = cpvn_carplay_dashboard_instance();
                                   if (!d2) return;
                                   id r2 = cpvn_query_id_getter(d2, @"rootViewController")
                                        ?: cpvn_query_id_getter(d2, @"currentBaseViewController")
                                        ?: cpvn_query_id_getter(d2, @"baseViewController");
                                   id h2 = cpvn_query_id_getter(d2, @"homeViewController")
                                        ?: cpvn_query_id_getter(r2, @"homeViewController")
                                        ?: cpvn_query_id_getter(r2, @"currentBaseViewController")
                                        ?: cpvn_query_id_getter(r2, @"todayViewController");
                                   NSInteger p2 = -1;
                                   BOOL hasP2 = cpvn_query_integer_getter(h2, @"currentPageIndex", &p2)
                                             || cpvn_query_integer_getter(r2, @"currentPageIndex", &p2)
                                             || cpvn_query_integer_getter(d2, @"currentPageIndex", &p2);
                                   BOOL onDash2 = YES;
                                   BOOL hasOnDash2 = cpvn_query_bool_getter(h2, @"_onDashboardPage", &onDash2)
                                                  || cpvn_query_bool_getter(h2, @"isShowingDashboard", &onDash2)
                                                  || cpvn_query_bool_getter(d2, @"isShowingDashboard", &onDash2);
                                   BOOL alreadyOnDash2 = (hasOnDash2 && onDash2) || (hasP2 && p2 == 100);
                                   if (alreadyOnDash2) {
                                       cpvn_log([NSString stringWithFormat:@"CARPLAY_GODASH_FOLLOWUP seq=%llu page=%ld onDash=%d switched=none_already_dash",
                                                 (unsigned long long)seq, (long)p2, hasOnDash2 ? (onDash2 ? 1 : 0) : -1]);
                                   } else if ((hasP2 && p2 > 0) || (hasOnDash2 && !onDash2)) {
                                       id tgts2[3] = { h2, r2, d2 };
                                       NSString *switched = nil;
                                       for (int i = 0; i < 3 && !switched; i++) {
                                           if (!tgts2[i]) continue;
                                           if (cpvn_call_void_nsinteger_arg(tgts2[i], @"setCurrentPageIndex:", 0)) {
                                               switched = @"setCurrentPageIndex_0";
                                           } else if (cpvn_call_void_bool_arg(tgts2[i], @"setTodayViewActive:", YES)) {
                                               switched = @"setTodayViewActive_YES";
                                           } else if (cpvn_call_void_nsinteger_arg(tgts2[i], @"scrollToPage:", 0)) {
                                               switched = @"scrollToPage_0";
                                           }
                                       }
                                       cpvn_log([NSString stringWithFormat:@"CARPLAY_GODASH_FOLLOWUP seq=%llu page=%ld onDash=%d switched=%@",
                                                 (unsigned long long)seq, (long)p2, hasOnDash2 ? (onDash2 ? 1 : 0) : -1, switched ?: @"none"]);
                                   }
                               }
                           });
        }
        return 1ULL;
    } @catch (NSException *ex) {
        cpvn_log([NSString stringWithFormat:@"CARPLAY_GODASHBOARD seq=%llu src=%s ok=0 code=3 reason=exception ex=%@",
                  (unsigned long long)seq, src, ex.name ?: @"?"]);
        return 3ULL;
    }
}

static void cpvn_handle_carplay_godashboard_notify(void) {
    int fd = open(CPVN_CARPLAY_GODASHBOARD_PATH, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) {
        return;
    }
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 || (uint64_t)st.st_size > CPVN_GODASHBOARD_MAX_BYTES) {
        close(fd);
        (void)unlink(CPVN_CARPLAY_GODASHBOARD_PATH);
        return;
    }
    char buf[CPVN_GODASHBOARD_MAX_BYTES + 1];
    size_t total = 0;
    while (total < CPVN_GODASHBOARD_MAX_BYTES) {
        ssize_t n = read(fd, buf + total, CPVN_GODASHBOARD_MAX_BYTES - total);
        if (n <= 0) break;
        total += (size_t)n;
    }
    close(fd);
    (void)unlink(CPVN_CARPLAY_GODASHBOARD_PATH);
    buf[total] = '\0';

    while (total > 0 && (buf[total - 1] == '\n' || buf[total - 1] == '\r' || buf[total - 1] == ' ')) {
        buf[--total] = '\0';
    }
    char *endPtr = NULL;
    unsigned long long seqULL = strtoull(buf, &endPtr, 10);
    if (!endPtr || *endPtr != '\0' || seqULL == 0ULL || seqULL > 0x3FFFFFFFFFFFFFFFULL) {
        return;
    }
    uint64_t seq = (uint64_t)seqULL;
    uint64_t code = cpvn_execute_go_dashboard(seq, "ipc");
    cpvn_carplay_godashboard_ack(seq, code);
}

static void cpvn_register_carplay_gohome_bridge(void) {
    if (!gIsCarPlayApp || gCarPlayGoHomeNotifyToken != NOTIFY_TOKEN_INVALID) {
        return;
    }
    if (gCarPlayGoHomeAckToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_CARPLAY_GOHOME_ACK, &tok) == NOTIFY_STATUS_OK) {
            gCarPlayGoHomeAckToken = tok;
        }
    }
    uint32_t rc = notify_register_dispatch(CPVN_NOTIFY_CARPLAY_GOHOME,
                                           &gCarPlayGoHomeNotifyToken,
                                           dispatch_get_main_queue(),
                                           ^(int token) {
                                               (void)token;
                                               @autoreleasepool {
                                                   cpvn_handle_carplay_gohome_notify();
                                               }
                                           });
    cpvn_log([NSString stringWithFormat:@"CARPLAY_GOHOME_BRIDGE registered=%d rc=%u ack_ok=%d",
              rc == NOTIFY_STATUS_OK ? 1 : 0, rc, gCarPlayGoHomeAckToken != NOTIFY_TOKEN_INVALID ? 1 : 0]);
}

static void cpvn_register_carplay_godashboard_bridge(void) {
    if (!gIsCarPlayApp || gCarPlayGoDashboardNotifyToken != NOTIFY_TOKEN_INVALID) {
        return;
    }
    if (gCarPlayGoDashboardAckToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_CARPLAY_GODASHBOARD_ACK, &tok) == NOTIFY_STATUS_OK) {
            gCarPlayGoDashboardAckToken = tok;
        }
    }
    uint32_t rc = notify_register_dispatch(CPVN_NOTIFY_CARPLAY_GODASHBOARD,
                                           &gCarPlayGoDashboardNotifyToken,
                                           dispatch_get_main_queue(),
                                           ^(int token) {
                                               (void)token;
                                               @autoreleasepool {
                                                   cpvn_handle_carplay_godashboard_notify();
                                               }
                                           });
    cpvn_log([NSString stringWithFormat:@"CARPLAY_GODASHBOARD_BRIDGE registered=%d rc=%u ack_ok=%d",
              rc == NOTIFY_STATUS_OK ? 1 : 0, rc, gCarPlayGoDashboardAckToken != NOTIFY_TOKEN_INVALID ? 1 : 0]);
}

/* ---- CarPlay.app read-only diagnostic app dump ---- */
static void cpvn_carplay_dump_ack(uint64_t seq, uint64_t code) {
    if (gCarPlayDumpAckToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_CARPLAY_DUMP_ACK, &tok) == NOTIFY_STATUS_OK) {
            gCarPlayDumpAckToken = tok;
        }
    }
    if (gCarPlayDumpAckToken != NOTIFY_TOKEN_INVALID) {
        uint64_t packed = (seq << 2) | (code & 0x3ULL);
        (void)notify_set_state(gCarPlayDumpAckToken, packed);
    }
}

static NSDictionary *cpvn_diag_rect_dict(CGRect r) {
    return @{
        @"x": @(isfinite(r.origin.x) ? r.origin.x : 0.0),
        @"y": @(isfinite(r.origin.y) ? r.origin.y : 0.0),
        @"width": @(isfinite(r.size.width) ? r.size.width : 0.0),
        @"height": @(isfinite(r.size.height) ? r.size.height : 0.0)
    };
}

static NSDictionary *cpvn_diag_insets_dict(UIEdgeInsets e) {
    return @{
        @"top": @(isfinite(e.top) ? e.top : 0.0),
        @"left": @(isfinite(e.left) ? e.left : 0.0),
        @"bottom": @(isfinite(e.bottom) ? e.bottom : 0.0),
        @"right": @(isfinite(e.right) ? e.right : 0.0)
    };
}

static id cpvn_diag_safe_bool(id obj, NSString *selName) {
    if (!obj || !selName) {
        return [NSNull null];
    }
    BOOL val = NO;
    if (cpvn_query_bool_getter(obj, selName, &val)) {
        return @(val);
    }
    return [NSNull null];
}

static NSDictionary *cpvn_diag_vc_tree(UIViewController *vc, int depth, int *remaining) {
    if (!vc || !remaining || *remaining <= 0) {
        return nil;
    }
    (*remaining)--;
    CGRect frame = CGRectZero;
    UIEdgeInsets safe = UIEdgeInsetsZero;
    BOOL hidden = NO;
    @try {
        if (vc.isViewLoaded && vc.view) {
            frame = vc.view.frame;
            hidden = vc.view.hidden;
            safe = vc.view.safeAreaInsets;
        }
    } @catch (NSException *ex) { (void)ex; }
    NSMutableDictionary *node = [@{
        @"class": NSStringFromClass([vc class]) ?: @"?",
        @"frame": cpvn_diag_rect_dict(frame),
        @"hidden": @(hidden),
        @"safe_area": cpvn_diag_insets_dict(safe)
    } mutableCopy];
    if (depth > 0 && *remaining > 0) {
        NSMutableArray *children = [NSMutableArray array];
        @try {
            for (UIViewController *child in vc.childViewControllers) {
                if (*remaining <= 0) break;
                NSDictionary *childDict = cpvn_diag_vc_tree(child, depth - 1, remaining);
                if (childDict) [children addObject:childDict];
            }
        } @catch (NSException *ex) { (void)ex; }
        if (children.count > 0) {
            node[@"children"] = children;
        }
    }
    return node;
}

static void cpvn_handle_carplay_dump_notify(int token) {
    uint64_t seq = 0;
    (void)notify_get_state(token, &seq);
    @try {
        id dashboard = cpvn_carplay_dashboard_instance();
        UIWindowScene *scene = cpvn_carplay_window_scene(dashboard);
        CGRect bounds = CGRectZero;
        if (scene) {
            bounds = scene.coordinateSpace.bounds;
            if (CGRectIsEmpty(bounds) && scene.screen) {
                bounds = scene.screen.bounds;
            }
        }
        UIEdgeInsets insets = cpvn_dashboard_status_bar_insets(dashboard);
        CGFloat statusLvl = -1.0;
        CGFloat notifLvl = -1.0;
        CGFloat hudLvl = cpvn_compute_hud_window_level(dashboard, &statusLvl, &notifLvl);

        NSDictionary *idMap = nil;
        id envCfg = nil;
        SEL policySel = NSSelectorFromString(@"policyForApplicationInfo:");
        if (dashboard) {
            SEL idMapSel = NSSelectorFromString(@"identifierToAppInfoMap");
            if (idMapSel && [dashboard respondsToSelector:idMapSel]) {
                id m = ((id (*)(id, SEL))objc_msgSend)(dashboard, idMapSel);
                if ([m isKindOfClass:[NSDictionary class]]) idMap = (NSDictionary *)m;
            }
            SEL envCfgSel = NSSelectorFromString(@"environmentConfiguration");
            if (envCfgSel && [dashboard respondsToSelector:envCfgSel]) {
                envCfg = ((id (*)(id, SEL))objc_msgSend)(dashboard, envCfgSel);
            }
        }

        NSMutableArray<NSDictionary *> *apps = [NSMutableArray array];
        if (idMap) {
            NSArray<NSString *> *sortedKeys = [[idMap allKeys] sortedArrayUsingSelector:@selector(compare:)];
            for (NSString *bid in sortedKeys) {
                if (![bid isKindOfClass:[NSString class]]) continue;
                id info = idMap[bid];
                BOOL canDisplay = cpvn_app_info_can_display(envCfg, policySel, info);
                BOOL hasDecl = cpvn_app_info_has_carplay_declaration(info);
                BOOL cbBridged = cpvn_app_info_is_cb_bridged(info);
                NSString *dispName = cpvn_app_info_display_name(info);
                [apps addObject:@{
                    @"bundle_id": bid,
                    @"display_name": dispName,
                    @"can_display_on_car_screen": @(canDisplay),
                    @"has_carplay_declaration": @(hasDecl),
                    @"cb_bridged": @(cbBridged),
                    @"source": @"scene_map"
                }];
            }
        }

        id appLib = cpvn_carplay_application_library();
        NSArray *installedApps = cpvn_all_installed_carplay_apps(appLib);
        NSMutableArray<NSDictionary *> *appLibEntries = [NSMutableArray array];
        if (installedApps) {
            for (id info in installedApps) {
                NSString *bid = cpvn_app_info_bundle_id(info);
                if (!bid) continue;
                BOOL canDisplay = cpvn_app_info_can_display(envCfg, policySel, info);
                BOOL hasDecl = cpvn_app_info_has_carplay_declaration(info);
                BOOL cbBridged = cpvn_app_info_is_cb_bridged(info);
                NSString *dispName = cpvn_app_info_display_name(info);
                [appLibEntries addObject:@{
                    @"bundle_id": bid,
                    @"display_name": dispName,
                    @"can_display_on_car_screen": @(canDisplay),
                    @"has_carplay_declaration": @(hasDecl),
                    @"cb_bridged": @(cbBridged),
                    @"source": @"app_lib"
                }];
            }
            [appLibEntries sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                return [a[@"bundle_id"] compare:b[@"bundle_id"]];
            }];
            [apps addObjectsFromArray:appLibEntries];
        }

        NSMutableSet<NSString *> *bridgedBundles = [NSMutableSet set];
        NSDictionary *cbPlists = cpvn_scan_carbridge_plists(bridgedBundles);

        /* Read-only diagnostics for Step 2 (CarPlay split-dashboard geometry / windows / classes) */
        NSString *dashClass = dashboard ? (NSStringFromClass([dashboard class]) ?: @"?") : @"nil";
        NSString *envCfgClass = envCfg ? (NSStringFromClass([envCfg class]) ?: @"?") : @"nil";
        NSMutableArray<NSDictionary *> *winEntries = [NSMutableArray array];
        NSMutableArray<NSDictionary *> *vcTrees = [NSMutableArray array];
        NSArray<UIWindow *> *sceneWindows = nil;
        if (scene) {
            @try {
                sceneWindows = scene.windows;
            } @catch (NSException *ex) { (void)ex; }
        }
        int vcBudget = 24;
        if (sceneWindows) {
            for (UIWindow *win in sceneWindows) {
                UIEdgeInsets wSafe = UIEdgeInsetsZero;
                NSString *rootCls = @"nil";
                @try {
                    wSafe = win.safeAreaInsets;
                    if (win.rootViewController) {
                        rootCls = NSStringFromClass([win.rootViewController class]) ?: @"?";
                        if (vcBudget > 0 && !win.hidden) {
                            NSDictionary *tree = cpvn_diag_vc_tree(win.rootViewController, 2, &vcBudget);
                            if (tree) [vcTrees addObject:tree];
                        }
                    }
                } @catch (NSException *ex) { (void)ex; }
                [winEntries addObject:@{
                    @"class": NSStringFromClass([win class]) ?: @"?",
                    @"frame": cpvn_diag_rect_dict(win.frame),
                    @"level": @(win.windowLevel),
                    @"hidden": @(win.hidden),
                    @"alpha": @(win.alpha),
                    @"user_interaction_enabled": @(win.userInteractionEnabled),
                    @"root_vc_class": rootCls,
                    @"safe_area": cpvn_diag_insets_dict(wSafe)
                }];
            }
        }

        CGRect scrBounds = CGRectZero;
        CGRect scrNativeBounds = CGRectZero;
        CGFloat scrScale = 0.0;
        NSInteger sceneActState = -1;
        if (scene) {
            sceneActState = (NSInteger)scene.activationState;
            if (scene.screen) {
                scrBounds = scene.screen.bounds;
                scrNativeBounds = scene.screen.nativeBounds;
                scrScale = scene.screen.scale;
            }
        }

        static NSString *const kDiagClasses[] = {
            @"CARDashboard",
            @"CAREnvironmentConfiguration",
            @"CARRootStatusBarViewController",
            @"CARApplicationLibrary",
            @"DBDashboard",
            @"DBDashboardController",
            @"DBDashboardHomeViewController",
            @"DBAppDockViewController",
            @"DBStatusBarViewController",
            @"DBNotificationViewController",
            @"DBNowPlayingWidgetViewController",
            @"DBMapsWidgetViewController",
            @"CRSUIWallpaper",
            @"CPSWindow"
        };
        NSMutableDictionary<NSString *, NSNumber *> *keyClasses = [NSMutableDictionary dictionary];
        for (size_t i = 0; i < sizeof(kDiagClasses) / sizeof(kDiagClasses[0]); ++i) {
            NSString *cname = kDiagClasses[i];
            keyClasses[cname] = @(NSClassFromString(cname) != nil);
        }

        NSDictionary *rhdFlags = @{
            @"env_right_hand_drive": cpvn_diag_safe_bool(envCfg, @"rightHandDrive"),
            @"env_is_right_hand_drive": cpvn_diag_safe_bool(envCfg, @"isRightHandDrive"),
            @"env_is_connected": cpvn_diag_safe_bool(envCfg, @"isConnected"),
            @"dash_right_hand_drive": cpvn_diag_safe_bool(dashboard, @"rightHandDrive"),
            @"dash_is_right_hand_drive": cpvn_diag_safe_bool(dashboard, @"isRightHandDrive"),
            @"dash_dock_enabled": cpvn_diag_safe_bool(dashboard, @"dockEnabled")
        };

        NSDictionary *diagnostics = @{
            @"read_only": @YES,
            @"dashboard_class": dashClass,
            @"env_cfg_class": envCfgClass,
            @"scene_activation_state": @(sceneActState),
            @"screen_scale": @(scrScale),
            @"screen_bounds": cpvn_diag_rect_dict(scrBounds),
            @"screen_native_bounds": cpvn_diag_rect_dict(scrNativeBounds),
            @"coordinate_bounds": cpvn_diag_rect_dict(bounds),
            @"rhd_flags": rhdFlags,
            @"windows_count": @(winEntries.count),
            @"windows": winEntries,
            @"vc_trees": vcTrees,
            @"key_classes": keyClasses
        };

        NSDictionary *report = @{
            @"version": @CPVN_VERSION,
            @"dashboard_present": @(dashboard != nil),
            @"window_scene_present": @(scene != nil),
            @"screen_bounds": cpvn_diag_rect_dict(bounds),
            @"status_bar_insets": cpvn_diag_insets_dict(insets),
            @"window_levels": @{
                @"status_bar": @(statusLvl),
                @"notification": @(notifLvl),
                @"hud": @(hudLvl)
            },
            @"diagnostics": diagnostics,
            @"apps_count": @(apps.count),
            @"app_lib_count": @(appLibEntries.count),
            @"apps": apps,
            @"url_handlers": @{
                @"vnd.youtube.music": cpvn_url_handler_bundle_ids(@"vnd.youtube.music"),
                @"youtubemusic": cpvn_url_handler_bundle_ids(@"youtubemusic"),
                @"vnd.youtube": cpvn_url_handler_bundle_ids(@"vnd.youtube"),
                @"youtube": cpvn_url_handler_bundle_ids(@"youtube"),
                @"comgooglemaps": cpvn_url_handler_bundle_ids(@"comgooglemaps")
            },
            @"carbridge_plists": cbPlists,
            @"carbridge_bridged_bundles": [[bridgedBundles allObjects] sortedArrayUsingSelector:@selector(compare:)]
        };
        cpvn_log([NSString stringWithFormat:@"CARPLAY_DUMP_DIAG dash=%@ env=%@ act=%ld screen=%.0fx%.0f@%.1f insets={%.0f,%.0f,%.0f,%.0f} wins=%lu rhd=%@",
                  dashClass, envCfgClass, (long)sceneActState,
                  bounds.size.width, bounds.size.height, scrScale,
                  insets.top, insets.left, insets.bottom, insets.right,
                  (unsigned long)winEntries.count, rhdFlags[@"env_right_hand_drive"]]);

        NSData *json = [NSJSONSerialization dataWithJSONObject:report options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys) error:nil];
        if (!json || json.length == 0) {
            cpvn_carplay_dump_ack(seq, 3ULL);
            return;
        }
        NSString *tmpPath = [NSString stringWithFormat:@"/var/jb/tmp/.carplay-vn-voice-carplay-apps.%d.tmp", (int)getpid()];
        const char *cTmp = tmpPath.fileSystemRepresentation;
        const char *cDst = CPVN_CARPLAY_APPS_DUMP_PATH;
        int fd = open(cTmp, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
        if (fd < 0) {
            cpvn_carplay_dump_ack(seq, 3ULL);
            return;
        }
        ssize_t written = write(fd, json.bytes, json.length);
        close(fd);
        if (written != (ssize_t)json.length) {
            (void)unlink(cTmp);
            cpvn_carplay_dump_ack(seq, 3ULL);
            return;
        }
        (void)chmod(cTmp, 0644);
        if (rename(cTmp, cDst) != 0) {
            (void)unlink(cTmp);
            cpvn_carplay_dump_ack(seq, 3ULL);
            return;
        }
        cpvn_carplay_dump_ack(seq, 1ULL);
        cpvn_log([NSString stringWithFormat:@"CARPLAY_DUMP seq=%llu apps=%lu app_lib=%lu plists=%lu ok=1",
                  (unsigned long long)seq, (unsigned long)apps.count, (unsigned long)appLibEntries.count, (unsigned long)cbPlists.count]);
    } @catch (NSException *ex) {
        cpvn_carplay_dump_ack(seq, 3ULL);
        cpvn_log([NSString stringWithFormat:@"CARPLAY_DUMP seq=%llu ok=0 ex=%@", (unsigned long long)seq, ex.name ?: @"?"]);
    }
}

static void cpvn_register_carplay_dump_bridge(void) {
    if (!gIsCarPlayApp || gCarPlayDumpNotifyToken != NOTIFY_TOKEN_INVALID) {
        return;
    }
    if (gCarPlayDumpAckToken == NOTIFY_TOKEN_INVALID) {
        int tok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_CARPLAY_DUMP_ACK, &tok) == NOTIFY_STATUS_OK) {
            gCarPlayDumpAckToken = tok;
        }
    }
    uint32_t rc = notify_register_dispatch(CPVN_NOTIFY_CARPLAY_DUMP,
                                           &gCarPlayDumpNotifyToken,
                                           dispatch_get_main_queue(),
                                           ^(int token) {
                                               @autoreleasepool {
                                                   cpvn_handle_carplay_dump_notify(token);
                                               }
                                           });
    cpvn_log([NSString stringWithFormat:@"CARPLAY_DUMP_BRIDGE registered=%d rc=%u ack_ok=%d",
              rc == NOTIFY_STATUS_OK ? 1 : 0, rc, gCarPlayDumpAckToken != NOTIFY_TOKEN_INVALID ? 1 : 0]);
}

static void cpvn_probe_carplay_dash_api(void) {
    @try {
        static NSString *const kClasses[] = {
            @"CARDashboard",
            @"CARRootViewController",
            @"CARHomeViewController",
            @"DBDashboard",
            @"DBDashboardRootViewController",
            @"DBDashboardHomeViewController"
        };
        static NSString *const kKeywords[] = {
            @"home", @"dashboard", @"today", @"page", @"split",
            @"event", @"baseview", @"icon", @"root"
        };
        static const NSUInteger kMaxMethods = 45u;
        NSUInteger totalMatched = 0;
        for (size_t ci = 0; ci < sizeof(kClasses) / sizeof(kClasses[0]); ci++) {
            NSString *clsName = kClasses[ci];
            Class cls = NSClassFromString(clsName);
            if (!cls) {
                cpvn_log([NSString stringWithFormat:@"CARPLAY_DASH_API class=%@ present=0", clsName]);
                continue;
            }
            unsigned int count = 0;
            Method *methods = class_copyMethodList(cls, &count);
            NSUInteger clsMatched = 0;
            cpvn_log([NSString stringWithFormat:@"CARPLAY_DASH_API class=%@ present=1 method_count=%u", clsName, count]);
            if (methods) {
                for (unsigned int mi = 0; mi < count && totalMatched < kMaxMethods; mi++) {
                    SEL sel = method_getName(methods[mi]);
                    const char *selCStr = sel ? sel_getName(sel) : NULL;
                    if (!selCStr) {
                        continue;
                    }
                    NSString *selStr = [NSString stringWithUTF8String:selCStr];
                    if (!selStr) {
                        continue;
                    }
                    BOOL hit = NO;
                    for (size_t ki = 0; ki < sizeof(kKeywords) / sizeof(kKeywords[0]); ki++) {
                        if ([selStr rangeOfString:kKeywords[ki] options:NSCaseInsensitiveSearch].location != NSNotFound) {
                            hit = YES;
                            break;
                        }
                    }
                    if (!hit) {
                        continue;
                    }
                    const char *enc = method_getTypeEncoding(methods[mi]) ?: "?";
                    cpvn_log([NSString stringWithFormat:@"CARPLAY_DASH_API %@ -%@ [%s]", clsName, selStr, enc]);
                    clsMatched++;
                    totalMatched++;
                }
                free(methods);
            }
            cpvn_log([NSString stringWithFormat:@"CARPLAY_DASH_API done class=%@ matched=%lu total=%lu",
                      clsName, (unsigned long)clsMatched, (unsigned long)totalMatched]);
        }
    } @catch (NSException *ex) {
        cpvn_log([NSString stringWithFormat:@"CARPLAY_DASH_API exception=%@", ex.name ?: @"unknown"]);
    }
}

static void cpvn_install_tweak(void) {
    /* Dynamic load SiriActivation & CarPlay without link-time dependencies */
    void *siriHandle = dlopen("/System/Library/PrivateFrameworks/SiriActivation.framework/SiriActivation", RTLD_LAZY | RTLD_NOLOAD);
    if (!siriHandle && gIsSpringBoard) {
        siriHandle = dlopen("/System/Library/PrivateFrameworks/SiriActivation.framework/SiriActivation", RTLD_LAZY);
    }
    if (siriHandle) {
        void *sym = dlsym(siriHandle, "SASRequestSourceGetName");
        if (sym) {
            gSASRequestSourceGetName = (cpvn_req_src_name_fn)sym;
        }
    }
    void *carHandle = dlopen("/System/Library/Frameworks/CarPlay.framework/CarPlay", RTLD_LAZY);
    cpvn_prefs_t prefs = cpvn_load_prefs();

    cpvn_log([NSString stringWithFormat:@"INIT v%s active_intercept=1 enabled=%d short=%d long=%d btn5=%d btn6=%d grace=%.1f bubble=%d debounce=%.2f siriActivation=%d carPlayFw=%d carPlay=%@",
              CPVN_VERSION,
              prefs.enabled ? 1 : 0,
              prefs.interceptShortPress ? 1 : 0,
              prefs.interceptLongPress ? 1 : 0,
              prefs.interceptCarPlayBtn5 ? 1 : 0,
              prefs.interceptCarPlayBtn6 ? 1 : 0,
              prefs.carPlayStartupGraceSec,
              prefs.floatingBubbleEnabled ? 1 : 0,
              prefs.debounceSec,
              siriHandle != NULL ? 1 : 0,
              carHandle != NULL ? 1 : 0,
              cpvn_carplay_connected_str()]);

    /* Install CarPlay & SpringBoard steering-wheel hooks */
    Class slpbsCls = NSClassFromString(@"SiriLongPressButtonSource");
    if (slpbsCls) {
        cpvn_hook_void0(slpbsCls, @"SiriLongPressButtonSource", @"didRecognizeLongPress", (IMP)hk_SLPBS_didLongPress, &gOrig_SLPBS_didLongPress);
        cpvn_hook_void0(slpbsCls, @"SiriLongPressButtonSource", @"didRecognizeButtonSinglePressUp", (IMP)hk_SLPBS_didSingleUp, &gOrig_SLPBS_didSingleUp);
        cpvn_hook_ts(slpbsCls, @"SiriLongPressButtonSource", @"prepareForActivationWithTimestamp:",
                     (IMP)hk_SLPBS_prep_v, &gOrig_SLPBS_prep_v, (IMP)hk_SLPBS_prep_id, &gOrig_SLPBS_prep_id);
        cpvn_hook_ts(slpbsCls, @"SiriLongPressButtonSource", @"speechInteractionActivityWithTimestamp:",
                     (IMP)hk_SLPBS_speech_v, &gOrig_SLPBS_speech_v, (IMP)hk_SLPBS_speech_id, &gOrig_SLPBS_speech_id);
    }

    if (gIsSpringBoard) {
        Class sasCls = NSClassFromString(@"SiriActivationService");
        if (sasCls) {
            cpvn_hook_sas_bool_q_id(sasCls, @"_shouldRejectActivationWithButtonIdentifier:activationAssertions:", (IMP)hk_SAS_shouldReject, &gOrig_SAS_shouldReject);
            cpvn_hook_sas_void_q_d(sasCls, @"prewarmFromButtonIdentifier:longPressInterval:", (IMP)hk_SAS_prewarm, &gOrig_SAS_prewarm);
            cpvn_hook_sas_void_q(sasCls, @"cancelPrewarmFromButtonIdentifier:", (IMP)hk_SAS_cancelPrewarm, &gOrig_SAS_cancelPrewarm);
            cpvn_hook_sas_btn_down(sasCls);
            cpvn_hook_sas_btn_up(sasCls);
            cpvn_hook_sas_void_q_id(sasCls, @"buttonLongPressFromButtonIdentifier:context:", (IMP)hk_SAS_btnLongPress, &gOrig_SAS_btnLongPress);
            cpvn_hook_sas_void_q(sasCls, @"buttonTapFromButtonIdentifier:", (IMP)hk_SAS_btnTap, &gOrig_SAS_btnTap);
            cpvn_hook_sas_void_q_id(sasCls, @"activationRequestFromButtonIdentifier:context:", (IMP)hk_SAS_actFromBtn, &gOrig_SAS_actFromBtn);
            cpvn_hook_sas_handle_act_req(sasCls);
            cpvn_hook_sas_handle_act_req_state(sasCls);
        }
        cpvn_register_openurl_bridge();
    }
    if (gIsCarPlayApp) {
        cpvn_register_carplay_openurl_bridge();
        cpvn_register_hud_bridge();
        cpvn_register_carplay_focus_bridge();
        cpvn_register_carplay_openapp_bridge();
        cpvn_register_carplay_gohome_bridge();
        cpvn_register_carplay_godashboard_bridge();
        cpvn_register_carplay_dump_bridge();
        cpvn_record_carplay_init_ts();
        dispatch_async(dispatch_get_main_queue(), ^{
            @autoreleasepool {
                [[CPVNBubbleController shared] registerSceneObservers];
                [[CPVNBubbleController shared] ensureVisibleIfEnabled];
            }
        });
        static const double kBubbleRetryDelays[3] = { 1.5, 3.5, 6.0 };
        for (size_t ri = 0; ri < 3; ri++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kBubbleRetryDelays[ri] * (double)NSEC_PER_SEC)),
                           dispatch_get_main_queue(),
                           ^{
                               @autoreleasepool {
                                   [[CPVNBubbleController shared] ensureVisibleIfEnabled];
                               }
                           });
        }
        /* One-shot read-only CarPlay Dashboard API probe for v0.5.0 prep (ZERO hooks, ZERO mutation) */
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0),
                       ^{
                           @autoreleasepool {
                               static dispatch_once_t dashProbeOnce;
                               dispatch_once(&dashProbeOnce, ^{
                                   cpvn_probe_carplay_dash_api();
                               });
                           }
                       });
    }
}

/* ========================================================================
 * Isolated sandbox-safe YouTube Music in-process bridge
 * NEVER touches /var/jb/tmp, SiriActivation, SpringBoard, or CarPlay.
 * Logs strictly to NSTemporaryDirectory()/carplay-vn-voice-ytm.log (256KB).
 * ======================================================================== */

#define CPVN_YTM_MAX_LOG_BYTES (256u * 1024u)
#define CPVN_YTM_MAX_INTROSPECT_METHODS 80u

typedef Boolean (*cpvn_ytm_mr_send_cmd_fn)(uint32_t command, CFDictionaryRef options);
typedef BOOL (*cpvn_ytm_app_openurl_imp_t)(id, SEL, id, id, id);
typedef void (*cpvn_ytm_scene_openurl_imp_t)(id, SEL, id, id);
typedef void (*cpvn_ytm_set_root_tpl_imp_t)(id, SEL, id);
typedef void (*cpvn_ytm_play_media_id_imp_t)(id, SEL, id, id);

static pthread_mutex_t gYTMLogMutex = PTHREAD_MUTEX_INITIALIZER;
static char gYTMLogPath[512] = { 0 };
static char gYTMLogOldPath[512] = { 0 };
static int gYTMOpenURLNotifyToken = NOTIFY_TOKEN_INVALID;
static int gYTMVidHiToken = NOTIFY_TOKEN_INVALID;
static int gYTMVidLoToken = NOTIFY_TOKEN_INVALID;
static int gYTMOpenURLAckToken = NOTIFY_TOKEN_INVALID;
static uint16_t gYTMLastHandledSeq = 0;
static uint16_t gYTMInFlightSeq = 0;
static double gYTMBridgeRegSec = 0.0;
static uint8_t gYTMLastAckStatus = 0;
static uint8_t gYTMLastAckMethod = 0;
static uint32_t gYTMLastAckDetail = 0;
static uint64_t gYTMCtorUptimeMs = 0;
__weak static id gYTMCarPlayContentController = nil;

static cpvn_ytm_app_openurl_imp_t gOrig_YTMApp_openURL = NULL;
static cpvn_ytm_scene_openurl_imp_t gOrig_YTMScene_openURLContexts = NULL;
static cpvn_ytm_set_root_tpl_imp_t gOrig_YTMCP_setRootTemplate = NULL;

static void cpvn_ytm_resolve_log_path(void) {
    NSString *tmpDir = NSTemporaryDirectory();
    if (!tmpDir || tmpDir.length == 0) {
        return;
    }
    NSString *logFile = [tmpDir stringByAppendingPathComponent:@"carplay-vn-voice-ytm.log"];
    NSString *oldFile = [tmpDir stringByAppendingPathComponent:@"carplay-vn-voice-ytm.log.1"];
    const char *cLog = logFile.fileSystemRepresentation;
    const char *cOld = oldFile.fileSystemRepresentation;
    pthread_mutex_lock(&gYTMLogMutex);
    if (cLog && cLog[0] != '\0') {
        strlcpy(gYTMLogPath, cLog, sizeof(gYTMLogPath));
    }
    if (cOld && cOld[0] != '\0') {
        strlcpy(gYTMLogOldPath, cOld, sizeof(gYTMLogOldPath));
    }
    pthread_mutex_unlock(&gYTMLogMutex);
}

static void cpvn_ytm_log(NSString *message) {
    if (!message) {
        return;
    }
    time_t now = time(NULL);
    struct tm tmBuf;
    char ts[32];
    gmtime_r(&now, &tmBuf);
    strftime(ts, sizeof(ts), "%Y-%m-%dT%H:%M:%SZ", &tmBuf);

    NSString *line = [NSString stringWithFormat:@"%s [ytm] %@\n", ts, message];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    if (!data || data.length == 0) {
        return;
    }

    pthread_mutex_lock(&gYTMLogMutex);
    if (gYTMLogPath[0] != '\0') {
        struct stat st;
        if (stat(gYTMLogPath, &st) == 0 &&
            (uint64_t)st.st_size + (uint64_t)data.length > CPVN_YTM_MAX_LOG_BYTES) {
            if (gYTMLogOldPath[0] != '\0') {
                (void)rename(gYTMLogPath, gYTMLogOldPath);
            }
        }
        int fd = open(gYTMLogPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (fd >= 0) {
            (void)write(fd, data.bytes, data.length);
            close(fd);
        }
    }
    pthread_mutex_unlock(&gYTMLogMutex);
}

static BOOL cpvn_ytm_selector_interesting(const char *name) {
    if (!name) {
        return NO;
    }
    static const char *const kKeywords[] = {
        "openURL", "URL", "url", "play", "Play",
        "carPlay", "CarPlay", "rootTemplate", "RootTemplate",
        "deepLink", "DeepLink", "media", "Media", "scene"
    };
    size_t i;
    for (i = 0; i < sizeof(kKeywords) / sizeof(kKeywords[0]); i++) {
        if (strstr(name, kKeywords[i]) != NULL) {
            return YES;
        }
    }
    return NO;
}

static void cpvn_ytm_introspect_classes(void) {
    static NSString *const kClasses[] = {
        @"YTMAppDelegate",
        @"YTMSceneDelegate",
        @"YTMCarPlaySceneDelegate",
        @"YTMCarPlayContentController",
        @"YTMDeepLinkController"
    };
    NSUInteger totalMatched = 0;
    size_t ci;
    for (ci = 0; ci < sizeof(kClasses) / sizeof(kClasses[0]); ci++) {
        NSString *clsName = kClasses[ci];
        Class cls = NSClassFromString(clsName);
        if (!cls) {
            cpvn_ytm_log([NSString stringWithFormat:@"INTROSPECT class=%@ present=0", clsName]);
            continue;
        }
        unsigned int count = 0;
        Method *methods = class_copyMethodList(cls, &count);
        NSUInteger clsMatched = 0;
        cpvn_ytm_log([NSString stringWithFormat:@"INTROSPECT class=%@ present=1 method_count=%u", clsName, count]);
        if (methods) {
            unsigned int mi;
            for (mi = 0; mi < count && totalMatched < CPVN_YTM_MAX_INTROSPECT_METHODS; mi++) {
                SEL sel = method_getName(methods[mi]);
                const char *selName = sel ? sel_getName(sel) : NULL;
                if (!cpvn_ytm_selector_interesting(selName)) {
                    continue;
                }
                const char *enc = method_getTypeEncoding(methods[mi]) ?: "?";
                cpvn_ytm_log([NSString stringWithFormat:@"INTROSPECT_M %@ -%s [%s]", clsName, selName, enc]);
                clsMatched++;
                totalMatched++;
            }
            free(methods);
        }
        cpvn_ytm_log([NSString stringWithFormat:@"INTROSPECT_DONE class=%@ matched=%lu total=%lu",
                      clsName, (unsigned long)clsMatched, (unsigned long)totalMatched]);
    }
}

static void cpvn_ytm_post_ack(uint16_t seq, uint8_t status, uint8_t methodCode, uint32_t detailFlags) {
    if (gYTMOpenURLAckToken == NOTIFY_TOKEN_INVALID) {
        return;
    }
    uint64_t packed = cpvn_pack_ytm_ack(seq, status, methodCode, detailFlags);
    uint32_t rcState = notify_set_state(gYTMOpenURLAckToken, packed);
    uint32_t rcPost = notify_post(CPVN_NOTIFY_YTM_OPENURL_ACK);
    if (rcState != NOTIFY_STATUS_OK || rcPost != NOTIFY_STATUS_OK) {
        cpvn_ytm_log([NSString stringWithFormat:@"YTM_ACK_ERR seq=%u state_rc=%u post_rc=%u", seq, rcState, rcPost]);
    }
}

static NSString *cpvn_ytm_app_state_name(UIApplicationState st) {
    switch (st) {
        case UIApplicationStateActive: return @"active";
        case UIApplicationStateInactive: return @"inactive";
        case UIApplicationStateBackground: return @"background";
        default: return @"unknown";
    }
}

static void cpvn_ytm_snapshot_now_playing(BOOL *outPresent,
                                          NSString * __autoreleasing *outTitle,
                                          NSString * __autoreleasing *outArtist,
                                          double *outRate) {
    BOOL present = NO;
    NSString *title = @"";
    NSString *artist = @"";
    double rate = 0.0;

    static void *mpHandle = NULL;
    static dispatch_once_t mpOnce;
    static NSString *keyTitle = nil;
    static NSString *keyArtist = nil;
    static NSString *keyRate = nil;
    dispatch_once(&mpOnce, ^{
        mpHandle = dlopen("/System/Library/Frameworks/MediaPlayer.framework/MediaPlayer", RTLD_LAZY);
        if (mpHandle) {
            CFStringRef *symTitle = (CFStringRef *)dlsym(mpHandle, "MPMediaItemPropertyTitle");
            CFStringRef *symArtist = (CFStringRef *)dlsym(mpHandle, "MPMediaItemPropertyArtist");
            CFStringRef *symRate = (CFStringRef *)dlsym(mpHandle, "MPNowPlayingInfoPropertyPlaybackRate");
            if (symTitle && *symTitle) keyTitle = (__bridge NSString *)(*symTitle);
            if (symArtist && *symArtist) keyArtist = (__bridge NSString *)(*symArtist);
            if (symRate && *symRate) keyRate = (__bridge NSString *)(*symRate);
        }
        if (!keyTitle) keyTitle = @"title";
        if (!keyArtist) keyArtist = @"artist";
        if (!keyRate) keyRate = @"playbackRate";
    });

    @try {
        Class centerCls = NSClassFromString(@"MPNowPlayingInfoCenter");
        SEL defaultSel = NSSelectorFromString(@"defaultCenter");
        SEL infoSel = NSSelectorFromString(@"nowPlayingInfo");
        if (centerCls && [centerCls respondsToSelector:defaultSel]) {
            id center = ((id (*)(id, SEL))objc_msgSend)(centerCls, defaultSel);
            if (center && [center respondsToSelector:infoSel]) {
                id rawInfo = ((id (*)(id, SEL))objc_msgSend)(center, infoSel);
                if ([rawInfo isKindOfClass:[NSDictionary class]]) {
                    NSDictionary *info = (NSDictionary *)rawInfo;
                    present = YES;
                    id rawTitle = info[keyTitle] ?: info[@"title"];
                    id rawArtist = info[keyArtist] ?: info[@"artist"];
                    id rawRate = info[keyRate] ?: info[@"playbackRate"];
                    if ([rawTitle isKindOfClass:[NSString class]]) title = (NSString *)rawTitle;
                    if ([rawArtist isKindOfClass:[NSString class]]) artist = (NSString *)rawArtist;
                    if ([rawRate respondsToSelector:@selector(doubleValue)]) rate = [rawRate doubleValue];
                }
            }
        }
    } @catch (NSException *ex) {
        cpvn_ytm_log([NSString stringWithFormat:@"YTM_NP_EX name=%@", ex.name ?: @"?"]);
    }

    if (outPresent) *outPresent = present;
    if (outTitle) *outTitle = title;
    if (outArtist) *outArtist = artist;
    if (outRate) *outRate = rate;
}

static BOOL cpvn_ytm_send_mr_play(void) {
    static cpvn_ytm_mr_send_cmd_fn fn = NULL;
    static dispatch_once_t mrOnce;
    dispatch_once(&mrOnce, ^{
        void *mrHandle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
        if (mrHandle) {
            fn = (cpvn_ytm_mr_send_cmd_fn)dlsym(mrHandle, "MRMediaRemoteSendCommand");
        }
    });
    if (!fn) {
        return NO;
    }
    Boolean ok = fn(0u, NULL);
    return ok ? YES : NO;
}

static BOOL cpvn_ytm_invoke_delegate_openurl(UIApplication *app,
                                             id delegate,
                                             NSURL *url,
                                             BOOL *outThrew) {
    if (outThrew) *outThrew = NO;
    if (!app || !delegate || !url) {
        return NO;
    }
    SEL sel = @selector(application:openURL:options:);
    if (![delegate respondsToSelector:sel]) {
        return NO;
    }
    @try {
        return ((BOOL (*)(id, SEL, id, id, id))objc_msgSend)(delegate, sel, app, url, @{});
    } @catch (NSException *ex) {
        if (outThrew) *outThrew = YES;
        cpvn_ytm_log([NSString stringWithFormat:@"YTM_OPENURL_EX url_scheme=%@ ex=%@ reason=%@",
                      url.scheme ?: @"?", ex.name ?: @"?", ex.reason ?: @""]);
        return NO;
    }
}

static BOOL cpvn_ytm_try_play_media_item_id(NSString *videoId, uint16_t seq, NSString *trigger) {
    id ctrl = gYTMCarPlayContentController;
    SEL playSel = NSSelectorFromString(@"playMediaItemID:withCompletion:");
    if (!ctrl || ![ctrl respondsToSelector:playSel]) {
        return NO;
    }
    Method m = class_getInstanceMethod([ctrl class], playSel);
    if (!m || method_getNumberOfArguments(m) != 4u) {
        cpvn_ytm_log([NSString stringWithFormat:@"YTM_PLAY_MEDIA_ID seq=%u trigger=%@ skipped=bad_arity",
                      seq, trigger ?: @"?"]);
        return NO;
    }
    @try {
        void (^completion)(uintptr_t, uintptr_t) = ^(uintptr_t arg0, uintptr_t arg1) {
            cpvn_ytm_log([NSString stringWithFormat:@"YTM_PLAY_MEDIA_ID_DONE seq=%u vid=%@ a0=0x%lx a1=0x%lx",
                          seq, videoId ?: @"?", (unsigned long)arg0, (unsigned long)arg1]);
        };
        ((cpvn_ytm_play_media_id_imp_t)objc_msgSend)(ctrl, playSel, videoId, completion);
        cpvn_ytm_log([NSString stringWithFormat:@"YTM_PLAY_MEDIA_ID seq=%u vid=%@ trigger=%@ invoked=1",
                      seq, videoId ?: @"?", trigger ?: @"?"]);
        return YES;
    } @catch (NSException *ex) {
        cpvn_ytm_log([NSString stringWithFormat:@"YTM_PLAY_MEDIA_ID_EX seq=%u vid=%@ ex=%@ reason=%@",
                      seq, videoId ?: @"?", ex.name ?: @"?", ex.reason ?: @""]);
        return NO;
    }
}

static BOOL hk_YTMApp_openURL(id self, SEL _cmd, id app, id url, id options) {
    NSURL *nsUrl = [url isKindOfClass:[NSURL class]] ? (NSURL *)url : nil;
    NSArray *optKeys = [options isKindOfClass:[NSDictionary class]] ? [(NSDictionary *)options allKeys] : @[];
    BOOL res = NO;
    if (gOrig_YTMApp_openURL) {
        res = gOrig_YTMApp_openURL(self, _cmd, app, url, options);
    }
    cpvn_ytm_log([NSString stringWithFormat:@"OBS_APP_OPENURL url=%@ opts=%@ ret=%d",
                  nsUrl.absoluteString ?: @"nil",
                  [optKeys componentsJoinedByString:@","] ?: @"",
                  res ? 1 : 0]);
    return res;
}

static void hk_YTMScene_openURLContexts(id self, SEL _cmd, id scene, id contexts) {
    NSMutableArray<NSString *> *urls = [NSMutableArray array];
    if ([contexts respondsToSelector:@selector(countByEnumeratingWithState:objects:count:)]) {
        for (id ctx in contexts) {
            SEL urlSel = NSSelectorFromString(@"URL");
            if ([ctx respondsToSelector:urlSel]) {
                id u = ((id (*)(id, SEL))objc_msgSend)(ctx, urlSel);
                if ([u isKindOfClass:[NSURL class]]) {
                    NSString *abs = [(NSURL *)u absoluteString];
                    if (abs) [urls addObject:abs];
                }
            }
        }
    }
    cpvn_ytm_log([NSString stringWithFormat:@"OBS_SCENE_OPENURL count=%lu urls=%@",
                  (unsigned long)urls.count,
                  [urls componentsJoinedByString:@"|"] ?: @""]);
    if (gOrig_YTMScene_openURLContexts) {
        gOrig_YTMScene_openURLContexts(self, _cmd, scene, contexts);
    }
}

static void hk_YTMCP_setRootTemplate(id self, SEL _cmd, id tpl) {
    gYTMCarPlayContentController = self;
    cpvn_ytm_log([NSString stringWithFormat:@"OBS_CP_SET_ROOT ctrl=%@ tpl=%@",
                  NSStringFromClass([self class]) ?: @"?",
                  tpl ? (NSStringFromClass([tpl class]) ?: @"?") : @"nil"]);
    if (gOrig_YTMCP_setRootTemplate) {
        gOrig_YTMCP_setRootTemplate(self, _cmd, tpl);
    }
}

static void cpvn_ytm_handle_openurl_notify_attempt(NSUInteger attempt) {
    if (gYTMVidHiToken == NOTIFY_TOKEN_INVALID || gYTMVidLoToken == NOTIFY_TOKEN_INVALID) {
        return;
    }
    uint64_t hi = 0;
    uint64_t lo = 0;
    uint32_t rcHi = notify_get_state(gYTMVidHiToken, &hi);
    uint32_t rcLo = notify_get_state(gYTMVidLoToken, &lo);
    if (rcHi != NOTIFY_STATUS_OK || rcLo != NOTIFY_STATUS_OK) {
        cpvn_ytm_log([NSString stringWithFormat:@"YTM_OPENURL_STATE_ERR hi_rc=%u lo_rc=%u", rcHi, rcLo]);
        return;
    }

    char vidBuf[CPVN_YTM_VIDEO_ID_LEN + 1u];
    uint16_t seq = 0;
    uint8_t flags = 0;
    if (cpvn_unpack_ytm_ipc(hi, lo, vidBuf, sizeof(vidBuf), &seq, &flags) != 0) {
        cpvn_ytm_log([NSString stringWithFormat:@"YTM_OPENURL_REJECT hi=0x%016llx lo=0x%016llx",
                      (unsigned long long)hi, (unsigned long long)lo]);
        return;
    }

    if (seq == gYTMLastHandledSeq) {
        cpvn_ytm_log([NSString stringWithFormat:@"YTM_OPENURL_DUP seq=%u vid=%s", seq, vidBuf]);
        cpvn_ytm_post_ack(seq,
                          gYTMLastAckStatus != 0 ? gYTMLastAckStatus : CPVN_YTM_STATUS_OK,
                          gYTMLastAckMethod,
                          gYTMLastAckDetail | CPVN_YTM_DETAIL_DUPLICATE_SEQ);
        return;
    }
    if (attempt == 0u && gYTMInFlightSeq != 0u && seq == gYTMInFlightSeq) {
        cpvn_ytm_log([NSString stringWithFormat:@"YTM_OPENURL_INFLIGHT seq=%u vid=%s", seq, vidBuf]);
        return;
    }

    UIApplication *app = [UIApplication sharedApplication];
    id delegate = app ? app.delegate : nil;
    BOOL delegateReady = (delegate != nil && [delegate respondsToSelector:@selector(application:openURL:options:)]);
    if (!delegateReady) {
        /* Cold-start guard: do NOT poison gYTMLastHandledSeq while YTMAppDelegate is initializing */
        if (attempt < 10u) {
            gYTMInFlightSeq = seq;
            cpvn_ytm_log([NSString stringWithFormat:@"YTM_DELEGATE_WAIT seq=%u vid=%s attempt=%lu", seq, vidBuf, (unsigned long)attempt]);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(),
                           ^{
                               @autoreleasepool {
                                   cpvn_ytm_handle_openurl_notify_attempt(attempt + 1u);
                               }
                           });
            return;
        }
        gYTMInFlightSeq = 0;
        cpvn_ytm_log([NSString stringWithFormat:@"YTM_DELEGATE_TIMEOUT seq=%u vid=%s attempts=%lu", seq, vidBuf, (unsigned long)attempt]);
        cpvn_ytm_post_ack(seq, CPVN_YTM_STATUS_ERR, CPVN_YTM_METHOD_NONE, CPVN_YTM_DETAIL_NO_DELEGATE);
        return;
    }

    NSString *videoId = [NSString stringWithUTF8String:vidBuf];
    BOOL radio = (flags & CPVN_YTM_FLAG_RADIO) != 0;
    BOOL preferYTM = (flags & CPVN_YTM_FLAG_PREFER_YTM_SCHEME) != 0;
    BOOL forcePlay = (flags & CPVN_YTM_FLAG_FORCE_PLAY_IF_PAUSED) != 0;
    BOOL allowFallback = (flags & CPVN_YTM_FLAG_ALLOW_FALLBACK_URLS) != 0;

    BOOL beforePresent = NO;
    NSString *beforeTitle = @"";
    NSString *beforeArtist = @"";
    double beforeRate = 0.0;
    cpvn_ytm_snapshot_now_playing(&beforePresent, &beforeTitle, &beforeArtist, &beforeRate);

    UIApplicationState appState = app ? app.applicationState : UIApplicationStateBackground;

    uint32_t detailFlags = 0;
    if (appState == UIApplicationStateActive) {
        detailFlags |= CPVN_YTM_DETAIL_APP_ACTIVE;
    } else if (appState == UIApplicationStateInactive) {
        detailFlags |= CPVN_YTM_DETAIL_APP_INACTIVE;
    } else {
        detailFlags |= CPVN_YTM_DETAIL_APP_BACKGROUND;
    }
    if (beforePresent) {
        detailFlags |= CPVN_YTM_DETAIL_NOWPLAYING_PRESENT;
    }
    if (gYTMCarPlayContentController != nil) {
        detailFlags |= CPVN_YTM_DETAIL_CARPLAY_CTRL_PRESENT;
    }

    NSString *plainYTMUrlStr = [NSString stringWithFormat:@"youtubemusic://music.youtube.com/watch?v=%s", vidBuf];
    NSString *httpsUrlStr = [NSString stringWithFormat:@"https://music.youtube.com/watch?v=%s", vidBuf];
    NSString *primaryUrlStr = nil;
    uint8_t primaryMethod = CPVN_YTM_METHOD_PLAIN_YTM;

    /* v0.5.1: On iOS 15.8.8 + YouTubeMusic 8.21.3, &list=RDAMVM returns ret=1 yet NEVER switches tracks.
     * Always use plain youtubemusic://music.youtube.com/watch?v=VIDEOID as primary when prefer_ytm is set. */
    if (preferYTM || !radio) {
        primaryUrlStr = plainYTMUrlStr;
        primaryMethod = CPVN_YTM_METHOD_PLAIN_YTM;
    } else {
        primaryUrlStr = [NSString stringWithFormat:@"vnd.youtube.music://music.youtube.com/watch?v=%s&list=RDAMVM%s&feature=applinks", vidBuf, vidBuf];
        primaryMethod = CPVN_YTM_METHOD_APPLINK_VND;
    }

    uint8_t status = CPVN_YTM_STATUS_NO;
    uint8_t methodCode = CPVN_YTM_METHOD_NONE;
    BOOL threw = NO;
    BOOL ok = NO;

    if (!delegate || ![delegate respondsToSelector:@selector(application:openURL:options:)]) {
        status = CPVN_YTM_STATUS_ERR;
        detailFlags |= CPVN_YTM_DETAIL_NO_DELEGATE;
    } else {
        NSURL *primaryURL = [NSURL URLWithString:primaryUrlStr];
        ok = cpvn_ytm_invoke_delegate_openurl(app, delegate, primaryURL, &threw);
        if (ok) {
            status = CPVN_YTM_STATUS_OK;
            methodCode = primaryMethod;
            detailFlags |= CPVN_YTM_DETAIL_DELEGATE_OK;
        } else {
            if (threw) {
                detailFlags |= CPVN_YTM_DETAIL_EXCEPTION;
            }
            double bridgeAgeSec = (gYTMBridgeRegSec > 0.0) ? (cpvn_monotonic_sec() - gYTMBridgeRegSec) : 999.0;
            BOOL isColdWindow = (beforeTitle.length == 0 || bridgeAgeSec < 4.0);
            if (!threw && attempt < 1u && isColdWindow) {
                /* Cold-start in-bridge retry: wait 1.2s non-blocking before retrying plain youtubemusic://
                 * so daemon does not prematurely fall back to full-screen launch while YTM finishes booting. */
                gYTMInFlightSeq = seq;
                cpvn_ytm_log([NSString stringWithFormat:@"YTM_COLD_RETRY_WAIT seq=%u vid=%@ attempt=%lu age=%.2f before_len=%lu delay=1.2",
                              seq, videoId, (unsigned long)attempt, bridgeAgeSec, (unsigned long)beforeTitle.length]);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * (double)NSEC_PER_SEC)),
                               dispatch_get_main_queue(),
                               ^{
                                   @autoreleasepool {
                                       cpvn_ytm_handle_openurl_notify_attempt(attempt + 1u);
                                   }
                               });
                return;
            }
            if (allowFallback && ![primaryUrlStr isEqualToString:plainYTMUrlStr]) {
                BOOL fbThrew = NO;
                NSURL *plainURL = [NSURL URLWithString:plainYTMUrlStr];
                ok = cpvn_ytm_invoke_delegate_openurl(app, delegate, plainURL, &fbThrew);
                if (fbThrew) {
                    detailFlags |= CPVN_YTM_DETAIL_EXCEPTION;
                }
                if (ok) {
                    status = CPVN_YTM_STATUS_OK;
                    methodCode = CPVN_YTM_METHOD_PLAIN_YTM;
                    detailFlags |= (CPVN_YTM_DETAIL_DELEGATE_OK | CPVN_YTM_DETAIL_FALLBACK_USED);
                }
            }
            if (!ok && allowFallback) {
                BOOL fbThrew = NO;
                NSURL *httpsURL = [NSURL URLWithString:httpsUrlStr];
                ok = cpvn_ytm_invoke_delegate_openurl(app, delegate, httpsURL, &fbThrew);
                if (fbThrew) {
                    detailFlags |= CPVN_YTM_DETAIL_EXCEPTION;
                }
                if (ok) {
                    status = CPVN_YTM_STATUS_OK;
                    methodCode = CPVN_YTM_METHOD_HTTPS;
                    detailFlags |= (CPVN_YTM_DETAIL_DELEGATE_OK | CPVN_YTM_DETAIL_FALLBACK_USED);
                }
            }
            if (!ok) {
                status = (detailFlags & CPVN_YTM_DETAIL_EXCEPTION) ? CPVN_YTM_STATUS_ERR : CPVN_YTM_STATUS_NO;
            }
        }
    }

    gYTMInFlightSeq = 0;
    gYTMLastHandledSeq = seq;
    gYTMLastAckStatus = status;
    gYTMLastAckMethod = methodCode;
    gYTMLastAckDetail = detailFlags;
    cpvn_ytm_post_ack(seq, status, methodCode, detailFlags);

    double verifyDelaySec = 2.5;
    double loadingGraceSec = 1.5;
    double verify2DelaySec = 2.0;
    cpvn_ytm_log([NSString stringWithFormat:@"YTM_OPENURL seq=%u vid=%@ flags=0x%02x prefer_ytm=%d primary_method=%u verify_delay=%.1f attempt=%lu state=%@ before_title=\"%@\" before_artist=\"%@\" before_rate=%.2f ok=%d status=%u method=%u detail=0x%08x",
                  seq, videoId, flags, preferYTM ? 1 : 0, primaryMethod, verifyDelaySec, (unsigned long)attempt,
                  cpvn_ytm_app_state_name(appState),
                  beforeTitle, beforeArtist, beforeRate,
                  ok ? 1 : 0, status, methodCode, detailFlags]);

    NSString *savedBeforeTitle = [beforeTitle copy];
    void (^retryPlainAndVerify2)(void) = ^{
        if (gYTMLastHandledSeq != seq) {
            cpvn_ytm_log([NSString stringWithFormat:@"YTM_VERIFY_SUPERSEDED seq=%u latest=%u stage=retry", seq, gYTMLastHandledSeq]);
            return;
        }
        id ctrl = gYTMCarPlayContentController;
        SEL playSel = NSSelectorFromString(@"playMediaItemID:withCompletion:");
        BOOL playAvail = (ctrl != nil && [ctrl respondsToSelector:playSel]);
        cpvn_ytm_log([NSString stringWithFormat:@"YTM_VERIFY_UNCHANGED seq=%u vid=%@ play_media_avail=%d",
                      seq, videoId, playAvail ? 1 : 0]);

        UIApplication *curApp = [UIApplication sharedApplication];
        id curDelegate = curApp ? curApp.delegate : nil;
        BOOL retryThrew = NO;
        NSURL *retryURL = [NSURL URLWithString:plainYTMUrlStr];
        BOOL retryOk = cpvn_ytm_invoke_delegate_openurl(curApp, curDelegate, retryURL, &retryThrew);
        cpvn_ytm_log([NSString stringWithFormat:@"YTM_RETRY_PLAIN seq=%u vid=%@ ok=%d threw=%d verify2_delay=%.1f",
                      seq, videoId, retryOk ? 1 : 0, retryThrew ? 1 : 0, verify2DelaySec]);
        if (!retryOk && playAvail) {
            cpvn_ytm_try_play_media_item_id(videoId, seq, @"retry_plain_no");
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(verify2DelaySec * (double)NSEC_PER_SEC)),
                       dispatch_get_main_queue(),
                       ^{
                           @autoreleasepool {
                               if (gYTMLastHandledSeq != seq) {
                                   cpvn_ytm_log([NSString stringWithFormat:@"YTM_VERIFY_SUPERSEDED seq=%u latest=%u stage=verify2", seq, gYTMLastHandledSeq]);
                                   return;
                               }
                               BOOL p2 = NO;
                               NSString *t2 = @"";
                               NSString *a2 = @"";
                               double r2 = 0.0;
                               cpvn_ytm_snapshot_now_playing(&p2, &t2, &a2, &r2);
                               BOOL ch2 = NO;
                               if (savedBeforeTitle.length > 0) {
                                   ch2 = (t2.length > 0 && ![t2 isEqualToString:savedBeforeTitle]);
                               } else {
                                   ch2 = (t2.length > 0 || r2 > 0.5);
                               }
                               cpvn_ytm_log([NSString stringWithFormat:@"YTM_VERIFY2 seq=%u vid=%@ title=\"%@\" rate=%.2f changed=%d",
                                             seq, videoId, t2, r2, ch2 ? 1 : 0]);
                               if (r2 < 0.1 && forcePlay) {
                                   BOOL mrOk2 = cpvn_ytm_send_mr_play();
                                   cpvn_ytm_log([NSString stringWithFormat:@"YTM_FORCE_PLAY2 seq=%u vid=%@ ok=%d", seq, videoId, mrOk2 ? 1 : 0]);
                               }
                               if (!ch2 && playAvail) {
                                   cpvn_ytm_try_play_media_item_id(videoId, seq, @"verify2_unchanged");
                               }
                           }
                       });
    };

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(verifyDelaySec * NSEC_PER_SEC)),
                   dispatch_get_main_queue(),
                   ^{
                       @autoreleasepool {
                           if (gYTMLastHandledSeq != seq) {
                               cpvn_ytm_log([NSString stringWithFormat:@"YTM_VERIFY_SUPERSEDED seq=%u latest=%u stage=verify1", seq, gYTMLastHandledSeq]);
                               return;
                           }
                           BOOL afterPresent = NO;
                           NSString *afterTitle = @"";
                           NSString *afterArtist = @"";
                           double afterRate = 0.0;
                           cpvn_ytm_snapshot_now_playing(&afterPresent, &afterTitle, &afterArtist, &afterRate);

                           /* Never treat mere before_rate 0->1 resume of the SAME before_title as changed=1 */
                           BOOL titleChanged = (savedBeforeTitle.length > 0)
                               ? (afterTitle.length > 0 && ![afterTitle isEqualToString:savedBeforeTitle])
                               : (afterTitle.length > 0);
                           BOOL loadingTransition = (!titleChanged) && (
                               (savedBeforeTitle.length == 0 && afterTitle.length == 0 && afterRate > 0.5) ||
                               (beforeRate < 0.1 && afterRate > 0.5)
                           );
                           cpvn_ytm_log([NSString stringWithFormat:@"YTM_VERIFY seq=%u vid=%@ before_title=\"%@\" after_title=\"%@\" before_rate=%.2f after_rate=%.2f changed=%d loading=%d np=%d",
                                         seq, videoId, savedBeforeTitle, afterTitle, beforeRate, afterRate,
                                         titleChanged ? 1 : 0, loadingTransition ? 1 : 0, afterPresent ? 1 : 0]);

                           if (titleChanged) {
                               if (afterRate < 0.1 && forcePlay) {
                                   BOOL mrOk = cpvn_ytm_send_mr_play();
                                   cpvn_ytm_log([NSString stringWithFormat:@"YTM_FORCE_PLAY seq=%u vid=%@ ok=%d", seq, videoId, mrOk ? 1 : 0]);
                               }
                               return;
                           }

                           if (loadingTransition) {
                               /* Playback started/resumed (rate 0->1 or empty title loading); wait once more before re-opening URL */
                               cpvn_ytm_log([NSString stringWithFormat:@"YTM_VERIFY_LOADING seq=%u vid=%@ before_len=%lu after_len=%lu after_rate=%.2f grace=%.1f",
                                             seq, videoId, (unsigned long)savedBeforeTitle.length, (unsigned long)afterTitle.length, afterRate, loadingGraceSec]);
                               dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(loadingGraceSec * (double)NSEC_PER_SEC)),
                                              dispatch_get_main_queue(),
                                              ^{
                                                  @autoreleasepool {
                                                      if (gYTMLastHandledSeq != seq) {
                                                          cpvn_ytm_log([NSString stringWithFormat:@"YTM_VERIFY_SUPERSEDED seq=%u latest=%u stage=grace", seq, gYTMLastHandledSeq]);
                                                          return;
                                                      }
                                                      BOOL gp = NO;
                                                      NSString *gt = @"";
                                                      NSString *ga = @"";
                                                      double gr = 0.0;
                                                      cpvn_ytm_snapshot_now_playing(&gp, &gt, &ga, &gr);
                                                      BOOL gChanged = (savedBeforeTitle.length > 0)
                                                          ? (gt.length > 0 && ![gt isEqualToString:savedBeforeTitle])
                                                          : (gt.length > 0);
                                                      cpvn_ytm_log([NSString stringWithFormat:@"YTM_VERIFY_GRACE seq=%u vid=%@ title=\"%@\" rate=%.2f changed=%d np=%d",
                                                                    seq, videoId, gt, gr, gChanged ? 1 : 0, gp ? 1 : 0]);
                                                      if (gChanged) {
                                                          if (gr < 0.1 && forcePlay) {
                                                              BOOL mrOkG = cpvn_ytm_send_mr_play();
                                                              cpvn_ytm_log([NSString stringWithFormat:@"YTM_FORCE_PLAY seq=%u vid=%@ ok=%d", seq, videoId, mrOkG ? 1 : 0]);
                                                          }
                                                          return;
                                                      }
                                                      retryPlainAndVerify2();
                                                  }
                                              });
                               return;
                           }

                           retryPlainAndVerify2();
                       }
                   });
}

static void cpvn_register_ytm_notify_bridge(void) {
    static dispatch_once_t regOnceToken;
    dispatch_once(&regOnceToken, ^{
        gYTMBridgeRegSec = cpvn_monotonic_sec();
        int hiTok = NOTIFY_TOKEN_INVALID;
        int loTok = NOTIFY_TOKEN_INVALID;
        int ackTok = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(CPVN_NOTIFY_YTM_VID_HI, &hiTok) == NOTIFY_STATUS_OK) {
            gYTMVidHiToken = hiTok;
        }
        if (notify_register_check(CPVN_NOTIFY_YTM_VID_LO, &loTok) == NOTIFY_STATUS_OK) {
            gYTMVidLoToken = loTok;
        }
        if (notify_register_check(CPVN_NOTIFY_YTM_OPENURL_ACK, &ackTok) == NOTIFY_STATUS_OK) {
            gYTMOpenURLAckToken = ackTok;
        }

        uint32_t rc = notify_register_dispatch(CPVN_NOTIFY_YTM_OPENURL,
                                               &gYTMOpenURLNotifyToken,
                                               dispatch_get_main_queue(),
                                               ^(int token) {
                                                   (void)token;
                                                   @autoreleasepool {
                                                       cpvn_ytm_handle_openurl_notify_attempt(0u);
                                                   }
                                               });
        uint64_t nowMs = cpvn_uptime_ms();
        uint64_t deltaMs = (gYTMCtorUptimeMs > 0 && nowMs >= gYTMCtorUptimeMs) ? (nowMs - gYTMCtorUptimeMs) : 0;
        cpvn_ytm_log([NSString stringWithFormat:@"YTM_BRIDGE registered=%d rc=%u hi_ok=%d lo_ok=%d ack_ok=%d delta_ms=%llu",
                      rc == NOTIFY_STATUS_OK ? 1 : 0, rc,
                      gYTMVidHiToken != NOTIFY_TOKEN_INVALID ? 1 : 0,
                      gYTMVidLoToken != NOTIFY_TOKEN_INVALID ? 1 : 0,
                      gYTMOpenURLAckToken != NOTIFY_TOKEN_INVALID ? 1 : 0,
                      (unsigned long long)deltaMs]);
    });
}

static BOOL cpvn_ytm_introspect_enabled(void) {
    const char *env = getenv("CPVN_YTM_INTROSPECT");
    if (env && strcmp(env, "1") == 0) {
        return YES;
    }
    if (access("/var/jb/tmp/carplay-vn-voice-ytm-introspect", F_OK) == 0) {
        return YES;
    }
    NSString *tmpFlag = [NSTemporaryDirectory() stringByAppendingPathComponent:@"carplay-vn-voice-ytm-introspect"];
    if (tmpFlag.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:tmpFlag]) {
        return YES;
    }
    return NO;
}

static void cpvn_install_ytm_hooks(void) {
    cpvn_ytm_log([NSString stringWithFormat:@"INIT v%s ytm_inprocess_bridge=1", CPVN_VERSION]);
    if (cpvn_ytm_introspect_enabled()) {
        cpvn_ytm_introspect_classes();
    } else {
        cpvn_ytm_log(@"INTROSPECT skipped=opt_in_off");
    }

    Class appDelegateCls = NSClassFromString(@"YTMAppDelegate");
    if (appDelegateCls) {
        SEL sel = @selector(application:openURL:options:);
        Method m = class_getInstanceMethod(appDelegateCls, sel);
        if (m && method_getNumberOfArguments(m) == 5u) {
            MSHookMessageEx(appDelegateCls, sel, (IMP)hk_YTMApp_openURL, (IMP *)&gOrig_YTMApp_openURL);
            cpvn_ytm_log(@"HOOK ok YTMAppDelegate -application:openURL:options:");
        } else {
            cpvn_ytm_log(@"HOOK skip YTMAppDelegate -application:openURL:options:");
        }
    }

    Class sceneDelegateCls = NSClassFromString(@"YTMSceneDelegate");
    if (sceneDelegateCls) {
        SEL sel = @selector(scene:openURLContexts:);
        Method m = class_getInstanceMethod(sceneDelegateCls, sel);
        if (m && method_getNumberOfArguments(m) == 4u) {
            MSHookMessageEx(sceneDelegateCls, sel, (IMP)hk_YTMScene_openURLContexts, (IMP *)&gOrig_YTMScene_openURLContexts);
            cpvn_ytm_log(@"HOOK ok YTMSceneDelegate -scene:openURLContexts:");
        } else {
            cpvn_ytm_log(@"HOOK skip YTMSceneDelegate -scene:openURLContexts:");
        }
    }

    Class cpCtrlCls = NSClassFromString(@"YTMCarPlayContentController");
    if (cpCtrlCls) {
        SEL rootSel = NSSelectorFromString(@"setRootTemplateForCarPlay:");
        Method m = class_getInstanceMethod(cpCtrlCls, rootSel);
        if (m && method_getNumberOfArguments(m) == 3u) {
            MSHookMessageEx(cpCtrlCls, rootSel, (IMP)hk_YTMCP_setRootTemplate, (IMP *)&gOrig_YTMCP_setRootTemplate);
            cpvn_ytm_log(@"HOOK ok YTMCarPlayContentController -setRootTemplateForCarPlay:");
        } else {
            cpvn_ytm_log(@"HOOK skip YTMCarPlayContentController -setRootTemplateForCarPlay:");
        }
        SEL playSel = NSSelectorFromString(@"playMediaItemID:withCompletion:");
        Method pm = class_getInstanceMethod(cpCtrlCls, playSel);
        cpvn_ytm_log([NSString stringWithFormat:@"CHECK YTMCarPlayContentController -playMediaItemID:withCompletion: present=%d arity=%u",
                      pm != NULL ? 1 : 0, pm ? method_getNumberOfArguments(pm) : 0u]);
    }

    cpvn_register_ytm_notify_bridge();
    uint64_t nowMs = cpvn_uptime_ms();
    uint64_t deltaMs = (gYTMCtorUptimeMs > 0 && nowMs >= gYTMCtorUptimeMs) ? (nowMs - gYTMCtorUptimeMs) : 0;
    cpvn_ytm_log([NSString stringWithFormat:@"YTM_HOOKS_READY delta_ms=%llu", (unsigned long long)deltaMs]);
}

__attribute__((constructor))
static void cpvn_probe_ctor(void) {
    @autoreleasepool {
        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
        gProcessName = [[NSProcessInfo processInfo] processName] ?: bundleID;
        gIsSpringBoard = [bundleID isEqualToString:@"com.apple.springboard"];
        gIsCarPlayApp = [bundleID isEqualToString:@"com.apple.CarPlayApp"];
        gIsYouTubeMusic = [bundleID isEqualToString:@"com.google.ios.youtubemusic"];

        if (gIsYouTubeMusic) {
            gYTMCtorUptimeMs = cpvn_uptime_ms();
            cpvn_ytm_resolve_log_path();
            /* Register Darwin-notify listener immediately on main queue for fast cold-start IPC */
            dispatch_async(dispatch_get_main_queue(), ^{
                @autoreleasepool {
                    cpvn_register_ytm_notify_bridge();
                }
            });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(),
                           ^{
                               @autoreleasepool {
                                   static dispatch_once_t ytmOnceToken;
                                   dispatch_once(&ytmOnceToken, ^{
                                       cpvn_install_ytm_hooks();
                                   });
                               }
                           });
            return;
        }

        if (!gIsSpringBoard && !gIsCarPlayApp) {
            return;
        }
        cpvn_resolve_log_path();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0),
                       ^{
                           @autoreleasepool {
                               static dispatch_once_t onceToken;
                               dispatch_once(&onceToken, ^{
                                   cpvn_install_tweak();
                               });
                           }
                       });
    }
}
