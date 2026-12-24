#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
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

#define CPVN_VERSION "0.2.3"
#define CPVN_CARPLAY_BTN_STEERING 5
#define CPVN_CARPLAY_BTN_LONGPRESS 6

#define CPVN_PROBE_MAX_LOG_BYTES (128u * 1024u)
#define CPVN_PROBE_LOG_JB "/var/jb/tmp/carplay-vn-voice-probe.log"
#define CPVN_PROBE_LOG_TMP "/tmp/carplay-vn-voice-probe.log"

#define CPVN_PREFS_PATH "/var/jb/var/mobile/Library/Preferences/com.hoan.carplayvnvoice.plist"
#define CPVN_OPENURL_PATH "/var/jb/tmp/carplay-vn-voice-openurl.txt"
#define CPVN_CARPLAY_OPENURL_PATH "/var/jb/tmp/carplay-vn-voice-carplay-openurl.txt"
#define CPVN_OPENURL_MAX_BYTES 2048u

#define CPVN_NOTIFY_TRIGGER "com.hoan.carplayvnvoice.trigger"
#define CPVN_NOTIFY_TRIGGER_TS "com.hoan.carplayvnvoice.trigger.ts"
#define CPVN_NOTIFY_OPENURL "com.hoan.carplayvnvoice.openurl"
#define CPVN_NOTIFY_CARPLAY_OPENURL "com.hoan.carplayvnvoice.carplay_openurl"
#define CPVN_NOTIFY_CARPLAY_OPENURL_ACK "com.hoan.carplayvnvoice.carplay_openurl.ack"

typedef struct {
    BOOL enabled;
    BOOL interceptShortPress;
    BOOL interceptLongPress;
    BOOL interceptCarPlayBtn6;
    double debounceSec;
} cpvn_prefs_t;

static pthread_mutex_t gLogMutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t gPrefsMutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t gTriggerMutex = PTHREAD_MUTEX_INITIALIZER;

static char gLogPath[128] = CPVN_PROBE_LOG_TMP;
static NSString *gProcessName = @"unknown";
static BOOL gIsSpringBoard = NO;
static BOOL gIsCarPlayApp = NO;
static int gOpenURLNotifyToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayOpenURLNotifyToken = NOTIFY_TOKEN_INVALID;
static int gCarPlayOpenURLAckToken = NOTIFY_TOKEN_INVALID;
static int gTriggerTsToken = NOTIFY_TOKEN_INVALID;

static BOOL gPrefsLoaded = NO;
static struct timespec gPrefsMtime = { 0, 0 };
static off_t gPrefsSize = -1;
static cpvn_prefs_t gCachedPrefs = {
    .enabled = YES,
    .interceptShortPress = YES,
    .interceptLongPress = YES,
    .interceptCarPlayBtn6 = YES,
    .debounceSec = 1.5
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

static cpvn_prefs_t cpvn_default_prefs(void) {
    cpvn_prefs_t p;
    p.enabled = YES;
    p.interceptShortPress = YES;
    p.interceptLongPress = YES;
    p.interceptCarPlayBtn6 = YES;
    p.debounceSec = 1.5;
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
        return isLongPress ? prefs.interceptLongPress : prefs.interceptShortPress;
    }
    if (btnId == CPVN_CARPLAY_BTN_LONGPRESS) {
        return prefs.interceptCarPlayBtn6 && prefs.interceptLongPress;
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
            BOOL posted = cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriLongPressButtonSource.didRecognizeLongPress carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0]);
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
            BOOL posted = cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriLongPressButtonSource.didRecognizeButtonSinglePressUp carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0]);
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
        if (carPlay && cpvn_matches_carplay_button_any(btnId, prefs)) {
            BOOL posted = cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.buttonUpFromButtonIdentifier:deviceIdentifier:timestamp:context: carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0]);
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
            BOOL posted = cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.buttonLongPressFromButtonIdentifier:context: carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0]);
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
            BOOL posted = cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.buttonTapFromButtonIdentifier: carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0]);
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
            BOOL posted = cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.activationRequestFromButtonIdentifier:context: carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0]);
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
            BOOL posted = cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.handleActivationRequest: carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0]);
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
            BOOL posted = cpvn_post_trigger_debounced(prefs.debounceSec);
            suppress = YES;
            cpvn_log([NSString stringWithFormat:@"INTERCEPT SiriActivationService.handleActivationRequest:systemState: carPlay=%@ buttonIdentifier=%ld suppressed=1 trigger_posted=%d",
                      cpvn_carplay_connected_str(), btnId, posted ? 1 : 0]);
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
    if ([lower hasPrefix:@"youtubemusic://"]) {
        return @"youtubemusic";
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
    size_t urlBytes = total - (size_t)(urlStart - buf);
    NSString *rawURL = [[NSString alloc] initWithBytes:urlStart length:urlBytes encoding:NSUTF8StringEncoding];
    NSString *trimmed = [rawURL stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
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

        NSString *preferredBundle = nil;
        if ([allowedScheme isEqualToString:@"comgooglemaps"]) {
            preferredBundle = @"com.google.Maps";
        } else if ([allowedScheme isEqualToString:@"maps"]) {
            preferredBundle = @"com.apple.Maps";
        } else if ([allowedScheme isEqualToString:@"youtubemusic"]) {
            preferredBundle = @"com.google.ios.youtubemusic";
        }

        NSString *resolvedBundle = nil;
        id resolvedAppInfo = nil;
        const char *resolvedSrc = "none";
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

    cpvn_log([NSString stringWithFormat:@"INIT v%s active_intercept=1 enabled=%d short=%d long=%d btn6=%d debounce=%.2f siriActivation=%d carPlayFw=%d carPlay=%@",
              CPVN_VERSION,
              prefs.enabled ? 1 : 0,
              prefs.interceptShortPress ? 1 : 0,
              prefs.interceptLongPress ? 1 : 0,
              prefs.interceptCarPlayBtn6 ? 1 : 0,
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
    }
}

__attribute__((constructor))
static void cpvn_probe_ctor(void) {
    @autoreleasepool {
        cpvn_resolve_log_path();
        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
        gProcessName = [[NSProcessInfo processInfo] processName] ?: bundleID;
        gIsSpringBoard = [bundleID isEqualToString:@"com.apple.springboard"];
        gIsCarPlayApp = [bundleID isEqualToString:@"com.apple.CarPlayApp"];
        if (!gIsSpringBoard && !gIsCarPlayApp) {
            return;
        }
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
