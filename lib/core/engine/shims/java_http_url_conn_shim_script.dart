/// 海阔视界 JS 垫片：Java `java.net.URL` / `HttpURLConnection` 零编码同步请求桥接
class JavaHttpUrlConnShimScript {
  JavaHttpUrlConnShimScript._();

  static String buildBody() {
    return r'''
        // 4. java.net.URL & HttpURLConnection
        function HttpURLConnection(urlStr) {
          this._url = String(urlStr || '');
          this._method = 'GET';
          this._headers = {};
          this._connectTimeout = 15000;
          this._readTimeout = 15000;
          this._followRedirects = true;
          this._reqStream = new ByteArrayOutputStream();
          this._executed = false;
          this._statusCode = 0;
          this._respHeaders = {};
          this._respBytes = new Int8Array(0);
        }
        HttpURLConnection.prototype.setRequestMethod = function(m) { this._method = String(m || 'GET').toUpperCase(); };
        HttpURLConnection.prototype.setConnectTimeout = function(ms) { this._connectTimeout = parseInt(ms, 10) || 15000; };
        HttpURLConnection.prototype.setReadTimeout = function(ms) { this._readTimeout = parseInt(ms, 10) || 15000; };
        HttpURLConnection.prototype.setRequestProperty = function(k, v) { this._headers[String(k)] = String(v); };
        HttpURLConnection.prototype.addRequestProperty = function(k, v) { this.setRequestProperty(k, v); };
        HttpURLConnection.prototype.setDoOutput = function() {};
        HttpURLConnection.prototype.setDoInput = function() {};
        HttpURLConnection.prototype.setUseCaches = function() {};
        HttpURLConnection.prototype.setInstanceFollowRedirects = function(b) { this._followRedirects = !!b; };
        HttpURLConnection.prototype.getOutputStream = function() { return this._reqStream; };
        HttpURLConnection.prototype.connect = function() { this._execute(); };
        HttpURLConnection.prototype.disconnect = function() {};
        HttpURLConnection.prototype._execute = function() {
          if (this._executed) return;
          this._executed = true;
          var reqBytes = this._reqStream.toByteArray();
          var timeout = Math.max(this._connectTimeout, this._readTimeout);
          if (typeof global.__native_fetch_raw === 'function') {
            var bodyAb = null;
            if (reqBytes.length > 0 && this._method !== 'GET' && this._method !== 'HEAD') {
              var u8Req = new Uint8Array(reqBytes.length);
              u8Req.set(reqBytes, 0);
              bodyAb = u8Req.buffer;
            }
            var rawFetchFn = global.__native_fetch_raw;
            var rawRes = rawFetchFn(
              this._url,
              this._method,
              JSON.stringify(this._headers || {}),
              bodyAb,
              timeout,
              this._followRedirects
            );
            if (rawRes && typeof rawRes === 'object') {
              this._statusCode = Number(rawRes.statusCode || rawRes.code || 0);
              this._respHeaders = rawRes.headers || {};
              this._respBytes = rawRes.body ? new Int8Array(rawRes.body) : new Int8Array(0);
              return;
            }
          }
          var payload = {
            url: this._url,
            method: this._method,
            headers: this._headers,
            timeout: timeout,
            redirect: this._followRedirects,
            withHeaders: true,
            toBase64: true
          };
          if (reqBytes.length > 0 && this._method !== 'GET' && this._method !== 'HEAD') {
            payload.bodyBase64 = _bytesToBase64(reqBytes);
          }
          var raw = (typeof sendMessage === 'function')
            ? sendMessage('__native_fetch_sync', JSON.stringify(payload))
            : '';
          // 沙盒同步通道同样要吃分块信封，否则 >96KiB 的 base64 正文会被引擎侧静默截断
          if (typeof global.__assembleSyncRet === 'function') {
            try { raw = global.__assembleSyncRet(raw); } catch (eChunk) { raw = ''; }
          }
          if (raw) {
            try {
              var parsed = JSON.parse(raw);
              this._statusCode = Number(parsed.statusCode || parsed.code || 0);
              this._respHeaders = parsed.headers || {};
              this._respBytes = parsed.body ? _b64ToInt8(parsed.body) : new Int8Array(0);
            } catch (_) {
              this._statusCode = 0;
            }
          }
        };
        HttpURLConnection.prototype.getResponseCode = function() {
          this._execute();
          return this._statusCode;
        };
        HttpURLConnection.prototype.getInputStream = function() {
          this._execute();
          return new ByteArrayInputStream(this._respBytes);
        };
        HttpURLConnection.prototype.getErrorStream = function() {
          this._execute();
          return this._statusCode >= 400 ? new ByteArrayInputStream(this._respBytes) : null;
        };
        HttpURLConnection.prototype.getHeaderField = function(name) {
          this._execute();
          var target = String(name || '').toLowerCase();
          for (var k in this._respHeaders) {
            if (String(k).toLowerCase() === target) return String(this._respHeaders[k]);
          }
          return null;
        };
        HttpURLConnection.prototype.getHeaderFields = function() {
          this._execute();
          return this._respHeaders;
        };
        HttpURLConnection.prototype.getDate = function() {
          var d = this.getHeaderField('date');
          var parsed = d ? Date.parse(d) : NaN;
          return isNaN(parsed) ? Date.now() : parsed;
        };
        HttpURLConnection.prototype.getContentLength = function() {
          this._execute();
          return this._respBytes.length;
        };

        function JavaURL(urlStr) {
          this._url = String(urlStr || '');
        }
        JavaURL.prototype.toString = function() { return this._url; };
        JavaURL.prototype.toExternalForm = function() { return this._url; };
        JavaURL.prototype.openConnection = function() { return new HttpURLConnection(this._url); };
        global.java.net.URL = JavaURL;
    ''';
  }
}
