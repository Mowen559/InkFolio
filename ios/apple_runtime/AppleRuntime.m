// Adapted from jo32/tvbox-silicon Runtime/AppleRuntime/Native/AppleRuntime.m (GPL-3.0-only).
// Phase 1: Pure OpenJDK Mobile Zero interpreter (no JIT, no Unicorn/unidbg).
#import <Foundation/Foundation.h>
#include "AppleRuntime.h"
#include <TargetConditionals.h>
#include <jni.h>
#include <limits.h>
#include <os/proc.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

static pthread_mutex_t gStartLock = PTHREAD_MUTEX_INITIALIZER;
static JavaVM *gRuntimeVM = NULL;
static jclass gBootstrap = NULL;
static jmethodID gRequestMethod = NULL;
static BOOL gFatalFailed = NO;
static const int gFaultSignals[] = {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP};
enum { kFaultSignalCount = sizeof(gFaultSignals) / sizeof(gFaultSignals[0]) };

static char *jsonError(NSString *code, NSString *message) {
    NSDictionary *env = @{@"ok": @NO, @"errorCode": code, @"error": message};
    NSData *data = [NSJSONSerialization dataWithJSONObject:env options:0 error:NULL];
    NSString *text = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    const char *utf8 = text.UTF8String;
    return utf8 ? strdup(utf8) : NULL;
}

// Replace unpaired UTF-16 surrogates with U+FFFD so UTF8String never returns NULL.
static NSString *safeStringFromJava(const jchar *chars, jsize len) {
    unichar *copy = malloc(((size_t)len + 1) * sizeof(unichar));
    if (!copy) return nil;
    for (jsize i = 0; i < len; i++) {
        unichar c = chars[i];
        if (CFStringIsSurrogateHighCharacter(c) && i + 1 < len &&
            CFStringIsSurrogateLowCharacter(chars[i + 1])) {
            copy[i] = c;
            copy[i + 1] = chars[i + 1];
            i++;
        } else if (CFStringIsSurrogateHighCharacter(c) || CFStringIsSurrogateLowCharacter(c)) {
            copy[i] = 0xFFFD;
        } else {
            copy[i] = c;
        }
    }
    return [[NSString alloc] initWithCharactersNoCopy:copy length:(NSUInteger)len freeWhenDone:YES];
}

static unsigned long long computeWantedHeapMb(void) {
    unsigned long long available = 0;
#if (TARGET_OS_IOS || TARGET_OS_TV) && !TARGET_OS_SIMULATOR
    if (@available(iOS 13.0, tvOS 13.0, *)) available = os_proc_available_memory();
#endif
    if (available == 0) available = NSProcessInfo.processInfo.physicalMemory / 4;
    unsigned long long mb = available / 3 / (1024 * 1024);
    if (mb < 384) mb = 384;
    if (mb > 1024) mb = 1024;
    return mb;
}

static bool canReserveHeapAndClassSpace(unsigned long long megabytes) {
    size_t heap = (size_t)megabytes << 20;
    size_t classes = (size_t)128 << 20;
    void *heapSpace = mmap(NULL, heap, PROT_NONE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
    if (heapSpace == MAP_FAILED) return false;
    void *classSpace = mmap(NULL, classes, PROT_NONE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
    munmap(heapSpace, heap);
    if (classSpace == MAP_FAILED) return false;
    munmap(classSpace, classes);
    return true;
}

static unsigned long long fitHeapMb(unsigned long long megabytes) {
    for (; megabytes >= 64; megabytes -= 64) {
        if (canReserveHeapAndClassSpace(megabytes)) return megabytes;
    }
    return 0;
}

static void abortHook(void) {
    fprintf(stderr, "The embedded Java runtime hit a fatal error\n");
    abort();
}

static void exitHook(jint code) {
    fprintf(stderr, "Java code attempted exit(%d)\n", (int)code);
    abort();
}

// Zero's BSD signal handler calls ucontext_get_pc (ShouldNotCallThis); restore OS handlers.
static void restoreFaultSignalHandlers(const struct sigaction *before) {
    for (int i = 0; i < kFaultSignalCount; i++) {
        struct sigaction now;
        if (sigaction(gFaultSignals[i], NULL, &now) != 0) continue;
        bool changed = (now.sa_flags & SA_SIGINFO) != (before[i].sa_flags & SA_SIGINFO) ||
                       ((now.sa_flags & SA_SIGINFO) ? now.sa_sigaction != before[i].sa_sigaction
                                                    : now.sa_handler != before[i].sa_handler);
        if (changed) sigaction(gFaultSignals[i], &before[i], NULL);
    }
}

static void watchMemoryPressure(const char *resourcePath) {
    static dispatch_source_t pressureSource;
    if (pressureSource != NULL) return;
    NSString *resources = resourcePath ? @(resourcePath) : @"";
    dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
    pressureSource = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
        DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL, q);
    dispatch_source_set_event_handler(pressureSource, ^{
        char *res = TVAppleRuntimeRequest(resources.UTF8String, "{\"command\":\"trim\"}");
        if (res) free(res);
    });
    dispatch_resume(pressureSource);
}

static NSString *buildClasspath(NSString *root) {
    NSString *host = [root stringByAppendingPathComponent:@"JavaHost"];
    NSMutableArray<NSString *> *entries = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *top = [[fm contentsOfDirectoryAtPath:host error:NULL]
        sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *file in top) {
        if ([file.pathExtension isEqualToString:@"jar"]) {
            [entries addObject:[host stringByAppendingPathComponent:file]];
        }
    }
    NSString *libDir = [host stringByAppendingPathComponent:@"lib"];
    NSArray<NSString *> *libs = [[fm contentsOfDirectoryAtPath:libDir error:NULL]
        sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *file in libs) {
        if ([file.pathExtension isEqualToString:@"jar"]) {
            [entries addObject:[libDir stringByAppendingPathComponent:file]];
        }
    }
    return [entries componentsJoinedByString:@":"];
}

static char *invokeBootstrap(JNIEnv *env, const char *requestJSON) {
    NSString *reqText = requestJSON ? [[NSString alloc] initWithUTF8String:requestJSON] : nil;
    if (!reqText || reqText.length > INT_MAX) {
        return jsonError(@"invalid_request", @"Request JSON is not valid UTF-8.");
    }
    NSUInteger len = reqText.length;
    unichar *buf = malloc((len + 1) * sizeof(unichar));
    if (!buf) return jsonError(@"low_memory", @"Out of memory preparing request.");
    [reqText getCharacters:buf range:NSMakeRange(0, len)];
    jstring input = (*env)->NewString(env, (const jchar *)buf, (jsize)len);
    free(buf);
    if (!input) {
        if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
        return jsonError(@"embedded_request", @"Failed to allocate Java input string.");
    }
    jstring output = (jstring)(*env)->CallStaticObjectMethod(env, gBootstrap, gRequestMethod, input);
    (*env)->DeleteLocalRef(env, input);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
        if (output) (*env)->DeleteLocalRef(env, output);
        return jsonError(@"embedded_request", @"Embedded JVM request threw an exception.");
    }
    if (!output) return jsonError(@"embedded_request", @"Embedded JVM returned null.");
    jsize outLen = (*env)->GetStringLength(env, output);
    const jchar *outChars = (*env)->GetStringChars(env, output, NULL);
    char *result = NULL;
    if (outChars) {
        NSString *text = safeStringFromJava(outChars, outLen);
        const char *utf8 = text.UTF8String;
        result = utf8 ? strdup(utf8) : jsonError(@"utf8_error", @"Response conversion failed.");
        (*env)->ReleaseStringChars(env, output, outChars);
    } else {
        if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
        result = jsonError(@"embedded_request", @"Failed to read Java response string.");
    }
    (*env)->DeleteLocalRef(env, output);
    return result;
}

static char *startRuntimeLocked(const char *resourcePath, JNIEnv **outEnv) {
    NSString *root = resourcePath ? @(resourcePath) : (NSBundle.mainBundle.resourcePath ?: @"");
    NSString *cache = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    NSString *logPath = [cache stringByAppendingPathComponent:@"embedded-jvm.log"];
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:logPath error:NULL];
    if ([attrs fileSize] > 2 * 1024 * 1024) {
        NSString *prev = [cache stringByAppendingPathComponent:@"embedded-jvm.previous.log"];
        [[NSFileManager defaultManager] removeItemAtPath:prev error:NULL];
        [[NSFileManager defaultManager] moveItemAtPath:logPath toPath:prev error:NULL];
    }
    freopen(logPath.UTF8String, "a", stderr);
    setbuf(stderr, NULL);

    unsigned long long wanted = computeWantedHeapMb();
    unsigned long long heapMb = fitHeapMb(wanted);
    if (heapMb == 0) {
        return jsonError(@"low_memory", @"Insufficient contiguous address space for embedded JVM (need >=64MB heap + 128MB class space).");
    }
    NSString *classpath = buildClasspath(root);
    if (classpath.length == 0) {
        return jsonError(@"missing_assets", @"JavaHost jars not found in app bundle.");
    }
    NSString *errorFile = [cache stringByAppendingPathComponent:@"embedded-jvm-fatal-%p.log"];
    NSArray<NSString *> *args = @[
        [NSString stringWithFormat:@"-Xmx%llum", heapMb], @"-Xms32m", @"-Xss2m",
        @"-XX:CompressedClassSpaceSize=128m",
        [NSString stringWithFormat:@"-XX:MaxMetaspaceSize=%um", heapMb >= 768 ? 384u : 256u],
        [@"-XX:ErrorFile=" stringByAppendingString:errorFile],
        @"-XX:+DisplayVMOutputToStderr", @"-XX:-CreateCoredumpOnCrash",
        @"-XX:+UseSerialGC", @"-XX:MinHeapFreeRatio=10", @"-XX:MaxHeapFreeRatio=30",
        @"-XX:-ShrinkHeapInSteps", @"-XX:+DisableAttachMechanism", @"-Xrs",
        @"-Dtvbox.apple=true", @"-Dstderr.encoding=UTF-8",
        [@"-Duser.timezone=" stringByAppendingString:NSTimeZone.localTimeZone.name],
        [@"-Djava.home=" stringByAppendingString:[root stringByAppendingPathComponent:@"lib"]],
        [@"-Djava.class.path=" stringByAppendingString:classpath],
        [@"-Djava.io.tmpdir=" stringByAppendingString:NSTemporaryDirectory()]
    ];
    JavaVMOption options[args.count + 2];
    for (NSUInteger i = 0; i < args.count; i++) {
        options[i] = (JavaVMOption){.optionString = (char *)args[i].UTF8String, .extraInfo = NULL};
    }
    options[args.count] = (JavaVMOption){.optionString = "abort", .extraInfo = (void *)abortHook};
    options[args.count + 1] = (JavaVMOption){.optionString = "exit", .extraInfo = (void *)exitHook};
    JavaVMInitArgs init = {
        .version = JNI_VERSION_1_8, .nOptions = (jint)args.count + 2,
        .options = options, .ignoreUnrecognized = JNI_FALSE
    };
    struct sigaction before[kFaultSignalCount];
    for (int i = 0; i < kFaultSignalCount; i++) sigaction(gFaultSignals[i], NULL, &before[i]);
    if (JNI_CreateJavaVM(&gRuntimeVM, (void **)outEnv, &init) != JNI_OK) {
        gRuntimeVM = NULL;
        gFatalFailed = YES;
        return jsonError(@"vm_start_failed", @"JNI_CreateJavaVM failed.");
    }
    restoreFaultSignalHandlers(before);
    signal(SIGPIPE, SIG_IGN);
    signal(SIGXFSZ, SIG_IGN);
    jclass local = (**outEnv)->FindClass(*outEnv, "com/deepcloud/tvbox/AppleBootstrap");
    if (local) {
        gBootstrap = (**outEnv)->NewGlobalRef(*outEnv, local);
        (**outEnv)->DeleteLocalRef(*outEnv, local);
    }
    if (gBootstrap) {
        gRequestMethod = (**outEnv)->GetStaticMethodID(
            *outEnv, gBootstrap, "request", "(Ljava/lang/String;)Ljava/lang/String;");
    }
    if (!gRequestMethod) {
        if ((**outEnv)->ExceptionCheck(*outEnv)) (**outEnv)->ExceptionClear(*outEnv);
        gFatalFailed = YES;
        return jsonError(@"bootstrap_missing", @"com.deepcloud.tvbox.AppleBootstrap.request not found.");
    }
    watchMemoryPressure(root.UTF8String);
    return NULL;
}

void TVAppleRuntimeTrimIfStarted(const char *resourcePath) {
    pthread_mutex_lock(&gStartLock);
    BOOL running = gRuntimeVM != NULL && gRequestMethod != NULL && !gFatalFailed;
    pthread_mutex_unlock(&gStartLock);
    if (!running) return;
    char *res = TVAppleRuntimeRequest(resourcePath, "{\"command\":\"trim\"}");
    if (res) free(res);
}

char *TVAppleRuntimeRequest(const char *resourcePath, const char *requestJSON) {
    @autoreleasepool {
        if (gFatalFailed) {
            return jsonError(@"runtime_failed", @"Embedded JVM failed earlier; restart app to retry.");
        }
        JNIEnv *env = NULL;
        pthread_mutex_lock(&gStartLock);
        if (!gRuntimeVM) {
            char *err = startRuntimeLocked(resourcePath, &env);
            if (err) {
                pthread_mutex_unlock(&gStartLock);
                return err;
            }
        }
        pthread_mutex_unlock(&gStartLock);
        if (!env && (*gRuntimeVM)->AttachCurrentThread(gRuntimeVM, (void **)&env, NULL) != JNI_OK) {
            return jsonError(@"attach_failed", @"Could not attach worker thread to JVM.");
        }
        char *result = invokeBootstrap(env, requestJSON);
        (*gRuntimeVM)->DetachCurrentThread(gRuntimeVM);
        return result;
    }
}
