#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <pthread.h>
#import <substrate.h>
#import <sys/stat.h>
#import <time.h>
#import <unistd.h>
#import <stdlib.h>
#import <string.h>

#define CPVN_PROBE_MAX_LOG_BYTES (128u * 1024u)
#define CPVN_PROBE_LOG_JB "/var/jb/tmp/carplay-vn-voice-probe.log"
#define CPVN_PROBE_LOG_TMP "/tmp/carplay-vn-voice-probe.log"

static pthread_mutex_t gLogMutex = PTHREAD_MUTEX_INITIALIZER;
static char gLogPath[128] = CPVN_PROBE_LOG_TMP;
static NSString *gProcessName = @"unknown";
static BOOL gIsSpringBoard = NO;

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

static NSString *cpvn_carplay_connected_str(void) {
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
            return connected ? @"1" : @"0";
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
                return sess ? @"1" : @"0";
            } @catch (NSException *ex) {
                (void)ex;
            }
        }
    }
    return @"?";
}

static NSString *cpvn_request_metadata(id request) {
    if (!request) {
        return @"req=nil";
    }
    long reqSrc = -1;
    long actType = -1;
    long actEvent = -1;
    long btnId = -1;
    BOOL hasSrc = cpvn_query_int_getter(request, @"requestSource", &reqSrc);
    BOOL hasType = cpvn_query_int_getter(request, @"activationType", &actType);
    BOOL hasEvt = cpvn_query_int_getter(request, @"activationEvent", &actEvent);
    BOOL hasBtn = cpvn_query_int_getter(request, @"buttonIdentifier", &btnId);

    NSString *srcPart = hasSrc
        ? [NSString stringWithFormat:@"%ld(%@)", reqSrc, cpvn_source_name((NSInteger)reqSrc)]
        : @"?";
    return [NSString stringWithFormat:@"reqCls=%@ requestSource=%@ activationType=%@ activationEvent=%@ buttonIdentifier=%@",
            NSStringFromClass([request class]) ?: @"?",
            srcPart,
            hasType ? [NSString stringWithFormat:@"%ld", actType] : @"?",
            hasEvt ? [NSString stringWithFormat:@"%ld", actEvent] : @"?",
            hasBtn ? [NSString stringWithFormat:@"%ld", btnId] : @"?"];
}

static BOOL cpvn_enc_is_void(const char *t) { return t && t[0] == 'v'; }
static BOOL cpvn_enc_is_obj(const char *t) { return t && t[0] == '@'; }
static BOOL cpvn_enc_is_bool(const char *t) { return t && (t[0] == 'B' || t[0] == 'c'); }
static BOOL cpvn_enc_is_int64(const char *t) { return t && (t[0] == 'q' || t[0] == 'Q' || t[0] == 'l' || t[0] == 'L'); }
static BOOL cpvn_enc_is_double(const char *t) { return t && t[0] == 'd'; }

static Method cpvn_find_method(Class cls, NSString *selName, char *retCodeOut, unsigned int *argCountOut) {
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
    char *ret = method_copyReturnType(m);
    if (retCodeOut) {
        *retCodeOut = ret ? ret[0] : '?';
    }
    if (ret) {
        free(ret);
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
typedef void (*fn_void_id_id)(id, SEL, id, id);
typedef void (*fn_void_q_q_d_id)(id, SEL, NSInteger, NSInteger, double, id);
typedef void (*fn_void)(id, SEL);
typedef void (*fn_void_d)(id, SEL, double);
typedef id (*fn_id_d)(id, SEL, double);
typedef void (*fn_void_q_q)(id, SEL, NSInteger, NSInteger);
typedef BOOL (*fn_bool_q_q)(id, SEL, NSInteger, NSInteger);
typedef void (*fn_void_q)(id, SEL, NSInteger);
typedef BOOL (*fn_bool_q)(id, SEL, NSInteger);
typedef void (*fn_void_b)(id, SEL, BOOL);
typedef BOOL (*fn_bool_b)(id, SEL, BOOL);

static fn_void_id_id gOrig_SAS_handleAct = NULL;
static fn_void_id_id gOrig_SAS_privHandleAct = NULL;
static fn_void_id_id gOrig_SAS_prewarm = NULL;
static fn_void_q_q_d_id gOrig_SAS_btnDown = NULL;
static fn_void_q_q_d_id gOrig_SAS_btnUp = NULL;
static fn_void_q_q_d_id gOrig_SAS_btnLong = NULL;

static fn_void gOrig_SLPBS_didLongPress = NULL;
static fn_void gOrig_SLPBS_didSingleUp = NULL;
static fn_void_d gOrig_SLPBS_prep_v = NULL;
static fn_id_d gOrig_SLPBS_prep_id = NULL;
static fn_void_d gOrig_SLPBS_speech_v = NULL;
static fn_id_d gOrig_SLPBS_speech_id = NULL;

static fn_void_q_q gOrig_SBAC_btnDown_v = NULL;
static fn_bool_q_q gOrig_SBAC_btnDown_b = NULL;
static fn_void_q gOrig_SBAC_btnUp_v = NULL;
static fn_bool_q gOrig_SBAC_btnUp_b = NULL;
static fn_void_b gOrig_SBAC_activate_v = NULL;
static fn_bool_b gOrig_SBAC_activate_b = NULL;

/* ---- SiriActivationService passive hooks ---- */
static void hk_SAS_handleAct(id self, SEL _cmd, id request, id completion) {
    @try {
        cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService.handleActivationRequest:completion: carPlay=%@ %@",
                  cpvn_carplay_connected_str(), cpvn_request_metadata(request)]);
    } @catch (NSException *ex) { (void)ex; }
    if (gOrig_SAS_handleAct) {
        gOrig_SAS_handleAct(self, _cmd, request, completion);
    }
}

static void hk_SAS_privHandleAct(id self, SEL _cmd, id request, id completion) {
    @try {
        cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService._handleActivationRequest:completion: carPlay=%@ %@",
                  cpvn_carplay_connected_str(), cpvn_request_metadata(request)]);
    } @catch (NSException *ex) { (void)ex; }
    if (gOrig_SAS_privHandleAct) {
        gOrig_SAS_privHandleAct(self, _cmd, request, completion);
    }
}

static void hk_SAS_prewarm(id self, SEL _cmd, id request, id completion) {
    @try {
        cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService.prewarmForRequest:completion: carPlay=%@ %@",
                  cpvn_carplay_connected_str(), cpvn_request_metadata(request)]);
    } @catch (NSException *ex) { (void)ex; }
    if (gOrig_SAS_prewarm) {
        gOrig_SAS_prewarm(self, _cmd, request, completion);
    }
}

static void hk_SAS_btnDown(id self, SEL _cmd, NSInteger source, NSInteger identifier, double timestamp, id context) {
    @try {
        cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService.buttonDownFromSource:identifier:timestamp:context: carPlay=%@ requestSource=%ld(%@) buttonIdentifier=%ld ctxCls=%@",
                  cpvn_carplay_connected_str(), (long)source, cpvn_source_name(source), (long)identifier,
                  context ? (NSStringFromClass([context class]) ?: @"?") : @"nil"]);
    } @catch (NSException *ex) { (void)ex; }
    if (gOrig_SAS_btnDown) {
        gOrig_SAS_btnDown(self, _cmd, source, identifier, timestamp, context);
    }
}

static void hk_SAS_btnUp(id self, SEL _cmd, NSInteger source, NSInteger identifier, double timestamp, id context) {
    @try {
        cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService.buttonUpFromSource:identifier:timestamp:context: carPlay=%@ requestSource=%ld(%@) buttonIdentifier=%ld ctxCls=%@",
                  cpvn_carplay_connected_str(), (long)source, cpvn_source_name(source), (long)identifier,
                  context ? (NSStringFromClass([context class]) ?: @"?") : @"nil"]);
    } @catch (NSException *ex) { (void)ex; }
    if (gOrig_SAS_btnUp) {
        gOrig_SAS_btnUp(self, _cmd, source, identifier, timestamp, context);
    }
}

static void hk_SAS_btnLong(id self, SEL _cmd, NSInteger source, NSInteger identifier, double timestamp, id context) {
    @try {
        cpvn_log([NSString stringWithFormat:@"HIT SiriActivationService.buttonLongPressFromSource:identifier:timestamp:context: carPlay=%@ requestSource=%ld(%@) buttonIdentifier=%ld ctxCls=%@",
                  cpvn_carplay_connected_str(), (long)source, cpvn_source_name(source), (long)identifier,
                  context ? (NSStringFromClass([context class]) ?: @"?") : @"nil"]);
    } @catch (NSException *ex) { (void)ex; }
    if (gOrig_SAS_btnLong) {
        gOrig_SAS_btnLong(self, _cmd, source, identifier, timestamp, context);
    }
}

/* ---- SiriLongPressButtonSource passive hooks ---- */
static void hk_SLPBS_didLongPress(id self, SEL _cmd) {
    @try {
        long btnId = -1;
        BOOL hasBtn = cpvn_query_int_getter(self, @"buttonIdentifier", &btnId);
        cpvn_log([NSString stringWithFormat:@"HIT SiriLongPressButtonSource.didRecognizeLongPress carPlay=%@ buttonIdentifier=%@",
                  cpvn_carplay_connected_str(), hasBtn ? [NSString stringWithFormat:@"%ld", btnId] : @"?"]);
    } @catch (NSException *ex) { (void)ex; }
    if (gOrig_SLPBS_didLongPress) {
        gOrig_SLPBS_didLongPress(self, _cmd);
    }
}

static void hk_SLPBS_didSingleUp(id self, SEL _cmd) {
    @try {
        long btnId = -1;
        BOOL hasBtn = cpvn_query_int_getter(self, @"buttonIdentifier", &btnId);
        cpvn_log([NSString stringWithFormat:@"HIT SiriLongPressButtonSource.didRecognizeButtonSinglePressUp carPlay=%@ buttonIdentifier=%@",
                  cpvn_carplay_connected_str(), hasBtn ? [NSString stringWithFormat:@"%ld", btnId] : @"?"]);
    } @catch (NSException *ex) { (void)ex; }
    if (gOrig_SLPBS_didSingleUp) {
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

/* ---- SBAssistantController passive hooks ---- */
static void hk_SBAC_btnDown_v(id self, SEL _cmd, NSInteger source, NSInteger activationEvent) {
    @try {
        cpvn_log([NSString stringWithFormat:@"HIT SBAssistantController.handleSiriButtonDownEventFromSource:activationEvent: carPlay=%@ requestSource=%ld(%@) activationEvent=%ld",
                  cpvn_carplay_connected_str(), (long)source, cpvn_source_name(source), (long)activationEvent]);
    } @catch (NSException *ex) { (void)ex; }
    if (gOrig_SBAC_btnDown_v) {
        gOrig_SBAC_btnDown_v(self, _cmd, source, activationEvent);
    }
}

static BOOL hk_SBAC_btnDown_b(id self, SEL _cmd, NSInteger source, NSInteger activationEvent) {
    @try {
        cpvn_log([NSString stringWithFormat:@"HIT SBAssistantController.handleSiriButtonDownEventFromSource:activationEvent: carPlay=%@ requestSource=%ld(%@) activationEvent=%ld",
                  cpvn_carplay_connected_str(), (long)source, cpvn_source_name(source), (long)activationEvent]);
    } @catch (NSException *ex) { (void)ex; }
    return gOrig_SBAC_btnDown_b ? gOrig_SBAC_btnDown_b(self, _cmd, source, activationEvent) : NO;
}

static void hk_SBAC_btnUp_v(id self, SEL _cmd, NSInteger source) {
    @try {
        cpvn_log([NSString stringWithFormat:@"HIT SBAssistantController.handleSiriButtonUpEventFromSource: carPlay=%@ requestSource=%ld(%@)",
                  cpvn_carplay_connected_str(), (long)source, cpvn_source_name(source)]);
    } @catch (NSException *ex) { (void)ex; }
    if (gOrig_SBAC_btnUp_v) {
        gOrig_SBAC_btnUp_v(self, _cmd, source);
    }
}

static BOOL hk_SBAC_btnUp_b(id self, SEL _cmd, NSInteger source) {
    @try {
        cpvn_log([NSString stringWithFormat:@"HIT SBAssistantController.handleSiriButtonUpEventFromSource: carPlay=%@ requestSource=%ld(%@)",
                  cpvn_carplay_connected_str(), (long)source, cpvn_source_name(source)]);
    } @catch (NSException *ex) { (void)ex; }
    return gOrig_SBAC_btnUp_b ? gOrig_SBAC_btnUp_b(self, _cmd, source) : NO;
}

static void hk_SBAC_activate_v(id self, SEL _cmd, BOOL ignoreTouches) {
    @try {
        cpvn_log([NSString stringWithFormat:@"HIT SBAssistantController.activateIgnoringTouches: carPlay=%@ ignoreTouches=%d",
                  cpvn_carplay_connected_str(), ignoreTouches ? 1 : 0]);
    } @catch (NSException *ex) { (void)ex; }
    if (gOrig_SBAC_activate_v) {
        gOrig_SBAC_activate_v(self, _cmd, ignoreTouches);
    }
}

static BOOL hk_SBAC_activate_b(id self, SEL _cmd, BOOL ignoreTouches) {
    @try {
        cpvn_log([NSString stringWithFormat:@"HIT SBAssistantController.activateIgnoringTouches: carPlay=%@ ignoreTouches=%d",
                  cpvn_carplay_connected_str(), ignoreTouches ? 1 : 0]);
    } @catch (NSException *ex) { (void)ex; }
    return gOrig_SBAC_activate_b ? gOrig_SBAC_activate_b(self, _cmd, ignoreTouches) : NO;
}

/* ---- Hook installers (ABI-checked) ---- */
static void cpvn_hook_req_completion(Class cls, NSString *clsName, NSString *selName, IMP hook, fn_void_id_id *origOut) {
    unsigned int argc = 0;
    char ret = '?';
    Method m = cpvn_find_method(cls, selName, &ret, &argc);
    if (!m) return;
    if (argc == 4 && cpvn_ret_matches(m, cpvn_enc_is_void) &&
        cpvn_arg_matches(m, 2, cpvn_enc_is_obj) && cpvn_arg_matches(m, 3, cpvn_enc_is_obj)) {
        MSHookMessageEx(cls, NSSelectorFromString(selName), hook, (IMP *)origOut);
        cpvn_log([NSString stringWithFormat:@"HOOK_OK %@ -%@ enc=%s", clsName, selName, method_getTypeEncoding(m) ?: "?"]);
    } else {
        cpvn_log_skip_encoding(clsName, selName, m);
    }
}

static void cpvn_hook_btn_ctx(Class cls, NSString *clsName, NSString *selName, IMP hook, fn_void_q_q_d_id *origOut) {
    unsigned int argc = 0;
    char ret = '?';
    Method m = cpvn_find_method(cls, selName, &ret, &argc);
    if (!m) return;
    if (argc == 6 && cpvn_ret_matches(m, cpvn_enc_is_void) &&
        cpvn_arg_matches(m, 2, cpvn_enc_is_int64) && cpvn_arg_matches(m, 3, cpvn_enc_is_int64) &&
        cpvn_arg_matches(m, 4, cpvn_enc_is_double) && cpvn_arg_matches(m, 5, cpvn_enc_is_obj)) {
        MSHookMessageEx(cls, NSSelectorFromString(selName), hook, (IMP *)origOut);
        cpvn_log([NSString stringWithFormat:@"HOOK_OK %@ -%@ enc=%s", clsName, selName, method_getTypeEncoding(m) ?: "?"]);
    } else {
        cpvn_log_skip_encoding(clsName, selName, m);
    }
}

static void cpvn_hook_void0(Class cls, NSString *clsName, NSString *selName, IMP hook, fn_void *origOut) {
    unsigned int argc = 0;
    char ret = '?';
    Method m = cpvn_find_method(cls, selName, &ret, &argc);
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
    char ret = '?';
    Method m = cpvn_find_method(cls, selName, &ret, &argc);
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

static void cpvn_introspect_class(NSString *clsName) {
    Class cls = NSClassFromString(clsName);
    if (!cls) {
        cpvn_log([NSString stringWithFormat:@"INTROSPECT %@ missing", clsName]);
        return;
    }
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    NSMutableArray<NSString *> *matched = [NSMutableArray array];
    if (methods) {
        for (unsigned int i = 0; i < count; i++) {
            NSString *name = NSStringFromSelector(method_getName(methods[i]));
            if (!name) continue;
            NSString *lower = [name lowercaseString];
            if ([lower containsString:@"activation"] ||
                [lower containsString:@"button"] ||
                [lower containsString:@"carplay"] ||
                [lower containsString:@"siri"]) {
                const char *enc = method_getTypeEncoding(methods[i]);
                [matched addObject:[NSString stringWithFormat:@"%@{%s}", name, enc ? enc : "?"]];
            }
        }
        free(methods);
    }
    cpvn_log([NSString stringWithFormat:@"INTROSPECT %@ matches=%lu: %@",
              clsName, (unsigned long)matched.count, [matched componentsJoinedByString:@", "]]);
}

static void cpvn_probe_speech_and_tts(void) {
    /* Speech.framework (NO mic open, NO authorization prompt) */
    void *spHandle = dlopen("/System/Library/Frameworks/Speech.framework/Speech", RTLD_LAZY);
    Class sfCls = NSClassFromString(@"SFSpeechRecognizer");
    if (sfCls) {
        @try {
            BOOL localeSupported = NO;
            SEL supSel = NSSelectorFromString(@"supportedLocales");
            if (supSel && [sfCls respondsToSelector:supSel]) {
                NSSet *locales = ((NSSet *(*)(Class, SEL))objc_msgSend)(sfCls, supSel);
                for (id loc in locales) {
                    if ([loc isKindOfClass:[NSLocale class]]) {
                        NSString *lid = [(NSLocale *)loc localeIdentifier];
                        if ([[lid lowercaseString] hasPrefix:@"vi"]) {
                            localeSupported = YES;
                            break;
                        }
                    }
                }
            }
            SEL initLocSel = NSSelectorFromString(@"initWithLocale:");
            id rec = nil;
            if (initLocSel && [sfCls instancesRespondToSelector:initLocSel]) {
                NSLocale *viLocale = [NSLocale localeWithLocaleIdentifier:@"vi-VN"];
                rec = ((id (*)(id, SEL, id))objc_msgSend)([sfCls alloc], initLocSel, viLocale);
            }
            BOOL avail = NO;
            BOOL onDev = NO;
            BOOL hasAvail = cpvn_query_bool_getter(rec, @"isAvailable", &avail);
            BOOL hasOnDev = cpvn_query_bool_getter(rec, @"supportsOnDeviceRecognition", &onDev);
            cpvn_log([NSString stringWithFormat:@"CAPABILITY SFSpeechRecognizer(vi-VN) loaded=%d localeSupported=%d isAvailable=%@ supportsOnDeviceRecognition=%@",
                      spHandle != NULL ? 1 : 0,
                      localeSupported ? 1 : 0,
                      hasAvail ? (avail ? @"1" : @"0") : @"?",
                      hasOnDev ? (onDev ? @"1" : @"0") : @"?"]);
        } @catch (NSException *ex) {
            cpvn_log([NSString stringWithFormat:@"CAPABILITY SFSpeechRecognizer error=%@", ex.name ?: @"?"]);
        }
    } else {
        cpvn_log(@"CAPABILITY SFSpeechRecognizer unavailable");
    }

    /* AVFoundation.framework / AVSpeechSynthesisVoice */
    (void)dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_LAZY);
    (void)dlopen("/System/Library/Frameworks/AVFAudio.framework/AVFAudio", RTLD_LAZY);
    Class voiceCls = NSClassFromString(@"AVSpeechSynthesisVoice");
    if (voiceCls) {
        @try {
            SEL voicesSel = NSSelectorFromString(@"speechVoices");
            NSMutableArray<NSString *> *viVoices = [NSMutableArray array];
            if (voicesSel && [voiceCls respondsToSelector:voicesSel]) {
                NSArray *voices = ((NSArray *(*)(Class, SEL))objc_msgSend)(voiceCls, voicesSel);
                for (id v in voices) {
                    SEL langSel = NSSelectorFromString(@"language");
                    if (!langSel || ![v respondsToSelector:langSel]) continue;
                    NSString *lang = ((NSString *(*)(id, SEL))objc_msgSend)(v, langSel);
                    if (!lang || ![[lang lowercaseString] hasPrefix:@"vi"]) continue;
                    NSString *ident = @"?";
                    SEL idSel = NSSelectorFromString(@"identifier");
                    if (idSel && [v respondsToSelector:idSel]) {
                        NSString *tmpId = ((NSString *(*)(id, SEL))objc_msgSend)(v, idSel);
                        if (tmpId) ident = tmpId;
                    }
                    long qual = -1;
                    (void)cpvn_query_int_getter(v, @"quality", &qual);
                    [viVoices addObject:[NSString stringWithFormat:@"%@:%@(q=%ld)", lang, ident, qual]];
                }
            }
            cpvn_log([NSString stringWithFormat:@"CAPABILITY AVSpeechSynthesisVoice(vi) count=%lu voices=[%@]",
                      (unsigned long)viVoices.count, [viVoices componentsJoinedByString:@", "]]);
        } @catch (NSException *ex) {
            cpvn_log([NSString stringWithFormat:@"CAPABILITY AVSpeechSynthesisVoice error=%@", ex.name ?: @"?"]);
        }
    } else {
        cpvn_log(@"CAPABILITY AVSpeechSynthesisVoice unavailable");
    }

    /* URL scheme checks (main queue) */
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            UIApplication *app = [UIApplication sharedApplication];
            if (!app) {
                cpvn_log(@"CAPABILITY schemes skipped (sharedApplication nil)");
                return;
            }
            NSArray<NSString *> *schemes = @[@"comgooglemaps://", @"youtubemusic://", @"youtube://"];
            NSMutableArray<NSString *> *results = [NSMutableArray array];
            for (NSString *s in schemes) {
                NSURL *u = [NSURL URLWithString:s];
                BOOL ok = u ? [app canOpenURL:u] : NO;
                [results addObject:[NSString stringWithFormat:@"%@=%d", s, ok ? 1 : 0]];
            }
            cpvn_log([NSString stringWithFormat:@"CAPABILITY schemes %@", [results componentsJoinedByString:@" "]]);
        } @catch (NSException *ex) {
            cpvn_log([NSString stringWithFormat:@"CAPABILITY schemes error=%@", ex.name ?: @"?"]);
        }
    });
}

static void cpvn_install_probe(void) {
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

    cpvn_log([NSString stringWithFormat:@"INIT v0.1.0 passive_probe=1 siriActivation=%d sasReqSrcFn=%d carPlayFw=%d carPlay=%@",
              siriHandle != NULL ? 1 : 0,
              gSASRequestSourceGetName != NULL ? 1 : 0,
              carHandle != NULL ? 1 : 0,
              cpvn_carplay_connected_str()]);

    /* Introspect ONCE in SpringBoard */
    if (gIsSpringBoard) {
        NSArray<NSString *> *classes = @[
            @"SiriActivationService",
            @"SASActivationRequest",
            @"SiriLongPressButtonSource",
            @"SASSystemState",
            @"SBAssistantController"
        ];
        for (NSString *clsName in classes) {
            cpvn_introspect_class(clsName);
        }
        cpvn_probe_speech_and_tts();
    }

    /* Install defensive passive hooks */
    Class sasCls = NSClassFromString(@"SiriActivationService");
    if (sasCls) {
        cpvn_hook_req_completion(sasCls, @"SiriActivationService", @"handleActivationRequest:completion:", (IMP)hk_SAS_handleAct, &gOrig_SAS_handleAct);
        cpvn_hook_req_completion(sasCls, @"SiriActivationService", @"_handleActivationRequest:completion:", (IMP)hk_SAS_privHandleAct, &gOrig_SAS_privHandleAct);
        cpvn_hook_req_completion(sasCls, @"SiriActivationService", @"prewarmForRequest:completion:", (IMP)hk_SAS_prewarm, &gOrig_SAS_prewarm);
        cpvn_hook_btn_ctx(sasCls, @"SiriActivationService", @"buttonDownFromSource:identifier:timestamp:context:", (IMP)hk_SAS_btnDown, &gOrig_SAS_btnDown);
        cpvn_hook_btn_ctx(sasCls, @"SiriActivationService", @"buttonUpFromSource:identifier:timestamp:context:", (IMP)hk_SAS_btnUp, &gOrig_SAS_btnUp);
        cpvn_hook_btn_ctx(sasCls, @"SiriActivationService", @"buttonLongPressFromSource:identifier:timestamp:context:", (IMP)hk_SAS_btnLong, &gOrig_SAS_btnLong);
    }

    Class slpbsCls = NSClassFromString(@"SiriLongPressButtonSource");
    if (slpbsCls) {
        cpvn_hook_void0(slpbsCls, @"SiriLongPressButtonSource", @"didRecognizeLongPress", (IMP)hk_SLPBS_didLongPress, &gOrig_SLPBS_didLongPress);
        cpvn_hook_void0(slpbsCls, @"SiriLongPressButtonSource", @"didRecognizeButtonSinglePressUp", (IMP)hk_SLPBS_didSingleUp, &gOrig_SLPBS_didSingleUp);
        cpvn_hook_ts(slpbsCls, @"SiriLongPressButtonSource", @"prepareForActivationWithTimestamp:",
                     (IMP)hk_SLPBS_prep_v, &gOrig_SLPBS_prep_v, (IMP)hk_SLPBS_prep_id, &gOrig_SLPBS_prep_id);
        cpvn_hook_ts(slpbsCls, @"SiriLongPressButtonSource", @"speechInteractionActivityWithTimestamp:",
                     (IMP)hk_SLPBS_speech_v, &gOrig_SLPBS_speech_v, (IMP)hk_SLPBS_speech_id, &gOrig_SLPBS_speech_id);
    }

    Class sbacCls = NSClassFromString(@"SBAssistantController");
    if (sbacCls) {
        unsigned int argc = 0;
        char ret = '?';
        Method mDown = cpvn_find_method(sbacCls, @"handleSiriButtonDownEventFromSource:activationEvent:", &ret, &argc);
        if (mDown) {
            if (argc == 4 && cpvn_arg_matches(mDown, 2, cpvn_enc_is_int64) && cpvn_arg_matches(mDown, 3, cpvn_enc_is_int64)) {
                if (cpvn_ret_matches(mDown, cpvn_enc_is_void)) {
                    MSHookMessageEx(sbacCls, NSSelectorFromString(@"handleSiriButtonDownEventFromSource:activationEvent:"), (IMP)hk_SBAC_btnDown_v, (IMP *)&gOrig_SBAC_btnDown_v);
                    cpvn_log([NSString stringWithFormat:@"HOOK_OK SBAssistantController -handleSiriButtonDownEventFromSource:activationEvent: enc=%s", method_getTypeEncoding(mDown) ?: "?"]);
                } else if (cpvn_ret_matches(mDown, cpvn_enc_is_bool)) {
                    MSHookMessageEx(sbacCls, NSSelectorFromString(@"handleSiriButtonDownEventFromSource:activationEvent:"), (IMP)hk_SBAC_btnDown_b, (IMP *)&gOrig_SBAC_btnDown_b);
                    cpvn_log([NSString stringWithFormat:@"HOOK_OK SBAssistantController -handleSiriButtonDownEventFromSource:activationEvent: enc=%s", method_getTypeEncoding(mDown) ?: "?"]);
                } else {
                    cpvn_log_skip_encoding(@"SBAssistantController", @"handleSiriButtonDownEventFromSource:activationEvent:", mDown);
                }
            } else {
                cpvn_log_skip_encoding(@"SBAssistantController", @"handleSiriButtonDownEventFromSource:activationEvent:", mDown);
            }
        }

        Method mUp = cpvn_find_method(sbacCls, @"handleSiriButtonUpEventFromSource:", &ret, &argc);
        if (mUp) {
            if (argc == 3 && cpvn_arg_matches(mUp, 2, cpvn_enc_is_int64)) {
                if (cpvn_ret_matches(mUp, cpvn_enc_is_void)) {
                    MSHookMessageEx(sbacCls, NSSelectorFromString(@"handleSiriButtonUpEventFromSource:"), (IMP)hk_SBAC_btnUp_v, (IMP *)&gOrig_SBAC_btnUp_v);
                    cpvn_log([NSString stringWithFormat:@"HOOK_OK SBAssistantController -handleSiriButtonUpEventFromSource: enc=%s", method_getTypeEncoding(mUp) ?: "?"]);
                } else if (cpvn_ret_matches(mUp, cpvn_enc_is_bool)) {
                    MSHookMessageEx(sbacCls, NSSelectorFromString(@"handleSiriButtonUpEventFromSource:"), (IMP)hk_SBAC_btnUp_b, (IMP *)&gOrig_SBAC_btnUp_b);
                    cpvn_log([NSString stringWithFormat:@"HOOK_OK SBAssistantController -handleSiriButtonUpEventFromSource: enc=%s", method_getTypeEncoding(mUp) ?: "?"]);
                } else {
                    cpvn_log_skip_encoding(@"SBAssistantController", @"handleSiriButtonUpEventFromSource:", mUp);
                }
            } else {
                cpvn_log_skip_encoding(@"SBAssistantController", @"handleSiriButtonUpEventFromSource:", mUp);
            }
        }

        Method mAct = cpvn_find_method(sbacCls, @"activateIgnoringTouches:", &ret, &argc);
        if (mAct) {
            if (argc == 3 && cpvn_arg_matches(mAct, 2, cpvn_enc_is_bool)) {
                if (cpvn_ret_matches(mAct, cpvn_enc_is_void)) {
                    MSHookMessageEx(sbacCls, NSSelectorFromString(@"activateIgnoringTouches:"), (IMP)hk_SBAC_activate_v, (IMP *)&gOrig_SBAC_activate_v);
                    cpvn_log([NSString stringWithFormat:@"HOOK_OK SBAssistantController -activateIgnoringTouches: enc=%s", method_getTypeEncoding(mAct) ?: "?"]);
                } else if (cpvn_ret_matches(mAct, cpvn_enc_is_bool)) {
                    MSHookMessageEx(sbacCls, NSSelectorFromString(@"activateIgnoringTouches:"), (IMP)hk_SBAC_activate_b, (IMP *)&gOrig_SBAC_activate_b);
                    cpvn_log([NSString stringWithFormat:@"HOOK_OK SBAssistantController -activateIgnoringTouches: enc=%s", method_getTypeEncoding(mAct) ?: "?"]);
                } else {
                    cpvn_log_skip_encoding(@"SBAssistantController", @"activateIgnoringTouches:", mAct);
                }
            } else {
                cpvn_log_skip_encoding(@"SBAssistantController", @"activateIgnoringTouches:", mAct);
            }
        }
    }
}

__attribute__((constructor))
static void cpvn_probe_ctor(void) {
    @autoreleasepool {
        cpvn_resolve_log_path();
        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
        gProcessName = [[NSProcessInfo processInfo] processName] ?: bundleID;
        gIsSpringBoard = [bundleID isEqualToString:@"com.apple.springboard"];
        if (!gIsSpringBoard && ![bundleID isEqualToString:@"com.apple.CarPlayApp"]) {
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0),
                       ^{
                           @autoreleasepool {
                               static dispatch_once_t onceToken;
                               dispatch_once(&onceToken, ^{
                                   cpvn_install_probe();
                               });
                           }
                       });
    }
}
