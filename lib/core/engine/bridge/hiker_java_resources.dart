import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import '../../toolkits/pc_jar_runtime_bridge.dart';

class HikerJavaResources {
  static Future<String?> javaHome() async {
    final managedJava = await PcJarRuntimeBridge.findManagedJavaExe();
    if (managedJava != null && managedJava.trim().isNotEmpty) {
      return File(managedJava).parent.parent.path;
    }
    final configured = Platform.environment['JAVA_HOME'];
    if (configured != null || !Platform.isWindows) return configured;
    try {
      final probe = await Process.run('java', ['-XshowSettings:properties', '-version'])
          .timeout(const Duration(seconds: 5));
      return RegExp(r'java.home\s*=\s*([^\r\n]+)').firstMatch('${probe.stderr}')?.group(1)?.trim();
    } catch (_) { return null; }
  }

  static Future<void> materialize(Directory cache) async {
    try {
      final raw = await rootBundle.loadString('assets/shims/hiker-java-helper.json');
      final bundle = jsonDecode(raw) as Map;
      for (final entry in (bundle['classes'] as Map).entries) {
        final name = entry.key as String;
        if (!RegExp(r'^com/deepcloud/hiker/[A-Za-z]+\.class$').hasMatch(name)) {
          throw const FormatException('Invalid Java helper resource');
        }
        final file = File('${cache.path}/$name');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(base64Decode(entry.value as String), flush: true);
      }
    } catch (_) {
      // Missing helper disables the optional capability, not the legacy JVM host.
    }
  }
}
