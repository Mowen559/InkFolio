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
        }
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
    ''';
  }
}
