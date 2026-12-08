import '../rules/authoring/rule_content.dart';
import 'ui_asset_data.dart';

class UiAssetProviders {
  static const _forbidden = {
    '__proto__',
    'prototype',
    'constructor',
    r'$ref',
    'script',
    'javascript',
    'render',
    'entryHtml'
  };
  static void _check(dynamic value, [int depth = 0]) {
    if (value is Map &&
        (value['type'] == 'runFunction' || value['op'] == 'optionalScript')) {
      UiAssetData.fail('ASSET_EXECUTABLE_REJECTED', '不能导出执行函数或脚本');
    }
    if (depth > 48) UiAssetData.fail('ASSET_DEPTH_LIMIT', '导出数据过深');
    if (value is Map) {
      for (final e in value.entries) {
        if (_forbidden.contains(e.key)) {
          UiAssetData.fail('ASSET_EXECUTABLE_REJECTED', '仅支持声明式模板：${e.key}');
        }
        _check(e.value, depth + 1);
      }
    } else if (value is List) {
      for (final v in value) {
        _check(v, depth + 1);
      }
    }
  }

  static ({
    List<Map<String, dynamic>> assets,
    List<Map<String, dynamic>> diagnostics
  }) collect(
      List<Map<String, dynamic>> packages, List<Map<String, dynamic>> base) {
    final assets = <Map<String, dynamic>>[],
        diagnostics = <Map<String, dynamic>>[];
    final builtin = {for (final a in base) a['id']: a};
    final sorted = [...packages]
      ..sort((a, b) => '${a['app']?['id']}'.compareTo('${b['app']?['id']}'));
    for (final pkg in sorted) {
      final provider = '${pkg['app']?['id'] ?? ''}',
          raw = pkg['contributes']?['uiAssets'];
      if (pkg['enabled'] == false || raw == null) continue;
      void fail(String code, String message, [dynamic id]) =>
          diagnostics.length >= 64
              ? null
              : diagnostics.add({
                  'providerId': provider.length > 128
                      ? provider.substring(0, 128)
                      : provider,
                  'assetId': id is String
                      ? (id.length > 96 ? id.substring(0, 96) : id)
                      : null,
                  'code': code,
                  'message':
                      message.length > 200 ? message.substring(0, 200) : message
                });
      if (!RegExp(r'^[a-zA-Z0-9_.-]{1,128}$').hasMatch(provider) ||
          raw is! List) {
        fail('INVALID_ASSET_MANIFEST', '提供方身份或导出列表不合法');
        continue;
      }
      if (raw.length > 64 || UiAssetData.bytes(raw) > 262144) {
        fail('ASSET_PROVIDER_LIMIT', '提供方最多 64 项 / 256 KiB');
        continue;
      }
      final entries = <String, Map<String, dynamic>>{}, invalid = <String>{};
      for (final item in raw) {
        final id = item is Map ? item['id'] : null;
        if (id is! String ||
            !RegExp(r'^[a-zA-Z0-9_.-]{1,96}$').hasMatch(id) ||
            entries.containsKey(id)) {
          invalid.add('$id');
          fail('ASSET_ID_CONFLICT', '局部资产 ID 无效或重复', id);
          continue;
        }
        entries[id] = Map<String, dynamic>.from(item as Map);
      }
      Map<String, dynamic> expand(
          String id, List<String> stack, List<int> count) {
        if (invalid.contains(id)) {
          UiAssetData.fail('ASSET_ID_CONFLICT', '局部 ID 冲突');
        }
        if (stack.contains(id)) {
          UiAssetData.fail('ASSET_DEPENDENCY_CYCLE', '组合依赖循环');
        }
        if (stack.length >= 16) {
          UiAssetData.fail('ASSET_DEPTH_LIMIT', '依赖深度超过 16');
        }
        final entry = entries[id];
        if (entry == null) {
          UiAssetData.fail('ASSET_DEPENDENCY_MISSING', '缺少组合依赖：$id');
        }
        if (!['block', 'composite'].contains(entry['kind']) ||
            entry['title'] is! String ||
            entry['template'] is! Map) {
          UiAssetData.fail(
              'INVALID_ASSET_MANIFEST', '资产需要 kind/title/template');
        }
        if (UiAssetData.bytes(entry) > 65536) {
          UiAssetData.fail('ASSET_TOO_LARGE', '资产超过 64 KiB');
        }
        _check(entry);
        for (final dep in entry['dependsOn'] as List? ?? []) {
          expand('$dep', [...stack, id], count);
        }
        Map<String, dynamic> node(dynamic rawNode) {
          if (++count[0] > 512) {
            UiAssetData.fail('ASSET_NODE_LIMIT', '展开节点超过 512');
          }
          if (rawNode is! Map) {
            UiAssetData.fail('INVALID_ASSET_MANIFEST', '节点必须为对象');
          }
          if (rawNode['type'] == 'AssetRef') {
            return expand('${rawNode['asset']}', [...stack, id], count);
          }
          if (!builtin.containsKey('component:${rawNode['type']}') ||
              [
                'BlockRef',
                'WebEmbed',
                'VideoSurface',
                'AudioSurface',
                'WebSurface'
              ].contains(rawNode['type'])) {
            UiAssetData.fail(
                'ASSET_RENDERER_UNSUPPORTED', '需要受支持宿主渲染器：${rawNode['type']}');
          }
          final out = UiAssetData.copy(rawNode);
          for (final key in ['onClick', 'onChange', 'onSubmit', 'onSearch']) {
            if ((out[key] as List? ?? [])
                .any((a) => a['type'] == 'runFunction')) {
              UiAssetData.fail('ASSET_EXECUTABLE_REJECTED', '不能导出执行函数动作');
            }
          }
          if (out['children'] != null) {
            out['children'] = (out['children'] as List).map(node).toList();
          }
          if (out['itemTemplate'] != null) {
            out['itemTemplate'] = node(out['itemTemplate']);
          }
          return out;
        }

        return node(entry['template']);
      }

      for (final e in entries.entries) {
        try {
          if (assets.length >= 512) {
            UiAssetData.fail('ASSET_CATALOG_LIMIT', '有效贡献最多 512 项');
          }
          final entry = e.value, template = expand(e.key, [], [0]);
          final kind = entry['kind'] == 'composite' ? 'component' : 'block';
          final types = <String>{};
          final dependencies = <String, Map<String, dynamic>>{};
          void inspect(Map n) {
            types.add('${n['type']}');
            for (final key in ['onClick', 'onChange', 'onSubmit', 'onSearch']) {
              for (final a in n[key] as List? ?? []) {
                if (a['page'] != null) {
                  dependencies['page:${a['page']}'] = {
                    'kind': 'page',
                    'key': a['page']
                  };
                }
                if (a['pipeline'] != null) {
                  dependencies['pipeline:${a['pipeline']}'] = {
                    'kind': 'pipeline',
                    'key': a['pipeline']
                  };
                }
              }
            }
            for (final child in n['children'] as List? ?? []) {
              inspect(child as Map);
            }
            if (n['itemTemplate'] is Map) inspect(n['itemTemplate'] as Map);
          }

          inspect(template);
          final out = <String, dynamic>{
            'aliases': [e.key, ...entry['aliases'] as List? ?? []],
            'tags': entry['tags'] ?? ['场景'],
            'description': entry['description'] ?? '提供方声明的组合模板',
            'scope': 'dsl',
            'source': {
              'kind': 'provider',
              'providerId': provider,
              'version': '${pkg['app']['version'] ?? '0'}',
              'localId': e.key
            },
            'parameters': entry['parameters'] ??
                {
                  'type': 'object',
                  'properties': {},
                  'additionalProperties': false
                },
            'schemaCoverage':
                entry['parameters'] != null ? 'partial' : 'unrecorded',
            'variants': [],
            'dataSlots': [],
            'actions': [],
            'dependencies': dependencies.values.toList(),
            'dslVersions': ['v1', 'v2'],
            'evidence': [],
            'support': {
              for (final p in ['web', 'electron', 'flutter-windows', 'android'])
                p: {
                  'implementation': types.every((t) =>
                          builtin['component:$t']?['support'][p]
                              ['implementation'] ==
                          'native')
                      ? 'native'
                      : types.any((t) =>
                              builtin['component:$t']?['support'][p]
                                  ['implementation'] ==
                              'unsupported')
                          ? 'unsupported'
                          : 'unknown',
                  'fallback': null,
                  'availability': 'ready',
                  'interaction': {
                    'pointer': 'unverified',
                    'keyboard': 'unverified',
                    'remote': 'unverified'
                  },
                  'verification': 'unverified'
                }
            },
            'preview': {
              'mode': 'runtime',
              'node': template,
              'state': entry['sampleState'] ?? {}
            },
            'id': 'provider:$provider:$kind:${e.key}',
            'kind': kind,
            'title': entry['title'],
            'examples': {
              'v1': {'node': template, 'context': 'dsl-node'},
              'v2': {'node': UiAssetData.copy(template), 'context': 'dsl-node'}
            }
          };
          final asset = {...out, 'assetRevision': UiAssetData.digest(out)};
          if (UiAssetData.bytes(asset) > 65536) {
            UiAssetData.fail('ASSET_TOO_LARGE', '展开后的资产超过 64 KiB');
          }
          assets.add(asset);
        } on AuthoringFailure catch (failure) {
          fail(failure.code, failure.message, e.key);
        } catch (_) {
          fail('INVALID_ASSET_MANIFEST', '资产声明格式不合法', e.key);
        }
      }
    }
    return (assets: assets, diagnostics: diagnostics);
  }
}
