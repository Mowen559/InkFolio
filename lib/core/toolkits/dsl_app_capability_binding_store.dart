import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../kernel/contribution_registry.dart';
import '../player/magnet/magnet_local_daemon_launcher.dart';
import '../player/magnet/magnet_manager.dart';
import '../workbench/code_environment_config.dart';

/// 按宿主小程序隔离的依赖启停绑定持久化与状态快照计算器
class DslAppCapabilityBindingStore {
  DslAppCapabilityBindingStore._();

  static const String _keyPrefix = 'dsl_app_disabled_deps:';
  static final Map<String, Set<String>> _cache = {};

  static Set<String> disabledDepsSync(String hostAppId) =>
      Set.unmodifiable(_cache[hostAppId.trim()] ?? const <String>{});

  static bool isDisabledSync(String hostAppId, String depAppId) {
    final host = hostAppId.trim();
    final dep = depAppId.trim();
    if (host.isEmpty || dep.isEmpty) return false;
    return _cache[host]?.contains(dep) ?? false;
  }

  static Future<Set<String>> ensureLoaded(String hostAppId) async {
    final clean = hostAppId.trim();
    if (clean.isEmpty) return const <String>{};
    if (_cache.containsKey(clean)) return _cache[clean]!;
    final set = <String>{};
    try {
      final raw = await AppDatabase.instance.getVar('$_keyPrefix$clean');
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            final s = '$item'.trim();
            if (s.isNotEmpty) set.add(s);
          }
        }
      }
    } catch (_) {}
    _cache[clean] = set;
    return set;
  }

  static Future<void> setDependencyEnabled(
    String hostAppId,
    String depAppId,
    bool enabled,
  ) async {
    final host = hostAppId.trim();
    final dep = depAppId.trim();
    if (host.isEmpty || dep.isEmpty) return;
    final current = Set<String>.from(_cache[host] ?? await ensureLoaded(host));
    if (enabled) {
      current.remove(dep);
    } else {
      current.add(dep);
    }
    _cache[host] = current;
    DslIsolateExecutor().evictPipelineCache(host);
    ContributionRegistry.instance.notifyContributionChanged();
    try {
      await AppDatabase.instance.putVar('$_keyPrefix$host', jsonEncode(current.toList()..sort()));
    } catch (_) {}
  }

  static void resetForTest() => _cache.clear();

  /// 计算当前宿主小程序的依赖就绪态（用于 Settings 等页面的 visibleWhen 动态显隐）
  static Future<Map<String, dynamic>> computeCapabilityStatus(String hostAppId) async {
    await ensureLoaded(hostAppId);
    final reg = ContributionRegistry.instance;
    final appsMap = <String, bool>{};
    final rolesMap = <String, bool>{};

    bool isAppActive(String targetAppId) {
      if (targetAppId.trim().isEmpty) return false;
      final bundle = reg.bundleFor(targetAppId);
      if (bundle != null && reg.isPackageEnabled(targetAppId) && !isDisabledSync(hostAppId, targetAppId)) {
        return true;
      }
      final replacementId = reg.findActiveReplacementId(targetAppId);
      if (replacementId != null && !isDisabledSync(hostAppId, replacementId)) {
        return true;
      }
      return false;
    }

    for (final bundle in reg.registeredBundles) {
      if (bundle.providerId == 'builtin' || bundle.providerId.startsWith('hiker:')) continue;
      final active = isAppActive(bundle.providerId);
      appsMap[bundle.providerId] = active;
      if (active) {
        for (final p in bundle.providers) {
          if (reg.providers.isEnabled(p.uniqueKey)) {
            rolesMap[p.role] = true;
          }
        }
      }
    }

    bool hasNetdisk = isAppActive('toolkit-netdisk-accounts');
    if (!hasNetdisk) {
      for (final p in reg.providers.listByRole('stream-resolver', onlyEnabled: true)) {
        if (!isDisabledSync(hostAppId, p.providerId) &&
            (p.providerId.contains('netdisk') || p.pipeline == 'listAccounts')) {
          hasNetdisk = true;
          break;
        }
      }
    }

    final hasMagnet = await _probeMagnetReady();

    return {
      'apps': appsMap,
      'roles': rolesMap,
      'hasNetdisk': hasNetdisk,
      'hasNetdiskResolver': isAppActive('toolkit-netdisk-resolver'),
      'hasCatvod': isAppActive('toolkit-catvod-host'),
      'hasTracker': isAppActive('toolkit-series-tracker') || (rolesMap['tracker-provider'] == true),
      'hasTmdb': isAppActive('toolkit-tmdb-scraper') || (rolesMap['metadata-provider'] == true),
      'hasTvbox': isAppActive('toolkit-tvbox-live-hub'),
      'hasEnvDetector': isAppActive('toolkit-env-detector'),
      'hasMagnet': hasMagnet,
    };
  }

  static Future<bool> _probeMagnetReady() async {
    try {
      if (!kIsWeb && Platform.isAndroid) {
        final thunderDriver = MagnetStreamingManager.instance.registeredDrivers.where((d) => d.id == 'thunder').firstOrNull;
        if (thunderDriver != null && thunderDriver.isSupported) return true;
      }
      final cfg = await CodeEnvironmentConfig.load();
      final localBin = await MagnetLocalDaemonLauncher.resolveLocalBinary(config: cfg);
      if (localBin != null && localBin.isNotEmpty) return true;
      final hp = MagnetLocalDaemonLauncher.parseHostPort(cfg.effectiveMagnetEndpoint);
      final sock = await Socket.connect(hp.host, hp.port, timeout: const Duration(milliseconds: 250));
      sock.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }
}
