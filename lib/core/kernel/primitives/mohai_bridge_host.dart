import 'dart:convert';
import '../contribution_models.dart';
import 'headless_media_primitives.dart';

/// 受控 WebSurface 沙箱向小程序暴露的统一 MohaiBridge 宿主处理器
///
/// 安全边界：
/// 1. 仅绑定当前会话打开的单一资源句柄，绝不开放任意盘符路径遍历；
/// 2. 主题令牌只读暴露；
/// 3. 阅读进度按资源 URI 隔离存储。
class MohaiBridgeHost {
  final String sessionId;
  final ViewerOpenContext context;
  final DocumentStreamReader streamReader;
  final Map<String, String> Function() readThemeTokens;
  final Future<Map<String, dynamic>?> Function(String resourceUri)? loadProgress;
  final Future<void> Function(String resourceUri, Map<String, dynamic> progress)? saveProgress;
  final void Function(String message)? onToast;
  final void Function()? onClose;
  bool _disposed = false;

  MohaiBridgeHost({
    required this.sessionId,
    required this.context,
    required this.streamReader,
    required this.readThemeTokens,
    this.loadProgress,
    this.saveProgress,
    this.onToast,
    this.onClose,
  });

  bool get isDisposed => _disposed;

  Future<Map<String, dynamic>> handleMessage(Map<String, dynamic> req) async {
    if (_disposed) {
      return {'ok': false, 'error': 'BRIDGE_DISPOSED'};
    }
    final reqSession = req['sessionId']?.toString();
    if (reqSession != null && reqSession.isNotEmpty && reqSession != sessionId) {
      return {'ok': false, 'error': 'INVALID_SESSION_TOKEN'};
    }

    final method = req['method']?.toString().trim() ?? '';
    final params = req['params'] is Map ? Map<String, dynamic>.from(req['params'] as Map) : const <String, dynamic>{};

    try {
      switch (method) {
        case 'mohai.file.getMeta':
          final meta = await streamReader.getMeta();
          return {'ok': true, 'data': meta.toJson()};
        case 'mohai.file.readChunk':
          final requestedPath = params['uri']?.toString() ?? params['path']?.toString() ?? '';
          if (requestedPath.isNotEmpty && requestedPath != context.uri) {
            return {'ok': false, 'error': 'UNAUTHORIZED_RESOURCE_SCOPE'};
          }
          final offset = int.tryParse('${params['offset'] ?? 0}') ?? 0;
          final length = int.tryParse('${params['length'] ?? 65536}') ?? 65536;
          final bytes = await streamReader.readChunk(offset, length);
          return {'ok': true, 'data': {'base64': base64Encode(bytes), 'byteLength': bytes.length}};
        case 'mohai.theme.getTokens':
          return {'ok': true, 'data': readThemeTokens()};
        case 'mohai.history.getProgress':
          final data = loadProgress != null ? await loadProgress!(context.uri) : null;
          return {'ok': true, 'data': data ?? const <String, dynamic>{}};
        case 'mohai.history.saveProgress':
          if (saveProgress != null) {
            await saveProgress!(context.uri, params);
          }
          return {'ok': true, 'data': {'saved': true}};
        case 'mohai.ui.toast':
          onToast?.call('${params['message'] ?? ''}');
          return {'ok': true, 'data': true};
        case 'mohai.ui.close':
          onClose?.call();
          return {'ok': true, 'data': true};
        default:
          return {'ok': false, 'error': 'UNKNOWN_BRIDGE_METHOD: $method'};
      }
    } catch (e) {
      return {'ok': false, 'error': '$e'};
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await streamReader.close();
  }
}
