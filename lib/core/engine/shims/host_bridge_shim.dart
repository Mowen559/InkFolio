/// Flutter 宿主原生能力统一桥接胶水层 (HikerHostBridgeShim)
///
/// 将 Flutter QuickJS 的 `sendMessage('__native_*', ...)` 与本地已注入通道
/// 统一映射为双端一致的 `global.__hostBridge` 原语契约，供共享 Bundle 无差别调用。
class HikerHostBridgeShim {
  HikerHostBridgeShim._();

  static String build() {
    return r'''
      (function(global) {
        var existing = global.__hostBridge || {};
        var savedFetch = existing.net && existing.net.fetch;
        var savedBatchFetch = existing.net && existing.net.batchFetch;
        var existingHost = existing.host || {};
        var nativeApi = global.__nativeHostApi = global.__nativeHostApi || {};
        if (typeof nativeApi.setResult !== 'function' && typeof existingHost.setResult === 'function') nativeApi.setResult = existingHost.setResult;
        if (typeof nativeApi.setResult !== 'function' && typeof global.setResult === 'function') nativeApi.setResult = global.setResult;
        if (typeof nativeApi.addItemBefore !== 'function' && typeof existingHost.addItemBefore === 'function') nativeApi.addItemBefore = existingHost.addItemBefore;
        if (typeof nativeApi.addItemBefore !== 'function' && typeof global.addItemBefore === 'function') nativeApi.addItemBefore = global.addItemBefore;
        if (typeof nativeApi.addItemAfter !== 'function' && typeof existingHost.addItemAfter === 'function') nativeApi.addItemAfter = existingHost.addItemAfter;
        if (typeof nativeApi.addItemAfter !== 'function' && typeof global.addItemAfter === 'function') nativeApi.addItemAfter = global.addItemAfter;
        if (typeof nativeApi.setLastChapterRule !== 'function') {
          nativeApi.setLastChapterRule = function(ruleStr) {
            try { sendMessage('__native_setLastChapterRule', String(ruleStr || '')); } catch (_) {}
          };
        }
        if (typeof nativeApi.request !== 'function' && typeof (global.request0 || savedFetch || global.fetch) === 'function') {
          nativeApi.request = global.request0 || savedFetch || global.fetch;
        }
        if (typeof nativeApi.require !== 'function' && typeof existingHost.require === 'function') nativeApi.require = existingHost.require;
        if (typeof nativeApi.require !== 'function' && typeof global.require === 'function') nativeApi.require = global.require;
        if (typeof nativeApi.requireCache !== 'function' && typeof existingHost.requireCache === 'function') nativeApi.requireCache = existingHost.requireCache;
        if (typeof nativeApi.requireCache !== 'function' && typeof (global.requireCache || nativeApi.require || global.require) === 'function') {
          nativeApi.requireCache = global.requireCache || nativeApi.require || global.require;
        }

        global.__hostBridge = {
          runtime: global.__hikerRuntimeInfo || {},
          java: {
            invoke: function(payload) {
              return sendMessage('__native_java', JSON.stringify(payload));
            },
            eval: function(script, args) {
              var raw = sendMessage('__native_java', JSON.stringify({
                op: 'rhino_eval',
                script: String(script || ''),
                args: (args && typeof args === 'object') ? args : {}
              }));
              var resp = (typeof raw === 'string') ? JSON.parse(raw) : raw;
              if (!resp || resp.ok !== true) {
                throw new Error((resp && resp.error) ? String(resp.error) : 'Java Rhino enhancer unavailable');
              }
              return resp.value;
            }
          },
          crypto: {
            rsaEncrypt: function(data, key, options) {
              return String(sendMessage('__native_rsaEncrypt', JSON.stringify({ data: String(data ?? ''), key: String(key ?? ''), options: options })) || '');
            },
            rsaDecrypt: function(data, key, options) {
              return String(sendMessage('__native_rsaDecrypt', JSON.stringify({ data: String(data ?? ''), key: String(key ?? ''), options: options })) || '');
            }
          },
          net: {
            fetch: function(url, opt) {
              if (typeof global.fetch === 'function') return global.fetch(url, opt);
              if (typeof savedFetch === 'function') return savedFetch(url, opt);
              return '';
            },
            batchFetch: function(tasks, opt) {
              if (typeof global.batchFetch === 'function') return global.batchFetch(tasks, opt);
              if (typeof savedBatchFetch === 'function') return savedBatchFetch(tasks, opt);
              return [];
            }
          },
          fs: {
            randomAccessFile: function(op, args) {
              var raw = sendMessage('__native_randomAccessFile', JSON.stringify(Object.assign({}, args, { op: op })));
              var response = typeof raw === 'string' ? JSON.parse(raw) : raw;
              if (!response || response.ok !== true) throw new Error(response && response.error || 'RandomAccessFile host unavailable');
              return response.value;
            },
            fileExist: function(p) {
              if (typeof global.fileExist === 'function') return Boolean(global.fileExist(p));
              try { return Boolean(sendMessage('__native_fileExist', String(p || ''))); } catch (_) { return false; }
            },
            readFile: function(p) {
              if (typeof global.readFile === 'function') return String(global.readFile(p) || '');
              try { return String(sendMessage('__native_readFile', String(p || '')) || ''); } catch (_) { return ''; }
            },
            writeFile: function(p, c) {
              if (typeof global.writeFile === 'function') return Boolean(global.writeFile(p, c));
              try { return Boolean(sendMessage('__native_writeFile', JSON.stringify({ path: String(p || ''), content: String(c || '') }))); } catch (_) { return false; }
            },
            getFileMtime: function(p) {
              try {
                var raw = sendMessage('__native_getFileMtime', String(p || ''));
                var ms = Number(raw);
                return (isFinite(ms) && ms > 0) ? ms : 0;
              } catch (_) {
                return 0;
              }
            }
          },
          storage: {
            getVar: function(k, def) {
              return typeof global.getMyVar === 'function' ? global.getMyVar(k, def) : def;
            },
            putVar: function(k, v) {
              if (typeof global.putMyVar === 'function') global.putMyVar(k, v);
            },
            clearVar: function(k) {
              if (typeof global.clearMyVar === 'function') global.clearMyVar(k);
            },
            getPublicItem: function(k, def) {
              return typeof global.getPublicItem === 'function' ? global.getPublicItem(k, def) : def;
            },
            setPublicItem: function(k, v) {
              if (typeof global.setPublicItem === 'function') global.setPublicItem(k, v);
            }
          },
          host: {
            getRule: function(title) {
              if (typeof global.getRule === 'function') return global.getRule(title);
              return null;
            },
            setResult: function(res) {
              var fn = nativeApi.setResult || global.setResult;
              if (typeof fn === 'function') return fn(res);
            },
            addItemBefore: function(id, item) {
              var fn = nativeApi.addItemBefore || global.addItemBefore;
              if (typeof fn === 'function') return fn(id, item);
            },
            addItemAfter: function(id, item) {
              var fn = nativeApi.addItemAfter || global.addItemAfter;
              if (typeof fn === 'function') return fn(id, item);
            },
            setLastChapterRule: function(ruleStr) {
              try { sendMessage('__native_setLastChapterRule', String(ruleStr || '')); } catch (_) {}
            },
            log: function(msg) {
              try {
                if (typeof global.__nativeLog === 'function') return global.__nativeLog(msg);
                sendMessage('__native_log', typeof msg === 'object' ? JSON.stringify(msg) : String(msg || ''));
              } catch (_) {}
            },
            require: function(url, opt) {
              var fn = nativeApi.require || global.require;
              if (typeof fn === 'function') return fn(url, opt);
            },
            requireCache: function(url, opt) {
              var fn = nativeApi.requireCache || global.requireCache || nativeApi.require || global.require;
              if (typeof fn === 'function') return fn(url, opt);
            },
            queryMediaStoreAudio: function(uri) {
              try {
                var raw = sendMessage('__native_queryMediaStoreAudio', JSON.stringify({ uri: String(uri || '') }));
                var parsed = typeof raw === 'string' ? JSON.parse(raw) : raw;
                return Array.isArray(parsed) ? parsed : [];
              } catch (_) {
                return [];
              }
            }
          }
        };

        global.hostSources = {
          list: function(filter) {
            try {
              var raw = sendMessage('__native_hostSources_list', JSON.stringify(filter || {}));
              var parsed = typeof raw === 'string' ? JSON.parse(raw) : raw;
              return Array.isArray(parsed) ? parsed : [];
            } catch (_) {
              return [];
            }
          },
          invoke: function(req) {
            try {
              var raw = sendMessage('__native_hostSources_invoke', JSON.stringify(req || {}));
              return typeof raw === 'string' ? JSON.parse(raw) : raw;
            } catch (e) {
              return { ok: false, error: String(e) };
            }
          }
        };
        global.javaEval = function(script, args) {
          return global.__hostBridge.java.eval(script, args);
        };
      })(typeof globalThis !== 'undefined' ? globalThis : (typeof window !== 'undefined' ? window : this));
    ''';
  }
}
