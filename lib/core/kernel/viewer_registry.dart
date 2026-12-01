import 'contribution_models.dart';

typedef ViewerDispatchCallback = Future<bool> Function(
  ContributedViewerDescriptor descriptor,
  ViewerOpenContext context,
);

/// 双端统一的查看器注册与默认仲裁表
///
/// 仲裁优先级：用户显式设置的默认查看器 > 新装候选提醒（绝不静默抢占） > 内置默认实现
class ViewerRegistry {
  final Map<String, ContributedViewerDescriptor> _descriptors = {};
  final Map<String, String> _extensionDefaults = {};
  final Map<String, String> _kindDefaults = {};
  final Map<String, String> _legacyAliases = {
    'video': 'builtin:video',
    'audio': 'builtin:audio',
    'image': 'builtin:image',
    'pdf': 'builtin:pdf',
    'novel': 'builtin:novel',
    'comic': 'builtin:comic',
    'text': 'builtin:text',
    'system': 'builtin:system',
  };

  ViewerDispatchCallback? fallbackCarrierDispatcher;

  void register(ContributedViewerDescriptor descriptor) {
    _descriptors[descriptor.id] = descriptor;
  }

  void unregisterByProvider(String providerId) {
    if (providerId == 'builtin') return;
    _descriptors.removeWhere((_, v) => v.providerId == providerId);
  }

  ContributedViewerDescriptor? getById(String id) {
    final mapped = _legacyAliases[id] ?? id;
    return _descriptors[mapped] ?? _descriptors[id];
  }

  List<ContributedViewerDescriptor> listAll() => List.unmodifiable(_descriptors.values);

  List<ContributedViewerDescriptor> candidatesForExtension(String rawExt) {
    final ext = ViewerOpenContext.normalizeExt(rawExt);
    final specific = <ContributedViewerDescriptor>[];
    final wildcard = <ContributedViewerDescriptor>[];
    for (final d in _descriptors.values) {
      if (d.extensions.contains(ext)) {
        specific.add(d);
      } else if (d.extensions.contains('*')) {
        wildcard.add(d);
      }
    }
    specific.sort((a, b) => b.priority.compareTo(a.priority));
    return [...specific, ...wildcard];
  }

  List<ContributedViewerDescriptor> candidatesForKind(ViewerKind kind) {
    final list = _descriptors.values.where((d) => d.kind == kind).toList();
    list.sort((a, b) => b.priority.compareTo(a.priority));
    return list;
  }

  void setDefaultForExtension(String rawExt, String viewerId) {
    final ext = ViewerOpenContext.normalizeExt(rawExt);
    if (ext.isEmpty) return;
    _extensionDefaults[ext] = _legacyAliases[viewerId] ?? viewerId;
  }

  void clearDefaultForExtension(String rawExt) {
    _extensionDefaults.remove(ViewerOpenContext.normalizeExt(rawExt));
  }

  void setDefaultForKind(ViewerKind kind, String viewerId) {
    _kindDefaults[kind.name] = _legacyAliases[viewerId] ?? viewerId;
  }

  void clearDefaultForKind(ViewerKind kind) {
    _kindDefaults.remove(kind.name);
  }

  Map<String, dynamic> exportOverrides() => {
        'extensions': Map<String, String>.from(_extensionDefaults),
        'kinds': Map<String, String>.from(_kindDefaults),
      };

  void importOverrides(Map<String, dynamic> raw) {
    _extensionDefaults.clear();
    _kindDefaults.clear();
    if (raw['extensions'] is Map) {
      (raw['extensions'] as Map).forEach((k, v) {
        final ext = ViewerOpenContext.normalizeExt('$k');
        if (ext.isNotEmpty && '$v'.trim().isNotEmpty) _extensionDefaults[ext] = '$v'.trim();
      });
    }
    if (raw['kinds'] is Map) {
      (raw['kinds'] as Map).forEach((k, v) {
        if ('$v'.trim().isNotEmpty) _kindDefaults['$k'.trim()] = '$v'.trim();
      });
    }
  }

  /// 解析当前最匹配的生效查看器：用户扩展名默认 > 用户媒体类型默认 > 内置匹配 > 第三方首次非抢占兜底
  ContributedViewerDescriptor? resolve(ViewerOpenContext ctx, {String? overrideViewerId}) {
    if (overrideViewerId != null && overrideViewerId.trim().isNotEmpty) {
      final explicit = getById(overrideViewerId.trim());
      if (explicit != null) return explicit;
    }

    final ext = ctx.ext.isNotEmpty
        ? ViewerOpenContext.normalizeExt(ctx.ext)
        : ViewerOpenContext.extractExtension(ctx.uri);

    if (ext.isNotEmpty) {
      final userExtId = _extensionDefaults[ext];
      if (userExtId != null) {
        final found = getById(userExtId);
        if (found != null) return found;
      }
    }

    final userKindId = _kindDefaults[ctx.kind.name];
    if (userKindId != null) {
      final found = getById(userKindId);
      if (found != null) return found;
    }

    if (ext.isNotEmpty) {
      final extMatches = candidatesForExtension(ext);
      final builtinExt = extMatches.where((d) => d.isBuiltin).toList();
      if (builtinExt.isNotEmpty) return builtinExt.first;
      if (extMatches.isNotEmpty) return extMatches.first;
    }

    final kindMatches = candidatesForKind(ctx.kind);
    final builtinKind = kindMatches.where((d) => d.isBuiltin).toList();
    if (builtinKind.isNotEmpty) return builtinKind.first;
    if (kindMatches.isNotEmpty) return kindMatches.first;

    return getById('builtin:system');
  }

  Future<bool> dispatch(ViewerOpenContext ctx, {String? overrideViewerId}) async {
    final target = resolve(ctx, overrideViewerId: overrideViewerId);
    if (target == null) return false;
    if (target.onDispatch != null) {
      return target.onDispatch!(ctx);
    }
    if (fallbackCarrierDispatcher != null) {
      return fallbackCarrierDispatcher!(target, ctx);
    }
    return false;
  }

  void clearAllForTest() {
    _descriptors.clear();
    _extensionDefaults.clear();
    _kindDefaults.clear();
    fallbackCarrierDispatcher = null;
  }
}
