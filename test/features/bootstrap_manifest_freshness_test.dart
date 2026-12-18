import 'dart:convert';

import 'package:deepcloud_mobile/core/bootstrap/data_bootstrap_manifest_client.dart';
import 'package:deepcloud_mobile/core/bootstrap/data_bootstrap_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _BootstrapMirrorAdapter implements HttpClientAdapter {
  _BootstrapMirrorAdapter(
      {this.failPrimary = false, this.mirrorHasFullCatalog = false});

  final bool failPrimary;
  final bool mirrorHasFullCatalog;
  final requestedHosts = <String>[];
  static const _currentIds = [
    'env-python-win-embed',
    'env-node-win-x64',
    'env-node-android',
    'env-java-tvbox-managed',
    'env-magnet-torrest-win',
    'env-pip-tuna-mirror',
    'env-bt-trackers-best',
  ];
  static const _staleIds = ['env-pip-tuna-mirror', 'env-bt-trackers-best'];

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<List<int>>? requestStream, Future<void>? cancel) async {
    final host = options.uri.host;
    final path = options.uri.path;
    requestedHosts.add(host);
    final isPrimary = host == 'raw.githubusercontent.com';
    if (isPrimary && failPrimary) {
      return ResponseBody.fromString('unavailable', 503);
    }
    if (isPrimary) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }

    if (path.endsWith('/bootstrap/manifest.json')) {
      return ResponseBody.fromString(
          jsonEncode({
            'title': '测试规则仓',
            'sections': [
              {
                'id': 'runtime_env',
                'title': '运行环境',
                'manifestPath': 'runtime/dependencies.json',
                'order': 1
              },
            ],
          }),
          200);
    }
    if (path.endsWith('/bootstrap/runtime/dependencies.json')) {
      if (host == 'testingcf.jsdelivr.net') {
        return _items(_staleIds);
      }
      if (isPrimary || (mirrorHasFullCatalog && host == 'ghproxy.net')) {
        return _items(_currentIds);
      }
      return ResponseBody.fromString('not found', 404);
    }
    return ResponseBody.fromString('not found', 404);
  }

  ResponseBody _items(List<String> ids) => ResponseBody.fromString(
        jsonEncode({
          'items': [
            for (final id in ids)
              {
                'id': id,
                'title': id,
                'platforms': [
                  id == 'env-node-android' ? 'android-arm64' : 'windows-x64'
                ],
              },
          ],
        }),
        200,
      );

  @override
  void close({bool force = false}) {}
}

void main() {
  test('加载 Windows 初始化项时，旧 CDN 子集不能覆盖仓库当前清单', () async {
    final adapter = _BootstrapMirrorAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final bundle = await DataBootstrapManifestClient.fetchCatalog(
      repoUrlOverride:
          'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules-index.json',
      dio: dio,
      platformOverride: 'windows-x64',
    );

    expect(
      bundle.itemsByDomain[BootstrapDomain.runtimeEnv]
          ?.map((item) => item.id)
          .toSet(),
      {
        'env-python-win-embed',
        'env-node-win-x64',
        'env-java-tvbox-managed',
        'env-magnet-torrest-win',
        'env-pip-tuna-mirror',
        'env-bt-trackers-best',
      },
    );
    expect(adapter.requestedHosts, isNot(contains('testingcf.jsdelivr.net')));
  });

  test('仓库原始源不可用时仍可回退到完整镜像清单', () async {
    final adapter =
        _BootstrapMirrorAdapter(failPrimary: true, mirrorHasFullCatalog: true);
    final dio = Dio()..httpClientAdapter = adapter;
    final bundle = await DataBootstrapManifestClient.fetchCatalog(
      repoUrlOverride:
          'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules-index.json',
      dio: dio,
      platformOverride: 'windows-x64',
    );

    expect(bundle.itemsByDomain[BootstrapDomain.runtimeEnv], hasLength(6));
    expect(adapter.requestedHosts, contains('ghproxy.net'));
    expect(adapter.requestedHosts, isNot(contains('testingcf.jsdelivr.net')));
  });
}
