#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const CPVNVersionString;
FOUNDATION_EXPORT NSString *const CPVNPrefsPath;
FOUNDATION_EXPORT NSString *const CPVNStatePath;
FOUNDATION_EXPORT NSString *const CPVNLogPath;
FOUNDATION_EXPORT NSString *const CPVNOpenURLPath;
FOUNDATION_EXPORT NSString *const CPVNCarPlayOpenURLPath;

FOUNDATION_EXPORT const char *const CPVNNotifyTrigger;
FOUNDATION_EXPORT const char *const CPVNNotifyCancel;
FOUNDATION_EXPORT const char *const CPVNNotifyOpenURL;
FOUNDATION_EXPORT const char *const CPVNNotifyCarPlayOpenURL;
FOUNDATION_EXPORT const char *const CPVNNotifyCarPlayOpenURLAck;

typedef struct {
    BOOL enabled;
    BOOL interceptShortPress;
    BOOL interceptLongPress;
    BOOL interceptCarPlayBtn6;
    double debounceSec;
    double noSpeechTimeoutSec;
    double silenceTimeoutSec;
    double hardMaxTimeoutSec;
    BOOL ttsConfirmation;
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

- (void)handleTrigger;
- (void)handleTriggerAtMono:(double)arrivalMono;
- (void)handleCancelWithReason:(NSString *)reason;
- (void)shutdownForSignal:(int)sig;

@end

NS_ASSUME_NONNULL_END
