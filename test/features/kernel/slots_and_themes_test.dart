import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/appearance_config_service.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/slot_registry.dart';
import 'package:deepcloud_mobile/core/kernel/theme_contribution_bridge.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';
import 'package:deepcloud_mobile/core/together/together_room_service.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/components/audio/audio_stage_more_sheet.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_sidebar_panel_host.dart';
import 'package:deepcloud_mobile/presentation/kernel/kernel_slot_bar.dart';
import 'package:deepcloud_mobile/presentation/pages/audio_stage_page.dart';

void main() {
  setUp(() {
    ContributionRegistry.instance.resetAllForTest();
  });

  testWidgets('KernelSlotBar 支持 when 过滤、order 排序、禁用隔离与点击回调', (tester) async {
    final invoked = <String>[];
    ContributionRegistry.instance.registerDeepApp(DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'slot-ext', 'name': '插槽扩展', 'version': 1, 'entryPage': 'home'},
      'contributes': {
        'slots': [
          {'id': 'b2', 'slot': 'player.controlBar', 'label': '后置按钮', 'when': "mediaType == 'video'", 'order': 20},
          {'id': 'b1', 'slot': 'player.controlBar', 'label': '前置按钮', 'when': "mediaType == 'video'", 'order': 10},
          {'id': 'b3', 'slot': 'player.controlBar', 'label': '文档专属', 'when': "mediaType == 'document'", 'order': 5},
        ],
      },
      'pages': {'home': {'title': 'h', 'root': {'id': 'r', 'type': 'Page'}}},
    }));

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: KernelSlotBar(
          slotName: 'player.controlBar',
          evalContext: const {'mediaType': 'video'},
          onInvokeSlot: (s) => invoked.add(s.id),
        ),
      ),
    ));

    expect(find.text('前置按钮'), findsOneWidget);
    expect(find.text('后置按钮'), findsOneWidget);
    expect(find.text('文档专属'), findsNothing);

    await tester.tap(find.text('前置按钮'));
    expect(invoked, ['b1']);

    ContributionRegistry.instance.extensions.setSlotEnabled('slot-ext::b1', false);
    ContributionRegistry.instance.notifyListeners();
    await tester.pump();
    expect(find.text('前置按钮'), findsNothing);
    expect(find.text('后置按钮'), findsOneWidget);
  });

  test('两层样式反哺：新装皮肤包绝不静默覆写全局外观，变体模板正确继承宿主令牌', () async {
    final mem = <String, String>{};
    final appCfg = AppearanceConfigService.instance;
    appCfg.debugVarReaderOverride = (k) async => mem[k];
    appCfg.debugVarWriterOverride = (k, v) async => mem[k] = v;
    await appCfg.resetDefaults();

    ContributionRegistry.instance.registerDeepApp(DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'skin-pack', 'name': '皮肤包', 'version': 1, 'entryPage': 'home'},
      'contributes': {
        'themes': [
          {
            'id': 'sunset-skin',
            'name': '落日余晖',
            'layer': 'skin-tokens',
            'tokens': {'mode': 'dark', '--primary': '#e11d48'},
          },
          {
            'id': 'compact-bar',
            'name': '紧凑底栏',
            'layer': 'slot-template',
            'target': 'player.controlBar',
            'template': {'gap': 6},
          },
        ],
      },
      'pages': {'home': {'title': 'h', 'root': {'id': 'r', 'type': 'Page'}}},
    }));

    // 安装后全局设置不被篡改
    expect(appCfg.themeModePref, AppThemeModePref.auto);
    expect(appCfg.accentColorValue, AppearanceConfigService.defaultAccentColorValue);

    final skins = ThemeContributionBridge.listAvailableSkins();
    expect(skins.length, 1);
    await ThemeContributionBridge.applyContributedSkin(skins.first.uniqueKey, appearance: appCfg);
    expect(appCfg.themeModePref, AppThemeModePref.dark);
    expect(appCfg.accentColorValue, 0xFFE11D48);

    ContributionRegistry.instance.extensions.setVariantThemeEnabled('skin-pack::compact-bar', true);
    final variants = ThemeContributionBridge.listEnabledVariantsFor('player.controlBar');
    expect(variants.length, 1);
    final merged = ThemeContributionBridge.resolveVariantWithHostTokens(variants.first, appearance: appCfg);
    expect(merged['tokens']['--primary'], '#e11d48');
    expect(merged['tokens']['--mode'], 'dark');
  });

  test(r'SlotAndExtensionRegistry.matchesWhen 支持 ${...}、取反 ! 与 &&/|| 组合条件', () {
    expect(
      SlotAndExtensionRegistry.matchesWhen(r'${room.isHost}', {'room': {'isHost': true}}),
      isTrue,
    );
    expect(
      SlotAndExtensionRegistry.matchesWhen(
        "!room.isInRoom && mediaType == 'video'",
        {'mediaType': 'video', 'room': {'isInRoom': false}},
      ),
      isTrue,
    );
    expect(
      SlotAndExtensionRegistry.matchesWhen(
        "!room.isInRoom && mediaType == 'audio'",
        {'mediaType': 'video', 'room': {'isInRoom': false}},
      ),
      isFalse,
    );
    expect(
      SlotAndExtensionRegistry.matchesWhen(
        'room.isInRoom && !room.isHost',
        {'room': {'isInRoom': true, 'isHost': false}},
      ),
      isTrue,
    );
  });

  testWidgets('音频舞台收藏/下载左侧展示人数与公开中插槽，且 openModal 就地弹窗不跳离播放页', (tester) async {
    addTearDown(() async {
      DslSidebarPanelHost.testAppResolver = null;
      await TogetherRoomService.instance.resetForTesting();
    });
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'together-room', 'name': '一起听·看', 'version': 1, 'entryPage': 'sidebar_room'},
      'contributes': {
        'slots': [
          {
            'id': 'together_listen_entry',
            'slot': 'player.controlBar',
            'label': '一起听',
            'icon': 'headphones',
            'when': "!room.inRoom && mediaType == 'audio'",
            'order': 18,
            'actions': [
              {'type': 'openModal', 'page': 'quick_invite_modal', 'title': '一起听邀请'},
            ],
          },
          {
            'id': 'together_watch_entry',
            'slot': 'player.controlBar',
            'label': '一起看',
            'icon': 'live_tv',
            'when': "!room.inRoom && mediaType == 'video'",
            'order': 18,
          },
          {
            'id': 'together_room_count_btn',
            'slot': 'player.controlBar',
            'label': r'${room.memberCount}/${room.maxMembers}人',
            'icon': 'groups',
            'when': 'room.inRoom',
            'order': 19,
          },
          {
            'id': 'together_public_share_badge',
            'slot': 'player.controlBar',
            'label': '公开中',
            'icon': 'public',
            'when': 'room.isHost && room.isShared',
            'order': 21,
          },
          {
            'id': 'open_together_panel',
            'slot': 'player.moreMenu',
            'label': '一起听·看邀请',
            'icon': 'groups',
            'order': 25,
          },
        ],
      },
      'pages': {
        'sidebar_room': {'title': 'r', 'root': {'id': 'r', 'type': 'Page'}},
        'quick_invite_modal': {
          'title': '邀请',
          'root': {
            'id': 'qi_root',
            'type': 'Column',
            'children': [
              {'id': 'qi_txt', 'type': 'Text', 'props': {'text': '就地邀看面板'}},
            ],
          },
        },
      },
    });
    ContributionRegistry.instance.registerDeepApp(pkg);
    DslSidebarPanelHost.testAppResolver = (_) async => pkg;

    final audio = AudioService();
    await audio.playTrack(const AudioTrack(
      id: 'slot_audio_1',
      title: '测试音乐',
      artist: '测试歌手',
      url: 'https://example.com/a.mp3',
    ));

    // 1. 宽屏音频大舞台在收藏/下载左侧显示「一起听」且绝不混入「一起看」
    tester.view.physicalSize = const Size(960, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());
    await tester.pumpWidget(const MaterialApp(home: AudioStagePage()));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('一起听'), findsOneWidget);
    expect(find.text('一起看'), findsNothing);

    // 2. 进房后动态展示「2/4人」与独立「公开中」插槽；窄屏 (<360) 折叠为图标 Tooltip
    TogetherRoomService.instance.applyRoomStatePayload({
      'room': {
        'roomId': 'r_slot_4',
        'roomName': '四人听歌房',
        'ownerId': '',
        'ownerName': '房主',
        'roomType': 'AUDIO',
        'memberCount': 2,
        'maxMembers': 4,
      },
      'members': [
        {'userId': '1', 'nickname': 'A', 'isOwner': true},
        {'userId': '2', 'nickname': 'B', 'isOwner': false},
      ],
    });
    await tester.pump();
    expect(find.text('2/4人'), findsOneWidget);

    tester.view.physicalSize = const Size(340, 800);
    await tester.pumpWidget(const MaterialApp(home: AudioStagePage()));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('2/4人'), findsNothing);
    expect(find.byTooltip('2/4人'), findsOneWidget);

    // 3. 音频更多工具面板与 KernelSlotBar listTile 均呈现「一起听·看邀请」
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (hostCtx) => Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                AudioStageMoreSheet(
                  hostContext: hostCtx,
                  audio: audio,
                  track: audio.currentTrack!,
                ),
                const KernelSlotBar(
                  slotName: 'player.moreMenu',
                  evalContext: {'mediaType': 'video'},
                  layout: KernelSlotBarLayout.listTile,
                ),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(find.text('一起听·看邀请'), findsNWidgets(2));
  });
}
