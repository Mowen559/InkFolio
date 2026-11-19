import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('MINO live doInit handshake and request test', () async {
    final rule = HikerRule(
      id: 'test_mino_live',
      title: 'MINO',
      url: 'hiker://empty##fypage',
      findRule: 'js:setResult([]);',
    );
    final engine = HikerJsEngine(rule: rule);
    await engine.initSandbox(currentUrl: 'hiker://empty##fypage', page: 1);

    // Run MINO's actual doInit code against live MINO server!
    final result = await engine.executeCode('''
      js:
      // Apply shims to sandbox
      var FALLBACK_BASE = "http://43.248.128.122:578";
      var VERSION_NAME = "1.0.23";
      var VERSION_CODE = 10;

      // 1. Shims
      java.lang.System.arraycopy = function(src, srcPos, dest, destPos, length) {
        if (!src || !dest) return;
        for (var i = 0; i < length; i++) dest[destPos + i] = src[srcPos + i];
      };
      java.util.Arrays.copyOfRange = function(arr, from, to) {
        if (!arr) return [];
        var len = to - from;
        var isTyped = (typeof Uint8Array !== 'undefined' && (arr instanceof Uint8Array || arr instanceof Int8Array));
        var out = isTyped ? new arr.constructor(len) : new Array(len);
        for (var i = 0; i < len; i++) out[i] = arr[from + i];
        return out;
      };
      if (!global.java.lang.reflect) global.java.lang.reflect = {};
      global.java.lang.reflect.Array = global.java.lang.reflect.Array || {};
      global.java.lang.reflect.Array.newInstance = function(type, length) {
        return new Int8Array(length);
      };

      function SecureRandom() {}
      SecureRandom.prototype.nextBytes = function(bytes) {
        if (!bytes) return;
        for (var i = 0; i < bytes.length; i++) bytes[i] = Math.floor(Math.random() * 256) - 128;
      };
      global.java.security.SecureRandom = SecureRandom;

      function _toHex(bytes) {
        if (!bytes) return '';
        var s = '';
        for (var i = 0; i < bytes.length; i++) s += ('0' + (bytes[i] & 0xff).toString(16)).slice(-2);
        return s;
      }
      function _toB64(bytes) {
        if (!bytes) return '';
        var binary = '';
        for (var i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i] & 0xff);
        return (typeof btoa === 'function' ? btoa(binary) : global.base64Encode(binary));
      }

      global.java.security.spec = global.java.security.spec || {};
      global.java.security.spec.ECGenParameterSpec = function(name) { this.name = name; };
      global.java.security.spec.ECPoint = function(x, y) { this.x = x; this.y = y; };
      global.java.security.spec.ECPublicKeySpec = function(point, params) { this.point = point; this.params = params; };

      global.java.security.KeyPairGenerator = global.java.security.KeyPairGenerator || {};
      global.java.security.KeyPairGenerator.getInstance = function(algo) {
        return {
          initialize: function(params) {},
          generateKeyPair: function() {
            var raw = sendMessage('__native_ecdh_generateKeyPair', '');
            var data = JSON.parse(raw);
            var xArr = new Int8Array(data.xBytes || []);
            var yArr = new Int8Array(data.yBytes || []);
            return {
              getPublic: function() {
                return {
                  getW: function() {
                    return {
                      getAffineX: function() { return { toByteArray: function() { return xArr; } }; },
                      getAffineY: function() { return { toByteArray: function() { return yArr; } }; }
                    };
                  }
                };
              },
              getPrivate: function() {
                return { privateKeyHex: data.privateKeyHex, getParams: function() { return {}; } };
              }
            };
          }
        };
      };

      global.java.security.KeyFactory = global.java.security.KeyFactory || {};
      global.java.security.KeyFactory.getInstance = function(algo) {
        return {
          generatePublic: function(spec) {
            return { spec: spec };
          }
        };
      };

      global.javax.crypto.KeyAgreement = global.javax.crypto.KeyAgreement || {};
      global.javax.crypto.KeyAgreement.getInstance = function(algo) {
        var _priv = null;
        var _pub = null;
        return {
          init: function(priv) { _priv = priv; },
          doPhase: function(pub, last) { _pub = pub; },
          generateSecret: function() {
            var privHex = (_priv && _priv.privateKeyHex) ? _priv.privateKeyHex : '';
            var serverPubB64 = '';
            if (_pub && _pub.serverPubB64) {
              serverPubB64 = _pub.serverPubB64;
            } else if (_pub && _pub.spec && _pub.spec.point) {
              var pt = _pub.spec.point;
              var xHex = pt.x ? pt.x.toString(16) : '';
              var yHex = pt.y ? pt.y.toString(16) : '';
              if (xHex.length % 2 !== 0) xHex = '0' + xHex;
              if (yHex.length % 2 !== 0) yHex = '0' + yHex;
              while (xHex.length < 64) xHex = '0' + xHex;
              while (yHex.length < 64) yHex = '0' + yHex;
              if (xHex.length > 64) xHex = xHex.slice(-64);
              if (yHex.length > 64) yHex = yHex.slice(-64);
              var fullHex = '04' + xHex + yHex;
              var binary = '';
              for (var i = 0; i < fullHex.length; i += 2) binary += String.fromCharCode(parseInt(fullHex.substr(i, 2), 16));
              serverPubB64 = (typeof btoa === 'function' ? btoa(binary) : global.base64Encode(binary));
            }
            var payload = JSON.stringify({ privateKeyHex: privHex, serverPubB64: serverPubB64 });
            var raw = sendMessage('__native_ecdh_computeSecret', payload);
            var res = JSON.parse(raw);
            return new Int8Array(res.secretBytes || []);
          }
        };
      };

      global.java.security.MessageDigest = global.java.security.MessageDigest || {};
      global.java.security.MessageDigest.getInstance = function(algo) {
        var _buf = [];
        return {
          update: function(data) {
            if (!data) return;
            for (var i = 0; i < data.length; i++) _buf.push(data[i] & 0xff);
          },
          digest: function(input) {
            var data = input || _buf;
            _buf = [];
            var hexIn = _toHex(data);
            var words = CryptoJS.enc.Hex.parse(hexIn);
            var hashHex = CryptoJS.SHA256(words).toString(CryptoJS.enc.Hex);
            var out = new Int8Array(hashHex.length / 2);
            for (var i = 0; i < hashHex.length; i += 2) {
              var b = parseInt(hashHex.substr(i, 2), 16);
              out[i / 2] = b > 127 ? b - 256 : b;
            }
            return out;
          }
        };
      };

      global.javax.crypto.Mac = global.javax.crypto.Mac || {};
      global.javax.crypto.Mac.getInstance = function(algo) {
        var _keyBytes = null;
        return {
          init: function(keySpec) {
            _keyBytes = (keySpec && keySpec.getEncoded) ? keySpec.getEncoded() : (keySpec ? (keySpec.key || keySpec) : null);
          },
          doFinal: function(dataBytes) {
            var keyHex = _toHex(_keyBytes);
            var dataHex = _toHex(dataBytes);
            var keyWords = CryptoJS.enc.Hex.parse(keyHex);
            var dataWords = CryptoJS.enc.Hex.parse(dataHex);
            var hmacHex = CryptoJS.HmacSHA256(dataWords, keyWords).toString(CryptoJS.enc.Hex);
            var out = new Int8Array(hmacHex.length / 2);
            for (var i = 0; i < hmacHex.length; i += 2) {
              var b = parseInt(hmacHex.substr(i, 2), 16);
              out[i / 2] = b > 127 ? b - 256 : b;
            }
            return out;
          }
        };
      };

      global.javax.crypto.Cipher = {
        DECRYPT_MODE: 2,
        ENCRYPT_MODE: 1,
        getInstance: function(algo) {
          var _key = null, _iv = null;
          return {
            init: function(mode, keySpec, paramSpec) {
              _key = (keySpec && keySpec.getEncoded) ? keySpec.getEncoded() : (keySpec ? (keySpec.key || keySpec) : null);
              _iv = (paramSpec && paramSpec.getIV) ? paramSpec.getIV() : (paramSpec ? (paramSpec.iv || paramSpec) : null);
            },
            doFinal: function(ctTag) {
              var payload = JSON.stringify({
                keyHex: _toHex(_key),
                ivHex: _toHex(_iv),
                ctB64: _toB64(ctTag)
              });
              var raw = sendMessage('__native_aes_gcm_decrypt', payload);
              var arr = JSON.parse(raw);
              return new Int8Array(arr);
            }
          };
        }
      };

      // MINO functions
      function toJavaByte(n) { n = n & 0xff; return n > 127 ? n - 256 : n; }
      function hexToBytes(hex) {
          hex = hex.replace(/\\s+/g, "");
          var arr = new Int8Array(hex.length / 2);
          for (var i = 0; i < hex.length; i += 2) arr[i / 2] = toJavaByte(parseInt(hex.substr(i, 2), 16));
          return arr;
      }
      function bytesToHex(bytes) {
          if (!bytes) return "null";
          var s = "";
          for (var i = 0; i < bytes.length; i++) s += ("0" + (bytes[i] & 0xff).toString(16)).slice(-2);
          return s;
      }
      function base64Encode(bytes) { return java.util.Base64.getEncoder().encodeToString(bytes); }
      function base64Decode(str) { return java.util.Base64.getDecoder().decode(str); }
      function sha256(data) { return java.security.MessageDigest.getInstance("SHA-256").digest(data); }
      function sha256Hex(str) { return bytesToHex(sha256(new java.lang.String(str).getBytes("UTF-8"))); }
      function hmacSha256(keyBytes, dataBytes) {
          var mac = javax.crypto.Mac.getInstance("HmacSHA256");
          mac.init(new javax.crypto.spec.SecretKeySpec(keyBytes, "HmacSHA256"));
          return mac.doFinal(dataBytes);
      }
      function hmacSha256Hex(keyHex, dataStr) {
          return bytesToHex(hmacSha256(hexToBytes(keyHex), new java.lang.String(dataStr).getBytes("UTF-8")));
      }
      function hkdfSha256(ikmBytes, saltBytes, infoStr, outLen) {
          var infoBytes = new java.lang.String(infoStr).getBytes("UTF-8");
          var prk = hmacSha256(saltBytes, ikmBytes);
          var t = new Int8Array(0);
          var okm = [];
          var n = 1;
          while (okm.length < outLen) {
              var macInput = new Int8Array(t.length + infoBytes.length + 1);
              java.lang.System.arraycopy(t, 0, macInput, 0, t.length);
              java.lang.System.arraycopy(infoBytes, 0, macInput, t.length, infoBytes.length);
              macInput[t.length + infoBytes.length] = toJavaByte(n);
              t = hmacSha256(prk, macInput);
              for (var i = 0; i < t.length && okm.length < outLen; i++) okm.push(t[i] & 0xff);
              n++;
          }
          var result = new Int8Array(outLen);
          for (var j = 0; j < outLen; j++) result[j] = toJavaByte(okm[j]);
          return result;
      }
      function getOrCreateDeviceId() {
          var rnd = new java.security.SecureRandom();
          var buf = new Int8Array(16);
          rnd.nextBytes(buf);
          return bytesToHex(buf);
      }
      function generateEcdhKeyPair() {
          var kpg = java.security.KeyPairGenerator.getInstance("EC");
          kpg.initialize(new java.security.spec.ECGenParameterSpec("secp256r1"));
          return kpg.generateKeyPair();
      }
      function publicKeyToUncompressedBase64(pubKey) {
          var w = pubKey.getW();
          var x = w.getAffineX().toByteArray();
          var y = w.getAffineY().toByteArray();
          function to32(bytes) {
              var out = new Int8Array(32);
              if (bytes.length >= 32) java.lang.System.arraycopy(bytes, bytes.length - 32, out, 0, 32);
              else java.lang.System.arraycopy(bytes, 0, out, 32 - bytes.length, bytes.length);
              return out;
          }
          var point = new Int8Array(65);
          point[0] = 4;
          java.lang.System.arraycopy(to32(x), 0, point, 1, 32);
          java.lang.System.arraycopy(to32(y), 0, point, 33, 32);
          return base64Encode(point);
      }
      function doEcdh(privateKey, serverPubB64) {
          var serverPubBytes = base64Decode(serverPubB64);
          var xBytes = java.util.Arrays.copyOfRange(serverPubBytes, 1, 33);
          var yBytes = java.util.Arrays.copyOfRange(serverPubBytes, 33, 65);
          var x = new java.math.BigInteger(1, xBytes);
          var y = new java.math.BigInteger(1, yBytes);
          var point = new java.security.spec.ECPoint(x, y);
          var params = privateKey.getParams();
          var pubSpec = new java.security.spec.ECPublicKeySpec(point, params);
          var kf = java.security.KeyFactory.getInstance("EC");
          var serverPubKey = kf.generatePublic(pubSpec);
          var ka = javax.crypto.KeyAgreement.getInstance("ECDH");
          ka.init(privateKey);
          ka.doPhase(serverPubKey, true);
          var z = ka.generateSecret();
          if (z.length > 32) z = java.util.Arrays.copyOfRange(z, z.length - 32, z.length);
          else if (z.length < 32) {
              var padded = new Int8Array(32);
              java.lang.System.arraycopy(z, 0, padded, 32 - z.length, z.length);
              z = padded;
          }
          return z;
      }
      function decryptPayload(payloadB64, bodyKeyHex) {
          var blob = base64Decode(payloadB64);
          var iv = java.util.Arrays.copyOfRange(blob, 0, 12);
          var ctTag = java.util.Arrays.copyOfRange(blob, 12, blob.length);
          var cipher = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding");
          cipher.init(2, new javax.crypto.spec.SecretKeySpec(hexToBytes(bodyKeyHex), "AES"), new javax.crypto.spec.GCMParameterSpec(128, iv));
          var plain = cipher.doFinal(ctTag);
          return String(new java.lang.String(plain, "UTF-8"));
      }

      // DO INIT NOW!
      var deviceId = getOrCreateDeviceId();
      var kp = generateEcdhKeyPair();
      var clientPub = publicKeyToUncompressedBase64(kp.getPublic());
      var bodyObj = {
          platform: "android", version: VERSION_NAME, device_id: deviceId,
          client_pub: clientPub, device_brand: "Xiaomi",
          device_manufacturer: "Xiaomi", device_model: "M2012K11AC", sig_src: "java"
      };
      var resp = fetch(FALLBACK_BASE + "/api/v1/security/init", {
          method: "POST",
          headers: {
              "Content-Type": "application/json; charset=utf-8",
              "X-Device-Risk": "0", "User-Agent": "okhttp/4.12.0"
          },
          body: JSON.stringify(bodyObj), timeout: 10000
      });
      var json = JSON.parse(resp);
      var data = json.data;
      var Z = doEcdh(kp.getPrivate(), data.server_pub);
      var sessionIdBytes = new java.lang.String(data.session_id).getBytes("UTF-8");
      var signKey = hkdfSha256(Z, sessionIdBytes, "bwv/apisec/ecdh-signkey/v1", 32);
      var bodyKey = hkdfSha256(Z, sessionIdBytes, "bwv/apisec/ecdh-bodykey/v1", 32);
      var signKeyHex = bytesToHex(signKey);
      var bodyKeyHex = bytesToHex(bodyKey);

      setResult([{
        title: "InitSuccess",
        desc: "sessionId: " + data.session_id + ", signKeyHex: " + signKeyHex.slice(0, 10) + "..., bodyKeyHex: " + bodyKeyHex.slice(0, 10) + "..."
      }]);
    ''');

    for (var r in result) {
      print('TEST RESULT: ${r.title} - ${r.desc}');
    }
    expect(result.first.title, equals('InitSuccess'));
    expect(result.first.desc, contains('sessionId: sid_'));
    engine.dispose();
  });
}
