#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const CPVNVersionString;
FOUNDATION_EXPORT NSString *const CPVNPrefsPath;
FOUNDATION_EXPORT NSString *const CPVNStatePath;
FOUNDATION_EXPORT NSString *const CPVNLogPath;
FOUNDATION_EXPORT NSString *const CPVNOpenURLPath;
FOUNDATION_EXPORT NSString *const CPVNCarPlayOpenURLPath;
FOUNDATION_EXPORT NSString *const CPVNHudPath;
FOUNDATION_EXPORT NSString *const CPVNVoicePromptsDir;
FOUNDATION_EXPORT NSString *const CPVNCarPlayFocusPath;
FOUNDATION_EXPORT NSString *const CPVNCarPlayOpenAppPath;
FOUNDATION_EXPORT NSString *const CPVNCarPlayGoHomePath;
FOUNDATION_EXPORT NSString *const CPVNCarPlayGoDashboardPath;
FOUNDATION_EXPORT NSString *const CPVNCarPlayAppsDumpPath;

FOUNDATION_EXPORT const char *const CPVNNotifyTrigger;
FOUNDATION_EXPORT const char *const CPVNNotifyCancel;
FOUNDATION_EXPORT const char *const CPVNNotifyOpenURL;
FOUNDATION_EXPORT const char *const CPVNNotifyCarPlayOpenURL;
FOUNDATION_EXPORT const char *const CPVNNotifyCarPlayOpenURLAck;
FOUNDATION_EXPORT const char *const CPVNNotifyHud;
FOUNDATION_EXPORT const char *const CPVNNotifyCarPlayFocus;
FOUNDATION_EXPORT const char *const CPVNNotifyCarPlayFocusAck;
FOUNDATION_EXPORT const char *const CPVNNotifyCarPlayOpenApp;
FOUNDATION_EXPORT const char *const CPVNNotifyCarPlayOpenAppAck;
FOUNDATION_EXPORT const char *const CPVNNotifyCarPlayGoHome;
FOUNDATION_EXPORT const char *const CPVNNotifyCarPlayGoHomeAck;
FOUNDATION_EXPORT const char *const CPVNNotifyCarPlayGoDashboard;
FOUNDATION_EXPORT const char *const CPVNNotifyCarPlayGoDashboardAck;
FOUNDATION_EXPORT const char *const CPVNNotifyCarPlayDump;
FOUNDATION_EXPORT const char *const CPVNNotifyCarPlayDumpAck;
FOUNDATION_EXPORT const char *const CPVNNotifyYTMOpenURL;
FOUNDATION_EXPORT const char *const CPVNNotifyYTMVidHi;
FOUNDATION_EXPORT const char *const CPVNNotifyYTMVidLo;
FOUNDATION_EXPORT const char *const CPVNNotifyYTMOpenURLAck;

typedef struct {
    BOOL enabled;
    BOOL interceptShortPress;
    BOOL interceptLongPress;
    BOOL interceptCarPlayBtn5;
    BOOL interceptCarPlayBtn6;
    double debounceSec;
    double carPlayStartupGraceSec;
    double noSpeechTimeoutSec;
    double silenceTimeoutSec;
    double hardMaxTimeoutSec;
    BOOL ttsConfirmation;
    BOOL hudEnabled;
    BOOL floatingBubbleEnabled;
    char voicePromptMode[24];
    char ytmRouteMode[24];
    char ytmCarBridgeBundleID[128];
    char carBridgePortalBundleID[128];
    BOOL ytmOpenCarBridgePortal;
    BOOL keepSplitDashboard;
    BOOL navReturnToSplitDashboard;
    double splitDashboardNavDelaySec;
    double volumeStep;
} CPVNConfig;

FOUNDATION_EXPORT void CPVNAppendLog(NSString *message);
FOUNDATION_EXPORT double CPVNMonotonicSeconds(void);
FOUNDATION_EXPORT CPVNConfig CPVNDefaultConfig(void);
FOUNDATION_EXPORT NSDictionary<NSString *, id> *CPVNConfigToDict(const CPVNConfig *cfg);

@interface CPVNVoiceEngine : NSObject

- (CPVNConfig)loadConfig;
- (NSDictionary<NSString *, id> *)readDaemonState;
- (NSDictionary<NSString *, id> *)buildProbeReport;
- (NSDictionary<NSString *, id> *)buildStatusReport;
- (NSDictionary<NSString *, id> *)runSilentSpeechTest;
- (NSDictionary<NSString *, id> *)executeUtterance:(NSString *)utterance dryRun:(BOOL)dryRun;
- (NSDictionary<NSString *, id> *)dispatchURLString:(NSString *)urlStr;
- (NSDictionary<NSString *, id> *)dispatchURLString:(NSString *)urlStr videoID:(nullable NSString *)videoID;
- (NSDictionary<NSString *, id> *)sendHudTestPhase:(NSString *)phase title:(NSString *)title subtitle:(NSString *)subtitle autoHideMs:(int)autoHideMs;
- (NSDictionary<NSString *, id> *)dumpCarPlayApps;
- (NSDictionary<NSString *, id> *)requestCarPlayGoHome;
- (NSDictionary<NSString *, id> *)requestCarPlayGoDashboard;
- (void)markDaemonStarted;

- (void)handleTrigger;
- (void)handleTriggerAtMono:(double)arrivalMono;
- (void)handleCancelWithReason:(NSString *)reason;
- (void)shutdownForSignal:(int)sig;

@end

NS_ASSUME_NONNULL_END
