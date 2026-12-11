#include <android/log.h>
#include <dlfcn.h>
#include <jni.h>
#include <pthread.h>

#include <atomic>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

#define LOG_TAG "CatVodNodeJNI"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

namespace {

using NodeStartFn = int (*)(int argc, char* argv[]);

std::mutex g_mutex;
void* g_node_handle = nullptr;
NodeStartFn g_node_start = nullptr;
std::string g_loaded_path;
std::string g_loaded_symbol;
std::atomic<bool> g_node_started{false};
std::atomic<bool> g_node_running{false};
std::atomic<int> g_last_exit_code{0};

struct NodeThreadArgs {
    NodeStartFn entry = nullptr;
    int argc = 0;
    std::vector<char> storage;
    std::vector<char*> argv;
};

std::string jsonEscape(const std::string& input) {
    std::string out;
    out.reserve(input.size() + 16);
    for (unsigned char c : input) {
        switch (c) {
            case '\"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    snprintf(buf, sizeof(buf), "\\u%04x", c);
                    out += buf;
                } else {
                    out.push_back(static_cast<char>(c));
                }
        }
    }
    return out;
}

bool looksLikeSelinuxWx(const std::string& err, const std::string& path, bool isAppNativeDir) {
    if (isAppNativeDir) return false;
    if (path.find("/data/") == std::string::npos && path.find("app_flutter") == std::string::npos) {
        return false;
    }
    return err.find("Permission denied") != std::string::npos ||
           err.find("EACCES") != std::string::npos ||
           err.find("couldn't map") != std::string::npos ||
           err.find("app_data_file") != std::string::npos ||
           err.find("avc: denied") != std::string::npos;
}

void preloadCppShared(const std::string& nodePath) {
    dlopen("libc++_shared.so", RTLD_NOW | RTLD_GLOBAL);
    const auto slash = nodePath.find_last_of('/');
    if (slash != std::string::npos) {
        const std::string sibling = nodePath.substr(0, slash + 1) + "libc++_shared.so";
        dlopen(sibling.c_str(), RTLD_NOW | RTLD_GLOBAL);
    }
}

NodeStartFn resolveNodeStartSymbol(void* handle, std::string& symbolOut, std::string& errorOut) {
    static const char* kCandidateSymbols[] = {
        "node_start",
        "_ZN4node5StartEiPPc",
        "_ZN4node5StartEiPKPKc",
    };
    std::string lastErr;
    for (const char* sym : kCandidateSymbols) {
        dlerror();
        auto* fn = reinterpret_cast<NodeStartFn>(dlsym(handle, sym));
        const char* symErr = dlerror();
        if (fn != nullptr && symErr == nullptr) {
            symbolOut = sym;
            return fn;
        }
        if (symErr != nullptr) {
            lastErr = symErr;
        }
    }
    errorOut = lastErr.empty() ? "dlsym(node_start / node::Start) failed" : lastErr;
    return nullptr;
}

bool ensureNodeLoadedLocked(const std::string& path, bool isAppNativeDir, std::string& errorOut, bool& selinuxWxOut) {
    selinuxWxOut = false;
    if (g_node_handle != nullptr && g_node_start != nullptr) {
        return true;
    }
    preloadCppShared(path);
    dlerror();
    void* handle = dlopen(path.c_str(), RTLD_NOW | RTLD_GLOBAL);
    if (!handle) {
        const char* dlErr = dlerror();
        errorOut = dlErr ? dlErr : "dlopen failed with unknown error";
        selinuxWxOut = looksLikeSelinuxWx(errorOut, path, isAppNativeDir);
        LOGE("dlopen(%s) failed: %s", path.c_str(), errorOut.c_str());
        return false;
    }
    std::string matchedSymbol;
    auto* fn = resolveNodeStartSymbol(handle, matchedSymbol, errorOut);
    if (!fn) {
        dlclose(handle);
        LOGE("dlsym(node_start/node::Start) failed for %s: %s", path.c_str(), errorOut.c_str());
        return false;
    }
    g_node_handle = handle;
    g_node_start = fn;
    g_loaded_path = path;
    g_loaded_symbol = matchedSymbol;
    LOGI("Loaded libnode.so successfully from %s (symbol=%s)", path.c_str(), matchedSymbol.c_str());
    return true;
}

void* nodeThreadProc(void* raw) {
    auto* ctx = static_cast<NodeThreadArgs*>(raw);
    g_node_running.store(true);
    int code = -1;
    try {
        code = ctx->entry(ctx->argc, ctx->argv.data());
    } catch (...) {
        code = -2;
    }
    g_last_exit_code.store(code);
    g_node_running.store(false);
    LOGI("node_start exited with code=%d", code);
    delete ctx;
    return nullptr;
}

std::string fromJString(JNIEnv* env, jstring value) {
    if (!value) return "";
    const char* chars = env->GetStringUTFChars(value, nullptr);
    if (!chars) return "";
    std::string result(chars);
    env->ReleaseStringUTFChars(value, chars);
    return result;
}

}  // namespace

extern "C" JNIEXPORT jstring JNICALL
Java_com_deepcloud_app_deepcloud_1mobile_node_AndroidNodeBridge_nativeProbeNode(
    JNIEnv* env,
    jobject /* thiz */,
    jstring jPath,
    jboolean jIsAppNativeDir) {
    const std::string path = fromJString(env, jPath);
    if (path.empty()) {
        return env->NewStringUTF("{\"ok\":false,\"loadable\":false,\"hasNodeStart\":false,\"isSelinuxWxDenied\":false,\"error\":\"empty path\"}");
    }
    std::lock_guard<std::mutex> lock(g_mutex);
    std::string err;
    bool selinuxWx = false;
    const bool ok = ensureNodeLoadedLocked(path, jIsAppNativeDir == JNI_TRUE, err, selinuxWx);
    std::string json = std::string("{\"ok\":") + (ok ? "true" : "false") +
                       ",\"loadable\":" + (ok ? "true" : "false") +
                       ",\"hasNodeStart\":" + (ok ? "true" : "false") +
                       ",\"isSelinuxWxDenied\":" + (selinuxWx ? "true" : "false") +
                       ",\"symbol\":\"" + jsonEscape(ok ? g_loaded_symbol : "") + "\"" +
                       ",\"path\":\"" + jsonEscape(ok ? g_loaded_path : path) + "\"" +
                       ",\"error\":\"" + jsonEscape(err) + "\"}";
    return env->NewStringUTF(json.c_str());
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_deepcloud_app_deepcloud_1mobile_node_AndroidNodeBridge_nativeStartNode(
    JNIEnv* env,
    jobject /* thiz */,
    jstring jPath,
    jboolean jIsAppNativeDir,
    jobjectArray jArgs) {
    const std::string path = fromJString(env, jPath);
    std::lock_guard<std::mutex> lock(g_mutex);
    if (g_node_started.load()) {
        std::string json = std::string("{\"ok\":true,\"alreadyRunning\":true,\"running\":") +
                           (g_node_running.load() ? "true" : "false") +
                           ",\"path\":\"" + jsonEscape(g_loaded_path) + "\"}";
        return env->NewStringUTF(json.c_str());
    }
    std::string err;
    bool selinuxWx = false;
    if (!ensureNodeLoadedLocked(path, jIsAppNativeDir == JNI_TRUE, err, selinuxWx)) {
        std::string json = std::string("{\"ok\":false,\"started\":false,\"isSelinuxWxDenied\":") +
                           (selinuxWx ? "true" : "false") +
                           ",\"path\":\"" + jsonEscape(path) + "\"" +
                           ",\"error\":\"" + jsonEscape(err) + "\"}";
        return env->NewStringUTF(json.c_str());
    }

    const jsize rawCount = jArgs ? env->GetArrayLength(jArgs) : 0;
    std::vector<std::string> args;
    args.reserve(static_cast<size_t>(rawCount) + 1);
    for (jsize i = 0; i < rawCount; ++i) {
        auto* item = static_cast<jstring>(env->GetObjectArrayElement(jArgs, i));
        args.push_back(fromJString(env, item));
        if (item) env->DeleteLocalRef(item);
    }
    if (args.empty()) {
        args.push_back("node");
    }

    auto* ctx = new NodeThreadArgs();
    ctx->entry = g_node_start;
    ctx->argc = static_cast<int>(args.size());
    size_t totalBytes = 0;
    for (const auto& s : args) totalBytes += s.size() + 1;
    ctx->storage.resize(totalBytes);
    ctx->argv.resize(args.size() + 1, nullptr);

    size_t offset = 0;
    for (size_t i = 0; i < args.size(); ++i) {
        const auto& s = args[i];
        std::memcpy(ctx->storage.data() + offset, s.c_str(), s.size() + 1);
        ctx->argv[i] = ctx->storage.data() + offset;
        offset += s.size() + 1;
    }

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_attr_setstacksize(&attr, 8 * 1024 * 1024);

    pthread_t thread{};
    const int rc = pthread_create(&thread, &attr, nodeThreadProc, ctx);
    pthread_attr_destroy(&attr);
    if (rc != 0) {
        delete ctx;
        const std::string thrErr = std::string("pthread_create failed: ") + std::strerror(rc);
        std::string json = std::string("{\"ok\":false,\"started\":false,\"isSelinuxWxDenied\":false,\"error\":\"") +
                           jsonEscape(thrErr) + "\"}";
        return env->NewStringUTF(json.c_str());
    }

    g_node_started.store(true);
    std::string json = std::string("{\"ok\":true,\"started\":true,\"alreadyRunning\":false,\"symbol\":\"") +
                       jsonEscape(g_loaded_symbol) +
                       "\",\"path\":\"" +
                       jsonEscape(g_loaded_path) + "\"}";
    return env->NewStringUTF(json.c_str());
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_deepcloud_app_deepcloud_1mobile_node_AndroidNodeBridge_nativeGetStatus(
    JNIEnv* env,
    jobject /* thiz */) {
    std::lock_guard<std::mutex> lock(g_mutex);
    std::string json = std::string("{\"running\":") + (g_node_running.load() ? "true" : "false") +
                       ",\"started\":" + (g_node_started.load() ? "true" : "false") +
                       ",\"lastExitCode\":" + std::to_string(g_last_exit_code.load()) +
                       ",\"path\":\"" + jsonEscape(g_loaded_path) + "\"}";
    return env->NewStringUTF(json.c_str());
}
