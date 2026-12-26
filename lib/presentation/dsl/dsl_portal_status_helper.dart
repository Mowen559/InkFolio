import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../theme/deep_ui_tokens.dart';

/// DSL 门户页空态与上游网络诊断判定辅助（防止非列表/嵌套状态/自处理错误页误报）
class DslPortalStatusHelper {
  DslPortalStatusHelper._();

  static const Set<String> _localOnlyHostTargets = {
    'appPrefs',
    'favorites',
    'history',
    'tracking',
    'installedRules',
    'localVault',
    'static',
    'capabilityStatus',
    'listProviders',
    'togetherRoom',
  };

  static const Set<String> _nonExternalActionTypes = {
    'setState',
    'setAppState',
    'setPref',
    'toast',
    'openHost',
    'webCommand',
    'navigate',
    'navigateBack',
    'openModal',
  };

  static bool hasLoadedListContent(
    Map<String, dynamic> state, [
    Map<String, dynamic> appState = const {},
  ]) {
    bool scan(dynamic node, int depth) {
      if (depth > 6 || node == null) return false;
      if (node is List) return node.isNotEmpty;
      if (node is Map) {
        for (final entry in node.entries) {
          if (entry.key == 'prefs' || entry.key == 'raw') continue;
          if (scan(entry.value, depth + 1)) return true;
        }
      }
      return false;
    }

    return scan(state, 0) || scan(appState, 0);
  }

  static bool containsWebEmbedNode(DeepNodeDefinition node) {
    if (node.type == 'WebEmbed') return true;
    for (final child in node.children) {
      if (containsWebEmbedNode(child)) return true;
    }
    if (node.thenChild != null && containsWebEmbedNode(node.thenChild!)) return true;
    if (node.elseChild != null && containsWebEmbedNode(node.elseChild!)) return true;
    for (final c in node.cases.values) {
      if (containsWebEmbedNode(c)) return true;
    }
    if (node.defaultCase != null && containsWebEmbedNode(node.defaultCase!)) return true;
    if (node.itemTemplate != null && containsWebEmbedNode(node.itemTemplate!)) return true;
    if (node.mobileFallback != null && containsWebEmbedNode(node.mobileFallback!)) return true;
    return false;
  }

  static bool actionsHandleErrorsSelf(List<Map<String, dynamic>> actions) {
    for (final act in actions) {
      if ('${act['errorTo'] ?? ''}'.trim().isNotEmpty) return true;
      if (act['onError'] is List && (act['onError'] as List).isNotEmpty) return true;
      if (act['actions'] is List) {
        final sub = (act['actions'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        if (actionsHandleErrorsSelf(sub)) return true;
      }
    }
    return false;
  }

  static bool _pipelineUsesExternalSource(DeepAppPackage pkg, String pipelineName) {
    final steps = pkg.pipelines[pipelineName];
    if (steps == null || steps.isEmpty) return true;
    for (final step in steps) {
      final op = '${step['op'] ?? ''}'.trim();
      if (op == 'http' ||
          op == 'federate' ||
          op == 'callProvider' ||
          op == 'callHikerRule' ||
          op == 'callRole' ||
          op == 'callFunction' ||
          op == 'optionalScript') {
        return true;
      }
      if (op == 'hostQuery') {
        final target = '${step['target'] ?? ''}'.trim();
        if (!_localOnlyHostTargets.contains(target)) return true;
      }
    }
    return false;
  }

  static bool actionsUseExternalData(DeepAppPackage pkg, List<Map<String, dynamic>> actions) {
    for (final act in actions) {
      final type = '${act['type'] ?? ''}'.trim();
      if (_nonExternalActionTypes.contains(type)) continue;
      if (type == 'parallel' && act['actions'] is List) {
        final sub = (act['actions'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        if (actionsUseExternalData(pkg, sub)) return true;
        continue;
      }
      if (type == 'fetchPipeline' || type == 'submitForm' || type == 'pollPipeline') {
        final pipeName = '${act['pipeline'] ?? ''}'.trim();
        if (pipeName.isNotEmpty && _pipelineUsesExternalSource(pkg, pipeName)) return true;
        continue;
      }
      if (type.isNotEmpty) return true;
    }
    return false;
  }

  static bool shouldShowEmptyPortalPill({
    required DeepAppPackage pkg,
    required DeepPageDefinition pageDef,
    required Map<String, dynamic> state,
    Map<String, dynamic> appState = const {},
    required bool loading,
    String? effectiveError,
  }) {
    if (loading || effectiveError != null) return false;
    if (pkg.id.startsWith('toolkit-')) return false;
    if (pageDef.onLoad.isEmpty) return false;
    if (containsWebEmbedNode(pageDef.root)) return false;
    if (!actionsUseExternalData(pkg, pageDef.onLoad)) return false;
    if (actionsHandleErrorsSelf(pageDef.onLoad)) return false;
    return !hasLoadedListContent(state, appState);
  }

  static String formatPortalPillMessage(String? effectiveError) {
    if (effectiveError == null || effectiveError.trim().isEmpty) {
      return '暂无列表数据，请检查网络或切换来源后重试';
    }
    final err = effectiveError.trim();
    if (err.contains('未找到数据管道')) {
      return '规则包缺少数据管道，请重新导入完整规则包（$err）';
    }
    if (err.startsWith('ALL_SOURCES_FAILED:')) {
      final detail = err.substring('ALL_SOURCES_FAILED:'.length).trim();
      return detail.isNotEmpty ? '全部数据源请求失败：$detail' : '全部数据源请求失败，请检查网络或切换来源';
    }
    return '加载异常: $err';
  }
}

class DslPortalStatusPill extends StatelessWidget {
  final String? effectiveError;
  final VoidCallback onRetry;
  final double bottom;
  final double right;

  const DslPortalStatusPill({
    super.key,
    required this.effectiveError,
    required this.onRetry,
    this.bottom = 58,
    this.right = 20,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      right: right,
      bottom: bottom,
      child: Material(
        color: Colors.transparent,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: DeepUiTokens.of(context).surfaceElevated,
            borderRadius: BorderRadius.circular(DeepUiTokens.of(context).radiusCard),
            border: Border.all(color: DeepUiTokens.of(context).borderSubtle),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.info_outline_rounded, size: 18, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  DslPortalStatusHelper.formatPortalPillMessage(effectiveError),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
              const SizedBox(width: 10),
              TextButton(onPressed: onRetry, child: const Text('重试')),
            ],
          ),
        ),
      ),
    );
  }
}
