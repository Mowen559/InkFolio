import 'dart:convert';
import '../database/app_database.dart';
import '../../domain/models/rule.dart';

/// Local Hiker preference. Not part of exported rule data or TVBox policy.
class HikerJavaPolicy {
  static const key = '__hiker_native_java_compatibility__';
  static bool enabled = false;
  static Future<void>? _loading;
  static Future<String?> Function()? debugReader;
  static Future<void> Function(String)? debugWriter;

  static Future<void> load() => _loading ??= () async {
    try {
      final raw = await (debugReader?.call() ?? AppDatabase.instance.getVar(key));
      enabled = jsonDecode(raw ?? 'false') == true;
    } catch (_) { enabled = false; }
  }();

  static Future<void> save(bool value) async {
    final writer = debugWriter;
    if (writer != null) { await writer(jsonEncode(value)); }
    else { await AppDatabase.instance.putVar(key, jsonEncode(value)); }
    enabled = value;
    _loading = Future.value();
  }

  static Future<bool> capture(HikerRule rule) async {
    await load();
    return rule.nativeJavaCompatibility ??= enabled;
  }
}
