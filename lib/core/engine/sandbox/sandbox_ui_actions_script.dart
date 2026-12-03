/// JS 沙箱动态 UI 局部操作、并发任务队列与工具函数脚本生成器
///
/// 专职负责 addItemBefore/addItemAfter/updateItem(含单参重载)/deleteItem/deleteItemByCls、
/// findItem/findItemsByCls/hasItem、batchExecute(含进度计数自增)、getPath 与加载状态提示。
class SandboxUiActionsScript {
  SandboxUiActionsScript._();

  static String build() {
    return '''
      global.__uiActions = [];

      function _matchItemId(it, tid) {
        if (!it) return false;
        if (it.id !== undefined && it.id !== null && String(it.id) === tid) return true;
        if (it.extra && it.extra.id !== undefined && it.extra.id !== null && String(it.extra.id) === tid) return true;
        return false;
      }

      function _matchItemCls(it, targetCls) {
        if (!it || !targetCls) return false;
        var clsStr = (it.extra && it.extra.cls) ? String(it.extra.cls) : (it.cls ? String(it.cls) : '');
        if (!clsStr) return false;
        if (clsStr === targetCls) return true;
        return clsStr.trim().split(/\\s+/).indexOf(targetCls) >= 0;
      }

      var addItemBefore = function(targetId, items) {
        var list = (Array.isArray(items) ? items : [items]).filter(function(x) { return x !== null && x !== undefined; });
        if (list.length === 0) return;
        var tid = String(targetId);
        if (Array.isArray(global.d)) {
          var idx = -1;
          for (var i = 0; i < global.d.length; i++) {
            if (_matchItemId(global.d[i], tid)) { idx = i; break; }
          }
          if (idx >= 0) global.d.splice.apply(global.d, [idx, 0].concat(list));
          else global.d = global.d.concat(list);
        }
        var payload = { action: 'addItemBefore', targetId: tid, payload: list };
        global.__uiActions.push(payload);
        sendMessage('__native_uiAction', JSON.stringify(payload));
      };

      var addItemAfter = function(targetId, items) {
        var list = (Array.isArray(items) ? items : [items]).filter(function(x) { return x !== null && x !== undefined; });
        if (list.length === 0) return;
        var tid = String(targetId);
        if (Array.isArray(global.d)) {
          var idx = -1;
          for (var i = 0; i < global.d.length; i++) {
            if (_matchItemId(global.d[i], tid)) { idx = i; break; }
          }
          if (idx >= 0) global.d.splice.apply(global.d, [idx + 1, 0].concat(list));
          else global.d = global.d.concat(list);
        }
        var payload = { action: 'addItemAfter', targetId: tid, payload: list };
        global.__uiActions.push(payload);
        sendMessage('__native_uiAction', JSON.stringify(payload));
      };

      // 支持双参 updateItem(targetId, item) 与单参 updateItem(item) 两种原生重载
      var updateItem = function(targetId, item) {
        if (arguments.length === 1 && targetId && typeof targetId === 'object') {
          item = targetId;
          targetId = item.id !== undefined ? item.id : (item.extra && item.extra.id !== undefined ? item.extra.id : '');
        }
        if (!item || typeof item !== 'object') return;
        var tid = String(targetId);
        if (Array.isArray(global.d)) {
          for (var i = 0; i < global.d.length; i++) {
            var it = global.d[i];
            if (_matchItemId(it, tid)) {
              for (var k in item) {
                if (k === 'extra' && item.extra && typeof item.extra === 'object') {
                  it.extra = Object.assign({}, it.extra || {}, item.extra);
                } else {
                  it[k] = item[k];
                }
              }
              break;
            }
          }
        }
        var payload = { action: 'updateItem', targetId: tid, payload: item };
        global.__uiActions.push(payload);
        sendMessage('__native_uiAction', JSON.stringify(payload));
      };

      var deleteItem = function(targetId) {
        var tid = String(targetId);
        if (Array.isArray(global.d)) {
          global.d = global.d.filter(function(it) { return !_matchItemId(it, tid); });
        }
        var payload = { action: 'deleteItem', targetId: tid };
        global.__uiActions.push(payload);
        sendMessage('__native_uiAction', JSON.stringify(payload));
      };

      var deleteItemByCls = function(cls) {
        var targetCls = String(cls || '').trim();
        if (!targetCls) return;
        if (Array.isArray(global.d)) {
          global.d = global.d.filter(function(it) { return !_matchItemCls(it, targetCls); });
        }
        var payload = { action: 'deleteItemByCls', cls: targetCls };
        global.__uiActions.push(payload);
        sendMessage('__native_uiAction', JSON.stringify(payload));
      };

      function _normalizeFoundItem(it) {
        if (!it || typeof it !== 'object') return it;
        if (typeof it.extra === 'string') {
          try { it.extra = JSON.parse(it.extra); } catch (_) { it.extra = {}; }
        }
        if (!it.extra || typeof it.extra !== 'object') {
          it.extra = {};
        }
        return it;
      }

      function findItem(targetId) {
        var tid = String(targetId != null ? targetId : '');
        var lists = [];
        if (Array.isArray(global.d)) lists.push(global.d);
        if (Array.isArray(global.__HK_ITEMS__)) lists.push(global.__HK_ITEMS__);
        var clicked = (global.MY_PARAMS && global.MY_PARAMS.__clickedItem && typeof global.MY_PARAMS.__clickedItem === 'object')
            ? global.MY_PARAMS.__clickedItem
            : null;
        if (typeof HikerCoreShim !== 'undefined' && typeof HikerCoreShim.findItemInList === 'function') {
          return HikerCoreShim.findItemInList(lists, tid, clicked) || { id: tid, title: '', url: '', extra: {} };
        }
        for (var li = 0; li < lists.length; li++) {
          var list = lists[li];
          for (var i = 0; i < list.length; i++) {
            var cand = _normalizeFoundItem(list[i]);
            if (_matchItemId(cand, tid)) return cand;
          }
          if (tid) {
            for (var j = 0; j < list.length; j++) {
              var it = _normalizeFoundItem(list[j]);
              if (it && (String(it.url || '').split('#')[0] === tid.split('#')[0] || String(it.title || '') === tid)) {
                return it;
              }
            }
          }
        }
        if (clicked) return _normalizeFoundItem(clicked);
        return { id: tid, title: '', url: '', extra: {} };
      }

      function hasItem(targetId) {
        var tid = String(targetId);
        if (!Array.isArray(global.d)) return false;
        for (var i = 0; i < global.d.length; i++) {
          if (_matchItemId(global.d[i], tid)) return true;
        }
        return false;
      }

      var findItemsByCls = function(cls) {
        var targetCls = String(cls || '').trim();
        var list = (Array.isArray(global.d) && global.d.length > 0)
            ? global.d
            : (Array.isArray(global.__HK_ITEMS__) ? global.__HK_ITEMS__ : null);
        if (!targetCls || !list) return [];
        if (typeof HikerCoreShim !== 'undefined' && typeof HikerCoreShim.findItemsByClsInList === 'function') {
          return HikerCoreShim.findItemsByClsInList(list, targetCls);
        }
        return list.map(_normalizeFoundItem).filter(function(it) { return _matchItemCls(it, targetCls); });
      };

      global.__nativeHostApi = global.__nativeHostApi || {};
      global.__nativeHostApi.addItemBefore = addItemBefore;
      global.__nativeHostApi.addItemAfter = addItemAfter;
      global.addItemBefore = addItemBefore;
      global.addItemAfter = addItemAfter;
      global.addItem = addItemAfter;
      global.updateItem = updateItem;
      global.deleteItem = deleteItem;
      global.deleteItemByCls = deleteItemByCls;
      global._findItem = findItem;
      global._findItemsByCls = findItemsByCls;
      global.findItem = findItem;
      global.hasItem = hasItem;
      global.findItemsByCls = findItemsByCls;
      if (typeof window !== 'undefined') {
        window.addItemBefore = addItemBefore;
        window.addItemAfter = addItemAfter;
        window.updateItem = updateItem;
        window.deleteItem = deleteItem;
        window.deleteItemByCls = deleteItemByCls;
        window._findItem = findItem;
        window._findItemsByCls = findItemsByCls;
        window.findItem = findItem;
        window.findItemsByCls = findItemsByCls;
      }

      function searchContains(title, keyword, caseInsensitive) {
        if (!title || !keyword) return false;
        var t = String(title);
        var k = String(keyword);
        if (caseInsensitive) {
          t = t.toLowerCase();
          k = k.toLowerCase();
        }
        return t.indexOf(k) !== -1;
      }
      global.searchContains = searchContains;

      // 批量任务执行器：自动递增 listenerParam.i 进度计数，兼容函数任务、提前中断信号与嵌套探活时间墙
      var _beDepth = 0;
      function batchExecute(tasks, listener) {
        var queue = Array.isArray(tasks) ? tasks.slice(0, 500) : [];
        var stop = false;
        var listenerFunc = typeof listener === 'function' ? listener : (listener && listener.func);
        var listenerParam = (listener && listener.param) || { i: 0, all: queue.length };
        if (typeof listenerParam === 'object' && listenerParam !== null) {
          if (!listenerParam.hasOwnProperty('i')) listenerParam.i = 0;
          if (!listenerParam.hasOwnProperty('all')) listenerParam.all = queue.length;
        }

        _beDepth++;
        var startTime = Date.now();
        // 嵌套批处理（如多域名探活 getUrl 内的 be）赋予 3500ms 短墙；外层批量提取放宽至 120000ms
        var maxBudgetMs = _beDepth > 1 ? 3500 : 120000;

        try {
          for (var i = 0; i < queue.length && !stop; i++) {
            if (Date.now() - startTime > maxBudgetMs) {
              stop = true;
              break;
            }
            var task = queue[i];
            var result = null;
            var error = null;
            try {
              if (typeof task === 'function') {
                result = task(i);
              } else if (task && typeof task.func === 'function') {
                result = task.func(task.param);
              }
            } catch (err) {
              error = err;
            }
            if (typeof listenerParam === 'object' && listenerParam !== null) {
              listenerParam.i = i + 1;
            }
            try {
              if (typeof listenerFunc === 'function') {
                var safeResult = error ? null : (result !== undefined ? result : null);
                var taskId = (task && typeof task === 'object' && task.id !== undefined) ? task.id : String(i);
                var listenerRes = listenerFunc(listenerParam, taskId, error, safeResult);
                if (listenerRes === 'break' || listenerRes === true) stop = true;
              }
            } catch (_) {}

            if (Date.now() - startTime > maxBudgetMs) {
              stop = true;
            }
          }
        } finally {
          _beDepth--;
        }
      }
      global.batchExecute = batchExecute;
      global.be = batchExecute;
      global.syncExecute = batchExecute;
      window.batchExecute = batchExecute;
      window.be = batchExecute;
      window.syncExecute = batchExecute;
      if (typeof globalThis !== 'undefined') {
        globalThis.batchExecute = batchExecute;
        globalThis.be = batchExecute;
        globalThis.syncExecute = batchExecute;
      }

      function showSelectOptions(opts) {
        if (!opts || typeof opts !== 'object') return '';
        var payload = { action: 'showSelectOptions', payload: opts };
        try {
          if (!Array.isArray(global.__uiActions)) global.__uiActions = [];
          global.__uiActions.push(payload);
        } catch (_) {}
        try {
          sendMessage('__native_uiAction', JSON.stringify(payload));
        } catch (_) {}
        return '';
      }
      global.showSelectOptions = showSelectOptions;
      window.showSelectOptions = showSelectOptions;
      if (typeof globalThis !== 'undefined') {
        globalThis.showSelectOptions = showSelectOptions;
      }

      // 增强 Function.prototype.toString 兼容 Rhino / 旧版 V8 元编程
      (function() {
        var origToString = Function.prototype.toString;
        Function.prototype.toString = function() {
          var s = origToString.call(this);
          if (typeof s === 'string') {
            var openParenIdx = s.indexOf('(');
            if (openParenIdx > 0) {
              var name = s.substring(0, openParenIdx).trim();
              if (name && name !== 'function' && name !== 'async' && name !== 'class' && name.indexOf('=>') === -1 && /^[A-Za-z_\$][\\w\$]*\$/.test(name)) {
                s = 'function ' + s;
              }
            }
            if (!s.endsWith(String.fromCharCode(10))) {
              s = s + String.fromCharCode(10);
            }
          }
          return s;
        };
      })();

      global.startProxyServer = function(proxyRule) {
        try {
          var res = sendMessage('__native_startProxyServer', String(proxyRule || ''));
          if (typeof res === 'string' && res.indexOf('http') === 0) return res;
        } catch (_) {}
        return "http://127.0.0.1:19896/proxy";
      };
      if (typeof global.downloadFile !== 'function') {
        global.downloadFile = function(url, path, headers) { return ''; };
      }
      if (typeof global.getPath !== 'function') {
        global.getPath = function(path) {
          var p = String(path || '');
          if (!p) return '';
          if (p.indexOf('hiker://files/') === 0 || p.indexOf('file://') !== 0) {
            try {
              var resolved = sendMessage('__native_getPath', p);
              if (typeof resolved === 'string' && resolved.length > 0) return resolved;
            } catch (_) {}
          }
          return p;
        };
      }

      function showLoading(text) { sendMessage('__native_showLoading', String(text || '正在加载...')); }
      function hideLoading() { sendMessage('__native_hideLoading', ''); }
      global.showLoading = showLoading;
      global.hideLoading = hideLoading;
    ''';
  }
}
