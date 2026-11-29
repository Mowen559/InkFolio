import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../database/app_database.dart';
import 'cloud_auth_vault_store.dart';

/// 跨平台物理硬件指纹采集与持久化辅助器
class DeviceHardwareIdResolver {
  DeviceHardwareIdResolver._();

  static Future<String> resolvePersistentHardwareId() async {
    final cached = await AppDatabase.instance.getVar('cloud_device_hardware_id');
    if (cached != null && cached.isNotEmpty) {
      await CloudAuthVaultStore.instance.writeEntries({'cloud_device_hardware_id': cached});
      return cached;
    }
    final vaultCached = await CloudAuthVaultStore.instance.readKey('cloud_device_hardware_id');
    if (vaultCached != null && vaultCached.isNotEmpty) {
      try {
        await AppDatabase.instance.putVar('cloud_device_hardware_id', vaultCached);
      } catch (_) {}
      return vaultCached;
    }

    final rawId = await _readPlatformHardwareId();
    String finalId;
    if (rawId.isNotEmpty) {
      final digest = crypto.sha256.convert(utf8.encode(rawId)).toString();
      finalId = 'dc-hw-${digest.substring(0, 32)}';
    } else {
      var fallbackId = await AppDatabase.instance.getVar('cloud_device_id');
      if (fallbackId == null || fallbackId.isEmpty) {
        final rng = math.Random.secure();
        final suffix = List.generate(16, (_) => rng.nextInt(16).toRadixString(16)).join();
        fallbackId = 'dc-${DateTime.now().millisecondsSinceEpoch}-$suffix';
        await AppDatabase.instance.putVar('cloud_device_id', fallbackId);
      }
      finalId = fallbackId;
    }

    await AppDatabase.instance.putVar('cloud_device_hardware_id', finalId);
    await CloudAuthVaultStore.instance.writeEntries({'cloud_device_hardware_id': finalId});
    return finalId;
  }

  static Future<String> _readPlatformHardwareId() async {
    try {
      if (kIsWeb) return '';
      if (Platform.isWindows) {
        final res = Process.runSync(
          'reg',
          ['query', r'HKLM\SOFTWARE\Microsoft\Cryptography', '/v', 'MachineGuid'],
          runInShell: true,
        );
        final match = res.exitCode == 0
            ? RegExp(r'MachineGuid\s+REG_SZ\s+([^\r\n]+)', caseSensitive: false).firstMatch(res.stdout.toString())
            : null;
        return match?.group(1) != null ? 'win-${match!.group(1)!.trim()}' : '';
      }
      if (Platform.isMacOS) {
        final res = Process.runSync('ioreg', ['-rd1', '-c', 'IOPlatformExpertDevice']);
        final match = res.exitCode == 0
            ? RegExp(r'"IOPlatformUUID"\s*=\s*"([^"]+)"').firstMatch(res.stdout.toString())
            : null;
        return match?.group(1) != null ? 'mac-${match!.group(1)!.trim()}' : '';
      }
      if (Platform.isLinux) {
        for (final path in const ['/etc/machine-id', '/var/lib/dbus/machine-id']) {
          final f = File(path);
          if (f.existsSync() && f.readAsStringSync().trim().isNotEmpty) {
            return 'linux-${f.readAsStringSync().trim()}';
          }
        }
      } else if (Platform.isAndroid) {
        final hw = await const MethodChannel('deepcloud/device').invokeMethod<String>('getHardwareId');
        if (hw != null && hw.isNotEmpty) return 'android-$hw';
      }
    } catch (e) {
      debugPrint('[DeviceHardwareIdResolver] 读取硬件指纹异常: $e');
    }
    return '';
  }
}
