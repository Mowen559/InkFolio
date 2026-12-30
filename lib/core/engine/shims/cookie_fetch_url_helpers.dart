/// 海阔 fetch/Cookie 垫片共用的域名提取、URL 修饰符剥离与 Cookie 合并 JS 工具函数
class CookieFetchUrlHelpers {
  CookieFetchUrlHelpers._();

  static const String jsHelper = r'''
      function _extractDomain(url) {
        if (!url) return '';
        try {
          var str = String(url).trim();
          var m = str.match(/^https?:\/\/([^\/:]+)/i);
          if (m) return m[1].toLowerCase();
          var m2 = str.match(/^([a-zA-Z0-9.\-]+)(?:\/|$)/);
          return m2 ? m2[1].toLowerCase() : '';
        } catch (e) {
          return '';
        }
      }

      function _stripHikerUrlModifiers(u, stripOptions) {
        var s = String(u || '').trim().replace(/^hiker:\/\/empty##/i, '').trim();
        if (stripOptions) {
          var semi = s.indexOf(';');
          if (semi >= 0) s = s.substring(0, semi).trim();
        }
        var hash = s.indexOf('#');
        if (hash >= 0) s = s.substring(0, hash).trim();
        return s;
      }

      function _mergeCookies(oldCk, newCk) {
        var map = {};
        function parseIntoMap(s) {
          if (!s) return;
          var parts = String(s).split(';');
          for (var i = 0; i < parts.length; i++) {
            var seg = parts[i].trim();
            if (!seg) continue;
            var eq = seg.indexOf('=');
            if (eq > 0) {
              var k = seg.substring(0, eq).trim();
              var v = seg.substring(eq + 1).trim();
              var kLower = k.toLowerCase();
              if (k && kLower !== 'path' && kLower !== 'domain' && kLower !== 'expires' &&
                  kLower !== 'max-age' && kLower !== 'samesite' && kLower !== 'secure' && kLower !== 'httponly') {
                map[k] = v;
              }
            }
          }
        }
        parseIntoMap(oldCk);
        parseIntoMap(newCk);
        var res = [];
        for (var key in map) {
          res.push(key + '=' + map[key]);
        }
        return res.join('; ');
      }
''';
}
