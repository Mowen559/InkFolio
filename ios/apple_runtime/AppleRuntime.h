#ifndef TV_APPLE_RUNTIME_H
#define TV_APPLE_RUNTIME_H

#ifdef __cplusplus
extern "C" {
#endif

/// Executes a JSON request against the in-process OpenJDK Mobile Zero runtime (Phase 1).
/// Returns a heap-allocated UTF-8 JSON string that the caller MUST release with free().
/// Safe to call from background threads/Isolates; never call from the UI main thread.
__attribute__((visibility("default")))
char *TVAppleRuntimeRequest(const char *resourcePath, const char *requestJSON);

/// Trims idle spider ClassLoaders and returns freed heap memory to iOS if the JVM was started.
/// No-op when the runtime has not been initialized yet.
__attribute__((visibility("default")))
void TVAppleRuntimeTrimIfStarted(const char *resourcePath);

#ifdef __cplusplus
}
#endif

#endif /* TV_APPLE_RUNTIME_H */
