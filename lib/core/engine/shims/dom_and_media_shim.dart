/// 海阔视界 JS 垫片：Hex/QR 编解码、UI Action、WebProxy、DOM/XPath 与条目检索
class HikerDomAndMediaShim {
  HikerDomAndMediaShim._();

  static String build() {
    return r'''
      global.hexToBytes = function(hex) {
        var clean = String(hex || '').replace(/[^0-9a-fA-F]/g, '');
        var out = [];
        for (var i = 0; i + 1 < clean.length; i += 2) {
          out.push(parseInt(clean.substr(i, 2), 16));
        }
        return out;
      };
      global.hexToBase64 = function(hex) {
        try {
          var res = sendMessage('__native_codec', JSON.stringify({ op: 'hexToBase64', value: String(hex || '') }));
          return typeof res === 'string' ? res : '';
        } catch (_) { return ''; }
      };
      global.writeHexFile = function(filePath, hexStr) {
        try {
          var res = sendMessage('__native_writeHexFile', JSON.stringify({ path: String(filePath || ''), hex: String(hexStr || '') }));
          return res === 'true' || res === true;
        } catch (_) { return false; }
      };
      global.saveImage = function(urlOrHex, savePath) {
        var src = String(urlOrHex || '').trim();
        if (!src) return '';
        var dst = String(savePath || ('hiker://files/cache/img_' + Date.now() + '.jpg'));
        if (src.indexOf('http://') === 0 || src.indexOf('https://') === 0) {
          var hex = global.fetch(src, { toHex: true });
          if (hex && global.writeHexFile(dst, hex)) return dst;
          return '';
        }
        if (/^[0-9a-fA-F]+$/.test(src) && src.length >= 16) {
          return global.writeHexFile(dst, src) ? dst : '';
        }
        return dst;
      };
      global.createQRCode = function(text) {
        var raw = String(text || '');
        if (!raw) return '';
        var escaped = raw.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
        var svg = '<svg xmlns="http://www.w3.org/2000/svg" width="240" height="240"><rect width="100%" height="100%" fill="#fff"/><text x="12" y="120" font-size="12" fill="#111">' + escaped.slice(0, 64) + '</text></svg>';
        return 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg);
      };
      window.hexToBytes = global.hexToBytes;
      window.hexToBase64 = global.hexToBase64;
      window.writeHexFile = global.writeHexFile;
      window.saveImage = global.saveImage;
      window.createQRCode = global.createQRCode;

      global.showSelectOptions = function(titleOrOpts, options, callback) {
        var payload = (titleOrOpts && typeof titleOrOpts === 'object')
          ? titleOrOpts
          : { title: String(titleOrOpts || '请选择'), options: Array.isArray(options) ? options : [], callback: typeof callback === 'function' ? callback.toString() : String(callback || '') };
        var actionObj = { action: 'showSelectOptions', payload: payload };
        try {
          if (!Array.isArray(global.__uiActions)) global.__uiActions = [];
          global.__uiActions.push(actionObj);
        } catch (_) {}
        try {
          sendMessage('__native_uiAction', JSON.stringify(actionObj));
        } catch (_) {}
      };
      global.backToHome = function() {
        try { sendMessage('__native_uiAction', JSON.stringify({ action: 'backToHome' })); } catch (_) {}
      };
      global.back = function(refresh) {
        try { sendMessage('__native_back', JSON.stringify({ refresh: !!refresh })); } catch (_) {}
      };
      global.closeMe = function() {
        try { sendMessage('__native_back', JSON.stringify({ refresh: false })); } catch (_) {}
      };
      global.setPageReverse = function(reverse) {
        try { sendMessage('__native_uiAction', JSON.stringify({ action: 'setPageReverse', payload: !!reverse })); } catch (_) {}
      };
      window.showSelectOptions = global.showSelectOptions;
      window.backToHome = global.backToHome;
      window.back = global.back;
      window.closeMe = global.closeMe;
      window.setPageReverse = global.setPageReverse;

      global.png2Ts = function(raw) {
        try {
          var res = sendMessage('__native_png2Ts', JSON.stringify({ value: String(raw || '') }));
          return typeof res === 'string' ? res : '';
        } catch (_) { return ''; }
      };
      global.addWebProxyRule = function(ruleId, config) {
        try {
          return sendMessage('__native_webProxy', JSON.stringify({ op: 'add', id: String(ruleId || ''), config: config })) || '';
        } catch (_) { return ''; }
      };
      global.refreshWebProxyRule = function(ruleId, config) {
        try {
          return sendMessage('__native_webProxy', JSON.stringify({ op: 'refresh', id: String(ruleId || ''), config: config })) || '';
        } catch (_) { return ''; }
      };
      global.removeWebProxyRule = function(ruleId) {
        try {
          var res = sendMessage('__native_webProxy', JSON.stringify({ op: 'remove', id: String(ruleId || '') }));
          return res === 'true' || res === true;
        } catch (_) { return false; }
      };
      global.proxyClearM3u8 = function() {
        try {
          sendMessage('__native_webProxy', JSON.stringify({ op: 'clearM3u8' }));
          return true;
        } catch (_) { return false; }
      };
      global.toCorrectJSONString = function(raw) {
        try {
          var res = sendMessage('__native_codec', JSON.stringify({ op: 'toCorrectJson', value: String(raw ?? '') }));
          return typeof res === 'string' ? res : String(raw ?? '');
        } catch (_) { return String(raw ?? ''); }
      };
      global.copyFiles = function(src, dst) {
        try {
          var res = sendMessage('__native_copyFiles', JSON.stringify({ src: String(src || ''), dst: String(dst || '') }));
          return res === 'true' || res === true;
        } catch (_) { return false; }
      };
      window.png2Ts = global.png2Ts;
      window.addWebProxyRule = global.addWebProxyRule;
      window.refreshWebProxyRule = global.refreshWebProxyRule;
      window.removeWebProxyRule = global.removeWebProxyRule;
      window.proxyClearM3u8 = global.proxyClearM3u8;
      window.toCorrectJSONString = global.toCorrectJSONString;
      window.copyFiles = global.copyFiles;

      // 核心对齐 1: 顶层全局 md5 哈希支持
      global.md5 = function(str) {
        try {
          if (typeof CryptoJS !== 'undefined' && CryptoJS.MD5) {
            return CryptoJS.MD5(String(str != null ? str : '')).toString();
          }
        } catch (_) {}
        return '';
      };
      window.md5 = global.md5;

      // 核心对齐 2: DOM 带下划线基础函数与多级列表拆解
      global._pd = function(html, rule, baseUrl) {
        return typeof global.pd === 'function' ? global.pd(html, rule, baseUrl) : '';
      };
      global._pdfh = function(html, rule) {
        return typeof global.pdfh === 'function' ? global.pdfh(html, rule) : '';
      };
      global._pdfa = function(html, rule) {
        return typeof global.pdfa === 'function' ? global.pdfa(html, rule) : [];
      };
      global._pdfl = function(html, r1, r2, r3, r4, r5) {
        var list = global._pdfa(html, r1);
        if (!Array.isArray(list)) return [];
        return list.map(function(item) {
          return {
            v1: r2 ? global._pdfh(item, r2) : '',
            v2: r3 ? global._pdfh(item, r3) : '',
            v3: r4 ? global._pdfh(item, r4) : '',
            v4: r5 ? global._pdfh(item, r5) : ''
          };
        });
      };
      global.pdfl = global._pdfl;
      window._pd = global._pd;
      window._pdfh = global._pdfh;
      window._pdfa = global._pdfa;
      window._pdfl = global._pdfl;
      window.pdfl = global.pdfl;

      // 核心对齐 3: joinUrl 与路径智能拼接 (combinPath / combinePath)
      global.joinUrl = function(base, rel) {
        if (!rel) return String(base || '');
        if (!base) return String(rel || '');
        try {
          if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(rel)) return rel;
          if (rel.indexOf('//') === 0) {
            var scheme = base.indexOf('https:') === 0 ? 'https:' : 'http:';
            return scheme + rel;
          }
          var cleanBase = String(base).split(';')[0].trim();
          var bUrl = cleanBase.match(/^https?:\/\/[^\/]+/i);
          var root = bUrl ? bUrl[0] : '';
          if (rel.charAt(0) === '/') return root + rel;
          var pathPart = cleanBase.replace(/\?.*$/, '').replace(/#.*$/, '');
          var lastSlash = pathPart.lastIndexOf('/');
          var dir = lastSlash > 8 ? pathPart.substring(0, lastSlash + 1) : cleanBase + '/';
          return dir + rel;
        } catch (_) {
          return rel;
        }
      };
      global.combinPath = global.joinUrl;
      global.combinePath = global.joinUrl;
      window.joinUrl = global.joinUrl;
      window.combinPath = global.combinPath;
      window.combinePath = global.combinePath;

      // 核心对齐 4: 动态项检索 _findItem / _findItemsByCls
      global._findItem = function(id) {
        var targetId = String(id != null ? id : '');
        var list = (Array.isArray(global.d) ? global.d : (global.__HK_ITEMS__ && Array.isArray(global.__HK_ITEMS__) ? global.__HK_ITEMS__ : null));
        if (list) {
          for (var i = 0; i < list.length; i++) {
            var it = list[i];
            if (it && (String(it.id) === targetId || (it.extra && String(it.extra.id) === targetId))) {
              if (it && (!it.extra || typeof it.extra !== 'object')) {
                it.extra = {};
              }
              return it;
            }
          }
        }
        return { id: targetId, title: '', url: '', extra: {} };
      };
      global._findItemsByCls = function(cls) {
        var targetCls = String(cls != null ? cls : '');
        var list = (Array.isArray(global.d) ? global.d : (global.__HK_ITEMS__ && Array.isArray(global.__HK_ITEMS__) ? global.__HK_ITEMS__ : null));
        if (!list) return [];
        return list.filter(function(it) {
          var c = (it && it.cls) || (it && it.extra && it.extra.cls);
          if (!c) return false;
          return typeof c === 'string' && (c === targetCls || c.split(' ').indexOf(targetCls) !== -1);
        });
      };
      global.findItem = global._findItem;
      global.findItemsByCls = global._findItemsByCls;
      window._findItem = global._findItem;
      window._findItemsByCls = global._findItemsByCls;
      window.findItem = global.findItem;
      window.findItemsByCls = global.findItemsByCls;

      // 核心对齐 5: 编码转换函数 decodeStr 与 encodeStr
      global.decodeStr = function(str, charset) {
        var s = String(str != null ? str : '');
        var cs = String(charset || 'UTF-8').toUpperCase();
        try {
          if (cs === 'UTF-8' || cs === 'UTF8') return decodeURIComponent(s);
          var res = sendMessage('__native_codec', JSON.stringify({ op: 'decodeStr', value: s, charset: cs }));
          return typeof res === 'string' && res.length > 0 ? res : decodeURIComponent(s);
        } catch (_) { return s; }
      };
      global.encodeStr = function(str, charset) {
        var s = String(str != null ? str : '');
        var cs = String(charset || 'UTF-8').toUpperCase();
        try {
          if (cs === 'UTF-8' || cs === 'UTF8') return encodeURIComponent(s);
          var res = sendMessage('__native_codec', JSON.stringify({ op: 'encodeStr', value: s, charset: cs }));
          return typeof res === 'string' && res.length > 0 ? res : encodeURIComponent(s);
        } catch (_) { return s; }
      };
      window.decodeStr = global.decodeStr;
      window.encodeStr = global.encodeStr;

      // 核心对齐 6: 变量自省 listMyVarKeys
      global.listMyVarKeys = function(ruleTitle) {
        try {
          var res = sendMessage('__native_listMyVarKeys', String(ruleTitle || ''));
          if (typeof res === 'string' && res.charAt(0) === '[') return JSON.parse(res);
          return Array.isArray(res) ? res : [];
        } catch (_) { return []; }
      };
      window.listMyVarKeys = global.listMyVarKeys;

      // 核心对齐 7: XPath 解析器支持 (xpath / xpathArray / xpa)
      global.xpath = function(html, exp) {
        try {
          return sendMessage('__native_parseDom', JSON.stringify({
            html: String(html || ''),
            selector: String(exp || ''),
            array: false,
            isXpath: true
          })) || '';
        } catch (_) { return ''; }
      };
      global.xpathArray = function(html, exp) {
        try {
          var res = sendMessage('__native_parseDom', JSON.stringify({
            html: String(html || ''),
            selector: String(exp || ''),
            array: true,
            isXpath: true
          }));
          if (Array.isArray(res)) return res;
          if (typeof res === 'string' && res.charAt(0) === '[') return JSON.parse(res);
          return [];
        } catch (_) { return []; }
      };
      global.xpa = global.xpathArray;
      window.xpath = global.xpath;
      window.xpathArray = global.xpathArray;
      window.xpa = global.xpa;
    ''';
  }
}
