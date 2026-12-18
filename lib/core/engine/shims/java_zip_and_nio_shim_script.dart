/// 海阔视界 JS 垫片：ZIP/GZIP 压缩流、readDir 与 NIO Paths 切片
class HikerJavaZipAndNioShimScript {
  HikerJavaZipAndNioShimScript._();

  static String build() {
    return r'''
      global.java.util = global.java.util || {};
      global.java.util.zip = global.java.util.zip || {};
      global.java.util.zip.ZipFile = function(fileOrPath) {
        this._path = (fileOrPath && typeof fileOrPath.getAbsolutePath === 'function') ? fileOrPath.getAbsolutePath() : String(fileOrPath || '');
        var raw = (typeof global.sendMessage === 'function') ? global.sendMessage('__native_zipList', this._path) : '[]';
        try { this._entries = typeof raw === 'string' ? JSON.parse(raw) : (raw || []); } catch (_) { this._entries = []; }
      };
      global.java.util.zip.ZipFile.prototype.getEntry = function(name) {
        var found = null;
        for (var i = 0; i < this._entries.length; i++) {
          if (this._entries[i].name === String(name || '')) { found = this._entries[i]; break; }
        }
        return found ? { getName: function() { return found.name; }, getSize: function() { return found.size || 0; }, isDirectory: function() { return Boolean(found.isDir); } } : null;
      };
      global.java.util.zip.ZipFile.prototype.getInputStream = function(entry) {
        var name = entry && typeof entry.getName === 'function' ? entry.getName() : String(entry || '');
        var b64 = (typeof global.sendMessage === 'function') ? global.sendMessage('__native_zipReadEntry', JSON.stringify({ path: this._path, entry: name })) : '';
        var text = '';
        try { text = (b64 && typeof atob === 'function') ? decodeURIComponent(escape(atob(b64))) : ''; } catch (_) { try { text = atob(b64 || ''); } catch (__) {} }
        return { _content: text, read: function() { return -1; }, close: function() {} };
      };
      global.java.util.zip.ZipFile.prototype.entries = function() {
        var list = this._entries.map(function(e) { return { getName: function() { return e.name; }, getSize: function() { return e.size || 0; }, isDirectory: function() { return Boolean(e.isDir); } }; });
        var idx = 0;
        return { hasMoreElements: function() { return idx < list.length; }, nextElement: function() { return list[idx++]; } };
      };
      global.java.util.zip.ZipFile.prototype.size = function() { return this._entries.length; };
      global.java.util.zip.ZipFile.prototype.close = function() {};

      function _readAllStreamBytes(stream) {
        if (!stream) return new Int8Array(0);
        if (stream._buf) return stream._buf.subarray ? stream._buf.subarray(stream._pos || 0) : stream._buf;
        var out = [], tmp = new Int8Array(4096), n;
        while (typeof stream.read === 'function' && (n = stream.read(tmp, 0, tmp.length)) > 0) {
          for (var i = 0; i < n; i++) out.push(tmp[i]);
        }
        return new Int8Array(out);
      }
      function _NativeInflaterStream(inputStream, mode) {
        var src = _readAllStreamBytes(inputStream), b64In = _zipBytesToB64(src);
        var b64Out = (typeof global.sendMessage === 'function' && b64In)
            ? global.sendMessage('__native_zlibInflate', JSON.stringify({ data: b64In, mode: mode }))
            : '';
        this._out = _zipB64ToInt8(b64Out);
        this._pos = 0;
      }
      _NativeInflaterStream.prototype.read = function(buf, off, len) {
        if (this._pos >= this._out.length) return -1;
        if (!buf) return this._out[this._pos++] & 0xff;
        var start = Math.max(0, off || 0), maxLen = Math.max(0, len === undefined ? (buf.length - start) : len);
        var count = Math.min(maxLen, this._out.length - this._pos);
        for (var i = 0; i < count; i++) buf[start + i] = this._out[this._pos++];
        return count;
      };
      _NativeInflaterStream.prototype.close = function() {};
      global.java.util.zip.Inflater = function(nowrap) { this._nowrap = Boolean(nowrap); };
      global.java.util.zip.Inflater.prototype.end = function() {};
      global.java.util.zip.InflaterInputStream = function(s, inf) { return new _NativeInflaterStream(s, (inf && inf._nowrap) ? 'nowrap' : 'zlib'); };
      global.java.util.zip.GZIPInputStream = function(s) { return new _NativeInflaterStream(s, 'gzip'); };

      if (typeof global.readDir !== 'function') {
        global.readDir = function(dirPath) {
          if (typeof global.sendMessage !== 'function') return [];
          var rawList = global.sendMessage('__native_listDirDetailed', JSON.stringify({ path: String(dirPath || '') }));
          var list = [];
          try {
            list = typeof rawList === 'string' ? JSON.parse(rawList) : rawList;
          } catch (_) {}
          if (!Array.isArray(list)) return [];
          return list.map(function(item) { return item.name; });
        };
      }

      if (!global.java.nio) global.java.nio = {};
      if (!global.java.nio.file) global.java.nio.file = {};
      if (!global.java.nio.file.Paths) {
        var _normPath = function(raw) {
          var s = String(raw || '').replace(/\\/g, '/'), prefix = '';
          var m = /^([a-zA-Z]+:\/\/|\/)/.exec(s);
          if (m) { prefix = m[1]; s = s.slice(prefix.length); }
          var parts = s.split('/'), out = [];
          for (var i = 0; i < parts.length; i++) {
            var seg = parts[i];
            if (!seg || seg === '.') continue;
            if (seg === '..') {
              if (out.length > 0 && out[out.length - 1] !== '..') out.pop();
              else if (!prefix) out.push('..');
            } else out.push(seg);
          }
          return prefix + out.join('/');
        };
        var _makePath = function(str) {
          return {
            _p: String(str || ''),
            normalize: function() { return _makePath(_normPath(this._p)); },
            toString: function() { return this._p; },
            getFileName: function() { var i = this._p.lastIndexOf('/'); return _makePath(i >= 0 ? this._p.slice(i + 1) : this._p); }
          };
        };
        global.java.nio.file.Paths = {
          get: function() {
            return _makePath(Array.prototype.slice.call(arguments).filter(function(a) { return a != null && String(a) !== ''; }).map(String).join('/'));
          }
        };
      }
    ''';
  }
}
