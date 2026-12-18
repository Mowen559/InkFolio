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
        this._rawUriPath = '';
      };

      global.java.io.File.createTempFile = function(prefix, suffix, dir) {
        var pfx = String(prefix || 'tmp');
        var sfx = (suffix === undefined || suffix === null) ? '.tmp' : String(suffix);
        var base = '';
        if (dir && typeof dir.getAbsolutePath === 'function') base = String(dir.getAbsolutePath());
        else if (typeof dir === 'string' && dir.trim()) base = dir.trim();
        if (!base && typeof global.getPath === 'function') {
          try { base = String(global.getPath('hiker://files/_cache/') || ''); } catch (_) {}
        }
        base = base.replace(/^file:\/\//i, '').replace(/\\/g, '/').replace(/\/+$/, '');
        if (!base) base = 'hiker://files/_cache';
        var fullPath = base + '/' + pfx + Date.now() + '_' + Math.floor(Math.random() * 1000000) + sfx;
        var f = new global.java.io.File(fullPath);
        if (/^[a-zA-Z]:\//.test(f.path)) f._rawUriPath = '/' + f.path;
        return f;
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
        return this._rawUriPath || this.path;
      };

      global.java.io.File.prototype.deleteOnExit = function() {};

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
        this._blocks = [];
        this._len = 0;
      };
      global.java.io.FileOutputStream.prototype.write = function(buf, off, len) {
        if (typeof buf === 'number') { this._blocks.push(new Uint8Array([buf & 0xff])); this._len += 1; return; }
        if (!buf || typeof buf.length !== 'number') return;
        var start = Math.max(0, off || 0);
        var count = len === undefined ? (buf.length - start) : Math.min(buf.length - start, Math.max(0, len));
        if (count <= 0) return;
        var slice = new Uint8Array(count);
        if (typeof buf.subarray === 'function') slice.set(buf.subarray(start, start + count), 0);
        else for (var i = 0; i < count; i++) slice[i] = buf[start + i] & 0xff;
        this._blocks.push(slice);
        this._len += count;
      };
      global.java.io.FileOutputStream.prototype.flush = function() {};
      global.java.io.FileOutputStream.prototype.close = function() {
        if (!this._path) return;
        if (this._len <= 0) {
          if (typeof global.__native_writeBinaryFile === 'function') {
            var writeZeroFn = global.__native_writeBinaryFile;
            writeZeroFn(this._path, new ArrayBuffer(0));
          } else if (typeof global.sendMessage === 'function') {
            global.sendMessage('__native_writeFile', JSON.stringify({ path: this._path, content: '' }));
          }
          return;
        }
        var flat = this._blocks.length === 1 ? this._blocks[0] : (function(blocks, total) {
          var merged = new Uint8Array(total), off = 0;
          for (var j = 0; j < blocks.length; j++) { merged.set(blocks[j], off); off += blocks[j].length; }
          return merged;
        })(this._blocks, this._len);
        if (typeof global.__native_writeBinaryFile === 'function') {
          var ab = (flat.byteOffset === 0 && flat.byteLength === flat.buffer.byteLength)
              ? flat.buffer
              : flat.buffer.slice(flat.byteOffset, flat.byteOffset + flat.byteLength);
          var writeBinFn = global.__native_writeBinaryFile;
          writeBinFn(this._path, ab);
        } else if (typeof global.sendMessage === 'function') {
          global.sendMessage('__native_writeBase64File', JSON.stringify({ path: this._path, base64: _zipBytesToB64(flat) }));
        }
        this._blocks = [];
        this._len = 0;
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
      var _zipB64Lut12 = null;
      function _zipBytesToB64(bytes) {
        if (!bytes || !bytes.length) return '';
        if (!_zipB64Lut12) {
          _zipB64Lut12 = new Array(4096);
          for (var x = 0; x < 4096; x++) _zipB64Lut12[x] = _zipB64Chars[x >> 6] + _zipB64Chars[x & 63];
        }
        var n = bytes.length, out = [], pairs = [], p = 0, i = 0, lut = _zipB64Lut12;
        while (i + 2 < n) {
          var b0 = bytes[i++] & 0xff, b1 = bytes[i++] & 0xff, b2 = bytes[i++] & 0xff;
          pairs[p++] = lut[(b0 << 4) | (b1 >> 4)] + lut[((b1 & 15) << 8) | b2];
          if (p >= 16384) { out.push(pairs.join('')); p = 0; pairs.length = 0; }
        }
        if (p > 0) out.push(pairs.join(''));
        var rem = n - i;
        if (rem === 1) {
          var v1 = bytes[i] & 0xff;
          out.push(_zipB64Chars[v1 >> 2] + _zipB64Chars[(v1 & 3) << 4] + '==');
        } else if (rem === 2) {
          var v2a = bytes[i] & 0xff, v2b = bytes[i + 1] & 0xff;
          out.push(_zipB64Chars[v2a >> 2] + _zipB64Chars[((v2a & 3) << 4) | (v2b >> 4)] + _zipB64Chars[(v2b & 15) << 2] + '=');
        }
        return out.join('');
      }
      function _zipB64ToInt8(b64) {
        var clean = String(b64 || '').replace(/[^A-Za-z0-9+/=]/g, '');
        if (!clean) return new Int8Array(0);
        var pad = clean.endsWith('==') ? 2 : (clean.endsWith('=') ? 1 : 0);
        var out = new Int8Array((clean.length * 3) / 4 - pad), p = 0;
        for (var i = 0; i < clean.length; i += 4) {
          var c0 = _zipB64Chars.indexOf(clean[i]), c1 = _zipB64Chars.indexOf(clean[i + 1]);
          var c2 = _zipB64Chars.indexOf(clean[i + 2]), c3 = _zipB64Chars.indexOf(clean[i + 3]);
          out[p++] = ((c0 << 2) | (c1 >> 4)) & 0xff;
          if (c2 >= 0 && p < out.length) out[p++] = (((c1 & 15) << 4) | (c2 >> 2)) & 0xff;
          if (c3 >= 0 && p < out.length) out[p++] = (((c2 & 3) << 6) | c3) & 0xff;
        }
        return out;
      }
    ''';
  }
}
