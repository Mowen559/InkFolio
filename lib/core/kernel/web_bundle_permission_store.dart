import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import 'bridge_namespace_registry.dart';

/// `WebBundle` 敏感权限运行期用户授权持久化存储（默认 fail-closed，严禁 manifest 自授权）
class WebBundlePermissionStore extends ChangeNotifier {
  static final WebBundlePermissionStore instance = WebBundlePermissionStore._();
  WebBundlePermissionStore._();

  static const String storageKey = 'web_bundle_grants_v1';

  static const Set<String> sensitivePermissions = {
    'player.capture',
    'player.configure',
    'player.control',
    'net.request',
    'role.invoke',
    'host.navigate',
    'host.openUrl',
    'storage.isolated',
    'browser.debug',
    'proxy.manage',
  };

  static const Map<String, String> permissionLabels = {
    'player.read': '读取播放/阅读只读状态与能力清单',
    'player.control': '控制播放/暂停/跳转/切集',
    'player.capture': '截取当前视频单帧画面（限频 500ms、上限 1MB）',
    'player.configure': '调整解码器、音字幕轨、音量、EQ、字号等白名单设置',
    'storage.isolated': '读写本插件隔离本地存储',
    'net.request': '发起外部公网 HTTP 请求（已阻断内网与本机 MCP）',
    'role.invoke': '调用已启用的生态角色提供方',
    'host.navigate': '触发白名单页面导航动作',
    'host.openUrl': '调用系统浏览器打开外部链接',
    'host.toast': '展示宿主轻提示（节流 800ms）',
    'browser.debug': '监听墨海浏览器控制台日志与网络请求（自动脱敏 Cookie/鉴权头），并允许在当前网页执行调试脚本',
    'proxy.manage': '托管本机代理内核（Mihomo）、导入订阅配置并切换应用内/系统代理',
  };

  static String labelOf(String permission) =>
      permissionLabels[permission] ?? BridgeNamespaceRegistry.instance.labelOfPermission(permission) ?? permission;

  static bool isSensitive(String permission) =>
      sensitivePermissions.contains(permission) || BridgeNamespaceRegistry.instance.isSensitivePermission(permission);

  final Map<String, ({Set<String> granted, Set<String> denied})> _records = {};
  bool _loaded = false;
  Future<void>? _loadFuture;
  Future<String?> Function(String key)? _readOverride;
  Future<void> Function(String key, String value)? _writeOverride;

  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loadFuture ??= _loadInternal();
  }

  Future<void> _loadInternal() async {
    try {
      final raw = await (_readOverride?.call(storageKey) ?? AppDatabase.instance.getVar(storageKey));
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _records.clear();
          decoded.forEach((k, v) {
            if (v is! Map) return;
            final g = v['granted'] is List ? (v['granted'] as List).map((e) => '$e'.trim()).toSet() : <String>{};
            final d = v['denied'] is List ? (v['denied'] as List).map((e) => '$e'.trim()).toSet() : <String>{};
            _records['$k'] = (granted: g, denied: d);
          });
        }
      }
      _loaded = true;
    } catch (_) {
      _loaded = true;
    } finally {
      _loadFuture = null;
    }
  }

  Future<void> _persist() async {
    final map = <String, dynamic>{};
    _records.forEach((id, rec) {
      map[id] = {
        'granted': rec.granted.toList()..sort(),
        'denied': rec.denied.toList()..sort(),
      };
    });
    final raw = jsonEncode(map);
    try {
      if (_writeOverride != null) {
        await _writeOverride!(storageKey, raw);
      } else {
        await AppDatabase.instance.putVar(storageKey, raw);
      }
    } catch (_) {}
  }

  /// 计算当前实际生效的最小权限集：仅保留非敏感声明权限 + 用户显式授予的敏感权限
  List<String> effectivePermissions(String providerId, List<String> declared) {
    final rec = _records[providerId];
    return declared.where((p) {
      if (!isSensitive(p)) return true;
      return rec?.granted.contains(p) ?? false;
    }).toList();
  }

  /// 找出尚未经用户决策（既不在 `granted` 也不在 `denied`）的新增敏感权限
  List<String> pendingSensitivePermissions(String providerId, List<String> declared) {
    final rec = _records[providerId];
    return declared.where((p) {
      if (!isSensitive(p)) return false;
      final decided = (rec?.granted.contains(p) ?? false) || (rec?.denied.contains(p) ?? false);
      return !decided;
    }).toList();
  }

  Future<void> recordDecision({
    required String providerId,
    required Iterable<String> granted,
    required Iterable<String> denied,
  }) async {
    await ensureLoaded();
    final cur = _records[providerId] ?? (granted: <String>{}, denied: <String>{});
    final nextG = {...cur.granted};
    final nextD = {...cur.denied};
    for (final p in granted) {
      nextG.add(p);
      nextD.remove(p);
    }
    for (final p in denied) {
      nextD.add(p);
      nextG.remove(p);
    }
    _records[providerId] = (granted: nextG, denied: nextD);
    await _persist();
    notifyListeners();
  }

  Future<void> revoke(String providerId) async {
    await ensureLoaded();
    if (_records.remove(providerId) == null) return;
    await _persist();
    notifyListeners();
  }

  /// 只读返回指定 `providerId` 的已授予与已拒绝敏感权限副本
  ({Set<String> granted, Set<String> denied}) recordOf(String providerId) {
    final cur = _records[providerId];
    if (cur == null) return (granted: <String>{}, denied: <String>{});
    return (
      granted: Set<String>.from(cur.granted),
      denied: Set<String>.from(cur.denied),
    );
  }

  @visibleForTesting
  void configureForTest({
    Future<String?> Function(String key)? read,
    Future<void> Function(String key, String value)? write,
  }) {
    _records.clear();
    _loaded = false;
    _loadFuture = null;
    _readOverride = read;
    _writeOverride = write;
  }
}
