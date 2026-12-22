import 'gm_userscript_shim.dart';

/// 海阔视界 JS 垫片：Hex/QR 编解码、UI Action、WebProxy、DOM/XPath 与条目检索
class HikerDomAndMediaShim {
  HikerDomAndMediaShim._();

  static String build() {
    return r'''
      if (typeof HikerCoreShim !== 'undefined' && typeof HikerCoreShim.attachDomMediaAliases === 'function') {
        HikerCoreShim.attachDomMediaAliases(global);
      } else {
        global.hexToBytes = function(hex) {
          var clean = String(hex || '').replace(/[^0-9a-fA-F]/g, '');
          var out = [];
          for (var i = 0; i + 1 < clean.length; i += 2) out.push(parseInt(clean.substr(i, 2), 16));
          return out;
        };
        window.hexToBytes = global.hexToBytes;
      }
      global.createQRCode = function(text, autoClose) {
        var raw = String(text || '').trim();
        if (!raw) return '';
        try {
          sendMessage('__native_uiAction', JSON.stringify({
            action: 'showQRCode',
            payload: { text: raw, autoClose: autoClose !== false }
          }));
        } catch (_) {}
        var escaped = raw.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
        return 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="240" height="240"><rect width="100%" height="100%" fill="#fff"/><text x="12" y="120" font-size="12" fill="#111">' + escaped.slice(0, 64) + '</text></svg>');
      };
      window.createQRCode = global.createQRCode;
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
      window.hexToBase64 = global.hexToBase64;
      window.writeHexFile = global.writeHexFile;
      window.saveImage = global.saveImage;
      global.unzip = function(zipPath, targetDir) {
        try {
          var res = sendMessage('__native_unzip', JSON.stringify({
            zipPath: String(zipPath || ''),
            targetDir: String(targetDir || '')
          }));
          return res === 'true' || res === true;
        } catch (_) { return false; }
      };
      global.shareText = function(text) {
        var content = String(text == null ? '' : text);
        try {
          if (typeof global.copy === 'function') global.copy(content);
          sendMessage('__native_uiAction', JSON.stringify({
            action: 'shareText',
            payload: { text: content }
          }));
        } catch (_) {}
        return true;
      };
      window.unzip = global.unzip;
      window.shareText = global.shareText;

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
      global.isImagePath = function(p) {
        return /\.(?:png|jpe?g|gif|webp|bmp|svg|ico|avif|tiff?|heic)(?:[?#]|$)/i.test(String(p || '').trim());
      };
      window.isImagePath = global.isImagePath;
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

      // 核心对齐 1: 顶层全局 md5 哈希支持（Direct FFI 优先）
      global.md5 = function(str) {
        if (typeof global.__native_ffi_digestHex === 'function') {
          try { return String(global.__native_ffi_digestHex('MD5', String(str != null ? str : '')) || ''); } catch (_) {}
        }
        try {
          if (typeof CryptoJS !== 'undefined' && CryptoJS.MD5) {
            return CryptoJS.MD5(String(str != null ? str : '')).toString();
          }
        } catch (_) {}
        return String(sendMessage('__native_md5', String(str != null ? str : '')) || '');
      };
      window.md5 = global.md5;

      // 核心对齐 2 & 3: DOM 别名 (_pd/_pdfh/_pdfa/_pdfl) 与 joinUrl 已收敛至 HikerCoreShim.attachDomMediaAliases
      if (typeof global.joinUrl !== 'function') {
        global.joinUrl = function(base, rel) { return !rel ? String(base || '') : String(rel); };
        global.combinPath = global.joinUrl;
        global.combinePath = global.joinUrl;
      }

      // 核心对齐 4: 动态项检索 _findItem / _findItemsByCls（单一来源复用 SandboxUiActionsScript，禁止重复覆盖）
      if (typeof global.findItem === 'function') {
        global._findItem = global.findItem;
      }
      if (typeof global.findItemsByCls === 'function') {
        global._findItemsByCls = global.findItemsByCls;
      }
      if (typeof window !== 'undefined') {
        window._findItem = global._findItem || global.findItem;
        window._findItemsByCls = global._findItemsByCls || global.findItemsByCls;
        window.findItem = global.findItem;
        window.findItemsByCls = global.findItemsByCls;
      }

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
    ''' + GmUserscriptShim.build();
  }
}
