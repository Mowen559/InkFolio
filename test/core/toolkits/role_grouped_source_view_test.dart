import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_action_condition_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_pack_store.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_domain.dart';
import 'package:deepcloud_mobile/presentation/toolkits/role_grouped_source_view.dart';

void main() {
  group('DslActionConditionHelper compound all guards', () {
    test('skips fallback step when vars.resolved.url is already populated', () {
      final guard = {
        'all': [
          {'value': r'${vars.resolved.url}', 'empty': true},
          {'value': r'${params.kwRid}', 'notEmpty': true},
        ],
      };
      expect(
        DslActionConditionHelper.matches(guard, {
          'vars': {
            'resolved': {'url': 'https://cdn.example/song.mp3'},
          },
          'params': {'kwRid': '12345'},
        }),
        isFalse,
      );
      expect(
        DslActionConditionHelper.matches(guard, {
          'vars': {
            'resolved': {'url': ''},
          },
          'params': {'kwRid': '12345'},
        }),
        isTrue,
      );
      expect(
        DslActionConditionHelper.matches(guard, {
          'vars': {
            'resolved': {'url': ''},
          },
          'params': {'kwRid': ''},
        }),
        isFalse,
      );
    });
  });

  group('RoleGroupedSourceView generic four-role governance', () {
    test('classifies audio, video, novel and enhance entries generically', () {
      const discover = ToolkitResourceEntry(
        id: 'a_disc',
        kind: 'app_contributed_source',
        domain: 'audio',
        ownerAppId: 'zhenyin-music',
        originType: UnifiedSourceDomain.originRuleRegistered,
        title: '歌单榜单',
        roles: ['audio-discover'],
      );
      const dualSearchResolver = ToolkitResourceEntry(
        id: 'a_kw',
        kind: 'app_contributed_source',
        domain: 'audio',
        ownerAppId: 'zhenyin-music',
        originType: UnifiedSourceDomain.originRuleRegistered,
        title: '酷我通道',
        roles: ['audio-search', 'audio-resolver'],
        sortOrder: 20,
      );
      const extResolver = ToolkitResourceEntry(
        id: 'a_lx',
        kind: 'audio_custom_script',
        domain: 'audio',
        title: '聚合音源',
        roles: ['audio-resolver'],
        supportedPlatforms: ['wy', 'kw'],
        sortOrder: 90,
      );
      const disabledResolver = ToolkitResourceEntry(
        id: 'a_lx_off',
        kind: 'audio_custom_script',
        domain: 'audio',
        title: '停用音源',
        roles: ['audio-resolver'],
        enabled: false,
      );
      const videoCms = ToolkitResourceEntry(
        id: 'v_cms',
        kind: 'tvbox_cms',
        domain: 'video',
        title: '影视站点',
      );
      const videoParse = ToolkitResourceEntry(
        id: 'v_parse',
        kind: 'tvbox_parses',
        domain: 'video',
        title: '解析线路',
      );
      const danmaku = ToolkitResourceEntry(
        id: 'v_dm',
        kind: 'danmaku_api',
        domain: 'video',
        title: '弹幕通道',
        roles: ['danmaku-provider'],
      );
      const novel = ToolkitResourceEntry(
        id: 'n_1',
        kind: 'book_source',
        domain: 'novel',
        title: '书源示例',
      );

      expect(RoleGroupedSourceView.classifyEntry(discover), SourceRoleBucket.discover);
      expect(RoleGroupedSourceView.classifyEntry(dualSearchResolver), SourceRoleBucket.search);
      expect(RoleGroupedSourceView.classifyEntry(extResolver), SourceRoleBucket.resolve);
      expect(RoleGroupedSourceView.classifyEntry(videoCms), SourceRoleBucket.search);
      expect(RoleGroupedSourceView.classifyEntry(videoParse), SourceRoleBucket.resolve);
      expect(RoleGroupedSourceView.classifyEntry(danmaku), SourceRoleBucket.enhance);
      expect(RoleGroupedSourceView.classifyEntry(novel), SourceRoleBucket.search);

      // 解析接力链：外部脚本优先于程序自带兜底通道，已停用源被排除
      final chain = RoleGroupedSourceView.activeResolverChain([
        discover,
        dualSearchResolver,
        extResolver,
        disabledResolver,
      ]);
      expect(chain.map((e) => e.id).toList(), ['a_lx', 'a_kw']);
      expect(RoleGroupedSourceView.formatRelaySummary(chain), '解析接力：聚合音源 → 酷我通道');
    });

    testWidgets('hides empty groups and shows relay summary under search group', (tester) async {
      const entries = [
        ToolkitResourceEntry(
          id: 'kw',
          kind: 'app_contributed_source',
          domain: 'audio',
          ownerAppId: 'zhenyin-music',
          originType: UnifiedSourceDomain.originRuleRegistered,
          title: '酷我通道',
          roles: ['audio-search', 'audio-resolver'],
        ),
        ToolkitResourceEntry(
          id: 'lx',
          kind: 'audio_custom_script',
          domain: 'audio',
          title: '豆包聚合音源',
          roles: ['audio-resolver'],
          supportedPlatforms: ['wy', 'kw'],
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RoleGroupedSourceView(
              entries: entries,
              packs: const <DslResourcePack>[],
              onChanged: () async {},
              rowBuilder: (list, i) => Text('row:${list[i].title}'),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('source_role_group_discover')), findsNothing);
      expect(find.byKey(const ValueKey('source_role_group_enhance')), findsNothing);
      expect(find.byKey(const ValueKey('source_role_group_search')), findsOneWidget);
      expect(find.byKey(const ValueKey('source_role_group_resolve')), findsOneWidget);
      expect(find.text('解析接力：豆包聚合音源 → 酷我通道'), findsOneWidget);
      expect(find.text('row:酷我通道'), findsOneWidget);
      expect(find.text('row:豆包聚合音源'), findsOneWidget);
    });
  });
}
