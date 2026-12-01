import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/hiker_adapter.dart';
import 'package:deepcloud_mobile/core/kernel/primitives/builtin_viewers_registrar.dart';
import 'package:deepcloud_mobile/core/player/lyric_plugin_provider.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/router/hiker_media_router.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUp(() {
    ContributionRegistry.instance.resetAllForTest();
    BuiltinViewersRegistrar.registerDefaults(ContributionRegistry.instance);
  });

  test('HikerAdapter 上行投影：海阔搜索/弹幕/歌词/解析规则自动映射至 ProviderRegistry 与 MCP', () async {
    final rules = [
      HikerRule(
        id: 'r_dm',
        title: 'dm盒子测试',
        url: 'https://example.org',
        searchUrl: 'https://example.org/s?wd=**',
        findRule: 'js:setResult([])',
      ),
      HikerRule(
        id: 'r_lrc',
        title: '歌词适配助手',
        url: 'https://example.org',
        findRule: 'js:setResult([])',
      ),
      HikerRule(
        id: 'r_parse',
        title: '云盘解析',
        url: 'https://example.org',
        type: 'rule_interface',
      ),
    ];

    HikerAdapter.syncRules(
      ContributionRegistry.instance,
      rules,
      providerExecutor: (rule, role, params) async {
        if (role == 'lyrics-provider') return '[00:01.00]测试歌词:${params['title']}';
        return null;
      },
    );

    expect(ContributionRegistry.instance.providers.listByRole('searchable-source').length, 1);
    expect(ContributionRegistry.instance.providers.listByRole('danmaku-provider').length, 1);
    expect(ContributionRegistry.instance.providers.listByRole('lyrics-provider').length, 1);
    expect(ContributionRegistry.instance.providers.listByRole('stream-resolver').length, 1);
    expect(ContributionRegistry.instance.extensions.listMcpTools().length, greaterThanOrEqualTo(2));

    // LyricPluginProvider 优先通过 ProviderRegistry 命中贡献者
    final lyricRes = await LyricPluginProvider.instance.matchLyric(title: '夜曲');
    expect(lyricRes, isNotNull);
    expect(lyricRes!.content, contains('测试歌词:夜曲'));
  });

  testWidgets('HikerMediaRouter 下行接管：第三方播放器设为默认时接管海阔起播请求', (tester) async {
    final dispatched = <String>[];
    ContributionRegistry.instance.viewers.register(ContributedViewerDescriptor(
      id: 'ext-player:main',
      providerId: 'ext-player',
      title: '第三方极客播放器',
      kind: ViewerKind.video,
      carrier: ViewerCarrier.dsl,
      entryPage: 'player',
      extensions: const ['mp4', 'm3u8'],
      onDispatch: (ctx) async {
        dispatched.add('${ctx.uri}|${ctx.title}|${ctx.ruleTitle}');
        return true;
      },
    ));
    ContributionRegistry.instance.viewers.setDefaultForKind(ViewerKind.video, 'ext-player:main');

    late BuildContext captured;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (ctx) {
        captured = ctx;
        return const SizedBox.shrink();
      }),
    ));

    HikerMediaRouter.open(
      captured,
      HikerNavigation(kind: HikerNavKind.video, url: 'https://cdn.example.org/play.m3u8'),
      title: '测试剧集',
      ruleTitle: '示例影视源',
    );
    await tester.pump();

    expect(dispatched, ['https://cdn.example.org/play.m3u8|测试剧集|示例影视源']);
  });
}
