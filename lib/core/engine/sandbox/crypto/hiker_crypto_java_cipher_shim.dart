import 'hiker_crypto_aes_ctr_shim.dart';

/// JS 层 ECDH、MessageDigest、Mac、Cipher 与 BouncyCastle 密码学垫片脚本
class HikerCryptoJavaCipherShim {
  HikerCryptoJavaCipherShim._();

  static String build() {
    return HikerCryptoAesCtrShim.build() + r'''
      // 5. ECDH + X.509/PKCS8 (保留原有 spec 构造器)
      var realSpec = {
        X509EncodedKeySpec: function(encoded) {
          this._encoded = encoded;
          this.getEncoded = function() { return this._encoded; };
        },
        PKCS8EncodedKeySpec: function(encoded) {
          this._encoded = encoded;
          this.getEncoded = function() { return this._encoded; };
        },
        ECGenParameterSpec: function(name) { this.name = name; },
        ECPoint: function(x, y) {
          this.x = x;
          this.y = y;
          this.getAffineX = function() { return this.x; };
          this.getAffineY = function() { return this.y; };
        },
        ECPublicKeySpec: function(point, params) { this.point = point; this.params = params; }
      };
      global.java.security.spec = Object.assign(global.java.security.spec || {}, realSpec);

      global.java.security.KeyPairGenerator = {
        getInstance: function(algo) {
          return {
            initialize: function(params) {},
            generateKeyPair: function() {
              var raw = sendMessage('__native_ecdh_generateKeyPair', '');
              var data = {};
              try { data = JSON.parse(raw); } catch (_) {}
              var xArr = new Int8Array(data.xBytes || []);
              var yArr = new Int8Array(data.yBytes || []);
              var privHex = data.privateKeyHex || '';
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
                  return {
                    privateKeyHex: privHex,
                    getParams: function() { return {}; }
                  };
                }
              };
            }
          };
        }
      };

      global.java.security.KeyFactory = {
        getInstance: function(algo) {
          return {
            generatePublic: function(spec) {
              return {
                spec: spec,
                getAlgorithm: function() { return algo; },
                getEncoded: function() { return (spec && spec.getEncoded) ? spec.getEncoded() : []; }
              };
            },
            generatePrivate: function(spec) {
              return {
                spec: spec,
                getAlgorithm: function() { return algo; },
                getEncoded: function() { return (spec && spec.getEncoded) ? spec.getEncoded() : []; }
              };
            }
          };
        }
      };

      global.javax.crypto.KeyAgreement = {
        getInstance: function(algo) {
          var _priv = null;
          var _pub = null;
          return {
            init: function(priv) { _priv = priv; },
            doPhase: function(pub, lastPhase) { _pub = pub; },
            generateSecret: function() {
              var privHex = (_priv && _priv.privateKeyHex) ? _priv.privateKeyHex : '';
              var serverPubB64 = '';
              if (_pub && _pub.serverPubB64) {
                serverPubB64 = _pub.serverPubB64;
              } else if (_pub && _pub.spec && _pub.spec.point) {
                var pt = _pub.spec.point;
                var xObj = pt.x || (typeof pt.getAffineX === 'function' ? pt.getAffineX() : null);
                var yObj = pt.y || (typeof pt.getAffineY === 'function' ? pt.getAffineY() : null);
                var xHex = xObj ? (typeof xObj.toString === 'function' ? xObj.toString(16) : String(xObj)) : '';
                var yHex = yObj ? (typeof yObj.toString === 'function' ? yObj.toString(16) : String(yObj)) : '';
                if (xHex.length % 2 !== 0) xHex = '0' + xHex;
                if (yHex.length % 2 !== 0) yHex = '0' + yHex;
                while (xHex.length < 64) xHex = '0' + xHex;
                while (yHex.length < 64) yHex = '0' + yHex;
                if (xHex.length > 64) xHex = xHex.slice(-64);
                if (yHex.length > 64) yHex = yHex.slice(-64);
                var ptBytes = new Uint8Array(65);
                ptBytes[0] = 4;
                for (var i = 0; i < 32; i++) {
                  ptBytes[1 + i] = parseInt(xHex.substr(i * 2, 2), 16);
                  ptBytes[33 + i] = parseInt(yHex.substr(i * 2, 2), 16);
                }
                serverPubB64 = _rawBytesToBase64(ptBytes);
              }
              var payload = JSON.stringify({ privateKeyHex: privHex, serverPubB64: serverPubB64 });
              var raw = sendMessage('__native_ecdh_computeSecret', payload);
              var res = {};
              try { res = JSON.parse(raw); } catch (_) {}
              return new Int8Array(res.secretBytes || []);
            }
          };
        }
      };

      // 6. MessageDigest (SHA-256 返回 byte[] / Int8Array)
      global.java.security.MessageDigest = {
        getInstance: function(algo) {
          var _buf = [];
          return {
            // 规则 PoW 求解会连续调用 md.reset(); md.digest(...)（黄果漫剧 host 页 bgSolve），旧垫片缺 reset 直接 TypeError
            reset: function() { _buf = []; },
            update: function(data) {
              if (!data) return;
              for (var i = 0; i < data.length; i++) _buf.push(data[i] & 0xff);
            },
            digest: function(input) {
              var data = input || _buf;
              _buf = [];
              var hexIn = _bytesToHex(data);
              if (typeof CryptoJS !== 'undefined' && CryptoJS.SHA256) {
                var words = CryptoJS.enc.Hex.parse(hexIn);
                var hashHex = CryptoJS.SHA256(words).toString(CryptoJS.enc.Hex);
                var out = new Int8Array(hashHex.length / 2);
                for (var i = 0; i < hashHex.length; i += 2) {
                  var b = parseInt(hashHex.substr(i, 2), 16);
                  out[i / 2] = b > 127 ? b - 256 : b;
                }
                return out;
              }
              return new Int8Array(32);
            }
          };
        }
      };

      // 7. Mac (HmacSHA256 返回 byte[] / Int8Array)
      global.javax.crypto.Mac = {
        getInstance: function(algo) {
          var _keyBytes = null;
          return {
            init: function(keySpec) {
              _keyBytes = (keySpec && keySpec.getEncoded) ? keySpec.getEncoded() : (keySpec ? (keySpec.key || keySpec) : null);
            },
            doFinal: function(dataBytes) {
              var keyHex = _bytesToHex(_keyBytes);
              var dataHex = _bytesToHex(dataBytes);
              if (typeof CryptoJS !== 'undefined' && CryptoJS.HmacSHA256) {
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
              return new Int8Array(32);
            }
          };
        }
      };

      // 7. SecretKeySpec & IvParameterSpec & GCMParameterSpec 兼容
      var realCryptoSpec = {
        SecretKeySpec: function(key, algo) {
          this.key = key;
          this.algo = algo;
          this.getEncoded = function() { return this.key; };
        },
        IvParameterSpec: function(iv) {
          this.iv = iv;
          this.getIV = function() { return this.iv; };
        },
        GCMParameterSpec: function(tLen, iv) {
          this.tLen = tLen;
          this.iv = iv;
          this.getIV = function() { return this.iv; };
          this.getTLen = function() { return this.tLen; };
        }
      };
      global.javax.crypto.spec = realCryptoSpec;

      // 8. Cipher (AES/GCM/NoPadding, ChaCha20-Poly1305)
      var _origCipher = global.javax.crypto.Cipher;
      global.javax.crypto.Cipher = {
        DECRYPT_MODE: 2,
        ENCRYPT_MODE: 1,
        getInstance: function(algo, provider) {
          var normAlgo = String(algo || '').toUpperCase();
          if (normAlgo.indexOf('RSA') === 0) {
            var _rMode = 1, _rKeyB64 = '';
            return {
              init: function(mode, keyObj) {
                _rMode = (typeof mode === 'number') ? mode : 1;
                var rawKey = (keyObj && typeof keyObj.getEncoded === 'function')
                    ? keyObj.getEncoded()
                    : ((keyObj && keyObj.spec && typeof keyObj.spec.getEncoded === 'function')
                        ? keyObj.spec.getEncoded()
                        : keyObj);
                _rKeyB64 = _bytesToB64(rawKey);
              },
              doFinal: function(data) {
                if (_rMode === 1) {
                  var outB64 = sendMessage('__native_rsaEncrypt', JSON.stringify({
                    dataB64: _bytesToB64(data),
                    key: _rKeyB64
                  }));
                  if (!outB64) throw new Error('RSA 加密失败');
                  var outBuf = (typeof Buffer !== 'undefined') ? Buffer.from(outB64, 'base64') : null;
                  if (outBuf) return outBuf;
                  var binStr = (typeof atob === 'function') ? atob(outB64) : '';
                  var u8 = new Uint8Array(binStr.length);
                  for (var ri = 0; ri < binStr.length; ri++) u8[ri] = binStr.charCodeAt(ri) & 0xff;
                  return u8;
                }
                var plainStr = sendMessage('__native_rsaDecrypt', JSON.stringify({
                  data: _bytesToB64(data),
                  key: _rKeyB64
                }));
                return (typeof Buffer !== 'undefined') ? Buffer.from(String(plainStr || ''), 'utf8') : [];
              }
            };
          }
          if (normAlgo.indexOf('AES/CTR') === 0 || normAlgo === 'CTR') {
            return _createAesCtrCipher();
          }
          if (normAlgo.indexOf('GCM') !== -1) {
            var _gMode = 2, _gKey = null, _gIv = null, _gAad = null;
            return {
              init: function(mode, keySpec, paramSpec) {
                _gMode = (typeof mode === 'number') ? mode : 2;
                _gKey = (keySpec && keySpec.getEncoded) ? keySpec.getEncoded() : (keySpec ? (keySpec.key || keySpec) : null);
                _gIv = (paramSpec && paramSpec.getIV) ? paramSpec.getIV() : (paramSpec ? (paramSpec.iv || paramSpec) : null);
              },
              updateAAD: function(aad) { _gAad = aad; },
              doFinal: function(data) {
                var isEncrypt = (_gMode === 1);
                var payload = JSON.stringify({
                  keyHex: _bytesToHex(_gKey),
                  ivHex: _bytesToHex(_gIv),
                  dataB64: _bytesToB64(data),
                  aadHex: _bytesToHex(_gAad)
                });
                var channel = isEncrypt ? '__native_aes_gcm_encrypt' : '__native_aes_gcm_decrypt';
                var raw = sendMessage(channel, payload);
                var arr = [];
                try { arr = JSON.parse(raw); } catch (_) {}
                return (typeof Buffer !== 'undefined') ? Buffer.from(arr) : ((typeof Uint8Array !== 'undefined') ? new Uint8Array(arr) : arr);
              }
            };
          }
          if (normAlgo.indexOf('CHACHA20') !== -1) {
            var _cMode = 2, _cKey = null, _cNonce = null, _cAad = null;
            return {
              init: function(mode, keySpec, paramSpec) {
                _cMode = (typeof mode === 'number') ? mode : 2;
                _cKey = (keySpec && keySpec.getEncoded) ? keySpec.getEncoded() : (keySpec ? (keySpec.key || keySpec) : null);
                _cNonce = (paramSpec && paramSpec.getIV) ? paramSpec.getIV() : (paramSpec ? (paramSpec.iv || paramSpec) : null);
              },
              updateAAD: function(aad) { _cAad = aad; },
              doFinal: function(data) {
                var isEncrypt = (_cMode === 1);
                var payload = JSON.stringify({
                  keyHex: _bytesToHex(_cKey),
                  nonceHex: _bytesToHex(_cNonce),
                  dataB64: _bytesToB64(data),
                  aadHex: _bytesToHex(_cAad)
                });
                var channel = isEncrypt ? '__native_chacha20_poly1305_encrypt' : '__native_chacha20_poly1305_decrypt';
                var raw = sendMessage(channel, payload);
                var arr = [];
                try { arr = JSON.parse(raw); } catch (_) {}
                return (typeof Buffer !== 'undefined') ? Buffer.from(arr) : ((typeof Uint8Array !== 'undefined') ? new Uint8Array(arr) : arr);
              }
            };
          }
          // 8.5 AES/CBC|ECB (PKCS5/PKCS7) 垫片：crypto-java.js 的 AES/CBC/PKCS5Padding 走这里。
          // 注意必须在本 getInstance 内部作为分支，不能在别处整体覆盖 javax.crypto.Cipher——
          // 1.1.2 之前版本的独立 CipherShim 覆盖导致 MINO 规则的 AES/GCM/NoPadding 被当 CBC 解，首页 JSON.parse 报 unexpected token。
          if (normAlgo.indexOf('AES') === 0 &&
              (normAlgo.indexOf('/CBC') !== -1 || normAlgo.indexOf('/ECB') !== -1)) {
            return (function(norm) {
              var _cMode = 2, _cKeyBytes = null, _cIvBytes = null;
              var useEcb = norm.indexOf('/ECB') !== -1;
              var noPadding = norm.indexOf('NOPADDING') !== -1;
              function cToBytes(v) {
                if (!v) return [];
                if (typeof v.getEncoded === 'function') { try { return cToBytes(v.getEncoded()); } catch (_) {} }
                if (v.key) return cToBytes(v.key);
                if (v.bytes) return cToBytes(v.bytes);
                if (v.encoded) return cToBytes(v.encoded);
                if (typeof v.length === 'number') {
                  var out = [];
                  for (var i = 0; i < v.length; i++) out.push(v[i] & 0xff);
                  return out;
                }
                return [];
              }
              // CryptoJS 的 WordArray.create(plainArray) 会把普通数组当 32 位字数组（sigBytes=len*4）：
              // 必须逐字节打包并显式给 sigBytes，否则 11 字节明文被算成 44 字节、16 字节密文解得 15 字节乱码。
              function cBytesToWA(C, bytes) {
                var words = [];
                for (var i = 0; i < bytes.length; i++) {
                  words[i >>> 2] = (words[i >>> 2] || 0) | ((bytes[i] & 0xff) << (24 - (i % 4) * 8));
                }
                return C.lib.WordArray.create(words, bytes.length);
              }
              function cWaToBytes(wa) {
                var words = wa.words, len = wa.sigBytes, arr = [];
                for (var i = 0; i < len; i++) arr.push((words[i >>> 2] >>> (24 - (i % 4) * 8)) & 0xff);
                return arr;
              }
              return {
                init: function(mode, keySpec, paramSpec) {
                  _cMode = (typeof mode === 'number') ? mode : 2;
                  _cKeyBytes = cToBytes(keySpec);
                  _cIvBytes = useEcb ? null : cToBytes((paramSpec && paramSpec.getIV) ? paramSpec.getIV() : (paramSpec ? (paramSpec.iv || paramSpec) : null));
                },
                doFinal: function(data) {
                  var C = (typeof CryptoJS !== 'undefined') ? CryptoJS : (global.CryptoJS || null);
                  if (!C || !C.AES) throw new Error('AES/CBC: CryptoJS missing');
                  var payload = cToBytes(data);
                  var keyWA = cBytesToWA(C, _cKeyBytes);
                  // CryptoJS 默认 mode=CBC；ECB 不显式指定 mode 时会按 CBC 处理且无 IV，
                  // 首块 xorBlock 读 undefined[0] 抛 TypeError（河豚/4K河豚 AES/ECB 请求全挂）。
                  var opt = {
                    mode: useEcb ? C.mode.ECB : C.mode.CBC,
                    padding: noPadding ? C.pad.NoPadding : C.pad.Pkcs7
                  };
                  if (!useEcb) {
                    opt.iv = cBytesToWA(C, _cIvBytes || [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]);
                  }
                  var out;
                  if (_cMode === 1) {
                    out = C.AES.encrypt(cBytesToWA(C, payload), keyWA, opt).ciphertext;
                  } else {
                    out = C.AES.decrypt({ ciphertext: cBytesToWA(C, payload) }, keyWA, opt);
                    if (out.sigBytes < 0) throw new Error('AES/CBC: BadPadding');
                  }
                  return new Uint8Array(cWaToBytes(out));
                }
              };
            })(normAlgo);
          }
          if (_origCipher && typeof _origCipher.getInstance === 'function') {
            return _origCipher.getInstance(algo, provider);
          }
          return { init: function() {}, doFinal: function() { return (typeof Uint8Array !== 'undefined') ? new Uint8Array(0) : []; } };
        }
      };

      // 9. BouncyCastle ChaCha20Poly1305 垫片
      if (!global.Packages.org) global.Packages.org = {};
      if (!global.Packages.org.bouncycastle) global.Packages.org.bouncycastle = {};
      if (!global.Packages.org.bouncycastle.jce) global.Packages.org.bouncycastle.jce = {};
      if (!global.Packages.org.bouncycastle.jce.provider) global.Packages.org.bouncycastle.jce.provider = {};
      global.Packages.org.bouncycastle.jce.provider.BouncyCastleProvider = function() {};

      if (!global.Packages.org.bouncycastle.crypto) global.Packages.org.bouncycastle.crypto = {};
      if (!global.Packages.org.bouncycastle.crypto.modes) global.Packages.org.bouncycastle.crypto.modes = {};
      if (!global.Packages.org.bouncycastle.crypto.params) global.Packages.org.bouncycastle.crypto.params = {};
      global.Packages.org.bouncycastle.crypto.params.KeyParameter = function(key) { this.key = key; };
      global.Packages.org.bouncycastle.crypto.params.AEADParameters = function(keyParam, macSize, nonce, aad) {
        this.key = keyParam ? keyParam.key : null;
        this.nonce = nonce;
        this.aad = aad;
      };
      global.Packages.org.bouncycastle.crypto.modes.ChaCha20Poly1305 = function() {
        var _pKey = null, _pNonce = null, _pAad = null;
        return {
          init: function(forEncryption, params) {
            if (params) {
              _pKey = params.key;
              _pNonce = params.nonce;
              _pAad = params.aad;
            }
          },
          processBytes: function(inArr, inOff, len, outArr, outOff) {
            var ct = inArr.slice ? inArr.slice(inOff, inOff + len) : inArr;
            var payload = JSON.stringify({
              keyHex: _bytesToHex(_pKey),
              nonceHex: _bytesToHex(_pNonce),
              ctB64: _bytesToB64(ct),
              aadHex: _bytesToHex(_pAad)
            });
            var raw = sendMessage('__native_chacha20_poly1305_decrypt', payload);
            var arr = [];
            try { arr = JSON.parse(raw); } catch (_) {}
            for (var i = 0; i < arr.length; i++) {
              outArr[outOff + i] = arr[i];
            }
            return arr.length;
          },
          doFinal: function(outArr, outOff) {
            return 0;
          }
        };
      };

      // 10. Packages 双向挂载与顶层全局同步
      global.Packages.java = global.java;
      global.Packages.javax = global.javax;
      global.Cipher = global.javax.crypto.Cipher;
      global.Mac = global.javax.crypto.Mac;
      global.MessageDigest = global.java.security.MessageDigest;
      global.SecretKeySpec = global.javax.crypto.spec.SecretKeySpec;
      global.IvParameterSpec = global.javax.crypto.spec.IvParameterSpec;
      global.GCMParameterSpec = global.javax.crypto.spec.GCMParameterSpec;
    ''';
  }
}
