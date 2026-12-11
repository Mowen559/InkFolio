/// 海阔视界 JS 垫片：Java IO (`java.io.File`)、NIO (`java.nio.file.Files`) 与 `readDir` 辅助切片
class HikerJavaIoFileShimScript {
  HikerJavaIoFileShimScript._();

  static String build() {
    return r'''
      global.java = global.java || {};
      global.Packages = global.Packages || {};
      global.Packages.java = global.java;
      global.java.io = global.java.io || {};

      function _cleanJavaFilePath(rawPath, subName) {
        var full = (rawPath === null || rawPath === undefined) ? '' : String(rawPath).trim();
        if (full.length >= 2 && ((full[0] === '"' && full[full.length - 1] === '"') || (full[0] === "'" && full[full.length - 1] === "'"))) {
          full = full.slice(1, -1).trim();
        }
        full = full.replace(/^\/([a-zA-Z]:)/, '$1').replace(/\\/g, '/');
        if (subName !== undefined && subName !== null && String(subName).length > 0) {
          var cleanSub = String(subName).replace(/\\/g, '/').replace(/^\/+/, '');
          full = full.replace(/\/+$/, '') + '/' + cleanSub;
        }
        if (/^[a-zA-Z]:$/.test(full)) full = full + '/';
        return full;
      }

      global.java.io.File = function(pathStr, subName, _prefetchedStat) {
        var isPrefetched = Boolean(_prefetchedStat && typeof _prefetchedStat === 'object');
        var full = isPrefetched ? String(_prefetchedStat.path || pathStr || '') : _cleanJavaFilePath(pathStr, subName);
        this.path = full;
        this._stat = isPrefetched ? _prefetchedStat : null;
      };

      global.java.io.File.prototype._queryStat = function() {
        if (this._stat) return this._stat;
        if (typeof global.sendMessage === 'function') {
          try {
            var raw = global.sendMessage('__native_fileStat', this.path);
            var st = typeof raw === 'string' ? JSON.parse(raw) : raw;
            if (st && typeof st === 'object') return st;
          } catch (_) {}
        }
        var ex = Boolean(global.fileExist && global.fileExist(this.path));
        return { exists: ex, isDirectory: ex, isFile: ex, size: 0, mtime: 0 };
      };

      global.java.io.File.prototype.exists = function() {
        var full = this.path;
        if (/[\/\\]chaquopy[\/\\]/i.test(full) || /[\/\\]chaquopy$/i.test(full)) {
          if (/chaquopy\.apk$|classes\.dex$|arm64-v8a$|libs_py$|chaquopy_rt\.jar$/i.test(full)) return true;
        }
        if (this._stat) return this._stat.exists !== false;
        return Boolean(this._queryStat().exists);
      };

      global.java.io.File.prototype.getName = function() {
        var p = String(this.path).replace(/[\/\\]+$/, '');
        var idx = Math.max(p.lastIndexOf('/'), p.lastIndexOf('\\'));
        return idx >= 0 ? p.substring(idx + 1) : p;
      };

      global.java.io.File.prototype.getAbsolutePath = function() {
        return this.path;
      };

      global.java.io.File.prototype.getPath = function() {
        return this.path;
      };

      global.java.io.File.prototype.getParent = function() {
        var p = String(this.path || '').replace(/[\/\\]+$/, '');
        var idx = Math.max(p.lastIndexOf('/'), p.lastIndexOf('\\'));
        if (idx > 0) {
          var parent = p.substring(0, idx);
          return /^[a-zA-Z]:$/.test(parent) ? (parent + '/') : parent;
        }
        return idx === 0 ? '/' : null;
      };

      global.java.io.File.prototype.getParentFile = function() {
        var parent = this.getParent();
        return parent ? new global.java.io.File(parent) : null;
      };

      global.java.io.File.prototype.renameTo = function(dest) {
        if (typeof global.sendMessage !== 'function') return false;
        var dstPath = (dest && typeof dest.getAbsolutePath === 'function')
            ? dest.getAbsolutePath()
            : _cleanJavaFilePath(dest && dest.path !== undefined ? dest.path : dest);
        var ok = global.sendMessage('__native_renameFile', JSON.stringify({ src: this.path, dst: dstPath }));
        if (ok === true || ok === 'true') { this._stat = null; return true; }
        return false;
      };

      global.java.io.File.prototype['delete'] = function() {
        if (typeof global.sendMessage !== 'function') return false;
        this._stat = null;
        var res = global.sendMessage('__native_deleteFile', this.path);
        return Boolean(res === true || res === 'true');
      };

      global.java.io.File.prototype.createNewFile = function() {
        if (this.exists()) return false;
        if (typeof global.sendMessage !== 'function') return false;
        return Boolean(global.sendMessage('__native_writeFile', JSON.stringify({ path: this.path, content: '' })));
      };

      global.java.io.File.prototype.toPath = function() {
        return this.path;
      };

      global.java.io.File.prototype.isDirectory = function() {
        var full = this.path;
        if (/arm64-v8a$|libs_py$|chaquopy$/i.test(full)) return true;
        return Boolean(this._queryStat().isDirectory);
      };

      global.java.io.File.prototype.isFile = function() {
        var full = this.path;
        if (/chaquopy\.apk$|classes\.dex$|chaquopy_rt\.jar$/i.test(full)) return true;
        return Boolean(this._queryStat().isFile);
      };

      global.java.io.File.prototype.length = function() {
        return Number(this._queryStat().size || 0);
      };

      global.java.io.File.prototype.lastModified = function() {
        return Number(this._queryStat().mtime || 0);
      };

      global.java.io.File.prototype.mkdir = function() {
        return this.mkdirs();
      };

      global.java.io.File.prototype.mkdirs = function() {
        if (typeof global.sendMessage !== 'function') return true;
        var res = global.sendMessage('__native_mkdirs', this.path);
        return Boolean(res === true || res === 'true');
      };

      global.java.io.File.prototype.listFiles = function() {
        if (typeof global.sendMessage !== 'function') return [];
        var rawList = global.sendMessage('__native_listDirDetailed', JSON.stringify({ path: this.path }));
        var list = [];
        try {
          list = typeof rawList === 'string' ? JSON.parse(rawList) : rawList;
        } catch (_) {}
        if (!Array.isArray(list)) return [];
        var out = new Array(list.length);
        for (var i = 0; i < list.length; i++) {
          var item = list[i];
          out[i] = new global.java.io.File(item.path, undefined, item);
        }
        return out;
      };

      global.java.nio = global.java.nio || {};
      global.java.nio.file = global.java.nio.file || {};
      global.java.nio.file.StandardCopyOption = { REPLACE_EXISTING: 1 };
      global.java.nio.file.Files = {
        copy: function(src, dst, opt) {
          var s = (typeof src === 'object' && src !== null && src.path) ? src.path : String(src);
          var d = (typeof dst === 'object' && dst !== null && dst.path) ? dst.path : String(dst);
          if (typeof global.sendMessage === 'function') {
            var ok = global.sendMessage('__native_copyFiles', JSON.stringify({ src: s, dst: d }));
            if (ok === true || ok === 'true') return true;
            throw new Error('java.nio.file.Files.copy failed: ' + s + ' -> ' + d);
          }
          return true;
        },
        readAllBytes: function(p) {
          var target = (typeof p === 'object' && p !== null && p.path) ? p.path : String(p || '');
          if (typeof global.sendMessage !== 'function') return [];
          var b64 = global.sendMessage('__native_readFileBytes', target);
          if (!b64 || typeof b64 !== 'string') return [];
          try {
            var bin = (typeof atob === 'function') ? atob(b64) : '';
            var out = new Uint8Array(bin.length);
            for (var i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
            return out;
          } catch (_) { return []; }
        }
      };

      global.java.io.FileReader = function(fileOrPath) {
        var p = (fileOrPath && typeof fileOrPath.getAbsolutePath === 'function') ? fileOrPath.getAbsolutePath() : String(fileOrPath || '');
        this._content = (typeof global.sendMessage === 'function') ? String(global.sendMessage('__native_readFile', p) || '') : '';
        this._pos = 0;
      };
      global.java.io.FileReader.prototype.read = function() {
        return this._pos >= this._content.length ? -1 : this._content.charCodeAt(this._pos++);
      };
      global.java.io.FileReader.prototype.close = function() {};

      global.java.io.InputStreamReader = function(inStream) {
        this._content = (inStream && typeof inStream._content === 'string') ? inStream._content : '';
        this._pos = 0;
      };
      global.java.io.InputStreamReader.prototype.read = global.java.io.FileReader.prototype.read;
      global.java.io.InputStreamReader.prototype.close = function() {};

      global.java.io.BufferedReader = function(reader) {
        var raw = (reader && typeof reader._content === 'string') ? reader._content : '';
        this._raw = raw;
        this._rawPos = 0;
        this._lines = raw.length === 0 ? [] : raw.replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n');
        if (this._lines.length > 0 && raw.endsWith('\n')) this._lines.pop();
        this._idx = 0;
      };
      global.java.io.BufferedReader.prototype.readLine = function() {
        return this._idx >= this._lines.length ? null : this._lines[this._idx++];
      };
      global.java.io.BufferedReader.prototype.read = function(buf, off, len) {
        if (this._rawPos >= this._raw.length) return -1;
        if (!buf) return this._raw.charCodeAt(this._rawPos++);
        var start = Math.max(0, off || 0);
        var maxLen = Math.max(0, len === undefined ? (buf.length - start) : len);
        var count = Math.min(maxLen, this._raw.length - this._rawPos);
        for (var i = 0; i < count; i++) buf[start + i] = this._raw.charCodeAt(this._rawPos++);
        return count;
      };
      global.java.io.BufferedReader.prototype.close = function() {};

      global.java.lang = global.java.lang || {};
      global.java.lang.Character = global.java.lang.Character || {};
      if (!global.java.lang.Character.TYPE) global.java.lang.Character.TYPE = 'char';
      if (global.java.lang.StringBuilder && global.java.lang.StringBuilder.prototype) {
        var _origSbAppend = global.java.lang.StringBuilder.prototype.append;
        global.java.lang.StringBuilder.prototype.append = function(val, off, len) {
          if (arguments.length >= 3 && val && typeof val.length === 'number') {
            var s = '';
            var start = Math.max(0, off || 0);
            var end = Math.min(val.length, start + (len || 0));
            for (var i = start; i < end; i++) s += String.fromCharCode(val[i] & 0xffff);
            return _origSbAppend.call(this, s);
          }
          return _origSbAppend.call(this, val);
        };
      }

      global.java.io.FileInputStream = function(fileOrPath) {
        var p = (fileOrPath && typeof fileOrPath.getAbsolutePath === 'function') ? fileOrPath.getAbsolutePath() : String(fileOrPath || '');
        var b64 = (typeof global.sendMessage === 'function') ? global.sendMessage('__native_readFileBytes', p) : '';
        this._buf = b64 ? _zipB64ToInt8(b64) : new Int8Array(0);
        this._pos = 0;
      };
      global.java.io.FileInputStream.prototype.read = function(buf, off, len) {
        if (this._pos >= this._buf.length) return -1;
        if (!buf) return this._buf[this._pos++] & 0xff;
        var start = Math.max(0, off || 0);
        var maxLen = Math.max(0, len === undefined ? (buf.length - start) : len);
        var count = Math.min(maxLen, this._buf.length - this._pos);
        for (var i = 0; i < count; i++) buf[start + i] = this._buf[this._pos++];
        return count;
      };
      global.java.io.FileInputStream.prototype.close = function() {};

      global.java.io.FileOutputStream = function(fileOrPath) {
        this._path = (fileOrPath && typeof fileOrPath.getAbsolutePath === 'function') ? fileOrPath.getAbsolutePath() : String(fileOrPath || '');
        this._chunks = [];
      };
      global.java.io.FileOutputStream.prototype.write = function(buf, off, len) {
        if (typeof buf === 'number') { this._chunks.push(buf & 0xff); return; }
        if (!buf || typeof buf.length !== 'number') return;
        var start = Math.max(0, off || 0);
        var count = len === undefined ? (buf.length - start) : Math.min(buf.length - start, Math.max(0, len));
        for (var i = 0; i < count; i++) this._chunks.push(buf[start + i] & 0xff);
      };
      global.java.io.FileOutputStream.prototype.flush = function() {};
      global.java.io.FileOutputStream.prototype.close = function() {
        if (!this._path || typeof global.sendMessage !== 'function') return;
        var hex = '';
        for (var i = 0; i < this._chunks.length; i++) hex += ('0' + (this._chunks[i] & 0xff).toString(16)).slice(-2);
        if (hex) global.sendMessage('__native_writeHexFile', JSON.stringify({ path: this._path, hex: hex }));
        else global.sendMessage('__native_writeFile', JSON.stringify({ path: this._path, content: '' }));
      };

      global.java.io.FileWriter = function(fileOrPath, append) {
        this._path = (fileOrPath && typeof fileOrPath.getAbsolutePath === 'function') ? fileOrPath.getAbsolutePath() : String(fileOrPath || '');
        this._append = Boolean(append);
        if (!this._append && this._path && typeof global.sendMessage === 'function') {
          global.sendMessage('__native_writeFile', JSON.stringify({ path: this._path, content: '', append: false }));
        }
      };
      global.java.io.FileWriter.prototype.write = function(str) {
        if (!this._path || str === null || str === undefined || typeof global.sendMessage !== 'function') return;
        global.sendMessage('__native_writeFile', JSON.stringify({ path: this._path, content: String(str), append: true }));
      };
      global.java.io.FileWriter.prototype.append = function(str) { this.write(str); return this; };
      global.java.io.FileWriter.prototype.flush = function() {};
      global.java.io.FileWriter.prototype.close = function() {};

      global.java.io.BufferedWriter = function(writer) { this._writer = writer; };
      global.java.io.BufferedWriter.prototype.write = function(s) { if (this._writer) this._writer.write(s); };
      global.java.io.BufferedWriter.prototype.newLine = function() { this.write('\n'); };
      global.java.io.BufferedWriter.prototype.flush = function() {};
      global.java.io.BufferedWriter.prototype.close = function() {};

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

      global.java.nio = global.java.nio || {};
      global.java.nio.charset = global.java.nio.charset || {};
      if (!global.java.nio.charset.StandardCharsets) {
        global.java.nio.charset.StandardCharsets = {
          UTF_8: { name: function() { return 'UTF-8'; } },
          ISO_8859_1: { name: function() { return 'ISO-8859-1'; } },
          US_ASCII: { name: function() { return 'US-ASCII'; } }
        };
      }

      var _zipB64Chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
      function _zipBytesToB64(bytes) {
        if (typeof global.base64Encode === 'function') {
          var copy = new Uint8Array(bytes ? bytes.length : 0);
          for (var i = 0; i < copy.length; i++) copy[i] = bytes[i] & 0xff;
          return global.base64Encode(copy);
        }
        var out = '';
        for (var i = 0; i < (bytes ? bytes.length : 0); i += 3) {
          var b0 = bytes[i] & 0xff;
          var b1 = (i + 1 < bytes.length) ? (bytes[i + 1] & 0xff) : 0;
          var b2 = (i + 2 < bytes.length) ? (bytes[i + 2] & 0xff) : 0;
          out += _zipB64Chars[b0 >> 2] + _zipB64Chars[((b0 & 3) << 4) | (b1 >> 4)];
          out += (i + 1 < bytes.length) ? _zipB64Chars[((b1 & 15) << 2) | (b2 >> 6)] : '=';
          out += (i + 2 < bytes.length) ? _zipB64Chars[b2 & 63] : '=';
        }
        return out;
      }
      function _zipB64ToInt8(b64) {
        var clean = String(b64 || '').replace(/[^A-Za-z0-9+/=]/g, '');
        if (!clean) return new Int8Array(0);
        var pad = clean.endsWith('==') ? 2 : (clean.endsWith('=') ? 1 : 0);
        var out = new Int8Array((clean.length * 3) / 4 - pad);
        var p = 0;
        for (var i = 0; i < clean.length; i += 4) {
          var c0 = _zipB64Chars.indexOf(clean[i]);
          var c1 = _zipB64Chars.indexOf(clean[i + 1]);
          var c2 = _zipB64Chars.indexOf(clean[i + 2]);
          var c3 = _zipB64Chars.indexOf(clean[i + 3]);
          out[p++] = ((c0 << 2) | (c1 >> 4)) & 0xff;
          if (c2 >= 0 && p < out.length) out[p++] = (((c1 & 15) << 4) | (c2 >> 2)) & 0xff;
          if (c3 >= 0 && p < out.length) out[p++] = (((c2 & 3) << 6) | c3) & 0xff;
        }
        return out;
      }
      function _readAllStreamBytes(stream) {
        if (!stream) return new Int8Array(0);
        if (stream._buf) return stream._buf.subarray ? stream._buf.subarray(stream._pos || 0) : stream._buf;
        var out = [];
        var tmp = new Int8Array(4096);
        var n;
        while (typeof stream.read === 'function' && (n = stream.read(tmp, 0, tmp.length)) > 0) {
          for (var i = 0; i < n; i++) out.push(tmp[i]);
        }
        return new Int8Array(out);
      }
      function _NativeInflaterStream(inputStream, mode) {
        var src = _readAllStreamBytes(inputStream);
        var b64In = _zipBytesToB64(src);
        var b64Out = (typeof global.sendMessage === 'function' && b64In)
            ? global.sendMessage('__native_zlibInflate', JSON.stringify({ data: b64In, mode: mode }))
            : '';
        this._out = _zipB64ToInt8(b64Out);
        this._pos = 0;
      }
      _NativeInflaterStream.prototype.read = function(buf, off, len) {
        if (this._pos >= this._out.length) return -1;
        if (!buf) return this._out[this._pos++] & 0xff;
        var start = Math.max(0, off || 0);
        var maxLen = Math.max(0, len === undefined ? (buf.length - start) : len);
        var count = Math.min(maxLen, this._out.length - this._pos);
        for (var i = 0; i < count; i++) buf[start + i] = this._out[this._pos++];
        return count;
      };
      _NativeInflaterStream.prototype.close = function() {};
      global.java.util.zip.Inflater = function(nowrap) { this._nowrap = Boolean(nowrap); };
      global.java.util.zip.Inflater.prototype.end = function() {};
      global.java.util.zip.InflaterInputStream = function(stream, inflater) {
        var mode = (inflater && inflater._nowrap) ? 'nowrap' : 'zlib';
        return new _NativeInflaterStream(stream, mode);
      };
      global.java.util.zip.GZIPInputStream = function(stream) {
        return new _NativeInflaterStream(stream, 'gzip');
      };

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
          var s = String(raw || '').replace(/\\/g, '/');
          var prefix = '';
          var m = /^([a-zA-Z]+:\/\/|\/)/.exec(s);
          if (m) { prefix = m[1]; s = s.slice(prefix.length); }
          var parts = s.split('/');
          var out = [];
          for (var i = 0; i < parts.length; i++) {
            var seg = parts[i];
            if (!seg || seg === '.') continue;
            if (seg === '..') {
              if (out.length > 0 && out[out.length - 1] !== '..') out.pop();
              else if (!prefix) out.push('..');
            } else {
              out.push(seg);
            }
          }
          return prefix + out.join('/');
        };
        var _makePath = function(str) {
          return {
            _p: String(str || ''),
            normalize: function() { return _makePath(_normPath(this._p)); },
            toString: function() { return this._p; },
            getFileName: function() {
              var idx = this._p.lastIndexOf('/');
              return _makePath(idx >= 0 ? this._p.slice(idx + 1) : this._p);
            }
          };
        };
        global.java.nio.file.Paths = {
          get: function() {
            var args = Array.prototype.slice.call(arguments);
            var joined = args.filter(function(a) { return a !== null && a !== undefined && String(a) !== ''; }).map(String).join('/');
            return _makePath(joined);
          }
        };
      }
    ''';
  }
}
