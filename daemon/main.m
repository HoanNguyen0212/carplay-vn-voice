#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <errno.h>
#import <notify.h>
#import <signal.h>
#import <stdint.h>
#import <stdio.h>
#import <string.h>
#import <unistd.h>

#import "CPVNVoiceEngine.h"

static int CPVNPrintJSON(NSDictionary<NSString *, id> *dict) {
    if (!dict || ![NSJSONSerialization isValidJSONObject:dict]) {
        fprintf(stderr, "{\"error\":\"invalid_json_object\"}\n");
        return 1;
    }
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:dict
                                                   options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
                                                     error:&err];
    if (!data || err) {
        fprintf(stderr, "{\"error\":\"json_encode_failed\"}\n");
        return 1;
    }
    fwrite(data.bytes, 1, data.length, stdout);
    fputc('\n', stdout);
    return 0;
}

static void CPVNPrintUsage(const char *argv0) {
    fprintf(stderr,
            "Usage: %s <command>\n"
            "  --daemon             Run LaunchDaemon loop (mobile)\n"
            "  version|--version    Print version (%s)\n"
            "  probe                Read-only environment & capability JSON\n"
            "  status               Print config and daemon state JSON\n"
            "  test-stt             Silent SFSpeechRecognizer auth/callback check JSON\n"
            "  test-openurl <url>   Dispatch allowlisted URL (route-mode aware)\n"
            "  hud-test [phase] [title] [subtitle]  Emit CarPlay HUD test overlay\n"
            "  dump-carplay         Dump CarPlay dashboard apps & CarBridge diagnostics JSON\n"
            "  godashboard          Jump CarPlay back to Split-Screen Dashboard\n"
            "  dry-run <utterance>  Parse intent & resolve URL without launching\n"
            "  exec [--dry-run] <utterance>  Parse and execute intent (or dry-run)\n"
            "  trigger              Post %s\n"
            "  cancel               Post %s\n",
            argv0, CPVNVersionString.UTF8String, CPVNNotifyTrigger, CPVNNotifyCancel);
}

static NSString *CPVNJoinArgs(int argc, const char *argv[], int startIdx) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (int i = startIdx; i < argc; i++) {
        if (argv[i]) {
            NSString *s = [NSString stringWithUTF8String:argv[i]];
            if (s) [parts addObject:s];
        }
    }
    return [parts componentsJoinedByString:@" "];
}

typedef int (*cpvn_memorystatus_control_fn)(uint32_t command, int32_t pid, uint32_t flags, void *buffer, size_t buffersize);

static void CPVNRaiseJetsamLimitMB(uint32_t limitMB) {
    cpvn_memorystatus_control_fn memctl = (cpvn_memorystatus_control_fn)dlsym(RTLD_DEFAULT, "memorystatus_control");
    if (!memctl) {
        CPVNAppendLog([NSString stringWithFormat:@"jetsam_limit_set mb=%u rc=-1 errno=0 reason=symbol_missing", limitMB]);
        return;
    }
    errno = 0;
    int rc = memctl(6u /* MEMORYSTATUS_CMD_SET_JETSAM_TASK_LIMIT */, (int32_t)getpid(), limitMB, NULL, 0u);
    int savedErr = errno;
    CPVNAppendLog([NSString stringWithFormat:@"jetsam_limit_set mb=%u rc=%d errno=%d", limitMB, rc, savedErr]);
}

static int CPVNRunDaemon(CPVNVoiceEngine *engine) {
    CPVNAppendLog([NSString stringWithFormat:@"daemon_start v%@ uid=%u euid=%u pid=%d",
                   CPVNVersionString, (unsigned int)getuid(), (unsigned int)geteuid(), (int)getpid()]);
    CPVNRaiseJetsamLimitMB(48u);

    dispatch_queue_t sigQueue = dispatch_queue_create("com.hoan.carplayvnvoice.signals", DISPATCH_QUEUE_SERIAL);
    signal(SIGTERM, SIG_IGN);
    signal(SIGINT, SIG_IGN);

    dispatch_source_t termSrc = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, sigQueue);
    dispatch_source_set_event_handler(termSrc, ^{
        [engine shutdownForSignal:SIGTERM];
        exit(0);
    });
    dispatch_resume(termSrc);

    dispatch_source_t intSrc = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, sigQueue);
    dispatch_source_set_event_handler(intSrc, ^{
        [engine shutdownForSignal:SIGINT];
        exit(0);
    });
    dispatch_resume(intSrc);

    int triggerToken = NOTIFY_TOKEN_INVALID;
    int cancelToken = NOTIFY_TOKEN_INVALID;
    dispatch_queue_t triggerIngressQueue = dispatch_queue_create("com.hoan.carplayvnvoice.trigger_ingress", DISPATCH_QUEUE_SERIAL);
    dispatch_queue_t notifyQueue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);

    uint32_t rcTrig = notify_register_dispatch(CPVNNotifyTrigger, &triggerToken, triggerIngressQueue, ^(int token) {
        (void)token;
        double arrivalMono = CPVNMonotonicSeconds();
        @autoreleasepool {
            [engine handleTriggerAtMono:arrivalMono];
        }
    });
    uint32_t rcCancel = notify_register_dispatch(CPVNNotifyCancel, &cancelToken, notifyQueue, ^(int token) {
        (void)token;
        @autoreleasepool {
            [engine handleCancelWithReason:@"darwin_cancel"];
        }
    });

    CPVNAppendLog([NSString stringWithFormat:@"daemon_ready trigger_rc=%u cancel_rc=%u", rcTrig, rcCancel]);
    [engine markDaemonStarted];
    [[NSRunLoop mainRunLoop] run];
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 2) {
            CPVNPrintUsage(argv[0]);
            return 2;
        }
        const char *cmd = argv[1];
        if (strcmp(cmd, "version") == 0 || strcmp(cmd, "--version") == 0 || strcmp(cmd, "-v") == 0) {
            printf("%s\n", CPVNVersionString.UTF8String);
            return 0;
        }

        CPVNVoiceEngine *engine = [[CPVNVoiceEngine alloc] init];

        if (strcmp(cmd, "--daemon") == 0) {
            return CPVNRunDaemon(engine);
        }
        if (strcmp(cmd, "probe") == 0) {
            return CPVNPrintJSON([engine buildProbeReport]);
        }
        if (strcmp(cmd, "status") == 0) {
            return CPVNPrintJSON([engine buildStatusReport]);
        }
        if (strcmp(cmd, "test-stt") == 0) {
            NSDictionary *res = [engine runSilentSpeechTest];
            CPVNPrintJSON(res);
            return [res[@"auth_rejected_1700"] boolValue] ? 1 : 0;
        }
        if (strcmp(cmd, "test-openurl") == 0) {
            if (argc < 3) {
                fprintf(stderr, "{\"error\":\"missing_url\"}\n");
                return 2;
            }
            NSString *urlStr = CPVNJoinArgs(argc, argv, 2);
            NSDictionary *res = [engine dispatchURLString:urlStr];
            CPVNPrintJSON(res);
            return [res[@"ok"] boolValue] ? 0 : 1;
        }
        if (strcmp(cmd, "hud-test") == 0) {
            NSString *phase = (argc >= 3 && argv[2]) ? ([NSString stringWithUTF8String:argv[2]] ?: @"listening") : @"listening";
            NSString *title = (argc >= 4 && argv[3]) ? ([NSString stringWithUTF8String:argv[3]] ?: @"Đang nghe...") : @"Đang nghe...";
            NSString *subtitle = (argc >= 5) ? CPVNJoinArgs(argc, argv, 4) : @"Chỉ đường đến Hồ Gươm";
            NSDictionary *res = [engine sendHudTestPhase:phase title:title subtitle:subtitle autoHideMs:3000];
            CPVNPrintJSON(res);
            return [res[@"ok"] boolValue] ? 0 : 1;
        }
        if (strcmp(cmd, "dump-carplay") == 0) {
            NSDictionary *res = [engine dumpCarPlayApps];
            CPVNPrintJSON(res);
            return [res[@"ok"] boolValue] ? 0 : 1;
        }
        if (strcmp(cmd, "godashboard") == 0) {
            NSDictionary *res = [engine requestCarPlayGoDashboard];
            CPVNPrintJSON(res);
            return [res[@"ok"] boolValue] ? 0 : 1;
        }
        if (strcmp(cmd, "dry-run") == 0) {
            if (argc < 3) {
                fprintf(stderr, "{\"error\":\"missing_utterance\"}\n");
                return 2;
            }
            NSString *utt = CPVNJoinArgs(argc, argv, 2);
            NSDictionary *res = [engine executeUtterance:utt dryRun:YES];
            return CPVNPrintJSON(res);
        }
        if (strcmp(cmd, "exec") == 0) {
            BOOL isDryRun = NO;
            int startIdx = 2;
            if (argc >= 3 && argv[2] && strcmp(argv[2], "--dry-run") == 0) {
                isDryRun = YES;
                startIdx = 3;
            }
            if (argc <= startIdx) {
                fprintf(stderr, "{\"error\":\"missing_utterance\"}\n");
                return 2;
            }
            NSString *utt = CPVNJoinArgs(argc, argv, startIdx);
            NSDictionary *res = [engine executeUtterance:utt dryRun:isDryRun];
            CPVNPrintJSON(res);
            if (isDryRun) {
                return 0;
            }
            return [res[@"ok"] boolValue] ? 0 : 1;
        }
        if (strcmp(cmd, "trigger") == 0) {
            uint32_t rc = notify_post(CPVNNotifyTrigger);
            CPVNPrintJSON(@{
                @"ok": @(rc == NOTIFY_STATUS_OK),
                @"notification": @(CPVNNotifyTrigger),
                @"rc": @(rc)
            });
            return rc == NOTIFY_STATUS_OK ? 0 : 1;
        }
        if (strcmp(cmd, "cancel") == 0) {
            uint32_t rc = notify_post(CPVNNotifyCancel);
            CPVNPrintJSON(@{
                @"ok": @(rc == NOTIFY_STATUS_OK),
                @"notification": @(CPVNNotifyCancel),
                @"rc": @(rc)
            });
            return rc == NOTIFY_STATUS_OK ? 0 : 1;
        }

        CPVNPrintUsage(argv[0]);
        return 2;
    }
}
