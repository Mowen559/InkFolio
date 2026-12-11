import 'dart:ffi' show Abi;
import 'dart:io';
import 'package:path/path.dart' as p;

/// macOS 桌面端 GUI 进程（Finder/Dock 启动无完整 Shell PATH）工具链路径探索器
class RuntimeEnvMacosResolver {
  RuntimeEnvMacosResolver._();

  static String resolveArchLabel() {
    if (!Platform.isMacOS) return 'darwin-arm64';
    return Abi.current() == Abi.macosArm64 ? 'darwin-arm64' : 'darwin-x64';
  }

  static List<String> _existing(Iterable<String> candidates) => [
        for (final raw in candidates)
          if (raw.trim().isNotEmpty && File(raw).existsSync()) raw,
      ];

  static List<String> _globMatchingSubdirs(String parentDir, List<String> tailSegments, {bool reverseOrder = true}) {
    final dir = Directory(parentDir);
    if (!dir.existsSync()) return const [];
    final hits = <String>[];
    try {
      final entries = dir.listSync().whereType<Directory>().toList()
        ..sort((a, b) => reverseOrder ? b.path.compareTo(a.path) : a.path.compareTo(b.path));
      for (final sub in entries) {
        final candidate = p.joinAll([sub.path, ...tailSegments]);
        if (File(candidate).existsSync()) hits.add(candidate);
      }
    } catch (_) {}
    return hits;
  }

  static List<String> collectPythonCandidates() {
    final home = Platform.environment['HOME'] ?? '';
    return _existing([
      '/opt/homebrew/bin/python3',
      '/usr/local/bin/python3',
      '/Library/Frameworks/Python.framework/Versions/Current/bin/python3',
      ..._globMatchingSubdirs('/Library/Frameworks/Python.framework/Versions', ['bin', 'python3']),
      ..._globMatchingSubdirs('/opt/homebrew/opt', ['bin', 'python3']),
      if (home.isNotEmpty) ..._globMatchingSubdirs(p.join(home, '.pyenv', 'versions'), ['bin', 'python3']),
      '/usr/bin/python3',
    ]);
  }

  static List<String> collectNodeCandidates() {
    final home = Platform.environment['HOME'] ?? '';
    return _existing([
      '/opt/homebrew/bin/node',
      '/usr/local/bin/node',
      if (home.isNotEmpty) ..._globMatchingSubdirs(p.join(home, '.nvm', 'versions', 'node'), ['bin', 'node']),
      ..._globMatchingSubdirs('/opt/homebrew/opt', ['bin', 'node']),
      if (home.isNotEmpty) p.join(home, '.volta', 'bin', 'node'),
    ]);
  }

  static List<String> collectJavaCandidates(String toolName) {
    final out = <String>[
      '/opt/homebrew/bin/$toolName',
      '/usr/local/bin/$toolName',
      ..._globMatchingSubdirs('/opt/homebrew/opt', ['libexec', 'openjdk.jdk', 'Contents', 'Home', 'bin', toolName]),
      ..._globMatchingSubdirs('/Library/Java/JavaVirtualMachines', ['Contents', 'Home', 'bin', toolName]),
      '/usr/bin/$toolName',
    ];
    return _existing(out);
  }

  static List<String> collectMagnetCandidates() => _existing(const [
        '/opt/homebrew/bin/torrest',
        '/opt/homebrew/bin/rqbit',
        '/opt/homebrew/bin/librqbit',
        '/usr/local/bin/torrest',
        '/usr/local/bin/rqbit',
        '/usr/local/bin/librqbit',
      ]);
}
