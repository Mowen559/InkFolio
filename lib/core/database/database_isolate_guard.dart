import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

/// 进程级 SQLite 单 Isolate 所有权守卫：防止后台 Worker Isolate 拉起第二个 SqfliteIsolate
/// 触发 DatabaseTracker._closeExisting() 提前释放主 Isolate 正在使用的 sqlite3* 句柄。
class DatabaseIsolateGuard {
  DatabaseIsolateGuard._();

  static const String _ownerPortName = '__deepcloud_app_database_owner__';
  static bool _isPrimaryIsolate = false;
  static bool _blockedInWorkerIsolate = false;
  static ReceivePort? _ownerPort;

  static void claimPrimaryIsolate() {
    _isPrimaryIsolate = true;
    _blockedInWorkerIsolate = false;
    IsolateNameServer.removePortNameMapping(_ownerPortName);
    _ownerPort?.close();
    final port = ReceivePort();
    _ownerPort = port;
    IsolateNameServer.registerPortWithName(port.sendPort, _ownerPortName);
  }

  static void markWorkerIsolate() {
    _blockedInWorkerIsolate = true;
    _isPrimaryIsolate = false;
  }

  static void releasePrimaryIsolateForTesting() {
    IsolateNameServer.removePortNameMapping(_ownerPortName);
    _ownerPort?.close();
    _ownerPort = null;
    _isPrimaryIsolate = false;
    _blockedInWorkerIsolate = false;
  }

  static void assertAllowed() {
    if (_blockedInWorkerIsolate) {
      throw StateError('[AppDatabase] 禁止在 Worker Isolate 中初始化或访问 SQLite 数据库');
    }
    if (!_isPrimaryIsolate && IsolateNameServer.lookupPortByName(_ownerPortName) != null) {
      throw StateError('[AppDatabase] 主 Isolate 已持有 SQLite 所有权，禁止在非主 Isolate 中打开数据库');
    }
  }
}
