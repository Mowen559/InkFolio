/// 同步配置与快照模型 (对齐 PC 端 HikerWebDavSyncManager 与 hikerSyncStore 契约)
class WebDavConfig {
  final String url;
  final String username;
  final String password;
  final String remoteDir;
  final bool autoSyncOnStartup;

  const WebDavConfig({
    this.url = '',
    this.username = '',
    this.password = '',
    this.remoteDir = '/deepcloud',
    this.autoSyncOnStartup = false,
  });

  Map<String, dynamic> toMap() => {
        'url': url,
        'username': username,
        'password': password,
        'remoteDir': remoteDir,
        'autoSyncOnStartup': autoSyncOnStartup,
      };

  factory WebDavConfig.fromMap(Map<String, dynamic> map) => WebDavConfig(
        url: map['url'] ?? '',
        username: map['username'] ?? '',
        password: map['password'] ?? '',
        remoteDir: (map['remoteDir'] == null || map['remoteDir'] == '/hiker')
            ? '/deepcloud'
            : map['remoteDir'],
        autoSyncOnStartup: map['autoSyncOnStartup'] == true,
      );
}

/// 同步执行结果报告
class SyncResult {
  final bool success;
  final String message;
  final int ruleCount;
  final int historyCount;
  final int favoriteCount;
  final DateTime syncTime;

  SyncResult({
    required this.success,
    required this.message,
    this.ruleCount = 0,
    this.historyCount = 0,
    this.favoriteCount = 0,
    DateTime? syncTime,
  }) : syncTime = syncTime ?? DateTime.now();
}

/// WebDAV 连通性测试详细报告
class WebDavConnectionResult {
  final bool success;
  final String message;
  final int? statusCode;
  final int? latencyMs;
  final bool dirExists;

  const WebDavConnectionResult({
    required this.success,
    required this.message,
    this.statusCode,
    this.latencyMs,
    this.dirExists = false,
  });
}

