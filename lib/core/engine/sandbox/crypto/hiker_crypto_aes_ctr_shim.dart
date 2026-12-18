/// 纯 JS 高速 AES-128-CTR 流密码核心（供 `javax.crypto.Cipher.getInstance("AES/CTR/NoPadding")` 就地解密 CENC MP4）
class HikerCryptoAesCtrShim {
  HikerCryptoAesCtrShim._();

  static String build() {
    return r'''
      var _AES_SBOX = new Uint8Array([
        0x63,0x7c,0x77,0x7b,0xf2,0x6b,0x6f,0xc5,0x30,0x01,0x67,0x2b,0xfe,0xd7,0xab,0x76,
        0xca,0x82,0xc9,0x7d,0xfa,0x59,0x47,0xf0,0xad,0xd4,0xa2,0xaf,0x9c,0xa4,0x72,0xc0,
        0xb7,0xfd,0x93,0x26,0x36,0x3f,0xf7,0xcc,0x34,0xa5,0xe5,0xf1,0x71,0xd8,0x31,0x15,
        0x04,0xc7,0x23,0xc3,0x18,0x96,0x05,0x9a,0x07,0x12,0x80,0xe2,0xeb,0x27,0xb2,0x75,
        0x09,0x83,0x2c,0x1a,0x1b,0x6e,0x5a,0xa0,0x52,0x3b,0xd6,0xb3,0x29,0xe3,0x2f,0x84,
        0x53,0xd1,0x00,0xed,0x20,0xfc,0xb1,0x5b,0x6a,0xcb,0xbe,0x39,0x4a,0x4c,0x58,0xcf,
        0xd0,0xef,0xaa,0xfb,0x43,0x4d,0x33,0x85,0x45,0xf9,0x02,0x7f,0x50,0x3c,0x9f,0xa8,
        0x51,0xa3,0x40,0x8f,0x92,0x9d,0x38,0xf5,0xbc,0xb6,0xda,0x21,0x10,0xff,0xf3,0xd2,
        0xcd,0x0c,0x13,0xec,0x5f,0x97,0x44,0x17,0xc4,0xa7,0x7e,0x3d,0x64,0x5d,0x19,0x73,
        0x60,0x81,0x4f,0xdc,0x22,0x2a,0x90,0x88,0x46,0xee,0xb8,0x14,0xde,0x5e,0x0b,0xdb,
        0xe0,0x32,0x3a,0x0a,0x49,0x06,0x24,0x5c,0xc2,0xd3,0xac,0x62,0x91,0x95,0xe4,0x79,
        0xe7,0xc8,0x37,0x6d,0x8d,0xd5,0x4e,0xa9,0x6c,0x56,0xf4,0xea,0x65,0x7a,0xae,0x08,
        0xba,0x78,0x25,0x2e,0x1c,0xa6,0xb4,0xc6,0xe8,0xdd,0x74,0x1f,0x4b,0xbd,0x8b,0x8a,
        0x70,0x3e,0xb5,0x66,0x48,0x03,0xf6,0x0e,0x61,0x35,0x57,0xb9,0x86,0xc1,0x1d,0x9e,
        0xe1,0xf8,0x98,0x11,0x69,0xd9,0x8e,0x94,0x9b,0x1e,0x87,0xe9,0xce,0x55,0x28,0xdf,
        0x8c,0xa1,0x89,0x0d,0xbf,0xe6,0x42,0x68,0x41,0x99,0x2d,0x0f,0xb0,0x54,0xbb,0x16
      ]);
      var _AES_RCON = [0x01,0x02,0x04,0x08,0x10,0x20,0x40,0x80,0x1b,0x36];
      var _AES_T0 = new Int32Array(256);
      var _AES_T1 = new Int32Array(256);
      var _AES_T2 = new Int32Array(256);
      var _AES_T3 = new Int32Array(256);
      (function _initAesTables() {
        for (var i = 0; i < 256; i++) {
          var s = _AES_SBOX[i];
          var s2 = ((s << 1) ^ ((s & 0x80) ? 0x1b : 0)) & 0xff;
          var s3 = s2 ^ s;
          var t0 = (s2 << 24) | (s << 16) | (s << 8) | s3;
          _AES_T0[i] = t0;
          _AES_T1[i] = (t0 >>> 8) | (t0 << 24);
          _AES_T2[i] = (t0 >>> 16) | (t0 << 16);
          _AES_T3[i] = (t0 >>> 24) | (t0 << 8);
        }
      })();
      function _aesExpandKey128Words(keyBytes) {
        var w = new Int32Array(44);
        for (var i = 0; i < 4; i++) {
          var o = i * 4;
          w[i] = (((keyBytes[o] || 0) & 0xff) << 24) |
                 (((keyBytes[o + 1] || 0) & 0xff) << 16) |
                 (((keyBytes[o + 2] || 0) & 0xff) << 8) |
                 ((keyBytes[o + 3] || 0) & 0xff);
        }
        for (var i = 4; i < 44; i++) {
          var temp = w[i - 1];
          if ((i & 3) === 0) {
            temp = ((_AES_SBOX[(temp >>> 16) & 0xff] ^ _AES_RCON[(i >> 2) - 1]) << 24) |
                   (_AES_SBOX[(temp >>> 8) & 0xff] << 16) |
                   (_AES_SBOX[temp & 0xff] << 8) |
                   _AES_SBOX[(temp >>> 24) & 0xff];
          }
          w[i] = w[i - 4] ^ temp;
        }
        return w;
      }
      function _aesEncryptBlock128Words(rk, c0, c1, c2, c3, out) {
        var s0 = c0 ^ rk[0], s1 = c1 ^ rk[1], s2 = c2 ^ rk[2], s3 = c3 ^ rk[3];
        var t0, t1, t2, t3;
        var T0 = _AES_T0, T1 = _AES_T1, T2 = _AES_T2, T3 = _AES_T3, SB = _AES_SBOX;
        for (var r = 1, k = 4; r < 10; r++, k += 4) {
          t0 = T0[(s0 >>> 24) & 0xff] ^ T1[(s1 >>> 16) & 0xff] ^ T2[(s2 >>> 8) & 0xff] ^ T3[s3 & 0xff] ^ rk[k];
          t1 = T0[(s1 >>> 24) & 0xff] ^ T1[(s2 >>> 16) & 0xff] ^ T2[(s3 >>> 8) & 0xff] ^ T3[s0 & 0xff] ^ rk[k + 1];
          t2 = T0[(s2 >>> 24) & 0xff] ^ T1[(s3 >>> 16) & 0xff] ^ T2[(s0 >>> 8) & 0xff] ^ T3[s1 & 0xff] ^ rk[k + 2];
          t3 = T0[(s3 >>> 24) & 0xff] ^ T1[(s0 >>> 16) & 0xff] ^ T2[(s1 >>> 8) & 0xff] ^ T3[s2 & 0xff] ^ rk[k + 3];
          s0 = t0; s1 = t1; s2 = t2; s3 = t3;
        }
        t0 = ((SB[(s0 >>> 24) & 0xff] << 24) | (SB[(s1 >>> 16) & 0xff] << 16) | (SB[(s2 >>> 8) & 0xff] << 8) | SB[s3 & 0xff]) ^ rk[40];
        t1 = ((SB[(s1 >>> 24) & 0xff] << 24) | (SB[(s2 >>> 16) & 0xff] << 16) | (SB[(s3 >>> 8) & 0xff] << 8) | SB[s0 & 0xff]) ^ rk[41];
        t2 = ((SB[(s2 >>> 24) & 0xff] << 24) | (SB[(s3 >>> 16) & 0xff] << 16) | (SB[(s0 >>> 8) & 0xff] << 8) | SB[s1 & 0xff]) ^ rk[42];
        t3 = ((SB[(s3 >>> 24) & 0xff] << 24) | (SB[(s0 >>> 16) & 0xff] << 16) | (SB[(s1 >>> 8) & 0xff] << 8) | SB[s2 & 0xff]) ^ rk[43];
        out[0] = (t0 >>> 24) & 0xff; out[1] = (t0 >>> 16) & 0xff; out[2] = (t0 >>> 8) & 0xff; out[3] = t0 & 0xff;
        out[4] = (t1 >>> 24) & 0xff; out[5] = (t1 >>> 16) & 0xff; out[6] = (t1 >>> 8) & 0xff; out[7] = t1 & 0xff;
        out[8] = (t2 >>> 24) & 0xff; out[9] = (t2 >>> 16) & 0xff; out[10] = (t2 >>> 8) & 0xff; out[11] = t2 & 0xff;
        out[12] = (t3 >>> 24) & 0xff; out[13] = (t3 >>> 16) & 0xff; out[14] = (t3 >>> 8) & 0xff; out[15] = t3 & 0xff;
      }
      function _createAesCtrCipher() {
        var _rk = null, _keySpec = null, _nativeKeyId = 0;
        var _c0 = 0, _c1 = 0, _c2 = 0, _c3 = 0, _ks = new Uint8Array(16), _ksPos = 16, _pendingPartial = 0;
        var T0 = _AES_T0, T1 = _AES_T1, T2 = _AES_T2, T3 = _AES_T3, SB = _AES_SBOX;
        function _getRk() {
          if (_rk) return _rk;
          if (_keySpec && _keySpec._cachedRk128W) {
            _rk = _keySpec._cachedRk128W;
            return _rk;
          }
          var rawKey = (_keySpec && _keySpec.getEncoded) ? _keySpec.getEncoded() : (_keySpec ? (_keySpec.key || _keySpec) : []);
          _rk = _aesExpandKey128Words(rawKey);
          if (_keySpec && typeof _keySpec === 'object') _keySpec._cachedRk128W = _rk;
          return _rk;
        }
        function _advanceCounterBlocks(blocks) {
          if (blocks <= 0) return;
          var lo = (_c3 >>> 0) + blocks;
          _c3 = lo | 0;
          if (lo >= 4294967296) {
            var b2 = (_c2 >>> 0) + 1;
            _c2 = b2 | 0;
            if (b2 >= 4294967296) {
              var b1 = (_c1 >>> 0) + 1;
              _c1 = b1 | 0;
              if (b1 >= 4294967296) _c0 = (_c0 + 1) | 0;
            }
          }
        }
        function _runInto(inp, inOff, inLen, out, outOff) {
          if (inLen <= 0) return 0;
          if (_pendingPartial > 0) {
            _aesEncryptBlock128Words(_getRk(), _c0, _c1, _c2, _c3, _ks);
            _advanceCounterBlocks(1);
            _ksPos = _pendingPartial;
            _pendingPartial = 0;
          }
          if (_nativeKeyId > 0 && _ksPos === 16 && inLen >= 256 && typeof __native_aesCtrCrypt === 'function') {
            var chunkAb;
            if ((inp instanceof Int8Array || inp instanceof Uint8Array) && inp.buffer) {
              var byteStart = inp.byteOffset + inOff;
              chunkAb = (byteStart === 0 && inLen === inp.buffer.byteLength)
                  ? inp.buffer
                  : inp.buffer.slice(byteStart, byteStart + inLen);
            } else {
              var tmp = new Uint8Array(inLen);
              for (var ti = 0; ti < inLen; ti++) tmp[ti] = inp[inOff + ti] & 0xff;
              chunkAb = tmp.buffer;
            }
            var outAb = __native_aesCtrCrypt(_nativeKeyId, _c0, _c1, _c2, _c3, chunkAb);
            if (outAb) {
              if (!Array.isArray(out) && typeof out.set === 'function') {
                out.set((out instanceof Int8Array) ? new Int8Array(outAb) : new Uint8Array(outAb), outOff);
              } else {
                var view = new Int8Array(outAb);
                for (var oi = 0; oi < inLen; oi++) out[outOff + oi] = view[oi];
              }
              _advanceCounterBlocks(inLen >>> 4);
              _pendingPartial = inLen & 15;
              _ksPos = 16;
              return inLen;
            }
          }
          var rk = _getRk(), c0 = _c0, c1 = _c1, c2 = _c2, c3 = _c3;
          var ks = _ks, pos = _ksPos, i = 0;
          var r0 = rk[0], r1 = rk[1], r2 = rk[2], r3 = rk[3];
          var r4 = rk[4], r5 = rk[5], r6 = rk[6], r7 = rk[7];
          var r8 = rk[8], r9 = rk[9], r10 = rk[10], r11 = rk[11];
          var r12 = rk[12], r13 = rk[13], r14 = rk[14], r15 = rk[15];
          var r16 = rk[16], r17 = rk[17], r18 = rk[18], r19 = rk[19];
          var r20 = rk[20], r21 = rk[21], r22 = rk[22], r23 = rk[23];
          var r24 = rk[24], r25 = rk[25], r26 = rk[26], r27 = rk[27];
          var r28 = rk[28], r29 = rk[29], r30 = rk[30], r31 = rk[31];
          var r32 = rk[32], r33 = rk[33], r34 = rk[34], r35 = rk[35];
          var r36 = rk[36], r37 = rk[37], r38 = rk[38], r39 = rk[39];
          var r40 = rk[40], r41 = rk[41], r42 = rk[42], r43 = rk[43];
          var s0, s1, s2, s3, t0, t1, t2, t3;
          var isPlainArr = Array.isArray(out);
          if (!isPlainArr) {
            while (i < inLen && pos < 16) {
              out[outOff + i] = inp[inOff + i] ^ ks[pos++];
              i++;
            }
            while (i + 16 <= inLen) {
              s0 = c0 ^ r0; s1 = c1 ^ r1; s2 = c2 ^ r2; s3 = c3 ^ r3;
              t0 = T0[(s0 >>> 24) & 0xff] ^ T1[(s1 >>> 16) & 0xff] ^ T2[(s2 >>> 8) & 0xff] ^ T3[s3 & 0xff] ^ r4;
              t1 = T0[(s1 >>> 24) & 0xff] ^ T1[(s2 >>> 16) & 0xff] ^ T2[(s3 >>> 8) & 0xff] ^ T3[s0 & 0xff] ^ r5;
              t2 = T0[(s2 >>> 24) & 0xff] ^ T1[(s3 >>> 16) & 0xff] ^ T2[(s0 >>> 8) & 0xff] ^ T3[s1 & 0xff] ^ r6;
              t3 = T0[(s3 >>> 24) & 0xff] ^ T1[(s0 >>> 16) & 0xff] ^ T2[(s1 >>> 8) & 0xff] ^ T3[s2 & 0xff] ^ r7;
              s0 = T0[(t0 >>> 24) & 0xff] ^ T1[(t1 >>> 16) & 0xff] ^ T2[(t2 >>> 8) & 0xff] ^ T3[t3 & 0xff] ^ r8;
              s1 = T0[(t1 >>> 24) & 0xff] ^ T1[(t2 >>> 16) & 0xff] ^ T2[(t3 >>> 8) & 0xff] ^ T3[t0 & 0xff] ^ r9;
              s2 = T0[(t2 >>> 24) & 0xff] ^ T1[(t3 >>> 16) & 0xff] ^ T2[(t0 >>> 8) & 0xff] ^ T3[t1 & 0xff] ^ r10;
              s3 = T0[(t3 >>> 24) & 0xff] ^ T1[(t0 >>> 16) & 0xff] ^ T2[(t1 >>> 8) & 0xff] ^ T3[t2 & 0xff] ^ r11;
              t0 = T0[(s0 >>> 24) & 0xff] ^ T1[(s1 >>> 16) & 0xff] ^ T2[(s2 >>> 8) & 0xff] ^ T3[s3 & 0xff] ^ r12;
              t1 = T0[(s1 >>> 24) & 0xff] ^ T1[(s2 >>> 16) & 0xff] ^ T2[(s3 >>> 8) & 0xff] ^ T3[s0 & 0xff] ^ r13;
              t2 = T0[(s2 >>> 24) & 0xff] ^ T1[(s3 >>> 16) & 0xff] ^ T2[(s0 >>> 8) & 0xff] ^ T3[s1 & 0xff] ^ r14;
              t3 = T0[(s3 >>> 24) & 0xff] ^ T1[(s0 >>> 16) & 0xff] ^ T2[(s1 >>> 8) & 0xff] ^ T3[s2 & 0xff] ^ r15;
              s0 = T0[(t0 >>> 24) & 0xff] ^ T1[(t1 >>> 16) & 0xff] ^ T2[(t2 >>> 8) & 0xff] ^ T3[t3 & 0xff] ^ r16;
              s1 = T0[(t1 >>> 24) & 0xff] ^ T1[(t2 >>> 16) & 0xff] ^ T2[(t3 >>> 8) & 0xff] ^ T3[t0 & 0xff] ^ r17;
              s2 = T0[(t2 >>> 24) & 0xff] ^ T1[(t3 >>> 16) & 0xff] ^ T2[(t0 >>> 8) & 0xff] ^ T3[t1 & 0xff] ^ r18;
              s3 = T0[(t3 >>> 24) & 0xff] ^ T1[(t0 >>> 16) & 0xff] ^ T2[(t1 >>> 8) & 0xff] ^ T3[t2 & 0xff] ^ r19;
              t0 = T0[(s0 >>> 24) & 0xff] ^ T1[(s1 >>> 16) & 0xff] ^ T2[(s2 >>> 8) & 0xff] ^ T3[s3 & 0xff] ^ r20;
              t1 = T0[(s1 >>> 24) & 0xff] ^ T1[(s2 >>> 16) & 0xff] ^ T2[(s3 >>> 8) & 0xff] ^ T3[s0 & 0xff] ^ r21;
              t2 = T0[(s2 >>> 24) & 0xff] ^ T1[(s3 >>> 16) & 0xff] ^ T2[(s0 >>> 8) & 0xff] ^ T3[s1 & 0xff] ^ r22;
              t3 = T0[(s3 >>> 24) & 0xff] ^ T1[(s0 >>> 16) & 0xff] ^ T2[(s1 >>> 8) & 0xff] ^ T3[s2 & 0xff] ^ r23;
              s0 = T0[(t0 >>> 24) & 0xff] ^ T1[(t1 >>> 16) & 0xff] ^ T2[(t2 >>> 8) & 0xff] ^ T3[t3 & 0xff] ^ r24;
              s1 = T0[(t1 >>> 24) & 0xff] ^ T1[(t2 >>> 16) & 0xff] ^ T2[(t3 >>> 8) & 0xff] ^ T3[t0 & 0xff] ^ r25;
              s2 = T0[(t2 >>> 24) & 0xff] ^ T1[(t3 >>> 16) & 0xff] ^ T2[(t0 >>> 8) & 0xff] ^ T3[t1 & 0xff] ^ r26;
              s3 = T0[(t3 >>> 24) & 0xff] ^ T1[(t0 >>> 16) & 0xff] ^ T2[(t1 >>> 8) & 0xff] ^ T3[t2 & 0xff] ^ r27;
              t0 = T0[(s0 >>> 24) & 0xff] ^ T1[(s1 >>> 16) & 0xff] ^ T2[(s2 >>> 8) & 0xff] ^ T3[s3 & 0xff] ^ r28;
              t1 = T0[(s1 >>> 24) & 0xff] ^ T1[(s2 >>> 16) & 0xff] ^ T2[(s3 >>> 8) & 0xff] ^ T3[s0 & 0xff] ^ r29;
              t2 = T0[(s2 >>> 24) & 0xff] ^ T1[(s3 >>> 16) & 0xff] ^ T2[(s0 >>> 8) & 0xff] ^ T3[s1 & 0xff] ^ r30;
              t3 = T0[(s3 >>> 24) & 0xff] ^ T1[(s0 >>> 16) & 0xff] ^ T2[(s1 >>> 8) & 0xff] ^ T3[s2 & 0xff] ^ r31;
              s0 = T0[(t0 >>> 24) & 0xff] ^ T1[(t1 >>> 16) & 0xff] ^ T2[(t2 >>> 8) & 0xff] ^ T3[t3 & 0xff] ^ r32;
              s1 = T0[(t1 >>> 24) & 0xff] ^ T1[(t2 >>> 16) & 0xff] ^ T2[(t3 >>> 8) & 0xff] ^ T3[t0 & 0xff] ^ r33;
              s2 = T0[(t2 >>> 24) & 0xff] ^ T1[(t3 >>> 16) & 0xff] ^ T2[(t0 >>> 8) & 0xff] ^ T3[t1 & 0xff] ^ r34;
              s3 = T0[(t3 >>> 24) & 0xff] ^ T1[(t0 >>> 16) & 0xff] ^ T2[(t1 >>> 8) & 0xff] ^ T3[t2 & 0xff] ^ r35;
              t0 = T0[(s0 >>> 24) & 0xff] ^ T1[(s1 >>> 16) & 0xff] ^ T2[(s2 >>> 8) & 0xff] ^ T3[s3 & 0xff] ^ r36;
              t1 = T0[(s1 >>> 24) & 0xff] ^ T1[(s2 >>> 16) & 0xff] ^ T2[(s3 >>> 8) & 0xff] ^ T3[s0 & 0xff] ^ r37;
              t2 = T0[(s2 >>> 24) & 0xff] ^ T1[(s3 >>> 16) & 0xff] ^ T2[(s0 >>> 8) & 0xff] ^ T3[s1 & 0xff] ^ r38;
              t3 = T0[(s3 >>> 24) & 0xff] ^ T1[(s0 >>> 16) & 0xff] ^ T2[(s1 >>> 8) & 0xff] ^ T3[s2 & 0xff] ^ r39;
              s0 = t0; s1 = t1; s2 = t2; s3 = t3;
              t0 = ((SB[(s0 >>> 24) & 0xff] << 24) | (SB[(s1 >>> 16) & 0xff] << 16) | (SB[(s2 >>> 8) & 0xff] << 8) | SB[s3 & 0xff]) ^ r40;
              t1 = ((SB[(s1 >>> 24) & 0xff] << 24) | (SB[(s2 >>> 16) & 0xff] << 16) | (SB[(s3 >>> 8) & 0xff] << 8) | SB[s0 & 0xff]) ^ r41;
              t2 = ((SB[(s2 >>> 24) & 0xff] << 24) | (SB[(s3 >>> 16) & 0xff] << 16) | (SB[(s0 >>> 8) & 0xff] << 8) | SB[s1 & 0xff]) ^ r42;
              t3 = ((SB[(s3 >>> 24) & 0xff] << 24) | (SB[(s0 >>> 16) & 0xff] << 16) | (SB[(s1 >>> 8) & 0xff] << 8) | SB[s2 & 0xff]) ^ r43;
              c3 = (c3 + 1) | 0;
              if (c3 === 0) { c2 = (c2 + 1) | 0; if (c2 === 0) { c1 = (c1 + 1) | 0; if (c1 === 0) c0 = (c0 + 1) | 0; } }
              var ii = inOff + i, oo = outOff + i;
              out[oo] = inp[ii] ^ (t0 >>> 24);
              out[oo + 1] = inp[ii + 1] ^ (t0 >>> 16);
              out[oo + 2] = inp[ii + 2] ^ (t0 >>> 8);
              out[oo + 3] = inp[ii + 3] ^ t0;
              out[oo + 4] = inp[ii + 4] ^ (t1 >>> 24);
              out[oo + 5] = inp[ii + 5] ^ (t1 >>> 16);
              out[oo + 6] = inp[ii + 6] ^ (t1 >>> 8);
              out[oo + 7] = inp[ii + 7] ^ t1;
              out[oo + 8] = inp[ii + 8] ^ (t2 >>> 24);
              out[oo + 9] = inp[ii + 9] ^ (t2 >>> 16);
              out[oo + 10] = inp[ii + 10] ^ (t2 >>> 8);
              out[oo + 11] = inp[ii + 11] ^ t2;
              out[oo + 12] = inp[ii + 12] ^ (t3 >>> 24);
              out[oo + 13] = inp[ii + 13] ^ (t3 >>> 16);
              out[oo + 14] = inp[ii + 14] ^ (t3 >>> 8);
              out[oo + 15] = inp[ii + 15] ^ t3;
              i += 16;
            }
            if (i < inLen) {
              _aesEncryptBlock128Words(rk, c0, c1, c2, c3, ks);
              c3 = (c3 + 1) | 0;
              if (c3 === 0) { c2 = (c2 + 1) | 0; if (c2 === 0) { c1 = (c1 + 1) | 0; if (c1 === 0) c0 = (c0 + 1) | 0; } }
              pos = 0;
              while (i < inLen) {
                out[outOff + i] = inp[inOff + i] ^ ks[pos++];
                i++;
              }
            } else {
              pos = 16;
            }
            _c0 = c0; _c1 = c1; _c2 = c2; _c3 = c3; _ksPos = pos;
            return inLen;
          }
          for (; i < inLen; i++) {
            if (pos >= 16) {
              _aesEncryptBlock128Words(rk, c0, c1, c2, c3, ks);
              c3 = (c3 + 1) | 0;
              if (c3 === 0) { c2 = (c2 + 1) | 0; if (c2 === 0) { c1 = (c1 + 1) | 0; if (c1 === 0) c0 = (c0 + 1) | 0; } }
              pos = 0;
            }
            var b = (inp[inOff + i] ^ ks[pos++]) & 0xff;
            out[outOff + i] = b > 127 ? b - 256 : b;
          }
          _c0 = c0; _c1 = c1; _c2 = c2; _c3 = c3; _ksPos = pos;
          return inLen;
        }
        return {
          init: function(mode, keySpec, paramSpec) {
            _keySpec = keySpec;
            _rk = (keySpec && keySpec._cachedRk128W) || null;
            _nativeKeyId = (keySpec && keySpec._nativeAesKeyId) || 0;
            if (!_nativeKeyId && typeof __native_aesCtrInitKey === 'function') {
              var rawKeyNative = (keySpec && keySpec.getEncoded) ? keySpec.getEncoded() : (keySpec ? (keySpec.key || keySpec) : []);
              var kLen = rawKeyNative.length || 0;
              if (kLen === 16 || kLen === 24 || kLen === 32) {
                var kArr = new Uint8Array(kLen);
                if (typeof kArr.set === 'function' && (rawKeyNative instanceof Int8Array || rawKeyNative instanceof Uint8Array)) {
                  kArr.set(rawKeyNative, 0);
                } else {
                  for (var ki = 0; ki < kLen; ki++) kArr[ki] = rawKeyNative[ki] & 0xff;
                }
                _nativeKeyId = __native_aesCtrInitKey(kArr.buffer) || 0;
                if (_nativeKeyId && keySpec && typeof keySpec === 'object') {
                  keySpec._nativeAesKeyId = _nativeKeyId;
                }
              }
            }
            var rawIv = (paramSpec && paramSpec.getIV) ? paramSpec.getIV() : (paramSpec ? (paramSpec.iv || paramSpec) : []);
            var ivLen = rawIv.length || 0;
            _c0 = ivLen >= 4
                ? (((rawIv[0] & 0xff) << 24) | ((rawIv[1] & 0xff) << 16) | ((rawIv[2] & 0xff) << 8) | (rawIv[3] & 0xff))
                : ((((0 < ivLen ? (rawIv[0] & 0xff) : 0) << 24) | ((1 < ivLen ? (rawIv[1] & 0xff) : 0) << 16) | ((2 < ivLen ? (rawIv[2] & 0xff) : 0) << 8) | (3 < ivLen ? (rawIv[3] & 0xff) : 0)));
            _c1 = ivLen >= 8
                ? (((rawIv[4] & 0xff) << 24) | ((rawIv[5] & 0xff) << 16) | ((rawIv[6] & 0xff) << 8) | (rawIv[7] & 0xff))
                : ((((4 < ivLen ? (rawIv[4] & 0xff) : 0) << 24) | ((5 < ivLen ? (rawIv[5] & 0xff) : 0) << 16) | ((6 < ivLen ? (rawIv[6] & 0xff) : 0) << 8) | (7 < ivLen ? (rawIv[7] & 0xff) : 0)));
            _c2 = ivLen >= 12
                ? (((rawIv[8] & 0xff) << 24) | ((rawIv[9] & 0xff) << 16) | ((rawIv[10] & 0xff) << 8) | (rawIv[11] & 0xff))
                : ((((8 < ivLen ? (rawIv[8] & 0xff) : 0) << 24) | ((9 < ivLen ? (rawIv[9] & 0xff) : 0) << 16) | ((10 < ivLen ? (rawIv[10] & 0xff) : 0) << 8) | (11 < ivLen ? (rawIv[11] & 0xff) : 0)));
            _c3 = ivLen >= 16
                ? (((rawIv[12] & 0xff) << 24) | ((rawIv[13] & 0xff) << 16) | ((rawIv[14] & 0xff) << 8) | (rawIv[15] & 0xff))
                : ((((12 < ivLen ? (rawIv[12] & 0xff) : 0) << 24) | ((13 < ivLen ? (rawIv[13] & 0xff) : 0) << 16) | ((14 < ivLen ? (rawIv[14] & 0xff) : 0) << 8) | (15 < ivLen ? (rawIv[15] & 0xff) : 0)));
            _ksPos = 16;
            _pendingPartial = 0;
          },
          update: function(inp, inOff, inLen, out, outOff) {
            if (!inp) return 0;
            if (arguments.length >= 4 && out) {
              return _runInto(inp, inOff || 0, inLen || 0, out, outOff || 0);
            }
            var start = inOff || 0;
            var len = (inLen === undefined) ? (inp.length - start) : inLen;
            var dst = new Int8Array(Math.max(0, len));
            _runInto(inp, start, dst.length, dst, 0);
            return dst;
          },
          doFinal: function(inp, inOff, inLen, out, outOff) {
            if (!inp) return new Int8Array(0);
            if (arguments.length >= 4 && out) {
              return _runInto(inp, inOff || 0, inLen || 0, out, outOff || 0);
            }
            var start = inOff || 0;
            var len = (inLen === undefined) ? (inp.length - start) : inLen;
            var dst = new Int8Array(Math.max(0, len));
            _runInto(inp, start, dst.length, dst, 0);
            return dst;
          }
        };
      }
    ''';
  }
}
