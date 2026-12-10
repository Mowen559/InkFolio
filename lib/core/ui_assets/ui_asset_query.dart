import 'dart:convert';
import '../rules/authoring/rule_content.dart';
import 'ui_asset_data.dart';
import 'ui_asset_catalog.dart';

class UiAssetQuery {
  static Map<String, dynamic> run(
      UiAssetCatalog catalog, Map<String, dynamic> args) {
    final id = args['assetId'],
        kind = args['assetKind'],
        dsl = args['dslVersion'],
        platform = args['platform'],
        input = args['inputMode'];
    final query = args['query'] ?? '',
        limit = args['limit'] ?? 20,
        verified = args['verifiedOnly'] ?? false;
    void invalid(String text) => UiAssetData.fail('INVALID_ARGS', text);
    if (query is! String ||
        query.length > 200 ||
        limit is! int ||
        limit < 1 ||
        limit > 50 ||
        verified is! bool) invalid('query 最多200字；limit 1–50；verifiedOnly 为布尔值');
    if (kind != null &&
        !['component', 'block', 'icon', 'recipe'].contains(kind)) {
      invalid('未知资产类型');
    }
    if (dsl != null && !['v1', 'v2', 'v3'].contains(dsl)) {
      UiAssetData.fail('ASSET_VERSION_UNSUPPORTED', '仅支持 v1/v2/v3');
    }
    if (platform != null &&
        !['web', 'electron', 'flutter-windows', 'android'].contains(platform)) {
      invalid('未知平台');
    }
    if (input != null && !['pointer', 'keyboard', 'remote'].contains(input)) {
      invalid('未知输入方式');
    }
    if (verified == true && (platform == null || input == null)) {
      invalid('只看已验证需要指定平台和输入方式');
    }
    if (id != null) {
      if (id is! String ||
          args['cursor'] != null ||
          kind != null ||
          query != '') invalid('精确 ID 查询不能混用分页或搜索');
      final found = catalog.assets.where((a) => a['id'] == id).toList();
      if (found.isEmpty) UiAssetData.fail('ASSET_NOT_FOUND', '未找到资产：$id');
      final asset = found.first;
      if (dsl != null &&
          (!(asset['dslVersions'] as List).contains(dsl) ||
              (asset['examples'] as Map)[dsl] == null)) {
        UiAssetData.fail('ASSET_VERSION_UNSUPPORTED', '该资产没有所选版本的已登记示例');
      }
      final result = {
        'contract': 'ui-assets-v1',
        'rendererInventoryRevision': 'source-inventory-v1',
        'catalogVersion': catalog.version,
        'asset': UiAssetData.copy(asset),
        'diagnostics': catalog.diagnostics
      };
      if (UiAssetData.bytes(result) > 65536) {
        UiAssetData.fail('ASSET_TOO_LARGE', '详情超过 64 KiB',
            {'id': asset['id'], 'assetRevision': asset['assetRevision']});
      }
      return result;
    }
    final filter = {
      'query': query,
      'assetKind': kind,
      'dslVersion': dsl,
      'platform': platform,
      'inputMode': input,
      'verifiedOnly': verified
    };
    final filterHash = UiAssetData.digest(filter);
    var start = 0;
    if (args['cursor'] != null) {
      try {
        final cursor = args['cursor'];
        if (cursor is! String || cursor.length > 1024) {
          throw const FormatException();
        }
        final data = jsonDecode(cursor) as Map;
        if (data['version'] != catalog.version ||
            data['filter'] != filterHash) {
          UiAssetData.fail('ASSET_CURSOR_STALE', '目录或筛选已变化，请重新读取');
        }
        if (data['offset'] is! int ||
            data['offset'] < 0 ||
            data['offset'] > catalog.assets.length ||
            data['check'] !=
                UiAssetData.digest(
                    [data['version'], data['filter'], data['offset']])) {
          throw const FormatException();
        }
        start = data['offset'] as int;
      } on AuthoringFailure {
        rethrow;
      } catch (_) {
        UiAssetData.fail('ASSET_CURSOR_INVALID', '游标无效');
      }
    }
    final q = '$query'.toLowerCase();
    final matches = catalog.assets.where((a) {
      if (kind != null && a['kind'] != kind) return false;
      if (dsl != null && !(a['dslVersions'] as List).contains(dsl)) {
        return false;
      }
      if (q.isNotEmpty &&
          ![
            a['id'],
            a['title'],
            a['description'],
            ...(a['aliases'] as List),
            ...(a['tags'] as List)
          ].join(' ').toLowerCase().contains(q)) return false;
      if (platform != null &&
          (a['support'][platform]?['implementation'] == 'unsupported' ||
              (input != null &&
                  a['support'][platform]?['interaction']?[input] ==
                      'unsupported'))) {
        return false;
      }
      if (verified == true &&
          !(a['evidence'] as List).any((e) =>
              e['status'] == 'passed' &&
              e['assetRevision'] == a['assetRevision'] &&
              e['platform'] == platform &&
              e['inputMode'] == input)) return false;
      return true;
    }).toList();
    if (start > matches.length) {
      UiAssetData.fail('ASSET_CURSOR_INVALID', '游标超出结果');
    }
    var end = (start + (limit as int)).clamp(start, matches.length);
    Map<String, dynamic> output() {
      final summaries = matches.sublist(start, end).map((a) {
        final out = {...a};
        for (final key in [
          'examples',
          'parameters',
          'preview',
          'recipe',
          'mapping'
        ]) {
          out.remove(key);
        }
        return out;
      }).toList();
      final data = {
        'version': catalog.version,
        'filter': filterHash,
        'offset': end
      };
      return {
        'contract': 'ui-assets-v1',
        'rendererInventoryRevision': 'source-inventory-v1',
        'catalogVersion': catalog.version,
        'summaries': summaries,
        'total': matches.length,
        'nextCursor': end < matches.length
            ? RuleContent.canonical({
                ...data,
                'check': UiAssetData.digest(
                    [data['version'], data['filter'], data['offset']])
              })
            : null,
        'diagnostics': catalog.diagnostics,
        'truncated': end < (start + limit).clamp(start, matches.length)
      };
    }

    var result = output();
    while (UiAssetData.bytes(result) > 65536 && end > start) {
      end--;
      result = output();
    }
    if (UiAssetData.bytes(result) > 65536 ||
        (end == start && start < matches.length)) {
      UiAssetData.fail('ASSET_TOO_LARGE', '目录摘要超过 64 KiB');
    }
    return result;
  }
}
