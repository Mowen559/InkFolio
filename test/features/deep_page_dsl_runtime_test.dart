import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_expression_and_extractors.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_lan_preview_handler.dart';
import 'package:deepcloud_mobile/core/market/import/rule_command_classifier.dart';
import 'package:deepcloud_mobile/core/market/import/rule_text_resolver.dart';
import 'package:deepcloud_mobile/core/sync/lan_sync_service.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';

void main() {
  test('DeepAppPackage 模板展开、桌面专属页过滤、高阶组件降级与分享口令解码', () {
    final raw = <String, dynamic>{
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'flutter-demo', 'name': '移动端演示', 'version': 1, 'entryPage': 'home'},
      'extendsData': {
        'template': 'maccms-json-v10',
        'params': {'baseUrl': 'https://api.example.org/vod'},
      },
      'components': {
        'glassCard': {
          'name': '自定义积木卡',
          'defaultProps': {'tag': '4K'},
          'root': {
            'id': 'c_box',
            'type': 'Box',
            'children': [
              {'id': 'c_badge', 'type': 'Badge', 'props': {'text': r'${props.tag}'}},
            ],
          },
        },
      },
      'pages': {
        'home': {
          'title': '首页',
          'targets': ['desktop', 'mobile'],
          'root': {
            'id': 'root',
            'type': 'Page',
            'children': [
              {'id': 'table1', 'type': 'ProDataTable', 'bind': r'${state.items}'},
              {'id': 'custom1', 'type': 'custom:glassCard', 'props': {'tag': 'IMAX'}},
            ],
          },
        },
        'pcBench': {
          'title': '仅桌面对比台',
          'targets': ['desktop'],
          'root': {'id': 'pc_root', 'type': 'Page'},
        },
      },
    };

    final pkg = DeepAppPackage.fromJson(raw);
    expect(pkg.pipelines.containsKey('fetchHome'), isTrue);
    expect(pkg.mobilePages.containsKey('home'), isTrue);
    expect(pkg.mobilePages.containsKey('pcBench'), isFalse);

    final resolvedTree = pkg.resolveMobileNode(pkg.pages['home']!.root);
    expect(resolvedTree.children[0].type, 'DataList');
    expect(resolvedTree.children[0].variant, 'compact');
    expect(resolvedTree.children[1].type, 'Box');
    expect(resolvedTree.children[1].children.first.props['text'], 'IMAX');

    final compressed = ZLibCodec(raw: true).encode(utf8.encode(jsonEncode(raw)));
    final cmd = 'dcapp1:${base64Url.encode(compressed).replaceAll('=', '')}';
    expect(RuleCommandClassifier.isRuleCommand(cmd), isTrue);
    expect(RuleCommandClassifier.getRuleKindBadge(cmd), '新一代微应用');

    final decodedPkg = DeepAppPackage.decodeShareCommand(cmd);
    expect(decodedPkg.id, 'flutter-demo');
  });

  test('Worker Isolate 纯 Dart 管道执行：HTML 懒加载回退、AES 解密与选集切分', () async {
    final plain = jsonEncode({
      'data': {
        'vod_id': 9,
        'vod_name': '星河纪元',
        'vod_play_from': r'极速线$$$备用线',
        'vod_play_url': r'第1集$https://a/1.m3u8#第2集$https://a/2.m3u8$$$第1集$https://b/1.m3u8',
      },
    });
    final cipherText = DslExpressionAndExtractors.runCryptoStep(plain, {
      'op': 'aesEncrypt',
      'mode': 'CBC',
      'key': '1234567890abcdef',
      'iv': 'abcdef1234567890',
    }) as String;

    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'iso-test', 'name': 'Isolate测试', 'version': 1, 'entryPage': 'home'},
      'pipelines': {
        'detailPipe': {
          'steps': [
            {'op': 'http', 'url': 'https://api.example.org/detail'},
            {'op': 'aesDecrypt', 'mode': 'CBC', 'key': '1234567890abcdef', 'iv': 'abcdef1234567890'},
            {
              'op': 'jsonExtract',
              'single': true,
              'root': r'$.data',
              'fields': {
                'title': 'vod_name',
                'playFrom': 'vod_play_from',
                'playUrl': 'vod_play_url',
              },
            },
            {'op': 'parsePlaylists'},
          ],
        },
      },
      'pages': {
        'home': {'title': '首页', 'root': {'id': 'r', 'type': 'Page'}},
      },
    });

    final executor = DslIsolateExecutor();
    final outcome = await executor.execute(
      pkg,
      'detailPipe',
      const {},
      customHttpAdapter: (_) async => (status: 200, body: cipherText, finalUrl: 'https://api.example.org/detail'),
    );

    final map = outcome.data as Map<String, dynamic>;
    expect(map['title'], '星河纪元');
    expect((map['playlists'] as List).length, 2);
  });

  testWidgets('Sliver DeepPageRenderer 原生渲染与多级筛选联动交互', (tester) async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'widget-dsl', 'name': '原生渲染测试', 'version': 1, 'entryPage': 'home'},
      'pipelines': {
        'loadList': {
          'steps': [
            {'op': 'http', 'url': r'https://api.example.org/list?cat=${state.cat}'},
            {
              'op': 'jsonExtract',
              'root': r'$.items[*]',
              'fields': {'id': 'id', 'title': 'title'},
            },
          ],
        },
      },
      'pages': {
        'home': {
          'title': '精选大厅',
          'state': {'cat': 'movie', 'items': []},
          'root': {
            'id': 'page_root',
            'type': 'Page',
            'children': [
              {
                'id': 'f_bar',
                'type': 'FilterBar',
                'props': {
                  'activeValue': r'${state.cat}',
                  'options': [
                    {'label': '电影', 'value': 'movie'},
                    {'label': '动漫', 'value': 'anime'},
                  ],
                },
              },
              {
                'id': 'd_list',
                'type': 'DataList',
                'variant': 'ranked',
                'bind': r'${state.items}',
              },
            ],
          },
        },
      },
    });

    String? clickedCat;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeepPageRenderer(
            pkg: pkg,
            root: pkg.pages['home']!.root,
            state: const {
              'cat': 'movie',
              'items': [
                {'id': '1', 'title': '深海旅人', 'rating': '9.4'},
              ],
            },
            onTriggerActions: (_, {item, index, event}) {
              clickedCat = event?['value']?.toString();
            },
          ),
        ),
      ),
    );

    expect(find.text('深海旅人'), findsOneWidget);
    await tester.tap(find.text('动漫'));
    await tester.pump();
    expect(clickedCat, 'anime');
  });

  test('LanSyncService 接收 Electron 工作台 dsl_preview 热推并更新隔离预览会话', () async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    final lan = LanSyncService.instance;
    final addr = await lan.startServer(preferredPort: 0, enableUdpDiscovery: false);
    expect(addr, isNotNull);

    try {
      final client = HttpClient();
      final req = await client.postUrl(Uri.parse('http://127.0.0.1:${lan.port}/api/lan/dsl-preview'));
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode({
        'protocol': 'DEEPCLOUD_LAN_V1',
        'type': 'dsl_preview',
        'packageHash': 'abcd1234ef567890',
        'senderName': 'Electron Studio Test',
        'package': {
          'kind': 'DeepApp',
          'schemaVersion': '1.0',
          'app': {'id': 'hot-push-mobile', 'name': '热推手机测试', 'version': 1, 'entryPage': 'home'},
          'pages': {
            'home': {'title': '热推页', 'root': {'id': 'r', 'type': 'Page'}},
          },
        },
      })));
      final resp = await req.close();
      expect(resp.statusCode, 200);

      final session = DslLanPreviewHandler.latestSession.value;
      expect(session, isNotNull);
      expect(session!.package.id, 'hot-push-mobile');
      expect(session.packageHash, 'abcd1234ef567890');
      client.close(force: true);
    } finally {
      HttpOverrides.global = prevOverrides;
      await lan.stopServer();
    }
  });

  test('parsePlaylists 自动置顶 M3U8 直连线路并支持 onlyDirectStream 剔除网页分享壳', () {
    final raw = <String, dynamic>{
      'playFrom': r'liangzi$$$lzm3u8',
      'playUrl': r'第01集$https://example.org/share/abc$$$第01集$https://cdn.example.org/v/index.m3u8',
    };
    final prioritized = DslExpressionAndExtractors.runParsePlaylists(raw, const {});
    final list1 = prioritized['playlists'] as List;
    expect(list1.length, 2);
    expect((list1.first as Map)['sourceName'], 'lzm3u8');

    final purified = DslExpressionAndExtractors.runParsePlaylists(raw, const {'onlyDirectStream': true});
    final list2 = purified['playlists'] as List;
    expect(list2.length, 1);
    expect((list2.first as Map)['sourceName'], 'lzm3u8');
  });

  test('标准规则导入器兼容 DeepApp JSON 与 dcapp1 口令直导', () async {
    final jsonText = jsonEncode({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'ysc-vod-matrix', 'name': '影视仓多源直连矩阵', 'version': 1, 'entryPage': 'home'},
      'pages': {
        'home': {'title': '首页', 'root': {'id': 'r', 'type': 'Page'}},
      },
    });
    final rulesFromJson = await RuleTextResolver.resolveRulesFromText(jsonText);
    expect(rulesFromJson.length, 1);
    expect(rulesFromJson.first.type, 'deep_app');
    expect(rulesFromJson.first.title, '影视仓多源直连矩阵');

    final b64Json = 'dcapp1j:${base64Url.encode(utf8.encode(jsonText)).replaceAll('=', '')}';
    final rulesFromCmd = await RuleTextResolver.resolveRulesFromText(b64Json);
    expect(rulesFromCmd.length, 1);
    expect(rulesFromCmd.first.id, 'deepapp_ysc-vod-matrix');
  });

  testWidgets('TV 模式遥控器 D-Pad 左右切焦点片单与确认键触发点击无焦点死锁', (tester) async {
    DeviceProfile.overrideMode = FormFactorOverride.tv;
    addTearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);

    Map<String, dynamic>? clickedItem;
    String? selectedCat;
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'tv-dpad-test', 'name': 'TV寻焦测试', 'version': 1, 'entryPage': 'home'},
      'pages': {
        'home': {
          'title': 'TV首页',
          'root': {
            'id': 'tv_root',
            'type': 'Page',
            'children': [
              {
                'id': 'tv_cats',
                'type': 'FilterBar',
                'props': {
                  'activeValue': '',
                  'options': [
                    {'label': '最新更新', 'value': ''},
                    {'label': '连续剧', 'value': '2'},
                  ],
                },
                'onChange': [
                  {'type': 'setState', 'patch': {'category': r'${event.value}'}}
                ],
              },
              {
                'id': 'tv_hero',
                'type': 'HeroBanner',
                'bind': r'${state.items}',
                'onClick': [
                  {'type': 'navigate', 'page': 'home'}
                ],
              },
              {
                'id': 'tv_search',
                'type': 'SearchBar',
                'props': {'placeholder': 'TV搜索'},
              },
            ],
          },
        },
      },
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeepPageRenderer(
            pkg: pkg,
            root: pkg.pages['home']!.root,
            immersiveTopBleed: true,
            state: const {
              'items': [
                {'id': '1', 'title': '第一部大片', 'cover': ''},
                {'id': '2', 'title': '第二部大片', 'cover': ''},
              ],
            },
            onTriggerActions: (_, {item, index, event}) {
              if (event != null && event.containsKey('value')) {
                selectedCat = event['value']?.toString();
              } else {
                clickedItem = item;
              }
            },
          ),
        ),
      ),
    );
    await tester.pump();

    // 初始在 Hero 第 0 张按左键直接跳入左侧分类栏，按下键移到「连续剧」并确认触发切类
    expect(find.text('第二部大片'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(selectedCat, '2');

    // 从左侧分类栏按右键回到 Hero 主舞台，再按右键切到第 2 部大片并确认点击
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('第二部大片'), findsNWidgets(2));

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(clickedItem?['id'], '2');
  });

  test('原生多域名故障顺延补偿 + federate 多源并发聚合搜索去重与直连流静默合一', () async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'fed-cinema', 'name': '无感聚合测试', 'version': 1, 'entryPage': 'home'},
      'pipelines': {
        'search': {
          'steps': [
            {
              'op': 'federate',
              'mode': 'search',
              'keyword': r'${params.keyword}',
              'requirePlayable': true,
              'sources': [
                {
                  'id': 'pool_a',
                  'urls': [
                    r'https://dead-mirror-a.example/api?wd=${params.keyword}',
                    r'https://healthy-mirror-a.example/api?wd=${params.keyword}',
                  ],
                },
                {
                  'id': 'pool_b',
                  'urls': [
                    r'https://shielded-b.example/api?wd=${params.keyword}',
                    r'https://healthy-mirror-b.example/api?wd=${params.keyword}',
                  ],
                },
              ],
              'extract': {
                'root': r'$.list[*]',
                'fields': {
                  'id': 'vod_id',
                  'title': 'vod_name | trim',
                  'cover': 'vod_pic',
                  'rating': 'vod_score | toNumber',
                  'playFrom': 'vod_play_from',
                  'playUrl': 'vod_play_url',
                },
              },
            },
          ],
        },
      },
      'pages': {
        'home': {
          'title': '首页',
          'root': {'id': 'r', 'type': 'Page'},
        },
      },
    });

    final executor = DslIsolateExecutor();
    final out = await executor.execute(
      pkg,
      'search',
      {'params': {'keyword': '恋爱兄妹'}, 'state': const {}},
      customHttpAdapter: (req) async {
        final u = req['url']?.toString() ?? '';
        if (u.contains('dead-mirror-a')) {
          return (status: 502, body: 'Bad Gateway', finalUrl: u);
        }
        if (u.contains('shielded-b')) {
          return (status: 200, body: '<!DOCTYPE html><html>Cloudflare</html>', finalUrl: u);
        }
        if (u.contains('healthy-mirror-a')) {
          return (
            status: 200,
            body: jsonEncode({
              'list': [
                {
                  'vod_id': 101,
                  'vod_name': '恋爱兄妹2',
                  'vod_pic': 'https://img.example/cover.jpg',
                  'vod_score': '8.4',
                  'vod_play_from': r'share$$$am3u8',
                  'vod_play_url': r'第01集$https://share.example/1$$$第01集$https://cdn-a.example/ep1.m3u8#第02集$https://cdn-a.example/ep2.m3u8',
                },
              ],
            }),
            finalUrl: u,
          );
        }
        return (
          status: 200,
          body: jsonEncode({
            'list': [
              {
                'vod_id': 998,
                'vod_name': '恋爱兄妹 2',
                'vod_pic': '',
                'vod_score': '9.1',
                'vod_play_from': 'bm3u8',
                'vod_play_url': r'第1集$https://cdn-b.example/ep1.m3u8',
              },
            ],
          }),
          finalUrl: u,
        );
      },
    );

    final results = (out.data as List).cast<Map<String, dynamic>>();
    // 同名剧集（含空格差异）自动去重合并为 1 条，且评分取最高值 9.1
    expect(results.length, 1);
    expect(results.first['title'], '恋爱兄妹2');
    expect(results.first['rating'], 9.1);

    // 选集自动过滤网页分享壳并静默合一为单一无源名列表，第 1 集同时挂载 A/B 双源 M3U8 直连候选池
    final playlists = (results.first['playlists'] as List).cast<Map<String, dynamic>>();
    expect(playlists.length, 1);
    expect(playlists.first['unified'], isTrue);
    final episodes = (playlists.first['episodes'] as List).cast<Map<String, dynamic>>();
    expect(episodes.length, 2);
    expect(episodes.first['urls'], [
      'https://cdn-a.example/ep1.m3u8',
      'https://cdn-b.example/ep1.m3u8',
    ]);
  });
}
