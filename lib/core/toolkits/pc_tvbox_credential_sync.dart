import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

class PcCredentialSyncResult {
  final String digest;
  final bool changed;
  const PcCredentialSyncResult({required this.digest, required this.changed});
}

/// Desktop equivalent of Android's AndroidTvboxCredentialSync (provider-scoped, zero-secret-log).
class PcTvboxCredentialSync {
  PcTvboxCredentialSync._();

  static const String _wexPrefs = 'NewWexFnw_preferences';
  static const Map<String, List<String>> _prefKeysByProvider = {
    'quark': ['Wex_quark_cookie'],
    'uc': ['Wex_ucpan_cookie'],
    'baidu': ['Wex_baidu_cookie'],
    '115': ['Wex_pan115_cookie', 'Wex_115_cookie', '115_cookie', 'cookie_15', 'cookie_115', 'pan115_cookie'],
    'thunder': ['thunderCfg', 'Wex_thunder_token'],
    'guangya': ['Wex_GuangYa_Cache', 'Wex_guangya_token'],
    'tianyi': ['Wex_pan189_cookie'],
    'pan123': ['Wex_123_Login'],
    'bili': ['Wex_bili_cookie'],
    'aliyun': ['Wex_ali_token', 'Wex_alipan_token'],
  };

  static const Map<String, List<String>> _rawFileNamesByProvider = {
    'quark': ['.quarkcookie', 'quark_cookie.txt'],
    'uc': ['.ucpancookie', 'uc_cookie.txt'],
    'baidu': ['.baiducookie', 'baidu_cookie.txt', 'baidu.txt'],
    '115': ['.115cookie', '115_cookie.txt', '115.txt'],
    'thunder': ['.xunleitoken', '.xunleicookie', 'xunlei_token.txt', 'xunlei_cookie.txt', 'xunlei.txt', '.thundertoken', 'thunder_token.txt'],
    'guangya': ['.guangyatoken', '.guangyacookie', 'guangya_token.txt', 'guangya_cookie.txt', 'guangya.txt'],
    'bili': ['bili_cookie.txt', '.bilicookie'],
    'tianyi': ['.189cookie', 'pan189_cookie.txt'],
    'pan123': ['.123token', 'pan123_token.txt'],
    'aliyun': ['ali_token.txt', 'alipan_token.txt'],
  };

  static const Map<String, String> _pizazzFileNamesByProvider = {
    'quark': 'quark_cookie.txt',
    'uc': 'uc_cookie.txt',
    'baidu': 'baidu.txt',
    'aliyun': 'aliyun.txt',
    'thunder': 'xunlei_cookie.txt',
    'guangya': 'guangya_token.txt',
    '115': '115.txt',
  };

  static final Map<String, String> _lastDigestByScope = {};

  static void invalidateCache() => _lastDigestByScope.clear();

  static Future<PcCredentialSyncResult> sync({
    required Directory cacheDir,
    required Map<String, String> credentials,
    Directory? tempRootOverride,
  }) async {
    final normalized = normalizeCredentials(credentials);
    final nextDigest = _digestOf(normalized);
    final scopeKey = '${cacheDir.path}|${tempRootOverride?.path ?? ''}';
    final stateFile = File(p.join(cacheDir.path, 'managed_creds_state.json'));
    if (_lastDigestByScope[scopeKey] == nextDigest && (nextDigest.isEmpty || await stateFile.exists())) {
      return PcCredentialSyncResult(digest: nextDigest, changed: false);
    }
    final state = await _readState(stateFile);
    final prevDigest = '${state['digest'] ?? ''}';
    if (prevDigest == nextDigest && await stateFile.exists()) {
      _lastDigestByScope[scopeKey] = nextDigest;
      return PcCredentialSyncResult(digest: nextDigest, changed: false);
    }
    final prevManaged = Set<String>.from((state['providers'] as List? ?? const []).map((e) => '$e'));
    final tracked = Map<String, String>.from(
      ((state['hashes'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v')),
    );

    final sysTemp = tempRootOverride ?? Directory.systemTemp;
    final tvboxWin = Directory(p.join(sysTemp.path, 'tvbox-win'));
    final tvboxExt = Directory(p.join(sysTemp.path, 'tvbox-ext'));
    final unidbgCtx = Directory(p.join(cacheDir.path, 'unidbg_ctx'));
    final pcCtx = Directory(p.join(cacheDir.path, 'pc_ctx'));

    for (final ctxRoot in [unidbgCtx, pcCtx, tvboxWin]) {
      await _syncSeedFile(ctxRoot, normalized, prevManaged, tracked);
    }
    await _syncFileChannels([unidbgCtx, pcCtx], tvboxWin, tvboxExt, normalized, prevManaged, tracked);

    final changed = prevDigest != nextDigest;
    if (changed || !await stateFile.exists()) {
      final nextState = {
        'digest': nextDigest,
        'providers': normalized.keys.toList(),
        'hashes': tracked,
      };
      await cacheDir.create(recursive: true);
      await stateFile.writeAsString(jsonEncode(nextState), flush: true);
    }
    _lastDigestByScope[scopeKey] = nextDigest;
    return PcCredentialSyncResult(digest: nextDigest, changed: changed);
  }

  static Map<String, String> normalizeCredentials(Map<String, String> raw) {
    final out = <String, String>{};
    raw.forEach((k, v) {
      final canon = canonicalProvider(k);
      final secret = v.trim();
      if (canon.isNotEmpty && secret.isNotEmpty) out[canon] = secret;
    });
    return out;
  }

  static String canonicalProvider(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'quark':
        return 'quark';
      case 'uc':
      case 'ucpan':
        return 'uc';
      case 'baidu':
      case 'bd':
        return 'baidu';
      case 'alipan':
      case 'aliyun':
      case 'ali':
        return 'aliyun';
      case 'thunder':
      case 'xunlei':
        return 'thunder';
      case 'pan115':
      case '115':
        return '115';
      case 'tianyi':
      case 'pan189':
      case '189':
        return 'tianyi';
      case 'pan123':
      case '123':
        return 'pan123';
      case 'bili':
      case 'bilibili':
        return 'bili';
      case 'guangya':
        return 'guangya';
      default:
        return '';
    }
  }

  static Future<void> _syncSeedFile(
    Directory ctxRoot,
    Map<String, String> creds,
    Set<String> prevManaged,
    Map<String, String> tracked,
  ) async {
    final seedFile = File(p.join(ctxRoot.path, 'shared_prefs', 'seed.txt'));
    final rows = <String, String>{};
    if (await seedFile.exists()) {
      for (final line in await seedFile.readAsLines()) {
        if (line.trim().isEmpty) continue;
        final parts = line.split('\t');
        if (parts.length < 3) continue;
        rows['${parts[0]}\t${parts[1]}'] = parts.sublist(2).join('\t');
      }
    }
    var dirty = false;
    _prefKeysByProvider.forEach((provider, keys) {
      final raw = creds[provider] ?? '';
      for (final key in keys) {
        final composite = '$_wexPrefs\t$key';
        final trackKey = 'pref:${seedFile.path}:$key';
        final cur = rows[composite];
        final prevHash = tracked[trackKey];
        if (raw.isNotEmpty) {
          final nextVal = _cleanSeedVal(_formatWexPrefValue(key, raw));
          final canWrite = (cur == null || cur.isEmpty) || (prevHash != null && _sha256(cur) == prevHash);
          if (canWrite) {
            if (cur != nextVal) {
              rows[composite] = nextVal;
              dirty = true;
            }
            tracked[trackKey] = _sha256(nextVal);
          }
        } else if (prevManaged.contains(provider) && prevHash != null) {
          if (cur != null && _sha256(cur) == prevHash) {
            rows.remove(composite);
            dirty = true;
          }
          tracked.remove(trackKey);
        }
      }
    });
    if (creds.isNotEmpty && rows['$_wexPrefs\tpan.thread_proxy_mode'] != 'java') {
      rows['$_wexPrefs\tpan.thread_proxy_mode'] = 'java';
      dirty = true;
    }
    if (!dirty && await seedFile.exists()) return;
    await seedFile.parent.create(recursive: true);
    final lines = rows.entries.map((e) => '${e.key}\t${e.value}').join('\n');
    await seedFile.writeAsString(lines.isEmpty ? '' : '$lines\n', flush: true);
  }

  static Future<void> _syncFileChannels(
    List<Directory> ctxDirs,
    Directory tvboxWin,
    Directory tvboxExt,
    Map<String, String> creds,
    Set<String> prevManaged,
    Map<String, String> tracked,
  ) async {
    final tvRoots = <String>{
      for (final c in ctxDirs) ...[
        p.join(c.path, 'files', 'TV'),
        p.join(c.path, 'TV'),
      ],
      p.join(tvboxWin.path, 'files', 'TV'),
      p.join(tvboxWin.path, 'files', 'files', 'TV'),
      p.join(tvboxWin.path, 'files', 'TVBox'),
      p.join(tvboxWin.path, 'TV'),
      p.join(tvboxWin.path, 'cache', 'TVBox'),
      p.join(tvboxWin.path, 'cache', 'files', 'TV'),
      p.join(tvboxWin.path, 'external', 'TVBox'),
      p.join(tvboxWin.path, 'external', 'TV'),
    };
    final aowuRoots = <String>{
      for (final c in ctxDirs) ...[
        p.join(c.path, 'files', 'aowu'),
        p.join(c.path, 'aowu'),
      ],
      p.join(tvboxWin.path, 'files', 'aowu'),
      p.join(tvboxWin.path, 'cache', 'files', 'aowu'),
    };
    final pizazzRoots = <String>{
      for (final c in ctxDirs) p.join(c.path, 'tvbox-ext', 'TVBox'),
      p.join(tvboxWin.path, 'cache', 'tvbox-ext', 'TVBox'),
      p.join(tvboxWin.path, 'files', 'tvbox-ext', 'TVBox'),
      p.join(tvboxWin.path, 'external', 'TVBox'),
      p.join(tvboxExt.path, 'TVBox'),
    };

    for (final entry in _rawFileNamesByProvider.entries) {
      final value = creds[entry.key] ?? '';
      for (final root in tvRoots) {
        for (final name in entry.value) {
          await _writeOrClear(File(p.join(root, name)), entry.key, value, prevManaged, tracked);
        }
      }
      for (final root in aowuRoots) {
        for (final name in entry.value) {
          await _writeOrClear(File(p.join(root, name)), entry.key, value, prevManaged, tracked);
        }
        final authJson = value.isNotEmpty ? jsonEncode({'cookie': value, 'value': value}) : '';
        await _writeOrClear(File(p.join(root, '${entry.key}.auth')), entry.key, authJson, prevManaged, tracked);
      }
    }
    for (final dir in pizazzRoots) {
      for (final entry in _pizazzFileNamesByProvider.entries) {
        final value = creds[entry.key] ?? '';
        final file = File(p.join(dir, entry.value));
        var nextJson = '';
        if (value.isNotEmpty) {
          final obj = <String, dynamic>{};
          if (await file.exists()) {
            try {
              final decoded = jsonDecode(await file.readAsString());
              if (decoded is Map) obj.addAll(decoded.cast<String, dynamic>());
            } catch (_) {}
          }
          obj['cookie'] = value;
          if ('${obj['nickname'] ?? ''}'.isEmpty) obj['nickname'] = 'DeepCloud';
          if ('${obj['member_type'] ?? ''}'.isEmpty) obj['member_type'] = '1';
          nextJson = jsonEncode(obj);
        }
        await _writeOrClear(file, entry.key, nextJson, prevManaged, tracked);
      }
    }
  }

  static Future<void> _writeOrClear(
    File file,
    String provider,
    String content,
    Set<String> prevManaged,
    Map<String, String> tracked,
  ) async {
    try {
      final trackKey = 'file:${file.path}';
      final prevHash = tracked[trackKey];
      final existing = await file.exists() ? await file.readAsString() : null;
      if (content.isNotEmpty) {
        final canWrite = (existing == null || existing.isEmpty) || (prevHash != null && _sha256(existing) == prevHash);
        if (canWrite) {
          if (existing != content) {
            await file.parent.create(recursive: true);
            await file.writeAsString(content, flush: true);
          }
          tracked[trackKey] = _sha256(content);
        }
      } else if (prevManaged.contains(provider) && prevHash != null) {
        if (existing != null && _sha256(existing) == prevHash) {
          await file.delete();
        }
        tracked.remove(trackKey);
      }
    } catch (_) {}
  }

  static String _formatWexPrefValue(String prefKey, String raw) {
    final trimmed = raw.trim();
    if (prefKey == 'Wex_GuangYa_Cache') {
      final obj = _tryJsonMap(trimmed);
      return jsonEncode({
        'token_type': _firstNonEmpty([obj?['token_type'], obj?['tokenType'], 'Bearer']),
        'access_token': _firstNonEmpty([obj?['access_token'], obj?['accessToken']]),
        'refresh_token': _firstNonEmpty([obj?['refresh_token'], obj?['refreshToken'], trimmed]),
      });
    }
    if (prefKey == 'thunderCfg') {
      final obj = _tryJsonMap(trimmed);
      final resp = obj?['token_resp'] is Map ? (obj!['token_resp'] as Map).cast<String, dynamic>() : obj;
      return jsonEncode({
        'accessToken': _firstNonEmpty([resp?['accessToken'], resp?['access_token']]),
        'refreshToken': _firstNonEmpty([resp?['refreshToken'], resp?['refresh_token'], trimmed]),
        'tokenType': _firstNonEmpty([resp?['tokenType'], resp?['token_type'], 'Bearer']),
        'userId': _firstNonEmpty([resp?['userId'], resp?['sub']]),
      });
    }
    return trimmed;
  }

  static Map<String, dynamic>? _tryJsonMap(String s) {
    if (!s.startsWith('{')) return null;
    try {
      final d = jsonDecode(s);
      return d is Map ? d.cast<String, dynamic>() : null;
    } catch (_) {
      return null;
    }
  }

  static String _firstNonEmpty(List<dynamic> values) {
    for (final v in values) {
      final s = '${v ?? ''}'.trim();
      if (s.isNotEmpty) return s;
    }
    return '';
  }

  static Future<Map<String, dynamic>> _readState(File file) async {
    if (!await file.exists()) return const {};
    try {
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map ? decoded.cast<String, dynamic>() : const {};
    } catch (_) {
      return const {};
    }
  }

  static String _cleanSeedVal(String s) => s.replaceAll(RegExp(r'[\r\n\t]'), '');

  static String _digestOf(Map<String, String> creds) {
    if (creds.isEmpty) return '';
    final keys = creds.keys.toList()..sort();
    return _sha256(keys.map((k) => '$k:${creds[k]}').join('|'));
  }

  static String _sha256(String s) => sha256.convert(utf8.encode(s)).toString();
}
