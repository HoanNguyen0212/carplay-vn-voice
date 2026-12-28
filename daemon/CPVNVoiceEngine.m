#import "CPVNVoiceEngine.h"

#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <Speech/Speech.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <math.h>
#import <notify.h>
#import <objc/message.h>
#import <pthread.h>
#import <stdint.h>
#import <string.h>
#import <sys/stat.h>
#import <time.h>
#import <unistd.h>

#include "vn_voice_core.h"
#include "cpvn_ytm_ipc.h"

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

NSString *const CPVNVersionString = @"0.5.2";
NSString *const CPVNPrefsPath = @"/var/jb/var/mobile/Library/Preferences/com.hoan.carplayvnvoice.plist";
NSString *const CPVNStatePath = @"/var/jb/tmp/carplay-vn-voice-state.json";
NSString *const CPVNRecentYTMPath = @"/var/jb/tmp/carplay-vn-voice-recent-ytm.json";
NSString *const CPVNLogPath = @"/var/jb/tmp/carplay-vn-voice-daemon.log";
static NSString *const CPVNLogOldPath = @"/var/jb/tmp/carplay-vn-voice-daemon.log.1";
NSString *const CPVNOpenURLPath = @"/var/jb/tmp/carplay-vn-voice-openurl.txt";
NSString *const CPVNCarPlayOpenURLPath = @"/var/jb/tmp/carplay-vn-voice-carplay-openurl.txt";
NSString *const CPVNHudPath = @"/var/jb/tmp/carplay-vn-voice-hud.json";
NSString *const CPVNVoicePromptsDir = @"/var/jb/Library/Application Support/CarPlayVNVoice/voices";
NSString *const CPVNCarPlayFocusPath = @"/var/jb/tmp/carplay-vn-voice-carplay-focus.txt";
NSString *const CPVNCarPlayOpenAppPath = @"/var/jb/tmp/carplay-vn-voice-carplay-openapp.txt";
NSString *const CPVNCarPlayGoHomePath = @"/var/jb/tmp/carplay-vn-voice-carplay-gohome.txt";
NSString *const CPVNCarPlayGoDashboardPath = @"/var/jb/tmp/carplay-vn-voice-carplay-godashboard.txt";
NSString *const CPVNCarPlayAppsDumpPath = @"/var/jb/tmp/carplay-vn-voice-carplay-apps.json";

const char *const CPVNNotifyTrigger = "com.hoan.carplayvnvoice.trigger";
const char *const CPVNNotifyCancel = "com.hoan.carplayvnvoice.cancel";
const char *const CPVNNotifyOpenURL = "com.hoan.carplayvnvoice.openurl";
const char *const CPVNNotifyCarPlayOpenURL = "com.hoan.carplayvnvoice.carplay_openurl";
const char *const CPVNNotifyCarPlayOpenURLAck = "com.hoan.carplayvnvoice.carplay_openurl.ack";
const char *const CPVNNotifyHud = "com.hoan.carplayvnvoice.hud";
const char *const CPVNNotifyCarPlayFocus = "com.hoan.carplayvnvoice.carplay_focus";
const char *const CPVNNotifyCarPlayFocusAck = "com.hoan.carplayvnvoice.carplay_focus.ack";
const char *const CPVNNotifyCarPlayOpenApp = "com.hoan.carplayvnvoice.carplay_openapp";
const char *const CPVNNotifyCarPlayOpenAppAck = "com.hoan.carplayvnvoice.carplay_openapp.ack";
const char *const CPVNNotifyCarPlayGoHome = "com.hoan.carplayvnvoice.carplay_gohome";
const char *const CPVNNotifyCarPlayGoHomeAck = "com.hoan.carplayvnvoice.carplay_gohome.ack";
const char *const CPVNNotifyCarPlayGoDashboard = "com.hoan.carplayvnvoice.carplay_godashboard";
const char *const CPVNNotifyCarPlayGoDashboardAck = "com.hoan.carplayvnvoice.carplay_godashboard.ack";
const char *const CPVNNotifyCarPlayDump = "com.hoan.carplayvnvoice.carplay_dump";
const char *const CPVNNotifyCarPlayDumpAck = "com.hoan.carplayvnvoice.carplay_dump.ack";
const char *const CPVNNotifyYTMOpenURL = CPVN_NOTIFY_YTM_OPENURL;
const char *const CPVNNotifyYTMVidHi = CPVN_NOTIFY_YTM_VID_HI;
const char *const CPVNNotifyYTMVidLo = CPVN_NOTIFY_YTM_VID_LO;
const char *const CPVNNotifyYTMOpenURLAck = CPVN_NOTIFY_YTM_OPENURL_ACK;

static const uint64_t kCPVNMaxLogBytes = 256u * 1024u;
static const NSUInteger kCPVNHudMaxBytes = 4096u;
static const uint32_t kMRPlay = 0;
static const uint32_t kMRPause = 1;
static const uint32_t kMRNextTrack = 4;
static const uint32_t kMRPreviousTrack = 5;

typedef Boolean (*cpvn_mr_send_cmd_fn)(uint32_t command, CFDictionaryRef options);

static pthread_mutex_t gLogMutex = PTHREAD_MUTEX_INITIALIZER;

void CPVNAppendLog(NSString *message) {
    if (!message) {
        return;
    }
    time_t now = time(NULL);
    struct tm tmBuf;
    char ts[32];
    gmtime_r(&now, &tmBuf);
    strftime(ts, sizeof(ts), "%Y-%m-%dT%H:%M:%SZ", &tmBuf);

    NSString *line = [NSString stringWithFormat:@"%s [daemon] %@\n", ts, message];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    if (!data || data.length == 0) {
        return;
    }

    const char *path = CPVNLogPath.fileSystemRepresentation;
    const char *oldPath = CPVNLogOldPath.fileSystemRepresentation;
    pthread_mutex_lock(&gLogMutex);
    struct stat st;
    if (stat(path, &st) == 0 && (uint64_t)st.st_size + (uint64_t)data.length > kCPVNMaxLogBytes) {
        (void)rename(path, oldPath);
    }
    int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        (void)write(fd, data.bytes, data.length);
        close(fd);
    }
    pthread_mutex_unlock(&gLogMutex);
}

double CPVNMonotonicSeconds(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
        return 0.0;
    }
    return (double)ts.tv_sec + ((double)ts.tv_nsec / 1e9);
}

static uint64_t CPVNUptimeMs(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_UPTIME_RAW, &ts) != 0) {
        return 1ULL;
    }
    uint64_t ms = (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)(ts.tv_nsec / 1000000L);
    return ms > 0ULL ? ms : 1ULL;
}

static void CPVNCopyTrimmedCStr(NSString *raw, char *dst, size_t dstSize) {
    if (!dst || dstSize == 0) {
        return;
    }
    dst[0] = '\0';
    if (![raw isKindOfClass:[NSString class]]) {
        return;
    }
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        return;
    }
    const char *utf8 = trimmed.UTF8String;
    if (utf8) {
        strlcpy(dst, utf8, dstSize);
    }
}

static NSUInteger CPVNBundledVoicesCount(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:CPVNVoicePromptsDir error:nil];
    if (!items) {
        return 0;
    }
    NSUInteger count = 0;
    for (NSString *name in items) {
        if ([[name lowercaseString] hasSuffix:@".m4a"]) {
            NSString *full = [CPVNVoicePromptsDir stringByAppendingPathComponent:name];
            NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
            if (attrs && [attrs fileSize] > 0) {
                count++;
            }
        }
    }
    return count;
}

static NSString *CPVNTruncateText(NSString *raw, NSUInteger maxChars) {
    if (![raw isKindOfClass:[NSString class]] || raw.length == 0) {
        return @"";
    }
    NSMutableString *s = [raw mutableCopy];
    [s replaceOccurrencesOfString:@"\r\n" withString:@" " options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"\n" withString:@" " options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"\r" withString:@" " options:0 range:NSMakeRange(0, s.length)];
    NSString *trimmed = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length > maxChars) {
        return [trimmed substringToIndex:maxChars];
    }
    return trimmed;
}

static double CPVNComputePCMLevel(AVAudioPCMBuffer *buffer) {
    if (!buffer || buffer.frameLength == 0) {
        return 0.0;
    }
    AVAudioFrameCount frames = buffer.frameLength;
    double sumSq = 0.0;
    if (buffer.floatChannelData && buffer.floatChannelData[0]) {
        const float *samples = buffer.floatChannelData[0];
        for (AVAudioFrameCount i = 0; i < frames; i++) {
            double s = (double)samples[i];
            sumSq += s * s;
        }
    } else if (buffer.int16ChannelData && buffer.int16ChannelData[0]) {
        const int16_t *samples = buffer.int16ChannelData[0];
        for (AVAudioFrameCount i = 0; i < frames; i++) {
            double s = (double)samples[i] / 32768.0;
            sumSq += s * s;
        }
    } else {
        return 0.0;
    }
    double rms = sqrt(sumSq / (double)frames);
    if (rms <= 1e-6) {
        return 0.0;
    }
    double db = 20.0 * log10(rms);
    /* Map -52 dB .. -10 dB -> 0.0 .. 1.0 */
    double norm = (db + 52.0) / 42.0;
    if (norm < 0.0) norm = 0.0;
    if (norm > 1.0) norm = 1.0;
    return norm;
}

CPVNConfig CPVNDefaultConfig(void) {
    CPVNConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.enabled = YES;
    cfg.interceptShortPress = NO;
    cfg.interceptLongPress = YES;
    cfg.interceptCarPlayBtn5 = NO;
    cfg.interceptCarPlayBtn6 = YES;
    cfg.debounceSec = 1.5;
    cfg.carPlayStartupGraceSec = 5.0;
    cfg.noSpeechTimeoutSec = 4.5;
    cfg.silenceTimeoutSec = 1.4;
    cfg.hardMaxTimeoutSec = 8.0;
    cfg.ttsConfirmation = YES;
    cfg.hudEnabled = YES;
    cfg.floatingBubbleEnabled = YES;
    strlcpy(cfg.voicePromptMode, "bundled_first", sizeof(cfg.voicePromptMode));
    strlcpy(cfg.ytmRouteMode, "ytm_inprocess", sizeof(cfg.ytmRouteMode));
    cfg.ytmCarBridgeBundleID[0] = '\0';
    cfg.carBridgePortalBundleID[0] = '\0';
    cfg.ytmOpenCarBridgePortal = YES;
    cfg.keepSplitDashboard = YES;
    cfg.navReturnToSplitDashboard = NO;
    cfg.splitDashboardNavDelaySec = 2.2;
    cfg.volumeStep = 0.15;
    return cfg;
}

NSDictionary<NSString *, id> *CPVNConfigToDict(const CPVNConfig *cfg) {
    return @{
        @"enabled": @(cfg->enabled),
        @"intercept_short_press": @(cfg->interceptShortPress),
        @"intercept_long_press": @(cfg->interceptLongPress),
        @"intercept_carplay_btn5": @(cfg->interceptCarPlayBtn5),
        @"intercept_carplay_btn6": @(cfg->interceptCarPlayBtn6),
        @"debounce_sec": @(cfg->debounceSec),
        @"carplay_startup_grace_sec": @(cfg->carPlayStartupGraceSec),
        @"no_speech_timeout_sec": @(cfg->noSpeechTimeoutSec),
        @"silence_timeout_sec": @(cfg->silenceTimeoutSec),
        @"hard_max_timeout_sec": @(cfg->hardMaxTimeoutSec),
        @"tts_confirmation": @(cfg->ttsConfirmation),
        @"hud_enabled": @(cfg->hudEnabled),
        @"floating_bubble_enabled": @(cfg->floatingBubbleEnabled),
        @"voice_prompt_mode": [NSString stringWithUTF8String:cfg->voicePromptMode] ?: @"bundled_first",
        @"ytm_route_mode": [NSString stringWithUTF8String:cfg->ytmRouteMode] ?: @"ytm_inprocess",
        @"ytm_carbridge_bundle_id": [NSString stringWithUTF8String:cfg->ytmCarBridgeBundleID] ?: @"",
        @"carbridge_portal_bundle_id": [NSString stringWithUTF8String:cfg->carBridgePortalBundleID] ?: @"",
        @"ytm_open_carbridge_portal": @(cfg->ytmOpenCarBridgePortal),
        @"keep_split_dashboard": @(cfg->keepSplitDashboard),
        @"nav_return_to_split_dashboard": @(cfg->navReturnToSplitDashboard),
        @"split_dashboard_nav_delay_sec": @(cfg->splitDashboardNavDelaySec),
        @"volume_step": @(cfg->volumeStep)
    };
}

static NSString *CPVNISOTimestampNow(void) {
    time_t now = time(NULL);
    struct tm tmBuf;
    char ts[32];
    gmtime_r(&now, &tmBuf);
    strftime(ts, sizeof(ts), "%Y-%m-%dT%H:%M:%SZ", &tmBuf);
    return [NSString stringWithUTF8String:ts] ?: @"";
}

static NSString *CPVNAllowedScheme(NSString *urlStr) {
    if (!urlStr || urlStr.length == 0 || urlStr.length > 2048) {
        return nil;
    }
    NSString *lower = [urlStr lowercaseString];
    if ([lower hasPrefix:@"comgooglemaps://"]) return @"comgooglemaps";
    if ([lower hasPrefix:@"maps://"]) return @"maps";
    if ([lower hasPrefix:@"vnd.youtube.music://"]) return @"vnd.youtube.music";
    if ([lower hasPrefix:@"youtubemusic://"]) return @"youtubemusic";
    if ([lower hasPrefix:@"vnd.youtube://"]) return @"vnd.youtube";
    if ([lower hasPrefix:@"youtube://"]) return @"youtube";
    return nil;
}

static NSDictionary *CPVNOpenSensitiveOptions(void) {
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

static id CPVNWorkspace(void) {
    (void)dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY);
    (void)dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY);
    Class cls = NSClassFromString(@"LSApplicationWorkspace");
    if (!cls) {
        return nil;
    }
    SEL sel = NSSelectorFromString(@"defaultWorkspace");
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

static BOOL CPVNCanOpenSchemeViaWorkspace(NSString *scheme) {
    id ws = CPVNWorkspace();
    if (!ws || !scheme) {
        return NO;
    }
    SEL sel = NSSelectorFromString(@"applicationsAvailableForHandlingURLScheme:");
    if (sel && [ws respondsToSelector:sel]) {
        @try {
            NSArray *apps = ((NSArray *(*)(id, SEL, id))objc_msgSend)(ws, sel, scheme);
            return [apps isKindOfClass:[NSArray class]] && apps.count > 0;
        } @catch (NSException *ex) {
            (void)ex;
        }
    }
    return NO;
}

static cpvn_mr_send_cmd_fn CPVNResolveMediaRemoteSendCommand(BOOL *loadedOut) {
    void *mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    if (loadedOut) {
        *loadedOut = (mr != NULL);
    }
    if (!mr) {
        return NULL;
    }
    void *sym = dlsym(mr, "MRMediaRemoteSendCommand");
    return (cpvn_mr_send_cmd_fn)sym;
}

static NSData *CPVNBuildToneChimeWAV(double freq1, double freq2, double durationSec) {
    const uint32_t sampleRate = 24000;
    const uint16_t channels = 1;
    const uint16_t bitsPerSample = 16;
    if (durationSec < 0.04) durationSec = 0.04;
    if (durationSec > 1.0) durationSec = 1.0;

    uint32_t numSamples = (uint32_t)(durationSec * (double)sampleRate);
    uint32_t dataSize = numSamples * channels * (bitsPerSample / 8);
    uint32_t riffSize = 36 + dataSize;
    uint32_t byteRate = sampleRate * channels * (bitsPerSample / 8);
    uint16_t blockAlign = channels * (bitsPerSample / 8);
    uint32_t fmtSize = 16;
    uint16_t audioFormat = 1;

    NSMutableData *wav = [NSMutableData dataWithCapacity:44 + dataSize];
    [wav appendBytes:"RIFF" length:4];
    [wav appendBytes:&riffSize length:4];
    [wav appendBytes:"WAVE" length:4];
    [wav appendBytes:"fmt " length:4];
    [wav appendBytes:&fmtSize length:4];
    [wav appendBytes:&audioFormat length:2];
    [wav appendBytes:&channels length:2];
    [wav appendBytes:&sampleRate length:4];
    [wav appendBytes:&byteRate length:4];
    [wav appendBytes:&blockAlign length:2];
    [wav appendBytes:&bitsPerSample length:2];
    [wav appendBytes:"data" length:4];
    [wav appendBytes:&dataSize length:4];

    double fadeSamples = 0.010 * (double)sampleRate;
    double phase = 0.0;
    uint32_t half = numSamples / 2;
    const double amp = 0.35 * 32767.0;

    for (uint32_t i = 0; i < numSamples; i++) {
        double freq = (i < half) ? freq1 : freq2;
        phase += (2.0 * M_PI * freq) / (double)sampleRate;
        double env = 1.0;
        if ((double)i < fadeSamples) {
            env = (double)i / fadeSamples;
        } else if ((double)(numSamples - 1 - i) < fadeSamples) {
            env = (double)(numSamples - 1 - i) / fadeSamples;
        }
        int16_t s = (int16_t)llround(sin(phase) * env * amp);
        [wav appendBytes:&s length:2];
    }
    return wav;
}

static NSArray<AVSpeechSynthesisVoice *> *CPVNVietnameseVoices(void) {
    NSMutableArray<AVSpeechSynthesisVoice *> *out = [NSMutableArray array];
    for (AVSpeechSynthesisVoice *v in [AVSpeechSynthesisVoice speechVoices]) {
        NSString *lang = [v.language lowercaseString];
        if (lang && [lang hasPrefix:@"vi"]) {
            [out addObject:v];
        }
    }
    return out;
}

static NSLocale *CPVNPickVietnameseSpeechLocale(BOOL *supportedOut) {
    NSSet<NSLocale *> *locales = [SFSpeechRecognizer supportedLocales];
    NSLocale *preferred = nil;
    NSLocale *fallbackVi = nil;
    for (NSLocale *loc in locales) {
        NSString *ident = [[loc localeIdentifier] lowercaseString];
        if ([ident isEqualToString:@"vi-vn"] || [ident isEqualToString:@"vi_vn"]) {
            preferred = loc;
            break;
        }
        if ([ident hasPrefix:@"vi"] && !fallbackVi) {
            fallbackVi = loc;
        }
    }
    NSLocale *chosen = preferred ?: fallbackVi;
    if (supportedOut) {
        *supportedOut = (chosen != nil);
    }
    return chosen ?: [NSLocale localeWithLocaleIdentifier:@"vi-VN"];
}

static NSString *CPVNAuthStatusLabel(SFSpeechRecognizerAuthorizationStatus st) {
    switch (st) {
        case SFSpeechRecognizerAuthorizationStatusNotDetermined: return @"not_determined";
        case SFSpeechRecognizerAuthorizationStatusDenied: return @"denied";
        case SFSpeechRecognizerAuthorizationStatusRestricted: return @"restricted";
        case SFSpeechRecognizerAuthorizationStatusAuthorized: return @"authorized";
    }
    return @"unknown";
}

static NSString *CPVNSanitizeErrorDesc(NSString *raw, NSUInteger maxLen) {
    if (!raw || raw.length == 0) {
        return @"";
    }
    NSMutableString *s = [raw mutableCopy];
    [s replaceOccurrencesOfString:@"\r\n" withString:@" " options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"\n" withString:@" " options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"\r" withString:@" " options:0 range:NSMakeRange(0, s.length)];
    NSString *trimmed = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length > maxLen) {
        return [trimmed substringToIndex:maxLen];
    }
    return trimmed;
}

typedef NS_ENUM(NSInteger, CPVNVoiceState) {
    CPVNVoiceStateIdle = 0,
    CPVNVoiceStateStarting = 1,
    CPVNVoiceStateListening = 2,
    CPVNVoiceStateProcessing = 3
};

@interface CPVNVoiceEngine () <AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate>
@property (nonatomic, strong) dispatch_queue_t workQueue;
@property (nonatomic, assign) CPVNVoiceState state;
@property (nonatomic, assign) uint64_t sessionSeq;
@property (nonatomic, assign) double lastTriggerMono;
@property (nonatomic, assign) BOOL hasTriggered;
@property (nonatomic, assign) double sessionStartMono;
@property (nonatomic, assign) double listeningStartedMono;
@property (nonatomic, assign) BOOL sessionFinishing;
@property (nonatomic, assign) BOOL tapInstalled;
@property (nonatomic, assign) uint64_t openURLSeq;
@property (nonatomic, assign) uint64_t hudSeq;
@property (nonatomic, assign) double lastAudioLevel;
@property (nonatomic, assign) double lastHudLevelEmitMono;
@property (nonatomic, assign) int carPlayOpenURLAckToken;
@property (nonatomic, assign) int carPlayFocusAckToken;
@property (nonatomic, assign) int carPlayOpenAppAckToken;
@property (nonatomic, assign) int carPlayGoHomeAckToken;
@property (nonatomic, assign) int carPlayGoDashboardAckToken;
@property (nonatomic, assign) uint64_t splitDashTimerGen;
@property (nonatomic, assign) int carPlayDumpNotifyToken;
@property (nonatomic, assign) int carPlayDumpAckToken;
@property (nonatomic, assign) int ytmVidHiToken;
@property (nonatomic, assign) int ytmVidLoToken;
@property (nonatomic, assign) int ytmOpenURLAckToken;
@property (nonatomic, assign) uint16_t ytmSeq;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *recentYTMByQuery;
@property (nonatomic, strong) NSMutableArray<NSString *> *recentYTMQueryOrder;
@property (nonatomic, assign) float lastNonZeroVolume;

@property (nonatomic, strong, nullable) SFSpeechRecognizer *speechRecognizer;
@property (nonatomic, strong, nullable) SFSpeechAudioBufferRecognitionRequest *recognitionRequest;
@property (nonatomic, strong, nullable) SFSpeechRecognitionTask *recognitionTask;
@property (nonatomic, strong, nullable) AVAudioEngine *audioEngine;
@property (nonatomic, strong, nullable) AVAudioPlayer *audioPlayer;
@property (nonatomic, strong, nullable) dispatch_semaphore_t playerDoneSem;
@property (nonatomic, strong, nullable) AVAudioPlayer *activePromptPlayer;
@property (nonatomic, strong, nullable) AVSpeechSynthesizer *synthesizer;
@property (nonatomic, strong, nullable) dispatch_semaphore_t ttsDoneSem;
@property (nonatomic, strong, nullable) AVSpeechUtterance *ttsActiveUtterance;
@property (nonatomic, copy, nullable) NSString *bestTranscript;

@property (nonatomic, strong, nullable) dispatch_source_t noSpeechTimer;
@property (nonatomic, strong, nullable) dispatch_source_t silenceTimer;
@property (nonatomic, strong, nullable) dispatch_source_t hardMaxTimer;

@property (nonatomic, assign) BOOL prefsLoaded;
@property (nonatomic, assign) struct timespec prefsMtime;
@property (nonatomic, assign) off_t prefsSize;
@property (nonatomic, assign) CPVNConfig cachedPrefs;
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *sttReplacements;
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *placeAliases;
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *appAliases;
@property (nonatomic, assign) pthread_mutex_t prefsMutex;
@end

@implementation CPVNVoiceEngine

- (instancetype)init {
    self = [super init];
    if (self) {
        _workQueue = dispatch_queue_create("com.hoan.carplayvnvoice.engine", DISPATCH_QUEUE_SERIAL);
        _state = CPVNVoiceStateIdle;
        _cachedPrefs = CPVNDefaultConfig();
        _prefsSize = -1;
        _openURLSeq = ((uint64_t)(CPVNUptimeMs())) & 0x3FFFFFFFFFFFFFFFULL;
        if (_openURLSeq == 0) _openURLSeq = 1;
        _hudSeq = (uint64_t)CPVNUptimeMs() * 16ULL;
        if (_hudSeq == 0) _hudSeq = 1;
        _carPlayOpenURLAckToken = NOTIFY_TOKEN_INVALID;
        _carPlayFocusAckToken = NOTIFY_TOKEN_INVALID;
        _carPlayOpenAppAckToken = NOTIFY_TOKEN_INVALID;
        _carPlayGoHomeAckToken = NOTIFY_TOKEN_INVALID;
        _carPlayGoDashboardAckToken = NOTIFY_TOKEN_INVALID;
        _splitDashTimerGen = 0;
        _carPlayDumpNotifyToken = NOTIFY_TOKEN_INVALID;
        _carPlayDumpAckToken = NOTIFY_TOKEN_INVALID;
        _ytmVidHiToken = NOTIFY_TOKEN_INVALID;
        _ytmVidLoToken = NOTIFY_TOKEN_INVALID;
        _ytmOpenURLAckToken = NOTIFY_TOKEN_INVALID;
        _ytmSeq = (uint16_t)(CPVNUptimeMs() & 0xFFFFu);
        if (_ytmSeq == 0) _ytmSeq = 1;
        _recentYTMByQuery = [NSMutableDictionary dictionary];
        _recentYTMQueryOrder = [NSMutableArray array];
        [self loadRecentYTMLocked];
        _lastNonZeroVolume = 0.5f;
        _sttReplacements = @{};
        _placeAliases = @{};
        _appAliases = @{};
        pthread_mutex_init(&_prefsMutex, NULL);
    }
    return self;
}

- (void)dealloc {
    if (_carPlayOpenURLAckToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(_carPlayOpenURLAckToken);
        _carPlayOpenURLAckToken = NOTIFY_TOKEN_INVALID;
    }
    if (_carPlayFocusAckToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(_carPlayFocusAckToken);
        _carPlayFocusAckToken = NOTIFY_TOKEN_INVALID;
    }
    if (_carPlayOpenAppAckToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(_carPlayOpenAppAckToken);
        _carPlayOpenAppAckToken = NOTIFY_TOKEN_INVALID;
    }
    if (_carPlayGoHomeAckToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(_carPlayGoHomeAckToken);
        _carPlayGoHomeAckToken = NOTIFY_TOKEN_INVALID;
    }
    if (_carPlayGoDashboardAckToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(_carPlayGoDashboardAckToken);
        _carPlayGoDashboardAckToken = NOTIFY_TOKEN_INVALID;
    }
    if (_carPlayDumpNotifyToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(_carPlayDumpNotifyToken);
        _carPlayDumpNotifyToken = NOTIFY_TOKEN_INVALID;
    }
    if (_carPlayDumpAckToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(_carPlayDumpAckToken);
        _carPlayDumpAckToken = NOTIFY_TOKEN_INVALID;
    }
    if (_ytmVidHiToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(_ytmVidHiToken);
        _ytmVidHiToken = NOTIFY_TOKEN_INVALID;
    }
    if (_ytmVidLoToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(_ytmVidLoToken);
        _ytmVidLoToken = NOTIFY_TOKEN_INVALID;
    }
    if (_ytmOpenURLAckToken != NOTIFY_TOKEN_INVALID) {
        notify_cancel(_ytmOpenURLAckToken);
        _ytmOpenURLAckToken = NOTIFY_TOKEN_INVALID;
    }
    pthread_mutex_destroy(&_prefsMutex);
}

static NSDictionary<NSString *, NSString *> *CPVNSanitizeStringDict(id raw, BOOL foldKeys) {
    if (![raw isKindOfClass:[NSDictionary class]]) {
        return @{};
    }
    NSDictionary *src = (NSDictionary *)raw;
    NSMutableDictionary<NSString *, NSString *> *out = [NSMutableDictionary dictionary];
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    for (id k in src) {
        if (![k isKindOfClass:[NSString class]]) continue;
        id v = src[k];
        if (![v isKindOfClass:[NSString class]]) continue;
        NSString *key = [(NSString *)k stringByTrimmingCharactersInSet:ws];
        NSString *val = [(NSString *)v stringByTrimmingCharactersInSet:ws];
        if (key.length == 0 || val.length == 0) continue;
        if (foldKeys) {
            NSString *f = [key stringByFoldingWithOptions:(NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch)
                                                   locale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]];
            f = [f stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
            f = [f stringByReplacingOccurrencesOfString:@"Đ" withString:@"d"];
            key = [f lowercaseString] ?: [key lowercaseString];
            /* Collapse internal whitespace */
            NSArray<NSString *> *parts = [key componentsSeparatedByCharactersInSet:ws];
            NSMutableArray<NSString *> *clean = [NSMutableArray array];
            for (NSString *p in parts) {
                if (p.length > 0) [clean addObject:p];
            }
            key = [clean componentsJoinedByString:@" "];
        }
        if (key.length > 0) {
            out[key] = val;
        }
    }
    return [out copy];
}

- (CPVNConfig)loadConfigWithSTT:(NSDictionary<NSString *, NSString *> *_Nullable *_Nullable)outSTT
                        places:(NSDictionary<NSString *, NSString *> *_Nullable *_Nullable)outPlaces
                          apps:(NSDictionary<NSString *, NSString *> *_Nullable *_Nullable)outApps {
    pthread_mutex_lock(&_prefsMutex);
    struct stat st;
    const char *path = CPVNPrefsPath.fileSystemRepresentation;
    if (stat(path, &st) != 0) {
        _cachedPrefs = CPVNDefaultConfig();
        _sttReplacements = @{};
        _placeAliases = @{};
        _appAliases = @{};
        _prefsLoaded = NO;
        _prefsMtime.tv_sec = 0;
        _prefsMtime.tv_nsec = 0;
        _prefsSize = -1;
        CPVNConfig out = _cachedPrefs;
        if (outSTT) *outSTT = _sttReplacements;
        if (outPlaces) *outPlaces = _placeAliases;
        if (outApps) *outApps = _appAliases;
        pthread_mutex_unlock(&_prefsMutex);
        return out;
    }

    BOOL unchanged = _prefsLoaded &&
                     _prefsMtime.tv_sec == st.st_mtimespec.tv_sec &&
                     _prefsMtime.tv_nsec == st.st_mtimespec.tv_nsec &&
                     _prefsSize == st.st_size;
    if (!unchanged) {
        CPVNConfig cfg = CPVNDefaultConfig();
        NSDictionary<NSString *, NSString *> *sttDict = @{};
        NSDictionary<NSString *, NSString *> *placeDict = @{};
        NSDictionary<NSString *, NSString *> *appDict = @{};
        NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:CPVNPrefsPath];
        if ([dict isKindOfClass:[NSDictionary class]]) {
            id v = dict[@"enabled"];
            if ([v respondsToSelector:@selector(boolValue)]) cfg.enabled = [v boolValue];
            v = dict[@"intercept_short_press"];
            if ([v respondsToSelector:@selector(boolValue)]) cfg.interceptShortPress = [v boolValue];
            v = dict[@"intercept_long_press"];
            if ([v respondsToSelector:@selector(boolValue)]) cfg.interceptLongPress = [v boolValue];
            v = dict[@"intercept_carplay_btn5"];
            if ([v respondsToSelector:@selector(boolValue)]) cfg.interceptCarPlayBtn5 = [v boolValue];
            v = dict[@"intercept_carplay_btn6"];
            if ([v respondsToSelector:@selector(boolValue)]) cfg.interceptCarPlayBtn6 = [v boolValue];
            v = dict[@"debounce_sec"];
            if ([v respondsToSelector:@selector(doubleValue)]) {
                double d = [v doubleValue];
                if (d >= 0.1 && d <= 10.0) cfg.debounceSec = d;
            }
            v = dict[@"carplay_startup_grace_sec"];
            if ([v respondsToSelector:@selector(doubleValue)]) {
                double d = [v doubleValue];
                if (d >= 0.0 && d <= 60.0) cfg.carPlayStartupGraceSec = d;
            }
            v = dict[@"no_speech_timeout_sec"];
            if ([v respondsToSelector:@selector(doubleValue)]) {
                double d = [v doubleValue];
                if (d >= 1.0 && d <= 20.0) cfg.noSpeechTimeoutSec = d;
            }
            v = dict[@"silence_timeout_sec"];
            if ([v respondsToSelector:@selector(doubleValue)]) {
                double d = [v doubleValue];
                if (d >= 0.5 && d <= 10.0) cfg.silenceTimeoutSec = d;
            }
            v = dict[@"hard_max_timeout_sec"];
            if ([v respondsToSelector:@selector(doubleValue)]) {
                double d = [v doubleValue];
                if (d >= 2.0 && d <= 30.0) cfg.hardMaxTimeoutSec = d;
            }
            v = dict[@"tts_confirmation"];
            if ([v respondsToSelector:@selector(boolValue)]) cfg.ttsConfirmation = [v boolValue];
            v = dict[@"hud_enabled"];
            if ([v respondsToSelector:@selector(boolValue)]) cfg.hudEnabled = [v boolValue];
            v = dict[@"floating_bubble_enabled"];
            if ([v respondsToSelector:@selector(boolValue)]) cfg.floatingBubbleEnabled = [v boolValue];
            v = dict[@"voice_prompt_mode"];
            if ([v isKindOfClass:[NSString class]]) {
                NSString *m = [[(NSString *)v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
                if ([m isEqualToString:@"bundled_first"] || [m isEqualToString:@"system_first"] ||
                    [m isEqualToString:@"bundled_only"] || [m isEqualToString:@"system_only"] ||
                    [m isEqualToString:@"off"]) {
                    strlcpy(cfg.voicePromptMode, m.UTF8String, sizeof(cfg.voicePromptMode));
                }
            }
            v = dict[@"ytm_route_mode"];
            if ([v isKindOfClass:[NSString class]]) {
                NSString *m = [[(NSString *)v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
                if ([m isEqualToString:@"ytm_inprocess"] || [m isEqualToString:@"carbridge"] ||
                    [m isEqualToString:@"carbridge_dual"] || [m isEqualToString:@"phone_only"] ||
                    [m isEqualToString:@"carplay_native"]) {
                    strlcpy(cfg.ytmRouteMode, m.UTF8String, sizeof(cfg.ytmRouteMode));
                }
            }
            v = dict[@"ytm_carbridge_bundle_id"];
            if ([v isKindOfClass:[NSString class]]) {
                CPVNCopyTrimmedCStr((NSString *)v, cfg.ytmCarBridgeBundleID, sizeof(cfg.ytmCarBridgeBundleID));
            }
            v = dict[@"carbridge_portal_bundle_id"];
            if ([v isKindOfClass:[NSString class]]) {
                CPVNCopyTrimmedCStr((NSString *)v, cfg.carBridgePortalBundleID, sizeof(cfg.carBridgePortalBundleID));
            }
            v = dict[@"ytm_open_carbridge_portal"];
            if ([v respondsToSelector:@selector(boolValue)]) cfg.ytmOpenCarBridgePortal = [v boolValue];
            v = dict[@"keep_split_dashboard"];
            if ([v respondsToSelector:@selector(boolValue)]) cfg.keepSplitDashboard = [v boolValue];
            v = dict[@"nav_return_to_split_dashboard"];
            if ([v respondsToSelector:@selector(boolValue)]) cfg.navReturnToSplitDashboard = [v boolValue];
            v = dict[@"split_dashboard_nav_delay_sec"];
            if ([v respondsToSelector:@selector(doubleValue)]) {
                double d = [v doubleValue];
                if (isfinite(d)) {
                    if (d < 0.8) d = 0.8;
                    if (d > 6.0) d = 6.0;
                    cfg.splitDashboardNavDelaySec = d;
                }
            }
            v = dict[@"volume_step"];
            if ([v respondsToSelector:@selector(doubleValue)]) {
                double d = [v doubleValue];
                if (d >= 0.05 && d <= 0.50) cfg.volumeStep = d;
            }
            sttDict = CPVNSanitizeStringDict(dict[@"stt_replacements"], NO);
            placeDict = CPVNSanitizeStringDict(dict[@"place_aliases"], YES);
            appDict = CPVNSanitizeStringDict(dict[@"app_aliases"], YES);
        }
        _cachedPrefs = cfg;
        _sttReplacements = sttDict;
        _placeAliases = placeDict;
        _appAliases = appDict;
        _prefsLoaded = YES;
        _prefsMtime = st.st_mtimespec;
        _prefsSize = st.st_size;
    }
    CPVNConfig out = _cachedPrefs;
    if (outSTT) *outSTT = _sttReplacements;
    if (outPlaces) *outPlaces = _placeAliases;
    if (outApps) *outApps = _appAliases;
    pthread_mutex_unlock(&_prefsMutex);
    return out;
}

- (CPVNConfig)loadConfig {
    return [self loadConfigWithSTT:NULL places:NULL apps:NULL];
}

- (NSString *)stateLabel:(CPVNVoiceState)st {
    switch (st) {
        case CPVNVoiceStateIdle: return @"idle";
        case CPVNVoiceStateStarting: return @"starting";
        case CPVNVoiceStateListening: return @"listening";
        case CPVNVoiceStateProcessing: return @"processing";
    }
    return @"unknown";
}

- (void)markDaemonStarted {
    [self writeStateJSONWithStatus:@"daemon_started"
                            intent:@"NONE"
                   transcriptBytes:0
                         latencyMs:0
                            detail:CPVNVersionString];
}

- (void)writeStateJSONWithStatus:(NSString *)status
                          intent:(NSString *)intent
                 transcriptBytes:(NSUInteger)transcriptBytes
                       latencyMs:(long)latencyMs
                          detail:(NSString *)detail {
    NSDictionary<NSString *, id> *payload = @{
        @"version": CPVNVersionString,
        @"updated_at": CPVNISOTimestampNow(),
        @"pid": @((int)getpid()),
        @"state": [self stateLabel:self.state],
        @"last_status": status ?: @"ok",
        @"last_intent": intent ?: @"NONE",
        @"last_transcript_bytes": @(transcriptBytes),
        @"last_latency_ms": @(latencyMs),
        @"detail": detail ?: @""
    };
    if (![NSJSONSerialization isValidJSONObject:payload]) {
        return;
    }
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload
                                                   options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
                                                     error:&err];
    if (!data || err) {
        return;
    }
    NSString *tmpPath = [NSString stringWithFormat:@"/var/jb/tmp/.carplay-vn-voice-state.%d.tmp", (int)getpid()];
    const char *cTmp = tmpPath.fileSystemRepresentation;
    const char *cDst = CPVNStatePath.fileSystemRepresentation;
    int fd = open(cTmp, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (fd >= 0) {
        (void)write(fd, data.bytes, data.length);
        close(fd);
        (void)chmod(cTmp, 0644);
        (void)rename(cTmp, cDst);
    }
}

- (NSDictionary<NSString *, id> *)readDaemonState {
    NSData *data = [NSData dataWithContentsOfFile:CPVNStatePath];
    if (!data || data.length == 0) {
        return (id)[NSNull null];
    }
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if ([obj isKindOfClass:[NSDictionary class]]) {
        return obj;
    }
    return (id)[NSNull null];
}

- (NSDictionary<NSString *, id> *)buildProbeReport {
    BOOL localeSupported = NO;
    NSLocale *viLoc = CPVNPickVietnameseSpeechLocale(&localeSupported);
    SFSpeechRecognizerAuthorizationStatus auth = [SFSpeechRecognizer authorizationStatus];
    SFSpeechRecognizer *rec = [[SFSpeechRecognizer alloc] initWithLocale:viLoc];

    /* Strictly read-only audio inspection: do NOT activate AVAudioSession */ 
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSMutableArray<NSString *> *routeIn = [NSMutableArray array];
    for (AVAudioSessionPortDescription *p in session.currentRoute.inputs) {
        [routeIn addObject:p.portType ?: @"unknown"];
    }
    NSMutableArray<NSString *> *routeOut = [NSMutableArray array];
    for (AVAudioSessionPortDescription *p in session.currentRoute.outputs) {
        [routeOut addObject:p.portType ?: @"unknown"];
    }
    NSMutableArray<NSString *> *availIn = [NSMutableArray array];
    BOOL carPlayAudioPresent = NO;
    for (AVAudioSessionPortDescription *p in session.availableInputs) {
        NSString *pt = p.portType ?: @"unknown";
        [availIn addObject:pt];
        if ([pt isEqualToString:AVAudioSessionPortCarAudio]) {
            carPlayAudioPresent = YES;
        }
    }

    NSArray<AVSpeechSynthesisVoice *> *viVoices = CPVNVietnameseVoices();
    NSMutableArray<NSDictionary<NSString *, id> *> *voiceMeta = [NSMutableArray array];
    for (AVSpeechSynthesisVoice *v in viVoices) {
        [voiceMeta addObject:@{
            @"identifier": v.identifier ?: @"",
            @"language": v.language ?: @"",
            @"quality": @((long)v.quality)
        }];
    }

    BOOL mrLoaded = NO;
    cpvn_mr_send_cmd_fn mrFn = CPVNResolveMediaRemoteSendCommand(&mrLoaded);
    CPVNConfig cfg = [self loadConfig];
    NSUInteger bundledVoicesCount = CPVNBundledVoicesCount();

    return @{
        @"version": CPVNVersionString,
        @"uid": @((unsigned int)getuid()),
        @"euid": @((unsigned int)geteuid()),
        @"bundled_voices_dir": CPVNVoicePromptsDir,
        @"bundled_voices_count": @(bundledVoicesCount),
        @"voice_prompt_mode": [NSString stringWithUTF8String:cfg.voicePromptMode] ?: @"bundled_first",
        @"hud_enabled": @(cfg.hudEnabled),
        @"floating_bubble_enabled": @(cfg.floatingBubbleEnabled),
        @"keep_split_dashboard": @(cfg.keepSplitDashboard),
        @"nav_return_to_split_dashboard": @(cfg.navReturnToSplitDashboard),
        @"split_dashboard_nav_delay_sec": @(cfg.splitDashboardNavDelaySec),
        @"intercept_carplay_btn5": @(cfg.interceptCarPlayBtn5),
        @"carplay_startup_grace_sec": @(cfg.carPlayStartupGraceSec),
        @"ytm_route_mode": [NSString stringWithUTF8String:cfg.ytmRouteMode] ?: @"ytm_inprocess",
        @"speech": @{
            @"locale_supported": @(localeSupported),
            @"matched_locale": viLoc.localeIdentifier ?: @"",
            @"authorization_status": @((long)auth),
            @"authorization_label": CPVNAuthStatusLabel(auth),
            @"is_available": @(rec ? rec.isAvailable : NO),
            @"supports_on_device": @(rec ? rec.supportsOnDeviceRecognition : NO)
        },
        @"audio": @{
            @"current_route_inputs": routeIn,
            @"current_route_outputs": routeOut,
            @"available_inputs": availIn,
            @"carplay_audio_present": @(carPlayAudioPresent)
        },
        @"tts": @{
            @"vi_voice_count": @(viVoices.count),
            @"vi_voices": voiceMeta
        },
        @"media_remote": @{
            @"loaded": @(mrLoaded),
            @"send_command_symbol": @(mrFn != NULL)
        },
        @"url_schemes": @{
            @"comgooglemaps": @(CPVNCanOpenSchemeViaWorkspace(@"comgooglemaps")),
            @"maps": @(CPVNCanOpenSchemeViaWorkspace(@"maps")),
            @"vnd.youtube.music": @(CPVNCanOpenSchemeViaWorkspace(@"vnd.youtube.music")),
            @"youtubemusic": @(CPVNCanOpenSchemeViaWorkspace(@"youtubemusic")),
            @"vnd.youtube": @(CPVNCanOpenSchemeViaWorkspace(@"vnd.youtube")),
            @"youtube": @(CPVNCanOpenSchemeViaWorkspace(@"youtube"))
        },
        @"daemon_state": [self readDaemonState],
        @"writes_performed": @0
    };
}

- (NSDictionary<NSString *, id> *)buildStatusReport {
    CPVNConfig cfg = [self loadConfig];
    return @{
        @"version": CPVNVersionString,
        @"config": CPVNConfigToDict(&cfg),
        @"daemon_state": [self readDaemonState]
    };
}

- (NSDictionary<NSString *, id> *)runSilentSpeechTest {
    /* Strictly silent: NEVER touch AVAudioSession or play audio/chimes. */
    BOOL localeSupported = NO;
    NSLocale *viLoc = CPVNPickVietnameseSpeechLocale(&localeSupported);
    SFSpeechRecognizerAuthorizationStatus auth = [SFSpeechRecognizer authorizationStatus];
    SFSpeechRecognizer *rec = [[SFSpeechRecognizer alloc] initWithLocale:viLoc];
    BOOL isAvail = rec ? rec.isAvailable : NO;

    if (!rec) {
        return @{
            @"version": CPVNVersionString,
            @"locale": viLoc.localeIdentifier ?: @"vi-VN",
            @"locale_supported": @(localeSupported),
            @"auth_status": CPVNAuthStatusLabel(auth),
            @"auth_status_code": @((long)auth),
            @"is_available": @NO,
            @"callback_received": @NO,
            @"timed_out": @NO,
            @"error_domain": @"CPVNLocalError",
            @"error_code": @(-1),
            @"error_desc": @"SFSpeechRecognizer init returned nil",
            @"underlying_domain": [NSNull null],
            @"underlying_code": [NSNull null],
            @"got_final_result": @NO,
            @"auth_rejected_1700": @NO,
            @"writes_performed": @0
        };
    }

    /* Dedicated background queue so waiting on semaphore on main thread cannot deadlock. */
    NSOperationQueue *cbQueue = [[NSOperationQueue alloc] init];
    cbQueue.maxConcurrentOperationCount = 1;
    rec.queue = cbQueue;

    SFSpeechAudioBufferRecognitionRequest *req = [[SFSpeechAudioBufferRecognitionRequest alloc] init];
    req.shouldReportPartialResults = YES;
    req.requiresOnDeviceRecognition = NO;

    AVAudioFormat *fmt = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:16000.0 channels:1];
    AVAudioPCMBuffer *buf = [[AVAudioPCMBuffer alloc] initWithPCMFormat:fmt frameCapacity:16000];
    buf.frameLength = 16000;
    if (buf.floatChannelData && buf.floatChannelData[0]) {
        memset(buf.floatChannelData[0], 0, 16000 * sizeof(float));
    }
    [req appendAudioPCMBuffer:buf];
    [req endAudio];

    NSObject *lockObj = [[NSObject alloc] init];
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL done = NO;
    __block BOOL callbackReceived = NO;
    __block BOOL gotFinal = NO;
    __block BOOL hasError = NO;
    __block NSString *errDomain = nil;
    __block NSInteger errCode = 0;
    __block NSString *errDesc = @"";
    __block BOOL hasUnderlying = NO;
    __block NSString *underDomain = nil;
    __block NSInteger underCode = 0;

    SFSpeechRecognitionTask *task = [rec recognitionTaskWithRequest:req resultHandler:^(SFSpeechRecognitionResult *result, NSError *error) {
        BOOL shouldSignal = NO;
        @synchronized (lockObj) {
            callbackReceived = YES;
            if (error != nil && !done) {
                hasError = YES;
                errDomain = [error.domain copy];
                errCode = error.code;
                errDesc = CPVNSanitizeErrorDesc(error.localizedDescription, 120);
                NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
                if ([underlying isKindOfClass:[NSError class]]) {
                    hasUnderlying = YES;
                    underDomain = [underlying.domain copy];
                    underCode = underlying.code;
                }
                done = YES;
                shouldSignal = YES;
            } else if (result != nil && result.isFinal && !done) {
                /* Never record or return transcript text. */
                gotFinal = YES;
                done = YES;
                shouldSignal = YES;
            }
        }
        if (shouldSignal) {
            dispatch_semaphore_signal(sem);
        }
    }];

    long waitRc = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)));
    BOOL timedOut = (waitRc != 0);
    if (task) {
        [task cancel];
    }
    [cbQueue cancelAllOperations];

    BOOL snapCallback = NO;
    BOOL snapGotFinal = NO;
    BOOL snapHasError = NO;
    NSString *snapErrDomain = nil;
    NSInteger snapErrCode = 0;
    NSString *snapErrDesc = @"";
    BOOL snapHasUnderlying = NO;
    NSString *snapUnderDomain = nil;
    NSInteger snapUnderCode = 0;
    @synchronized (lockObj) {
        snapCallback = callbackReceived;
        snapGotFinal = gotFinal;
        snapHasError = hasError;
        snapErrDomain = errDomain;
        snapErrCode = errCode;
        snapErrDesc = errDesc;
        snapHasUnderlying = hasUnderlying;
        snapUnderDomain = underDomain;
        snapUnderCode = underCode;
    }

    BOOL rejected1700 = snapHasError &&
                        [snapErrDomain isEqualToString:@"kAFAssistantErrorDomain"] &&
                        (snapErrCode == 1700);

    return @{
        @"version": CPVNVersionString,
        @"locale": viLoc.localeIdentifier ?: @"vi-VN",
        @"locale_supported": @(localeSupported),
        @"auth_status": CPVNAuthStatusLabel(auth),
        @"auth_status_code": @((long)auth),
        @"is_available": @(isAvail),
        @"callback_received": @(snapCallback),
        @"timed_out": @(timedOut),
        @"error_domain": snapErrDomain ?: [NSNull null],
        @"error_code": snapHasError ? @((long)snapErrCode) : [NSNull null],
        @"error_desc": snapErrDesc ?: @"",
        @"underlying_domain": snapUnderDomain ?: [NSNull null],
        @"underlying_code": snapHasUnderlying ? @((long)snapUnderCode) : [NSNull null],
        @"got_final_result": @(snapGotFinal),
        @"auth_rejected_1700": @(rejected1700),
        @"writes_performed": @0
    };
}

/* ---- InnerTube search + anti-repeat rotation ---- */
- (NSArray<NSString *> *)lookupVideoIdsForQuery:(NSString *)query
                                      songsOnly:(int)songsOnly
                                       maxCount:(NSUInteger)maxCount {
    if (!query || query.length == 0 || maxCount == 0) {
        return @[];
    }
    NSUInteger capped = (maxCount > 16u) ? 16u : maxCount;
    char bodyBuf[2048];
    int bodyLen = cpvn_build_ytm_search_body(query.UTF8String, songsOnly, bodyBuf, sizeof(bodyBuf));
    if (bodyLen <= 0) {
        return @[];
    }
    NSURL *endpoint = [NSURL URLWithString:@"https://music.youtube.com/youtubei/v1/search?prettyPrint=false"];
    if (!endpoint) {
        return @[];
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:endpoint
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:5.0];
    req.HTTPMethod = @"POST";
    [req setValue:@"Mozilla/5.0" forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"https://music.youtube.com" forHTTPHeaderField:@"Origin"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:@"67" forHTTPHeaderField:@"X-YouTube-Client-Name"];
    [req setValue:@"1.20250101.01.00" forHTTPHeaderField:@"X-YouTube-Client-Version"];
    req.HTTPBody = [NSData dataWithBytes:bodyBuf length:(NSUInteger)bodyLen];

    NSURLSessionConfiguration *sessCfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    sessCfg.timeoutIntervalForRequest = 5.0;
    sessCfg.timeoutIntervalForResource = 5.0;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:sessCfg];

    __block NSData *respData = nil;
    __block NSInteger httpCode = 0;
    __block NSError *reqErr = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);

    NSURLSessionDataTask *task = [session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        respData = data;
        if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
            httpCode = [(NSHTTPURLResponse *)response statusCode];
        }
        reqErr = error;
        dispatch_semaphore_signal(sem);
    }];
    [task resume];
    long timedOut = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)));
    [session finishTasksAndInvalidate];

    if (timedOut != 0 || reqErr != nil || !respData || respData.length == 0 || httpCode < 200 || httpCode >= 300) {
        CPVNAppendLog([NSString stringWithFormat:@"innertube songs_only=%d ok=0 http=%ld timeout=%ld err=%ld",
                       songsOnly, (long)httpCode, timedOut, (long)(reqErr ? reqErr.code : 0)]);
        return @[];
    }
    NSString *jsonStr = [[NSString alloc] initWithData:respData encoding:NSUTF8StringEncoding];
    if (!jsonStr) {
        return @[];
    }
    char ids[16][CPVN_VIDEO_ID_LEN + 1];
    int found = cpvn_extract_video_ids(jsonStr.UTF8String, ids, (size_t)capped);
    if (found > 0) {
        NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:(NSUInteger)found];
        for (int i = 0; i < found; i++) {
            NSString *s = [NSString stringWithUTF8String:ids[i]];
            if (s.length == CPVN_VIDEO_ID_LEN) {
                [out addObject:s];
            }
        }
        CPVNAppendLog([NSString stringWithFormat:@"innertube songs_only=%d ok=1 http=%ld bytes=%lu count=%lu",
                       songsOnly, (long)httpCode, (unsigned long)respData.length, (unsigned long)out.count]);
        return out;
    }
    CPVNAppendLog([NSString stringWithFormat:@"innertube songs_only=%d ok=0 reason=no_video_id http=%ld bytes=%lu",
                   songsOnly, (long)httpCode, (unsigned long)respData.length]);
    return @[];
}

- (nullable NSString *)lookupVideoIdForQuery:(NSString *)query songsOnly:(int)songsOnly {
    NSArray<NSString *> *ids = [self lookupVideoIdsForQuery:query songsOnly:songsOnly maxCount:1u];
    return ids.firstObject;
}

- (void)loadRecentYTMLocked {
    NSData *data = [NSData dataWithContentsOfFile:CPVNRecentYTMPath];
    if (!data || data.length == 0) {
        return;
    }
    NSError *err = nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if (err || ![obj isKindOfClass:[NSDictionary class]]) {
        return;
    }
    NSDictionary *dict = (NSDictionary *)obj;
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *byQuery = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *order = [NSMutableArray array];
    id rawByQuery = dict[@"by_query"];
    if ([rawByQuery isKindOfClass:[NSDictionary class]]) {
        NSDictionary *src = (NSDictionary *)rawByQuery;
        for (id k in src) {
            if (![k isKindOfClass:[NSString class]]) continue;
            NSString *key = (NSString *)k;
            id arrObj = src[k];
            if (![arrObj isKindOfClass:[NSArray class]]) continue;
            NSMutableArray<NSString *> *clean = [NSMutableArray array];
            for (id item in (NSArray *)arrObj) {
                if ([item isKindOfClass:[NSString class]]) {
                    NSString *vid = (NSString *)item;
                    if (vid.length == CPVN_YTM_VIDEO_ID_LEN && cpvn_ytm_is_valid_video_id(vid.UTF8String)) {
                        [clean addObject:vid];
                    }
                }
            }
            while (clean.count > 8u) {
                [clean removeObjectAtIndex:0];
            }
            if (clean.count > 0) {
                byQuery[key] = clean;
            }
        }
    }
    id rawOrder = dict[@"order"];
    if ([rawOrder isKindOfClass:[NSArray class]]) {
        for (id k in (NSArray *)rawOrder) {
            if ([k isKindOfClass:[NSString class]] && byQuery[(NSString *)k] != nil) {
                [order removeObject:(NSString *)k];
                [order addObject:(NSString *)k];
            }
        }
    }
    for (NSString *k in byQuery) {
        if (![order containsObject:k]) {
            [order addObject:k];
        }
    }
    while (order.count > 32u) {
        NSString *evict = order.firstObject;
        [order removeObjectAtIndex:0];
        if (evict) {
            [byQuery removeObjectForKey:evict];
        }
    }
    self.recentYTMByQuery = byQuery;
    self.recentYTMQueryOrder = order;
}

- (void)saveRecentYTMLocked {
    NSMutableDictionary<NSString *, NSArray<NSString *> *> *byQueryCopy = [NSMutableDictionary dictionary];
    for (NSString *k in self.recentYTMByQuery) {
        NSArray<NSString *> *arr = self.recentYTMByQuery[k];
        if (arr.count > 0) {
            byQueryCopy[k] = [arr copy];
        }
    }
    NSDictionary<NSString *, id> *payload = @{
        @"version": @1,
        @"updated_at": CPVNISOTimestampNow(),
        @"order": self.recentYTMQueryOrder ? [self.recentYTMQueryOrder copy] : @[],
        @"by_query": byQueryCopy
    };
    if (![NSJSONSerialization isValidJSONObject:payload]) {
        return;
    }
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&err];
    if (!data || err) {
        return;
    }
    NSString *tmpPath = [NSString stringWithFormat:@"/var/jb/tmp/.carplay-vn-voice-recent-ytm.%d.tmp", (int)getpid()];
    const char *cTmp = tmpPath.fileSystemRepresentation;
    const char *cDst = CPVNRecentYTMPath.fileSystemRepresentation;
    int fd = open(cTmp, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (fd >= 0) {
        ssize_t n = write(fd, data.bytes, data.length);
        close(fd);
        if (n == (ssize_t)data.length) {
            (void)chmod(cTmp, 0644);
            (void)rename(cTmp, cDst);
        } else {
            (void)unlink(cTmp);
        }
    }
}

- (nullable NSString *)pickRotatedVideoIdFromCandidates:(NSArray<NSString *> *)candidates
                                               queryKey:(NSString *)queryKey
                                         outPickedIndex:(nullable NSUInteger *)outPickedIndex {
    if (outPickedIndex) {
        *outPickedIndex = 0;
    }
    if (!candidates || candidates.count == 0) {
        return nil;
    }
    NSString *key = (queryKey && queryKey.length > 0) ? CPVNFoldLower(queryKey) : @"__default__";
    if (!key || key.length == 0) {
        key = @"__default__";
    }
    static const NSUInteger kMaxRecentPerQuery = 8u;
    static const NSUInteger kMaxTrackedQueries = 32u;
    @synchronized (self) {
        [self loadRecentYTMLocked];
        if (!self.recentYTMByQuery) {
            self.recentYTMByQuery = [NSMutableDictionary dictionary];
        }
        if (!self.recentYTMQueryOrder) {
            self.recentYTMQueryOrder = [NSMutableArray array];
        }
        NSMutableArray<NSString *> *recent = self.recentYTMByQuery[key];
        if (!recent) {
            recent = [NSMutableArray array];
            self.recentYTMByQuery[key] = recent;
        }
        NSString *picked = nil;
        NSUInteger pickedIdx = 0;
        for (NSUInteger ci = 0; ci < candidates.count; ci++) {
            NSString *cand = candidates[ci];
            if (![recent containsObject:cand]) {
                picked = cand;
                pickedIdx = ci;
                break;
            }
        }
        if (!picked) {
            /* All candidates were seen recently: pick the least-recently-played one */
            NSUInteger oldestIdx = NSNotFound;
            for (NSUInteger ci = 0; ci < candidates.count; ci++) {
                NSString *cand = candidates[ci];
                NSUInteger idx = [recent indexOfObject:cand];
                if (idx != NSNotFound && (oldestIdx == NSNotFound || idx < oldestIdx)) {
                    oldestIdx = idx;
                    picked = cand;
                    pickedIdx = ci;
                }
            }
        }
        if (!picked) {
            picked = candidates.firstObject;
            pickedIdx = 0;
        }
        [recent removeObject:picked];
        [recent addObject:picked];
        while (recent.count > kMaxRecentPerQuery) {
            [recent removeObjectAtIndex:0];
        }
        [self.recentYTMQueryOrder removeObject:key];
        [self.recentYTMQueryOrder addObject:key];
        while (self.recentYTMQueryOrder.count > kMaxTrackedQueries) {
            NSString *evict = self.recentYTMQueryOrder.firstObject;
            [self.recentYTMQueryOrder removeObjectAtIndex:0];
            if (evict) {
                [self.recentYTMByQuery removeObjectForKey:evict];
            }
        }
        [self saveRecentYTMLocked];
        if (outPickedIndex) {
            *outPickedIndex = pickedIdx;
        }
        return picked;
    }
}

/* ---- CarPlay HUD IPC writer ---- */
- (BOOL)emitHudPhase:(NSString *)phase
               title:(NSString *)title
            subtitle:(NSString *)subtitle
              intent:(NSString *)intent
               level:(double)level
          autoHideMs:(int)autoHideMs
               force:(BOOL)force {
    CPVNConfig cfg = [self loadConfig];
    NSString *safePhase = (phase && phase.length > 0) ? [phase lowercaseString] : @"hide";
    if (![safePhase isEqualToString:@"listening"] &&
        ![safePhase isEqualToString:@"processing"] &&
        ![safePhase isEqualToString:@"result"] &&
        ![safePhase isEqualToString:@"error"] &&
        ![safePhase isEqualToString:@"hide"]) {
        safePhase = @"listening";
    }
    if (!force && !cfg.hudEnabled && ![safePhase isEqualToString:@"hide"]) {
        return NO;
    }
    uint64_t seq = 0;
    @synchronized (self) {
        self.hudSeq += 1ULL;
        if (self.hudSeq == 0ULL) {
            self.hudSeq = 1ULL;
        }
        seq = self.hudSeq;
    }
    double clampedLevel = level;
    if (!isfinite(clampedLevel) || clampedLevel < 0.0) clampedLevel = 0.0;
    if (clampedLevel > 1.0) clampedLevel = 1.0;
    int clampedHide = autoHideMs;
    if (clampedHide < 0) clampedHide = 0;
    if (clampedHide > 15000) clampedHide = 15000;

    NSDictionary<NSString *, id> *payload = @{
        @"seq": @(seq),
        @"phase": safePhase,
        @"title": CPVNTruncateText(title, 80),
        @"subtitle": CPVNTruncateText(subtitle, 160),
        @"intent": CPVNTruncateText(intent, 40),
        @"level": @(clampedLevel),
        @"auto_hide_ms": @(clampedHide)
    };
    if (![NSJSONSerialization isValidJSONObject:payload]) {
        return NO;
    }
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&err];
    if (!data || err || data.length == 0 || data.length > kCPVNHudMaxBytes) {
        return NO;
    }
    NSString *tmpPath = [NSString stringWithFormat:@"/var/jb/tmp/.carplay-vn-voice-hud.%d.tmp", (int)getpid()];
    const char *cTmp = tmpPath.fileSystemRepresentation;
    const char *cDst = CPVNHudPath.fileSystemRepresentation;
    int fd = open(cTmp, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (fd < 0) {
        return NO;
    }
    ssize_t written = write(fd, data.bytes, data.length);
    close(fd);
    if (written != (ssize_t)data.length) {
        (void)unlink(cTmp);
        return NO;
    }
    (void)chmod(cTmp, 0644);
    if (rename(cTmp, cDst) != 0) {
        (void)unlink(cTmp);
        return NO;
    }
    uint32_t rc = notify_post(CPVNNotifyHud);
    return (rc == NOTIFY_STATUS_OK);
}

- (NSDictionary<NSString *, id> *)sendHudTestPhase:(NSString *)phase
                                             title:(NSString *)title
                                          subtitle:(NSString *)subtitle
                                        autoHideMs:(int)autoHideMs {
    NSString *safePhase = (phase && phase.length > 0) ? [phase lowercaseString] : @"listening";
    double level = [safePhase isEqualToString:@"listening"] ? 0.65 : 0.0;
    BOOL ok = [self emitHudPhase:safePhase
                           title:title ?: @"Đang nghe..."
                        subtitle:subtitle ?: @"Chỉ đường đến Hồ Gươm"
                          intent:@"HUD_TEST"
                           level:level
                      autoHideMs:autoHideMs
                           force:YES];
    return @{
        @"ok": @(ok),
        @"path": CPVNHudPath,
        @"notification": @(CPVNNotifyHud),
        @"phase": safePhase,
        @"auto_hide_ms": @(autoHideMs)
    };
}

/* ---- URL dispatch (CarPlay CARDashboard / CarBridge routing + fallback) ---- */
- (nullable NSDictionary<NSString *, id> *)dispatchURLStringViaCarPlay:(NSString *)urlStr
                                                                scheme:(NSString *)scheme
                                                       preferredBundle:(nullable NSString *)preferredBundle {
    uint64_t seq = 0;
    int ackTok = NOTIFY_TOKEN_INVALID;
    @synchronized (self) {
        self.openURLSeq = (self.openURLSeq + 1ULL) & 0x3FFFFFFFFFFFFFFFULL;
        if (self.openURLSeq == 0ULL) {
            self.openURLSeq = 1ULL;
        }
        seq = self.openURLSeq;
        if (self.carPlayOpenURLAckToken == NOTIFY_TOKEN_INVALID) {
            int tok = NOTIFY_TOKEN_INVALID;
            if (notify_register_check(CPVNNotifyCarPlayOpenURLAck, &tok) == NOTIFY_STATUS_OK) {
                self.carPlayOpenURLAckToken = tok;
            }
        }
        ackTok = self.carPlayOpenURLAckToken;
    }
    if (ackTok == NOTIFY_TOKEN_INVALID) {
        CPVNAppendLog([NSString stringWithFormat:@"openurl_carplay_fallback scheme=%@ reason=ack_register_failed", scheme]);
        return nil;
    }

    NSString *payload = nil;
    if (preferredBundle && preferredBundle.length > 0) {
        payload = [NSString stringWithFormat:@"%llu\n%@\n%@\n", (unsigned long long)seq, urlStr, preferredBundle];
    } else {
        payload = [NSString stringWithFormat:@"%llu\n%@\n", (unsigned long long)seq, urlStr];
    }
    NSData *bytes = [payload dataUsingEncoding:NSUTF8StringEncoding];
    if (!bytes || bytes.length == 0 || bytes.length > 2048) {
        CPVNAppendLog([NSString stringWithFormat:@"openurl_carplay_fallback scheme=%@ reason=bad_payload_len", scheme]);
        return nil;
    }

    NSString *tmpPath = [NSString stringWithFormat:@"/var/jb/tmp/.carplay-vn-voice-carplay-openurl.%d.tmp", (int)getpid()];
    const char *cTmp = tmpPath.fileSystemRepresentation;
    const char *cDst = CPVNCarPlayOpenURLPath.fileSystemRepresentation;
    int fd = open(cTmp, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (fd < 0) {
        CPVNAppendLog([NSString stringWithFormat:@"openurl_carplay_fallback scheme=%@ reason=open_tmp_failed", scheme]);
        return nil;
    }
    ssize_t written = write(fd, bytes.bytes, bytes.length);
    close(fd);
    if (written != (ssize_t)bytes.length) {
        (void)unlink(cTmp);
        CPVNAppendLog([NSString stringWithFormat:@"openurl_carplay_fallback scheme=%@ reason=write_failed", scheme]);
        return nil;
    }
    (void)chmod(cTmp, 0644);
    if (rename(cTmp, cDst) != 0) {
        (void)unlink(cTmp);
        CPVNAppendLog([NSString stringWithFormat:@"openurl_carplay_fallback scheme=%@ reason=rename_failed", scheme]);
        return nil;
    }

    uint32_t postRc = notify_post(CPVNNotifyCarPlayOpenURL);
    if (postRc != NOTIFY_STATUS_OK) {
        CPVNAppendLog([NSString stringWithFormat:@"openurl_carplay_fallback scheme=%@ reason=notify_post_failed rc=%u", scheme, postRc]);
        return nil;
    }

    double deadline = CPVNMonotonicSeconds() + 0.50;
    while (CPVNMonotonicSeconds() < deadline) {
        usleep(25000);
        uint64_t ackState = 0;
        if (notify_get_state(ackTok, &ackState) == NOTIFY_STATUS_OK && (ackState >> 2) == seq) {
            uint64_t code = ackState & 0x3ULL;
            if (code == 1ULL) {
                CPVNAppendLog([NSString stringWithFormat:@"openurl scheme=%@ method=carplay_dashboard ok=1 preferred=%@",
                               scheme, (preferredBundle && preferredBundle.length > 0) ? preferredBundle : @"auto"]);
                return @{
                    @"ok": @YES,
                    @"method": @"carplay_dashboard",
                    @"scheme": scheme,
                    @"preferred_bundle": preferredBundle ?: @""
                };
            }
            if (code == 2ULL) {
                CPVNAppendLog([NSString stringWithFormat:@"openurl_carplay_fallback scheme=%@ reason=not_carplay_app", scheme]);
                return nil;
            }
            CPVNAppendLog([NSString stringWithFormat:@"openurl_carplay_fallback scheme=%@ reason=failed code=%llu", scheme, (unsigned long long)code]);
            return nil;
        }
    }

    CPVNAppendLog([NSString stringWithFormat:@"openurl_carplay_fallback scheme=%@ reason=timeout", scheme]);
    return nil;
}

- (NSDictionary<NSString *, id> *)requestCarPlayFocusForScheme:(NSString *)scheme {
    uint64_t seq = 0;
    int ackTok = NOTIFY_TOKEN_INVALID;
    @synchronized (self) {
        self.openURLSeq = (self.openURLSeq + 1ULL) & 0x3FFFFFFFFFFFFFFFULL;
        if (self.openURLSeq == 0ULL) {
            self.openURLSeq = 1ULL;
        }
        seq = self.openURLSeq;
        if (self.carPlayFocusAckToken == NOTIFY_TOKEN_INVALID) {
            int tok = NOTIFY_TOKEN_INVALID;
            if (notify_register_check(CPVNNotifyCarPlayFocusAck, &tok) == NOTIFY_STATUS_OK) {
                self.carPlayFocusAckToken = tok;
            }
        }
        ackTok = self.carPlayFocusAckToken;
    }
    if (ackTok == NOTIFY_TOKEN_INVALID) {
        return @{ @"ok": @NO, @"reason": @"ack_register_failed" };
    }

    NSString *payload = [NSString stringWithFormat:@"%llu\n%@\n", (unsigned long long)seq, scheme ?: @"youtubemusic"];
    NSData *bytes = [payload dataUsingEncoding:NSUTF8StringEncoding];
    if (!bytes || bytes.length == 0 || bytes.length > 512) {
        return @{ @"ok": @NO, @"reason": @"bad_payload_len" };
    }

    NSString *tmpPath = [NSString stringWithFormat:@"/var/jb/tmp/.carplay-vn-voice-carplay-focus.%d.tmp", (int)getpid()];
    const char *cTmp = tmpPath.fileSystemRepresentation;
    const char *cDst = CPVNCarPlayFocusPath.fileSystemRepresentation;
    int fd = open(cTmp, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (fd < 0) {
        return @{ @"ok": @NO, @"reason": @"open_tmp_failed" };
    }
    ssize_t written = write(fd, bytes.bytes, bytes.length);
    close(fd);
    if (written != (ssize_t)bytes.length) {
        (void)unlink(cTmp);
        return @{ @"ok": @NO, @"reason": @"write_failed" };
    }
    (void)chmod(cTmp, 0644);
    if (rename(cTmp, cDst) != 0) {
        (void)unlink(cTmp);
        return @{ @"ok": @NO, @"reason": @"rename_failed" };
    }

    uint32_t postRc = notify_post(CPVNNotifyCarPlayFocus);
    if (postRc != NOTIFY_STATUS_OK) {
        return @{ @"ok": @NO, @"reason": @"notify_post_failed", @"rc": @(postRc) };
    }

    double deadline = CPVNMonotonicSeconds() + 0.65;
    while (CPVNMonotonicSeconds() < deadline) {
        usleep(25000);
        uint64_t ackState = 0;
        if (notify_get_state(ackTok, &ackState) == NOTIFY_STATUS_OK && (ackState >> 2) == seq) {
            uint64_t code = ackState & 0x3ULL;
            if (code == 1ULL) {
                CPVNAppendLog([NSString stringWithFormat:@"carplay_focus scheme=%@ ok=1", scheme ?: @"?"]);
                return @{ @"ok": @YES, @"reason": @"focused" };
            }
            if (code == 2ULL) {
                CPVNAppendLog([NSString stringWithFormat:@"carplay_focus scheme=%@ ok=0 reason=no_carbridge_target_phone_playing", scheme ?: @"?"]);
                return @{ @"ok": @NO, @"reason": @"no_carbridge_target_phone_playing" };
            }
            CPVNAppendLog([NSString stringWithFormat:@"carplay_focus scheme=%@ ok=0 reason=failed code=%llu", scheme ?: @"?", (unsigned long long)code]);
            return @{ @"ok": @NO, @"reason": @"failed", @"code": @(code) };
        }
    }
    CPVNAppendLog([NSString stringWithFormat:@"carplay_focus scheme=%@ ok=0 reason=timeout", scheme ?: @"?"]);
    return @{ @"ok": @NO, @"reason": @"timeout" };
}

- (NSDictionary<NSString *, id> *)requestCarPlayOpenApp:(NSString *)targetBundle {
    if (!targetBundle || targetBundle.length == 0) {
        return @{ @"ok": @NO, @"reason": @"empty_target" };
    }
    uint64_t seq = 0;
    int ackTok = NOTIFY_TOKEN_INVALID;
    @synchronized (self) {
        self.openURLSeq = (self.openURLSeq + 1ULL) & 0x3FFFFFFFFFFFFFFFULL;
        if (self.openURLSeq == 0ULL) {
            self.openURLSeq = 1ULL;
        }
        seq = self.openURLSeq;
        if (self.carPlayOpenAppAckToken == NOTIFY_TOKEN_INVALID) {
            int tok = NOTIFY_TOKEN_INVALID;
            if (notify_register_check(CPVNNotifyCarPlayOpenAppAck, &tok) == NOTIFY_STATUS_OK) {
                self.carPlayOpenAppAckToken = tok;
            }
        }
        ackTok = self.carPlayOpenAppAckToken;
    }
    if (ackTok == NOTIFY_TOKEN_INVALID) {
        return @{ @"ok": @NO, @"reason": @"ack_register_failed" };
    }

    NSString *payload = [NSString stringWithFormat:@"%llu\n%@\n", (unsigned long long)seq, targetBundle];
    NSData *bytes = [payload dataUsingEncoding:NSUTF8StringEncoding];
    if (!bytes || bytes.length == 0 || bytes.length > 512) {
        return @{ @"ok": @NO, @"reason": @"bad_payload_len" };
    }

    NSString *tmpPath = [NSString stringWithFormat:@"/var/jb/tmp/.carplay-vn-voice-carplay-openapp.%d.tmp", (int)getpid()];
    const char *cTmp = tmpPath.fileSystemRepresentation;
    const char *cDst = CPVNCarPlayOpenAppPath.fileSystemRepresentation;
    int fd = open(cTmp, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (fd < 0) {
        return @{ @"ok": @NO, @"reason": @"open_tmp_failed" };
    }
    ssize_t written = write(fd, bytes.bytes, bytes.length);
    close(fd);
    if (written != (ssize_t)bytes.length) {
        (void)unlink(cTmp);
        return @{ @"ok": @NO, @"reason": @"write_failed" };
    }
    (void)chmod(cTmp, 0644);
    if (rename(cTmp, cDst) != 0) {
        (void)unlink(cTmp);
        return @{ @"ok": @NO, @"reason": @"rename_failed" };
    }

    uint32_t postRc = notify_post(CPVNNotifyCarPlayOpenApp);
    if (postRc != NOTIFY_STATUS_OK) {
        return @{ @"ok": @NO, @"reason": @"notify_post_failed", @"rc": @(postRc) };
    }

    double deadline = CPVNMonotonicSeconds() + 0.80;
    while (CPVNMonotonicSeconds() < deadline) {
        usleep(25000);
        uint64_t ackState = 0;
        if (notify_get_state(ackTok, &ackState) == NOTIFY_STATUS_OK && (ackState >> 2) == seq) {
            uint64_t code = ackState & 0x3ULL;
            if (code == 1ULL) {
                CPVNAppendLog([NSString stringWithFormat:@"carplay_openapp target=%@ ok=1", targetBundle]);
                return @{ @"ok": @YES, @"via": @"carplay", @"reason": @"launched" };
            }
            if (code == 2ULL) {
                CPVNAppendLog([NSString stringWithFormat:@"carplay_openapp target=%@ ok=0 reason=app_not_found", targetBundle]);
                return @{ @"ok": @NO, @"via": @"carplay", @"reason": @"app_not_found" };
            }
            CPVNAppendLog([NSString stringWithFormat:@"carplay_openapp target=%@ ok=0 reason=failed code=%llu", targetBundle, (unsigned long long)code]);
            return @{ @"ok": @NO, @"via": @"carplay", @"reason": @"failed", @"code": @(code) };
        }
    }
    CPVNAppendLog([NSString stringWithFormat:@"carplay_openapp target=%@ ok=0 reason=timeout", targetBundle]);
    return @{ @"ok": @NO, @"via": @"carplay", @"reason": @"timeout" };
}

- (NSDictionary<NSString *, id> *)requestCarPlayGoHome {
    uint64_t seq = 0;
    int ackTok = NOTIFY_TOKEN_INVALID;
    @synchronized (self) {
        self.openURLSeq = (self.openURLSeq + 1ULL) & 0x3FFFFFFFFFFFFFFFULL;
        if (self.openURLSeq == 0ULL) {
            self.openURLSeq = 1ULL;
        }
        seq = self.openURLSeq;
        if (self.carPlayGoHomeAckToken == NOTIFY_TOKEN_INVALID) {
            int tok = NOTIFY_TOKEN_INVALID;
            if (notify_register_check(CPVNNotifyCarPlayGoHomeAck, &tok) == NOTIFY_STATUS_OK) {
                self.carPlayGoHomeAckToken = tok;
            }
        }
        ackTok = self.carPlayGoHomeAckToken;
    }
    if (ackTok == NOTIFY_TOKEN_INVALID) {
        return @{ @"ok": @NO, @"reason": @"ack_register_failed" };
    }

    NSString *payload = [NSString stringWithFormat:@"%llu\n", (unsigned long long)seq];
    NSData *bytes = [payload dataUsingEncoding:NSUTF8StringEncoding];
    NSString *tmpPath = [NSString stringWithFormat:@"/var/jb/tmp/.carplay-vn-voice-carplay-gohome.%d.tmp", (int)getpid()];
    const char *cTmp = tmpPath.fileSystemRepresentation;
    const char *cDst = CPVNCarPlayGoHomePath.fileSystemRepresentation;
    int fd = open(cTmp, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (fd < 0) {
        return @{ @"ok": @NO, @"reason": @"open_tmp_failed" };
    }
    ssize_t written = write(fd, bytes.bytes, bytes.length);
    close(fd);
    if (written != (ssize_t)bytes.length) {
        (void)unlink(cTmp);
        return @{ @"ok": @NO, @"reason": @"write_failed" };
    }
    (void)chmod(cTmp, 0644);
    if (rename(cTmp, cDst) != 0) {
        (void)unlink(cTmp);
        return @{ @"ok": @NO, @"reason": @"rename_failed" };
    }

    uint32_t postRc = notify_post(CPVNNotifyCarPlayGoHome);
    if (postRc != NOTIFY_STATUS_OK) {
        return @{ @"ok": @NO, @"reason": @"notify_post_failed", @"rc": @(postRc) };
    }

    double deadline = CPVNMonotonicSeconds() + 0.65;
    while (CPVNMonotonicSeconds() < deadline) {
        usleep(25000);
        uint64_t ackState = 0;
        if (notify_get_state(ackTok, &ackState) == NOTIFY_STATUS_OK && (ackState >> 2) == seq) {
            uint64_t code = ackState & 0x3ULL;
            if (code == 1ULL) {
                CPVNAppendLog(@"carplay_gohome ok=1");
                return @{ @"ok": @YES, @"via": @"carplay", @"reason": @"ok" };
            }
            CPVNAppendLog([NSString stringWithFormat:@"carplay_gohome ok=0 reason=failed code=%llu", (unsigned long long)code]);
            return @{ @"ok": @NO, @"via": @"carplay", @"reason": @"failed", @"code": @(code) };
        }
    }
    CPVNAppendLog(@"carplay_gohome ok=0 reason=timeout");
    return @{ @"ok": @NO, @"via": @"carplay", @"reason": @"timeout" };
}

- (void)cancelPendingSplitDashboardReturn {
    @synchronized (self) {
        self.splitDashTimerGen += 1ULL;
    }
}

- (void)scheduleSplitDashboardReturnAfterNavWithDelay:(double)delaySec {
    double clamped = isfinite(delaySec) ? delaySec : 2.2;
    if (clamped < 0.8) clamped = 0.8;
    if (clamped > 6.0) clamped = 6.0;
    uint64_t gen = 0;
    @synchronized (self) {
        self.splitDashTimerGen += 1ULL;
        gen = self.splitDashTimerGen;
    }
    CPVNAppendLog([NSString stringWithFormat:@"carplay_godashboard scheduled delay=%.2f gen=%llu",
                   clamped, (unsigned long long)gen]);
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(clamped * (double)NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                       @autoreleasepool {
                           __strong typeof(weakSelf) s = weakSelf;
                           if (!s) return;
                           BOOL stillCurrent = NO;
                           @synchronized (s) {
                               stillCurrent = (s.splitDashTimerGen == gen);
                           }
                           if (!stillCurrent) {
                               CPVNAppendLog([NSString stringWithFormat:@"carplay_godashboard cancelled gen=%llu",
                                              (unsigned long long)gen]);
                               return;
                           }
                           NSDictionary *res = [s requestCarPlayGoDashboard];
                           BOOL ok = [res[@"ok"] boolValue];
                           id codeObj = res[@"code"];
                           NSString *reason = [res[@"reason"] isKindOfClass:[NSString class]] ? (NSString *)res[@"reason"] : @"?";
                           CPVNAppendLog([NSString stringWithFormat:@"carplay_godashboard ok=%d code=%@ reason=%@ delay=%.2f",
                                          ok ? 1 : 0, codeObj ?: @"-", reason, clamped]);
                       }
                   });
}

- (NSDictionary<NSString *, id> *)requestCarPlayGoDashboard {
    uint64_t seq = 0;
    int ackTok = NOTIFY_TOKEN_INVALID;
    @synchronized (self) {
        self.openURLSeq = (self.openURLSeq + 1ULL) & 0x3FFFFFFFFFFFFFFFULL;
        if (self.openURLSeq == 0ULL) {
            self.openURLSeq = 1ULL;
        }
        seq = self.openURLSeq;
        if (self.carPlayGoDashboardAckToken == NOTIFY_TOKEN_INVALID) {
            int tok = NOTIFY_TOKEN_INVALID;
            if (notify_register_check(CPVNNotifyCarPlayGoDashboardAck, &tok) == NOTIFY_STATUS_OK) {
                self.carPlayGoDashboardAckToken = tok;
            }
        }
        ackTok = self.carPlayGoDashboardAckToken;
    }
    if (ackTok == NOTIFY_TOKEN_INVALID) {
        return @{ @"ok": @NO, @"reason": @"ack_register_failed", @"code": @0 };
    }

    NSString *payload = [NSString stringWithFormat:@"%llu\n", (unsigned long long)seq];
    NSData *bytes = [payload dataUsingEncoding:NSUTF8StringEncoding];
    NSString *tmpPath = [NSString stringWithFormat:@"/var/jb/tmp/.carplay-vn-voice-carplay-godashboard.%d.tmp", (int)getpid()];
    const char *cTmp = tmpPath.fileSystemRepresentation;
    const char *cDst = CPVNCarPlayGoDashboardPath.fileSystemRepresentation;
    int fd = open(cTmp, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (fd < 0) {
        return @{ @"ok": @NO, @"reason": @"open_tmp_failed", @"code": @0 };
    }
    ssize_t written = write(fd, bytes.bytes, bytes.length);
    close(fd);
    if (written != (ssize_t)bytes.length) {
        (void)unlink(cTmp);
        return @{ @"ok": @NO, @"reason": @"write_failed", @"code": @0 };
    }
    (void)chmod(cTmp, 0644);
    if (rename(cTmp, cDst) != 0) {
        (void)unlink(cTmp);
        return @{ @"ok": @NO, @"reason": @"rename_failed", @"code": @0 };
    }

    uint32_t postRc = notify_post(CPVNNotifyCarPlayGoDashboard);
    if (postRc != NOTIFY_STATUS_OK) {
        return @{ @"ok": @NO, @"reason": @"notify_post_failed", @"rc": @(postRc), @"code": @0 };
    }

    double deadline = CPVNMonotonicSeconds() + 0.65;
    while (CPVNMonotonicSeconds() < deadline) {
        usleep(25000);
        uint64_t ackState = 0;
        if (notify_get_state(ackTok, &ackState) == NOTIFY_STATUS_OK && (ackState >> 2) == seq) {
            uint64_t code = ackState & 0x3ULL;
            if (code == 1ULL) {
                CPVNAppendLog(@"carplay_godashboard ack ok=1 code=1");
                return @{ @"ok": @YES, @"via": @"carplay", @"reason": @"ok", @"code": @1 };
            }
            if (code == 2ULL) {
                CPVNAppendLog(@"carplay_godashboard ack ok=1 code=2 reason=already_dashboard");
                return @{ @"ok": @YES, @"via": @"carplay", @"reason": @"already_dashboard", @"code": @2 };
            }
            CPVNAppendLog([NSString stringWithFormat:@"carplay_godashboard ack ok=0 reason=failed code=%llu", (unsigned long long)code]);
            return @{ @"ok": @NO, @"via": @"carplay", @"reason": @"failed", @"code": @(code) };
        }
    }
    CPVNAppendLog(@"carplay_godashboard ack ok=0 reason=timeout");
    return @{ @"ok": @NO, @"via": @"carplay", @"reason": @"timeout", @"code": @0 };
}

- (NSDictionary<NSString *, id> *)applyVolumeIntent:(cpvn_intent_t)intent
                                            percent:(int)percent
                                               step:(double)step {
    (void)dlopen("/System/Library/PrivateFrameworks/MediaExperience.framework/MediaExperience", RTLD_LAZY);
    Class avscCls = NSClassFromString(@"AVSystemController");
    if (!avscCls) {
        (void)dlopen("/System/Library/PrivateFrameworks/Celestial.framework/Celestial", RTLD_LAZY);
        avscCls = NSClassFromString(@"AVSystemController");
    }
    SEL sharedSel = NSSelectorFromString(@"sharedAVSystemController");
    SEL getSel = NSSelectorFromString(@"getVolume:forCategory:");
    SEL setSel = NSSelectorFromString(@"setVolumeTo:forCategory:");
    if (!avscCls || !sharedSel || ![avscCls respondsToSelector:sharedSel]) {
        CPVNAppendLog(@"volume_change ok=0 reason=avsystemcontroller_missing");
        return @{ @"ok": @NO, @"reason": @"avsystemcontroller_missing" };
    }
    id ctrl = nil;
    @try {
        ctrl = ((id (*)(Class, SEL))objc_msgSend)(avscCls, sharedSel);
    } @catch (NSException *ex) {
        (void)ex;
        ctrl = nil;
    }
    if (!ctrl || !getSel || !setSel || ![ctrl respondsToSelector:getSel] || ![ctrl respondsToSelector:setSel]) {
        CPVNAppendLog(@"volume_change ok=0 reason=volume_selectors_missing");
        return @{ @"ok": @NO, @"reason": @"volume_selectors_missing" };
    }

    NSString *category = @"Audio/Video";
    float before = 0.0f;
    BOOL got = NO;
    @try {
        got = ((BOOL (*)(id, SEL, float *, id))objc_msgSend)(ctrl, getSel, &before, category);
    } @catch (NSException *ex) {
        (void)ex;
        got = NO;
    }
    if (!got) {
        before = self.lastNonZeroVolume > 0.05f ? self.lastNonZeroVolume : 0.5f;
    }
    if (before < 0.0f) before = 0.0f;
    if (before > 1.0f) before = 1.0f;

    float after = before;
    NSString *action = @"none";
    float fStep = (float)((step >= 0.05 && step <= 0.50) ? step : 0.15);
    switch (intent) {
        case CPVN_INTENT_VOLUME_UP:
            action = @"up";
            after = before + fStep;
            break;
        case CPVN_INTENT_VOLUME_DOWN:
            action = @"down";
            after = before - fStep;
            break;
        case CPVN_INTENT_VOLUME_MUTE:
            action = @"mute";
            if (before > 0.01f) {
                self.lastNonZeroVolume = before;
            }
            after = 0.0f;
            break;
        case CPVN_INTENT_VOLUME_UNMUTE:
            action = @"unmute";
            after = (self.lastNonZeroVolume > 0.05f && self.lastNonZeroVolume <= 1.0f) ? self.lastNonZeroVolume : 0.5f;
            break;
        case CPVN_INTENT_VOLUME_SET:
            action = @"set";
            after = ((float)percent) / 100.0f;
            break;
        default:
            return @{ @"ok": @NO, @"reason": @"invalid_volume_intent" };
    }
    if (after < 0.0f) after = 0.0f;
    if (after > 1.0f) after = 1.0f;
    if (after > 0.01f && intent != CPVN_INTENT_VOLUME_MUTE) {
        self.lastNonZeroVolume = after;
    }

    BOOL setOk = NO;
    @try {
        setOk = ((BOOL (*)(id, SEL, float, id))objc_msgSend)(ctrl, setSel, after, category);
    } @catch (NSException *ex) {
        (void)ex;
        setOk = NO;
    }
    CPVNAppendLog([NSString stringWithFormat:@"volume_change action=%@ before=%.2f after=%.2f ok=%d",
                   action, before, after, setOk ? 1 : 0]);
    return @{
        @"ok": @(setOk),
        @"action": action,
        @"volume_before": @((double)before),
        @"volume_after": @((double)after),
        @"reason": setOk ? @"ok" : @"set_volume_failed"
    };
}

- (BOOL)openAppViaWorkspaceFallback:(NSString *)targetBundle {
    NSString *bid = targetBundle;
    if ([bid isEqualToString:@"__carbridge_ytm__"]) {
        bid = @"com.google.ios.youtubemusic";
    } else if ([bid isEqualToString:@"__carbridge_yt__"]) {
        bid = @"com.google.ios.youtube";
    } else if ([bid isEqualToString:@"__auto_tpms__"]) {
        return NO;
    }
    id ws = CPVNWorkspace();
    SEL sel = NSSelectorFromString(@"openApplicationWithBundleID:");
    if (!ws || !sel || ![ws respondsToSelector:sel] || bid.length == 0) {
        return NO;
    }
    @try {
        BOOL ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(ws, sel, bid);
        CPVNAppendLog([NSString stringWithFormat:@"openapp_workspace_fallback bundle=%@ ok=%d", bid, ok ? 1 : 0]);
        return ok;
    } @catch (NSException *ex) {
        (void)ex;
        return NO;
    }
}

- (NSDictionary<NSString *, id> *)dumpCarPlayApps {
    uint64_t seq = 0;
    int dumpTok = NOTIFY_TOKEN_INVALID;
    int ackTok = NOTIFY_TOKEN_INVALID;
    @synchronized (self) {
        self.openURLSeq = (self.openURLSeq + 1ULL) & 0x3FFFFFFFFFFFFFFFULL;
        if (self.openURLSeq == 0ULL) {
            self.openURLSeq = 1ULL;
        }
        seq = self.openURLSeq;
        if (self.carPlayDumpNotifyToken == NOTIFY_TOKEN_INVALID) {
            int tok = NOTIFY_TOKEN_INVALID;
            if (notify_register_check(CPVNNotifyCarPlayDump, &tok) == NOTIFY_STATUS_OK) {
                self.carPlayDumpNotifyToken = tok;
            }
        }
        if (self.carPlayDumpAckToken == NOTIFY_TOKEN_INVALID) {
            int tok = NOTIFY_TOKEN_INVALID;
            if (notify_register_check(CPVNNotifyCarPlayDumpAck, &tok) == NOTIFY_STATUS_OK) {
                self.carPlayDumpAckToken = tok;
            }
        }
        dumpTok = self.carPlayDumpNotifyToken;
        ackTok = self.carPlayDumpAckToken;
    }
    if (dumpTok == NOTIFY_TOKEN_INVALID || ackTok == NOTIFY_TOKEN_INVALID) {
        return @{ @"ok": @NO, @"reason": @"notify_register_failed" };
    }
    (void)notify_set_state(dumpTok, seq);
    uint32_t postRc = notify_post(CPVNNotifyCarPlayDump);
    if (postRc != NOTIFY_STATUS_OK) {
        return @{ @"ok": @NO, @"reason": @"notify_post_failed", @"rc": @(postRc) };
    }

    double deadline = CPVNMonotonicSeconds() + 2.0;
    while (CPVNMonotonicSeconds() < deadline) {
        usleep(30000);
        uint64_t ackState = 0;
        if (notify_get_state(ackTok, &ackState) == NOTIFY_STATUS_OK && (ackState >> 2) == seq) {
            uint64_t code = ackState & 0x3ULL;
            if (code == 1ULL) {
                NSData *data = [NSData dataWithContentsOfFile:CPVNCarPlayAppsDumpPath];
                if (!data || data.length == 0) {
                    return @{ @"ok": @NO, @"reason": @"dump_file_missing" };
                }
                id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if ([obj isKindOfClass:[NSDictionary class]]) {
                    NSMutableDictionary *out = [(NSDictionary *)obj mutableCopy];
                    out[@"ok"] = @YES;
                    return out;
                }
                return @{ @"ok": @NO, @"reason": @"dump_json_invalid" };
            }
            return @{ @"ok": @NO, @"reason": @"carplay_dump_failed", @"code": @(code) };
        }
    }
    return @{ @"ok": @NO, @"reason": @"carplay_dump_timeout", @"path": CPVNCarPlayAppsDumpPath };
}

- (NSDictionary<NSString *, id> *)dispatchURLOnPhone:(NSURL *)url scheme:(NSString *)scheme {
    /* 1. Try LSApplicationWorkspace openSensitiveURL:withOptions: directly */
    @try {
        id ws = CPVNWorkspace();
        SEL openSel = NSSelectorFromString(@"openSensitiveURL:withOptions:");
        if (ws && openSel && [ws respondsToSelector:openSel]) {
            NSDictionary *opts = CPVNOpenSensitiveOptions();
            BOOL ok = ((BOOL (*)(id, SEL, id, id))objc_msgSend)(ws, openSel, url, opts);
            if (ok) {
                CPVNAppendLog([NSString stringWithFormat:@"openurl scheme=%@ method=direct_workspace ok=1", scheme]);
                return @{ @"ok": @YES, @"method": @"direct_workspace", @"scheme": scheme };
            }
            CPVNAppendLog([NSString stringWithFormat:@"openurl scheme=%@ method=direct_workspace ok=0", scheme]);
        }
    } @catch (NSException *ex) {
        CPVNAppendLog([NSString stringWithFormat:@"openurl scheme=%@ method=direct_workspace ok=0 ex=%@", scheme, ex.name ?: @"?"]);
    }

    /* 2. Fallback: atomic write + Darwin notify to SpringBoard bridge */
    NSString *urlStr = url.absoluteString ?: @"";
    NSData *bytes = [urlStr dataUsingEncoding:NSUTF8StringEncoding];
    if (!bytes || bytes.length == 0 || bytes.length > 2048) {
        return @{ @"ok": @NO, @"method": @"springboard_bridge", @"reason": @"bad_url_len" };
    }
    NSString *tmpPath = [NSString stringWithFormat:@"/var/jb/tmp/.carplay-vn-voice-openurl.%d.tmp", (int)getpid()];
    const char *cTmp = tmpPath.fileSystemRepresentation;
    const char *cDst = CPVNOpenURLPath.fileSystemRepresentation;
    int fd = open(cTmp, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (fd < 0) {
        CPVNAppendLog([NSString stringWithFormat:@"openurl scheme=%@ method=springboard_bridge ok=0 reason=open_tmp_failed", scheme]);
        return @{ @"ok": @NO, @"method": @"springboard_bridge", @"reason": @"open_tmp_failed" };
    }
    ssize_t written = write(fd, bytes.bytes, bytes.length);
    close(fd);
    if (written != (ssize_t)bytes.length) {
        (void)unlink(cTmp);
        CPVNAppendLog([NSString stringWithFormat:@"openurl scheme=%@ method=springboard_bridge ok=0 reason=write_failed", scheme]);
        return @{ @"ok": @NO, @"method": @"springboard_bridge", @"reason": @"write_failed" };
    }
    (void)chmod(cTmp, 0644);
    if (rename(cTmp, cDst) != 0) {
        (void)unlink(cTmp);
        CPVNAppendLog([NSString stringWithFormat:@"openurl scheme=%@ method=springboard_bridge ok=0 reason=rename_failed", scheme]);
        return @{ @"ok": @NO, @"method": @"springboard_bridge", @"reason": @"rename_failed" };
    }
    uint32_t rc = notify_post(CPVNNotifyOpenURL);
    BOOL ok = (rc == NOTIFY_STATUS_OK);
    CPVNAppendLog([NSString stringWithFormat:@"openurl scheme=%@ method=springboard_bridge ok=%d", scheme, ok ? 1 : 0]);
    return @{ @"ok": @(ok), @"method": @"springboard_bridge", @"scheme": scheme };
}

static NSString *CPVNExtractVideoIDFromURL(NSURL *url) {
    if (!url) {
        return nil;
    }
    NSURLComponents *comps = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    for (NSURLQueryItem *item in comps.queryItems) {
        if ([item.name isEqualToString:@"v"] && item.value.length == CPVN_YTM_VIDEO_ID_LEN) {
            const char *c = item.value.UTF8String;
            if (c && cpvn_ytm_is_valid_video_id(c)) {
                return item.value;
            }
        }
    }
    return nil;
}

- (NSDictionary<NSString *, id> *)dispatchYTMCarBridgeDualURL:(NSURL *)url
                                                       urlStr:(NSString *)urlStr
                                                       scheme:(NSString *)scheme
                                                    routeMode:(NSString *)routeMode {
    NSMutableDictionary *phoneRes = [[self dispatchURLOnPhone:url scheme:scheme] mutableCopy];
    phoneRes[@"ytm_route_mode"] = routeMode ?: @"carbridge_dual";
    if ([phoneRes[@"ok"] boolValue]) {
        usleep(200000);
        NSDictionary *cbAuto = [self dispatchURLStringViaCarPlay:urlStr scheme:scheme preferredBundle:@"__carbridge__"];
        if (cbAuto) {
            phoneRes[@"carplay_openurl"] = cbAuto;
        }
    }
    return phoneRes;
}

- (NSDictionary<NSString *, id> *)dispatchYTMInProcessForVideoID:(NSString *)videoId
                                                          scheme:(NSString *)scheme
                                                     fallbackURL:(NSString *)urlStr
                                                          config:(const CPVNConfig *)cfg {
    return [self dispatchYTMInProcessForVideoID:videoId
                                         scheme:scheme
                                    fallbackURL:urlStr
                                         config:cfg
                               allowCarPlayWake:YES];
}

- (NSDictionary<NSString *, id> *)dispatchYTMInProcessForVideoID:(NSString *)videoId
                                                          scheme:(NSString *)scheme
                                                     fallbackURL:(NSString *)urlStr
                                                          config:(const CPVNConfig *)cfg
                                                allowCarPlayWake:(BOOL)allowCarPlayWake {
    const char *vidCStr = videoId.UTF8String;
    if (!vidCStr || !cpvn_ytm_is_valid_video_id(vidCStr)) {
        return @{
            @"ok": @NO,
            @"method": @"ytm_inprocess",
            @"ytm_route_mode": @"ytm_inprocess",
            @"reason": @"invalid_video_id"
        };
    }

    uint16_t seq = 0;
    int hiTok = NOTIFY_TOKEN_INVALID;
    int loTok = NOTIFY_TOKEN_INVALID;
    int ackTok = NOTIFY_TOKEN_INVALID;
    @synchronized (self) {
        uint16_t nextSeq = (uint16_t)(self.ytmSeq + 1u);
        if (nextSeq == 0u) {
            nextSeq = 1u;
        }
        self.ytmSeq = nextSeq;
        seq = nextSeq;

        if (self.ytmVidHiToken == NOTIFY_TOKEN_INVALID) {
            int tok = NOTIFY_TOKEN_INVALID;
            if (notify_register_check(CPVNNotifyYTMVidHi, &tok) == NOTIFY_STATUS_OK) {
                self.ytmVidHiToken = tok;
            }
        }
        if (self.ytmVidLoToken == NOTIFY_TOKEN_INVALID) {
            int tok = NOTIFY_TOKEN_INVALID;
            if (notify_register_check(CPVNNotifyYTMVidLo, &tok) == NOTIFY_STATUS_OK) {
                self.ytmVidLoToken = tok;
            }
        }
        if (self.ytmOpenURLAckToken == NOTIFY_TOKEN_INVALID) {
            int tok = NOTIFY_TOKEN_INVALID;
            if (notify_register_check(CPVNNotifyYTMOpenURLAck, &tok) == NOTIFY_STATUS_OK) {
                self.ytmOpenURLAckToken = tok;
            }
        }
        hiTok = self.ytmVidHiToken;
        loTok = self.ytmVidLoToken;
        ackTok = self.ytmOpenURLAckToken;
    }

    if (hiTok == NOTIFY_TOKEN_INVALID || loTok == NOTIFY_TOKEN_INVALID || ackTok == NOTIFY_TOKEN_INVALID) {
        CPVNAppendLog([NSString stringWithFormat:@"ytm_inprocess seq=%u vid=%@ ok=0 reason=notify_register_failed", seq, videoId]);
        return @{
            @"ok": @NO,
            @"method": @"ytm_inprocess",
            @"ytm_route_mode": @"ytm_inprocess",
            @"video_id": videoId,
            @"seq": @(seq),
            @"reason": @"notify_register_failed"
        };
    }

    uint8_t flags = (uint8_t)(CPVN_YTM_DEFAULT_FLAGS | CPVN_YTM_FLAG_PREFER_YTM_SCHEME); /* 0x0F: prefer youtubemusic:// + radio + force_play + fallback */
    uint64_t hi = 0;
    uint64_t lo = 0;
    if (cpvn_pack_ytm_ipc(vidCStr, seq, flags, &hi, &lo) != 0) {
        return @{
            @"ok": @NO,
            @"method": @"ytm_inprocess",
            @"ytm_route_mode": @"ytm_inprocess",
            @"video_id": videoId,
            @"seq": @(seq),
            @"reason": @"ipc_pack_failed"
        };
    }

    uint32_t rcHi = notify_set_state(hiTok, hi);
    uint32_t rcLo = notify_set_state(loTok, lo);
    uint32_t rcPost = (rcHi == NOTIFY_STATUS_OK && rcLo == NOTIFY_STATUS_OK) ? notify_post(CPVNNotifyYTMOpenURL) : rcHi;
    if (rcHi != NOTIFY_STATUS_OK || rcLo != NOTIFY_STATUS_OK || rcPost != NOTIFY_STATUS_OK) {
        CPVNAppendLog([NSString stringWithFormat:@"ytm_inprocess seq=%u vid=%@ ok=0 reason=notify_post_failed hi=%u lo=%u post=%u",
                       seq, videoId, rcHi, rcLo, rcPost]);
        return @{
            @"ok": @NO,
            @"method": @"ytm_inprocess",
            @"ytm_route_mode": @"ytm_inprocess",
            @"video_id": videoId,
            @"seq": @(seq),
            @"reason": @"notify_post_failed"
        };
    }

    double startMono = CPVNMonotonicSeconds();
    BOOL gotAck = NO;
    BOOL woke = NO;
    uint8_t ackStatus = 0;
    uint8_t ackMethod = 0;
    uint32_t ackDetail = 0;

    /* Initial wait: up to 0.9s (30ms poll) for running YouTube Music process */
    double deadline = CPVNMonotonicSeconds() + 0.90;
    while (CPVNMonotonicSeconds() < deadline) {
        usleep(30000);
        uint64_t ackState = 0;
        if (notify_get_state(ackTok, &ackState) == NOTIFY_STATUS_OK) {
            uint16_t aSeq = 0;
            uint8_t aSt = 0;
            uint8_t aMeth = 0;
            uint32_t aDet = 0;
            if (cpvn_unpack_ytm_ack(ackState, &aSeq, &aSt, &aMeth, &aDet) == 0 && aSeq == seq) {
                gotAck = YES;
                ackStatus = aSt;
                ackMethod = aMeth;
                ackDetail = aDet;
                break;
            }
        }
    }

    /* Cold-start wake + retry up to 7.0s (re-posting every 350ms) */
    if (!gotAck) {
        woke = YES;
        NSDictionary *wakeRes = [self requestCarPlayOpenApp:@"com.google.ios.youtubemusic"];
        BOOL wakeOk = [wakeRes[@"ok"] boolValue];
        if (!wakeOk && urlStr.length > 0) {
            NSURL *fbUrl = [NSURL URLWithString:urlStr];
            if (fbUrl) {
                (void)[self dispatchURLOnPhone:fbUrl scheme:scheme ?: @"youtubemusic"];
            }
        }
        double retryEnd = CPVNMonotonicSeconds() + 7.00;
        double nextPost = CPVNMonotonicSeconds() + 0.60;
        while (CPVNMonotonicSeconds() < retryEnd) {
            double now = CPVNMonotonicSeconds();
            if (now >= nextPost) {
                (void)notify_set_state(hiTok, hi);
                (void)notify_set_state(loTok, lo);
                (void)notify_post(CPVNNotifyYTMOpenURL);
                nextPost = now + 0.60;
            }
            usleep(30000);
            uint64_t ackState = 0;
            if (notify_get_state(ackTok, &ackState) == NOTIFY_STATUS_OK) {
                uint16_t aSeq = 0;
                uint8_t aSt = 0;
                uint8_t aMeth = 0;
                uint32_t aDet = 0;
                if (cpvn_unpack_ytm_ack(ackState, &aSeq, &aSt, &aMeth, &aDet) == 0 && aSeq == seq) {
                    gotAck = YES;
                    ackStatus = aSt;
                    ackMethod = aMeth;
                    ackDetail = aDet;
                    break;
                }
            }
        }
    }

    int elapsedMs = (int)((CPVNMonotonicSeconds() - startMono) * 1000.0);
    if (elapsedMs < 0) elapsedMs = 0;
    BOOL ok = (gotAck && ackStatus == CPVN_YTM_STATUS_OK);
    CPVNAppendLog([NSString stringWithFormat:@"ytm_inprocess seq=%u vid=%@ ok=%d status=%u method=%u detail=0x%08x woke=%d prefer_ytm=1 elapsed_ms=%d",
                   seq, videoId, ok ? 1 : 0, ackStatus, ackMethod, ackDetail, woke ? 1 : 0, elapsedMs]);

    NSMutableDictionary<NSString *, id> *res = [@{
        @"ok": @(ok),
        @"method": @"ytm_inprocess",
        @"ytm_route_mode": @"ytm_inprocess",
        @"scheme": scheme ?: @"youtubemusic",
        @"video_id": videoId,
        @"seq": @(seq),
        @"status": @(ackStatus),
        @"method_code": @(ackMethod),
        @"detail_flags": @(ackDetail),
        @"woke": @(woke),
        @"prefer_ytm": @YES,
        @"elapsed_ms": @(elapsedMs)
    } mutableCopy];

    if (ok && allowCarPlayWake && (ackDetail & CPVN_YTM_DETAIL_CARPLAY_CTRL_PRESENT) == 0u) {
        CPVNAppendLog([NSString stringWithFormat:@"ytm_inprocess_carplay_wake seq=%u vid=%@ detail=0x%08x reason=missing_0x40",
                       seq, videoId, ackDetail]);
        NSDictionary *wakeRes = [self requestCarPlayOpenApp:@"com.google.ios.youtubemusic"];
        BOOL wakeOk = [wakeRes[@"ok"] boolValue];
        NSString *wakeReason = [wakeRes[@"reason"] isKindOfClass:[NSString class]] ? (NSString *)wakeRes[@"reason"] : @"?";
        CPVNAppendLog([NSString stringWithFormat:@"ytm_inprocess_carplay_wake_openapp seq=%u ok=%d reason=%@",
                       seq, wakeOk ? 1 : 0, wakeReason]);
        usleep(1000000);
        NSDictionary *retryRes = [self dispatchYTMInProcessForVideoID:videoId
                                                             scheme:scheme
                                                        fallbackURL:urlStr
                                                             config:cfg
                                                   allowCarPlayWake:NO];
        NSMutableDictionary<NSString *, id> *merged = [retryRes mutableCopy] ?: [NSMutableDictionary dictionary];
        merged[@"carplay_wake_retry"] = @YES;
        merged[@"carplay_wake_reason"] = @"missing_0x40";
        merged[@"carplay_wake_initial_detail"] = @(ackDetail);
        if (wakeRes) {
            merged[@"carplay_wake_openapp"] = wakeRes;
        }
        if (cfg && cfg->keepSplitDashboard && wakeOk && [retryRes[@"ok"] boolValue]) {
            usleep(900000);
            NSDictionary *dashRes = [self requestCarPlayGoDashboard];
            if (dashRes) {
                merged[@"carplay_godashboard"] = dashRes;
            }
            CPVNAppendLog([NSString stringWithFormat:@"ytm_inprocess_carplay_wake_godash seq=%@ ok=%d code=%@ reason=%@",
                           retryRes[@"seq"] ?: @0,
                           [dashRes[@"ok"] boolValue] ? 1 : 0,
                           dashRes[@"code"] ?: @"-",
                           [dashRes[@"reason"] isKindOfClass:[NSString class]] ? (NSString *)dashRes[@"reason"] : @"?"]);
        }
        return merged;
    }

    if (ok) {
        if (cfg && cfg->keepSplitDashboard) {
            res[@"carplay_focus_skipped"] = @"keep_split_dashboard";
            CPVNAppendLog([NSString stringWithFormat:@"carplay_focus skipped=keep_split_dashboard seq=%u", seq]);
        } else if (cfg && cfg->ytmOpenCarBridgePortal) {
            usleep(250000);
            NSString *focusScheme = ([scheme isEqualToString:@"youtube"] || [scheme isEqualToString:@"vnd.youtube"])
                ? @"youtube"
                : @"youtubemusic";
            NSDictionary *focusRes = [self requestCarPlayFocusForScheme:focusScheme];
            if (focusRes) {
                res[@"carplay_focus"] = focusRes;
            }
        }
    } else {
        res[@"reason"] = gotAck ? @"ytm_rejected" : @"timeout";
    }
    return res;
}

- (NSDictionary<NSString *, id> *)dispatchURLString:(NSString *)urlStr {
    return [self dispatchURLString:urlStr videoID:nil];
}

- (NSDictionary<NSString *, id> *)dispatchURLString:(NSString *)urlStr videoID:(nullable NSString *)videoID {
    NSString *scheme = CPVNAllowedScheme(urlStr);
    if (!scheme) {
        CPVNAppendLog(@"openurl scheme=rejected ok=0");
        return @{ @"ok": @NO, @"method": @"none", @"reason": @"scheme_not_allowed" };
    }
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url || ![[url.scheme lowercaseString] isEqualToString:scheme]) {
        CPVNAppendLog([NSString stringWithFormat:@"openurl scheme=%@ ok=0 reason=invalid_url", scheme]);
        return @{ @"ok": @NO, @"method": @"none", @"reason": @"invalid_url" };
    }

    BOOL isYTMMusic = ([scheme isEqualToString:@"youtubemusic"] ||
                       [scheme isEqualToString:@"vnd.youtube.music"]);
    BOOL isYTM = (isYTMMusic ||
                  [scheme isEqualToString:@"youtube"] ||
                  [scheme isEqualToString:@"vnd.youtube"]);
    if (isYTM) {
        NSString *focusScheme = ([scheme isEqualToString:@"youtube"] || [scheme isEqualToString:@"vnd.youtube"])
            ? @"youtube"
            : @"youtubemusic";
        CPVNConfig cfg = [self loadConfig];
        NSString *routeMode = [NSString stringWithUTF8String:cfg.ytmRouteMode] ?: @"ytm_inprocess";
        if ([routeMode isEqualToString:@"ytm_inprocess"] && isYTMMusic) {
            NSString *effectiveVid = nil;
            if (videoID && videoID.length == CPVN_YTM_VIDEO_ID_LEN && cpvn_ytm_is_valid_video_id(videoID.UTF8String)) {
                effectiveVid = videoID;
            } else {
                effectiveVid = CPVNExtractVideoIDFromURL(url);
            }
            if (effectiveVid) {
                NSDictionary *inprocRes = [self dispatchYTMInProcessForVideoID:effectiveVid
                                                                        scheme:scheme
                                                                   fallbackURL:urlStr
                                                                        config:&cfg];
                if ([inprocRes[@"ok"] boolValue]) {
                    return inprocRes;
                }
                NSMutableDictionary *fbRes = [[self dispatchYTMCarBridgeDualURL:url
                                                                         urlStr:urlStr
                                                                         scheme:scheme
                                                                      routeMode:routeMode] mutableCopy];
                fbRes[@"ytm_inprocess"] = inprocRes;
                fbRes[@"fallback_route_mode"] = @"carbridge_dual";
                return fbRes;
            }
            NSMutableDictionary *fbRes = [[self dispatchYTMCarBridgeDualURL:url
                                                                     urlStr:urlStr
                                                                     scheme:scheme
                                                                  routeMode:routeMode] mutableCopy];
            fbRes[@"fallback_route_mode"] = @"carbridge_dual";
            fbRes[@"ytm_inprocess_skipped"] = @"missing_video_id";
            return fbRes;
        }
        if ([routeMode isEqualToString:@"phone_only"]) {
            NSMutableDictionary *res = [[self dispatchURLOnPhone:url scheme:scheme] mutableCopy];
            res[@"ytm_route_mode"] = routeMode;
            return res;
        }
        if ([routeMode isEqualToString:@"carbridge"]) {
            /* Step 1: explicit ytm_carbridge_bundle_id if configured */
            NSString *explicitCB = [NSString stringWithUTF8String:cfg.ytmCarBridgeBundleID] ?: @"";
            if (explicitCB.length > 0) {
                NSDictionary *cbDash = [self dispatchURLStringViaCarPlay:urlStr scheme:scheme preferredBundle:explicitCB];
                if (cbDash && [cbDash[@"ok"] boolValue]) {
                    NSMutableDictionary *res = [cbDash mutableCopy];
                    res[@"ytm_route_mode"] = routeMode;
                    return res;
                }
            }
            /* Step 2: deliver URL directly to CarBridge-bridged scene via CARDashboard (works while iPhone is locked) */
            NSDictionary *cbAuto = [self dispatchURLStringViaCarPlay:urlStr scheme:scheme preferredBundle:@"__carbridge__"];
            if (cbAuto && [cbAuto[@"ok"] boolValue]) {
                NSMutableDictionary *res = [cbAuto mutableCopy];
                res[@"ytm_route_mode"] = routeMode;
                return res;
            }
            /* Step 3: fallback to phone openURL + CarBridge focus (e.g. CarPlay disconnected or app not bridged) */
            NSMutableDictionary *phoneRes = [[self dispatchURLOnPhone:url scheme:scheme] mutableCopy];
            phoneRes[@"ytm_route_mode"] = routeMode;
            if ([phoneRes[@"ok"] boolValue]) {
                if (isYTMMusic && cfg.keepSplitDashboard) {
                    phoneRes[@"carplay_focus_skipped"] = @"keep_split_dashboard";
                } else if (cfg.ytmOpenCarBridgePortal) {
                    usleep(250000);
                    NSDictionary *focusRes = [self requestCarPlayFocusForScheme:focusScheme];
                    phoneRes[@"carplay_focus"] = focusRes;
                }
            }
            return phoneRes;
        }
        if ([routeMode isEqualToString:@"carbridge_dual"]) {
            return [self dispatchYTMCarBridgeDualURL:url urlStr:urlStr scheme:scheme routeMode:routeMode];
        }
        /* carplay_native: fall through to native CARDashboard first */
    }

    /* Native CarPlay CARDashboard bridge first (always used for comgooglemaps:// and maps://) */
    NSDictionary<NSString *, id> *carPlayRes = [self dispatchURLStringViaCarPlay:urlStr scheme:scheme preferredBundle:nil];
    if (carPlayRes && [carPlayRes[@"ok"] boolValue]) {
        return carPlayRes;
    }

    return [self dispatchURLOnPhone:url scheme:scheme];
}

- (BOOL)sendMediaCommand:(uint32_t)cmdId {
    BOOL loaded = NO;
    cpvn_mr_send_cmd_fn fn = CPVNResolveMediaRemoteSendCommand(&loaded);
    if (!fn) {
        CPVNAppendLog([NSString stringWithFormat:@"mediaremote cmd=%u ok=0 reason=symbol_missing loaded=%d", cmdId, loaded ? 1 : 0]);
        return NO;
    }
    Boolean ok = fn(cmdId, NULL);
    CPVNAppendLog([NSString stringWithFormat:@"mediaremote cmd=%u ok=%d", cmdId, ok ? 1 : 0]);
    return ok ? YES : NO;
}

/* ---- Audio feedback helpers ---- */
- (void)playChimeFreq1:(double)f1 freq2:(double)f2 duration:(double)dur {
    NSData *wav = CPVNBuildToneChimeWAV(f1, f2, dur);
    if (!wav || wav.length == 0) {
        return;
    }
    NSError *err = nil;
    AVAudioPlayer *player = [[AVAudioPlayer alloc] initWithData:wav error:&err];
    if (!player || err) {
        CPVNAppendLog([NSString stringWithFormat:@"chime error code=%ld", (long)(err ? err.code : -1)]);
        return;
    }
    self.audioPlayer = player;
    [player prepareToPlay];
    [player play];
}

- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer didFinishSpeechUtterance:(AVSpeechUtterance *)utterance {
    (void)synthesizer;
    dispatch_semaphore_t sem = nil;
    @synchronized (self) {
        if (self.ttsActiveUtterance == utterance && self.ttsDoneSem != nil) {
            sem = self.ttsDoneSem;
            self.ttsDoneSem = nil;
            self.ttsActiveUtterance = nil;
        }
    }
    if (sem) {
        dispatch_semaphore_signal(sem);
    }
}

- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer didCancelSpeechUtterance:(AVSpeechUtterance *)utterance {
    (void)synthesizer;
    dispatch_semaphore_t sem = nil;
    @synchronized (self) {
        if (self.ttsActiveUtterance == utterance && self.ttsDoneSem != nil) {
            sem = self.ttsDoneSem;
            self.ttsDoneSem = nil;
            self.ttsActiveUtterance = nil;
        }
    }
    if (sem) {
        dispatch_semaphore_signal(sem);
    }
}

- (void)speakVietnameseAndWait:(NSString *)text config:(const CPVNConfig *)cfg maxWaitSec:(double)maxSec {
    if (!cfg || !cfg->ttsConfirmation || !text || text.length == 0) {
        return;
    }
    NSArray<AVSpeechSynthesisVoice *> *viVoices = CPVNVietnameseVoices();
    if (viVoices.count == 0) {
        return;
    }
    if (!self.synthesizer) {
        self.synthesizer = [[AVSpeechSynthesizer alloc] init];
    }
    self.synthesizer.delegate = self;
    if (self.synthesizer.isSpeaking) {
        [self.synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
    }
    AVSpeechUtterance *utt = [AVSpeechUtterance speechUtteranceWithString:text];
    utt.voice = viVoices.firstObject;
    utt.rate = AVSpeechUtteranceDefaultSpeechRate;

    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    @synchronized (self) {
        self.ttsDoneSem = sem;
        self.ttsActiveUtterance = utt;
    }
    [self.synthesizer speakUtterance:utt];

    double waitSec = (maxSec > 0.0) ? maxSec : 2.2;
    long waitRc = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(waitSec * (double)NSEC_PER_SEC)));
    @synchronized (self) {
        if (self.ttsDoneSem == sem) {
            self.ttsDoneSem = nil;
            self.ttsActiveUtterance = nil;
        }
    }
    if (waitRc != 0 && self.synthesizer.isSpeaking) {
        [self.synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
        CPVNAppendLog([NSString stringWithFormat:@"tts_timeout max_wait=%.2f", waitSec]);
    }
}

- (void)signalPromptPlayerDone:(AVAudioPlayer *)player {
    dispatch_semaphore_t sem = nil;
    @synchronized (self) {
        if (self.activePromptPlayer == player && self.playerDoneSem != nil) {
            sem = self.playerDoneSem;
            self.playerDoneSem = nil;
            self.activePromptPlayer = nil;
        }
    }
    if (sem) {
        dispatch_semaphore_signal(sem);
    }
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    (void)flag;
    [self signalPromptPlayerDone:player];
}

- (void)audioPlayerDecodeErrorDidOccur:(AVAudioPlayer *)player error:(NSError *)error {
    (void)error;
    [self signalPromptPlayerDone:player];
}

- (BOOL)playBundledVoiceKey:(NSString *)voiceKey maxWaitSec:(double)maxSec {
    if (!voiceKey || voiceKey.length == 0) {
        return NO;
    }
    NSString *filename = [voiceKey stringByAppendingString:@".m4a"];
    NSString *fullPath = [CPVNVoicePromptsDir stringByAppendingPathComponent:filename];
    if (![[NSFileManager defaultManager] isReadableFileAtPath:fullPath]) {
        return NO;
    }
    NSURL *fileURL = [NSURL fileURLWithPath:fullPath];
    if (!fileURL) {
        return NO;
    }

    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block AVAudioPlayer *player = nil;
    __block BOOL started = NO;
    __block double clipDuration = 0.0;

    __weak typeof(self) weakSelf = self;
    void (^startBlock)(void) = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        NSError *err = nil;
        AVAudioPlayer *p = [[AVAudioPlayer alloc] initWithContentsOfURL:fileURL error:&err];
        if (!p || err) {
            CPVNAppendLog([NSString stringWithFormat:@"voice_clip_err key=%@ code=%ld", voiceKey, (long)(err ? err.code : -1)]);
            return;
        }
        p.delegate = strongSelf;
        p.volume = 1.0f;
        clipDuration = p.duration;
        @synchronized (strongSelf) {
            strongSelf.activePromptPlayer = p;
            strongSelf.playerDoneSem = sem;
        }
        [p prepareToPlay];
        if ([p play]) {
            player = p;
            started = YES;
        } else {
            @synchronized (strongSelf) {
                if (strongSelf.activePromptPlayer == p) {
                    strongSelf.activePromptPlayer = nil;
                    strongSelf.playerDoneSem = nil;
                }
            }
        }
    };

    if ([NSThread isMainThread]) {
        startBlock();
    } else {
        dispatch_sync(dispatch_get_main_queue(), startBlock);
    }

    if (!started || !player) {
        return NO;
    }

    double waitSec = (maxSec > 0.0) ? maxSec : 3.5;
    if (clipDuration > 0.0) {
        double bounded = clipDuration + 1.40;
        if (bounded < 2.0) bounded = 2.0;
        if (bounded > 4.5) bounded = 4.5;
        waitSec = bounded;
    } else {
        if (waitSec < 2.0) waitSec = 2.0;
        if (waitSec > 4.5) waitSec = 4.5;
    }
    long waitRc = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(waitSec * (double)NSEC_PER_SEC)));
    AVAudioPlayer *toStop = nil;
    @synchronized (self) {
        if (self.playerDoneSem == sem) {
            self.playerDoneSem = nil;
            toStop = self.activePromptPlayer;
            self.activePromptPlayer = nil;
        }
    }
    if (waitRc != 0 && toStop) {
        dispatch_async(dispatch_get_main_queue(), ^{
            @try {
                [toStop stop];
            } @catch (NSException *ex) { (void)ex; }
        });
        CPVNAppendLog([NSString stringWithFormat:@"voice_clip_timeout key=%@ max_wait=%.2f", voiceKey, waitSec]);
    }
    return YES;
}

- (void)playVoiceConfirmationKey:(nullable NSString *)voiceKey
                    fallbackText:(nullable NSString *)fallbackText
                          config:(const CPVNConfig *)cfg
                      maxWaitSec:(double)maxSec {
    if (!cfg || !cfg->ttsConfirmation) {
        return;
    }
    NSString *mode = [NSString stringWithUTF8String:cfg->voicePromptMode] ?: @"bundled_first";
    if ([mode isEqualToString:@"off"]) {
        return;
    }
    double bound = (maxSec > 0.0) ? maxSec : 2.8;
    if ([mode isEqualToString:@"bundled_only"]) {
        (void)[self playBundledVoiceKey:voiceKey maxWaitSec:bound];
        return;
    }
    if ([mode isEqualToString:@"system_only"]) {
        if (fallbackText.length > 0) {
            [self speakVietnameseAndWait:fallbackText config:cfg maxWaitSec:bound];
        }
        return;
    }
    if ([mode isEqualToString:@"system_first"]) {
        if (CPVNVietnameseVoices().count > 0 && fallbackText.length > 0) {
            [self speakVietnameseAndWait:fallbackText config:cfg maxWaitSec:bound];
            return;
        }
        (void)[self playBundledVoiceKey:voiceKey maxWaitSec:bound];
        return;
    }
    /* Default: bundled_first */
    if (voiceKey.length > 0 && [self playBundledVoiceKey:voiceKey maxWaitSec:bound]) {
        return;
    }
    if (fallbackText.length > 0) {
        [self speakVietnameseAndWait:fallbackText config:cfg maxWaitSec:bound];
    }
}

static NSString *CPVNFoldLower(NSString *input) {
    if (!input || input.length == 0) {
        return @"";
    }
    NSString *f = [input stringByFoldingWithOptions:(NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch)
                                             locale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]];
    f = [f stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
    f = [f stringByReplacingOccurrencesOfString:@"Đ" withString:@"d"];
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSArray<NSString *> *parts = [[f lowercaseString] componentsSeparatedByCharactersInSet:ws];
    NSMutableArray<NSString *> *clean = [NSMutableArray array];
    for (NSString *p in parts) {
        if (p.length > 0) [clean addObject:p];
    }
    return [clean componentsJoinedByString:@" "] ?: @"";
}

static NSString *CPVNApplySTTReplacements(NSString *utterance,
                                          NSDictionary<NSString *, NSString *> *map,
                                          BOOL *outApplied) {
    if (outApplied) *outApplied = NO;
    if (!utterance || utterance.length == 0 || !map || map.count == 0) {
        return utterance;
    }
    NSArray<NSString *> *keys = [[map allKeys] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        if (a.length != b.length) return (a.length > b.length) ? NSOrderedAscending : NSOrderedDescending;
        return [a compare:b];
    }];
    NSMutableString *work = [utterance mutableCopy];
    NSCharacterSet *wordChars = [NSCharacterSet alphanumericCharacterSet];
    BOOL applied = NO;
    for (NSString *key in keys) {
        NSString *val = map[key];
        if (!val || key.length == 0) continue;
        NSUInteger searchLoc = 0;
        while (searchLoc < work.length) {
            NSRange r = [work rangeOfString:key
                                    options:NSCaseInsensitiveSearch
                                      range:NSMakeRange(searchLoc, work.length - searchLoc)
                                     locale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]];
            if (r.location == NSNotFound) break;
            BOOL leftOk = YES;
            BOOL rightOk = YES;
            if (r.location > 0) {
                unichar c = [work characterAtIndex:r.location - 1];
                if ([wordChars characterIsMember:c]) leftOk = NO;
            }
            NSUInteger endPos = r.location + r.length;
            if (endPos < work.length) {
                unichar c = [work characterAtIndex:endPos];
                if ([wordChars characterIsMember:c]) rightOk = NO;
            }
            if (leftOk && rightOk) {
                [work replaceCharactersInRange:r withString:val];
                applied = YES;
                searchLoc = r.location + val.length;
            } else {
                searchLoc = r.location + 1;
            }
        }
    }
    if (outApplied) *outApplied = applied;
    return [work copy];
}

static NSString *CPVNResolveAppBundle(NSString *canonicalKey,
                                      NSDictionary<NSString *, NSString *> *appAliases,
                                      BOOL *outAliasApplied) {
    if (outAliasApplied) *outAliasApplied = NO;
    if (!canonicalKey || canonicalKey.length == 0) {
        return nil;
    }
    NSString *folded = CPVNFoldLower(canonicalKey);
    if (appAliases && appAliases.count > 0) {
        NSString *overrideBid = appAliases[folded];
        if (overrideBid.length > 0) {
            if (outAliasApplied) *outAliasApplied = YES;
            return overrideBid;
        }
    }
    static NSDictionary<NSString *, NSString *> *kDefaults = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        kDefaults = @{
            @"vietmap": @"vn.vietmap.live",
            @"google_maps": @"com.google.Maps",
            @"youtube_music": @"__carbridge_ytm__",
            @"youtube": @"__carbridge_yt__",
            @"spotify": @"com.spotify.client",
            @"settings": @"com.apple.CarPlaySettings",
            @"weather": @"com.apple.weather",
            @"calendar": @"com.apple.mobilecal",
            @"carbridge": @"com.leftyfl1p.carbridge13",
            @"tpms": @"__auto_tpms__"
        };
    });
    return kDefaults[folded];
}

static void CPVNBuildVietnameseTimeInfo(NSString **outTitle, NSString **outSubtitle, NSString **outSpeakText) {
    NSCalendar *cal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    cal.timeZone = [NSTimeZone localTimeZone];
    NSDateComponents *c = [cal components:(NSCalendarUnitHour | NSCalendarUnitMinute) fromDate:[NSDate date]];
    NSInteger hh = c.hour;
    NSInteger mm = c.minute;
    NSString *title = [NSString stringWithFormat:@"Bây giờ là %02ld:%02ld", (long)hh, (long)mm];
    NSString *speak = (mm == 0)
        ? [NSString stringWithFormat:@"Bây giờ là %ld giờ", (long)hh]
        : [NSString stringWithFormat:@"Bây giờ là %ld giờ %ld phút", (long)hh, (long)mm];
    if (outTitle) *outTitle = title;
    if (outSubtitle) *outSubtitle = @"";
    if (outSpeakText) *outSpeakText = speak;
}

static void CPVNBuildVietnameseDateInfo(NSString **outTitle, NSString **outSubtitle, NSString **outSpeakText) {
    static NSArray<NSString *> *kWeekdays = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        kWeekdays = @[@"Chủ Nhật", @"Thứ Hai", @"Thứ Ba", @"Thứ Tư", @"Thứ Năm", @"Thứ Sáu", @"Thứ Bảy"];
    });
    NSCalendar *cal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    cal.timeZone = [NSTimeZone localTimeZone];
    NSDateComponents *c = [cal components:(NSCalendarUnitWeekday | NSCalendarUnitDay | NSCalendarUnitMonth | NSCalendarUnitYear)
                                 fromDate:[NSDate date]];
    NSInteger wIdx = (c.weekday >= 1 && c.weekday <= 7) ? (c.weekday - 1) : 0;
    NSString *wName = kWeekdays[(NSUInteger)wIdx];
    NSString *title = [NSString stringWithFormat:@"%@, %02ld/%02ld/%04ld", wName, (long)c.day, (long)c.month, (long)c.year];
    NSString *speak = [NSString stringWithFormat:@"Hôm nay là %@, ngày %ld tháng %ld năm %ld", wName, (long)c.day, (long)c.month, (long)c.year];
    if (outTitle) *outTitle = title;
    if (outSubtitle) *outSubtitle = @"";
    if (outSpeakText) *outSpeakText = speak;
}

static void CPVNIntentHudAndVoice(NSString *intentName, NSString **outHudTitle, NSString **outVoiceKey, NSString **outSpeakText) {
    NSString *hudTitle = @"Đã xong";
    NSString *voiceKey = nil;
    NSString *speakText = nil;
    if ([intentName isEqualToString:@"NAVIGATE"]) {
        hudTitle = @"Đang chỉ đường";
        voiceKey = @"nav_start";
        speakText = @"Đang mở chỉ đường";
    } else if ([intentName isEqualToString:@"PLAY_YTMUSIC"] || [intentName isEqualToString:@"PLAY_YOUTUBE"]) {
        hudTitle = @"Đang mở nhạc";
        voiceKey = @"music_start";
        speakText = @"Đang mở nhạc";
    } else if ([intentName isEqualToString:@"NAV_STOP"]) {
        hudTitle = @"Đã dừng dẫn đường";
        voiceKey = @"nav_stop";
        speakText = @"Đã dừng dẫn đường";
    } else if ([intentName isEqualToString:@"MEDIA_PAUSE"]) {
        hudTitle = @"Đã tạm dừng";
        voiceKey = @"media_pause";
        speakText = @"Đã tạm dừng";
    } else if ([intentName isEqualToString:@"MEDIA_PLAY"]) {
        hudTitle = @"Tiếp tục phát";
        voiceKey = @"media_play";
        speakText = @"Tiếp tục phát";
    } else if ([intentName isEqualToString:@"MEDIA_NEXT"]) {
        hudTitle = @"Bài tiếp theo";
        voiceKey = @"media_next";
        speakText = @"Chuyển bài tiếp theo";
    } else if ([intentName isEqualToString:@"MEDIA_PREV"]) {
        hudTitle = @"Bài trước";
        voiceKey = @"media_prev";
        speakText = @"Quay lại bài trước";
    } else if ([intentName isEqualToString:@"OPEN_APP"]) {
        hudTitle = @"Đang mở ứng dụng";
        voiceKey = @"open_app";
        speakText = @"Đang mở ứng dụng";
    } else if ([intentName isEqualToString:@"GO_HOME"]) {
        hudTitle = @"Về màn hình chính";
        voiceKey = @"go_home";
        speakText = @"Về màn hình chính";
    } else if ([intentName isEqualToString:@"VOLUME_UP"]) {
        hudTitle = @"Tăng âm lượng";
        voiceKey = @"volume_up";
        speakText = @"Đã tăng âm lượng";
    } else if ([intentName isEqualToString:@"VOLUME_DOWN"]) {
        hudTitle = @"Giảm âm lượng";
        voiceKey = @"volume_down";
        speakText = @"Đã giảm âm lượng";
    } else if ([intentName isEqualToString:@"VOLUME_MUTE"]) {
        hudTitle = @"Đã tắt tiếng";
        voiceKey = @"volume_mute";
        speakText = @"Đã tắt tiếng";
    } else if ([intentName isEqualToString:@"VOLUME_UNMUTE"]) {
        hudTitle = @"Đã bật tiếng";
        voiceKey = @"volume_unmute";
        speakText = @"Đã bật tiếng";
    } else if ([intentName isEqualToString:@"VOLUME_SET"]) {
        hudTitle = @"Chỉnh âm lượng";
        voiceKey = @"volume_set";
        speakText = @"Đã chỉnh âm lượng";
    } else if ([intentName isEqualToString:@"QUERY_TIME"]) {
        hudTitle = @"Giờ hiện tại";
        voiceKey = nil;
        speakText = nil;
    } else if ([intentName isEqualToString:@"QUERY_DATE"]) {
        hudTitle = @"Ngày hôm nay";
        voiceKey = nil;
        speakText = nil;
    }
    if (outHudTitle) *outHudTitle = hudTitle;
    if (outVoiceKey) *outVoiceKey = voiceKey;
    if (outSpeakText) *outSpeakText = speakText;
}

static void CPVNErrorHudAndVoice(NSString *reason, NSString **outHudTitle, NSString **outVoiceKey, NSString **outSpeakText) {
    NSString *r = reason ?: @"";
    NSString *hudTitle = @"Chưa hiểu lệnh";
    NSString *voiceKey = @"unknown_cmd";
    NSString *speakText = @"Tôi chưa hiểu lệnh này";
    if ([r isEqualToString:@"video_not_found"]) {
        hudTitle = @"Không tìm thấy bài hát";
        voiceKey = @"not_found";
        speakText = @"Không tìm thấy bài hát";
    } else if ([r isEqualToString:@"no_speech"] || [r isEqualToString:@"no_speech_timeout"]) {
        hudTitle = @"Không nghe rõ";
        voiceKey = @"no_speech";
        speakText = @"Tôi chưa nghe rõ";
    } else if ([r isEqualToString:@"audio_format_invalid"] ||
               [r isEqualToString:@"tap_install_failed"] ||
               [r isEqualToString:@"engine_start_failed"] ||
               [r isEqualToString:@"audio_category_failed"] ||
               [r isEqualToString:@"audio_activate_failed"] ||
               [r isEqualToString:@"speech_error"]) {
        hudTitle = @"Lỗi âm thanh";
        voiceKey = @"no_speech";
        speakText = @"Tôi chưa nghe rõ";
    }
    if (outHudTitle) *outHudTitle = hudTitle;
    if (outVoiceKey) *outVoiceKey = voiceKey;
    if (outSpeakText) *outSpeakText = speakText;
}

/* ---- Intent execution (split into prepare vs dispatch for clean audio-session release) ---- */
- (NSMutableDictionary<NSString *, id> *)prepareUtterance:(NSString *)utterance
                                              outIntent:(cpvn_intent_t *)outIntent
                                          outDeferAudio:(BOOL *)outDeferAudio
                                               outQuery:(NSString **)outQuery {
    if (outIntent) *outIntent = CPVN_INTENT_UNKNOWN;
    if (outDeferAudio) *outDeferAudio = NO;
    if (outQuery) *outQuery = @"";

    NSDictionary<NSString *, NSString *> *sttMap = nil;
    NSDictionary<NSString *, NSString *> *placeAliases = nil;
    NSDictionary<NSString *, NSString *> *appAliases = nil;
    CPVNConfig cfg = [self loadConfigWithSTT:&sttMap places:&placeAliases apps:&appAliases];

    BOOL sttReplaced = NO;
    NSString *effectiveUtt = CPVNApplySTTReplacements(utterance, sttMap, &sttReplaced);

    cpvn_command_t cmd;
    memset(&cmd, 0, sizeof(cmd));
    if (!effectiveUtt || cpvn_parse_command(effectiveUtt.UTF8String, &cmd) != 0) {
        return [@{
            @"ok": @NO,
            @"intent": @"UNKNOWN",
            @"query": @"",
            @"alias_applied": @NO,
            @"target": [NSNull null],
            @"stt_replaced": @(sttReplaced),
            @"reason": @"invalid_utterance"
        } mutableCopy];
    }

    if (outIntent) *outIntent = cmd.intent;
    NSString *intentName = [NSString stringWithUTF8String:cpvn_intent_name(cmd.intent)] ?: @"UNKNOWN";
    NSString *query = [NSString stringWithUTF8String:cmd.query] ?: @"";
    if (outQuery) *outQuery = query;
    NSUInteger queryBytes = strlen(cmd.query);
    NSMutableDictionary<NSString *, id> *res = [NSMutableDictionary dictionary];
    res[@"intent"] = intentName;
    res[@"query"] = query;
    res[@"query_bytes"] = @(queryBytes);
    res[@"alias_applied"] = @NO;
    res[@"stt_replaced"] = @(sttReplaced);
    res[@"target"] = [NSNull null];
    res[@"resolved_url"] = [NSNull null];
    res[@"video_id"] = [NSNull null];

    switch (cmd.intent) {
        case CPVN_INTENT_NAVIGATE: {
            NSString *effectiveQuery = query;
            BOOL aliasApplied = NO;
            if (placeAliases && placeAliases.count > 0 && query.length > 0) {
                NSString *folded = CPVNFoldLower(query);
                NSString *mapped = placeAliases[folded];
                if (mapped.length > 0) {
                    effectiveQuery = mapped;
                    aliasApplied = YES;
                }
            }
            res[@"alias_applied"] = @(aliasApplied);
            res[@"query"] = effectiveQuery;
            res[@"query_bytes"] = @([effectiveQuery lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
            if (outQuery) *outQuery = effectiveQuery;
            char urlBuf[2048];
            if (cpvn_build_gmaps_url(effectiveQuery.UTF8String, urlBuf, sizeof(urlBuf)) <= 0) {
                res[@"ok"] = @NO;
                res[@"reason"] = @"gmaps_url_build_failed";
                return res;
            }
            NSString *urlStr = [NSString stringWithUTF8String:urlBuf];
            res[@"resolved_url"] = urlStr ?: [NSNull null];
            res[@"target"] = urlStr ?: [NSNull null];
            res[@"ok"] = @YES;
            return res;
        }

        case CPVN_INTENT_PLAY_YTMUSIC: {
            BOOL isGenreMix = (cpvn_is_genre_mix_query(query.UTF8String) != 0);
            NSUInteger maxCandidates = isGenreMix ? 8u : 1u;
            NSArray<NSString *> *candidates = nil;
            if (isGenreMix) {
                /* Genre/mood/collection queries: search unfiltered first for long mixes/compilations */
                candidates = [self lookupVideoIdsForQuery:query songsOnly:0 maxCount:maxCandidates];
                if (candidates.count == 0) {
                    candidates = [self lookupVideoIdsForQuery:query songsOnly:1 maxCount:maxCandidates];
                }
            } else {
                candidates = [self lookupVideoIdsForQuery:query songsOnly:1 maxCount:maxCandidates];
                if (candidates.count == 0) {
                    candidates = [self lookupVideoIdsForQuery:query songsOnly:0 maxCount:maxCandidates];
                }
            }
            NSUInteger pickedIdx = 0;
            NSString *videoId = isGenreMix
                ? [self pickRotatedVideoIdFromCandidates:candidates queryKey:query outPickedIndex:&pickedIdx]
                : candidates.firstObject;
            res[@"lookup_attempted"] = @YES;
            res[@"lookup_ok"] = @(videoId != nil);
            res[@"genre_mix"] = @(isGenreMix);
            res[@"pool_count"] = @(candidates.count);
            res[@"picked_idx"] = @(pickedIdx);
            res[@"candidates_count"] = @(candidates.count);
            if (!videoId) {
                res[@"ok"] = @NO;
                res[@"reason"] = @"video_not_found";
                return res;
            }
            BOOL hasYtm = CPVNCanOpenSchemeViaWorkspace(@"youtubemusic");
            BOOL hasVndYtm = CPVNCanOpenSchemeViaWorkspace(@"vnd.youtube.music");
            int useVndYtm = (!hasYtm && hasVndYtm) ? 1 : 0;
            char urlBuf[256];
            int buildRc = useVndYtm
                ? cpvn_build_ytm_applink_url(videoId.UTF8String, 1, 0, urlBuf, sizeof(urlBuf))
                : cpvn_build_ytm_watch_url(videoId.UTF8String, urlBuf, sizeof(urlBuf));
            if (buildRc <= 0) {
                res[@"ok"] = @NO;
                res[@"reason"] = @"ytm_url_build_failed";
                return res;
            }
            NSString *schemeStr = useVndYtm ? @"vnd.youtube.music" : @"youtubemusic";
            NSString *urlStr = [NSString stringWithUTF8String:urlBuf];
            CPVNAppendLog([NSString stringWithFormat:@"ytm_resolved video_id=%@ scheme=%@ radio=0 genre_mix=%d pool_count=%lu picked_idx=%lu prefer_ytm=%d",
                           videoId, schemeStr, isGenreMix ? 1 : 0, (unsigned long)candidates.count, (unsigned long)pickedIdx, useVndYtm ? 0 : 1]);
            res[@"video_id"] = videoId;
            res[@"prefer_ytm"] = @(useVndYtm == 0);
            res[@"resolved_url"] = urlStr ?: [NSNull null];
            res[@"ok"] = @YES;
            if (outDeferAudio) *outDeferAudio = YES;
            return res;
        }

        case CPVN_INTENT_PLAY_YOUTUBE: {
            NSString *videoId = [self lookupVideoIdForQuery:query songsOnly:0];
            res[@"lookup_attempted"] = @YES;
            res[@"lookup_ok"] = @(videoId != nil);
            if (!videoId) {
                res[@"ok"] = @NO;
                res[@"reason"] = @"video_not_found";
                return res;
            }
            BOOL hasVndYt = CPVNCanOpenSchemeViaWorkspace(@"vnd.youtube");
            BOOL hasYouTube = CPVNCanOpenSchemeViaWorkspace(@"youtube");
            BOOL hasYtm = CPVNCanOpenSchemeViaWorkspace(@"youtubemusic");
            BOOL hasVndYtm = CPVNCanOpenSchemeViaWorkspace(@"vnd.youtube.music");
            char urlBuf[256];
            int n = -1;
            NSString *schemeStr = @"youtubemusic";
            int radioFlag = 0;
            if (hasVndYt) {
                n = cpvn_build_yt_applink_url(videoId.UTF8String, 1, urlBuf, sizeof(urlBuf));
                schemeStr = @"vnd.youtube";
                radioFlag = 0;
            } else if (hasYouTube) {
                n = cpvn_build_yt_applink_url(videoId.UTF8String, 0, urlBuf, sizeof(urlBuf));
                schemeStr = @"youtube";
                radioFlag = 0;
            } else {
                int useVndYtm = (!hasYtm && hasVndYtm) ? 1 : 0;
                n = cpvn_build_ytm_applink_url(videoId.UTF8String, useVndYtm, 1, urlBuf, sizeof(urlBuf));
                schemeStr = useVndYtm ? @"vnd.youtube.music" : @"youtubemusic";
                radioFlag = 1;
            }
            if (n <= 0) {
                res[@"ok"] = @NO;
                res[@"reason"] = @"yt_url_build_failed";
                return res;
            }
            NSString *urlStr = [NSString stringWithUTF8String:urlBuf];
            CPVNAppendLog([NSString stringWithFormat:@"ytm_resolved video_id=%@ scheme=%@ radio=%d", videoId, schemeStr, radioFlag]);
            res[@"video_id"] = videoId;
            res[@"youtube_installed"] = @(hasVndYt || hasYouTube);
            res[@"resolved_url"] = urlStr ?: [NSNull null];
            res[@"ok"] = @YES;
            if (outDeferAudio) *outDeferAudio = YES;
            return res;
        }

        case CPVN_INTENT_MEDIA_PAUSE:
            res[@"media_command"] = @(kMRPause);
            res[@"ok"] = @YES;
            return res;

        case CPVN_INTENT_MEDIA_PLAY:
            res[@"media_command"] = @(kMRPlay);
            res[@"ok"] = @YES;
            if (outDeferAudio) *outDeferAudio = YES;
            return res;

        case CPVN_INTENT_MEDIA_NEXT:
            res[@"media_command"] = @(kMRNextTrack);
            res[@"ok"] = @YES;
            if (outDeferAudio) *outDeferAudio = YES;
            return res;

        case CPVN_INTENT_MEDIA_PREV:
            res[@"media_command"] = @(kMRPreviousTrack);
            res[@"ok"] = @YES;
            if (outDeferAudio) *outDeferAudio = YES;
            return res;

        case CPVN_INTENT_OPEN_APP: {
            BOOL aliasApplied = NO;
            NSString *targetBundle = CPVNResolveAppBundle(query, appAliases, &aliasApplied);
            if (!targetBundle || targetBundle.length == 0) {
                res[@"ok"] = @NO;
                res[@"reason"] = @"unknown_app";
                return res;
            }
            res[@"alias_applied"] = @(aliasApplied);
            res[@"target"] = targetBundle;
            res[@"ok"] = @YES;
            return res;
        }

        case CPVN_INTENT_GO_HOME:
            res[@"target"] = @"CARDashboard";
            res[@"ok"] = @YES;
            return res;

        case CPVN_INTENT_VOLUME_UP:
        case CPVN_INTENT_VOLUME_DOWN:
        case CPVN_INTENT_VOLUME_MUTE:
        case CPVN_INTENT_VOLUME_UNMUTE: {
            res[@"target"] = @"AVSystemController";
            res[@"volume_step"] = @(cfg.volumeStep);
            res[@"ok"] = @YES;
            if (outDeferAudio) *outDeferAudio = YES;
            return res;
        }

        case CPVN_INTENT_VOLUME_SET: {
            int pct = atoi(cmd.query);
            if (pct < 0) pct = 0;
            if (pct > 100) pct = 100;
            res[@"target"] = @"AVSystemController";
            res[@"volume_percent"] = @(pct);
            res[@"volume_step"] = @(cfg.volumeStep);
            res[@"ok"] = @YES;
            if (outDeferAudio) *outDeferAudio = YES;
            return res;
        }

        case CPVN_INTENT_QUERY_TIME: {
            NSString *title = nil;
            NSString *sub = nil;
            NSString *speak = nil;
            CPVNBuildVietnameseTimeInfo(&title, &sub, &speak);
            res[@"target"] = @"local_clock";
            res[@"hud_title"] = title ?: @"";
            res[@"hud_subtitle"] = sub ?: @"";
            res[@"speak_text"] = speak ?: @"";
            res[@"dynamic_tts"] = @YES;
            res[@"ok"] = @YES;
            return res;
        }

        case CPVN_INTENT_QUERY_DATE: {
            NSString *title = nil;
            NSString *sub = nil;
            NSString *speak = nil;
            CPVNBuildVietnameseDateInfo(&title, &sub, &speak);
            res[@"target"] = @"local_clock";
            res[@"hud_title"] = title ?: @"";
            res[@"hud_subtitle"] = sub ?: @"";
            res[@"speak_text"] = speak ?: @"";
            res[@"dynamic_tts"] = @YES;
            res[@"ok"] = @YES;
            return res;
        }

        case CPVN_INTENT_NAV_STOP:
            res[@"ok"] = @YES;
            res[@"status"] = @"nav_stop_ack";
            return res;

        case CPVN_INTENT_UNKNOWN:
        default:
            res[@"ok"] = @NO;
            res[@"reason"] = @"unknown_intent";
            return res;
    }
}

- (void)dispatchPreparedResult:(NSMutableDictionary<NSString *, id> *)res
                        intent:(cpvn_intent_t)intent {
    if (!res || ![res[@"ok"] boolValue]) {
        return;
    }
    switch (intent) {
        case CPVN_INTENT_NAVIGATE:
        case CPVN_INTENT_PLAY_YTMUSIC:
        case CPVN_INTENT_PLAY_YOUTUBE: {
            id rawUrl = res[@"resolved_url"];
            NSString *urlStr = [rawUrl isKindOfClass:[NSString class]] ? (NSString *)rawUrl : nil;
            if (!urlStr || urlStr.length == 0) {
                res[@"ok"] = @NO;
                res[@"reason"] = @"missing_url";
                return;
            }
            NSString *videoId = [res[@"video_id"] isKindOfClass:[NSString class]] ? (NSString *)res[@"video_id"] : nil;
            NSDictionary *disp = [self dispatchURLString:urlStr videoID:videoId];
            BOOL dispOk = [disp[@"ok"] boolValue];
            res[@"ok"] = @(dispOk);
            res[@"dispatch"] = disp ?: @{};
            if (!dispOk) {
                res[@"reason"] = [disp[@"reason"] isKindOfClass:[NSString class]] ? disp[@"reason"] : @"dispatch_failed";
            } else if (intent == CPVN_INTENT_NAVIGATE) {
                NSString *dispMethod = [disp[@"method"] isKindOfClass:[NSString class]] ? (NSString *)disp[@"method"] : @"";
                if ([dispMethod isEqualToString:@"carplay_dashboard"]) {
                    CPVNConfig navCfg = [self loadConfig];
                    if (navCfg.keepSplitDashboard && navCfg.navReturnToSplitDashboard) {
                        [self scheduleSplitDashboardReturnAfterNavWithDelay:navCfg.splitDashboardNavDelaySec];
                    }
                }
            }
            return;
        }

        case CPVN_INTENT_MEDIA_PAUSE:
        case CPVN_INTENT_MEDIA_PLAY:
        case CPVN_INTENT_MEDIA_NEXT:
        case CPVN_INTENT_MEDIA_PREV: {
            uint32_t cmdId = [res[@"media_command"] unsignedIntValue];
            BOOL sent = [self sendMediaCommand:cmdId];
            res[@"ok"] = @(sent);
            if (!sent) {
                res[@"reason"] = @"media_command_failed";
            }
            return;
        }

        case CPVN_INTENT_OPEN_APP: {
            NSString *targetBundle = [res[@"target"] isKindOfClass:[NSString class]] ? (NSString *)res[@"target"] : nil;
            if (!targetBundle || targetBundle.length == 0) {
                res[@"ok"] = @NO;
                res[@"reason"] = @"missing_target";
                return;
            }
            NSDictionary *disp = [self requestCarPlayOpenApp:targetBundle];
            BOOL dispOk = [disp[@"ok"] boolValue];
            if (!dispOk && [self openAppViaWorkspaceFallback:targetBundle]) {
                dispOk = YES;
                disp = @{ @"ok": @YES, @"via": @"workspace_fallback", @"reason": @"launched" };
            }
            res[@"ok"] = @(dispOk);
            res[@"dispatch"] = disp ?: @{};
            if (!dispOk) {
                res[@"reason"] = [disp[@"reason"] isKindOfClass:[NSString class]] ? disp[@"reason"] : @"open_app_failed";
            }
            return;
        }

        case CPVN_INTENT_GO_HOME: {
            NSDictionary *disp = [self requestCarPlayGoHome];
            BOOL dispOk = [disp[@"ok"] boolValue];
            res[@"ok"] = @(dispOk);
            res[@"dispatch"] = disp ?: @{};
            if (!dispOk) {
                res[@"reason"] = [disp[@"reason"] isKindOfClass:[NSString class]] ? disp[@"reason"] : @"go_home_failed";
            }
            return;
        }

        case CPVN_INTENT_VOLUME_UP:
        case CPVN_INTENT_VOLUME_DOWN:
        case CPVN_INTENT_VOLUME_MUTE:
        case CPVN_INTENT_VOLUME_UNMUTE:
        case CPVN_INTENT_VOLUME_SET: {
            int pct = [res[@"volume_percent"] respondsToSelector:@selector(intValue)] ? [res[@"volume_percent"] intValue] : 0;
            double step = [res[@"volume_step"] respondsToSelector:@selector(doubleValue)] ? [res[@"volume_step"] doubleValue] : 0.15;
            NSDictionary *volRes = [self applyVolumeIntent:intent percent:pct step:step];
            BOOL volOk = [volRes[@"ok"] boolValue];
            res[@"ok"] = @(volOk);
            res[@"dispatch"] = volRes ?: @{};
            if (!volOk) {
                res[@"reason"] = [volRes[@"reason"] isKindOfClass:[NSString class]] ? volRes[@"reason"] : @"volume_failed";
            }
            return;
        }

        case CPVN_INTENT_QUERY_TIME:
        case CPVN_INTENT_QUERY_DATE:
        case CPVN_INTENT_NAV_STOP:
        case CPVN_INTENT_UNKNOWN:
        default:
            return;
    }
}

- (NSDictionary<NSString *, id> *)executeUtterance:(NSString *)utterance dryRun:(BOOL)dryRun {
    cpvn_intent_t intent = CPVN_INTENT_UNKNOWN;
    NSMutableDictionary<NSString *, id> *res = [self prepareUtterance:utterance
                                                            outIntent:&intent
                                                        outDeferAudio:NULL
                                                             outQuery:NULL];
    res[@"dry_run"] = @(dryRun);
    if (!dryRun && [res[@"ok"] boolValue]) {
        [self dispatchPreparedResult:res intent:intent];
    }
    return res;
}

/* ---- Timers & mandatory teardown (called strictly on self.workQueue) ---- */
- (void)cancelTimersLocked {
    if (self.noSpeechTimer) {
        dispatch_source_cancel(self.noSpeechTimer);
        self.noSpeechTimer = nil;
    }
    if (self.silenceTimer) {
        dispatch_source_cancel(self.silenceTimer);
        self.silenceTimer = nil;
    }
    if (self.hardMaxTimer) {
        dispatch_source_cancel(self.hardMaxTimer);
        self.hardMaxTimer = nil;
    }
}

- (void)stopCaptureLockedCancelTask:(BOOL)cancelTask {
    [self cancelTimersLocked];

    if (self.audioPlayer) {
        @try {
            [self.audioPlayer stop];
        } @catch (NSException *ex) { (void)ex; }
        self.audioPlayer = nil;
    }

    if (cancelTask) {
        AVAudioPlayer *promptPlayer = nil;
        dispatch_semaphore_t promptSem = nil;
        @synchronized (self) {
            promptPlayer = self.activePromptPlayer;
            promptSem = self.playerDoneSem;
            self.activePromptPlayer = nil;
            self.playerDoneSem = nil;
        }
        if (promptPlayer) {
            @try {
                [promptPlayer stop];
            } @catch (NSException *ex) { (void)ex; }
        }
        if (promptSem) {
            dispatch_semaphore_signal(promptSem);
        }
    }

    if (cancelTask && self.synthesizer) {
        @try {
            if (self.synthesizer.isSpeaking) {
                [self.synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
            }
        } @catch (NSException *ex) { (void)ex; }
    }

    if (self.audioEngine) {
        @try {
            if (self.audioEngine.isRunning) {
                [self.audioEngine stop];
            }
        } @catch (NSException *ex) { (void)ex; }
        if (self.tapInstalled) {
            @try {
                [self.audioEngine.inputNode removeTapOnBus:0];
            } @catch (NSException *ex) { (void)ex; }
            self.tapInstalled = NO;
        }
        @try {
            [self.audioEngine reset];
        } @catch (NSException *ex) { (void)ex; }
    }

    if (self.recognitionRequest) {
        @try {
            [self.recognitionRequest endAudio];
        } @catch (NSException *ex) { (void)ex; }
    }

    if (self.recognitionTask) {
        @try {
            if (cancelTask) {
                [self.recognitionTask cancel];
            } else {
                [self.recognitionTask finish];
            }
        } @catch (NSException *ex) { (void)ex; }
    }

    self.recognitionTask = nil;
    self.recognitionRequest = nil;
    self.audioEngine = nil;
    self.speechRecognizer = nil;
}

- (void)deactivateAudioSessionLocked {
    [self deactivateAudioSessionLockedNotifyOthers:YES];
}

- (void)deactivateAudioSessionLockedNotifyOthers:(BOOL)notifyOthers {
    if (self.audioPlayer) {
        @try {
            [self.audioPlayer stop];
        } @catch (NSException *ex) { (void)ex; }
        self.audioPlayer = nil;
    }
    {
        AVAudioPlayer *promptPlayer = nil;
        dispatch_semaphore_t promptSem = nil;
        @synchronized (self) {
            promptPlayer = self.activePromptPlayer;
            promptSem = self.playerDoneSem;
            self.activePromptPlayer = nil;
            self.playerDoneSem = nil;
        }
        if (promptPlayer) {
            @try {
                [promptPlayer stop];
            } @catch (NSException *ex) { (void)ex; }
        }
        if (promptSem) {
            dispatch_semaphore_signal(promptSem);
        }
    }
    if (self.synthesizer && self.synthesizer.isSpeaking) {
        @try {
            [self.synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
        } @catch (NSException *ex) { (void)ex; }
    }
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *err = nil;
    [session setCategory:AVAudioSessionCategoryPlayback
             withOptions:AVAudioSessionCategoryOptionMixWithOthers
                   error:&err];
    if (err) {
        CPVNAppendLog([NSString stringWithFormat:@"audio_restore_cat_err code=%ld", (long)err.code]);
    }
    err = nil;
    AVAudioSessionSetActiveOptions deactOpts = notifyOthers ? AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation : 0;
    [session setActive:NO
           withOptions:deactOpts
                 error:&err];
    if (err && err.code == 560030580 /* AVAudioSessionErrorCodeIsBusy */) {
        usleep(150000);
        err = nil;
        BOOL retryOk = [session setActive:NO
                              withOptions:deactOpts
                                    error:&err];
        if (retryOk && !err) {
            CPVNAppendLog(@"audio_deactivate_retry ok=1");
        }
    }
    if (err) {
        CPVNAppendLog([NSString stringWithFormat:@"audio_deactivate_err code=%ld", (long)err.code]);
    }
}

- (void)teardownLockedCancelTask:(BOOL)cancelTask {
    [self stopCaptureLockedCancelTask:cancelTask];
    [self deactivateAudioSessionLocked];
    self.bestTranscript = nil;
    self.listeningStartedMono = 0.0;
    self.sessionFinishing = NO;
    self.state = CPVNVoiceStateIdle;
}

- (void)finishSessionLockedSeq:(uint64_t)seq
                    transcript:(nullable NSString *)transcript
                        reason:(NSString *)reason
                    cancelTask:(BOOL)cancelTask {
    if (seq != self.sessionSeq || self.sessionFinishing || self.state == CPVNVoiceStateIdle) {
        return;
    }
    self.sessionFinishing = YES;
    self.state = CPVNVoiceStateProcessing;
    self.listeningStartedMono = 0.0;
    CPVNConfig cfg = [self loadConfig];

    NSString *finalText = transcript ? [transcript copy] : @"";
    NSUInteger transcriptBytes = [finalText lengthOfBytesUsingEncoding:NSUTF8StringEncoding];

    /* Stop microphone & recognition immediately before chimes / network / dispatch */
    [self stopCaptureLockedCancelTask:cancelTask];
    self.bestTranscript = nil;

    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *pbErr = nil;
    if (![session setCategory:AVAudioSessionCategoryPlayback
                  withOptions:AVAudioSessionCategoryOptionDuckOthers
                        error:&pbErr]) {
        CPVNAppendLog([NSString stringWithFormat:@"audio_playback_cat_err code=%ld", (long)(pbErr ? pbErr.code : -1)]);
    }

    if (finalText.length == 0) {
        long latencyMs = (long)llround((CPVNMonotonicSeconds() - self.sessionStartMono) * 1000.0);
        NSString *errTitle = nil;
        NSString *errVoiceKey = nil;
        NSString *errSpeak = nil;
        CPVNErrorHudAndVoice(reason ?: @"no_speech", &errTitle, &errVoiceKey, &errSpeak);
        [self emitHudPhase:@"error" title:errTitle subtitle:@"" intent:@"NONE" level:0.0 autoHideMs:2200 force:NO];
        CPVNAppendLog([NSString stringWithFormat:@"session_end status=%@ intent=NONE bytes=0 latency_ms=%ld", reason ?: @"no_speech", latencyMs]);
        [self playChimeFreq1:440.0 freq2:330.0 duration:0.20];
        usleep(220000);
        if (self.audioPlayer) {
            [self.audioPlayer stop];
            self.audioPlayer = nil;
        }
        [self playVoiceConfirmationKey:errVoiceKey fallbackText:errSpeak config:&cfg maxWaitSec:2.8];
        [self deactivateAudioSessionLocked];
        self.sessionFinishing = NO;
        self.state = CPVNVoiceStateIdle;
        [self writeStateJSONWithStatus:reason ?: @"no_speech"
                                intent:@"NONE"
                       transcriptBytes:0
                             latencyMs:latencyMs
                                detail:@""];
        return;
    }

    [self emitHudPhase:@"processing" title:@"Đang xử lý..." subtitle:finalText intent:@"" level:0.0 autoHideMs:0 force:NO];

    cpvn_intent_t parsedIntent = CPVN_INTENT_UNKNOWN;
    BOOL deferDispatchForAudio = NO;
    NSString *querySub = @"";
    NSMutableDictionary<NSString *, id> *execRes = [self prepareUtterance:finalText
                                                                outIntent:&parsedIntent
                                                            outDeferAudio:&deferDispatchForAudio
                                                                 outQuery:&querySub];
    BOOL prepOk = [execRes[@"ok"] boolValue];
    NSString *intentName = execRes[@"intent"] ?: @"UNKNOWN";
    if (querySub.length == 0 && (!prepOk || [intentName isEqualToString:@"NAVIGATE"] || [intentName isEqualToString:@"PLAY_YTMUSIC"] || [intentName isEqualToString:@"PLAY_YOUTUBE"])) {
        querySub = finalText;
    }

    BOOL ok = prepOk;
    if (prepOk && deferDispatchForAudio) {
        /* Music & playback commands: emit HUD + chime + voice confirmation FIRST,
         * then completely release CarPlay AVAudioSession BEFORE dispatching URL/media command
         * so YouTube Music playback start is never interrupted by the daemon's own prompt. */
        NSString *hudTitle = nil;
        NSString *voiceKey = nil;
        NSString *speakText = nil;
        CPVNIntentHudAndVoice(intentName, &hudTitle, &voiceKey, &speakText);
        [self emitHudPhase:@"result" title:hudTitle subtitle:querySub intent:intentName level:0.0 autoHideMs:2000 force:NO];
        [self playChimeFreq1:1046.0 freq2:1318.0 duration:0.16];
        usleep(180000);
        if (self.audioPlayer) {
            [self.audioPlayer stop];
            self.audioPlayer = nil;
        }
        [self playVoiceConfirmationKey:voiceKey fallbackText:speakText config:&cfg maxWaitSec:2.8];
        BOOL switchingTrack = (parsedIntent == CPVN_INTENT_PLAY_YTMUSIC || parsedIntent == CPVN_INTENT_PLAY_YOUTUBE);
        [self deactivateAudioSessionLockedNotifyOthers:!switchingTrack];
        usleep(80000);
        [self dispatchPreparedResult:execRes intent:parsedIntent];
        ok = [execRes[@"ok"] boolValue];
        if (!ok) {
            if (switchingTrack) {
                [self deactivateAudioSessionLockedNotifyOthers:YES];
            }
            NSString *errReason = [execRes[@"reason"] isKindOfClass:[NSString class]] ? (NSString *)execRes[@"reason"] : @"exec_failed";
            NSString *errTitle = nil;
            NSString *errVoiceKey = nil;
            NSString *errSpeak = nil;
            CPVNErrorHudAndVoice(errReason, &errTitle, &errVoiceKey, &errSpeak);
            [self emitHudPhase:@"error" title:errTitle subtitle:querySub intent:intentName level:0.0 autoHideMs:2200 force:NO];
        }
    } else {
        if (prepOk) {
            [self dispatchPreparedResult:execRes intent:parsedIntent];
            ok = [execRes[@"ok"] boolValue];
        }
        if (ok) {
            NSString *hudTitle = nil;
            NSString *voiceKey = nil;
            NSString *speakText = nil;
            CPVNIntentHudAndVoice(intentName, &hudTitle, &voiceKey, &speakText);
            NSString *dynTitle = [execRes[@"hud_title"] isKindOfClass:[NSString class]] ? (NSString *)execRes[@"hud_title"] : nil;
            NSString *dynSub = [execRes[@"hud_subtitle"] isKindOfClass:[NSString class]] ? (NSString *)execRes[@"hud_subtitle"] : nil;
            NSString *dynSpeak = [execRes[@"speak_text"] isKindOfClass:[NSString class]] ? (NSString *)execRes[@"speak_text"] : nil;
            BOOL isDynTTS = [execRes[@"dynamic_tts"] boolValue];
            if (dynTitle.length > 0) hudTitle = dynTitle;
            if (dynSub) querySub = dynSub;
            if (dynSpeak.length > 0) speakText = dynSpeak;
            [self emitHudPhase:@"result" title:hudTitle subtitle:querySub intent:intentName level:0.0 autoHideMs:(isDynTTS ? 3500 : 2000) force:NO];
            [self playChimeFreq1:1046.0 freq2:1318.0 duration:0.16];
            usleep(180000);
            if (self.audioPlayer) {
                [self.audioPlayer stop];
                self.audioPlayer = nil;
            }
            if (isDynTTS && speakText.length > 0) {
                NSString *mode = [NSString stringWithUTF8String:cfg.voicePromptMode] ?: @"bundled_first";
                if (cfg.ttsConfirmation && ![mode isEqualToString:@"off"]) {
                    [self speakVietnameseAndWait:speakText config:&cfg maxWaitSec:4.0];
                }
            } else {
                [self playVoiceConfirmationKey:voiceKey fallbackText:speakText config:&cfg maxWaitSec:2.8];
            }
        } else {
            NSString *errReason = [execRes[@"reason"] isKindOfClass:[NSString class]] ? (NSString *)execRes[@"reason"] : @"exec_failed";
            NSString *errTitle = nil;
            NSString *errVoiceKey = nil;
            NSString *errSpeak = nil;
            CPVNErrorHudAndVoice(errReason, &errTitle, &errVoiceKey, &errSpeak);
            [self emitHudPhase:@"error" title:errTitle subtitle:querySub intent:intentName level:0.0 autoHideMs:2200 force:NO];
            [self playChimeFreq1:440.0 freq2:330.0 duration:0.20];
            usleep(220000);
            if (self.audioPlayer) {
                [self.audioPlayer stop];
                self.audioPlayer = nil;
            }
            if ([errReason isEqualToString:@"unknown_intent"] ||
                [errReason isEqualToString:@"invalid_utterance"] ||
                [errReason isEqualToString:@"video_not_found"]) {
                [self playVoiceConfirmationKey:errVoiceKey fallbackText:errSpeak config:&cfg maxWaitSec:2.8];
            }
        }
        [self deactivateAudioSessionLocked];
    }
    long latencyMs = (long)llround((CPVNMonotonicSeconds() - self.sessionStartMono) * 1000.0);
    self.sessionFinishing = NO;
    self.state = CPVNVoiceStateIdle;

    NSString *status = ok ? @"ok" : (execRes[@"reason"] ?: @"exec_failed");
    CPVNAppendLog([NSString stringWithFormat:@"session_end status=%@ intent=%@ bytes=%lu latency_ms=%ld trigger=%@",
                   status, intentName, (unsigned long)transcriptBytes, latencyMs, reason ?: @"final"]);
    [self writeStateJSONWithStatus:status
                            intent:intentName
                   transcriptBytes:transcriptBytes
                         latencyMs:latencyMs
                            detail:reason ?: @""];
}

- (void)scheduleSilenceTimerLockedSeq:(uint64_t)seq timeout:(double)timeoutSec {
    if (self.silenceTimer) {
        dispatch_source_cancel(self.silenceTimer);
        self.silenceTimer = nil;
    }
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.workQueue);
    uint64_t ns = (uint64_t)(timeoutSec * (double)NSEC_PER_SEC);
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, (int64_t)ns), DISPATCH_TIME_FOREVER, (uint64_t)(50 * NSEC_PER_MSEC));
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(t, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || seq != strongSelf.sessionSeq) return;
        NSString *text = strongSelf.bestTranscript;
        [strongSelf finishSessionLockedSeq:seq transcript:text reason:@"silence_timeout" cancelTask:NO];
    });
    self.silenceTimer = t;
    dispatch_resume(t);
}

- (void)startRecognitionTapLockedSeq:(uint64_t)seq
                          recognizer:(SFSpeechRecognizer *)recognizer
                              config:(CPVNConfig)cfg
                        retriedOnce:(BOOL)retriedOnce {
    if (seq != self.sessionSeq || self.sessionFinishing || self.state == CPVNVoiceStateIdle) {
        return;
    }

    if (self.audioPlayer) {
        @try {
            [self.audioPlayer stop];
        } @catch (NSException *ex) { (void)ex; }
        self.audioPlayer = nil;
    }

    AVAudioEngine *engine = [[AVAudioEngine alloc] init];
    AVAudioInputNode *inputNode = engine.inputNode;
    AVAudioFormat *inputFormat = [inputNode outputFormatForBus:0];

    if (!inputFormat || inputFormat.sampleRate <= 0.0 || inputFormat.channelCount == 0) {
        if (!retriedOnce) {
            CPVNAppendLog(@"audio_format_zero retry=1");
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(150 * NSEC_PER_MSEC)), self.workQueue, ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf || seq != strongSelf.sessionSeq) return;
                [strongSelf startRecognitionTapLockedSeq:seq recognizer:recognizer config:cfg retriedOnce:YES];
            });
            return;
        }
        CPVNAppendLog(@"audio_format_zero abort=1");
        [self finishSessionLockedSeq:seq transcript:nil reason:@"audio_format_invalid" cancelTask:YES];
        return;
    }

    SFSpeechAudioBufferRecognitionRequest *request = [[SFSpeechAudioBufferRecognitionRequest alloc] init];
    request.shouldReportPartialResults = YES;
    request.requiresOnDeviceRecognition = NO;

    __weak typeof(self) tapWeakSelf = self;
    __block double lastLevelEmitMono = 0.0;
    @try {
        [inputNode installTapOnBus:0 bufferSize:1024 format:inputFormat block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
            (void)when;
            if (buffer) {
                [request appendAudioPCMBuffer:buffer];
                double nowMono = CPVNMonotonicSeconds();
                if ((nowMono - lastLevelEmitMono) >= 0.12) {
                    lastLevelEmitMono = nowMono;
                    double lvl = CPVNComputePCMLevel(buffer);
                    __strong typeof(tapWeakSelf) strongSelf = tapWeakSelf;
                    if (strongSelf) {
                        dispatch_async(strongSelf.workQueue, ^{
                            if (seq != strongSelf.sessionSeq || strongSelf.sessionFinishing || strongSelf.state != CPVNVoiceStateListening) {
                                return;
                            }
                            strongSelf.lastAudioLevel = lvl;
                            strongSelf.lastHudLevelEmitMono = nowMono;
                            NSString *sub = (strongSelf.bestTranscript.length > 0) ? strongSelf.bestTranscript : @"Nói lệnh tiếng Việt...";
                            [strongSelf emitHudPhase:@"listening"
                                               title:@"Đang nghe..."
                                            subtitle:sub
                                              intent:@"NONE"
                                               level:lvl
                                          autoHideMs:0
                                               force:NO];
                        });
                    }
                }
            }
        }];
        self.tapInstalled = YES;
    } @catch (NSException *ex) {
        CPVNAppendLog([NSString stringWithFormat:@"tap_install_ex name=%@", ex.name ?: @"?"]);
        [self finishSessionLockedSeq:seq transcript:nil reason:@"tap_install_failed" cancelTask:YES];
        return;
    }

    [engine prepare];
    NSError *startErr = nil;
    if (![engine startAndReturnError:&startErr]) {
        CPVNAppendLog([NSString stringWithFormat:@"engine_start_err code=%ld", (long)(startErr ? startErr.code : -1)]);
        self.audioEngine = engine;
        self.recognitionRequest = request;
        [self finishSessionLockedSeq:seq transcript:nil reason:@"engine_start_failed" cancelTask:YES];
        return;
    }

    self.audioEngine = engine;
    self.recognitionRequest = request;
    self.speechRecognizer = recognizer;
    self.listeningStartedMono = CPVNMonotonicSeconds();
    self.state = CPVNVoiceStateListening;
    [self writeStateJSONWithStatus:@"listening" intent:@"NONE" transcriptBytes:0 latencyMs:0 detail:@""];
    CPVNAppendLog([NSString stringWithFormat:@"listening sr=%.0f ch=%u", inputFormat.sampleRate, (unsigned int)inputFormat.channelCount]);

    /* Start safety timers */
    __weak typeof(self) weakSelf = self;
    dispatch_source_t noSpeech = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.workQueue);
    dispatch_source_set_timer(noSpeech,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(cfg.noSpeechTimeoutSec * (double)NSEC_PER_SEC)),
                              DISPATCH_TIME_FOREVER,
                              (uint64_t)(50 * NSEC_PER_MSEC));
    dispatch_source_set_event_handler(noSpeech, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || seq != strongSelf.sessionSeq) return;
        if (strongSelf.bestTranscript.length == 0) {
            [strongSelf finishSessionLockedSeq:seq transcript:nil reason:@"no_speech_timeout" cancelTask:YES];
        }
    });
    self.noSpeechTimer = noSpeech;
    dispatch_resume(noSpeech);

    dispatch_source_t hardMax = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.workQueue);
    dispatch_source_set_timer(hardMax,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(cfg.hardMaxTimeoutSec * (double)NSEC_PER_SEC)),
                              DISPATCH_TIME_FOREVER,
                              (uint64_t)(50 * NSEC_PER_MSEC));
    dispatch_source_set_event_handler(hardMax, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || seq != strongSelf.sessionSeq) return;
        NSString *text = strongSelf.bestTranscript;
        [strongSelf finishSessionLockedSeq:seq transcript:text reason:@"hard_max_timeout" cancelTask:(text.length == 0)];
    });
    self.hardMaxTimer = hardMax;
    dispatch_resume(hardMax);

    self.recognitionTask = [recognizer recognitionTaskWithRequest:request resultHandler:^(SFSpeechRecognitionResult *result, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        dispatch_async(strongSelf.workQueue, ^{
            if (seq != strongSelf.sessionSeq || strongSelf.sessionFinishing || strongSelf.state == CPVNVoiceStateIdle) {
                return;
            }
            if (result != nil) {
                NSString *text = result.bestTranscription.formattedString;
                if (text && text.length > 0) {
                    if (strongSelf.noSpeechTimer) {
                        dispatch_source_cancel(strongSelf.noSpeechTimer);
                        strongSelf.noSpeechTimer = nil;
                    }
                    BOOL changed = ![text isEqualToString:strongSelf.bestTranscript ?: @""];
                    strongSelf.bestTranscript = [text copy];
                    if (changed) {
                        [strongSelf emitHudPhase:@"listening"
                                           title:@"Đang nghe..."
                                        subtitle:text
                                          intent:@"NONE"
                                           level:strongSelf.lastAudioLevel
                                      autoHideMs:0
                                           force:NO];
                        [strongSelf scheduleSilenceTimerLockedSeq:seq timeout:cfg.silenceTimeoutSec];
                    }
                }
                if (result.isFinal) {
                    [strongSelf finishSessionLockedSeq:seq transcript:strongSelf.bestTranscript reason:@"final" cancelTask:NO];
                    return;
                }
            }
            if (error != nil && !strongSelf.sessionFinishing) {
                NSString *errDesc = CPVNSanitizeErrorDesc(error.localizedDescription, 120);
                NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
                if ([underlying isKindOfClass:[NSError class]]) {
                    CPVNAppendLog([NSString stringWithFormat:@"speech_error domain=%@ code=%ld desc=\"%@\" underlying_domain=%@ underlying_code=%ld",
                                   error.domain ?: @"?", (long)error.code, errDesc,
                                   underlying.domain ?: @"?", (long)underlying.code]);
                } else {
                    CPVNAppendLog([NSString stringWithFormat:@"speech_error domain=%@ code=%ld desc=\"%@\"",
                                   error.domain ?: @"?", (long)error.code, errDesc]);
                }
                NSString *text = strongSelf.bestTranscript;
                if (text && text.length > 0) {
                    [strongSelf finishSessionLockedSeq:seq transcript:text reason:@"partial_before_error" cancelTask:YES];
                } else {
                    [strongSelf finishSessionLockedSeq:seq transcript:nil reason:@"speech_error" cancelTask:YES];
                }
            }
        });
    }];
}

- (void)beginSessionLockedSeq:(uint64_t)seq config:(CPVNConfig)cfg {
    if (seq != self.sessionSeq || self.state == CPVNVoiceStateIdle) {
        return;
    }
    BOOL localeSupported = NO;
    NSLocale *viLoc = CPVNPickVietnameseSpeechLocale(&localeSupported);
    if (!localeSupported) {
        CPVNAppendLog(@"session_abort reason=locale_unsupported");
        [self teardownLockedCancelTask:YES];
        [self writeStateJSONWithStatus:@"locale_unsupported" intent:@"NONE" transcriptBytes:0 latencyMs:0 detail:@""];
        return;
    }

    SFSpeechRecognizer *recognizer = [[SFSpeechRecognizer alloc] initWithLocale:viLoc];
    if (!recognizer || !recognizer.isAvailable) {
        CPVNAppendLog(@"session_abort reason=speech_unavailable");
        [self teardownLockedCancelTask:YES];
        [self writeStateJSONWithStatus:@"speech_unavailable" intent:@"NONE" transcriptBytes:0 latencyMs:0 detail:@""];
        return;
    }
    recognizer.defaultTaskHint = SFSpeechRecognitionTaskHintSearch;

    AVAudioSession *session = [AVAudioSession sharedInstance];
    /* Detect CarAudio/BluetoothHFP BEFORE setCategory so chimes/TTS route to CarPlay speakers when present */
    AVAudioSessionPortDescription *carInput = nil;
    AVAudioSessionPortDescription *hfpInput = nil;
    for (AVAudioSessionPortDescription *p in session.availableInputs) {
        if ([p.portType isEqualToString:AVAudioSessionPortCarAudio]) {
            carInput = p;
        } else if ([p.portType isEqualToString:AVAudioSessionPortBluetoothHFP]) {
            hfpInput = p;
        }
    }
    AVAudioSessionPortDescription *preferred = carInput ?: hfpInput;

    NSError *err = nil;
    AVAudioSessionCategoryOptions opts = AVAudioSessionCategoryOptionAllowBluetooth |
                                         AVAudioSessionCategoryOptionDuckOthers;
    if (!preferred) {
        opts |= AVAudioSessionCategoryOptionDefaultToSpeaker;
    }
    if (![session setCategory:AVAudioSessionCategoryPlayAndRecord
                         mode:AVAudioSessionModeDefault
                      options:opts
                        error:&err]) {
        CPVNAppendLog([NSString stringWithFormat:@"audio_set_category_err code=%ld", (long)(err ? err.code : -1)]);
        [self teardownLockedCancelTask:YES];
        [self writeStateJSONWithStatus:@"audio_category_failed" intent:@"NONE" transcriptBytes:0 latencyMs:0 detail:@""];
        return;
    }
    err = nil;
    if (![session setActive:YES error:&err]) {
        CPVNAppendLog([NSString stringWithFormat:@"audio_set_active_err code=%ld", (long)(err ? err.code : -1)]);
        [self teardownLockedCancelTask:YES];
        [self writeStateJSONWithStatus:@"audio_activate_failed" intent:@"NONE" transcriptBytes:0 latencyMs:0 detail:@""];
        return;
    }

    /* Prefer CarAudio input first, else BluetoothHFP (re-scan after activation) */
    carInput = nil;
    hfpInput = nil;
    for (AVAudioSessionPortDescription *p in session.availableInputs) {
        if ([p.portType isEqualToString:AVAudioSessionPortCarAudio]) {
            carInput = p;
        } else if ([p.portType isEqualToString:AVAudioSessionPortBluetoothHFP]) {
            hfpInput = p;
        }
    }
    preferred = carInput ?: hfpInput;
    if (preferred) {
        err = nil;
        if ([session setPreferredInput:preferred error:&err]) {
            CPVNAppendLog([NSString stringWithFormat:@"audio_input_selected port=%@", preferred.portType ?: @"?"]);
        } else {
            CPVNAppendLog([NSString stringWithFormat:@"audio_input_err port=%@ code=%ld", preferred.portType ?: @"?", (long)(err ? err.code : -1)]);
        }
    } else {
        CPVNAppendLog(@"audio_input_selected port=default");
    }

    /* Show CarPlay listening HUD immediately with listen chime */
    self.lastAudioLevel = 0.0;
    self.lastHudLevelEmitMono = 0.0;
    [self emitHudPhase:@"listening"
                 title:@"Đang nghe..."
              subtitle:@"Nói lệnh tiếng Việt..."
                intent:@"NONE"
                 level:0.0
            autoHideMs:0
                 force:NO];

    /* Rising listen-start chime (880 -> 1175 Hz, ~140 ms), wait ~180 ms before tapping mic */
    [self playChimeFreq1:880.0 freq2:1175.0 duration:0.14];

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(180 * NSEC_PER_MSEC)), self.workQueue, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || seq != strongSelf.sessionSeq) return;
        [strongSelf startRecognitionTapLockedSeq:seq recognizer:recognizer config:cfg retriedOnce:NO];
    });
}

- (void)handleTrigger {
    [self handleTriggerAtMono:CPVNMonotonicSeconds()];
}

- (void)handleTriggerAtMono:(double)arrivalMono {
    dispatch_async(self.workQueue, ^{
        CPVNConfig cfg = [self loadConfig];
        if (!cfg.enabled) {
            CPVNAppendLog(@"trigger_ignored disabled=1");
            return;
        }
        BOOL withinDebounce = self.hasTriggered && (arrivalMono - self.lastTriggerMono) < cfg.debounceSec && arrivalMono >= self.lastTriggerMono;
        if (self.state == CPVNVoiceStateStarting || self.state == CPVNVoiceStateProcessing) {
            CPVNAppendLog([NSString stringWithFormat:@"trigger_ignored reason=busy_state state=%@", [self stateLabel:self.state]]);
            return;
        }
        if (self.state == CPVNVoiceStateListening) {
            BOOL earlyListening = (self.listeningStartedMono <= 0.0) ||
                                  (arrivalMono < self.listeningStartedMono) ||
                                  ((arrivalMono - self.listeningStartedMono) < 1.2);
            if (withinDebounce || earlyListening) {
                CPVNAppendLog([NSString stringWithFormat:@"trigger_ignored reason=debounced_or_early within_debounce=%d since_listen=%.2f",
                               withinDebounce ? 1 : 0,
                               (self.listeningStartedMono > 0.0 && arrivalMono >= self.listeningStartedMono) ? (arrivalMono - self.listeningStartedMono) : -1.0]);
                return;
            }
            CPVNAppendLog(@"trigger_cancel active=1");
            [self cancelPendingSplitDashboardReturn];
            self.sessionSeq += 1;
            [self teardownLockedCancelTask:YES];
            [self emitHudPhase:@"hide" title:@"" subtitle:@"" intent:@"NONE" level:0.0 autoHideMs:0 force:YES];
            [self writeStateJSONWithStatus:@"cancelled_by_trigger" intent:@"NONE" transcriptBytes:0 latencyMs:0 detail:@"second_trigger"];
            return;
        }
        if (withinDebounce) {
            CPVNAppendLog(@"trigger_ignored debounced=1 active=0");
            return;
        }

        [self cancelPendingSplitDashboardReturn];
        self.hasTriggered = YES;
        self.lastTriggerMono = arrivalMono;
        self.sessionStartMono = arrivalMono;
        self.listeningStartedMono = 0.0;
        self.sessionSeq += 1;
        self.sessionFinishing = NO;
        self.bestTranscript = nil;
        self.state = CPVNVoiceStateStarting;
        uint64_t seq = self.sessionSeq;
        CPVNAppendLog(@"trigger_accepted");
        [self writeStateJSONWithStatus:@"starting" intent:@"NONE" transcriptBytes:0 latencyMs:0 detail:@""];

        SFSpeechRecognizerAuthorizationStatus auth = [SFSpeechRecognizer authorizationStatus];
        if (auth == SFSpeechRecognizerAuthorizationStatusNotDetermined) {
            __weak typeof(self) weakSelf = self;
            [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) return;
                dispatch_async(strongSelf.workQueue, ^{
                    if (seq != strongSelf.sessionSeq) return;
                    if (status != SFSpeechRecognizerAuthorizationStatusAuthorized) {
                        CPVNAppendLog([NSString stringWithFormat:@"speech_auth_denied status=%ld", (long)status]);
                        [strongSelf teardownLockedCancelTask:YES];
                        [strongSelf writeStateJSONWithStatus:@"speech_auth_denied" intent:@"NONE" transcriptBytes:0 latencyMs:0 detail:@""];
                        return;
                    }
                    [strongSelf beginSessionLockedSeq:seq config:cfg];
                });
            }];
            return;
        }
        if (auth != SFSpeechRecognizerAuthorizationStatusAuthorized) {
            CPVNAppendLog([NSString stringWithFormat:@"speech_auth_denied status=%ld", (long)auth]);
            [self teardownLockedCancelTask:YES];
            [self writeStateJSONWithStatus:@"speech_auth_denied" intent:@"NONE" transcriptBytes:0 latencyMs:0 detail:@""];
            return;
        }

        [self beginSessionLockedSeq:seq config:cfg];
    });
}

- (void)handleCancelWithReason:(NSString *)reason {
    [self cancelPendingSplitDashboardReturn];
    dispatch_async(self.workQueue, ^{
        if (self.state == CPVNVoiceStateIdle) {
            return;
        }
        CPVNAppendLog([NSString stringWithFormat:@"session_cancelled reason=%@", reason ?: @"cancel"]);
        self.sessionSeq += 1;
        [self teardownLockedCancelTask:YES];
        [self emitHudPhase:@"hide" title:@"" subtitle:@"" intent:@"NONE" level:0.0 autoHideMs:0 force:YES];
        [self writeStateJSONWithStatus:@"cancelled" intent:@"NONE" transcriptBytes:0 latencyMs:0 detail:reason ?: @"cancel"];
    });
}

- (void)shutdownForSignal:(int)sig {
    [self cancelPendingSplitDashboardReturn];
    dispatch_sync(self.workQueue, ^{
        CPVNAppendLog([NSString stringWithFormat:@"daemon_shutdown sig=%d", sig]);
        self.sessionSeq += 1;
        [self teardownLockedCancelTask:YES];
        [self emitHudPhase:@"hide" title:@"" subtitle:@"" intent:@"NONE" level:0.0 autoHideMs:0 force:YES];
        [self writeStateJSONWithStatus:@"stopped" intent:@"NONE" transcriptBytes:0 latencyMs:0 detail:[NSString stringWithFormat:@"sig=%d", sig]];
    });
}

@end
